-- pbz_lion_rules.lua —— 舞狮对决的数值和纯计算（不碰游戏）
return function()
local R = {
    MEN = 4,                    -- 最多几个人上场（多出来的观战）
    UP_MAX = 15.0,              -- 上桩最多等多久；还没上去的算落桩
    SET_SEC = 3.0,              -- 都上桩后的倒数
    LIMITS = { 60, 90, 120, 180 }, LIMIT = 90,      -- 一回合多久进入决胜（一击落桩）
    SUDDEN_SEC = 60.0,          -- 决胜还分不出来：平局重来
    TIE = 0.6,                  -- 几乎同时落桩算平局
    GLOAT = 2.5,                -- 分出胜负后赢的人在桩上再站多久
    RES_SEC = 8.0, OVER_SEC = 9.0,
    BALS = { 5, 8, 10, 12, 15 }, BAL = 10,      -- 平衡：能挨几下（默认 10 是用户 12-28 定的）
    WINS = { 1, 2, 3, 5 }, WIN = 2,   -- 先胜几回合
    HIT = 1, HIT_BIG = 2,       -- 普通火球 / 采青后的大火球扣多少
    LAST = 1, LAST_ADD = 1,     -- 绝境：喷的人只剩这么多格时，他的火多扣几格（用户 12-28 要的翻盘机制）
    HIT_GAP = 2.0,              -- 保护：扣过一次后多久内不再扣，自己一喷火就没了（用户 12-28）。挨一口要晃 1–2 秒，不留空档的话连点 3 秒就能把人打空（双开实测）
    -- 木桩：六角排，间距要在 350 以内（游戏里走一步能到多远），翻越能到 500
    STEP = 285.0, JIT = 28.0, RADIUS = 900.0, TOP = 290.0, TOP_JIT = 45.0, TALL = 500.0,
    START_R = 800.0,            -- 开局站的桩离中心多远
}
local function rng(seed)      -- 每台算出来都一样
    local x = (math.floor(seed) * 7919 + 104729) % 2147483647
    if x <= 0 then x = 1 end
    return function() x = (x * 48271) % 2147483647; return x / 2147483647 end
end
R.rng = rng
function R.layout(seed)      -- { { id, x, y, top, yaw } }，相对场地中心；中心的先立
    local f, t = rng(seed), {}
    local n = math.ceil(R.RADIUS / (R.STEP * 0.866)) + 1
    for row = -n, n do for col = -n, n do
        local x, y = col * R.STEP + (row % 2) * R.STEP / 2, row * R.STEP * 0.866
        local jx, jy, jt, yaw = (f() * 2 - 1) * R.JIT, (f() * 2 - 1) * R.JIT, (f() * 2 - 1) * R.TOP_JIT, f() * 360
        if x * x + y * y <= R.RADIUS * R.RADIUS then
            t[#t + 1] = { x = math.floor(x + jx + 0.5), y = math.floor(y + jy + 0.5), top = math.floor(R.TOP + jt + 0.5), yaw = math.floor(yaw) }
        end
    end end
    table.sort(t, function(a, b) local p, q = a.x * a.x + a.y * a.y, b.x * b.x + b.y * b.y; if p ~= q then return p < q end; return a.x < b.x end)
    for i, o in ipairs(t) do o.id = i end
    return t
end
function R.starts(list, pids, seed)      -- { [编号] = 桩 }：围着场地均匀站开
    local got, used, turn = {}, {}, rng(seed + 17)() * 2 * math.pi
    for i, pid in ipairs(pids) do
        local an = turn + (i - 1) / #pids * 2 * math.pi
        local x, y, best, bd = math.cos(an) * R.START_R, math.sin(an) * R.START_R, nil, nil
        for _, o in ipairs(list) do
            local d = (o.x - x) ^ 2 + (o.y - y) ^ 2
            if not used[o.id] and (not bd or d < bd) then best, bd = o, d end
        end
        if best then used[best.id] = true; got[pid] = best end
    end
    return got
end
function R.nearest(list, x, y, max)
    local best, bd
    for _, o in ipairs(list) do local d = (o.x - x) ^ 2 + (o.y - y) ^ 2; if not bd or d < bd then best, bd = o, d end end
    return best and bd <= max * max and best or nil
end
function R.last(bal, sudden) return not sudden and bal ~= nil and bal > 0 and bal <= R.LAST end      -- 绝境了没有；决胜时人人 1 格，不算
function R.hit(bal, big, sudden, last) return sudden and 0 or math.max(0, bal - (big and R.HIT_BIG or R.HIT) - (last and R.LAST_ADD or 0)) end
function R.ranking(men)      -- 胜场多的在前，一样按编号
    local t = {}
    for pid, m in pairs(men) do t[#t + 1] = { pid = pid, wins = m.wins or 0 } end
    table.sort(t, function(a, b) if a.wins ~= b.wins then return a.wins > b.wins end; return a.pid < b.pid end)
    return t
end
function R.champion(men, need) for _, x in ipairs(R.ranking(men)) do if x.wins >= need then return x.pid end end end
return R
end
