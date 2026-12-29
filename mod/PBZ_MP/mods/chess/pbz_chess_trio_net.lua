-- pbz_chess_trio_net.lua —— 「三阵对决」联机：多人房的扩展玩法 "trio"，固定两人（docs/AUTOCHESS_SCOUT.md 第 6 节）
-- 两边对等，没有谁替谁算：每一步等双方都到（锁定 l / 确认 d / 继续 n）；每组一台真打、另一台照着摆（pbz_chess_sync），按局数 + 组数轮流，战果只认真打的那台。
-- 对方的阵容在双方都确认之后才发；之前放技能只问到一句答案，由被问的那台算。
-- 消息 @duel:tz|1|局 epoch|局号|种类|序号|内容：R 到场 K 选好角色和套组 P 走到哪一步 Q 放技能 A 答案 V 亮阵容 E 一组战果 Z 同一场的画面 O 不打了。序号防止内容一样被可靠通道当重复丢掉
-- N = require("pbz_chess_trio_net")(ctx, mp, d)，d：{ C, D, B, R, TT, ROY, T, clock, rnd, neutral(替身) }
return function(ctx, mp, d)
local C, D, B, R, TT, ROY, T, clock = d.C, d.D, d.B, d.R, d.TT, d.ROY, d.T, d.clock
local Q, SC = D.Q, D.SC
local out, rnd = ctx.out or function() end, d.rnd or math.random
local N = {
    trio = true, ARRIVE = 2.0, LOAD_MAX = 150.0, GONE = 3.0, OVER = 30.0, LEAVE = 1.5, TRIES = 8,      -- 几秒报一次到、等对方进场最多多久、不见了几秒算走了、终局页留多久
    title = { "三阵对决", "TRIPLE CLASH" }, label = { "三阵对决", "TRIPLE CLASH" }, lives = 1, tl = 7 * 86400,
    flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true, noRank = true, noAi = true, noField = true, readyCheck = true },
}
local run, over      -- run = { mid, ep, foe = 对手编号, his = { l / d / n = 他走到第几局 }, show = { [局] }, rep = { ["局/组"] }, seat = 他的编队, pick = 他选的角色和套组, gone = 为什么不打了 }；over = 房主换过来的设置
local function rule() return mp.rule or {} end
local function me() return mp.myPid and mp.myPid() or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function say(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end
local function state() local S = C.state(); return S and S.trio and S.net and S or nil end
function N.active() local r = rule(); return r.mode == "trio" and (r.st == "cd" or r.st == "fight" or r.st == "end") end
local function part(pid) return rule().parts ~= nil and rule().parts[pid] ~= nil end
local function mine() return part(me()) and not (mp.watchOnly and mp.watchOnly(me())) end
local function present(pid)
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if tonumber(m.pid) == pid then return true end end
    return false
end
local function send(op, data)
    local ep = rule().modeEpoch
    if not ctx.relSend or not run or not run.foe or type(ep) ~= "string" or not ep:match("^[A-Za-z0-9_]+$") then return end
    run.n = run.n + 1
    ctx.relSend("chat", table.concat({ "@duel:tz|1", ep, tostring(rule().mid or 0), op, tostring(run.n), data }, "|"))
end
-- 两边的棋子数值不一样就没法比（谁摆得起、答案对不对都会不同）
local function print_()
    local ids, h = {}, 2166136261
    for id in pairs(R.UNIT) do ids[#ids + 1] = id end
    table.sort(ids)
    local function eat(s) for i = 1, #s do h = ((h ~ s:byte(i)) * 16777619) & 0xffffffff end end
    for _, id in ipairs(ids) do local u = R.UNIT[id]; eat(string.format("%s %s %s %s %s %s;", id, tostring(u.cost), tostring(u.origin), tostring(u.job), tostring(u.bal), tostring(u.sk and u.sk.on))) end
    eat(string.format("three %d %d %d %d %d %s %s", Q.SHIFT, Q.CASTS, Q.ALL, Q.MIN, Q.MAX, tostring(Q.BOOST), table.concat(Q.MONEY[3], ",") .. table.concat(Q.MONEY[5], ",")))
    for _, r in ipairs(SC.ROLES) do local f = r.gift; eat(string.format("%s %s %s %s %s;", r.id, tostring(f.casts), tostring(f.shift), tostring(f.lie), tostring(f.see))) end
    for _, k in ipairs(SC.KITS) do eat(k.id .. " " .. #k.sk .. ";") end
    return string.format("%08x", h)
end

-- ---------------------------------------------------------------- 阵容 ↔ 文字："组.格.棋子.星级,…"
function N.pack(a)
    local t = {}
    for _, v in ipairs(Q.each(a)) do t[#t + 1] = v.g .. "." .. v.k .. "." .. v.u.id .. "." .. v.u.star end
    return table.concat(t, ",")
end
function N.unpack(s)      -- 认不出的 = nil；合不合规矩由 Q.check 说
    local a, n = Q.empty(), 0
    for x in s:gmatch("[^,]+") do
        local g, k, id, star = x:match("^([123])%.([1-9])%.(%a+)%.(%d)$")
        g, k, star = tonumber(g), tonumber(k), tonumber(star)
        n = n + 1
        if not g or n > Q.ALL or a[g][k] or not R.UNIT[id] or not R.STAR[star] then return nil end
        a[g][k] = { id = id, star = star }
    end
    return a
end

-- ---------------------------------------------------------------- 房主的设置
function N.cfg()
    local _, _, best, call = B.duel()
    if over then return over.best or best, over.call == nil and call or over.call == true end
    return best, call
end
local function setting(key, v)      -- 和自己存的一样就不用盖着
    local _, _, best, call = B.duel()
    over = over or {}
    if key == "best" then if v == "3" or v == "5" then over.best = tonumber(v) ~= best and tonumber(v) or nil end
    elseif v == "1" or v == "0" then over.call = nil; if (v == "1") ~= call then over.call = v == "1" end end
end

-- ---------------------------------------------------------------- 给流程（D）用的线
local link = {}
function link.pass(round, step) send("P", round .. "," .. step) end
function link.passed(round, step) return run ~= nil and (run.his[step] or 0) >= round end
function link.ask(round, id, arg) send("Q", round .. "," .. id .. "," .. arg) end
function link.show(round, p)
    if not run or run.shownAt == round then return end
    run.shownAt = round
    send("V", string.format("%d,%d;%s;%s", round, p.guess or 0, N.pack(p.lock), N.pack(p.army)))
end
function link.pick(role, kit) send("K", role .. "," .. kit) end      -- 选好了
function link.picked() return run and run.pick end
function link.shown(round) return run and run.show[round] end
function link.report(round, g, a, b) send("E", string.format("%d,%d,%d,%d", round, g, a, b)) end
local function mineTo(round, g) return (me() < run.foe) == ((round + g) % 2 == 0) end      -- 这一组归我真打
function link.sync(round, g)
    return { role = mineTo(round, g) and "own" or "rep", far = me() > run.foe, pid = run.foe, key = math.floor((tonumber(rule().mid) or 0) % 100000 * 1000 + round * 10 + g), send = function(s) send("Z", s) end }
end
function link.reported(round, g) return run and run.rep[round .. "/" .. g] end
N.link = link

-- ---------------------------------------------------------------- 收
local function hello()      -- 我到了：几局制、识破、种子（只有房主的算数）| 编队 | 数值指纹
    local S = state()
    if not S or clock() - (run.saidAt or -1e9) < N.ARRIVE then return end
    run.saidAt = clock()
    local best, call = N.cfg()
    send("R", string.format("%d,%d,%d;%s;%s", best, call and 1 or 0, run.seed, table.concat(S.me.roster, ","), print_()))
end
local ON = {}
function ON.R(data)
    local best, call, seed, ids, fp = data:match("^([35]),([01]),(%d+);([%a,]+);(%x+)$")
    local S = state()
    if S and S.phase ~= "load" and S.phase ~= "lobby" and S.phase ~= "over" then hello() end      -- 我开始了他还在等：他没收到我的，再报一次
    if run.seat or run.gone then return end
    if not best then run.gone = "ver"; return end
    local t = {}
    for id in ids:gmatch("%a+") do t[#t + 1] = id end
    if fp ~= print_() then run.gone = "ver"
    elseif #t ~= 16 or not R.rosterOk(t) then run.gone = "bad"
    else run.seat = { roster = t, best = tonumber(best), call = call == "1", seed = tonumber(seed) }; if S then C.more(t) end end
end
function ON.K(data)
    local role, kit = data:match("^(%a+),(%a+)$")
    if run.pick then return end      -- 定了不能改口
    if role and SC.ROLE[role] and SC.KIT[kit] then run.pick = { role = role, kit = kit } else run.gone = run.gone or "bad" end
end
function ON.P(data) local r, s = data:match("^(%d+),([ldn])$"); if r then run.his[s] = math.max(run.his[s] or 0, tonumber(r)) end end
function ON.Q(data)
    local r, id, arg = data:match("^(%d+),([%w]+),([%w%.%-]+)$")
    local S = state()
    if not r then return end
    local key = S and S.round == tonumber(r) and D.answer(S, id, SC.argOf(arg)) or nil
    if not key then out("!! 三阵联机：没法答「%s」（第 %s 局）", id, r) end
    send("A", r .. "," .. id .. "," .. (key or "?"))
end
function ON.A(data)
    local r, id, key = data:match("^(%d+),([%w]+),(.*)$")
    local S = state()
    if r and S and S.round == tonumber(r) then D.told(S, id, key) end
end
function ON.V(data)
    local r, g, a, b = data:match("^(%d+),([0-3]);([^;]*);([^;]*)$")
    r, g = tonumber(r), tonumber(g)
    if not r or run.show[r] then return end      -- 亮过就不能改口
    a, b = N.unpack(a), N.unpack(b)
    if a and b then run.show[r] = { lock = a, army = b, guess = g > 0 and g or nil } else run.gone = run.gone or "bad" end
end
function ON.E(data)
    local r, g, x, y = data:match("^(%d+),([123]),(%d+),(%d+)$")
    r, g = tonumber(r), tonumber(g)
    if r and not mineTo(r, g) and not run.rep[r .. "/" .. g] then run.rep[r .. "/" .. g] = { ra = math.min(1000, tonumber(x)), rb = math.min(1000, tonumber(y)) } end
end
function ON.Z(data, from) C.sync().recv(from, data) end
function ON.O(data) run.gone = run.gone or (data == "q" and "left" or data == "ver" and "ver" or "silent") end
function N.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local from, pay = body:match("^@duel@(%d+):(tz|.*)$")
    if not pay then return false end
    local ep, mid, op, data = pay:match("^tz|1|([%w_]+)|(%d+)|(%a)|%d+|(.*)$")
    from = tonumber(from)
    if not ep or #pay > 1000 or ep ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or from == me() or not N.active() then return true end
    N.ensure()
    if from == run.foe and ON[op] then ON[op](data, from) end
    return true
end

-- ---------------------------------------------------------------- 一场
function N.ensure()
    if run and run.mid == rule().mid and run.ep == rule().epochBase then return end
    if C.soloOn() then C.leaveSolo("联机开局") elseif C.state() then C.stop("联机开局") end
    run = { mid = rule().mid, ep = rule().epochBase, n = 0, his = {}, show = {}, rep = {}, tries = 0, seed = math.floor(rnd() * 1e9), host = isHost() }
    for pid in pairs(rule().parts or {}) do if pid ~= me() and (not run.foe or pid < run.foe) then run.foe = pid end end
    out("三阵联机：开局（局号 %s，对手 %s 号）", tostring(run.mid), tostring(run.foe))
end
function N.onFight() N.ensure() end
function N.onStop(why)
    if not run then return end
    local S = state()
    if S and S.phase == "result" and D.settled(S) then D.close(S) end      -- 房主先点了返回：我这边的残页照给
    run, N.done = nil, true
    if C.net == N then C.stop("联机结束"); C.net = nil end
    out("三阵联机：收尾（%s）", tostring(why))
end
function N.onMapLoad() end
function N.tick()      -- 1 秒一次：进 / 出临时存档
    local S = ROY.SAVE
    if not S then return end
    if N.active() and rule().st ~= "end" then
        N.ensure()
        N.idleAt, N.done = nil, nil
        if not mine() or rule().my == 2 or run.out then return end
        local a = d.neutral and run.foe and mp.actorOf and mp.actorOf(run.foe)
        if a then d.neutral(a) end      -- 棋子别去打对手的替身
        if C.soloOn() then C.leaveSolo("联机开局"); return end
        C.net = N
        if C.state() or C.want or S.busy or S.post or S.lwait or mp.traveling and mp.traveling() then return end
        if TT.ready() then C.begin(); return end
        if S.inRoyale() then return end
        local no, sub
        if S.blocked then no, sub = S.blocked() end
        if no or run.tries >= N.TRIES then
            if rule().st == "fight" then
                out("!! 三阵联机：没切到临时存档，这场不打了")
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
function N.step()      -- 对局中每拍
    if rule().st ~= "fight" and rule().st ~= "cd" then return end
    N.ensure()
    if rule().st ~= "fight" then return end
    local t, S = clock(), state()
    if run.foe and present(run.foe) then run.missAt = nil
    else run.missAt = run.missAt or t; if t - run.missAt >= N.GONE then run.gone = run.gone or "left" end end
    if S and S.phase ~= "over" then
        if run.gone and not D.settled(S) then D.stop(S, run.gone)
        elseif S.phase == "lobby" then
            run.lobbyAt = run.lobbyAt or t
            hello()
            if run.seat then
                local best, call = N.cfg()
                local seed = run.seed
                if not run.host then best, call, seed = run.seat.best, run.seat.call, run.seat.seed end
                C.more(run.seat.roster)
                D.meet(S, run.seat, best, call, seed, not run.host)
            elseif t - run.lobbyAt >= N.LOAD_MAX then D.stop(S, "silent") end
        end
    end
    if S and S.phase == "over" and S.why and S.why ~= "left" and S.why ~= "quit" and not run.told then run.told = true; send("O", S.why == "ver" and "ver" or "v") end      -- 这边不打了，让对方也停
    if S and S.phase == "over" or run.out or run.gone and not C.state() then run.overAt = run.overAt or t end
    local alone = run.missAt and t - run.missAt >= N.GONE and run.out
    if isHost() and run.overAt and (alone or t - run.overAt >= N.OVER) then N.finish("打完了") end
end
function N.finish(why) if isHost() and mp.finishMatch then mp.finishMatch(why) end end
function N.giveUp(why)
    if mp.setSelfOut then mp.setSelfOut(why or "弃权") end
    N.onSurrender()
end
function N.onSurrender()
    if not run or run.out then return end
    run.out = true
    send("O", "q")
    local S = state()
    if S then D.stop(S, "quit") end
end

-- ---------------------------------------------------------------- 界面和多人模块问的
function N.foeName() return C.plain(run and run.foe and mp.nameOf and mp.nameOf(run.foe)) or T("对手", "FOE") end
N.isHost = isHost
function N.over() local S = state(); return run ~= nil and S ~= nil and S.phase == "over" end
function N.teamMode() return "all" end
function N.capacity() return 2 end
function N.fixedSize() return 2 end
function N.minPlayers() return 2 end
function N.holdTravel() return N.active() end
function N.travelF1() return false end
function N.fighting() return false end
function N.uiWant() return false end
function N.selfLock() return false end      -- 自己藏着、无敌由 selfHide 管
function N.hidePeer() return true end
function N.tagRange() return 0 end      -- 人藏着，头顶名字也不画
function N.bigPanel() return C.net == N and C.state() ~= nil end
function N.canStart(parts)
    local S = ROY.SAVE
    if not S then return false, T("里武林存档模块未载入", "HIDDEN WULIN SAVE MODULE MISSING") end
    if S.busy or S.post or S.lwait or S.inRoyale() then return false, T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN") end
    if type(parts) == "table" and next(parts) ~= nil then
        local n = 0
        for _ in pairs(parts) do n = n + 1 end
        if not parts[me()] then return false, T("房主须亲自上场", "THE HOST HAS TO PLAY") end
        if n ~= 2 then return false, T("须两人上场", "TWO PLAYERS NEEDED") end
    end
    return true
end
function N.onF1()      -- F1 = 面板上的主按钮；打完了房主 F1 = 结束
    local S = state()
    if rule().st ~= "fight" or not S then return false end
    if S.phase == "over" then if isHost() then N.finish("房主结束") end return true end
    if D.OPEN[S.phase] then D.ready(S); return true end
    return false
end
function N.noQuit() return N.active() and N.over() end
local GOLD = { R = 255, G = 206, B = 120, A = 255 }
function N.hudRows()
    if run and mine() and not C.state() and not run.out then return { { c = T("正在进入场地", "ENTERING THE ARENA"), col = GOLD, size = 0.9, center = true, nolog = true } } end
    return {}
end
function N.panel(items, T_)
    T_ = T_ or T
    local best, call = N.cfg()
    local idle = (rule().st or "idle") == "idle"
    local function row(label, act) items[#items + 1] = { label = label, act = idle and function() over = nil; act() end or nil } end
    row(T_("赛制：< ", "FORMAT: < ") .. (best == 5 and T_("五局三胜", "BEST OF 5") or T_("三局两胜", "BEST OF 3")) .. " >", function() B.setDuel(nil, nil, best == 5 and 3 or 5) end)
    row(T_("识破：< ", "CALLS: < ") .. (call and T_("开", "ON") or T_("关", "OFF")) .. " >", function() B.setDuel(nil, nil, nil, not call) end)
end
N.hooks = {
    poseWire = function() local y = C.sync and C.sync(); return y and y.wire() or nil end,      -- 看同一场的画面；多人模块只从 hooks 里取
    poseRecv = function(from, pkt) local y = C.sync and C.sync(); if y then y.poseRecv(from, pkt) end end,
    roomCfg = {      -- 换房主时沿用
        { "best", get = function() return (N.cfg()) end, set = function(v) setting("best", tostring(v)) end },
        { "call", get = function() local _, c = N.cfg(); return c and 1 or 0 end, set = function(v) setting("call", tostring(v)) end },
    },
    tools = function(items, T_, mode)      -- 房间面板：开局前选角色、套组、编队
        if mode == "trio" and N.openRoom and not N.active() then items[#items + 1] = { label = (T_ or T)("角色与编队", "ROLE & TEAM"), act = N.openRoom } end
    end,
    away = function() return N.done == true and TT.trial() == true end,
    waitPlay = function(T_)      -- 12-29 用户：三阵对决也列出来。单人那局和自走棋共用一份存档，让位由自走棋的 solo / soloLeave 管
        if not N.openSetup then return nil end
        local s = C.soloOn() and C.state()
        if s and not s.trio then return nil end
        if s then return { label = T_("返回三阵对决", "Back to Triple Clash"), short = T_("返回棋局", "Back"), on = true, act = N.openSetup } end
        return { label = T_("等人时玩三阵对决", "Play Triple Clash"), short = T_("三阵对决", "Clash"), act = N.openSetup }
    end,
    noReady = function()
        if not N.active() and TT.trial() and not C.soloOn() then return T("请先返回自己的存档", "RETURN TO YOUR SAVE FIRST"), "" end
        if ROY.SAVE and ROY.SAVE.blocked then return ROY.SAVE.blocked() end
    end,
    forceFlags = { std = false, bal = false, med = true, stg = false, sycd = false, ctr = true, npos = true, gcd = false, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 100, ab = false }, forceRes = { acc = 0, accn = 6, accban = "-", dif = 0 }, noRes = true,
    rulesShow = function() return { pvp = false } end,
    quickEntries = function(T_)
        T_ = T_ or T
        local t = {}
        if N.openSetup then t[1] = { key = "trio_solo", title = T_("三阵对决（单人）", "TRIPLE CLASH (SOLO)"), match = function() return false end, hostAct = N.openSetup, note = T_("对阵电脑", "Against a computer") } end
        t[#t + 1] = { key = "trio_room", size = 2, title = T_("三阵对决（双人）", "TRIPLE CLASH (2 PLAYERS)"), match = function(tg) return tg ~= nil and tg.m == "trio" end,
                      open = function(tg) return (tonumber(tg and tg.n) or 1) < 2 end }
        return t
    end,
}
N.tools = N.hooks.tools      -- 多人模块从玩法自己身上取这个（MODEX.each），放在 hooks 里不会被调
return N
end
