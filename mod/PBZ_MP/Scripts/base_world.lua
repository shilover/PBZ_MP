-- base_world.lua —— 12-08 §521（docs/SHARED_BASE_1208.md 包 2）：几份重复实现合成一份，放基础包（全局表，主代码块的 local 已满）：
--   WORLD  —— 2b 世界代号（换世界 +1）/ 换图后多久 / 等稳定 + 动过什么的登记（查换图崩溃的诊断，从里武林 TOUCH 挪来）
--             2c 按世界代号的共享扫描缓存 + 地图块数变了才重扫（从里武林 npcList / STREAM / streamDue 挪来）
--   ERRLOG —— 2d 同一条错去重限频 + 连续 N 拍出错回调（从多人 nfErr 挪来）
--   LOOP   —— 2d 每帧循环（代数由调用方的 alive 判断 + 切图停 / 等 + pcall + 出错计数），多人 / 观战五份同写法
--   PROF.scope(前缀) —— 2d 玩法主循环的分项计时（从里武林 PERF 挪来；PROF 在 main.lua 后面才有，main.lua 那里调 WORLDX.profAttach 挂上）
-- 只管调度 / 缓存 / 计数，不碰引擎（读块数、FindAllOf 在适配层 G.levelCount / G.findAll）。
-- 玩法经 BASEX.multiCtx（多人 / 对决）/ BASEX.driverCtx（观战）拿；里武林经 mp.world / mp.errlog / mp.loop / mp.profScope。老基础包没有 = 玩法退回自己的。
return function(P__)
local out, ST, G, now = P__.out, P__.ST, P__.G, P__.now

-- ---------------------------------------------------------------- 2b 世界代号 / 等稳定
-- gen：每次加载钩子 +1（一次加载两个钩子都会来，各 +1——只拿来比"是不是同一个世界"，多 +1 只会让缓存多失效一次，同里武林原来的做法）；
-- 读档换世界前（里武林 dropWorldRefs）也 +1（keepTime：不算"刚换完"，等稳定还按上次加载算）
WORLD = { gen = 0, at = nil, why = nil }
function WORLD.bump(why, keepTime)
    WORLD.gen = WORLD.gen + 1
    WORLD.why = why
    if not keepTime then WORLD.at = now() end
    return WORLD.gen
end
-- 上次换世界到现在多少秒（没换过 = nil）
function WORLD.since(tn)
    if not WORLD.at then return nil end
    return (tn or now()) - WORLD.at
end
-- 换世界后过了 sec 秒没有（没换过 = 稳了）；各处秒数自己传（里武林 ROY.SETTLE 3 秒、武器升级效果 LO.WORLD_SETTLE 15 秒……）
function WORLD.settled(sec, tn)
    return not WORLD.at or (tn or now()) - WORLD.at >= (sec or 0)
end

-- ---- 动过什么的登记（12-01 查切回存档换关卡崩溃的诊断，里武林 E.touch 挪来）：玩法往这里记"这个世界里模组动过的游戏容器 /
-- 生成的对象"，换世界前 WORLD.touchReport 写一行"动过：…" + 还活着的生成物，报完清零。玩法自己的容器快照（钟 / 地图子系统）留在玩法里
local TOUCH = { n = {}, last = {}, live = setmetatable({}, { __mode = "k" }), t0 = os.time() }
WORLD.touch = TOUCH
function TOUCH.mark(kind, detail, k)
    TOUCH.n[kind] = (TOUCH.n[kind] or 0) + (k or 1)
    if detail ~= nil then TOUCH.last[kind] = tostring(detail) end
end
function TOUCH.spawn(kind, a)
    TOUCH.mark("生成 " .. kind)
    if a ~= nil then pcall(function() TOUCH.live[a] = kind end) end
end
-- 汇总这个世界登记的：返回 { moved = "动过的各项（排好序、已拼成一串）或 nil", secs = 本世界秒数, live = "还活着的生成物" 或 nil, dead = 已没的个数 }
-- validFn：判断生成物还在不在（玩法给自己的 valid）；reset = true 报完清零（下个世界重新记）
function WORLD.touchSummary(validFn, reset)
    local kinds, parts = {}, {}
    for k in pairs(TOUCH.n) do kinds[#kinds + 1] = k end
    table.sort(kinds)
    for _, k in ipairs(kinds) do
        parts[#parts + 1] = string.format("%s ×%d%s", k, TOUCH.n[k], TOUCH.last[k] and ("（最后 " .. TOUCH.last[k] .. "）") or "")
    end
    local live, dead = {}, 0
    for a, kind in pairs(TOUCH.live) do
        if validFn == nil or validFn(a) then live[kind] = (live[kind] or 0) + 1 else dead = dead + 1 end
    end
    local lp = {}
    for k, v in pairs(live) do lp[#lp + 1] = k .. " " .. v end
    table.sort(lp)
    local r = { moved = #parts > 0 and table.concat(parts, "，") or nil, secs = os.time() - (TOUCH.t0 or os.time()),
                live = #lp > 0 and table.concat(lp, "，") or nil, dead = dead }
    if reset then WORLD.touchReset() end
    return r
end
function WORLD.touchReset()
    TOUCH.n, TOUCH.last, TOUCH.t0 = {}, {}, os.time()
    TOUCH.live = setmetatable({}, { __mode = "k" })
end

-- ---------------------------------------------------------------- 2c 共享扫描缓存 / 地图块数
-- WORLD.scan(类, 有效秒, tn, 闸门)：同一个世界、ttl 秒内扫过就直接拿（几处一起用一份，里武林自带怪轮询 1 秒 / 清自带怪 2 秒以前各扫一遍）；
-- 过期了要重扫先问 gate()（一帧一个名额），不让 = 返回 nil（这一帧先别做）。世界代号变了 / tn 倒退 = 过期
local SCAN = {}
WORLD.scans = SCAN
function WORLD.scan(cls, ttl, tn, gate)
    tn = tn or now()
    local c = SCAN[cls]
    if c and c.gen == WORLD.gen and tn >= c.at and tn - c.at < (ttl or 1.0) then return c.list end
    if gate and not gate() then return nil end
    local list = (G and G.findAll) and G.findAll(cls) or {}
    SCAN[cls] = { gen = WORLD.gen, at = tn, list = list }
    return list
end
function WORLD.scanForget(cls)
    if cls then SCAN[cls] = nil else for k in pairs(SCAN) do SCAN[k] = nil end end
end

-- 地图块数（12-01 里武林"用地图块数量"）：每 readSec 秒读一次 UWorld.Levels 的个数，变了 = 有新地块进来（或卸掉），记一个代号；
-- WORLD.streamDue 判断某项全图扫描该不该做。块数怎么读由调用方给（默认适配层 G.levelCount；里武林测试会换成假的）
local STREAM = { gen = 0, n = nil, at = -1e9, readAt = -1e9, changes = 0, ok = false }
WORLD.stream = STREAM
function WORLD.streamStep(tn, readSec, countFn)
    if tn >= STREAM.readAt and tn - STREAM.readAt < (readSec or 1.0) then return end
    STREAM.readAt = tn
    local n = (countFn or (G and G.levelCount) or function() return nil end)()
    STREAM.ok = n ~= nil
    if n and n ~= STREAM.n then
        if STREAM.n then STREAM.changes = STREAM.changes + 1 end
        STREAM.n, STREAM.gen, STREAM.at = n, STREAM.gen + 1, tn
    end
end
function WORLD.streamForget() STREAM.n, STREAM.readAt = nil, -1e9 end      -- 换世界：块数从头记
-- at = 上次做的时刻，seen = 上次做时的块数代号，oldSec = 原来的间隔；settle = 块数变了以后稳多久才扫，fallback = 兜底多久扫一次
-- 规则同里武林原来的（12-01 23:38 跑动实测）：至少隔 oldSec，并且块数变过才扫；站着块数不变就不扫，兜底 fallback 秒；读不到块数照原来的间隔
function WORLD.streamDue(at, seen, tn, oldSec, settle, fallback)
    at = at or -1e9
    if tn < at then return true end      -- 时钟倒退（换世界）
    if tn - at < oldSec then return false end
    if not STREAM.ok then return true end
    if seen ~= STREAM.gen and tn - STREAM.at >= (settle or 0.5) then return true end
    return tn - at >= (fallback or 30.0)
end

-- ---------------------------------------------------------------- 2d 报错去重限频
-- ERRLOG.new{ fmt = "!! 多人联机 %s -> %s（第 %d 次）", first = 5, every = 5, stopN = 30, canStop = fn, onStop = fn(where) }
--   :err(where, err) 记一次：同一条错前 first 次都写，之后每 every 秒写一次；同一条错连着 stopN 次（canStop() 为真时）回调 onStop 并清零
--   :tickBegin() / :tickEnd() 包住一拍：这一拍一次错都没有 → 连续计数清零（多人 netFrame 原来的 NFE.tick / same）
-- 字段 n / tick / same / msg / at 和多人原来的 NFE 一样（测试 / 日志照旧读得到）
ERRLOG = {}
function ERRLOG.new(o)
    local E = { n = 0, tick = 0, same = 0, msg = nil, at = 0,
                fmt = o.fmt or "!! %s -> %s（第 %d 次）", first = o.first or 5, every = o.every or 5,
                stopN = o.stopN, canStop = o.canStop, onStop = o.onStop, log = o.out or out }
    function E.err(where, err)
        local m = tostring(err)
        local t = os.time()
        E.n, E.tick = E.n + 1, E.tick + 1
        if m ~= E.msg then E.msg, E.same, E.at = m, 0, 0 end
        E.same = E.same + 1
        if E.same <= E.first or t - (E.at or 0) >= E.every then
            E.at = t
            E.log(E.fmt, tostring(where), m, E.same)
        end
        if E.stopN and E.same >= E.stopN and (not E.canStop or E.canStop()) then
            E.same, E.msg = 0, nil
            if E.onStop then E.onStop(where) end
        end
    end
    function E.tickBegin() E.tick = 0 end
    function E.tickEnd() if E.tick == 0 then E.same = 0 end end
    return E
end

-- ---------------------------------------------------------------- 2d 每帧循环
-- LOOP.start(名字, alive, fn, opt)：LoopInGameThreadAfterFrames(frames) 每帧调 fn()；
--   alive() 返回 false = 停（代数 / 开关由调用方自己判，同原来各处 `if not X.on or X.gen ~= gen`）；fn 返回 true = 停
--   opt.travel："stop"（默认）切图冻结中（ST.travel）就停 / "skip" 这一帧不做、接着跑 / "ignore" 不看
--   opt.err：给了就 pcall(fn)，出错调 opt.err(错)（出错不停）；不给 = 直接调（同原来不包 pcall 的几处）
--   opt.frames：隔几帧一次（默认 1）；opt.result：fn 返回 true = 停（默认不看 fn 的返回值，同原来几处直接调 frame()）
-- 没有 LoopInGameThreadAfterFrames 返回 false（调用方照原来的写日志）。LOOP.n[名字] = { 开过几次, 出过几次错 }
LOOP = { n = {} }
function LOOP.start(name, alive, fn, opt)
    opt = opt or {}
    if type(LoopInGameThreadAfterFrames) ~= "function" then return false end
    local c = LOOP.n[name]
    if not c then c = { starts = 0, errs = 0 }; LOOP.n[name] = c end
    c.starts = c.starts + 1
    local travel, onErr, dead = opt.travel or "stop", opt.err, false
    -- 这个接口只认 CancelDelayedAction(句柄)，回调返回 true 停不掉（12-25 躲猫猫日志：上一局停了的循环还每帧进来，
    -- 每次都把"在跑"的标记清掉，于是越开越多，一帧跑几百遍）。所以停过就记下，以后进来什么都不做
    LoopInGameThreadAfterFrames(opt.frames or 1, function()
        if dead then return true end
        if alive and not alive() then dead = true; return true end
        if ST.travel then
            if travel == "stop" then dead = true; return true end
            if travel == "skip" then return end
        end
        local r
        if onErr then
            local ok
            ok, r = pcall(fn)
            if not ok then c.errs = c.errs + 1; onErr(r); return end
        else
            r = fn()
        end
        if opt.result and r == true then dead = true; return true end
    end)
    return true
end

-- ---------------------------------------------------------------- 2d 玩法主循环分项计时
-- PROF.scope(前缀)：给玩法一个分项计时器（里武林 PERF 那套挪来，日志行还是玩法自己写）：
--   S.add(项, 毫秒) 记一项（≥ 0.5 ms 的同时进 [耗时] 慢帧统计的子项"前缀..项"）；S.run(项, fn, …) 计时跑一个函数
--   S.frame(毫秒) 记整帧；S.take(tn, 至少几秒) 到点了返回这一段的汇总并清零（第一次只记起点，返回 nil）
-- 汇总 = { dt, rows = { {项, 毫秒/秒}, … 大到小 }, mx = { {项, 最长毫秒}, … 大到小 }, measured, total, frames, maxFrame, slow }
local function profScope(prefix, slowMs)
    local S = { acc = {}, mx = {}, at = nil, total = 0, frames = 0, maxFrame = 0, slow = 0, SLOW_MS = slowMs or 16.0 }
    function S.add(k, d)
        if d >= 0.5 and PROF and PROF.note then PROF.note((prefix or "") .. k, d) end
        S.acc[k] = (S.acc[k] or 0) + d
        if d > (S.mx[k] or 0) then S.mx[k] = d end
    end
    function S.run(k, fn, ...)
        local c0 = os.clock()
        local r = table.pack(pcall(fn, ...))
        S.add(k, (os.clock() - c0) * 1000)
        if not r[1] then error(r[2], 0) end
        return table.unpack(r, 2, r.n)
    end
    function S.frame(ms)
        S.total, S.frames = S.total + ms, S.frames + 1
        if ms > S.maxFrame then S.maxFrame = ms end
        if ms >= S.SLOW_MS then S.slow = S.slow + 1 end
    end
    function S.take(tn, minSec)
        if not S.at then S.at = tn; return nil end
        local dt = tn - S.at
        if dt < (minSec or 30) then return nil end
        local rows, measured = {}, 0
        for k, v in pairs(S.acc) do measured = measured + v; rows[#rows + 1] = { k, v / dt } end
        table.sort(rows, function(a, b) return a[2] > b[2] end)
        local mx = {}
        for k, v in pairs(S.mx) do mx[#mx + 1] = { k, v } end
        table.sort(mx, function(a, b) return a[2] > b[2] end)
        local r = { dt = dt, rows = rows, mx = mx, measured = measured, total = S.total, frames = S.frames, maxFrame = S.maxFrame, slow = S.slow }
        S.acc, S.mx, S.at = {}, {}, tn
        S.total, S.frames, S.maxFrame, S.slow = 0, 0, 0, 0
        return r
    end
    return S
end
WORLDX = { profScope = profScope }
-- main.lua 在 PROF 有了以后调（PROF = FN.PROF 那里）
function WORLDX.profAttach(P)
    if type(P) == "table" and not P.scope then P.scope = profScope end
end
end
