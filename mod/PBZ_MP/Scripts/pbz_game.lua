-- PBZ_MP 游戏适配层（v0.23.0 从 main.lua 原样搬出来，HANDOVER §59）
-- 这里放"直接调游戏"的代码：找玩家 / 替身、属性集（血量 / 杀气 / 攻击侧属性）、ASC 技能与 GameplayEffect、阵营、
-- 动画蒙太奇、武器组件 / 影之武装、替身生成 / 藏起、地图名、对局锁血。网络、对局流程、UI、面板都留在 main.lua。
-- 思路参考 Phantom Pact（pbz.lua 当适配层、coop.lua 通过 api.game.xxx 调）；它没有 LICENSE，只借结构，没有抄代码。
--
-- 用法（main.lua）：local G = require("pbz_game")({ out = out, ST = ST, NET = NET, MATCH = MATCH, PLACE_DIST = PLACE_DIST })
--   返回表 G 里是下面的函数（原名不变）；G.LO 是武器 / GAS 的几个 LO.xxx（main.lua 再挂回自己的 LO 表）。
--   ST / NET / MATCH 是 main.lua 的状态表，同一张表传进来，读写的字段和搬家前完全一样：缓存（setCache、ascCache、tagFn、
--   brakeSaved、MATCH.healPath / bp …）、替身（createPuppet / removePuppet 设 secondPC / secondPawn / pupWeapon / npcStore）、
--   换装后作废技能缓存（ST.abMapKey、NET.sub）、对局锁血（MATCH.lock）。
-- 每个函数上面一行【适配】注释写它用到的游戏类 / 字段；函数体与 v0.20.0 main.lua 逐字相同（只改了所在文件）。
-- 技能路径表 pbz_abilities.lua 不动，只在 LO.index 里 require。

local UEHelpers = require("UEHelpers")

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
-- ↓ UObject 小工具 / 身份 / 技能激活 / 摆位朝向 / 武器与影之武装 搬到 pbz_game_obj.lua（拆分大文件，docs/SPLIT_FILES.md）
local out, ST, NET, MATCH, PLACE_DIST, LO, abilityField, E, abilitiesOf, dead, full, pathOf, valid, try, rawProp, shortName, short, sameObj, fnameStr, eachArr, getP1PC, getP1, puppet, gstat, now, attrSetOf, attrOf, hpOf, attrAll, setAttr, ascOf, factionComp, factionActors, factionValue, factionName, anyToStr, montageOf, montageByName, montages, playOn, tagNames, TAG_WAYS, tagsOf, SPEC, activeAbilities, cancelMoves, cancelAbilities, yawTo, rootMotionScale, setYaw, placeInFront = PART("pbz_game_obj", {
    UEHelpers = UEHelpers, ctx = ctx,
})
-- ↓ GAS：技能表、给技能、放招 搬到 pbz_game_gas.lua（拆分大文件，docs/SPLIT_FILES.md）
local rotQuat, emitterList = PART("pbz_game_gas", {
    out = out, NET = NET, LO = LO, E = E,
    dead = dead, full = full, pathOf = pathOf, valid = valid,
    rawProp = rawProp, shortName = shortName, sameObj = sameObj, fnameStr = fnameStr,
    eachArr = eachArr, now = now, ascOf = ascOf,
})
-- ↓ 伤害出手者 / 地图名 / 动画 / 锁定 / 状态组件 / 技能列表 搬到 pbz_game_hit.lua（拆分大文件，docs/SPLIT_FILES.md）
local mapName, cutMontage, activeMontage, montageSources, playSeqOn, setLockTarget, yawOf, NO_STEALTH_TAGS, tagReport, GE_CANDIDATES, geLockHealthClass, SB__abilitiesOf = PART("pbz_game_hit", {
    UEHelpers = UEHelpers, ctx = ctx, out = out, NET = NET,
    LO = LO, E = E, abilitiesOf = abilitiesOf, full = full,
    pathOf = pathOf, valid = valid, rawProp = rawProp, shortName = shortName,
    short = short, sameObj = sameObj, fnameStr = fnameStr, eachArr = eachArr,
    puppet = puppet, attrOf = attrOf, ascOf = ascOf, anyToStr = anyToStr,
    rotQuat = rotQuat, emitterList = emitterList,
})
abilitiesOf = SB__abilitiesOf
-- ↓ 对局用：动画实例、补满、背包、锁血 / 替身属性与生成 / Boss 血条 搬到 pbz_game_match.lua（拆分大文件，docs/SPLIT_FILES.md）
local animOf, standUp, HEAL_GES, healClass, refill, lockSelf, unlockSelf, COPY_ATTRS, copyStats, puppetDead, stashAway, removePuppet, bossBarShow, bossBarHide, bossBarOf, bossBarDiag, bossBarSet, bossBarVd, hpBarVirtual, attrModSet, forcedActive, accEquipped, accSlots, geMods, cleanse = PART("pbz_game_match", {
    out = out, ST = ST, MATCH = MATCH, PLACE_DIST = PLACE_DIST,
    LO = LO, E = E, full = full, pathOf = pathOf,
    valid = valid, try = try, rawProp = rawProp, short = short,
    sameObj = sameObj, fnameStr = fnameStr, eachArr = eachArr, getP1PC = getP1PC,
    getP1 = getP1, puppet = puppet, now = now, attrOf = attrOf,
    hpOf = hpOf, attrAll = attrAll, setAttr = setAttr, ascOf = ascOf,
    factionComp = factionComp, factionName = factionName, anyToStr = anyToStr, tagNames = tagNames,
    placeInFront = placeInFront, tagReport = tagReport, geLockHealthClass = geLockHealthClass,
})
-- ↓ 切图传送 / 观战镜头管子 / 蓄力探针 搬到 pbz_game_travel.lua（拆分大文件，docs/SPLIT_FILES.md）
local bossBarShachiShow, isStoryMap, travelTo, airOf, hover, unhide, launch, teleportTo, traceHit, TUBE, floorBelow, montageSection, specInput, inputProbe, HOLDC, holdingInputs, montagePause, inputCompInfo, SB__abilityField = PART("pbz_game_travel", {
    out = out, LO = LO, abilityField = abilityField, E = E,
    full = full, pathOf = pathOf, valid = valid, rawProp = rawProp,
    shortName = shortName, short = short, sameObj = sameObj, fnameStr = fnameStr,
    eachArr = eachArr, getP1PC = getP1PC, gstat = gstat, ascOf = ascOf,
    activeMontage = activeMontage,
})
abilityField = SB__abilityField
-- ↓ CDO 标签探针 / 导出 api / 格挡探针 / 观战头顶名字 搬到 pbz_game_export.lua（拆分大文件，docs/SPLIT_FILES.md）
local api = PART("pbz_game_export", {
    UEHelpers = UEHelpers, out = out, ST = ST, LO = LO,
    abilityField = abilityField, E = E, abilitiesOf = abilitiesOf, full = full,
    pathOf = pathOf, valid = valid, try = try, rawProp = rawProp,
    shortName = shortName, short = short, sameObj = sameObj, fnameStr = fnameStr,
    eachArr = eachArr, getP1PC = getP1PC, getP1 = getP1, puppet = puppet,
    gstat = gstat, now = now, attrSetOf = attrSetOf, attrOf = attrOf,
    hpOf = hpOf, attrAll = attrAll, setAttr = setAttr, ascOf = ascOf,
    factionComp = factionComp, factionActors = factionActors, factionValue = factionValue, factionName = factionName,
    anyToStr = anyToStr, montageOf = montageOf, montageByName = montageByName, montages = montages,
    playOn = playOn, tagNames = tagNames, TAG_WAYS = TAG_WAYS, tagsOf = tagsOf,
    SPEC = SPEC, activeAbilities = activeAbilities, cancelMoves = cancelMoves, cancelAbilities = cancelAbilities,
    yawTo = yawTo, rootMotionScale = rootMotionScale, setYaw = setYaw, placeInFront = placeInFront,
    mapName = mapName, cutMontage = cutMontage, activeMontage = activeMontage, montageSources = montageSources,
    playSeqOn = playSeqOn, setLockTarget = setLockTarget, yawOf = yawOf, NO_STEALTH_TAGS = NO_STEALTH_TAGS,
    tagReport = tagReport, GE_CANDIDATES = GE_CANDIDATES, geLockHealthClass = geLockHealthClass, animOf = animOf,
    standUp = standUp, HEAL_GES = HEAL_GES, healClass = healClass, refill = refill,
    lockSelf = lockSelf, unlockSelf = unlockSelf, COPY_ATTRS = COPY_ATTRS, copyStats = copyStats,
    puppetDead = puppetDead, stashAway = stashAway, removePuppet = removePuppet, bossBarShow = bossBarShow,
    bossBarHide = bossBarHide, bossBarOf = bossBarOf, bossBarDiag = bossBarDiag, bossBarSet = bossBarSet,
    bossBarVd = bossBarVd, hpBarVirtual = hpBarVirtual, attrModSet = attrModSet, forcedActive = forcedActive,
    accEquipped = accEquipped, accSlots = accSlots, geMods = geMods, cleanse = cleanse,
    bossBarShachiShow = bossBarShachiShow, isStoryMap = isStoryMap, travelTo = travelTo, airOf = airOf,
    hover = hover, unhide = unhide, launch = launch, teleportTo = teleportTo,
    traceHit = traceHit, TUBE = TUBE, floorBelow = floorBelow, montageSection = montageSection,
    specInput = specInput, inputProbe = inputProbe, HOLDC = HOLDC, holdingInputs = holdingInputs,
    montagePause = montagePause, inputCompInfo = inputCompInfo,
})
-- 12-08 §520 1a：类 / 资源对象防回收 + 带缓存的加载（LO.keepObj / releaseKept / loadKept …，pbz_game_keep.lua）。
-- 放在最后载入：函数运行时才查 LO（别的段先载入也没关系），api 里导出的是转一手的函数
PART("pbz_game_keep", { out = out, LO = LO, valid = valid, now = now })
-- 12-08 §521 包 2：对象身份 / 扫描 / 地图块数 / 观战镜头 / 无敌效果路径（LO.ident / findAll / levelCount / camCreate … / INV_GE，pbz_game_share.lua）
PART("pbz_game_share", { out = out, LO = LO, valid = valid, try = try, E = E })
-- 12-08 §522 3a：替身池里和引擎打交道的几步（生成 / 复用、藏起、阵营；LO.pupSpawn / pupHide / pupFaction / pupRelation，pbz_game_pool.lua）
PART("pbz_game_pool", { LO = LO, valid = valid, try = try, rawProp = rawProp, getP1 = getP1, copyStats = copyStats,
    cancelMoves = cancelMoves, cutMontage = cutMontage, stashAway = stashAway, factionComp = factionComp })
-- 12-08 §523 包 4：退避重试 / 贴地 / 寻路长度 / 停 AI·叫醒·组件 tick·常驻技能 / 加载中·过场 / 冻住新角色 / 钩子只挂一次
-- （LO.backoff / snapToFloor / pathLen / aiStop / aiWake / compTick / notResident / gameLoading / inCutscene / freezePawn / unfreezePawn / hookOnce，pbz_game_tools.lua）
PART("pbz_game_tools", { LO = LO, valid = valid, rawProp = rawProp, E = E, traceHit = traceHit, UEHelpers = UEHelpers, eachArr = eachArr, getP1 = getP1 })
-- 12-25 摆静态模型 / 放声音 / 黑屏 / 补跳 / 读按键（躲猫猫用，不认识具体玩法；pbz_game_props.lua）
PART("pbz_game_props", { out = out, LO = LO, valid = valid, rawProp = rawProp, getP1 = getP1, getP1PC = getP1PC, E = E })
api.INV_GE = LO.INV_GE
return api
end
