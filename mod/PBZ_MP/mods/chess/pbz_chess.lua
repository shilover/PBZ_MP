-- pbz_chess.lua —— 自走棋的一局：读棋子 → 准备 → 摆阵开战 → 结算 → 下一回合（docs/AUTOCHESS.md）。单人对两个电脑
-- 碰游戏的都在 pbz_chess_stage；规则在 pbz_chess_rules；界面在 pbz_chess_ui。
-- C = require("pbz_chess")({ R, ST, TT, T, out, notice, clock, rnd, matchOn, busy, uiBusy, moving })
return function(o)
local R, ST, TT, T, out, clock = o.R, o.ST, o.TT, o.T, o.out, o.clock
local C = { DEPLOY_MAX = 30.0, RESULT = 6.0, CLEAR_AT = 5.4, UI_WAIT = 20.0, QUIT_RETRY = 10.0, on = false }
local S                 -- 这一局
local rnd = o.rnd or math.random
local function say(a, b, sec) if o.notice then pcall(o.notice, a, b or "", sec or 3.0) end end
function C.state() return S end
function C.left() return S and S.till and math.max(0.0, S.till - clock()) or nil end

function C.can()
    if S then return false, T("自走棋已开始", "ALREADY RUNNING") end
    if o.matchOn and o.matchOn() then return false, T("房间对局进行中", "A MATCH IS RUNNING IN YOUR ROOM") end
    if o.busy then local b = o.busy(); if b then return false, b end end      -- 横版 / 2P 占着场地
    return true
end
-- 不在临时存档里先切过去，读完自动开始
function C.play(kind)      -- kind = "trio"：三阵对决
    local ok, why = C.can()
    if not ok then say(T("无法开始", "CAN'T START"), why); return false end
    C.kind = kind == "trio" and o.trio and "trio" or nil
    if TT.ready() then return C.begin() end
    C.want = clock()
    local went = TT.enter({ name = T("自走棋", "AUTO CHESS"), onLoaded = function() C.go = true end })
    if not went then C.want = nil end
    return went
end
-- 联机：不看房间在不在打，直接切过去（N.tick 叫的）
function C.enter()
    C.kind = nil
    C.want = clock()
    if not TT.enter({ name = T("自走棋", "AUTO CHESS"), onLoaded = function() C.go = true end }) then C.want = nil end
end
local function bots()
    local t = {}
    local key = math.floor(rnd() * 1e9)      -- 每局不一样
    for i = 1, R.SOLO_BOTS do t[i] = { def = R.BOTS[i], i = i, key = key, hp = R.HP } end
    return t
end
local function newGame()
    local B = o.book
    S = { phase = "load", round = 0, P = R.new(rnd, B and B.roster()), bots = bots(), hist = {}, serial = 0 }
    S.P.plan = B and B.plan() or {}
end
ST.onGold = function(side, n) if S and S.trio then return o.trio.onGold(S, side) end if S and side == "a" then S.P.gold = S.P.gold + n; say(T(string.format("金币 +%d", n), string.format("GOLD +%d", n)), "") end end
function C.begin()
    local ok, why = ST.open()
    if not ok then out("!! 自走棋：开不了：%s", tostring(why)); say(T("无法开始", "CAN'T START"), T("角色尚未就绪", "CHARACTER NOT READY")); return false end
    C.on, TT.quiet, C.solo, C.out = true, true, C.net == nil, nil
    if C.net and C.net.trio then return C.lobby(C.net) end
    if C.kind == "trio" and not C.net then return C.trio() end
    newGame()
    local ids = {}
    for _, id in ipairs(S.P.roster) do ids[#ids + 1] = id end
    for i = 1, C.net and #R.BOTS or R.SOLO_BOTS do for _, id in ipairs(R.BOTS[i].roster) do ids[#ids + 1] = id end end
    local me = S
    ST.preload(R.needs(ids), function() if S == me then if C.net then S.phase = "lobby" else C.prep() end end end)
    out("自走棋：开局")
    return true
end
function C.trio(again)      -- 三阵对决：开新的一场。从开始页进来的刚选过角色，直接打；「再来一场」先选
    S = o.trio.new()
    local me = S
    ST.preload(o.trio.ids(S), function() if S == me then (again and o.trio.choose or o.trio.pick)(S) end end)
    out("三阵对决：开场，%d 局制，对手 %s", S.best, S.foe.def.id)
    return true
end
function C.lobby(net)      -- 三阵对决联机：进场等对手，之后 pbz_chess_trio_net 接着走
    S = o.trio.online(net.link, net.foeName())
    local me = S
    ST.preload(R.needs(S.me.roster), function() if S == me and S.phase == "load" then S.phase = "lobby" end end)
    out("三阵对决：联机进场")
    return true
end
function C.board(bot, round) return R.botBoard(bot.bot or bot, round) end
function C.more(ids) ST.more(R.needs(ids)) end
local function alive() local t = {}; for i, b in ipairs(S.bots) do if b.hp > 0 then t[#t + 1] = i end end return t end
function C.prep()
    S.round = S.round + 1
    if S.round > 1 then
        local t = {}
        for _, b in ipairs(S.bots) do if b.hp > 0 then t[#t + 1] = C.board(b, S.round - 1) end end
        S.P.taken = R.crowd(t)      -- 撞车：别人场上的，自己就难刷到
        R.income(S.P)
    end
    local a = alive()
    S.foe = a[(S.round - 1) % #a + 1]      -- 轮着打
    S.phase, S.till, S.res, S.ready = "prep", clock() + R.PREP, nil, false
    out("自走棋：第 %d 回合，对手 %s；金币 %d、人口 %d、生命 %d", S.round, S.bots[S.foe].def.id, S.P.gold, R.pop(S.P.xp), S.P.hp)
end
function C.sync() return ST.sync end
function C.ready() if S and S.phase == "prep" then S.ready = true; if C.net then C.net.ready() end end end
function C.plain(n) return n and (tostring(n):gsub("（%d+号）$", ""):gsub(" %(#%d+%)$", "")) or nil end      -- 多人模块给的名字带「（1号）」，这里不要
function C.nameOf(b) return b.name or T(b.def.name, b.def.en) end
function C.foeName()      -- 这回合打谁；昵称太长截到 10 个字
    local b = S and S.bots[S.foe]
    if not b then return T("对手", "FOE") end
    local s = C.nameOf(b)
    local cut = utf8.len(s) and utf8.len(s) > 10 and utf8.offset(s, 11)
    return cut and s:sub(1, cut - 1) .. "…" or s
end
function C.peek(b) if C.net and b.pid then return C.net.peek(b) end return C.board(b, S.round) end      -- 界面上看到的对手阵容
function C.netRound(round)      -- 联机：房主开了新的一回合
    ST.clear("新的一回合")
    if S.round > 0 then S.P.taken = C.net.crowd(); for _ = S.round + 1, round do R.income(S.P) end end
    S.round, S.phase, S.res, S.ready, S.sent, S.doneAt = round, "prep", nil, false, nil, nil
end
local function copy(b) local t = {}; for c, u in pairs(b) do t[c] = { id = u.id, star = u.star } end return t end
local function role() return ST.sync and ST.sync.role() or nil end
function C.fight(foe, sync)      -- foe = 联机时对手的阵容；sync = 真人对真人看同一场（pbz_chess_sync 的 begin）
    local n = R.fill(S.P)
    if n > 0 then out("自走棋：自动补上 %d 只", n) end
    local a, b = copy(S.P.board), copy(foe or C.board(S.bots[S.foe], S.round))
    S.serial, S.fought, S.phase, S.till, S.at = S.serial + 1, false, "deploy", nil, clock()
    S.hp0 = { S.P.hp, S.bots[S.foe] and S.bots[S.foe].hp or 0 }      -- 比分条：这一场开打前两边的生命
    if not next(a) then C.finish("b", 0, R.count(b), "没有棋子"); return end
    say(T("对阵 ", "VS ") .. C.foeName(), T("生命 ", "Life ") .. tostring(S.bots[S.foe] and S.bots[S.foe].hp or ""))
    if ST.phase() then ST.clear("换一场") end
    if sync and ST.sync then
        sync.done = function(win, la, lb) if S then C.finish(win, la, lb, "对面打完了") end end
        ST.sync.begin(sync)
    end
    ST.deploy({ a = a, b = b })
end
-- 一回合只结一次：win = "a" / "b" / "draw" / "void"（刷不出来，不扣）
function C.finish(win, la, lb, why)
    if S.phase == "result" or S.phase == "over" then return end
    local P, foe = S.P, S.bots[S.foe]
    if ST.sync then ST.sync.finish(win, la, lb) end      -- 我真打的：告诉对面
    local hurt, hit = 0, 0
    if win == "b" or win == "draw" then hurt = R.loss(S.round, win == "b" and lb or 0); P.hp = math.max(0, P.hp - hurt) end
    if C.net then C.net.result(S.round, P.hp, win, la)      -- 别人的命归房主算
    elseif win == "a" or win == "draw" then hit = R.loss(S.round, win == "a" and la or 0); foe.hp = math.max(0, foe.hp - hit) end
    for i, b in ipairs(S.bots) do      -- 没轮到的那个打自己阵容的影子，直接算
        if not C.net and i ~= S.foe and b.hp > 0 and win ~= "void" then
            local w, left = R.quick(C.board(b, S.round), next(P.board) and P.board or C.board(foe, S.round), rnd)
            if w == "b" then b.hp = math.max(0, b.hp - R.loss(S.round, left)) end
        end
    end
    for _, b in ipairs(S.bots) do if b.hp <= 0 and not b.outAt then b.outAt = S.round end end
    S.res = { win = win, la = la, lb = lb, hurt = hurt, hit = hit }
    S.hist[S.round] = win
    S.res.to = math.max(0, S.hp0 and S.hp0[2] - (S.shade and 0 or (win == "a" or win == "draw") and R.loss(S.round, win == "a" and la or 0) or 0) or foe.hp)      -- 对手打完剩多少；联机时房主那边晚一点才报
    local me0, foe0 = S.hp0 and S.hp0[1] or P.hp, S.hp0 and S.hp0[2] or foe.hp
    local mine, his = string.format(T("生命 %d → %d", "Life %d → %d"), me0, P.hp), string.format(T("%s 生命 %d → %d", "%s life %d → %d"), C.foeName(), foe0, S.res.to)
    local fs = ST.status()
    S.fightSec = (S.fightSec or 0) + (fs and fs.sec or 0)
    ST.finish(win)
    S.phase, S.doneAt, S.till = "result", clock(), clock() + C.RESULT
    out("自走棋：第 %d 回合 %s（%d 对 %d，%s）自己 -%d → %d，对手 -%d → %d", S.round, win, la, lb, tostring(why), hurt, P.hp, hit, foe.hp)
    local late = win ~= "void" and la > 0 and lb > 0      -- 两边都还有人站着 = 时间到才判的（照着摆的那台也这么认）
    S.res.late = late
    local up = late and T("时间到 · ", "TIME UP · ") or ""
    local function tell(title, by, line) say(up .. title, late and by .. (line ~= "" and " · " .. line or "") or line, late and 4.0 or nil) end
    if win == "a" then tell(T("胜利", "VICTORY"), T("剩余生命较高", "More life left"), S.res.to < foe0 and his or "")
    elseif win == "b" then tell(T("失利", "DEFEAT"), T("剩余生命较低", "Less life left"), mine)
    elseif C.net and win == "draw" then tell(T("平局", "DRAW"), T("剩余生命相当", "Equal life left"), T(string.format("生命 -%d", hurt), string.format("Life -%d", hurt)))
    elseif win == "draw" then tell(T("平局", "DRAW"), T("剩余生命相当", "Equal life left"), T(string.format("双方生命 -%d", hurt), string.format("Both lose %d life", hurt)))
    else say(T("本回合作废", "ROUND VOID"), T("棋子未能就位", "Pieces failed to deploy")) end
end
function C.place()      -- 现在第几名：生命多的在前，都出局的看谁撑得久
    local n, mine = 1, S.P.hp > 0 and S.P.hp or -1000 + S.round
    for _, b in ipairs(S.bots) do if (b.hp > 0 and b.hp or -1000 + (b.outAt or 0)) > mine then n = n + 1 end end
    return n
end
local function score()      -- 这一局的成绩：记下来，交给排行榜（只交一次）
    if S.score then return end
    S.rank = C.place()
    local w = 0
    for r = 1, S.round do if S.hist[r] == "a" then w = w + 1 end end
    if S.rank == 1 and S.P.hp > 0 and #alive() == 0 and not S.walk then w = w + R.ROUNDS - S.round end
    S.score, S.wins = R.score(w, S.P.hp, S.rank), w
    if S.voided then return end
    S.idle = S.walk and S.serial == 0 or nil      -- 一场没打对手就走了：算赢，不给残页也不交成绩（不然开房秒退就能刷）
    local n = C.net and #S.bots + 1 or R.SEATS      -- 联机没坐满：最后一名还是拿最后一名的，也不上排行榜（对手太少，好刷）
    if o.book and not S.idle then S.pages, S.daily = o.book.prize(S.rank > 1 and S.rank + R.SEATS - n or S.rank) end
    S.few = n < R.SEATS
    if o.submit and not S.few and not S.idle then S.sent = o.submit({ sc = S.score, b = w, e = S.rank, m = S.P.hp, lv = S.round, sec = math.floor(S.fightSec or 0), k = C.net and 10 or 9 }) == true end
end
local function over()
    S.phase, S.till = "over", nil
    score()
    ST.clear("一局结束")
    out("自走棋：一局结束，第 %d 名（第 %d 回合，生命 %d），积分 %d", S.rank, S.round, S.P.hp, S.score)
end
function C.netOver(all, quit)      -- 联机：我出局了（all = 整场打完，quit = 弃权，不计成绩）
    if not S then return end
    if quit then S.voided = true end
    if S.phase ~= "over" then S.phase, S.till = "over", nil; ST.clear("出局"); if ST.bug then ST.bug(nil) end ST.hud(nil) end
    if S.round > 0 then score() else S.rank = C.place() end
    S.waitAll = not all
end
function C.again()
    if not (S and S.phase == "over") or C.net then return false end
    if S.trio then return C.trio(true) end
    newGame()
    C.prep()
    return true
end
-- 离场。world = false：正在换世界，不碰场上的东西；back = 切回自己的存档
function C.stop(why, world, back)
    C.want, C.go = nil, nil
    if not S then return end
    S, C.on, TT.quiet = nil, false, nil
    if world == false then ST.forget(why) else ST.close(why) end
    out("自走棋：退出（%s）", tostring(why))
    if back then TT.leave() end
end
-- 12-29 用户：自走棋也当等人时的填充玩法。开着房间照样打，房间里的对局一开始就让位（同横版 §582）
function C.soloOn() return C.solo == true and TT.trial() == true end      -- 人在自走棋的临时存档里
function C.leaveSolo(why)      -- true = 正在切回自己的存档（切不动就每次再试）
    if not C.soloOn() then return false end
    if not C.out then
        C.out = { at = clock() }
        out("自走棋：让位给房间里的对局（%s）", tostring(why))
        if S and S.trio and S.phase ~= "over" then o.trio.refund(S) end
        C.stop("让位：" .. tostring(why))
    end
    local q = C.out
    if not TT.ready() or o.moving and o.moving() then return true end
    if o.uiBusy and o.uiBusy() and clock() - q.at < C.UI_WAIT then return true end      -- 过场 / 菜单开着时读档会崩
    if q.tried and clock() - q.tried < C.QUIT_RETRY then return true end
    q.tried = clock()
    TT.leave()
    return true
end
function C.quit() C.stop("玩家退出", nil, true) end
function C.onMapPre() if S then C.stop("换图", false) end end

-- 交战时顶上的比分条（pbz_chess_bug）：双方生命、存活、这一场输了掉多少；要出局的标红
function C.bug()
    if not S then return nil end
    if S.trio then return o.trio.bug and o.trio.bug(S) or nil end
    local foe, h = S.bots[S.foe], S.hp0
    if not (foe and h) or S.phase ~= "deploy" and S.phase ~= "fight" and S.phase ~= "result" then return nil end
    local s, res = ST.status(), S.phase == "result" and S.res or nil
    local function one(name, num, alive, risk)
        local d = { name = name, num = num, max = R.HP, alive = alive and T("存活 ", "ALIVE ") .. alive or "" }
        if S.phase == "fight" and risk then
            d.risk, d.red = risk, risk >= num
            d.tip = d.red and T("落败即出局", "LOSE = OUT") or T("落败 -", "IF LOST -") .. risk
        end
        return d
    end
    local a, b = res and res.la or s and s.a.alive, res and res.lb or s and s.b.alive      -- 打完了按战果写：照着摆的那台倒下得晚一点
    local l = one(T("己方", "YOU"), res and S.P.hp or h[1], a, b and R.loss(S.round, b))
    local r = one(C.foeName(), res and res.to or h[2], b, not S.shade and a and R.loss(S.round, a) or nil)
    if S.shade then r.tip = T("影子 · 不扣生命", "SHADOW · NO LIFE LOST") end
    if res then
        if S.P.hp < h[1] then l.tip = "-" .. h[1] - S.P.hp end
        if res.to < h[2] then r.tip = "-" .. h[2] - res.to end
    end
    local sec = S.phase == "fight" and s and s.sec
    return { l = l, r = r, top = T(string.format("第 %d / %d 回合", S.round, R.ROUNDS), string.format("ROUND %d / %d", S.round, R.ROUNDS)),
             mid = sec and tostring(math.ceil(math.max(0, R.FIGHT - sec))) or res and (res.win == "a" and T("胜", "WIN") or res.win == "b" and T("负", "LOSS") or T("平", "DRAW")) or "VS", hot = sec and sec >= R.RAGE }
end
function C.show()
    local b = C.bug()
    local has = ST.bug and ST.bug(b)
    ST.hud(not (b and has) and C.hudText() or nil)      -- 有比分条就不用左上角那行了
end
function C.hudText()
    if not S then return nil end
    if S.phase == "load" then
        local i, n = ST.loading()
        return T(string.format("棋子载入中 %d / %d", i or 0, n or 0), string.format("LOADING PIECES %d / %d", i or 0, n or 0))
    end
    if S.trio then return o.trio.hud(S) end
    if S.phase == "over" then return nil end
    if S.phase == "lobby" then local k, n = C.net.arrived(); return T(string.format("等待其他玩家 %d / %d", k, n), string.format("WAITING FOR PLAYERS %d / %d", k, n)) end
    local head = T(string.format("第 %d / %d 回合", S.round, R.ROUNDS), string.format("ROUND %d / %d", S.round, R.ROUNDS))
    if S.phase == "prep" then return head .. "    " .. T(string.format("准备 %d", math.ceil(C.left())), string.format("PREPARE %d", math.ceil(C.left()))) end
    if C.net and S.phase == "result" and not S.doneAt then return head .. "    " .. T("等待其他玩家", "WAITING FOR PLAYERS") end
    if S.phase == "deploy" then return head .. "    " .. T("对阵 ", "VS ") .. C.foeName() end
    local s = ST.status()
    if not s then return head end
    return head .. string.format("    %s %d : %d %s", T("己方", "YOU"), s.a.alive, s.b.alive, C.foeName()) .. (S.phase == "fight" and string.format("    %s%d", s.sec >= R.RAGE and T("决战 ", "SHOWDOWN ") or "", math.ceil(math.max(0, R.FIGHT - s.sec))) or "")
end
-- 每 0.25 秒一次
function C.step()
    if C.go then
        C.go = nil
        if C.want and not S then C.begin() end
        C.want = nil
    end
    if C.want and clock() - C.want > 180.0 then C.want = nil; out("!! 自走棋：切存档 3 分钟没到，作罢") end
    if C.solo and not C.want and not TT.trial() then C.solo, C.out = nil, nil end      -- 已经回到自己的存档
    if C.solo and (C.out or o.matchOn and o.matchOn()) then C.leaveSolo("对局开始"); return end
    if not S then return end
    if not (TT.ready() and ST.same()) then C.stop("角色或存档换了", false); return end
    ST.view()
    ST.step()
    if not S then return end
    if S.trio then o.trio.step(S); C.show(); return end
    local tn = clock()
    if S.phase == "prep" then
        if C.net then
        elseif S.ready or tn >= S.till then C.fight() end
    elseif S.phase == "deploy" then
        local p, s = ST.phase(), ST.status()
        if role() == "rep" then if p == "fight" then S.phase = "fight" end      -- 什么时候开打、谁赢都听对面
        elseif p == "wait" then
            if s.a.alive == 0 or s.b.alive == 0 then C.finish("void", 0, 0, "没刷出来") else ST.start() end
        elseif p == "fight" then S.phase = "fight"
        elseif tn - S.at > C.DEPLOY_MAX then C.finish("void", 0, 0, "摆阵超时") end
    end
    if S.phase == "fight" or S.phase == "deploy" and ST.phase() == "wake" then
        local s = ST.status()
        if s.sec >= R.RAGE and S.raged ~= S.serial then S.raged = S.serial; say(T("决战", "SHOWDOWN"), T("双方伤害提升至三倍", "ALL DAMAGE TRIPLED")) end
        if s.sec >= R.RAGE2 and S.raged2 ~= S.serial then S.raged2 = S.serial; say(T("决战", "SHOWDOWN"), T("双方伤害提升至六倍", "ALL DAMAGE x6")) end
        if role() == "rep" then
        elseif s.a.alive == 0 or s.b.alive == 0 then
            C.finish(s.a.alive == s.b.alive and "draw" or s.a.alive > 0 and "a" or "b", s.a.main or s.a.alive, s.b.main or s.b.alive, string.format("%.1f 秒", s.sec))
        elseif s.sec >= R.FIGHT then
            C.finish(R.verdict(s.a.ratio, s.b.ratio), s.a.main or s.a.alive, s.b.main or s.b.alive, string.format("时间到，剩余 %.2f 对 %.2f", s.a.ratio, s.b.ratio))
        end
    elseif S.phase == "result" then
        if S.doneAt and tn - S.doneAt >= C.CLEAR_AT then S.doneAt = nil; ST.clear("回合结束") end
        if C.net then S.till = math.max(S.till, tn)      -- 等房主开下一回合
        elseif tn >= S.till then
            if S.P.hp <= 0 or #alive() == 0 or S.round >= R.ROUNDS then over() else C.prep() end
        end
    end
    C.show()
end
return C
end
