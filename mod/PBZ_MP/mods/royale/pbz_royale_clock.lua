-- pbz_royale_clock.lua —— 从 pbz_royale.lua 原样搬出来的一段：聊天协议 / 共同时钟 / 分数复活（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp, BOX__, out, T, now, G, getP1 = P__.ctx, P__.mp, P__.BOX__, P__.out, P__.T, P__.now, P__.G, P__.getP1
local valid, ensureServices, DATA, TIER, ROY, COL_ORANGE, COL_RED, myPid = P__.valid, P__.ensureServices, P__.DATA, P__.TIER, P__.ROY, P__.COL_ORANGE, P__.COL_RED, P__.myPid
local myMap, rule, fmt, HEAVY, heavyOk, STREAM, streamDue, KIT = P__.myMap, P__.rule, P__.fmt, P__.HEAVY, P__.heavyOk, P__.STREAM, P__.streamDue, P__.KIT
local SAVE, CHEST, TEAMS, readSpawnWire, placeMe, rel, isHost, hostPid = P__.SAVE, P__.CHEST, P__.TEAMS, P__.readSpawnWire, P__.placeMe, P__.rel, P__.isHost, P__.hostPid
local haveTiers, participant, playing, participantIds, member, kitBegin, spawnNearSpawn, spawnChallenge = P__.haveTiers, P__.participant, P__.playing, P__.participantIds, P__.member, P__.kitBegin, P__.spawnNearSpawn, P__.spawnChallenge
local spawnFinal, pidName, scoreWire, transferBusy, ensureRound = P__.spawnFinal, P__.pidName, P__.scoreWire, P__.transferBusy, P__.ensureRound
-- ---------------------------------------------------------------- 聊天协议
function ROY.configWire()
    return (ROY.cfg.transfer and "1" or "0") .. "|" .. tostring((ROY.active() and ROY.tier()) or ROY.cfg.tier or 1)
            .. "|" .. (ROY.mobFight() and "1" or "0") .. "|" .. tostring(ROY.runMin()) .. "|" .. tostring(ROY.spotM()) .. "|" .. tostring(ROY.chanceP())
end

function ROY.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local fromStr, payload = body:match("^@duel@(%d+):(.*)$")
    if not payload or payload:sub(1, 3) ~= "ry|" then return false end
    if #payload > 1000 then return true end
    local epoch, mid, op, data = payload:match("^ry|3|([A-Za-z0-9_]+)|(%d+)|([A-Za-z_]+)|(.*)$")
    local from = tonumber(fromStr)
    if not mid or #epoch > 48 or epoch ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or rule().mode ~= "royale" then return true end
    if not ensureRound() then return true end
    if from == hostPid() then      -- 11-30：主机这几秒有消息才算"在等主机分配"（主机读档加载时消息停几十秒，不算）
        local tn = now()
        if not ROY.hostHeardAt or tn - ROY.hostHeardAt > 3.0 then ROY.hostBackAt = tn end
        ROY.hostHeardAt = tn
    end
    -- 首包可能早于基础房间状态被丢弃；来回都带请求编号，避免同内容重传被去重。
    if op == "cfgreq" then
        if isHost() and from ~= myPid() and member(from) and ROY.active()
            and data:match("^%d+$") and #data <= 10 then
            ROY.lockTier("客机请求规则")
            rel(ROY.easeWire())      -- 要在难度之前：他一知道难度就开始刷怪了
            rel("ry|cfgreply|" .. from .. "|" .. data .. "|" .. ROY.configWire())
            rel("ry|lt|" .. (ROY.lootRandom() and "1" or "0"))
        end
        return true
    end
    if op == "cfgreply" then
        local pid, nonce, config = data:match("^(%d+)|(%d+)|(.+)$")
        if from ~= hostPid() or tonumber(pid) ~= myPid() or not nonce
            or ROY.tier() then return true end
        op, data = "cfg", config
    end
    if op == "cfg" then      -- 房主的规则：转移开关 | 难度 | 怪物互殴掉血 | 对局分钟 | 小怪密度米数（12-03；旧版只有前几项，没有的按默认）
        local tr, tier, mf, mins, spot, chance = data:match("^([01])|(%d)|([01])|(%d+)|(%d+)|(%d+)$")
        if not tr then tr, tier, mf, mins, spot = data:match("^([01])|(%d)|([01])|(%d+)|(%d+)$") end
        if not tr then tr, tier, mf, mins = data:match("^([01])|(%d)|([01])|(%d+)$") end
        if not tr then tr, tier, mf = data:match("^([01])|(%d)|([01])$") end
        if not tr then tr, tier = data:match("^([01])|(%d)$") end
        if not tr then tr = data:match("^([01])$") end
        if from == hostPid() and tr then
            local previousMinutes = ROY.runMin()
            ROY.cfg.transfer, ROY.configMid = tr == "1", rule().mid
            if from ~= myPid() then ROY.hostMobFight, ROY.hostMobFightMid = mf ~= "0", rule().mid end
            if from ~= myPid() then
                local m = ROY.validMin(mins) and tonumber(mins) or ROY.RUN_MIN_DEFAULT
                if m ~= ROY.hostMin then out("庞镇生存（时长）：房主定的对局时长 %s", ROY.lengthText(m)) end
                ROY.hostMin, ROY.hostMinMid = m, rule().mid
                local sp = ROY.validSpot(spot) and tonumber(spot) or ROY.SPOT_DEFAULT
                if sp ~= ROY.hostSpot then out("庞镇生存（小怪密度）：房主定的 %s", ROY.spotText(sp)) end
                ROY.hostSpot, ROY.hostSpotMid = sp, rule().mid
                local ch = ROY.validChance(chance) and tonumber(chance) or ROY.CHANCE_DEFAULT
                if ch ~= ROY.hostChance then out("庞镇生存（刷怪几成）：房主定的每个点 %d%%", ch) end
                ROY.hostChance, ROY.hostChanceMid = ch, rule().mid
            end
            if from ~= myPid() and (tier or not ROY.tier()) then
                ROY.onTierCfg(tonumber(tier) or 1)      -- 12-21 没带难度的旧房主 = 入阵者（默认档后来改成六十六天，这里不跟）
            end
            if ROY.startAt and ROY.runMin() ~= previousMinutes then
                ROY._setClock(ROY.startAt, ROY.clock.src)
            end
        end
        return true
    end
    if op == "lt" then      -- 12-15 房主的掉落方式：0 = 固定掉落，1 = 全随机掉落
        if from == hostPid() and from ~= myPid() and (data == "0" or data == "1") then
            local v = data == "1"
            if v ~= ROY.hostLoot then out("庞镇生存（掉落方式）：房主定的 %s", ROY.lootText(v)) end
            ROY.hostLoot, ROY.hostLootMid = v, rule().mid
        end
        return true
    end
    if op == "hd" then      -- 12-24 房主的挑战难度
        local v = tonumber(tostring(data):match("^(%d+)"))
        if from == hostPid() and from ~= myPid() and v and TIER and TIER.EASE and TIER.EASE[v] then
            if v ~= ROY.hostEase or ROY.hostEaseMid ~= rule().mid then out("庞镇生存（挑战难度）：房主定的 %s，怪物血量 %d%%", TIER.easeName(v), TIER.EASE[v][1]) end
            ROY.hostEase, ROY.hostEaseMid = v, rule().mid
        end
        return true
    end
    if op == "hs" then      -- 11-29 主机同步：已过秒数（"-" = 主机还没开始计时）| 铃铛分配
        if from == hostPid() and from ~= myPid() then ROY.onHostSync(data, now()) end
        return true
    end
    if not ROY.active() or not member(from) then return true end
    -- 11-30 分数 / 复活：房主整表 / 结算（房主可能不上场，不按参赛者过滤）；给房主的事件；战利品清单
    if op == "sc" then
        if from == hostPid() and from ~= myPid() then ROY.onScore(from, data) end
        return true
    elseif op == "win" then
        if from == hostPid() and from ~= myPid() then ROY.onWin(data) end
        return true
    elseif op == "seat" then      -- 12-23 退出的人回来了：编号换了，房主说他接着打哪一份
        if from == hostPid() and from ~= myPid() then ROY.onSeatMsg(data) end
        return true
    elseif op == "cpn" or op == "cp" or op == "cpt" or op == "cpg" then      -- 12-21 倒下留遗物
        if ROY.CORPSE then ROY.CORPSE.onOp(from, op, data) end
        return true
    elseif op == "rp" then      -- 12-22 复活保护（怪不发现他）：剩余秒|第几次
        if from ~= myPid() and participant(from) then ROY.onVeil(from, data) end
        return true
    elseif op == "ck" then      -- 12-11 双人挑战：队友的击杀（Boss,精英,小怪）
        if from ~= myPid() and participant(from) and ROY.onChalKills then ROY.onChalKills(from, data) end
        return true
    elseif op == "wl" then      -- 12-11 挑战：世界等级表（房主）
        if from == hostPid() and from ~= myPid() then ROY.onChalDrops(data) end
        return true
    elseif op == "dd" or op == "bs" or op == "es" then
        if from ~= myPid() and participant(from) then ROY.scoreEvent(from, op, data) end
        return true
    elseif op == "kk" then
        local killer, n, items = data:match("^(%d+)|(%d+)|([%w_:,]*)$")
        local key = tostring(from) .. ":" .. tostring(n)
        ROY.kitLooted = ROY.kitLooted or {}
        if tonumber(killer) == myPid() and from ~= myPid() and participant(from) and not ROY.kitLooted[key] then
            ROY.kitLooted[key] = true
            ROY.killReward(from, items)
        end
        return true
    end
    if op == "X_PART" then
        BOX__.services.transfer.onMessage(from, op, data)
        return true
    elseif op:sub(1, 2) == "B_" then
        BOX__.services.boss.onMessage(from, op, data)
        return true
    elseif op:sub(1, 2) == "M_" then
        if BOX__.services.mobs then BOX__.services.mobs.onMessage(from, op, data) end
        return true
    elseif op ~= "o" and op ~= "c" and op ~= "k" then
        return true
    end
    if not participant(from) then return true end
    if op == "k" then
        local killer, items, stone = data:match("^(%d+)|([%w_:,]*)|(%d+)$")
        killer = tonumber(killer)
        ROY.kitLooted = ROY.kitLooted or {}
        if killer and killer == myPid() and from ~= myPid() and not ROY.kitLooted[from] and KIT and KIT.live then
            ROY.kitLooted[from] = true
            KIT.receive(from, items, stone)
        end
        return true
    end
    if op == "o" then
        local pidText, why = data:match("^(%d+)|([a-z]+)$")
        local pid = tonumber(pidText)
        if pid and pid == from and not ROY.outPids[pid] and (why == "time" or why == "pvp" or why == "out") then
            ROY.outPids[pid] = why
            out("庞镇生存：%d 号出局", pid)
        end
    elseif op == "c" then
        local pid = tonumber(data:match("^(%d+)|final$"))
        if pid and pid == from and not ROY.outPids[pid] then
            ROY.outPids[pid] = "clear"
            if ctx.notice then ctx.notice(T("有人离开战场", "A PLAYER LEFT"), string.format(T("%d 号是旧版，打完湮灭 Boss 就离场了", "#%d (OLD VERSION) LEFT AFTER THE FINAL BOSS"), pid), 4.0) end
        end
    end
    return true
end

-- ---------------------------------------------------------------- 共同时钟
-- 11-29 用户："计时从主机传送后 10 秒再开始，时间以主机为准，主机同步给其他玩家"（替换以前每人到出生点各算各的个人计时）
--   · 主机自己到了出生点（游戏传送到了 / 直接摆好）再过 START_DELAY 秒 = 开打时刻；主机不上场（观战）就从开打起 START_DELAY 秒
--   · 主机每 2 秒发 ry|hs|<已过秒数>|<铃铛分配>（开打前已过秒数是负的 = 倒数），刚定下时钟 / 新分了铃铛立刻发
--   · 各机 now() 不同步（GetRealTimeSeconds + 换图补偿，换图加载那段会少算），所以只发"已过秒数"，
--     收到时换算成本机的开打时刻 t0 = 收到时刻 − 已过秒数。消息路上耽搁只会让 t0 偏晚 → 取最近 CLOCK_WINDOW 秒里最早的那个；
--     哪边换图少算了时间，一个窗口内也会跟上主机
--   · 剩余时间 / 20 分钟出局 / 刷小怪的强度 / Boss 波次全按这一个 ROY.startAt；Boss 仍只有主机按时刷
--   · 客机到位后 CLOCK_WAIT 秒还没收到主机时钟，才先按本机从那一刻开始（日志带 !!），之后收到主机时钟再改过来
--   · 基础包的 personalClock 标志保留：它的意思是"不用基础包的公共倒计时 / 拉回 / 按规则收场，玩法自己结算"，现在仍是这样
ROY.START_DELAY, ROY.CLOCK_WAIT, ROY.CLOCK_WINDOW = 10.0, 30.0, 20.0
ROY.clock = ROY.clock or { src = nil, samples = {}, n = 0, logAt = -1e9, devMax = 0 }
local function setClock(t0, src)
    local old = ROY.startAt
    ROY.startAt = t0
    ROY.challengeAt = ROY.waveTimes(t0)
    ROY.finalAt = (not ROY.infinite()) and (t0 + ROY.finalSec()) or nil      -- 12-03 无限：湮灭 Boss 是每第 INF_FINAL_EVERY 个，没有单独的时刻
    ROY.clock.src = src
    if ROY.stats then ROY.stats.startAt = t0 end
    return old
end
ROY._setClock = setClock
-- 主机：发钟 + 发时钟（每 2 秒；有新分配 / force 立刻发）
function ROY.hostSync(tn, force)
    if not isHost() or not ROY.active() or rule().st == "end" then return false end
    ROY.dealSpawns()
    if not force and not ROY.spawnDirty and tn - (ROY.hsAt or -1e9) < 2.0 then return false end
    ROY.hsAt, ROY.spawnDirty = tn, false
    local el = ROY.startAt and string.format("%.2f", tn - ROY.startAt) or "-"
    return rel("ry|hs|" .. el .. "|" .. ROY.spawnWire())
end
-- 主机不上场（观战 / 出局后才开打不会发生）：没有"主机传送"这一步，从开打起 START_DELAY 秒
function ROY.hostClockStep(tn)
    if not isHost() or rule().st ~= "fight" or ROY.startAt then return end
    if playing() then return end      -- 上场的主机：到了出生点才定（ROY.onFight）
    local base = tonumber(rule().at) or ROY.fightSeenAt or tn      -- rule().at = 主机进入交手的时刻（本机时间）
    if base > tn then base = tn end
    setClock(base + ROY.START_DELAY, "host")
    out("庞镇生存（计时）：主机不上场，按开打后 %.0f 秒开始计时（开打时刻 %.2f）", ROY.START_DELAY, ROY.startAt)
    ROY.hostSync(tn, true)
end
-- 客机：收到主机的 ry|hs
function ROY.onHostSync(data, tn)
    local el, list = tostring(data or ""):match("^([%-%d%.]+)|([%d:,]*)$")
    if not el then return false end
    readSpawnWire(list)
    local e = tonumber(el)
    if not e or e < -120 or e > (ROY.infinite() and ROY.INF_RUN_SEC or ROY.RUN_MIN_MAX * 60 + 600) then return true end
    local c = ROY.clock
    local est = tn - e
    local keep = {}
    for _, smp in ipairs(c.samples) do
        if tn - smp.at <= ROY.CLOCK_WINDOW then keep[#keep + 1] = smp end
    end
    keep[#keep + 1] = { t0 = est, at = tn }
    c.samples, c.n = keep, c.n + 1
    local best = est
    for _, smp in ipairs(keep) do if smp.t0 < best then best = smp.t0 end end
    if est - best > c.devMax then c.devMax = est - best end      -- 这一包比采用值晚了多少（路上耽搁）
    if not ROY.startAt or c.src ~= "host" then
        local oldSrc = c.src
        local old = setClock(best, "host")
        c.logAt = tn
        out("庞镇生存（计时）：收到主机时钟：主机已过 %.2f 秒 → 本机开打时刻 %.2f（本机现在 %.2f）%s", e, best, tn,
            old and string.format("，原来按%s时钟是 %.2f，差 %+.2f 秒", oldSrc == "self" and "本机" or tostring(oldSrc), old, best - old) or "")
    elseif math.abs(best - ROY.startAt) > 0.01 then
        local old = setClock(best, "host")
        if math.abs(best - old) >= 0.5 then
            out("庞镇生存（计时）：按主机时钟校正开打时刻 %.2f → %.2f（%+.2f 秒，%s）", old, best, best - old,
                best < old and "本机换图少算了时间 / 早先的包路上耽搁了" or "主机那边少算了时间（换图？），跟主机走")
        end
    end
    if tn - c.logAt >= 60 then
        c.logAt = tn
        out("庞镇生存（计时）：主机已过 %.1f 秒，本机剩 %s；最近 %d 包路上耽搁最多 %.2f 秒（共收 %d 包）", e,
            fmt(ROY.runSec() - (tn - ROY.startAt)), #keep, c.devMax, c.n)
        c.devMax = 0
    end
    return true
end

-- ---------------------------------------------------------------- 生命周期
function ROY.onFight(tn)
    if rule().mode ~= "royale" or not ensureRound() then return end
    ROY.fightSeenAt = ROY.fightSeenAt or tn
    if not ROY.settled(tn) then return end
    if not playing() or ROY.isOut then return end
    -- 开局前人在别的图（后街 / 任何地图）：placeMe 走游戏传送进庞镇主图；到过出生点后去了别的图照旧不管，回来再拉回出生点
    if myMap() ~= DATA.WORLD and ROY.arrived then return end
    if not ROY.placed and not placeMe("归位") then return end
    if not ROY.arrived then
        ROY.arrived = tn
        ROY.installBell()
        kitBegin("到出生点")
        if ROY.CORPSE and ROY.CORPSE.enabled() then ROY.CORPSE.handFix("到出生点") end
        if isHost() and not ROY.startAt then
            setClock(tn + ROY.START_DELAY, "host")
            out("庞镇生存（计时）：主机到了出生点（开打后 %.1f 秒），%.0f 秒后开始计时（开打时刻 %.2f）", tn - ROY.fightSeenAt,
                ROY.START_DELAY, ROY.startAt)
            ROY.hostSync(tn, true)
        end
    end
    if ROY.myStart then ROY.on = true; return end
    if not ROY.startAt then
        if tn - ROY.arrived < ROY.CLOCK_WAIT then
            if not ROY.waitLogged then
                ROY.waitLogged = true
                out("庞镇生存（计时）：到了出生点，等主机开始计时")
            end
            return
        end
        setClock(tn, "self")
        out("!! 庞镇生存（计时）：到了出生点 %.0f 秒还没收到主机时钟（主机版本旧 / 消息丢了？），先按本机从现在开始，收到主机时钟再改",
            tn - ROY.arrived)
    end
    if tn < ROY.startAt then return end      -- 主机定的开打时刻还没到（到位后的 10 秒）
    ROY.on, ROY.myStart = true, tn
    ROY.finalTryAt = nil
    ROY.stats = { startAt = ROY.startAt, myStart = tn }
    spawnNearSpawn(tn)
    out("庞镇生存：计时开始（%s时钟，已过 %.1f 秒；到出生点后等了 %.1f 秒）", ROY.clock.src == "host" and "主机" or "本机",
        tn - ROY.startAt, tn - ROY.arrived)
    if ctx.notice and ROY.infinite() then ctx.notice(T("里武林 · 开始（无限）", "HIDDEN WULIN · ENDLESS"),
        T(string.format("每 3 分钟一个 Boss，第 %d 个是湮灭 Boss；每 30 分钟小怪复活、宝箱可重开%s", ROY.INF_FINAL_EVERY,
              ROY.chalRules() and "；倒下会掉装备、可能被捡走" or ""),      -- 12-22 局域网开房不再弹协议，这条改在开局说
          string.format("A BOSS EVERY 3 MIN, EVERY %dTH IS A FINAL BOSS; MOBS AND CHESTS REFRESH EVERY 30 MIN%s", ROY.INF_FINAL_EVERY,
              ROY.chalRules() and "; FALLING DROPS YOUR GEAR" or "")), 5.0)
    elseif ctx.notice then ctx.notice(T("里武林 · 开始", "HIDDEN WULIN"),
        string.format((TEAMS and TEAMS.isCoop and TEAMS.isCoop()) and T("打精英 / Boss 得分；%d 分钟到时分数最高者获胜", "SCORE ON ELITES / BOSSES; TOP SCORE AT %d MIN WINS")
                      or T("打精英 / Boss / 玩家得分；%d 分钟到时分数最高者获胜", "SCORE ON ELITES / BOSSES / PLAYERS; TOP SCORE AT %d MIN WINS"), ROY.runMin()), 4.0) end
end
local function statusTick(tn)
    if not isHost() and haveTiers() and not ROY.tier() and ROY.active() and rule().st ~= "end"
        and (not ROY.configAskAt or tn - ROY.configAskAt >= 2 or tn < ROY.configAskAt) then
        ROY.configAskAt = tn
        ROY.configRequest = (ROY.configRequest or 0) + 1
        rel("ry|cfgreq|" .. ROY.configRequest)
    end
    if tn - ROY.lastBeat < 2 then return end
    ROY.lastBeat = tn
    if isHost() then
        ROY.configMid = rule().mid
        if ROY.active() then ROY.lockTier("主机发规则") end      -- 换了房主：新房主接着用这局收到的；没收到才用自己面板的
        rel(ROY.easeWire())      -- 12-24 挑战难度（单独一条，同下）
        rel("ry|cfg|" .. ROY.configWire())
        rel("ry|lt|" .. (ROY.lootRandom() and "1" or "0"))      -- 12-15 掉落方式（单独一条：加进 cfg 旧版整条认不出）
        if ROY.chalOn and ROY.chalOn() and #(ROY.chalDrops or {}) > 0 then rel("ry|wl|" .. ROY.chalDropWire()) end      -- 12-11 中途进来的也拿到
        if rule().st == "fight" then rel(string.format("ry|sc|%d|%s", ROY.scoreSeq or 0, scoreWire())) end      -- 分数整表重发（丢包 / 中途进）
    end
    ROY.seatTick()
    ROY.chalNote()
    if ROY.chalOn and ROY.chalOn() and (ROY.chalTeam() or 1) >= 2 and participant(myPid()) and rule().st == "fight" then
        rel("ry|ck|" .. ROY.chalKillsWire())      -- 12-11 双人挑战：击杀共享（内容一样的会被去重，不费流量）
    end
    if ROY.isOut and participant(myPid()) then
        rel("ry|" .. (ROY.cleared and "c" or "o") .. "|" .. myPid() .. "|" .. (ROY.outPids[myPid()] == "clear" and "final" or ROY.outPids[myPid()] or "out"))
    end
    if isHost() and rule().st == "fight" then
        local roster, present, count, all = mp.roster and mp.roster() or {}, {}, 0, true
        for _, p in ipairs(roster) do present[p.pid] = true end
        for pid in pairs(rule().parts or {}) do
            count = count + 1
            if not ROY.outPids[pid] and present[pid] then all = false end
        end
        if count > 0 and all then
            ROY.allOutAt = ROY.allOutAt or tn
            if tn - ROY.allOutAt >= 10 and not transferBusy() and mp.finishMatch then
                mp.finishMatch("生存全部结束")
            end
        else ROY.allOutAt = nil end
    end
end

-- ---------------------------------------------------------------- 对局中的世界（11-24 用户三条）
-- ① 刷 Boss 后的雾门 / 空气墙挡路（Boss 开战拉起、死亡撤掉）：对局中清空 AI 组脚本要拉的门、已拉起的调门自己的 Deactivate（engine.fogWalls），结束放回
-- ② 开地图还能传送，而且 12:07 地图传送后游戏崩了：对局中禁止敲钟 / 地图传送（engine.teleportBlock），结束还原。
--    崩溃转储（crash_2026_11_24_12_07_06）：新角色刚出来约 1 秒、经 UE4SS 调进游戏函数时跳到空地址（rip = 0）。
--    换图后先等 ROY.SETTLE 秒再动配装 / 归位 / 刷怪（以前换图回调一来就做）
-- ③ 不知道 Boss 刷在哪：自己的每个 Boss（附近 / 挑战 / 通关）一根橙色光柱 + 文字（名字、距离），HUD 写方向和距离
ROY.SETTLE = 3.0
local FX_BOSS = "/Game/PBZContent/VFX/SceneFX/Common/NS_OrangeLightBeam_301.NS_OrangeLightBeam_301"
local WORLD = { at = -1e9, tpMap = nil, fogN = 0 }
local MARK = { list = {}, at = -1e9 }
ROY.MARK = MARK
ROY.MARK_STAGES = { { "near", "附近 Boss", "NEARBY BOSS" } }
for i = 1, ROY.CHALLENGES do ROY.MARK_STAGES[#ROY.MARK_STAGES + 1] = { "challenge" .. i, "Boss", "BOSS" } end      -- 12-01：3 / 6 / 9 / 12 分钟
ROY.MARK_STAGES[#ROY.MARK_STAGES + 1] = { "final", "湮灭 Boss", "FINAL BOSS" }
-- 12-03 无限局：阶段不是固定的 10 + 1 个，按刷出来的现加（ROY.INF.rows，打完撤掉），固定时长照旧用上面这张
function ROY.markStages()
    if ROY.infinite() and ROY.INF and ROY.INF.rows then return ROY.INF.rows end
    return ROY.MARK_STAGES
end
function ROY.settled(tn)
    return not ROY.loadAt or (tn or now()) - ROY.loadAt >= ROY.SETTLE
end
local function mapMark(stage, pos)
    local eng = BOX__.services and BOX__.services.engine
    if not (eng and eng.mapMark) then return end
    MARK.mapped = MARK.mapped or {}
    local ok, msg = pcall(eng.mapMark, "royale_" .. stage, pos)
    MARK.mapped[stage] = pos and true or nil
    if not ok then out("!! 庞镇生存（地图标记）：%s", tostring(msg))
    elseif msg then out("庞镇生存（地图标记）：%s", msg) end
end
local function markDrop(stage, why)
    local m = MARK.list[stage]
    if m and stage ~= "near" then mapMark(stage, nil) end
    if not m then return end
    if m.comp and G.destroyComps then pcall(G.destroyComps, { m.comp }) end
    if m.tag and G.nameTagRemove then pcall(G.nameTagRemove, m.tag) end
    MARK.list[stage] = nil
    if why then out("庞镇生存（Boss 标记）：%s 撤掉（%s）", stage, why) end
end
function ROY.markReset()      -- 换图：光柱 / 文字随旧世界没了，只清记录
    MARK.list, MARK.at = {}, -1e9
end
local function bossNameZh(stage, st)
    if stage == "near" then return ROY.nearBossName end
    if st and st.name and tostring(stage):find("#", 1, true) then return st.name end      -- 同伴
    local b = (ROY.requestedBosses or {})[stage]
    if b then return b.name end
    local rid = st and st.recId      -- 统一 Boss：客机没请求过，按房主发来的记录 ID 查名字
    for _, r in ipairs(ROY.bossList()) do if r.id == rid then return r.name end end
    for _, r in ipairs(DATA.BOSSES or {}) do if r.id == rid then return r.name end end
    return nil
end
local function bossName(stage, st) return ROY.dispName(bossNameZh(stage, st)) end      -- 12-17：英文界面显示英文名
local DIRS = { "前方", "右前", "右侧", "右后", "后方", "左后", "左侧", "左前" }
local DIRS_EN = { "AHEAD", "FRONT-RIGHT", "RIGHT", "BACK-RIGHT", "BEHIND", "BACK-LEFT", "LEFT", "FRONT-LEFT" }
local function dirOf(p1, l, x, y)
    local yaw = 0
    pcall(function() yaw = p1:K2_GetActorRotation().Yaw end)
    local a = math.deg(math.atan(y - l.Y, x - l.X)) - (tonumber(yaw) or 0)
    a = (a % 360 + 360) % 360
    local i = math.floor((a + 22.5) / 45) % 8 + 1
    return T(DIRS[i], DIRS_EN[i])
end
-- 12-01 卡顿：以前每帧对 12 个阶段 × 3 个同伴编号查 Boss 状态（约 48 次），再每帧摆所有头顶文字（实测 40–75 ms/秒）。
-- 现在要标哪些、在哪、写什么一秒算一次；头顶文字离我 MARK.NEAR_R 内每帧摆，远的每 MARK.FAR_EVERY 帧摆一次
MARK.NEAR_R, MARK.FAR_EVERY = 15000.0, 3
function MARK.step(tn)
    if not BOX__.services then return end
    local p1, l = ROY.here()
    if not l then return end
    local pc = G.getP1PC and G.getP1PC() or nil
    local refresh = tn - MARK.at >= 1.0 or tn < MARK.at
    if refresh then MARK.at = tn end
    -- 12-01 双 Boss：同伴也各有一个标记（"challenge1#1" …），排在主 Boss 后面
    if refresh or not MARK.rows then
        local rows = {}
        local list = {}
        for _, row in ipairs(ROY.markStages()) do list[#list + 1] = row end
        if ROY.hiddenMarkRows then for _, row in ipairs(ROY.hiddenMarkRows()) do list[#list + 1] = row end end      -- 12-22 隐藏 Boss 也有标记 / 播报
        for _, row in ipairs(list) do
            rows[#rows + 1] = row
            if row[1] ~= "near" then
                for k = 1, 3 do
                    local key = row[1] .. "#" .. k
                    local okC, cst = pcall(BOX__.services.boss.state, hostPid(), key)
                    if (okC and cst) or MARK.list[key] then rows[#rows + 1] = { key, row[2], row[3] } end
                end
            end
        end
        MARK.rows = rows
    end
    local farTick = HEAVY.frame % MARK.FAR_EVERY == 0
    for _, row in ipairs(MARK.rows) do
        local stage = row[1]
        local m = MARK.list[stage]
        if refresh then
            local st = BOX__.services.boss.state(stage == "near" and myPid() or hostPid(), stage)
            local x, y, z = st and tonumber(st.x), st and tonumber(st.y), st and tonumber(st.z)
            if not st or st.dead or st.selfDead or not (x and y and z) or (x == 0 and y == 0) then
                if m then markDrop(stage, st and st.dead and "已击败" or "没有了") end
                m = nil
            else
                if m and ((m.x - x) ^ 2 + (m.y - y) ^ 2 > 3000 * 3000) then markDrop(stage); m = nil end      -- 走远 30 米重摆光柱
                if not m then
                    m = { x = x, y = y, z = z, name = bossName(stage, st) or "?", label = T(row[2], row[3]) }
                    -- 12-03 用户"光柱没见过，没必要显示"：ROY.BOSS_BEAM = true 才放
                    if ROY.BOSS_BEAM and G.spawnFxAt then
                        local okF, c, err = pcall(G.spawnFxAt, p1, FX_BOSS, { X = x, Y = y, Z = z }, 1.5)
                        m.comp = okF and c or nil
                        if not m.comp then out("!! 庞镇生存（Boss 标记）：光柱放不出来：%s", tostring(okF and err or c)) end
                    end
                    if G.nameTagNew and valid(pc) then
                        local okT, tag = pcall(G.nameTagNew, pc, false)
                        m.tag = okT and tag or nil
                        if m.tag and G.nameTagStyle then pcall(G.nameTagStyle, m.tag, 28, COL_ORANGE) end
                    end
                    MARK.list[stage] = m
                    -- 12-01 用户："就说什么 boss 刷了，再加上方向和距离"：谁排的都在这里提示（每局每个阶段一次，走远重摆光柱不再提示）
                    local ek = tostring(rule().mid or "") .. "|" .. tostring(ROY.startAt or "")
                    if MARK.noticeKey ~= ek then MARK.noticeKey, MARK.noticed = ek, {} end
                    if stage ~= "near" and not stage:find("#", 1, true) and not MARK.noticed[stage] and ctx.notice then
                        MARK.noticed[stage] = true
                        local fin = ROY.isFinalStage(stage)
                        local hph = ROY.hiddenPhase and ROY.hiddenPhase(stage)
                        -- 12-17 用户：刷新提示不写分数（挑战等模式分数不是这个数）
                        ctx.notice(hph == 1 and T("隐藏 Boss 出现", "HIDDEN BOSS APPEARS") or hph == 2 and T("隐藏 Boss · 第二阶段", "HIDDEN BOSS · PHASE 2")
                                   or string.format(T("%s刷新", "%s INCOMING"), fin and T("湮灭 Boss", "FINAL BOSS") or "Boss"),
                                   string.format(T("%s · %s %.0f 米", "%s · %s %.0f M"), m.name, dirOf(p1, l, x, y),
                                                 math.sqrt((x - l.X) ^ 2 + (y - l.Y) ^ 2 + (z - l.Z) ^ 2) / 100.0), 5.0)
                    end
                    out("庞镇生存（Boss 标记）：%s「%s」（%.0f, %.0f, %.0f），光柱 %s、文字 %s", stage, m.name, x, y, z,
                        m.comp and "有" or "没有", m.tag and "有" or "没有")
                end
                if stage ~= "near" and (not m.mapAt or (m.x - x) ^ 2 + (m.y - y) ^ 2 > 1000 * 1000) then
                    m.mapAt = tn; mapMark(stage, { x = x, y = y, z = z })
                end
                m.x, m.y, m.z = x, y, z
                m.dist = math.sqrt((x - l.X) ^ 2 + (y - l.Y) ^ 2 + (z - l.Z) ^ 2) / 100.0
                m.dir = dirOf(p1, l, x, y)
                if m.tag and G.nameTagSet then
                    -- 12-03 用户"简化成只有名字和距离"（取代 12-01 的分数 / 等级 / "Boss ·" 前缀）；
                    -- 超过 ROY.BOSS_ICON_R 米只显示一个图标（ROY.BOSS_ICON，字体里的符号，没用贴图）
                    local txt
                    if ROY.BOSS_ICON_R and m.dist > ROY.BOSS_ICON_R then txt = ROY.BOSS_ICON or "◆"
                    else txt = string.format("%s · %.0f %s", m.name, m.dist, T("米", "M")) end
                    if m.txt ~= txt then m.txt = txt; pcall(G.nameTagSet, m.tag, txt) end      -- 12-21：没变不重写（远处 ◆ 一直是同一个字）
                end
            end
        end
        if m and m.tag and G.nameTagPlace and (farTick or (m.dist or 0) * 100.0 < MARK.NEAR_R) and valid(pc) then
            pcall(G.nameTagPlace, m.tag, pc, { X = m.x, Y = m.y, Z = m.z + 400.0 })
        end
    end
end
function ROY.bossMarkRows()
    local rows = {}
    for _, row in ipairs(MARK.rows or ROY.markStages()) do
        local m = MARK.list[row[1]]
        if m and m.dist then
            rows[#rows + 1] = string.format("%s %s · %s %.0f %s", m.label, m.name, m.dir or "", m.dist, T("米", "M"))
        end
    end
    return rows
end
-- ---------------------------------------------------------------- 榜首标记（11-30 用户："分数最高的人需要有个类似 boss 的全地图标记"）
-- 分数最高（> 0）的别人：紫光柱 + 头顶文字 + 地图标记 + HUD 方向距离；并列标第一个（编号小的）；自己是榜首只在 HUD 提示。
-- 挂在对局 tick 里 1 秒刷一次；人走开 10 米光柱 / 地图标记跟过去，文字每帧贴着他头顶
local FX_LEADER = "/Game/PBZContent/VFX/SceneFX/Common/NS_PurpleLightBeam_301.NS_PurpleLightBeam_301"
local LEAD = { at = -1e9, m = nil }
ROY.LEAD = LEAD
local function leadBeamDrop(m)
    if m and m.comp and G.destroyComps then pcall(G.destroyComps, { m.comp }) end
    if m then m.comp = nil end
end
function ROY.leadDrop(why)
    local m = LEAD.m
    if not m then return end
    leadBeamDrop(m)
    if m.tag and G.nameTagRemove then pcall(G.nameTagRemove, m.tag) end
    if m.mapAt then mapMark("leader", nil) end
    LEAD.m = nil
    if why then out("庞镇（榜首标记）：撤掉（%s）", tostring(why)) end
end
function LEAD.step(tn)
    if ROY.chalOn and ROY.chalOn() then      -- 12-11 挑战是合作：不标榜首（光柱 / 地图 / 头顶文字都不要）
        if LEAD.m then ROY.leadDrop("挑战模式") end
        LEAD.meTop = false
        return
    end
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local pc = G.getP1PC and G.getP1PC() or nil
    if tn - LEAD.at >= 1.0 then
        LEAD.at = tn
        local list, best = ROY.leaders()
        LEAD.best, LEAD.meTop = best, false
        local pid
        for _, id in ipairs(list) do
            if id == myPid() then LEAD.meTop = true elseif not pid then pid = id end
        end
        if LEAD.meTop then pid = nil end      -- 我是（并列）榜首：别人看得到我，我这里不标别人
        local pos = pid and mp.position and mp.position(pid) or nil
        local l
        pcall(function() l = p1:K2_GetActorLocation() end)
        local m = LEAD.m
        if not (pid and pos and pos.X and l) then
            if m then ROY.leadDrop(pid and "读不到位置" or "没有别人是榜首") end
            return
        end
        if m and m.pid ~= pid then ROY.leadDrop("榜首换人"); m = nil end
        if not m then
            m = { pid = pid }
            if G.nameTagNew and valid(pc) then
                local okT, tag = pcall(G.nameTagNew, pc, false)
                m.tag = okT and tag or nil
                if m.tag and G.nameTagStyle then pcall(G.nameTagStyle, m.tag, 28, COL_RED) end
            end
            LEAD.m = m
            out("庞镇（榜首标记）：%s（%d 分），文字 %s", pidName(pid), best, m.tag and "有" or "没有")
        end
        local moved = not m.x or (m.x - pos.X) ^ 2 + (m.y - pos.Y) ^ 2 > 1000 * 1000
        if moved then
            leadBeamDrop(m)
            if G.spawnFxAt then
                local okF, c = pcall(G.spawnFxAt, p1, FX_LEADER, { X = pos.X, Y = pos.Y, Z = pos.Z }, 1.5)
                m.comp = okF and c or nil
            end
            m.mapAt = tn
            mapMark("leader", { x = pos.X, y = pos.Y, z = pos.Z })
            m.x, m.y = pos.X, pos.Y
        end
        m.z, m.px, m.py = pos.Z, pos.X, pos.Y
        m.dist = math.sqrt((pos.X - l.X) ^ 2 + (pos.Y - l.Y) ^ 2 + (pos.Z - l.Z) ^ 2) / 100.0
        m.dir = dirOf(p1, l, pos.X, pos.Y)
        m.score = best
        if m.tag and G.nameTagSet then
            pcall(G.nameTagSet, m.tag, string.format(T("榜首 · %s · %d 分 · %.0f 米", "LEADER · %s · %d PTS · %.0f M"), pidName(pid), best, m.dist))
        end
    end
    local m = LEAD.m
    if m and m.tag and m.px and G.nameTagPlace and valid(pc) then
        local pos = mp.position and mp.position(m.pid) or nil      -- 文字贴着人走（光柱 10 米才挪一次）
        if pos and pos.X then m.px, m.py, m.z = pos.X, pos.Y, pos.Z end
        pcall(G.nameTagPlace, m.tag, pc, { X = m.px, Y = m.py, Z = m.z + 300.0 })
    end
end
function ROY.leadRows()
    local rows = {}
    if LEAD.meTop and (LEAD.best or 0) > 0 then
        rows[1] = string.format(T("你是榜首 · %d 分（全图可见）", "YOU LEAD · %d PTS (VISIBLE TO ALL)"), LEAD.best)
    elseif LEAD.m and LEAD.m.dist then
        local m = LEAD.m
        rows[1] = string.format(T("榜首 %s · %d 分 · %s %.0f 米", "LEADER %s · %d PTS · %s %.0f M"), pidName(m.pid), m.score or 0, m.dir or "", m.dist)
    end
    return rows
end
-- ---------------------------------------------------------------- 传送点（11-29 用户："地图上加传送点，踩上去传送到另外一个设置的点"）
-- 一对两端 A / B：踩上 A 到 B、踩上 B 到 A。坐标用 F5 记（royale_points.txt 里 kind = "tp"，连着两行是一对），抄进下面的表。
-- 只在庞镇主图、对局中（交手阶段、没出局）生效；两端各一根蓝光柱 + 文字。
-- 靠近后按原版交互键传送。落地后需离开 PORTAL_REARM 半径才重新生效。
-- 表里这些只在庞镇对局里生效（ROY.active()）；F5 当场加的（dev = true）随时生效。
-- 11-29 用户："除了 9，其他的你保存一下，这个需要在开启庞镇玩法的时候开启"：当天 F5 记的第 2–8 对（第 1 对在戏梦山庄、第 9 对放错了，都没收）；
-- 随后"10 也存一下""传送点 11 也存一下""12 不要，13 留着"
ROY.PORTALS = {
    { name = "传送点 2", map = "PBZ_Pangzhen_WP", a = { x = -175977.4, y = 131079.7, z = -6007.7, yaw = -161.9 }, b = { x = -177137.8, y = 130840.1, z = -6179.7, yaw = 4.6 } },
    { name = "传送点 3", map = "PBZ_Pangzhen_WP", a = { x = -172767.9, y = 127299.9, z = -5934.2, yaw = 89.4 }, b = { x = -173367.2, y = 129010.0, z = -6012.0, yaw = -164.9 } },
    { name = "传送点 4", map = "PBZ_Pangzhen_WP", a = { x = -181446.5, y = 113100.0, z = -2823.8, yaw = 18.8 }, b = { x = -180647.7, y = 113324.1, z = -2951.4, yaw = -156.9 } },
    { name = "传送点 5", map = "PBZ_Pangzhen_WP", a = { x = -169223.0, y = 106220.1, z = 53.1, yaw = -76.6 }, b = { x = -168567.6, y = 104133.3, z = 823.0, yaw = 103.9 } },
    { name = "传送点 6", map = "PBZ_Pangzhen_WP", a = { x = -195458.6, y = 127721.7, z = -4201.3, yaw = 101.5 }, b = { x = -196993.1, y = 130222.4, z = -6024.7, yaw = -74.7 } },
    { name = "传送点 7", map = "PBZ_Pangzhen_WP", a = { x = -193172.9, y = 136845.2, z = -5844.3, yaw = -103.9 }, b = { x = -193356.6, y = 136240.3, z = -5846.1, yaw = -17.8 } },
    { name = "传送点 8", map = "PBZ_Pangzhen_WP", a = { x = -191761.9, y = 133155.9, z = -6546.9, yaw = 1.6 }, b = { x = -188871.7, y = 132961.7, z = -6492.3, yaw = 165.5 } },
    { name = "传送点 10", map = "PBZ_Pangzhen_WP", a = { x = -185287.0, y = 116053.2, z = -3836.9, yaw = -175.6 }, b = { x = -186912.8, y = 116228.7, z = -1707.3, yaw = 6.5 } },
    { name = "传送点 11", map = "PBZ_Pangzhen_WP", a = { x = -191279.7, y = 121133.3, z = -3923.5, yaw = 99.6 }, b = { x = -182894.2, y = 124609.1, z = -5544.4, yaw = -158.9 } },
    { name = "传送点 13", map = "PBZ_Pangzhen_WP", a = { x = -187353.3, y = 132900.0, z = -6507.8, yaw = 128.5 }, b = { x = -173302.5, y = 151116.4, z = -9828.7, yaw = -24.1 } },
    -- 11-30 用户："我刚刚加的刷怪点与传送点也都记录一下"：11-30 01:32–01:52 F5 记的 5 对（当时编号 1–5），接着编 14–18
    { name = "传送点 14", map = "PBZ_Pangzhen_WP", a = { x = -159212.9, y = 127463.2, z = -1814.0, yaw = -114.0 }, b = { x = -159389.0, y = 126989.9, z = -1755.9, yaw = 74.8 } },
    { name = "传送点 15", map = "PBZ_Pangzhen_WP", a = { x = -162807.3, y = 133698.1, z = -2032.0, yaw = -21.7 }, b = { x = -166097.4, y = 133325.0, z = -5945.0, yaw = -40.1 } },
    { name = "传送点 16", map = "PBZ_Pangzhen_WP", a = { x = -164400.5, y = 131205.6, z = -1143.8, yaw = 31.6 }, b = { x = -163681.7, y = 132909.4, z = -2261.0, yaw = -118.4 } },
    { name = "传送点 17", map = "PBZ_Pangzhen_WP", a = { x = -158107.5, y = 122707.7, z = -2923.8, yaw = -37.2 }, b = { x = -158806.8, y = 141549.0, z = -7982.3, yaw = 173.7 } },
    { name = "传送点 18", map = "PBZ_Pangzhen_WP", a = { x = -160379.1, y = 124647.5, z = -1401.2, yaw = -113.1 }, b = { x = -165786.4, y = 118477.6, z = -1633.4, yaw = 89.7 } },
    -- 11-30 用户："我刚刚新增了一组传送门，记录一下"：15:44:51 / 15:45:34 F5 记的（当时编号 1）
    { name = "传送点 19", map = "PBZ_Pangzhen_WP", a = { x = -176702.2, y = 108774.1, z = 343.5, yaw = 97.2 }, b = { x = -177246.1, y = 112640.4, z = -2911.7, yaw = -98.2 } },
}
-- 11-29 用户"传送点体积再大一些，还有没有其他备选特效"：半径 1.5 → 3 米、特效 2 倍大；F8 在下面这些特效里轮换（当场换），挑中了改 PORTAL_FX_IDX
ROY.PORTAL_R, ROY.PORTAL_DZ, ROY.PORTAL_REARM, ROY.PORTAL_CD = 300.0, 300.0, 600.0, 1.0
ROY.PORTAL_FX_SCALE = 2.0
ROY.PORTAL_LABELS = false      -- 11-29 用户：传送门名字都隐藏
ROY.PORTAL_FX = {
    { "蓝光柱 301", "/Game/PBZContent/VFX/SceneFX/Common/NS_BlueLightBeam_301.NS_BlueLightBeam_301" },
    { "蓝光柱 302", "/Game/PBZContent/VFX/SceneFX/Common/NS_BlueLightBeam_302.NS_BlueLightBeam_302" },
    { "绿光柱 301", "/Game/PBZContent/VFX/SceneFX/Common/NS_GreenLightBeam_301.NS_GreenLightBeam_301" },
    { "绿光柱 302", "/Game/PBZContent/VFX/SceneFX/Common/NS_GreenLightBeam_302.NS_GreenLightBeam_302" },
    { "紫光柱 301", "/Game/PBZContent/VFX/SceneFX/Common/NS_PurpleLightBeam_301.NS_PurpleLightBeam_301" },
    { "紫光柱 302", "/Game/PBZContent/VFX/SceneFX/Common/NS_PurpleLightBeam_302.NS_PurpleLightBeam_302" },
    { "钟激活", "/Game/PBZContent/VFX/SceneFX/Common/NS_Common_Bell_Activated_001.NS_Common_Bell_Activated_001" },
    { "钟出现", "/Game/PBZContent/VFX/SceneFX/Common/NS_Bell_Showup_001.NS_Bell_Showup_001" },
    { "过场传送门", "/Game/PBZContent/VFX/SceneFX/Sequence/S_FX_Seqs029/NS_Seqs029_Portal_601.NS_Seqs029_Portal_601" },
    { "Boss 雾", "/Game/PBZContent/VFX/SceneFX/Common/NS_Common_BossFog_002.NS_Common_BossFog_002" },
}
ROY.PORTAL_FX_IDX = 9      -- 11-29 用户选 9（过场传送门）；它是一次性特效，PORTAL.step 播完就重放
ROY.PORTAL_FX_RECHECK = 0.5
ROY.PORTAL_VIS_R, ROY.PORTAL_HIDE_R = 6000.0, 8000.0      -- 12-01：60 米内才放传送点特效，走出 80 米收掉
local function portalFx() local f = ROY.PORTAL_FX[ROY.PORTAL_FX_IDX] or ROY.PORTAL_FX[1]; return f[2], f[1] end
local COL_BLUE = { R = 110, G = 180, B = 255, A = 255 }
local PORTAL = { fx = {}, at = -1e9, lastTp = -1e9, hold = nil }
ROY.PORTAL = PORTAL
-- 12-01 卡顿：传送点列表以前每 0.1 秒建两遍；按（地图、是否对局中、开发工具、表长度）缓存
local PORTAL_ENDS = { key = nil, list = nil }
local portalEndsBuild
local function portalEnds()
    local key = tostring(myMap()) .. "|" .. tostring(ROY.active()) .. "|" .. tostring(ROY.DEV_TOOLS) .. "|" .. tostring(ROY.PORTALS) .. "|" .. #ROY.PORTALS
    if PORTAL_ENDS.key ~= key or not PORTAL_ENDS.list then PORTAL_ENDS.key, PORTAL_ENDS.list = key, portalEndsBuild() end
    return PORTAL_ENDS.list
end
function ROY.portalEndsDirty() PORTAL_ENDS.key = nil end
portalEndsBuild = function()
    local list = {}
    for i, p in ipairs(ROY.PORTALS) do
        if type(p) == "table" and type(p.a) == "table" and type(p.b) == "table" and (p.map == nil or p.map == myMap())
            and (p.dev or ROY.active() or ROY.DEV_TOOLS) then      -- 表里的只在庞镇对局里（开发工具开着时随时），F5 当场加的随时
            list[#list + 1] = { key = i .. "a", from = p.a, to = p.b, name = p.name or ("#" .. i), to_key = i .. "b", pair = i }
            list[#list + 1] = { key = i .. "b", from = p.b, to = p.a, name = p.name or ("#" .. i), to_key = i .. "a", pair = i }
        end
    end
    return list
end
-- 一次性特效怎么一直显示（11-29 用户：9 号"播放一下就消失"→"做不到让中间帧循环么"→"都不能显示"）。
-- 试过"指定年龄"循环中间段（SetAgeUpdateMode / SetDesiredAge），7 个时间段全都看不见，撤了。
-- 现在几种显示方式都靠特效正常播放，F12 切换（ROY.nextPortalShow），挑定后改 PORTAL_SHOW_IDX：
--   定格：正常播到第 t 秒就 SetPaused(true) 停在那一帧；叠放：每隔几秒放一个新的，旧的播完自己拆；播完重放：旧做法（会闪）
ROY.PORTAL_SHOWS = {
    { kind = "freeze", t = 0.5, label = { "定格在 0.5 秒", "freeze at 0.5 s" } },
    { kind = "freeze", t = 1.0, label = { "定格在 1.0 秒", "freeze at 1.0 s" } },
    { kind = "freeze", t = 1.5, label = { "定格在 1.5 秒", "freeze at 1.5 s" } },
    { kind = "freeze", t = 2.5, label = { "定格在 2.5 秒", "freeze at 2.5 s" } },
    { kind = "stagger", every = 1.0, label = { "叠放（每 1 秒放一个新的）", "overlap (new one every 1 s)" } },
    { kind = "replay", label = { "播完重放", "replay when finished" } },
}
ROY.PORTAL_SHOW_IDX = 2      -- 11-29 用户：默认档（定格在 1.0 秒）即可
-- 11-29 用户："平面那面要永远面对玩家模型"：每 0.1 秒把两端特效转到朝玩家（只转水平），特效自己的"正面"轴不知道是哪个，
-- 加 PORTAL_FACE_OFFSET 度；F12 每按一下 +90（ROY.nextPortalFace），挑定后改这个默认值
ROY.PORTAL_FACE_OFFSET = 0
-- 11-29 用户："传送门冷却期间，特效要播放到收起来，冷却结束后再播放张开"：传送后这一对进冷却 PORTAL_COOLDOWN 秒，
-- 两端取消定格、播完收起（这期间踩上去不传）；冷却完两端重新从头播（张开）再定格
ROY.PORTAL_COOLDOWN = 5.0      -- 同时还要离开落地那端 PORTAL_REARM（6 米），见 PORTAL.cooling
ROY.PORTAL_STAGGER_MAX = 8
local function portalShow() return ROY.PORTAL_SHOWS[ROY.PORTAL_SHOW_IDX] or ROY.PORTAL_SHOWS[1] end
local function portalSpawnFx(f, e, p1, tn)
    if not G.spawnFxAt then
        if not PORTAL.noFxLogged then PORTAL.noFxLogged = true; out("!! 庞镇生存（传送点）：适配层没有 spawnFxAt，传送点特效放不出来") end
        return nil
    end
    local okF, c, err = pcall(G.spawnFxAt, p1, (portalFx()), { X = e.from.x, Y = e.from.y, Z = e.from.z }, ROY.PORTAL_FX_SCALE)
    if not (okF and c) then out("!! 庞镇生存（传送点）：%s 特效放不出来：%s", e.key, tostring(okF and err or c)); return nil end
    local it = { c = c, born = tn }
    f.comps[#f.comps + 1] = it
    PORTAL.spawned = (PORTAL.spawned or 0) + 1
    f.comp, f.frozen, f.lastSpawn, f.faceYaw = c, false, tn, nil
    -- 11-29 用户："最终定格时间比之前要晚"：0.1 秒一次的检查 + 外层循环节奏会晚 0.1–0.2 秒（日志 1.1 秒）。
    -- 定格模式下从生成到定格这一小段改成每帧看（init.lua 的 ROY.frameRun），到点当帧 SetPaused；停住 / 被换掉 / 进冷却就不再看
    local mode = portalShow()
    it.watch = false
    if mode.kind == "freeze" and ROY.frameRun then
        local gen = ROY.worldGen or 0
        it.watch = ROY.frameRun(function()
            -- 11-30 崩溃：读档换世界后旧世界的特效已经释放，这个每帧小函数还拿着它调 SetPaused → 换了世界 / 正在切存档就停
            if (ROY.worldGen or 0) ~= gen or ROY.loading() then return true end
            if f.comp ~= c or f.frozen or f.closing then return true end
            local age = now() - it.born
            if age < mode.t then return false end
            PORTAL.freeze(f, e, it, age)
            return true
        end) == true
    end
    return c
end
function PORTAL.freeze(f, e, it, age)
    f.frozen = pcall(function() it.c:SetPaused(true) end)
    out("庞镇生存（传送点）：%s 定格在 %.2f 秒%s", e.key, age, f.frozen and "" or "（SetPaused 调不动）")
end
local function portalDropFx(list)
    for _, it in ipairs(list or {}) do if G.destroyComps then pcall(G.destroyComps, { it.c }) end end
end
function PORTAL.showStep(f, e, p1, tn)      -- 按当前显示方式维护这一端的特效
    if f.closing then      -- 冷却中：让它播完收起；冷却完从头重放（张开）
        if PORTAL.cooling(e.pair, tn) then
            if G.fxActive and tn - (f.chk or 0) >= ROY.PORTAL_FX_RECHECK then
                f.chk = tn
                local keep = {}
                for _, it in ipairs(f.comps) do if G.fxActive(it.c) then keep[#keep + 1] = it else portalDropFx({ it }) end end
                f.comps = keep
            end
            return
        end
        f.closing = false
        portalDropFx(f.comps); f.comps = {}
        portalSpawnFx(f, e, p1, tn)
        return
    end
    local mode = portalShow()
    local cur = f.comps[#f.comps]
    if not cur then portalSpawnFx(f, e, p1, tn); return end
    if mode.kind == "freeze" then
        -- 没有每帧回调时的兜底（0.1 秒精度）；有每帧回调但过了 0.5 秒还没定住（对局里每帧循环没跑到）也兜底（11-29：对局里传送门没出来）
        if not f.frozen and (not cur.watch or tn - cur.born >= mode.t + 0.5) and tn - cur.born >= mode.t then
            PORTAL.freeze(f, e, cur, tn - cur.born)
        elseif f.frozen and tn - (f.chk or 0) >= ROY.PORTAL_FX_RECHECK and not valid(cur.c) then      -- 定住的特效没了（流式卸载 / 换图）：重放
            f.chk = tn
            f.comps, f.frozen = {}, false
            portalSpawnFx(f, e, p1, tn)
        elseif not f.frozen and G.fxActive and not G.fxActive(cur.c) then      -- 还没到定格时间就播完了：重放
            portalDropFx({ cur }); f.comps = {}
            portalSpawnFx(f, e, p1, tn)
        end
    elseif mode.kind == "stagger" then
        if tn - (f.lastSpawn or 0) >= mode.every and #f.comps < ROY.PORTAL_STAGGER_MAX then portalSpawnFx(f, e, p1, tn) end
        if G.fxActive and tn - (f.chk or 0) >= ROY.PORTAL_FX_RECHECK then
            f.chk = tn
            local keep = {}
            for _, it in ipairs(f.comps) do
                if G.fxActive(it.c) then keep[#keep + 1] = it else portalDropFx({ it }) end
            end
            f.comps = keep
        end
    else      -- replay
        if G.fxActive and tn - (f.chk or 0) >= ROY.PORTAL_FX_RECHECK then
            f.chk = tn
            if not G.fxActive(cur.c) then portalDropFx(f.comps); f.comps = {}; portalSpawnFx(f, e, p1, tn) end
        end
    end
end
function PORTAL.clear(why)      -- 结束：撤光柱 / 文字；换图（why = nil）时只清记录，东西随旧世界没了
    for _, f in pairs(PORTAL.fx) do
        if why then
            portalDropFx(f.comps)
            if f.tag and G.nameTagRemove then pcall(G.nameTagRemove, f.tag) end
        end
    end
    PORTAL.fx, PORTAL.hold, PORTAL.cool, PORTAL.input = {}, nil, {}, nil
    if why then PORTAL.roundLogged = false end
end
PORTAL.cool = {}      -- 第 N 对 → 冷却到几时
-- 11-29 用户："重新生成传送的条件应该是同时满足 5 秒 + 6 米"：这一对 5 秒没过，或者人还没离开刚落地那端 6 米，都算冷却中
-- （两端都不传、特效不重新张开）
function PORTAL.cooling(pair, tn)
    return tn < (PORTAL.cool[pair] or 0) or (PORTAL.hold ~= nil and PORTAL.hold.pair == pair)
end
function PORTAL.startCool(pair, tn)
    PORTAL.cool[pair] = tn + ROY.PORTAL_COOLDOWN
    for _, k in ipairs({ pair .. "a", pair .. "b" }) do
        local f = PORTAL.fx[k]
        if f then
            f.closing = true
            for _, it in ipairs(f.comps or {}) do pcall(function() it.c:SetPaused(false) end) end
        end
    end
end
function PORTAL.face(f, e, l)      -- 把这一端的特效转到朝玩家
    if not (G.rotateComps and f.comps and #f.comps > 0) then return end
    local yaw = math.deg(math.atan(l.Y - e.from.y, l.X - e.from.x)) + ROY.PORTAL_FACE_OFFSET
    if f.faceYaw and math.abs(((yaw - f.faceYaw) + 180) % 360 - 180) < 1.0 then return end
    local list = {}
    for _, it in ipairs(f.comps) do list[#list + 1] = it.c end
    if pcall(G.rotateComps, list, { Pitch = 0.0, Yaw = yaw }) then f.faceYaw = yaw end
end
function ROY.nextPortalFace()      -- F12：特效朝向偏移 +90 度（找"正面"是哪个轴）
    ROY.PORTAL_FACE_OFFSET = (ROY.PORTAL_FACE_OFFSET + 90) % 360
    for _, f in pairs(PORTAL.fx) do f.faceYaw = nil end
    out("庞镇生存（传送点）：特效朝向偏移换成 %d 度", ROY.PORTAL_FACE_OFFSET)
    if ctx.notice then ctx.notice(T("传送特效朝向", "Portal FX facing"), string.format(T("偏移 %d 度", "offset %d deg"), ROY.PORTAL_FACE_OFFSET), 2.0) end
    return ROY.PORTAL_FACE_OFFSET
end
function ROY.nextPortalShow()      -- F12：换显示方式，已有的特效当场重放
    ROY.PORTAL_SHOW_IDX = ROY.PORTAL_SHOW_IDX % #ROY.PORTAL_SHOWS + 1
    local hold = PORTAL.hold
    PORTAL.clear("换显示方式")
    PORTAL.hold = hold
    local m = portalShow()
    out("庞镇生存（传送点）：显示方式换成 %d / %d「%s」", ROY.PORTAL_SHOW_IDX, #ROY.PORTAL_SHOWS, m.label[1])
    if ctx.notice then ctx.notice(string.format(T("传送特效显示 %d / %d", "Portal FX mode %d / %d"), ROY.PORTAL_SHOW_IDX, #ROY.PORTAL_SHOWS), T(m.label[1], m.label[2]), 2.5) end
    return ROY.PORTAL_SHOW_IDX
end
function PORTAL.visualStep(tn, p1, l, pc, ends)
    if tn - PORTAL.at < 0.1 then return end
    PORTAL.at = tn
    if ROY.active() and not PORTAL.roundLogged then      -- 11-29：对局里传送门没出来，每局记一次
        PORTAL.roundLogged = true
        local tbl = 0
        for _, p in ipairs(ROY.PORTALS) do if not p.dev then tbl = tbl + 1 end end
        out("庞镇生存（传送点）：这局表里 %d 对，这张图（%s）生效 %d 个端点", tbl, tostring(myMap()), #ends)
    end
    for _, e in ipairs(ends) do
        local f = PORTAL.fx[e.key]
        -- 12-01 卡顿：以前全图的传送点特效一直在、人一动每个都转一次。现在 VIS_R 内才放特效 / 转向，走出 HIDE_R 收掉（进冷却的那对照旧管）
        local d2 = (l.X - e.from.x) ^ 2 + (l.Y - e.from.y) ^ 2
        local far = d2 > ROY.PORTAL_VIS_R ^ 2
        if f and not f.closing and d2 > ROY.PORTAL_HIDE_R ^ 2 then
            portalDropFx(f.comps)
            if f.tag and G.nameTagRemove then pcall(G.nameTagRemove, f.tag) end
            PORTAL.fx[e.key], f = nil, nil
            PORTAL.culled = (PORTAL.culled or 0) + 1
        end
        if far and not f then goto continue end
        if not f then
            f = { comps = {} }
            PORTAL.fx[e.key] = f
            portalSpawnFx(f, e, p1, tn)
            if ROY.PORTAL_LABELS and G.nameTagNew and valid(pc) then      -- 11-29 用户："所有传送门的名字不用显示，都隐藏即可"
                local okT, tag = pcall(G.nameTagNew, pc, false)
                f.tag = okT and tag or nil
                if f.tag and G.nameTagStyle then pcall(G.nameTagStyle, f.tag, 24, COL_BLUE) end
                if f.tag and G.nameTagSet then pcall(G.nameTagSet, f.tag, T("传送点 · ", "PORTAL · ") .. e.name) end
            end
        end
        PORTAL.showStep(f, e, p1, tn)
        PORTAL.face(f, e, l)
        if f.tag and G.nameTagPlace and valid(pc) then
            pcall(G.nameTagPlace, f.tag, pc, { X = e.from.x, Y = e.from.y, Z = e.from.z + 250.0 })
        end
        ::continue::
    end
end

function PORTAL.interact(e, p1, pc, tn)
    local input = PORTAL.input
    if not input or input.target ~= e then
        input = { target = e, refreshAt = -1e9 }
        PORTAL.input = input
    end
    if tn >= input.refreshAt then
        input.refreshAt = tn + 1.0
        input.keys, input.defaults = G.interactKeys()
    end
    local down
    if input.keys then down = G.interactDown(pc, input.keys) end
    local pressed = input.down == false and down == true
    input.down = down
    if down == nil then return end
    if not input.prompted and not ROY.dead and not ROY.uiBusy() and ctx.notice then
        input.prompted = true
        local hint = input.defaults and T("按 E / 手柄 B 传送", "PRESS E / GAMEPAD B TO TELEPORT")
            or T("按交互键传送", "PRESS INTERACT TO TELEPORT")
        ctx.notice(T("传送门", "PORTAL"), hint, 2.0)
    end
    if not pressed or ROY.dead or ROY.uiBusy() then return end
    local r = rule()
    local hitAge = tn - (r.lastHitAt or -1e9)
    local recentPvpHit = (r.lastHitBy or 0) > 0 and hitAge >= 0 and hitAge < 3.0
    if recentPvpHit or G.canPortalInteract(p1) ~= true then
        if ctx.notice then ctx.notice(T("传送已锁定", "PORTAL LOCKED"), T("脱战后重新按交互键", "PRESS INTERACT AGAIN AFTER COMBAT"), 2.0) end
        return
    end
    local d = e.to
    local ok, placed = false, nil
    if mp.placeSelf then ok, placed = pcall(mp.placeSelf, d.x, d.y, d.z + 80.0, d.yaw or 0.0, d.x, d.y, d.z + 200.0) end
    PORTAL.lastTp = tn
    if ok and placed ~= false then
        PORTAL.hold = { key = e.to_key, x = d.x, y = d.y, pair = e.pair }
        PORTAL.startCool(e.pair, tn)
        out("庞镇生存（传送点）：%s「%s」→ %s（%.0f, %.0f, %.0f），冷却 %.0f 秒", e.key, e.name, e.to_key, d.x, d.y, d.z, ROY.PORTAL_COOLDOWN)
        if ctx.notice then ctx.notice(T("传送", "TELEPORT"), T(e.name, (tostring(e.name):gsub("传送点", "PORTAL"))), 1.5) end
    else
        out("!! 庞镇生存（传送点）：%s → %s 摆不过去（%s）", e.key, e.to_key, tostring(placed))
    end
end

-- 够得着、能用的传送门里最近的一个：e, 水平距离平方（石碑那边也问，见 CORPSE.step）
function PORTAL.nearest(l, tn, ends)
    local nearest, distance, flat
    if l and tn - PORTAL.lastTp >= ROY.PORTAL_CD then
        for _, e in ipairs(ends or portalEnds()) do
            local s = e.from
            local d2 = (l.X - s.x) ^ 2 + (l.Y - s.y) ^ 2
            local dz = l.Z - s.z
            local d3 = d2 + dz ^ 2
            if d2 <= ROY.PORTAL_R ^ 2 and math.abs(dz) <= ROY.PORTAL_DZ
                and (not distance or d3 < distance) and not PORTAL.cooling(e.pair, tn) then
                nearest, distance, flat = e, d3, d2
            end
        end
    end
    return nearest, flat
end
ROY.portalNear = PORTAL.nearest

function PORTAL.step(tn)
    if ROY.loading() then PORTAL.input = nil; return end
    -- 11-30 诊断：PORTAL.at = 1795970540（日历时间）、now = 751——主菜单 / 加载时 now() 退回 os.time()，开发预览循环那时记下了大数，
    -- 进游戏后时钟"倒退"，tn - PORTAL.at 永远是负的 → 对局里传送门一次都没生成。时钟倒退就把时间记录清掉
    if tn < (PORTAL.at or 0) - 1.0 then
        out("庞镇生存（传送点）：时钟倒退（上次 %.1f，现在 %.1f），时间记录清零", PORTAL.at, tn)
        PORTAL.at, PORTAL.lastTp, PORTAL.cool, PORTAL.hold = -1e9, -1e9, {}, nil
        PORTAL.input = nil
        for _, f in pairs(PORTAL.fx) do
            for _, it in ipairs(f.comps or {}) do it.born = tn end
            f.chk, f.lastSpawn = nil, tn
        end
    end
    if #ROY.PORTALS == 0 then PORTAL.input = nil; return end
    local p1, l = ROY.here()
    if not l then PORTAL.input = nil; return end
    local pc = G.getP1PC and G.getP1PC() or nil
    local ends = portalEnds()
    PORTAL.visualStep(tn, p1, l, pc, ends)
    -- 刚落地的那一端：离开 REARM 半径才重新生效
    if PORTAL.hold then
        local h = PORTAL.hold
        if (l.X - h.x) ^ 2 + (l.Y - h.y) ^ 2 > ROY.PORTAL_REARM ^ 2 then PORTAL.hold = nil end
    end
    local nearest, flat
    if valid(pc) then nearest, flat = PORTAL.nearest(l, tn, ends) end
    -- 12-22 11:09 实测：石碑在传送门里时，一次 E 又拾取又传走 → 只归近的那个，一样近归石碑（拾完要松开再按才传送）
    if nearest and ROY.CORPSE and ROY.CORPSE.enabled() then
        local key, gd = ROY.CORPSE.nearest(l, tn)
        if key and gd <= flat then nearest = nil end
    end
    if nearest then PORTAL.interact(nearest, p1, pc, tn) else PORTAL.input = nil end
end

-- ---------------------------------------------------------------- 边界（软空气墙，11-29 用户："增加空气墙，限制玩家的移动范围"）
-- 边界是一个多边形（只看水平 X / Y）：F6 按顺序记顶点（royale_points.txt 里 kind = "wall"），抄进下面的表。
-- 对局中走出边界：马上提示，出界超过 BOUND_GRACE 秒或超出 BOUND_HARD 厘米就摆回最后一次在界内的位置。
-- 不生成实体墙；每个顶点 + 长边上每隔 BOUND_FX_STEP 一根橙光柱，标出边在哪（最多 BOUND_FX_MAX 根）。
-- 只在庞镇主图、对局交手阶段、没出局时生效；检查挂在已有对局 tick 里（0.1 秒一次）。
ROY.BOUNDARY = {
    -- { x = 0, y = 0 }, { x = 1000, y = 0 }, { x = 1000, y = 1000 },   -- 至少 3 个点，按走一圈的顺序
}
ROY.BOUND_GRACE, ROY.BOUND_HARD, ROY.BOUND_FX_STEP, ROY.BOUND_FX_MAX = 1.0, 500.0, 1500.0, 80
local FX_BOUND = "/Game/PBZContent/VFX/SceneFX/Common/NS_OrangeLightBeam_301.NS_OrangeLightBeam_301"
local BOUND = { fx = nil, at = -1e9, inside = nil, outAt = nil, warnAt = -1e9 }
ROY.BOUND = BOUND
function BOUND.contains(x, y, poly)      -- 射线法：点在多边形里
    poly = poly or ROY.BOUNDARY
    local n, c = #poly, false
    local j = n
    for i = 1, n do
        local a, b = poly[i], poly[j]
        if ((a.y > y) ~= (b.y > y)) and (x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) then c = not c end
        j = i
    end
    return c
end
function BOUND.distOut(x, y, poly)        -- 到边界最近的距离（厘米）
    poly = poly or ROY.BOUNDARY
    local best
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        local dx, dy = b.x - a.x, b.y - a.y
        local len2 = dx * dx + dy * dy
        local t = len2 > 0 and math.max(0, math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / len2)) or 0
        local d = math.sqrt((x - a.x - t * dx) ^ 2 + (y - a.y - t * dy) ^ 2)
        if not best or d < best then best = d end
    end
    return best or 0
end
function BOUND.fxPoints(poly)              -- 光柱点：顶点 + 长边上等距补点
    poly = poly or ROY.BOUNDARY
    local pts = {}
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        local k = math.max(1, math.floor(len / ROY.BOUND_FX_STEP + 0.5))
        for s = 0, k - 1 do
            if #pts >= ROY.BOUND_FX_MAX then return pts end
            local t = s / k
            pts[#pts + 1] = { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = (a.z and b.z) and (a.z + (b.z - a.z) * t) or nil }
        end
    end
    return pts
end
function BOUND.clear(why)
    if why and BOUND.fx then
        for _, c in ipairs(BOUND.fx) do if G.destroyComps then pcall(G.destroyComps, { c }) end end
    end
    BOUND.fx, BOUND.inside, BOUND.outAt = nil, nil, nil
end
function BOUND.step(tn)
    if ROY.loading() then return end
    if tn < (BOUND.at or 0) - 1.0 then BOUND.at = -1e9 end      -- 同 PORTAL.step：时钟倒退
    if #ROY.BOUNDARY < 3 or tn - BOUND.at < 0.1 then return end
    if ROY.BOUNDARY.map and ROY.BOUNDARY.map ~= myMap() then return end      -- F6 当场记的边界带地图名，别的图不管
    BOUND.at = tn
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    if not l then return end
    if not BOUND.fx then
        BOUND.fx = {}
        if G.spawnFxAt then
            local fail = 0
            for _, p in ipairs(BOUND.fxPoints()) do
                local okF, c = pcall(G.spawnFxAt, p1, FX_BOUND, { X = p.x, Y = p.y, Z = p.z or l.Z }, 1.0)
                if okF and c then BOUND.fx[#BOUND.fx + 1] = c else fail = fail + 1 end
            end
            out("庞镇生存（边界）：%d 个顶点，光柱 %d 根%s", #ROY.BOUNDARY, #BOUND.fx, fail > 0 and ("，放不出 " .. fail .. " 根") or "")
        end
    end
    if BOUND.contains(l.X, l.Y) then
        BOUND.inside = { x = l.X, y = l.Y, z = l.Z, yaw = 0 }
        pcall(function() BOUND.inside.yaw = tonumber(p1:K2_GetActorRotation().Yaw) or 0 end)
        BOUND.outAt = nil
        return
    end
    BOUND.outAt = BOUND.outAt or tn
    local d = BOUND.distOut(l.X, l.Y)
    if tn - BOUND.warnAt >= 2.0 and ctx.notice then
        BOUND.warnAt = tn
        ctx.notice(T("超出范围", "OUT OF BOUNDS"), T("回到光柱围起来的区域里", "go back inside the beams"), 1.5)
    end
    if tn - BOUND.outAt < ROY.BOUND_GRACE and d < ROY.BOUND_HARD then return end
    local back = BOUND.inside
    if not back then      -- 一开始就在界外（没在界内待过）：摆到最近的顶点
        local best
        for _, p in ipairs(ROY.BOUNDARY) do
            local dd = (p.x - l.X) ^ 2 + (p.y - l.Y) ^ 2
            if not best or dd < best[1] then best = { dd, p } end
        end
        back = { x = best[2].x, y = best[2].y, z = best[2].z or l.Z, yaw = 0 }
    end
    local ok, placed = false, nil
    if mp.placeSelf then ok, placed = pcall(mp.placeSelf, back.x, back.y, back.z + 50.0, back.yaw or 0.0, back.x, back.y, back.z + 200.0) end
    out("庞镇生存（边界）：出界 %.0f 米、%.1f 秒 → 拉回（%.0f, %.0f, %.0f）%s", d / 100.0, tn - BOUND.outAt,
        back.x, back.y, back.z, (ok and placed ~= false) and "" or "，摆不过去")
    BOUND.outAt = (ok and placed ~= false) and nil or tn
end

-- ---------------------------------------------------------------- 实体空气墙：雾墙（11-29 用户："BP_FogDoorTotalBlock 有效，宽度有点小……设置两个坐标，他们之间生成雾墙"）
-- 一段墙 = A、B 两个点，墙从 A 铺到 B（引擎 E.spawnFogWall：沿门自带的样条线拉长、转向）。
-- F7 按两下一段（royale_points.txt 里 kind = "fog"，B 端那下多写一行能抄进下面的表）；表里的墙在对局交手时生成、结束拆掉。
-- 11-29 用户："空气墙……都存一下"：当天 F7 记的第 1–3 段（第 4 段原地按两下、长 0，已删，没收）
ROY.FOG_WALLS = {
    { map = "PBZ_Pangzhen_WP", a = { x = -171884.4, y = 95347.5, z = 2372.6 }, b = { x = -171279.9, y = 95192.7, z = 2400.0 } },
    { map = "PBZ_Pangzhen_WP", a = { x = -165139.1, y = 94793.0, z = 1020.4 }, b = { x = -164707.0, y = 94265.0, z = 974.2 } },
    { map = "PBZ_Pangzhen_WP", a = { x = -202341.6, y = 134381.3, z = -5993.0 }, b = { x = -202653.3, y = 135293.5, z = -6027.8 } },
    -- 11-30 01:28 F7 记的一段
    { map = "PBZ_Pangzhen_WP", a = { x = -161780.7, y = 97349.8, z = 1236.9 }, b = { x = -161045.3, y = 97912.8, z = 1236.9 } },
}
local FOGW = { live = nil, map = nil }      -- live：表里这些墙生成出来的 actor（nil = 还没生成）
ROY.FOGW = FOGW
-- 11-29 实测（用户："位置对了，但是雾气特效太淡了"）：门自带的雾是按一道门一团做的，原来门长 1 米，拉到 6–12 米就稀了。
-- 改成把一段墙拆成每段不超过 FOGWALL_SEG 的短墙首尾相接，每段叠 FOGWALL_LAYERS 层（碰撞连着、雾按段算）。
ROY.FOGWALL_SEG, ROY.FOGWALL_LAYERS = 250.0, 2
function FOGW.spawn(a, b, why)      -- 返回这段墙生成出来的 actor 列表（可能为空）
    local s = ensureServices and ensureServices()
    local eng = s and s.engine
    local mk = eng and (eng.spawnFogWall2 or eng.spawnFogWall)
    if not mk then out("!! 庞镇生存（雾墙）：引擎适配没有 spawnFogWall"); return {} end
    local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    local k = math.max(1, math.ceil(len / ROY.FOGWALL_SEG))
    local list, first = {}, nil
    for i = 1, k do
        local t0, t1 = (i - 1) / k, i / k
        local p0 = { x = a.x + (b.x - a.x) * t0, y = a.y + (b.y - a.y) * t0, z = a.z + (b.z - a.z) * t0 }
        local p1 = { x = a.x + (b.x - a.x) * t1, y = a.y + (b.y - a.y) * t1, z = a.z + (b.z - a.z) * t1 }
        for _ = 1, ROY.FOGWALL_LAYERS do
            local actor, notes = mk(p0, p1)
            if actor then list[#list + 1] = actor end
            if not first then first = table.concat(notes or {}, "；") end
        end
    end
    out("庞镇生存（雾墙）：%s（%.0f, %.0f）→（%.0f, %.0f）长 %.0f 厘米，拆成 %d 小段 × %d 层，生成 %d 个；第一小段：%s",
        why or "", a.x, a.y, b.x, b.y, len, k, ROY.FOGWALL_LAYERS, #list, tostring(first))
    return list
end
function FOGW.destroy(list)
    local s = BOX__.services
    for _, actor in ipairs(list or {}) do
        if s and s.engine and s.engine.destroyActor then pcall(s.engine.destroyActor, actor) end
    end
end
function FOGW.step(tn)
    if FOGW.live or #ROY.FOG_WALLS == 0 then return end
    FOGW.live = {}
    for i, w in ipairs(ROY.FOG_WALLS) do
        if type(w) == "table" and w.a and w.b and (w.map == nil or w.map == myMap()) then
            for _, actor in ipairs(FOGW.spawn(w.a, w.b, "第 " .. i .. " 段")) do FOGW.live[#FOGW.live + 1] = actor end
        end
    end
end
function FOGW.clear(why)      -- why = nil：换图，墙随旧世界没了，只清记录
    if why then FOGW.destroy(FOGW.live) end
    FOGW.live = nil
end

-- 雾门只在 Boss 开战那一下拉起（11-24 12:34 实测：开局清一次 33 个组脚本后，兜底一次都没触发）→ 不定时扫，
-- 只在换图后（关卡新加载的组脚本）和每次请求刷 Boss 时（ROY.fogDirty）各做一次
function ROY.fogMark() WORLD.fogDirty = true end
-- 11-30 晚用户："跟铃铛交互的剧情还是没清理掉，直接改成铃铛不能交互吧"——对局中钟的交互整个关掉（天赋 / 强化改去幻鬼那里），
-- 钟旁边的剧情流程也一起关
-- 11-30 晚再后来用户"铃铛再打开"：钟能点（天赋 / 强化）。钟旁的两个任务剧情流程（酒馆钟 / 左殇书房）照样关掉，
-- 以前"关剧情后钟点不了"实际是这个钟锁造成的，不是钟旁流程（HIDE.KEEP_BELL_FLOWS 默认 false）
ROY.BELL_LOCK = false
local function worldStep(tn)
    local eng = BOX__.services and BOX__.services.engine
    if not eng or not ROY.settled(tn) then return end      -- 换图后等关卡里的组脚本加载出来
    -- 12-01：拆成两半。① 每 5 秒：禁地图传送区域跟着人走 + 已知宝箱看开了没 / 走远关回（不全图扫）；
    -- ② 地图块数变了（见 STREAM）/ 兜底 30 秒：全图补扫新加载的钟和宝箱
    if eng.bellLock and (tn - (WORLD.zoneAt or -1e9) >= 5.0 or tn < (WORLD.zoneAt or 0)) and heavyOk("zone") then      -- 12-03 也走一帧一项
        WORLD.zoneAt = tn
        if eng.tpZone then      -- 禁地图传送区域跟着玩家（实验）
            local _, l = ROY.here()
            local okZ, msg = pcall(eng.tpZone, true, l)
            if not okZ then out("!! 庞镇生存（禁止地图传送）：%s", tostring(msg))
            elseif msg then out("庞镇生存（禁止地图传送）：%s", msg) end
        end
        if CHEST and not streamDue(WORLD.bellAt, WORLD.bellGen, tn, 5.0) then      -- 这一拍下面会全图扫的话就不单看已知的
            local okC1, errC1 = pcall(CHEST.scan, "检查", true)
            if not okC1 then out("!! 庞镇生存（宝箱）：%s", tostring(errC1)) end
        end
    end
    if eng.bellLock and streamDue(WORLD.bellAt, WORLD.bellGen, tn, 5.0) and heavyOk("bell") then      -- 钟随走动流式加载（12-01：地图块数变了才扫，和别的全图扫描错开帧）
        WORLD.bellAt, WORLD.bellGen = tn, STREAM.gen
        -- 11-30 16:2x 用户截图："换了个铃铛，穿行又出来了"——禁传送只在换图时对已加载的钟设过一次（16:23:45 关了 5 个），
        -- 走动中流式加载出来的钟 bDisableTeleport 还是 false。同一个 5 秒补扫里再调一次（已处理的钟会跳过），关了新钟才记日志
        if eng.teleportBlock and WORLD.tpMap ~= nil then
            local okT, msgT = pcall(eng.teleportBlock, true, eng.bellIds or {})
            if not okT then out("!! 庞镇生存（禁止传送）：补扫出错 %s", tostring(msgT))
            elseif type(msgT) == "string" and not msgT:find("已加载的钟关了 0 个", 1, true) then
                out("庞镇生存（禁止传送）：补扫新加载的钟：%s", msgT)
            end
        end
        -- 11-30 用户：开打后铃铛点不开了（天赋、强化都要能用）。传送已经由 teleportBlock 拦住（钟上显示"离开里武林"），
        -- 不再把钟的交互整个关掉；ROY.BELL_LOCK = true 恢复旧行为
        if ROY.BELL_LOCK then
            local ok, n, err = pcall(eng.bellLock, true)
            if not ok then out("!! 庞镇生存（禁止敲钟）：%s", tostring(n))
            elseif (n or 0) > 0 or err then out("庞镇生存（禁止敲钟）：关掉 %d 个钟的交互%s", n or 0, err and ("；!! " .. err) or "") end
        end
        if CHEST then      -- 宝箱也随走动流式加载：补扫新的 + 看开了没 / 走远关回
            local okC2, errC = pcall(CHEST.scan, "检查")
            if not okC2 then out("!! 庞镇生存（宝箱）：%s", tostring(errC)) end
        end
    end
    local key = ROY.loadAt or 0
    if WORLD.fogKey == key and not WORLD.fogDirty then return end
    WORLD.fogKey, WORLD.fogDirty, WORLD.at = key, false, tn
    if eng.fogWalls then
        local ok, found = pcall(eng.fogWalls, true)
        if ok and type(found) == "table" and #found > 0 then
            WORLD.fogN = WORLD.fogN + #found
            out("庞镇生存（空气墙）：%s", table.concat(found, "；"))
        elseif not ok then out("!! 庞镇生存（空气墙）：%s", tostring(found)) end
    end
    if eng.teleportBlock and WORLD.tpMap ~= (ROY.loadAt or 0) then
        WORLD.tpMap = ROY.loadAt or 0
        local ok, msg = pcall(eng.teleportBlock, true, eng.bellIds or {})
        out("庞镇生存（禁止传送）：%s", ok and tostring(msg) or ("!! " .. tostring(msg)))
    end
end
function ROY.worldRestore(why)
    local eng = BOX__.services and BOX__.services.engine
    for stage in pairs(MARK.list) do markDrop(stage) end
    if not eng then return end
    if eng.fogWalls then
        local ok, back = pcall(eng.fogWalls, false)
        if ok and type(back) == "table" and #back > 0 then out("庞镇生存（空气墙）：%s（%s）", table.concat(back, "；"), tostring(why)) end
    end
    if eng.tpZone then
        local ok, msg = pcall(eng.tpZone, false)
        if ok and msg then out("庞镇生存（禁止地图传送）：%s（%s）", msg, tostring(why)) end
    end
    if eng.mapMark then for stage in pairs(MARK.mapped or {}) do pcall(eng.mapMark, "royale_" .. stage, nil) end end
    if CHEST then
        local okC2, errC = pcall(CHEST.restore, why or "结束")
        if not okC2 then out("!! 庞镇生存（宝箱）：还原出错 %s", tostring(errC)) end
    end
    MARK.mapped = {}
    if eng.bellLock then
        local ok, n = pcall(eng.bellLock, false)
        if ok and (n or 0) > 0 then out("庞镇生存（禁止敲钟）：开回 %d 个钟的交互（%s）", n, tostring(why)) end
    end
    if eng.teleportBlock and WORLD.tpMap ~= nil then
        local ok, msg = pcall(eng.teleportBlock, false)
        out("庞镇生存（禁止传送）：%s（%s）", ok and tostring(msg) or ("!! " .. tostring(msg)), tostring(why))
    end
    WORLD.tpMap, WORLD.at, WORLD.fogKey, WORLD.fogDirty, WORLD.bellAt = nil, -1e9, nil, false, nil
end
local worldRestore = ROY.worldRestore

-- 全房间统一按时间刷 Boss。11-30 起不靠房主（用户："p2p 传播，是否可以剥离房主？"；场地照旧离玩家近）：
-- 谁的时钟到了谁排；按 pid 从小到大每人晚 BOSS_STAGGER 秒，别人已经排了（收到 M_BOSS）就不排；同时排了由 mobsync 按排的人 pid 小的为准
ROY.BOSS_STAGGER = 2.0
local function bossTaken(stage)
    local okS, st = pcall(function() return BOX__.services and BOX__.services.boss and BOX__.services.boss.state(nil, stage) end)
    if not okS then return false end
    if not st then return false end
    if st.recId then
        for _, b in ipairs(ROY.bossList()) do
            if b.id == st.recId and not ROY.spawned[b.spawner] then ROY.spawned[b.spawner] = { kind = stage, boss = b } end
        end
    end
    return true
end
local function bossRank()
    local me, ids = myPid(), participantIds() or {}
    local list = {}
    for _, p in ipairs(ids) do list[#list + 1] = p end
    table.sort(list)
    for i, p in ipairs(list) do if p == me then return i - 1 end end
    return #list
end
-- 12-01 卡顿（用户："死亡后传送到新铃铛之后经常卡 1-2 秒"）：别的图的 Boss 第一次生成要同步读蓝图几秒。
-- 开局（到了庞镇主图、难度定了）按种子定好每一波挑战 Boss 和湮灭 Boss——各台算出来一样，谁的时钟先到谁排都是同一个——
-- 交给 mobsync 先各生成一只藏进实例池（ROY.requestedBosses 写好，spawnChallenge / spawnFinal 直接用）
-- 12-01 卡顿复查（22:32 那局）：以前开打那一下就排预载，可那时还在真实存档的旧世界里，接着切庞镇存档、传送去出生点
-- 换了两次世界，预载拖到计时开始后才在交手里做（彭猛一只 8.9 秒）。现在要到了出生点（ROY.arrived，已在庞镇存档里）才排，
-- 出生点那 10 秒"N 秒后开始"里就开始读；倒下复活等换了世界（实例池随旧世界没了）再把这局还没打掉的 Boss 重新排一遍
function ROY.planReady(tn)
    if rule().st ~= "fight" or not ROY.arrived then return false end
    if ROY.loading() or (SAVE and ROY.SAVE_REQUIRED and not SAVE.inRoyale()) then return false end
    if not (haveTiers() and ROY.tier()) then return false end
    return ROY.settled(tn) and myMap() == DATA.WORLD
end
-- 12-03 用户"复活传送到酒馆最开始 30 多帧"→ 试过延后到离开落地点再读（59e8417e，"可能在战斗中卡一下"）、
-- 落地每 2 秒一只（6992db7c，"最卡的彭猛排在后面，反而影响体验"）→ 现在：落地就一口气读（同开局，0.3 秒一只），
-- 按记下的耗时最慢的先读（ROY.sortByLoad），趁复活无敌、还没动的那几秒读完
-- Boss 读一次要多久：开局 / 复活预载和对局中新生成（不是从池里拿的）都记下来，存 net/royale_bossload.txt（和 mp.txt 同目录，
-- 一行"类路径=毫秒"，留最大的），下次开局 / 复活按它排序；没记过的按 BOSSLOAD_UNKNOWN 算（排在已知很慢的后面、已知很快的前面）
ROY.BOSSLOAD_FILE = (ctx and ctx.mpFile and (ctx.mpFile:gsub("mp%.txt$", "royale_bossload.txt"))) or nil
ROY.BOSSLOAD_UNKNOWN = 1000
local function bossLoadKey(rec) return rec and tostring(rec.path or rec.class_path or rec.cls or rec.id or "") or "" end
function ROY.bossLoadTable()
    if ROY.bossLoad then return ROY.bossLoad end
    ROY.bossLoad = {}
    if ROY.BOSSLOAD_FILE then
        local okF, f = pcall(io.open, ROY.BOSSLOAD_FILE, "r")
        if okF and f then
            for ln in f:lines() do
                local k, v = ln:match("^%s*(.-)%s*=%s*([%d%.]+)%s*$")
                if k and k ~= "" then ROY.bossLoad[k] = tonumber(v) end
            end
            f:close()
        end
    end
    return ROY.bossLoad
end
function ROY.noteBossLoad(rec, ms)
    ms = tonumber(ms)
    local k = bossLoadKey(rec)
    if not ms or k == "" then return end
    local t = ROY.bossLoadTable()
    local old = t[k]
    if old and old >= ms then return end
    t[k] = math.floor(ms + 0.5)
    if (old or 0) < 1000 and ms >= 1000 then
        out("庞镇生存（Boss 预载）：%s 读一次 %.0f ms，记下了，以后开局 / 复活先读它", tostring(rec.name or rec.id or k), ms)
    end
    if ROY.BOSSLOAD_FILE then
        local keys = {}
        for key in pairs(t) do keys[#keys + 1] = key end
        table.sort(keys)
        local okF, f = pcall(io.open, ROY.BOSSLOAD_FILE, "w")
        if okF and f then
            for _, key in ipairs(keys) do f:write(key, "=", tostring(t[key]), "\n") end
            f:close()
        end
    end
end
function ROY.bossLoadOf(rec) return ROY.bossLoadTable()[bossLoadKey(rec)] end
-- 最慢的先读；一样的保持原顺序
function ROY.sortByLoad(recs)
    local idx = {}
    for i, r in ipairs(recs) do idx[r] = idx[r] or i end
    table.sort(recs, function(a, b)
        local la, lb = ROY.bossLoadOf(a) or ROY.BOSSLOAD_UNKNOWN, ROY.bossLoadOf(b) or ROY.BOSSLOAD_UNKNOWN
        if la ~= lb then return la > lb end
        return idx[a] < idx[b]
    end)
    return recs
end
local function loadOrderText(recs)
    local t = {}
    for _, r in ipairs(recs) do
        local ms = ROY.bossLoadOf(r)
        t[#t + 1] = tostring(r.name or r.id) .. (ms and string.format("（%d）", ms) or "（没记过）")
    end
    return table.concat(t, "、")
end
function ROY.prewarmAgainStep(tn)
    if not (ROY.bossPlanned and ROY.prewarmAgain) or not ROY.planReady(tn) then return end
    local ms = BOX__.services and BOX__.services.mobs
    if not (ms and ms.prewarm and ms.active and ms.active()) then return end
    ROY.prewarmAgain = nil
    local recs, names, keys = {}, {}, {}
    for key in pairs(ROY.requestedBosses or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local b = ROY.requestedBosses[key]
        local okS, st = pcall(BOX__.services.boss.state, hostPid(), key)
        if b and not (okS and st and st.dead) then
            recs[#recs + 1] = b; names[#names + 1] = tostring(b.name or b.id)
            for _, c in ipairs(b.companions or {}) do recs[#recs + 1] = c; names[#names + 1] = "+" .. tostring(c.name or c.id) end
        end
    end
    if #recs == 0 then return end
    ROY.sortByLoad(recs)
    ms.prewarm(recs, true)
    out("庞镇生存（Boss 预载）：换了世界（实例池随旧世界没了），这局还没打掉的 %d 只重新藏进池，最慢的先读：%s", #recs, loadOrderText(recs))
end
function ROY.planBosses(tn)
    if ROY.bossPlanned then ROY.prewarmAgainStep(tn); return end
    if not ROY.planReady(tn) then return end
    local ms = BOX__.services and BOX__.services.mobs
    if not (ms and ms.seedRng and ms.prewarm and ms.active and ms.active()) then return end
    ROY.bossPlanned = true
    ROY.prewarmAgain = nil
    local tier = ROY.tier()
    local r = ms.seedRng("bossplan:" .. tostring(tier))
    local function shuffled(src)
        local t = {}
        for i, b in ipairs(src or {}) do t[i] = b end
        for i = #t, 2, -1 do local j = r(i); t[i], t[j] = t[j], t[i] end
        return t
    end
    ROY.requestedBosses = ROY.requestedBosses or {}
    local recs, names = {}, {}
    local function add(b)
        recs[#recs + 1] = b
        names[#names + 1] = tostring(b.name or b.id)
        for _, c in ipairs(b.companions or {}) do recs[#recs + 1] = c; names[#names + 1] = "+" .. tostring(c.name or c.id) end
    end
    local ch = shuffled(TIER.challengePool(tier))
    if ROY.infinite() then      -- 12-03 无限：先定第一轮 INF_FINAL_EVERY 个（最后一个是湮灭 Boss），之后的刷的时候现挑
        local fp = shuffled(TIER.finalPool(tier))
        local nc = 0
        for i = 1, ROY.INF_FINAL_EVERY do
            local key = "challenge" .. i
            local b = ROY.requestedBosses[key]
            if not b and ROY.isFinalStage(key) then b = fp[1]
            elseif not b and #ch > 0 then nc = nc + 1; b = ch[(nc - 1) % #ch + 1] end
            if b then ROY.requestedBosses[key] = b; add(b) end
        end
    else
    for i = 1, #ROY.waveTimes(0) do
        local key = "challenge" .. i
        local b = ROY.requestedBosses[key] or (#ch > 0 and ch[(i - 1) % #ch + 1]) or nil
        if b then ROY.requestedBosses[key] = b; add(b) end
    end
    local f = ROY.requestedBosses.final or shuffled(TIER.finalPool(tier))[1]
    if f then ROY.requestedBosses.final = f; add(f) end
    end
    if #recs == 0 then return end
    ROY.sortByLoad(recs)
    ms.prewarm(recs)
    out("庞镇生存（Boss 预载）：按种子定好这局的 Boss（%s），先生成 %d 只藏起来，最慢的先读：%s", tostring(tier), #recs, loadOrderText(recs))
    if ctx.notice then
        ctx.notice(T("正在载入本局 Boss", "LOADING BOSSES"),
                   string.format(T("共 %d 个，会卡几秒，之后不再卡", "%d BOSSES · A FEW SECONDS"), #recs), 6.0)
    end
end

function ROY.bossSchedule(tn)
    if rule().st ~= "fight" or not ROY.challengeAt or not ROY.startAt then return end
    if haveTiers() and not ROY.tier() then return end      -- 12-01：难度还没收到（名单 / Boss 下标都跟难度走），先不排
    if not ROY.settled(tn) or myMap() ~= DATA.WORLD then return end
    local delay = bossRank() * ROY.BOSS_STAGGER
    if ROY.infinite() then return ROY.infStep(tn, delay) end
    for i, at in ipairs(ROY.challengeAt) do
        if not ROY.challengeDone[i] and bossTaken("challenge" .. i) then
            ROY.challengeDone[i] = true
        elseif not ROY.challengeDone[i] and tn >= at + delay then
            if not ROY.challengeTryAt[i] or tn - ROY.challengeTryAt[i] > 10.0 then
                ROY.challengeTryAt[i] = tn
                if spawnChallenge(tn, i) then ROY.challengeDone[i] = true end
            end
        end
    end
    if not ROY.finalRequested and bossTaken("final") then
        ROY.finalRequested = true
    elseif not ROY.finalRequested and ROY.finalAt and tn >= ROY.finalAt + delay then
        if not ROY.finalTryAt or tn - ROY.finalTryAt > 10.0 then
            ROY.finalTryAt = tn
            spawnFinal(tn)
        end
    end
end

return statusTick, MARK, LEAD, portalFx, PORTAL, portalEnds, portalDropFx, FX_BOUND, BOUND, FOGW, worldStep, worldRestore, bossTaken
end
