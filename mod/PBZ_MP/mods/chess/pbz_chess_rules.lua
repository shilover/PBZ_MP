-- pbz_chess_rules.lua —— 自走棋的棋子表、羁绊、经济、商店、伤害系数（纯计算，不碰引擎；docs/AUTOCHESS.md，tests/test_chess1228.py）
-- 数值都是拟的，等试玩后调；要调只改这里。R = require("pbz_chess_rules")()
return function(units)
local R = {
    ROUNDS = 10, PREP = 60.0, FIGHT = 40.0, RAGE = 20.0, RAGE_X = 3.0, RAGE2 = 30.0, RAGE2_X = 6.0,      -- 打满 RAGE 秒还没完，双方伤害 × RAGE_X
    HP = 50, BENCH = 6, SHOP = 5, ROWS = 3, COLS = 6, MAXPOP = 6, COSTS = 5,
    GOLD0 = 3, INCOME = { 3, 4, 5, 6, 7, 8, 9, 10, 10 }, XP = 2, REROLL = 2, XP_COST = 4, XP_GAIN = 4,      -- INCOME[n] = 第 n+1 回合发多少
    XP_AT = { 0, 2, 6, 12, 20, 32 },                              -- 累计经验到多少 = 几人口
    ODDS = { { 100, 0, 0, 0, 0 }, { 75, 25, 0, 0, 0 }, { 55, 35, 10, 0, 0 }, { 40, 35, 20, 5, 0 }, { 26, 32, 27, 13, 2 }, { 16, 25, 31, 20, 8 } },      -- 人口 → 1–5 费的概率
    POOL = { 14, 12, 10, 9, 8 },                                  -- 每种几张
    STAR = { 1.0, 1.8 }, MERGE = 3, MAXSTAR = 2, SKILL2 = 1.5,
    BASE_LOSS = { { 3, 2 }, { 6, 4 }, { 99, 7 } }, PER_LEFT = 1.5,      -- 输了扣：到第几回合为止的底数 + 对方每剩一只（四舍五入）
    BOSS = 5, BOSS_MAX = 1,                                       -- 几费算大 Boss、同时最多上几只
    WORTH = { 1.0, 1.25, 1.5, 1.8, 2.15 },                        -- 各费 1 星调平后的强度（带着自己的特点一起算）
}
-- 平衡：造成 × bal、承受 ÷ bal。RAW = 把原版强弱拉平（进游戏跑 pairs 量，特点关着）；BODY = 特点值多少就从身板里扣多少（tools/chess/sim.py 算）
R.RAW = { disciple = 0.30, hound = 0.75, thug = 2.35, shield = 0.94, dart = 1.99, twinaxe = 0.65, pengmeng = 0.63, rentuzi = 1.18, sword = 0.84, spear = 0.96, captain = 0.70, ci = 1.32, twin = 0.38, nvtan = 2.08, hufa = 0.69, dashi = 0.80, doll = 0.35, yang = 1.88, yin = 1.34, umbrella = 0.42, genv = 1.62, qinnv = 0.65, cannon = 0.87, golden = 0.76, yuzan = 0.45, drown = 1.33, river = 1.91, fisher = 2.00, netter = 1.69, diver = 0.43, youlong = 0.33, ghost = 1.04, white = 0.38, lei = 2.61, duanchang = 0.31, gouhun = 0.35, kid = 1.30, elder = 3.00, scholar = 1.53, giant = 0.57, doctor = 0.88, xiaoxue = 0.33, xie = 0.30, bomb = 1.08, bandit = 1.10, bow = 1.55, ice = 2.02, dog = 1.50, crossbow = 3.00, xiaokui = 0.31 }
-- 原版就不爱出手的（12-29 量的）：出手只有同费的几成；不硬拉伤害，靠特点和身板补
R.SOFT = { qinnv = 0.8 }      -- 远程群攻 + 开场无敌，所以很脆：只多挨伤害，不减输出（12-29 用户）
R.LAZY = { fisher = 0.10, kid = 0.62, elder = 0.40, dog = 0.10, crossbow = 0.71 }
R.BODY = { thug = 0.95, shield = 0.88, dart = 0.86, twinaxe = 1.06, pengmeng = 0.94, rentuzi = 0.97, sword = 1.00, spear = 0.67, captain = 0.87, ci = 0.83, twin = 0.96, nvtan = 0.89, hufa = 1.08, dashi = 0.55, doll = 0.70, yang = 0.95, yin = 1.06, umbrella = 0.83, genv = 0.90, qinnv = 1.00, cannon = 0.88, golden = 0.99, yuzan = 1.30, drown = 0.79, river = 0.92, fisher = 1.60, netter = 0.98, diver = 1.11, youlong = 0.92, ghost = 1.05, white = 1.00, lei = 0.89, duanchang = 0.97, gouhun = 1.21, kid = 0.96, elder = 1.60, scholar = 0.91, giant = 0.66, doctor = 0.97, xiaoxue = 0.92, xie = 1.13, bomb = 1.03, bandit = 1.14, bow = 0.93, ice = 1.13, dog = 0.55, crossbow = 1.27, xiaokui = 1.17 }
local GAL = "/Game/PBZContent/UI/InGame/Literature/Gallery/T_BP_Monster_"
local function U(id, name, en, short, cost, origin, job, path, sk)
    local bp = path:match("([^/]+)$")
    return { id = id, name = name, en = en, short = short, cost = cost, origin = origin, job = job, sk = sk, icon = GAL .. bp:gsub("^BP_Monster_", "") .. "_w", path = path .. "." .. bp .. "_C" }
end
local extra
R.LIST, extra = (units or require("pbz_chess_units"))(U)
R.UNIT = {}
for _, l in ipairs({ R.LIST, extra }) do for _, u in ipairs(l) do R.UNIT[u.id] = u end end
R.UNIT.hound.sub, R.UNIT.hound.worth = true, 0.55
R.UNIT.disciple.sub, R.UNIT.disciple.worth = true, 0.35
-- 原版自带打不死 / 自己召怪的，上场时摘掉（12-29）
R.STRIP = {
    kid = { why = "锁血", ge = "/PBZCombatAsset/ActorData/Mobs/023_Vessel_Child/GameplayEffects/GE_Vessel_Child_LockHealth.GE_Vessel_Child_LockHealth_C" },
    qinnv = { why = "无敌", ga = "GA_QinNv_Passive" },
    dog = { why = "召狗", clear = "GA_DogTamer_Skill_01" },      -- 原版自己放的狗不归自走棋管
    giant = { why = "召怪", ga = "SummonPassive_Vessel_Giant" },
}
function R.setBal() for id, u in pairs(R.UNIT) do u.bal = (R.RAW[id] or 1.0) * (R.BODY[id] or 1.0) end end
R.setBal()
-- 羁绊：同一羁绊不同的棋子满 2 / 4 只各一档。who = "all" 全队 / "own" 带这个羁绊的；v = 两档的数值
R.TIERS = { 2, 4 }
R.TRAITS = {
    { id = "shan", name = "山野", en = "Wilds",       kind = "origin", v = { 0.10, 0.18 }, tip = "每倒下一名同伴，全队伤害 +%d%%", tipEn = "Team damage +%d%% per fallen ally" },
    { id = "zhen", name = "剑阵", en = "Sword Array", kind = "origin", v = { 0.08, 0.18 }, tip = "全队伤害 +%d%%", tipEn = "Team damage +%d%%" },
    { id = "ou",   name = "人偶", en = "Puppets",     kind = "origin", v = { 0.15, 0.28 }, tip = "人偶受到的伤害 -%d%%", tipEn = "Puppets take %d%% less damage" },
    { id = "shui", name = "水行", en = "Blackwater",  kind = "origin", v = { 0.04, 0.07 }, every = 5.0, tip = "水行每 5 秒回复 %d%% 生命", tipEn = "Blackwater heal %d%% every 5s" },
    { id = "gui",  name = "鬼差", en = "Bailiffs",    kind = "origin", v = { 0.08, 0.17 }, tip = "全队受到的伤害 -%d%%", tipEn = "The team takes %d%% less damage" },
    { id = "cun",  name = "怪村", en = "Village",     kind = "origin", v = { 0.20, 0.45 }, tip = "全队攒气快 %d%%", tipEn = "The team gains energy %d%% faster" },
    { id = "hu",   name = "江湖", en = "Drifters",    kind = "origin", v = { 1, 2 }, plain = true, tip = "每回合多得 %d 枚金币", tipEn = "+%d gold each round" },
    { id = "jian", name = "剑客", en = "Swordsmen",   kind = "job", v = { 0.15, 0.30 }, tip = "剑客伤害 +%d%%", tipEn = "Swordsmen damage +%d%%" },
    { id = "wei",  name = "前卫", en = "Vanguard",    kind = "job", v = { 0.18, 0.32 }, tip = "前卫受到的伤害 -%d%%", tipEn = "Vanguards take %d%% less damage" },
    { id = "she",  name = "射手", en = "Marksmen",    kind = "job", v = { 0.25, 0.50 }, upto = 12.0, tip = "开战 12 秒内射手伤害 +%d%%", tipEn = "Marksmen damage +%d%% for 12s" },
    { id = "ci",   name = "刺客", en = "Assassins",   kind = "job", v = { 0.25, 0.50 }, tip = "刺客对残血一半以下的对手伤害 +%d%%", tipEn = "Assassins +%d%% damage to foes below half life" },
    { id = "fang", name = "方士", en = "Mystics",     kind = "job", v = { 0.20, 0.45 }, tip = "方士的回复和加成效果 +%d%%", tipEn = "Mystics' healing and boosts +%d%%" },
}
R.TRAIT = {}
for _, t in ipairs(R.TRAITS) do R.TRAIT[t.id] = t end
function R.tier(n) return n >= R.TIERS[2] and 2 or n >= R.TIERS[1] and 1 or 0 end      -- 几只 → 第几档
function R.tierOf(id, tally) local k = R.tier(tally[id] or 0); return k > 0 and R.TRAIT[id].v[k] or nil end
function R.traitTip(t, k, en) local v = t.v[math.max(1, k)]; return string.format(en and t.tipEn or t.tip, t.plain and v or math.floor(v * 100 + 0.5)) end

-- ---------------------------------------------------------------- 棋盘
-- 格号 = (行 - 1) × 6 + 列，第 1 行最靠前（挨着对手）
R.CELLS = R.ROWS * R.COLS
function R.rowCol(c) return (c - 1) // R.COLS + 1, (c - 1) % R.COLS + 1 end
function R.pop(xp)
    local n = 1
    for i, v in ipairs(R.XP_AT) do if xp >= v then n = i end end
    return n
end
function R.nextXp(xp) return R.XP_AT[R.pop(xp) + 1] end      -- nil = 满了
function R.count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end
function R.copies(u) return R.MERGE ^ (u.star - 1) // 1 | 0 end
function R.price(u) return R.UNIT[u.id].cost * R.copies(u) end
-- 生效的羁绊：{ 羁绊 id = 几只不同的棋子 }
function R.tally(units)
    local seen, n = {}, {}
    for _, u in pairs(units) do
        if not seen[u.id] then
            seen[u.id] = true
            local d = R.UNIT[u.id]
            n[d.origin], n[d.job] = (n[d.origin] or 0) + 1, (n[d.job] or 0) + 1
        end
    end
    return n
end
-- 一只棋子此刻的系数：造成 ×、承受 ×（星级、调平、羁绊；自己特点那份在 pbz_chess_skill 的 K.coef）。tally = 开战时的羁绊（倒下不减），dead = 自己这边倒了几只，sec = 开战多久，foeLow = 最近的对手残血一半以下
function R.coef(u, tally, dead, sec, foeLow)
    local d = R.UNIT[u.id]
    local s = R.STAR[u.star] * d.bal
    local dealt, taken = s, 1.0 / s / (R.SOFT[u.id] or 1.0)
    local add = 1.0 + (R.tierOf("shan", tally) or 0) * dead + (R.tierOf("zhen", tally) or 0)
    if d.job == "jian" then add = add + (R.tierOf("jian", tally) or 0) end
    if d.job == "she" and sec < R.TRAIT.she.upto then add = add + (R.tierOf("she", tally) or 0) end
    if d.job == "ci" and foeLow then add = add + (R.tierOf("ci", tally) or 0) end
    taken = taken * (1.0 - (R.tierOf("gui", tally) or 0))
    if d.origin == "ou" then taken = taken * (1.0 - (R.tierOf("ou", tally) or 0)) end
    if d.job == "wei" then taken = taken * (1.0 - (R.tierOf("wei", tally) or 0)) end
    dealt = dealt * add
    if sec >= R.RAGE2 then dealt = dealt * R.RAGE2_X elseif sec >= R.RAGE then dealt = dealt * R.RAGE_X end
    return dealt, taken
end
-- 每隔几秒回多少（比例）；没有 = nil
function R.heal(u, tally)
    local v = R.UNIT[u.id].origin == "shui" and R.tierOf("shui", tally)
    if v then return v, R.TRAIT.shui.every end
end

-- ---------------------------------------------------------------- 编队：每局带哪 16 只，商店只刷这些
R.SLOTS = { 5, 4, 3, 2, 2 }      -- 1–5 费各带几只
R.KIN_MAX = 5                    -- 同一阵营最多几只
R.STARTER = { "thug", "shield", "sword", "spear", "doll", "dart", "captain", "umbrella", "river", "twin", "cannon", "netter", "pengmeng", "youlong", "dashi", "rentuzi" }
function R.rosterFor(ids)      -- 数一数：各费几只、各阵营几只
    local c, o = { 0, 0, 0, 0, 0 }, {}
    for _, id in ipairs(ids) do local u = R.UNIT[id]; c[u.cost] = c[u.cost] + 1; o[u.origin] = (o[u.origin] or 0) + 1 end
    return c, o
end
-- 编队合不合规矩：true / false, 哪一条（"cost" 名额不对 / "kin" 同阵营太多 / "dup" 重复 / "lock" 没解锁 / "id" 不认识）
function R.rosterOk(ids, owned)
    local seen = {}
    for _, id in ipairs(ids) do
        local u = R.UNIT[id]
        if not u or u.sub then return false, "id", id end
        if seen[id] then return false, "dup", id end
        if owned and not owned[id] then return false, "lock", id end
        seen[id] = true
    end
    local c, o = R.rosterFor(ids)
    for k = 1, R.COSTS do if c[k] ~= R.SLOTS[k] then return false, "cost", k end end
    for k, n in pairs(o) do if n > R.KIN_MAX then return false, "kin", k end end
    return true
end

function R.needs(ids)      -- 这些棋子要读哪些蓝图：带上会召出来的
    local t, seen = {}, {}
    local function add(id) if R.UNIT[id] and not seen[id] then seen[id] = true; t[#t + 1] = id; for _, f in ipairs(R.UNIT[id].sk and R.UNIT[id].sk.fx or {}) do if f[1] == "summon" then add(f[2]) end end end end
    for _, id in ipairs(ids) do add(id) end
    return t
end
function R.crowd(boards)      -- 别人场上各有几张（撞车用）
    local t = {}
    for _, b in ipairs(boards) do for _, u in pairs(b) do t[u.id] = (t[u.id] or 0) + R.copies(u) end end
    return t
end

-- ---------------------------------------------------------------- 一名玩家的家当
local uid = 0
function R.new(rnd, roster)
    local P = { roster = roster or R.STARTER, taken = {}, gold = R.GOLD0, xp = 0, hp = R.HP, bench = {}, board = {}, shop = {}, lock = false, pool = {}, rnd = rnd or math.random }
    for _, id in ipairs(P.roster) do P.pool[id] = R.POOL[R.UNIT[id].cost] end
    R.roll(P)
    return P
end
local function giveBack(P, id, n) P.pool[id] = P.pool[id] + n end
-- 撞车：别人场上、备战席里有几张，自己刷到它的机会就少几张（taken，联机时由 N 填；至少留 1 张）
function R.leftOf(P, id) local n = P.pool[id] or 0; return n > 0 and math.max(1, n - (P.taken[id] or 0)) or 0 end
local function drawOne(P)
    local odds, w, sum, left = R.ODDS[R.pop(P.xp)], {}, 0.0, { 0, 0, 0, 0, 0 }
    for _, id in ipairs(P.roster) do local c = R.UNIT[id].cost; left[c] = left[c] + R.leftOf(P, id) end
    for cost = 1, R.COSTS do w[cost] = left[cost] > 0 and odds[cost] or 0; sum = sum + w[cost] end      -- 这一费抽空了就不算它的概率
    if sum <= 0 then return nil end
    local x, cost = P.rnd() * sum, nil
    for c = 1, #w do if w[c] > 0 then cost = c; if x < w[c] then break end x = x - w[c] end end
    x = P.rnd() * left[cost]
    local pick = nil
    for _, id in ipairs(P.roster) do
        local k = R.UNIT[id].cost == cost and R.leftOf(P, id) or 0
        if k > 0 then pick = id; if x < k then break end x = x - k end
    end
    P.pool[pick] = P.pool[pick] - 1
    return pick
end
function R.roll(P)      -- 换一批；挂在店里的也占卡池，换掉才还回去
    for i = 1, R.SHOP do if P.shop[i] then giveBack(P, P.shop[i], 1); P.shop[i] = nil end end
    for i = 1, R.SHOP do P.shop[i] = drawOne(P) end
end
function R.reroll(P)
    if P.gold < R.REROLL then return false, "gold" end
    P.gold = P.gold - R.REROLL
    P.lock = false
    R.roll(P)
    return true
end
function R.buyXp(P)
    if not R.nextXp(P.xp) then return false, "max" end
    if P.gold < R.XP_COST then return false, "gold" end
    P.gold, P.xp = P.gold - R.XP_COST, P.xp + R.XP_GAIN
    return true
end
local function freeBench(P) for i = 1, R.BENCH do if not P.bench[i] then return i end end end
local function same(P, id, star)      -- 场上的排前面：合成后留在场上那格
    local t = {}
    for _, where in ipairs({ "board", "bench" }) do
        for c = 1, where == "board" and R.CELLS or R.BENCH do
            local u = P[where][c]
            if u and u.id == id and u.star == star then t[#t + 1] = { where, c } end
        end
    end
    return t
end
-- 返回 true, 升到几星（没合成 = nil）
function R.buy(P, i)
    local id = P.shop[i]
    if not id then return false, "empty" end
    local cost = R.UNIT[id].cost
    if P.gold < cost then return false, "gold" end
    local got, slot = same(P, id, 1), freeBench(P)
    if #got < R.MERGE - 1 and not slot then return false, "bench" end      -- 席满了，正好凑成一只的照样能买
    P.gold, P.shop[i] = P.gold - cost, nil
    if #got >= R.MERGE - 1 then
        for k = 2, R.MERGE - 1 do P[got[k][1]][got[k][2]] = nil end
        P[got[1][1]][got[1][2]].star = 2
        return true, 2
    end
    uid = uid + 1
    P.bench[slot] = { id = id, star = 1, uid = uid }
    return true
end
function R.bosses(b) local n = 0; for _, u in pairs(b) do if R.UNIT[u.id].cost >= R.BOSS then n = n + 1 end end return n end
-- 从一处搬到另一处（"bench" / "board", 第几格），有棋子就对换
function R.move(P, fw, fc, tw, tc)
    local a, b = P[fw][fc], P[tw][tc]
    if not a then return false, "empty" end
    if fw == tw and fc == tc then return true end
    if tc < 1 or tc > (tw == "board" and R.CELLS or R.BENCH) then return false, "cell" end
    if tw == "board" and fw == "bench" and not b and R.count(P.board) >= R.pop(P.xp) then return false, "pop" end
    if tw ~= fw then      -- 大 Boss 只能上一只（换下来的不算）
        local up, down = tw == "board" and a or b, tw == "board" and b or a
        if up and R.UNIT[up.id].cost >= R.BOSS and R.bosses(P.board) - (down and R.UNIT[down.id].cost >= R.BOSS and 1 or 0) >= R.BOSS_MAX then return false, "boss" end
    end
    P[fw][fc], P[tw][tc] = b, a
    return true
end
function R.sell(P, where, c)
    local u = P[where][c]
    if not u then return false, "empty" end
    P[where][c] = nil
    P.gold = P.gold + R.price(u)
    giveBack(P, u.id, R.copies(u))
    return true, R.price(u)
end
-- 时间到了还有空位：备战席的按星级、费用补上去，近战往前、射手往后。返回补了几只
R.FRONT, R.REAR = { 3, 4, 2, 5, 1, 6, 9, 10, 8, 11, 7, 12, 15, 16, 14, 17, 13, 18 }, { 15, 16, 14, 17, 13, 18, 9, 10, 8, 11, 7, 12, 3, 4, 2, 5, 1, 6 }
function R.fill(P)
    local n = 0
    while R.count(P.board) < R.pop(P.xp) do
        local best
        for i = 1, R.BENCH do
            local u = P.bench[i]
            local v = u and R.price(u) * 10 - i
            if u and (not best or v > best[2]) and not (R.UNIT[u.id].cost >= R.BOSS and R.bosses(P.board) >= R.BOSS_MAX) then best = { i, v } end
        end
        if not best then break end
        local u = P.bench[best[1]]
        for _, c in ipairs(R.cellsFor(u.id)) do if not P.board[c] then P.board[c], P.bench[best[1]] = u, nil; break end end
        n = n + 1
    end
    return n
end
-- 按阵型一键布阵：想要的先上、站到指定的格子，剩下的位置留给原来在场上的，再从席上补
function R.arrange(P, plan)
    local all, new, used, n, cap = {}, {}, {}, 0, R.pop(P.xp)
    for c = 1, R.CELLS do if P.board[c] then all[#all + 1] = { u = P.board[c], c = c } end end
    local rest = {}
    for i = 1, R.BENCH do if P.bench[i] then rest[#rest + 1] = { u = P.bench[i] } end end
    table.sort(rest, function(a, b) local x, y = R.price(a.u), R.price(b.u); return x > y or x == y and a.u.uid < b.u.uid end)
    for _, v in ipairs(rest) do all[#all + 1] = v end
    local function put(v, c) if used[v.u] or n >= cap or R.UNIT[v.u.id].cost >= R.BOSS and R.bosses(new) >= R.BOSS_MAX then return end new[c], used[v.u], n = v.u, true, n + 1 end
    for c = 1, R.CELLS do
        local top
        for _, v in ipairs(all) do if v.u.id == plan[c] and not used[v.u] and (not top or v.u.star > top.u.star) then top = v end end
        if top then put(top, c) end
    end
    for _, v in ipairs(all) do
        local to = v.c and not new[v.c] and not plan[v.c] and v.c or nil
        for pass = 1, 2 do if not to then for _, c in ipairs(R.cellsFor(v.u.id)) do if not new[c] and (pass == 2 or not plan[c]) then to = c; break end end end end      -- 先避开给别人留的格子
        if to then put(v, to) end
    end
    local bench = {}
    for _, v in ipairs(all) do if not used[v.u] then bench[#bench + 1] = v.u end end
    P.board, P.bench = new, bench
end
function R.lack(P, plan)      -- 阵型里还一张都没有的
    local t = {}
    for c = 1, R.CELLS do local id = plan[c]; if id and #same(P, id, 1) + #same(P, id, 2) == 0 then t[#t + 1] = id end end
    return t
end
function R.cellsFor(id) local j = R.UNIT[id].job; return (j == "she" or j == "fang") and R.REAR or R.FRONT end
function R.income(P)      -- 新的一回合
    P.round = (P.round or 1) + 1
    P.gold, P.xp = P.gold + R.INCOME[math.min(#R.INCOME, P.round - 1)] + (R.tierOf("hu", R.tally(P.board)) or 0), P.xp + R.XP
    if P.lock then
        P.lock = false
        for i = 1, R.SHOP do if not P.shop[i] then P.shop[i] = drawOne(P) end end      -- 锁住的留着，买空的补上
    else R.roll(P) end
end

-- ---------------------------------------------------------------- 胜负
function R.loss(round, left)
    for _, b in ipairs(R.BASE_LOSS) do if round <= b[1] then return math.floor(b[2] + R.PER_LEFT * left + 0.5) end end
end
-- 排行榜的积分：每胜一场 10，加剩余生命，加名次分（服务端 pbz-ranked.mjs 按同一条算式核对）。早早淘汰所有对手的，没打的回合都算胜
function R.score(wins, hp, rank) return wins * 10 + hp + (({ 50, 25, 10 })[rank] or 0) end
-- 时间到：比剩余血量比例（每只当前 ÷ 上限加起来，再除以开战时的只数）。返回 "a" / "b" / "draw"
function R.verdict(ra, rb)
    if math.abs(ra - rb) < 0.005 then return "draw" end
    return ra > rb and "a" or "b"
end
-- 战力：两个电脑互打、挂空时直接算
function R.power(units)
    local tally, sum = R.tally(units), 0.0
    for _, u in pairs(units) do
        local d, t = R.coef(u, tally, 0, 5.0)
        local def = R.UNIT[u.id]
        sum = sum + ((def.worth or R.WORTH[def.cost]) / def.bal) ^ 2 * d / t      -- bal 只是把原版的强弱拉平，不算额外战力
    end
    return sum
end
-- 直接算一场：返回 "a" / "b" / "draw", 胜方剩几只
function R.quick(a, b, rnd)
    local pa, pb = R.power(a), R.power(b)
    if pa + pb <= 0 then return "draw", 0 end
    local p = pa * pa / (pa * pa + pb * pb)
    local win = rnd() < p
    local n, edge = R.count(win and a or b), math.abs(2 * p - 1)
    return win and "a" or "b", math.max(1, math.min(n, math.floor(n * (0.3 + 0.6 * edge) + 0.5)))
end

-- ---------------------------------------------------------------- 电脑：和人用同一套经济自己买棋。同一个种子 = 每台机器算出来一样（联机不用发它的阵容）
R.SEATS, R.SOLO_BOTS = 4, 2      -- 联机一共几个位置（缺的电脑补）/ 单人对几个电脑
R.BOTS = {      -- like = 偏爱的阵营 / 职业；skill = 多会玩（越高越少乱买）
    { id = "zhen", name = "剑阵长老", en = "Array Elder", like = { zhen = 3, jian = 2 },
      roster = { "sword", "spear", "thug", "ghost", "bandit", "captain", "dart", "scholar", "umbrella", "twin", "lei", "twinaxe", "pengmeng", "duanchang", "dashi", "xiaokui" } },
    { id = "ou", name = "偶戏班主", en = "Puppet Master", like = { ou = 3, wei = 2 },
      roster = { "doll", "yang", "yin", "shield", "spear", "umbrella", "river", "captain", "dart", "cannon", "giant", "netter", "youlong", "crossbow", "gouhun", "rentuzi" } },
    { id = "shui", name = "水寨寨主", en = "River Chief", like = { shui = 3, she = 2 },
      roster = { "drown", "shield", "bomb", "ghost", "kid", "white", "fisher", "dart", "bow", "netter", "diver", "lei", "youlong", "crossbow", "xie", "gouhun" } },
}
R.BOT_WASTE = { 0.35, 0.30, 0.25, 0.22, 0.20, 0.18, 0.15, 0.12, 0.10, 0.10 }      -- 每回合有多大可能不买看中的那只（让前期好打一点）
function R.lcg(seed) seed = seed % 2147483648; return function() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end end
local function hashOf(s) local h = 5381; for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483648 end return h end
function R.botNew(i, key) return R.new(R.lcg(hashOf(tostring(key) .. "/" .. R.BOTS[i].id) + 1), R.BOTS[i].roster) end
local function wantOf(P, id, like)      -- 这只值不值得买
    local u, v = R.UNIT[id], 0
    v = u.cost * 0.6 + (like[u.origin] or 0) + (like[u.job] or 0) * 0.5
    local n = 0
    for _, w in ipairs({ "board", "bench" }) do for _, x in pairs(P[w]) do if x.id == id then if x.star >= 2 then v = v - 4 else n = n + 1 end end end end
    return v + n * 3
end
function R.playTurn(P, like, waste)      -- 自动玩一回合：买、升人口、刷新、上阵（电脑用；离线模拟和验证里也当玩家用）
    like = like or {}
    for _ = 1, 12 do
        local at, top
        for i = 1, R.SHOP do local id = P.shop[i]; if id and R.UNIT[id].cost <= P.gold then local v = wantOf(P, id, like); if not top or v > top then at, top = i, v end end end
        local room = R.count(P.bench) + R.count(P.board)
        if at and (top >= 3.2 or room < R.pop(P.xp) + 1) and not (waste and room > 0 and P.rnd() < waste) then
            if not R.buy(P, at) then      -- 席满了：卖掉最不值的
                local w, low
                for c, u in pairs(P.bench) do local x = wantOf(P, u.id, like) + (u.star - 1) * 9; if not low or x < low or x == low and c < w then w, low = c, x end end
                if not w or low >= top then break end
                R.sell(P, "bench", w)
            end
        elseif R.nextXp(P.xp) and P.gold >= R.XP_COST and room > R.pop(P.xp) then R.buyXp(P)
        elseif P.gold >= R.REROLL + 3 then R.reroll(P)
        else break end
    end
    -- 场上最弱的换成席上更强的，再补满
    for _ = 1, 4 do
        local bc, bv, fc, fv
        for c = 1, R.CELLS do local u = P.board[c]; if u then local v = (R.WORTH[R.UNIT[u.id].cost]) * R.STAR[u.star] + (like[R.UNIT[u.id].origin] or 0) * 0.05; if not fv or v < fv then fc, fv = c, v end end end
        for c = 1, R.BENCH do local u = P.bench[c]; if u then local v = (R.WORTH[R.UNIT[u.id].cost]) * R.STAR[u.star] + (like[R.UNIT[u.id].origin] or 0) * 0.05; if not bv or v > bv then bc, bv = c, v end end end
        if R.count(P.board) < R.pop(P.xp) then if R.fill(P) == 0 then break end
        elseif bc and fc and bv > fv + 0.01 then
            if not R.move(P, "bench", bc, "board", fc) then break end
            local u = P.board[fc]; P.board[fc] = nil      -- 换个适合它的位置
            for _, c in ipairs(R.cellsFor(u.id)) do if not P.board[c] then P.board[c] = u; break end end
        else break end
    end
    R.fill(P)
end
-- 电脑第 round 回合的阵容（一回合一回合往下算，算过的留着）
function R.botBoard(bot, round)
    bot.P, bot.boards = bot.P or R.botNew(bot.i, bot.key), bot.boards or {}
    for r = #bot.boards + 1, math.min(round, R.ROUNDS) do
        if r > 1 then R.income(bot.P) end
        R.playTurn(bot.P, R.BOTS[bot.i].like, R.BOT_WASTE[r])
        local t = {}
        for c, u in pairs(bot.P.board) do t[c] = { id = u.id, star = u.star } end
        bot.boards[r] = t
    end
    return bot.boards[math.max(1, math.min(round, R.ROUNDS))]
end
return R
end
