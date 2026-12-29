-- pbz_game_tools.lua —— 12-08 §523（docs/SHARED_BASE_1208.md 包 4）：几样各玩法各写一份的引擎小工具，放适配层（G.* / G.LO.*）。
-- 接线同 pbz_game_keep.lua / pbz_game_share.lua / pbz_game_pool.lua：return function(P__) … end，pbz_game.lua 最后载入；
-- 函数挂在 LO 上，pbz_game_export 再转一手导出成 G.backoff / G.snapToFloor / G.pathLen …
--   退避重试（失败后等 2、4、8… 秒）：里武林小怪 / Boss 生成、基础包召唤物阵营、武器配置读不到 → LO.backoff / backoffWait / backoffReset
--   贴地（脚底离地太高就摆到地面、切走路）：里武林 E.mobGround → LO.snapToFloor
--   寻路长度：里武林 E.pathLen → LO.pathLen
--   停 AI / 叫醒 AI / 组件 tick / "常驻技能不取消"：里武林 stop / compTick / notResident、基础包召唤物木偶、斩马刀实测怪 → LO.aiStop / aiWake / compTick / notResident
--   游戏正在加载关卡 / 过场镜头：里武林 ROY.gameLoading / ROY.inScene → LO.gameLoading / inCutscene（菜单早就有 E.menuOpen）
--   读档后冻住新角色（停在原地不掉、挂无敌）/ 放开：里武林 ROY.freeze / unfreeze → LO.freezePawn / unfreezePawn
--   给模组刷的怪补上刷怪点：登楼 / 里武林 Boss → LO.spawnHome（12-24）
--   原生函数钩子只挂一次（挂到退出为止，运行中撤钩子会崩）：里武林铃铛 / 铃铛菜单 / 存档防护 → LO.hookOnce
-- 规矩：只搬家；各调用方的秒数 / 阈值 / 日志照旧自己传、自己写。玩法 mod 拿不到（老基础包）就退回自己原来那份。
return function(P__)
local LO, valid, rawProp, E, traceHit, UEHelpers = P__.LO, P__.valid, P__.rawProp, P__.E, P__.traceHit, P__.UEHelpers

-- ---------------------------------------------------------------- 刷怪点
-- 原版的怪是刷怪器刷的，黑板 SpawnerLocation 记着它的位置；模组直接 SpawnActor 的没有，读出来是无效值（3.4e38）。
-- 灭法之法（炎茹 / 雷婷 / 寒岁 / 蛊鹤）的飞行、分身、毒雾按它算：GA_Qishu_Passive_UpdateLocation 激活时读一次存进 Origin，
-- 空中落点 = Origin + 朝目标 ±60° × Radious(2500) + 高 1200；空中横移（AirMoving）再按黑板那个点转着圈飞，没有就沿直线飞走。
-- 12-24 用户"焰茹完全消失了"就是这样；登楼实测两处都要改，只改一处照样飞出去。
-- st = 调用方给这只怪留的表（换了实例要换表）；path = 蓝图路径；at = { X, Y, Z }；r = 飞行半径（nil = 不改，原版 25 米）
-- 半秒试一次，AI / 被动可能晚一点才起来，最多 20 次。返回 要记的日志 / nil, 是不是出错
-- 【适配】Controller.SGameAIComponent.BlackboardComponent 的 SpawnerLocation；GA_Qishu_Passive_UpdateLocation_C 的 Origin / Radious
LO.HOME = { SEC = 0.5, TRIES = 20, GA = "GA_Qishu_Passive_UpdateLocation_C" }
local function homeNear(v, w) return v ~= nil and math.abs((tonumber(v.X) or 1e18) - w.X) < 1 and math.abs((tonumber(v.Y) or 1e18) - w.Y) < 1 end
function LO.spawnHome(st, a, path, at, r, tn)
    if st.homed or tn - (st.homeAt or -1e9) < LO.HOME.SEC then return nil end
    st.homeAt, st.homeN = tn, (st.homeN or 0) + 1
    local want, qishu, note = { X = at.X, Y = at.Y, Z = at.Z }, tostring(path):find("QiShu", 1, true) ~= nil, nil
    if not st.homeBB then
        pcall(function()
            local bb, k = a.Controller.SGameAIComponent.BlackboardComponent, FName("SpawnerLocation")
            local was = tonumber(bb:GetValueAsVector(k).X)
            bb:SetValueAsVector(k, want)
            st.homeBB = homeNear(bb:GetValueAsVector(k), want)
            if st.homeBB and qishu then note = string.format("刷怪点补上了（原来 X = %.3g）", was or 0 / 0) end
        end)
    end
    if qishu and not st.homeGA then
        pcall(function()
            local ga = LO.activeInstance(a, LO.HOME.GA, true)
            local was = tonumber(ga.Origin.X)
            ga.Origin = want
            if r then ga.Radious = r end
            st.homeGA = homeNear(ga.Origin, want)
            if st.homeGA then note = (note and note .. "；" or "") .. string.format("飞行圆心补上了（原来 X = %.3g，半径 %.0f）", was or 0 / 0, tonumber(ga.Radious) or 0) end
        end)
    end
    st.homed = st.homeBB and (st.homeGA or not qishu)
    if not st.homed and st.homeN >= LO.HOME.TRIES then      -- 雷婷 / 蛊鹤没有那个被动，等满次数算完
        st.homed = true
        if qishu and not st.homeBB then return "刷怪点写不进黑板", true end
    end
    return note
end

-- ---------------------------------------------------------------- 大招落点标记
-- 12-27 玩家：三号·乐师偶「玉瓒」放大招跳到角落。她的大招用 GetActorOfClass 在关卡里找一个标记物（原场地正中摆着），当位移落点；
-- 模组的场地里没有 → 读出来是世界原点 (0,0,0)，朝原点飞、被场边挡在角落。扫全部怪的技能，同样写法的还有下面这几家。
-- 刷这种怪时在 at（登楼 = 场地正中，里武林 = 它的出生点）放一个同样的标记物，每个世界每种一个，再刷就挪过去。
-- 房主和客机都要放：客机那只放同一招时也按它位移。标记物只有组件（个别带调试文字），藏起来、关碰撞。
-- 左边 = 怪蓝图路径里认的字（不分大小写）
-- 【适配】BP_*_Snap_Center / *_SnapPoint / *_ToCenter / *_DomainCenter；UWorld:SpawnActor
local MOBS_DIR = "/PBZCombatAsset/ActorData/Mobs/"
LO.MARKS = {
    { "yuzan", "068_YuZan/BP_YuZan_CA_Snap_Center" },
    { "chilian_p2", "065_ChiLian_P2/BP_ChiLian_P2_Center" },
    { "duyan", "059_DuYan/BP_DuYan_CA_Snap_Center" },
    { "yanqiansui", "073_YanQianSui/BP_YanQianSui_SnapPoint" },
    { "danghui", "DangHui/Ability/Passive/BP_Monster_DangHui_ToCenter" },
    { "zuoshang", "054_ZuoShang/BP_ZuoShang_CA_02_SnapPoint" },
    { "zuoshang", "054_ZuoShang/BP_ZuoShang_CA_03_SnapPoint" },
    { "zuoshang", "054_ZuoShang/BP_ZuoShang_CA_03_DomainCenter" },
    { "wuxuan", "JiangJun/Ability/WuXuan/Passive/BP_Monster_WuXuan_CAToCenter" },
    { "bihai", "CanQu_BiHai/Ability/Passive/BP_Monster_CanQu_BiHai_ToCenter" },
    { "qishu", "Qishu/ShowUp/BP_Monster_QiShu_SnapPoint_01" },
}
-- 返回 要记的日志 / nil（这种怪用不着）
function LO.bossMarks(path, at)
    local low, note = tostring(path):lower(), nil
    for _, m in ipairs(LO.MARKS) do
        if low:find(m[1], 1, true) then
            LO.markA = LO.markA or {}
            local name = m[2]:match("([^/]+)$")
            local ok, err = pcall(function()
                local a, p = LO.markA[name], { X = at.X, Y = at.Y, Z = at.Z }
                if valid(a) then a:K2_SetActorLocation(p, false, {}, true); return end
                local full = MOBS_DIR .. m[2] .. "." .. name .. "_C"
                local cls = StaticFindObject(full)
                if not valid(cls) then LoadAsset(full); cls = StaticFindObject(full) end      -- 要带 _C 的完整路径，只给包名读不出类
                if not valid(cls) then error("类读不到", 0) end
                a = E.world():SpawnActor(cls, p, { Pitch = 0, Yaw = 0, Roll = 0 })
                if not valid(a) then error("生成失败", 0) end
                pcall(function() a:SetActorHiddenInGame(true); a:SetActorEnableCollision(false) end)
                LO.markA[name] = a
            end)
            note = (note and note .. "；" or "大招落点标记 ") .. name .. (ok and " 放好了" or " !! " .. tostring(err))
        end
    end
    return note
end

-- ---------------------------------------------------------------- 退避重试
-- rec = 调用方自己的记录表；opt.n / opt.at = 记在 rec 的哪两个字段（默认 n / at，里武林小怪用 failN / retryAt）。
-- 这次失败后等 first × mul^(第几次 − 1) 秒，最多 cap 秒：里武林 first = 2 / cap 30（2、4、8…30）；召唤物阵营 first = 1（1、2、4…）；
-- 武器配置 first = 10，影武配置 mul 2 / cap 60（10、20、40、60），主武器 mul 1（一直 10）。tn = nil 只记次数、不定时间（同里武林原来）。
-- 返回 第几次, 这次等几秒
-- 【适配】纯计算，不碰引擎（放适配层是因为适配层自己 LO.config 也用，适配层不能依赖基础包）
function LO.backoff(rec, tn, opt)
    opt = opt or {}
    local nk, ak = opt.n or "n", opt.at or "at"
    local n = (rec[nk] or 0) + 1
    rec[nk] = n
    local wait = (opt.first or 1) * (opt.mul or 2) ^ (n - 1)
    if opt.cap and wait > opt.cap then wait = opt.cap end
    if tn then rec[ak] = tn + wait end
    return n, wait
end
-- 武器配置读不到（LO.config，pbz_game_obj.lua）：主武器一直 10 秒后再试；影武配置 10、20、40、60 秒（记在 LO.cfgMiss[路径] 的 n / at）
LO.CFG_BACKOFF_WC = { first = 10, mul = 1 }
LO.CFG_BACKOFF_WCS = { first = 10, mul = 2, cap = 60 }
-- 还在等（rec[at] 还没到）；tn = nil 不算在等（同里武林 "d.retryAt and tn and tn < d.retryAt"）
-- 【适配】纯计算
function LO.backoffWait(rec, tn, opt)
    local at = rec and rec[(opt and opt.at) or "at"]
    return at ~= nil and tn ~= nil and tn < at
end
-- 成功了：清掉次数和时间
-- 【适配】纯计算
function LO.backoffReset(rec, opt)
    if not rec then return end
    rec[(opt and opt.n) or "n"], rec[(opt and opt.at) or "at"] = nil, nil
end

-- ---------------------------------------------------------------- 贴地
-- 12-23 骑在谁身上（骑兵 / 骑马的 Boss 挂在马身上）；没骑 / 读不到 = nil。【适配】AActor:GetAttachParentActor
function LO.mountOf(a)
    if not valid(a) then return nil end
    local ok, m = pcall(function() return a:GetAttachParentActor() end)
    return ok and valid(m) and m or nil
end
-- 12-03 里武林"怪生成后悬空 / 挂上巡逻在天上走几步才下来"（原 E.mobGround）：从角色中心往下打射线（Visibility，忽略自己），
-- 脚底离地超过 gap 就摆到地面上 5 厘米、停住、切走路。depth = 往下最多找多远（厘米）。
-- 返回 离地厘米（≤ gap = 本来就在地上，没动）, 摆之前的移动模式 / nil, 原因
-- 【适配】traceHit（KismetSystemLibrary 射线）/ E.capsuleSize（胶囊半高）/ K2_SetActorLocation / CharacterMovement:SetMovementMode(1)
function LO.snapToFloor(a, gap, depth)
    if LO.mountOf(a) then return 0 end      -- 骑着马脚本来就不着地：别把人从马背上按到地上
    if not valid(a) then return nil, "mob gone" end
    local cap = E and E.capsuleSize
    if not (traceHit and cap) then return nil, "no trace helper" end
    gap, depth = gap or 40.0, depth or 3000.0
    local okL, l = pcall(function() return a:K2_GetActorLocation() end)
    if not (okL and l) then return nil, "no location" end
    local x, y, z = l.X, l.Y, l.Z
    local half = cap(a) or 90.0
    local hit, err = traceHit(a, { X = x, Y = y, Z = z }, { X = x, Y = y, Z = z - half - depth }, { a })
    if not hit then return nil, err or string.format("下面 %.0f 米没碰到地", depth / 100) end
    local d = z - half - hit.Z
    local mode
    local cm = rawProp(a, "CharacterMovement")
    pcall(function() mode = tonumber(cm.MovementMode) end)
    if d <= gap then return d, mode end
    local ok, e = pcall(function()
        a:K2_SetActorLocation({ X = x, Y = y, Z = hit.Z + half + 5.0 }, false, {}, true)
        if valid(cm) then cm:StopMovementImmediately(); cm:SetMovementMode(1, 0) end
    end)
    if not ok then return nil, tostring(e) end
    return d, mode
end

-- ---------------------------------------------------------------- 寻路长度
-- 12-03 里武林"判断距离改成寻路距离"（原 E.pathLen）：from（UE 坐标 X/Y/Z）走到 to（{x,y,z} 或 {X,Y,Z}）的寻路长度（厘米）。
-- 返回 长度 / false（有导航网格但走不到：partial，且终点离点超过 gap 或高差超过 gapZ）/ nil（查不了）。
-- partial 但终点离点 gap 内、高差 gapZ 内 → 算走得到（长度 + 差的那段；12-03 实测是点在网格边上一点，不是隔着墙）
local navCDO
-- 【适配】NavigationSystemV1 默认对象:FindPathToLocationSynchronously / NavigationPath:GetPathLength / IsPartial / PathPoints
function LO.pathLen(from, to, gap, gapZ)
    if not navCDO or not valid(navCDO) then
        pcall(function() navCDO = StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1") end)
        if not valid(navCDO) then navCDO = nil; return nil end
    end
    local world = (E.world and E.world()) or (UEHelpers and UEHelpers.GetWorld())      -- 12-21 见 E.world
    if not valid(world) then return nil end
    local tx, ty, tz = to.x or to.X, to.y or to.Y, to.z or to.Z
    local ok, path = pcall(function() return navCDO:FindPathToLocationSynchronously(world, from, { X = tx, Y = ty, Z = tz }, nil, nil) end)
    if not (ok and path and valid(path)) then return nil end
    local len, partial
    pcall(function() len = path:GetPathLength(); partial = path:IsPartial() end)
    len = tonumber(len)
    if not len or len < 0 then return nil end
    if partial then
        local g, dz
        pcall(function()
            local pp = path.PathPoints
            local last = pp[#pp]
            if last and last.get then last = last:get() end
            g = math.sqrt((last.X - tx) ^ 2 + (last.Y - ty) ^ 2)
            dz = math.abs(last.Z - tz)
        end)
        if g and dz and g <= (gap or 800.0) and dz <= (gapZ or 300.0) then return len + g end
        return false
    end
    return len
end

-- ---------------------------------------------------------------- 停 AI / 叫醒 / 组件 tick / 常驻技能
-- 停掉角色控制器的行为树（StopLogic(why)）；keepTick = true 只停逻辑（召唤物木偶 / 斩马刀实测怪原来就这样），否则连 tick 也关（里武林替身 / 藏起来的怪）。
-- 没有控制器 / 行为树 = 返回 false（什么都不做，同里武林 stop）；出错不接住，照样抛给调用方（原来的写法都在调用方的 pcall 里）
-- 【适配】Controller.BrainComponent:StopLogic / SetComponentTickEnabled
function LO.aiStop(a, why, keepTick)
    local brain = rawProp(rawProp(a, "Controller"), "BrainComponent")
    if not valid(brain) then return false end
    brain:StopLogic(why or "PBZ_MP")
    if not keepTick then brain:SetComponentTickEnabled(false) end
    return true
end
-- 叫醒：行为树 tick 打开（noTick = true 不动 tick）+ RestartLogic。返回 true / false, 原因（没有行为树 = "no brain"）
-- 【适配】Controller.BrainComponent:SetComponentTickEnabled / RestartLogic
function LO.aiWake(a, noTick)
    local brain = rawProp(rawProp(a, "Controller"), "BrainComponent")
    if not valid(brain) then return false, "no brain" end
    local ok = pcall(function()
        if not noTick then brain:SetComponentTickEnabled(true) end
        brain:RestartLogic()
    end)
    return ok
end
-- 角色和它的几个组件 tick 开关（默认 Mesh / CharacterMovement，同里武林藏起来的怪 / Boss 池）
-- 【适配】组件 SetComponentTickEnabled / Actor SetActorTickEnabled
function LO.compTick(a, on, comps)
    for _, k in ipairs(comps or { "Mesh", "CharacterMovement" }) do
        local c = rawProp(a, k)
        if valid(c) then pcall(function() c:SetComponentTickEnabled(on) end) end
    end
    pcall(function() a:SetActorTickEnabled(on) end)
end
-- 12-02 里武林"刷出来的玉妖不打人"：藏起来时取消"全部"技能会把游戏的常驻技能（GA_SpaceState / *LocomotionDriver* / *Passive*）
-- 也取消掉、之后不会回来 → 攻击 / 闪避 / 架势全激活失败。给 cancelAbilities 当过滤：true = 可以取消（不是常驻的）
-- 【适配】技能类短名的判断（游戏的常驻技能命名）
function LO.notResident(short)
    short = tostring(short or "")
    return not (short == "GA_SpaceState" or short:find("LocomotionDriver", 1, true) or short:find("Passive", 1, true))
end

-- ---------------------------------------------------------------- 加载中 / 过场
-- 游戏自己的"正在加载关卡"标记（PBZGameInstance.IsLoadingLevel，usmap 查到的 Bool）；读不到返回 nil
local loadGI
-- 【适配】FindAllOf("PBZGameInstance")（跳过 Default__）/ IsLoadingLevel
function LO.gameLoading()
    local gi = loadGI
    if not (gi and valid(gi)) then
        gi = nil
        local okA, list = pcall(FindAllOf, "PBZGameInstance")
        for _, o in pairs(okA and list or {}) do
            local nm
            pcall(function() nm = o:GetFullName() end)
            if valid(o) and not (type(nm) == "string" and nm:find("Default__", 1, true)) then gi = o; break end
        end
        loadGI = gi
    end
    if not gi then return nil end
    local ok, v = pcall(function() return gi.IsLoadingLevel end)
    if ok and type(v) == "boolean" then return v end
    return nil
end
-- 玩家在不在过场 / 剧情镜头里（PlayerController.bCinematicMode）
-- 【适配】FindFirstOf("PlayerController").bCinematicMode
function LO.inCutscene()
    local v = false
    pcall(function()
        local pc = FindFirstOf("PlayerController")
        v = pc ~= nil and pc.bCinematicMode == true
    end)
    return v
end

-- ---------------------------------------------------------------- 冻住 / 放开刚出来的角色
-- 11-30 里武林读档切进新存档：新角色出来时人在半空 / 没加载的地方，先冻住（速度 0、停移动）+ 挂无敌，摆好再放开。
-- 返回 停住没有, 无敌挂上没有（ge = 无敌效果路径，默认 LO.INV_GE；why = applyGE 的日志说法）
-- 【适配】CharacterMovement.Velocity / DisableMovement、LO.applyGE
function LO.freezePawn(p1, why, ge)
    local cm
    pcall(function() cm = p1.CharacterMovement end)
    local okM = cm and valid(cm) and pcall(function()
        cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
        cm:DisableMovement()
    end) or false
    local inv = false
    if LO.applyGE then inv = LO.applyGE(p1, ge or LO.INV_GE, why) == true end
    return okM, inv
end
-- 放开：切回走路；inv = 冻的时候挂上了无敌 → 撤掉
-- 【适配】CharacterMovement:SetMovementMode(1)、LO.removeGE
function LO.unfreezePawn(p1, inv, why, ge)
    local cm
    pcall(function() cm = p1.CharacterMovement end)
    if cm and valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end      -- MOVE_Walking
    if inv and LO.removeGE then LO.removeGE(p1, ge or LO.INV_GE, why) end
end

-- ---------------------------------------------------------------- 原生钩子只挂一次
-- 挂到退出为止（运行中撤钩子会崩，§ UE4SS 坑），回调里自己判开关。tag = 调用方自己的名字：同一个函数不同模块各挂各的（不互相挡）。
-- opt.needObj = true：先 StaticFindObject 确认这个函数已经加载（类还没加载时挂不上，下次再试）。post = nil 只传一个回调（同原来）。
-- 返回 挂着没有, 这次真去挂了没有（调用方据此写日志）, 原因
-- 一只怪的动画总是更新、不跳帧（12-29 自走棋：镜头又高又远，怪隔帧才更新动画，走路、出招一顿一顿）；要配合 LO.animBudget(false)。只给用完就销毁的怪用（不还原）。返回一句日志：改了几个组件、原来的值
-- 【适配】VisibilityBasedAnimTickOption（0 = 总是更新）、bEnableUpdateRateOptimizations、SetComponentTickInterval
-- 动画预算（怪多、离镜头远时隔帧更新动画）整个开关，按世界算。单只退出（SetAutoRegister…）对已经刷出来的没用。返回 成功, 错误
-- 【适配】/Script/AnimationBudgetAllocator.AnimationBudgetBlueprintLibrary:EnableAnimationBudget(世界, 开)
function LO.animBudget(on)
    return pcall(function()
        local lib = StaticFindObject("/Script/AnimationBudgetAllocator.Default__AnimationBudgetBlueprintLibrary")
        assert(lib and valid(lib), "没有动画预算库")
        lib:EnableAnimationBudget(P__.getP1(), on == true)
    end)
end
local meshCls
function LO.animFull(a)
    if not valid(a) then return nil end
    if not (meshCls and valid(meshCls)) then pcall(function() meshCls = StaticFindObject("/Script/Engine.SkeletalMeshComponent") end) end
    local list = {}
    pcall(function() list[1] = a.CharacterMovement end)
    pcall(function() P__.eachArr(a:K2_GetComponentsByClass(meshCls), function(_, c) pcall(function() c = c:get() or c end); list[#list + 1] = c end) end)
    if not (list[2] and valid(list[2])) then list[2] = rawProp(a, "Mesh") end
    if #list < 2 then list[#list + 1] = rawProp(a, "Mesh") end
    local n, was = 0, nil
    for i, c in ipairs(list) do
        if c and valid(c) then
            n = n + 1
            local ti, vis, uro
            pcall(function() ti = c:GetComponentTickInterval(); if ti ~= 0 then c:SetComponentTickInterval(0.0) end end)
            if i > 1 then
                pcall(function() vis = c.VisibilityBasedAnimTickOption; c.VisibilityBasedAnimTickOption = 0 end)
                pcall(function() uro = c.bEnableUpdateRateOptimizations; c.bEnableUpdateRateOptimizations = false end)
                was = was or string.format("间隔 %s、更新方式 %s、跳帧 %s", tostring(ti), tostring(vis), tostring(uro))
            end
        end
    end
    return string.format("%d 个组件；原来 %s", n, was or "?")
end
local hooked = {}
LO.HOOKED = hooked
-- 【适配】RegisterHook / StaticFindObject
function LO.hookOnce(tag, path, pre, post, opt)
    local key = tostring(tag) .. "|" .. tostring(path)
    if hooked[key] then return true, false end
    if type(RegisterHook) ~= "function" then return false, false, "没有 RegisterHook" end
    if opt and opt.needObj and type(StaticFindObject) == "function" then
        local okF, fn = pcall(StaticFindObject, path)
        if not (okF and fn and valid(fn)) then return false, false, "函数还没加载" end
    end
    local ok, err
    if post then ok, err = pcall(RegisterHook, path, pre, post) else ok, err = pcall(RegisterHook, path, pre) end
    if ok then hooked[key] = true end
    return ok, true, (not ok) and tostring(err) or nil
end
end
