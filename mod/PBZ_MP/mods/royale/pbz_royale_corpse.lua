-- 12-21 里武林倒下留遗物（挑战 / 六十六天）。用户定的规则：
--   · 倒下时身上装备的东西全掉（两把主武器、两件影武、装着的饰品、装着的药，开号送的也掉），倒下的人真的失去，空手跑尸
--   · 倒下的位置立一块石碑（SM_Stone_stele_001 放大 2.5 倍）+ 头顶"某某 的遗物 · N 件"
--   · 谁走到石碑跟前按交互键（E / 手柄 B，战斗中不行，同传送门）拾取：自己没有的拿走；自己有但等级低的 → 换成地上的高等级，地上那件变成自己原来的；等级一样或更高的不动
--     （本人回来也一样，拿剩下的）。不同种类的药分开算（药按 升级等级 / 次数上限 比）
--   · 遗物留到这一局结束（玩家都离开 = 房间没了）
-- 房主说了算：倒下的人把遗物报给房主（ry|cpn），房主记账并广播（ry|cp 整条，变了就发、10 秒重发一次给中途进来的）；
-- 拾取的人把"我身上这几件的等级"报给房主（ry|cpt），房主判给谁、改账、回 ry|cpg（只有拾取的人照做）。
-- 游戏接口（12-21 在挑战存档里实测）：
--   去掉：RemoveWeaponByID(id, 主?) 只是卸下，还要 MainWeaponInfos / ShaqiWeaponInfos:Remove(id) 才真没了；
--         饰品 TakeOffAccessory(格) + Accessories:Remove(id)；药 DisposeMedicine(id)（会顺便卸下）
--   加回：AddWeaponItem(id, 主?, false, false, false)（第 4 个参数 true 时，删过的加不回来）；PushAccessoryToInventory(id, false)（会弹拾取界面，
--         ROY.pickupClose 关掉）；PushMedicineToInventory(id, false, false)；等级直接写 …Infos:Find(id):get() 上的字段
--   装上：MainWeapons / ShaqiWeapons 数组按格写（ForEach 下标从 1 开始）；AssembleAccessory(id, 格)；药 ReplaceMedicineByIndex(1 = 上格 / 0 = 下格, id, false)
return function(P)
local ctx, mp, out, T, now, G, ROY = P.ctx, P.mp, P.out, P.T, P.now, P.G, P.ROY
local myPid, rule, rel, isHost, hostPid, participant, pidName = P.myPid, P.rule, P.rel, P.isHost, P.hostPid, P.participant, P.pidName
local valid = P.valid or function(o) return o ~= nil end

local C = { list = {}, mid = nil, seq = 0, actors = {}, tags = {}, tagTxt = {}, tagMode = {}, wantAt = {}, askAt = {}, sentAt = -1e9 }
ROY.CORPSE = C
C.MESH = "/Game/PBZContent/Environments/Props/Stele/Mesh/SM_Stone_stele_001.SM_Stone_stele_001"
C.SCALE = 2.5
-- 厘米：这个距离内按交互键拾取。12-22 用户：石碑留在倒下的原地（挪开会挪到走不到的地方 / 传送门上），改成放大拾取范围——
-- 倒在铃铛旁边时，站到铃铛的交互范围外面也够得着（在铃铛跟前按，游戏会先开铃铛菜单）
C.PICK_R = 500
C.SHOW_R = 15000        -- 150 米内摆石碑
C.TEXT_R = 3000         -- 12-21 用户：30 米内头顶写整行字，30–150 米只写 C.ICON
C.ICON = "▼"            -- 远处的墓碑标记（字体里的符号，和 Boss 的 ◆ 区分）；自己的墓 150 米外也一直显示它
C.ASK_GAP = 2.0         -- 同一块碑两次拾取请求至少隔几秒
C.RESEND = 10.0         -- 房主重发整表的间隔
C.ON = true             -- 总开关
C.WEAPON_AUTOEQUIP = true      -- 拾取 / 补给的武器、影武有空格就装上（走游戏的临时整套配装 PushEquippedWeapons，12-21 游戏里实测能用）
C.PUSH_GAP = 0.3      -- 已有临时配装快照时：先 Pop，隔这么久再 Push（同一帧 Pop + Push 会装乱，实测影武丢了一把）
C.AUTOEQUIP = true      -- 拾取 / 补给的药有空格就装上；饰品装到"这局倒下时的件数"为止（12-21 用户：直接装饰品会突破装备数量上限）
C.accCap = nil      -- 这局倒下时身上装着几件饰品（最多的那次）：饰品自动装到身上一共这么多件为止，没倒下过就不自动装
C.accLeft = 0      -- 这一次拾取 / 补给还能自动装几件饰品（= C.accCap − 身上已装的件数）

-- 这一局要不要掉：挑战或六十六天
function C.enabled()
    if not C.ON then return false end
    -- 12-24 双开测出来：退出后回来接着打、还没切到庞镇 / 挑战存档就倒下，掉的（复活时自动装上的）是真实角色身上的装备
    if ROY.SAVE_REQUIRED and P.SAVE and not P.SAVE.inRoyale() then return false end
    local ok = (ROY.chalOn and ROY.chalOn()) or (ROY.d66On and ROY.d66On())
    return ok and true or false
end

-- ---------------------------------------------------------------- 背包读写
local function bp() return (G.backpack and G.backpack()) or FindFirstOf("PBZBackPackSubsystem") end
local function un(v) local ok, r = pcall(function() return v:get() end); if ok and r ~= nil then return r end; return v end
local function nm(v)
    v = un(v)
    if type(v) == "string" then return v end
    local ok, r = pcall(function() return v:ToString() end)
    return ok and r or nil
end
local function idOk(id) return type(id) == "string" and #id > 0 and #id <= 64 and id:match("^[%w_]+$") ~= nil and id ~= "None" end
-- 种类：w 主武器 / s 影武 / a 饰品 / m 药。map = 存"有没有 + 等级"的那张表，fields = 跟着东西走的字段（顺序固定，按这个顺序上线）
local KINDS = {
    w = { map = "MainWeaponInfos", fields = { "WeaponLevel", "ReincarnationCount", "bAlreadySnapSoul" } },
    s = { map = "ShaqiWeaponInfos", fields = { "ShaChiWeaponLevel", "ReincarnationCount", "bAlreadySnapSoul", "SnapSoulCycle" } },
    a = { map = "Accessories", fields = { "CurrentLevel", "ReincarnationCount" } },
    m = { map = "MedicineInfos", fields = { "CurrentLevel", "MaxTime" }, extra = 1 },      -- 第 3 项 = 原来装在第几格（1 上 / 2 下 / 0 没装），只用来装回原位
}
C.KINDS = KINDS
local function nFields(k) return #KINDS[k].fields + (KINDS[k].extra or 0) end
local function medSlot(id)
    local b = bp()
    if nm(b.TopMedicineID) == id then return 1 end
    if nm(b.BottomMedicineID) == id then return 2 end
    return 0
end
local function entry(k, id)
    local b = bp()
    local m = b[KINDS[k].map]
    if not m:Contains(FName(id)) then return nil end
    return un(m:Find(FName(id)))
end
-- 读我身上这件的字段（没有 = nil）
function C.readMine(k, id)
    local ok, r = pcall(function()
        local e = entry(k, id)
        if not e then return nil end
        local f = {}
        for i, key in ipairs(KINDS[k].fields) do
            local v = e[key]
            if type(v) == "boolean" then f[i] = v and 1 or 0 else f[i] = math.floor(tonumber(v) or 0) end
        end
        if k == "m" then f[3] = medSlot(id) end
        return f
    end)
    if ok then return r end
    return nil
end
local function writeFields(k, id, f)
    local e = entry(k, id)
    if not e then error("写等级时找不到 " .. id) end
    for i, key in ipairs(KINDS[k].fields) do
        local v = f[i]
        if v ~= nil then
            if key:sub(1, 1) == "b" then e[key] = (tonumber(v) or 0) ~= 0 else e[key] = math.floor(tonumber(v) or 0) end
        end
    end
end
-- 高低：武器 / 影武 先比轮回、再比等级、再比铸魂；饰品先轮回再等级；药先升级等级再次数上限
function C.rank(k, f)
    f = f or {}
    local a, b, c = tonumber(f[1]) or 0, tonumber(f[2]) or 0, tonumber(f[3]) or 0
    if k == "w" or k == "s" then return b * 100000 + a * 10 + c end
    if k == "a" then return b * 1000 + a end
    return a * 1000 + b
end
-- 身上装着的：主武器 / 影武 / 饰品 / 药（去重）
function C.equipped()
    local b = bp()
    local list, seen = {}, {}
    local function add(k, id) if idOk(id) and not seen[k .. id] then seen[k .. id] = true; list[#list + 1] = { k = k, id = id } end end
    pcall(function() b.MainWeapons:ForEach(function(_, v) add("w", nm(v)) end) end)
    pcall(function() b.ShaqiWeapons:ForEach(function(_, v) add("s", nm(v)) end) end)
    pcall(function() b.AssemblyAccessory:ForEach(function(_, v) add("a", nm(v)) end) end)
    pcall(function() add("m", nm(b.TopMedicineID)) end)
    pcall(function() add("m", nm(b.BottomMedicineID)) end)
    return list
end
-- 去掉一件（卸下 + 从拥有表里删）
function C.remove(k, id)
    local b = bp()
    if k == "w" or k == "s" then
        pcall(function() b:RemoveWeaponByID(FName(id), k == "w") end)
        b[KINDS[k].map]:Remove(FName(id))
    elseif k == "a" then
        local slot
        pcall(function() b.AssemblyAccessory:ForEach(function(i, v) if nm(v) == id then slot = i - 1 end end) end)
        if slot then pcall(function() b:TakeOffAccessory(slot) end) end
        b.Accessories:Remove(FName(id))
    elseif k == "m" then
        b:DisposeMedicine(FName(id))
    end
    if entry(k, id) then error("删了还在") end
end
-- 加一件（没有才加）并写等级
function C.add(k, id, f)
    local b = bp()
    if not entry(k, id) then
        if k == "w" or k == "s" then
            b:AddWeaponItem(FName(id), k == "w", false, false, false)
        elseif k == "a" then
            b:PushAccessoryToInventory(FName(id), false)
            ROY.pickupCloseUntil = os.clock() + (ROY.PICKUP_CLOSE_SEC or 3)      -- 游戏会弹"装备新的饰品？"，3 秒内关掉（ROY.pickupCloseStep）
            if ROY.pickupCloseStep then pcall(ROY.pickupCloseStep) end
        elseif k == "m" then
            if not pcall(function() b:PushMedicineToInventory(FName(id), false, false) end) then b:PushMedicineToInventory(FName(id), false) end
        end
    end
    if not entry(k, id) then error("加了没有") end
    if f then writeFields(k, id, f) end
    if k == "w" then C.gb = { t0 = os.clock(), at = -1e9 } end      -- 等级是直接写的，游戏不会挂特殊技解锁，自己补
    if k == "m" and ROY.medFill then pcall(ROY.medFill, id) end      -- 药次数补满（MaxTime 可能变了）
end
-- 装上（只填空格，不顶掉别的）
-- 12-21：直接写配装数组 = 菜单里装上了、HUD 没有、用不了；ReplaceWeaponByIndex / ReplaceShaChiWeaponByIndex 也没装进去。
-- 改用游戏自己的临时整套配装 PushEquippedWeapons(主武器, 影武, 主序号, 影武序号)（开局换木剑那一套，走游戏换装流程），12-21 在六十六天局里实测：
--   · 装上就能用（HUD 显示、能出招、能切）；空格传 "None" 也行
--   · 12-22 实测序号的真实意思：游戏不换"手上第几格"（CurrentWeaponIndex / CurrentShaqiWeaponIndex 不变），也不换手上那把
--     （CurrentMainWeaponID 不变），传的序号只决定"数组里第几件放进手上那格"，其余按顺序补。
--     → 放进去的不是手上那把 = 右下角图标和手上对不上（用户 12-21 遇到，切一次武器才好）；以前说的"主武器倒过来放"是这个造成的。
--     → 影武序号 ≠ 手上那格时还会丢一件（传 1、手上第 0 格：苦叶寺珠串没了）。所以一律传当前那格，并把手上那把排在那格。
--   · 已经有快照（HasEquippedWeaponsSnapshot）时再 Push 不生效 → 先 Pop，隔 C.PUSH_GAP 秒再 Push；同一帧 Pop 完马上 Push 会装乱
--   · 快照只在内存里，存档写的是当前装备（游戏没有"清快照"的函数，留着不管）
local function rawSlots(arr) local t = {}; pcall(function() arr:ForEach(function(i, v) t[i] = nm(v) or "None" end) end); return t end
local function isEmpty(v) return v == nil or v == "" or v == "None" end
-- 12-22 复活时自动装上的（C.reequip）只是垫着用：记在 C.filler["种类:id"]。拾取自己的遗物时（C.swapFill）没空格就把垫着的换下来（留在背包），
-- 不然格子全被 1 级补给占着，捡回来的好装备只能进背包
C.filler, C.swapFill, C.marking = {}, false, false
local function isFiller(k, v) return C.swapFill and not isEmpty(v) and C.filler[k .. ":" .. v] == true end
C.pend = nil      -- 等着 Push 的配装 { m = {}, s = {}, cm, cs, at }
-- 把 list 里的 want 挪到第 at 格（1 起），换过去的那件去 want 原来的位置
local function putAt(list, want, at)
    if not want or at < 1 or at > #list then return end
    for j, v in ipairs(list) do
        if v == want and j ~= at then list[j], list[at] = list[at], list[j]; return end
    end
end
function C.pushNow(pd)
    local b = bp()
    local cur, curId, scur = 0, nil, 0
    pcall(function() cur = tonumber(b.CurrentWeaponIndex) or 0 end)
    pcall(function() curId = nm(b.CurrentMainWeaponID) end)
    pcall(function() scur = tonumber(b.CurrentShaqiWeaponIndex) or 0 end)
    local ml, sl = { table.unpack(pd.m) }, { table.unpack(pd.s) }
    -- 12-22 00:15:59：倒下后两格都空（手上没武器），这时游戏把 Push 的第 1 件拿到手上、读回 CurrentWeaponIndex = 0，
    -- 但我们按旧的第 2 格传、HUD 跟着第 2 格 → 图标对调。原来那格是空的就一律从第 1 格起
    local function allEmpty(arr) for _, v in ipairs(rawSlots(arr)) do if not isEmpty(v) then return false end end; return true end
    if allEmpty(b.MainWeapons) then cur, curId = 0, nil end
    -- 影武不一样（12-22 01:43 用户"武器对的 影武还是反的"）：两格都空时游戏不动 CurrentShaqiWeaponIndex，
    -- HUD 照旧跟着倒下前那格，所以影武照读到的那格传，不改成第 1 格
    cur = math.max(0, math.min(cur, #ml - 1)); scur = math.max(0, math.min(scur, #sl - 1))
    putAt(ml, curId, cur + 1)      -- 手上那把排在手上那格，图标才对得上
    putAt(sl, C.deathSh, scur + 1)      -- 影武同理：倒下前手上那件（HUD 还显示它）放进游戏现在指着的那格
    local dsh = C.deathSh; C.deathSh = nil
    local m, sq = {}, {}
    for i = 1, #ml do m[i] = FName(ml[i]) end
    for i = 1, #sl do sq[i] = FName(sl[i]) end
    local ok, err = pcall(function() b:PushEquippedWeapons(m, sq, cur, scur) end)
    local now, snow = rawSlots(b.MainWeapons), rawSlots(b.ShaqiWeapons)
    local match = (curId == nil) or (now[cur + 1] == curId)
    local rcur, rscur = -1, -1
    pcall(function() rcur = tonumber(b.CurrentWeaponIndex) or -1 end)
    pcall(function() rscur = tonumber(b.CurrentShaqiWeaponIndex) or -1 end)
    out("里武林（遗物）：配装换成 主 %s / 影 %s（手上第 %d 格 %s、影武第 %d 格 %s；之后读回序号 主 %d / 影 %d）：%s，现在 主 %s / 影 %s%s",
        table.concat(ml, ","), table.concat(sl, ","), cur + 1, tostring(curId), scur + 1, tostring(dsh), rcur, rscur,
        ok and "成功" or ("!! " .. tostring(err)), table.concat(now, ","), table.concat(snow, ","),
        match and "" or "；手上那把换下来了")
    C.handFix("换完配装")
    C.hand = { t0 = os.clock(), i = 1 }      -- 接下来 C.handStep 核对几次手上实际是哪格
    return ok
end
-- 12-22 用户实测 + 控制通道试过：背包的 CurrentWeaponIndex / CurrentMainWeaponID 只是背包自己的记录（右下角图标跟它），
-- 手上真拿着哪把看武器组件的 GetCurrentWeaponIndex。两边会错开（复活后记录是第 1 格长形黑伤、手上是第 2 格木剑）：
--   · SetCurrentWeaponByIndex 只改背包记录，手上那把不变 → 纠正不了手上
--   · 武器组件的 SetCurrentWeapon（G.LO.switchTo）换手上那把，背包记录自动跟上
-- 换完配装后只核对 C.HAND_AT 这几次（不轮询）；连着两次都错开同一个样才改（玩家自己正在切武器时会短暂错开）
C.HAND_AT = { 0.3, 0.6, 1.5, 1.8 }
function C.handStep()
    local h = C.hand
    if not h or os.clock() - h.t0 < C.HAND_AT[h.i] then return end
    h.i = h.i + 1
    if h.i > #C.HAND_AT then C.hand = nil end
    local LO, p1, b = G.LO, (ROY.here()), bp()
    if ROY.dead or not (LO and LO.curIndex and LO.switchTo and p1 and b) then C.hand = nil; return end
    local held = LO.curIndex(p1, LO.slot())
    local cur, slots = nil, {}
    pcall(function() cur = tonumber(b.CurrentWeaponIndex); slots = rawSlots(b.MainWeapons) end)
    if not (held and cur) or held == cur or isEmpty(slots[cur + 1]) then h.bad = nil; return end
    local bad = held .. ">" .. cur
    if h.bad ~= bad then h.bad = bad; return end
    h.bad = nil
    local ok, err = LO.switchTo(p1, LO.slot(), cur)
    local rcur
    pcall(function() rcur = tonumber(b.CurrentWeaponIndex) end)
    out("里武林（遗物）：手上是第 %d 格 %s、当前格是第 %d 格 %s，换成当前格：%s，读回 手上第 %s 格 / 当前第 %s 格", held + 1, tostring(slots[held + 1]), cur + 1, tostring(slots[cur + 1]),
        ok and "成功" or ("!! " .. tostring(err)), tostring((LO.curIndex(p1, LO.slot()) or -2) + 1), tostring((rcur or -2) + 1))
end
-- 12-23 捡回 10 级以上的黑伤 / 双刃 / 长形黑伤后，防御 + B 特殊技放不出来（登楼里先发现的同一个问题）。拾取后补，补齐就停
function C.gbStep()
    local g = C.gb
    if not g or os.clock() - g.at < 1.0 then return end
    g.at = os.clock()
    local p1 = ROY.here()
    if not G.guardBFix or os.clock() - g.t0 > 30 then
        if G.guardBFix then out("!! 里武林（遗物）：防御 + B 特殊技的解锁 30 秒没补上") end
        C.gb = nil; return
    end
    if ROY.dead or not p1 then return end
    local new, miss = G.guardBFix(p1, function(id) local f = C.readMine("w", id); return f and f[1] end)
    if new and new > 0 then out("里武林（遗物）：补上防御 + B 特殊技的解锁 %d 个", new) end
    if miss == 0 then C.gb = nil end
end
-- ---------------------------------------------------------------- 12-23 挑战：打死一只 Boss，装着的兵器升级
-- 普通 Boss +1、湮灭 Boss / 隐藏左殇二阶段 +2；装着的主武器和影武都升，30 级封顶；双人谁打死都算，各升自己的
C.UP_MAX = 30
C.UP_DELAY = 3.2      -- 等掉落提示（3 秒）过去再升，不然两条提示互相盖
C.UP_POP = 0.7        -- 没有快照时：原样 Push 一次、隔这么久 Pop，游戏按新等级重挂效果（登楼同一做法，游戏里实测过）
C.owe = {}            -- 倒下期间打死的：欠着那几件的等级，["种类:id"] = 级数，从墓里捡回来时补
local function hasSnap(b) local ok, v = pcall(function() return b:HasEquippedWeaponsSnapshot() end); return ok and v == true end
function C.bossDown(info)
    if not (ROY.chalOn and ROY.chalOn()) or ROY.isOut or not participant(myPid()) then return end
    local ph = ROY.hiddenPhase and ROY.hiddenPhase(info.stage)
    if ph == 1 then return end      -- 隐藏 Boss 一阶段不算，二阶段一起给
    local n = (ph == 2 or (ROY.isFinalStage and ROY.isFinalStage(info.stage))) and 2 or 1
    C.up = { n = (C.up and C.up.n or 0) + n, at = os.clock() + C.UP_DELAY }
end
local function raise(k, id, n)      -- 返回升到几级（没升 = nil）
    local f = C.readMine(k, id)
    if not f or f[1] >= C.UP_MAX then return nil end
    f[1] = math.min(C.UP_MAX, f[1] + n)
    writeFields(k, id, { f[1] })
    return f[1]
end
-- 等级写进去了，手上那把的伤害 / 解锁还是旧的：把现在这套原样重装一遍
local function rearm()
    local b = bp()
    if C.pend then return end      -- 正要换配装，换的时候就按新等级挂
    local base = { m = rawSlots(b.MainWeapons), s = rawSlots(b.ShaqiWeapons), at = os.clock() }
    if hasSnap(b) then
        pcall(function() b:PopEquippedWeapons() end)
        base.at = os.clock() + C.PUSH_GAP
        C.pend = base
    else
        C.pushNow(base)
        C.upPop = { at = os.clock() + C.UP_POP, m = table.concat(base.m, ","), s = table.concat(base.s, ",") }
    end
end
function C.upStep()
    local b = bp()
    if C.upPop and os.clock() >= C.upPop.at then
        local q = C.upPop
        C.upPop = nil
        -- 这会儿换过装备就不 Pop（Pop 会退回去）
        if not C.pend and hasSnap(b) and table.concat(rawSlots(b.MainWeapons), ",") == q.m and table.concat(rawSlots(b.ShaqiWeapons), ",") == q.s then
            pcall(function() b:PopEquippedWeapons() end)
        end
    end
    local u = C.up
    if not u or os.clock() < u.at then return end
    if ROY.isOut then C.up = nil; return end
    if not ROY.arrived or not (ROY.here()) or (ROY.back and ROY.back.gear) then return end      -- 还在换存档 / 传送 / 装备没还上：等到了再给，别写进别的存档
    if ROY.dead then      -- 倒着：装备在墓里，记在那几件头上
        C.up = nil
        for _, key in ipairs(C.downIds or {}) do C.owe[key] = (C.owe[key] or 0) + u.n end
        if C.downIds then out("里武林（兵器升级）：倒下期间打死 Boss，墓里 %d 件先记着 +%d", #C.downIds, u.n) end
        return
    end
    if C.pend or C.upPop then return end
    C.up = nil
    local done, names = 0, {}
    for _, it in ipairs(C.equipped()) do
        if it.k == "w" or it.k == "s" then
            local ok, lv = pcall(raise, it.k, it.id, u.n)
            if ok and lv then
                done = done + 1
                local okN, name = pcall(function() return ROY.itemName and ROY.itemName(it.k == "w" and "weapon" or "shachi", it.id) end)
                names[#names + 1] = string.format(T("%s %d 级", "%s LV %d"), okN and name or it.id, lv)
            elseif not ok then out("!! 里武林（兵器升级）：%s 没升上：%s", it.id, tostring(lv)) end
        end
    end
    out("里武林（兵器升级）：+%d，升了 %d 件：%s", u.n, done, table.concat(names, "、"))
    if done == 0 then return end
    C.invalidate("兵器升级")
    C.gb = { t0 = os.clock(), at = -1e9 }      -- 10 / 20 / 30 级的防御 + B 特殊技
    rearm()
    if ctx.notice then ctx.notice(string.format(T("兵器 +%d 级", "WEAPONS +%d LV"), u.n), table.concat(names, "、"), 3.0) end
end
-- 从墓里捡回来的：把倒下期间欠的补上（返回补完的字段）
local function payOwe(it)
    local key = it.k .. ":" .. it.id
    local n = C.owe[key]
    if not n then return it.f end
    C.owe[key] = nil
    local f = { table.unpack(it.f or {}) }
    f[1] = math.max(tonumber(f[1]) or 0, math.min(C.UP_MAX, (tonumber(f[1]) or 0) + n))
    out("里武林（兵器升级）：捡回 %s，补上倒下期间的 +%d，现在 %d 级", it.id, n, f[1])
    return f
end
function C.pendStep()
    local pd = C.pend
    if not pd or os.clock() < pd.at then return end
    C.pend = nil
    C.pushNow(pd)
end
local function weaponEquip(k, id)
    local b = bp()
    local base = C.pend and { m = { table.unpack(C.pend.m) }, s = { table.unpack(C.pend.s) }, cm = C.pend.cm, cs = C.pend.cs }
    if not base then
        base = { m = rawSlots(b.MainWeapons), s = rawSlots(b.ShaqiWeapons) }
        pcall(function() base.cm = tonumber(b.CurrentWeaponIndex) or 0 end)
        pcall(function() base.cs = tonumber(b.CurrentShaqiWeaponIndex) or 0 end)
    end
    local arr = k == "w" and base.m or base.s
    if #arr == 0 then return false end
    local slot
    for i, v in ipairs(arr) do
        if v == id then return false end      -- 已经装着
        if not slot and isEmpty(v) then slot = i end
    end
    if not slot then      -- 拾取自己的遗物：垫着的让位
        for i, v in ipairs(arr) do if isFiller(k, v) then slot = i; C.filler[k .. ":" .. v] = nil; break end end
    end
    if not slot then return false end      -- 没空格：留在背包
    arr[slot] = id
    local snap = false
    pcall(function() snap = b:HasEquippedWeaponsSnapshot() == true end)
    -- 一次拾取多件也只换一次配装：先记在 C.pend，下一帧（有快照时先 Pop、隔 C.PUSH_GAP）一起 Push
    -- （12-21 23:06 日志：主武器先 Push、影武再 Pop + Push，一次拾取换了三次配装）
    C.upPop = nil      -- 接下来自己会换配装，别再退回去
    if C.pend then base.at = C.pend.at
    elseif snap then
        local ok = pcall(function() b:PopEquippedWeapons() end)
        out("里武林（遗物）：已有临时配装，先换回快照再装（%s）", ok and "Pop 成功" or "!! Pop 失败")
        base.at = os.clock() + C.PUSH_GAP
    else base.at = os.clock() end
    C.pend = base
    return true
end
-- 药：装进空格（原来那格空着先装回原格）。12-21 23:5x 在游戏里实测 ReplaceMedicineByIndex 的格号：1 = 上格、0 = 下格（传 2 也进上格）
-- → 以前下格传 2，第二瓶顶掉了第一瓶（23:41 两瓶药只装上一瓶）。装完读回核对，结果写日志
C.MED_IDX = { 1, 0 }      -- [1] 上格传的号，[2] 下格传的号
local function medSlots(b) return nm(b.TopMedicineID), nm(b.BottomMedicineID) end
function C.medEquip(b, id, f)
    local top, bot = medSlots(b)
    if top == id or bot == id then return false end      -- 已经装着
    local free = { isEmpty(top), isEmpty(bot) }
    if not free[1] and not free[2] then free = { isFiller("m", top), isFiller("m", bot) } end      -- 拾取自己的遗物：垫着的让位
    local want = tonumber((f or {})[3]) or 0      -- 原来那格空着就装回原来那格
    local order = (want == 2) and { 2, 1 } or { 1, 2 }
    for _, i in ipairs(order) do
        if free[i] then
            local idx = C.MED_IDX[i]
            local ok, err = pcall(function() b:ReplaceMedicineByIndex(idx, FName(id), false) end)
            local t2, b2 = medSlots(b)
            local landed = (i == 1 and t2 == id) or (i == 2 and b2 == id)
            out("里武林（遗物）：药 %s 装进%s格（传 %d）：%s，现在 上 %s / 下 %s", id, i == 1 and "上" or "下", idx,
                landed and "成功" or (ok and "!! 没进这格" or ("!! " .. tostring(err))), tostring(t2), tostring(b2))
            return landed or t2 == id or b2 == id
        end
    end
    return false
end
function C.equip(k, id, f)
    local done = C.equip0(k, id, f)
    if done and C.marking then C.filler[k .. ":" .. id] = true end
    return done
end
function C.equip0(k, id, f)
    if (k == "w" or k == "s") and C.WEAPON_AUTOEQUIP then return weaponEquip(k, id) end
    if not C.AUTOEQUIP then return false end
    local b = bp()
    local done = false
    if k == "w" or k == "s" then
        -- 12-21 用户实测：直接写配装数组 = 菜单里装上了、HUD 没有、用不了；ReplaceWeaponByIndex / ReplaceShaChiWeaponByIndex 两种格号都没装进去
        -- （日志"没装上"），还会把木剑塞进两格。用户"找不到装备后就能用的方法就不自动装备了"→ 武器 / 影武只进背包，自己到铃铛 / 菜单装
        if not C.WEAPON_AUTOEQUIP then return false end
        done = weaponEquip(k, id)
    elseif k == "a" then
        if (C.accLeft or 0) <= 0 then return false end      -- 身上已装够倒下时那么多件：只进背包
        local slot
        b.AssemblyAccessory:ForEach(function(i, v) if not slot and (nm(v) == nil or nm(v) == "None") then slot = i - 1 end end)
        if slot then b:AssembleAccessory(FName(id), slot); done = true; C.accLeft = C.accLeft - 1 end
    elseif k == "m" then
        done = C.medEquip(b, id, f)
    end
    return done
end

-- ---------------------------------------------------------------- 线上格式：k:id:v1/v2/…，多件用 , 连
local function encItem(it)
    local f = {}
    for i = 1, nFields(it.k) do f[i] = tostring(math.floor(tonumber((it.f or {})[i]) or 0)) end
    return it.k .. ":" .. it.id .. ":" .. table.concat(f, "/")
end
local function decItems(s)
    local list = {}
    for part in tostring(s or ""):gmatch("[^,]+") do
        local k, id, fs = part:match("^([wsam]):([%w_]+):([%-%d/]*)$")      -- 字段可能是负数（影武 SnapSoulCycle 没铸魂时 -1）
        if k and idOk(id) then
            local f = {}
            for v in fs:gmatch("%-?%d+") do f[#f + 1] = tonumber(v) end
            list[#list + 1] = { k = k, id = id, f = f }
        end
    end
    return list
end
C.encItem, C.decItems = encItem, decItems
local KNAME = { w = "weapon", s = "shachi", a = "accessory", m = "medicine" }
function C.name(k, id)
    local ok, r = pcall(function() return ROY.itemName and ROY.itemName(KNAME[k], id) end)
    return (ok and r) or id
end
local function encList(items) local t = {}; for _, it in ipairs(items) do t[#t + 1] = encItem(it) end; return table.concat(t, ",") end

-- 换了一局 / 离开房间：账和摆的东西都清掉
local function clearAll(why)
    for key in pairs(C.actors) do C.unshow(key) end
    for key in pairs(C.tags) do C.unshow(key) end      -- 自己的远处标记没有石碑
    C.list, C.askAt, C.wantAt, C.unacked = {}, {}, {}, {}
    C.accCap, C.pend, C.hand, C.gb, C.filler = nil, nil, nil, nil, {}
    C.up, C.upPop, C.downIds, C.owe = nil, nil, nil, {}
    if why then out("里武林（遗物）：清空（%s）", why) end
end
function C.checkMid()
    local mid = rule().mid
    if mid ~= C.mid then
        if C.mid ~= nil then clearAll("换了一局") end
        C.mid = mid
    end
end

-- 12-23 报给房主；房主记上账（ry|cp）之前先自己留着：他要是正好走了，换了房主再报一次，不然这些装备就没了
function C.report(key, pos, items)
    C.unacked = C.unacked or {}
    C.unacked[key] = { pos = pos, items = items }
    rel(string.format("ry|cpn|%s|%s|%s", key, pos, encList(items)))
end
function C.handover()
    for key, q in pairs(C.unacked or {}) do
        if isHost() then C.hostNew(myPid(), key, q.pos, q.items); C.unacked[key] = nil
        else rel(string.format("ry|cpn|%s|%s|%s", key, q.pos, encList(q.items))) end
        out("里武林（遗物）：%s 旧房主没来得及记账，重新报一次", key)
    end
end
-- ---------------------------------------------------------------- 倒下：拿掉身上的、报给房主
function C.onDeath(why)
    if not C.enabled() then return false end
    if not (P.KIT and P.KIT.NATIVE) then return false end      -- 只在用庞镇 / 挑战存档的新号模式里掉（局内背包旧做法不掉）
    C.checkMid()
    C.filler = {}
    local _, l = ROY.here()
    if not l then out("!! 里武林（遗物）：读不到倒下的位置，不掉"); return false end
    -- 12-22 02:08 用户"影武图标还是反的"：倒下后游戏改了影武序号，HUD 却还显示倒下前手上那件 →
    -- 记下倒下前手上的影武，拾取换配装时把它放进游戏现在指着的那格
    do
        local b, si, sl = bp(), nil, nil
        pcall(function() si = tonumber(b.CurrentShaqiWeaponIndex) end)
        pcall(function() sl = rawSlots(b.ShaqiWeapons) end)
        local id = si and sl and sl[si + 1]
        C.deathSh = (id and not isEmpty(id)) and id or nil
        out("里武林（遗物）：倒下前影武第 %s 格 %s（%s）", tostring(si and si + 1), tostring(C.deathSh), sl and table.concat(sl, ",") or "?")
    end
    local items, fails = {}, {}
    for _, it in ipairs(C.equipped()) do
        local f = C.readMine(it.k, it.id)
        if f then
            local ok, err = pcall(C.remove, it.k, it.id)
            if ok then items[#items + 1] = { k = it.k, id = it.id, f = f } else fails[#fails + 1] = it.id .. "（" .. tostring(err) .. "）" end
        end
    end
    C.upPop, C.downIds = nil, {}
    for _, it in ipairs(items) do if it.k == "w" or it.k == "s" then C.downIds[#C.downIds + 1] = it.k .. ":" .. it.id end end
    C.invalidate("倒下")
    C.handFix("倒下")
    local na = 0
    for _, it in ipairs(items) do if it.k == "a" then na = na + 1 end end
    if na > (C.accCap or 0) then C.accCap = na end
    if #fails > 0 then out("!! 里武林（遗物）：这几件没拿掉：%s", table.concat(fails, "、")) end
    if #items == 0 then out("里武林（遗物）：身上没东西可掉（%s）", tostring(why)); return false end
    C.seq = C.seq + 1
    local key = myPid() .. "_" .. C.seq
    local pos = string.format("%.0f,%.0f,%.0f", l.X, l.Y, l.Z)
    out("里武林（遗物）：倒下（%s），掉 %d 件：%s @ %s", tostring(why), #items, encList(items), pos)
    if isHost() then C.hostNew(myPid(), key, pos, items)
    else C.report(key, pos, items) end
    if ctx.notice then ctx.notice(T("装备掉在了倒下的地方", "YOUR GEAR DROPPED WHERE YOU FELL"),
        string.format(T("%d 件 · 回到石碑按 E 拾取（别人也能捡）；有空格自动装上", "%d ITEMS · GO BACK TO THE STELE AND PRESS E (OTHERS CAN TAKE THEM); GEAR RE-EQUIPS INTO EMPTY SLOTS"), #items), 4.0) end
    return true
end

-- ---------------------------------------------------------------- 房主：记账、广播、判拾取
local function parsePos(s)
    local x, y, z = tostring(s or ""):match("^(%-?%d+),(%-?%d+),(%-?%d+)$")
    if not x then return nil end
    return { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
end
local function broadcast(key)
    local c = C.list[key]
    if not c then return end
    rel(string.format("ry|cp|%s|%d|%d|%.0f,%.0f,%.0f|%s", key, c.ver, c.owner, c.pos.x, c.pos.y, c.pos.z, encList(c.items)))
end
function C.hostNew(owner, key, posS, items)
    if not isHost() then return end
    if C.list[key] then return end      -- 重复收到
    local pos = parsePos(posS)
    if not pos then return end
    C.list[key] = { owner = owner, pos = pos, items = items, ver = 1 }
    out("里武林（遗物）：%s 的遗物 %s，%d 件", pidName(owner), key, #items)
    broadcast(key)
end
-- 房主判一次拾取：mine = 拾取的人身上这几件（k..id → 字段）；返回给他的东西
function C.decide(picker, key, ver, mine)
    local c = C.list[key]
    if not c or c.ver ~= ver then return nil, "版本对不上" end
    local give, keep = {}, {}
    for _, it in ipairs(c.items) do
        local have = mine[it.k .. ":" .. it.id]
        if not have then
            give[#give + 1] = it
        elseif C.rank(it.k, it.f) > C.rank(it.k, have) then
            give[#give + 1] = it
            keep[#keep + 1] = { k = it.k, id = it.id, f = have }      -- 地上换成他原来那件
        else
            keep[#keep + 1] = it
        end
    end
    if #give == 0 then return {}, nil end
    c.items, c.ver = keep, c.ver + 1
    if #keep == 0 then C.list[key] = nil end
    return give, nil
end
function C.hostTake(picker, key, ver, mineS)
    if not isHost() then return end
    local mine = {}
    for _, it in ipairs(decItems(mineS)) do mine[it.k .. ":" .. it.id] = it.f end
    local give, err = C.decide(picker, key, ver, mine)
    if not give then return end
    if #give == 0 then return end
    out("里武林（遗物）：%s 从 %s 拿走 %d 件：%s", pidName(picker), key, #give, encList(give))
    local c = C.list[key]
    if c then broadcast(key) else rel(string.format("ry|cp|%s|%d|0|0,0,0|", key, ver + 1)) end      -- 拿空了：发个空的让大家撤掉
    C.refresh(key)
    if picker == myPid() then C.apply(key, give)
    else rel(string.format("ry|cpg|%d|%s|%s", picker, key, encList(give))) end
end

-- ---------------------------------------------------------------- 拾取的人：照房主给的加 / 换
-- 拾取 / 补给开始时算这一次能自动装几件饰品：身上一共装到这局倒下时装着的件数为止（12-21 用户：按这个标准就行，不用管身上有没有别的）
local function accBegin()
    local n = 0
    pcall(function() bp().AssemblyAccessory:ForEach(function(_, v) if not isEmpty(nm(v)) then n = n + 1 end end) end)
    C.accLeft = math.max(0, (C.accCap or 0) - n)
end
C.accBegin = accBegin
function C.apply(key, give)
    accBegin()
    C.invalidate("拾取")      -- 背包变了，各块墓"能不能拿"重新算
    local got, fails = {}, {}
    local mineGrave = C.list[key] and C.list[key].owner == myPid() or key:match("^(%d+)_") == tostring(myPid())      -- 拿空了的账可能已经清掉，按编号认
    if mineGrave then      -- 墓里本来就有的那几样不算垫着的（同一件补给又给了一份）
        C.swapFill = true
        for _, it in ipairs(give) do C.filler[it.k .. ":" .. it.id] = nil end
        for _, it in ipairs((C.list[key] or {}).items or {}) do C.filler[it.k .. ":" .. it.id] = nil end
    end
    for _, it in ipairs(give) do
        if mineGrave then it.f = payOwe(it) end
        local ok, err = pcall(C.add, it.k, it.id, it.f)
        if ok then
            got[#got + 1] = C.name(it.k, it.id)
            pcall(C.equip, it.k, it.id, it.f)
        else fails[#fails + 1] = it.id .. "（" .. tostring(err) .. "）" end
    end
    -- 12-22：自己墓里留下的兵器（背包里已有同级的，比如中途精英掉了同一把）没拿，但倒下前是装着的 → 把背包里那把补进空格
    local c = C.list[key]
    if c and c.owner == myPid() and C.WEAPON_AUTOEQUIP then
        for _, it in ipairs(c.items) do
            if (it.k == "w" or it.k == "s") and entry(it.k, it.id) then
                local ok, done = pcall(weaponEquip, it.k, it.id)
                if ok and done then out("里武林（遗物）：%s 背包里已有同级的，墓里那件留着，把背包这件装上", it.id) end
            end
        end
    end
    C.swapFill = false
    out("里武林（遗物）：从 %s 拾取 %d 件%s", key, #got, #fails > 0 and ("；!! 没加上 " .. table.concat(fails, "、")) or "")
    if ctx.notice and #got > 0 then
        local shown = {}
        for i = 1, math.min(3, #got) do shown[i] = got[i] end
        ctx.notice(T("拾取遗物（有空格自动装上，装不下的放背包）", "PICKED UP GEAR (EQUIPPED INTO FREE SLOTS)"), table.concat(shown, "、") .. (#got > 3 and string.format(T(" 等 %d 件", " +%d MORE"), #got - 3) or ""), 3.0)
    end
end

-- ---------------------------------------------------------------- 消息
function C.onOp(from, op, data)
    C.checkMid()
    if op == "cpn" then
        local key, pos, items = tostring(data):match("^([%d]+_[%d]+)|([%-%d,]+)|(.*)$")
        if key and isHost() and key:match("^(%d+)_") == tostring(from) then C.hostNew(from, key, pos, decItems(items)) end
    elseif op == "cp" then
        if from ~= hostPid() or isHost() then return end
        local key, ver, owner, pos, items = tostring(data):match("^([%d]+_[%d]+)|(%d+)|(%d+)|([%-%d,]+)|(.*)$")
        ver = tonumber(ver)
        if not key then return end
        if C.unacked then C.unacked[key] = nil end
        local old = C.list[key]
        if old and old.ver >= ver then return end
        local list = decItems(items)
        if #list == 0 then C.list[key] = nil; C.unshow(key); return end
        C.list[key] = { owner = tonumber(owner), pos = parsePos(pos), items = list, ver = ver }
        C.refresh(key)
    elseif op == "cpt" then
        local key, ver, mine = tostring(data):match("^([%d]+_[%d]+)|(%d+)|(.*)$")
        if key and isHost() and participant(from) then C.hostTake(from, key, tonumber(ver), mine) end
    elseif op == "cpg" then
        local picker, key, items = tostring(data):match("^(%d+)|([%d]+_[%d]+)|(.*)$")
        if picker and tonumber(picker) == myPid() and from == hostPid() then C.apply(key, decItems(items)) end
    end
end

-- ---------------------------------------------------------------- 石碑 + 头顶文字
function C.label(c)
    if c.owner == myPid() then return string.format(T("你的遗物 · %d 件", "YOUR GEAR · %d"), #c.items) end      -- 12-21 截图：自己的写成 "You'S GEAR"
    return string.format(T("%s 的遗物 · %d 件", "%s'S GEAR · %d"), pidName(c.owner), #c.items)
end
-- 12-21 用户"拾取后墓还写着 5 个"：房主自己拿时 C.list 改了但没人刷新头顶字（客机靠收 cp 刷新）；拿空了撤掉
function C.refresh(key)
    local c = C.list[key]
    if not c then C.unshow(key); return end
    C.tagTxt[key] = nil
    C.wantAt[key] = nil
    if C.tags[key] and G.nameTagSet and C.tagMode[key] ~= "icon" then
        local t = C.label(c)
        pcall(G.nameTagSet, C.tags[key], t)
        C.tagTxt[key] = t
    end
end
function C.untag(key)
    local tag = C.tags[key]
    if tag and G.nameTagRemove then pcall(G.nameTagRemove, tag) end
    C.tags[key], C.tagTxt[key], C.tagMode[key] = nil, nil, nil
end
function C.unshow(key)
    local a = C.actors[key]
    if a then pcall(function() a:K2_DestroyActor() end) end
    C.actors[key] = nil
    C.untag(key)
end
-- 头顶字：mode = "full"（整行）/ "icon"（只有 C.ICON）；没建就建，字变了才改
function C.tagStep(key, c, pc, mode)
    if not C.tags[key] then
        if not (pc and G.nameTagNew) then return end
        local okT, tag = pcall(G.nameTagNew, pc, false)
        if not (okT and tag) then
            if not C.tagFail then C.tagFail = true; out("!! 里武林（遗物）：头顶文字建不出来 %s", tostring(tag)) end
            return
        end
        C.tags[key] = tag
        if G.nameTagStyle then pcall(G.nameTagStyle, tag, 24, P.COL_ORANGE) end
    end
    local t = mode == "icon" and C.ICON or C.label(c)
    C.tagMode[key] = mode
    if C.tagTxt[key] ~= t and G.nameTagSet then pcall(G.nameTagSet, C.tags[key], t); C.tagTxt[key] = t end
    if G.nameTagPlace and pc then pcall(G.nameTagPlace, C.tags[key], pc, { X = c.pos.x, Y = c.pos.y, Z = c.pos.z + 220.0 }) end
end
function C.show(key, c, p1, pc)
    if C.actors[key] then return end
    local ok, a = pcall(function()
        local mesh = StaticFindObject(C.MESH)
        if not (mesh and mesh:IsValid()) then mesh = LoadAsset(C.MESH) end
        local cls = StaticFindObject("/Script/Engine.StaticMeshActor")
        local a = p1:GetWorld():SpawnActor(cls, { X = c.pos.x, Y = c.pos.y, Z = c.pos.z - 90 }, { Pitch = 0, Yaw = 0, Roll = 0 })
        a.StaticMeshComponent:SetMobility(2)
        a.StaticMeshComponent:SetStaticMesh(mesh)
        a:SetActorScale3D({ X = C.SCALE, Y = C.SCALE, Z = C.SCALE })
        pcall(function() a.StaticMeshComponent:SetCollisionEnabled(0) end)      -- 不挡路
        return a
    end)
    if ok and a then C.actors[key] = a else out("!! 里武林（遗物）：石碑摆不出来 %s", tostring(a)); C.actors[key] = false end
    -- 头顶文字在 C.tagStep 里建（12-21 用户"墓碑上没写名字"：要的是玩家控制器，同 MARK.step）
end

-- 12-21 用户"拾取改为按键交互，并且只能在非战斗状态下交互，跟传送门一样"：照 PORTAL.interact——
-- 交互键（游戏设置里的交互键，默认 E / 手柄 B）按下那一下才拾取；战斗中（游戏判定 canPortalInteract 不过、或 3 秒内挨过玩家打）不让拾取
function C.request(key, tn)
    local c = C.list[key]
    if not c or tn - (C.askAt[key] or -1e9) < C.ASK_GAP then return end
    local mine = {}
    for _, it in ipairs(c.items) do
        local f = C.readMine(it.k, it.id)
        if f then mine[#mine + 1] = { k = it.k, id = it.id, f = f } end
    end
    C.askAt[key] = tn
    if isHost() then C.hostTake(myPid(), key, c.ver, encList(mine))
    else rel(string.format("ry|cpt|%s|%d|%s", key, c.ver, encList(mine))) end
end
function C.interact(key, p1, pc, tn)
    local input = C.input
    if not input or input.target ~= key then
        input = { target = key, refreshAt = -1e9 }
        C.input = input
    end
    if tn >= input.refreshAt then
        input.refreshAt = tn + 1.0
        if G.interactKeys then input.keys, input.defaults = G.interactKeys() end
    end
    local down
    if input.keys and G.interactDown then down = G.interactDown(pc, input.keys) end
    local pressed = input.down == false and down == true
    input.down = down
    if down == nil then return end
    local busy = ROY.uiBusy and ROY.uiBusy()
    if not input.prompted and not busy and ctx.notice then
        input.prompted = true
        ctx.notice(T("遗物", "GEAR"), input.defaults and T("按 E / 手柄 B 拾取", "PRESS E / GAMEPAD B TO PICK UP")
            or T("按交互键拾取", "PRESS INTERACT TO PICK UP"), 2.0)
    end
    if not pressed or busy then return end
    local r = rule()
    local hitAge = tn - (r.lastHitAt or -1e9)
    local recentPvpHit = (r.lastHitBy or 0) > 0 and hitAge >= 0 and hitAge < 3.0
    if recentPvpHit or (G.canPortalInteract and G.canPortalInteract(p1) ~= true) then
        if ctx.notice then ctx.notice(T("战斗中不能拾取", "CAN'T PICK UP IN COMBAT"), T("脱战后重新按交互键", "PRESS INTERACT AGAIN AFTER COMBAT"), 2.0) end
        return
    end
    C.request(key, tn)
end

-- 每帧（主循环）：摆 / 撤石碑、走近了请求拾取、房主定时重发
-- 这块墓里有没有我能拿 / 能换的。12-21 用户"改成按事件"：背包变了（拾取 / 倒下 / 补给 / 模组掉落 grantLocal）、
-- 墓里东西变了（C.refresh）才重算；游戏菜单里自己卖 / 拆 / 升级模组察觉不到，靠 C.WANT_GAP 秒兜底
C.WANT_GAP = 10.0
function C.invalidate(why)
    if next(C.wantAt) == nil then return end
    C.wantAt = {}
end
function C.wantIt(key, c, tn)
    local w = C.wantAt[key]
    if w and tn - w.t < C.WANT_GAP and w.ver == c.ver then return w.want end
    local want = false
    for _, it in ipairs(c.items) do
        local f = C.readMine(it.k, it.id)
        if not f or C.rank(it.k, it.f) > C.rank(it.k, f) then want = true; break end
    end
    C.wantAt[key] = { t = tn, ver = c.ver, want = want }
    return want
end
-- 12-22 03:1x 用户"武器栏坏了，现在只能装备一件主武器"：倒下后两格都空，游戏手上那格还停在第 2 格（手上那把记成不在格子里的 Double），
-- 之后菜单装进第 1 格，手上仍指着空的第 2 格 → 第二件装不上。实测 SetCurrentWeaponByIndex(0, true)（2 个参数）切回就好。
-- 用户"不要加轮询"：只在倒下（东西进墓后）/ 到出生点 / 复活到了 / 换完配装 / 领补给后各看一次。
-- 手上那格空：别的格有武器就切过去；两格都空就先对准第 1 格（之后菜单装进第 1 格的就是手上那把）
function C.handFix(why)
    local b = bp()
    if not b then return end
    local cur, slots = nil, nil
    pcall(function() cur = tonumber(b.CurrentWeaponIndex) end)
    pcall(function() slots = rawSlots(b.MainWeapons) end)
    if not (cur and slots) or #slots == 0 then return end
    if slots[cur + 1] and not isEmpty(slots[cur + 1]) then return end
    local to = 0
    for i, v in ipairs(slots) do if not isEmpty(v) then to = i - 1; break end end
    if to == cur then return end
    local ok, err = pcall(function() b:SetCurrentWeaponByIndex(to, true) end)
    local now = -1
    pcall(function() now = tonumber(b.CurrentWeaponIndex) or -1 end)
    out("里武林（遗物）：手上那格（第 %d 格）是空的，切到第 %d 格 %s（%s）：%s，现在第 %d 格", cur + 1, to + 1, tostring(slots[to + 1]), tostring(why),
        ok and "成功" or ("!! " .. tostring(err)), now + 1)
end
-- 我够得着、有能拿 / 能换的那块里最近的一块（活着、上场、没出局）：key, 水平距离平方
function C.nearest(l, tn)
    if not l or ROY.dead or ROY.isOut or not participant(myPid()) then return nil end
    local nearest, nearD
    for key, c in pairs(C.list) do
        local dx, dy, dz = l.X - c.pos.x, l.Y - c.pos.y, l.Z - c.pos.z
        local d2 = dx * dx + dy * dy
        if d2 < C.PICK_R * C.PICK_R and math.abs(dz) < 300 and (not nearest or d2 < nearD) and C.wantIt(key, c, tn) then nearest, nearD = key, d2 end
    end
    return nearest, nearD
end
function C.step(tn)
    C.checkMid()
    C.pendStep()
    if not (ROY.active and ROY.active()) then return end
    if C.hand then C.handStep() end
    if C.gb then C.gbStep() end
    if C.up or C.upPop then C.upStep() end
    if rule().st == "end" then return end      -- 12-22 打完了：C.finish 已经撤掉，等切回存档这两秒别又摆出来
    if isHost() and tn - C.sentAt >= C.RESEND then
        C.sentAt = tn
        for key in pairs(C.list) do broadcast(key) end
    end
    local p1, l = ROY.here()
    if not (p1 and l) then return end
    local pc = G.getP1PC and G.getP1PC() or nil
    local playing = not ROY.isOut and participant(myPid())
    for key, c in pairs(C.list) do
        local dx, dy = l.X - c.pos.x, l.Y - c.pos.y
        local d2 = dx * dx + dy * dy
        -- 12-21 用户"无法再被我拾取的墓，不再显示标记；墓碑还在，其他人还能看见标记"：没我能拿的 → 只有石碑（观战 / 出局的照常显示）
        local want = not playing or C.wantIt(key, c, tn)
        if d2 < C.SHOW_R * C.SHOW_R then
            if C.actors[key] == nil then C.show(key, c, p1, pc) end
            if want then C.tagStep(key, c, pc, d2 < C.TEXT_R * C.TEXT_R and "full" or "icon")
            elseif C.tags[key] then C.untag(key) end
        else
            if C.actors[key] ~= nil then
                local a = C.actors[key]
                if a then pcall(function() a:K2_DestroyActor() end) end
                C.actors[key] = nil
            end
            if c.owner == myPid() and want then C.tagStep(key, c, pc, "icon")      -- 自己的墓：150 米外也留一个标记，跑尸好找
            elseif C.tags[key] then C.untag(key) end
        end
    end
    -- 12-22：石碑和传送门都够得着时，一次按键只归近的那个（一样近归石碑）；PORTAL.step 里是同一条的另一半
    local nearest, nearD = C.nearest(l, tn)
    if nearest and ROY.portalNear then
        local e, pd = ROY.portalNear(l, tn)
        if e and pd < nearD then nearest = nil end
    end
    if nearest and pc then C.interact(nearest, p1, pc, tn) else C.input = nil end
    for key in pairs(C.actors) do if not C.list[key] then C.unshow(key) end end
    for key in pairs(C.tags) do if not C.list[key] then C.unshow(key) end end
end
-- 对局结束 / 离开房间（rulesEnd）：撤掉摆的东西；账留给房主（房间还在就还在）
function C.finish(why)
    for key in pairs(C.actors) do C.unshow(key) end
    for key in pairs(C.tags) do C.unshow(key) end      -- 自己的远处标记没有石碑
end
-- 换世界（读档前 / 换图回调，ROY.forgetWorldRefs）：石碑和头顶字随旧世界没了，只扔记录、绝不碰旧指针；账留着，还在这局里的话 C.step 会在新世界重新摆。
-- 12-22 05:05 / 22:02 两次崩溃：上一局的石碑换世界后没扔，下一局按 F1 换局清空时对它 K2_DestroyActor，读到已释放的内存（UE4SS.dll+0x40754e）
function C.forgetWorld()
    local n = 0
    for _, a in pairs(C.actors) do if a then n = n + 1 end end
    C.actors, C.tags, C.tagTxt, C.tagMode, C.wantAt = {}, {}, {}, {}, {}
    return n
end

-- ---------------------------------------------------------------- 12-21 用户"能创建一个坟墓方便我测试么，比如放一个满级木剑"
-- 测试用（royale_testdrop_on.txt 在才出现在工具页）：在面前 4 米放一块"自己的"墓碑，里面一把满级木剑（30 级、铸魂过），走过去按交互键拾取 / 换等级
C.TEST_ITEMS = "w:WoodenSwordHun:30/0/1"
function C.testGrave(why)
    if not C.enabled() then return false, "只有挑战 / 六十六天能放" end
    C.checkMid()
    local p1, l = ROY.here()
    if not (p1 and l) then return false, "读不到位置" end
    local fx, fy = 1, 0
    pcall(function() local f = p1:GetActorForwardVector(); fx, fy = f.X, f.Y end)
    C.seq = C.seq + 1
    local key = myPid() .. "_" .. (900 + C.seq)
    local pos = string.format("%.0f,%.0f,%.0f", l.X + fx * 400, l.Y + fy * 400, l.Z)
    local items = decItems(C.TEST_ITEMS)
    out("里武林（遗物）：测试墓碑 %s（%s）%s @ %s", key, tostring(why), C.TEST_ITEMS, pos)
    if isHost() then C.hostNew(myPid(), key, pos, items) else C.report(key, pos, items) end
    if ctx.notice then ctx.notice(T("测试墓碑", "TEST GRAVE"), T("面前 4 米 · 满级木剑", "4 M AHEAD · MAX WOODEN SWORD"), 2.5) end
    return true
end

-- ---------------------------------------------------------------- 领取补给：开号送的那几样（没有才给，1 级），能装上就装上
C.SUPPLY = { { k = "m", id = "Hulu" } }
-- 12-22 用户"复活时可以自动装备身上的武器影武和药瓶，如果还有空位就执行一次领取补给"：
-- 背包里还有的（没装着的）按等级从高到低填空格，药先挑还有次数的；饰品不管。填完主武器 / 影武 / 药还有空格 → 领一次补给（quiet：不单独弹提示）。
-- 返回 装上的名字列表（含补给里装上的）, 补给给了几件（没领 = nil）
C.NOT_WEAPON = { MoQie = true, Tang_HorseCartCombat = true, TangPrologue = true, HeiMoShangPrologue = true, ZhuGuangBaoQi = true, WoodenSword = true }      -- 剧情 / 占位兵器，不能拿来装
local function bagList(k)
    local ids, list = {}, {}
    bp()[KINDS[k].map]:ForEach(function(key) ids[#ids + 1] = nm(key) end)
    for _, id in ipairs(ids) do
        local f = idOk(id) and not C.NOT_WEAPON[id] and C.readMine(k, id)
        if f then
            local r = C.rank(k, f)
            if k == "m" then
                local left
                pcall(function() left = tonumber(entry(k, id).CurrentTime) end)
                if left == nil or left > 0 then r = r + 1e7 end
            end
            list[#list + 1] = { id = id, f = f, r = r }
        end
    end
    table.sort(list, function(a, b) if a.r ~= b.r then return a.r > b.r end; return a.id < b.id end)
    return list
end
-- 12-23 挑战里退出又回来：角色是重新拼的新号，把离开时背包里的兵器 / 影武 / 饰品 / 药还上（遗物里的不在背包里，不会变成两份）
function C.bagWire()
    local t = {}
    for _, k in ipairs({ "w", "s", "a", "m" }) do
        for _, it in ipairs(bagList(k)) do t[#t + 1] = encItem({ k = k, id = it.id, f = it.f }) end
    end
    return table.concat(t, ",")
end
function C.bagBack(wire, worn)
    local n, bad, on = 0, 0, {}
    for w in tostring(worn or ""):gmatch("[^,]+") do on[w] = true end
    local list = decItems(wire)
    for _, it in ipairs(list) do
        local mine = C.readMine(it.k, it.id)
        if not mine or C.rank(it.k, it.f) > C.rank(it.k, mine) then
            local ok, err = pcall(C.add, it.k, it.id, it.f)
            if ok then n = n + 1 else bad = bad + 1; out("!! 里武林（接回）：%s 没还上 %s", it.id, tostring(err)) end
        end
    end
    local mark = {}      -- 新号开局送的那几件只是垫着，让位给离开时装着的
    for _, it in ipairs(C.equipped()) do
        local key = it.k .. ":" .. it.id
        if not on[key] and not C.filler[key] then C.filler[key] = true; mark[#mark + 1] = key end
    end
    C.accLeft, C.swapFill = 6, true
    for pass = 1, 2 do      -- 先装离开时装着的，再拿别的填空格
        for _, it in ipairs(list) do
            if (on[it.k .. ":" .. it.id] or false) == (pass == 1) and (pass == 1 or it.k ~= "a") then pcall(C.equip, it.k, it.id, it.f) end
        end
    end
    C.accLeft, C.swapFill = 0, false
    for _, key in ipairs(mark) do C.filler[key] = nil end
    C.invalidate("接回")
    out("里武林（接回）：离开时的装备还上 %d 件%s", n, bad > 0 and ("，" .. bad .. " 件没成") or "")
    return n
end
local function freeSlots()
    local b, n = bp(), 0
    local ml, sl = C.pend and C.pend.m or rawSlots(b.MainWeapons), C.pend and C.pend.s or rawSlots(b.ShaqiWeapons)
    for _, v in ipairs(ml) do if isEmpty(v) then n = n + 1 end end
    for _, v in ipairs(sl) do if isEmpty(v) then n = n + 1 end end
    local t, d = medSlots(b)
    return n + (isEmpty(t) and 1 or 0) + (isEmpty(d) and 1 or 0)
end
function C.reequip(why)
    if not C.enabled() or not (P.KIT and P.KIT.NATIVE) then return {} end
    local names, given = {}, nil
    C.marking = true
    local ok, err = pcall(function()
        for _, k in ipairs({ "w", "s", "m" }) do
            for _, it in ipairs(bagList(k)) do
                if C.equip(k, it.id, it.f) then names[#names + 1] = C.name(k, it.id) end
            end
        end
        local free = freeSlots()
        if free > 0 then
            local worn
            given, worn = C.supply(string.format("%s，还有 %d 个空格", tostring(why), free), true)
            for _, n in ipairs(worn or {}) do names[#names + 1] = n end
        end
    end)
    C.marking = false
    if not ok then out("!! 里武林（复活装备）：出错 %s", tostring(err)) end
    out("里武林（复活装备）：%s，装上 %d 件：%s%s", tostring(why), #names, #names > 0 and table.concat(names, "、") or "-",
        given and string.format("；领了补给 %d 件", given) or "；格子满了，没领补给")
    return names, given
end
function C.supply(why, quiet)
    local worn = {}
    local got = {}
    local list = {}
    for _, g in ipairs(ROY.START_GIFTS or {}) do list[#list + 1] = { k = g.main and "w" or "s", id = g.id, name = g.name } end
    for _, g in ipairs(C.SUPPLY) do list[#list + 1] = g end
    accBegin()
    for _, g in ipairs(list) do
        if not C.readMine(g.k, g.id) then
            local ok, err = pcall(C.add, g.k, g.id, nil)
            if ok then
                got[#got + 1] = C.name(g.k, g.id)
                local okE, done = pcall(C.equip, g.k, g.id)
                if okE and done then worn[#worn + 1] = got[#got] end
            else out("!! 里武林（补给）：%s 没加上 %s", g.id, tostring(err)) end
        end
    end
    C.invalidate("补给")
    out("里武林（补给）：%s，补了 %d 件：%s", tostring(why), #got, #got > 0 and table.concat(got, "、") or "-")
    C.handFix("领补给")
    if ctx.notice and not quiet then ctx.notice(T("领取补给", "SUPPLIES"), #got > 0 and table.concat(got, "、") or T("开号装备都有了", "YOU ALREADY HAVE THEM"), 2.5) end
    return #got, worn
end

return C
end
