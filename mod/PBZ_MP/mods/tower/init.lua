-- mods\tower\init.lua —— 登楼（类似鬼泣的血宫；docs/TOWER.md）：往多人房加玩法 "tower"（挑战 / Boss Rush / 自定义，单人 / 双人合作）
-- 借里武林（mods\royale）的存档切换、刷怪引擎、三档名单，所以 manifest needs=royale。
--   pbz_tower_rules  每层刷什么 / 成长 / 加时（要调数值改这里）
--   pbz_tower_body   我自己的等级 / 属性 / 药 / 三选一，临时存档怎么改
--   pbz_tower_mobs   怪：生成、血量、双人同步
--   pbz_tower        流程、消息、屏幕、面板
--   pbz_tower_pick   Boss 后三选一的窗口
--   pbz_tower_maps   自定义关卡：本地关卡、线上列表 / 下载 / 上传、编辑器
--   pbz_tower_test   场地测试（系统设置 → 已装的玩法 → 登楼 → 场地测试；开发用）
-- 同意项：数据只在房间里传，跟着多人房（mp）；上排行榜、上传 / 下载关卡跟着武林盟主（ranked）那一项
local M = ...
local MPS = M.use("multi")
if not (MPS and MPS.addMode) then error("多人 mod 没有提供 multi.addMode（版本对不上？）") end
local ROY = M.use("royale")
if not (ROY and ROY.SAVE and ROY.engineOf) then error("里武林没有提供存档 / 引擎接口（版本对不上？）") end
local function part(name)
    local mk = M.require(name)
    if type(mk) ~= "function" then error(name .. ".lua 没有返回构造函数") end
    return mk
end
-- 名单用里武林那三档（里武林的模块在 package.preload 里登记过）
local TIER = require("pbz_royale_tier")(require("pbz_royale_tiers"))
local mkTower, mkBody, mkMobs, R = part("pbz_tower"), part("pbz_tower_body"), part("pbz_tower_mobs"), part("pbz_tower_rules")(TIER)

local TT, CTX, MPB
local TW = MPS.addMode({ name = "tower", make = function(ctx, mp)
    CTX, MPB = ctx, mp
    TT = part("pbz_tower_test")({ ROY = ROY, G = ctx.G, TIER = TIER, T = ctx.T, out = ctx.out, notice = ctx.notice, now = function() return os.clock() end })
    return mkTower(ctx, mp, { ROY = ROY, TIER = TIER, R = R, mkBody = mkBody, mkMobs = mkMobs })
end })
TW.TT, TW.TIER, TW.mkMobs, TW.R = TT, TIER, mkMobs, R      -- 本地双人（mods/couch）、横版（mods/side）小样借场地测试的临时存档、刷怪和名单
M.provide("tower", TW)

local UIS = M.use("ui")
if UIS and UIS.addRoomTag then UIS.addRoomTag("tower", "[登楼]", "[TOWER]") end
if UIS and UIS.addPage then
    local rules = UIS.addPage({ id = "rules", title = "登楼规则", titleEn = "TOWER RULES", room = true, back = "main",
                                build = function(items) TW.rulesItems(items) end }, M.name)
    if rules and UIS.go then TW.openRules = function() UIS.go(rules) end end
    local binds = UIS.addPage({ id = "binds", title = "登楼 · 束缚", titleEn = "TOWER VOWS", room = true, back = "main",
                                draw = function(U) TW.bindDraw(U) end, build = function(items) TW.bindItems(items) end }, M.name)
    if binds and UIS.go then TW.openBinds, TW.closeBinds = function() UIS.go(binds) end, function() UIS.go("main") end end
    -- 自定义关卡（图形界面里自己画；旧文字面板只能看说明）
    if UIS.go and UIS.ask and UIS.host and CTX and CTX.mpFile then
        local function room() local mp = MPB; return mp.inMp and mp.inMp() == true end
        local MAPS = part("pbz_tower_maps")({ R = R, TW = TW, T = CTX.T, now = function() return os.time() + 0.0 end, out = CTX.out, dir = (CTX.mpFile:gsub("mp%.txt$", "")),
            rk = function() return ROY.rankedSvc and ROY.rankedSvc() end, ui = UIS, inRoom = room,
            canSet = function() return room() and MPB.isHost() and ((MPB.rule or {}).st or "idle") == "idle" end,
            nameOf = function(rec, name) return CTX.T(name, (ROY.dispName and ROY.dispName(name)) or name) end })
        local okL, errL = pcall(MAPS.load)
        if not okL then M.log("!! 登楼：本地关卡读不出来：%s", tostring(errL)) end
        MAPS.pageId = UIS.addPage({ id = "maps", title = "登楼 · 自定义关卡", titleEn = "TOWER LEVELS", room = true, back = "main", tab = "play",
                                    draw = function(U) MAPS.draw(U) end,
                                    build = function(items, T) items[#items + 1] = { label = T("图形面板未能载入，请重启游戏", "THE GRAPHIC PANEL FAILED TO LOAD. RESTART THE GAME") } end }, M.name)
        if MAPS.pageId then TW.openMaps = function() MAPS.open(room() and "local" or nil) end; TW.MAPS = MAPS end
    end
    -- Boss 后三选一的窗口（鼠标 / 手柄）；基础包太旧没有 open = 只有文字和 1 / 2 / 3
    if UIS.open and UIS.close and UIS.shown and CTX then
        local PK = part("pbz_tower_pick")({ TW = TW, R = R, T = CTX.T, ui = UIS, now = os.clock, clock = CTX.now, me = function() return MPB.myPid and MPB.myPid() or 0 end })
        PK.id = UIS.addPage({ id = "pick", title = "选一项强化", titleEn = "CHOOSE AN UPGRADE", room = true, back = "main",
                              card = function(U) PK.card(U) end, build = function(items) PK.items(items) end }, M.name)
        if PK.id then TW.PICK = PK end
        if PK.id and M.on then      -- 手柄轮盘「左」：收起了再打开
            M.on("pad.left", function(act)
                if not PK.pending() then return nil end
                if act then PK.ask() end
                return { "选强化", "Upgrades" }
            end)
        end
    end
    -- 场地测试是开发用的：和房间里的测试按钮一样，net/tower_test_on.txt 在才有（启动时看一次），发出去的包里没有
    if TW.testOn() then UIS.addPage({ id = "test", title = "场地测试", titleEn = "ARENA TEST", build = function(items, T) TT.items(items, T) end }, M.name) end
end
-- 三选一：1 / 2 / 3（平时是切武器，那时场上没怪，按了也不碍事）；面板里也能点
if M.keys and M.keys.bind and Key then
    for i, k in ipairs({ Key.ONE, Key.TWO, Key.THREE }) do
        local ok, err = pcall(M.keys.bind, k, function() TW.pick(i, "按键") end, "登楼：三选一 " .. i)
        if not ok then M.log("!! 登楼：%d 键没绑上（%s），只能在面板里选", i, tostring(err)) end
    end
end
local loop = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop)
local function every(sec, name, fn)
    if not (loop and loop.paced) then M.log("!! 登楼：没有 loop.paced，%s 不会跑", name); return end
    local failed = 0
    loop.paced(sec, function()
        local ok, err = pcall(fn)
        if ok then failed = 0
        else
            failed = failed + 1
            if failed <= 5 then M.log("!! 登楼（%s）：%s", name, tostring(err)) end
        end
    end, function() return true end)
end
every(1.0, "存档", TW.tick)
every(TT.STEP_SEC, "场地测试", TT.step)
if TW.PICK then every(0.1, "三选一窗口", TW.PICK.step) end
if TW.MAPS then every(0.3, "自定义关卡", TW.MAPS.step) end
M.log("登楼已接上（多人玩法扩展 tower：@duel:tw|1 控制消息）")
