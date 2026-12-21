-- Pure transfer controller. Inventory effects require a durable intent and readback.
-- Scalar journal records contain canonical data, never executable Lua source.
-- env.inventory is the engine inventory facade; env.journal uses dot-call APIs.
-- send(op, asciiPayload) is wrapped/authenticated by the caller's v3 envelope.
-- grant() returns false while queued, true only after durable recipient ACK.
-- saveIdentity() must identify the account/save slot, never the session PID.
-- Closed receipt observations cannot causally prove native save rollback from
-- dust/count/metadata alone; observations() reports these without blocking play.
-- audit/resolve never compensate; adopt_current explicitly accepts a baseline.
-- Durability is limited by the journal storage backend (default flush/close).
local MAX, CHUNK = 65536, 280
local kinds = {weapon=true, shachi=true, accessory=true}
local counts = {prop=true, medicine=true}
local function finite(n) return type(n)=="number" and n==n and n~=math.huge and n~=-math.huge end
local function integer(n) return finite(n) and n>=0 and n%1==0 and n<=2147483647 end
local function itemid(s) return type(s)=="string" and #s>0 and #s<=128 and not s:find("[^A-Za-z0-9_%-%.]") end
local function nonce(s) return type(s)=="string" and #s>0 and #s<=48 and not s:find("[^A-Za-z0-9_]") end
local function encode(v, depth)
    depth = depth or 0
    assert(depth<=12, "data nesting")
    local t=type(v)
    if t=="string" then return "s"..#v..":"..v end
    if t=="boolean" then return v and "t" or "f" end
    if t=="number" then
        assert(finite(v), "nonfinite")
        local s=math.type and math.type(v)=="integer" and tostring(v) or string.format("%.17g",v)
        return "n"..#s..":"..s
    end
    assert(t=="table" and getmetatable(v)==nil, "unsupported data")
    local keys={}
    for k in pairs(v) do
        assert(type(k)=="string" or (integer(k) and k>0), "invalid key")
        keys[#keys+1]=k
    end
    table.sort(keys,function(a,b) return encode(a)<encode(b) end)
    local out={"m",tostring(#keys),":"}
    for _,k in ipairs(keys) do out[#out+1]=encode(k,depth+1); out[#out+1]=encode(v[k],depth+1) end
    return table.concat(out)
end
local function decode(s)
    assert(type(s)=="string" and #s<=MAX, "data size")
    local p,nodes=1,0
    local function parse(depth)
        nodes=nodes+1; assert(depth<=12 and nodes<=12000,"data complexity")
        local tag=s:sub(p,p); p=p+1
        if tag=="t" then return true elseif tag=="f" then return false end
        assert(tag=="s" or tag=="n" or tag=="m","data tag")
        local e=s:find(":",p,true); assert(e and e-p<=7,"data length")
        local ns=s:sub(p,e-1); assert(ns:match("^%d+$") and (#ns==1 or ns:sub(1,1)~="0"),"length syntax")
        local n=tonumber(ns); assert(n<=MAX,"length limit"); p=e+1
        if tag~="m" then
            assert(p+n-1<=#s,"truncated data")
            local v=s:sub(p,p+n-1); p=p+n
            if tag=="n" then v=tonumber(v); assert(finite(v),"number") end
            return v
        end
        local out={}
        for _=1,n do
            local k=parse(depth+1)
            assert(type(k)=="string" or (integer(k) and k>0),"key")
            assert(out[k]==nil,"duplicate key"); out[k]=parse(depth+1)
        end
        return out
    end
    local out=parse(0); assert(p==#s+1 and encode(out)==s,"noncanonical data"); return out
end
local function sum(s)
    local a,b=1,0
    for i=1,#s do a=(a+s:byte(i))%65521; b=(b+a)%65521 end
    return string.format("%08x",b*65536+a)
end
local function hex(s) return (s:gsub(".",function(c) return string.format("%02x",c:byte()) end)) end
local function unhex(s)
    assert(#s%2==0 and not s:find("[^0-9a-f]"),"hex")
    return (s:gsub("..",function(c) return string.char(tonumber(c,16)) end))
end
local function grantid(s) return type(s)=="string" and #s>0 and #s<=160 and not s:find("[^A-Za-z0-9_:%.%-]") end
local function manifest(m, fresh)
    assert(type(m)=="table" and type(m.items)=="table" and integer(m.dust),"manifest")
    local seen,count={},0
    for k in pairs(m) do assert(k=="items" or k=="dust","manifest field") end
    for i,it in ipairs(m.items) do
        count=i; assert(i<=96 and type(it)=="table" and (kinds[it.kind] or (fresh and counts[it.kind])) and itemid(it.id),"item")
        for k in pairs(it) do assert(k=="kind" or k=="id" or k=="snapshot" or (fresh and k=="count"),"item field") end
        local snap=it.snapshot
        if counts[it.kind] then
            assert(snap==nil and integer(it.count) and it.count>=1 and it.count<=1000000 and (it.kind~="medicine" or it.count==1),"count item")
        else
            assert(it.count==nil or (fresh and it.count==1),"unique count")
            assert((fresh and snap==nil) or (type(snap)=="table" and snap.version==1 and snap.kind==it.kind and snap.id==it.id and type(snap.data)=="table" and type(snap.references)=="table"),"snapshot")
        end
        local key=it.kind..":"..it.id; assert(not seen[key],"duplicate item"); seen[key]=encode(it)
    end
    for k in pairs(m.items) do assert(integer(k) and k>=1 and k<=count,"sparse items") end
    assert(#encode(m)<=MAX,"manifest size"); return m,seen
end
local function sameItem(a,b)
    return type(a)=="table" and a.version==b.version and a.kind==b.kind and a.id==b.id and encode(a.data)==encode(b.data)
end
local function factory(env)
    local I,J=assert(env.inventory),assert(env.journal)
    local T,epoch,mid,streams,last={},nil,nil,{},{}
    local bootAudit=false
    local observations={}
    local function pvpEnabled() return not env.enabled or env.enabled()==true end
    local function clock() return env.now and env.now() or 0 end
    local function call(fn,...)
        local ok,a,b=pcall(fn,...); if not ok then return nil,tostring(a) end; return a,b
    end
    local function owner()
        local identity=env.saveIdentity and env.saveIdentity()
        if type(identity)~="string" or #identity<1 or #identity>128 or identity:find("[^A-Za-z0-9_:%.%-]") then return nil end
        return identity
    end
    local function healthy() return J.healthy()==true and I.ready()==true end
    local function scope(r) return owner()~=nil and r.epoch==epoch and r.mid==mid and r.localPid==env.pid() and r.ownerKey==owner() end
    local function blocked()
        for _,r in pairs(J.all()) do if r.phase=="review" and (scope(r) or (env.saveIdentity and r.ownerKey==owner())) then return true end end
        return false
    end
    local function key(victim) return epoch.."_"..mid.."_"..victim.."_1" end
    local function log(s) if env.log then env.log("transfer: "..s) end end
    local function save(r)
        local serial=0; for _,entry in pairs(J.all()) do serial=math.max(serial,entry.serial or 0) end
        r.serial=serial+1
        local ok,err=call(J.put,r.key,r)
        if ok~=true then log("journal blocked: "..tostring(err)); return false end
        return true
    end
    local function review(r,reason)
        r.resume=r.phase; r.phase="review"; r.reason=reason; save(r); return false
    end
    local function send(r,op,m)
        if not scope(r) then return end
        if (op=="X_OFFER" or op=="X_ACCEPT") and not pvpEnabled() then return end
        local raw=encode(m); if #raw>MAX then return end
        local count=math.max(1,math.ceil(#raw/CHUNK)); local hash=sum(raw)
        for i=1,count do
            local data=table.concat({"1",r.epoch,tostring(r.mid),tostring(r.victim),tostring(r.winner),op,tostring(#raw),hash,tostring(count),tostring(i),hex(raw:sub((i-1)*CHUNK+1,i*CHUNK))},"|")
            assert(#data<=850,"frame budget"); env.send("X_PART",data)
        end
    end
    local function sendphase(r)
        if r.role=="debit" and r.phase=="offered" then send(r,"X_OFFER",decode(r.original))
        elseif r.role=="credit" and r.phase=="accepted" then send(r,"X_ACCEPT",decode(r.accepted))
        elseif r.role=="debit" and (r.phase=="committed" or r.phase=="acked") then send(r,"X_COMMIT",decode(r.accepted))
        elseif r.role=="source" and r.phase=="grant_pending" then send(r,"X_AWARD",{grantId=r.grant,manifest=decode(r.original)})
        elseif r.role=="credit" and r.phase=="settled" and not r.grant then send(r,"X_ACK",decode(r.accepted)) end
    end
    local function identity(role,victim,winner)
        return {key=key(victim)..":"..role, tid=key(victim), epoch=epoch,mid=mid,victim=victim,winner=winner,localPid=env.pid(),role=role,ownerKey=owner(),version=1,created=clock(), index=1}
    end
    local function subset(selected,original)
        local _,allowed=manifest(original); manifest(selected)
        if selected.dust>original.dust then return false end
        for _,it in ipairs(selected.items) do if allowed[it.kind..":"..it.id]~=encode(it) then return false end end
        return true
    end
    local function filter(m,partialDust)
        local balance=call(I.dust)
        if not integer(balance) then return nil,"dust unavailable" end
        local reserved,reservedItems=0,{}
        for _,r in pairs(J.all()) do
            if r.ownerKey==owner() and r.role=="credit" and r.accepted and not r.dustReceipt
                and r.phase~="settled" and r.phase~="resolved" and r.phase~="cancelled" then
                local ok,pending=pcall(decode,r.accepted)
                if not ok or not integer(pending.dust) then return nil,"invalid dust reservation" end
                reserved=reserved+pending.dust
                for _,it in ipairs(pending.items) do if kinds[it.kind] then reservedItems[it.kind..":"..it.id]=true end end
            end
        end
        local capacity=math.max(0,2147483647-balance-reserved)
        if not partialDust and m.dust>capacity then return nil,"dust capacity unavailable" end
        local selected={items={},dust=partialDust and math.min(m.dust,capacity) or m.dust}
        for _,it in ipairs(m.items) do
            if counts[it.kind] then
                local amount=I.count and call(I.count,it.kind,it.id)
                if not integer(amount) then return nil,"count unavailable" end
                if it.kind=="prop" or amount==0 then selected.items[#selected.items+1]=it end
            else
                local owned=call(I.owned,it.kind,it.id)
                if owned==nil then return nil,"ownership unavailable" end
                local capacity=true
                if I.canAdd then capacity=call(I.canAdd,it.kind,it.id,it.snapshot)==true end
                if owned==false and capacity and not reservedItems[it.kind..":"..it.id] then selected.items[#selected.items+1]=it end
            end
        end
        return selected
    end
    -- An intent is resumed only from exact before/after inventory evidence.
    local function apply(r)
        if not healthy() or not scope(r) or r.phase=="review" or blocked() then return false end
        local m=decode(r.accepted); local debit=r.role=="debit"
        while r.index<=#m.items do
            local it=m.items[r.index]
            if counts[it.kind] then
                if debit or not r.grant or not I.count or not I.addCount then return review(r,"count authorization/interface") end
                local amount=call(I.count,it.kind,it.id)
                if not integer(amount) then return review(r,"count unavailable") end
                if r.phase~="count_intent" then
                    if it.kind=="medicine" and amount~=0 then return review(r,"medicine ownership changed") end
                    r.countBefore=amount; r.countAfter=amount+it.count; r.phase="count_intent"
                    if not integer(r.countAfter) or not save(r) then return false end
                end
                if amount~=r.countAfter then
                    if amount~=r.countBefore then return review(r,"count ambiguous") end
                    call(I.addCount,it.kind,it.id,it.count)
                    if call(I.count,it.kind,it.id)~=r.countAfter then return review(r,"count readback unconfirmed") end
                end
                r["countAfter_"..r.index]=r.countAfter; r["receipt_"..r.index]=(r.serial or 0)+1
                r.index=r.index+1; r.phase="credit_receipt"; if not save(r) then return false end
            else
            local owned=call(I.owned,it.kind,it.id)
            if owned==nil then return review(r,"ownership unavailable") end
            local current=owned and call(I.snapshot,it.kind,it.id) or nil
            local target=it.snapshot and encode(it.snapshot) or "fresh"
            local intent=r.phase=="debit_intent" or r.phase=="credit_intent"
            if not intent then
                if debit and (not owned or not current or encode(current)~=target) then return review(r,"debit snapshot changed") end
                if not debit and owned then return review(r,"credit ownership conflict") end
                r.phase=debit and "debit_intent" or "credit_intent"
                r.itemBefore=owned; r.itemSnapshot=target
                if not save(r) then return false end
            elseif r.itemSnapshot~=target then return review(r,"intent metadata mismatch") end
            if intent and not it.snapshot and owned then return review(r,"fresh credit ownership ambiguous") end
            local after=(debit and owned==false and I.removed and call(I.removed,it.kind,it.id,it.snapshot)==true) or (not debit and owned and current and it.snapshot and sameItem(current,it.snapshot))
            if not after then
                if (debit and owned and (not current or encode(current)~=target)) or (not debit and owned) then return review(r,"intent ownership ambiguous") end
                if debit then
                    local removed,err=call(I.remove,it.kind,it.id)
                    if removed~=true then return review(r,"remove unconfirmed: "..tostring(err)) end
                else call(I.add,it.kind,it.id,it.snapshot) end
                local got=call(I.owned,it.kind,it.id)
                local snap=got and call(I.snapshot,it.kind,it.id) or nil
                after=(debit and got==false and I.removed and call(I.removed,it.kind,it.id,it.snapshot)==true) or (not debit and got==true and snap and ((it.snapshot and sameItem(snap,it.snapshot)) or (not it.snapshot and snap.version==1 and snap.kind==it.kind and snap.id==it.id and type(snap.data)=="table")))
                if not after then return review(r,"operation readback unconfirmed") end
                if not it.snapshot then r["generated_"..r.index]=encode(snap) end
            end
            r["receipt_"..r.index]=(r.serial or 0)+1
            r.index=r.index+1; r.phase=debit and "debit_receipt" or "credit_receipt"
            if not save(r) then return false end
            end
        end
        if not r.dustReceipt and m.dust>0 then
            local balance=call(I.dust)
            if not integer(balance) then return review(r,"dust unavailable") end
            if r.phase~="dust_intent" then
                if debit and balance<m.dust then return review(r,"dust insufficient") end
                if not debit and m.dust>2147483647-balance then return review(r,"dust capacity changed after durable acceptance") end
                r.dustBefore=balance; r.dustAfter=balance+(debit and -m.dust or m.dust); r.phase="dust_intent"
                if not integer(r.dustAfter) or not save(r) then return false end
            end
            if not integer(r.dustBefore) or not integer(r.dustAfter) or r.dustAfter~=r.dustBefore+(debit and -m.dust or m.dust) then return review(r,"invalid dust intent bounds") end
            if balance~=r.dustAfter then
                if balance~=r.dustBefore then return review(r,"dust ambiguous") end
                call(I.changeDust,debit and -m.dust or m.dust)
                if call(I.dust)~=r.dustAfter then return review(r,"dust readback unconfirmed") end
            end
            r.dustReceipt=true; r.dustSerial=(r.serial or 0)+1; r.phase="dust_receipt"; if not save(r) then return false end
        end
        r.phase=debit and "committed" or "settled"; r.committedAt=r.committedAt or clock()
        if not save(r) then return false end
        if not r.grant then sendphase(r) end
        return true
    end
    function T.ready() return epoch~=nil and owner()~=nil and (env.pid()==env.hostPid() or env.participant(env.pid())==true) and healthy() end
    function T.reset(e,m)
        if not nonce(e) or not integer(m) or m<1 then epoch,mid,streams=nil,nil,{}; return false end
        local changed=e~=epoch or m~=mid
        epoch,mid=e,m
        if changed then streams,last={},{} end
        T.recover(); return T.ready()
    end
    function T.offer(winner)
        local victim=env.pid()
        if not T.ready() or not pvpEnabled() or not env.participant(victim) or blocked() or not integer(winner) or winner==victim or not env.participant(winner) then return false end
        local r=J.get(key(victim)..":debit")
        if r then if r.winner~=winner then return false end; sendphase(r); return r.phase~="review" end
        local equipped,err=call(I.equipped); if type(equipped)~="table" then return false,err end
        local m={items={},dust=call(I.dust)}
        for _,kind in ipairs({"weapon","shachi","accessory"}) do
            if type(equipped[kind])~="table" then return false,"equipped contract" end
            for _,id in ipairs(equipped[kind]) do
                if not itemid(id) then return false,"equipped contract" end
                local snapshot=call(I.snapshot,kind,id); if not snapshot then return false,"snapshot unavailable" end
                m.items[#m.items+1]={kind=kind,id=id,snapshot=snapshot}
            end
        end
        local ok=pcall(manifest,m); if not ok then return false,"invalid manifest" end
        r=identity("debit",victim,winner); r.phase="offered"; r.original=encode(m)
        if not save(r) then return false end; sendphase(r); return true
    end
    local function message(from,op,m,victim,winner)
        if from~=victim and from~=winner then return false end
        if not env.participant(winner) or victim==winner then return false end
        local me=env.pid()
        if op=="X_AWARD" or op=="X_AWARD_ACK" then
            if type(m)~="table" or not grantid(m.grantId) then return false end
            for field in pairs(m) do if field~="grantId" and field~="manifest" then return false end end
            manifest(m.manifest,true)
            if op=="X_AWARD" and from==env.hostPid() and victim==from and winner==me then
                if not T.awards(m.grantId,me,m.manifest) then return false end
                local r=identity("credit",victim,winner); send(r,"X_AWARD_ACK",m); return true
            elseif op=="X_AWARD_ACK" and me==env.hostPid() and from==winner and victim==me then
                local r=J.get(epoch.."_"..mid.."_source_"..m.grantId)
                if not r or r.winner~=winner or r.original~=encode(m.manifest) then return false end
                if r.phase=="grant_settled" then return true end
                if r.phase~="grant_pending" then return false end
                r.phase="grant_settled"; return save(r)
            end
            return false
        end
        if not env.participant(victim) then return false end
        if (op=="X_OFFER" or op=="X_ACCEPT") and not pvpEnabled() then return false end
        manifest(m)
        if op=="X_OFFER" and from==victim and me==winner then
            local k=key(victim)..":credit"; local r=J.get(k)
            if r then
                if r.winner~=winner or r.original~=encode(m) then return false end
                sendphase(r); return true
            end
            local selected=filter(m,true); if not selected then return false end
            r=identity("credit",victim,winner); r.phase="accepted"; r.original=encode(m); r.accepted=encode(selected)
            if not save(r) then return false end; sendphase(r); return true
        elseif op=="X_ACCEPT" and from==winner and me==victim then
            local r=J.get(key(victim)..":debit")
            if not r or r.winner~=winner or not subset(m,decode(r.original)) then return false end
            if r.accepted and r.accepted~=encode(m) then return false end
            if r.phase=="offered" then r.accepted=encode(m); r.phase="debit_ready"; if not save(r) then return false end; return apply(r) end
            sendphase(r); return true
        elseif op=="X_COMMIT" and from==victim and me==winner then
            local r=J.get(key(victim)..":credit")
            if not r or r.winner~=winner or r.accepted~=encode(m) then return false end
            if r.phase=="accepted" then r.phase="credit_ready"; if not save(r) then return false end; return apply(r) end
            sendphase(r); return true
        elseif op=="X_ACK" and from==winner and me==victim then
            local r=J.get(key(victim)..":debit")
            if not r or r.winner~=winner or r.accepted~=encode(m) or (r.phase~="committed" and r.phase~="acked") then return false end
            if r.phase=="acked" then return true end
            r.phase="acked"; return save(r)
        end
        return false
    end
    function T.onMessage(from,op,data)
        if not T.ready() or op~="X_PART" or not integer(from) or from==env.pid() or (not env.participant(from) and from~=env.hostPid()) or type(data)~="string" or #data>850 then return false end
        local fields={}
        for f in (data.."|"):gmatch("([^|]*)|") do fields[#fields+1]=f end
        if #fields~=11 then return false end
        local version,e,ms,vs,ws,inner,ls,hash,ns,is,chunk=table.unpack(fields)
        local m,v,w,len,n,i=tonumber(ms),tonumber(vs),tonumber(ws),tonumber(ls),tonumber(ns),tonumber(is)
        if version~="1" or e~=epoch or m~=mid or ms~=tostring(m) or vs~=tostring(v) or ws~=tostring(w) or ls~=tostring(len) or ns~=tostring(n) or is~=tostring(i)
            or not integer(v) or not integer(w) or v==w or (from~=v and from~=w)
            or not integer(len) or len<1 or len>MAX or not integer(n) or n~=math.ceil(len/CHUNK) or not integer(i) or i<1 or i>n
            or not hash:match("^[0-9a-f]+$") or #hash~=8 or not ({X_OFFER=true,X_ACCEPT=true,X_COMMIT=true,X_ACK=true,X_AWARD=true,X_AWARD_ACK=true})[inner]
            or #chunk~=2*math.min(CHUNK,len-(i-1)*CHUNK) or chunk:find("[^0-9a-f]") then return false end
        local signature=table.concat({e,ms,vs,ws,inner,ls,hash,ns},"|")
        local stream=streams[from]
        if i==1 then
            if not stream then
                local count=0; for _ in pairs(streams) do count=count+1 end
                if count>=64 then return false end
            end
            stream={signature=signature,next=1,parts={},at=clock()}; streams[from]=stream
        end
        if not stream or stream.signature~=signature or stream.next~=i then streams[from]=nil; return false end
        stream.parts[i]=unhex(chunk); stream.next=i+1
        if i<n then return true end
        streams[from]=nil
        local raw=table.concat(stream.parts)
        if #raw~=len or sum(raw)~=hash then return false end
        local ok,result=pcall(function() return message(from,inner,decode(raw),v,w) end)
        if not ok then log("rejected data: "..tostring(result)); return false end
        return result
    end
    function T.audit()
        if not owner() or not healthy() then return false end
        observations={}
        local expected,latestDust,inFlight,dustInFlight={},nil,{},false
        local function item(k,entry)
            if not expected[k] or expected[k].seq<entry.seq then expected[k]=entry end
        end
        for _,r in pairs(J.all()) do
            if scope(r) or (env.saveIdentity and r.ownerKey==owner()) then
                if r.baseline then
                    local ok,base=pcall(decode,r.baseline)
                    if not ok then return review(r,"audit invalid baseline") end
                    for k,v in pairs(base) do item(k,{seq=r.serial,owned=v.owned,snapshot=v.snapshot,kind=v.kind,id=v.id,amount=v.amount,record=r}) end
                    if not latestDust or latestDust.seq<r.serial then latestDust={seq=r.serial,value=r.baselineDust,record=r} end
                elseif r.accepted and r.role~="source" then
                    local ok,m=pcall(decode,r.accepted)
                    if not ok then return review(r,"audit invalid manifest") end
                    if r.phase=="debit_intent" or r.phase=="credit_intent" or r.phase=="count_intent" then
                        local current=m.items[r.index]
                        if current then inFlight[current.kind..":"..current.id]=true end
                    elseif r.phase=="dust_intent" then dustInFlight=true end
                    for i,it in ipairs(m.items) do
                        local seq=r["receipt_"..i]
                        if seq then
                            local snap=it.snapshot or (r["generated_"..i] and decode(r["generated_"..i]))
                            item(it.kind..":"..it.id,{seq=seq,owned=r.role=="credit",snapshot=snap,kind=it.kind,id=it.id,amount=r["countAfter_"..i],record=r})
                        end
                    end
                    if r.dustReceipt and r.dustSerial and (not latestDust or latestDust.seq<r.dustSerial) then latestDust={seq=r.dustSerial,value=r.dustAfter,record=r} end
                end
            end
        end
        local good=true
        for _,v in pairs(expected) do
            local got
            if not counts[v.kind] then got=call(I.owned,v.kind,v.id) end
            local snap=got and call(I.snapshot,v.kind,v.id) or nil
            local mismatch,critical
            if counts[v.kind] then
                mismatch=not I.count or call(I.count,v.kind,v.id)~=v.amount
            else
                local refsClear=not v.owned and got==false and I.removed and call(I.removed,v.kind,v.id,v.snapshot)==true
                mismatch=got~=v.owned or (got and (not snap or not v.snapshot or not sameItem(snap,v.snapshot))) or (not v.owned and not refsClear)
                -- Missing credited uniques or the exact pre-debit instance are
                -- ambiguous save rollback evidence, not proof of a causal rollback.
                critical=got==nil or (v.owned and got==false) or (not v.owned and got==false and not refsClear)
                    or (not v.owned and got==true and snap and v.snapshot and encode(snap)==encode(v.snapshot))
            end
            if mismatch and not inFlight[v.kind..":"..v.id] then
                if critical then
                    if v.record.phase~="review" then review(v.record,"audit possible save rollback or unique ownership ambiguity") end
                    good=false
                else
                    observations[#observations+1]={key=v.record.key,kind=v.kind,id=v.id,reason="native metadata/count changed; cause unproven",informational=true}
                end
            end
        end
        if latestDust and not dustInFlight and call(I.dust)~=latestDust.value then
            -- Native earnings/spending and a save rollback can have identical
            -- balances. Without a real save revision, equality is not evidence.
            observations[#observations+1]={key=latestDust.record.key,kind="dust",reason="native balance changed; cause unproven",informational=true}
        end
        return good and not blocked()
    end
    function T.observations() return decode(encode(observations)) end
    function T.resolve(id,action)
        local r=type(id)=="string" and J.get(id) or nil
        if not r or r.phase~="review" or not (scope(r) or (env.saveIdentity and r.ownerKey==owner())) or not healthy() then return false end
        if action=="recheck" then
            if not r.reason or not r.reason:match("^audit ") then return false end
            r.phase=r.resume; r.reason=nil; if not save(r) then return false end
            T.audit(); return J.get(id).phase~="review"
        elseif action=="adopt_current" then
            local base={}; local m=r.accepted and decode(r.accepted) or {items={}}
            for _,it in ipairs(m.items) do
                if counts[it.kind] then
                    local amount=I.count and call(I.count,it.kind,it.id); if not integer(amount) then return false end
                    base[it.kind..":"..it.id]={kind=it.kind,id=it.id,amount=amount}
                else
                    local owned=call(I.owned,it.kind,it.id); if type(owned)~="boolean" then return false end
                    local s=owned and call(I.snapshot,it.kind,it.id) or nil
                    if owned and not s then return false end
                    base[it.kind..":"..it.id]={kind=it.kind,id=it.id,owned=owned,snapshot=s or false}
                end
            end
            local dust=call(I.dust); if not finite(dust) then return false end
            r.baseline=encode(base); r.baselineDust=dust; r.phase="resolved"; r.reason="explicit current state accepted; no replay"
            return save(r)
        end
        return false
    end
    function T.recover()
        if not epoch or not owner() or not healthy() then return false end
        local initial=bootAudit~=owner()
        if initial then bootAudit=owner(); T.audit() end
        if blocked() then return false end
        for _,r in pairs(J.all()) do
            if scope(r) and r.version==1 then
                if r.phase=="debit_ready" or r.phase=="credit_ready" or r.phase=="debit_intent" or r.phase=="credit_intent" or r.phase=="debit_receipt" or r.phase=="credit_receipt" or r.phase=="dust_intent" or r.phase=="dust_receipt" or r.phase=="count_intent" then
                    local ok,err=pcall(apply,r); if not ok then review(r,"recovery invalid: "..tostring(err)) end
                end
            end
        end
        if initial then T.audit() end
        return not blocked()
    end
    function T.step(tn)
        tn=finite(tn) and tn or clock()
        for peer,s in pairs(streams) do if tn-s.at>10 then streams[peer]=nil end end
        -- 12-21 实测 2.2 ms/秒：T.ready() 每次逐张读背包表，而真实转移默认关、账本里没有要发的。先看账本（纯 Lua），没有待发的就不读背包
        local todo=false
        for _,r in pairs(J.all()) do
            if (not r.grant or r.role=="source") and (r.phase=="offered" or r.phase=="accepted" or r.phase=="committed" or r.phase=="grant_pending") then todo=true; break end
        end
        if not todo then return true end
        if not T.ready() then return false end
        for k,r in pairs(J.all()) do
            if scope(r) and (not r.grant or r.role=="source") then
                if r.phase=="offered" and tn-r.created>30 then r.phase="cancelled"; save(r)
                elseif (r.phase=="offered" or r.phase=="accepted" or r.phase=="committed" or r.phase=="grant_pending") and (not last[k] or tn-last[k]>=2) then
                    last[k]=tn; sendphase(r)
                end
            end
        end
        return true
    end
    function T.pending()
        local out={}
        for _,r in pairs(J.all()) do
            if r.phase~="settled" and r.phase~="acked" and r.phase~="cancelled" and r.phase~="grant_settled" and r.phase~="resolved" then
                r.inScope=scope(r); r.requiresIdentity=owner()==nil
                out[#out+1]=r
            end
        end
        table.sort(out,function(a,b) return a.key<b.key end); return out
    end
    function T.busy()
        for _,r in ipairs(T.pending()) do
            if r.inScope and r.phase~="review" and clock()-(r.committedAt or r.created)<=30 then return true end
        end
        return false
    end
    function T.awards(grantId,recipient,m)
        if not T.ready() or blocked() or not grantid(grantId) or recipient~=env.pid() then return false end
        local ok=pcall(manifest,m,true); if not ok then return false end
        local k=epoch.."_"..mid.."_award_"..recipient.."_"..grantId
        local r=J.get(k)
        if r then return r.original==encode(m) and r.phase=="settled" end
        local selected=filter(m); if not selected then return false end
        r=identity("credit",recipient,recipient); r.key=k; r.grant=grantId; r.original=encode(m); r.accepted=encode(selected); r.phase="credit_ready"
        if not save(r) then return false end; return apply(r)
    end
    function T.grant(grantId,recipient,m)
        if not T.ready() or blocked() or env.pid()~=env.hostPid() or not grantid(grantId) or not integer(recipient) or not env.participant(recipient) then return false end
        if recipient==env.pid() then return T.awards(grantId,recipient,m) end
        if not pcall(manifest,m,true) then return false end
        if #encode({grantId=grantId,manifest=m})>MAX then return false end
        local k=epoch.."_"..mid.."_source_"..grantId
        local r=J.get(k)
        if r then
            if r.original~=encode(m) or r.winner~=recipient then return false end
            sendphase(r); return r.phase=="grant_settled"
        end
        r=identity("source",env.pid(),recipient); r.key=k; r.grant=grantId; r.original=encode(m); r.phase="grant_pending"
        if not save(r) then return false end; sendphase(r); return false
    end
    return T
end
return factory
