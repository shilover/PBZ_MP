-- pbz_tower_rules.lua —— 登楼的规则（纯逻辑，不碰游戏对象；docs/TOWER.md §1–§4）。要调数值都在这里改
--
-- R = require("pbz_tower_rules")(TIER)，TIER = pbz_royale_tier（三档名单）
--   R.plan(seed) → P：挑战（51 层）；R.rush(seed)：Boss Rush（30 层，16 层起双 Boss、21 层起三 Boss）；R.custom(seed, level)：自定义关卡（R.decode 出来的）
--     P = 这一局每层刷什么，各台用同一个种子（局级 epoch + 局号）自己算，结果一样、不用发名单（自定义的关卡内容由房主发给队友）
--   流程只问 P：P.top 一共几层；P.level(f) 怪物等级；P.kind / hasBoss / isRest(f)；成长跟着"到这层为止最高的怪物等级" P.eq(f) 走：
--     P.weaponLevel(f) / snapped(f) / accSlots(f) / grown(f) 打第 f 层时拿了几次成长 / grows(f) 打完这层给不给成长 / picks(f) 给不给三选一 / noHitSec(f) / mobHp(f, v)
--   束缚（R.BINDS）：准备层选，换折算分；R.bindVal / bindPct / bindScore / bindGoal
--   P.floor(f) → { floor, kind = "mob" | "boss" | "final" | "top", level, list = { { rec, kind = "mob"/"elite"/"boss"/"comp", after = k }… } }
--     after = 第几只死了才出（二阶段接在一阶段后面，出在它倒下的地方）；also = 还要等第几只（同伴）；hp = 这只的血乘多少（没写按整层的）；sec = 打死加几秒（没写按 R.KILL）
--     phases = 2：守底 Boss 两个阶段连打（12-27 用户，R.PHASE_*）
--   P.preload(f) → 从第 f 层打到下一个休息层会用到的蓝图记录（休息时提前读好，第一次读一种要卡 0.1–3 秒）
--   P.floor(f, true) / P.preload(f, true) → 两个人都在打时的那份：小怪层更多、单 Boss 层带小怪（R.DUO_*）；自定义关卡不变
return function(TIER)
local R = {
    TOP = 51,                       -- 顶层：左殇两阶段
    LAST = 50,
    GROW_LAST = 40,                 -- 到这层为止的 Boss 给成长；打完这层自动铸魂
    WEAPON_CAP = 30,
    -- 倒计时（秒）
    -- 打死一只加多少，所有层一样（12-23 用户定）。之前按 1–15 / 16–30 / 31 层起递增（10 / 15 / 20…），怪也越来越多，
    -- 41 层起清一层约 100 秒、光杀怪给 170；后期想多攒时间靠无伤
    START = 180,
    -- 整层没挨打加多少，按名单档位；Boss 层（含顶层）再乘 NOHIT_BOSS（12-23 用户：让打得好更占便宜）
    NOHIT = { 40, 50, 60 }, NOHIT_BOSS = 3,
    KILL = { mob = 10, elite = 15, boss = 180, comp = 30 },
    -- 怪物血量：单人 ×0.5、双人不削（12-23 用户）
    HP_SOLO = 0.5, HP_DUO = 1.0,
    -- 小怪 1 级血量往中间拉，按名单档位 { 最少, 最多 }（12-23 用户：拉平）。原版同档差 4–8 倍（疯妇 425 / 双镐疯妇 1700 / 紫衣刀卫 4000），
    -- 一局抽到哪几种差太多。平均：1–15 层 1039 → 943，16 层起约 1420 → 1356 / 1408（全用 700–1200 会少近三成）。精英、Boss 不动
    MOB_HP = { { 700, 1200 }, { 1100, 1900 }, { 1100, 1900 } },
    ALIVE_SOLO = 5, ALIVE_DUO = 6,  -- 同时最多几只，多的等死了一只再补
    ALIVE_DENSE = 8,                -- 双人加难的层（不含自定义关卡）：小怪多了 1.6 倍，还是 6 只的话只是拖长、不会更难
    -- 双人加难（12-27 用户）：小怪层的只数 ×1.6，多出来的都是普通小怪、精英不加；场上只有一只 Boss 的层另带 3–6 只小怪，越往上越多
    DUO_MOB = 1.6, DUO_ADDS = { 3, 6 },
    INTER = 4.0,                    -- 层间歇几秒（不计时）
    PICK_SEC = 30.0,                -- 三选一多久不选就替你选
    -- 成长：Boss 数 0 → 8
    ATTACK = { 100, 200 }, HEALTH = { 850, 3086 }, SHACHI = { 400, 800 }, INFLICT = { 1000, 3630 },
    BOSS_GROW = 8,
    -- 守底 Boss 两个阶段连打（12-27 用户：只有每段最后那只守底的连打，别的层只出一阶段）：每个阶段血 ×0.6、打死 +120 秒。
    -- 玉琮的二阶段是三只一起上：每只血 ×0.3、+40 秒。都是先估的，要实测
    PHASE_HP = 0.6, PHASE_SEC = 120, PHASE_HP3 = 0.3,
    ESCORT_HP = 0.5, ESCORT_FEW = 3,      -- Boss 自己的随从（小雪、大师兄）：血减半（原版每只只有她的一点零头）；小雪和别的 Boss 同场时只带 3 只
    PHASE_ONLY = {},      -- 连打太拖的那只写在这里（一阶段的 id = true）：守底直接出二阶段
}

function R.clampInt(v, lo, hi) v = math.floor(tonumber(v) or lo); return v < lo and lo or v > hi and hi or v end
function R.kind(f)
    if f >= R.TOP then return "top" end
    if f % 10 == 0 then return "final" end
    if f % 5 == 0 then return "boss" end
    return "mob"
end
function R.level(f) return R.clampInt(f, 1, R.TOP) end                      -- 怪物等级 = 层数，全程每层 +1（12-23 用户）
function R.tier(f) return f <= 15 and 1 or f <= 30 and 2 or 3 end           -- 入阵者 / 破局者 / 逆天者名单
function R.mobHp(f, v) local r = R.MOB_HP[R.tier(f)]; return math.max(r[1], math.min(r[2], v)) end
function R.killSec(kind) return R.KILL[kind] or 0 end
function R.noHitSec(f) return R.NOHIT[R.tier(f)] * (R.kind(f) == "mob" and 1 or R.NOHIT_BOSS) end
function R.weaponLevel(f) return R.clampInt(f, 1, R.WEAPON_CAP) end         -- 打第 f 层时主武器 / 影武的等级
function R.snapped(f) return f > R.GROW_LAST end

-- 主武器拉平（用户 12-23）：普通连段每秒伤害（_tools/gasgraph/武器连段DPS.md，几套连段平均，攻 200）低于 300 的提到 300、高于 400 的降到 400，中间的不在表里。
-- 改的是武器配置 Weapon Attack Multipliers 的物理系数：{ 配置, 原版系数, 登楼系数 }；[2] = 铸魂后换成的形态（没写 = 铸魂不换形态，还用第一份）。
-- 普通招 / 武器技 / 大招一起按比例变，破防和升级解锁的效果不动；1–30 级每把武器的等级倍率一样，不用分等级
local W = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/"
local function cfg(dir, name, was, want) return { path = W .. dir .. "/" .. name .. "." .. name, was = was, want = want } end
R.WEAPON_DMG = {
    RenOuYanYueDao  = { cfg("YanYueDao", "Weapon_Hun_YanYueDao", 1.56, 1.29) },              -- 482
    HorizontalBlade = { cfg("Horizontal", "Weapon_Hun_Horizontal", 1.44, 1.24) },            -- 463
    CiGuHunDun      = { cfg("ChaosBlade", "Weapon_Hun_CiGuHunDunJian", 1.62, 1.56) },        -- 416
    SnakeDual       = { cfg("SnakeDual", "Weapon_Hun_SnakeDual", 1.30, 1.40) },              -- 278
    GuiTouBlade     = { cfg("GuiTouBlade", "Weapon_Hun_GuiTouBlade", 1.20, 1.31) },          -- 274（没算流血爆发）
    IronBlade       = { cfg("Iron", "Weapon_Hun_Iron", 1.20, 1.39) },                        -- 259
    WoodenSwordHun  = { cfg("WoodenSword", "Weapon_Hun_WoodenSword", 0.80, 1.26) },          -- 191
    ChiZheCanJian   = { cfg("ChiZheCanJian", "Weapon_Hun_ChiZheCanJian", 1.20, 1.67),        -- 215
                        cfg("ChiZheCanJian", "Weapon_Hun_ChiZheZuiJian", 1.30, 1.67) },      -- 醉剑：同一套招，只有系数不同
    Tang            = { false, cfg("HeiMoShang", "Weapon_Hun_HeiMoShang", 1.62, 1.92) },     -- 黑魔伤 253；没铸魂的黑伤 296 不动
    Double          = { false, cfg("Double", "Weapon_Hun_JueYing", 1.62, 1.41) },            -- 绝影 458；没铸魂的双刃约 283 不动
}
function R.weaponDmg(id, snap)      -- 这把现在该改哪份配置；nil = 不用改
    local e = id and R.WEAPON_DMG[id]
    if not e then return nil end
    return (snap and e[2]) or e[1] or nil
end
function R.accSlots(f) return R.clampInt(2 + math.floor((math.max(1, f) - 1) / 10), 2, 6) end
function R.grows(f) return f <= R.GROW_LAST and f % 5 == 0 end              -- 打完这层给成长
function R.isRest(f) return f > 0 and f % 10 == 0 and f <= R.LAST end       -- 打完这层进休息层
function R.bossesBefore(f) return R.clampInt((math.min(f, R.GROW_LAST + 1) - 1) / 5, 0, R.BOSS_GROW) end    -- 打第 f 层时已经拿了几次成长
function R.stats(n)      -- 拿了 n 次成长时的属性
    n = R.clampInt(n, 0, R.BOSS_GROW)
    local function at(t) return math.floor(t[1] + (t[2] - t[1]) * n / R.BOSS_GROW + 0.5) end
    return { Attack = at(R.ATTACK), ShachiAttack = at(R.ATTACK), Health_Max = at(R.HEALTH), Shachi_Max = at(R.SHACHI), Infliction_Max = at(R.INFLICT) }
end
function R.mobCount(f) return R.clampInt(3 + math.floor((f - 1) / 7), 3, 8) end
function R.eliteCount(f)
    if f < 4 then return 0 end
    return math.min(3, math.floor(f / 20) + (f % 5 == 4 and 1 or 0))
end
function R.duoCount(n) return math.floor(n * R.DUO_MOB + 0.5) end
function R.duoAdds(f, last)      -- 第 f 层的 Boss 带几只小怪；last = 单 Boss 层排到第几层
    local lo, hi = R.DUO_ADDS[1], R.DUO_ADDS[2]
    return R.clampInt(lo + (f - 1) * (hi - lo + 1) // last, lo, hi)
end
function R.hpMul(n) return (tonumber(n) or 1) >= 2 and R.HP_DUO or R.HP_SOLO end
function R.aliveMax(n, dense) return (tonumber(n) or 1) >= 2 and (dense and R.ALIVE_DENSE or R.ALIVE_DUO) or R.ALIVE_SOLO end

-- ---------------------------------------------------------------- 种子随机（FNV-1a + 线性同余，各台一样）
function R.rng(tag)
    local h = 2166136261
    tag = tostring(tag)
    for i = 1, #tag do h = ((h ~ tag:byte(i)) * 16777619) & 0xFFFFFFFF end
    if h == 0 then h = 1 end
    return function(n)
        h = (h * 1664525 + 1013904223) & 0xFFFFFFFF
        local r = h / 4294967296.0
        return n and math.floor(r * n) + 1 or r
    end
end
local function shuffle(list, rand)
    local o = {}
    for i, v in ipairs(list) do o[i] = v end
    for i = #o, 2, -1 do local j = rand(i); o[i], o[j] = o[j], o[i] end
    return o
end

-- ---------------------------------------------------------------- 每层刷什么
R.POOL_MOB, R.POOL_ELITE = 6, 2      -- 一段（同一档）里最多用几种普通怪 / 精英：种类少，休息时才读得完
-- 不刷的小怪（12-23 用户：有一种人偶是无敌的，登楼里刷出来会卡层）：
--   机灵鬼：原版只由大娘亲召出来，一出生就挂 GE_Vessel_Child_LockHealth；12-23 在游戏里刷给用户认过，连砍十几刀一滴血不掉
--   照刷的：琴女两种（幻影状态靠完美格挡它的弹 / 破防 / 大招 / 混沌破掉）、呜呜呜（单独刷打得动，只有连着召唤物时免伤）
R.SKIP = { BP_Monster_Vessel_Child = true }
local function isZuo(id) return tostring(id):find("ZuoShang", 1, true) ~= nil end      -- 左殇只在顶层
-- 各玩法共用的部分：P 要先有 top、level(f)、floor(f)、isRest(f)、hasBoss(f)；eq(f) 不给就取到这层为止最高的怪物等级
local function finish(P)
    if not P.eq then
        local top, eq = 0, {}
        for f = 1, P.top do top = math.max(top, P.level(f)); eq[f] = top end
        function P.eq(f) return eq[R.clampInt(f, 1, P.top)] end
    end
    function P.weaponLevel(f) return R.weaponLevel(P.eq(f)) end
    function P.snapped(f) return R.snapped(P.eq(f)) end
    function P.accSlots(f) return R.accSlots(P.eq(f)) end
    function P.grown(f) return R.bossesBefore(P.eq(f)) end
    function P.grows(f) return f < P.top and P.grown(f + 1) > P.grown(f) end
    P.picks = P.picks or P.grows
    function P.noHitSec(f) return R.NOHIT[R.tier(P.level(f))] * (P.hasBoss(f) and R.NOHIT_BOSS or 1) end
    function P.mobHp(f, v) return R.mobHp(P.level(f), v) end
    function P.preload(f, duo)      -- 从第 f 层打到下一个休息层会用到的蓝图
        local out, seen = {}, {}
        for i = f, P.top do
            for _, x in ipairs(P.floor(i, duo).list) do
                if not seen[x.rec.path] then seen[x.rec.path] = true; out[#out + 1] = x.rec end
            end
            if P.isRest(i) then break end
        end
        return out
    end
    return P
end
local function addBoss(d, b, alone)      -- 一只 Boss 连它的同伴（alone = 同伴先不上）
    if not b then return end
    d.list[#d.list + 1] = { rec = b, kind = "boss" }
    for _, c in ipairs(not alone and b.companions or {}) do if not c.escort then d.list[#d.list + 1] = { rec = c, kind = "comp" } end end
end
local function addEscort(d, b, few)      -- 随从：按小怪算（血、加时），和 Boss 一起在场；自定义关卡不加（作者自己放）
    for i, c in ipairs(b and b.escort or {}) do
        if not few or i <= R.ESCORT_FEW then d.list[#d.list + 1] = { rec = c, kind = "mob", hp = R.ESCORT_HP }; d.escort = true end
    end
    if d.escort then d.alive = #d.list end      -- 这层同时在场的上限至少这么多
end
local function mobPool(tag, t, nMob, nElite)      -- 从第 t 档名单里抽这几种普通怪 / 精英
    local rand, mobs, elites = R.rng(tag), {}, {}
    for _, m in ipairs(TIER.mobs(t) or {}) do
        if m.path and not R.SKIP[m.id] then local to = (m.tier or 1) >= 3 and elites or mobs; to[#to + 1] = m end
    end
    mobs, elites = shuffle(mobs, rand), shuffle(elites, rand)
    while #mobs > nMob do mobs[#mobs] = nil end
    while #elites > nElite do elites[#elites] = nil end
    return { mobs = mobs, elites = elites }
end
-- 双人那份名单：原来的几只一只不少、顺序不变，只往里加普通小怪（所以按双人提前读的蓝图，剩一个人时也够用）。两只以上 Boss 一起上的层不加
local function denser(seed, d, mobs, last)
    local boss, at = 0, #d.list + 1
    for i, x in ipairs(d.list) do
        if (x.kind == "boss" or x.kind == "comp") and not x.after then boss = boss + 1 end
        if x.kind == "elite" and i < at then at = i end      -- 精英照旧最后出
    end
    if boss > 1 or #mobs == 0 or d.escort then return d end      -- 自己带着随从的 Boss（小雪、大师兄）不再加
    local o, rand = {}, R.rng(seed .. "|duo|" .. d.floor)
    for k, v in pairs(d) do o[k] = v end
    o.list = { table.unpack(d.list) }
    for _ = 1, boss == 1 and R.duoAdds(d.floor, last) or R.duoCount(#d.list) - #d.list do
        table.insert(o.list, at, { rec = mobs[rand(#mobs)], kind = "mob" })
    end
    return o
end
local function addTop(d) for i, b in ipairs(TIER.HIDDEN or {}) do d.list[#d.list + 1] = { rec = b, kind = "boss", after = i > 1 and #d.list or nil } end end      -- 左殇两阶段
local function addGuard(d, b)      -- 守底：有二阶段的两个阶段连打；同伴放到二阶段一起出（红衣女剑客，12-28 用户，原版就是这样）
    local p2 = b and TIER.PHASE2 and TIER.PHASE2[b.id]
    if not p2 then return addBoss(d, b) end
    local only = R.PHASE_ONLY[b.id]
    if not only then
        addBoss(d, b, true)
        for _, x in ipairs(d.list) do x.hp = R.PHASE_HP end
        d.list[1].sec, d.phases = R.PHASE_SEC, 2
    end
    if not only then addEscort(d, b) end      -- 大师兄的 6 个弟子：清完才出二阶段
    for _, r in ipairs(p2) do
        d.list[#d.list + 1] = { rec = r, kind = "boss", after = not only and 1 or nil, clear = d.escort,
            hp = #p2 > 1 and R.PHASE_HP3 or not only and R.PHASE_HP or nil, sec = #p2 > 1 and R.PHASE_SEC // #p2 or not only and R.PHASE_SEC or nil }
    end
    for _, c in ipairs(not only and b.companions or {}) do
        if not c.escort then d.list[#d.list + 1] = { rec = c, kind = "comp", after = 1, clear = d.escort, hp = R.PHASE_HP } end
    end
end
-- 给每个 Boss 层挑一只，整局不重复（那一档抽完了才会重复）；slots = { { f, 名单档, 湮灭? } }；skip(id) = 不要这只
local function pickBosses(seed, slots, skip)
    local used, bosses = {}, {}
    for _, sl in ipairs(slots) do
        local f, t, final = sl[1], sl[2], sl[3]
        local list = shuffle(final and TIER.finalPool(t) or TIER.challengePool(t), R.rng(seed .. "|boss|" .. f))
        local pick, spare
        for _, b in ipairs(list) do
            if b.path and not isZuo(b.id) and not (skip and skip(b.id)) then
                spare = spare or b
                if not used[b.id] then pick = b; break end
            end
        end
        pick = pick or spare
        if pick then used[pick.id] = true end
        bosses[f] = pick
    end
    return bosses
end
-- 挑战打完哪些层给三选一：写死（12-23 用户），每个 Boss 层都给；属性和铸魂照旧到第 40 层为止
R.CHAL_PICKS = { 5, 10, 15, 20, 25, 30, 35, 40, 45, 50 }
local function pickSet(list)
    local on = {}
    for _, f in ipairs(list) do on[f] = true end
    return function(f) return on[f] == true end
end
function R.plan(seed)
    local P, pools, cache, dense = { seed = tostring(seed), variant = "chal", top = R.TOP, level = R.level, eq = R.level, isRest = R.isRest }, {}, {}, {}
    P.picks = pickSet(R.CHAL_PICKS)
    function P.hasBoss(f) return R.kind(f) ~= "mob" end
    local function pool(f)
        local t = R.tier(f)
        local key = math.floor((f - 1) / 10) .. ":" .. t
        pools[key] = pools[key] or mobPool(P.seed .. "|pool|" .. key, t, R.POOL_MOB, R.POOL_ELITE)
        return pools[key]
    end
    local slots = {}
    for f = 5, R.LAST, 5 do slots[#slots + 1] = { f, R.tier(f), f % 10 == 0 } end
    local bosses = pickBosses(P.seed, slots)
    function P.floor(f, duo)
        f = R.clampInt(f, 1, R.TOP)
        if duo then dense[f] = dense[f] or denser(P.seed, P.floor(f), pool(f).mobs, R.LAST); return dense[f] end
        if cache[f] then return cache[f] end
        local d = { floor = f, kind = R.kind(f), level = R.level(f), list = {} }
        local function add(rec, kind, after) if rec then d.list[#d.list + 1] = { rec = rec, kind = kind, after = after } end end
        if d.kind == "top" then addTop(d)
        elseif d.kind == "final" then addGuard(d, bosses[f])
        elseif d.kind ~= "mob" then addBoss(d, bosses[f]); addEscort(d, bosses[f])
        else
            local pl, rand = pool(f), R.rng(P.seed .. "|floor|" .. f)
            local n = R.mobCount(f)
            local e = #pl.elites > 0 and math.min(R.eliteCount(f), n) or 0
            for i = 1, n do
                -- 精英放在后面出：先清小怪、再打精英
                if i > n - e then add(pl.elites[rand(#pl.elites)], "elite")
                elseif #pl.mobs > 0 then add(pl.mobs[rand(#pl.mobs)], "mob") end
            end
        end
        cache[f] = d
        return d
    end
    function P.boss(f) return bosses[f] end
    return finish(P)
end

-- ---------------------------------------------------------------- Boss Rush（12-23 用户定的编排，11–20 层 12-27 重排）
-- 1–4 / 6–9 层：入阵者 / 破局者的途中 Boss，一层一只；5 / 10 / 15 / 20 层守底：入阵者 / 破局者 / 破局者 / 逆天者，两个阶段连打；守底和途中都不重复；
-- 11–14 层双 Boss，从有关联的组合里随机（R.RUSH_DUO，和守底撞了的那组不用）；16–19 层逆天者途中 Boss 随机两只。
--   为什么组合在前、逆天者在后（12-27 用户问的）：组合里多是前两档的 Boss，逆天者两只放在 11 层会比 16–20 层还难（耗时多 13%、挨一下多掉两成）；
-- 21–25 层三 Boss，从有关联的组合里随机，组不重复；前面打过的 Boss 会在组合里再出现（只出一阶段）；
-- 26–30 层固定的三 Boss（R.RUSH_LAST）。每层打完都休息、写出下一层是谁；给三选一的层写死在 R.RUSH_PICKS（12-23 用户）。
-- 第 f 层 = 挑战的第 2f 层（怪物等级、兵器等级、成长都照那一层），打完第 5 / 10 层也休息
R.RUSH_TOP = 30
R.RUSH_FIX = 25      -- 这层之后是固定的
R.RUSH_TIER = { 1, 2, 2, 3 }      -- 1–5 / 6–10 / 11–15 / 16–20 层的守底和小怪用哪一档
R.RUSH_ADDS = 20     -- 双人时单 Boss 层带的小怪加到这层为止
R.RUSH_MOBS = 3      -- 双人时 Boss 带的小怪，一段（5 层）抽几种：每层都休息、都要现读，种类少一点
-- 打完哪些层给三选一：写死（12-23 用户），不跟着成长算；加属性仍跟怪物等级
R.RUSH_PICKS = { 1, 3, 5, 7, 9, 11, 13, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29 }
-- 几只一起上时每只的血再乘这个，叠在单人 ×0.5 上（12-23 用户定：双 60%、三 50%，不然太难）；每只照样按 Boss 加时
R.RUSH_HP = { 1, 0.6, 0.5 }
R.RUSH_DUO_HP = 0.5     -- 11–14 层的组合：那时兵器和成长都没满，血比 16–19 层再少一点
-- { 键, 中文名, 英文名, { 能用的 Boss }, 必上的几只（排在前面）}；名单比要的多就随机挑
local LAW = { "QiShu_Huo", "QiShu_Lei", "QiShu_Du", "QiShu_Bing" }
local DOLL = { "FemaleVessel_YuZan", "YuBi", "FemaleVessel_YuDing", "YuCong_P1" }
R.RUSH_DUO = {      -- 三 Boss 用到的几伙不放在这里
    { "husk", "掌门与大师残躯", "THE HUSKS", { "BiYuan", "CanQu_BiHai" } },
    { "dragon", "两个游龙", "TWO YOULONGS", { "YouLong_SecondBrother", "YouLong_Harpoon" } },
    { "puppet", "操偶师与乐师偶", "PUPPETEER AND DOLL", { "Danghui", "FemaleVessel_YuZan" } },
    { "seven", "七星剑阵", "SEVEN-STAR SWORD ARRAY", { "HuaShan_Blue", "EMei_Sword_JianZhen" } },
    { "cannon", "雷枪与虎炮", "SPEAR AND CANNON", { "ChangHong_Spear", "LeiDang" } },
    -- 12-27 加的两组：上面有两组带守底 Boss，撞上时要有得换
    { "mania", "剑痴与拳痴", "SWORD AND FIST", { "HuaQianXIao", "LuanShi" } },
    { "doctor", "神医与女妖骨", "THE DOCTOR AND THE BONE WITCH", { "Maddoctor_Elite", "GuWanYue" } },
}
R.RUSH_TRIO = {
    { "guard", "少主与护卫", "THE YOUNG LORD AND GUARDS", { "MuXiaoKui", "Yuu", "TieGui" } },
    { "ghost", "鬼差队长与高手", "THE CAPTAIN AND CONSTABLES", { "GuiChai_Yellow_MoDao", "GuiChai_Yellow_ShuangGou", "GuiChai_Cyan_ShuangYue" }, { "GuiChai_Red" } },
    { "law", "灭法之法", "THE LAW-BREAKERS", LAW },
    { "doll", "编号人偶", "NUMBERED DOLLS", DOLL },
    { "thug", "暴徒", "THE THUGS", { "MobMan_Elite_Sword", "MobMan_Elite", "PengMeng_Axe" } },
}
R.RUSH_LAST = {      -- 第 26 / 27 / 28 / 29 / 30 层
    { "blade", "三把刀", "THREE BLADES", { "HuoDaoDuiZhang", "FengXueDaoKe", "GreatBladeMan" } },
    { "lords", "少主 · 黑衣人 · 左殇", "MISTRESS, MASK AND LORD", { "MuXiaoKui", "MoTian_LongZhu_01", "ZuoShang_Ending" } },
    { "zuo", "左殇三相", "THREE FACES OF ZUO SHANG", { "ZuoShang", "ZuoShang_Ending", "ZuoShang_P2" } },
    { "mask", "金面具黑衣人", "THE GOLDEN MASKS", { "MoTian_LongZhu_03", "MoTian_LongZhu_02", "MoTian_LongZhu_04" } },      -- 第二 / 三 / 四试炼；第一在 27 层，第五就是魔渊、在 30 层（用户）
    { "finale", "魔渊 · 左殇 · 少主", "THE LAST THREE", { "MoTian", "ZuoShang_P2", "MuXiaoKui_P2" } },
}
-- 里武林名单里没有、只有登楼用的形态
R.EXTRA_BOSS = { (TIER.PHASE2 or {}).BP_Monster_MuXiaoKui and TIER.PHASE2.BP_Monster_MuXiaoKui[1] }
local byId
function R.bossById(id)      -- 蓝图名去掉 BP_Monster_；含湮灭、左殇各形态和同伴
    if not byId then
        byId = {}
        local function put(b)
            if not (b and b.path) then return end
            local k = tostring(b.id):gsub("^BP_Monster_", "")
            if not byId[k] then byId[k] = b end
            for _, c in ipairs(b.companions or {}) do put(c) end
        end
        for t = 1, 3 do for _, l in ipairs({ TIER.challengePool(t), TIER.finalPool(t) }) do for _, b in ipairs(l) do put(b) end end end
        for _, b in ipairs(TIER.HIDDEN or {}) do put(b) end
        for _, b in ipairs(R.EXTRA_BOSS) do put(b) end
    end
    return byId[id]
end
-- 给几层各挑一组：avoid 里的组（前面 / 后面用过同一伙的）排到最后，不够才用。返回 { { 组, { rec… } }… }
local function pickGroups(tag, groups, n, floors, avoid)
    local first, later, o = {}, {}, {}
    for _, g in ipairs(shuffle(groups, R.rng(tag))) do
        local list = {}
        for _, id in ipairs(g[5] or {}) do list[#list + 1] = R.bossById(id) end
        for _, id in ipairs(shuffle(g[4], R.rng(tag .. "|" .. g[1]))) do if #list < n then list[#list + 1] = R.bossById(id) end end
        if #list == n then local t = avoid[g[1]] and later or first; t[#t + 1] = { g, list } end      -- 名单里少了谁就不用这组
    end
    for _, x in ipairs(later) do first[#first + 1] = x end
    for i = 1, floors do o[i] = first[(i - 1) % #first + 1] end
    return o
end
function R.rush(seed)
    local P, cache, dense, pools = { seed = tostring(seed), variant = "rush", top = R.RUSH_TOP }, {}, {}, {}
    function P.level(f) return R.clampInt(f, 1, P.top) * 2 end
    function P.isRest(f) return f > 0 and f < P.top end
    P.picks = pickSet(R.RUSH_PICKS)
    function P.shown(f) return f >= 1 end      -- 打之前先写出这层是谁
    function P.hasBoss() return true end
    local tag, slots, used = P.seed .. "|rush", {}, {}
    local function stage(f) return R.RUSH_TIER[(f - 1) // 5 + 1] end
    for _, f in ipairs({ 5, 10, 15, 20, 1, 2, 3, 4, 6, 7, 8, 9 }) do slots[#slots + 1] = { f, stage(f), f % 5 == 0 } end
    local function masked(id) return id:find("MoTian", 1, true) ~= nil end      -- 金面具和魔渊留到 27 / 29 / 30 层
    local bosses = pickBosses(tag, slots, masked)
    local guard = {}
    for f = 5, 20, 5 do if bosses[f] then guard[bosses[f].id] = true end end
    local trio = pickGroups(tag .. "|3", R.RUSH_TRIO, 3, 5, {})
    for _, x in ipairs(trio) do used[x[1][1]] = true end
    local free = {}
    for _, g in ipairs(R.RUSH_DUO) do
        local hit = false
        for _, id in ipairs(g[4]) do hit = hit or guard["BP_Monster_" .. id] end
        if not hit then free[#free + 1] = g end
    end
    local duo = pickGroups(tag .. "|2", free, 2, 4, used)
    local hell = {}      -- 16–19 层：逆天者途中 Boss，整局不重复
    for _, b in ipairs(shuffle(TIER.challengePool(3), R.rng(tag .. "|hell"))) do if b.path and not isZuo(b.id) and not masked(b.id) then hell[#hell + 1] = b end end
    local last = {}
    for i, g in ipairs(R.RUSH_LAST) do last[i] = pickGroups(tag .. "|last|" .. i, { g }, 3, 1, {})[1] end
    function P.group(f) return f > R.RUSH_FIX and last[f - R.RUSH_FIX] or f > 20 and trio[f - 20] or f > 10 and f < 15 and duo[f - 10] or nil end
    function P.floor(f, duo)
        f = R.clampInt(f, 1, P.top)
        if duo and f <= R.RUSH_ADDS then
            local t = (f - 1) // 5 + 1
            pools[t] = pools[t] or mobPool(tag .. "|mobs|" .. t, R.RUSH_TIER[t], R.RUSH_MOBS, 0)
            dense[f] = dense[f] or denser(tag, P.floor(f), pools[t].mobs, R.RUSH_ADDS)
            return dense[f]
        end
        if cache[f] then return cache[f] end
        local d = { floor = f, kind = f % 5 == 0 and "final" or "boss", level = P.level(f), list = {} }
        local g = P.group(f)
        if g then
            d.name, d.hp = { g[1][2], g[1][3] }, f < 15 and R.RUSH_DUO_HP or R.RUSH_HP[#g[2]]
            for _, b in ipairs(g[2]) do d.list[#d.list + 1] = { rec = b, kind = "boss" } end
            if #g[2] == 2 then for _, b in ipairs(g[2]) do addEscort(d, b) end end      -- 七星剑阵那组：6 个弟子全上，血和守底一样（12-28 用户：大师兄 + 6 个弟子本来就是一个完整的 Boss）
        elseif f > 15 and f < 20 then
            d.hp = R.RUSH_HP[2]
            local two = {}
            for i = 0, 1 do two[i + 1] = hell[((f - 16) * 2 + i) % #hell + 1]; d.list[i + 1] = { rec = two[i + 1], kind = "boss" } end
            for _, b in ipairs(two) do addEscort(d, b, true) end
        elseif d.kind == "final" then addGuard(d, bosses[f])
        else addBoss(d, bosses[f]); addEscort(d, bosses[f]) end
        cache[f] = d
        return d
    end
    return finish(P)
end

-- ---------------------------------------------------------------- 自定义关卡（12-23 用户）：每层怪物自己配
-- level = { name, author, auto, floors = { { lv = 怪物等级, pl = 角色等级（nil = 自动，跟怪物等级）, hp = Boss 血量百分比（nil = 自动，按几只 Boss 折）, rest = 打完休息, pick = 打完给三选一, list = { { key, n } … } } … } }
-- 线上 / 存盘写成一行纯 ASCII：2;<用到的怪，逗号隔开>;<层>/<层>…，一层 = <等级>[c<角色等级>][h<Boss 血量百分比>][r][p]:<第几种怪，从 0 数>*<几只>.…
-- 1; 开头的是还没有三选一开关时做的：没有 c / h / p，三选一跟着怪物等级自动给（level.auto）；动过开关才变成 2;，不动的话内容和指纹都不变
-- 服务端照同一套限制检查（exts/ranked/server/pbz-levels.mjs），改这里要一起改
R.C_FLOORS, R.C_KINDS, R.C_MOBS, R.C_BOSSES, R.C_LEVEL, R.C_BYTES, R.C_NAME = 51, 60, 10, 3, 100, 6000, 16
R.C_BOSSHP = { 10, 300 }        -- 作者能设的 Boss 血量百分比
R.C_CHAR = R.GROW_LAST + 1      -- 角色等级到这里就满了（属性、铸魂、饰品）
local cat
function R.catalog()      -- 能放的怪：{ key, name, kind = "mob" / "elite" / "boss", tier 1–3, rec }；key = 蓝图名去掉 BP_Monster_，改名单也不会变
    if cat then return cat end
    cat = { byKey = {} }
    local function add(rec, kind, tier)
        local key = rec and rec.path and tostring(rec.id):gsub("^BP_Monster_", "") or nil
        if not key or not key:match("^[%w_]+$") or cat.byKey[key] or R.SKIP[rec.id] then return end
        local e = { key = key, name = (tostring(rec.name or key):gsub("（隐藏.-）$", "")), kind = kind, tier = tier, rec = rec, final = rec.final }
        cat[#cat + 1], cat.byKey[key] = e, e
    end
    for t = 1, 3 do for _, m in ipairs(TIER.mobs(t) or {}) do add(m, (m.tier or 1) >= 3 and "elite" or "mob", t) end end
    for t = 1, 3 do for _, b in ipairs(TIER.bosses(t) or {}) do if not b.hidden and not isZuo(b.id) then add(b, "boss", t) end end end
    -- 左殇：两阶段连打算一只（键 ZuoShang_Ending 从一开始就是这个意思，别改）；三个形态和少主二阶段也能单放（12-23 用户）
    local function form(key, id, name, en, both)
        local rec = R.bossById(id)
        if not rec or cat.byKey[key] then return end
        local e = { key = key, name = name, en = en, kind = "boss", tier = 3, rec = rec, both = both }
        cat[#cat + 1], cat.byKey[key] = e, e
    end
    if #(TIER.HIDDEN or {}) >= 2 then form("ZuoShang_Ending", "ZuoShang_Ending", "左殇（两阶段连打）", "Zuo Shang (both phases)", true) end
    form("ZuoShang", "ZuoShang", "左殇（竹林）", "Zuo Shang (Bamboo Grove)")
    form("ZuoShang_Ending_Solo", "ZuoShang_Ending", "左殇（一阶段）", "Zuo Shang (Phase 1)")
    form("ZuoShang_P2", "ZuoShang_P2", "左殇（真龙之躯）", "Zuo Shang (True Dragon)")
    form("MuXiaoKui_P2", "MuXiaoKui_P2", "沐小葵（二阶段）", "Mu Xiaokui (Phase 2)")
    local seen = {}
    for _, e in ipairs(cat) do seen[e.name] = (seen[e.name] or 0) + 1; if seen[e.name] > 1 then e.name = e.name .. " " .. seen[e.name] end end
    return cat
end
function R.hash(s)      -- 关卡内容的指纹（FNV-1a 64 位）：内容一样就是同一份，服务端同一套算法
    local h = 0xcbf29ce484222325
    for i = 1, #s do h = (h ~ s:byte(i)) * 0x100000001b3 end
    return string.format("%016x", h)
end
-- 能不能上传 / 开打；不行就说哪层什么问题：{ 层号, 中文, 英文 }
function R.check(level)
    local C, kinds, n = R.catalog(), {}, 0
    if #level.floors < 1 then return false, { 0, "尚无楼层", "No floors yet" } end
    if #level.floors > R.C_FLOORS then return false, { 0, "最多 " .. R.C_FLOORS .. " 层", "At most " .. R.C_FLOORS .. " floors" } end
    for f, fl in ipairs(level.floors) do
        local sum, boss = 0, 0
        for _, x in ipairs(fl.list) do
            local e = C.byKey[x[1]]
            if not e then return false, { f, "含有当前版本不支持的怪物", "has an enemy this version does not know" } end
            if not kinds[x[1]] then kinds[x[1]] = true; n = n + 1 end
            sum = sum + x[2]
            if e.kind == "boss" then boss = boss + x[2] end
        end
        if sum < 1 then return false, { f, "尚未放置怪物", "has no enemies" } end
        if sum > R.C_MOBS then return false, { f, "最多 " .. R.C_MOBS .. " 只", "allows at most " .. R.C_MOBS .. " enemies" } end
        if boss > R.C_BOSSES then return false, { f, "最多 " .. R.C_BOSSES .. " 只 Boss", "allows at most " .. R.C_BOSSES .. " bosses" } end
    end
    if n > R.C_KINDS then return false, { 0, "整个关卡最多用 " .. R.C_KINDS .. " 种怪", "At most " .. R.C_KINDS .. " kinds of enemies per level" } end
    return true
end
function R.encode(level)
    local keys, at, fs = {}, {}, {}
    for i, fl in ipairs(level.floors) do
        local t = {}
        for j, x in ipairs(fl.list) do
            if not at[x[1]] then keys[#keys + 1] = x[1]; at[x[1]] = #keys - 1 end
            t[j] = at[x[1]] .. "*" .. x[2]
        end
        fs[i] = fl.lv .. (fl.pl and not level.auto and "c" .. fl.pl or "") .. (fl.hp and not level.auto and "h" .. fl.hp or "") .. (fl.rest and "r" or "") .. (fl.pick and not level.auto and "p" or "") .. ":" .. table.concat(t, ".")
    end
    return (level.auto and "1;" or "2;") .. table.concat(keys, ",") .. ";" .. table.concat(fs, "/")
end
function R.decode(data, draft)      -- 别人传来的东西：每一项都查。draft = 自己没编完的（层可以空着）；返回 level 或 nil, 原因（同 R.check）
    local BAD = { 0, "关卡文件无效", "Bad level data" }
    data = tostring(data or "")
    if #data > R.C_BYTES then return nil, BAD end
    local ver, ks, body = data:match("^([12]);([%w_,]*);([%d%.%*chrp:/]+)$")
    if not ks then return nil, BAD end
    local keys, level = {}, { auto = ver == "1" or nil, floors = {} }
    for k in ks:gmatch("[^,]+") do keys[#keys + 1] = k end
    for one in (body .. "/"):gmatch("([^/]*)/") do
        local lv, ch, bh, rest, pick, list = one:match("^(%d+)(c?%d*)(h?%d*)(r?)(p?):([%d%.%*]*)$")
        lv = tonumber(lv)
        if not lv or lv < 1 or lv > R.C_LEVEL or (pick == "p" or ch ~= "" or bh ~= "") and level.auto then return nil, BAD end
        local pl = ch ~= "" and (tonumber(ch:match("^c(%d+)$")) or 0) or nil
        if pl and (pl < 1 or pl > R.C_CHAR) then return nil, BAD end
        local hp = bh ~= "" and (tonumber(bh:match("^h(%d+)$")) or 0) or nil
        if hp and (hp < R.C_BOSSHP[1] or hp > R.C_BOSSHP[2]) then return nil, BAD end
        local fl = { lv = lv, pl = pl, hp = hp, rest = rest == "r", pick = pick == "p" or nil, list = {} }
        for x in list:gmatch("[^%.]+") do
            local k, n = x:match("^(%d+)%*(%d+)$")
            k, n = keys[(tonumber(k) or -2) + 1], tonumber(n)
            if not k or not n or n < 1 or n > R.C_MOBS then return nil, BAD end
            fl.list[#fl.list + 1] = { k, n }
        end
        level.floors[#level.floors + 1] = fl
        if #level.floors > R.C_FLOORS then return nil, BAD end
    end
    if draft then return level end
    local ok, why = R.check(level)
    if not ok then return nil, why end
    return level
end
function R.floorSum(fl)      -- 这层几只（Boss 的同伴、左殇二阶段不算）、有没有 Boss
    local n, boss = 0, false
    for _, x in ipairs(fl.list) do n = n + x[2]; local e = R.catalog().byKey[x[1]]; if e and e.kind == "boss" then boss = true end end
    return n, boss
end
function R.bossHp(n) return R.RUSH_HP[R.clampInt(n, 1, #R.RUSH_HP)] end      -- 一层 n 只 Boss 时每只的血量系数
function R.bossSum(fl)      -- 作者放了几只 Boss（同伴、左殇二阶段不算）
    local n = 0
    for _, x in ipairs(fl.list) do local e = R.catalog().byKey[x[1]]; if e and e.kind == "boss" then n = n + x[2] end end
    return n
end
function R.floorBossHp(fl)      -- 这层每只 Boss 的血量百分比：作者设了按设的，没设和 Boss Rush 一样折（100 / 60 / 50，12-23 用户：只当默认值）
    return fl.hp or math.floor(R.bossHp(R.bossSum(fl)) * 100 + 0.5)
end
function R.custom(seed, level)
    local P, cache = { seed = tostring(seed), variant = "custom", top = #level.floors }, {}
    local function fl(f) return level.floors[R.clampInt(f, 1, P.top)] end
    function P.level(f) return fl(f).lv end
    function P.isRest(f) return f >= 1 and f < P.top and fl(f).rest == true end
    -- 角色强弱：指定了就按指定的，没指定跟怪物等级；只升不降（12-23 用户：作者能设玩家能力）
    local eq, top = {}, 1
    for i, x in ipairs(level.floors) do top = math.max(top, x.pl or x.lv); eq[i] = top end
    function P.eq(f) return eq[R.clampInt(f, 1, P.top)] end
    if not level.auto then function P.picks(f) return f >= 1 and f < P.top and fl(f).pick == true end end      -- 作者定（12-23 用户）；成长还是跟着怪物等级
    function P.hasBoss(f) return select(2, R.floorSum(fl(f))) end
    function P.floor(f)
        f = R.clampInt(f, 1, P.top)
        if cache[f] then return cache[f] end
        local d = { floor = f, kind = P.hasBoss(f) and "boss" or "mob", level = P.level(f), list = {} }
        local hp = R.floorBossHp(fl(f)) / 100
        if hp ~= 1 then d.hp = hp end
        local C = R.catalog()
        for _, kind in ipairs({ "mob", "elite", "boss" }) do      -- 先小怪、再精英、最后 Boss（同时在场的有上限，多的等死了再补）
            for _, x in ipairs(fl(f).list) do
                local e = C.byKey[x[1]]
                if e.kind == kind then
                    for _ = 1, x[2] do
                        if kind ~= "boss" then d.list[#d.list + 1] = { rec = e.rec, kind = kind }
                        elseif e.both then addTop(d)
                        else addBoss(d, e.rec) end
                    end
                end
            end
        end
        cache[f] = d
        return d
    end
    return finish(P)
end

function R.picksOf(level)      -- 每层打完给不给三选一（编辑器显示用）
    local P, t = R.custom("", level), {}
    for f = 1, #level.floors do if level.auto then t[f] = P.picks(f) else t[f] = level.floors[f].pick == true end end
    return t
end

-- ---------------------------------------------------------------- Boss 后三选一（选过的可以再出现、效果叠加，只在这一局有效）
R.PERKS = {
    { id = "potion", zh = "血瓶上限 +1（立即补充 1 瓶）", en = "+1 max potion (and refill one)" },
    { id = "spirit", zh = "暗源上限 +1", en = "+1 max shadow energy" },
    { id = "deflect", zh = "精防成功恢复 2% 生命", en = "Perfect deflects heal 2% HP" },
    { id = "attack", zh = "普通招式伤害 +10%", en = "+10% weapon skill damage" },
    { id = "shadow", zh = "影之武装伤害 +10%", en = "+10% phantom edge damage" },
    { id = "ult", zh = "大招伤害 +10%", en = "+10% ultimate damage" },
}
R.PERK = {}
for i, p in ipairs(R.PERKS) do p.i = i; R.PERK[p.id] = p end
R.PERK_DMG, R.DEFLECT_HEAL = 0.10, 0.02
function R.offer(seed, f, pid, noPot)      -- 这一层打完给我哪三个；noPot = 带了"不喝药"，不给血瓶那一项
    local all = {}
    for _, p in ipairs(R.PERKS) do if not (noPot and p.id == "potion") then all[#all + 1] = p end end
    local list = shuffle(all, R.rng(tostring(seed) .. "|perk|" .. f .. "|" .. tostring(pid)))
    return { list[1], list[2], list[3] }
end

-- ---------------------------------------------------------------- 束缚（12-24 用户定）：准备层自己选，换折算分的加成，加成相加
-- 折算分 =（打完几层 + 登顶奖励）×（100% + 各项加成）。服务器那份在 exts/ranked/server/pbz-ranked.mjs（TOWER_BIND），改要一起改；
-- 榜上以服务器算的为准，它存的是层数和束缚，改了加成旧成绩自动重排
-- 编号（一个数）= 各项档位 × at 相加；0 = 没带
R.BINDS = {
    { id = "dmg", at = 1, zh = "伤害", en = "DAMAGE", steps = { 100, 75, 50, 25 }, add = { 0, 10, 25, 50 } },          -- 自己造成的伤害 %
    { id = "time", at = 4, zh = "加时", en = "BONUS TIME", steps = { 100, 75, 50, 25 }, add = { 0, 10, 25, 50 } },     -- 杀怪和无伤加的时间 %
    { id = "hp", at = 16, zh = "血量", en = "HEALTH", steps = { 100, 75, 50, 25 }, add = { 0, 10, 25, 50 } },           -- 自己的血上限 %
    { id = "acc", at = 64, zh = "饰品", en = "ACCESSORIES", steps = { 6, 4, 2, 0 }, add = { 0, 10, 25, 50 } },         -- 最多生效几件
    { id = "med", at = 256, zh = "禁药", en = "NO POTIONS", steps = { 0, 1 }, add = { 0, 25 } },
}
R.BIND = {}
for _, b in ipairs(R.BINDS) do R.BIND[b.id] = b end
R.BIND_MAX = 511
R.BIND_TOP = { chal = 10, rush = 6 }      -- 登顶多算几层；自定义关卡不折算
function R.bindOk(code) code = tonumber(code); return code ~= nil and code % 1 == 0 and code >= 0 and code <= R.BIND_MAX and math.floor(code) or 0 end
function R.bindStep(code, id) local b = R.BIND[id]; return math.floor(R.bindOk(code) / b.at) % #b.steps + 1 end      -- 第几档，1 = 没带
function R.bindVal(code, id) return R.BIND[id].steps[R.bindStep(code, id)] end
function R.bindNext(code, id)      -- 换到下一档，最后一档再点回到没带
    local b, i = R.BIND[id], R.bindStep(code, id)
    return R.bindOk(code) + (i % #b.steps + 1 - i) * b.at
end
function R.bindPct(code)      -- 倍率，百分数：没带 = 100
    local n = 100
    for _, b in ipairs(R.BINDS) do n = n + b.add[R.bindStep(code, b.id)] end
    return n
end
function R.bindScore(variant, cleared, top, code)      -- 折算分 × 100（整数）；自定义 = nil
    local more = R.BIND_TOP[variant]
    if not more then return nil end
    return (cleared + (cleared >= top and more or 0)) * R.bindPct(code)
end
function R.bindGoal(variant, top, code)      -- 打到第几层能超过不带束缚登顶；要登顶才行 = top；没带 = nil
    local more = R.BIND_TOP[variant]
    if not more or R.bindOk(code) == 0 then return nil end
    return math.min(top, math.floor((top + more) * 100 / R.bindPct(code)) + 1)
end
function R.pts(n)      -- 6225 → "62.25"，6100 → "61"
    local s = string.format("%.2f", n / 100)
    return (s:gsub("%.?0+$", ""))
end
function R.bindText(code, T)      -- "伤害 75%、饰品 2 件、不喝药"；没带 = nil
    local t = {}
    for _, b in ipairs(R.BINDS) do
        if R.bindStep(code, b.id) > 1 then t[#t + 1] = T(b.zh, b.en) .. (b.id == "med" and "" or " " .. R.bindStepText(code, b.id, T)) end
    end
    return #t > 0 and table.concat(t, T("、", ", ")) or nil
end
function R.bindStepText(code, id, T)
    local v = R.bindVal(code, id)
    if id == "med" then return v == 1 and T("开", "ON") or T("关", "OFF") end
    if id == "acc" then return string.format(T("%d 件", "%d"), v) end
    return v .. "%"
end

-- 这一下算哪类招（子弹短名 / 来源路径）："attack" 主武器普通招 / "ult" 主武器大招 / "shadow" 影武 / nil 认不出（不加成）
-- 名字大多是主武器带 Hun_、影武不带，但两边都有例外（12-23 用全部资源的目录核过，见 tests/test_tower_run1223.py）：
-- 下面六种影武带 Hun_；紫冥剑布局、痴者残剑、L1+圈（影杀 / 裂斩 / 瞬杀）、处决不带。
-- 大招 = 武器名后面那段是单个 C（C / C1 / C_Start…，AB / BBB / DB 不算；紫冥剑第三段写成 CCC）；绝影大招写成 Double_JueYing_C，分身那几下也算
local HUN_SHADOW = { BrutalAxe = 1, HuoLiuXing = 1, JinGua = 1, Lute = 1, MoJian = 1, Mojian = 1, ShachiHook = 1 }
local PLAIN_MAIN = { "ZiMingJian", "ChiZheCanJian", "GlobalActionAbilit", "SimpleExecution", "BDEd_" }
function R.hitKind(bd, src)
    local s = tostring(bd or "")
    if s == "" then s = tostring(src or ""):match("([%w_]+)$") or "" end
    if s == "" or s:find("^BP_") then return nil end
    if s:find("JueYing_C_", 1, true) or s:find("JueYing_C$") then return "ult" end
    if s:find("Summon", 1, true) then return nil end
    local name, tail = s:match("Hun_(%a+)(.*)$")
    if name then
        if HUN_SHADOW[name] then return "shadow" end
        if tail:find("^_C%d*$") or tail:find("^_C%d*_") or tail:find("^_CCC_") then return "ult" end
        return "attack"
    end
    if not (s:find("^BD_") or s:find("^GA_") or s:find("^B_")) then return nil end
    for _, m in ipairs(PLAIN_MAIN) do if s:find(m, 1, true) then return "attack" end end
    return "shadow"
end

-- 成绩先比层数、再比总用时（打架的时间，休息和层间不算）
function R.better(a, b)
    if a.floor ~= b.floor then return a.floor > b.floor end
    return a.sec < b.sec
end
return R
end
