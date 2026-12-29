-- pbz_chess_trio_ui.lua —— 「三阵对决」的界面：选角色和套组、布阵、侦察、一局结果、终局（docs/AUTOCHESS_SCOUT.md）
-- 点棋子再点格子，或者直接拖；布阵时选中的再点一次 = 收回。W = require("pbz_chess_trio_ui")({ V（pbz_chess_ui，借它画棋子）, D, C, R, B, ui, T, clock })
return function(o)
local V, D, C, R, B, ui, T, clock = o.V, o.D, o.C, o.R, o.B, o.ui, o.T, o.clock
local Q, SC = D.Q, D.SC
local W = {}      -- sel = { g, k } / { id }；drag = 正按着的那只（松开才算数）；skill = 正要选对象的技能；one = 「对账」选中的第一组
local WHY = {
    money = { "军费不足", "NOT ENOUGH FUNDS" }, save = { "须留军费给空着的组", "KEEP FUNDS FOR THE EMPTY GROUPS" }, full = { "该组已满五只", "FIVE PER GROUP AT MOST" }, empty = { "每组至少一只", "AT LEAST ONE PER GROUP" }, boss = { "每组最多一只五费", "ONE 5-COST PER GROUP" },
    steps = { "换组名额已用完", "NO MORE GROUP CHANGES" }, swap = { "对调算换两只，请放到空格", "A SWAP COUNTS AS TWO: USE AN EMPTY CELL" }, new = { "锁定后只能换组，不能换新", "LOCKED IN: REGROUP ONLY" }, casts = { "本局技能次数已用完", "NO SKILLS LEFT THIS GAME" }, used = { "该技能本场已用过", "ALREADY USED THIS MATCH" },
    pages = { "残页不足", "NOT ENOUGH PAGES" }, lock = { "尚未解锁", "LOCKED" },
}
local function note(zh, en, bad) V.msg, V.msgAt, V.msgBad = T(zh, en), clock(), bad end
local function try(ok, why) if not ok and WHY[why] then note(WHY[why][1], WHY[why][2], true) end return ok end
local function S_() local S = C.state(); return S and S.trio and S or nil end
local function pname(id) return T(R.UNIT[id].name, R.UNIT[id].en) end
local function stars(n) return n >= 2 and string.rep("★", n) or "" end
function W.reset() W.sel, W.skill, W.one, W.drag = nil, nil, nil, nil end

-- ---------------------------------------------------------------- 动作
function W.pick(t)      -- 点自己的格子（{ g, k }）或编队里的棋子（{ id }）
    local S, s = S_(), W.sel
    if not S or S.phase ~= "plan" and S.phase ~= "scout" then return end
    local a = S.me.army
    local function at(x) if x.id then return Q.find(a, x.id) end return x.g, x.k end
    if S.phase == "scout" and t.id and not Q.find(a, t.id) then W.sel = nil; return try(false, "new") end
    if not s then if t.id or a[t.g][t.k] then W.sel = t end return end
    W.sel = nil
    if s.id and t.id and s.id ~= t.id then W.sel = t return end
    local g1, k1 = at(s)
    local g2, k2 = at(t)
    if g1 and g2 then
        if g1 == g2 and k1 == k2 then if S.phase == "plan" then try(D.edit(S, Q.drop(a, g1, k1))) end return end      -- 再点一次 = 收回
        local ok, why = D.edit(S, Q.move(a, g1, k1, g2, k2))
        try(ok, why == "steps" and a[g1][k1] and a[g2][k2] and D.shifted(S) < D.shift(S.me) and "swap" or why)
    elseif g1 or g2 then try(D.edit(S, g1 and Q.put(a, t.id, g1, k1) or Q.put(a, s.id, g2, k2))) end
end
-- 按下只记着，松开再看：没挪动 = 点了一下；挪到格子上 = 摆过去 / 对调；布阵时拖回编队 = 收回；拖到别处不算
function W.grab(t, x, y) W.drag = { t = t, x = x, y = y, at = clock() } end
function W.release(over)
    local S, d = S_(), W.drag
    W.drag = nil
    if not S or not d then return end
    if not d.moved then return W.pick(d.t) end
    W.sel = nil
    if not over then return end
    if over.back then
        local g, k = d.t.g, d.t.k
        if d.t.id then g, k = Q.find(S.me.army, d.t.id) end
        if g and S.phase == "plan" then try(D.edit(S, Q.drop(S.me.army, g, k))) end
        return
    end
    local g, k = d.t.g, d.t.k
    if d.t.id then g, k = Q.find(S.me.army, d.t.id) end
    if g == over.g and k == over.k then return end      -- 放回原处
    W.pick(d.t)
    if W.sel then W.pick(over) end
end
local function selected(S)      -- 选中的那只此刻在不在场上：组, 格, 棋子
    local s = W.sel
    if not s then return end
    if s.id then return Q.find(S.me.army, s.id) end
    return s.g, s.k, S.me.army[s.g][s.k]
end
function W.star() local S = S_(); local g, k, u = selected(S); if u then try(D.edit(S, Q.star(S.me.army, g, k))) end end
function W.drop() local S = S_(); local g, k, u = selected(S); if u then W.sel = nil; try(D.edit(S, Q.drop(S.me.army, g, k))) end end
function W.use(id)      -- 点技能：不用选对象的马上放
    local S = S_()
    local sk = SC.SK[id]
    if W.skill == id then W.skill, W.one = nil, nil; return end
    if S.me.used[id] then return try(false, "used") end
    if S.me.casts >= D.casts(S.me) then return try(false, "casts") end
    W.sel, W.one = nil, nil
    if sk.pick then W.skill = id else W.skill = nil; try(D.cast(S, id)) end
end
function W.aim(x)      -- 给技能选对象：组号 / 对方棋子
    local S = S_()
    local sk = W.skill and SC.SK[W.skill]
    if not sk then return end
    if sk.pick == "two" then
        if not W.one then W.one = x; return end
        if W.one == x then W.one = nil; return end
        x = { W.one, x }
    end
    if try(D.cast(S, W.skill, x)) then W.skill, W.one = nil, nil end
end
function W.go() local S = S_(); W.reset(); return try(D.ready(S)) end
function W.call() local _, _, _, on = B.duel(); B.setDuel(nil, nil, nil, not on) end
local function fixed() local S = S_(); return S and S.phase == "pick" and S.me.chosen and S.me or nil end      -- 开局选定了，等对手
local function choice() local p = fixed(); if p then return p.role, p.kit end return B.duel() end
function W.role(id) if not fixed() then try(B.setDuel(id)) end end
function W.kit(id) if not fixed() then try(B.setDuel(nil, id)) end end

-- ---------------------------------------------------------------- 画
local LINE = "8c7b5a"
local PICK = { group = { "选一组", "One group" }, two = { "选两组", "Two groups" }, piece = { "选棋子", "One piece" } }
local function aiming() local sk = W.skill and SC.SK[W.skill]; return sk and sk.pick, sk end
local function beat() return 0.5 + 0.5 * math.sin(clock() * 5.0) end      -- 呼吸：0–1
local function glow(U, x, y, w, h, hov, soft)      -- 能点的地方：金色铺底、粗框一明一暗；soft = 只是指着技能，先亮个位置
    local b = beat()
    U.K.rect(x, y, w, h, U.C("e0b25a", hov and 0.30 or soft and 0.07 or 0.10 + 0.10 * b))
    U.K.frame(x, y, w, h, U.C("f3cc77", (hov or soft) and (soft and 0.55 or 1.0) or 0.55 + 0.45 * b), soft and 2 or 4)
end
local function veil(U, x, y, w, h) U.K.rect(x, y, w, h, U.C("050403", 0.66)) end      -- 这会儿点不了的地方
local TINT = { "6e2f22", "5a4a26", "27455a" }
local function toast(U, x, y, w, al) if V.msg and clock() - V.msgAt < 2.5 then U.text(V.msg, x, y, w, 18, V.msgBad and U.COL.RED or U.COL.GOLD, al or 1) end end
local function frame(U, x, y, w, h, on, hov, dim)
    U.K.rect(x, y, w, h, U.C(on and "3a2c14" or hov and "2a241b" or "14110e", 0.88))
    U.K.frame(x, y, w, h, on and U.COL.GOLD or U.C(LINE, dim and 0.35 or 0.7), on and 3 or 2)
end
local function bonds(group)      -- 「剑阵 2 · 剑客 3」：只列生效的
    local t, n = {}, R.tally(group)
    for _, d in ipairs(R.TRAITS) do if (n[d.id] or 0) >= 2 then t[#t + 1] = T(d.name, d.en) .. " " .. n[d.id] end end
    return table.concat(t, " · ")
end
local function dragStep(U, S)      -- 每一页画完走一次：跟着鼠标画那只，松手就放下
    local d = W.drag
    if not d then return end
    if S.phase ~= "plan" and S.phase ~= "scout" or S.me.done or S.phase == "plan" and S.me.ready then W.drag = nil return end      -- 联机：ready 到侦察时还是 true
    local u = d.t.id and { id = d.t.id, star = 1 } or d.t.g and S.me.army[d.t.g][d.t.k]
    if d.t.id then local _, _, v = Q.find(S.me.army, d.t.id); u = v or u end
    if not V.track(U, d, u) then return end
    local over = W.over
    U.act(function() W.release(over) end, d.moved and "拖放" or "点棋子")
end
-- 相士：对手探了哪几组，直接写在自己的那组阵容上（12-29 用户）；三组都问的三组都写
local function probed(S)
    local t = { {}, {}, {} }
    for _, v in ipairs(S.foe.notes) do
        local a = v.arg
        local gs = v.sk.g and { v.sk.g } or type(a) == "number" and { a } or type(a) == "table" and a or type(a) == "string" and S.me.lock and { (Q.find(S.me.lock, a)) } or { 1, 2, 3 }
        for _, g in ipairs(gs) do if t[g] then t[g][#t[g] + 1] = v.sk.g and T(v.sk.name:match("^(.-)·") or v.sk.name, v.sk.en:match("^(.-):") or v.sk.en) or T(v.sk.name, v.sk.en) end end
    end
    return t
end
local SEE = { hold = 3.2 }
local function seeing(S)      -- 对手每探一次重新闪：返回还剩多少（1 → 0），闪完是 0
    if S.phase ~= "scout" or not SC.ROLE[S.me.role].gift.see or #S.foe.notes == 0 then SEE.S = nil return nil end
    if SEE.S ~= S or SEE.round ~= S.round or SEE.n ~= #S.foe.notes then SEE.S, SEE.round, SEE.n, SEE.at = S, S.round, #S.foe.notes, clock() end
    return math.max(0, 1 - (clock() - SEE.at) / SEE.hold)
end
local function mine(U, S, y)      -- 自己的三组，三列三行
    local on = seeing(S); local eyed = on and probed(S)
    local dg = W.drag and W.drag.moved and W.drag.t
    for g = 1, 3 do
        local x = 60 + (g - 1) * 378
        U.K.rect(x, y, 368, 326, U.C(TINT[g], 0.28))
        U.K.rect(x, y, 368, 4, U.C(TINT[g], 0.95))
        U.text(D.gname(g), x + 12, y + 22, 130, T(21, 18), U.COL.GOLD)
        U.text(T(R.count(S.me.army[g]) .. " 只 · 花费 ", R.count(S.me.army[g]) .. " · Cost ") .. Q.spent(S.me.army[g]), x + 156, y + 22, 200, 17, U.COL.PAPER, 2)
        local tag = eyed and #eyed[g] > 0 and T("被探：", "Scouted: ") .. table.concat(eyed[g], T("、", ", "))
        local tw = tag and math.min(348, math.max(120, U.K.tw(tag, T(15, 12)) + 18)) or 0      -- 红标按字数定宽，羁绊写在剩下的地方
        if tw < 280 then U.text(U.K.cut(bonds(S.me.army[g]), 14, 344 - tw), x + 12, y + 46, 344 - tw, 14, U.COL.MUTE) end
        if tag then      -- 相士：这组被对手单独探过
            U.K.frame(x - 2, y - 2, 372, 330, U.C("ff6a4a", on > 0 and 0.4 + 0.6 * beat() or 0.85), 3)
            U.K.rect(x + 360 - tw, y + 35, tw, 22, U.C("7a1f16", 0.95))
            U.text(U.K.cut(tag, T(15, 12), tw - 8), x + 364 - tw, y + 46, tw - 8, T(15, 12), U.C("ffe3a3", 1.0), 1)
        end
        for k = 1, Q.CELLS do
            local cx, cy = x + 8 + (k - 1) % 3 * 118, y + 62 + (k - 1) // 3 * 87
            local u = S.me.army[g][k]
            local on = W.sel and (W.sel.g == g and W.sel.k == k or u and W.sel.id == u.id)
            local hov, click = U.K.hit(cx, cy, 114, 83)
            if hov then W.over = { g = g, k = k } end
            frame(U, cx, cy, 114, 83, on or dg and hov, hov, not W.sel and not dg)
            if hov and u then W.hov = u.id end
            if u then V.piece(U, u, cx, cy, 114, 83) end
            if u and dg and (dg.id == u.id or dg.g == g and dg.k == k) then U.K.rect(cx + 2, cy + 2, 110, 79, U.C("0b0907", 0.7))      -- 正拖着的
            elseif u and on and S.phase == "plan" then U.text(T("再点收回", "Click: remove"), cx + 4, cy + 14, 106, T(13, 11), U.COL.GOLD, 2) end
            if click then W.grab({ g = g, k = k }, U.K.mx, U.K.my) end
        end
    end
end
local function roster(U, S, x, y, w, h, cols)      -- 自己的编队 16 只，上了场的变暗、写在哪组
    if U.K.over(x, y, w * cols, h * (#S.me.roster // cols)) then W.over = { back = true } end
    for i, id in ipairs(S.me.roster) do
        local cx, cy = x + (i - 1) % cols * w, y + (i - 1) // cols * h
        local g = Q.find(S.me.army, id)
        local hov, click = U.K.hit(cx, cy, w - 4, h - 4)
        if hov then W.hov = id end
        frame(U, cx, cy, w - 4, h - 4, W.sel and W.sel.id == id, hov, g)
        V.piece(U, { id = id, star = 1 }, cx, cy, w - 4, h - 4, h < 90)
        if g then U.K.rect(cx + 2, cy + 2, w - 8, h - 12, U.C("0b0907", 0.62)); U.text(T(Q.GROUPS[g][1], g == 1 and "Fwd" or g == 2 and "Mid" or "Back"), cx, cy + (h - 4) / 2, w - 4, 15, U.COL.GOLD, 1)
        elseif S.phase == "scout" then U.K.rect(cx + 2, cy + 2, w - 8, h - 8, U.C("050403", 0.8))      -- 锁定后不能换新
        elseif h >= 90 then U.text(tostring(R.UNIT[id].cost), cx + w - 30, cy + 16, 20, 17, U.COL.GOLD, 2) end
        if click then W.grab({ id = id }, U.K.mx, U.K.my) end
    end
end
local function icons(U, ids, x, y, s, cols, f)      -- 一排小头像；f(id) = 点了做什么。指着哪只记在 W.hov
    for i, id in ipairs(ids) do
        local cx, cy = x + (i - 1) % cols * s, y + (i - 1) // cols * s
        local hov, click = U.K.hit(cx, cy, s - 3, s - 3)
        if hov then W.hov = id end
        frame(U, cx, cy, s - 3, s - 3, f and hov, hov, not f)
        V.piece(U, { id = id, star = 1 }, cx, cy, s - 3, s - 3, true)
        if click and f then U.act(function() f(id) end, pname(id)) end
    end
end
local function quit(U, x, w)      -- 单人 = 退出；联机 = 弃权，点两次
    U.button(x, 782, w, 46, C.net and (V.sure() and T("确认弃权", "Confirm") or T("弃权", "Give up")) or T("退出", "Quit"), { size = 18, act = V.quit })
end
local function rival(U, S, x, w)      -- 对手是谁、什么职业、职业被动
    local r = SC.ROLE[S.foe.role]
    local f, job = r.gift, T("（", " (") .. T(r.name, r.en) .. T("）", ")")
    local jw = U.K.tw(job, T(22, 18)) + 6
    local name = U.K.cut(D.foeName(S), 24, w - jw)
    U.text(name, x, 134, w - jw, 24, U.COL.GOLD)
    U.text(job, x + math.min(w - jw, U.K.tw(name, 24) + 4), 134, jw, T(22, 18), U.COL.PAPER)
    U.text(U.K.cut(T(f.name .. "：" .. (f.foe or f.tip), f.en .. ": " .. (f.foeEn or f.tipEn)), T(15, 12), w), x, 168, w, T(15, 12), U.COL.GOLD)
end
local function asked(S, p, q)      -- p 探了 q 什么：「查账（后卫）、点星」；假的标出来（q 锁定的阵容亮了才知道）
    local t = {}
    for _, v in ipairs(p.notes) do
        local a = v.arg
        t[#t + 1] = T(v.sk.name, v.sk.en) .. (type(a) == "number" and T("（", " (") .. D.gname(a) .. T("）", ")") or type(a) == "table" and T("（", " (") .. D.gname(a[1]) .. T("、", ", ") .. D.gname(a[2]) .. T("）", ")") or type(a) == "string" and T("（", " (") .. pname(a) .. T("）", ")") or "")
            .. (S.phase == "result" and D.lied(q, v) and T("〔假〕", " [false]") or "")
    end
    return #t > 0 and table.concat(t, T("、", ", ")) or nil
end
local function seeFlash(U, S)      -- 刚探完：阵容中间弹一下
    local on = seeing(S)
    if not on or on <= 0 or W.drag then return end
    local a = math.min(1, on * 4)
    U.K.rect(260, 308, 734, 56, U.C("3d0f0a", 0.95 * a))
    U.K.frame(260, 308, 734, 56, U.C("ff6a4a", (0.55 + 0.45 * beat()) * a), 4)
    U.text(T("反窥 · 对手探查了你", "Counter-watch · you were scouted"), 260, 336, 734, T(28, 23), U.C("ffe3a3", a), 1)
end
local function topbar(U, S, sub)
    U.heading(T(string.format("第 %d 局  %d : %d", S.round, S.me.wins, S.foe.wins), string.format("Game %d  %d : %d", S.round, S.me.wins, S.foe.wins)), 60, 128, sub)
    U.text(T(string.format("军费 %d / %d", D.money(S) - Q.cost(S.me.army), D.money(S)), string.format("Funds %d / %d", D.money(S) - Q.cost(S.me.army), D.money(S))), 860, 130, 320, 24, U.COL.GOLD, 2)
end
local function chosen(U, S, x, y, w)      -- 选中的棋子：特点，升降星、下场
    local _, _, u = selected(S)
    local id = W.hov or u and u.id or W.sel and W.sel.id      -- 指着的先看
    if id ~= (u and u.id) then u = nil end
    if not id then
        for i, l in ipairs(U.K.wrap(T("拖动棋子布阵，或先点棋子再点格子。拖回编队收回。前排靠近对手，羁绊按组计算。", "Drag pieces into place, or click a piece and then a cell. Drag back to remove. The front row faces the foe. Bonds count per group."), T(16, 14), w - 10, 5)) do U.text(l, x, y + (i - 1) * 24, w, T(16, 14), U.COL.MUTE) end
        return
    end
    V.detail(U, id, u and u.star, x, y, w)
    if not u then return end
    local p = R.UNIT[id].cost * (R.MERGE - 1)
    U.button(x, 706, w / 2 - 6, 42, u.star >= 2 and string.format(T("降为 1 星 +%d", "To 1 star +%d"), p) or string.format(T("升为 2 星 -%d", "To 2 stars -%d"), p), { size = T(17, 14), act = W.star })
    U.button(x + w / 2 + 6, 706, w / 2 - 6, 42, T("收回", "Remove"), { size = 17, act = W.drop })
end
local function planPage(U, S)
    W.hov, W.over = nil, nil
    local wait = S.me.ready == true      -- 联机：锁定了，等对手
    topbar(U, S, wait and T("已锁定 · 等待对手", "Locked in · waiting for your rival") or "")
    V.timer(U, T("布阵", "Line-up"), D.left(S), Q.PLAN, 884, 782, 380, 46, wait)
    mine(U, S, 156)
    U.text(T(string.format("编队 · 已上阵 %d 只", Q.count(S.me.army)), string.format("Team · %d fielded", Q.count(S.me.army))), 60, 500, 500, 17, U.COL.GOLD)
    toast(U, 600, 500, 584, 2)
    roster(U, S, 60, 516, 141, 126, 8)
    local x, w = 1210, 330
    rival(U, S, x, w)
    U.text(T("对手编队", "Their team"), x, 206, w, 15, U.COL.MUTE)
    icons(U, S.foe.roster, x, 220, 41, 8)
    if S.round > 1 then
        U.text(T("对手上局阵容", "Their last line-up"), x, 322, w, 15, U.COL.MUTE)
        for g = 1, 3 do
            U.text(T(Q.GROUPS[g][1], g == 1 and "Fwd" or g == 2 and "Mid" or "Back"), x, 356 + (g - 1) * 48, 50, 16, U.COL.PAPER)
            local i = 0
            for k = 1, Q.CELLS do local u = S.foe.last[g][k]; if u then V.piece(U, u, x + 54 + i * 48, 334 + (g - 1) * 48, 44, 44, true); i = i + 1 end end
            U.text(tostring(Q.spent(S.foe.last[g])), x + w - 40, 356 + (g - 1) * 48, 40, 16, U.COL.GOLD, 2)
        end
    end
    if not (W.drag and W.drag.moved) then chosen(U, S, x, 506, w) end
    quit(U, 60, 120)
    U.button(340, 782, 180, 46, T("自动布阵", "Auto"), { size = 18, off = wait, act = function() W.reset(); D.auto(S) end })
    U.button(532, 782, 180, 46, T("沿用上局", "Same as last"), { size = 18, off = wait or S.round < 2, act = function() W.reset(); D.reuse(S) end })
    U.button(724, 782, 140, 46, T("清空", "Clear"), { size = 18, off = wait, act = function() W.reset(); D.clear(S) end })
    U.button(1280, 782, 260, 46, wait and T("等待对手", "Waiting") or T("锁定阵容", "Lock in"), { size = 22, kind = "main", off = wait or not Q.full(S.me.army), act = W.go })
    dragStep(U, S)
end
local function skillCard(U, S, sk, x, y, w, h)
    local used, on = S.me.used[sk.id], W.skill == sk.id
    local off = not D.canCast(S, sk)
    local hov, click = U.K.hit(x, y, w, h)
    frame(U, x, y, w, h, on, hov and not off, off)
    U.text(U.K.cut(T(sk.name, sk.en), T(19, 16), w - 84), x + 12, y + 20, w - 84, T(19, 16), off and U.COL.DIM or U.COL.GOLD)
    local p = PICK[sk.pick]
    if hov and not off then W.peek = sk.pick end
    U.text(used and T("已用", "Used") or on and T("再点取消", "Cancel") or p and T(p[1], p[2]) or "", x + w - 90, y + 20, 80, 14, on and U.COL.RED or off and U.COL.DIM or U.COL.MUTE, 2)
    for i, l in ipairs(U.K.wrap(T(sk.tip, sk.tipEn), T(15, 13), w - 24, 2)) do U.text(l, x + 12, y + 26 + i * 19, w - 24, T(15, 13), off and U.COL.DIM or U.COL.PAPER) end
    if click then U.act(function() W.use(sk.id) end, T(sk.name, sk.en)) end
end
local function foeGroup(U, S, g, x, y, w, h)      -- 对方一组：探到了什么、识破
    local pick = aiming()
    local aim = pick == "group" or pick == "two"
    local hov, click
    if aim then hov, click = U.K.hit(x, y, w, h) end
    local on = S.me.guess == g
    frame(U, x, y, w, h, on, hov, false)
    if aim then glow(U, x, y, w, h, hov or W.one == g) elseif not pick and (W.peek == "group" or W.peek == "two") then glow(U, x, y, w, h, false, true) end
    U.K.rect(x, y, 5, h, U.C(TINT[g], 0.95))
    U.text(D.gname(g), x + 16, y + 22, 120, T(20, 17), U.COL.GOLD)
    local n, cells = 0, nil
    for _, v in ipairs(S.me.notes) do
        local m = v.m[g]
        if v.m.cells and v.m.cells[g] then cells = v.m.cells[g] end
        if m then for _, l in ipairs(U.K.wrap(T(m[1], m[2]), T(16, 14), w - (cells and 90 or 32), 3)) do n = n + 1; if n <= 4 then U.text(l, x + 16, y + 32 + n * 21, w - 90, T(16, 14), U.COL.PAPER) end end end
    end
    if n == 0 then U.text(T("未知", "Unknown"), x + 16, y + 54, 200, T(16, 14), U.COL.DIM) end
    if cells then for k = 1, Q.CELLS do U.K.rect(x + w - 28 - (k - 1) % 3 * 17, y + 96 - (k - 1) // 3 * 17,      -- 对手面朝自己：前排画在下面，左右相反
        14, 14, cells[k] and U.COL.GOLD or U.C("ffffff", 0.1)) end end
    if aim then
        U.K.rect(x + w - 126, y + 6, 118, 34, U.C(W.one == g and "3a2c14" or "c99a45", W.one == g and 0.95 or 0.9))
        U.text(W.one == g and T("已选", "Chosen") or W.one and T("再选一组", "And this") or T("点选", "Pick"), x + w - 126, y + 23, 118, 17, W.one == g and U.COL.GOLD or U.C("1a130a", 1.0), 1)
        if click then U.act(function() W.aim(g) end, D.gname(g)) end
    elseif pick then veil(U, x, y, w, h)
    elseif S.call then U.button(x + w - 126, y + 6, 118, 34, on and T("已选定", "Called") or T("识破", "Call"), { size = 16, kind = on and "main" or nil, off = S.me.done == true, act = function() D.guess(S, g) end }) end
end
local function prompt(U, sk)      -- 选对象时：自己的阵容压暗，中间写明去点哪里。点暗处 = 取消
    local _, click = U.K.hit(60, 156, 1134, 406)
    if click then U.act(function() W.skill, W.one = nil, nil end, "取消选对象") end
end
local function promptText(U, sk)
    veil(U, 60, 156, 1134, 406)
    U.K.rect(260, 280, 734, 126, U.C("14110e", 0.96))
    U.K.frame(260, 280, 734, 126, U.COL.GOLD, 2)
    U.text(T(sk.name, sk.en), 290, 316, 560, 26, U.COL.GOLD)
    U.text(sk.pick == "piece" and T("点选右侧「对手编队」中的一只棋子", "Pick one piece from their team on the right") or sk.pick == "two" and (W.one and T("再点选一组，与", "Pick one more group to compare with ") .. D.gname(W.one) .. T("比较", "") or T("点选右侧对手的两组", "Pick two of their groups on the right")) or T("点选右侧对手的一组", "Pick one of their groups on the right"), 290, 354, 560, T(20, 17), U.COL.PAPER)
    U.text(T("点暗处取消", "Click the dark area to cancel"), 290, 386, 560, 14, U.COL.MUTE)
    local d = 8 * beat()
    for i = 0, 2 do U.text(">", 880 + i * 26 + d, 338, 40, 44, U.C("f3cc77", 0.45 + 0.25 * i)) end
end
local function scoutPage(U, S)
    W.hov, W.peek, W.over = nil, nil, nil
    if S.phase ~= "scout" or S.me.done then W.skill, W.one = nil, nil end
    local pick, sk = aiming()
    if W.focus ~= W.skill then      -- 手柄：焦点直接跳到能点的地方
        W.focus = W.skill
        local n = U.K.nav
        if pick and n and n.on and not n.mouse then n.x, n.y = 1300, pick == "piece" and 628 or 256 end
    end
    if pick then prompt(U, sk) end
    local used, max, wait = D.shifted(S), D.shift(S.me), S.net ~= nil and S.me.done == true
    local turn = not wait and S.me.casts >= D.casts(S.me)      -- 技能用完了：轮到换组
    topbar(U, S, wait and T("已确认 · 等待对手", "Confirmed · waiting for your rival") or T(string.format("换组 %d / %d", used, max), string.format("Regrouped %d / %d", used, max)))
    V.timer(U, T("侦察", "Scouting"), D.left(S), Q.SCOUT, 884, 782, 380, 46, wait)
    mine(U, S, 156)
    if turn and used < max then for g = 1, 3 do U.K.frame(56 + (g - 1) * 378, 152, 376, 334, U.C("f3cc77", 0.45 + 0.5 * beat()), 4) end end
    roster(U, S, 60, 490, 70.4, 72, 16)
    if pick then W.hov = nil; promptText(U, sk) else seeFlash(U, S) end
    U.text(T(string.format("技能 · 本局 %d / %d", S.me.casts, D.casts(S.me)), string.format("Skills %d / %d", S.me.casts, D.casts(S.me))), 60, 578, 200, 17, U.COL.GOLD)
    local mr = SC.ROLE[S.me.role]
    U.text(T(mr.name .. " · " .. mr.gift.name .. "：" .. mr.gift.tip, mr.en .. " · " .. mr.gift.en .. ": " .. mr.gift.tipEn), 270, 578, 420, T(15, 12), U.COL.PAPER)
    if V.msg and clock() - V.msgAt < 2.5 then toast(U, 700, 578, 484, 2)
    elseif mr.gift.see and #S.foe.notes == 0 then U.text(T("对手尚未探查", "Not scouted yet"), 700, 578, 484, T(15, 12), U.COL.MUTE, 2) end
    if not turn then for i, sk in ipairs(S.me.sk) do skillCard(U, S, sk, 60 + (i - 1) % 4 * 282, 594 + (i - 1) // 4 * 90, 276, 84) end end
    if turn then      -- 技能放完：这块换成换组的提示
        U.K.rect(260, 622, 734, 118, U.C("14110e", 0.8))
        U.K.frame(260, 622, 734, 118, U.COL.GOLD, 2)
        U.text(used < max and T("技能已用完 · 调整分组", "Skills spent · regroup") or T("换组名额已用完", "No more group changes"), 260, 654, 734, 24, U.COL.GOLD, 1)
        U.text(max - used == 1 and T("拖动棋子到别组的空格，还可换 1 只", "Drag a piece to an empty cell of another group: 1 left") or used < max and T(string.format("拖动棋子换到别组，还可换 %d 只", max - used), string.format("Drag pieces to another group: %d left", max - used)) or T("想重新换，点「撤销换组」", "Undo to choose again"), 260, 690, 734, T(18, 15), U.COL.PAPER, 1)
        U.text(T("同组内换位置不限，不能换新、改星级", "Moving within a group is free. No new pieces, no star changes"), 260, 718, 734, T(15, 13), U.COL.MUTE, 1)
    end
    local x, w = 1210, 330
    rival(U, S, x, w)
    for g = 1, 3 do foeGroup(U, S, g, x, 194 + (g - 1) * 130, w, 124) end
    U.text(pick == "piece" and T("点选一只棋子", "Pick one piece") or T("对手编队", "Their team"), x, 596, w, 15, pick == "piece" and U.COL.GOLD or U.COL.MUTE)
    if pick == "piece" then glow(U, x - 5, 605, w + 6, 90) elseif not pick and W.peek == "piece" then glow(U, x - 5, 605, w + 6, 90, false, true) end
    icons(U, S.foe.roster, x, 610, 41, 8, pick == "piece" and W.aim or nil)
    if pick and pick ~= "piece" then veil(U, x, 608, w, 84) end
    local all = {}
    for _, v in ipairs(S.me.notes) do if v.m.all then all[#all + 1] = T(v.m.all[1], v.m.all[2]) end end
    local _, _, u = selected(S)
    local look = not (W.drag and W.drag.moved) and (W.hov or u and u.id or W.sel and W.sel.id)
    if look then      -- 指着 / 选中的那只：名字、羁绊、特点
        local d = R.UNIT[look]
        U.text(U.K.cut(pname(look) .. "  " .. T(d.cost .. " 费 · ", "Cost " .. d.cost .. " · ") .. T(R.TRAIT[d.origin].name, R.TRAIT[d.origin].en) .. " · " .. T(R.TRAIT[d.job].name, R.TRAIT[d.job].en), T(16, 13), w), x, 706, w, T(16, 13), U.COL.GOLD)
        for i, l in ipairs(U.K.wrap(T(d.sk.tip, d.sk.tipEn), T(15, 13), w - 26, 2)) do U.text(l, x, 710 + i * 20, w, T(15, 13), U.COL.PAPER) end
    else for i, l in ipairs(U.K.wrap(#all > 0 and table.concat(all, "；") or S.call and T("猜对手花费最高的一组，猜中则对位伤害 +40%", "Call their most expensive group: your group facing it deals +40%") or T("点技能探查对手，再调整分组", "Use skills to scout them, then regroup"), T(16, 14), w - 26, 3)) do U.text(l, x, 688 + i * 21, w, T(16, 14), #all > 0 and U.COL.PAPER or U.COL.MUTE) end end
    quit(U, 60, 120)
    U.button(340, 782, 180, 46, T("撤销换组", "Undo"), { size = 18, off = wait or used == 0, act = function() W.reset(); D.undo(S) end })
    U.button(1280, 782, 260, 46, wait and T("等待对手", "Waiting") or (S.me.guess or not S.call) and T("开战", "Fight") or T("不识破，开战", "Fight, no call"), { size = T(22, 18), kind = "main", off = wait, act = W.go })
    dragStep(U, S)
end
local BY = { life = { "剩余生命较高者胜", "More life left wins" }, cost = { "花费较低者胜", "The cheaper line-up wins" }, coin = { "抽签决出", "Decided by lot" } }
local function resultPage(U, S)
    local e = S.end_
    local won, n = e.win == "a", { a = 0, b = 0, draw = 0 }
    for g = 1, 3 do local v = S.res[g]; if v then n[v.win] = n[v.win] + 1 end end
    local big = won and T("胜", "Won") or T("负", "Lost")
    U.text(big, 60, 150, 260, T(84, 64), won and U.COL.GOLD or U.COL.RED)
    local x0 = 60 + U.K.tw(big, T(84, 64)) + 30
    U.text(T(string.format("第 %d 局", S.round), "Game " .. S.round), x0, 130, 300, 28, U.COL.PAPER)
    U.text(T(string.format("三组 %d 胜 %d 负", n.a, n.b), string.format("Groups: %d won, %d lost", n.a, n.b)) .. (n.draw > 0 and T(string.format(" %d 平", n.draw), string.format(", %d drawn", n.draw)) or "")
        .. " · " .. (BY[e.by] and T(BY[e.by][1], BY[e.by][2]) or math.max(n.a, n.b) >= 2 and T("先胜两组者胜", "first to two groups wins") or T("胜组较多者胜", "more groups won wins")), x0, 170, 520, T(20, 17), U.COL.PAPER)
    U.text(U.K.cut(T("自己", "You"), 20, 200), 790, 150, 160, 22, U.COL.PAPER, 2)
    U.text(S.me.wins .. " : " .. S.foe.wins, 960, 150, 200, 56, U.COL.GOLD, 1)
    U.text(U.K.cut(D.foeName(S), 22, 220), 1170, 150, 220, 22, U.COL.PAPER)
    U.text(T("先胜 " .. S.need .. " 局", "First to " .. S.need), 1390, 150, 150, 18, U.COL.MUTE, 2)
    local function row(p, y, g, x, name)
        U.text(U.K.cut(name, 16, 280), x + 14, y, 280, 16, U.COL.PAPER)
        U.text(T("花费 ", "Cost ") .. Q.spent(p.army[g]), x + 320, y, 146, 16, U.COL.GOLD, 2)
        local i, s = 0, math.min(154, 460 // math.max(1, R.count(p.army[g])))
        for k = 1, Q.CELLS do local u = p.army[g][k]; if u then frame(U, x + 12 + i * s, y + 16, s - 6, 112, false, false, true); V.piece(U, u, x + 12 + i * s, y + 16, s - 6, 112); i = i + 1 end end
    end
    for g = 1, 3 do
        local x, r = 60 + (g - 1) * 500, S.res[g]
        U.K.rect(x, 216, 480, 440, U.C(TINT[g], 0.28))
        U.K.rect(x, 216, 480, 4, U.C(TINT[g], 0.95))
        U.text(D.gname(g), x + 14, 244, 200, 24, U.COL.GOLD)
        U.text(not r and T("未交战", "Not fought") or r.win == "a" and T("胜", "Won") or r.win == "b" and T("负", "Lost") or T("平", "Draw"), x + 300, 243, 166, r and T(42, 34) or 20, r and r.win == "a" and U.COL.GOLD or r and r.win == "b" and U.COL.RED or U.COL.MUTE, 2)
        row(S.foe, 276, g, x, D.foeName(S))
        row(S.me, 426, g, x, T("自己", "You"))
        local a = S.me.guess == g and (S.me.hit and T("识破成功", "Read right") or T("识破失败", "Read wrong")) or ""
        local b = S.foe.guess == g and (S.foe.hit and T("被对手识破", "They read you") or T("对手识破失败", "They read wrong")) or ""
        U.text(a, x + 14, 580, 220, 17, S.me.hit and U.COL.GOLD or U.COL.MUTE)
        U.text(b, x + 240, 580, 226, 17, S.foe.hit and U.COL.RED or U.COL.MUTE, 2)
        if r then U.text((r.late and T("时间到 · ", "Time up · ") or "") .. string.format(T("剩余生命 %d%% : %d%%", "Life left %d%% : %d%%"), math.floor(r.ra * 100 + 0.5), math.floor(r.rb * 100 + 0.5)), x + 14, 622, 452, 20, U.COL.PAPER) end
    end
    for i, l in ipairs({ { T("对手探查：", "They scouted: "), S.foe, S.me }, { T("己方探查：", "You scouted: "), S.me, S.foe } }) do
        U.text(U.K.cut(l[1] .. (asked(S, l[2], l[3]) or T("无", "nothing")), T(18, 15), 1480), 60, 660 + i * 32, 1480, T(18, 15), U.COL.PAPER)
    end
    quit(U, 60, 120)
    U.button(1280, 782, 260, 46, S.me.next and T("等待对手", "Waiting") or T(string.format("继续 %d", math.ceil(D.left(S))), string.format("Continue %d", math.ceil(D.left(S)))), { size = 22, kind = "main", off = S.me.next, act = W.go })
end
local function picks(U, y)      -- 角色四张；套组五张，每场开局付残页
    local role, kit = choice()
    U.text(T("角色", "Role"), 60, y, 200, 20, U.COL.GOLD)
    U.text(T("技能套组", "Skill kit"), 60, y + 124, 110, 20, U.COL.GOLD)
    U.text(T("每场开局时支付", "Paid at the start of each match"), T(156, 160), y + 125, 400, 15, U.COL.MUTE)
    V.pages(U, 616, y + 122)
    for i, r in ipairs(SC.ROLES) do
        local x = 60 + (i - 1) * 176
        local hov, click = U.K.hit(x, y + 16, 170, 84)
        frame(U, x, y + 16, 170, 84, role == r.id, hov)
        U.text(T(r.name, r.en), x, y + 46, 170, T(24, 19), U.COL.GOLD, 1)
        U.text(U.K.cut(T(r.sub, r.subEn), 14, 160), x + 5, y + 78, 160, 14, U.COL.PAPER, 1)
        if click then U.act(function() W.role(r.id) end, T(r.name, r.en)) end
    end
    for i, k in ipairs(SC.KITS) do
        local x, own = 60 + (i - 1) * 140.8, B.canKit(k.id) or kit == k.id
        local hov, click = U.K.hit(x, y + 140, 134.8, 84)
        frame(U, x, y + 140, 134.8, 84, kit == k.id, hov, not own)
        U.text(T(k.name, k.en), x, y + 170, 134.8, T(22, 15), own and U.COL.GOLD or U.COL.DIM, 1)
        U.text(k.price == 0 and T("免费", "Free") or T("残页 -", "Pages -") .. k.price, x, y + 202, 134.8, 15, own and U.COL.PAPER or U.COL.RED, 1)
        if click then U.act(function() W.kit(k.id) end, T(k.name, k.en)) end
    end
end
local function skillList(U, x, y, w)      -- 选中的角色 + 套组带进场的全部技能
    local role, kit = choice()
    U.box(x, y, w, 372)
    U.text(T("携带技能 · 每个一场一次", "Your skills · each works once per match"), x + 24, y + 28, w - 48, T(19, 16), U.COL.GOLD)
    local f = SC.ROLE[role].gift
    U.K.rect(x + 12, y + 48, w - 24, 34, U.C("3a2c14", 0.7))
    U.text(T("被动 · " .. f.name, "Passive: " .. f.en), x + 24, y + 65, 180, T(18, 13), U.COL.GOLD)
    U.text(T(f.tip, f.tipEn), x + 210, y + 65, w - 234, T(17, 14), U.COL.GOLD)
    for i, sk in ipairs(SC.skills(role, kit)) do
        U.text(U.K.cut(T(sk.name, sk.en), T(18, 14), 176), x + 24, y + 67 + i * 35, 176, T(18, 14), U.COL.GOLD)
        U.text(U.K.cut(T(sk.tip, sk.tipEn), T(17, 14), w - 234), x + 210, y + 67 + i * 35, w - 234, T(17, 14), U.COL.PAPER)
    end
end
local RULES = {
    { "军费内任选棋子，分三组上阵，每组一至五只", "Spend your funds on three groups of one to five" },
    { "锁定后放技能探查对手，再将一只棋子换组", "After locking in, scout them, then move one piece to another group" },
    { "猜中对手花费最高的一组，对位伤害 +40%", "Call their most expensive group: +40% damage against it" },
    { "三组依次交战，赢两组拿下一局", "The groups fight in turn. Two wins take the game" },
}
local function squad(U, ids)      -- 这一场带的十六只
    for i, id in ipairs(ids) do
        local x = 60 + (i - 1) * 92.6
        U.K.rect(x, 626, 88, 118, U.C("14110e", 0.8))
        V.piece(U, { id = id, star = 1 }, x, 626, 88, 88, true)
        local d = R.UNIT[id]
        local h1, h2 = T(d.name, ""):match("^(.-：)(.+)$")
        for j, l in ipairs(h2 and { h2 } or U.K.wrap(T(d.name, d.short), T(13, 11), 84, 2)) do U.text(l, x + 2, 708 + j * 15, 84, T(13, 11), U.COL.PAPER, 1) end
    end
end
local function rules(U, call)
    U.box(60, 160, 698, 170)
    for i, r in ipairs(RULES) do U.text(T(r[1], r[2]), 90, 154 + i * 36, 650, T(19, 16), i == 3 and not call and U.COL.DIM or U.COL.PAPER) end
end
local function pickPage(U, S)      -- 开局：选角色和套组，三十秒
    local wait = S.me.chosen == true
    U.heading(T("选择角色与套组", "Choose your role & kit"), 60, 128, T("对手  ", "Rival  ") .. U.K.cut(D.foeName(S), 24, 400))
    rules(U, S.call)
    picks(U, 354)
    skillList(U, 790, 160, 750)
    toast(U, 1100, 558, 440, 2)
    U.text(T("本场编队", "Your team"), 60, 608, 300, 20, U.COL.GOLD)
    squad(U, S.me.roster)
    quit(U, 60, 160)
    V.timer(U, T("选择", "Choose"), D.left(S), D.PICK, 884, 782, 380, 46, wait)
    U.button(1280, 782, 260, 46, wait and T("等待对手", "Waiting") or T("确定", "Confirm"), { size = 22, kind = "main", off = wait, act = W.go })
end
local function startPage(U)
    local _, _, best, call = B.duel()
    if V.setup then U.heading(T("角色与编队", "Role & Team"), 60, 128, T("开局后还有三十秒可换角色和套组", "You get 30 seconds to change role and kit once the match starts"))
    else
        U.heading(T("自走棋", "Auto Chess"), 60, 128, T("单人 · 对阵一名电脑", "Solo · one computer rival"))
        V.modes(U)
    end
    rules(U, call)
    picks(U, 354)
    skillList(U, 790, 160, 750)
    toast(U, 1100, 558, 440, 2)
    U.text(T("本场编队 " .. B.sel(), "Team " .. B.sel()), 60, 608, 300, 20, U.COL.GOLD)
    squad(U, B.roster())
    local function back() local to = V.backTo or V.back; V.page, V.setup, V.backTo = nil, nil, nil; ui.go(to) end
    local function team() V.page, V.tsel, V.teamBack = "team", nil, "trio" end
    if V.setup then      -- 房间里：赛制、识破在房间页，由房主定
        U.button(60, 782, 260, 46, T("返回房间", "Back to the room"), { size = 20, kind = "main", act = back })
        U.button(336, 782, 220, 46, T("编队与棋谱", "Teams & Pieces"), { size = 20, act = team })
        return
    end
    U.button(60, 782, 260, 46, C.want and T("场景载入中", "Loading") or T("开始", "Start"), { size = 20, kind = "main", off = C.want ~= nil, act = function() C.play("trio") end })
    U.button(336, 782, 220, 46, T("编队与棋谱", "Teams & Pieces"), { size = 20, act = team })
    for i, n in ipairs({ 3, 5 }) do U.button(790 + (i - 1) * 172, 782, 164, 46, n == 3 and T("三局两胜", "Best of 3") or T("五局三胜", "Best of 5"), { size = 18, kind = best == n and "main" or nil, act = function() B.setDuel(nil, nil, n) end }) end
    U.button(1134, 782, 164, 46, call and T("识破：开", "Calls: on") or T("识破：关", "Calls: off"), { size = 18, act = W.call })      -- 试玩对比用：只靠调整够不够好玩
    U.button(1380, 782, 160, 46, T("返回", "Back"), { size = 20, act = back })
end
local function fightPage(U, S)
    U.heading(T(string.format("第 %d 局  %d : %d", S.round, S.me.wins, S.foe.wins), string.format("Game %d  %d : %d", S.round, S.me.wins, S.foe.wins)), 60, 128, D.foeName(S))
    U.box(60, 160, 480, 210)
    for g = 1, 3 do
        local r = S.res and S.res[g]
        U.text(D.gname(g), 90, 154 + g * 48, 200, 20, g == S.g and U.COL.GOLD or U.COL.PAPER)
        U.text(r and (r.win == "a" and T("胜", "Won") or r.win == "b" and T("负", "Lost") or T("平", "Draw")) or g == S.g and (S.phase == "hold" and T("等待对手战场", "Their arena") or T("交战中", "Fighting")) or "", 340, 154 + g * 48, 170, 20, r and r.win == "b" and U.COL.RED or U.COL.GOLD, 2)
    end
    U.button(60, 782, 260, 46, T("继续观战", "Keep watching"), { size = 20, kind = "main", act = function() ui.close(V.id, "继续观战") end })
    V.hostBtn(U, 336)
    quit(U, 1380, 160)
end
local function lobbyPage(U, S)      -- 联机：进场了，等对手
    U.heading(T("三阵对决", "Triple Clash"), 60, 128, S.phase == "load" and T("棋子载入中", "Loading pieces") or T("等待对手进入场地", "Waiting for your rival"))
    U.box(60, 160, 698, 100)
    U.text(T("对手  ", "Rival  ") .. U.K.cut(D.foeName(S), 24, 540), 90, 210, 640, 24, U.COL.GOLD)
    quit(U, 1380, 160)
end
local ENDED = { left = { "对手已离开", "Your rival left" }, quit = { "已弃权", "You gave up" }, ver = { "双方版本不一致", "Version mismatch" }, bad = { "对手数据异常", "Bad data from your rival" }, silent = { "对手未响应", "No reply from your rival" } }
local function overPage(U, S)
    local void = S.why and S.why ~= "left" and S.why ~= "quit" or S.why == "left" and S.round == 0      -- 不算输赢
    local big = void and T("对决取消", "Match cancelled") or S.win and T("对决胜利", "Victory") or T("对决落败", "Defeat")
    U.text(big, 60, 118, 500, 50, S.win and not void and U.COL.GOLD or void and U.COL.PAPER or U.COL.RED)
    U.text(S.me.wins .. " : " .. S.foe.wins .. "  " .. D.foeName(S) .. (S.why and "    " .. T(ENDED[S.why][1], ENDED[S.why][2]) or ""), 60 + U.K.tw(big, 50) + 28, 124, 1000, 26, U.COL.PAPER)
    U.box(60, 160, 698, 120)
    U.text(T("残页 +" .. S.pages, "Pages +" .. S.pages) .. (S.daily > 0 and T("  含每日首胜", "  first win of the day included") or ""), 90, 200, 640, 24, U.COL.GOLD)
    U.text(T("现有残页 " .. B.pages(), "Pages: " .. B.pages()), 90, 244, 640, 18, U.COL.PAPER)
    picks(U, 354)
    skillList(U, 790, 160, 750)
    toast(U, 1100, 558, 440, 2)
    if C.net then
        if C.net.isHost() then U.button(60, 782, 260, 46, T("返回房间", "Back to the room"), { size = 20, kind = "main", act = function() C.net.finish("房主结束") end })
        else U.text(T("等待房主返回房间", "Waiting for the host"), 60, 804, 800, 20, U.COL.MUTE) end
        return
    end
    U.button(60, 782, 260, 46, T("再来一场", "Play again"), { size = 20, kind = "main", act = C.again })
    U.button(1380, 782, 160, 46, T("退出", "Quit"), { size = 20, act = C.quit })
end
function W.draw(U)
    local S = S_()
    if not S then return startPage(U) end
    if S.phase == "pick" then return pickPage(U, S) end
    if S.phase == "plan" then return planPage(U, S) end
    if S.phase == "scout" then return scoutPage(U, S) end
    if S.phase == "result" then return resultPage(U, S) end
    if S.phase == "over" then return overPage(U, S) end
    if S.round == 0 then return lobbyPage(U, S) end
    return fightPage(U, S)
end
-- 图形界面画不了时的文字面板：能打完一场，不能细调
function W.items(row, T_)
    local S = S_()
    if S.phase == "pick" and not S.me.chosen then
        local role, kit = B.duel()
        for _, r in ipairs(SC.ROLES) do row((r.id == role and "> " or "") .. T_("角色：", "ROLE: ") .. T_(r.name, r.en), function() W.role(r.id) end) end
        for _, k in ipairs(SC.KITS) do row((k.id == kit and "> " or "") .. T_("套组：", "KIT: ") .. T_(k.name, k.en) .. (k.price > 0 and T_("（残页 -", " (PAGES -") .. k.price .. T_("）", ")") or ""), function() W.kit(k.id) end) end
        row(T_("确定", "CONFIRM"), W.go)
    elseif S.net and (S.phase == "plan" and S.me.ready or S.phase == "scout" and S.me.done or S.phase == "result" and S.me.next or S.round == 0 and S.phase ~= "over") then row(T_("等待对手", "WAITING FOR YOUR RIVAL"))
    elseif S.phase == "plan" then
        row(T_(string.format("第 %d 局 · 已上阵 %d 只", S.round, Q.count(S.me.army)), string.format("GAME %d · FIELDED %d", S.round, Q.count(S.me.army))))
        row(T_("自动布阵", "AUTO LINE-UP"), function() D.auto(S) end)
        row(T_("锁定阵容", "LOCK IN"), W.go)
    elseif S.phase == "scout" then
        for _, sk in ipairs(S.me.sk) do
            if D.canCast(S, sk) then
                for _, a in ipairs(sk.pick == "group" and { 1, 2, 3 } or sk.pick == "two" and { { 1, 2 }, { 1, 3 }, { 2, 3 } } or sk.pick == nil and { false } or {}) do
                    row(T_(sk.name, sk.en) .. (type(a) == "number" and " · " .. D.gname(a) or type(a) == "table" and " · " .. D.gname(a[1]) .. " / " .. D.gname(a[2]) or ""), function() D.cast(S, sk.id, a or nil) end)
                end
            end
        end
        for g = 1, S.call and 3 or 0 do
            local t = {}
            for _, v in ipairs(S.me.notes) do if v.m[g] then t[#t + 1] = T_(v.m[g][1], v.m[g][2]) end end
            row((S.me.guess == g and T_("已识破：", "CALLED: ") or T_("识破：", "CALL: ")) .. D.gname(g) .. " " .. table.concat(t, " · "), function() D.guess(S, g) end)
        end
        row(T_("开战", "FIGHT"), W.go)
    elseif S.phase == "result" then row(T_("继续", "CONTINUE"), W.go)
    elseif S.phase == "over" then
        row(S.why and T_(ENDED[S.why][1], ENDED[S.why][2]) or S.win and T_("对决胜利", "VICTORY") or T_("对决落败", "DEFEAT"))
        if not C.net then row(T_("再来一场", "PLAY AGAIN"), C.again) elseif C.net.isHost() then row(T_("返回房间", "BACK TO THE ROOM"), function() C.net.finish("房主结束") end) end
    end
end
return W
end
