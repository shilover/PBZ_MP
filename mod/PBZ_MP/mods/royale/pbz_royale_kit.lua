-- pbz_royale_kit.lua —— 庞镇生存的局内背包（docs/ROYALE_KIT.md）
--
-- 只改临时数据、不改存档：
--   · 配装走游戏自带的临时整套配装（PushEquippedWeapons / PopEquippedWeapons），饰品卸下 / 装回（TakeOffAccessory / AssembleAccessory），
--     药只改当前次数；对局全程在 DIF 的否决存档里，这些都不会被自动存档写进去。结束（K.finish）全部还原。
--   · 局内背包（拿到的兵器 / 饰品 / 强化石 / 强化等级）只在拿到东西 / 强化时写一次本地文件，同一局重进接着用。
--   · 还原账本：开局写原配装 / 饰品格子 / 药量，还原完删；游戏中途退出后下次进游戏（K.cleanup）据此补还原。
--
-- K = require("pbz_royale_kit")(o)，o 里：
--   G（游戏适配层：loadoutLists / loadoutPush / loadoutPop / loadoutSnapshot / accEquipped / accSlots / accAssemble / backpack）
--   out, T, notice(title, sub, sec), file（局内背包文件）, ledger（还原账本文件）, owned(kind, id) → true/false/nil
--   pools = { weapon = {...}, shachi = {...}, accessory = {...} }, accIds（全部饰品 ID，问装了哪些用）, rand（默认 math.random）, io（测试注入）
--   tierRule()（可选，12-01 四档难度 docs/ROYALE_TIERS.md §3）→ nil（六十六天 / 没数据：照旧）或
--     { n = 1–3, pool = TIER_POOL[n]（weapon / shachi / med / acc）, mats = 本档材料 ID, bossDrop = function(Boss id) → { kind, id } / nil,
--       eliteDrop = function(精英 id) → { kind, id, n } / nil（ELITE_DROP：这只精英必掉的一件） }
return function(o)
local G = o.G or {}
local out = o.out or function() end
local T = o.T or function(zh) return zh end
local rand = o.rand or math.random
local IO = o.io or io

local K = {
    START_WEAPON = "WoodenSwordHun",
    START_POTION = 3,
    MAX_LV = 20,
    SLOTS = { weapon = 2, shachi = 2, accessory = 4 },
    -- 小怪：件数（60% 只给强化石 / 25% 1 件 / 10% 2 件 / 5% 3 件）；每件：50% 药 / 25% 兵器（主武器 / 影武各半）/ 25% 饰品
    MOB_COUNT = { { 0.60, 0 }, { 0.25, 1 }, { 0.10, 2 }, { 0.05, 3 } },
    MOB_ITEM = { { 0.50, "potion" }, { 0.25, "arms" }, { 0.25, "accessory" } },
    MOB_STONE = 1,              -- "只给强化石"那档给几块
    -- 11-29 用户："精英怪比普通怪掉落饰品和影武的概率高，也有概率掉主武器"（pbz_royale_mobsync.lua 的共享怪）：
    -- 普通怪的兵器只出影之武装（MOB_ITEM_SHARED，不出主武器）；精英至少 1 件（50% 1 / 35% 2 / 15% 3），
    -- 每件 20% 药 / 30% 影之武装 / 30% 饰品 / 20% 主武器
    MOB_ITEM_SHARED = { { 0.50, "potion" }, { 0.25, "shachi" }, { 0.25, "accessory" } },
    ELITE_COUNT = { { 0.50, 1 }, { 0.35, 2 }, { 0.15, 3 } },
    ELITE_ITEM = { { 0.20, "potion" }, { 0.30, "shachi" }, { 0.30, "accessory" }, { 0.20, "weapon" } },
    BOSS_STONE = { 3, 5 },
    PVP_MAX_ITEMS = 24,
    st = nil,                   -- 局内背包（见 fresh）
    orig = nil,                 -- 开局前的配装 / 饰品 / 药量（还原用）
    pushed = false,
    live = false,               -- begin 了、还没 finish
    -- 11-29 用户：庞镇改用模式专用的新号（开号默认配置 + 木剑），开局不再换配装 / 卸饰品 / 改药，也不再强制只用局内装备
    -- （以前的强制会把玩家在第二格装上的武器换掉，看起来像"只能装一把"）。false = 回到旧的局内背包（换木剑、卸饰品、药 3 次）
    NATIVE = true,
}
K.NAME = { weapon = { "主武器", "WEAPON" }, shachi = { "影之武装", "SHADOW WEAPON" }, accessory = { "饰品", "ACCESSORY" } }

-- 第 lv 级升下一级要几块：1–5 级 2 块、6–10 级 4 块、11–15 级 6 块、16–19 级 8 块，1 → 20 共 92 块（11-24 用户定：翻倍放慢）
K.COST_MUL = 2
function K.cost(lv) return K.COST_MUL * (1 + math.floor((lv - 1) / 5)) end
function K.mult(lv) lv = tonumber(lv) or 1; return lv > 1 and (1 + 0.1 * (lv - 1)) or 1.0 end

local function idOk(s) return type(s) == "string" and #s <= 64 and s:match("^[%w_]+$") ~= nil end
local function has(list, id)
    for _, x in ipairs(list or {}) do if x == id then return true end end
    return false
end
local function nameOf(v)
    local x = v
    pcall(function() x = v:get() end)
    if type(x) == "string" then return x end
    local ok, s = pcall(function() return x:ToString() end)
    return ok and type(s) == "string" and s or nil
end

-- ---------------------------------------------------------------- 文件（key=value，每行一项，值不含换行）
local function readKV(path)
    if not path then return nil end
    local f = IO.open(path, "r")
    if not f then return nil end
    local kv = {}
    for line in f:lines() do
        local k, v = line:match("^([%w_]+)=(.*)$")
        if k then kv[k] = v end
    end
    f:close()
    return kv
end
local function writeKV(path, kv, order)
    if not path then return false end
    local f = IO.open(path, "w")
    if not f then return false end
    for _, k in ipairs(order) do
        if kv[k] ~= nil then f:write(k, "=", tostring(kv[k]), "\n") end
    end
    f:close()
    return true
end
local function list(s)
    local t = {}
    for x in tostring(s or ""):gmatch("[^,]+") do if idOk(x) then t[#t + 1] = x end end
    return t
end
local function join(t) return table.concat(t or {}, ",") end

local ST_ORDER = { "v", "key", "lv", "stone", "w", "s", "a", "eqW", "eqS", "eqA", "kills", "potT", "potB", "tal" }
function K.save()
    local st = K.st
    if not (st and o.file) then return false end
    return writeKV(o.file, { v = 1, key = st.key, lv = st.lv, stone = st.stone, w = join(st.w), s = join(st.s), a = join(st.a),
        eqW = join(st.eqW), eqS = join(st.eqS), eqA = join(st.eqA), kills = st.kills, potT = st.potT, potB = st.potB, tal = join(st.tal) }, ST_ORDER)
end
local function fresh(key)
    return { key = key, lv = 1, stone = 0, w = { K.START_WEAPON }, s = {}, a = {}, eqW = { K.START_WEAPON }, eqS = {}, eqA = {}, kills = 0, tal = {} }
end
local function load(key)
    local kv = readKV(o.file)
    if not (kv and kv.key == key and kv.v == "1") then return nil end
    local st = { key = key, lv = math.max(1, math.min(K.MAX_LV, math.floor(tonumber(kv.lv) or 1))),
        stone = math.max(0, math.floor(tonumber(kv.stone) or 0)), w = list(kv.w), s = list(kv.s), a = list(kv.a),
        eqW = list(kv.eqW), eqS = list(kv.eqS), eqA = list(kv.eqA), kills = math.max(0, math.floor(tonumber(kv.kills) or 0)),
        potT = tonumber(kv.potT), potB = tonumber(kv.potB), tal = list(kv.tal) }
    if #st.w == 0 then st.w = { K.START_WEAPON } end
    if #st.eqW == 0 then st.eqW = { st.w[1] } end
    return st
end

-- ---------------------------------------------------------------- 游戏：药 / 饰品
local function backpack()
    local ok, bp = pcall(function() return G.backpack and G.backpack() end)
    return ok and bp or nil
end
-- 两格药：{ top = { id, cur, max }, bot = {…} }；读不到的格子 nil
function K.potions()
    local bp = backpack()
    if not bp then return nil end
    local r = {}
    for slot, field in pairs({ top = "TopMedicineID", bot = "BottomMedicineID" }) do
        local id
        pcall(function() id = nameOf(bp[field]) end)
        if id and id ~= "None" then
            pcall(function()
                bp.MedicineInfos:ForEach(function(k, v)
                    local ent
                    pcall(function() ent = v:get() end)
                    if nameOf(k) == id and ent ~= nil then
                        r[slot] = { id = id, cur = tonumber(ent.CurrentTime) or 0, max = tonumber(ent.MaxTime) or 3, ent = ent }
                    end
                end)
            end)
        end
    end
    return r
end
-- 12-02 用户"里武林杀怪掉落的血瓶不刷新 UI"：直接写药次数不会触发药格控件的委托，HUD 两格药（WB_quickslot_C）
-- 一直显示旧数字。控件自己的 UpdateNum（无参数，蓝图里就是 GetCurrentMedicineNum → 写数字）重读一遍；12-02 游戏内调过不崩
function K.potionUi()
    if type(FindAllOf) ~= "function" then return 0 end
    local n = 0
    pcall(function()
        for _, w in ipairs(FindAllOf("WB_quickslot_C") or {}) do
            if pcall(function() w:UpdateNum() end) then n = n + 1 end
        end
    end)
    return n
end
-- 12-17 用户"药吃完图标变灰，杀小怪补了次数图标没变回来"：图标灰度是药格控件 WB_quickslot_C 的
-- TopCurRatio / BottomCurRatio（游戏内实测：AddMedicineAmount 只改次数、不改显示次数也不复原图标；控件的 Restore_Bottom 调了也没变）。
-- 实测有效：写次数 + 显示次数 → UpdateNum → 两个比例写 1 → "Update Top Medicine" / UpdateBottomBrush
function K.potionIconRestore(id)
    local bp = backpack()
    if type(FindAllOf) ~= "function" or not (bp and id) then return 0 end
    local top, bot
    pcall(function() top = nameOf(bp.TopMedicineID) end)
    pcall(function() bot = nameOf(bp.BottomMedicineID) end)
    local n = 0
    pcall(function()
        for _, w in ipairs(FindAllOf("WB_quickslot_C") or {}) do
            if id == top and pcall(function()
                w.TopCurRatio = 1.0; w.TopTargetRatio = 1.0
                w["Update Top Medicine"](w)
            end) then n = n + 1 end
            if id == bot and pcall(function()
                w.BottomCurRatio = 1.0; w["Bottom Target Ratio"] = 1.0
                w:UpdateBottomBrush()
            end) then n = n + 1 end
        end
    end)
    return n
end
local function setPotion(p, n)
    if not (p and p.ent) then return false end
    n = math.max(0, math.min(p.max or n, n))
    local old = tonumber(p.cur) or 0
    local ok = pcall(function() p.ent:SetCurrentTime(n) end)
    pcall(function() p.ent:SetDisplayTime(n) end)
    K.potionUi()
    if n > old and n > 0 then
        local k = K.potionIconRestore(p.id)
        if old <= 0 then out("庞镇生存（药格）：%s %d → %d，复原药格图标 %d 处", p.id, old, n, k) end
    end
    return ok
end
local function takeOffAcc(idx)
    local bp = backpack()
    if not bp then return false, "没有背包子系统" end
    local ok, err = pcall(function() return bp:TakeOffAccessory(idx) end)
    return ok, not ok and tostring(err) or nil
end
-- 装着的饰品（按格子顺序；读不到顺序就按图鉴顺序，日志写明）
local function accNow()
    local eq = G.accEquipped and G.accEquipped(o.accIds or {})
    if not eq then return nil, "读不到装了哪些饰品" end
    if #eq == 0 then return eq, "没装" end
    local slots, why = nil, nil
    if G.accSlots then slots, why = G.accSlots(eq) end
    if slots then return slots, why end
    return eq, "!! 读不到格子顺序，按图鉴顺序（" .. tostring(why) .. "）"
end

local function sameSet(a, b)
    local n = {}
    for _, v in ipairs(a or {}) do n[string.lower(v)] = (n[string.lower(v)] or 0) + 1 end
    for _, v in ipairs(b or {}) do
        local k = string.lower(v)
        if not n[k] then return false end
        n[k] = n[k] - 1
        if n[k] == 0 then n[k] = nil end
    end
    return next(n) == nil
end
-- ---------------------------------------------------------------- 配装
local function pushKit(why)
    local st = K.st
    if K.pushed and G.loadoutPop then
        local okP, errP = G.loadoutPop()
        K.pushed = false
        if not okP then out("!! 庞镇生存（局内背包）：换配装前先换回失败 %s", tostring(errP)) end
    end
    local okP, errP = false, "没有 loadoutPush"
    if G.loadoutPush then okP, errP = G.loadoutPush(st.eqW, st.eqS, 0, 0) end
    K.pushed = okP == true
    out("庞镇生存（局内背包）：配装换成 主 %s / 影 %s（%s）：%s", join(st.eqW), #st.eqS > 0 and join(st.eqS) or "-", why,
        okP and "成功" or tostring(errP))
    return K.pushed
end
local function equipAcc(id, idx)
    local ok, err = false, "没有 accAssemble"
    if G.accAssemble then ok, err = G.accAssemble(id, idx) end
    out("庞镇生存（局内背包）：饰品 %s 装到第 %d 格：%s", id, idx + 1, ok and "成功" or tostring(err))
    return ok
end

local LEDGER_ORDER = { "key", "m", "s", "acc", "accWay", "potTop", "potBot" }
local function writeLedger()
    local og = K.orig
    if not og then return end
    writeKV(o.ledger, { key = K.st and K.st.key or "", m = join(og.m), s = join(og.s), acc = join(og.acc), accWay = og.accWay and "slot" or "guess",
        potTop = og.pot and og.pot.top and (og.pot.top.id .. ":" .. og.pot.top.cur) or "",
        potBot = og.pot and og.pot.bot and (og.pot.bot.id .. ":" .. og.pot.bot.cur) or "" }, LEDGER_ORDER)
end
local function dropLedger() if o.ledger then pcall(o.remove or os.remove, o.ledger) end end

-- 开局（倒计时 / 开打 / 中途进 / 过图后都会调，幂等）：key = epoch:局号
function K.begin(key, why)
    if K.live and K.st and K.st.key == key then
        if K.NATIVE then
            K.talentKeep(why)
            if o.attrKeep then pcall(o.attrKeep, why, true) end      -- 加属性道具的效果没了（过图 / 读档）补挂
            return true
        end
        if G.loadoutSnapshot and G.loadoutSnapshot() == false and K.pushed then
            K.pushed = false
            pushKit("游戏的临时配装快照没了（过图 / 剧情？），重新换上局内配装")
        end
        return true
    end
    if K.live then K.finish("换了一局") end
    K.cleanup("开局前")
    if K.NATIVE then
        local st0 = load(key)
        K.st = st0 or fresh(key)
        K.orig, K.pushed, K.live = nil, false, true
        if st0 then K.talentKeep("接着上次的局内背包") end
        if o.attrKeep then pcall(o.attrKeep, "开局", false) end      -- 按背包数量挂一遍黑石 / 杀气琥珀 / 大型记忆之花的加属性效果
        local has = G.hasWeapon and G.hasWeapon(K.START_WEAPON)
        out("庞镇生存（局内背包）：%s（%s）；用新号自己的配置，不换装、不改药；木剑 %s", st0 and "接着上次的局内背包" or "新的一局",
            tostring(why or "-"), has == true and "已经有" or (has == false and "没有（!! 送木剑还没做）" or "读不到"))
        K.save()
        return true
    end
    local st = load(key)
    local resumed = st ~= nil
    K.st = st or fresh(key)
    -- 原样记下来（账本先写，后改游戏）
    local m, s = nil, nil
    if G.loadoutLists then m, s = G.loadoutLists() end
    local acc, accWay = accNow()
    local pot = K.potions() or {}
    K.orig = { m = m or {}, s = s or {}, acc = acc or {}, accWay = acc ~= nil and accWay and not accWay:find("^!!"), accRead = acc ~= nil,
               pot = { top = pot.top and { id = pot.top.id, cur = pot.top.cur }, bot = pot.bot and { id = pot.bot.id, cur = pot.bot.cur } } }
    -- 11-29：上次还原核对不上留下的账本还在 → 原配装以账本为准，不拿现在的（可能是局内配装）覆盖它
    local kvOld = readKV(o.ledger)
    if kvOld and (kvOld.m or "") ~= "" then
        local og = K.ledgerOrig(kvOld)
        out("!! 庞镇生存（局内背包）：上次的账本还在（原配装没换回），这局还原时照账本：主 %s / 影 %s / 饰品 %s", kvOld.m or "-", kvOld.s or "-", kvOld.acc or "-")
        K.orig.m, K.orig.s, K.orig.acc, K.orig.accWay = og.m, og.s, og.acc, kvOld.accWay == "slot"
        if og.pot.top or og.pot.bot then K.orig.pot = og.pot end
    else
        writeLedger()
    end
    out("庞镇生存（局内背包）：%s（%s）；原配装 主 %s / 影 %s；饰品 %s（%s）；药 %s / %s", resumed and "接着上次的局内背包" or "新的一局，从木剑开始",
        why or "-", join(K.orig.m), join(K.orig.s), acc and (#acc > 0 and join(acc) or "无") or "读不到", tostring(accWay),
        pot.top and (pot.top.id .. "×" .. pot.top.cur) or "-", pot.bot and (pot.bot.id .. "×" .. pot.bot.cur) or "-")
    K.live = true
    pushKit("开局")
    -- 饰品：从后往前卸（卸前面的格子后面会不会往前挪没实测），再按局内背包装
    if acc then
        for i = #acc, 1, -1 do
            local ok, err = takeOffAcc(i - 1)
            if not ok then out("!! 庞镇生存（局内背包）：卸第 %d 格饰品 %s 失败 %s", i, acc[i], tostring(err)) end
        end
        out("庞镇生存（局内背包）：卸下饰品 %d 件", #acc)
    end
    for i, id in ipairs(K.st.eqA) do equipAcc(id, i - 1) end
    -- 药：重进同一局时不再改成 3（游戏里的次数就是局内的次数）；K.suspend 暂停过的按暂停时记下的局内次数放回
    if resumed and (K.st.potT or K.st.potB) then
        if K.st.potT then setPotion(pot.top, K.st.potT) end
        if K.st.potB then setPotion(pot.bot, K.st.potB) end
        out("庞镇生存（局内背包）：药按暂停前的局内次数放回 %s / %s", tostring(K.st.potT or "-"), tostring(K.st.potB or "-"))
        K.st.potT, K.st.potB = nil, nil
    end
    if not resumed then
        local okT = setPotion(pot.top, K.START_POTION)
        local okB = pot.bot == nil or setPotion(pot.bot, 0)
        out("庞镇生存（局内背包）：药 %s 设为 %d 次、%s 设为 0 次：%s", pot.top and pot.top.id or "-", K.START_POTION,
            pot.bot and pot.bot.id or "-", (okT and okB) and "成功" or "!! 有失败")
    end
    K.save()
    return true
end

-- 11-29：用户存档里主武器被写成 [木剑, None]、第二格空着。查存档备份：11-24 11:52:55 那份就是开局"游戏传送去出生点"的那一秒，
-- 当时日志写着已经"进否决存档 成功"，但敲钟传送那次存档照样写了——否决存档拦不住游戏传送的存档；而且换图让游戏丢了临时配装快照，
-- 局内配装成了"真配装"。所以：我们自己发起游戏传送 / 换图之前先 K.suspend 暂停（原配装 / 饰品 / 药全部换回、局内药量记进局内背包文件），
-- 到了再按同一个 key 接着开（K.begin 走 resumed）。
function K.suspend(why)
    if not K.live then return false end
    if K.NATIVE then return true end            -- 没换过东西，传送照常进行，到了 K.begin 走同一局
    local pot = K.potions() or {}
    if K.st then
        K.st.potT = pot.top and pot.top.cur or nil
        K.st.potB = pot.bot and pot.bot.cur or nil
        K.save()
    end
    out("庞镇生存（局内背包）：暂停（%s），先把原配装换回去", tostring(why or "-"))
    return K.finish(why)
end

-- 结束（对局结束 / 取消 / 换局）：配装换回、饰品装回原格子、药量还原、删账本。局内背包文件留着（同一局重进接着用）
function K.finish(why)
    if not K.live then return false end
    K.live = false
    if K.NATIVE then K.talentDrop(why); K.save(); return true end
    local og = K.orig or {}
    local ok = K.restoreGame(og, why)
    K.orig = nil
    if ok ~= false then dropLedger() end      -- 11-29：换回后核对不上就留着账本（见 K.restoreGame 末尾）
    return true
end
function K.restoreGame(og, why)
    local parts = {}
    if G.loadoutSnapshot == nil or G.loadoutSnapshot() ~= false then
        local okP, errP = false, "没有 loadoutPop"
        if G.loadoutPop then okP, errP = G.loadoutPop() end
        parts[#parts + 1] = "配装换回 " .. (okP and "成功" or tostring(errP))
    else
        parts[#parts + 1] = "游戏已经没有临时配装快照（不用换回）"
    end
    K.pushed = false
    -- 饰品：先卸掉现在装着的（局内装上的），再按原格子装回
    local now = accNow()
    if now then for i = #now, 1, -1 do takeOffAcc(i - 1) end end
    local bad = 0
    for i, id in ipairs(og.acc or {}) do
        local ok = G.accAssemble and G.accAssemble(id, i - 1)
        if not ok then bad = bad + 1 end
    end
    parts[#parts + 1] = string.format("饰品装回 %d 件%s", #(og.acc or {}), bad > 0 and ("（失败 " .. bad .. "）") or "")
    local pot = K.potions() or {}
    for slot, want in pairs(og.pot or {}) do
        local p = pot[slot]
        if p and want and p.id == want.id then
            setPotion(p, want.cur)
            parts[#parts + 1] = string.format("药 %s 还原 %d 次", want.id, want.cur)
        elseif want then
            parts[#parts + 1] = string.format("!! 药 %s 对不上（现在 %s），没还原", want.id, p and p.id or "-")
        end
    end
    out("庞镇生存（局内背包）：还原（%s）：%s", tostring(why or "-"), table.concat(parts, "；"))
    -- 11-29：换回后核对主武器 / 影之武装。换图丢了游戏的临时配装快照后又换过局内配装的话，Pop 回去的还是局内配装——
    -- 对不上就别当成功：留账本、屏幕和日志写明原配装请手动换回
    if G.loadoutLists and og.m and #og.m > 0 then
        local m, s2 = G.loadoutLists()
        if m and (join(m) ~= join(og.m) or join(s2) ~= join(og.s)) then
            out("!! 庞镇生存（局内背包）：换回后配装和原来对不上：现在 主 %s / 影 %s；原来 主 %s / 影 %s。请手动换回，账本留在 %s",
                join(m), join(s2), join(og.m), join(og.s), tostring(o.ledger))
            if o.notice then
                o.notice(T("里武林：配装没换回", "Wulin: loadout not restored"),
                    string.format(T("原来 主 %s / 影 %s，请手动换回", "was main %s / shadow %s, please re-equip"), join(og.m), join(og.s)), 10.0)
            end
            K.mismatch = { m = og.m, s = og.s, acc = og.acc }
            return false
        end
    end
    return true
end
-- 进游戏 / 开局前：上次没还原就退出了（账本还在）→ 补还原
function K.ledgerOrig(kv)
    local og = { m = list(kv.m), s = list(kv.s), acc = list(kv.acc), pot = {} }
    for slot, k in pairs({ top = "potTop", bot = "potBot" }) do
        local id, cur = tostring(kv[k] or ""):match("^([%w_]+):(%d+)$")
        if id then og.pot[slot] = { id = id, cur = tonumber(cur) } end
    end
    return og
end
function K.cleanup(why)
    if K.live then return false end
    local kv = readKV(o.ledger)
    if not kv then return false end
    local og = K.ledgerOrig(kv)
    -- 游戏重进过（临时配装快照没了）：对局全程在否决存档里，读回来的就是存档里的原样，不用动（11-24 实测：
    -- 重进后背包还没就绪，药读不到，以前会报"药对不上"）。快照还在（只重载了模组）才真的还原
    -- 11-29：以前这里认定"游戏是从存档重新读的，本来就是原样"直接删账本——可存档要是在局内配装时被写过（11-24 游戏传送），
    -- 原配装就只剩账本这一份记录了。现在先比：读到的配装 / 饰品和账本一样才删；不一样就留着账本、屏幕和日志写明原配装请手动换回
    if G.loadoutSnapshot and G.loadoutSnapshot() == false then
        local m, s2 = nil, nil
        if G.loadoutLists then m, s2 = G.loadoutLists() end
        local acc = accNow()
        local same = m ~= nil and join(m) == join(og.m) and join(s2) == join(og.s) and (acc == nil or sameSet(acc, og.acc))
        if same then
            out("庞镇生存（局内背包）：上次没还原就退出了（%s）；读回来的配装 / 饰品和账本一样（主 %s / 影 %s / 饰品 %s），不用还原",
                tostring(why), kv.m or "-", kv.s or "-", kv.acc or "-")
            dropLedger()
            return true
        end
        if m == nil then
            out("庞镇生存（局内背包）：上次没还原就退出了（%s），配装还读不到，账本留着等下次再比", tostring(why))
            return false
        end
        out("!! 庞镇生存（局内背包）：存档里的配装和账本对不上——局内配装可能被存进存档了。现在 主 %s / 影 %s / 饰品 %s；原来 主 %s / 影 %s / 饰品 %s。请手动换回，账本留在 %s",
            join(m), join(s2), acc and join(acc) or "?", kv.m or "-", kv.s or "-", kv.acc or "-", tostring(o.ledger))
        if o.notice then
            o.notice(T("里武林：配装可能没换回", "Wulin: loadout may not be restored"),
                string.format(T("原来 主 %s / 影 %s，请手动换回（详见日志）", "was main %s / shadow %s, please re-equip (see log)"), kv.m or "-", kv.s or "-"), 10.0)
        end
        K.mismatch = { m = og.m, s = og.s, acc = og.acc }
        return false
    end
    out("庞镇生存（局内背包）：发现上次没还原的账本（%s），补还原；原配装 主 %s / 影 %s / 饰品 %s", tostring(why), kv.m or "-", kv.s or "-", kv.acc or "-")
    K.restoreGame(og, "补还原")
    dropLedger()
    return true
end

-- ---------------------------------------------------------------- 强化
-- 11-30：新号模式去掉模组的强化（用游戏原生强化），没有局内强化等级 → nil（标准数值 / PvP 照存档等级）
function K.level() if K.NATIVE then return nil end; return K.live and K.st and K.st.lv or nil end
local function levelUp()
    local st, n = K.st, 0
    while st.lv < K.MAX_LV and st.stone >= K.cost(st.lv) do
        st.stone = st.stone - K.cost(st.lv)
        st.lv = st.lv + 1
        n = n + 1
    end
    if n > 0 then
        out("庞镇生存（强化）：+%d → %d 级（伤害倍率 %.1f），剩强化石 %d", n, st.lv, K.mult(st.lv), st.stone)
        if o.notice then
            o.notice(string.format(T("强化 +%d", "UPGRADE +%d"), st.lv - 1),
                string.format(T("伤害倍率 ×%.1f", "DAMAGE ×%.1f"), K.mult(st.lv)), 2.5)
        end
    end
    return n
end
function K.addStone(n)
    if not (K.live and K.st) then return 0 end
    n = math.max(0, math.floor(tonumber(n) or 0))
    if n <= 0 then return 0 end
    K.st.stone = K.st.stone + n
    return n
end

-- ---------------------------------------------------------------- 拿东西
local SLOT_LIST = { weapon = "eqW", shachi = "eqS", accessory = "eqA" }
local BAG_LIST = { weapon = "w", shachi = "s", accessory = "a" }
-- 抽一件：自己存档里有、局内背包里还没有的。抽不到 nil
local TIER_KIND = { weapon = "weapon", shachi = "shachi", accessory = "acc" }
local function tierRule()
    if not (K.NATIVE and o.tierRule) then return nil end
    local ok, r = pcall(o.tierRule)
    return ok and type(r) == "table" and r or nil
end
K.tierRule = tierRule
function K.pick(kind)
    local pool, cand = (o.pools or {})[kind] or {}, {}
    local tr = tierRule()
    if tr then pool = (tr.pool or {})[TIER_KIND[kind] or kind] or {} end      -- 一到三档：本档随机库（宝箱 / 精英）
    local bag = K.st and K.st[BAG_LIST[kind]] or {}
    for _, id in ipairs(pool) do
        -- 11-30：新号模式（庞镇存档）掉的是真东西——挑庞镇角色还没有的；旧的局内背包版是"真存档里有、局内没有的"
        local okOwn
        if K.NATIVE then okOwn = not o.owned or o.owned(kind, id) ~= true
        else okOwn = not o.owned or o.owned(kind, id) == true end
        if idOk(id) and not has(bag, id) and okOwn then cand[#cand + 1] = id end
    end
    if #cand == 0 then return nil end
    return cand[rand(#cand)]
end
-- 加进局内背包；有空位自动装上。返回 "equip" / "bag" / nil（重复 / 不认）
function K.add(kind, id, quiet)
    if not (K.live and K.st and BAG_LIST[kind] and idOk(id)) then return nil end
    local st = K.st
    local bag, eq = st[BAG_LIST[kind]], st[SLOT_LIST[kind]]
    if has(bag, id) then return nil end
    if K.NATIVE then
        -- 11-30 用户"宝箱能打开了，但 mod 额外给的武器之类没了"：新号模式直接进游戏背包（庞镇存档里的真东西），用原生界面装备 / 强化
        if not o.grant then return nil end
        local okG = o.grant(kind, id)
        if not okG or (o.owned and o.owned(kind, id) == false) then
            out("!! 庞镇生存（掉落）：%s %s 加进游戏背包失败", K.NAME[kind][1], id)
            return nil
        end
        bag[#bag + 1] = id
        out("庞镇生存（掉落）：%s %s → 游戏背包", K.NAME[kind][1], id)
        if o.notice and not quiet then
            local nm = o.itemName and o.itemName(kind, id) or id
            o.notice(string.format(T("获得%s：%s", "GOT %s: %s"), T(K.NAME[kind][1], K.NAME[kind][2]), nm),
                T("已放进背包（原生界面装备）", "IN YOUR INVENTORY"), 2.5)
        end
        return "bag"
    end
    if o.owned and o.owned(kind, id) ~= true then return nil end
    bag[#bag + 1] = id
    local res = "bag"
    if #eq < K.SLOTS[kind] and not K.NATIVE then
        eq[#eq + 1] = id
        res = "equip"
        if kind == "accessory" then equipAcc(id, #eq - 1) else pushKit("拿到 " .. id) end
    end
    out("庞镇生存（掉落）：%s %s → %s", K.NAME[kind][1], id, res == "equip" and "装上" or "进局内背包")
    if o.notice and not quiet then
        local nm = o.itemName and o.itemName(kind, id) or id
        o.notice(string.format(T("获得%s：%s", "GOT %s: %s"), T(K.NAME[kind][1], K.NAME[kind][2]), nm),
            res == "equip" and T("已装上", "EQUIPPED") or T("在局内背包（面板里换）", "IN RUN BAG (SWAP IN PANEL)"), 2.5)
    end
    return res
end
-- 药：两格里没满的那格 +n（不超过上限；两格都没满补用得多的那格，一样多补上格）；quiet = 不单独弹提示（新号掉落合在一条里）
-- 12-17 用户"杀小怪补血瓶只补其中一个，另一个不补"：以前只看上格，上格满了就不给，下格永远补不上
function K.potion(n, quiet)
    local pot = K.potions()
    if not pot then return false end
    local p
    for _, c in ipairs({ pot.top, pot.bot }) do
        if c and (c.max or 0) > c.cur then
            if not p or (c.cur / c.max) < (p.cur / p.max) then p = c end
        end
    end
    if not p then
        local f = pot.top or pot.bot
        if not f then return false end
        out("庞镇生存（掉落）：药两格都满（%s %d%s），这次不给（11-24：药满不再换强化石）", f.id, f.cur,
            pot.top and pot.bot and string.format(" / %s %d", pot.bot.id, pot.bot.cur) or "")
        return false
    end
    local want = math.min(p.max, p.cur + (n or 1))
    setPotion(p, want)
    out("庞镇生存（掉落）：药 %s %d → %d", p.id, p.cur, want)
    if o.notice and not quiet then o.notice(T("拾取药品", "POTION"), string.format("%s +%d", o.itemName and o.itemName("medicine", p.id) or p.id, want - p.cur), 1.5) end
    return true
end
local function roll(tbl)
    local r, acc = rand(), 0
    for _, row in ipairs(tbl) do
        acc = acc + row[1]
        if r < acc then return row[2] end
    end
    return tbl[#tbl][2]
end
local function giveOne(kind, noWeapon)
    if kind == "potion" then return K.potion(1) end
    if kind == "arms" then kind = rand() < 0.5 and "weapon" or "shachi" end
    local id = K.pick(kind)
    if not id and kind ~= "accessory" and not (noWeapon and kind == "shachi") then           -- 这一类抽光了：兵器换另一类再试
        kind = kind == "weapon" and "shachi" or "weapon"
        id = K.pick(kind)
    end
    if id and K.add(kind, id) then return true end
    K.addStone(1)
    out("庞镇生存（掉落）：%s 抽不到没拿过的，换成 1 块强化石", K.NAME[kind] and K.NAME[kind][1] or kind)
    return false
end
-- ---------------------------------------------------------------- 新号模式掉落（11-30 用户单子）
-- 去掉模组自己的强化（强化石 / 局内强化等级）：新号用游戏原生的强化，掉落给的是真材料 / 真东西，直接进游戏背包。
-- 规则和以前一样"先掷件数，再逐件掷是什么"：
--   小怪：初级材料（全部种类）/ 药瓶补充 / 意识尘埃
--   精英：必回 1 暗源；随机 中级材料 / 随机饰品 / 随机没有的药瓶 / 黑石 / 杀气琥珀 / 大型记忆之花（后三样各最多 10 个）
--   中途 Boss：必掉 1 件兵器（主武器或影之武装）；再随机 高级材料 / 随机武器 / 随机影之武装 / 随机铸魂材料 / 黑石 / 杀气琥珀 / 大型记忆之花 / 随机激活一个天赋（12-17 用户：去掉了，不再产出）
--   湮灭 Boss：必掉 1 件兵器（主武器或影之武装）+ 1 件铸魂材料 + 黑石 + 杀气琥珀 + 大型记忆之花，再掷一次中途 Boss 的随机部分
--   （11-30 用户：湮灭 Boss 必掉里去掉天赋；中途 Boss 必掉一件武器 / 影武）
-- 某一件给不了（满了 / 没有新的 / 读不到）就换成这一档的材料，不白掉。
-- 用户说的"大型生命之花"在游戏里叫大型记忆之花（FA_*，集齐提升生命上限；UI_AbilityWidget_01）
local function ids(prefix, list) local t = {}; for i, x in ipairs(list) do t[i] = prefix .. x end; return t end
K.MAT = {      -- 武器强化 9 个系列各三档（Weapon_Material_01–27，每 3 个一系列）+ 饰品打磨 + 药瓶升级
    mat1 = ids("Weapon_Material_", { "01", "04", "07", "10", "13", "16", "19", "22", "25" }),
    mat2 = ids("Weapon_Material_", { "02", "05", "08", "11", "14", "17", "20", "23", "26" }),
    mat3 = ids("Weapon_Material_", { "03", "06", "09", "12", "15", "18", "21", "24", "27" }),
}
table.insert(K.MAT.mat1, "Ac_Material_1"); table.insert(K.MAT.mat1, "Medi_Material_1")
table.insert(K.MAT.mat2, "Ac_Material_4"); table.insert(K.MAT.mat2, "Medi_Material_2")
table.insert(K.MAT.mat3, "Medi_Material_3")      -- 饰品打磨只有两档
K.MAT_N = { mat1 = { 1, 3 }, mat2 = { 1, 2 }, mat3 = { 1, 1 } }      -- 一件材料给几个
-- 12-17 用户"非影武的三类材料，掉落数量翻倍"：主武器的三种金属（铸造 / 双生 / 长板，各档 = Weapon_Material_01–09）数量 ×2；
-- 溶剂和影武材料不变。全随机 / 固定掉落都算
K.MAIN_METAL_X = 2
function K.matQty(id, n)
    local k = tonumber(tostring(id or ""):match("^Weapon_Material_(%d+)$"))
    if k and k >= 1 and k <= 9 then return n * K.MAIN_METAL_X end
    return n
end
K.DUST = { 300, 800 }                                                   -- 一件"货币"给多少意识尘埃
-- 12-21 用户"精英和 Boss 也加上意识尘埃掉落，分别是小怪的 3 倍和 10 倍"：必掉，数量 = 小怪那份 × 倍数（宝箱走精英表，也是 3 倍）
K.DUST_X = { elite = 3, boss = 10 }
-- 12-21 用户"小怪的武器升级材料掉落数量 ×1.5"：小怪掉的主武器金属 / 溶剂 / 影武材料数量 ×1.5（四舍五入；主武器金属的 ×2 照旧叠上）；
-- 饰品打磨 / 药瓶升级材料不算
K.MOB_MAT_X = 1.5
function K.mobQty(id, n)
    local s = tostring(id or "")
    if s:match("^Ac_Material_") or s:match("^Medi_Material_") then return n end
    return math.floor(n * K.MOB_MAT_X + 0.5)
end
K.HEISHI, K.HUPO, K.CAP = "Item_001", "Item_002", 10                    -- 黑石 / 杀气琥珀，各最多 10 个（游戏本身也是 10 个）
-- 铸魂材料（catalog 里写"可用于 xx 铸魂"的成品；碎片、魔切 / 魔手这两把没投放的不算）
K.SOUL = { "TU_01001", "TU_02001", "TU_1302", "TU_03001", "TU_03002", "TU_03003", "TU_04001", "TU_04003", "TU_05003", "TU_05004",
    "TU_06001", "TU_06002", "TU_06004", "TU_06005", "TU_07001", "TU_0701", "TU_08001", "TU_08002", "TU_09001", "TU_0901", "TU_10001",
    "TU_10002", "TU_10003", "TU_11002", "TU_11003", "TU_11005", "TU_11006", "TU_11007", "TU_1101", "TU_11011", "TU_11012", "TU_12001",
    "TU_12002", "TU_13001", "TU_13005", "TU_14001", "TU_15001", "TU_15002", "TU_17001", "TU_18001", "TU_18008", "TU_18009", "TU_18011",
    "TU_19001", "TU_19002", "TU_19003", "TU_19004", "TU_19005", "TU_19006" }
-- 大型记忆之花（每朵 1 个；最多拿到 10 朵）
K.FLOWER = { "FA_0201", "FA_0202", "FA_0203", "FA_0205", "FA_0206", "FA_0300", "FA_0301", "FA_0303", "FA_0304", "FA_0310", "FA_0401",
    "FA_0501", "FA_0502", "FA_0503", "FA_0505", "FA_0600", "FA_0601", "FA_0602", "FA_0603", "FA_0604", "FA_0701", "FA_0702", "FA_0704",
    "FA_0801", "FA_0804", "FA_1100", "FA_1200", "FA_1201", "FA_1300", "FA_1301", "FA_1800", "FA_1802", "FA_1803", "FA_1804", "FA_7000" }
-- 药（随机"新种类"：庞镇角色还没有的；药葫芦开号就有）
K.MEDS = { "Hulu", "GuiShen", "RongQi", "NingFengDan", "Medicine_Duration", "Medicine_Recover", "Medicine_ResistanceElement",
    "Medicine_Interrupt", "Medicine_ShachiAttack", "Medicine_AdditionalRecover", "KuYe", "FeiJiu", "Medicine_Ghost", "Medicine_Element",
    "Medicine_UltimateCharge", "JinJiHeJi", "Medicine_Attack" }
-- 天赋 = 标准数值那 24 个 GE_Talent_*（main.lua STD.TALENT_GE；_GrantGA 是配套的不单抽）；带 _2 的要先有不带的那个。
-- 只在这一局里生效（挂在角色身上的效果，结束摘掉；过图后重新挂）
K.TALENTS = { "DecreaseStanceShachiCost", "DecreaseSwitchWeaponCooldown", "DecreaseSwitchWeaponCooldown_2", "EnableDashDuringLightAttack",
    "EnableDashEscapeWhenBroken", "EnableDrawAttack", "EnableExecutionRecoverBullet", "EnableExecutionRecoverHealthAndShachi",
    "EnableIntoSuperSprint", "EnableNotConsumeBullet", "EnableOffset", "EnablePerfectDeflectRecoveryShachi", "EnableRecoveryMedicine",
    "EnableShachiAttachWhenNotEnoughShachi", "EnableSkipJump", "EnableTenacity", "EnableUseMedicineWhenHit", "IncreaseShachiWeaponMaxCount",
    "IncreaseShachiWeaponMaxCount_2", "IncreaseUltimateCharge", "IncreaseUltimateCharge_2", "ShachiWeaponExecution", "UltimateInvulnerable" }
-- 游戏天赋树显示名（DT_AbilityNodesTable 与 Game.locres）。
local TALENT_NAMES = {
    DecreaseStanceShachiCost = { "气定神闲", "STEADY COMPOSURE" },
    DecreaseSwitchWeaponCooldown = { "游刃有余·一式", "MASTERFUL FLOW · LV. 1" },
    DecreaseSwitchWeaponCooldown_2 = { "游刃有余·二式", "MASTERFUL FLOW · LV. 2" },
    EnableDashDuringLightAttack = { "收放自如", "FLUID FORM" },
    EnableDashEscapeWhenBroken = { "金蝉脱壳", "CICADA'S ESCAPE" },
    EnableDrawAttack = { "先声夺人", "OPENING STRIKE" },
    EnableExecutionRecoverBullet = { "生生不息·二式", "ENDLESS RENEWAL · LV. 2" },
    EnableExecutionRecoverHealthAndShachi = { "生生不息·一式", "ENDLESS RENEWAL · LV. 1" },
    EnableIntoSuperSprint = { "日行千里", "THOUSAND-MILE STRIDE" },
    EnableNotConsumeBullet = { "无影无形", "SHADOWLESS FORM" },
    EnableOffset = { "行云流水", "FLOW LIKE WATER" },
    EnablePerfectDeflectRecoveryShachi = { "四两拨千斤", "REDIRECT FORCE" },
    EnableRecoveryMedicine = { "以血凝药", "BLOOD REMEDY" },
    EnableShachiAttachWhenNotEnoughShachi = { "破釜沉舟", "ALL OR NOTHING" },
    EnableSkipJump = { "瞬身", "FLASH STEP" },
    EnableTenacity = { "绝处逢生", "AGAINST ALL ODDS" },
    EnableUseMedicineWhenHit = { "急救", "QUICK REMEDY" },
    IncreaseShachiWeaponMaxCount = { "气沉渊海·一式", "STILL DEPTHS · LV. 1" },
    IncreaseShachiWeaponMaxCount_2 = { "气沉渊海·二式", "STILL DEPTHS · LV. 2" },
    IncreaseUltimateCharge = { "极境·一式", "ASCENDANCE · LV. 1" },
    IncreaseUltimateCharge_2 = { "极境·二式", "ASCENDANCE · LV. 2" },
    ShachiWeaponExecution = { "气劲流转", "FLOWING CHI" },
    UltimateInvulnerable = { "心如止水", "STILL MIND" },
}
K.LOOT = {
    normal = { count = { { 0.60, 1 }, { 0.25, 2 }, { 0.10, 3 }, { 0.05, 4 } }, base = "mat1",
               item = { { 0.75, "mat1" }, { 0.25, "refill" } }, always = { "dust" } },      -- 12-17 用户：尘埃每只必掉、不进随机（原 0.6 / 0.2 / 0.2 去掉尘埃按比例放大）
    elite = { count = { { 0.50, 1 }, { 0.35, 2 }, { 0.15, 3 } }, base = "mat2",
              -- 11-30 用户：暗源恢复改回每只必给（pbz_royale.lua ROY.onMobKill），不进随机
              item = { { 0.35, "mat2" }, { 0.20, "accessory" }, { 0.15, "newMed" },
                       { 0.10, "heishi" }, { 0.10, "hupo" }, { 0.10, "flower" } }, always = { "dustElite" } },
    boss = { count = { { 0.40, 3 }, { 0.40, 4 }, { 0.20, 5 } }, base = "mat3",
             item = { { 0.325, "mat3" }, { 0.15, "weapon" }, { 0.15, "shachi" }, { 0.15, "soul" },      -- 12-17 用户：去掉临时天赋，那 0.075 并给材料
                      { 0.075, "heishi" }, { 0.075, "hupo" }, { 0.075, "flower" } }, always = { "dustBoss" } },
}
-- 12-01 一到三档（docs/ROYALE_TIERS.md §3）：材料只给本档（"mat" = 本档材料）；精英 / 宝箱的兵器、饰品、药从本档随机库抽；
-- Boss 只掉自己的兵器（BOSS_DROP，没有就不掉兵器）、不掉铸魂、不随机掉别的兵器——其余（黑石 / 琥珀 / 记忆之花 / 天赋）照旧
K.LOOT_TIER = {
    normal = { count = K.LOOT.normal.count, base = "mat", item = { { 0.75, "mat" }, { 0.25, "refill" } }, always = { "dust" } },
    elite = { count = K.LOOT.elite.count, base = "matE",      -- 12-17：精英 / 宝箱 / Boss 的材料 = 饰品打磨 / 药瓶升级 / 溶剂各 1/3
              item = { { 0.30, "matE" }, { 0.15, "accessory" }, { 0.10, "newMed" }, { 0.10, "weapon" }, { 0.10, "shachi" },
                       { 0.083, "heishi" }, { 0.083, "hupo" }, { 0.084, "flower" } },
              always = { "matAcc", "matMed", "matSol", "dustElite" } },      -- 12-17 用户：精英 / 宝箱必掉饰品打磨 / 药瓶升级 / 溶剂各 1 份，不占随机件数
    boss = { count = K.LOOT.boss.count, base = "matE",
             item = { { 0.325 / 0.55, "matE" }, { 0.075 / 0.55, "heishi" }, { 0.075 / 0.55, "hupo" }, { 0.075 / 0.55, "flower" } },      -- 12-17：去掉临时天赋
             always = { "matAcc", "matMed", "matSol", "dustBoss" } },      -- 12-17 用户：Boss 同精英，三样各 1 份必掉；= K.LOOT.boss 去掉 weapon / shachi / soul（共 0.45），剩下的按比例放大到 1
}
K.FINAL_TIER = { "own", "heishi", "hupo", "flower" }      -- 湮灭 Boss：自己的兵器 + 原来必掉里除兵器 / 铸魂的
K.FINAL_TIER_ALL = { "own", "soul", "heishi", "hupo", "flower" }      -- 12-21 用户：六十六天 / 挑战（三档合用，tr.matsByTier）湮灭 Boss 另外必掉 1 件铸魂材料
K.MID_TIER = { "own" }
-- 12-21 用户"可"：冷荼从 Boss 名单拿掉，它的幽冥鬼药改成固定掉落下每个湮灭 Boss 都掉（和 Boss 自己的东西一样：没有才给，有了换材料）
K.FINAL_OWN_EXTRA = { { kind = "medicine", id = "Medicine_Interrupt", how = "final" } }
K.MID_SOUL_P = 0.20      -- 12-21 用户：六十六天 / 挑战（tr.matsByTier）中途 Boss 20% 掉 1 件铸魂材料（单独掷、不占件数，都有了换材料）
K.FINAL = { "arms", "soul", "heishi", "hupo", "flower" }      -- 湮灭 Boss 必掉，之后再掷一次 boss（随机部分，不再加 K.MID）
K.MID = { "arms" }                                              -- 中途 Boss 必掉（主武器 / 影之武装各半），之后掷 boss
-- 12-03 用户"榕树之心加入 boss 的掉落组，但是要很低的概率"：每只 Boss（四档都算）另外单独掷一次，和别的掉落不抢位置；
-- 中途 Boss 1%、湮灭 Boss 3%。获胜奖励那颗（ROY.WIN_PRIZE）照旧
K.BANYAN, K.BANYAN_P = "I_060002", { mid = 0.01, final = 0.03 }
K.BANYAN_P_CHAL = { mid = 0.10, final = 0.50 }      -- 12-21 用户：挑战模式里中途 Boss 10%、湮灭 Boss 50%（tierRule().chal）
-- 12-21 用户"精英 / 宝箱再加 5% 掉兵刃逆炼符"：同榕树之心，单独掷、不占随机件数；固定 / 全随机、四档都算，Boss 不掉
K.REFORGE, K.REFORGE_P = "Return_Weapon_1", 0.05
-- 12-21 用户"漏了影之消退符，跟兵刃逆炼符一样掉"：另外单独掷一次 5%，和兵刃逆炼符互不影响
K.REFORGE_LIST = { { id = "Return_Weapon_1", name = "兵刃逆炼符" }, { id = "Return_ShaqiWeapon_1", name = "影之消退符" } }
K.ITEM_NAME = {
    Weapon_Material_01 = "铸造金属", Weapon_Material_02 = "抛光铸造金属", Weapon_Material_03 = "无瑕铸造金属",
    Weapon_Material_04 = "双生金属", Weapon_Material_05 = "抛光双生金属", Weapon_Material_06 = "无瑕双生金属",
    Weapon_Material_07 = "长板金属", Weapon_Material_08 = "抛光长板金属", Weapon_Material_09 = "无瑕长板金属",
    Weapon_Material_10 = "溶剂", Weapon_Material_11 = "浓缩溶剂", Weapon_Material_12 = "熔合万物之溶剂",
    Weapon_Material_13 = "异铜锭", Weapon_Material_14 = "天外异铜", Weapon_Material_15 = "万锻天外异铜",
    Weapon_Material_16 = "魔火炭", Weapon_Material_17 = "热魔火炭", Weapon_Material_18 = "极热魔火炭",
    Weapon_Material_19 = "机关齿轮", Weapon_Material_20 = "精密机关齿轮", Weapon_Material_21 = "嬴式机关齿轮",
    Weapon_Material_22 = "古木", Weapon_Material_23 = "天樟古木", Weapon_Material_24 = "禁忌天樟古木",
    Weapon_Material_25 = "招魂香灰", Weapon_Material_26 = "迷幻香灰", Weapon_Material_27 = "供奉圣母的香灰",
    Ac_Material_1 = "污秽残晶", Ac_Material_4 = "提纯靛晶",
    Medi_Material_1 = "学徒药师记忆", Medi_Material_2 = "熟练药师记忆", Medi_Material_3 = "大师药师记忆",
    Item_001 = "黑石", Item_002 = "杀气琥珀", I_060002 = "榕树之心",
    Return_Weapon_1 = "兵刃逆炼符", Return_ShaqiWeapon_1 = "影之消退符",      -- 12-21 用户"补上显示名"：逆炼符 / 铸魂材料以前显示成编号
    TU_01001 = "鸽饲料", TU_02001 = "离别悲歌", TU_1302 = "灭世拳心", TU_03001 = "戍边旗帜", TU_03002 = "戍边诗集", TU_03003 = "金色弹药",
    TU_04001 = "鞋跟加固零件", TU_04003 = "雷霆电核", TU_05003 = "妙手心经", TU_05004 = "烈焰的训练狮头", TU_06001 = "义结金兰之歃血刀", TU_06002 = "老旧的木制梳子",
    TU_06004 = "锋锐乌金", TU_06005 = "强韧弓弦", TU_07001 = "舞者丝带", TU_0701 = "痴者执念", TU_08001 = "朴素的剑穗", TU_08002 = "强化电锯",
    TU_09001 = "铁杀面具", TU_0901 = "复原的宝鼎", TU_10001 = "超合金镰头", TU_10002 = "水行帮规", TU_10003 = "强力水泵", TU_11002 = "青铜精华",
    TU_11003 = "六道门缉拿令", TU_11005 = "工匠的工具组", TU_11006 = "绣花鞋", TU_11007 = "白山派头带", TU_1101 = "蛇的记忆", TU_11011 = "养护机油",
    TU_11012 = "长明灯火", TU_12001 = "合金钢片", TU_12002 = "郎君的玉面", TU_13001 = "忠义英雄像", TU_13005 = "寒冰印", TU_14001 = "梦差的丝线残余",
    TU_15001 = "炎火之握", TU_15002 = "混沌双铁", TU_17001 = "暗魔天堡面具", TU_18001 = "最初的混沌容器", TU_18008 = "破碎龙体", TU_18009 = "男孩全套旧衣物",
    TU_18011 = "圣母头冠", TU_19001 = "洞察之眼", TU_19002 = "组织至高令牌", TU_19003 = "少年回忆", TU_19004 = "苦叶寺经卷", TU_19005 = "紫金之花",
    TU_19006 = "不灭侠胆",
}
local function nm(id)
    local zh = K.ITEM_NAME[id]
    if zh then return o.dispName and o.dispName(zh) or zh end      -- 12-17：英文界面显示英文名
    return (o.itemName and o.itemName("prop", id)) or id
end
local function between(a, b) return a + math.floor(rand() * (b - a + 1)) end
local function cnt(id) if o.count then return o.count(id) end; return nil end
local function pickFrom(list, ok)
    local cand = {}
    for _, id in ipairs(list) do if not ok or ok(id) then cand[#cand + 1] = id end end
    if #cand == 0 then return nil end
    return cand[rand(#cand)]
end
local function prop(id, n)
    if not (o.grant and o.grant("prop", id, n)) then
        out("!! 庞镇生存（掉落）：%s ×%d 加进游戏背包失败", id, n)
        return nil
    end
    return string.format("%s ×%d", nm(id), n)
end
local function talentHave()
    local have = o.talentHave and o.talentHave() or nil      -- 角色身上的天赋（名字 → true）；读不到 nil
    if not have then return nil end
    for _, n in ipairs(K.st.tal or {}) do have[n] = true end
    return have
end
-- 这局拿到的天赋（挂在角色身上的效果）过图 / 读档后没了就重新挂；挂在已有的 5 秒检查（K.begin 同一局）上
function K.talentKeep(why)
    local st = K.st
    if not (K.live and st and #(st.tal or {}) > 0 and o.talentApply) then return 0 end
    local have = o.talentHave and o.talentHave() or nil
    if not have then return 0 end
    local n = 0
    for _, t in ipairs(st.tal) do
        if not have[t] and o.talentApply(t) then n = n + 1 end
    end
    if n > 0 then out("庞镇生存（天赋）：重新挂上这局拿到的 %d 个天赋（%s）", n, tostring(why)) end
    return n
end
function K.talentDrop(why)
    local st = K.st
    if not (st and #(st.tal or {}) > 0 and o.talentRemove) then return 0 end
    for _, t in ipairs(st.tal) do o.talentRemove(t) end
    out("庞镇生存（天赋）：摘掉这局拿到的 %d 个天赋（%s）", #st.tal, tostring(why))
    return #st.tal
end
-- 给一件；返回显示用的文字，给不了 nil
local GIVE = {}
for _, tier in ipairs({ "mat1", "mat2", "mat3" }) do
    GIVE[tier] = function()
        local id = pickFrom(K.MAT[tier])
        local n = K.matQty(id, between(K.MAT_N[tier][1], K.MAT_N[tier][2]))
        if id and tier == "mat1" then n = K.mobQty(id, n) end      -- mat1 只有小怪用（全随机表的 normal）
        return id and prop(id, n) or nil
    end
end
-- 12-01 用户"铃铛里的饰品和药瓶升级也要打开 / 对应材料有掉落么"：生成的 TIER_MATS 只有武器材料，
-- 这里按档补饰品打磨 / 药瓶升级材料（12-17 起只给精英 / 宝箱 / Boss，见 K.matList）。饰品打磨只有两档：入阵者 / 破局者给首次打磨的，逆天者给二次打磨的
K.TIER_EXTRA = {
    [1] = { "Ac_Material_1", "Medi_Material_1" },
    [2] = { "Ac_Material_1", "Medi_Material_2" },      -- 12-01 用户：饰品前两档都给污秽残晶
    [3] = { "Ac_Material_4", "Medi_Material_3" },
}
-- 12-17 六十六天 / 挑战（tr.matsByTier）：三档材料都掉，数量按抽中的那档
-- 12-17 用户"掉落比例 5 3 2，越高越难"：先按权重挑一档（入阵者 5 / 破局者 3 / 逆天者 2），再在那档里均匀抽
K.MAT_TIER_W = { 5, 3, 2 }
function K.pickMatTier(r)
    local sum = 0
    for _, w in ipairs(K.MAT_TIER_W) do sum = sum + w end
    local x, acc = (r or rand()) * sum, 0
    for t, w in ipairs(K.MAT_TIER_W) do
        acc = acc + w
        if x < acc then return t end
    end
    return #K.MAT_TIER_W
end
-- 12-17 用户：固定掉落的材料按来源分开——
--   小怪（"mat"）：只掉武器系 9 种；饰品打磨 / 药瓶升级让出来的两份给溶剂（溶剂 3/11，其余 8 系各 1/11）
--   精英 / 宝箱 / Boss（"matE"）：只掉 饰品打磨 / 药瓶升级 / 溶剂，各 1/3
--   六十六天 / 挑战先按 5:3:2 挑档；数量按那档（K.MAT_N）。全随机掉落不走这里（K.LOOT 的 mat1/2/3）
K.SOLVENT = { "Weapon_Material_10", "Weapon_Material_11", "Weapon_Material_12" }      -- 溶剂 / 浓缩溶剂 / 熔合万物之溶剂
function K.matList(tr, which, t)
    local mats = (type(tr.matsByTier) == "table" and tr.matsByTier[t]) or tr.mats or {}
    local sol, extra = K.SOLVENT[t], K.TIER_EXTRA[t] or {}
    local list = {}
    if which == "elite" then
        for _, id in ipairs(extra) do list[#list + 1] = id end
        if sol then list[#list + 1] = sol end
        return list
    end
    for _, id in ipairs(mats) do
        list[#list + 1] = id
        if id == sol then for _ = 1, #extra do list[#list + 1] = id end end
    end
    return list
end
-- 12-17 用户"判断当前装备的武器 / 影武，掉材料时提升这类的掉率"→"按 60% 做"：
--   小怪掉材料时先掷 K.GEAR_BOOST：中了就在"身上这套用得上的系列"里平均抽（主武器 = 它那种金属 + 溶剂，影武 = 它那一种），
--   没中照常（K.matList）。系列按游戏表 DT_WeaponData / DT_ShaqiWeaponData 的升级用料（12-17 读的）。读不到装备照常
-- 系列号 f：1 铸造金属 / 2 双生金属 / 3 长板金属 / 4 溶剂 / 5 异铜 / 6 魔火炭 / 7 机关齿轮 / 8 古木 / 9 香灰；材料 ID = Weapon_Material_((f-1)*3+档)
K.GEAR_BOOST = 0.6
K.GEAR_SERIES = {
    -- 主武器（都还要溶剂 4）
    tang = 1, luanying = 1, zimingjian = 1, renouqingtongjian = 1, chizhecanjian = 1, slitheringsword = 1, ironblade = 1, cigunhundun = 1, woodenswordhun = 1,
    double = 2, jadedualchakram = 2, baishanshuangjian = 2, tianshashuangyue = 2, fanghuaxieshan = 2, yuublade = 2, snakedual = 2, dualhook = 2,
    long = 3, baiying = 3, zhanmablade = 3, renouyanyuedao = 3, pojun = 3, guitoublade = 3, horizontalblade = 3, jigsaw = 3,
    -- 影武
    huoliuxing = 5, mojian = 5, shachihook = 5, tiegongzhuquantao = 5, thunderspear = 5,
    brutalaxe = 6, nitouche = 6, tigercannon = 6, tanlang = 6, jingua = 6,
    cuixinpipa = 7, zhuobidun = 7, youlongtou = 7, lionhead = 7, xuedizi = 7,
    unnamedbow = 8, duyangong = 8, youlongcha = 8, miaoshoufeidao = 8, huangjinhuochong = 8,
    jiankezhaojiling = 9, caoousixian = 9, kuyesizhuchuan = 9, xukonghuashan = 9,
}
-- 身上这套用得上的系列（按系列号排好、去重）；读不到 / 一件都不认识 = nil
function K.gearSeries(m, s)
    if m == nil and s == nil then
        if not G.loadoutLists then return nil end
        local ok, a, b = pcall(G.loadoutLists)
        if not ok then return nil end
        m, s = a, b
    end
    local set, main, lvOf, mainLv = {}, false, {}, nil
    local function low(f, lv) if lv and (lvOf[f] == nil or lv < lvOf[f]) then lvOf[f] = lv end end
    for li, list in ipairs({ m or {}, s or {} }) do
        for _, id in ipairs(list) do
            local f = K.GEAR_SERIES[string.lower(tostring(id))]
            if f then
                set[f] = true
                -- 12-17：那把武器的当前等级（背包子系统 GetWeaponLevel；读不到 nil = 这一系列照旧 5:3:2）
                local lv
                if G.weaponLevel then
                    local okL, v = pcall(G.weaponLevel, id, li == 1)
                    lv = okL and tonumber(v) or nil
                    if lv and lv <= 0 then lv = nil end
                end
                low(f, lv)
                if f <= 3 then
                    main = true
                    if lv and (mainLv == nil or lv < mainLv) then mainLv = lv end
                end
            end
        end
    end
    if main then set[4] = true; low(4, mainLv) end
    local out = {}
    for f = 1, 9 do if set[f] then out[#out + 1] = f end end
    return #out > 0 and out or nil, lvOf
end
-- 武器从 L 级升到 L+1 级用哪档材料（游戏表：1–9 → 10 用一档，10–19 → 20 用二档，20 起三档）
function K.tierForLevel(lv)
    lv = tonumber(lv)
    if not lv then return nil end
    return lv < 10 and 1 or (lv < 20 and 2 or 3)
end
local function giveMat(which)
    local tr = tierRule()
    if not (tr and type(tr.mats) == "table") then return nil end
    local t = type(tr.matsByTier) == "table" and K.pickMatTier() or tr.n
    local list
    if which == "mob" and rand() < K.GEAR_BOOST then
        local fs, lvOf = K.gearSeries()
        if fs then
            local f = fs[rand(#fs)]
            -- 12-17 用户：六十六天 / 挑战（三档都掉）时，偏向这部分按用这一系列的武器的当前等级给档（两把共用取等级低的）
            if type(tr.matsByTier) == "table" then t = K.tierForLevel(lvOf and lvOf[f]) or t end
            list = { string.format("Weapon_Material_%02d", (f - 1) * 3 + t) }
        end
    end
    local id = pickFrom(list or K.matList(tr, which, t), idOk)
    local nn = K.MAT_N["mat" .. tostring(t)] or { 1, 2 }
    local n = id and K.matQty(id, between(nn[1], nn[2]))
    if id and which == "mob" then n = K.mobQty(id, n) end
    return id and prop(id, n) or nil
end
function GIVE.mat() return giveMat("mob") end
function GIVE.matE() return giveMat("elite") end
-- 12-17 必掉那三份：k = 1 饰品打磨 / 2 药瓶升级 / 3 溶剂；档和数量同 matE（挑战 / 六十六天先按 5:3:2 挑档）
local function giveMatK(k)
    local tr = tierRule()
    if not (tr and type(tr.mats) == "table") then return nil end
    local t = type(tr.matsByTier) == "table" and K.pickMatTier() or tr.n
    local id = k == 3 and K.SOLVENT[t] or (K.TIER_EXTRA[t] or {})[k]
    if not (id and idOk(id)) then return nil end
    local nn = K.MAT_N["mat" .. tostring(t)] or { 1, 2 }
    return prop(id, between(nn[1], nn[2]))
end
function GIVE.matAcc() return giveMatK(1) end
function GIVE.matMed() return giveMatK(2) end
function GIVE.matSol() return giveMatK(3) end
function GIVE.dust(x)
    local n = between(K.DUST[1], K.DUST[2]) * (x or 1)
    if not (o.dust and o.dust(n)) then return nil end
    return string.format(T("意识尘埃 +%d", "DUST +%d"), n)
end
function GIVE.dustElite() return GIVE.dust(K.DUST_X.elite) end
function GIVE.dustBoss() return GIVE.dust(K.DUST_X.boss) end
function GIVE.refill()
    if not K.potion(1, true) then return nil end
    return T("药瓶 +1 次", "POTION +1")
end
function GIVE.spirit()
    local got = o.spirit and o.spirit() or nil
    return got and got > 0 and string.format(T("暗源 +%d", "REMNANT SPARK +%d"), got) or nil
end
function GIVE.newMed()
    if not o.medOwned then return nil end
    local tr = tierRule()
    local list = tr and (tr.pool or {}).med or K.MEDS      -- 一到三档：本档随机库里的药
    local id = pickFrom(list, function(x) return idOk(x) and o.medOwned(x) == false end)
    if not id then return nil end
    if not (o.grant and o.grant("medicine", id, 1)) or o.medOwned(id) == false then
        out("!! 庞镇生存（掉落）：药 %s 加进游戏背包失败", id)
        return nil
    end
    return string.format(T("新药：%s", "NEW POTION: %s"), o.itemName and o.itemName("medicine", id) or id)
end
local function capped(id)
    local c = cnt(id)
    if c == nil then out("庞镇生存（掉落）：%s 数量读不到，这件不给（怕超过 %d 个）", id, K.CAP); return true end
    return c >= K.CAP
end
function GIVE.heishi() return not capped(K.HEISHI) and prop(K.HEISHI, 1) or nil end
function GIVE.hupo() return not capped(K.HUPO) and prop(K.HUPO, 1) or nil end
function GIVE.flower()
    local have, miss = 0, {}
    for _, id in ipairs(K.FLOWER) do
        local c = cnt(id)
        if c == nil then out("庞镇生存（掉落）：大型记忆之花数量读不到，这件不给"); return nil end
        if c > 0 then have = have + 1 else miss[#miss + 1] = id end
    end
    if have >= K.CAP or #miss == 0 then return nil end
    local id = miss[rand(#miss)]
    return prop(id, 1) and string.format(T("大型记忆之花（%d / %d）", "GREAT MEMORY FLOWER (%d / %d)"), have + 1, K.CAP) or nil
end
function GIVE.soul()
    local id = pickFrom(K.SOUL, function(x) local c = cnt(x); return c ~= nil and c <= 0 end)
    return id and prop(id, 1) or nil
end
function GIVE.talent()
    local have = talentHave()
    if not have then out("庞镇生存（天赋）：读不到身上的天赋，这件不给"); return nil end
    local t = pickFrom(K.TALENTS, function(x)
        if have[x] then return false end
        local base = x:match("^(.+)_2$")
        return base == nil or have[base] == true
    end)
    if not t or not (o.talentApply and o.talentApply(t)) then return nil end
    K.st.tal = K.st.tal or {}
    K.st.tal[#K.st.tal + 1] = t
    out("庞镇生存（天赋）：激活 %s（这局生效）", t)
    local name = TALENT_NAMES[t]
    if not name then return T("获得临时天赋", "TEMPORARY TALENT ACQUIRED") end
    return string.format(T("天赋：%s", "TALENT: %s"), T(name[1], name[2]))
end
local function giveArms(kind)
    local id = K.pick(kind)
    if not id then return nil end
    if not K.add(kind, id, true) then return nil end
    return string.format(T("%s：%s", "%s: %s"), T(K.NAME[kind][1], K.NAME[kind][2]), o.itemName and o.itemName(kind, id) or id)
end
function GIVE.weapon() return giveArms("weapon") or giveArms("shachi") end
function GIVE.shachi() return giveArms("shachi") or giveArms("weapon") end
function GIVE.accessory() return giveArms("accessory") end
function GIVE.arms() if rand() < 0.5 then return GIVE.weapon() end; return GIVE.shachi() end
-- 一到三档 Boss：自己的兵器（K.ownDrop 在 bossDrop 里按这只 Boss 设好）；已经有了 / 给不了 → 换本档材料（不白掉）
function GIVE.own()
    local d = (K.ownQueue and table.remove(K.ownQueue, 1)) or K.ownDrop      -- 双 Boss：主 Boss + 同伴各一件，按顺序
    if not d then return nil end
    if d.kind == "prop" then return prop(d.id, d.n or 1) end
    if d.kind == "medicine" then
        if o.medOwned and o.medOwned(d.id) == true then out("庞镇生存（掉落）：药 %s 已经有了", d.id); return nil end
        if not (o.grant and o.grant("medicine", d.id, 1)) then return nil end
        return string.format(T("新药：%s", "NEW POTION: %s"), o.itemName and o.itemName("medicine", d.id) or d.id)
    end
    if o.owned and o.owned(d.kind, d.id) == true then
        out("庞镇生存（掉落）：Boss 兵器 %s 已经有了", d.id)
        return nil
    end
    if not K.add(d.kind, d.id, true) then return nil end
    return string.format(T("%s：%s", "%s: %s"), T(K.NAME[d.kind][1], K.NAME[d.kind][2]), o.itemName and o.itemName(d.kind, d.id) or d.id)
end
-- 一件：给不了就换成这一档的材料
function K.giveNative(what, base)
    local f = GIVE[what]
    local ok, txt = pcall(function() return f and f() or nil end)
    if not ok then out("!! 庞镇生存（掉落）：%s 出错 %s", tostring(what), tostring(txt)); txt = nil end
    if txt then return txt, what end
    if base and what ~= base then
        out("庞镇生存（掉落）：%s 给不了（满了 / 没有新的 / 读不到），换成 %s", tostring(what), base)
        local ok2, t2 = pcall(GIVE[base])
        return ok2 and t2 or nil, base
    end
    return nil, what
end
local function dropNative(tier, title, must, stage)
    local L = (tierRule() and K.LOOT_TIER or K.LOOT)[tier]
    local got = {}
    for _, what in ipairs(must or {}) do
        local txt = K.giveNative(what, L.base)
        if txt then got[#got + 1] = txt end
    end
    local n = roll(L.count)
    for _ = 1, n do
        local txt = K.giveNative(roll(L.item), L.base)
        if txt then got[#got + 1] = txt end
    end
    for _, what in ipairs(L.always or {}) do      -- 12-17：必掉、不占随机件数、给不了也不换材料
        local txt = K.giveNative(what)
        if txt then got[#got + 1] = txt end
    end
    if tier == "elite" and K.REFORGE_P > 0 then      -- 精英 / 宝箱：两种逆炼符各自单独掷（取顶端那一截）
        for _, rf in ipairs(K.REFORGE_LIST) do
            if rand() > 1 - K.REFORGE_P then
                local txt = prop(rf.id, 1)
                out("庞镇生存（掉落）：%s 掉了%s（概率 %.0f%%）%s", title, rf.name, K.REFORGE_P * 100, txt and "" or "，!! 没加上")
                if txt then got[#got + 1] = txt end
            end
        end
    end
    if stage then      -- Boss：榕树之心单独掷（取随机数顶端那一截，rand() 偏小的测试不受影响）
        local tr = tierRule()
        local P = (tr and tr.chal) and K.BANYAN_P_CHAL or K.BANYAN_P
        local p = P[stage == "final" and "final" or "mid"] or 0
        local r = rand()
        if p > 0 and r > 1 - p then
            local txt = prop(K.BANYAN, 1)
            out("庞镇生存（掉落）：Boss 掉了榕树之心（概率 %.0f%%）%s", p * 100, txt and "" or "，!! 没加上")
            if txt then table.insert(got, 1, txt) end
        end
    end
    out("庞镇生存（掉落）：%s 掉 %d 件：%s", title, #got, #got > 0 and table.concat(got, "、") or "-")
    local summary
    if #got > 0 then
        local head = {}
        for i = 1, math.min(3, #got) do head[i] = got[i] end
        summary = table.concat(head, " · ") .. (#got > 3 and string.format(T(" 等 %d 件", " (%d ITEMS)"), #got) or "")
        if o.notice and not stage then o.notice(title, summary, 2.5) end
    end
    K.save()
    return #got, got, summary
end
-- 小怪死了；extra = 额外多给几件（旧的自己刷的精英 1）；how = "normal" / "elite"（共享怪，见 MOB_ITEM_SHARED / ELITE_*），nil = 旧规则；
-- rec = 怪的记录（12-01 一到三档：精英按 rec.id 查 ELITE_DROP，先给那一件再照常抽）
function K.mobDrop(extra, how, rec)
    if not (K.live and K.st) then return nil end
    K.st.kills = K.st.kills + 1
    local tr = tierRule()
    if tr and how == "elite" and tr.eliteDrop and type(rec) == "table" then
        local d = tr.eliteDrop(rec.id)
        if d then
            out("庞镇生存（掉落）：难度 %s，精英 %s 必掉 %s %s", tostring(tr.n), tostring(rec.id), d.kind, d.id)
            K.ownDrop = d
            local n, got, sum = dropNative("elite", T("精英掉落", "ELITE LOOT"), { "own" })
            K.ownDrop = nil
            return n, got, sum
        end
    end
    if K.NATIVE then
        local elite = how == "elite" or (how == nil and (tonumber(extra) or 0) > 0)      -- 自己刷的精英走旧接口 extra = 1
        return dropNative(elite and "elite" or "normal", elite and T("精英掉落", "ELITE LOOT") or T("掉落", "LOOT"))
    end
    local countT, itemT = K.MOB_COUNT, K.MOB_ITEM
    if how == "elite" then countT, itemT = K.ELITE_COUNT, K.ELITE_ITEM
    elseif how == "normal" then itemT = K.MOB_ITEM_SHARED end
    local n = roll(countT) + math.max(0, math.floor(tonumber(extra) or 0))
    local got = {}
    if n == 0 then
        K.addStone(K.MOB_STONE)
        got[1] = "强化石×" .. K.MOB_STONE
        if o.notice then o.notice(T("强化石", "UPGRADE STONE"), string.format("+%d", K.MOB_STONE), 1.2) end
    else
        for _ = 1, n do
            local kind = roll(itemT)
            giveOne(kind, how == "normal")
            got[#got + 1] = kind
        end
    end
    levelUp()
    K.save()
    return n, got
end
-- Boss 死了（我是最后一击）；rec = Boss 记录（一到三档按 rec.id 查自己的兵器）
-- 12-22 隐藏 Boss（结局左殇二阶段）打死：100 万意识尘埃 + 10 把武器 + 10 把影武 + 10 个铸魂材料 + 10 件饰品 + 10 种药（用户后加饰品 / 药）。
-- 都只给还没有的；从全部的武器 / 影武 / 饰品 / 药里挑（不是本档的随机库——04:00 实测本档库里的已经全有了，给了 0 把）；
-- 只从各自 Boss 掉的兵器（紫冥剑 / 别离残钩，TIER.POOL_REMOVE）不给。某一类给光了，剩下的换成精英档材料（不白掉）
K.HIDDEN_DUST, K.HIDDEN_N = 1000000, 10
local function hiddenPick(kind)
    local rm = (o.tierRemove and o.tierRemove()) or {}
    local cand = {}
    if kind == "medicine" then
        for _, id in ipairs(K.MEDS or {}) do
            if idOk(id) and o.medOwned and o.medOwned(id) == false then cand[#cand + 1] = id end
        end
    else
        for _, id in ipairs((o.pools or {})[kind] or {}) do
            if idOk(id) and not rm[id] and o.owned and o.owned(kind, id) ~= true then cand[#cand + 1] = id end
        end
    end
    if #cand == 0 then return nil, 0 end
    return cand[rand(#cand)], #cand
end
local function hiddenGive(kind)
    if kind == "soul" then return GIVE.soul() end
    local id, n = hiddenPick(kind)
    if not id then return nil end
    if kind == "medicine" then
        if not (o.grant and o.grant("medicine", id, 1)) or (o.medOwned and o.medOwned(id) == false) then
            out("!! 庞镇生存（隐藏 Boss 掉落）：药 %s 加进游戏背包失败", id); return nil
        end
        return string.format(T("新药：%s", "NEW POTION: %s"), o.itemName and o.itemName("medicine", id) or id)
    end
    if not K.add(kind, id, true) then out("!! 庞镇生存（隐藏 Boss 掉落）：%s %s 没加上（候选 %d 个）", kind, id, n); return nil end
    return string.format(T("%s：%s", "%s: %s"), T(K.NAME[kind][1], K.NAME[kind][2]), o.itemName and o.itemName(kind, id) or id)
end
function K.hiddenDrop()
    if not (K.live and K.st) then return nil end
    local got = {}
    if o.dust and o.dust(K.HIDDEN_DUST) then got[#got + 1] = string.format(T("意识尘埃 +%d", "DUST +%d"), K.HIDDEN_DUST)
    else out("!! 庞镇生存（隐藏 Boss 掉落）：意识尘埃 %d 没加上", K.HIDDEN_DUST) end
    local KINDS = { "weapon", "shachi", "soul", "accessory", "medicine" }
    local cnt = { mat = 0 }
    for _, kind in ipairs(KINDS) do
        cnt[kind] = 0
        local left
        if kind ~= "soul" then left = select(2, hiddenPick(kind)) end
        for _ = 1, K.HIDDEN_N do
            local txt = hiddenGive(kind)
            if txt then cnt[kind] = cnt[kind] + 1; got[#got + 1] = txt
            else
                local m = GIVE.matE()
                if m then cnt.mat = cnt.mat + 1; got[#got + 1] = m end
            end
        end
        if left then out("庞镇生存（隐藏 Boss 掉落）：%s 还没有的 %d 种，给了 %d", kind, left, cnt[kind]) end
    end
    out("庞镇生存（隐藏 Boss 掉落）：意识尘埃 %d、武器 %d、影武 %d、铸魂材料 %d、饰品 %d、药 %d（没有新的换成材料 %d 份），共 %d 件：%s",
        K.HIDDEN_DUST, cnt.weapon, cnt.shachi, cnt.soul, cnt.accessory, cnt.medicine, cnt.mat, #got, table.concat(got, "、"))
    local summary = string.format(T("意识尘埃 +%d · 武器 %d · 影武 %d · 铸魂 %d · 饰品 %d · 药 %d", "DUST +%d · WEAPONS %d · EDGES %d · SOUL %d · ACC %d · POTIONS %d"),
        K.HIDDEN_DUST, cnt.weapon, cnt.shachi, cnt.soul, cnt.accessory, cnt.medicine) .. (cnt.mat > 0 and string.format(T(" · 材料 %d", " · MATS %d"), cnt.mat) or "")
    return #got, got, summary
end
function K.bossDrop(stage, rec)
    if not (K.live and K.st) then return nil end
    local tr = tierRule()
    if tr then
        -- 12-01 双 Boss：主 Boss 的兵器 + 每个同伴自己的（rec.companions，有就给），一次结算
        local drops = {}
        local who = { type(rec) == "table" and rec or nil }
        for _, c in ipairs(type(rec) == "table" and rec.companions or {}) do who[#who + 1] = c end
        for _, r in ipairs(who) do
            local d = tr.bossDrop and r.id and tr.bossDrop(r.id) or nil
            out("庞镇生存（掉落）：难度 %s，Boss %s 的兵器：%s", tostring(tr.n), tostring(r.id or "?"), d and (d.kind .. " " .. d.id) or "没有（不掉兵器）")
            if d then drops[#drops + 1] = d end
        end
        if stage == "final" then
            for _, d in ipairs(K.FINAL_OWN_EXTRA) do
                drops[#drops + 1] = { kind = d.kind, id = d.id, how = d.how }
                out("庞镇生存（掉落）：湮灭 Boss 另外掉 %s %s", d.kind, d.id)
            end
        end
        K.ownQueue = drops
        local must = {}
        local finalSet = tr.matsByTier and K.FINAL_TIER_ALL or K.FINAL_TIER
        for _, w in ipairs(stage == "final" and finalSet or K.MID_TIER) do
            if w == "own" then for _ = 1, #drops do must[#must + 1] = "own" end else must[#must + 1] = w end
        end
        if stage ~= "final" and tr.matsByTier and K.MID_SOUL_P > 0 and rand() > 1 - K.MID_SOUL_P then      -- 取顶端那一截
            must[#must + 1] = "soul"
            out("庞镇生存（掉落）：中途 Boss 掉铸魂材料（概率 %.0f%%）", K.MID_SOUL_P * 100)
        end
        local n, got, summary = dropNative("boss", stage == "final" and T("湮灭 Boss 掉落", "FINAL BOSS LOOT") or T("Boss 掉落", "BOSS LOOT"), must, stage)
        K.ownQueue = nil
        return n, got, summary
    end
    if K.NATIVE then      -- 湮灭 Boss：必掉一套 + 再掷一次中途 Boss 掉落
        if stage == "final" then return dropNative("boss", T("湮灭 Boss 掉落", "FINAL BOSS LOOT"), K.FINAL, stage) end
        return dropNative("boss", T("Boss 掉落", "BOSS LOOT"), K.MID, stage)
    end
    local stone = K.BOSS_STONE[1] + math.floor(rand() * (K.BOSS_STONE[2] - K.BOSS_STONE[1] + 1))
    K.addStone(stone)
    giveOne("arms")
    giveOne("accessory")
    out("庞镇生存（掉落）：Boss（%s）强化石 +%d", tostring(stage), stone)
    levelUp()
    K.save()
    return stone
end

-- 宝箱（pbz_royale_chest.lua：对局里临时变回没开的宝箱被打开）
-- 新号模式（11-30 用户"开宝箱的奖励改成和杀死一只精英怪相同"）：精英那套掉落（K.LOOT.elite）+ 精英那份暗源（o.eliteSpirit）；
-- 不算击杀数。旧模式：一件兵器（主武器 / 影之武装各半），只给存档里有、局内还没有的；都没有就换成 1 块强化石
function K.chestDrop(what)
    if not (K.live and K.st) then return nil end
    if K.NATIVE then
        local n, _, sum = dropNative("elite", T("宝箱", "CHEST"))
        out("庞镇生存（宝箱）：%s 开出精英掉落 %d 件", tostring(what or "?"), n or 0)
        -- 12-17：回暗源的提示会盖掉刚弹的掉落提示 → 暗源和掉落写在同一条里
        if o.eliteSpirit then pcall(o.eliteSpirit, "开宝箱 " .. tostring(what or "?"), T("宝箱", "CHEST"), sum and (" · " .. sum) or nil, sum and 2.5 or nil) end
        return (n or 0) > 0
    end
    local got = giveOne("arms")
    out("庞镇生存（宝箱）：%s 开出 %s", tostring(what or "?"), got and "一件兵器" or "强化石 ×1（没有新兵器）")
    if not got and o.notice then
        o.notice(T("宝箱", "CHEST"), T("没有新兵器，换成强化石 +1", "NO NEW ARMS · STONE +1"), 2.0)
    end
    levelUp()
    K.save()
    return got
end

-- ---------------------------------------------------------------- PvP
-- 我被击败：局内背包清单（w:Id,s:Id,a:Id）和强化石
function K.wire()
    local st = K.st
    if not st then return nil end
    local t = {}
    for kind, key in pairs(BAG_LIST) do
        for _, id in ipairs(st[key]) do
            if #t < K.PVP_MAX_ITEMS and not (kind == "weapon" and id == K.START_WEAPON) then t[#t + 1] = kind:sub(1, 1) .. ":" .. id end
        end
    end
    table.sort(t)
    return table.concat(t, ","), st.stone
end
-- 我击败了别人：拿我存档里有、局内还没有的
function K.receive(from, items, stone)
    if not (K.live and K.st) then return 0 end
    local map, n = { w = "weapon", s = "shachi", a = "accessory" }, 0
    for k, id in tostring(items or ""):gmatch("([wsa]):([%w_]+)") do
        if K.add(map[k], id, true) then n = n + 1 end
    end
    stone = math.max(0, math.min(999, math.floor(tonumber(stone) or 0)))
    if K.NATIVE then stone = 0 end      -- 新号模式没有强化石
    K.addStone(stone)
    out("庞镇生存（PvP）：从 %s 号身上拿到 %d 件、强化石 %d", tostring(from), n, stone)
    if o.notice then
        o.notice(string.format(T("缴获 %s 号", "LOOTED #%s"), tostring(from)),
            (stone > 0 and string.format(T("%d 件装备 · 强化石 %d", "%d ITEMS · %d STONES"), n, stone))
            or (n > 0 and string.format(T("%d 件装备", "%d ITEMS"), n)) or T("没有你没有的东西", "NOTHING NEW"), 3.0)
    end
    levelUp()
    K.save()
    return n
end

-- 11-30 用户：击败玩家拿对方身上装着的两把主武器 / 两把影武（不一定是本局拿到的），只给自己没有的；对方不扣
-- items = "w:Id,s:Id"；返回 拿到几件, 名字表
function K.lootGear(items)
    local map, n, names = { w = "weapon", s = "shachi" }, 0, {}
    for k, id in tostring(items or ""):gmatch("([ws]):([%w_]+)") do
        local kind = map[k]
        local own = o.owned and o.owned(kind, id)
        if own == true then
            out("庞镇生存（PvP）：%s %s 我已经有了，不给", K.NAME[kind][1], id)
        elseif K.add(kind, id, true) then
            n = n + 1
            names[#names + 1] = o.itemName and o.itemName(kind, id) or id
        end
    end
    if n > 0 then K.save() end
    return n, names
end
-- 11-30：击败玩家药回满（两格都满）；返回有没有改动
function K.potionFull()
    local pot = K.potions()
    if not pot then return false end
    local changed = false
    for _, slot in ipairs({ "top", "bot" }) do
        local p = pot[slot]
        if p and p.cur < p.max then
            setPotion(p, p.max)
            out("庞镇生存（PvP）：药 %s %d → %d", p.id, p.cur, p.max)
            changed = true
        end
    end
    return changed
end

-- 防绕过（11-24 用户：游戏背包里还是全部武器，在那里直接换装会绕过木剑开局）：
-- 身上的主武器 / 影之武装 / 饰品只要有不在局内配装里的，就换回局内那套并提示。挂在已有的 5 秒检查上，不另开定时。
function K.guard(why)
    if not (K.live and K.st) or K.NATIVE then return false end
    local st, fixed = K.st, {}
    if G.loadoutLists then
        local m, s = G.loadoutLists()
        if m and s and not (sameSet(m, st.eqW) and sameSet(s, st.eqS)) then
            fixed[#fixed + 1] = string.format("兵器 主 %s / 影 %s", join(m), #s > 0 and join(s) or "-")
            pushKit("身上的兵器不是局内配装（" .. tostring(why) .. "）")
        end
    end
    local acc = accNow()
    if acc and not sameSet(acc, st.eqA) then
        fixed[#fixed + 1] = "饰品 " .. (#acc > 0 and join(acc) or "无")
        for i = #acc, 1, -1 do takeOffAcc(i - 1) end
        for i, id in ipairs(st.eqA) do equipAcc(id, i - 1) end
    end
    if #fixed == 0 then return false end
    out("庞镇生存（局内背包）：身上装着局内背包以外的东西，换回局内配装（%s）：%s", tostring(why), table.concat(fixed, "；"))
    if o.notice then o.notice(T("只能用局内装备", "RUN GEAR ONLY"), T("已换回局内配装", "Switched back to the run gear"), 2.5) end
    return true
end

-- ---------------------------------------------------------------- 面板 / HUD
-- 11-30 用户："现在使用游戏内的真实 UI 来更换武器了，mod 里的这个功能去掉"：面板里的局内背包换装行（K.panel / K.cycle）删了
function K.hudRows(T_)
    T_ = T_ or T
    local st = K.st
    if not (K.live and st) then return {} end
    if K.NATIVE then      -- 11-30：没有模组强化了，只留击杀 / 这局拿到的东西
        -- 12-01 用户："只保留击杀"
        return { string.format(T_("击杀 %d", "KILLS %d"), st.kills) }
    end
    local nextCost = st.lv < K.MAX_LV and K.cost(st.lv) or nil
    return {
        string.format(T_("强化 +%d（×%.1f）· 强化石 %d%s", "UPGRADE +%d (×%.1f) · STONES %d%s"), st.lv - 1, K.mult(st.lv), st.stone,
            nextCost and string.format(T_(" / 下一级 %d", " / NEXT %d"), nextCost) or T_(" · 满级", " · MAX")),
        string.format(T_("兵器 %d · 饰品 %d · 击杀 %d", "ARMS %d · ACCESSORIES %d · KILLS %d"), #st.w + #st.s, #st.a, st.kills),
    }
end
K._test = { fresh = fresh, load = load, roll = roll }
return K
end
