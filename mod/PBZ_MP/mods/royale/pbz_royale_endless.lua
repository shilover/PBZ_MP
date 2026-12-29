-- pbz_royale_endless.lua —— 从 pbz_royale.lua 原样搬出来的一段：无限时长 / HUD / 面板（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp, BOX__, out, T, now, G, getP1 = P__.ctx, P__.mp, P__.BOX__, P__.out, P__.T, P__.now, P__.G, P__.getP1
local valid, ensureServices, saveIdentity, DATA, TIER, ROY, COL_ORANGE, COL_WHITE = P__.valid, P__.ensureServices, P__.saveIdentity, P__.DATA, P__.TIER, P__.ROY, P__.COL_ORANGE, P__.COL_WHITE
local COL_GREEN, COL_RED, COL_GRAY, myPid, myMap, rule, fmt, safe = P__.COL_GREEN, P__.COL_RED, P__.COL_GRAY, P__.myPid, P__.myMap, P__.rule, P__.fmt, P__.safe
local HEAVY, KIT, SAVE, CHEST, TEAMS, isHost, hostPid, participant = P__.HEAVY, P__.KIT, P__.SAVE, P__.CHEST, P__.TEAMS, P__.isHost, P__.hostPid, P__.participant
local playing, bellRestore, kitBegin, spawnNearSpawn, MOB, spawnChallenge, pollEnemies, HIDE = P__.playing, P__.bellRestore, P__.kitBegin, P__.spawnNearSpawn, P__.MOB, P__.spawnChallenge, P__.pollEnemies, P__.HIDE
local pidName, standingsExit, transferTick, ensureRound, statusTick, MARK, LEAD, PORTAL = P__.pidName, P__.standingsExit, P__.transferTick, P__.ensureRound, P__.statusTick, P__.MARK, P__.LEAD, P__.PORTAL
local portalEnds, BOUND, FOGW, worldStep, worldRestore, bossTaken = P__.portalEnds, P__.BOUND, P__.FOGW, P__.worldStep, P__.worldRestore, P__.bossTaken
-- ---------------------------------------------------------------- 12-03 无限局 Boss（用户："固定 3 分钟刷 1 个 boss，第 11 个固定为关底 boss（12-17 起改第 10 个，ROY.INF_FINAL_EVERY），
-- 12 又回普通 boss，这样持续刷；boss 没空位时停止刷新直到有 boss 死亡，下次刷 boss 时再刷新"）
-- 开打后每 3 分钟一跳（第 n 跳 = startAt + n × 3 分钟）；每一跳最多刷一个：轮到第 k 个（challengek，k 是 11 的倍数 = 湮灭 Boss），
-- 有空位就刷、k + 1；没空位这一跳作废，不补（等下一跳）。谁的时钟先到谁排（同固定时长，按 pid 错开 BOSS_STAGGER 秒），
-- 本机看到别人这一跳已经刷了（第 k 个被排了、时刻在这一跳之后）就不再刷；两人同时排了同一个 k = 同一个编号，mobsync 按 pid 小的为准
local INF_NEAR_ROW = { "near", "附近 Boss", "NEARBY BOSS" }
function ROY.infReset()
    ROY.INF = { seen = {}, next = 1, tickDone = {}, rows = { INF_NEAR_ROW }, rowOf = {}, pruneAt = -1e9, revShown = {} }
end
ROY.infReset()
function ROY.infAddRow(k)
    local I = ROY.INF
    local key = "challenge" .. k
    if I.rowOf[key] then return end
    local fin = ROY.isFinalStage(key)
    local row = { key, fin and "湮灭 Boss" or "Boss", fin and "FINAL BOSS" or "BOSS" }
    I.rowOf[key] = row
    I.rows[#I.rows + 1] = row
end
-- 打完的撤掉（标记 / 同伴标记都撤完了才撤，不然头顶文字留着没人收）：标记那边每秒按这张表查一遍状态，别让它越攒越长
function ROY.infPruneRows(tn)
    local I = ROY.INF
    if tn - I.pruneAt < 5.0 then return end
    I.pruneAt = tn
    local keep = {}
    for _, row in ipairs(I.rows) do
        local key, drop = row[1], false
        if key ~= "near" and BOX__.services and not MARK.list[key] then
            local okS, st = pcall(BOX__.services.boss.state, hostPid(), key)
            drop = okS and st and st.dead == true
            for k = 1, 3 do if MARK.list[key .. "#" .. k] then drop = false end end
        end
        if drop then I.rowOf[key] = nil else keep[#keep + 1] = row end
    end
    I.rows = keep
end
function ROY.infStep(tn, delay)
    local I = ROY.INF
    local wave = ROY.waveSec()
    for _ = 1, 50 do      -- 认出已经排了的（别人排的 / 中途进来补全量的），按顺序往后数
        if not bossTaken("challenge" .. I.next) then break end
        local k = I.next
        I.seen[k] = I.seen[k] or tn
        I.lastAt = tn
        ROY.infAddRow(k)
        I.next = k + 1
    end
    ROY.infPruneRows(tn)
    local n = math.floor((tn - ROY.startAt) / wave)
    if n < 1 or I.tickDone[n] then return end
    local tickAt = ROY.startAt + n * wave
    if tn < tickAt + delay then return end
    if I.lastAt and I.lastAt >= tickAt - 1.0 then I.tickDone[n] = true; return end      -- 这一跳已经有人刷了
    if I.tryAt and tn - I.tryAt < 10.0 and I.tryAt >= tickAt then return end
    I.tryAt = tn
    local k = I.next
    local key = "challenge" .. k
    if spawnChallenge(tn, k) then
        I.tickDone[n], I.seen[k], I.lastAt, I.next = true, tn, tn, k + 1
        ROY.infAddRow(k)
        out("庞镇生存（无限）：第 %d 跳刷第 %d 个%s", n, k, ROY.isFinalStage(key) and "（湮灭 Boss）" or "")
    elseif (ROY.spawnErrors or {})[key] == "busy" then
        I.tickDone[n] = true
        out("庞镇生存（无限）：第 %d 跳没空位（Boss 点位都有 Boss），这一跳不刷，第 %d 个等下一跳", n, k)
    end
end
-- 下一跳的时刻（HUD 用）
function ROY.infNextAt(tn)
    if not ROY.startAt then return nil end
    local wave = ROY.waveSec()
    local n = math.max(1, math.floor((tn - ROY.startAt) / wave) + 1)
    return ROY.startAt + n * wave, ROY.INF.next
end

-- 12-03 刷怪距离对照：net/royale_mobr.txt（和 mp.txt 同目录）写 "near=50 far=80"（米），每局开始读一次；删掉文件 = 默认
ROY.MOBR_FILE = (ctx and ctx.mpFile and (ctx.mpFile:gsub("mp%.txt$", "royale_mobr.txt"))) or nil
function ROY.applyMobRange(mobs)
    local near, far
    if ROY.MOBR_FILE then
        local okF, f = pcall(io.open, ROY.MOBR_FILE, "r")
        if okF and f then
            local txt = f:read("*a") or ""
            f:close()
            near = txt:match("near%s*=%s*([%d%.]+)")
            far = txt:match("far%s*=%s*([%d%.]+)")
            if not near and not far then near, far = "?", "?" end
        end
    end
    mobs.setRange(near, far, "net/royale_mobr.txt")
end
-- 11-24 卡顿排查：庞镇每帧逻辑耗时随对局变长（约 70 → 350 ms/秒），按子步骤计时，每 30 秒记一行
-- 12-01：只看平均会漏掉"平时不卡、某一帧卡很久"的，另外记整帧（ROY.step 全部，含没单独计的项）的最长单帧、超过 16 ms 的帧数，
-- 和每一项自己最长的一次
local PERF = { acc = {}, mx = {}, at = nil, t0 = 0, total = 0, frames = 0, maxFrame = 0, slow = 0 }
-- 12-08 §521 2d 基础包有玩法分项计时（mp.profScope = PROF.scope）就记在它那里（同样 ≥ 0.5 ms 进慢帧统计子项"·里武林·<项>"），
-- 日志行照旧下面 flush 写；老基础包没有 = 照旧记在 PERF 自己的表里
PERF.sc = mp and mp.profScope and mp.profScope("·里武林·", 16.0) or nil
function PERF.add(k)
    local d = (os.clock() - PERF.t0) * 1000
    if PERF.sc then PERF.sc.add(k, d); return end
    if d >= 0.5 and mp and mp.profNote then mp.profNote("·里武林·" .. k, d) end      -- 12-03 慢帧统计：这一帧里武林各项
    PERF.acc[k] = (PERF.acc[k] or 0) + d
    if d > (PERF.mx[k] or 0) then PERF.mx[k] = d end
end
PERF.SLOW_MS = 16.0
function PERF.frame(ms)
    if PERF.sc then PERF.sc.SLOW_MS = PERF.SLOW_MS; PERF.sc.frame(ms); return end
    PERF.total, PERF.frames = PERF.total + ms, PERF.frames + 1
    if ms > PERF.maxFrame then PERF.maxFrame = ms end
    if ms >= PERF.SLOW_MS then PERF.slow = PERF.slow + 1 end
end
function PERF.flush(tn)
    local S
    if PERF.sc then
        S = PERF.sc.take(tn, 30)      -- §521：到点了拿汇总（并清零），第一次只记起点
        if not S then return end
    elseif not PERF.at then PERF.at = tn; return end
    local dt = S and S.dt or (tn - PERF.at)
    if dt < 30 then return end
    local rows = S and S.rows or {}
    local measured = S and S.measured or 0
    if not S then
        for k, v in pairs(PERF.acc) do
            measured = measured + v
            rows[#rows + 1] = { k, v / dt }
        end
        table.sort(rows, function(a, b) return a[2] > b[2] end)
    end
    local parts = {}
    for _, r in ipairs(rows) do parts[#parts + 1] = string.format("%s %.1f", r[1], r[2]) end
    local nEn = 0
    for _ in pairs(ROY.enemies or {}) do nEn = nEn + 1 end
    out("庞镇生存（耗时 ms/秒）：%s；记过的 NPC %d、自己刷的小怪 %d", table.concat(parts, "，"), nEn, #(MOB.list or {}))
    local mxRows = S and S.mx or {}
    if not S then
        for k, v in pairs(PERF.mx) do mxRows[#mxRows + 1] = { k, v } end
        table.sort(mxRows, function(a, b) return a[2] > b[2] end)
    end
    local P_ = S or PERF      -- 整帧几项：基础包汇总里的（S）或 PERF 自己的
    local mxParts = {}
    for i = 1, math.min(4, #mxRows) do mxParts[#mxParts + 1] = string.format("%s %.0f", mxRows[i][1], mxRows[i][2]) end
    local oh = ""
    local P = type(mp) == "table" and mp.ohPerf
    if P and P.n > 0 then
        oh = string.format("；头顶名字 / 血条（多人模块）%.1f ms/秒、最长 %.0f ms", P.ms / dt, P.max)
        P.ms, P.n, P.max = 0, 0, 0
    end
    out("庞镇生存（单帧）：主循环 %.1f 次/秒（真实帧率看 [耗时] 行）；整帧平均 %.1f ms/秒（%d 帧），最长单帧 %.0f ms，超过 %.0f ms 的 %d 帧；分项合计 %.1f ms/秒，未归因 %.1f ms/秒；单项最长：%s；定时活儿 / 扫描顺延 %d 次（其中让开发包帧 %d 次，主循环撞上发包帧 %d 次，等太久照做 %d 次）%s",
        P_.frames / dt, P_.total / dt, P_.frames, P_.maxFrame, PERF.SLOW_MS, P_.slow, measured / dt, math.max(0, P_.total - measured) / dt, #mxParts > 0 and table.concat(mxParts, "，") or "无", HEAVY.skipped,
        HEAVY.sendYield, HEAVY.sendFrames or 0, HEAVY.forced, oh)
    if BOX__.services and BOX__.services.mobs and BOX__.services.mobs.active() then
        -- 12-03 诊断：再写此刻留着的召唤物、实例池里藏着的 Boss
        local nSum = 0
        for _, r in pairs(HIDE.summons or {}) do if r and r.a and valid(r.a) then nSum = nSum + 1 end end
        local nPool = 0
        local be = BOX__.services.engine and BOX__.services.engine.boss
        if be and be.parkedCount then
            local okP, n = pcall(be.parkedCount); nPool = okP and n or 0
        end
        out("庞镇生存（怪物同步）：%s；召唤物 %d 只，实例池里藏着的 Boss %d 只", BOX__.services.mobs.rateLine(dt), nSum, nPool)
    end
    PERF.acc, PERF.mx, PERF.at = {}, {}, tn
    PERF.total, PERF.frames, PERF.maxFrame, PERF.slow, HEAVY.skipped = 0, 0, 0, 0, 0
    HEAVY.sendYield, HEAVY.sendFrames, HEAVY.forced = 0, 0, 0
end
local stepInner
function ROY.step(tn)
    HEAVY.frame = HEAVY.frame + 1
    -- 12-03 基础包发包帧：这一帧的定时活儿让开（上一拍让过了就不再让，免得每拍都撞上发包帧时一直做不了）
    local sf = HEAVY.SEND_YIELD and mp and mp.isSendFrame and mp.isSendFrame() or false
    HEAVY.sendBlock = sf and HEAVY.blockedAt ~= HEAVY.frame - 1
    if HEAVY.sendBlock then HEAVY.blockedAt = HEAVY.frame end
    if sf then HEAVY.sendFrames = (HEAVY.sendFrames or 0) + 1 end
    -- 12-11 用户："另外一个人也死出来后，这个号也没能回归待准备状态，还是这个提示"：结束画面那段留着出局状态，
    -- 回到对局外（idle）就清掉，HUD 回到"按 F1 准备"
    if (ROY.isOut or ROY.cleared) and rule().st == "idle" then
        ROY.isOut, ROY.cleared, ROY.saveRefusedOut = false, false, nil
        ROY.outSpecTries, ROY.outSpecAt = nil, nil
        out("庞镇生存：回到对局外，清掉上一局的出局状态")
    end
    pcall(ROY.pickupCloseStep)      -- 12-17：新饰品不弹游戏的拾取界面
    local c0 = os.clock()
    HEAVY.inStep = true
    ROY.stepMap = {}
    local ok, err = pcall(stepInner, tn)
    ROY.stepMap = nil
    HEAVY.inStep = false
    PERF.frame((os.clock() - c0) * 1000)
    if not ok then error(err, 0) end
end
stepInner = function(tn)
    local reportAt = os.clock()
    PERF.flush(tn)
    PERF.t0 = reportAt; PERF.add("perfReport")
    PERF.t0 = os.clock(); ROY.saveBtnStep(tn); PERF.add("bellSaveMenu")
    PERF.t0 = os.clock(); ROY.escLoadStep(tn); PERF.add("escLoadMenu")
    if not ROY.active() then
        if KIT and KIT.live then KIT.finish("不在庞镇局里了（兜底）") end
        -- 对局中换图时没来得及关回开过的宝箱：回到庞镇主图后补关（只在有待修的时候，5 秒一次）
        if CHEST and CHEST.hasPending() and myMap() == DATA.WORLD and tn - (ROY.chestHealAt or -1e9) >= 5.0 then
            ROY.chestHealAt = tn
            local okH, n = pcall(CHEST.heal)
            if okH and (n or 0) > 0 then out("庞镇生存（宝箱）：换图后补关回开过 %d 个", n)
            elseif not okH then out("!! 庞镇生存（宝箱）：补关出错 %s", tostring(n)) end
        end
        return
    end
    ROY.outSpecResume(tn)
    PERF.t0 = os.clock()
    local ready = ensureRound()
    PERF.add("ensureRound")
    if not ready then return end
    if TEAMS then
        PERF.t0 = os.clock(); safe(TEAMS.step, tn); PERF.add("teamsStep")
    end
    -- 12-01 卡顿：战利品转移以前每帧跑（10–16 ms/秒），一秒 4 次够了
    if tn - (ROY.xferAt or -1e9) >= 0.25 or tn < (ROY.xferAt or 0) then
        ROY.xferAt = tn
        PERF.t0 = os.clock(); transferTick(tn); PERF.add("transferTick")
    end
    PERF.t0 = os.clock(); BOX__.services.boss.step(tn); PERF.add("services.boss.step")
    PERF.t0 = os.clock()
    -- 12-21 用户"改成事件 + 长时间兜底"：Boss 名单 / 生死变了（MS.bossVer）才重算这几行，兜底 ROY.BOSS_STATUS_GAP 秒
    local bver = BOX__.services.mobs and BOX__.services.mobs.bossVer
    local bossDue = bver == nil or bver ~= ROY.bossStatVer or tn - (ROY.bossStatAt or -1e9) >= ROY.BOSS_STATUS_GAP or tn < (ROY.bossStatAt or 0)
    if bossDue then
    ROY.bossStatVer, ROY.bossStatAt = bver, tn
    local finalState = BOX__.services.boss.state(hostPid(), "final")
    ROY.finalSpawned = finalState ~= nil and finalState.hasHandle == true
    ROY.finalState = finalState
    ROY.bossErrors = BOX__.services.boss.errors()
    for stage, reason in pairs(ROY.spawnErrors or {}) do
        ROY.bossErrors[#ROY.bossErrors + 1] = { id = stage, error = reason }
    end
    -- 11-24 双开：面板一直写"Boss 异常待处理：1"，日志里看不到是什么；内容变了就记一行
    local errText = {}
    for _, e in ipairs(ROY.bossErrors) do errText[#errText + 1] = tostring(e.id) .. "=" .. tostring(e.error or e.reason) .. (e.stage and ("@" .. tostring(e.stage)) or "") end
    errText = table.concat(errText, "; ")
    if errText ~= (ROY.bossErrText or "") then
        ROY.bossErrText = errText
        out("庞镇生存（Boss 异常）：%s", errText ~= "" and errText or "清空了")
    end
    end
    PERF.add("bossStatus")
    PERF.t0 = os.clock(); statusTick(tn); PERF.add("statusTick")
    if ROY.CORPSE then PERF.t0 = os.clock(); pcall(ROY.CORPSE.step, tn); PERF.add("corpse") end      -- 12-21 倒下留遗物
    if ROY.testDiag then pcall(ROY.testDiagStep, tn) end      -- 12-22 测试刷的 Boss 3 秒后看一眼在不在、藏没藏
    PERF.t0 = os.clock()
    ROY.hostClockStep(tn)
    ROY.hostSync(tn)
    PERF.add("hostClockAndSpawns")
    if ROY.bellSnap and tn - ROY.bellAt > 0.05 and tn >= (ROY.bellRetryAt or 0) then
        PERF.t0 = os.clock()
        ROY.bellRetryAt = tn + 0.25
        if safe(bellRestore, ROY.bellSnap) then ROY.bellSnap = nil end
        PERF.add("bellRestore")
    end
    PERF.t0 = os.clock(); ROY.planBosses(tn); PERF.add("planBosses")
    if tn - (ROY.schedAt or -1e9) >= 1.0 or tn < (ROY.schedAt or 0) then      -- 12-01：Boss 排期一秒看一次（以前每帧）
        ROY.schedAt = tn
        PERF.t0 = os.clock(); ROY.bossSchedule(tn); PERF.add("ROY.bossSchedule")
    end
    -- 共享系统一直要跑：Boss 也走它（11-30：上次关刷怪把整个步进关了，Boss 只有名单和光柱、本体一直不刷——用户"boss 实际是没看到的"）
    PERF.t0 = os.clock(); ROY.mobSyncStep(tn); PERF.add("mobs.step")
    -- 11-24 双开：新一局倒计时 + 客机加载那 30 秒里，屏幕还挂着上一局的"已出局（观战）"——
    -- 每局状态以前要等开打（onFight）才重置；倒计时一开始就按新局号重置
    if rule().st == "cd" and rule().mode == "royale" and ROY.mid ~= rule().mid then ensureRound() end
    -- 11-30：时间到由房主按分数结算（房主不上场也要结算，所以放在"我在不在场"的判断前面）
    if isHost() and rule().st == "fight" and ROY.startAt and tn - ROY.startAt >= ROY.runSec() then ROY.finishByScore("时间到") end
    PERF.t0 = os.clock(); ROY.veilStep(tn); PERF.add("respawnVeil")      -- 12-22 复活保护（自己的 + 别人替身的，出局观战也要跑）
    PERF.t0 = os.clock(); ROY.rguardStep(tn); PERF.add("respawnGuard")      -- 12-02 复活无敌（对局结束 / 出局时它自己撤，所以放在下面的 return 前）
    -- 12-02 用户双开截图"怪物不同步"：观战那份屏幕上有只狗、上场那份没有——是游戏自带的狗（BP_Monster_Dog_C），
    -- 上场那份 17:31:55 删掉了，观战那份 17:30:21 弃权后清自带怪就停了（下面出局就 return）。
    -- 出局观战后只要人还在庞镇存档、庞镇主图，照样清自带怪（只删、不算击杀不给掉落）；不在庞镇存档（被拒 / 只观战进房）不动真实世界
    if ROY.isOut and rule().st == "fight" and playing() and ROY.on and myMap() == DATA.WORLD and ROY.settled(tn)
        and SAVE and SAVE.inRoyale and SAVE.inRoyale() then
        PERF.t0 = os.clock(); ROY.streamStep(tn); PERF.add("streamStep")
        PERF.t0 = os.clock(); HIDE.step(tn); PERF.add("HIDE.step")
        if not ROY.outHideLogged then ROY.outHideLogged = true; out("庞镇生存（自带怪）：出局观战中，照样清游戏自带的怪（不然观战看得到别人那边已删掉的怪）") end
    end
    if rule().st ~= "fight" or not playing() or ROY.isOut then return end
    PERF.t0 = os.clock(); ROY.respawnStep(tn); PERF.add("respawnStep")
    -- 11-24 诊断（用户：屏幕底边偶尔冒绿火，没打火流星、发呆也会出来，过一会又没了）：
    -- 怀疑是 Boss 点位（原火流星场地等）的场地效果。每 5 秒记一次自己位置和最近的 Boss 点位、点位上挂着哪个 Boss
    if tn - (ROY.posLogAt or -1e9) >= 5.0 and myMap() == DATA.WORLD then
        ROY.posLogAt = tn
        local _, l = ROY.here()
        if l then
            local best, bd = nil, nil
            for _, s in ipairs(DATA.ARENAS or {}) do
                local d = math.sqrt((s.x - l.X) ^ 2 + (s.y - l.Y) ^ 2)
                if not bd or d < bd then best, bd = s, d end
            end
            local on = {}
            if best then for stage, key in pairs(ROY.venueOf or {}) do if key == best.key then on[#on + 1] = stage end end end
            out("庞镇生存（位置）：(%.0f, %.0f, %.0f) 最近 Boss 点位「%s」%.0f 米%s", l.X, l.Y, l.Z,
                best and best.name or "?", (bd or 0) / 100, #on > 0 and ("，这局刷在这里的：" .. table.concat(on, "/")) or "")
        end
    end
    if not ROY.settled(tn) then return end      -- 换图后角色刚出来：先别动配装 / 归位 / 刷怪（12:07 地图传送后崩溃）
    PERF.t0 = os.clock()
    local inWorld = myMap() == DATA.WORLD
    PERF.add("currentMap")
    if inWorld then PERF.t0 = os.clock(); ROY.skyStep(tn); PERF.add("skyStep") end      -- 12-02 天上巨花（观战 / 出局的人也看得到）
    if not ROY.on or not ROY.placed then
        PERF.t0 = os.clock(); ROY.onFight(tn); PERF.add("onFight")
    end
    if not ROY.on then return end
    if ROY.back then ROY.seatGear(tn) end      -- 12-23 接回来的人：挑战把离开时的装备还上
    local left = ROY.runSec() - (tn - ROY.startAt)
    -- 11-30：时间到不再各自出局，等房主结算（ry|win + 收场）；房主 30 秒还没结算（掉线 / 旧版）才按老办法出局
    if left <= -30 then ROY.out("time"); return end
    if left <= 0 then return end
    if myMap() ~= DATA.WORLD then return end
    PERF.t0 = os.clock(); pollEnemies(tn); PERF.add("pollEnemies")
    PERF.t0 = os.clock(); HIDE.step(tn); PERF.add("HIDE.step")
    PERF.t0 = os.clock(); HIDE.doorStep(tn); PERF.add("HIDE.doorStep")
    -- 12-01 用户"扫描一次全改掉之后就不会再扫描了"：日志里剧情触发（206 个）加载时就全出来、对局中定时补扫一个新的都没找到
    -- → 剧情只在换世界后扫一次（ROY.sweepWorld：读完庞镇存档 / 到出生点 / 复活传送到铃铛 / 其他换世界），对局中不再每 5 秒扫
    PERF.t0 = os.clock(); ROY.streamStep(tn); PERF.add("streamStep")      -- 12-01：地图块数（门 / 宝箱 / 钟 / 自带怪的补扫按它变没变）
    if ROY.sweepPending then
        ROY.sweepPending = nil
        PERF.t0 = os.clock(); ROY.sweepWorld("换世界后"); PERF.add("sweepWorld")
    end
    PERF.t0 = os.clock(); spawnNearSpawn(tn); PERF.add("spawnNearSpawn")
    if ROY.SPAWN_MOBS and not ROY.MOB_SYNC then PERF.t0 = os.clock(); MOB.step(tn); PERF.add("MOB.step") end      -- 旧的"自己身边、只有自己看得见"的小怪
    PERF.t0 = os.clock(); worldStep(tn); PERF.add("worldStep")
    PERF.t0 = os.clock(); MARK.step(tn); PERF.add("MARK.step")
    PERF.t0 = os.clock(); LEAD.step(tn); PERF.add("LEAD.step")
    -- 11-30：对局 tick 的 tn 是游戏时间（几百秒），开发预览循环 / 每帧定格用 now()（几千秒）。开着开发工具时预览循环先把 PORTAL.at
    -- 记成大的那个，进了对局 tn - PORTAL.at 一直是负的 → 传送门一次都没生成（11-29 晚两次实测都没出来）。传送门 / 边界一律用 now()
    PERF.t0 = os.clock()
    if now() - (PORTAL.diagAt or -1e9) >= 10.0 then      -- 11-30：对局里传送门还是没出来，每 10 秒记一次内部状态
        PORTAL.diagAt = now()
        local nfx, ncomp = 0, 0
        for _, f in pairs(PORTAL.fx) do nfx = nfx + 1; ncomp = ncomp + #(f.comps or {}) end
        local okE, ends = pcall(portalEnds)
        out("庞镇生存（传送点诊断）：表 %d 对；now %.1f / at %.1f / tn %.1f；对局中 %s；本图 %s；生效端点 %s；已建 %d 个、特效 %d 个；spawnFxAt %s",
            #ROY.PORTALS, now(), PORTAL.at or -1, tn, tostring(ROY.active()), tostring(myMap()), okE and tostring(#ends) or ("出错 " .. tostring(ends)),
            nfx, ncomp, G.spawnFxAt and "有" or "没有")
    end
    PERF.add("portalDiagnostics")
    PERF.t0 = os.clock(); PORTAL.step(now()); PERF.add("PORTAL.step")
    PERF.t0 = os.clock(); BOUND.step(now()); PERF.add("BOUND.step")
    PERF.t0 = os.clock(); FOGW.step(tn); PERF.add("FOGW.step")
    if KIT and KIT.live and tn - (ROY.kitCheckAt or -1e9) >= 5.0 then      -- 过图 / 剧情把临时配装快照弄没了就重新换上
        ROY.kitCheckAt = tn
        if kitBegin("检查") and KIT.guard then KIT.guard("检查") end
    end
end

-- ---------------------------------------------------------------- 天上巨花（装饰）
-- 12-02 用户"做进庞镇"：断魂山结尾天上那朵彼岸花 = 纯组件蓝图 BP_Flower_IntactV2（只有网格 + 粒子 + 灯，没逻辑、不挂存档接口），
-- 别的图也能 LoadAsset + SpawnActor。用户在游戏里看过的摆法：庞镇主图中心（12 个出生铃铛平均）、离地 300 米、缩放 1、Roll 180 = 花口朝下；
-- 用户实测"性能其实没啥影响"。只在庞镇对局中、人在庞镇主图时摆，每个世界只试一次；对局结束收掉，换世界只扔引用（旧世界自己销毁）。
-- 第一次加载蓝图是同步读，12-02 实测卡几秒（之后同一次启动内很快）。别换成 BP_SkyFlower_Stage01：那个挂存档接口会写存档
ROY.SKYFLOWER = {
    on = true,
    path = "/Game/PBZContent/Environments/IP/Poppyflower/Mesh/FlowerEnding/BP_Flower_IntactV2.BP_Flower_IntactV2_C",
    pos = { X = -172367, Y = 120920, Z = 26919 },      -- 地面约 -3081，往上 300 米
    rot = { Pitch = 0, Yaw = 0, Roll = 180 },
    scale = 1.0,
}
local SKY = { a = nil, gen = nil }
ROY.SKY = SKY
local function skySpawn(cfg)
    if ROY.skySpawnFn then return ROY.skySpawnFn(cfg) end
    local cls
    pcall(function() cls = StaticFindObject(cfg.path) end)
    if not valid(cls) then
        pcall(function() LoadAsset(cfg.path) end)
        pcall(function() cls = StaticFindObject(cfg.path) end)
    end
    if not valid(cls) then return nil, "类加载不了" end
    local okU, UEH = pcall(require, "UEHelpers")
    local world = (G.world and G.world()) or (okU and type(UEH) == "table" and UEH.GetWorld and UEH.GetWorld() or nil)
    if not valid(world) then return nil, "拿不到世界" end
    local okS, a = pcall(function() return world:SpawnActor(cls, cfg.pos, cfg.rot) end)
    if not (okS and valid(a)) then return nil, "SpawnActor 失败：" .. tostring(a) end
    pcall(function() a:SetActorScale3D({ X = cfg.scale, Y = cfg.scale, Z = cfg.scale }) end)
    return a
end
function ROY.skyStep(tn)
    local cfg = ROY.SKYFLOWER
    if not (cfg and cfg.on) or valid(SKY.a) then return end
    if SKY.gen == ROY.worldGen then return end      -- 这个世界试过了（成没成都不再试）
    SKY.gen = ROY.worldGen
    local c0 = os.clock()
    local a, why = skySpawn(cfg)
    local ms = (os.clock() - c0) * 1000
    if a then
        SKY.a = a
        out("庞镇生存（天上巨花）：摆好了 (%.0f, %.0f, %.0f) 缩放 %.2f，耗时 %.0f ms", cfg.pos.X, cfg.pos.Y, cfg.pos.Z, cfg.scale, ms)
    else
        out("!! 庞镇生存（天上巨花）：没摆成（%s），耗时 %.0f ms，这个世界不再试", tostring(why), ms)
    end
end
function ROY.skyClear(why)
    ROY.fallClear(why)
    local a = SKY.a
    SKY.a, SKY.gen = nil, nil
    if a and valid(a) then
        pcall(function() a:K2_DestroyActor() end)
        out("庞镇生存（天上巨花）：收掉（%s）", tostring(why))
    end
end
function ROY.skyForget() SKY.a, SKY.gen = nil, nil; ROY.FALL.a = nil end      -- 换世界：花随旧世界没了，不去碰旧指针

-- 12-03 无限局每 30 分钟小怪复活（用户："播放一个天上的花旋转并落下的动画（可以新建一个……天上的不用动），
-- 屏幕中间文字提示「彼岸花复活了里世界的小怪们」"）：在天上那朵正下方另摆一朵小的同款花（BP_Flower_IntactV2，缩放 0.4），
-- 一边转一边落到镇中心地面附近，落地停一下收掉。每帧摆一次位置 / 朝向，只在动画那几秒里跑；换世界只扔引用
ROY.FLOWER_FALL = { on = true, dur = 9.0, hold = 1.5, scale = 0.4, spin = 120.0, fromDZ = -1500, toZ = -2700 }
local FALL = { a = nil }
ROY.FALL = FALL
function ROY.fallClear(why)
    local a = FALL.a
    FALL.a = nil
    if a and valid(a) then
        pcall(function() a:K2_DestroyActor() end)
        out("庞镇生存（彼岸花落下）：收掉（%s）", tostring(why))
    end
end
function ROY.fallStart(tn)
    local cfg, sky = ROY.FLOWER_FALL, ROY.SKYFLOWER
    if not (cfg and cfg.on and sky) then return false end
    ROY.fallClear("重放")
    local from = { X = sky.pos.X, Y = sky.pos.Y, Z = sky.pos.Z + cfg.fromDZ }
    local c0 = os.clock()
    local a, why = skySpawn({ path = sky.path, pos = from, rot = sky.rot, scale = cfg.scale })
    if not a then
        out("!! 庞镇生存（彼岸花落下）：没摆成（%s）", tostring(why))
        return false
    end
    FALL.a, FALL.t0, FALL.from, FALL.gen = a, tn, from, ROY.worldGen
    out("庞镇生存（彼岸花落下）：开始（%.0f, %.0f, %.0f → 高 %.0f，%.0f 秒），摆花耗时 %.0f ms", from.X, from.Y, from.Z, cfg.toZ, cfg.dur, (os.clock() - c0) * 1000)
    return true
end
function ROY.fallStep(tn)
    if not FALL.a then return end
    if FALL.gen ~= ROY.worldGen or not valid(FALL.a) then FALL.a = nil; return end
    local cfg = ROY.FLOWER_FALL
    local t = tn - FALL.t0
    if t >= cfg.dur + cfg.hold or t < -1 then ROY.fallClear("落地"); return end
    local p = math.max(0, math.min(1, t / cfg.dur))
    local e = p * p * (3 - 2 * p)
    local z = FALL.from.Z + (cfg.toZ - FALL.from.Z) * e
    local spin = t < cfg.dur and t or cfg.dur      -- 落地后不再转
    local a = FALL.a
    pcall(function() a:K2_SetActorLocation({ X = FALL.from.X, Y = FALL.from.Y, Z = z }, false, {}, false) end)
    pcall(function() a:K2_SetActorRotation({ Pitch = math.sin(spin * 2.2) * 12 * (1 - e), Yaw = (spin * cfg.spin) % 360, Roll = 180 }, false) end)
end
-- 到第 e 个 30 分钟（各台按同一个开打时刻自己算，不发消息）：死了的小怪刷怪点复活；中途进来补上的不放动画 / 提示
function ROY.reviveStep(tn, ms)
    if not (ROY.infinite() and ROY.startAt and ms and ms.reviveMobs) or rule().st ~= "fight" then return end
    local e = math.floor((tn - ROY.startAt) / ROY.REVIVE_SEC)
    if e < 1 or e <= (ms.reviveEpoch or 0) then return end
    local n = ms.reviveMobs(e)
    if CHEST then CHEST.refreshOpened() end
    local late = tn - (ROY.startAt + e * ROY.REVIVE_SEC)
    if late > 20 or ROY.INF.revShown[e] then return end
    ROY.INF.revShown[e] = true
    out("庞镇生存（小怪复活）：第 %d 个 30 分钟，复活 %s 只", e, tostring(n))
    -- Boss 刷新也会写一次性提示。复活走自己的 HUD 行，两条消息可以同时显示。
    ROY.INF.reviveNoticeUntil = tn + 6.0
    if myMap() == DATA.WORLD and ROY.settled(tn) and not ROY.loading() then ROY.fallStart(tn) end
end

function ROY.onStop(why)
    if ROY.testBuffOff then pcall(ROY.testBuffOff, why or "结束") end      -- 12-22 测试临时属性
    -- Match ids are host-local counters. A new room may start at the same id.
    -- Preserve end-screen state, but force a fresh lifecycle after returning idle.
    if rule().st == "idle" then
        pcall(ROY.seatKeep, why)      -- 12-23 退出房间：记住这局打到哪了，马上回来能接上
        ROY.mid = nil
    end
    if BOX__.services then BOX__.services.boss.stop() end
    HIDE.restore(why or "结束")
    if BOX__.services and BOX__.services.mobs then BOX__.services.mobs.stop() end
    MOB.clear(why or "结束")
    PORTAL.clear(why or "结束")
    BOUND.clear(why or "结束")
    FOGW.clear(why or "结束")
    ROY.skyClear(why or "结束")
    worldRestore(why or "结束")
    if ROY.bellSnap and safe(bellRestore, ROY.bellSnap) then ROY.bellSnap = nil end
    ROY.leadDrop(why or "结束")
    if not ROY.on then return end
    ROY.on = false
    ROY.placed = false
    out("庞镇生存：结束（%s）", tostring(why or ""))
end

function ROY.onMapLoad()
    if SAVE and SAVE.busy then ROY.saveAfterAt = now() + 3.0 end      -- 切换存档的加载：角色出来 3 秒后收尾
    ROY.worldGen = (ROY.worldGen or 0) + 1
    pcall(ROY.forgetWorldRefs, "换图回调")      -- 12-01：旧世界的对象都没了，记录全扔、结束时不再去写（见 ROY.forgetWorldRefs）
    if BOX__.services then BOX__.services.boss.onMapLoad() end
    if BOX__.services and BOX__.services.mobs then BOX__.services.mobs.onMapLoad() end
    MOB.list, MOB.crumbs = {}, {}      -- 换图后 actor 都没了，足迹也不是这张图的
    ROY.loadAt = now()                 -- ROY.settled：换图后等角色稳定再动
    ROY.markReset()                    -- 光柱 / 文字随旧世界没了
    if ROY.LEAD then ROY.LEAD.m = nil end      -- 榜首标记也随旧世界没了
    PORTAL.clear(nil)
    BOUND.clear(nil)
    FOGW.clear(nil)
    ROY.skyForget()
    if CHEST then pcall(CHEST.onMapLoad) end      -- 宝箱 actor 随旧世界没了；还"变回没开"的记成待修
    if not ROY.active() then
        ROY.mid = nil
        if KIT and not KIT.live then KIT.cleanup("换图 / 进游戏") end      -- 上次局内配装没换回就退出了：补还原
        return
    end
    -- World objects are invalid after travel, but the shared clock and out state survive.
    -- 原版复活换世界时保留开局归位状态，避免把新角色拉回出生点。
    if ROY.dead then
        ROY.dead.native = true
    elseif not rule().downHeld then
        ROY.placed = false
    end
    if ROY.tp and ROY.tp.ok and not ROY.arrived then ROY.tp.loads = (ROY.tp.loads or 0) + 1 end      -- 开局游戏传送引起的换图
    ROY.enemies, ROY.bossByAddr = {}, {}
    ROY.npcForget()
    ROY.streamForget()
    ROY.sweepPending = true      -- 新世界稳了以后做一遍加载时清理（剧情只靠这一遍，对局中不再定时扫）
    if ROY.bossPlanned then ROY.prewarmAgain = true end      -- 12-01：池里的 Boss 随旧世界没了，稳了以后重新预载
    -- A bell can initiate travel before its post-heal restore runs.
    -- Keep the snapshot until the new pawn/backpack confirms restoration.
    for _, e in ipairs(ROY.bossActors) do e.addr = nil end
    ROY.lastNear, ROY.lastPoll, ROY.lastTrack = -1e9, -1e9, -1e9
end

-- ---------------------------------------------------------------- 界面
function ROY.hudRows(tn)
    local rows = {}
    local r = rule()
    local runSec = ROY.runSec()
    local left = ROY.startAt and math.min(runSec, runSec - (tn - ROY.startAt)) or runSec
    local alive = 0
    local present = mp.roomMembers and mp.roomMembers()
    for pid in pairs(r.parts or {}) do
        if (not present or present[pid]) and not standingsExit(pid) then alive = alive + 1 end
    end
    -- 12-24：观战的标题放右侧一栏（不写 center），和登楼观众同一写法——放正中会和被看的人头顶名字叠在一起
    local function watching(title, col, hint1, hint2)
        rows[1] = { c = T("观战中", "SPECTATING"), col = COL_GRAY, size = 0.7, nolog = true }
        rows[2] = { c = T("里武林", "HIDDEN WULIN"), col = COL_ORANGE, size = 0.9 }
        if title then rows[#rows + 1] = { c = title, col = col, size = 0.8 } end
        for _, h in ipairs({ hint1, hint2 }) do rows[#rows + 1] = { c = h, col = COL_WHITE, size = 0.7, nolog = true } end
    end
    if ROY.cleared then
        watching(T("已通关", "EXTRACTED"), COL_GREEN)
    elseif ROY.isOut and ROY.saveRefusedOut then
        watching(T("庞镇存档异常", "ROYALE SAVE PROBLEM"), COL_RED, T("Home 面板 →「重置庞镇存档」", "HOME PANEL → RESET ROYALE SAVE"), T("下一局以新角色参战", "NEW CHARACTER NEXT MATCH"))
    elseif ROY.isOut then
        watching(T("已退出本局", "OUT OF THIS MATCH"), COL_RED)
    elseif not playing() then
        watching()
    elseif SAVE and ROY.SAVE_REQUIRED and SAVE.refused and not SAVE.inRoyale() then
        -- 12-01 用户："至少要有个提示"：庞镇存档被拒时不传送、不计时，一直挂着原因和办法（以前只有 8 秒提示，看着像开了没反应）
        rows[1] = { c = T("里武林 · 庞镇存档校验不符，未能进入", "HIDDEN WULIN · ROYALE SAVE MISMATCH, NOT ENTERED"), col = COL_RED, size = 1.0, center = true }
        rows[2] = { c = T("Home 面板 →「重置庞镇存档」创建新角色后进入", "HOME PANEL → RESET ROYALE SAVE TO START A NEW CHARACTER"),
                    col = COL_WHITE, size = 0.8, center = true, nolog = true }
    elseif SAVE and ROY.SAVE_REQUIRED and not SAVE.inRoyale() then
        rows[1] = { c = T("里武林 · 正在切换到庞镇存档…", "HIDDEN WULIN · SWITCHING TO THE ROYALE SAVE..."), col = COL_WHITE, size = 0.9, center = true }
    elseif not ROY.on and ROY.startAt and tn < ROY.startAt then      -- 11-29 主机到位后的 10 秒（主机时钟）
        rows[1] = { c = string.format(T("里武林 · %d 秒后开始 · %d 人", "HIDDEN WULIN · STARTS IN %d · %d PLAYERS"),
                    math.ceil(ROY.startAt - tn), alive), col = COL_ORANGE, size = 0.9, center = true }
    elseif not ROY.on and not ROY.startAt and ROY.arrived then
        rows[1] = { c = T("里武林 · 等待房主开始计时", "HIDDEN WULIN · WAITING FOR HOST CLOCK"), col = COL_WHITE, size = 0.9, center = true }
    else
        -- 12-01 用户："时间 / 分数 / 击杀之类的信息可以靠右显示"：常驻信息不写 center（NET.mpHudRows 放右侧），要马上看的才留中间
        -- 12-01 用户（截图）："改成竖排"：标题 / 剩余 / 分数各占一行，Boss 提示也一行一条
        rows[1] = { c = T("里武林", "HIDDEN WULIN"), col = COL_ORANGE, size = 0.9 }
        if ROY.infinite() then      -- 12-03 无限：没有剩余时间，写已经打了多久
            rows[2] = { c = string.format(T("无限 · 已进行 %s", "ENDLESS · %s"), fmt(ROY.startAt and (tn - ROY.startAt) or 0)), col = COL_ORANGE, size = 0.8 }
        else
            rows[2] = { c = string.format(T("剩余 %s", "%s LEFT"), fmt(left)), col = COL_ORANGE, size = 0.8 }
        end
        -- 12-11 用户截图：这行一直读没定义的 me（12-08 拆分起）→ 永远 0。挑战双人写两人合计
        local chalDuo = ROY.chalOn and ROY.chalOn() and (ROY.chalTeam and ROY.chalTeam() or 1) >= 2
        if chalDuo and ROY.chalTotals then
            rows[3] = { c = string.format(T("分数 %d（两人合计）", "SCORE %d (TEAM)"), ROY.chalTotals().sc or 0), col = COL_ORANGE, size = 0.8, nolog = true }
        else
            rows[3] = { c = string.format(T("分数 %d", "SCORE %d"), ROY.scoreOf(myPid())), col = COL_ORANGE, size = 0.8, nolog = true }
        end
        if ROY.dead then
            local leftD = math.max(0, math.ceil(ROY.RESPAWN_SEC - (now() - ROY.dead.at)))
            rows[#rows + 1] = { c = leftD > 0 and string.format(T("倒下 · %d 秒后可复活", "DOWN · READY TO RESPAWN IN %d S"), leftD)
                or T("倒下 · 等待复活", "DOWN · WAITING TO RESPAWN"),
                col = COL_RED, size = 0.9, center = true, nolog = true }
        end
        local veil = ROY.veilLeft and ROY.veilLeft()
        if veil then      -- 12-22 用户："显示复活保护倒计时 XX"
            rows[#rows + 1] = { c = string.format(T("复活保护倒计时 %d", "RESPAWN PROTECTION %d"), math.ceil(veil)),
                col = COL_GREEN, size = 0.9, center = true, nolog = true }
        end
        if left <= 0 then
            rows[#rows + 1] = { c = T("时间到 · 等待房主结算", "TIME UP · WAITING FOR RESULT"), col = COL_RED, size = 0.9, center = true, nolog = true }
        end
        local notes = {}
        if ROY.finalState and ROY.finalState.dead then
            notes[#notes + 1] = T("湮灭 Boss 已击败", "FINAL BOSS DEFEATED")
        elseif (ROY.finalRequested or (ROY.requestedBosses and ROY.requestedBosses.final)) and not ROY.finalSpawned then
            -- 12-01 用户："关底 boss 等待生成去掉"：排了还没刷出来时不写
        elseif not ROY.finalSpawned and ROY.finalAt then
            notes[#notes + 1] = string.format(T("湮灭 Boss %s 后刷新", "FINAL BOSS IN %s"), fmt(ROY.finalAt - tn))
        elseif ROY.finalSpawned then
            notes[#notes + 1] = T("湮灭 Boss 已刷新", "FINAL BOSS IS UP")
        end
        local nextAt
        for i, at in ipairs(ROY.challengeAt or {}) do
            if not (ROY.challengeDone or {})[i] and tn < at and (not nextAt or at < nextAt) then nextAt = at end
        end
        if nextAt then
            notes[#notes + 1] = string.format(T("下一个 Boss %s 后", "NEXT BOSS IN %s"), fmt(nextAt - tn))
        end
        if ROY.infinite() and ROY.startAt and tn >= ROY.startAt then      -- 12-03 无限：下一跳 / 下次小怪复活
            local at, k = ROY.infNextAt(tn)
            if at then
                notes[#notes + 1] = ROY.isFinalStage("challenge" .. tostring(k))
                    and string.format(T("湮灭 Boss %s 后", "FINAL BOSS IN %s"), fmt(at - tn))
                    or string.format(T("下一个 Boss %s 后", "NEXT BOSS IN %s"), fmt(at - tn))      -- 12-03 用户：去掉"（有空位才刷）"
            end
            local el = tn - ROY.startAt
            notes[#notes + 1] = string.format(T("小怪复活 %s 后", "MOBS REVIVE IN %s"), fmt(ROY.REVIVE_SEC - el % ROY.REVIVE_SEC))
        end
        for _, n in ipairs(notes) do
            rows[#rows + 1] = { c = n, col = COL_WHITE, size = 0.7, nolog = true }
        end
        if left <= 60 and left > 0 then
            rows[#rows + 1] = { c = T("最后 1 分钟", "FINAL MINUTE"), col = COL_RED, size = 0.8, center = true, nolog = true }
        end
    end
    if r.st == "fight" and ROY.infinite() and tn < (ROY.INF.reviveNoticeUntil or 0) then
        rows[#rows + 1] = { c = T("彼岸花复活了里世界的小怪们", "THE SPIDER LILY REVIVED THE MOBS OF THE HIDDEN WORLD"),
                            col = COL_ORANGE, size = 1.1, center = true }
        rows[#rows + 1] = { c = T("刷新点已重置，再次经过时敌人重现", "SPAWNS RESET: THEY RETURN AS YOU PASS BY"),
                            col = COL_WHITE, size = 0.8, center = true }
    end
    if ROY.active() and (r.st == "fight" or r.st == "cd") then      -- 12-01 难度
        rows[#rows + 1] = { c = string.format(T("模式 %s", "%s"), T(ROY.tierName(ROY.tier()), ROY.tierName(ROY.tier(), true))),
                            col = COL_WHITE, size = 0.6, nolog = true }
        if ROY.ease() > 1 then rows[#rows + 1] = { c = TIER.easeText(ROY.ease(), T), col = COL_ORANGE, size = 0.65, nolog = true } end
        if ROY.chalOn and ROY.chalOn() and playing() then      -- 12-11 挑战：命 + 击杀（排行榜按这个；双人 = 两人合计）
            local k = ROY.chalTotals and ROY.chalTotals() or ROY.myKills or {}
            local duo = (ROY.chalTeam and ROY.chalTeam() or 1) >= 2
            rows[#rows + 1] = { c = string.format(duo and T("命 %d/%d · 两人合计 Boss %d · 精英 %d · 小怪 %d", "LIVES %d/%d · TEAM BOSS %d · ELITE %d · MOB %d")
                                                       or T("命 %d/%d · Boss %d · 精英 %d · 小怪 %d", "LIVES %d/%d · BOSS %d · ELITE %d · MOB %d"),
                                    math.max(0, ROY.CHAL_LIVES - (ROY.chalLivesUsed or 0)), ROY.CHAL_LIVES, k.b or 0, k.e or 0, k.m or 0),
                                col = COL_WHITE, size = 0.7, nolog = true }
        end
    end
    if TEAMS then
        local okT, tRows = pcall(TEAMS.hudRows, tn)
        if okT then for _, row in ipairs(tRows or {}) do rows[#rows + 1] = row end end
    end
    if playing() and not ROY.isOut and ROY.on and not (ROY.chalOn and ROY.chalOn()) then      -- 挑战是合作，没有榜首
        for _, line in ipairs(ROY.leadRows()) do      -- 11-30 榜首在哪 / 我是榜首
            rows[#rows + 1] = { c = line, col = COL_RED, size = 0.75, nolog = true }
        end
    end
    -- 12-01 用户："boss 信息已经在地图上显示了"：Boss 方向距离不再列在屏幕上（头顶文字 / 光柱 / 地图标记照旧，ROY.bossMarkRows 留着）
    -- 12-24 用户：挑战上面那行已经有 Boss / 精英 / 小怪，不再单独写击杀
    if KIT and KIT.live and playing() and not ROY.isOut and not (KIT.NATIVE and ROY.chalOn and ROY.chalOn()) then
        for _, line in ipairs(KIT.hudRows(T)) do
            rows[#rows + 1] = { c = line, col = COL_WHITE, size = 0.7, nolog = true }
        end
    end
    if #(ROY.bossErrors or {}) > 0 then
        rows[#rows + 1] = { c = string.format(T("Boss 异常待处理：%d", "BOSS ERRORS: %d"), #ROY.bossErrors), col = COL_RED, size = 0.7, center = true }
    end
    local reviews = 0
    for _, record in ipairs(ROY.pendingXfer or {}) do if record.phase == "review" then reviews = reviews + 1 end end
    if reviews > 0 then
        rows[#rows + 1] = { c = string.format(T("战利品待核对：%d", "LOOT REQUIRES REVIEW: %d"), reviews), col = COL_ORANGE, size = 0.7, center = true }
    end
    -- 12-01 用户："玩家面板的右侧，最下面显示一条当前世界等级"（右侧 = 不写 center，放在最后一行）
    local wl = ROY.on and playing() and ROY.worldLevel(tn)
    if wl then
        rows[#rows + 1] = { c = string.format(T("世界等级 %d", "WORLD LEVEL %d"), wl), col = COL_WHITE, size = 0.7, nolog = true }
    end
    return rows
end

-- 12-03 用户："屏幕的右下，显示所有玩家的列表……开战后是积分排名，弃权放最下"（pbz_multi MP.rosterRows 调，行标 corner 由它加）
-- 上场的人按分数从高到低（同分同名次、再按编号），已退出这局的（弃权 / 被拒观战等）放最下面、灰色
function ROY.rosterRows(tn)
    local r = rule()
    local me = myPid()
    local live, gone, reasons = {}, {}, {}
    local present = mp.roomMembers and mp.roomMembers()
    for pid in pairs(r.parts or {}) do
        if not present or present[pid] then
            -- A late joiner may know the room roster before receiving peer state.
            local why = standingsExit(pid, present ~= nil)
            if why and why ~= "left" then
                gone[#gone + 1], reasons[pid] = pid, why
            elseif not why then
                live[#live + 1] = pid
            end
        end
    end
    if #live + #gone == 0 then return nil end
    local sc = {}
    for _, pid in ipairs(live) do sc[pid] = ROY.scoreOf(pid) or 0 end
    table.sort(live, function(a, b) if sc[a] ~= sc[b] then return sc[a] > sc[b] end; return a < b end)
    table.sort(gone)
    local function nm(pid)
        local s = pidName(pid)
        if pid ~= me or s == "你" or s == "You" then return s end
        return s .. T("（你）", " (YOU)")
    end
    local rows = { { c = T("积分排名", "STANDINGS"), col = COL_ORANGE, size = 0.7 } }
    -- 12-11 挑战双人：分数共享，标题写合计，下面列各人贡献（不排名次）
    if ROY.chalOn and ROY.chalOn() and (ROY.chalTeam and ROY.chalTeam() or 1) >= 2 and ROY.chalTotals then
        rows[1] = { c = string.format(T("队伍合计 %d 分", "TEAM %d PTS"), ROY.chalTotals().sc or 0), col = COL_ORANGE, size = 0.7 }
        for _, pid in ipairs(live) do
            rows[#rows + 1] = { c = string.format(T("%s  %d 分", "%s  %d"), nm(pid), sc[pid]), col = pid == me and COL_GREEN or COL_WHITE, size = 0.65 }
        end
        for _, pid in ipairs(gone) do
            rows[#rows + 1] = { c = string.format("%s  %s", nm(pid), reasons[pid] == "out" and T("出局", "OUT") or T("已退出", "LEFT")), col = COL_GRAY, size = 0.65 }
        end
        return rows
    end
    local rank, last = 0, nil
    for i, pid in ipairs(live) do
        if sc[pid] ~= last then rank, last = i, sc[pid] end
        rows[#rows + 1] = { c = string.format(T("%d. %s  %d 分", "%d. %s  %d"), rank, nm(pid), sc[pid]),
                            col = pid == me and COL_GREEN or COL_WHITE, size = 0.65 }
    end
    for _, pid in ipairs(gone) do
        local tag = reasons[pid] == "out" and T("弃权", "FORFEITED") or T("已退出", "LEFT")
        rows[#rows + 1] = { c = string.format("%s  %s", nm(pid), tag), col = COL_GRAY, size = 0.65 }
    end
    return rows
end

function ROY.reconciliation()
    local s = ensureServices()
    if not s then return { pending = {}, observations = {}, error = ROY.serviceError } end
    return { pending = s.transfer.pending(), observations = s.transfer.observations(), error = s.journal.error() }
end

-- 1 秒一次（init.lua 的小循环，不在庞镇房里也跑）：切换存档加载完收尾；上次在庞镇存档里退出了游戏就读回真实进度
function ROY.saveTick()
    if not SAVE then return end
    if SAVE.hop then SAVE.hopStep(); return end      -- 造新号：回主菜单中，菜单里不一定有角色
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    ROY.freezeTick()
    if SAVE.busy then
        -- 新关卡里的角色是新生成的：出来 3 秒后收尾（换图事件不一定在庞镇房外触发，所以不靠它）
        -- 11-30 实测：以前只看"角色出生 3–60 秒"，可上一次读档刚生成的旧角色也满足 → 新世界还没加载完就当读完了，
        -- 紧接着再切一次就把内存里的庞镇角色当真实进度存进了 PBZMP_Real。现在要角色换成了另一个（地址不同）且出生满 3 秒
        if SAVE.prep then SAVE.step(); return end      -- 进入的第二步：存保险档、开始读档
        if SAVE.lwait then SAVE.leaveStep(); return end      -- 12-03 切回：等庞镇存档写进盘、复制兜底备份，再读真实进度
        local age, addr = 1e9, nil
        pcall(function() addr = p1:GetAddress() end)
        -- 还是读档前那个角色（旧世界正在拆）：只比地址，不调它的游戏函数（11-30 切回时的崩溃都在加载头几秒）
        if addr ~= nil and addr == SAVE.fromAddr then return end
        pcall(function() age = p1:GetGameTimeSinceCreation() end)
        -- 11-30 实测：切进庞镇存档后新角色出现在关卡默认出生点（地图外），3 秒内就掉进虚空摔死、对局结束 → 一出现就冻住 + 无敌，摆到出生点再放开
        if SAVE.busy == "enter" and SAVE.fromAddr ~= nil and addr ~= nil and addr ~= SAVE.fromAddr then ROY.freeze(p1, addr) end
        -- 切进庞镇存档：必须已经到了庞镇主图（造新号要先经过主菜单，菜单里的角色不算）
        -- 12-02：庞镇存档存在别的图（如血色森林）时读完就在那张图——也算读完，收尾后 placeMe 照旧游戏传送去出生点
        local here = myMap()
        local there = SAVE.busy ~= "enter" or here == DATA.WORLD
            or (here ~= nil and here ~= "" and SAVE.loadLevel ~= nil and SAVE.loadLevel ~= "" and here == SAVE.loadLevel)
        if there and SAVE.busy == "enter" and here ~= DATA.WORLD and not ROY.offMapLoadLogged
            and SAVE.fromAddr ~= nil and addr ~= nil and addr ~= SAVE.fromAddr and age >= 3.0 then
            ROY.offMapLoadLogged = true
            out("庞镇存档：读完在 %s（不是庞镇主图，庞镇存档上次存在这张图），照样收尾，之后游戏传送去出生点", tostring(here))
        end
        if there and SAVE.fromAddr ~= nil and addr ~= nil and addr ~= SAVE.fromAddr and age >= 3.0 and age < 120.0 then
            SAVE.fromAddr = nil
            ROY.saveAfterAt = nil
            ROY.offMapLoadLogged = nil
            -- 12-02 用户"弃权退出来按 F1 准备不了"：读档时设的 PBZ_TRAVEL_UNTIL（+45 秒）加载完没清，基础包一直按"游戏传送加载中"丢 F1。
            -- 新角色出来满 3 秒 = 加载完了，清掉（之后庞镇开局 / 复活传送会自己再设）
            if (tonumber(rawget(_G, "PBZ_TRAVEL_UNTIL")) or 0) > os.time() then
                rawset(_G, "PBZ_TRAVEL_UNTIL", nil)
                out("庞镇存档：读档加载完，清掉传送加载标记（F1 可以用了）")
            end
            if SAVE.afterLoad() == "enter" then
                if SAVE.trial then      -- 12-23 登楼的临时存档：不是庞镇，不清庞镇的世界、不送木剑
                    ROY.unfreeze("临时存档读完")
                    if SAVE.trial.onLoaded then
                        local okT, errT = pcall(SAVE.trial.onLoaded)
                        if not okT then out("!! 庞镇存档：临时存档读完后的回调出错：%s", tostring(errT)) end
                    end
                else ROY.onRoyaleSaveLoaded() end
            end
        end
        return
    end
    -- 11-30 用户："第一次进这个模式的时候就创建新存档，之后再进入时就读取这个存档"——上场的人倒计时 / 交手中还在自己的存档里就自动切进去
    if SAVE.post then SAVE.stepPost(); return end      -- 切回后把自动存档换成真实角色
    if SAVE.storyReload then SAVE.stepStory(); return end      -- 新号建好：剧情设成已完成、重读一次
    if not ROY.SAVE_REQUIRED then return end
    local st = rule().st
    if SAVE.trial and SAVE.inRoyale() then      -- 12-23 登楼的临时存档：由登楼自己决定什么时候切回；这时开了里武林就先切回真实进度
        if ROY.active() and (st == "cd" or st == "fight") then SAVE.leave("临时存档里开了里武林") end
        return
    end
    if ROY.active() and (st == "cd" or st == "fight") then
        ROY.saveIdleSince = nil
        if SAVE.inRoyale() then ROY.saveWasLive = true end      -- 看到过这局在打：结束 / 取消时马上切回（ROY.SAVE_IDLE_LIVE）
        if ROY.forfeitLeaveStep() then return end      -- 12-03 弃权：立刻存庞镇进度、切回自己的存档
        ROY.midSaveStep()      -- 12-03 对局中定时存庞镇进度
        local me = myPid()
        -- 12-11：难度还没收到（客机刚进）最多等 ROY.TIER_WAIT_SEC 秒再切，免得挑战模式误进庞镇存档
        local shown = ROY.tierShown()      -- 房主 = 这局锁定的 / 面板选的；客机 = 收到的
        local chal = ROY.isChallenge(shown)      -- 挑战模式不读庞镇存档，庞镇存档被拒也照样进
        local tierKnown = shown ~= nil or not TIER
        if tierKnown then ROY.tierWaitAt = nil else ROY.tierWaitAt = ROY.tierWaitAt or now() end
        if not tierKnown and now() - ROY.tierWaitAt >= ROY.TIER_WAIT_SEC then tierKnown = true end
        if not SAVE.inRoyale() and (chal or not SAVE.refused) and participant(me) and not (mp.watchOnly and mp.watchOnly(me)) and not ROY.isOut
            and tierKnown and not (mp.traveling and mp.traveling()) then
            local no, noSub = SAVE.blocked()      -- §561 准备以后才换成六十六天存档的：切不进去，开打后按出局观战
            if no then
                if st == "fight" then ROY.out("out", no, noSub) end
                return
            end
            SAVE.enter("开局", chal)      -- 12-11 挑战模式：单独的一次性存档
        end
        -- 12-02 用户"改成自动观战"：庞镇存档被拒时以前人留在真实存档里原地能动、不传不计时不刷怪，看着像上场了其实什么都没有。
        -- 开打后直接按出局处理进观战（和弃权一样这局不能再进），提示照旧写原因和"重置庞镇存档"
        if st == "fight" and SAVE.refused and not chal and not SAVE.inRoyale() and participant(me)
            and not (mp.watchOnly and mp.watchOnly(me)) and not ROY.isOut then
            ROY.saveOut()
        end
        return
    end
    -- "确保玩家无法在其他情况下推进这个存档进度"：不在庞镇对局里还在庞镇存档里 → 8 秒后存好庞镇进度、读回真实存档
    -- （对局结束、取消、离开房间、上次在庞镇存档里退出游戏都走这条）
    if SAVE.inRoyale() then
        ROY.saveIdleSince = ROY.saveIdleSince or now()
        -- 11-30 实测：在铃铛的过场里对局时间到，切回真实存档的加载中游戏崩了。过场 / 剧情镜头还在放就先等（最多再等 60 秒）
        -- 11-30 16:12 又一次：取消对局后等 8 秒期间开着铃铛菜单（Hun_BellInterface_Montage），切回换关卡时崩了 → 菜单 / 铃铛界面开着也等
        local busyUI = ROY.uiBusy()
        if busyUI and now() - ROY.saveIdleSince < ROY.SAVE_IDLE_SEC + 60 then
            if ROY.sceneWaitLogged ~= busyUI then ROY.sceneWaitLogged = busyUI; out("庞镇存档：%s，等关掉再切回真实存档", busyUI) end
            return
        end
        -- 11-30 用户："取消对局系统过 10 秒才还原存档，要不要去掉"：亲眼看到这局在打、然后结束 / 取消了 → 1–2 秒内切回；
        -- 没看到过（重进游戏、客机刚同步规则）还按 8 秒，免得规则还没到就把人切走
        local wait = ROY.saveWasLive and ROY.SAVE_IDLE_LIVE or ROY.SAVE_IDLE_SEC
        if now() - ROY.saveIdleSince >= wait then
            ROY.saveIdleSince, ROY.saveWasLive = nil, nil
            ROY.sceneWaitLogged = nil
            SAVE.leave("不在庞镇对局里")
        end
    else
        ROY.saveIdleSince, ROY.saveWasLive = nil, nil
    end
end
-- 12-03 用户"弃权和直接关闭游戏都会存记录么"→"两条都改"：
-- ① 弃权（出局）后不再观战到这局结束才存：先跑一遍对局还原（基础包 rulesEnd：资源 / 饰品 / 难度 / 否决存档 + 庞镇的世界还原、局内背包收尾，
--    这样之后对局结束那次还原就是空的，不会写到你的真实角色上），再存庞镇进度、读回你的存档。之后在你的存档里观战
--    （开着过场 / 菜单先等，最多 60 秒）。ROY.FORFEIT_LEAVE = false 退回旧做法（观战到结束再存）
-- ② 对局中每 ROY.MID_SAVE_SEC 秒存一次庞镇进度（ForceSave 进 PBZMP_Royale），中途关游戏 / 崩溃最多丢最后这一段。
--    倒下 / 复活传送 / 换图没稳 / 读档中 / 过场菜单开着都先不存；没存上（返回 1 = 存档系统忙或被挡）30 秒后再试
ROY.TIER_WAIT_SEC = 5
ROY.BOSS_STATUS_GAP = 2.0      -- 12-21 Boss 状态行（湮灭 Boss 刷了没 / 异常）兜底重算间隔；平时按 MS.bossVer 变化立即算
-- 12-11 用户（截图）："观战时有必要切换回原存档么？为什么不是对局结束后统一切回去"：切回自己的存档后人在自己存档的地图，
-- 队友在庞镇 / 挑战那个世界，观战只能对着空地。改成出局后留在这局的世界里观战，对局结束统一切回（"不在庞镇对局里"那条）；
-- 普通里武林出局时当场存一次庞镇进度（12-03 要的"弃权也存记录"照旧），挑战模式本来就不存。ROY.FORFEIT_LEAVE = true 退回出局马上切回
ROY.FORFEIT_LEAVE = false
ROY.MID_SAVE_SEC, ROY.MID_SAVE_RETRY = 300, 30
-- 12-11 用户（截图）："双人一个人先死亡，并未进入观战，但界面提示是在观战"：出局时先进观战、紧接着切回自己的存档，
-- 读档换世界把观战关了（多人模块换地图清 SPEC）、之后没人再开 → 人站在自己存档里能走，提示却写"已退出这局（观战）"。
-- 这局还在打、我已出局、存档切完了（不在读档 / 等落盘 / 换自动档）、角色出来稳了 → 重开观战（2 秒最多试一次）
function ROY.outSpecResume(tn)
    if not ROY.isOut or not (mp and mp.specStart and mp.specOn) then return end
    local st = rule().st
    if st ~= "fight" and st ~= "cd" then return end
    if SAVE and (SAVE.busy or SAVE.lwait or SAVE.post or (SAVE.inRoyale() and ROY.FORFEIT_LEAVE and not ROY.saveRefusedOut)) then return end
    if mp.specOn() then ROY.outSpecTries = nil; return end
    if ROY.settled and not ROY.settled(tn) then return end
    if tn - (ROY.outSpecAt or -1e9) < 2.0 then return end
    ROY.outSpecAt = tn
    ROY.outSpecTries = (ROY.outSpecTries or 0) + 1
    pcall(mp.specStart)
    local on = mp.specOn()
    if on or ROY.outSpecTries <= 3 then
        out("庞镇生存：已出局，观战被换世界关掉了，重开观战（第 %d 次）%s", ROY.outSpecTries, on and "，开了" or "，还没开成")
    end
end
function ROY.forfeitLeaveStep()
    if not ROY.FORFEIT_LEAVE then
        -- 出局：留在这局的世界观战，只存一次进度（每局一次；挑战 saveMid 自己不存）
        if ROY.isOut and not ROY.saveRefusedOut and SAVE.inRoyale() and SAVE.entered and not SAVE.challenge
            and ROY.outSavedMid ~= rule().mid and SAVE.saveMid and not (SAVE.busy or SAVE.lwait or SAVE.post) then
            ROY.outSavedMid = rule().mid
            local ok, code = SAVE.saveMid("出局")
            out("庞镇存档：出局，留在这局里观战，先存一次庞镇进度%s；对局结束再切回自己的存档", ok and "" or ("（没存上：" .. tostring(code) .. "，对局结束切回时照样会存）"))
        end
        return false
    end
    if not (ROY.isOut and SAVE.inRoyale() and SAVE.entered) or ROY.saveRefusedOut then return false end
    if SAVE.busy or SAVE.lwait or SAVE.post then return false end
    ROY.forfeitAt = ROY.forfeitAt or now()
    local busyUI = ROY.uiBusy()
    if busyUI and now() - ROY.forfeitAt < 60 then
        if ROY.sceneWaitLogged ~= busyUI then ROY.sceneWaitLogged = busyUI; out("庞镇存档：弃权了，%s，等关掉再存档切回", busyUI) end
        return true
    end
    ROY.sceneWaitLogged = nil
    out("庞镇存档：弃权（%s），先还原对局改动，再存庞镇进度、切回自己的存档", tostring(ROY.outPids[myPid()] or "out"))
    if mp.rulesEnd then
        local okR, errR = pcall(mp.rulesEnd, "弃权后切回自己的存档")
        if not okR then out("!! 庞镇存档：弃权前还原对局改动出错：%s", tostring(errR)) end
    else
        local okW = pcall(ROY.worldRestore, "弃权")
        if KIT then pcall(KIT.finish, "弃权") end
        out("!! 庞镇存档：基础包没有 rulesEnd（旧版多人模块），只还原了庞镇自己的改动%s", okW and "" or "（世界还原出错）")
    end
    ROY.forfeitAt = nil
    local okL, msg = SAVE.leave("弃权")
    if not okL and msg then out("!! 庞镇存档：弃权后切回没成：%s", tostring(msg)) end
    return true
end
function ROY.midSaveStep()
    if not (ROY.MID_SAVE_SEC and ROY.MID_SAVE_SEC > 0 and SAVE.saveMid) then return end
    if SAVE.challenge then return end      -- 12-11 挑战模式：一次性存档，不存
    if rule().st ~= "fight" or ROY.isOut or not ROY.on or not ROY.startAt or not SAVE.inRoyale() or not SAVE.entered then return end
    local tn = now()
    ROY.midSaveAt = ROY.midSaveAt or tn
    if tn - ROY.midSaveAt < (ROY.midSaveWait or ROY.MID_SAVE_SEC) then return end
    if ROY.dead or not ROY.settled(tn) or ROY.loading() or ROY.uiBusy() or myMap() ~= DATA.WORLD then return end
    local c0 = os.clock()
    local ok, code = SAVE.saveMid(string.format("开打 %s", fmt(tn - ROY.startAt)))
    ROY.midSaveAt = tn
    ROY.midSaveWait = ok and ROY.MID_SAVE_SEC or ROY.MID_SAVE_RETRY
    if not ok then out("!! 庞镇存档：对局中存档没存上（%s），%d 秒后再试", tostring(code), ROY.MID_SAVE_RETRY)
    else out("庞镇存档：对局中存档耗时 %.0f ms", (os.clock() - c0) * 1000) end
end
ROY.SAVE_IDLE_SEC = 8.0
ROY.SAVE_IDLE_LIVE = 1.5      -- 1 秒一拍：第二拍还不在对局里就切
-- 现在不能换关卡的原因（没有 = nil）：过场 / 游戏菜单开着 / 在铃铛界面里
function ROY.uiBusy()
    if ROY.inScene and ROY.inScene() then return "正在放过场" end
    local okM, m = pcall(function() return G.menuOpen and G.menuOpen() end)
    if okM and m == true then return "游戏菜单开着" end
    local mt
    pcall(function()
        local an = getP1().Mesh:GetAnimInstance()
        local cur = an:GetCurrentActiveMontage()
        if cur and cur:IsValid() then mt = cur:GetFName():ToString() end
    end)
    if mt and mt:find("BellInterface", 1, true) then return "在铃铛界面里" end
    return nil
end
-- 冻住刚切进庞镇存档的新角色（停在半空不掉、无敌），ROY.unfreeze 放开
ROY.FREEZE_GE = (G and G.INV_GE) or "/Game/PBZContent/Blueprint/FlowGraph/GameplayEffect/GE_FlowInvulnerable.GE_FlowInvulnerable_C"      -- 12-08 §521 2f 适配层那一个常量（老的没有 = 照旧）
ROY.FREEZE_MAX = 90.0
function ROY.freeze(p1, addr)
    if ROY.frozen and ROY.frozen.addr == addr then
        local cm
        pcall(function() cm = p1.CharacterMovement end)
        if cm and valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
        return
    end
    local inv = false
    if G.freezePawn then      -- 12-08 §523 基础包适配层同一份（速度 0 + 停移动 + 挂无敌；老基础包没有 = 下面照旧）
        local _
        _, inv = G.freezePawn(p1, "庞镇存档：新角色无敌（等摆到出生点）", ROY.FREEZE_GE)
    else
        local cm
        pcall(function() cm = p1.CharacterMovement end)
        local _ = cm and valid(cm) and pcall(function()
            cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 }
            cm:DisableMovement()
        end)
        if G.LO and G.LO.applyGE then inv = G.LO.applyGE(p1, ROY.FREEZE_GE, "庞镇存档：新角色无敌（等摆到出生点）") == true end
    end
    ROY.frozen = { addr = addr, at = now(), inv = inv }
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    out("庞镇存档：新角色出来了（%.0f, %.0f, %.0f），先冻住%s，摆到出生点再放开", l and l.X or 0, l and l.Y or 0, l and l.Z or 0,
        inv and " + 无敌" or "（无敌没挂上）")
end
function ROY.unfreeze(why)
    local f = ROY.frozen
    if not f then return end
    ROY.frozen = nil
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local addr
    pcall(function() addr = p1:GetAddress() end)
    if addr ~= f.addr then out("庞镇存档：冻住的角色已经换掉（%s），不用放开", tostring(why)); return end
    if G.unfreezePawn then      -- 12-08 §523 基础包适配层同一份（切回走路 + 撤无敌；老基础包没有 = 下面照旧）
        G.unfreezePawn(p1, f.inv, "庞镇存档：撤掉新角色无敌", ROY.FREEZE_GE)
    else
        local cm
        pcall(function() cm = p1.CharacterMovement end)
        if cm and valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end      -- MOVE_Walking
        if f.inv and G.LO and G.LO.removeGE then G.LO.removeGE(p1, ROY.FREEZE_GE, "庞镇存档：撤掉新角色无敌") end
    end
    out("庞镇存档：放开冻住的角色（%s，冻了 %.1f 秒）", tostring(why), now() - f.at)
end
-- 1 秒一次：冻住的角色摆到了出生点 / 游戏传送接下了（新世界会换新角色）/ 太久 → 放开
function ROY.freezeTick()
    local f = ROY.frozen
    if not f then return end
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local addr
    pcall(function() addr = p1:GetAddress() end)
    if addr ~= f.addr then
        -- 11-30 实测：读档时角色会连换两次（先出一个临时的，1 秒后换成正式的），只冻住第一个、正式那个照样掉进虚空。
        -- 还没摆到出生点就继续冻新换上来的；游戏传送接下了、新角色已经在出生点附近也一样，摆好那一刻（ROY.placed）放开
        ROY.frozen = nil
        if not ROY.placed and ROY.active() then ROY.freeze(p1, addr) end
        return
    end
    if ROY.placed then return ROY.unfreeze("到了出生点") end
    if SAVE and SAVE.trial and SAVE.busy == "enter" then return ROY.freeze(p1, addr) end      -- 12-23 登楼的临时存档还没读完：继续冻着，读完那一刻放开
    if ROY.isOut or not ROY.active() then return ROY.unfreeze("不在对局里 / 已出局") end
    if ROY.tp and ROY.tp.ok then
        -- 游戏传送接下了：加载完会换新角色；万一同图传送没换角色，人已经在出生点附近也放开
        return
    end
    if now() - f.at >= ROY.FREEZE_MAX then return ROY.unfreeze("等了 " .. ROY.FREEZE_MAX .. " 秒") end
    ROY.freeze(p1, addr)      -- 保持速度为 0
end
-- 玩家在不在过场 / 剧情镜头里（PlayerController.bCinematicMode）
function ROY.inScene()
    if G and G.inCutscene then return G.inCutscene() end      -- 12-08 §523 基础包适配层同一份（老基础包没有 = 下面照旧）
    local v = false
    pcall(function()
        local pc = FindFirstOf("PlayerController")
        v = pc ~= nil and pc.bCinematicMode == true
    end)
    return v
end
-- 读档换世界前：手上所有旧世界对象的引用都扔掉（不调它们的函数，东西随旧世界一起没）
function ROY.dropWorldRefs(why)
    ROY.worldGen = (ROY.worldGen or 0) + 1
    -- 12-08 §521 2b 基础包的世界代号也 +1（共享扫描缓存随之过期；不算"刚换完世界"，等稳定照旧按加载钩子那次算）
    if mp and mp.world and mp.world.bump then pcall(mp.world.bump, "里武林读档前：" .. tostring(why), true) end
    -- 12-01 诊断：切回真实存档换关卡偶发崩溃（PBZ.exe+0x128678c），换世界前记下这个世界里模组动过什么（只读日志）
    pcall(function()
        local e = BOX__.services and BOX__.services.engine
        if e and e.touchReport then for _, l in ipairs(e.touchReport(why)) do out("%s", l) end end
    end)
    for _, f in pairs(PORTAL.fx or {}) do f.closing = true end
    pcall(PORTAL.clear, nil)
    pcall(BOUND.clear, nil)
    if ROY.devDropRefs then pcall(ROY.devDropRefs) end
    ROY.forgetWorldRefs(why)
    out("庞镇生存：换世界前扔掉旧世界的对象引用（%s）", tostring(why))
end
-- 进了庞镇存档、新世界加载完：新号没有木剑就送一把（11-30 实测 AddWeaponItem(武器, 1, false, false, false) 能加）
function ROY.onRoyaleSaveLoaded()
    -- 读档会把人放回存档里的位置：这局还没到过出生点，之前发过的游戏传送作废，重新判断当前落点
    if not ROY.arrived and ROY.tp then
        out("庞镇存档：读档后人回到了存档位置，之前的游戏传送作废，重新判断落点")
        ROY.tp, ROY.placed = nil, false
        rawset(_G, "PBZ_TRAVEL_UNTIL", nil)
    end
    if ROY.sweepWorld then ROY.sweepWorld("读完庞镇存档") end
    for _, g in ipairs(ROY.START_GIFTS) do
        local okW, res = pcall(function()
            local b = FindFirstOf("PBZBackPackSubsystem")
            if b:HasWeapon(FName(g.id), g.main) then return "已经有" end
            b:AddWeaponItem(FName(g.id), g.main, false, false, false)
            return b:HasWeapon(FName(g.id), g.main) and "送了一把" or "!! 送了但读回没有"
        end)
        out("庞镇存档：%s %s", g.name, okW and tostring(res) or ("!! " .. tostring(res)))
    end
end
-- 新号开局送的兵器（没有才送；main = 主武器，否则影之武装）。12-01 用户：再多送巨凶斧、长形黑伤、双持黑伤（黑伤双刃）
ROY.START_GIFTS = {
    { id = "WoodenSwordHun", main = true, name = "木剑" },
    { id = "Long", main = true, name = "长形黑伤" },
    { id = "Double", main = true, name = "黑伤双刃" },
    { id = "BrutalAxe", main = false, name = "巨凶斧" },
}
-- ---------------------------------------------------------------- 规则说明页（12-01 用户"整理一下庞镇模式的规则说明，写在 mod 里""就像盟主模式一样有个规则介绍"）
-- 照武林盟主的 §175 规则说明页：分几页，每页最多 ROY.RULES_LINES 行，下一页 / 上一页翻。页在 init.lua 用 ui.addPage 登记（mod:royale:rules），
-- 玩法设置页（ROY.panel）第一行是入口。数字尽量从常量 / 房主的设置现算（分数、时长、Boss 时间、复活秒数…），改了常量这里跟着变；
-- 不是常量的规则（掉落种类、难度名单、阵营…）改了要手动改这里。
ROY.RULES_LINES = 11
ROY.rulesPg = 1
function ROY.rulesPages()
    local function L(zh, en) return { zh, en } end
    local waves = #ROY.waveTimes(0)
    local final = ROY.finalSec()
    local inf = ROY.infinite()
    local gifts, giftsEn = {}, {}
    for _, g in ipairs(ROY.START_GIFTS or {}) do gifts[#gifts + 1] = g.name; giftsEn[#giftsEn + 1] = g.id end
    local tierLv, tierLvEn = {}, {}
    for n = 1, 3 do
        local lo, hi
        if TIER and TIER.levelRange then lo, hi = TIER.levelRange(n) end
        tierLv[n] = (lo and hi) and string.format("%s %d–%d", ROY.tierName(n), lo, hi) or ROY.tierName(n)
        tierLvEn[n] = (lo and hi) and string.format("%s %d-%d", ROY.tierName(n, true), lo, hi) or ROY.tierName(n, true)
    end
    local lv66 = (TIER and TIER.LEVEL66) or { 25, 50 }
    local chal = ROY.isChallenge()      -- 12-11 这一局是挑战模式：存档 / 难度两行换成挑战的说明
    local lvC = (TIER and TIER.LEVELS and TIER.LEVELS[TIER.CHALLENGE or 5]) or { 1, 50 }
    local lvStep = math.floor(((TIER and TIER.LEVEL_STEP_SEC) or 180) / 60)
    local waveMin = math.floor(ROY.waveSec() / 60)
    return {
        { title = L("开局与流程", "SETUP & FLOW"), lines = {
            L("房主于玩法设置中选定模式、合作或对抗、对局时长", "THE HOST SETS MODE / CO-OP OR VERSUS / LENGTH"),
            L(string.format("本局：%s，%s", ROY.tierName(), ROY.lengthText()),
              string.format("THIS MATCH: %s, %s", ROY.tierName(nil, true), ROY.lengthText(nil, true))),
            L("参战者全员按 F1 准备后开局，未准备者观战", "EVERYONE PLAYING PRESSES F1 TO READY; OTHERS WATCH"),
            L("中途加入：先行观战，房主确认后自动入场", "JOINING MID-MATCH: WATCH FIRST, THEN ENTER"),
            chal and L("挑战模式：每次以全新角色开始，进度不保留，", "CHALLENGE: A FRESH CHARACTER EVERY TIME, NOT SAVED;")
                or L("使用独立的庞镇存档（新角色）；原存档预先保存，", "PLAYS ON A SEPARATE ROYALE SAVE (NEW CHARACTER);"),
            chal and L("  不影响庞镇存档；原存档预先保存，结束后自动切回", "  ROYALE SAVE UNTOUCHED; YOURS IS RESTORED AFTER")
                or L("  结束后自动切回，庞镇所得不计入原存档", "  YOURS IS RESTORED AFTER, ROYALE LOOT STAYS THERE"),
            L("新角色初始获得：" .. table.concat(gifts, "、"), "NEW CHARACTER GETS: " .. table.concat(giftsEn, ", ")),
            L("出生点分布于庞镇各处铃铛；对局中铃铛仅可传送", "SPAWNS ARE SPREAD OVER BELLS; BELLS ONLY TELEPORT"),
            L(string.format("受困时：小键盘 9 传送至最近的铃铛（冷却 %d 秒）", math.floor(ROY.UNSTUCK_CD)),
              string.format("STUCK: NUMPAD 9 TO THE NEAREST BELL (%d S CD)", math.floor(ROY.UNSTUCK_CD))),
            L("对局中双击 F1 弃权，观战至本局结束，不可重返", "F1 TWICE IN A MATCH = FORFEIT; WATCH TILL THE END"),
            inf and L("无限时长：不限时结算，直至全员退出", "ENDLESS: NO TIME-UP, PLAY UNTIL EVERYONE LEAVES")
                or L("时间到按分数结算，分数最高的获胜", "AT TIME-UP THE TOP SCORE WINS"),
        } },
        { title = L("Boss 与难度", "BOSSES & DIFFICULTY"), lines = {
            inf and L(string.format("Boss 每 %d 分钟一名，第 %d / %d / … 名为湮灭 Boss", waveMin, ROY.INF_FINAL_EVERY, ROY.INF_FINAL_EVERY * 2),
                      string.format("A BOSS EVERY %d MIN; EVERY %dTH IS A FINAL BOSS", waveMin, ROY.INF_FINAL_EVERY))
                or L(string.format("普通 Boss 每 %d 分钟出现一名，本局共 %d 名", waveMin, waves),
                     string.format("A BOSS EVERY %d MIN, %d THIS MATCH", waveMin, waves)),
            inf and L(string.format("Boss 点位占满时暂停刷新；每 %d 分钟小怪复活", math.floor(ROY.REVIVE_SEC / 60)),
                      string.format("NO FREE SPOT = SKIPPED; MOBS REVIVE EVERY %d MIN", math.floor(ROY.REVIVE_SEC / 60)))
                or L(string.format("湮灭 Boss 于 %s 出现，其后为玩家交锋时段", fmt(final)),
                     string.format("FINAL BOSS AT %s; THE REST IS PVP TIME", fmt(final))),
            L("Boss 于地图标记，头顶显示分数与等级", "BOSSES ARE ON THE MAP, WITH SCORE / LEVEL OVERHEAD"),
            L("怪物于玩家靠近时出现，击败后不再刷新", "MOBS SPAWN AS PLAYERS COME NEAR, NO RESPAWNS"),
            L("前三档对应原版一周目前 / 中 / 后期的怪物与 Boss", "TIERS 1-3 = EARLY / MID / LATE STORY ENEMIES"),
            L(string.format("怪物等级每 %d 分钟提升 1 级，直至上限：", lvStep), string.format("ENEMY LEVEL +1 EVERY %d MIN UNTIL MAX:", lvStep)),
            L("  " .. table.concat(tierLv, "、"), "  " .. table.concat(tierLvEn, ", ")),
            chal and L(string.format("挑战：三档小怪 + 全部 Boss，等级 %d→%d，不限时", lvC[1], lvC[2]),
                       string.format("CHALLENGE: ALL MOBS + ALL BOSSES, LV %d->%d, ENDLESS", lvC[1], lvC[2]))
                or L(string.format("六十六天：同挑战（三档小怪 + 全部 Boss，%d→%d，不限时），固定对抗", lv66[1], lv66[2]),
                     string.format("66 DAYS: AS CHALLENGE (LV %d->%d, ENDLESS), ALWAYS VERSUS", lv66[1], lv66[2])),
            L("右侧下方显示世界等级（决定新出现怪物的等级）", "WORLD LEVEL (FOR NEW SPAWNS) SHOWN AT RIGHT"),
            chal and L("难度（房主选定）：正常 / 简单 / 极易 / Baby，", "ENEMIES (HOST): NORMAL / EASY / VERY EASY / BABY,")
                or L("怪物互相伤害（房主设定，六十六天 / 挑战关闭）：", "MOB INFIGHTING (HOST; OFF ON 66 DAYS / CHALLENGE):"),
            chal and L("  怪物生命 100% / 75% / 50% / 25%，仅正常计入排行", "  ENEMY HP 100% / 75% / 50% / 25%; ONLY NORMAL IS RANKED")
                or L("  怪物互斗会受伤，奖励归完成最后一击的玩家", "  LAST HIT BY YOU = YOUR LOOT; MOB KILLS GIVE NOTHING"),
        } },
        { title = L("分数、倒下、获胜", "SCORE, DEATH, WINNING"), lines = {
            L(string.format("精英 +%d，普通 Boss +%d，湮灭 Boss +%d", ROY.SCORE_ELITE, ROY.SCORE_BOSS, ROY.SCORE_FINAL),
              string.format("ELITE +%d, BOSS +%d, FINAL BOSS +%d", ROY.SCORE_ELITE, ROY.SCORE_BOSS, ROY.SCORE_FINAL)),
            L("  宝箱不计分；击败湮灭 Boss 后对局继续", "  CHESTS GIVE NO SCORE; THE FINAL BOSS DOESN'T END IT"),
            L("对抗：击败玩家可夺取其全部分数，另加 1 分", "VERSUS: A PLAYER KILL TAKES ALL HIS SCORE + 1"),
            chal and L(string.format("挑战：每人 %d 条命，倒下保留分数，世界等级 -%d", ROY.CHAL_LIVES or 3, ROY.chalLvDrop and ROY.chalLvDrop() or 10),
                       string.format("CHALLENGE: %d LIVES, SCORE KEPT, WORLD LEVEL -%d PER DEATH", ROY.CHAL_LIVES or 3, ROY.chalLvDrop and ROY.chalLvDrop() or 10))
                or L("倒下后自身分数清零", "DYING (TO ANYONE) RESETS YOUR SCORE"),
            L(string.format("倒下不出局：%d 秒后于铃铛处复活", math.floor(ROY.RESPAWN_SEC)),
              string.format("NO ELIMINATION: RESPAWN AT A LOADED BELL IN %d S", math.floor(ROY.RESPAWN_SEC))),
            L("  败于怪物则至最近的铃铛，败于玩家则至最远的铃铛", "  MOB DEATH → NEAREST BELL, PLAYER KILL → FARTHEST"),
            L(string.format("  复活后 %d 秒内不会被怪物察觉，出手即解除", math.floor(ROY.VEIL_SEC)),
              string.format("  UNSEEN BY MOBS FOR %d S AFTER THAT, UNTIL YOU ATTACK", math.floor(ROY.VEIL_SEC))),
            L("榜首全图标记（光柱 + 头顶文字 + 地图）", "THE LEADER IS MARKED (BEAM + LABEL + MAP)"),
            L(string.format("他人名字 / 血条仅 %d 米内可见（榜首全图可见）", math.floor(ROY.TAG_RANGE)),
              string.format("OTHERS' NAMES / BARS SHOW WITHIN %d M (LEADER: ALL)", math.floor(ROY.TAG_RANGE))),
            L("时间到后依分数判定获胜者", "AT TIME-UP THE HOST ANNOUNCES THE WINNER"),
            L("获胜奖励：榕树之心 ×1（并列第一均可获得）", "WINNER PRIZE: THE BANYAN'S HEART x1 (TIES TOO)"),
        } },
        { title = L("掉落", "LOOT"), lines = {
            L("掉落真实材料与装备，收入庞镇存档背包", "REAL ITEMS, KEPT IN THE ROYALE SAVE"),
            L("掉落归完成最后一击者", "LOOT GOES TO WHOEVER LANDS THE LAST HIT"),
            L("小怪：必掉尘埃，另掉强化材料（偏向所用兵器）/ 药瓶", "MOBS: DUST ALWAYS; PLUS MATERIALS (YOUR GEAR) / POTIONS"),
            L("精英 / 宝箱 / Boss：必掉打磨 / 药瓶 / 溶剂各 1 份，另掉装备", "ELITES / CHESTS / BOSSES: 1 EACH ACC / POTION / SOLVENT MAT + GEAR"),
            L(string.format("精英恢复 %d 点暗源；尘埃：精英 / 宝箱 ×3、Boss ×10", ROY.ELITE_SPIRIT),
              string.format("ELITES: +%d EDGE CHARGE; DUST: ELITE/CHEST x3, BOSS x10", ROY.ELITE_SPIRIT)),
            L("Boss 必掉专属兵器；湮灭 Boss 另掉黑石 / 琥珀 / 记忆之花 / 幽冥鬼药", "BOSSES: OWN WEAPON; FINAL BOSS ALSO UPGRADE ITEMS + POTION"),
            L("  六十六天 / 挑战：湮灭 Boss 必掉铸魂，普通 Boss 20%", "  66 DAYS / CHALLENGE: SOUL MAT: FINAL 1, MID BOSS 20%"),
            ROY.chalRules() and L("Boss 10%（湮灭 50%）掉榕树之心；精英 / 宝箱掉两种逆炼符，各 5%", "BANYAN'S HEART: BOSS 10% (FINAL 50%); REFORGES: ELITE 5% EACH")
                or L("Boss 1%（湮灭 3%）掉榕树之心；精英 / 宝箱掉两种逆炼符，各 5%", "BANYAN'S HEART: BOSS 1% (FINAL 3%); REFORGES: ELITE 5% EACH"),
            chal and L("挑战：每击败一名 Boss，所携兵器与影武 +1 级（湮灭 +2）", "CHALLENGE: EACH BOSS = EQUIPPED WEAPONS +1 LV (FINAL +2)")
                or L("以上为固定掉落；房主可选全随机（从全部物品中抽取）", "ABOVE = FIXED LOOT; HOST MAY PICK FULLY RANDOM"),
            L(string.format("对抗中击败玩家：药 / 暗源回满、尘埃 +%d，", ROY.KILL_DUST),
              string.format("VERSUS KILL: POTIONS / CHARGES FULL, DUST +%d,", ROY.KILL_DUST)),
            L("  并获得其所携而你未有的兵器 / 影武（对方不损失）", "  PLUS HIS EQUIPPED WEAPONS YOU LACK (HE KEEPS THEM)"),
        } },
        { title = L("合作 / 对抗", "CO-OP / VERSUS"), lines = {
            L("合作：全员同队，互不伤害", "CO-OP: ONE TEAM, NO FRIENDLY FIRE"),
            L("  倒地时由队友近身数秒即可救起", "  A TEAMMATE STANDING CLOSE CAN REVIVE YOU"),
            L("对抗：各自为战 / 两队 / 三队，同队互不伤害", "VERSUS: FREE FOR ALL / 2 / 3 TEAMS"),
            L("  玩家可互相攻击，击败玩家夺取分数与奖励", "  PLAYER KILLS STEAL SCORE AND GIVE REWARDS"),
            L("两种模式的 Boss、怪物与掉落一致", "BOSSES, MOBS AND LOOT ARE THE SAME IN BOTH"),
        } },
    }
end
function ROY.rulesItems(items, T_)
    T_ = T_ or T
    local pages = ROY.rulesPages()
    local pg = math.min(math.max(1, ROY.rulesPg or 1), #pages)
    ROY.rulesPg = pg
    local p = pages[pg]
    items[#items + 1] = { label = string.format(T_("【%s】  第 %d/%d 页", "[%s]  PAGE %d/%d"), T_(p.title[1], p.title[2]), pg, #pages) }
    for i = 1, math.min(#p.lines, ROY.RULES_LINES) do
        local ln = p.lines[i]
        items[#items + 1] = { label = T_(ln[1], ln[2]) }
    end
    if pg < #pages then items[#items + 1] = { label = T_("下一页", "NEXT PAGE"), act = function() ROY.rulesPg = pg + 1 end } end
    if pg > 1 then items[#items + 1] = { label = T_("上一页", "PREVIOUS PAGE"), act = function() ROY.rulesPg = pg - 1 end } end
end
ROY.SAVE_REQUIRED = true      -- 上场要用庞镇存档（离线测试关掉）
-- 12-02 用户："规则说明 / 脱困 / 重置存档不要放在玩法设置里，不是房主的玩家完全用不了，在联机面板上加个入口收纳"：
-- 房间面板里人人都有一行"庞镇生存…"（多人模块的 tools 钩子，MODEX.each("tools", items, T, 房间玩法)），点进 mod:royale:tools 这一页
function ROY.tools(items, T_, roomMode)
    T_ = T_ or T
    local mine = roomMode == "royale" or ROY.active() or (SAVE and (SAVE.inRoyale() or SAVE.refused))
    -- 12-23 登楼也借这套临时存档（SAVE.inRoyale 为真），登楼房里不出这一行（脱困 / 重置庞镇存档在那里没意义）
    if not mine or roomMode == "tower" then return end
    if not ROY.openTools then ROY.toolsItems(items, T_); return end
    items[#items + 1] = { label = T_("里武林…（规则 / 脱困 / 庞镇存档）", "HIDDEN WULIN... (RULES / UNSTUCK / SAVE)"),
                          act = function() ROY.openTools() end }
end
-- 12-17 用户"加入口"：测试用，照真实掉落表掉一次（精英 / 宝箱 / Boss / 湮灭 Boss）。普通玩家看不到：
-- 要在 mp.txt 同目录放 royale_testdrop_on.txt 才出现（面板工具页三行 + 重启后 F3/F4/F5/F6）；只在对局中、局内背包开着时有效
ROY.TESTDROP_FILE = (ctx and ctx.mpFile and (ctx.mpFile:gsub("mp%.txt$", "royale_testdrop_on.txt"))) or nil
function ROY.testDropOn()
    if not ROY.TESTDROP_FILE then return false end
    local okF, f = pcall(io.open, ROY.TESTDROP_FILE, "r")
    if okF and f then f:close(); return true end
    return false
end
function ROY.testDrop(kind, why)
    if not ROY.testDropOn() then return false end
    if not (KIT and KIT.live) then
        out("!! 测试掉落（%s）：局内背包没开（要在里武林对局中）", tostring(kind))
        if ctx.notice then ctx.notice(T("测试掉落", "TEST DROP"), T("要在里武林对局中", "Only during a Hidden Wulin match"), 2.5) end
        return false
    end
    out("测试掉落：%s（%s）", tostring(kind), tostring(why or "?"))
    local ok, err = pcall(function()
        if kind == "elite" then
            local _, _, sum = KIT.mobDrop(0, "elite", nil)
            if ROY.eliteSpirit then ROY.eliteSpirit("测试掉落", T("测试精英", "TEST ELITE"), sum and (" · " .. sum) or nil, sum and 2.5 or nil) end
        elseif kind == "chest" then
            KIT.chestDrop("测试")
        elseif kind == "boss" then
            KIT.bossDrop("challenge1", nil)
        elseif kind == "final" then
            KIT.bossDrop("final", nil)
        end
    end)
    if not ok then out("!! 测试掉落（%s）出错：%s", tostring(kind), tostring(err)) end
    return ok
end

-- 12-22 用户"需要你刷个 boss 出来"（左殇还没在庞镇刷出来过）：测试开关开着时，在面前 8 米排一只指定 Boss，
-- 走正常的共享 Boss 路（services.boss.request → M_BOSS），按挑战 Boss 计分 / 掉落；阶段号用 challenge90–97（平时排不到）
ROY.TEST_BOSS_STAGE = "challenge97"
function ROY.testBoss(id, why)
    if not ROY.testDropOn() then return false end
    local function fail(msg)
        out("!! 测试刷 Boss（%s）：%s", tostring(id), msg)
        if ctx.notice then ctx.notice(T("测试刷 Boss", "TEST BOSS"), msg, 3.0) end
        return false
    end
    if not ROY.active() then return fail(T("要在里武林对局中", "Only during a Hidden Wulin match")) end
    local rec
    for _, b in ipairs(ROY.bossList()) do if b.id == id then rec = b; break end end
    if not rec then return fail(T("这一档的 Boss 名单里没有它（左殇只在逆天者 / 六十六天 / 挑战）", "not in this difficulty's boss list")) end
    local p1, l = ROY.here()
    if not (p1 and l) then return fail(T("读不到位置", "no position")) end
    local fx, fy = 1, 0
    pcall(function() local f = p1:GetActorForwardVector(); fx, fy = f.X, f.Y end)
    local at = { x = l.X + fx * 800, y = l.Y + fy * 800, z = l.Z + 50 }
    if not (BOX__.services and BOX__.services.boss) then return fail(T("Boss 服务没开", "boss service unavailable")) end
    -- 12-22 02:46：第二次点还用 challenge97 = 拿到第一只（在 200 米外），提示却写"排上了"。每点一次换一个阶段号（97 → 90 轮着用）
    ROY.testBossN = ((ROY.testBossN or 0) % 8) + 1
    local stage = "challenge" .. (98 - ROY.testBossN)
    local ok, r = pcall(BOX__.services.boss.request, stage, myPid(), rec, at)
    out("测试刷 Boss：%s（%s，%s）@ (%.0f, %.0f, %.0f)：%s", tostring(rec.name or id), stage, tostring(why), at.x, at.y, at.z,
        ok and (r and "排上了" or "没排上（这个阶段已经有一只？）") or ("!! " .. tostring(r)))
    if ctx.notice then ctx.notice(T("测试刷 Boss", "TEST BOSS"), tostring(rec.name or id) .. (ok and r and T(" · 面前 8 米", " · 8 m ahead") or T(" · 没排上", " · failed")), 3.0) end
    return ok and r
end

-- 12-22 测隐藏 Boss 用（royale_testdrop_on.txt；用户"同时刷三个湮灭 boss 在我面前，临时让我的生命到 100000、攻击到 10000"）：
-- 面前左 / 中 / 右各刷一只湮灭 Boss（无限局里阶段号 10 的倍数 = 湮灭 Boss；每点一次往后挪 30 个号），自己临时 生命 100000 / 攻击 10000，
-- 这局结束（ROY.onStop）还原。打死这 3 只 = 正常满 3 只湮灭 Boss → 出隐藏左殇
ROY.TEST_BUFF = { Health_Max = 100000, Health = 100000, Attack = 10000 }
function ROY.testBuffOn(why)
    local p1 = getP1 and getP1()
    if not (p1 and G.attrModSet and G.attrOf) then return false end
    if not ROY.testBuffOrig then
        ROY.testBuffOrig = { Health_Max = G.attrOf(p1, "Health_Max"), Attack = G.attrOf(p1, "Attack") }
    end
    local res = {}
    for _, k in ipairs({ "Health_Max", "Health", "Attack" }) do
        local ok, r1, r2 = pcall(G.attrModSet, p1, k, ROY.TEST_BUFF[k])
        res[#res + 1] = string.format("%s→%s %s", k, tostring(G.attrOf(p1, k)), (ok and r1) and "" or ("!! " .. tostring(ok and r2 or r1)))
    end
    out("测试隐藏 Boss（%s）：临时属性（原 生命上限 %s / 攻击 %s）：%s", tostring(why), tostring(ROY.testBuffOrig.Health_Max), tostring(ROY.testBuffOrig.Attack), table.concat(res, "，"))
    return true
end
function ROY.testBuffOff(why)
    local o0 = ROY.testBuffOrig
    if not o0 then return end
    ROY.testBuffOrig = nil
    local p1 = getP1 and getP1()
    if not (p1 and G.attrModSet and G.attrOf) then out("!! 测试隐藏 Boss：%s 时读不到角色，临时属性没还原", tostring(why)); return end
    local res = {}
    for _, kv in ipairs({ { "Attack", o0.Attack }, { "Health_Max", o0.Health_Max }, { "Health", math.min(tonumber(G.attrOf(p1, "Health")) or 0, tonumber(o0.Health_Max) or 0) } }) do
        if kv[2] then
            local ok, r1, r2 = pcall(G.attrModSet, p1, kv[1], kv[2])
            res[#res + 1] = string.format("%s→%s %s", kv[1], tostring(G.attrOf(p1, kv[1])), (ok and r1) and "" or ("!! " .. tostring(ok and r2 or r1)))
        end
    end
    out("测试隐藏 Boss：%s，临时属性还原：%s", tostring(why), table.concat(res, "，"))
end
function ROY.testDiagStep(tn)
    local dg = ROY.testDiag
    if not dg or tn < dg.at then return end
    ROY.testDiag = nil
    local ms = BOX__.services and BOX__.services.mobs
    local _, l = ROY.here()
    for _, stage in ipairs(dg.stages) do
        local d = ms and ms.bossDef and ms.bossDef(stage)
        local loc = d and ms.locals and ms.locals[d.id]
        local a = loc and loc.a
        local info = "本机没生成（不是我当主人 / 还没认领）"
        if a then
            local x, y, z, hid, vis, ok = nil, nil, nil, "?", "?", valid(a)
            pcall(function() local v = a:K2_GetActorLocation(); x, y, z = v.X, v.Y, v.Z end)
            pcall(function() hid = tostring(a.bHidden) end)
            pcall(function() vis = tostring(a.Mesh and a.Mesh:IsVisible()) end)
            local dist = (x and l) and math.sqrt((x - l.X) ^ 2 + (y - l.Y) ^ 2 + (z - l.Z) ^ 2) / 100 or -1
            info = string.format("在 (%.0f, %.0f, %.0f) 离我 %.1f 米（排的点 %.0f, %.0f, %.0f）、有效 %s、bHidden %s、模型可见 %s", x or 0, y or 0, z or 0, dist,
                d.x or 0, d.y or 0, d.z or 0, tostring(ok), hid, vis)
        end
        out("测试隐藏 Boss（3 秒后）：%s #%s %s：%s", stage, tostring(d and d.id), d and tostring(d.dead and "已死" or "活着") or "没有这个阶段", info)
    end
end
function ROY.testStageReset() ROY.testFinalN, ROY.testNormN = 0, 0 end
function ROY.testHidden(why)
    if not ROY.testDropOn() then return false end
    local function fail(msg)
        out("!! 测试隐藏 Boss：%s", msg)
        if ctx.notice then ctx.notice(T("测试隐藏 Boss", "TEST HIDDEN BOSS"), msg, 3.0) end
        return false
    end
    if not ROY.active() then return fail(T("要在里武林对局中", "Only during a Hidden Wulin match")) end
    if not ROY.hiddenOn() then return fail(T("只有挑战 / 六十六天有隐藏 Boss", "Challenge / 66 Days only")) end
    if not ROY.infinite() then return fail(T("要无限时长的局", "Needs an endless match")) end
    local pool = TIER and TIER.finalPool and TIER.finalPool(ROY.tier()) or {}
    if #pool == 0 then return fail(T("这一档没有湮灭 Boss", "no final boss in this tier")) end
    local p1, l = ROY.here()
    if not (p1 and l) then return fail(T("读不到位置", "no position")) end
    local fx, fy = 1, 0
    pcall(function() local f = p1:GetActorForwardVector(); fx, fy = f.X, f.Y end)
    -- 12-22 04:23 实测"测试工具都不刷了"：以前湮灭用 1900–1980 三组轮着、普通用 1802–1898，按几次就用完 / 撞上这局已经死了的号
    -- （同一阶段号只排一次，拿到的是死了的那只）。改成这局里一直往后排：湮灭 challenge1000、1010…（10 的倍数），
    -- 普通 1002、1004…（偶数、跳过 10 的倍数），都在隐藏 Boss 的号（1705 起的奇数）前面；换局从头（ROY.testStageReset）
    local function nextFinal()
        ROY.testFinalN = (ROY.testFinalN or 0) + 1
        return 990 + 10 * ROY.testFinalN
    end
    local names = {}
    -- 12-22 用户"刷三个每次只看到 2 个"：以前左 / 中 / 右各 6 米，侧面那只可能刷进墙 / 地形里 → 改成正前方一条线 8 / 14 / 20 米，
    -- 3 秒后各看一眼（ROY.testDiagStep）
    ROY.testDiag = { at = (now and now() or 0) + 3.0, stages = {} }
    for i = 1, 3 do
        local rec = pool[math.random(#pool)]
        local d = 800      -- 12-22 用户"都刷在 8 米就好"
        local at = { x = l.X + fx * d, y = l.Y + fy * d, z = l.Z + 50 }
        local stage = "challenge" .. nextFinal()
        if tonumber(stage:match("%d+")) >= 1700 then return fail(T("这局测试用的阶段号用完了，开新的一局", "test stages used up, start a new match")) end
        local ok, r = pcall(BOX__.services.boss.request, stage, myPid(), rec, at)
        out("测试隐藏 Boss（%s）：面前 %.0f 米刷湮灭 Boss %s（%s）：%s", tostring(why), d / 100, tostring(rec.name or rec.id), stage, ok and (r and "排上了" or "没排上") or ("!! " .. tostring(r)))
        names[#names + 1] = tostring(rec.name or rec.id)
        ROY.testDiag.stages[#ROY.testDiag.stages + 1] = stage
    end
    -- 12-22 用户"再刷 10 个普通 Boss"（隐藏左殇还要 20 只普通 Boss）：再往前 26–34 米两排各 5 只，左右隔 4 米。
    -- 阶段号 challenge1802 起的偶数、跳过 10 的倍数（不算湮灭、不和隐藏 Boss 的奇数号撞），每点一次接着往后排
    local cpool = TIER and TIER.challengePool and TIER.challengePool(ROY.tier()) or {}
    local nn = 0
    for i = 1, (#cpool > 0 and 10 or 0) do
        local m
        repeat ROY.testNormN = (ROY.testNormN or 0) + 1; m = 1000 + 2 * ROY.testNormN until m % 10 ~= 0
        if m >= 1700 then break end
        local rec = cpool[math.random(#cpool)]
        local d = 800      -- 12-22 用户"都刷在 8 米就好"
        local at = { x = l.X + fx * d, y = l.Y + fy * d, z = l.Z + 50 }
        local ok, r = pcall(BOX__.services.boss.request, "challenge" .. m, myPid(), rec, at)
        if ok and r then nn = nn + 1 end
        out("测试隐藏 Boss（%s）：刷普通 Boss %s（challenge%d）：%s", tostring(why), tostring(rec.name or rec.id), m, ok and (r and "排上了" or "没排上") or ("!! " .. tostring(r)))
    end
    ROY.testBuffOn(why)
    out("测试隐藏 Boss：普通 Boss 刷了 %d 只；现在已打死 湮灭 %d 只 / 普通 %d 只", nn, ROY.finalsKilled(), ROY.normalsKilled())
    if ctx.notice then ctx.notice(T("测试隐藏 Boss", "TEST HIDDEN BOSS"), T("面前 3 只湮灭 Boss + 10 只普通 Boss · 生命 100000 / 攻击 10000（这局结束还原）", "3 FINAL + 10 BOSSES · HP 100000 / ATK 10000 (UNTIL MATCH END)"), 4.0) end
    return true
end

function ROY.toolsItems(items, T_)
    T_ = T_ or T
    if ROY.openRules then      -- 12-01 用户"像盟主模式一样有个规则介绍"：说明都在规则页（ROY.rulesPages），这里只留入口
        items[#items + 1] = { label = T_("规则说明…", "RULES (HOW TO PLAY / SCORE)..."), act = function() ROY.rulesPg = 1; ROY.openRules() end }
    end
    do      -- 12-11 挑战排行榜（排位 mod 里的页；没装排位 = 不列）
        local rk = ROY.rankedSvc and ROY.rankedSvc()
        if rk and rk.openChalFrom then
            items[#items + 1] = { label = T_("挑战排行榜（分数 / Boss / 精英 / 小怪）…", "CHALLENGE BOARD (SCORE / BOSS / ELITE / MOB)..."),
                                  act = function() rk.openChalFrom(ROY.toolsPageId or "main") end }
        end
    end
    if ROY.testDropOn() and KIT and KIT.live then      -- 测试用（royale_testdrop_on.txt）
        items[#items + 1] = { label = T_("测试：掉一次精英掉落（F3）", "TEST: ELITE DROP (F3)"), act = function() ROY.testDrop("elite", "面板") end }
        items[#items + 1] = { label = T_("测试：开一次宝箱（F4）", "TEST: CHEST DROP (F4)"), act = function() ROY.testDrop("chest", "面板") end }
        items[#items + 1] = { label = T_("测试：掉一次 Boss 掉落（F5）", "TEST: BOSS DROP (F5)"), act = function() ROY.testDrop("boss", "面板") end }
        if ROY.CORPSE and ROY.CORPSE.enabled() then      -- 12-21 测试遗物：面前放一块墓碑（满级木剑）
            items[#items + 1] = { label = T_("测试：面前放一块墓碑（满级木剑）", "TEST: GRAVE AHEAD (MAX WOODEN SWORD)"), act = function() ROY.CORPSE.testGrave("面板") end }
        end
        items[#items + 1] = { label = T_("测试：面前刷左殇（Boss）", "TEST: SPAWN ZUO SHANG AHEAD"), act = function() ROY.testBoss("BP_Monster_ZuoShang", "面板") end }
        items[#items + 1] = { label = T_("测试：面前刷 3 只湮灭 + 10 只普通 Boss + 临时生命 10 万 / 攻击 1 万", "TEST: 3 FINAL + 10 BOSSES + HP 100K / ATK 10K"), act = function() ROY.testHidden("面板") end }
    end
    if ROY.CORPSE and ROY.CORPSE.enabled() and ROY.active() and playing() then      -- 12-21 跑尸前领开号装备
        items[#items + 1] = { label = T_("领取补给（1 级初始装备，已持有者除外）", "SUPPLIES (STARTER GEAR, LEVEL 1)"), act = function() ROY.CORPSE.supply("面板") end }
    end
    if ROY.active() and playing() and (rule().st == "fight" or rule().st == "cd") then
        items[#items + 1] = { label = T_("脱困：恢复操作并传送至最近铃铛（小键盘 9）", "UNSTUCK: RESTORE CONTROLS + NEAREST BELL (NUMPAD 9)"),
            act = function() ROY.unstuck("面板") end }
    end
    if SAVE and not ROY.active() then
        -- 11-30 用户："存档切换只保留手动还原的功能，无法主动切换到庞镇存档"（进庞镇存档只在开局时自动）
        if SAVE.inRoyale() then
            items[#items + 1] = { label = SAVE.challenge and T_("手动还原：返回我的存档（挑战角色不保留）", "RESTORE: BACK TO MY SAVE (CHALLENGE CHAR IS DISCARDED)")
                    or T_("手动还原：返回我的存档（保留庞镇进度）", "RESTORE: BACK TO MY SAVE (ROYALE PROGRESS IS KEPT)"),
                act = function() local okE, msg = SAVE.leave("面板"); if not okE and msg and ctx.notice then ctx.notice(msg, "", 2.5) end end }
        end
    end
    -- 12-01 用户："mod 里也应该有个选项「重置庞镇存档」"：不在庞镇存档里就一直有（对局中被拒也有），点两次确认；
    -- 重置后下次进庞镇开一个新号（旧的庞镇进度作废，真实进度不动）；对局中被拒时重置完马上按新号进
    if SAVE and SAVE.resetSave and not SAVE.inRoyale() and not SAVE.busy then
        local armed = ROY.resetArmAt and now() - ROY.resetArmAt < 5.0
        local lbl
        if armed then
            lbl = T_("再次点击确认：重置庞镇存档（原庞镇进度作废）", "CLICK AGAIN TO CONFIRM: RESET ROYALE SAVE")
        elseif SAVE.refused then
            lbl = T_("重置庞镇存档（校验不符，创建新角色）", "RESET ROYALE SAVE (MISMATCH; NEW CHARACTER)")
        else
            lbl = T_("重置庞镇存档（下次进入时创建新角色）", "RESET ROYALE SAVE (NEW CHARACTER NEXT TIME)")
        end
        items[#items + 1] = { label = lbl, act = function()
            if not (ROY.resetArmAt and now() - ROY.resetArmAt < 5.0) then ROY.resetArmAt = now(); return end
            ROY.resetArmAt = nil
            if SAVE.resetSave() and ctx.notice then
                ctx.notice(T("庞镇存档已重置", "ROYALE SAVE RESET"), T("下次进入庞镇时创建新角色", "New character next time"), 3.0)
            end
        end }
    end
end
-- 12-21 房主改难度（面板 / 开房菜单共用）：进挑战固定合作、进六十六天固定对抗（只改内存，切出来换回原来的）；
--   挑战 / 六十六天固定无限时长，切走按面板原来选的时长
function ROY.setTier(n)
    n = tonumber(n)
    if not (TIER and TIER.valid(n)) then return false end
    local wasFix = ROY.fixedCoop(ROY.cfg.tier)
    ROY.cfg.tier = n
    if TIER.cat(n) == "chal" then ROY.lastChalTier = n elseif TIER.cat(n) == "col" then ROY.lastColTier = n end
    local nowFix = ROY.fixedCoop(n)
    if TEAMS and nowFix ~= nil then
        if wasFix == nil then ROY.preChalCoop = TEAMS.coop end
        TEAMS.coop = nowFix
    elseif TEAMS and wasFix ~= nil and ROY.preChalCoop ~= nil then TEAMS.coop = ROY.preChalCoop; ROY.preChalCoop = nil end
    local m = ROY.runMin()
    ROY.tl = m == ROY.RUN_MIN_INF and ROY.INF_RUN_SEC or m * 60
    out("庞镇生存（难度）：房主改成 %s%s", ROY.tierName(n), ROY.isChallenge(n) and "（挑战模式：无限时长、每次新角色不保存）" or "")
    if mp.tagRefresh then mp.tagRefresh() end      -- 12-06 房间标签带难度（快捷入口按它认房间）
    return true
end
-- 大类里该用哪一档：挑战 / 收集回到上次选的子类（没选过 = 单人 / 收集1）
function ROY.catTier(c)
    if c == "chal" then return ROY.lastChalTier or TIER.CHALLENGE end
    if c == "d66" then return TIER.SIXTYSIX end
    return ROY.lastColTier or 1
end
function ROY.stepTierCat()
    local cur = TIER.cat(ROY.cfg.tier or TIER.DEFAULT)
    local cats, i = TIER.CATS, 1
    for k, c in ipairs(cats) do if c == cur then i = k end end
    return ROY.setTier(ROY.catTier(cats[i % #cats + 1]))
end
-- 12-21 用户"开房间时选了里武林后再弹出一个菜单，从三个大类里选一个"：基础包开房页的二级菜单（多人模块 MP.hostModes 的 subs）
function ROY.hostSubs(T_)
    T_ = T_ or T
    if not (TIER and TIER.CATS) then return nil end
    local list, cur = {}, TIER.cat(ROY.cfg.tier or TIER.DEFAULT)
    for _, c in ipairs(TIER.CATS) do
        local sub = c == "chal" and T_("排行榜 · 3 条命 · 合作（单双人随房间人数）", "LEADERBOARD · 3 LIVES · CO-OP (SOLO WHEN ALONE)")
                    or c == "d66" and T_("不限复活 · 对抗 · 1→50 级", "ENDLESS RESPAWN · VERSUS · LV 1→50")
                    or T_("可在六十六天模式使用", "GEAR CARRIES INTO 66 DAYS")      -- 12-21 用户"收集那行改为 收集装备（可在六十六天模式使用）"
        local title = c == "col" and T_("收集装备", "GEAR COLLECTING") or T_(TIER.catName(c), TIER.catName(c, true))
        list[#list + 1] = { key = c, title = title, sub = sub, last = c == cur, size = c == "chal" and ROY.CHAL_ROOM or nil,
                            preset = function() ROY.setTier(ROY.catTier(c)) end }
    end
    return list
end
function ROY.panel(items, T_)
    T_ = T_ or T
    local chalFix = ROY.chalRules()      -- 12-11 挑战模式：模式（合作）/ 人数 / 密度 / 刷怪点 都固定；12-21 六十六天：模式（对抗）/ 时长 / 密度 / 刷怪点 / 掉落固定
    local fixTag = ROY.isChallenge() and T_("（挑战模式固定）", " (FIXED IN CHALLENGE)") or T_("（六十六天固定）", " (FIXED ON 66 DAYS)")
    if TEAMS then
        local first = #items + 1
        local fc = ROY.fixedCoop()
        if fc ~= nil and TEAMS.coop ~= fc and isHost() then      -- 12-21 存过的难度就是挑战 / 六十六天：模式按这档固定（只改内存）
            if ROY.preChalCoop == nil then ROY.preChalCoop = TEAMS.coop end
            TEAMS.coop = fc
        end
        -- 六十六天固定对抗，但对抗的分队（各自为战 / 分队）房主照常能改；挑战整块固定
        TEAMS.panel(items, T_, (rule().st or "idle") == "idle" and not ROY.isChallenge())      -- 模式：合作 / 对抗（+ 对抗的分队）
        if chalFix and items[first] then
            local coopF = ROY.fixedCoop()
            -- 对抗的分队行照常显示（房主在房间设置里定）；合作说明行 / 模式行按固定模式写
            items[first].label = string.format(T_("合作 / 对抗：< %s >", "CO-OP / VERSUS: < %s >"), coopF and T_("合作", "CO-OP") or T_("对抗", "VERSUS")) .. fixTag
            items[first].act = nil
        end
    end
    -- 12-21 难度：三个大类（挑战 → 六十六天 → 收集，点着换）；挑战下面单人 / 双人、收集下面 收集1–3 各一行子类
    --   （六十六天没有子类）。房主在对局外能点；客机只显示
    do
        local n = ROY.tierShown()
        local idle = (rule().st or "idle") == "idle" and not ROY.active()
        local can = isHost() and idle and TIER and TIER.cat
        local hostTag = (not isHost()) and T_("（房主设定）", " (HOST)") or ""
        local clickTag = T_("（点击切换）", " (CLICK TO CHANGE)")
        if TIER and TIER.cat then
            local c = n and TIER.cat(n) or nil
            local lbl = string.format(T_("模式：< %s >", "MODE: < %s >"),
                                      c and T_(TIER.catName(c), TIER.catName(c, true)) or T_("等待房主", "?"))
            items[#items + 1] = { label = lbl .. (can and clickTag or hostTag),
                                  act = can and function() ROY.stepTierCat() end or nil }
            if c == "chal" then
                local duo = n == TIER.CHALLENGE2
                items[#items + 1] = { keep = true, label = string.format(T_("    挑战人数：< %s >", "    CHALLENGE: < %s >"),
                                          duo and T_("双人", "DUO") or T_("单人", "SOLO")) .. (can and T_("（随房间人数）", " (BY ROOM SIZE)") or hostTag) }      -- 12-29 不能手动选了，见 ROY.autoTeam
                items[#items + 1] = { label = string.format(T_("    难度：< %s >", "    DIFFICULTY: < %s >"), TIER.easeText(ROY.ease(), T_)) .. (can and clickTag or hostTag),
                                      act = can and function() ROY.setEase(TIER.easeOk(ROY.cfg.ease) % #TIER.EASE + 1) end or nil }
            elseif c == "col" then
                items[#items + 1] = { label = string.format(T_("    收集：< %s >", "    COLLECT: < %s >"),
                                          T_(TIER.colName(n), TIER.colName(n, true))) .. (can and clickTag or hostTag),
                                      act = can and function() ROY.setTier(n % 3 + 1) end or nil }
            end
        else
            items[#items + 1] = { label = string.format(T_("模式：%s", "MODE: %s"), T_(ROY.tierName(n), ROY.tierName(n, true))) .. hostTag }
        end
    end
    do      -- 12-01 对局时长：10 分钟一档，最多 60；房主在对局外点着换（10 → 20 → … → 60 → 无限 → 10，12-03 加无限）
        local idle = (rule().st or "idle") == "idle" and not ROY.active()
        local act
        if isHost() and idle and not chalFix then      -- 12-11 挑战 / 12-21 六十六天固定无限
            act = function()
                local m = ROY.validMin(ROY.cfg.minutes) and ROY.cfg.minutes or ROY.RUN_MIN_DEFAULT
                if m == ROY.RUN_MIN_INF then m = ROY.RUN_MIN_STEP
                elseif m >= ROY.RUN_MIN_MAX then m = ROY.RUN_MIN_INF
                else m = m + ROY.RUN_MIN_STEP end
                ROY.cfg.minutes, ROY.tl = m, m == ROY.RUN_MIN_INF and ROY.INF_RUN_SEC or m * 60
                if mp.tagRefresh then mp.tagRefresh() end      -- 12-06 房间标签带时长
                out("庞镇生存（时长）：房主改成 %s", ROY.lengthText(m))
            end
        end
        local lbl = string.format(T_("对局时长：< %s >", "MATCH LENGTH: < %s >"), T_(ROY.lengthText(), ROY.lengthText(nil, true)))
        if chalFix then lbl = lbl .. fixTag
        elseif act then lbl = lbl .. T_("（点击切换）", " (CLICK TO CHANGE)")
        elseif not isHost() then lbl = lbl .. T_("（房主设定）", " (HOST)") end
        items[#items + 1] = { label = lbl, act = act }
        -- 12-03 小怪密度：不限制 → 5 → 10 → 15 → 20 → 不限制（数越小怪越密）
        local sAct
        if isHost() and idle and not chalFix then
            sAct = function()
                local cur, nxt = ROY.validSpot(ROY.cfg.spot) and ROY.cfg.spot or ROY.SPOT_DEFAULT, ROY.SPOT_OPTS[1]
                for i, o in ipairs(ROY.SPOT_OPTS) do if o == cur then nxt = ROY.SPOT_OPTS[i % #ROY.SPOT_OPTS + 1] end end
                ROY.cfg.spot = nxt
                out("庞镇生存（小怪密度）：房主改成 %s", ROY.spotText(nxt))
            end
        end
        local sl = string.format(T_("小怪密度：< %s >", "MOB DENSITY: < %s >"), T_(ROY.spotText(), ROY.spotText(nil, true)))
        if chalFix then sl = sl .. fixTag
        elseif sAct then sl = sl .. T_("（点击切换，数值越小越密集）", " (CLICK; SMALLER = DENSER)")
        elseif not isHost() then sl = sl .. T_("（房主设定）", " (HOST)") end
        items[#items + 1] = { label = sl, act = sAct }
        -- 12-03 每个点刷几成：10 → 20 → … → 100 → 10
        local cAct
        if isHost() and idle and not chalFix then
            cAct = function()
                local cur, nxt = ROY.validChance(ROY.cfg.chance) and ROY.cfg.chance or ROY.CHANCE_DEFAULT, ROY.CHANCE_OPTS[1]
                for i, o in ipairs(ROY.CHANCE_OPTS) do if o == cur then nxt = ROY.CHANCE_OPTS[i % #ROY.CHANCE_OPTS + 1] end end
                ROY.cfg.chance = nxt
                out("庞镇生存（刷怪几成）：房主改成每个点 %d%%", nxt)
            end
        end
        local cl = string.format(T_("刷新点出怪率：< %d%% >", "SPAWN POINTS USED: < %d%% >"), ROY.chanceP())
        if chalFix then cl = cl .. fixTag
        elseif cAct then cl = cl .. T_("（点击切换）", " (CLICK TO CHANGE)")
        elseif not isHost() then cl = cl .. T_("（房主设定）", " (HOST)") end
        items[#items + 1] = { label = cl, act = cAct }
        -- 12-15 掉落方式：固定掉落 ↔ 全随机掉落（默认固定；挑战模式固定）
        local lAct
        if isHost() and idle and not chalFix then
            lAct = function()
                local cur = ROY.cfg.lootRandom
                if cur == nil then cur = ROY.LOOT_RANDOM_DEFAULT end
                ROY.cfg.lootRandom = not cur
                if mp.tagRefresh then mp.tagRefresh() end      -- 房间标签带掉落方式（快捷入口只进固定掉落的房）
                out("庞镇生存（掉落方式）：房主改成 %s", ROY.lootText(ROY.cfg.lootRandom))
            end
        end
        local rnd = ROY.lootRandom()
        local ll = string.format(T_("掉落方式：< %s >", "LOOT: < %s >"), T_(ROY.lootText(rnd), ROY.lootText(rnd, true)))
        if chalFix then ll = ll .. fixTag
        elseif lAct then ll = ll .. T_("（点击切换）", " (CLICK TO CHANGE)")
        elseif not isHost() then ll = ll .. T_("（房主设定）", " (HOST)") end
        items[#items + 1] = { label = ll, act = lAct }
        items[#items + 1] = { label = rnd and T_("  兵器 / 饰品 / 药从全部物品中随机掉落", "  GEAR DROPS FROM THE WHOLE POOL (OLD 66 DAYS TABLE)")
            or ((TIER and TIER.native and not TIER.native(ROY.tier() or ROY.cfg.tier))
                and T_("  Boss 掉落专属兵器，精英 / 宝箱掉落三档全部物品", "  BOSSES DROP THEIR OWN WEAPON, ELITES / CHESTS GEAR OF ALL TIERS")
                or T_("  Boss 掉落专属兵器，精英 / 宝箱掉落本档物品", "  BOSSES DROP THEIR OWN WEAPON, ELITES / CHESTS THE TIER'S GEAR")) }
    end
    do      -- 12-01 怪物互殴掉血：房主随时可切（交手中也行，下一拍各台就按新的算）；六十六天强制关
        local on = ROY.mobFight()
        local forced = ROY.mobFightForced()
        local act
        if isHost() and not forced then
            act = function()
                ROY.cfg.mobFight = not (ROY.cfg.mobFight ~= false)
                out("庞镇生存：怪物互殴掉血 %s", ROY.cfg.mobFight and "开" or "关")
            end
        end
        local lbl = string.format(T_("怪物互相伤害：< %s >", "MOB INFIGHTING DAMAGE: < %s >"), on and T_("开", "ON") or T_("关", "OFF"))
        if forced then lbl = lbl .. fixTag
        elseif not isHost() then lbl = lbl .. T_("（房主设定）", " (HOST)") end
        items[#items + 1] = { label = lbl, act = act }
        items[#items + 1] = { label = on and T_("  怪物互斗会受伤，奖励归完成最后一击的玩家", "  MOBS HURT EACH OTHER; LAST HIT BY YOU = YOUR LOOT")
            or T_("  怪物之间不造成伤害", "  MOBS CAN'T HURT EACH OTHER") }
    end
    -- 真实转移（动真背包 / 存档）11-24 起不再提供开关：默认关时整行不显示；
    -- 只有被代码打开过（ROY.cfg.transfer = true）才显示，好让房主关掉。
    if ROY.cfg.transfer then
        local act
        if isHost() and not ROY.active() then
            act = function()
                ROY.cfg.transfer = not ROY.cfg.transfer
                out("庞镇生存：PvP 真实转移 %s", ROY.cfg.transfer and "开" or "关")
            end
        end
        local state = ROY.active() and not ROY.transferReady() and T_("日志或存档身份不可用", "STORAGE UNAVAILABLE")
            or T_("开", "ON")
        items[#items + 1] = { label = string.format(T_("PvP 真实转移：< %s >", "REAL PVP TRANSFER: < %s >"), state), act = act }
    end
    local report = ROY.reconciliation()
    if report.error then items[#items + 1] = { label = T_("持久日志异常", "JOURNAL ERROR") } end
    if #report.pending > 0 then
        items[#items + 1] = { label = string.format(T_("未决战利品事务：%d", "PENDING LOOT TRANSACTIONS: %d"), #report.pending) }
    end
    local shown = 0
    for _, record in ipairs(report.pending) do
        if shown < 3 and record.phase == "review" and record.ownerKey == saveIdentity() then
            shown = shown + 1
            local key = record.key
            local recheck = not ROY.active() and function()
                BOX__.services.transfer.resolve(key, "recheck")
                out("Royale reconciliation %s: %s", key, tostring(record.reason))
            end or nil
            local adopt = not ROY.active() and function()
                if ROY.adoptKey ~= key or now() > (ROY.adoptUntil or 0) then
                    ROY.adoptKey, ROY.adoptUntil = key, now() + 5
                    if ctx.notice then ctx.notice(T_("确认采纳当前背包？", "ADOPT CURRENT INVENTORY?"), T_("再次确认；不会补发或退还物品", "CONFIRM AGAIN; NO ITEMS WILL BE REISSUED"), 5) end
                    return
                end
                local ok = BOX__.services.transfer.resolve(key, "adopt_current")
                ROY.adoptKey, ROY.adoptUntil = nil, nil
                out("Royale adopt-current %s: %s", key, tostring(ok))
            end or nil
            items[#items + 1] = { label = string.format(T_("事务 %d：重新核对", "TRANSACTION %d: RECHECK"), shown), act = recheck }
            items[#items + 1] = { label = string.format(T_("事务 %d：采纳当前背包", "TRANSACTION %d: ADOPT CURRENT"), shown), act = adopt }
        end
    end
    if #(ROY.bossErrors or {}) > 0 then
        items[#items + 1] = { label = string.format(T_("Boss 状态异常：%d（日志）", "BOSS ERRORS: %d (LOG)"), #ROY.bossErrors) }
    end
end

function ROY.summary()
    if not ROY.active() then return nil end
    return string.format(T("里武林 · %d 人", "WULIN · %d P"), #(mp.roster and mp.roster() or {}))
end

-- 真实转移（真背包 / 存档）默认关：11-24 起胜者拿败者的局内背包（ry|k，docs/ROYALE_KIT.md），不动存档。
ROY.cfg = { transfer = false, tier = TIER and TIER.DEFAULT or 4, mobFight = true, minutes = 30, spot = 10, chance = 100, lootRandom = false }      -- spot：12-03 小怪密度（米）      -- minutes：12-01 对局时长（10–60）      -- mobFight：12-01 怪物互殴掉血（默认开）      -- tier：12-21 默认六十六天

-- 铃铛钩子：类已加载就挂；没加载的话开局（ROY.onFight）再试。
ROY.installBell()

-- 多人模块的玩法扩展接口（pbz_multi.lua 开头 MODEX 的字段说明）
-- 11-29 合作 / 对抗：不再 noTeams（对抗可以分队），noField 照旧不要场地增益 / 围攻保护；分队方式由 teamMode 定
ROY.caps = "royale_ease"      -- 12-24 告诉房主我认挑战难度（ROY.canStart）
ROY.flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true,
              noRank = true, noAi = true, noField = true, midJoin = true, rejoin = true, solo = true,
              readyCheck = true }      -- 12-01 用户：准备开局 / 取消对局要全员确认（pbz_multi RDY）
function ROY.teamMode()
    if ROY.isChallenge() then return "all" end      -- 12-11 挑战一律合作（全员一队）
    if ROY.fixedCoop() == false then return nil end      -- 12-21 六十六天一律对抗（按房间分队设置）
    return TEAMS and TEAMS.teamMode() or nil
end
-- 12-11 挑战模式房间人数固定；12-24 用户：2 → 4，上场名额照旧 1 / 2（ROY.capacity），多出来的观战
ROY.CHAL_ROOM = 4
function ROY.fixedSize() return ROY.isChallenge() and ROY.CHAL_ROOM or nil end          -- 合作 = "all"（全员一队）；对抗 = 房间分队设置
-- 给基础联机包的挂接点（pbz_multi.lua 的 MP.modeHook）：局内背包 + 临时强化套在标准数值 / 武器平衡上
local function roomCfg(key, ok) return { key, get = function() return ROY.cfg[key] end, set = function(v) v = ok(v); if v ~= nil then ROY.cfg[key] = v end end } end
local function numIf(f) return function(v) return f(v) and tonumber(v) or nil end end
local function flag(v) return v == "1" end
ROY.hooks = {
    noReady = function() if SAVE and ROY.SAVE_REQUIRED then return SAVE.blocked() end end,      -- §561 六十六天存档
    -- 换房主时沿用的设置（pbz_multi_core.lua 开头 roomCfg）；难度在最前：它会连带定合作 / 对抗
    roomCfg = {
        { "tier", get = function() return ROY.cfg.tier end, set = function(v) ROY.setTier(v) end },
        { "coop", get = function() return TEAMS and TEAMS.coop == true end, set = function(v) if TEAMS and ROY.fixedCoop(ROY.cfg.tier) == nil then TEAMS.coop = v == "1" end end },      -- 不走 setCoop：那个会存进本机文件
        { "minutes", get = function() return ROY.cfg.minutes end, set = function(v)
            if ROY.validMin(v) then ROY.cfg.minutes = tonumber(v); local m = ROY.runMin(); ROY.tl = m == ROY.RUN_MIN_INF and ROY.INF_RUN_SEC or m * 60 end
        end },
        roomCfg("ease", function(v) return TIER.easeOk(tonumber(v)) end), roomCfg("spot", numIf(ROY.validSpot)), roomCfg("chance", numIf(ROY.validChance)),
        roomCfg("lootRandom", flag), roomCfg("mobFight", flag),
    },
    poseWire = function(tn) return ROY.poseWire(tn) end, poseRecv = function(from, pkt, tn) return ROY.poseRecv(from, pkt, tn) end,
    -- 11-29：新号模式（KIT.NATIVE）不开标准数值——标准数值用游戏的"强制配装"锁主武器，那个一次只能一把，第二格装不上；
    -- 新号的练度本来就是这个模式自己的进度
    -- 12-22 用户："里武林固定这套设置，不随通用的走"：伤害 20% / 武器平衡 / 连续精防硬直（近战远程都 1 秒）/ 瞬影冷却，其余开关固定成默认
    forceFlags = { std = not (KIT and KIT.NATIVE), bal = true, med = true, stg = true, sycd = true,
                   ctr = true, npos = true, gcd = true, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 20, ab = false },
    -- 12-22 用户：饰品按庞镇存档里的实际等级和装备生效（不强化满、不限 3 件、不禁那 4 件），捡来的打磨材料 / 饰品才有用
    forceRes = { acc = 0, accn = 6, accban = "-", stgm = 1, stgr = 1 },
    noRes = true,
    rulesShow = function() return { pvp = not (TEAMS and TEAMS.isCoop and TEAMS.isCoop()) } end,
    peerLevel = true,
    gearLevel = function() return KIT and KIT.level() or nil end,
    -- 12-03 用户："庞镇结束时没能立刻读档回去，还提示按 F1 开始对局……应该提示等待结束对局"
    busy = function() return ROY.leavingHint() end,
    away = function() return SAVE ~= nil and (SAVE.inRoyale() or SAVE.busy or SAVE.post or SAVE.lwait) and true or false end,      -- 登楼 / 躲猫猫 / 横版也走这份存档模块
    tagX = function() return ROY.tagX() end,
    autoTeam = function(pids) return ROY.autoTeam(pids) end,
    ranks = function()      -- 12-25 计入排行：六十六天、正常难度的挑战（ROY.chalSubmit 同一套条件）
        if not TIER then return false end
        local t = ROY.tierShown()      -- 客机 = 房主发来的，还没收到 = nil
        return t ~= nil and (t == TIER.SIXTYSIX or ROY.isChallenge(t) and ROY.ease() == 1)
    end,
    quickEntries = function(T_) return ROY.quickEntries(T_) end,
    waitSolo = function(T_)      -- 12-29 房间页「等人时玩」：里武林挑战单人
        if not TIER then return nil end
        T_ = T_ or T
        return { { key = "chal", label = T_("等人时玩里武林挑战", "Play Hidden Wulin"), short = T_("里武林挑战", "Wulin"), stop = T_("取消里武林", "Cancel"),
                 enter = function()
                     local n, last = ROY.cfg.tier, ROY.lastChalTier
                     ROY.setTier(TIER.CHALLENGE)
                     return function() ROY.setTier(n or TIER.DEFAULT); ROY.lastChalTier = last end
                 end } }
    end,
    hostSubs = function(T_) return ROY.hostSubs(T_) end,
    headButton = function(T_)      -- 12-11 用户截图：房间列表右上角「排行榜」= 里武林挑战排行榜（排位 mod 没装 / 没启用就没有）
        local rk = ROY.rankedSvc and ROY.rankedSvc()
        if not (rk and rk.openChalFrom) then return nil end
        T_ = T_ or T
        return { label = T_("里武林排行榜", "WULIN BOARD"), act = function() rk.openChalFrom("here") end }
    end,
    rulesBegin = function(phase, why) kitBegin(why or phase) end,
    rulesEnd = function(why)
        if ROY.chalSubmit then pcall(ROY.chalSubmit, why) end      -- 12-11 挑战：对局结束 / 弃权切回时交这局战绩（每局一次）
        if ROY.CORPSE then pcall(ROY.CORPSE.finish, why) end      -- 12-21 撤掉石碑
        ROY.worldRestore(why)
        if KIT then KIT.finish(why) end
    end,
}
-- 12-29 用户「根据房间人数自动切换单人还是双人」：挑战没开打时按要上场的人数定第 5 / 6 档（MP.autoTeam 调，不管从哪个入口开的房）
function ROY.autoTeam(pids)
    if not (TIER and TIER.chalTeam) or ROY.active() then return nil end
    local cur, n = TIER.chalTeam(ROY.cfg.tier), 0
    if not cur then return nil end
    for _, pid in ipairs(pids) do      -- 选了别的难度、他又是旧版：打不了，不算他（canStart 会拦）
        if pid == myPid() or TIER.easeOk(ROY.cfg.ease) == 1 or not mp.peerCap or mp.peerCap(pid, "royale_ease") then n = n + 1 end
    end
    local want = n >= 2 and 2 or 1
    if want == cur then return nil end
    ROY.setTier(want == 2 and TIER.CHALLENGE2 or TIER.CHALLENGE)
    return want
end
-- 12-06 快捷入口：房间标签的附加说明 x = "<c 合作 / v 对抗>.<分钟，0 = 无限>.<难度档>"，如 c.0.1 = 合作 · 无限 · 入阵者。
-- 对局中按这局锁定的，对局外按房主现在选的。别人房间列表的快捷入口按它认"里武林 合作 无限时"这类房间
function ROY.tagX()
    local coop
    if ROY.active() and TEAMS and TEAMS.isCoop then coop = TEAMS.isCoop() else coop = TEAMS and TEAMS.coop == true end
    local tier = (ROY.active() and ROY.tier()) or ROY.cfg.tier or (TIER and TIER.DEFAULT) or 1
    if not ROY.active() and ROY.fixedCoop(tier) ~= nil then coop = ROY.fixedCoop(tier) end      -- 12-21 挑战 / 六十六天模式固定
    -- 12-15 全随机掉落的房多带一段 .r（旧版认不出这种标签 = 旧版快捷入口不会进它，正好）；固定掉落照旧三段
    -- 12-24 挑战的非正常难度多带 .h2–.h4，同样旧版认不出、不会误进
    if not ROY.active() and ROY.isChallenge(tier) then tier = TIER.CHALLENGE2 end      -- 12-29 没开打的挑战房都是双人的：再来一个就两个人打（快捷入口「双人」按第 6 档找房，旧版也认）
    local e = ROY.isChallenge(tier) and ROY.ease() or 1
    return string.format("%s.%d.%d%s", coop and "c" or "v", tonumber(ROY.runMin()) or 0, tonumber(tier) or 1, e > 1 and ".h" .. e or ROY.lootRandom() and ".r" or "")
end
function ROY.parseTagX(x)
    local s = tostring(x or "")
    local c, m, t = s:match("^([cv])%.(%d+)%.(%d+)$")
    local r
    if not c then c, m, t, r = s:match("^([cv])%.(%d+)%.(%d+)%.(r)$") end
    local h
    if not c then c, m, t, h = s:match("^([cv])%.(%d+)%.(%d+)%.h(%d)$") end
    if not c then return nil end
    return { coop = c == "c", minutes = tonumber(m), tier = tonumber(t), randomLoot = r == "r", ease = tonumber(h) or 1 }
end
-- 12-06 快捷入口（12-21 起：挑战单人 / 双人 + 六十六天对抗 6 人房）
ROY.QUICK_SIZE = 6
function ROY.quickEntries(T_)
    T_ = T_ or T
    local list = {}
    -- 12-11 用户："挑战模式排在第一位"，分成两个：排行榜挑战（单人模式）/ 排行榜挑战 合作（双人模式，分数和击杀两人共享）。
    --   单人 = 第 5 档、双人 = 第 6 档（难度通道锁定 / 下发）；房间开 4 人（多出来的观战），上场名额 ROY.capacity() 卡成 1 / 2。
    --   单人入口只开自己的房；双人入口有还缺一人的挑战房就进。12-29 起进房后单双人都随人数（ROY.autoTeam）
    local chalEntries = {}
    for _, team in ipairs({ 1, 2 }) do
        local cn = team == 1 and ((TIER and TIER.CHALLENGE) or 5) or ((TIER and TIER.CHALLENGE2) or 6)
        chalEntries[#chalEntries + 1] = {
            key = team == 1 and "royale_chal_solo" or "royale_chal_duo",
            title = team == 1 and T_("里武林 排行榜挑战（单人模式）", "WULIN RANKED CHALLENGE (SOLO)")
                               or T_("里武林 排行榜挑战 合作（双人模式）", "WULIN RANKED CHALLENGE CO-OP (DUO)"),
            size = ROY.CHAL_ROOM,
            open = function(tg) return (tonumber(tg and tg.n) or 1) < team end,      -- 够人了，再进去只能观战
            match = function(tg)
                if team == 1 or not tg or tg.m ~= "royale" then return false end
                local x = ROY.parseTagX(tg.x)
                return x ~= nil and tonumber(x.tier) == cn and not x.randomLoot and x.ease == 1
            end,
            preset = function()
                if TEAMS and TEAMS.setCoop then TEAMS.setCoop(true) end
                ROY.cfg.tier = cn
                ROY.cfg.ease = 1      -- 12-24 这两个入口叫"排行榜挑战"：一律从正常难度开始，进房后可改
                ROY.cfg.lootRandom = false      -- 12-15 快捷入口一律固定掉落
                ROY.tl = ROY.INF_RUN_SEC
                out("庞镇生存：快捷入口开房预设 %s", team == 1 and "排行榜挑战 单人" or "排行榜挑战 双人")
            end,
        }
    end
    -- 12-21 用户"快捷入口除掉除了挑战模式的里武林入口，添加六十六天入口，也是默认 6 人房"：
    --   原来的「里武林 合作 / 对抗 无限时」（入阵者）两个去掉；六十六天 = 对抗 · 无限 · 固定掉落（这档本来就固定），6 人房
    do
        local n66 = (TIER and TIER.SIXTYSIX) or 4
        list[#list + 1] = {
            key = "royale_66",
            title = T_("里武林 六十六天", "WULIN 66 DAYS"),
            sub = string.format(T_("对抗 · %d 人房", "VERSUS · %d PLAYERS"), ROY.QUICK_SIZE),
            size = ROY.QUICK_SIZE,
            match = function(tg)
                if not tg or tg.m ~= "royale" then return false end
                local x = ROY.parseTagX(tg.x)
                return x ~= nil and tonumber(x.tier) == n66 and not x.coop and x.minutes == ROY.RUN_MIN_INF and not x.randomLoot
            end,
            preset = function()
                if TEAMS and TEAMS.setCoop then TEAMS.setCoop(false) end
                ROY.cfg.minutes, ROY.tl = ROY.RUN_MIN_INF, ROY.INF_RUN_SEC
                ROY.cfg.tier = n66
                ROY.cfg.lootRandom = false
                ROY.preChalCoop = nil
                -- 12-29 用户「改成各自为战」：不沿用以前存的分队（存着三队时两个人开不了）；开房后照样能在房间页改
                if mp.cfg and mp.stepCfg and (tonumber((mp.cfg() or {}).teams) or 0) ~= 0 then mp.stepCfg("teams", { 0 }) end
                out("庞镇生存：快捷入口开房预设 六十六天 · 各自为战 · 无限时 · %d 人", ROY.QUICK_SIZE)
            end,
        }
    end
    for i = #chalEntries, 1, -1 do table.insert(list, 1, chalEntries[i]) end      -- 挑战排最前
    return list
end
ROY.lives, ROY.tl = 1, ROY.RUN_MIN_DEFAULT * 60
ROY.title = { "里武林", "HIDDEN WULIN" }
ROY.label = { "里武林", "WULIN" }      -- 12-01 时长可调，不再写死 20 分钟
-- 12-11 最少上场人数：双人挑战 2（不到不开局），其余不限
function ROY.minPlayers()
    local t = ROY.chalTeam and ROY.chalTeam()
    return (t and t >= 2) and t or nil
end
function ROY.capacity()      -- 本 epoch 累计参赛名额（离开不回收）；12-11 挑战单人 1 / 双人 2（开局名单、中途加入都按它）
    local t = ROY.chalTeam and ROY.chalTeam()
    return t or ROY.SLOTS
end
function ROY.uiWant()
    return participant(myPid()) and not (mp.watchOnly and mp.watchOnly(myPid())) and rule().my ~= 2 and not ROY.isOut
end
function ROY.fighting()
    local r = rule()
    return r.st == "fight" and r.parts ~= nil and r.parts[myPid()] ~= nil and r.my == 0
        and not (mp.watchOnly and mp.watchOnly(myPid()))
end
function ROY.travelF1() return not ROY.placed end      -- 还没归位：F1 先原地传送进图
-- 12-01 用户："非积分第一的玩家，头顶血条以及名字显示距离缩短到自身半径 10 米，超过这个范围的看不到；积分第一的依然全图可见"
--   榜首 = ROY.leaders()（分数 > 0、并列都算）；没上场 / 只看 / 已退出这局的人看全的
ROY.TAG_RANGE = 10.0
-- 12-03 用户"boss 超过 150 米只显示一个图标"：Boss 头顶标签超过这个距离（米）只写 ROY.BOSS_ICON；nil = 一直写名字和距离
ROY.BOSS_ICON_R = 150
ROY.BOSS_ICON = "◆"
function ROY.tagRange(pid)
    if rule().st ~= "fight" or not playing() or ROY.isOut then return nil end
    if mp.watchOnly and mp.watchOnly(myPid()) then return nil end
    for _, id in ipairs((ROY.leaders())) do if id == tonumber(pid) then return nil end end
    return ROY.TAG_RANGE
end
-- 已归位：不往房主那传。12-24 上场的人（含退出后又回来的）马上要读庞镇 / 挑战存档，也不传：
-- 传送和存档撞在一起，存下来的真实进度会是"新地图 + 旧坐标"，读出来掉进虚空。存档被拒、改当观众的照常传
function ROY.holdTravel()
    if ROY.placed then return true end
    local st = rule().st
    return (st == "cd" or st == "fight") and SAVE ~= nil and ROY.SAVE_REQUIRED == true and participant(myPid()) and not ROY.isOut
        and (not SAVE.refused or ROY.isChallenge(ROY.tierShown())) or false
end
function ROY.onSurrender() return ROY.out("surrender") end

end
