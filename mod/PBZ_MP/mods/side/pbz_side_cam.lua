-- pbz_side_cam.lua —— 横版的路线坐标、侧面镜头、限位、出招朝向（纯计算，不碰引擎；tests/test_side1226.py）
-- 路线两种：直带子 L = { x, y, yaw }，yaw = 画面右边朝哪（度）；弯路 L = C.path(点)。s = 沿路线往右多远，t = 往画面里多远（厘米，路线中心为 0）。
return function()
local C = {
    FOV = 60.0, PITCH = 10.0, DIST = 1250.0, LOOK_Z = 70.0,
    LEAD = 160.0, LEAD_T = 0.6,      -- 镜头往面朝的方向多看一点，慢慢移过去
    S_T = 0.16, Z_T = 0.35, Z_DEAD = 130.0,      -- 左右跟随 / 上下跟随；跳一下不带着镜头上下晃
    DEPTH_K = 0.35,                  -- 人往里外走，镜头跟多少
    EDGE = 130.0, DT_MAX = 0.1, JUMP = 1500.0,
    REACH = 750.0, BACK = 60.0, MAX_TILT = 60.0,      -- 出招找目标：前方多远 / 贴身时稍微靠后的也算 / 最多往里外偏几度
}
local function ease(dt, T) return 1.0 - math.exp(-dt / T) end
function C.wrap(d) return (d + 180.0) % 360.0 - 180.0 end
function C.clampN(v, lo, hi) if lo > hi then return (lo + hi) / 2 end return math.max(lo, math.min(hi, v)) end
-- 弯路：L = C.path(点)，点 = { X, Y, 地面 Z, 往里能走多远, 往外能走多远 }，按行进方向排。s 从第一个点的 0 数到 L.len，两头外面按头尾那一段直着延长
function C.path(raw)
    local n, P = #raw, {}
    for i, r in ipairs(raw) do
        local z, k = 0.0, 0
        for j = math.max(1, i - 2), math.min(n, i + 2) do z, k = z + raw[j][3], k + 1 end      -- 地面起伏抹平一点，只给镜头和刷怪高度用
        P[i] = { x = raw[i][1], y = raw[i][2], z = z / k, wi = r[4] or 1e9, wo = r[5] or 1e9, s = 0.0 }
    end
    for i = 1, n - 1 do
        local a, q = P[i], P[i + 1]
        a.d = math.sqrt((q.x - a.x) ^ 2 + (q.y - a.y) ^ 2)
        a.ux, a.uy = (q.x - a.x) / a.d, (q.y - a.y) / a.d
        q.s = a.s + a.d
    end
    for i = 1, n do      -- 点上的朝向 = 前后两段的平均；累加着记，跨 180 度也能直接插值
        local a, q = P[math.max(1, i - 1)], P[math.min(n - 1, i)]
        local yaw = math.deg(math.atan(a.uy + q.uy, a.ux + q.ux))
        P[i].yaw = i == 1 and yaw or P[i - 1].yaw + C.wrap(yaw - P[i - 1].yaw)
    end
    return { pts = P, len = P[n].s }
end
local function at(L, s)      -- 第几段、段里走到几成（0–1）
    local P = L.pts
    local i = 1
    while i < #P - 1 and s > P[i + 1].s do i = i + 1 end
    return P[i], P[i + 1], math.max(0.0, math.min(1.0, (s - P[i].s) / P[i].d))
end
local function mix(L, s, k) local a, q, f = at(L, s); return a[k] + (q[k] - a[k]) * f end
function C.yawAt(L, s) if not L.pts then return L.yaw end return C.wrap(mix(L, s, "yaw")) end
function C.zAt(L, s) if not L.pts then return L.z end return mix(L, s, "z") end
function C.widthAt(L, s, half)      -- 往里、往外最多走多远
    if not L.pts then return half, half end
    return math.min(half, mix(L, s, "wi")), math.min(half, mix(L, s, "wo"))
end
function C.camYaw(L, s) return C.wrap(C.yawAt(L, s or 0.0) - 90.0) end      -- 镜头朝画面里；它的右手边正好是路的方向，所以摇杆右 = 往右走
function C.toLane(L, p)
    if L.pts then
        local P, bd, bs, bt = L.pts, nil, nil, nil
        for i = 1, #P - 1 do
            local a = P[i]
            local dx, dy = p.X - a.x, p.Y - a.y
            local u = dx * a.ux + dy * a.uy
            if u < 0 and i > 1 then u = 0.0 elseif u > a.d and i < #P - 1 then u = a.d end
            local ex, ey = dx - a.ux * u, dy - a.uy * u
            local d = ex * ex + ey * ey
            if not bd or d < bd then bd, bs, bt = d, a.s + u, (ex * a.uy - ey * a.ux) >= 0 and 1 or -1 end
        end
        return bs, bt * math.sqrt(bd)
    end
    local r = math.rad(L.yaw)
    local dx, dy = p.X - L.x, p.Y - L.y
    return dx * math.cos(r) + dy * math.sin(r), dx * math.sin(r) - dy * math.cos(r)
end
function C.toWorld(L, s, t)
    local r = math.rad(C.yawAt(L, s))
    if L.pts then
        local a = at(L, s)
        local u = s - a.s
        return a.x + a.ux * u + t * math.sin(r), a.y + a.uy * u - t * math.cos(r)
    end
    return L.x + s * math.cos(r) + t * math.sin(r), L.y + s * math.sin(r) - t * math.cos(r)
end
function C.halfView() return C.DIST * math.tan(math.rad(C.FOV / 2)) end      -- 路线中心那一层，画面半宽

-- st 存状态；b = { lo, hi } 这一段的左右边界；p = 人的位置；dir = 面朝右 1 / 左 -1。返回 镜头位置, 朝向
function C.frame(st, L, b, p, dt, dir)
    dt = math.max(0.0, math.min(C.DT_MAX, dt))
    local s, t = C.toLane(L, p)
    local half = C.halfView() * (1.0 + math.min(0.0, t * (1.0 - C.DEPTH_K)) / C.DIST) - C.EDGE      -- 站在路外侧离镜头近，那一层画面窄，到尽头也要整个人都在画面里
    st.lead = (st.lead or 0.0) + (C.LEAD * (dir or 1) - (st.lead or 0.0)) * ease(dt, C.LEAD_T)
    local want = C.clampN(s + st.lead, b.lo + half, b.hi - half)
    local h = p.Z - (C.zAt(L, s) or 0.0)      -- 离路面多高：上下坡时镜头跟着路走，跳起来不跟
    if not st.s or math.abs(s - st.s) > C.JUMP then st.s, st.t, st.z = want, t * C.DEPTH_K, h
    else
        st.s = st.s + (want - st.s) * ease(dt, C.S_T)
        st.t = st.t + (t * C.DEPTH_K - st.t) * ease(dt, C.Z_T)
        local dz = h - st.z
        if math.abs(dz) > C.Z_DEAD then
            local wz = h - (dz > 0 and C.Z_DEAD or -C.Z_DEAD)
            st.z = st.z + (wz - st.z) * ease(dt, C.Z_T)
        end
    end
    local pitch = L.pitch or C.PITCH
    local pr = math.rad(pitch)
    local x, y = C.toWorld(L, st.s, st.t - C.DIST * math.cos(pr))
    return { X = x, Y = y, Z = (C.zAt(L, st.s) or 0.0) + st.z + C.LOOK_Z + C.DIST * math.sin(pr) }, { Pitch = -pitch, Yaw = C.camYaw(L, st.s), Roll = 0.0 }
end

-- 超出带子多少：返回 nil（没超）/ 要挪多少 { X, Y }, 超出多少厘米
function C.fence(L, b, half, p)
    local s, t = C.toLane(L, p)
    local wi, wo = C.widthAt(L, s, half)
    local ds, dt = C.clampN(s, b.lo, b.hi) - s, C.clampN(t, -wo, wi) - t
    if math.abs(ds) < 0.5 and math.abs(dt) < 0.5 then return nil end
    local r = math.rad(C.yawAt(L, s))
    return { X = ds * math.cos(r) + dt * math.sin(r), Y = ds * math.sin(r) - dt * math.cos(r) }, math.sqrt(ds * ds + dt * dt)
end

-- 出招该朝哪：dir = 右 1 / 左 -1；mobs = { { X, Y }, … }。那一侧最近的一只（里外差得多的往后排），没有就正朝左 / 右。返回 yaw, 第几只
function C.aim(L, p, dir, mobs)
    local s, t = C.toLane(L, p)
    local best, bd
    for i, m in ipairs(mobs) do
        local ms, mt = C.toLane(L, m)
        local fwd, deep = (ms - s) * dir, mt - t
        if fwd > -C.BACK and fwd < C.REACH then
            local d = math.max(0.0, fwd) + math.abs(deep) * 1.5
            if not bd or d < bd then best, bd = i, d end
        end
    end
    local base = C.wrap(C.yawAt(L, s) + (dir > 0 and 0.0 or 180.0))
    if not best then return base end
    local m = mobs[best]
    return C.wrap(base + C.clampN(C.wrap(math.deg(math.atan(m.Y - p.Y, m.X - p.X)) - base), -C.MAX_TILT, C.MAX_TILT)), best
end
function C.side(L, yaw, s) return math.cos(math.rad(yaw - C.yawAt(L, s or 0.0))) >= 0 and 1 or -1 end      -- 现在朝哪一侧

-- 这个动作算不算出招（挨打、闪避、格挡、喝药、处决这些不去转他）
local NOT = { "_Hit_", "Dodge", "Medicine", "Stance", "Jump", "_PD_", "_DF_", "_DB_", "_DH_", "_DLP", "Defen", "Deflect", "GpBlock", "Break", "Lying", "Getup",
              "Launch", "Knock", "_Turn", "Equip", "Land", "Dea", "ExE", "_SEx_", "Execut", "Roll", "Climb", "Vault", "Revive", "Pickup", "Seq" }
function C.isAttack(mn)
    if not mn or mn == "" or not mn:find("Hun_", 1, true) then return false end
    if mn:find("^AM_Hun_%w+_Dash_") then return false end      -- 普通闪避；A_Dash 那种是招
    for _, k in ipairs(NOT) do if mn:find(k, 1, true) then return false end end
    return true
end
return C
end
