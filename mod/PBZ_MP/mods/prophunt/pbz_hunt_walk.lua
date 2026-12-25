-- pbz_hunt_walk.lua —— 混入人群：路人怎么走（docs/PROPHUNT.md §11）。只算数，不碰游戏
-- 每个路人的路线是（种子，编号，时间）的函数：每台机器自己算，结果一样，不用同步、也没有 AI
-- 时间 = 这一局开始后的秒数（人群钟）；铃响时各自停一会儿，停多久也是算出来的
return function(R)
local W = {}
R.CROWD = 40                -- 路人几个
R.CROWD_V = 95.0            -- 走路速度（厘米/秒），躲的人不跑时也是这个
R.CROWD_RUN = 320.0         -- 躲的人按住跑
R.CROWD_R = 30              -- 人的半径（砍中判定）
R.CROWD_IN = 2000.0         -- 路人走动的范围
R.CROWD_SPOTS, R.CROWD_GAP = 6, 130.0      -- 每人几个落脚点、彼此隔多远
R.CROWD_COVERS = 14         -- 场上摆几件遮挡
R.TURN_V = 240.0            -- 转身多快（度/秒），路人和躲的人一样
R.GONG_LEN = 4.0            -- 铃响后停几秒
R.STILL_SEC, R.STILL_R, R.STILL_AGAIN = 14.0, 100.0, 6.0      -- 原地待多久露馅、挪开多远才算走动、之后每几秒再响一次
local ST = "/HuaShira/Characters/ZhanZhuang/"
local MO = "/HuaShira/Characters/Monster/"
local MAN, WOMAN, OLD = MO .. "SpearMan/Anim/SpearMan_Normal_Walk_Loop", MO .. "EMei/Anim/Locomotion/EMei_Normal_Walk_Loop", MO .. "BaiHe_Village/Anim/BaiHe_Student/Locomotion/BaiHe_Student_Normal_Walk_Loop"
local I1, I2, I3 = MO .. "HuaShan/Anim/Locomotion/HuaShan_Normal_Idle", MO .. "SpearMan/Anim/SpearMan_Normal_Idle", MO .. "EMei/Anim/Locomotion/EMei_Normal_Idle"
-- 长相（身体 + 头，照游戏自己的路人搭配）；v = 这个走路动作本来的速度（12-25 在游戏里量的脚底速度），播放倍速按它算，脚不打滑
R.LOOKS = {
    { body = ST .. "MaleTypeH/SkinParts/Male_Type_H_Body_01", head = ST .. "MaleTypeH/MaleTypeH_HD_000/Male_Type_H_HD_000", walk = MAN, v = 89, idle = I1, name = { "渔夫", "FISHERMAN" } },
    { body = ST .. "MaleTypeH/SkinParts/Male_Type_H_Body_02", head = ST .. "MaleTypeH/MaleTypeH_HD_002/Male_Type_H_HD_002", walk = MAN, v = 89, idle = I2, name = { "猎户", "HUNTER" } },
    { body = ST .. "FemaleTypeC/SkinParts/Female_Type_C_Body_01", head = ST .. "FemaleTypeC/FemaleTypeC_HD_000/Female_Type_C_HD_000", walk = WOMAN, v = 61, idle = I3, name = { "妇人", "WOMAN" } },
    { body = ST .. "FemaleTypeC/SkinParts/Female_Type_C_Body_02", head = ST .. "FemaleTypeC/FemaleTypeC_HD_000/Female_Type_C_HD_000", walk = WOMAN, v = 61, idle = I3, name = { "老板娘", "INNKEEPER" } },
    { body = ST .. "MaleTypeJ/SkinParts/Male_Type_J_Body", head = ST .. "MaleTypeJ/MaleTypeJ_HD_000/Male_Type_J_HD_000", walk = OLD, v = 92, idle = I1, name = { "老翁", "OLD MAN" } },
    { body = ST .. "MaleTypeF/SkinParts/Male_Type_F_Body_02_NoBag", head = ST .. "MaleTypeF/MaleTypeF_HD_002/Male_Type_F_HD_002", walk = MAN, v = 89, idle = I3, name = { "伙计", "SHOP HAND" } },
}
R.GESTURES = {}      -- 小动作：路人站着时会做，躲的人按键也能做
for i, sec in ipairs({ 3.7, 4.5, 3.3, 3.0 }) do R.GESTURES[i] = { anim = MO .. "EMei/Anim/Locomotion/EMei_Normal_Idle_Break_0" .. i, sec = sec } end
R.CROWD_ABP = "/HuaShira/Characters/NPC/CunMin_CunYuan/PBZ_ABP_Base_Template_CunMin_CunYuan"      -- 只用它的动作插槽（走和站之间能混合）

function R.lookOf(id) return (id - 1) % #R.LOOKS + 1 end

-- 铃什么时候响（人群钟）：搜寻开始后 20–30 秒第一声，之后隔 25–40 秒，临结束 6 秒内不响
function W.gongs(seed, hideSec, seekSec)
    local rnd, t = R.rng(seed + 40503), {}
    local at = hideSec + 20 + rnd() * 10
    while at < hideSec + seekSec - 6 do t[#t + 1] = at; at = at + 25 + rnd() * 15 end
    return t
end

-- 落脚点：每人分几个自己的，彼此隔开，站着的路人就不会叠在一起
function W.spots(seed, covers)
    local rnd, all = R.rng(seed + 90001), {}
    for _ = 1, R.CROWD * R.CROWD_SPOTS do
        for _ = 1, 40 do
            local d, a = R.CROWD_IN * math.sqrt(rnd()), rnd() * 2 * math.pi
            local x, y, ok = d * math.cos(a), d * math.sin(a), true
            if W.free(covers, x, y) then
                for _, o in ipairs(all) do if (o[1] - x) ^ 2 + (o[2] - y) ^ 2 < R.CROWD_GAP ^ 2 then ok = false; break end end
                if ok then all[#all + 1] = { x, y }; break end
            end
        end
    end
    return all
end
-- 一个路人。covers = R.layout 的遮挡（离场地中心的偏移），spots = W.spots（一局算一次，大家共用）
function W.person(seed, id, covers, gongs, spots)
    local p = { id = id, rnd = R.rng(seed + id * 6151), covers = covers, gongs = gongs or {}, stop = {}, segs = {}, to = 0.0 }
    local r2 = R.rng(seed + id * 3571 + 17)
    for k in ipairs(p.gongs) do p.stop[k] = { 0.25 + 0.55 * r2(), R.GONG_LEN + 1.2 * r2() } end      -- 听见铃各有各的反应快慢
    spots = spots or W.spots(seed, covers)
    p.own = {}
    for k = id, #spots, R.CROWD do p.own[#p.own + 1] = spots[k] end
    p.x, p.y, p.yaw = p.own[1][1], p.own[1][2], p.rnd(360) - 1
    return p
end
function W.free(covers, x, y)
    for _, o in ipairs(covers) do
        local gap = R.KINDS[o.kind].r + 45.0
        if (o.x - x) ^ 2 + (o.y - y) ^ 2 < gap * gap then return false end
    end
    return true
end
local function stand(p, sec, gest)
    p.segs[#p.segs + 1] = { t = p.to, till = p.to + sec, x = p.x, y = p.y, yaw = p.yaw, gest = gest }
    p.to = p.to + sec
end
local N = 20
local function walk(p)      -- 走一条带点弯的路，去自己的另一个落脚点；绕不开遮挡就换一条
    local rnd = p.rnd
    for _ = 1, 16 do
        local to, bend = p.own[rnd(#p.own)], (rnd() - 0.5) * 0.6
        local x, y = to[1], to[2]
        local a, len = math.atan(y - p.y, x - p.x), math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2)
        if len > 200 then
            local cx, cy = (p.x + x) / 2 - math.sin(a) * len * bend, (p.y + y) / 2 + math.cos(a) * len * bend
            local pts, ok, sum = { { p.x, p.y, 0.0 } }, true, 0.0
            for i = 1, N do
                local k = i / N
                local px = (1 - k) ^ 2 * p.x + 2 * k * (1 - k) * cx + k * k * x
                local py = (1 - k) ^ 2 * p.y + 2 * k * (1 - k) * cy + k * k * y
                local q = pts[i]
                if not W.free(p.covers, px, py) or not W.free(p.covers, (px + q[1]) / 2, (py + q[2]) / 2) then ok = false; break end
                sum = sum + math.sqrt((px - q[1]) ^ 2 + (py - q[2]) ^ 2)
                pts[i + 1] = { px, py, sum }
            end
            if ok then
                local sec = sum / R.CROWD_V
                p.segs[#p.segs + 1] = { t = p.to, till = p.to + sec, pts = pts }
                p.to, p.x, p.y = p.to + sec, x, y
                p.yaw = math.deg(math.atan(y - pts[N][2], x - pts[N][1]))
                return true
            end
        end
    end
    return false
end
local function more(p)
    local rnd = p.rnd
    if #p.segs == 0 then stand(p, rnd() * 4.0) end      -- 开局别一起迈步
    if not walk(p) then stand(p, 2.0); return end
    if rnd() < 0.7 then
        local sec, g = 1.5 + rnd() * 6.5, nil
        if rnd() < 0.5 then g = rnd(#R.GESTURES); sec = math.max(sec, R.GESTURES[g].sec + 0.8) end
        stand(p, sec, g)
    end
end
-- 人群钟 t → 他自己的钟（铃响停下的那几秒不走），正停着 = true
function W.clock(p, t)
    local lost = 0
    for k, g in ipairs(p.gongs) do
        local from, len = g + p.stop[k][1], p.stop[k][2] - p.stop[k][1]
        if t <= from then break end
        if t < from + len then return from - lost, true end      -- 停着的时候每次算出来一模一样
        lost = lost + len
    end
    return t - lost, false
end
-- 这一刻在哪、朝哪、在干什么（walk / idle / g）、第几个小动作
function W.at(p, t)
    local own, held = W.clock(p, math.max(0, t))
    while p.to <= own do more(p) end
    local i = p.i or 1
    while p.segs[i].till <= own do i = i + 1 end
    while i > 1 and p.segs[i].t > own do i = i - 1 end
    p.i = i
    local s = p.segs[i]
    if not s.pts then
        local g = s.gest and own - s.t >= 0.4 and own - s.t < 0.4 + R.GESTURES[s.gest].sec
        return s.x, s.y, s.yaw, g and "g" or "idle", s.gest, i
    end
    local d, k = (own - s.t) * R.CROWD_V, 1
    while k < N and s.pts[k + 1][3] <= d do k = k + 1 end
    local a, b = s.pts[k], s.pts[k + 1]
    local u = math.min(1, math.max(0, (d - a[3]) / math.max(0.01, b[3] - a[3])))
    return a[1] + (b[1] - a[1]) * u, a[2] + (b[2] - a[2]) * u, math.deg(math.atan(b[2] - a[2], b[1] - a[1])), held and "idle" or "walk", nil, i
end
-- 转身：从 from 朝 to 转，dt 秒内最多 R.TURN_V
function W.turn(from, to, dt)
    local off = (to - from + 180) % 360 - 180
    local most = R.TURN_V * dt
    if math.abs(off) <= most then return to % 360 end
    return (from + (off > 0 and most or -most)) % 360
end
return W
end
