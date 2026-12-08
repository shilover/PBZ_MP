-- Shared native bosses. The transport authenticates sender identity; never execute wire data.
local DATA = require("pbz_royale_data")
local records = {}
for _, rec in ipairs(DATA.BOSSES) do records[rec.id] = rec end
-- 12-01 四档难度（docs/ROYALE_TIERS.md）：Boss 名单来自 pbz_royale_tiers.lua（六十六天 = 逆天者），四档的 Boss 也认
do
    local okTD, TD = pcall(require, "pbz_royale_tiers")
    local okTR, mk = pcall(require, "pbz_royale_tier")
    if okTD and type(TD) == "table" and okTR and type(mk) == "function" then
        local R = mk(TD)
        for n = 1, R.N do for _, rec in ipairs(R.bosses(n)) do
            records[rec.id] = records[rec.id] or rec
            for _, c in ipairs(rec.companions or {}) do records[c.id] = records[c.id] or c end
        end end
    end
end
local stages = { near = true, final = true }
for i = 1, 4 do stages["challenge" .. i] = true end      -- 12-01：3 / 6 / 9 / 12 分钟各一个（challenge1..4），15 分钟 final；18 分钟那个去掉（pbz_royale.lua ROY.CHALLENGES）
local function number(v, lo, hi, integer)
    local n = tonumber(v)
    if not n or n ~= n or n < lo or n > hi or (integer and n % 1 ~= 0) then return nil end
    return n
end
local function token(v, max, pattern)
    return type(v) == "string" and #v > 0 and #v <= max and v:match(pattern or "^[%w_:%-]+$") ~= nil
end
local function abilityPath(path)
    return token(path,180,"^[A-Za-z0-9_./:%-]+$") and (path:match("^/Game/") or path:match("^/Script/") or path:match("^/PBZCombatAsset/"))~=nil
end
local function split(s)
    if type(s) ~= "string" or #s > 900 or s:find("[^\032-\126]") then return nil end
    local t = {}
    for part in (s .. "|"):gmatch("([^|]*)|") do t[#t + 1] = part end
    return t
end
return function(env)
    local B, engine = {}, assert(env.engine)
    local epoch, mid, authority, active, paused, now = nil, nil, nil, false, false, 0
    local entities, keys, pending, peers, requests, seen, rates = {}, {}, {}, {}, {}, {}, {}
    local received, receiveMax, abilities = {}, {}, {}
    local serial, nonce, hitseq, lastSync, lastState, stateCursor = 0, 0, 0, -100, -100, 0
    local synced, lastAuthority, rebindPending = false, -100, false
    local controlTokens,controlAt=8,0
    local function pid() return env.pid() end
    local function participant(p) return number(p, 1, 2147483647, true) and env.participant(p) == true end
    local function member(p)
        if not number(p,1,2147483647,true) then return false end
        if env.member then return env.member(p)==true end
        return p==authority or participant(p)
    end
    local function host() return active and not paused and pid() == authority end
    local function destroy(e)
        if not e.handle then e.cleanupPending=nil; return true end
        local ok,result,err=pcall(engine.despawn,e.handle)
        if not ok or result==false then
            local checked,exists=pcall(engine.exists,e.handle)
            if not checked or exists~=false then
                e.cleanupPending=true
                e.error="cleanup: "..tostring(err or result or "despawn_failed")
                return false
            end
        end
        e.handle,e.cleanupPending=nil,nil
        if e.error and e.error:match("^cleanup:") then e.error=nil end
        return true
    end
    local function alive(h)
        if not h then return false end
        local ok, result = pcall(engine.exists, h)
        return ok and result == true
    end
    local function fence()
        if not active then return false end
        if env.hostPid() ~= authority then
            paused = true
            for _, e in pairs(entities) do destroy(e) end
            pending = {}
        end
        return not paused
    end
    local function learnPeer(p)
        if p==pid() or not member(p) then return false end
        if peers[p] then return true end
        local count=0
        for old in pairs(peers) do
            if not member(old) then peers[old]=nil else count=count+1 end
        end
        if count>=64 then return false end
        peers[p]=true
        return true
    end
    local function rememberPeers()
        local roster=env.members or env.participants
        if roster then
            for _, p in ipairs(roster() or {}) do learnPeer(p) end
        end
    end
    local function wire(op, to, fields, reliable)
        nonce = nonce + 1
        local n = tostring(nonce)
        local t = { epoch, tostring(mid), tostring(to or 0), n }
        for _, f in ipairs(fields or {}) do t[#t + 1] = tostring(f) end
        local data = table.concat(t, "|")
        if #data > 900 then return false,"state_packet_oversize" end
        if reliable then
            local entityKey=(fields or {})[1]
            if op=="B_ABIL" then entityKey=entityKey..":"..fields[2]..":"..fields[3] end
            local count = 0
            for old, p in pairs(pending) do
                if op ~= "B_HIT" and p.op == op and p.to == to and p.entity == entityKey then
                    pending[old] = nil
                else count = count + 1 end
            end
            local limit=(op=="B_DEAD" or op=="B_GRANT") and 2048 or 1920
            if count>=limit then return false,"reliable_queue_full" end
            rememberPeers()
            local wait = {}
            if to and to ~= 0 then wait[to] = true else
                for p in pairs(peers) do if member(p) then wait[p] = true end end
            end
            if next(wait) then
                pending[n] = {op=op,data=data,wait=wait,at=now,to=to,entity=entityKey,baseEntity=(fields or {})[1],version=op=="B_ABIL" and fields[2] or nil}
                if controlTokens<1 then pending[n].unsent=true; return true end
                controlTokens=controlTokens-1
            end
        end
        env.send(op, data)
        return true
    end
    local function stateFields(e)
        return { e.id, e.stage, e.owner, e.rec.id, e.seq, e.x, e.y, e.z, e.yaw,
            e.hp, e.maxHp, (e.action and e.action~="" and e.action or "-"), e.actionSeq or 0, e.targetPid or 0,
            (e.skill and e.skill~="" and e.skill or "-"), e.skillSeq or 0, e.actionPos or 0, e.dead and 1 or 0,
            e.killer or 0, e.grant or "-", e.grantReady and 1 or 0, e.abilityGeneration or -1 }
    end
    local function emit(op,e,to,reliable)
        if e.assetError then return false end
        local ok,err=wire(op,to,stateFields(e),reliable)
        if not ok and err then e.packetError=err elseif ok then e.packetError=nil end
        return ok
    end
    local function applyAbilities(e)
        local a=abilities[e.id]
        if host() or e.dead or not alive(e.handle) or not a or not a.complete then return end
        if a.generation<(e.abilityGeneration or -1) then return end
        if a.appliedHandle==e.handle and a.appliedGeneration==a.generation then return end
        if not engine.applyAbilities then e.abilityError="abilities: missing_adapter"; return end
        local ok,result,err=pcall(engine.applyAbilities,e.handle,a.paths,a.generation,a.tokens)
        if ok and result==true then
            a.appliedHandle,a.appliedGeneration=e.handle,a.generation
            e.abilityError=nil
        else e.abilityError="abilities: "..tostring(err or result or "apply_failed") end
    end
    local function sendAbilities(e,to)
        local a=abilities[e.id]
        if not a or not a.complete then return true end
        local total=math.max(1,math.ceil(#a.paths/2))
        local success=true
        for part=1,total do
            local count=math.min(2,math.max(0,#a.paths-(part-1)*2))
            local fields={e.id,a.generation,part,total,#a.paths,count}
            for index=(part-1)*2+1,(part-1)*2+count do
                local path=a.paths[index]
                fields[#fields+1]=path; fields[#fields+1]=a.tokens[path] or "-"
            end
            local ok,err=wire("B_ABIL",to,fields,true)
            if not ok then success=false; e.abilityError="abilities: "..tostring(err or "reliable_queue_full") end
        end
        return success
    end
    local function ingestAbilities(e,s)
        if s.activeSkills==nil then return end
        local gen=number(s.abilitySeq,0,2147483647,true)
        if type(s.activeSkills)~="table" or not gen or (s.abilityTokens~=nil and type(s.abilityTokens)~="table") then e.abilityError="abilities: invalid_sample"; return end
        local paths,tokens={},{}
        for index,path in pairs(s.activeSkills) do
            if not number(index,1,32,true) or not abilityPath(path) then e.abilityError="abilities: invalid_class_or_capacity"; return end
            paths[index]=path
            local value=s.abilityTokens and s.abilityTokens[path]
            if value~=nil and not token(value,48) then e.abilityError="abilities: invalid_token"; return end
            tokens[path]=value
        end
        local count=0; for _ in pairs(paths) do count=count+1 end
        if count~=#paths then e.abilityError="abilities: sparse_sample"; return end
        table.sort(paths)
        local old=abilities[e.id]
        if e.abilitySourceHandle~=e.handle then
            e.abilitySourceHandle=e.handle
            e.abilitySourceOffset=old and old.generation+1-gen or 0
        end
        gen=gen+(e.abilitySourceOffset or 0)
        if not number(gen,0,2147483647,true) then e.abilityError="abilities: generation_overflow"; return end
        if old and gen<old.generation then e.abilityError="abilities: generation_regressed"; return end
        local signature={}
        for _,path in ipairs(paths) do signature[#signature+1]=path..":"..(tokens[path] or "-") end
        signature=table.concat(signature,"|")
        if old and gen==old.generation and signature~=old.signature then e.abilityError="abilities: generation_reused"; return end
        if not old or gen>old.generation then
            abilities[e.id]={generation=gen,paths=paths,tokens=tokens,complete=true,signature=signature}
            for n,p in pairs(pending) do
                if p.op=="B_ABIL" and p.baseEntity==e.id and p.version<gen then pending[n]=nil end
            end
        end
        e.abilityGeneration,e.abilitiesManaged,e.multiAbilities=gen,true,true
        e.abilityError=nil
    end
    local function apply(e)
        if alive(e.handle) then
            local ok,result,err=pcall(engine.apply,e.handle,e)
            if not ok or result~=true then
                e.error="apply: "..tostring(err or result or "confirmation_missing")
                return false
            end
            if e.error and e.error:match("^apply:") then e.error=nil end
            applyAbilities(e)
            return true
        end
        return false
    end
    local function sampleState(e, s)
        local bounds = {x={-10000000,10000000},y={-10000000,10000000},z={-10000000,10000000},
            yaw={-36000,36000},actionPos={0,100000},actionSeq={0,2147483647,true},
            skillSeq={0,2147483647,true},targetPid={0,2147483647,true}}
        for k,b in pairs(bounds) do
            local v=number(s[k],b[1],b[2],b[3])
            if v and (k~="targetPid" or v==0 or participant(v)) then e[k]=v end
        end
        e.assetError=nil
        for _,k in ipairs({"action","skill"}) do
            local value=s[k]
            if value==nil or value=="" then e[k]=""
            elseif token(value,180,"^[A-Za-z0-9_./:%-]+$") then e[k]=value
            else e.assetError="invalidAssetIdentity: "..k end
        end
        ingestAbilities(e,s)
        if type(s.targetError)=="string" and s.targetError~="" then e.error="target: "..s.targetError
        elseif e.error and e.error:match("^target:") then e.error=nil end
    end
    local function bind(e)
        if e.dead or e.cleanupPending or alive(e.handle) then return end
        if rebindPending then e.error="spawn: awaiting_stable_step"; return end
        if env.worldReady then
            local ok,ready=pcall(env.worldReady)
            if not ok or ready~=true then e.error="spawn: world_not_ready"; return end
        end
        local ok, handle, err = pcall(engine.spawn, e.rec, e.id, {x=e.x,y=e.y,z=e.z}, not host())
        if not ok or not handle then e.error="spawn: "..tostring(err or handle or "world_unavailable"); return end
        e.handle,e.error = handle,nil
        if host() and not e.maxHp then
            local good, s, sampleErr = pcall(engine.sample, handle)
            local hp = good and type(s) == "table" and number(s.maxHp, 2, 1000000000)
            if not hp then e.error="sample: "..tostring(sampleErr or s or "invalid_maxHp"); destroy(e); return end
            e.maxHp, e.hp = hp, hp
            sampleState(e,s)
        end
        apply(e)
    end
    local function collectLoot(e)
        if e.manifest then return true end
        if e.lootMergeError then e.error=e.lootMergeError; return false end
        if not e.nativeLoot then
            if not engine.loot or not e.handle then e.error="loot: missing_engine_or_actor"; return false end
            local ok, manifest, err = pcall(engine.loot,e.handle)
            if not ok or type(manifest)~="table" or type(manifest.items)~="table" or not number(manifest.dust or 0,0,1000000000) then e.error="loot: "..tostring(err or manifest or "invalid_manifest"); return false end
            e.nativeLoot=manifest
        end
        if not e.extraLoot then
            local extra={items={},dust=0}
            if env.extraLoot then
                local good,result=pcall(env.extraLoot,e.id,e.rec,e.stage)
                if not good or type(result)~="table" or type(result.items)~="table" or not number(result.dust or 0,0,1000000000) then
                    e.lootMergeError="extra_loot: "..tostring(result or "invalid_manifest"); e.error=e.lootMergeError; return false
                end
                extra=result
            end
            e.extraLoot=extra
        end
        local manifest={items={},dust=(e.nativeLoot.dust or 0)+(e.extraLoot.dust or 0)}
        local unique={}
        local function fail(reason) e.lootMergeError="loot_merge: "..reason; e.error=e.lootMergeError; return false end
        for _,source in ipairs({e.nativeLoot.items,e.extraLoot.items}) do
            for _,item in ipairs(source) do
                if type(item)~="table" or type(item.kind)~="string" or type(item.id)~="string" then return fail("invalid_item") end
                local key=item.kind..":"..item.id
                local previous=unique[key]
                if item.kind=="prop" then
                    local count=number(item.count,1,1000000,true)
                    if not count then return fail("prop_count") end
                    if previous then
                        if previous.count+count>1000000 then return fail("prop_count_overflow") end
                        previous.count=previous.count+count
                    end
                end
                if not previous then
                    local copy={}
                    for k,v in pairs(item) do copy[k]=v end
                    unique[key]=copy; manifest.items[#manifest.items+1]=copy
                    if #manifest.items>96 then return fail("item_capacity") end
                end
            end
        end
        e.manifest=manifest
        return true
    end
    local function finishDeath(e)
        if e.deathCleanupConfirmed then return true end
        if not e.deadApplyConfirmed then
            if not e.handle and not host() then e.deadApplyConfirmed=true
            elseif apply(e) then e.deadApplyConfirmed=true
            else e.deathCleanupError=e.error or "death_cleanup: actor_unavailable_before_confirmation"; return false end
        end
        if host() and not e.manifest then return false end
        if engine.retire and e.handle then
            local ok,result,err=pcall(engine.retire,e.handle)
            if not ok or result~=true then e.deathCleanupError="death_retire: "..tostring(err or result or "confirmation_missing"); return false end
            e.retired=true
        elseif not destroy(e) then e.deathCleanupError=e.error; return false end
        e.deathCleanupConfirmed,e.deathCleanupError=true,nil
        return true
    end
    local function deliver(e)
        if not e.dead or not e.grant then return true end
        local cleaned=finishDeath(e)
        if not host() and not cleaned then return false end
        if host() and not e.grantDelivered then
            if not e.grantAttempt or now-e.grantAttempt>=2 then
                e.grantAttempt=now
                if collectLoot(e) and cleaned then
                    if env.grant then
                        local ok,result,err=pcall(env.grant,e.grant,e.killer,e.manifest)
                        if ok and result==true then
                            e.error=nil
                            e.grantDelivered,e.grantReady,e.manifest,e.nativeLoot=true,true,nil,nil
                            e.seq=e.seq+1
                            emit("B_GRANT",e,0,true)
                        else e.error="grant: "..tostring(err or (not ok and result) or "awaiting_durable_ack") end
                    else e.error="grant: missing_authority_award_channel" end
                end
            end
        end
        if not e.grantReady then return true end
        if e.killer == pid() and not e.lootDelivered then
            local ok, result = pcall(env.onLoot or function() end, e.id, e.killer, e.rec, e.stage, e.grant)
            if ok and result ~= false then e.lootDelivered = true end
        end
        -- 11-24 用户：全房间统一一个 Boss；通关 Boss 也只有一个，最后一击的人通关
        if e.stage == "final" and e.killer == pid() and not e.finalDelivered and e.lootDelivered then
            local ok, result = pcall(env.onFinal or function() end, e.id, e.killer)
            if ok and result ~= false then e.finalDelivered = true end
        end
        return (e.killer~=pid() or e.lootDelivered==true) and (e.stage~="final" or e.killer~=pid() or e.finalDelivered==true)
    end
    local function die(e, killer)
        if e.dead then return end
        e.dead, e.hp, e.killer = true, 0, participant(killer) and killer or e.owner
        e.grant, e.seq = e.id .. ":g", e.seq + 1
        collectLoot(e)
        finishDeath(e)
        if abilities[e.id] then
            local gen=abilities[e.id].generation+1
            abilities[e.id]={generation=gen,paths={},tokens={},complete=true,signature=""}
            e.abilityGeneration=gen
            for n,p in pairs(pending) do if p.op=="B_ABIL" and p.baseEntity==e.id then pending[n]=nil end end
        end
        emit("B_DEAD",e,0,true)
        sendAbilities(e,0)
        deliver(e)
    end
    local function position(p)
        local ok, s = pcall(env.position, p)
        if not ok or type(s) ~= "table" then return nil end
        local x, y, z = number(s.x or s.X, -10000000, 10000000), number(s.y or s.Y, -10000000, 10000000), number(s.z or s.Z, -10000000, 10000000)
        if x and y and z then return {x=x,y=y,z=z} end
    end
    local function damage(e, from, seq, amount)
        if not host() or not e or e.dead or e.cleanupPending or not e.maxHp or not alive(e.handle) or not participant(from) then return false end
        local key = e.id .. ":" .. from
        local previous = seen[key] or 0
        if seq <= previous then return false end
        -- Consume a valid sequence even if its damage is rejected: it cannot be replayed later.
        seen[key] = seq
        local pos = position(from)
        if not pos or (pos.x-e.x)^2 + (pos.y-e.y)^2 + (pos.z-e.z)^2 > 2500^2 then return false end
        local rate = rates[from]
        if not rate or now - rate.at >= 1 then rate = {at=now,count=0,total=0}; rates[from] = rate end
        if amount <= 0 or amount > math.min(10000, e.maxHp * 0.25) or rate.count >= 12 or rate.total + amount > e.maxHp then return false end
        rate.count, rate.total = rate.count + 1, rate.total + amount
        e.hp, e.seq = math.max(0, e.hp - amount), e.seq + 1
        if e.hp <= 1 then die(e, from) else apply(e) end
        return true
    end
    local function create(stage, owner, rec, pos)
        local key = owner .. ":" .. stage
        if keys[key] then return keys[key] end
        if serial >= 64 then return false end
        serial = serial + 1
        local id = epoch .. ":" .. owner .. ":" .. stage .. ":" .. serial
        local e = { id=id, stage=stage, owner=owner, rec=rec, seq=1, x=pos.x,y=pos.y,z=pos.z,yaw=0 }
        entities[id], keys[key] = e, id
        bind(e)
        if e.maxHp then e.announced=emit("B_META",e,0,true) end
        return id
    end
    function B.reset(ep, match)
        if not token(ep, 48, "^[A-Za-z0-9_]+$") or not number(match, 1, 2147483647, true) or not number(env.hostPid(),1,2147483647,true) then return false end
        if not B.stop() then return false end
        epoch, mid, authority, active, paused = ep, tonumber(match), env.hostPid(), true, false
        serial, nonce, hitseq, now, lastSync, lastState, stateCursor = 0, 0, 0, 0, -100, -100, 0
        synced,lastAuthority,rebindPending=false,-100,false
        controlTokens,controlAt=8,0
        return true
    end
    function B.request(stage, owner, rec, xyz)
        if not fence() or not stages[stage] or not participant(owner) or (owner ~= pid() and not host()) then return false end
        if type(rec) ~= "table" or not records[rec.id] then return false end
        local p = xyz or position(owner)
        if type(p) ~= "table" then return false end
        p = {x=number(p.x or p.X,-10000000,10000000),y=number(p.y or p.Y,-10000000,10000000),z=number(p.z or p.Z,-10000000,10000000)}
        if not p.x or not p.y or not p.z then return false end
        if host() then return create(stage,owner,records[rec.id],p) end
        local key = owner .. ":" .. stage
        if not requests[key] then
            if not wire("B_REQ", authority, {stage,owner,rec.id,p.x,p.y,p.z}, true) then return false end
            requests[key] = true
        end
        return true
    end
    local function decode(t)
        if #t ~= 26 then return nil end
        local id, stage, owner, rec = t[5],t[6],number(t[7],1,2147483647,true),records[t[8]]
        if not stages[stage] or not owner or not participant(owner) or not rec then return nil end
        local n = id:match("^" .. epoch .. ":" .. owner .. ":" .. stage .. ":(%d+)$")
        if not n or not number(n,1,64,true) then return nil end
        local e = {id=id,stage=stage,owner=owner,rec=rec}
        local spec = {{"seq",9,1,2147483647,true},{"x",10,-10000000,10000000},{"y",11,-10000000,10000000},{"z",12,-10000000,10000000},{"yaw",13,-36000,36000},{"hp",14,0,1000000000},{"maxHp",15,2,1000000000},{"actionSeq",17,0,2147483647,true},{"targetPid",18,0,2147483647,true},{"skillSeq",20,0,2147483647,true},{"actionPos",21,0,100000},{"killer",23,0,2147483647,true}}
        for _, f in ipairs(spec) do e[f[1]]=number(t[f[2]],f[3],f[4],f[5]); if not e[f[1]] then return nil end end
        if e.hp > e.maxHp or (e.targetPid ~= 0 and not participant(e.targetPid)) then return nil end
        if t[16] ~= "-" and not token(t[16],180,"^[A-Za-z0-9_./:%-]+$") then return nil end
        if t[19] ~= "-" and not token(t[19],180,"^[A-Za-z0-9_./:%-]+$") then return nil end
        e.action,e.skill=t[16]~="-" and t[16] or "",t[19]~="-" and t[19] or ""
        if t[22] ~= "0" and t[22] ~= "1" then return nil end
        e.dead = t[22] == "1"
        if e.dead then
            if e.hp ~= 0 or not participant(e.killer) or t[24] ~= id .. ":g" then return nil end
            e.grant = t[24]
        elseif t[24] ~= "-" or e.killer ~= 0 or e.hp <= 0 then return nil end
        if t[25]~="0" and t[25]~="1" then return nil end
        e.grantReady=t[25]=="1"
        if e.grantReady and not e.dead then return nil end
        local generation=number(t[26],-1,2147483647,true)
        if not generation then return nil end
        if generation>=0 then e.abilityGeneration,e.abilitiesManaged,e.multiAbilities=generation,true,true end
        return e
    end
    local function receiveAbilities(t)
        local id=t[5]
        if type(id)~="string" then return false end
        local owner,stage,index=id:match("^"..epoch..":(%d+):([A-Za-z0-9]+):(%d+)$")
        if not participant(tonumber(owner)) or not stages[stage] or not number(index,1,64,true) then return false end
        local gen,part,total,size,count=number(t[6],0,2147483647,true),number(t[7],1,16,true),number(t[8],1,16,true),number(t[9],0,32,true),number(t[10],0,2,true)
        if not gen or not part or not total or not size or not count or part>total or total~=math.max(1,math.ceil(size/2)) or count~=math.min(2,math.max(0,size-(part-1)*2)) or #t~=10+count*2 then return false end
        local chunk={}
        for n=1,count do
            local path,value=t[9+n*2],t[10+n*2]
            if not abilityPath(path) or (value~="-" and not token(value,48)) then return false end
            chunk[#chunk+1]={path=path,value=value}
        end
        local a=abilities[id]
        local e=entities[id]
        if gen<(e and e.abilityGeneration or -1) or (a and gen<a.generation) then return true end
        if not a or gen>a.generation then
            if not a then local num=0; for _ in pairs(abilities) do num=num+1 end; if num>=64 then return false end end
            a={generation=gen,total=total,size=size,parts={}}
            abilities[id]=a
        end
        if a.complete then return true end
        if a.total~=total or a.size~=size then return false end
        if a.parts[part] then
            for n,item in ipairs(chunk) do
                local old=a.parts[part][n]
                if not old or old.path~=item.path or old.value~=item.value then return false end
            end
        else a.parts[part]=chunk end
        for p=1,total do if not a.parts[p] then return true end end
        local paths,tokens={},{}
        for p=1,total do
            for _,item in ipairs(a.parts[p]) do
                if tokens[item.path] and tokens[item.path]~=item.value then return false end
                paths[#paths+1]=item.path; tokens[item.path]=item.value
            end
        end
        for path,value in pairs(tokens) do if value=="-" then tokens[path]=nil end end
        a.paths,a.tokens,a.complete,a.parts=paths,tokens,true,nil
        if e then
            e.abilityGeneration=math.max(e.abilityGeneration or -1,gen)
            e.abilitiesManaged,e.multiAbilities=true,true
            apply(e)
        end
        return true
    end
    function B.onMessage(from, op, data)
        if type(op)~="string" or not fence() or not member(from) or from == pid() then return false end
        local t = split(data)
        if not t or t[1] ~= epoch or tonumber(t[2]) ~= mid or not number(t[3],0,2147483647,true) or (tonumber(t[3]) ~= 0 and tonumber(t[3]) ~= pid()) or not number(t[4],1,2147483647,true) then return false end
        local incoming = tonumber(t[4])
        local high = receiveMax[from] or 0
        if incoming <= high - 2048 then return false end
        local cache = received[from] or {}
        local oldPacket = cache[incoming]
        if oldPacket then
            if oldPacket ~= op .. "|" .. data then return false end
            if op ~= "B_ACK" then wire("B_ACK",from,{t[4]},false) end
            return true
        end
        local function accepted()
            high = math.max(high,incoming)
            receiveMax[from],received[from] = high,cache
            cache[incoming] = op .. "|" .. data
            for n in pairs(cache) do if n <= high-2048 then cache[n]=nil end end
        end
        if op == "B_ACK" then
            if #t ~= 5 or not number(t[5],1,2147483647,true) then return false end
            local p = pending[t[5]]
            if p then p.wait[from] = nil; if not next(p.wait) then pending[t[5]] = nil end end
            if not learnPeer(from) then return false end
            accepted()
            return true
        end
        if op == "B_REQ" then
            if not host() or not participant(from) or #t ~= 10 or not stages[t[5]] or tonumber(t[6]) ~= from or not records[t[7]] then return false end
            local p = {x=number(t[8],-10000000,10000000),y=number(t[9],-10000000,10000000),z=number(t[10],-10000000,10000000)}
            if not p.x or not p.y or not p.z then return false end
            if not learnPeer(from) then return false end
            local id = create(t[5],from,records[t[7]],p)
            if not id then return false end
            local e = entities[id]
            if e.maxHp then
                local metadata=emit("B_META",e,from,true)
                local complete=sendAbilities(e,from)
                if not metadata or not complete then return false end
            end
        elseif op == "B_SYNC" then
            if not host() or #t ~= 4 then return false end
            if not learnPeer(from) then return false end
            local complete=true
            for _,e in pairs(entities) do
                if e.maxHp then
                    if not emit("B_META",e,from,true) then complete=false end
                    if not sendAbilities(e,from) then complete=false end
                end
            end
            if not complete then return false end
        elseif op=="B_ABIL" then
            if from~=authority or host() or not receiveAbilities(t) then return false end
            lastAuthority=now
        elseif op == "B_HIT" then
            if not host() or not participant(from) or #t ~= 7 then return false end
            local seq, amount = number(t[6],1,2147483647,true), number(t[7],0.000001,10000)
            if not seq or not amount or not token(t[5],100) then return false end
            damage(entities[t[5]],from,seq,amount)
        elseif op == "B_META" or op == "B_STATE" or op == "B_DEAD" or op == "B_GRANT" then
            if from ~= authority or host() then return false end
            local e = decode(t)
            if not e or ((op == "B_DEAD" or op == "B_GRANT") and not e.dead) or (op=="B_GRANT" and not e.grantReady) then return false end
            lastAuthority=now
            local old = entities[e.id]
            if not old or e.seq > old.seq then
                local key = e.owner .. ":" .. e.stage
                if keys[key] and keys[key] ~= e.id then return false end
                if old then
                    e.handle,e.cleanupPending,e.lootDelivered,e.finalDelivered = old.handle,old.cleanupPending,old.lootDelivered,old.finalDelivered
                    if old.cleanupPending then e.error=old.error end
                end
                local a=abilities[e.id]
                if a then e.abilityGeneration=math.max(e.abilityGeneration or -1,a.generation); e.abilitiesManaged,e.multiAbilities=true,true end
                entities[e.id],keys[key] = e,e.id
                if not e.dead then bind(e); apply(e) end
                if not deliver(e) then return false end
            elseif e.seq == old.seq then if not deliver(old) then return false end end
        else return false end
        accepted()
        wire("B_ACK", from, {t[4]}, false)
        return true
    end
    function B.step(tn)
        if not number(tn,0,1000000000000) then return false end
        for _,e in pairs(entities) do if e.cleanupPending then destroy(e) end end
        if not fence() then return false end
        for p in pairs(received) do
            if not member(p) then received[p],receiveMax[p],peers[p]=nil,nil,nil end
        end
        now = math.max(now,tn)
        rebindPending=false
        local rate=number(env.controlRate,4,256) or 24
        controlTokens=math.min(8,controlTokens+math.max(0,now-controlAt)*rate); controlAt=now
        local queue={}
        local priority={B_DEAD=1,B_GRANT=1,B_HIT=2,B_ABIL=2,B_REQ=3,B_SYNC=3,B_META=4}
        for n,p in pairs(pending) do
            for peer in pairs(p.wait) do if not member(peer) then p.wait[peer]=nil end end
            if not next(p.wait) then pending[n]=nil
            elseif p.unsent or now-p.at>=2 then queue[#queue+1]={n=n,p=p} end
        end
        table.sort(queue,function(a,b)
            local x,y=priority[a.p.op] or 4,priority[b.p.op] or 4
            if x~=y then return x<y end
            if a.p.at~=b.p.at then return a.p.at<b.p.at end
            return tonumber(a.n)<tonumber(b.n)
        end)
        for _,item in ipairs(queue) do
            if controlTokens<1 then break end
            local p=item.p
            if p.unsent or tonumber(item.n)<nonce-1024 then
                local fields=split(p.data)
                nonce=nonce+1; fields[4]=tostring(nonce)
                p.data=table.concat(fields,"|")
                pending[item.n]=nil; pending[tostring(nonce)]=p
            end
            p.at,p.unsent=now,nil; controlTokens=controlTokens-1
            if #p.data<=900 then env.send(p.op,p.data) else
                local e=entities[p.baseEntity]
                if e then e.packetError="state_packet_oversize" end
                for n,entry in pairs(pending) do if entry==p then pending[n]=nil; break end end
            end
        end
        if not host() and (not synced or now-lastAuthority>=6) and now-lastSync>=2 then
            lastSync,synced=now,true
            wire("B_SYNC",authority,{},true)
        end
        local tick = now-lastState >= 0.25
        for _, e in pairs(entities) do
            if e.dead then deliver(e) elseif not e.cleanupPending then
                if not alive(e.handle) then e.handle=nil; bind(e) end
                if alive(e.handle) and tick then
                    local ok,s,sampleErr=pcall(engine.sample,e.handle)
                    if ok and type(s)=="table" then
                        if e.error and e.error:match("^sample:") then e.error=nil end
                        if host() then
                            sampleState(e,s)
                            if e.abilityGeneration~=nil and e.abilitySentGeneration~=e.abilityGeneration and not e.abilityError then
                                if sendAbilities(e,0) then e.abilitySentGeneration=e.abilityGeneration end
                            end
                        end
                        local hp=number(s.hp,0,1000000000)
                        if hp and e.hp and hp<e.hp and s.hitPid==pid() then
                            hitseq=hitseq+1
                            local amount=e.hp-hp
                            if host() then damage(e,pid(),hitseq,amount)
                            else wire("B_HIT",authority,{e.id,hitseq,amount},true) end
                        end
                        -- Restore the authoritative buffer: peer puppet hits never count twice.
                        apply(e)
                        if host() and not e.dead and e.maxHp and not e.announced then
                            e.announced=emit("B_META",e,0,true)
                        end
                    else e.error="sample: "..tostring(sampleErr or s or "unavailable") end
                end
            end
        end
        if tick then
            lastState=now
            if host() then
                local ids={}
                for id,e in pairs(entities) do if not e.dead and not e.cleanupPending and e.maxHp then ids[#ids+1]=id end end
                table.sort(ids)
                local sent=0
                for offset=1,#ids do
                    local index=(stateCursor+offset-1)%#ids+1
                    local e=entities[ids[index]]
                    local old=e.lastWire
                    local changed=not old or now-(e.lastWireAt or 0)>=2
                    if old then
                        changed=changed or (e.x-old.x)^2+(e.y-old.y)^2+(e.z-old.z)^2>=100 or math.abs(e.yaw-old.yaw)>=2
                        for _,k in ipairs({"hp","action","actionSeq","skill","skillSeq","targetPid","abilityGeneration"}) do
                            if e[k]~=old[k] then changed=true end
                        end
                    end
                    if changed then
                        e.seq=e.seq+1
                        if emit("B_STATE",e,0,false) then
                            e.lastWire={}
                            for _,k in ipairs({"x","y","z","yaw","hp","action","actionSeq","skill","skillSeq","targetPid","abilityGeneration"}) do e.lastWire[k]=e[k] end
                            e.lastWireAt=now
                            sent=sent+1
                        end
                    end
                    if sent>=10 then stateCursor=index; break end
                end
            end
        end
        return true
    end
    function B.onMapLoad()
        if not fence() then return false end
        rebindPending=true
        -- 12-01：换世界后旧 Boss 随旧世界没了，只扔记录、不调销毁（旧指针可能已指向别的对象）
        for _,e in pairs(entities) do
            if e.handle and engine.forget then pcall(engine.forget,e.handle); e.handle,e.cleanupPending=nil,nil
            else destroy(e) end
        end
        if not host() then lastSync,synced=-100,false end
        return true
    end
    function B.byActor(handle)
        if not handle then return nil end
        for _,e in pairs(entities) do
            if e.handle==handle or (type(e.handle)=="table" and e.handle.actor==handle) then return e end
        end
    end
    function B.state(owner,stage)
        if not number(owner,1,2147483647,true) or not stages[stage] then return nil end
        local key=owner..":"..stage
        local e=entities[keys[key]]
        if not e then
            if requests[key] then return {owner=owner,stage=stage,hasHandle=false,queued=true,error="awaiting_authority_spawn"} end
            return nil
        end
        return {id=e.id,owner=e.owner,stage=e.stage,recId=e.rec.id,hp=e.hp,maxHp=e.maxHp,
            hasHandle=not e.dead and alive(e.handle) and not e.cleanupPending,handleActive=not e.dead and alive(e.handle) and not e.cleanupPending,dead=e.dead==true,
            queued=not e.dead and (not alive(e.handle) or e.cleanupPending==true),error=paused and "authority_changed" or e.deathCleanupError or e.assetError or e.packetError or e.abilityError or e.error,
            grantId=e.grant,grantReady=e.grantReady==true,x=e.x,y=e.y,z=e.z,
            abilityGeneration=e.abilityGeneration,abilityComplete=abilities[e.id] and abilities[e.id].complete==true or false,
            abilityCount=abilities[e.id] and abilities[e.id].complete and #abilities[e.id].paths or 0}
    end
    function B.stats()
        local out,streams=0,0
        for _ in pairs(pending) do out=out+1 end
        for _ in pairs(abilities) do streams=streams+1 end
        return {pending=out,abilityStreams=streams}
    end
    function B.errors()
        local result={}
        for _,e in pairs(entities) do
            local reason=paused and "authority_changed" or e.deathCleanupError or e.assetError or e.packetError or e.abilityError or e.error
            if reason then result[#result+1]={id=e.id,owner=e.owner,stage=e.stage,reason=reason} end
        end
        table.sort(result,function(a,b) return a.id<b.id end)
        return result
    end
    function B.stop()
        active,paused=false,false
        local clean=true
        for _,e in pairs(entities) do if not destroy(e) then clean=false end end
        pending,received,receiveMax={},{},{}
        if not clean then return false end
        entities,keys,peers,requests,seen,rates,abilities={},{},{},{},{},{},{}
        return true
    end
    return B
end
