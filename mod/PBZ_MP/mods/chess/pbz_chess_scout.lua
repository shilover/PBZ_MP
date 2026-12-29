-- pbz_chess_scout.lua —— 「三阵对决」的四个角色、侦察技能、场外套组（纯计算；docs/AUTOCHESS_SCOUT.md 第 3、4 节）
-- 技能只看对方锁定时的阵容。每个 sk：pick = 要不要选对象（nil 不用 / "group" 一组 / "two" 两组 / "piece" 对方编队一只）；
--   ask(阵容, 对象) → 答案（一段文字，拿来比对、联机时传的就是它）, 标在哪；read(答案, 对象) → 标在哪（认不出 = nil）：{ [组] = { 中, 英 }, all = { 中, 英 }, cells = { [组] = { [格] = true } } }
-- SC = require("pbz_chess_scout")(R, Q)
return function(R, Q)
local SC = { SK = {}, ROLES = {}, KITS = {} }
local function maxCost(g) local n = 0; for _, u in pairs(g) do n = math.max(n, R.UNIT[u.id].cost) end return n end
local function num(g, f) local n = 0; for _, u in pairs(g) do if f(u, R.UNIT[u.id]) then n = n + 1 end end return n end
local function order(g)      -- 贵的在前，一样贵看费用、再看名字
    local t = {}
    for _, u in pairs(g) do t[#t + 1] = u end
    table.sort(t, function(x, y)
        local a, b = R.price(x), R.price(y)
        if a ~= b then return a > b end
        a, b = R.UNIT[x.id].cost, R.UNIT[y.id].cost
        return a > b or a == b and x.id < y.id
    end)
    return t
end
local function star(n) return n >= 2 and string.rep("★", n) or "" end
local function gname(g) return Q.GROUPS[g][1], Q.GROUPS[g][2] end
-- 一个技能分两半：val 从阵容算出答案，txt 把答案写成话（联机时对方只传答案回来，话在自己这边写）
-- 三组各说一句：val(组, 阵容) → 数, txt(数) → 中, 英
local function per(val, txt) return function(a) return val(a[1], a) .. "/" .. val(a[2], a) .. "/" .. val(a[3], a) end, function(key)
    local x, m = { key:match("^(%d+)/(%d+)/(%d+)$") }, {}
    if #x ~= 3 then return nil end
    for g = 1, 3 do m[g] = { txt(tonumber(x[g])) } end
    return m
end end
-- 只说选中的那组：val(组, 阵容, 组号) → 答案, txt(答案) → 中, 英, 亮哪几格（认不出的答案 = nil）
local function sel(val, txt) return function(a, g) return tostring(val(a[g], a, g)) end, function(key, g)
    local zh, en, cells = txt(tonumber(key) or key)
    if not zh then return nil end
    return { [g] = { zh, en }, cells = cells and { [g] = cells } or nil }
end end
local function add(id, name, en, pick, tip, tipEn, ask, read)
    local s = { id = id, name = name, en = en, pick = pick, tip = tip, tipEn = tipEn }
    function s.read(key, arg) if type(key) ~= "string" then return nil end local ok, m = pcall(read, key, arg); return ok and m or nil end
    function s.ask(a, arg) local k = ask(a, arg); return k, s.read(k, arg) end
    SC.SK[id] = s
    return s
end
local function flag(zh1, zh0, en1, en0) return function(v) if v == 1 then return zh1, en1 elseif v == 0 then return zh0, en0 end end end
local function count(zh, en, tail) return function(v) if math.type(v) == "integer" then return zh .. v .. (tail or ""), en .. v end end end
local function yes(b) return b and 1 or 0 end
local function list(t, f) local k = {}; for _, u in pairs(t) do k[#k + 1] = f(u) end; table.sort(k); return table.concat(k, ",") end
local function words(key, f)      -- "a,b,c" → 「甲、乙、丙」
    local zh, en = {}, {}
    for v in tostring(key):gmatch("[^,]+") do local d = f(v); if not d then return nil end; zh[#zh + 1], en[#en + 1] = d.name, d.short or d.en end
    if #zh > 0 then return table.concat(zh, "、"), table.concat(en, ", ") end
end

local F = {}      -- 套组也要用的三问：{ val, txt }
F.top = { function(g) return maxCost(g) end, function(v) if math.type(v) == "integer" then return "最贵 " .. v .. " 费", "Top cost " .. v end end }
F.two = { function(g) return yes(num(g, function(u) return u.star >= 2 end) > 0) end, flag("有 2 星", "无 2 星", "Has a 2-star", "No 2-star") }
F.over = { function(g, a) return yes(Q.spent(g) * 3 > Q.cost(a)) end, flag("花费超过三分之一", "花费未过三分之一", "Over a third of the budget", "A third of the budget or less") }

-- 斥候：认人
add("tanlu", "探路", "Pathfinder", nil, "各组最贵的棋子是几费", "The highest cost in each group", per(F.top[1], F.top[2]))
add("xunjiang", "寻将", "Find the Boss", nil, "五费棋子各在哪组", "Which groups hold a 5-cost piece", per(function(g) return yes(maxCost(g) >= R.BOSS) end, flag("有五费", "无五费", "Has a 5-cost", "No 5-cost")))
add("moshao", "摸哨", "Mark", "group", "该组最贵的是谁、几星", "The priciest piece of a group and its stars", sel(function(g) local u = order(g)[1]; return u.id .. u.star end, function(k)
    local id, st = tostring(k):match("^(%a+)(%d)$"); local d = R.UNIT[id]; return "最贵 " .. d.name .. star(tonumber(st)), "Top: " .. d.short .. star(tonumber(st)) end))
add("yetan", "夜探", "Night Scout", "group", "该组都有谁，不含星级", "Every piece in a group, without stars", sel(function(g) return list(g, function(u) return u.id end) end, function(k) return words(k, function(v) return R.UNIT[v] end) end))
-- 账房：算账
add("chazhang", "查账", "Audit", "group", "该组花了多少军费", "How much a group cost", sel(function(g) return Q.spent(g) end, count("花费 ", "Cost ")))
add("dianxing", "点星", "Count Stars", nil, "各组有几只 2 星", "2-star pieces in each group", per(function(g) return num(g, function(u) return u.star >= 2 end) end, count("2 星 ", "2-stars: ", " 只")))
add("wenjia", "问价", "Appraise", "group", "该组花费有没有超过总数的三分之一", "Whether a group took over a third of the budget", sel(F.over[1], F.over[2]))
add("diangui", "点贵", "Count Elites", nil, "各组有几只三费以上的", "Pieces of cost 3 or more in each group", per(function(g) return num(g, function(_, d) return d.cost >= 3 end) end, count("三费以上 ", "Cost 3+: ", " 只")))
-- 相士：比高低
add("duizhang", "对账", "Compare", "two", "选两组，哪组花费更高", "Pick two groups: which cost more", function(a, t)
    local x, y = math.min(t[1], t[2]), math.max(t[1], t[2])
    local d = Q.spent(a[x]) - Q.spent(a[y])
    return x .. y .. ":" .. (d > 0 and 1 or d < 0 and -1 or 0) end, function(key, t)
    local x, y, s = key:match("^([123])([123]):(%-?[01])$")
    x, y, s = tonumber(x), tonumber(y), tonumber(s)
    if x ~= math.min(t[1], t[2]) or y ~= math.max(t[1], t[2]) then return nil end
    local function w(v, o) local zh, en = gname(o); return { (v > 0 and "花费高于" or v < 0 and "花费低于" or "花费等于") .. zh, (v > 0 and "Cost more than " or v < 0 and "Cost less than " or "Same cost as ") .. en } end
    return { [x] = w(s, y), [y] = w(-s, x) } end)
add("yanzi", "验资", "Verify", "group", "该组是不是花费最高的", "Whether a group cost the most", sel(function(_, a, g) return yes(Q.tops(a)[g]) end, flag("花费最高", "并非最高", "The most expensive", "Not the most expensive")))
add("duanruo", "断弱", "Weak Spot", nil, "哪组实力最弱", "Which group is the weakest", function(a)
    local p = { Q.power(a[1]), Q.power(a[2]), Q.power(a[3]) }
    local m, k = math.min(p[1], p[2], p[3]), ""
    for g = 1, 3 do if p[g] <= m * 1.01 then k = k .. g end end
    return k end, function(key)
    if not key:match("^[123]+$") then return nil end
    local w = {}
    for g in key:gmatch("%d") do w[tonumber(g)] = { "实力最弱", "The weakest" } end
    return w end)
add("kanxiang", "看相", "Read Faces", "group", "该组有哪些职业", "The classes in a group", sel(function(g) return list(g, function(u) return R.UNIT[u.id].job end) end, function(k) return words(k, function(v) return R.TRAIT[v] end) end))
-- 阵师：看招
add("shuzhao", "数招", "Count Ultimates", nil, "各组有几只会放绝技", "Pieces with an ultimate in each group", per(function(g) return num(g, function(_, d) return d.sk.on == "full" end) end, count("绝技 ", "Ultimates: ", " 只")))
add("wenjiang", "问将", "Size Up", "group", "该组最贵的棋子是几费", "The highest cost in a group", sel(F.top[1], F.top[2]))
add("dingshao", "盯梢", "Tail", "piece", "点对方编队一只：在哪组、几星", "Pick a rival piece: its group and stars", function(a, id)
    local g, _, u = Q.find(a, id)
    return id .. ":" .. (g and g .. u.star or "-") end, function(key, id)
    local who, g, st = key:match("^(%a+):([123%-])(%d?)$")
    local d = R.UNIT[id]
    if who ~= id then return nil end
    if g == "-" then return { all = { d.name .. " 未上场", d.short .. " is not fielded" } } end
    return { [tonumber(g)] = { d.name .. star(tonumber(st)) .. " 在此", d.short .. star(tonumber(st)) .. " is here" } } end)
add("tanfeng", "探锋", "First Strike", nil, "各组有没有开战就触发的特点", "Which groups act the moment the fight starts", per(function(g) return yes(num(g, function(_, d) return d.sk.on == "start" end) > 0) end, flag("有开战特点", "无开战特点", "Has an opener", "No opener")))
add("bianwei", "辨位", "Read Positions", "group", "该组几只、站在哪几格", "How many pieces a group has, and where", sel(function(g) local k = {}; for i = 1, Q.CELLS do if g[i] then k[#k + 1] = i end end return table.concat(k, ",") end, function(key)
    local c, row = {}, { 0, 0, 0 }
    if not tostring(key):match("^[%d,]+$") then return nil end
    for v in tostring(key):gmatch("%d") do local i = tonumber(v); c[i] = true; local r = (i - 1) // Q.COLS + 1; row[r] = row[r] + 1 end
    return string.format("前排 %d 中排 %d 后排 %d", row[1], row[2], row[3]), string.format("Front %d, mid %d, rear %d", row[1], row[2], row[3]), c end))

-- gift = 职业被动，双方开场就知道：casts 每局放几个技能，shift 锁定后几只换组，lie 对手每局有一次探查是假的，see 看得到对手探了什么。foe = 从对面看怎么说
SC.ROLES = {
    { id = "chihou", name = "斥候", en = "Scout", sub = "认人", subEn = "Names and faces", sk = { "tanlu", "xunjiang", "moshao", "yetan" },
        gift = { name = "快探", en = "Quick Eyes", casts = 3, tip = "每局可放三个技能", tipEn = "Three skills a game" } },
    { id = "zhangfang", name = "账房", en = "Accountant", sub = "算账", subEn = "Money and stars", sk = { "chazhang", "dianxing", "wenjia", "diangui" },
        gift = { name = "假账", en = "Cooked Books", lie = true, tip = "对手每局有一次探查是假的", tipEn = "One of their answers each game is false", foe = "你每局有一次探查是假的", foeEn = "One of your answers each game is false" } },
    { id = "xiangshi", name = "相士", en = "Diviner", sub = "比高低", subEn = "Strong and weak", sk = { "duizhang", "yanzi", "duanruo", "kanxiang" },
        gift = { name = "反窥", en = "Counter-watch", see = true, tip = "看得到对手探查了什么", tipEn = "You see what they scout", foe = "看得到你探查了什么", foeEn = "They see what you scout" } },
    { id = "zhenshi", name = "阵师", en = "Tactician", sub = "看招式", subEn = "Skills and positions", sk = { "shuzhao", "wenjiang", "dingshao", "tanfeng", "bianwei" },
        gift = { name = "变阵", en = "Reform", shift = 3, tip = "锁定后可换组三只", tipEn = "Three pieces may change groups" } },
}
-- 场外套组：三问的题目一样，付费的都问同一组。技能 = 固定了对象的
local ASK = { two = { "有没有 2 星", "Any 2-star there?" }, over = { "花费有没有超过三分之一", "Over a third of the budget?" }, top = { "最贵的棋子是几费", "Its highest cost?" } }
local NAME = { two = { "探星", "Star Check" }, over = { "探财", "Money Check" }, top = { "探贵", "Cost Check" } }
local function fixed(q, g)
    local zh, en = gname(g)
    local id = q .. g
    if not SC.SK[id] then
        local ask, read = sel(F[q][1], F[q][2])
        add(id, NAME[q][1] .. "·" .. zh, NAME[q][2] .. ": " .. en, nil, zh .. ASK[q][1], en .. ": " .. ASK[q][2], function(a) return ask(a, g) end, function(k) return read(k, g) end)
        SC.SK[id].g = g      -- 只问这一组
    end
    return id
end
SC.KITS = {      -- price = 每场开局带上它花几张残页（输一场也有 10 张，不会越打越穷）
    { id = "none", name = "不带", en = "None", price = 0, sk = {} },
    { id = "xingjiao", name = "行脚", en = "Wayfarer", price = 5, sk = { fixed("two", 1), fixed("over", 2), fixed("top", 3) } },
    { id = "xianfeng", name = "先锋", en = "Forward Watch", price = 10, sk = { fixed("two", 1), fixed("over", 1), fixed("top", 1) } },
    { id = "zhongjun", name = "中军", en = "Midfield Watch", price = 10, sk = { fixed("two", 2), fixed("over", 2), fixed("top", 2) } },
    { id = "dianhou", name = "殿后", en = "Rear Watch", price = 10, sk = { fixed("two", 3), fixed("over", 3), fixed("top", 3) } },
}
SC.ROLE, SC.KIT = {}, {}
for _, v in ipairs(SC.ROLES) do SC.ROLE[v.id] = v end
for _, v in ipairs(SC.KITS) do SC.KIT[v.id] = v end
function SC.skills(role, kit)      -- 带进场的全部技能
    local t = {}
    for _, l in ipairs({ SC.ROLE[role].sk, SC.KIT[kit].sk }) do for _, id in ipairs(l) do t[#t + 1] = SC.SK[id] end end
    return t
end
function SC.valid(sk, arg, roster)      -- 对象选得对不对
    local function g(x) return x == 1 or x == 2 or x == 3 end
    if sk.pick == "group" then return g(arg)
    elseif sk.pick == "two" then return type(arg) == "table" and g(arg[1]) and g(arg[2]) and arg[1] ~= arg[2]
    elseif sk.pick == "piece" then for _, id in ipairs(roster) do if id == arg then return true end end return false end
    return arg == nil
end
function SC.argText(arg) return type(arg) == "table" and arg[1] .. "." .. arg[2] or arg == nil and "-" or tostring(arg) end      -- 联机传对象
function SC.argOf(s) local a, b = s:match("^(%d)%.(%d)$"); if a then return { tonumber(a), tonumber(b) } end if s ~= "-" then return tonumber(s) or s end end
function SC.randomArg(sk, rnd, roster)      -- 电脑用
    if sk.pick == "group" then return 1 + math.floor(rnd() * 3)
    elseif sk.pick == "two" then local a = 1 + math.floor(rnd() * 3); return { a, a % 3 + 1 }
    elseif sk.pick == "piece" then local best = {}; for _, id in ipairs(roster) do if R.UNIT[id].cost >= 4 then best[#best + 1] = id end end return best[1 + math.floor(rnd() * #best)] or roster[1] end
end
return SC
end
