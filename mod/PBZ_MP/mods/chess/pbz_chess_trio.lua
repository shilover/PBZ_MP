-- pbz_chess_trio.lua —— 自走棋「三阵对决」的规则：军费、三组布阵、锁定后换组、识破、胜负、电脑怎么摆（纯计算；docs/AUTOCHESS_SCOUT.md）
-- 棋子和它们的数值全用 pbz_chess_rules / units，这里不改。阵容 army = { [1–3 组] = { [1–9 格] = { id, star } } }，格 = (行 - 1) × 3 + 列，第 1 行靠前
-- Q = require("pbz_chess_trio")(R)
return function(R)
local Q = {
    PLAN = 60.0, SCOUT = 45.0, SHIFT = 1, CASTS = 2, LAST = 15.0, BOOST = 1.4,      -- 布阵 / 侦察几秒、锁定后最多几只换组、每局最多放几个技能（职业被动会加）、放完最后一个至少还剩几秒、识破加成
    ALL = 15, MIN = 1, MAX = 5, COLS = 3, CELLS = 9, BOSS_MAX = 1,      -- 三组最多几只（= 每组最多 × 3，另外没有总数限制，只看军费）、每组最少 / 最多几只、每组最多几只五费
    COUNT = { 8, 9, 9, 10, 10, 11, 11, 12, 12 },      -- 自动布阵上几只，随机挑一个
    MONEY = { [3] = { 22, 27, 32 }, [5] = { 20, 23, 26, 29, 32 } },    -- 几局制 → 每局军费
    GROUPS = { { "前阵", "Forwards" }, { "中锋", "Midfield" }, { "后卫", "Backs" } },
}

-- ---------------------------------------------------------------- 看阵容
function Q.empty() return { {}, {}, {} } end
function Q.copy(a) local t = Q.empty(); for g = 1, 3 do for k, u in pairs(a[g]) do t[g][k] = { id = u.id, star = u.star } end end return t end
function Q.each(a) local t = {}; for g = 1, 3 do for k = 1, Q.CELLS do if a[g][k] then t[#t + 1] = { g = g, k = k, u = a[g][k] } end end end return t end      -- 顺序固定
function Q.count(a) return #Q.each(a) end
function Q.find(a, id) for _, v in ipairs(Q.each(a)) do if v.u.id == id then return v.g, v.k, v.u end end end
function Q.spent(group) local n = 0; for _, u in pairs(group) do n = n + R.price(u) end return n end
function Q.cost(a) return Q.spent(a[1]) + Q.spent(a[2]) + Q.spent(a[3]) end
-- 羁绊按组算：两只第一档、三只第二档（现有的第二档要四只，一组人少够不着）
function Q.tally(group) local t = R.tally(group); for k, n in pairs(t) do if n >= 3 then t[k] = math.max(n, R.TIERS[2]) end end return t end
function Q.refund(a) local n = 0; for g = 1, 3 do n = n + (R.tierOf("hu", Q.tally(a[g])) or 0) end return n end      -- 江湖：这里没有金币，改成退还军费
function Q.money(base, a) return base + Q.refund(a) end
function Q.tops(a)      -- 花费最高的组（并列都算）
    local s, m, t = { Q.spent(a[1]), Q.spent(a[2]), Q.spent(a[3]) }, 0, {}
    for g = 1, 3 do m = math.max(m, s[g]) end
    for g = 1, 3 do t[g] = s[g] == m end
    return t
end
function Q.hit(a, g) return g ~= nil and Q.tops(a)[g] == true end
function Q.power(group)
    local tl, s = Q.tally(group), 0.0
    for k = 1, Q.CELLS do
        local u = group[k]
        if u then
            local d, t = R.coef(u, tl, 0, 5.0)
            local def = R.UNIT[u.id]
            s = s + ((def.worth or R.WORTH[def.cost]) / def.bal) ^ 2 * d / t
        end
    end
    return s
end
function Q.toBoard(group)      -- 三列的小棋盘 → 场地的六列棋盘（靠中间，差的半格由 ST.deploy 的 shift 补）
    local t = {}
    for k, u in pairs(group) do t[(k - 1) // Q.COLS * R.COLS + (k - 1) % Q.COLS + 2] = { id = u.id, star = u.star } end
    return t
end

-- ---------------------------------------------------------------- 改阵容。每个动作给一份新的，合不合规矩由 Q.check 说
function Q.put(a, id, g, k) local t = Q.copy(a); local og, ok = Q.find(t, id); if og then t[og][ok] = nil end; t[g][k] = { id = id, star = 1 }; return t end
function Q.drop(a, g, k) local t = Q.copy(a); t[g][k] = nil; return t end
function Q.move(a, g1, k1, g2, k2) local t = Q.copy(a); t[g1][k1], t[g2][k2] = t[g2][k2], t[g1][k1]; return t end
function Q.star(a, g, k) local t = Q.copy(a); local u = t[g][k]; if u then u.star = u.star >= R.MAXSTAR and 1 or u.star + 1 end return t end
function Q.full(a) for g = 1, 3 do if R.count(a[g]) < Q.MIN then return false end end return true end      -- 每组都有人了：能锁定
local function reserve(a, roster)      -- 空着的组最少还要多少军费
    local need, c, n = 0, {}, 0
    for g = 1, 3 do need = need + math.max(0, Q.MIN - R.count(a[g])) end
    for _, id in ipairs(roster) do if not Q.find(a, id) then c[#c + 1] = R.UNIT[id].cost end end
    table.sort(c)
    for i = 1, need do n = n + (c[i] or 0) end
    return n
end
-- 返回 true / false, 原因："full" 这组满了 / "boss" / "money" 超军费 / "save" 剩下的军费不够空着的组一组放一只 / "dup" / "id"
function Q.check(a, roster, base)
    local own, seen = {}, {}
    for _, id in ipairs(roster) do own[id] = true end
    for _, v in ipairs(Q.each(a)) do
        if not own[v.u.id] or not R.STAR[v.u.star] then return false, "id" end
        if seen[v.u.id] then return false, "dup" end
        seen[v.u.id] = true
    end
    for g = 1, 3 do
        local c = R.count(a[g])
        if c > Q.MAX then return false, "full" end
        if R.bosses(a[g]) > Q.BOSS_MAX then return false, "boss" end
    end
    local m, c = Q.money(base, a), Q.cost(a)
    if c > m then return false, "money" end
    if c + reserve(a, roster) > m then return false, "save" end
    return true
end
-- 从 a 到 b 有几只换了组（同组里换位置不算；两只跨组对调 = 两只）
function Q.shifted(a, b)
    local from, n = {}, 0
    for _, v in ipairs(Q.each(a)) do from[v.u.id] = v.g end
    for _, v in ipairs(Q.each(b)) do if from[v.u.id] and from[v.u.id] ~= v.g then n = n + 1 end end
    return n
end
-- 锁定后的改动行不行：还是那几只、星级不变、每组都有人，换组的不超过 max 只。原因多两个："new" 换了棋子 / 改了星级、"steps" 换组的太多
function Q.checkEdit(lock, a, roster, max)
    local had = {}
    for _, v in ipairs(Q.each(lock)) do had[v.u.id] = v.u.star end
    for _, v in ipairs(Q.each(a)) do if had[v.u.id] ~= v.u.star then return false, "new" end end
    if Q.count(a) ~= Q.count(lock) then return false, "new" end
    if not Q.full(a) then return false, "empty" end
    local ok, why = Q.check(a, roster, math.huge)      -- 不花钱：江湖凑不齐了也不追缴
    if not ok then return false, why end
    if Q.shifted(lock, a) > (max or Q.SHIFT) then return false, "steps" end
    return true
end

-- ---------------------------------------------------------------- 自动摆
local FRONT, REAR = { 2, 1, 3, 5, 4, 6, 8, 7, 9 }, { 8, 7, 9, 5, 4, 6, 2, 1, 3 }
function Q.seat(group, id)      -- 这一组里适合它站的空格
    local j = R.UNIT[id].job
    for _, k in ipairs((j == "she" or j == "fang") and REAR or FRONT) do if not group[k] then return k end end
end
local function value(u) return R.WORTH[R.UNIT[u.id].cost] * R.STAR[u.star] end
local function shuffle(t, rnd) for i = #t, 2, -1 do local j = math.floor(rnd() * i) + 1; t[i], t[j] = t[j], t[i] end return t end
local function split(rnd, n)      -- n 只分三组，每组 1–5 只，多的在前；一半的时候往一两组偏
    local t, w = { 1, 1, 1 }, rnd() < 0.5 and { 3, 2, 1 } or { 1, 1, 1 }
    for _ = 1, n - 3 do
        local sum = 0
        for g = 1, 3 do sum = sum + (t[g] < Q.MAX and w[g] or 0) end
        local x = rnd() * sum
        for g = 1, 3 do if t[g] < Q.MAX then x = x - w[g]; if x < 0 or g == 3 then t[g] = t[g] + 1; break end end end
    end
    table.sort(t, function(a, b) return a > b end)
    return t
end
local function one(rnd, roster, base, n)      -- 随便摆一套花得差不多光的；n = 上几只
    n = math.min(n or Q.COUNT[1 + math.floor(rnd() * #Q.COUNT)], Q.ALL, #roster)
    local ids, sum
    for try = 1, 30 do
        local r = shuffle({ table.unpack(roster) }, rnd)
        ids, sum = {}, 0
        for i = 1, n do ids[i] = r[i]; sum = sum + R.UNIT[r[i]].cost end
        if sum <= base then break end
        ids = nil
    end
    if not ids then      -- 都超了：从便宜的拿起，拿到买不起为止
        local r = { table.unpack(roster) }
        table.sort(r, function(x, y) local a, b = R.UNIT[x].cost, R.UNIT[y].cost; return a < b or a == b and x < y end)
        ids, sum = {}, 0
        for i = 1, n do local c = R.UNIT[r[i]].cost; if sum + c > base then break end; ids[i] = r[i]; sum = sum + c end
        n = #ids
    end
    local us, order = {}, {}
    for i, id in ipairs(ids) do us[i] = { id = id, star = 1 }; order[i] = i end
    for _, i in ipairs(shuffle(order, rnd)) do local up = R.UNIT[us[i].id].cost * (R.MERGE - 1); if sum + up <= base then us[i].star = 2; sum = sum + up end end
    if rnd() < 0.6 then for _, u in ipairs(us) do u.w = value(u) + rnd() * 0.8 end; table.sort(us, function(x, y) return x.w > y.w end) end      -- 六成的时候把强的堆在一起
    local a, gs = Q.empty(), shuffle({ 1, 2, 3 }, rnd)
    local shape, cap = split(rnd, n), {}
    for i, g in ipairs(rnd() < 0.7 and gs or shuffle({ 1, 2, 3 }, rnd)) do cap[g] = shape[i] end      -- 七成的时候强的那组人也多
    for pass = 1, 2 do      -- 五费先分开放
        for _, u in ipairs(us) do
            local boss = R.UNIT[u.id].cost >= R.BOSS
            if boss == (pass == 1) then
                for _, g in ipairs(gs) do
                    if R.count(a[g]) < cap[g] and not (boss and R.bosses(a[g]) >= Q.BOSS_MAX) then a[g][Q.seat(a[g], u.id)] = { id = u.id, star = u.star }; break end
                end
            end
        end
    end
    return a
end
function Q.gen(rnd, roster, base, k, n)      -- 摆 k 套挑最强的
    local best, top
    for _ = 1, 20 do
        for _ = 1, k or 1 do
            local a = one(rnd, roster, base, n)
            local p = (k or 1) > 1 and Q.power(a[1]) + Q.power(a[2]) + Q.power(a[3]) or 0
            if Q.full(a) and (not best or p > top) then best, top = a, p end
        end
        if best then break end
    end
    return best
end
function Q.fill(a, roster, base)      -- 时间到了还有空着的组：在军费内挑贵的往人少的组里补，补到买不起
    a = Q.copy(a)
    for _ = 1, Q.ALL do
        local pick
        local g = 1      -- 先补人最少的那组
        for x = 2, 3 do if R.count(a[x]) < R.count(a[g]) then g = x end end
        for _, id in ipairs(R.count(a[g]) < Q.MAX and roster or {}) do
            if not Q.find(a, id) and (not pick or R.UNIT[id].cost > pick[4]) then
                local t = Q.put(a, id, g, Q.seat(a[g], id))
                if Q.check(t, roster, base) then pick = { t, g, id, R.UNIT[id].cost } end
            end
        end
        if not pick then break end
        a = pick[1]
    end
    return a
end

-- ---------------------------------------------------------------- 胜负
local function odds(pa, pb) return pa * pa / math.max(1e-9, pa * pa + pb * pb) end
function Q.chance(a, b, ga, gb)      -- 按战力估一局赢面；ga / gb = 各自识破中了哪组
    local q = {}
    for g = 1, 3 do q[g] = odds((a.p and a.p[g] or Q.power(a[g])) * (ga == g and Q.BOOST or 1), (b.p and b.p[g] or Q.power(b[g])) * (gb == g and Q.BOOST or 1)) end
    return q[1] * q[2] + q[1] * q[3] + q[2] * q[3] - 2 * q[1] * q[2] * q[3]
end
-- 一组：剩余生命比例高的赢；一样就花费少的赢，再一样算平
function Q.groupWin(ra, rb, ca, cb)
    if math.abs(ra - rb) >= 0.005 then return ra > rb and "a" or "b" end
    if ca ~= cb then return ca < cb and "a" or "b" end
    return "draw"
end
-- 一局：res = { { win, ra, rb }, … }（打过的组）。先看赢几组，再看剩余生命合计、花费、抽签：一定有一个赢家，两台机器算出来一样
function Q.verdict(res, ca, cb, seed)
    local n, r = { a = 0, b = 0, draw = 0 }, 0.0
    for _, v in ipairs(res) do n[v.win] = n[v.win] + 1; r = r + (v.ra - v.rb) end
    if n.a ~= n.b then return n.a > n.b and "a" or "b", "groups" end
    if math.abs(r) >= 0.005 then return r > 0 and "a" or "b", "life" end
    if ca ~= cb then return ca < cb and "a" or "b", "cost" end
    return R.lcg(seed)() < 0.5 and "a" or "b", "coin"
end
function Q.decided(res) local n = { a = 0, b = 0, draw = 0 }; for _, v in ipairs(res) do n[v.win] = n[v.win] + 1 end return n.a >= 2 or n.b >= 2 or #res >= 3 end

-- ---------------------------------------------------------------- 电脑：照探到的猜一组、改几步。seen = { { ask = 函数(阵容) → 答案, key = 答案 }, … }
function Q.think(rnd, my, roster, base, foeRoster, seen, n, call, rest, max)      -- max = 最多几只换组；call = false：不玩识破；rest = 歇一口气（一次算完要 0.1 秒，分几拍算）
    local pool, fit = {}, {}
    for i = 1, n or 70 do      -- 对手可能怎么摆
        local a = Q.gen(rnd, foeRoster, base, 2)
        a.p, a.top = { Q.power(a[1]), Q.power(a[2]), Q.power(a[3]) }, Q.tops(a)
        pool[i] = a
        local ok = true
        for _, s in ipairs(seen) do if s.ask(a) ~= s.key then ok = false; break end end
        if ok then fit[#fit + 1] = a end
        if rest and i % 8 == 0 then rest() end
    end
    if #fit == 0 then fit = pool end
    local guess, top = 1, -1
    for g = 1, 3 do local c = rnd() * 0.5; for _, a in ipairs(fit) do if a.top[g] then c = c + 1 end end; if c > top then guess, top = g, c end end
    local best, score = my, -1
    for i = 0, 40 do
        local t = my
        for _ = 1, i == 0 and 0 or 1 + math.floor(rnd() * (max or Q.SHIFT)) do
            local all = Q.each(t)
            local v, w, c = all[1 + math.floor(rnd() * #all)], all[1 + math.floor(rnd() * #all)], nil
            if v.g ~= w.g then      -- 跨组对调，或挪到那组的空格
                if rnd() < 0.5 then c = Q.move(t, v.g, v.k, w.g, w.k) else c = Q.move(t, v.g, v.k, w.g, Q.seat(t[w.g], v.u.id)) end
            end
            if c and Q.checkEdit(my, c, roster, max) then t = c end
        end
        local s = 0.0
        local a = { p = { Q.power(t[1]), Q.power(t[2]), Q.power(t[3]) } }
        for _, b in ipairs(fit) do s = s + Q.chance(a, b, call ~= false and b.top[guess] and guess or nil) end
        if s > score then best, score = t, s end
        if rest and i % 8 == 0 then rest() end
    end
    return best, guess, #fit
end
return Q
end
