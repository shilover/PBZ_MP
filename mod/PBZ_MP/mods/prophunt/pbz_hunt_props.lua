-- pbz_hunt_props.lua —— 躲猫猫的物件：场上的假物件（每台按同一个种子摆）和变成物件的人（docs/PROPHUNT.md §5 / §6.2）
-- 人的替身由多人模块藏着（hidePeer），看得见的只有这里的模型：别人的直接按状态包的位置走，自己的挂在角色身上
return function(d)
local G, R, out, now = d.G, d.R, d.out, d.now
local P = {
    TAG = "prophunt",
    C = { x = 3454.0, y = 287226.0, z = 1999326.0 },      -- 场地中心（和登楼同一块，pbz_tower_mobs.lua 的 ARENA）
    PER = 3,                    -- 一拍摆几件
    FLOAT = 2.0,                -- 角色站着时脚底离地大约这么高；假物件也抬这么多，不然人变的那件看着高一点
    SNAP = 60.0,                -- 脚底和地面差这么多以内：站在地上就按地面摆（和假物件同一个高度）
    FAR = 500.0,                -- 离包里的位置这么远就直接摆过去
    DUST = "/Game/PBZContent/VFX/SceneFX/Common/NS_Common_DustBurst_001.NS_Common_DustBurst_001",
    -- 山贼扬沙那招（041_Bandit GA_Bandit_Skill_12 / 13）：地上一大片沙 + 被扬中的人屏幕上那层（12-25 用户要的）
    SAND = "/PBZVFXPack/VFX/BattleFX/Bandit/NS_Bandits_Smoke_101.NS_Bandits_Smoke_101",
    SAND_EYE = "/PBZVFXPack/VFX/BattleFX/Bandit/NS_Bandit_Smoke_Post.NS_Bandit_Smoke_Post",
    SAND_R = 600.0,             -- 离多近会糊到
    -- 搜寻者整个屏幕罩一层沙：多浓、停几秒、几秒淡掉。小怪那招盖住视线靠的也是全屏那层，不是地上的沙
    SCREEN = { dens = 0.95, hold = 2, fade = 3, col = { 0.30, 0.22, 0.13 } },
    -- 声音（12-25 用户试听后定的，不要锣声）：bell 躲的人露馅的铃、halt 人群里让路人都停的铃、scan 搜魂；后面的数 = 叠几声、单声音量百分之几（bell / scan 再按距离变响）
    SND = {
        bell = { "/Game/Wwise/Events/SFX/Combat/Special/Monster_Special/XunQuanKe/SFX_Combat_Special_XunQuanKe_YaoLing_Pan", 1, 100 },
        halt = { "/Game/Wwise/Events/Amb/Points/XiMeng/SFX_AMB_Point_XiMeng_CiTang_Bell_OneShot", 1, 200 },
        scan = { "/Game/Wwise/Events/UI/UI_Int/UI_Map/SFX_UI_Int_Map_Select_Bell_Confirm", 1, 100 },
        sand = { "/Game/Wwise/Events/SFX/Combat/Special/Monster_Special/Bandit/SFX_Combat_Special_Bandit_Shield_Dust", 1, 100 },
    },
    FX_SEC = 2.0, FX_MAX = 24,      -- 一团烟尘留几秒、最多同时几团
    list = {}, act = {}, q = {}, hid = {}, fx = {}, sway = {}, kind = "prop",
}
local function p1() local a = G.getP1(); return G.valid(a) and a or nil end
local function locOf(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
-- 隐身的淡影：P.veil = 第几种样子，P.alpha = 多不透明（0–1）。前 4 种是真半透明的材质（BLEND_Translucent，参数 Alpha_A）；
-- 第 5 种是绝影分身那种，镂空打小孔装出来的透明，淡了就是一身网点（12-25 用户看过不行），留着对比和兜底
local PM, JY = "/PBZVFXPack/VFX/BattleFX/Common/Assets/M_FX_PhantomMode_001", "/PBZVFXPack/VFX/BattleFX/Weapon/HeiShang/Assets/MI_FX_PhantomMode_JueYing_001"
local READ = { s = { "Alpha_A", "Power", "EyeAdaptionAffect", "DepthCullOffset", "CapsuleExtendsLength" }, v = { "ColorA", "ColorB", "ColorC" } }
local function soft(name, en, hi, lo)      -- hi / lo：边缘 / 中间多亮；不给就用材质原来的颜色
    return { name = name, en = en, path = PM, make = function(al)
        local v = hi and { ColorA = { hi, hi, hi * 1.08, al }, ColorB = { lo, lo, lo * 1.08, al }, ColorC = { lo, lo, lo * 1.08, al } } or nil
        return { v = v, s = { Alpha_A = al }, read = READ }
    end }
end
P.VEIL = { soft("灰影", "GRAY", 0.25, 0.08), soft("亮边", "BRIGHT EDGE", 0.8, 0.05), soft("暗影", "DARK", 0.03, 0.01), soft("原色", "ORIGINAL"),
    { name = "网点", en = "DOTTED", path = JY, make = function(al)
        return { v = { ColorA = { 0.12, 0.12, 0.13, al }, ColorB = { 0.0, 0.0, 0.0, al * 0.5 }, ColorC = { 0.04, 0.04, 0.04, al } },
                 s = { CenterOpacity = al * 0.5, ColorFresnelPower = 2.0, UseBaseColor = 0.0, BaseColorEmissiveIntensity = 0.0 } } end } }
P.veil, P.alpha = 1, 0.05      -- 灰影、5%（12-25 用户在试看页定的）；对局里按距离和动作再乘几倍（R.veilX）
function P.veilOn(b, i, al) local o = P.VEIL[i]; return G.manMat(b.h, o.path, P.TAG, o.make(al or P.alpha)) end
-- 每帧：把淡影往想要的浓度（to，0–1）推，约 0.3 秒到位；淡到没有就藏起来。改材质最多 0.1 秒一次
function P.fade(h, to, dt, tn)
    local al = h.al or 0
    al = al + (to - al) * math.min(1, dt * 8)
    if math.abs(to - al) < 0.002 then al = to end
    h.al = al
    local show = al >= 0.004
    if show and h.body.h.mids and math.abs(al - (h.alSet or -1)) >= 0.002 and (not h.alAt or tn - h.alAt >= 0.1 or tn < h.alAt) then
        h.alSet, h.alAt = al, tn
        G.manMatSet(h.body.h, P.VEIL[P.veilI or P.veil].make(math.min(1, al)))
    end
    if show ~= h.shown then h.shown = show; G.setHidden(h.a, not show) end
end
local C = d.W and d.mkCrowd and d.mkCrowd({ G = G, R = R, W = d.W, P = P, out = out, now = now }) or nil      -- 混入人群的路人
P.crowd = C
function P.mesh(kind) return G.propAsset(R.KINDS[kind].mesh, P.TAG) end
local function ground(a, x, y)
    local h = G.traceHit(a, { X = x, Y = y, Z = P.C.z + 250.0 }, { X = x, Y = y, Z = P.C.z - 400.0 }, { a })
    return h and h.Z or nil
end
P.ground = function(x, y) local a = p1(); return a and ground(a, x, y) end

function P.dust(x, y, z, scale)
    local a = p1()
    if not a then return end
    local c, why = G.spawnFxAt(a, P.DUST, { X = x, Y = y, Z = z }, scale or 1.0, true)
    if c then P.fx[#P.fx + 1] = { c = c, till = now() + P.FX_SEC } end
    if not c and not P.fxBad then P.fxBad = true; out("!! 躲猫猫：烟尘特效放不出来：%s", tostring(why)) end
end
-- 最多留这么久，多了收最早的：省得特效自己不结束时一直堆着
function P.fxStep(tn, all)
    local s = P.tint
    if s and (all or tn >= s.till) then      -- 屏幕上那层：停够了就慢慢淡掉；收场时直接撤
        P.tint = nil
        if all then G.blackout(false) else G.screenTint(s.dens, 0.0, P.SCREEN.fade, P.SCREEN.col, false) end
    end
    for i = #P.fx, 1, -1 do
        if all or tn >= P.fx[i].till or #P.fx - i >= P.FX_MAX then
            local o = table.remove(P.fx, i)
            if G.destroyComps then G.destroyComps({ o.c }) end
        end
    end
end
-- 被砍中第一下：朝 (tx, ty) 的搜寻者扬一把沙，只罩搜寻者，趁机跑掉；eye = 我是搜寻者，屏幕也盖住。
-- 躲的人身边什么都不留：留了等于给人指路（12-25 用户）
function P.sand(h, tx, ty, eye)
    local a = p1()
    if not (a and h and h.x) then return end
    local function put(path, x, y, z, yaw, sec)
        local c, why = G.spawnFxAt(a, path, { X = x, Y = y, Z = z }, 1.0, true, yaw)
        if c then P.fx[#P.fx + 1] = { c = c, till = now() + sec }
        elseif not P.sandBad then P.sandBad = true; out("!! 躲猫猫：扬沙放不出来（%s）：%s", path, tostring(why)) end
    end
    local c = P.SCREEN
    local all = c.hold + c.fade
    local x, y = tx or h.x, ty or h.y
    put(P.SAND, x, y, h.z, tx and math.deg(math.atan(ty - h.y, tx - h.x)) or 0.0, all)
    P.sound("sand", x, y, h.z)
    if not eye then return end
    local l = locOf(a)
    if not l or (l.X - h.x) ^ 2 + (l.Y - h.y) ^ 2 > P.SAND_R ^ 2 then return end
    put(P.SAND_EYE, l.X, l.Y, l.Z, 0.0, all)
    G.screenTint(0.0, c.dens, 0.15, c.col, true)
    P.tint = { till = now() + c.hold, dens = c.dens }
end
function P.sound(what, x, y, z, k)      -- k = 再乘多少（按距离）
    local s = P.SND[what]
    local id = G.soundAt(s[1], { X = x, Y = y, Z = z + 50.0 }, s[2], P.TAG, s[3] / 100 * (k or 1.0))
    if (not id or id == 0) and not s.bad then s.bad = true; out("!! 躲猫猫：声音 %s 没放出来（%s）", what, tostring(id)) end
end
function P.ring(x, y, z, d) P.sound("bell", x, y, z, R.loud(d)) end      -- d = 离我多远

-- ---------------------------------------------------------------- 假物件
function P.layout(seed, broken, kind, gongs)
    P.clear()
    P.kind = kind or "prop"
    P.list, P.seed = R.layout(seed, R.covers(P.kind)), seed
    if P.kind == "crowd" then C.start(seed, P.list, broken, gongs); broken = nil end      -- 这时碎的编号是路人的
    for i in ipairs(P.list) do if not (broken and broken[i]) then P.q[#P.q + 1] = i end end
    P.laidAt = now()
    for _, s in ipairs({ P.SAND, P.SAND_EYE, P.SND.sand[1] }) do G.propAsset(s, P.TAG) end      -- 先读好，砍中那一下不现读
    out("躲猫猫：开始摆物件，%d 件（种子 %d）", #P.q, seed)
end
function P.step()      -- 每拍摆几件；头一次读某个模型约 30 毫秒，那一拍只摆它
    if #P.q == 0 then if P.kind == "crowd" then C.step() end; return end
    local a = p1()
    if not a then return end
    for _ = 1, P.PER do
        local id = table.remove(P.q, 1)
        local o = id and P.list[id]
        if not o then break end
        local cold = not (P.warm and P.warm[o.kind])
        local m = P.mesh(o.kind)
        o.wx, o.wy = P.C.x + o.x, P.C.y + o.y
        o.z = (ground(a, o.wx, o.wy) or P.C.z) + P.FLOAT
        local act, why = G.propSpawn(m, { X = o.wx, Y = o.wy, Z = o.z }, o.yaw)
        if act then P.act[id] = act
        elseif not P.bad then P.bad = true; out("!! 躲猫猫：物件摆不出来（%s）：%s", R.KINDS[o.kind].mesh, tostring(why)) end
        P.warm = P.warm or {}
        P.warm[o.kind] = true
        if cold then break end
    end
    if #P.q == 0 then
        local n = 0
        for _ in pairs(P.act) do n = n + 1 end
        out("躲猫猫：物件摆完，%d 件，用了 %.1f 秒", n, now() - (P.laidAt or now()))
    end
end
function P.smash(id, quiet)
    if P.kind == "crowd" then C.smash(id, quiet); return end
    local o, a = P.list[id], P.act[id]
    P.act[id] = nil
    if a then G.propFree(a) end
    if o then o.gone = true end
    for i = #P.q, 1, -1 do if P.q[i] == id then table.remove(P.q, i) end end
    if o and o.z and not quiet then P.dust(o.wx, o.wy, o.z + 30.0, 1.0) end
end

-- ---------------------------------------------------------------- 隐身的人
-- 自己：就是本来的角色，不另画。别人：一个人形淡影，平时藏着，露馅时才显示
local function veilHider(pid, look, own)
    local a, h = p1(), P.hid[pid]
    if not a then return nil end
    if own then
        h = h or { own = true, bare = true, half = G.halfHeight(a) }
        h.kind = look
        P.hid[pid] = h
        return h
    end
    local b = C and C.body(look, P.C.x, P.C.y, P.C.z - 3000.0, 0)      -- 还没收到包的先放在地下
    if not b then return nil end
    local n, why
    for k = 0, #P.VEIL - 1 do
        local i = (P.veil + k - 1) % #P.VEIL + 1
        n, why = P.veilOn(b, i)
        if n then
            if P.veilI ~= i then P.veilI = i; out("躲猫猫：淡影用第 %d 种，换了 %d 块", i, n) end
            break
        end
    end
    if not n and not P.veilBad then P.veilBad = true; out("!! 躲猫猫：淡影材质换不上，露馅时会看到实体：%s", tostring(why)) end
    G.setHidden(b.a, true)
    C.show(b, "idle", 0)
    h = { half = G.halfHeight(a), a = b.a, kind = look, body = b, shown = false }
    P.hid[pid] = h
    return h
end
-- 走过摆设会碰得它晃：看不见人，看得见东西在晃
function P.bump(h, tn)
    for id, a in pairs(P.act) do
        local o = P.list[id]
        if o and o.z and math.abs(o.z - h.z) < 150.0 and (o.wx - h.x) ^ 2 + (o.wy - h.y) ^ 2 < (R.KINDS[o.kind].r + R.VEIL_BUMP) ^ 2 then
            P.sway[id] = P.sway[id] or { from = tn }
            P.sway[id].till = tn + R.VEIL_SWAY
        end
    end
end
function P.swayStep(tn)
    for id, s in pairs(P.sway) do
        local a, o = P.act[id], P.list[id]
        local left = s.till - tn
        if not a or not o then P.sway[id] = nil
        else
            G.propTurn(a, o.yaw, left > 0 and 6.0 * math.sin((tn - s.from) * 16) * math.min(1, left / R.VEIL_SWAY) or 0.0)
            if left <= 0 then P.sway[id] = nil end
        end
    end
end

-- ---------------------------------------------------------------- 变成物件的人
function P.hider(pid, kind, own)
    local h = P.hid[pid]
    if h and h.kind == kind and (h.bare or G.valid(h.a)) then return h end
    if P.kind == "veil" then if h then P.dropHider(pid) end; return veilHider(pid, kind, own) end
    local a = p1()
    if not a then return nil end
    if P.kind == "crowd" then      -- 扮成路人：换长相 = 换一个身子，位置接着用
        local l = own and locOf(a)
        local x, y, z = h and h.x or l and l.X or P.C.x, h and h.y or l and l.Y or P.C.y, h and h.z or l and l.Z - G.halfHeight(a) or P.C.z - 3000.0
        local yaw = h and h.yaw or own and G.yawOf(a) or 0
        local b = C.body(kind, x, y, z, yaw)
        if not b then return h end
        if h then G.propFree(h.a) end
        h = h or { own = own, half = G.halfHeight(a) }
        h.a, h.kind, h.body = b.a, kind, b
        if own then G.propAttach(b.a, a) end
        C.show(b, "idle", 0)
        P.hid[pid] = h
        return h
    end
    local m = P.mesh(kind)
    if h and G.valid(h.a) then
        G.propSetMesh(h.a, m)
        h.kind = kind
        return h
    end
    local l = own and locOf(a)
    local pos = l and { X = l.X, Y = l.Y, Z = l.Z - G.halfHeight(a) } or { X = P.C.x, Y = P.C.y, Z = P.C.z - 3000.0 }      -- 还没收到包的先放在地下
    local act, why = G.propSpawn(m, pos, 0.0)
    if not act then
        if not P.bad then P.bad = true; out("!! 躲猫猫：变不成物件：%s", tostring(why)) end
        return nil
    end
    h = { a = act, kind = kind, own = own, half = G.halfHeight(a) }
    if own then G.propAttach(act, a) end
    P.hid[pid] = h
    return h
end
function P.dropHider(pid)
    local h = P.hid[pid]
    P.hid[pid] = nil
    if h and h.a then G.propFree(h.a) end
end
-- 人变的那件放多高。以前按角色脚底算，踩在石板边上 / 变身时身体高度没量准就悬空十几厘米，一眼看出来（12-25 用户截图）。
-- 站在地上 = 和假物件一样按射线打到的地面摆；跳起来时按跳之前的差跟着角色走
local function settle(h, x, y, foot, air, tn)
    if not air then
        if not h.gx or (x - h.gx) ^ 2 + (y - h.gy) ^ 2 > 4.0 or tn - h.gAt > 0.5 then
            h.gx, h.gy, h.gAt, h.gz = x, y, tn, P.ground(x, y)
        end
        local d = h.gz and h.gz + P.FLOAT - foot
        if d and math.abs(d) < P.SNAP then
            h.off = d
            if math.abs(d) > 3.0 and not h.offSaid then h.offSaid = true; out("躲猫猫：人变的那件离地差 %.1f 厘米，按地面摆（%s）", -d, h.own and "自己" or "别人") end
        end
    end
    return foot + (h.off or 0.0)
end
-- 每帧：who(pid) → { lock = 锁定的朝向 } 或 nil；aim(pid) → 状态包里的 { X, Y, Z, vx, vy, at }, 朝向
function P.frame(tn, who, aim)
    local dt = math.min(0.25, math.max(0.001, tn - (P.frameAt or tn)))
    local raw = math.max(0.001, tn - (P.frameAt or tn))      -- 算速度用真实间隔，卡的时候才不会算大
    P.frameAt = tn
    P.fxStep(tn)
    local crowd, veil = P.kind == "crowd", P.kind == "veil"
    if veil then P.swayStep(tn) end
    if crowd and P.time then C.frame(P.time(), dt) end
    for pid, h in pairs(P.hid) do
        local w = who(pid)
        if w and (h.bare or G.valid(h.a)) then
            local v, yaw = 0, 0
            if h.own then
                local a = p1()
                local l = a and locOf(a)
                if l then
                    if h.x then v = math.sqrt((l.X - h.x) ^ 2 + (l.Y - h.y) ^ 2) / raw end
                    h.v = (h.v or 0) + (v - (h.v or 0)) * math.min(1, dt * 12)
                    v = h.v
                    local okF, air = pcall(function() return a.CharacterMovement:IsFalling() end)
                    h.x, h.y, h.z = l.X, l.Y, settle(h, l.X, l.Y, l.Z - h.half, okF and air == true, tn)
                    yaw = not crowd and w.lock or G.yawOf(a) or 0
                    local roll = v > R.SHAKE_V and 7 * math.sin(tn * 14) or 0
                    local lift = h.z - l.Z
                    if crowd then      -- 路人都是朝着走的方向，横着走 / 盯着人倒退一眼就露馅（12-25 用户截图）
                        h.ax, h.ay = h.ax or l.X, h.ay or l.Y
                        local dx, dy = l.X - h.ax, l.Y - h.ay
                        if dx * dx + dy * dy > 100.0 then h.dir, h.ax, h.ay = math.deg(math.atan(dy, dx)), l.X, l.Y end
                        h.dir = h.dir or yaw
                        yaw = d.W.turn(h.yaw or yaw, h.dir, dt)
                    end
                    if h.bare then      -- 隐身的自己：没有另外的模型要挪
                    elseif math.abs(lift - (h.liftA == h.a and h.lift or 1e9)) > 0.3 then      -- 挂在身上的那件只在高低变了时挪
                        G.propMove(h.a, l.X, l.Y, h.z, crowd and yaw - 90.0 or yaw, crowd and 0.0 or roll)
                        h.lift, h.liftA = lift, h.a
                    elseif crowd then
                        G.propTurn(h.a, yaw - 90.0, 0.0)
                    elseif roll ~= (h.roll or 0) or math.abs(((h.yaw or 1e9) - yaw + 180) % 360 - 180) > 0.2 or w.lock then G.propTurn(h.a, yaw, roll) end
                    h.roll, h.yaw = roll, yaw
                end
            else
                local a, ay = aim(pid)
                if a then
                    v = math.sqrt((a.vx or 0) ^ 2 + (a.vy or 0) ^ 2)
                    local age = math.min(math.max(tn - a.at, 0), 0.15)
                    local tx, ty, tz = a.X + (a.vx or 0) * age, a.Y + (a.vy or 0) * age, 0.0
                    tz = settle(h, tx, ty, a.Z - h.half, a.air, tn)
                    yaw = not crowd and w.lock or ay or 0
                    if crowd or veil then
                        h.dir = v > 35.0 and math.deg(math.atan(a.vy or 0, a.vx or 0)) or h.dir or yaw
                        yaw = d.W.turn(h.yaw or yaw, h.dir, dt)
                    end
                    local x, y, z = tx, ty, tz
                    if h.x then
                        local far = math.sqrt((tx - h.x) ^ 2 + (ty - h.y) ^ 2 + (tz - h.z) ^ 2)
                        if far < P.FAR and not (v < 20 and far < 1.5) then      -- 停下时最后一点直接对准，不留一点点在挪的样子
                            local k = 1 - math.exp(-dt * 14)
                            x, y, z = h.x + (tx - h.x) * k, h.y + (ty - h.y) * k, h.z + (tz - h.z) * k
                        end
                    end
                    local roll = not (crowd or veil) and v > R.SHAKE_V and 7 * math.sin(tn * 14 + pid) or 0
                    if x ~= h.x or y ~= h.y or z ~= h.z or roll ~= (h.roll or 0) or math.abs(((h.yaw or 1e9) - yaw + 180) % 360 - 180) > 0.5 then
                        G.propMove(h.a, x, y, z, (crowd or veil) and yaw - 90.0 or yaw, roll)
                        h.yaw = yaw
                    end
                    h.x, h.y, h.z, h.roll, h.v = x, y, z, roll, v
                end
            end
            if (crowd or veil) and h.body and h.x then P.act_(h, v, tn) end
            if veil and h.x then
                if v > R.VEIL_V then P.bump(h, tn) end
                local x = w.show and w.show(h, v, tn) or 0      -- 露多少由 pbz_hunt 说
                if h.a then P.fade(h, x * P.alpha, dt, tn) end
            end
            if not crowd and v > R.SHAKE_V and h.x and tn - (h.dustAt or -1e9) >= 0.7 then h.dustAt = tn; P.dust(h.x, h.y, h.z + 5.0, 0.4) end
        end
    end
end
-- 扮成路人的人在干什么：走 / 站 / 做小动作（一走就断）
function P.act_(h, v, tn)
    local walk = v > (h.walking and 20.0 or 35.0)
    -- 慢下来满 0.2 秒才算站住：卡的时候速度忽大忽小，走 / 站来回切，每次都从头过渡，看着就一直是没动作的站姿
    if walk then h.slowAt = nil
    elseif h.walking then h.slowAt = h.slowAt or tn; walk = tn - h.slowAt < 0.2 end
    h.walking = walk
    if walk then h.gest = nil end
    if walk and h.slowAt then v = R.CROWD_V end
    local near = math.abs(v - R.CROWD_V) < 25.0 and R.CROWD_V or v      -- 差不多就和路人同一个步子
    if h.gest and tn >= h.gestTill then h.gest = nil end
    C.show(h.body, walk and "walk" or h.gest and "g" or "idle", near, h.gest)
end
function P.gesture(pid, i)
    local h = P.hid[pid]
    if not (h and h.body and R.GESTURES[i]) or h.walking then return false end
    h.gest, h.gestTill = i, now() + R.GESTURES[i].sec
    h.body.st = nil      -- 连着做同一个也重新播
    return true
end
-- 给 R.strike 的名单（skip = 不算的人）
function P.targets(skip)
    local t = {}
    if P.kind == "crowd" then C.targets(t) end
    for id in pairs(P.act) do
        local o = P.list[id]
        if o and not o.cover then t[#t + 1] = { key = "d" .. id, x = o.wx, y = o.wy, z = o.z, r = R.KINDS[o.kind].r } end
    end
    for pid, h in pairs(P.hid) do
        if pid ~= skip and h.x then t[#t + 1] = { key = "p" .. pid, x = h.x, y = h.y, z = h.z, r = P.kind ~= "prop" and R.CROWD_R or R.KINDS[h.kind].r, hider = true } end
    end
    return t
end
function P.count() local n = 0; for _ in pairs(P.act) do n = n + 1 end; return n end

function P.clear()      -- 这一局 / 这一场完了：全部收走
    for _, a in pairs(P.act) do G.propFree(a) end
    for _, h in pairs(P.hid) do if h.a then G.propFree(h.a) end end
    if C then C.clear() end
    P.fxStep(0, true)
    P.forget()
end
function P.forget() if C then C.forget() end; P.list, P.act, P.q, P.hid, P.fx, P.sway, P.seed, P.frameAt, P.tint = {}, {}, {}, {}, {}, {}, nil, nil, nil end      -- 换了世界：东西跟着旧世界没了，只扔记录
function P.release() P.warm = nil; if G.releaseKept then pcall(G.releaseKept, P.TAG, "躲猫猫结束") end end
return P
end
