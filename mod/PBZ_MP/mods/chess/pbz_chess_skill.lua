-- pbz_chess_skill.lua —— 自走棋的气、绝技和各种机制（纯计算：碰游戏的都经 api；离线模拟 tools/chess/sim.py 用的是同一份）
-- K = require("pbz_chess_skill")(R, api)
-- api = { heal(m, 比例) / hit(m, 比例, 来源)（返回打倒没有） / dist(a, b) 米 / speed(m, 倍数) / leap(m, 目标) / pull(目标, m) / cast(m, 招式名) / summon(来源, 棋子, 序号) / revive(m, 比例) / gold(side, 枚) / rnd() }
-- m = { u = { id, star }, side, cell, dead, hp（0–1） }；K.add 之后 m.k = { en 气, buffs, … }
return function(R, api)
local K = { list = {}, SEC = 8.0, HURT = 80.0, FULL = 100.0, NEAR = 5.0, KILLR = 1e9 }
local function def(m) return R.UNIT[m.u.id] end
local function sk(m) return not K.off and def(m).sk or nil end
local function live(m) return not m.dead and m.k ~= nil end
local function pow(m, k)      -- 效果的倍数：星级 ×1.5；方士羁绊只放大回复和加成
    local x = m.u.star >= 2 and R.SKILL2 or 1.0
    local t = K.tally and K.tally[m.side] or {}
    if k and def(m).job == "fang" then x = x * (1.0 + (R.tierOf("fang", t) or 0)) end
    return x
end
local function foes(m) local t = {}; for _, v in ipairs(K.list) do if v.side ~= m.side and live(v) then t[#t + 1] = v end end return t end
local function mates(m) local t = {}; for _, v in ipairs(K.list) do if v.side == m.side and live(v) then t[#t + 1] = v end end return t end
local function best(list, f) local b, x; for _, v in ipairs(list) do local y = f(v); if y and (not x or y < x) then b, x = v, y end end return b end
K.foe = function(m) return best(foes(m), function(v) return api.dist(m, v) end) end
local function who(m, w)
    if w == "self" then return { m }
    elseif w == "team" then return mates(m)
    elseif w == "foes" then return foes(m)
    elseif w == "near" then local t = {}; for _, v in ipairs(foes(m)) do if api.dist(m, v) <= K.NEAR then t[#t + 1] = v end end return t
    elseif w == "back" then
        local row, col = R.rowCol(m.cell or 1)
        local t = {}
        for _, v in ipairs(mates(m)) do if v ~= m and v.cell then local r, c = R.rowCol(v.cell); if c == col and r > row then t[#t + 1] = v end end end
        return t
    end
    local one
    if w == "foe" then one = K.foe(m)
    elseif w == "far" then one = best(foes(m), function(v) return -api.dist(m, v) end); m.k.far0 = one
    elseif w == "far0" then one = m.k.far0; if one and not live(one) then one = nil end      -- 刚才拉过来的那一个
    elseif w == "low" then one = best(foes(m), function(v) return v.hp end)
    elseif w == "ally" then one = best(mates(m), function(v) return v.hp end) end
    return one and { one } or {}
end
local function speedNow(m, tn)
    local x = 1.0
    for i = #m.k.speeds, 1, -1 do local s = m.k.speeds[i]; if tn >= s.till then table.remove(m.k.speeds, i) else x = x * s.x end end
    if m.k.stun and tn < m.k.stun then x = 0.02 elseif x > 1.6 then x = 1.6 end      -- 定身 = 几乎不动
    if math.abs(x - (m.k.sp or 1.0)) > 0.001 then m.k.sp = x; api.speed(m, x) end
end
local function hurt(m, v, x)      -- 绝技伤害：星级差和减伤照算（对方减伤、自己加伤）
    local _, tk = K.coef(v)
    local ds = K.coef(m)
    x = x * math.max(0.5, math.min(1.6, ds)) * math.max(0.2, math.min(1.6, tk)) * (R.STAR[m.u.star] / R.STAR[v.u.star]) ^ 0.5
    K.stat(m, "hit", x)
    if api.hit(v, x, m) then K.down(v, m) end
end
local FX = {}
function FX.heal(m, f) for _, v in ipairs(who(m, f[2])) do local x = f[3] * pow(m, true); K.stat(m, "heal", math.min(x, 1.0 - v.hp)); api.heal(v, x) end end
function FX.hit(m, f) for _, v in ipairs(who(m, f[2])) do hurt(m, v, f[3] * pow(m)) end end
function FX.buff(m, f, tn)
    local good = f[2] == "self" or f[2] == "team" or f[2] == "back"
    for _, v in ipairs(who(m, f[2])) do local p = pow(m, good); v.k.buffs[#v.k.buffs + 1] = { d = f[3] * p, t = math.min(0.9, f[4] * p), till = tn + f[5] } end
end
function FX.stun(m, f, tn) for _, v in ipairs(who(m, f[2])) do v.k.stun = math.max(v.k.stun or 0, tn + f[3] * (m.u.star >= 2 and 1.25 or 1.0)); speedNow(v, tn) end end
function FX.speed(m, f, tn) for _, v in ipairs(who(m, f[2])) do v.k.speeds[#v.k.speeds + 1] = { x = f[3], till = tn + f[4] }; speedNow(v, tn) end end
function FX.leap(m, f) local v = who(m, f[2])[1]; if v then api.leap(m, v) end end
function FX.pull(m, f) local v = who(m, f[2])[1]; if v then api.pull(v, m) end end
function FX.energy(m, f) for _, v in ipairs(who(m, f[2])) do v.k.en = math.max(0, math.min(K.FULL, v.k.en + f[3] * (f[3] > 0 and pow(m) or 1))) end end
function FX.summon(m, f)      -- f[4] = 这一只最多同时带几只
    local n = f[3]
    if f[4] then for _, v in ipairs(K.list) do if v.by0 == m and live(v) then n = math.min(n, f[4] - 1); f = { f[1], f[2], f[3], f[4] - 1 } end end n = math.min(n, f[4]) end
    for i = 1, n do api.summon(m, f[2], i) end
end
function FX.revive(m, f)
    if m.k.revived then return end
    local v = best(K.list, function(x) return x.side == m.side and x.dead and not x.sub and not x.gone and -(R.UNIT[x.u.id].cost * 10 + x.u.star) or nil end)
    if v then m.k.revived = true; api.revive(v, math.min(1.0, f[2] * pow(m))) end
end
function FX.gold(m, f) K.gold = K.gold or {}; if not K.gold[m] then K.gold[m] = true; api.gold(m.side, f[2]) end end
local function fire(m, tn, why)
    local s = sk(m)
    if s.pick then local f = s.fx[math.min(#s.fx, math.floor(api.rnd() * #s.fx) + 1)]; FX[f[1]](m, f, tn)
    else for _, f in ipairs(s.fx or {}) do FX[f[1]](m, f, tn) end end
    m.k.fired = (m.k.fired or 0) + 1
    if api.fired then api.fired(m, s, why) end
end

function K.stat(m, key, x) local s = m.k.stat; s[key] = (s[key] or 0) + x end
function K.reset(tally) K.list, K.tally, K.gold, K.t0 = {}, tally, nil, nil end
function K.add(m) m.k = { en = 0, buffs = {}, speeds = {}, stat = {}, lost = 0 }; m.hp = m.hp or 1.0; K.list[#K.list + 1] = m end
function K.start(tn)
    K.t0, K.at = tn, tn
    local order = {}
    for _, m in ipairs(K.list) do order[#order + 1] = m end
    for _, m in ipairs(order) do local s = sk(m); if s and (s.on == "start" or s.open) and live(m) then fire(m, tn, "start") end; if m.k then m.k.next = s and s.on == "every" and tn + s.sec or nil end end
end
-- 特点给的加成：造成 ×、受到 ×（星级和羁绊在 R.coef 里）
function K.coef(m)
    local d, t, tn = 1.0, 1.0, K.at or 0
    for i = #m.k.buffs, 1, -1 do
        local b = m.k.buffs[i]
        if tn >= b.till then table.remove(m.k.buffs, i) else d, t = d + b.d, t * (1.0 - b.t) end
    end
    local s = sk(m)
    if s and s.on == "aura" and s.dealt then
        if s.when == "selflow" then if m.hp < s.at then d = d + s.dealt * pow(m) end
        elseif s.when == "foelow" then local v = K.foe(m); if v and v.hp < s.at then d = d + s.dealt * pow(m) end
        elseif s.when == "kin" then for _, v in ipairs(mates(m)) do if v ~= m and def(v).origin == s.kin then d = d + s.dealt * pow(m) end end end
    end
    for _, v in ipairs(K.list) do      -- 对手的光环
        local a = v.side ~= m.side and live(v) and sk(v)
        if a and a.on == "aura" and a.foeDealt and api.dist(m, v) <= K.NEAR then d = d + a.foeDealt * pow(v, true) end
    end
    if s and s.first and K.t0 and tn < K.t0 + s.first then return math.max(0.3, d), 0.0 end      -- 开战头几秒无敌
    return math.max(0.3, d), math.max(0.05, t)
end
-- hp 变了（0–1）：挨打涨气，触发"生命低于"和反震
function K.hp(m, hp, tn)
    if not m.k then m.hp = hp; return end
    local lost = m.hp - hp
    m.hp = hp
    if lost > 0 and K.t0 then
        m.k.en = math.min(K.FULL, m.k.en + lost * K.HURT)
        local s = sk(m)
        if s and s.on == "hurt" then
            m.k.lost = m.k.lost + lost
            while m.k.lost >= s.at and live(m) do m.k.lost = m.k.lost - s.at; fire(m, tn, "hurt") end
        elseif s and s.on == "low" and not m.k.used and hp < s.at and hp > 0 then m.k.used = true; fire(m, tn, "low") end
    end
end
-- 倒下了：by = 谁打的（不知道 = 离得最近的对手）
function K.down(m, by)
    if m.dead then return end
    local tn = K.at or 0
    local s = sk(m)
    by = by or m.k and K.foe(m)
    if s and s.on == "death" and m.k and not m.k.used then m.k.used = true; fire(m, tn, "death") end      -- 先放遗言再算倒下
    m.dead, m.hp = true, 0
    if by and live(by) then local b = sk(by); if b and b.on == "kill" then fire(by, tn, "kill") end end
    for _, v in ipairs(mates(m)) do local p = sk(v); if p and p.on == "pair" and p.with == m.u.id and not v.k.used then v.k.used = true; fire(v, tn, "pair") end end
end
function K.step(tn)
    if not K.t0 then return end
    local dt = math.min(1.0, tn - (K.at or tn))
    K.at = tn
    local order = {}
    for _, m in ipairs(K.list) do if live(m) then order[#order + 1] = m end end
    for _, m in ipairs(order) do
        if live(m) then
            speedNow(m, tn)
            local s, held = sk(m), m.k.stun and tn < m.k.stun
            if not held then
                m.k.en = math.min(K.FULL, m.k.en + K.SEC * dt * (K.tally and 1.0 + (R.tierOf("cun", K.tally[m.side]) or 0) or 1.0))
                if s and s.on == "full" and m.k.en >= K.FULL then m.k.en = 0; if s.ga then api.cast(m, s.ga) end; fire(m, tn, "full")
                elseif s and s.on == "every" and m.k.next and tn >= m.k.next then m.k.next = tn + s.sec; fire(m, tn, "every") end
            end
        end
    end
end
return K
end
