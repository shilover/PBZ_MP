-- pbz_chess_sync.lua —— 真人对真人看同一场（docs/AUTOCHESS.md「两边看同一场」）：一台真打（own），另一台照着摆（rep），胜负只认真打的那台
-- 自走棋和三阵对决共用；怎么配对、谁真打由各自的联机模块定。位置 / 动作用怪物同步那套（引擎 mobSample / poseItem / mobApply / followStep）。
-- 另一台的场子整个转半圈：两边都是自己的棋子在近处、绿色。
--   SY.begin{ role = "own" / "rep", far = 从对面看（nil = rep 那台）, key = 数字（两边一样、每场不同）, pid = 对面, send = f(文字，可靠), done = f(win, la, lb, why), lost = f(why) }，之后照常 ST.deploy
--   SY.recv(谁, 文字)；SY.wire() 放进状态包；SY.poseRecv(谁, 包)；SY.leave(谁) 对面走了
return function(o)
local G, R, A, engine, clock, out = o.G, o.R, o.A, o.engine, o.clock, o.out
local SY = { SILENT = 6.0, HOLD = 5.0, APPLY = 0.1, MANY = 12, MAX = 24, BYTES = 1800, GONE = 2.0,
    LAG = 0.15, LAG_MANY = 0.20, LAG_MAX = 0.7, GAP = 0.25 }      -- 另一台晚这么久放：两个包之间匀速走，不往前猜（猜过头再拉回来就是抖）；一阵没变过的，只在最后 GAP 秒里走
-- 12-29 用户「第 3、4 回合客机的怪抖动特别严重」：真打那台掉帧（窗口在后台，一秒只发 4–15 份）时，固定晚 0.15 秒不够，走到上一份的位置就停、下一份来了再窜过去
-- → 按实际收包的间隔加长，最多 LAG_MAX；对面恢复了再慢慢缩回来
local cur      -- 这一场
local early = {}      -- 对面起步比我早几拍时先到的可靠消息：{ 谁, 文字 }

local function int(v) v = tonumber(v) or 0; return v > -1e9 and v < 1e9 and math.floor(v + 0.5) or 0 end
local function flip(w) return w == "a" and "b" or w == "b" and "a" or w end
function SY.role() return cur and cur.role or nil end
function SY.peer() return cur and cur.pid or nil end
-- 两人面对面：棋子坐标两边一样，一方从场地对面看过去（自己的棋子还在近处）。两台必须相反；没说 = 照着摆的那台
local stay      -- 对面走了、我自己重打那一场：还从原来那头看
function SY.far() if not cur then local v = stay; stay = nil; return v == true end if cur.far == nil then return cur.role == "rep" end return cur.far == true end
function SY.rep() return cur ~= nil and cur.role == "rep" end
function SY.begin(t)
    cur, stay = t, nil
    cur.names, cur.nameN, cur.nameIn, cur.box, cur.ser, cur.at, cur.gotAt, cur.st, cur.pose = {}, 0, {}, {}, 0, clock(), clock(), {}, {}
    out("自走棋同步：%s，对面 %s，场次 %s", t.role == "own" and "我真打" or "照着对面摆", tostring(t.pid), tostring(t.key))
    local list = early
    early = {}
    for _, v in ipairs(list) do if cur == t then SY.recv(v[1], v[2]) end end
end
function SY.stop(why)
    if not cur then return end
    if why then out("自走棋同步：收（%s）位置包 %d、状态 %d%s", why, cur.nPose or 0, cur.nState or 0, cur.lagMax and string.format("，最多晚放 %.0f 毫秒", cur.lagMax * 1000) or "") end
    cur = nil
end
local function send(op, s) cur.send(cur.key .. ";" .. op .. ";" .. s) end
local function idOf(cell, side) return (cell - 1) * 2 + (side == "a" and 1 or 2) end      -- 按真打那台的 a / b 编号
function SY.id(cell, side) return idOf(cell, SY.rep() and flip(side) or side) end
function SY.nextId() cur.sub = (cur.sub or R.CELLS * 2) + 1; return cur.sub end
local function lose(why)
    local f = cur.lost
    stay = SY.far()
    SY.stop("断了：" .. why)
    if f then f(why) end
end
function SY.leave(pid) if cur and cur.pid == pid and cur.role == "rep" then lose("对面走了") end end

-- ---------------------------------------------------------------- 真打的那台
function SY.hold() return cur ~= nil and cur.role == "own" and not cur.go and clock() - (cur.waitAt or clock()) < SY.HOLD end      -- 等对面摆好，最多等 HOLD 秒
function SY.waiting() if cur and not cur.waitAt then cur.waitAt = clock() end end
function SY.sub(m) if cur and cur.role == "own" then send("U", string.format("%d,%s,%d,%s,%d,%d", m.id, m.u.id, m.u.star, m.side, int(m.x), int(m.y))) end end
function SY.finish(win, la, lb, why) if cur and cur.role == "own" and not cur.over then cur.over = true; send("F", string.format("%s,%d,%d", win, la, lb)) end end
local function name(path)
    if not path or path == "" then return 0 end
    if not cur.names[path] then cur.nameN = cur.nameN + 1; cur.names[path] = cur.nameN; send("N", cur.nameN .. "," .. path) end
    return cur.names[path]
end
local PH = { deploy = 1, wait = 1, wake = 2, fight = 3, ["end"] = 4 }
local function ownState(F, tn)      -- 每拍一份：阶段、打了多久、每只的血 / 气 / 快慢 / 喊了几次
    local t = { string.format("%d,%d", PH[F.state] or 1, F.fightAt and int((tn - F.fightAt) * 1000) or 0) }
    for _, m in ipairs(F.list) do
        if m.id and m.k then t[#t + 1] = string.format("%d,%d,%d,%d,%d", m.id, m.state == "dead" and 0 or math.max(1, int((m.hp or 1.0) * 1000)), int(m.k.en), int((m.k.sp or 1.0) * 100), (m.saidN or 0) % 100) end
    end
    cur.ser = cur.ser + 1
    cur.stateOut = cur.ser .. "," .. cur.key .. ";" .. table.concat(t, ";")
end
local function ownPose(F, tn)
    local E = engine()
    if not (E.mobSample and E.poseItem) then return end
    local live = {}
    for _, m in ipairs(F.list) do if m.id and m.k and m.state ~= "dead" and o.mine(m) then live[#live + 1] = m end end
    if tn - (cur.poseAt or -1e9) < (#live > SY.MANY and 0.1 or E.POSE.SEC) - 0.004 then return end
    cur.poseAt = tn
    cur.addr = {}
    for _, m in ipairs(live) do m.addr = m.addr or m.a:GetAddress(); cur.addr[m.addr] = m.id end
    local function pidOf(a) local ok, v = pcall(function() return cur.addr[a:GetAddress()] end); return ok and v or 0 end
    local list, bytes = {}, 0
    for i = 1, #live do      -- 装不下就轮着来
        local m = live[(i + (cur.turn or 0) - 1) % #live + 1]
        local s, why = E.mobSample(m.a, m.sample, pidOf, false)
        if s then
            m.sample, m.poseW = s, m.poseW or {}
            if E.poseChanged(m.poseW, s, tn) or tn - (m.keepAt or -1e9) >= 1.0 then
                local it = E.poseItem(m.id, s, name(s.act), name(s.abil), s.hx and name(s.hact) or 0)
                if #list >= SY.MAX or bytes + #it > SY.BYTES then cur.turn = (cur.turn or 0) + i - 1; break end
                m.keepAt, list[#list + 1], bytes = tn, it, bytes + #it + 1
            end
        elseif not cur.sampleErr then cur.sampleErr = true; out("!! 自走棋同步：%s 采样不了：%s", m.u.id, tostring(why)) end
    end
    if #list == 0 then return end
    cur.pser = (cur.pser or 0) + 1
    cur.nPose, cur.poseMs = cur.pser, int((tn - cur.at) * 1000)
    cur.poseOut = cur.pser .. "," .. cur.key .. ";" .. table.concat(list, ";")
end
function SY.wire()      -- mbv=1 = 我会收
    if not (cur and cur.role == "own") then return "mbv=1\n" end
    return "mbv=1\n" .. (cur.poseOut and "mb=" .. cur.poseOut .. "\nczt=" .. cur.poseMs .. "\n" or "") .. (cur.stateOut and "czs=" .. cur.stateOut .. "\n" or "")
end

-- ---------------------------------------------------------------- 照着摆的那台
function SY.poseRecv(from, pkt)
    if not (cur and cur.role == "rep" and from == cur.pid) then return end
    local E = engine()
    local rx = clock()
    local gap = math.min(rx - (cur.rxAt or rx), 1.0)      -- 每个状态包都算，怪站着没有位置包也量得到
    gap = gap + (cur.late or 0)      -- 上一份晚到了多少也要算上：这一份到的时候，已经放到上一份之后多久了
    cur.rxAt = rx
    if pkt.mb and E.poseRead then
        local list, tn = E.poseRead(pkt.mb, cur.key, cur.box), clock()
        if list and #list > 0 then
            local t = (tonumber(tostring(pkt.czt or ""):match("^%d+$")) or tn * 1000) / 1000      -- 对面采这一份的时刻
            cur.off = math.min(tn - t, (cur.off or 1e9) + 0.002)      -- 两台时钟差 + 最快那次的路上时间；线路变慢就慢慢放宽
            cur.last = math.max(cur.last or t, t)
            cur.late = tn - t - cur.off      -- 这一份比最快那次多走了多久
            for _, s in ipairs(list) do
                if s.actSeq then
                    local q = cur.pose[s.id] or {}
                    cur.pose[s.id], s.t = q, t
                    if not q[1] or t > q[#q].t then q[#q + 1] = s end
                    if #q > 40 then table.remove(q, 1) end
                    cur.nPose, cur.gotAt = (cur.nPose or 0) + 1, tn
                end
            end
        end
    end
    cur.wide = math.max(gap, (cur.wide or 0) - 0.05 * gap)
    cur.need = math.min(SY.LAG_MAX, math.max(math.max(gap, E.POSE and E.POSE.SEC or 0.07) * 1.1, (cur.need or 0) - 0.05 * gap))      -- 记最近最慢的那次，每秒放低 0.05
    local ser, key, ph, ms, rest = tostring(pkt.czs or ""):match("^(%d+),(%d+);(%d),(%d+)(.*)$")
    ser = tonumber(ser)
    if not ser or key ~= tostring(cur.key) or ser <= cur.ser then return end
    cur.ser, cur.gotAt, cur.ph, cur.ms, cur.nState = ser, clock(), tonumber(ph), tonumber(ms), (cur.nState or 0) + 1
    local t = {}
    for id, hp, en, sp, said in rest:gmatch(";(%d+),(%d+),(%d+),(%d+),(%d+)") do t[tonumber(id)] = { hp = math.min(1000, tonumber(hp)) / 1000, en = tonumber(en), sp = math.max(2, math.min(200, tonumber(sp))) / 100, said = tonumber(said) } end
    cur.st = t
end
function SY.recv(from, data)
    local key, op, s = data:match("^(%d+);(%a);(.*)$")
    if not key then return end
    if not cur or from == cur.pid and tonumber(key) > cur.key then
        early[#early + 1] = { from, data }
        if #early > 300 then table.remove(early, 1) end
        return
    end
    if from ~= cur.pid or key ~= tostring(cur.key) then return end
    if op == "G" then cur.go = true
    elseif cur.role ~= "rep" then return
    elseif op == "N" then local i, path = s:match("^(%d+),(/[%w_/%.%-]+)$"); if i and tonumber(i) <= 4096 then cur.nameIn[tonumber(i)] = path end
    elseif op == "U" then
        local id, u, star, side, x, y = s:match("^(%d+),(%a+),(%d),([ab]),(%-?%d+),(%-?%d+)$")
        if id and R.UNIT[u] and R.STAR[tonumber(star)] then cur.gotAt = clock(); o.addSub(tonumber(id), { id = u, star = tonumber(star) }, flip(side), tonumber(x), tonumber(y)) end
    elseif op == "F" then
        local win, la, lb = s:match("^(%a+),(%d+),(%d+)$")
        local f = cur.done
        if win and f then SY.stop("打完"); f(flip(win), math.min(R.MAXPOP, tonumber(lb)), math.min(R.MAXPOP, tonumber(la))) end
    end
end
local function look(m, E)      -- 位置包 → 引擎要的样子；动作名还没到就先不放
    local q = cur.pose[m.id]
    if not (q and q[1] and cur.tr) then return m.net end
    local tr = cur.tr
    while q[2] and q[2].t <= tr do table.remove(q, 1) end
    local s, b = q[1], q[2]
    if E.followTo then      -- 这一帧该在哪：s 和 b 之间匀速
        local p = m.at_ or {}
        m.at_, m.h.follow = p, true
        p.x, p.y, p.z, p.yaw, p.vx, p.vy, p.air, p.combat, p.ride, p.hseq, p.hpath = s.x, s.y, s.z, s.yaw, 0, 0, s.air, s.combat, s.ride, s.hseq, s.hpath
        if b and (b.x - s.x) ^ 2 + (b.y - s.y) ^ 2 < 360000.0 then
            local t0 = math.max(s.t, b.t - math.max(SY.GAP, (cur.wide or 0) * 1.3))
            if tr > t0 then
                local k = (tr - t0) / (b.t - t0)
                p.x, p.y, p.z, p.yaw = s.x + (b.x - s.x) * k, s.y + (b.y - s.y) * k, s.z + (b.z - s.z) * k, s.yaw + ((b.yaw - s.yaw + 540.0) % 360.0 - 180.0) * k
                p.vx, p.vy, p.air = (b.x - s.x) / (b.t - t0), (b.y - s.y) / (b.t - t0), s.air or b.air
            end
        end
        E.followTo(m.h, p)
    end
    if s == m.net then return s end
    m.net = s
    s.ids = { s.act, s.abil }
    s.act = s.ids[1] == 0 and "" or cur.nameIn[s.ids[1]]
    s.abil = s.ids[2] ~= 0 and cur.nameIn[s.ids[2]] or nil
    if s.ids[2] ~= 0 and not s.abil and E.nameWait and E.nameWait(m, s.actSeq, clock()) then s.act = nil end
    return s
end
local function repFrame(F, tn)
    local E = engine()
    local by
    if cur.off then      -- 放到对面的哪一刻；对时有小跳，每帧最多快一成 / 慢一半去追，差太多才直接跳
        local dt = tn - (cur.trAt or tn)
        local lag = math.max(#F.list > SY.MANY and SY.LAG_MANY or SY.LAG, cur.need or 0)
        cur.lag = cur.lag and cur.lag + math.max(-0.05 * dt, math.min(0.5 * dt, lag - cur.lag)) or lag
        cur.lagMax = math.max(cur.lagMax or 0, cur.lag)
        local want = tn - cur.off - cur.lag
        local at = (cur.tr or want) + dt
        at = math.abs(want - at) > 0.6 and want or at + math.max(-0.5 * dt, math.min(0.1 * dt, want - at))
        cur.trAt, cur.tr = tn, math.min(at, math.max(cur.last, cur.tr or cur.last))      -- 还没收到的不往前放：断一下就在原地等，来了接着匀速走，不窜
    end
    for _, m in ipairs(F.list) do
        if m.id and m.k and m.state ~= "dead" and o.mine(m) then
            m.h = m.h or { tight = true }
            local s = look(m, E)
            if s then
                if s.act == nil and (s.ids[1] == 0 or cur.nameIn[s.ids[1]]) then      -- 名字刚到
                    s.abil = s.ids[2] ~= 0 and cur.nameIn[s.ids[2]] or nil
                    if s.abil or s.ids[2] == 0 or not (E.nameWait and E.nameWait(m, s.actSeq, tn)) then s.act = s.ids[1] == 0 and "" or cur.nameIn[s.ids[1]] end
                end
                if tn - (m.applyAt or -1e9) >= SY.APPLY or s.act ~= nil and s.actSeq ~= m.h.appliedSeq then
                    m.applyAt = tn
                    if not by then by = {}; for _, v in ipairs(F.list) do if v.id and v.state ~= "dead" and o.mine(v) then by[v.id] = v.a end end end
                    local ok, r, why = pcall(E.mobApply, m.a, s, m.h, by[s.target])
                    if not (ok and r) and not cur.applyErr then cur.applyErr = true; out("!! 自走棋同步：%s 摆不上：%s", m.u.id, tostring(ok and why or r)) end
                end
                if m.h.follow then
                    local ok, e = pcall(E.followStep, m.a, m.h)
                    if not ok and not cur.followErr then cur.followErr = true; out("!! 自走棋同步：每帧跟随出错：%s", tostring(e)) end
                end
            end
        end
    end
end
local function repStep(F, tn)
    if cur.ph and cur.ph >= 2 and F.state == "wait" then F.state, F.wakeAt = "wake", tn end
    if cur.ph and cur.ph >= 3 and (F.state == "wait" or F.state == "wake") then F.state, F.fightAt = "fight", tn - cur.ms / 1000; if o.onFight then o.onFight() end end
    if not F.fightAt then return end
    for _, m in ipairs(F.list) do
        if m.id and m.k and m.state ~= "dead" then
            local v = cur.st[m.id]
            if not o.mine(m) then o.die(m, "gone")
            elseif not v then      -- 真打那台没有这一只（没刷出来 / 凭空没了）
                m.lackAt = m.lackAt or tn
                if tn - m.lackAt >= SY.GONE and cur.ph == 3 then o.die(m, "hide") end
            else
                m.lackAt = nil
                m.hp, m.k.en = v.hp, v.en
                if math.abs(v.sp - (m.k.sp or 1.0)) > 0.005 then m.k.sp = v.sp; o.speed(m, v.sp) end
                if v.said ~= (m.saidN or 0) then m.saidN = v.said; m.say, m.sayTill = R.UNIT[m.u.id].sk, tn + 1.6 end
                if v.hp <= 0 then o.die(m) end
            end
        end
    end
end
-- 舞台每拍 / 每帧叫一次（F = 场上）
function SY.step(F)
    if not cur then return end
    local tn = clock()
    if cur.role == "own" then ownState(F, tn); return end
    if tn - cur.gotAt >= SY.SILENT then lose(string.format("%.0f 秒没收到", tn - cur.gotAt)); return end
    if F.state == "wait" and not cur.go then cur.go = true; send("G", "1") end
    repStep(F, tn)
end
function SY.frame(F)
    if not cur or F.state == "end" then return end
    if cur.role == "own" then ownPose(F, clock()) else repFrame(F, clock()) end
end
return SY
end
