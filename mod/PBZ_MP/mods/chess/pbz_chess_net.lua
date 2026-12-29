-- pbz_chess_net.lua —— 自走棋联机：多人房的扩展玩法 "chess"（docs/AUTOCHESS.md「联机」）
-- 1–4 人，房主定加几个电脑（0 = 只有真人互相打）。中途走的人：加了电脑的局由电脑接手；没加的算出局，只剩一人就直接赢（12-29 用户）。
-- 真人对真人看同一场：编号小的那台真打，另一台照着摆（pbz_chess_sync），断了就自己重打；打电脑、打影子的在自己画面里打。
-- 房主管回合：谁打谁、准备多久、各人还剩几条命（S，每秒一次、变了马上发）；阵容（B）、战果（E）、就绪（K）、到场（R）各发各的，人人都记，换了房主接着走。
-- N = require("pbz_chess_net")(ctx, mp, d)，d：{ C, B(记电脑个数), R, TT, ROY, T, clock, rnd, neutral(替身) }
return function(ctx, mp, d)
local C, R, TT, ROY, T, clock = d.C, d.R, d.TT, d.ROY, d.T, d.clock
local out, rnd = ctx.out or function() end, d.rnd or math.random
local N = {
    SYNC = 1.0, ARRIVE = 2.0, LOAD_MAX = 90.0,      -- 等人到场最多多久（从房主自己到场算起）
    FIGHT_MAX = 130.0, SHOW = 6.5, OVER = 30.0, LEAVE = 1.5, TRIES = 8, GONE = 3.0,      -- 没加电脑的局：不见了几秒算走了（弃权马上算）
    title = { "自走棋", "AUTO CHESS" }, label = { "自走棋", "AUTO CHESS" }, lives = 1, tl = 7 * 86400,
    flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true, noRank = true, noAi = true, noField = true, solo = true, readyCheck = true },
}
local run      -- { mid, ep, st = { serial, round, ph, till, seats, foes }, here = { [pid] }, ready / done / board = { [pid] = … }, out = { [pid] } }
local function rule() return mp.rule or {} end
local function me() return mp.myPid and mp.myPid() or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function hostPid() return mp.hostPid and mp.hostPid() or 1 end
local function nameOf(pid) return pid == me() and T("自己", "You") or C.plain(mp.nameOf and mp.nameOf(pid)) or tostring(pid) end
local function say(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end
function N.active() local r = rule(); return r.mode == "chess" and (r.st == "cd" or r.st == "fight" or r.st == "end") end
local function part(pid) return rule().parts ~= nil and rule().parts[pid] ~= nil end
local function mine() return part(me()) and not (mp.watchOnly and mp.watchOnly(me())) end
local function present(pid)
    if pid == me() then return true end
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if tonumber(m.pid) == pid then return true end end
    return false
end
local function here(pid) return present(pid) and not run.out[pid] end
local function crew()
    local t = {}
    for pid in pairs(rule().parts or {}) do if here(pid) then t[#t + 1] = pid end end
    table.sort(t)
    return t
end
local function send(op, data)
    local ep, any = rule().modeEpoch, false
    for pid in pairs(rule().parts or {}) do if pid ~= me() and present(pid) then any = true end end
    if not any or not ctx.relSend or type(ep) ~= "string" or not ep:match("^[A-Za-z0-9_]+$") then return end
    ctx.relSend("chat", "@duel:ch|1|" .. ep .. "|" .. tostring(rule().mid or 0) .. "|" .. op .. "|" .. data)
end

-- ---------------------------------------------------------------- 阵容 ↔ 文字："棋子.星级.格号,…"
function N.pack(b)
    local t = {}
    for c = 1, R.CELLS do local u = b[c]; if u then t[#t + 1] = u.id .. "." .. u.star .. "." .. c end end
    return table.concat(t, ",")
end
function N.unpack(s)
    local b, n = {}, 0
    for id, star, c in s:gmatch("(%a+)%.(%d)%.(%d+)") do
        star, c = tonumber(star), tonumber(c)
        if R.UNIT[id] and R.STAR[star] and c >= 1 and c <= R.CELLS and not b[c] and n < R.MAXPOP then b[c], n = { id = id, star = star }, n + 1 end
    end
    return b
end

-- ---------------------------------------------------------------- 座位
local function seatOf(pid) for i, s in ipairs(run.st.seats) do if s.pid == pid then return i end end end
local function human(s) return s.pid ~= nil end
local function freeBot()
    local used = {}
    for _, s in ipairs(run.st.seats) do if s.bot then used[s.bot] = true end end
    for i = 1, #R.BOTS do if not used[i] then return i end end
    return 1
end
local function botOf(i)      -- 种子 = 局号，每台机器算出来的电脑阵容一样
    run.bots[i] = run.bots[i] or { def = R.BOTS[i], i = i, key = tostring(run.ep) .. "/" .. tostring(run.mid) }
    return run.bots[i]
end
local function boardOf(s, round)
    if s.bot then return C.board(botOf(s.bot), math.max(1, round)) end
    local b = run.board[s.pid]
    return b and b.b or {}
end
-- 谁打谁：循环赛轮着来，单数时多出来的那个打别人的影子
local function pair(round)
    local live, foes = {}, {}
    for i, s in ipairs(run.st.seats) do if s.hp > 0 then live[#live + 1] = i else foes[i] = 0 end end
    local n = #live
    if n < 2 then for _, i in ipairs(live) do foes[i] = 0 end return foes end
    local ring = { table.unpack(live) }
    if n % 2 == 1 then ring[#ring + 1] = 0 end
    local m = #ring
    local function at(k) return k == 1 and ring[1] or ring[(k - 2 + round - 1) % (m - 1) + 2] end
    for k = 1, m // 2 do
        local a, b = at(k), at(m + 1 - k)
        if a ~= 0 then foes[a] = b end
        if b ~= 0 then foes[b] = a end
    end
    for _, i in ipairs(live) do
        if foes[i] == 0 then
            local pick = {}
            for _, j in ipairs(live) do if j ~= i then pick[#pick + 1] = j end end
            foes[i] = pick[(round - 1) % #pick + 1]
        end
    end
    return foes
end

-- ---------------------------------------------------------------- 房主：回合
local function sync(force)
    local tn, st = clock(), run.st
    if not isHost() or not force and tn - (run.sentAt or -1e9) < N.SYNC then return end
    run.sentAt, st.serial = tn, st.serial + 1
    local seats, foes = {}, {}
    for i, s in ipairs(st.seats) do
        local flag = s.gone and 2 or s.pid and (st.ph == "p" and run.ready[s.pid] == st.round or st.ph == "f" and run.done[s.pid] and run.done[s.pid].round == st.round) and 1 or 0
        seats[i] = string.format("%s%d.%d.%d.%d", s.pid and "h" or "b", s.pid or s.bot, s.hp, s.outAt or 0, flag)
        s.flag = flag == 1
        foes[i] = tostring(st.foes[i] or 0)
    end
    send("S", string.format("%d,%d,%s,%d|%s|%s", st.serial, st.round, st.ph, math.max(0, math.ceil((st.till or tn) - tn)), table.concat(seats, ",") .. (run.only and ",n" or "") .. (run.walk and ",w" or ""), table.concat(foes, ",")))      -- 末尾 n = 这局没加电脑（接任的房主照这个来），w = 其他人都走了才结束的
end
local function nextRound()
    local st = run.st
    st.round, st.ph, st.till = st.round + 1, "p", clock() + R.PREP
    st.foes = pair(st.round)
    out("自走棋联机：第 %d 回合，对阵 %s", st.round, table.concat(st.foes, ","))
    sync(true)
end
local function settle()      -- 这一回合收账：人按自己报的，电脑按对面报的，没有就直接算
    local st = run.st
    local loss = {}
    for i, s in ipairs(st.seats) do
        if s.hp > 0 then
            local e = human(s) and run.done[s.pid]
            if e and e.round == st.round then loss[i] = s.hp - e.hp
            elseif human(s) then loss[i] = R.loss(st.round, 0)
            else
                local j = st.foes[i]
                local f = st.seats[j]
                local v = f and f.pid and st.foes[j] == i and run.done[f.pid]
                if v and v.round == st.round then loss[i] = (v.win == "a" or v.win == "draw") and R.loss(st.round, v.win == "a" and v.left or 0) or 0
                elseif f then
                    local w, left = R.quick(boardOf(s, st.round), boardOf(f, st.round), rnd)
                    loss[i] = w == "b" and R.loss(st.round, left) or 0
                end
            end
        end
    end
    for i, n in pairs(loss) do
        local s = st.seats[i]
        s.hp = math.max(0, math.min(s.hp, s.hp - n))
        if s.hp <= 0 then s.outAt = st.round end
    end
end
local function walkover(tn)      -- 只剩一个：不用再打，他赢
    local st = run.st
    out("自走棋联机：其他人都走了，打完了")
    st.round, st.ph, st.till, run.walk = math.max(1, st.round), "o", tn + N.OVER, true
    sync(true)
end
local function hostStep(tn)
    local st = run.st
    local live, humans, wait, quit = 0, 0, 0, false
    for _, s in ipairs(st.seats) do
        if not human(s) or here(s.pid) then s.missAt = nil
        elseif run.only then      -- 没加电脑：走了就是出局
            s.missAt = s.missAt or tn
            if s.hp > 0 and st.ph ~= "o" and (run.out[s.pid] or tn - s.missAt >= N.GONE) then
                out("自走棋联机：%s 离开，出局（生命 %d）", tostring(s.pid), s.hp)
                s.hp, s.outAt, s.gone, quit = 0, math.max(1, st.round), true, true
                if run.fightAt then run.fightAt = tn end
            end
        else      -- 命留着，电脑接手
            out("自走棋联机：%s 离开，电脑接手（生命 %d）", tostring(s.pid), s.hp)
            if s.hp > 0 and st.ph ~= "o" and s.pid ~= me() then say(string.format(T("%s 已离开", "%s HAS LEFT"), nameOf(s.pid)), T("由电脑接手", "A computer takes over")) end
            if run.fightAt then run.fightAt = tn end      -- 和他打的那个可能要自己重打一场
            s.pid, s.bot = nil, freeBot()
            run.sentAt = nil
        end
        if s.hp > 0 then live = live + 1; if human(s) then humans = humans + 1 end end
    end
    if #crew() == 0 then N.finish("没有人了"); return end
    if quit and live <= 1 and st.ph ~= "l" then walkover(tn)      -- 还在进场的等他到了再说（下面）
    elseif quit then
        if st.ph == "p" then st.foes = pair(st.round) end      -- 还在准备：重新配对
        sync(true)
    end
    if humans == 0 and (st.ph == "p" or st.ph == "f" and run.fightAt == nil) then st.ph, st.till = "o", tn + N.OVER; sync(true) end      -- 剩下的都是电脑，不用再打
    if st.ph == "l" then      -- 等人到场
        for _, s in ipairs(st.seats) do if human(s) and s.hp > 0 and not run.here[s.pid] then wait = wait + 1 end end
        if run.here[me()] or run.out[me()] then
            run.loadAt = run.loadAt or tn
            if wait == 0 or tn - run.loadAt >= N.LOAD_MAX then if run.only and live <= 1 then walkover(tn) else nextRound() end end
        end
    elseif st.ph == "p" then
        for _, s in ipairs(st.seats) do if human(s) and s.hp > 0 and run.ready[s.pid] ~= st.round then wait = wait + 1 end end
        if wait == 0 or tn >= st.till then st.ph, st.till, run.fightAt, run.allAt = "f", nil, tn, nil; sync(true) end
    elseif st.ph == "f" then
        for _, s in ipairs(st.seats) do if human(s) and s.hp > 0 and not (run.done[s.pid] and run.done[s.pid].round == st.round) then wait = wait + 1 end end
        run.allAt = wait == 0 and (run.allAt or tn) or nil
        if run.allAt and tn - run.allAt >= N.SHOW or tn - (run.fightAt or tn) >= N.FIGHT_MAX then
            settle()
            live, humans = 0, 0
            for _, s in ipairs(st.seats) do if s.hp > 0 then live = live + 1; if human(s) then humans = humans + 1 end end end
            if humans == 0 or live <= 1 or st.round >= R.ROUNDS then st.ph, st.till = "o", tn + N.OVER; out("自走棋联机：打完了"); sync(true) else nextRound() end
        end
    elseif st.ph == "o" and tn >= st.till then N.finish("打完了"); return end
    sync(false)
end
function N.finish(why) if isHost() and mp.finishMatch then mp.finishMatch(why) end end

-- ---------------------------------------------------------------- 收
local function onState(data)
    local head, seats, foes = data:match("^([^|]+)|([^|]*)|([%d,]*)$")
    local serial, round, ph, left = (head or ""):match("^(%d+),(%d+),(%a),(%d+)$")
    serial, round = tonumber(serial), tonumber(round)
    if not serial or run.from == hostPid() and serial <= run.st.serial or round > R.ROUNDS then return end
    local list, vs = {}, {}
    for k, id, hp, at, flag in seats:gmatch("([hb])(%d+)%.(%d+)%.(%d+)%.(%d)") do
        id = tonumber(id)
        if k == "b" and not R.BOTS[id] then return end
        list[#list + 1] = { pid = k == "h" and id or nil, bot = k == "b" and id or nil, hp = math.min(R.HP, tonumber(hp)), outAt = tonumber(at) > 0 and tonumber(at) or nil, flag = flag == "1", gone = flag == "2" or nil }
    end
    for x in foes:gmatch("%d+") do vs[#vs + 1] = tonumber(x) end
    if #list < 2 or #list > R.SEATS or #vs ~= #list then return end
    run.from, run.only, run.walk = hostPid(), seats:find(",n", 1, true) ~= nil, seats:find(",w", 1, true) ~= nil
    run.st = { serial = serial, round = round, ph = ph, till = clock() + tonumber(left), seats = list, foes = vs }
end
function N.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local from, pay = body:match("^@duel@(%d+):(ch|.*)$")
    if not pay then return false end
    local ep, mid, op, data = pay:match("^ch|1|([%w_]+)|(%d+)|(%a)|(.*)$")
    from = tonumber(from)
    if not ep or #pay > 1000 or ep ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or from == me() or not N.active() or not part(from) then return true end
    N.ensure()
    if op == "S" then if from == hostPid() and not isHost() then onState(data) end
    elseif op == "R" then
        run.here[from] = true
        local ids = {}      -- 他带的 16 只：先读起来，轮到打他时不卡
        for id in (data:match("|(.*)$") or ""):gmatch("%a+") do if R.UNIT[id] and #ids < 16 then ids[#ids + 1] = id end end
        if not run.seen[from] and #ids > 0 and C.net then run.seen[from] = true; C.more(ids) end
    elseif op == "K" then run.ready[from] = tonumber(data)
    elseif op == "B" then
        local r, s = data:match("^(%d+)|(.*)$")
        if r then run.board[from] = { round = tonumber(r), b = N.unpack(s) } end
    elseif op == "E" then
        local r, hp, win, left = data:match("^(%d+),(%d+),(%a+),(%d+)$")
        if r then run.done[from] = { round = tonumber(r), hp = math.min(R.HP, tonumber(hp)), win = win, left = math.min(R.MAXPOP, tonumber(left)) } end
    elseif op == "O" then run.out[from] = true
    elseif op == "Z" then if C.sync then C.sync().recv(from, data) end end
    return true
end

-- ---------------------------------------------------------------- 一局
function N.ensure()
    if run and run.mid == rule().mid and run.ep == rule().epochBase then return end
    if C.soloOn() then C.leaveSolo("联机开局") elseif C.state() then C.stop("联机开局") end
    run = { mid = rule().mid, ep = rule().epochBase, here = {}, seen = {}, ready = {}, done = {}, board = {}, out = {}, bots = {}, names = {}, told = {}, tries = 0, st = { serial = 0, round = 0, ph = "l", seats = {}, foes = {} } }
    for _, pid in ipairs(crew()) do if #run.st.seats < R.SEATS then run.st.seats[#run.st.seats + 1] = { pid = pid, hp = R.HP } end end
    local men = #run.st.seats
    run.only = men > 1 and N.bots() == 0
    for i = 1, math.min(R.SEATS - men, math.max(N.bots(), men < 2 and 1 or 0)) do run.st.seats[#run.st.seats + 1] = { bot = i, hp = R.HP } end
    out("自走棋联机：开局（局号 %s，%d 人，电脑 %d）", tostring(run.mid), men, #run.st.seats - men)
end
function N.onFight() N.ensure() end
-- 房主设的电脑个数：0 = 只有真人互相打；位置一共 R.SEATS 个，真人优先。只剩一个真人时至少留一个电脑
local kept      -- 接任房主：沿用原房主的，自己改过就不用了
function N.bots() return kept or (d.B and d.B.bots() or R.SEATS - 1) end
function N.panel(items, T_)
    T_ = T_ or T
    local n, idle = N.bots(), (rule().st or "idle") == "idle"
    items[#items + 1] = { label = T_("电脑：< ", "COMPUTERS: < ") .. (n == 0 and T_("不加", "NONE") or tostring(n)) .. " >",
        act = idle and function() kept = nil; if d.B then d.B.setBots((n + 1) % R.SEATS) end end or nil }
end
function N.onStop(why)
    if not run then return end
    run, N.done = nil, true
    if C.net then C.stop("联机结束"); C.net = nil end
    out("自走棋联机：收尾（%s）", tostring(why))
end
function N.onMapLoad() end
function N.tick()      -- 1 秒一次：进 / 出临时存档
    local S = ROY.SAVE
    if not S then return end
    if N.active() and rule().st ~= "end" then
        N.ensure()
        N.idleAt, N.done = nil, nil
        if not mine() or rule().my == 2 or run.out[me()] then return end
        if d.neutral then for _, pid in ipairs(crew()) do if pid ~= me() then local a = mp.actorOf and mp.actorOf(pid); if a then d.neutral(a) end end end end      -- 棋子别去打别人的替身
        if C.soloOn() then C.leaveSolo("联机开局"); return end
        C.net = N
        if C.state() or C.want or S.busy or S.post or S.lwait or mp.traveling and mp.traveling() then return end
        if TT.ready() then C.begin(); return end
        if S.inRoyale() then return end
        local no, sub
        if S.blocked then no, sub = S.blocked() end
        if no or run.tries >= N.TRIES then
            if rule().st == "fight" then
                out("!! 自走棋联机：没切到临时存档，这局不打了")
                say(no or T("未能切换至临时存档，本局取消", "COULD NOT SWITCH TO THE TEMPORARY SAVE"), sub or T("原进度未受影响", "Your progress is untouched"), 6.0)
                N.giveUp("切不了存档")
            end
            return
        end
        run.tries = run.tries + 1
        C.enter()
    elseif N.done and TT.trial() and not S.busy then      -- 打完了：切回自己的存档
        N.idleAt = N.idleAt or clock()
        local ui = ROY.uiBusy and ROY.uiBusy()
        if clock() - N.idleAt >= N.LEAVE and (not ui or clock() - N.idleAt >= 60) then N.idleAt = nil; TT.leave() end
    elseif not S.busy then N.idleAt, N.done = nil, nil end
end
function N.step(tn)      -- 对局中每拍
    if rule().st ~= "fight" and rule().st ~= "cd" then return end
    N.ensure()
    if rule().st ~= "fight" then return end
    local t = clock()
    if isHost() and not run.host then
        run.host = true
        if run.from then      -- 换房主：我接着管，计时从收到的那份往下走
            out("自走棋联机：我接任房主（第 %d 回合）", run.st.round)
            run.st.serial, run.fightAt = run.st.serial + 100, run.st.ph == "f" and t or nil
            for _, s in ipairs(run.st.seats) do if s.pid and s.flag then if run.st.ph == "p" then run.ready[s.pid] = run.st.round end end end
        end
    elseif not isHost() then run.host = nil end
    if run.host then hostStep(t); if not run then return end end
    local S = C.state()
    if S and S.phase == "over" and run.st.ph == "o" then S.waitAll = false end      -- 弃权的房主也能点「返回房间」
    if not mine() or run.out[me()] then return end
    if S and S.phase == "lobby" and run.st.round == 0 and t - (run.saidAt or -1e9) >= N.ARRIVE then
        run.saidAt, run.here[me()] = t, true
        send("R", string.format("%d|%s", math.floor(t * 10), table.concat(S.P.roster, ",")))
    end
    local y = C.sync and C.sync()
    if y and y.peer() and not here(y.peer()) then y.leave(y.peer()) end
    if S then N.follow(S) end
end

-- ---------------------------------------------------------------- 给 C 用
local function rivals(S)      -- 除了自己的座位，按座位顺序；血量听房主的
    local my, list, at = seatOf(me()), {}, {}
    for i, s in ipairs(run.st.seats) do
        if i ~= my then
            if s.pid and present(s.pid) then run.names[s.pid] = nameOf(s.pid) end      -- 人走了名字还在
            list[#list + 1] = { def = s.bot and R.BOTS[s.bot], bot = s.bot and botOf(s.bot), pid = s.pid, name = s.pid and (run.names[s.pid] or nameOf(s.pid)), hp = s.hp, outAt = s.outAt, flag = s.flag }
            at[i] = #list
        end
    end
    S.bots = list
    return my, at
end
function N.follow(S)
    local st = run.st
    if st.round == 0 or S.phase == "load" then return end
    local my, at = rivals(S)
    if not my then return end
    for _, s in ipairs(st.seats) do
        if s.gone and s.pid ~= me() and not run.told[s.pid] then
            run.told[s.pid] = true
            if st.ph ~= "o" and S.P.hp > 0 then say(string.format(T("%s 已离开", "%s HAS LEFT"), run.names[s.pid] or nameOf(s.pid)), T("出局", "Out")) end
        end
    end
    if st.ph == "o" and run.walk and S.phase ~= "over" then      -- 靠别人离开赢的
        S.walk = true
        if S.round == 0 then S.round = st.round end
        if S.P.hp > 0 then say(T("获胜", "VICTORY"), T("对手已离开", "Your opponents left")) end
    end
    if st.ph == "o" or S.P.hp <= 0 and not (S.phase == "result" and S.doneAt) and S.phase ~= "fight" and S.phase ~= "deploy" then C.netOver(st.ph == "o"); return end
    if st.round > S.round then C.netRound(st.round) end
    S.foe = at[st.foes[my]] or 1
    S.shade = st.foes[st.foes[my]] ~= my      -- 单数人时打的是别人的影子：输赢不动他的生命
    if S.phase == "prep" then
        S.till = st.till or S.till
        if st.ph == "f" and not S.sent then
            S.sent = clock()
            R.fill(S.P)
            run.board[me()] = { round = S.round, b = S.P.board }
            send("B", S.round .. "|" .. N.pack(S.P.board))
        end
        local f = st.seats[st.foes[my]]
        local b = f and f.pid and run.board[f.pid]
        if S.sent and f and (f.bot or b and b.round == S.round or clock() - S.sent > 5.0) then
            local t = boardOf(f, S.round)
            local sync
            if b and b.round == S.round and next(b.b) and next(S.P.board) and st.foes[st.foes[my]] == my and C.sync and C.sync() then
                sync = { role = me() < f.pid and "own" or "rep", key = math.floor((tonumber(rule().mid) or 0) % 100000 * 1000 + S.round), pid = f.pid, send = function(s) send("Z", s) end,
                    lost = function(why) if C.state() == S and (S.phase == "deploy" or S.phase == "fight") then out("自走棋联机：改成自己打这一场（%s）", why); C.fight(t) end end }
            end
            C.fight(next(t) and t or C.board(botOf(1), S.round), sync)      -- 一次都没收到过他的阵容：拿电脑的顶一回合
        end
    end
end
function N.peek(b)      -- 界面上对手的阵容：电脑是这回合的，人是上一回合的
    if b.pid then local v = run and run.board[b.pid]; return v and v.b or {} end
end
function N.crowd()      -- 别人上一回合场上的
    local t = {}
    for _, s in ipairs(run and run.st.seats or {}) do if s.hp > 0 and s.pid ~= me() then t[#t + 1] = boardOf(s, run.st.round - 1) end end
    return R.crowd(t)
end
function N.ready(on) if run and run.st.ph == "p" and run.ready[me()] ~= run.st.round then run.ready[me()] = run.st.round; send("K", tostring(run.st.round)) end end
function N.readyCount()
    local n, k = 0, 0
    for _, s in ipairs(run and run.st.seats or {}) do if s.pid and s.hp > 0 then n = n + 1; if s.flag or run.ready[s.pid] == run.st.round then k = k + 1 end end end
    return k, n
end
function N.arrived()
    local n, k = 0, 0
    for _, s in ipairs(run and run.st.seats or {}) do if s.pid and s.hp > 0 then n = n + 1; if run.here[s.pid] then k = k + 1 end end end
    return k, n
end
function N.result(round, hp, win, left)
    if not run then return end
    run.done[me()] = { round = round, hp = hp, win = win, left = left }
    send("E", string.format("%d,%d,%s,%d", round, hp, win, left))
end
function N.over() return run ~= nil and run.st.ph == "o" end
N.isHost = isHost
function N.giveUp(why)
    if mp.setSelfOut then mp.setSelfOut(why or "弃权") end
    N.onSurrender()
end

-- ---------------------------------------------------------------- 多人模块问的
function N.teamMode() return "all" end
function N.capacity() return R.SEATS end
function N.fixedSize() return R.SEATS end
function N.holdTravel() return N.active() end
function N.travelF1() return false end
function N.fighting() return false end
function N.uiWant() return false end
function N.selfLock() return false end      -- 自己藏着、无敌由 selfHide 管
function N.hidePeer() return true end
function N.tagRange() return 0 end      -- 人藏着，头顶名字也不画
function N.bigPanel() return C.net ~= nil and C.state() ~= nil end      -- 棋盘和商店在大面板里
function N.canStart(parts)
    local S = ROY.SAVE
    if not S then return false, T("里武林存档模块未载入", "HIDDEN WULIN SAVE MODULE MISSING") end
    if S.busy or S.post or S.lwait or S.inRoyale() then return false, T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN") end
    if type(parts) == "table" and next(parts) ~= nil and not parts[me()] then return false, T("房主须亲自上场", "THE HOST HAS TO PLAY") end
    return true
end
function N.onF1()      -- 准备阶段 F1 = 就绪；打完了房主 F1 = 结束
    local S = C.state()
    if rule().st ~= "fight" or not S then return false end
    if N.over() then if isHost() then N.finish("房主结束") end return true end
    if S.phase == "prep" then C.ready(); return true end
    return false
end
function N.noQuit() return N.active() and N.over() end
function N.onSurrender()
    if not run or run.out[me()] then return end
    run.out[me()] = true
    send("O", tostring(math.floor(clock() * 10)))
    if C.net then C.netOver(false, true) end
end
local GOLD = { R = 255, G = 206, B = 120, A = 255 }
function N.hudRows()
    if run and mine() and not C.state() and not run.out[me()] then return { { c = T("正在进入场地", "ENTERING THE ARENA"), col = GOLD, size = 0.9, center = true, nolog = true } } end
    return {}
end
N.hooks = {
    poseWire = function() local y = C.sync and C.sync(); return y and y.wire() or nil end,      -- 看同一场的画面；多人模块只从 hooks 里取
    poseRecv = function(from, pkt) local y = C.sync and C.sync(); if y then y.poseRecv(from, pkt) end end,
    tools = function(items, T_, mode)      -- 房间面板：开局前去编队
        if mode == "chess" and N.openTeam and not N.active() then items[#items + 1] = { label = (T_ or T)("编队与棋谱", "TEAMS & PIECES"), act = N.openTeam } end
    end,
    roomCfg = { { "bots", get = N.bots, set = function(v) v = tonumber(v); if v and v >= 0 and v < R.SEATS and v % 1 == 0 then kept = math.floor(v) end end } },      -- 换房主时沿用
    solo = C.soloOn, soloLeave = C.leaveSolo,
    away = function() return N.done == true and TT.trial() == true end,
    waitPlay = function(T_)
        if not N.openSolo then return nil end
        local s = C.soloOn() and C.state()
        if s and s.trio then return nil end      -- 正在打三阵对决：那边的按钮管返回
        if s then return { label = T_("返回自走棋", "Back to Auto Chess"), short = T_("返回棋局", "Back"), on = true, act = N.openSolo } end
        return { label = T_("等人时玩自走棋", "Play Auto Chess"), short = T_("自走棋", "Chess"), act = N.openSolo }
    end,
    noReady = function()
        if not N.active() and TT.trial() and not C.soloOn() then return T("请先返回自己的存档", "RETURN TO YOUR SAVE FIRST"), "" end
        if ROY.SAVE and ROY.SAVE.blocked then return ROY.SAVE.blocked() end
    end,
    forceFlags = { std = false, bal = false, med = true, stg = false, sycd = false, ctr = true, npos = true, gcd = false, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 100, ab = false }, forceRes = { acc = 0, accn = 6, accban = "-", dif = 0 }, noRes = true,
    rulesShow = function() return { pvp = false } end,
    ranks = function() return true end,      -- 计入排行：没填大厅服务器时房间页给填写按钮
    headButton = function(T_)
        local act = N.board and N.board("here", 10)
        return act and { label = (T_ or T)("自走棋排行榜", "CHESS LEADERBOARD"), act = act } or nil
    end,
    quickEntries = function(T_)
        T_ = T_ or T
        local t = {}
        if N.openSolo then t[1] = { key = "chess_solo", title = T_("自走棋（单人）", "AUTO CHESS (SOLO)"), match = function() return false end, hostAct = N.openSolo, note = T_("对阵电脑", "Against computers") } end
        t[#t + 1] = { key = "chess_room", size = R.SEATS, title = T_("自走棋（联机）", "AUTO CHESS (ONLINE)"), match = function(tg) return tg ~= nil and tg.m == "chess" end,
                      open = function(tg) return (tonumber(tg and tg.n) or 1) < R.SEATS end }
        return t
    end,
}
N.tools = N.hooks.tools      -- 多人模块从玩法自己身上取这个（MODEX.each），放在 hooks 里不会被调
return N
end
