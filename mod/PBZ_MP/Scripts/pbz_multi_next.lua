-- pbz_multi_next.lua —— 单人局（登楼 / 里武林挑战单人）里挂「接下来玩什么」（拆分大文件，docs/SPLIT_FILES.md）（12-28 用户，docs/HANDOVER.md §583）。
-- 房间还是同一间：别人按下一个玩法找到这间房，进来先观战。没人进来就一直是现在这个玩法。
-- 12-29 用户：「接下来玩」那行去掉。入口反过来：房间是什么玩法在标题处的菜单选（MP.modeMenu），房间页「等人时玩」那排按钮里点登楼 / 里武林 = 自己先单人玩着，
--   房间照旧按原来的玩法列出来（玩法钩子 hooks.waitSolo(T) → 一组 { key, label, short, stop, enter = function() 改成单人设置，返回还原函数 end }，一个子类一个按钮）
-- 12-29 用户「按这三条改」：点一下直接开打（不用再准备），打完 / 弃权后自己回到房间原来的玩法，想再玩就再点一次。「取消」只在还没开起来时有（正从横版里切出来）
--   没在打的时候有人进来 → 直接换成下一个
--   正在打 → 双方都准备好才结束这局；自己打完时房里有人也换
-- 「有人」不算 AI 和开着仅观战的。状态包：房主 mnx=<下一个玩法>，客机 mnr=<准备好的玩法>；房间标签的附加说明 x 末尾 -w-<现在的玩法>（联机程序原样转发）。
return function(P__)
local out, T, RULE, MP, MODEX, RDY = P__.out, P__.T, P__.RULE, P__.MP, P__.MODEX, P__.RDY
local ctx, now, inMatch, myPid, nameOf = P__.ctx, P__.now, P__.inMatch, P__.myPid, P__.nameOf
local ST, NETP, G, getP1 = P__.ST, P__.NETP, P__.G, P__.getP1
local isHost, part, enter, watchingMe, notifyMpTag, BOX__ = P__.isHost, P__.part, P__.enter, P__.watchingMe, P__.notifyMpTag, P__.BOX__
do
local NX = { mode = nil, mine = nil, peer = {}, host = nil, FRESH = 3.0, ARM = 3.0, KEEP = 120.0 }      -- KEEP：房主读图时不发包（12-28 双开：回庞镇四十多秒），准备留这么久
MP.NEXT = NX
local function say(a, b, sec) if ctx.notice then ctx.notice(a, b or "", sec or 3.0) end end
local function title(m, T_)
    T_ = T_ or T
    return MODEX.defs[m] and MP.modeTitle(m, T_) or m == "duel" and T_("1v1 对决", "1V1 DUEL") or m == "score" and T_("积分赛", "SCORE ATTACK") or T_("单局淘汰", "ELIMINATION")
end
local function sp(m, T_)      -- 中文里接在字后面的玩法名：1v1 前面空一格
    local s = title(m, T_)
    return (T_ or T)("z", "e") == "z" and s:find("^[%w]") and " " .. s or s
end
local function runMode() return inMatch() and RULE.mode or MP.cfg.mode end
local function live() return RULE.st == "cd" or RULE.st == "fight" end
function NX.waitText(m, T_)      -- 房间列表的小标记：房主登楼中
    T_ = T_ or T
    return string.format(T_("房主%s中", "HOST IN %s"), title(m, T_))
end

-- ---------------------------------------------------------------- 房主
function NX.can()      -- 这间房现在的玩法只有我一个人上场（登楼 / 里武林挑战单人）
    if not (MP.inMp() and isHost()) or MP.isRanked and MP.isRanked() or BOX__.DUEL and BOX__.DUEL.isDuel() then return false end
    local m = runMode()
    local x = MODEX.defs[m or ""]
    if not (x and MODEX.flag("solo", m) and x.capacity) then return false end
    local ok, cap = pcall(x.capacity)
    return ok and tonumber(cap) == 1
end
function NX.on() return NX.mode ~= nil and NX.mode ~= runMode() and MP.modeKnown(NX.mode) and NX.can() end
local function others()
    local t = {}
    for _, m in ipairs(MP.members()) do
        if not m.isAi and not m.isMe and not (RULE.peerWatch and RULE.peerWatch[m.pid]) then t[#t + 1] = m.pid end
    end
    return t
end
local function readyPids()
    local t = {}
    for _, pid in ipairs(others()) do if NX.peer[pid] == NX.mode then t[#t + 1] = pid end end
    return t
end
-- 12-29 用户「后来发现是三队的六十六天，人其实是不足开启」：分三队要 MP.MIN3 人。以前到开局那一下才拦：等人时两边一准备就先把房主那局结束掉，回来又开不了。
function MP.team3(m) return MODEX.flag("readyCheck", m) and MP.teamCount(MODEX.effTeams(m, MP.cfg.teams)) == 3 end      -- 房主：玩法 m 按现在的设置是不是分三队（只管全员准备的玩法）
-- 分三队、人不够：至少几人, 现在几人（够 / 不分三队 = nil）。客机听房主的（mts=）
-- next = 问的是「接下来」那个玩法；不带 = 马上要开的这个。房主等人时自己先玩着，两个不是一回事：单人登楼照样能开
function MP.teamShort(next)
    if not MP.inMp() then return nil end
    if not isHost() then
        local s = NX.short
        if (NX.hostNow ~= nil) ~= (next == true) then return nil end
        if s and now() - s.at < NX.FRESH then return s.min, s.n end
        return nil
    end
    local on = NX.on()
    if on ~= (next == true) or not on and inMatch() or not MP.team3(on and NX.mode or MP.cfg.mode) then return nil end
    local n = on and #others() + (watchingMe() and 0 or 1) or #RDY.players()
    if n >= MP.MIN3 then return nil end
    return MP.MIN3, n
end
function MP.teamShortText(T_, next)
    local a, n = MP.teamShort(next)
    return a and string.format((T_ or T)("三队至少需 %d 人（当前 %d 人）", "THREE TEAMS NEEDS AT LEAST %d PLAYERS (%d NOW)"), a, n) or nil
end
local function need()      -- 除我以外至少几个人准备好
    local x = MODEX.defs[NX.mode]
    local ok, n = pcall(function() return x and x.minPlayers and x.minPlayers() end)
    return math.max(1, (ok and tonumber(n) or 2) - 1, MP.team3(NX.mode) and MP.MIN3 - 1 or 0)
end
function NX.set(m)
    if m == NX.mode then return end
    NX.mode, NX.mine, NX.armAt = m, nil, nil
    out("多人：接下来玩 %s", m or "（没设）")
    notifyMpTag()
end
-- ---------------------------------------------------------------- 等人时自己先玩一个单人玩法
local function keepMode(m)      -- 平时存的玩法、离开房间后的玩法都还是房间这个，不记成等人时玩的那个
    local cur = MP.cfg.mode
    if MP.cfgSaveKey then MP.cfg.mode = m; MP.cfgSaveKey("mode"); MP.cfg.mode = cur end
    MP.modeCfgHold = m
end
local function undoWait()      -- 单人设置（登楼的单人 / 双人、里武林的难度）还原
    local w = NX.wait
    NX.wait = nil
    if w and w.undo then
        local ok, err = pcall(w.undo)
        if not ok then out("!! 等人时玩 %s：还原设置出错 %s", tostring(w.mode), tostring(err)) end
    end
    return w
end
local function backAi(w)      -- 登楼 / 里武林不带 AI，换过去时 AI 数量被清成 0：回到原来的玩法再补上
    if not w or (w.ai or 0) <= 0 or MP.cfg.mode == "duel" or MODEX.flag("noAi", MP.cfg.mode) or (MP.cfg.ai or 0) ~= 0 then return end
    MP.cfg.ai = w.ai
    if MP.cfgSaveKey then MP.cfgSaveKey("ai") end
    RULE.aiAutoSynced = nil
end
local function roomMode() return NX.on() and NX.mode or MP.cfg.mode end
local function idleHost(rk)      -- rk = 盟主房也算（只给标题处的菜单用：换玩法 = 关掉重开）
    return MP.inMp() and isHost() and (rk or not (MP.isRanked and MP.isRanked())) and not inMatch() and not (BOX__.DUEL and BOX__.DUEL.liveMatch and BOX__.DUEL.liveMatch())
end
function NX.waitStart(m, enter, key)
    if not idleHost() or #others() >= 1 or not MP.modeKnown(m) then return false end
    if watchingMe() then say(T("仅观战中", "WATCH-ONLY IS ON"), T("参战请先关闭“仅观战”", "TURN OFF WATCH-ONLY TO PLAY")); return false end
    local home = roomMode()
    if home == m then return false end
    local old = undoWait()
    local ai = old and old.ai or MP.cfg.ai
    local ok, undo = pcall(enter)
    if not ok then out("!! 等人时玩 %s 出错：%s", m, tostring(undo)); undo = nil end
    NX.mine, NX.armAt, NX.going = nil, nil, nil
    NX.mode, NX.wait = home, { mode = m, key = key, undo = type(undo) == "function" and undo or nil, ai = ai }
    MP.setMode(m)
    keepMode(home)
    notifyMpTag()
    out("多人：等人时玩 %s%s，房间仍是 %s", m, key and " / " .. key or "", home)
    -- 直接开打：替自己准备好（为房间原来那个玩法按的准备不算）。人在横版 / 自走棋里时 RDY.step 先收掉那边，切完接着开
    local title_, sub_ = MODEX.noReady()
    if title_ then say(title_, sub_, 6.0); NX.waitStop(); return false end
    RDY.mine, RDY.tryAt = RDY.want(), nil
    RDY.step(now())
    if RULE.st == "idle" and not MODEX.solo() then      -- 开不了（原因 canStart 已经弹了）：别挂着
        out("多人：等人时玩 %s 没开起来，恢复 %s", m, home)
        NX.waitStop()
        return false
    end
    return true
end
function NX.waitStop()
    if not (idleHost() and NX.on()) then return false end
    local home, w = NX.mode, undoWait()
    NX.mode, NX.mine, NX.armAt, RDY.mine = nil, nil, nil, nil
    MP.setMode(home)
    backAi(w)
    notifyMpTag()
    return true
end
function NX.waitRows(x, T_)      -- 「等人时玩」里这个玩法的按钮，一个子类一个（MP.waitPlay 调）
    local f = type(x.hooks) == "table" and x.hooks.waitSolo or nil
    if type(f) ~= "function" or not idleHost() then return {} end
    local on = NX.on() and MP.cfg.mode == x.name
    if not on and (roomMode() == x.name or #others() >= 1 or MODEX.away() and not MODEX.solo()) then return {} end
    local ok, list = pcall(f, T_ or T)
    if not (ok and type(list) == "table") then return {} end
    local rows = {}
    for _, r in ipairs(list) do
        if on and NX.wait and NX.wait.key == r.key then rows[#rows + 1] = { label = r.stop, short = r.stop, on = true, act = NX.waitStop }
        elseif not on then rows[#rows + 1] = { label = r.label, short = r.short, act = function() NX.waitStart(x.name, r.enter, r.key) end } end
    end
    return rows
end
function MP.waitingRoom(T_)      -- 我开的房还没有别人进来：在等什么玩法的人（对局中小界面的标题用，12-29 用户截图）；有人 / 不是房主 = nil
    if not (MP.inMp() and isHost()) or #others() >= 1 then return nil end
    return NX.on() and title(NX.mode, T_) or MP.roomModeTitle(T_)
end
function NX.guiNote(T_, nice)      -- 房间页：自己先玩着的时候，标题旁和开始按钮旁写什么
    if not (isHost() and NX.on()) then return nil end
    T_, nice = T_ or T, nice or function(s) return s end
    local m = nice(title(MP.cfg.mode, T_))
    return { playing = string.format(T_("等人时玩%s", "Playing %s while waiting"), m), start = string.format(T_("开始%s", "Start %s"), m),
             note = string.format(T_("有人加入后切换至%s", "Switches to %s when someone joins"), nice(sp(NX.mode, T_))) }
end
-- 房间页标题处的玩法菜单（12-29 用户「点一下出个菜单选」「是列表菜单」）：没有 = 不能换（不是房主 / 正在打；盟主房要 rk 才给）
-- 12-29 用户：按「登楼 · 挑战」「登楼 · Boss Rush」这样列，有子类的玩法一个子类一行（子类 = 开房菜单那几项，hostSubs）。
-- 每行 { key, title = 玩法名, name = 子类名, sub = 子类, on, act }；怎么拼、盟主那行放哪由面板定（NETUI.modeMenu）
function MP.modeMenu(T_, rk)
    if not idleHost(rk) then return nil end
    local ranked = MP.isRanked and MP.isRanked() or false
    local cur, l = roomMode(), {}
    for _, h in ipairs(MP.hostModes(T_)) do
        for _, s in ipairs(h.subs or { false }) do
            local e = s or nil
            l[#l + 1] = { key = h.key, title = h.title, name = e and e.title, sub = e, on = not ranked and h.key == cur and (not e or e.last == true), act = function() MP.modePick(h.key, e) end }
        end
    end
    return { key = cur, title = title(cur, T_), list = l, ranked = ranked }
end
function MP.modePick(m, sub)      -- sub = 菜单那行的子类（没有子类的玩法不带）
    if not idleHost() or not MP.modeKnown(m) then return false end
    if m == roomMode() then      -- 同一个玩法只换子类
        if not sub or sub.last then return false end
        MP.subPreset(m, sub)
        notifyMpTag()
        return true
    end
    if NX.on() and m ~= MP.cfg.mode then      -- 自己照旧玩着，只换房间的玩法
        NX.set(m)
        keepMode(m)
        if sub then MP.subPreset(m, sub); notifyMpTag() end
        return true
    end
    local w = undoWait()
    NX.mode, NX.mine, NX.armAt = nil, nil, nil
    if m == MP.cfg.mode then keepMode(m); MP.modeCfgHold = nil; notifyMpTag()      -- 等人时玩的就是它：房间改成它
    else MP.setMode(m); backAi(w) end
    if sub then MP.subPreset(m, sub); notifyMpTag() end
    if ctx.cmd then ctx.cmd("mpsize", "n=" .. tostring(MP.cfg.size) .. "\n") end
    return true
end
-- 12-29 用户「根据房间人数自动切换单人还是双人」「改在房间上，其他入口也遵守」：单人 / 双人不由入口定，跟着房里要上场的人数走。
--   玩法钩子 hooks.autoTeam(pids)：pids = 要上场的人（不算电脑、开着仅观战的、没装这个玩法的）；改了返回新的人数，没变返回 nil。
--   房主没在打时每次算准备进度前调（RDY.step）；等人时自己先玩着的那个（NX.on）照旧单人
function MP.autoTeam()
    if not idleHost() or NX.on() then return end
    local x = MODEX.defs[MP.cfg.mode or ""]
    local f = x and type(x.hooks) == "table" and x.hooks.autoTeam or nil
    if type(f) ~= "function" then return end
    local pids = RDY.players()
    local ok, team = pcall(f, pids)
    if not ok then
        if NX.autoErr ~= tostring(team) then NX.autoErr = tostring(team); out("!! 玩法 %s 的 autoTeam 出错 %s", x.name, NX.autoErr) end
        return
    end
    if not team then return end
    out("多人：房里 %d 人上场，%s 自动改成%s", #pids, title(MP.cfg.mode), team >= 2 and "双人" or "单人")
    if team < 2 then RDY.mine = nil end      -- 队友走了：之前是答应两个人打的，别当场一个人开打
end
local function apply(why)
    local m, carry = NX.mode, NX.mine
    NX.mode, NX.mine, NX.peer, NX.going, NX.armAt = nil, nil, {}, nil, nil
    out("多人：换成下一个玩法 %s（%s）", m, why)
    local w = undoWait()
    RDY.mine = nil      -- 那次准备是给自己先玩的那个的
    MP.setMode(m)
    backAi(w)
    MP.autoTeam()      -- 先定单双人再算准备，不然按单人当场开打，等来的人上不了场（12-29 用户）
    notifyMpTag()
    NX.duelAt = m == "duel" and carry and now() or nil
    if carry and RDY.active() and not MODEX.noReady() then RDY.mine = RDY.want() end      -- 刚才已经确认过，不用再按一次准备
    say(title(m), T("房间已切换玩法", "The room has switched modes"), 4.0)
end
local function go(tn)
    NX.going = true
    out("多人：双方都准备好了，结束这局，换成 %s", NX.mode)
    if RULE.st == "fight" then RULE.rank = {}; enter("end", tn, "换成下一个玩法")      -- 走正常结束：成绩照交
    else enter("idle", tn, "换成下一个玩法") end
end
function NX.press()      -- 面板按钮。对方已经准备好 = 马上结束这局，要点两次
    if not (NX.on() and live()) then return end
    if NX.mine then NX.mine = nil; return end
    if #readyPids() >= need() and not (NX.armAt and now() - NX.armAt < NX.ARM) then NX.armAt = now(); return end
    NX.mine, NX.armAt = NX.mode, nil
end
local function hostStep(tn)
    if not NX.on() then NX.mine = nil; return end
    if live() then
        if NX.wait then NX.wait.ran = true end
        for _, pid in ipairs(readyPids()) do
            if not (NX.told and NX.told[pid] == NX.mode) then
                NX.told = NX.told or {}
                NX.told[pid] = NX.mode
                if not NX.mine then say(string.format(T("%s 已准备", "%s IS READY"), nameOf(pid)), MP.teamShortText(T, true) or string.format(T("面板中可切换至%s", "Switch to %s from the panel"), sp(NX.mode)), 4.0) end
            end
        end
        if NX.mine and #readyPids() >= need() then go(tn) end
        return
    end
    NX.told = nil
    if RULE.st ~= "idle" or MODEX.away() and not MODEX.solo() then return end      -- 还在切回自己的存档：切完再换，免得一换就开打
    if NX.going or #others() >= 1 then apply(NX.going and "双方准备" or "房里有人")
    elseif NX.wait and (NX.wait.ran or not RDY.mine) then      -- 打完了（或者没开起来就按 F1 取消了）：回到房间原来的玩法
        out("多人：等人时玩 %s 结束，恢复 %s", tostring(NX.wait.mode), NX.mode)
        NX.waitStop()
    end
end

-- ---------------------------------------------------------------- 客机
function NX.offer()      -- 房主挂着下一个玩法、我现在没上场：能准备
    if isHost() or not MP.inMp() then return nil end
    local h = NX.host
    if not h or now() - h.at >= NX.FRESH or not MP.modeKnown(h.mode) or watchingMe() then return nil end
    if live() and part(myPid()) or not live() and not RDY.watching() then return nil end
    return h.mode
end
function NX.toggle()
    local m = NX.offer()
    if not m then return false end
    NX.mine = NX.mine ~= m and m or nil
    out("多人：下一个玩法 %s，我%s", m, NX.mine and "准备好了" or "取消准备")
    say(NX.mine and T("已准备", "READY") or T("已取消准备", "NOT READY"), title(m) .. (NX.mine and (MP.teamShort(true) and " · " .. MP.teamShortText(T, true) or T(" · 等待房主", " · WAITING FOR THE HOST")) or ""), 2.5)
    return true
end
local function guestStep(tn)
    NX.mode = nil
    local m = NX.mine
    if not m then return end
    local h = NX.host
    if h and tn - h.at < NX.FRESH then
        if h.mode ~= m then NX.mine = nil end
        return
    end
    if RULE.st == "idle" and MP.roomMode() == m then      -- 房主换过来了：准备接着算数（对决照旧等叫号）
        if RDY.active() then
            if not MODEX.busy() and not MODEX.noReady() and not RDY.watching() then RDY.mine = RDY.want() end
            NX.mine = nil
        elseif MODEX.defs[m] == nil then NX.mine = nil end
    elseif h and tn - h.at > NX.KEEP then NX.mine = nil end
end

-- 我在观战，是因为房主等人时自己先玩着一个单人玩法（房间其实是别的玩法）：不是名额满了，写房主在玩什么（12-29 用户）
function NX.waitSeat(T_)
    local h = NX.hostNow
    if isHost() or not h or not live() or now() - h.at > NX.KEEP or h.mode == RULE.mode or not MP.modeKnown(h.mode) then return nil end
    return NX.waitText(RULE.mode, T_) .. (T_ or T)(" · 暂时观战", " · SPECTATING FOR NOW")
end
function NX.joinNote(pid)      -- 房主自己先玩着时有人进来：不写「名额已满」
    if not NX.on() then return nil end
    return string.format(T("%s 已加入", "%s JOINED"), nameOf(pid)), MP.teamShortText(T, true) or string.format(T("对方准备后切换至%s", "SWITCH TO %s WHEN THEY ARE READY"), sp(NX.mode))
end
function NX.backText(T_)      -- 我在等、房主正在切回自己的存档：写要换成什么，不写旧玩法的「全员准备后开局」
    if isHost() then      -- 房主：存档还差收尾、马上就换
        if RULE.st ~= "idle" or not NX.on() or not NX.going and #others() < 1 then return nil end
        return string.format((T_ or T)("即将切换至%s", "SWITCHING TO %s"), sp(NX.mode, T_))
    end
    local h = NX.host
    if RULE.st ~= "idle" or not (MP.hostSolo or MP.hostSoloEnd and now() - MP.hostSoloEnd < 2.0) or not h or now() - h.at >= NX.FRESH or not MP.modeKnown(h.mode) then return nil end
    return string.format((T_ or T)("房主返回后切换至%s", "SWITCHING TO %s WHEN THE HOST IS BACK"), sp(h.mode, T_))
end
-- 换成对决：刚才确认过的人被叫到号就替他准备，不用再按一次 F1。对决房发包时调（那条路不走 NX.step）
NX.DUEL_WAIT, NX.DUEL_GAP, NX.DUEL_TRIES = 150.0, 2.0, 5
function NX.duelStep(tn)
    if NX.mine then
        if NX.mine == "duel" and not NX.duelAt then NX.duelAt = tn end
        NX.mine = nil
    end
    local D = BOX__.DUEL
    if not NX.duelAt then return end
    if not D or tn - NX.duelAt > NX.DUEL_WAIT then NX.duelAt = nil; return end
    if D.state ~= "ready" or not D.isFighter() or NX.duelTry and tn - NX.duelTry < NX.DUEL_GAP then return end
    if D.readySet[myPid()] then NX.duelAt = nil; return end
    if MP.hostSolo or ST.travel or MODEX.busy() or MODEX.away() or MP.travelFar() then return end
    local opp = tonumber(D.fa) == myPid() and D.fb or D.fa      -- 对手还在路上：等他到，不算试过
    local theirs, p1 = NETP.pmap and NETP.pmap[opp], getP1()
    local mine = NETP.myMap or p1 and G.mapName and G.mapName(p1) or nil
    if not theirs or theirs ~= mine then return end
    NX.duelTry, NX.duelN = tn, (NX.duelN or 0) + 1
    out("多人：换成对决前已经确认过，直接准备")
    D.f1()
    if D.readySet[myPid()] or D.state ~= "ready" or NX.duelN >= NX.DUEL_TRIES then NX.duelAt, NX.duelN = nil, nil end      -- 装着禁用的东西：提示几次就不试了
end

-- ---------------------------------------------------------------- 多人模块调
function NX.step(tn) if isHost() then hostStep(tn) else guestStep(tn) end end
function NX.wire()
    if isHost() then
        local a, n = MP.teamShort(NX.on())
        return (NX.on() and "mnx=" .. NX.mode .. "\n" or "") .. (a and string.format("mts=%d:%d\n", a, n) or "")
    end
    return NX.mine and "mnr=" .. NX.mine .. "\n" or ""
end
function NX.feed(pid, t, tn, hostP)
    if pid == hostP and t.mnx and t.mnx:match("^[%a_]+$") then NX.host = { mode = t.mnx, at = tn } end
    if pid == hostP and t.mwo then      -- 每包都有 mwo：没带的就是没有了
        NX.hostNow = t.mnx and NX.host or nil
        local a, n = tostring(t.mts or ""):match("^(%d+):(%d+)$")
        NX.short = a and { min = tonumber(a), n = tonumber(n), at = tn } or nil
    end
    if isHost() and t.mwo then NX.peer[pid] = t.mnr and t.mnr:match("^[%a_]+$") or nil end      -- mwo 每包都有：没带 mnr = 没准备
end
function NX.reset()
    if NX.wait then      -- 离开房间：平时的设置回到进来之前
        local w = undoWait()
        if (w.ai or 0) > 0 and (MP.cfg.ai or 0) == 0 then MP.cfg.ai = w.ai; if MP.cfgSaveKey then MP.cfgSaveKey("ai") end end
    end
    NX.mode, NX.mine, NX.host, NX.peer, NX.told, NX.going, NX.armAt, NX.duelAt = nil, nil, nil, {}, nil, nil, nil, nil
    NX.hostNow, NX.short = nil, nil
end
function NX.tag()      -- 房间标签：玩法写下一个、写成没在打，附加说明里带上现在的玩法
    if not NX.on() then return nil end
    return NX.mode, "w-" .. runMode()
end
local GOLD, WHITE = { R = 255, G = 206, B = 120, A = 255 }, { R = 240, G = 240, B = 240, A = 255 }
function NX.hudRow()
    local tail = MP.teamShort(true) and " · " .. MP.teamShortText(T, true) or nil
    if isHost() then
        if not (NX.on() and live()) then return nil end
        local r = readyPids()
        if NX.mine then return { c = title(NX.mode) .. (tail or T(" · 等待对方准备", " · WAITING FOR THEM TO READY")), col = WHITE, size = 0.7, nolog = true } end
        if #r == 0 then return nil end
        return { c = string.format(T("%s · %s 已准备", "%s · %s IS READY"), title(NX.mode), nameOf(r[1])) .. (tail or ""), col = GOLD, size = 0.75, nolog = true }
    end
    local m = NX.offer()
    if not m then return nil end
    return { c = (NX.mine == m and title(m) .. T(" · 已准备", " · READY") or string.format(T("接下来：%s · F1 准备", "NEXT: %s · F1 TO READY"), title(m))) .. (tail or ""), col = NX.mine == m and WHITE or GOLD, size = 0.75, nolog = true }
end
function NX.panel(items, T_)
    T_ = T_ or T
    if isHost() then
        if not NX.can() then return end
        if NX.on() and live() then
            local n, lbl = #readyPids(), nil
            if NX.mine then lbl = T_("取消切换", "CANCEL THE SWITCH")
            elseif n < need() then lbl = MP.teamShort(true) and title(NX.mode, T_) .. " · " .. MP.teamShortText(T_, true) or string.format(T_("对方准备后切换至%s", "SWITCH TO %s WHEN THEY ARE READY"), sp(NX.mode, T_))
            elseif NX.armAt and now() - NX.armAt < NX.ARM then lbl = T_("再点一次：结束本局", "CLICK AGAIN TO END THIS RUN")
            else lbl = string.format(T_("开始%s（%d 人已准备）", "START %s (%d READY)"), sp(NX.mode, T_), n) end
            items[#items + 1] = { id = "nextgo", label = lbl, act = NX.press }
        end
        return
    end
    local m = NX.offer()
    if m then items[#items + 1] = { id = "nextgo", label = string.format(NX.mine == m and T_("取消准备：%s（F1）", "UNREADY: %s (F1)") or T_("准备：%s（F1）", "READY FOR %s (F1)"), title(m, T_)), act = NX.toggle } end
end
end
end
