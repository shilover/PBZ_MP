-- pbz_royale_follow.lua —— 怪物替身的第二版跟随（12-25，docs/MOB_SYNC_V2.md）。里武林和登楼共用，由 pbz_royale_engine.lua 载入。
-- 用户"替身画面很奇怪，一卡一卡的"。三个原因：
--   ① 状态包走可靠通道、实际每秒只有两次多，丢一包后面全堵着；② 替身走到上一包的位置就停下等；③ 只停行为树，AI 一两秒就自己醒，替身会乱动。
-- 现在：位置 / 速度 / 动作编号放进可丢的状态包（mb=，近处约 15 次/秒，变了的字段联机程序会连发几包）；
-- 替身走路 = 移动组件按对方的速度自己走 + 小幅纠偏，放招 = 招式自带的位移自己演、差得多才拉，空中和骑马才直接摆位置；
-- 停 AI 用控制器上 SGameAIComponent:StopAI()（12-25 单开实测 9 只怪 0 次重启；只停行为树 1.4 秒就又跑起来）。
-- 收到的位置没带速度（对方是旧版）就走 engine2 里原来那套匀速跟随。
return function(P__)
local env, G, E, p, valid, stop = P__.env, P__.G, P__.E, P__.p, P__.valid, P__.stop
local floor, sqrt, abs, max, min, exp = math.floor, math.sqrt, math.abs, math.max, math.min, math.exp

-- ---------------------------------------------------------------- 停 / 醒 AI
E.STOP_AI = true      -- false = 退回只停行为树
E.aiStat = { stop = 0, again = 0, start = 0 }
local function aiComp(a)
    local c = p(p(a, "Controller"), "SGameAIComponent")
    return valid(c) and c or nil
end
local function brainOf(a)
    local b = p(p(a, "Controller"), "BrainComponent")
    return valid(b) and b or nil
end
function E.brainOn(a)      -- 行为树在不在跑；读不到 = nil
    local b = brainOf(a)
    if not b then return nil end
    local ok, r = pcall(function() return b:IsRunning() end)
    if ok then return r == true end
end
function E.aiOff(a)
    local ai = E.STOP_AI and aiComp(a) or nil
    if not (ai and pcall(function() ai:StopAI() end)) then stop(a); return "brain" end
    E.aiStat.stop = E.aiStat.stop + 1
    if E.brainOn(a) then stop(a) end
    return "ai"
end
-- 被 StopAI 停过的要 StartAI 才醒，RestartLogic 叫不醒。没停过 / 没有这个组件返回 false（调用方照旧 RestartLogic）
function E.aiOn(a)
    local ai = aiComp(a)
    if not ai or p(ai, "bAIStarted") ~= false then return false end
    local b = brainOf(a)
    if b then pcall(function() b:SetComponentTickEnabled(true) end) end
    if not pcall(function() ai:StartAI() end) then return false end
    E.aiStat.start = E.aiStat.start + 1
    return true
end

-- 骑兵的马是它自己的 AI 脚本（AIScript_Rider）刷出来的：一生成就 StopAI = 没有马、站在地上滑（12-25 双开）。
-- 还没上马 → 把 AI 开着、只停行为树，返回 true；上了马再停不会落马
E.RIDE_SEC = 4.0
-- 主人那只：骑兵的马常常刷在离地 0.5–1.3 米、处在飞行模式，一直悬到第一次出招（12-25 双开，旧版就有）。没在放动作就把马放到地上。返回 true = 放了
function E.mountGround(a)
    local m = G.mountOf and G.mountOf(a)
    if not (valid(m) and G.traceHit and G.capsuleSize) or tonumber((p(p(m, "CharacterMovement"), "MovementMode"))) ~= 5 then return false end
    local _, mt = G.activeMontage(m)
    if valid(mt) then return false end
    -- 从马脚往下打（从马身中心打会打在骑手身上，以为踩着地）；放到离地 3 厘米，切下落让它自己着地
    local l, half = m:K2_GetActorLocation(), G.capsuleSize(m) or 90.0
    local hit = G.traceHit(m, { X = l.X, Y = l.Y, Z = l.Z - half + 5 }, { X = l.X, Y = l.Y, Z = l.Z - half - 1000 }, { m, a })
    if not hit then return false end
    if l.Z - half - hit.Z > 5 then m:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = hit.Z + half + 3 }, false, {}, true) end
    m.CharacterMovement:StopMovementImmediately()
    m.CharacterMovement:SetMovementMode(3, 0)
    return true
end
E.MOUNT_GROUND = 10.0      -- 刷出来这么多秒内每半秒看一次
-- 带 AIScript_Rider 的怪类名都有 _Rider，只有荆野没有（12-27 扫过全部怪物资产）：漏了它，客机上的荆野没有马
E.RIDERS = { BP_Monster_JingYe_C = true }
local function isRider(a)
    local ok, n = pcall(function() return a:GetClass():GetFName():ToString() end)
    return ok and type(n) == "string" and (n:find("_Rider", 1, true) ~= nil or E.RIDERS[n] == true)
end
function E.rideWait(a)
    if not isRider(a) or not G.mountOf or valid(G.mountOf(a)) then return false end
    local ai = aiComp(a)
    if not ai then return false end
    if p(ai, "bAIStarted") == false then pcall(function() ai:StartAI() end) end
    return true
end

-- ---------------------------------------------------------------- 替身跟随
local F = {
    EXT = 0.2,                      -- 包没到最多往前推这么久，再久就停
    NEAR = 12.0, SLIDE = 60.0,      -- 对方站着：差这么近不动 / 差这么近轻轻挪过去（不播走路）
    GAIN = 3.0,                     -- 走路时每秒补掉几成偏差
    SOFT = 40.0, HARD = 250.0,      -- 放招时：差得少不管 / 差得多快拉
    STUCK = 150.0, STUCK_SEC = 0.6, -- 走路时一直差这么多（被挡住）：直接拉过去
    RIDE_DZ = 40.0,                 -- 马在地上跑，高差这么多以内不管
    JUMP = 600.0, DZ = 150.0,       -- 一下差这么远直接到位 / 高差超过就摆高度
    OWN = 12.0,                     -- 只在这边挨打（主人那边没播这个受击）：每秒补掉几成偏差
    LATE = 0.6,                     -- 刚看见这只怪时招已经放了这么久：不从头补放
}
E.F2 = F
E.f2 = { n = 0, sum = 0, max = 0, snap = 0, pull = 0 }
local oldTo, oldStep, oldEnd = E.followTo, E.followStep, E.followEnd
local function yawDiff(b, c) return (b - c + 180) % 360 - 180 end
local function ease(rate, dt) return 1 - exp(-rate * dt) end

local function rootMotion(a, f, v)
    if f.rmSet == v or not G.rootMotionScale then return end
    if f.rm == nil then
        local cur = tonumber((p(a, "AnimRootMotionTranslationScale")))
        f.rm = (cur and cur > 0) and cur or 1.0
    end
    G.rootMotionScale(a, v and f.rm or 0)
    f.rmSet = v
end
-- 朝向归我们管：移动组件 / 控制器别自己转
local TURN = { { "cm", "bOrientRotationToMovement" }, { "cm", "bUseControllerDesiredRotation" }, { "a", "bUseControllerRotationYaw" } }
local function takeTurn(a, f, on)
    if on == (f.turn ~= nil) then return end
    if on then
        f.turn = {}
        for i, q in ipairs(TURN) do
            local o = q[1] == "cm" and f.cm or a
            local v = valid(o) and p(o, q[2])
            if v == true and pcall(function() o[q[2]] = false end) then f.turn[i] = o end
        end
    else
        for i, o in pairs(f.turn) do if valid(o) then pcall(function() o[TURN[i][2]] = true end) end end
        f.turn = nil
    end
end
local function speed(f, v)
    if not valid(f.cm) then return end
    if f.ws0 == nil then f.ws0 = tonumber((p(f.cm, "MaxWalkSpeed"))) or false end
    if not f.ws or abs(f.ws - v) > 4 then f.cm.MaxWalkSpeed = v * 1.0; f.ws = v end
end

function E.followTo(h, s)
    local t = os.clock()
    local f = h.fol
    local svx, svy = s.vx, s.vy or 0
    if svx == nil then
        if not (f and f.v2) then return oldTo(h, s) end
        if t - f.vAt < 1.0 then return end      -- 位置包还在来：保底那条是晚到的旧位置
        svx, svy = 0, 0                         -- 它站住了（不再发位置包）：按保底的位置对一次
    end
    if not (f and f.v2) then
        local rm = f and f.rm
        f = { v2 = true, rm = rm, snap = true, yaw = s.yaw or 0 }
        h.fol = f
    else
        local gap = min(t - f.at, 1.0)
        local lim = max(F.JUMP, sqrt(f.vx ^ 2 + f.vy ^ 2) * gap * 3)
        if (s.x - f.x) ^ 2 + (s.y - f.y) ^ 2 + (s.z - f.z) ^ 2 > lim ^ 2 then f.snap = true end
    end
    -- 保底那条报的是骑手的高度，上一条位置包说骑着马就不用它的高度
    f.x, f.y, f.z, f.tyaw, f.vx, f.vy, f.air, f.at = s.x, s.y, (s.vx or not f.ride) and s.z or f.z, s.yaw or 0, svx, svy, s.air == true, t
    if s.vx then f.vAt, f.ride, f.combat, f.hseq, f.hact = t, s.ride == true, s.combat == true, s.hseq, s.hpath end
end

-- 12-27 客机砍中替身，它在这边自己播受击，动作里带着后退；主人那边的怪没退，两边差出一两米 →
-- 客机照自己看到的砍，主人那边的替身砍空（怪不僵直、杀气不掉）。这种受击只播动作，位置跟主人
local HURT = { "CharacterState.Hitreact.State", "CharacterState.HitReact.State", "CharacterState.Stand.Break" }
local function ownHurt(a, h, f, mont)
    local okK, k = pcall(function() return mont:GetAddress() end)
    if not okK then k = G.pathOf(mont) end
    if f.mk ~= k then
        f.mk, f.own = k, false
        if not (h.actNow and h.actNow ~= "" and G.pathOf(mont) == h.actNow) then
            local ok, hit = pcall(G.tagsMatching, a, HURT)
            f.own = ok and type(hit) == "table" and #hit > 0
            for _, g in ipairs(f.own and hit or {}) do if tostring(g):find("Executing", 1, true) then f.own = false end end      -- 处决的位移要留着，两个人的动作才对得上
        end
    end
    return f.own
end
local function seat(a)      -- 骑手挂在马鞍插槽上，相对位置本来是 0；被挪偏了就摆回去
    pcall(function()
        local r = a.RootComponent.RelativeLocation
        if abs(r.X) + abs(r.Y) + abs(r.Z) > 2 then a:K2_SetActorRelativeLocation({ X = 0.0, Y = 0.0, Z = 0.0 }, false, {}, true) end
    end)
end
-- 往侧面 / 后面走：主人那边身体随控制器转、不随移动方向转，动画靠这个选横移 / 后退。替身这边游戏会改回「随移动方向转」，
-- 于是后退也播前进的走路动作（12-29 用户，自走棋 / 登楼 / 里武林的客机，所有怪都这样）。按走的方向和脸的夹角定，每帧看着
local sideN = 0
local function faceWay(a, f, vx, vy)
    if not valid(f.cm) then return end
    local off = abs(yawDiff(math.deg(math.atan(vy, vx)), f.yaw))
    local was = f.side
    if off > 35 then f.side = true elseif off < 15 then f.side = false end
    pcall(function()
        local on = f.side == true
        if not on and not was then return end      -- 一直朝前走的不碰
        if f.cm.bOrientRotationToMovement == on then f.cm.bOrientRotationToMovement = not on end
        if f.cm.bUseControllerDesiredRotation ~= on then f.cm.bUseControllerDesiredRotation = on end
        local c = on and a.Controller
        if c and valid(c) then c:SetControlRotation({ Pitch = 0.0, Yaw = f.yaw, Roll = 0.0 }) end
    end)
    if f.side and not was and sideN < 5 and env.log then
        sideN = sideN + 1
        local okN, name = pcall(function() return a:GetFName():ToString() end)
        local okO, o1, o2 = pcall(function() return tostring(f.cm.bOrientRotationToMovement), tostring(f.cm.bUseControllerDesiredRotation) end)
        pcall(env.log, "怪物替身：%s 横着走 / 后退（夹角 %.0f 度），随移动方向转 %s、随控制器转 %s", okN and name or "?", off, okO and o1 or "?", okO and o2 or "?")
    end
end
-- h.tight（自走棋，12-29）：调用方已经按时间插好这一帧该在哪（两个包之间匀速走，不往前猜），这里每帧照放；位移全听它，动作只管姿势。
-- 登楼 / 里武林不开：那边替身的招要真的打中人，不能晚
local function glide(a, h, f, l, mode)
    f.mk, f.far = nil, nil
    rootMotion(a, f, false)
    takeTurn(a, f, true)
    local ex, ey, ez = f.x - l.X, f.y - l.Y, f.z - l.Z
    local d, sp = sqrt(ex * ex + ey * ey), sqrt(f.vx * f.vx + f.vy * f.vy)
    local st, tele = E.f2, f.snap or d > F.JUMP or abs(ez) > F.JUMP
    st.n, st.sum = st.n + 1, st.sum + d
    f.snap = nil
    if f.fly and not f.air and abs(ez) <= 15 and valid(f.cm) then f.fly = nil; pcall(function() f.cm:SetMovementMode(1, 0) end) end
    local mz = (tele or f.air or f.fly or abs(ez) > 30) and ez or 0      -- 在地上高低归它自己贴地
    if tele or d > 0.2 or abs(mz) > 0.2 then a:K2_SetActorLocation({ X = f.x, Y = f.y, Z = l.Z + mz }, false, {}, tele == true) end
    if valid(f.cm) then
        if mode == "walk" and sp >= 20 then      -- 走路动作要有速度和输入才播
            speed(f, sp)
            a:AddMovementInput({ X = f.vx / sp, Y = f.vy / sp, Z = 0.0 }, 1.0, false)
        else pcall(function() f.cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
    end
    f.yaw = f.tyaw
    if mode == "walk" and sp >= 20 then faceWay(a, f, f.vx, f.vy) end
    local okR, r = pcall(function() return a:K2_GetActorRotation().Yaw end)
    if not (okR and r) or abs(yawDiff(r, f.yaw)) > 0.3 then a:K2_SetActorRotation({ Pitch = 0, Yaw = f.yaw, Roll = 0 }, false) end
end
local function step2(a, h, f)
    local t = os.clock()
    local dt = max(0.0, min(t - (f.t or t), 0.1))
    f.t = t
    if f.rider == nil then f.rider, f.t0 = isRider(a), t end
    -- 骑兵上马前每帧都查：晚半秒才知道，这半秒里单独挪骑手会把他挪离马鞍，之后一直陷在马里 / 悬在马上面
    if t - (f.chk or -1e9) >= 0.5 or f.rider and not f.mount and t - f.t0 < 6 then
        f.chk = t
        f.mount = G.mountOf and G.mountOf(a) or nil
        f.cm = p(f.mount or a, "CharacterMovement")
        if f.mount and E.stopReplica then pcall(E.stopReplica, f.mount, f) end
        if f.mount and f.rider then seat(a) end
        -- 主人在地上、替身却是飞行 / 没有移动模式：刷出来还没落地就出招，游戏的空中出招把它锁在飞行（切下落下一帧又被改回）→ 没有重力一直飘着
        local mm = not f.mount and valid(f.cm) and tonumber((p(f.cm, "MovementMode")))
        f.fly = mm == 5 or mm == 0 or nil
        f.ground = f.mount and tonumber((p(f.cm, "MovementMode"))) == 1 or nil
    end
    -- 马自己的动作（冲刺、扬蹄）。位移照旧按主人的位置摆，动作里带的那份关掉
    if f.hseq and f.hseq ~= f.hdone and f.hact and valid(f.mount) then
        f.hdone = f.hseq
        if f.horse ~= f.mount then f.horse = f.mount; if G.rootMotionScale then G.rootMotionScale(f.mount, 0) end end
        local m = f.hact ~= "" and (env.loadObject or G.loadObject)(f.hact) or nil
        if valid(m) then G.playOn(f.mount, m) elseif f.hact == "" then pcall(G.cutMontage, f.mount) end
    end
    local body = valid(f.mount) and f.mount or a
    local l = (f.ride and body or a):K2_GetActorLocation()      -- 骑着马：两边都比马的位置
    local okM, mont = pcall(function() return a:GetCurrentMontage() end)
    local acting = okM and valid(mont)
    -- 站在桩上的 Boss（调用方标 h.perch）：主人那边是悬空的。这边也悬着、每帧贴着主人；不然往下掉，还会被上面 f.fly 带到地上（12-27 用户「客机看boss在地上」）
    if h.perch or f.perch then
        if h.perch then f.fly, f.ground = nil, nil end
        local cm = p(a, "CharacterMovement")
        if valid(cm) and (h.perch and tonumber((p(cm, "MovementMode"))) ~= 0 or not h.perch) then pcall(function() cm:SetMovementMode(h.perch and 0 or 3, 0) end) end      -- 0 = 不归移动组件管；设 5（飞行）会被游戏改成下落
        f.perch = h.perch
    end
    local mode = (body ~= a or f.air or h.perch) and "pos" or acting and "act" or "walk"
    f.mode = mode
    if h.tight and body == a and not h.perch then return glide(a, h, f, l, mode) end
    local own = false
    if mode == "act" then own = ownHurt(a, h, f, mont) else f.mk = nil end
    local ahead = min(t - f.at, F.EXT)
    local fresh = t - f.at <= F.EXT
    local vx, vy = fresh and f.vx or 0, fresh and f.vy or 0
    local tx, ty = f.x, f.y
    if mode ~= "act" or own then tx, ty = tx + f.vx * ahead, ty + f.vy * ahead end      -- 招式比主人晚放一个延迟，位置也晚一个延迟：不往前推
    local ex, ey, ez = tx - l.X, ty - l.Y, f.z - l.Z
    local d = sqrt(ex * ex + ey * ey)
    local st = E.f2
    st.n, st.sum = st.n + 1, st.sum + d
    if not f.snap and d > st.max then st.max = d end
    local mx, my, mz = 0, 0, 0      -- 这一帧直接挪多少
    local tele = false
    if f.snap or d > F.JUMP or abs(ez) > F.JUMP then
        mx, my, mz, tele = ex, ey, ez, true
        f.snap, f.yaw, f.far = nil, f.tyaw, nil
        st.snap = st.snap + 1
    elseif mode == "pos" then
        local k = ease(14, dt)
        mx, my, mz = ex * k, ey * k, ez * k
        if f.ground and not f.air and abs(ez) <= (f.ride and F.RIDE_DZ or F.DZ) then mz = 0 end      -- 马在地上跑：高低归它自己贴地
    elseif mode == "act" then
        if own then
            local k = ease(F.OWN, dt)
            mx, my = ex * k, ey * k
        elseif d > F.SOFT then
            local k = ease(d > F.HARD and 8 or 2.5, dt) * (d - F.SOFT) / d
            mx, my = ex * k, ey * k
            if d > F.HARD then st.pull = st.pull + 1 end
        end
        if abs(ez) > F.DZ then mz = ez * ease(8, dt) end
    else
        if abs(ez) > F.DZ then mz = ez * ease(8, dt) end
        f.far = d > F.STUCK and (f.far or t) or nil
        if f.far and t - f.far > F.STUCK_SEC then
            local k = ease(6, dt)
            mx, my = ex * k, ey * k
            st.pull = st.pull + 1
        end
    end
    -- 马在主人那边踩着地、这边却是飞行 / 下落：用的是腾空姿势，马鞍低一截、骑手陷进马里。到了主人的高度就切走路
    if f.mount and f.ride and not f.air and not f.ground and valid(f.cm) then
        -- 先切下落、让它真的着一次地（直接切走路，腾空姿势会留着）；半秒还没着地就接着往下带，到了高度直接切走路
        if not f.landAt then
            if abs(ez) <= 15 then f.landAt = t; pcall(function() f.cm:SetMovementMode(3, 0) end) end
        elseif t - f.landAt > 0.5 then
            f.landAt = nil
            if abs(ez) <= 15 then f.ground = true; pcall(function() f.cm:SetMovementMode(1, 0) end) end
        end
    else f.landAt = nil end
    if f.fly and mode ~= "pos" and not tele then      -- 直接带到主人的高度，贴地了切走路
        if abs(ez) > 15 then mz = ez * ease(12, dt) else f.fly = nil; pcall(function() f.cm:SetMovementMode(1, 0) end) end
    end
    rootMotion(a, f, mode ~= "pos" and not own)
    takeTurn(a, f, mode ~= "act" and body == a)
    if mode == "walk" and not tele then
        local sp = sqrt(vx * vx + vy * vy)
        local wx, wy = 0, 0
        if sp >= 20 then
            wx, wy = vx + ex * F.GAIN, vy + ey * F.GAIN
            local w, cap = sqrt(wx * wx + wy * wy), max(sp * 1.5, 200)
            if w > cap then wx, wy = wx * cap / w, wy * cap / w end
        elseif d > F.SLIDE then
            local w = max(80, min(350, d * F.GAIN))
            wx, wy = ex / d * w, ey / d * w
        elseif d > F.NEAR then
            local k = ease(4, dt)
            mx, my = ex * k, ey * k
        end
        local w = sqrt(wx * wx + wy * wy)
        if w >= 20 then
            if body == a then faceWay(a, f, wx, wy) end
            speed(f, w)
            a:AddMovementInput({ X = wx / w, Y = wy / w, Z = 0.0 }, 1.0, false)
        end
    elseif mode == "pos" and valid(f.cm) then      -- 动画按移动组件的速度播
        if vx * vx + vy * vy > 900 or f.moving then
            f.moving = vx * vx + vy * vy > 900
            if not f.landAt then f.cm.Velocity = { X = f.moving and vx or 0.0, Y = f.moving and vy or 0.0, Z = 0.0 } end
        end
    end
    if f.landAt and not tele then mz = 0 end      -- 着地这一下交给重力
    if tele or mx * mx + my * my + mz * mz > 0.04 then
        local o = (body == a or f.ride) and l or body:K2_GetActorLocation()
        body:K2_SetActorLocation({ X = o.X + mx, Y = o.Y + my, Z = o.Z + mz }, false, {}, tele)
    end
    if not tele then f.yaw = f.yaw + yawDiff(f.tyaw, f.yaw) * ease(12, dt) end
    -- 12-29：出招时游戏自己也会把它转向目标。以前只比上次写的值，中间几帧让游戏转走、再一下拉回来 → 朝向来回抖（自走棋量过，14 秒 57–69 次，主人那边 0–2 次）
    local okR, r = pcall(function() return body:K2_GetActorRotation().Yaw end)
    if not (okR and r) or abs(yawDiff(r, f.yaw)) > 0.5 then
        body:K2_SetActorRotation({ Pitch = 0, Yaw = f.yaw, Roll = 0 }, false)
    end
end
-- 主人那边在战斗，替身也挂上"战斗中"：没有它，暗杀当这只没发现人，正在打人的满血怪也能一下处决。主人没发现人时不挂，背后暗杀照旧
local function combatTag(a, h, on)
    h.combatTag = on
    if G.looseTag then G.looseTag(a, "AI.State.Combat", on) end
end
function E.followStep(a, h)
    local f = h.fol
    if not f or not valid(a) then return end
    if h.seg or h.pend then E.segStep(a, h) end
    if f.combat ~= nil and f.combat ~= (h.combatTag or false) then combatTag(a, h, f.combat) end
    if f.v2 then return step2(a, h, f) end
    return oldStep(a, h)
end
-- 不跟了：招式位移、最高速度、自己转身都还回去——这只之后可能当真怪用
function E.followEnd(a, h)
    local f = h.fol
    if not (f and f.v2) then return oldEnd(a, h) end
    h.fol, h.follow = nil, nil
    if not valid(a) then h.combatTag = nil; return end
    if h.combatTag then combatTag(a, h, false) end
    if f.rm and G.rootMotionScale and f.rmSet == false then G.rootMotionScale(a, f.rm) end
    if f.side and valid(f.cm) then pcall(function() f.cm.bOrientRotationToMovement, f.cm.bUseControllerDesiredRotation = true, false end) end
    takeTurn(a, f, false)
    if valid(f.horse) and G.rootMotionScale then G.rootMotionScale(f.horse, 1.0) end
    if valid(f.cm) then
        if f.ws0 and f.ws then f.cm.MaxWalkSpeed = f.ws0 end
        if f.moving then f.cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end
    end
end
function E.f2Take()      -- 日志用：这一段的统计，取完清零
    local s = E.f2
    E.f2 = { n = 0, sum = 0, max = 0, snap = 0, pull = 0 }
    return s
end

-- 位置包比名字快：动作名早就知道、技能名是新的时，以前当成没有技能，只播动作（12-27 舞狮尊主第二次跳桩，客机一只小狮子都没召）→
-- 技能名没到先等，最多 NAME_WAIT 秒。d = 按怪存的一张表
E.NAME_WAIT = 0.6
function E.nameWait(d, seq, t)
    if d.nwSeq ~= seq then d.nwSeq, d.nwAt = seq, t end
    return t - d.nwAt < E.NAME_WAIT
end

-- ---------------------------------------------------------------- 位置包（状态包里的 mb=）
-- <序号>,<局>;<编号>,x,y,z,朝向,vx,vy,状态（1 空中 + 2 骑马、位置是马的 + 4 战斗中）,动作号,动作名,技能名,目标,动作放了几毫秒[,马的动作号,马的动作名];…
E.POSE = { SEC = 1 / 15, MAX = 12, HOLD = 0.35 }
local function r0(v)      -- 引擎偶尔给出 NaN / 无穷大的速度：当 0，不然 %d 报错、这一包所有怪都没发出去
    v = tonumber(v) or 0
    return v > -1e9 and v < 1e9 and floor(v + 0.5) or 0
end
-- w = 上次发的样子（调用方按怪存着）；动过的 HOLD 秒内都发，站着不动的不发（可靠通道每秒有一条保底）
function E.poseChanged(w, s, tn)
    local x, y, z = s.hx or s.x, s.hy or s.y, s.hz or s.z
    if w.x == nil or (x - w.x) ^ 2 + (y - w.y) ^ 2 + (z - w.z) ^ 2 >= 9 or s.combat ~= w.combat or s.hseq ~= w.hseq or abs(yawDiff(s.yaw, w.yaw)) >= 2 or s.actSeq ~= w.actSeq
        or s.target ~= w.target or abs((s.vx or 0) - w.vx) + abs((s.vy or 0) - w.vy) >= 10 then
        w.combat, w.hseq = s.combat, s.hseq
        w.x, w.y, w.z, w.yaw, w.actSeq, w.target, w.vx, w.vy, w.at = x, y, z, s.yaw, s.actSeq, s.target, s.vx or 0, s.vy or 0, tn
    end
    return tn - w.at < E.POSE.HOLD
end
function E.poseItem(id, s, act, abil, hact)
    return string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d", id, r0(s.hx or s.x), r0(s.hy or s.y), r0(s.hz or s.z), r0(s.yaw), r0(s.vx), r0(s.vy),
        (s.air and 1 or 0) + (s.hx and 2 or 0) + (s.combat and 4 or 0),
        s.actSeq or 0, act, abil, s.target or 0, min(99999, r0((s.actPos or 0) * 1000))) .. (s.hx and string.format(",%d,%d", s.hseq or 0, hact or 0) or "")
end
-- 12-27 Boss 的盾（盖住杀气的蓝条）和杀气：替身停了 AI，自己不开盾、杀气也对不上 → 主人读了带过来。
-- 短条目 <编号>,<盾千分比 + 1，0 = 没盾>,<杀气千分比>，和位置条目混在一起发；旧版按条目长度认，会跳过它
E.BAR = { SEC = 0.2, KEEP = 1.0, STEP = 5 }
local SHIELD_TAG = "CharacterState.AbilityState.Shield.HasShield"
local function permille(a, k)
    local v, m = tonumber((G.attrOf(a, k))), tonumber((G.attrOf(a, k .. "_Max")))
    return v and m and m > 0 and max(0, min(1000, r0(v / m * 1000))) or nil
end
-- w = 调用方按怪存的一张表。返回要发的条目 / nil（没变，不用发）
function E.barItem(w, id, a, tn)
    if tn - (w.at or -1e9) >= E.BAR.SEC then
        w.at = tn
        local sh = permille(a, "Shield") or 0
        if sh > 0 then
            local ok, hit = pcall(G.tagsMatching, a, { SHIELD_TAG })
            sh = ok and type(hit) == "table" and #hit > 0 and sh + 1 or 0
        end
        local sc = permille(a, "Shachi") or 0
        if w.sh == nil or (sh > 0) ~= (w.sh > 0) or abs(sh - w.sh) >= E.BAR.STEP or abs(sc - w.sc) >= E.BAR.STEP or tn - w.chg >= E.BAR.KEEP then w.sh, w.sc, w.chg = sh, sc, tn end
    end
    if tn - (w.chg or -1e9) >= E.POSE.HOLD then return nil end
    return string.format("%d,%d,%d", id, w.sh, w.sc)
end
-- 替身的杀气跟着主人的走：我打空它，它在我这边也照样破防；主人那边没空，我这边也不会先破防
function E.shachiTo(a, frac)
    local m, c = tonumber((G.attrOf(a, "Shachi_Max"))), tonumber((G.attrOf(a, "Shachi")))
    if not (m and c and m > 0) or abs(c / m - frac) < 0.01 then return false end
    local v = max(1, m * frac)
    if G.setAttrBase then pcall(G.setAttrBase, a, "Shachi", v) end
    return (pcall(G.setAttrCur, a, "Shachi", v))
end
-- 盾也跟着主人的走（没碎的才写；主人那边碎了 = 留 1，我下一刀就碎）
function E.shieldTo(a, frac)
    local m, c = tonumber((G.attrOf(a, "Shield_Max"))), tonumber((G.attrOf(a, "Shield")))
    if not (m and c and m > 0) or c <= 1 or abs(c / m - (frac or 0)) < 0.01 then return false end
    return E.hardAttr(a, "Shield", max(1, m * (frac or 0)))
end
local LIM = { 1e6, 1e7, 1e7, 1e7, 360, 20000, 20000, 7, 2147483647, 4096, 4096, 2147483647, 99999, 2147483647, 4096 }
local NEG = { [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true }
-- box = 按发的人存的 { serial }。返回 列表 / nil（不是这一局、旧包、写法不对）
function E.poseRead(data, key, box)
    if type(data) ~= "string" or #data > 2000 or data:find("[^%d,;%-]") then return nil end
    local serial, mid = data:match("^(%d+),(%d+);")
    serial = tonumber(serial)
    if not serial or mid ~= tostring(key) then return nil end
    local gone = box.serial and box.serial - serial or -1
    if gone >= 0 and gone < 200 then return nil end      -- 差得多 = 对方重开了一间房，序号从头数
    box.serial = serial
    local list = {}      -- list.bars[编号] = { shield = 0–1 或 nil, shachi = 0–1 }
    for item in data:match(";(.*)$"):gmatch("[^;]+") do
        local v, ok = {}, true
        for x in item:gmatch("[^,]+") do
            local n = math.tointeger(tonumber(x))
            local i = #v + 1
            if not n or not LIM[i] or n > LIM[i] or n < (NEG[i] and -LIM[i] or 0) then ok = false; break end
            v[i] = n
        end
        if ok and #v == 3 and v[2] >= 0 and v[2] <= 1001 and v[3] >= 0 and v[3] <= 1000 then
            list.bars = list.bars or {}
            list.bars[v[1]] = { shield = v[2] > 0 and (v[2] - 1) / 1000 or nil, shachi = v[3] / 1000 }
        elseif ok and (#v == 13 or #v == 15) then
            list[#list + 1] = { id = v[1], x = v[2], y = v[3], z = v[4], yaw = v[5], vx = v[6], vy = v[7], air = v[8] % 2 == 1, ride = v[8] // 2 % 2 == 1, combat = v[8] >= 4, actSeq = v[9], act = v[10], abil = v[11],
                target = v[12], age = v[13] / 1000, hseq = v[14], hact = v[15] }
        end
    end
    return list
end
end
