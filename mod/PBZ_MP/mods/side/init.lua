-- mods\side\init.lua —— 横版过关（分支 exp/side-scroll，docs/SIDE_SCROLL.md）。借登楼的场地测试：临时存档、刷怪、清场都是那边的。
-- 入口：系统设置 → 已装的玩法 → 横版过关 → 横版过关。停用（删 on.txt）后登楼照旧。
local M = ...
local TW, P, UIS = M.use("tower"), M.use("pvp"), M.use("ui")
if not (TW and TW.TT and TW.TT.spawnAt and TW.TIER) then error("登楼没有提供场地测试（版本对不上？）") end
if not (P and P.G and P.ST and UIS and UIS.addPage and LOOP) then error("基础联机包没有提供需要的接口（版本对不上？）") end
local G, ctx = P.G, P.multiCtx()
local CAM, LEVELS, LANES = M.require("pbz_side_cam")(), M.require("pbz_side_levels")(M.require("pbz_side_maps")), M.require("pbz_side_lanes")
for k, v in pairs(M.require("pbz_side_lanes2")) do LANES[k] = v end
LEVELS.placeLetters(LANES)
local ROY = M.use("royale")
if not (ROY and ROY.grantLocal and ROY.itemName) then error("里武林没有提供发放接口（版本对不上？）") end
local SD
local SAVE = M.require("pbz_side_save")({ NAMES = M.require("pbz_side_names"), G = G, ROY = ROY, STORY = require("pbz_royale_story"), T = UIS.T, out = P.out, clock = os.clock,
    path = tostring(ctx.mpFile or ""):gsub("[/\\]mp%.txt$", "") .. "/side_save.txt", inSide = function() return SD and SD.char and TW.TT.ready() end })
SAVE.load()
SD = M.require("pbz_side")({
    SAVE = SAVE, LOOT = M.require("pbz_side_loot"), ROY = ROY, G = G, ST = P.ST, TT = TW.TT, TIER = TW.TIER, CAM = CAM, LEVELS = LEVELS, LANES = LANES, T = UIS.T, out = P.out, notice = ctx.notice, clock = os.clock, loop = LOOP.start,
    matchOn = function() local mp = P.multi and P.multi(); return mp and mp.soloDue and mp.soloDue() == true end,      -- 房间里的对局已经开始
})
-- 双人合作（多人房的玩法 side）
local MPS, CO = M.use("multi"), nil
if MPS and MPS.addMode and TW.mkMobs then
    CO = MPS.addMode({ name = "side", make = function(cx, mp)
        return M.require("pbz_side_coop")(cx, mp, { ROY = ROY, TIER = TW.TIER, TT = TW.TT, mkMobs = TW.mkMobs, R = TW.R, LEVELS = LEVELS, CAM = CAM })
    end })
    CO.bind(SD, SAVE)
    if UIS.addRoomTag then UIS.addRoomTag("side", "[横版]", "[SIDE]") end
    FORNET.loop.paced(1.0, function() local ok, e = pcall(CO.tick); if not ok then M.log("!! 横版联机：%s", tostring(e)) end end, function() return true end)
end
-- 选关页 = 路线图（图形界面自己画）；旧的按行列的页还在，放收集一览和其余设置
local MAP = M.require("pbz_side_map")({ SD = SD, P = SAVE, LEVELS = LEVELS, CO = CO, ui = UIS, T = UIS.T })
MAP.back = "modinfo:" .. tostring(M.name)
local mapPage = UIS.addPage({ id = "map", title = "横版过关", titleEn = "SIDE-SCROLLER", tab = "play", back = function() MAP.goBack() end, draw = function(U) MAP.draw(U) end, build = function(items, T) SD.items(items, T) end }, M.name)
MAP.mapPage = mapPage
MAP.listPage = UIS.addPage({ id = "side", title = "横版过关 · 设置", titleEn = "SIDE-SCROLLER: OPTIONS", back = function() MAP.listBack() end, build = function(items, T) SD.items(items, T, true) end }, M.name)
if CO and UIS.go then CO.openMap = function() MAP.sel, MAP.solo, MAP.book = CO.cfg.lv, nil, nil; UIS.go(mapPage) end
    CO.openSolo = function() MAP.backTo, MAP.solo, MAP.book = "main", true, nil; UIS.go(mapPage) end      -- 开房页「快速 · 单人」、房间页「等人时玩」。solo = 自己玩，不是给横版房选关
end
SD.MAP, SD.CO, SD.P = MAP, CO, SAVE
SD.hideUi = UIS.hide
if type(RegisterLoadMapPreHook) == "function" then
    pcall(RegisterLoadMapPreHook, function() local ok, e = pcall(SD.onMapPre); if not ok then M.log("!! 横版：换图前收尾出错 %s", tostring(e)) end end)
end
-- 开发测试入口（net/side_test_on.txt 在才有）
local dir = tostring(ctx.mpFile or ""):gsub("[/\\]mp%.txt$", "")
local f = io.open(dir .. "/side_test_on.txt", "r")
if f then
    f:close()
    local X = M.require("pbz_side_test")({ SD = SD, TT = TW.TT, CAM = CAM, G = G, out = P.out, dir = dir, UIS = UIS, mapPage = mapPage })
    SD.bot, SD.dev = X.botFrame, true
    FORNET.loop.paced(1.0, function() local ok, e = pcall(X.step); if not ok then M.log("!! 横版测试：%s", tostring(e)) end end, function() return true end)
    M.log("横版测试入口开着：%s/side_cmd.txt", dir)
end
M.provide("side", SD)
