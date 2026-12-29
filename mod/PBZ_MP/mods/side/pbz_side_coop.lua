-- pbz_side_coop.lua —— 横版的双人合作：多人房的扩展玩法 "side"（docs/SIDE_SCROLL.md「第四版」）
-- 流程：全员准备 → 开打 → 各自切到横版的临时存档 → 房主选的那一关 → 打完走出口去下一关 → 房主按 F1 结束 → 切回自己的存档
-- 房主说了算：第几关、哪个场景、第几波、剩几条命，每秒发一次全部状态（S），变了马上发；队友照着走（SD.follow），丢一包下一包补上
-- 怪用登楼那一份同步（pbz_tower_mobs）：房主跑真怪，队友摆替身，各报各打的
-- 掉落各拿各的、存进各自的横版存档；命数、英雄帖共用；走出口要两个人都到，走哪条听房主的
--
-- CO = require("pbz_side_coop")(ctx, mp, d)，d：ROY、TIER、mkMobs、R（登楼规则，只给怪物模块用）、LEVELS、CAM；构造完再 CO.bind(SD, P)
return function(ctx, mp, d)
local G, T, now = ctx.G, ctx.T, ctx.now
local out, ROY, LV = ctx.out or function() end, d.ROY, d.LEVELS
local SD, P
local function rule() return mp.rule or {} end
local function myPid() return (mp.myPid and mp.myPid()) or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function hostPid() return (mp.hostPid and mp.hostPid()) or 1 end
local function nameOf(pid) return (mp.nameOf and mp.nameOf(pid)) or (tostring(pid) .. "号") end
local function say(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end
local function valid(a) return a ~= nil and G.valid(a) end
local function p1() local a = G.getP1(); return valid(a) and a or nil end
local function loc(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end

local CO = {
    STEP_SEC = 0.05, HITCH_SEC = 0.35, CALM_SEC = 1.0, SYNC_SEC = 1.0, LEAVE_SEC = 1.5, ENTER_TRIES = 8, ENTER_SEC = 60.0,
    HERE_MAX = 25.0,           -- 新场景里最多等队友多久才开打
    DOWN_SEC = 2.5,            -- 倒下多久后站起来
    WAY_GAP = 250.0,           -- 队友离出口这么近就算到了（他的位置晚一点才传到）
    OVER_SEC = 15.0,           -- 后面没有路了：多久自动结束
    cfg = { lv = "xigu", hard = 2 },      -- 房主选的：从哪一关开始、难度第几档
    title = { "横版过关", "SIDE-SCROLLER" }, label = { "横版过关", "SIDE-SCROLLER" },
    lives = 1, tl = 7 * 86400,
    flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true, noRank = true, noAi = true, noField = true, solo = true, readyCheck = true, midJoin = true, rejoin = true },      -- 掉线重进接着打；一个人先开的局，朋友也能中途进来
}
local N = { tour = { path = {}, letters = {}, to = {} }, seq = 0, lvSeq = 0, wave = 0 }      -- 横版那边看到的联机口（SD.net）
CO.N = N
local run = nil                -- { mid, serial, sentAt, seen, st, mates = { [pid] = { seq, lvSeq, at } }, out = {}, host }

-- ---------------------------------------------------------------- 谁在
function CO.active() local r = rule(); return r.mode == "side" and (r.st == "cd" or r.st == "fight" or r.st == "end") end
local function part(pid) return rule().parts ~= nil and rule().parts[pid] ~= nil end
local function mine() return part(myPid()) and not (mp.watchOnly and mp.watchOnly(myPid())) end
local function present(pid)
    if pid == myPid() then return true end
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if tonumber(m.pid) == pid then return true end end
    return false
end
local function crew()
    local t = {}
    for pid in pairs(rule().parts or {}) do if present(pid) and not (run and run.out[pid]) then t[#t + 1] = pid end end
    table.sort(t)
    return t
end
local function others() for _, pid in ipairs(crew()) do if pid ~= myPid() then return true end end return false end
local function mates() local t = {}; for _, pid in ipairs(crew()) do if pid ~= myPid() then t[#t + 1] = pid end end return t end
local function actor(pid) local a = mp.actorOf and mp.actorOf(pid); return valid(a) and a or nil end
local function state(pid) if pid == myPid() then return tonumber(rule().my) or 0 end return mp.pstOf and tonumber(mp.pstOf(pid)) or 0 end

local function send(op, data)
    if not others() or not ctx.relSend then return false end
    local ep = rule().modeEpoch
    if type(ep) ~= "string" or not ep:match("^[A-Za-z0-9_]+$") then return false end
    local s = "@duel:sd|1|" .. ep .. "|" .. tostring(rule().mid or 0) .. "|" .. op .. "|" .. data
    if #s > 1024 then return false end
    ctx.relSend("chat", s)
    return true
end

-- ---------------------------------------------------------------- 怪
local A
local MOBS
MOBS = d.mkMobs({
    G = G, R = d.R, out = out, now = now, engine = function() return ROY.engineOf() end,
    recName = function(r) return r.en and T(r.name, r.en) or ROY.dispName and ROY.dispName(r.name) or r.name end,
    isHost = isHost, myPid = myPid, others = others, send = send, isSendFrame = mp.isSendFrame,
    poseKey = function() return tostring(rule().mid or 0) end,
    members = mates, actorOf = actor, pidOf = function(a) return mp.pidOf and mp.pidOf(a) or nil end,
    targets = function()
        local t = {}
        for _, pid in ipairs(crew()) do
            local a = state(pid) == 0 and (pid == myPid() and p1() or actor(pid)) or nil
            if valid(a) then t[#t + 1] = { pid = pid, a = a } end
        end
        return t
    end,
    npcs = function() return {} end,      -- 地图自带的怪由横版自己清（sweep）
    bossLv1 = d.TIER.bossLv1, weaponMult = function() return 1 end,
    spot = function(q, boss, tries)
        if q.px then q.hx, q.hy = q.px, q.py end      -- 空壳重刷时登楼那边会清掉 px，自己记一份
        local x, y, z = q.hx or q.sx or A.x, q.hy or q.sy or A.y, q.pz or A.z
        local f = q.after and not q.px and MOBS.defs[q.after]
        if f and SD and SD.state() then      -- 二阶段：一阶段倒下的地方
            local x2, y2, z2 = SD.place(f.px or f.sx or x, f.py or f.sy or y, tries ~= 0 and tries or nil, q.q and q.q.off)
            return x2, y2, z2 or z
        end
        if (tries or 0) > 0 and SD and SD.state() then local x2, y2, z2 = SD.place(x, y, tries); x, y, z = x2, y2, z2 or z end      -- 上次没刷好：挪开、抬高
        return x, y, z
    end,
    onPlaced = function(q) if d.TT.stripLoot then d.TT.stripLoot(q.a) end end,
    onDie = function(q) if SD then SD.mobDead(q) end end,
})
A = MOBS.ARENA
MOBS.mul, MOBS.SPAWN_GAP, MOBS.HOME_R = 0.5, 0.3, 750.0
MOBS.STRAY_R, MOBS.STRAY_NEAR, MOBS.OUT_R, MOBS.OUT_Z = 3000.0, 1200.0, 1e9, 1e9      -- 出不出界由横版的限位管
CO.MOBS = MOBS
local liveList = {}
function N.live()
    for i = #liveList, 1, -1 do liveList[i] = nil end
    for _, q in ipairs(MOBS.defs) do if q.state == "live" and q.a then liveList[#liveList + 1] = q end end
    return liveList
end
function N.left() return MOBS.left() end
function N.clear(why) MOBS.clear(why) end
function N.host() return isHost() end
function N.duo()      -- 这一波按不按双人刷：房主定，队友照他的
    if isHost() then N.isDuo = #crew() >= 2 end
    return N.isDuo == true
end
function N.begin(list, level)
    if isHost() then N.wave = N.wave + 1 elseif run and run.st then N.wave = run.st.wave end
    local n, x, y, z, plan = #list, 0, 0, 0, {}
    for i, q in ipairs(list) do
        x, y, z = x + q.x / n, y + q.y / n, z + q.z / n
        plan[i] = { rec = q.rec, kind = q.kind == "boss" and "boss" or q.ex.elite and "elite" or "mob", hp = q.ex.hp or 1, q = q.ex, px = not q.ex.after and q.x or nil, py = q.y, after = q.ex.after, clear = q.ex.clear }
    end
    if n == 0 then return end
    A.x, A.y, A.z = x, y, z
    MOBS.begin({ floor = N.wave, level = level, list = plan }, 0.5, SD.DUO.ALIVE)
    for i, q in ipairs(list) do MOBS.defs[i].pz = q.z end
end

-- ---------------------------------------------------------------- 队友在哪
local function matePos()      -- 最近收到的队友位置（还在打、没掉队的）
    for _, pid in ipairs(mates()) do
        local a = actor(pid)
        local l = a and loc(a)
        if l and state(pid) == 0 then return l, pid end
    end
end
local function here(pid) local m = run and run.mates[pid]; local S = SD.state(); return m ~= nil and S ~= nil and m.seq == S.seq end      -- 他也到这个场景了
function N.allHere()
    for _, pid in ipairs(mates()) do if not here(pid) then return false end end
    return true
end
function N.near(r)
    if not others() then return true end
    local l, me = matePos(), p1() and loc(p1())
    return N.allHere() and l ~= nil and me ~= nil and (l.X - me.X) ^ 2 + (l.Y - me.Y) ^ 2 < r * r
end
function N.lead(s)      -- 走在前面那个人的位置；人没到齐 = nil
    local S = SD.state()
    if not others() then return s end
    if not N.allHere() then
        N.waitAt = N.waitAt or now()
        if now() - N.waitAt < CO.HERE_MAX then return nil end
        return s
    end
    N.waitAt = nil
    local l = matePos()
    return l and math.max(s, (d.CAM.toLane(S.L, l))) or s
end
-- 出口：两个人都到、有人往右推才走；走哪条先听房主的
function N.way(mineHere, i, hint)
    if not isHost() then
        if i and now() - (N.askAt or -1e9) >= 0.4 then
            N.askAt = now()
            send("E", string.format("%d,%d,%d", SD.state().seq or 0, i, math.floor(now() * 10)))
            local l = matePos()
            if not l or SD.exitGap(l) > CO.WAY_GAP then hint() end
        end
        return nil
    end
    if not others() then return i end
    local l = matePos()
    local mateHere = N.allHere() and l ~= nil and SD.exitGap(l) <= CO.WAY_GAP
    if not (mineHere and mateHere) then if i then hint() end return nil end
    if i then return i end
    return N.wish and N.wish.seq == SD.state().seq and now() - N.wish.at < 1.0 and N.wish.i or nil
end

-- ---------------------------------------------------------------- 收发
local function keys(t) local r = {}; for k in pairs(t) do r[#r + 1] = tostring(k) end table.sort(r); return table.concat(r, ",") end
function N.sync(force)
    if not run or not isHost() or not SD then return end
    local tn = now()
    if not force and tn - run.sentAt < CO.SYNC_SEC then return end
    run.sentAt, run.serial = tn, run.serial + 1
    local S = SD.state()
    local ph, k = SD.phase()
    if S then
        send("S", string.format("%d,%d,%s,%d,%d,%s,%d,%d,%s,%d,%d,%d,%d,%d,%d|%s|%s|%s", run.serial, N.lvSeq, N.lv or CO.cfg.lv, CO.cfg.hard, S.seq or 0, (S.trans and S.trans.sc or S.sc or {}).id or "-", S.tagAgain and 1 or 0, S.tagBack and 1 or 0,
            ph, k, S.lives or 3, S.downs or 0, S.cont or 0, N.wave, N.isDuo and 1 or 0, ph == "f" and MOBS.deadMask() or "", keys(N.tour.letters), keys(run.out)))
    else send("S", string.format("%d,%d,%s,%d,0,-,0,0,t,0,3,0,0,%d,%d||%s|%s", run.serial, N.lvSeq, N.lv or CO.cfg.lv, CO.cfg.hard, N.wave, N.isDuo and 1 or 0, keys(N.tour.letters), keys(run.out))) end
end
function N.tell(op, data) if op == "L" and isHost() then N.sync(true) end send(op, data .. "," .. math.floor(now() * 10)) end
function N.level(id)      -- 房主：两个人一起去下一关
    if not (LV[id] and LV[id].scenes) then return end
    N.lvSeq, N.lv = N.lvSeq + 1, id
    N.sync(true)
    out("横版联机：去 %s（第 %d 关）", LV[id].name, N.lvSeq)
    SD.play(id)
end
local function onState(from, data)
    if from ~= hostPid() or isHost() then return end
    local head, mask, lets, outs = data:match("^([^|]+)|([01]*)|([%w_,]*)|([%d,]*)$")
    if not head then return end
    local v = {}
    for x in (head .. ","):gmatch("([^,]*),") do v[#v + 1] = x end
    local n = function(i) return tonumber(v[i]) or 0 end
    if #v < 15 or not (LV[v[3]] and LV[v[3]].scenes) or run.hostFrom == from and n(1) <= (run.seen or 0) then return end
    run.hostFrom, run.seen = from, n(1)
    run.st = { lvSeq = n(2), lv = v[3], hard = n(4), seq = n(5), sc = v[6], again = n(7) == 1, back = n(8) == 1, ph = v[9], stage = n(10), lives = n(11), downs = n(12), cont = n(13), wave = n(14), mask = mask, at = now() }
    N.isDuo = n(15) == 1
    CO.useHard(run.st.hard)
    for x in lets:gmatch("[%w_]+") do if LV[x] then N.tour.letters[x] = true end end
    for x in outs:gmatch("%d+") do run.out[tonumber(x)] = true end
end
function CO.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local from, pay = body:match("^@duel@(%d+):(sd|.*)$")
    if not pay then return false end
    local ep, mid, op, data = pay:match("^sd|1|([%w_]+)|(%d+)|(%a)|(.*)$")
    from = tonumber(from)
    if not ep or #pay > 1000 or ep ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or from == myPid() or not CO.active() or not part(from) then return true end
    CO.ensure()
    local host = from == hostPid()
    if op == "S" then onState(from, data)
    elseif op == "M" and host then MOBS.onState(data)
    elseif op == "N" and host then MOBS.onName(data)
    elseif op == "X" then MOBS.onHit(from, data)
    elseif op == "H" then local f, off = data:match("^(%d+),%d+(,?0?)$"); if f then MOBS.onHead(from, tonumber(f), off == ",0") end
    elseif op == "J" then MOBS.onFire(from, tonumber(data:match("^(%d+),%d+$")))
    elseif op == "Q" then MOBS.onPoles(from, data, host)
    elseif op == "F" and host then MOBS.onFeet(data)
    elseif op == "D" and host then
        local f, id, who = data:match("^(%d+),(%d+),(%d+)$")
        if f then MOBS.onDead(tonumber(f), tonumber(id), tonumber(who)) end
    elseif op == "D" and isHost() then      -- 队友推小路的口子
        local sc, i = data:match("^(%w+)%.(%d+),")
        local S = SD.state()
        if sc and S and S.sc and S.sc.id == sc and N.near(SD.DOOR_NEAR) then SD.enterDoor(tonumber(i)) end
    elseif op == "A" then
        local a, b = data:match("^(%d+),(%d+)")
        if a then run.mates[from] = { lvSeq = tonumber(a), seq = tonumber(b), at = now() } end
    elseif op == "E" and isHost() then
        local q, i = data:match("^(%d+),([12]),")
        if q then N.wish = { seq = tonumber(q), i = tonumber(i), at = now() } end
    elseif op == "C" then SD.openChest(data:match("^([%w_%.]+),"))
    elseif op == "L" then SD.letter(data:match("^([%w_]+),"))
    elseif op == "W" then if isHost() then SD.teamDown(nameOf(from)) end
    elseif op == "O" then run.out[from] = true; if isHost() then N.sync(true) end end
    return true
end

-- ---------------------------------------------------------------- 一局
function CO.useHard(i) local h = SD.HARDS[i]; if h then SD.hard = h[1] end end
function CO.ensure()
    if run and run.mid == rule().mid and run.ep == rule().epochBase then return end
    if SD.soloOn() then SD.leaveSolo("双人开局") end      -- 先收掉单人那局，再挂联机口
    run = { mid = rule().mid, ep = rule().epochBase, serial = 0, sentAt = -1e9, mates = {}, out = {}, host = isHost() }
    N.tour, N.seq, N.lvSeq, N.wave, N.lv, N.wish, N.waitAt = { path = {}, letters = {}, to = {} }, 0, 1, 0, isHost() and CO.cfg.lv or nil, nil, nil
    N.mySeq, SD.net = isHost() and 1 or 0, N
    CO.hard0 = CO.hard0 or SD.hard      -- 单人自己选的难度，结束后还原
    if isHost() then CO.useHard(CO.cfg.hard) end
    out("横版联机：开局（局号 %s，%d 人）%s", tostring(rule().mid), #crew(), isHost() and "，从 " .. LV[CO.cfg.lv].name .. " 开始" or "")
end
function CO.onFight() CO.ensure() end
function CO.onStop(why)
    if not run then return end
    if SD.state() then SD.stop("联机结束") end
    MOBS.stop()
    run, SD.net, SD.pending = nil, nil, nil
    if CO.hard0 then SD.hard, CO.hard0 = CO.hard0, nil end
    out("横版联机：收尾（%s）", tostring(why))
end
function CO.onMapLoad() MOBS.forget() end
local function inSide() return SD.char == true and d.TT.ready() end
function CO.tick()      -- 1 秒一次：进 / 出临时存档
    local S = ROY.SAVE
    if not (S and SD) then return end
    if SD.soloOn() and (SD.quit or mp.soloDue and mp.soloDue()) then SD.leaveSolo("对局开始"); return end      -- 12-28 单人横版让位；切完那个玩法自己接着进场
    local st = rule().st
    if CO.active() and (st == "cd" or st == "fight") then
        CO.ensure()
        CO.idleAt = nil
        if not mine() or rule().my == 2 then return end
        if CO.enterMid ~= run.mid then CO.enterMid, CO.enterN, CO.enterAt, CO.gaveUp = run.mid, 0, now(), nil end
        local lv = isHost() and N.lv or run.st and run.st.lv
        if not lv or d.TT.trial() or S.inRoyale() or S.busy or S.post or S.lwait or SD.pending and d.TT.trial() or mp.traveling and mp.traveling() then return end
        local no, noSub
        if S.blocked then no, noSub = S.blocked() end
        if no or CO.enterN >= CO.ENTER_TRIES and now() - CO.enterAt >= CO.ENTER_SEC then
            if not CO.gaveUp and st == "fight" then
                CO.gaveUp = true
                out("!! 横版联机：没切到临时存档（试了 %d 次），这局不打了", CO.enterN)
                say(no or T("未能切换至临时存档，本局取消", "COULD NOT SWITCH TO THE TEMPORARY SAVE"), noSub or T("原进度未受影响", "Your progress is untouched"), 6.0)
                if mp.setSelfOut then mp.setSelfOut("切不了存档") end
                CO.onSurrender()
            end
            return
        end
        CO.enterN = CO.enterN + 1
        if not isHost() then N.mySeq = run.st.lvSeq end
        SD.pending, SD.char = nil, nil
        SD.play(lv)
        return
    end
    -- 这局结束了，人还在横版的临时存档里：切回自己的
    if CO.enterMid and d.TT.trial() and S.inRoyale() and not S.busy then
        CO.idleAt = CO.idleAt or now()
        local ui = ROY.uiBusy and ROY.uiBusy()
        if now() - CO.idleAt >= CO.LEAVE_SEC and (not ui or now() - CO.idleAt >= 60) then CO.idleAt, CO.enterMid = nil, nil; d.TT.leave() end
    else
        CO.idleAt = nil
        if CO.enterMid and not S.inRoyale() and not S.busy then CO.enterMid = nil end
    end
end
-- 房主：有人中途进来 / 掉线回来（编号可能还是原来那个）。他没收过动作名，上次报到也不算数
local function welcome()
    local old = run.have
    run.have = {}
    for pid in pairs(rule().parts or {}) do
        if pid ~= myPid() and present(pid) then
            run.have[pid] = true
            if old and not old[pid] then
                run.mates[pid], run.out[pid] = nil, nil
                MOBS.renames()
                N.sync(true)
                say(string.format(T("%s 已加入", "%s HAS JOINED"), nameOf(pid)), "", 3.0)
                out("横版联机：%s 中途进来", nameOf(pid))
            end
        end
    end
end
function CO.step(tn)
    if rule().st ~= "fight" and rule().st ~= "cd" then return end
    CO.ensure()
    if rule().st ~= "fight" or tn - (run.stepAt or -1e9) < CO.STEP_SEC then return end
    if tn - (run.stepAt or -1e9) > CO.HITCH_SEC then run.calmAt = tn end      -- 刚读完图还在卡：先不报到，免得房主那边已经开打
    run.stepAt = tn
    local host = isHost()
    if host and not run.host then      -- 我接任房主：替身换成真怪，从现在这样接着打
        local st, S = run.st, SD.state()
        run.host, run.sentAt, run.serial = true, -1e9, (run.seen or 0) + 100
        if st then N.lvSeq, N.lv, N.seq, N.wave, CO.cfg.hard = st.lvSeq, st.lv, math.max(st.seq, S and S.seq or 0), st.wave, st.hard end
        MOBS.promote()
        out("横版联机：我接任房主")
    elseif not host then run.host = false end
    if host then welcome() end
    if not mine() then return end
    local S = SD.state()
    if not host and run.st then
        if inSide() and run.st.lvSeq ~= N.mySeq and not SD.pending then      -- 房主去下一关了
            N.mySeq = run.st.lvSeq
            SD.play(run.st.lv)
            return
        end
        if S and run.st.lvSeq == N.mySeq then
            SD.follow(run.st)
            if run.st.ph == "f" and run.st.mask ~= "" then MOBS.onMask(run.st.wave, run.st.mask)
            elseif run.st.ph ~= "f" and run.st.ph ~= "t" and run.st.wave == MOBS.floor and MOBS.left() > 0 then MOBS.onMask(MOBS.floor, string.rep("1", #MOBS.defs)) end      -- 房主说清完了，死讯丢了也照收
        end
    end
    if tn - (run.arriveAt or -1e9) >= (run.arriveSeq ~= (S and not S.trans and S.seq) and 0.2 or 1.5) and S and not S.trans and S.seq and (run.arriveSeq == S.seq or tn - (run.calmAt or tn) >= CO.CALM_SEC) then
        run.arriveAt, run.arriveSeq = tn, S.seq
        send("A", string.format("%d,%d,%d", N.mySeq or 0, S.seq, math.floor(tn * 10)))
    end
    -- 倒下的人过一会站起来（没命了就跟着整队重来）
    if rule().my == 1 and CO.downAt and tn - CO.downAt >= CO.DOWN_SEC and mp.reviveSelf and mp.reviveSelf(1.0, "横版复活") then CO.downAt = nil end
    if S and not S.trans then MOBS.step(tn) end
    if host then
        if #crew() == 0 then if mp.finishMatch then mp.finishMatch("都离开了") end return end
        if S and S.done and not S.world and tn - (run.doneAt or tn) >= CO.OVER_SEC then if mp.finishMatch then mp.finishMatch("打完了") end return end
        run.doneAt = S and S.done and (run.doneAt or tn) or nil
        N.sync(false)
    end
end

-- ---------------------------------------------------------------- 多人模块问的
function CO.teamMode() return "all" end
function CO.capacity()      -- 走了的人不占名额：换个朋友也能补进来
    local n = 2
    for pid in pairs(rule().parts or {}) do if not present(pid) then n = n + 1 end end
    return n
end
function CO.fixedSize() return 2 end
function CO.holdTravel() return CO.active() end
function CO.travelF1() return false end
function CO.fighting() return rule().st == "fight" and mine() and rule().my == 0 and SD ~= nil and SD.busyFight() end
function CO.uiWant() return mine() and rule().my ~= 2 and SD ~= nil and SD.busyFight() end
function CO.selfLock() return SD == nil or not SD.state() or SD.busyFight() or SD.state().trans ~= nil end      -- 没在打：撤掉锁血，能开游戏菜单换装
function CO.downHold()
    CO.downAt = now()
    out("横版联机：我倒下了")
    if isHost() then SD.teamDown(T("我", "me")) else send("W", tostring(math.floor(now() * 10))) end
    say(T("倒下", "DOWN"), T("即将复活", "Getting back up"), 2.0)
    return true
end
function CO.canStart(parts)
    local S = ROY.SAVE
    if not S then return false, T("里武林存档模块未载入", "HIDDEN WULIN SAVE MODULE MISSING") end
    local h = ROY.leavingHint and ROY.leavingHint()
    if h then return false, h end
    if S.busy or S.post or S.lwait or S.inRoyale() then return false, T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN") end
    if type(parts) == "table" and next(parts) ~= nil and not parts[myPid()] then return false, T("房主须亲自上场", "THE HOST HAS TO PLAY") end
    return true
end
function CO.onF1()
    local S = SD and SD.state()
    if rule().st ~= "fight" or not (S and S.done) then return false end
    if isHost() and mp.finishMatch then mp.finishMatch("房主结束") else say(T("由房主结束本局", "THE HOST ENDS THE RUN"), "", 2.0) end
    return true
end
function CO.noQuit() local S = SD and SD.state(); return CO.active() and S ~= nil and S.done == true end
function CO.onSurrender()
    if not run then return end
    run.out[myPid()] = true
    send("O", tostring(math.floor(now() * 10)))
    if SD.state() then SD.stop("放弃") end
    MOBS.clear("放弃")
    if isHost() then
        N.sync(true)
        if not others() and mp.finishMatch then mp.finishMatch("放弃") end
    end
end
local WHITE, GOLD = { R = 240, G = 236, B = 228, A = 255 }, { R = 255, G = 206, B = 120, A = 255 }
function CO.hudRows()
    local S, rows = SD and SD.state(), {}
    if not run then return rows end
    if not mine() then return rows end      -- 观战的
    if not S then rows[1] = { c = T("正在进入关卡", "ENTERING THE STAGE"), col = GOLD, size = 0.9, center = true, nolog = true }
    elseif S.done then rows[1] = { c = isHost() and T("F1 结束本局", "F1: END THE RUN") or T("等待房主", "WAITING FOR THE HOST"), col = WHITE, size = 0.75, nolog = true }
    elseif not S.trans and others() and not N.allHere() then rows[1] = { c = T("等待队友", "WAITING FOR YOUR TEAMMATE"), col = GOLD, size = 0.8, center = true, nolog = true } end
    return rows
end
local function open(id) return id == LV.ORDER[1] or P ~= nil and P.D.open[id] == true end
function CO.setLevel(id)
    if not (LV[id] and LV[id].scenes and open(id)) then return false end
    CO.cfg.lv = id
    out("横版联机：房主选 %s", LV[id].name)
    if mp.tagRefresh then pcall(mp.tagRefresh) end
    return true
end
function CO.canPick() return (mp.roomMode == nil or mp.roomMode() == "side") and mp.inMp and mp.inMp() == true and isHost() and (rule().st or "idle") == "idle" end
function CO.panel(items, T_)
    T_ = T_ or T
    local idle = (rule().st or "idle") == "idle"
    local lv = LV[CO.cfg.lv]
    items[#items + 1] = { label = T_("关卡：", "STAGE: ") .. T_(lv.name, lv.en) .. (idle and CO.openMap and "…" or ""), act = idle and CO.openMap or nil }
    local h = SD.HARDS[CO.cfg.hard]
    items[#items + 1] = { label = string.format(T_("难度：< %s >", "DIFFICULTY: < %s >"), T_(h[2], h[3])), act = idle and function() CO.cfg.hard = CO.cfg.hard % #SD.HARDS + 1; if mp.tagRefresh then pcall(mp.tagRefresh) end end or nil }
end
function CO.tools(items, T_, mode)
    if mode ~= "side" then return end
    T_ = T_ or T
    local S = SD and SD.state()
    if CO.active() and isHost() and S and not S.trans and not S.done then items[#items + 1] = { label = T_("重打本场景", "RETRY THIS AREA"), act = SD.entered(SD.again) } end
    if SD and P and not S and not CO.active() then items[#items + 1] = { label = SD.wipeLabel(T_), act = SD.wipeClick } end
end
function CO.bind(sd, save)
    SD, P = sd, save
    SD.onWipe = function() if not open(CO.cfg.lv) then CO.cfg.lv = LV.ORDER[1]; if mp.tagRefresh then pcall(mp.tagRefresh) end end end      -- 选着的关跟着重新锁上了
end
CO.hooks = {
    solo = function() return SD ~= nil and SD.soloOn() end,
    waitPlay = function(T_)
        if not (SD and CO.openSolo) then return nil end
        T_ = T_ or T
        if SD.soloOn() then return { label = T_("横版路线图", "Side-scroller map"), short = T_("路线图", "Map"), on = true, act = CO.openSolo } end
        return { label = T_("等人时玩横版过关", "Play the side-scroller"), short = T_("横版过关", "Scroller"), act = CO.openSolo }
    end,
    soloLeave = function(why) return SD ~= nil and SD.leaveSolo(why) end,
    noReady = function()
        if not CO.active() and d.TT.trial() and not SD.soloOn() then return T("请先返回自己的存档", "RETURN TO YOUR SAVE FIRST"), "" end
        if ROY.SAVE and ROY.SAVE.blocked then return ROY.SAVE.blocked() end
    end,
    roomCfg = {
        { "lv", get = function() return CO.cfg.lv end, set = function(v) if LV[v] and LV[v].scenes and LV[v].level then CO.cfg.lv = v end end },
        { "hard", get = function() return CO.cfg.hard end, set = function(v) v = tonumber(v); if SD and SD.HARDS[v or 0] then CO.cfg.hard = v end end },
    },
    poseWire = function() local l = MOBS.poseWire(); return l and ("mbv=1\nmb=" .. l .. "\n") or "mbv=1\n" end,
    poseRecv = function(from, pkt) MOBS.posePeer(from); if pkt.mb and from == hostPid() then MOBS.poseRecv(pkt.mb, from) end end,
    -- 打的是怪：和登楼一样，PvP 那套全关
    forceFlags = { std = false, bal = false, med = true, stg = false, sycd = false, ctr = true, npos = true, gcd = false, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 100, ab = false },
    forceRes = { acc = 0, accn = 6, accban = "-", dif = 0 },
    noRes = true,
    rulesShow = function() return { pvp = false } end,
    -- 开房页的快速按钮（12-28 用户「主要目的是让别人知道可以联机玩」）：单人 = 不开房，直接到路线图；双人 = 有人在等就进，没有就开一间
    quickEntries = function(T_)
        T_ = T_ or T
        local t = {}
        if CO.openSolo then t[1] = { key = "side_solo", title = T_("横版过关（单人）", "SIDE-SCROLLER (SOLO)"), match = function() return false end, hostAct = CO.openSolo, note = T_("打开路线图", "Route map") } end
        t[#t + 1] = { key = "side_duo", size = 2, title = T_("横版过关（双人）", "SIDE-SCROLLER (DUO)"), match = function(tg) return tg ~= nil and tg.m == "side" end,
                      open = function(tg) return (tonumber(tg and tg.n) or 1) < 2 end }
        return t
    end,
}
return CO
end
