-- pbz_multi_match.lua —— 从 pbz_multi.lua 原样搬出来的一段：对局逻辑：死亡包 / 出招过滤 / 时间提示 / 每拍逻辑 / 成员名单（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__, out, ST, G, valid, rawProp, now = P__.ctx, P__.BOX__, P__.out, P__.ST, P__.G, P__.valid, P__.rawProp, P__.now
local getP1, T, RULE, updatePuppetFactions, hostTakeBuff, updateBuffFx, restoreSpeed, inMatch = P__.getP1, P__.T, P__.RULE, P__.updatePuppetFactions, P__.hostTakeBuff, P__.updateBuffFx, P__.restoreSpeed, P__.inMatch
local myPid, nameOf, isHost, part, hostPid, checkHostChange, enter, MP = P__.myPid, P__.nameOf, P__.isHost, P__.part, P__.hostPid, P__.checkHostChange, P__.enter, P__.MP
local MODEX, loc, d2, NETP, aiSpotFromPlan, lockTargetNow, ses, watchingMe = P__.MODEX, P__.loc, P__.d2, P__.NETP, P__.aiSpotFromPlan, P__.lockTargetNow, P__.ses, P__.watchingMe
local hasLocalAi, renameBars, SPEC, specStart, getHpRatio, getLivesLeft, getScoreDiff, eliminationBefore = P__.hasLocalAi, P__.renameBars, P__.SPEC, P__.specStart, P__.getHpRatio, P__.getLivesLeft, P__.getScoreDiff, P__.eliminationBefore
local downLock, armorSet, RDY = P__.downLock, P__.armorSet, P__.RDY
-- 别人包里的 mpd=<局号>:<死了几次>:<状态>
local function peerDead(s, t, tn)
    local mid, d, pst = (t.mpd or ""):match("^(%d+):(%d+):(%d)$")
    if not mid then
        -- §307 D8：对决选手的发 mpd=<局号>:<回合>（2 段）。旧版这里按 3 段解析、对不上就不播；
        -- 现在补一条：这个人这一回合倒了 → 在他机器上播倒地（下回合 cd 由 standPeer 站起）。
        local dmid, drd = (t.mpd or ""):match("^(%d+):(%d+)$")
        if dmid and BOX__.DUEL and BOX__.DUEL.isDuel() and tonumber(dmid) == BOX__.DUEL.mid and tonumber(drd) == BOX__.DUEL.round
            and s and (s.idx == BOX__.DUEL.fa or s.idx == BOX__.DUEL.fb) then
            if not s.fallen then
                s.fallen, s.feed = true, nil
                if ctx.fallDown then ctx.fallDown(s.pup, (s.tag or nameOf(s.idx)) .. " ") end
                out("对决：%s 倒下（第 %d 回合）", nameOf(s.idx), BOX__.DUEL.round)
                renameBars()
            end
        end
        return
    end
    if tonumber(mid) ~= RULE.mid or not inMatch() then return end
    d, pst = tonumber(d), tonumber(pst)
    local was = s.pst or 0
    s.pdeaths, s.pst = d, pst
    if pst ~= was then
        if pst >= 1 and not s.fallen then
            s.fallen, s.feed = true, nil
            if ctx.fallDown then ctx.fallDown(s.pup, s.tag .. " ") end
            out("多人对局：%s %s（死了 %d 次）", nameOf(s.idx), pst == 2 and "出局" or "倒下", d)
            if MP.isAiPid(s.idx) then MP.hitsrcDiag("ai", s.pup, tn) end      -- §386 每次 AI 倒下记一行归因诊断
        elseif pst == 0 and s.fallen then
            s.fallen = false
            G.standUp(s.pup)
            out("多人对局：%s 复活", nameOf(s.idx))
        elseif pst == 2 then
            out("多人对局：%s 出局（死了 %d 次）", nameOf(s.idx), d)
        end
        if isHost() and MP.isAiPid(s.idx) and RULE.aiState and RULE.aiState[s.idx] then
            local ast = RULE.aiState[s.idx]
            local nowT = tn or now()
            if pst == 1 then
                ast.st = "down"
                ast.respawnAt = nowT + (RULE.RESPAWN or 3.0)
            elseif pst == 2 then
                ast.st = "out"
                ast.respawnAt = nil
            else
                ast.st = "fight"
                ast.respawnAt = nil
            end
        end
        renameBars()
    end
end

-- 这个包里的招要不要放：对局里只在交手中、参加的、没倒地的人的才放（我出局 / 倒地了照样看别人打）
local function movesCount(s)
    if BOX__.DUEL and BOX__.DUEL.isDuel() then
        if not BOX__.DUEL.inMatch() then return true end
        return BOX__.DUEL.state == "fight" and BOX__.DUEL.isFighter(s and s.idx)
    end
    if not inMatch() then return true end
    if RULE.st ~= "fight" then return false end
    return part(s.idx) and not s.fallen
end

-- 时间提示：剩 60 / 30 / 10 秒各一次
local function timeWarn(remain)
    for _, w in ipairs({ 60, 30, 10 }) do
        if remain <= w and remain > w - 2 and not RULE.warned[w] then
            RULE.warned[w] = true
            if ctx.notice then ctx.notice(string.format("还剩 %d 秒", w), "", 1.5) end
        end
    end
end

-- 每次逻辑（30 次 / 秒）：自己的命；主机判结束
local function ruleTick(tn)
    if checkHostChange then checkHostChange(tn) end
    if MODEX.flag("detached") then
        if MODEX.flag("epoch") and RULE.st ~= "idle" and not MODEX.validEpoch(RULE.modeEpoch) then return end
        -- wire 与同图 netFrame 共用30Hz门槛，同一时刻不重复处理死亡 / 发消息。
        local at = RULE.detTickAt
        if RULE.detTickMid == RULE.mid and at and tn >= at and tn - at < MP.TICK then return end
        RULE.detTickAt, RULE.detTickMid = tn, RULE.mid
    end
    MP.hitsrcSetNow(tn)          -- §386 钩子回调没有自己的时钟，用这里的时间戳
    MP.installHitsrc()           -- §386 第一次进对局再试一次（开关文件 / 类没加载好）；已装好时立即返回
    if type(G.takenInstall) == "function" then pcall(G.takenInstall) end      -- §499 OnTaken；挂上后立即返回，没挂上 5 秒试一次
    if G.hitsrcDrain then pcall(G.hitsrcDrain) end    -- §386 钩子记录下一帧才映射（回调里不调 GetOwner）
    local xr = MODEX.cur()
    if xr then
        if xr.step then xr.step(tn) end
        if RULE.st == "fight" and (RULE.my == 2 or not part(myPid())) then
            specStart(watchingMe() and "watch" or (RULE.my ~= 2 and "late" or nil))
        end
    end
    if BOX__.DUEL and BOX__.DUEL.isDuel() then
        BOX__.DUEL.step(tn)
        return
    end
    local p1 = getP1()
    if RULE.st == "fight" and part(myPid()) and valid(p1) then
        local hp = G.hpOf(p1)
        if hp and RULE.lastHp and hp < RULE.lastHp - 0.01 then
            local dmg = RULE.lastHp - hp

            -- 场地增益：护体 §336 改成挨打前减伤（armorSet），这里不再事后退血

            -- §306 T1：谁打的 = 挨打方本机按"出招窗口"判定。候选只收：参战、没倒地、没出局、没藏、不是队友
            local myTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[myPid()]) or 0
            local p1Loc = loc(p1)
            local cands, candTxt = {}, {}
            for _, s in ipairs(NETP.list) do
                if part(s.idx) and not s.idle and valid(s.pup) and not s.fallen and (s.pst or 0) == 0 then
                    local sTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[s.idx]) or 0
                    if not MP.teamsOn(RULE.teams) or myTm == 0 or sTm ~= myTm then
                        local sl = loc(s.pup)
                        local m = ""
                        if G.montageOf then
                            local okm, mm = pcall(G.montageOf, s.pup)
                            if okm then m = mm or "" end
                        end
                        local c = { pid = s.idx, atkAt = s.atkAt, atkMontage = MP.isAtkMontage(m),
                                    hitMeAt = s.hitMeAt, aimMe = (s.tgtTag == "你"),
                                    dist = (p1Loc and sl) and d2(p1Loc, sl) or math.huge, valid = true }
                        cands[#cands + 1] = c
                        local win = (c.atkAt and tn - c.atkAt <= 1.2) or c.atkMontage
                        local rep = c.hitMeAt and tn - c.hitMeAt <= 1.0
                        candTxt[#candTxt + 1] = string.format("%d:%s/%s/%s/%.0f", c.pid,
                            win and "win" or "-", rep and "rep" or "-", c.aimMe and "aim" or "-", c.dist)
                    end
                end
            end
            local bestPid, hitMethod = MP.pickHitter(cands, tn, RULE.lastHitBy, RULE.lastHitAt, p1)
            local candStr = #candTxt > 0 and table.concat(candTxt, " ") or "无"
            if bestPid then
                RULE.lastHitBy, RULE.lastHitAt, RULE.lastHitHow = bestPid, tn, hitMethod
                RULE.recentHits = RULE.recentHits or {}
                RULE.recentHits[#RULE.recentHits + 1] = { pid = bestPid, at = tn }
                out("多人对局：掉血 %.0f，打中者 %s（依据 %s；候选 %s）", dmg, nameOf(bestPid), tostring(hitMethod), candStr)
            else
                out("多人对局：掉血 %.0f，打中者 无（依据 无；候选 %s）", dmg, candStr)
            end

            -- 围攻保护（siege=1）
            if RULE.siege == 1 then
                local validHits = {}
                local distinctPids = {}
                for _, h in ipairs(RULE.recentHits or {}) do
                    if tn - h.at <= 2.0 then
                        validHits[#validHits + 1] = h
                        distinctPids[h.pid] = true
                    end
                end
                RULE.recentHits = validHits
                local distinctList = {}
                for p in pairs(distinctPids) do distinctList[#distinctList + 1] = p end

                if #distinctList >= 2 and not RULE.siegeActive and tn >= (RULE.siegeCdTill or 0) then
                    RULE.siegeActive = true
                    RULE.siegeTill = tn + 1.5
                    RULE.siegeCdTill = tn + 1.5 + 3.0

                    local lockTarget = lockTargetNow()
                    local keepPid = nil
                    if lockTarget then
                        for _, s in ipairs(NETP.list) do
                            if valid(s.pup) and G.sameObj(s.pup, lockTarget) then
                                keepPid = s.idx
                                break
                            end
                        end
                    end
                    if not keepPid then
                        keepPid = RULE.lastHitBy or bestPid
                    end
                    RULE.siegeKeepPid = keepPid

                    -- §306：阵营统一走 factionFor（出生保护 + 围攻保护一起算），别在这里直接写死
                    updatePuppetFactions()

                    local namesArr = {}
                    for _, p in ipairs(distinctList) do namesArr[#namesArr + 1] = nameOf(p) end
                    if ctx.notice then ctx.notice(T("围攻保护 1.5 秒", "SIEGE PROTECTION 1.5S"), "", 1.0) end
                    out("多人：围攻保护（%s 同时打我，保留 %s）", table.concat(namesArr, "、"), nameOf(keepPid))
                end
            end
        end
        RULE.lastHp = hp

        -- Attribute the real damage first; refill only after that sample is consumed.
        local infiniteHP = MP.training and MP.training.infinite("hp")
        if infiniteHP then
            local restored = MP.training.refillHP(p1)
            if restored then hp, RULE.lastHp = restored, restored end
        end

        -- 倒地判定
        if RULE.my == 0 then
            if RULE.reviveFrac and tn >= RULE.invulnTill then RULE.reviveFrac = nil end
            if tn < RULE.invulnTill then
                local mx = G.attrOf(p1, "Health_Max")
                if RULE.reviveFrac then      -- 被救起：INVULN 秒内血不低于救起时的比例（不补满）
                    if hp and mx and hp < mx * RULE.reviveFrac - 0.5 and G.setAttr then pcall(G.setAttr, p1, "Health", mx * RULE.reviveFrac) end
                elseif hp and mx and hp < mx - 0.5 then G.refill(p1) end      -- 复活后 INVULN 秒打不掉血
            elseif not infiniteHP and hp and ctx.mpDead and ctx.mpDead(p1, hp, tn) then
                RULE.deaths = RULE.deaths + 1
                local killer = (RULE.lastHitAt and tn - RULE.lastHitAt <= 8.0) and (RULE.lastHitBy or 0) or 0
                RULE.killer = killer
                RULE.killerHow = (killer ~= 0) and (RULE.lastHitHow or "?") or nil
                MP.hitsrcDiag("me", p1, tn, killer, RULE.killerHow)

                if isHost() then
                    RULE.stats = RULE.stats or {}
                    local me = myPid()
                    RULE.stats[me] = RULE.stats[me] or { k = 0, d = 0 }
                    RULE.stats[me].d = RULE.deaths
                    if killer ~= 0 and killer ~= me and part(killer) then
                        local myTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[me]) or 0
                        local kTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[killer]) or 0
                        if not MP.teamsOn(RULE.teams) or myTm == 0 or myTm ~= kTm then
                            RULE.stats[killer] = RULE.stats[killer] or { k = 0, d = 0 }
                            RULE.stats[killer].k = (RULE.stats[killer].k or 0) + 1
                        end
                    end
                end

                if ctx.fallDown then ctx.fallDown(p1, "我") end

                if RULE.mode == "score" then
                    RULE.my, RULE.downAt = 1, tn
                    downLock(true, "我倒下了")
                    if ctx.notice then ctx.notice(T("你倒下了", "YOU DOWNED"), string.format(T("%d 秒后复活", "RESPAWNING IN %d S"), RULE.RESPAWN), RULE.RESPAWN) end
                    out("多人对局：我倒下了（积分赛，死了 %d 次，凶手 %s，依据 %s）", RULE.deaths, nameOf(killer), RULE.killerHow or "无")
                else
                    local left = RULE.lives - RULE.deaths
                    if left > 0 then
                        RULE.my, RULE.downAt = 1, tn
                        downLock(true, "我倒下了")
                        if ctx.notice then ctx.notice(T("你倒下了", "YOU DOWNED"), string.format(T("%d 秒后复活 · 还剩 %d 条命", "RESPAWNING IN %d S · %d LIVES LEFT"), RULE.RESPAWN, left), RULE.RESPAWN) end
                    else
                        local xd = MODEX.of()
                        local hold = false
                        if xd and type(xd.downHold) == "function" then
                            local okh, h = pcall(xd.downHold, killer)
                            if not okh then out("!! 玩法扩展 %s.downHold 出错：%s", tostring(xd.name), tostring(h)) end
                            hold = okh and h == true
                        end
                        if hold then
                            -- 扩展玩法要先倒地等（比如合作等队友救）：不自动复活，等 mpBase.reviveSelf / downOut
                            RULE.my, RULE.downAt, RULE.downHeld = 1, tn, { killer = killer, at = tn }
                            downLock(true, "倒地等救")
                        else
                            RULE.my = 2
                            specStart()
                            if xd and xd.onSelfDeath then xd.onSelfDeath(killer) end
                        end
                    end
                    out("多人对局：我倒下了（单局淘汰，死了 %d 次，剩 %d 条命，凶手 %s，依据 %s）", RULE.deaths, math.max(left, 0), nameOf(killer), RULE.killerHow or "无")
                end
            end
        elseif RULE.my == 1 and not RULE.downHeld and tn - (RULE.downAt or tn) >= RULE.RESPAWN then
            RULE.my, RULE.invulnTill, RULE.reviveFrac = 0, tn + RULE.INVULN, nil
            downLock(false, "复活")
            -- §306 T3：复活点 = 圆周 8 等分 + 我的开局点里，挑离最近的活着的敌人最远的一个；
            -- 没有场地（理论上不会）才退回原地附近，方向背离最近的敌人
            local was = loc(p1)
            local myTm2 = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[myPid()]) or 0
            local enemies = {}
            for _, s in ipairs(NETP.list) do
                if part(s.idx) and (s.pst or 0) ~= 2 and not s.idle and valid(s.pup) then
                    local sTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[s.idx]) or 0
                    if not MP.teamsOn(RULE.teams) or myTm2 == 0 or sTm ~= myTm2 then
                        local sl = loc(s.pup)
                        if sl then enemies[#enemies + 1] = sl end
                    end
                end
            end
            local target, yaw, how = nil, (G.yawOf and G.yawOf(p1) or 0), nil
            if RULE.arena then
                local cands = {}
                local cx, cy, cz = RULE.arena.cx, RULE.arena.cy, RULE.arena.cz
                local rad = RULE.arena.radius or 400.0
                local base = math.rad(RULE.arena.yaw or 0.0)
                for k = 0, 7 do
                    local ang = base + k * (2 * math.pi / 8)
                    local px, py = cx + rad * math.cos(ang), cy + rad * math.sin(ang)
                    local y = math.deg((math.atan2 or math.atan)(cy - py, cx - px))
                    cands[#cands + 1] = { X = px, Y = py, Z = cz, yaw = (y + 180) % 360 - 180 }
                end
                local ps = {}
                for pid in pairs(RULE.parts) do ps[#ps + 1] = pid end
                table.sort(ps)
                local plan = MP.spawnPlan(RULE.arena, ps, MP.teamsOn(RULE.teams) and RULE.teamOf or nil, MP.teamCount(RULE.teams))
                if plan[myPid()] then cands[#cands + 1] = plan[myPid()] end
                local picked, bestD = MP.pickRespawn(cands, enemies)
                target = picked
                if target then yaw = tonumber(target.yaw) or 0.0 end
                how = string.format("出生点（离最近敌人 %.0f）", tonumber(bestD) or 0)
            elseif was then
                local ang = math.random() * 2 * math.pi
                if #enemies > 0 then
                    local best, bestD
                    for _, e in ipairs(enemies) do
                        local d = math.sqrt((was.X - e.X) ^ 2 + (was.Y - e.Y) ^ 2)
                        if not best or d < bestD then best, bestD = e, d end
                    end
                    if best and bestD and bestD > 1.0 then
                        ang = (math.atan2 or math.atan)(was.Y - best.Y, was.X - best.X) + (math.random() - 0.5) * 0.6
                    end
                end
                local dist = 300.0 + math.random() * 300.0
                target = { X = was.X + math.cos(ang) * dist, Y = was.Y + math.sin(ang) * dist, Z = was.Z }
                how = "原地附近（背离最近敌人）"
            end
            if target then
                if ctx.safePlace then
                    local anchor = RULE.arena and { X = RULE.arena.cx, Y = RULE.arena.cy, Z = RULE.arena.cz + 20.0 } or was
                    local ok = ctx.safePlace(p1, target, anchor, yaw, "多人对局复活")
                    if ok then
                        local nowLoc = loc(p1) or target
                        out("多人对局：复活落点 %s（safePlace，X=%.1f Y=%.1f Z=%.1f）", how or "?", nowLoc.X, nowLoc.Y, nowLoc.Z)
                    else
                        out("多人对局：复活落点 %s（safePlace 无安全落点，原地站起）", how or "?")
                    end
                else
                    local hasF, fz = false, nil
                    if G.floorBelow then hasF, fz = G.floorBelow(p1, target, 800.0) end
                    if hasF and fz then target.Z = fz + 30.0 end
                    if G.teleportTo then G.teleportTo(p1, target, yaw) end
                    local nowLoc = loc(p1) or target
                    out("多人对局：复活落点 %s（兜底 floorBelow+teleportTo，X=%.1f Y=%.1f Z=%.1f）", how or "?", nowLoc.X, nowLoc.Y, nowLoc.Z)
                end
            end
            G.standUp(p1)
            G.refill(p1)
            RULE.protTill = tn + 3.0
            updatePuppetFactions()
            if ctx.rulesRespawn then ctx.rulesRespawn() end
            if ctx.notice then ctx.notice(T("复活", "RESPAWNED"), T("出生保护 3 秒 · 出手即解除", "SPAWN PROTECTION 3S (ENDS ON ATTACK)"), 1.5) end
            out("多人对局：我复活了（死了 %d 次，出生保护 3 秒）", RULE.deaths)
        end
    end

    -- §306 T3：出生保护——我出攻击招或 3 秒到就结束；阵营恢复统一走 factionFor（和围攻保护一起算）
    if RULE.protTill then
        local outAtk = valid(p1) and G.montageOf and MP.isAtkMontage(G.montageOf(p1) or "") or false
        if tn >= RULE.protTill or outAtk then
            RULE.protTill = nil
            updatePuppetFactions()
            out("多人对局：出生保护结束（%s）", outAtk and "我先出手" or "3 秒到")
        end
    end

    if RULE.siegeActive and tn >= (RULE.siegeTill or 0) then
        RULE.siegeActive = false
        updatePuppetFactions()
        out("多人：围攻保护结束，恢复阵营")
    end

    if RULE.hasteTill and tn >= RULE.hasteTill then
        restoreSpeed()
    end
    if RULE.armorOrig and (not RULE.armorTill or tn >= RULE.armorTill) then armorSet(false) end
    if RULE.hasteProbeAt and tn >= RULE.hasteProbeAt then
        RULE.hasteProbeAt = nil
        local p1 = getP1()
        local cm = valid(p1) and rawProp(p1, "CharacterMovement")
        local v = valid(cm) and rawProp(cm, "Velocity")
        local sp = v and math.sqrt((tonumber(v.X) or 0) ^ 2 + (tonumber(v.Y) or 0) ^ 2) or nil
        out("多人：疾行 1 秒后 MaxWalkSpeed %s，实际水平速度 %s（原上限 %.0f）", tostring(valid(cm) and rawProp(cm, "MaxWalkSpeed")),
            sp and string.format("%.0f", sp) or "?", RULE.origSpeed or 0)
    end

    if inMatch() and RULE.st == "fight" and part(myPid()) and RULE.buffsOnField and #RULE.buffsOnField > 0 then
        if tn - (RULE.lastPickAt or 0) >= 0.2 then
            RULE.lastPickAt = tn
            local l = valid(p1) and loc(p1)
            if l then
                for _, b in ipairs(RULE.buffsOnField) do
                    local d = math.sqrt((l.X - b.x) ^ 2 + (l.Y - b.y) ^ 2 + ((l.Z or 0) - b.z) ^ 2)
                    if d <= 200.0 then
                        if isHost() then
                            hostTakeBuff(b.id, myPid(), tn)     -- §318 以前写死 1：换过房主后新房主捡的记到别人头上
                        else
                            if RULE.pickId ~= b.id then
                                RULE.pickId = b.id
                                RULE.pickTill = tn + 3.0
                            end
                        end
                        break
                    end
                end
            end
        end
    end

    if RULE.st == "fight" and not MODEX.flag("personalClock") then
        local remain = isHost() and (RULE.tl - (tn - RULE.at)) or RULE.remain
        timeWarn(remain)
    end

    -- §306 T4：交手中离场地中心太远（半径 ×5，至少 30 米）→ 提示 5 秒后拉回；回到范围就取消；
    -- 到点用 safePlace 放回我的开局点。只在逻辑 tick 里每 0.5 秒看一次自己的位置，不扫别人。
    if RULE.st == "fight" and not MODEX.flag("personalClock") and part(myPid()) and RULE.arena and valid(p1)
        and (tn - (RULE.leashAt or 0) >= 0.5 or (RULE.leashTill and tn >= RULE.leashTill)) then
        RULE.leashAt = tn
        local l = loc(p1)
        if l then
            local dx = l.X - RULE.arena.cx
            local dy = l.Y - RULE.arena.cy
            local limit = math.max((tonumber(RULE.arena.radius) or 400.0) * 5, MP.LEASH)
            if math.sqrt(dx * dx + dy * dy) > limit then
                if not RULE.leashTill then
                    RULE.leashTill = tn + 5.0
                    if ctx.notice then ctx.notice(T("偏离战场，5 秒后拉回", "TOO FAR FROM THE ARENA, PULLED BACK IN 5S"), "", 2.0) end
                    out("多人对局：离战场太远（%.0f > %.0f），5 秒后拉回", math.sqrt(dx * dx + dy * dy), limit)
                elseif tn >= RULE.leashTill then
                    local ps = {}
                    for pid in pairs(RULE.parts) do ps[#ps + 1] = pid end
                    table.sort(ps)
                    local plan = MP.spawnPlan(RULE.arena, ps, MP.teamsOn(RULE.teams) and RULE.teamOf or nil, MP.teamCount(RULE.teams))
                    local spawn = plan[myPid()] or
                        { X = RULE.arena.cx, Y = RULE.arena.cy, Z = RULE.arena.cz, yaw = RULE.arena.yaw or 0.0 }
                    local yaw = tonumber(spawn.yaw) or 0.0
                    if ctx.safePlace then
                        local anchor = { X = RULE.arena.cx, Y = RULE.arena.cy, Z = RULE.arena.cz + 20.0 }
                        ctx.safePlace(p1, { X = spawn.X, Y = spawn.Y, Z = spawn.Z }, anchor, yaw, "多人对局拉回战场")
                    end
                    if ctx.setYaw then ctx.setYaw(p1, yaw) end
                    if ctx.setControlRotation then ctx.setControlRotation(-10.0, yaw, 0.0) end
                    out("多人对局：离战场太远，已拉回开局点（X=%.1f Y=%.1f）", spawn.X, spawn.Y)
                    RULE.leashTill = nil
                    RULE.leashAt = tn + 0.5       -- 这一拍只拉一次，下一拍再看
                end
            elseif RULE.leashTill then
                RULE.leashTill = nil
                out("多人对局：回到战场范围，取消拉回")
            end
        end
    end

    if not isHost() then return end
    local dt = tn - RULE.at

    if RULE.st == "fight" and (RULE.buffs == 1) then
        if tn >= (RULE.nextBuffAt or 0) then
            RULE.nextBuffAt = tn + 20.0
            RULE.buffsOnField = RULE.buffsOnField or {}
            local kept = {}
            for _, b in ipairs(RULE.buffsOnField) do
                if not b.dieAt then b.dieAt = tn + 30.0 end     -- §312 客机解析来的没有 dieAt（接任 / 迟到的旧房主包）
                if tn < b.dieAt then kept[#kept + 1] = b end
            end
            RULE.buffsOnField = kept

            if #RULE.buffsOnField < 3 then
                local xs, ys, zs, cnt = 0, 0, 0, 0
                if part(myPid()) and RULE.my ~= 2 then
                    local l = valid(p1) and loc(p1)
                    if l then xs, ys, zs, cnt = xs + l.X, ys + l.Y, zs + l.Z, cnt + 1 end
                end
                for _, s in ipairs(NETP.list) do
                    if part(s.idx) and not s.idle and valid(s.pup) and s.pst ~= 2 then
                        local l = loc(s.pup)
                        if l then xs, ys, zs, cnt = xs + l.X, ys + l.Y, zs + l.Z, cnt + 1 end
                    end
                end
                if cnt > 0 then
                    local cx, cy, cz = xs / cnt, ys / cnt, zs / cnt
                    local spawned = false
                    for _ = 1, 5 do
                        local ang = math.random() * 2 * math.pi
                        local r = 500.0 + math.random() * 700.0
                        local tx, ty = cx + math.cos(ang) * r, cy + math.sin(ang) * r
                        local hasFloor, fz = nil, nil
                        if G.floorBelow then
                            hasFloor, fz = G.floorBelow(p1, { X = tx, Y = ty, Z = cz }, 800.0)
                        end
                        if hasFloor ~= false then
                            local bz = (hasFloor == true and fz) and fz or cz
                            RULE.buffGen = (RULE.buffGen or 0) + 1
                            local kinds = { "heal", "shachi", "armor", "haste" }
                            local kind = kinds[math.random(#kinds)]
                            RULE.knownBuffKinds = RULE.knownBuffKinds or {}
                            RULE.knownBuffKinds[RULE.buffGen] = kind
                            RULE.buffsOnField[#RULE.buffsOnField + 1] = {
                                id = RULE.buffGen,
                                x = tx,
                                y = ty,
                                z = bz,
                                kind = kind,
                                dieAt = tn + 30.0,
                            }
                            spawned = true
                            break
                        end
                    end
                    if spawned then
                        updateBuffFx(RULE.buffsOnField)
                    end
                end
            end
        else
            local kept, changed = {}, false
            for _, b in ipairs(RULE.buffsOnField or {}) do
                if not b.dieAt then b.dieAt = tn + 30.0 end     -- §312
                if tn < b.dieAt then kept[#kept + 1] = b else changed = true end
            end
            if changed then
                RULE.buffsOnField = kept
                updateBuffFx(RULE.buffsOnField)
            end
        end
    end

    if RULE.st == "cd" and dt >= RULE.CD then
        enter("fight", tn)
    elseif RULE.st == "fight" then
        -- personalClock 扩展玩法自己结算（个人计时 / 通关），不按公共 tl、剩余人数或淘汰排名收场。
        if MODEX.flag("personalClock") then return end
        if RULE.aiState then
            for apid, ast in pairs(RULE.aiState) do
                if part(apid) and ast.st == "down" and ast.respawnAt and tn >= ast.respawnAt then
                    local enemies = {}
                    local aiTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[apid]) or 0
                    if part(myPid()) and myPid() ~= apid and RULE.my ~= 2 and valid(p1) then
                        local myTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[myPid()]) or 0
                        if not MP.teamsOn(RULE.teams) or aiTm == 0 or myTm ~= aiTm then
                            local ml = loc(p1)
                            if ml then enemies[#enemies + 1] = ml end
                        end
                    end
                    for _, s in ipairs(NETP.list) do
                        if s.idx ~= apid and part(s.idx) and (s.pst or 0) ~= 2 and not s.idle and valid(s.pup) then
                            local sTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[s.idx]) or 0
                            if not MP.teamsOn(RULE.teams) or aiTm == 0 or sTm ~= aiTm then
                                local sl = loc(s.pup)
                                if sl then enemies[#enemies + 1] = sl end
                            end
                        end
                    end
                    local target = { X = ast.x, Y = ast.y, Z = ast.z, yaw = ast.yaw }
                    if RULE.arena then
                        local cands = {}
                        local cx, cy, cz = RULE.arena.cx, RULE.arena.cy, RULE.arena.cz
                        local rad = RULE.arena.radius or 400.0
                        local base = math.rad(RULE.arena.yaw or 0.0)
                        for k = 0, 7 do
                            local ang = base + k * (2 * math.pi / 8)
                            local px, py = cx + rad * math.cos(ang), cy + rad * math.sin(ang)
                            local y = math.deg((math.atan2 or math.atan)(cy - py, cx - px))
                            cands[#cands + 1] = { X = px, Y = py, Z = cz, yaw = (y + 180) % 360 - 180 }
                        end
                        local ps = {}
                        for p in pairs(RULE.parts) do ps[#ps + 1] = p end
                        table.sort(ps)
                        local plan = MP.spawnPlan(RULE.arena, ps, MP.teamsOn(RULE.teams) and RULE.teamOf or nil, MP.teamCount(RULE.teams))
                        if plan[apid] then cands[#cands + 1] = plan[apid] end
                        local picked = MP.pickRespawn(cands, enemies)
                        if picked then target = picked end
                    end
                    local pt = aiSpotFromPlan(target, ast)
                    RULE.aiGen = (RULE.aiGen or 0) + 1
                    ast.st, ast.gen, ast.respawnAt = "fight", RULE.aiGen, nil
                    ast.x, ast.y, ast.z, ast.yaw = pt.X, pt.Y, pt.Z, pt.yaw
                    if NETP.side[apid] then NETP.side[apid].aiTrackedHp = nil end
                end
            end
        end
        local alive = {}
        for pid in pairs(RULE.parts) do
            local out_
            if pid == myPid() then out_ = RULE.my == 2
            else
                local s = NETP.side[pid]
                out_ = not s or tn - (s.lastAt or 0) >= RULE.LOST or s.pst == 2
            end
            if out_ then
                local seen = false
                for _, x in ipairs(RULE.outOrder) do if x == pid then seen = true end end
                if not seen then RULE.outOrder[#RULE.outOrder + 1] = pid end
            else
                alive[#alive + 1] = pid
            end
        end

        local shouldEnd = false
        if dt >= RULE.tl then
            shouldEnd = true
        elseif RULE.mode == "elim" then
            if MP.teamsOn(RULE.teams) then
                -- §317 还有人活着的队只剩一个（或一个都没有）就结束
                local liveT, nLive = {}, 0
                for _, pid in ipairs(alive) do
                    local tm = (RULE.teamOf and RULE.teamOf[pid]) or 1
                    if not liveT[tm] then liveT[tm] = true; nLive = nLive + 1 end
                end
                if nLive <= 1 then
                    shouldEnd = true
                end
            else
                if #alive <= 1 then
                    shouldEnd = true
                end
            end
        end

        if shouldEnd then
            local rank = {}
            if RULE.mode == "score" then
                if MP.teamsOn(RULE.teams) then
                    -- §317 按队数通用：队净胜分之和高的排前，一样按平均血量，再一样编号小的队在前（两队和原来一样）
                    local k = MP.teamCount(RULE.teams)
                    local sc, hpS, cnt, lists = {}, {}, {}, {}
                    for t = 1, k do sc[t], hpS[t], cnt[t], lists[t] = 0, 0, 0, {} end
                    for pid in pairs(RULE.parts) do
                        local tm = (RULE.teamOf and RULE.teamOf[pid]) or 1
                        if not sc[tm] then tm = 1 end
                        sc[tm] = sc[tm] + getScoreDiff(pid); hpS[tm] = hpS[tm] + getHpRatio(pid); cnt[tm] = cnt[tm] + 1
                        lists[tm][#lists[tm] + 1] = pid
                    end
                    local order = {}
                    for t = 1, k do order[t] = t end
                    table.sort(order, function(a, b)
                        if sc[a] ~= sc[b] then return sc[a] > sc[b] end
                        local ha = cnt[a] > 0 and hpS[a] / cnt[a] or 0
                        local hb = cnt[b] > 0 and hpS[b] / cnt[b] or 0
                        if ha ~= hb then return ha > hb end
                        return a < b
                    end)
                    RULE.winTeam = order[1]
                    RULE.teamScore = sc

                    for _, t in ipairs(order) do
                        table.sort(lists[t], function(a, b)
                            local sa, sb = getScoreDiff(a), getScoreDiff(b)
                            if sa ~= sb then return sa > sb end
                            return getHpRatio(a) > getHpRatio(b)
                        end)
                        for _, pid in ipairs(lists[t]) do rank[#rank + 1] = pid end
                    end
                else
                    local allParts = {}
                    for pid in pairs(RULE.parts) do allParts[#allParts + 1] = pid end
                    table.sort(allParts, function(a, b)
                        local sa, sb = getScoreDiff(a), getScoreDiff(b)
                        if sa ~= sb then return sa > sb end
                        return getHpRatio(a) > getHpRatio(b)
                    end)
                    rank = allParts
                end
            else
                if MP.teamsOn(RULE.teams) then
                    -- §317 按队数通用。队的排序：还有人活着的队在前（多个活着 = 时间到：按剩余命数之和、再按血量之和）；
                    -- 全灭的队按最后一个人出局的先后，后灭的在前。两队时和原来一样（只有两队都还活着 / 都灭了时才比命数血量）
                    local k = MP.teamCount(RULE.teams)
                    local aliveL, deadL, nAlive, lives, hp, lastOut = {}, {}, {}, {}, {}, {}
                    for t = 1, k do aliveL[t], deadL[t], nAlive[t], lives[t], hp[t], lastOut[t] = {}, {}, 0, 0, 0, 0 end
                    local function tmOf(pid)
                        local tm = (RULE.teamOf and RULE.teamOf[pid]) or 1
                        return aliveL[tm] and tm or 1
                    end
                    for _, pid in ipairs(alive) do
                        local tm = tmOf(pid)
                        aliveL[tm][#aliveL[tm] + 1] = pid
                        nAlive[tm] = nAlive[tm] + 1
                    end
                    for i = #RULE.outOrder, 1, -1 do
                        local pid = RULE.outOrder[i]
                        local tm = tmOf(pid)
                        deadL[tm][#deadL[tm] + 1] = pid
                        if lastOut[tm] == 0 then lastOut[tm] = i end
                    end
                    for pid in pairs(RULE.parts) do
                        local tm = tmOf(pid)
                        lives[tm] = lives[tm] + getLivesLeft(pid); hp[tm] = hp[tm] + getHpRatio(pid)
                    end
                    local nLiveTeams = 0
                    for t = 1, k do if nAlive[t] > 0 then nLiveTeams = nLiveTeams + 1 end end
                    local order = {}
                    for t = 1, k do order[t] = t end
                    table.sort(order, function(a, b)
                        local la, lb = nAlive[a] > 0, nAlive[b] > 0
                        if la ~= lb then return la end
                        if (la and nLiveTeams > 1) or nLiveTeams == 0 and k == 2 then
                            if lives[a] ~= lives[b] then return lives[a] > lives[b] end
                            if hp[a] ~= hp[b] then return hp[a] > hp[b] end
                            return a < b
                        end
                        if not la and lastOut[a] ~= lastOut[b] then return lastOut[a] > lastOut[b] end
                        return a < b
                    end)
                    RULE.winTeam = order[1]

                    -- §334 队内：活着的和出局的一起，按击杀 → 死得少 → 剩余血量排（以前活着的在前、按剩余命数）
                    for _, t in ipairs(order) do
                        local members = {}
                        for _, pid in ipairs(aliveL[t]) do members[#members + 1] = pid end
                        for _, pid in ipairs(deadL[t]) do members[#members + 1] = pid end
                        table.sort(members, eliminationBefore)
                        for _, pid in ipairs(members) do rank[#rank + 1] = pid end
                    end
                else
                    -- §334 各自为战：所有参加者按击杀 → 死得少 → 剩余血量排（以前活着的在前、出局的按后出局在前）
                    local all = {}
                    for _, pid in ipairs(alive) do all[#all + 1] = pid end
                    for i = #RULE.outOrder, 1, -1 do all[#all + 1] = RULE.outOrder[i] end
                    table.sort(all, eliminationBefore)
                    for _, pid in ipairs(all) do rank[#rank + 1] = pid end
                end
            end
            RULE.rank = rank
            if dt >= RULE.tl then out("多人对局：时间到（%d 秒）结算", RULE.tl) end
            enter("end", tn)
        end
    elseif RULE.st == "end" and dt >= RULE.ENDS then
        enter("idle", tn)
    end
end
MP.ruleTickP = ctx.prof and ctx.prof("·多人对局", ruleTick) or ruleTick
-- 独立 UE 回调在发包和多人联机计时之外。其他入口继续沿用内层分项。
MP.detRuleTickP = ctx.prof and ctx.prof("扩展玩法独立帧", MP.ruleTickP) or MP.ruleTickP

local function hostName(hPid)
    local s = ses()
    local RS = ctx.roster      -- 12-08 §522 3g 名单串取昵称走基础包 ROSTER（同下面）；老基础包没有 = 下面照旧
    local rn = RS and RS.nick and s.mpl and RS.nick(s.mpl, hPid)
    if rn then return rn end
    if s.mpl and not (RS and RS.nick) then
        for p, n in s.mpl:gmatch("(%d+):([^,]+)") do
            if tonumber(p) == hPid then return n end
        end
    end
    local side = NETP.side[hPid]
    if side and side.nick and side.nick ~= "" then return side.nick end
    if hPid == myPid() then return "你" end
    return "玩家" .. hPid
end

-- §306 T9：房间成员名单（所有人可见）。来源 = 联机程序给的 mpl + 房主 + 我；
-- NETP.side 只补昵称和"同图 / 别的图"状态，不再往名单里加人（走了的人替身还没收也不会再显示）。
function MP.members()
    local s = ses()
    local list, seen = {}, {}
    local function add(pid)
        pid = tonumber(pid)
        if not (pid and pid > 0) or seen[pid] then return end
        seen[pid] = true
        local side = NETP.side[pid]
        local nm = side and side.nick
        local RS = ctx.roster      -- 12-08 §522 3g 基础包 ROSTER（取昵称 / 加 [AI]，同下面）；老基础包没有 = 下面照旧
        if not (nm and nm ~= "") then
            if RS and RS.nick then nm = RS.nick(s.mpl, pid)
            else
            for idStr, n in (s.mpl or ""):gmatch("(%d+):([^,]*)") do
                if tonumber(idStr) == pid and n ~= "" then nm = n; break end
            end
            end
        end
        local isAi = MP.isAiPid(pid)
        if not (nm and nm ~= "") and not isAi and pid ~= myPid() then nm = MP.pname and MP.pname[pid] end
        if pid == myPid() and nm == "玩家" .. pid then nm = nil end      -- 联机程序不知道我的昵称时填的占位
        if not (nm and nm ~= "") then nm = pid == myPid() and "你" or (pid .. "号") end
        if RS and RS.ai then nm = RS.ai(nm, isAi)
        elseif isAi and nm:sub(1, 4) ~= "[AI]" then nm = "[AI] " .. nm end
        list[#list + 1] = { pid = pid, name = nm, isHost = (pid == hostPid()), isMe = (pid == myPid()), isAi = isAi,
                            state = (pid == myPid() or (side and not side.idle)) and "here" or "away" }
    end
    if ctx and ctx.roster and ctx.roster.pids then for _, id in ipairs(ctx.roster.pids(s.mpl)) do add(id) end     -- 12-08 §522 3g（同下面）
    else for idStr in (s.mpl or ""):gmatch("(%d+):") do add(idStr) end end
    local _, aiList = MP.aiSet()
    for _, id in ipairs(aiList) do add(id) end
    add(hostPid())
    add(myPid())
    table.sort(list, function(a, b) return a.pid < b.pid end)
    return list
end

-- §306 T5：多人对局屏幕文字（对决照旧走 DUEL.hudRows）；§333 对局外也写一行"按 F1 开始"（以前 idle 不占屏）
local function mmss(sec)
    local tools = ctx and ctx.tools      -- 12-08 §523 基础包 TOOLS.mmss（同一个写法；老基础包没有 = 下面照旧）
    if tools and tools.mmss then return tools.mmss(sec) end
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end
local function hudRemain(tn)
    if RULE.st == "cd" then
        return math.max(0, math.ceil(RULE.CD - (tn - (RULE.at or tn))))
    elseif RULE.st == "fight" then
        if isHost() then return math.max(0, math.floor(RULE.tl - (tn - (RULE.at or tn)))) end
        local rem = tonumber(RULE.remain) or 0
        local at = tonumber(RULE.remainAt) or tn
        return math.max(0, math.floor(rem - (tn - at)))
    end
    return 0
end
local function hudAlive()
    local alive, total = 0, 0
    for pid in pairs(RULE.parts) do
        total = total + 1
        local out_ = false
        if pid == myPid() then out_ = RULE.my == 2
        else
            local s = NETP.side[pid]
            out_ = (not s) or (s.pst or 0) == 2
        end
        if not out_ then alive = alive + 1 end
    end
    return alive, total
end
local function hudTeamAlive()
    local t = { [1] = 0, [2] = 0 }
    for pid in pairs(RULE.parts) do
        local out_ = false
        if pid == myPid() then out_ = RULE.my == 2
        else
            local s = NETP.side[pid]
            out_ = (not s) or (s.pst or 0) == 2
        end
        if not out_ then
            local tm = (RULE.teamOf and RULE.teamOf[pid]) or 1
            t[tm] = (t[tm] or 0) + 1
        end
    end
    return t
end
local function hudTeamScore()
    local t = { [1] = 0, [2] = 0 }
    for pid in pairs(RULE.parts) do
        local tm = (RULE.teamOf and RULE.teamOf[pid]) or 1
        local st = (RULE.stats and RULE.stats[pid]) or { k = 0, d = 0 }
        t[tm] = (t[tm] or 0) + ((st.k or 0) - (st.d or 0))
    end
    return t
end
local hudRowsBase
-- 12-03 用户（里武林截图）："屏幕的右下，显示所有玩家的列表，开战前是准备 / 未准备状态显示，开战后是积分排名，弃权放最下"
-- 只在全员确认（readyCheck）的玩法里画；行标 corner = fornet_hud 的右下栏（从下往上排）。
-- 对局外 = 每人一行准备状态；对局中 = 交给扩展玩法的 rosterRows(tn)（分数排名 / 弃权，扩展自己算），没有就不画
local RC = { title = { R = 255, G = 215, B = 90, A = 255 }, ok = { R = 90, G = 230, B = 110, A = 255 },
             no = { R = 255, G = 70, B = 70, A = 255 }, mute = { R = 170, G = 170, B = 170, A = 255 } }
function MP.rosterRows(tn)
    if not MP.inMp() or (BOX__.DUEL and BOX__.DUEL.isDuel()) then return nil end
    local rows
    if inMatch() and RULE.st ~= "end" then
        local x = MODEX.of(RULE.mode)
        if not (x and type(x.flags) == "table" and x.flags.readyCheck and type(x.rosterRows) == "function") then return nil end
        local ok, r = pcall(x.rosterRows, tn or now())
        if not ok then
            MP.rosterErrN = (MP.rosterErrN or 0) + 1
            if MP.rosterErrN <= 5 then out("!! 玩法扩展 %s.rosterRows 出错：%s", tostring(x.name), tostring(r)) end
            return nil
        end
        rows = r
    elseif not inMatch() and RDY.active() then
        local need, want = {}, RDY.want()
        for _, pid in ipairs(RDY.need()) do need[pid] = true end
        rows = { { c = T("玩家", "PLAYERS"), col = RC.title, size = 0.7 } }
        for _, m in ipairs(MP.members()) do
            if not m.isAi then
                local nm = (m.isMe and m.name ~= "你") and (m.name .. T("（你）", " (YOU)")) or m.name
                if not need[m.pid] then
                    rows[#rows + 1] = { c = nm .. T("  观战", "  WATCHING"), col = RC.mute, size = 0.65 }
                elseif RDY.tokenOf(m.pid) == want then
                    rows[#rows + 1] = { c = nm .. T("  已准备", "  READY"), col = RC.ok, size = 0.65 }
                else
                    rows[#rows + 1] = { c = nm .. T("  未准备", "  NOT READY"), col = RC.no, size = 0.65 }
                end
            end
        end
    end
    if not rows or #rows == 0 then return nil end
    for _, r in ipairs(rows) do r.corner = true; r.nolog = true; r.center = nil end
    return rows
end
local function withRoster(rows, tn)
    local rr = MP.rosterRows(tn)
    if not rr then return rows end
    rows = rows or {}
    for _, r in ipairs(rr) do rows[#rows + 1] = r end
    return rows
end
function MP.hudRows(tn)
    local xh = MODEX.cur()
    if xh and xh.hudRows then
        local xr = xh.hudRows(tn or now())
        local nr = MP.NEXT.hudRow()
        if not nr and MP.seatFull() then nr = { c = MP.seatFullText(), col = RC.title, size = 0.75, nolog = true } end
        if nr then xr = xr or {}; xr[#xr + 1] = nr end
        return withRoster(xr, tn)
    end
    local base, nb = hudRowsBase(tn), MP.NEXT.hudRow()
    if base and nb then base[#base + 1] = nb end
    local rows = withRoster(base, tn)
    -- 11-17 排查补齐：房里有人版本和我不同（以前只有旧版 1v1 的空闲提示有，房间里看不到）——对局外右侧一行小字
    if rows and ctx.version and NETP.pav and not inMatch() and not (BOX__.DUEL and BOX__.DUEL.inMatch()) then
        local diff = {}
        for pid, av in pairs(NETP.pav) do
            if av ~= ctx.version and NETP.side[pid] then diff[#diff + 1] = string.format("%s v%s", nameOf(pid), av) end
        end
        if #diff > 0 then
            table.sort(diff)
            rows[#rows + 1] = { c = string.format(T("版本不一致（我方 v%s）：%s", "VERSION MISMATCH (YOU v%s): %s"), ctx.version, table.concat(diff, "、")),
                                col = { R = 255, G = 140, B = 40, A = 255 }, size = 0.6 }
        end
    end
    -- §336 场地道具剩余秒数（以前只有捡到那一下的提示，看不出效果还在不在）
    tn = tn or now()
    if rows and RULE.st == "fight" then
        local parts = {}
        if RULE.hasteTill and tn < RULE.hasteTill then parts[#parts + 1] = string.format(T("疾行 剩 %d 秒", "HASTE %ds"), math.ceil(RULE.hasteTill - tn)) end
        if RULE.armorTill and tn < RULE.armorTill then parts[#parts + 1] = string.format(T("护体 剩 %d 秒（承伤减半）", "GUARD %ds (HALF DAMAGE)"), math.ceil(RULE.armorTill - tn)) end
        if #parts > 0 then
            table.insert(rows, 1, { c = table.concat(parts, "  ·  "), col = { R = 120, G = 220, B = 255, A = 255 }, size = 0.8, nolog = true, center = true })
        end
    end
    return rows
end
hudRowsBase = function(tn)
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return BOX__.DUEL.hudRows(tn) end
    if RULE.st == "idle" then
        -- §333 用户 11-15："按 F1 开始对局，不是应该在屏幕上播报么"：对局外也在屏幕上写怎么开（对决那边 DUEL.hudRows 本来就有）
        if not MP.inMp() then return nil end
        local c = MP.cfg
        -- 12-02 用户"里武林弃权退出来显示成单局淘汰"：以前只认积分赛 / 其他一律写单局淘汰，扩展玩法（里武林）从来没写对过。
        -- 改按 MP.roomMode()（房主 = 自己的设置，客机 = 房主发的 mpmo=；旧房主不发 = 不写）
        local rm = MP.roomMode and MP.roomMode() or (isHost() and c.mode or nil)
        local modeName = nil
        if MP.roomUnknown() then rm = nil end
        if rm == "score" then modeName = T("积分赛", "SCORE ATTACK")
        elseif rm and MODEX.of(rm) then modeName = MP.modeTitle(rm)
        elseif rm == "elim" then modeName = T("单局淘汰", "ELIMINATION") end
        local n = tonumber(ses().mpn) or 0
        local rows = {}
        rows[#rows + 1] = { c = string.format(T("房间 · %d 人", "ROOM · %d"), n) .. (modeName and (" · " .. modeName) or ""),
                            col = { R = 255, G = 215, B = 90, A = 255 } }
        local how = isHost() and T("F1 开始对局 · 房间全员参战", "PRESS F1 TO START (EVERYONE IN THE ROOM PLAYS)")
                    or T("等待房主开局 · 无需准备", "WAITING FOR THE HOST TO PRESS F1 (NO READY CHECK)")
        if RDY.active() then      -- 12-01 全员确认
            local k, a, b = RDY.progress()
            local see = RDY.watching()      -- 名额满了没排上 / 只观战：按 F1 没用，写观战
            local short = MP.teamShortText()      -- 分三队、人不够：写还差人，不写「全员准备后开局」
            how = (see and T("本局观战", "SPECTATING") or RDY.isMine() and T("已准备 · F1 取消", "READY (F1 TO UNREADY)") or T("F1 准备", "PRESS F1 WHEN READY"))
                  .. (short and "  ·  " .. short or k == "s" and string.format(T("  ·  已准备 %d/%d，全员准备后开局", "  ·  %d/%d READY, STARTS WHEN ALL ARE"), a, b)
                      or T("  ·  全员准备后开局", "  ·  STARTS WHEN ALL ARE READY"))
        end
        how = MP.roomUnknown() and MP.unknownText() or MP.NEXT.backText() or how
        local busy = MODEX.busy()      -- 12-03 还在切回存档：不写"按 F1"，写等收尾
        if busy then
            rows[#rows + 1] = { c = busy, col = { R = 255, G = 170, B = 60, A = 255 } }
        else
            rows[#rows + 1] = { c = how .. (MP.myWatch and not (RDY.active() and RDY.watching()) and T("  [仅观战]", "  [WATCH ONLY]") or ""), col = { R = 240, G = 240, B = 240, A = 255 } }
        end
        -- §478 同对决：房主提示 F2 存场地（开局站位用 F2 的场地，没存就用房主当前位置），所有人提示 Insert
        rows[#rows + 1] = { c = isHost() and not MODEX.flag("selfPlace", MP.cfg.mode) and T("F2 设为场地  Insert 隐藏文字", "F2: SET ARENA HERE    INSERT: HIDE MOD TEXT")
                                          or T("Insert 隐藏文字", "INSERT: HIDE MOD TEXT"),
                            col = { R = 170, G = 170, B = 170, A = 255 }, size = 0.7 }
        return rows
    end
    tn = tn or now()
    local colTitle = { R = 255, G = 215, B = 90, A = 255 }
    local colInfo  = { R = 240, G = 240, B = 240, A = 255 }
    local colMute  = { R = 170, G = 170, B = 170, A = 255 }
    local colMe    = { R = 120, G = 220, B = 120, A = 255 }
    local rows = {}
    local modeName = RULE.mode == "score" and T("积分赛", "SCORE ATTACK") or T("单局淘汰", "ELIMINATION")
    local rem = hudRemain(tn)
    local title
    if RULE.st == "cd" then
        title = string.format(T("%s · %d 秒后开战", "%s · STARTING IN %d S"), modeName, rem)
    elseif RULE.mode == "score" then
        title = string.format(T("%s · 剩 %s", "%s · %s LEFT"), modeName, mmss(rem))
    else
        local alive, total = hudAlive()
        title = string.format(T("%s · 剩 %s · 存活 %d/%d", "%s · %s LEFT · %d/%d ALIVE"), modeName, mmss(rem), alive, total)
    end
    rows[#rows + 1] = { c = title, col = colTitle, center = RULE.st == "cd" or nil }     -- §310 倒计时那行留在中间
    if MP.teamsOn(RULE.teams) then
        local t = (RULE.mode == "score") and hudTeamScore() or hudTeamAlive()
        local line
        if MP.teamCount(RULE.teams) == 3 then     -- §317
            line = string.format(T("1 队 %d · 2 队 %d · 3 队 %d", "TEAM 1 %d · TEAM 2 %d · TEAM 3 %d"), t[1] or 0, t[2] or 0, t[3] or 0)
        else
            line = string.format(T("1 队 %d · 2 队 %d", "TEAM 1 %d · TEAM 2 %d"), t[1] or 0, t[2] or 0)
        end
        rows[#rows + 1] = { c = line, col = colInfo, size = 0.85 }
    end
    -- 11-15 实测（结算画面右边的玩家行和中间的排名叠在一起）：打完时排名在中间的结算里列全，右边只留标题
    if RULE.st == "end" then return rows end
    local pids = {}
    for pid in pairs(RULE.parts) do pids[#pids + 1] = pid end
    local function pstOf(pid)
        if pid == myPid() then return RULE.my end
        local s = NETP.side[pid]
        if not s then return 2 end
        return s.pst or 0
    end
    local function livesOf(pid)
        if pid == myPid() then return RULE.lives - RULE.deaths end
        local s = NETP.side[pid]
        return RULE.lives - ((s and s.pdeaths) or 0)
    end
    table.sort(pids, function(a, b)
        local pa, pb = pstOf(a), pstOf(b)
        if RULE.mode == "score" then
            local da, db = getScoreDiff(a), getScoreDiff(b)
            if da ~= db then return da > db end
            return getHpRatio(a) > getHpRatio(b)
        end
        if pa ~= pb then return pa < pb end      -- 活着（0）→ 倒地（1）→ 出局（2）
        local la, lb = livesOf(a), livesOf(b)
        if la ~= lb then return la > lb end
        return a < b
    end)
    -- 实测（11-14）：交手中 6 行大字压在屏幕中间挡视线 → 交手中玩家行缩小、最多 4 行（我那行一定在），
    -- 倒计时 / 结束时列全（最多 6 行）
    local fighting = RULE.st == "fight"
    local maxRows, rowSize = fighting and 4 or 6, fighting and 0.7 or 0.85
    if #pids > maxRows then
        local mine = false
        for i = 1, maxRows do if pids[i] == myPid() then mine = true end end
        if not mine then
            for i = maxRows + 1, #pids do
                if pids[i] == myPid() then pids[maxRows] = pids[i] end
            end
        end
    end
    for i, pid in ipairs(pids) do
        if i > maxRows then break end
        local prefix = ""
        if MP.teamsOn(RULE.teams) and RULE.teamOf then
            prefix = string.format(T("[%d队] ", "[TEAM %d] "), RULE.teamOf[pid] or 1)
        end
        local txt
        if RULE.mode == "score" then
            local st = (RULE.stats and RULE.stats[pid]) or { k = 0, d = 0 }
            local diff = (st.k or 0) - (st.d or 0)
            txt = string.format(T("%s  击败 %d 阵亡 %d  %s", "%s  K %d D %d  %s"), nameOf(pid), st.k or 0, st.d or 0,
                                diff >= 0 and ("+" .. diff) or tostring(diff))
        else
            local pst = pstOf(pid)
            if pst == 2 then
                txt = string.format(T("%s  出局", "%s  OUT"), nameOf(pid))
            elseif pst == 1 then
                txt = string.format(T("%s  倒地", "%s  DOWN"), nameOf(pid))
            else
                txt = string.format(T("%s  剩 %d 命", "%s  %d LIVES"), nameOf(pid), math.max(0, livesOf(pid)))
            end
        end
        rows[#rows + 1] = { c = prefix .. txt, col = (pid == myPid()) and colMe or colInfo, size = rowSize }
    end
    -- 11-15 房间放到 12 人：列不下的写一行"还有 N 人"（前 maxRows 行已经保证有我）
    if #pids > maxRows then
        rows[#rows + 1] = { c = string.format(T("…… 另有 %d 人", "... %d MORE"), #pids - maxRows), col = colInfo, size = 0.6 }
    end
    return rows
end

-- §309（11-14 实测）：成员名单挪到单独一页（多人 mod 用 ui.addPage 登记，返回首页）。原来直接列在房间面板里，
-- 房主面板 3 人以上就超过面板行数上限（17），"房间设置… / 系统设置…"被挤出去、鼠标键盘都点不到。
-- 没有页服务（测试 / 老布局）时面板里照旧直接列（MP.panel 调这个）
function MP.resourceEntry(items, T_)
    local s = MP.trainingScope()
    if MP.resourcesPage and MP.uiGo and MP.training and MP.training.allowed() and s.authoritative == true then
        local session = s.session
        items[#items + 1] = { label = (T_ or T)("特殊资源设定…", "SPECIAL RESOURCES..."), act = function()
            local current = MP.trainingScope()
            if MP.training.allowed() and current.authoritative == true and current.session == session then MP.uiGo(MP.resourcesPage) end
        end }
    end
end
-- 成员页的分队 / 只观战按这间房的玩法判断。以前按自己存的玩法：自己存的是对决、进了别人的淘汰房，就看不到选队（12-22 双开）
local function roomModeOf() return MP.roomMode() or MP.cfg.mode end
-- 0.36 图形界面的席位：每人一格，字段分开给（文字列表照旧是 MP.memberRows）。只读，不改任何状态
-- ============================================================ 对局外的分队（12-22 用户："我自己切换队伍了，房主那边没同步变化，这里最终是以谁为准的"）
-- 以房主这份为准，谁最后改的听谁的：玩家自己换队 → 撤掉房主对他的指定；房主点成员行 → 盖过他选的。
-- 房主把分好的结果随状态包发给所有人：mpv=<编号>:<队>:<来源 f 房主指定 / w 自己选 / a 自动>:<收到他第几次换队>,…；
-- 玩家：mtp=<选的队>（老字段）+ mtn=<第几次点>（选回同一队也认得出是新点的；旧版没有，只看 mtp 变没变）
MP.myTeamN = 0
local function teamCountIdle()
    if inMatch() or (BOX__.DUEL and (BOX__.DUEL.isDuel() or BOX__.DUEL.inMatch())) then return 0 end
    if roomModeOf() == "duel" or MODEX.flag("noTeams", roomModeOf()) then return 0 end
    return MP.teamCount(MP.viewTeams())
end
function MP.onTeamPick(pid, mtp, mtn)      -- 房主：收到 pid 报的选队
    RULE.teamWant, RULE.teamForce, RULE.teamN = RULE.teamWant or {}, RULE.teamForce or {}, RULE.teamN or {}
    local was, wasN = RULE.teamWant[pid], RULE.teamN[pid]
    RULE.teamWant[pid], RULE.teamN[pid] = mtp, mtn
    local again
    if mtn ~= nil and wasN ~= nil then again = mtn ~= wasN else again = was ~= nil and was ~= mtp end
    if again and isHost() and not inMatch() then
        out("多人对局：%s 自己换队 → %s%s", nameOf(pid), mtp == 0 and "自动" or (mtp .. " 队"), RULE.teamForce[pid] and "（撤掉房主的指定）" or "")
        RULE.teamForce[pid] = nil
    end
end
-- 现在的分队：{ k = 队数, team = { [pid] = 队 }, src = { [pid] = "f" / "w" / "a" } }；不分队 / 在打 = nil。房主自己算，客机用房主发来的
function MP.teamView()
    local vk, me = teamCountIdle(), myPid() or 0
    if vk <= 0 then return nil end
    local r = { k = vk, team = {}, src = {} }
    local pick = tonumber(MP.myTeamPick) or 0
    if pick > vk then pick = 0; MP.myTeamPick = 0 end      -- 三队时选的 3 队，换回两队按自动
    if isHost() then
        RULE.teamWant, RULE.teamForce, RULE.teamN = RULE.teamWant or {}, RULE.teamForce or {}, RULE.teamN or {}
        RULE.teamWant[me] = pick
        local pids = {}
        for _, m in ipairs(MP.members()) do
            local ws = NETP.side[m.pid]
            if not (m.isMe and MP.myWatch) and not (not m.isMe and ws and ws.watch) then pids[#pids + 1] = m.pid end
        end
        r.team = MP.assignTeams(pids, RULE.teamForce, RULE.teamWant, vk)
        for pid in pairs(r.team) do
            local f, w = tonumber(RULE.teamForce[pid]) or 0, tonumber(RULE.teamWant[pid]) or 0
            r.src[pid] = (f >= 1 and f <= vk) and "f" or (w >= 1 and w <= vk) and "w" or "a"
        end
        return r
    end
    local hv = MP.hostPv
    if hv and hv.host == hostPid() and now() - hv.at < 5.0 and now() >= hv.at then
        for pid, e in pairs(hv.list) do r.team[pid], r.src[pid] = e.team, e.src end
        local mine = hv.list[me]
        if mine and mine.n ~= MP.myTeamN then      -- 刚点的房主还没回：先按自己点的显示
            r.team[me], r.src[me] = pick > 0 and pick or nil, pick > 0 and "w" or "a"
        end
    else      -- 旧版房主不发：只知道自己选的
        r.team[me], r.src[me] = pick > 0 and pick or nil, pick > 0 and "w" or "a"
    end
    if MP.myWatch then r.team[me], r.src[me] = nil, nil end
    return r
end
function MP.teamWire()      -- 房主对局外：分队结果
    local v = MP.teamView()
    if not v then return "mpv=-\n" end
    local ids, s = {}, {}
    for pid in pairs(v.team) do ids[#ids + 1] = pid end
    table.sort(ids)
    for _, pid in ipairs(ids) do s[#s + 1] = string.format("%d:%d:%s:%d", pid, v.team[pid], v.src[pid], tonumber(RULE.teamN and RULE.teamN[pid]) or 0) end
    return "mpv=" .. (#s > 0 and table.concat(s, ",") or "-") .. "\n"
end
function MP.onHostTeams(pid, str)
    local list = {}
    for p, tm, src, n in tostring(str):gmatch("(%d+):(%d):(%a):(%d+)") do list[tonumber(p)] = { team = tonumber(tm), src = src, n = tonumber(n) } end
    MP.hostPv = { host = pid, at = now(), list = list }
end
function MP.pickTeam()      -- 我点「我的队伍」：自动 → 1 队 → 2 队（→ 3 队）→ 自动；被房主指定着就直接换到下一队
    local v = MP.teamView()
    if not v then return end
    local me = myPid() or 0
    local nxt
    if v.src[me] == "f" and v.team[me] then nxt = v.team[me] % v.k + 1 else nxt = ((tonumber(MP.myTeamPick) or 0) + 1) % (v.k + 1) end
    MP.myTeamPick, MP.myTeamN = nxt, (MP.myTeamN + 1) % 100000
    if isHost() then RULE.teamForce[me], RULE.teamWant[me] = nil, nxt end
    out("多人对局：我选队 → %s", nxt == 0 and "自动" or (nxt .. " 队"))
end
local function teamText(T_, tm, src)      -- "1 队（房主指定）"
    if not tm then return T_("自动", "AUTO") end
    local why = src == "f" and T_("（房主指定）", " (SET BY HOST)") or src == "a" and T_("（自动）", " (AUTO)") or ""
    return string.format(T_("%d 队", "TEAM %d"), tm) .. why
end
function MP.guiMembers()
    if not MP.inMp() then return nil end
    local D = BOX__.DUEL
    local isD = D and D.isDuel()
    local need, want
    if MP.RDY.active() and not MP.RDY.live() then
        need, want = {}, MP.RDY.want()
        for _, pid in ipairs(MP.RDY.need()) do need[pid] = true end
    end
    local tv = MP.teamView()
    local pre = tv and tv.team or nil
    local list = {}
    for _, m in ipairs(MP.members()) do
        local side = NETP.side[m.pid]
        local av = (not m.isMe) and NETP.pav and NETP.pav[m.pid]
        local r = { pid = m.pid, name = m.name, host = m.isHost, me = m.isMe, ai = m.isAi, here = m.state == "here",
                    wpn = (not m.isMe) and side and side.wpn or nil, ver = av and ctx.version and av ~= ctx.version and av or nil }
        if isD then
            local st = D.stats and D.stats[m.pid]
            if st then r.w, r.l = st.w, st.l end
            r.fighter = m.pid == D.fa or m.pid == D.fb
            r.watch = D.isWatch and D.isWatch(m.pid) or false
            local ri = MP.rankInfo and MP.rankInfo(m.pid)      -- 12-24 盟主房：称号 / 积分 / 名次
            if ri then
                r.note = (ri.title ~= "" and ri.title .. "  " or "") .. string.format(T("%d 分", "%d pts"), ri.score)
                         .. (ri.rank > 0 and string.format(T("  第 %d 名", "  #%d"), ri.rank) or "")
            end
            if r.fighter and D.state == "ready" then r.ready = D.readySet and D.readySet[m.pid] and true or false end
        else
            if m.isMe then r.watch = MP.myWatch and true or false else r.watch = side and side.watch and true or false end
            if need and need[m.pid] then r.ready = MP.RDY.tokenOf(m.pid) == want end
            if inMatch() and RULE.teamOf and MP.teamsOn(RULE.teams) then r.team = RULE.teamOf[m.pid] end
            if pre and not r.watch then r.team = pre[m.pid] end
        end
        list[#list + 1] = r
    end
    return list
end
function MP.memberRows(items, T_)
    T_ = T_ or T
    MP.resourceEntry(items, T_)
    if BOX__.DUEL and BOX__.DUEL.isDuel() and BOX__.DUEL.queueRows then BOX__.DUEL.queueRows(items, T_); return end     -- 11-15 对决：排队次序 / 战绩（以前列在房间面板里）
    local idle = (not inMatch()) and not (BOX__.DUEL and BOX__.DUEL.inMatch())
    local tv = MP.teamView()      -- 对局外的分队，面板预览和点行改队都用它
    local preview, vk = tv and tv.team or nil, tv and tv.k or 0
    local function watching(m)       -- §318
        if m.isMe or m.pid == myPid() then return MP.myWatch end
        local ws = NETP.side[m.pid]
        return ws and ws.watch and true or false
    end
    -- §306 T9：成员名单所有人可见；名单只认 mpl + 房主 + 我，NETP.side 只补昵称 / 同图状态
    for _, m in ipairs(MP.members()) do
        local bits = { string.format("%d号", m.pid), m.name }
        if m.isHost then bits[#bits + 1] = T_("[房主]", "[HOST]") end
        if m.isMe then bits[#bits + 1] = T_("（我）", "(ME)") end
        local line = table.concat(bits, " ")
        line = line .. "  " .. (m.state == "here" and T_("同图", "HERE") or T_("其他地图", "ELSEWHERE"))
        local av = (not m.isMe) and NETP.pav and NETP.pav[m.pid]       -- 11-17 版本和我不同
        if av and ctx.version and av ~= ctx.version then line = line .. string.format(T_("  [版本 v%s]", "  [v%s]"), av) end
        -- 对局中：队伍 + 战绩 / 剩命
        if inMatch() and part(m.pid) then
            if MP.teamsOn(RULE.teams) and RULE.teamOf then
                line = line .. string.format(T_(" [%d队]", " [TEAM %d]"), RULE.teamOf[m.pid] or 1)
            end
            if RULE.mode == "score" then
                local st = (RULE.stats and RULE.stats[m.pid]) or { k = 0, d = 0 }
                line = line .. string.format(T_("  击败 %d 阵亡 %d", "  K %d D %d"), st.k or 0, st.d or 0)
            else
                local pst, left
                if m.pid == myPid() then
                    pst, left = RULE.my, RULE.lives - RULE.deaths
                else
                    local ps = NETP.side[m.pid]
                    pst, left = (ps and (ps.pst or 0)) or 2, RULE.lives - ((ps and ps.pdeaths) or 0)
                end
                if pst == 2 then line = line .. T_("  出局", "  OUT")
                elseif pst == 1 then line = line .. T_("  倒地", "  DOWN")
                else line = line .. string.format(T_("  剩 %d 命", "  %d LIVES"), math.max(0, left)) end
            end
        elseif idle and roomModeOf() ~= "duel" and watching(m) then
            line = line .. "  " .. T_("仅观战", "WATCH ONLY")
        elseif preview then
            if preview[m.pid] or m.isMe then line = line .. "  " .. string.format(T_("预分：%s", "PRE: %s"), teamText(T_, preview[m.pid], tv.src[m.pid])) end
        end
        local it = { label = "  " .. line }
        -- 房主点成员行 = 改他的队（自动 → 1 队 → 2 队，房主指定优先于本人选择）
        if isHost() and preview and preview[m.pid] then
            it.act = function()
                local cur = RULE.teamForce[m.pid] or 0
                if cur > vk then cur = 0 end
                local nxt = (cur + 1) % (vk + 1)
                if nxt == 0 then RULE.teamForce[m.pid] = nil else RULE.teamForce[m.pid] = nxt end      -- 原来 (nxt == 0) and nil or nxt 永远得 0
                out("多人对局：房主把 %s 分成 %s", m.name, nxt == 0 and "不指定（按他自己选的 / 自动）" or (nxt .. " 队"))
            end
        end
        -- 房主这边的规则指纹标记（客机看不到房主的指纹，不标）
        if isHost() and m.pid ~= myPid() then
            local stRfp = MP.rfpStatus(m.pid)
            if stRfp == "diff" then it.label = it.label .. "  " .. T_("规则不一致", "RULES MISMATCH")
            elseif stRfp == "none" then it.label = it.label .. "  " .. T_("无规则校验（版本过低）", "NO RULE FINGERPRINT (OLD VERSION)") end
        end
        items[#items + 1] = it
    end
    -- §306 T6：两队对局外，每个玩家都能选自己的队
    -- §318 只看不上场（对局外能改；对决有自己的那份）
    if MP.seatFull() then items[#items + 1] = { label = MP.seatFullText(T_) }      -- 开关关着却在观战：写原因（12-29 用户截图）
    elseif roomModeOf() ~= "duel" and not (BOX__.DUEL and BOX__.DUEL.isDuel()) then
        items[#items + 1] = { label = string.format(T_("仅观战：< %s >", "WATCH ONLY: < %s >"), MP.myWatch and T_("开", "ON") or T_("关", "OFF")),
                              act = idle and function()
                                  MP.myWatch = not MP.myWatch
                                  out("多人：只看不上场 %s", MP.myWatch and "开" or "关")
                              end or nil }
    end
    if vk > 0 and idle and not MP.myWatch then
        local me = myPid() or 0
        items[#items + 1] = { label = string.format(T_("我的队伍：< %s >", "MY TEAM: < %s >"), teamText(T_, preview[me], tv.src[me])),
                              act = function() MP.pickTeam() end }
    end
end

-- 房间面板里的成员入口：有成员页 → 一行"房间成员（N 人）…"；没有 → 直接列（MP.memberRows）
function MP.membersEntry(items, T_)
    T_ = T_ or T
    if MP.membersPage and MP.uiGo then
        local n = #MP.members()
        local pick = ""
        if roomModeOf() ~= "duel" and not inMatch() then     -- §318 成员页里有"只看不上场"
            pick = MP.teamsOn(MP.viewTeams()) and T_("、选队 / 观众", ", TEAMS / WATCH") or T_("、观众", ", WATCH")
        end
        items[#items + 1] = { id = "members", label = string.format(T_("房间成员（%d 人%s）…", "ROOM MEMBERS (%d%s)..."), n, pick),
                              act = function() MP.uiGo(MP.membersPage) end }
    else
        MP.memberRows(items, T_)
    end
end

-- 11-15 用户："玩法相关的要不要合并一个分类里，跟房间、系统设置平级，现在太长了"：玩法 / 人数 / 命数 / 时限 / 分队 / 增益 / 围攻（对决：房间人数 / 轮换）
-- 挪到"玩法设置"页（mods/multi/init.lua 用 ui.addPage 登记 MP.rulesPage）。只有房主有入口；入口和"房间设置… / 系统设置…"并排（base.playBtns）
function MP.rulesRows(items, pT, brief)      -- brief = 房间页只要能改的那几行（MP.quickRules），扩展玩法自己看要不要少出
    local T_ = pT or T
    if not MP.inMp() then items[#items + 1] = { label = T_("（未在房间中）", "(NOT IN A ROOM)") }; return end
    local isD = BOX__.DUEL and BOX__.DUEL.isDuel()
    -- 对决房满 2 人就自动叫号，打完又叫下一组：把"即将对决"也算对局中的话，切到对决后再也换不回别的玩法（12-22 用户）。只锁倒计时 / 交手 / 回合间
    local idle = (not inMatch()) and not (BOX__.DUEL and BOX__.DUEL.liveMatch())
    -- 客机的 MP.cfg 是自己本地的 mp.txt，不是房主的（对局开始才收到房主的 RULE），所以客机不列（和以前一样）
    if not isHost() then items[#items + 1] = { label = T_("（玩法由房主设定）", "(THE HOST SETS THE GAME MODE)") }; return
    elseif not idle then items[#items + 1] = { label = T_("（对局中不可更改）", "(LOCKED DURING A MATCH)") } end
    local actIfIdle = function(fn) return idle and fn or nil end

    local mm = MP.modeMenu and MP.modeMenu(T_)
    local modeName = mm and mm.title or MODEX.of(MP.cfg.mode) and MP.modeTitle(MP.cfg.mode, T_)
                     or MP.isRanked() and T_("武林盟主", "RANKED")
                     or MP.cfg.mode == "duel" and T_("1v1 对决", "1V1 DUEL")
                     or (MP.cfg.mode == "score" and T_("积分赛", "SCORE ATTACK") or T_("单局淘汰", "ELIMINATION"))
    items[#items + 1] = { id = "modepick", label = string.format(T_("玩法：< %s >", "MODE: < %s >"), modeName),
                          act = not MP.isRanked() and actIfIdle(function() MP.stepMode() end) or nil }     -- 11-15 房间人数跟着带过去；12-24 盟主房不能换玩法

    -- §306 T7：房间人数在房间里改，并通知联机程序（C# 那边另外做）。11-15 三个玩法同一行同一个数，新版 1v1 写明几人上场几人观战
    -- §316 上限可以比现在的人数少：在的人不赶，走了的回不来（要等人数降到上限以下）——面板写明
    -- 12-11 玩法固定房间人数（里武林挑战 = 2）：房主对局外打开面板时改成这个数并通知联机程序（只改内存）；切走时换回原来的
    local fixedN = MP.applyFixedSize()
    local nowN = MP.members and #MP.members() or 0
    local duelMode = MP.cfg.mode == "duel" or isD
    local sizeLbl = duelMode and string.format(T_("房间人数：< %d >（2 人出战，%d 人观战候场）", "ROOM SIZE: < %d > (2 FIGHT, %d WATCH / QUEUE)"), MP.cfg.size, MP.cfg.size - 2)
                    or string.format(T_("房间人数：< %d >", "ROOM SIZE: < %d >"), MP.cfg.size)
    if nowN > MP.cfg.size then
        sizeLbl = sizeLbl .. string.format(T_("（当前 %d 人，离开后无法重进）", " (%d IN ROOM, LEAVERS CAN'T REJOIN)"), nowN)
    end
    if fixedN then sizeLbl = string.format(T_("房间人数：< %d >（挑战模式固定）", "ROOM SIZE: < %d > (FIXED)"), fixedN) end
    items[#items + 1] = { id = "size", label = sizeLbl,
                          act = (not fixedN) and actIfIdle(MP.stepSize) or nil }

    local xp = MODEX.of(MP.cfg.mode)
    if xp then
        if xp.panel then xp.panel(items, T_, brief) end
        return
    end

    if duelMode then
        -- 11-18 用户"新版在这里也加一个几局几胜的设置，功能跟房间设置里的一样"：
        -- 对决的局数在这里改；房间设置 → 旧版 1v1 里那项是同一份 NET.boCfg（两边都是入口）
        if MP.isRanked() then      -- 12-24 盟主：规则全固定，只能选轮换
            local rb = (ctx.bestOf and tonumber(ctx.bestOf())) or 3
            local rt = (ctx.tlLimit and tonumber(ctx.tlLimit())) or 0
            items[#items + 1] = { label = string.format(T_("武林盟主固定规则：%d 局 %d 胜，每局 %d 秒", "RANKED FIXED RULES: BEST OF %d (%d WINS), %d S PER ROUND"), rb, (ctx.toWin and ctx.toWin(rb)) or 2, rt) }
            if BOX__.DUEL then BOX__.DUEL.panel(items, T_, "settings") end
            return
        end
        local bo = (ctx.boCfg and tonumber(ctx.boCfg())) or (ctx.bestOf and tonumber(ctx.bestOf())) or 3
        local win = (ctx.toWin and ctx.toWin(bo)) or (math.floor(bo / 2) + 1)
        items[#items + 1] = { label = string.format(T_("局数：< %d 局 %d 胜 >", "MATCH: < BEST OF %d > (%d WINS)"), bo, win),
                              act = actIfIdle(function()
                                  if not (ctx.boSet and ctx.boNext) then return end
                                  local n = ctx.boNext(bo)
                                  ctx.boSet(n)
                                  out("多人房间设置：局数设为 %d 局（先赢 %d 回合）", n, (ctx.toWin and ctx.toWin(n)) or (math.floor(n / 2) + 1))
                              end) }
        -- 11-18 用户"还有对局时间"：回合时限也放这里（和房间设置 → 旧版 1v1 里那项同一份 NET.resCfg.tl）
        local tl = (ctx.tlCfg and tonumber(ctx.tlCfg())) or 0
        local tx = (ctx.resText and ctx.resText("tl", tl)) or { tl .. " 秒", tl .. "s" }
        items[#items + 1] = { label = string.format(T_("时限：< %s >", "TIME LIMIT: < %s >"), T_(tx[1], tx[2])),
                              act = actIfIdle(function()
                                  if not (ctx.tlSet and ctx.tlNext) then return end
                                  local n = ctx.tlNext(tl)
                                  ctx.tlSet(n)
                                  local tx2 = (ctx.resText and ctx.resText("tl", n)) or { tostring(n) .. " 秒" }
                                  out("多人房间设置：时限设为 %s", tx2[1])
                              end) }
        if BOX__.DUEL then BOX__.DUEL.panel(items, T_, "settings") end     -- 对决：轮换规则
        return
    end

    if MP.cfg.mode ~= "score" then
        items[#items + 1] = { label = string.format(T_("命数：< %d >", "LIVES: < %d >"), MP.cfg.lives),
                              act = actIfIdle(function() MP.cfgStep("lives", MP.LIVES) end) }
    end

    items[#items + 1] = { label = string.format(T_("时限：< %d 秒 >", "TIME LIMIT: < %d S >"), MP.cfg.tl),
                          act = actIfIdle(function() MP.cfgStep("tl", MP.TLS) end) }

    local tk = MP.teamCount(MP.cfg.teams)
    local teamName = (tk == 3 and T_("三队", "THREE TEAMS")) or (tk == 2 and T_("两队", "TWO TEAMS")) or T_("各自为战", "FREE FOR ALL")
    items[#items + 1] = { label = string.format(T_("分队：< %s >", "TEAMS: < %s >"), teamName),
                          act = actIfIdle(function() MP.cfgStep("teams", MP.TEAMS) end) }

    local buffName = MP.cfg.buffs == 1 and T_("开", "ON") or T_("关", "OFF")
    items[#items + 1] = { label = string.format(T_("场地增益：< %s >", "FIELD BUFFS: < %s >"), buffName),
                          act = actIfIdle(function() MP.cfgStep("buffs", MP.BUFFS) end) }

    local siegeName = MP.cfg.siege == 1 and T_("开", "ON") or T_("关", "OFF")
    items[#items + 1] = { label = string.format(T_("围攻保护：< %s >", "SIEGE PROTECTION: < %s >"), siegeName),
                          act = actIfIdle(function() MP.cfgStep("siege", MP.SIEGES) end) }

    if hasLocalAi() then
        if not isHost() then
            -- 11-18：AI 是房主那边的，客机改了只会写自己的 netcfg、房间里不生效——直接写明，别让它看起来能点
            items[#items + 1] = { label = T_("AI 数量 / 难度：由房主设定", "AI BOTS / LEVEL: SET BY THE HOST") }
        else
        local aiCap = math.max(0, (MP.cfg.size or 4) - 1)
        items[#items + 1] = { label = string.format(T_("AI 数量：< %d >", "AI BOTS: < %d >"), math.min(tonumber(MP.cfg.ai) or 0, aiCap)),
                              act = actIfIdle(function() MP.stepAi() end) }
        local aiLv = (ctx.aiLevel and tonumber(ctx.aiLevel())) or 1
        local lvName = ({ [0] = T_("简单", "EASY"), [1] = T_("普通", "NORMAL"), [2] = T_("困难", "HARD"),
                          [3] = T_("普通（木桩仅限 1v1）", "NORMAL (DUMMY IS 1V1 ONLY)"),
                          [4] = T_("4级难度", "LEVEL 4"), [5] = T_("5级难度", "LEVEL 5") })[aiLv] or "?"     -- §342 多人房的 AI 选到木桩按普通
        items[#items + 1] = { label = string.format(T_("AI 难度：< %s >", "AI LEVEL: < %s >"), lvName),
                              act = actIfIdle(function()
                                  local nextLevel = ({ [0] = 1, [1] = 2, [2] = 4, [3] = 2, [4] = 5, [5] = 0 })[aiLv] or 0
                                  if ctx.cmd then ctx.cmd("ailevel", "level=" .. nextLevel .. "\n") end
                              end) }
        end
    end

end

-- 12-25 用户"人数设置比玩法说明更重要"、"1v1 / 里武林 / 淘汰 / 积分的玩法设置也可以放出来，切换玩法不用放外面"：
-- 房主在房间页直接改当前玩法的设置，人数排最前。只列现在能改的；换玩法、固定的项和说明仍在"玩法设置"页
function MP.quickRules(items, T_)
    if not isHost() or inMatch() or (BOX__.DUEL and BOX__.DUEL.liveMatch()) then return end
    if not (MP.rulesPage and MP.uiGo) then return end      -- 没有设置页时 MP.rulesEntry 会把整页直接列出来
    local t = {}
    MP.rulesRows(t, T_, true)
    local n0 = #items
    for _, it in ipairs(t) do
        if it.act or it.keep then      -- keep = 只是告诉你现在是什么（单双人随房间人数）。12-25 换玩法也列在这里：以前要再进一层「玩法设置…」，里面和这几行重复（用户）
            local s = it.id == "size" and string.format(T_("房间人数：< %d >", "ROOM SIZE: < %d >"), MP.cfg.size) or it.label
            it.label = s:gsub("（点击切换.-）$", ""):gsub("%s*%(CLICK.-%)$", ""):gsub("^%s+", "")
            items[#items + 1] = it
        end
    end
    return #items > n0      -- 列出来了就不用再给「玩法设置…」入口
end

-- 入口一行：玩法设置…（单局淘汰 · 5 人 · 3 命 · 300 秒 · 两队）。没有页（ui 服务不在）就直接列
function MP.rulesEntry(items, pT)
    local T_ = pT or T
    if not (MP.inMp and MP.inMp() and isHost()) then return end     -- 只给房主（客机看不到房主的设置，见 MP.rulesRows）
    if not (MP.rulesPage and MP.uiGo) then MP.rulesRows(items, T_); return end
    local c = MP.cfg
    local sum
    if MODEX.of(c.mode) then
        local xs = MODEX.of(c.mode).label
        sum = type(xs) == "table" and T_(xs[1], xs[2] or xs[1]) or MP.modeTitle(c.mode, T_)
    elseif c.mode == "duel" or (BOX__.DUEL and BOX__.DUEL.isDuel()) then
        sum = MP.isRanked() and T_("武林盟主", "RANKED") or T_("1v1 对决", "1V1 DUEL")
    else
        sum = (c.mode == "score" and T_("积分赛", "SCORE") or T_("单局淘汰", "ELIM")) .. " · " .. string.format(T_("%d 人", "%d P"), c.size)
              .. (c.mode ~= "score" and (" · " .. string.format(T_("%d 命", "%d LIVES"), c.lives)) or "")
              .. " · " .. string.format(T_("%d 秒", "%d S"), c.tl)
              .. ((MP.teamCount(c.teams) == 3 and (" · " .. T_("三队", "3 TEAMS"))) or (MP.teamCount(c.teams) == 2 and (" · " .. T_("两队", "2 TEAMS"))) or "")
              .. ((hasLocalAi() and (tonumber(c.ai) or 0) > 0) and string.format(" · %d AI", c.ai) or "")
    end
    items[#items + 1] = { id = "mode", label = string.format(T_("玩法设置…（%s）", "GAME MODE... (%s)"), sum), act = function() MP.uiGo(MP.rulesPage) end }
end

-- 面板（main.lua 连着时那一页调）：多人房间的状态、主机的设置和开始按钮
-- 11-17 用户："为啥不做成进入房间时自动传送。离开过远提示按两下 F1 传送"。
-- 进房后第一次收到房主的包：房主在别的图、或同图 50 米以外 → 自动走游戏传送过去（会自动存档，旧版 1v1 那套 MAPGO）。
-- 之后走远了（别的图 / 50 米以外）：对局外一直挂提示"连按两次 F1 传送过去"；面板里也有一行。
-- 传送前先撤房间锁血（MAPGO.dirty 见到锁血会拒绝：游戏要自动存档），到了以后房间循环自己会再挂上。
MP.TRAVEL_NEAR, MP.TRAVEL_NAG = 50.0, 6.0     -- 11-17 实测：提示 3 秒、15 秒一次太短，改成离远期间一直挂着（每 6 秒续 6 秒）
-- 12-28 双开：房主在单人横版里等人时，进房的人被自动传到横版关卡半路上（还自动存了档）。房主报 mpsl=1，别人这期间不传、不提示；
-- 房主切回自己的存档后照旧传过去。我已经准备好了的话先等几秒：多半是马上开局，由玩法自己放人
MP.SOLO_HOLD = 10.0
MP.HOST_QUIET = 2.0      -- 这么多秒没收到房主的包，传不了就说连接断了
function MP.soloWire()      -- 切回自己的存档途中也报：那时位置还是横版里的
    return (MODEX.solo() or RULE.st == "idle" and MODEX.away()) and "mpsl=1\n" or ""
end
function MP.hostAway(tn)
    if MP.hostSolo then return true end
    return MP.hostSoloEnd ~= nil and tn - MP.hostSoloEnd < MP.SOLO_HOLD and MP.RDY ~= nil and MP.RDY.isMine()
end
function MP.travelTarget()
    local xv = MODEX.cur()
    -- 12-24 双开测出来：退出后马上再进来，切回存档还在写自动存档，进房自动传送同时开始 → 存档里地图是新的、坐标是旧的，读出来掉进虚空
    if MODEX.busy() then return nil end
    if MODEX.solo() then return nil end      -- 12-28 单人横版里等着：不拽人，收掉横版以后再传
    if xv and xv.holdTravel and xv.holdTravel() then return nil end     -- 扩展玩法自己说不传（比如庞镇生存已经归位）
    if not MP.inMp() or isHost() then return nil end
    if MP.hostAway(now()) then return nil end
    -- 11-18 用户："观众也传"：对局中进房的观众以前要等整场打完（回合之间只隔 3 秒）才传送 / 提示，人在别的图什么都看不到。
    -- 只拦正在打的人：多人对局的参赛者、对决当前上场的两位选手；只看不上场 / 中途进房 / 排队的照常传
    if inMatch() and part(myPid()) and not MODEX.flag("detached") then return nil end
    if BOX__.DUEL and BOX__.DUEL.liveMatch and BOX__.DUEL.liveMatch() and BOX__.DUEL.isFighter() then return nil end
    if ST.travel then return nil end
    local hp = hostPid()
    if not hp or hp <= 0 or hp == myPid() then return nil end
    local hmap = NETP.pmap and NETP.pmap[hp]
    local hpos = NETP.ppos and NETP.ppos[hp]
    local p1 = getP1()
    if not (hmap and hpos and valid(p1)) then return nil end
    local mine = NETP.myMap or (G.mapName and G.mapName(p1)) or nil
    if not mine then return nil end
    -- 12-08 §522 3f 房主在哪 / 离多远走基础包 FOLLOWHOST（同下面：别的图 = cross；同图开着观战镜头不管；距离按水平米）；老基础包没有 = 下面照旧
    local FH = ctx.followHost
    if FH and FH.target then
        local tt = FH.target({ hmap = hmap, hpos = hpos, mine = mine, sameHold = function() return SPEC.on end, loc = function() return loc(p1) end })
        if tt and FH.stand then      -- 12-24 落点用他站稳过的位置，还没有 = tt.wait，先别传
            local st = NETP.pland and NETP.pland[hp]
            if st and st.map == hmap and st.pos then tt.land = st.pos else tt.wait = true end
        end
        return tt
    end
    if hmap ~= mine then return { cross = true, map = hmap, pos = hpos } end
    -- 12-02 用户："观战中不需要这个提示和功能"：同一张图里开着观战镜头，镜头跟着别人走，本体离房主多远都无所谓
    -- （本体藏着冻着，传过去反而要加载 / 存档）。房主在别的图照旧提示（那边的人这里看不到）
    if SPEC.on then return nil end
    local l = loc(p1)
    if not l then return nil end
    return { cross = false, map = hmap, pos = hpos, dist = d2(l, hpos) / 100.0 }
end
-- 11-17 用户："离开 50 米就给提示，回到 50 米内就变回准备，别搞 2 套"。
-- 离远 = 别的图 / 超过 50 米：挂提示、F1 管传送（不算准备）、面板有按钮、进房自动传；回到 50 米内全部取消
function MP.travelFar(tt)
    tt = tt or MP.travelTarget()
    if ctx and ctx.followHost and ctx.followHost.far then return ctx.followHost.far(tt, MP.TRAVEL_NEAR) end     -- 12-08 §522 3f（同下面）
    if not tt then return false, nil end
    return (tt.cross or tt.dist > MP.TRAVEL_NEAR) == true, tt
end
-- 房间里没开打时自己一直挂着锁血，游戏传送会自动存档、见到锁血就不让走。别处（联机大厅的前往 / 离开）要传先调这个；
-- 对局中不撤。没传成的话房间循环自己会再挂上
function MP.unlockIdle(why)
    if not MP.inMp() or inMatch() then return end
    local p1 = getP1()
    if NETP.locked and valid(p1) then G.unlockSelf(p1, why); NETP.locked = nil end
end
function MP.travelGo(why)
    local tt = MP.travelTarget()
    if not tt then return false, "现在不能传送" end
    if not ctx.goToMap then return false, "这个版本没有传送" end
    if tt.wait then
        -- 12-28 只收到房主不到 0.3 秒的包就断了：攒不出站稳的位置，以前一直说"房主尚未站稳"（用户截图）
        local age = tt.pos and tt.pos.at and now() - tt.pos.at
        if age and age > MP.HOST_QUIET then
            out("多人：%s传送不了，%.1f 秒没收到房主的包", why or "", age)
            if ctx.notice then ctx.notice(T("无法传送至房主身边", "CAN'T TRAVEL TO THE HOST"), T("与房主的连接已中断", "CONNECTION TO THE HOST WAS LOST"), 3.0) end
            return false, "收不到房主的包"
        end
        out("多人：%s传送先等等，房主在空中 / 刚到，还没有站稳过的位置", why or "")
        if ctx.notice then ctx.notice(T("无法传送至房主身边", "CAN'T TRAVEL TO THE HOST"), T("房主尚未站稳，请稍后再试", "THE HOST IS IN THE AIR, TRY AGAIN IN A MOMENT"), 3.0) end
        return false, "房主还没站稳"
    end
    local land = tt.land or tt.pos
    local p1 = getP1()
    if NETP.locked and valid(p1) then G.unlockSelf(p1, "传送前撤锁血（游戏会自动存档）"); NETP.locked = nil end
    local ok, err = ctx.goToMap(tt.map, land, land.yaw or tt.pos.yaw, not tt.cross)
    out("多人：%s传送到房主那里（%s）：%s", why or "", tt.cross and ("别的图 " .. tt.map) or string.format("同图 %.0f 米", tt.dist or 0),
        ok and "已开始" or ("失败：" .. tostring(err)))
    if not ok and ctx.notice then ctx.notice(T("无法传送至房主身边", "CAN'T TRAVEL TO THE HOST"), tostring(err or ""), 3.0) end
    return ok, err
end
return peerDead, movesCount, hostName
end
