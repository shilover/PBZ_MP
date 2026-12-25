-- pbz_tower_body.lua —— 登楼里我自己的成长（docs/TOWER.md §3、§4）：临时存档怎么改、武器等级 / 铸魂、属性、药、三选一
-- 只动临时槽 PBZMP_Tower 里的角色（一次性、不保存），真实进度一个字不碰。
-- 12-23 在游戏里实测过的写法：
--   · 等级：背包 MainWeaponInfos[id].WeaponLevel / ShaqiWeaponInfos[id].ShaChiWeaponLevel 直接写，铸魂 = bAlreadySnapSoul
--   · 只写数字，手上那把的伤害效果 / 招式解锁不变；PushEquippedWeapons（原样那几件）→ 隔一会 PopEquippedWeapons，游戏自己按新等级重挂
--   · 属性只能走 G.attrModSet（游戏自己的改属性函数），直接写内存会被重算掉
--
-- B = require("pbz_tower_body")(o)，o：G、R（规则）、KIT（里武林的药接口）、out、now、FName（测试注入）
return function(o)
local G, R, KIT = o.G, o.R, o.KIT
local out, now = o.out or function() end, o.now
local fname = o.FName or function(s) return FName(s) end
local B = {
    POP_SEC = 0.7,             -- Push 之后多久 Pop（同一帧会装乱）
    POP_TRIES = 5,
    dealt = {}, hits = {},
    perks = {}, potBonus = 0, potBase = 3, grown = 0,
    bind = 0,                  -- 这一局带的束缚（R.BINDS 的编号）：血上限、药在这里管，饰品 / 加时在 pbz_tower，伤害在 pbz_tower_mobs
}
-- 全部主武器 / 影武 / 饰品 / 药（存档 ID；真实满收集存档里的那一套）
B.WEAPONS = { "Tang", "WoodenSwordHun", "Double", "IronBlade", "Long", "GuiTouBlade", "ChiZheCanJian", "ZhanMaBlade", "SnakeDual", "RenOuQingTongJian",
    "YuuBlade", "LuanYing", "PoJun", "DualHook", "TianShaShuangYue", "SlitheringSword", "BaiShanShuangJian", "HorizontalBlade", "JadeDualChakram",
    "BaiYing", "RenOuYanYueDao", "CiGuHunDun", "Jigsaw", "FangHuaXieShan", "ZiMingJian" }
B.SHADOWS = { "BrutalAxe", "ShachiHook", "TieGongZhuQuanTao", "UnnamedBow", "MiaoShouFeiDao", "ZhuoBiDun", "KuYeSiZhuChuan", "CaoOuSiXian", "CuiXinPiPa",
    "HuoLiuXing", "TanLang", "YouLongTou", "ThunderSpear", "HuangJinHuoChong", "LionHead", "DuYanGong", "YouLongCha", "JinGua", "JianKeZhaoJiLing",
    "NiTouche", "MoJian", "XueDiZi", "XuKongHuaShan", "TigerCannon" }
B.ACCS = { "ActHit", "AnimMovement", "Attack", "BigHit", "Bleed", "BreakAttack", "BreakDrink", "BreakRecover", "BreakRegen", "BreakShield", "Chaos", "Combo",
    "Control", "Counter", "Deflect", "Double", "Drink", "DrinkCost", "Electrified", "ElementRegen", "Elemental", "EvadePhantom", "Execution",
    "ExecutionSwitchCool", "Frost", "Health", "HealthResistance", "HeavyAttackCost", "HeavyAttackDamage", "HeavyAttackShachi", "Ignite", "Long", "Loot",
    "LowHealth", "LowShachi", "MagicWeapon", "MartialWeapon", "PerfectFrame", "Poison", "PoisonRegen", "PowerWeapon", "RandomDrink", "Ranged",
    "RangedWeapon", "ResistBleed", "ResistFire", "ResistIce", "ResistNonBreak", "ResistPoison", "ResistRanged", "ResistThunder", "Rider", "Shachi",
    "ShachiAttack", "ShachiCool", "ShachiRegen", "ShachiWeapon", "SpiritShadow", "Stance", "Stealth", "SummonDuration", "SwitchEndure", "Tang",
    "TimerEndure", "UltimateBreak", "UltimateCharge" }
B.MEDS = { "Hulu", "NingFengDan", "FeiJiu", "Kuye", "RongQi", "JinJiHeJi", "Medicine_Recover", "Medicine_ResistanceElement", "Medicine_Duration",
    "Medicine_UltimateCharge", "Medicine_Interrupt", "Medicine_Attack", "Medicine_Ghost", "GuiShen", "Medicine_ShachiAttack", "Medicine_Element",
    "Medicine_AdditionalRecover" }
B.MED_LEVEL = 3                -- 药的强化等级，所有人一样
B.DIFFICULTY = 3               -- 逆天者（精防窗口等），所有人一样

local function valid(a) return a ~= nil and G.valid(a) end
local function bp() local ok, b = pcall(function() return G.backpack and G.backpack() end); return ok and valid(b) and b or nil end
local function nm(v)
    local okG, x = pcall(function() return v:get() end)
    if okG and x ~= nil then v = x end
    if type(v) == "string" then return v end
    local ok, s = pcall(function() return v:ToString() end)
    return ok and s or nil
end
local function slots(arr)
    local t = {}
    pcall(function() arr:ForEach(function(i, v) t[#t + 1] = nm(v) or "None" end) end)
    return t
end

-- ---------------------------------------------------------------- 临时存档：把真实进度的拷贝改成登楼开局（J = 剧情模块的 JSON 工具）
-- 所有人起点一样：兵器 1 级没铸魂、饰品 1 级、属性道具清零、动作类天赋全开。查不到的块就新建 / 跳过，不报错
function B.mutate(save, J)
    local inv = J.get(save, "Inventory")
    if not J.isObj(inv) then error("存档没有 Inventory", 0) end
    local stamp = os.date("%Y.%m.%d-%H.%M.%S")
    local function objOf(parent, k)
        local v = J.get(parent, k)
        if not J.isObj(v) then v = J.obj(); J.set(parent, k, v) end
        return v
    end
    local function keyOf(map, id)      -- 存档里 id 大小写不统一（Kuye / KuYe）
        if J.get(map, id) ~= nil then return id end
        for _, k in ipairs(J.keys(map)) do if k:lower() == id:lower() then return k end end
        return id
    end
    local function fill(map, ids, make)
        for _, id in ipairs(ids) do
            local k = keyOf(map, id)
            local e = J.get(map, k)
            if not J.isObj(e) then
                e = J.obj()
                J.set(e, "DirtyTime", stamp); J.set(e, "HasUIRedPoint", false); J.set(e, "AcquiredCycle", 0)
                J.set(map, k, e)
            end
            make(e)
        end
    end
    fill(objOf(inv, "MainWeaponInfos"), B.WEAPONS, function(e)
        if J.get(e, "DateTime") == nil then J.set(e, "DateTime", stamp); J.set(e, "FirstAcquiredCycle", 0) end
        J.set(e, "WeaponLevel", 1); J.set(e, "AlreadySnapSoul", 0)
        if J.get(e, "ReincarnationCount") ~= nil then J.set(e, "ReincarnationCount", 0) end
    end)
    fill(objOf(inv, "ShaChiWeaponInfo"), B.SHADOWS, function(e)
        if J.get(e, "FirstAcquiredCycle") == nil then J.set(e, "FirstAcquiredCycle", 0); J.set(e, "SnapSoulCycle", 0) end
        J.set(e, "ShaChiWeaponLevel", 1); J.set(e, "AlreadySnapSoul", false)
        if J.get(e, "ReincarnationCount") ~= nil then J.set(e, "ReincarnationCount", 0) end
    end)
    local accs = {}
    for i, a in ipairs(B.ACCS) do accs[i] = "AC_" .. a end
    fill(objOf(inv, "AccessoryInfos"), accs, function(e) J.set(e, "CurrentLevel", 1) end)
    fill(objOf(inv, "MedicineInfos"), B.MEDS, function(e)
        J.set(e, "CurrentLevel", B.MED_LEVEL); J.set(e, "CurrentTime", 0); J.set(e, "BuffRemainTime", 0)
        if J.get(e, "MaxTime") == nil then J.set(e, "MaxTime", 3); J.set(e, "AlreadyHasUIRedPoint", false) end
    end)
    J.set(inv, "HasTriggeredFirstTwoMedicines", true)
    -- 加属性的道具（黑石 / 杀气琥珀 / 记忆之花）整条删掉：属性由模组按 Boss 数给。
    -- 12-23 实测：记忆之花的加成（血上限、异常积累上限 ×3.63）按花瓣 F_* 数，只把整朵 FA_* 清零不够
    local items = J.get(inv, "InventoryInfos")
    if J.isObj(items) then
        local rm = {}
        for _, k in ipairs(J.keys(items)) do if k == "Item_001" or k == "Item_002" or k:match("^FA?_%d+$") then rm[#rm + 1] = k end end
        for _, k in ipairs(rm) do J.del(items, k) end
    end
    for tree, on in pairs({ AbilityNode_RenewalHun = 1, AbilityNode_RenewalHun_Climax = 0 }) do      -- 动作类天赋全开；榕树之心那棵全关
        local t = J.get(save, tree)
        local nodes = J.isObj(t) and J.get(t, "AbilityNodes")
        if J.isObj(nodes) then for _, k in ipairs(J.keys(nodes)) do J.set(nodes, k, k:match("8$") and 0 or on) end end
    end
    local gs = J.get(save, "PBZGameSystem")
    if J.isObj(gs) then J.set(gs, "DifficultModeByte", B.DIFFICULTY) end
    local pl = J.get(save, "Player")
    if J.isObj(pl) then J.set(pl, "UltimateCharge", 0); J.set(pl, "UltimateChargeCount", 1); J.set(pl, "SpiritShadow", 6) end
end

-- ---------------------------------------------------------------- 武器等级 / 铸魂
local function writeLevels(lv, snap)
    local b = bp()
    if not b then return nil, "没有背包" end
    local n = 0
    local ok, err = pcall(function()
        b.MainWeaponInfos:ForEach(function(k, v)
            local e = v:get()
            e.WeaponLevel = lv
            if nm(k) ~= "WoodenSwordHun" then e.bAlreadySnapSoul = snap end      -- 木剑没有铸魂
            n = n + 1
        end)
        b.ShaqiWeaponInfos:ForEach(function(_, v)
            local e = v:get()
            e.ShaChiWeaponLevel = lv
            e.bAlreadySnapSoul = snap
            n = n + 1
        end)
    end)
    if not ok then return nil, tostring(err) end
    return n
end
local function hasSnapshot(b) local ok, v = pcall(function() return b:HasEquippedWeaponsSnapshot() end); return ok and v == true end
local pend = nil      -- { at, tries }：Push 过了，到点 Pop
-- 防御 + B 特殊技的解锁：直接写等级 + 重装配装不会挂（12-23 用户：升到 30 还是放不出来），按等级自己补（基础包 G.guardBFix）
local perDue, perAt, perSaid = false, -1e9, nil
function B.persistStep(p1, tn)      -- 有没补上的就 1 秒试一次（类可能还没加载完），都在了就停，下次升级 / 开打再看
    if not perDue or tn - perAt < 1.0 or not valid(p1) or not G.guardBFix then return end
    perAt = tn
    local new, miss = G.guardBFix(p1, function() return B.lv end)
    if not new then return end
    if new > 0 then out("登楼：防御 + B 特殊技解锁到第 %d 档（补了 %d 个）", math.min(3, math.floor((B.lv or 0) / 10)), new) end
    if miss > 0 and perSaid ~= B.lv then perSaid = B.lv; out("!! 登楼：防御 + B 特殊技还差 %d 个没挂上，继续试", miss) end
    perDue = miss > 0
end
function B.persistCheck() perDue, B.dmgDue = true, true end
-- 重装配装：Push 那几件，隔一会 Pop，游戏自己按新等级 / 铸魂重挂。
-- 12-23 双开实测：手上那把在原位置再装一次，游戏当成没变、不重建 —— 等级的效果会更新，铸魂后的形态（绝影 / 黑魔伤 / 炽刃 / 醉剑）不会。
-- swap = 两把对调着 Push（只有一把就临时放一把别的），Pop 回来时两把都重建。手上会闪一下，所以只在铸魂时用
local redo = 0
local function rearm(tn, swap)
    local b = bp()
    if pend or not b or hasSnapshot(b) then return end      -- 上一次还没换回来：等它 Pop 完，那时按新等级挂
    local okP, e = pcall(function()
        local ids, m, s = slots(b.MainWeapons), {}, {}
        if swap then
            for i = 1, 2 do if (ids[i] or "None") == "None" then ids[i] = ids[3 - i] == "Tang" and "Double" or "Tang" end end
            ids[1], ids[2] = ids[2], ids[1]
        end
        for i, id in ipairs(ids) do m[i] = fname(id) end
        for i, id in ipairs(slots(b.ShaqiWeapons)) do s[i] = fname(id) end
        b:PushEquippedWeapons(m, s, tonumber(b.CurrentWeaponIndex) or 0, tonumber(b.CurrentShaqiWeaponIndex) or 0)
    end)
    if okP then pend = { at = tn + B.POP_SEC, tries = 0 }
    else out("!! 登楼：重装配装没成（等级已写，手上那把下次换武器才生效）：%s", tostring(e)) end
end
function B.busy() return pend ~= nil end
function B.setLevels(lv, snap, why)
    if B.lv == lv and B.snap == snap then return true end
    local n, err = writeLevels(lv, snap)
    if not n then out("!! 登楼：武器等级没写上（%s）：%s", tostring(why), tostring(err)); return false end
    local was = B.snap
    B.lv, B.snap = lv, snap
    perDue = true
    out("登楼：主武器和影武 %d 把升到 %d 级%s（%s）", n, lv, snap and "、已铸魂" or "", tostring(why))
    redo = snap and 1 or 0
    rearm(now(), snap and not was)
    return true
end
function B.step(tn, rest)      -- rest = 现在不在打（层间 / 选强化 / 休息层）
    if B.redoDue and rest and not pend then
        B.redoDue, redo = nil, redo - 1
        out("登楼：手上的武器没换成铸魂后的样子，再重装一次")
        rearm(tn, true)
    end
    if not pend or tn < pend.at then return end
    local b = bp()
    if not b then pend = nil; return end
    pend.tries = pend.tries + 1
    local ok, e = pcall(function() b:PopEquippedWeapons() end)
    if not hasSnapshot(b) then pend, B.dmgDue = nil, true; return end
    if pend.tries >= B.POP_TRIES then
        out("!! 登楼：配装没换回来（%s）", ok and "快照还在" or tostring(e))
        pend = nil
    else pend.at = tn + 0.5 end
end

-- ---------------------------------------------------------------- 主武器伤害拉平（R.WEAPON_DMG）
-- 12-23 14:45 在游戏里实测：改配置 Weapon Attack Multipliers 的 PhysicalDamage，伤害当场按比例变、不用重装，破防不变。
-- 配置是所有玩法共用的内存对象：只改装着的（没装的多半没加载，找不到的对象 StaticFindObject 一次约 31 毫秒），收尾全部改回
local cfgObj = o.cfgObj or function(path) return StaticFindObject(path) end
local PHYS = "Damage.Attack.Target.PhysicalDamage"
local dmgSig, dmgAt, dmgTry, dmgOn = nil, -1e9, 0, {}
local function physSet(c, v, force)      -- 返回 写成了没, 原来的值；force = 不管现在是多少都写（改回用）
    local obj = cfgObj(c.path)
    if not valid(obj) then return nil, "配置没加载" end
    local cur, ok
    local okF, err = pcall(function()
        obj["Weapon Attack Multipliers"]:ForEach(function(k, x)
            if k:get().TagName:ToString() ~= PHYS then return end
            cur = tonumber(x:get())
            if cur and math.abs(cur - v) < 1e-4 then ok = true
            elseif cur and (force or math.abs(cur - c.was) < 1e-4) then
                x:set(v)
                ok = math.abs((tonumber(x:get()) or -1) - v) < 1e-4
            end
        end)
    end)
    if not okF then return false, tostring(err) end
    return ok == true, cur and string.format("%.3f", cur) or "没有物理这一项"
end
local function short(c) return c.path:match("[^.]+$") end
function B.dmgStep(tn)      -- 装着的主武器变了 / 铸魂了 / 重装完：把该改的改上；没加载好的 1 秒后再试，最多 5 次
    if pend or not B.lv or tn - dmgAt < 0.5 then return end
    dmgAt = tn
    local b = bp()
    if not b then return end
    local ids = slots(b.MainWeapons)
    local sig = table.concat(ids, ",") .. (B.snap and "+" or "")
    if sig ~= dmgSig or B.dmgDue then dmgSig, dmgTry, B.dmgDue = sig, 5, nil end      -- dmgDue = 刚重装完 / 开打：配置可能重新加载成原版了，再核对一次
    if dmgTry <= 0 then return end
    dmgTry, dmgAt = dmgTry - 1, tn + 0.5
    local miss = {}
    for _, id in ipairs(ids) do
        local c = R.weaponDmg(id, B.snap)
        if c then
            local ok, was = physSet(c, c.want)
            if ok then
                if not dmgOn[c.path] then dmgOn[c.path] = c; out("登楼：%s 伤害系数 %.2f → %.2f（主武器拉平）", short(c), c.was, c.want) end
            else miss[#miss + 1] = short(c) .. "：" .. tostring(was) end
        end
    end
    if #miss == 0 then dmgTry = 0
    elseif dmgTry == 0 then
        if redo > 0 then B.redoDue = true end
        out("!! 登楼：主武器拉平没改成：%s", table.concat(miss, "；"))
    end
end
function B.dmgBack()      -- 全部改回原版；配置已经卸载的不用管（下次加载就是原版）
    local n, bad = 0, {}
    for _, c in pairs(dmgOn) do
        local ok, why = physSet(c, c.was, true)
        if ok then n = n + 1 elseif ok == false then bad[#bad + 1] = short(c) .. "：" .. tostring(why) end
    end
    if next(dmgOn) then out("%s登楼：主武器伤害系数改回原版 %d 把%s", #bad > 0 and "!! " or "", n, #bad > 0 and ("；没改回的：" .. table.concat(bad, "；")) or "") end
    dmgOn, dmgSig, dmgAt, dmgTry = {}, nil, -1e9, 0
end

-- 屏幕上写的兵器等级：问游戏手上这把现在几级（不是模组自己记的），读不到才用记的
local lvAt, lvNow = -1e9, nil
function B.weaponLv()
    if now() - lvAt < 0.5 then return lvNow or B.lv end
    lvAt, lvNow = now(), nil
    local b = bp()
    local id = b and nm(b.CurrentMainWeaponID)
    if id and id ~= "None" and G.weaponLevel then
        local n = tonumber((G.weaponLevel(id, true)))
        if n and n > 0 then lvNow = math.floor(n) end
    end
    return lvNow or B.lv
end

-- ---------------------------------------------------------------- 属性
-- 写的是底数：天赋 / 饰品还会在上面加，所以现值不等于 v 不算失败，看底数
local function setAttr(p1, k, v)
    local ok, r, why = pcall(G.attrModSet, p1, k, v)
    if ok and r then return true end
    local _, base = G.attrOf(p1, k)
    if ok and tonumber(base) and math.abs(base - v) < 0.01 then return true end
    return false, tostring(ok and why or r)
end
B.setAttr = setAttr
function B.applyStats(p1, n, full, why)      -- n = 拿了几次成长；full = 血 / 杀气补满（开局），否则只补多出来的那截
    if not valid(p1) then return false end
    local want, bad, was = R.stats(n), {}, tonumber((G.attrOf(p1, "Health_Max"))) or 0
    want.Health_Max = math.floor(want.Health_Max * R.bindVal(B.bind, "hp") / 100 + 0.5)
    for k, v in pairs(want) do
        local ok, e = setAttr(p1, k, v)
        if not ok then bad[#bad + 1] = k .. "：" .. e end
    end
    local mx = tonumber((G.attrOf(p1, "Health_Max"))) or want.Health_Max
    local hp = tonumber((G.attrOf(p1, "Health"))) or 0
    setAttr(p1, "Health", full and mx or math.min(mx, hp + math.max(0, mx - was)))
    if full then setAttr(p1, "Shachi", tonumber((G.attrOf(p1, "Shachi_Max"))) or want.Shachi_Max) end
    B.grown = n
    out("%s登楼：属性按 %d 次成长（%s）：攻 %d、血 %d、杀气 %d%s", #bad > 0 and "!! " or "", n, tostring(why), want.Attack, want.Health_Max, want.Shachi_Max,
        #bad > 0 and ("；对不上的：" .. table.concat(bad, "，")) or "")
    return #bad == 0
end
-- 记忆之花的加成还在身上就摘掉（删了花瓣本来不该有；游戏进场后约 1–3 秒才按背包挂，所以休息时一直看着）
B.EXTRA = { GE_SmallMemoryFlower = true, GE_MediumMemoryFlower = true, GE_LargeMemoryFlower = true }
local cleanAt, slotSaid = -1e9, false
function B.clean(p1, full)
    if not (valid(p1) and G.geFind) or (not full and now() - cleanAt < 2.0) then return 0 end
    cleanAt = now()
    local slotN, t = 0, {}
    for _, e in ipairs(G.geFind(p1, function(n) return B.EXTRA[n] or n:find("GE_AddAcceesorySlot_", 1, true) == 1 end) or {}) do
        if B.EXTRA[e.n] then t[#t + 1] = e.n .. (e.cls and G.geRemoveCls(p1, e.cls) and "" or "（!! 摘不掉）")
        else slotN = slotN + 1 end
    end
    if #t > 0 then
        local hp, mx = tonumber((G.attrOf(p1, "Health"))), tonumber((G.attrOf(p1, "Health_Max")))
        if hp and mx and hp > mx then setAttr(p1, "Health", mx) end
        out("登楼：摘掉存档带进来的加成 %s，血上限现在 %.0f", table.concat(t, "、"), mx or 0)
    end
    if full and not slotSaid then slotSaid = true; out("%s登楼：解锁的饰品格来源 %d / 4", slotN < 4 and "!! " or "", slotN) end
    return #t
end
-- 测试开关（面板，要有 net/tower_test_on.txt）：攻击 1 万 + 里武林复活后那种无敌（GE_FlowInvulnerable）。
-- 每 0.1 秒看一次：成长会把攻击写回去、换角色会丢掉无敌。关掉时攻击回到这一局该有的数。返回现在开着没有
B.CHEAT_ATK = 10000
local cheatAt, cheatOn = -1e9, false
function B.cheatStep(p1, on)
    if not valid(p1) or (not on and not cheatOn) or (on == cheatOn and now() - cheatAt < 0.1) then return cheatOn end
    cheatAt = now()
    local ge = G.INV_GE or "/Game/PBZContent/Blueprint/FlowGraph/GameplayEffect/GE_FlowInvulnerable.GE_FlowInvulnerable_C"
    if on then
        local _, base = G.attrOf(p1, "Attack")
        local okA = tonumber(base) and math.abs(base - B.CHEAT_ATK) < 1 or setAttr(p1, "Attack", B.CHEAT_ATK)
        local has = G.geFind and #(G.geFind(p1, function(n) return n:find("GE_FlowInvulnerable", 1, true) ~= nil end) or {}) > 0
        local okI = has or (G.LO and G.LO.applyGE and G.LO.applyGE(p1, ge, "登楼：测试无敌") == true)
        if not cheatOn or not (okA and okI) then out("%s登楼：测试开（攻击 %d %s、无敌 %s）", okA and okI and "" or "!! ", B.CHEAT_ATK, okA and "写上了" or "没写上", okI and "挂上了" or "没挂上") end
        -- 闪避 / 处决会把这个效果带走一小会儿，连射和混沌跳伤也有漏过来的：顺手补满（12-23 第一次用掉到过 650 / 1968）
        local hp, mx = tonumber((G.attrOf(p1, "Health"))), tonumber((G.attrOf(p1, "Health_Max")))
        if hp and mx and hp < mx - 0.5 then setAttr(p1, "Health", mx) end
        cheatOn = true
    else
        cheatOn = false
        local atk = R.stats(B.grown or 0).Attack
        local okA = setAttr(p1, "Attack", atk)
        local okI = G.LO and G.LO.removeGE and G.LO.removeGE(p1, ge, "登楼：撤掉测试无敌") ~= false
        out("%s登楼：测试关（攻击回到 %d%s，无敌%s）", okA and okI and "" or "!! ", atk, okA and "" or " 没写上", okI and "已撤" or "没撤掉")
    end
    return cheatOn
end
function B.heal(p1, frac)
    if not valid(p1) then return 0 end
    local hp, mx = tonumber((G.attrOf(p1, "Health"))), tonumber((G.attrOf(p1, "Health_Max")))
    if not (hp and mx and hp > 1.5) then return 0 end
    local to = math.min(mx, hp + mx * frac)
    if to > hp + 0.5 then setAttr(p1, "Health", to) end
    return to - hp
end

-- ---------------------------------------------------------------- 药：两格各 potBase 次（+ 三选一加的），打完 Boss 补 1 次；没装的药都是 0 次
local function noMed() return R.bindVal(B.bind, "med") == 1 end
function B.potMax() return noMed() and 0 or B.potBase + B.potBonus end
local function potSet(p, n)
    if not (p and p.ent) then return false end
    n = R.clampInt(n, 0, B.potMax())
    local ok = pcall(function() p.ent:SetCurrentTime(n) end)
    pcall(function() p.ent:SetDisplayTime(n) end)
    if ok and n > 0 and KIT and KIT.potionIconRestore then pcall(KIT.potionIconRestore, p.id) end
    return ok
end
local function pots() local ok, r = pcall(function() return KIT and KIT.potions and KIT.potions() end); return ok and r or nil end
-- 剩余次数跟着"瓶子"走（12-23 用户：换血瓶要继承剩余数量）：一共两瓶，换上别的药 = 同一瓶换了内容；
-- 上下格对调各带各的；卸下再装别的，接着用卸下那瓶剩的次数
local bottles, seenIds = nil, nil      -- { { id, cur }, { id, cur } }，[1] 上格
local function low(s) return s and s ~= "" and s ~= "None" and s:lower() or nil end
local function potIds()
    local b, t, o = bp(), nil, nil
    if not b then return nil end
    pcall(function() t, o = low(nm(b.TopMedicineID)), low(nm(b.BottomMedicineID)) end)
    return b, t, o, tostring(t) .. "|" .. tostring(o)
end
function B.potSync()
    if not bottles then return false end
    local b, t, o, sig = potIds()
    if not b or sig == seenIds then return false end
    local cur, on = {}, { t, o }
    pcall(function() b.MedicineInfos:ForEach(function(k, v) local id = low(nm(k)); if id then cur[id] = tonumber(v:get().CurrentTime) end end) end)
    for _, x in ipairs(bottles) do
        if x.id then
            x.cur = cur[x.id] or x.cur
            if x.id ~= t and x.id ~= o then x.id = nil end
        end
    end
    local r, say = pots() or {}, {}
    for i = 1, 2 do
        local id = on[i]
        if id and not (bottles[1].id == id or bottles[2].id == id) then
            local x = bottles[i].id == nil and bottles[i] or bottles[3 - i]
            local p = r[i == 1 and "top" or "bot"]
            if x.id == nil and p then
                x.id = id
                potSet(p, x.cur)
                say[#say + 1] = string.format("%s 接着剩 %d 次", tostring(p.id), x.cur)
            end
        end
    end
    seenIds = sig
    if #say > 0 then
        if KIT.potionUi then pcall(KIT.potionUi) end
        out("登楼：换药，%s", table.concat(say, "；"))
    end
    return true
end
local dryAt = -1e9
function B.potDry()      -- 带了"不喝药"：游戏自己加回来的次数（饰品之类）1 秒清一次
    if not noMed() or now() - dryAt < 1.0 then return 0 end
    dryAt = now()
    local r, n = pots() or {}, 0
    for _, s in ipairs({ "top", "bot" }) do if r[s] and (tonumber(r[s].cur) or 0) > 0 and potSet(r[s], 0) then n = n + 1 end end
    if n > 0 then
        if KIT.potionUi then pcall(KIT.potionUi) end
        out("登楼：带了不喝药，清掉冒出来的药 %d 格", n)
    end
    return n
end
function B.potLeft()      -- 两瓶各剩几次（退出时记下）
    if not bottles then return nil end
    B.potSync()
    local r = pots() or {}
    return { r.top and tonumber(r.top.cur) or bottles[1].cur, r.bot and tonumber(r.bot.cur) or bottles[2].cur }
end
function B.potFill(why, left)      -- left = { 上格, 下格 }：不补满，接着剩的次数（退出又回来）
    local r, t = pots(), {}
    if left then
        if not r then out("!! 登楼：读不到药格（%s）", tostring(why)); return false end
        for i, s in ipairs({ "top", "bot" }) do if r[s] and potSet(r[s], left[i] or 0) then t[#t + 1] = r[s].id .. " " .. tostring(left[i]) end end
        local _, a, o, sig = potIds()
        bottles, seenIds = { { id = a, cur = left[1] or 0 }, { id = o, cur = left[2] or 0 } }, sig
        if KIT.potionUi then pcall(KIT.potionUi) end
        out("登楼：药接着剩的（%s）：%s", tostring(why), table.concat(t, "、"))
        return true
    end
    if not r then out("!! 登楼：读不到药格（%s）", tostring(why)); return false end
    for _, s in ipairs({ "top", "bot" }) do if r[s] and potSet(r[s], B.potMax()) then t[#t + 1] = r[s].id end end
    local _, a, o, sig = potIds()
    bottles, seenIds = { { id = a, cur = B.potMax() }, { id = o, cur = B.potMax() } }, sig      -- 空着的格也算满瓶，之后装上就有
    if KIT.potionUi then pcall(KIT.potionUi) end
    out("登楼：药补到 %d 次（%s）：%s", B.potMax(), tostring(why), #t > 0 and table.concat(t, "、") or "两格都空着")
    return true
end
function B.potAdd(n, why)      -- 补给剩得少的那格
    B.potSync()
    local r, p = pots(), nil
    for _, s in ipairs({ "top", "bot" }) do
        local c = r and r[s]
        if c and c.cur < B.potMax() and (not p or c.cur < p.cur) then p = c end
    end
    if not p then return false end
    potSet(p, p.cur + n)
    if KIT.potionUi then pcall(KIT.potionUi) end
    out("登楼：%s 补 %d 次（%s）", tostring(p.id), n, tostring(why))
    return true
end

-- 现在戴着的饰品（按格子顺序）
local accAt, accL = -1e9, nil
function B.accList()      -- 屏幕每帧都问，0.5 秒读一次
    if now() - accAt < 0.5 then return accL end
    local b, l = bp(), {}
    accAt, accL = now(), nil
    if not b then return nil end
    for _, id in ipairs(slots(b.AssemblyAccessory)) do if id ~= "None" and id ~= "" then l[#l + 1] = id end end
    accL = l
    return l
end
-- 只有前 n 件生效（12-23 用户：装备时没有限制，提示这层生效前几件就行）：用对局规则"生效饰品数量"那套（base_acc.lua），
-- 换了饰品 / 件数变了马上重算，平时 2 秒看一次触发出来的增益
local accSig, accDue = nil, -1e9
local function ACCM() return o.ACC or rawget(_G, "ACC") end
function B.accStep(p1, n)
    local A = ACCM()
    if not (A and A.setLimit and valid(p1)) or pend then return false end
    local sig = table.concat(B.accList() or {}, ",")
    if A.setLimit(p1, n) then accSig, accDue = sig, now() + 2.0; return true end
    if sig == accSig and now() < accDue then return false end
    accSig, accDue = sig, now() + 2.0
    A.apply(p1)
    return true
end
function B.accText(T, n)      -- 屏幕上的一行：生效的那几件的名字；没装 = nil
    local l, A, t = B.accList(), ACCM(), {}
    if not l then return nil end
    for i = 1, math.min(n, #l) do
        local x = A and A.NAME and A.NAME[l[i]]
        t[i] = x and T(x[1], x[2]) or l[i]
    end
    return #t > 0 and table.concat(t, T("、", ", ")) or nil
end

-- ---------------------------------------------------------------- 三选一
function B.perkCount(id) return B.perks[id] or 0 end
function B.addPerk(p1, id)
    if not R.PERK[id] then return false end
    B.perks[id] = (B.perks[id] or 0) + 1
    if id == "potion" then
        B.potBonus = B.potBonus + 1
        B.potAdd(1, "三选一")
    elseif id == "spirit" and valid(p1) then
        local cm, base = G.attrOf(p1, "SpiritShadow_Max")
        local mx = tonumber(base) or tonumber(cm)      -- 天赋在底数上另加了 2 格：按底数 +1，按现值写会一次多 3 格
        if mx then
            local ok, e = setAttr(p1, "SpiritShadow_Max", mx + 1)
            local cur = tonumber((G.attrOf(p1, "SpiritShadow"))) or 0
            setAttr(p1, "SpiritShadow", cur + 1)
            if not ok then out("!! 登楼：暗源上限没加上：%s", tostring(e)) end
        end
    end
    out("登楼：选了「%s」（第 %d 次）", R.PERK[id].zh, B.perks[id])
    return true
end
function B.dmgMul(kind)      -- 我这一下按三选一乘多少
    if not kind then return 1 end
    return 1 + R.PERK_DMG * B.perkCount(kind)
end
function B.perkText(T)
    local t = {}
    local short = { potion = { "血瓶", "Potion" }, spirit = { "暗源", "Shadow" }, deflect = { "精防回血", "Deflect heal" }, attack = { "普通招式", "Weapon" },
                    shadow = { "影武", "Phantom edge" }, ult = { "大招", "Ultimate" } }
    for _, p in ipairs(R.PERKS) do
        local n = B.perkCount(p.id)
        if n > 0 then t[#t + 1] = T(short[p.id][1], short[p.id][2]) .. (n > 1 and (" ×" .. n) or "") end
    end
    return #t > 0 and table.concat(t, T("、", ", ")) or nil
end

-- 刚才掉的血是不是被打的：斩马刀重击扣自己的血不算挨打（整层无伤）。伤害记录没挂上时分不清，照掉血算
function B.wasHit(p1)
    if not (G.takenOn and G.takenOn() and G.takenSince) then return true end
    local ok, l = pcall(G.takenSince, p1, os.clock() - 1.0)
    if not (ok and l) then return true end
    local me = p1:GetAddress()
    for _, r in ipairs(l) do
        if not (valid(r.owner) and r.owner:GetAddress() == me) then return true end      -- 认不出是谁打的也算挨打
    end
    return false
end
-- 精防回血：按游戏自己判的精防次数（pbz_game_hit.lua E.deflectCount）。只在选了这一项时才看。返回这一拍回了多少
local lastPd, pdAt = nil, -1e9
function B.deflectStep(p1)
    local n = B.perkCount("deflect")
    if n <= 0 or not valid(p1) then lastPd = nil; return 0 end
    if G.deflectInstall and now() - pdAt >= 1.0 then pdAt = now(); G.deflectInstall() end
    local c, from
    if G.deflectCount then c, from = G.deflectCount(p1) end
    if not c then return 0 end
    local more = lastPd and c - lastPd or 0
    lastPd = c
    if more <= 0 then return 0 end
    local got = B.heal(p1, R.DEFLECT_HEAL * n * more)      -- 连射每发都算、都回（12-23 用户：让玩家可以贪血），别加间隔
    B.pdN, B.pdHp = (B.pdN or 0) + more, (B.pdHp or 0) + got
    B.pdShow = { hp = (B.pdShow and now() - B.pdShow.at < 1.5 and B.pdShow.hp or 0) + got, at = now() }
    if B.pdN <= 5 then out("登楼：精防回血 +%.0f（第 %d 次，依据 %s）", got, B.pdN, tostring(from)) end
    return got
end
-- 三选一到底给了多少：每层打完写一行日志
function B.note(kind, extra) if kind and extra > 0 then B.dealt[kind] = (B.dealt[kind] or 0) + extra; B.hits[kind] = (B.hits[kind] or 0) + 1 end end
function B.perkLog(f)
    local t = {}
    for _, k in ipairs({ "attack", "shadow", "ult" }) do
        if B.perkCount(k) > 0 then t[#t + 1] = string.format("%s多打 %.0f（%d 下）", ({ attack = "普通招", shadow = "影武", ult = "大招" })[k], B.dealt[k] or 0, B.hits[k] or 0) end
    end
    if B.perkCount("deflect") > 0 then t[#t + 1] = string.format("精防 %d 次回血 %.0f", B.pdN or 0, B.pdHp or 0) end
    if #t > 0 then out("登楼：第 %d 层强化生效：%s", f, table.concat(t, "；")) end
    B.dealt, B.hits, B.pdHp = {}, {}, 0
    B.pdN = B.pdN and 0 or nil
end

function B.reset()
    B.dmgBack()
    local A = ACCM()
    if A and A.setLimit then A.setLimit(nil, nil) end
    lvAt, lvNow = -1e9, nil
    accSig, accDue, bottles, seenIds, cleanAt, slotSaid = nil, -1e9, nil, nil, -1e9, false
    B.bind, dryAt = 0, -1e9
    B.perks, B.potBonus, B.grown, B.lv, B.snap, B.pdN = {}, 0, 0, nil, nil, nil
    pend, lastPd = nil, nil
    redo, B.redoDue = 0, nil
    perDue, perAt, perSaid = false, -1e9, nil
    cheatAt, cheatOn = -1e9, false
    B.dealt, B.hits, B.pdHp, B.pdShow = {}, {}, 0, nil
end
return B
end
