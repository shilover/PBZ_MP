-- pbz_hunt_crowd.lua —— 混入人群：把路人和扮成路人的人画出来（docs/PROPHUNT.md §11）
-- 都是同一种东西（身体 + 头两块模型、同一套动作、同样的转身速度），看画面分不出谁是真人
return function(d)
local G, R, W, out, now = d.G, d.R, d.W, d.out, d.now
local P = d.P
local C = { list = {}, act = {}, q = {}, PER = 1, FAR = 2500.0 }
local function p1() local a = G.getP1(); return G.valid(a) and a or nil end

-- 身子：b = { a = 角色, h = 模型, look, st, rate }
function C.body(look, x, y, z, yaw)
    local k = R.LOOKS[look]
    local h, why = G.manSpawn(k.body, { k.head }, R.CROWD_ABP, { X = x, Y = y, Z = z }, yaw - 90.0, P.TAG)
    if not h then
        if not C.bad then C.bad = true; out("!! 躲猫猫：路人摆不出来（%s）：%s", k.body, tostring(why)) end
        return nil
    end
    return { a = h.a, h = h, look = look }
end
local function rateOf(look, v) return math.max(0.6, math.min(2.4, v / R.LOOKS[look].v)) end
-- 该播什么：st = walk / idle / g；v = 速度（walk 用）；gest = 第几个小动作
function C.show(b, st, v, gest, off)
    local k = R.LOOKS[b.look]
    local key = st == "g" and "g" .. gest or st
    if b.chkAt and now() >= b.chkAt then      -- 放完半秒看一眼真在放没有：没有就把动画重装一遍再放
        b.chkAt = nil
        if G.manOk and not G.manOk(b.h) and (b.fix or 0) < 3 then
            b.fix, b.st = (b.fix or 0) + 1, nil
            C.fixes = (C.fixes or 0) + 1
            if C.fixes <= 5 then out("!! 躲猫猫：%s 的动作 %s 没放起来，重装动画再放（%s）", k.name[1], key, tostring(G.manFix and G.manFix(b.h))) elseif G.manFix then G.manFix(b.h) end
        end
    end
    if key ~= b.st then
        b.st, b.rate, b.chkAt = key, 1.0, now() + 0.5
        C.plays = (C.plays or 0) + 1
        if st == "walk" then b.rate = rateOf(b.look, v) end
        local ok, why
        if st == "g" then ok, why = G.manPlay(b.h, R.GESTURES[gest].anim, 1.0, 1, 0.0, P.TAG)
        else ok, why = G.manPlay(b.h, st == "walk" and k.walk or k.idle, b.rate, 9999, off or 0.0, P.TAG) end
        if not ok and not C.playBad then C.playBad = true; out("!! 躲猫猫：路人动作放不出来（%s）：%s", key, tostring(why)) end
    elseif st == "walk" and math.abs(rateOf(b.look, v) - b.rate) > 0.12 then
        b.rate = rateOf(b.look, v)
        G.manRate(b.h, b.rate)
    end
end

function C.start(seed, covers, broken, gongs)
    C.clear()
    local spots = W.spots(seed, covers)
    for id = 1, R.CROWD do
        C.list[id] = W.person(seed, id, covers, gongs, spots)
        if not (broken and broken[id]) then C.q[#C.q + 1] = id end
    end
    C.startAt = now()
end
function C.step()      -- 每拍摆一个：头一次读模型要几十毫秒
    if #C.q == 0 or not C.t then return end
    for _ = 1, C.PER do
        local id = table.remove(C.q, 1)
        if not id then break end
        local o = C.list[id]
        local x, y, yaw = W.at(o, C.t)
        o.wx, o.wy, o.sy = P.C.x + x, P.C.y + y, yaw
        o.z = (P.ground(o.wx, o.wy) or P.C.z) + P.FLOAT
        C.act[id] = C.body(R.lookOf(id), o.wx, o.wy, o.z, yaw)
    end
    if #C.q == 0 then out("躲猫猫：人群到齐，%d 人，用了 %.1f 秒", C.count(), now() - (C.startAt or now())) end
end
function C.frame(t, dt)      -- 每帧：t = 人群钟
    C.t, C.n = t, (C.n or 0) + 1
    local a = p1()
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    for id, b in pairs(C.act) do
        local o = C.list[id]
        o.dt = math.min(0.25, (o.dt or 0) + dt)
        local far = ok and o.wx and (o.wx - l.X) ^ 2 + (o.wy - l.Y) ^ 2 > C.FAR ^ 2
        if not far or (C.n + id) % 3 == 0 then
            local x, y, yaw, st, gest, seg = W.at(o, t)
            local wx, wy, sy = P.C.x + x, P.C.y + y, W.turn(o.sy or yaw, yaw, o.dt)
            if wx ~= o.wx or wy ~= o.wy or sy ~= o.sy or not o.put then
                if (o.gAt or -1e9) + 0.3 <= t or t < (o.gAt or 0) then o.gAt = t; o.gz = (P.ground(wx, wy) or P.C.z) + P.FLOAT end
                o.z = o.z and o.gz and o.z + (o.gz - o.z) * math.min(1, o.dt * 8) or o.gz or o.z
                G.propMove(b.a, wx, wy, o.z, sy - 90.0, 0.0)
                o.wx, o.wy, o.sy, o.put = wx, wy, sy, true
            end
            C.show(b, st, R.CROWD_V, gest, (id * 0.37 + seg * 0.61) % 3.0)      -- 错开步子
            o.dt = 0
        end
    end
end
function C.smash(id, quiet)
    local b, o = C.act[id], C.list[id]
    C.act[id] = nil
    if b then G.propFree(b.a) end
    for i = #C.q, 1, -1 do if C.q[i] == id then table.remove(C.q, i) end end
    if b and o and o.wx and not quiet then for _, h in ipairs({ 20.0, 90.0, 150.0 }) do P.dust(o.wx, o.wy, o.z + h, 0.9) end end
end
function C.targets(t)
    for id in pairs(C.act) do
        local o = C.list[id]
        if o.wx then t[#t + 1] = { key = "d" .. id, x = o.wx, y = o.wy, z = o.z, r = R.CROWD_R } end
    end
end
function C.count() local n = 0; for _ in pairs(C.act) do n = n + 1 end; return n end
function C.clear() for _, b in pairs(C.act) do G.propFree(b.a) end; C.forget() end
function C.forget() C.list, C.act, C.q, C.t = {}, {}, {}, nil end
return C
end
