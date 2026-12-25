-- base_gamepad.lua —— 手柄操作（全局 PAD）。方案和没测的在 docs/GAMEPAD.md。
-- 模组只占一个入口：L3 + R3 同时按住 0.3 秒（对局里地图 / 感知被 §260 摘掉了，单按 View 也行）→ 轮盘；准备、面板、短语、脱困、藏界面都从轮盘里选。
-- 面板开着时方向键移动选中框：画布工具 fornet_ui_kit.lua 的 K.nav，不逐页改；换页签 / 返回 / 翻页 / 准备走 GUISKIN.pad。
-- 读键：PlayerController:IsInputKeyDown / GetInputAnalogKeyState。面板平时用"只给界面"的输入模式，引擎不把手柄键交给游戏、读不到；
-- 所以用手柄时改成"游戏和界面都收" + 先把游戏的动作键整组摘掉（G.uiCtxStrip），关面板挂回（fornet_ui.lua inputMode 里调 hold / release）。
-- 查过没有能挂的"手柄键按下"事件（UE4SS 按键绑定不认手柄），只能读：面板关着时每拍（30 次 / 秒）只读 L3 一个键，对局里再加 View。
-- 开关：net/pad_off.txt 在 = 整个关掉。测试：net/pad_fake.txt 在 = 不读真手柄，按文件里写的键名当按着（空格隔开，摇杆写 LY=1.0）。
return function(P__)
local out, T, G, UI, NETUI, GUI, valid, getP1PC = P__.out, P__.T, P__.G, P__.UI, P__.NETUI, P__.GUI, P__.valid, P__.getP1PC
local MATCH, NET_DIR = P__.MATCH, P__.NET_DIR
local PAD = { PAGE = "padwheel", HOLD = 0.3, IDLE = 3.0, QUIT = 1.0, REP1 = 0.4, REP2 = 0.11, STICK = 0.55, on = false, held = {}, prev = {}, rep = {} }
PAD.clock = P__.clock or os.clock

-- ---------------------------------------------------------------- 读键
local NAMES = {
    L3 = "Gamepad_LeftThumbstick", R3 = "Gamepad_RightThumbstick", VIEW = "Gamepad_Special_Left",
    A = "Gamepad_FaceButton_Bottom", B = "Gamepad_FaceButton_Right", X = "Gamepad_FaceButton_Left", Y = "Gamepad_FaceButton_Top",
    UP = "Gamepad_DPad_Up", DOWN = "Gamepad_DPad_Down", LEFT = "Gamepad_DPad_Left", RIGHT = "Gamepad_DPad_Right",
    LB = "Gamepad_LeftShoulder", RB = "Gamepad_RightShoulder", LT = "Gamepad_LeftTrigger", RT = "Gamepad_RightTrigger",
    LX = "Gamepad_LeftX", LY = "Gamepad_LeftY", RY = "Gamepad_RightY",
}
local FK = {}
local function fkey(k) local f = FK[k]; if not f then f = { KeyName = FName(NAMES[k]) }; FK[k] = f end; return f end
local function exists(name) local f = io.open(NET_DIR .. "/" .. name, "r"); if f then f:close(); return true end return false end
PAD.off, PAD.fake = exists("pad_off.txt"), exists("pad_fake.txt") and {} or nil
local function fakeRead()
    local t = PAD.clock()
    if PAD.fakeAt and t - PAD.fakeAt < 0.03 then return end
    PAD.fakeAt = t
    local f = io.open(NET_DIR .. "/pad_fake.txt", "r")
    if not f then return end
    local s = f:read("*a") or ""
    f:close()
    PAD.fake = {}
    for w in s:gmatch("%S+") do local k, v = w:match("^(%w+)=([%-%d%.]+)$"); if k then PAD.fake[k] = tonumber(v) else PAD.fake[w] = true end end
end
local function fail(err)
    if PAD.readErr then return end
    PAD.readErr = true
    out("!! 手柄：读键出错 %s（以后不再记）", tostring(err))
end
-- 【适配】PlayerController:IsInputKeyDown(FKey) / GetInputAnalogKeyState(FKey)
-- 面板 / 轮盘开着时 A 读不到：游戏的界面框架把它换成了鼠标左键，由画布工具认出来（K.padA，见 fornet_ui_kit.lua K.input）
local function down(pc, k)
    if k == "A" and NETUI.open and GUISKIN and GUISKIN.K and (GUISKIN.K.padA or GUISKIN.K.padUp) then return true end      -- padUp：这一下按放都在两拍之间，也要算
    if PAD.fake then return PAD.fake[k] == true end
    local ok, v = pcall(function() return pc:IsInputKeyDown(fkey(k)) end)
    if not ok then fail(v) end
    return ok and v == true
end
local function axis(pc, k)
    if PAD.fake then return tonumber(PAD.fake[k]) or 0 end
    local ok, v = pcall(function() return pc:GetInputAnalogKeyState(fkey(k)) end)
    if not ok then fail(v) end
    return ok and tonumber(v) or 0
end
-- 这一拍刚按下。面板 / 轮盘刚开时已经按着的键（L3、R3、上一个界面的 A）要先松开才算
local function pressed(pc, k)
    local d = down(pc, k)
    local was = PAD.prev[k]
    PAD.prev[k] = d
    return d and was == false, d
end
local function rearm() PAD.prev, PAD.rep, PAD.quitAt = {}, {}, nil end
-- 按住连发：第一下马上，0.4 秒后每 0.11 秒一下
local function repeated(id, d, t)
    local r = PAD.rep[id]
    if not d then PAD.rep[id] = false; return false end
    if r == nil then return false end                      -- 开面板时就推着的：先回中
    if r == false then PAD.rep[id] = t + PAD.REP1; return true end
    if t >= r then PAD.rep[id] = t + PAD.REP2; return true end
    return false
end

-- ---------------------------------------------------------------- 摘 / 挂游戏的动作键
local LOCO = "/PBZInput/IMC_Locomotion.IMC_Locomotion"
local HUDCTX = { "/Game/PBZContent/Input/IMC_HUDInput.IMC_HUDInput", "/Game/PBZContent/Input/IMC_Interaction.IMC_Interaction",
    "/Game/PBZContent/Input/IMC_InteractionSpecialMove.IMC_InteractionSpecialMove", "/Game/PBZContent/Input/IMC_Interaction_ShaChiBroken.IMC_Interaction_ShaChiBroken",
    "/Game/PBZContent/Input/IMC_OnlyOption.IMC_OnlyOption", "/Game/PBZContent/Input/IMC_OnlyMap.IMC_OnlyMap", "/Game/PBZContent/Input/IMC_OnlySense.IMC_OnlySense",
    "/Game/PBZContent/Input/IMC_OnlyChangeWeapon.IMC_OnlyChangeWeapon" }
-- 轮盘开着时能走路（移动 / 转镜头那组留着），开面板才全摘
function PAD.hold()
    local want = {}
    local function add(p) if not PAD.held[p] then want[#want + 1] = p end end
    for _, p in ipairs(HUDCTX) do add(p) end
    for _, p in ipairs(G.combatCtx and G.combatCtx() or {}) do add(p) end
    if not (PAD.opening or NETUI.page == PAD.PAGE) then add(LOCO) end
    if #want == 0 then return true end
    local ok, list, desc = pcall(G.uiCtxStrip, want)
    if not ok or type(list) ~= "table" or tostring(desc):find("子系统", 1, true) or tostring(desc):find("LocalPlayer", 1, true) then
        out("!! 手柄：摘游戏按键失败（%s），这次只能用鼠标", tostring(ok and desc or list))
        return false
    end
    for _, it in ipairs(list) do PAD.held[it.path] = it end
    if #list > 0 then out("手柄：面板开着，游戏按键先摘掉：%s", (tostring(desc):gsub("；?[%w_]+ 本来没挂", ""))) end      -- 一组都没摘到就不记（没挂的那几组每次都会再问）
    return true
end
function PAD.release()
    if not next(PAD.held) then return end
    local list = {}
    for _, it in pairs(PAD.held) do list[#list + 1] = it end
    local okR, ok, desc = pcall(G.uiCtxRestore, list)
    out("手柄：游戏按键挂回：%s", okR and tostring(desc) or ("!! 出错 " .. tostring(ok)))
    if okR and ok then PAD.held, PAD.retryAt = {}, nil else PAD.retryAt = PAD.clock() + 1.0 end      -- 没挂回去就一直重试，不能让人动不了
end

-- ---------------------------------------------------------------- 开关
-- 【适配】CommonInputSubsystem:GetCurrentInputType（1 = 手柄）：键盘 Home 开面板时，玩家手里拿的是不是手柄。只在开面板那一下问
local function usingPad()
    if PAD.fake then return PAD.fakePad == true end
    local ok, r = pcall(function()
        if not (PAD.cis and valid(PAD.cis)) then
            local lp = getP1PC().Player
            PAD.cis = nil
            for _, s in pairs(FindAllOf("CommonInputSubsystem") or {}) do
                if valid(s) and s:GetOuter():GetAddress() == lp:GetAddress() then PAD.cis = s; break end
            end
        end
        return PAD.cis ~= nil and PAD.cis:GetCurrentInputType() == 1
    end)
    if not ok then PAD.cis = nil end
    return ok and r == true
end
function PAD.active() return PAD.on and not PAD.off end
-- 12-25 屏幕提示用：现在拿的是不是手柄（1 秒最多问一次；手柄关掉 = 不是）
function PAD.using()
    if PAD.off then return false end
    local t = PAD.clock()
    if not PAD.askAt or t - PAD.askAt >= 1.0 or t < PAD.askAt then PAD.askAt, PAD.askedPad = t, usingPad() end      -- useAt 是轮盘自动收起的计时，别混
    return PAD.askedPad == true
end
function PAD.onOpen(open, why)
    if PAD.off then return end
    PAD.cis = nil                -- 每次开关重新找，不跨世界留着
    if GUISKIN and GUISKIN.K then GUISKIN.K.synth, GUISKIN.K.padA, GUISKIN.K.padUp = nil, false, nil end
    if open then
        PAD.on = PAD.byPad == true or usingPad()
        PAD.byPad = nil
        rearm()
        if PAD.on then out("手柄：用手柄操作面板（%s）", tostring(why)) end
    else PAD.on = false end
end
local function kitNav(on)
    local SK = GUISKIN
    if SK and SK.K then SK.K.pad = PAD.on; if SK.K.nav then SK.K.nav.isPad = usingPad end end
    if SK and SK.K and SK.K.nav and SK.K.nav.on ~= on then SK.K.nav.on = on; SK.K.nav.mouse = false; SK.K.navReset() end
end
function PAD.close(why) UI.netuiSetOpen(false, why or "手柄") end
function PAD.openWheel(why)
    if NETUI.open or NETUI.edit then return false end
    local okM, menu = pcall(function() return G.menuOpen() end)
    if okM and menu == true then return false end
    PAD.byPad = true
    if NETUI.TIP then NETUI.TIP.pad = true end      -- 自己会开了：不用再提示
    out("手柄：开轮盘（%s）", why)
    PAD.opening = true                              -- netuiSetOpen 里先翻到首页再切输入模式：告诉 hold 这次是轮盘，走路那组别摘
    local okO, errO = pcall(UI.netuiSetOpen, true, "手柄轮盘")
    PAD.opening = nil
    if not okO then out("!! 手柄：轮盘开不了 %s", tostring(errO)); return false end
    NETUI.page, NETUI.sel = PAD.PAGE, 1
    PAD.useAt = PAD.clock()
    return true
end

-- ---------------------------------------------------------------- 轮盘上的动作
local function mpNow() local mp = BASEHOOK.mp; return mp and mp.inMp and mp.inMp() and mp or nil end
local function inFight() local ok, v = pcall(P__.inFight); return ok and v or false end
-- 这时按 F1 是不是认输 / 弃权 / 取消这一场（要按住 1 秒）
function PAD.quitKind()
    local mp = mpNow()
    if mp then return mp.quitKind and mp.quitKind() or nil end
    local lb = NETUI.lobby or {}
    return MATCH.role ~= nil and lb.role ~= "spec" and "surrender" or nil
end
function PAD.labelA()
    local q = PAD.quitKind()
    if q then return q == "surrender" and T("按住认输", "Hold to surrender") or q == "forfeit" and T("按住弃权", "Hold to give up") or T("按住取消本场", "Hold to cancel match"), true end
    local lb = NETUI.lobby or {}
    if not mpNow() and (lb.role or "none") == "none" and lb.mode ~= "ai" then return T("准备（未进房间）", "Ready (join a room)"), false, true end
    return inFight() == "ready" and T("取消准备", "Cancel ready") or T("准备", "Ready"), false
end
local function f1() if not BASEHOOK.ask("base.f1") then P__.f1() end end
function PAD.doA() f1(); if inFight() then PAD.close("准备好了") end end
-- 认输本来要 3 秒内按两次：按住满 1 秒 = 替玩家按两次。第一下就生效了（刚才键盘按过一下）就不按第二下
function PAD.doQuit() f1(); if PAD.quitKind() then f1() end; PAD.close("按住确认") end
-- 左：玩法 mod 先挑（里武林脱困），没人要就是房主设场地
function PAD.left(act)
    local v = BASEHOOK.ask("pad.left", act)
    if v then return type(v) == "table" and T(v[1], v[2]) or v end
    local mp, lb = mpNow(), NETUI.lobby or {}
    local host = mp and mp.isHost and mp.isHost() or not mp and lb.role == "host"
    if not host or inFight() then return nil end
    if act then P__.saveArena() end
    return T("设为场地", "Set arena here")
end
PAD.ACT = {
    UP = function() NETUI.page, NETUI.sel = "main", 1; rearm(); UI.inputMode(false) end,
    RIGHT = function() rearm(); P__.chat(); UI.inputMode(false); if NETUI.page == PAD.PAGE then PAD.close("没连上，发不了") end end,
    LEFT = function() if PAD.left(true) then PAD.close("左") end end,
    DOWN = function() P__.uiNext() end,
}
function PAD.labels()
    local a, hold, off = PAD.labelA()
    return { A = a, hold = hold, aOff = off, UP = T("联机面板", "Online panel"), RIGHT = T("快捷短语", "Quick phrases"), LEFT = PAD.left(false) or nil,
             DOWN = T("界面：", "HUD: ") .. P__.uiName(), prog = PAD.quitAt and math.min(1, (PAD.clock() - PAD.quitAt) / PAD.QUIT) or 0 }
end
-- 老面板 / 文字面板时退回成几行；图形界面自己画（base_gui.lua wheelCard）
UI.page(PAD.PAGE, function(lb, tn, items)
    local l = PAD.labels()
    items[#items + 1] = { id = "padA", label = "A  " .. l.A, act = not l.aOff and (l.hold and PAD.doQuit or PAD.doA) or nil }
    for _, k in ipairs({ "UP", "RIGHT", "LEFT", "DOWN" }) do if l[k] then items[#items + 1] = { id = "pad" .. k, label = l[k], act = PAD.ACT[k] } end end
end, { "联机 · 手柄", "ONLINE · GAMEPAD" })

-- ---------------------------------------------------------------- 每拍
local function wheelStep(pc, t)
    local a, aDown = pressed(pc, "A")
    local used = a or aDown
    local label, hold, off = PAD.labelA()
    if a and not off then
        if hold then PAD.quitAt = t else PAD.useAt = t; PAD.doA(); return end
    end
    if PAD.quitAt then
        if not (aDown and hold) then PAD.quitAt = nil
        elseif t - PAD.quitAt >= PAD.QUIT then PAD.quitAt = nil; out("手柄：按住 A 确认（%s）", label); PAD.doQuit(); return end
    end
    if pressed(pc, "B") or pressed(pc, "VIEW") then PAD.close("手柄 B"); return end
    for _, k in ipairs({ "UP", "RIGHT", "LEFT", "DOWN" }) do
        if pressed(pc, k) then PAD.useAt = t; out("手柄：轮盘 %s", k); PAD.ACT[k](); return end
    end
    if used then PAD.useAt = t end
    if t - (PAD.useAt or t) > PAD.IDLE then PAD.close("没操作，收起") end
end
local function panelStep(pc, t)
    local SK = GUISKIN
    local skin = GUI.skin and SK and SK.K
    local function nav(k) if skin then SK.K.navKey(k) else P__.key(k) end end
    local lx, ly = axis(pc, "LX"), axis(pc, "LY")
    if math.abs(lx) > math.abs(ly) then ly = 0 else lx = 0 end      -- 斜推只认大的那个方向
    for _, d in ipairs({ { "up", "UP", ly }, { "down", "DOWN", -ly }, { "left", "LEFT", -lx }, { "right", "RIGHT", lx } }) do
        if repeated(d[1], down(pc, d[2]) or d[3] > PAD.STICK, t) then nav(d[1]) end
    end
    local ry = axis(pc, "RY")
    if repeated("scrollup", ry > PAD.STICK, t) and skin then nav("scrollup") end
    if repeated("scrolldown", ry < -PAD.STICK, t) and skin then nav("scrolldown") end
    if pressed(pc, "A") then
        local c = skin and SK.K.nav.cur
        out("手柄：A（%s）", c and string.format("选中框 %.0f,%.0f %.0fx%.0f", c.x, c.y, c.w, c.h) or "没有选中框")
        nav("ok")
    end
    for _, k in ipairs({ "B", "X", "LB", "RB", "LT", "RT" }) do
        if pressed(pc, k) then
            if skin then SK.pad = k
            elseif k == "B" then PAD.close("手柄 B") end
        end
    end
    -- 用鼠标点过：焦点跑到界面按钮上，方向键会被它吃掉 → 还给游戏窗口
    local N = skin and SK.K.nav
    -- 12-24 实测日志里一两秒就"有鼠标在点"一次，分不清是真鼠标还是游戏把手柄当成了鼠标 → 记下指针位置和当时按着什么
    if N and N.mouse ~= PAD.mouseWas then
        PAD.mouseWas = N.mouse
        if N.mouse then out("手柄：鼠标指针动了，选中框让给鼠标（指针 %.0f,%.0f；左摇杆 %.2f,%.2f，A %s，离上次按键 %.1f 秒）", SK.K.mx or -1, SK.K.my or -1, lx, ly, tostring(PAD.prev.A == true), os.clock() - (N.at or 0)) end
    end
    if N and N.clicked and not PAD.clickAt then out("手柄：收到鼠标点击（指针 %.0f,%.0f；A %s）", SK.K.mx or -1, SK.K.my or -1, tostring(PAD.prev.A == true)) end
    if N and N.clicked and not NETUI.edit then
        PAD.clickAt = PAD.clickAt or t
        if t - PAD.clickAt > 0.3 then N.clicked, PAD.clickAt = nil, nil; UI.inputMode(false) end
    end
end
function PAD.step()
    if PAD.off then return end
    local t = PAD.clock()
    local pc = getP1PC()
    if not valid(pc) then return end
    if PAD.fake then fakeRead() end
    if not NETUI.open then
        if PAD.retryAt and t >= PAD.retryAt then PAD.release() end
        local both = down(pc, "L3") and down(pc, "R3")
        if not both then PAD.bothAt, PAD.bothUsed = nil, nil
        elseif not PAD.bothUsed then
            PAD.bothAt = PAD.bothAt or t
            if t - PAD.bothAt >= PAD.HOLD then PAD.bothUsed = true; PAD.openWheel("L3 + R3"); return end
        end
        if MATCH.uib and MATCH.uib.on then
            local v = down(pc, "VIEW")
            if v and PAD.viewWas == false then PAD.viewWas = true; PAD.openWheel("View"); return end
            PAD.viewWas = v
        else PAD.viewWas = nil end
        return
    end
    PAD.viewWas = nil
    if not PAD.on then kitNav(false); return end      -- 键盘开的面板：选中框关掉，不然会跟鼠标抢
    local wheel = NETUI.page == PAD.PAGE
    -- 手柄 A 变成的那次点击会把焦点带到界面按钮上，方向键就被它吃掉：松开后马上还给游戏窗口（打字时不还，焦点在输入框）
    local KK = GUISKIN and GUISKIN.K
    local up = KK and KK.padUp
    kitNav(not wheel)
    if wheel then wheelStep(pc, t) else panelStep(pc, t) end
    if up then KK.padUp = nil; if NETUI.open and not NETUI.edit and UI.focusGame then UI.focusGame() end end
end
UI.pad = { active = PAD.active, hold = PAD.hold, release = PAD.release, onOpen = PAD.onOpen }
_G.PAD = PAD
if PAD.off then out("手柄：net/pad_off.txt 在，关着") elseif PAD.fake then out("手柄：net/pad_fake.txt 在，用文件里的假按键（测试）") end
return PAD
end
