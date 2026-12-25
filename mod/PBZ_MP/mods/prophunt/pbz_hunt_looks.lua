-- pbz_hunt_looks.lua —— 躲猫猫的淡影 / 扬沙试看页（docs/PROPHUNT.md §12）。只在 mp.txt 同目录有 prophunt_test_on.txt、里面写了 look 时才有
-- 一排人站在面前，每人一种淡影；选的写进 prophunt_look.txt，下次启动照用。选定后抄进 pbz_hunt_props.lua 的 P.veil / P.SCREEN
return function(d)
local G, P, R, T, out, H = d.G, d.P, d.R, d.T, d.out, d.H
local X = { men = {}, ALPHA = { 0.05, 0.1, 0.15, 0.2, 0.3, 0.4, 0.5, 0.7, 1.0 }, ROW = { 0.05, 0.1, 0.2, 0.35, 0.5, 0.8 }, DENS = { 0.80, 0.90, 0.95, 1.0, 0.6 }, HOLDS = { 1, 2, 3, 4, 6 }, FADES = { 1, 2, 3, 4 } }
function X.on() return (H.test() or ""):find("look", 1, true) ~= nil end
local function save()
    local f = X.FILE and io.open(X.FILE, "w")
    if not f then out("!! 躲猫猫：试看的选择没存下来"); return end
    f:write(string.format("2|%d|%.2f|%.2f|%d|%d\n", P.veil, P.alpha, P.SCREEN.dens, P.SCREEN.hold, P.SCREEN.fade))
    f:close()
end
function X.load()
    X.FILE = H.TEST_FILE and H.TEST_FILE:gsub("prophunt_test_on%.txt$", "prophunt_look.txt") or nil
    local f = X.on() and X.FILE and io.open(X.FILE, "r")
    if not f then return end
    local v, al, dens, hold, fade = (f:read("*l") or ""):match("^2|(%d+)|([%d%.]+)|([%d%.]+)|(%d+)|(%d+)%s*$")
    f:close()
    v = tonumber(v)
    if not v or not P.VEIL[v] then return end
    P.veil, P.alpha = v, math.min(1.0, tonumber(al) or P.alpha)
    P.SCREEN.dens, P.SCREEN.hold, P.SCREEN.fade = math.min(1.0, tonumber(dens) or P.SCREEN.dens), math.min(10, tonumber(hold)), math.min(10, tonumber(fade))
end
function X.clear()
    for _, b in ipairs(X.men) do G.propFree(b.a) end
    X.men = {}
end
local function here()
    local a = G.getP1()
    if not G.valid(a) then return nil end
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    if ok then return a, l end
end
function X.lineUp(list)      -- 面前 3 米一排，从左到右；list = { { 第几种, 透明度 }, … }
    X.clear()
    local a, l = here()
    if not a then return end
    local yaw = G.yawOf(a) or 0
    local f = math.rad(yaw)
    for i, o in ipairs(list) do
        local side = (i - (#list + 1) / 2) * 110.0
        local x, y = l.X + 300.0 * math.cos(f) - side * math.sin(f), l.Y + 300.0 * math.sin(f) + side * math.cos(f)
        local b = P.crowd and P.crowd.body(1, x, y, l.Z - G.halfHeight(a), yaw + 180.0)
        if b then
            local n, why = P.veilOn(b, o[1], o[2])
            out("躲猫猫试看：左起第 %d 个 = %s %d%% → %s", i, P.VEIL[o[1]].name, math.floor(o[2] * 100 + 0.5), n and ("换了 " .. n .. " 块") or tostring(why))
            if b.h.matWas and not X.said then X.said = true; out("躲猫猫试看：材质原来的参数 %s", b.h.matWas) end
            P.crowd.show(b, "idle", 0)
            X.men[#X.men + 1] = b
        end
    end
end
function X.again()      -- 改了样式 / 透明度，已经摆着的就按新的重摆
    if not X.mode then return end
    local list = {}
    if X.mode == "alpha" then for _, al in ipairs(X.ROW) do list[#list + 1] = { P.veil, al } end
    else for i in ipairs(P.VEIL) do list[#list + 1] = { i, P.alpha } end end
    X.lineUp(list)
end
function X.sand()      -- 当自己是搜寻者，被面前 1.5 米的人扬了一把
    local a, l = here()
    if not a then return end
    local f = math.rad(G.yawOf(a) or 0)
    P.sand({ x = l.X + 150.0 * math.cos(f), y = l.Y + 150.0 * math.sin(f), z = l.Z - G.halfHeight(a) }, l.X, l.Y, true)
    X.busy = true
end
function X.step(tn)      -- 不在对局里时沙没人收，这里收
    if X.busy and not (H.run and H.loopOn) then P.fxStep(tn); X.busy = #P.fx > 0 or P.tint ~= nil end
end
local function nxt(list, v) for i, x in ipairs(list) do if math.abs(x - v) < 0.001 then return list[i % #list + 1] end end; return list[1] end
function X.items(items)
    local function row(label, act) items[#items + 1] = { label = label, act = act } end
    row(string.format(T("样式：< %s >", "STYLE: < %s >"), T(P.VEIL[P.veil].name, P.VEIL[P.veil].en)), function() P.veil = P.veil % #P.VEIL + 1; save(); X.again() end)
    row(string.format(T("不透明度：< %d%% >", "OPACITY: < %d%% >"), math.floor(P.alpha * 100 + 0.5)), function() P.alpha = nxt(X.ALPHA, P.alpha); save(); X.again() end)
    row(T("并排：同一样式由淡到浓", "LINE UP: FAINT TO SOLID"), function() X.mode = "alpha"; X.again() end)
    row(string.format(T("并排：%d 种样式", "LINE UP: %d STYLES"), #P.VEIL), function() X.mode = "style"; X.again() end)
    row(T("收起", "CLEAR"), function() X.mode = nil; X.clear() end)
    row(T("试放扬沙", "THROW SAND"), X.sand)
    local s = P.SCREEN
    row(string.format(T("遮屏浓度：< %d%% >", "SCREEN COVER: < %d%% >"), math.floor(s.dens * 100 + 0.5)), function() s.dens = nxt(X.DENS, s.dens); save() end)
    row(string.format(T("遮屏停留：< %d 秒 >", "COVER HOLDS: < %d s >"), s.hold), function() s.hold = nxt(X.HOLDS, s.hold); save() end)
    row(string.format(T("淡出：< %d 秒 >", "FADES IN: < %d s >"), s.fade), function() s.fade = nxt(X.FADES, s.fade); save() end)
end
X.load()
return X
end
