-- Native royale adapter. Persist the returned complete snapshot before mutation.
-- 拆分大文件（docs/SPLIT_FILES.md）：整段原样搬出去的同目录子文件。原位置写 local a, b = PART("子文件名", { 用到的局部变量 })，
-- 子文件形如 return function(P__) … return 段外要用的名字 end，返回值原样交回来。先按本文件所在目录载入，再试 mod 宿主给的 M.require（玩法 mod 用 M.require 载入时），最后 require；载不进来直接报错。
local PART_MOD = ...     -- 玩法 mod 的文件经宿主 M.require 载入时，这里是 M（它的 require 按 mod 自己的目录找）
local PART_DIR = (function()
    local info = debug and debug.getinfo and debug.getinfo(1, "S")
    local s = info and info.source or ""
    return s:sub(1, 1) == "@" and s:sub(2):match("^(.*)[/\\]") or nil
end)()
local function PART(name, P)
    local ok, mk = false, nil
    if PART_DIR then ok, mk = pcall(dofile, PART_DIR .. "/" .. name .. ".lua") end
    if not (ok and type(mk) == "function") and type(PART_MOD) == "table" and type(PART_MOD.require) == "function" then
        local okM, mkM = pcall(PART_MOD.require, name)
        if okM and type(mkM) == "function" then ok, mk = okM, mkM else mk = tostring(mk) .. " / " .. tostring(mkM) end
    end
    if not (ok and type(mk) == "function") then
        local ok2, mk2 = pcall(require, name)
        if ok2 and type(mk2) == "function" then ok, mk = ok2, mk2 elseif not ok then mk = tostring(mk) .. " / " .. tostring(mk2) end
    end
    if not (ok and type(mk) == "function") then error("少了 " .. name .. ".lua 或载入失败：" .. tostring(mk)) end
    return mk(P)
end
return function(env)
local BOX__ = {}     -- 装箱：selectorCache selectorPhase（拆分大文件：运行中会被重新赋值的状态装在这张表里，各个拆出去的文件共用，docs/SPLIT_FILES.md）
    local G=assert(env.G,"existing game helpers required")
    local E,I,B={},{},{}
    -- 12-01 诊断（只记日志，不改行为）：切回真实存档换关卡时游戏崩在 PBZ.exe+0x128678c（11-30 16:12 / 17:32、12-01 18:42 三次，
    -- 游戏销毁一张 TMap<FName, FString/TArray> 时它的数据已被释放）。记下这个世界里模组动过的游戏容器 / 生成销毁的对象，
    -- 换世界前（ROY.dropWorldRefs → E.touchReport）连同此刻几个容器的大小写进日志，再崩时和没崩的几次对比。全局表：宝箱模块也往里记。
    local TOUCH=rawget(_G,"PBZ_ROY_TOUCH")
    -- 12-08 §521 2b 基础包有通用的登记（mp.world.touch，同一套 n / last / live / mark / spawn）就用它；宝箱模块照旧按全局名找，指向同一张表
    if env.world and type(env.world.touch)=="table" and env.world.touch.mark then
        TOUCH=env.world.touch
        rawset(_G,"PBZ_ROY_TOUCH",TOUCH)
    end
    if type(TOUCH)~="table" then
        TOUCH={n={},last={},live=setmetatable({},{__mode="k"}),t0=os.time()}
        rawset(_G,"PBZ_ROY_TOUCH",TOUCH)
        function TOUCH.mark(kind,detail,k)
            TOUCH.n[kind]=(TOUCH.n[kind] or 0)+(k or 1)
            if detail~=nil then TOUCH.last[kind]=tostring(detail) end
        end
        function TOUCH.spawn(kind,a)
            TOUCH.mark("生成 "..kind)
            if a~=nil then pcall(function() TOUCH.live[a]=kind end) end
        end
    end
    E.touch=TOUCH
    B.ADOPT_NATIVE=false      -- 11-29：接管游戏现成的怪会把锁血 / 阵营改动留在存档世界里（用户存档里出现打不死的怪），关掉
    local function un(v) local ok,r=pcall(function() return v:get() end); if ok then return r end; return v end
    local function p(o,k) if G.rawProp then return G.rawProp(o,k) end; local ok,v=pcall(function() return o[k] end); if ok then return v end end
    local function valid(o) return o~=nil and (not G.valid or G.valid(o)) end
    local function name(v) v=un(v); if type(v)=="string" then return v end; local ok,r=pcall(function() return v:ToString() end); return ok and r or tostring(v) end
    local function fn(s) return (G.FName or FName)(s) end
    local function bp() if G.backpack then return G.backpack() end; return (G.FindFirstOf or FindFirstOf)("PBZBackPackSubsystem") end
    local maps={weapon="MainWeaponInfos",shachi="ShaqiWeaponInfos",accessory="Accessories"}
    -- Exact complete UObject schemas in the shipped cdbc0b66c usmap; DateTime.Ticks is int64.
    local fields={
        weapon={"WeaponLevel","ReincarnationCount","AcquiredCycle","FirstAcquiredCycle","bAlreadySnapSoul","DirtyTime"},
        shachi={"bDirty","ShaChiWeaponLevel","ReincarnationCount","AcquiredCycle","FirstAcquiredCycle","SnapSoulCycle","DirtyTime","bAlreadySnapSoul","bHasUIRedPoint"},
        accessory={"CurrentLevel","ReincarnationCount","AcquiredCycle","DirtyTime","bHasUIRedPoint","bGrantedByEntitlement"},
    }
    local paths={weapon={"MainWeapons","ZlgwSavedMainWeapons","EquippedSnapshot.SavedMainWeapons"},shachi={"ShaqiWeapons","ZlgwSavedShaqiWeapons","EquippedSnapshot.SavedShaqiWeapons"},accessory={"AssemblyAccessory","ZlgwSavedAssemblyAccessory"}}
    local function locate(root,path)
        local h,k=root,nil
        for part in path:gmatch("[^.]+") do if k then h=p(h,k) end; k=part end
        return h,k
    end
    local function each(arr,cb)
        assert(arr,"missing reference array")
        arr:ForEach(function(k,v) cb(un(k),un(v),v) end)
    end
    local function value(kind,id)
        local m=assert(p(bp(),assert(maps[kind],"invalid kind")),"missing map")
        local contains=m:Contains(fn(id)); assert(type(contains)=="boolean","unknown ownership")
        if not contains then return nil end
        local obj=un(m:Find(fn(id))) -- Find throws on absent keys in real UE4SS.
        assert(valid(obj),"invalid owned object"); return obj
    end
    function I.owned(kind,id)
        local ok,v=pcall(value,kind,id); if not ok then return nil,tostring(v) end; return v~=nil
    end
    local function refname(v)
        v=un(v); assert(v~=nil,"missing equipment reference")
        if type(v)=="string" then return v end
        local result=v:ToString(); assert(type(result)=="string","unreadable equipment reference"); return result
    end
    local function refs(kind,id)
        local r,sub={},bp()
        for _,path in ipairs(assert(paths[kind])) do
            local h,k=locate(sub,path)
            each(p(h,k),function(index,v) if refname(v)==id then r[#r+1]={path=path,index=index} end end)
        end
        for _,path in ipairs(kind=="weapon" and {"CurrentMainWeaponID","EquippedSnapshot.SavedCurrentMainWeaponID"} or {}) do
            local h,k=locate(sub,path); if refname(p(h,k))==id then r[#r+1]={path=path} end
        end
        return r
    end
    function I.ready()
        local ok,err=pcall(function()
            local sub=assert(bp(),"no backpack")
            for _,k in pairs(maps) do local m=assert(p(sub,k)); assert(type(m:Contains(fn("None")))=="boolean"); assert(m.Remove and m.Find and m.ForEach) end
            for kind in pairs(paths) do refs(kind,"None") end
        end)
        return ok,not ok and tostring(err) or nil
    end
    function I.snapshot(kind,id)
        local ok,r=pcall(function()
            local obj=value(kind,id); if not obj then return nil end
            local data={}
            for _,k in ipairs(fields[kind]) do
                local v=p(obj,k); assert(v~=nil,"missing field "..k)
                if k=="DirtyTime" then data[k]={Ticks=tostring(assert(p(v,"Ticks")))}
                else assert(type(v)=="boolean" or type(v)=="number",k); data[k]=v end
            end
            local selections={}
            local selected=kind=="weapon" and {"CurrentWeaponIndex","EquippedSnapshot.SavedCurrentWeaponIndex"}
                or kind=="shachi" and {"CurrentShaqiWeaponIndex","EquippedSnapshot.SavedCurrentShaqiWeaponIndex"} or {}
            for _,path in ipairs(selected) do
                local h,k=locate(bp(),path); local v=p(h,k)
                assert(math.type(v)=="integer","missing selection "..path); selections[path]=v
            end
            return {version=1,kind=kind,id=id,data=data,references=refs(kind,id),selections=selections}
        end)
        if ok then return r end; return nil,tostring(r)
    end
    local function setref(root,r,id)
        local h,k=locate(root,r.path)
        if r.index~=nil then
            local arr=assert(p(h,k)); local found=false
            each(arr,function(i,_,remote)
                if i==r.index then
                    if type(remote)=="table" or type(remote)=="userdata" then remote:set(fn(id))
                    else arr[i]=fn(id) end
                    found=true
                end
            end)
            assert(found,"missing reference slot")
        else h[k]=fn(id) end
    end
    local function run(f) local ok,err=pcall(f); return ok,not ok and tostring(err) or nil end
    function I.removed(kind,id,snapshot)
        return run(function()
            assert(maps[kind],"invalid kind")
            if snapshot then assert(snapshot.kind==kind and snapshot.id==id,"snapshot identity mismatch") end
            assert(I.owned(kind,id)==false,"ownership is present or unknown")
            assert(#refs(kind,id)==0,"stale equipment references")
            if kind=="accessory" then assert(bp():IsEquipAccessory(fn(id))==false,"accessory equipped state present or unknown") end
        end)
    end
    function I.remove(kind,id)
        return run(function()
            local sub=assert(bp()); local before=refs(kind,id)
            if kind=="accessory" then
                for _,r in ipairs(before) do if r.path=="AssemblyAccessory" then sub:TakeOffAccessory(r.index) end end
                for _,r in ipairs(refs(kind,id)) do assert(r.path~="AssemblyAccessory","still assembled") end
                assert(sub:IsEquipAccessory(fn(id))==false,"still equipped")
                sub.Accessories:Remove(fn(id)); TOUCH.mark("背包 Accessories:Remove",id)
            elseif I.owned(kind,id)==true then sub:RemoveWeaponByID(fn(id),kind=="weapon") end
            assert(I.owned(kind,id)==false,"removal ownership mismatch")
            for _,r in ipairs(refs(kind,id)) do setref(sub,r,"None") end
            local complete,why=I.removed(kind,id); assert(complete,why)
        end)
    end
    local function validate(s,kind,id)
        assert(s and s.version==1 and s.kind==kind and s.id==id,"complete snapshot required")
        for _,k in ipairs(assert(fields[kind])) do
            local v=s.data[k]
            if k=="DirtyTime" then assert(type(v)=="table" and type(v.Ticks)=="string" and v.Ticks:match("^%-?%d+$") and math.tointeger(v.Ticks),"invalid ticks")
            elseif k:sub(1,1)=="b" then assert(type(v)=="boolean",k)
            else assert(math.type(v)=="integer",k) end
        end
    end
    function I.add(kind,id,s)
        return run(function()
            if s then validate(s,kind,id) else assert(I.owned(kind,id)==false,"fresh loot already owned") end
            if I.owned(kind,id)==false then
                if kind=="accessory" then bp():PushAccessoryToInventory(fn(id),false)
                else bp():AddWeaponItem(fn(id),kind=="weapon",false,true,false) end
            end
            local obj=assert(value(kind,id),"native add did not grant item")
            if not s then assert(I.snapshot(kind,id),"fresh loot instance unreadable"); return end
            for _,k in ipairs(fields[kind]) do
                if k=="DirtyTime" then obj.DirtyTime.Ticks=math.tointeger(s.data[k].Ticks) else obj[k]=s.data[k] end
            end
            local got=assert(I.snapshot(kind,id))
            for _,k in ipairs(fields[kind]) do
                if k=="DirtyTime" then assert(got.data[k].Ticks==s.data[k].Ticks,"ticks mismatch")
                else assert(got.data[k]==s.data[k],"instance restore mismatch: "..k) end
            end
        end)
    end
    function I.restoreReferences(s)
        return run(function()
            validate(s,s.kind,s.id); assert(I.owned(s.kind,s.id)==true)
            for _,r in ipairs(s.references or {}) do
                local allowed=false
                for _,path in ipairs(paths[s.kind]) do if path==r.path then allowed=true end end
                if s.kind=="weapon" and (r.path=="CurrentMainWeaponID" or r.path=="EquippedSnapshot.SavedCurrentMainWeaponID") then allowed=true end
                assert(allowed,"unknown reference path")
                if r.path=="AssemblyAccessory" then bp():AssembleAccessory(fn(s.id),r.index) else setref(bp(),r,s.id) end
            end
            local allowedSelections=s.kind=="weapon" and {CurrentWeaponIndex=true,["EquippedSnapshot.SavedCurrentWeaponIndex"]=true}
                or s.kind=="shachi" and {CurrentShaqiWeaponIndex=true,["EquippedSnapshot.SavedCurrentShaqiWeaponIndex"]=true} or {}
            for path,v in pairs(s.selections or {}) do
                assert(allowedSelections[path] and math.type(v)=="integer","invalid selection")
                local h,k=locate(bp(),path); h[k]=v; assert(p(h,k)==v,"selection restore mismatch")
            end
            local got=refs(s.kind,s.id)
            for _,r in ipairs(s.references or {}) do
                local found=false; for _,v in ipairs(got) do if r.path==v.path and r.index==v.index then found=true end end
                assert(found,"reference restore mismatch")
            end
        end)
    end
    function I.equipped()
        local out={weapon={},shachi={},accessory={}}
        local current={weapon="MainWeapons",shachi="ShaqiWeapons",accessory="AssemblyAccessory"}
        for kind,path in pairs(current) do
            local seen={}
            each(p(bp(),path),function(_,v)
                local id=name(v)
                if id~="" and id~="None" and not seen[id] and I.owned(kind,id)==true then
                    out[kind][#out[kind]+1]=id; seen[id]=true
                end
            end)
        end
        return out
    end
    function I.canAdd(kind,id)
        if not maps[kind] then return false,"invalid kind" end
        local own,err=I.owned(kind,id)
        if own==nil then return false,err end
        -- These inventories are unique-ID TMaps, not count-limited backpack slots.
        return not own,own and "already owned" or nil
    end
    function I.list(kind)
        local ids={}; p(bp(),assert(maps[kind])):ForEach(function(k) ids[#ids+1]=name(k) end); table.sort(ids); return ids
    end
    function I.dust() return tonumber(p(G.getP1(),"ConsciousnessDust")) end
    function I.changeDust(delta)
        local before=I.dust()
        delta=type(delta)=="number" and math.tointeger(delta) or nil
        if not before or not delta or before+delta<0 or before+delta>2147483647 then return false,"invalid dust" end
        return run(function() G.getP1():ChangeDustNumInternal(delta); assert(I.dust()==before+delta,"dust mismatch") end)
    end
    function I.count(kind,id)
        local ok,n=pcall(function()
            local field=kind=="prop" and "Inventories" or kind=="medicine" and "MedicineInfos"
            assert(field,"invalid count kind")
            local m=assert(p(bp(),field)); if not m:Contains(fn(id)) then return 0 end
            if kind=="medicine" then return 1 end
            return assert(p(un(m:Find(fn(id))),"CurrentAmount"))
        end)
        if ok then return n end; return nil,tostring(n)
    end
    function I.addCount(kind,id,count)
        return run(function()
            assert(math.type(count)=="integer" and count>0,"invalid count")
            local before=assert(I.count(kind,id))
            if kind=="medicine" then assert(before==0 and count==1,"medicine is unique unlock"); (function() if not pcall(function() bp():PushMedicineToInventory(fn(id),false,false) end) then bp():PushMedicineToInventory(fn(id),false) end end)(); pcall(function() local e=un(p(bp(),"MedicineInfos"):Find(fn(id))); local mx=math.max(1,tonumber(e.MaxTime) or 1); e:SetCurrentTime(mx); pcall(function() e:SetDisplayTime(mx) end) end)
            else assert(before+count<=2147483647,"count overflow"); bp():AddPropsToBackPack(count,fn(id),false) end
            assert(I.count(kind,id)==before+count,"native counted grant mismatch")
        end)
    end
    function E.inventory() return I end
    local occupied,entities={},{}
    -- 11-30：模组自己生成的 actor（Boss / 小怪）一生成就记下地址，"清自带怪"不会把半路的当成自带怪删掉
    local spawnedAddr={}
    local function claimAddr(a) pcall(function() spawnedAddr[a:GetAddress()]=true end) end
    function E.isOurs(addr) return addr~=nil and spawnedAddr[addr]==true end
    local function actor(h) return h and h.actor end
    local function capture(a)
        local hp,hpBase=G.attrOf(a,"Health")
        local maxHp,maxBase=G.attrOf(a,"Health_Max")
        local minHp,minBase=G.attrOf(a,"Health_Min")
        local brain=p(p(a,"Controller"),"BrainComponent")
        local faction=G.factionName(a); assert(type(faction)=="string" and faction~="?","native faction unreadable")
        local prior={faction=faction,hp=hp,hpBase=hpBase,maxHp=maxHp,maxBase=maxBase,minHp=minHp,minBase=minBase,
            position=a:K2_GetActorLocation(),rotation=a:K2_GetActorRotation(),hidden=a:IsHidden(),collision=a:GetActorEnableCollision(),brain=brain}
        local movement=p(a,"CharacterMovement")
        if valid(movement) then
            prior.movementMode=assert(p(movement,"MovementMode"),"native movement mode unreadable")
            prior.customMovementMode=assert(p(movement,"CustomMovementMode"),"native custom movement mode unreadable")
        end
        if valid(brain) then
            prior.brainTick=brain:IsComponentTickEnabled()
            prior.brainRunning=brain:IsRunning()
            prior.brainPaused=brain:IsPaused()
        end
        return prior
    end
    local function restoreAttr(a,key,cur,base)
        if cur~=nil then assert(G.setAttr(a,key,cur),"restore "..key) end
        if base~=nil and base~=cur then assert(G.setAttrBase and G.setAttrBase(a,key,base),"restore base "..key) end
    end
    function B.exists(h) return valid(actor(h)) and not h.removed end
    function B.actorId(h) return B.exists(h) and G.pathOf(actor(h)) or nil end
    -- 12-02 用户"刷出来的玉妖不打人、只朝玩家走，杀气见底也不破防"：藏进实例池（B.park / E.mobPark）时取消"全部"技能，
    -- 把游戏的常驻技能 GA_SpaceState / GA_LocomotionDriver_3DDefault / GA_CommonUtilitiesPassive / GA_MobUtilitiesPassive
    -- 也取消了，它们结束就被移除、放出来不会回来 → 身上没有 CharacterState.Space.Ground，攻击 / 闪避 / 架势
    -- （ActivationRequiredTags 要它）全部激活失败，AI 选了目标只会走过去。游戏里用 PBZ_AgentCtl 给玉妖补回这四个后立刻出招。
    -- 藏起来只取消招式，常驻的（这几个 + 名字带 Passive 的）不碰。死亡 / 销毁照旧全取消
    -- 12-08 §523 包 4：基础包适配层有同一份（G.notResident / aiStop / compTick，pbz_game_tools.lua）就用它；老基础包没有 = 下面照旧
    local function notResident(short)
        if G.notResident then return G.notResident(short) end
        short=tostring(short or "")
        return not (short=="GA_SpaceState" or short:find("LocomotionDriver",1,true) or short:find("Passive",1,true))
    end
    E.notResident=notResident
    local function stop(a)
        if G.aiStop then G.aiStop(a,"PBZ royale replica"); return end      -- 出错照样抛给调用方（同下面）
        local brain=p(p(a,"Controller"),"BrainComponent")
        if valid(brain) then brain:StopLogic("PBZ royale replica"); brain:SetComponentTickEnabled(false) end
    end
    -- 12-01 卡顿（用户："死亡后传送到新铃铛之后经常卡 1-2 秒"）：日志 17:38 / 17:40 / 17:44 三次 4 秒长帧都是生成彭猛——
    -- 别的图的 Boss 蓝图庞镇没加载，LoadAsset + SpawnActor 同步读几秒；走远就销毁、过一两分钟蓝图被回收，下次走近又读一遍。
    -- 现在：Boss 走远 / 脱战 / 换角色不销毁，藏起来停 AI 放进实例池（B.park），下次同一种 Boss 直接从池里拿（B.spawn 先查池）；
    -- 实例一直在，蓝图就不会被回收（游戏没有 AddToRootSet）。开局按种子把这局要出的 Boss 先各生成一只放池里（B.prewarm）。
    -- 只有死了（retire）/ 对局结束（B.flushParked）才真销毁。
    local clearGrantedAbility      -- 下面 B.park 要用，定义在后面（applyAbilities 那段）
    local pool={}          -- 类路径 → { 句柄… }（藏着、停了 AI）
    B.pool=pool
    local function poolKey(rec) return rec.path or rec.class_path or rec.cls end
    local function compTick(a,on)
        if G.compTick then return G.compTick(a,on) end
        for _,k in ipairs({"Mesh","CharacterMovement"}) do
            local c=p(a,k)
            if valid(c) then pcall(function() c:SetComponentTickEnabled(on) end) end
        end
        pcall(function() a:SetActorTickEnabled(on) end)
    end
    -- 12-03 用户截图"什么东西在天上互相打"：开局预载的 Boss（B.prewarm）和留类的小怪（MS.WARM）都在人头顶 30 米生成、原地藏起来，
    -- 只停一次 AI。游戏会自己把停掉的 AI 再跑起来（替身那边 E.stopReplica 早就见过），00:38 那局藏进池的新娘阿花 30 秒后就出来砍人、
    -- 荡秽召出了人偶，几只 Chaotic 的 Boss 在天上互殴。现在：藏起来先挪到原地正下方 PARK_DROP 深处（醒了也碰不到人、看不见），
    -- 之后 E.parkStep 轮流看每只（每只 PARK_CHECK 秒一次）：AI 又跑起来 / 露出来 / 被挪走了就再停一次、再藏好、挪回去
    E.PARK_DROP=20000.0      -- 200 米
    E.PARK_CHECK=2.0
    E.PARK_PER=6             -- 一拍最多看几只
    E.PARK_GAP=0.25
    local parked={}          -- 全名 → {a, pos, at, chk, kind, logAt}
    local parkedList={}      -- 轮流看的顺序（全名）
    local parkCursor,parkStepAt=1,-1e9
    E.parkStats={rePark=0,gone=0}
    local function parkKey(a) local ok,k=pcall(G.pathOf,a); return ok and k or nil end
    local function parkHold(a,pos)
        stop(a)
        if G.cancelAbilities then G.cancelAbilities(a,notResident) end
        if G.cutMontage then G.cutMontage(a) end
        if G.stopBullets then G.stopBullets(a,false) end
        a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false)
        local cm=p(a,"CharacterMovement")
        if valid(cm) then pcall(function() cm:StopMovementImmediately(); cm:SetMovementMode(0,0) end) end
        compTick(a,false)
        if pos then a:K2_SetActorLocation({X=pos.x,Y=pos.y,Z=pos.z},false,{},true) end
    end
    -- 12-03 用户"先修 boss 池"：只停 AI 停不住——日志 5 分钟"AI 又跑起来，重新停住"上千次，池里十来只 Boss 整局在地底下跑 AI。
    -- 现在 Boss 藏进池时把 AI 控制器脱开并销毁（没有控制器就没有东西能把 AI 跑起来）；放出来时 B.spawn 照旧 SpawnDefaultController
    -- （和新生成同一条路），替身那台新建后马上停。E.PARK_DROPCTRL = false 退回旧做法（只停 AI）
    E.PARK_DROPCTRL=true
    E.parkStats.ctrlDropped,E.parkStats.ctrlBack=0,0
    local function dropCtrl(a)
        local ctrl=p(a,"Controller")
        if not valid(ctrl) then return true end
        local ok=pcall(function()
            local brain=p(ctrl,"BrainComponent")
            if valid(brain) then brain:StopLogic("PBZ royale park"); brain:SetComponentTickEnabled(false) end
            ctrl:UnPossess()
            ctrl:K2_DestroyActor()
        end)
        if ok then E.parkStats.ctrlDropped=E.parkStats.ctrlDropped+1 end
        return ok and not valid(p(a,"Controller"))
    end
    E.dropCtrl=dropCtrl
    local function parkRegister(a,kind,noCtrl)
        local key=parkKey(a)
        if not key then return nil end
        local at=a:K2_GetActorLocation()
        local pos={x=at.X,y=at.Y,z=at.Z-E.PARK_DROP}
        a:K2_SetActorLocation({X=pos.x,Y=pos.y,Z=pos.z},false,{},true)
        if not parked[key] then parkedList[#parkedList+1]=key end
        parked[key]={a=a,pos=pos,at=os.clock(),chk=os.clock(),kind=kind,noCtrl=noCtrl}
        return pos
    end
    local function parkForget(a)
        local key=parkKey(a)
        if key then parked[key]=nil end
    end
    E.parkForget=parkForget
    function E.parkForgetAll() parked={}; parkedList={}; parkCursor=1 end
    function E.parkedN() local n=0; for _ in pairs(parked) do n=n+1 end; return n end
    -- 轮流复查藏着的；返回这拍重新藏好的只数
    function E.parkStep()
        local now=os.clock()
        if now-parkStepAt<E.PARK_GAP or #parkedList==0 then return 0 end
        parkStepAt=now
        local fixed,looked=0,0
        local i=parkCursor
        while looked<E.PARK_PER and #parkedList>0 do
            if i>#parkedList then i=1 end
            local key=parkedList[i]
            local r=parked[key]
            if not r then
                table.remove(parkedList,i)
            elseif not valid(r.a) or parkKey(r.a)~=key then      -- 没了 / 内存被别的对象占了
                parked[key]=nil; table.remove(parkedList,i)
                E.parkStats.gone=E.parkStats.gone+1
            else
                looked=looked+1
                if now-r.chk>=E.PARK_CHECK then
                    r.chk=now
                    local why={}
                    if r.noCtrl then
                        pcall(function() if valid(p(r.a,"Controller")) then why[#why+1]="又有了控制器" end end)
                    else
                        pcall(function()
                            local brain=p(p(r.a,"Controller"),"BrainComponent")
                            if valid(brain) and brain:IsRunning() then why[#why+1]="AI 又跑起来" end
                        end)
                    end
                    pcall(function() if not r.a.bHidden then why[#why+1]="露出来了" end end)
                    pcall(function()
                        local at=r.a:K2_GetActorLocation()
                        local d=math.sqrt((at.X-r.pos.x)^2+(at.Y-r.pos.y)^2+(at.Z-r.pos.z)^2)
                        if d>500 then why[#why+1]=string.format("被挪了 %.0f 米",d/100) end
                    end)
                    if #why>0 then
                        if r.noCtrl then pcall(dropCtrl,r.a) end
                        pcall(parkHold,r.a,r.pos)
                        fixed=fixed+1
                        E.parkStats.rePark=E.parkStats.rePark+1
                        if env.log and now-(r.logAt or -1e9)>=30 then
                            r.logAt=now
                            env.log(string.format("庞镇生存（藏着的怪）：%s %s（藏了 %.0f 秒）：%s，重新停住藏好（累计 %d 次）",
                                tostring(r.kind or "?"),tostring(key):match("([^%.]+)$") or tostring(key),now-r.at,
                                table.concat(why,"、"),E.parkStats.rePark))
                        end
                    end
                end
                i=i+1
            end
        end
        parkCursor=i
        return fixed
    end
    local function loadClass(rec)
        local cls
        local classPath=rec.path or rec.class_path or (rec.cls:find("/",1,true) and rec.cls)
        if classPath then cls=(env.loadObject or G.loadObject)(classPath) end
        if not valid(cls) then
            local find=env.findAll or G.FindAllOf or FindAllOf
            for _,candidate in ipairs(find("BlueprintGeneratedClass") or {}) do
                if valid(candidate) then
                    local short=name(candidate:GetFName())
                    if short==rec.cls or short==rec.cls.."_C" then cls=candidate; break end
                end
            end
            if not valid(cls) then
                for _,candidate in ipairs(find(rec.cls) or {}) do
                    if valid(candidate) then cls=candidate:GetClass(); break end
                end
            end
        end
        assert(valid(cls),"boss class unavailable: "..tostring(rec.cls or rec.id))
        return cls
    end
    -- 12-01 诊断用开关：true = 不用实例池（Boss 走远 / 换角色照旧销毁、每次新生成、开局不预载），对比池里拿的 Boss 行为是否不同
    B.NO_POOL=false
    local function takeParked(rec)
        if B.NO_POOL then return nil end
        local list=pool[poolKey(rec)]
        while list and #list>0 do
            local h=table.remove(list)
            if valid(actor(h)) then return h end
            if occupied[h.identity]==h then occupied[h.identity]=nil end
        end
        return nil
    end
    -- 锁血：挂上没生效（刚生成属性集还没好）不再判生成失败、销毁重生成（日志一局碧海大师失败 10 多次，每次整只生成再删），
    -- 记 guardPending，之后 B.guardStep 在同一个实例上重挂
    local function applyGuard(h,a)
        local ge=assert(G.geLockHealthClass(),"healthguard unavailable")
        if (G.attrOf(a,"Health_Min") or 0)>0 then h.guardPending=nil; return true end
        h.guardClass=ge -- Record before mutation, including partial failure cleanup.
        assert(G.geApplyCls(a,ge,1.0),"healthguard application failed")
        if (G.attrOf(a,"Health_Min") or 0)>0 then h.guardPending=nil; return true end
        h.guardPending=h.guardPending or {tries=0}
        h.guardPending.tries=h.guardPending.tries+1
        return false
    end
    B.GUARD_RETRY,B.GUARD_GIVEUP=0.5,10.0
    -- 返回 "ok"（锁上了）/ "wait"（还在等）/ "fail"（等太久，调用方按生成失败处理）
    function B.guardStep(h,tn)
        if not h or not h.guardPending then return "ok" end
        if not B.exists(h) then return "fail" end
        local g=h.guardPending
        g.since=g.since or tn
        if (G.attrOf(actor(h),"Health_Min") or 0)>0 then h.guardPending=nil; return "ok",g end
        if tn-g.since>=B.GUARD_GIVEUP then return "fail",g end
        if tn-(g.at or -1e9)>=B.GUARD_RETRY then
            g.at=tn
            local ok,done=pcall(applyGuard,h,actor(h))
            if ok and done then return "ok",g end
        end
        return "wait",g
    end
    local function wake(h,eid,pos,replica)
        local a=actor(h)
        if entities[h.eid]==h then entities[h.eid]=nil end
        h.eid,h.replica,h.parked,h.removed,h.retired,h.deathCleaned=eid,replica,nil,nil,nil,nil
        h.aiStartTries,h.aiCtrlTried,h.savedTargets=nil,nil,nil
        h.spawnPos={x=pos.x,y=pos.y,z=pos.z}
        entities[eid]=h
        parkForget(a)
        compTick(a,true)
        a:K2_SetActorLocation({X=pos.x,Y=pos.y,Z=pos.z},false,{},true)
        a:K2_SetActorRotation({Pitch=0,Yaw=pos.yaw or 0,Roll=0},true)
        a:SetActorEnableCollision(true); a:SetActorHiddenInGame(false)
        if h.ctrlDropped then
            -- 控制器藏的时候销毁了：主人那台交给 B.spawn 后面的 SpawnDefaultController（同新生成）；替身也要一个控制器（寻路走路用），建了马上停
            h.ctrlDropped=nil
            E.parkStats.ctrlBack=E.parkStats.ctrlBack+1
            if replica then pcall(function() a:SpawnDefaultController() end) end
        end
        if not replica then
            local brain=p(p(a,"Controller"),"BrainComponent")
            if not E.aiOn(a) and valid(brain) then pcall(function() brain:SetComponentTickEnabled(true); brain:RestartLogic() end) end
        else
            E.aiOff(a)
            local cm=p(a,"CharacterMovement")      -- 藏的时候设成了 None；替身照旧走路模式（位置由模组摆）
            if valid(cm) then pcall(function() cm:SetMovementMode(1,0) end) end
        end
        return a
    end
    local function create(rec,pos)
        local cls=loadClass(rec)
        local world=(G.world and G.world()) or (env.UEHelpers and env.UEHelpers.GetWorld())
        assert(valid(world),"UEHelpers world unavailable")
        local a=world:SpawnActor(cls,{X=pos.x,Y=pos.y,Z=pos.z},{Pitch=0,Yaw=pos.yaw or 0,Roll=0})
        assert(valid(a),"native SpawnActor failed")
        TOUCH.spawn("Boss",a)
        return a
    end
    function B.spawn(rec,eid,pos,replica)
        if B.exists(entities[eid]) then return entities[eid] end
        local a,handle
        local ok,h=pcall(function()
            local reused=takeParked(rec)
            if reused then
                handle=reused
                a=wake(reused,eid,pos,replica)
                handle.reusedN=(handle.reusedN or 0)+1
            else
                local find=env.findAll or G.FindAllOf or FindAllOf
                local best=1000*1000
                local queried,seenActors={},{}
                local cls
                if B.ADOPT_NATIVE then cls=loadClass(rec) end
                -- 11-29 用户："禁止使用游戏的怪物激活，会毁存档……所有的怪物都由 mod 部署"：不再接管附近现成的同类怪（B.ADOPT_NATIVE），一律新生成
                for _,query in ipairs(B.ADOPT_NATIVE and {name(cls:GetFName()),rec.cls,rec.cls.."_C"} or {}) do
                    if not queried[query] then
                        queried[query]=true
                        for _,candidate in ipairs(find(query) or {}) do
                            if valid(candidate) then
                                local identity=G.pathOf(candidate)
                                if not seenActors[identity] and not occupied[identity] and (G.attrOf(candidate,"Health") or 0)>0
                                    and G.pathOf(candidate:GetClass())==G.pathOf(cls) then
                                    local at=candidate:K2_GetActorLocation()
                                    local distance=(at.X-pos.x)^2+(at.Y-pos.y)^2+(at.Z-pos.z)^2
                                    if distance<=best then a=candidate; best=distance end
                                end
                                seenActors[identity]=true
                            end
                        end
                    end
                end
                local adopted=valid(a)
                if not adopted then a=create(rec,pos) end
                claimAddr(a)
                local identity=G.pathOf(a)
                assert(not occupied[identity],"actor already claimed")
                handle={actor=a,eid=eid,replica=replica,adopted=adopted,actionSeq=0,skillSeq=0,identity=identity,
                        spawnPos={x=pos.x,y=pos.y,z=pos.z},poolKey=poolKey(rec)}
                if adopted then handle.prior=capture(a) end
                occupied[identity]=handle; entities[eid]=handle
            end
            local adopted=handle.adopted
            -- 11-30 实测：双蛇夫人：白赤练、灭法之法：寒岁生成后找不到阵营组件，以前直接判失败、半秒一次重试（一局几百次）。
            -- 先建 AI 控制器再找一次；还没有就用它自己的默认阵营（Boss 蓝图默认敌对），不判失败
            local faction=G.factionComp(a)
            local ctrlEarly=false
            if not faction and not replica and not adopted then
                pcall(function() a:SpawnDefaultController() end)
                ctrlEarly=true
                faction=G.factionComp(a)
            end
            if faction then
                faction:SetFaction({TagName=fn("Faction.Chaotic")})
                assert(G.factionName(a,faction)=="Faction.Chaotic","boss hostile faction not applied")
            else
                handle.noFaction=true
            end
            if replica then E.aiOff(a) elseif not adopted and not ctrlEarly then a:SpawnDefaultController() end
            -- 11-24 双开：清道夫刷在刷怪点高度（在地面下 4.5 米），生成时被推到地面上方 3.5 米，AI 没醒前一直悬着，
            -- 有人走近才一下掉下来。生成后直接切成下落，让它自己落到地上
            if not replica and not adopted then
                local cm=p(a,"CharacterMovement")
                if valid(cm) then pcall(function() cm:SetMovementMode(3,0) end) end
            end
            applyGuard(handle,a)      -- 没锁上不算失败：guardPending，调用方每拍 B.guardStep
            return handle
        end)
        if ok then return h end
        if handle then
            local cleaned,why=B.despawn(handle)
            if not cleaned then return nil,tostring(h).."; cleanup failed: "..tostring(why) end
        elseif valid(a) then pcall(function() G.stopBullets(a,false); G.destroyActor(a) end) end
        return nil,tostring(h)
    end
    -- 藏起来放进池：停 AI / 收招 / 关碰撞 / 不动（移动模式 None）/ 停 tick；之后 B.spawn 同类直接拿
    function B.park(h)
        if not h or h.removed or h.adopted or B.NO_POOL then return B.despawn(h) end
        if h.parked then return true end
        local a=actor(h)
        if not valid(a) then return B.despawn(h) end
        local ok,why=run(function()
            stop(a)
            G.cancelAbilities(a,notResident)
            G.cutMontage(a)
            G.stopBullets(a,false)
            for path in pairs(h.grantedAbilities or {}) do clearGrantedAbility(h,path) end
            a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false)
            local cm=p(a,"CharacterMovement")
            if valid(cm) then pcall(function() cm:StopMovementImmediately(); cm:SetMovementMode(0,0) end) end
            compTick(a,false)
            local noCtrl=false
            if E.PARK_DROPCTRL then
                noCtrl=dropCtrl(a)
                if not noCtrl and env.log then env.log("!! 庞镇生存（藏着的怪）：Boss "..tostring(G.pathOf(a)):match("([^%.]+)$").." 控制器没脱开，退回只停 AI") end
            end
            parkRegister(a,"Boss",noCtrl)
            h.ctrlDropped=noCtrl
        end)
        if not ok then return B.despawn(h) end
        if entities[h.eid]==h then entities[h.eid]=nil end
        h.parked=true
        TOUCH.mark("Boss 藏进实例池")
        local key=h.poolKey or "?"
        pool[key]=pool[key] or {}
        table.insert(pool[key],h)
        return true,why
    end
    -- 开局预先生成一只放池里（pos 上方 30 米生成，避开地面挤着被拒），返回 true / nil,原因；池里已有就直接 true
    function B.prewarm(rec,pos)
        if B.NO_POOL then return true,"pool off" end
        for _,h in ipairs(pool[poolKey(rec)] or {}) do if valid(actor(h)) then return true,"already" end end
        local eid="prewarm:"..tostring(poolKey(rec))
        local h,err=B.spawn(rec,eid,{x=pos.x,y=pos.y,z=pos.z+3000,yaw=0},true)
        if not h then return nil,err end
        local parked,why=B.park(h)
        if not parked then return nil,"park failed: "..tostring(why) end
        return true
    end
    function B.parkedCount() local n=0; for _,list in pairs(pool) do for _,h in ipairs(list) do if valid(actor(h)) then n=n+1 end end end; return n end
    -- 对局结束：池里的全销毁；换世界（forget=true）：actor 随旧世界没了，只清记录
    function B.flushParked(forget)
        local n=0
        for key,list in pairs(pool) do
            for _,h in ipairs(list) do
                if forget or not valid(actor(h)) then
                    h.removed=true
                    if occupied[h.identity]==h then occupied[h.identity]=nil end
                else
                    h.parked=nil
                    if B.despawn(h) then n=n+1; TOUCH.mark("实例池 Boss 销毁") end
                end
            end
            pool[key]=nil
        end
        return n
    end
    BOX__.selectorCache={}
    BOX__.selectorPhase=0
    local selectorCacheLogged=false
    local function selectorStorage(ai,scripts)
        return ai:GetAddress(),scripts:GetArrayAddress(),scripts:GetArrayDataAddress(),scripts:GetArrayNum()
    end
    local function readSelectorSlots(scripts,slots,count)
        local selectors={}
        for i,slot in ipairs(slots) do
            if slot.index>count then return nil end
            local script=scripts[slot.index]
            if not valid(script) or script:GetAddress()~=slot.addr then return nil end
            local cls=script:GetClass()
            if not valid(cls) or name(cls:GetFName())~=slot.class then return nil end
            selectors[i]=script
        end
        return selectors
    end
    -- 缓存槽位和身份，每次从当前数组取脚本。换控制器、数组重建或槽位被替换时立即重查。
    local function targetSelectors(a, quiet)
        local ai=p(p(a,"Controller"),"SGameAIComponent")
        local scripts=p(ai,"SpawnedAIScripts")
        local key=G.pathOf(a) or ""
        if not scripts then
            BOX__.selectorCache[key]=nil
            if quiet then return nil end
            error("native SGameAI scripts unavailable",0)
        end
        local started=os.clock()
        local ok,control,array,data,count=pcall(selectorStorage,ai,scripts)
        local canCache=ok and type(control)=="number" and control~=0 and type(array)=="number" and array~=0
            and type(data)=="number" and type(count)=="number" and count>=0
        local cached=BOX__.selectorCache[key]
        if canCache and cached and cached.control==control and cached.array==array and cached.data==data and cached.count==count
            and started<cached.refreshAt then
            if #cached.slots>0 then
                local hit,selectors=pcall(readSelectorSlots,scripts,cached.slots,count)
                if hit and selectors then
                    if not selectorCacheLogged and env.log then
                        selectorCacheLogged=true
                        env.log("庞镇生存（怪物）：选目标脚本槽位缓存已启用")
                    end
                    return selectors
                end
            elseif quiet then return nil end
        end
        local selectors,slots,names={},{},{}
        each(scripts,function(index,script)
            if valid(script) then
                local cls=script:GetClass()
                local className=valid(cls) and name(cls:GetFName()) or nil
                if not quiet and className then names[#names+1]=className end
                local cn=className
                for _=1,8 do
                    if not cn then break end
                    if cn=="AIScript_TargetSelector_opt" or cn=="AIScript_TargetSelector_C" then
                        selectors[#selectors+1]=script
                        if canCache then
                            local got,addr=pcall(function() return script:GetAddress() end)
                            if got and addr and type(index)=="number" and index>=1 and index<=count then
                                slots[#slots+1]={index=index,addr=addr,class=className}
                            else canCache=false end
                        end
                        break
                    end
                    cls=cls:GetSuperStruct()
                    cn=valid(cls) and name(cls:GetFName()) or nil
                end
            end
        end)
        if canCache then
            -- 同长数组也可能在原内存补进新脚本。定期复查，并错开不同怪物的刷新时间。
            local phase=cached and cached.phase
            if not phase then BOX__.selectorPhase=(BOX__.selectorPhase+1)%4; phase=BOX__.selectorPhase end
            local ttl=#slots>0 and (4+phase) or (1.2+phase*0.2)
            BOX__.selectorCache[key]={control=control,array=array,data=data,count=count,slots=slots,phase=phase,refreshAt=started+ttl}
        else BOX__.selectorCache[key]=nil end
        if env.profNote then env.profNote("·怪·全量遍历目标脚本",(os.clock()-started)*1000) end
        if #selectors==0 then
            if quiet then return nil end
            error("native target selector unavailable (AI started "..tostring(p(ai,"bAIStarted"))..", initialized "..tostring(p(ai,"bInitialized"))
                ..", scripts "..(#names>0 and table.concat(names,"/") or "none")..")",0)
        end
        return selectors
    end
    local function selectorsOf(h)
        return targetSelectors(actor(h))
    end
    -- 11-24：Boss 一直报 native target selector unavailable = AI 组件没启动（bAIStarted 假、SpawnedAIScripts 空）。
    -- 自己生成的 Boss 没走刷怪点，刷怪点那步 StartAI 没人调；选目标前没启动就调一次 SGameAIComponent:StartAI()
    local function ensureAI(h)
        local a=actor(h)
        local ai=p(p(a,"Controller"),"SGameAIComponent")
        if not valid(ai) then
            if not h.aiCtrlTried and not h.replica then
                h.aiCtrlTried=true
                pcall(function() a:SpawnDefaultController() end)
                ai=p(p(a,"Controller"),"SGameAIComponent")
                if env.log then env.log("royale boss had no AI controller; SpawnDefaultController -> AI component "..tostring(valid(ai))) end
            end
            return
        end
        if p(ai,"bAIStarted")==true or (h.aiStartTries or 0)>=3 then return end
        h.aiStartTries=(h.aiStartTries or 0)+1
        BOX__.selectorCache[G.pathOf(a) or ""]=nil
        local ok,err=pcall(function() ai:StartAI() end)
        local n=0
        pcall(function() each(p(ai,"SpawnedAIScripts"),function() n=n+1 end) end)
        if env.log then env.log(string.format("royale boss StartAI (%d/3): %s; started %s, initialized %s, scripts %d",
            h.aiStartTries,ok and "called" or ("failed: "..tostring(err)),tostring(p(ai,"bAIStarted")),tostring(p(ai,"bInitialized")),n)) end
    end
    -- 12-10 用户"Boss 一直对着空气打、我打它也不理我"：Boss 是 Chaotic，附近小怪打它 → 游戏的仇恨管理
    -- （AIScript_HatredManage → 控制器上的 BP_SGameHatredManagerComponent.HatredList）把小怪加进仇恨表，
    -- 选目标脚本（AIScript_TargetSelector）挨打时按仇恨表换目标、写黑板 AI.BlackboardKey.Object.TargetActor，
    -- 战斗行为树追的是黑板这个；以前只改脚本的 FoundActor，盖不过它。现在 Boss 定目标时：
    --   ① 仇恨表里不是参赛玩家的都删掉、目标玩家加进去；② 黑板 TargetActor 写成目标；
    --   ③ 选目标脚本的换目标冷却拉到 HATRED_HOLD 秒（它自己不再因挨打换目标，目标由这里每秒按最近的玩家定）。
    -- 都是只对模组的 Boss、在主人那台做；任何一步调不通只记一次日志，不影响原来的 FoundActor。B.HATRED_LOCK=false 关
    B.HATRED_LOCK=true
    B.HATRED_HOLD=1.0e6
    local HATRED_CLS="/SGameAI/Tools/Hatred/BP_SGameHatredManagerComponent.BP_SGameHatredManagerComponent_C"
    local BB_KEYS={"TargetActor","Target","AI.BlackboardKey.Object.TargetActor"}
    local function hatredNote(key,msg)
        BOX__.hatredNotes=BOX__.hatredNotes or {}
        if BOX__.hatredNotes[key] then return end
        BOX__.hatredNotes[key]=true
        if env.log then env.log(msg) end
    end
    local function shortName(o)
        local path=G.pathOf(o); return path and (path:match("([^%.:]+)$") or path) or "?"
    end
    local function hatredComp(h,a)
        local ctrl=p(a,"Controller")
        local ctrlPath=valid(ctrl) and G.pathOf(ctrl) or nil
        if h.hatredCtrl==ctrlPath and valid(h.hatredComp) then return h.hatredComp end
        h.hatredComp,h.hatredCtrl=nil,ctrlPath
        local cls=BOX__.hatredCls
        if not valid(cls) then
            local ok,c=pcall(function() return (G.StaticFindObject or StaticFindObject)(HATRED_CLS) end)
            cls=ok and valid(c) and c or nil; BOX__.hatredCls=cls
        end
        if not cls then hatredNote("cls","!! 庞镇生存（Boss 仇恨）：找不到仇恨组件类 "..HATRED_CLS.."，只改选目标脚本"); return nil end
        for _,o in ipairs({ctrl,a}) do
            if valid(o) then
                local ok,c=pcall(function() return o:GetComponentByClass(cls) end)
                if ok and valid(c) then h.hatredComp=c; return c end
            end
        end
        hatredNote("comp:"..shortName(a),"!! 庞镇生存（Boss 仇恨）："..shortName(a).." 控制器 / 身上都没找到仇恨组件，只改选目标脚本")
        return nil
    end
    local function blackboardTarget(a,target)
        local bb=p(p(p(a,"Controller"),"SGameAIComponent"),"BlackboardComponent")
        if not valid(bb) then hatredNote("bb","!! 庞镇生存（Boss 仇恨）：读不到黑板组件，黑板目标没写"); return false end
        local want=G.pathOf(target)
        local keys=BOX__.bbKey and {BOX__.bbKey} or BB_KEYS
        for _,k in ipairs(keys) do
            local okR,cur=pcall(function() return bb:GetValueAsObject(fn(k)) end)
            if okR and valid(cur) and G.pathOf(cur)==want then BOX__.bbKey=k; return true end
            local okW=pcall(function() bb:SetValueAsObject(fn(k),target) end)
            local okB,back=pcall(function() return bb:GetValueAsObject(fn(k)) end)
            if okW and okB and valid(back) and G.pathOf(back)==want then
                if BOX__.bbKey~=k then BOX__.bbKey=k; hatredNote("bbkey","庞镇生存（Boss 仇恨）：黑板目标键是 "..k) end
                return true,"changed"
            end
        end
        hatredNote("bbfail","!! 庞镇生存（Boss 仇恨）：黑板目标键 "..table.concat(BB_KEYS," / ").." 都写不进，黑板目标没写")
        return false
    end
    -- 12-27 客机的替身停了 AI，黑板上的目标是空的：写着"没目标就不发射"的招（荆野甩头的血弹等）技能照跑、飞行物一个不出，看不到也打不到人。
    -- 主人在打谁就给替身写上谁，它的马也写。目标没换时每秒看一次（游戏会清掉）
    function E.replicaTarget(a,target,h)
        local t=os.clock()
        local want=G.pathOf(target)
        if h.bbWant==want and t-(h.bbAt or -1e9)<1.0 then return end
        h.bbWant,h.bbAt=want,t
        blackboardTarget(a,target)
        local m=G.mountOf and G.mountOf(a)
        if valid(m) then blackboardTarget(m,target) end
    end
    local function lockHatred(h,target,keepPaths)
        local a=actor(h)
        local removed,added={},false
        local comp=hatredComp(h,a)
        if comp then
            local list={}
            pcall(function() each(p(comp,"HatredList"),function(_,o) list[#list+1]=o end) end)
            local want,has=G.pathOf(target),false
            for _,o in ipairs(list) do
                local path=valid(o) and G.pathOf(o) or nil
                if path==want then has=true
                elseif path and not keepPaths[path] then
                    local ok,err=pcall(function() comp:RemoveActorFromHatredList(o) end)
                    if ok then removed[#removed+1]=shortName(o)
                    else hatredNote("rm","!! 庞镇生存（Boss 仇恨）：RemoveActorFromHatredList 调不通："..tostring(err)) end
                end
            end
            if not has then
                local ok,err=pcall(function() comp:AddActorToHatredList(target,{}) end)
                if ok then added=true else hatredNote("add","!! 庞镇生存（Boss 仇恨）：AddActorToHatredList 调不通："..tostring(err)) end
            end
        end
        local _,bbChanged=blackboardTarget(a,target)
        for _,script in ipairs(selectorsOf(h)) do
            local saved=h.savedTargets[G.pathOf(script)]
            if saved and saved.cooldown==nil then saved.cooldown=p(script,"SwitchTargetCooldown") or false end
            if (p(script,"SwitchTargetCooldown") or 0)<B.HATRED_HOLD then pcall(function() script.SwitchTargetCooldown=B.HATRED_HOLD end) end
        end
        if (#removed>0 or bbChanged=="changed") and env.log then
            BOX__.hatredLogN=(BOX__.hatredLogN or 0)+1
            if BOX__.hatredLogN<=30 or BOX__.hatredLogN%50==0 then
                env.log(string.format("庞镇生存（Boss 仇恨）：%s 目标 → %s%s%s%s（第 %d 次）",shortName(a),shortName(target),
                    #removed>0 and ("；从仇恨表删掉 "..table.concat(removed,"、")) or "",added and "；把目标加进仇恨表" or "",
                    bbChanged=="changed" and "；黑板目标改成它" or "",BOX__.hatredLogN))
            end
        end
    end
    local function bindTarget(h,target,targetPid,keepPaths)
        assert(valid(target),"native target actor unavailable")
        h.savedTargets=h.savedTargets or {}
        for _,script in ipairs(selectorsOf(h)) do
            local key=G.pathOf(script)
            if not h.savedTargets[key] then h.savedTargets[key]={script=script,prior=p(script,"FoundActor")} end
            script.FoundActor=target
            assert(G.pathOf(p(script,"FoundActor"))==G.pathOf(target),"native target selector readback mismatch")
        end
        h.focusPid=targetPid
        if B.HATRED_LOCK and keepPaths then
            local ok,err=pcall(lockHatred,h,target,keepPaths)
            if not ok then hatredNote("lock:"..tostring(err),"!! 庞镇生存（Boss 仇恨）：出错 "..tostring(err)) end
        end
    end
    -- 12-23 登楼：不经过 B.spawn 的怪也用同一套锁目标（仇恨表 + 黑板 + 选目标脚本）。h = 调用方给这只怪留的表 { actor = 怪 }。返回 true / false, 原因
    function E.mobAggro(h,target)
        if not (valid(actor(h)) and valid(target)) then return false,"no actor" end
        local ok,err=pcall(bindTarget,h,target,nil,{[G.pathOf(target)]=true})
        return ok,not ok and tostring(err) or nil
    end
    -- 12-22 复活保护：能打的人全在保护中 → 放开目标（从仇恨表删掉、清黑板和选目标脚本），保护结束后下一次 focus 照常指定
    local function releaseTarget(h)
        local a=actor(h)
        local comp=hatredComp(h,a)
        if comp then
            local list={}
            pcall(function() each(p(comp,"HatredList"),function(_,o) list[#list+1]=o end) end)
            for _,o in ipairs(list) do if valid(o) then pcall(function() comp:RemoveActorFromHatredList(o) end) end end
        end
        local bb=p(p(p(a,"Controller"),"SGameAIComponent"),"BlackboardComponent")
        if valid(bb) and BOX__.bbKey then pcall(function() bb:ClearValue(fn(BOX__.bbKey)) end) end
        for _,s in ipairs(selectorsOf(h)) do pcall(function() s.FoundActor=nil end) end
        h.focusPid=nil
        if env.log then env.log("里武林（复活保护）：Boss "..shortName(a).." 附近只剩保护中的玩家，先放开目标") end
    end
    function B.focus(h)
        if not B.exists(h) or h.replica then return false,"authority actor required" end
        return run(function()
            assert(env.participants and env.participant and env.resolvePid,"participant target helpers unavailable")
            ensureAI(h)
            local origin=actor(h):K2_GetActorLocation()
            local nearest,distance,targetPid
            local keep,veiled={},false
            for _,pid in ipairs(env.participants()) do
                if env.participant(pid)==true and env.veiled and env.veiled(pid) then veiled=true      -- 不当目标，也不留在仇恨表里
                elseif env.participant(pid)==true then
                    local candidate=env.resolvePid(pid)
                    if valid(candidate) then local cp=G.pathOf(candidate); if cp then keep[cp]=true end end
                    if valid(candidate) and (G.attrOf(candidate,"Health") or 0)>0 then
                        local at=candidate:K2_GetActorLocation()
                        local d=(at.X-origin.X)^2+(at.Y-origin.Y)^2+(at.Z-origin.Z)^2
                        if not distance or d<distance then nearest,distance,targetPid=candidate,d,pid end
                    end
                end
            end
            if not nearest and veiled then
                if not h.veilReleased then h.veilReleased=true; releaseTarget(h) end
                return
            end
            h.veilReleased=nil
            assert(nearest,"no living royale participant target")
            bindTarget(h,nearest,targetPid,keep)
        end)
    end
    local function abilityPath(path)
        return type(path)=="string" and #path<=180 and path:match("^/[%w_/%.-]+$")~=nil
    end
    local function tokenHash(text)
        local a,b=5381,2166136261
        for i=1,#text do
            local byte=text:byte(i)
            a=((a*33)~byte)&0xffffffff
            b=((b~byte)*16777619)&0xffffffff
        end
        return string.format("%08x%08x",a,b)
    end
    local function activationToken(info)
        assert(info,"GAS activation info unreadable")
        local key=assert(p(info,"PredictionKeyWhenActivated"),"GAS prediction key unreadable")
        local values={p(info,"ActivationMode"),p(info,"bCanBeEndedByOtherInstance"),p(key,"Current"),p(key,"base"),p(key,"bIsServerInitiated")}
        local result={}
        for i=1,5 do assert(values[i]~=nil,"GAS activation token field unreadable"); result[i]=tostring(values[i]) end
        return table.concat(result,",")
    end
    local function readAbilities(a)
        local items=assert(p(G.ascOf(a),"ActivatableAbilities"),"GAS ability container unreadable")
        items=assert(p(items,"Items"),"GAS ability specs unreadable")
        local classes={}
        each(items,function(_,spec)
            local active=math.tointeger(assert(p(spec,"ActiveCount"),"GAS ActiveCount unreadable"))
            assert(active and active>=0,"invalid native ActiveCount")
            if active>0 then
                local ability=assert(p(spec,"Ability"),"active ability unavailable")
                assert(valid(ability),"active ability invalid")
                local cls=ability:GetClass(); local path=G.pathOf(cls)
                assert(abilityPath(path),"native ability class identity invalid or exceeds 180 bytes")
                local entry=classes[path] or {count=0,specTokens={},class=cls,short=name(cls:GetFName()),instances={}}
                classes[path]=entry; entry.count=entry.count+active
                local handle=assert(p(p(spec,"Handle"),"Handle"),"GAS spec handle unreadable")
                local fragments={tostring(handle),tostring(active),activationToken(p(spec,"ActivationInfo"))}
                for _,field in ipairs({"NonReplicatedInstances","ReplicatedInstances"}) do
                    local instanceTokens={}
                    each(p(spec,field),function(_,instance)
                        if valid(instance) then
                            local identity=G.pathOf(instance)
                            local activeInstance=p(instance,"bIsActive")
                            local ending=p(instance,"bIsAbilityEnding")
                            assert(type(activeInstance)=="boolean" and type(ending)=="boolean","ability instance state unreadable")
                            instanceTokens[#instanceTokens+1]=identity..":"..activationToken(p(instance,"CurrentActivationInfo"))..":"..tostring(activeInstance)..":"..tostring(ending)
                            entry.instances[identity]={object=instance,active=activeInstance}
                        end
                    end)
                    table.sort(instanceTokens); fragments[#fragments+1]=field.."="..table.concat(instanceTokens,";")
                end
                entry.specTokens[#entry.specTokens+1]=table.concat(fragments,"|")
            end
        end)
        local paths,tokens,signature={},{},{}
        local sorted={}; for path in pairs(classes) do sorted[#sorted+1]=path end; table.sort(sorted)
        for _,path in ipairs(sorted) do
            local entry=classes[path]; table.sort(entry.specTokens)
            tokens[path]=tokenHash(table.concat(entry.specTokens,"\n"))
            for _=1,entry.count do paths[#paths+1]=path end
            assert(#paths<=32,"native active ability set exceeds 32 instances")
            signature[#signature+1]=path..":"..entry.count..":"..tokens[path]
        end
        return paths,tokens,table.concat(signature,"\n"),classes
    end
    local function hasAbility(a,path)
        local found=false
        each(p(p(G.ascOf(a),"ActivatableAbilities"),"Items"),function(_,spec)
            local ability=p(spec,"Ability")
            if valid(ability) and G.pathOf(ability:GetClass())==path then found=true end
        end)
        return found
    end
    clearGrantedAbility=function(h,path)
        local id=h.grantedAbilities and h.grantedAbilities[path]
        if id then
            G.ascOf(actor(h)):ClearAbility({Handle=id})
            assert(not hasAbility(actor(h),path),"native granted ability cleanup readback mismatch: "..path)
            h.grantedAbilities[path]=nil
        end
    end
    function B.applyAbilities(h,paths,generation,tokens)
        if not B.exists(h) then return false,"ability actor unavailable" end
        if not h.replica then return true end -- Native authority already owns its GAS execution.
        return run(function()
            assert(type(generation)=="number" and math.tointeger(generation) and generation>=0,"invalid ability generation")
            generation=math.tointeger(generation)
            h.abilitiesManaged=true
            assert(type(paths)=="table" and #paths<=32,"invalid complete ability set")
            if h.deathCleaned or h.deathCleanupPending then
                assert(h.deathCleaned and #paths==0,"cannot apply abilities while native death cleanup is pending or complete")
                return
            end
            if h.abilityGeneration and generation<=h.abilityGeneration then
                local _,_,_,current=readAbilities(actor(h))
                for path,mirror in pairs(h.mirroredAbilities or {}) do
                    local expected=math.max(h.abilityBaselines[path] or 0,mirror.desired)
                    assert((current[path] and current[path].count or 0)==expected,"mirrored native ability count drift: "..path)
                end
                return
            end
            local desired={}
            for index,path in pairs(paths) do assert(math.type(index)=="integer" and index>=1 and index<=#paths,"ability set must be dense") end
            for _,path in ipairs(paths) do
                assert(abilityPath(path),"invalid ability path")
                desired[path]=(desired[path] or 0)+1
                if tokens then assert(type(tokens[path])=="string" and #tokens[path]<=48 and tokens[path]:match("^[%w_%-]+$"),"invalid ability activation token") end
            end
            if next(desired) and env.participant then
                assert(h.focusPid and env.participant(h.focusPid)==true and not h.targetError,"complete ability set requires a valid native target first")
            end
            if h.mirroredSkill then
                local previous=h.mirroredSkill
                G.cancelAbilities(actor(h),function(short) return short==previous end)
                h.mirroredSkill=nil
            end
            local _,_,_,actual=readAbilities(actor(h))
            h.mirroredAbilities=h.mirroredAbilities or {}
            h.abilityBaselines=h.abilityBaselines or {}
            h.abilityTokens=h.abilityTokens or {}
            local changed={}
            for path,count in pairs(desired) do
                local previous=h.mirroredAbilities[path]
                local priorCount=previous and previous.desired or nil
                local tokenChanged=tokens and h.abilityTokens[path] and tokens[path]~=h.abilityTokens[path]
                if priorCount~=count or tokenChanged or (not tokens and h.abilityGeneration and priorCount==count) then changed[path]=true end
            end
            for path in pairs(h.mirroredAbilities) do if not desired[path] then changed[path]=true end end
            local ordered={}; for path in pairs(changed) do ordered[#ordered+1]=path end; table.sort(ordered)
            for _,path in ipairs(ordered) do
                local mirror=h.mirroredAbilities[path]
                local current=actual[path]
                if h.abilityBaselines[path]==nil then h.abilityBaselines[path]=current and current.count or 0 end
                local baseline=h.abilityBaselines[path]
                if mirror and mirror.uncertain then
                    assert((current and current.count or 0)==baseline,"previous native ability activation has unverified instances: "..path)
                    mirror.uncertain=nil
                end
                if mirror and mirror.owned>0 then
                    -- Cancel only instances captured from our own native activations.
                    for _,instance in pairs(mirror.instances) do
                        if valid(instance) then instance:K2_CancelAbility() end
                    end
                    local _,_,_,afterCancel=readAbilities(actor(h))
                    local remaining=afterCancel[path] and afterCancel[path].count or 0
                    assert(remaining==baseline,"mirrored ability cancellation readback mismatch: "..path)
                    actual=afterCancel
                    mirror.owned=0; mirror.instances={}
                end
                local count=desired[path] or 0
                local target=math.max(baseline,count)
                local currentCount=actual[path] and actual[path].count or 0
                assert(currentCount<=target,"unowned native ability count exceeds desired baseline: "..path)
                local tracked=mirror or {owned=0,instances={}}
                h.mirroredAbilities[path]=tracked
                while currentCount<target do
                    local cls=assert((env.loadObject or G.loadObject)(path),"ability class unavailable: "..path)
                    assert(G.pathOf(cls)==path,"ability class identity mismatch")
                    local before=actual[path] and actual[path].instances or {}
                    tracked.uncertain=true
                    local asc=assert(G.ascOf(actor(h)))
                    local after,acquired
                    if not hasAbility(actor(h),path) then
                        local handle=asc:K2_GiveAbility(cls,1,-1)
                        local id=assert(p(handle,"Handle"),"native ability grant handle unreadable")
                        assert(math.tointeger(id),"native ability grant handle invalid")
                        h.grantedAbilities=h.grantedAbilities or {}; h.grantedAbilities[path]=math.tointeger(id)
                        local _,_,_,granted=readAbilities(actor(h)); after=granted; acquired=after[path]
                        assert(not acquired or acquired.count<=currentCount+1,"native grant activation count mismatch")
                    end
                    if not acquired or acquired.count==currentCount then
                        assert(asc:TryActivateAbilityByClass(cls,true),"native ability activation failed: "..path)
                        local _,_,_,activated=readAbilities(actor(h)); after=activated; acquired=after[path]
                    end
                    assert(acquired and acquired.count==currentCount+1,"native ability activation count mismatch: "..path)
                    local captured=false
                    for identity,instance in pairs(acquired.instances) do
                        if instance.active and (not before[identity] or not before[identity].active) then
                            tracked.instances[identity]=instance.object; captured=true
                        end
                    end
                    assert(captured,"activated ability has no safely cancellable instance: "..path)
                    tracked.uncertain=nil
                    tracked.owned=tracked.owned+1; currentCount=acquired.count; actual=after
                end
                tracked.desired=count
                if count==0 and tracked.owned==0 then clearGrantedAbility(h,path); h.mirroredAbilities[path]=nil end
                if tokens and count>0 then h.abilityTokens[path]=tokens[path] else h.abilityTokens[path]=nil end
            end
            h.abilityGeneration=generation
        end)
    end
    -- 12-01 诊断（用户：关底追命"基本不会攻击"，日志看不出是没动、追不上还是不出招）：
    -- 本机当主人的 Boss 每 B.DIAG_SEC 秒记一行 AI / 目标 / 移动 / 动作 / 技能；只读、只记日志
    B.DIAG_SEC=2.0
    local MOVE_MODE={[0]="None","Walking","NavWalking","Falling","Swimming","Flying","Custom"}
    local function clsName(o)
        if not valid(o) then return nil end
        local ok,r=pcall(function() return name(o:GetClass():GetFName()) end)
        return ok and r or "?"
    end
    function B.diag(h,a,loc,montage,activeSkills,target,targetPid)
        if not env.log then return end
        local tn=os.clock()
        if h.diagAt and tn-h.diagAt<B.DIAG_SEC then return end
        h.diagAt=tn
        local ctrl=p(a,"Controller")
        local ai=valid(ctrl) and p(ctrl,"SGameAIComponent") or nil
        local brain=valid(ctrl) and p(ctrl,"BrainComponent") or nil
        local brainTick="?"
        if valid(brain) then pcall(function() brainTick=tostring(brain:IsComponentTickEnabled()) end) end
        local cm=p(a,"CharacterMovement")
        local mode,speed="?",-1
        if valid(cm) then
            local m=p(cm,"MovementMode"); mode=MOVE_MODE[tonumber(m) or -1] or tostring(m)
            local v=p(cm,"Velocity"); if v then speed=math.sqrt((v.X or 0)^2+(v.Y or 0)^2) end
        end
        local scripts=0
        if valid(ai) then pcall(function() each(p(ai,"SpawnedAIScripts"),function() scripts=scripts+1 end) end) end
        local dist=-1
        if valid(target) then
            local ok,at=pcall(function() return target:K2_GetActorLocation() end)
            if ok and at then dist=math.sqrt((at.X-loc.X)^2+(at.Y-loc.Y)^2+(at.Z-loc.Z)^2)/100 end
        end
        local mont="-"; if valid(montage) then local okN,n=pcall(function() return name(montage:GetFName()) end); mont=okN and n or "?" end
        local skills={}
        for _,s in ipairs(activeSkills or {}) do skills[#skills+1]=(tostring(s):match("([^/%.]+)_C$") or tostring(s):match("([^/%.]+)$") or tostring(s)) end
        env.log(string.format("庞镇生存（Boss 诊断）：%s %s｜控制器 %s，AI 组件 %s（启动 %s、初始化 %s、脚本 %d、StartAI 调了 %d 次），行为树 tick %s｜"
            .."目标 %s（%d 号）离 %.1f 米｜移动 %s、速度 %.0f｜动作 %s｜技能 %s｜血 %.0f｜锁血 %s｜%s",
            tostring(h.eid),h.poolKey or "?",
            clsName(ctrl) or "无",valid(ai) and "有" or "无",
            tostring(valid(ai) and p(ai,"bAIStarted")),tostring(valid(ai) and p(ai,"bInitialized")),scripts,h.aiStartTries or 0,brainTick,
            clsName(target) or "无",targetPid or 0,dist,
            mode,speed,mont,#skills>0 and table.concat(skills,"、") or "-",
            G.attrOf(a,"Health") or -1,h.guardPending and "没挂上" or "挂着",
            h.reusedN and string.format("实例池第 %d 次复用",h.reusedN) or "新生成"))
    end
    function B.sample(h)
        if not B.exists(h) then return nil end
        local a=actor(h); if h.replica then stop(a) end
        -- 11-24 卡顿：每个 Boss 每次采样（4 次/秒）都重绑目标、全量读技能，一个 Boss 约 35–40 ms/秒。
        -- 目标每 4 次采样（约 1 秒）重绑一次；技能隔一次读一次，动作变了马上读
        h.sampleN=(h.sampleN or 0)+1
        if not h.replica and env.participants and (h.sampleN%4==1 or h.targetError) then
            h.focusPid=nil
            local focused,why=B.focus(h)
            h.targetError=not focused and why or nil
            if h.targetError and env.log and h.targetError~=h.loggedTargetError then env.log("royale native target: "..h.targetError); h.loggedTargetError=h.targetError end
        end
        local loc=a:K2_GetActorLocation(); local _,montage,_,at=G.activeMontage(a)
        -- 11-24：Boss 掉到地下（雷当刷在桥边掉下去 46 米）：比生成点低 15 米以上就拉回生成点
        -- 11-24 双开：斩骑点位的 Boss 追人下坡 / 下台阶，比生成点低 15–21 米就被拉回，看起来像"传回出生点"。
        -- 改成只在真的往下掉（移动状态是下落）时才拉；走路下坡不管。低 60 米以上照旧拉（多半掉出地图了）
        local falling=false
        if not h.replica and h.spawnPos and loc.Z<h.spawnPos.z-1500 then
            pcall(function() local cm=p(a,"CharacterMovement"); falling=valid(cm) and cm:IsFalling() end)
        end
        if not h.replica and h.spawnPos and (falling or loc.Z<h.spawnPos.z-6000) and loc.Z<h.spawnPos.z-1500 and (h.fallFixes or 0)<5 then
            h.fallFixes=(h.fallFixes or 0)+1
            pcall(function() a:K2_SetActorLocation({X=h.spawnPos.x,Y=h.spawnPos.y,Z=h.spawnPos.z+100},false,{},true) end)
            if env.log then env.log(string.format("royale boss fell %.0f m below its spawn, put back (%d/5)",(h.spawnPos.z-loc.Z)/100,h.fallFixes)) end
            loc=a:K2_GetActorLocation()
        end
        -- 11-24：荆野刷在火流星点位 1 秒后跑到地图原点附近（离玩家 2142 米，到不了）：一帧跳 30 米以上、离生成点 60 米外，当瞬移拉回
        if not h.replica and h.spawnPos and h.lastLoc then
            local jump=(loc.X-h.lastLoc.X)^2+(loc.Y-h.lastLoc.Y)^2
            local away=(loc.X-h.spawnPos.x)^2+(loc.Y-h.spawnPos.y)^2
            if jump>3000*3000 and away>6000*6000 and (h.jumpFixes or 0)<5 then
                h.jumpFixes=(h.jumpFixes or 0)+1
                pcall(function() a:K2_SetActorLocation({X=h.spawnPos.x,Y=h.spawnPos.y,Z=h.spawnPos.z+100},false,{},true) end)
                if env.log then env.log(string.format("royale boss jumped %.0f m to (%.0f, %.0f, %.0f), %.0f m from its spawn, put back (%d/5)",
                    math.sqrt(jump)/100,loc.X,loc.Y,loc.Z,math.sqrt(away)/100,h.jumpFixes)) end
                loc=a:K2_GetActorLocation()
            end
        end
        h.lastLoc={X=loc.X,Y=loc.Y,Z=loc.Z}
        local action=valid(montage) and G.pathOf(montage) or ""
        if type(action)~="string" or #action>180 or (action~="" and action:sub(1,1)~="/") then
            return nil,"native montage asset path invalid or exceeds 180 bytes"
        end
        if action~=h.action or (at and h.actionPos and at<h.actionPos-0.05) then h.actionSeq=h.actionSeq+1 end
        h.action,h.actionPos=action,at
        local abilitiesOK,activeSkills,abilityTokens,abilityFingerprint
        if h.abilCache and h.sampleN%2==0 and h.abilCacheSeq==h.actionSeq then
            abilitiesOK,activeSkills,abilityTokens,abilityFingerprint=true,h.abilCache[1],h.abilCache[2],h.abilCache[3]
        else
            abilitiesOK,activeSkills,abilityTokens,abilityFingerprint=pcall(readAbilities,a)
            if not abilitiesOK then h.abilCache=nil; return nil,tostring(activeSkills) end
            h.abilCache,h.abilCacheSeq={activeSkills,abilityTokens,abilityFingerprint},h.actionSeq
        end
        if abilityFingerprint~=h.abilityFingerprint then
            h.abilitySeq=(h.abilitySeq or 0)+1; h.abilityFingerprint=abilityFingerprint
        end
        local skill=activeSkills[#activeSkills] or "" -- Legacy packets only; full mode uses the entire set.
        if skill~=h.skill then h.skillSeq=h.skillSeq+1; h.skill=skill end
        local hp=G.attrOf(a,"Health"); local hit=G.hitOwnerOf and G.hitOwnerOf(a)
        local targetPid=0
        local targetRead,target=pcall(function() return p(selectorsOf(h)[1],"FoundActor") end)
        if targetRead and valid(target) and env.pidOf then targetPid=env.pidOf(target) or 0
        elseif not targetRead then h.targetError=tostring(target) end
        if env.participant and targetPid>0 and env.participant(targetPid)~=true then targetPid=0; h.targetError="native target is not a living participant" end
        if not h.replica then
            local okD,errD=pcall(B.diag,h,a,loc,montage,activeSkills,target,targetPid)
            if not okD and env.log and not h.diagErr then h.diagErr=true; env.log("!! 庞镇生存（Boss 诊断）：读状态出错："..tostring(errD)) end
        end
        return {x=loc.X,y=loc.Y,z=loc.Z,yaw=G.yawOf(a),hp=hp,maxHp=G.attrOf(a,"Health_Max"),action=action,actionSeq=h.actionSeq,
            actionPos=at or 0,skill=skill,skillSeq=h.skillSeq,activeSkills=activeSkills,abilityTokens=abilityTokens,abilitySeq=h.abilitySeq,hitPid=hit and env.pidOf and env.pidOf(hit) or 0,
            targetPid=targetPid,targetError=h.targetError}
    end
    local function deathCleanup(h)
        if h.deathCleaned then return end
        local a=actor(h); h.deathCleanupPending=true
        -- Quarantine before cancellation, including an unsuccessful cleanup retry.
        stop(a)
        local movement=p(a,"CharacterMovement")
        if valid(movement) then movement:DisableMovement() end
        a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false)
        G.cancelAbilities(a,function() return true end)
        G.cutMontage(a)
        G.stopBullets(a,false)
        local _,_,_,active=readAbilities(a)
        assert(next(active)==nil,"death cleanup: native GAS still active after cancel")
        local find=env.findAll or G.FindAllOf or FindAllOf
        for _,bullet in ipairs(find("BulletActorBase") or {}) do
            if valid(bullet) and p(bullet,"BulletStatus")==2 then
                local owner=p(bullet,"BulletOwnerAvatar")
                assert(not valid(owner) or G.pathOf(owner)~=G.pathOf(a),"death cleanup: actor-owned bullet still active after deactivate")
            end
        end
        for path in pairs(h.grantedAbilities or {}) do clearGrantedAbility(h,path) end
        local _,_,_,remaining=readAbilities(a)
        assert(next(remaining)==nil,"death cleanup: native GAS became active while clearing grants")
        h.mirroredAbilities={}; h.mirroredSkill=nil; h.mirroredAction=false
        h.deathCleanupPending=nil; h.deathCleaned=true; h.deathCleanupError=nil
    end
    function B.apply(h,s)
        if not B.exists(h) then return false end
        return run(function()
            local a=actor(h)
            if s.hp~=nil and s.hp<=0 then
                assert(G.setAttr(a,"Health",1),"death cleanup: guarded HP write failed")
                local cleaned,why=run(function() deathCleanup(h) end)
                h.deathCleanupError=not cleaned and why or nil
                if not cleaned then
                    pcall(stop,a)
                    pcall(function() a:SetActorHiddenInGame(true) end)
                    pcall(function() a:SetActorEnableCollision(false) end)
                end
                assert(cleaned,why)
                return
            end
            assert(not h.deathCleaned and not h.deathCleanupPending,"dead native actor requires a fresh lifecycle handle")
            if h.replica then stop(a) end
            if h.replica then
            a:K2_SetActorLocation({X=s.x,Y=s.y,Z=s.z},false,{},true)
            a:K2_SetActorRotation({Pitch=0,Yaw=s.yaw or 0,Roll=0},true)
            if s.targetPid and s.targetPid>0 then
                assert(env.resolvePid,"native target resolver unavailable")
                if env.participant then assert(env.participant(s.targetPid)==true,"target is not a living participant") end
                local targeted,why=run(function() bindTarget(h,env.resolvePid(s.targetPid),s.targetPid) end)
                h.targetError=not targeted and why or nil
            end
            local fullAbilities=s.multiAbilities==true or s.abilitiesManaged==true or h.abilitiesManaged==true
                or (type(s.abilityGeneration)=="number" and s.abilityGeneration>=0)
            if not fullAbilities and s.skillSeq~=nil and s.skillSeq~=h.appliedSkill then
                if h.mirroredSkill then
                    local previous=h.mirroredSkill
                    G.cancelAbilities(a,function(short) return short==previous end)
                    h.mirroredSkill=nil
                end
                if s.skill and s.skill~="" then
                    local cls=assert((env.loadObject or G.loadObject)(s.skill),"skill unavailable")
                    assert(G.ascOf(a):TryActivateAbilityByClass(cls,true),"GAS activation failed")
                    h.mirroredSkill=name(cls:GetFName())
                end
                h.appliedSkill=s.skillSeq
            end
            if s.actionSeq~=nil and s.actionSeq~=h.appliedAction then
                if s.action and s.action~="" then
                    assert(type(s.action)=="string" and #s.action<=180,"montage asset identity exceeds 180 bytes")
                    local asset
                    if s.action:sub(1,1)=="/" then
                        asset=(env.loadObject or G.loadObject)(s.action)
                        assert(valid(asset),"montage asset unavailable: "..s.action)
                        assert(G.pathOf(asset)==s.action,"loaded montage asset identity mismatch")
                    else
                        assert(not s.action:find("/",1,true),"malformed montage asset path")
                        asset=G.montageByName(s.action) -- Legacy short-name packets only.
                    end
                    assert(G.playOn(a,assert(asset,"montage unavailable")),"montage failed")
                    h.mirroredAction=true
                elseif h.mirroredAction then
                    G.cutMontage(a); h.mirroredAction=false
                end
                h.appliedAction=s.actionSeq
            end
            if h.mirroredAction and s.actionPos and G.montageSetPos then G.montageSetPos(a,s.actionPos) end
            end
            if s.hp then
                assert(G.setAttr(a,"Health",math.max(1,s.hp)),"HP write failed")
            end
            if h.replica and h.targetError then error(h.targetError) end
            if not h.replica and env.participants and (not s.hp or s.hp>0) then
                local focused,why=B.focus(h); h.targetError=not focused and why or nil
                assert(focused,why)
            end
        end)
    end
    function B.damage(h,amount)
        if not B.exists(h) or h.replica or type(amount)~="number" or amount<0 or amount~=amount or amount==math.huge then return false end
        return G.setAttr(actor(h),"Health",math.max(1,G.attrOf(actor(h),"Health")-amount))
    end
    -- 12-23 用户"里武林也改"：Boss 判死后走游戏自己的死法（E.mobDie，和小怪 / 登楼同一段），句柄放手，尸体由调用方过几秒收。
    -- 返回 true / false, 原因——借用地图原有那只的（adopted）不能拆，撤不动下限的也算没成，调用方照旧 B.retire
    function B.die(h)
        if not B.exists(h) then return false,"boss gone" end
        if h.adopted then return false,"adopted" end
        if not E.mobDie then return false,"no mobDie" end
        local a=actor(h)
        for path in pairs(h.grantedAbilities or {}) do pcall(clearGrantedAbility,h,path) end
        local ok,why=E.mobDie(a)
        if not ok then return false,why end
        h.guardClass=nil; h.retired=true
        return B.forget(h)
    end
    function B.retire(h)
        if not h or h.removed then return true end
        if not valid(actor(h)) then return B.despawn(h) end
        local cleaned,why=B.apply(h,{hp=0})
        if not cleaned then return false,why end
        if h.adopted then
            -- Keep the original actor and ownership lock quiescent until round/map cleanup.
            h.retired=true
            return true
        end
        local destroyed,reason=B.despawn(h)
        if destroyed then h.retired=true end
        return destroyed,reason
    end
    -- 12-01：换世界后旧 Boss 随旧世界没了——只扔记录，不调它的函数（旧指针可能已指向别的对象，见 E.forgetWorld）
    function B.forget(h)
        if not h or h.removed then return true end
        h.removed=true
        if occupied[h.identity]==h then occupied[h.identity]=nil end
        if entities[h.eid]==h then entities[h.eid]=nil end
        return true
    end
    function B.despawn(h)
        if not h or h.removed then return true end
        if not valid(actor(h)) then
            h.removed=true
            if occupied[h.identity]==h then occupied[h.identity]=nil end
            if entities[h.eid]==h then entities[h.eid]=nil end
            return true
        end
        local cleaned,reason=run(function()
            local a=actor(h)
            if not h.adopted or h.prior then
                -- Quarantine before fallible cleanup; failed handles remain retryable.
                stop(a); a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false)
                if not h.deathCleaned then
                    G.cancelAbilities(a,function() return true end)
                    G.cutMontage(a)
                    G.stopBullets(a,false)
                end
                for path in pairs(h.grantedAbilities or {}) do clearGrantedAbility(h,path) end
                if h.adopted then
                    local prior=h.prior
                    restoreAttr(a,"Health",prior.hp,prior.hpBase)
                    if h.guardClass then assert(G.geRemoveCls(a,h.guardClass),"healthguard removal failed"); h.guardClass=nil end
                    local faction=assert(G.factionComp(a),"restore faction component unavailable")
                    faction:SetFaction({TagName=fn(prior.faction)})
                    assert(G.factionName(a,faction)==prior.faction,"restore faction mismatch")
                    for _,saved in pairs(h.savedTargets or {}) do
                        if valid(saved.script) then
                            saved.script.FoundActor=valid(saved.prior) and saved.prior or nil
                            if type(saved.cooldown)=="number" then saved.script.SwitchTargetCooldown=saved.cooldown end
                        end
                    end
                    restoreAttr(a,"Health_Min",prior.minHp,prior.minBase)
                    restoreAttr(a,"Health_Max",prior.maxHp,prior.maxBase)
                    restoreAttr(a,"Health",prior.hp,prior.hpBase)
                    a:K2_SetActorLocation(prior.position,false,{},true)
                    a:K2_SetActorRotation(prior.rotation,true)
                    if prior.movementMode~=nil then
                        local movement=assert(p(a,"CharacterMovement"),"restore movement component unavailable")
                        movement:SetMovementMode(prior.movementMode,prior.customMovementMode)
                        assert(p(movement,"MovementMode")==prior.movementMode and p(movement,"CustomMovementMode")==prior.customMovementMode,"restore movement mode mismatch")
                    end
                    a:SetActorHiddenInGame(prior.hidden); a:SetActorEnableCollision(prior.collision)
                    if valid(prior.brain) then
                        if prior.brainRunning or prior.brainPaused then prior.brain:RestartLogic() end
                        if prior.brainPaused then prior.brain:PauseLogic("PBZ royale restore") end
                        prior.brain:SetComponentTickEnabled(prior.brainTick)
                    end
                else
                    stop(a)
                    assert(G.destroyActor(a),"spawned actor destruction failed")
                    h.guardClass=nil -- Destroyed ASC owns GE cleanup; keep its guard until destruction succeeds.
                end
            end
            h.removed=true
            if occupied[h.identity]==h then occupied[h.identity]=nil end
            if entities[h.eid]==h then entities[h.eid]=nil end
        end)
        if not cleaned and valid(actor(h)) then
            pcall(stop,actor(h))
            pcall(function() actor(h):SetActorHiddenInGame(true) end)
            pcall(function() actor(h):SetActorEnableCollision(false) end)
        end
        return cleaned,reason
    end
    function B.loot(h)
        if not B.exists(h) or h.replica then return nil,"authority actor required" end
        local ok,result=pcall(function()
            local a=actor(h); local cls=a:GetClass(); local method
            -- Inspect the actual loaded UFunction, not an assumed script package.
            for _=1,8 do
                if not valid(cls) then break end
                cls:ForEachFunction(function(f) if name(f:GetFName())=="GetCombatLootDataBySelf" then method=f end end)
                if method then break end
                cls=cls:GetSuperStruct()
            end
            assert(valid(method),"native loot function unavailable")
            local signature={}
            local reflected=method:Reflection()
            local seen={}
            -- Never enumerate FProperties: this UE4SS build can native-crash doing so.
            for _,candidate in ipairs({"Level","EnemyLevel","InLevel","LootData","CombatLootData","OutLootData","OutCombatLootData","ReturnValue"}) do
                local field=reflected:GetProperty(candidate)
                if valid(field) then
                    local actual=name(field:GetFName())
                    if not seen[actual] then
                        local fieldClass=field:GetClass(); assert(valid(fieldClass),"invalid property class")
                        signature[#signature+1]={name=actual,kind=name(fieldClass:GetFName()),offset=field:GetOffset_Internal()}
                        seen[actual]=true
                    end
                end
            end
            table.sort(signature,function(x,y) return x.offset<y.offset end)
            assert(#signature==2,"loot signature requires explicit review: property count")
            local levelIndex,dataIndex
            for index,f in ipairs(signature) do
                if f.kind=="IntProperty" then assert(not levelIndex); levelIndex=index
                elseif f.kind=="StructProperty" then assert(not dataIndex); dataIndex=index
                else error("unsupported native loot parameter: "..f.name..":"..f.kind) end
            end
            assert(levelIndex and dataIndex,"unsupported native loot signature")
            local out={LootDust=0,LootItems={},LootWeapons={},Medicines={},Accessories={},ItemLevel=0}
            local args={}; args[levelIndex]=math.floor(assert(G.attrOf(a,"Level"))); args[dataIndex]=out
            local returned=a:GetCombatLootDataBySelf(table.unpack(args))
            if type(returned)=="table" or type(returned)=="userdata" then
                if p(returned,"LootDust")~=nil then out=returned end
            end
            local manifest={items={},dust=assert(tonumber(p(out,"LootDust")))}
            assert(math.type(manifest.dust)=="integer" and manifest.dust>=0,"invalid native loot dust")
            local function entries(container,cb)
                assert(container~=nil,"missing loot field")
                if type(container)=="table" and not container.ForEach then for k,v in pairs(container) do cb(k,v) end
                else container:ForEach(function(k,v) cb(un(k),un(v)) end) end
            end
            local function add(kind,id,count)
                assert(id~="None" and id~="" and math.type(count)=="integer" and count>0,"invalid native loot item")
                manifest.items[#manifest.items+1]={kind=kind,id=id,count=count}
            end
            entries(p(out,"LootItems"),function(k,v) add("prop",name(k),v) end)
            entries(p(out,"LootWeapons"),function(k,v) assert(type(v)=="boolean"); add(v and "weapon" or "shachi",name(k),1) end)
            entries(p(out,"Medicines"),function(_,v) add("medicine",name(v),1) end)
            entries(p(out,"Accessories"),function(_,v) add("accessory",name(v),1) end)
            table.sort(manifest.items,function(x,y) return x.kind..":"..x.id<y.kind..":"..y.id end)
            return manifest
        end)
        if ok then return result end; return nil,tostring(result)
    end
    E.boss=B
-- ↓ 引擎适配后半：怪物生成 / 藏起 / 战斗上限 / 贴地等 搬到 pbz_royale_engine2.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("pbz_royale_engine2", {
    env = env, BOX__ = BOX__, G = G, E = E,
    B = B, TOUCH = TOUCH, un = un, p = p,
    valid = valid, name = name, fn = fn, each = each,
    run = run, claimAddr = claimAddr, notResident = notResident, stop = stop,
    compTick = compTick, parkRegister = parkRegister, parkForget = parkForget, targetSelectors = targetSelectors,
})
-- 12-25 替身第二版跟随 + StopAI + 位置包（docs/MOB_SYNC_V2.md）：要在 engine2 之后载入，接管它的 followTo / followStep / followEnd
PART("pbz_royale_follow", { env = env, G = G, E = E, p = p, valid = valid, stop = stop })
    return E
end
