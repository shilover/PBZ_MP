-- mods\prophunt\init.lua —— 躲猫猫（变道具 / 混入人群 + 感染；docs/PROPHUNT.md）：往多人房加玩法 "prophunt"
-- 借里武林（mods\royale）的临时存档切换，所以 manifest needs=royale。
--   pbz_hunt_rules  数值和纯计算（要调数值改这里）
--   pbz_hunt_props  场上的物件、变成物件的人
--   pbz_hunt_walk   混入人群：路人怎么走、铃什么时候响（只算数）
--   pbz_hunt_crowd  混入人群：把路人画出来
--   pbz_hunt_sounds 声音试听页（测试开关）
--   pbz_hunt_looks  淡影 / 扬沙试看页（测试开关）
--   pbz_hunt        流程、消息、屏幕、面板
-- 同意项：数据只在房间里传，跟着多人房（mp）
local M = ...
local MPS = M.use("multi")
if not (MPS and MPS.addMode) then error("多人 mod 没有提供 multi.addMode（版本对不上？）") end
local ROY = M.use("royale")
if not (ROY and ROY.SAVE) then error("里武林没有提供存档接口（版本对不上？）") end
local function part(name)
    local mk = M.require(name)
    if type(mk) ~= "function" then error(name .. ".lua 没有返回构造函数") end
    return mk
end
local mkHunt, mkProps, mkCrowd, R = part("pbz_hunt"), part("pbz_hunt_props"), part("pbz_hunt_crowd"), part("pbz_hunt_rules")()
local W = part("pbz_hunt_walk")(R)
local mkSounds, mkLooks = part("pbz_hunt_sounds"), part("pbz_hunt_looks")
local H = MPS.addMode({ name = "prophunt", make = function(ctx, mp)
    if not (ctx.G.propSpawn and ctx.G.manSpawn and mp.peerAim) then error("基础联机包太旧（没有 propSpawn / peerAim）") end
    return mkHunt(ctx, mp, { ROY = ROY, R = R, W = W, mkProps = mkProps, mkCrowd = mkCrowd, mkSounds = mkSounds, mkLooks = mkLooks })
end })
M.provide("prophunt", H)

local UIS, PV = M.use("ui"), M.use("pvp")
H.panelOpen = PV and PV.panelOpen or nil      -- 面板 / 手柄轮盘开着时不收躲猫猫的键
H.hideUi = UIS and UIS.hide or nil
if UIS and UIS.addRoomTag then UIS.addRoomTag("prophunt", "[躲猫猫]", "[HIDE&SEEK]") end
if UIS and UIS.addPage then
    local rules = UIS.addPage({ id = "rules", title = "躲猫猫规则", titleEn = "HIDE AND SEEK RULES", room = true, back = "main",
                                build = function(items) H.rulesItems(items) end }, M.name)
    if rules and UIS.go then H.openRules = function() UIS.go(rules) end end
    local sides = UIS.addPage({ id = "sides", title = "躲猫猫分边", titleEn = "HIDE AND SEEK SIDES", room = true, back = "main",
                                build = function(items) H.sidesItems(items) end }, M.name)
    if sides and UIS.go then H.openSides = function() UIS.go(sides) end end
    local snd = H.SND.on() and UIS.addPage({ id = "sounds", title = "声音试听", titleEn = "SOUND TEST", room = true, back = "main",
                                             build = function(items) H.SND.items(items) end }, M.name)
    if snd and UIS.go then H.openSounds = function() UIS.go(snd) end end
    local look = H.LOOK.on() and UIS.addPage({ id = "looks", title = "淡影 / 扬沙试看", titleEn = "SHADOW AND SAND TEST", room = true, back = "main",
                                               build = function(items) H.LOOK.items(items) end }, M.name)
    if look and UIS.go then H.openLooks = function() UIS.go(look) end end
end
local loop = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop)
if loop and loop.paced then
    local failed = 0
    loop.paced(1.0, function()
        local ok, err = pcall(H.tick)
        if ok then failed = 0
        else
            failed = failed + 1
            if failed <= 5 then M.log("!! 躲猫猫（存档）：%s", tostring(err)) end
        end
    end, function() return true end)
else M.log("!! 躲猫猫：没有 loop.paced，存档切换不会跑") end
M.log("躲猫猫已接上（多人玩法扩展 prophunt：@duel:ph|1 控制消息）")
