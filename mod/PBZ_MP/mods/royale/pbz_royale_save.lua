-- pbz_royale_save.lua —— 庞镇专属存档的切换（11-30）
--
-- 用户："开始游戏有玩家的所有数据屏蔽，注入我们 mod 存的这个模式进度"，并且"这个存档本来就是要继承到下次再开这个模式的"。
-- 11-30 实测（docs/ROYALE_SAVESLOT.md）：
--   · 游戏读档菜单读档 = PBZSaveLoadSubsystem:LoadGame(槽, 结果) → MarkLoadedSlotAsContinue(槽) → GameplayStatics:OpenLevel(存档所在关卡)。
--     模组照这三步能读任意槽（包括读档菜单里看不到的自定义名字），不回主菜单，一次加载画面；读档本身不写存档。
--     只做后两步（漏了 LoadGame）会得到一个空白新号（背包空、地图全黑）——第一次进庞镇正好用它当起始角色。
--   · 正常状态下 ForceSave(4, { SaveSlotName = "自定义名" }) 把当前进度直接存进那个槽，自动存档和"继续游戏"都不动。
-- 流程：
--   进入：当前进度存进隐藏槽 REAL + 看得见的手动档 SAFETY（玩家自己能从读档菜单读回来）→ 读 ROYALE；没有 ROYALE 就造空白新号、到了再存进 ROYALE
--   退出：当前进度存进 ROYALE → 读 REAL
--   状态写在本机 net\mp.txt.royale-save（state=real / royale）；游戏中途退出 / 崩溃后重进还在 royale 就自动读回 REAL
--
-- S = require("pbz_royale_save")(o)，o 里：out, notice(title, sub, sec), T, file（状态文件）, io / remove（测试注入）,
--   ue（测试注入：{ sub = fn → 存档子系统, p1 = fn → 玩家角色, gs = fn → GameplayStatics 默认对象, fname = fn(s) }）
return function(o)
local out = o.out or function() end
local T = o.T or function(zh) return zh end
local IO = o.io or io
local UE = o.ue or {
    sub = function() return FindFirstOf("PBZSaveLoadSubsystem") end,
    p1 = function() return FindFirstOf("BP_Renewal_Hun_C") end,
    gs = function() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end,
    fname = function(s) return FName(s) end,
    game = function() return FindFirstOf("PBZGameSystem") end,
}

local S = {
    REAL = "PBZMP_Real",            -- 真实进度（隐藏，读档菜单看不到）
    ROYALE = "PBZMP_Royale",        -- 庞镇这套角色的进度（隐藏）；挑战模式期间临时指向 CHALLENGE
    ROYALE_MAIN = "PBZMP_Royale",
    BAK = "PBZMP_RoyaleBak",
    -- 12-11 用户"挑战模式：每次进入都是新存档，且不用保存（注意不要与里武林其他存档混淆）"：挑战模式进的是这个槽，
    -- 每次 S.enter(why, true) 都拼一个全新角色写进来，对局中 / 切回时都不存、不备份、不记 stamp；庞镇存档（ROYALE / BAK）和它的核对记录一概不碰。
    -- 进挑战时 S.ROYALE 临时指向它（切换流程共用），读回真实进度后指回 ROYALE_MAIN
    CHALLENGE = "PBZMP_Challenge",
    challenge = false,        -- 12-03 庞镇进度的兜底备份：每次切回确认庞镇存档落盘后复制一份；庞镇存档坏了先从它恢复
    SAFETY = nil,                   -- 真实进度的保险手动档（读档菜单看得见）：第一次进时挑第一个空着的 ManualSaveN，记进状态文件以后一直用它
    SAFETY_MAX = 30,
    -- 11-30 实测：一次 ForceSave 成功后几秒内再存会返回 1（没存上），要等一会儿；每秒试一次
    SAFETY_TRIES = 12, POST_TRIES = 15,
    START_LEVEL = "PBZ_Pangzhen_WP",
    -- 空白新号不该有的主武器（开号只有 Tang 黑伤；木剑是模组送的）
    -- 12-08：新号模板直接装上黑伤双刃 Double（pbz_royale_story.lua BLANK_INVENTORY），不再算"别的主武器"
    LATE_WEAPONS = { "IronBlade", "Long", "GuiTouBlade", "ChiZheCanJian", "ZhanMaBlade", "SnakeDual", "RenOuQingTongJian",
        "DualHook", "TianShaShuangYue", "PoJun", "SlitheringSword", "BaiShanShuangJian", "HorizontalBlade", "JadeDualChakram",
        "ZhuGuangBaoQi", "XieHuo", "YuuBlade", "Jigsaw", "RenOuYanYueDao", "CiGuHunDun", "BaiYing", "FangHuaXieShan",
        "ZiMingJian", "MoQie", "LuanYing", "HeiMoShang" },-- 第一次进：空白新号开在这张图
    state = "real",
    pendingCreate = false,          -- 造了空白新号、还没存进 ROYALE
    busy = nil,                     -- 正在切换（"enter" / "leave"），等换图回来
}

-- 状态文件：state=real|royale、stamp=<庞镇存档的游戏时长秒数>（模组最后一次存庞镇存档时记下；
-- 11-30 用户"确保玩家无法在其他情况下推进这个存档进度 / 通过 mod 还原偷跑的进度"：进庞镇前比一下，对不上 = 不是模组存的，不进）
local function readState()
    local f = o.file and IO.open(o.file, "r")
    if not f then return nil end
    local s = f:read("*a") or ""
    f:close()
    return s:match("state=(%a+)"), tonumber(s:match("stamp=([%d%.]+)")), s:match("safety=([%w_]+)"), tonumber(s:match("clean=(%d+)")), s:match("fresh=1") ~= nil,
        tonumber(s:match("bakgt=([%d%.]+)")), s:match("autos=([%d:x|%-]+)"), s:match("chal=1") ~= nil
end
local function writeState(st)
    S.state = st
    if not o.file then return end
    local f = IO.open(o.file, "w")
    if f then
        f:write("state=" .. st .. "\n" .. (S.stamp and ("stamp=" .. string.format("%.0f", S.stamp) .. "\n") or "")
            .. (S.SAFETY and ("safety=" .. S.SAFETY .. "\n") or "") .. (S.clean and ("clean=" .. S.clean .. "\n") or "") .. (S.forceNew and "fresh=1\n" or "")
            .. (S.bakGt and string.format("bakgt=%.0f\n", S.bakGt) or "")
            .. (st ~= "real" and S.autoBaseline and ("autos=" .. S.autoBaseline .. "\n") or "")
            .. (st ~= "real" and S.challenge and "chal=1\n" or ""))
        f:close()
    end
end
do
    local st, stamp, safety, clean, fresh, bakgt, autos, chal = readState()
    S.autoBaseline = autos
    -- 上次在挑战模式里退出 / 崩溃：切回时照样不存（S.leave 看 S.challenge）
    if chal and st and st ~= "real" then S.challenge, S.ROYALE = true, S.CHALLENGE end
    S.state, S.stamp, S.SAFETY, S.clean, S.forceNew, S.bakGt = st or "real", stamp, safety, clean, fresh or nil, bakgt
end

-- "leaving"：已经读回真实存档，但自动存档 AutoSave0/1/2 还没换成真实角色（11-30 实测：在庞镇存档里时游戏照常自动存档，
-- 切回后没等游戏再自动存就退出，主菜单"继续游戏"读到的是庞镇角色，下一局开局就把它当真实进度存进了 PBZMP_Real）
function S.inRoyale() return S.state == "royale" or S.state == "leaving" end

-- 这个槽有没有（GetSaveSlotSummary 的 bValid）和它在哪张图
function S.summary(slot)
    local okS, sum = pcall(function() return UE.sub():GetSaveSlotSummary(slot) end)
    if not okS or type(sum) ~= "table" and type(sum) ~= "userdata" then return nil end
    local valid, level, gt = false, nil, nil
    pcall(function() valid = sum.bValid == true end)
    pcall(function() level = sum.LevelName; if type(level) ~= "string" then level = level:ToString() end end)
    pcall(function() gt = tonumber(sum.GameTimeSeconds) end)
    if not valid then return nil end
    return { level = level, gt = gt }
end

-- 当前进度直接存进 slot
-- 存完庞镇存档后记下它的游戏时长（读不到新值就清掉 stamp，下次不比）
function S.markStamp(before)
    local sum = S.summary(S.ROYALE)
    local gt = sum and sum.gt
    if gt and gt ~= before then S.stamp = gt else S.stamp = nil end
    writeState(S.state)
    out("庞镇存档：记下庞镇存档的游戏时长 %s", tostring(S.stamp))
end
-- 背包里的书页（存档 Inventory.InventoryInfos 的 Page_*，收集品"书页"那一类；作用没查清，不是天赋）。
-- 11-30 上午一度当成天赋拿掉；用户随后"撤掉书页"：新号保留开号自带的书页，Boss 不掉书页。
-- 空白新号自带这 7 张（11-30 实测），之前被拿掉过的庞镇存档补回来（CLEAN_VER 4）
S.DEFAULT_PAGES = { "Page_CS_01", "Page_CS_02", "Page_CS_03", "Page_CS_12", "Page_XC_01", "Page_XC_02", "Page_XC_03" }
S.PAGES = { "Page_CS_01", "Page_CS_02", "Page_CS_03", "Page_CS_04", "Page_CS_05", "Page_CS_06", "Page_CS_07", "Page_CS_08",
    "Page_CS_10", "Page_CS_11", "Page_CS_12", "Page_CS_13", "Page_CS_14", "Page_CS_15", "Page_CS_16", "Page_CS_17",
    "Page_CS_18", "Page_CS_19", "Page_XC_01", "Page_XC_02", "Page_XC_03", "Page_XC_04", "Page_XC_05", "Page_XC_06",
    "Page_XC_07", "Page_XC_08" }
S.CLEAN_VER = 4      -- 1 = 11-30 早上那版（尘埃没清掉）；2 = 尘埃 + 书页；3 = 再加天赋树节点；4 = 书页不拿了（补回开号自带的）
-- 天赋树节点（存档 AbilityNode_RenewalHun.AbilityNodes；运行时 PBZAbilityNodesComponent.AbilityNodeMap：名字 → AbilityNodeHelpObj，
-- 它的 Level 1 = 点亮。11-30 实测写 Level 后 IsActivateAbilityNode 跟着变）。新号继承了真实进度点亮的节点，要清掉。
S.NODE_CHAINS = { HeiShi = "黑石", ShaChiHuPo = "杀气琥珀碎片", MemoryFlower = "记忆之花" }
S.NODES = {}
for _, k in ipairs({ "HeiShi", "ShaChiHuPo", "MemoryFlower" }) do for i = 1, 8 do S.NODES[#S.NODES + 1] = k .. i end end
for _, k in ipairs({ "TopRongShuZhiXin", "BottomRongShuZhiXin" }) do for i = 1, 4 do S.NODES[#S.NODES + 1] = k .. i end end
local function nodesComp() return (UE.nodes and UE.nodes()) or FindFirstOf("PBZAbilityNodesComponent") end
local function nodeObj(c, name)
    local m = c.AbilityNodeMap
    local key = UE.fname(name)
    if not m:Contains(key) then return nil end
    local v = m:Find(key)
    local ok, obj = pcall(function() return v:get() end)
    return ok and obj or v
end
local function backpack() return (UE.backpack and UE.backpack()) or FindFirstOf("PBZBackPackSubsystem") end
-- 背包里这页有几张（运行时 Inventories 是 FName → { CurrentAmount, ... }；拿掉后条目还在、数量是 0）
function S.pageCount(b, id)
    local m = b.Inventories
    local key = UE.fname(id)
    if not m:Contains(key) then return 0 end
    local v = m:Find(key)
    local ok, n = pcall(function() return v:get().CurrentAmount end)
    if not ok then n = v.CurrentAmount end
    return tonumber(n) or 0
end
function S.extraWeapons()
    local got = {}
    pcall(function()
        local b = backpack()
        for _, id in ipairs(S.LATE_WEAPONS) do
            local ok, has = pcall(function() return b:HasWeapon(UE.fname(id), true) end)
            if ok and has then got[#got + 1] = id end
        end
    end)
    return got
end
-- 新号不继承任何资源：意识尘埃清零、天赋树节点全熄（开号自带的木剑、书页等不动）。
-- 11-30 实测：背包的 AddDustNum 传负数不扣；角色的 ChangeDustNumInternal(-n) 能扣（读 ConsciousnessDust）。
function S.resetResources()
    local okD, res = pcall(function()
        local p1 = UE.p1()
        local cur = tonumber(p1.ConsciousnessDust) or 0
        if cur > 0 then p1:ChangeDustNumInternal(-cur) end
        local after = tonumber(p1.ConsciousnessDust)
        if after and after > 0 then error(string.format("%d -> %d 没清掉", cur, after)) end
        return tostring(cur) .. " -> " .. tostring(after)
    end)
    out("庞镇存档：新号意识尘埃清零：%s", okD and tostring(res) or ("!! " .. tostring(res)))
    local okP, back = pcall(function()
        local b = backpack()
        local n = 0
        for _, id in ipairs(S.DEFAULT_PAGES) do
            if S.pageCount(b, id) <= 0 and S.givePage(nil, id) then n = n + 1 end
        end
        return n
    end)
    if not okP or back ~= 0 then out("庞镇存档：开号自带的书页补回：%s", okP and (tostring(back) .. " 张") or ("!! " .. tostring(back))) end
    local okN, nres = pcall(function()
        local c = nodesComp()
        local n, left = 0, 0
        for _, name in ipairs(S.NODES) do
            local obj = nodeObj(c, name)
            if obj and (tonumber(obj.Level) or 0) > 0 then obj.Level = 0; n = n + 1 end
            if obj and (tonumber(obj.Level) or 0) > 0 then left = left + 1 end
        end
        if left > 0 then error(string.format("熄掉 %d 个，还剩 %d 个", n, left)) end
        return string.format("熄掉 %d 个", n)
    end)
    out("庞镇存档：新号天赋树节点（黑石 / 杀气琥珀 / 记忆之花 / 榕树之心）清空：%s", okN and tostring(nres) or ("!! " .. tostring(nres)))
    return okD and okP and okN
end
-- Boss 掉落（11-30 用户："Boss 只掉三种天赋材料"）：黑石 / 杀气琥珀碎片 / 记忆之花三条链里挑一条，点亮它下一个没亮的节点；
-- 返回 { kind = 链名, id, name } 或 nil
function S.bossCollectible(rand)
    rand = rand or math.random
    local pool = {}
    pcall(function()
        local c = nodesComp()
        for _, k in ipairs({ "HeiShi", "ShaChiHuPo", "MemoryFlower" }) do
            for i = 1, 8 do
                local obj = nodeObj(c, k .. i)
                if obj and (tonumber(obj.Level) or 0) <= 0 then pool[#pool + 1] = { kind = k, id = k .. i, name = S.NODE_CHAINS[k] }; break end
            end
        end
    end)
    if #pool == 0 then out("庞镇存档：Boss 掉落：三条天赋链都满了"); return nil end
    local pick = pool[math.floor(rand() * #pool) + 1] or pool[1]
    local okA, err = pcall(function()
        local obj = nodeObj(nodesComp(), pick.id)
        obj.Level = 1
        if (tonumber(obj.Level) or 0) <= 0 then error("写了读回还是 0") end
    end)
    out("庞镇存档：Boss 掉 %s（点亮 %s）：%s", pick.name, pick.id, okA and "成功" or ("!! " .. tostring(err)))
    return okA and pick or nil
end
-- 补一张书页（want 指定哪张；不指定就随机挑一张没有的）；返回书页 id 或 nil
-- 11-30 实测：AddPropsToBackPack 对"拿掉过、条目还在、数量 0"的书页加不上，退回直接把数量写成 1
function S.givePage(rand, want)
    rand = rand or math.random
    local okG, got = pcall(function()
        local b = backpack()
        local miss = {}
        for _, id in ipairs(S.PAGES) do if S.pageCount(b, id) <= 0 then miss[#miss + 1] = id end end
        if #miss == 0 then return nil end
        local id = miss[math.floor(rand() * #miss) + 1] or miss[1]
        if want then id = want end
        pcall(function() b:AddPropsToBackPack(1, UE.fname(id), false) end)
        if S.pageCount(b, id) <= 0 and b.Inventories:Contains(UE.fname(id)) then
            pcall(function() b.Inventories:Find(UE.fname(id)):get().CurrentAmount = 1 end)
        end
        if S.pageCount(b, id) <= 0 then error("加了但读回还是 0：" .. id) end
        return id
    end)
    out("庞镇存档：补书页：%s", okG and tostring(got or "全都有了") or ("!! " .. tostring(got)))
    return okG and got or nil
end
-- 12-26：ForceSave / ReplaceSaveString / JsonSaveToDisk 的第 2、3 个参数里那个是"存完通知谁"的委托（AsyncSaveGameToSlotDelegate），
-- 不要通知就传 nil，别传表：官方 UE4SS v4.0.0（SHA 30afe5ff）给委托参数传表会读坏内存、直接崩（PR #1506 才修）。
function S.saveTo(slot)
    local okF, r = pcall(function()
        return UE.sub():ForceSave(4, { SaveSlotName = slot, bSaveAdvanced = false, bShowSaveTip = false, Reason = 4 }, nil)
    end)
    local v = r
    pcall(function() v = r:get() end)
    -- 返回值：0 = 存了；1 = 没存（11-30 实测：紧跟着上一次 ForceSave 再存会返回 1、文件里没有，像是存档系统正忙）
    local code = tonumber(v)
    local good = okF and (code == nil or code == 0)
    out("庞镇存档：当前进度存进 %s：%s", slot, good and ("成功（" .. tostring(v) .. "）") or ("!! 没存上 " .. tostring(okF and v or r)))
    return good, code
end

-- 存档系统空闲吗（11-30 实测：上一次写盘没写完时再写，ForceSave 返回 1、JsonSaveToDisk 返回 false——同一时间只能写一份）
-- （GetManagerState 在游戏里平时就是 2，不能拿来判断忙不忙；写不上就下一秒再试）
function S.idle() return true end
-- 把 src 槽的数据原样写进 dst（LoadGame 读数据 + JsonSaveToDisk 直接写盘；没有 ForceSave 那种冷却，11-30 实测每次都成）。
-- 读档菜单要下次进游戏才看得到直接写进去的手动档（摘要缓存不刷新）
function S.copySlot(src, dst)
    local okC, err = pcall(function()
        -- JsonLoadFromDisk 只读盘、不改存档系统的状态（LoadGame 会留下"待读"的数据，11-30 实测）
        local res = {}
        UE.sub():JsonLoadFromDisk(src, res)
        if res.ResultType ~= nil and res.ResultType ~= 0 then error("JsonLoadFromDisk " .. tostring(res.ResultType)) end
        local r = UE.sub():JsonSaveToDisk(dst, nil)
        local v = r
        pcall(function() v = r:get() end)
        if v == false then error("JsonSaveToDisk false") end
    end)
    if not okC and S.busyErr(err) then
        out("庞镇存档：%s 复制到 %s：存档系统正忙（上一次还在写盘），1 秒后再写", src, dst)
    else
        out("庞镇存档：%s 复制到 %s：%s", src, dst, okC and "成功" or ("!! " .. tostring(err)))
    end
    return okC
end
-- 12-17：存档系统正忙（上一次写盘还没完）的那种失败——会自动 1 秒后重试，不算报错（ReplaceSaveString 返回 1 / JsonSaveToDisk false）
function S.busyErr(err)
    local e = tostring(err or "")
    local yes = e:find("ReplaceSaveString 1", 1, true) ~= nil or e:find("JsonSaveToDisk false", 1, true) ~= nil
    if yes then S.busySeen = true end
    return yes
end

-- 剧情 = 已完成（11-30 用户，pbz_royale_story.lua）：读庞镇存档前把真实进度的剧情状态拷进去。
-- 11-30 游戏里实测：JsonLoadFromDisk(槽) 会把存档系统内存里那份 JSON 换成这个槽的；SaveJsonObjectToString() 拿到内存那份的字符串；
-- ReplaceSaveString({ SaveSlotName = 槽 }, {}, 字符串) 把字符串写进那个槽（同时换掉内存那份），返回 { ResultType = 0 }。
-- 顺序：读真实 → 读庞镇（内存停在庞镇那份）→ 合并 → 写回庞镇槽。游戏时长没动，"存档被改动过"的核对照常。
S.STORY = true
local okST, STORY = pcall(require, "pbz_royale_story")
if not okST then STORY = nil end
local function jsonOf(slot)
    local res = {}
    UE.sub():JsonLoadFromDisk(slot, res)
    if res.ResultType ~= nil and res.ResultType ~= 0 then error("JsonLoadFromDisk(" .. slot .. ") " .. tostring(res.ResultType), 0) end
    local x = UE.sub():SaveJsonObjectToString()
    if type(x) ~= "string" then x = x:ToString() end
    if type(x) ~= "string" or #x < 2 then error("SaveJsonObjectToString(" .. slot .. ") 读不到", 0) end
    return x
end
-- 12-03：从盘上读一个槽的游戏时长 / 关卡（JsonLoadFromDisk 会换掉存档系统内存那份 JSON——只在马上要读档 / 刚存完时用）
-- 盘上的 HasGameTime（庞镇号从 10000 小时起，见 pbz_royale_story.lua M.GT_BASE）
function S.diskInfo(slot)
    local okR, x = pcall(jsonOf, slot)
    if not okR then return nil, tostring(x) end
    local gt = tonumber(x:match('"HasGameTime"%s*:%s*([%d%.eE+%-]+)'))
    local level = x:match('"CurrentLevelName"%s*:%s*"([^"]*)"')
    if not (gt and level) then return nil, "庞镇存档 JSON 缺少游戏时长或关卡" end
    return { gt = gt, level = level }
end
local function royaleLevel(level)
    return level ~= nil and level ~= "" and S.ROYALE_LEVELS[tostring(level):match("([^/%.]+)$") or tostring(level)] == true
end
S.royaleLevel = royaleLevel
-- 12-02：读档前把角色位置写成这局分到的出生点（STORY.setPos），省掉进图后再走一次游戏传送。o.spawnPos 没给 / 还没分到就照旧
function S.spawnPos()
    if not o.spawnPos then return nil end
    local okP, pos = pcall(o.spawnPos)
    return okP and pos or nil
end
function S.logPos(pos, st)
    if not pos then out("庞镇存档：还没分到出生点，存档位置不改（进图后照旧游戏传送去出生点）"); return end
    if st.posSet then
        out("庞镇存档：存档位置写成出生点 %s（%.0f, %.0f, %.0f），等落盘核对", tostring(pos.name), pos.X, pos.Y, pos.Z)
    else
        out("庞镇存档：存档位置没改（%s），进图后照旧游戏传送去出生点", tostring(st.posWhy))
    end
end
function S.applyStory(why, slot)
    slot = slot or S.ROYALE
    if not S.STORY then return false end
    if not STORY then out("!! 庞镇存档：剧情模块读不到，剧情不设成已完成"); return false end
    local t0 = os.clock()
    local sample, spawn
    local okA, err = pcall(function()
        local realStr = jsonOf(S.REAL)
        local royStr = jsonOf(slot)          -- 最后读庞镇：失败了内存里也停在庞镇那份
        local pos = S.spawnPos()
        local merged, st = STORY.mergeStrings(royStr, realStr, pos)
        local r = UE.sub():ReplaceSaveString({ SaveSlotName = slot, bSaveAdvanced = false, bShowSaveTip = false, Reason = 4 }, nil, merged)
        local rt
        pcall(function() rt = r.ResultType end)
        pcall(function() if rt == nil then rt = r:get().ResultType end end)
        if rt ~= nil and rt ~= 0 then error("ReplaceSaveString " .. tostring(rt), 0) end
        sample = st.sample
        if st.posSet then spawn = pos end
        out("庞镇存档：剧情设成已完成（%s）：%s；%d → %d 字节", tostring(why), STORY.describe(st), #royStr, #merged)
        S.logPos(pos, st)
    end)
    if not okA then
        if S.busyErr(err) then out("庞镇存档：存档系统正忙（上一次还在写盘），1 秒后再写剧情（%s）", tostring(why))
        else out("!! 庞镇存档：剧情设成已完成没做成（%s）：%s", tostring(why), tostring(err)) end
    end
    out("庞镇存档：剧情合并用了 %.2f 秒", os.clock() - t0)
    return okA, sample, spawn
end
-- 11-30 实测：ReplaceSaveString 是异步写盘的——同一帧紧接着 LoadGame 读到的还是旧内容（那次新号重读后剧情状态一样都没有）。
-- 写完后每秒从盘上读回庞镇槽，看到这次新加的标签（sample）才算写好，再读档。
S.STORY_TRIES, S.STORY_VERIFY = 5, 10
-- 12-25 双开实测：两份游戏共用一个存档文件，开局同时写，第二份连着十几秒都是"正忙"；以前 5 次（约 5 秒）就放弃，躲猫猫直接退出这场。
-- 正忙不算次数，最多等这么多秒
S.BUSY_WAIT = 45
S.REAL_FRESH = 90       -- 切到一半放弃后这么多秒以内再试：真实进度存不上（正忙）就用刚才存成的那份，人一直没离开
function S.storyWritten(sample, slot, spawn)
    if not sample and not spawn then return true end
    local ok, written = pcall(function()
        local str = jsonOf(slot or S.ROYALE)
        if sample and not str:find('"' .. sample .. '"', 1, true) then return false end
        return not spawn or STORY.savedAtSpawn(str, spawn)
    end)
    return ok and written
end
-- 一次剧情写回的进度（进入时 / 新号重读前共用）：返回 "wait"（下一秒再调）/ "done" / "fail"
-- 第一次造号（11-30 用户："首次建新存档要加载 3 次，很难受"）：拿真实进度的 JSON 直接拼一个新号（剧情已完成）写进庞镇槽，
-- 读一次就行（pbz_royale_story.lua M.newCharacter）；拼不出 / 写不进 / 读档失败退回老办法（回主菜单开新游戏，3 次加载）
S.NEW_FROM_JSON = true
function S.writeNewCharacter(why)
    local t0 = os.clock()
    local sample, spawn
    local okW, err = pcall(function()
        local realStr = jsonOf(S.REAL)
        local pos = S.spawnPos()
        local newStr, st = STORY.newCharacterString(realStr, nil, pos)
        local r = UE.sub():ReplaceSaveString({ SaveSlotName = S.ROYALE, bSaveAdvanced = false, bShowSaveTip = false, Reason = 4 }, nil, newStr)
        local rt
        pcall(function() rt = r.ResultType end)
        pcall(function() if rt == nil then rt = r:get().ResultType end end)
        if rt ~= nil and rt ~= 0 then error("ReplaceSaveString " .. tostring(rt), 0) end
        sample = st.sample
        if st.posSet then spawn = pos end
        out("庞镇存档：新号直接拼好写进 %s（%s）：%s；%d 字节", S.ROYALE, tostring(why), STORY.describe(st), #newStr)
        S.logPos(pos, st)
    end)
    if not okW then
        if S.busyErr(err) then out("庞镇存档：存档系统正忙（上一次还在写盘），1 秒后再写新号（%s）", tostring(why))
        else out("!! 庞镇存档：新号没拼成（%s）：%s", tostring(why), tostring(err)) end
    end
    out("庞镇存档：拼新号用了 %.2f 秒", os.clock() - t0)
    return okW, sample, spawn
end
function S.storyStep(job, why, writer)
    if job.phase == "verify" then
        job.vtries = job.vtries + 1
        if S.storyWritten(job.sample, job.slot, job.spawn) then
            out("庞镇存档：剧情写回已落盘（%s，等了 %d 秒）", tostring(why), job.vtries)
            return "done"
        end
        if job.vtries < S.STORY_VERIFY then return "wait" end
        if S.trial and os.time() - (job.at or os.time()) < S.BUSY_WAIT then      -- 临时存档没有"照样读"的退路：重新写一遍（另一份游戏可能把整个文件盖回去了）
            out("庞镇存档：%d 秒了临时槽还没落盘，重写一遍", job.vtries)
            job.phase = nil
            return "wait"
        end
        out("!! 庞镇存档：%d 秒后%s写回还没落盘（%s），按原有流程读档", job.vtries, job.spawn and "出生点" or "剧情", tostring(why))
        return "fail"
    end
    job.tries, job.at = (job.tries or 0) + 1, job.at or os.time()
    S.busySeen = nil
    local ok, sample, spawn = (writer or S.applyStory)(why, job.slot)
    if ok then
        job.phase, job.sample, job.spawn, job.vtries = "verify", sample, spawn, 0
        return "wait"
    end
    if S.busySeen then
        job.tries = job.tries - 1
        if os.time() - job.at < S.BUSY_WAIT then return "wait" end
        out("!! 庞镇存档：存档系统一直正忙，等了 %d 秒，不等了（%s）", S.BUSY_WAIT, tostring(why))
        return "fail"
    end
    if job.tries < S.STORY_TRIES then return "wait" end
    return "fail"
end

local function openLevel(level)
    -- 11-30 实测：对局结束切回真实存档的加载中游戏崩在 UE4SS 里（读已释放的内存）。读档前先让玩法把手上旧世界的对象引用全扔掉
    if o.beforeTravel then pcall(o.beforeTravel, level) end
    local p1 = UE.p1()
    S.fromAddr = nil
    pcall(function() S.fromAddr = p1:GetAddress() end)      -- 读档前的角色；换成另一个才算读完（ROY.saveTick）
    rawset(_G, "PBZ_TRAVEL_UNTIL", os.time() + 45)          -- 加载期间基础包别报"驱动停摆"
    -- 12-02：记下这次读档要去的关卡。庞镇存档上次存在别的图（双开两份共用槽、切回时晚落盘）时读完不在庞镇主图，
    -- ROY.saveTick 以前只认庞镇主图 → 一直不收尾、人冻着不传送、计时停在 20:00。现在读到的那张图也算读完
    S.loadLevel = level
    return pcall(function() UE.gs():OpenLevel(p1, UE.fname(level), true, "") end)
end

-- 读一个摘要可能还没进缓存的槽（ReplaceSaveString 刚写的新号：GetSaveSlotSummary 下次进游戏才看得到），关卡名自己给
function S.loadSlot(slot, level)
    local res = {}
    local okL, err = pcall(function() UE.sub():LoadGame(slot, res) end)
    if not okL or res.ResultType ~= 0 then
        out("!! 庞镇存档：LoadGame(%s) 失败：%s / 结果 %s", slot, tostring(err), tostring(res.ResultType))
        return false
    end
    pcall(function() UE.sub():MarkLoadedSlotAsContinue(slot) end)
    local okO, errO = openLevel(level)
    out("庞镇存档：读 %s（%s）：%s", slot, level, okO and "开始加载" or ("!! " .. tostring(errO)))
    return okO
end

-- 照读档菜单的三步读 slot
function S.load(slot)
    local sum = S.summary(slot)
    if not sum or not sum.level then out("!! 庞镇存档：%s 不存在或读不到关卡名，不读", slot); return false end
    local res = {}
    local okL, err = pcall(function() UE.sub():LoadGame(slot, res) end)
    if not okL or res.ResultType ~= 0 then
        out("!! 庞镇存档：LoadGame(%s) 失败：%s / 结果 %s", slot, tostring(err), tostring(res.ResultType))
        return false
    end
    pcall(function() UE.sub():MarkLoadedSlotAsContinue(slot) end)
    local okO, errO = openLevel(sum.level)
    out("庞镇存档：读 %s（%s）：%s", slot, sum.level, okO and "开始加载" or ("!! " .. tostring(errO)))
    return okO
end

local levelName
-- 第一次进：造空白新号。
-- 11-30 实测：游戏里直接开关卡（不 LoadGame），游戏会把内存里正在玩的存档（真实进度）原样读回来——"新号"其实是老号（尘埃 9833 万、全套武器）。
-- 只有从主菜单开关卡才是真正的空白新号（11-29 第一次就是这么来的）。所以分两步：先回主菜单（OpenLevel ""），菜单稳定了再开庞镇主图（S.hopStep）
function S.loadBlank()
    S.hop = { at = os.time(), name = nil, same = 0, from = levelName and levelName() or nil }
    local okO, errO = openLevel("")
    out("庞镇存档：还没有庞镇存档，先回主菜单再开一个空白新号：%s", okO and "回主菜单中" or ("!! " .. tostring(errO)))
    if not okO then S.hop = nil end
    return okO
end
levelName = function()
    local n
    pcall(function()
        local pc = FindFirstOf("PlayerController")
        n = UE.gs():GetCurrentLevelName(pc, true):ToString()
    end)
    return n
end
S.levelName = levelName
-- 1 秒一次（S.hop 时，不要求有角色）：主菜单关卡连续 3 秒没变就开庞镇主图；最多等 S.HOP_MAX 秒
S.HOP_MAX = 45
function S.hopStep()
    local h = S.hop
    if not h then return false end
    local n = levelName()
    if n and n == h.name then h.same = h.same + 1 else h.name, h.same = n, 0 end
    local waited = os.time() - h.at
    local menu = n and n ~= "" and n ~= S.START_LEVEL and n ~= h.from and not n:find("ServerCheck", 1, true) and not n:find("Transition", 1, true)
    if not ((menu and waited >= 4 and h.same >= 3) or waited >= S.HOP_MAX) then return true end
    S.hop = nil
    pcall(function() UE.sub():MarkLoadedSlotAsContinue(S.ROYALE) end)
    local okO, errO = pcall(function() UE.gs():OpenLevel(FindFirstOf("PlayerController"), UE.fname(S.START_LEVEL), true, "") end)
    rawset(_G, "PBZ_TRAVEL_UNTIL", os.time() + 45)
    out("庞镇存档：主菜单（%s，等了 %d 秒）→ 开 %s 造空白新号：%s", tostring(n), waited, S.START_LEVEL, okO and "开始加载" or ("!! " .. tostring(errO)))
    if not okO then S.busy, S.pendingCreate = nil, false end
    return true
end

S.REAL_FALLBACK = 3
S.AUTOSAVES = { "AutoSave0", "AutoSave1", "AutoSave2" }
local SAVE_SUBSYSTEM = "/Script/ProjectPBZ.PBZSaveLoadSubsystem"
local SHUTDOWN_PROPERTY = "PBZMP_RoyaleRejectSave"
local registeredGuardProperty, guardExe, guardHooks = false, nil, {}

-- 30469174：这两处入口都先检查子系统的 0x27a，置位时直接拒绝，不把自动保存排到稍后执行。
-- 只对核对过的可执行文件注册未反射字段。验证 PE 时间戳、文件长度及两个入口对该字段的检查。
local function gameSupportsSaveGuard()
    local source = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
    local game = source:lower():find("/ue4ss/mods/", 1, true)
    local f = io.open(game and (source:sub(1, game) .. "PBZ.exe") or "PBZ.exe", "rb")
    if not f then return false end
    local function matches(offset, bytes)
        return f:seek("set", offset) == offset and f:read(#bytes) == bytes
    end
    local ok = f:seek("end") == 485600760
        and matches(0x88, "\x6D\x2F\x07\x6B")
        and matches(0x6B7F788, "\x80\xB9\x7A\x02\x00\x00\x00\x48\x8B\xD9\x74\x34")
        and matches(0x6B6CE52, "\x80\xB9\x7A\x02\x00\x00\x00\x49\x8B\xD8\x48\x8B\xF9\x74\x52")
    f:close()
    return ok
end

local function installSaveGuard()
    if type(RegisterHook) ~= "function" or type(RegisterCustomProperty) ~= "function"
        or type(StaticFindObject) ~= "function" or not (PropertyTypes and PropertyTypes.ByteProperty) then
        return false
    end
    if guardExe == nil then guardExe = gameSupportsSaveGuard() end
    if not guardExe then return false end
    if not registeredGuardProperty then
        registeredGuardProperty = pcall(RegisterCustomProperty, {
            Name = SHUTDOWN_PROPERTY, Type = PropertyTypes.ByteProperty,
            BelongsToClass = SAVE_SUBSYSTEM, OffsetInternal = 0x27a,
        })
        if not registeredGuardProperty then return false end
    end
    for _, name in ipairs({ "TrySave", "ForceSave" }) do
        if not guardHooks[name] then
            local path = SAVE_SUBSYSTEM .. ":" .. name
            local ok, fn = pcall(StaticFindObject, path)
            if ok and fn and fn:IsValid() then
                local frames = {}
                guardHooks[name] = pcall(RegisterHook, path, function(ctx, _, param)
                    frames[#frames + 1] = false
                    if not S.inRoyale() then return end
                    local args = param:get()
                    local slot = args.SaveSlotName
                    if type(slot) ~= "string" then slot = slot:ToString() end
                    if slot ~= "" and not slot:match("^AutoSave_?%d+$") then return end
                    local sub = ctx:get()
                    if sub[SHUTDOWN_PROPERTY] == 0 then
                        sub[SHUTDOWN_PROPERTY] = 1
                        frames[#frames] = true
                    end
                end, function(ctx)
                    if table.remove(frames) then ctx:get()[SHUTDOWN_PROPERTY] = 0 end
                end)
            end
        end
    end
    return guardHooks.TrySave and guardHooks.ForceSave
end

local function autoFingerprint()
    local items = {}
    for _, slot in ipairs(S.AUTOSAVES) do
        local ok, signature = pcall(function()
            local summary = UE.sub():GetSaveSlotSummary(slot)
            if summary.bValid == false then return "x" end
            local ticks, gt = tonumber(summary.DateTime.Ticks), tonumber(summary.GameTimeSeconds)
            if summary.bValid == true and ticks and gt then return string.format("%d:%d", ticks, gt) end
        end)
        if not ok or not signature then return nil end
        items[#items + 1] = signature
    end
    return table.concat(items, "|")
end

function S.realFromAutosave()
    if S.state ~= "real" then return false end      -- 切回还没完成（leaving）时自动存档可能还是庞镇角色
    local best, bestGt
    for _, slot in ipairs(S.AUTOSAVES) do
        local sum = S.summary(slot)
        if sum and sum.gt and (not bestGt or sum.gt > bestGt) then best, bestGt = slot, sum.gt end
    end
    if not best then out("!! 庞镇存档：当前进度存不进 %s，也找不到自动存档，没切换", S.REAL); return false end
    out("!! 庞镇存档：当前进度连着 %d 次存不进 %s（多半是交手中的战斗状态不让存），改用最新的自动存档 %s（游戏时长 %.0f）当真实进度",
        S.realFails or 0, S.REAL, best, bestGt)
    return S.copySlot(best, S.REAL)
end

-- 12-26 §561 玩家日志 + 存档：正在玩原版六十六天时，游戏不管 ForceSave 给的槽名，一律写进它自己的 NightmareRun0–2，照样返回 0（成功）。
-- PBZMP_Real 没有 → 切不进去；以前存过的更糟：读到旧的那份，打完切回错的进度。判据和游戏里一样：PBZGameSystem.NightmareSlotIndex 是 0–2。
-- 读不到当不是（照旧往下走）
function S.nightmare()
    if S.inRoyale() or not UE.game then return false end
    local okN, i = pcall(function() return tonumber(UE.game().NightmareSlotIndex) end)
    return okN and i ~= nil and i >= 0 and i <= 2
end
-- 这个存档现在不能上场：返回提示的标题、小字；能 = nil（三种玩法的 hooks.noReady）
function S.blocked()
    if not S.nightmare() then return nil end
    return T("六十六天存档不支持此玩法", "66 DAYS SAVES ARE NOT SUPPORTED"), T("请读取其他难度的存档后再准备", "Load a save from another difficulty first")
end

S.ROYALE_LEVELS = { PBZ_Pangzhen_WP = true, PBZ_Houjie_WP = true }      -- 庞镇存档只会存在这两张图
S.STAMP_TOL = 600      -- 庞镇存档比模组记下的新出多少秒以内照样认（12-01 用户"差距 10 分钟之类都可以接受"）
-- 12-23 登楼（mods/tower）：trial = { slot, level, pos = { level, X, Y, Z, yaw }, name, onLoaded } —— 和挑战模式同一条一次性流程
-- （不保存、不备份、不碰庞镇存档，中途退出下次进游戏自动读回真实进度），只是槽里写的不是新号，而是真实进度的一份拷贝，出生点改成 pos
function S.setChallenge(on, trial)
    S.challenge = on == true
    S.trial = S.challenge and type(trial) == "table" and trial or nil
    S.ROYALE = S.trial and S.trial.slot or S.challenge and S.CHALLENGE or S.ROYALE_MAIN
end
function S.enter(why, challenge, trial)
    if trial ~= nil then challenge = true end
    if S.busy then return false, T("正在切换存档", "Switching saves") end
    if S.state == "royale" then return false, T("已处于庞镇存档", "Already on the royale save") end
    local no = S.blocked()      -- 准备以后才换成六十六天存档的：这里还没动过任何存档，直接不切
    if no then return false, no end
    S.setChallenge(challenge, trial)
    -- 12-11 挑战模式：不读旧的，每次都拼一个全新角色写进 S.CHALLENGE；庞镇存档的核对 / 备份恢复全跳过
    local roy = (not S.challenge) and S.summary(S.ROYALE) or nil
    if S.forceNew then roy = nil end      -- 玩家选了"重置庞镇存档"：不读旧的，开一个新号（存好后覆盖旧槽）
    -- 12-03 用户"进去的存档不对"：PBZMP_Royale 从 12-02 17:49 双开那次起被写成了真实进度（扶摇之林、尘埃 9833 万、武器 25 / 饰品 66），
    -- 之后每局都拿真实角色进庞镇。查下来是切回时"存庞镇存档"后同一帧就读真实进度、游戏在后台晚 25 秒才写盘，写进去的已经是真实进度。
    -- 判据：庞镇存档只会存在庞镇主图 / 后街；比模组记下的旧出 STAMP_TOL 以上也不对（以前"旧的"一律当没落盘放行）。
    -- 坏了：先看兜底备份 PBZMP_RoyaleBak（S.step 里核对，存完真实进度再读盘），备份也不对才开新号
    local restore
    if roy and not S.forceNew and not S.challenge then
        local bad
        local base = STORY and STORY.GT_BASE
        if roy.level and roy.level ~= "" and not royaleLevel(roy.level) then
            bad = string.format("存在 %s（庞镇存档只会存在庞镇 / 后街）", tostring(roy.level))
        elseif base and S.stamp and S.stamp >= base and roy.gt and roy.gt < base then
            bad = string.format("游戏时长 %.1f 小时，不到庞镇号的 %d 小时起点（模组记下的是 %.1f 小时），是本体进度",
                roy.gt / 3600, math.floor(base / 3600), S.stamp / 3600)
        elseif S.stamp and roy.gt and S.stamp - roy.gt > S.STAMP_TOL then
            bad = string.format("游戏时长 %.0f 比模组记下的 %.0f 旧了 %.0f 秒", roy.gt, S.stamp, S.stamp - roy.gt)
        end
        if bad then
            out("!! 庞镇存档：%s %s，多半被别的进度盖了，先看兜底备份 %s", S.ROYALE, bad, S.BAK)
            roy, restore = nil, bad
        end
    end
    -- 12-01 实测：11-30 17:32 切回时游戏崩了，模组已经按内存里的摘要记下 216092，盘上那份还是上一次的 215826 → 今天被当成"改动过"拒了。
    -- 用户："验证没必要这么严谨，差距 10 分钟之类都可以接受，进去后 mod 记录的时间也同步一下"：
    -- 比记下的旧（那次存没落盘）照旧进；新出 S.STAMP_TOL 秒以内也进；进的时候把记下的时长改成盘上的。只有新出很多（在模组外面玩过）才拒
    if roy and S.stamp and roy.gt and math.abs(roy.gt - S.stamp) > 1 and roy.gt - S.stamp <= S.STAMP_TOL then
        out("庞镇存档：%s 的游戏时长 %.0f 和模组记下的 %.0f 差 %+.0f 秒（容差 %d 秒内，多半是上次存没落盘），照旧进、按盘上的记",
            S.ROYALE, roy.gt, S.stamp, roy.gt - S.stamp, S.STAMP_TOL)
        S.stamp = roy.gt
        writeState(S.state)
    end
    if roy and S.stamp and roy.gt and roy.gt - S.stamp > S.STAMP_TOL then
        S.refused = true
        out("!! 庞镇存档：%s 的游戏时长 %.0f 和模组记下的 %.0f 对不上（不是模组存的），不进", S.ROYALE, roy.gt, S.stamp)
        if o.notice then o.notice(T("庞镇存档已被改动", "ROYALE SAVE WAS MODIFIED"), T("非本玩法保存的进度，无法进入", "Progress not saved by this mode; entry refused"), 8.0) end
        return false, T("庞镇存档已被改动", "Royale save was modified")
    end
    local saved = S.saveTo(S.REAL)
    if saved then S.realSaved, S.realAt = os.time(), nil
    elseif S.realAt and os.time() - S.realAt <= S.REAL_FRESH then      -- 上一次切到一半放弃的
        out("庞镇存档：%d 秒前刚存过 %s，这次就用那份", os.time() - S.realAt, S.REAL)
        saved = true
    end
    if not saved then
        -- 11-30 实测：切回后马上又开一局，倒计时只有 3 秒，第一次存撞上"刚写完一份"被拒，开打后模组给自己挂了战斗状态（§261），
        -- 游戏在战斗状态下一直不让存（ForceSave 返回 1），每秒重试两分钟都没进庞镇存档。
        -- 连着 S.REAL_FALLBACK 次没存上：拿最新的自动存档当真实进度（state = real 时自动存档就是真实角色；对局里没有新进度可丢）
        S.realFails = (S.realFails or 0) + 1
        if S.realFails < S.REAL_FALLBACK or not S.realFromAutosave() then
            if S.trial then S.setChallenge(false) end
            return false, T("原进度保存失败，未切换", "Could not save your progress; not switched")
        end
    end
    S.realFails = nil
    -- 可见保险档、读庞镇存档放到下一秒起的 S.step（同一时刻连存两次第二次会被拒）
    -- 11-30 实测：存到 ManualSave9（玩家只有 1–6）返回 1、没存上——手动档只能按顺序往下存。挑第一个空着的；
    -- 记下来以后一直用同一个（只会覆盖模组自己的那个，不碰玩家自己的手动档）
    if not S.SAFETY then
        for i = 1, S.SAFETY_MAX do
            if not S.summary("ManualSave" .. i) then S.SAFETY = "ManualSave" .. i; break end
        end
    end
    if not S.SAFETY then out("!! 庞镇存档：手动档 1–%d 都占满了，没存可见的保险档", S.SAFETY_MAX) end
    S.autoBaseline = installSaveGuard() and autoFingerprint() or nil
    if not S.autoBaseline then out("!! 庞镇存档：当前运行环境未确认自动档保护，切回时仍按旧流程还原") end
    writeState("royale")
    S.busy, S.busyAt, S.entered = "enter", os.time(), true
    S.prep = { roy = roy ~= nil, why = why, tries = 0, restore = restore }
    if S.trial then out("庞镇存档：临时存档（%s），用真实进度的拷贝 %s，不保存", tostring(why), S.ROYALE)
    elseif S.challenge then out("庞镇存档：挑战模式（%s），这局用一次性的新角色 %s，不保存", tostring(why), S.CHALLENGE) end
    if o.notice then
        if S.trial then o.notice(tostring(S.trial.name or T("临时存档", "TEMPORARY SAVE")), T("已切换至临时存档 · 原进度已保存，结束后自动还原", "Temporary save; your progress is restored after"), 3.0)
        elseif S.challenge then o.notice(T("挑战模式：全新角色", "CHALLENGE: FRESH CHARACTER"), T("本角色不保留 · 原进度已保存，结束后自动还原", "Not saved; your progress is restored after"), 3.0)
        else o.notice(T("切换到庞镇存档", "SWITCHING TO ROYALE SAVE"), T("原进度已保存，本局结束后自动还原", "Your progress is saved and restored after the match"), 3.0) end
    end
    return true
end
-- 登楼的临时存档：真实进度原样拷一份，只改关卡和出生点
-- 12-28 实测：同一关再进一次，上一次留下的临时档出生点一模一样，只核对出生点会把旧档当成写好了（读出来是上次的装备）→ 每次带一个新记号
function S.newStamp()
    S.stampN = (S.stampN or 0) + 1
    return (string.format("t%d_%d_%d_%s", os.time(), math.floor(os.clock() * 1000), S.stampN, tostring({}):gsub("[^%w]", "")))
end
function S.writeTrialCopy(why)
    local tr, stamp = S.trial, S.newStamp()
    local okW, err = pcall(function()
        local str = STORY.trialCopyString(jsonOf(S.REAL), tr.pos, tr.mutate, stamp)
        local r = UE.sub():ReplaceSaveString({ SaveSlotName = S.ROYALE, bSaveAdvanced = false, bShowSaveTip = false, Reason = 4 }, nil, str)
        local rt
        pcall(function() rt = r.ResultType end)
        pcall(function() if rt == nil then rt = r:get().ResultType end end)
        if rt ~= nil and rt ~= 0 then error("ReplaceSaveString " .. tostring(rt), 0) end
        out("庞镇存档：真实进度拷进临时槽 %s（%s），出生点 %s（%.0f, %.0f, %.0f），%d 字节", S.ROYALE, tostring(why), tostring(tr.pos.level), tr.pos.X, tr.pos.Y, tr.pos.Z, #str)
    end)
    if not okW then
        if S.busyErr(err) then out("庞镇存档：存档系统正忙（上一次还在写盘），1 秒后再写临时槽")
        else out("!! 庞镇存档：临时槽没写成（%s）：%s", tostring(why), tostring(err)) end
    end
    return okW, stamp, tr.pos
end
-- 还没开始读档就放弃：人一直在真实存档里，状态改回去就行
function S.abortTrial(why)
    out("!! 庞镇存档：%s，不切换，还在原来的存档", tostring(why))
    S.prep, S.busy, S.pendingCreate, S.entered = nil, nil, false, false
    S.realAt = S.realSaved
    S.setChallenge(false)
    writeState("real")
    if o.notice then o.notice(T("未能切换至临时存档", "COULD NOT SWITCH"), T("仍处于原存档", "Still on your save"), 4.0) end
    return true
end
-- 进入的第二步（1 秒一次）：存可见保险档（没存上就再试，最多 5 次）→ 读庞镇存档 / 造空白新号
function S.step()
    local p = S.prep
    if not p then return false end
    p.tries = p.tries + 1
    if p.restore and not p.restoreDone then
        p.restoreDone = true
        local bk = S.diskInfo(S.BAK)
        local okB = bk and royaleLevel(bk.level) and bk.gt and (not S.bakGt or math.abs(bk.gt - S.bakGt) <= S.STAMP_TOL)
        if okB then
            p.roy, p.slot, p.level = true, S.BAK, bk.level
            S.stamp, S.clean = bk.gt, S.CLEAN_VER
            writeState(S.state)
            out("庞镇存档：从兜底备份 %s 恢复（%s，游戏时长 %.0f），这局结束存回 %s", S.BAK, tostring(bk.level), bk.gt, S.ROYALE)
            if o.notice then o.notice(T("庞镇存档已从备份恢复", "ROYALE SAVE RESTORED FROM BACKUP"), T("庞镇存档已被覆盖，沿用上次备份", "The royale save was overwritten; using the last backup"), 6.0) end
        else
            out("!! 庞镇存档：兜底备份 %s 也用不了（%s），这局开一个新号覆盖 %s",
                S.BAK, bk and string.format("关卡 %s、时长 %s、记下 %s", tostring(bk.level), tostring(bk.gt), tostring(S.bakGt)) or "没有 / 读不到", S.ROYALE)
            if o.notice then o.notice(T("庞镇存档已被覆盖", "ROYALE SAVE WAS OVERWRITTEN"), T("本局创建新角色，原进度不受影响", "Starting a fresh character; your real progress is untouched"), 6.0) end
            S.refused, S.stamp, S.clean, S.forceNew = nil, nil, nil, true
            writeState(S.state)
        end
    end
    -- 保险档：把 PBZMP_Real 原样复制过去（ForceSave 不能覆盖已有的手动档）；等存档系统空闲了再写，没写上下一秒再试（最多 S.SAFETY_TRIES 次）。
    -- 复制用的 LoadGame 会留下"待读"的数据：已有庞镇存档时紧接着 S.load 会再 LoadGame 庞镇存档，没事；
    -- 第一次造空白新号不 LoadGame，留着真实进度的待读数据会把它读进新号 → 这种情况等新号造好（S.afterLoad）再复制
    local json = not p.roy and S.NEW_FROM_JSON and STORY ~= nil and not p.jsonFailed
    if (p.roy or json) and S.SAFETY and not p.safetyDone then
        if not S.idle() or not S.copySlot(S.REAL, S.SAFETY) then
            if p.tries < S.SAFETY_TRIES then return true end
            out("!! 庞镇存档：可见保险档 %s 没写上，真实进度只在 %s", S.SAFETY, S.REAL)
        end
        p.safetyDone = true
        if not S.idle() and p.tries < S.SAFETY_TRIES then return true end      -- 等写完再读档
        if S.STORY and STORY then return true end      -- 剧情写回庞镇槽放到下一秒（同一时刻连写两份第二份会被拒）
    end
    -- 剧情 = 已完成：写回庞镇槽，没写上下一秒再试（最多 S.STORY_TRIES 次）；还是不行也照样读，只是这局剧情还会触发
    if p.roy and S.STORY and STORY and not p.storyDone then
        p.story = p.story or { slot = p.slot }
        if S.storyStep(p.story, "进入") == "wait" then return true end
        p.storyDone = true
    end
    if json and not p.newDone then
        p.new = p.new or {}
        local r = S.storyStep(p.new, S.trial and "临时存档" or "新号", S.trial and S.writeTrialCopy or S.writeNewCharacter)
        if r == "wait" then return true end
        p.newDone = true
        if S.trial and r == "fail" then return S.abortTrial("临时存档没写上") end
        if r == "fail" then
            p.jsonFailed, json = true, false
            out("!! 庞镇存档：直接拼新号没成，退回老办法（回主菜单开新游戏，多两次加载）")
        end
    end
    if S.trial and not json then return S.abortTrial("剧情模块读不到，拼不出临时存档") end
    S.prep = nil
    local okL
    if S.trial then
        okL = S.loadSlot(S.ROYALE, S.trial.level)
    elseif p.roy and p.slot then
        okL = S.loadSlot(p.slot, p.level)
    elseif p.roy then
        okL = S.load(S.ROYALE)
    elseif json then
        S.pendingCreate, S.createdByJson = true, true
        okL = S.loadSlot(S.ROYALE, STORY.NEW_LEVEL)
        if not okL then
            out("!! 庞镇存档：拼好的新号读不进来，退回老办法（回主菜单开新游戏）")
            S.createdByJson = nil
            okL = S.loadBlank()
        end
    else S.pendingCreate = true; okL = S.loadBlank() end
    if not okL then
        S.busy, S.pendingCreate, S.entered = nil, false, false
        S.setChallenge(false)
        writeState("real")
        if o.notice then o.notice(T("读庞镇存档失败", "Could not load the royale save"), T("仍处于原存档", "Still on your save"), 4.0) end
        return true
    end
    out("庞镇存档：进入（%s）；真实进度在 %s（隐藏）和 %s（读档菜单可见）", tostring(p.why), S.REAL, tostring(S.SAFETY))
    return true
end

-- 庞镇存档对不上被拒（S.refused）时，面板里可以选"重置庞镇存档"：下次开局开一个全新的号（旧的庞镇进度作废，真实进度不动）
function S.resetSave()
    if S.busy or S.inRoyale() then return false end
    S.setChallenge(false)
    S.refused, S.stamp, S.clean, S.forceNew = nil, nil, nil, true
    writeState(S.state)
    out("庞镇存档：玩家选了重置，下次开局开一个新号（旧的 %s 作废）", S.ROYALE)
    return true
end

function S.leave(why)
    if S.busy then return false, T("正在切换存档", "Switching saves") end
    if S.state ~= "royale" and S.state ~= "leaving" then return false, T("未处于庞镇存档", "Not on the royale save") end
    if not S.summary(S.REAL) then
        out("!! 庞镇存档：找不到真实进度 %s，没切换；请从读档菜单读 %s", S.REAL, tostring(S.SAFETY))
        if o.notice then o.notice(T("未找到存档备份", "Backup missing"), T("请从读档菜单载入最新的手动存档", "Load your newest manual save from the menu"), 8.0) end
        return false
    end
    -- 只有这次游戏里由模组切进来的才存（S.entered）；重进游戏时状态还是 royale = 上次没正常切回（崩溃 / 中途退出），
    -- 这时游戏读进来的不一定是庞镇角色，存了可能把真实进度写进庞镇存档 → 不存，直接读回真实进度（那局的进度不算）
    if S.challenge then
        out("庞镇存档：%s不保存，直接读回真实进度（%s）", S.trial and "临时存档" or "挑战模式", tostring(why))
    elseif S.entered and S.state == "royale" then
        local before = S.summary(S.ROYALE)
        local beforeGt = before and before.gt or S.stamp
        if not beforeGt then
            local disk = S.diskInfo(S.ROYALE)
            beforeGt = disk and disk.gt
        end
        local good = S.saveTo(S.ROYALE)
        -- 12-03：存庞镇存档是游戏后台写盘的。以前同一帧就读真实进度，12-02 17:49 双开时晚了 25 秒才写，写进去的是真实进度。
        -- 现在等盘上庞镇槽的游戏时长 = 刚存的（S.stamp）才读真实进度（S.leaveStep 每秒一次），顺带复制一份兜底备份
        S.entered = false
        S.busy, S.busyAt = "leave", os.time()
        S.lwait = { why = why, tries = 0, saved = good, beforeGt = beforeGt, hadSlot = before ~= nil }
        S.leaveStep()
        return true
    else
        out("庞镇存档：这次游戏里不是模组切进来的（上次没正常切回），不存当前进度，直接读回真实进度")
    end
    S.entered = false
    S.busy, S.busyAt = "leave", os.time()
    return S.leaveLoad(why)
end
-- 12-03 用户"直接关游戏会丢这一局"→ 对局中每隔一段时间把当前进度存进庞镇存档（ROY.saveTick 按时间调）。
-- 只在这次游戏里由模组切进来的（S.entered）、没在切换时存；不等落盘、不做兜底备份（读盘核对会换存档系统内存那份 JSON，对局中不碰）。
-- 游戏时长读得到新的就更新 stamp（下次进时的核对按它），没变就不动原来的 stamp。返回 存上没有, 返回码
function S.saveMid(why)
    if S.challenge then return false, "challenge" end      -- 12-11 挑战模式不存
    if S.busy or S.lwait or S.post or not S.entered or S.state ~= "royale" then return false, "busy" end
    local before = S.summary(S.ROYALE)
    local good, code = S.saveTo(S.ROYALE)
    if good then
        local sum = S.summary(S.ROYALE)
        local gt = sum and sum.gt
        if gt and gt ~= (before and before.gt) then S.stamp = gt; writeState(S.state) end
        out("庞镇存档：对局中存了一次（%s，游戏时长 %s）", tostring(why), tostring(gt))
    end
    return good, code
end
S.LEAVE_WAIT = 45      -- 超时后保留当前角色并重试，避免切回时丢掉庞镇进度
S.BAK_TRIES = 3
S.LEAVE_FIRST_CHECK = 2      -- 第几次（秒）开始读盘核对
-- 1 秒一次（ROY.saveTick）：等庞镇存档写进盘 → 复制兜底备份 → 读真实进度
function S.leaveStep()
    local w = S.lwait
    if not w then return false end
    w.tries = w.tries + 1
    if not w.saved and w.tries % 3 == 0 then
        w.saved = S.saveTo(S.ROYALE)
        if w.saved then return true end
    end
    -- 读盘核对用 JsonLoadFromDisk，会换掉存档系统内存那份 JSON；后台写盘还没开始时去换它可能影响写进去的内容 → 存完先等 1 秒再看
    if not w.landed and w.tries < S.LEAVE_FIRST_CHECK then return true end
    if not w.landed then
        local d, derr = S.diskInfo(S.ROYALE)
        if derr then derr = "读盘失败：" .. derr end
        -- ForceSave 返回后摘要可能还是旧值。用存档前的时长作基线，从盘上确认这一份有推进。
        if w.saved and d and royaleLevel(d.level) and
            ((w.beforeGt and d.gt > w.beforeGt) or (not w.beforeGt and not w.hadSlot)) then
            S.stamp, w.landed = d.gt, true
            writeState(S.state)
            out("庞镇存档：确认 %s 写进盘了（游戏时长 %.0f，%s，第 %d 次看）%s", S.ROYALE, d.gt, tostring(d.level), w.tries,
                (STORY and STORY.GT_BASE and d.gt < STORY.GT_BASE) and "；!! 时长没到 10000 小时起点（游戏没认改过的时长？）" or "")
        elseif w.tries < S.LEAVE_WAIT then
            if w.tries == 1 or w.tries % 5 == 0 then
                out("庞镇存档：等 %s 写进盘（盘上 %s / %s，原时长 %s）%s", S.ROYALE, tostring(d and d.gt), tostring(d and d.level), tostring(w.beforeGt), derr and ("；" .. derr) or "")
            end
            return true
        else
            out("!! 庞镇存档：等了 %d 秒仍未确认 %s 写盘（盘上 %s / %s，原时长 %s%s），保留当前进度并重试",
                w.tries, S.ROYALE, tostring(d and d.gt), tostring(d and d.level), tostring(w.beforeGt), derr and ("；" .. derr) or "")
            if o.notice and not w.warned then
                o.notice(T("正在保存里武林进度", "Still saving Hidden Wulin progress"), T("正在重试写入", "Retrying the save"), 5.0)
                w.warned = true
            end
            w.tries, w.saved = 0, S.saveTo(S.ROYALE)
            return true
        end
    end
    -- 兜底备份：写进盘的庞镇存档复制一份（存档系统忙就下一秒再试，最多 BAK_TRIES 次，不行就算了）
    w.bakTries = (w.bakTries or 0) + 1
    if S.copySlot(S.ROYALE, S.BAK) then
        S.bakGt = S.stamp
        writeState(S.state)
        out("庞镇存档：兜底备份 %s 更新了（游戏时长 %.0f）", S.BAK, S.bakGt)
    elseif w.bakTries < S.BAK_TRIES then
        return true
    else
        out("!! 庞镇存档：兜底备份 %s 试了 %d 次没写上，还是上一份", S.BAK, w.bakTries)
    end
    S.lwait = nil
    S.leaveLoad(w.why)
    return true
end
function S.leaveLoad(why)
    if not S.load(S.REAL) then S.busy = nil; return false, T("读回原存档失败", "Could not load your save") end
    local wasChal = S.challenge
    S.setChallenge(false)      -- 12-11：读回真实进度后槽名指回庞镇存档（自动档保护那段不分模式）
    writeState("leaving")      -- AutoSave0/1/2 换成真实角色以后（S.stepPost）才算 real
    out("庞镇存档：退出（%s），读回 %s%s", tostring(why), S.REAL, wasChal and "（挑战角色丢弃）" or "")
    if o.notice then o.notice(T("正在切回原存档", "BACK TO YOUR SAVE"), "", 3.0) end
    return true
end

-- 换图回来、角色出来后调一次（ROY.onMapLoad 之后的稳定点）
function S.afterLoad()
    local was = S.busy
    S.busy = nil
    if was == "leave" then
        if S.autoBaseline and S.autoBaseline == autoFingerprint() then
            S.autoBaseline = nil
            writeState("real")
            out("庞镇存档：三个本体自动档保持原样，切回完成")
        else
            S.post = { slots = S.AUTOSAVES, i = 1, tries = 0, final = "real" }
        end
    end
    if was == "enter" and not S.pendingCreate and not S.challenge and S.state == "royale" and (S.clean or 0) < S.CLEAN_VER then
        -- 旧逻辑建的庞镇存档（带着从真实进度继承的尘埃 / 书页）：清一次、存回去
        if S.resetResources() and S.saveTo(S.ROYALE) then
            S.clean = S.CLEAN_VER
            S.markStamp(nil)
            out("庞镇存档：旧的庞镇存档已清掉继承来的尘埃 / 书页")
        end
    end
    if S.pendingCreate and S.state == "royale" then
        S.pendingCreate = false
        -- 防老号混进来：空白新号只有黑伤（+ 木剑）。有别的主武器 = 读回的是真实进度，不存进庞镇存档、读回真实进度、拒绝这次开局
        -- （尘埃不能当判据：11-29 真正的空白新号也带着账号的 9800 万尘埃）
        local extra = S.extraWeapons()
        if #extra > 0 then
            out("!! 庞镇存档：造出来的不是空白新号（有 %d 把别的主武器：%s），不存进 %s，读回真实进度", #extra, table.concat(extra, ","), S.ROYALE)
            S.refused, S.entered = true, false
            if o.notice then o.notice(T("未能创建新角色", "COULD NOT CREATE A NEW CHARACTER"), T("已切回原存档", "Back to your save"), 6.0) end
            S.leave("新号不是空白")
            return "refused"
        end
        local byJson = S.createdByJson
        S.createdByJson = nil
        if S.challenge then
            -- 12-11 挑战模式：庞镇存档的清理标记 / stamp / 重置标记都不碰；直接拼的不用再存，老办法造的存一次给剧情重读用
            S.resetResources()
            if not byJson then S.saveTo(S.ROYALE) end
            out("庞镇存档：挑战模式的新角色建好了（%s，不保存）%s", S.ROYALE, byJson and "（直接拼的，剧情已完成）" or "")
        else
            if S.resetResources() then S.clean = S.CLEAN_VER end
            if S.saveTo(S.ROYALE) then S.forceNew = nil end
            S.markStamp(nil)
            out("庞镇存档：空白新号已存进 %s，以后进庞镇接着用%s", S.ROYALE, byJson and "（直接拼的，剧情已完成，只加载了 1 次）" or "")
        end
        if not byJson then
            -- 老办法造的：保险档排队写（等存档系统空闲），写完把待读数据指回庞镇存档（别让之后的传送读到真实进度）
            if S.SAFETY then S.post = { slots = { S.SAFETY }, i = 1, tries = 0 } end
            -- 剧情状态还是全新的：等存档写完（和保险档写完）再把真实进度的剧情拷进去、重读一次（S.stepStory）
            if S.STORY and STORY then S.storyReload = { at = os.time() + S.STORY_WAIT, tries = 0 } end
        end
    end
    return was
end

-- 新号建好后（1 秒一次，在 S.stepPost 之后）：剧情设成已完成 → 重读庞镇存档让它生效（只有第一次造号时多一次加载）
S.STORY_WAIT = 3
function S.stepStory()
    local r = S.storyReload
    if not r then return false end
    if S.state ~= "royale" then S.storyReload = nil; return false end
    if os.time() < r.at or S.busy or S.post or S.prep or S.hop then return true end
    local res = S.storyStep(r, "新号建好")
    if res == "wait" then r.at = os.time() + 1; return true end
    S.storyReload = nil
    if res == "fail" then
        out("!! 庞镇存档：新号的剧情没设上，这局剧情还会触发；下次进庞镇再试")
        return true
    end
    S.busy, S.busyAt = "enter", os.time()
    if not S.load(S.ROYALE) then
        S.busy = nil
        out("!! 庞镇存档：剧情已写进 %s，但重读没开始；下次进庞镇生效", S.ROYALE)
        return true
    end
    out("庞镇存档：新号重读一次，让剧情状态生效")
    return true
end

-- 切回后（1 秒一次）：把真实角色依次存进 AutoSave0/1/2（存档系统忙就下一秒再试，同一个最多 5 次），都存好了状态才是 real
function S.stepPost()
    local p = S.post
    if not p then return false end
    -- 真实进度在庞镇期间没变（PBZMP_Real 就是它），把 PBZMP_Real 依次复制进三个自动存档：存档系统空闲才写、每秒一份，没写上再试
    local slot = p.slots[p.i]
    if slot then
        p.tries = p.tries + 1
        local good = S.idle() and S.copySlot(S.REAL, slot)
        if good or p.tries >= S.POST_TRIES then
            if not good then out("!! 庞镇存档：%s 试了 %d 次没写上", slot, p.tries) end
            p.i, p.tries = p.i + 1, 0
        end
        if p.slots[p.i] then return true end
    end
    S.post = nil
    if p.repoint then pcall(function() UE.sub():LoadGame(p.repoint, {}) end) end
    if p.final then
        writeState(p.final)
        out("庞镇存档：自动存档已换成真实进度，切回完成")
    else
        out("庞镇存档：保险档 %s 写好了", tostring(p.slots[1]))
    end
    return true
end
-- 进游戏时：上次在庞镇存档里退出 / 崩溃了，自动读回真实进度（不在对局里才做）
function S.recover(inMatch)
    if S.state ~= "royale" or S.busy or inMatch then return false end
    out("庞镇存档：上次在庞镇存档里退出了游戏，读回真实进度")
    return S.leave("进游戏时补切回")
end

if S.inRoyale() then installSaveGuard() end
return S
end
