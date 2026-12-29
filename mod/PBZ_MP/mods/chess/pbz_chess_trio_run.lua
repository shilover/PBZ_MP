-- pbz_chess_trio_run.lua —— 「三阵对决」的一场：选角色和套组 → 布阵 → 锁定 → 侦察（放技能、换组、识破）→ 三组依次打 → 结算（docs/AUTOCHESS_SCOUT.md）
-- 进出临时存档、藏自己、退出、让位都是 pbz_chess 的（C），这里只管 S.trio 的这一局怎么往下走。单人对电脑；联机时 S.net = pbz_chess_trio_net 给的线，
-- 每一步等两边都到（锁定 / 确认 / 继续）；每组由一台真打、另一台照着摆（ST.sync），战果只认真打的那台，两人轮流
-- D = require("pbz_chess_trio_run")({ Q, SC, R, ST, T, out, say, clock, rnd, book })
return function(o)
local Q, SC, R, ST, T, out, clock = o.Q, o.SC, o.R, o.ST, o.T, o.out, o.clock
local rnd, B = o.rnd or math.random, o.book
local D = { Q = Q, SC = SC, DEPLOY_MAX = 30.0, GAP = 5.6, CLEAR_AT = 5.4, RESULT = 15.0, BOTK = 6, WAIT = 30.0, PICK = 30.0, OPEN = { pick = true, plan = true, scout = true, result = true, over = true } }      -- OPEN = 要自己弹出面板的阶段
local function say(a, b, sec) if o.say then o.say(a, b, sec) end end
local function gname(g) return T(Q.GROUPS[g][1], Q.GROUPS[g][2]) end
D.gname = gname

-- ---------------------------------------------------------------- 开场
local function side(roster, role, kit) return { roster = roster, role = role, kit = kit, sk = SC.skills(role, kit), army = Q.empty(), used = {}, notes = {}, casts = 0, wins = 0 } end
-- 联机：先进场等人（lobby），对方的编队、角色到了再 D.meet
function D.online(net, name)
    return { trio = true, phase = "load", round = 0, serial = 0, log = {}, net = net, me = side(B.roster(), (B.duel()), "none"), foe = { name = name, wins = 0 } }
end
function D.refund(S) B.refund(S.paid); S.paid = nil end      -- 没打成（对方没反应、版本不同、单人时被房间里的对局叫走）：套组的钱退回
function D.meet(S, p, best, call, seed, flip)      -- p = { roster }，角色和套组等他选完才知道；flip：抽签时两边要相反
    S.foe.roster = p.roster
    S.best, S.call, S.need, S.seed, S.flip = best, call, best // 2 + 1, seed, flip
    out("三阵对决：对手 %s 到场，%d 局制", tostring(S.foe.name), best)
    D.choose(S)
end
-- 开局先选角色和套组（12-29 用户）：定了就扣这一场的残页，这一场不能再换；到点按正选着的算
function D.choose(S) S.phase, S.till = "pick", clock() + D.PICK end
function D.pick(S)
    if S.me.chosen then return end
    local role, kit = B.duel()
    S.paid = B.payKit(kit)
    S.me = side(S.me.roster, role, kit)
    S.me.chosen = true
    out("三阵对决：角色 %s、套组 %s，花残页 %d", role, kit, S.paid)
    if S.net then S.net.pick(role, kit) else D.plan(S) end
end
function D.new()
    local role, _, best, call = B.duel()
    local i = 1 + math.floor(rnd() * #R.BOTS)
    local def = R.BOTS[i]
    local S = { trio = true, phase = "load", round = 0, best = best, call = call, need = best // 2 + 1, serial = 0, log = {},
        me = side(B.roster(), role, "none"), foe = side(def.roster, SC.ROLES[1 + math.floor(rnd() * #SC.ROLES)].id, "xingjiao") }
    S.foe.def, S.seed = def, math.floor(rnd() * 1e9)
    return S
end
function D.ids(S)      -- 要读哪些蓝图
    local t = {}
    for _, p in ipairs({ S.me, S.foe }) do for _, id in ipairs(p.roster) do t[#t + 1] = id end end
    return R.needs(t)
end
function D.foeName(S) return S.foe.name or T(S.foe.def.name, S.foe.def.en) end
function D.left(S) return S.till and math.max(0.0, S.till - clock()) or 0.0 end
function D.gift(p) return SC.ROLE[p.role].gift end
function D.casts(p)      -- 这一局能放几个技能：每个一场只有一次，剩得不够就只有那么多
    local n = p.casts or 0
    for _, v in ipairs(p.sk or {}) do if not p.used[v.id] then n = n + 1 end end
    return math.min(D.gift(p).casts or Q.CASTS, n)
end
function D.shift(p) return D.gift(p).shift or Q.SHIFT end      -- 锁定后几只换组
function D.money(S) return Q.money(S.base, S.me.army) end

-- ---------------------------------------------------------------- 布阵
function D.plan(S)
    S.round, S.phase, S.till = S.round + 1, "plan", clock() + Q.PLAN
    S.base, S.res, S.g, S.end_ = Q.MONEY[S.best][S.round], {}, 0, nil
    for _, p in ipairs({ S.me, S.foe }) do p.last, p.army, p.lock, p.guess, p.hit, p.casts, p.notes = p.army, Q.empty(), nil, nil, nil, 0, {}; p.ready, p.done, p.next = nil, nil, nil end
    local function lie(p, q) p.lieAt = D.gift(p).lie and 1 + math.floor(rnd() * D.casts(q)) or nil end
    lie(S.me, S.foe); lie(S.foe, S.me)      -- 对手第几次探查给假的
    if not S.net then S.foe.army = Q.gen(rnd, S.foe.roster, S.base, D.BOTK) end
    out("三阵对决：第 %d 局布阵，军费 %d，比分 %d : %d", S.round, S.base, S.me.wins, S.foe.wins)
end
-- 改自己的阵：布阵时随便改，锁定后只能换组。new = Q.put / move / drop / star 给的新阵容
function D.planning(S) return S.phase == "plan" and not S.me.ready end      -- 联机：锁定了就等对方，不能再改
function D.edit(S, new)
    local ok, why
    if D.planning(S) then ok, why = Q.check(new, S.me.roster, S.base)
    elseif S.phase == "scout" and not S.me.done then ok, why = Q.checkEdit(S.me.lock, new, S.me.roster, D.shift(S.me))
    else return false, "phase" end
    if ok then S.me.army = new end
    return ok, why
end
function D.shifted(S) return S.me.lock and Q.shifted(S.me.lock, S.me.army) or 0 end
function D.undo(S) if S.phase == "scout" and not S.me.done then S.me.army = Q.copy(S.me.lock) end end
function D.auto(S)      -- 自动布阵：再点一次换一套
    if D.planning(S) then S.me.army = Q.gen(rnd, S.me.roster, S.base, D.BOTK) end
end
function D.reuse(S)      -- 沿用上一局的
    if not D.planning(S) or not S.me.last or Q.count(S.me.last) == 0 then return false end
    S.me.army = Q.copy(S.me.last)
    return true
end
function D.clear(S) if D.planning(S) then S.me.army = Q.empty() end end

-- ---------------------------------------------------------------- 侦察
local function mark(p, sk, arg, m, key) p.notes[#p.notes + 1] = { sk = sk, arg = arg, m = m, key = key } end
local function ask(S, p, q, sk, arg)      -- p 探 q
    local key, m = sk.ask(q.lock, arg)
    p.used[sk.id], p.casts = true, p.casts + 1
    if q.lieAt == p.casts then      -- 假账：照 q 可能摆出来的另一套阵容答，答案一定和真的不一样
        for _ = 1, 60 do
            local a = Q.gen(rnd, q.roster, S.base, 1)
            local k, w
            if a then k, w = sk.ask(a, arg) end
            if k and w and k ~= key then out("三阵对决：假账——「%s」真的是 %s，答 %s", sk.name, key, k); key, m = k, w; break end
        end
    end
    mark(p, sk, arg, m, key)
    return key, m
end
local function scout(S) S.phase, S.till = "scout", clock() + Q.SCOUT end
function D.lied(q, v) return q.lock ~= nil and v.key ~= nil and v.sk.ask(q.lock, v.arg) ~= v.key end      -- 这条答案是不是假的（结算时才知道对方锁定的阵容）
function D.lock(S)
    local me, foe = S.me, S.foe
    if not Q.full(me.army) then      -- 时间到了还有空着的组
        local full = Q.fill(me.army, me.roster, S.base)
        out("三阵对决：自动补上 %d 只", Q.count(full) - Q.count(me.army))
        me.army = Q.full(full) and full or Q.gen(rnd, me.roster, S.base, 1)
    end
    if S.net then me.lock, me.ready = Q.copy(me.army), true; S.net.pass(S.round, "l"); return end      -- 等对方也锁定
    for _, p in ipairs({ me, foe }) do p.lock, p.done = Q.copy(p.army), nil end
    scout(S)
    -- 电脑：随机放两个没放过的技能，按答案改阵、识破
    local seen, left = {}, {}
    for _, sk in ipairs(foe.sk) do if not foe.used[sk.id] then left[#left + 1] = sk end end
    for _ = 1, math.min(D.casts(foe), #left) do
        local sk = table.remove(left, 1 + math.floor(rnd() * #left))
        local arg = SC.randomArg(sk, rnd, me.roster)
        seen[#seen + 1] = { ask = function(a) return (sk.ask(a, arg)) end, key = ask(S, foe, me, sk, arg) }
    end
    foe.mind = coroutine.create(function()
        local a, g, n = Q.think(rnd, foe.lock, foe.roster, S.base, me.roster, seen, nil, S.call, coroutine.yield, D.shift(foe))
        foe.army, foe.guess, foe.done = a, S.call and g or nil, true
        out("三阵对决：锁定；对手探了 %d 次、剩 %d 种可能、换组 %d 只、猜第 %s 组", #seen, n, Q.shifted(foe.lock, a), tostring(foe.guess))
    end)
end
function D.mull(S, all)      -- 电脑想一会儿；all = 马上想完
    local foe = S.foe
    repeat
        if not foe.mind then return end
        local ok, e = coroutine.resume(foe.mind)
        if not ok then out("!! 三阵对决：电脑没想出来：%s", tostring(e)); foe.done = true end      -- 那就用锁定的原样
        if foe.done then foe.mind = nil end
    until not all
end
function D.canCast(S, sk) return S.phase == "scout" and not S.me.done and not S.me.used[sk.id] and S.me.casts < D.casts(S.me) end
local function lastCast(S) if S.me.casts >= D.casts(S.me) then S.till = math.max(S.till, clock() + Q.LAST) end end      -- 放完最后一个，留点时间换组
function D.cast(S, id, arg)
    local sk
    for _, v in ipairs(S.me.sk) do if v.id == id then sk = v end end
    if not sk then return false, "id" end
    if S.phase ~= "scout" or S.me.done then return false, "phase" end
    if S.me.used[id] then return false, "used" end
    if S.me.casts >= D.casts(S.me) then return false, "casts" end
    if not SC.valid(sk, arg, S.foe.roster) then return false, "arg" end
    if S.net then      -- 对方的机器算答案，只传答案回来
        S.me.used[id], S.me.casts = true, S.me.casts + 1
        mark(S.me, sk, arg, {})
        lastCast(S)
        S.net.ask(S.round, id, SC.argText(arg))
        return true
    end
    local key = ask(S, S.me, S.foe, sk, arg)
    lastCast(S)
    out("三阵对决：放「%s」→ %s", sk.name, key)
    return true
end
function D.answer(S, id, arg)      -- 联机：对方探我。不合规矩的 = nil
    local foe, sk = S.foe, nil
    for _, v in ipairs(foe.sk) do if v.id == id then sk = v end end
    if not sk or not S.me.lock or foe.used[id] or foe.casts >= D.casts(foe) or not SC.valid(sk, arg, S.me.roster) then return nil end
    return (ask(S, foe, S.me, sk, arg))
end
function D.told(S, id, key)      -- 联机：我问的有答案了
    for _, v in ipairs(S.me.notes) do
        if v.sk.id == id and not v.key then
            v.key, v.m = key, v.sk.read(key, v.arg) or { all = { v.sk.name .. "：无结果", v.sk.en .. ": no answer" } }
            out("三阵对决：放「%s」→ %s", v.sk.name, key)
        end
    end
end
function D.guess(S, g) if S.call and S.phase == "scout" and not S.me.done then S.me.guess = S.me.guess ~= g and g or nil end end      -- 再点一次取消

-- ---------------------------------------------------------------- 开打
local function follow(S, why)      -- 我是照着摆的，画面断了：收掉，等对面报战果
    out("三阵对决：第 %d 局%s 看不到对面了（%s），等战果", S.round, Q.GROUPS[S.g][1], why)
    S.phase, S.holdTill = "hold", clock() + R.FIGHT + D.DEPLOY_MAX * 2 + D.WAIT
    ST.clear("画面断了")
end
local function deploy(S)
    local g = S.g
    local a, b = S.me.army[g], S.foe.army[g]
    S.phase, S.at, S.serial, S.role, S.repAt = "deploy", clock(), S.serial + 1, nil, nil
    if S.net then
        local y, n = S.net.sync(S.round, g), S.serial
        S.role = y.role
        y.done, y.lost = function() end, function(why) if S.serial == n and (S.phase == "deploy" or S.phase == "fight") then follow(S, why) end end
        if S.tries == 0 then ST.clear("换一组"); ST.sync.begin(y) end      -- 重摆的那次对面已经断了，自己打完报过去
    end
    ST.deploy({ a = Q.toBoard(a), b = Q.toBoard(b) }, { shift = 0.5, tally = { a = Q.tally(a), b = Q.tally(b) },
        boost = { a = S.me.hit and S.me.guess == g and Q.BOOST or 1.0, b = S.foe.hit and S.foe.guess == g and Q.BOOST or 1.0 } })
end
local function nextGroup(S)
    S.g, S.tries = S.g + 1, 0
    local g, x, y = S.g, S.me.guess == S.g, S.foe.guess == S.g
    local t = {}
    if x then t[#t + 1] = S.me.hit and T("识破成功 · 己方伤害 +40%", "Read right · your damage +40%") or T("识破失败", "Read wrong") end
    if y and S.foe.hit then t[#t + 1] = T("被对手识破 · 对方伤害 +40%", "They read you · their damage +40%") end
    say(gname(g), table.concat(t, "    "), 4.0)
    deploy(S)
end
local function reveal(S)      -- 两边都定了：看识破，开打
    S.me.hit, S.foe.hit = Q.hit(S.foe.army, S.me.guess), Q.hit(S.me.army, S.foe.guess)
    out("三阵对决：换组 %d 只；自己猜第 %s 组 %s，对手猜第 %s 组 %s", D.shifted(S), tostring(S.me.guess), tostring(S.me.hit), tostring(S.foe.guess), tostring(S.foe.hit))
    nextGroup(S)
end
local over
local function onward(S) if S.me.wins >= S.need or S.foe.wins >= S.need then over(S) else D.plan(S) end end
function D.ready(S)      -- 主按钮：锁定阵容 / 确认开战 / 继续
    if S.phase == "pick" then D.pick(S); return true end
    if S.net and (S.phase == "plan" and S.me.ready or S.phase == "scout" and S.me.done or S.phase == "result" and S.me.next) then return true end      -- 已经在等对方
    if S.phase == "plan" then
        if not Q.full(S.me.army) then return false, "empty" end
        D.lock(S)
    elseif S.phase == "scout" then
        D.mull(S, true)
        S.me.done = true
        if S.net then S.net.pass(S.round, "d") else reveal(S) end
    elseif S.phase == "result" then
        if S.net and S.me.wins < S.need and S.foe.wins < S.need then S.me.next = true; S.net.pass(S.round, "n") else S.till = clock() end
    else return false, "phase" end
    return true
end
local function groupEnd(S, win, ra, rb, why)      -- 一组只结一次
    if S.phase == "gap" then return end
    local g = S.g
    local late = ra > 0 and rb > 0      -- 两边都还有人站着 = 时间到才判的（两台机器一样）
    S.res[g] = { win = win, ra = ra, rb = rb, late = late }
    out("三阵对决：第 %d 局%s %s（%.2f 对 %.2f，%s）", S.round, Q.GROUPS[g][1], win, ra, rb, why)
    ST.finish(win)
    S.phase, S.doneAt, S.till = "gap", clock(), clock() + D.GAP
    local got = win == "a" and T("胜", "WON") or win == "b" and T("负", "LOST") or T("平", "DRAW")
    if not late then say(gname(g), got) return end
    local by = string.format(T("剩余生命 %d%% : %d%%", "Life left %d%% : %d%%"), math.floor(ra * 100 + 0.5), math.floor(rb * 100 + 0.5))
    if win ~= "draw" and Q.groupWin(ra, rb, 0, 0) == "draw" then by = win == "a" and T("剩余生命相当，己方花费较低", "Equal life left, you spent less") or T("剩余生命相当，对手花费较低", "Equal life left, they spent less") end
    say(gname(g) .. T(" · 时间到 · ", " · TIME UP · ") .. got, by, 4.0)
end
local function settle(S, ra, rb, why) groupEnd(S, Q.groupWin(ra, rb, Q.spent(S.me.army[S.g]), Q.spent(S.foe.army[S.g])), ra, rb, why) end
-- 这台机器打完了。联机：我是真打的，报给对方（用千分数，两台机器得数一样）
local function judge(S, ra, rb, why)
    if not S.net then settle(S, ra, rb, why); return end
    local a, b, s = math.floor(ra * 1000 + 0.5), math.floor(rb * 1000 + 0.5), ST.status()
    S.net.report(S.round, S.g, a, b)
    ST.sync.finish(a == b and "draw" or a > b and "a" or "b", s and s.a.alive or 0, s and s.b.alive or 0)
    settle(S, a / 1000, b / 1000, why .. "，我真打")
end
local function failed(S, why)      -- 没刷出来：重来一次，还不行按战力判
    ST.clear("没摆好")
    if S.tries == 0 then S.tries = 1; out("!! 三阵对决：%s，重摆一次", why); deploy(S); return end
    local pa, pb = Q.power(S.me.army[S.g]), Q.power(S.foe.army[S.g])
    judge(S, pa >= pb and 1.0 or 0.0, pa >= pb and 0.0 or 1.0, why .. "，按战力判")
end
local function roundEnd(S)
    local me, foe = S.me, S.foe
    local win, by = Q.verdict(S.res, Q.cost(me.army), Q.cost(foe.army), S.seed + S.round)
    if by == "coin" and S.flip then win = win == "a" and "b" or "a" end      -- 两台机器抽的是同一支签
    local w = win == "a" and me or foe
    w.wins = w.wins + 1
    S.end_ = { win = win, by = by }
    S.log[S.round] = win
    S.phase, S.till = "result", clock() + D.RESULT
    out("三阵对决：第 %d 局 %s（%s），比分 %d : %d", S.round, win, by, me.wins, foe.wins)
end
function over(S)
    S.phase, S.till, S.win = "over", nil, S.me.wins >= S.need
    S.pages, S.daily = B.prizeDuel(S.win)
    out("三阵对决：结束，%s，%d : %d", S.win and "胜" or "负", S.me.wins, S.foe.wins)
end
D.close = over
function D.settled(S) return S.phase == "over" or S.need ~= nil and (S.me.wins >= S.need or S.foe.wins >= S.need) end      -- 胜负已定，对手走了也不改
-- 联机提前结束：left = 对手走了（算我赢），quit = 我弃权，其余 = 作废（对方没反应、版本不同）
function D.stop(S, why)
    if S.phase == "over" then return end
    ST.clear("提前结束")
    ST.hud(nil)
    S.phase, S.till, S.why, S.win, S.pages, S.daily = "over", nil, why, why == "left", 0, 0
    if why == "left" and S.round > 0 then S.pages, S.daily = B.prizeDuel(true) elseif why ~= "quit" then D.refund(S) end
    out("三阵对决：提前结束（%s），%d : %d", why, S.me.wins, S.foe.wins)
end
function D.onGold(S, sd)      -- 山贼的打劫：这里没有金币，换成给全组回气
    for _, m in ipairs(ST.K.list) do if m.side == sd and not m.dead and m.k then m.k.en = math.min(ST.K.FULL, m.k.en + 20.0) end end
end
-- 每 0.25 秒一次（C.step 里，场地已经走过一步）
function D.step(S)
    local tn = clock()
    local late = S.net and S.till and tn >= S.till + D.WAIT
    if S.phase == "lobby" then return
    elseif S.phase == "pick" then
        if not S.me.chosen then if tn >= S.till then D.pick(S) end return end
        local v = S.net.picked()
        if v then
            local name = S.foe.name
            S.foe = side(S.foe.roster, v.role, v.kit)
            S.foe.name = name
            D.plan(S)
        elseif late then D.stop(S, "silent") end
        return
    elseif S.phase == "plan" then
        if not S.me.ready then if tn >= S.till then D.lock(S) end
        elseif S.net.passed(S.round, "l") then scout(S)
        elseif late then D.stop(S, "silent"); return end
    elseif S.phase == "scout" and S.net then
        if not S.me.done then if tn >= S.till then D.ready(S) end
        elseif S.net.passed(S.round, "d") then      -- 都定了才亮阵容，先亮的不吃亏
            S.net.show(S.round, S.me)
            local v = S.net.shown(S.round)
            if v then
                if not (Q.full(v.lock) and Q.check(v.lock, S.foe.roster, S.base) and Q.checkEdit(v.lock, v.army, S.foe.roster, D.shift(S.foe))) then out("!! 三阵对决：对方的阵容不合规矩"); D.stop(S, "bad"); return end
                S.foe.lock, S.foe.army, S.foe.guess = v.lock, v.army, S.call and v.guess or nil
                local lies = D.gift(S.foe).lie and 1 or 0      -- 假账允许一条
                for _, n in ipairs(S.me.notes) do if D.lied(S.foe, n) then lies = lies - 1; if lies < 0 then out("!! 三阵对决：「%s」的答案和亮出来的阵容对不上（%s）", n.sk.name, n.key) end end end
                reveal(S)
            elseif late then D.stop(S, "silent"); return end
        elseif late then D.stop(S, "silent"); return end
    elseif S.phase == "scout" then if tn >= S.till then D.ready(S) else D.mull(S) end
    elseif S.role == "rep" and (S.phase == "deploy" or S.phase == "fight" or S.phase == "hold") then      -- 照着摆的：什么时候开打、谁赢都听对面
        local f = S.net.reported(S.round, S.g)
        if f then
            S.repAt = S.repAt or tn
            if tn - S.repAt >= 0.4 or S.phase == "hold" then settle(S, f.rb / 1000, f.ra / 1000, "对面真打") end      -- 留半拍，让最后一只先倒下
        elseif S.phase == "hold" then if tn >= S.holdTill then D.stop(S, "silent"); return end
        elseif S.phase == "deploy" then
            if ST.phase() == "fight" then S.phase = "fight" elseif tn - S.at > D.DEPLOY_MAX then follow(S, "摆阵超时") end
        end
    elseif S.phase == "deploy" then
        local p, s = ST.phase(), ST.status()
        if p == "wait" then
            if s.a.alive == 0 or s.b.alive == 0 then failed(S, "没刷出来") else ST.start() end
        elseif p == "fight" then S.phase = "fight"
        elseif tn - S.at > D.DEPLOY_MAX then failed(S, "摆阵超时") end
    elseif S.phase == "gap" then
        if S.doneAt and tn - S.doneAt >= D.CLEAR_AT then S.doneAt = nil; ST.clear("一组结束") end
        if tn >= S.till then if Q.decided(S.res) then roundEnd(S) else nextGroup(S) end end
    elseif S.phase == "result" then
        if S.me.next then
            if S.net.passed(S.round, "n") then onward(S) elseif late then D.stop(S, "silent"); return end
        elseif tn >= S.till then
            if S.net then D.ready(S) end
            if not S.me.next then onward(S) end
        end
    end
    if S.phase == "fight" or S.phase == "deploy" and ST.phase() == "wake" then
        local s = ST.status()
        if s.sec >= R.RAGE and S.raged ~= S.serial then S.raged = S.serial; say(T("决战", "SHOWDOWN"), T("双方伤害提升至三倍", "ALL DAMAGE TRIPLED")) end
        if s.sec >= R.RAGE2 and S.raged2 ~= S.serial then S.raged2 = S.serial; say(T("决战", "SHOWDOWN"), T("双方伤害提升至六倍", "ALL DAMAGE x6")) end
        if S.role == "rep" then
        elseif s.a.alive == 0 or s.b.alive == 0 then judge(S, s.a.alive > 0 and math.max(0.01, s.a.ratio) or 0.0, s.b.alive > 0 and math.max(0.01, s.b.ratio) or 0.0, string.format("%.1f 秒", s.sec))      -- 只剩召出来的也算赢
        elseif s.sec >= R.FIGHT then judge(S, s.a.ratio, s.b.ratio, "时间到") end
    end
end
function D.bug(S)      -- 交战时顶上的比分条：三阵比的是胜场
    local ph = S.phase
    if ph ~= "deploy" and ph ~= "fight" and ph ~= "hold" and ph ~= "gap" then return nil end
    local marks = {}      -- 三组各自的胜负：{ 字, 哪种 }；now = 正在打，next = 还没打
    for g = 1, 3 do
        local r = S.res[g]
        local k = r and r.win or g == S.g and "now" or "next"
        marks[g] = { gname(g) .. "  " .. (k == "a" and T("胜", "WON") or k == "b" and T("负", "LOST") or k == "draw" and T("平", "DRAW") or k == "now" and T("交战", "NOW") or T("待战", "NEXT")), k }
    end
    local s = ST.status()
    local function one(name, p, w) return { name = name, num = p.wins, max = S.need, alive = s and T("存活 ", "ALIVE ") .. w.alive or "", tip = T("先胜 " .. S.need .. " 局", "FIRST TO " .. S.need) } end
    return { l = one(T("己方", "YOU"), S.me, s and s.a), r = one(D.foeName(S), S.foe, s and s.b), top = T(string.format("第 %d 局 · ", S.round), string.format("GAME %d · ", S.round)) .. gname(S.g), marks = marks,
             mid = ph == "fight" and s and tostring(math.ceil(math.max(0, R.FIGHT - s.sec))) or ph == "hold" and "…" or ph == "gap" and (S.res[S.g].win == "a" and T("胜", "WON") or S.res[S.g].win == "b" and T("负", "LOST") or T("平", "DRAW")) or "VS", hot = ph == "fight" and s and s.sec >= R.RAGE or ph == "gap" and S.res[S.g].win == "b" }
end
function D.hud(S)
    local ph = S.phase
    if ph == "lobby" then return T("等待对手进入场地", "WAITING FOR YOUR OPPONENT") end
    if D.OPEN[ph] or ph == "load" then return nil end
    local head = T(string.format("第 %d 局  %d : %d    ", S.round, S.me.wins, S.foe.wins), string.format("GAME %d  %d : %d    ", S.round, S.me.wins, S.foe.wins)) .. gname(S.g)
    if ph == "hold" then return head .. "    " .. T("等待对手战场结束", "WAITING FOR THEIR ARENA") end
    local s = ST.status()
    if ph == "deploy" or not s then return head end
    return head .. string.format("    %s %d : %d %s", T("己方", "YOU"), s.a.alive, s.b.alive, D.foeName(S)) .. (ph == "fight" and string.format("    %s%d", s.sec >= R.RAGE and T("决战 ", "SHOWDOWN ") or "", math.ceil(math.max(0, R.FIGHT - s.sec))) or "")
end
return D
end
