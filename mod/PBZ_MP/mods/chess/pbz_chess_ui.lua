-- pbz_chess_ui.lua —— 自走棋的界面：开始页、棋盘 / 商店、战斗时的退出页、终局（docs/AUTOCHESS.md）
-- 拖动棋子 = 摆放；也能先点棋子再点格子（手柄走这条）。V = require("pbz_chess_ui")({ C, R, ui, T, owner, clock })
return function(o)
local C, R, ui, T, B = o.C, o.R, o.ui, o.T, o.B
local V = { sel = nil }
local clock = o.clock
local WHY = {
    gold = { "金币不足", "NOT ENOUGH GOLD" }, bench = { "备战席已满", "BENCH FULL" }, pop = { "上阵人数已满", "TEAM FULL" }, max = { "人口已满", "MAX LEVEL" },
    boss = { "五费棋子只能上阵一名", "ONLY ONE 5-COST PIECE" }, plan = { "阵型最多六名", "SIX PIECES AT MOST" }, team = { "尚未加入编队", "NOT IN THE TEAM" },
    cost = { "该费用名额已满", "NO SLOT LEFT FOR THIS COST" }, kin = { "同一阵营最多五名", "FIVE PER ORIGIN AT MOST" }, lock = { "尚未解锁", "LOCKED" }, pages = { "残页不足", "NOT ENOUGH PAGES" },
}
local function note(zh, en, bad) V.msg, V.msgAt, V.msgBad = T(zh, en), clock(), bad end
local function try(ok, why)
    if not ok and WHY[why] then note(WHY[why][1], WHY[why][2], true) end
    return ok
end
local function P() local S = C.state(); return S and S.P end
local function prepping() local S = C.state(); return S ~= nil and S.phase == "prep" end
local function nameOf(u) local d = R.UNIT[u.id]; return T(d.name, d.en) end
local function stars(n) return string.rep("★", n) end

-- ---------------------------------------------------------------- 动作（图形界面和文字面板共用）
function V.buy(i)
    if not prepping() then return end
    local ok, r = R.buy(P(), i)
    if try(ok, r) and r == 2 then note("升至 2 星", "UPGRADED TO 2 STARS") end
end
function V.pick(where, c)      -- 点格子
    if not prepping() then return end
    local s = V.sel
    if s and P()[s.where][s.c] then
        V.sel = nil
        if s.where == where and s.c == c then return V.recall(where, c) end      -- 再点一次 = 收回
        try(R.move(P(), s.where, s.c, where, c))
    elseif P()[where][c] then V.sel = { where = where, c = c }
    else V.sel = nil end
end
function V.recall(where, c)      -- 场上的收回备战席；席上的不动
    if where ~= "board" or not prepping() then return end
    for i = 1, R.BENCH do if not P().bench[i] then return try(R.move(P(), "board", c, "bench", i)) end end
    try(false, "bench")
end
-- 按下只记着，松开再看：没挪动 = 点了一下；挪到格子上 = 摆过去 / 对换；拖回备战席 = 收回；拖到商店 = 出售；拖到别处不算
function V.grab(t, x, y) V.drag = { t = t, x = x, y = y, at = clock() } end
function V.release(over)
    local d = V.drag
    V.drag = nil
    if not d then return end
    local t = d.t
    if t.id or t.plan then      -- 编队页：名单里的棋子 / 阵型格
        if not d.moved then
            if t.id then V.tap(t.id) else V.setPlan(t.plan) end
            return
        end
        local id = t.id or B.plan()[t.plan]
        if not id then return end
        if not (over and over.plan) then if t.plan then B.setPlan(t.plan, nil) end return end      -- 阵型里的拖出去 = 撤下
        local was = B.plan()[over.plan]
        if was == id then return end
        if not B.has(id) and not try(B.toggle(id)) then return end      -- 拖进阵型顺带入队
        if try(B.setPlan(over.plan, id)) and t.plan and was then B.setPlan(t.plan, was) end      -- 对换
        return
    end
    if not prepping() then return end
    if not d.moved then return V.pick(t.where, t.c) end
    V.sel = nil
    if not over or not P()[t.where][t.c] then return end
    if over.sell then V.sel = t; return V.sell() end
    if over.c then try(R.move(P(), t.where, t.c, over.where, over.c)) elseif over.back then V.recall(t.where, t.c) end
end
-- 画完一页走一次：跟着鼠标画那只，松手返回 true。d = { x, y, at }，u = 拖的那只（空格 = nil）。三阵对决也用
function V.track(U, d, u, small)
    local K = U.K
    if u and K.mx and d.x and (math.abs(K.mx - d.x) > 10 or math.abs(K.my - d.y) > 10) then d.moved = true end
    d.held = d.held or K.held
    local pad = K.nav and K.nav.on and not K.nav.mouse
    if not K.held and (d.held or pad or clock() - d.at > 0.12) then return true end      -- 点击的钩子会比按下状态早一拍
    if u and d.moved and K.mx then      -- 拖出窗口外：读不到鼠标
        local w, h = small and 72 or 114, 83
        K.rect(K.mx - w / 2, K.my - 42, w, h, U.C("3a2c14", 0.9)); K.frame(K.mx - w / 2, K.my - 42, w, h, U.COL.GOLD, 3)
        V.piece(U, u, K.mx - w / 2, K.my - 42, w, h, small)
    end
end
local function dragging() return V.drag and V.drag.moved and V.drag.t or nil end
local function dragStep(U, u, small)
    local d, over = V.drag, V.over
    if d and V.track(U, d, u, small) then U.act(function() V.release(over) end, d.moved and "拖放" or "点棋子") end
end
function V.sell()
    local s = V.sel
    if not (prepping() and s) then return end
    local ok, g = R.sell(P(), s.where, s.c)
    if ok then note(string.format("金币 +%d", g), string.format("GOLD +%d", g)) end
    V.sel = nil
end
function V.reroll() if prepping() then try(R.reroll(P())) end end
function V.xp() if prepping() then try(R.buyXp(P())) end end
function V.arrange() if prepping() then V.sel = nil; R.arrange(P(), P().plan or {}) end end
function V.unlock(id) if try(B.unlock(id)) then note("已解锁", "UNLOCKED") end end
function V.member(id) try(B.toggle(id)) end
function V.tap(id)      -- 编队页点棋子：解锁了的点一下入队、再点移出（12-29 用户）；没解锁的选中，看价钱
    if not B.owns(id) then V.tsel = V.tsel ~= id and id or nil return end
    V.member(id)
    V.tsel = V.teamBack ~= "trio" and B.has(id) and id or nil      -- 刚入队的接着点阵型格就能摆，手柄走这条
end
function V.setPlan(c)
    if B.plan()[c] and (not V.tsel or B.plan()[c] == V.tsel) then B.setPlan(c, nil)
    elseif V.tsel then try(B.setPlan(c, V.tsel)) end
end
function V.sure() return V.quitAt ~= nil and clock() - V.quitAt < 5.0 end
function V.quit()      -- 联机里是弃权，要点两次
    if not C.net then return C.quit() end
    if V.sure() then V.quitAt = nil; C.net.giveUp("弃权") else V.quitAt = clock() end
end
function V.lock() if prepping() then P().lock = not P().lock end end

-- ---------------------------------------------------------------- 画
local LINE = "8c7b5a"      -- 格子边线
local COST = { "b9b2a2", "7fb08a", "5f93c4", "a678c9", "d9a94e" }
local function piece(U, u, x, y, w, h, small)      -- 一只棋子：头像 + 名字 + 星
    local d = R.UNIT[u.id]
    local s = small and math.min(w, h) - 6 or h - (h > 90 and 30 or 26)
    U.img(d.icon, x + (w - s) / 2, y + 3, s, s, U.C("ffffff", 0.95))
    U.K.rect(x + 1, y + h - 4, w - 2, 3, U.C(COST[d.cost], 0.9))
    if small then
        if u.star > 1 then U.text(stars(u.star), x, y + h - 12, w, 11, U.COL.GOLD, 1) end
        return
    end
    U.text(U.K.cut(T(d.name, d.short), T(15, 13), w - 8), x + 4, y + h - 16, w - 8, T(15, 13), U.COL.PAPER, 1)
    if u.star > 1 then U.text(stars(u.star), x + 6, y + 14, w - 12, 16, U.COL.GOLD) end
end
local function cell(U, where, c, x, y, w, h)
    local K, L = U.K, U.COL
    local u = P()[where][c]
    local sel = V.sel and V.sel.where == where and V.sel.c == c
    local hov, click = K.hit(x, y, w, h)
    K.rect(x, y, w, h, U.C(sel and "3a2c14" or hov and "2a241b" or "14110e", 0.86))
    K.frame(x, y, w, h, sel and L.GOLD or U.C(LINE, V.sel and 0.95 or 0.6), sel and 3 or 2)      -- 1 像素的线在缩小的窗口里会整条不见，所以都画 2；选中了棋子就提亮能放的格子
    local dg = dragging()
    if hov then V.over = { where = where, c = c } end
    if u then
        piece(U, u, x, y, w, h)
        if dg and dg.where == where and dg.c == c then K.rect(x + 2, y + 2, w - 4, h - 4, U.C("0b0907", 0.7))      -- 正拖着的
        elseif sel and where == "board" then K.rect(x + w - T(62, 84), y + 4, T(58, 80), 20, U.C("14110e", 0.85)); U.text(T("再点收回", "Click: remove"), x + 4, y + 14, w - 11, T(13, 11), L.GOLD, 2) end
    end
    if click then V.grab({ where = where, c = c }, K.mx, K.my) end
end
-- 倒计时：大数字 + 走短的条；最后 10 秒变红、每秒跳一下。quiet = 自己已经好了，不催。扁的（h < 80）排成一行
V.HURRY = 10
function V.timer(U, label, left, total, x, y, w, h, quiet)
    local K, L = U.K, U.COL
    local n = math.ceil(left)
    local hot = not quiet and left <= V.HURRY
    local k = hot and left % 1.0 or 0      -- 每一秒从 1 落到 0
    local col = hot and U.C(n <= 5 and "ff6a4a" or "f0915a") or quiet and L.DIM or L.GOLD
    K.rect(x, y, w, h, U.C(hot and "4a140c" or "14110e", hot and 0.45 + 0.5 * k or 0.7))
    K.frame(x, y, w, h, hot and U.C("ff6a4a", 0.55 + 0.45 * k) or U.C(LINE, 0.6), hot and 4 or 2)
    local wide = h < 80
    local s = math.floor((wide and 34 or 84) * (1 + (wide and 0.15 or 0.25) * k))
    if wide then
        U.text(label, x + 16, y + h / 2 - 2, w * 0.55, 18, hot and L.PAPER or L.MUTE)
        U.text(tostring(n), x + w * 0.5, y + h / 2 - 2, w * 0.5 - 16, s, col, 2)
    else
        U.text(label, x, y + 22, w, 20, hot and L.PAPER or L.MUTE, 1)
        U.text(tostring(n), x, y + h / 2 + 8, w, s, col, 1)
    end
    K.rect(x + 4, y + h - 8, (w - 8) * math.max(0, math.min(1, left / total)), 4, col)
end
local function zone(U, y, h, tint, name, tip)      -- 一个区：底色 + 名字 + 一句用途
    local w = 856
    U.K.rect(332, y, w, h, U.C(tint, 0.55))
    U.K.rect(332, y, 4, h, U.C(LINE, 0.9))
    U.text(name, 346, y + 15, 250, 19, U.COL.GOLD)
    U.text(tip, 600, y + 15, 574, T(16, 14), U.COL.MUTE, 2)
end
local ROW = { { "前排", "Front", "6e2f22" }, { "中排", "Mid", "5a4a26" }, { "后排", "Rear", "27455a" } }
local function traits(U, x, y, w)
    local L = U.COL
    local n = R.tally(P().board)
    U.text(T("羁绊", "Bonds"), x, y, w, 22, L.GOLD)
    y = y + 32
    local any = false
    for pass = 1, 2 do      -- 生效的在前、带效果，没生效的只写一行
        for _, t in ipairs(R.TRAITS) do
            local k = n[t.id] or 0
            local tier = R.tier(k)
            if k > 0 and (tier > 0) == (pass == 1) and y < 560 then
                any = true
                U.text(string.format("%s  %d / %d", T(t.name, t.en), k, tier > 0 and R.TIERS[2] or R.TIERS[1]), x, y, w, 18, tier > 0 and L.GOLD or L.DIM)
                if tier > 0 then
                    for i, l in ipairs(U.K.wrap(R.traitTip(t, tier, T("zh", "en") == "en"), 14, w, 2)) do U.text(l, x, y + 3 + i * 17, w, 14, L.PAPER) end
                    y = y + 60
                else y = y + 25 end
            end
        end
    end
    if not any then U.text(T("两名同类棋子生效", "Two of a kind to activate"), x, y, w, T(16, 14), L.DIM) end
end
local function kin(d) return string.format("%s · %s", T(R.TRAIT[d.origin].name, R.TRAIT[d.origin].en), T(R.TRAIT[d.job].name, R.TRAIT[d.job].en)) end
local function detail(U, id, star, x, y, w)      -- 名字、羁绊、特点。返回写到哪
    local d, L = R.UNIT[id], U.COL
    U.text(U.K.cut(T(d.name, d.en) .. "  " .. (star and stars(star) or T(d.cost .. " 费", "Cost " .. d.cost)), T(20, 15), w), x, y, w, T(20, 15), L.GOLD)
    U.text(kin(d), x, y + 24, w, 15, L.PAPER)
    U.text((d.sk.on == "full" and T("绝技 ", "Ultimate: ") or T("特点 ", "Trait: ")) .. T(d.sk.name, d.sk.en), x, y + 47, w, 16, L.GOLD)
    local l = U.K.wrap(T(d.sk.tip, d.sk.tipEn), T(15, 13), w, 3)
    for i, v in ipairs(l) do U.text(v, x, y + 48 + i * 18, w, T(15, 13), L.PAPER) end
    return y + 60 + #l * 18
end
local function standings(U, x, y, w)
    local S, L = C.state(), U.COL
    local list = { { T("自己", "You"), S.P.hp, true } }
    for i, b in ipairs(S.bots) do list[#list + 1] = { C.nameOf(b), b.hp, false, i == S.foe } end
    for i, v in ipairs(list) do
        local yy = y + (i - 1) * (#list > 3 and 33 or 40)
        U.text(U.K.cut(v[1], 18, w - 70), x, yy, w - 70, 18, v[2] <= 0 and L.DIM or v[4] and L.RED or L.PAPER)
        U.text(v[2] > 0 and tostring(v[2]) or T("出局", "Out"), x + w - 64, yy, 64, 18, v[2] <= 0 and L.DIM or L.GOLD, 2)
        U.K.rect(x, yy + 14, w, 4, U.C("ffffff", 0.08))
        if v[2] > 0 then U.K.rect(x, yy + 14, w * v[2] / R.HP, 4, U.C(v[3] and "7fb08a" or "b5503c", 0.9)) end
    end
end
local function right(U, x, w)
    local S, L = C.state(), U.COL
    local foe = S.bots[S.foe]
    U.text(foe.pid and T("本回合对手 · 上回合阵容", "Opponent · last line-up") or T("本回合对手", "Opponent"), x, 184, w, 16, L.MUTE)
    U.text(U.K.cut(C.nameOf(foe), 24, w), x, 210, w, 24, L.GOLD)
    local b, cw = C.peek(foe), w / R.COLS      -- 联机时别人的阵容是上一回合的
    for c = 1, R.CELLS do      -- 对手看过来，前排画在下面
        local row, col = R.rowCol(c)
        local cx, cy = x + (R.COLS - col) * cw, 232 + (R.ROWS - row) * 52
        U.K.rect(cx + 1, cy + 1, cw - 2, 50, U.C("14110e", 0.86))
        U.K.frame(cx + 1, cy + 1, cw - 2, 50, U.C(LINE, 0.45), 2)
        if b[c] then piece(U, b[c], cx + 1, cy + 1, cw - 2, 50, true) end
    end
    standings(U, x, 420, w)
    local s = V.sel
    local u = s and P()[s.where][s.c]
    if dragging() then U.text(T("拖回备战席收回，拖到商店出售", "Bench: take back. Shop: sell"), x, 588, w, T(16, 13), L.DIM)
    elseif V.hov then detail(U, V.hov, nil, x, 562, w)
    elseif u then
        detail(U, u.id, u.star, x, 562, w)
        U.button(x, 686, w, 40, string.format(T("出售 +%d", "Sell +%d"), R.price(u)), { size = 18, act = V.sell })
    else U.text(T("拖动棋子摆放，或先点棋子再点格子", "Drag a piece, or pick it, then a cell"), x, 588, w, T(16, 14), L.DIM) end
end
local function wanted(id)      -- 阵型里要的，还没到 2 星
    local p, need = P(), false
    for _, v in pairs(p.plan or {}) do if v == id then need = true end end
    if need then for _, w in ipairs({ p.board, p.bench }) do for _, u in pairs(w) do if u.id == id and u.star >= 2 then return false end end end end
    return need
end
local function shop(U, x, y, w, h)
    local K, L = U.K, U.COL
    V.hov = nil
    local cw = w / R.SHOP
    for i = 1, R.SHOP do
        local id, cx = P().shop[i], x + (i - 1) * cw
        local hov, click = K.hit(cx + 3, y, cw - 6, h)
        K.rect(cx + 3, y, cw - 6, h, U.C(hov and id and "2a241b" or "14110e", 0.9))
        K.frame(cx + 3, y, cw - 6, h, P().lock and L.GOLD or U.C(LINE, 0.6), 2)
        if id then
            if hov and not dragging() then V.hov = id end
            if wanted(id) then K.frame(cx + 3, y, cw - 6, h, L.GOLD, 3); U.text(T("编队", "Plan"), cx + 8, y + 12, 60, 14, L.GOLD) end
            local d = R.UNIT[id]
            local can = P().gold >= d.cost
            local is = T(h - 16, h - 38)
            U.img(d.icon, cx + 8, y + (h - is) / 2, is, is, U.C("ffffff", can and 0.95 or 0.4))
            local tx, tw = cx + is + 16, cw - is - 26
            for k, l in ipairs(K.wrap(T(d.name, d.short), T(16, 13), tw, 3)) do U.text(l, tx, y + 4 + k * T(18, 16), tw, T(16, 13), can and L.PAPER or L.DIM) end
            U.text(tostring(d.cost), tx, y + h - 18, tw, 20, can and L.GOLD or L.DIM, 2)
            K.rect(cx + 4, y + h - 4, cw - 8, 3, U.C(COST[d.cost], 0.9))
        end
        if click and id then U.act(function() V.buy(i) end, T("购买", "BUY")) end
    end
    local dg = dragging()
    local u = dg and dg.where and P()[dg.where][dg.c]
    if u then      -- 拖着棋子时商店变成出售区
        local over = K.over(332, y - 30, 856, h + 36)
        if over then V.over = { sell = true } end
        K.rect(332, y - 30, 856, h + 36, U.C(over and "4a2018" or "1a100c", over and 0.94 or 0.86))
        K.frame(332, y - 30, 856, h + 36, over and L.RED or U.C(LINE, 0.95), 3)
        U.text(string.format(T("拖到此处出售 +%d", "Drop here to sell +%d"), R.price(u)), 332, y + h / 2 - 12, 856, 26, L.GOLD, 1)
    end
end
local RULES = {
    { "每回合购买棋子、摆好阵形，开战后自动交手", "Buy pieces and set your line-up, then watch them fight" },
    { "三名相同棋子合成 2 星", "Three of the same piece merge into a 2-star" },
    { "两名同类棋子激活羁绊，四名更强", "Two of a kind activate a bond, four make it stronger" },
    { "三费以上攒满气放绝技", "Pieces of cost 3 and up unleash an ultimate at full energy" },
    { "落败扣除生命，归零出局", "Losing costs life. At zero you are out" },
    { "共 10 回合，剩余生命多者胜", "10 rounds. The most life left wins" },
    { "每局得残页，解锁新棋子", "Every match earns pages to unlock new pieces" },
}
function V.modes(U)      -- 两个模式直接切换（12-29 用户：像里武林的挑战 / 六十六天，不做成二级入口）
    if not o.duel then return end
    for i, m in ipairs({ { nil, "经典", "Classic" }, { "trio", "三阵对决", "Triple Clash" } }) do
        U.button(1180 + (i - 1) * 184, 104, 176, 40, T(m[2], m[3]), { size = 18, kind = V.page == m[1] and "main" or nil, act = function() V.page = m[1] end })
    end
end
local function startPage(U)
    U.heading(T("自走棋", "Auto Chess"), 60, 128, T("单人 · 对阵两名电脑", "Solo · two computer rivals"))
    V.modes(U)
    U.box(60, 160, 860, 300)
    for i, r in ipairs(RULES) do U.text(T(r[1], r[2]), 96, 170 + i * 37, 790, 20, U.COL.PAPER) end
    U.box(950, 160, 590, 300)
    for i, t in ipairs(R.TRAITS) do
        U.text(T(t.name, t.en), 974, 158 + i * 23, 110, T(16, 14), U.COL.GOLD)
        U.text(R.traitTip(t, 1, T("zh", "en") == "en"), 1084, 158 + i * 23, 450, T(15, 13), U.COL.PAPER)
    end
    U.text(T("本局编队 " .. B.sel(), "Team " .. B.sel()), 60, 488, 300, 20, U.COL.GOLD)
    U.text(B.ok() and T("商店只刷新编队内的棋子", "The shop only offers pieces from your team") or T("编队未满，开局时自动补齐", "Not full: gaps are filled at the start"), 700, 488, 840, T(16, 14), U.COL.MUTE, 2)
    for i, id in ipairs(B.roster()) do
        local x, y = 60 + (i - 1) % 8 * 185, 510 + (i - 1) // 8 * 126
        U.K.rect(x, y, 179, 120, U.C("14110e", 0.8))
        piece(U, { id = id, star = 1 }, x, y, 179, 120)
    end
    U.button(60, 782, 260, 46, C.want and T("场景载入中", "Loading") or T("开始", "Start"), { size = 20, kind = "main", off = C.want ~= nil, act = function() C.play() end })
    U.button(336, 782, 220, 46, T("编队与棋谱", "Teams & Pieces"), { size = 20, act = function() V.page, V.tsel, V.teamBack = "team", nil, nil end })
    U.text(T(string.format("残页 %d", B.pages()), string.format("Pages %d", B.pages())), 800, 806, 200, 20, U.COL.GOLD)
    local bd = V.board and V.board(V.id, 9)
    if bd then U.button(572, 782, 200, 46, T("排行榜", "Leaderboard"), { size = 20, act = bd }) end
    U.button(1380, 782, 160, 46, T("返回", "Back"), { size = 20, act = function() local to = V.backTo or V.back; V.backTo = nil; ui.go(to) end })
end
function V.pages(U, x, y)      -- 手上的残页：大字，放在花它的按钮旁边（12-29 用户）
    U.text(T("残页", "Pages"), x, y + 2, 60, 18, U.COL.PAPER)
    U.text(tostring(B.pages()), x + T(48, 62), y, 140, 34, U.COL.GOLD)
end
-- 编队与棋谱：左边 48 只（按费用一行），右边看特点、解锁 / 入队，下面摆阵型
local function teamPage(U)
    local K, L = U.K, U.COL
    local dg = dragging()
    V.over, V.hov = nil, nil
    local form = V.teamBack ~= "trio"      -- 预设阵型只有经典用（一键布阵）；从三阵对决进来不画、也不能拖（12-29 用户）
    U.heading(T("编队与棋谱", "Teams & Pieces"), 60, 128, T(string.format("已解锁 %d / %d", B.ownedN(), #R.LIST), string.format("Unlocked %d / %d", B.ownedN(), #R.LIST)))
    for i = 1, B.TEAMS do U.button(1100 + (i - 1) * 148, 104, 142, 40, T("编队 " .. i, "Team " .. i), { size = 18, kind = B.sel() == i and "main" or nil, act = function() B.pick(i); V.tsel = nil end }) end
    local t = B.team()
    local n, o2 = R.rosterFor(t.ids)
    local col = { 0, 0, 0, 0, 0 }
    for c = 1, R.COSTS do
        local y = 160 + (c - 1) * 122
        K.rect(60, y, 46, 116, U.C(COST[c], 0.25))
        U.text(T(c .. " 费", "Cost " .. c), 58, y + 42, 50, T(17, 13), L.PAPER, 1)
        U.text(string.format("%d / %d", n[c], R.SLOTS[c]), 58, y + 70, 50, 15, n[c] == R.SLOTS[c] and L.GOLD or L.MUTE, 1)
    end
    for _, u in ipairs(R.LIST) do
        local x, y = 112 + col[u.cost] * 75, 160 + (u.cost - 1) * 122
        col[u.cost] = col[u.cost] + 1
        local own, inn = B.owns(u.id), B.has(u.id)
        local hov, click = K.hit(x, y, 72, 116)
        K.rect(x, y, 72, 116, U.C(V.tsel == u.id and "3a2c14" or hov and "2a241b" or "14110e", 0.86))
        U.img(u.icon, x + 3, y + 6, 66, 66, U.C("ffffff", inn and 0.95 or own and 0.7 or 0.28))
        local h1, h2 = T(u.name, ""):match("^(.-：)(.+)$")      -- 「称号：名字」从冒号断开
        for i, l in ipairs(h1 and { h1, h2 } or K.wrap(T(u.name, u.short), T(13, 11), 68, 2)) do U.text(l, x + 2, y + 66 + i * 15, 68, T(13, 11), own and L.PAPER or L.DIM, 1) end
        if not own then U.text(T("未解锁", "Locked"), x, y + 40, 72, 14, L.MUTE, 1) end
        K.frame(x, y, 72, 116, V.tsel == u.id and L.GOLD or inn and U.C("7fb08a", 0.95) or U.C(LINE, 0.45), (V.tsel == u.id or inn) and 3 or 2)
        if inn then K.rect(x + 72 - T(38, 26), y + 3, T(35, 23), 17, U.C("2f5a3c", 0.95)); U.text(T("入队", "IN"), x + 72 - T(38, 26), y + 11, T(35, 23), T(13, 11), L.PAPER, 1) end
        if hov and not dg then V.hov = u.id end
        if click then V.grab({ id = u.id }, K.mx, K.my) end
    end
    local x, w, id = 1100, 440, V.hov or V.tsel      -- 指着的先看
    U.box(x, 160, w, 236)
    if id then
        local u = R.UNIT[id]
        detail(U, id, nil, x + 20, 186, w - 40)
        local need = not B.owns(id) and B.price(id) - B.pages()
        if need then U.text(need > 0 and string.format(T("还差 %d", "%d short"), need) or string.format(T("解锁后剩 %d", "%d left after"), -need), x + 220, 318, w - 240, 17, need > 0 and L.RED or L.MUTE, 2) end
        if not B.owns(id) then U.button(x + 20, 340, w - 40, 42, string.format(T("解锁 残页 -%d", "Unlock  pages -%d"), B.price(id)), { size = 18, kind = "main", off = B.pages() < B.price(id), act = function() V.unlock(id) end })
        else U.text(B.has(id) and T("已在编队 · 点击棋子移出", "In the team · click the piece to remove") or T("点击棋子加入编队", "Click the piece to add it"), x + 20, 361, w - 40, T(17, 14), B.has(id) and U.C("7fb08a") or L.PAPER, 1) end
    else for i, l in ipairs(K.wrap(form and T("指着棋子查看特点，点击入队或移出；拖进下面的阵型即可摆放，拖出则撤下", "Point at a piece to read it, click to add or remove it. Drag it into the formation below, drag it out to clear") or T("指着棋子查看特点，点击入队或移出", "Point at a piece to read it, click to add or remove it"), T(17, 15), w - 40, 4)) do U.text(l, x + 20, 170 + i * 24, w - 40, T(17, 15), L.MUTE) end end
    V.pages(U, x + 20, 318)
    local toast = V.msg and clock() - V.msgAt < 2.5
    if toast then U.text(V.msg, x + 200, 418, w - 200, 16, V.msgBad and L.RED or L.GOLD, 2) end
    if form then
        U.text(T(string.format("预设阵型 %d / %d", R.count(t.plan), B.PLAN), string.format("Formation %d / %d", R.count(t.plan), B.PLAN)), x, 418, 220, 19, L.GOLD)
        if not toast then U.text(T("对局中「一键布阵」按此站位", "Used by Arrange in a match"), x + 170, 418, w - 170, T(15, 13), L.MUTE, 2) end
        for i, v in ipairs(ROW) do K.rect(x, 436 + (i - 1) * 84, 34, 80, U.C(v[3], 0.8)); U.text(T(v[1], v[2]), x - 3, 476 + (i - 1) * 84, 40, T(14, 12), L.PAPER, 1) end
        for c = 1, R.CELLS do
            local row, cc = R.rowCol(c)
            local cx, cy = x + 38 + (cc - 1) * 67, 436 + (row - 1) * 84
            local hov, click = K.hit(cx, cy, 64, 80)
            K.rect(cx, cy, 64, 80, U.C(hov and "2a241b" or "14110e", 0.86))
            K.frame(cx, cy, 64, 80, U.C(LINE, id and B.has(id) and 0.95 or 0.55), 2)
            if t.plan[c] then piece(U, { id = t.plan[c], star = 1 }, cx, cy, 64, 80, true) end
            if hov then V.over = { plan = c } end
            if dg and dg.plan == c then K.rect(cx + 2, cy + 2, 60, 76, U.C("0b0907", 0.7)) end
            if click then V.grab({ plan = c }, K.mx, K.my) end
        end
    else U.text(T(string.format("编队构成 %d / 16", #t.ids), string.format("Team %d / 16", #t.ids)), x, 418, 220, 19, L.GOLD) end
    local ty = form and 706 or 452
    local tx = {}
    for _, tr in ipairs(R.TRAITS) do if (o2[tr.id] or 0) > 0 then tx[#tx + 1] = T(tr.name, tr.en) .. " " .. o2[tr.id] end end
    U.text(T("同一阵营最多 " .. R.KIN_MAX .. " 名", "Up to " .. R.KIN_MAX .. " per origin"), x, ty, w, 15, L.MUTE)
    for i, l in ipairs(K.wrap(table.concat(tx, "   "), T(16, 13), w, 2)) do U.text(l, x, ty + 4 + i * 20, w, T(16, 13), L.PAPER) end
    U.button(60, 782, 200, 46, T("自动补满", "Auto-fill"), { size = 18, off = #t.ids >= 16, act = B.fill })
    U.button(276, 782, 200, 46, T("清空", "Clear"), { size = 18, off = #t.ids == 0, act = B.clear })
    U.button(1380, 782, 160, 46, T("返回", "Back"), { size = 20, kind = "main", act = function() V.page, V.teamBack = V.teamBack, nil end })
    local t0 = V.drag and V.drag.t
    if t0 and t0.where then V.drag, t0 = nil, nil end
    local did = t0 and (t0.id and B.owns(t0.id) and t0.id or t0.plan and t.plan[t0.plan])
    dragStep(U, form and did and { id = did, star = 1 }, true)
end
function V.hostBtn(U, x)      -- 单人局：去模组主页开房等人，这局照样打；已经在房间里 = 回房间页（12-29 用户）
    if C.net then return end
    U.button(x, 782, 200, 46, o.inRoom and o.inRoom() and T("返回房间", "Back to the room") or T("创建房间", "Host a room"), { size = 20, act = function() ui.go("main") end })
end
local function fightPage(U)      -- 战斗中打开面板：看战况、退出
    local S = C.state()
    U.heading(T(string.format("第 %d 回合", S.round), string.format("Round %d", S.round)), 60, 128, C.hudText() or "")
    U.box(60, 160, 480, 210)
    standings(U, 90, 200, 420)
    U.button(60, 782, 260, 46, T("继续观战", "Keep watching"), { size = 20, kind = "main", act = function() ui.close(V.id, "继续观战") end })
    V.hostBtn(U, 336)
    U.button(1380, 782, 160, 46, C.net and (V.sure() and T("确认弃权", "Confirm") or T("弃权", "Give up")) or T("退出", "Quit"), { size = 20, act = V.quit })
end
local function overPage(U)
    local S = C.state()
    U.heading(S.voided and T("已弃权", "You gave up") or T(string.format("第 %d 名", S.rank), string.format("Place %d", S.rank)), 60, 128, S.voided and "" or S.waitAll and T("已出局", "You are out") or S.walk and S.P.hp > 0 and T("对手已离开", "Your opponents left") or T(string.format("坚持 %d 回合", S.round), string.format("%d rounds", S.round)))
    U.box(60, 160, 480, 210)
    standings(U, 90, 200, 420)
    if S.score and not S.voided then
        U.text(T(string.format("积分 %d", S.score), string.format("Score %d", S.score)), 580, 190, 400, 30, U.COL.GOLD)
        U.text(T(string.format("胜 %d 场 · 剩余生命 %d", S.wins, S.P.hp), string.format("%d wins · %d life left", S.wins, S.P.hp)), 580, 232, 500, 20, U.COL.PAPER)
        if S.pages then U.text(T(string.format("残页 +%d", S.pages), string.format("Pages +%d", S.pages)) .. (S.daily > 0 and T("  含每日首胜", "  first win of the day included") or ""), 580, 384, 500, 20, U.COL.GOLD)
        elseif S.idle then U.text(T("未交战，无残页", "No battle fought, no pages"), 580, 384, 500, 20, U.COL.MUTE) end
        U.text(S.sent and T("战绩已提交，名次见排行榜", "Result submitted; see the leaderboard") or S.few and T("满 4 位才计入排行榜", "Only 4-player games count for the leaderboard") or T("战绩未提交", "Not submitted"), 580, 266, 500, 18, U.COL.MUTE)
        local bd = V.board and V.board(V.id, C.net and 10 or 9)
        if bd then U.button(580, 300, 220, 46, T("排行榜", "Leaderboard"), { size = 20, act = bd }) end
    end
    if C.net then
        if S.waitAll then U.text(T("等待其他玩家结束", "Waiting for the others"), 60, 804, 800, 20, U.COL.MUTE)
        elseif C.net.isHost() then U.button(60, 782, 260, 46, T("返回房间", "Back to the room"), { size = 20, kind = "main", act = function() C.net.finish("房主结束") end })
        else U.text(T("等待房主返回房间", "Waiting for the host"), 60, 804, 800, 20, U.COL.MUTE) end
        return
    end
    U.button(60, 782, 260, 46, T("再来一局", "Play again"), { size = 20, kind = "main", act = C.again })
    U.button(1380, 782, 160, 46, T("退出", "Quit"), { size = 20, act = C.quit })
end
V.piece, V.detail = piece, detail
local W = o.duel and o.duel({ V = V, D = o.D, C = C, R = R, B = B, ui = ui, T = T, clock = clock })      -- 三阵对决的页
V.W = W
function V.draw(U)
    local S, L = C.state(), U.COL
    if S and C.net then V.inNet = true
    elseif V.inNet and not C.net then      -- 联机打完：回房间页，别停在单人的开始页（按钮就在「返回房间」那个位置，会误点）
        V.inNet = nil
        if not S then U.act(function() V.page, V.setup, V.backTo = nil, nil, nil; ui.go("main") end, "回房间页") return end
    end
    if W and (S and S.trio or not S and V.page == "trio") then return W.draw(U) end
    if not S then if V.page == "team" then return teamPage(U) end return startPage(U) end
    if S.phase == "over" then return overPage(U) end
    if S.phase ~= "prep" then return fightPage(U) end
    if not S.bots[S.foe] then return end
    local p = S.P
    V.over = U.K.over(332, 490, 856, 130) and { back = true } or nil      -- 备战席那一条；格子自己再改写
    U.heading(T(string.format("第 %d / %d 回合", S.round, R.ROUNDS), string.format("Round %d / %d", S.round, R.ROUNDS)), 60, 128, "")
    V.timer(U, S.ready and T("已就绪", "Ready") or T("准备", "Prepare"), C.left() or 0, R.PREP, 60, 610, 250, 156, S.ready == true)
    local pop, nx = R.pop(p.xp), R.nextXp(p.xp)
    local n = R.count(p.board)      -- 上阵人数放大；经验就在旁边，写明升满能上几人（12-29 用户）
    U.text(T(string.format("上阵 %d / %d", n, pop), string.format("Team %d / %d", n, pop)), 332, 128, 200, 32, L.GOLD)
    if nx then
        local lo = R.XP_AT[pop]
        U.text(T(string.format("经验 %d / %d", p.xp, nx), string.format("XP %d / %d", p.xp, nx)), 550, 121, 150, 19, L.PAPER)
        U.text(T(string.format("升满可上阵 %d 人", pop + 1), string.format("Next: team of %d", pop + 1)), 690, 121, 180, T(17, 15), L.MUTE, 2)
        U.K.rect(550, 138, 320, 6, U.C("3a342a", 0.9))
        if p.xp > lo then U.K.rect(550, 138, 320 * math.min(1, (p.xp - lo) / (nx - lo)), 6, U.C("d9b25f", 0.95)) end
    else U.text(T(string.format("经验已满 · 最多 %d 人", R.MAXPOP), string.format("XP max · team of %d at most", R.MAXPOP)), 550, 130, 320, 19, L.MUTE) end
    U.text(T(string.format("金币 %d", p.gold), string.format("Gold %d", p.gold)), 1000, 132, 180, 24, L.GOLD, 2)
    traits(U, 60, 184, 250)
    zone(U, 156, 328, "1c1712", T("战场", "Board"), n < pop and T("还能上阵，从备战席选棋子放上来", "Room for more: move a piece up from the bench") or T("近战靠前，远程靠后", "Melee in front, ranged at the rear"))
    for i, v in ipairs(ROW) do
        local y = 188 + (i - 1) * 98
        U.K.rect(340, y, 40, 92, U.C(v[3], 0.8))
        U.text(T(v[1], v[2]), 338, y + 46, 44, T(17, 14), L.PAPER, 1)
    end
    for c = 1, R.CELLS do
        local row, col = R.rowCol(c)
        cell(U, "board", c, 386 + (col - 1) * 133, 188 + (row - 1) * 98, 128, 92)
    end
    zone(U, 490, 130, "12181a", T("备战席", "Bench"), T("暂存棋子，不参战", "Spare pieces, they don't fight"))
    for i = 1, R.BENCH do cell(U, "bench", i, 386 + (i - 1) * 133, 522, 128, 92) end
    zone(U, 626, 144, "21190c", T("商店", "Shop"), (function()
        local l = R.lack(p, p.plan or {})
        if #l == 0 then return T("点击购买，放入备战席", "Click to buy, goes to the bench") end
        local t = {}
        for i = 1, math.min(3, #l) do t[i] = T(R.UNIT[l[i]].name, R.UNIT[l[i]].short) end
        return T("阵型还缺 ", "Still need: ") .. table.concat(t, T("、", ", ")) .. (#l > 3 and T(" 等", "…") or "")
    end)())
    shop(U, 340, 656, 840, 108)
    right(U, 1216, 324)
    if V.msg and clock() - V.msgAt < 2.5 then U.text(V.msg, 1216, 746, 324, 20, V.msgBad and L.RED or L.GOLD, 1) end
    U.button(60, 782, 130, 46, C.net and (V.sure() and T("确认弃权", "Confirm") or T("弃权", "Give up")) or T("退出", "Quit"), { size = 18, act = V.quit })
    U.button(340, 782, 200, 46, string.format(T("刷新 -%d", "Reroll -%d"), R.REROLL), { size = 18, off = p.gold < R.REROLL, act = V.reroll })
    U.button(554, 782, 200, 46, p.lock and T("取消锁定", "Unlock") or T("锁定商店", "Lock shop"), { size = 18, act = V.lock })
    U.button(768, 782, 220, 46, string.format(T("经验 +%d  -%d", "XP +%d  -%d"), R.XP_GAIN, R.XP_COST), { size = 18, off = not nx or p.gold < R.XP_COST, act = V.xp })
    if next(p.plan or {}) then U.button(1002, 782, 200, 46, T("一键布阵", "Arrange"), { size = 18, act = V.arrange }) end
    if C.net then
        local k, n = C.net.readyCount()
        U.button(1280, 782, 260, 46, S.ready and string.format(T("已就绪 %d / %d", "Ready %d / %d"), k, n) or T("就绪", "Ready"), { size = 22, kind = "main", off = S.ready, act = C.ready })
    else U.button(1280, 782, 260, 46, T("开战", "Fight"), { size = 22, kind = "main", act = C.ready }) end
    local t0 = V.drag and V.drag.t
    if t0 and not t0.where then V.drag, t0 = nil, nil end
    dragStep(U, t0 and p[t0.where][t0.c])
end

-- 图形界面画不了时的文字面板：功能齐全，不好看
function V.items(items, T_)
    local function row(label, act) items[#items + 1] = { label = label, act = act } end
    local S = C.state()
    if not S then
        row(T_("开始自走棋", "START AUTO CHESS"), function() C.play() end)
        if W then row(T_("开始三阵对决", "START TRIPLE CLASH"), function() C.play("trio") end) end
        return
    end
    if S.trio then W.items(row, T_); if not C.net then row(T_("退出自走棋", "QUIT AUTO CHESS"), V.quit) elseif S.phase ~= "over" then row(T_("弃权（点两次）", "GIVE UP (CLICK TWICE)"), V.quit) end return end
    if S.phase == "over" then
        row(T_(string.format("第 %d 名", S.rank), string.format("PLACE %d", S.rank)))
        if not C.net then row(T_("再来一局", "PLAY AGAIN"), C.again) elseif not S.waitAll and C.net.isHost() then row(T_("返回房间", "BACK TO THE ROOM"), function() C.net.finish("房主结束") end) end
    elseif S.phase == "prep" then
        local p = S.P
        row(T_(string.format("金币 %d · 上阵 %d / %d · 生命 %d", p.gold, R.count(p.board), R.pop(p.xp), p.hp), string.format("GOLD %d · TEAM %d / %d · LIFE %d", p.gold, R.count(p.board), R.pop(p.xp), p.hp)))
        for i = 1, R.SHOP do
            local d = R.UNIT[p.shop[i]]
            if d then row(T_("购买：", "BUY: ") .. T_(d.name, d.en) .. " -" .. d.cost, function() V.buy(i) end) end
        end
        for i = 1, R.BENCH do
            local u = p.bench[i]
            if u then row(T_("上阵：", "DEPLOY: ") .. nameOf(u) .. " " .. stars(u.star), function()
                for _, c in ipairs(R.cellsFor(u.id)) do if not p.board[c] then V.sel = { where = "bench", c = i }; V.pick("board", c); return end end
            end) end
        end
        for c = 1, R.CELLS do
            local u = p.board[c]
            if u then row(T_("出售：", "SELL: ") .. nameOf(u) .. " " .. stars(u.star), function() V.sel = { where = "board", c = c }; V.sell() end) end
        end
        row(T_("刷新商店", "REROLL"), V.reroll)
        row(T_("购买经验", "BUY XP"), V.xp)
        row(C.net and T_("就绪", "READY") or T_("开战", "FIGHT"), C.ready)
    end
    if C.net and S.phase == "over" then return end
    row(C.net and T_("弃权（点两次）", "GIVE UP (CLICK TWICE)") or T_("退出自走棋", "QUIT AUTO CHESS"), V.quit)
end

-- 准备 / 终局自动弹出，开战收起；战斗中玩家打开面板就翻到战况页。每 0.25 秒跟着流程走一次
function V.step()
    local S = C.state()
    local ph = S and S.phase or nil
    local now = ui.shown()
    local open = S ~= nil and (S.trio and o.D.OPEN[ph] == true or not S.trio and (ph == "prep" or ph == "over"))
    if ph ~= V.ph then
        V.ph, V.sel, V.drag, V.turned = ph, nil, nil, false
        if W then W.reset() end
        if not open and ph ~= nil and now == V.id then ui.close(V.id, "自走棋开战"); return end
    end
    if open then
        if now == nil then
            V.shutAt = V.shutAt or clock()
            if not V.turned or clock() - V.shutAt > 1.0 then if ui.open(V.id, "自走棋") then V.turned, V.shutAt = true, nil end end
        else V.shutAt = nil end
    elseif ph then
        if now == nil then V.fromShut = true
        elseif V.fromShut then V.fromShut = false; if now ~= V.id then ui.go(V.id) end end
    end
end
V.covered = function() return ui.shown() ~= nil end
return V
end
