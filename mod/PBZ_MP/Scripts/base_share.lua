-- base_share.lua —— 12-08 §520（docs/SHARED_BASE_1208.md 包 1）：各玩法共用的通用机制，从多人 / 里武林挪到基础包。
-- 接线同别的拆分段：main.lua 里 BASEPARTS.part("base_share", { … })，在别的段之前载入；放全局表（主代码块的 local 已满）：
--   HERE —— 1b 同一帧自己的角色 / 位置 / 地图名只读一次（按 PROF.fno 缓存）；1a 留住的资源什么时候放
--   LOD  —— 1e 替身分档（全速 / 近 / 远 / 只同步位置 / 藏起来）的选档 + 按帧率自动开关"远处玩家简化显示"
-- 只管调度 / 缓存，不碰引擎（引擎那部分在适配层 pbz_game_keep.lua 和各玩法自己摆替身的代码里）。
return function(P__)
local out, ST, G, getP1, valid = P__.out, P__.ST, P__.G, P__.getP1, P__.valid

-- ---------------------------------------------------------------- 1b 同一帧只读一次
-- 里武林 ROY.here() / myMap() 那套挪过来：驱动、发包、贴地检查、出招对准、召唤物同步……同一帧各读一遍自己的位置 / 地图名
-- （每次都过 Lua ↔ 引擎）。缓存按 PROF.fno（每帧 +1）；切图冻结中（ST.travel）、换过世界（ST.mapLoads 变了）、
-- 帧计数没在跑（测试 / 统计关了）时不缓存，每次现读。位置返回新表（调用方改了也不影响别人）
HERE = { fno = -1, maps = -1, n = { hit = 0, read = 0 } }
local function frameKey()
    local P = PROF
    if not (P and P.on and P.started and P.fno) or ST.travel then return nil end
    return P.fno
end
HERE.frameKey = frameKey
local function fresh(f)
    if HERE.fno ~= f or HERE.maps ~= ST.mapLoads then
        HERE.fno, HERE.maps, HERE.p1, HERE.cLoc, HERE.locRead, HERE.map = f, ST.mapLoads, nil, nil, false, nil
    end
end
-- 自己的角色 + 位置（读不到位置 = nil）
function HERE.get()
    local f = frameKey()
    if not f then
        local p1 = getP1()
        if not valid(p1) then return nil, nil end
        local l
        pcall(function() l = p1:K2_GetActorLocation() end)
        return p1, l and { X = l.X, Y = l.Y, Z = l.Z } or nil
    end
    fresh(f)
    if HERE.p1 == nil or not valid(HERE.p1) then
        HERE.p1 = getP1() or false
        HERE.locRead = false
    end
    local p1 = HERE.p1 or nil
    if not p1 then return nil, nil end
    if not HERE.locRead then
        HERE.locRead = true
        local l
        pcall(function() l = p1:K2_GetActorLocation() end)
        HERE.cLoc = l and { X = l.X, Y = l.Y, Z = l.Z } or nil
        HERE.n.read = HERE.n.read + 1
    else
        HERE.n.hit = HERE.n.hit + 1
    end
    local l = HERE.cLoc
    return p1, l and { X = l.X, Y = l.Y, Z = l.Z } or nil
end
-- 只要位置：p1 必须是调用方手里的自己角色（getP1() 拿的）。替身换入换出中（PEER.on，"你" 可能是另一个替身）照常现读
function HERE.loc(p1)
    if p1 == nil then local _, l = HERE.get(); return l end
    if not (PEER and PEER.on) then
        local _, l = HERE.get()
        if l then return l end
    end
    local r
    pcall(function() r = p1:K2_GetActorLocation() end)
    return r and { X = r.X, Y = r.Y, Z = r.Z } or nil
end
-- 地图名：同一个世界里谁的 GetWorld 都一样（替身、自己都在本机这个世界），所以按帧缓存不分角色；读到 "?"（角色无效）不记
local rawMapName = G.mapName
function HERE.mapName(actor)
    local f = frameKey()
    if not f then return rawMapName(actor) end
    fresh(f)
    if HERE.map then HERE.n.hit = HERE.n.hit + 1; return HERE.map end
    local m = rawMapName(actor)
    if m and m ~= "?" then HERE.map = m end
    HERE.n.read = HERE.n.read + 1
    return m
end
function HERE.myMap()
    local p1 = HERE.get()
    if not p1 then return nil end
    return HERE.mapName(p1)
end
-- 给玩法用：经 BASEX.multiCtx 的 here / myMap（里武林 mp.here / mp.myMap）

-- ---------------------------------------------------------------- 1a 留住的资源什么时候放
-- 适配层 G.keepObj 留住的（标签 base：替身武器配置、技能 / 效果类、格挡 / 回放蒙太奇）在离开房间、换世界时放掉（12-08 验收改：同一房间下一局还要用，不在每局结束放）。
-- 换世界那次只记下来（加载钩子里不碰游戏对象，同 M4.forgetWorld 的规矩），下一次驱动有玩家角色时再放
function HERE.releaseKept(why, later)
    if not (G and G.releaseKept) then return 0 end
    if later then HERE.keepPending = why; return 0 end
    HERE.keepPending = nil
    local ok, n = pcall(G.releaseKept, "base", why)
    return ok and n or 0
end
function HERE.keepTick()
    if HERE.keepPending and not ST.travel then HERE.releaseKept(HERE.keepPending) end
end

-- ---------------------------------------------------------------- 1e 替身分档 + 按帧率自动开关
-- 多人 pbz_multi_peer.lua 的 MP.LOD / lodStep / farTick 挪过来的机制部分（摆替身 / 藏替身那几件和替身怎么驱动还在玩法里）。
-- 玩法选开不开（LOD.MODES[玩法] = false 关；没写 = 开）：多人房的淘汰 / 积分 / 里武林开，对决（新版 1v1）不开。
-- 档位：full 全速 / near 近 / far 远 / pos 只同步位置 / hide 藏起来（后两档只在"远处玩家简化显示"开着时用）
LOD = { ON = true, NEAR_R = 2500.0, FOCUS_N = 2, ATK_SEC = 2.0, EVERY = 0.25, GRACE = 5.0,
        NEAR = { react = 1, follow = 2, lock = 3, step = 2 },
        FAR = { react = 3, follow = 6, lock = 6, step = 3 },
        POS_R = 4000.0, POS_BACK = 3500.0, HIDE_R = 10000.0, HIDE_BACK = 8000.0,
        POS_EVERY = 0.2, HIDE_EVERY = 1.0, POS_SNAP = 500.0,
        MODES = { duel = false } }
LOD.POS_TIERS = { pos = true, hide = true }
function LOD.wanted(mode)
    if not LOD.ON then return false end
    return LOD.MODES[mode or ""] ~= false
end
-- rows = { { d = 离观察点距离² 的平方根（厘米，nil = 不知道）, tier = 当前档, seenAt = 第一次见的时间,
--            locked = 我锁定着他, hot = 近处刚出过招（观战时近处都算）, lockMe = 他锁定着我 }, … }（会按距离排序）
-- off = 这次一律全速（玩法没开 / 读不到观察点）；simple = 远处简化开着。cfg 默认 LOD（多人传它自己那张表，参数照旧）。
-- 返回每行的新档写在 row.newTier，另返回各档人数
function LOD.decide(rows, tn, off, simple, cfg)
    cfg = cfg or LOD
    local n = { full = 0, near = 0, far = 0, pos = 0, hide = 0 }
    if not off then table.sort(rows, function(a, b) return (a.d or 1e18) < (b.d or 1e18) end) end
    local focus = 0
    for _, r in ipairs(rows) do
        local tier = "full"
        local seen = r.seenAt or tn
        -- 刚生成的替身先全速 GRACE 秒（换装 / 拔刀还没好时降频会让开头几招放不出的时间拉长，12-02 实测）
        if not off and r.d and tn - seen >= cfg.GRACE then
            local posR = LOD.POS_TIERS[r.tier or ""] and cfg.POS_BACK or cfg.POS_R
            local hideR = (r.tier == "hide") and cfg.HIDE_BACK or cfg.HIDE_R
            if simple and not r.locked and not r.lockMe and r.d > posR then tier = (r.d > hideR) and "hide" or "pos"
            elseif r.locked then tier = "full"
            elseif r.hot and focus < cfg.FOCUS_N then tier = "full"; focus = focus + 1
            elseif r.d <= cfg.NEAR_R then tier = "near"
            else tier = "far" end
        end
        r.newTier = tier
        n[tier] = n[tier] + 1
    end
    return n
end
-- 这一档每帧那几件隔几帧做（near / far 的表，full 和位置档 = nil）
function LOD.frameCfg(tier, cfg)
    cfg = cfg or LOD
    return tier == "near" and cfg.NEAR or (tier == "far" and cfg.FAR or nil)
end

-- 远处玩家简化显示（只同步位置 / 藏起来两档）：本机设置 auto / on / off。设置存哪由玩法登记（多人存 net\mp.txt 的 far=），
-- 基础包面板只读这里。自动：每 FPS_WIN 秒按基础包数的帧算一次帧率，低于 LOW 打开、高于 HIGH 关掉，两次切换至少隔 hold 秒；
-- 关掉后 REGRET 秒内又掉到 LOW 以下 = 关早了，hold 翻倍（最多 HOLD_MAX）；进房间（玩法调 LOD.farReset）回到 HOLD
LOD.FAR_AUTO = { LOW = 40, HIGH = 55, HOLD = 20, HOLD_MAX = 300, FPS_WIN = 3.0, REGRET = 60 }
LOD.far = { mode = "auto" }
-- 玩法登记设置读写：get() → "auto"/"on"/"off"，set(m) 存盘。登记过才在系统设置里显示这一行
function LOD.farStore(get, set) LOD.far.get, LOD.far.set = get, set end
function LOD.farMode()
    local m = LOD.far.get and LOD.far.get() or LOD.far.mode
    return (m == "on" or m == "off") and m or "auto"
end
function LOD.setFarMode(m)
    if m ~= "on" and m ~= "off" then m = "auto" end
    LOD.far.mode = m
    if LOD.far.set then pcall(LOD.far.set, m) end
    out("多人替身：远处玩家简化显示设为 %s", m)
end
function LOD.farSimpleOn()
    local m = LOD.farMode()
    if m == "on" then return true elseif m == "off" then return false end
    return LOD.far.auto == true
end
function LOD.fpsNow() return LOD.far.fps end
function LOD.farReset()
    local F = LOD.far
    F.cnt, F.fps, F.auto, F.at, F.offAt, F.hold = nil, nil, nil, nil, nil, nil
end
-- 每帧调一次（基础包从 PROF.frame 调，tn = 秒）：数帧数，按帧率开关（只在"自动"时动）
function LOD.farTick(tn)
    local F, C = LOD.far, LOD.FAR_AUTO
    local f = F.cnt
    if not f then f = { t0 = tn, n = 0 }; F.cnt = f end
    f.n = f.n + 1
    local dt = tn - f.t0
    if dt < C.FPS_WIN then return end
    local n = f.n
    f.t0, f.n = tn, 0
    if dt > C.FPS_WIN * 3 then return end      -- 加载 / 卡住的那段不算
    local fps = n / dt
    F.fps = fps
    if LOD.farMode() ~= "auto" then return end
    F.hold = F.hold or C.HOLD
    if tn - (F.at or -1e9) < F.hold then return end
    if not F.auto and fps < C.LOW then
        if F.offAt and tn - F.offAt < C.REGRET then F.hold = math.min(C.HOLD_MAX, F.hold * 2) end
        F.auto, F.at = true, tn
        out("多人替身：帧率 %.0f < %d，自动打开远处玩家简化显示（下次切换至少隔 %d 秒）", fps, C.LOW, F.hold)
    elseif F.auto and fps > C.HIGH then
        F.auto, F.at, F.offAt = false, tn, tn
        out("多人替身：帧率 %.0f > %d，自动关掉远处玩家简化显示", fps, C.HIGH)
    end
end
end
