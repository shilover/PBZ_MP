-- mods\royale\init.lua —— 庞镇生存 mod（往多人 mod 上加的玩法；docs/ROYALE.md、docs/ROYALE_HANDOVER.md）。
-- 自己构造、自己登记：经多人 mod 的服务 multi.addMode 加一个玩法 "royale"（pbz_multi.lua 开头 MODEX 的通用钩子），
-- 多人模块 / 基础联机包 / 游戏适配层都不认识庞镇。停用（删 on.txt）或删掉本目录后，多人房照旧只有淘汰 / 积分 / 对决。
-- 依赖：manifest needs=multi（没装 / 没启用多人时 4net 不加载本 mod，"已装的玩法"页写原因）。
-- 用到的服务：multi（addMode）、ui（同意项 / 房间列表标签）。游戏原生接口经适配层的通用接口包 G.nativeEnv，
-- 庞镇自己的引擎适配在本目录 pbz_royale_engine.lua。
-- manifest 的 localstore=1：联机程序只在有启用的 mod 声明它时才算本机存档身份（session.txt 的 localstore=，不上网）。
local M = ...
local MPS = M.use("multi")
if not (MPS and MPS.addMode) then error("多人 mod 没有提供 multi.addMode（版本对不上？）") end

-- 本目录的模块只经 M.require 载入（不进 package.path）；庞镇模块之间互相 require 用的名字在这里登记
for _, name in ipairs({ "pbz_royale_data", "pbz_royale_journal", "pbz_royale_engine", "pbz_royale_transfer", "pbz_royale_boss", "pbz_royale_kit", "pbz_royale_chest", "pbz_royale_points", "pbz_royale_mobsync", "pbz_royale_teams", "pbz_royale_story", "pbz_royale_save", "pbz_royale_tier", "pbz_royale_tiers", "pbz_royale_names_en", "pbz_royale_corpse", "pbz_royale" }) do
    local moduleName = name
    package.preload[moduleName] = function() return M.require(moduleName) end
end
local mk = M.require("pbz_royale")
if type(mk) ~= "function" then error("pbz_royale.lua 没有返回构造函数") end

-- 同意项 royale（归本 mod：没装 / 停用就不问、不进隐私说明）。withMp：开 / 进多人房时和 mp 一起问
-- 12-22：ver 4，击败那句按"倒下留遗物"改写
-- 12-01：v2 写的是"临时换木剑、不写进存档"，现在是单独的庞镇存档，按实际改写（ver 3，会重新问一次）
local ROYALE_TEXT = {
    royale = { ver = 4,
        zh = { "装了里武林玩法时，多人房里开这个玩法：会先存好你的真实进度，切换到单独的庞镇存档（新角色）来打，结束后切回；庞镇存档里拿到的材料 / 装备只留在庞镇存档，不进你的真实进度。挑战 / 六十六天里倒下时，身上装着的兵器 / 饰品 / 药会掉在原地，编号发给房里的玩家，谁都可以捡走，被捡走就没了（只影响里武林的存档）；收集模式里被其他玩家击败时，你身上装着的兵器编号会发给对方（他得到一份，你不损失）；分数、Boss 的位置、血量和出招也会在房里同步。",
               "为了能在断线 / 崩溃后对账，转移记录写在本机联机目录的日志文件里（mp.txt.royale-journal.0 / .1）；联机程序会按存档目录名（不读存档内容）算一串本机存档身份，只写进本机的 session.txt，不发给任何人。" },
        en = { "With Hidden Wulin installed, in a multiplayer room running this mode: your real progress is saved first and you play on a separate Royale save (a new character), switching back afterwards; items found there stay in the Royale save and never enter your real progress. In Challenge / 66 Days, when you fall the weapons / accessories / potions you have equipped are dropped on the spot and their ids sent to the room; anyone can take them, and what is taken is gone (Royale save only); in Collect mode the ids of your equipped weapons are sent to the player who defeats you (they get a copy, you keep yours); scores, Boss positions, health and moves are also synced in the room.",
               "To reconcile after a disconnect / crash, transfer records are kept in a journal in your local net folder (mp.txt.royale-journal.0 / .1); the lobby program derives a local save identity from the save folder name (save contents are not read), writes it only to your local session.txt and never sends it to anyone." } },
}
local ROYALE_PRIVACY_TITLE = { royale = { "里武林", "Hidden Wulin" } }
local UIS = M.use("ui")
if UIS and UIS.addConsent then UIS.addConsent({ key = "royale", title = ROYALE_PRIVACY_TITLE.royale, text = ROYALE_TEXT.royale, withMp = true }, M.name) end
if UIS and UIS.addRoomTag then UIS.addRoomTag("royale", "[生存]", "[ROYALE]") end

local ROY = MPS.addMode({ name = "royale", make = mk })
M.provide("royale", ROY)
-- 12-11 挑战排行榜在排位 mod 里（局外、所有人可看）：排位 mod 没装 / 没启用 = nil，挑战照常打、只是不交战绩
ROY.rankedSvc = function() local ok, r = pcall(M.use, "ranked"); return ok and type(r) == "table" and r or nil end
-- 12-02 庞镇生存页（人人可用：规则说明 / 脱困 / 庞镇存档）：房间面板里"庞镇生存…"进来（ROY.tools），返回首页
local toolsPage
if UIS and UIS.addPage and UIS.go and ROY.toolsItems then
    toolsPage = UIS.addPage({ id = "tools", title = "里武林", titleEn = "HIDDEN WULIN", room = true, back = "main",
                              build = function(items, T) ROY.toolsItems(items, T) end }, M.name)
    if toolsPage then ROY.openTools = function() UIS.go(toolsPage) end; ROY.toolsPageId = toolsPage end
end
-- 12-01 规则说明页（像武林盟主的规则说明）：庞镇生存页第一行进来，返回回到庞镇生存页
if UIS and UIS.addPage and UIS.go and ROY.rulesItems then
    local rulesPage = UIS.addPage({ id = "rules", title = "里武林规则", titleEn = "HIDDEN WULIN RULES", room = true,
                                    back = toolsPage or "main",
                                    build = function(items, T) ROY.rulesItems(items, T) end }, M.name)
    if rulesPage then ROY.openRules = function() UIS.go(rulesPage) end end
end

-- 11-29 用户：两个快捷键分别记角色当前坐标（额外生成小怪 / Boss 用），写到 net\royale_points.txt。
-- F3 / F4 / F5（传送点）/ F6（边界）/ F7（雾墙）/ F8（传送点换特效）/ F12（传送特效朝向 +90 度）——基础包的 F6 移除替身、F7 录制、F8 回放、F12 造替身已撤：F1 F2 F9 已被基础包占，F10 UE4SS 控制台，F11 游戏全屏；F3–F5 原来让给 Phantom Pact（现已停用）
-- F5–F7 按下当场生效（ROY.devMark）；不在庞镇对局时的传送 / 边界检查靠下面这个小循环，第一次按 F5–F7 才启动
local devLoopOn = false
ROY.devLoop = function()
    if devLoopOn then return end
    local loop = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop)
    if not (loop and loop.paced) then M.log("!! 开发预览：没有 loop.paced，传送点 / 边界只能在对局里生效"); return end
    devLoopOn = true
    local how = loop.paced(0.1, function() local ok, err = pcall(ROY.devStep); if not ok then M.log("!! 开发预览：%s", tostring(err)) end end,
        function() return true end)
    M.log("开发预览循环已启动（%s）", tostring(how))
end
-- 每帧跑一个小函数直到它返回 true（传送特效精确定格用，只跑生成后约 1 秒）
ROY.frameRun = function(fn)
    local loop = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop)
    if not (loop and loop.frame) then return false end
    return loop.frame(function()
        local ok, done = pcall(fn)
        if not ok then M.log("!! 每帧小函数出错：%s", tostring(done)); return true end
        return done == true
    end)
end
-- 12-01 用户：卡地形时传送到最近的铃铛（不是开发工具，一直绑着）
if M.keys and M.keys.bind and Key and Key.NUM_NINE and ROY.unstuck then
    M.keys.bind(Key.NUM_NINE, function() ROY.unstuck("小键盘 9") end, "庞镇：脱困（恢复操作 + 传送到最近的铃铛）")
end
-- 12-24 手柄轮盘「左」：对局里 = 脱困。act = false 只问有没有、叫什么（{ 中文, 英文 }）；true = 做
if M.on and ROY.unstuck and ROY.fighting then
    M.on("pad.left", function(act)
        if not (ROY.active and ROY.active() and ROY.fighting()) then return nil end
        if act then ROY.unstuck("手柄") end
        return { "脱困", "Unstuck" }
    end)
end
-- 12-17 测试掉落键：只在启动时有 royale_testdrop_on.txt 才绑（F3 精英 / F4 宝箱 / F5 Boss / F6 湮灭 Boss），开发工具开着时让给开发键
if not ROY.DEV_TOOLS and ROY.testDropOn and ROY.testDropOn() and M.keys and M.keys.bind and Key then
    M.keys.bind(Key.F3, function() ROY.testDrop("elite", "F3") end, "庞镇：测试掉落 精英")
    M.keys.bind(Key.F4, function() ROY.testDrop("chest", "F4") end, "庞镇：测试掉落 宝箱")
    M.keys.bind(Key.F5, function() ROY.testDrop("boss", "F5") end, "庞镇：测试掉落 Boss")
    M.keys.bind(Key.F6, function() ROY.testDrop("final", "F6") end, "庞镇：测试掉落 湮灭 Boss")
    M.log("测试掉落键已绑：F3 精英 / F4 宝箱 / F5 Boss / F6 湮灭 Boss")
end
-- ROY.DEV_TOOLS（pbz_royale.lua，默认关）：开了才绑下面这些开发键、开开发循环（刷怪点光柱靠它跑）
if ROY.DEV_TOOLS and M.keys and M.keys.bind and Key and ROY.markPoint then
    M.keys.bind(Key.F3, function() ROY.markPoint("mob") end, "庞镇：记小怪坐标")
    M.keys.bind(Key.F4, function() ROY.markPoint("boss") end, "庞镇：记 Boss 坐标")
    M.keys.bind(Key.F5, function() ROY.devMark("tp") end, "庞镇：传送点（两下一对，当场生效）")
    M.keys.bind(Key.F6, function() ROY.devMark("wall") end, "庞镇：边界点（回到第一个点再按 = 闭合）")
    M.keys.bind(Key.F7, function() ROY.devMark("fog") end, "庞镇：雾墙（两下一段，当场生成）")
    M.keys.bind(Key.F8, function() ROY.nextPortalFx() end, "庞镇：传送点换特效")
    M.keys.bind(Key.F12, function() ROY.nextPortalFace() end, "庞镇：传送特效朝向 +90 度")
end
if ROY.DEV_TOOLS then ROY.devLoop() end
-- 庞镇专属存档收尾 / 补切回（ROY.saveTick，1 秒一次）
do
    local loop = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop)
    if loop and loop.paced and ROY.saveTick then
        loop.paced(1.0, function() local ok, err = pcall(ROY.saveTick); if not ok then M.log("!! 庞镇存档：%s", tostring(err)) end end, function() return true end)
    end
end
M.log("庞镇生存已接上（多人玩法扩展 royale：mpx / mry / pidepoch / @duel:ry|3 控制消息）")
M.log("开发工具（F3–F8 / F12、刷怪点光柱）：%s", ROY.DEV_TOOLS and "开" or "关")
