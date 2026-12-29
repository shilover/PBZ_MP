-- pbz_multi_room.lua —— 从 pbz_multi.lua 原样搬出来的一段：传送 / 房间状态行 / 玩法名 / 规则指纹 / 召唤物同步接口（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__, out, G, valid, now, pathOf, getP1 = P__.ctx, P__.BOX__, P__.out, P__.G, P__.valid, P__.now, P__.pathOf, P__.getP1
local FRIEND, FOE, T, RULE, factionFor, updatePuppetFactions, hostTakeBuff, onBuffPicked = P__.FRIEND, P__.FOE, P__.T, P__.RULE, P__.factionFor, P__.updatePuppetFactions, P__.hostTakeBuff, P__.onBuffPicked
local clearAllBuffFx, updateBuffFx, restoreSpeed, inMatch, myPid, nameOf, isHost, part = P__.clearAllBuffFx, P__.updateBuffFx, P__.restoreSpeed, P__.inMatch, P__.myPid, P__.nameOf, P__.isHost, P__.part
local hostPid, checkHostChange, enter, MP, MODEX, loc, setFaction, NETP = P__.hostPid, P__.checkHostChange, P__.enter, P__.MP, P__.MODEX, P__.loc, P__.setFaction, P__.NETP
local hsrcSame, netIdle, ST_NAME, ses, watchingMe, mpUiSync, notifyMpTag, renameBars = P__.hsrcSame, P__.netIdle, P__.ST_NAME, P__.ses, P__.watchingMe, P__.mpUiSync, P__.notifyMpTag, P__.renameBars
local SPEC, specTargets, specStart, specStop, downLock, restoreAll, calcArenaSpawn, f1Arm = P__.SPEC, P__.specTargets, P__.specStart, P__.specStop, P__.downLock, P__.restoreAll, P__.calcArenaSpawn, P__.f1Arm
local RDY, hostState, peerDead, movesCount, hostName = P__.RDY, P__.hostState, P__.peerDead, P__.movesCount, P__.hostName
function MP.travelOnHostPkt(tn)
    local s = ses()
    local key = tostring(s and s.mpid) .. "|" .. tostring(s and s.mphost)
    if MP.travelKey ~= key then
        MP.travelKey, MP.travelDone, MP.travelNagAt, MP.travelHostMap, MP.travelNewAt = key, nil, nil, nil, tn
    end
    -- 12-02 用户："开战了应该要自动传的，观战也应该传"：以前只在进房后第一次收到房主包时自动传一次，之后（比如房主
    -- 去了庞镇开里武林）只挂"连按两次 F1"提示。现在每开一局（局号变了、倒计时 / 交手中）再自动传一次；
    -- 上场的人 travelTarget 本来就返回 nil（扩展玩法自己归位），实际只对观众 / 只看不上场 / 中途进房的生效
    if inMatch() and RULE.mid and MP.travelMid ~= RULE.mid then
        MP.travelMid = RULE.mid
        if MP.travelDone then
            MP.travelDone = nil
            out("多人：新一局开始（局号 %s），重新判一次要不要自动传到房主那里", tostring(RULE.mid))
        end
    end
    -- 12-28 单人横版里进了对决 / 淘汰 / 积分房：不自动传送，隔一阵提醒一次怎么过去
    if MODEX.solo() then
        if MP.soloPlain() and not MP.soloDue() and tn - (MP.soloNagAt or -1e9) >= 30.0 then
            MP.soloNagAt = tn
            if ctx.notice then ctx.notice(T("房主等待中", "THE HOST IS WAITING"), T("F1 返回原存档并前往", "F1: back to your save, then to the host"), 5.0) end
        end
        return
    end
    local tt = MP.travelTarget()
    if not tt then return end
    -- 刚进房的第一包比"对局正在打"先处理到：还不知道在不在打（房主对局外才发 mpmo=）时先等 1 秒（12-23 17:23 双开：白传了一趟，多等一分钟）
    if not inMatch() and not MP.hostIdleMode and not MP.myWatch and #MODEX.list > 0 and tn - (MP.travelNewAt or -1e9) < 1.0 then return end
    -- 12-23 正等着房主接纳 / 还名额的人先等几秒再自动传：接纳了由玩法自己放人，不用先白传一趟
    if inMatch() and not MP.myWatch and (MODEX.flag("midJoin") or MODEX.flag("rejoin")) and not part(myPid()) then
        local hk = key .. "|" .. tostring(RULE.mid)
        if MP.joinHoldKey ~= hk then MP.joinHoldKey, MP.joinHoldAt = hk, tn end
        if tn - MP.joinHoldAt < 5.0 then return end
    end
    local hostChangedMap = MP.travelHostMap ~= nil and MP.travelHostMap ~= tt.map
    MP.travelHostMap = tt.map
    local watchOnly = MP.myWatch or (inMatch() and not part(myPid()))      -- 12-24 没排上的人也是在观战：房主进了庞镇要跟过去
    if BOX__.DUEL and BOX__.DUEL.isDuel() then watchOnly = BOX__.DUEL.myWatch end
    -- 已在房里的只观战玩家，房主换图后也自动跟随一次。
    local follow = watchOnly and hostChangedMap and tt.cross
    if tt.wait and (not MP.travelDone or follow) and (tt.cross or tt.dist > MP.TRAVEL_NEAR) then      -- 房主还在空中：等他站稳，下一包再看
        if follow then MP.travelDone = nil end
        return
    end
    if not MP.travelDone or follow then
        MP.travelDone = true
        if tt.cross or tt.dist > MP.TRAVEL_NEAR then
            if not MP.travelGo(follow and "观战跟随" or "进房自动") and ctx.notice then
                ctx.notice(T("未能传送至房主身边", "COULDN'T AUTO-TRAVEL TO THE HOST"), T("对局外双击 F1 重试", "PRESS F1 TWICE (OUT OF A MATCH) TO RETRY"), 4.0)
            end
        end
        return
    end
    local far = MP.travelFar(tt)
    -- 12-08 §522 3f 隔 TRAVEL_NAG 秒提醒一次走基础包 FOLLOWHOST.nag（同下面，记在 MP.travelNagAt）；老基础包没有 = 照旧
    local nag
    if ctx and ctx.followHost and ctx.followHost.nag then nag = far and ctx and ctx.followHost.nag(MP, tn, MP.TRAVEL_NAG, "travelNagAt")
    else nag = far and (not MP.travelNagAt or tn - MP.travelNagAt > MP.TRAVEL_NAG); if nag then MP.travelNagAt = tn end end
    if nag then
        if ctx.notice then
            ctx.notice(tt.cross and T("房主位于其他地图", "THE HOST IS ON ANOTHER MAP")
                or string.format(T("距房主 %.0f 米", "%.0f M FROM THE HOST"), tt.dist),
                T("双击 F1 传送（自动存档）", "PRESS F1 TWICE TO TRAVEL THERE (AUTO-SAVES)"), MP.TRAVEL_NAG + 0.5)
        end
    end
end
-- F1：能传送时第一次提示、3 秒内第二次就传。返回 true = 这次 F1 用掉了
function MP.travelF1(tn)
    local far, tt = MP.travelFar()
    if not far then return false end
    if f1Arm("travel", tn) then MP.travelGo("F1 两次")
    elseif ctx.notice then
        ctx.notice(tt.cross and T("再按 F1 前往房主所在地图", "PRESS F1 AGAIN TO GO TO THE HOST'S MAP")
            or string.format(T("再按 F1 传送至房主身边（%.0f 米）", "PRESS F1 AGAIN TO TELEPORT TO THE HOST (%.0f M)"), tt.dist),
            T("将自动存档", "AUTO-SAVES"), 2.5)
    end
    return true
end

-- 11-18 用户："房间：我是 X 号" 不该被划进第一根虚线里：这两行当房间头，显示在分隔线上面
function MP.roomHead(items, pT)
    local T_ = pT or T
    if not MP.inMp() then return end
    local s = ses()
    local isD = BOX__.DUEL and BOX__.DUEL.isDuel()
    local idle = (not inMatch()) and not (BOX__.DUEL and BOX__.DUEL.inMatch())
    local stTxt = ""
    if isD and BOX__.DUEL.state ~= "idle" then
        stTxt = "  · " .. T(({ ready = "即将对决", cd = "倒计时", fight = "交手中", rend = "回合结算", ["end"] = "已结束" })[BOX__.DUEL.state] or BOX__.DUEL.state, BOX__.DUEL.state:upper())
    elseif inMatch() then
        stTxt = "  · " .. T(ST_NAME[RULE.st] or RULE.st, (MP.ST_NAME_EN or {})[RULE.st] or RULE.st)
    end
    items[#items + 1] = { id = "roomhead", label = string.format(T_("房间：我是 %s 号，房间 %s 人%s", "ROOM: I AM #%s, %s IN ROOM%s"),
        tostring(s.mpid), tostring(s.mpn), stTxt) }
    -- §309：房是我开的、我也是对局主机时不再列"对局主机：你"（标题行已经写了房主地址），给面板行数留余量；
    -- 服务器房里当对局主机的玩家照旧显示（标题行看不出来）
    if s.mphost ~= nil and s.mphost ~= "" and not (isHost() and s.role == "host") then
        local hp = hostPid()
        -- §286 只在局域网地址时显示（给同网的人填）；公网地址不上屏
        local a = s.mphostaddr or ""
        local lan = a:match("^192%.168%.") or a:match("^10%.") or a:match("^172%.1[6-9]%.") or a:match("^172%.2%d%.")
            or a:match("^172%.3[01]%.") or a:match("^127%.")
        local extraAddr = lan and (" " .. a) or ""
        items[#items + 1] = { id = "roomhead", label = string.format(T_("房主：%s（%d号%s）", "MATCH HOST: %s (#%d%s)"), hostName(hp), hp, extraAddr) }
    end
end

-- 12-02 这间房现在的玩法：对局中按 RULE.mode；对局外房主按自己的设置、客机按房主发来的 mpmo=（旧房主不发 = 只有对局中知道）
function MP.roomMode()
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return "duel" end      -- 客机：对决房不发 mpmo=，以前还留着上一个玩法（对决房里写着"两队 / 选队"）
    if inMatch() and RULE.mode then return RULE.mode end
    if isHost() then return MP.cfg.mode end
    return MP.hostIdleMode or RULE.mode
end

-- 12-28 刚进房、还没收到房主的状态：不知道玩法，别写成默认的「单局淘汰 · 等待房主开局」
function MP.roomUnknown() return not isHost() and not MP.hostSeen and not MP.hostIdleMode and not inMatch() and not (BOX__.DUEL and BOX__.DUEL.isDuel()) end
function MP.unknownText(T_) return (T_ or T)("正在读取房间信息", "READING ROOM INFO") end
-- 12-06 面板标题用：在多人房里时这间房的玩法名（对决 / 里武林 / 单局淘汰 / 积分赛），不在多人房 = nil
function MP.roomModeTitle(T_)
    T_ = T_ or T
    if not MP.inMp() then return nil end
    if MP.isRanked() then return T_("武林盟主", "RANKED") end
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return T_("1v1 对决", "1V1 DUEL") end
    local rm = MP.roomMode()
    if not rm or MP.roomUnknown() then return nil end
    if MODEX.of(rm) then return MP.modeTitle(rm, T_) end
    if rm == "duel" then return T_("1v1 对决", "1V1 DUEL") end
    if rm == "score" then return T_("积分赛", "SCORE ATTACK") end
    if rm == "elim" then return T_("单局淘汰", "ELIMINATION") end
    return nil
end

function MP.panel(items, pT)
    local T_ = pT or T
    if not MP.inMp() then return end
    local isD = BOX__.DUEL and BOX__.DUEL.isDuel()
    local idle = (not inMatch()) and not (BOX__.DUEL and BOX__.DUEL.inMatch())

    if not isD then MP.NEXT.panel(items, T_) end      -- 12-28 接下来玩什么，排最前
    local listed = MP.quickRules(items, T_)      -- 12-25 当前玩法能改的设置，排在各玩法自己的行（规则说明…）前面
    -- 12-02 用户："不是房主的玩家完全无法使用（玩法设置只有房主进得去），在联机面板上加一个入口收纳"：
    -- 扩展玩法的 tools(items, T, 房间玩法) 钩子，人人都调，各玩法自己判断要不要出一行（庞镇：规则说明 / 脱困 / 庞镇存档）
    if not isD then MODEX.each("tools", items, T_, MP.roomMode()) end

    -- 11-17 用户："进入房间时自动传送，离开过远提示按两下 F1 传送"。面板里也留一行手动的（房主在别的图 / 同图 50 米以外）
    local function addTeleport()
        local far, tt = MP.travelFar()
        if not far then return end
        local label
        if tt.cross then
            local where = ctx.mapLabel and ctx.mapLabel(tt.map, tt.pos) or tt.map
            label = T_("前往房主所在地图：", "GO TO THE HOST'S MAP: ") .. where .. T_("（自动存档）", " (AUTO-SAVES)")
        else
            label = string.format(T_("传送至房主身边（%.0f 米，自动存档）", "TELEPORT TO HOST (%.0f M, AUTO-SAVES)"), tt.dist)
        end
        items[#items + 1] = { id = "tp", label = label, act = function() MP.travelGo("面板") end }
    end

    if not isHost() then
        -- §316 写明：多人对局不用每人准备 / 同意，房主按 F1 就开，当时在房里的人都参加（对决另有叫号准备，DUEL.panel 自己写）
        if not isD and idle then
            items[#items + 1] = { label = MP.roomUnknown() and MP.unknownText(T_) or MP.NEXT.backText(T_) or (MP.RDY and MP.RDY.watching()) and T_("本局观战 · 等待开局", "SPECTATING; WAITING FOR THE START")
                                          or (MP.RDY and MP.RDY.active()) and (MP.teamShortText(T_) or T_("F1 准备，全员准备后开局", "EVERYONE PRESSES F1 TO READY; STARTS WHEN ALL ARE"))
                                          or T_("房主按 F1 开局，房间全员参战", "HOST PRESSES F1; EVERYONE IN THE ROOM PLAYS") }
            items[#items + 1] = { id = "watch", label = string.format(T_("仅观战：< %s >", "WATCH ONLY: < %s >"), MP.myWatch and T_("开", "ON") or T_("关", "OFF")),
                                  act = function()      -- §318
                                      MP.myWatch = not MP.myWatch
                                      out("多人：只看不上场 %s", MP.myWatch and "开" or "关")
                                  end }
            -- 12-22 双开：全员准备的房间（里武林）客机面板上没有准备按钮，只能按 F1
            if MP.RDY and MP.RDY.active() and not MP.RDY.watching() and not MODEX.busy() then
                items[#items + 1] = { id = "ready", label = MP.RDY.isMine() and T_("取消准备（F1）", "UNREADY (F1)") or T_("准备（F1，全员准备后开局）", "READY (F1, STARTS WHEN ALL ARE READY)"),
                                      act = function() MP.f1() end }
            end
        end
        if not isD and MP.seatFull() then items[#items + 1] = { id = "watch", label = MP.seatFullText(T_) } end
        -- 12-02 用户"中途可以直接参战"：可中途加入的玩法（庞镇）对局中、我在观战（从观战进房 / 开着只观战）还没上场 → 给个关掉只观战的入口，
        -- 关掉后状态包 mwo=0，房主照中途加入接纳、本机退观战进场（以前这个开关只在对局外有，对局中进来的观众只能看完这一局）
        if not isD and not idle and inMatch() and RULE.st ~= "end" and MODEX.flag("midJoin") and watchingMe() and not part(myPid()) then
            items[#items + 1] = { id = "watch", label = T_("仅观战：< 开 >（点击关闭，中途加入本局）", "WATCH ONLY: < ON > (CLICK TO JOIN THIS MATCH)"),
                                  act = function()
                                      MP.myWatch = false
                                      out("多人：只看不上场 关（对局中，申请中途加入）")
                                      if ctx.notice then ctx.notice(T("已切换为参战", "WATCH-ONLY OFF"), T("房主确认后自动入场", "YOU ENTER ONCE THE HOST ADMITS YOU"), 4.0) end
                                  end }
        end
        if not isD then MP.membersEntry(items, T_) end
        addTeleport()
        if isD and BOX__.DUEL then BOX__.DUEL.panel(items, T_, "room", MP.membersEntry) end     -- 11-15 排队名单在成员页，对决面板里给入口
        return
    end
    -- §333 用户 11-15："玩法设置应该放在成员上面"：房主的玩法设置…放在房间成员前；后面 base.playBtns 那次就不再加
    if not listed then MP.rulesEntry(items, T_) end      -- 上面已经列全了就不再给入口（12-25 用户：两层玩法设置）；对局中没列，留着看
    MP._rulesInPanel = true
    if isD then
        if BOX__.DUEL then BOX__.DUEL.panel(items, T_, "room", MP.membersEntry) end
        return
    end
    MP.membersEntry(items, T_)

    local lbl = inMatch() and RULE.st ~= "end" and T_("取消多人对局（F1）", "CANCEL THE MATCH (F1)") or T_("开始多人对局（F1，房间全员参战）", "START THE MATCH (F1, EVERYONE IN THE ROOM PLAYS)")
    if RDY.active() then      -- 12-01 全员确认
        if RDY.live() then
            lbl = nil
            if part(myPid()) and RULE.st == "fight" and RULE.my ~= 2 then
                items[#items + 1] = { id = "forfeit", label = T_("弃权：本局出局并观战（双击 F1）", "GIVE UP: OUT FOR THIS MATCH (F1 TWICE)"), act = function() MP.f1() end }
            end
            -- 12-01 用户："房主应该也是弃权，而不是取消对局"：readyCheck 的房间对局中房主没有取消整局的入口，时间到由房主按分结算
        else
            lbl = RDY.isMine() and T_("取消准备（F1）", "UNREADY (F1)") or T_("准备（F1，全员准备后开局）", "READY (F1, STARTS WHEN ALL ARE READY)")
            local busy = MODEX.busy()
            if busy then items[#items + 1] = { label = busy, act = function() end }; lbl = nil end
        end
    end
    if lbl then items[#items + 1] = { id = "ready", label = lbl, act = function() MP.f1() end } end
end

MP._hostState, MP._peerDead, MP._movesCount, MP._rename = hostState, peerDead, movesCount, renameBars
MP._enter = function(...) return enter(...) end
MP.specStopX = specStop
MP.factionFor = factionFor
MP.hostTakeBuff = hostTakeBuff
MP.onBuffPicked = onBuffPicked
MP.restoreAll = restoreAll
MP.clearAllBuffFx = clearAllBuffFx
MP.updateBuffFx = updateBuffFx
MP.hostPid = hostPid
MP.isHost = isHost
MP.checkHostChange = checkHostChange
MP.hostName = hostName
MP.calcArenaSpawn = calcArenaSpawn
MP.fighting = function()
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return BOX__.DUEL.fighting() and BOX__.DUEL.isFighter() end
    local xg = MODEX.of()
    if xg and xg.fighting then return xg.fighting() and true or false end
    return RULE.st == "fight"
end
MP.inMatch = function() return inMatch() or (BOX__.DUEL ~= nil and BOX__.DUEL.inMatch()) end
MP.isDuel = function() return BOX__.DUEL ~= nil and BOX__.DUEL.isDuel() end
-- 12-24 武林盟主：这间房是排位房（联机程序 session 的 mprank=1，大厅服务器认的）。里面跑的就是 1v1 对决
MP.isRanked = function() return MP.inMp() and ses().mprank == "1" end
MP.rankHit = function(pid, atk, kind, dmg) if BOX__.DUEL and BOX__.DUEL.rank then BOX__.DUEL.rank.hit(pid, atk, kind, dmg) end end
-- 房间页 / 名字用：这位成员的排位 { score, rank, title }；不是排位房 / 还没问到 = nil
MP.rankInfo = function(pid) return BOX__.DUEL and BOX__.DUEL.rank and BOX__.DUEL.rank.info(pid) or nil end
MP.onChat = function(rest)
    for _, x in ipairs(MODEX.list) do
        if x.onChat and x.onChat(rest) then return true end
    end
    return BOX__.DUEL ~= nil and BOX__.DUEL.onChat(rest) or false
end
-- §295 规则指纹用：我在不在打（多人 = 对局中且我参战；对决 = 我是选手且这一场在进行）、这一场的局号（房主定，各家一样）
MP.rfpCtx = function()
    if BOX__.DUEL ~= nil and BOX__.DUEL.isDuel() then
        local me = myPid()
        local st = BOX__.DUEL.state
        local on = (me == BOX__.DUEL.fa or me == BOX__.DUEL.fb) and (st == "cd" or st == "fight" or st == "rend" or st == "end")
        return on and true or false, BOX__.DUEL.mid
    end
    return (RULE.st ~= "idle" and part(myPid())) and true or false, RULE.mid
end
-- §469 召唤物同步（base_summonsync.lua 经 BASEHOOK.mp 问）：对决里我是选手时，对手那个替身召出来的召唤物（它那份 SUMMON.mine）
-- 和它们的招式号（SUMMON.arm）；不是对决 / 不是选手 = nil
MP.duelOppSummons = function()
    if not (BOX__.DUEL and BOX__.DUEL.isDuel() and BOX__.DUEL.isFighter()) then return nil end
    local me = myPid()
    local s = NETP.side[(me == BOX__.DUEL.fa) and BOX__.DUEL.fb or BOX__.DUEL.fa]
    local m = s and s.peer and s.peer.m and s.peer.m.SUMMON
    if not m then return nil end
    return m.mine, m.arm
end
-- §469 所有替身召出来的召唤物路径（我认自己的召唤物时排除）
MP.peerSummonPaths = function()
    local set = nil
    for _, s in pairs(NETP.side) do
        local m = s.peer and s.peer.m and s.peer.m.SUMMON
        if m and m.mine then
            for p in pairs(m.mine) do set = set or {}; set[p] = true end
        end
    end
    return set
end
-- §307 D4：基础联机包（CDL.active / NET.resApply / 规则指纹）问对决的轻量快照；不在对决里 = nil
MP.duelInfo = function() return (BOX__.DUEL and BOX__.DUEL.info and BOX__.DUEL.info()) or nil end
-- 11-17 排查补齐：单局淘汰 / 积分赛倒计时里我参加 = 禁出招（main.lua CDL.active，以前只认旧版 1v1 和对决）
MP.cdActive = function() return RULE.st == "cd" and part(myPid()) end
-- 11-17 对决开战点光柱（main.lua ARN.want 问）
MP.duelMarkers = function(myMap) return BOX__.DUEL and BOX__.DUEL.markers and BOX__.DUEL.markers(myMap) or nil end
-- §307 D4：规则指纹 RFP.build 的 bo / tl 覆盖（fornet_match.lua 的 ctx.rfpOverride 或 BASEHOOK.mp.rfpOverride）
-- 对决 = 1v1 的局数 / 时限；多人（非对决）= bo=0、多人时限；不在多人房 = nil（照旧用 1v1 的 MATCH）
MP.rfpOverride = function()
    local d = MP.duelInfo()
    if d then return { bo = tonumber(d.bo) or 3, tl = tonumber(d.tl) or 0 } end
    if inMatch() or RULE.st ~= "idle" then return { bo = 0, tl = tonumber(RULE.tl or MP.cfg.tl) or 300 } end
    return nil
end

do
    local function actorOfPid(pid)
        pid = tonumber(pid)
        if not pid or pid <= 0 or not MP.inMp() then return nil end
        if pid == myPid() then local p1 = getP1(); return valid(p1) and p1 or nil end
        local s = NETP.side[pid]
        if s and not s.idle and valid(s.pup) then return s.pup end
        return nil
    end
    local function reliablePosition(pos)
        if not pos then return nil end
        local x, y, z = tonumber(pos.X), tonumber(pos.Y), tonumber(pos.Z)
        for _, n in ipairs({ x or false, y or false, z or false }) do
            if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
        end
        return { X = x, Y = y, Z = z }
    end
    -- 12-08 §522 3i：以前这里还有一串原样转 base ctx 的（cmd / arnLock / arnUnlock / arnRefresh / pcbOff / rulesSnapshot / rulesBegin /
    -- onMatchStart / onMatchEnd / wbanSelf / hostRulesKv / feedRules），只有对决用，对决改成直接调 ctx（pbz_duel.lua 的 BC）；
    -- 里武林拿的 mp 用到的字段一个没少（tests/test_share1208_p3.py 核对）
    local mpBase = {
        rule = RULE,
        peerCap = function(pid, cap) return MP.peerCap(pid, cap) end,
        traveling = function() return ctx.ST ~= nil and ctx.ST.travel ~= nil end,      -- 12-24 游戏传送 / 切图还没完：这时别存档、别读档
        tagRefresh = function() notifyMpTag() end,      -- 12-06 玩法设置变了（里武林 合作 / 时长 / 难度）重发房间标签
        -- 12-03 慢帧统计子项 / 发包帧（以前 royale 读 mp.ohPerf 这类读的是 mpBase，一直是 nil）
        profNote = ctx.profNote, isSendFrame = ctx.isSendFrame, ohPerf = MP.ohPerf,
        spreadOk = ctx.spreadOk,      -- 12-08 一帧一个名额（基础包共用）；老基础包没有 = nil，里武林退回自己排
        -- 12-08 §520 包 1（老基础包没有 = nil，里武林退回自己原来的做法）：同一帧只读一次的自己角色 / 位置、地图名；发包帧让开
        here = ctx.here, myMap = ctx.myMap, sendBlocked = ctx.sendBlocked,
        -- 12-08 §521 包 2（老基础包没有 = nil，里武林退回自己原来的）：世界代号 / 登记 / 共享扫描 / 地图块数、报错去重限频、每帧循环、分项计时
        world = ctx.world, errlog = ctx.errlog, loop = ctx.loop, profScope = ctx.profScope,
        -- 12-08 §523 包 4（老基础包没有 = nil，里武林退回自己的）：脱困恢复操作、"房里除了我没别人"
        fixControl = ctx.fixControl, rosterAlone = ctx.roster and ctx.roster.alone,
        actorOf = actorOfPid,
        pidOf = function(actor)
            if type(actor) ~= "table" and type(actor) ~= "userdata" then return nil end
            local p1 = actorOfPid(myPid())
            if p1 and hsrcSame(actor, p1) then return myPid() end
            for pid in pairs(NETP.side) do
                local pup = actorOfPid(pid)
                if pup and hsrcSame(actor, pup) then return pid end
            end
            -- §499 召唤物（剑客 / 分身…）打的：游戏记的出手者是召唤物自己，按它第一次出手时离谁最近认主人
            if valid(actor) and tostring(pathOf(actor) or ""):find("Summon", 1, true) then return MP.summonPid(actor) end
            return nil
        end,
        position = function(pid)
            pid = tonumber(pid)
            if not pid or not MP.inMp() then return nil end
            local actor = actorOfPid(pid)
            local s = NETP.side[pid]
            if actor and (pid == myPid() or (s and now() - (s.lastAt or -1e9) <= RULE.LOST)) then
                local pos = reliablePosition(loc(actor))
                if pos then return pos end
            end
            local p = NETP.ppos and NETP.ppos[pid]
            local p1 = getP1()
            local map = valid(p1) and G.mapName and G.mapName(p1) or nil
            if p and p.full and p.map and p.map == map and now() - (p.at or -1e9) <= RULE.LOST then
                return reliablePosition(p)
            end
            return nil
        end,
        session = function() return ses() end,
        isParticipant = function(pid) return MP.inMp() and part(tonumber(pid) or myPid()) end,
        leftMatch = MP.leftMatch,
        roomMembers = function()
            local raw = ses().mpl
            if type(raw) ~= "string" or raw == "" then return nil end
            local present = { [myPid()] = true, [hostPid()] = true }
            for id in raw:gmatch("(%d+):[^,]*") do present[tonumber(id)] = true end
            return present
        end,
        watchOnly = function(pid)
            pid = tonumber(pid) or myPid()
            if pid == myPid() then return watchingMe() end
            if RULE.peerWatch and RULE.peerWatch[pid] ~= nil then return RULE.peerWatch[pid] end
            return (NETP.side[pid] and NETP.side[pid].watch == true) or false
        end,
        setSelfOut = function(why)
            if not MODEX.of() or not part(myPid()) then return end
            if RULE.downHeld then      -- 倒地等救时出局（时间到 / 弃权）：先开回输入
                RULE.downHeld = nil
                downLock(false, why or "倒地中出局")
            end
            RULE.my, RULE.downAt = 2, nil
            RULE.deaths = math.max(RULE.deaths or 0, RULE.lives or 1)
            RULE.protTill, RULE.leashTill = nil, nil
            specStart()
            updatePuppetFactions()
            mpUiSync(why or "扩展玩法个人结束")
        end,
        -- downHold 之后：原地站起（frac = 救起时的血量比例），INVULN 秒内血不低于这个比例
        reviveSelf = function(frac, why)
            if not (RULE.downHeld and RULE.my == 1) then return false end
            local tn = now()
            frac = math.max(0.05, math.min(1.0, tonumber(frac) or 1.0))
            RULE.downHeld = nil
            RULE.my, RULE.downAt, RULE.invulnTill, RULE.reviveFrac = 0, nil, tn + RULE.INVULN, (frac < 1.0) and frac or nil
            downLock(false, why or "救起")
            local p1 = getP1()
            if valid(p1) then
                G.standUp(p1)
                G.refill(p1)
                local mx = G.attrOf(p1, "Health_Max")
                if frac < 1.0 and mx and G.setAttr then pcall(G.setAttr, p1, "Health", mx * frac) end
            end
            updatePuppetFactions()
            mpUiSync(why or "救起")
            out("多人对局：我原地站起（%s，血量 %.0f%%）", tostring(why or "救起"), frac * 100)
            return true
        end,
        -- downHold 之后：照常出局（RULE.my = 2、观战、再走扩展玩法的 onSelfDeath）
        downOut = function(why)
            local held = RULE.downHeld
            if not held then return false end
            RULE.downHeld = nil
            downLock(false, why or "倒地出局")
            RULE.my, RULE.downAt = 2, nil
            specStart()
            updatePuppetFactions()
            local xd = MODEX.of()
            if xd and xd.onSelfDeath then xd.onSelfDeath(held.killer) end
            mpUiSync(why or "倒地出局")
            out("多人对局：倒地后出局（%s）", tostring(why or "-"))
            return true
        end,
        -- 别人的状态（mpd= 的第 3 段）：0 活着 / 1 倒地 / 2 出局；我自己 = RULE.my；不知道 = nil
        pstOf = function(pid)
            pid = tonumber(pid)
            if not pid then return nil end
            if pid == myPid() then return RULE.my end
            local s = NETP.side[pid]
            return s and tonumber(s.pst) or nil
        end,
        baseEpoch = MODEX.baseEpoch,      -- 12-23 换房主后还是同一局：玩法按它认
        finishMatch = function(why)
            if not MP.inMp() or not isHost() or not MODEX.flag("personalClock") or RULE.st ~= "fight" then return false end
            RULE.rank = {}    -- 扩展玩法自己结算：没有击杀数 / 血量淘汰排名
            enter("end", now(), why or "扩展玩法全部结束")
            return true
        end,
        inMp = function() return MP.inMp() end,
        ranked = function() return MP.isRanked() end,
        isHost = function() return isHost() end,
        myPid = function() return myPid() end,
        trainingScope = function() return MP.trainingScope() end,
        trainingActors = function() return MP.trainingActors() end,
        trainingMembers = function() return MP.trainingMembers() end,
        hostPid = function() return hostPid() end,
        travelF1 = function() return MP.travelF1(now()) end,
        nameOf = function(pid) return nameOf(pid) end,
        roster = function()
            -- §306 T9：和 MP.members() 同一份名单（mpl + 房主 + 我，不拿 NETP.side 补人）
            local list = {}
            for _, m in ipairs(MP.members()) do
                list[#list + 1] = { pid = m.pid, nm = m.name }
            end
            return list
        end,
        cfg = function() return MP.cfg end,
        stepCfg = function(k, list) MP.cfgStep(k, list) end,
        -- §295 观众上限 = 房间设置"观战 / 排队人数上限"（联机程序的 maxspec，lobby.txt 报回来；没有 = 默认 4）
        maxSpec = function() return (ctx.maxSpec and ctx.maxSpec()) or 4 end,
        notifyTag = function(st) notifyMpTag() end,
        relChat = function(payload) if ctx.relSend then ctx.relSend("chat", "@duel:" .. payload) end end,
        joinWatch = function() return ses().mpwatch == "1" end,     -- §324 这次是从"观战"进的房（联机程序 session.txt mpwatch=1）
        rfpStatus = function(pid) return MP.rfpStatus(pid) end,
        myRfp = function() return MP.myRfp() end,
        sessionDuel = function()
            local s = ses()
            return {
                duel = s.duel == "1",
                fa = tonumber(s.duelfa) or 0,
                fb = tonumber(s.duelfb) or 0,
                live = s.duellive == "1",
                role = s.duelrole or "",
                cap = tonumber(s.duelcap) or 0,
                relay = tonumber(s.duelrelay) or 0,
            }
        end,
        getArena = function()
            local a = ctx.getArena and ctx.getArena() or nil
            if a and a.cx and a.cy and a.cz then
                return a.cx, a.cy, a.cz, tonumber(a.radius) or 400.0, tonumber(a.yaw) or 0.0, a.map
            end
            return nil
        end,
        -- §307 D1：我的位置 / 朝向 / 地图；房主没存场地时用它当场地（当前位置 + 朝向、半径 400）
        selfPos = function()
            local p1 = getP1()
            if not valid(p1) then return nil end
            local l = loc(p1)
            if not l then return nil end
            local yaw = (G.yawOf and G.yawOf(p1)) or 0.0
            local map = (G.mapName and G.mapName(p1)) or nil
            return l.X, l.Y, l.Z, tonumber(yaw) or 0.0, map
        end,
        -- §476 别人最后一次站立的位置 / 朝向 / 地图（状态包记的；没收到过 = nil）
        peerPos = function(pid)
            pid = tonumber(pid) or 0
            local p = (NETP.pstand and NETP.pstand[pid]) or (NETP.ppos and NETP.ppos[pid])
            if not (p and p.X) then return nil end
            return p.X, p.Y, p.Z, tonumber(p.yaw) or 0.0, NETP.pmap and NETP.pmap[pid]
        end,
        -- 12-25 他最近一个状态包里的位置 / 速度 / 朝向（躲猫猫：物件直接按包走，不跟着替身）；没收到过 = nil
        peerAim = function(pid)
            local s = NETP.side[tonumber(pid) or 0]
            local a = s and s.aim
            if not (a and a.Z) then return nil end
            return a, s.last and tonumber(s.last.yaw) or 0.0
        end,
        mapName = function()
            local p1 = getP1()
            if not (valid(p1) and G.mapName) then return nil end
            return G.mapName(p1)
        end,
        -- §307 D1：他和我是不是同一张图（按 pbz_multi 的 s.idle / 有没有替身判断：
        -- 别的图的包在 MP.feed 里会被 netIdle，替身也不会生成；还没收到过他的包 = 不知道，按同图放行）
        sameMapAs = function(pid)
            pid = tonumber(pid) or 0
            if pid <= 0 or pid == myPid() then return true end
            -- 11-17 实测：对决叫号那一瞬对手的替身还藏着（idle 不生成），以前只按"替身在不在"判，房主会闪一下"不在对决地图"。
            -- 有对方包里的地图名就直接比地图名；没有才退回看替身
            local theirs = NETP.pmap and NETP.pmap[pid]
            if theirs then
                local p1 = getP1()
                local mine = valid(p1) and G.mapName and G.mapName(p1) or NETP.myMap
                if mine and mine ~= "" then return theirs == mine end
            end
            local s = NETP.side[pid]
            if not s then return true end
            if s.idle then return false end
            return valid(s.pup) and true or false
        end,
        notice = function(zh, en, sec)
            if not ctx.notice then return end
            local txt = (en == nil or en == "") and zh or T(zh, en)
            ctx.notice(txt, "", sec or 3.0)
        end,
        -- §307 D2：房主复核（只查传进来的 parts；房主自己也会被查，和旧版 gateMulti 一致）
        wbanGateMulti = function(parts, skipSelf)
            if not ctx.wbanGateMulti then return true end
            return ctx.wbanGateMulti(parts, function(id) return NETP.side[id] end, nameOf, skipSelf)
        end,
        calcSpawn = function(idx, total, cx, cy, cz, r)
            local pos, yaw = calcArenaSpawn(cx, cy, cz, r, idx, total)
            return pos.X, pos.Y, yaw
        end,
        placeSelf = function(x, y, z, yaw, ax, ay, az)
            local p1 = getP1()
            if not valid(p1) or not ctx.safePlace then return false end
            local target = { X = x, Y = y, Z = z }
            local anchor = { X = ax or x, Y = ay or y, Z = (az or z) + 20.0 }
            -- safePlace 成功返回落点表，失败返回 nil；不能把失败吞成生存的归位成功。
            local placed = ctx.safePlace(p1, target, anchor, yaw, "1v1对决归位")
            if not placed then return false end
            if ctx.setYaw then ctx.setYaw(p1, yaw) end
            if ctx.setControlRotation then ctx.setControlRotation(-10.0, yaw, 0.0) end
            return true
        end,
        selfHp = function()
            local p1 = getP1()
            if not valid(p1) then return nil, nil end
            return G.hpOf(p1), G.attrOf(p1, "Health_Max")
        end,
        deadHp = function() return ctx.deadHp or 1.0 end,
        isSelfDeadRegen = function(prevHp, tn)
            local p1 = getP1()
            local hp = valid(p1) and G.hpOf(p1) or nil
            if not (hp and ctx.mpDead) then return false end
            return ctx.mpDead(p1, hp, tn) == true
        end,
        peerPacket = function(pid)
            local s = NETP.side[pid]
            if not s then return nil end
            return { hp = s.duelHp, hpm = s.duelHpm, mpd = s.duelMpd, nm = s.nick }
        end,
        lockSelf = function()
            local p1 = getP1()
            if valid(p1) and not NETP.locked then NETP.locked = G.lockSelf(p1) end
        end,
        unlockSelf = function(why)
            local p1 = getP1()
            if valid(p1) and NETP.locked then G.unlockSelf(p1, why or "对决退出战斗"); NETP.locked = nil end
        end,
        refillSelf = function()
            local p1 = getP1()
            if valid(p1) then G.refill(p1) end
        end,
        fallSelf = function()
            local p1 = getP1()
            if valid(p1) and ctx.fallDown then ctx.fallDown(p1, "我") end
        end,
        standSelf = function()
            local p1 = getP1()
            if valid(p1) then G.standUp(p1) end
        end,
        cancelAllMoves = function(why) MP.cancelAllMoves(why) end,     -- §364 对决倒计时用
        fallPeer = function(pid)
            local s = NETP.side[pid]
            if s and valid(s.pup) and not s.fallen then
                s.fallen = true
                if ctx.fallDown then ctx.fallDown(s.pup, nameOf(pid)) end
            end
        end,
        standPeer = function(pid)
            local s = NETP.side[pid]
            if s and valid(s.pup) and s.fallen then
                s.fallen = false
                G.standUp(s.pup)
            end
        end,
        syncFactions = function() updatePuppetFactions() end,      -- §450 观众：按 factionFor 重排所有替身阵营
        setPeerFaction = function(pid, isFoe)
            local s = NETP.side[pid]
            if s and valid(s.pup) then setFaction(s.pup, isFoe and FOE or FRIEND) end
        end,
        renameBars = function() renameBars() end,      -- 11-17 头顶名字"（即将对决）"跟着叫号 / 准备变
        pruneNonFighters = function(fa, fb)
            for pid, s in pairs(NETP.side) do
                if pid ~= fa and pid ~= fb then netIdle(s, true) end
            end
        end,
        cdStart = function()
            local p1 = getP1()
            if valid(p1) and ctx.cdStart then ctx.cdStart(p1) end
        end,
        fightStart = function()
            local p1 = getP1()
            if valid(p1) and ctx.fightStart then ctx.fightStart(p1) end
        end,
        unshield = function()
            local p1 = getP1()
            if valid(p1) and ctx.unshield then ctx.unshield(p1) end
        end,
        -- 12-03 庞镇弃权后马上切回自己的存档：先让玩法自己提前跑一遍对局还原（里武林用；以前表里写了两次 rulesEnd，前一个有返回值的被后一个盖掉，没删的就是这个）
        rulesEnd = function(why) if ctx.rulesEnd then ctx.rulesEnd(why) end end,
        bestOf = function() return (ctx.bestOf and ctx.bestOf()) or 3 end,
        toWin = function(bo) return (ctx.toWin and ctx.toWin(bo)) or (math.floor((bo or 3) / 2) + 1) end,
        tlLimit = function() return (ctx.tlLimit and ctx.tlLimit()) or 0 end,
        rdyTimeout = function() return (ctx.rdyTimeout and ctx.rdyTimeout()) or 10 end,
        specStart = function(targets, tn) specStart() end,
        specStop = function(why) specStop() end,
        specOn = function() return SPEC.on == true end,      -- 12-11 里武林出局后切回存档、换世界关掉了观战，要知道要不要重开
        specNext = function() return MP.nextView() end,
        -- 12-02 用户"观战，看不到游戏中玩家身边的怪"：观战镜头在哪（庞镇按这个位置生成怪物替身）
        specViewLoc = function()
            if not (SPEC.on and SPEC.cam and valid(SPEC.cam)) then return nil end
            return loc(SPEC.cam)
        end,
        specTargetPid = function()
            if not SPEC.on then return nil end
            local list = specTargets()
            local s = list[SPEC.idx]
            return s and s.idx or nil
        end,
        toast = function(zh, en) if ctx.notice then ctx.notice(T(zh, en), "", 2.5) end end,
        uiSync = function(why) mpUiSync(why) end,      -- §260 对决 / 多人的状态事件调
        uiWant = function() return MP.uiWant() end,
        soloDue = function() return MP.soloDue() end,      -- 12-28 别的玩法开始了，单人横版该让位
        roomMode = function() return MP.roomMode() end,
        busy = function() return MP.modeBusy() end,      -- 12-24 扩展玩法还在收尾（切回存档）
    }
    MP.base = mpBase
    local mkDuel = ctx.loadDuel
    if not mkDuel then
        local okD, mD = pcall(require, "pbz_duel")
        if okD and type(mD) == "function" then mkDuel = mD end
    end
    if type(mkDuel) == "function" then
        local duelCtx = ctx
        if not ctx.now then
            duelCtx = setmetatable({ now = now or os.clock }, { __index = ctx })
        end
        BOX__.DUEL = mkDuel(duelCtx, mpBase)
    end
    MP.duel = BOX__.DUEL
    -- 扩展玩法（别的 mod 经 multi 服务登记，比如 mods\royale）：和 pbz_duel 一样只拿 ctx + mpBase。
    -- def = { name = "<玩法名>", make = function(ctx, mpBase) return ext end }；返回 ext（字段见文件开头 MODEX）
    function MP.addMode(def)
        if type(def) ~= "table" or type(def.make) ~= "function" then error("MP.addMode：要 { name, make(ctx, mpBase) }", 2) end
        local name = def.name
        if type(name) ~= "string" or not name:match("^[%a_]+$") or #name > 16 then error("MP.addMode：玩法名不合法 " .. tostring(name), 2) end
        if MP.modeKnown(name) then error("MP.addMode：玩法 " .. name .. " 已经有了", 2) end
        local xCtx = ctx
        if not ctx.now then
            xCtx = setmetatable({ now = now or os.clock }, { __index = ctx })
        end
        local ext = def.make(xCtx, mpBase)
        if type(ext) ~= "table" then error("MP.addMode：" .. name .. " 的 make 没有返回表", 2) end
        ext.name = name
        MODEX.defs[name] = ext
        MODEX.list[#MODEX.list + 1] = ext
        MP.MODES_GAME[#MP.MODES_GAME + 1] = name
        if MP.cfgModeWant == name then MP.cfg.mode = name end     -- 上次存的就是这个玩法：登记上了再认
        out("多人：玩法扩展 %s 已登记", name)
        return ext
    end
end
MP.modex = MODEX
-- 内置玩法 + 已登记的扩展玩法
function MP.modeKnown(m)
    return m == "elim" or m == "score" or m == "duel" or (m ~= nil and MODEX.defs[m] ~= nil)
end
function MP.modeNames()
    local names = {}
    for _, x in ipairs(MODEX.list) do names[#names + 1] = x.name end
    for _, x in ipairs(MODEX.list) do if x.caps then names[#names + 1] = x.caps end end      -- 12-24 玩法的新规则（MP.peerCap）；旧版当成没听过的玩法名，不碍事
    return table.concat(names, ",")
end
function MP.modeTitle(m, T_)
    T_ = T_ or T
    local x = MODEX.of(m)
    local t = x and x.title
    if type(t) == "table" then return T_(t[1], t[2] or t[1]) end
    return tostring(m)
end
-- 对方那版玩法认不认某条新规则（玩法自己报的 caps，和 mxm= 一起发）
function MP.peerCap(pid, cap)
    local set = RULE.peerModes and RULE.peerModes[pid]
    return MP.isAiPid(pid) or set ~= nil and set[cap] == true
end
-- 对方装没装这个扩展玩法（mxm=）；内置玩法 / AI 编号都算装了
function MP.peerHasMode(pid, m)
    if not MODEX.defs[m] or MP.isAiPid(pid) then return true end
    local set = RULE.peerModes and RULE.peerModes[pid]
    return set ~= nil and set[m] == true
end

-- L5（docs/FORNET_LAYERS.md）：挂到基础联机包发出的事件上，基础联机包不再按名字调多人。
-- opts：on / ask（订阅）、bind（绑键）、panelOpen（面板开着时不响应小键盘）
function MP.attach(opts)
    local on, ask = opts.on, opts.ask or opts.on
    on("base.feedMp", function(t, tn) MP.feed(t, tn) end)                        -- 多人房间的包（src = 玩家编号，主机 1）
    ask("base.wire", function(tn) return MP.wire(tn) end)                          -- ②d：mpd= / mpm=
    ask("base.chat", function(rest) return MP.onChat(rest) end)                   -- 对决控制消息先截走
    on("base.mpRows", function(items, pT) MP.panel(items, pT) end)               -- 状态 / 成员 / 开始
    on("base.roomHead", function(items, pT) MP.roomHead(items, pT) end)          -- 11-18：房间号 / 对局主机显示在分隔线上面
    on("base.playBtns", function(items, pT)          -- 11-15 玩法设置…（和房间设置… / 系统设置…并排）
        if MP._rulesInPanel then MP._rulesInPanel = false; return end     -- §333 房主面板里已经放在成员上面了
        MP.rulesEntry(items, pT)
    end)
    on("base.mapLoad", function() MP.onMapLoad() end)
    on("base.puppetContact", function(pup, tn) MP.noteContact(pup, tn) end)
    ask("base.f1", function() if MP.inMp and MP.inMp() then MP.f1(); return true end end)    -- 多人房里 F1 = 准备 / 开始
    ask("base.navKey", function(what)                                             -- 11-17 观战中、面板关着：PgDn / PgUp 换视角
        if SPEC.on and (what == "up" or what == "down") then return MP.stepView(what == "down" and 1 or -1) end
    end)
    pcall(MP.cfgLoad)
    pcall(MP.installHitsrc)      -- §386 伤害真实出手者：钩子只装一次（没有适配层 / net\hitsrc_off.txt 时不生效）
    if opts.bind and Key then
        local open = opts.panelOpen or function() return false end
        opts.bind(Key.DIVIDE, function() if not open() then MP.toggle() end end, "混战原型 开 / 关")
        opts.bind(Key.DECIMAL, function() if not open() then MP.nextMode() end end, "混战原型 换模式")
    end
end

-- 换世界：旧世界的替身都没了，只清 Lua 状态（同观战原型）
function MP.onMapLoad()
    local keepDetached = MP.inMp() and MODEX.flag("detached") and (RULE.st == "cd" or RULE.st == "fight")
    BOX__.lastHostPid = nil
    if BOX__.DUEL then BOX__.DUEL.onMapLoad() end
    MODEX.each("onMapLoad")
    if not keepDetached and inMatch and inMatch() and enter then enter("idle", now(), "换地图") end
    if MP.on then MP.on = false; out("混战原型：换地图，结束") end
    if NETP.on then NETP.on = false; out("多人联机：换地图，替身作废，收到包会重新生成") end
    MP.side, MP.store, MP.locked = {}, {}, nil
    NETP.side, NETP.list, NETP.locked, NETP.spawnRetry = {}, {}, nil, {}
    NETP.mapAt, NETP.myMap, NETP.pmap, NETP.ppos, NETP.pstand, NETP.pland = nil, nil, {}, {}, {}, {}
    SPEC.on, SPEC.cam = false, nil
    if restoreSpeed then restoreSpeed() end
    if clearAllBuffFx then clearAllBuffFx() end
    if MP.rule then
        if not keepDetached then
            MP.rule.st, MP.rule.parts, MP.rule.my, MP.rule.deaths = "idle", {}, 0, 0
        end
        MP.rule.lastHp, MP.rule.lastHitBy, MP.rule.lastHitAt = nil, nil, nil
        MP.rule.lastHitHow, MP.rule.killerHow = nil, nil
        MP.rule.siegeActive = false
        MP.rule.siegeTill, MP.rule.siegeCdTill = nil, nil
        MP.rule.protTill, MP.rule.leashTill = nil, nil
        MP.rule.recentHits = {}
        MP.rule.buffsOnField = {}
        MP.rule.pickId, MP.rule.pickTill = nil, nil
        MP.rule.koVictim, MP.rule.koTill = nil, nil
        MP.rule.lastPickedItem = nil
        MP.rule.touched = {}
        MP.rule.peerRfp = {}
        MP.rule.peerSeen = {}
        MP.rule.rfpWarned = {}
        MP.rule.mtd = {}
        MP.rule.aiState = {}
        MP.rule.aiAutoSynced = nil
    end
    if MP.hsrc then MP.hsrc.byVic, MP.hsrc.now, MP.hsrc.lastDiag = {}, nil, {} end     -- §386 换图：旧出手记录作废
    if MP.specView then MP.specView.on, MP.specView.cam = false, nil end
end

MP.setTraining(TRAINING, function()
    return TRAINCTX and TRAINCTX.roomScope and TRAINCTX.roomScope() or {}
end)
return hostState, peerDead, movesCount
end
