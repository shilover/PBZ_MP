-- pbz_chess_book.lua —— 自走棋的棋谱（解锁）和编队（每局带哪 16 只、想摆成什么阵型），存在自己电脑上（docs/AUTOCHESS.md）
-- 解锁只多一个选择，不加数值；存档改没改都不影响别人。只在变了的时候写盘
-- B = require("pbz_chess_book")({ R, SC, read() → 文字 / nil, write(文字), today() → "2026-12-29", out })
return function(o)
local R = o.R
local B = {
    PRICE = { 20, 30, 45, 70, 100 },      -- 1–5 费各要几张残页
    PRIZE = { 30, 20, 12, 8 }, DAILY = 30,      -- 第 1–4 名各得几张；每天第一次夺魁另加
    TEAMS = 3, PLAN = 6, WIN = 20, LOSE = 10,      -- 三阵对决：赢 / 输一场各得几张
}
local d
local function fresh()
    local t = { pages = 0, day = "", games = 0, owned = {}, sel = 1, teams = {}, bots = 0 }
    for _, id in ipairs(R.STARTER) do t.owned[id] = true end
    for i = 1, B.TEAMS do t.teams[i] = { ids = { table.unpack(R.STARTER) }, plan = {} } end
    return t
end
local function good(id) local u = R.UNIT[id]; return u ~= nil and not u.sub end
local function split(s) local t = {}; for x in tostring(s or ""):gmatch("[^,]+") do t[#t + 1] = x end return t end
local function load()
    d = fresh()
    local ok, s = pcall(o.read)
    if not ok or type(s) ~= "string" then return end
    local kv = {}
    for k, v in s:gmatch("([%w_]+)=([^\r\n]*)") do kv[k] = v end
    d.pages, d.day, d.games = math.max(0, math.min(99999, math.floor(tonumber(kv.pages) or 0))), kv.day or "", math.floor(tonumber(kv.games) or 0)
    for _, id in ipairs(split(kv.owned)) do if good(id) then d.owned[id] = true end end
    d.pages = math.min(99999, d.pages + 60 * #split(kv.kits))      -- 12-29 前套组是 60 张买断的，现在按场付：退回来（下次存盘就没有 kits 这行了）
    d.role, d.kit, d.best, d.call = (kv.duel or ""):match("^(%a+),(%a+),(%d),?(%d?)$")
    d.bots = tonumber((kv.bots or ""):match("^([0-3])$")) or 0
    d.sel = math.max(1, math.min(B.TEAMS, math.floor(tonumber(kv.sel) or 1)))
    for i = 1, B.TEAMS do
        if kv["team" .. i] then
            local t, seen = { ids = {}, plan = {} }, {}
            for _, id in ipairs(split(kv["team" .. i])) do if good(id) and d.owned[id] and not seen[id] and #t.ids < 16 then seen[id] = true; t.ids[#t.ids + 1] = id end end
            for _, p in ipairs(split(kv["plan" .. i])) do
                local c, id = p:match("^(%d+)%.(%a+)$")
                c = tonumber(c)
                if c and c >= 1 and c <= R.CELLS and seen[id] and R.count(t.plan) < B.PLAN then seen[id] = nil; t.plan[c] = id end
            end
            d.teams[i] = t
        end
    end
end
local function save()
    local own, l = {}, {}
    for _, u in ipairs(R.LIST) do if d.owned[u.id] then own[#own + 1] = u.id end end
    l = { "pages=" .. d.pages, "day=" .. d.day, "games=" .. d.games, "owned=" .. table.concat(own, ","), "sel=" .. d.sel }
    for i, t in ipairs(d.teams) do
        local p = {}
        for c = 1, R.CELLS do if t.plan[c] then p[#p + 1] = c .. "." .. t.plan[c] end end
        l[#l + 1] = "team" .. i .. "=" .. table.concat(t.ids, ",")
        l[#l + 1] = "plan" .. i .. "=" .. table.concat(p, ",")
    end
    if d.role then l[#l + 1] = string.format("duel=%s,%s,%s,%s", d.role, d.kit, d.best, d.call == "0" and "0" or "1") end
    if d.bots > 0 then l[#l + 1] = "bots=" .. d.bots end
    local ok, e = pcall(o.write, table.concat(l, "\n") .. "\n")
    if not ok and o.out then o.out("!! 自走棋：棋谱没存上：%s", tostring(e)) end
end
local function D() if not d then load() end return d end
function B.reload() d = nil end
function B.pages() return D().pages end
function B.owns(id) return D().owned[id] == true end
function B.ownedN() return R.count(D().owned) end
function B.price(id) return B.PRICE[R.UNIT[id].cost] end
function B.unlock(id)
    if not good(id) or D().owned[id] then return false, "owned" end
    if d.pages < B.price(id) then return false, "pages" end
    d.pages, d.owned[id] = d.pages - B.price(id), true
    save()
    return true
end
-- 打完一局发残页。返回发了几张、其中每日首胜几张
local function give(n, won)
    local day, extra = o.today(), 0
    if won and D().day ~= day then d.day, extra = day, B.DAILY end
    D().pages, d.games = d.pages + n + extra, d.games + 1
    save()
    return n + extra, extra
end
function B.prize(rank) return give(B.PRIZE[rank] or 0, rank == 1) end
-- ---------------------------------------------------------------- 三阵对决：角色、套组、几局制；首胜和上面共用一次
function B.prizeDuel(won) return give(won and B.WIN or B.LOSE, won) end
local function kitOf(id) local k = o.SC and o.SC.KIT[id]; return k end
function B.canKit(id) local k = kitOf(id); return k ~= nil and D().pages >= k.price end      -- 这一场带得起吗
function B.payKit(id)      -- 开局付这一场的钱，返回付了几张
    if not B.canKit(id) then return 0 end
    local n = kitOf(id).price
    if n > 0 then d.pages = d.pages - n; save() end
    return n
end
function B.refund(n) if (n or 0) > 0 then D().pages = d.pages + n; save() end end      -- 没打成
function B.bots() return D().bots end      -- 联机房里加几个电脑（房主的）
function B.setBots(n) D().bots = n; save() end
function B.duel()      -- 上次选的：角色, 套组, 几局制, 开不开识破（存档里不认识的换成默认；残页不够 = 这场不带）
    local SC, d = o.SC, D()
    return SC.ROLE[d.role] and d.role or SC.ROLES[1].id, B.canKit(d.kit) and d.kit or SC.KITS[1].id, d.best == "5" and 5 or 3, d.call ~= "0"
end
function B.setDuel(role, kit, best, call)
    local a, b, c, e = B.duel()
    a, b, c = role or a, kit or kitOf(d.kit) and d.kit or b, best or c      -- 一时带不起的套组照样记着
    if call ~= nil then e = call end
    if not o.SC.ROLE[a] or not kitOf(b) then return false, "lock" end
    if kit and not B.canKit(kit) then return false, "pages" end
    d.role, d.kit, d.best, d.call = a, b, tostring(c), e and "1" or "0"
    save()
    return true
end

-- ---------------------------------------------------------------- 编队
function B.sel() return D().sel end
function B.pick(i) D().sel = i; save() end
function B.team(i) return D().teams[i or D().sel] end
local function at(t, id) for i, v in ipairs(t.ids) do if v == id then return i end end end
function B.has(id) return at(B.team(), id) ~= nil end
local function room(t, id)      -- 还放得下吗
    if not D().owned[id] then return false, "lock" end
    local u, c, k = R.UNIT[id], R.rosterFor(t.ids)
    if c[u.cost] >= R.SLOTS[u.cost] then return false, "cost" end
    if (k[u.origin] or 0) >= R.KIN_MAX then return false, "kin" end
    return true
end
function B.toggle(id)
    local t = B.team()
    local i = at(t, id)
    if i then
        table.remove(t.ids, i)
        for c, v in pairs(t.plan) do if v == id then t.plan[c] = nil; break end end
    else
        local ok, why = room(t, id)
        if not ok then return false, why end
        t.ids[#t.ids + 1] = id
    end
    save()
    return true
end
function B.clear() local t = B.team(); t.ids, t.plan = {}, {}; save() end
local function filled(ids)      -- 缺的从已解锁的里补（贵的先挑，阵营名额先满足它们）；补不出合规的 = 默认那 16 只
    local t = { ids = { table.unpack(ids) } }
    for cost = R.COSTS, 1, -1 do
        for _, u in ipairs(R.LIST) do if u.cost == cost and not at(t, u.id) and room(t, u.id) then t.ids[#t.ids + 1] = u.id end end
    end
    return R.rosterOk(t.ids, D().owned) and t.ids or { table.unpack(R.STARTER) }
end
function B.fill()
    local t = B.team()
    t.ids = filled(t.ids)
    for c, id in pairs(t.plan) do if not at(t, id) then t.plan[c] = nil end end
    save()
end
function B.ok() return R.rosterOk(B.team().ids, D().owned) end
function B.roster() return filled(B.team().ids) end      -- 没编满也能开打：缺的自动补
-- 阵型：第 c 格想放谁；再点一次同一只 = 拿掉
function B.setPlan(c, id)
    local t = B.team()
    if not id or t.plan[c] == id then t.plan[c] = nil; save(); return true end
    if not at(t, id) then return false, "team" end
    local n = 0
    for k, v in pairs(t.plan) do if v ~= id and k ~= c then n = n + 1; if R.UNIT[v].cost >= R.BOSS and R.UNIT[id].cost >= R.BOSS then return false, "boss" end end end
    if n >= B.PLAN then return false, "plan" end
    for k, v in pairs(t.plan) do if v == id then t.plan[k] = nil; break end end
    t.plan[c] = id
    save()
    return true
end
function B.plan() local t = {}; for c, id in pairs(B.team().plan) do t[c] = id end return t end
return B
end
