-- pbz_chess_bug.lua —— 交战时屏幕顶上常驻的比分条：双方名字、生命（三阵 = 胜场）、存活、这一场输了会掉多少（12-29 用户：「当前血量和对方的血量是很重要的数据」）
-- BUG = require("pbz_chess_bug")({ G, clock, covered, out })
--   BUG.set(d)   d = { l = 一边, r = 一边, top = 上面一行小字, mid = 中间大字, hot = 中间标红, marks = 下面一排三格 { { 字, "a" 胜 / "b" 负 / "draw" 平 / "now" 正在打 / "next" 还没打 }, … }，没有就不画 }；nil = 收起。一边 = { name, num = 生命, max, risk = 输了掉多少（nil 不显示）, alive = 小字, tip = 右边小字, red = 要出局 }
--   BUG.frame()  每帧：数字和条从旧值滚到新值
--   BUG.drop()   换世界 / 离场：扔掉
return function(o)
local G, clock = o.G, o.clock
local BUG = { HOLD = 0.6, ROLL = 0.9, W = 300.0 }      -- 掉血：先停多久、滚多久；条多宽
local PAPER, MUTE, GOLD, RED = { 0.93, 0.89, 0.80 }, { 0.70, 0.66, 0.58 }, { 1.0, 0.78, 0.42 }, { 1.0, 0.36, 0.28 }
local COL = { l = { 0.30, 0.62, 0.38 }, r = { 0.66, 0.22, 0.17 } }
-- 一格：底色、底色深浅、字色
local MARK = { a = { { 0.16, 0.40, 0.22 }, 0.85, { 0.80, 1.0, 0.84 } }, b = { { 0.50, 0.13, 0.10 }, 0.85, { 1.0, 0.82, 0.78 } }, draw = { { 0.30, 0.28, 0.25 }, 0.85, PAPER }, now = { { 0.62, 0.40, 0.10 }, 0.85, { 1.0, 0.93, 0.76 } }, next = { { 0.02, 0.018, 0.015 }, 0.62, MUTE } }
local S      -- { w, el = { 名字 = 控件 } }
local D      -- 要显示的
local roll = { l = {}, r = {} }
local function valid(x) return x ~= nil and pcall(function() assert(x:IsValid()) end) end

local function text(k, s, c)
    local e = S.el[k]
    if e.s ~= s then e.s = s; e.w:SetText(FText(s)) end
    c = c or PAPER
    if e.c ~= c then e.c = c; e.w:SetColorAndOpacity({ SpecifiedColor = { R = c[1], G = c[2], B = c[3], A = 1.0 }, ColorUseRule = 0 }) end
end
local function box(k, x, w)      -- 只改左右
    local e = S.el[k]
    if e.x ~= x or e.bw ~= w then e.x, e.bw = x, w; e.slot:SetPosition({ X = x, Y = e.y }); e.slot:SetSize({ X = w, Y = e.h }) end
end
local function build()
    local pc = G.getP1PC()
    local w = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
    local root = StaticConstructObject(StaticFindObject("/Script/UMG.CanvasPanel"), w.WidgetTree)
    w.WidgetTree.RootWidget = root
    local t = { w = w, el = {} }
    local function add(k, kind, x, y, ww, h)      -- x 从屏幕正中算
        local e = StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), w.WidgetTree)
        local slot = root:AddChildToCanvas(e)
        slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.0 }, Maximum = { X = 0.5, Y = 0.0 } })
        slot:SetPosition({ X = x, Y = y }); slot:SetSize({ X = ww, Y = h })
        t.el[k] = { w = e, slot = slot, x = x, y = y, bw = ww, h = h }
        return e
    end
    local function rect(k, x, y, ww, h, c, a) add(k, "Image", x, y, ww, h):SetColorAndOpacity({ R = c[1], G = c[2], B = c[3], A = a }) end
    local function label(k, x, y, ww, size, al)      -- y = 这行的中线
        local e = add(k, "TextBlock", x, y - size * 0.75, ww, size * 1.5)
        local f = e.Font
        f.Size = size * 0.75
        f.OutlineSettings.OutlineSize = 1
        f.OutlineSettings.OutlineColor = { R = 0, G = 0, B = 0, A = 0.8 }
        e:SetFont(f); e:SetJustification(al)
    end
    rect("back", -500.0, 12.0, 1000.0, 84.0, { 0.02, 0.018, 0.015 }, 0.62)
    for _, k in ipairs({ "l", "r" }) do
        local m = k == "l" and -1 or 1
        local x0 = m < 0 and -484.0 or 184.0      -- 条的左边
        rect(k .. "bg", x0, 44.0, BUG.W, 14.0, { 0, 0, 0 }, 0.7)
        rect(k .. "risk", x0, 44.0, 0.0, 14.0, GOLD, 0.85)
        rect(k .. "hp", x0, 44.0, 0.0, 14.0, COL[k], 1.0)
        label(k .. "name", x0, 28.0, BUG.W, 21, m < 0 and 0 or 2)
        label(k .. "num", m < 0 and -176.0 or 96.0, 46.0, 80.0, 38, 1)
        label(k .. "alive", x0, 76.0, BUG.W / 2, 17, m < 0 and 0 or 0)
        label(k .. "tip", x0 + BUG.W / 2, 76.0, BUG.W / 2, 17, 2)
    end
    label("top", -95.0, 27.0, 190.0, 16, 1)
    label("mid", -95.0, 60.0, 190.0, 38, 1)
    for i = 1, 3 do rect("mk" .. i, -249.0 + (i - 1) * 168.0, 100.0, 162.0, 30.0, PAPER, 0.0); label("mt" .. i, -249.0 + (i - 1) * 168.0, 115.0, 162.0, 20, 1) end
    w:AddToViewport(430)
    w:SetVisibility(1)
    S = t
end
function BUG.set(d) D = d end
function BUG.drop()
    local s = S
    S, D, roll = nil, nil, { l = {}, r = {} }
    if s and valid(s.w) then pcall(function() s.w:RemoveFromParent() end) end
end
-- 该显示的数字：名字没变、数字变小 → 停一下再滚下去；别的情况直接换
function BUG.rolled(k, d, t)
    local r = roll[k]
    if r.name ~= d.name or r.to == nil or d.num > r.to then r.name, r.from, r.to, r.at = d.name, d.num, d.num, t
    elseif d.num < r.to then r.from, r.to, r.at = r.shown or r.to, d.num, t end
    local p = math.max(0.0, math.min(1.0, (t - r.at - BUG.HOLD) / BUG.ROLL))
    r.shown = r.from + (r.to - r.from) * p
    return r.shown, r.from ~= r.to and p < 1.0
end
local function side(k, d, t)
    local v, moving = BUG.rolled(k, d, t)
    local max = math.max(1, d.max or 1)
    local risk = moving and 0 or math.min(v, d.risk or 0)
    local safe, all = BUG.W * math.max(0.0, v - risk) / max, BUG.W * v / max
    local inner = k == "l" and -184.0 or 184.0      -- 条从靠中间那头往外长
    if k == "l" then box("lhp", inner - safe, safe); box("lrisk", inner - all, all - safe) else box("rhp", inner, safe); box("rrisk", inner + safe, all - safe) end
    text(k .. "num", tostring(math.floor(v + 0.5)), (moving or d.red) and RED or PAPER)
    text(k .. "name", d.name)
    text(k .. "alive", d.alive or "", MUTE)
    text(k .. "tip", d.tip or "", d.red and RED or GOLD)
end
local function marks(l)
    for i = 1, 3 do
        local m, e = l and l[i], S.el["mk" .. i]
        local k = m and m[2] or ""
        if e.k ~= k then
            e.k = k
            local s = MARK[k]
            e.w:SetColorAndOpacity(s and { R = s[1][1], G = s[1][2], B = s[1][3], A = s[2] } or { R = 0, G = 0, B = 0, A = 0 })
        end
        text("mt" .. i, m and m[1] or "", MARK[k] and MARK[k][3])
    end
end
function BUG.frame()
    local show = D ~= nil and not (G.menuOpen and G.menuOpen()) and not (o.covered and o.covered())
    if not show and not S then return end
    local ok, e = pcall(function()
        if not (S and valid(S.w)) then S = nil; build() end
        if show then
            local t = clock()
            side("l", D.l, t); side("r", D.r, t)
            text("top", D.top or "", MUTE); text("mid", D.mid or "", D.hot and RED or PAPER); marks(D.marks)
        end
        if S.shown ~= show then S.shown = show; S.w:SetVisibility(show and 3 or 1) end      -- 3 = 显示但不挡鼠标
    end)
    if not ok and not BUG.err then BUG.err = true; o.out("!! 自走棋：比分条画不出来：%s", tostring(e)) end
    if not ok then D = nil end
end
return BUG
end
