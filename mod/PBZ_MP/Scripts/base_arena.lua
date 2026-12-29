-- base_arena.lua —— 从 main.lua 原样搬出来的一段：§238 开战点 / 传送 / 界面三态（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local VERSION, ROOT, NET_DIR, ST, NET, MATCH, out, G = P__.VERSION, P__.ROOT, P__.NET_DIR, P__.ST, P__.NET, P__.MATCH, P__.out, P__.G
local full, valid, try, rawProp, getP1PC, getP1, puppet, now = P__.full, P__.valid, P__.try, P__.rawProp, P__.getP1PC, P__.getP1, P__.puppet, P__.now
local hpOf, setYaw, mapName, FN, fileWrite, fileReadKV, REL, PROBE = P__.hpOf, P__.setYaw, P__.mapName, P__.FN, P__.fileWrite, P__.fileReadKV, P__.REL, P__.PROBE
local SPAWN_D, LOST_SEC, ARENA_FILE, SAFE, safePlace, setArena, LANG, T = P__.SPAWN_D, P__.LOST_SEC, P__.ARENA_FILE, P__.SAFE, P__.safePlace, P__.setArena, P__.LANG, P__.T
local textActor, COL_LABEL, COL_WHITE, COL_GRAY, COL_GREEN, COL_RED, COL_ORANGE, HUD = P__.textActor, P__.COL_LABEL, P__.COL_WHITE, P__.COL_GRAY, P__.COL_GREEN, P__.COL_RED, P__.COL_ORANGE, P__.HUD
local HUD_ROWS, HUD_Y, umgColor, umgRoot, FRIEND, PP, QUIT_SEC, TOAST_SEC = P__.HUD_ROWS, P__.HUD_Y, P__.umgColor, P__.umgRoot, P__.FRIEND, P__.PP, P__.QUIT_SEC, P__.TOAST_SEC
local wireUpdate, enter, startMatchNow, SESSION_FILE, sessionRole = P__.wireUpdate, P__.enter, P__.startMatchNow, P__.SESSION_FILE, P__.sessionRole
-- ============================================================ §238 开战点（用户 11-11）
-- "选场地的时候同时选中两个点位作为双方的开战点，地图上用游戏里的特效标记，确定点位没卡墙里；倒计时开始时各自归位、不能操作，
--  正式开始时返还控制权"。
--   ① F2 存场地 / 主机开局时（没存过场地或者旧存档没点位）：沿场地朝向在中心两侧各找一个点（先 5 米，放不下缩到 4 米、3 米，两边同距），
--      每个点要：下面有地、和中心地面高低差 ≤ HDIFF、从中心到点（膝盖 / 胸口两条线）中间没有墙、点四周 胶囊半径 + 15 以内没有墙；
--      从高处往下打到的第一个面就是落脚面，所以头顶有遮挡也会被认成"高低差太大"。都过了才存，没过就不存、屏幕上写哪一边为什么不行。
--   ② 标记：主机点蓝色光柱、客机点橙色光柱（游戏场景特效 NS_Blue/OrangeLightBeam_301）。不在交手阶段、并且 连着对手 或者 刚按过 F2 时显示；
--      客机显示主机发来的点（状态包 asp=，主机和客机在同一张图时）。用户 11-11："尽量不要做定时检查，用事件通知"——
--      不轮询，只在这些事件里 ARN.refresh：F2 存场地、对局状态变化（enter）、对手替身生成 / 收起（= 连上 / 断开 / 换图后重新生成）、
--      主机发来的 asp= 变了。特效要是循环的（不循环放完就没了，不会自己补，实测时确认）。
--   ③ 倒计时：有点位时真人对战也归位（以前只对 AI，v0.26.0），走原来的 safePlace（引擎传送查卡墙 + 防掉虚空）；
--      倒计时里关输入（G.gameInputBlock，§228 硬直同一个调用，键盘 / 鼠标 / 手柄都不进游戏），开打 / 离开倒计时开回。
--   对方是旧版：它不发 asp=、不锁，只有自己这边归位 / 锁。
-- 全局表（主代码块的 local 已满）
ARN = { STEPS = { 500.0, 400.0, 300.0 }, HDIFF = 150.0, FX_SCALE = 1.0,
        FX = { host = "/Game/PBZContent/VFX/SceneFX/Common/NS_BlueLightBeam_301.NS_BlueLightBeam_301",
               cli = "/Game/PBZContent/VFX/SceneFX/Common/NS_OrangeLightBeam_301.NS_OrangeLightBeam_301" },
        fx = {}, fxKey = nil, fxN = 0, saved = nil, conn = false, mine = false, locked = false, failN = 0, unlockPending = false }

-- 点位 ↔ 字符串（状态包 asp= / arena.txt 的 sp=）：主机 x:y:z:地面z，客机 x:y:z:地面z，间距，朝向
function ARN.encode(sp)
    if not sp then return "" end
    local h, c = sp.host, sp.cli
    if not (h and c) then return "" end
    local function n(v) return tonumber(v) or 0.0 end      -- 11-17：缺字段不再整段报错（F2 存场地被拦）
    return string.format("%.1f:%.1f:%.1f:%.1f:%.1f:%.1f:%.1f:%.1f:%.0f:%.1f", n(h.X), n(h.Y), n(h.Z or h.fz), n(h.fz or h.Z),
        n(c.X), n(c.Y), n(c.Z or c.fz), n(c.fz or c.Z), n(sp.d), n(sp.yaw))
end
function ARN.decode(s)
    if type(s) ~= "string" or s == "" then return nil end
    local v = {}
    for x in s:gmatch("[^:]+") do v[#v + 1] = tonumber(x) end
    if #v ~= 10 then return nil end
    for i = 1, 10 do if not v[i] then return nil end end
    return { host = { X = v[1], Y = v[2], Z = v[3], fz = v[4] }, cli = { X = v[5], Y = v[6], Z = v[7], fz = v[8] }, d = v[9], yaw = v[10] }
end

-- 在中心 (cx, cy, cz)（cz = 角色胶囊中心高度）、朝向 yaw 两侧找开战点。返回 点位表 / nil, 原因（{zh, en}；射线用不了时 why.noTrace = true）
function ARN.check(p1, cx, cy, cz, yaw)
    if not valid(p1) then return nil, { "未找到玩家角色", "NO PLAYER" } end
    local half, rad = G.capsuleSize(p1)
    local ign = {}
    local pup = puppet()
    if valid(pup) then ign[1] = pup end
    local errSeen
    local function ray(a, b)
        local h, err = G.traceHit(p1, a, b, ign)
        if err and not errSeen then errSeen = err end
        if h then return h end
        if err and err:find("OutHit", 1, true) then return { X = b.X, Y = b.Y, Z = b.Z, noLoc = true } end
        return nil
    end
    local h0 = ray({ X = cx, Y = cy, Z = cz }, { X = cx, Y = cy, Z = cz - half - 300.0 })
    if not h0 then
        if errSeen then return nil, { noTrace = true, "射线用不了：" .. tostring(errSeen), "TRACE UNAVAILABLE" } end
        return nil, { "脚下没有地面", "NO GROUND UNDER YOU" }
    end
    local z0 = h0.noLoc and (cz - half) or h0.Z
    local r = math.rad(yaw)
    local fx, fy = math.cos(r), math.sin(r)
    local last
    for _, d in ipairs(ARN.STEPS) do
        local pts, bad = {}, nil
        for _, sd in ipairs({ { k = "host", s = -1, zh = "房主（蓝）", en = "HOST (BLUE)" }, { k = "cli", s = 1, zh = "挑战者（橙）", en = "GUEST (ORANGE)" } }) do
            local dx, dy = fx * sd.s, fy * sd.s
            local px, py = cx + dx * d, cy + dy * d
            local f = ray({ X = px, Y = py, Z = z0 + half * 2 + 100.0 }, { X = px, Y = py, Z = z0 - 300.0 })
            local why
            if not f then
                why = { "下方没有地面（悬崖 / 水面 / 虚空）", "NO GROUND" }
            else
                local fz = f.noLoc and z0 or f.Z
                if math.abs(fz - z0) > ARN.HDIFF then
                    why = { string.format("高低差 %.1f 米（台阶 / 坡太陡，或头顶有遮挡）", math.abs(fz - z0) / 100.0), "HEIGHT DIFFERENCE TOO BIG" }
                else
                    for _, up in ipairs({ 60.0, half * 1.5 }) do
                        if not why and ray({ X = cx, Y = cy, Z = z0 + up }, { X = px + dx * rad, Y = py + dy * rad, Z = fz + up }) then
                            why = { "与场地中心之间存在障碍", "BLOCKED FROM THE CENTER" }
                        end
                    end
                    if not why then
                        for _, a in ipairs({ 0, 90, 180, 270 }) do
                            local ra = math.rad(yaw + a)
                            local L = rad + 15.0
                            if not why and ray({ X = px, Y = py, Z = fz + half }, { X = px + math.cos(ra) * L, Y = py + math.sin(ra) * L, Z = fz + half }) then
                                why = { "距离墙体过近", "TOO CLOSE TO A WALL" }
                            end
                        end
                    end
                    pts[sd.k] = { X = px, Y = py, Z = fz + half + 5.0, fz = fz }
                end
            end
            if why then bad = { sd.zh .. "：" .. why[1], sd.en .. ": " .. why[2] }; break end
        end
        if not bad then return { host = pts.host, cli = pts.cli, d = d, yaw = yaw } end
        last = bad
    end
    return nil, last
end

-- 这张图存过的点位（arena.txt 的 sp=；读一次缓存，F2 存时刷新）
function ARN.fromSaved(p1)
    if ARN.saved == nil then ARN.saved = fileReadKV(ARENA_FILE) or false end
    local s = ARN.saved
    if not (s and s.sp and valid(p1) and s.map == mapName(p1)) then return nil end
    return ARN.decode(s.sp)
end

-- 现在要标记哪两点（nil = 不标）。conn = 对手替身在（ARN.onOpponent），mine = 刚按过 F2（到下一次对局状态变化）
function ARN.want(p1)
    if MATCH.state == "fight" then return nil end
    -- 11-17 排查补齐：新版对决叫号 / 倒计时标两位选手的开战点（BASEHOOK.mp.duelMarkers）；房间里别的时候照旧只有刚按 F2 时标存的点
    local sm = BASEHOOK.mp
    if sm and sm.inMp and sm.inMp() then
        local m = sm.duelMarkers and sm.duelMarkers(mapName(p1))
        if m then return m end
        if ARN.mine then return ARN.fromSaved(p1) end
        return nil
    end
    if MATCH.role then return MATCH.sp end
    if ARN.conn and sessionRole() == "client" and not ARN.mine then
        if NET.rasp and NET.rmap == mapName(p1) then return ARN.decode(NET.rasp) end
        return nil
    end
    if ARN.conn or ARN.mine then return ARN.fromSaved(p1) end
    return nil
end

function ARN.fxClear()
    for _, e in pairs(ARN.fx) do if e and valid(e.c) then G.destroyComps({ e.c }) end end
    ARN.fx = {}
end

-- 事件里调（不轮询）：按现在的状态放 / 收标记；对局外主机顺带把存的点位放进状态包
function ARN.refresh(p1, why)
    p1 = p1 or getP1()
    if not valid(p1) then return end
    if ARN.unlockPending then ARN.unlockPending = false; ARN.unlock("换世界后") end
    if (sessionRole() ~= "client" or NET.actHost()) and not MATCH.role then MATCH.wire.asp = ARN.encode(ARN.fromSaved(p1)) end     -- 对局外主机也发，客机好标出来（§276 代主机也发）
    local sp = ARN.want(p1)
    local key = sp and ARN.encode(sp) or nil
    local intact = true
    for _, k in ipairs({ "host", "cli" }) do if not (ARN.fx[k] and valid(ARN.fx[k].c)) then intact = false end end
    if key == ARN.fxKey and (key == nil or intact) then return end
    local had = ARN.fxKey ~= nil
    ARN.fxClear()
    ARN.fxKey = key
    if not sp then
        if had then out("开战点标记收起（%s）", why) end
        return
    end
    local res = {}
    for _, k in ipairs({ "host", "cli" }) do
        local p = sp[k]
        local c, err = G.spawnFxAt(p1, ARN.FX[k], { X = p.X, Y = p.Y, Z = p.fz }, ARN.FX_SCALE)
        ARN.fx[k] = { c = c }
        res[#res + 1] = string.format("%s (%.0f, %.0f, %.0f) %s", k == "host" and "主机蓝" or "客机橙", p.X, p.Y, p.fz, c and "已放" or ("!! " .. tostring(err)))
    end
    ARN.fxN = ARN.fxN + 1
    if ARN.fxN <= 20 or ARN.fxN % 50 == 0 then out("开战点标记（%s）：%s（第 %d 次）", why, table.concat(res, "；"), ARN.fxN) end
end

-- 对手替身生成 / 收起（MATCH.autoCreate / autoRemove 包一层调这里）
function ARN.onOpponent(on, why)
    ARN.conn = on and true or false
    ARN.refresh(nil, why or (on and "对手来了" or "对手走了"))
end

-- 倒计时关输入 / 开回（§228 同一套：面板 / 输入框开着时本来就不进游戏，不另外关）
function ARN.lock()
    if ARN.locked then return end
    if STG.uiBusy and STG.uiBusy() then out("倒计时锁操作：面板 / 输入框开着，输入本来就不进游戏，不另外关"); return end
    local ok, err = G.gameInputBlock(true)
    ARN.locked = ok and true or false
    out("倒计时锁操作：%s", ok and ("已关输入（开打时开回）；" .. tostring(G.inputFlushMsg and G.inputFlushMsg() or "-")) or ("!! 关输入失败：" .. tostring(err)))     -- §276 关的时候也清按着的键
end
function ARN.unlock(why)
    if not ARN.locked then return end
    local ok, err
    if STG.restoreInput then ok, err = pcall(STG.restoreInput) else ok, err = G.gameInputBlock(false) end
    if not ok then
        ARN.failN = ARN.failN + 1
        if ARN.failN <= 3 then out("!! 倒计时锁操作开回失败（%s）：%s，下一帧再试", why, tostring(err)) end
        return
    end
    ARN.locked, ARN.failN = false, 0
    out("倒计时锁操作结束（%s）：输入已开回；%s", why, tostring(G.inputFlushMsg and G.inputFlushMsg() or "-"))     -- §276 清按着的键
end
-- 换世界（M4.forgetWorld，不碰游戏对象）：特效跟着旧世界没了，丢引用；锁着的输入记下，下一个事件（替身重新生成 / 状态变化）开回
function ARN.forget()
    ARN.fx, ARN.fxKey = {}, nil
    if ARN.locked then ARN.unlockPending = true end
end

-- v0.24.1 客机去主机所在的地图（HANDOVER §69）。只有客机切图，主机不动。
-- 切图走游戏敲钟传送（G.travelTo：先自动存档再加载），所以要玩家确认：对局外 F1 连按两次，或联机面板里的"前往主机所在地图"。
-- 主机地图不在游戏地图表里（测试图）→ 不传、提示手动去。加载期间玩家 / 替身 / 替身控制器都会失效：
-- onTick 已有"玩家不可用 → 暂停""替身控制器失效 → 清掉"，到了以后 lobbyStep 照常自动生成对手、再把客机放到主机身边。
-- 到达后 MAPGO_GUARD 秒内比主机低 MAPGO_FALL 以上（落点地面还没加载出来、掉出地图）→ 拉回主机身边
local MAPGO = { pending = nil, armAt = nil, guardTill = nil, warned = nil }
local MAPGO_ARM_SEC = 5        -- 第一次按 F1 后多少秒内再按算确认
local MAPGO_TIMEOUT = 120      -- 发起后这么久（os.time 秒）还没到目标地图 = 失败
local MAPGO_GUARD = 20         -- 到达后防掉落检查的秒数
local MAPGO_NEAR = 5000        -- §156 同一张地图、离主机这么近（50 米）就不传送；远了先提示，F1 连按两次确认再传
local MAPGO_FALL = 1500.0      -- 比主机低这么多算掉出地图
local MAPGO_LIFT = 150.0       -- 落点抬高，别卡进地面
local MAPGO_LIFT_HOST = 30.0   -- 落点就是一个角色站着的位置（房主 / 自己来之前）时只抬一点：抬 1.5 米在矮屋里会顶到头
MAPGO.TIMEOUT = MAPGO_TIMEOUT  -- 切图冻结（驱动段，M4 外面）用
-- 屏幕上用游戏里的地名（用户 2026-11-05："地图名可以使用游戏里的名字而不是开发文件名么"，"大区域 - 具体区块"两层都要）：
-- "大区域 · 离主机最近的钟（传送点）"，例如"枷笼山 · 圣母娘娘宗祠"。数据在同目录的 pbz_places.lua（tools/gen_places.py 从游戏文件生成）。
-- 所有关卡共用一套世界坐标，按主机位置找最近的钟；超过 MAPGO.BELL_MAX（300 米）就只显示大区域；不在表里的关卡照旧显示关卡名
do
    local okP, P = pcall(require, "pbz_places")
    if not okP then okP, P = pcall(function() return dofile((((FORNET or {}).GAME_DIR or (ROOT .. "/Scripts")) .. "/pbz_places.lua")) end) end
    if not (okP and type(P) == "table") then
        out("!! 地名表 pbz_places.lua 加载失败（%s），只显示关卡名", tostring(P))
        P = {}
    end
    MAPGO.PLACES = { regions = P.regions or {}, bells = P.bells or {} }
end
MAPGO.BELL_MAX = 30000.0
-- 离 pos 最近的钟 { x, y, z, 中文, 英文 }；没有 / 太远 = nil
function MAPGO.bellNear(pos)
    if not (pos and pos.X and pos.Y) then return nil end
    local best, bd = nil, MAPGO.BELL_MAX * MAPGO.BELL_MAX
    for _, b in ipairs(MAPGO.PLACES.bells) do
        local dx, dy, dz = b[1] - pos.X, b[2] - pos.Y, b[3] - (pos.Z or b[3])
        local d = dx * dx + dy * dy + dz * dz
        if d < bd then best, bd = b, d end
    end
    return best
end
function MAPGO.label(level, pos)
    local r = MAPGO.PLACES.regions[string.lower(tostring(level))]
    local s = r and T(r[1], r[2]) or string.upper(tostring(level))
    local b = MAPGO.bellNear(pos)
    return b and (s .. " · " .. T(b[4], b[5])) or s
end
-- 日志用："枷笼山 · 圣母娘娘宗祠（PBZ_DengDingShanDao_WP）"
function MAPGO.logName(level, pos)
    local r = MAPGO.PLACES.regions[string.lower(tostring(level))]
    local b = MAPGO.bellNear(pos)
    if not (r or b) then return tostring(level) end
    return (r and r[1] or tostring(level)) .. (b and (" · " .. b[4]) or "") .. "（" .. tostring(level) .. "）"
end

-- 现在能不能去主机的地图："ok" 或原因（same / host / match / pp / lost / pending / nomap / notstory）。p1 不给 = 玩家1
-- §141 观战者也能"前往主机所在地图"：观战收到的主机包（src=h）不进 NET.recvOne，SP.feed 只填 NET.rmap / pos / yaw 和 NET.specAt
function NET.since()
    return now() - ((sessionRole() == "spec") and (NET.specAt or -100) or NET.lastRecvAt)
end

function MAPGO.check(p1)
    local target = NET.rmap
    if not target or target == "" or target == mapName(p1 or getP1()) then return "same" end
    local role = sessionRole()
    if role ~= "client" and role ~= "spec" then return "host" end
    if MATCH.role then return "match" end
    if PP.on then return "pp" end
    if NET.since() >= 1.0 then return "lost" end
    if MAPGO.pending then return "pending" end
    if not NET.pos then return "nomap" end
    if not G.isStoryMap(target) then return "notstory" end
    return "ok"
end

local MAPGO_WHY = { host = "你是房主，请等待对手抵达", match = "对局中无法切换地图", pp = "Phantom Pact 合作联机中",
                    lost = "已与房主断开连接", pending = "正在前往", nomap = "尚未收到房主位置",
                    notstory = "房主所在地图无法传送，请自行前往", same = "已处于同一地图" }

-- 把客机放到主机右侧 300、面向主机（连上时一次；到达新地图后、掉出地图时再来）。
-- v0.26.2 走 safePlace（§79）：起点 = 主机身上；放不下返回 nil、留在原地
function MAPGO.besideHost(p1)
    local r = math.rad(NET.yaw or 0)
    local want = { X = NET.pos.X + math.cos(r + math.pi / 2) * 300.0, Y = NET.pos.Y + math.sin(r + math.pi / 2) * 300.0,
                   Z = NET.pos.Z + 30.0 }
    local face0 = math.deg(math.atan(NET.pos.Y - want.Y, NET.pos.X - want.X))
    -- §168 右边 3 米下面没地（悬崖边 / 虚空）就试左、后、前、近一点的两侧；safePlace 挑下面有地的
    local alts = {}
    for _, o in ipairs({ { -math.pi / 2, 300.0 }, { math.pi, 300.0 }, { 0.0, 300.0 }, { math.pi / 2, 150.0 }, { -math.pi / 2, 150.0 } }) do
        alts[#alts + 1] = { X = NET.pos.X + math.cos(r + o[1]) * o[2], Y = NET.pos.Y + math.sin(r + o[1]) * o[2], Z = NET.pos.Z + 30.0 }
    end
    -- §99 同一张大地图里跳得远：落点的地形可能还没加载（20:33 内测"往下掉了 1537"）→ safePlace 里悬空等它（§168 挪进 safePlace）
    local pos = safePlace(p1, want, { X = NET.pos.X, Y = NET.pos.Y, Z = NET.pos.Z + 30.0 }, face0, "放到主机身边", alts)
    if not pos then return nil end
    local face = math.deg(math.atan(NET.pos.Y - pos.Y, NET.pos.X - pos.X))
    setYaw(p1, face)
    pcall(function() getP1PC():SetControlRotation({ Pitch = -10.0, Yaw = face, Roll = 0.0 }) end)
    return pos
end

-- 12-08 §522 3f 连按两次（基础包 PRESS2.field：t[key] 记时刻，sec 秒内第二次 = true 并清掉；没有 PRESS2（只载这一段的测试）= 同样写在这里）
function MAPGO.press2(t, key, tn, sec)
    if PRESS2 and PRESS2.field then return PRESS2.field(t, key, tn, sec) end
    if t[key] and tn - t[key] <= sec then t[key] = nil; return true end
    t[key] = tn
    return false
end

-- 发起切图。confirmed = 面板按钮（已确认）；F1 要连按两次
function MAPGO.go(p1, confirmed)
    local why = MAPGO.check(p1)
    if why ~= "ok" then
        out("!! 不能前往主机所在地图 %s：%s", MAPGO.logName(NET.rmap, NET.pos), MAPGO_WHY[why] or why)
        return false
    end
    local tc = os.time()
    -- 12-08 §522 3f 连按两次走基础包 PRESS2（同原来：MAPGO.armAt 记时刻，5 秒内第二次算）
    if not confirmed and not MAPGO.press2(MAPGO, "armAt", tc, MAPGO_ARM_SEC) then
        out("== 前往主机所在地图 %s 会自动存档：%d 秒内再按一次 F1 确认 ==", MAPGO.logName(NET.rmap, NET.pos), MAPGO_ARM_SEC)
        return false
    end
    MAPGO.armAt = nil
    local dirty = MAPGO.dirty()       -- §168.1 切图也会自动存档
    if dirty then
        out("!! 不能前往主机所在地图：游戏会自动存档，%s（会被写进存档）", dirty)
        return false
    end
    local target, pos, noLand = NET.rmap, MAPGO.landPos()
    if not pos then
        out("!! 不能前往主机所在地图：房主在空中，还没有站稳过的位置")
        MATCH.toast = { rows = { { c = T("无法传送", "CAN'T TELEPORT"), col = COL_ORANGE }, { c = noLand, col = COL_LABEL } }, till = now() + 3.0 }
        return false
    end
    -- 2026-11-05 09:07 实测崩溃：传送后加载中（09:07:34）模组还在动旧世界的对象。先藏替身、丢掉旧引用、冻结所有循环（MAPGO.freeze，驱动段）再传
    MAPGO.freeze(target, mapName(p1))
    local ok, err = G.travelTo(target, pos, NET.yaw, MAPGO_LIFT_HOST)
    if not ok then
        ST.travel = nil
        out("!! 前往 %s 失败：%s（解除冻结）", target, tostring(err))
        return false
    end
    MAPGO.pending = { map = target, from = mapName(p1), at = tc }
    MATCH.ready, MATCH.joined = false, nil        -- 到了以后重新放到主机身边、重新准备
    MATCH.uiSync("去主机地图")                     -- §260
    out("== 前往主机所在地图 %s（%.0f, %.0f, %.0f）：游戏会先自动存档再加载 ==", target, pos.X, pos.Y, pos.Z)
    wireUpdate()
    return true
end

-- 11-17 用户"进入房间后的跨地图传送还在么"→"都接上"：新版房间（多人 / 对决）的包不走 NET.recvOne，NET.rmap 是空的，
-- 上面的 MAPGO.go 用不了。这里按房主包里的地图 / 位置 / 朝向直接走游戏传送（同一套冻结、会自动存档；落点房主右侧 1.5 米）。
-- 面板按钮点一下 = 已确认。返回 true / false, 原因
-- 正在传送只看 ST.travel（到了 / 超时由冻结那边清）。12-22 以前另外按"同一张图 120 秒内"挡：同图来回（联机大厅 ↔ 悲泣溪谷、
-- 房间里同图追房主）到了以后 2 分钟里再点都是"已经在前往了"（用户截图）
MAPGO.DIRTY_EN = {      -- MAPGO.dirty 的原因给玩家看的英文
    ["对局中"] = "YOU ARE IN A MATCH", ["正在切回原存档"] = "YOUR SAVE IS STILL BEING RESTORED", ["标准数值的临时配装与属性尚未还原"] = "TEMPORARY STATS ARE NOT RESTORED YET",
    ["对局难度尚未还原"] = "MATCH DIFFICULTY IS NOT RESTORED YET", ["饰品的临时改动尚未还原"] = "TEMPORARY ACCESSORY CHANGES ARE NOT RESTORED YET",
    ["开局精纯杀气与暗源尚未还原"] = "MATCH RESOURCES ARE NOT RESTORED YET", ["锁血状态尚未解除"] = "HEALTH IS STILL LOCKED",
    ["游戏正在强制配装"] = "THE GAME IS FORCING A LOADOUT",
}
function MAPGO.goToPeer(target, hostPos, hostYaw, same)
    local p1 = getP1()
    if not (valid(p1) and target and target ~= "" and hostPos) then return false, T("尚未收到房主位置", "HOST POSITION NOT RECEIVED YET") end
    if target == mapName(p1) and not same then return false, T("已处于同一地图", "ALREADY ON THE SAME MAP") end      -- same = 11-17 房间同图离得远也走游戏传送
    if ST.travel then return false, T("正在前往", "ALREADY ON THE WAY") end
    if MATCH.role then return false, T("对局中无法切换地图", "NOT DURING A MATCH") end
    if not G.isStoryMap(target) then return false, T("房主所在地图无法传送，请自行前往", "THAT MAP CANNOT BE TRAVELLED TO, GO THERE YOURSELF") end
    local dirty = MAPGO.dirty()
    if dirty then return false, T("传送将自动存档，但" .. dirty, "THE GAME WOULD SAVE FIRST, BUT " .. (MAPGO.DIRTY_EN[dirty] or "SOMETHING TEMPORARY IS NOT RESTORED YET")) end
    local r = math.rad((hostYaw or 0) + 90.0)
    local pos = { X = hostPos.X + math.cos(r) * MAPGO.LAND_SIDE, Y = hostPos.Y + math.sin(r) * MAPGO.LAND_SIDE, Z = hostPos.Z }
    if same then MAPGO.freeze(target, target, pos) else MAPGO.freeze(target, mapName(p1)) end
    local ok, err = G.travelTo(target, pos, hostYaw or 0, MAPGO_LIFT_HOST)
    if not ok then
        ST.travel = nil
        out("!! 前往房主所在地图 %s 失败：%s（解除冻结）", target, tostring(err))
        return false, tostring(err)
    end
    out("== 前往房主所在地图 %s（%.0f, %.0f, %.0f）：游戏会先自动存档再加载 ==", MAPGO.logName(target, hostPos), pos.X, pos.Y, pos.Z)
    return true
end

-- 游戏传送的落点 = 房主站的位置。以前是他右边 1.5 米（§168.5，免得叠在一起），可那里有没有墙没人知道：
-- 12-24 实测落点贴着栏杆时游戏生不出角色，画面一片白，坐标还写进了自动存档，之后每次"继续游戏"都进虚空。
-- 房主站得下就一定站得下，叠在一起走开就行。要改回偏移先想好怎么保证那里站得下。
-- 只认他站稳过的位置（NET.pos.st，FOLLOWHOST.stand）；还没站稳过返回 nil = 先别传
MAPGO.LAND_SIDE = 0.0
function MAPGO.landPos()
    local r = math.rad((NET.yaw or 0) + 90.0)
    local p = NET.pos
    if p.st then p = p.st.pos end
    if not p then return nil, T("房主尚未站稳，请稍后再试", "THE HOST IS IN THE AIR, TRY AGAIN IN A MOMENT") end
    return { X = p.X + math.cos(r) * MAPGO.LAND_SIDE, Y = p.Y + math.sin(r) * MAPGO.LAND_SIDE, Z = p.Z }
end

-- lobbyStep 每次（已连上）调：等待到达 / 超时；到达后的防掉落。返回 true = 刚到达
function MAPGO.step(p1, myMap)
    local tc, arrived = os.time(), false
    local pd = MAPGO.pending
    -- §168.2 同地图走游戏传送：地图名一直相同，不能按地图名算到达（11-09 实测：调完游戏传送同一帧就"到了"，
    -- 模组自己先把人挪到主机身边，游戏随后才出加载画面、重建世界）。等解冻（frozenSame 置 done）才算到；
    -- 到了也不再自己改坐标（用户 11-09："只用游戏的传送功能，不要自己改坐标"）：不放到主机身边、不开防掉落拉回
    if pd and pd.same and not pd.done then pd = nil end
    -- §168.5 跨地图也统一：到了不挪、不开防掉落拉回（落点已经在调游戏传送时定在主机侧面，MAPGO.landPos）
    if pd and (pd.same or myMap == pd.map) then
        MAPGO.pending, arrived = nil, true
        MAPGO.gameTp = sessionRole() == "client" or nil      -- 观战者不走"已加入主机"那段
        out(pd.same and "== 同地图传送到了 %s（用时 %d 秒，位置由游戏定，模组不挪）==" or "== 已到达主机所在地图 %s（用时 %d 秒，位置由游戏定，模组不挪）==",
            myMap, tc - pd.at)
    elseif MAPGO.pending and tc - MAPGO.pending.at > MAPGO_TIMEOUT then
        pd = MAPGO.pending
        MAPGO.pending = nil
        out("!! 前往 %s 超过 %d 秒还没到（现在在 %s），放弃；可以再试一次", pd.map, MAPGO_TIMEOUT, myMap)
    end
    if MAPGO.guardTill and tc > MAPGO.guardTill then MAPGO.guardTill = nil end
    if MAPGO.guardTill and MATCH.joined and NET.pos and myMap == NET.rmap and not HOV.has(p1) then
        local loc = try("mapgo loc", function() return p1:K2_GetActorLocation() end)
        if loc and loc.Z < NET.pos.Z - MAPGO_FALL then
            local pos = MAPGO.besideHost(p1)
            if not pos then     -- v0.26.2：身边放不下也不能让人一直掉
                -- §168 主机身边都没地（主机脚下在你这边是空的）：放回自己最近站稳的地方，没有才放到主机站的地方；悬空等地
                local back = GROUND.get(myMap)
                pos = back or { X = NET.pos.X, Y = NET.pos.Y, Z = NET.pos.Z + 30.0 }
                pcall(function() p1:K2_SetActorLocation(pos, false, {}, true) end)
                HOV.hold(p1, pos, "掉出地图拉回", now())
                if back then MAPGO.guardTill = nil end      -- 回到自己的地面了，不再按主机高度拉
            end
            local cm = rawProp(p1, "CharacterMovement")
            if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
            out("!! 掉出地图（Z %.0f，主机 %.0f）：拉回主机身边 (%.0f, %.0f, %.0f)", loc.Z, NET.pos.Z, pos.X, pos.Y, pos.Z)
        end
    end
    return arrived
end

-- §156 同一张地图离主机多远（米）；读不到 = nil
function MAPGO.dist(p1)
    local loc = NET.pos and try("mapgo dist", function() return p1:K2_GetActorLocation() end)
    if not loc then return nil end
    local dx, dy = loc.X - NET.pos.X, loc.Y - NET.pos.Y
    return math.sqrt(dx * dx + dy * dy) / 100.0
end

-- §156 同地图但离得远：传送到主机身边要确认（11-08 双开：两边存档进度不同，主机脚下那块地在客机的世界里是虚空，自动传送直接摔死）。
-- confirmed = 面板按钮；F1 要连按两次。传过去后照样有 MAPGO_GUARD 秒防掉落
function MAPGO.toHost(p1, confirmed)
    if MATCH.role then out("!! 对局中不能传送"); return false end
    local tc = os.time()
    if not confirmed and not MAPGO.press2(MAPGO, "farArmAt", tc, MAPGO_ARM_SEC) then     -- 12-08 §522 3f（同上）
        out("== 传送到主机身边（离主机 %.0f 米%s）：%d 秒内再按一次 F1 确认 ==", MAPGO.dist(p1) or -1,
            MAPGO.loadOff() and "" or "，走游戏的传送：会自动存档、出加载画面", MAPGO_ARM_SEC)
        return false
    end
    MAPGO.farArmAt = nil
    local went, why = MAPGO.viaLoad(p1, tc)
    if went then return true end
    -- §168.4 用户 11-09："不确定那传送就都走游戏传送"：游戏传送用不了就不传（不再退回模组自己挪），只有 net/tp_load_off.txt 开着才照以前直接挪
    if why ~= "off" then
        out("!! 不能传送到主机身边：%s。自己走过去，或者处理好再按", why or "?")
        MATCH.toast = { rows = { { c = T("无法传送", "CAN'T TELEPORT"), col = COL_ORANGE }, { c = why or "?", col = COL_LABEL } }, till = now() + TOAST_SEC }
        return false
    end
    local pos = MAPGO.besideHost(p1)
    MAPGO.far, MAPGO.guardTill = nil, tc + MAPGO_GUARD
    if pos then out("== 传送到主机身边 (%.0f, %.0f) ==", pos.X, pos.Y)
    else out("== 主机身边放不下，留在原地（自己走过去）==") end
    return true
end

-- §168.1 同一张地图离得很远（> LOAD_DIST）：也走游戏敲钟传送（G.travelTo 同一个关卡），让游戏出加载画面、等落点的地形加载完再放人。
-- 用户 11-08："基本都是同地图传送容易这样吧，跨地图会走游戏的 loading"。以前同地图只改坐标，落点那片还没加载就往下掉。
-- 冻结 / 解冻和切图一样（MAPGO.freeze），解冻条件按同地图改（M4.mapgo.frozen）；到了以后照切图那样放到主机身边 + 防掉落。
-- 游戏会先自动存档（确认提示里说了）。net/tp_load_off.txt 存在 = 不用这条，照以前直接挪（出问题时不用重新部署）
MAPGO.LOAD_DIST = MAPGO_NEAR     -- §168.4 以前 200 米（估的、没实测）；现在要传就走游戏传送
MAPGO.LOAD_OFF = NET_DIR .. "/tp_load_off.txt"
function MAPGO.loadOff()
    local f = io.open(MAPGO.LOAD_OFF, "r")
    if f then f:close(); return true end
    return false
end
-- 返回 nil = 能走游戏传送；否则原因（"off" = 开关关了，照以前直接挪）
function MAPGO.loadable(p1)
    if MAPGO.loadOff() then return "off" end
    local d = MAPGO.dist(p1)
    if not (d and d * 100.0 > MAPGO.LOAD_DIST) then return "距房主不足 50 米" end
    if not G.isStoryMap(mapName(p1)) then return "当前地图无法使用传送" end
    return nil
end
-- §168.1 游戏传送会先自动存档：模组的临时改动还挂着时不能触发（会被永久写进档）。
-- 用户 11-08："只要没更改存档里有关养成的数据就行"。挂着 = 标准数值的强制配装 / 属性 / 否决存档、开局精纯杀气 / 暗源（还没还原）、
-- 锁血、观战中、游戏自己在强制配装中。返回原因；nil = 干净
function MAPGO.dirty()
    if MATCH.role then return "对局中" end
    if BASEHOOK.mp and BASEHOOK.mp.busy and BASEHOOK.mp.busy() then return "正在切回原存档" end      -- 12-24 扩展玩法收尾时还在写存档
    if STD.saved or STD.veto then return "标准数值的临时配装与属性尚未还原" end
    -- §266 原来只要进了整场否决存档（DIF.veto）或记过难度（DIF.saved，哪怕一项没改）就算没还原。12-02 用户截图：里武林
    -- 庞镇存档被拒 → 这局观战的人留在真实存档里，否决存档整场挂着，"前往房主所在地图" / F1 两次全被拦（日志一直
    -- "游戏会自动存档，对局难度 / 否决存档还没还原"）。否决存档本身不是改动（11-29 实测它也拦不住游戏传送的存档），
    -- 真正会被写进档的临时改动各自查：难度配置真改了几项才算；饰品真摘过 / 挂过才算（以前靠否决存档顺带拦着）——
    -- ACC.mine 只要饰品规则不是"原样"就会建（"身上没有要换的"也建，用来盯换装），不能只看它在不在
    if DIF and DIF.saved and DIF.saved.list and #DIF.saved.list > 0 then return "对局难度尚未还原" end
    local am = ACC and ACC.mine
    if am and (next(am.gaGiven or {}) or next(am.geAdded or {}) or #(am.ga or {}) > 0 or #(am.ge or {}) > 0
               or #(am.hcList or {}) > 0 or am.changed) then
        return "饰品的临时改动尚未还原"
    end
    if MATCH.resSaved then return "开局精纯杀气与暗源尚未还原" end
    if MATCH.lock then return "锁血状态尚未解除" end
    local sc = BASEHOOK.otherScene()
    if sc then return BASEHOOK.title(sc) .. "中" end
    if G.forcedActive() == true then return "游戏正在强制配装" end
    return nil
end
function MAPGO.viaLoad(p1, tc)
    local no = MAPGO.loadable(p1)
    if no then return false, no end
    local dirty = MAPGO.dirty()
    if dirty then return false, "传送将自动存档，但" .. dirty end
    local map, pos, noLand = mapName(p1), MAPGO.landPos()
    if not pos then return false, noLand end
    MAPGO.freeze(map, map, pos)
    local ok, err = G.travelTo(map, pos, NET.yaw, MAPGO_LIFT_HOST)
    if not ok then
        ST.travel = nil
        return false, "传送失败：" .. tostring(err) .. "（已解除冻结）"
    end
    MAPGO.pending = { map = map, from = map, at = tc, same = true }
    MAPGO.far = nil
    MATCH.ready, MATCH.joined = false, nil        -- 到了以后放到主机身边（MAPGO.guardTill）、重新准备
    MATCH.uiSync("传送到主机身边")                     -- §260
    out("== 传送到主机身边：同地图离得远，走游戏的传送 (%.0f, %.0f, %.0f)，会自动存档、等地形加载 ==", pos.X, pos.Y, pos.Z)
    wireUpdate()
    return true
end

-- §233 开局先走游戏传送（用户 11-11："查一下刚刚开战的传送，好像没走游戏系统传送"→"改，先传送再开局"）。
-- 02:38 本地 AI 对局：按 F1 时离 F2 存的场地 50 米以外，回合归位走 safePlace（G.teleportTo，引擎直接挪坐标）+ HOV 悬空等地，
-- 那片地形没加载，悬空放回 6 次、12 秒才站住，开打后还悬了 9 秒。归位在倒计时里做，这时对局已经开始（MATCH.role 有了、
-- 马上挂锁血 / 标准数值），游戏传送会自动存档，不能在那里调。所以挪到开局之前：双方都准备好、还没开局、模组没有临时改动时，
-- 出生点离得远（> HOV.FAR）就先调游戏传送（G.travelTo，同 MAPGO.viaLoad 的冻结 / 解冻），到了再照常开局。
-- 只管本地 AI（只有 AI 对局才强制归位）；游戏传送用不了（tp_load_off.txt / 不是剧情图 / 有临时改动 / 调用失败）就照以前开局。
-- 同一次准备只传一次：传完还是远（游戏把人放到别处）也照以前开局，不来回传。全局（主代码块的 local 已满）
RTP = { WAIT = 90, STALE = 300 }
-- 主机出生点（和 startMatchNow / setArena / spawnPoint 同一套算法）；没在这张图存过场地 = nil（场地就是你脚下，不用传）
function RTP.target(p1)
    local saved, myMap = fileReadKV(ARENA_FILE), mapName(p1)
    local cx, cy, cz, cyaw = saved and tonumber(saved.x), saved and tonumber(saved.y), saved and tonumber(saved.z),
        saved and tonumber(saved.yaw)
    if not (cx and cy and cz and cyaw and saved.map == myMap) then return nil end
    local sp = ARN.decode(saved.sp)      -- §238 检查过的主机开战点
    if sp then return { X = sp.host.X, Y = sp.host.Y, Z = sp.host.Z }, cyaw end
    local r = math.rad(cyaw)
    return { X = cx - math.cos(r) * SPAWN_D, Y = cy - math.sin(r) * SPAWN_D, Z = cz + 20.0 }, cyaw
end
-- 主机双方都准备好时每次调。"go" = 现在开局；"wait" = 传送中 / 刚到、替身还没回来，先别开局
function RTP.gate(p1)
    local st = RTP.st
    if st and os.time() - st.at > RTP.STALE then st, RTP.st = nil, nil end       -- 传送后取消过准备，很久以后才又准备
    if st then
        if ST.travel then return "wait" end
        if not valid(puppet()) and os.time() - st.at < RTP.WAIT then return "wait" end      -- 冻结时藏了替身，等自动生成
        RTP.st = nil
        local loc = try("rtp dist", function() return p1:K2_GetActorLocation() end)
        local d = loc and math.sqrt((loc.X - st.pos.X) ^ 2 + (loc.Y - st.pos.Y) ^ 2) or nil
        out("== 开局前游戏传送到了（用时 %d 秒，离出生点 %s 米）%s ==", os.time() - st.at, d and string.format("%.0f", d / 100.0) or "?",
            (d and d <= HOV.FAR) and "，开局" or "，还是远，照以前归位开局（不再传）")
        return "go"
    end
    if not NET.rai then return "go" end
    local pos, yaw = RTP.target(p1)
    local loc = pos and try("rtp loc", function() return p1:K2_GetActorLocation() end)
    if not loc then return "go" end
    local d = math.sqrt((loc.X - pos.X) ^ 2 + (loc.Y - pos.Y) ^ 2)
    if d <= HOV.FAR then return "go" end
    local map = mapName(p1)
    local no = (MAPGO.loadOff() and "有 net/tp_load_off.txt") or (not G.isStoryMap(map) and "这张图不能用游戏的传送") or nil
    local dirty = not no and MAPGO.dirty() or nil
    if no or dirty then
        out("开局前离出生点 %.0f 米，但不走游戏传送（%s），照以前归位", d / 100.0, no or ("会自动存档，" .. dirty))
        return "go"
    end
    MAPGO.freeze(map, map, pos)
    local ok, err = G.travelTo(map, pos, yaw, MAPGO_LIFT)
    if not ok then
        ST.travel = nil
        out("!! 开局前游戏传送失败：%s（已解除冻结），照以前归位", tostring(err))
        return "go"
    end
    RTP.st = { at = os.time(), pos = pos }
    out("== 双方都已准备；离出生点 %.0f 米，先走游戏传送到出生点 (%.0f, %.0f, %.0f)，会自动存档、等地形加载，到了再开局 ==",
        d / 100.0, pos.X, pos.Y, pos.Z)
    MATCH.toast = { rows = { { c = T("先传送至场地", "TELEPORTING TO THE ARENA"), col = COL_LABEL },
                             { c = T("抵达后自动开局", "THE MATCH STARTS ON ARRIVAL"), col = COL_GRAY } }, till = now() + TOAST_SEC }
    return "wait"
end

-- 地图不同时只提示一次（日志）；屏幕提示在 idleRows
function MAPGO.notice(myMap)
    if MAPGO.warned == NET.rmap then return end
    MAPGO.warned = NET.rmap
    local why = MAPGO.check()
    if why == "ok" then
        out("!! 主机在地图 %s，你在 %s：对局外连按两次 F1（或联机面板\"前往主机所在地图\"）过去，会自动存档", MAPGO.logName(NET.rmap, NET.pos), MAPGO.logName(myMap))
    else
        out("!! 主机在地图 %s，你在 %s：%s", MAPGO.logName(NET.rmap, NET.pos), MAPGO.logName(myMap), MAPGO_WHY[why] or why)
    end
end

-- 屏幕提示（idleRows 在两边地图不同时用）
function MAPGO.rows(tn)
    local client = sessionRole() == "client" or sessionRole() == "spec"
    local why = MAPGO.check()
    local title = client and T("房主位于其他地图", "HOST IS ON ANOTHER MAP") or T("对手位于其他地图", "OPPONENT IS ON ANOTHER MAP")
    local mapUp = MAPGO.label(NET.rmap, NET.pos)
    local sub
    if why == "pending" or MAPGO.pending then
        return { { c = T("正在前往房主所在地图…", "TRAVELLING TO THE HOST'S MAP..."), col = COL_ORANGE, size = 1.3 },
                 { c = mapUp, col = COL_LABEL } }
    elseif why == "ok" and MAPGO.armAt and os.time() - MAPGO.armAt <= MAPGO_ARM_SEC then
        sub = T("将自动存档 · 再按 F1 确认", "AUTO-SAVES: PRESS F1 AGAIN TO GO")
    elseif why == "ok" then
        sub = string.format(T("按 F1 前往 %s（自动存档）", "F1: GO TO %s (AUTO-SAVES)"), mapUp)
    elseif why == "notstory" then
        sub = string.format(T("无法传送，请自行前往 %s", "CAN'T AUTO-TRAVEL: GO TO %s YOURSELF"), mapUp)
    elseif why == "host" then
        sub = T("等待对手抵达", "WAITING FOR THE OPPONENT")
    else
        sub = string.format(T("请先前往 %s", "GO TO %s FIRST"), mapUp)
    end
    return { { c = title, col = COL_ORANGE, size = 1.3 }, { c = sub, col = COL_LABEL } }
end
-- v0.24.1 切图段结束

-- F4（用户 2026-11-04 定）：开战要两边都确认。对局外 = 准备 / 取消准备；对局中 = 弃权（对方收到后结束对局）
local function matchStart()
    local p1 = getP1()
    if not valid(p1) then out("!! 没有玩家1"); return end
    local tn = now()
    if MATCH.role then
        -- v0.14.1（用户 2026-11-04）：认输要 3 秒内连按两次 F4，防误触。第一次只提示
        if not (MATCH.quitArm and tn - MATCH.quitArm <= QUIT_SEC) then
            MATCH.quitArm = tn
            out("== 再按一次 F1（%d 秒内）认输 ==", QUIT_SEC)
            return
        end
        MATCH.quitArm = nil
        if MATCH.role == "client" then
            MATCH.wire.quit = MATCH.id
            REL.send("quit", tostring(MATCH.id))      -- v0.22.0：弃权一定要送到；状态包里的 quit= 留着兼容旧版主机
            out("== 弃权：通知主机结束对局 #%d ==", MATCH.id)
        end
        enter(p1, "idle", tn, "按 F1 弃权")
        wireUpdate()
        return
    end
    if PP.poll() then
        out("!! Phantom Pact 合作联机中，不能准备：请先在 F5 面板里离开")
        MATCH.ready = false
        MATCH.uiSync("取消准备")                     -- §260
        MATCH.toast = { rows = PP.rows(), till = tn + TOAST_SEC }
        wireUpdate()
        return
    end
    if sessionRole() == "spec" then      -- §141 观战者：F1 只用来前往主机所在地图
        if MAPGO.check(p1) ~= "same" then MAPGO.go(p1) else out("观战中：F1 不用来准备") end
        return
    end
    if tn - NET.lastRecvAt > 1.0 then out("!! 还没连上对手"); return end
    if sessionRole() == "client" and MAPGO.check(p1) ~= "same" then    -- v0.24.1 地图不同：F1 = 前往主机所在地图
        MAPGO.go(p1)
        return
    end
    if sessionRole() == "client" and MAPGO.far and not MATCH.role then     -- §156 同地图但离得远：F1 = 传送到主机身边
        MAPGO.toHost(p1)
        return
    end
    if (hpOf(p1) or 0) <= 0 and not MATCH.lock then
        out("!! 你现在是真死状态（血量 0），不能准备：等游戏复活你，或者重启游戏")
        return
    end
    if not MATCH.ready and sessionRole() ~= "client" and FMATCH.rulesWaiting() then    -- 定死的规则（排位）：主机等服务器的规则到了才能开局
        out("!! %s", FMATCH.rulesWaitLog("ready"))
        MATCH.toast = { rows = FMATCH.rulesWaitRows(), till = tn + TOAST_SEC }
        return
    end
    if not MATCH.ready then          -- §180 要准备了：查禁用武器 / 影之武装。主机连对方一起复核（WBAN.gate），客机先查自己（更早提示，结果以主机为准）
        if sessionRole() == "client" then
            local msg = WBAN.selfCheck()
            if msg then out("!! 不能准备：%s", msg[1]); WBAN.toast(msg, tn); return end
        elseif not WBAN.gate(tn) then
            wireUpdate()
            return
        end
    end
    MATCH.ready = not MATCH.ready
    MATCH.uiSync("F1")                     -- §260
    out("== %s（对方：%s）==", MATCH.ready and "我已准备" or "取消准备", (NET.rrdy or 0) == 1 and "已准备" or "未准备")
    textActor(p1)
    wireUpdate()
end

-- 客机的对局被主机结束时显示什么：收到过这局的 mend（可靠事件）就是正常打完了——看过结算画面就不再弹，
-- 没看到（那几秒丢包 / 卡住）补一个胜负提示；没收到（主机是旧版 / 真的被主机中止）照旧"主机结束了对局"
function REL.endWhy()
    local fin = REL.ended[MATCH.id]
    if not fin then return "主机结束了对局" end
    MATCH.me, MATCH.op = fin.cs, fin.hs
    return MATCH.state == "end" and "打完了" or "对局结果"
end

-- 客机：跟随主机的 mt。返回 false 表示没有要跟随的对局。
-- F4a：框架部分（解析 mt= / 成为客机 / 比分 / 进状态）在 fornet_match.lua；这里只给游戏那边的回调（建一次，不每帧造闭包）
FMATCH.followDeps = {
    becomeClient = function(p1, id)     -- 刚跟进来：记下这局的规则（主机的 / 排位固定的）、日志、文字
        MATCH.toWin = NET.toWin()     -- v0.26.3 主机的局数（bo=），只用来显示
        MATCH.dmPct = NET.dmgPct()    -- §86 主机的伤害倍率（dm=），这一局就用它
        NET.rulesSnapshot()           -- §291 主机的规则快照，这一局就用它
        local lk = FMATCH.lockedBy()
        if lk and lk.rules() and lk.startLog then out("%s", lk.startLog(true)) end     -- 定死规则（排位）：用的是服务器的，不看主机的房间设置
        out("== 对方发起了对局 #%d（先赢 %d 回合），跟随 ==", id, MATCH.toWin)
        local src = (lk and lk.rules() and lk.label) and lk.label[1] or "主机设置"     -- 规则是谁定的
        if MATCH.dmPct ~= 100 then out("伤害倍率 %d%%（%s，这一局）", MATCH.dmPct, src) end
        out("红蓝光反击：%s；武器平衡：%s；血瓶：%s；开局精纯杀气 %d（获取 %d%%）、暗源 %d、%s（%s，这一局）", MATCH.flags.ctr and "开" or "关",
            MATCH.flags.bal and "开" or "关", MATCH.flags.med and "开" or "关", MATCH.res.ult0, MATCH.res.ultx, MATCH.res.sp0, NET.resText("resm", MATCH.res.resm)[1], src)
        textActor(p1)
    end,
    arena = function(ax, ay, az, ayaw) setArena(ax, ay, az, ayaw) end,
    sp = function(rasp) MATCH.sp = ARN.decode(rasp) end,        -- §238 主机发来的开战点（旧版主机没有 = 不强制归位）
    endWhy = function() return REL.endWhy() end,
    enter = function(p1, st, tn, why) enter(p1, st, tn, why) end }
local function followHost(p1, tn)
    return FMATCH.followHost(p1, NET.rmt, NET.rasp, NET.rarena, tn, FMATCH.followDeps)
end

-- v0.22.0 可靠事件的处理（REL.poll 按顺序调，每个只调一次）
REL.on.quit = function(rest)      -- 客机弃权 → 主机结束对局
    local id = tonumber(rest)
    if MATCH.role == "host" and id and id == MATCH.id and MATCH.id > 0 then
        out("== 对方弃权（可靠事件）==")
        enter(getP1(), "idle", now(), "对方弃权")
    end
end
REL.on.rend = function(rest)      -- 主机：第几回合谁赢、比分（客机记日志，结果以 mt= 为准）
    local id, rd, w, hs, cs = rest:match("^(%d+) (%d+) (%S) (%d+) (%d+)$")
    if id then out("  主机回报：对局 #%s 第 %s 回合 %s，比分 主机 %s : %s 客机", id, rd, w == "d" and "平局" or (w == "h" and "主机赢" or "客机赢"), hs, cs) end
end
REL.on.rtime = function(rest)     -- §173 主机：这一回合时间到，两边受到的伤害（客机屏幕上显示）
    local id, rd, h, c = rest:match("^(%d+) (%d+) ([%d%.]+) ([%d%.]+)$")
    if not id or tonumber(id) ~= MATCH.id then return end
    RT.info = { round = tonumber(rd), h = tonumber(h), c = tonumber(c) }
    out("  主机回报：第 %s 回合时间到，受伤 主机 %s / 客机 %s（我这边记的 %.0f）", rd, h, c, RT.taken)
end
REL.on.chat = function(rest) CHAT.recvText(rest) end    -- §112 旧版的自由文本聊天：0.34 起只计数不显示（§250.4）
REL.on.chatq = function(rest) CHAT.recvQ(rest) end      -- §250.4 快捷语：只传编号 q=<id>（CHAT 在联机面板段）
REL.on.chatn = function(rest) if BASEHOOK.ask("base.chat", rest) then return end; if CHAT.recvn then CHAT.recvn(rest) end end     -- mesh 多人房 / 解说房：谁|内容；对决控制先截走，其余只认快捷语
REL.on.cfgreq = function(rest)    -- §158 客机要我的数值表
    local hasRoomRules = NET.roomRules and NET.roomRules() ~= nil
    if hasRoomRules then
        local isHostSpecHost = MATCH.session and MATCH.session.hostspec == "1" and (MATCH.session.role or "host") == "host"
        if not isHostSpecHost then return end
    elseif (MATCH.session and MATCH.session.role) == "client" then
        return
    end
    out("数值表：对方要 %s（我现在是 %s）", tostring(rest), tostring(CFG.localHash))
    CFG.sendAll()
end
REL.on.cfg = function(rest) CFG.onChunk(rest) end     -- §158 主机发来的数值表（一块）
CFG.rel = REL     -- §158 CFG 段在 REL 前面定义，看不到这个 local
REL.on.mend = function(rest)      -- 主机：对局打完了、最终比分
    local id, hs, cs = rest:match("^(%d+) (%d+) (%d+)$")
    id = tonumber(id)
    if not id then return end
    REL.ended[id] = { hs = tonumber(hs), cs = tonumber(cs) }
    REL.ended[id - 20] = nil
    out("  主机回报：对局 #%d 结束，主机 %s : %s 客机", id, hs, cs)
end

-- "已加入主机"那句：传送到达后对手角色重新生成会把 MATCH.joined 清掉、再判一次，5 秒内不重复记
function MAPGO.joinedLog(fmt, ...)
    local now = os.clock()
    if MAPGO.joinLogAt and now - MAPGO.joinLogAt < 5 then return end
    MAPGO.joinLogAt = now
    out(fmt, ...)
end

local function lobbyStep(p1, tn, lost)
    SAFE.step()     -- v0.26.2 放下后掉出地图 → 放回原处（§79）
    GROUND.step(p1, tn)     -- §168 记最近站稳的地方（传送掉虚空时放回）
    BASEHOOK.emit("base.tick", tn)      -- L3：观战 mod 订阅（§141.7 对手不准备超时 → 换下一位）
    HOV.step(tn)    -- §99 悬空等地形加载（客机放到主机身边、替身瞬移到远处）
    if PHEAL.want and lost < 1.0 and not PP.on and not BASEHOOK.otherScene() then PHEAL.step() end    -- §162 替身坏了换一个
    -- §310 换房主接任慢：会话平时每 30 帧读一次（两开时帧率低要 1 秒多）；管道送来的会话里房主 / 角色 / 编号变了就当帧读
    local sesNow = ST.ticks % 30 == 0
    if not sesNow and PIPE and PIPE.on and PIPE.rev and PIPE.rev["session.txt"] ~= MATCH.sesRev then
        MATCH.sesRev = PIPE.rev["session.txt"]
        local b, cur = PIPE.blob["session.txt"] or "", MATCH.session or {}
        local function f(k) return b:match("\n" .. k .. "=([^\r\n]*)") or b:match("^" .. k .. "=([^\r\n]*)") end
        if f("mphost") ~= cur.mphost or f("role") ~= cur.role or f("mpid") ~= cur.mpid or f("mp") ~= cur.mp then sesNow = true end
    end
    if sesNow then
        local kv = fileReadKV(SESSION_FILE)
        local was = MATCH.session and MATCH.session.role
        local wasRelay = MATCH.session and MATCH.session.relay
        MATCH.session = kv
        if kv and kv.role ~= was then
            out("联机会话：%s（对端 %s）", tostring(kv.role), tostring(kv.peer))
        end
        -- L3：观战 mod 订阅——§141.8 主机回来打收起观战、§141 / §141.7 换了会话（上场 / 下场）
        if kv and (kv.role ~= was or (wasRelay == "1" and kv.relay ~= "1")) then BASEHOOK.emit("base.session", was, kv, wasRelay) end
    end
    local fresh = lost < 1.0
    local isHostSpecHost = MATCH.session and MATCH.session.hostspec == "1" and (MATCH.session.role or "host") == "host"
    if isHostSpecHost and MATCH.session and MATCH.session.connected == "1" and (MATCH.state or "idle") == "idle" then
        local nowWall = os.time()
        local curKey = (MATCH.session.peer or "") .. ":" .. (MATCH.session.specs or "") .. ":" .. (MATCH.session.qmsg or "")
        if curKey ~= CFG.lastCasterKey or (nowWall - (CFG.lastCasterSendAt or 0) >= 3 and (CFG.casterSendCount or 0) < 3) then
            if curKey ~= CFG.lastCasterKey then
                CFG.lastCasterKey = curKey
                CFG.casterSendCount = 0
            end
            CFG.lastCasterSendAt = nowWall
            CFG.casterSendCount = (CFG.casterSendCount or 0) + 1
            CFG.sendAll()
        end
    end
    if isHostSpecHost and MATCH.autoPup and valid(puppet()) and not MATCH.role and MATCH.autoRemove then
        MATCH.autoRemove()
        MATCH.autoPup, MATCH.joined = nil, nil
    end
    -- §116.1 对手断开超过 LOST_SEC 秒就忘掉"上一个对手是 AI / 叫什么"：不然下一个连接被当成 AI 房间换人（§85.5 按昵称变没变）。
    -- 2026-11-06 17:11 实测：假对手 17:10 断开，17:11 开本地 AI 对战，弹"AI 对手 加入了你的房间，AI 对战已关闭"。
    -- 真正的 AI 房间换人是联机程序当场交接，断不到 LOST_SEC
    if lost > LOST_SEC and (NET.rai ~= nil or NET.rnm ~= nil) then NET.rai, NET.rnm, NET.rdummy = nil, nil, nil end
    -- 2026-11-05 09:07 实测：主机在另一张地图时也生成了替身（站到 298070 外的主机坐标上，跟着对方动）。对方在别的地图 = 不生成，有就藏起
    local otherMap = NET.rmap ~= nil and NET.rmap ~= "" and NET.rmap ~= mapName(p1)
    -- 连上就自动生成对手；断开 LOST_SEC 秒后藏起（只藏自动生成的；F3 手动造的测试替身不动）
    if fresh and otherMap and MATCH.autoPup and valid(puppet()) and not MATCH.role and MATCH.autoRemove then
        out("== 对方在另一张地图（%s），藏起对手角色 ==", tostring(NET.rmap))
        MATCH.autoRemove()
        MATCH.autoPup, MATCH.joined = nil, nil
    elseif fresh and not isHostSpecHost and not otherMap and not valid(puppet()) and ST.stableTicks > 150 and MATCH.autoCreate and not PP.on then
        out("== 对手已连上，自动生成对手角色 ==")
        PHEAL.reset()       -- §162 新连接：换替身次数重新算
        MATCH.autoCreate()
        MATCH.autoPup = true
        MATCH.joined = nil
    elseif not fresh and lost > LOST_SEC and MATCH.autoPup and valid(puppet()) and not MATCH.role and MATCH.autoRemove then
        out("== 对手断开，藏起对手角色 ==")
        MATCH.autoRemove()
        MATCH.autoPup, MATCH.joined, MATCH.ready = nil, nil, false
        MATCH.uiSync("对手换了")                     -- §260
    elseif PP.on and MATCH.autoPup and valid(puppet()) and not MATCH.role and MATCH.autoRemove then
        -- v0.21.0：Phantom Pact 在联机（它会给对方生成自己的幽灵）→ 藏起我们的替身；它断开后上面的"自动生成"会再造出来
        out("== Phantom Pact 合作联机中，藏起对手角色（它断开后自动恢复）==")
        MATCH.autoRemove()
        MATCH.autoPup, MATCH.joined, MATCH.ready = nil, nil, false
        MATCH.uiSync("对手换了")                     -- §260
    end
    if not fresh then return end
    if PP.on and not MATCH.role then MATCH.ready = false; MATCH.uiSync("Phantom Pact"); return end     -- 不传送、不开局
    -- 客机：连上后瞬移到主机身边（同一张地图时）；地图不同就提示，玩家确认后切图（v0.24.1，MAPGO 段）
    local myMap = mapName(p1)
    if sessionRole() == "client" or sessionRole() == "spec" then MAPGO.step(p1, myMap) end
    -- §141 观战者：主机在别的地图就提示（观战代码这时不摆替身）
    -- §276.12（移植 0.33 分支 §269.17）地图名为空 = 不知道（0.33 11-13 双开：两个测试机器人互打时包里 map= 是空的，下场的人收到
    -- "主机在地图（）… 已经在同一张地图"），同 otherMap
    if sessionRole() == "spec" and NET.rmap and NET.rmap ~= "" and NET.rmap ~= myMap and NET.since() < 1.0 then MAPGO.notice(myMap) end
    if sessionRole() == "client" and not MATCH.joined and NET.pos then
        if NET.rmap and NET.rmap ~= "" and NET.rmap ~= myMap then
            MAPGO.notice(myMap)
        else
            -- §156 不再自动传送：近就不动，远就提示（F1 连按两次 / 面板按钮）
            local d = MAPGO.dist(p1)
            MATCH.joined = true
            if MAPGO.gameTp then        -- §168.2 刚走游戏传送过来：位置由游戏定，不挪
                MAPGO.gameTp = nil
                MAPGO.joinedLog("== 已加入主机：走游戏传送过来，离主机 %s 米，不挪 ==", d and string.format("%.0f", d) or "?")
            elseif MAPGO.guardTill then     -- 刚切图过来（落在主机脚下）：照旧放到主机身边，防掉落继续管
                local pos = MAPGO.besideHost(p1)
                if pos then MAPGO.joinedLog("== 已加入主机：传送到主机身边 (%.0f, %.0f) ==", pos.X, pos.Y)
                else MAPGO.joinedLog("== 已加入主机：主机身边放不下，留在原地（自己走过去）==") end
            elseif d and d <= MAPGO_NEAR / 100.0 then
                MAPGO.joinedLog("== 已加入主机：离主机 %.0f 米，不传送 ==", d)
            else
                MAPGO.far = true
                MAPGO.joinedLog("== 已加入主机：离主机 %s 米，对局外连按两次 F1（或联机面板\"传送到主机身边\"）过去 ==", d and string.format("%.0f", d) or "?")
            end
        end
    end
    -- §156 自己走近了就不再提示（不是客机了也清掉）
    if MAPGO.far and sessionRole() ~= "client" then MAPGO.far = nil end
    if MAPGO.far and sessionRole() == "client" then
        local d = MAPGO.dist(p1)
        if d and d <= MAPGO_NEAR / 100.0 then MAPGO.far = nil; out("== 已走到主机附近（%.0f 米），不用传送了 ==", d) end
    elseif sessionRole() == "client" and MATCH.joined and not MATCH.role and not MAPGO.pending and NET.rmap == myMap then
        -- §168.3 加入以后自己跑远了（11-09 实测：传过去以后又跑到地图另一边，还是显示准备、没有传送提示）：
        -- 以前"离得远"只在刚加入时判一次。离开超过 2 倍 MAPGO_NEAR 就重新提示（留余量，别在边上来回闪）
        local d = MAPGO.dist(p1)
        if d and d > 2 * MAPGO_NEAR / 100.0 then MAPGO.far = true; out("== 离主机 %.0f 米了：对局外连按两次 F1（或联机面板\"传送到主机身边\"）过去 ==", d) end
    end
    -- 主机：双方都准备好就开局
    if not MATCH.role and (sessionRole() ~= "client" or NET.actHost()) and MATCH.ready and (NET.rrdy or 0) == 1 then     -- §276 主机下场时第一位代开
        if RTP.gate(p1) == "go" then        -- §233 对手是 AI、出生点离得远：先走游戏传送，到了再开局
            out("== 双方都已准备，开局 ==")
            startMatchNow()
        end
    end
    -- 主机：客机弃权
    if MATCH.role == "host" and (NET.rquit or 0) == MATCH.id and MATCH.id > 0 then
        out("== 对方弃权 ==")
        enter(p1, "idle", tn, "对方弃权")
    end
end

-- ---- net-ui 游戏内联机面板（docs/NETWORK_UI.md §2.4–2.5）。Home 开 / 关；开着时 PgUp/PgDn 选、End 确定（v0.18.4 起不再用方向键 / 回车，见文件末尾）。
-- F3b（docs/FORNET_SPLIT.md）：net-ui 核心段（联机程序拉起 / lobby.txt / cmd.txt 协议 / 方式名 / 节流读取）搬到 fornet_ui.lua；
-- 这里只装模块、取别名，行为一字不差。CONSENT 是全局、定义在后面，模块经 consent() 在调用时取
local UI = (function()
    local ok, mk = pcall(require, "fornet_ui")
    if ok and FORNET and FORNET.adopt then mk = FORNET.adopt("fornet_ui", mk) end     -- F6：实例登记到宿主（FORNET.mods）
    if not ok then ok, mk = pcall(dofile, ROOT .. "/Scripts/fornet_ui.lua") end
    if not (ok and type(mk) == "function") then error("fornet_ui.lua 加载失败：" .. tostring(mk)) end
    return mk({ out = out, now = now, ROOT = ROOT, NET_DIR = NET_DIR, INST = INST, T = T, fileWrite = fileWrite, fileReadKV = fileReadKV, PIPE = PIPE,
                consent = function() return CONSENT end,
                LOBBY_EXE = "PBZLobby.exe",     -- §360：4net 默认叫 FornetLobby.exe；影之刃零的退路 exe 一直是这个名字
                -- F3b-2 输入框 / GUI 要的（都在上面定义过；COL_* / HUD 在屏幕文字段，G 适配层，MAPGO 切图，STG 精防硬直，FRIEND 好友）
                G = G, HUD = HUD, HUD_Y = HUD_Y, umgColor = umgColor, umgRoot = umgRoot, MAPGO = MAPGO, STG = STG, FRIEND = FRIEND, ST = ST, full = full, status = PROBE.status,
                valid = valid, getP1PC = getP1PC,     -- 11-13 冒烟：这两个以前模块里裸用（main.lua 的 local → 游戏里 nil），鼠标面板静默退回文字面板
                COL_GRAY = COL_GRAY, COL_LABEL = COL_LABEL, COL_ORANGE = COL_ORANGE, COL_RED = COL_RED, COL_WHITE = COL_WHITE, COL_GREEN = COL_GREEN,
                LANG = LANG, PREF = FN.PREF, HUD_ROWS = HUD_ROWS })     -- F3b-4 CONSENT 框架要的（PREF 全局在后面才赋值，这里直接给 fornet_core 的那份）；F3b-5 行数
  end)()     -- 缩进：在 M4 闭包里，test_forget_world 用第 0 列的 end)() 找闭包结尾
-- F3b-5：状态行的前置钩子（Phantom Pact 共存盖过一切）和往返毫秒（v0.27.0 模组自己量的，含两边节拍和文件邮箱）由这份适配层给
UI.statusPre[#UI.statusPre + 1] = function() if PP.on then return PP.text(), COL_ORANGE end end
UI.pingMs = function() return LAT.rttMs() end
local NETUI, NETUI_QUICK, NETUI_PER_PAGE, GUI_PER_PAGE = UI.NETUI, UI.NETUI_QUICK, UI.NETUI_PER_PAGE, UI.GUI_PER_PAGE

-- §314（移植 0.33 线 §269.26）界面三态（用户 2026-11-14"加一个 UI 三态切换：1 游戏本身 UI + mod 文字 UI 都不要、2 只保留游戏本体 UI、3 和现在一样"；
-- "mod 的呼出面板不受影响"）。3 = 全显示（默认）；2 = 藏模组的提示文字（准备 / 倒计时 / 比分 / 状态行 / 多人计分板和右侧栏）、聊天、头顶名字 / 血条；
-- 1 = 再藏游戏 HUD（PBZHUDLayout 整个，对手血条在它里面一起藏）。联机面板（Home / P）和面板开着时的聊天照常显示。
-- Insert 循环 3 → 2 → 1 → 3；系统设置里也有一行。存 net/uimode.txt（切换时写一次）。全局（main.lua 最外层 local 快满了；面板 / 观战 / 多人也要读）
-- 1 档：游戏暂停（Esc / 角色菜单）时把 HUD 还回去，免得菜单在 HUD 里面跟着藏了；每 10 次驱动看一次（只在 1 档 / 还藏着时），
-- 换地图后新的 HUD、游戏自己改了可见性也靠它再藏回去
UIM = { FILE = NET_DIR .. "/uimode.txt", mode = 3, gameHidden = false, failLogged = false }
UIM.NAMES = { [1] = { "全部隐藏", "ALL HIDDEN" }, [2] = { "仅游戏界面", "GAME UI ONLY" }, [3] = { "全部显示", "SHOW ALL" } }
function UIM.name() local n = UIM.NAMES[UIM.mode]; return T(n[1], n[2]) end
function UIM.hideMod() return UIM.mode < 3 end
do
    local f = io.open(UIM.FILE, "r")
    if f then
        local v = tonumber((f:read("*l") or ""):match("%d"))
        f:close()
        if v and UIM.NAMES[v] then UIM.mode = v end
    end
end
-- 11-26 游戏菜单真开着（G.menuOpen：UUU 相机 mod 的暂停不算，以前把藏着的 HUD 放回来，客户反馈）
function UIM.menuOpen() local ok, v = pcall(function() return G.menuOpen() end); return ok and v == true end
-- 游戏 HUD 按现在的档位摆（1 档藏，打开游戏菜单时还回去；其余档位显示）
function UIM.applyGame()
    local paused = false
    if UIM.mode == 1 then paused = UIM.menuOpen() end
    local hide = UIM.mode == 1 and not paused
    if not hide and not UIM.gameHidden then return end
    local okC, ok = pcall(function() return G.hudShow(not hide) end)
    ok = okC and ok
    if ok then UIM.gameHidden = hide
    elseif hide and not UIM.failLogged then UIM.failLogged = true; out("!! §314 界面三态：游戏 HUD（PBZHUDLayout）找不到 / 藏不了，只藏模组文字") end
end
function UIM.tick()
    if UIM.mode == 1 or UIM.gameHidden then UIM.applyGame() end
end
function UIM.set(m, why)
    if not UIM.NAMES[m] then return end
    UIM.mode = m
    local f = io.open(UIM.FILE, "w")
    if f then f:write(tostring(m), "\n"); f:close() end
    UIM.applyGame()
    out("§314 界面：%s（%s）", UIM.NAMES[m][1], why or "-")
    NETUI.flash = { text = T("界面：", "HUD: ") .. UIM.name(), till = os.time() + 2 }
end
function UIM.next(why) UIM.set(UIM.mode == 1 and 3 or UIM.mode - 1, why) end
-- 模组文字：1 / 2 档只留面板（panel 非空 = 面板开着，原样给）
function UIM.rows(rows, panel)
    if panel or not UIM.hideMod() then return rows end
    return nil
end
local netModeName, netRouteName, clipText, lobbyAlive = UI.netModeName, UI.netRouteName, UI.clipText, UI.lobbyAlive
local netuiRead, netuiCmd, netuiLaunch, netuiStarting, netuiEnsure, netuiMode = UI.netuiRead, UI.netuiCmd, UI.netuiLaunch, UI.netuiStarting, UI.netuiEnsure, UI.netuiMode
-- M2 段的解说房间规则（NET.roomRules）从这里拿 lobby.txt：照 netuiRead 的节流（面板关着 1 秒读一次），不额外读盘。排位的在 pbz_ranked.lua 自己读
NET.lobby = function() return netuiRead(now()) end

-- ---- v0.18.6 游戏内输入框（用户 2026-11-04："所有操作都可以在游戏内实现"）：输入地址 / 昵称 / 端口不再弹联机窗口。
-- F3b-2（docs/FORNET_SPLIT.md）：输入框整段搬到 fornet_ui.lua（和鼠标面板 GUI 一起）；这里只取别名，行为一字不差
local GUI, editBox, editCommit, editEnd, editStart, editTick, inputMode = UI.GUI, UI.editBox, UI.editCommit, UI.editEnd, UI.editStart, UI.editTick, UI.inputMode
do      -- 12-28 房间标签附加说明末尾的 -w-<玩法>（房主正在单人玩它，pbz_multi_next.lua）：在这里拆成 tg.w，别处看到的 tg.x 照旧
    local raw = UI.netuiTargets
    UI.netuiTargets = function(...)
        local r = table.pack(raw(...))
        for i = 1, r.n do
            for _, t in ipairs(type(r[i]) == "table" and r[i] or {}) do
                local tg = type(t) == "table" and t.tg or nil
                local x, w = tostring(tg and tg.x or ""):match("^(.-)%-?w%-([%a_]+)$")
                if w then tg.x, tg.w = x ~= "" and x or nil, w end
            end
        end
        return table.unpack(r, 1, r.n)
    end
end
local joinItem, netuiFlash, netuiTargets, perPage, roomOpen, roomPages = UI.joinItem, UI.netuiFlash, UI.netuiTargets, UI.perPage, UI.roomOpen, UI.roomPages

-- ---- §110 武林盟主（排位）：排行榜 / 账号 / 规则说明 / 统计四页、客机复核、积分行、结算提示、规则来源、同意文案 → pbz_ranked.lua（F4b），经 UI.addMode / FMATCH 的钩子接回
RANKED = (function()
    -- 11-13 拆干净（HANDOVER §273）：排位客户端在排位扩展包里（ext\ranked\client.lua，manifest adapter=pbz client=client.lua）。
    -- 包启用才加载；没装 / 停用 = 没有排位。扩展包框架（ST.ext）在文件末尾才装，这里直接看包目录
    local ok, mk
    local d = tostring(ROOT) .. "/ext/ranked"
    -- L3（docs/FORNET_LAYERS.md）：排位是往基础联机包上加的玩法 mod（mods\ranked\），不再是 4net 的插件。
    -- 排位客户端织在面板 / 对局里，这里当场接：mod 机制已经扫过 mods\（需要 base、启用了 = state on），直接载它目录里的 client.lua
    -- 基础联机包作为 mod 运行（FORNET_BASE）时：排位是往上加的 mod，自己的入口载 client.lua；这里只把它要的面板 / 对局表交出去（服务 pvp.rankedCtx）
    BASEX = BASEX or {}
    function BASEX.rankedCtx()
        return { out = out, T = T, NET = NET, NET_DIR = NET_DIR, MATCH = MATCH, RT = RT, UI = UI, NETUI = NETUI, FMATCH = FMATCH, GUI = GUI,
                 netuiRead = netuiRead, netuiCmd = netuiCmd, netuiFlash = netuiFlash, clipText = clipText, lobbyAlive = lobbyAlive, now = now, VERSION = VERSION,
                 WBAN = WBAN, ACC = ACC, HUD_ROWS = HUD_ROWS,
                 COL = { LABEL = COL_LABEL, ORANGE = COL_ORANGE, RED = COL_RED, GRAY = COL_GRAY, GREEN = COL_GREEN, WHITE = COL_WHITE } }
    end
    if FORNET_BASE then return nil end
    local mf = {}
    local fm = io.open(d .. "/manifest.txt", "r")
    if fm then for line in fm:lines() do local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$"); if k then mf[k] = v end end; fm:close() end
    local onf = io.open(d .. "/on.txt", "r")     -- 11-13：扩展包默认停用，有 on.txt（插件页点过启用）才装；和 fornet_ext.lua / Ext.cs 同一条规则
    local off = not onf
    if onf then onf:close() end
    if fm and mf.adapter == "pbz" and (mf.client or ""):match("^[%w_%-]+%.lua$") and not off then
        ok, mk = pcall(dofile, d .. "/" .. mf.client)
    elseif fm then
        out("排位扩展包%s，没有武林盟主", off and "已停用" or "不是给影之刃零的（manifest 没有 adapter=pbz）"); return nil
    else
        ok, mk = pcall(require, "pbz_ranked")     -- 测试 / 没装扩展包的开发目录（游戏里 games\pbz\ 没有这个文件 = 跳过）
    end
    if not (ok and type(mk) == "function") then out("没有排位扩展包（ext/ranked/client.lua），跳过：%s", tostring(mk)); return nil end
    local okR, r = pcall(mk, BASEX.rankedCtx())
    if not okR then out("!! 排位扩展包 client.lua 初始化失败：%s", tostring(r)); return nil end
    return r
  end)()     -- 缩进：在 M4 闭包里，test_forget_world 用第 0 列的 end)() 找闭包结尾

return MAPGO, MAPGO_ARM_SEC, matchStart, followHost, lobbyStep, UI, NETUI, NETUI_QUICK, netModeName, clipText, lobbyAlive, netuiRead, netuiCmd, netuiEnsure, GUI, editCommit, editEnd, editStart, inputMode, joinItem, netuiFlash, netuiTargets, perPage, roomOpen, roomPages
end
