-- pbz_tower_pick.lua —— 登楼：Boss 后三选一的窗口（12-27 用户：给个界面能用鼠标选，手柄也能选）。1 / 2 / 3 键照旧，在 init.lua 绑
-- 进入三选一 1.2 秒后自己弹出来（刚打完还在连点，马上弹会误选），弹出来头 0.6 秒点了不算；选完、时间到、换阶段自己收。
-- 玩家自己关了就不再弹：屏幕上照旧列着三项，Home 面板里也能选，手柄轮盘「左」再打开。
--
-- PK = require("pbz_tower_pick")({ TW, R, T, ui, now, out })；ui = 基础联机包的 ui 服务（要有 open / close / shown）
return function(o)
local TW, R, T, ui, now = o.TW, o.R, o.T, o.ui, o.now
local PK = { WAIT = 1.2, GUARD = 0.6 }
-- 图全是游戏自带的（天赋树的墨渍和金色图标），还没载入 / 没有那张图时只剩框和字，照样能选
local GP = "/Game/PBZContent/UI/"
local AB = GP .. "AbilityWidget/Texture/"
local PIC = { ink = GP .. "Material/Texture/InkPoint_5", plate = AB .. "T_AbilityCirlcle3", splash = AB .. "T_Rongshu_Activated_Hover", line = GP .. "UINew/Hud/T_WhiteLine_Long" }
local pct = function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end
-- 卡面：名字 / 大字的数值 / 小字。数值从规则里取；没登记的新强化就把整句当名字
local FACE = {
    potion = { "T_Skill5_1", "血瓶上限", "Max potions", "+1", "立即补充 1 瓶", "Refill one now" },
    spirit = { "T_Skill3_3", "暗源上限", "Max shadow energy", "+1" },
    deflect = { "T_Skill1_3", "精防回血", "Perfect deflect heal", pct(R.DEFLECT_HEAL), "每次精防成功", "On every perfect deflect" },
    attack = { "T_Skill3_4", "普通招式伤害", "Weapon skill damage", "+" .. pct(R.PERK_DMG) },
    shadow = { "T_Skill3_7", "影之武装伤害", "Phantom edge damage", "+" .. pct(R.PERK_DMG) },
    ult = { "T_Skill3_1", "大招伤害", "Ultimate damage", "+" .. pct(R.PERK_DMG) },
}

function PK.pending()      -- 轮到我选、还没选
    local run = TW.run
    return TW.active() and run and run.phase == "pick" and run.offer and not run.mePicked and run or nil
end
function PK.shown() return PK.id ~= nil and ui.shown() == PK.id end
function PK.ask() PK.done, PK.at = false, -1e9 end      -- 再弹一次
function PK.step()
    local run, t = PK.pending(), now()
    if not run then
        PK.offer = nil
        if PK.shown() then ui.close(PK.id, "三选一结束") end
        return
    end
    if PK.offer ~= run.offer then PK.offer, PK.at, PK.done = run.offer, t, false end
    if PK.done or t - PK.at < PK.WAIT or ui.shown() then return end      -- 开着别的页（聊天、换装）：等他关了再弹
    if ui.open(PK.id, "登楼三选一") then PK.done, PK.shownAt = true, t end
end
local function close() ui.close(PK.id, "收起三选一") end
local function had(id)      -- 这一局已经选过几次
    local n, run = 0, TW.run
    for x in tostring(run.perks and run.perks[o.me()] or ""):gmatch("[^%.]+") do if x == id then n = n + 1 end end
    return n
end
function PK.items(items)      -- 图形界面画不了时按行列
    local run = PK.pending()
    for i, p in ipairs(run and run.offer or {}) do items[#items + 1] = { label = i .. ". " .. T(p.zh, p.en), act = function() TW.pick(i, "面板") end } end
end
local function dia(K, x, y, r, c) K.line(x - r / 2, y - r / 2, x + r / 2, y + r / 2, r * math.sqrt(2), c) end      -- 菱形，r = 中心到尖角
local function edge(K, x, y, w, h, c, k, t)      -- 四角往里折一下的框，k = 折多少
    K.rect(x + k, y, w - k * 2, t, c); K.rect(x + k, y + h - t, w - k * 2, t, c)
    K.rect(x, y + k, t, h - k * 2, c); K.rect(x + w - t, y + k, t, h - k * 2, c)
    for _, a in ipairs({ x, x + w - k }) do K.rect(a, y + k, k, t, c); K.rect(a, y + h - k - t, k, t, c) end
    for _, a in ipairs({ x + k, x + w - k - t }) do K.rect(a, y, t, k, c); K.rect(a, y + h - k, t, k, c) end
end
local function face(U, p, i, x, y, w, h, on)      -- 一张卡
    local K, C, mid = U.K, U.COL, x + w / 2
    local f = FACE[p.id]
    K.rect(x, y, w, h, on and U.C("2a2114", 0.96) or U.C("15120f", 0.94))
    K.frame(x, y, w, h, on and C.GOLD or U.C("c09450", 0.55), on and 2 or 1)
    edge(K, x + 9, y + 9, w - 18, h - 18, U.C("c09450", on and 0.6 or 0.25), 13, 1)
    if on then U.img(PIC.splash, mid - 140, y + 114 - 140, 280, 280, U.C("ffffff", 0.32)) end
    U.img(PIC.plate, mid - 100, y + 114 - 100, 200, 200, U.C("ffffff", 0.95))
    if f then U.img(AB .. "nodes/yellow/" .. f[1], mid - 58, y + 114 - 58, 116, 116, U.C(on and "ffffff" or "d6d0c4", 1))
    else U.img("weapon", mid - 44, y + 114 - 44, 88, 88, C.PAPER) end
    -- 上边正中一个菱形，里面是按哪个数字键
    dia(K, mid, y, 21, on and C.GOLD or C.LINE); dia(K, mid, y, 18.5, U.C("15110d"))
    U.text(tostring(i), mid - 20, y, 40, 19, on and C.GOLD or C.PAPER, 1)
    if f then
        U.text(K.cut(T(f[2], f[3]), 23, w - 36), x + 18, y + 226, w - 36, 23, C.PAPER, 1)
        U.text(f[4], x + 18, y + 270, w - 36, 44, C.GOLD, 1)
        if f[5] then U.text(K.cut(T(f[5], f[6]), 17, w - 36), x + 18, y + 311, w - 36, 17, C.MUTE, 1) end
    else for k, l in ipairs(K.wrap(T(p.zh, p.en), 23, w - 44, 3)) do U.text(l, x + 22, y + 232 + (k - 1) * 31, w - 44, 23, C.PAPER, 1) end end
    local n = had(p.id)
    if n > 0 then      -- 选过几次：压在下边上的一枚红签
        local s = string.format(T("已选 %d 次", "Taken %d×"), n)
        local tw = K.tw(s, 16) + 28
        K.rect(mid - tw / 2, y + h - 13, tw, 26, U.C("8e2a1d")); K.frame(mid - tw / 2, y + h - 13, tw, 26, U.C("e0a08a", 0.45))
        U.text(s, mid - tw / 2, y + h, tw, 16, U.C("f6e7d2"), 1)
    end
end
function PK.card(U)
    local K, C, run = U.K, U.COL, PK.pending()
    if not run then U.act(close, "收起"); return end
    local w, h, gap, cx = 300, 356, 36, K.W / 2
    local all = w * 3 + gap * 2
    local x0, y0 = cx - all / 2, 262
    local next_ = TW.nextRows and TW.nextRows() or {}
    -- 底：一大团墨，边上自己化开；图还没来就先用半透明的底，免得字压在场景上看不清
    if not U.img(PIC.ink, cx - 860, 420 - 720, 1720, 1440, U.C("ffffff", 0.94)) then K.rect(x0 - 40, 110, all + 80, 680, U.C("0a0909", 0.86)) end
    U.text(T("选一项强化", "Choose an upgrade"), cx - 300, 160, 600, 36, C.GOLD, 1)
    local tw = K.tw(T("选一项强化", "Choose an upgrade"), 36) / 2 + 34
    for _, s in ipairs({ -1, 1 }) do
        K.img(PIC.line, s < 0 and cx - tw - 250 or cx + tw, 152, 250, 16, { tint = U.C("c09450", 0.9), uv = { 0.0, 0.0, 0.4, 1.0 } })
        dia(K, cx + s * (tw - 8), 160, 6, C.LINE)
    end
    -- 倒计时：一条金线从两头往中间收，最后 5 秒变红
    local left = math.max(0, (run.till or 0) - o.clock())
    local hot, lw = left <= 5, 360
    local now_ = math.floor(lw * math.min(1, left / R.PICK_SEC) / 2 + 0.5) * 2
    K.rect(cx - lw / 2, 199, lw, 2, U.C("ffffff", 0.12))
    if now_ > 0 then K.rect(cx - now_ / 2, 198, now_, 4, hot and C.RED or C.LINE) end
    U.text(string.format(T("%d 秒后自动选择", "Auto-pick in %d s"), math.ceil(left)), cx - 200, 220, 400, 16, hot and C.RED or C.MUTE, 1)
    local open = now() - (PK.shownAt or 0) >= PK.GUARD
    for i, p in ipairs(run.offer) do
        local x = x0 + (i - 1) * (w + gap)
        local hov, click = K.hit(x, y0, w, h)
        face(U, p, i, x, y0, w, h, hov and open)
        if click and open then U.act(function() TW.pick(i, "界面") end, T(p.zh, p.en)) end
    end
    local y = y0 + h + 44
    for _, l in ipairs(next_) do U.text(K.cut(l, 18, all), cx - all / 2, y, all, 18, C.MUTE, 1); y = y + 28 end
    U.button(cx - 80, y, 160, 40, T("收起", "Hide"), { size = 18, act = close })
end
return PK
end
