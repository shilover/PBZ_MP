-- mods\lion\init.lua —— 舞狮对决（戴狮头站木桩，互喷火球，谁先落桩谁输；docs/LION.md）：往多人房加玩法 "lion"
-- 借里武林（mods\royale）的临时存档切换，所以 manifest needs=royale。
--   pbz_lion_rules  数值和纯计算（要调数值改这里）
--   pbz_lion_stage  木桩、狮头、上桩、火球（碰游戏的都在这）
--   pbz_lion        流程、消息、屏幕、面板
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
local mkLion, mkStage, R = part("pbz_lion"), part("pbz_lion_stage"), part("pbz_lion_rules")()
local H = MPS.addMode({ name = "lion", make = function(ctx, mp)
    if not (ctx.G.laserEmitterSpawn and ctx.G.takenSince and mp.actorOf) then error("基础联机包太旧（没有 laserEmitterSpawn / takenSince / actorOf）") end
    return mkLion(ctx, mp, { ROY = ROY, R = R, mkStage = mkStage })
end })
M.provide("lion", H)

local UIS = M.use("ui")
if UIS and UIS.addRoomTag then UIS.addRoomTag("lion", "[舞狮]", "[LION]") end
if UIS and UIS.addPage then
    local rules = UIS.addPage({ id = "rules", title = "舞狮对决规则", titleEn = "LION DUEL RULES", room = true, back = "main",
                                build = function(items) H.rulesItems(items) end }, M.name)
    if rules and UIS.go then H.openRules = function() UIS.go(rules) end end
end
local loop = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop)
if loop and loop.paced then
    local failed = 0
    loop.paced(1.0, function()
        local ok, err = pcall(H.tick)
        if ok then failed = 0
        else
            failed = failed + 1
            if failed <= 5 then M.log("!! 舞狮对决（存档）：%s", tostring(err)) end
        end
    end, function() return true end)
else M.log("!! 舞狮对决：没有 loop.paced，存档切换不会跑") end
M.log("舞狮对决已接上（多人玩法扩展 lion：@duel:ln|1 控制消息）")
