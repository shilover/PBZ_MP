-- pbz_royale_engine2.lua —— 从 pbz_royale_engine.lua 原样搬出来的一段：引擎适配后半：怪物生成 / 藏起 / 战斗上限 / 贴地等（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local env, BOX__, G, E, B, TOUCH, un, p = P__.env, P__.BOX__, P__.G, P__.E, P__.B, P__.TOUCH, P__.un, P__.p
local valid, name, fn, each, run, claimAddr, notResident, stop = P__.valid, P__.name, P__.fn, P__.each, P__.run, P__.claimAddr, P__.notResident, P__.stop
local compTick, parkRegister, parkForget, targetSelectors = P__.compTick, P__.parkRegister, P__.parkForget, P__.targetSelectors
    -- 钟的游戏数据（11-24：开局按钟的坐标直接摆人，有的钟在后街关卡、坐标在庞镇关卡里是悬空石块）：
    -- 运行时读 DT_BellData 的 BellID / MapID / MapLayer / TeleportTransform（敲钟传送时游戏放人的地方）和
    -- DT_MapData 的 MapID → LevelName，返回 { [钟 ID] = { map, level, layer, x, y, z, yaw } }, 说明 / nil, 原因
    local BELL_DT="/Game/PBZContent/DataTable/UI/DT_BellData.DT_BellData"
    local MAP_DT="/Game/PBZContent/DataTable/UI/DT_MapData.DT_MapData"
    local function column(tbl,lib,col)
        local ok,arr=pcall(function() return lib:GetDataTableColumnAsString(tbl,fn(col)) end)
        if not ok or arr==nil then return nil end
        local t={}
        local function one(_,s)
            if type(s)~="string" then pcall(function() local g=s:get(); if g~=nil then s=g end end) end
            if type(s)~="string" then pcall(function() s=s:ToString() end) end
            t[#t+1]=type(s)=="string" and s or ""
        end
        if type(arr)=="table" and not arr.ForEach then for i,v in ipairs(arr) do one(i,v) end
        else pcall(function() arr:ForEach(function(i,v) one(i,v) end) end) end
        return t
    end
    local function ident(s) return type(s)=="string" and s:match("([%w_]+)[^%w_]*$") or nil end
    function E.bellTable()
        local sfo=env.StaticFindObject or StaticFindObject
        local bt,mt=sfo(BELL_DT),sfo(MAP_DT)
        local lib=sfo("/Script/Engine.Default__DataTableFunctionLibrary")
        if not (valid(bt) and valid(mt) and valid(lib)) then return nil,"DT_BellData / DT_MapData / DataTableFunctionLibrary not loaded" end
        local ids,maps,layers,xfs=column(bt,lib,"BellID"),column(bt,lib,"MapID"),column(bt,lib,"MapLayer"),column(bt,lib,"TeleportTransform")
        local mids,levels=column(mt,lib,"MapID"),column(mt,lib,"LevelName")
        if not (ids and maps and xfs and mids and levels) then return nil,"DataTable columns unreadable" end
        local levelOf={}
        for i,m in ipairs(mids) do local k=ident(m); if k then levelOf[k:lower()]=ident(levels[i]) end end
        local out,n,bad={},0,0
        for i,raw in ipairs(ids) do
            local id=ident(raw)
            local x=tonumber((xfs[i] or ""):match("Translation=%(X=([%-%d%.eE+]+)"))
            local y=tonumber((xfs[i] or ""):match("Translation=%(X=[^,]+,Y=([%-%d%.eE+]+)"))
            local z=tonumber((xfs[i] or ""):match("Translation=%(X=[^,]+,Y=[^,]+,Z=([%-%d%.eE+]+)"))
            if id and x and y and z then
                local qz=tonumber((xfs[i] or ""):match("Rotation=%(X=[^,]+,Y=[^,]+,Z=([%-%d%.eE+]+)")) or 0
                local qw=tonumber((xfs[i] or ""):match("Rotation=%(X=[^,]+,Y=[^,]+,Z=[^,]+,W=([%-%d%.eE+]+)")) or 1
                local map=ident(maps[i])
                out[id]={map=map,level=map and levelOf[map:lower()] or nil,layer=tonumber(ident(layers and layers[i] or "")),
                         x=x,y=y,z=z,yaw=math.deg(2*math.atan(qz,qw))}
                n=n+1
            else bad=bad+1 end
        end
        if n==0 then return nil,"no bell rows parsed (first TeleportTransform: "..tostring(xfs[1])..")" end
        local idl={}
        for id in pairs(out) do idl[#idl+1]=id end
        table.sort(idl); E.bellIds=idl       -- 对局中禁传送用（E.teleportBlock）
        return out,string.format("%d bells, %d unparsed, %d maps",n,bad,#mids)
    end
    -- 对局中禁止传送（11-24 用户：开地图还能传送，而且地图传送把游戏弄崩了）：
    -- 游戏自己的开关 BellManager.DisableTeleportBellIDs（不能传送去的钟）+ 每个已加载的钟 MelodiousBell.bDisableTeleport。
    -- 只记我们加的 / 改的，restore 原样撤回。开局走的 PBZSaveLoadSubsystem:TeleportTo 不经过钟，不受影响。
    -- 12-01：还原前核对缓存对象还是不是当初那个（世界分区卸掉远处格子 / 换世界后内存可能被别的对象占用）；对不上不碰、记日志
    local staleN=0
    local function identOf(o) if E.ident then local ok,id=pcall(E.ident,o); if ok then return id end end end
    local function stillSame(o,id,what)
        if not valid(o) then return false end
        if id==nil or not E.sameIdent then return true end
        local okS,same,nowId=pcall(E.sameIdent,o,id)
        if okS and same then return true end
        staleN=staleN+1
        TOUCH.mark("旧指针跳过 "..tostring(what))
        if staleN<=8 and env.log then pcall(env.log,"!! 庞镇诊断（旧指针）：%s 记的是 %s，现在是 %s，不碰",tostring(what),tostring(id),tostring(nowId)) end
        return false
    end
    E.stillSame=stillSame
    local tpBlock={added={},bells={}}
    -- 12-01 用户"关掉"：切回真实存档换关卡偶发崩在 PBZ.exe+0x128678c（四次），崩时拆的那张字典形状和 BellManager.RecentlyInteractedBellIDByMap
    -- 一样，而模组运行时往 BellManager 里写的只有 DisableTeleportBellIDs（UE4SS TSet Add / Remove 各 186 个，11-30 往同一对象的
    -- ActivateBellIDs 写就崩过一次）。先不写它，看还崩不崩（推测，没证实）。禁传送靠已加载的钟 bDisableTeleport + 放大的禁传区域
    E.TP_BELLSET=false
    -- 11-30 用户"铃铛交互开启的剧情可以默认就是已看过的状态么"：庞镇新号的 BellManager.ActivateBellIDs 只有 2 个（真实存档 178 个），
    -- 碰没激活的钟会播第一次激活的过场。把钟都加进"已激活"（只在庞镇存档里，不撤回）
    function E.activateBells(ids)
        local find=env.FindFirstOf or G.FindFirstOf or FindFirstOf
        local okM,mgr=pcall(find,"BellManager")
        local set=valid(mgr) and p(mgr,"ActivateBellIDs") or nil
        if not set then return 0,"读不到 BellManager.ActivateBellIDs" end
        local n,bad,err=0,0,nil
        for _,id in ipairs(ids or {}) do
            local has=false
            pcall(function() has=set:Contains(fn(id))==true end)
            if not has then
                local ok,e=pcall(function() set:Add(fn(id)) end)
                if ok then n=n+1 else bad=bad+1; err=e end
                TOUCH.mark("ActivateBellIDs:Add"..(ok and "" or "（失败）"),id)
            end
        end
        return n,bad>0 and string.format("失败 %d：%s",bad,tostring(err)) or nil
    end
    function E.teleportBlock(on,ids)
        local parts={}
        local find=env.FindFirstOf or G.FindFirstOf or FindFirstOf
        local all=env.findAll or G.FindAllOf or FindAllOf
        local okM,mgr=pcall(find,"BellManager")
        local set=valid(mgr) and p(mgr,"DisableTeleportBellIDs") or nil
        if on then
            local n,bad,err=0,0,nil
            if not E.TP_BELLSET then
                parts[#parts+1]="BellManager 禁传名单不写（E.TP_BELLSET 关）"
            elseif set then
                for _,id in ipairs(ids or {}) do
                    if not tpBlock.added[id] then
                        local has=false
                        pcall(function() has=set:Contains(fn(id))==true end)
                        if not has then
                            local ok,e=pcall(function() set:Add(fn(id)) end)
                            if ok then tpBlock.added[id]=true; n=n+1 else bad=bad+1; err=e end
                            TOUCH.mark("DisableTeleportBellIDs:Add"..(ok and "" or "（失败）"),id)
                        end
                    end
                end
                parts[#parts+1]=string.format("BellManager 加了 %d 个钟%s",n,bad>0 and string.format("（失败 %d：%s）",bad,tostring(err)) or "")
            else parts[#parts+1]="!! 读不到 BellManager.DisableTeleportBellIDs" end
            local m=0
            for _,b in ipairs((pcall(all,"MelodiousBell") and all("MelodiousBell")) or {}) do
                if valid(b) and not tpBlock.bells[b] then
                    local was
                    pcall(function() was=b.bDisableTeleport end)
                    if was~=true then
                        if pcall(function() b.bDisableTeleport=true end) then tpBlock.bells[b]=identOf(b) or true; m=m+1; TOUCH.mark("钟 bDisableTeleport=true") end
                    end
                end
            end
            parts[#parts+1]=string.format("已加载的钟关了 %d 个",m)
        else
            local n=0
            if set then
                for id in pairs(tpBlock.added) do
                    local ok=pcall(function() set:Remove(fn(id)) end)
                    if ok then n=n+1 end
                    TOUCH.mark("DisableTeleportBellIDs:Remove"..(ok and "" or "（失败）"),id)
                end
            end
            local m=0
            for b,id in pairs(tpBlock.bells) do
                if stillSame(b,type(id)=="string" and id or nil,"钟 bDisableTeleport") and pcall(function() b.bDisableTeleport=false end) then m=m+1 end
            end
            tpBlock.added,tpBlock.bells={},{}
            parts[#parts+1]=string.format("撤回 BellManager %d 个、钟 %d 个",n,m)
        end
        return table.concat(parts,"；")
    end
    -- 游戏自己的 C++ 类：先按 /Script/ProjectPBZ 找，再按 PBZCombatAsset，最后拿场景里现成的一个的类
    local function scriptClass(n)
        local sfo=env.StaticFindObject or StaticFindObject
        for _,mod in ipairs({"ProjectPBZ","PBZCombatAsset"}) do
            local ok,c=pcall(sfo,"/Script/"..mod.."."..n)
            if ok and valid(c) then return c end
        end
        local find=env.FindFirstOf or G.FindFirstOf or FindFirstOf
        local ok,a=pcall(find,n)
        if ok and valid(a) then local okC,c=pcall(function() return a:GetClass() end); if okC and valid(c) then return c end end
        return nil
    end
    -- 对局中禁地图传送（11-24 用户：从游戏地图传送能离开这张图；钟的禁传开关地图传送不看）。
    -- 实验：游戏有专门禁地图传送的区域 PBZTeleportBlockVolume（PBZLevelActorManager.TeleportBlockVolumes 登记），
    -- 体积形状来自关卡里画好的刷子，模组新生成的没有刷子、可能不生效 → 优先借关卡里现成的一个，
    -- 改成可移动、放大 SCALE 倍、每次检查挪到玩家身上；结束放回原位置 / 大小 / 可移动性。
    -- 一个都没有时生成一个新的（大概率不生效），日志写明是哪种。
    E.TPZONE_SCALE=200
    local tpZone=nil
    function E.tpZone(on,at)
        local all=env.findAll or G.FindAllOf or FindAllOf
        if on then
            if tpZone and valid(tpZone.a) then
                if at then pcall(function() tpZone.a:K2_SetActorLocation({X=at.X,Y=at.Y,Z=at.Z},false,{},true) end) end
                return nil
            end
            tpZone=nil
            local okV,vols=pcall(all,"PBZTeleportBlockVolume")
            local v=okV and vols and vols[1] or nil
            if valid(v) then
                local rec={a=v,borrowed=true}
                pcall(function() rec.loc=v:K2_GetActorLocation(); rec.scale=v:GetActorScale3D() end)
                local root=p(v,"RootComponent") or p(v,"BrushComponent")
                if valid(root) then pcall(function() rec.mob=root.Mobility; root:SetMobility(2) end) end
                rec.root=root
                pcall(function() v:SetActorScale3D({X=E.TPZONE_SCALE,Y=E.TPZONE_SCALE,Z=E.TPZONE_SCALE}) end)
                if at then pcall(function() v:K2_SetActorLocation({X=at.X,Y=at.Y,Z=at.Z},false,{},true) end) end
                tpZone=rec
                TOUCH.mark("借关卡禁传区域（改缩放 / 移动性）")
                return string.format("借了关卡里的禁传区域 %s（场景里有 %d 个），放大 %d 倍跟着玩家",name(v:GetFName()),#vols,E.TPZONE_SCALE)
            end
            local cls=scriptClass("PBZTeleportBlockVolume")
            if not valid(cls) then return "!! 找不到 PBZTeleportBlockVolume 类" end
            local world=(G.world and G.world()) or (env.UEHelpers and env.UEHelpers.GetWorld())
            local okS,a=pcall(function() return world:SpawnActor(cls,{X=at and at.X or 0,Y=at and at.Y or 0,Z=at and at.Z or 0},{Pitch=0,Yaw=0,Roll=0}) end)
            if not (okS and valid(a)) then return "!! 生成禁传区域失败 "..tostring(a) end
            pcall(function() a:SetActorScale3D({X=E.TPZONE_SCALE,Y=E.TPZONE_SCALE,Z=E.TPZONE_SCALE}) end)
            tpZone={a=a,borrowed=false}
            TOUCH.spawn("禁传区域",a)
            return "关卡里没有现成的禁传区域，新生成了一个（没有刷子形状，可能不生效）"
        end
        if not tpZone then return nil end
        local r,msg=tpZone,nil
        if valid(r.a) then
            if r.borrowed then
                pcall(function() r.a:SetActorScale3D(r.scale) end)
                pcall(function() r.a:K2_SetActorLocation(r.loc,false,{},true) end)
                if valid(r.root) and r.mob~=nil then pcall(function() r.root:SetMobility(r.mob) end) end
                msg="禁传区域放回原处"
            else
                pcall(function() r.a:K2_DestroyActor() end)
                TOUCH.mark("销毁 禁传区域")
                msg="禁传区域删掉"
            end
        end
        tpZone=nil
        return msg
    end
    -- 挑战 / 通关 Boss 在游戏地图上标出来（11-24 用户：能在地图上标记挑战 Boss 位置么）。
    -- 实验：地图上的任务目标点 = MapTargetPointActor + MapTargetPointComponent（TargetPointActorID / TargetPointType
    -- Quest=1 / TargetMapID），MapSubsystem.TargetPointComponents 按 ID 登记。生成一个放在 Boss 位置、登记进去；撤掉时删。
    local mapMarks={}
    function E.mapMark(id,pos)
        local old=mapMarks[id]
        if not pos then
            if old then
                local okR=pcall(function() local ms=(env.FindFirstOf or FindFirstOf)("MapSubsystem"); ms.TargetPointComponents:Remove(fn(id)) end)
                TOUCH.mark("TargetPointComponents:Remove"..(okR and "" or "（失败）"),id)
                if valid(old.a) then pcall(function() old.a:K2_DestroyActor() end); TOUCH.mark("销毁 地图目标点") end
                mapMarks[id]=nil
            end
            return nil
        end
        if old and valid(old.a) then
            pcall(function() old.a:K2_SetActorLocation({X=pos.x,Y=pos.y,Z=pos.z},false,{},true) end)
            return nil
        end
        local cls=scriptClass("MapTargetPointActor")
        if not valid(cls) then return "!! 找不到 MapTargetPointActor 类" end
        local world=(G.world and G.world()) or (env.UEHelpers and env.UEHelpers.GetWorld())
        local okS,a=pcall(function() return world:SpawnActor(cls,{X=pos.x,Y=pos.y,Z=pos.z},{Pitch=0,Yaw=0,Roll=0}) end)
        if not (okS and valid(a)) then return "!! 生成地图目标点失败 "..tostring(a) end
        TOUCH.spawn("地图目标点",a)
        local c=p(a,"MapTargetPointComponent")
        local parts={}
        if valid(c) then
            parts[#parts+1]=pcall(function() c.TargetPointActorID=fn(id) end) and "ID 写了" or "!! ID 没写上"
            parts[#parts+1]=pcall(function() c.TargetPointType=1 end) and "类型 Quest" or "!! 类型没写上"
            parts[#parts+1]=pcall(function() c.TargetMapID=fn("PangZhen") end) and "地图 PangZhen" or "!! 地图没写上"
            local okR=pcall(function() local ms=(env.FindFirstOf or FindFirstOf)("MapSubsystem"); ms.TargetPointComponents:Add(fn(id),c) end)
            parts[#parts+1]=okR and "登记进 MapSubsystem" or "!! 没登记进 MapSubsystem"
            TOUCH.mark("TargetPointComponents:Add"..(okR and "" or "（失败）"),id)
        else parts[#parts+1]="!! 没有 MapTargetPointComponent" end
        mapMarks[id]={a=a,c=c}
        return "地图目标点 "..id.."："..table.concat(parts,"、")
    end
    -- 对局中钟整个不能敲（11-24 用户截图：禁了传送后敲钟菜单还在，能升级装备 / 买卖 / 保存记忆）。
    -- usmap：PBZCheckPoint.InteractionComp、MelodiousBell.InteractRegionComp 是钟的交互组件 → 关碰撞 + 停用；
    -- 记下原来的碰撞设置，结束原样开回。钟随世界分区流式加载，所以由调用方定期补扫（只处理新出现的钟）。
    -- 按地址记（每次 FindAllOf 拿到的是新包装，按对象当键会同一个钟关好几遍、还原时把"已关"当原值写回）
    local bellLock={}
    function E.bellForget() bellLock={} end      -- 换世界：钟随旧世界没了，不去碰（12-01 起 E.forgetWorld 一起扔）
    function E.bellLock(on)
        local all=env.findAll or G.FindAllOf or FindAllOf
        local n,bad,err=0,0,nil
        if on then
            local okB,bells=pcall(all,"MelodiousBell")
            for _,b in ipairs(okB and bells or {}) do
                local key
                pcall(function() key=b:GetAddress() end)
                key=key or b
                if valid(b) and bellLock[key]==nil then
                    local rec={}
                    for _,k in ipairs({"InteractionComp","InteractRegionComp"}) do
                        local c=p(b,k)
                        if valid(c) then
                            local prev
                            pcall(function() prev=c:GetCollisionEnabled() end)
                            local ok1=pcall(function() c:SetCollisionEnabled(0) end)
                            local ok2,e=pcall(function() c:Deactivate() end)
                            if ok1 or ok2 then rec[#rec+1]={c=c,prev=prev} else bad=bad+1; err=e end
                        end
                    end
                    rec.b=b
                    rec.id=identOf(b)
                    bellLock[key]=rec
                    if #rec>0 then n=n+1 end
                end
            end
            return n,bad>0 and string.format("钟交互关掉失败 %d：%s",bad,tostring(err)) or nil
        end
        for _,rec in pairs(bellLock) do
            local b=rec.b
            if stillSame(b,rec.id,"钟交互锁") then
                for _,r in ipairs(rec) do
                    if valid(r.c) then
                        pcall(function() r.c:Activate(false) end)
                        if r.prev~=nil then pcall(function() r.c:SetCollisionEnabled(r.prev) end) end
                    end
                end
                n=n+1
            end
        end
        bellLock={}
        return n
    end
    -- Boss 战的雾门 / 空气墙（11-24 用户：刷 Boss 后的空气墙挡路很严重；"随 boss 战斗开始出现、随 boss 死亡消失"）。
    -- 资产查证：AI 组脚本 MobGroupScript_LinkFogDoor（OnMobGroupInCombat / OnMobGroupCleared）按自己的数组
    -- FogDoorsToActivate 去激活关卡里摆好的 BP_FogDoor（门自己有 Activate / Deactivate / Open / Close / ResetToDefaultState）。
    -- 做法：① 对局开始起把每个组脚本的 FogDoorsToActivate 清空（记下原来的，结束原样放回）→ Boss 开战不再拉门；
    --       ② 兜底：每次扫到 bDesiredState 为真的门（开战已经拉起来的）调它自己的 Deactivate。
    E.FOG_DOOR="BP_FogDoor_C"
    E.FOG_LINK="MobGroupScript_LinkFogDoor_C"
    local fogLinks={}      -- 组脚本对象 → 原来的门数组（Lua 表）
    local fogIds={}        -- 12-01：组脚本对象 → 记下时的身份（地址 + 全名），写回前核对
    local function arrItems(arr)
        local t={}
        if arr==nil then return t end
        pcall(function() arr:ForEach(function(_,v) local o=un(v); if o~=nil then t[#t+1]=o end end) end)
        return t
    end
    function E.fogWalls(on)
        local all=env.findAll or G.FindAllOf or FindAllOf
        local notes={}
        if on then
            local okL,links=pcall(all,E.FOG_LINK)
            for _,s in ipairs(okL and links or {}) do
                if valid(s) and fogLinks[s]==nil then
                    local arr=p(s,"FogDoorsToActivate")
                    local items=arrItems(arr)
                    if #items>0 then
                        local okE=pcall(function() arr:Empty() end)
                        TOUCH.mark("FogDoorsToActivate:Empty"..(okE and "" or "（失败）"),#items)
                        fogLinks[s]=items
                        fogIds[s]=identOf(s)
                        notes[#notes+1]=string.format("组脚本 %s 不再拉 %d 道门%s",name(s:GetFName()),#items,okE and "" or " !!清空失败")
                    else fogLinks[s]={} end
                end
            end
            local okD,doors=pcall(all,E.FOG_DOOR)
            for _,d in ipairs(okD and doors or {}) do
                if valid(d) then
                    local st; pcall(function() st=d.bDesiredState end)
                    if st==true then
                        local okX,err=pcall(function() d:Deactivate() end)
                        TOUCH.mark("雾门 Deactivate")
                        local l; pcall(function() l=d:K2_GetActorLocation() end)
                        notes[#notes+1]=string.format("门 %s（%.0f, %.0f, %.0f）已拉起，调 Deactivate %s",name(d:GetFName()),l and l.X or 0,l and l.Y or 0,l and l.Z or 0,okX and "成功" or ("!! "..tostring(err)))
                    end
                end
            end
        else
            local n=0
            for s,items in pairs(fogLinks) do
                if #items>0 and stillSame(s,fogIds[s],"雾门组脚本") then
                    local arr=p(s,"FogDoorsToActivate")
                    local ok=pcall(function() for i,o in ipairs(items) do arr[i]=o end end)
                    if ok then n=n+1 end
                    TOUCH.mark("FogDoorsToActivate 写回"..(ok and "" or "（失败）"),#items)
                end
            end
            fogLinks,fogIds={},{}
            if n>0 then notes[#notes+1]=string.format("放回 %d 个组脚本的门",n) end
        end
        return notes
    end
    -- 11-29 实验：自己生成雾门当实体空气墙（游戏里没这么用过；只记结果，不当成功）。
    -- 返回 actor, notes（生成 / Activate / 碰撞 / 包围盒 / bDesiredState 各一条）
    E.FOG_DOOR_PATHS={
        TotalBlock="/Game/PBZContent/Blueprint/Item/BP_FogDoorTotalBlock.BP_FogDoorTotalBlock_C",
        FogDoor="/Game/PBZContent/Blueprint/Item/BP_FogDoor.BP_FogDoor_C",
    }
    function E.spawnFogDoor(kind,pos,yaw)
        local notes={}
        local path=E.FOG_DOOR_PATHS[kind]
        if not path then return nil,{"没有这种门 "..tostring(kind)} end
        local okC,cls=pcall(function() return (env.loadObject or G.loadObject)(path) end)
        if not (okC and valid(cls)) then return nil,{"类加载不了 "..path.."："..tostring(cls)} end
        local world=(G.world and G.world()) or (env.UEHelpers and env.UEHelpers.GetWorld())
        if not valid(world) then return nil,{"拿不到世界"} end
        local okS,a=pcall(function() return world:SpawnActor(cls,{X=pos.x,Y=pos.y,Z=pos.z},{Pitch=0,Yaw=yaw or 0,Roll=0}) end)
        if not (okS and valid(a)) then return nil,{"SpawnActor 失败："..tostring(a)} end
        TOUCH.spawn("雾门",a)
        notes[#notes+1]="生成了 "..name(a:GetFName())
        -- 11-29 实测：TotalBlock 生成出来就挡人，不用调 Activate / Close（a[f](a) 这种写法在 UE4SS 里也调不动）
        local col; pcall(function() col=a:GetActorEnableCollision() end)
        notes[#notes+1]="碰撞开着="..tostring(col)
        local hidden; pcall(function() hidden=a.bHidden end)
        notes[#notes+1]="隐藏="..tostring(hidden)
        pcall(function()
            local o,e={X=0.0,Y=0.0,Z=0.0},{X=0.0,Y=0.0,Z=0.0}
            local _,r2=a:GetActorBounds(false,o,e)
            local b=(type(r2)=="table" and r2) or e
            notes[#notes+1]=string.format("包围盒半边长 X %.0f / Y %.0f / Z %.0f（中心 %.0f, %.0f, %.0f）",b.X or 0,b.Y or 0,b.Z or 0,o.X or 0,o.Y or 0,o.Z or 0)
        end)
        return a,notes
    end
    function E.destroyActor(a)
        if not valid(a) then return false end
        TOUCH.mark("销毁 destroyActor")
        return pcall(function() a:K2_DestroyActor() end)
    end
    -- 11-29 用户："设置两个坐标，他们之间生成雾墙"。BP_FogDoorTotalBlock 是沿自己的样条线 Spline 拼的隐形墙
    -- （SplineMeshComponent，碰撞 Profile_LA_InvisibleWall）+ 雾特效。做法：生成后读样条线首尾两点（本地坐标），
    -- 把整个 actor 转到 A→B 方向、沿样条线那一轴拉长到 A、B 的距离，再挪到首点落在 A 上。
    -- 返回 actor, notes；读不到样条线就按"本地 X 轴、长 GetSplineLength（再不行 1000）"猜，日志写明是猜的。
    -- 11-29 实测（用户："生成一直是歪的""特效只显示在第一个点上"）：门自带样条线本地 (0,0,0)→(100,0,0) 只有 1 米，
    -- 整个 actor 拉 8–12 倍后雾特效（Niagara 按样条线画、不认 actor 缩放）只有第一个点那 1 米。
    -- 改成 E.spawnFogWall2：生成时就朝 A→B、不缩放；把样条线末点挪到本地 (|AB|,0,0)，再让门按新样条线重建
    -- （调门自己的 ConstructFogDoor；没多出样条线网格就直接改已有网格的首尾 SetStartAndEnd），雾特效 ResetSystem。
    -- 日志写样条线末点最后的世界坐标，和 B 对照。旧的拉伸做法留作 spawnFogWall（ROY 不再用）。
    local function compsOf(actor,clsPath)
        local list={}
        pcall(function()
            local cls=StaticFindObject(clsPath)
            local arr=actor:K2_GetComponentsByClass(cls)
            arr:ForEach(function(_,v) local c=un(v); if valid(c) then list[#list+1]=c end end)
        end)
        return list
    end
    function E.spawnFogWall2(a,b)
        local notes={}
        local z=math.min(a.z,b.z)-90.0
        local dx,dy=b.x-a.x,b.y-a.y
        local wlen=math.sqrt(dx*dx+dy*dy)
        local yaw=math.deg(math.atan(dy,dx))
        local actor,n0=E.spawnFogDoor("TotalBlock",{x=a.x,y=a.y,z=z},yaw)
        for _,s in ipairs(n0 or {}) do notes[#notes+1]=s end
        if not actor then return nil,notes end
        local sp=p(actor,"Spline")
        local n=2
        pcall(function() n=sp:GetNumberOfSplinePoints() end)
        local meshes0=compsOf(actor,"/Script/Engine.SplineMeshComponent")
        local old={}
        for i,c in ipairs(meshes0) do
            pcall(function()
                local s0,e0=c:GetStartPosition(),c:GetEndPosition()
                local t0,t1=c:GetStartTangent(),c:GetEndTangent()
                old[i]={s=s0,e=e0,ts=t0,te=t1}
                notes[#notes+1]=string.format("网格%d 首（%.0f,%.0f,%.0f）尾（%.0f,%.0f,%.0f）",i,s0.X,s0.Y,s0.Z,e0.X,e0.Y,e0.Z)
            end)
        end
        local okSet,eSet=pcall(function()
            for i=1,n-1 do sp:SetLocationAtSplinePoint(i,{X=wlen*i/(n-1),Y=0.0,Z=0.0},0,i==n-1) end
        end)
        notes[#notes+1]=string.format("墙长 %.0f 厘米、朝向 %.0f，样条线 %d 个点改末点 %s",wlen,yaw,n,okSet and "成功" or ("失败 "..tostring(eSet)))
        local okC,eC=pcall(function() actor:ConstructFogDoor() end)
        local meshes1=compsOf(actor,"/Script/Engine.SplineMeshComponent")
        notes[#notes+1]=string.format("调 ConstructFogDoor %s，样条线网格 %d → %d 个",okC and "成功" or ("失败 "..tostring(eC)),#meshes0,#meshes1)
        if #meshes1<=#meshes0 then      -- 没重建出新网格：自己把已有网格按比例拉到新长度
            local k=wlen/100.0
            local fixed=0
            for i,c in ipairs(meshes0) do
                local o=old[i]
                if o then
                    local ok=pcall(function()
                        local e={X=o.s.X+(o.e.X-o.s.X)*k,Y=o.s.Y+(o.e.Y-o.s.Y)*k,Z=o.s.Z+(o.e.Z-o.s.Z)*k}
                        local ts={X=o.ts.X*k,Y=o.ts.Y*k,Z=o.ts.Z*k}
                        local te={X=o.te.X*k,Y=o.te.Y*k,Z=o.te.Z*k}
                        c:SetStartAndEnd(o.s,ts,e,te,true)
                    end)
                    if ok then fixed=fixed+1 end
                end
            end
            notes[#notes+1]=string.format("自己改网格首尾 %d / %d 个",fixed,#meshes0)
        end
        local fx=compsOf(actor,"/Script/Niagara.NiagaraComponent")
        local reset=0
        for _,c in ipairs(fx) do if pcall(function() c:ResetSystem() end) then reset=reset+1 end end
        notes[#notes+1]=string.format("雾特效 %d 个，重置 %d 个",#fx,reset)
        pcall(function()
            local w=sp:GetLocationAtSplinePoint(n-1,1)
            notes[#notes+1]=string.format("样条线末点世界坐标（%.0f, %.0f, %.0f），离 B %.0f 厘米",w.X,w.Y,w.Z,math.sqrt((w.X-b.x)^2+(w.Y-b.y)^2))
        end)
        return actor,notes
    end
    function E.spawnFogWall(a,b)
        local notes={}
        local z=math.min(a.z,b.z)-90.0
        local actor,n0=E.spawnFogDoor("TotalBlock",{x=a.x,y=a.y,z=z},0)
        for _,s in ipairs(n0 or {}) do notes[#notes+1]=s end
        if not actor then return nil,notes end
        local sp=p(actor,"Spline")
        local p0,p1,guess
        pcall(function()
            local n=sp:GetNumberOfSplinePoints()
            local q0=sp:GetLocationAtSplinePoint(0,0)
            local q1=sp:GetLocationAtSplinePoint(n-1,0)
            p0={x=q0.X,y=q0.Y,z=q0.Z}; p1={x=q1.X,y=q1.Y,z=q1.Z}
            notes[#notes+1]=string.format("样条线 %d 个点，本地首点（%.0f, %.0f, %.0f）末点（%.0f, %.0f, %.0f）",n,p0.x,p0.y,p0.z,p1.x,p1.y,p1.z)
        end)
        if not (p0 and p1) or ((p1.x-p0.x)^2+(p1.y-p0.y)^2)<1 then
            local len; pcall(function() len=tonumber(sp:GetSplineLength()) end)
            len=(len and len>1) and len or 1000.0
            p0,p1,guess={x=0,y=0,z=0},{x=len,y=0,z=0},true
            notes[#notes+1]=string.format("!! 样条线首尾读不到，按本地 X 轴长 %.0f 猜",len)
        end
        local lx,ly=p1.x-p0.x,p1.y-p0.y
        local llen=math.sqrt(lx*lx+ly*ly)
        local dx,dy=b.x-a.x,b.y-a.y
        local wlen=math.sqrt(dx*dx+dy*dy)
        local s=wlen/llen
        local alongX=math.abs(lx)>=math.abs(ly)
        local sc={X=alongX and s or 1.0,Y=alongX and 1.0 or s,Z=1.0}
        local yaw=math.deg(math.atan(dy,dx))-math.deg(math.atan(ly,lx))
        local r=math.rad(yaw)
        local sx,sy=p0.x*sc.X,p0.y*sc.Y
        local loc={X=a.x-(math.cos(r)*sx-math.sin(r)*sy),Y=a.y-(math.sin(r)*sx+math.cos(r)*sy),Z=z-p0.z}
        local okSc,e1=pcall(function() actor:SetActorScale3D(sc) end)
        local okRo,e2=pcall(function() actor:K2_SetActorRotation({Pitch=0.0,Yaw=yaw,Roll=0.0},false) end)
        local okLo,e3=pcall(function() actor:K2_SetActorLocation(loc,false,{},false) end)
        notes[#notes+1]=string.format("墙长 %.0f 厘米（样条线本地 %.0f，%s 轴拉 %.2f 倍%s），朝向 %.0f；缩放 %s / 转向 %s / 挪位 %s",
            wlen,llen,alongX and "X" or "Y",s,guess and "，猜的" or "",yaw,
            okSc and "成功" or ("失败 "..tostring(e1)),okRo and "成功" or ("失败 "..tostring(e2)),okLo and "成功" or ("失败 "..tostring(e3)))
        return actor,notes
    end
    -- 普通小怪（docs/ROYALE_KIT.md §4）：只在本机刷，不进共享 Boss 那套（没有权威 / 同步 / 锁血）。
    -- 类按路径加载，SpawnActor + SpawnDefaultController；阵营不改（怪物蓝图默认敌对，日志写读到的阵营）。
    local mobClass={}
    -- 换世界前（12-01 诊断）：这个世界里动过什么 + 此刻几个容器的大小；报完清零（下个世界重新记）
    local function cnum(c)
        if c==nil then return "读不到" end
        for _,m in ipairs({"Num","GetArrayNum"}) do
            local ok,v=pcall(function() return c[m](c) end)
            if ok and type(v)=="number" then return v end
        end
        local n=0
        if pcall(function() c:ForEach(function() n=n+1 end) end) then return n end
        return "?"
    end
    function E.touchReport(why)
        local lines={}
        -- 12-08 §521 2b 登记是基础包那份（WORLD.touch）就用基础包的汇总（同一种写法）；玩法自己的容器快照留在下面
        local W=env.world
        local sum=(W and W.touch==TOUCH and W.touchSummary) and W.touchSummary(valid,false) or nil
        local movedTxt,secs,liveTxt,dead
        if sum then
            movedTxt,secs,liveTxt,dead=sum.moved,sum.secs,sum.live,sum.dead
        else
            local kinds,parts={},{}
            for k in pairs(TOUCH.n) do kinds[#kinds+1]=k end
            table.sort(kinds)
            for _,k in ipairs(kinds) do
                parts[#parts+1]=string.format("%s ×%d%s",k,TOUCH.n[k],TOUCH.last[k] and ("（最后 "..TOUCH.last[k].."）") or "")
            end
            movedTxt=#parts>0 and table.concat(parts,"，") or nil
            secs=os.time()-(TOUCH.t0 or os.time())
            local live
            live,dead={},0
            for a,kind in pairs(TOUCH.live) do
                if valid(a) then live[kind]=(live[kind] or 0)+1 else dead=dead+1 end
            end
            local lp={}
            for k,v in pairs(live) do lp[#lp+1]=k.." "..v end
            table.sort(lp)
            liveTxt=#lp>0 and table.concat(lp,"，") or nil
        end
        lines[#lines+1]=string.format("庞镇诊断（换世界前，%s；本世界 %d 秒）动过：%s",tostring(why),secs,movedTxt or "无")
        local find=env.FindFirstOf or G.FindFirstOf or FindFirstOf
        local snap={}
        local okM,mgr=pcall(find,"BellManager")
        if okM and valid(mgr) then
            for _,k in ipairs({"DisableTeleportBellIDs","ActivateBellIDs","RecentlyInteractedBellIDByMap","LastExitedBrokenBellIDByGroup"}) do
                snap[#snap+1]=k.." "..tostring(cnum(p(mgr,k)))
            end
        else snap[#snap+1]="BellManager 读不到" end
        local okS,ms=pcall(find,"MapSubsystem")
        snap[#snap+1]="TargetPointComponents "..tostring(okS and valid(ms) and cnum(p(ms,"TargetPointComponents")) or "读不到")
        local na,nm,nf=0,0,0
        for _ in pairs(tpBlock.added) do na=na+1 end
        for _ in pairs(mapMarks) do nm=nm+1 end
        for _ in pairs(fogLinks) do nf=nf+1 end
        local okP,np=pcall(B.parkedCount)
        snap[#snap+1]=string.format("没撤回：禁传钟 %d / 地图目标点 %d / 雾门组脚本 %d / 禁传区域 %s / 池里 Boss %s",na,nm,nf,tpZone and "在" or "无",okP and tostring(np) or "?")
        lines[#lines+1]=string.format("庞镇诊断（换世界前）还活着的模组生成物：%s（已没 %d）；此刻：%s",liveTxt or "无",dead,table.concat(snap,"，"))
        if sum and W.touchReset then W.touchReset() else
            TOUCH.n,TOUCH.last,TOUCH.t0={},{},os.time()
            TOUCH.live=setmetatable({},{__mode="k"})
        end
        return lines
    end
    -- 12-01 23:02 完整转储：崩在换关卡 GC 销毁一个怪物蓝图类，它 +0x5C 的 4 个字节被写成 0x400（21:53 那次同一签名）——像是有人拿着
    -- 旧世界对象的指针往已被别的对象占用的内存里写。查代码：对局中换过世界（倒下复活走游戏传送、开局传送、跨图）后，下面这些表还拿着旧世界
    -- 的对象，结束时照样去写（雾门组脚本的门数组逐个写回、钟 bDisableTeleport、钟交互碰撞、禁传区域、地图目标点）。valid() 只看对象表里那一格
    -- 还在不在，内存被新对象复用时照样返回 true。规避：换世界时只扔记录、一个都不碰；日志写扔了多少
    function E.ident(o)
        if o==nil then return nil end
        if G.ident then return G.ident(o) end      -- 12-08 §521 2a 基础包适配层有同一份（地址 + 全名）就用它；老基础包没有 = 下面照旧
        local addr,full
        pcall(function() addr=o:GetAddress() end)
        pcall(function() full=o:GetFullName() end)
        if not addr then return nil end
        return string.format("%x|%s",addr,tostring(full))
    end
    -- 记下时的身份和现在对不上（换成了别的对象 / 读不到）→ false, 现在的身份
    function E.sameIdent(o,id)
        if id==nil then return true end
        if G.stillSame then return G.stillSame(o,id) end      -- 12-08 §521 2a
        if not valid(o) then return false,"无效" end
        local now=E.ident(o)
        return now==id,now
    end
    function E.forgetWorld(why)
        BOX__.selectorCache,BOX__.selectorPhase={},0
        E.parkForgetAll()      -- 12-03 藏着的随旧世界没了，记录一起扔（别拿旧指针去停 AI / 挪位置）
        local nf,nb,nl,nm=0,0,0,0
        for _ in pairs(fogLinks) do nf=nf+1 end
        for _ in pairs(tpBlock.bells) do nb=nb+1 end
        for _ in pairs(bellLock) do nl=nl+1 end
        for id in pairs(mapMarks) do
            nm=nm+1
            -- 登记表在 MapSubsystem（活着的子系统）上，按 ID 删记录；目标点 actor 本身随旧世界没了，不碰
            pcall(function() local ms=(env.FindFirstOf or FindFirstOf)("MapSubsystem"); ms.TargetPointComponents:Remove(fn(id)) end)
        end
        local zone=tpZone and "有" or "无"
        fogLinks,fogIds,bellLock,mapMarks,tpZone={},{},{},{},nil
        tpBlock.bells={}
        local parts={}
        if nf>0 then parts[#parts+1]="雾门组脚本 "..nf end
        if nb>0 then parts[#parts+1]="禁传钟 "..nb end
        if nl>0 then parts[#parts+1]="钟交互锁 "..nl end
        if nm>0 then parts[#parts+1]="地图目标点 "..nm end
        if zone=="有" then parts[#parts+1]="禁传区域 1" end
        return #parts>0 and table.concat(parts,"，") or nil
    end
    -- 12-06 小怪尖峰：最后一只这种怪没了，蓝图类就被垃圾回收，下次刷这种怪又同步读一遍（12-05 读了 125 次、66 次是"缓存失效"，
    -- 驯犬客一天 24 次，每次 50–540 ms）。游戏没有 AddToRootSet，Lua 引用也挡不住回收 → 建一个放进 root set 的 ObjectLibrary
    -- （0xC0 = RF_MarkAsRootSet | RF_Transient），把读过的类塞进它的 Objects 数组，被引用着就不回收；对局结束清空数组放掉。
    -- 12-06 PBZ_AgentCtl 实测：人屠子蓝图没挂住 CollectGarbage 一次就没了，挂住两次 GC 都在，清空后 GC 就收走。只留类、不留实例（不跑 AI）
    E.KEEP_CLASSES=true
    local KEEP_NAME="PBZMP_RoyaleKeepClasses"
    local keepLib,keepSet,keepN,keepFail=nil,{},0,nil
    local function keepLibrary()
        if valid(keepLib) then return keepLib end
        local sfo=env.StaticFindObject or StaticFindObject
        local sco=env.StaticConstructObject or StaticConstructObject
        local fname=env.FName or FName
        if not (sfo and sco and fname) then keepFail="没有 StaticConstructObject"; return nil end
        local found=sfo("/Engine/Transient."..KEEP_NAME)      -- 重载模组时上次建的还在（root set）
        if valid(found) then keepLib=found; return keepLib end
        local ok,lib=pcall(function() return sco(sfo("/Script/Engine.ObjectLibrary"),sfo("/Engine/Transient"),fname(KEEP_NAME),0xC0) end)
        if ok and valid(lib) then keepLib=lib; return lib end
        keepFail=tostring(lib)
        return nil
    end
    -- 12-08 §520 1a：基础包适配层有共用的防回收（G.keepObj / G.releaseKept，pbz_game_keep.lua）就用它，标签 royale；
    -- 老基础包没有 = 照旧用下面自己建的库
    local function sharedKeep() return G and G.keepObj and G.releaseKept and G.keptCount end
    function E.keepClass(path,cls)
        if not E.KEEP_CLASSES or keepSet[path] or not valid(cls) then return end
        if sharedKeep() then
            if G.keepObj(cls,"royale",path) then keepSet[path]=true; keepN=keepN+1 end
            return
        end
        local lib=keepLibrary()
        if not lib then
            if env.log and keepFail then env.log("!! 庞镇生存（留住蓝图）：建不出 ObjectLibrary（"..keepFail.."），退回旧做法"); keepFail=nil end
            return
        end
        local ok,err=pcall(function() local a=lib.Objects; a[#a+1]=cls end)
        if ok then keepSet[path]=true; keepN=keepN+1
        elseif env.log then env.log("!! 庞镇生存（留住蓝图）：放不进去："..tostring(err)) end
    end
    -- 对局结束：清空数组，蓝图照常给垃圾回收。返回放掉几种
    function E.releaseClasses()
        local n=keepN
        if sharedKeep() then pcall(G.releaseKept,"royale") end
        if valid(keepLib) then pcall(function() keepLib.Objects:Empty() end) end
        keepSet,keepN={},0
        for k in pairs(mobClass) do mobClass[k]=nil end      -- 12-29 放掉的蓝图会被回收，旧引用 IsValid 可能照样是真：第二场拿它刷怪一直失败
        return n
    end
    function E.keptClasses() return keepN end
    function E.mobClassCached(path)
        return valid(mobClass[path])
    end
    function E.loadMobClass(path,timing)
        local cls=mobClass[path]
        if valid(cls) then
            if timing then timing.cache="命中" end
            return cls
        end
        if timing then timing.cache=cls and "失效" or "未命中" end
        -- 12-04 实机：类不在内存时，先 StaticFindObject 约多花 54–75 ms，直接走原加载路径。
        local started=timing and os.clock()
        local ok,loaded=pcall(env.loadObject or G.loadObject,path,timing)
        if timing then timing.syncMs=(os.clock()-started)*1000 end
        if not ok then error(loaded,0) end
        cls=loaded
        assert(valid(cls),"mob class unavailable: "..tostring(path))
        mobClass[path]=cls
        E.keepClass(path,cls)
        return cls
    end
    function E.spawnMob(path,pos,yaw)
        local loadMs,timing=0,{}
        local ok,a=pcall(function()
            local started=os.clock()
            local loaded,cls=pcall(E.loadMobClass,path,timing)
            loadMs=(os.clock()-started)*1000
            if not loaded then error(cls,0) end
            local world=(G.world and G.world()) or (env.UEHelpers and env.UEHelpers.GetWorld())
            assert(valid(world),"UEHelpers world unavailable")
            local actorAt=os.clock()
            local actor=world:SpawnActor(cls,{X=pos.x,Y=pos.y,Z=pos.z},{Pitch=0,Yaw=yaw or 0,Roll=0})
            timing.actorMs=(os.clock()-actorAt)*1000
            if not valid(actor) then mobClass[path]=nil end      -- 12-29 也可能是缓存的蓝图坏了：下次重新读
            assert(valid(actor),"native SpawnActor failed")
            claimAddr(actor)
            TOUCH.spawn("小怪",actor)
            local controllerAt=os.clock()
            pcall(function() actor:SpawnDefaultController() end)
            timing.controllerMs=(os.clock()-controllerAt)*1000
            return actor
        end)
        if not ok then return nil,tostring(a),loadMs,timing end
        local faction
        pcall(function() faction=G.factionName and G.factionName(a,G.factionComp and G.factionComp(a)) end)
        return a,faction,loadMs,timing
    end
    -- 12-01 六十六天：模组刷的怪 / Boss 全改同一个阵营（不互殴）。返回 改前的阵营 / nil, 原因
    function E.setFaction(a,tag)
        if not valid(a) then return nil,"mob gone" end
        local fc=G.factionComp and G.factionComp(a)
        if not fc then return nil,"no faction component" end
        local before=G.factionName(a,fc)
        if before==tag then return before end
        local ok,err=pcall(function() fc:SetFaction({TagName=fn(tag)}) end)
        if not ok then return nil,tostring(err) end
        if G.factionName(a,fc)~=tag then return nil,"not applied" end
        return before
    end
    -- 按对局时间加强（docs/ROYALE_KIT.md §4）：血上限 / 攻击的基础值和当前值都乘，血回满。返回 "Health_Max a→b，Attack c→d" / nil, 原因
    function E.scaleMob(a,hpMul,atkMul)
        if not valid(a) then return nil,"mob gone" end
        if (tonumber((G.attrOf(a,"Health_Max"))) or 0)<=0 then return nil,"not_ready" end      -- 属性集还没按蓝图初始化
        local parts={}
        for _,row in ipairs({{"Health_Max",hpMul},{"Attack",atkMul}}) do
            local k,m=row[1],row[2]
            local cur,base=G.attrOf(a,k)
            if not cur then return nil,"attribute unreadable: "..k end
            if m and m~=1 then
                if base then G.setAttrBase(a,k,base*m) end
                G.setAttrCur(a,k,cur*m)
                local now=G.attrOf(a,k)
                parts[#parts+1]=string.format("%s %.0f→%.0f",k,cur,now or -1)
            end
        end
        local hm=G.attrOf(a,"Health_Max")
        if hm then G.setAttrCur(a,"Health",hm) end
        return table.concat(parts,"，")
    end
    -- 12-01 四档难度一到三档：怪用原版怪物等级（docs/ROYALE_TIERS.md §6）。等级 = 属性集 BasicAttributeSet.Level；
    -- 原版的血上限 / 攻击 = DT_CharacterAttributes 里这只怪那行的 *_CurveScale × 曲线(Level)（属性集里留着 Health_Max_Lv1 / Attack_Lv1）。
    -- 写法：游戏自己的改属性函数（G.attrModSet = AttributeUtils.ModifyCharacterAttributeValue，走 GE_MA_Level_*_Override，资源里有这个 GE），
    -- 没成再直接写基础值 + 当前值。血 / 攻跟不跟着重算由游戏决定，调用方过一会读回来对（pbz_royale_mobsync.lua MS.checkLevel）。
    -- 返回 { lv0 = 原等级, lv = 读回, hm0 = 原血上限, at0 = 原攻击, how = 写法 } / nil, 原因（"not_ready" = 属性集还没初始化）
    -- lv1Of(属性, 1 级底数) → 用哪个底数（可不给；个别 Boss 压攻击，TIER.bossLv1）
    -- hard = { hp = 血量倍数 }（Boss）：走游戏自己的改属性函数、挨打不会掉回 1 级；写进去的数放在 hard.want 里给调用方核对
    function E.mobLevel(a,lv,lv1Of,hard)
        if not valid(a) then return nil,"mob gone" end
        lv=tonumber(lv)
        if not lv or lv<1 then return nil,"bad level "..tostring(lv) end
        if (tonumber((G.attrOf(a,"Health_Max"))) or 0)<=0 then return nil,"not_ready" end
        local lv0=G.attrOf(a,"Level")
        if lv0==nil then return nil,"Level unreadable" end
        local info={lv0=lv0,hm0=G.attrOf(a,"Health_Max"),at0=G.attrOf(a,"Attack")}
        local okM,r1,r2=false,nil,"没有 attrModSet"
        if G.attrModSet then okM,r1,r2=pcall(G.attrModSet,a,"Level",lv) end
        if okM and r1 then
            info.how="改属性函数 "..tostring(r2)
        else
            local _,base=G.attrOf(a,"Level")
            if base and G.setAttrBase then G.setAttrBase(a,"Level",lv) end
            if G.setAttrCur then G.setAttrCur(a,"Level",lv) end
            info.how="直接写（改属性函数没成："..tostring(okM and r2 or r1).."）"
        end
        info.lv=G.attrOf(a,"Level")
        if not (info.lv and math.abs(info.lv-lv)<0.01) then return nil,string.format("Level 写不进去（读回 %s，%s）",tostring(info.lv),info.how) end
        -- 12-01 实测写 Level 后游戏不重算血 / 攻（只在初始化 / 怪物组里算一次）→ 按原版算法自己算（docs/ROYALE_TIERS.md §6.1）
        local ok,r=pcall(E.levelStats,a,lv,lv1Of,hard)
        info.recalc=ok and r or ("!! 自己算失败："..tostring(r))
        return info
    end
    -- 原版怪物等级算法（LevelValue_ScaledCurve）：值(Lv) = base + CurveScale × 曲线(Lv)，曲线 Lv1 = 0；
    -- DT_CharacterAttributes 318 行只有 6 行 base ≠ CurveScale，所以按 X_Lv1 × (1 + 曲线(Lv)) 算。
    -- 曲线 = Config/Level/CV_AttributeCurve_Monster_Health / _Attack / _Shachi / _ShachiAttack 的 1–50 级（常量插值，每级一个键；六十六天到 50 级）。
    -- 游戏难度层统一按"困难"（用户 12-01 定：庞镇难度只按等级分）：困难下小怪 / 精英血、攻都是 ×1.0，不另外乘；
    -- 杀气 ×0.4 / 0.6 / 0.8 那层是不是已经在 Shachi_Max_Lv1 里不确定，这里不乘，只把 Lv1 值记进日志对照。
    E.LEVEL_CURVE={
        H={0,0.38,1.34,1.5806,2.032,2.6736,3.18,3.69,4.21,5.07,5.29,5.51,6.63,7.75,8.87,9.456,10.042,10.628,11.209,11.8,12.9,14.02,14.52,15.02,17.51,17.6,17.71,18.2,18.32,18.55,18.88,19.14,19.41,19.67,20.12,20.23,20.34,20.92,21.49,22.07,22.37,22.67,22.97,23.27,23.58,24.14,24.72,24.97,25.23,26.51},
        A={0,0,0.007,0.05,0.111,0.177,0.232,0.264,0.281,0.296,0.319,0.359,0.423,0.518,0.652,0.827,0.995,1.109,1.212,1.309,1.405,1.501,1.626,1.808,1.917,2,2,2,2.01,2.02,2.04,2.05,2.06,2.06,2.06,2.07,2.07,2.09,2.11,2.14,2.17,2.21,2.23,2.25,2.27,2.29,2.31,2.34,2.38,2.4},
        S={0,0.23,0.575,0.785,0.95,1.1,1.8585,2.142,2.214,2.415,2.5875,2.8405,3.105,3.4615,3.634,5.014,6.072,6.9345,7.9695,8.7515,9.7175,10.3385,10.6375,11.224,11.7875,11.7875,11.91,12.09,12.21,12.29,12.37,12.78,12.93,12.97,13.07,13.17,13.3,13.44,13.63,13.72,14.46,15.02,15.48,16.03,16.45,16.96,17.3,17.45,17.77,18.07},
        SA={0,0.001,0.019,0.053,0.073,0.092,0.125,0.144,0.167,0.221,0.287,0.346,0.387,0.446,0.512,0.563,0.587,0.61,0.663,0.73,0.789,0.827,0.865,0.873,0.876,0.88,0.88,0.884,0.892,0.897,0.901,0.908,0.913,0.918,0.93,0.945,0.959,0.968,0.981,0.996,1.008,1.013,1.019,1.031,1.046,1.059,1.068,1.077,1.078,1.079},
    }
    E.LEVEL_STATS={ {"Health_Max","H"},{"Attack","A"},{"Shachi_Max","S"},{"ShachiAttack","SA"} }
    function E.levelCurve(key,lv)
        local t=E.LEVEL_CURVE[key]
        local i=math.max(1,math.min(#t,math.floor((tonumber(lv) or 1)+1e-6)))
        return t[i]
    end
    -- 12-27 AI 控制的角色（队友替身）打怪，伤害是玩家的多少倍 = 这只怪现在的最大血量 ÷ 它 1 级的最大血量（等级、几人血量倍率都算在里面）。
    --   实测杀气每刀：倍率 3 / 5 × 等级 1 / 10 / 20 / 30 都对得上。§566 写死的 6 是当时测试场景的血量倍率，不是游戏的。读不到才按等级估
    E.AI_HIT=1.0
    function E.allyMul(lv,a)
        local m,b=tonumber((a and G.attrOf(a,"Health_Max"))),tonumber((a and G.attrOf(a,"Health_Max_Lv1")))
        if m and b and m>0 and b>0 then return m/b end
        return E.AI_HIT*(1+E.levelCurve("H",lv))
    end
    -- 12-27 客机打怪要和主人自己打一样。客机报来：砍中几刀、扣了多少血、多少杀气；主人把每一刀和他的替身在这边砍中的对上：
    -- 被挡住的那几刀不扣血；替身没砍到的（位置差一点，常有一半），杀气由主人补扣，不然他打的怪很难破防。
    -- 打在盾上：扣不扣血他那边已经算好了；盾要补——替身打盾只有玩家的一半（双开：19 对 37、25 对 50，和血量倍率无关）
    E.AI_SHIELD=0.5
    E.JUDGE_WAIT,E.JUDGE_KEEP=0.15,0.55      -- 替身比他本人晚一点出手，等一下再对
    E.HIT_EXT=20000      -- 附加条目 <编号 + 20000>,<杀气万分比 + 10001 × 盾万分比>,<几刀>，放在扣血条目前面；旧版不认这个编号，会跳过
    local function tenK(x) return math.max(0,math.min(10000,math.floor((x or 0)*10000+0.5))) end
    function E.extPack(sc,sh) return tenK(sc)+10001*tenK(sh) end
    function E.extRead(v) v=math.max(0,math.min(10001*10001-1,tonumber(v) or 0)); return (v%10001)/10000,(v//10001)/10000 end
    -- 返回 挡住的占几成（0–1）, 替身没砍到的占几成。used = 按怪存的表，每一刀只对一次
    function E.judgeHits(a,from,n,at,pidOf,used)
        n=math.max(1,n or 1)
        local ok,l=pcall(G.takenSince or function() end,a,math.max(at-E.JUDGE_KEEP,used[from] or -1e9))
        if not (ok and type(l)=="table") then return 0,0 end
        local k,b=0,0
        for _,r in ipairs(l) do
            if k>=n then break end
            if r.kind=="hit" and valid(r.owner) and pidOf(r.owner)==from then
                k,used[from]=k+1,r.t
                if tostring(r.cause):find("Damage.Cause.Deflect",1,true) then b=b+1 end
            end
        end
        return b/n,(n-k)/n
    end
    -- 主人替他补扣杀气（按上限的几成）
    function E.shachiCut(a,frac)
        local m,c=tonumber((G.attrOf(a,"Shachi_Max"))),tonumber((G.attrOf(a,"Shachi")))
        if not (m and c and m>0) or frac<=0 or c<=0 then return false end
        return E.hardAttr(a,"Shachi",math.max(math.min(1,c),c-m*frac))      -- 留 1：直接写成 0 游戏不触发破防（双开试过），留给替身下一刀打破
    end
    -- 盾同理：他打掉几成，减去替身已经打掉的。也留 1，碎盾留给下一刀，游戏自己判
    function E.shieldCut(a,frac,missed)
        local m,c=tonumber((G.attrOf(a,"Shield_Max"))),tonumber((G.attrOf(a,"Shield")))
        frac=(frac or 0)*(1-E.AI_SHIELD*(1-(missed or 0)))
        if not (m and c and m>0) or frac<=0 or c<=1 then return false end
        return E.hardAttr(a,"Shield",math.max(1,c-m*frac))
    end
    -- 正在被暗杀 / 处决：这几下一定算。主人那边看不到这个动作，只看得到前半秒刚被挡过的那一刀，照它判就白处决了
    function E.executing(a)
        local ok,hit=pcall(G.tagsMatching,a,{"CharacterState.HitReact.State.Executing"})
        return ok and type(hit)=="table" and #hit>0
    end
    -- 报伤害的那台：上次看过以后我砍中它几刀、扣了它几成杀气。w = 按怪存的表（lookAt / sc）。0 刀 = 冰火毒流血，或者正在处决
    function E.lookHits(a,w,pidOf,me)
        local m,c=tonumber((G.attrOf(a,"Shachi_Max"))) or 0,tonumber((G.attrOf(a,"Shachi")))
        local sm,s=tonumber((G.attrOf(a,"Shield_Max"))) or 0,tonumber((G.attrOf(a,"Shield")))
        local n,sc,sh=0,0,0
        if w.lookAt then
            local ok,l=pcall(G.takenSince or function() end,a,w.lookAt)
            for _,r in ipairs(ok and type(l)=="table" and l or {}) do
                if r.kind=="hit" and valid(r.owner) and pidOf(r.owner)==me then n=n+1 end
            end
            if n>0 and c and w.sc and c<w.sc and m>0 then sc=(w.sc-c)/m end
            if n>0 and s and w.sh and s<w.sh and sm>0 then sh=(w.sh-s)/sm end
            if n>0 and E.executing(a) then n=0 end
        end
        w.lookAt,w.sc,w.sh=os.clock(),c,s
        return n,sc,sh
    end
    -- 按等级写血上限 / 攻击 / 杀气上限 / 杀气攻击（基础值 + 当前值），血 / 杀气补满。返回日志用的说明
    -- [等级属性 开始] 12-23 用户"合成一份"：登楼、登楼场地测试、里武林挑战的 Boss 都用这一段（离线测试也直接取这一段跑）。
    -- 直接写内存的血上限，怪第一次挨打就被游戏按自己的底数重算回 1 级（清道夫 30350 → 10000）；走改属性函数才保得住
    function E.hardAttr(a,k,v)
        local ok,r=pcall(function() return G.attrModSet(a,k,v) end)
        if ok and r then return true end
        if G.setAttrBase and k~="Health" and k~="Shachi" then pcall(G.setAttrBase,a,k,v) end
        pcall(G.setAttrCur,a,k,v)
        return false
    end
    -- 血上限分几步挪、每步把血跟上：骑手的脚本（AIScript_Rider）在血量变化那一刻比"血 < 上限 × 0.5"，成立就落马、马跟着死。
    -- 往上一次最多抬到现在血的 1.9 倍；往下一次最多降到 0.55 倍（第 2 层马匪 1700 → 828 一步降也会落马）
    function E.raiseHealth(a,max,frac)
        local function at(k) return tonumber((G.attrOf(a,k))) or 0 end
        for _=1,12 do
            local mx=at("Health_Max")
            if mx*0.55<=max then break end
            E.hardAttr(a,"Health_Max",mx*0.55); E.hardAttr(a,"Health",mx*0.55)
            if at("Health_Max")>=mx-0.01 then break end
        end
        for _=1,12 do
            local hp=at("Health")
            if hp<=0 or hp*1.9>=max then break end
            E.hardAttr(a,"Health_Max",hp*1.9); E.hardAttr(a,"Health",hp*1.9)
            if at("Health")<=hp+0.01 then break end      -- 写不动：别空转
        end
        E.hardAttr(a,"Health_Max",max); E.hardAttr(a,"Health",max*(frac or 1))
    end
    -- 按等级把血上限 / 攻击 / 杀气上限 / 杀气攻击写上并保住。opt：hp = 血再乘多少，frac = 现在剩几成血，lv1Of(属性, 1 级底数) → 用哪个底数。
    -- 返回 { 属性 = 该有的数 }（E.levelHold 拿去核对）, 日志用的说明
    function E.levelKeep(a,lv,opt)
        opt=opt or {}
        local want,parts={},{}
        for _,row in ipairs(E.LEVEL_STATS) do
            local k,ck=row[1],row[2]
            local cur,base=G.attrOf(a,k)
            local lv1,src=tonumber((G.attrOf(a,k.."_Lv1"))),"Lv1"
            if not (lv1 and lv1>0) then lv1,src=tonumber(base) or tonumber(cur),"当前" end      -- 属性集没有 / 是 0：按现在的值当 1 级
            if lv1 and lv1>0 then
                if opt.lv1Of then lv1=opt.lv1Of(k,lv1) or lv1 end
                local m=1+E.levelCurve(ck,lv)
                if k=="Health_Max" then m=m*(opt.hp or 1) end
                want[k]=lv1*m
                if k=="Health_Max" then E.raiseHealth(a,want[k],opt.frac) else E.hardAttr(a,k,want[k]) end
                parts[#parts+1]=string.format("%s %.0f→%.0f（%s %.0f ×%.2f）",k,tonumber(cur) or -1,tonumber((G.attrOf(a,k))) or -1,src,lv1,m)
            else parts[#parts+1]=k.." 读不到" end
        end
        -- 杀气本身只写当前值（一挨打回到 1 级的底数，之后自己涨）：写成底数怪更难破防，用户当局就觉得变厚
        if want.Shachi_Max then pcall(G.setAttrCur,a,"Shachi",want.Shachi_Max) end
        return want,table.concat(parts,"，")
    end
    -- 被游戏改回去了就补写（转阶段之类）。攻击这几项只管掉回去的，高出来的是它自己的招式加成、不动。返回 补了的属性, 当时的数, 该有的数（没补 = nil）
    function E.levelHold(a,want,frac)
        local rk,rc,rv
        for k,v in pairs(want or {}) do
            local cur=tonumber((G.attrOf(a,k)))
            if cur and (k=="Health_Max" and math.abs(cur-v) or v-cur)>math.max(1,v*0.01) then
                if k=="Health_Max" then E.raiseHealth(a,v,math.max(0.001,frac or 1)) else E.hardAttr(a,k,v) end
                if not rk or k=="Health_Max" then rk,rc,rv=k,cur,v end
            end
        end
        return rk,rc,rv
    end
    -- 12-24 挑战难度：小怪 / 精英的血 = 平时实际的血 × mul。平时写上去的等级血量一挨打就掉回 1 级底数，所以按 1 级底数算。返回 { Health_Max = 该有的数 }
    function E.easeHealth(a,mul,hm0)
        local lv1=tonumber((G.attrOf(a,"Health_Max_Lv1")))
        if not (lv1 and lv1>0) then lv1=tonumber(hm0) end
        if not (lv1 and lv1>0) then return nil end
        E.raiseHealth(a,lv1*mul)
        return {Health_Max=lv1*mul}
    end
    -- [等级属性 结束]
    function E.levelStats(a,lv,lv1Of,hard)
        if hard then      -- 要保住的（挑战的 Boss）
            local txt
            hard.want,txt=E.levelKeep(a,lv,{hp=hard.hp,lv1Of=lv1Of})
            return txt
        end
        local parts={}
        for _,row in ipairs(E.LEVEL_STATS) do
            local k,ck=row[1],row[2]
            local cur,base=G.attrOf(a,k)
            local lv1=G.attrOf(a,k.."_Lv1")
            local src="Lv1"
            if not (lv1 and lv1>0) then lv1,src=base or cur,"当前" end      -- 属性集没有 / 是 0：按现在的值当 1 级
            if lv1 and lv1>0 then
                if lv1Of then lv1=lv1Of(k,lv1) or lv1 end
                local v=lv1*(1+E.levelCurve(ck,lv))
                if base~=nil and G.setAttrBase then G.setAttrBase(a,k,v) end
                G.setAttrCur(a,k,v)
                parts[#parts+1]=string.format("%s %.0f→%.0f（%s %.0f ×%.2f）",k,cur or -1,G.attrOf(a,k) or -1,src,lv1,1+E.levelCurve(ck,lv))
            else
                parts[#parts+1]=k.." 读不到"
            end
        end
        local hm=G.attrOf(a,"Health_Max")
        if hm and hm>0 then G.setAttrCur(a,"Health",hm) end
        local sm=G.attrOf(a,"Shachi_Max")
        if sm and sm>0 then G.setAttrCur(a,"Shachi",sm) end
        return table.concat(parts,"，")
    end
    function E.destroyMob(a)
        if not valid(a) then return true end
        local ok=pcall(function() if G.stopBullets then G.stopBullets(a,false) end; G.destroyActor(a) end)
        return ok
    end
    -- 12-01 卡顿：小怪走远不马上销毁，先藏起来（同 Boss 实例池 B.park：停 AI / 收招 / 关碰撞 / 不动 / 停 tick），
    -- 一会儿内走回来直接放出来，不用重新生成 + 设等级；锁血 GE 一直挂着，藏着也打不死。返回 true / false, 原因
    function E.mobPark(a)
        if not valid(a) then return false,"mob gone" end
        local ok,err=pcall(function()
            stop(a)
            if G.cancelAbilities then G.cancelAbilities(a,notResident) end
            if G.cutMontage then G.cutMontage(a) end
            if G.stopBullets then G.stopBullets(a,false) end
            a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false)
            local cm=p(a,"CharacterMovement")
            if valid(cm) then pcall(function() cm:StopMovementImmediately(); cm:SetMovementMode(0,0) end) end
            compTick(a,false)
            parkRegister(a,"小怪")
        end)
        if not ok then return false,tostring(err) end
        TOUCH.mark("小怪藏起来")
        return true
    end
    -- 放出来：摆回位置；主人那台重启 AI，替身照旧停 AI、走路模式（位置由模组摆）
    function E.mobWake(a,pos,yaw,replica)
        if not valid(a) then return false,"mob gone" end
        parkForget(a)
        local ok,err=pcall(function()
            compTick(a,true)
            a:K2_SetActorLocation({X=pos.x,Y=pos.y,Z=pos.z},false,{},true)
            a:K2_SetActorRotation({Pitch=0,Yaw=yaw or 0,Roll=0},true)
            a:SetActorEnableCollision(true); a:SetActorHiddenInGame(false)
            local cm=p(a,"CharacterMovement")
            if replica then
                E.aiOff(a)
                if valid(cm) then pcall(function() cm:SetMovementMode(1,0) end) end
            else
                if valid(cm) then pcall(function() cm:SetMovementMode(3,0) end) end      -- 下落：自己落到地上
                local brain=p(p(a,"Controller"),"BrainComponent")
                if not E.aiOn(a) and valid(brain) then pcall(function() brain:SetComponentTickEnabled(true); brain:RestartLogic() end) end
            end
        end)
        if not ok then return false,tostring(err) end
        return true
    end
    -- ---------------------------------------------------------------- 共享小怪（pbz_royale_mobsync.lua，docs/ROYALE_MOBSYNC.md）
    -- 11-29 用户："能做做成谁先激活这个怪谁跑 ai，然后同步给附近的人"：主人那台是真 AI，其他人那台是替身（停 AI、按主人的位置 / 动作摆）。
    -- 两边都挂锁血 GE（Health_Min），不会原生死亡：死不死由房主按共享血量判，死了统一 E.mobRetire。比 Boss 那套轻：不做技能全量镜像，
    -- 只在蒙太奇变了时读一次"正在放的技能"，替身那边激活同一个技能（伤害靠它）或只放蒙太奇。
    -- 12-01 用户"mod 刷出的怪从背后接近看不到 B 暗杀的交互键、也暗杀不了"：暗杀（Execution.Type.Stealth）的目标忽略表含
    -- CharacterState.CanNotBeExecuted，而 GE_LockHealth 正好挂这个标签（它本来是给 PvP 替身防处决用的）→ 小怪全都不能暗杀。
    -- 小怪改用游戏自带的 GE_LockHealthButCanExecuted（同样锁 Health_Min，名字表里没有 CanNotBeExecuted）；Boss 照旧 GE_LockHealth。
    -- 新 GE 加载不到 / 挂上后 Health_Min 没起来 → 退回 GE_LockHealth（不能暗杀，但不会被原生打死），日志写一次
    E.MOB_GUARD_PATH="/PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealthButCanExecuted.GE_LockHealthButCanExecuted_C"
    E.MOB_EXECUTABLE=true
    local mobGuardLogged=false
    local function mobGuardClass()
        if E.MOB_EXECUTABLE and G.LO and G.LO.geClass then
            local cls=G.LO.geClass(E.MOB_GUARD_PATH)
            if valid(cls) then return cls end
        end
        return nil
    end
    -- 生成后准备：锁血（可被暗杀的那种）；替身停 AI。返回 true / false, 原因
    function E.mobPrep(a,replica)
        if not valid(a) then return false,"mob gone" end
        local how
        local ok,err=pcall(function()
            if (G.attrOf(a,"Health_Min") or 0)<=0 then
                local ge=mobGuardClass()
                if ge then G.geApplyCls(a,ge,1.0); how="可暗杀锁血 GE_LockHealthButCanExecuted" end
                if (G.attrOf(a,"Health_Min") or 0)<=0 then
                    if ge then G.geRemoveCls(a,ge) end
                    local old=G.geLockHealthClass and G.geLockHealthClass()
                    if old then G.geApplyCls(a,old,1.0); how="GE_LockHealth（可暗杀的没成，不能暗杀）" end
                end
            end
            if replica then if not E.rideWait(a) then E.aiOff(a) end
            else
                -- 12-02 用户"有些怪刷在半空中，有仇恨才下来"：同 11-24 Boss（B.spawn）——刷怪点高度 / 生成 +30 / 换主人
                -- 按记的高度重生成都会让怪离地，AI 没进战斗前移动模式不是下落、一直悬着。主人那只生成后直接切下落，自己落地；
                -- 替身照旧按主人的位置摆
                local cm=p(a,"CharacterMovement")
                if valid(cm) then pcall(function() cm:SetMovementMode(3,0) end) end
            end
        end)
        if not ok then return false,tostring(err) end
        local hmin=G.attrOf(a,"Health_Min") or 0
        if how and not mobGuardLogged and env.log then
            mobGuardLogged=true
            local tags=G.tagsMatching and G.tagsMatching(a,{"CharacterState.CanNotBeExecuted","CharacterState.Forbid.StealthExecuteTarget","AI.State.Combat"})
            pcall(env.log,"庞镇生存（暗杀）：小怪锁血用 %s，Health_Min %.2f / Health_Max %.0f，挡暗杀的标签：%s",how,hmin,
                tonumber((G.attrOf(a,"Health_Max"))) or -1,tags and (#tags>0 and table.concat(tags,"、") or "无") or "读不到")
        end
        return hmin>0,hmin>0 and nil or "Health_Min guard missing"
    end
    -- 12-03 用户"怪生成后还是有悬空的，挂上巡逻也有在天上走几步才下来的"：mobPrep 切了下落，但 12-03 日志巡逻发不出的
    -- 全是"在地面 是"——悬着的怪是走路模式停在半空（多半是控制器接管 / AI 启动时又设回默认移动模式），离导航网格太远寻路失败，
    -- 走几步才被投回地面。这里从怪中心往下打射线（Visibility，忽略自己），脚底离地超过 GROUND_GAP 就直接摆到地面上、切走路。
    -- 返回 离地厘米（小于 GROUND_GAP = 本来就在地上，没动）, 摆之前的移动模式 / nil, 原因
    E.GROUND_GAP=40.0
    E.GROUND_DEPTH=3000.0      -- 往下最多找 30 米
    function E.mobGround(a)
        if not valid(a) then return nil,"mob gone" end
        if G.snapToFloor then return G.snapToFloor(a,E.GROUND_GAP,E.GROUND_DEPTH) end      -- 12-08 §523 基础包适配层同一份（老基础包没有 = 下面照旧）
        if not (G.traceHit and G.capsuleSize) then return nil,"no trace helper" end
        local okL,l=pcall(function() return a:K2_GetActorLocation() end)
        if not (okL and l) then return nil,"no location" end
        local x,y,z=l.X,l.Y,l.Z
        local half=G.capsuleSize(a) or 90.0
        local hit,err=G.traceHit(a,{X=x,Y=y,Z=z},{X=x,Y=y,Z=z-half-E.GROUND_DEPTH},{a})
        if not hit then return nil,err or "下面 30 米没碰到地" end
        local gap=z-half-hit.Z
        local mode
        local cm=p(a,"CharacterMovement")
        pcall(function() mode=tonumber(cm.MovementMode) end)
        if gap<=E.GROUND_GAP then return gap,mode end
        local ok,e=pcall(function()
            a:K2_SetActorLocation({X=x,Y=y,Z=hit.Z+half+5.0},false,{},true)
            if valid(cm) then cm:StopMovementImmediately(); cm:SetMovementMode(1,0) end
        end)
        if not ok then return nil,tostring(e) end
        return gap,mode
    end
    -- 12-02 用户"没有仇恨的小怪能挂小范围巡逻么"：原生巡逻（BehaviorTask_MoveToPatrolPoint 等）要关卡里预摆的巡逻点，
    -- 模组刷的怪没有。这里让主人那只的 AI 控制器走到 pos（寻路 + 投到导航网格上）。
    -- 返回 结果码（0 失败 / 1 已在终点 / 2 发出了）/ nil, 原因
    function E.mobPatrol(a,pos)
        if not valid(a) then return nil,"mob gone" end
        local ctrl=p(a,"Controller")
        if not valid(ctrl) then return nil,"no controller" end
        local dest={X=pos.x,Y=pos.y,Z=pos.z}
        if not E.patrolSimple then
            local ok,r=pcall(function() return ctrl:MoveToLocation(dest,50.0,true,true,true,false,nil,true) end)
            if ok then return tonumber(r) or -1 end
            -- 过滤类参数传 nil UE4SS 可能不认：退到 AIBlueprintHelperLibrary.SimpleMoveToLocation（之后都走它）
            E.patrolSimple=true
            if env.log then pcall(env.log,"庞镇生存（巡逻）：MoveToLocation 调不通（%s），改用 SimpleMoveToLocation",tostring(r)) end
        end
        local sfo=env.StaticFindObject or StaticFindObject
        local lib=sfo and sfo("/Script/AIModule.Default__AIBlueprintHelperLibrary")
        if not valid(lib) then return nil,"AIBlueprintHelperLibrary missing" end
        local ok,err=pcall(function() lib:SimpleMoveToLocation(ctrl,dest) end)
        if not ok then return nil,tostring(err) end
        return 2
    end
    -- 怪自己发现了人：身上有 AI.State.Combat，或原生选目标脚本已经有目标。返回 true / false / nil（读不到）
    -- 12-03 诊断（用户"怪打完帧率降了"）：这只怪现在 "combat"（身上有 AI.State.Combat）/ "target"（没这个标签但选目标脚本有目标）/
    -- "idle"（都没有）/ nil（读不到）。和 mobAware 不同：不是"发现过人"，是此刻的状态
    local function readMobState(a)
        if not valid(a) then return nil end
        local tagOk=false
        if G.tagsMatching then
            local at=os.clock()
            local okT,hit=pcall(G.tagsMatching,a,{"AI.State.Combat"})
            if env.profNote then env.profNote("·怪·读取战斗标签",(os.clock()-at)*1000) end
            if okT and hit then tagOk=true; if #hit>0 then return "combat" end end
        end
        local at=os.clock()
        -- 常规读取没有选目标脚本时，跳过只用于报错的第二遍遍历。
        local okS,c=pcall(targetSelectors,a,true)
        if env.profNote then env.profNote("·怪·查找选目标脚本",(os.clock()-at)*1000) end
        if okS and c then
            for _,s in ipairs(c) do if valid(p(s,"FoundActor")) then return "target" end end
            return "idle"
        end
        return nil,tagOk
    end
    function E.mobCombatState(a)
        local state,tagOk=readMobState(a)
        return state or (tagOk and "idle" or nil)
    end
    function E.mobAware(a)
        local state=readMobState(a)
        if state then return state~="idle" end
    end
    -- 主人：把目标脚本的 FoundActor 设成 target（附近的玩家 / 替身）；没有选目标脚本就交给原生 AI。返回 true / false, 原因
    function E.mobFocus(a,target)
        if not (valid(a) and valid(target)) then return false,"no actor" end
        local found,c=pcall(targetSelectors,a)
        if not found then return false,tostring(c) end
        local ok,err=pcall(function() for _,s in ipairs(c) do s.FoundActor=target end end)
        return ok,not ok and tostring(err) or nil
    end
    -- 12-03 用户"小怪同时最多 N 只有战斗 AI，超过就反激活离玩家最远的"（mobsync MS.COMBAT_CAP）：
    -- 休眠 = 停 AI（同替身的 stop）、收招、清掉选目标脚本的目标，再让控制器走回出生点（停了 AI 寻路照样能走）
    -- 12-03 第一次实测：休眠的怪 30 秒里被游戏重新跑起 AI 7–16 次（推测感知 / AI 脚本看到人就重启）→ 休眠时连控制器上的
    -- 感知组件、AI 脚本组件的 tick 也关掉（寻路组件不动，照样能走回家），醒来再开。E.SLEEP_QUIET = false 只停 AI
    E.SLEEP_QUIET=true
    local SLEEP_COMPS={"PerceptionComponent","AIPerceptionComponent","SGameAIComponent"}
    local function quietCtrl(a,on)
        local ctrl=p(a,"Controller")
        if not valid(ctrl) then return "" end
        local done={}
        for _,k in ipairs(SLEEP_COMPS) do
            local c=p(ctrl,k)
            if valid(c) and pcall(function() c:SetComponentTickEnabled(on) end) then done[#done+1]=k end
        end
        return table.concat(done,"/")
    end
    E.quietCtrl=quietCtrl
    function E.mobSleep(a,home)
        if not valid(a) then return false,"mob gone" end
        local ok,err=pcall(function()
            stop(a)
            if E.SLEEP_QUIET then quietCtrl(a,false) end
            if G.cancelAbilities then G.cancelAbilities(a,notResident) end
            local found,c=pcall(targetSelectors,a)
            if found and c then for _,s in ipairs(c) do pcall(function() s.FoundActor=nil end) end end
        end)
        if not ok then return false,tostring(err) end
        if home then pcall(E.mobPatrol,a,home) end
        return true
    end
    -- 休眠中 AI 又被游戏跑起来就再停一次；返回 true = 重新停了
    -- 返回 true, 诊断（哪些组件当时在 tick）= 重新停了
    function E.mobSleepHold(a)
        local ctrl=p(a,"Controller")
        local brain=p(ctrl,"BrainComponent")
        if valid(brain) then
            local okR,running=pcall(function() return brain:IsRunning() end)
            if okR and running then
                local ticking={}
                for _,k in ipairs(SLEEP_COMPS) do
                    local c=p(ctrl,k)
                    if valid(c) then
                        local okT,on=pcall(function() return c:IsComponentTickEnabled() end)
                        ticking[#ticking+1]=k..(okT and (on and " 开" or " 关") or " ?")
                    end
                end
                stop(a)
                if E.SLEEP_QUIET then quietCtrl(a,false) end
                return true,#ticking>0 and table.concat(ticking,"，") or "控制器上没找到感知 / AI 脚本组件"
            end
        end
        return false
    end
    function E.mobWakeAI(a)
        if not valid(a) then return false,"mob gone" end
        BOX__.selectorCache[G.pathOf(a) or ""]=nil
        if G.aiWake then      -- 12-08 §523 基础包适配层同一份（tick 打开 + RestartLogic；老基础包没有 = 下面照旧）
            if E.SLEEP_QUIET then quietCtrl(a,true) end
            return G.aiWake(a)
        end
        local brain=p(p(a,"Controller"),"BrainComponent")
        if E.SLEEP_QUIET then quietCtrl(a,true) end
        if not valid(brain) then return false,"no brain" end
        local ok=pcall(function() brain:SetComponentTickEnabled(true); brain:RestartLogic() end)
        return ok
    end
    -- 正在跑的非常驻技能，按技能格顺序：{ { 路径, ActiveCount }… }；读不到 nil
    -- 12-02：常驻的 GA_SpaceState / *Passive 一直在跑、又排在前面，常被当成"在放的招"发出去，一律跳过
    -- 这些一直挂在身上，不是招：字幕 / 开场白（*_Subtitle(s)_C、*_FirstTalk_C；带招的叫 *_WithSubtitle_C，照算）；
    -- 12-26 §563：枪兵一家（无面枪兵 / 队长 / 骑兵、紫衣刀卫）和荆野的 GA_HitMirror 是原生类（短名没有 _C），用户那局 167 次攻击有 163 次报成它
    local NOT_MOVE={ GA_HitMirror=true, BP_MonsterSubtitlesBase_C=true, ga_FengXueDaoKe_TestBuffADDITIVE_C=true }
    local function isMove(short)
        return notResident(short) and not NOT_MOVE[short] and not short:find("_Subtitles?_C$") and not short:find("_FirstTalk_C$")
    end
    -- 12-27 自动连招的外壳（父类 GA_AutoComboGroup，全游戏 226 种，多数名字里没有 AutoCombo）：自己没动作，开了就随机跑一棵行为树，
    -- 树里每一段都是单独的技能。报外壳 = 客机自己另外随机一套，动作、特效、判定都和主人不同 → 主人只报正在放的那一段
    local shellOf={}
    local function isShell(cls,path)
        local r=shellOf[path]
        if r~=nil then return r end
        r=false
        local ok=pcall(function()
            local c=cls:GetSuperStruct()
            for _=1,3 do
                if not valid(c) then break end
                if c:GetFName():ToString()=="GA_AutoComboGroup_C" then r=true; break end
                c=c:GetSuperStruct()
            end
        end)
        if ok then shellOf[path]=r end
        return r
    end
    E.isShell=isShell
    local function runningAbils(a,shells)      -- shells = 连外壳也列
        local items=p(p(G.ascOf(a),"ActivatableAbilities"),"Items")
        if not items then return nil end
        local list={}
        pcall(function() each(items,function(_,spec)
            local n=p(spec,"ActiveCount")
            if type(n)=="number" and n>0 then
                local ab=p(spec,"Ability")
                if valid(ab) then      -- 先查有效：空对象调 GetClass 会原生崩（pbz_game §v0.27.7）
                    local okC,cls=pcall(function() return ab:GetClass() end)
                    local path=okC and valid(cls) and G.pathOf(cls) or nil
                    local short=type(path)=="string" and path:match("([^%./]+)$") or nil
                    if short and #path<=180 and path:match("^/[%w_/%.%-]+$") and isMove(short) and (shells or not isShell(cls,path)) then list[#list+1]=path end
                end
            end
        end) end)
        return list
    end
    -- 主人换动作时，这一下是哪个技能放的。12-26 §562 双开：左殇二阶段的字幕技能（GA_ZuoShang_P2_Subtitle）从头挂到尾、又排在前面，
    -- 以前取"第一个在跑的" → 每招都报成它，替身以为还在同一招里，只补播动作、没有特效和判定。
    -- 现在：上次换动作时还没在跑的（新开的）优先，几个都新就取格子最靠后的；没有新开的 = 上次那个还在放，照旧报它；上次那个也停了 → 取最晚开的
    -- §563 名单以外的：闲着（没动作）满 IDLE_BG 秒还在跑的 = 一直挂着的，不算招（st.bg，idleCheck 记）
    E.IDLE_BG=3.0
    E.LATE_AB=0.2
    local function idleCheck(a,st,act,clk)
        if act~="" then st.idleAt,st.idleSeen=nil,nil; return end
        st.idleAt=st.idleAt or clk
        if st.idleSeen or clk-st.idleAt<E.IDLE_BG then return end
        st.idleSeen=true      -- 一段空闲只查一次
        local list=runningAbils(a)
        if not list then return end
        local old,bg0=st.abRun or {},st.bg or {}
        st.bg,st.abRun={},{}      -- 顺带把"在跑哪些"更新成现在的：上一招收得慢、之后又放同一招，照样认得出是新开的
        for _,path in ipairs(list) do
            if st.abN and not old[path] and not bg0[path] then st.newest=path end      -- 闲着的时候开的（先蓄着、还没出动作）
            st.bg[path]=true; st.abRun[path]=st.abN or 0
        end
    end
    -- 闲着还在跑的也可能是真招，两种认回来：动作名就是技能名（炸弹人自爆 GA_BombMan_Skill_02 从头挂到尾）；
    -- 它是最后新开的那招、之后没开过别的（勾魂先蓄着、过几秒才出动作）。挨打 / 转身不算
    local function bgMove(bg,st,raw)
        local m=raw:match("([^%./]+)$") or ""
        if m=="" or m:find("_Hit") or m:find("[Tt]urn") then return nil end
        for path in pairs(bg) do
            local n=path:match("([^%./]+)$"):gsub("^GA_",""):gsub("_C$","")
            if m==n or m:sub(1,#n+1)==n.."_" then return path end
        end
        return st.newest and bg[st.newest] and st.newest or nil
    end
    local function pickAbil(a,st,raw)
        local all=runningAbils(a)
        if not all then return nil end
        local list,bg={},{}
        for _,path in ipairs(all) do if st.bg and st.bg[path] then bg[path]=true else list[#list+1]=path end end
        st.bg=bg      -- 停掉的从名单里去掉，再开就算招
        local old,cur=st.abRun or {},{}
        st.abN=(st.abN or 0)+1
        local fresh,last
        for _,path in ipairs(list) do
            cur[path]=old[path] or st.abN
            if not old[path] then fresh=path end
            if not last or cur[path]>=cur[last] then last=path end
        end
        st.abRun=cur
        if fresh then
            if st.abN>1 then st.newest=fresh end      -- 头一次看：分不清哪个是一直挂着的
            return fresh
        end
        if st.abil and cur[st.abil] then return st.abil end
        return last or bgMove(bg,st,raw)
    end
    -- 替身：这个技能现在在跑吗
    local function abilOn(a,path)
        for _,x in ipairs(runningAbils(a,true) or {}) do if x==path then return true end end
        return false
    end
    -- 12-02 诊断：主人这只怪放临时动作（/Engine/Transient.AnimMontage_数字，别人那台按路径找不到、播不出）时，
    -- 记下它原本是哪段动画、正在跑哪些非常驻技能。同一种怪 + 同一段原始动画只记一次（后面只计数），最多 300 种
    local transient={seen={},n=0}
    E.transientDiag=transient
    local function activeNonResident(a)
        local items=p(p(G.ascOf(a),"ActivatableAbilities"),"Items")
        local list={}
        if not items then return "读不到" end
        pcall(function() each(items,function(_,spec)
            local n=p(spec,"ActiveCount")
            if type(n)=="number" and n>0 then
                local ab=p(spec,"Ability")
                if valid(ab) then
                    local okC,cls=pcall(function() return ab:GetClass() end)
                    local s=okC and valid(cls) and (G.pathOf(cls) or ""):match("([^%./]+)$") or nil
                    if s and notResident(s) then list[#list+1]=s end
                end
            end
        end) end)
        return #list>0 and table.concat(list,"、") or "无"
    end
    local function noteTransient(a,montage,act)
        if not (env.log and G.montageSources) then return end
        local okC,cls=pcall(function() return a:GetClass() end)
        local mob=okC and valid(cls) and (G.pathOf(cls) or "?"):match("([^%./]+)$") or "?"
        local src,why=G.montageSources(montage)
        local parts=src and (#src.parts>0 and table.concat(src.parts," + ") or "没有片段") or ("读不到：" .. tostring(why))
        local key=mob .. "|" .. parts
        local rec=transient.seen[key]
        if rec then rec.n=rec.n+1; return end
        if transient.n>=300 then return end
        transient.n=transient.n+1
        transient.seen[key]={n=1}
        pcall(env.log,"庞镇诊断（临时动作）第 %d 种：%s 放 %s ← %s（时长 %s 秒）；非常驻技能：%s",transient.n,mob,
            act:match("([^%.]+)$") or act,parts,src and src.len and string.format("%.2f",src.len) or "?",activeNonResident(a))
    end
    -- 12-02：临时动作（/Engine/Transient.AnimMontage_数字）别的机器按路径找不到 → 改发它包着的原始动画路径，
    -- 替身那台用 G.playSeqOn 现场包一个来播（12-02 日志 54 种全是战斗中原地转身 *_Battle_Turn_L/R_90/180）。
    -- 每个临时动作对象只读一次（缓存按临时路径，超过 256 条清空）；读不到原始动画就照旧发临时路径（别的机器播不出，和以前一样）
    local seqOf={n=0,map={}}
    local function transientSource(montage,raw)
        local hit=seqOf.map[raw]
        if hit~=nil then return hit or nil end
        local src=G.montageSources and G.montageSources(montage)
        local first=src and src.seqs and src.seqs[1]
        local path=first and first.path
        if not (type(path)=="string" and #path<=180 and path:match("^/[%w_/%.%-]+$") and not path:find("^/Engine/Transient")) then path=nil end
        if seqOf.n>=256 then seqOf.n,seqOf.map=0,{} end
        seqOf.n=seqOf.n+1
        seqOf.map[raw]=path or false
        return path
    end
    -- 12-26 §562.1 主机日志：Boss 边打边说话时，口型（EmoSlot / MetaHumanLipsync，只动脸）是最后开始的那个动作，以前当成换招发出去
    -- → 替身拿全身去播口型，正在放的招被打断。遇到口型：上次采到的身体动作还在播 = 照旧报它；
    -- 认不出来又正在放招（出招和开口同一下开始）= 把口型收掉（只是这几秒嘴不动），底下那招就读得到了；没在放招 = 没动作。
    -- 双开实测：技能系统的 LocalAnimMontageInfo.AnimMontage 一直是空的，没别的地方能问。返回 动作对象（可空）, 位置
    local function bodyMontage(a,an,st,lip)
        local m=st and st.mont
        if m and valid(m) then
            local ok,on=pcall(function() return an:Montage_IsPlaying(m) end)
            if ok and on==true then
                local okP,at=pcall(function() return an:Montage_GetPosition(m) end)
                return m,okP and type(at)=="number" and at or nil
            end
        end
        if #(runningAbils(a) or {})==0 then return nil end
        if not pcall(function() an:Montage_Stop(0.2,lip) end) then return nil end
        local _,under,_,at=G.activeMontage(a)
        return under,at
    end
    local LIPS="/MetaHumanLipsync/"
    -- 主人采样；没有接收者时只读位置和朝向，完整采样从上次动作序号继续。
    function E.mobSample(a,st,pidOf,poseOnly)
        if not valid(a) then return nil,"mob gone" end
        local ok,r=pcall(function()
            local loc=a:K2_GetActorLocation()
            if poseOnly then return {x=loc.X,y=loc.Y,z=loc.Z,yaw=G.yawOf(a) or 0} end
            local an,montage,_,at=G.activeMontage(a)
            local act=valid(montage) and G.pathOf(montage) or ""
            if type(act)~="string" or #act>180 or (act~="" and not act:match("^/[%w_/%.%-]+$")) then act="" end
            local raw=act      -- 换没换动作按原样的路径比：同一段转身连转两次，临时动作对象不同
            if act:find("^/Engine/Transient") then
                local okS,path=pcall(transientSource,montage,raw)
                if okS and path then act=path end
                if act:find(LIPS,1,true) then
                    montage,at=bodyMontage(a,an,st,montage)
                    act=valid(montage) and G.pathOf(montage) or ""
                    if type(act)~="string" or #act>180 or not act:match("^/[%w_/%.%-]+$") or act:find("^/Engine/Transient") then act,montage,at="",nil,nil end
                    raw=act
                end
            end
            st=st or {actSeq=0}
            idleCheck(a,st,act,os.clock())
            local seq,abil,late=st.actSeq or 0,st.abil,st.late
            if raw~=(st.raw or st.act) or (at and st.actPos and at<st.actPos-0.05) then
                seq=seq+1
                local got=pickAbil(a,st,raw)      -- 没动作也过一遍：在跑哪些要跟着更新
                abil=act~="" and got or nil
                late=act~="" and not abil and os.clock() or nil
                if raw:find("^/Engine/Transient") then pcall(noteTransient,a,montage,raw) end
            end
            -- 12-27 动作比技能登记早一拍被采到（勾魂约 1%）：LATE_AB 秒内新开了技能就补报一次，不然别人那边只有动作
            if late and late==st.late then
                if os.clock()-late>E.LATE_AB then late=nil
                else
                    for _,path in ipairs(runningAbils(a) or {}) do
                        if not (st.abRun and st.abRun[path]) and not (st.bg and st.bg[path]) then
                            abil,late,seq=path,nil,seq+1
                            st.abRun=st.abRun or {}; st.abRun[path]=st.abN or 1
                            break
                        end
                    end
                end
            end
            -- 12-25 位置包：速度（骑马的读马的）、在不在空中；目标 0.2 秒读一次就够
            local clk=os.clock()
            if clk-(st.bodyAt or -1e9)>=1.0 then st.bodyAt,st.body=clk,G.mountOf and G.mountOf(a) or nil end
            local body=valid(st.body) and st.body or a
            local vx,vy
            pcall(function() local v=body:GetVelocity(); vx,vy=v.X,v.Y end)
            if not vx then      -- 读不到就按两次的位置算
                local gap=clk-(st.clk or clk)
                if st.x and gap>0.01 then vx,vy=(loc.X-st.x)/gap,(loc.Y-st.y)/gap else vx,vy=0,0 end
            end
            local mm=tonumber((p(p(body,"CharacterMovement"),"MovementMode")))
            -- 骑马的位置取马的：骑手挂在马鞍骨骼上，跟着跑步动作上下起伏，拿它去摆别人那边的马 = 马一抖一抖
            local hl=body~=a and body:K2_GetActorLocation() or nil
            local hact,hseq,hat="",st.hseq or 0,nil      -- 马自己的动作（冲刺、扬蹄），和骑手的是两段
            if hl then
                local _,hm,_,hp=G.activeMontage(body)
                local hpath=valid(hm) and G.pathOf(hm) or ""
                if type(hpath)=="string" and #hpath<=180 and hpath:match("^/[%w_/%.%-]+$") and not hpath:find("^/Engine/Transient") then hact,hat=hpath,hp end
                if hact~=(st.hact or "") or (hat and st.hat and hat<st.hat-0.05) then hseq=hseq%2000000000+1 end
            end
            -- 在不在战斗：替身停了 AI 没有这个标签，暗杀当它没发现人、满血也能处决（12-25 用户）
            local combat,cbAt=st.combat,st.cbAt
            if G.tagsMatching and clk-(cbAt or -1e9)>=0.18 then
                cbAt=clk
                local okC,hit=pcall(G.tagsMatching,a,{"AI.State.Combat"})
                if okC and hit then combat=#hit>0 end
            end
            local target=st.target or 0
            local tgtAt=st.tgtAt
            if pidOf and clk-(tgtAt or -1e9)>=0.18 then
                target,tgtAt=0,clk
                local found,c=pcall(targetSelectors,a,true)
                if found and c and c[1] then
                    local f=p(c[1],"FoundActor")
                    if valid(f) then target=pidOf(f) or 0 end
                end
            end
            return {x=loc.X,y=loc.Y,z=loc.Z,yaw=G.yawOf(a) or 0,act=act,raw=raw,actPos=at,actSeq=seq,abil=abil,late=late,abRun=st.abRun,abN=st.abN,bg=st.bg,newest=st.newest,idleAt=st.idleAt,idleSeen=st.idleSeen,mont=raw~="" and not raw:find("^/Engine/Transient") and montage or nil,target=target,
                vx=vx,vy=vy,air=mm~=nil and mm>=3,hx=hl and hl.X,hy=hl and hl.Y,hz=hl and hl.Z,hact=hact,hseq=hseq,hat=hat,combat=combat,cbAt=cbAt,clk=clk,tgtAt=tgtAt,body=st.body,bodyAt=st.bodyAt}
        end)
        if ok then return r end
        return nil,tostring(r)
    end
    -- 12-02 用户"替身只是滑过去、没有走路动作，能修么"：以前替身每拍 K2_SetActorLocation 直接摆，速度一直是 0，
    -- 动画蓝图按速度播移动 → 只有待机动作。现在：没在放招（没有蒙太奇）、离主人位置 REP_NEAR..REP_SNAP 之间时，
    -- 让替身自己的 AI 控制器寻路走过去（E.mobPatrol，引擎每帧推，速度是真的 → 播走路 / 跑步）；
    -- 放招中（根运动）/ 离太远 / 高差大 / 走不了（连续 REP_WALK_FAIL 次发不出）照旧直接摆。E.REP_WALK = false 关
    E.REP_WALK=true
    E.REP_NEAR=40.0          -- 这么近不动（站着）
    E.REP_SNAP=300.0         -- 超过直接摆（12-02：600 → 300，最坏偏差 3 米）
    E.REP_STALL=0.5          -- 发了走路这么久还不动……
    E.REP_STALL_V=20.0       -- ……（水平速度低于这个，厘米 / 秒）
    E.REP_STALL_D=100.0      -- ……且离主人位置超过这个，就直接摆过去
    E.REP_DZ=250.0           -- 高差超过直接摆
    E.REP_REISSUE=0.4        -- 同一目标最多这么久重发一次
    E.REP_RETARGET=60.0      -- 目标挪了这么多就重发
    E.REP_WALK_FAIL=3
    -- 12-02 用户"能不能定期告诉它移动到 XX 坐标、让它自己播 ABP 的走路"：寻路组件在 AI 控制器上、和行为树分开。
    -- 以前每次摆位置都 stop()（停行为树 + 关 tick），可能把正在走的寻路打断 → 现在只在生成后停一次，
    -- 之后每 REP_BRAIN_CHECK 秒看一眼行为树，又跑起来了（游戏自己重启）才再停
    E.REP_BRAIN_CHECK=2.0
    local function stopReplica(a,h)
        local now=os.clock()
        if h.stoppedA~=a then h.stopT0=now
        else
            -- 12-25 改用 StopAI（E.aiOff）后不会自己醒；刚生成的头 3 秒看勤一点（停的时候 AI 可能还没启动）
            local gap=now-(h.stopT0 or 0)<3.0 and math.min(0.3,E.REP_BRAIN_CHECK) or E.REP_BRAIN_CHECK
            if now-(h.stopChk or 0)<gap then return end
        end
        h.stopChk=now
        if h.rideA~=a then h.rideA,h.rideT=a,now end      -- 骑兵：上了马（最多等 RIDE_SEC）再停
        if now-h.rideT<E.RIDE_SEC and E.rideWait(a) then return end
        if h.stoppedA==a then
            if E.brainOn(a)==false then return end      -- 读不到（nil）就保守再停一次
            E.aiStat.again=E.aiStat.again+1
        end
        E.aiOff(a)
        h.stoppedA=a
    end
    E.stopReplica=stopReplica
    -- 在空中（刚生成还在落 / 被打飞）：寻路必然失败，不算走路失败
    function E.mobFalling(a)
        local r
        pcall(function()
            local cm=p(a,"CharacterMovement")
            if valid(cm) then r=cm:IsFalling()==true end
        end)
        return r
    end
    E.REP_RETRY=1.0          -- 发不出走路：这段时间直接摆，过了再试
    local function repWalk(a,s,h)
        if not E.REP_WALK or h.walkOff then return false end
        local okM,mont=pcall(function() return a:GetCurrentMontage() end)
        if okM and valid(mont) then h.mvTo=nil; return false end      -- 放招：按原来的摆法（根运动 / 主人位置）
        local okL,l=pcall(function() return a:K2_GetActorLocation() end)
        if not (okL and l) then return false end
        local dx,dy,dz=s.x-l.X,s.y-l.Y,s.z-l.Z
        local dh=math.sqrt(dx*dx+dy*dy)
        if dh>E.REP_SNAP or math.abs(dz)>E.REP_DZ then h.mvTo=nil; return false end
        if dh<=E.REP_NEAR then h.mvTo=nil; return true,"near" end      -- 到了：下一段走路重新计时
        local now=os.clock()
        local m=h.mvTo
        -- 12-02 用户双开截图"两个怪位置不一样"：替身每拍被 stop() 停 AI，寻路多半没真走起来，卡在 6 米偏差里不动。
        -- 发出去 REP_STALL 秒后速度还是 ~0、离得还超过 REP_STALL_D → 这拍直接摆过去，算一次失败（连续 REP_WALK_FAIL 次就关走路）
        if m and dh>E.REP_STALL_D and now-(m.t0 or m.at)>=E.REP_STALL then
            local sp=0
            pcall(function() local v=a:GetVelocity(); sp=math.sqrt(v.X*v.X+v.Y*v.Y) end)
            if sp<E.REP_STALL_V then
                h.mvTo=nil
                h.walkFails=(h.walkFails or 0)+1
                if h.walkFails>=E.REP_WALK_FAIL then
                    h.walkOff=true
                    E.repWalkFailN=(E.repWalkFailN or 0)+1
                    if E.repWalkFailN<=5 and env.log then pcall(env.log,"!! 庞镇生存（怪物）：替身发了走路却不动（速度 %.0f、离 %.0f 厘米），这只改回直接摆位置",sp,dh) end
                end
                return false
            end
            h.walkFails=0      -- 真走起来了才清零
        end
        if m and now-m.at<E.REP_REISSUE and (m.x-s.x)^2+(m.y-s.y)^2<E.REP_RETARGET^2 then return true,"moving" end
        if h.walkRetryAt and now<h.walkRetryAt then return false end      -- 上次发不出：先直接摆，等一会再试
        local r,why=E.mobPatrol(a,s)
        if r==1 or r==2 then
            h.sendFails=0; h.walkRetryAt=nil      -- 发出去了：发不出的连续次数清零（走不动另算，见上面 walkFails）
            h.mvTo={x=s.x,y=s.y,at=now,t0=(m and m.t0) or now}      -- t0 = 这一段走路的起点，重发不重置：卡住算到底
            if not E.repWalkLogged and env.log then E.repWalkLogged=true; pcall(env.log,"庞镇生存（怪物）：替身改成自己走到主人位置（有走路动作），离 %.0f 厘米",dh) end
            return true,"issued"
        end
        -- 12-02：以前连续 3 次发不出就永久不走（日志 17:44 三只）。现在这一下直接摆、REP_RETRY 秒后再试；
        -- 在空中的不算失败（寻路要人在导航网格上），落地后连续 REP_WALK_FAIL 次才放弃
        h.walkRetryAt=now+E.REP_RETRY
        local air=E.mobFalling(a)
        E.repWalkFailN=(E.repWalkFailN or 0)+1
        if air then
            if E.repWalkFailN<=8 and env.log then pcall(env.log,"庞镇生存（怪物）：替身发不出走路（%s），在空中，不算失败，%.0f 秒后再试",tostring(r or why),E.REP_RETRY) end
            return false
        end
        h.sendFails=(h.sendFails or 0)+1
        if E.repWalkFailN<=8 and env.log then
            pcall(env.log,"!! 庞镇生存（怪物）：替身发不出走路（%s，在地面 %s，第 %d 次），先直接摆%s",tostring(r or why),air==false and "是" or "读不到",h.sendFails,
                h.sendFails>=E.REP_WALK_FAIL and "，这只改回一直直接摆" or string.format("、%.0f 秒后再试",E.REP_RETRY))
        end
        if h.sendFails>=E.REP_WALK_FAIL then h.walkOff=true end
        return false
    end
    E.repWalk=repWalk
    -- 12-23 用户双开"客机看怪都是在抖"：逐帧量过，放招时替身自己的根运动往前走、每 0.1 秒又被摆回主人位置，一秒往回跳 5–8 次（主人那台 0）。
    -- h.follow = true 的替身改成每帧跟：收到新位置就从现在这一点匀速走到新位置（走满约一个包的间隔），根运动位移关掉、动作照播；
    -- 速度写进移动组件，动画蓝图按它播走路。E.followTo = 收到一包，E.followStep = 每帧，E.followEnd = 不跟了。登楼全用；里武林只有近处的用（MS.FOLLOW_R）
    E.FOL_JUMP=600.0         -- 一下差这么远直接到位
    E.FOL_MIN, E.FOL_MAX = 0.15, 0.35
    local function yawDiff(b,c) return (b-c+180)%360-180 end
    function E.followTo(h,s)
        local t=os.clock()
        local f=h.fol
        local yaw=s.yaw or 0
        if not f then h.fol={x=s.x,y=s.y,z=s.z,yaw=yaw,at=t,done=true,fresh=true,b={x=s.x,y=s.y,z=s.z,yaw=yaw}}; return end
        local gap=t-f.at
        f.at=t
        local b=f.b
        if math.abs(b.x-s.x)+math.abs(b.y-s.y)+math.abs(b.z-s.z)<0.5 and math.abs(yawDiff(b.yaw,yaw))<0.5 then return end
        f.b={x=s.x,y=s.y,z=s.z,yaw=yaw}
        if (f.x-s.x)^2+(f.y-s.y)^2+(f.z-s.z)^2>E.FOL_JUMP^2 then
            f.x,f.y,f.z,f.yaw,f.done,f.fresh=s.x,s.y,s.z,yaw,true,true
            return
        end
        f.a={x=f.x,y=f.y,z=f.z,yaw=f.yaw}
        f.t0,f.dur,f.done=t,math.max(E.FOL_MIN,math.min(E.FOL_MAX,gap*1.1)),false
    end
    function E.followStep(a,h)
        local f=h.fol
        if not f or not valid(a) then return end
        local t=os.clock()
        if t-(f.chk or -1e9)>=0.5 then      -- 半秒看一次：根运动位移关着没有、骑没骑马
            f.chk=t
            local rm=tonumber(p(a,"AnimRootMotionTranslationScale"))
            if G.rootMotionScale and rm~=0 then f.rm=f.rm or rm or 1.0; G.rootMotionScale(a,0) end
            f.mount=G.mountOf and G.mountOf(a) or nil
            f.cm=p(f.mount or a,"CharacterMovement")
            if f.mount then pcall(stopReplica,f.mount,f) end
        end
        local vx,vy=0,0
        if not f.done then
            local A,B=f.a,f.b
            local k=(t-f.t0)/f.dur
            if k>=1 then k=1; f.done=true else vx,vy=(B.x-A.x)/f.dur,(B.y-A.y)/f.dur end
            f.x,f.y,f.z=A.x+(B.x-A.x)*k,A.y+(B.y-A.y)*k,A.z+(B.z-A.z)*k
            f.yaw=A.yaw+yawDiff(B.yaw,A.yaw)*k
        end
        local body=valid(f.mount) and f.mount or a
        local l=a:K2_GetActorLocation()
        local ox,oy,oz=0,0,0
        if body~=a then local m=body:K2_GetActorLocation(); ox,oy,oz=m.X-l.X,m.Y-l.Y,m.Z-l.Z end      -- 骑着马：搬马，人跟着
        local off=math.abs(l.X-f.x)+math.abs(l.Y-f.y)+math.abs(l.Z-f.z)
        if off>1.0 then body:K2_SetActorLocation({X=f.x+ox,Y=f.y+oy,Z=f.z+oz},false,{},f.fresh==true) end
        f.fresh=nil
        if f.sent==nil or math.abs(yawDiff(f.sent,f.yaw))>0.5 or (t-(f.sentAt or 0)>=0.2) then
            f.sent,f.sentAt=f.yaw,t
            body:K2_SetActorRotation({Pitch=0,Yaw=f.yaw,Roll=0},false)
        end
        local moving=vx*vx+vy*vy>900
        if (moving or f.moving) and valid(f.cm) then f.cm.Velocity={X=vx,Y=vy,Z=0.0} end      -- 停下来那一帧写一次 0
        if moving then
            local sp=math.sqrt(vx*vx+vy*vy)
            body:AddMovementInput({X=vx/sp,Y=vy/sp,Z=0.0},math.min(1.0,sp/600.0),true)
        end
        f.moving=moving
    end
    -- 不跟了（走远 / 藏起来 / 换成真怪 / 判死前）：根运动位移还回去——留着 0 的话，这只再当真怪时出招不会往前走
    function E.followEnd(a,h)
        local f=h.fol
        h.fol,h.follow=nil,nil
        if not f or not valid(a) then return end
        if f.rm and G.rootMotionScale then G.rootMotionScale(a,f.rm) end
        if f.moving and valid(f.cm) then f.cm.Velocity={X=0.0,Y=0.0,Z=0.0} end
    end
    local function playAct(a,path)
        if path=="" then pcall(G.cutMontage,a); return true end
        local asset=(env.loadObject or G.loadObject)(path)
        if not valid(asset) then return false end
        -- 12-02：主人那边是临时动作时发来的是原始动画（AnimSequence），PlayAnimMontage 不认，现场包一个
        local fullName=G.full and G.full(asset) or ""
        if type(fullName)=="string" and fullName:find("^AnimSequence ") and G.playSeqOn then
            local okP,why=G.playSeqOn(a,asset)
            if not okP and not E.seqWarned and env.log then
                E.seqWarned=true
                pcall(env.log,"!! 庞镇生存（怪物）：替身现拼临时动作失败（%s）：%s，之后不再记",tostring(path),tostring(why))
            end
        else G.playOn(a,asset) end
        return true
    end
    -- 12-26 §562 双开：左殇这类 Boss 的招是 AI 要用时才现加到身上的（主人那只 33 个技能、停了 AI 的替身只有 9 个），
    -- 替身没有 = 放不出，以前就只补播动作：没特效、没判定。没有就先给上再放一次；身上本来就有、还是放不出的记一行，每种技能只记一次
    local castNote={}
    local function noteCast(path,fmt)
        if castNote[path] or not env.log then return end
        castNote[path]=true
        path=path:match("^[^|]+")
        pcall(env.log,fmt,path:match("([^%./]+)$") or path)
    end
    -- 12-27 身上有、另给一份也放不出（毕远 / 长鸿 / 荆野）：替身本机还在上一招或挨打 / 破防里，游戏不让开新的（挨打不是技能，跟着动作走）。
    -- 主人已经出下一招了 → 停掉替身现在的动作、取消上一招，等几帧让位再放
    local BLOCK_TAGS={ "CharacterState.Stand.Break","CharacterState.AbilityState.Stance.Forbid","Driver.Driving",
        "CharacterState.AbilityState.Shield.Broken","CharacterState.Space.Ground" }
    local function isStance(path) return path:find("_Stance",1,true)~=nil or path:find("_GP_",1,true)~=nil end
    -- 每种技能放出来 / 没放出来各几次（E.castStat）；没放出来的前 3 次写明当时替身身上有什么
    E.castStat={}
    local function castCount(path,key)
        local c=E.castStat[path] or { ok=0,freed=0,late=0,fail=0 }
        E.castStat[path]=c; c[key]=c[key]+1
        return c
    end
    local function castFail(a,path,had)
        local c=castCount(path,"fail")
        if c.fail>3 or not env.log then return end
        local tags=G.tagsMatching and G.tagsMatching(a,BLOCK_TAGS) or {}
        pcall(env.log,"怪物替身：%s 没放出来（第 %d 次，放出来过 %d 次）：放之前在跑 %s；标签 %s",path:match("([^%./]+)$") or path,
            c.fail,c.ok+c.freed+c.late,had,#tags>0 and table.concat(tags,"、") or "无")
    end
    local function freeUp(a,h,prev)
        pcall(G.cutMontage,a)
        local short=prev and prev~=h.noSeg and prev:match("([^%./]+)$")
        if short and G.cancelAbilities and not short:find("Ride",1,true) then      -- 骑马是一直开着的，收了马就没了
            pcall(G.cancelAbilities,a,function(n) return n==short end)
        end
    end
    local function tryCast(asc,cls)
        local okT,r=pcall(function() return asc:TryActivateAbilityByClass(cls,true) end)
        return okT and r==true
    end
    -- 架势要"此刻有一刀正朝自己来"才放得出，传过来时那一刀多半已经过去：先播动作，半秒内有下一刀就放。
    -- 别的招先不播（动作一播自己又把位子占了），几帧里还放不出才补播
    E.PEND_STANCE,E.PEND_MOVE=0.5,0.12
    local function pendStep(a,h)
        local w=h.pend
        if not w then return end
        if h.castAbil~=w.path then h.pend=nil; return end
        if tryCast(G.ascOf(a),w.cls) then
            h.pend=nil; castCount(w.path,w.stance and "late" or "freed")
            noteCast(w.path.."|late",w.stance and "怪物替身：%s 等到下一刀放出来了" or "怪物替身：%s 停掉替身的上一招 / 挨打后放出来了")
            if w.act~="" and not w.stance then h.seg={act=w.act,at=os.clock(),ck=os.clock(),chk=true,m0=""} end
        elseif os.clock()>=w.till then
            h.pend=nil; castFail(a,w.path,w.had)
            if not w.stance then playAct(a,w.act) end
        end
    end
    local function giveAndCast(a,asc,cls,path,h,prev,act)
        local had=false
        pcall(function() each(p(p(asc,"ActivatableAbilities"),"Items"),function(_,spec)
            if had then return end
            local ab=p(spec,"Ability")
            if valid(ab) and G.pathOf(ab:GetClass())==path then had=true end
        end) end)
        local LO=G.LO
        if LO and LO.classReady and LO.classReady(cls)==false then return false end      -- 类没加载完就激活会崩
        if had then
            -- 12-27 身上有却放不出 = 替身自己的冷却还没好（奇术师分身 20 秒、巨人 5 秒…）。该不该放主人已经定了，不受本机冷却管：
            -- 另给一份只放一次的（放完游戏自己删掉）
            pcall(function() asc:K2_GiveAbilityAndActivateOnce(cls,1,-1) end)
            if abilOn(a,path) then
                castCount(path,"ok"); noteCast(path.."|once","怪物替身：%s 在冷却，另给一份放出来了")
                return true
            end
        else
            if not pcall(function() asc:K2_GiveAbility(cls,1,-1) end) then return false end
            if tryCast(asc,cls) then
                castCount(path,"ok"); noteCast(path.."|give","怪物替身：身上没有 %s，补上后放出来了")
                return true
            end
        end
        local was=activeNonResident(a)
        if not h.fol then castFail(a,path,was); return false end      -- 没人每帧管它：等不了，直接播动作
        local stance=isStance(path)
        if not stance then freeUp(a,h,prev) end
        h.pend={ path=path,cls=cls,act=act,had=was,stance=stance,till=os.clock()+(stance and E.PEND_STANCE or E.PEND_MOVE) }
        return false,not stance      -- 第二个 true = 先别播动作，等 pendStep
    end
    local function castNow(a,s,h)
        if s.abil and s.abil~="" and not isMove(s.abil:match("([^%./]+)$") or "") then s={act=s.act,abil=nil} end      -- 旧版主人还会报常驻的：只播动作
        local prev=h.castAbil
        h.pend=nil
        h.castAbil,h.castAct=(s.abil~="" and s.abil or nil),s.act
        local done,wait,m0=false,false,""
        if s.abil and s.abil~="" then
            local cls=(env.loadObject or G.loadObject)(s.abil)
            if valid(cls) then
                local asc=G.ascOf(a)
                local okM,m=pcall(function() return a:GetCurrentMontage() end)
                m0=okM and valid(m) and G.pathOf(m) or ""
                local okT,r=pcall(function() return asc:TryActivateAbilityByClass(cls,true) end)
                done=okT and r==true
                if done then castCount(s.abil,"ok") else done,wait=giveAndCast(a,asc,cls,s.abil,h,prev,s.act) end
            end
        end
        if done then
            -- §563 双开：GA_SnowKiller_Charge 这类在替身身上一放就自己收了，动作都没出 → 0.1 秒后看一眼，没出就补播动作
            if s.act~="" then h.seg={act=s.act,at=os.clock(),ck=os.clock(),chk=true,m0=m0} end
            return true
        end
        return wait or playAct(a,s.act)
    end
    -- 放主人正在放的招 / 动作（动作序号变了才放）。12-25 从 mobApply 拆出来：位置包一到，下一帧就放，不等 0.1 秒一拍
    function E.mobAct(a,s,h)
        if not s.actSeq or s.actSeq==h.appliedSeq then return false end
        if s.act==nil then return false end      -- 动作名还没收到（可靠通道晚一点）：下一包再看
        local first=h.appliedSeq==nil
        h.appliedSeq,h.actNow=s.actSeq,s.act
        if s.act:find("/MetaHumanLipsync/",1,true) then return false end      -- 旧版主人会把说话口型当动作发来：别拿全身去播
        if first and (s.age or 0)>E.F2.LATE then return false end      -- 刚看见它、招已经放了一半：不从头补
        -- 12-25 双开：雷铳鬼差一个技能分 起手 / 循环 / 收尾 三段，每换一段替身就把整个技能从头放一遍。同一个技能替身还在放 = 让它自己走到那一段
        -- 两段之间有 0.2 秒没动作（act 空）：也算还在这个技能里，先别切、别忘了在放哪个
        if h.castAbil and (s.act=="" or s.abil==h.castAbil) and abilOn(a,h.castAbil) then
            -- 骑兵的"骑马"是一直开着的技能，等不来下一段：等过一次没等到，以后直接放那个动作
            if h.noSeg==h.castAbil then h.seg=nil; return playAct(a,s.act) end
            h.seg={act=s.act,at=os.clock(),ck=os.clock()}
            return true
        end
        h.seg,h.pend=nil,nil
        return castNow(a,s,h)
    end
    E.SEG_WAIT,E.CUT_WAIT=0.5,0.3      -- 主人那边没动作了（被打断）：替身多演 0.3 秒还没停就切
    -- 每帧：等着的那一段走到了没。技能先断了 → 重放（主人停在头一段）或补播那一段；还在放但半秒没走到 → 补播
    function E.segStep(a,h)
        if h.pend then pendStep(a,h) end
        local g=h.seg
        if not g then return end
        local t=os.clock()
        if t-g.ck<0.1 then return end
        g.ck=t
        local okM,m=pcall(function() return a:GetCurrentMontage() end)
        local playing=okM and valid(m)
        if g.chk then
            h.seg=nil
            if abilOn(a,h.castAbil) or (playing and G.pathOf(m)~=g.m0) then return end
            return playAct(a,g.act)
        end
        if g.act=="" then
            if not playing then h.seg=nil elseif t-g.at>=E.CUT_WAIT then h.seg=nil; return playAct(a,"") end
            return
        end
        if playing and G.pathOf(m)==g.act then h.seg=nil; return end
        if not abilOn(a,h.castAbil) then
            h.seg=nil
            if g.act==h.castAct then return castNow(a,{act=g.act,abil=h.castAbil},h) end
            return playAct(a,g.act)
        end
        if t-g.at>=E.SEG_WAIT then h.seg,h.noSeg=nil,h.castAbil; return playAct(a,g.act) end
    end
    -- 替身：停 AI、摆位置朝向；动作序号变了就放同一个技能（有的话，伤害靠它）或蒙太奇。h = 本机记录（appliedSeq 等）
    function E.mobApply(a,s,h,target)
        if not valid(a) then return false,"mob gone" end
        return run(function()
            stopReplica(a,h)
            local walked,how
            if h.follow then walked,how=true,"moving" else walked,how=repWalk(a,s,h) end      -- follow：位置朝向归 E.followStep 每帧管
            if not walked then a:K2_SetActorLocation({X=s.x,Y=s.y,Z=s.z},false,{},true) end
            if how~="issued" and how~="moving" then a:K2_SetActorRotation({Pitch=0,Yaw=s.yaw or 0,Roll=0},true) end      -- 走着的时候朝向交给移动
            if valid(target) then pcall(E.mobFocus,a,target); if E.replicaTarget then pcall(E.replicaTarget,a,target,h) end end
            E.mobAct(a,s,h)
        end)
    end
    -- 12-01 用户："mod 刷出来的怪物无法被暗杀，而且没有死亡动画"：锁血 GE 让它停在 Health_Min，模组判死后当场拆掉 →
    -- 暗杀动作打到一半目标没了（被打断）、也没有倒地。现在判死后先撤锁血、用游戏的改属性函数把血改成 0，让游戏自己走死亡（动画 / 布娃娃），
    -- 尸体过 MS.CORPSE_SEC 秒再拆。返回 true / false, 原因（失败就照旧当场拆）
    function E.mobDie(a)
        if not valid(a) then return false,"mob gone" end
        if not G.attrModSet then return false,"no attrModSet" end
        local ok,err=pcall(function()
            local ge=G.geLockHealthClass and G.geLockHealthClass()
            if ge and G.geRemoveCls then G.geRemoveCls(a,ge) end
            local ge2=mobGuardClass()
            if ge2 and G.geRemoveCls then G.geRemoveCls(a,ge2) end
            -- 12-23：有些 Boss 自带专用的血量下限效果（转阶段用），以前这里直接报错 → 当场拆掉、没有倒地动作
            -- 竹林左殇有 80 / 60 / 40 / 4% 好几道，撤一道、血一动又挂下一道 → 撤完再试，最多 6 遍；第 2 遍起先把血直接写到 1，跳过中间几道
            local why,did="Health_Min guard still on",{}
            for i=1,6 do
                if (G.attrOf(a,"Health_Min") or 0)>0 then
                    for _,n in ipairs(G.geDropHealthLocks and G.geDropHealthLocks(a) or {}) do did[#did+1]=n end
                    local left=G.attrOf(a,"Health_Min") or 0
                    if left>0 and G.setAttrCur then G.setAttrCur(a,"Health_Min",0); did[#did+1]=string.format("剩 %.2f 直接压到 0",left) end
                end
                if i>1 and G.setAttrCur then
                    if G.setAttrBase then G.setAttrBase(a,"Health",1) end
                    G.setAttrCur(a,"Health",1)
                end
                if (G.attrOf(a,"Health_Min") or 0)<=0 then
                    local okH,errH=G.attrModSet(a,"Health",0)
                    if okH~=false then why=nil; break end
                    why="set Health 0 failed: "..tostring(errH)
                end
            end
            if #did>0 and env.log then pcall(env.log,"庞镇生存（怪物）：判死时身上还有血量下限，撤了 %s",table.concat(did,"、")) end
            assert(not why,why)
        end)
        if not ok then return false,tostring(err) end
        BOX__.selectorCache[G.pathOf(a) or ""]=nil
        return true
    end
    -- 12-03 用户"判断距离改成寻路距离"：从 from（玩家位置，UE 坐标 X/Y/Z）走到 to（{x,y,z}）的寻路长度（厘米）。
    -- 返回 长度 / false（有导航网格但走不到：partial）/ nil（查不了：没导航系统、那片网格没加载、点不在网格上）。
    -- NavigationSystemV1:FindPathToLocationSynchronously 12-03 游戏里实测能用（直线 29 米的弓手寻路 74 米），耗时在 os.clock 精度以下
    local navCDO
    -- 12-03 游戏里实测：秘密卸货处 50 米内 18 个刷怪点有 5 个寻路是 partial，终点离点 4–15 米、高差 0.1–1.4 米
    -- = 点在网格边上一点（箱子上 / 墙角），不是隔着墙。partial 但终点离点 PATH_GAP 内、高差 PATH_GAP_Z 内 → 算走得到（长度 + 差的那段）
    E.PATH_GAP, E.PATH_GAP_Z = 800.0, 300.0
    function E.pathLen(from,to)
        if G.pathLen then return G.pathLen(from,to,E.PATH_GAP,E.PATH_GAP_Z) end      -- 12-08 §523 基础包适配层同一份（老基础包没有 = 下面照旧）
        if not navCDO or not valid(navCDO) then
            pcall(function() navCDO=StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1") end)
            if not valid(navCDO) then navCDO=nil; return nil end
        end
        local world=(G.world and G.world()) or (env.UEHelpers and env.UEHelpers.GetWorld())
        if not valid(world) then return nil end
        local ok,path=pcall(function() return navCDO:FindPathToLocationSynchronously(world,from,{X=to.x or to.X,Y=to.y or to.Y,Z=to.z or to.Z},nil,nil) end)
        if not (ok and path and valid(path)) then return nil end
        local len,partial
        pcall(function() len=path:GetPathLength(); partial=path:IsPartial() end)
        len=tonumber(len)
        if not len or len<0 then return nil end
        if partial then
            local gap,dz
            pcall(function()
                local pp=path.PathPoints
                local last=pp[#pp]
                if last and last.get then last=last:get() end
                gap=math.sqrt((last.X-(to.x or to.X))^2+(last.Y-(to.y or to.Y))^2)
                dz=math.abs(last.Z-(to.z or to.Z))
            end)
            if gap and dz and gap<=E.PATH_GAP and dz<=E.PATH_GAP_Z then return len+gap end
            return false
        end
        return len
    end
    -- 死了：停、藏、关碰撞、取消技能 / 子弹，再拆掉
    function E.mobRetire(a)
        if not valid(a) then return true end
        pcall(stop,a)
        pcall(function() a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false) end)
        pcall(function() G.cancelAbilities(a,function() return true end) end)
        pcall(G.cutMontage,a)
        BOX__.selectorCache[G.pathOf(a) or ""]=nil
        return E.destroyMob(a)
    end
end
