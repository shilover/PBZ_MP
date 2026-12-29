-- pbz_multi_peer.lua —— 从 pbz_multi.lua 原样搬出来的一段：§287 PEER 收包排队 / 挑对手 / 驱动（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__, out, ST, G, valid, now, getP1 = P__.ctx, P__.BOX__, P__.out, P__.ST, P__.G, P__.valid, P__.now, P__.getP1
local getP1PC, FRIEND, T, RULE, factionFor, updatePuppetFactions, hostTakeBuff, inMatch = P__.getP1PC, P__.FRIEND, P__.T, P__.RULE, P__.factionFor, P__.updatePuppetFactions, P__.hostTakeBuff, P__.inMatch
local myPid, nameOf, isHost, part, hostPid, checkHostChange, MP, MODEX = P__.myPid, P__.nameOf, P__.isHost, P__.part, P__.hostPid, P__.checkHostChange, P__.MP, P__.MODEX
local loc, d2, turn, bossBarStep, LOCK_Z, NETP, tagDrop, aiPrefixed = P__.loc, P__.d2, P__.turn, P__.bossBarStep, P__.LOCK_Z, P__.NETP, P__.tagDrop, P__.aiPrefixed
local live, peerMod, netSpawn, netIdle, netDrop, wrap, followPrep, followStep = P__.live, P__.peerMod, P__.netSpawn, P__.netIdle, P__.netDrop, P__.wrap, P__.followPrep, P__.followStep
-- ---- §287 PEER：收包排队（招不算的时候挡掉招式号）、挑"你"、驱动、每帧
-- 招不算（对局里倒计时 / 倒地 / 没参加）：以前只记编号不放。现在包照样交给 PEER（位置 / 血量 / 换装照跟），
-- 只把 ev= 里的招去掉，并记下最大的号（evFloor）；之后的包只放比它大的 —— 不然一开打就把攒着的老招一次全放出来
-- （recvOne 断 5 秒以上按新连接、招式号从 0 重认，所以不能只靠它自己的 lastEvIn）。对方重启（序号倒退）清掉 evFloor
-- 12-08 §520 1c 到点的定时活儿先要一帧一个名额（基础包 SPREAD，经 ctx.spreadOk → MP.spreadOk）：轮不到不记时间、下次再问。
-- 老基础包没有 = 照旧到点就做。每帧必须做的（喂摇杆、摆位置、跟随）不排
local function spreadOk(name)
    if MP.spreadOk then return (MP.spreadOk(name)) end
    return true
end
MP.spreadOkOr = spreadOk
local function evMaxOf(ev)
    local mx
    for id in (ev or ""):gmatch("(%d+):") do id = tonumber(id); if not mx or id > mx then mx = id end end
    return mx
end
function MP.peerQueue(s, t, tn, counts)
    local seq = tonumber(t.seq)
    if seq and s.seqSeen and seq < s.seqSeen and (seq < s.seqSeen - 100 or tn - (s.lastAt or tn) > 5.0) then s.evFloor = nil end
    if seq then s.seqSeen = seq end
    local p = t
    if not counts then
        local mx = evMaxOf(t.ev)
        if mx and mx > (s.evFloor or -1) then s.evFloor = mx end
        if t.ev and t.ev ~= "" then
            p = {}
            for k, v in pairs(t) do p[k] = v end
            p.ev = ""
        end
    elseif s.evFloor and t.ev and t.ev ~= "" then
        local keep = {}
        for id, name in t.ev:gmatch("(%d+):([%w_]+)") do
            if tonumber(id) > s.evFloor then keep[#keep + 1] = id .. ":" .. name end
        end
        local ev = table.concat(keep, ",")
        if ev ~= t.ev then
            p = {}
            for k, v in pairs(t) do p[k] = v end
            p.ev = ev
        end
    end
    if ctx.peerPush then s.inbox = ctx.peerPush(s.inbox, p, 90); return end      -- 12-08 §520 1d 基础包共用（同样 90 个）
    s.inbox = s.inbox or {}
    s.inbox[#s.inbox + 1] = p
    if #s.inbox > 90 then table.remove(s.inbox, 1) end      -- 保险：逻辑停了（切图）时别一直攒
end

-- PEER 里的"你"（锁定目标、出招时对准、召唤物 / 火枪 / 独眼弓瞄准）= 这个人现在在打谁。包里只有 lk=1（锁着某人），没说锁的是谁：
-- 按他包里的朝向，在我和别的替身（都按包里 / 实际位置）里挑夹角最小的（TGT_RANGE 内、夹角 TGT_ANGLE 内）；都不像就挑最近的；
-- 一个都没有 = 我。两队时不挑他的队友。cands = { { X =, Y = }, ... }，返回下标或 nil
function MP.pickTgt(from, yaw, cands)
    local best, bestA, near, nearD = nil, math.huge, nil, math.huge
    for i, c in ipairs(cands or {}) do
        local dx, dy = c.X - from.X, c.Y - from.Y
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= MP.TGT_RANGE then
            local a = d > 1.0 and math.abs((math.deg(math.atan(dy, dx)) - yaw + 180.0) % 360.0 - 180.0) or 0.0
            if a < bestA then best, bestA = i, a end
            if d < nearD then near, nearD = i, d end
        end
    end
    if best and bestA <= MP.TGT_ANGLE then return best end
    return near
end

local function teamOfPid(pid)
    if not (RULE and MP.teamsOn(RULE.teams) and RULE.teamOf and inMatch and inMatch()) then return 0 end
    return RULE.teamOf[pid] or 0
end

local function peerTarget(s, tn)
    local p1 = getP1()
    if s.tgtAt and tn - s.tgtAt < 0.25 and valid(s.tgtPup) then return s.tgtPup end
    s.tgtAt = tn
    local chosen, tag = p1, "你"
    local yaw = s.last and tonumber(s.last.yaw)
    -- §335 AI 自己报它在打谁（atg=<编号>，0 = 没目标）：照着它对准。以前靠猜、猜的时候又不算别的 AI，
    -- 结果队友 AI 没候选就默认对着你砍（用户 11-15："刚开局的时候我的队友就是面向我砍的"），打别的 AI 时也是对着你 / 空气出招
    local atg = MP.isAiPid(s.idx) and s.last and tonumber(s.last.atg) or nil
    if atg then
        if atg > 0 and atg == myPid() then
            chosen, tag = p1, "你"
        elseif atg > 0 and NETP.side[atg] and valid(NETP.side[atg].pup) then
            chosen, tag = NETP.side[atg].pup, NETP.side[atg].tag or (atg .. "号")
        else
            return s.tgtPup        -- 没目标 / 目标不在：不换（尤其别默认对着你）
        end
    elseif s.aim and yaw then
        local cands, who = {}, {}
        local sTm = teamOfPid(s.idx)
        -- §326 复测 4：AI 不打 AI（AI 自己选目标只挑真人），猜 AI 在打谁时也不把别的 AI 算进候选
        -- §326.2：游戏里 13:59 复测 AI4 在场时还在出"2号：在打 4号"——只看 MP.aiSet()（会话里的 mpai=）不够，
        -- 改用 MP.isAiPid（会话 mpai= / 替身昵称 [AI] / 成员名单都认，编号先 tonumber）
        local sIsAi = MP.isAiPid(s.idx)
        local function add(pup, at, pid, name)
            if not (valid(pup) and at) then return end
            if sTm ~= 0 and teamOfPid(pid) == sTm then return end
            if sIsAi and pid and MP.isAiPid(pid) then return end
            cands[#cands + 1] = { X = at.X, Y = at.Y }
            who[#who + 1] = { pup = pup, tag = name }
        end
        add(p1, valid(p1) and loc(p1), myPid and myPid(), "你")
        for _, o in ipairs(NETP.list) do
            if o ~= s and not o.idle and not o.fallen then add(o.pup, o.aim, o.idx, o.tag) end
        end
        local i = MP.pickTgt(s.aim, yaw, cands)
        if i then chosen, tag = who[i].pup, who[i].tag end
    end
    local same = valid(chosen) and valid(s.tgtPup) and (G.sameObj and G.sameObj(chosen, s.tgtPup) or chosen == s.tgtPup)
    if not same then
        s.tgtPup = chosen
        -- NET.drive 的锁定只在 替身 × lk 变了时重设：换人了让它下一次重锁
        if s.peer and s.peer.st then s.peer.st.lockSetKey = nil end
        s.tgtN = (s.tgtN or 0) + 1
        if s.tgtTag ~= tag and s.tgtN <= 30 then out("多人 %s：在打 %s", s.tag, tag) end
        s.tgtTag = tag
    end
    return s.tgtPup
end
MP._peerTarget = peerTarget     -- 测试用

function MP.noteContact(pupOrPid, tn)
    tn = tn or now()
    local pid
    if type(pupOrPid) == "number" then
        pid = pupOrPid
    elseif pupOrPid then
        for _, s in ipairs(NETP.list or {}) do
            if s.pup == pupOrPid or (G.sameObj and G.sameObj(s.pup, pupOrPid)) then
                pid = s.idx
                break
            end
        end
        if not pid and NETP.side then
            for id, s in pairs(NETP.side) do
                if s.pup == pupOrPid or (G.sameObj and G.sameObj(s.pup, pupOrPid)) then
                    pid = id
                    break
                end
            end
        end
    end
    -- §299 只在我自己参战的多人对局交手中记（对决只有两位选手，不用归属；出局 / 观战时替身互打不算我）
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return end
    if RULE.st ~= "fight" or not part(myPid()) then return end
    if pid and pid ~= myPid() then
        RULE.touched = RULE.touched or {}
        RULE.touched[pid] = tn
        local side = NETP.side[pid]
        if side and MP.isAiPid(pid) then side.aiContactAt = tn end
    end
end

local function myRfp()
    if MP._myRfp then return MP._myRfp() end
    if ctx.myRfp then return ctx.myRfp() end
    return nil
end
MP.myRfp = myRfp

-- §299 对局主机核对每位玩家的规则指纹。rfp= 是"局号:指纹"，不在对局里发 "-"，所以只在对局中、同一局号时比：
--   nil = 还不能比（没开局 / 局号还没对上 / 我不是对局主机）；"none" = 收到过这人的包但从来不带 rfp=（旧版本）
function MP.rfpStatus(pid)
    if not isHost() or pid == myPid() then return nil end
    if MP.isAiPid(pid) then return nil end     -- §326 复测 5：AI 没有规则指纹，跳过检查（不标、不当规则不一致）
    local info = RULE.peerRfp and RULE.peerRfp[pid]
    if not info then
        return (RULE.peerSeen and RULE.peerSeen[pid]) and "none" or nil
    end
    if not info.mid or not info.fp then return nil end
    local mw = myRfp()
    local mmid, mfp = (mw or ""):match("^(%d+):(%x+)$")
    if not mmid or tonumber(mmid) ~= info.mid then return nil end
    return info.fp ~= mfp and "diff" or "match"
end

-- 判定是否是远程 / 召唤物技能（允许在 6m 外且稍长窗口内命中 AI）
MP.AI_ATK_WIN = 0.6
MP.AI_RANGED_WIN = 1.2
MP.AI_MELEE_DIST = 600.0
local function isRangedOrSummon(name)
    if type(name) ~= "string" or name == "" then return false end
    for _, p in ipairs({ "Bow", "Gong", "Arrow", "Gun", "HuoQiang", "Dart", "FeiBiao", "ZiMingJian", "HuoLiuXing",
                         "Summon", "ZhaoJiLing", "SiXian", "SiZhuChuan", "HuaShan", "Remote", "Bullet", "Projectile", "Throw" }) do
        if name:find(p, 1, true) then return true end
    end
    return false
end

MP.AI_LIVE_MAX = 8.0
-- §357 挨打的 AI 附近（近战距离内）有没有别的替身正在出招（不分队）
function MP.otherAttackerNear(s, sLoc, tn)
    for _, o in ipairs(NETP.list or {}) do
        if o ~= s and not o.idle and not o.fallen and valid(o.pup) then
            local om = G.montageOf and (G.montageOf(o.pup) or "") or ""
            if (o.atkAt and tn - o.atkAt <= 0.8) or (om ~= "" and MP.isAtkMontage(om)) then
                local oLoc = loc(o.pup)
                if not oLoc or not sLoc or d2(oLoc, sLoc) <= MP.AI_MELEE_DIST then return true end
            end
        end
    end
    return false
end

-- 本地 AI 受击归因（两队/三队队友替身也能本地打伤敌方 AI；收紧时间+距离+排除近处正在出招的友方替身）
-- §386：先看钩子读到的真实出手者；读到了就按它记（我 → 算我；别的 AI / 队友 → 返回 srcPid 让上层走 mta 或不算），
-- 读不到才走原来的时间窗 + 距离猜测。返回值多了 依据 / 真实出手者编号。
local function shouldAttributeAiDrop(s, tn)
    local srcPid, srcHow = MP.hitsrcFor(s.pup, tn)
    if srcPid == nil then srcPid, srcHow = MP.hitsrcPayload(s.pup, tn) end
    if srcPid ~= nil then
        if srcPid == myPid() then
            if RULE.my ~= 0 then return false, nil, srcHow, srcPid end     -- §336 我倒地 / 出局时打出的不算我的
            local atkId = 0
            if ctx.myAtkInfo then atkId = ctx.myAtkInfo() or 0 end
            return true, tonumber(atkId) or 0, srcHow
        end
        return false, nil, srcHow, srcPid
    end
    if MP.takenOn() then return false, nil, "none" end      -- §499 钩子挂着：没认出是我打的就不是我打的，不再按出招时间猜
    if RULE.my ~= 0 then return false, nil end      -- §336 我倒地 / 出局时打出的不算我的
    local atkId, atkAt, atkName = nil, nil, nil
    if ctx.myAtkInfo then atkId, atkAt, atkName = ctx.myAtkInfo() end
    if (not atkName or atkName == "") and atkId and atkId > 0 and ctx.atkNameOf then
        atkName = ctx.atkNameOf(atkId)
    end
    local ranged = isRangedOrSummon(atkName)
    local p1 = getP1 and getP1() or nil
    local sLoc = valid(s.pup) and loc(s.pup) or nil
    local p1Loc = (valid(p1) and sLoc) and loc(p1) or nil
    local myDist = (p1Loc and sLoc) and d2(p1Loc, sLoc) or nil
    if myDist and not ranged and myDist > MP.AI_MELEE_DIST then
        return false, nil
    end
    local win = ranged and MP.AI_RANGED_WIN or MP.AI_ATK_WIN
    local recentAtk = atkId and atkAt and (tn - atkAt <= win)
    local recentContact = s.aiContactAt and (tn - s.aiContactAt <= MP.AI_ATK_WIN) and atkId and atkAt and (tn - atkAt <= 1.2)
    local liveUsed = false
    -- §357 起手慢 / 后段才打到的招（重武器连段末段、蓄力、大招）：掉血时这招还挂在我身上就算我的（最多 AI_LIVE_MAX 秒），
    -- 以前过了 0.6 秒（有受击 1.2 秒）一律不算，AI 一点血不掉。放宽的这条另外要求附近没有别的替身在出招（不管哪队），免得把别人的刀算我头上
    if not recentAtk and not recentContact and atkId and atkAt and tn - atkAt <= MP.AI_LIVE_MAX
       and ctx.myAtkLive and ctx.myAtkLive() and not MP.otherAttackerNear(s, sLoc, tn) then
        MP.liveAttr = (MP.liveAttr or 0) + 1
        if MP.liveAttr <= 20 or MP.liveAttr % 50 == 0 then
            out(string.format("§357 多人 AI #%d 掉血：我的招 %s 放出 %.1f 秒、还在放 → 算我的（第 %d 次）", s.idx, tostring(atkName), tn - atkAt, MP.liveAttr))
        end
        recentAtk = true
        liveUsed = true
    end
    if not recentAtk and not recentContact then
        return false, nil
    end
    if MP.teamsOn(RULE.teams) then
        for _, o in ipairs(NETP.list or {}) do
            if o ~= s and not o.idle and not o.fallen and valid(o.pup) and factionFor and factionFor(o) == FRIEND then
                local om = G.montageOf and (G.montageOf(o.pup) or "") or ""
                local oAtking = (o.atkAt and tn - o.atkAt <= 0.8) or (om ~= "" and MP.isAtkMontage(om))
                if oAtking then
                    local oLoc = loc(o.pup)
                    if not oLoc or not sLoc or d2(oLoc, sLoc) <= MP.AI_MELEE_DIST then
                        return false, nil
                    end
                end
            end
        end
    end
    return true, tonumber(atkId) or 0, liveUsed and "live" or (recentContact and "contact" or "window")
end

-- §335 AI 打 AI：只有房主报（AI 在房主那边跑，每台都报会重复扣）。AI 替身本机掉血、又不是我打的 →
-- 找附近刚出过招、和挨打的不同队的 AI 替身（近战 6 米 × 1.5、1.2 秒内），最近的那个算出手的
MP.AI_VS_AI_DIST = MP.AI_MELEE_DIST * 1.5
local function aiAttackerOf(s, tn)
    if not (isHost() and MP.isAiPid(s.idx)) then return nil end
    local sLoc = valid(s.pup) and loc(s.pup) or nil
    if not sLoc then return nil end
    local teams = MP.teamsOn(RULE.teams) and RULE.teamOf
    local best, bestD
    for _, o in ipairs(NETP.list or {}) do
        if o ~= s and MP.isAiPid(o.idx) and part(o.idx) and not o.idle and not o.fallen and valid(o.pup)
           and o.atkAt and tn - o.atkAt <= MP.AI_RANGED_WIN
           and not (teams and (teams[o.idx] or 0) == (teams[s.idx] or -1)) then
            local oLoc = loc(o.pup)
            local d = oLoc and d2(oLoc, sLoc) or nil
            if d and d <= MP.AI_VS_AI_DIST and (not bestD or d < bestD) then best, bestD = o, d end
        end
    end
    return best
end
MP._aiAttackerOf = aiAttackerOf

local function noteAiVsAi(atk, vic, drop, tn, how)
    RULE.mta = RULE.mta or {}
    local pk = atk .. ":" .. vic
    RULE.mtaSeg = RULE.mtaSeg or {}
    local sg = RULE.mtaSeg[pk]
    if not sg or tn - (sg.at or 0) > 0.5 then      -- 停了 0.5 秒算新的一段（联机程序按 出手:段 记累计，别和上一段的累计混）
        sg = { n = ((sg and sg.n) or 0) + 1, at = tn }
        RULE.mtaSeg[pk] = sg
    end
    sg.at = tn
    local key = pk .. ":" .. sg.n
    local e = RULE.mta[key]
    if not e then e = { atk = atk, vic = vic, seg = sg.n, dmg = 0.0, at = tn, how = how or "mta" }; RULE.mta[key] = e end
    e.dmg = e.dmg + drop
    e.at = tn
    if how then e.how = how end
end
MP._noteAiVsAi = noteAiVsAi

-- 逻辑（30 次 / 秒）：攒下的包 + 驱动，一次 PEER 交换做完（同观战 SP logic）。倒地的不驱动（倒地动作别被跟随 / 受击盖掉），包扔掉
local replayPeer = wrap("·多人替身状态回放", function(PM, peer, tgt, tn, inbox)
    return PM.step(peer, tgt, tn, inbox)
end)
local selectPeerTarget = wrap("·多人替身选目标", peerTarget)

local peerStep = wrap("·多人替身驱动", function(s, tn)
    local PM = peerMod()
    if not (PM and s.peer) then return end
    if s.fallen then s.inbox = nil; s.aiTrackedHp = nil; return end
    if s.idle and not (s.inbox and #s.inbox > 0) then s.aiTrackedHp = nil; return end
    local isAi = MP.isAiPid(s.idx)
    -- §335 房主就算只看不上场也要盯着 AI 掉血（AI 打 AI 只有房主报）
    if isAi and RULE.st == "fight" and (part(myPid()) or isHost()) and not s.idle and valid(s.pup) then
        local curHp = G.hpOf and G.hpOf(s.pup) or nil
        if curHp and s.aiTrackedHp and curHp < s.aiTrackedHp - 0.5 then
            local drop = s.aiTrackedHp - curHp
            local okAttr, atkId, attrHow, srcPid = false, nil, nil, nil
            if part(myPid()) then okAttr, atkId, attrHow, srcPid = shouldAttributeAiDrop(s, tn) end
            -- §499 这一拍里挨的每一下按出手者拆开，**只记日志对照、不改上报的数**：AI 替身的血量会被随时改成 AI 回报的真实血量
            -- （main.lua"替身血量按对方回报校正"），这里的 drop 本来就混着校正、后面还要经 calcTouch 按招式折算；
            -- 换成钩子的每下伤害等于改了上报口径，12-02 20:05 实测两边差 1.2–30 倍，没弄清前不替换
            local shares, sharesTotal, sharesN = MP.takenShares(s.pup, s.aiTakenT, s.aiTrackedHp)
            if shares then
                local whose = okAttr and myPid() or srcPid
                local part0 = whose and shares[whose] or nil
                if part0 and part0 > 0 and math.abs(part0 - drop) > 0.5 then
                    MP.splitLogs = (MP.splitLogs or 0) + 1
                    if MP.splitLogs <= 20 then
                        local a = {}
                        for k, v in pairs(shares) do a[#a + 1] = string.format("%s %.0f", k == 0 and "非玩家" or tostring(nameOf and nameOf(k) or k), v) end
                        out("§499 对照（不改上报）：%s 这一拍掉血 %.0f，钩子记 %d 下：%s（%s 的 %.0f）", tostring(nameOf and nameOf(s.idx) or s.idx), drop, sharesN,
                            table.concat(a, "，"), tostring(nameOf and nameOf(whose) or whose), part0)
                    end
                end
            end
            if okAttr then
                local moveId = (atkId and atkId > 0) and atkId or 0
                if moveId == 0 then
                    if not s.aiFbAt or tn - s.aiFbAt > 0.5 then
                        s.aiFbId = (s.aiFbId or 0) + 1
                    end
                    s.aiFbAt = tn
                    moveId = s.aiFbId
                end
                RULE.mtd = RULE.mtd or {}
                local key = s.idx .. ":" .. moveId
                local entry = RULE.mtd[key]
                local prevDmg = entry and entry.dmg or 0.0
                local scaled = drop
                if moveId > 0 and ctx.calcTouch then
                    scaled = ctx.calcTouch(moveId, drop, tn, prevDmg, key)
                end
                if scaled and scaled > 0 then
                    if not entry then
                        entry = { pid = s.idx, mid = moveId, dmg = 0.0, at = tn }
                        RULE.mtd[key] = entry
                    end
                    entry.dmg = entry.dmg + scaled
                    entry.at = tn
                    entry.how = attrHow or "window"      -- §386 诊断用：src / window / contact / live
                end
            elseif srcPid ~= nil then
                -- §386 钩子读到了别的出手者：是我以外的人，就不算我的。是别的 AI（且不同队）→ 走 §335 的 mta 按它记；
                -- 是队友 / 观众 / 认不出玩家的东西 → 不记（不再让"我最近出过招"把别人的伤害冒领成我的）。
                local teams = MP.teamsOn(RULE.teams) and RULE.teamOf
                local sameTm = teams and ((teams[srcPid] or 0) == (teams[s.idx] or -1))
                if srcPid ~= myPid() and isHost() and MP.isAiPid(srcPid) and not sameTm then
                    noteAiVsAi(srcPid, s.idx, drop, tn, "src")
                end
            else
                -- 钩子没读到（没挂上 / 没这条记录）：照旧 §335 由房主看是不是别的 AI 打的
                -- （替身打替身的伤害已经按对方出招时的倍率算过，不再折算）
                local atk = not MP.takenOn() and aiAttackerOf(s, tn) or nil      -- §499 钩子挂着就不猜
                if atk then noteAiVsAi(atk.idx, s.idx, drop, tn) end
            end
        end
    end
    local tgt = selectPeerTarget(s, tn)
    local inbox = s.inbox
    s.inbox = nil
    -- 12-02 卡顿：收一个包 ~0.7 ms（9 个假玩家围着打时收包 100 ms/秒）。包里的字段本来就按"丢包也没事"设计（位置是最新值，
    -- 出招 / 受击 / 破防 / 结果都带序号或是最近几条的累计），攒了好几个包时只收最新那个 = 中间几个当丢了。对决不动（照旧逐个收）
    if inbox and #inbox > 1 and not (BOX__.DUEL ~= nil and BOX__.DUEL.isDuel()) and MP.LOD.ON and ctx.peerNewest then
        local skipped      -- 12-08 §520 1d 基础包共用（PEER.newest）；对决照旧逐个收
        inbox, skipped = ctx.peerNewest(inbox)
        MP.inboxSkipped = (MP.inboxSkipped or 0) + skipped
    elseif inbox and #inbox > 1 and not (BOX__.DUEL ~= nil and BOX__.DUEL.isDuel()) and MP.LOD.ON then
        local best, bs = nil, nil
        for _, pk in ipairs(inbox) do
            local q = tonumber(pk.seq) or -1
            if not bs or q >= bs then best, bs = pk, q end
        end
        MP.inboxSkipped = (MP.inboxSkipped or 0) + #inbox - 1
        inbox = { best }
    end
    replayPeer(PM, s.peer, valid(tgt) and tgt or getP1(), tn, inbox)
    if isAi and valid(s.pup) then
        -- §301 多人本地 AI 战斗期间维持本机当前 Health 为满血（Health_Max 不变），避免 AI 残血时一刀伤害被本机剩余血量截断
        if RULE.st == "fight" and not s.idle and not s.fallen and (s.duelHp == nil or s.duelHp > 0) then
            local hm = (G.attrOf and G.attrOf(s.pup, "Health_Max")) or s.duelHpm
            local chp = G.hpOf and G.hpOf(s.pup) or nil
            if hm and hm > 0 and G.setAttr and (not chp or math.abs(chp - hm) > 0.5) then
                G.setAttr(s.pup, "Health", hm)
            end
        end
        s.aiTrackedHp = G.hpOf and G.hpOf(s.pup) or nil
        s.aiTakenT = os.clock()          -- §499 下一拍按钩子记录拆分从这一刻起
    else
        s.aiTrackedHp = nil
        s.aiTakenT = nil
    end
    local n = (s.peer.fired or 0) + (s.peer.failed or 0)
    if n > (s.peerN or 0) then s.atkAt = tn end      -- 死亡归属（ruleTick 谁打的）看它
    s.peerN = n
end)
MP._peerStep = peerStep

-- 每帧：喂摇杆、掐本机反应、锁定点、NPM 严格跟随（同观战 SP frame）
local peerFrame = wrap("·多人替身每帧", function(s)
    local PM = peerMod()
    if PM and s.peer then PM.frame(s.peer, valid(s.tgtPup) and s.tgtPup or getP1()) end
end)

-- 严格跟随（同观战 SP.followFrame）：每帧往"包里位置 + 速度 × 包龄"拉；锁定点跟着放到同一处（不再单独读一次位置）
local followOne = wrap("·多人跟随", function(s, L, tn)
    local aim = s.aim
    if not (aim and tn - aim.at < 1.0) then return end
    local cur = loc(s.pup)
    if not cur then return end
    local dt = s.followAt and (tn - s.followAt) or 0.016
    s.followAt = tn
    local x, y, snap, err = followStep(cur, aim, tn, dt)
    local z = cur.Z
    if not aim.air and aim.Z and math.abs(aim.Z - cur.Z) > 300.0 then z, snap = aim.Z + 20.0, true end
    pcall(function() s.pup:K2_SetActorLocation({ X = x, Y = y, Z = z }, false, {}, snap) end)
    s.errMax = math.max(s.errMax or 0, err)
    if snap then s.snaps = (s.snaps or 0) + 1 end
    -- 锁定点（main.lua §19 那套，只认对战替身）：每 2 帧放一次就够
    s.lockTick = (s.lockTick or 0) + 1
    if s.lockTick % 2 == 0 and valid(s.lockComp) then
        -- 12-08 §522 3b 基础包的 fixPuppetLockPoint（传这个替身 / 它的表 / 生成时记下的组件；多了"差不到 3 厘米不放"）；老基础包没有 = 照旧每次放
        if ctx and ctx.fixLockPoint then pcall(ctx.fixLockPoint, { X = x, Y = y, Z = z }, s.pup, s, s.lockComp)
        else pcall(function() s.lockComp:K2_SetWorldLocation({ X = x, Y = y, Z = z + LOCK_Z }, false, {}, true) end) end
    end
end)

-- 走路动画 / 转身：以前每个包都做（2 人 ×25 包/秒），改成逻辑 10 次 / 秒。
-- 写速度只为了让动画蓝图播跑步（位置由 followOne 拉），用生成时记下的移动组件
local walkTurn = wrap("·多人走路转身", function(s, tn)
    local aim = s.aim
    if not aim or tn - aim.at > 1.0 then s.feed = nil; return end
    local cur = loc(s.pup)
    if not cur then return end
    local vx, vy = aim.vx, aim.vy
    local sp = math.sqrt(vx * vx + vy * vy)
    if valid(s.cm) then
        local vz = 0.0
        pcall(function() vz = s.cm.Velocity.Z end)
        pcall(function() s.cm.Velocity = { X = vx, Y = vy, Z = vz } end)
    end
    s.feed = sp > 20.0 and { dir = { X = vx / sp, Y = vy / sp, Z = 0.0 }, scale = math.min(1.0, sp / 600.0), left = 6 } or nil
    if G.montageOf(s.pup) == "" and s.last then turn(s, tonumber(s.last.yaw) or 0) end
end)

local dressOne = wrap("·多人换装", function(s, L) pcall(L.dress, s) end)
-- M3 血条（用户 11-11 定）：Boss 血条只给"我锁定的那个人"，换锁定就换；其他人用头顶 UMG 小血条
-- （借 obs 观战头顶名字 §167.8 那套投影，pbz_game.lua 的 nameTagNew(withBar=true)）。
-- 人数不再被 3 条 Boss 血条卡住；头顶血条只在数值变了时写，投影 4 次 / 秒。
MP.BAR_MAX = 3
MP.TAG_UP = 120.0
function MP.barPlan(sides, lockPup)
    local boss, overhead = nil, {}
    for _, s in ipairs(sides or {}) do
        if lockPup and valid(s.pup) and G.sameObj(s.pup, lockPup) and not s.idle then
            boss = s
        else
            overhead[#overhead + 1] = s
        end
    end
    return boss, overhead
end
function MP.barKey(s)
    return string.format("%s|%s|%s|%s|%s|%s|%s", tostring(s.name), tostring(s.hp), tostring(s.hpm),
        tostring(s.sh), tostring(s.shm), tostring(s.pst), tostring(s.barMode))
end
local function lockTargetNow()
    local p1 = getP1()
    if not valid(p1) then return nil end
    local t = G.lockTargetActor and G.lockTargetActor(p1) or G.lockingTarget(p1)     -- 11-15 瞄准组件时要取出被锁的角色（以前拿到组件本身，Boss 血条永远不切）
    return valid(t) and t or nil
end
tagDrop = function(s)
    if s.nameTag then G.nameTagRemove(s.nameTag); s.nameTag, s.ohKey = nil, nil end
end
-- 新建头顶条一次最多一个。不能再要一帧一个的名额：画血条这一步已经占着这一帧，套着再要永远轮不到（12-09 到 12-22 头顶条因此一个都没建成）
local function tagGate(tn)
    if NETP.tagBuiltAt == tn then return false end
    NETP.tagBuiltAt = tn
    return true
end
local function overheadStep(s, tn, pc)
    if not valid(pc) then return end
    local OH = ctx.ohTag      -- 12-08 §522 3d 基础包带缓存的头顶条（建 / 只在变了时写，同下面）；老基础包没有 = 下面照旧
    if OH and OH.ensure then
        if not OH.ensure(s, pc, tn, { withBar = true, every = 5.0, gate = function() return tagGate(tn) end,
            made = function() out("多人 %s：头顶血条界面已建好", s.tag) end }) then return end
    elseif not s.nameTag then
        if tn < (s.tagTryAt or 0) then return end
        if not tagGate(tn) then return end
        s.tagTryAt = tn + 5.0
        s.nameTag = G.nameTagNew(pc, true)
        if s.nameTag then out("多人 %s：头顶血条界面已建好", s.tag) end
    end
    if not s.nameTag then return end
    -- 12-01 头顶血条用游戏小怪血条（G.nameTagBind 挂到这个替身上）；它自己也按替身属性画，联机时每 0.5 秒按包里的数重写一次盖回去
    if G.nameTagBind then G.nameTagBind(s.nameTag, s.pup) end
    local key = MP.barKey(s)
    local function writeBars(changed, force)
        if changed then G.nameTagSet(s.nameTag, (s.name ~= "" and s.name) or s.tag) end
        local hp, hm, sc, sm = s.hp, s.hpm, s.sh, s.shm
        if not (hp and hm) and G.attrOf then hp, hm = G.attrOf(s.pup, "Health"), G.attrOf(s.pup, "Health_Max") end
        if not (sc and sm) and G.attrOf then sc, sm = G.attrOf(s.pup, "Shachi"), G.attrOf(s.pup, "Shachi_Max") end
        if G.nameTagBar then G.nameTagBar(s.nameTag, (hp and hm and hm > 0) and (hp / hm) or nil, force) end
        -- §295 "只显示血"（barMode 1）杀气条写空
        if G.nameTagShachi then G.nameTagShachi(s.nameTag, (s.barMode == 1) and 0 or ((sc and sm and sm > 0) and (sc / sm) or nil), force) end
    end
    if OH and OH.write then OH.write(s, tn, key, writeBars, 0.5)
    else
        local force = tn - (s.ohAt or -100) >= 0.5
        if key ~= s.ohKey or force then
            local changed = key ~= s.ohKey
            s.ohKey, s.ohAt = key, tn
            writeBars(changed, force)
        end
    end
    -- 11-15 队友（分队开着、同一队，MP.isAlly）绿条，其他红条；nameTagBarColor 自己只在变了时写
    if G.nameTagBarColor then G.nameTagBarColor(s.nameTag, MP.isAlly(s)) end
    -- 12-01 扩展玩法限制头顶名字 / 血条的显示距离（tagRange 钩子，米）；跟血条一个频率问，每帧只比距离
    local xd = MODEX.cur()
    if xd and type(xd.tagRange) == "function" then
        local okR, r = pcall(xd.tagRange, s.idx)
        s.tagRange = okR and tonumber(r) or nil
    else
        s.tagRange = nil
    end
    s.tagPc = pc      -- 摆位置在 MP.placeTags 里每帧做
end
-- §310（11-14 实测：头顶血条 4 次 / 秒投影，跟着人一卡一卡）：每帧把有血条的投到头顶（血量 / 名字仍只在变了时写）
function MP.placeTags()
    local hide = UIM and UIM.hideMod()
    for _, e in pairs(RULE.myBuffFx or {}) do     -- 11-15 地上道具的文字标签
        if e.tag and e.pc then G.nameTagPlace(e.tag, e.pc, (not hide) and { X = e.x, Y = e.y, Z = (e.z or 0) + MP.BUFF_TAG_UP } or nil) end
    end
    local me = nil
    for _, s in ipairs(NETP.list) do
        if s.nameTag and s.tagPc and not s.idle then
            local l = valid(s.pup) and loc(s.pup)
            if l and s.tagRange then      -- 12-01 扩展玩法限距离（tagRange）：超出就不画
                if me == nil then local p1 = getP1(); me = (valid(p1) and loc(p1)) or false end
                if me and (l.X - me.X) ^ 2 + (l.Y - me.Y) ^ 2 + (l.Z - me.Z) ^ 2 > (s.tagRange * 100.0) ^ 2 then l = nil end
            end
            if ctx and ctx.ohTag and ctx.ohTag.place then ctx.ohTag.place(s.nameTag, s.tagPc, l, MP.TAG_UP, UIM and UIM.hideMod())     -- 12-08 §522 3d（同下面）
            else G.nameTagPlace(s.nameTag, s.tagPc, (l and not (UIM and UIM.hideMod())) and { X = l.X, Y = l.Y, Z = l.Z + MP.TAG_UP } or nil) end     -- §314 界面三态 1 / 2 档藏头顶名字 / 血条
        end
    end
end

-- §295 房间设置"对手血条"（2 血量+杀气 / 1 只显示血 / 0 不显示）只管对手：队友（两队模式同阵营）照常显示
function MP.barModeFor(s, mode)
    if mode == nil or mode >= 2 then return 2 end
    if MP.isAlly and MP.isAlly(s) then return 2 end     -- 11-15 按队伍判断（保护期间的临时阵营不算）
    return mode
end
local barsStep = wrap("·多人血条", function(tn)
    local p1 = getP1()
    local pc = getP1PC and getP1PC() or nil
    local lock = lockTargetNow()
    local mode = ctx.barMode and ctx.barMode() or 2
    -- 观战的人（多人里出局在看 / 对决里没上场）看全的；只有正在打的人按"对手血条"设置
    if MP.specView and MP.specView.on then mode = 2 end      -- SPEC 在文件后面才声明，这里用 MP.specView
    local duelBoss = nil
    if BOX__.DUEL ~= nil and BOX__.DUEL.isDuel() then
        local me = myPid()
        mode = 2
        -- §307 D9：对决里选手的 Boss 血条一直是对手（不看锁定），同旧版 OPPBAR；观众照旧
        if (me == BOX__.DUEL.fa or me == BOX__.DUEL.fb) and (BOX__.DUEL.state == "cd" or BOX__.DUEL.state == "fight" or BOX__.DUEL.state == "rend") then
            local opp = (me == BOX__.DUEL.fa) and BOX__.DUEL.fb or BOX__.DUEL.fa
            local so = NETP.side[opp]
            if so and valid(so.pup) and not so.idle then duelBoss = so end
        end
    end
    local shown = {}
    for _, s in ipairs(NETP.list) do
        s.barMode = MP.barModeFor(s, mode)
        if s.barMode > 0 then shown[#shown + 1] = s end
    end
    if #shown < #NETP.list and not NETP.barHideLogged then
        NETP.barHideLogged = true
        out("多人：房间设置不显示对手血条（%d 个替身不画血条）", #NETP.list - #shown)
    elseif #shown == #NETP.list then NETP.barHideLogged = nil end
    local boss, overhead = MP.barPlan(shown, lock)
    if duelBoss then          -- 对决选手：对手的 Boss 血条一直显示，别让他再叠一个头顶条
        boss, overhead = duelBoss, {}
        for _, s in ipairs(shown) do if s ~= boss then overhead[#overhead + 1] = s end end
    end
    -- 11-17 用户"对战的两个人没各自注册 boss 血条"：对决观众在开打后（倒计时 / 交手 / 回合之间）两位选手各一条 Boss 血条（同旧版观战）
    local bosses = { boss }
    if BOX__.DUEL ~= nil and BOX__.DUEL.isDuel() and not duelBoss
        and (BOX__.DUEL.state == "cd" or BOX__.DUEL.state == "fight" or BOX__.DUEL.state == "rend") then
        local me = myPid()
        if me ~= BOX__.DUEL.fa and me ~= BOX__.DUEL.fb then
            local sa, sb = NETP.side[BOX__.DUEL.fa], NETP.side[BOX__.DUEL.fb]
            bosses = {}
            for _, x in ipairs({ sa, sb }) do
                if x and valid(x.pup) and not x.idle and x.barMode > 0 then bosses[#bosses + 1] = x end
            end
            boss = bosses[1]
            overhead = {}
            for _, s in ipairs(shown) do if s ~= sa and s ~= sb then overhead[#overhead + 1] = s end end
        end
    end
    local solo = MP.inSolo()
    if solo then boss, bosses, overhead = nil, {}, {} end
    local isBoss = {}
    for _, b in ipairs(bosses) do isBoss[b] = true end
    if NETP.boss ~= boss then
        if NETP.boss and NETP.boss.barReg and not isBoss[NETP.boss] then
            G.bossBarHide(NETP.boss.pup)
            NETP.boss.barReg, NETP.boss.bar, NETP.boss.barMiss = false, nil, 0
        end
        NETP.boss = boss
        if boss then out("多人：Boss 血条换成 %s%s", boss.tag, #bosses > 1 and "（对决观众：两位选手各一条）" or "（锁定）") end
    end
    local claimed = {}
    for _, s in ipairs(overhead) do
        if valid(s.bar) then claimed[#claimed + 1] = s.bar end
    end
    for _, s in ipairs(NETP.list) do
        if not isBoss[s] and s.barReg then
            G.bossBarHide(s.pup)
            s.barReg, s.bar, s.barMiss, s.barWant = false, nil, 0, false
        end
        if solo or s.idle or not valid(s.pup) or s.barMode == 0 then      -- §295 不显示对手血条：头顶条也收
            tagDrop(s)
        end
    end
    if #bosses > 1 then MP.barDedupe(bosses) end        -- §450 两条认领到同一个控件：后认的 / 不是它的那位放掉重找
    for i, b in ipairs(bosses) do
      if MP.barGate(bosses, i, tn) then                  -- §450 先给第一位注册、认领好，再给第二位注册（同旧版观战）
        -- 两条 Boss 血条时互相让开对方已经认领的控件
        local cl = claimed
        if #bosses > 1 then
            cl = {}
            for _, x in ipairs(claimed) do cl[#cl + 1] = x end
            for _, o in ipairs(bosses) do if o ~= b and valid(o.bar) then cl[#cl + 1] = o.bar end end
        end
        b.barWant = true
        local key = MP.barKey(b)
        if not valid(b.bar) or key ~= b.barKey then
            if bossBarStep(b, tn, cl) and valid(b.bar) then b.barKey = key end
        elseif tn - (b.nameAt or 0) > 1.0 then
            bossBarStep(b, tn, cl)
        end
      end
        tagDrop(b)       -- 有 Boss 血条的人别再叠一个头顶条
    end
    local c0 = os.clock()      -- 12-01 卡顿：头顶名字 / 血条的耗时（庞镇的分项计时每 30 秒一起报：MP.ohPerf）
    for _, s in ipairs(overhead) do
        if not s.idle and valid(s.pup) then
            s.barWant = false
            overheadStep(s, tn, pc)
        end
    end
    local d = (os.clock() - c0) * 1000
    local P = MP.ohPerf
    P.ms, P.n = P.ms + d, P.n + 1
    if d > P.max then P.max = d end
end)
MP.ohPerf = { ms = 0, n = 0, max = 0 }
MP.profNote = ctx.profNote              -- 12-03 慢帧统计子项（玩法扩展用）；老基础包没有 = nil
MP.isSendFrame = ctx.isSendFrame        -- 12-03 这一帧是不是基础包的发包帧
MP.spreadOk = ctx.spreadOk              -- 12-08 一帧一个名额（基础包 SPREAD）

-- 饰品去重（main.lua ACC.dedupe，§170.4：替身生成会让你的饰品效果多一份）只在多人替身刚生成后的 ACC_WIN 秒里做；
-- 以前多人开着就一直按"有替身"每秒全扫（挨打时效果数一直变），35–58 ms/秒
-- 12-02 15 → 5：游戏多挂一份是在替身生成那一刻（23:37:13 实测重生成和去重同一秒），后面 10 秒挨打时效果数一直变、每秒全扫白花
MP.ACC_WIN = 5.0
function MP.accSkip(tn)
    -- 12-08 §522 3h 基础包自己记最后一次生成替身（任何玩法、观战也算）：和多人自己记的取晚的那个；老基础包没有 = 照旧只看多人的
    local at = NETP.spawnAt or -100
    if ctx and ctx.pool and ctx.pool.spawnAt then at = math.max(at, ctx.pool.spawnAt) end
    return NETP.on and not MP.on and tn - at > MP.ACC_WIN
end

-- §性能 / 稳定性（11-19 用户"动不动突然卡住、不重进游戏就一直卡"）：这一拍以前只在外层 pcall 一次，
-- 任何一处 nil / 字段缺失都会让后面整拍逻辑（替身驱动 / 对局规则 / 血条 / 头顶条）全部不跑，
-- 循环却还在跑、还在吃包、还在每帧写一行 `!! 多人联机`（11-18 20:02 那次：fileOn 是 nil，90 秒刷 1939 行，
-- 替身完全不动，只能重进游戏）。现在分块 pcall：一块坏只丢那一块，报错按内容去重限频；
-- 同一条错连续 30 拍还在（≈1 秒）就当成坏状态 netStop，下一个包会重新建替身，不用重启游戏。
-- 12-08 §521 2d 基础包有同一套"去重限频 + 连续 N 拍停"（ctx.errlog = ERRLOG.new）就用它，字段（n / tick / same / msg / at）和这里一样；
-- 老基础包没有 = 下面照旧自己数
local NFE = ctx.errlog and ctx.errlog({ fmt = "!! 多人联机 %s -> %s（第 %d 次）", first = 5, every = 5, stopN = 30, out = out,
    canStop = function() return NETP.on end, onStop = function(where) MP.netStop("连续报错：" .. tostring(where)) end })
    or { n = 0, tick = 0, same = 0, msg = nil, at = 0 }
local nfErr = NFE.err or function(where, err)
    local m = tostring(err)
    local t = os.time()
    NFE.n, NFE.tick = NFE.n + 1, NFE.tick + 1
    if m ~= NFE.msg then NFE.msg, NFE.same, NFE.at = m, 0, 0 end
    NFE.same = NFE.same + 1
    if NFE.same <= 5 or t - (NFE.at or 0) >= 5 then
        NFE.at = t
        out("!! 多人联机 %s -> %s（第 %d 次）", tostring(where), m, NFE.same)
    end
    if NFE.same >= 30 and NETP.on then
        NFE.same, NFE.msg = 0, nil
        MP.netStop("连续报错：" .. tostring(where))
    end
end
MP._nfErr = nfErr

local function netFramePeers(L, tn)
    for _, s in ipairs(NETP.list) do
        if valid(s.pup) and not s.idle then
            local ok, err = pcall(function()
                if s.peer and s.lodTier == "pos" then
                    local f = s.posFeed       -- 位置档：只喂摇杆（播跑步）
                    if f and not s.fallen then pcall(function() s.pup:AddMovementInput(f.dir, f.scale, true) end) end
                elseif s.peer and s.lodTier == "hide" then
                    -- 藏起来那档：每帧什么也不做
                elseif s.peer then
                    if not s.fallen then peerFrame(s) end               -- §287 ②d 倒下的停在原地
                else
                    local f = s.feed
                    if f and f.left > 0 then
                        f.left = f.left - 1
                        pcall(function() s.pup:AddMovementInput(f.dir, f.scale, true) end)
                    end
                    if L and not s.fallen then followOne(s, L, tn) end     -- ②d 倒下的停在原地
                end
            end)
            if ok then
                s.errN = 0
            else
                s.errN = (s.errN or 0) + 1
                nfErr("替身 " .. tostring(s.tag), err)
                if s.errN >= 30 then pcall(netDrop, s, "连续报错") end     -- 这一个替身坏了：收起来，别拖着整房
            end
        end
    end
    if MP.specFrameP and MP.specView and MP.specView.on then
        local ok, err = pcall(MP.specFrameP)     -- ②d 出局后的观战镜头
        if not ok then nfErr("观战镜头", err) end
    end
end

-- 12-02 卡顿（本机 9 个假玩家围着打：6.7 帧，替身占 350 ms/秒；每个替身每帧 ~1.2 ms、每拍驱动 ~0.8 ms）：
-- 用户定"MMO 那样，不是每个人都每帧同步"、"对决不受影响"。每 0.25 秒给每个替身定一档：
--   全速：我锁定的人、离我 NEAR_R 内最近 ATK_SEC 秒出过招的最近 FOCUS_N 个（观战时 = 离镜头最近的 FOCUS_N 个）—— 和以前一样
--   近：NEAR_R 内的其他人 —— 每帧那几件（压受击 / 跟随 / 锁定点）隔几帧做一次，驱动照常
--   远：NEAR_R 外 —— 每帧那几件更少，驱动每 3 拍一次（包照收，攒着一起处理）
-- 跳过的帧替身靠驱动时设的速度 + 摇杆自己走。对决（新版 1v1）一律全速；LOD.ON = false 全关
-- 12-08 §520 1e：机制挪进基础包（base_share.lua 的 LOD，参数一样）；有就用那张表，老基础包没有 = 用这里自己的
MP.LOD = ctx.lod or { ON = true, NEAR_R = 2500.0, FOCUS_N = 2, ATK_SEC = 2.0, EVERY = 0.25, GRACE = 5.0,
           NEAR = { react = 1, follow = 2, lock = 3, step = 2 },
           FAR = { react = 3, follow = 6, lock = 6, step = 3 } }
-- 12-02 用户"太远了要不要就不驱动替身，就只同步个位置""先假设射程最远 30 米 + 锁定"：再加两档（对决 / 观战照旧不用）——
--   位置：POS_R 外、对方没锁定我、我也没锁定他 —— 不走对战替身那一套（不放招、不受击、不换装改属性），
--         每 POS_EVERY 秒按包里的位置 / 速度给移动组件设速度（差 POS_SNAP 以上直接摆）、朝向变了才转，每帧喂摇杆播跑步
--   藏起来：HIDE_R（100 米）外 —— 替身藏起来、关碰撞、停移动，每秒摆到包里的位置（头顶名字 / 标记跟着），不做别的
-- 回来用小一点的距离（POS_BACK / HIDE_BACK）防来回切；从位置 / 藏起来回到驱动时按"新连接"收下一个包（旧招按时间丢掉，不补放）
MP.LOD.POS_R, MP.LOD.POS_BACK = 4000.0, 3500.0       -- 射程按 30 米算，留 10 米余量
MP.LOD.HIDE_R, MP.LOD.HIDE_BACK = 10000.0, 8000.0      -- 12-02 用户定 100 / 80 米（原 150 / 130）
MP.LOD.POS_EVERY, MP.LOD.HIDE_EVERY, MP.LOD.POS_SNAP = 0.2, 1.0, 500.0
-- 12-02 用户"做成开关，玩家自己选""能根据帧率自动开关么"：上面两档（只同步位置 / 藏起来）的本机设置，
--   存 net\mp.txt 的 far=（auto / on / off，默认 auto），只管自己这台；前面三档和那些小优化不受影响。
--   自动：多人联机每帧数帧数，每 FPS_WIN 秒算一次；低于 LOW 打开、高于 HIGH 关掉，两次切换至少隔 hold 秒；
--   关掉后 REGRET 秒内又掉到 LOW 以下 = 关早了，hold 翻倍（最多 HOLD_MAX），离开房间回到 HOLD
MP.FAR = { LOW = 40, HIGH = 55, HOLD = 20, HOLD_MAX = 300, FPS_WIN = 3.0, REGRET = 60 }
function MP.farMode()
    local m = MP.cfg and MP.cfg.far
    return (m == "on" or m == "off") and m or "auto"
end
function MP.farSimpleOn()
    local m = MP.farMode()
    if m == "on" then return true elseif m == "off" then return false end
    return NETP.farAuto == true
end
function MP.fpsNow() return NETP.fpsNow end
function MP.setFarMode(m)
    if m ~= "on" and m ~= "off" then m = "auto" end
    MP.cfg.far = m
    pcall(MP.cfgSaveKey, "far")
    out("多人替身：远处玩家简化显示设为 %s", m)
end
-- 12-08 §520 1e：基础包有 LOD（按帧率自动开关、帧率计数都在基础包）就交给它：设置照旧存 net\mp.txt 的 far=（这里登记读写），
-- 基础包面板只读基础包的 LOD；下面 MP.farTick 那套只在老基础包时用
if ctx.lod and ctx.lod.farStore then
    local L = ctx.lod
    L.farStore(function() return MP.cfg and MP.cfg.far end,
               function(m) MP.cfg.far = m; pcall(MP.cfgSaveKey, "far") end)
    MP.farMode, MP.farSimpleOn, MP.fpsNow, MP.setFarMode = L.farMode, L.farSimpleOn, L.fpsNow, L.setFarMode
end
-- 每帧调：数帧数，按帧率开关（只在"自动"时动）
function MP.farTick(tn)
    if ctx.lod and ctx.lod.farStore then return end      -- §520 基础包数（PROF.frame）
    local f = NETP.fps
    if not f then f = { t0 = tn, n = 0 }; NETP.fps = f end
    f.n = f.n + 1
    local dt = tn - f.t0
    if dt < MP.FAR.FPS_WIN then return end
    local n = f.n
    f.t0, f.n = tn, 0
    if dt > MP.FAR.FPS_WIN * 3 then return end      -- 加载 / 卡住的那段不算
    local fps = n / dt
    NETP.fpsNow = fps
    if MP.farMode() ~= "auto" then return end
    local C = MP.FAR
    NETP.farHold = NETP.farHold or C.HOLD
    if tn - (NETP.farAt or -1e9) < NETP.farHold then return end
    if not NETP.farAuto and fps < C.LOW then
        if NETP.farOffAt and tn - NETP.farOffAt < C.REGRET then NETP.farHold = math.min(C.HOLD_MAX, NETP.farHold * 2) end
        NETP.farAuto, NETP.farAt = true, tn
        out("多人替身：帧率 %.0f < %d，自动打开远处玩家简化显示（下次切换至少隔 %d 秒）", fps, C.LOW, NETP.farHold)
    elseif NETP.farAuto and fps > C.HIGH then
        NETP.farAuto, NETP.farAt, NETP.farOffAt = false, tn, tn
        out("多人替身：帧率 %.0f > %d，自动关掉远处玩家简化显示", fps, C.HIGH)
    end
end
local POS_TIERS = { pos = true, hide = true }
function MP.lodSwitch(s, old, new, tn)
    if old == new then return end
    local cm = s.cm
    if new == "hide" then
        pcall(function() s.pup:SetActorHiddenInGame(true) end)
        pcall(function() s.pup:SetActorEnableCollision(false) end)
        if valid(cm) then pcall(function() cm:StopMovementImmediately(); cm:DisableMovement() end) end
    elseif old == "hide" then
        if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end
        local a = s.aim
        if a and a.Z then pcall(function() s.pup:K2_SetActorLocation({ X = a.X, Y = a.Y, Z = a.Z + 20.0 }, false, {}, true) end) end
        pcall(function() s.pup:SetActorEnableCollision(true) end)
        pcall(function() s.pup:SetActorHiddenInGame(false) end)
    end
    if POS_TIERS[new] or POS_TIERS[old or ""] then s.inbox = nil; s.posFeed = nil end
    if POS_TIERS[old or ""] and not POS_TIERS[new] and s.peer and s.peer.m and s.peer.m.NET then
        s.peer.m.NET.lastRecvAt = -100      -- 下一个包按新连接收：计数从这一包算起，旧招过了时限不放
    end
    MP.lodSwitches = (MP.lodSwitches or 0) + 1
    if MP.lodSwitches <= 60 then
        out("多人：%s 号替身分档 %s → %s", tostring(s.idx), tostring(old or "-"), new)
    end
end
-- 位置档：只按包里的位置 / 速度走
function MP.posStep(s, tn)
    local a = s.aim
    if not (a and valid(s.pup)) then return end
    if tn - (s.posAt or -1e9) < MP.LOD.POS_EVERY then return end
    s.posAt = tn
    local cur = loc(s.pup)
    if not cur then return end
    local age = math.min(math.max(tn - a.at, 0), 0.5)
    local tx, ty = a.X + a.vx * age, a.Y + a.vy * age
    local dx, dy = tx - cur.X, ty - cur.Y
    local vx, vy
    if dx * dx + dy * dy > MP.LOD.POS_SNAP ^ 2 or (a.Z and not a.air and math.abs(a.Z - cur.Z) > 300.0) then
        pcall(function() s.pup:K2_SetActorLocation({ X = tx, Y = ty, Z = (a.Z or cur.Z) + 20.0 }, false, {}, true) end)
        vx, vy = a.vx, a.vy
    else
        vx, vy = a.vx + dx * 2.0, a.vy + dy * 2.0
        local sp = math.sqrt(vx * vx + vy * vy)
        if sp > 1200.0 then vx, vy = vx / sp * 1200.0, vy / sp * 1200.0 end
    end
    if valid(s.cm) then
        pcall(function() local vz = s.cm.Velocity.Z; s.cm.Velocity = { X = vx, Y = vy, Z = vz } end)
    end
    local sp = math.sqrt(vx * vx + vy * vy)
    s.posFeed = sp > 30.0 and { dir = { X = vx / sp, Y = vy / sp, Z = 0.0 }, scale = math.min(1.0, sp / 600.0) } or nil
    local yaw = s.last and tonumber(s.last.yaw)
    if yaw and (not s.posYaw or math.abs((yaw - s.posYaw + 180) % 360 - 180) > 3.0) then s.posYaw = yaw; turn(s, yaw) end
end
-- 藏起来那档：每秒摆到包里的位置（不显示、不碰撞，只为头顶名字 / 标记 / 走回来时位置对）
function MP.hideStep(s, tn)
    local a = s.aim
    if not (a and a.Z and valid(s.pup)) or tn - (s.posAt or -1e9) < MP.LOD.HIDE_EVERY then return end
    s.posAt = tn
    pcall(function() s.pup:K2_SetActorLocation({ X = a.X, Y = a.Y, Z = a.Z + 20.0 }, false, {}, true) end)
end
-- 12-25 扩展玩法指定这个人的替身一直藏着（hidePeer(编号) 钩子；躲猫猫：变成物件的人）。不看距离、不看"远处玩家简化显示"
-- 12-29 用户"单人游戏的时候应该屏蔽其他玩家"：我在打单人局（自走棋 / 横版，MODEX.solo），房间里别人的替身、名字、血条都不画
function MP.inSolo() return MODEX.solo() ~= nil end
function MP.hideWant(s)
    if s.soloHide then return true end
    local x = MODEX.cur()
    if not (x and type(x.hidePeer) == "function") then return false end
    local ok, v = pcall(x.hidePeer, s.idx)
    return ok and v == true
end
function MP.lodStep(tn)
    local cfg = MP.LOD
    if tn - (NETP.lodAt or -1e9) < cfg.EVERY then return end
    if not spreadOk("多人·替身分档") then return end      -- §520 1c
    NETP.lodAt = tn
    local isDuel = BOX__.DUEL ~= nil and BOX__.DUEL.isDuel()
    local off = not cfg.ON or isDuel
    if ctx.lod and ctx.lod.wanted then      -- 12-08 §520 1e 玩法选开不开：对决不开（LOD.MODES.duel = false），别的玩法开
        local mode = isDuel and "duel" or ((MP.roomMode and select(2, pcall(MP.roomMode))) or "multi")
        off = not ctx.lod.wanted(type(mode) == "string" and mode or "multi")
    end
    local spec = MP.specView and MP.specView.on and MP.specView.cam and valid(MP.specView.cam)
    local me = spec and loc(MP.specView.cam) or (valid(getP1()) and loc(getP1()) or nil)
    local lock = (not off and not spec) and lockTargetNow() or nil
    local simple = MP.farSimpleOn()
    local rows = {}
    local solo = MP.inSolo()
    for _, s in ipairs(NETP.list) do
        s.soloHide = solo
        if s.peer and valid(s.pup) and not s.idle then
            local l = (not off and me) and loc(s.pup) or nil
            rows[#rows + 1] = { s = s, d = l and d2(l, me) or nil }
        end
    end
    if ctx.lod and ctx.lod.decide then       -- 12-08 §520 1e 选档在基础包（LOD.decide，同一套规则）；摆 / 藏替身照旧在这里
        local rs = {}
        for _, r in ipairs(rows) do
            local s = r.s
            s.lodSeenAt = s.lodSeenAt or tn
            local judge = not off and r.d ~= nil and tn - s.lodSeenAt >= cfg.GRACE      -- 同旧做法：只有要分档时才比对锁定目标（比全名要花时间）
            rs[#rs + 1] = { s = s, d = r.d, tier = s.lodTier, seenAt = s.lodSeenAt,
                locked = judge and lock and G.sameObj and G.sameObj(s.pup, lock) or false,
                hot = r.d ~= nil and r.d <= cfg.NEAR_R and (spec or (s.atkAt and tn - s.atkAt <= cfg.ATK_SEC)) or false,
                lockMe = s.last and s.last.lk == "1" or false }
        end
        local n = ctx.lod.decide(rs, tn, off, simple, cfg)
        for _, r in ipairs(rs) do
            local s, tier = r.s, MP.hideWant(r.s) and "hide" or r.newTier
            if tier ~= (s.lodTier or "full") then MP.lodSwitch(s, s.lodTier or "full", tier, tn) end
            s.lodTier = tier
            s.peer.lod = ctx.lod.frameCfg(tier, cfg)
        end
        NETP.lodN = n
        return
    end
    local n = { full = 0, near = 0, far = 0, pos = 0, hide = 0 }
    local focus = 0
    if not off then
        table.sort(rows, function(a, b) return (a.d or 1e18) < (b.d or 1e18) end)
    end
    for _, r in ipairs(rows) do
        local s, tier = r.s, "full"
        s.lodSeenAt = s.lodSeenAt or tn
        -- 刚生成的替身先全速 GRACE 秒（换装 / 拔刀还没好时降频会让开头几招放不出的时间拉长，12-02 实测）
        if not off and r.d and tn - s.lodSeenAt >= cfg.GRACE then
            local locked = lock and G.sameObj and G.sameObj(s.pup, lock)
            local hot = r.d <= cfg.NEAR_R and (spec or (s.atkAt and tn - s.atkAt <= cfg.ATK_SEC))
            local lockMe = s.last and s.last.lk == "1"      -- 对方锁定着我：多远都照常驱动（远程招要真放出来才打得到我）
            local posR = POS_TIERS[s.lodTier or ""] and cfg.POS_BACK or cfg.POS_R
            local hideR = (s.lodTier == "hide") and cfg.HIDE_BACK or cfg.HIDE_R
            if simple and not locked and not lockMe and r.d > posR then tier = (r.d > hideR) and "hide" or "pos"
            elseif locked then tier = "full"
            elseif hot and focus < cfg.FOCUS_N then tier = "full"; focus = focus + 1
            elseif r.d <= cfg.NEAR_R then tier = "near"
            else tier = "far" end
        end
        if MP.hideWant(s) then tier = "hide" end
        if tier ~= (s.lodTier or "full") then MP.lodSwitch(s, s.lodTier or "full", tier, tn) end
        s.lodTier = tier
        s.peer.lod = tier == "near" and cfg.NEAR or (tier == "far" and cfg.FAR or nil)
        n[tier] = n[tier] + 1
    end
    NETP.lodN = n
end

local function netFrameLogic(L, tn)
    local c = os.clock()
    if c - NETP.lastLogic < MP.TICK then return end
    NETP.lastLogic = c
    NETP.walkN = (NETP.walkN or 0) + 1
    if NETP.walkN % 3 == 0 then NETP.walkDue = true end      -- §520 1c 每 3 拍到点一次，轮不到名额就留到下一拍再问
    if NETP.walkDue and spreadOk("多人·走路转身") then
        NETP.walkDue = false
        for _, s in ipairs(NETP.list) do if valid(s.pup) and not s.idle and not s.fallen and not s.peer then walkTurn(s, tn) end end
    end
    if MP.ruleTickP then
        local ok, err = pcall(MP.ruleTickP, tn)
        if not ok then nfErr("对局规则", err) end     -- 规则拍坏了也要继续驱动替身 / 血条
    end
    do local okL, errL = pcall(MP.lodStep, tn); if not okL then nfErr("替身分档", errL) end end
    local sess = ctx.session and ctx.session() or {}
    if sess.mp ~= "1" then
        NETP.noMpAt = NETP.noMpAt or tn
        if tn - NETP.noMpAt > 3.0 then MP.netStop("不在多人会话里了"); return end
    else
        NETP.noMpAt = nil
    end
    local p1 = getP1()
    for _, s in ipairs(NETP.list) do
        -- 12-08 §522 3e 多久没包算藏 / 算走了：基础包同一份（阈值照旧 NETP.IDLE / DROP）；老基础包没有 = 照旧自己比
        local onl = (ctx.roomKeep and ctx and ctx.roomKeep.online) and ctx and ctx.roomKeep.online(s.lastAt, tn, NETP.IDLE, NETP.DROP)
            or ((tn - (s.lastAt or 0) > NETP.DROP) and "drop" or (tn - (s.lastAt or 0) > NETP.IDLE) and "idle" or "live")
        if not valid(s.pup) then netDrop(s, "替身没了")
        elseif onl == "drop" then netDrop(s, string.format("%.0f 秒没包", NETP.DROP))
        else
            if onl == "idle" then netIdle(s, true) end
            if s.peer then
                -- §287 换装 / 攻击属性 / 血量（按包写、GE_LockHealth 兜底）都在 NET.drive / recvOne 里
                -- 12-02：远的那档每 FAR.step 拍才驱动一次（包攒在 s.inbox 里，轮到时一起收）
                local every = (s.lodTier == "far") and MP.LOD.FAR.step or ((s.lodTier == "near") and MP.LOD.NEAR.step or 1)
                s.stepN = (s.stepN or 0) + 1
                local ok, err = true, nil
                if s.lodTier == "pos" then s.inbox = nil; ok, err = pcall(MP.posStep, s, tn)
                elseif s.lodTier == "hide" then s.inbox = nil; ok, err = pcall(MP.hideStep, s, tn)
                elseif every <= 1 or s.stepN % every == 0 then ok, err = pcall(peerStep, s, tn) end
                if not ok then
                    s.errN = (s.errN or 0) + 1
                    nfErr("驱动 " .. tostring(s.tag), err)
                    if s.errN >= 30 then pcall(netDrop, s, "连续报错") end
                end
            else
                -- 换装：包里的武器变了马上换，没变每 2 秒核对一次（以前每 0.25 秒）
                local wk = tostring(s.wantWc) .. "|" .. tostring(s.wantWcs)
                if L and (wk ~= s.dressKey or (tn - (s.dressAt or 0) > 2.0 and spreadOk("多人·换装核对"))) then s.dressAt, s.dressKey = tn, wk; dressOne(s, L) end
                if tn - (s.hpAt or 0) > 1.0 and spreadOk("多人·补血") then
                    s.hpAt = tn
                    if ctx and ctx.roomKeep and ctx.roomKeep.refillLow then ctx.roomKeep.refillLow(s.pup, 0.4)     -- 12-08 §522 3e（血 40%，同下面）
                    else
                    local hp, mx = G.attrOf(s.pup, "Health"), G.attrOf(s.pup, "Health_Max")
                    if hp and mx and hp < mx * 0.4 then G.setAttr(s.pup, "Health", mx) end
                    end
                end
            end
        end
    end
    -- 自己：一直挂锁血（不会真死、不回篝火）；对决模式观众不锁血；没在对局里时低于 40% 补满，对局里不补（倒没倒看 ②d 规则）
    local wantSelfLock = not (BOX__.DUEL and BOX__.DUEL.isDuel()) or BOX__.DUEL.shouldLockSelf()
    local xk = MODEX.cur()
    local solo = MODEX.solo() ~= nil      -- 12-28 单人横版自己管锁血和命数：房间的不挂、不撤（按类撤会连它那份一起撤）、不补血
    if solo then wantSelfLock, NETP.locked = false, nil end
    if xk and xk.selfLock and not xk.selfLock() then wantSelfLock = false end      -- 12-23 登楼的休息层：锁血挂着时开不了游戏菜单、没法换装
    if valid(p1) and not wantSelfLock and NETP.locked then
        G.unlockSelf(p1, "对决观众/闲置不锁血")
        NETP.locked = nil
    end
    if valid(p1) and wantSelfLock and tn - (NETP.refillAt or 0) > 0.5 then
        NETP.refillAt = tn
        if not NETP.locked then NETP.locked = G.lockSelf(p1) end
        local hp, mx = G.hpOf(p1), G.attrOf(p1, "Health_Max")
        if hp and mx and hp < mx * 0.4 and (not (BOX__.DUEL and BOX__.DUEL.isDuel()) and MP.rule and MP.rule.st == "idle" or (BOX__.DUEL and BOX__.DUEL.isDuel() and not BOX__.DUEL.inMatch())) then G.refill(p1) end
    end
    if tn - (NETP.barAt or 0) > 0.25 and spreadOk("多人·血条") then      -- §520 1c
        NETP.barAt = tn
        local ok, err = pcall(barsStep, tn)
        if not ok then nfErr("血条", err) end
    end
    local okT, errT = pcall(MP.placeTags)
    if not okT then nfErr("头顶条", errT) end
    if tn - (NETP.statAt or tn) > NETP.STAT_SEC and spreadOk("多人·统计行") then      -- §520 1c
        local parts = {}
        for _, s in ipairs(NETP.list) do
            local fired, failed, extra = s.fired or 0, s.failed or 0, ""
            if s.peer and POS_TIERS[s.lodTier or ""] then      -- 12-02 只同步位置 / 藏起来：没走对战替身那一套，PEER 里的位置是旧的，偏差按包里位置算
                local l = valid(s.pup) and loc(s.pup)
                extra = string.format(" 档 %s 离包里位置 %.0f", s.lodTier, (s.aim and l) and d2(s.aim, l) or -1)
            elseif s.peer then      -- §287 招数在这个替身那份 PEER 里（PEER.note）；收招 = recvOne 认下的新招式号，偏差 = 离包里位置
                local P, PM = s.peer, peerMod()
                local evIn = PM and PM.get(P, "NET", "evIn") or 0
                local np = PM and PM.get(P, "NET", "pos")
                local l = np and valid(s.pup) and loc(s.pup)
                fired, failed = (P.fired or 0) - (s.pf0 or 0), (P.failed or 0) - (s.pl0 or 0)
                extra = string.format(" 收招 %d 偏差 %.0f 档 %s", evIn - (s.pe0 or 0), (np and l) and d2(np, l) or 0, tostring(s.lodTier or "full"))
                s.pf0, s.pl0, s.pe0 = P.fired or 0, P.failed or 0, evIn
            end
            parts[#parts + 1] = string.format("%s %s 包 %d 招 %d 失败 %d 动作 %d 血 %s/%s 偏差最大 %.0f 直接摆 %d%s%s", s.tag, s.nick or "?",
                s.n or 0, fired, failed, s.acts or 0, tostring(s.hp), tostring(s.hpm), s.errMax or 0, s.snaps or 0, extra, s.idle and " 藏着" or "")
            s.n, s.fired, s.failed, s.acts, s.errMax, s.snaps = 0, 0, 0, 0, 0, 0
        end
        local ln = NETP.lodN
        out("多人联机 | 我是 %s 号，房间 %s 人%s | %s", tostring(sess.mpid), tostring(sess.mpn),
            ln and string.format("（替身分档 全速 %d / 近 %d / 远 %d / 只同步位置 %d / 藏起来 %d；攒的包只收最新、跳过 %d 个）",
                ln.full, ln.near, ln.far, ln.pos or 0, ln.hide or 0, MP.inboxSkipped or 0) or "",
            #parts > 0 and table.concat(parts, "；") or "还没有别人的包")
        NETP.statAt = tn
    end
    NETP.statAt = NETP.statAt or tn
end

-- 一拍只做两块（各自 pcall）。整拍都没报错才把"同一条错连续多少拍"清零
local function netFrame()
    local L = live()
    local tn = now()
    NFE.tick = 0
    pcall(MP.farTick, tn)
    local ok, err = pcall(netFramePeers, L, tn)
    if not ok then nfErr("每帧", err) end
    ok, err = pcall(netFrameLogic, L, tn)
    if not ok then nfErr("逻辑", err) end
    if NFE.tick == 0 then NFE.same = 0 end
end
MP.netFrameP = ctx.prof and ctx.prof("多人联机", netFrame) or netFrame

local function netEnsureLoop()
    if NETP.on then return end
    NETP.on = true
    -- §309（11-14 实测）：上一个房间留下的"不在多人会话里"计时没清，刚加入时（包先到、session 还没写 mp=1）
    -- netFrame 一看已经过了 3 秒就立刻 netStop → 下一个包又生成替身 → 又停，加入后第一秒来回 12 次
    NETP.noMpAt = nil
    NETP.gen = NETP.gen + 1
    local gen = NETP.gen
    out("多人联机开始：收到别的玩家的包，开始驱动替身")
    if ctx.notice and not inMatch() then ctx.notice("多人联机", "已连接其他玩家 · F1 开局（部分玩法需全员准备）", 4.0) end     -- §316 写明不用每人同意；12-25 双开：对局打到一半有人进来观战，正在打的人不该看到"F1 开局"
    -- 12-08 §521 2d 基础包的每帧循环（关了 / 代数变了 / 切图就停，pcall + 出错走 nfErr 限频）；老基础包没有 = 下面照旧
    if ctx.loop and ctx.loop("多人联机", function() return NETP.on and NETP.gen == gen end,
                             function() return MP.netFrameP() end, { err = function(err) nfErr("整拍", err) end }) then
        -- 起来了
    elseif type(LoopInGameThreadAfterFrames) == "function" then
        LoopInGameThreadAfterFrames(1, function()
            if not NETP.on or NETP.gen ~= gen or ST.travel then return true end
            local ok, err = pcall(MP.netFrameP)
            if not ok then nfErr("整拍", err) end     -- 限频：以前每帧一行，刷日志也占帧
        end)
    else
        out("!! 多人联机：没有 LoopInGameThreadAfterFrames")
    end
end

-- 只记生成链的阶段变化；等待条件同一原因最多十秒一次，不输出坐标或包原文。
local function feedNote(pid, reason, t, tn, sess)
    NETP.feedDiag = NETP.feedDiag or {}
    local prev = NETP.feedDiag[pid]
    if prev and prev.reason == reason and (reason == "驱动中" or tn - prev.at < 10) then return end
    NETP.feedDiag[pid] = { reason = reason, at = tn }
    sess = sess or (ctx.session and ctx.session()) or {}
    out("多人收包诊断：来源 %d，我是 %s 号，角色 %s，结果 %s（seq=%s，坐标=%s/%s）", pid,
        tostring(sess.mpid or 0), tostring(sess.role or "?"), reason, tostring(tonumber(t.seq) or 0),
        tonumber(t.x) and "有" or "缺", tonumber(t.y) and "有" or "缺")
end

-- main.lua netRecv：src=<数字> 的包
function MP.feed(t, tn)
    local pid = tonumber(t.src)
    if not pid then return end
    local sess0 = ctx.session and ctx.session() or {}
    if not (NETP.feedDiag and NETP.feedDiag[pid]) then feedNote(pid, "到达多人模块", t, tn, sess0) end
    if tonumber(sess0.mpid) == pid then feedNote(pid, "自身编号，忽略", t, tn, sess0); return end
    RULE.peerSeen = RULE.peerSeen or {}
    RULE.peerSeen[pid] = true
    RULE.peerWatch = RULE.peerWatch or {}
    if t.mwo == "0" or t.mwo == "1" then RULE.peerWatch[pid] = t.mwo == "1" end
    -- 12-01 全员确认（readyCheck）：在别的图也要记（庞镇可以从任何地图开局），所以放在同图门槛前面
    MP.RDY.room()      -- 先认房主再收，免得刚收下的又被作废
    if t.mrdy then MP.RDY.peer[pid] = (t.mrdy ~= "-" and t.mrdy ~= "") and t.mrdy or nil end
    MP.NEXT.feed(pid, t, tn, hostPid())
    -- 12-28 换图后没有他的替身、名单里又没有房主：名字会变成「1号」。每包都带着，记下来垫底
    if t.nm and t.nm ~= "" then MP.pname = MP.pname or {}; MP.pname[pid] = WORDS and WORDS.mask(t.nm) or t.nm end
    if t.mrs and pid == hostPid() and not isHost() then MP.RDY.host = { seq = tonumber(t.mrs) or 0, cnt = t.mrc, cap = tonumber(t.mrn), at = tn } end
    -- 扩展玩法：对方装了哪些（mxm=，开局 / 中途加入时房主只让装了这个玩法的人上场）
    if t.mxm ~= nil then
        RULE.peerModes = RULE.peerModes or {}
        local set = {}
        for name in tostring(t.mxm):gmatch("[%w_]+") do set[name] = true end
        RULE.peerModes[pid] = set
    end
    -- 扩展玩法的中途加入（midJoin）：参加名单只由房主维护；明确报告非观众、装了这个玩法且仍在房间的人才可加入。
    if t.mtk and #t.mtk <= 16 and t.mtk:match("^%x+$") then RULE.seatKey = RULE.seatKey or {}; RULE.seatKey[pid] = t.mtk end
    local mjx = isHost() and (RULE.st == "fight" or RULE.st == "cd") and (MODEX.flag("midJoin") or MODEX.flag("rejoin")) and MODEX.of() or nil
    if mjx and t.mwo == "0" and not RULE.parts[pid] and not MP.isAiPid(pid) and MP.peerHasMode(pid, RULE.mode) then
        for _, m in ipairs(MP.members()) do
            if m.pid == pid then
                local old, how
                if MODEX.flag("rejoin") then old, how = MP.seatOf(pid, tn) end
                if how == "back" then MP.seatSwap(pid, old); break end
                if how == "out" then
                    RULE.fullNotified = RULE.fullNotified or {}
                    if not RULE.fullNotified[pid] then
                        RULE.fullNotified[pid] = true
                        out("%s：%d 号是这局已经出局的 %d 号，只能观战", MP.modeTitle(RULE.mode), pid, old)
                    end
                end
                if how or not MODEX.flag("midJoin") then break end
                local okCap, cap = pcall(function() return mjx.capacity and mjx.capacity() end)
                local limit = okCap and tonumber(cap) or 0
                local count = 0
                for _ in pairs(RULE.parts) do count = count + 1 end
                -- 本 epoch 累计名额不回收，保证既有参赛者的出生点和 Boss 配额不漂移。
                if limit > 0 and count < limit then
                    RULE.parts[pid] = true
                    RULE.stats[pid] = RULE.stats[pid] or { k = 0, d = 0 }
                    -- 分队局：中途加入的人也要有队号（以前没分：房主这边按 2 队当敌人、发出去的 mpt= 又按 1 队）
                    if MP.teamsOn(RULE.teams) then
                        RULE.teamOf = RULE.teamOf or {}
                        if RULE.teamOf[pid] == nil then
                            RULE.teamOf[pid] = MP.joinTeam(pid, RULE.teamOf, RULE.parts, MP.teamCount(RULE.teams),
                                                           RULE.teamForce, RULE.teamWant, MP.allOneTeam(RULE))
                        end
                        updatePuppetFactions()
                        out("%s：中途加入的 %d 号分到 %d 队", MP.modeTitle(RULE.mode), pid, RULE.teamOf[pid])
                    end
                    out("%s：%d 号中途加入", MP.modeTitle(RULE.mode), pid)
                else
                    RULE.fullNotified = RULE.fullNotified or {}
                    if not RULE.fullNotified[pid] then
                        RULE.fullNotified[pid] = true
                        local msg = string.format(T("本局名额已满（上限 %d 人），新加入者本局观战", "ROUND FULL (%d UNIQUE PLAYERS; DEPARTURES DO NOT FREE SLOTS), NEW ARRIVALS SPECTATE"), limit)
                        out("%s：%d 号未入场；%s", MP.modeTitle(RULE.mode), pid, msg)
                        local a, b = MP.NEXT.joinNote(pid)      -- 自己等人时先玩着：写有人来了
                        if ctx.notice then ctx.notice(a or MP.modeTitle(RULE.mode), b or msg, 5.0) end
                    end
                end
                break
            end
        end
    end
    if t.mbv then      -- 12-25 怪物的位置包：和有没有替身 / 在不在同一张图无关，放在前面
        local pr = MP.modeHook("poseRecv")
        if pr then
            local okP, errP = pcall(pr, pid, t, tn)
            if not okP and not NETP.poseWarn then NETP.poseWarn = true; out("!! 多人：玩法位置包 -> %s", tostring(errP)) end
        end
    end
    if t.mtp then
        -- §306 T6：本人选的队（房主记下来，开局 / 面板预览用；谁最后改的听谁的，见 MP.onTeamPick）。
        -- 放在最前面：没替身 / 在别的图的人也能先把选择报过来
        local mtp = tonumber(t.mtp)
        if mtp == 0 or mtp == 1 or mtp == 2 or mtp == 3 then
            MP.onTeamPick(pid, mtp, tonumber(t.mtn))
        end
    end
    -- 下面三条是房主对局外的设置：和房主不在同一张图（没有替身、后面会提前返回）时也要收
    if t.mpo and not isHost() then MP.hostTeams = tonumber(t.mpo) end      -- §317 房主对局外的分队设置
    if t.mpv and not isHost() and pid == hostPid() then MP.onHostTeams(pid, t.mpv) end      -- 12-22 房主分好的队
    if t.mpmo and not isHost() and t.mpmo:match("^[%a_]+$") then MP.hostIdleMode = t.mpmo end      -- 12-02 房主对局外选的玩法
    if pid == hostPid() and not isHost() then      -- 12-28 房主在单人横版里等人
        MP.hostSeen = true
        if t.mpsl == "1" or MP.hostSolo then if NETP.pland then NETP.pland[pid] = nil end end      -- 横版里站过的地方不能当落点
        if t.mpsl == "1" then MP.hostSolo, MP.hostSoloEnd = true, nil elseif MP.hostSolo then
            MP.hostSolo, MP.hostSoloEnd = nil, tn
            -- 房主回来就换玩法：跟着他观战去了别处的人，再自动传一次（同进房那次）
            if MP.NEXT.host and tn - MP.NEXT.host.at < MP.NEXT.FRESH then MP.travelDone = nil end
        end
    end
    if t.mpmc and not isHost() and pid == hostPid() and #t.mpmc <= 300 then MP.hostModeCfg = t.mpmc end      -- 12-25 房主这个玩法的设置（接任时沿用）
    if t.msz and not isHost() and pid == hostPid() then MP.hostSize = tonumber(t.msz) end      -- 12-25 房间几个位置（客机面板画空位）
    if t.rfp ~= nil then
        RULE.peerRfp = RULE.peerRfp or {}
        local mid, fp = t.rfp:match("^(%d+):(%x+)$")
        RULE.peerRfp[pid] = { mid = tonumber(mid), fp = fp, at = tn }
        -- §299 对局中第一次发现某人规则和我（对局主机）不一致：横幅点名一次（不拦对局，和 1v1 一样只提示）
        if fp and isHost() and inMatch() and MP.rfpStatus(pid) == "diff" then
            RULE.rfpWarned = RULE.rfpWarned or {}
            local key = tostring(mid) .. ":" .. pid
            if not RULE.rfpWarned[key] then
                RULE.rfpWarned[key] = true
                local msg = string.format(T("%s 的规则与你不一致", "%s'S RULES DO NOT MATCH YOURS"), nameOf(pid))
                if ctx.notice then ctx.notice(msg, "", 3.0) end
                out("多人对局：%s（对局 #%s）", msg, tostring(mid))
            end
        end
    end
    if checkHostChange then checkHostChange(tn) end
    if MP.training and pid == hostPid() and not isHost() then MP.training.receive(t, true) end
    if BOX__.DUEL and pid == hostPid() then BOX__.DUEL.checkHostLeft(t, tn) end
    if BOX__.DUEL and BOX__.DUEL.isDuel() then
        BOX__.DUEL.onPacket(t, tn)
        -- §295 选手拿对手包里的规则指纹比（房主当观众时不发状态包，不能只比房主的）；和替身无关，放在生成替身之前
        if ctx.rfpPeer and t.rfp then
            local me = myPid()
            if (me == BOX__.DUEL.fa and pid == BOX__.DUEL.fb) or (me == BOX__.DUEL.fb and pid == BOX__.DUEL.fa) then ctx.rfpPeer(t.rfp) end
        end
        -- §469 召唤物同步：只收我的对手的 smv= / smn=（我放的召唤物在他那边的样子）
        if ctx.smnPeer then
            local me = myPid()
            if (me == BOX__.DUEL.fa and pid == BOX__.DUEL.fb) or (me == BOX__.DUEL.fb and pid == BOX__.DUEL.fa) then ctx.smnPeer(t, tn) end
        end
        if not BOX__.DUEL.allowSpawn(pid) then
            feedNote(pid, "对决观众或非当前选手，不生成", t, tn, sess0)
            if pid == hostPid() and not isHost() and ctx.recvRules then ctx.recvRules(t) end
            return
        end
    end
    local L = live()
    if not L then
        feedNote(pid, "缺少替身驱动模块", t, tn, sess0)
        if not NETP.noLive then NETP.noLive = true; out("!! 多人：观战模块没有 _live（pbz_spec.lua 太旧？），没法驱动替身") end
        return
    end
    if MP.on then MP.stop("联机多人的包到了") end
    if ST.stableTicks < 90 then feedNote(pid, "等待世界加载", t, tn, sess0); return end
    local p1 = getP1()
    if not valid(p1) then feedNote(pid, "等待本机角色", t, tn, sess0); return end
    local s = NETP.side[pid]
    -- 自己在哪张图：每 2 秒读一次（以前每个包都 GetWorld 一遍）
    if not NETP.mapAt or tn - NETP.mapAt > 2.0 or tn < NETP.mapAt then NETP.mapAt, NETP.myMap = tn, G.mapName and G.mapName(p1) or nil end
    local myMap = NETP.myMap
    if t.map and t.map ~= "" then NETP.pmap = NETP.pmap or {}; NETP.pmap[pid] = t.map end     -- 给 sameMapAs 比地图名用（11-17）
    -- 11-17 排查补齐：每人的版本（联机程序在状态包里加的 av=），成员名单 / 屏幕提示里写"版本和你不同"
    if t.av and t.av ~= "" then
        NETP.pav = NETP.pav or {}
        if NETP.pav[pid] ~= t.av then
            NETP.pav[pid] = t.av
            if ctx.version and t.av ~= ctx.version then out("!! 版本不一致：我 v%s，%s v%s", ctx.version, nameOf(pid), t.av) end
        end
    end
    -- 11-17 跨地图去房主那里要房主的位置：在别的图时替身不摆、s.last 不更新，这里单独记
    if t.map and t.map ~= "" and tonumber(t.x) then
        NETP.ppos = NETP.ppos or {}
        NETP.ppos[pid] = { X = tonumber(t.x), Y = tonumber(t.y) or 0, Z = tonumber(t.z) or 0,
            yaw = tonumber(t.yaw) or 0, at = tn, map = t.map,
            full = tonumber(t.y) ~= nil and tonumber(t.z) ~= nil }
        if t.air ~= "1" then                      -- §476 最后一次站在地上的位置（对决开打按它定场地，跳在空中那几帧不算）
            NETP.pstand = NETP.pstand or {}
            NETP.pstand[pid] = NETP.ppos[pid]
        end
        local FH = ctx.followHost
        if FH and FH.stand then NETP.pland = NETP.pland or {}; NETP.pland[pid] = FH.stand(NETP.pland[pid], NETP.ppos[pid], t.air == "1", t.map, tn) end      -- 12-24 传到他那里的落点
        if pid == hostPid() and MP.travelOnHostPkt then MP.travelOnHostPkt(tn) end
    end
    -- detached 扩展玩法：参赛者可在别的图等待进场，不能让替身的同图门槛吞掉房主规则。
    local detHostState = pid == hostPid() and not isHost() and t.mpm and t.mpx
        and MODEX.defs[t.mpx:match("^([%a_]+):") or ""] and MODEX.flag("detached", t.mpx:match("^([%a_]+):")) and MP._hostState
    if detHostState then
        if ctx.recvRules then ctx.recvRules(t) end
        MP._hostState(t, tn)
    end
    -- 房主回到自由活动后不再发 mpm=，客机没有别的路离开"打完了"：观战不退出、右侧一直写"剩 0:00"（12-22 双开；房主取消对局也一样）。
    -- mpmo= 只在房主不在对局里时发，当作"房主已经空闲"；刚收过 mpm= 的 1 秒内不算（开局前的旧包晚到）
    if pid == hostPid() and not isHost() and inMatch() and not t.mpm and t.mpmo and MP._enter
        and not (BOX__.DUEL and BOX__.DUEL.isDuel()) and tn - (RULE.lastHostStateAt or -1e9) > 1.0 then
        out("多人对局：房主已经回到自由活动，跟着结束")
        MP._enter("idle", tn)
    end
    if t.map and t.map ~= "" and myMap and t.map ~= myMap then
        if s then s.lastAt = tn; netIdle(s, true) end
        if not NETP.warnMap or tn - NETP.warnMap > 10 then NETP.warnMap = tn; out("多人：%d 号在另一张地图 %s（我在 %s），先不摆", pid, t.map, myMap) end
        return
    end
    if not s then
        if not (tonumber(t.x) and tonumber(t.y)) then feedNote(pid, "缺少完整坐标，等待状态包", t, tn, sess0); return end
        local why
        s, why = netSpawn(pid, t, tn)
        if not s then feedNote(pid, why or "替身生成失败", t, tn, sess0); return end
    end
    feedNote(pid, "驱动中", t, tn, sess0)
    netEnsureLoop()
    local nm = t.nm and t.nm ~= "" and (WORDS and WORDS.mask(t.nm) or t.nm) or nil      -- 12-24 屏蔽词
    if nm and not s.nick then s.nick = nm end
    if t.mph and t.mph ~= "" then
        s.lastMph = t.mph
        s.lastMphAt = tn
        for idStr in t.mph:gmatch("(%d+)") do
            if tonumber(idStr) == myPid() then
                s.hitMeAt = tn
            end
        end
    end
    if t.mt3 then s.has3 = true end      -- §317 认得三队的版本
    s.watch = (t.mwo == "1") or nil      -- §318 只看不上场
    if t.mpk and t.mpk ~= "" then
        s.hasMpk = true
        local mid, d, killer = t.mpk:match("^(%d+):(%d+):(%d+)$")
        if mid and tonumber(mid) == RULE.mid and inMatch() then
            d, killer = tonumber(d), tonumber(killer)
            -- 12-06 双开中途进房：这个替身是对局中途才建的（开局时 NETP 里的都清成 0），第一包里的倒下次数是以前的，只记底、不算新倒下
            -- （以前客机一进房就提示"你击倒了 1 号"：房主早先被怪打死，凶手 0，客机还没分到编号、自己也是 0 号）
            if s.lastMpkDeaths == nil then s.lastMpkDeaths = d end
            local prevD = s.lastMpkDeaths or 0
            if d > prevD then
                s.lastMpkDeaths = d
                if killer >= 1 and killer == myPid() then        -- 凶手 0 = 怪 / 不明；我还没分到编号时 myPid() 也是 0
                    RULE.koVictim = s.idx
                    RULE.koTill = tn + 3.0
                    if ctx.notice then ctx.notice(string.format(T("你击倒了 %s", "YOU KNOCKED DOWN %s"), nameOf(s.idx)), "", 1.5) end
                    out("多人对局：你击倒了 %s", nameOf(s.idx))
                end
                if isHost() then
                    RULE.stats = RULE.stats or {}
                    RULE.stats[s.idx] = RULE.stats[s.idx] or { k = 0, d = 0 }
                    RULE.stats[s.idx].d = d
                    if killer ~= 0 and killer ~= s.idx and part(killer) then
                        local sTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[s.idx]) or 0
                        local kTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[killer]) or 0
                        if not MP.teamsOn(RULE.teams) or sTm == 0 or sTm ~= kTm then
                            RULE.stats[killer] = RULE.stats[killer] or { k = 0, d = 0 }
                            RULE.stats[killer].k = (RULE.stats[killer].k or 0) + 1
                        end
                    end
                end
            end
        end
    end
    if isHost() and inMatch() and RULE.st == "fight" and t.pick and t.pick ~= "" then
        local bid = tonumber(t.pick)
        if bid and hostTakeBuff then hostTakeBuff(bid, pid, tn) end
    end
    if t.wpn then s.wpn = t.wpn end
    if t.edg then s.edg = t.edg end
    s.duelHp, s.duelHpm, s.duelMpd = tonumber(t.hp), tonumber(t.hpm), t.mpd
    if pid == hostPid() and not isHost() and ctx.recvRules then
        ctx.recvRules(t)
    end
    if not detHostState and pid == hostPid() and t.mpm and MP._hostState then MP._hostState(t, tn) end    -- ②d 客机：主机说的对局状态
    if MP._peerDead then MP._peerDead(s, t, tn) end
    local wasFired = s.fired or 0
    MP.applyP = MP.applyP or wrap("·多人包应用", function(s2, t2, tn2) pcall(L.apply, s2, t2, tn2) end)
    local counts = not MP._movesCount or MP._movesCount(s)
    if s.peer then
        MP.applyP(s, t, tn)                 -- §223 联机（s.live）的 pktApply 只记血条要的 hp / sq
        MP.peerQueue(s, t, tn, counts)      -- §287 招式 / 动作 / 换装 / 位置交给这个替身那份 PEER（逻辑里 peerStep）
    elseif counts then
        MP.applyP(s, t, tn)
    else
        -- 招不算的时候也要记下编号 / 计数，不然下一回合一开打就把攒着的老招一次全放出来
        local mx = s.evMax or -1
        for id in (t.ev or ""):gmatch("(%d+):") do id = tonumber(id); if id > mx then mx = id end end
        s.evMax = mx
        for _, k in ipairs({ "hr", "brk", "med", "sub", "dg" }) do
            local n = tonumber(((t[k] or ""):match("^(%d+):")))
            if n then s.cnt[k] = n end
        end
    end
    if (s.fired or 0) ~= wasFired then s.atkAt = tn end
    s.last, s.lastAt, s.n = t, tn, (s.n or 0) + 1
    -- §318 这局没参加的人（只看不上场 / 开局时不在）：对局里藏起来、关碰撞（不挡路、打不到人），对局外照常显示
    local benched = inMatch() and ((RULE.parts and next(RULE.parts) ~= nil and not part(pid)) or (MP.isAiPid(pid) and s.watch))
    if benched then
        if not s.idle then netIdle(s, true, s.watch and "只看不上场，对局里藏起来" or "这局没参加，对局里藏起来") end
    elseif s.idle then
        netIdle(s, false)
    end
    if nm and nm ~= s.nick then
        s.nick = nm; s.name = aiPrefixed(pid, nm) .. "（" .. pid .. "号）"; s.nameAt = nil
        if MP._rename then MP._rename() end     -- ②d 对局里名字带分数
    end
    local x, y = tonumber(t.x), tonumber(t.y)
    if x and y then
        -- 走路动画 / 转身挪到逻辑里（walkTurn，10 次 / 秒），这里只记目标
        s.aim = { X = x, Y = y, Z = tonumber(t.z), vx = tonumber(t.vx) or 0, vy = tonumber(t.vy) or 0, at = tn, air = t.air == "1" }
        if not s.followReady and not s.peer then pcall(followPrep, s) end     -- §287 PEER 的跟随（NPM / RMS）自己管根运动
    end
end

-- 主脚本之后会把下面这些换成计时包装（PROF.wrap），换完同步过来，段里自己调用时也走包装（和搬出来之前一样）
PARTSYNC = PARTSYNC or {}; PARTSYNC["pbz_multi_peer"] = function(k, v) if k == "RULE" then RULE = v elseif k == "factionFor" then factionFor = v elseif k == "hostTakeBuff" then hostTakeBuff = v elseif k == "inMatch" then inMatch = v elseif k == "myPid" then myPid = v elseif k == "nameOf" then nameOf = v elseif k == "checkHostChange" then checkHostChange = v end end
return lockTargetNow, nfErr, tagDrop
end
