-- mods\chess\init.lua —— 自走棋（docs/AUTOCHESS.md）：单人对两个电脑，或多人房 1–4 人、空位电脑补。借登楼的场地测试：临时存档、场地都是那边的。
-- 默认停用、不进包。入口：「对战」页横版过关后面那张卡；系统设置 → 已装的玩法 → 自走棋 也能进
--   pbz_chess_rules 数值和纯计算 / pbz_chess_stage 碰游戏的 / pbz_chess 一局的流程 / pbz_chess_ui 界面 / pbz_chess_net 联机 / pbz_chess_trio* 三阵对决（_run 流程、_ui 界面、_net 联机，pbz_chess_scout 侦察技能）/ pbz_chess_test 进游戏验证 / pbz_chess_units 48 只棋子 / pbz_chess_skill 气和绝技 / pbz_chess_book 解锁和编队
local M = ...
local TW, P, UIS, ROY = M.use("tower"), M.use("pvp"), M.use("ui"), M.use("royale")
if not (TW and TW.TT and TW.TT.ARENA and TW.TT.enter) then error("登楼没有提供场地测试（版本对不上？）") end
if not (ROY and ROY.engineOf and ROY.SAVE) then error("里武林没有提供刷怪接口（版本对不上？）") end
if not (P and P.G and P.G.camCreate and P.G.attrModSet and P.ST and UIS and UIS.addPage and UIS.open and LOOP) then error("基础联机包没有提供需要的接口（版本对不上？）") end
local G, TT, T, ctx = P.G, TW.TT, UIS.T, P.multiCtx()
if not ctx.selfHide then error("基础联机包太旧（没有 selfHide）") end
local clock = os.clock
local R = M.require("pbz_chess_rules")(M.require("pbz_chess_units"))
local Q = M.require("pbz_chess_trio")(R)      -- 三阵对决（docs/AUTOCHESS_SCOUT.md）
local SC = M.require("pbz_chess_scout")(R, Q)
local V, X
local mpDir = tostring(ctx.mpFile or ""):gsub("[/\\]mp%.txt$", "")
local BOOK = mpDir .. "/chess_book.txt"
local B = M.require("pbz_chess_book")({ R = R, SC = SC, out = P.out, today = function() return os.date("%Y-%m-%d") end,
    read = function() local f = io.open(BOOK, "r"); if not f then return nil end local s = f:read("a"); f:close(); return s end,
    write = function(s) local f = assert(io.open(BOOK, "w")); f:write(s); f:close() end })
local ST = M.require("pbz_chess_stage")({ skill = M.require("pbz_chess_skill"), sync = M.require("pbz_chess_sync"), bug = M.require("pbz_chess_bug"), G = G, ROY = ROY, TT = TT, R = R, T = T, out = P.out, clock = clock, selfHide = ctx.selfHide, loop = LOOP.start, covered = function() return V ~= nil and V.covered() end })
local D = M.require("pbz_chess_trio_run")({ Q = Q, SC = SC, R = R, ST = ST, T = T, out = P.out, clock = clock, book = B, say = function(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end })
local C = M.require("pbz_chess")({ trio = D, book = B, R = R, ST = ST, TT = TT, T = T, out = P.out, notice = ctx.notice, clock = clock,
    matchOn = function() local mp = P.multi and P.multi(); return mp and mp.soloDue and mp.soloDue() == true end,
    busy = function()
        if TT.place or X and X.running() then return T("场地使用中", "ARENA IN USE") end
        if P.ST.travel then return T("场景载入中，请稍候", "STILL LOADING") end
        if P.ST.couchPC then return T("请先移除 2P", "REMOVE PLAYER 2 FIRST") end
    end,
    submit = function(t)
        local rk = ROY.rankedSvc and ROY.rankedSvc()
        local ok = rk and rk.chessBoard and rk.chalSubmit(t)
        P.out("自走棋：战绩 → 排行榜 %s", ok and "交了" or "没交（武林盟主没启用 / 没同意 / 没填服务器）")
        return ok
    end,
    uiBusy = function() return ROY.uiBusy ~= nil and ROY.uiBusy() end, moving = function() return P.ST.travel ~= nil and P.ST.travel ~= false end })
V = M.require("pbz_chess_ui")({ duel = M.require("pbz_chess_trio_ui"), D = D, B = B, C = C, R = R, ui = UIS, T = T, clock = clock,
    inRoom = function() local mp = P.multi and P.multi(); return mp and mp.inMp and mp.inMp() == true end })
V.board = function(back, k)      -- 打开排行榜；排位客户端没装 = 没有
    local rk = ROY.rankedSvc and ROY.rankedSvc()
    if not (rk and rk.chessBoard and rk.openChalFrom) then return nil end
    return function() rk.openChalFrom(back, k) end
end
V.back = "modinfo:" .. tostring(M.name)
V.id = UIS.addPage({ id = "chess", title = "自走棋", titleEn = "AUTO CHESS", tab = "play", draw = function(U) V.draw(U) end, build = function(items, T_) V.items(items, T_) end }, M.name)
-- 联机（多人房的玩法 chess）；单人也从「对战」页这张卡进
local MPS, N = M.use("multi"), nil
local function neutral()      -- 别人的替身：藏着，也别让棋子当成敌人
    local seen = {}
    return function(a)
        local ok, ad = pcall(function() return a:GetAddress() end)
        if ok and G.valid(a) and seen[ad] ~= a:GetFullName() and ROY.engineOf().setFaction(a, ST.NEUTRAL) then seen[ad] = a:GetFullName() end
    end
end
local function net(n, zh, en)      -- 登记完：房间列表标签、每秒一次的进出存档
    if UIS.addRoomTag then UIS.addRoomTag(n.trio and "trio" or "chess", zh, en) end
    M.fornet.loop.paced(1.0, function() local ok, e = pcall(n.tick); if not ok then M.log("!! 自走棋联机：%s", tostring(e)) end end, function() return true end)
end
if MPS and MPS.addMode then
    N = MPS.addMode({ name = "chess", make = function(cx, mp)
        return M.require("pbz_chess_net")(cx, mp, { C = C, B = B, R = R, TT = TT, ROY = ROY, T = T, clock = clock, neutral = neutral() })
    end })
    N.board = V.board      -- 排位 mod 可能晚一步载入，点的时候再找
    N.openTeam = function() V.page, V.backTo, V.teamBack = "team", "main", nil; UIS.go(V.id) end
    N.openSolo = function() V.page, V.setup, V.backTo = nil, nil, "main"; UIS.go(V.id) end
    net(N, "[自走棋]", "[CHESS]")
    -- 三阵对决联机：单独一个玩法 trio，固定两人
    local X2 = MPS.addMode({ name = "trio", make = function(cx, mp)
        return M.require("pbz_chess_trio_net")(cx, mp, { C = C, D = D, B = B, R = R, TT = TT, ROY = ROY, T = T, clock = clock, neutral = neutral() })
    end })
    X2.openSetup = function() V.page, V.setup, V.backTo = "trio", nil, "main"; UIS.go(V.id) end
    X2.openRoom = function() V.page, V.setup, V.backTo = "trio", true, "main"; UIS.go(V.id) end      -- 从房间页进来：只选角色和编队，没有单人的「开始」
    net(X2, "[三阵]", "[CLASH]")
end

-- 开发验证入口（net/chess_test_on.txt 在才有）
local dir = mpDir
local f = io.open(dir .. "/chess_test_on.txt", "r")
if f then
    f:close()
    X = M.require("pbz_chess_test")({ D = D, hook = P.hook, R = R, ST = ST, C = C, TT = TT, G = G, T = T, out = P.out, notice = ctx.notice, clock = clock, dir = dir, loop = LOOP.start })
    UIS.addPage({ id = "test", title = "自走棋验证", titleEn = "AUTO CHESS TEST", build = function(items, T_) X.items(items, T_) end }, M.name)
    M.fornet.loop.paced(1.0, function() local ok, e = pcall(X.step); if not ok then M.log("!! 自走棋验证：%s", tostring(e)) end end, function() return true end)
    M.log("自走棋验证入口开着：%s/chess_cmd.txt", dir)
end

local errs, seen = 0, nil
M.fornet.loop.paced(0.25, function()
    local ok, e = pcall(function() C.step(); if X then X.tick() end V.step() end)
    if ok then errs = 0; return end
    errs = errs + 1
    if e ~= seen then seen = e; M.log("!! 自走棋：%s", tostring(e)) end
    if errs == 20 and C.state() then M.log("!! 自走棋：连续出错，退出这一局"); pcall(C.quit) end
end, function() return true end)
if type(RegisterLoadMapPreHook) == "function" then
    pcall(RegisterLoadMapPreHook, function() local ok, e = pcall(function() C.onMapPre(); if X then X.onMapPre() end end); if not ok then M.log("!! 自走棋：换图前收尾出错 %s", tostring(e)) end end)
end
-- 转镜头：小键盘 4 / 6 左右，8 / 2 高低（只在自走棋里有反应）
if M.keys and M.keys.bind and type(Key) == "table" then
    for k, d in pairs({ NUM_FOUR = { -15, 0 }, NUM_SIX = { 15, 0 }, NUM_EIGHT = { 0, 8 }, NUM_TWO = { 0, -8 } }) do
        if Key[k] then M.keys.bind(Key[k], function() ST.turn(d[1], d[2]) end, "自走棋转镜头") end
    end
end
M.provide("chess", C)
M.log("自走棋已接上（%s）", N and "单人、联机" or "单人")
