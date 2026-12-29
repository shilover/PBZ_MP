-- pbz_side_map.lua —— 横版的选关页：一张路线图（docs/SIDE_SCROLL.md「第四版」）
-- 每关一个圈，按 LEVELS.POS 摆，墨线照 next 连；打过的点亮、能选的描金、没开放的灰。暗路和隐藏的一关走过一次才画，之前不留空位。
-- 鼠标点圈选中，右边写 Boss、场景数、还差几样，再点进入；手柄方向键在圈和按钮之间走（图形界面自己管）。
-- MAP = require("pbz_side_map")({ SD, P, LEVELS, CO, ui, T })，MAP.draw(U)
return function(o)
local SD, P, LV, CO, ui, T = o.SD, o.P, o.LEVELS, o.CO, o.ui, o.T
local M = { sel = nil }
local GP = "/Game/PBZContent/UI/"
local PIC = { ink = GP .. "Material/Texture/InkPoint_5", plate = GP .. "AbilityWidget/Texture/T_AbilityCirlcle3", splash = GP .. "AbilityWidget/Texture/T_Rongshu_Activated_Hover" }
local X0, DX, Y0, DY, R = 150, 152, 436, 88, 43

local function TC(s) return (s:lower():gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end):gsub(" Of ", " of "):gsub(" The ", " the ")) end      -- 屏幕文字的英文全大写，这里换成正常大小写
local function open(id) return id == LV.ORDER[1] or P.D.open[id] == true end
local function shown(id) return not LV[id].gate or open(id) end
local function at(id) local p = LV.POS[id]; return X0 + (p[1] - 1) * DX, Y0 + p[2] * DY end
local function picking() return CO ~= nil and not M.solo and CO.canPick() end      -- 给横版房选关；M.solo = 等队友时自己玩
function M.bosses(id)      -- 这一关有哪些 Boss（暗路的不写）
    local t, seen = {}, {}
    for _, sid in ipairs(LV[id].list or {}) do
        for _, w in ipairs(LV[id].scenes[sid].waves) do
            local n = w.boss and SD.bossName(w.boss[3])
            if n and not seen[n] then seen[n] = true; t[#t + 1] = n end
        end
    end
    return t
end
-- 圈边到圈边的连线；dash = 虚线（暗路）
local function link(K, a, b, c, w, dash)
    local x1, y1 = at(a); local x2, y2 = at(b)
    local l = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
    local ux, uy = (x2 - x1) / l, (y2 - y1) / l
    local s, e = R + 5, l - R - 5
    if not dash then K.line(x1 + ux * s, y1 + uy * s, x1 + ux * e, y1 + uy * e, w, c); return end
    while s < e do local t = math.min(e, s + 11); K.line(x1 + ux * s, y1 + uy * s, x1 + ux * t, y1 + uy * t, w, c); s = s + 20 end
end
local function node(U, id)
    local K, C = U.K, U.COL
    local x, y = at(id)
    local v, on, sel = LV[id], open(id), M.sel == id
    local clear = P.D.clear[id]
    local hov, click = K.hit(x - R, y - R, R * 2, R * 2)
    if sel or hov then U.img(PIC.splash, x - 78, y - 78, 156, 156, U.C("ffffff", sel and 0.55 or 0.28)) end
    U.img(PIC.plate, x - R - 14, y - R - 14, (R + 14) * 2, (R + 14) * 2, U.C(clear and "ffffff" or "8f8878", on and 0.95 or 0.35))
    K.disc(x, y, R - 6, U.C(clear and "3a2c14" or "14110e", on and 0.92 or 0.7), on and (sel and C.GOLD or clear and C.LINE or U.C("c09450", 0.7)) or U.C("6b655a", 0.4), sel and 3 or 2)
    if on then
        local n, all = SD.stageLeft(id)
        U.text(string.format("%d / %d", all - n, all), x - R, y + (clear and 9 or 0), R * 2, 16, n == 0 and C.GOLD or C.PAPER, 1)
        if clear then U.text(clear.rank, x - R, y - 13, R * 2, 23, C.GOLD, 1) end
    else U.text(T("未开放", "Locked"), x - R, y, R * 2, 14, C.DIM, 1) end
    local size = T(17, 14)
    for i, l in ipairs(K.wrap(T(v.name, TC(v.en)), size, 128, 2)) do U.text(l, x - 74, y + R + T(15, 10) + (i - 1) * 16, 148, size, on and (sel and C.GOLD or C.PAPER) or C.DIM, 1) end
    if click then U.act(function() M.sel = id end, v.name) end
end
local function side(U)      -- 右边：选中的这一关
    local K, C = U.K, U.COL
    local id = M.sel
    local v = LV[id]
    local x, w = 1186, 354
    U.box(x - 22, 150, w + 22, 618)
    U.text(T(v.name, TC(v.en)), x, 184, w, T(1, 0) == 1 and 30 or 22, C.GOLD)
    local clear, y = P.D.clear[id], 226
    local n, all = SD.stageLeft(id)
    local steps = v.steps or #v.list
    U.text(string.format(T("%d 个场景", "%d areas"), steps), x, y, w, 18, C.MUTE); y = y + 30
    if open(id) then
        U.text(n > 0 and string.format(T("未收集 %d 处", "%d finds left"), n) or T("已收齐", "All found"), x, y, w, 18, n > 0 and C.PAPER or C.GOLD); y = y + 30
        if clear then U.text(string.format(T("最佳 %s · %d:%02d", "Best %s, %d:%02d"), clear.rank, math.floor(clear.sec / 60), math.floor(clear.sec % 60)), x, y, w, 18, C.PAPER); y = y + 30 end
    end
    y = y + 8
    K.rect(x, y, w - 22, 1, C.HAIR); y = y + 24
    U.text(T("首领", "Bosses"), x, y, w, 17, C.MUTE); y = y + 28
    local list = M.bosses(id)
    for i, b in ipairs(list) do
        if y > 520 then U.text("…", x, y, w, 17, C.MUTE); break end
        U.text(K.cut(b, 18, w - 26), x, y, w - 26, 18, C.PAPER); y = y + 27
    end
    local S, trial = SD.state(), SD.char
    local pick, run = picking(), P.D.run
    if pick then
        U.button(x, 562, w - 22, 58, CO.cfg.lv == id and T("已选定", "Selected") or T("从此关开始", "Start here"), { kind = "main", size = 23, off = not open(id) or CO.cfg.lv == id, act = function() if CO.setLevel(id) then ui.go("main") end end })
    elseif S or SD.pending then
        U.button(x, 562, w - 22, 58, SD.pending and T("载入中", "Loading") or T("游玩中", "In progress"), { size = 21, off = true })
    else
        local cont = run and run.lv == id
        U.button(x, 562, w - 22, 58, T("进入", "Enter"), { kind = "main", size = 24, off = not open(id), act = SD.entered(SD.play, id) })
        if cont then U.button(x, 630, w - 22, 48, string.format(T("继续（%d / %d）", "Continue (%d / %d)"), #run.route, steps), { size = 19, act = SD.entered(SD.play, id, true) }) end
    end
    local h = 2
    for i, q in ipairs(SD.HARDS) do if pick and i == CO.cfg.hard or not pick and q[1] == SD.hard then h = i end end
    if pick or not S then
        U.button(x, 694, w - 22, 46, string.format(T("难度：%s", "Difficulty: %s"), T(SD.HARDS[h][2], SD.HARDS[h][4] or SD.HARDS[h][3])), { size = 18, act = function()
            local k = h % #SD.HARDS + 1
            if pick then CO.cfg.hard = k else SD.hard = SD.HARDS[k][1] end
        end })
    elseif trial then U.button(x, 694, w - 22, 46, SD.leaveLabel(), { size = 18, act = SD.leaveClick }) end
end
function M.goBack()      -- 右下角的返回和手柄 B 共用
    local to = picking() and "main" or M.backTo or M.back
    M.backTo, M.solo = nil, nil
    ui.go(to)
end
function M.listBack()      -- 收集一览里看着某一大关：回一览；不然回路线图。离开就清掉「正在看收集」，不然路线图上第一下 B 没反应
    if SD.viewing and SD.viewing ~= true then SD.viewing = true; return end
    SD.viewing = false
    ui.go(M.mapPage)
end
-- 收集一览（12-28 用户：放在设置里不合适）：和路线图同一页，左边总数、中间各关、右边选中那关的每个场景
local function bar(K, C, U, x, y, w, n, all)
    K.rect(x, y, w, 4, U.C("6b655a", 0.35))
    if n > 0 then K.rect(x, y, math.max(4, w * math.min(1, n / math.max(1, all))), 4, n >= all and C.GOLD or U.C("c09450", 0.85)) end
end
local function book(U)
    local K, C = U.K, U.COL
    U.heading(T("收集一览", "Collection"), 60, 128, string.format(T("共 %d 样", "%d found"), P.count()))
    local h, a, fl = P.triple()
    local k = {}
    for c in pairs(P.D.got) do local p = c:sub(1, 1); k[p] = (k[p] or 0) + 1 end
    U.box(60, 150, 400, 618)
    for i, r in ipairs({ { T("主武器", "Weapons"), k.w, 25 }, { T("影之武装", "Phantom Edges"), k.s, 24 }, { T("饰品", "Accessories"), k.a, 66 }, { T("药", "Medicine"), k.m, 17 },
        { T("黑石", "Black Stone"), h, 10 }, { T("杀气琥珀", "Amber"), a, 10 }, { T("大型记忆之花", "Memory Flower"), fl, 10 }, { T("收藏", "Collectibles"), k.c, P.COLLECT } }) do
        local y, n = 190 + (i - 1) * 73, r[2] or 0
        U.text(r[1], 84, y, 220, T(22, 19), C.PAPER)
        U.text(string.format("%d / %d", n, r[3]), 300, y, 136, 20, n >= r[3] and C.GOLD or C.MUTE, 2)
        bar(K, C, U, 84, y + 22, 352, n, r[3])
    end
    U.box(476, 150, 660, 618)
    local i = 0
    for _, id in ipairs(LV.ORDER) do
        if shown(id) then
            local x, y, on, sel = 492 + i % 2 * 318, 164 + math.floor(i / 2) * 75, open(id), M.bsel == id
            local hov, click = K.hit(x, y, 310, 67)
            if on and (sel or hov) then K.rect(x, y, 310, 67, U.C("c09450", sel and 0.2 or 0.1)) end
            U.text(T(LV[id].name, TC(LV[id].en)), x + 12, y + 27, 200, T(21, 16), on and (sel and C.GOLD or C.PAPER) or C.DIM)
            if on then
                local n, all = SD.stageLeft(id)
                U.text(string.format("%d / %d", all - n, all), x + 200, y + 27, 98, 18, n == 0 and C.GOLD or C.MUTE, 2)
                bar(K, C, U, x + 12, y + 50, 286, all - n, all)
                if click then U.act(function() M.bsel = id end, LV[id].name) end
            else U.text(T("未开放", "Locked"), x + 200, y + 27, 98, 16, C.DIM, 2) end
            i = i + 1
        end
    end
    U.box(1152, 150, 388, 618)
    local v = LV[M.bsel]
    U.text(T(v.name, TC(v.en)), 1176, 186, 340, T(26, 21), C.GOLD)
    local y = 238
    for _, sid in ipairs(v.list or {}) do
        local n, all = SD.left(v, sid)
        if all > 0 and y < 745 then
            U.text(K.cut(T(v.scenes[sid].name, TC(v.scenes[sid].en)), T(20, 17), 236), 1176, y, 240, T(20, 17), n == 0 and C.GOLD or C.PAPER)
            U.text(string.format("%d / %d", all - n, all), 1420, y, 96, 18, n == 0 and C.GOLD or C.MUTE, 2)
            y = y + 44
        end
    end
    U.button(1380, 782, 160, 46, T("返回", "Back"), { size = 20, act = function() M.book = nil end })
end
function M.draw(U)
    local K, C = U.K, U.COL
    if M.book then if not LV[M.bsel or ""] then M.bsel = LV.ORDER[1] end return book(U) end
    if not (M.sel and shown(M.sel)) then
        local t = P.D.tour
        M.sel = P.D.run and P.D.run.lv or t and t.path[#t.path] or LV.ORDER[1]
        if not (LV[M.sel] and shown(M.sel)) then M.sel = LV.ORDER[1] end
    end
    U.heading(T("路线图", "Route map"), 60, 128, T("选择关卡", "Choose a stage"))
    if not U.img(PIC.ink, -60, 60, 1300, 780, U.C("ffffff", 0.5)) then U.box(60, 150, 1080, 618) end
    for _, id in ipairs(LV.ORDER) do
        for _, x in ipairs(shown(id) and LV[id].next or {}) do
            if shown(x) then link(K, id, x, open(id) and open(x) and U.C("c09450", 0.75) or U.C("8a8478", 0.3), open(id) and open(x) and 3 or 2) end
        end
        local q = LV[id].secret
        if q and P.D.open[id .. "_" .. q] then link(K, id, q, C.GOLD, 2, true) end
    end
    for _, id in ipairs(LV.ORDER) do if shown(id) then node(U, id) end end
    side(U)
    U.button(60, 782, 200, 46, string.format(T("收集一览（%d）", "Collection (%d)"), P.count()), { size = 18, act = function() M.book = true; M.bsel = open(M.sel) and M.sel or LV.ORDER[1] end })
    U.button(274, 782, 200, 46, T("更多设置", "More options"), { size = 18, act = function() SD.viewing = false; ui.go(M.listPage) end })
    U.button(488, 782, 250, 46, SD.wipeLabel(), { size = 18, act = SD.wipeClick })
    U.text(T("可开房等人或加入房间 · 房间开局后自动退出横版", "Host or join a room while you play. A match starting there ends this run"), 756, 805, 610, T(18, 16), C.PAPER)      -- 12-28 用户
    U.button(1380, 782, 160, 46, T("返回", "Back"), { size = 20, act = M.goBack })
end
return M
end
