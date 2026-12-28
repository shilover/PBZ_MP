-- pbz_duel_room.lua —— 从 pbz_duel.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp, out, T, nowFn, NEXT_WAIT_SEC, DUEL, listHas = P__.ctx, P__.mp, P__.out, P__.T, P__.nowFn, P__.NEXT_WAIT_SEC, P__.DUEL, P__.listHas
local BC = P__.BC      -- 12-08 §522 3i 对决直接调 base ctx（pbz_duel.lua 建的）
local activeQueue, syncRoster, sendDuelCmd, fireMatchEnd, remSecInt, oppOf, remText, parseArena = P__.activeQueue, P__.syncRoster, P__.sendDuelCmd, P__.fireMatchEnd, P__.remSecInt, P__.oppOf, P__.remText, P__.parseArena
local setArena, applyRoundFall, showAnnounce, announce, f1ArmCheck, freePhaseView, cleanupFighter, duelUiSync = P__.setArena, P__.applyRoundFall, P__.showAnnounce, P__.announce, P__.f1ArmCheck, P__.freePhaseView, P__.cleanupFighter, P__.duelUiSync
local applyLocalPhase, placeIfNeeded, formatMdu, formatMdq, applyNetState, broadcastHostState, resetToIdle, startReadyPair = P__.applyLocalPhase, P__.placeIfNeeded, P__.formatMdu, P__.formatMdq, P__.applyNetState, P__.broadcastHostState, P__.resetToIdle, P__.startReadyPair
local finishMatch, tellPid, tryStartCd, callNextMatch, tickHost = P__.finishMatch, P__.tellPid, P__.tryStartCd, P__.callNextMatch, P__.tickHost
-- ---- 公共接口

function DUEL.isDuel()
    if not mp.inMp() then return false end
    if mp.isHost() then
        return (mp.cfg() and mp.cfg().mode == "duel") or false
    end
    local sd = mp.sessionDuel()
    if sd and sd.duel then return true end
    -- §331 客机只认房主那边（联机程序的对决行 / 房主状态包），不看自己 mp.txt 的玩法：
    -- 上次自己开过对决房、这次进别人的淘汰 / 积分房时，以前会被当成对决，发对决包（不带 mt3= / mpd= / mpk=），
    -- 房主开三队说"版本太旧"、倒下 / 击杀也报不上去（11-15 双开实测）
    return DUEL.remoteDuel or false
end

function DUEL.active()
    return DUEL.isDuel() and DUEL.state ~= "idle"
end

function DUEL.fighting()
    return DUEL.isDuel() and DUEL.state == "fight"
end

-- 11-17 真正在打（倒计时 / 交手 / 回合之间）；叫号"即将对决"不算，那时还能传送去房主那里
function DUEL.liveMatch()
    if not DUEL.isDuel() then return false end
    return DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend"
end

function DUEL.inMatch()
    if not DUEL.isDuel() then return false end
    return DUEL.state == "ready" or DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend"
end

function DUEL.isFighter(pid)
    if not DUEL.isDuel() then return false end
    pid = pid or mp.myPid()
    return pid ~= nil and pid > 0 and (pid == DUEL.fa or pid == DUEL.fb)
end

function DUEL.shouldLockSelf()
    if not DUEL.isDuel() then return true end
    -- §450.1 观众：交手中第一位选手在观众那里是敌方（factionFor），他的招 / 分身可能打到藏着的观众 → 交手中也锁血（不会死；对局外照旧不锁）。
    -- 11-25 22:07 以前（§450）是观战时关观众碰撞，结果观众按了闪避、技能把移动打开，人穿过地面掉出地图（整片场景卸掉、只剩天空）
    if not DUEL.isFighter() then return DUEL.state == "fight" end
    return DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend"
end

-- 11-17 排查补齐：开战点光柱（main.lua ARN 那套：蓝 = fa、橙 = fb）。即将对决 / 倒计时时标两位选手站的位置，交手中收起
function DUEL.markers(myMap)
    if not DUEL.isDuel() then return nil end
    if not (DUEL.state == "ready" or DUEL.state == "cd") then return nil end
    local a = DUEL.arena
    if not (a and DUEL.fa > 0 and DUEL.fb > 0) then return nil end
    if a.map and myMap and a.map ~= myMap then return nil end
    local rad, r = math.rad(a.yaw or 0.0), a.radius or 400.0
    -- 11-17 修：补齐 Z / d / yaw（ARN.encode 要这几个，缺了 F2 存场地和叫号时都报 format nil）
    return { host = { X = a.cx - math.cos(rad) * r, Y = a.cy - math.sin(rad) * r, Z = a.cz, fz = a.cz },
             cli  = { X = a.cx + math.cos(rad) * r, Y = a.cy + math.sin(rad) * r, Z = a.cz, fz = a.cz },
             d = r, yaw = a.yaw or 0.0 }
end

function DUEL.allowSpawn(pid)
    if not DUEL.isDuel() then return true end
    -- 11-17 用户定（贴近旧版）：只看不上场的人全程不出现；待机 / 即将对决 / 一场结束时其他人都可见；
    -- 两人按 F1 开打（倒计时 / 交手 / 回合之间）才只留两位选手
    -- 12-24 场上的选手打到一半点了「仅观战」也照样留到这场打完，不然对手那边 15 秒后就看不见他、打不到他
    if pid and pid > 0 and (pid == DUEL.fa or pid == DUEL.fb) and (DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend") then return true end
    if pid and DUEL.isWatch(pid) then return false end
    if DUEL.state == "idle" or DUEL.state == "ready" or DUEL.state == "end" then return true end
    return pid ~= nil and pid > 0 and (pid == DUEL.fa or pid == DUEL.fb)
end

-- §307 D4：给基础联机包（BASEHOOK.mp.duelInfo）用的轻量快照；不在对决里 = nil
function DUEL.info()
    if not DUEL.isDuel() then return nil end
    local t = DUEL.infoCache or {}
    t.fighter = DUEL.isFighter()
    t.state = DUEL.state
    t.round = DUEL.round or 0
    t.bo = mp.bestOf()
    t.tl = (DUEL.tlSec and DUEL.tlSec > 0) and DUEL.tlSec or mp.tlLimit()
    DUEL.infoCache = t
    return t
end

function DUEL.canAttack()
    if not DUEL.isDuel() then return true end
    return DUEL.isFighter() and DUEL.state == "fight"
end

function DUEL.getOrder()
    local copy = {}
    for i = 1, #DUEL.order do copy[i] = DUEL.order[i] end
    return copy
end

function DUEL.getQueueNext()
    local q = activeQueue()
    for i = 1, #q do
        if q[i] ~= DUEL.fa and q[i] ~= DUEL.fb then return q[i] end
    end
    return nil
end

function DUEL.setWatchOnly(on)
    -- 11-17 实测：一次点击被处理了两次（关了又马上开回去），0.5 秒内重复切换不认
    local tnow = nowFn()
    if DUEL.watchToggleAt and tnow - DUEL.watchToggleAt < 0.5 then return end
    DUEL.watchToggleAt = tnow
    DUEL.myWatch = on and true or false
    DUEL.watchResendN = 0
    local me = mp.myPid()
    if me and me > 0 then
        if mp.isHost() then
            DUEL.watch[me] = DUEL.myWatch or nil
            if DUEL.state == "ready" and DUEL.myWatch and (me == DUEL.fa or me == DUEL.fb) then
                callNextMatch(nowFn(), "房主切为只看不上场")
            else
                broadcastHostState(nowFn(), true)
            end
        else
            DUEL.watch[me] = DUEL.myWatch or nil
            DUEL.say("w|%s|" .. (DUEL.myWatch and "1" or "0"), me)
        end
    end
    -- 11-17 用户"开了仅观战，场上就一直看不到这个人，全流程都是观战"：不交手的阶段马上进 / 出观战
    -- （交手阶段本来就在观战，选手切只看不上场由房主重新叫号）
    -- 11-17 实测：被点名的选手关掉只看不上场后还卡在观战视角（以前选手不处理），现在不交手的阶段谁都马上切
    if DUEL.isDuel() and (DUEL.state == "idle" or DUEL.state == "ready" or DUEL.state == "end") then
        freePhaseView("只看不上场切换")
    end
end

function DUEL.stopRotation(why)
    if DUEL.rank.on() and DUEL.liveMatch() then return end      -- 盟主房开打后房主不能取消
    if mp.isHost() then
        resetToIdle(why or "停止轮换", nowFn())
    end
end

function DUEL.syncModeCmd(tn)
    if not mp.inMp() or not mp.isHost() then return end
    local wantDuel = (mp.cfg() and mp.cfg().mode == "duel")
    if wantDuel then
        if not DUEL.duelCmdSent then
            DUEL.duelCmdSent = true
            -- 11-15 观众上限 = 房间人数 − 2（三个玩法同一个房间人数，不再跟"观战 / 排队人数上限"走，那项只管旧版 1v1）
            local size = tonumber(mp.cfg() and mp.cfg().size) or 4
            BC.cmd("duel", "on=1\ncap=" .. math.max(0, size - 2) .. "\n")
            mp.notifyTag(DUEL.state == "cd" and "cd" or (DUEL.state == "fight" and "fight" or "idle"))
        end
    elseif DUEL.duelCmdSent then
        resetToIdle("切换出对决模式", tn or nowFn())
        BC.cmd("duel", "on=0\n")
        DUEL.duelCmdSent = false
        DUEL.lastSentCap = nil
        DUEL.stats = {}
        DUEL.remoteDuel = false
        DUEL.say("off|%s", "")
        mp.notifyTag("idle")
    end
end

local function wbanBlockSelf()
    if not BC.wbanSelf then return false end
    local zh, en = BC.wbanSelf()
    if not zh then return false end
    mp.notice(zh, en, 4.0)
    return true
end

function DUEL.f1()
    local tn = nowFn()
    if not mp.inMp() or not DUEL.isDuel() then return false end
    local me = mp.myPid()
    if mp.isHost() then
        DUEL.syncModeCmd(tn)
        syncRoster(mp.roster())
        -- 11-17 用户定：没有"开启 / 停止对决轮换"。够 2 人自动叫号（tickHost）；F1 只给被叫到的人准备、选手两下认输
        if DUEL.state == "idle" then
            local q = activeQueue()
            if #q >= 2 then
                DUEL.loop = true
                callNextMatch(tn, "自动叫号")
            else
                mp.notice(T("等待对手", "AWAITING OPPONENT"), "", 2.5)
            end
            return true
        elseif DUEL.state == "ready" then
            if (me == DUEL.fa or me == DUEL.fb) and DUEL.readySet[me] then     -- §476 同旧版 1v1：再按 F1 取消准备
                DUEL.readySet[me] = nil
                duelUiSync("对决 取消准备")
                mp.notice(T("已取消准备", "READY CANCELLED"), "", 2.0)
                broadcastHostState(tn, true)
                return true
            end
            if (me == DUEL.fa or me == DUEL.fb) and not DUEL.readySet[me] then
                if wbanBlockSelf() then return false end                    -- §307 D2：自己装着禁用的不让准备
                local rwhy = DUEL.rank.selfWhy()
                if rwhy then mp.notice(rwhy, rwhy, 4.0); return false end
                local ref = oppOf(me)
                if ref > 0 and not mp.sameMapAs(ref) then                   -- §307 D1：对手不在房主（我）这张图
                    mp.notice(string.format(T("等待 %s 到场", "WAITING FOR %s"), mp.nameOf(ref)), "", 4.0)
                    return false
                end
                DUEL.readySet[me] = true
                duelUiSync("对决 准备")
                if not tryStartCd(tn) then broadcastHostState(tn, true) end
                return true
            end
            return true
        elseif DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend" then
            if me == DUEL.fa or me == DUEL.fb then
                -- §307 D3：选手 3 秒内按两次 F1 = 认输
                if f1ArmCheck("surrender", tn) then
                    local opp = oppOf(me)
                    if opp > 0 then
                        announce("surr", me)
                        finishMatch(opp, me, "认输", tn)
                    end
                else
                    mp.notice(T("再按 F1 认输", "F1 AGAIN TO SURRENDER"), "", 2.5)
                end
                return true
            end
            if DUEL.rank.on() then      -- 12-24 盟主房：不上场的房主不能替快输的人取消
                mp.notice(T("排位对决不可取消", "RANKED MATCH CAN'T BE CANCELLED"), "", 2.5)
                return true
            end
            -- §307 D3：房主不是选手：3 秒内按两次取消这一场（不计胜负），之后照常叫下一组
            if f1ArmCheck("stop", tn) then
                finishMatch(0, 0, "房主取消了这一场（不计）", tn)
                mp.notice(T("对决已取消", "DUEL CANCELLED"), "", 2.5)
            else
                mp.notice(T("再按 F1 取消对决", "F1 AGAIN TO CANCEL"), "", 3.0)
            end
            return true
        elseif DUEL.state == "end" then
            -- 11-17：一场打完等下一组时，房主按 F1 不用等，直接叫下一组（人不够会提示并回待机）
            syncRoster(mp.roster())
            DUEL.loop = true
            callNextMatch(tn, "房主按 F1 叫下一组")
            return true
        else
            return true
        end
    else
        -- 客机：cd / fight / 回合之间选手按两次 F1 认输（第一条提示第二次才发）
        if DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend" then
            if me == DUEL.fa or me == DUEL.fb then
                if f1ArmCheck("surrender", tn) then
                    mp.relChat(string.format("q|%d|%d", me, DUEL.mid))
                    DUEL.rank.mark("surr", me)      -- 当场记：房主的"打完"状态包常比 t|surr 广播先到，等广播会把自己认输复核成争议（12-24 双开实测）
                    mp.notice(T("已认输", "SURRENDERED"), "", 2.5)
                else
                    mp.notice(T("再按 F1 认输", "F1 AGAIN TO SURRENDER"), "", 2.5)
                end
                return true
            end
            if mp.travelF1 and mp.travelF1() then return true end          -- 11-18 观众：对局中离房主远也能连按两次 F1 传过去
            return false
        end
        -- §476 同旧版 1v1：已准备再按 F1 = 取消准备（放在传送前面，不然已准备的人按 F1 会先被当成"传送"）
        if DUEL.state == "ready" and (me == DUEL.fa or me == DUEL.fb) and me > 0 and DUEL.readySet[me] then
            DUEL.readySet[me] = nil
            DUEL.myRdyWant, DUEL.myRdyAt = false, tn
            duelUiSync("对决 取消准备")
            mp.notice(T("已取消准备", "READY CANCELLED"), "", 2.0)
            DUEL.say(string.format("u|%d|%%s", me), DUEL.mid)
            return true
        end
        -- 客机只有当前被点名的选手在 ready 阶段按 F1 准备
        if DUEL.state == "ready" and (me == DUEL.fa or me == DUEL.fb) and me > 0 and not DUEL.readySet[me] then
            -- 11-17 实测：离房主 120 米时第一下 F1 提示"再按一次传送"，第二下赶上叫号就成了准备。离得远（别的图 / 50 米外）F1 先管传送
            if mp.travelF1 and mp.travelF1() then return true end
            if wbanBlockSelf() then return false end                        -- §307 D2
            local rwhy = DUEL.rank.selfWhy()
            if rwhy then mp.notice(rwhy, rwhy, 4.0); return false end
            local hp = mp.hostPid()
            if hp and hp > 0 and not mp.sameMapAs(hp) then                  -- §307 D1
                if mp.travelF1 and mp.travelF1() then return true end      -- 11-17 连按两次 F1 去房主那里
                mp.notice(T("不在对决地图 · 双击 F1 前往", "WRONG MAP · F1 x2 TO TRAVEL"), "", 4.0)
                return false
            end
            DUEL.readySet[me] = true
            DUEL.myRdyWant, DUEL.myRdyAt = true, tn                          -- §476 房主确认前别被旧的 mdq 盖回去
            duelUiSync("对决 准备")
            DUEL.say(string.format("r|%d|%%s", me), DUEL.mid)
            return true
        end
        if mp.travelF1 and mp.travelF1() then return true end              -- 11-17 没在打时离房主太远 / 在别的图：连按两次 F1 传过去
        return false
    end
end

function DUEL.step(tn)
    tn = tn or nowFn()
    local inMp = mp.inMp()
    if not inMp then
        if DUEL.prevInMp then DUEL.onLeave("退出多人房间", tn) end
        DUEL.prevInMp = false
        return
    end
    DUEL.prevInMp = true

    if mp.isHost() then
        DUEL.isHostCache = true
        DUEL.syncModeCmd(tn)
        if not DUEL.isDuel() then return end
        tickHost(tn)
    else
        DUEL.isHostCache = false
        -- §324 从"观战"进的房（联机程序 mpwatch=1）：对决里一拿到编号就当"只看不上场"，告诉房主一次（淘汰 / 积分那份在 pbz_multi 的 MP.wire）。
        -- 这里自动开的离开房间时关掉，下次正常加入不受影响
        if mp.joinWatch and mp.joinWatch() and not DUEL.joinWatchDone and DUEL.isDuel() then
            local me = mp.myPid()
            if me and me > 0 then
                DUEL.joinWatchDone = true
                if DUEL.myWatch then DUEL.say("w|%s|1", me) else DUEL.joinWatchSetDuel = true; DUEL.setWatchOnly(true) end
                out("对决：从观战进房，设为只看不上场（pid=%d）", me)
            end
        end
        if not DUEL.isDuel() then return end
        -- 客机/观众维护本地队列视图（当仅 session 有名单、还没收到 mdq 时也保持有序）
        if #DUEL.order == 0 then syncRoster(mp.roster()) end
        -- 观众镜头持续跟随两位选手（每帧检查/维持视角）
        if DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend" then
            if not DUEL.isFighter() then
                mp.specStart({ DUEL.fa, DUEL.fb }, tn)
            end
        end
    end

    -- 本机上场选手在 fight 阶段查自己倒地（含慈母护符防秒）
    if DUEL.state == "fight" and DUEL.isFighter() and DUEL.downRound ~= DUEL.round then
        local hp = select(1, mp.selfHp())
        -- §307 D5：累计本回合自己掉的血（只算掉；回血不抵）
        if hp and DUEL.fightHp and hp < DUEL.fightHp - 0.01 then
            if DUEL.dtkMid == DUEL.mid and DUEL.dtkRound == DUEL.round then
                DUEL.dtk = (DUEL.dtk or 0) + (DUEL.fightHp - hp)
            else
                DUEL.dtk, DUEL.dtkMid, DUEL.dtkRound = DUEL.fightHp - hp, DUEL.mid, DUEL.round
            end
        end
        local regen = hp and hp > mp.deadHp() and DUEL.fightHp and hp ~= DUEL.fightHp and mp.isSelfDeadRegen(DUEL.fightHp, tn)
        if hp and (hp <= mp.deadHp() or regen) then
            DUEL.myDown = true
            DUEL.downRound = DUEL.round
            DUEL.downMid = DUEL.mid
            mp.fallSelf()
        end
        DUEL.fightHp = hp
    end
end

function DUEL.wire(tn)
    if not DUEL.isDuel() then return "" end
    local s = ""
    if DUEL.isFighter() then
        -- §307 D5：本回合自己掉的血（房主在时限到时比两人的；旧客户端不认这个字段）
        s = s .. string.format("dtk=%d:%d:%.0f\n", DUEL.mid or 0, DUEL.round or 0, DUEL.dtk or 0)
    end
    if DUEL.state == "fight" and DUEL.isFighter() and DUEL.myDown and DUEL.downMid == DUEL.mid and DUEL.downRound == DUEL.round then
        s = s .. string.format("mpd=%d:%d\n", DUEL.mid, DUEL.round)
    end
    if mp.isHost() then
        s = s .. "mdr=" .. tostring(DUEL.rot()) .. "\n"
              .. "mdu=" .. formatMdu(tn or nowFn()) .. "\n"
              .. "mdq=" .. formatMdq() .. "\n"
              .. "mdw=" .. string.format("%d:%d", DUEL.lastWinPid or 0, DUEL.lastLoserPid or 0) .. "\n"
        if DUEL.arenaKv then
            s = s .. "mda=" .. DUEL.arenaKv .. "\n"
                  .. "mdm=" .. tostring(DUEL.arenaMap or "") .. "\n"
        end
    else
        -- 11-18：我选的只看不上场跟着每包状态走（房主认 dwo=；不靠可靠聊天那一条，丢了就永远卡在观众）
        s = s .. "dwo=" .. (DUEL.myWatch and "1" or "0") .. "\n"
    end
    return s .. DUEL.rank.wire(tn or nowFn())      -- 12-24 盟主房：排位编号 / 命中统计 / 我多久没收到对手
end

function DUEL.onPacket(t, tn)
    if not t then return false end
    tn = tn or nowFn()
    local src = tonumber(t.src)
    if src == mp.myPid() then return false end
    if src and src > 0 then
        DUEL.peerPkts[src] = {
            hp = tonumber(t.hp),
            hpm = tonumber(t.hpm),
            mpd = t.mpd,
            at = tn,
            nm = t.nm and WORDS and WORDS.mask(t.nm) or t.nm,
        }
        -- §307 D5：对手本回合掉的血（旧版没有 dtk= → 这个表里就没有）
        if t.dtk and t.dtk ~= "" then
            local mid, rd, v = t.dtk:match("^(%d+):(%d+):([%d%.%-]+)$")
            if mid then
                DUEL.peerDtk[src] = { mid = tonumber(mid), rd = tonumber(rd), v = tonumber(v) }
            end
        elseif DUEL.peerDtk[src] then
            DUEL.peerDtk[src] = nil
        end
        DUEL.rank.onPacket(src, t, tn)
    end
    if t.mdr and t.mdr ~= "" and not mp.isHost() and src == mp.hostPid() then
        DUEL.remoteRot = t.mdr      -- 11-18 房主的轮换规则（fixed = 只有前两位上场），客机自己算谁被排除
    end
    -- 11-18 用户"我在其他人的房间里无法上场，我只观战都关着"：客机每包都带 dwo=（自己选的只看不上场），
    -- 房主收到就照这个记；以前只靠可靠聊天 w|，那条没到（房主旧版 / 丢包）客机就永远当观众。
    if mp.isHost() and DUEL.isDuel() and src and src > 0 and t.dwo ~= nil and t.dwo ~= "" then
        local on = (t.dwo == "1")
        if (DUEL.watch[src] and true or false) ~= on then
            DUEL.watch[src] = on or nil
            out("对决：%d 号只看不上场 %s（状态包）", src, on and "开" or "关")
            if DUEL.state == "ready" and on and (src == DUEL.fa or src == DUEL.fb) then
                callNextMatch(tn, "选手切为只看不上场")
            else
                broadcastHostState(tn, true)
            end
        end
    end
    if t.mdu and not mp.isHost() and src == mp.hostPid() then      -- §293.1 只认当前房主（换房主后旧 1 号的不认）
        if t.mdw and t.mdw ~= "" then
            local w, l = t.mdw:match("^(%d+):(%d+)$")
            if w then DUEL.lastWinPid, DUEL.lastLoserPid = tonumber(w), tonumber(l) or 0 end
        end
        applyNetState(t.mdu, t.mdq, tn, t.mda, t.mdm)
    end
    -- 若房主收到倒下字段，立即可在下一次 tickHost 结算；也可以等 tickHost 统一扫 peerPacket
    return DUEL.isDuel()
end

-- 客机：房主换成别的玩法了
local function remoteOff(tn)
    DUEL.remoteDuel = false
    DUEL.lastEndWhy = "房主切换模式"
    DUEL.state = "idle"
    DUEL.fa, DUEL.fb = 0, 0
    DUEL.order = {}
    DUEL.arena, DUEL.arenaKv, DUEL.arenaMap = nil, nil, nil
    applyLocalPhase(tn)
end

-- 12-28 off| 没到也能退出：房主的状态包带着别的玩法（mpmo= / mpm=，对决房里从不发）就是已经换走。
-- 刚收过对决状态的 1.5 秒内不算（换成对决那一下旧包晚到），而且要连着 1 秒都这样（换房主时新房主可能先发一包自己存的玩法）
function DUEL.checkHostLeft(t, tn)
    if mp.isHost() or not DUEL.remoteDuel or t.mdu or not (t.mpmo or t.mpm) then return end
    if tn - (DUEL.netAt or -1e9) < 1.5 then DUEL.leftAt = nil; return end
    DUEL.leftAt = DUEL.leftAt or tn
    if tn - DUEL.leftAt < 1.0 then return end
    DUEL.leftAt = nil
    out("对决：房主已经换成别的玩法（%s），跟着退出", tostring(t.mpmo or "对局中"))
    remoteOff(tn)
end

function DUEL.onChat(rest)
    if type(rest) ~= "string" then return false end
    local _, body = rest:match("^([^|]+)|(.*)$")
    body = body or rest
    if body:sub(1, 6) == "@duel:" then return true end      -- 没盖章的（不该出现：房主的联机程序一定盖）不认、也不当聊天显示
    if body:sub(1, 6) ~= "@duel@" then return false end
    local tn = nowFn()
    -- §293.1 房主的联机程序盖的发送人真编号：@duel@<编号>:<kind>|<data>
    local fromStr, payload = body:match("^@duel@(%d+):(.*)$")
    local from = tonumber(fromStr)
    if not (from and payload) then return true end
    local kind, data = payload:match("^([^|]+)|(.*)$")
    if not kind then return true end
    -- 房主才能发的：对决状态 / 关对决 / 规则 / 场地 / 提示 / 结果；不是房主发的丢掉
    if (kind == "s" or kind == "off" or kind == "ru" or kind == "a" or kind == "e" or kind == "t" or kind == "o")
        and from ~= mp.hostPid() then return true end

    if kind == "s" and not mp.isHost() then
        local mdu, mdq = data:match("^([^|]+)|(.*)$")
        if mdu then applyNetState(mdu, mdq, tn, nil, nil, true) end
    elseif kind == "a" and not mp.isHost() then
        -- §307 D1：场地（可靠聊天这一路；状态包 mda= 是另一路）。data = 局号|cx:cy:cz:yaw:radius|地图
        local midStr, tok, map = data:match("^(%d+)|(.-)|(.*)$")
        if tok and setArena(parseArena(tok), map) then
            DUEL.arenaMid = tonumber(midStr) or DUEL.mid
            placeIfNeeded(tn)
            if BC.arnRefresh then BC.arnRefresh("对决场地到了") end
        end
    elseif kind == "e" and not mp.isHost() then
        -- §307 D1 / D2：房主点名（只处理发给我的）
        local pidStr, code = data:match("^(%d+)|(%a+)$")
        local pid = tonumber(pidStr)
        if pid and pid == mp.myPid() then
            DUEL.readySet[pid] = nil
            duelUiSync("对决 准备被撤")
            if code == "map" then
                mp.notice(T("不在对决地图 · 双击 F1 前往", "WRONG MAP · F1 x2 TO TRAVEL"), "", 4.0)
            elseif code == "rank" then
                mp.notice(T("排位账号未就绪 · 请稍后再试", "RANKED ACCOUNT NOT READY · TRY AGAIN"), "", 4.0)
            elseif code == "wban" then
                mp.notice(T("携带禁用兵器 · 请更换", "BANNED GEAR EQUIPPED · SWAP IT"), "", 4.0)
            end
        end
    elseif kind == "t" and not mp.isHost() then
        -- §307 D3 / D8：认输 / 掉线的广播提示
        local code, pidStr = data:match("^(%a+)|(%d+)$")
        if code and pidStr then DUEL.rank.mark(code, tonumber(pidStr)); showAnnounce(code, tonumber(pidStr)) end
    elseif kind == "o" and not mp.isHost() then
        -- §307 D7 / D8：这一回合 / 这一场的赢家 + 输家；各端据此播倒地（平局 = 两边都倒）
        local w, l, mid, rd = data:match("^(%d+)|(%d+)|(%d+)|(%d+)$")
        if w then
            DUEL.lastWinPid, DUEL.lastLoserPid = tonumber(w), tonumber(l)
            DUEL.rank.outcome(tonumber(w), tonumber(l), tonumber(mid), tonumber(rd), tn)
            if tonumber(mid) == DUEL.mid and tonumber(rd) == (DUEL.round or 0) then
                applyRoundFall(DUEL.lastWinPid, tonumber(mid), tonumber(rd))
            end
        end
    elseif kind == "off" and not mp.isHost() then
        remoteOff(tn)
    elseif kind == "ru" and not mp.isHost() then
        local tbl = {}
        for kv in (data .. ";"):gmatch("([^;]*);") do
            local k, v = kv:match("^([^=]+)=(.*)$")
            if k then tbl[k] = v end
        end
        BC.feedRules(tbl)
    elseif kind == "w" and mp.isHost() and DUEL.isDuel() then
        local pidStr, onStr = data:match("^(%d+)|([01])$")
        local pid = tonumber(pidStr)
        if pid and pid > 0 and pid == from then        -- 只能改自己的"只看不上场"
            local on = (onStr == "1")
            DUEL.watch[pid] = on or nil
            if DUEL.state == "ready" and on and (pid == DUEL.fa or pid == DUEL.fb) then
                callNextMatch(tn, "选手切为只看不上场")
            else
                broadcastHostState(tn, true)
            end
        end
    elseif kind == "r" and mp.isHost() and DUEL.isDuel() then
        local pidStr, midStr = data:match("^(%d+)|(%d+)$")
        local pid, mid = tonumber(pidStr), tonumber(midStr)
        if pid and pid == from and mid == DUEL.mid and DUEL.state == "ready" and (pid == DUEL.fa or pid == DUEL.fb) then     -- 只能替自己准备
            -- §307 D1：不在房主那张图的选手不认准备（提示本人）
            if not mp.sameMapAs(pid) then
                tellPid(pid, "map")
                out("对决：%d 号准备时不在对决地图，已拒绝并提示", pid)
                broadcastHostState(tn, true)
            else
                DUEL.readySet[pid] = true
                if pid == mp.myPid() then duelUiSync("对决 准备") end
                if not tryStartCd(tn) then broadcastHostState(tn, true) end
            end
        end
    elseif kind == "u" and mp.isHost() and DUEL.isDuel() then
        -- §476 客机选手取消准备（只能取消自己的；已经进倒计时就不认，同旧版：两人都准备好下一拍就开局，之后 F1 = 认输）
        local pidStr, midStr = data:match("^(%d+)|(%d+)$")
        local pid, mid = tonumber(pidStr), tonumber(midStr)
        if pid and pid == from and mid == DUEL.mid and DUEL.state == "ready"
            and (pid == DUEL.fa or pid == DUEL.fb) and DUEL.readySet[pid] then
            DUEL.readySet[pid] = nil
            out("对决：%d 号取消准备", pid)
            broadcastHostState(tn, true)
        end
    elseif kind == "q" and mp.isHost() and DUEL.isDuel() then
        -- §307 D3：客机选手认输（3 秒内按两次 F1 才发；这里再核一次发送人 / 局号 / 阶段）
        local pidStr, midStr = data:match("^(%d+)|(%d+)$")
        local pid, mid = tonumber(pidStr), tonumber(midStr)
        if pid and pid == from and mid == DUEL.mid and (DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend")
            and (pid == DUEL.fa or pid == DUEL.fb) then
            local opp = oppOf(pid)
            if opp > 0 then
                announce("surr", pid)
                finishMatch(opp, pid, "认输", tn)
            end
        end
    end
    return true
end

function DUEL.onHostChanged(newHost, isNowHost, tn, oldHost)
    tn = tn or nowFn()
    if not DUEL.isDuel() and not DUEL.matchStarted and DUEL.state == "idle" then return end

    -- 沿用旧房主规则，不写进本地设置文件
    if isNowHost and ctx.adoptHostRules then
        ctx.adoptHostRules()
    end

    -- 移除离开的前房主
    if oldHost and oldHost > 0 then
        local newOrder = {}
        for _, p in ipairs(DUEL.order) do
            if p ~= oldHost then newOrder[#newOrder + 1] = p end
        end
        DUEL.order = newOrder
        DUEL.watch[oldHost] = nil
        DUEL.readySet[oldHost] = nil
        DUEL.peerPkts[oldHost] = nil
        DUEL.peerDtk[oldHost] = nil
        DUEL.f1Arm = nil
    end
    syncRoster(mp.roster())

    local hName = mp.nameOf(newHost)
    local msg = string.format(T("%s 成为房主", "NEW HOST: %s"), hName)
    if ctx.notice then ctx.notice(msg, "", 2.0) end
    out("对决：%s", msg)

    if isNowHost then DUEL.rank.hostAt = tn end
    local inFight = (DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend")
    local wasFighter = oldHost and (oldHost == DUEL.fa or oldHost == DUEL.fb)

    if inFight and wasFighter then
        -- 房主是上场选手时走了：这场按他认输结束、对手赢、接着叫下一位
        local survivor = (oldHost == DUEL.fa) and DUEL.fb or DUEL.fa
        out("对决：选手房主 pid=%d 离开，对手 pid=%d 获胜", oldHost, survivor)
        DUEL.rank.mark("left", oldHost)
        if isNowHost then
            DUEL.loop = true
            finishMatch(survivor, oldHost, "选手离开，对手获胜", tn)
        end
    elseif inFight and not wasFighter then
        -- 房主当观众时走了：正在打的这场照常打完、比分/排队顺序不变
        out("对决：观众房主 pid=%d 离开，对局继续", oldHost or 0)
        if isNowHost then
            DUEL.loop = true
            DUEL.syncModeCmd(tn)
            sendDuelCmd(DUEL.fa, DUEL.fb, DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend")
            broadcastHostState(tn, true)
        end
    elseif DUEL.state == "ready" then
        if wasFighter then
            if isNowHost then
                DUEL.readySet = {}
                DUEL.fa, DUEL.fb = 0, 0
                if DUEL.loop then
                    callNextMatch(tn, "待选选手离开")
                else
                    resetToIdle("待选选手离开", tn)
                end
            end
        else
            if isNowHost then
                broadcastHostState(tn, true)
            end
        end
    elseif DUEL.state == "end" then
        if isNowHost then
            DUEL.loop = true
            DUEL.stateTill = tn + NEXT_WAIT_SEC
            broadcastHostState(tn, true)
        end
    else
        -- idle
        if isNowHost and mp.cfg() and mp.cfg().mode == "duel" then
            DUEL.syncModeCmd(tn)
            sendDuelCmd(0, 0, false)
            mp.notifyTag("idle")
            broadcastHostState(tn, true)
            local msg2 = T("你已成为房主", "YOU ARE NOW THE HOST")
            if ctx.notice then ctx.notice(msg2, "", 2.0) end
            out("对决：%s", msg2)
        end
    end
end

function DUEL.onLeave(why, tn)
    tn = tn or nowFn()
    DUEL.rank.onLeave(why)
    fireMatchEnd(why or "离开房间")
    cleanupFighter(why or "离开房间")
    mp.specStop(why or "离开房间")
    DUEL.loop = false
    DUEL.state = "idle"
    DUEL.fa, DUEL.fb = 0, 0
    DUEL.round, DUEL.winsA, DUEL.winsB = 0, 0, 0
    DUEL.stateTill = nil
    DUEL.readySet = {}
    DUEL.order = {}
    DUEL.watch = {}
    DUEL.stats = {}
    DUEL.duelCmdSent = false
    DUEL.duelLiveSent = false
    DUEL.lastSetFa, DUEL.lastSetFb = 0, 0
    DUEL.lastSentCap = nil
    DUEL.remoteDuel = false
    DUEL.remoteRot = nil
    DUEL.watchResendAt, DUEL.watchResendN = nil, 0
    DUEL.appliedKey = nil
    DUEL.peerPkts = {}
    -- §307：场地 / 受伤累计 / 倒地 / 双击确认 / 结果都清掉
    DUEL.arena, DUEL.arenaKv, DUEL.arenaMap, DUEL.arenaMid = nil, nil, nil, nil
    DUEL.lastArenaBc, DUEL.placedKey, DUEL.fellKey = nil, nil, nil
    DUEL.dtk, DUEL.dtkMid, DUEL.dtkRound, DUEL.peerDtk = 0, nil, nil, {}
    DUEL.f1Arm = nil
    DUEL.lastWinPid, DUEL.lastLoserPid = 0, 0
    -- §324 从观战进房时自动开的"只看不上场"随离开关掉（自己手动开的不动）
    if DUEL.joinWatchSetDuel then DUEL.myWatch = false end
    DUEL.joinWatchDone, DUEL.joinWatchSetDuel = nil, nil
    duelUiSync("对决离开房间")     -- §260 离开 / 换图 / 掉线：把开界面挂回去
end

function DUEL.onMapLoad()
    DUEL.onLeave("换地图", nowFn())
end

-- §478 11-30 用户："等待期间提示玩家可以按 F2 保存场地……按 Insert 隐藏 mod 字幕也可以加上"：
-- 旧版 1v1 准备面板房主有"按 F2 把这里设为场地"，新版对决 / 多人房没有。等人 / 即将对决时加一行小字：
-- 房主写 F2（场地以房主存的为准，§476 叫号 / 开打时用）+ Insert，其他人只写 Insert（Insert 三档里前两档会把这行也藏掉）
function DUEL.tipRow()
    local c = mp.isHost() and T("F2 设为场地  Insert 隐藏文字", "F2 SET ARENA  INS HIDE TEXT")
                          or T("Insert 隐藏文字", "INS HIDE TEXT")
    return { c = c, col = { R = 170, G = 170, B = 170, A = 255 }, size = 0.7 }
end

function DUEL.hudRows(tn)
    if not DUEL.isDuel() then return nil end
    tn = tn or nowFn()
    local rows = {}
    local colTitle = { R = 255, G = 215, B = 90, A = 255 }
    local colInfo  = { R = 240, G = 240, B = 240, A = 255 }
    local colWarn  = { R = 255, G = 140, B = 40,  A = 255 }
    local colMute  = { R = 170, G = 170, B = 170, A = 255 }

    local me = mp.myPid()
    local nA = DUEL.fa > 0 and mp.nameOf(DUEL.fa) or "-"
    local nB = DUEL.fb > 0 and mp.nameOf(DUEL.fb) or "-"
    local nxt = DUEL.getQueueNext()
    local nxtName = nxt and mp.nameOf(nxt)
    local rem = remSecInt(tn)
    local isF = DUEL.isFighter()
    -- 选手自己看：对面就一个人，不带编号和称号（右侧窄，带上会折成两行）
    local function foeName(pid) return (mp.nameOf(pid):gsub("^【.-】", ""):gsub("（%d+号）$", ""):gsub(" %(#%d+%)$", "")) end
    local function nextRow(size) if nxt then rows[#rows + 1] = { c = T("下一位：", "NEXT: ") .. nxtName, col = colMute, size = size } end end
    local rkOn = DUEL.rank.on()
    local modeZh, modeEn = rkOn and "武林盟主" or "1v1 对决", rkOn and "RANKED" or "1V1 DUEL"

    if DUEL.state == "idle" then
        local q = activeQueue()
        -- 12-24 用户"文案太啰嗦太口语化，不像一个游戏措辞"：一行一件事，不带括号说明
        rows[#rows + 1] = { c = T(modeZh, modeEn), col = colTitle }
        rows[#rows + 1] = { c = DUEL.myWatch and T("观战中", "SPECTATING") or #q < 2 and T("等待对手", "AWAITING OPPONENT") or T("即将对决", "UP NEXT"), col = colInfo }
        rows[#rows + 1] = DUEL.tipRow()          -- §478
    elseif DUEL.state == "ready" then
        -- 11-17 用户"能换成以前的布局 / 颜色区分么，然后移到右边"：同旧版 1v1 的准备面板（main.lua idleRows）——
        -- 每人一行"名字：已准备 / 未准备"，已准备绿、未准备红；都放右侧（mpHudRows 把非 center 的行放右边）
        local colGreen = { R = 90, G = 230, B = 110, A = 255 }
        local colRed   = { R = 255, G = 70, B = 70, A = 255 }
        local function readyRow(pid, name)
            local ok = DUEL.readySet[pid] and true or false
            return { l = name .. T("：", ":"), v = ok and T("已准备", "READY") or T("未准备", "NOT READY"), col = ok and colGreen or colRed }
        end
        rows[#rows + 1] = { c = T(modeZh .. " · 即将对决", modeEn .. " · UP NEXT"), col = colTitle }
        if isF then
            local opp = oppOf(me)
            rows[#rows + 1] = readyRow(me, T("我方", "YOU"))
            rows[#rows + 1] = readyRow(opp, foeName(opp))
            if not DUEL.readySet[me] then
                rows[#rows + 1] = { c = T("F1 准备", "F1 READY"), col = colInfo, size = 0.75 }
            else
                rows[#rows + 1] = { c = T("F1 取消准备", "F1 CANCEL"), col = colInfo, size = 0.75 }   -- §476
            end
        else
            rows[#rows + 1] = readyRow(DUEL.fa, nA)
            rows[#rows + 1] = readyRow(DUEL.fb, nB)
            rows[#rows + 1] = { c = T("等待双方准备", "WAITING FOR BOTH TO READY"), col = colMute, size = 0.75 }
            nextRow(0.75)
        end
        rows[#rows + 1] = DUEL.tipRow()          -- §478
    elseif DUEL.state == "fight" and isF then
        -- 11-17 用户："战斗过程中这么多文字有点碍眼，跟之前一样统一在结束后 / 未战斗期播报"：
        -- 上场选手交手中只留剩余时间（同旧 1v1：小字，最后 10 秒红色放大）；比分 / 下一位在倒计时、回合结束、本场结束时显示
        if rem > 0 then
            rows[#rows + 1] = { c = remText(rem),
                                col = rem <= 10 and { R = 255, G = 70, B = 60, A = 255 } or colInfo,
                                size = rem <= 10 and 1.2 or 0.8, nolog = true }
        end
    else
        -- 11-17 用户"新的提示也压缩在右边"：以前一行写满"第 N 回合（抢 K） A 0 : 0 B [时间]"再加一长行观看 / 下一位，
        -- 现在拆成短行：回合 + 时间 / 每人一行比分（同旧版 1v1 面板的"名字：值"）/ 小字提示
        local bo = mp.bestOf()
        local head = string.format(T("第 %d 回合 · 抢 %d", "ROUND %d · FT%d"), math.max(1, DUEL.round), mp.toWin(bo))
        if (DUEL.state == "cd" or DUEL.state == "fight") and rem > 0 then
            head = head .. "  " .. remText(rem)
        end
        rows[#rows + 1] = { c = head, col = colTitle }
        local function scoreRow(pid, name, wins)
            return { l = name .. T("：", ":"), v = tostring(wins or 0), col = colInfo }
        end
        if isF then
            local meIsA = (me == DUEL.fa)
            rows[#rows + 1] = scoreRow(me, T("我方", "YOU"), meIsA and DUEL.winsA or DUEL.winsB)
            rows[#rows + 1] = scoreRow(oppOf(me), foeName(oppOf(me)), meIsA and DUEL.winsB or DUEL.winsA)
        else
            rows[#rows + 1] = scoreRow(DUEL.fa, nA, DUEL.winsA)
            rows[#rows + 1] = scoreRow(DUEL.fb, nB, DUEL.winsB)
        end
        local small = 0.75
        if DUEL.state == "cd" then
            if isF then
                rows[#rows + 1] = { c = T("准备开战", "GET READY"), col = colWarn, center = true }
            else
                rows[#rows + 1] = { c = T("PgUp / PgDn 切换视角", "PGUP / PGDN CAMERA"), col = colMute, size = small }
            end
        elseif DUEL.state == "fight" then
            -- 选手交手中走上面那个分支（只留时间）；这里是观众
            rows[#rows + 1] = { c = T("PgUp / PgDn 切换视角", "PGUP / PGDN CAMERA"), col = colMute, size = small }
            nextRow(small)
        elseif DUEL.state == "rend" then
            local w = DUEL.lastWinPid
            local msg = w == 0 and T("平局 · 重赛", "DRAW · REMATCH") or isF and (w == me and T("本回合胜", "ROUND WON") or T("本回合负", "ROUND LOST"))
                        or string.format(T("%s 胜此回合", "%s TAKES THE ROUND"), mp.nameOf(w))
            rows[#rows + 1] = { c = msg, col = colInfo }
        elseif DUEL.state == "end" then
            -- 实测（11-14）：客机拿不到房主的结束原因，以前显示成"胜者：你 ()"；没原因就不带括号
            local why, w = DUEL.whyText(DUEL.lastEndWhy), DUEL.lastWinPid
            local msg = w > 0 and (isF and (w == me and T("胜利", "VICTORY") or T("败北", "DEFEAT")) or string.format(T("%s 胜", "%s WINS"), mp.nameOf(w))) .. (why ~= "" and " · " .. why or "")
                        or why ~= "" and why or T("对决结束", "DUEL OVER")
            rows[#rows + 1] = { c = msg, col = colTitle }
            if DUEL.stateTill or DUEL.remSync > 0 then
                rows[#rows + 1] = { c = string.format(T("下一场 %d 秒", "NEXT DUEL %ds"), rem), col = colMute, size = small }
                nextRow(small)
            else
                rows[#rows + 1] = { c = T("等待对手", "AWAITING OPPONENT"), col = colMute, size = small }
            end
        end
    end
    for _, r in ipairs(DUEL.rank.rows(tn)) do rows[#rows + 1] = r end      -- 12-24 武林盟主：积分 / 对手积分 / 上一场结算
    return rows
end

-- 11-17 用户"上场顺序可以在房间里调整么"：房主在成员页点一个人选中，再点"往前 / 往后 / 设为下一位"。
-- 叫号 / 交手中两位选手的位置锁住（不和他们换，免得打完轮换把赢家挤下去）；空闲时谁都能挪。改完立刻广播 mdq=
-- 11-17 用户"开战前房主可以切换登场顺序和即将对决的 2 人"：只在开打后（倒计时 / 交手 / 回合之间）锁住两位选手
local function fighterLocked(pid)
    if not (DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend") then return false end
    return pid == DUEL.fa or pid == DUEL.fb
end
function DUEL.moveInQueue(pid, how, tn)
    if not mp.isHost() then return false end
    local idx
    for i = 1, #DUEL.order do if DUEL.order[i] == pid then idx = i end end
    if not idx or fighterLocked(pid) then return false end
    local o = DUEL.order
    local function swapWith(step)
        local j = idx + step
        while j >= 1 and j <= #o and fighterLocked(o[j]) do j = j + step end
        if j < 1 or j > #o then return false end
        o[idx], o[j] = o[j], o[idx]
        return true
    end
    local ok
    if how == "up" then ok = swapWith(-1)
    elseif how == "down" then ok = swapWith(1)
    elseif how == "next" then
        -- 挪到第一个不是在场选手的位置（= 下一位上场）
        table.remove(o, idx)
        local at = 1
        while at <= #o and fighterLocked(o[at]) do at = at + 1 end
        table.insert(o, at, pid)
        ok = true
    end
    if ok then
        out("对决：房主调整上场顺序 %d 号 %s → %s", pid, how, table.concat(o, ","))
        local t = tn or nowFn()
        -- 即将对决时换了排在最前的两位 → 重新叫号（两人的准备清掉）
        if DUEL.state == "ready" then
            local q = activeQueue()
            if #q >= 2 and not ((q[1] == DUEL.fa and q[2] == DUEL.fb) or (q[1] == DUEL.fb and q[2] == DUEL.fa)) then
                out("对决：房主换了即将对决的人 → %d vs %d", q[1], q[2])
                startReadyPair(q[1], q[2], t)
                return ok
            end
        end
        broadcastHostState(t, true)
    end
    return ok
end

-- 排队次序与房间战绩（成员页列全；11-15 以前直接列在房间面板、最多 6 行）
function DUEL.queueRows(items, pT)
    local T_ = pT or T
    local me = mp.myPid()
    local isH = mp.isHost()
    syncRoster(mp.roster())
    if isH and #DUEL.order > 1 then
        items[#items + 1] = { label = T_("点选成员 · 调整出场顺序", "SELECT A PLAYER TO REORDER") }
    end
    if DUEL.selPid and not listHas(DUEL.order, DUEL.selPid) then DUEL.selPid = nil end
    for i = 1, #DUEL.order do
        local pid = DUEL.order[i]
        local st = DUEL.stats[pid] or { w = 0, l = 0 }
        local tag
        if pid == DUEL.fa or pid == DUEL.fb then tag = T_("[在场]", "[IN]")
        elseif DUEL.watch[pid] then tag = T_("[观战]", "[WATCH]")          -- 11-18 mdq 里是"自己选的只看"（fixed 排除的不算）
        elseif DUEL.isWatch(pid) then tag = T_("[候补]", "[BENCH]")     -- 房主设了"只有前两位上场"，排在前两位之外
        else tag = "#" .. i end
        local meMark = (pid == me) and T_("（我）", " (ME)") or ""
        local sel = isH and DUEL.selPid == pid
        local it = { label = string.format(T_("  %s%s %s%s  %d胜 %d负", "  %s%s %s%s  %dW %dL"), sel and "> " or "", tag, mp.nameOf(pid), meMark, st.w, st.l) }
        if isH and not fighterLocked(pid) then
            it.act = function() DUEL.selPid = (DUEL.selPid ~= pid) and pid or nil end
        end
        items[#items + 1] = it
        if sel and not fighterLocked(pid) then
            items[#items + 1] = { label = T_("      ↑ 前移", "      ↑ MOVE UP"), act = function() DUEL.moveInQueue(pid, "up") end }
            items[#items + 1] = { label = T_("      ↓ 后移", "      ↓ MOVE DOWN"), act = function() DUEL.moveInQueue(pid, "down") end }
            items[#items + 1] = { label = T_("      下一位出场", "      NEXT UP"), act = function() DUEL.moveInQueue(pid, "next") end }
        end
    end
end

-- 11-15 用户："玩法相关的要不要合并一个分类里，跟房间、系统设置平级，现在太长了"：
-- part = "settings" → 玩法设置页里的那几项（房间人数 / 轮换规则，房主才能改，别人只看）；part = "room"（默认）→ 房间面板里的（只看不上场 / 在场 / 开始）。
-- 排队次序和战绩挪到成员页（DUEL.queueRows），房间面板不再列
function DUEL.panel(items, pT, part, entry)
    local T_ = pT or T
    local me = mp.myPid()
    local isH = mp.isHost()
    local c = mp.cfg() or {}

    if part == "settings" then     -- 房间人数是三个玩法共用的一行（MP.rulesRows），这里只有轮换规则
        local rot = DUEL.rot()
        local rotName = (rot == "both") and T_("双方轮换", "BOTH ROTATE")
                        or (rot == "fixed") and T_("固定两人", "FIXED PAIR")
                        or T_("胜者守擂", "WINNER STAYS")
        items[#items + 1] = {
            label = string.format(T_("轮换：< %s >", "ROTATION: < %s >"), rotName),
            act = isH and function() mp.stepCfg("duelRot", DUEL.rank.on() and { "loser", "fixed" } or DUEL.ROTS) end or nil
        }
        return
    end

    local watchName = DUEL.myWatch and T_("开", "ON") or T_("关", "OFF")
    items[#items + 1] = {
        id = "watch", label = string.format(T_("仅观战：< %s >", "WATCH ONLY: < %s >"), watchName),
        act = function() DUEL.setWatchOnly(not DUEL.myWatch) end
    }
    -- 11-18：轮换规则写出来（以前客机只能看到自己 [只看]，不知道是房主设的"只有前两位上场"）
    local rot = isH and DUEL.rot() or DUEL.remoteRot
    local rotName = (rot == "both") and T_("双方轮换", "BOTH ROTATE")
                    or (rot == "fixed") and T_("固定两人", "FIXED PAIR")
                    or (rot == "loser") and T_("胜者守擂", "WINNER STAYS")
                    or nil
    if rotName and (not isH or rot == "fixed") then
        items[#items + 1] = { label = T_("轮换：", "ROTATION: ") .. rotName }
    end
    if not DUEL.myWatch and DUEL.isWatch(me) then
        items[#items + 1] = { label = T_("候补中 · 由房主安排出场", "ON THE BENCH · THE HOST SETS THE ORDER") }
    end

    if DUEL.fa and DUEL.fa ~= 0 and DUEL.fb and DUEL.fb ~= 0 then
        items[#items + 1] = { label = string.format(T_("在场：%s  对  %s", "FIGHTING: %s  VS  %s"), mp.nameOf(DUEL.fa), mp.nameOf(DUEL.fb)) }
    end
    if entry then entry(items, T_) end      -- 房间成员（排队次序 / 战绩）…，pbz_multi 传进来（MP.membersEntry）

    -- 11-17 用户"多了一层开启对决轮换的操作，感觉没必要"：去掉"开始 / 停止对决轮换"按钮，够 2 人自动叫号
    if DUEL.state == "ready" and (me == DUEL.fa or me == DUEL.fb) then
        items[#items + 1] = {
            id = "ready", label = DUEL.readySet[me] and T_("取消准备（F1）", "CANCEL READY (F1)")      -- §476
                or T_("准备上场（F1）", "READY TO FIGHT (F1)"),
            act = function() DUEL.f1() end
        }
    end
end

end
