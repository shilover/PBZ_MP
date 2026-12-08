-- pbz_royale_tier.lua —— 庞镇生存四档难度的纯逻辑（docs/ROYALE_TIERS.md §1–§3）
--
-- 12-01 用户单子：入阵者 / 破局者 / 逆天者 = 原版一周目三段地图（刷那几张图的原版小怪 / Boss，变强靠原版怪物等级，
-- Boss 只掉自己的兵器，宝箱 / 精英从本档随机库掉，材料只掉本档）；六十六天 = 现在的模组加强和掉落，但怪 / Boss 用逆天者的名单。
-- 数据表 pbz_royale_tiers.lua 由 tools/gen_royale_tiers.py 生成（格式见 docs/ROYALE_TIERS.md §5）；这里只读、不猜。
--
-- R = require("pbz_royale_tier")(TD)，TD = 数据表（nil = 读不到：四档都只剩名字，名单为空）
--   R.N / R.DEFAULT / R.valid(n) / R.name(n, en)
--   R.native(n)      一到三档 = true（新掉落规则）；六十六天 false（旧掉落；等级见 R.level）
--   R.listTier(n)    名单用哪一档（六十六天 = 逆天者）
--   R.mobs(n)        小怪 + 精英合成一张表（tier 1 = 普通、tier 3 = 精英，pbz_royale_mobsync.lua 的 recPool 按 tier 分）
--   R.bosses(n)      挑战 Boss + 湮灭 Boss 合成一张表（M_BOSS 线上发的是这张表的下标，各台同一档 → 同一张表）
--   R.challengePool(n) / R.finalPool(n)
--   R.level(n, sec)  这一刻的原版怪物等级（R.LEVELS[n] 起，每 R.LEVEL_STEP_SEC 秒 +1，到顶为止）；没数据 nil
--   R.levelRange(n) → lo, hi；R.levelMaxSec(n) → 到顶要几秒
--   R.bossDrop(n, id) → { kind = "weapon" | "shachi", id = 存档 ID } / nil
--   R.eliteDrop(n, id) → ELITE_DROP[精英 id]（某只精英必掉的一件；kind 可以是 weapon / shachi / accessory / medicine / prop）/ nil
--   R.pool(n) → TIER_POOL[n]（weapon / shachi / med / acc）/ nil；R.mats(n) → 本档材料 ID 列表 / nil
return function(TD)
TD = type(TD) == "table" and TD or {}
local R = { N = 4, DEFAULT = 1, HELL = 3, SIXTYSIX = 4 }
local FALLBACK = { { "入阵者", "WAYFARER" }, { "破局者", "PATHBREAKER" }, { "逆天者", "HELLWALKER" }, { "六十六天", "66 DAYS" } }
R.data = TD

function R.valid(n) n = tonumber(n); return n ~= nil and n % 1 == 0 and n >= 1 and n <= R.N end
function R.name(n, en)
    local row = (TD.NAMES or {})[tonumber(n) or 0] or FALLBACK[tonumber(n) or 0]
    if type(row) ~= "table" then return "?" end
    return tostring(en and (row[2] or row[1]) or row[1])
end
function R.native(n) n = tonumber(n); return n ~= nil and n >= 1 and n <= 3 end
function R.listTier(n)
    n = tonumber(n)
    if n == R.SIXTYSIX then return R.HELL end
    return R.valid(n) and n or nil
end
local function tierRow(n)
    local k = R.listTier(n)
    return k and (TD.TIERS or {})[k] or nil
end

local function shortCls(path)
    if type(path) ~= "string" then return nil end
    local s = path:match("%.([%w_]+)$") or path:match("([%w_]+)$")
    return s and (s:gsub("_C$", "")) or nil
end
-- 名单缓存（数据表只读，按档算一次）
local mobCache, bossCache = {}, {}
function R.mobs(n)
    local k = R.listTier(n)
    if not k then return {} end
    if mobCache[k] then return mobCache[k] end
    local row, out = tierRow(k) or {}, {}
    for _, m in ipairs(row.mobs or {}) do
        if type(m) == "table" and type(m.path) == "string" then
            out[#out + 1] = { tier = 1, id = m.id or shortCls(m.path), name = m.name or shortCls(m.path), path = m.path, map = m.map, lv = m.lv }
        end
    end
    for _, m in ipairs(row.elites or {}) do
        if type(m) == "table" and type(m.path) == "string" then
            out[#out + 1] = { tier = 3, id = m.id or shortCls(m.path), name = m.name or shortCls(m.path), path = m.path, map = m.map, lv = m.lv }
        end
    end
    mobCache[k] = out
    return out
end
-- Boss 记录补成引擎 / 旧代码要的样子：cls（按类找）、spawner（这局去重用，没有原出生点就用 id）
R.COMPANION_MAX = 3
local bossRec
function bossRec(b, final)
    if type(b) ~= "table" or type(b.path) ~= "string" then return nil end
    local cls = shortCls(b.path)
    local id = b.id or cls
    -- done_hp（可选，0–1）：血量比例到这里就算打完（可能打不死的剧情 Boss，§4.2 / §5；pbz_royale_mobsync.lua MS.doneFrac）
    local dh = tonumber(b.done_hp)
    if not (dh and dh > 0 and dh < 1) then dh = nil end
    -- companions（可选）：同场地一起生成的同伴（双 Boss，比如大师兄 + 红衣女剑士）；最多 COMPANION_MAX 个，各自可带 done_hp
    local comps
    if type(b.companions) == "table" then
        for _, c in ipairs(b.companions) do
            local r = bossRec(c, false)
            if r and #(comps or {}) < R.COMPANION_MAX then r.companion = true; r.companions = nil; comps = comps or {}; comps[#comps + 1] = r end
        end
    end
    return { id = id, name = b.name or id, path = b.path, cls = b.cls or cls, spawner = b.spawner or id, map = b.map, world = b.world,
             kind = b.kind, final = final or nil, done_hp = dh, companions = comps }
end
function R.bosses(n)
    local k = R.listTier(n)
    if not k then return {} end
    if bossCache[k] then return bossCache[k] end
    local row, out = tierRow(k) or {}, {}
    for _, b in ipairs(row.bosses or {}) do local r = bossRec(b, false); if r then out[#out + 1] = r end end
    for _, b in ipairs(row.finals or {}) do local r = bossRec(b, true); if r then out[#out + 1] = r end end
    bossCache[k] = out
    return out
end
function R.challengePool(n) local o = {}; for _, b in ipairs(R.bosses(n)) do if not b.final then o[#o + 1] = b end end; return o end
function R.finalPool(n) local o = {}; for _, b in ipairs(R.bosses(n)) do if b.final then o[#o + 1] = b end end; return o end

-- 12-03 用户定：等级区间不再用生成表里的原版区域等级（那份 level 留着当参考），固定为
-- 入阵者 1→8、破局者 9→16、逆天者 17→24、六十六天 25→50；3 分钟涨 1 级（和对局时长无关）
R.LEVELS = { { 1, 8 }, { 9, 16 }, { 17, 24 }, { 25, 50 } }
R.LEVEL66 = R.LEVELS[4]
R.LEVEL_STEP_SEC = 180
function R.levelRange(n)
    n = tonumber(n)
    if n ~= R.SIXTYSIX and not (R.native(n) and tierRow(n)) then return nil end      -- 一到三档没数据表 = nil（照旧走模组加强）
    local lv = R.LEVELS[n]
    if not lv then return nil end
    return lv[1], lv[2]
end
function R.levelMaxSec(n)
    local lo, hi = R.levelRange(n)
    return lo and (hi - lo) * R.LEVEL_STEP_SEC or nil
end
function R.level(n, sec)
    local lo, hi = R.levelRange(n)
    if not lo then return nil end
    local step = math.floor(math.max(0, tonumber(sec) or 0) / R.LEVEL_STEP_SEC + 1e-9)
    return math.min(hi, lo + step)
end
function R.bossDrop(n, id)
    if not R.native(n) or id == nil then return nil end
    local d = (TD.BOSS_DROP or {})[id]
    if type(d) ~= "table" or (d.kind ~= "weapon" and d.kind ~= "shachi") or type(d.id) ~= "string" then return nil end
    return { kind = d.kind, id = d.id, how = d.how }
end
-- 12-01 数据会话补的表：一到三档精英死了先给这一件（再照常从 TIER_POOL 抽）；六十六天不用
-- 数据表的 kind 用 TIER_POOL 的类别名（acc / med）；局内背包认 accessory / medicine
local DROP_KIND = { weapon = "weapon", shachi = "shachi", accessory = "accessory", acc = "accessory", medicine = "medicine", med = "medicine", prop = "prop" }
function R.eliteDrop(n, id)
    if not R.native(n) or id == nil then return nil end
    local d = (TD.ELITE_DROP or {})[id]
    local kind = type(d) == "table" and DROP_KIND[d.kind]
    if not kind or type(d.id) ~= "string" then return nil end
    return { kind = kind, id = d.id, n = tonumber(d.n) or 1 }
end
function R.pool(n) if not R.native(n) then return nil end; return (TD.TIER_POOL or {})[tonumber(n)] end
function R.mats(n)
    if not R.native(n) then return nil end
    local row = (TD.TIERS or {})[tonumber(n)]
    return row and row.mats or nil
end
-- 一行摘要（日志 / 面板）
function R.summary(n)
    local k = R.listTier(n)
    if not k then return "?" end
    local lo, hi = R.levelRange(n)
    return string.format("%s：小怪 %d / Boss %d / 湮灭 Boss %d，原版等级 %s–%s（3 分钟 1 级）%s", R.name(n), #R.mobs(n), #R.challengePool(n), #R.finalPool(n),
        tostring(lo), tostring(hi), R.native(n) and "" or "（逆天者名单）")
end
return R
end
