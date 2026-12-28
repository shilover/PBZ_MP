-- pbz_lion.lua —— 舞狮对决：多人房的扩展玩法 "lion"（docs/LION.md）
-- 流程：全员准备 → 开战 → 各自切到临时存档 → 每回合：上桩 → 倒数 → 对喷 → 小结 → 先胜几回合的赢 → 切回自己的存档
-- 房主说了算：种子（木桩怎么摆）、阶段、谁还在桩上、胜场；每秒发一次全部状态（S），换房主时新房主从最后一包接着跑
-- 自己说了算：我挨没挨打、还剩多少平衡（B）、落桩（D）、喷火（J）、脚下是哪根（P）
-- 不用 PvP 那套伤害：挨一口火扣一格平衡，扣完落桩；血一直是满的
--
-- H = require("pbz_lion")(ctx, mp, d)，d：ROY（里武林，只借存档切换）、R、mkStage；返回多人模块的玩法扩展（pbz_multi_core.lua MODEX 的字段）
return function(ctx, mp, d)
local G, T, now = ctx.G, ctx.T, ctx.now
local out = ctx.out or function() end
local ROY, R = d.ROY, d.R
local function rule() return mp.rule or {} end
local function myPid() return (mp.myPid and mp.myPid()) or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function hostPid() return (mp.hostPid and mp.hostPid()) or 1 end
local function nameOf(pid) return (mp.nameOf and mp.nameOf(pid)) or (tostring(pid) .. "号") end
local function say(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end
local function locOf(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local function fmt(s) s = math.max(0, math.ceil(s)); return string.format("%d:%02d", math.floor(s / 60), s % 60) end

local H = {
    STEP_SEC = 0.1, SLOT = "PBZMP_Lion",
    LOAD_MAX = 120.0, WATCH_TRIES = 4, WATCH_GAP = 20.0, LEAVE_SEC = 1.5, ENTER_TRIES = 8, ENTER_SEC = 60.0,
    START = { level = "PBZ_Xigu_WP", X = 4125.0, Y = 289738.0, Z = 1999326.0, yaw = -105.0 },      -- 登楼实测站得住的点
    cfg = { win = R.WIN, bal = R.BAL, limit = R.LIMIT },
    title = { "舞狮对决", "LION DUEL" }, label = { "舞狮对决", "LION DUEL" },
    lives = 1, tl = 7 * 86400,
    flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true, noRank = true, noAi = true, noTeams = true, noField = true, readyCheck = true },
}
H.R = R
local S = d.mkStage({ G = G, R = R, out = out, now = now })
H.S = S
local PH = { "load", "up", "set", "fight", "res", "over" }
local PHN = {}
for i, k in ipairs(PH) do PHN[k] = i end
local function actorOf(pid) return mp.actorOf and mp.actorOf(pid) or nil end

-- ---------------------------------------------------------------- 谁在
function H.active()
    local r = rule()
    return r.mode == "lion" and (r.st == "cd" or r.st == "fight" or r.st == "end")
end
local function part(pid) return rule().parts ~= nil and rule().parts[pid] ~= nil end
local function mine() return part(myPid()) and not (mp.watchOnly and mp.watchOnly(myPid())) end
local function present(pid)
    if pid == myPid() then return true end
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if tonumber(m.pid) == pid then return true end end
    return false
end
local function crew()      -- 参战、还在房间里、没弃权的人，按编号
    local t, run = {}, H.run
    for pid in pairs(rule().parts or {}) do if present(pid) and not (run and run.out[pid]) then t[#t + 1] = pid end end
    table.sort(t)
    return t
end
local function send(op, data)
    if not ctx.relSend then return false end
    local ep = rule().modeEpoch
    if type(ep) ~= "string" or not ep:match("^[A-Za-z0-9_]+$") then return false end
    H.n = (H.n or 0) + 1      -- 可靠通道会把内容一模一样的当重复丢掉：每条都带序号
    ctx.relSend("chat", "@duel:ln|1|" .. ep .. "|" .. tostring(rule().mid or 0) .. "|" .. op .. "|" .. H.n .. "," .. data)
    return true
end

-- ---------------------------------------------------------------- 一场的状态
-- men[编号] = { up 还在桩上（没落桩）、on 上去了、bal 平衡、wins 胜场、at 脚下第几根、safe 保护到什么时候 }
-- safe 只管显示（我的：hitStep / shotStep；别人的：收到 B 开始、收到 J 没了）；扣不扣看 guarded，用伤害记录自己的钟
local function newRun()
    local r, c = rule(), H.cfg
    H.run = { mid = r.mid, phase = "load", round = 0, need = c.win, full = c.bal, limit = c.limit, sudden = false, men = {}, out = {}, arrived = {}, serial = 0, seen = -1, seed = 0, at = now(), host = isHost() }
    out("舞狮对决：新的一场")
end
local function me() local run = H.run; return run and run.men[myPid()] or nil end
H.me = me
local function standing()      -- 还没落桩的人
    local t = {}
    for pid, m in pairs(H.run.men) do if m.up and present(pid) and not H.run.out[pid] then t[#t + 1] = pid end end
    table.sort(t)
    return t
end
local function left() local run = H.run; return run.till and math.max(0, run.till - now()) or 0 end
H.left = left
local function encode()
    local run, men, ids, outs = H.run, {}, {}, {}
    for pid in pairs(run.men) do ids[#ids + 1] = pid end
    table.sort(ids)
    for _, pid in ipairs(ids) do
        local m = run.men[pid]
        men[#men + 1] = string.format("%d:%d:%d:%d:%d", pid, m.up and 1 or 0, m.on and 1 or 0, m.bal or 0, m.wins or 0)
    end
    for pid in pairs(run.out) do outs[#outs + 1] = tostring(pid) end
    return string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d|%s|%s", run.serial, PHN[run.phase], run.round, math.floor(left() * 10 + 0.5), run.seed, run.won or -1,
        run.need, run.full, run.limit, run.sudden and 1 or 0, table.concat(men, ";"), table.concat(outs, "."))
end
local function sync(force)
    local run = H.run
    if not (run and isHost()) then return end
    if not force and now() - (run.sentAt or -1e9) < 1.0 then return end
    run.sentAt, run.serial = now(), run.serial + 1
    send("S", encode())
end

-- ---------------------------------------------------------------- 阶段
local function sudden()      -- 决胜：每人只剩一格
    local run = H.run
    run.sudden = true
    for _, m in pairs(run.men) do if m.up then m.bal = 1 end end
    if mine() and me() and me().up then S.balance(1 / run.full) end
    say(T("决胜", "SUDDEN DEATH"), T("中一口火即落桩", "One hit knocks you off"), 3.0)
end
local function enter(phase, why)      -- 每台都走这里
    local run, m = H.run, me()
    run.phase = phase
    out("舞狮对决：第 %d 回合 → %s（%s）", run.round, phase, tostring(why))
    if phase == "up" then
        run.list = R.layout(run.seed)
        local ids = {}
        for pid in pairs(run.men) do ids[#ids + 1] = pid end
        table.sort(ids)
        run.spots = R.starts(run.list, ids, run.seed)
        run.sudden, run.wonAt, run.placed, run.jumpAt, run.jumps, run.fell, run.offAt = false, nil, nil, nil, 0, nil, nil
    elseif phase == "set" then
    elseif phase == "fight" then
        S.seen()
        if mine() and m and m.up then S.balance(m.bal / run.full); say(T("开战", "FIGHT"), "", 1.5) end
    elseif phase == "res" or phase == "over" then
        run.wonAt = run.wonAt or now()
    end
end
local function go(phase, sec, why)      -- 房主换阶段
    H.run.till = now() + sec
    enter(phase, why)
    sync(true)
end
local function nextRound()
    local run, men = H.run, {}
    for _, pid in ipairs(crew()) do if run.arrived[pid] or pid == myPid() then men[pid] = { up = true, on = false, bal = run.full, wins = run.men[pid] and run.men[pid].wins or 0 } end end
    run.men, run.won, run.round = men, nil, run.round + 1
    run.seed = math.floor(now() * 1000) % 1000000 + run.round * 7 + 1
    go("up", R.UP_MAX, "新回合")
end
local function endRound(won, why)      -- won = 赢的人，0 = 平局重来
    local run = H.run
    run.won, run.tieAt = won, nil
    if won > 0 and run.men[won] then run.men[won].wins = (run.men[won].wins or 0) + 1 end
    local over = R.champion(run.men, run.need) ~= nil or #crew() < 2
    go(over and "over" or "res", over and R.OVER_SEC or R.RES_SEC, why)
end
local function hostStep(tn)
    local run = H.run
    if run.phase == "load" then
        local all, n = true, 0
        for _, pid in ipairs(crew()) do if run.arrived[pid] then n = n + 1 else all = false end end
        if n >= 2 and (all or tn - run.at >= H.LOAD_MAX) then nextRound()
        elseif #crew() < 2 and tn - run.at >= 5.0 or tn - run.at >= H.LOAD_MAX + 30 then run.won = 0; go("over", 3.0, "人不够") end
        return
    end
    local t, up = left(), nil
    if run.phase == "up" or run.phase == "set" or run.phase == "fight" then
        up = standing()
        if #up <= 1 then      -- 等一小会儿：几乎同时落桩算平局
            run.tieAt = run.tieAt or tn
            if tn - run.tieAt >= R.TIE then endRound(up[1] or 0, up[1] and "只剩一人" or "同时落桩") end
            return
        end
        run.tieAt = nil
    end
    if run.phase == "up" then
        local ready = true
        for _, pid in ipairs(up) do if not run.men[pid].on then ready = false end end
        if ready then go("set", R.SET_SEC, "都上桩了")
        elseif t <= 0 then
            local n = 0
            for _, pid in ipairs(up) do if run.men[pid].on then n = n + 1 end end
            for _, pid in ipairs(up) do if n > 0 and not run.men[pid].on then run.men[pid].up, run.men[pid].bal = false, 0; out("舞狮对决：%s 没上去桩，算落桩", nameOf(pid)) end end
            if n == 0 then endRound(0, "没人上桩") else sync(true) end
        end
    elseif run.phase == "set" then if t <= 0 then go("fight", run.limit, "倒数完") end
    elseif run.phase == "fight" and t <= 0 then
        if run.sudden then endRound(0, "决胜也没分出来")
        else sudden(); run.till = tn + R.SUDDEN_SEC; out("舞狮对决：到时间，一击落桩"); sync(true) end
    elseif run.phase == "res" and t <= 0 then nextRound()
    elseif run.phase == "over" and t <= 0 and not run.done then
        run.done = true
        if mp.finishMatch then mp.finishMatch("舞狮对决打完") end
    end
end

-- ---------------------------------------------------------------- 落桩
local function fallen(pid, by)      -- 每台都走
    local run, m = H.run, H.run.men[pid]
    if not (m and m.up) then return end
    m.up, m.bal = false, 0
    if pid ~= myPid() then say(string.format(T("%s 落桩", "%s IS DOWN"), nameOf(pid)), by == myPid() and T("由你击落", "Knocked off by you") or "", 2.5) end
    local x = me()
    if pid ~= myPid() and x and x.up and run.phase == "fight" and #standing() > 1 then S.unlock(); run.lockAt = nil end      -- 可能正锁着他：换锁还在桩上的
    if isHost() then sync(true) end
end
function H.fallOff(why, by)      -- 我落桩
    local run, m = H.run, me()
    if not (m and m.up) or run.fell == run.round then return end
    run.fell = run.round
    out("舞狮对决：我落桩（%s）", why)
    send("D", run.round .. "," .. (by or 0))
    if S.onPole() then S.drop() else S.noClimb() end
    S.balance(0)      -- 条留空到下一回合上桩
    say(T("落桩", "KNOCKED OFF"), by and by > 0 and string.format(T("被 %s 击落", "By %s"), nameOf(by)) or "", 3.0)
    fallen(myPid(), by)
end
local function guarded(t)      -- t 这一下在不在保护里：刚扣过、之后还没喷过火
    local run = H.run
    return t - (run.hitT or -1e9) < R.HIT_GAP and not (run.openT and t >= run.openT)
end
function H.safeLeft(x, tn) return x and x.up and x.safe and math.max(0, x.safe - tn) or 0 end      -- 这人的保护还剩几秒
local function hitStep(tn)
    local run, m = H.run, me()
    for _, h in ipairs(S.hits()) do
        local by = h.owner and mp.pidOf and mp.pidOf(h.owner) or nil
        if by ~= myPid() and m.up and guarded(h.t) then out("舞狮对决：保护中又挨 %s 一口，不扣（平衡 %d / %d）", by and nameOf(by) or "?", m.bal, run.full)
        elseif by ~= myPid() and m.up then
            run.hitT, run.openT, m.safe = h.t, nil, tn + R.HIT_GAP
            local big = by and S.wasBig(tn, by) or h.big
            local x, was = by and run.men[by], m.bal
            local last = x ~= nil and x.up and R.last(x.bal, run.sudden)      -- 他绝境了：多扣
            m.bal = R.hit(m.bal, big, run.sudden, last)
            out("舞狮对决：挨了 %s 一口%s%s（%s），平衡 %d / %d", by and nameOf(by) or "?", last and "绝境" or "", big and "大火" or "火", tostring(h.bd), m.bal, run.full)
            if m.bal <= 0 then H.fallOff("平衡打空", by) return end
            S.balance(m.bal / run.full)
            send("B", run.round .. "," .. m.bal)
            if R.last(m.bal, run.sudden) and not R.last(was, run.sudden) then say(T("绝境", "LAST STAND"), string.format(T("你的火球多扣 %d 格", "Your fireballs cost %d more"), R.LAST_ADD), 2.5) end
        end
    end
    -- 游戏自己把人弄下来了（出了区域、被别的打飞）：不在桩上超过 1 秒也算
    if S.onPole() then run.offAt = nil
    else
        run.offAt = run.offAt or tn
        if tn - run.offAt >= 1.0 then H.fallOff("不在桩上了") end
    end
end
local function barStep(tn)      -- 杀气条 = 平衡格数，游戏自己不许动它
    local run, m = H.run, me()
    if tn - (run.chiAt or -1e9) >= 1.0 or tn < run.chiAt then run.chiAt = tn; S.noChi() end      -- 换狮头、换兵器会重算，隔一会儿看一眼
    if not m.up then S.hold(0) elseif m.on then S.hold(m.bal / run.full) end
end
local function foes()      -- 还在桩上的对手，近的在前
    local t, a = {}, S.me()
    local l = a and locOf(a)
    for _, pid in ipairs(standing()) do
        local o = pid ~= myPid() and actorOf(pid)
        local p = o and G.valid(o) and locOf(o)
        if p and l then t[#t + 1] = { pid = pid, a = o, d = (p.X - l.X) ^ 2 + (p.Y - l.Y) ^ 2 } end
    end
    table.sort(t, function(x, y) return x.d < y.d end)
    return t
end
function H.shotStep()      -- 我喷了一口：告诉大家朝谁、是不是采青后的大火（每拍都看，不等 0.1 秒）
    local m = me()
    if not (m and m.up and S.myShot()) then return end
    if H.safeLeft(m, now()) > 0 then out("舞狮对决：我出手了，保护解除") end
    H.run.openT, m.safe = S.now(), nil
    local pid, yaw = S.aim(foes())
    send("J", (S.big() and 1 or 0) .. "," .. pid .. "," .. yaw)      -- 没锁人就照我的朝向飞：两边看到的得是同一口火
end

-- ---------------------------------------------------------------- 上桩
local function stand(x, y, yaw)
    local a = S.me()
    pcall(function() a:K2_SetActorLocation({ X = x, Y = y, Z = S.ground(x, y) + G.halfHeight(a) + 8.0 }, false, {}, true) end)
    if ctx.setYaw then pcall(ctx.setYaw, a, yaw) end
    if ctx.setControlRotation then pcall(ctx.setControlRotation, -10.0, yaw, 0.0) end
end
local function climbStep(tn)      -- 站到自己那根桩外侧、面朝它、戴狮头、跳上去
    local run, m = H.run, me()
    if m.on or not m.up then return end
    if S.onPole() and S.wearing() then
        m.on = true
        out("舞狮对决：上桩了（跳了 %d 次）", run.jumps)
        S.balance(1)
        if isHost() then sync(true) else send("U", tostring(run.round)) end
        return
    end
    local o = run.spots and run.spots[myPid()]
    if not (S.ready() and o) then return end
    local r = math.max(1, math.sqrt(o.x * o.x + o.y * o.y))
    local ux, uy = o.x / r, o.y / r
    if run.placed ~= run.round or tn - (run.jumpAt or tn) >= 2.5 then      -- 2.5 秒还没上去：重新摆一次
        run.placed, run.placedAt, run.jumpAt = run.round, tn, nil
        S.clean()
        stand(S.C.x + o.x + ux * 130, S.C.y + o.y + uy * 130, math.deg(math.atan(-uy, -ux)))
        return
    end
    if tn - run.placedAt < 0.5 or run.jumpAt or S.falling(S.me()) or not S.wear(tn) then return end
    run.jumpAt, run.jumps = tn, run.jumps + 1
    S.jump()
end

-- ---------------------------------------------------------------- 输入：只有对喷阶段、人在桩上时能喷火
local pose = { ctx = nil, still = false }
H.pose = pose
function H.want()
    local run, m = H.run, me()
    if not (run and mine() and rule().st == "fight" and H.loaded()) or run.out[myPid()] then return "free" end
    if run.phase == "up" and m and m.up and not m.on then return "still" end      -- 按着方向键会跳去别的桩
    return run.phase == "fight" and m and m.up and "fire" or "calm"
end
function H.poseStep(tn, want)
    want = want or H.want()
    if not S.me() then return end
    local still = want == "still"
    if still ~= pose.still then pose.still = still; G.moveLock(still) end
    local strip = want == "still" or want == "calm"
    if strip and not pose.ctx then
        local list, why = G.uiCtxStrip(G.combatCtx())
        if list and #list > 0 then pose.ctx, pose.stripAt = list, nil else pose.stripAt = pose.stripAt or tn end
        if pose.stripAt and tn - pose.stripAt > 6.0 and not pose.stripBad then pose.stripBad = true; out("!! 舞狮对决：出招键摘不掉：%s", tostring(why)) end
    elseif not strip and pose.ctx then
        local ok, why = G.uiCtxRestore(pose.ctx)
        if not ok then out("!! 舞狮对决：出招键没全挂回去：%s", tostring(why)) end
        pose.ctx = nil
    end
end

-- ---------------------------------------------------------------- 收消息
local function onState(from, data)
    if from ~= hostPid() or isHost() then return end
    local run = H.run
    local head, men, outs = data:match("^([^|]*)|([^|]*)|([%d%.]*)$")
    if not head then return end
    local v = {}
    for x in head:gmatch("[^,]+") do v[#v + 1] = tonumber(x) end
    local serial, phase = v[1], PH[v[2] or 0]
    if #v < 10 or not phase or serial <= run.seen then return end
    run.seen = serial
    local fresh = v[3] ~= run.round or v[5] ~= run.seed
    run.till = now() + v[4] / 10
    run.won, run.need, run.full, run.limit = v[6] >= 0 and v[6] or nil, v[7], v[8], v[9]
    local list = {}
    for pid, up, on, bal, wins in men:gmatch("(%d+):(%d):(%d):(%d+):(%d+)") do
        pid = tonumber(pid)
        local o = not fresh and run.men[pid] or {}
        local x = { up = up == "1", on = on == "1", bal = tonumber(bal), wins = tonumber(wins), at = o.at, safe = o.safe }
        if pid == myPid() and not fresh then      -- 我还剩多少、上没上去、落没落桩由我说了算（房主那包可能是旧的）
            x.bal, x.on = o.bal or x.bal, o.on or x.on
            if run.fell == run.round then x.up = false end
        elseif o.bal and o.up == false then x.up, x.bal = false, 0 end
        list[pid] = x
    end
    local lost = not fresh and me() and me().up and list[myPid()] and not list[myPid()].up      -- 房主判我落桩（没按时上去）
    run.men, run.out = list, {}
    for x in outs:gmatch("%d+") do run.out[tonumber(x)] = true end
    if fresh then
        run.round, run.seed = v[3], v[5]
        if phase == "up" or phase == "set" or phase == "fight" then enter("up", "房主") end
    end
    if lost then
        run.men[myPid()].up = true
        H.fallOff("房主判的")
    end
    if phase ~= run.phase then enter(phase, "房主") end
    if v[10] == 1 and not run.sudden and phase == "fight" then sudden() end
end
function H.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local from, pay = body:match("^@duel@(%d+):(ln|.*)$")
    if not pay then return false end
    local ep, mid, op, _, data = pay:match("^ln|1|([%w_]+)|(%d+)|(%a)|(%d+),(.*)$")
    from = tonumber(from)
    if not ep or #pay > 1000 or ep ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or from == myPid() or not H.active() or not part(from) then return true end
    if not H.run or H.run.mid ~= rule().mid then newRun() end
    local run = H.run
    local m, a, b, c = run.men[from], data:match("^(%d+),?(%d*),?(%d*)$")
    a, b, c = tonumber(a), tonumber(b), tonumber(c)
    if op == "S" then onState(from, data)
    elseif op == "A" then run.arrived[from] = true
    elseif op == "O" then run.out[from] = true; if m then m.up, m.bal = false, 0 end; if isHost() then sync(true) end
    elseif not (m and a) then
    elseif op == "J" then m.safe = nil; if m.up and run.phase == "fight" then S.queue(from, a == 1, b and b > 0 and b or nil, c) end
    elseif op == "P" then m.at = a > 0 and a or nil
    elseif a ~= run.round then      -- 上一回合晚到的
    elseif op == "U" then m.on = true; if isHost() then sync(true) end
    elseif op == "B" then if m.up and b then m.bal, m.safe = math.min(b, run.full), now() + R.HIT_GAP end
    elseif op == "D" and (run.phase == "up" or run.phase == "set" or run.phase == "fight") then fallen(from, b) end
    return true
end

-- ---------------------------------------------------------------- 存档：进 / 出（同躲猫猫）
function H.loaded() local V = ROY.SAVE; return H.inSave == true and not H.stale and V ~= nil and V.trial ~= nil and V.trial.lion == true and V.state == "royale" and not V.busy end
function H.tick()      -- 1 秒一次，不管在不在对局里
    H.homeStep()
    if not H.run then S.step(now()) end      -- 打完了：剩下的木桩拆掉
    local V = ROY.SAVE
    if not V then return end
    local st = rule().st
    if H.active() and (st == "cd" or st == "fight") then
        H.idleAt = nil
        if H.stale and V.trial and V.trial.lion and V.inRoyale() then      -- 退出后马上又开，人还在上一场的临时存档里：先切回去，再重新进
            if not V.busy then H.stale, H.inSave = nil, false; V.leave("舞狮对决重新进场") end
            return
        end
        H.stale = nil
        if H.enterMid ~= rule().mid then H.enterMid, H.enterN, H.enterAt, H.gaveUp, H.inSave = rule().mid, 0, now(), nil, false end
        if mine() and rule().my ~= 2 and not V.inRoyale() and not V.busy and not V.post and not V.lwait and not H.inSave and not (mp.traveling and mp.traveling()) then
            local no, noSub
            if V.blocked then no, noSub = V.blocked() end      -- 六十六天存档：再试也切不进去（§561）
            if no or H.enterN >= H.ENTER_TRIES and now() - (H.enterAt or 0) >= H.ENTER_SEC then
                if not H.gaveUp and st == "fight" then
                    H.gaveUp = true
                    out("!! 舞狮对决：切不到临时存档（试了 %d 次），这场不打了", H.enterN)
                    say(no or T("无法切换至临时存档，已退出本场", "COULD NOT SWITCH TO THE TEMPORARY SAVE"), noSub or T("进度未受影响", "Your progress is untouched"), 6.0)
                    if mp.setSelfOut then mp.setSelfOut("切不了存档") end
                    H.onSurrender()
                end
                return
            end
            H.enterN = H.enterN + 1
            local pos = { level = H.START.level, X = H.START.X, Y = H.START.Y, Z = H.START.Z, yaw = H.START.yaw }
            local ok, msg = V.enter("舞狮对决", true, { slot = H.SLOT, level = pos.level, pos = pos, name = T("舞狮对决", "LION DUEL"), lion = true,
                onLoaded = function() H.inSave = true; out("舞狮对决：到场地了") end })
            if not ok then out("舞狮对决：还没切成存档（第 %d 次）：%s", H.enterN, tostring(msg)) end
        end
        return
    end
    if V.trial and V.trial.lion and V.inRoyale() and not V.busy then      -- 不在对局里，人还在临时存档：切回自己的（退房、取消、打完都走这条）
        H.idleAt = H.idleAt or now()
        local wait, ui = now() - H.idleAt, ROY.uiBusy and ROY.uiBusy()
        if wait >= H.LEAVE_SEC and (not ui or wait >= 60) then
            H.idleAt, H.inSave, H.stale = nil, false, nil
            V.leave("舞狮对决结束")
        end
    else H.idleAt = nil end
end

-- ---------------------------------------------------------------- 观众：留在自己的存档里，走游戏传送到这块场地（同躲猫猫 / 登楼）
local function hub() return rawget(_G, "ONLINE") end
function H.atScene()
    local O = hub()
    if H.loaded() or not (O and O.atHub) then return false end
    local ok, yes = pcall(O.atHub)
    return ok and yes == true
end
function H.here() return H.loaded() or H.run ~= nil and H.run.scene == true and not mine() end      -- 我这台该不该摆场上的东西
function H.saveBusy()
    local V = ROY.SAVE
    return V == nil or V.busy ~= nil and V.busy ~= false or V.post or V.lwait or V.inRoyale() or (mp.busy and mp.busy()) or (mp.traveling and mp.traveling()) or false
end
local function watchStep(tn)
    local run, O = H.run, hub()
    if tn - (run.sceneAt or -1e9) < 1.0 and tn >= (run.sceneAt or 0) then return end
    run.sceneAt = tn
    local yes = H.atScene()
    if yes and not run.scene then out("舞狮对决：到场地了，观战") end
    run.scene = yes
    if yes or not (O and O.goHub) or run.phase == "load" or run.phase == "over" or H.saveBusy() then return end
    if (run.watchN or 0) >= H.WATCH_TRIES or tn - (run.watchAt or -1e9) < H.WATCH_GAP then return end
    run.watchN, run.watchAt = (run.watchN or 0) + 1, tn
    if mp.unlockSelf then mp.unlockSelf("去舞狮对决场地观战（游戏会自动存档）") end
    local ok, msg = pcall(O.goHub)
    if ok and mp.traveling and mp.traveling() == true then
        H.brought = true
        say(T("前往场地观战", "GOING TO THE ARENA TO WATCH"), T("将自动存档；离开房间后返回原处", "The game saves first; you go back when you leave the room"), 5.0)
    else out("舞狮对决：去场地观战没走成（第 %d 次）：%s", run.watchN, tostring(msg)) end
end
function H.homeStep()      -- 1 秒一次：离开房间了，还站在送他来的场地上 → 送回来之前的地方
    if not H.brought then return end
    if H.active() or mp.inMp and mp.inMp() then H.homeAt = nil; return end
    H.homeAt = H.homeAt or now()
    if now() - H.homeAt < 3.0 or H.saveBusy() then return end
    H.homeAt, H.brought = nil, nil
    local O = hub()
    if not H.atScene() or not O.leaveHub then return end      -- 已经自己走了
    if mp.unlockSelf then mp.unlockSelf("观战结束回原处") end
    local ok, msg = pcall(O.leaveHub)
    out("舞狮对决：观战结束，%s", ok and tostring(msg) or "!! 送回出错 " .. tostring(msg))
end

-- ---------------------------------------------------------------- 别人头顶的「保护中」
H.tags, H.TAG_UP = {}, 170.0      -- 比多人房的名字 / 血条（120）高一截
local BLUE = { R = 120, G = 205, B = 255, A = 255 }
function H.tagStep(tn)      -- 每次都投（要跟着人走）；平时藏着，头一回用到才建
    local pc = nil
    for pid, x in pairs(H.run.men) do
        local g, a = H.tags[pid], pid ~= myPid() and H.safeLeft(x, tn) > 0 and actorOf(pid) or nil
        local l = a and G.valid(a) and locOf(a) or nil
        if l or g and g.shown then
            pc = pc or G.getP1PC and G.getP1PC()
            if l and pc and not g and G.nameTagNew then
                local ok, tag = pcall(G.nameTagNew, pc, false)
                g = { tag = ok and tag or nil }
                H.tags[pid] = g
                if g.tag then pcall(G.nameTagStyle, g.tag, 30, BLUE); pcall(G.nameTagSet, g.tag, T("保护中", "PROTECTED")) else out("舞狮对决：头顶的保护提示没建上（%s）", tostring(tag)) end
            end
            if g and g.tag and pc then g.shown = l ~= nil; pcall(G.nameTagPlace, g.tag, pc, l and { X = l.X, Y = l.Y, Z = l.Z + H.TAG_UP } or nil) end
        end
    end
end
function H.tagsOff() for _, g in pairs(H.tags) do if g.tag then pcall(G.nameTagRemove, g.tag) end end; H.tags = {} end

-- ---------------------------------------------------------------- 每拍
local function keepIn()      -- 掉到地图下面：放回场上
    local run, a = H.run, S.me()
    local l = a and locOf(a)
    if l and l.Z < S.C.z - 1200.0 then out("舞狮对决：我掉到地图下面，放回场上"); run.placed = nil; stand(S.C.x + R.RADIUS + 300, S.C.y, 180.0) end
end
local function poleStep(tn)      -- 木桩跟着阶段立 / 收；脚下哪根告诉别人
    local run = H.run
    local want = run.phase == "up" or run.phase == "set" or run.phase == "fight"
    if want and run.built ~= run.round then
        if not S.gone() then S.sink() elseif S.build(run.list) then run.built = run.round end      -- 上一套还没拆完先等
    elseif not want and run.wonAt and tn - run.wonAt >= R.GLOAT then S.sink() end
    S.step(tn)
    local taken = {}
    for pid, m in pairs(run.men) do if pid ~= myPid() and m.up and m.at then taken[m.at] = true end end
    S.occupy(taken)
    local m = me()
    if mine() and m and m.up and m.on then
        local id = S.standingOn()
        if id and id ~= m.at then m.at = id; send("P", tostring(id)) end
    end
end
function H.step(tn)
    if rule().st ~= "fight" and rule().st ~= "cd" then return end
    if not H.run or H.run.mid ~= rule().mid then newRun() end
    if rule().st ~= "fight" then return end
    local run = H.run
    if run.phase == "fight" and mine() and H.loaded() then H.shotStep() end      -- 这两样要跟手，每次都看
    S.balls(tn, actorOf)
    H.tagStep(tn)
    if tn - (run.stepAt or -1e9) < H.STEP_SEC and tn >= (run.stepAt or 0) then return end
    run.stepAt = tn
    local host = isHost()
    if host and not part(myPid()) then      -- 观众不接房
        out("!! 舞狮对决：观众成了房主，这场直接结束")
        if mp.finishMatch then mp.finishMatch("观众不接房") end
        return
    end
    if host and not run.host then      -- 我接任房主：接着最后一包跑
        run.host, run.sentAt, run.serial = true, -1e9, run.seen + 100
        for _, pid in ipairs(crew()) do if run.men[pid] then run.arrived[pid] = true end end
        out("舞狮对决：我接任房主，从第 %d 回合（%s）接着打", run.round, run.phase)
    elseif not host then run.host = false end
    if not mine() then watchStep(tn) end
    if H.here() then
        local play, m = mine(), me()
        if play then
            if not run.arrived[myPid()] then run.arrived[myPid()] = true end
            if not host and not m and tn - (run.askAt or -1e9) >= 2.0 then run.askAt = tn; send("A", "1") end
        end
        if run.phase ~= "load" then poleStep(tn) end
        if play and m then
            if run.phase == "up" then climbStep(tn) end
            if m.up and (run.phase == "set" or run.phase == "fight") then
                if run.phase == "fight" then hitStep(tn) end
                if tn - (run.lockAt or -1e9) >= 1.0 then run.lockAt = tn; local f = foes()[1]; if f then S.lock(f.a) end end
            end
        end
        if play and m and H.loaded() then barStep(tn) end
        local mates = {}
        for pid, x in pairs(run.men) do if pid ~= myPid() and x.up and x.on then mates[#mates + 1] = pid end end
        S.mates(tn, mates, actorOf)
        if play then keepIn() end
        if play and rule().my == 1 and mp.reviveSelf then mp.reviveSelf(1.0, "舞狮对决不会倒下") end
    end
    H.poseStep(tn)
    if host then
        hostStep(tn)
        if H.run then sync(false) end
    end
end

-- ---------------------------------------------------------------- 多人模块问的
function H.teamMode() return "none" end
function H.minPlayers() return 2 end
function H.capacity() return R.MEN end
function H.canStart(parts)
    local V = ROY.SAVE
    if not V then return false, T("里武林存档模块未载入", "HIDDEN WULIN SAVE MODULE MISSING") end
    local h = ROY.leavingHint and ROY.leavingHint()
    if h then return false, h end
    if V.busy or V.post or V.lwait or V.inRoyale() then return false, T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN") end
    if type(parts) == "table" then
        local n = 0
        for _ in pairs(parts) do n = n + 1 end
        if n > 0 and not parts[myPid()] then return false, T("房主须参战", "THE HOST HAS TO PLAY") end
        if n < H.minPlayers() then return false, string.format(T("需 %d 人方可开局", "NEEDS %d PLAYERS"), H.minPlayers()) end
    end
    return true
end
function H.onFight() if not H.run or H.run.mid ~= rule().mid then newRun() end end
function H.onSurrender()
    local run, m = H.run, me()
    if not run then return end
    if m then m.up, m.bal = false, 0 end
    run.out[myPid()] = true
    send("O", "1")
    if S.onPole() then S.drop() end
    H.poseStep(now(), "free")
    out("舞狮对决：我退出了")
    if isHost() then sync(true) end
end
function H.downHold() return true end      -- 真倒了（掉下去之类）：下一拍原地站起来
function H.onStop(why)
    if not H.run then return end
    if S.onPole() then S.drop() end
    if mine() then S.unlock() end
    H.poseStep(now(), "free")
    H.tagsOff()
    S.sink()
    H.run, H.stale = nil, true
    out("舞狮对决：收尾（%s）", tostring(why))
end
function H.onMapLoad()      -- 换了世界：旧世界里的东西只扔记录；输入游戏自己重新来
    S.forget()
    H.tags = {}
    if H.run then H.run.built, H.run.placed, H.run.scene, H.run.sceneAt = nil, nil, nil, nil end
    pose.ctx, pose.still, pose.stripAt = nil, false, nil
end
function H.uiWant() return mine() and rule().my ~= 2 end
function H.fighting() local run, m = H.run, me(); return run ~= nil and run.phase == "fight" and m ~= nil and m.up == true end
function H.travelF1() return false end
function H.holdTravel() return H.active() end

-- ---------------------------------------------------------------- 屏幕
local GOLD, WHITE, RED, GREEN, GRAY = { R = 255, G = 206, B = 120, A = 255 }, { R = 240, G = 236, B = 228, A = 255 }, { R = 255, G = 96, B = 96, A = 255 },
    { R = 110, G = 230, B = 140, A = 255 }, { R = 170, G = 166, B = 158, A = 255 }
function H.hudRows(tn)
    local rows, run = {}, H.run
    local function side(c, col, size) rows[#rows + 1] = { c = c, col = col or WHITE, size = size or 0.75, nolog = true } end
    local function mid(c, col, size) rows[#rows + 1] = { c = c, col = col or WHITE, size = size or 0.8, center = true, nolog = true } end
    if not run then return rows end
    if run.phase == "load" then
        mid(not mine() and T("等待玩家入场…", "WAITING FOR THE PLAYERS...") or H.loaded() and T("等待其他玩家入场…", "WAITING FOR THE OTHERS...") or T("正在切换至临时存档…", "SWITCHING TO THE TEMPORARY SAVE..."), WHITE, 0.8)
        return rows
    end
    local m, t = mine() and me() or nil, left()
    side(string.format(T("第 %d 回合 · 先胜 %d", "ROUND %d · FIRST TO %d"), run.round, run.need), GOLD, 0.9)
    if run.phase == "fight" then side(run.sudden and T("决胜 · 一击落桩", "SUDDEN DEATH") or fmt(t), (run.sudden or t <= 10) and RED or WHITE, 0.9) end
    if run.phase == "fight" or run.phase == "set" then
        local ids = {}
        for pid in pairs(run.men) do ids[#ids + 1] = pid end
        table.sort(ids, function(a, b) if (a == myPid()) ~= (b == myPid()) then return a == myPid() end; return a < b end)
        for _, pid in ipairs(ids) do
            local x = run.men[pid]
            local mineRow = m and pid == myPid()
            side((mineRow and T("你", "YOU") or nameOf(pid)) .. "  " .. (x.up and string.format(T("平衡 %d / %d", "BALANCE %d / %d"), x.bal, run.full) .. (R.last(x.bal, run.sudden) and string.format(T(" · 火球 +%d", " · FIRE +%d"), R.LAST_ADD) or "") .. (H.safeLeft(x, tn or now()) > 0 and T(" · 保护中", " · PROTECTED") or "") or T("已落桩", "OFF")),
                not x.up and GRAY or x.bal <= 1 and RED or mineRow and GREEN or WHITE, 0.8)
        end
    end
    if not m then
        side(mine() and T("下一回合参战", "YOU JOIN NEXT ROUND") or run.scene and T("观战中", "SPECTATING") or (run.watchN or 0) < H.WATCH_TRIES and T("观战：等待前往场地", "SPECTATING: WAITING TO GO TO THE ARENA")
            or T("观战：未能前往场地", "SPECTATING: COULD NOT GET TO THE ARENA"), GRAY, 0.7)
    elseif run.phase == "fight" and m.up then
        local safe = H.safeLeft(m, tn or now())
        if safe > 0 then mid(string.format(T("保护中 %d", "PROTECTED %d"), math.ceil(safe)), BLUE, 1.0); mid(T("出手即解除", "ENDS WHEN YOU ATTACK"), WHITE, 0.7) end
        if S.big() then side(T("采青 · 下一口为大火球", "GREENS · BIG FIREBALL NEXT"), GREEN, 0.75) end
        if S.cooling() then mid(T("狮头过热", "OVERHEATED"), RED, 0.85) end
    end
    if run.phase == "up" then mid(T("上桩", "GET ON THE POLES"), WHITE, 0.95)
    elseif run.phase == "set" then mid(tostring(math.max(1, math.ceil(t))), GOLD, 1.4)
    elseif run.phase == "res" then
        mid((run.won or 0) < 1 and T("平局 · 本回合重来", "DRAW · ROUND REPLAYED") or run.won == myPid() and T("本回合获胜", "ROUND WON") or string.format(T("%s 获胜", "%s WINS THE ROUND"), nameOf(run.won)), GOLD, 1.1)
        mid(string.format(T("%d 秒后下一回合", "NEXT ROUND IN %d s"), math.ceil(t)), WHITE, 0.75)
    elseif run.phase == "over" then
        local w = R.champion(run.men, run.need) or run.won
        if not w or w < 1 then mid(T("人数不足，本场结束", "NOT ENOUGH PLAYERS"), GOLD, 1.0)
        elseif m then mid(w == myPid() and T("胜利", "VICTORY") or T("落败", "DEFEAT"), w == myPid() and GOLD or RED, 1.2)
        else mid(string.format(T("%s 获胜", "%s WINS"), nameOf(w)), GOLD, 1.1) end
    end
    return rows
end
function H.rosterRows()      -- 右下名单：胜场
    local run = H.run
    if not run or run.phase == "load" then return nil end
    local rows = { { c = T("胜场", "WINS"), col = GOLD, size = 0.7 } }
    for _, x in ipairs(R.ranking(run.men)) do
        local gone = run.out[x.pid] or not present(x.pid)
        rows[#rows + 1] = { c = string.format("%s  %s", nameOf(x.pid), gone and T("已退出", "LEFT") or x.wins .. " / " .. run.need), col = gone and GRAY or x.pid == myPid() and GREEN or WHITE, size = 0.65 }
    end
    return rows
end

-- ---------------------------------------------------------------- 面板
local function cycle(list, v) for i, x in ipairs(list) do if x == v then return list[i % #list + 1] end end; return list[1] end
function H.panel(items, T_, brief)
    T_ = T_ or T
    local c, idle = H.cfg, (rule().st or "idle") == "idle"
    local function row(label, act) items[#items + 1] = { label = label, act = idle and act or nil } end
    row(string.format(T_("先胜：< %d 回合 >", "FIRST TO: < %d >"), c.win), function() c.win = cycle(R.WINS, c.win) end)
    row(string.format(T_("平衡：< %d >", "BALANCE: < %d >"), c.bal), function() c.bal = cycle(R.BALS, c.bal) end)
    row(string.format(T_("回合时限：< %d 秒 >", "ROUND TIME: < %d s >"), c.limit), function() c.limit = cycle(R.LIMITS, c.limit) end)
    if not brief and H.openRules then items[#items + 1] = { label = T_("规则说明…", "RULES..."), act = H.openRules } end
end
function H.tools(items, T_, mode)
    if mode == "lion" and H.openRules then items[#items + 1] = { label = (T_ or T)("舞狮对决规则说明…", "LION DUEL RULES..."), act = H.openRules } end
end
function H.rulesItems(items)
    local function row(zh, en) items[#items + 1] = { label = T(zh, en) } end
    row(string.format("2–%d 人 · 戴狮头立于木桩，互喷火球", R.MEN), string.format("2-%d PLAYERS · LION HEADS ON, FIREBALLS FROM THE POLES", R.MEN))
    row("最后留在桩上者赢得本回合", "LAST ONE ON THE POLES WINS THE ROUND")
    row("攻击键：喷火；方向键：换桩；跳 / 闪避键：翻越", "ATTACK: FIREBALL · MOVE: NEXT POLE · JUMP OR DODGE: LEAP")
    row("杀气条即平衡：中一口火少一格，打空即落桩", "THE SHACHI BAR IS YOUR BALANCE: 1 NOTCH PER HIT, EMPTY = YOU FALL")
    row(string.format("中火后受保护 %d 秒，不扣平衡；自己喷火即解除", R.HIT_GAP), string.format("PROTECTED FOR %d s AFTER A HIT; ENDS WHEN YOU ATTACK", R.HIT_GAP))
    row(string.format("采青后下一口为大火球，平衡 -%d", R.HIT_BIG), string.format("GRAB THE GREENS: NEXT SHOT IS BIG, -%d BALANCE", R.HIT_BIG))
    row(string.format("绝境：自己只剩 %d 格时，火球多扣 %d 格", R.LAST, R.LAST_ADD), string.format("LAST STAND: AT %d NOTCH, YOUR FIREBALLS COST %d MORE", R.LAST, R.LAST_ADD))
    row("连续喷火会过热，须等狮头冷却", "RAPID FIRE OVERHEATS THE LION HEAD")
    row("翻越途中可躲开火球", "LEAPING CAN DODGE FIREBALLS")
    row(string.format("超过回合时限进入决胜：中一口火即落桩，%d 秒未分胜负则重来", R.SUDDEN_SEC), string.format("TIME UP: ONE HIT ENDS IT; REPLAYED AFTER %d s", R.SUDDEN_SEC))
    row("同时落桩为平局，本回合重来", "FALLING TOGETHER IS A DRAW; THE ROUND IS REPLAYED")
    row("兵器、等级、饰品均不影响火球", "WEAPONS, LEVEL AND ACCESSORIES DON'T MATTER")
end
local function oneOf(key, list) return { key, get = function() return H.cfg[key] end, set = function(v) for _, x in ipairs(list) do if tostring(x) == v then H.cfg[key] = x end end end } end
H.hooks = {
    noReady = function() if ROY.SAVE and ROY.SAVE.blocked then return ROY.SAVE.blocked() end end,      -- §561 六十六天存档
    roomCfg = { oneOf("win", R.WINS), oneOf("bal", R.BALS), oneOf("limit", R.LIMITS) },      -- 换房主时沿用
    -- 伤害只用来触发受击，平衡由这里自己算：倍率压到最低，标准数值 / 武器平衡 / 硬直 / 冷却全关
    forceFlags = { std = false, bal = false, med = true, stg = false, sycd = false, ctr = true, npos = true, gcd = false, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 10, ab = false },
    forceRes = { acc = 0, accn = 6, accban = "-", dif = 0 },
    noRes = true,
    rulesShow = function() return { pvp = false } end,
}
return H
end
