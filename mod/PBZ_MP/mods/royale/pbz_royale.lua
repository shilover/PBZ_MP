-- pbz_royale.lua —— 「庞镇生存」多人玩法（20 分钟计时（主机为准） / 分散出生 / 刷怪 / PvP / 铃铛只传送）
--
-- Shared native bosses: host AI authority, client replicas, authenticated epoch-scoped v3 messages.
-- Inventory transactions: full instance snapshots, durable write-ahead journal, verified effects and ACKs.
-- Recovery is conservative reconciliation, not atomic native-save transactions across machines.
-- Ambiguous state is retained for explicit review; never compensate or replay a closed receipt.
--   · 铃铛：对局中 DIF 已经否决存档；这里钩 MelodiousBell:RestoreHealth，敲完把血量 / 杀气 / 药瓶次数写回敲之前。
--     传送本身不动（游戏自己的钟）。
--
-- 对外接口（pbz_multi.lua 的玩法扩展 MODEX 调用；mods\royale\init.lua 经 multi 服务 MP.addMode 登记）：
--   ROY.active() / ROY.canStart() / ROY.spawnPlan(pids) / ROY.onFight(tn) / ROY.step(tn) / ROY.onStop(why)
--   ROY.onSelfDeath(killer) / ROY.onChat(rest) / ROY.hudRows(tn) / ROY.panel(items, T_) / ROY.summary()
-- 拆分大文件（docs/SPLIT_FILES.md）：整段原样搬出去的同目录子文件。原位置写 local a, b = PART("子文件名", { 用到的局部变量 })，
-- 子文件形如 return function(P__) … return 段外要用的名字 end，返回值原样交回来。先按本文件所在目录载入，再试 mod 宿主给的 M.require（玩法 mod 用 M.require 载入时），最后 require；载不进来直接报错。
local PART_MOD = ...     -- 玩法 mod 的文件经宿主 M.require 载入时，这里是 M（它的 require 按 mod 自己的目录找）
local PART_DIR = (function()
    local info = debug and debug.getinfo and debug.getinfo(1, "S")
    local s = info and info.source or ""
    return s:sub(1, 1) == "@" and s:sub(2):match("^(.*)[/\\]") or nil
end)()
local function PART(name, P)
    local ok, mk = false, nil
    if PART_DIR then ok, mk = pcall(dofile, PART_DIR .. "/" .. name .. ".lua") end
    if not (ok and type(mk) == "function") and type(PART_MOD) == "table" and type(PART_MOD.require) == "function" then
        local okM, mkM = pcall(PART_MOD.require, name)
        if okM and type(mkM) == "function" then ok, mk = okM, mkM else mk = tostring(mk) .. " / " .. tostring(mkM) end
    end
    if not (ok and type(mk) == "function") then
        local ok2, mk2 = pcall(require, name)
        if ok2 and type(mk2) == "function" then ok, mk = ok2, mk2 elseif not ok then mk = tostring(mk) .. " / " .. tostring(mk2) end
    end
    if not (ok and type(mk) == "function") then error("少了 " .. name .. ".lua 或载入失败：" .. tostring(mk)) end
    return mk(P)
end
return function(ctx, mp)
local BOX__ = {}     -- 装箱：services（拆分大文件：运行中会被重新赋值的状态装在这张表里，各个拆出去的文件共用，docs/SPLIT_FILES.md）
-- ↓ 开局数据：刷怪点 / Boss 池 / 四档难度表接线 搬到 pbz_royale_setup.lua（拆分大文件，docs/SPLIT_FILES.md）
local out, T, now, G, getP1, valid, ensureServices, saveIdentity, DATA, TIERS_DATA, TIER, ROY, RUN_SEC, CHALLENGE_SEC, FINAL_SEC, POLL_SEC, NEAR_R, NEAR_SEC, NEAR_WAKE, COL_ORANGE, COL_WHITE, COL_GREEN, COL_RED, COL_GRAY, myPid, myMap, rule, fmt, safe, findAll, HEAVY, heavyOk, npcList, STREAM, streamDue, idOk, KIT, SAVE, CHEST, TEAMS, spawnAt, readSpawnWire, placeMe, backpack, grantLocal, rel, isHost, hostPid = PART("pbz_royale_setup", {
    ctx = ctx, mp = mp,
})
-- ↓ 难度 / 对局流程 搬到 pbz_royale_diff.lua（拆分大文件，docs/SPLIT_FILES.md）
local haveTiers, participant, playing, livingParticipant, participantIds, memberIds, member, transferEnabled, bellRestore, SAVEBTN, ESCLOAD, kitBegin, spawnerId, dist2, spawnNearSpawn, MOB, spawnChallenge, spawnFinal, isBossActor, pollEnemies, SB__ensureServices, SB__saveIdentity = PART("pbz_royale_diff", {
    ctx = ctx, mp = mp, BOX__ = BOX__, out = out,
    T = T, now = now, G = G, getP1 = getP1,
    valid = valid, ensureServices = ensureServices, saveIdentity = saveIdentity, DATA = DATA,
    TIERS_DATA = TIERS_DATA, TIER = TIER, ROY = ROY, RUN_SEC = RUN_SEC,
    FINAL_SEC = FINAL_SEC, POLL_SEC = POLL_SEC, NEAR_R = NEAR_R, NEAR_SEC = NEAR_SEC,
    NEAR_WAKE = NEAR_WAKE, myPid = myPid, myMap = myMap, rule = rule,
    safe = safe, findAll = findAll, heavyOk = heavyOk, npcList = npcList,
    idOk = idOk, KIT = KIT, SAVE = SAVE, spawnAt = spawnAt,
    backpack = backpack, grantLocal = grantLocal, rel = rel, isHost = isHost,
    hostPid = hostPid,
})
ensureServices, saveIdentity = SB__ensureServices, SB__saveIdentity
if PARTSYNC and PARTSYNC["pbz_royale_setup"] then PARTSYNC["pbz_royale_setup"]("ensureServices", ensureServices); PARTSYNC["pbz_royale_setup"]("saveIdentity", saveIdentity) end
-- ↓ 地图自带怪清理 / 门 / 钟 / 宝箱 搬到 pbz_royale_native.lua（拆分大文件，docs/SPLIT_FILES.md）
local HIDE, pidName, scoreWire, standingsExit, transferTick, transferBusy, ensureRound = PART("pbz_royale_native", {
    ctx = ctx, mp = mp, BOX__ = BOX__, out = out,
    T = T, now = now, G = G, getP1 = getP1,
    valid = valid, ensureServices = ensureServices, DATA = DATA, ROY = ROY,
    myPid = myPid, rule = rule, findAll = findAll, HEAVY = HEAVY,
    heavyOk = heavyOk, npcList = npcList, STREAM = STREAM, streamDue = streamDue,
    idOk = idOk, KIT = KIT, SAVE = SAVE, TEAMS = TEAMS,
    grantLocal = grantLocal, rel = rel, isHost = isHost, participant = participant,
    playing = playing, participantIds = participantIds, transferEnabled = transferEnabled, SAVEBTN = SAVEBTN,
    ESCLOAD = ESCLOAD, dist2 = dist2, MOB = MOB, isBossActor = isBossActor,
})
-- ↓ 聊天协议 / 共同时钟 / 分数复活 搬到 pbz_royale_clock.lua（拆分大文件，docs/SPLIT_FILES.md）
local statusTick, MARK, LEAD, portalFx, PORTAL, portalEnds, portalDropFx, FX_BOUND, BOUND, FOGW, worldStep, worldRestore, bossTaken = PART("pbz_royale_clock", {
    ctx = ctx, mp = mp, BOX__ = BOX__, out = out,
    T = T, now = now, G = G, getP1 = getP1,
    valid = valid, ensureServices = ensureServices, DATA = DATA, TIER = TIER,
    ROY = ROY, COL_ORANGE = COL_ORANGE, COL_RED = COL_RED, myPid = myPid,
    myMap = myMap, rule = rule, fmt = fmt, HEAVY = HEAVY,
    heavyOk = heavyOk, STREAM = STREAM, streamDue = streamDue, KIT = KIT,
    SAVE = SAVE, CHEST = CHEST, TEAMS = TEAMS, readSpawnWire = readSpawnWire,
    placeMe = placeMe, rel = rel, isHost = isHost, hostPid = hostPid,
    haveTiers = haveTiers, participant = participant, playing = playing, participantIds = participantIds,
    member = member, kitBegin = kitBegin, spawnNearSpawn = spawnNearSpawn, spawnChallenge = spawnChallenge,
    spawnFinal = spawnFinal, pidName = pidName, scoreWire = scoreWire, transferBusy = transferBusy,
    ensureRound = ensureRound,
})
-- ↓ 无限时长 / HUD / 面板 搬到 pbz_royale_endless.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("pbz_royale_endless", {
    ctx = ctx, mp = mp, BOX__ = BOX__, out = out,
    T = T, now = now, G = G, getP1 = getP1,
    valid = valid, ensureServices = ensureServices, saveIdentity = saveIdentity, DATA = DATA,
    TIER = TIER, ROY = ROY, COL_ORANGE = COL_ORANGE, COL_WHITE = COL_WHITE,
    COL_GREEN = COL_GREEN, COL_RED = COL_RED, COL_GRAY = COL_GRAY, myPid = myPid,
    myMap = myMap, rule = rule, fmt = fmt, safe = safe,
    HEAVY = HEAVY, KIT = KIT, SAVE = SAVE, CHEST = CHEST,
    TEAMS = TEAMS, isHost = isHost, hostPid = hostPid, participant = participant,
    playing = playing, bellRestore = bellRestore, kitBegin = kitBegin, spawnNearSpawn = spawnNearSpawn,
    MOB = MOB, spawnChallenge = spawnChallenge, pollEnemies = pollEnemies, HIDE = HIDE,
    pidName = pidName, standingsExit = standingsExit, transferTick = transferTick, ensureRound = ensureRound,
    statusTick = statusTick, MARK = MARK, LEAD = LEAD, PORTAL = PORTAL,
    portalEnds = portalEnds, BOUND = BOUND, FOGW = FOGW, worldStep = worldStep,
    worldRestore = worldRestore, bossTaken = bossTaken,
})
-- ↓ 记坐标 / 开发预览 搬到 pbz_royale_dev.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("pbz_royale_dev", {
    ctx = ctx, mp = mp, BOX__ = BOX__, out = out,
    T = T, now = now, G = G, getP1 = getP1,
    valid = valid, DATA = DATA, TIER = TIER, ROY = ROY,
    RUN_SEC = RUN_SEC, CHALLENGE_SEC = CHALLENGE_SEC, FINAL_SEC = FINAL_SEC, myPid = myPid,
    myMap = myMap, rule = rule, fmt = fmt, findAll = findAll,
    heavyOk = heavyOk, idOk = idOk, KIT = KIT, rel = rel,
    hostPid = hostPid, haveTiers = haveTiers, playing = playing, livingParticipant = livingParticipant,
    participantIds = participantIds, memberIds = memberIds, spawnerId = spawnerId, MOB = MOB,
    portalFx = portalFx, PORTAL = PORTAL, portalDropFx = portalDropFx, FX_BOUND = FX_BOUND,
    BOUND = BOUND, FOGW = FOGW,
})
-- ↓ 12-21 倒下留遗物（挑战 / 六十六天）pbz_royale_corpse.lua
PART("pbz_royale_corpse", {
    ctx = ctx, mp = mp, out = out, T = T, now = now, G = G, ROY = ROY, valid = valid,
    myPid = myPid, rule = rule, rel = rel, isHost = isHost, hostPid = hostPid,
    participant = participant, pidName = pidName, KIT = KIT, SAVE = SAVE, COL_ORANGE = COL_ORANGE,
})
return ROY
end
