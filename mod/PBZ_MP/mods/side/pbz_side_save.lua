-- pbz_side_save.lua —— 横版存档（docs/SIDE_SCROLL.md「第二版」）
-- 模组自己记一份文件（收集到什么、开过哪些掉落点、身上装什么、打到哪、各关最好评价），不占游戏的存档槽。
-- 每次进关：真实进度拷进一次性槽（里武林 SAVE 的 trial），把背包换成空白新号 + 这份文件里的东西（P.mutate）。真实进度、里武林存档都不碰。
-- 场景里拿到的先记在内存，到下一个场景 / 过关时才写文件（用户 12-26："每次进一个新版面的时候自动存"）。
--
-- 东西的写法：w:主武器  s:影武  a:饰品（不带 AC_）  m:药  x:道具（Item_001 黑石 / Item_002 杀气琥珀 / FA_* 大型记忆之花）  c:收藏（文书 / 书页 / 书 / 宝藏 / 传记，名字在 NAMES）
-- P = require("pbz_side_save")(o)，o：G、ROY、STORY（里武林剧情模块，拿空白背包）、path（文件）、out、clock；io / FName / os_ 测试注入
return function(o)
local G, ROY = o.G, o.ROY
local out, clock = o.out, o.clock or os.clock
local IO, OS = o.io or io, o.os_ or os
local fname = o.FName or function(s) return FName(s) end
local P = {
    LEVEL = 30, MED_LEVEL = 6,      -- 兵器固定 30 级 + 铸魂（和试玩那次一样，不成长）
    START = { "w:Double", "w:Tang", "w:WoodenSwordHun", "s:BrutalAxe", "m:Hulu" },
    ACC2 = { Chaos = 1, Combo = 1, ElementRegen = 1, HealthResistance = 1, MagicWeapon = 1, MartialWeapon = 1, PerfectFrame = 1, PowerWeapon = 1, RandomDrink = 1,
             RangedWeapon = 1, ShachiWeapon = 1, SpiritShadow = 1, Stance = 1, UltimateCharge = 1 },      -- 上限 2 级的饰品，其余 1 级
    -- 开局就带着的中小型记忆之花（编号:花瓣）：不带的话血上限只有 850（满收集 3085），12-26 实测；大型那 10 朵是产出
    FLOWERS = "0201:12 0202:123 0203:123 0206:34 0301:123 0303:1 0304:123 0401:123 0502:1 0503:1234 0505:123 0600:12345 0601:123 0602:2 0701:123 0702:1234 0704:123 0804:123 1100:1 1201:1234 1300:1 1301:123 1803:123 1804:12",
    STONE = "x:Item_001", AMBER = "x:Item_002", MULTI_MAX = 10,
    LOOT_VER = "4",      -- 产出表重排过就加一：开过的掉落点作废（可以重新拿没有的），已经收集到的东西都留着
    COLLECT = 0,
}
local function blank()
    return { got = {}, drops = {}, clear = {}, open = {}, run = nil, tour = { path = {}, letters = {}, to = {} },
             eq = { main = { "Double", "Tang" }, sub = { "BrutalAxe", "None" }, acc = {}, top = "None", bot = "Hulu", mi = 0, si = 0 } }
end
local D = blank()
for _, c in ipairs(P.START) do D.got[c] = 1 end

-- ---------------------------------------------------------------- 文件
local function split(s, sep) local t = {}; for x in (s .. sep):gmatch("(.-)" .. (sep == "|" and "%|" or sep)) do t[#t + 1] = x end return t end
local function keys(m) local t = {}; for k in pairs(m) do t[#t + 1] = k end; table.sort(t); return t end
function P.dump()
    local L = { "v=1", "loot=" .. P.LOOT_VER }
    for _, k in ipairs(keys(D.got)) do L[#L + 1] = "item=" .. k .. "|" .. D.got[k] end
    for _, k in ipairs(keys(D.drops)) do L[#L + 1] = "drop=" .. k end
    for _, k in ipairs(keys(D.open)) do L[#L + 1] = "open=" .. k end
    for _, k in ipairs(keys(D.clear)) do local c = D.clear[k]; L[#L + 1] = string.format("clear=%s|%s|%.0f|%.0f", k, c.rank, c.sec, c.n) end
    local e, a = D.eq, {}
    for i = 1, 6 do a[i] = e.acc[i] or "None" end
    L[#L + 1] = string.format("eq=%s|%s|%s|%s|%s|%.0f|%.0f", table.concat(e.main, ","), table.concat(e.sub, ","), table.concat(a, ","), e.top, e.bot, e.mi, e.si)
    local r = D.run
    if r then L[#L + 1] = string.format("run=%s|%s|%s|%.0f|%.0f|%.0f|%.0f|%s|%.4f", r.lv, r.sc, table.concat(r.route, ","), r.lives, r.downs, r.cont, r.sec, r.hard, r.hurt or 0) end
    local t = D.tour
    if #t.path > 0 then L[#L + 1] = string.format("tour=%s|%s|%s", table.concat(t.path, ","), table.concat(keys(t.letters), ","), table.concat(t.to or {}, ",")) end
    L[#L + 1] = "end=1"      -- 没有这一行 = 没写完
    return table.concat(L, "\n") .. "\n"
end
function P.parse(s)
    if not (s and s:find("v=1", 1, true) and s:find("\nend=1", 1, true)) then return nil end
    local d, ver = blank(), "2"
    for line in s:gmatch("[^\r\n]+") do
        local k, v = line:match("^(%w+)=(.*)$")
        local f = v and split(v, "|") or {}
        if k == "item" then d.got[f[1]] = tonumber(f[2]) or 1
        elseif k == "loot" then ver = v
        elseif k == "drop" then d.drops[v] = true
        elseif k == "open" then d.open[v] = true
        elseif k == "clear" then d.clear[f[1]] = { rank = f[2], sec = tonumber(f[3]) or 0, n = tonumber(f[4]) or 1 }
        elseif k == "eq" and #f >= 7 then
            d.eq = { main = split(f[1], ","), sub = split(f[2], ","), acc = split(f[3], ","), top = f[4], bot = f[5], mi = tonumber(f[6]) or 0, si = tonumber(f[7]) or 0 }
        elseif k == "tour" and #f >= 3 then
            local function list(x) return x ~= "" and split(x, ",") or {} end
            d.tour = { path = list(f[1]), letters = {}, to = list(f[3]) }
            for _, x in ipairs(list(f[2])) do d.tour.letters[x] = true end
        elseif k == "run" and #f >= 8 then
            d.run = { lv = f[1], sc = f[2], route = f[3] ~= "" and split(f[3], ",") or {}, lives = tonumber(f[4]) or 3, downs = tonumber(f[5]) or 0, cont = tonumber(f[6]) or 0, sec = tonumber(f[7]) or 0, hard = f[8], hurt = tonumber(f[9]) or 0 }
        end
    end
    if ver ~= P.LOOT_VER then d.drops = {} end
    for _, c in ipairs(P.START) do d.got[c] = d.got[c] or 1 end
    return d
end
local function slurp(path) local f = IO.open(path, "r"); if not f then return nil end local s = f:read("*a"); f:close(); return s end
function P.load()
    for _, path in ipairs({ o.path, o.path .. ".bak" }) do
        local s = slurp(path)
        local d = P.parse(s)
        if d then D = d; P.D = D; out("横版存档：读到 %s，收集 %d 样", path == o.path and "存档" or "备份", P.count()); return true end
        if s then out("!! 横版存档：%s 不完整，换备份", path) end
    end
    return false
end
function P.write(why)
    P.readEquip()
    local ok, err = pcall(function()
        local s = P.dump()
        local f = assert(IO.open(o.path .. ".new", "w"))
        f:write(s); f:close()
        assert(slurp(o.path .. ".new") == s, "写完读回不一样")
        if slurp(o.path) then OS.remove(o.path .. ".bak"); assert(OS.rename(o.path, o.path .. ".bak")) end
        assert(OS.rename(o.path .. ".new", o.path))
    end)
    out("%s横版存档：%s（%s），收集 %d 样", ok and "" or "!! ", ok and "已存" or ("没存上：" .. tostring(err)), tostring(why), P.count())
    return ok
end
function P.reset() D = blank(); P.D = D; for _, c in ipairs(P.START) do D.got[c] = 1 end; return P.write("重新开始") end
P.D = D

-- ---------------------------------------------------------------- 收集
function P.has(c) return (D.got[c] or 0) > 0 end
function P.count() local n = 0; for _, v in pairs(D.got) do n = n + v end return n end
function P.triple()      -- 黑石、琥珀、大型花各几个
    local f = 0
    for k in pairs(D.got) do if k:find("^x:FA_") then f = f + 1 end end
    return D.got[P.STONE] or 0, D.got[P.AMBER] or 0, f
end
function P.claimed(id) return D.drops[id] == true end
local KIND = { w = "weapon", s = "shachi", a = "accessory", m = "medicine", x = "prop", c = "prop" }
local NAMES = o.NAMES or {}; P.NAMES = NAMES
for _ in pairs(NAMES) do P.COLLECT = P.COLLECT + 1 end
local function part(c) local k, id = c:match("^(%a):(.+)$"); return k, k == "a" and "AC_" .. id or id end
P.part = part
local LABEL = { w = { "主武器 ", "Weapon: " }, s = { "影武 ", "Phantom Edge: " }, a = { "饰品 ", "Accessory: " }, m = { "药 ", "Medicine: " } }
function P.label(c) local l = LABEL[c:sub(1, 1)]; return (l and o.T(l[1], l[2]) or "") .. P.name(c) end      -- 掉落提示用：写明是什么
function P.name(c)
    local k, id = part(c)
    if c == P.STONE then return o.T("黑石", "Black Stone") elseif c == P.AMBER then return o.T("杀气琥珀", "Sha-Chi Amber")
    elseif k == "x" then return o.T("大型记忆之花", "Memory Flower")
    elseif k == "c" then local n = NAMES[id]; return n and o.T(n[1], n[2]) or id end
    local ok, n = pcall(ROY.itemName, KIND[k], id)
    return ok and n or id
end

-- ---------------------------------------------------------------- 背包：现场加一件 / 读身上装的
local function bp() local ok, b = pcall(function() return G.backpack and G.backpack() end); return ok and b and G.valid(b) and b or nil end
local function nm(v)
    local okG, x = pcall(function() return v:get() end)
    if okG and x ~= nil then v = x end
    if type(v) == "string" then return v end
    local ok, s = pcall(function() return v:ToString() end)
    return ok and s or "None"
end
local function arr(a, n) local t = {}; pcall(function() a:ForEach(function(_, v) t[#t + 1] = nm(v) end) end); while #t < n do t[#t + 1] = "None" end return t end
local FULL = {
    w = function(b, id) local e = b.MainWeaponInfos:Find(fname(id)):get(); e.WeaponLevel = P.LEVEL; e.bAlreadySnapSoul = id ~= "WoodenSwordHun" end,      -- 木剑没有铸魂
    s = function(b, id) local e = b.ShaqiWeaponInfos:Find(fname(id)):get(); e.ShaChiWeaponLevel = P.LEVEL; e.bAlreadySnapSoul = true end,
    a = function(b, id) b.Accessories:Find(fname(id)):get().CurrentLevel = P.ACC2[id:sub(4)] and 2 or 1 end,
    m = function(b, id) b.MedicineInfos:Find(fname(id)):get().CurrentLevel = P.MED_LEVEL end,
}
local function give(c)
    local k, id = part(c)
    if not KIND[k] then return false, "写法不对" end
    local ok, r = pcall(ROY.grantLocal, KIND[k], id, 1)
    if not (ok and r) then return false, "没加进背包：" .. tostring(r) end
    if k == "a" then P.closing = clock() + 3.0 end      -- 新饰品游戏一定弹拾取界面，每帧看着关（P.step）
    if FULL[k] then
        local b = bp()
        local okF, e = pcall(function() FULL[k](b, id) end)      -- 先定满级再装上，装的时候游戏按这个等级挂效果
        if not okF then return true, "等级没写上：" .. tostring(e) end
    end
    return true
end
-- 开一个掉落点：返回 新拿到的名字列表；已经拿过 = nil
function P.claim(id, list)
    if D.drops[id] then return nil end
    D.drops[id] = true
    local names, log = {}, {}
    for _, c in ipairs(list) do
        local multi = c == P.STONE or c == P.AMBER
        if (multi and (D.got[c] or 0) < P.MULTI_MAX) or (not multi and not P.has(c)) then
            local ok, why = give(c)
            D.got[c] = (D.got[c] or 0) + 1      -- 没加进背包也记着：下次进关按这份重拼，补得回来
            names[#names + 1] = P.label(c)
            log[#log + 1] = c .. (ok and "" or " !!") .. (why and "（" .. why .. "）" or "")
        end
    end
    out("横版掉落 %s：%s", id, table.concat(log, "，"))
    return names
end
function P.step()
    if not P.closing then return end
    if clock() > P.closing then P.closing = nil; return end
    if ROY.pickupCloseStep then pcall(ROY.pickupCloseStep) end
end
function P.readEquip()
    local b = o.inSide and o.inSide() and bp() or nil      -- 只在横版的号里读，别把真实角色的装备记进来
    if not b then return false end
    local main, sub = arr(b.MainWeapons, 2), arr(b.ShaqiWeapons, 2)
    if main[1] == "None" and main[2] == "None" then return false end      -- 读不到 / 正在换：留着原来的
    local e = { main = main, sub = sub, acc = arr(b.AssemblyAccessory, 6), top = nm(b.TopMedicineID), bot = nm(b.BottomMedicineID),
                mi = tonumber(b.CurrentWeaponIndex) or 0, si = tonumber(b.CurrentShaqiWeaponIndex) or 0 }
    D.eq = e
    return true
end
function P.refill()      -- 身上两格药补满
    if not ROY.medFill then return end
    for _, id in ipairs({ D.eq.top, D.eq.bot }) do if id and id ~= "None" and id ~= "" then pcall(ROY.medFill, id) end end
end

-- ---------------------------------------------------------------- 拼号：真实进度的拷贝换成横版的背包（J = 剧情模块的 JSON 工具）
function P.mutate(save, J)
    local stamp = os.date("%Y.%m.%d-%H.%M.%S")
    local N = function(n) return math.tointeger(math.floor(n)) end
    local inv = J.decode((o.STORY.BLANK_INVENTORY:gsub("@NOW@", stamp)))
    local function new(map, id, t)
        local e = J.obj()
        J.set(e, "DirtyTime", stamp); J.set(e, "HasUIRedPoint", false); J.set(e, "AcquiredCycle", N(0))
        for _, kv in ipairs(t) do J.set(e, kv[1], kv[2]) end
        J.set(map, id, e)
    end
    local M, S, A, X, I = J.obj(), J.obj(), J.obj(), J.obj(), J.get(inv, "InventoryInfos")
    for _, c in ipairs(keys(D.got)) do
        local k, id = part(c)
        if k == "w" then new(M, id, { { "DateTime", stamp }, { "WeaponLevel", N(P.LEVEL) }, { "AlreadySnapSoul", N(id == "WoodenSwordHun" and 0 or 1) }, { "FirstAcquiredCycle", N(0) } })
        elseif k == "s" then new(S, id, { { "ShaChiWeaponLevel", N(P.LEVEL) }, { "AlreadySnapSoul", true }, { "FirstAcquiredCycle", N(0) }, { "SnapSoulCycle", N(0) } })
        elseif k == "a" then new(A, id, { { "CurrentLevel", N(P.ACC2[id:sub(4)] and 2 or 1) } })
        elseif k == "m" then new(X, id, { { "CurrentLevel", N(P.MED_LEVEL) }, { "AlreadyHasUIRedPoint", false }, { "CurrentTime", N(3) }, { "MaxTime", N(3) }, { "BuffRemainTime", N(0) } })
        elseif k == "x" or k == "c" then new(I, id, { { "CurrentAmount", N(D.got[c]) }, { "MaxAmount", N(k == "c" and 1 or 10) }, { "FirstAddTime", stamp } }) end
    end
    for fl, ps in P.FLOWERS:gmatch("(%d+):(%d+)") do
        local function put(id) local e = J.obj(); J.set(e, "CurrentAmount", N(1)); J.set(e, "MaxAmount", N(1)); J.set(e, "FirstAddTime", stamp); J.set(e, "DirtyTime", stamp); J.set(e, "AcquiredCycle", N(0)); J.set(I, id, e) end
        put("FA_" .. fl)
        for n in ps:gmatch("%d") do put("F_" .. fl .. n) end
    end
    J.set(inv, "MainWeaponInfos", M); J.set(inv, "ShaChiWeaponInfo", S); J.set(inv, "AccessoryInfos", A); J.set(inv, "MedicineInfos", X)
    local function list(t, pre, n)      -- 装备栏：没收集到的一律空着
        local a = J.arr()
        for i = 1, n do local id = t[i] or "None"; J.push(a, id ~= "None" and P.has(pre .. (pre == "a:" and id:gsub("^AC_", "") or id)) and id or "None") end
        return a
    end
    local e = D.eq
    local mains = list(e.main, "w:", 2)
    if mains[1] == "None" and mains[2] == "None" then mains[1] = "Double" end
    local mi = mains[e.mi + 1] and mains[e.mi + 1] ~= "None" and e.mi or (mains[1] ~= "None" and 0 or 1)
    J.set(inv, "MainWeapons", mains); J.set(inv, "CurrentWeaponIndex", N(mi)); J.set(inv, "CurrentMainWeaponID", mains[mi + 1])
    J.set(inv, "ShaqiWeapons", list(e.sub, "s:", 2)); J.set(inv, "CurrentShaqiWeaponIndex", N(e.si))
    J.set(inv, "AccessoryIDs", list(e.acc, "a:", 6))
    J.set(inv, "TopMedicine", P.has("m:" .. e.top) and e.top or "None"); J.set(inv, "BottomMedicine", P.has("m:" .. e.bot) and e.bot or "None")
    J.set(inv, "HasTriggeredFirstTwoMedicines", true)
    J.set(save, "Inventory", inv)
    for tree, on in pairs({ AbilityNode_RenewalHun = 1, AbilityNode_RenewalHun_Climax = 0 }) do      -- 动作类天赋全开（同登楼），榕树之心那棵全关
        local t = J.get(save, tree)
        local nodes = J.isObj(t) and J.get(t, "AbilityNodes")
        if J.isObj(nodes) then for _, k in ipairs(J.keys(nodes)) do J.set(nodes, k, N(k:match("8$") and 0 or on)) end end
    end
    local pl = J.get(save, "Player")
    if J.isObj(pl) then J.set(pl, "Dust", N(0)); J.set(pl, "UltimateCharge", N(0)); J.set(pl, "UltimateChargeCount", N(1)); J.set(pl, "SpiritShadow", N(6)) end
end
return P
end
