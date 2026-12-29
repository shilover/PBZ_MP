-- PBZ_MP 多人混战 / 2v2 单机原型（2026-11-10，用户定的路线：替身执行层复用 1v1，网络层以后单独做）。
-- 不碰网络：在你身边生成 2–3 个替身，用本地 AI（同观战原型 pbz_spec.lua 的内置对打，绝影连段 + 武器技）打你，
-- 回答两个只有进游戏才知道的问题：①同时驱动 3 个替身的帧率（看日志 [耗时]）②几个替身同时打你时受击 / 格挡会不会乱。
-- 小键盘 / 开 / 关，小键盘 . 换模式（开着时换 = 按新模式重开）。模式：
--   1 围攻 2 人：两个敌人都打你（= 3 人混战里最坏的情况）
--   2 围攻 3 人：三个敌人都打你（= 4 人混战最坏情况）
--   3 混战 3 人：三个敌人，每隔几秒随机换目标（你 / 别的替身）；替身同阵营，互砍本机不判伤害（联机时靠各自机器的判定）
--   4 2v2：一个队友（玩家阵营，打不到你、你也打不到它）+ 两个敌人；队友打敌人、敌人随机打你或队友，这两边本机真扣血
-- 你自己挂锁血（GE_LockHealth，低于 40% 补满），开着时 Esc 菜单打不开，关掉原型就解除；替身也锁血、低于 40% 补满。
--
-- 用法（main.lua）：ST.multi = require("pbz_multi")({ out = out, ST = ST, MATCH = MATCH, G = G, activate = activateOnPuppet, LO = LO,
--   prof = PROF.wrap, specOn = function() ... end, ppOn = function() ... end })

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
return function(ctx)
local BOX__ = {}     -- 装箱：DUEL lastHostPid（拆分大文件：运行中会被重新赋值的状态装在这张表里，各个拆出去的文件共用，docs/SPLIT_FILES.md）
-- ↓ AI 内置对打 / 血条 / 挨打与格挡统计 / 主循环 / ②b 联机替身 搬到 pbz_multi_core.lua（拆分大文件，docs/SPLIT_FILES.md）
local out, ST, MATCH, G, valid, try, rawProp, now, pathOf, short, getP1, getP1PC, FRIEND, FOE, FX_BLUE, FX_ORANGE, T, RULE, factionFor, updatePuppetFactions, hostTakeBuff, onBuffPicked, clearAllBuffFx, updateBuffFx, restoreSpeed, inMatch, myPid, nameOf, isHost, part, hostPid, checkHostChange, enter, MP, MODEX, loc, d2, spawnOne, hideOne, setFaction, relation, turn, bossBarStep, LOCK_Z, NETP, tagDrop = PART("pbz_multi_core", {
    ctx = ctx, BOX__ = BOX__,
})
-- ↓ §386 伤害真实出手者 → 玩家编号 搬到 pbz_multi_hitsrc.lua（拆分大文件，docs/SPLIT_FILES.md）
local hsrcSame, aiPrefixed, aiSpotFromPlan, live, peerMod, netSpawn, netIdle, netDrop, wrap, followPrep, followStep = PART("pbz_multi_hitsrc", {
    ctx = ctx, BOX__ = BOX__, out = out, ST = ST,
    G = G, valid = valid, rawProp = rawProp, now = now,
    pathOf = pathOf, short = short, getP1 = getP1, FRIEND = FRIEND,
    FOE = FOE, RULE = RULE, factionFor = factionFor, clearAllBuffFx = clearAllBuffFx,
    restoreSpeed = restoreSpeed, inMatch = inMatch, myPid = function(...) return myPid(...) end, nameOf = nameOf,
    enter = enter, MP = MP, MODEX = MODEX, loc = loc,
    d2 = d2, spawnOne = spawnOne, hideOne = hideOne, setFaction = setFaction,
    relation = relation, NETP = NETP, tagDrop = tagDrop,
})
-- ↓ §287 PEER 收包排队 / 挑对手 / 驱动 搬到 pbz_multi_peer.lua（拆分大文件，docs/SPLIT_FILES.md）
local lockTargetNow, nfErr, SB__tagDrop = PART("pbz_multi_peer", {
    ctx = ctx, BOX__ = BOX__, out = out, ST = ST,
    G = G, valid = valid, now = now, getP1 = getP1,
    getP1PC = getP1PC, FRIEND = FRIEND, T = T, RULE = RULE,
    factionFor = factionFor, updatePuppetFactions = function(...) return updatePuppetFactions(...) end, hostTakeBuff = hostTakeBuff, inMatch = inMatch,
    myPid = myPid, nameOf = nameOf, isHost = function(...) return isHost(...) end, part = function(...) return part(...) end,
    hostPid = function(...) return hostPid(...) end, checkHostChange = checkHostChange, MP = MP, MODEX = MODEX,
    loc = loc, d2 = d2, turn = turn, bossBarStep = bossBarStep,
    LOCK_Z = LOCK_Z, NETP = NETP, tagDrop = tagDrop, aiPrefixed = aiPrefixed,
    live = live, peerMod = peerMod, netSpawn = netSpawn, netIdle = netIdle,
    netDrop = netDrop, wrap = wrap, followPrep = followPrep, followStep = followStep,
})
tagDrop = SB__tagDrop
if PARTSYNC and PARTSYNC["pbz_multi_hitsrc"] then PARTSYNC["pbz_multi_hitsrc"]("tagDrop", tagDrop) end
-- ↓ ②d 对局规则：单局淘汰 搬到 pbz_multi_elim.lua（拆分大文件，docs/SPLIT_FILES.md）
local ST_NAME, ses, watchingMe, mpUiSync, hasLocalAi, syncAiCmd, notifyMpTag, renameBars, SPEC, specTargets, specStart, specStop, getHpRatio, getLivesLeft, getScoreDiff, eliminationBefore, SB__RULE, SB__factionFor, SB__updatePuppetFactions, SB__inMatch, SB__myPid, SB__nameOf, SB__isHost, SB__part, SB__hostPid = PART("pbz_multi_elim", {
    ctx = ctx, BOX__ = BOX__, out = out, MATCH = MATCH,
    G = G, valid = valid, try = try, rawProp = rawProp,
    now = now, getP1 = getP1, getP1PC = getP1PC, FRIEND = FRIEND,
    FOE = FOE, T = T, RULE = RULE, factionFor = factionFor,
    updatePuppetFactions = updatePuppetFactions, inMatch = inMatch, myPid = myPid, nameOf = nameOf,
    isHost = isHost, part = part, hostPid = hostPid, MP = MP,
    MODEX = MODEX, loc = loc, setFaction = setFaction, NETP = NETP,
    aiPrefixed = aiPrefixed,
})
RULE, factionFor, updatePuppetFactions, inMatch, myPid, nameOf, isHost, part, hostPid = SB__RULE, SB__factionFor, SB__updatePuppetFactions, SB__inMatch, SB__myPid, SB__nameOf, SB__isHost, SB__part, SB__hostPid
if PARTSYNC and PARTSYNC["pbz_multi_core"] then PARTSYNC["pbz_multi_core"]("RULE", RULE); PARTSYNC["pbz_multi_core"]("myPid", myPid); PARTSYNC["pbz_multi_core"]("isHost", isHost) end
if PARTSYNC and PARTSYNC["pbz_multi_hitsrc"] then PARTSYNC["pbz_multi_hitsrc"]("RULE", RULE); PARTSYNC["pbz_multi_hitsrc"]("factionFor", factionFor); PARTSYNC["pbz_multi_hitsrc"]("inMatch", inMatch); PARTSYNC["pbz_multi_hitsrc"]("nameOf", nameOf) end
if PARTSYNC and PARTSYNC["pbz_multi_peer"] then PARTSYNC["pbz_multi_peer"]("RULE", RULE); PARTSYNC["pbz_multi_peer"]("factionFor", factionFor); PARTSYNC["pbz_multi_peer"]("inMatch", inMatch); PARTSYNC["pbz_multi_peer"]("myPid", myPid); PARTSYNC["pbz_multi_peer"]("nameOf", nameOf) end
-- ↓ 排名提示 / §336 倒地关输入与护体 / 改属性 搬到 pbz_multi_rank.lua（拆分大文件，docs/SPLIT_FILES.md）
local downLock, armorSet, restoreAll, calcArenaSpawn, f1Arm, RDY, hostState, SB__hostTakeBuff, SB__onBuffPicked, SB__clearAllBuffFx, SB__updateBuffFx, SB__restoreSpeed, SB__checkHostChange, SB__enter = PART("pbz_multi_rank", {
    ctx = ctx, BOX__ = BOX__, out = out, ST = ST,
    G = G, valid = valid, rawProp = rawProp, now = now,
    getP1 = getP1, getP1PC = getP1PC, FX_BLUE = FX_BLUE, FX_ORANGE = FX_ORANGE,
    T = T, RULE = RULE, updatePuppetFactions = updatePuppetFactions, hostTakeBuff = hostTakeBuff,
    onBuffPicked = onBuffPicked, clearAllBuffFx = clearAllBuffFx, updateBuffFx = updateBuffFx, restoreSpeed = restoreSpeed,
    inMatch = inMatch, myPid = myPid, nameOf = nameOf, isHost = isHost,
    part = part, hostPid = hostPid, checkHostChange = checkHostChange, enter = enter,
    MP = MP, MODEX = MODEX, loc = loc, NETP = NETP,
    aiSpotFromPlan = aiSpotFromPlan, nfErr = nfErr, ST_NAME = ST_NAME, ses = ses,
    watchingMe = watchingMe, mpUiSync = mpUiSync, hasLocalAi = hasLocalAi, syncAiCmd = syncAiCmd,
    notifyMpTag = notifyMpTag, renameBars = renameBars, specStart = specStart, specStop = specStop,
    getHpRatio = getHpRatio,
})
hostTakeBuff, onBuffPicked, clearAllBuffFx, updateBuffFx, restoreSpeed, checkHostChange, enter = SB__hostTakeBuff, SB__onBuffPicked, SB__clearAllBuffFx, SB__updateBuffFx, SB__restoreSpeed, SB__checkHostChange, SB__enter
if PARTSYNC and PARTSYNC["pbz_multi_hitsrc"] then PARTSYNC["pbz_multi_hitsrc"]("clearAllBuffFx", clearAllBuffFx); PARTSYNC["pbz_multi_hitsrc"]("restoreSpeed", restoreSpeed); PARTSYNC["pbz_multi_hitsrc"]("enter", enter) end
if PARTSYNC and PARTSYNC["pbz_multi_peer"] then PARTSYNC["pbz_multi_peer"]("hostTakeBuff", hostTakeBuff); PARTSYNC["pbz_multi_peer"]("checkHostChange", checkHostChange) end
-- ↓ 对局逻辑：死亡包 / 出招过滤 / 时间提示 / 每拍逻辑 / 成员名单 搬到 pbz_multi_match.lua（拆分大文件，docs/SPLIT_FILES.md）
local peerDead, movesCount, hostName = PART("pbz_multi_match", {
    ctx = ctx, BOX__ = BOX__, out = out, ST = ST,
    G = G, valid = valid, rawProp = rawProp, now = now,
    getP1 = getP1, T = T, RULE = RULE, updatePuppetFactions = updatePuppetFactions,
    hostTakeBuff = hostTakeBuff, updateBuffFx = updateBuffFx, restoreSpeed = restoreSpeed, inMatch = inMatch,
    myPid = myPid, nameOf = nameOf, isHost = isHost, part = part,
    hostPid = hostPid, checkHostChange = checkHostChange, enter = enter, MP = MP,
    MODEX = MODEX, loc = loc, d2 = d2, NETP = NETP,
    aiSpotFromPlan = aiSpotFromPlan, lockTargetNow = lockTargetNow, ses = ses, watchingMe = watchingMe,
    hasLocalAi = hasLocalAi, renameBars = renameBars, SPEC = SPEC, specStart = specStart,
    getHpRatio = getHpRatio, getLivesLeft = getLivesLeft, getScoreDiff = getScoreDiff, eliminationBefore = eliminationBefore,
    downLock = downLock, armorSet = armorSet, RDY = RDY,
})
-- ↓ 单人局里挂「接下来玩什么」（MP.NEXT）搬到 pbz_multi_next.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("pbz_multi_next", {
    ctx = ctx, BOX__ = BOX__, out = out, now = now, T = T, RULE = RULE, MP = MP, MODEX = MODEX, RDY = RDY,
    inMatch = inMatch, myPid = myPid, nameOf = nameOf, isHost = isHost, part = part, enter = enter,
    watchingMe = watchingMe, notifyMpTag = notifyMpTag, ST = ST, NETP = NETP, G = G, getP1 = getP1,
})
-- ↓ 传送 / 房间状态行 / 玩法名 / 规则指纹 / 召唤物同步接口 搬到 pbz_multi_room.lua（拆分大文件，docs/SPLIT_FILES.md）
hostState, peerDead, movesCount = PART("pbz_multi_room", {
    ctx = ctx, BOX__ = BOX__, out = out, G = G,
    valid = valid, now = now, pathOf = pathOf, getP1 = getP1,
    FRIEND = FRIEND, FOE = FOE, T = T, RULE = RULE,
    factionFor = factionFor, updatePuppetFactions = updatePuppetFactions, hostTakeBuff = hostTakeBuff, onBuffPicked = onBuffPicked,
    clearAllBuffFx = clearAllBuffFx, updateBuffFx = updateBuffFx, restoreSpeed = restoreSpeed, inMatch = inMatch,
    myPid = myPid, nameOf = nameOf, isHost = isHost, part = part,
    hostPid = hostPid, checkHostChange = checkHostChange, enter = enter, MP = MP,
    MODEX = MODEX, loc = loc, setFaction = setFaction, NETP = NETP,
    hsrcSame = hsrcSame, netIdle = netIdle, ST_NAME = ST_NAME, ses = ses,
    watchingMe = watchingMe, mpUiSync = mpUiSync, notifyMpTag = notifyMpTag, renameBars = renameBars,
    SPEC = SPEC, specTargets = specTargets, specStart = specStart, specStop = specStop,
    downLock = downLock, restoreAll = restoreAll, calcArenaSpawn = calcArenaSpawn, f1Arm = f1Arm,
    RDY = RDY, hostState = hostState, peerDead = peerDead, movesCount = movesCount,
    hostName = hostName,
})
return MP
end


