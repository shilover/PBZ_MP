-- pbz_royale_story.lua —— 庞镇存档的剧情状态 = 已完成（11-30）
--
-- 用户 11-30："对比现在的存档和庞镇新建的存档，把剧情相关数据点找出来，在新建存档的时候直接设置成已完成"。
-- 空白新号的任务 / 流程进度是全新的，庞镇一带"第一次到这里"的剧情（鬼差台词、幻鬼酒馆、火流星出场……）都会触发。
-- 做法：把真实进度里的剧情状态拷进庞镇存档（资源 / 背包 / 宝箱 / 记忆之花 / 铃铛 / 天赋都不拷）。
--
-- 剧情状态在存档 JSON 的这些地方（11-30 对比 PBZMP_Real 和 PBZMP_Royale 查出来的）：
--   EventPipeline.GlobalTags          全局剧情标签（pz.幻鬼.第一次对话之后、pz.火流星.出场、quest.*、lz.龙柱.*…）→ 并集
--   EventPipeline.FlowTags            流程标签 → 并集
--   EventPipeline.ExecuteNodeGuid     执行过的流程节点（关卡前缀 + 纯 GUID 两种）→ 并集
--   EventPipeline.ComponentInfoJson / ComponentsOwnerActorInfo
--                                     每个剧情物件的流程标签 / 剧情 NPC 站位 → 庞镇 / 后街两张图的条目用真实进度的
--   EventPipeline.LoadedDataLayer / UnLoadedDataLayer
--                                     按剧情加载 / 卸载的关卡数据层（如庞镇 HuoDao_Explode）→ 两张图用真实进度的
--   LevelActorManager                 关卡物件状态：过场播过 LevelSequenceHasPlay、触发过 Trigger / HasTriggered、
--                                     门 DoorOpen、雾门 Open、机关 / 电梯 / 障碍… → 两张图的拷过来；
--                                     宝箱、杂物堆、记忆之花、炸药桶、飞鸟、挂着的礼包、铃铛不拷（是资源 / 传送进度）
--   MapSubsystem                      地图上的锁（EndedLockObjGuids、PangZhen / HouJie / MeiGuHu 的锁组）→ 拷过来
--   Narrative                         任务进度 → 整段用真实进度的（11-30 对比两份本来就一样）
--   None.CompleteTutorialTags         教程完成 → 并集，已完成的从待弹教程里拿掉
--   UIVisibilityManager.ActivateTags  菜单解锁标签 → 只补 UI.VisibilityTag.WeaponUpgrade（铃铛菜单的强化武器）
-- 不拷：Inventory / Player / BellManager（只并激活过的钟，见 M.merge）/ AbilityNode_* / AISystem / BossRecord / ShopSystem / UIVisibilityManager 的其余标签 /
--      PBZGameSystem（游戏时长、位置都是庞镇号自己的；游戏时长不动，模组的"存档被改动过"核对照常）
--
-- JSON 读写是无损的：键顺序保留、数字原样（字符串存着），空对象 / 空数组分得清。
local J = {}

local OBJ, ARR = {}, {}       -- 类型标记（元表）
J.null = setmetatable({}, { __tostring = function() return "null" end })
function J.obj() return setmetatable({ _k = {}, _v = {} }, OBJ) end
function J.arr() return setmetatable({ n = 0 }, ARR) end
function J.isObj(x) return getmetatable(x) == OBJ end
function J.isArr(x) return getmetatable(x) == ARR end
local NUM = {}
local function num(raw) return setmetatable({ raw = raw }, NUM) end
function J.isNum(x) return getmetatable(x) == NUM end

function J.get(o, k) return o._v[k] end
function J.set(o, k, v)
    if o._v[k] == nil then o._k[#o._k + 1] = k end
    o._v[k] = v
end
function J.del(o, k)
    if o._v[k] == nil then return end
    o._v[k] = nil
    for i, x in ipairs(o._k) do if x == k then table.remove(o._k, i); break end end
end
function J.keys(o) return o._k end
function J.push(a, v) a.n = a.n + 1; a[a.n] = v end

-- ---------- 解析 ----------
local find, sub, byte, char = string.find, string.sub, string.byte, string.char
local function utf8c(cp)
    if cp < 0x80 then return char(cp) end
    if cp < 0x800 then return char(0xC0 | (cp >> 6), 0x80 | (cp & 0x3F)) end
    if cp < 0x10000 then return char(0xE0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F)) end
    return char(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3F), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F))
end
local ESC = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

function J.decode(s)
    local i = 1
    local function ws() local _, e = find(s, "^[ \t\r\n]*", i); i = e + 1 end
    local function err(msg) error(string.format("JSON 第 %d 字节：%s", i, msg), 0) end
    local value
    local function str()
        i = i + 1        -- 跳过 "
        local parts, n = nil, 0
        while true do
            local a = find(s, '["\\]', i)
            if not a then err("字符串没收尾") end
            if byte(s, a) == 34 then
                local piece = sub(s, i, a - 1)
                i = a + 1
                if not parts then return piece end
                n = n + 1; parts[n] = piece
                return table.concat(parts)
            end
            parts = parts or {}
            n = n + 1; parts[n] = sub(s, i, a - 1)
            local c = sub(s, a + 1, a + 1)
            if c == "u" then
                local cp = tonumber(sub(s, a + 2, a + 5), 16) or err("\\u 不对")
                local nx = a + 6
                if cp >= 0xD800 and cp <= 0xDBFF and sub(s, nx, nx + 1) == "\\u" then
                    local lo = tonumber(sub(s, nx + 2, nx + 5), 16)
                    if lo and lo >= 0xDC00 and lo <= 0xDFFF then cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00); nx = nx + 6 end
                end
                n = n + 1; parts[n] = utf8c(cp)
                i = nx
            else
                n = n + 1; parts[n] = ESC[c] or err("转义不对 \\" .. c)
                i = a + 2
            end
        end
    end
    value = function()
        ws()
        local c = byte(s, i)
        if c == 123 then        -- {
            local o = J.obj()
            i = i + 1; ws()
            if byte(s, i) == 125 then i = i + 1; return o end
            while true do
                ws()
                if byte(s, i) ~= 34 then err("要键名") end
                local k = str()
                ws()
                if byte(s, i) ~= 58 then err("要 :") end
                i = i + 1
                J.set(o, k, value())
                ws()
                local d = byte(s, i)
                i = i + 1
                if d == 125 then return o end
                if d ~= 44 then err("要 , 或 }") end
            end
        elseif c == 91 then     -- [
            local a = J.arr()
            i = i + 1; ws()
            if byte(s, i) == 93 then i = i + 1; return a end
            while true do
                J.push(a, value())
                ws()
                local d = byte(s, i)
                i = i + 1
                if d == 93 then return a end
                if d ~= 44 then err("要 , 或 ]") end
            end
        elseif c == 34 then return str()
        elseif sub(s, i, i + 3) == "true" then i = i + 4; return true
        elseif sub(s, i, i + 4) == "false" then i = i + 5; return false
        elseif sub(s, i, i + 3) == "null" then i = i + 4; return J.null
        else
            local a, e = find(s, "^-?[%d%.eE+%-]+", i)
            if not a then err("认不出的值") end
            i = e + 1
            return num(sub(s, a, e))
        end
    end
    local v = value()
    ws()
    if i <= #s then err("后面还有东西") end
    return v
end

-- ---------- 输出（紧凑） ----------
local function qstr(x)
    return '"' .. x:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == "\\" then return "\\\\"
        elseif c == "\n" then return "\\n" elseif c == "\r" then return "\\r" elseif c == "\t" then return "\\t" end
        return string.format("\\u%04x", byte(c))
    end) .. '"'
end
function J.encode(v)
    local buf, n = {}, 0
    local function w(x) n = n + 1; buf[n] = x end
    local function enc(x)
        local t = type(x)
        if t == "string" then w(qstr(x))
        elseif t == "boolean" then w(x and "true" or "false")
        elseif t == "number" then w(math.type(x) == "integer" and tostring(x) or string.format("%.17g", x))
        elseif x == J.null then w("null")
        elseif J.isNum(x) then w(x.raw)
        elseif J.isObj(x) then
            w("{")
            for idx, k in ipairs(x._k) do
                if idx > 1 then w(",") end
                w(qstr(k)); w(":"); enc(x._v[k])
            end
            w("}")
        elseif J.isArr(x) then
            w("[")
            for idx = 1, x.n do
                if idx > 1 then w(",") end
                enc(x[idx])
            end
            w("]")
        else error("不能输出的值 " .. tostring(x), 0) end
    end
    enc(v)
    return table.concat(buf)
end

-- ---------- 合并规则 ----------
local M = { J = J }
M.LEVELS = { "PBZ_Pangzhen_WP", "PBZ_Houjie_WP" }               -- 庞镇主图（含梅谷湖）+ 后街
M.MAPS = { "PangZhen", "HouJie", "MeiGuHu" }                   -- MapSubsystem 里按地图 ID 存的锁组
-- 关卡物件里是资源 / 传送进度的，不拷（宝箱开没开、杂物堆碎没碎、记忆之花摘没摘、铃铛敲没敲……）
M.SKIP_CLASS = { "BP_Chest", "BP_Rubbish", "BP_FlowInteract_MemoryFlower", "BP_BoomBarrel", "BP_SkyBird",
    "BP_HangingGift", "BP_MelodiousBell", "BP_BrokenBell", "MelodiousBell_UAID" }

local function levelOf(key)
    for _, lv in ipairs(M.LEVELS) do
        if sub(key, 1, #lv) == lv then return lv end
    end
    return nil
end
M.levelOf = levelOf
function M.skipped(key)
    local rest = key
    local lv = levelOf(key)
    if lv then rest = sub(key, #lv + 1):gsub("^%-", "") end
    for _, c in ipairs(M.SKIP_CLASS) do
        if sub(rest, 1, #c) == c then return true end
    end
    return false
end

local function child(o, k, mk)
    if not J.isObj(o) then return nil end
    local v = J.get(o, k)
    if v == nil and mk then v = mk(); J.set(o, k, v) end
    return v
end
-- 字符串数组并集（保留 dst 原顺序，src 里多的接在后面）；返回加了几个
local function unionArr(dst, src, filter)
    if not (J.isArr(dst) and J.isArr(src)) then return 0 end
    local have, added = {}, 0
    for i = 1, dst.n do if type(dst[i]) == "string" then have[dst[i]] = true end end
    for i = 1, src.n do
        local v = src[i]
        if type(v) == "string" and not have[v] and (not filter or filter(v)) then
            J.push(dst, v); have[v] = true; added = added + 1
        end
    end
    return added
end
-- 对象里 key 满足 pick 的条目用 src 的（覆盖 / 新加）；返回改了几条
local function takeKeys(dst, src, pick)
    if not (J.isObj(dst) and J.isObj(src)) then return 0 end
    local n = 0
    for _, k in ipairs(J.keys(src)) do
        if pick(k) then J.set(dst, k, J.get(src, k)); n = n + 1 end
    end
    return n
end

-- 庞镇 / 后街两张图里全部的宝箱（11-30 从游戏资源的世界分区格子导出表里扫出来：庞镇 22、后街 17；和真实进度里开过的逐个对得上）
M.CHESTS = {
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_60CF848099090DDF02_1921104294", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_60CF8480990942E702_1117798106",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_60CF8480990943FD02_1655486675", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_60CF84809909AA0C03_1681511451",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C70B0C03_1314798561", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C712E002_2038969365",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C753D602_2127498594", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C75CE602_1277570673",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C75CE602_1314928674", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C789EE02_1143475979",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C793DC02_1913747067", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C797DC02_1847364843",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C79BD602_1460874026", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7A60203_1695562382",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7A6D602_1819463728", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7AFE502_1373329154",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7CADE02_1929992580", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7D4D802_1550696423",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7D6E702_1758800190", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7E1D802_1661223992",
    "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A750C7E6FD02_2066069238", "PBZ_Pangzhen_WP-BP_Chest_C_UAID_E89C25A75120ABF102_1920296202",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF8480990904D602_1147173263", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF8480990904D602_2027519269",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF8480990940E802_1488620898", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF848099094FD602_1131583425",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF848099094FD602_1344999427", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF848099094FD602_1414885428",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF8480990991FD02_1094215260", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF8480990999F702_1669803281",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF84809909A60203_1640037214", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF84809909B0F002_1550604998",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF84809909B10603_1251814544", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF84809909C2D402_1558658538",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF84809909F2D502_1968722031", "PBZ_Houjie_WP-BP_Chest_C_UAID_60CF84809909F7FB02_2043476051",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_E89C25A7512647AF02_1737574878", "PBZ_Houjie_WP-BP_Chest_C_UAID_E89C25A7512647AF02_1737578879",
    "PBZ_Houjie_WP-BP_Chest_C_UAID_E89C25A7512647AF02_1750186766",
}
-- 11-30 用户："新建的账号所有的宝箱设为已开启状态，只通过模组的机制获取开箱奖励"。
-- 存档里开过 = LevelActorManager[关卡-宝箱名] = {"SwitchState": true}（没开过的新号里没有这一条）。
-- 庞镇存档里这些一律写成开过（不看真实进度开没开）：原版开箱奖励就拿不到；对局里 pbz_royale_chest.lua 把附近"开过"的
-- 临时变回没开、清空原版掉落，打开给局内奖励（KIT.chestDrop），结束关回开过。关掉：M.CHESTS_OPEN = false
M.CHESTS_OPEN = true

M.WEAPON_UPGRADE_TAG = "UI.VisibilityTag.WeaponUpgrade"
M.UI_TAGS = { M.WEAPON_UPGRADE_TAG, "UI.VisibilityTag.Accessory", "UI.VisibilityTag.MedicineUpgrade", "UI.VisibilityTag.Shop" }      -- 12-21 用户"铃铛里的商店也默认打开"：加 Shop
-- roy、real 是 J.decode 出来的整份存档；把 real 的剧情状态拷进 roy（就地改），返回统计
-- 生成自 DT_ShopTable（BuyShop.XiaoZhang / BuyShop.XiGu 全部区域的货）
M.SHOP_UNLOCK = { "fjzl.藏身处小张.第一次对话之后", "ljc.藏身处小张.第一次对话之后", "pz.藏身处小张.第一次对话之后", "mgxl.藏身处小张.第一次对话之后", "xsd.藏身处小张.第一次对话之后" }
M.SHOP_ITEMS = {
    ["BuyShop.XiaoZhang"] = {
        { "FJZL_XiaoZhang_Weapon_Material_01", 12 }, { "FJZL_XiaoZhang_Weapon_Material_04", 12 }, { "FJZL_XiaoZhang_Weapon_Material_07", 12 }, { "FJZL_XiaoZhang_Weapon_Material_10", 36 },
        { "FJZL_XiaoZhang_Weapon_Material_13", 6 }, { "FJZL_XiaoZhang_Weapon_Material_16", 6 }, { "FJZL_XiaoZhang_Weapon_Material_19", 6 }, { "FJZL_XiaoZhang_Weapon_Material_22", 6 },
        { "FJZL_XiaoZhang_Ac_Material_1", 1 }, { "FJZL_XiaoZhang_Ac_Tang", 1 }, { "FJZL_XiaoZhang_Ac_Double", 1 }, { "FJZL_XiaoZhang_Return_Weapon_1", 2 },
        { "FJZL_XiaoZhang_Return_ShaqiWeapon_1", 2 }, { "FJZL_XiaoZhang_Item_Traversing", 2 }, { "LJC_XiaoZhang_Weapon_Material_01", 24 }, { "LJC_XiaoZhang_Weapon_Material_04", 24 },
        { "LJC_XiaoZhang_Weapon_Material_07", 24 }, { "LJC_XiaoZhang_Weapon_Material_10", 48 }, { "LJC_XiaoZhang_Weapon_Material_13", 24 }, { "LJC_XiaoZhang_Weapon_Material_16", 24 },
        { "LJC_XiaoZhang_Weapon_Material_19", 24 }, { "LJC_XiaoZhang_Weapon_Material_22", 24 }, { "LJC_XiaoZhang_Weapon_Material_25", 24 }, { "LJC_XiaoZhang_Ac_Material_1", 2 },
        { "LJC_XiaoZhang_Ac_Material_4", 1 }, { "LJC_XiaoZhang_Return_Weapon_1", 2 }, { "LJC_XiaoZhang_Return_ShaqiWeapon_1", 2 }, { "LJC_XiaoZhang_I_060002", 1 },
        { "LJC_XiaoZhang_Item_Traversing", 2 }, { "PZ_XiaoZhang_Weapon_Material_01", 24 }, { "PZ_XiaoZhang_Weapon_Material_04", 24 }, { "PZ_XiaoZhang_Weapon_Material_07", 24 },
        { "PZ_XiaoZhang_Weapon_Material_10", 40 }, { "PZ_XiaoZhang_Weapon_Material_13", 24 }, { "PZ_XiaoZhang_Weapon_Material_16", 24 }, { "PZ_XiaoZhang_Weapon_Material_19", 24 },
        { "PZ_XiaoZhang_Weapon_Material_22", 24 }, { "PZ_XiaoZhang_Weapon_Material_25", 24 }, { "PZ_XiaoZhang_Weapon_Material_02", 12 }, { "PZ_XiaoZhang_Weapon_Material_05", 12 },
        { "PZ_XiaoZhang_Weapon_Material_08", 12 }, { "PZ_XiaoZhang_Weapon_Material_11", 36 }, { "PZ_XiaoZhang_Weapon_Material_14", 6 }, { "PZ_XiaoZhang_Weapon_Material_17", 6 },
        { "PZ_XiaoZhang_Weapon_Material_20", 6 }, { "PZ_XiaoZhang_Weapon_Material_23", 6 }, { "PZ_XiaoZhang_Weapon_Material_26", 6 }, { "PZ_XiaoZhang_Ac_Material_1", 2 },
        { "PZ_XiaoZhang_Ac_Material_4", 1 }, { "PZ_XiaoZhang_Medi_Material_1", 2 }, { "PZ_XiaoZhang_Medi_Material_2", 2 }, { "PZ_XiaoZhang_TU_05003", 1 },
        { "PZ_XiaoZhang_Return_Weapon_1", 3 }, { "PZ_XiaoZhang_Return_ShaqiWeapon_1", 3 }, { "PZ_XiaoZhang_I_060002", 1 }, { "PZ_XiaoZhang_Item_Traversing", 3 },
        { "MGH_XiaoZhang_Weapon_Material_13", 12 }, { "MGH_XiaoZhang_Weapon_Material_16", 12 }, { "MGH_XiaoZhang_Weapon_Material_19", 12 }, { "MGH_XiaoZhang_Weapon_Material_22", 12 },
        { "MGH_XiaoZhang_Weapon_Material_25", 12 }, { "MGH_XiaoZhang_Weapon_Material_02", 24 }, { "MGH_XiaoZhang_Weapon_Material_05", 24 }, { "MGH_XiaoZhang_Weapon_Material_08", 24 },
        { "MGH_XiaoZhang_Weapon_Material_11", 72 }, { "MGH_XiaoZhang_Weapon_Material_14", 12 }, { "MGH_XiaoZhang_Weapon_Material_17", 12 }, { "MGH_XiaoZhang_Weapon_Material_20", 12 },
        { "MGH_XiaoZhang_Weapon_Material_23", 12 }, { "MGH_XiaoZhang_Weapon_Material_26", 12 }, { "MGH_XiaoZhang_Ac_Material_1", 3 }, { "MGH_XiaoZhang_Ac_Material_4", 1 },
        { "MGH_XiaoZhang_Medi_Material_1", 2 }, { "MGH_XiaoZhang_Medi_Material_2", 2 }, { "MGH_XiaoZhang_Medi_Material_3", 1 }, { "MGH_XiaoZhang_Return_Weapon_1", 5 },
        { "MGH_XiaoZhang_Return_ShaqiWeapon_1", 5 }, { "XL_XiaoZhang_I_060002", 1 }, { "MGH_XiaoZhang_Item_Traversing", 5 }, { "XSSL_XiaoZhang_Weapon_Material_03", 12 },
        { "XSSL_XiaoZhang_Weapon_Material_06", 12 }, { "XSSL_XiaoZhang_Weapon_Material_09", 12 }, { "XSSL_XiaoZhang_Weapon_Material_12", 12 }, { "XSSL_XiaoZhang_Weapon_Material_15", 12 },
        { "XSSL_XiaoZhang_Weapon_Material_18", 12 }, { "XSSL_XiaoZhang_Weapon_Material_21", 12 }, { "XSSL_XiaoZhang_Weapon_Material_24", 12 }, { "XSSL_XiaoZhang_Weapon_Material_27", 12 },
        { "XSSL_XiaoZhang_Ac_Material_1", 4 }, { "XSSL_XiaoZhang_Ac_Material_4", 2 }, { "XSSL_XiaoZhang_Medi_Material_2", 4 }, { "XSSL_XiaoZhang_Medi_Material_3", 2 },
        { "XSSL_XiaoZhang_Return_Weapon_1", 5 }, { "XSSL_XiaoZhang_Return_ShaqiWeapon_1", 5 }, { "XSSL_XiaoZhang_Weapon_Material_02", 36 }, { "XSSL_XiaoZhang_Weapon_Material_05", 36 },
        { "XSSL_XiaoZhang_Weapon_Material_08", 36 }, { "XSSL_XiaoZhang_Weapon_Material_11", 72 }, { "XSSL_XiaoZhang_Weapon_Material_14", 20 }, { "XSSL_XiaoZhang_Weapon_Material_17", 20 },
        { "XSSL_XiaoZhang_Weapon_Material_20", 20 }, { "XSSL_XiaoZhang_Weapon_Material_23", 20 }, { "XSSL_XiaoZhang_Weapon_Material_26", 20 }, { "XSSL_XiaoZhang_Item_Traversing", 5 },
    },
    ["BuyShop.XiGu"] = {
        { "Xigu_HuoLang_Weapon_Material_01", 6 }, { "Xigu_HuoLang_Weapon_Material_04", 6 }, { "Xigu_HuoLang_Weapon_Material_07", 6 }, { "Xigu_HuoLang_Weapon_Material_10", 12 },
        { "Xigu_HuoLang_Weapon_Material_13", 3 }, { "Xigu_HuoLang_Weapon_Material_16", 3 }, { "Xigu_HuoLang_Weapon_Material_19", 3 }, { "Xigu_HuoLang_Weapon_Material_22", 3 },
        { "Weapon_Material_02", 2 }, { "Weapon_Material_05", 2 }, { "Weapon_Material_08", 2 }, { "Weapon_Material_11", 3 },
        { "Weapon_Material_14", 1 }, { "Weapon_Material_17", 1 },
    },
}

-- 12-21 用户"商店里没东西卖"：铃铛商店只列 ShopSystem.HasShopTags 里的店，庞镇号这项是空的（真实进度靠剧情事件开店、货也是那时填的）。
-- 每次进庞镇 / 挑战存档：开 小张 / 溪谷货郎 两家店、解锁标签补齐、每样货补到表里的满数（买光了下一局又满）
function M.fillShop(roy)
    local ss = child(roy, "ShopSystem", J.obj)
    local want = J.arr()
    for g in pairs(M.SHOP_ITEMS) do J.push(want, g) end
    local n = unionArr(child(ss, "HasShopTags", J.arr), want)
    local ul = J.arr()
    for _, t in ipairs(M.SHOP_UNLOCK) do J.push(ul, t) end
    n = n + unionArr(child(ss, "UnLockShopTags", J.arr), ul)
    local map = child(ss, "ShopItemMap", J.arr)
    local now = (os and os.date) and os.date("%Y.%m.%d-%H.%M.%S") or "2026.12.21-00.00.00"
    for g, items in pairs(M.SHOP_ITEMS) do
        local grp
        for i = 1, map.n do
            if J.isObj(map[i]) and J.get(map[i], "ShopGroupTag") == g then grp = map[i] end
        end
        if not grp then grp = J.obj(); J.set(grp, "ShopGroupTag", g); J.set(grp, "Items", J.arr()); J.push(map, grp) end
        local arr = child(grp, "Items", J.arr)
        local have = {}
        for i = 1, arr.n do if J.isObj(arr[i]) then have[J.get(arr[i], "ItemID")] = arr[i] end end
        for _, it in ipairs(items) do
            local e = have[it[1]]
            if not e then
                e = J.obj(); J.set(e, "ItemID", it[1]); J.set(e, "CurrentAmount", num("0"))
                J.set(e, "DateTime", now); J.set(e, "bHasRedPoint", true); J.push(arr, e)
            end
            local cur = J.get(e, "CurrentAmount")
            cur = J.isNum(cur) and tonumber(cur.raw) or tonumber(cur) or 0
            if cur < it[2] then J.set(e, "CurrentAmount", num(tostring(it[2]))); n = n + 1 end
        end
    end
    return n
end

function M.merge(roy, real)
    local st = {}
    local epR, epS = child(roy, "EventPipeline", J.obj), child(real, "EventPipeline")
    if J.isObj(epS) then
        local tags = child(epR, "GlobalTags", J.arr)
        st.tags = unionArr(tags, J.get(epS, "GlobalTags"))
        if st.tags > 0 then st.sample = tags[tags.n] end      -- 新加的一个标签：写回后从盘上读回来核对用
        st.flowTags = unionArr(child(epR, "FlowTags", J.arr), J.get(epS, "FlowTags"))
        st.nodes = 0
        local nd, ns = child(epR, "ExecuteNodeGuid", J.obj), J.get(epS, "ExecuteNodeGuid")
        if J.isObj(ns) then
            for _, k in ipairs(J.keys(ns)) do
                if J.get(nd, k) == nil then st.nodes = st.nodes + 1 end
                J.set(nd, k, J.get(ns, k))
            end
        end
        local here = function(k) return levelOf(k) ~= nil and not M.skipped(k) end
        st.comps = takeKeys(child(epR, "ComponentInfoJson", J.obj), J.get(epS, "ComponentInfoJson"), here)
        st.owners = takeKeys(child(epR, "ComponentsOwnerActorInfo", J.obj), J.get(epS, "ComponentsOwnerActorInfo"), here)
        local lvKey = function(k) for _, lv in ipairs(M.LEVELS) do if k == lv then return true end end return false end
        st.layers = takeKeys(child(epR, "LoadedDataLayer", J.obj), J.get(epS, "LoadedDataLayer"), lvKey)
            + takeKeys(child(epR, "UnLoadedDataLayer", J.obj), J.get(epS, "UnLoadedDataLayer"), lvKey)
    end
    st.actors = takeKeys(child(roy, "LevelActorManager", J.obj), child(real, "LevelActorManager"),
        function(k) return levelOf(k) ~= nil and not M.skipped(k) end)
    st.chests = 0
    if M.CHESTS_OPEN then
        local lam = child(roy, "LevelActorManager", J.obj)
        for _, k in ipairs(M.CHESTS) do
            local cur = J.get(lam, k)
            if not (J.isObj(cur) and J.get(cur, "SwitchState") == true) then
                local v = J.obj(); J.set(v, "SwitchState", true); J.set(lam, k, v)
                st.chests = st.chests + 1
                st.chestSample = st.chestSample or k
            end
        end
    end
    local mapR, mapS = child(roy, "MapSubsystem", J.obj), child(real, "MapSubsystem")
    if J.isObj(mapS) then
        st.locks = unionArr(child(mapR, "EndedLockObjGuids", J.arr), J.get(mapS, "EndedLockObjGuids"), function(v) return levelOf(v) ~= nil end)
        st.lockMaps = takeKeys(mapR, mapS, function(k) for _, m in ipairs(M.MAPS) do if k == m then return true end end return false end)
    end
    -- 11-30：碰没激活过的钟会播"第一次激活"的过场。运行时往 BellManager.ActivateBellIDs（TSet）里加在这版 UE4SS 不行
    -- （E.activateBells 每局"失败 187：TArray index out of range"），改成在存档里加：真实进度激活过的钟 / 鹤形钟都算激活过。
    -- 激活 = 能当传送点，但对局里模组本来就禁传送（DisableTeleportBellIDs 不拷，还是新号自己的）
    local bR, bS = child(roy, "BellManager", J.obj), child(real, "BellManager")
    if J.isObj(bS) then
        st.bells = unionArr(child(bR, "ActivateBellIDs", J.arr), J.get(bS, "ActivateBellIDs"))
            + unionArr(child(bR, "ActivateCraneBellIDs", J.arr), J.get(bS, "ActivateCraneBellIDs"))
    end
    local nar = child(real, "Narrative")
    if J.isObj(nar) then J.set(roy, "Narrative", nar); st.narrative = 1 end
    -- 12-01 用户：庞镇存档的高潮天赋树 AbilityNode_RenewalHun_Climax 和真实进度一模一样（榕树之心 7 格亮着），
    -- 新号只清了普通树 AbilityNode_RenewalHun。庞镇里点亮节点（Boss 掉落 / 运行时 AbilityNodeMap）只动普通树，
    -- 高潮树没有东西会点亮，所以见到亮着的就熄：实际只在开新号 / 老存档第一次进来时动一次，之后都是 0 个
    st.climax = 0
    local clT = J.get(roy, "AbilityNode_RenewalHun_Climax")
    local cl = J.isObj(clT) and J.get(clT, "AbilityNodes") or nil
    if J.isObj(cl) then
        for _, k in ipairs(J.keys(cl)) do
            local v = J.get(cl, k)
            local n = J.isNum(v) and tonumber(v.raw) or tonumber(v)
            if n and n ~= 0 then J.set(cl, k, num("0")); st.climax = st.climax + 1 end
        end
    end
    -- 11-30 用户："菜单里的『强化武器』一直能用"：铃铛菜单的强化武器按钮外面套着 PBZVisibilityBorder，
    -- 看 UIVisibilityManager.ActivateTags 里有没有 UI.VisibilityTag.WeaponUpgrade（真实进度 8 个标签，庞镇新号只有 WeaponSnapSoul）。
    -- 地图进阶不动；不管真实进度有没有都补
    local vis = child(child(roy, "UIVisibilityManager", J.obj), "ActivateTags", J.arr)
    -- 12-01 用户"铃铛里的饰品和药瓶升级也要打开"：再补饰品（Accessory）/ 药瓶升级（MedicineUpgrade）
    local want = J.arr()
    for _, t in ipairs(M.UI_TAGS) do J.push(want, t) end
    st.uiTags = unionArr(vis, want)
    if not st.sample and st.uiTags > 0 then st.sample = M.WEAPON_UPGRADE_TAG end      -- 只补了这个标签时也等写盘再读档
    if not st.sample and st.chestSample then st.sample = st.chestSample end           -- 只改了宝箱时也等写盘再读档
    st.shop = M.fillShop(roy)
    if not st.sample and st.shop > 0 then st.sample = "BuyShop.XiaoZhang" end         -- 只补了商店时也等写盘再读档
    if not st.sample and (st.bells or 0) > 0 then                                     -- 只补了钟时也等写盘再读档
        local ids = J.get(bR, "ActivateBellIDs")
        if J.isArr(ids) and ids.n > 0 then st.sample = ids[ids.n] end
    end
    local tR, tS = child(roy, "None"), child(real, "None")
    if J.isObj(tR) and J.isObj(tS) then
        local done = child(tR, "CompleteTutorialTags", J.arr)
        st.tutorials = unionArr(done, J.get(tS, "CompleteTutorialTags"))
        local pend = J.get(tR, "TutorialTags")
        if J.isArr(pend) then
            local isDone, keep = {}, J.arr()
            for i = 1, done.n do isDone[done[i]] = true end
            for i = 1, pend.n do if not isDone[pend[i]] then J.push(keep, pend[i]) end end
            J.set(tR, "TutorialTags", keep)
        end
    end
    return st
end

-- 12-02 用户（观战看到）："被观战的人进入这个模式传送了 2 次才开局"：读庞镇存档落在上次存的位置，再走一次游戏传送去出生点 = 两次加载。
-- 读档前把存档里的角色位置写成这局分到的出生点，读完人就在出生点，不用再传（ROY 那边离出生点 20 米内就算到了）。
-- 只在存档的关卡就是出生点那张图时写（换关卡要改读档用的关卡名，摘要有缓存，不碰）；pos = { level, X, Y, Z, yaw }
M.POS_LIFT = 100.0      -- 存档里的位置是角色中心，传送点在地面上：抬高一点免得卡进地里
function M.setPos(roy, pos)
    if type(pos) ~= "table" or not (pos.X and pos.Y and pos.Z) then return false, "没有出生点" end
    local gs = J.get(roy, "PBZGameSystem")
    if not J.isObj(gs) then return false, "存档没有 PBZGameSystem" end
    local lv = J.get(gs, "CurrentLevelName")
    if pos.level and lv ~= pos.level then return false, "存档关卡 " .. tostring(lv) .. " 不是出生点那张图 " .. tostring(pos.level) end
    local t = { Location = { X = math.floor(pos.X + 0.5), Y = math.floor(pos.Y + 0.5), Z = math.floor(pos.Z + M.POS_LIFT + 0.5) },
                Rotation = { Roll = 0, Yaw = math.floor((pos.yaw or 0) + 0.5), Pitch = 0 } }
    J.set(gs, "PlayerTransform", M.toJ(t))
    J.set(gs, "ReviveTransform", M.toJ(t))
    J.set(gs, "ReviveCameraRotation", M.toJ(t.Rotation))
    return true
end

function M.savedAtSpawn(str, pos)
    local save = J.decode(str)
    if not J.isObj(save) then return false end
    local gs = J.get(save, "PBZGameSystem")
    if not J.isObj(gs) or (pos.level and J.get(gs, "CurrentLevelName") ~= pos.level) then return false end
    for _, name in ipairs({ "PlayerTransform", "ReviveTransform" }) do
        local transform = J.get(gs, name)
        local loc = J.isObj(transform) and J.get(transform, "Location")
        if not J.isObj(loc) then return false end
        for _, axis in ipairs({ "X", "Y", "Z" }) do
            local value = J.get(loc, axis)
            local actual = J.isNum(value) and tonumber(value.raw)
            local expected = math.floor(pos[axis] + (axis == "Z" and M.POS_LIFT or 0) + 0.5)
            if actual ~= expected then return false end
        end
    end
    return true
end
-- 12-03 用户："改成 10000 小时起……基本没人会玩本体玩这么久"：庞镇号的游戏时长以前是从真实进度接着算的（拼新号时连 HasGameTime 一起拷），
-- 两边只差在庞镇里玩的时间，模组记的时长分不出"这是庞镇号还是被盖进来的真实进度"。现在庞镇号从 10000 小时起：
-- 拼新号 / 每次进庞镇合并剧情时，PBZGameSystem 的 HasGameTime / CurrentCycleGameTime 小于 GT_BASE 就加上 GT_BASE（已加过的不动）。
-- Steam 的游玩时长是 Steam 按游戏进程运行时间算的，和存档里的这个数无关
M.GT_BASE = 36000000      -- 10000 小时（秒）
M.GT_KEYS = { "HasGameTime", "CurrentCycleGameTime" }
function M.liftTime(roy)
    local gs = J.isObj(roy) and J.get(roy, "PBZGameSystem")
    if not J.isObj(gs) then return false end
    local lifted = false
    for _, k in ipairs(M.GT_KEYS) do
        local v = J.get(gs, k)
        local n = J.isNum(v) and tonumber(v.raw) or tonumber(v)
        if n and n < M.GT_BASE then
            J.set(gs, k, num(string.format("%.0f", n + M.GT_BASE)))
            lifted = true
        end
    end
    return lifted
end
-- 字符串进、字符串出（游戏里用）：royStr、realStr 是 SaveJsonObjectToString 拿到的整份存档
function M.mergeStrings(royStr, realStr, pos)
    local roy, real = J.decode(royStr), J.decode(realStr)
    if not (J.isObj(roy) and J.isObj(real)) then error("存档不是 JSON 对象", 0) end
    local st = M.merge(roy, real)
    st.timeLifted = M.liftTime(roy)
    if pos then st.posSet, st.posWhy = M.setPos(roy, pos) end
    return J.encode(roy), st
end
-- ---------- 直接拼一个新号（11-30 用户："首次建新存档要加载 3 次，很难受"） ----------
-- 以前：回主菜单（加载 1）→ 开庞镇造空白新号（加载 2）→ 拷剧情后重读（加载 3）。
-- 11-30 对比游戏自己造的空白新号和真实进度：大半其实是从真实进度继承的（任务进度、Boss 记录、周目记录、难度、游戏时长、
-- 教程提示、地图锁庆祝……都一样）。真正"新"的只有下面这些段——拿真实进度的 JSON，把这些换成新号的值，剧情设成已完成，
-- 写进庞镇槽读一次就行（和平时进庞镇一样只加载 1 次）。
-- 新号的背包 / 商店 / 铃铛取自 11-30 15:25 游戏自己造的空白新号（去掉了 DLC 送的饰品 AC_Loot，游戏读档时按账号自己发），
-- 时间戳 @NOW@ 换成当前时间。
-- 12-08 用户：新号直接装上黑伤双刃（主武器第一格，第二格黑伤）和巨凶斧（影之武装第一格），记录格式照游戏写的庞镇号。
M.BLANK_INVENTORY = [==[{"InventoryInfos":{"Page_XC_01":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0},"Page_XC_02":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0},"Page_CS_01":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0},"Page_CS_02":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0},"Page_XC_03":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0},"Page_CS_03":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0},"Page_CS_12":{"CurrentAmount":1,"MaxAmount":1,"FirstAddTime":"@NOW@","DirtyTime":"@NOW@","AcquiredCycle":0}},"AccessoryIDs":["None","None","None","None","None","None"],"AccessoryInfos":{},"TopMedicine":"None","BottomMedicine":"Hulu","MedicineInfos":{"Hulu":{"CurrentLevel":0,"AlreadyHasUIRedPoint":false,"CurrentTime":3,"MaxTime":2,"BuffRemainTime":0,"DirtyTime":"@NOW@","AcquiredCycle":0}},"AllCodexID":[],"CurrentWeaponIndex":0,"CurrentMainWeaponID":"Double","MainWeapons":["Double","Tang"],"MainWeaponInfos":{"Double":{"DateTime":"@NOW@","AlreadySnapSoul":0,"HasUIRedPoint":false,"AcquiredCycle":0,"FirstAcquiredCycle":0},"Tang":{"DateTime":"@NOW@","AlreadySnapSoul":0,"HasUIRedPoint":false,"AcquiredCycle":0,"FirstAcquiredCycle":0},"WoodenSwordHun":{"DateTime":"@NOW@","AlreadySnapSoul":0,"AcquiredCycle":0,"FirstAcquiredCycle":0}},"CurrentShaqiWeaponIndex":0,"ShaqiWeapons":["BrutalAxe"],"ZlgwBareMode":false,"ZlgwSavedMainWeapons":[],"ZlgwSavedShaqiWeapons":[],"ZlgwSavedAssemblyAccessory":[],"ZlgwSavedCurrentWeaponIndex":0,"ZlgwSavedCurrentMainWeaponID":"None","ZlgwSavedCurrentShaqiWeaponIndex":0,"ZlgwSavedBottomMedicineID":"None","ZlgwSavedTopMedicineID":"None","ForcedLoadoutActive":false,"ForcedLoadoutMainWeapons":[],"ForcedLoadoutShaqiWeapons":[],"ForcedLoadoutAccessory":[],"ForcedLoadoutCurrentWeaponIndex":0,"ForcedLoadoutCurrentMainWeaponID":"None","ForcedLoadoutCurrentShaqiWeaponIndex":0,"ForcedLoadoutWeaponID":"None","ForcedLoadoutWeaponOrigLevel":0,"ForcedLoadoutDidSnapSoul":false,"ShaChiWeaponInfo":{"BrutalAxe":{"AcquiredCycle":0,"FirstAcquiredCycle":0,"DirtyTime":"@NOW@","AlreadySnapSoul":false,"HasUIRedPoint":false}},"CurrentUltimateCharge":0,"MaxUltimateCharge":3,"UltimateChargePercentage":0,"VisibleMaskIDs":[],"CurrentMapLayer":0,"CurrentMapID":"None","HasTriggeredFirstTwoMedicines":false}]==]
M.BLANK_SHOP = [==[{"bCompleteInitializeFillShop":true,"LastShopGroupTag":"None","HasShopTags":[],"UnLockShopTags":[],"ShopItemMap":[{"ShopGroupTag":"BuyShop.Test","Items":[]},{"ShopGroupTag":"BuyShop.XiGu","Items":[{"ItemID":"Xigu_HuoLang_Weapon_Material_01","CurrentAmount":6,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_04","CurrentAmount":6,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_07","CurrentAmount":6,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_10","CurrentAmount":12,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_13","CurrentAmount":3,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_16","CurrentAmount":3,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_19","CurrentAmount":3,"DateTime":"@NOW@","bHasRedPoint":true},{"ItemID":"Xigu_HuoLang_Weapon_Material_22","CurrentAmount":3,"DateTime":"@NOW@","bHasRedPoint":true}]}],"CycleAccessoryBoughtCycle":[],"CycleItemPurchases":[]}]==]
M.BLANK_BELLS = [==[{"ActivateBellIDs":[],"ActivateCraneBellIDs":[],"DisableTeleportBellIDs":["Bell_DP_004"],"SaveBellID":"Start","TeleportSaveBellID":"","RecentlyInteractedBellID":"","RecentlyInteractedBellIDByMap":{},"RecentlyInteractedAtByMap":{},"NeedUnLockBigMapMaskWidgetNames":[],"UnLockBigMapMaskWidgetNames":[],"bIsCompleteBellMedicineTutorial":false,"BrokenBellID":"","BrokenBellPrevMapName":"","bSavedFromTriggerBoxOnly":false,"LastExitedBrokenBellIDByGroup":{},"BrokenBellPlayerTransform":{"Location":{"X":0,"Y":0,"Z":0},"Rotation":{"Pitch":0,"Yaw":0,"Roll":0}},"SuspendedBrokenBellStates":[]}]==]
M.NEW_LEVEL = "PBZ_Pangzhen_WP"
-- 新号在庞镇的落点（游戏自己的空白新号存的就是这里；模组读档后冻住再摆到出生点）
M.NEW_POS = { Location = { X = -158412, Y = 122872, Z = -2887 }, Rotation = { Roll = 0, Yaw = -135, Pitch = 0 } }
-- 剧情相关的容器先清空，再由 M.merge 从真实进度拷（只拷剧情，不拷宝箱 / 杂物等）
local EP_EMPTY = { GlobalTags = "arr", FlowTags = "arr", ExecuteNodeGuid = "obj", ComponentInfoJson = "obj",
    ComponentsOwnerActorInfo = "obj", SaveInfoJson = "obj", LoadedDataLayer = "obj", UnLoadedDataLayer = "obj" }
local function toJ(v)        -- Lua 表 → J 值（只用于 NEW_POS 这种简单结构；键按名字排序）
    if type(v) ~= "table" then return type(v) == "number" and num(tostring(v)) or v end
    local o = J.obj()
    local ks = {}
    for k in pairs(v) do ks[#ks + 1] = k end
    table.sort(ks)
    for _, k in ipairs(ks) do J.set(o, k, toJ(v[k])) end
    return o
end
M.toJ = toJ
local function tpl(str, now) return J.decode((str:gsub("@NOW@", now))) end
local function setAll(o, val)        -- 对象里每个值都设成 val（天赋节点全熄）
    if not J.isObj(o) then return end
    for _, k in ipairs(J.keys(o)) do J.set(o, k, val) end
end
-- real = J.decode 出来的真实进度；now = "2026.11.30-16.40.00" 这种；返回新号（J 对象）和剧情合并统计
function M.newCharacter(real, now)
    now = now or os.date("%Y.%m.%d-%H.%M.%S")
    -- 不整份深拷贝（1 MB 多，多花约 1 秒）：剧情合并要读的几段先浅拷一份留着，然后就地改 real
    local function shallow(o)
        if not J.isObj(o) then return o end
        local c = J.obj()
        for _, k in ipairs(J.keys(o)) do J.set(c, k, J.get(o, k)) end
        return c
    end
    local src = J.obj()
    for _, k in ipairs({ "EventPipeline", "LevelActorManager", "MapSubsystem", "Narrative", "None", "BellManager" }) do
        local v = J.get(real, k)
        if v ~= nil then J.set(src, k, shallow(v)) end
    end
    local roy = real
    local gs = J.get(roy, "PBZGameSystem")
    if J.isObj(gs) then
        J.set(gs, "CurrentLevelName", M.NEW_LEVEL)
        J.set(gs, "LastSaveActorID", "None")
        J.set(gs, "PlayerTransform", toJ(M.NEW_POS))
        J.set(gs, "ReviveTransform", toJ(M.NEW_POS))
        J.set(gs, "ReviveCameraRotation", toJ(M.NEW_POS.Rotation))
        J.set(gs, "DateTimeString", now)
    end
    J.set(roy, "Inventory", tpl(M.BLANK_INVENTORY, now))
    J.set(roy, "ShopSystem", tpl(M.BLANK_SHOP, now))
    J.set(roy, "BellManager", tpl(M.BLANK_BELLS, now))
    J.set(roy, "BellSaveID", "None_0")
    local pl = J.get(roy, "Player")
    if J.isObj(pl) then J.set(pl, "Dust", num("0")) end
    local an = J.get(roy, "AbilityNode_RenewalHun")
    if J.isObj(an) then setAll(J.get(an, "AbilityNodes"), num("0")) end
    local map = J.get(roy, "MapSubsystem")
    if J.isObj(map) then J.set(map, "UnLockMaskInfos", J.obj()); J.set(map, "EndedLockObjGuids", J.arr()) end
    J.set(roy, "LevelActorManager", J.obj())
    local ui = J.obj(); J.set(ui, "ActivateTags", J.arr()); J.set(roy, "UIVisibilityManager", ui)
    local ai = J.obj(); J.set(ai, "SpawnerSaveData", J.obj()); J.set(ai, "ActiveEventVolumes", J.arr()); J.set(roy, "AISystem", ai)
    local ap = J.obj(); J.set(ap, "SkinColor", num("0")); J.set(ap, "HatHiddenOverrides", J.obj()); J.set(roy, "PBZAppearanceComponent", ap)
    local tut = J.obj(); J.set(tut, "TutorialTags", J.arr()); J.set(tut, "CompleteTutorialTags", J.arr()); J.set(roy, "None", tut)
    local ep = J.get(roy, "EventPipeline")
    if J.isObj(ep) then
        for k, kind in pairs(EP_EMPTY) do J.set(ep, k, kind == "arr" and J.arr() or J.obj()) end
        J.push(J.get(ep, "GlobalTags"), "GameMode.Normal")
        J.set(ep, "CurrentPlayingID", num("0"))
        J.set(ep, "CurrentPlayerClass", ""); J.set(ep, "PreSpawnPlayerClass", ""); J.set(ep, "PreSpawnPlayerMap", "")
        J.set(ep, "CurrentWeaponName", "None"); J.set(ep, "FlowPlaySeqID", "")
    end
    local st = M.merge(roy, src)
    st.timeLifted = M.liftTime(roy)
    return roy, st
end
function M.newCharacterString(realStr, now, pos)
    local real = J.decode(realStr)
    if not J.isObj(real) then error("存档不是 JSON 对象", 0) end
    local roy, st = M.newCharacter(real, now)
    if pos then st.posSet, st.posWhy = M.setPos(roy, pos) end
    return J.encode(roy), st
end

-- 12-23 登楼（mods/tower）的临时存档：真实进度原样一份（装备 / 等级 / 剧情都不动），只把关卡和落点改成 pos
M.STAMP_KEY = "PBZMP_TrialStamp"      -- 12-28：每次写临时槽都不同的记号，核对落盘用
function M.trialCopyString(realStr, pos, mutate, stamp)      -- mutate(存档, J)：调用方再改（登楼：等级 / 饰品 / 天赋统一）
    local save = J.decode(realStr)
    local gs = J.isObj(save) and J.get(save, "PBZGameSystem")
    if not J.isObj(gs) then error("存档没有 PBZGameSystem", 0) end
    J.set(gs, "CurrentLevelName", pos.level)
    J.set(gs, "LastSaveActorID", "None")
    local ok, why = M.setPos(save, pos)
    if not ok then error("出生点写不进：" .. tostring(why), 0) end
    if mutate then mutate(save, J) end
    if stamp then J.set(save, M.STAMP_KEY, stamp) end
    return J.encode(save)
end

function M.describe(st)
    return string.format("剧情标签 +%d、流程标签 +%d、流程节点 +%d、剧情物件 %d / 站位 %d、数据层 %d、关卡物件 %d、地图锁 +%d / 锁组 %d、任务进度 %s、教程 +%d、菜单解锁（强化武器 / 饰品 / 药瓶升级 / 商店）+%d、宝箱设成开过 +%d、钟设成激活过 +%d、高潮天赋树熄掉 %d 格、商店补货 %d 样",
        st.tags or 0, st.flowTags or 0, st.nodes or 0, st.comps or 0, st.owners or 0, st.layers or 0, st.actors or 0,
        st.locks or 0, st.lockMaps or 0, st.narrative and "拷了" or "没拷", st.tutorials or 0, st.uiTags or 0, st.chests or 0, st.bells or 0,
        st.climax or 0, st.shop or 0)
end

return M
