-- pbz_royale_mobsync2.lua —— 从 pbz_royale_mobsync.lua 原样搬出来的一段：怪物同步后半：认领 / 生成 / 状态包 / 战斗上限 / 预载 / 统计（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local env, BOX__, MS, rand, log, spreadOk, note, noteClassTiming = P__.env, P__.BOX__, P__.MS, P__.rand, P__.log, P__.spreadOk, P__.note, P__.noteClassTiming
local classTimingText, pid, t, coord, r0, send, chunks, recOf = P__.classTimingText, P__.pid, P__.t, P__.coord, P__.r0, P__.send, P__.chunks, P__.recOf
local nameOf, alive, fnameOf, posOf, ownerGone, stashSweep, dropLocal, sweepCorpses = P__.nameOf, P__.alive, P__.fnameOf, P__.posOf, P__.ownerGone, P__.stashSweep, P__.dropLocal, P__.sweepCorpses
local claim, release, tally, bossCount, build, doneCheck, jumpWatch = P__.claim, P__.release, P__.tally, P__.bossCount, P__.build, P__.doneCheck, P__.jumpWatch
-- ---------------------------------------------------------------- 本机：认领 / 生成 / 交还 / 采样 / 替身
-- 12-01 一到三档：原版怪物等级（env.level 按生成那一刻的对局时间给），不再乘模组加强；六十六天 / 没有 level 照旧
local function levelOf()
    if not env.level then return nil end
    local ok, lv = pcall(env.level, MS.elapsed or 0)
    return ok and tonumber(lv) or nil
end
MS.levelOf = levelOf
local function multOf(d)
    local hpM, atkM = 1, 1
    if levelOf() then return 1, 1 end
    if d.boss then return 1, 1 end      -- Boss 不按时间加强（和原来的共享 Boss 一样）
    if env.mult then hpM, atkM = env.mult(MS.elapsed or 0) end      -- 按生成那一刻的对局时间加强（时间越久越强）
    if d.elite then hpM, atkM = hpM * MS.ELITE_HP, atkM * MS.ELITE_ATK end
    return hpM, atkM
end
MS.SPAWN_LIFT = 100.0      -- 普通怪第二次起生成抬高多少厘米
-- 生成失败等 2、4、8… 秒，最多 30（d.failN / d.retryAt）；12-08 §523 基础包适配层有通用的退避（env.backoff = G.backoff）就用它，没有照旧
local SPAWN_BACKOFF = { first = 2, cap = 30, n = "failN", at = "retryAt" }
local function backoff(d, tn)
    if env.backoff then env.backoff(d, tn, SPAWN_BACKOFF); return end
    d.failN = (d.failN or 0) + 1
    if tn then d.retryAt = tn + math.min(30, 2 ^ d.failN) end
end
MS.spawnBackoff = backoff
local function mobSpawnFailed(d, tn)
    MS.spawnFails = (MS.spawnFails or 0) + 1
    backoff(d, tn)
    return d.failN <= 3 or d.failN % 10 == 0
end

-- 首次同步读取占用这轮的一个生成名额。下一轮仍按当时的位置和归属选怪。
local function stageMobClass(d, tn)
    if d.boss or BOX__.stash[d.id] then return false end
    local eng = env.engine
    if not (eng.mobClassCached and eng.loadMobClass) then return false end
    local rec = recOf(d)
    local path = rec and rec.path
    if not path or d.classStaged == path or eng.mobClassCached(path) then return false end

    local timing, started = {}, os.clock()
    local ok, cls = pcall(eng.loadMobClass, path, timing)
    local ms = (os.clock() - started) * 1000
    note("·怪·单独加载蓝图", ms)
    noteClassTiming(timing)
    if ok and cls then
        d.classStaged = path
        if ms >= 50 then
            log("庞镇生存（怪物蓝图）：#%d %s 单独加载 %.0f ms%s，实例留待后续扫描",
                d.id, rec.name or "?", ms, classTimingText(timing))
        end
    elseif mobSpawnFailed(d, tn) then
        log("!! 庞镇生存（怪物蓝图）：#%d %s 加载失败（第 %d 次）：%s",
            d.id, rec.name or "?", d.failN, tostring(cls))
    end
    return true
end

local function spawnLocal(d, role, tn)
    local rec = recOf(d)
    if not rec then return false end
    local eng = env.engine
    if d.boss then
        if not env.bossEngine then return false end
        -- 11-30：一直生成失败的 Boss 别半秒重试一次（一局几百次）——失败后等 2、4、8… 秒，最多 30 秒
        if d.retryAt and tn and tn < d.retryAt then return false end
        MS.bossSerial = (MS.bossSerial or 0) + 1
        local c0 = os.clock()
        local okS, h, err = pcall(env.bossEngine.spawn, rec, "mob" .. d.id .. ":" .. MS.bossSerial, { x = d.x, y = d.y, z = d.z + 50.0, yaw = d.yaw }, role == "rep")
        local ms = (os.clock() - c0) * 1000
        if not okS or type(h) ~= "table" or not h.actor then
            MS.spawnFails = (MS.spawnFails or 0) + 1
            backoff(d, tn)
            if d.failN <= 3 or d.failN % 10 == 0 then
                log("!! 庞镇生存（怪物）：Boss #%d %s 生成失败（第 %d 次）：%s", d.id, tostring(rec.name), d.failN, tostring(okS and err or h))
            end
            return false
        end
        if not h.reusedN and env.onBossLoad then pcall(env.onBossLoad, rec, ms) end      -- 12-03 现读的也记（下次开局 / 复活先读它）
        MS.unifyFaction(d, h.actor)
        local addr = env.addrOf and env.addrOf(h.actor)
        -- 12-01：Boss 等级按它的刷新时刻定死（env.bossLevel），不按生成那一刻的世界等级；没有才退回 levelOf
        local blv
        if env.bossLevel and d.stage then local okB, v = pcall(env.bossLevel, d.stage); blv = okB and tonumber(v) or nil end
        BOX__.locals[d.id] = { a = h.actor, h = h, at = tn, addr = addr, role = role, hpMul = 1, atkMul = 1, lastFocus = -1e9, level = blv or levelOf(), fname = fnameOf(h.actor), identAt = tn }
        if addr then BOX__.byAddr[addr] = d.id end
        MS.spawned = (MS.spawned or 0) + 1
        d.failN, d.retryAt = nil, nil
        log("庞镇生存（怪物）：Boss #%d %s（%s%s）在本机生成，%s%s；%s，%.0f ms%s", d.id, tostring(rec.name), d.stage, d.comp and ("，同伴 " .. d.comp) or "", role == "own" and "我是主人（跑 AI）" or "替身",
            h.noFaction and "（没有阵营组件，用它默认的阵营）" or "", h.reusedN and string.format("从实例池拿的（第 %d 次复用）", h.reusedN) or "新生成",
            ms, h.guardPending and "；锁血还没生效，接着重挂" or "")
        return true
    end
    -- 12-01 实测：#722 狂化斧手 刚复活传送过去时在同一点连续 SpawnActor failed（游戏嫌那个位置的碰撞体挤着，拒绝生成），
    -- 而且没有间隔、每次检查都重试，日志整局只记前 5 次。现在：失败等 2、4、8… 秒（最多 30）再试，第二次起抬高 100 厘米；
    -- 每只怪分开记前 3 次 + 每 10 次一次，成功时补一行"第 N 次才生成"
    if d.retryAt and tn and tn < d.retryAt then return false end
    local s = BOX__.stash[d.id]
    if s then      -- 12-01：刚藏起来的同一只：放出来接着用（锁血 / 等级 / 阵营都还在）
        BOX__.stash[d.id], BOX__.stashN = nil, BOX__.stashN - 1
        if s.addr then BOX__.stashAddr[s.addr] = nil end
        local okC, ok, why = false, false, nil
        if alive(s.a) and eng.mobWake and MS.sameActor(s.a, s.l and s.l.fname) then okC, ok, why = pcall(eng.mobWake, s.a, { x = d.x, y = d.y, z = d.z + 30.0 }, d.yaw, role == "rep") end
        if okC and ok then
            local l = s.l
            l.role, l.lastFocus, l.pos, l.wire, l.wireAt, l.sample, l.farSince = role, -1e9, nil, nil, nil, nil, nil
            l.follow, l.fol, l.stSeen = nil, nil, nil
            l.groundBase, l.groundIdx = nil, nil      -- 放出来也按刚生成查几次离地
            l.hp = env.attrOf(l.a, "Health") or l.hp
            BOX__.locals[d.id] = l
            if l.addr then BOX__.byAddr[l.addr] = d.id end
            MS.unstashed = (MS.unstashed or 0) + 1
            return true
        end
        if alive(s.a) and eng.destroyMob then pcall(eng.destroyMob, s.a) end
        MS.wakeFails = (MS.wakeFails or 0) + 1
        if MS.wakeFails <= 3 then log("!! 庞镇生存（怪物）：#%d 藏着的放不出来（%s），重新生成", d.id, tostring(okC and why or ok)) end
    end
    d.classStaged = nil
    local lift = (d.failN or 0) >= 1 and MS.SPAWN_LIFT or 0.0
    local c0 = os.clock()
    local a, info, loadMs, timing = eng.spawnMob(rec.path, { x = d.x, y = d.y, z = d.z + 30.0 + lift }, d.yaw)
    local sms = (os.clock() - c0) * 1000
    loadMs = loadMs or 0
    local spawnMs = math.max(0, sms - loadMs)
    note("·怪·加载蓝图", loadMs)
    noteClassTiming(timing)
    note("·怪·创建实例", spawnMs)
    if timing then
        note("·怪·SpawnActor", timing.actorMs)
        note("·怪·生成控制器", timing.controllerMs)
    end
    BOX__.perf.spawn, BOX__.perf.spawnN = BOX__.perf.spawn + sms, BOX__.perf.spawnN + 1
    if sms > BOX__.perf.spawnMax then BOX__.perf.spawnMax, BOX__.perf.spawnMaxName = sms, rec.name end
    if sms >= 100 then
        MS.slowSpawnN = (MS.slowSpawnN or 0) + 1
        if MS.slowSpawnN <= 20 then
            log("庞镇生存（怪物）：#%d %s 生成用了 %.0f ms（查找 / 加载蓝图 %.0f ms，创建实例及初始化 %.0f ms%s），蓝图 %s",
                d.id, rec.name or "?", sms, loadMs, spawnMs, classTimingText(timing), rec.path)
        end
    elseif timing and timing.cache == "失效" then
        MS.classRefreshN = (MS.classRefreshN or 0) + 1
        if MS.classRefreshN <= 20 then
            log("庞镇生存（怪物蓝图）：#%d %s 查找 / 加载蓝图 %.2f ms%s，蓝图 %s",
                d.id, rec.name or "?", loadMs, classTimingText(timing), rec.path)
        end
    end
    if not a then
        if mobSpawnFailed(d, tn) then
            log("!! 庞镇生存（怪物）：#%d %s 生成失败（第 %d 次，点 %.0f, %.0f, %.0f，抬高 %.0f）：%s", d.id, rec.name or "?", d.failN, d.x, d.y, d.z, lift, tostring(info))
        end
        return false
    end
    if d.failN then
        log("庞镇生存（怪物）：#%d %s 第 %d 次才生成成功（抬高 %.0f）", d.id, rec.name or "?", d.failN + 1, lift)
        d.failN, d.retryAt = nil, nil
    end
    local prepAt = os.clock()
    local okP, why = true, nil
    if eng.mobPrep then okP, why = eng.mobPrep(a, role == "rep") end
    if not okP and not MS.prepWarned then MS.prepWarned = true; log("!! 庞镇生存（怪物）：锁血 / 停 AI 没成（%s），这只可能被原生打死", tostring(why)) end
    MS.unifyFaction(d, a)
    note("·怪·锁血停AI及阵营", (os.clock() - prepAt) * 1000)
    local addr = env.addrOf and env.addrOf(a)
    local hpM, atkM = multOf(d)
    BOX__.locals[d.id] = { a = a, at = tn, addr = addr, role = role, hpMul = hpM, atkMul = atkM, lastFocus = -1e9, level = levelOf(), fname = fnameOf(a), identAt = tn }
    if addr then BOX__.byAddr[addr] = d.id end
    MS.spawned = (MS.spawned or 0) + 1
    return true
end
-- 12-01 用户"六十六天难度下把怪物都设置成同阵营"：env.oneFaction() 为真时，刷出来的小怪 / Boss（主人和替身都改）
-- 一律 MS.ONE_FACTION，不再互殴（Boss 平时是 Chaotic = 谁都打）。目标本来就是模组指定的（mobFocus / B.focus），不靠阵营
MS.ONE_FACTION = "Faction.Enemy"
function MS.unifyFaction(d, a)
    if not (env.oneFaction and env.oneFaction() == true and env.engine and env.engine.setFaction) then return end
    local before, err = env.engine.setFaction(a, MS.ONE_FACTION)
    MS.factionN = (MS.factionN or 0) + 1
    if not before then
        log("!! 庞镇生存（同阵营）：#%d %s 改阵营没成（%s）", d.id, nameOf(d), tostring(err))
    elseif MS.factionN <= 5 or before ~= MS.ONE_FACTION and MS.factionN <= 30 then
        log("庞镇生存（同阵营）：#%d %s 阵营 %s → %s", d.id, nameOf(d), tostring(before), MS.ONE_FACTION)
    end
end
-- 主人离自己的怪太远：满 LEASH_SEC 秒就交还。返回 true = 交还了（本机那只已收掉）
function MS.leash(id, l, d, at, me, tn)
    if (at.X - me.X) ^ 2 + (at.Y - me.Y) ^ 2 <= MS.LEASH_R ^ 2 then l.farSince = nil; return false end
    l.farSince = l.farSince or tn
    if tn - l.farSince < MS.LEASH_SEC then return false end
    local other
    for _, p in ipairs(env.participants and env.participants() or {}) do
        if p ~= pid() and env.participant(p) then
            local q = posOf(p)
            if q and (q.x - at.X) ^ 2 + (q.y - at.Y) ^ 2 < MS.CLAIM_R ^ 2 then other = p; break end
        end
    end
    d.x, d.y, d.z = at.X, at.Y, at.Z
    if not other then d.x, d.y, d.z, d.frac = d.hx or d.x, d.hy or d.y, d.hz or d.z, MS.FRAC end      -- 没人接手：回出生点、回满血
    release(id, "leash")
    if l.h then
        dropLocal(id, nil, true)      -- Boss：藏进实例池（以前直接 destroyMob，引擎的句柄也没清）
    else
        if l.addr then BOX__.byAddr[l.addr] = nil end
        BOX__.locals[id] = nil
        if l.a and alive(l.a) and env.engine.destroyMob then pcall(env.engine.destroyMob, l.a) end
    end
    log("庞镇生存（怪物）：#%d 脱战（离我 %.0f 米），%s", id, math.sqrt((at.X - me.X) ^ 2 + (at.Y - me.Y) ^ 2) / 100,
        other and string.format("交给附近的 %d 号", other) or "没人接手，回出生点、回满血")
    return true
end
-- 观战时这一拍能不能新生成一只（进观战满 WATCH_DELAY 秒、离上次新生成满 WATCH_SPAWN_GAP 秒）
function MS.watchSpawnOk(tn)
    if tn - (MS.watchSince or tn) < MS.WATCH_DELAY then return false end
    return tn - (MS.watchSpawnAt or -1e9) >= MS.WATCH_SPAWN_GAP
end
-- watch = true：观战（12-02 用户"观战，看不到游戏中玩家身边的怪"）——me 是观战镜头的位置；不认领、不当主人，
-- 只按主人的状态在镜头附近摆替身（我以前认领的一律交还）
-- 寻路距离缓存：id → { len = 厘米 / false 走不到 / nil 算不了, at, mx, my }
BOX__.pathCache, BOX__.pathBudget, BOX__.pathScanMs = {}, 0, 0
local pathStat = { n = 0, fail = 0, unreach = 0, ms = 0, max = 0, deferred = 0 }
MS.pathStat = pathStat
-- 这只按寻路有多远（厘米；走不到 = math.huge）。没缓存又没名额 = nil（这一拍先不判断）
local function pathDist(id, me, to, tn)
    local c = BOX__.pathCache[id]
    if c and tn - c.at < MS.PATH_SEC and (c.mx - me.X) ^ 2 + (c.my - me.Y) ^ 2 < MS.PATH_MOVE ^ 2 then
        if c.len == nil then return math.sqrt((to.x - me.X) ^ 2 + (to.y - me.Y) ^ 2) end
        return c.len or math.huge
    end
    if BOX__.pathBudget <= 0 then return nil end
    -- 同步寻路无法中断。超过时间预算后，这轮只用已有缓存。
    if BOX__.pathScanMs >= MS.PATH_SCAN_MS then
        pathStat.deferred = pathStat.deferred + 1
        return nil
    end
    BOX__.pathBudget = BOX__.pathBudget - 1
    local c0 = os.clock()
    local okP, len = pcall(env.engine.pathLen, me, to)
    local ms = (os.clock() - c0) * 1000
    BOX__.pathScanMs = BOX__.pathScanMs + ms
    if not okP then len = nil end
    pathStat.n, pathStat.ms = pathStat.n + 1, pathStat.ms + ms
    if ms > pathStat.max then pathStat.max = ms end
    if len == nil then pathStat.fail = pathStat.fail + 1 elseif len == false then pathStat.unreach = pathStat.unreach + 1 end
    BOX__.pathCache[id] = { len = len, at = tn, mx = me.X, my = me.Y }
    if len == nil then return math.sqrt((to.x - me.X) ^ 2 + (to.y - me.Y) ^ 2) end
    return len or math.huge
end
MS.pathDist = pathDist
local function pathOn(watch) return MS.PATH and not watch and env.engine and env.engine.pathLen ~= nil end
local function scan(tn, me, watch)
    BOX__.pathBudget, BOX__.pathScanMs = MS.PATH_PER, 0
    local usePath = pathOn(watch)
    -- 先认领：30 米内没主 / 主人走了 / 好久没收到主人消息的（本机已经有替身的也算），我来（下一代）
    local held = 0
    for _ in pairs(BOX__.locals) do held = held + 1 end
    if watch then
        for id, d in pairs(BOX__.defs) do if d.owner == pid() and not d.dead then release(id, "watch") end end
    end
    for id, d in pairs(watch and {} or BOX__.defs) do
        local dd = (d.x - me.X) ^ 2 + (d.y - me.Y) ^ 2
        local close = dd < MS.CLAIM_R ^ 2
        if not close then d.closeAt = nil end
        if not d.dead and not d.placeholder and d.owner ~= pid() and close then
            -- 12-02：主人身边一直没人时不发状态（没人要看），heardAt 停在认领那一刻；我传送 / 复活直接落到它旁边时，
            -- 以前第一拍就当"主人 5 秒没消息"抢过来。现在从我刚走近那一刻起算 SILENT_SEC（主人那边 1 秒内发现有人、开始发）
            if not d.closeAt then d.closeAt = tn end
            d.heardAt = math.max(d.heardAt or tn, d.closeAt)
            local want = (d.owner == 0 or ownerGone(d) or tn - d.heardAt >= MS.SILENT_SEC) and (held < MS.LOCAL_MAX or BOX__.locals[id])
            -- 12-03 寻路距离：单人时怪就是在这里（认领）生成的；直线 30 米内、寻路也要 30 米内才认领（本机已经有这只的不用再查）
            if want and usePath and not BOX__.locals[id] then
                local pd = pathDist(id, me, { x = d.x, y = d.y, z = d.z }, tn)
                want = pd ~= nil and pd < MS.CLAIM_R
            end
            if want then
                claim(d, "near")
                if not BOX__.locals[id] then held = held + 1 end
            end
        end
    end
    local n = 0
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        local want = d and not d.dead and ((d.owner == pid()) and "own" or (d.owner ~= 0 and "rep" or nil))
        local validActor = alive(l.a)
        local at = validActor and env.locOf(l.a) or nil
        if not validActor then
            if l.addr then BOX__.byAddr[l.addr] = nil end
            BOX__.locals[id] = nil
            if d and d.owner == pid() then release(id, "gone") end
        elseif at and ((at.X - me.X) ^ 2 + (at.Y - me.Y) ^ 2 > (watch and MS.WATCH_FAR_R or MS.FAR_R) ^ 2
            or (usePath and (at.X - me.X) ^ 2 + (at.Y - me.Y) ^ 2 > MS.NEAR_R ^ 2 and (pathDist(id, me, { x = at.X, y = at.Y, z = at.Z }, tn) or 0) > MS.FAR_R)) then
            if l.role == "own" then release(id, "far") end
            dropLocal(id, nil, d and not d.dead)      -- Boss 藏进实例池，不销毁（12-01 卡顿）
        elseif l.role == "own" and want == "own" and at and MS.leash(id, l, d, at, me, tn) then
            -- 脱战：已经交还 / 回出生点，收掉
        elseif want ~= l.role then
            if l.role == "own" and at and d then d.x, d.y, d.z = at.X, at.Y, at.Z end
            dropLocal(id, nil, want ~= nil)      -- 角色变了（主人让给别人 / 交还了）：收掉（Boss 藏进池），下面按新角色重新生成（Boss 从池里拿）
        else
            n = n + 1
        end
    end
    local cand = {}
    for id, d in pairs(BOX__.defs) do
        if not d.dead and not d.placeholder and not BOX__.locals[id] and not (d.retryAt and tn < d.retryAt) then      -- 生成失败等着的不占这一拍的名额
            local dd = (d.x - me.X) ^ 2 + (d.y - me.Y) ^ 2
            if dd < (watch and MS.WATCH_NEAR_R or MS.NEAR_R) ^ 2 and d.owner ~= 0 then cand[#cand + 1] = { d = d, dd = dd, own = d.owner == pid() } end

        end
    end
    table.sort(cand, function(a, b) if a.own ~= b.own then return a.own end; return a.dd < b.dd end)
    if usePath then      -- 直线近的里再按寻路筛：绕远 / 走不到的这拍不生成（我已经认领的照旧生成，主人得跑它的 AI）
        local keep = {}
        for _, c in ipairs(cand) do
            -- 12-23 双开实测：人站在寻路算"走不到"的地方，4 米外队友正在打的怪本机看不见 → 别人已经跑着的怪，这么近就直接摆，不问寻路
            local seen = not c.own and c.dd < MS.REP_SURE_R ^ 2 and math.abs(c.d.z - (me.Z or c.d.z)) < MS.REP_SURE_DZ
            if c.own or seen or BOX__.stash[c.d.id] then keep[#keep + 1] = c
            else
                local pd = pathDist(c.d.id, me, { x = c.d.x, y = c.d.y, z = c.d.z }, tn)
                if pd and pd < MS.NEAR_R then keep[#keep + 1] = c end
            end
        end
        cand = keep
    end
    note("·怪·同步寻路", BOX__.pathScanMs)
    local made = 0
    BOX__.spawnedThisStep = false
    for _, c in ipairs(cand) do
        if made >= MS.SPAWN_PER or n >= MS.LOCAL_MAX then
            if c.own and n >= MS.LOCAL_MAX then release(c.d.id, "cap") end      -- 我认领了但满了：交还
        elseif watch and not BOX__.stash[c.d.id] and not MS.watchSpawnOk(tn) then
            -- 观战：新生成的限速（藏着的照样放出来）；这拍不生成，下次扫描再看
        else
            made = made + 1
            local fresh = not BOX__.stash[c.d.id]
            if not stageMobClass(c.d, tn) and spawnLocal(c.d, c.own and "own" or "rep", tn) then
                n = n + 1; BOX__.spawnedThisStep = true
                if watch and fresh then MS.watchSpawnAt = tn; MS.watchSpawns = (MS.watchSpawns or 0) + 1 end
            end
        end
    end
end
-- 掉血：自己打的记下（到锁血底线 = 致命），别人替身打的 / 怪打的 / 认不出的还原；再往下对齐共享血量
MS.UNKNOWN_SEC = 8.0      -- 认不出出手者时，我这么多秒内亲手打中过它才算我的
-- 摆血量：Boss 走改属性函数（直接写内存只是看着变了，下一次挨打又按游戏自己那份算）
local function putHp(l, v)
    if l.want and env.engine.hardAttr then env.engine.hardAttr(l.a, "Health", v) else env.setAttr(l.a, "Health", v) end
end
function MS.lookHits(id, l)      -- 替身：我砍中几刀、扣了几成杀气，和扣血一起报给主人（同登楼）
    if not env.engine.lookHits then return end
    l.look = l.look or {}
    local n, sc, sh = env.engine.lookHits(l.a, l.look, env.pidOf, pid())
    local q = BOX__.hitQ[id]
    if n > 0 or q then
        q = q or { pm = 0, lethal = false }
        q.n, q.sc, q.sh = (q.n or 0) + n, (q.sc or 0) + sc, (q.sh or 0) + (sh or 0)
        BOX__.hitQ[id] = q
    end
end
local function hpCheck(id, l, d)
    local hp, mx = env.attrOf(l.a, "Health"), l.maxHp
    if not (hp and mx and mx > 0) then return end
    if l.role ~= "own" then MS.lookHits(id, l) end
    if l.hp and hp < l.hp - 0.01 then
        local who, bd, src, npc
        if env.hitPid then who, bd, src, npc = env.hitPid(l.a) end
        -- 12-01 用户"原地不动看怪打怪，我拿到了奖励"：以前认不出出手者一律算主人自己的 → 怪砍怪也记到主人头上，
        -- 打死就是主人的击杀 / 掉落。现在：出手的是模组的怪 = 不算；认不出（持续伤害 / 召唤物 / 载荷读不到）
        -- 只在我 UNKNOWN_SEC 秒内亲手打中过它时算我的（我点的火 / 我的分身），否则还原
        local tn0 = t()
        if who == pid() then l.myHitAt = tn0 end
        if who == nil then      -- 12-03 诊断：最近一次不是玩家打的，记下是 Boss / 小怪 / 认不出
            local ad = npc and BOX__.defs[BOX__.byAddr[npc] or -1]
            l.lastHitAt, l.lastHitKind = tn0, npc and (ad and ad.boss and ("Boss " .. tostring(nameOf(ad))) or "小怪") or "认不出"
            l.npcHitKind = npc and (ad and ad.boss and "Boss" or "小怪") or nil
        end
        local mine = who == pid() or (who == nil and not npc and l.myHitAt ~= nil and tn0 - l.myHitAt <= MS.UNKNOWN_SEC)
        -- 12-01 开关"怪物互殴掉血"（房主定，env.mobFight）：开着时怪打怪照常扣共享血量、不记任何人；
        -- 玩家补到最后一击 = 玩家的击杀，怪自己打死的谁也不给。12-10 起 Boss 也吃怪的伤害（以前不吃、还原）
        local fight = not mine and npc ~= nil and env.mobFight ~= nil and env.mobFight() == true
        if fight then      -- 出手那只的 AI 在我这台跑（我是它主人）才报：替身也会照播出手动作，免得各台各报一份
            local ad = BOX__.defs[BOX__.byAddr[npc] or -1]
            fight = ad ~= nil and ad.owner == pid()
        end
        if fight then
            local lost = l.hp - math.max(0, hp)
            local q = BOX__.hitQ[id] or { pm = 0, lethal = false }
            q.npm = (q.npm or 0) + math.max(0, math.floor(lost / mx * MS.FRAC + 0.5))
            if hp <= (env.attrOf(l.a, "Health_Min") or 0) + 0.5 then q.nlethal = true end
            BOX__.hitQ[id] = q
            MS.fightN = (MS.fightN or 0) + 1
            if MS.fightN <= 5 or MS.fightN % 50 == 0 then
                log("庞镇生存（怪物互殴）：#%d %s 被怪打掉 %.1f，扣共享血量、不算谁打的（第 %d 次）", id, nameOf(d), lost, MS.fightN)
            end
        elseif not mine and who == nil then
            MS.foreignN = (MS.foreignN or 0) + 1
            if MS.foreignN <= 5 or MS.foreignN % 50 == 0 then
                log("庞镇生存（怪物）：#%d %s 掉血 %.1f，出手者%s，不算谁打的、还原（第 %d 次）", id, nameOf(d), l.hp - math.max(0, hp),
                    npc and "是怪" or "认不出、我最近也没打中它", MS.foreignN)
            end
        end
        if mine then
            local floor = (env.attrOf(l.a, "Health_Min") or 0) + 0.5
            local lost = l.hp - math.max(0, hp)
            -- §492 打怪补回（pbz_royale.lua ROY.pveComp）：这颗子弹交手中被改小了 → 按原版算这一下
            local k = env.pveComp and env.pveComp(bd, src) or 1
            if type(k) ~= "number" or k ~= k or k <= 0 then k = 1 end
            if k ~= 1 then
                MS.pveN = (MS.pveN or 0) + 1
                if MS.pveN <= MS.PVE_LOG then
                    log("庞镇生存（打怪补回）：#%d %s 吃了 §492 改过的子弹 %s，本机掉 %.1f → 按原版算 %.1f（×%.3g，第 %d 次）",
                        id, nameOf(d), tostring(bd), lost, lost * k, k, MS.pveN)
                end
            end
            local pm = math.floor(lost * k / mx * MS.FRAC + 0.5)
            if env.onMyHit then pcall(env.onMyHit, MS) end      -- §494 妖锯：怪身上的侵蚀实例写回原版（pbz_royale.lua ROY.yqxMobFix）
            local q = BOX__.hitQ[id] or { pm = 0, lethal = false }
            q.pm = q.pm + math.max(0, pm)
            if hp <= floor then q.lethal = true end
            if env.engine.lookHits and l.role ~= "own" then q.n, q.sc = q.n or 0, q.sc or 0 end
            BOX__.hitQ[id] = q
        elseif not fight then
            putHp(l, l.hp)      -- 别人的替身打的：他自己那边会报，这里还原（不重复算）；怪打的（开关关着）/ 认不出的也还原
            hp = l.hp
        end
    end
    -- 对齐的目标不能低于锁血下限（满血的 1%）：写不下去、记的却是低的那个数 → 之后谁打都看不出掉血，永远打不死（12-26，登楼先碰到）
    local floor = env.attrOf(l.a, "Health_Min") or 0
    local shared = math.max(d.frac / MS.FRAC * mx, floor + 1)
    if hp > shared + 1 then putHp(l, shared); hp = shared
    elseif floor > 0 and hp <= floor + 0.5 then putHp(l, floor + 1); hp = floor + 1
    elseif l.role ~= "own" and hp < shared - 1 and not BOX__.hitQ[id] and t() - (d.sentAt or -1e9) > MS.HP_UP then      -- 12-27 刚才那几下被挡住了，主人没扣：补回来。
        putHp(l, shared); hp = shared                                                                       -- 不补的话这边先见底，会报成致命一击
    end
    l.hp = hp
end
local function nameIdx(path)
    if not path or path == "" then return 0 end
    local idx = BOX__.nameOut[path]
    if not idx then
        BOX__.nameN = BOX__.nameN + 1
        idx = BOX__.nameN
        BOX__.nameOut[path] = idx
        send("M_NAME", idx .. "," .. path)
    end
    return idx
end
local function sampleAudience()
    -- 观战镜头可能看向任何怪。本次采样中，各只怪共用一份观众和参与者位置。
    if env.watchers then
        local ok, watching = pcall(env.watchers)
        if ok and watching == true then return true end
    end
    local positions, me = {}, pid()
    for _, p in ipairs(env.participants and env.participants() or {}) do
        if p ~= me and env.participant(p) then
            local q = posOf(p)
            if q then positions[#positions + 1] = q end
        end
    end
    return positions
end
local function nearOthers(d, audience)
    if audience == true then return true end
    for _, q in ipairs(audience) do
        if (q.x - d.x) ^ 2 + (q.y - d.y) ^ 2 < MS.FAR_R ^ 2 then return true end
    end
    return false
end
-- 12-25 位置包（引擎 E.poseItem / poseRead，docs/MOB_SYNC_V2.md）：我当主人、别人就在旁边（POSE_R 内）的怪，约 15 次/秒采样，
-- 经状态包（可丢）发；可靠通道的 M_ST 只留每秒一次的保底和血量。有人是旧版（没报 mbv=）时 M_ST 照旧 5 次/秒
MS.POSE, MS.POSE_R = true, 4500.0
local function nearPose(d, audience)
    if not (MS.POSE and env.engine.poseItem) then return nil end
    if audience == true then return 0 end
    local best
    for _, q in ipairs(audience) do
        local dd = (q.x - d.x) ^ 2 + (q.y - d.y) ^ 2
        if dd < MS.POSE_R ^ 2 and (not best or dd < best) then best = dd end
    end
    return best
end
-- 12-03 用户"小怪同时最多保持 N 只有战斗 AI，超过则反激活离玩家最远的那只，默认 5"：本机主人那几只小怪（Boss 不算）里
-- 在战斗 / 有目标的 + 已休眠的，按离我远近排（最近 CAP_HIT_SEC 秒挨过打的排最前），前 COMBAT_CAP 只醒着，其余休眠
-- （engine.mobSleep：停 AI、清目标、走回出生点）。休眠的轮到了 / 挨打了就醒；休眠满 SLEEP_FREE_SEC 秒、FOCUS_R 内没人
-- 就悄悄醒成普通待机（不占名额）。每 STATE_SEC 秒算一次。0 = 不限
MS.COMBAT_CAP = 5
MS.CAP_HIT_SEC = 3.0
MS.SLEEP_FREE_SEC = 8.0
-- 12-03 第一次实测（11:57–12:05）：跑动中第 5 / 第 6 近来回换，同一只几秒睡醒一次（#188 20 秒睡 4 次）→ 加滞后：
-- 连续 CAP_SLEEP_DELAY 秒排在上限外才睡；睡了至少 CAP_MIN_SLEEP 秒、并且排进前 COMBAT_CAP - 1 才醒（挨打随时醒）
MS.CAP_SLEEP_DELAY = 2.0
MS.CAP_MIN_SLEEP = 3.0
-- 12-03 用户"远处待机的怪停掉 AI，好改就改"（13:3x 日志：慢帧九成是游戏自己，出生点附近本机主人 18 只几乎全待机）：
-- 本机主人的小怪（Boss 不算）在待机、没发现人、没掉过血，离所有活着的玩家都超过 IDLE_SLEEP_R 满 IDLE_SLEEP_DELAY 秒 → 停 AI（同战斗上限的休眠，
-- 不走回出生点、不巡逻）；有玩家进 IDLE_WAKE_R 内 / 被玩家打中 → 醒。代价：远处的怪（比如弓手）不会自己从 25 米外发现你，走近 20 米或打它才动。
-- IDLE_SLEEP = false 关
MS.IDLE_SLEEP, MS.IDLE_SLEEP_R, MS.IDLE_WAKE_R, MS.IDLE_SLEEP_DELAY = false, 2500.0, 2000.0, 2.0      -- 12-03 15:1x 用户：查崩溃期间先关
BOX__.capWin = { sleep = 0, wake = 0, rehold = 0, free = 0, isleep = 0, iwake = 0 }
MS.capLogN = 0
local function capLog(fmt, ...)
    MS.capLogN = MS.capLogN + 1
    if MS.capLogN <= 20 then log(fmt, ...) end
end
local function capSleep(id, l, tn, rank)
    local d = BOX__.defs[id]
    local home = d and { x = d.hx or d.x, y = d.hy or d.y, z = d.hz or d.z } or nil
    local okC, ok, why = pcall(env.engine.mobSleep, l.a, home)
    if not (okC and ok) then capLog("!! 庞镇生存（战斗上限）：#%d 休眠失败：%s", id, tostring(okC and why or ok)); return end
    l.dormant, l.aware, l.sleepChk = tn, false, tn
    BOX__.capWin.sleep = BOX__.capWin.sleep + 1
    capLog("庞镇生存（战斗上限）：#%d %s 第 %d 近，超过 %d 只，休眠、走回出生点", id, d and tostring(recOf(d) and recOf(d).name or "?") or "?", rank, MS.COMBAT_CAP)
end
local function capWake(id, l, tn, why, aware)
    if env.engine.mobWakeAI then pcall(env.engine.mobWakeAI, l.a) end
    if l.idleSleep then      -- 12-03 远处待机休眠醒来：单独记数，不算战斗上限的醒
        l.idleSleep, l.dormant, l.lastFocus = nil, nil, -1e9
        if aware then l.aware = true end
        BOX__.capWin.iwake = BOX__.capWin.iwake + 1
        return
    end
    l.dormant, l.lastFocus = nil, -1e9
    if aware then l.aware = true end
    if why == "free" then BOX__.capWin.free = BOX__.capWin.free + 1 else BOX__.capWin.wake = BOX__.capWin.wake + 1 end
    capLog("庞镇生存（战斗上限）：#%d 醒了（%s）", id, why == "free" and "休眠够久、附近没人，回普通待机" or why)
end
-- 离最近的活着的玩家多远（直线平方，读不到 nil）
local function nearestPlayerDD(l)
    local at = env.locOf and env.locOf(l.a)
    if not at then return nil end
    local best
    for _, p in ipairs(env.participants and env.participants() or {}) do
        if env.participant(p) then
            local q = posOf(p)
            if q then local dd = (q.x - at.X) ^ 2 + (q.y - at.Y) ^ 2; if not best or dd < best then best = dd end end
        end
    end
    if not best then local q = posOf(pid()); if q then best = (q.x - at.X) ^ 2 + (q.y - at.Y) ^ 2 end end
    return best
end
local function idleSleepCheck(id, l, st, tn)
    if not (MS.IDLE_SLEEP and env.engine.mobSleep) or l.dormant or l.h or st ~= "idle" or l.aware then l.idleFarSince = nil; return end
    if l.hp and l.maxHp and l.hp < l.maxHp - 1 then l.idleFarSince = nil; return end
    local dd = nearestPlayerDD(l)
    if not dd or dd < MS.IDLE_SLEEP_R ^ 2 then l.idleFarSince = nil; return end
    l.idleFarSince = l.idleFarSince or tn
    if tn - l.idleFarSince < MS.IDLE_SLEEP_DELAY then return end
    l.idleFarSince = nil
    local okC, ok, why = pcall(env.engine.mobSleep, l.a, nil)
    if not (okC and ok) then capLog("!! 庞镇生存（远处待机）：#%d 停 AI 失败：%s", id, tostring(okC and why or ok)); return end
    l.dormant, l.idleSleep, l.sleepChk = tn, true, tn
    l.idleHp = l.hp
    BOX__.capWin.isleep = BOX__.capWin.isleep + 1
    MS.idleLogN = (MS.idleLogN or 0) + 1
    if MS.idleLogN <= 10 then log("庞镇生存（远处待机）：#%d %s 待机、离最近的玩家 %.0f 米，停 AI（%.0f 米内 / 挨打就醒）", id,
        tostring(recOf(BOX__.defs[id] or {}) and recOf(BOX__.defs[id]).name or "?"), math.sqrt(dd) / 100, MS.IDLE_WAKE_R / 100) end
end
local function capStep(cands, tn)
    -- 12-03 用户"其他玩家在你身边会怎样"：排名按离最近的活着的玩家（不只离我），别人正在打的怪不会被我这台停掉
    local ps = {}
    for _, p in ipairs(env.participants and env.participants() or {}) do
        if env.participant(p) then local q = posOf(p); if q then ps[#ps + 1] = q end end
    end
    if #ps == 0 then local mp = posOf(pid()); if mp then ps[1] = mp end end
    if #ps == 0 then return end
    for _, c in ipairs(cands) do
        local at = env.locOf and env.locOf(c.l.a)
        local best = 1e18
        if at then for _, q in ipairs(ps) do local dd = (at.X - q.x) ^ 2 + (at.Y - q.y) ^ 2; if dd < best then best = dd end end end
        c.dd = best
        -- 只有被玩家（我 / 别的玩家）打中才算挨打、马上醒；被怪 / Boss 打中不算
        c.hit = c.l.pHitAt and tn - c.l.pHitAt <= MS.CAP_HIT_SEC
        if c.hit then c.dd = -1 end
    end
    table.sort(cands, function(a, b) if a.dd ~= b.dd then return a.dd < b.dd end; return a.id < b.id end)
    local wakeRank = math.max(1, MS.COMBAT_CAP - 1)
    for i, c in ipairs(cands) do
        local l = c.l
        if l.dormant then
            if c.hit then capWake(c.id, l, tn, "挨打了", true)
            elseif i <= wakeRank and tn - l.dormant >= MS.CAP_MIN_SLEEP then capWake(c.id, l, tn, "轮到了，第 " .. i .. " 近") end
        elseif i > MS.COMBAT_CAP then
            l.capOverSince = l.capOverSince or tn
            if tn - l.capOverSince >= MS.CAP_SLEEP_DELAY then l.capOverSince = nil; capSleep(c.id, l, tn, i) end
        else
            l.capOverSince = nil
        end
    end
end
-- 主人那台每拍：休眠中的不跑 focus / patrol；每秒看一次 AI 有没有被游戏跑起来（跑了再停）、够久没人就醒成普通待机
local function dormantStep(id, l, d, tn)
    if l.idleSleep then      -- 12-03 远处待机休眠：每拍看有没有人走近 / 挨打（便宜：只算几个距离）
        local hit = (l.pHitAt and l.pHitAt >= l.dormant) or (l.hp and l.idleHp and l.hp < l.idleHp - 1)
        local dd = nearestPlayerDD(l)
        if hit or (dd and dd < MS.IDLE_WAKE_R ^ 2) then capWake(id, l, tn, hit and "挨打了" or "有人走近", hit) return end
    end
    if tn - (l.sleepChk or -1e9) < MS.STATE_SEC then return end
    l.sleepChk = tn
    if env.engine.mobSleepHold then
        local okH, re, who = pcall(env.engine.mobSleepHold, l.a)
        if okH and re then
            BOX__.capWin.rehold = BOX__.capWin.rehold + 1
            MS.reholdLogN = (MS.reholdLogN or 0) + 1
            if MS.reholdLogN <= 30 then
                local hb = l.lastHitAt and string.format("最近挨打：%.1f 秒前，%s", tn - l.lastHitAt, tostring(l.lastHitKind or "?")) or "睡下后没挨过打"
                if l.lastHitAt and l.lastHitAt < l.dormant then hb = "睡下后没挨过打（睡前 " .. string.format("%.1f", l.dormant - l.lastHitAt) .. " 秒挨过 " .. tostring(l.lastHitKind) .. "）" end
                log("庞镇生存（战斗上限）：#%d 休眠 %.0f 秒后 AI 又被游戏跑起来，再停（%s；%s）", id, tn - l.dormant, tostring(who or "-"), hb)
            end
        end
    end
    if not l.idleSleep and tn - l.dormant >= MS.SLEEP_FREE_SEC then
        local at = env.locOf and env.locOf(l.a)
        local near = false
        if at then
            for _, p in ipairs(env.participants and env.participants() or {}) do
                if env.participant(p) then
                    local q = posOf(p)
                    if q and (q.x - at.X) ^ 2 + (q.y - at.Y) ^ 2 < MS.FOCUS_R ^ 2 then near = true; break end
                end
            end
        end
        if not near then capWake(id, l, tn, "free") end
    end
end
-- 12-24 模组刷的 Boss 没有刷怪点：炎茹会沿直线飞走，飞出 50 米就算脱战、回满血重来。补成它的出生点（基础包 LO.spawnHome）。
-- l 是每次在本机生成 / 从实例池拿出来新建的，所以换地方复用时会重写一遍
function MS.homeStep(id, l, d, tn)
    if not l.h or l.homed or not env.spawnHome then return end
    l.home = l.home or {}
    local rec = recOf(d)
    local ok, note, err = pcall(env.spawnHome, l.home, l.a, rec and rec.path, { X = d.hx or d.x, Y = d.hy or d.y, Z = d.hz or d.z }, nil, tn)
    l.homed = not ok or l.home.homed
    if not ok then note, err = "补刷怪点出错：" .. tostring(note), true end
    if note then log("%s庞镇生存（怪物）：Boss #%d %s %s", err and "!! " or "", id, nameOf(d), note) end
end
-- 12-27 玉瓒这类 Boss 的大招要在关卡里找落点标记，没有就飞向世界原点（基础包 LO.bossMarks）；替身放同一招也要，主人 / 替身都放
function MS.markStep(id, l, d)
    if not l.h or l.marked or not env.bossMarks then return end
    l.marked = true
    local rec = recOf(d)
    local ok, note = pcall(env.bossMarks, rec and rec.path, { X = d.hx or d.x, Y = d.hy or d.y, Z = d.hz or d.z })
    if note then log("%s庞镇生存（怪物）：Boss #%d %s %s", ok and "" or "!! ", id, nameOf(d), tostring(note)) end
end
local function focus(l, tn)
    if l.h and env.bossEngine and env.bossEngine.focus then      -- Boss：引擎原来的选目标（最近的活着的参赛者，没启动 AI 就 StartAI）
        if tn - l.lastFocus >= MS.FOCUS_SEC then
            l.lastFocus = tn
            local ok, focused, why = pcall(env.bossEngine.focus, l.h)
            -- 12-10：以前失败原因丢掉了；同一只同一个原因只记一次
            local err = not ok and tostring(focused) or (focused == false and tostring(why)) or nil
            if err and err ~= l.focusErr then log("!! 庞镇生存（Boss 选目标）：%s 没定上目标：%s", tostring((env.bossEngine.actorId and env.bossEngine.actorId(l.h) or "?"):match("([^%.]+)$")), err) end
            l.focusErr = err
        end
        return
    end
    if tn - l.lastFocus < MS.FOCUS_SEC or not (env.engine.mobFocus and env.actorOf) then return end
    l.lastFocus = tn
    -- 12-01 用户"背后接近看不到 B 暗杀"：以前每秒把 30 米内最近的玩家硬塞给怪当目标 → 怪还没看见人就进战斗（AI.State.Combat
    -- 在暗杀的目标忽略表里）。现在没发现人之前交给原生感知，怪自己进了战斗 / 选到目标 / 掉过血之后才接管（一旦接管就一直管）
    if not l.aware and env.engine.mobAware then
        local hit = l.hp and l.maxHp and l.hp < l.maxHp - 1
        if not hit then
            local aware = env.engine.mobAware(l.a)
            if aware ~= true then return aware end
        end
        l.aware = true
        if not MS.awareLogged then
            MS.awareLogged = true
            log("庞镇生存（暗杀）：怪 %s 才开始由模组指定目标（之前交给原生感知）", hit and "掉了血" or "自己发现了人")
        end
    end
    local at = env.locOf(l.a)
    if not at then return end
    local best, bd
    for _, p in ipairs(env.participants and env.participants() or {}) do
        if env.participant(p) and not (env.veiled and env.veiled(p)) then      -- 12-22 复活保护中的人不当目标
            local q = posOf(p)
            if q then
                local dd = (q.x - at.X) ^ 2 + (q.y - at.Y) ^ 2
                if dd < MS.FOCUS_R ^ 2 and (not bd or dd < bd) then best, bd = p, dd end
            end
        end
    end
    if best then
        local a = env.actorOf(best)
        if a then env.engine.mobFocus(l.a, a) end
    end
end
-- 12-02 用户"没有仇恨、已经刷出来的小怪能挂小范围巡逻的 AI 么"：原生巡逻要关卡里的巡逻点，模组刷的怪没有 →
-- 主人那台（只有小怪，Boss 不动）在怪还没发现人（l.aware）、没掉过血时，每隔 PATROL_GAP 秒在出生点 PATROL_R 内挑一点
-- 让 AI 控制器走过去（engine.mobPatrol）。发现人后由原生 AI / focus 接管，不再发巡逻。替身照旧按主人的位置摆。
-- 连续 PATROL_FAIL 次发不出去（没有导航网格等）这只就不巡逻了
MS.PATROL = true
MS.PATROL_R = 600.0
MS.PATROL_GAP = { 6.0, 12.0 }
MS.PATROL_FAIL = 3
MS.PATROL_RETRY = 1.0      -- 在空中发不出：这么久后再试
local function patrol(l, d, tn, aware)
    if not MS.PATROL or l.h or l.aware or l.patrolOff or not l.scaled or not env.engine.mobPatrol then return end
    if l.hp and l.maxHp and l.hp < l.maxHp - 1 then return end
    local g = MS.PATROL_GAP
    local first = not l.patrolAt
    if not first and tn < l.patrolAt then return end
    l.patrolAt = tn + g[1] + math.random() * (g[2] - g[1])
    if first then return end      -- 刚生成先站一会（第一拍只排时间）
    if aware ~= false and env.engine.mobAware and env.engine.mobAware(l.a) == true then return end
    local hx, hy, hz = d.hx or d.x, d.hy or d.y, d.hz or d.z
    local ang, r = math.random() * 2 * math.pi, MS.PATROL_R * math.sqrt(math.random())
    local r1, why = env.engine.mobPatrol(l.a, { x = hx + math.cos(ang) * r, y = hy + math.sin(ang) * r, z = hz })
    MS.patrolN = (MS.patrolN or 0) + 1
    if r1 == 1 or r1 == 2 then
        l.patrolFails = 0
        if MS.patrolN <= 3 then log("庞镇生存（巡逻）：#%d %s 走向出生点 %.0f 米内一点（结果 %d）", d.id, nameOf(d), r / 100, r1) end
    else
        -- 12-02 日志 17:29 两只刚生成就发不出（0）：多半还在下落、不在导航网格上。在空中的不算失败、1 秒后再试；
        -- 落地后连续 PATROL_FAIL 次才不巡逻
        local air = env.engine.mobFalling and env.engine.mobFalling(l.a)
        MS.patrolFailN = (MS.patrolFailN or 0) + 1
        if air then
            l.patrolAt = tn + MS.PATROL_RETRY
            if MS.patrolFailN <= 8 then log("庞镇生存（巡逻）：#%d %s 发不出移动（%s），在空中，不算失败，%.0f 秒后再试", d.id, nameOf(d), tostring(r1 or why), MS.PATROL_RETRY) end
            return
        end
        if MS.GROUND and env.engine.mobGround and MS.groundFix(l, d, "巡逻发不出，") then
            l.patrolAt = tn + MS.PATROL_RETRY      -- 是悬着才发不出：贴地后再试，不算失败
            return
        end
        l.patrolFails = (l.patrolFails or 0) + 1
        if MS.patrolFailN <= 8 then
            log("!! 庞镇生存（巡逻）：#%d %s 发不出移动（%s，在地面 %s，第 %d 次）%s", d.id, nameOf(d), tostring(r1 or why),
                air == false and "是" or "读不到", l.patrolFails, l.patrolFails >= MS.PATROL_FAIL and "，这只不巡逻了" or "")
        end
        if l.patrolFails >= MS.PATROL_FAIL then l.patrolOff = true end
    end
end
MS._patrol = patrol
-- 12-03 用户"怪生成后还是有悬空的"：主人那只（小怪；Boss 不动）生成 / 放出来后 GROUND_AT 这几个时刻、没发现人时
-- 往下打射线看离地多少，悬着就摆到地面（engine.mobGround）。巡逻发不出时也先查一次
MS.GROUND = true
MS.GROUND_AT = { 0.4, 1.5, 4.0 }
MS.MODE_NAME = { [0] = "无", [1] = "走路", [2] = "导航走路", [3] = "下落", [4] = "游泳", [5] = "飞行", [6] = "自定义" }
function MS.groundFix(l, d, why)
    local gap, mode = env.engine.mobGround(l.a)
    MS.groundChecks = (MS.groundChecks or 0) + 1
    if not gap then
        MS.groundMiss = (MS.groundMiss or 0) + 1
        if MS.groundMiss <= 5 then log("庞镇生存（贴地）：#%d %s %s查地面没结果（%s）", d.id, nameOf(d), why, tostring(mode)) end
        return false
    end
    if gap <= env.engine.GROUND_GAP then return false end
    MS.groundFixed = (MS.groundFixed or 0) + 1
    if MS.groundFixed <= 20 or MS.groundFixed % 20 == 0 then
        log("庞镇生存（贴地）：#%d %s %s脚底离地 %.1f 米（移动模式 %s），摆到地面（第 %d 只次 / 查了 %d 次）", d.id, nameOf(d), why,
            gap / 100, MS.MODE_NAME[mode or -1] or tostring(mode), MS.groundFixed, MS.groundChecks)
    end
    return true
end
function MS.groundStep(l, d, tn)
    if not MS.GROUND or l.h or not env.engine.mobGround then return end
    l.groundBase = l.groundBase or tn
    if env.engine.mountGround and tn - l.groundBase < env.engine.MOUNT_GROUND and tn - (l.mgAt or -1e9) >= 0.5 then l.mgAt = tn; pcall(env.engine.mountGround, l.a) end
    local i = l.groundIdx or 1
    local at = MS.GROUND_AT[i]
    if not at or tn - l.groundBase < at then return end
    l.groundIdx = i + 1
    if l.aware then return end
    MS.groundFix(l, d, string.format("生成后 %.1f 秒", tn - l.groundBase))
end
local function sample(tn)
    local st = {}
    local levelBudget = BOX__.spawnedThisStep and 0 or 1
    local sendSt = tn - BOX__.lastSt >= MS.ST_SEC
    local audience
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        local validActor = alive(l.a)
        if l.fname and tn - (l.identAt or -1e9) >= MS.IDENT_SEC then      -- 12-03 名字核对（见 fnameOf）
            l.identAt = tn
            local n = validActor and fnameOf(l.a) or nil
            if n and n ~= l.fname then
                MS.identLost = (MS.identLost or 0) + 1
                log("!! 庞镇生存（怪物）：#%d %s 的 actor 已经不是它了（原来 %s，现在这块是 %s），扔掉记录、不再碰（累计 %d 次）",
                    id, d and nameOf(d) or "?", l.fname, n, MS.identLost)
                if l.addr then BOX__.byAddr[l.addr] = nil end
                BOX__.locals[id] = nil
                if d and d.owner == pid() then release(id, "gone") end
                l = nil
            end
        end
        if not l then
        elseif d and not d.dead and validActor and l.h and l.h.guardPending and env.bossEngine.guardStep then
            -- 12-01：锁血没挂上不再销毁重生成（以前碧海大师一局整只生成再删 10 多次），同一个实例上隔 0.5 秒重挂，10 秒还不行才算失败
            local okG, r, g = pcall(env.bossEngine.guardStep, l.h, tn)
            if okG and r == "ok" then
                log("庞镇生存（怪物）：Boss #%d %s 锁血补挂上了（重挂 %d 次）", id, nameOf(d), g and g.tries or 0)
            elseif not okG or r == "fail" then
                if d.owner == pid() then release(id, "guard") end
                dropLocal(id)
                MS.spawnFails = (MS.spawnFails or 0) + 1
                backoff(d, tn)
                log("!! 庞镇生存（怪物）：Boss #%d %s 锁血 %.0f 秒没挂上（重挂 %d 次）%s，收掉，%.0f 秒后再生成", id, nameOf(d), env.bossEngine.GUARD_GIVEUP or 10,
                    g and g.tries or 0, okG and "" or ("：" .. tostring(r)), math.min(30, 2 ^ d.failN))
            end
            validActor = BOX__.locals[id] ~= nil and alive(l.a)
        end
        if l and d and not d.dead and validActor and BOX__.locals[id] then
            if not l.scaled then
                -- 12-01 卡顿：设等级 + 写属性一拍最多一只，这一拍刚生成过怪就留到下一拍（不和生成挤同一帧）
                local lvWait = l.level and not l.lvSet and (levelBudget <= 0)
                if tn - l.at >= 0.5 and not lvWait then
                    local _, err
                    if l.level and not l.lvSet then      -- 12-01 原版怪物等级（docs/ROYALE_TIERS.md §6）
                        levelBudget = levelBudget - 1
                        local info
                        info, err = MS.setLevel(id, l, d, tn)
                        if info then l.lvSet = info
                        elseif not (err == "not_ready" and tn - l.at < 5) then l.lvSet = { failed = err } end
                    elseif (l.hpMul > 1.001 or l.atkMul > 1.001) and env.engine.scaleMob then _, err = env.engine.scaleMob(l.a, l.hpMul, l.atkMul) end
                    if not (err == "not_ready" and tn - l.at < 5) then
                        l.maxHp = env.attrOf(l.a, "Health_Max")
                        l.hp = env.attrOf(l.a, "Health")
                        l.scaled = (l.maxHp or 0) > 0 or tn - l.at >= 5      -- 属性集还没初始化（读到 0）：再等，最多 5 秒
                    end
                end
            else
                if l.lvSet and l.lvSet.checkAt and tn >= l.lvSet.checkAt then MS.checkLevel(id, l, d) end
                hpCheck(id, l, d)
                if l.want and BOX__.locals[id] == l then MS.holdLevel(id, l, d, tn) end
            end
            MS.markStep(id, l, d)
            if l.role == "own" and d.owner == pid() then
                MS.groundStep(l, d, tn)
                MS.homeStep(id, l, d, tn)
                if l.dormant then
                    dormantStep(id, l, d, tn)
                else
                    -- focus 刚判定它还未发现玩家时，巡逻沿用本次结果。
                    local aware = focus(l, tn)
                    patrol(l, d, tn, aware)
                end
                -- 12-02 卡顿：附近（FAR_R 内）没别人、也没人观战时，采样只用来更新这只怪记的位置 → 每 ST_KEEP 秒一次就够，
                -- 不用每 0.2 秒读一遍位置 / 动作 / 技能 / 目标。有没有人在附近每秒算一次
                if tn - (l.nearAt or -1e9) >= 1.0 then
                    audience = audience or sampleAudience()
                    l.nearAt, l.near = tn, nearOthers(d, audience)
                    l.poseD = l.near and nearPose(d, audience) or nil
                end
                local due = sendSt and (l.near or tn - (l.sampAt or -1e9) >= MS.ST_KEEP)
                if due and env.engine.mobSample then
                    l.sampAt = tn
                    local s
                    if l.poseAt and tn - l.poseAt < 0.3 then s = l.sample end      -- 位置包刚采过，不再读一遍
                    s = s or env.engine.mobSample(l.a, l.sample, env.pidOf, not l.near)
                    if s then
                        d.x, d.y, d.z, d.yaw = s.x, s.y, s.z, s.yaw
                    end
                    if s and l.near then
                        l.sample = s
                        local w = l.wire
                        local slim = l.poseAt and tn - l.poseAt < 0.3 and not (env.poseAll and not env.poseAll())
                        local changed = not w or tn - (l.wireAt or -1e9) >= MS.ST_KEEP or d.hpDirty or not slim and ((s.x - w.x) ^ 2 + (s.y - w.y) ^ 2 + (s.z - w.z) ^ 2 >= 100
                            or math.abs(s.yaw - w.yaw) >= 3 or s.actSeq ~= w.actSeq or s.target ~= w.target)
                        if changed then
                            st[#st + 1] = string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d", id, r0(s.x), r0(s.y), r0(s.z), r0(s.yaw), s.actSeq,
                                nameIdx(s.act), nameIdx(s.abil), s.target or 0, d.frac)
                            l.wire, l.wireAt, d.hpDirty = s, tn, nil
                        end
                    end
                end
            end
        end
    end
    if sendSt then
        BOX__.lastSt = tn
        -- 12-02 双开实测：联机程序的可靠通道收方按内容去重（最近 128 条里一模一样的当重复丢，fornet Reliable.cs），
        -- 站着不动的怪主人每秒发的 M_ST 一字不差 → 别人只收到第一条，5 秒（SILENT_SEC）后当主人走了抢过去，
        -- 两边来回抢（#272 一分钟换了 6 代主人），每换一次按记的高度 +30 重新生成，越抬越高。
        -- 每包末尾加一个只有序号的条目，让内容每次都不同；旧版收方按"字段数不是 10"跳过这一条
        chunks(st, MS.ST_PER_PACKET, function(s)
            MS.stSerial = (MS.stSerial or 0) % 2000000000 + 1
            send("M_ST", s .. ";" .. MS.stSerial)
        end)
    end
end
-- 位置包：每帧来一次，自己掐 POSE.SEC；发包那一帧让一下（最多让一帧）
function MS.poseStep()
    local eng, tn = env.engine, t()
    if tn - (BOX__.poseAt or -1e9) < eng.POSE.SEC - 0.004 then return end
    if env.isSendFrame and not BOX__.poseYield and env.isSendFrame() then BOX__.poseYield = true; return end
    BOX__.poseYield, BOX__.poseAt = nil, tn
    local c0 = os.clock()
    local want = {}
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        if l.role == "own" and l.poseD and not l.dormant and d and not d.dead and d.owner == pid() then want[#want + 1] = { id = id, l = l, d = d } end
    end
    if #want > eng.POSE.MAX then table.sort(want, function(a, b) if a.l.poseD ~= b.l.poseD then return a.l.poseD < b.l.poseD end; return a.id < b.id end) end
    local out, bars = {}, {}
    for i = 1, math.min(#want, eng.POSE.MAX) do
        local id, l, d = want[i].id, want[i].l, want[i].d
        local s = alive(l.a) and eng.mobSample(l.a, l.sample, env.pidOf, false) or nil
        if s then
            l.sample, l.poseAt, l.poseW = s, tn, l.poseW or {}
            d.x, d.y, d.z, d.yaw = s.x, s.y, s.z, s.yaw
            if eng.barItem then      -- 12-27 盾 / 杀气（小怪也带：替身跟着主人破防）
                l.barW = l.barW or {}
                bars[#bars + 1] = eng.barItem(l.barW, id, l.a, tn)
            end
            if eng.poseChanged(l.poseW, s, tn) then out[#out + 1] = eng.poseItem(id, s, nameIdx(s.act), nameIdx(s.abil), s.hx and nameIdx(s.hact) or 0) end
        end
    end
    for _, it in ipairs(bars) do out[#out + 1] = it end
    if #out > 0 then
        MS.poseSerial = (MS.poseSerial or 0) % 2000000000 + 1
        BOX__.poseOut = MS.poseSerial .. "," .. tostring(env.poseKey and env.poseKey() or 0) .. ";" .. table.concat(out, ";")
        MS.poseSent = (MS.poseSent or 0) + 1
    else BOX__.poseOut = nil end
    local ms = (os.clock() - c0) * 1000
    BOX__.perf.sample = BOX__.perf.sample + ms
    note("·怪·位置包", ms)
end
function MS.poseWire() return BOX__.active and BOX__.poseOut or nil end
local function poseLoop()
    if BOX__.poseOn or not (MS.POSE and env.engine.poseItem) then return end
    local any = false
    for _, l in pairs(BOX__.locals) do if l.poseD and l.role == "own" then any = true; break end end
    if not any then BOX__.poseOut = nil; return end
    local L = rawget(_G, "LOOP")
    if not (L and L.start) then return MS.poseStep() end
    BOX__.poseOn = true
    if not L.start("royale.pose", function()
        if BOX__.active then for _, l in pairs(BOX__.locals) do if l.poseD and l.role == "own" then return true end end end
        BOX__.poseOn, BOX__.poseOut = false, nil
        return false
    end, MS.poseStep, { travel = "skip", err = function(e)
        if not BOX__.poseErr then BOX__.poseErr = true; log("!! 庞镇生存（怪物）：位置包出错：%s", tostring(e)) end
    end }) then BOX__.poseOn = false; MS.poseStep() end
end
-- 收到主人的位置包：替身的新位置马上交给每帧那一步，招也在下一帧放
function MS.poseRecv(from, data)
    if not BOX__.active or not env.engine.poseRead then return end
    BOX__.poseIn = BOX__.poseIn or {}
    local box = BOX__.poseIn[from] or {}
    BOX__.poseIn[from] = box
    local list = env.engine.poseRead(data, env.poseKey and env.poseKey() or 0, box)
    if not list then return end
    MS.poseGot = (MS.poseGot or 0) + 1
    local names, tn = BOX__.nameIn[from] or {}, t()
    for id, b in pairs(list.bars or {}) do
        local d, l = BOX__.defs[id], BOX__.locals[id]
        if d and not d.dead and d.owner == from and l and l.role == "rep" then
            l.barEx = b
            if l.scaled and alive(l.a) then MS.lookHits(id, l); env.engine.shachiTo(l.a, b.shachi); env.engine.shieldTo(l.a, b.shield); if l.look then l.look.sc, l.look.sh = env.attrOf(l.a, "Shachi"), env.attrOf(l.a, "Shield") end end
        end
    end
    for _, s in ipairs(list) do
        local d = s.id <= MS.MAX_ID and BOX__.defs[s.id] or nil
        if d and not d.dead and d.owner == from then
            s.actPath = s.act == 0 and "" or names[s.act]      -- 名字还没到 = nil：等下一包
            s.abilPath = s.abil > 0 and names[s.abil] or ""
            if s.abil > 0 and not names[s.abil] and env.engine.nameWait and env.engine.nameWait(d, s.actSeq, tn) then s.actPath = nil end
            s.hpath = s.hact and (s.hact == 0 and "" or names[s.hact])
            s.at, s.frac = tn, d.frac
            d.x, d.y, d.z, d.yaw, d.st, d.heardAt = s.x, s.y, s.z, s.yaw, s, tn
            local l = BOX__.locals[s.id]
            if l and l.role == "rep" and l.follow then l.stSeen = s; env.engine.followTo(l, s) end
        end
    end
end
-- 12-01 原版怪物等级：生成 0.5 秒后写 Level（游戏自己的改属性函数）并按原版算法写血 / 攻 / 杀气（engine E.levelStats，ROYALE_TIERS §6.1），
-- 再过 LEVEL_CHECK 秒读回对（前 LEVEL_LOG 只写日志）。
-- 没变也不退回模组加强（用户：设不了就报回来）——日志写 "!! ……原版等级没生效"
MS.LEVEL_LOG, MS.LEVEL_CHECK = 12, 1.0
function MS.setLevel(id, l, d, tn)
    local eng = env.engine
    if not eng.mobLevel then
        if not MS.levelWarned then MS.levelWarned = true; log("!! 庞镇生存（原版等级）：引擎没有 mobLevel，等级没设") end
        return nil, "no mobLevel"
    end
    local mul = d.boss and env.bossHpMul and env.bossHpMul() or nil      -- 12-23 挑战的 Boss：等级属性保得住，血按这个倍数减（nil = 照旧）
    local hard = mul and { hp = mul } or nil
    local ok, info, err = pcall(eng.mobLevel, l.a, l.level, env.bossLv1 and d.boss and function(k, v) local r = recOf(d); return env.bossLv1(r and r.id, k, v) end or nil, hard)
    if not ok then info, err = nil, tostring(info) end
    if not info then
        if err ~= "not_ready" then
            MS.levelFails = (MS.levelFails or 0) + 1
            if MS.levelFails <= 3 then log("!! 庞镇生存（原版等级）：#%d %s 设 Lv%d 失败：%s", id, nameOf(d), l.level, tostring(err)) end
        end
        return nil, err
    end
    info.checkAt = tn + MS.LEVEL_CHECK
    l.want = hard and hard.want or nil
    local ease = not d.boss and env.ease and env.ease() or nil      -- 12-24 挑战难度：小怪 / 精英只动血，写法和 Boss 一样保得住
    if ease and eng.easeHealth then
        local okE, w = pcall(eng.easeHealth, l.a, ease, info.hm0)
        l.want = okE and w or nil
        MS.easeN = (MS.easeN or 0) + 1
        if not l.want then log("!! 庞镇生存（挑战难度）：#%d %s 的血没改成（%s）", id, nameOf(d), tostring(w))
        elseif MS.easeN <= MS.LEVEL_LOG then log("庞镇生存（挑战难度）：#%d %s 血 %.0f（×%.2f）", id, nameOf(d), l.want.Health_Max, ease) end
    end
    info.hard = l.want ~= nil
    return info
end
-- Boss：转阶段之类把血上限 / 攻击改掉了就补写（每秒看一次），血按共享血量摆回去
function MS.holdLevel(id, l, d, tn)
    if not l.want or tn < (l.holdAt or 0) then return end
    l.holdAt = tn + 1.0
    local k, cur, v = env.engine.levelHold(l.a, l.want, d.frac / MS.FRAC)
    if not k then return end
    if not l.held then l.held = true; log("庞镇生存（原版等级）：#%d %s 的 %s 被改成 %.0f（要 %.0f），补写", id, nameOf(d), k, cur, v) end
    l.maxHp, l.hp = env.attrOf(l.a, "Health_Max"), env.attrOf(l.a, "Health")
end
function MS.checkLevel(id, l, d)
    local s = l.lvSet
    s.checkAt = nil
    local hm, atk = env.attrOf(l.a, "Health_Max"), env.attrOf(l.a, "Attack")
    local moved = (hm and s.hm0 and math.abs(hm - s.hm0) > 0.5) or (atk and s.at0 and math.abs(atk - s.at0) > 0.01) or false
    local same = s.lv0 ~= nil and math.abs((s.lv0 or 0) - l.level) < 0.5      -- 本来就是这个等级：不变是对的
    if (tonumber(l.level) or 0) <= 1 then same = true end      -- 12-03：1 级的曲线倍率就是 ×1，血 / 攻本来就不变（以前每只都报"没生效"）
    MS.levelN = (MS.levelN or 0) + 1
    if moved or same then MS.levelOk = (MS.levelOk or 0) + 1 else MS.levelStuck = (MS.levelStuck or 0) + 1 end
    if MS.levelN <= MS.LEVEL_LOG or (not moved and not same and (MS.levelStuck or 0) <= 3) then
        log("%s庞镇生存（原版等级）：#%d %s%s Lv %s → %s（读回 %s），Health_Max %.0f → %.0f，Attack %.1f → %.1f：%s%s",
            (moved or same) and "" or "!! ", id, d.elite and "精英 " or (d.boss and "Boss " or ""), nameOf(d),
            tostring(s.lv0), tostring(l.level), tostring(s.lv), s.hm0 or -1, hm or -1, s.at0 or -1, atk or -1,
            moved and "生效" or (same and "本来就是这个等级" or "原版等级没生效（血 / 攻没跟着变，没退回模组加强）"),
            s.recalc and ("；按原版算法：" .. tostring(s.recalc)) or "")
    end
    -- 血上限变了：生成时满血的补满（共享血量按万分比走，不受影响）
    if moved and hm and hm > 0 then
        local hp = env.attrOf(l.a, "Health")
        if not s.hard and hp and s.hm0 and hp >= s.hm0 - 0.5 then env.setAttr(l.a, "Health", hm) end
        l.maxHp, l.hp = hm, env.attrOf(l.a, "Health")
    end
end

-- 12-23 用户"抖的问题里武林也修"（登楼双开时看到客机的怪一直抖：替身出招时自己的根运动往前走，每 0.1 秒又被摆回主人的位置）：
-- 近处的替身改成每帧匀速跟（引擎 E.followTo / followStep / followEnd，和登楼同一套）；FOLLOW_R 以外、超过 FOLLOW_MAX 只的照旧（每帧摆要花时间）
MS.FOLLOW_R, MS.FOLLOW_OUT, MS.FOLLOW_MAX = 3000.0, 3600.0, 10
MS.REP_SURE_R, MS.REP_SURE_DZ = 2000.0, 600.0      -- 替身：直线这么近（高差也小）就不按寻路筛（scan）
local followErr
local function followAll()
    local eng = env.engine
    for id, l in pairs(BOX__.locals) do
        if l.follow and l.role == "rep" then
            local d = BOX__.defs[id]
            local s = d and d.st
            if s and s.vx and s.actSeq ~= l.appliedSeq and eng.mobAct then      -- 位置包带来的新招：不等 0.1 秒一拍
                local target = s.target > 0 and env.actorOf and env.actorOf(s.target) or nil
                if target then pcall(eng.mobFocus, l.a, target) end
                pcall(eng.mobAct, l.a, { actSeq = s.actSeq, act = s.actPath, abil = s.abilPath, age = s.age }, l)
            end
            local ok, err = pcall(eng.followStep, l.a, l)
            if not ok and not followErr then followErr = true; log("!! 庞镇生存（怪物）：#%d 替身每帧跟随出错：%s", id, tostring(err)) end
        end
    end
end
local function followPick(me)
    local eng = env.engine
    if not (eng.followStep and eng.followEnd) then return end
    local want = {}
    for _, l in pairs(BOX__.locals) do
        if l.role == "rep" then
            local at = alive(l.a) and env.locOf(l.a) or nil
            local dd = at and (at.X - me.X) ^ 2 + (at.Y - me.Y) ^ 2 or nil
            if dd and dd < (l.follow and MS.FOLLOW_OUT or MS.FOLLOW_R) ^ 2 then want[#want + 1] = { l = l, dd = l.follow and dd * 0.7 or dd } end      -- 已经在跟的占点便宜，免得两只来回换
        end
    end
    table.sort(want, function(a, b) return a.dd < b.dd end)
    local on = {}
    for i = 1, math.min(#want, MS.FOLLOW_MAX) do on[want[i].l] = true end
    for _, l in pairs(BOX__.locals) do
        if l.role == "rep" then
            if on[l] then l.follow = true elseif l.follow then pcall(eng.followEnd, l.a, l); l.pos, l.stSeen = nil, nil end
        end
    end
    if next(on) and not MS.following then
        local L = rawget(_G, "LOOP")
        if not (L and L.start) then return followAll() end
        MS.following = true
        if not L.start("royale.rep", function()
            for _, l in pairs(BOX__.locals) do if l.follow then return true end end
            MS.following = false
            return false
        end, followAll, { travel = "skip" }) then MS.following = false; followAll() end
    end
end

-- 替身：每拍往主人最新的位置挪一半（0.1 秒一拍），差 10 米以上直接摆；动作序号变了放同一个动作
local function replicas(me)
    followPick(me)
    local eng = env.engine
    if not eng.mobApply then return end
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        local s = d and d.st
        if l.role == "rep" and s and alive(l.a) then
            local cur = l.pos or { x = s.x, y = s.y, z = s.z }
            local dx, dy, dz = s.x - cur.x, s.y - cur.y, s.z - cur.z
            if dx * dx + dy * dy + dz * dz > 1000 ^ 2 then cur = { x = s.x, y = s.y, z = s.z }
            else cur = { x = cur.x + dx * 0.5, y = cur.y + dy * 0.5, z = cur.z + dz * 0.5 } end
            l.pos = cur
            if l.follow and l.stSeen ~= s then l.stSeen = s; eng.followTo(l, s) end
            local target = s.target and s.target > 0 and env.actorOf and env.actorOf(s.target) or nil
            local ok, why = eng.mobApply(l.a, { x = cur.x, y = cur.y, z = cur.z, yaw = s.yaw, actSeq = s.actSeq, act = s.actPath, abil = s.abilPath, age = s.age }, l, target)
            if not ok and not l.applyWarned then l.applyWarned = true; log("!! 庞镇生存（怪物）：#%d 替身摆不上：%s", id, tostring(why)) end
        end
    end
end

-- 每拍（ROY.step，约 0.1 秒）调；o = { elapsed = 本机看到的交手秒数（交手前 nil）, materialize = 本机要不要生成怪 }
-- 12-01 卡顿：开局把这局要出的 Boss 各生成一只、藏进引擎实例池（别的图的 Boss 蓝图第一次生成要同步读几秒，
-- 放在开局一起读，之后走近直接从池里拿）。每拍最多一只（一只就可能卡几秒），记每只用了多久
BOX__.prewarmQ, BOX__.prewarmN, BOX__.prewarmDone, BOX__.prewarmAt = {}, 0, 0, -1e9
MS.PREWARM_GAP = 0.3
BOX__.prewarmGap = MS.PREWARM_GAP
BOX__.spawnWarmTried, BOX__.spawnWarmLeft = {}, 0

-- 出生等待期最多读三种附近小怪蓝图，每拍一种，不创建隐藏实例。
-- Lua 缓存里的 UClass 仍可能被回收，实战刷怪沿用原有加载兜底。
local function spawnWarmStep(here)
    local eng = env.engine
    if BOX__.spawnWarmLeft <= 0 or #BOX__.prewarmQ > 0 or not BOX__.built[1] then return end
    if not (eng and eng.mobClassCached and eng.loadMobClass) then return end
    local x, y = here.X or here.x, here.Y or here.y
    if type(x) ~= "number" or type(y) ~= "number" then return end
    local best, bestDist
    for _, d in pairs(BOX__.defs) do
        if not d.dead and not d.boss and not d.placeholder then
            local rec = recOf(d)
            local dist = (d.x - x)^2 + (d.y - y)^2
            if rec and rec.path and dist < MS.NEAR_R^2 and (not bestDist or dist < bestDist)
                and not BOX__.spawnWarmTried[rec.path] and not eng.mobClassCached(rec.path) then
                best, bestDist = rec, dist
            end
        end
    end
    if not best or not spreadOk("怪·出生预读") then return end
    BOX__.spawnWarmTried[best.path], BOX__.spawnWarmLeft = true, BOX__.spawnWarmLeft - 1
    local started = os.clock()
    local timing = {}
    local ok, cls = pcall(eng.loadMobClass, best.path, timing)
    local ms = (os.clock() - started) * 1000
    note("·怪·出生预读", ms)
    noteClassTiming(timing)
    log("庞镇生存（小怪出生预读）：%s %s，%.0f ms%s，蓝图 %s", best.name or best.path,
        ok and cls and "成功" or "失败", ms, classTimingText(timing), best.path)
end
-- reset = true：换了世界后重排（旧队列作废、计数重来）；gap：这一批两只之间隔几秒（12-03 复活后重排用 2 秒，不给就 PREWARM_GAP）
function MS.prewarm(recs, reset, gap)
    BOX__.warmOn = true      -- 12-02：到了出生点、难度定了 → 小怪也开始留类的（warmStep）
    BOX__.prewarmGap = tonumber(gap) or MS.PREWARM_GAP
    BOX__.spawnWarmTried, BOX__.spawnWarmLeft = {}, 3
    if reset then BOX__.prewarmQ, BOX__.prewarmN, BOX__.prewarmDone = {}, 0, 0 end
    for _, rec in ipairs(recs or {}) do BOX__.prewarmQ[#BOX__.prewarmQ + 1] = rec; BOX__.prewarmN = BOX__.prewarmN + 1 end
    BOX__.prewarmAt = nil      -- 先空一拍，让"正在载入本局 Boss"的提示画出来再开始卡
end
function MS.prewarmState() return BOX__.prewarmDone, BOX__.prewarmN, #BOX__.prewarmQ end
local function prewarmStep(tn, me)
    if #BOX__.prewarmQ == 0 or not me then return end
    if not BOX__.prewarmAt then BOX__.prewarmAt = tn; return end
    if tn - BOX__.prewarmAt < BOX__.prewarmGap then return end
    if not (env.bossEngine and env.bossEngine.prewarm) then BOX__.prewarmQ = {}; return end
    local rec = table.remove(BOX__.prewarmQ, 1)
    local c0 = os.clock()
    local ok, r, err = pcall(env.bossEngine.prewarm, rec, { x = me.X, y = me.Y, z = me.Z })
    local pms = (os.clock() - c0) * 1000
    if ok and r and err ~= "already" and env.onBossLoad then pcall(env.onBossLoad, rec, pms) end
    BOX__.prewarmAt = tn
    BOX__.prewarmDone = BOX__.prewarmDone + 1
    log("%s庞镇生存（Boss 预载）：%d/%d %s %s，%.0f ms%s", (ok and r) and "" or "!! ", BOX__.prewarmDone, BOX__.prewarmN, tostring(rec.name or rec.id),
        (ok and r) and (err == "already" and "池里已有" or "生成好藏进实例池") or ("失败：" .. tostring(ok and err or r)),
        (os.clock() - c0) * 1000, #BOX__.prewarmQ == 0 and string.format("；池里共 %d 只", env.bossEngine.parkedCount and env.bossEngine.parkedCount() or -1) or "")
end

-- 留类的：生成一只、马上藏起来。返回 true / false
local function warmOne(path, name, me)
    local eng = env.engine
    local c0 = os.clock()
    local a, info = eng.spawnMob(path, { x = me.X, y = me.Y, z = (me.Z or 0) + MS.WARM_LIFT }, 0)
    local ok, why = a ~= nil, info
    if a then
        local okC, okP, w = pcall(eng.mobPark, a)
        if not (okC and okP) then
            ok, why = false, "藏不起来：" .. tostring(okC and w or okP)
            if alive(a) and eng.destroyMob then pcall(eng.destroyMob, a) end
        end
    end
    local ms = (os.clock() - c0) * 1000
    BOX__.perf.warm = BOX__.perf.warm + ms
    if ok then
        local addr = env.addrOf and env.addrOf(a)
        BOX__.keep[path], BOX__.keepN = { a = a, addr = addr }, BOX__.keepN + 1
        if addr then BOX__.keepAddr[addr] = true end
        BOX__.warmFails[path] = nil
        BOX__.warmStat.n, BOX__.warmStat.ms = BOX__.warmStat.n + 1, BOX__.warmStat.ms + ms
        if ms > BOX__.warmStat.max then BOX__.warmStat.max, BOX__.warmStat.maxName = ms, name end
    else
        BOX__.warmFails[path] = (BOX__.warmFails[path] or 0) + 1
        log("!! 庞镇生存（怪物预载）：%s 没留住（第 %d 次，%.0f ms）：%s", tostring(name), BOX__.warmFails[path], ms, tostring(why))
    end
    return ok
end
local function warmStep(tn, me, watch)
    if not (MS.WARM and me and (BOX__.warmOn or watch) and BOX__.built[1]) then return end
    if #BOX__.prewarmQ > 0 or tn - BOX__.warmAt < MS.WARM_GAP then return end      -- Boss 先
    if not (env.engine.spawnMob and env.engine.mobPark) then return end
    -- 这局还活着的怪用到的种类里，挑离我最近的那只的那一种
    local best, bd, bname, left = nil, nil, nil, 0
    local seen = {}
    for _, d in pairs(BOX__.defs) do
        if not d.dead and not d.boss and not d.placeholder then
            local rec = recOf(d)
            local path = rec and rec.path
            if path and not BOX__.keep[path] and (BOX__.warmFails[path] or 0) < MS.WARM_FAIL then
                if not seen[path] then seen[path] = true; left = left + 1 end
                local dd = (d.x - me.X) ^ 2 + (d.y - me.Y) ^ 2
                if not bd or dd < bd then best, bd, bname = path, dd, rec.name end
            end
        end
    end
    if not best then
        if not BOX__.warmStat.logged and BOX__.warmStat.n > 0 then
            BOX__.warmStat.logged = true
            log("庞镇生存（怪物预载）：这局用到的怪都留了一只（%d 种，这一轮合计 %.0f ms，最慢 %s %.0f ms），之后刷怪不用再读盘",
                BOX__.keepN, BOX__.warmStat.ms, tostring(BOX__.warmStat.maxName), BOX__.warmStat.max)
        end
        return
    end
    BOX__.warmAt = tn
    if not BOX__.warmStat.started then
        BOX__.warmStat.started = true
        log("庞镇生存（怪物预载）：开始给这局用到的 %d 种怪各留一只（离我近的先，每 %.1f 秒一种）", left, MS.WARM_GAP)
    end
    warmOne(best, bname, me)
end
MS._warmStep = warmStep
function MS.warmState() return BOX__.keepN, BOX__.warmOn end

-- 12-03 刷怪距离对照（用户"减少刷怪距离对性能有没有大提升"）：net/royale_mobr.txt 写 "near=50 far=80"（米）就用它，
-- 没有 / 写错就用默认 NEAR_R / FAR_R。每局开始（MS.reset）读一次；只改本机生成 / 收掉的距离，不影响别人。
MS.DEF_NEAR_R, MS.DEF_FAR_R = MS.NEAR_R, MS.FAR_R
function MS.setRange(near, far, why)
    near, far = tonumber(near), tonumber(far)
    if near and far and near >= 10 and far > near and far <= 400 then
        MS.NEAR_R, MS.FAR_R = near * 100, far * 100
        log("庞镇生存（刷怪距离）：%s，%.0f 米内生成、%.0f 米外收掉（默认 %.0f / %.0f）", why or "按设置", near, far, MS.DEF_NEAR_R / 100, MS.DEF_FAR_R / 100)
        return true
    end
    MS.NEAR_R, MS.FAR_R = MS.DEF_NEAR_R, MS.DEF_FAR_R
    if near or far then log("!! 庞镇生存（刷怪距离）：%s 写的 near=%s far=%s 不对（要 10 ≤ near < far ≤ 400），用默认", why or "设置", tostring(near), tostring(far)) end
    return false
end
function MS.step(tn, o)
    if not BOX__.active then return end
    if MS.judge[1] then MS.judgeStep(t()) end
    local cStep = os.clock()
    do
        local nl = 0
        for _ in pairs(BOX__.locals) do nl = nl + 1 end
        BOX__.liveStat.n, BOX__.liveStat.sum, BOX__.liveStat.stashSum = BOX__.liveStat.n + 1, BOX__.liveStat.sum + nl, BOX__.liveStat.stashSum + BOX__.stashN
        if nl > BOX__.liveStat.max then BOX__.liveStat.max = nl end
    end
    if env.engine and env.engine.mobCombatState and tn - BOX__.stateStat.at >= MS.STATE_SEC and spreadOk("怪·状态") then
        local cS = os.clock()
        BOX__.stateStat.at = tn
        local c, mf = 0, 0
        local cands = {}
        for id, l in pairs(BOX__.locals) do
            if l.role == "own" and l.a then
                local okC, st = pcall(env.engine.mobCombatState, l.a)
                st = okC and st or nil
                if l.dormant then BOX__.stateStat.dormant = BOX__.stateStat.dormant + 1
                elseif l.h then if st == "combat" or st == "target" then BOX__.stateStat.bossFight = BOX__.stateStat.bossFight + 1 end
                elseif st == "combat" or st == "target" then mf = mf + 1 end
                if st == "combat" then c = c + 1; BOX__.stateStat.combat = BOX__.stateStat.combat + 1
                elseif st == "target" then BOX__.stateStat.target = BOX__.stateStat.target + 1
                elseif st == "idle" then BOX__.stateStat.idle = BOX__.stateStat.idle + 1
                else BOX__.stateStat.unknown = BOX__.stateStat.unknown + 1 end
                if l.h then BOX__.stateStat.boss = BOX__.stateStat.boss + 1 end
                if not l.h and MS.COMBAT_CAP > 0 and env.engine.mobSleep then
                    if l.hp and l.capHp and l.hp < l.capHp - 1 then l.hitAt = tn end
                    l.capHp = l.hp
                    if (l.dormant and not l.idleSleep) or st == "combat" or st == "target" then cands[#cands + 1] = { id = id, l = l } end
                    idleSleepCheck(id, l, st, tn)      -- 12-03 远处待机停 AI
                end
            end
        end
        local capAt = os.clock()
        note("·怪·状态普查", (capAt - cS) * 1000)
        if #cands > 0 then
            capStep(cands, tn)
            note("·怪·战斗上限执行", (os.clock() - capAt) * 1000)
        end
        BOX__.stateStat.n = BOX__.stateStat.n + 1
        BOX__.stateStat.mobFight = BOX__.stateStat.mobFight + mf
        if mf > BOX__.stateStat.maxMobFight then BOX__.stateStat.maxMobFight = mf end
        if c > BOX__.stateStat.maxCombat then BOX__.stateStat.maxCombat = c end
        note("·怪·状态 / 战斗上限", (os.clock() - cS) * 1000)
    end
    o = o or {}
    local maintenanceAt = os.clock()
    if #BOX__.corpses > 0 then sweepCorpses(false) end
    if BOX__.stashN > 0 and tn - (MS.stashSweepAt or -1e9) >= 1.0 then MS.stashSweepAt = tn; stashSweep(false) end
    if env.engine and env.engine.parkStep then pcall(env.engine.parkStep) end      -- 12-03 藏着的 Boss / 小怪又醒了就再藏好
    note("·怪·尸体和实例池维护", (os.clock() - maintenanceAt) * 1000)
    if o.elapsed then
        MS.elapsed = o.elapsed
        build()
    end
    local me = o.materialize and env.myLoc and env.myLoc() or nil
    jumpWatch(me)
    doneCheck(tn)
    local hadBossPrewarm = #BOX__.prewarmQ > 0
    prewarmStep(tn, me or o.here)      -- 12-01：计时开始前（出生点 10 秒 / 复活定住）也能预载
    local watch = false
    if not me and o.watch then      -- 观战：镜头附近摆替身（不认领）
        me, watch = { X = o.watch.X or o.watch.x, Y = o.watch.Y or o.watch.y, Z = o.watch.Z or o.watch.z or 0 }, true
        if not (tonumber(me.X) and tonumber(me.Y)) then me, watch = nil, false end
        if watch and not MS.watchOn then
            MS.watchOn, MS.watchSince = true, tn
            if not MS.watchLogged then
                MS.watchLogged = true
                log("庞镇生存（怪物）：观战中，按镜头位置摆怪物替身（不认领；%.0f 米内，进观战 %.0f 秒后开始、新生成每 %.1f 秒最多一只）",
                    MS.WATCH_NEAR_R / 100, MS.WATCH_DELAY, MS.WATCH_SPAWN_GAP)
            end
        end
        -- 12-02 双开实测：观众收到房主规则晚（名单晚算），之前的认领（M_OWN 只发一次）全错过 → 一直"有主 0"、主人的状态包也不认。
        -- 观战开始和之后每 WATCH_SYNC 秒点名房主要一次全量：各主人顺带重发自己的认领（M_SYNC 那段，每人 3 秒最多服务一次）
        if watch and tn - (MS.watchSyncAt or -1e9) >= MS.WATCH_SYNC then
            MS.watchSyncAt = tn
            MS.syncSerial = (MS.syncSerial or 0) + 1
            send("M_SYNC", string.format("%d,%d", env.hostPid and env.hostPid() or 1, MS.syncSerial))
        end
    elseif not o.watch then
        MS.watchSyncAt = nil
    end
    if not watch then MS.watchOn = nil end
    if not me and not watch and not o.materialize and o.here and not hadBossPrewarm then
        spawnWarmStep(o.here)
    end
    local warmSpot = me or o.here
    if warmSpot and warmSpot.X == nil then warmSpot = { X = warmSpot.x, Y = warmSpot.y, Z = warmSpot.z } end
    if warmSpot and tonumber(warmSpot.X) and tonumber(warmSpot.Y) then warmStep(tn, warmSpot, watch) end
    if me then
        local c0 = os.clock()
        if tn - BOX__.lastScan >= MS.SCAN_SEC and spreadOk("怪·扫描") then BOX__.lastScan = tn; scan(tn, me, watch) end      -- 12-03 定时活儿一帧一项
        local c1 = os.clock()
        if (tn - BOX__.lastSample >= MS.SAMPLE_SEC or tn - BOX__.lastSt >= MS.ST_SEC) and spreadOk("怪·采样") then BOX__.lastSample = tn; sample(tn) end
        poseLoop()
        local c2 = os.clock()
        BOX__.spawnedThisStep = false
        replicas(me)
        MS.barStep(tn, me)
        local c3 = os.clock()
        note("·怪·扫描生成", (c1 - c0) * 1000); note("·怪·采样", (c2 - c1) * 1000); note("·怪·替身", (c3 - c2) * 1000)
        BOX__.perf.scan, BOX__.perf.sample, BOX__.perf.rep = BOX__.perf.scan + (c1 - c0) * 1000, BOX__.perf.sample + (c2 - c1) * 1000, BOX__.perf.rep + (c3 - c2) * 1000
    elseif next(BOX__.locals) then      -- 出局 / 离开庞镇：我的怪全交还、收掉
        for id, l in pairs(BOX__.locals) do if l.role == "own" then release(id, "leave") end; dropLocal(id) end
    end
    -- 自己打的伤害：我是主人直接扣；不是就攒一拍发给主人（广播，主人收）
    local out = {}
    local outN = {}
    for id, q in pairs(BOX__.hitQ) do
        local d = BOX__.defs[id]
        if d and not d.dead and ((q.npm or 0) > 0 or q.nlethal) then      -- 怪物互殴的伤害（先结，玩家这拍的一下照样能补最后一击）
            if d.owner == pid() then MS.npcHit(id, q.npm or 0, q.nlethal == true)
            elseif d.owner ~= 0 then
                local pm = math.min(MS.HIT_MAX, q.npm or 0)
                outN[#outN + 1] = string.format("%d,%d,%d", id, pm, q.nlethal and 1 or 0)
                d.frac = math.max(1, d.frac - pm)
            end
        end
        if d and not d.dead and (q.pm > 0 or q.lethal or (q.n or 0) > 0) then
            if d.owner == pid() then MS.hit(id, pid(), q.pm, q.lethal)
            elseif d.owner ~= 0 then
                local pm = math.min(MS.HIT_MAX, q.pm)
                if q.n then out[#out + 1] = string.format("%d,%d,%d", id + env.engine.HIT_EXT, env.engine.extPack(q.sc, q.sh), q.n) end
                out[#out + 1] = string.format("%d,%d,%d", id, pm, q.lethal and 1 or 0)
                d.frac = math.max(1, d.frac - pm)      -- 本机先扣（主人的状态包会更正）
                d.sentAt = tn
            end
        end
    end
    BOX__.hitQ = {}
    chunks(out, MS.HIT_PER_PACKET, function(s) send("M_HIT", s) end)
    chunks(outN, MS.HIT_PER_PACKET, function(s) send("M_HITN", s) end)
    if #BOX__.ownQ > 0 then chunks(BOX__.ownQ, MS.OWN_PER_PACKET, function(s) send("M_OWN", s) end); BOX__.ownQ = {} end
    if tn - BOX__.lastSum >= MS.SUM_SEC then      -- 每个人都发（错开相位），不靠房主
        BOX__.lastSum = tn
        local _, _, dead = tally()
        local nb = bossCount()
        if BOX__.built[1] or nb > 0 then send("M_SUM", string.format("%d,%d", nb, dead)) end
    end
    BOX__.perf.total = BOX__.perf.total + (os.clock() - cStep) * 1000
end

function MS.owns(addr) return addr ~= nil and (BOX__.byAddr[addr] ~= nil or BOX__.corpseAddr[addr] == true or BOX__.stashAddr[addr] == true or BOX__.keepAddr[addr] == true) end
-- 不带参数：这局的怪物同步开着没有。带地址（12-02 召唤物，驯犬客的狗等）：是不是活着、在场（不是尸体 / 藏起来 / 留类的）的模组怪。
-- 12-02 修：以前文件末尾又定义了一个不带参数的 MS.active，把这个覆盖了 → summonerOf 拿任何 Instigator / Owner 问都返回 true
function MS.active(addr)
    if addr == nil then return BOX__.active end
    return BOX__.byAddr[addr] ~= nil
end
function MS.activeList()
    local r = {}
    for _, l in pairs(BOX__.locals) do
        if l.a and l.addr and BOX__.byAddr[l.addr] and alive(l.a) then r[#r + 1] = { a = l.a, addr = l.addr } end
    end
    return r
end
function MS.byAddr(addr) local id = addr and BOX__.byAddr[addr]; return id and BOX__.defs[id] or nil end
function MS.rateLine(dt)
    dt = math.max(dt or 1, 0.001)
    local parts, total = {}, 0
    for _, dir in ipairs({ "sent", "recv" }) do
        local ops = {}
        for op, c in pairs(BOX__.counts[dir]) do ops[#ops + 1] = op; total = total + c end
        table.sort(ops)
        for _, op in ipairs(ops) do parts[#parts + 1] = string.format("%s%s %.2f", dir == "sent" and "发" or "收", op:sub(3), BOX__.counts[dir][op] / dt) end
    end
    local n, e, dead = tally()
    local own, rep, owned, mine = 0, 0, 0, 0
    for _, l in pairs(BOX__.locals) do if l.role == "own" then own = own + 1 else rep = rep + 1 end end
    for _, d in pairs(BOX__.defs) do if not d.dead and d.owner ~= 0 then owned = owned + 1; if d.owner == pid() then mine = mine + 1 end end end
    local line = string.format("活着 普通 %d / 精英 %d、死 %d、有主 %d（我 %d）；本机 主人 %d 只 / 替身 %d 只（累计生成 %d，藏起来 %d / 放出来 %d，现在藏着 %d）；包/秒 %.2f（%s）；发出 %.0f 字节/秒",
        n, e, dead, owned, mine, own, rep, MS.spawned or 0, MS.stashed or 0, MS.unstashed or 0, BOX__.stashN, total / dt, #parts > 0 and table.concat(parts, "，") or "无", BOX__.counts.bytes / dt)
    BOX__.counts = { sent = {}, recv = {}, bytes = 0 }
    line = line .. string.format("；耗时 ms/秒：合计 %.1f（扫描 %.1f，其中新生成 %.1f / %d 只、最慢 %s %.0f ms；采样 %.1f；替身 %.1f；留类的 %.1f）；留类的 %d 种",
        BOX__.perf.total / dt, BOX__.perf.scan / dt, BOX__.perf.spawn / dt, BOX__.perf.spawnN, tostring(BOX__.perf.spawnMaxName or "-"), BOX__.perf.spawnMax,
        BOX__.perf.sample / dt, BOX__.perf.rep / dt, BOX__.perf.warm / dt, BOX__.keepN)
    if env.engine and env.engine.f2Take then      -- 12-25 位置包和替身跟得准不准
        local f, ai = env.engine.f2Take(), env.engine.aiStat
        line = line .. string.format("；位置包 发 %.1f / 收 %.1f 次/秒%s；替身离主人位置 平均 %.0f / 最大 %.0f 厘米，直接到位 %d 次、快拉 %d 帧；停 AI %d 次、自己又醒 %d 次、重新开 %d 次",
            (MS.poseSent or 0) / dt, (MS.poseGot or 0) / dt, env.poseAll and not env.poseAll() and "（房里有旧版，可靠通道照发 5 次/秒）" or "",
            f.sum / math.max(1, f.n), f.max, f.snap, f.pull, ai.stop, ai.again, ai.start)
        MS.poseSent, MS.poseGot, ai.stop, ai.again, ai.start = 0, 0, 0, 0, 0
    end
    if env.engine and env.engine.keptClasses then line = line .. string.format("；留住蓝图 %d 种", env.engine.keptClasses()) end
    if BOX__.liveStat.n > 0 then
        line = line .. string.format("；刷怪距离 %.0f / %.0f 米，本机活着的平均 %.1f 只、最多 %d 只（藏着的平均 %.1f）",
            MS.NEAR_R / 100, MS.FAR_R / 100, BOX__.liveStat.sum / BOX__.liveStat.n, BOX__.liveStat.max, BOX__.liveStat.stashSum / BOX__.liveStat.n)
    end
    BOX__.liveStat = { n = 0, sum = 0, max = 0, stashSum = 0 }
    if pathStat.n > 0 then      -- 12-03 寻路距离
        line = line .. string.format("；寻路距离 %d 次（走不到 %d、算不了退回直线 %d），共 %.1f ms、最慢 %.1f ms",
            pathStat.n, pathStat.unreach, pathStat.fail, pathStat.ms, pathStat.max)
        if pathStat.deferred > 0 then line = line .. string.format("；寻路时间限额延后 %d 次", pathStat.deferred) end
        pathStat.n, pathStat.fail, pathStat.unreach, pathStat.ms, pathStat.max, pathStat.deferred = 0, 0, 0, 0, 0, 0
    elseif MS.PATH then
        line = line .. "；寻路距离 0 次"
    end
    if BOX__.stateStat.n > 0 then
        local k = BOX__.stateStat.n
        -- 12-03：分开写——醒着在打的小怪（战斗上限管的就是它）/ 休眠中 / Boss 在打；后面是全部本机主人的原始计数（休眠的身上可能还挂着战斗标签）
        line = line .. string.format("；本机主人此刻（每秒数，平均）：醒着在打的小怪 %.1f（最多 %d）/ 休眠中 %.1f / Boss 在打 %.1f；全部：战斗 %.1f（最多 %d）/ 有目标没进战斗 %.1f / 待机 %.1f%s，其中 Boss %.1f",
            BOX__.stateStat.mobFight / k, BOX__.stateStat.maxMobFight, BOX__.stateStat.dormant / k, BOX__.stateStat.bossFight / k,
            BOX__.stateStat.combat / k, BOX__.stateStat.maxCombat, BOX__.stateStat.target / k, BOX__.stateStat.idle / k,
            BOX__.stateStat.unknown > 0 and string.format(" / 读不到 %.1f", BOX__.stateStat.unknown / k) or "", BOX__.stateStat.boss / k)
    end
    BOX__.stateStat = { n = 0, combat = 0, target = 0, idle = 0, unknown = 0, boss = 0, maxCombat = 0, at = BOX__.stateStat.at,
        mobFight = 0, maxMobFight = 0, dormant = 0, bossFight = 0 }
    if MS.COMBAT_CAP > 0 then
        local nd = 0
        for _, l in pairs(BOX__.locals) do if l.dormant then nd = nd + 1 end end
        local ni = 0
        for _, l in pairs(BOX__.locals) do if l.idleSleep then ni = ni + 1 end end
        line = line .. string.format("；战斗上限 %d 只：休眠 %d 次 / 醒 %d 次 / 够久回待机 %d 次 / 又被游戏跑起来再停 %d 次，此刻休眠 %d 只（其中远处待机停 AI %d 只；这段停 %d 次 / 醒 %d 次）",
            MS.COMBAT_CAP, BOX__.capWin.sleep, BOX__.capWin.wake, BOX__.capWin.free, BOX__.capWin.rehold, nd, ni, BOX__.capWin.isleep, BOX__.capWin.iwake)
        BOX__.capWin = { sleep = 0, wake = 0, rehold = 0, free = 0, isleep = 0, iwake = 0 }
    end
    BOX__.perf = { scan = 0, spawn = 0, spawnN = 0, spawnMax = 0, sample = 0, rep = 0, warm = 0, total = 0 }
    return line
end
-- 12-03 用户（无限局）"开局后每 30 分钟，清空小怪刷怪点的死亡状态，下次再路过可以再次激活"：
-- 各台按同一个开打时刻自己到点调（第 epoch 次），不发消息。只动死了的小怪 / 精英（Boss 和同伴不动、活着的不动）：
-- 回满血、无主、回出生点，代数改成 epoch × REVIVE_GEN —— 路上还没到的旧死讯 / 旧认领代数都比它小，收到也不认；
-- 中途进来的人第一次调时自己这份本来就没死，什么都不改。返回复活了几只
function MS.reviveMobs(epoch)
    epoch = tonumber(epoch)
    if not BOX__.active or not epoch or epoch <= (MS.reviveEpoch or 0) then return 0 end
    MS.reviveEpoch = epoch
    local base, n, e, changed = epoch * MS.REVIVE_GEN, 0, 0, 0
    for _, d in pairs(BOX__.defs) do
        if not d.boss and not d.placeholder and d.dead and d.gen < base then
            d.dead, d.killer, d.rewarded, d.lastHitBy = false, nil, nil, nil
            if d.boss or d.comp then MS.bossVer = (MS.bossVer or 0) + 1 end
            d.frac, d.owner, d.gen, d.st, d.heardAt = MS.FRAC, 0, base, nil, nil
            d.x, d.y, d.z = d.hx or d.x, d.hy or d.y, d.hz or d.z
            d.revive = epoch
            if MS.recForEpoch(d, epoch) then changed = changed + 1 end      -- 12-21 用户"复活换怪"：种子 + 第几次复活 + 编号重新抽（全怪物池）
            n = n + 1
            if d.elite then e = e + 1 end
        end
    end
    log("庞镇生存（小怪复活）：第 %d 次，%d 只刷怪点复活（其中精英 %d，重新抽种类 %d），有人走近再生成", epoch, n, e, changed)
    return n
end
function MS.reset(epoch, mid)
    MS.bossVer = (MS.bossVer or 0) + 1
    MS.stop()
    BOX__.pathCache = {}
    MS.reviveEpoch = 0
    BOX__.seedStr = tostring(epoch or 0) .. ":" .. tostring(mid or 0)      -- 这局大家一样的种子（消息信封也按它们过滤）
    BOX__.active = true
    MS.judge = {}
    if MOBDIV then MOBDIV.src, MOBDIV.box = MS.allyDiv, {} end
    local okN, now = pcall(env.now)
    if okN and now then BOX__.lastSum = now - rand() * MS.SUM_SEC end      -- 各人错开发对账
    return true
end
function MS.onMapLoad()
    BOX__.pathCache = {}
    BOX__.corpses, BOX__.corpseAddr = {}, {}      -- 尸体随旧世界没了
    if BOX__.keepN > 0 then log("庞镇生存（怪物预载）：换了世界，留着的 %d 种随旧世界没了，稳了以后重新留", BOX__.keepN) end
    BOX__.keep, BOX__.keepAddr, BOX__.keepN, BOX__.warmFails = {}, {}, 0, {}      -- 留类的也是；warmOn 不变，世界稳了接着留
    BOX__.warmStat = { n = 0, ms = 0, max = 0, logged = false }
    BOX__.warmAt = -1e9
    BOX__.stash, BOX__.stashAddr, BOX__.stashN = {}, {}, 0      -- 藏着的小怪也是
    if env.bossEngine and env.bossEngine.flushParked then pcall(env.bossEngine.flushParked, true) end      -- 池里的 Boss 也随旧世界没了
    for id, l in pairs(BOX__.locals) do
        if l.addr then BOX__.byAddr[l.addr] = nil end
        BOX__.locals[id] = nil
        if BOX__.defs[id] and BOX__.defs[id].owner == pid() then release(id, "map") end      -- actor 随旧世界没了
    end
    BOX__.lastScan = -1e9
end
function MS.stop()
    MS.judge = {}
    if MOBDIV and MOBDIV.src == MS.allyDiv then MOBDIV.src = nil end
    sweepCorpses(true)
    for _, k in pairs(BOX__.keep) do
        if alive(k.a) and env.engine and env.engine.destroyMob then pcall(env.engine.destroyMob, k.a) end
    end
    BOX__.keep, BOX__.keepAddr, BOX__.keepN, BOX__.warmFails, BOX__.warmOn, BOX__.warmAt = {}, {}, 0, {}, false, -1e9
    BOX__.warmStat = { n = 0, ms = 0, max = 0, logged = false }
    stashSweep(true)
    BOX__.stash, BOX__.stashAddr, BOX__.stashN = {}, {}, 0
    MS.stashed, MS.unstashed, MS.wakeFails = 0, 0, 0
    local n = 0
    for id in pairs(BOX__.locals) do dropLocal(id); n = n + 1 end
    local np = 0
    if env.bossEngine and env.bossEngine.flushParked then
        local okF, k = pcall(env.bossEngine.flushParked)
        np = okF and k or 0
    end
    BOX__.prewarmQ, BOX__.prewarmN, BOX__.prewarmDone, BOX__.prewarmAt = {}, 0, 0, -1e9
    BOX__.spawnWarmTried, BOX__.spawnWarmLeft = {}, 0
    if env.engine and env.engine.releaseClasses then      -- 12-06 留住的小怪蓝图放掉
        local okR, nr = pcall(env.engine.releaseClasses)
        if okR and (nr or 0) > 0 then log("庞镇生存（留住蓝图）：结束，放掉 %d 种小怪蓝图", nr) end
    end
    if BOX__.active and np > 0 then log("庞镇生存（怪物）：结束，实例池里藏着的 Boss 销毁 %d 只", np) end
    if BOX__.active then
        local nn, e, dead, total = tally()
        log("庞镇生存（怪物）：结束，名单 %d 只（活着普通 %d / 精英 %d、死 %d），收掉本机 %d 只", total, nn, e, dead, n)
    end
    BOX__.defs, BOX__.locals, BOX__.byAddr = {}, {}, {}
    MS.defs, MS.locals = BOX__.defs, BOX__.locals
    BOX__.bossNext, BOX__.built = MS.BOSS_BASE, {}
    MS.elapsed = nil
    BOX__.tierTag, MS.tierWaitLogged = "", nil
    BOX__.hitQ, BOX__.ownQ, BOX__.rates, BOX__.syncServed = {}, {}, {}, {}
    BOX__.nameOut, BOX__.nameIn, BOX__.nameN = {}, {}, 0
    BOX__.lastScan, BOX__.lastSample, BOX__.lastSt, BOX__.lastSum, BOX__.lastSyncReq, BOX__.lastResend = -1e9, -1e9, -1e9, -1e9, -1e9, -1e9
    MS.spawned, MS.spawnFails = 0, 0
    BOX__.active = false
end
function MS.isHost() return coord() end
end
