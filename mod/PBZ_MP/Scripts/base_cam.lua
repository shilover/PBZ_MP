-- base_cam.lua —— 12-08 §521（docs/SHARED_BASE_1208.md 包 2）：观战用的几件共用件，放基础包（全局表，主代码块的 local 已满）：
--   CAM      —— 2e 观战镜头：平滑跟一个人（多人 MP.specFollowCam 挪来，参数各调用方自己传）+ 建镜头 / 切视角 / 自由视角（引擎部分在适配层
--               G.camCreate / camView / camFree）。§522 补：旧版观战的侧面镜头 / 避挡（藏挡视线的物件、拉近镜头）也挪来了，
--               状态放调用方给的表（CAM.sideState / sidePlace / sideOcclude / sideOwn）
--   SELFHIDE —— 2f 观战时藏起自己（藏、冻、关输入、锁血、游戏无敌、摘出招输入，各调用方按原来的选哪几样）+ 等脚下地面加载回来
-- 玩法经 BASEX.multiCtx / driverCtx 的 cam / selfHide 拿；老基础包没有 = 玩法退回自己的。
return function(P__)
local out, ST, G, LO, getP1, valid, now = P__.out, P__.ST, P__.G, P__.LO, P__.getP1, P__.valid, P__.now

-- ---------------------------------------------------------------- 2e 镜头
CAM = {}
-- 平滑跟一个人（12-02 多人观战"跟一个人"，照旧版 1v1 观战的手感）：看的点 LOOK_T、镜头位置 EYE_T 指数跟；一帧最多补 DT_MAX 秒；
-- 镜头方向只朝"他往哪走"慢慢偏（YAW_T，速度 MOVE_T 平滑后超过 MOVE_MIN 才转）；第一次 / 换人 / 一下差 JUMP 以上直接到位、放在他背后。
-- K = 参数表（DIST / UP / LOOK_Z / LOOK_T / EYE_T / YAW_T / MOVE_T / MOVE_MIN / DT_MAX / JUMP，调用方自己的），sm = 存状态的表（状态放 sm.fc），
-- idx = 看的是谁，l = 位置，face = 朝向（度），tn = 现在。返回 eye, look, yaw。纯计算，不碰引擎
function CAM.follow(K, sm, idx, l, face, tn)
    local c = sm.fc
    local function eyeOf(p, yawDeg)
        local r = math.rad(yawDeg)
        return { X = p.X - math.cos(r) * K.DIST, Y = p.Y - math.sin(r) * K.DIST, Z = p.Z + K.UP }
    end
    if not c or c.idx ~= idx or (l.X - c.X) ^ 2 + (l.Y - c.Y) ^ 2 + (l.Z - c.Z) ^ 2 > K.JUMP ^ 2 then
        c = { idx = idx, X = l.X, Y = l.Y, Z = l.Z, rx = l.X, ry = l.Y, vx = 0.0, vy = 0.0, yaw = face or 0.0, at = tn }
        c.eye = eyeOf(c, c.yaw)
        sm.fc = c
        return c.eye, { X = c.X, Y = c.Y, Z = c.Z + K.LOOK_Z }, c.yaw
    end
    local raw = tn - c.at
    c.at = tn
    if raw <= 0 then return c.eye, { X = c.X, Y = c.Y, Z = c.Z + K.LOOK_Z }, c.yaw end
    local dt = math.min(K.DT_MAX, raw)
    local function k(T) return 1.0 - math.exp(-dt / T) end
    -- 走动方向：按两帧真实间隔算速度（卡顿那帧不会算出假的高速），再平滑
    local kv = k(K.MOVE_T)
    c.vx = c.vx + ((l.X - c.rx) / raw - c.vx) * kv
    c.vy = c.vy + ((l.Y - c.ry) / raw - c.vy) * kv
    c.rx, c.ry = l.X, l.Y
    if c.vx * c.vx + c.vy * c.vy > K.MOVE_MIN ^ 2 then
        local want = math.deg(math.atan(c.vy, c.vx))
        local d = (want - c.yaw + 180.0) % 360.0 - 180.0      -- 走近的那边转
        c.yaw = c.yaw + d * k(K.YAW_T)
    end
    local kl = k(K.LOOK_T)
    c.X, c.Y, c.Z = c.X + (l.X - c.X) * kl, c.Y + (l.Y - c.Y) * kl, c.Z + (l.Z - c.Z) * kl
    local tgt, ke = eyeOf(c, c.yaw), k(K.EYE_T)
    c.eye = { X = c.eye.X + (tgt.X - c.eye.X) * ke, Y = c.eye.Y + (tgt.Y - c.eye.Y) * ke, Z = c.eye.Z + (tgt.Z - c.eye.Z) * ke }
    return c.eye, { X = c.X, Y = c.Y, Z = c.Z + K.LOOK_Z }, c.yaw
end
-- 从镜头位置看向 look 的朝向
function CAM.rotTo(eye, look)
    local hx, hy, hz = look.X - eye.X, look.Y - eye.Y, look.Z - eye.Z
    return { Pitch = math.deg(math.atan(hz, math.sqrt(hx * hx + hy * hy))), Yaw = math.deg(math.atan(hy, hx)), Roll = 0.0 }
end
-- 建镜头 / 切视角 / 自由视角（适配层）；适配层没有（不该出现，基础包和适配层一起发）= nil / false
function CAM.create(p1, pos, rot, what) return G.camCreate and G.camCreate(p1, pos, rot, what) or nil end
function CAM.view(pc, target, blend) if G.camView then return G.camView(pc, target, blend) end; return false, "没有适配层 camView" end
function CAM.free(pc, cam, on) if G.camFree then G.camFree(pc, cam, on) end end

-- ---------------------------------------------------------------- 2e（§522 补）旧版观战的侧面镜头 / 避挡，做成"各自一份状态"
-- 以前这整套（§167.1–§167.6：挡视线的小物件 / 植被藏掉、藏不了的换角度或拉近、平滑）全在 pbz_spec.lua 里、状态挂在观战的全局 SP 上，
-- 多人房观战经 SP.extCam.place / occlude 临时换 SP 的字段借用（没装观战 mod 多人就没有避挡）。现在函数挪到这里，
-- 状态放在调用方给的表 st 里（藏了哪些、平滑量、转角、植被列表……）：旧版观战传 SP 自己（字段名和原来一模一样），
-- 多人观战自己 CAM.sideState() 一份，不再借观战的全局。时间常数 / 阈值 / 日志原样。
CAM.SIDE_NAMES = { "侧面中点", "跟 A（看向 B）", "跟 B（看向 A）", "自由视角（鼠标转、WASD 飞、Shift 加速）" }
CAM.SIDE_FREE = 4
local SIDE_DEF = {
    CAM_SIDE = 650.0, CAM_UP = 230.0, CAM_BACK = 420.0, CAM_PAD = 40.0,
    HIDE_MAX = 1500.0, HIDE_KEEP = 1.0, SIGHT_SEC = 0.1, PICK_SEC = 0.5, TURN = 1.5,
    TURN_WAIT = 1.0, TURN_HOLD = 2.0, HOME_WAIT = 1.5,
    TUBE_R = 150.0, HIDE_MAX_WALL = 5000.0, HISM_SEC = 10.0, INST_MAX = 60,
    EYE_T = 0.6, LOOK_T = 0.3, TURN_T = 0.8, CLIP_IN_T = 0.08, CLIP_OUT_T = 0.6,
    camOff = 0.0, camOffT = 0.0, clipK = 1.0,
}
local FREE_SPEED, FREE_FAST = 900.0, 2700.0          -- 自由视角飞行速度（厘米 / 秒），按住 Shift 用快的
-- 补上没有的字段（已有的不动：旧版观战传 SP，SP 上本来就有这些）。st.spreadOk(名字) = 一帧一个名额（没有 = 不拦）
function CAM.sideState(st)
    st = st or {}
    for k, v in pairs(SIDE_DEF) do if st[k] == nil then st[k] = v end end
    if st.AUTO_OFFS == nil then st.AUTO_OFFS = { 0.0, 0.6, -0.6, 1.2, -1.2, math.pi, math.pi - 0.6, math.pi + 0.6 } end
    st.hidden, st.hideOk = st.hidden or {}, st.hideOk or {}
    st.instHidden, st.meshHalf = st.instHidden or {}, st.meshHalf or {}
    if st.spreadOk == nil then st.spreadOk = function() return true end end
    return st
end
local HIDE_SKIP = { "Landscape", "HLOD", "WorldPartition", "Water", "Sky", "Character", "Pawn", "Volume", "Renewal", "Hun_C", "Monster", "NPC" }
local PASS_CLS = { "Character", "Pawn", "Monster", "Renewal", "Hun_C", "NPC" }
local function pathOf(o) return G.pathOf and G.pathOf(o) or tostring(o) end
local function short(x) return G.short and G.short(x) or tostring(x) end
-- 能不能藏：类名不在 HIDE_SKIP 里、包围盒不大。按路径缓存（同一个物件只问一次）
local function hideable(st, act, comp)
    if st.hideOff or not (G.actorInfo and G.setHidden) then return false end
    local key = pathOf(act)
    local c = st.hideOk[key]
    if c ~= nil then return c end
    local cls, ext = G.actorInfo(act, comp)
    local lim = (cls and (cls:find("SplineWall", 1, true) or cls:find("Fence", 1, true))) and st.HIDE_MAX_WALL or st.HIDE_MAX
    local ok = cls ~= nil and ext ~= nil and ext <= lim
    if ok then for _, k in ipairs(HIDE_SKIP) do if cls:find(k, 1, true) then ok = false; break end end end
    st.hideOk[key] = ok
    if ok and not st.hideLogged then st.hideLogged = true; out("观战镜头：挡视线的 %s（半边长 %.0f）藏起来了（以后不再记）", tostring(cls), ext) end
    return ok
end
-- 角色（别的玩家替身 / 怪）挡在中间不算挡：射线穿过去接着找。按路径缓存
local function passThrough(st, act, comp)
    local key = pathOf(act)
    st.passOk = st.passOk or {}
    local c = st.passOk[key]
    if c ~= nil then return c end
    local cls = G.actorInfo and G.actorInfo(act, comp) or nil
    c = false
    if cls then for _, k in ipairs(PASS_CLS) do if cls:find(k, 1, true) then c = true; break end end end
    st.passOk[key] = c
    return c
end
-- 从 look 看 eye 能不能看到：返回 true（看得到；挡着的都是能藏的，doHide 时顺手藏掉）/ false + 第一个藏不了的碰撞点
local function sight(st, look, eye, a, b, doHide, tn)
    if st.traceOff or not G.traceActor then return true end
    local ign = {}
    for _, x in ipairs({ a and a.pup, b and b.pup, getP1() }) do if valid(x) then ign[#ign + 1] = x end end
    for _ = 1, 6 do
        local hp, act, err, comp = G.traceActor(st.camActor, look, eye, ign)
        if err then st.traceOff = true; out("!! 观战镜头碰撞关掉了：%s", err); return true end
        if not hp then return true end
        local hx, hy, hz = hp.X - look.X, hp.Y - look.Y, hp.Z - look.Z
        if hx * hx + hy * hy + hz * hz < 80.0 * 80.0 then return true end    -- 起点就在东西里（替身 / 自己的胶囊）：不算
        if act and passThrough(st, act, comp) then
            ign[#ign + 1] = act
        elseif not (act and hideable(st, act, comp)) then
            local key = act and pathOf(act) or "?"
            st.blockSeen = st.blockSeen or {}
            if not st.blockSeen[key] and (st.blockN or 0) < 12 then
                st.blockSeen[key], st.blockN = true, (st.blockN or 0) + 1
                if act then
                    local cls, ext = G.actorInfo(act, comp)
                    out("观战镜头：挡视线的 %s（类 %s，半边长 %s）不能藏", short(key), tostring(cls), ext and string.format("%.0f", ext) or "?")
                else
                    out("观战镜头：射线打到东西，但拿不到是哪个物件（第 %d 种）", st.blockN)
                end
            end
            return false, hp
        elseif doHide then
            local key = pathOf(act)
            local h = st.hidden[key]
            if not h then
                if not G.setHidden(act, true) then st.hideOk[key] = false; return false, hp end
                h = { actor = act }
                st.hidden[key] = h
            end
            h.at = tn
        end
        if not passThrough(st, act, comp) then ign[#ign + 1] = act end      -- 角色上面已经加过
    end
    return true
end
-- 不挡了 HIDE_KEEP 秒的显示回来；all = 全显示回来
local function unhide(st, tn, all)
    for key, h in pairs(st.hidden) do
        if all or tn - h.at > st.HIDE_KEEP then
            if valid(h.actor) then G.setHidden(h.actor, false) end
            st.hidden[key] = nil
        end
    end
    for key, h in pairs(st.instHidden) do      -- §167.5 植被实例：恢复原来的变换
        if all or tn - h.at > st.HIDE_KEEP then
            if valid(h.comp) then G.hismSetXf(h.comp, h.idx, h.xf) end
            st.instHidden[key] = nil
        end
    end
end
-- §167.5 管子：镜头和两人之间每隔 2×TUBE_R 一个球，球里能藏的物件、植被实例都藏起来
local function tubeHide(st, look, eye, a, b, tn)
    if st.tubeOff or not (G.overlapActors and G.hismList) then return end
    local dx, dy, dz = eye.X - look.X, eye.Y - look.Y, eye.Z - look.Z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < st.TUBE_R * 2 then return end
    local ign = {}
    for _, x in ipairs({ a and a.pup, b and b.pup, getP1() }) do if valid(x) then ign[#ign + 1] = x end end
    if not st.hism or (tn - (st.hismAt or -99) > st.HISM_SEC and st.spreadOk("观战·植被列表")) then st.hism, st.hismAt = G.hismList(), tn end
    local newInst = 0
    local t = st.TUBE_R * 1.5
    while t <= len do
        local k = t / len
        local c = { X = look.X + dx * k, Y = look.Y + dy * k, Z = look.Z + dz * k }
        local acts, err = G.overlapActors(st.camActor, c, st.TUBE_R, ign)
        if err then st.tubeOff = true; out("!! 观战镜头管子关掉了：%s", err); return end
        for _, act in ipairs(acts) do
            local okH = hideable(st, act)
            local dk = pathOf(act)
            st.tubeSeen = st.tubeSeen or {}
            if not st.tubeSeen[dk] and (st.tubeSeenN or 0) < 30 then
                st.tubeSeen[dk], st.tubeSeenN = true, (st.tubeSeenN or 0) + 1
                local cls, ext = G.actorInfo(act)
                out("观战镜头管子：碰到 %s（类 %s，半边长 %s）→ %s", short(dk), tostring(cls), ext and string.format("%.0f", ext) or "?", okH and "藏" or "不藏")
            end
            if okH then
                local key = pathOf(act)
                local h = st.hidden[key]
                if not h then
                    if G.setHidden(act, true) then h = { actor = act }; st.hidden[key] = h end
                end
                if h then h.at = tn end
            end
        end
        for _, e in ipairs(st.hism) do
            local ex, ey, ez = e.o.X - c.X, e.o.Y - c.Y, e.o.Z - c.Z
            if valid(e.comp) and ex * ex + ey * ey + ez * ez < (e.r + st.TUBE_R) ^ 2 then
                local half = st.meshHalf[e.comp]
                if half == nil then
                    half = G.meshHalf(e.comp) or false; st.meshHalf[e.comp] = half
                    if (st.compSeenN or 0) < 15 then
                        st.compSeenN = (st.compSeenN or 0) + 1
                        out("观战镜头管子：靠近实例组件 %s（网格半边长 %s，组件包围球 %.0f）", short(pathOf(e.comp)), half and string.format("%.0f", half) or "?", e.r)
                    end
                end
                for _, i in ipairs(G.hismInstancesIn(e.comp, c, st.TUBE_R)) do
                    local key = pathOf(e.comp) .. "#" .. i
                    local h = st.instHidden[key]
                    if h then h.at = tn
                    elseif newInst < st.INST_MAX then
                        local xf = G.hismXf(e.comp, i)
                        local big = xf and half and half * math.max(xf.Scale3D.X, xf.Scale3D.Y, xf.Scale3D.Z) > st.HIDE_MAX
                        if xf and not big then
                            local tiny = { Rotation = xf.Rotation, Translation = xf.Translation, Scale3D = { X = 0.001, Y = 0.001, Z = 0.001 } }
                            if G.hismSetXf(e.comp, i, tiny) then
                                st.instHidden[key] = { comp = e.comp, idx = i, xf = xf, at = tn }
                                newInst = newInst + 1
                                st.instN = (st.instN or 0) + 1
                                if st.instN == 1 then out("观战镜头管子：第一次藏植被 / 实例（%s 第 %d 个）", short(pathOf(e.comp)), i) end
                            end
                        end
                    end
                end
            end
        end
        if t >= len then break end
        t = math.min(t + st.TUBE_R * 2, len)
    end
end
-- 全部显示回来、"能不能藏"的缓存 / 植被列表清掉（观战结束）
function CAM.sideUnhideAll(st) unhide(st, 0.0, true); st.hideOk = {}; st.hism, st.meshHalf, st.probed = nil, {}, nil end
-- 拉近比例：看不到时拉到碰撞点前面 CAM_PAD
local function clipK(st, look, eye, hp)
    local dx, dy, dz = eye.X - look.X, eye.Y - look.Y, eye.Z - look.Z
    local full = math.sqrt(dx * dx + dy * dy + dz * dz)
    if full < 1.0 then return 1.0 end
    local hx, hy, hz = hp.X - look.X, hp.Y - look.Y, hp.Z - look.Z
    local d = math.sqrt(hx * hx + hy * hy + hz * hz)
    if not st.clipLogged then st.clipLogged = true; out("观战镜头：撞到地形，拉近到 %.0f / %.0f（以后不再记）", d - st.CAM_PAD, full) end
    return math.max(0.0, d - st.CAM_PAD) / full
end
local function wrap(x) return (x + math.pi) % (2 * math.pi) - math.pi end
local function locOf(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local KEYS = {}
local function keyDown(pc, name)
    local k = KEYS[name]
    if not k then k = { KeyName = FName(name) }; KEYS[name] = k end
    local ok, v = pcall(function() return pc:IsInputKeyDown(k) end)
    return ok and v == true
end
-- 自由视角：鼠标转的是玩家控制器的朝向，镜头每帧照着它转；WASD / Shift 飞（同旧版观战 placeFree）
local function sideFly(st, cam)
    local pc = G.getP1PC and G.getP1PC()
    if not valid(pc) then return end
    local c = os.clock()
    local dt = math.min(0.1, c - (st.freeAt or c))
    st.freeAt = c
    local okR, r = pcall(function() return pc:GetControlRotation() end)
    local p = locOf(cam)
    if not (okR and r and p) then return end
    local pitch = r.Pitch > 180.0 and r.Pitch - 360.0 or r.Pitch
    local cp, sp_, cy, sy = math.cos(math.rad(pitch)), math.sin(math.rad(pitch)), math.cos(math.rad(r.Yaw)), math.sin(math.rad(r.Yaw))
    local f = { X = cp * cy, Y = cp * sy, Z = sp_ }
    local rt = { X = -sy, Y = cy, Z = 0.0 }
    local mf = (keyDown(pc, "W") and 1 or 0) - (keyDown(pc, "S") and 1 or 0)
    local mr = (keyDown(pc, "D") and 1 or 0) - (keyDown(pc, "A") and 1 or 0)
    local v = (keyDown(pc, "LeftShift") and FREE_FAST or FREE_SPEED) * dt
    if mf ~= 0 and mr ~= 0 then v = v * 0.7071 end
    p = { X = p.X + (f.X * mf + rt.X * mr) * v, Y = p.Y + (f.Y * mf + rt.Y * mr) * v, Z = p.Z + f.Z * mf * v }
    pcall(function() cam:K2_SetActorLocationAndRotation(p, { Pitch = pitch, Yaw = r.Yaw, Roll = 0.0 }, false, {}, true) end)
end
-- 摆一帧侧面镜头（= 旧版观战 placeCam）：mode 1 侧面中点（被挡换角度、正侧面不挡了转回去）/ 2 跟 A / 3 跟 B / SIDE_FREE 自由视角；
-- a / b = 两个人（.pup / .idle）。fly = 自由视角时怎么飞（不给 = 上面 sideFly）。st.camActor 要是 cam（射线 / 重叠查询用它当忽略对象）
function CAM.sidePlace(st, cam, a, b, mode, tn, fly)
    st.camActor = cam
    if mode == CAM.SIDE_FREE then
        if next(st.hidden) or next(st.instHidden) then unhide(st, 0.0, true) end      -- §167.3 自由视角不藏东西
        if valid(cam) then (fly or sideFly)(st, cam) end
        return
    end
    if not (valid(cam) and a and b and valid(a.pup) and valid(b.pup)) then return end
    local la, lb = locOf(a.pup), locOf(b.pup)
    if not (la and lb) then return end
    -- §141 一路没人：那个替身藏着，镜头只对着在的那个（当另一个在它前面 3 米）
    if a.idle and not b.idle then local r = math.rad(G.yawOf and G.yawOf(b.pup) or 0); la = { X = lb.X + math.cos(r) * 300, Y = lb.Y + math.sin(r) * 300, Z = lb.Z }
    elseif b.idle and not a.idle then local r = math.rad(G.yawOf and G.yawOf(a.pup) or 0); lb = { X = la.X + math.cos(r) * 300, Y = la.Y + math.sin(r) * 300, Z = la.Z } end
    local dx, dy = lb.X - la.X, lb.Y - la.Y
    local len = math.max(1.0, math.sqrt(dx * dx + dy * dy))
    local ux, uy = dx / len, dy / len
    local eye, look
    tn = tn or now()
    if mode == 1 then
        local mx, my, mz = (la.X + lb.X) / 2, (la.Y + lb.Y) / 2, (la.Z + lb.Z) / 2
        local side = st.CAM_SIDE + len * 0.5
        look = { X = mx, Y = my, Z = mz + 60.0 }
        local base = math.atan(ux, -uy)
        local function eyeAt(off) local r = base + off; return { X = mx + math.cos(r) * side, Y = my + math.sin(r) * side, Z = mz + st.CAM_UP } end
        if tn - (st.pickAt or 0) >= st.PICK_SEC then
            st.pickAt = tn
            local blocked = not sight(st, look, eyeAt(st.camOffT), a, b, false, tn)
            if blocked then st.blockedAt = st.blockedAt or tn else st.blockedAt = nil end
            if blocked and tn - st.blockedAt >= st.TURN_WAIT and tn - (st.turnedAt or -99) >= st.TURN_HOLD then
                local best, bd
                for _, off in ipairs(st.AUTO_OFFS) do
                    local d = math.abs(wrap(off - st.camOff))
                    if (not bd or d < bd - 1e-6) and sight(st, look, eyeAt(off), a, b, false, tn) then best, bd = off, d end
                end
                if best and best ~= st.camOffT then
                    st.camOffT, st.turnedAt, st.blockedAt = best, tn, nil
                    st.turns = (st.turns or 0) + 1
                    if st.turns <= 3 or st.turns % 20 == 0 then out("观战镜头：侧面被挡，换个角度（%.0f°，第 %d 次）", math.deg(best), st.turns) end
                end
            end
            local home = math.abs(wrap(st.camOffT)) <= math.pi / 2 and 0.0 or math.pi
            if not blocked and math.abs(wrap(st.camOffT - home)) > 1e-3 and sight(st, look, eyeAt(home), a, b, false, tn) then
                st.homeAt = st.homeAt or tn
                if tn - st.homeAt >= st.HOME_WAIT and tn - (st.turnedAt or -99) >= st.TURN_HOLD then
                    st.camOffT, st.turnedAt, st.homeAt = home, tn, nil
                    st.homes = (st.homes or 0) + 1
                    if st.homes <= 3 or st.homes % 20 == 0 then out("观战镜头：正侧面不挡了，转回去（%.0f°，第 %d 次）", math.deg(home), st.homes) end
                end
            else
                st.homeAt = nil
            end
        end
        local dt = math.min(0.1, math.max(0.0, tn - (st.turnAt or tn))); st.turnAt = tn
        local diff = wrap(st.camOffT - st.camOff)
        st.camOff = math.abs(diff) < 0.001 and st.camOffT or st.camOff + diff * (1 - math.exp(-dt / st.TURN_T))
        eye = eyeAt(st.camOff)
    else
        local me, other, s = la, lb, 1
        if mode == 3 then me, other, s = lb, la, -1 end
        eye = { X = me.X - ux * s * st.CAM_BACK, Y = me.Y - uy * s * st.CAM_BACK, Z = me.Z + st.CAM_UP }
        look = { X = other.X, Y = other.Y, Z = other.Z + 60.0 }
    end
    local dt = math.min(0.1, math.max(0.0, tn - (st.smAt or tn))); st.smAt = tn
    local function ease(cur, tgt, T)
        if not cur then return tgt end
        local k = 1 - math.exp(-dt / T)
        return { X = cur.X + (tgt.X - cur.X) * k, Y = cur.Y + (tgt.Y - cur.Y) * k, Z = cur.Z + (tgt.Z - cur.Z) * k }
    end
    st.eyeS, st.lookS = ease(st.eyeS, eye, st.EYE_T), ease(st.lookS, look, st.LOOK_T)
    eye, look = st.eyeS, st.lookS
    if tn - (st.sightAt or 0) >= st.SIGHT_SEC and st.spreadOk("观战·镜头避挡") then
        st.sightAt = tn
        if not st.probed and G.tubeProbe and tn - (st.statAt or tn) > 3.0 then st.probed = true; pcall(G.tubeProbe, eye) end
        local okT, errT = pcall(tubeHide, st, look, eye, a, b, tn)
        if not okT and not st.tubeErr then st.tubeErr = true; out("!! 观战镜头管子出错：%s", tostring(errT)) end
        local ok, hp = sight(st, look, eye, a, b, true, tn)
        st.clipK = ok and 1.0 or clipK(st, look, eye, hp)
        unhide(st, tn, false)
    end
    local cs = st.clipS or st.clipK
    st.clipS = cs + (st.clipK - cs) * (1 - math.exp(-dt / (st.clipK < cs and st.CLIP_IN_T or st.CLIP_OUT_T)))
    if st.clipS < 0.999 then
        eye = { X = look.X + (eye.X - look.X) * st.clipS, Y = look.Y + (eye.Y - look.Y) * st.clipS, Z = look.Z + (eye.Z - look.Z) * st.clipS }
    end
    local hx, hy, hz = look.X - eye.X, look.Y - eye.Y, look.Z - eye.Z
    local rot = { Pitch = math.deg(math.atan(hz, math.sqrt(hx * hx + hy * hy))), Yaw = math.deg(math.atan(hy, hx)), Roll = 0.0 }
    pcall(function() cam:K2_SetActorLocationAndRotation(eye, rot, false, {}, true) end)
end
-- 多人房"跟一个人"镜头的避挡（= 旧版观战 SP.extCam.occlude）：eye / look 由调用方算好（CAM.follow），
-- 每 SIGHT_SEC 秒把镜头和被看的人之间能藏的藏掉，藏不了的就把镜头拉到碰撞点前面；拉近快、放远慢。a = 被看的人（.pup）。返回调整后的 eye
function CAM.sideOcclude(st, cam, eye, look, a)
    if not (valid(cam) and eye and look) then return eye end
    st.camActor = cam
    local tn = now()
    local dt = math.min(0.1, math.max(0.0, tn - (st.occAt or tn))); st.occAt = tn
    local ok, err = pcall(function()
        if tn - (st.sightAt or 0) >= st.SIGHT_SEC and st.spreadOk("多人观战·镜头避挡") then
            st.sightAt = tn
            local okT, errT = pcall(tubeHide, st, look, eye, a, nil, tn)
            if not okT and not st.tubeErr then st.tubeErr = true; out("!! 多人观战镜头管子出错：%s", tostring(errT)) end
            local seen, hp = sight(st, look, eye, a, nil, true, tn)
            st.clipK = seen and 1.0 or clipK(st, look, eye, hp)
            unhide(st, tn, false)
        end
    end)
    if not ok then
        if not st.occErr then st.occErr = true; out("!! 多人观战镜头避挡出错：%s", tostring(err)) end
        return eye
    end
    local cs = st.clipS or st.clipK
    st.clipS = cs + (st.clipK - cs) * (1 - math.exp(-dt / (st.clipK < cs and st.CLIP_IN_T or st.CLIP_OUT_T)))
    if st.clipS >= 0.999 then return eye end
    local k = st.clipS
    return { X = look.X + (eye.X - look.X) * k, Y = look.Y + (eye.Y - look.Y) * k, Z = look.Z + (eye.Z - look.Z) * k }
end
-- 观战结束：藏掉的场景物件显示回来、平滑 / 转角状态清掉（= SP.extCam.reset）
function CAM.sideReset(st)
    pcall(CAM.sideUnhideAll, st)
    st.camOff, st.camOffT, st.clipK, st.blockedAt, st.turnedAt = 0.0, 0.0, 1.0, nil, nil
    st.eyeS, st.lookS, st.clipS, st.smAt, st.turnAt, st.occAt, st.sightAt = nil, nil, nil, nil, nil, nil, nil
end
-- 多人观战自己的一份（接口同观战 mod 的 SP.extCam：names / FREE / place / free / occlude / reset），不再借观战的全局 SP。
-- spreadOk = 一帧一个名额（没有 = 不拦）。返回的表 .state 是这份状态
function CAM.sideOwn(spreadOk)
    local st = CAM.sideState({ spreadOk = spreadOk })
    local X = { names = CAM.SIDE_NAMES, FREE = CAM.SIDE_FREE, state = st, base = true }
    function X.place(cam, a, b, mode)
        local ok, err = pcall(CAM.sidePlace, st, cam, a, b, mode)
        if not ok and not st.extErr then st.extErr = true; out("!! 多人观战借镜头出错：%s", tostring(err)) end
        return ok
    end
    function X.free(cam, on)
        local pc = G.getP1PC and G.getP1PC()
        if not valid(pc) then return end
        CAM.free(pc, cam, on)
        if on then st.freeAt = os.clock() end
    end
    function X.occlude(cam, eye, look, a) return CAM.sideOcclude(st, cam, eye, look, a) end
    function X.reset() CAM.sideReset(st) end
    return X
end

-- ---------------------------------------------------------------- 2f 观战时藏起自己 / 等脚下地面
SELFHIDE = { INV_GE = G.INV_GE or (LO and LO.INV_GE) }
local function invGe() return SELFHIDE.INV_GE or G.INV_GE or (LO and LO.INV_GE) end
-- 藏起自己：opt.look 也忽略视角输入；opt.lock 锁血（G.lockSelf）；opt.inv = 日志里写的说法（挂游戏无敌）；opt.strip 摘掉出招类输入（§461.1）
-- 碰撞不关（2026-11-07 18:45 实测：关了碰撞，"掉出地图保护"一挪位置人就穿地掉下去摔死）。
-- 返回 { locked = lockSelf 的结果, invTried = 试过挂无敌, inv = 挂上没有, stripped = 试过摘输入, ctx = 摘下来的（挂回用）}
function SELFHIDE.hide(p1, pc, opt)
    opt = opt or {}
    local r = {}
    pcall(function() p1:SetActorHiddenInGame(true) end)
    local cm = G.rawProp and G.rawProp(p1, "CharacterMovement")
    if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end); pcall(function() cm:DisableMovement() end) end
    if valid(pc) then
        pcall(function() pc:SetIgnoreMoveInput(true) end)
        if opt.look then pcall(function() pc:SetIgnoreLookInput(true) end) end
    end
    if opt.lock then r.locked = G.lockSelf(p1) end
    if opt.inv and LO and LO.applyGE then r.invTried, r.inv = true, LO.applyGE(p1, invGe(), opt.inv) end
    if opt.strip and G.uiCtxStrip and G.combatCtx then
        local okS, list, desc = pcall(G.uiCtxStrip, G.combatCtx())
        r.stripped, r.ctx = true, okS and list or nil
        out("§461.1 观战摘出招输入：%s", okS and tostring(desc) or ("!! 出错 " .. tostring(list)))
    end
    return r
end
-- 撤掉藏自己时挂的无敌（只撤自己挂的）
function SELFHIDE.uninv(p1, why)
    if LO and LO.removeGE then LO.removeGE(p1, invGe(), why) end
end
-- 脚下 near 厘米内有没有地面（从脚上 50 厘米往下打射线，不算自己）；探不了 = nil
function SELFHIDE.groundNear(p1, l, near)
    return G.traceHit and G.traceHit(p1, { X = l.X, Y = l.Y, Z = l.Z + 50.0 }, { X = l.X, Y = l.Y, Z = l.Z - near }, { p1 }) or nil
end
-- 等脚下地面加载回来（12-02 退出观战陷进下层：镜头跟着别人走时本体那片被卸掉）：每 5 帧看一次，
-- o = { near = 厘米, maxSec = 最多等几秒, at = 开始时刻, current = function() 还是不是这一次在等, gone = function() 自己角色没了,
--       land = function(怎么落的) 恢复, timeout = function(p) 等太久了怎么办 → 返回说法 }
-- 没有逐帧回调 = false（调用方直接恢复）
function SELFHIDE.waitGround(o)
    if not (LOOP and LOOP.start) then return false end
    local function loc(p) local ok, l = pcall(function() return p:K2_GetActorLocation() end); return ok and l or nil end
    return LOOP.start("等脚下地面", nil, function()
        if not o.current() then return true end      -- 又进了观战（接手的人自己管）
        local p = getP1()
        if not valid(p) then if o.gone then o.gone() end; return true end
        local l = loc(p)
        if l and SELFHIDE.groundNear(p, l, o.near) then o.land("地面加载回来了，原地恢复"); return true end
        if now() - o.at < o.maxSec then return false end
        o.land(o.timeout(p))
        return true
    end, { frames = 5, travel = "ignore", result = true })
end
end
