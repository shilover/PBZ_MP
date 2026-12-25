-- pbz_duel_rank.lua —— 武林盟主（排位）跑在新版 1v1 对决房里的那部分（docs/RANKED_DUEL.md 4.3 / 4.4）。
-- 盟主房内部就是对决房（玩法还是 duel，别处判断对决的地方都不用改），多一个"这间是排位房"的标记：联机程序 session 的 mprank=1（大厅服务器认的，不看本机设置）。
-- 这里做四件事：① 开局 / 比分 / 打完在事件发生时报给排位插件（req=duel，插件再签名发服务器）；② 有人走了算谁的；
-- ③ 选手复核房主的判定（只记争议、积分照常）；④ 对手那边回报的命中统计（武器与招式统计用）。普通对决房里 RKD.on() 是假，全都不动。
return function(P__)
local ctx, mp, out, T, nowFn, DUEL, BC, oppOf = P__.ctx, P__.mp, P__.out, P__.T, P__.nowFn, P__.DUEL, P__.BC, P__.oppOf
local RKD = {
    cur = nil,          -- 我在打的这一场 { mid, opp 对手编号, opid 对手排位编号, sent, done, n 争议次数, lost 我看到自己输的回合, seen[回合], res 命中统计 }
    ids = {},           -- [编号] = 排位编号（状态包 rkp=）
    hits = {}, hitSeq = 0, hitIn = {},
    SEES = 3.0,         -- 秒：这么久内还收到过对手的包 = 我和对手之间还通
    TOL = 50, TOL_PCT = 0.2, TL_SLACK = 4.0,      -- 复核时限判定的余量（同旧版 RKC）
    HIT_KEEP = 3.0, HIT_MAX = 16,
    RES_SHOW = 10.0,    -- 秒：结算提示显示多久
}
DUEL.rank = RKD
local function client() return type(RANKED) == "table" and RANKED or nil end
function RKD.on() return mp.ranked ~= nil and mp.ranked() and DUEL.isDuel() or false end
function RKD.myId()
    local r = client()
    return r and r.myPid and r.myPid() or ""
end
function RKD.idOf(pid)
    if pid == mp.myPid() then return RKD.myId() end
    return RKD.ids[pid] or ""
end
local function send(ev, body) BC.cmd("ext", "plugin=ranked\nreq=duel\nev=" .. ev .. "\n" .. body) end
local function live(st) return st == "cd" or st == "fight" or st == "rend" end

-- 轮换：盟主房只有"输的下"和"只有前两位上场"两种
function DUEL.rot()
    local r = mp.cfg() and mp.cfg().duelRot or "loser"
    if r == "both" and RKD.on() then return "loser" end
    return r
end

-- ---- 能不能开打
-- 我自己：排位 mod 在、服务器收下我了、账号登记好了。返回要显示的话（nil = 可以）
function RKD.selfWhy()
    if not RKD.on() then return nil end
    local r = client()
    if not r then return T("未启用武林盟主", "RANKED MOD DISABLED") end
    if r.waiting and r.waiting() then
        local rows = r.waitRows and r.waitRows() or {}
        return rows[1] and rows[1].c or T("连接排位服务器中", "CONNECTING TO RANKED")
    end
    if RKD.myId() == "" then return T("排位账号未就绪 · 请稍后再试", "RANKED ACCOUNT NOT READY · TRY AGAIN") end
    return nil
end
-- 房主开打前：两位选手都要有排位编号（没有 = 版本旧 / 还没登记），没有的那位当没准备。返回 可以开吗
function RKD.gate(tn)
    if not RKD.on() then return true end
    local ok = true
    for _, pid in ipairs({ DUEL.fa, DUEL.fb }) do
        if pid > 0 and DUEL.readySet[pid] then
            local why
            if pid == mp.myPid() then why = RKD.selfWhy()
            elseif RKD.idOf(pid) == "" then
                why = string.format(T("%s 排位账号未就绪", "%s · RANKED ACCOUNT NOT READY"), mp.nameOf(pid))
                mp.relChat(string.format("e|%d|rank", pid))
            end
            if why then
                DUEL.readySet[pid] = nil
                ok = false
                mp.notice(why, why, 4.0)
                out("武林盟主：%d 号还不能打排位，当作没准备（%s）", pid, why)
            end
        end
    end
    return ok
end

-- ---- 上报
local function score(c)
    local a = mp.myPid() == DUEL.fa
    return a and DUEL.winsA or DUEL.winsB, a and DUEL.winsB or DUEL.winsA
end
local function resText(c)      -- 同旧版 res= 的格式：<序号>:<我的招式号>:<hit|deflect|miss>:<伤害>,…
    local t, i = {}, 0
    for atk, r in pairs(c.res) do
        i = i + 1
        t[i] = string.format("%d:%d:%s:%.0f", i, atk, r.k == "h" and "hit" or r.k == "d" and "deflect" or "miss", r.d)
        if i >= 400 then break end
    end
    return table.concat(t, ",")
end
local function finish(c, win, why, a, b)
    if c.done then return end
    c.done = true
    if not c.sent then out("武林盟主：第 %d 场没报过开局（对手没有排位编号），不计分", c.mid); return end
    if not a then a, b = c.a or 0, c.b or 0 end
    send("end", string.format("mid=%d\nwin=%d\nwhy=%s\nme=%d\nop=%d\nres=%s\n", c.mid, win and 1 or 0, why, a, b, resText(c)))
    out("武林盟主：第 %d 场结束，上报 %s（%s，%d : %d，争议 %d）", c.mid, why == "void" and "不计" or win and "胜" or "负", why, a, b, c.n)
end
local function begin(c)
    if c.sent or c.done then return end
    local id = RKD.idOf(c.opp)
    if id == "" or RKD.myId() == "" then return end
    c.opid, c.sent = id, true
    send("start", string.format("mid=%d\nopp=%s\n", c.mid, id))
    out("武林盟主：第 %d 场开始，对手 %s（%s）", c.mid, mp.nameOf(c.opp), id)
end

-- 阶段变了（applyLocalPhase 里调，房主和客机同一处）
function RKD.phase(tn)
    if not RKD.on() then return end
    local st, mid, me, c = DUEL.state, DUEL.mid, mp.myPid(), RKD.cur
    if c and not c.done and (mid ~= c.mid or st == "idle" or st == "ready") then
        -- 没经过"打完"这一场就没了：换地图走掉的、或者我是房主把这场弄没了 = 我负；对手是房主 = 他走掉的；不上场的房主弄没的 = 不计
        if c.left or mp.isHost() then finish(c, false, "quit")
        elseif c.opp == mp.hostPid() then finish(c, true, "quit")
        else finish(c, false, "void") end
    end
    if live(st) and (me == DUEL.fa or me == DUEL.fb) and not (c and c.mid == mid) then
        c = { mid = mid, opp = oppOf(me), n = 0, lost = 0, seen = {}, res = {} }
        RKD.cur = c
        RKD.hits = {}
        begin(c)
    end
    if not c or c.mid ~= mid or c.done then return end
    local a, b = score(c)
    if st == "fight" then c.fightAt, c.fightRd = tn, DUEL.round end
    if st == "rend" or st == "end" then RKD.outcome(DUEL.lastWinPid, DUEL.lastLoserPid, mid, DUEL.round, tn) end
    if live(st) and (a ~= c.a or b ~= c.b) then
        c.a, c.b = a, b
        if c.sent and a + b > 0 then send("score", string.format("mid=%d\nme=%d\nop=%d\n", mid, a, b)) end
    end
    if st == "end" then
        local w = DUEL.lastWinPid or 0
        if w <= 0 then finish(c, false, "void", a, b); return end
        if w ~= me and not c.surr and not mp.isHost() and b > c.lost then      -- 总比分比我看到的多
            c.n = c.n + 1
            out("!! 武林盟主复核：房主报对手赢 %d 回合，我只看到 %d 回合，记一次争议（共 %d）", b, c.lost, c.n)
        end
        local short = w == me and a < mp.toWin(mp.bestOf())      -- 没打满就赢了 = 对手认输 / 走了，不等 t| 广播
        local why = (c.surr or c.oppSurr) and "quit" or c.oppLeft and "drop" or c.n > 0 and "dsp:" .. math.min(c.n, 99) or short and "quit" or "end"
        finish(c, w == me, why, a, b)
    end
end

-- ③ 复核：房主判我这一回合输。我没倒下，也不是时间到、我受伤确实更多 → 记一次争议。房主自己是选手时他就是判的人，不用复核自己
function RKD.outcome(w, l, mid, rd, tn)
    local c = RKD.cur
    if not (c and not c.done and c.mid == mid) or mp.isHost() or l ~= mp.myPid() or c.seen[rd] or c.surr then return end
    c.seen[rd] = true
    c.lost = c.lost + 1
    if DUEL.downMid == mid and DUEL.downRound == rd then return end
    local tl = (DUEL.tlSec and DUEL.tlSec > 0) and DUEL.tlSec or mp.tlLimit()
    local dur = c.fightRd == rd and c.fightAt and tn - c.fightAt or nil
    local mine = DUEL.dtkMid == mid and DUEL.dtkRound == rd and DUEL.dtk or nil
    local o = DUEL.peerDtk[c.opp]
    local his = o and o.mid == mid and o.rd == rd and o.v or nil
    local why
    if not (tl and tl > 0 and dur and dur >= tl - RKD.TL_SLACK) then
        why = string.format("判我倒下，我这边没倒（这回合打了 %s 秒）", dur and string.format("%.0f", dur) or "?")
    elseif mine and his and his > mine + math.max(RKD.TOL, mine * RKD.TOL_PCT) then
        why = string.format("时间到判我受伤多，我记的是我 %.0f、对手 %.0f", mine, his)
    end
    if why then
        c.n = c.n + 1
        out("!! 武林盟主复核：第 %d 回合对不上（%s），记一次争议（共 %d）", rd, why, c.n)
    end
end
-- 认输 / 离开的广播（房主发的 t|），知道这一场为什么结束
function RKD.mark(kind, pid)
    local c = RKD.cur
    if not c or c.done then return end
    if kind == "surr" then if pid == mp.myPid() then c.surr = true elseif pid == c.opp then c.oppSurr = true end
    elseif kind == "left" and pid == c.opp then c.oppLeft = true end
end

-- ② 房主：上场选手 leaver 从房里没了，留下的是 survivor。返回 true = 判离开的人负；false = 这一场不计
function RKD.leaverLoses(leaver, survivor, tn)
    if survivor <= 0 then return false end
    if survivor == mp.myPid() then
        -- 我刚接任房主：对手在我接任之前就已经没声音了 = 房主和对手是一起没的，多半断的是我自己这条线
        local p = DUEL.peerPkts[leaver]
        return not (RKD.hostAt and p and p.at and p.at <= RKD.hostAt and tn - RKD.hostAt < 20.0)
    end
    local p = DUEL.peerPkts[survivor]
    local sees = p and p.dse and p.dse < RKD.SEES      -- 离开的人告别 / 断线后 6 秒才从名单里没，真走了的话这时对手早收不到他了
    if sees then out("武林盟主：%d 号只有我这边收不到，对手 %.1f 秒前还收到过他 → 这一场不计", leaver, p.dse) end
    return not sees
end

-- ---- 状态包
function RKD.wire(tn)
    if not RKD.on() then return "" end
    local s, id = "", RKD.myId()
    if id ~= "" then s = "rkp=" .. id .. "\n" end
    if DUEL.isFighter() and live(DUEL.state) then
        local p = DUEL.peerPkts[oppOf(mp.myPid())]
        if p and p.at then s = s .. string.format("dse=%.1f\n", math.max(0, tn - p.at)) end
        local t = {}
        while RKD.hits[1] and (tn - RKD.hits[1].at > RKD.HIT_KEEP or #RKD.hits > RKD.HIT_MAX) do table.remove(RKD.hits, 1) end
        for _, h in ipairs(RKD.hits) do t[#t + 1] = string.format("%d:%d:%s:%.0f", h.seq, h.atk, h.k, h.d) end
        if #t > 0 then s = s .. "rkr=" .. table.concat(t, ";") .. "\n" end
    end
    return s
end
function RKD.onPacket(src, t, tn)
    local id = type(t.rkp) == "string" and t.rkp:match("^%x+$")
    if id and #id <= 16 then RKD.ids[src] = id end
    local p = DUEL.peerPkts[src]
    if p then p.dse = tonumber(t.dse) end
    local c = RKD.cur
    if c and not c.done and src == c.opp then
        begin(c)      -- 开局那一刻还没收到他的编号：到了再报
        if t.rkr then
            local last = RKD.hitIn[src] or 0
            for seq, atk, k, d in t.rkr:gmatch("(%d+):(%d+):([hdm]):(%d+)") do
                seq, atk = tonumber(seq), tonumber(atk)
                if seq > last then
                    last = seq
                    local r = c.res[atk]
                    if not r then r = { k = k, d = 0 }; c.res[atk] = r end
                    if k == "h" then r.k = "h"; r.d = r.d + tonumber(d) elseif k == "d" and r.k == "m" then r.k = "d" end
                end
            end
            RKD.hitIn[src] = last
        end
    end
end
-- ④ 挨打方：对手的招 atk（他的招式号）打中 / 被我挡下 / 落空（base_judge 的 MRES 那几处报过来）
function RKD.hit(pid, atk, kind, dmg)
    local c = RKD.cur
    if not (c and not c.done and pid == c.opp and (tonumber(atk) or 0) > 0) then return end
    RKD.hitSeq = RKD.hitSeq + 1
    RKD.hits[#RKD.hits + 1] = { seq = RKD.hitSeq, atk = tonumber(atk), k = kind, d = tonumber(dmg) or 0, at = nowFn() }
end

-- ---- 离开房间 / 换地图
function RKD.onLeave(why)
    local c = RKD.cur
    if c and not c.done then
        if why == "换地图" then c.left = true; return end      -- 人还在房里：回得来就接着打，回来时这场已经没了 = 我负（RKD.phase）
        finish(c, false, "quit")
    end
    RKD.cur, RKD.ids, RKD.hits, RKD.hitIn, RKD.hostAt, RKD.who = nil, {}, {}, {}, nil, nil
end

-- ---- 屏幕和房间页：积分 / 名次 / 称号
-- 某位成员的 { score, rank, title }（插件问过服务器才有；问一次记住，打完一场重问）
function RKD.info(pid)
    local r, id = client(), RKD.idOf(pid)
    if not r or id == "" or not RKD.on() then return nil end
    local tn = nowFn()
    RKD.who = RKD.who or {}
    local w = RKD.who[id]
    local lb = r.lobby and r.lobby() or {}
    -- 自己的：服务器每次结算都会把最新的推过来（rkme=），不用另外问
    if pid == mp.myPid() then
        local sc, rk, title = (lb.rkme or ""):match("^(%-?%d+)|(%d*)|%d*|%d*|([^|]*)")
        if sc then return { score = tonumber(sc), rank = tonumber(rk) or 0, title = r.titleText and r.titleText(title) or title } end
    end
    local none = (lb["x.ranked.who_" .. id] or "") == ""
    -- 叫下一组、打完回到待机各问一次（以前只在叫下一组时问，打完没人接着打，卡片就停在旧分）
    local st = DUEL.state
    local key = tostring(DUEL.mid) .. (st == "idle" and "i" or "")
    if not w or w.key ~= key and (st == "ready" or st == "idle") or none and tn - w.at > 15.0 then
        RKD.who[id] = { at = tn, key = key }
        BC.cmd("ext", "plugin=ranked\nreq=who\nfresh=1\npid=" .. id .. "\n")
    end
    local sc, rk, title = (lb["x.ranked.who_" .. id] or ""):match("^(%-?%d+)~(%d*)~(.*)$")
    if not sc then return nil end
    return { score = tonumber(sc), rank = tonumber(rk) or 0, title = r.titleText and r.titleText(title) or title }
end
function RKD.titleOf(pid)
    local i = RKD.info(pid)
    return i and i.title ~= "" and i.title or nil
end
function RKD.rows(tn)
    local r = client()
    if not r or not RKD.on() then return {} end
    local rows, st = {}, DUEL.state
    if st == "ready" or st == "cd" then
        if DUEL.isFighter() then
            local mine = r.scoreRow and r.scoreRow()
            if mine then rows[#rows + 1] = mine end
            local o = RKD.info(oppOf(mp.myPid()))
            if o then
                rows[#rows + 1] = { c = string.format(T("对手 %d", "OPPONENT %d"), o.score)
                                        .. (o.rank > 0 and string.format(T(" · 第 %d 名", " · #%d"), o.rank) or ""), col = { R = 255, G = 215, B = 90, A = 255 }, size = 0.75 }
            end
        end
        if st == "ready" and DUEL.isFighter() then
            local why = RKD.selfWhy()
            if why then rows[#rows + 1] = { c = why, col = { R = 255, G = 140, B = 40, A = 255 }, size = 0.75 } end
        end
    end
    -- 上一场的结算（服务器推回来的；交手中到的也留着，打完再显示）
    if not live(st) then
        local got = r.resultRows and r.resultRows()
        if got then RKD.resRows, RKD.resTill = got, tn + RKD.RES_SHOW end
        if RKD.resRows and tn < (RKD.resTill or 0) then for _, x in ipairs(RKD.resRows) do rows[#rows + 1] = x end
        else RKD.resRows = nil end
    end
    return rows
end
return RKD
end
