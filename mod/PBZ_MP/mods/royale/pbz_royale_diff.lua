-- pbz_royale_diff.lua —— 从 pbz_royale.lua 原样搬出来的一段：难度 / 对局流程（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp, BOX__, out, T, now, G, getP1 = P__.ctx, P__.mp, P__.BOX__, P__.out, P__.T, P__.now, P__.G, P__.getP1
local valid, ensureServices, saveIdentity, DATA, TIERS_DATA, TIER, ROY, RUN_SEC = P__.valid, P__.ensureServices, P__.saveIdentity, P__.DATA, P__.TIERS_DATA, P__.TIER, P__.ROY, P__.RUN_SEC
local FINAL_SEC, POLL_SEC, NEAR_R, NEAR_SEC, NEAR_WAKE, myPid, myMap, rule = P__.FINAL_SEC, P__.POLL_SEC, P__.NEAR_R, P__.NEAR_SEC, P__.NEAR_WAKE, P__.myPid, P__.myMap, P__.rule
local safe, findAll, heavyOk, npcList, idOk, KIT, SAVE, spawnAt = P__.safe, P__.findAll, P__.heavyOk, P__.npcList, P__.idOk, P__.KIT, P__.SAVE, P__.spawnAt
local backpack, grantLocal, rel, isHost, hostPid = P__.backpack, P__.grantLocal, P__.rel, P__.isHost, P__.hostPid
-- ---------------------------------------------------------------- 难度（12-01 四档，docs/ROYALE_TIERS.md §1）
-- 房主在面板里选（ROY.cfg.tier，默认入阵者），进一局时锁定（ROY.roundTier）；随房主的规则消息 ry|cfg|<转移>|<难度> 每 2 秒下发，
-- 客机记下这一局的（ROY.hostTier，同一局交手中不再改）。不动基础包的对局难度 dif=。
-- 各台按种子算的东西（刷新点挑哪种怪、Boss 下标）都按这局的难度：难度还没收到时 ROY.tier() = nil，怪物同步先不算
ROY.TIER = TIER
function ROY.tier()
    if ROY.roundTier and ROY.roundTierMid == rule().mid then return ROY.roundTier end
    if ROY.hostTier and ROY.hostTierMid == rule().mid then return ROY.hostTier end
    return nil
end
-- 12-01 用户："对局时间可设置 10 分钟 1 档，最多 60 分钟"：房主在对局外选（ROY.cfg.minutes，默认 30，12-03 起），进一局时锁定（ROY.roundMin），
-- 随 ry|cfg 第 4 项下发（客机 ROY.hostMin；旧房主不发 = 20）。湮灭 Boss 在 3/4 处（20 分钟 = 15 分钟），4 个普通 Boss 均匀排在它前面
ROY.RUN_MIN_DEFAULT, ROY.RUN_MIN_STEP, ROY.RUN_MIN_MAX = 30, 10, 60      -- 12-03 用户：默认 20 → 30 分钟
-- 12-03 用户"60 分钟以上增加一个无限时间模式"：分钟数 0 = 无限（面板 60 之后一档，ry|cfg 第 4 项发 0；旧版客机认不出按 30 分钟显示，
-- 收场由房主定，不影响）。无限时：不按时间结算，Boss 固定 3 分钟一跳、第 10 / 20 / … 个是湮灭 Boss（ROY.INF_FINAL_EVERY，12-17 起），
-- 没空位这一跳就不刷；每 30 分钟小怪刷怪点复活（ROY.REVIVE_SEC）
ROY.RUN_MIN_INF = 0
ROY.INF_RUN_SEC = 7 * 24 * 3600      -- 无限局 runSec() 给的"很大的数"（剩余时间 / 时间到这些算术照旧能用，实际不会到）
ROY.INF_FINAL_EVERY = 10      -- 12-17 用户：湮灭 Boss 改成第 10 个（原 11）
ROY.REVIVE_SEC = 1800
function ROY.validMin(m)
    m = tonumber(m)
    if m == ROY.RUN_MIN_INF then return true end
    return m ~= nil and m >= ROY.RUN_MIN_STEP and m <= ROY.RUN_MIN_MAX and m % ROY.RUN_MIN_STEP == 0
end
function ROY.infinite() return ROY.runMin() == ROY.RUN_MIN_INF end
-- 第几个 Boss 是湮灭 Boss：固定时长 = "final" 那一个；无限 = 第 11 / 22 / … 个挑战 Boss（阶段名仍是 challengeN，编号不撞）
function ROY.isFinalStage(stage)
    local st = tostring(stage or ""):match("^([^#]*)")
    if st == "final" then return true end
    if not ROY.infinite() then return false end
    local n = tonumber(st:match("^challenge(%d+)$"))
    return n ~= nil and n % ROY.INF_FINAL_EVERY == 0
end
-- 12-03 用户"切换到合作时，默认给无限时吧"：房主在面板把模式切到合作 → 对局时长改成无限（之后还能再点时长换）；
-- 切回对抗 → 换回切到合作之前的时长（期间手动改过就不动）
function ROY.onCoopSet(on)
    local cfg = ROY.cfg
    if not cfg then return end
    if on then
        if cfg.minutes ~= ROY.RUN_MIN_INF then ROY.preCoopMin = cfg.minutes end
        cfg.minutes, ROY.tl = ROY.RUN_MIN_INF, ROY.INF_RUN_SEC
        out("庞镇生存（时长）：切到合作，对局时长默认改成无限（原来 %s）", ROY.lengthText(ROY.preCoopMin or ROY.RUN_MIN_DEFAULT))
    elseif ROY.preCoopMin and cfg.minutes == ROY.RUN_MIN_INF then
        local m = ROY.preCoopMin
        cfg.minutes, ROY.tl = m, m * 60
        out("庞镇生存（时长）：切回对抗，对局时长换回 %s", ROY.lengthText(m))
    end
    ROY.preCoopMin = (on and ROY.preCoopMin) or nil
    if mp.tagRefresh then mp.tagRefresh() end      -- 12-06 房间标签带合作 / 对抗、时长
end
function ROY.lengthText(m, en)
    m = m == nil and ROY.runMin() or m
    if m == ROY.RUN_MIN_INF then return en and "ENDLESS" or "无限" end
    return string.format(en and "%d MIN" or "%d 分钟", m)
end
-- 12-11 挑战模式（第 5 档）：对局时长固定无限（面板不能改）；存档用单独的一次性槽（pbz_royale_save.lua S.CHALLENGE）
function ROY.isChallenge(n)
    if not (TIER and TIER.isChallenge) then return false end
    return TIER.isChallenge(n or ROY.tierShown())
end
-- 12-21 六十六天照挑战的规则（TIER.chalRules）：时长 / 密度 / 刷怪点 / 掉落方式固定；模式固定对抗（挑战合作）
function ROY.chalRules(n)
    if not (TIER and TIER.chalRules) then return ROY.isChallenge(n) end
    return TIER.chalRules(n or ROY.tierShown())
end
-- 这一档固定的模式：true 合作（挑战）/ false 对抗（六十六天）/ nil 房主选
function ROY.fixedCoop(n)
    if ROY.isChallenge(n) then return true end
    if ROY.chalRules(n) then return false end
    return nil
end
function ROY.runMin()
    if ROY.chalRules() then return ROY.RUN_MIN_INF end
    if isHost() then
        -- 12-02 用户"设置里的时间切换无效"：对局结束后 rule().mid 还是上一局的号，以前对局外也一直返回上一局锁的时长，
        -- 面板点了 cfg 在变、显示始终是旧值。锁定值只在对局进行中用，对局外按房主选的
        local idle = (rule().st or "idle") == "idle" and not ROY.active()
        if not idle and ROY.roundMin and ROY.roundMinMid == rule().mid then return ROY.roundMin end
        return ROY.validMin(ROY.cfg.minutes) and ROY.cfg.minutes or ROY.RUN_MIN_DEFAULT
    end
    return ROY.validMin(ROY.hostMin) and ROY.hostMin or ROY.RUN_MIN_DEFAULT
end
-- 12-03 用户"密度可调整么 / 再加个 5 米档"：小怪刷新点多近算同一个（米），房主在玩法设置里选 5 / 10 / 15 / 20，默认 15；
-- 进一局时锁定（ROY.roundSpot），随 ry|cfg 第 5 项下发（客机 ROY.hostSpot；旧房主不发 = 15）。各台按它算这局的刷新点（mobsync build），
-- 所以必须大家一样——只能房主定
-- 12-03 再加："不限制"档（0 = 只合并重叠记了两遍的点，3 米内），默认改 10 米
ROY.SPOT_OPTS, ROY.SPOT_DEFAULT = { 0, 5, 10, 15, 20 }, 10
function ROY.spotText(v, en)
    v = v == nil and ROY.spotM() or v
    if v == 0 then return en and "NO LIMIT" or "不限制" end
    return string.format(en and "ONE PER %d M" or "%d 米内只刷一只", v)
end
-- 12-03 用户"每个点刷几成：加吧，10–100，默认 100"：每个刷新点这局有怪的概率（按这局种子掷，各台一样），普通 / 精英都按它；
-- 和小怪密度一样房主定、进局锁定，随 ry|cfg 第 6 项下发（旧房主不发 = 100）
ROY.CHANCE_OPTS, ROY.CHANCE_DEFAULT = { 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }, 100
function ROY.validChance(v)
    v = tonumber(v)
    for _, o in ipairs(ROY.CHANCE_OPTS) do if v == o then return true end end
    return false
end
-- 12-11 用户"挑战模式人数 / 模式 / 密度 / 刷怪点都不可改"：挑战一律默认密度 / 100%（各台按房主下发的难度算，种子一致）
function ROY.chanceP()
    if ROY.chalRules() then return ROY.CHANCE_DEFAULT end
    if isHost() then
        local idle = (rule().st or "idle") == "idle" and not ROY.active()
        if not idle and ROY.roundChance and ROY.roundChanceMid == rule().mid then return ROY.roundChance end
        return ROY.validChance(ROY.cfg.chance) and ROY.cfg.chance or ROY.CHANCE_DEFAULT
    end
    return ROY.validChance(ROY.hostChance) and ROY.hostChance or ROY.CHANCE_DEFAULT
end
function ROY.validSpot(v)
    v = tonumber(v)
    for _, o in ipairs(ROY.SPOT_OPTS) do if v == o then return true end end
    return false
end
function ROY.spotM()
    if ROY.chalRules() then return ROY.SPOT_DEFAULT end
    if isHost() then
        local idle = (rule().st or "idle") == "idle" and not ROY.active()
        if not idle and ROY.roundSpot and ROY.roundSpotMid == rule().mid then return ROY.roundSpot end
        return ROY.validSpot(ROY.cfg.spot) and ROY.cfg.spot or ROY.SPOT_DEFAULT
    end
    return ROY.validSpot(ROY.hostSpot) and ROY.hostSpot or ROY.SPOT_DEFAULT
end
function ROY.runSec()
    local m = ROY.runMin()
    if m == ROY.RUN_MIN_INF then return ROY.INF_RUN_SEC end
    return m * 60
end
-- 12-01 用户"固定 3 分钟一个"：湮灭 Boss 在 3/4 处往下取整到 3 分钟（20 → 15、10 → 6、30 → 21、60 → 45 分钟）
function ROY.finalSec()
    local f = math.floor(ROY.runSec() * FINAL_SEC / RUN_SEC / ROY.WAVE_SEC) * ROY.WAVE_SEC
    return math.max(ROY.WAVE_SEC, f)
end
function ROY.waveSec() return ROY.WAVE_SEC end
-- 12-01 怪物互殴掉血（房主定，随 ry|cfg 下发；还没收到按默认开）。开：怪打怪扣血，玩家补最后一击拿奖励，怪打死的没人拿
-- 12-01 用户："默认开，66 天强制关"：六十六天一律关（怪本来就全同阵营），面板不能切
function ROY.mobFightForced()
    if TIER and TIER.like66 then return TIER.like66(ROY.tierShown()) end      -- 12-11 挑战模式同六十六天
    return TIER ~= nil and TIER.SIXTYSIX ~= nil and ROY.tierShown() == TIER.SIXTYSIX
end
function ROY.mobFight()
    if ROY.mobFightForced() then return false end
    if isHost() then
        if ROY.hostMobFight ~= nil and ROY.hostMobFightMid == rule().mid and ROY.active() then return ROY.hostMobFight end      -- 12-23 接任的房主：这局照旧房主定的
        return ROY.cfg.mobFight ~= false
    end
    if ROY.hostMobFight ~= nil then return ROY.hostMobFight end
    return true
end
-- 显示用：房主 = 面板里选的；客机 = 收到的
function ROY.tierShown()
    if isHost() then return (ROY.active() and ROY.tier()) or ROY.cfg.tier end
    return ROY.tier() or ROY.hostTierShow
end
function ROY.tierName(n, en)
    n = n or ROY.tierShown()
    if not n then return en and "?" or "等房主" end
    return TIER and TIER.name(n, en) or tostring(n)
end
-- 这局的名单：有难度数据就按档取（六十六天 = 逆天者的小怪、三档全部 Boss）；数据表读不到退回旧名单
local function haveTiers() return TIER ~= nil and TIERS_DATA ~= nil end
function ROY.mobList()
    if not haveTiers() then return DATA.MOBS or {} end
    local n = ROY.tier()
    return n and TIER.mobs(n) or {}
end
function ROY.bossList()
    if not haveTiers() then
        local o = {}
        for _, b in ipairs(DATA.BOSSES or {}) do if not (TIER and TIER.BOSS_REMOVE and TIER.BOSS_REMOVE[b.id]) then o[#o + 1] = b end end
        return o
    end
    local n = ROY.tier()
    return n and TIER.bosses(n) or {}
end
-- 原版怪物等级（一到三档按本档区间；六十六天 25→50）；没数据 nil（走 MOB.mult 的模组加强）
function ROY.mobLevel(sec)
    if not haveTiers() then return nil end
    local n = ROY.tier()
    if n and TIER.isChallenge and TIER.isChallenge(n) and ROY.chalLevel and #(ROY.chalDrops or {}) > 0 then return ROY.chalLevel(n, sec) end      -- 12-11 挑战：倒下扣等级
    return n and TIER.level(n, sec) or nil
end
-- 12-01 用户"玩家面板右侧最下面显示当前世界等级"：= 这一刻新刷出来的怪 / Boss 会用的等级（时间 = 和怪物同步同一个 fightSeenAt）
function ROY.worldLevel(tn)
    if not ROY.fightSeenAt then return nil end
    return ROY.mobLevel((tn or now()) - ROY.fightSeenAt)
end
-- 12-01 用户"地图标记的 Boss 等级会随世界等级增加，而不是它实际的等级"：Boss 等级按它的刷新时刻定死
-- （第 N 个挑战 Boss = 第 N 个波次时刻、湮灭 Boss = 通关时刻，各台算出来一样），什么时候有人走近生成都是这个等级。
-- stage 可以带同伴后缀（final#2）；near / 没有原版等级数据 = nil
function ROY.bossStageLevel(stage)
    local st = tostring(stage or ""):match("^([^#]*)")
    local sec
    if st == "final" then sec = ROY.finalSec()
    else
        local n = tonumber(st:match("^challenge(%d+)$"))
        if n and ROY.infinite() then      -- 12-03 无限：第 N 个不一定在 N × 3 分钟刷（没空位会跳过），按本机第一次看到它的时刻定
            local seen = ROY.INF and ROY.INF.seen and ROY.INF.seen[n]
            sec = seen and ROY.startAt and math.max(0, seen - ROY.startAt) or nil
        elseif n then sec = ROY.waveTimes(0)[n] or n * ROY.waveSec() end
    end
    return sec and ROY.mobLevel(sec) or nil
end
-- 12-15 用户"固定掉落和全随机掉落可以切换，默认都为固定掉落，快捷入口进的也是固定掉落"：
--   固定掉落 = 一到三档原来那套（Boss 只掉自己的兵器、精英 / 宝箱抽本档随机库、材料只掉本档）；
--   全随机 = 六十六天 / 挑战以前用的旧随机掉落表（tierRule 返回 nil）。
--   房主定，进局锁定（ROY.roundLoot），随 ry|lt|<0/1> 每 2 秒下发（旧版不认这条、照旧按难度）；挑战模式（排行榜）固定成固定掉落
ROY.LOOT_RANDOM_DEFAULT = false
function ROY.lootRandom()
    if ROY.chalRules() then return false end      -- 12-21 六十六天也只有固定掉落
    if isHost() then
        local idle = (rule().st or "idle") == "idle" and not ROY.active()
        if not idle and ROY.roundLoot ~= nil and ROY.roundLootMid == rule().mid then return ROY.roundLoot end
        if ROY.cfg.lootRandom == nil then return ROY.LOOT_RANDOM_DEFAULT end
        return ROY.cfg.lootRandom == true
    end
    if ROY.hostLoot == nil then return ROY.LOOT_RANDOM_DEFAULT end
    return ROY.hostLoot == true
end
-- 12-24 挑战的难度（TIER.EASE，1 = 正常）：房主对局外选（ROY.cfg.ease），进局锁定（ROY.roundEase），随 ry|hd|<1-4> 每 2 秒下发。
--   先看锁定的 / 收到的再看是不是房主：直接退出房间交成绩那一刻已经认不出自己是房主了，不能掉回"正常"
function ROY.ease()
    if not (TIER and TIER.EASE and ROY.isChallenge()) then return 1 end
    if ROY.roundEase and ROY.roundEaseMid == rule().mid then return ROY.roundEase end
    if ROY.hostEase and ROY.hostEaseMid == rule().mid then return ROY.hostEase end
    return isHost() and TIER.easeOk(ROY.cfg.ease) or 1
end
function ROY.easeWire()      -- 带序号：可靠通道把一字不差的消息当重复丢掉，迟进的人补要设置时就收不到了
    ROY.easeSerial = (ROY.easeSerial or 0) + 1
    return "ry|hd|" .. ROY.ease() .. "|" .. ROY.easeSerial
end
function ROY.easeMul()      -- 怪物血量乘多少；正常 = nil（什么都不动）
    local e = ROY.ease()
    return e > 1 and TIER.EASE[e][1] / 100 or nil
end
function ROY.setEase(i)
    ROY.cfg.ease = TIER.easeOk(i)
    out("庞镇生存（挑战难度）：房主改成 %s", TIER.easeName(ROY.cfg.ease))
    if mp.tagRefresh then mp.tagRefresh() end
end
function ROY.lootText(rnd, en)
    if rnd == nil then rnd = ROY.lootRandom() end
    if rnd then return en and "FULLY RANDOM" or "全随机掉落" end
    return en and "FIXED" or "固定掉落"
end
-- 掉落规则（局内背包 KIT 的 tierRule）：固定掉落 { n, pool, mats, bossDrop }；全随机 / 没数据 nil = 旧随机表
--   六十六天 / 挑战选固定掉落时精英 / 宝箱用三档合起来的库、材料也三档都掉（12-17）；Boss 掉自己的兵器不分档
function ROY.tierRule()
    if not haveTiers() then return nil end
    if ROY.lootRandom() then return nil end
    local n = ROY.tier()
    if not n then return nil end
    local pool, matsByTier
    local chal = ROY.chalRules(n) or nil      -- 12-21：挑战 / 六十六天（榕树之心几率不同）
    if not TIER.native(n) then
        local k = TIER.listTier and TIER.listTier(n)
        if not (k and TIER.native(k)) then return nil end
        n = k
        pool = ROY.allTierPool()      -- 12-17 用户：六十六天 / 挑战的固定掉落用三档合起来的库，确保都拿得到
        matsByTier = { TIER.mats(1) or {}, TIER.mats(2) or {}, TIER.mats(3) or {} }      -- 12-17 用户：材料也三档都掉（数量按各自那档）
    end
    return { n = n, pool = pool or TIER.pool(n) or {}, mats = TIER.mats(n) or {}, matsByTier = matsByTier, chal = chal,
             bossDrop = function(id) return TIER.bossDrop(n, id) end,
             eliteDrop = function(id) return TIER.eliteDrop(n, id) end }
end
-- 三档随机库合起来（去重，按档顺序）
function ROY.allTierPool()
    if ROY._allPool then return ROY._allPool end
    local all, seen = {}, {}
    for t = 1, 3 do
        for kind, ids in pairs(TIER.pool(t) or {}) do
            all[kind] = all[kind] or {}
            seen[kind] = seen[kind] or {}
            for _, id in ipairs(ids) do
                if not seen[kind][id] then seen[kind][id] = true; all[kind][#all[kind] + 1] = id end
            end
        end
    end
    ROY._allPool = all
    return all
end
-- 房主：这一局锁定难度（新一局 / 换了房主还没锁）
function ROY.lockTier(why)
    if not isHost() then return end
    if not (ROY.roundMin and ROY.roundMinMid == rule().mid) then      -- 12-01 对局时长：换了房主接着用这局收到的
        local m = (ROY.hostMin and ROY.hostMinMid == rule().mid and ROY.validMin(ROY.hostMin)) and ROY.hostMin
                  or (ROY.validMin(ROY.cfg.minutes) and ROY.cfg.minutes) or ROY.RUN_MIN_DEFAULT
        if ROY.chalRules(ROY.tier() or ROY.cfg.tier) then m = ROY.RUN_MIN_INF end      -- 12-11 挑战 / 12-21 六十六天：固定无限
        ROY.roundMin, ROY.roundMinMid = m, rule().mid
        ROY.tl = m == ROY.RUN_MIN_INF and ROY.INF_RUN_SEC or m * 60
        out("庞镇生存（时长）：这一局 %s（%s）", ROY.lengthText(m), tostring(why))
    end
    if not (ROY.roundSpot and ROY.roundSpotMid == rule().mid) then      -- 12-03 小怪密度
        local v = (ROY.hostSpot and ROY.hostSpotMid == rule().mid and ROY.validSpot(ROY.hostSpot)) and ROY.hostSpot
                  or (ROY.validSpot(ROY.cfg.spot) and ROY.cfg.spot) or ROY.SPOT_DEFAULT
        ROY.roundSpot, ROY.roundSpotMid = v, rule().mid
        out("庞镇生存（小怪密度）：这一局刷新点 %s（%s）", ROY.spotText(v), tostring(why))
    end
    if not (ROY.roundChance and ROY.roundChanceMid == rule().mid) then      -- 12-03 每个点刷几成
        local v = (ROY.hostChance and ROY.hostChanceMid == rule().mid and ROY.validChance(ROY.hostChance)) and ROY.hostChance
                  or (ROY.validChance(ROY.cfg.chance) and ROY.cfg.chance) or ROY.CHANCE_DEFAULT
        ROY.roundChance, ROY.roundChanceMid = v, rule().mid
        out("庞镇生存（刷怪几成）：这一局每个刷新点 %d%% 有怪（%s）", v, tostring(why))
    end
    if not (ROY.roundLoot ~= nil and ROY.roundLootMid == rule().mid) then      -- 12-15 掉落方式
        local v
        if ROY.hostLoot ~= nil and ROY.hostLootMid == rule().mid then v = ROY.hostLoot
        elseif ROY.cfg.lootRandom ~= nil then v = ROY.cfg.lootRandom == true
        else v = ROY.LOOT_RANDOM_DEFAULT end
        ROY.roundLoot, ROY.roundLootMid = v, rule().mid
        out("庞镇生存（掉落方式）：这一局 %s（%s）", ROY.lootText(v), tostring(why))
    end
    if not (ROY.roundEase and ROY.roundEaseMid == rule().mid) and TIER and TIER.EASE then      -- 12-24 挑战难度：接任的房主照用这局收到的
        local v = ROY.hostEase and ROY.hostEaseMid == rule().mid and ROY.hostEase or TIER.easeOk(ROY.cfg.ease)
        ROY.roundEase, ROY.roundEaseMid = v, rule().mid
        if ROY.isChallenge(ROY.tier() or ROY.cfg.tier) then out("庞镇生存（挑战难度）：这一局 %s，怪物血量 %d%%（%s）", TIER.easeName(v), TIER.EASE[v][1], tostring(why)) end
    end
    if ROY.tier() then return end
    ROY.roundTier, ROY.roundTierMid = ROY.cfg.tier or (TIER and TIER.DEFAULT) or 1, rule().mid
    out("庞镇生存（难度）：这一局 %s（%s）%s", ROY.tierName(ROY.roundTier), tostring(why), TIER and ("，" .. TIER.summary(ROY.roundTier)) or "")
end
-- 客机：收到房主的难度
function ROY.onTierCfg(n)
    if not (TIER and TIER.valid(n)) then return false end
    ROY.hostTierShow = n
    if ROY.hostTierMid == rule().mid and ROY.hostTier and ROY.hostTier ~= n and rule().st == "fight" then
        if not ROY.tierFlipLogged then ROY.tierFlipLogged = true; out("!! 庞镇生存（难度）：交手中房主发来的难度变了（%s → %s），这局不改", ROY.hostTier, n) end
        return false
    end
    if ROY.hostTier ~= n or ROY.hostTierMid ~= rule().mid then
        out("庞镇生存（难度）：房主定的难度 %s（局 %s）%s", ROY.tierName(n), tostring(rule().mid), TIER and ("，" .. TIER.summary(n)) or "")
    end
    ROY.hostTier, ROY.hostTierMid = n, rule().mid
    return true
end
local function participant(pid)
    if mp.isParticipant then return mp.isParticipant(pid) == true end
    return rule().parts and rule().parts[pid] == true
end
local function playing()
    return participant(myPid()) and not (mp.watchOnly and mp.watchOnly(myPid()))
end
-- 12-01 用户："卡地形了，可以给我一个按键传送到最近的铃铛"：小键盘 9 / 面板按钮。只在庞镇主图、对局中、自己活着时能用，冷却 ROY.UNSTUCK_CD 秒
ROY.UNSTUCK_CD = 30.0
-- 12-01 用户："脱困按钮也加一个判断，控制器如果丢失了，也加回来"：交手中、自己活着、不在新角色冻住时，
-- 把可能卡住的操作都恢复一遍（都是重复做没副作用的）：输入模式回 GameOnly + 清按键、移动 / 视角输入不再忽略、
-- 多人模块残留的观战（藏人 + 摘出招输入）退掉、移动模式是 None 就改回走路、人被藏了就放出来。不看冷却、不管能不能传送
function ROY.fixControl(why)
    if rule().st ~= "fight" or not playing() or ROY.isOut or ROY.dead or ROY.frozen then return nil end
    if tonumber(rule().my) ~= 0 then return nil end
    if mp.specStop then pcall(mp.specStop, "脱困恢复操作") end
    -- 12-08 §523 基础包有通用的"恢复操作"（CTRLFIX.restore，对决 / 多人房也能用）就用它，清残留关输入记号这步插在原来的位置；老基础包没有 = 下面照旧
    if mp.fixControl then
        local done = mp.fixControl({ mid = function(done)
            if rule().downLocked then rule().downLocked = nil; done[#done + 1] = "清掉残留的关输入记号" end
        end })
        out("庞镇生存（脱困）：%s，恢复操作：%s", tostring(why or "-"), #done > 0 and table.concat(done, "、") or "无")
        return done
    end
    local done = {}
    if G.gameInputBlock then
        local okI, r, err = pcall(G.gameInputBlock, false)
        done[#done + 1] = (okI and r) and "输入模式" or ("!! 输入模式 " .. tostring(okI and err or r))
    end
    if rule().downLocked then rule().downLocked = nil; done[#done + 1] = "清掉残留的关输入记号" end
    local pc = G.getP1PC and G.getP1PC() or nil
    if pc and valid(pc) then
        pcall(function() pc:ResetIgnoreMoveInput() end)
        pcall(function() pc:ResetIgnoreLookInput() end)
        done[#done + 1] = "移动 / 视角输入"
    end
    local p1 = getP1()
    if p1 and valid(p1) then
        local mode
        pcall(function() mode = p1.CharacterMovement.MovementMode end)
        if tonumber(mode) == 0 then
            pcall(function() p1.CharacterMovement:SetMovementMode(1, 0) end)
            done[#done + 1] = "移动模式 None → 走路"
        end
        local hidden
        pcall(function() hidden = p1.bHidden end)
        if hidden == true then
            pcall(function() p1:SetActorHiddenInGame(false) end)
            done[#done + 1] = "角色被藏 → 显示"
        end
    end
    out("庞镇生存（脱困）：%s，恢复操作：%s", tostring(why or "-"), #done > 0 and table.concat(done, "、") or "无")
    return done
end
function ROY.unstuck(why)
    local function say(a, b) if ctx.notice then ctx.notice(a, b or "", 2.5) end end
    local st = rule().st
    if not (ROY.active() and (st == "cd" or st == "fight")) or not playing() then say(T("脱困：未处于庞镇对局", "UNSTUCK: NOT IN A ROYALE MATCH")); return false end
    if ROY.isOut or ROY.dead then say(T("脱困：倒下或弃权后不可用", "UNSTUCK: NOT WHILE DOWN / OUT")); return false end
    local fixed = ROY.fixControl(why)      -- 先恢复操作（冷却中 / 传送不了也做）
    local function sayFix(a) say(a, T("已恢复操作", "CONTROLS RESTORED")) end
    if SAVE and ROY.SAVE_REQUIRED and not SAVE.inRoyale() then say(T("脱困：尚未进入庞镇存档", "UNSTUCK: NOT ON THE ROYALE SAVE")); return false end
    if myMap() ~= DATA.WORLD then
        if fixed then sayFix(T("脱困：不在庞镇主图，未传送", "UNSTUCK: NOT IN PANGZHEN, NO TELEPORT")) else say(T("脱困：不在庞镇主图", "UNSTUCK: NOT IN PANGZHEN")) end
        return fixed ~= nil
    end
    local tn = now()
    if ROY.unstuckAt and tn - ROY.unstuckAt < ROY.UNSTUCK_CD then
        local msg = string.format(T("脱困：%d 秒后可再次传送", "UNSTUCK: TELEPORT READY IN %d S"), math.ceil(ROY.UNSTUCK_CD - (tn - ROY.unstuckAt)))
        if fixed then sayFix(msg) else say(msg) end
        return false
    end
    local p1 = getP1()
    if not (p1 and valid(p1)) or not mp.placeSelf then return false end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    if not l then return false end
    local best, bd
    for i = 1, #DATA.SPAWNS do
        local sp = spawnAt(i)
        local dx, dy, dz = sp.X - l.X, sp.Y - l.Y, sp.Z - l.Z
        local d = dx * dx + dy * dy + dz * dz
        if not bd or d < bd then best, bd = sp, d end
    end
    if not best then return false end
    if ROY.frozen then ROY.unfreeze("脱困") end
    local ok, placed = pcall(mp.placeSelf, best.X, best.Y, best.Z + 80.0, best.yaw or 0.0, best.X, best.Y, best.Z + 200.0)
    if not ok or placed == false then
        out("!! 庞镇生存（脱困）：摆到「%s」失败：%s", best.name or "?", tostring(placed))
        say(T("脱困失败", "UNSTUCK FAILED"))
        return false
    end
    ROY.unstuckAt = tn
    out("庞镇生存（脱困）：%s，从 (%.0f, %.0f, %.0f) 传到最近的铃铛「%s」（%.0f 米）", tostring(why), l.X, l.Y, l.Z, best.name or "?", math.sqrt(bd) / 100)
    say(T("脱困", "UNSTUCK"), string.format(fixed and T("已传送至最近的铃铛：%s · 操作已恢复", "TO NEAREST BELL: %s · CONTROLS RESTORED")
        or T("已传送至最近的铃铛：%s", "TO NEAREST BELL: %s"), ROY.dispName(best.name) or "?"))
    return true
end
local function livingParticipant(pid)
    return participant(pid) and not ROY.outPids[pid] and not (pid == myPid() and ROY.isOut)
end
local function participantIds()
    local pids = {}
    for pid in pairs(rule().parts or {}) do pids[#pids + 1] = pid end
    table.sort(pids)
    return pids
end
local function memberIds()
    local found, pids = {}, {}
    for _, row in ipairs(mp.roster and mp.roster() or {}) do
        local pid = tonumber(row.pid)
        if pid and pid % 1 == 0 and pid >= 1 and pid <= 64 then found[pid] = true end
    end
    for _, pid in ipairs({ myPid(), hostPid() }) do
        if pid >= 1 and pid <= 64 then found[pid] = true end
    end
    for pid in pairs(found) do pids[#pids + 1] = pid end
    table.sort(pids)
    return pids
end
local function member(pid)
    for _, id in ipairs(memberIds()) do if id == pid then return true end end
    return false
end
saveIdentity = function()
    local value
    if ctx.royaleSaveIdentity then value = ctx.royaleSaveIdentity()
    else value = (mp.session and mp.session() or {}).localstore end
    if type(value) ~= "string" or #value < 1 or #value > 128 or not value:match("^[A-Za-z0-9_:%.%-]+$") then return nil end
    return value
end
local function transferEnabled()
    -- 局内背包版：PvP 只缴获局内背包（ry|k），不动真背包；真实转移的代码留着，ROY.cfg.transfer 默认关
    return ROY.cfg.transfer and (isHost() or ROY.configMid == rule().mid)
end

ensureServices = function()
    if BOX__.services then return BOX__.services end
    local ok, result = pcall(function()
        local engine = ctx.royaleEngine
        if not engine then
            -- 游戏适配层只给通用的原生接口包（G.nativeEnv）；庞镇自己的引擎适配在本 mod 的 pbz_royale_engine.lua
            assert(G.nativeEnv, "game adapter nativeEnv is missing")
            engine = require("pbz_royale_engine")(G.nativeEnv({ pidOf = mp.pidOf, resolvePid = mp.actorOf,
                participant = livingParticipant, participants = participantIds, log = out, profNote = mp.profNote,
                veiled = function(pid) return ROY.veiled ~= nil and ROY.veiled(pid) end,      -- 12-22 复活保护：Boss 选目标跳过
                world = mp.world }))      -- 12-08 §521 2b 动过什么的登记用基础包那份（老基础包没有 = nil，引擎自己建）
        end
        local path = ctx.royaleJournalPath or (ctx.mpFile and (ctx.mpFile .. ".royale-journal"))
        assert(path or ctx.royaleJournal, "royale journal path is missing")
        local journal = ctx.royaleJournal or require("pbz_royale_journal")({ path = path, storage = ctx.royaleStorage })
        local s = { engine = engine, journal = journal }
        s.transfer = require("pbz_royale_transfer")({
            inventory = engine.inventory(), journal = journal, pid = myPid, hostPid = hostPid,
            participant = participant, enabled = transferEnabled, now = now,
            saveIdentity = saveIdentity,
            send = function(op, data) return rel("ry|" .. op .. "|" .. data) end, log = out,
        })
        -- 局内背包版：Boss 不读原生战利品、不往真背包发奖（grant 直接算完成），最后一击的人在 onLoot 里按局内规则掉
        local bossEngine = engine.boss
        if ROY.KIT_LOOT then
            bossEngine = setmetatable({ loot = function() return { items = {}, dust = 0 } end }, { __index = engine.boss })
        end
        s.boss = require("pbz_royale_boss")({
            engine = bossEngine, pid = myPid, hostPid = hostPid, participant = participant,
            position = mp.position,
            worldReady = function() return myMap() == DATA.WORLD and valid(getP1()) end,
            participants = participantIds, member = member, members = memberIds,
            send = function(op, data) return rel("ry|" .. op .. "|" .. data) end,
            extraLoot = function(eid, rec, stage)
                return ROY.extraBossLoot and ROY.extraBossLoot(eid, rec, stage) or { items = {}, dust = 0 }
            end,
            grant = function(gid, recipient, manifest)
                if ROY.KIT_LOOT then return true end
                return s.transfer.grant(gid, recipient, manifest)
            end,
            onLoot = function(eid, recipient, rec, stage, gid)
                if ROY.onBossLoot then return ROY.onBossLoot(eid, recipient, rec, stage, gid) end
            end,
            onFinal = function() end,      -- 11-30：击败关底 Boss 不再离场（分数在 onBossLoot 里报）
        })
        s.mobs = ROY.makeMobSync and ROY.makeMobSync(engine) or nil      -- 共享小怪 / 精英（docs/ROYALE_MOBSYNC.md）
        -- 共享 Boss 也走分布式（ROY.BOSS_DIST）：services.boss 换成接口一样的适配层，原来的房主权威模块留着不用
        if ROY.BOSS_DIST and s.mobs and ROY.bossAdapter then s.bossLegacy, s.boss = s.boss, ROY.bossAdapter(s.mobs) end
        return s
    end)
    if not ok then
        ROY.serviceError = tostring(result)
        if not ROY.serviceErrorAt or now() - ROY.serviceErrorAt > 5 then
            ROY.serviceErrorAt = now()
            out("!! Royale services unavailable: %s", ROY.serviceError)
        end
        return nil
    end
    BOX__.services, ROY.services, ROY.serviceError = result, result, nil
    return BOX__.services
end

-- 12-23 给登楼（mods/tower）用的引擎接口（同一个实例：换世界扔旧引用那套照旧由里武林管）
function ROY.engineOf() local s = ensureServices(); return s and s.engine or nil end

local function grantTo(pid, kind, id, count)
    -- Local-world drops never authorize a remote peer to write our inventory.
    if tonumber(pid) ~= myPid() or not idOk(id) then return false end
    if not grantLocal(kind, id, count) then return false end
    ROY.ledger[myPid()] = ROY.ledger[myPid()] or { items = 0, dust = 0 }
    ROY.ledger[myPid()].items = ROY.ledger[myPid()].items + 1
    return true
end

local function dustOf()
    local p1 = getP1()
    if not (p1 and valid(p1)) then return nil end
    local ok, v = pcall(function() return tonumber(p1.ConsciousnessDust) end)
    if ok and v and v >= 0 and v <= 2147483647 and v % 1 == 0 then return v end
    return nil
end

local function addDust(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then return end
    local p1 = getP1()
    if p1 and valid(p1) then pcall(function() p1:ChangeDustNumInternal(n) end) end
end
function ROY.addDust(n)
    local before = dustOf()
    addDust(n)
    local after = dustOf()
    if before and after then return after >= before + math.floor(tonumber(n) or 0) end
    return false      -- 读不到尘埃：当没给上（这件换成材料）
end

local function nameOf(value)
    local x = value
    pcall(function() x = value:get() end)
    if type(x) == "string" then return x end
    local ok, text = pcall(function() return x:ToString() end)
    if ok and type(text) == "string" then return text end
    return nil
end

-- 铃铛：敲之前快照，敲完写回。存档由 DIF 的对局否决挡着。
local function bellSnapshot()
    local p1 = getP1()
    if not (p1 and valid(p1)) then return nil end
    local snap = { hp = G.hpOf and G.hpOf(p1), sh = G.attrOf and G.attrOf(p1, "Shachi"), meds = {} }
    local bp = backpack()
    if bp then
        safe(function()
            bp.MedicineInfos:ForEach(function(k, v)
                local key, ent = nil, nil
                key = nameOf(k)
                pcall(function() ent = v:get() end)
                if type(key) == "string" and ent ~= nil then
                    snap.meds[key] = { cur = ent.CurrentTime, max = ent.MaxTime }
                end
            end)
        end)
    end
    return snap
end

local function bellRestore(snap)
    if not snap then return true end
    local p1 = getP1()
    if not (p1 and valid(p1)) then return false end
    local good, restored = true, {}
    if snap.hp ~= nil then
        local ok = G.setAttr and safe(function() return G.setAttr(p1, "Health", snap.hp) end)
        local read, hp = pcall(G.hpOf, p1)
        if not ok or not read or hp ~= snap.hp then good = false end
    end
    if snap.sh ~= nil then
        local ok = G.setAttr and safe(function() return G.setAttr(p1, "Shachi", snap.sh) end)
        local read, sh = pcall(G.attrOf, p1, "Shachi")
        if not ok or not read or sh ~= snap.sh then good = false end
    end
    local bp = backpack()
    if bp then
        local ok = safe(function()
            bp.MedicineInfos:ForEach(function(k, v)
                local key, ent = nameOf(k), nil
                pcall(function() ent = v:get() end)
                local s = key and snap.meds[key] or nil
                if s and ent ~= nil and s.cur ~= nil then
                    local written = safe(function()
                        ent:SetCurrentTime(s.cur)
                        ent:SetDisplayTime(s.cur)
                        return ent.CurrentTime == s.cur
                    end)
                    if written then restored[key] = true end
                end
            end)
        end)
        if not ok then good = false end
        if KIT and KIT.potionUi then KIT.potionUi() end      -- 写回的药次数刷到药格控件（12-02）
    end
    for key, s in pairs(snap.meds) do
        if s.cur ~= nil and not restored[key] then good = false end
    end
    if good then out("庞镇生存：铃铛回血 / 补药已确认写回敲之前（只保留传送）") end
    return good
end

-- 钩子要等 MelodiousBell 类加载后再挂：开局再试一次，挂上后不再重复。
-- 11-30 用户："庞镇模式，铃铛上有保存存档的选项，可以禁用或者隐藏么"
-- 铃铛菜单 W_BellMenu 里手动存档按钮控件叫 ManualSave（资产名字表里查到，同一菜单还有 TeleportBtn / WeaponUpgradeButton …）。
-- 庞镇局里 / 庞镇存档里：藏掉（Collapsed）+ 禁用；离开后按原来的可见性放回。
-- 菜单可能被复用，而且再次打开时不一定触发 RestoreHealth。
-- 追踪已创建的菜单，打开时禁用按钮，离场时恢复实际改过的控件。
ROY.HIDE_BELL_SAVE = true
local SAVEBTN = { hooked = false, scanAt = -math.huge, widgets = {}, changed = {}, reshow = 0 }
local MENU_CLS = "W_BellMenu_C"
local MENU_PATH = "/Game/PBZContent/UI/InGame/Bell/W_BellMenu.W_BellMenu_C"
local MENU_FNS = { MENU_PATH .. ":BP_OnActivated", MENU_PATH .. ":Construct" }
local function saveBtnWant()
    if not ROY.HIDE_BELL_SAVE then return false end
    if ROY.active() then return true end
    local okR, inR = pcall(function() return SAVE and SAVE.inRoyale and SAVE.inRoyale() end)
    return okR and inR == true
end
local function saveBtnOf(menu, why)
    if not (menu and valid(menu)) then return nil end
    local ok, btn = pcall(function() return menu.ManualSave end)
    if ok and btn and valid(btn) then return btn end
    if not SAVEBTN.missLogged then
        SAVEBTN.missLogged = true
        out("!! 庞镇生存（铃铛存档）：铃铛菜单里没找到 ManualSave 按钮（%s）", tostring(why))
    end
    return nil
end
local function saveBtnApply(menu, why)
    local btn = saveBtnOf(menu, why)
    if not btn then return end
    local okV, vis = pcall(function() return btn:GetVisibility() end)
    vis = okV and tonumber(vis) or nil
    if vis == 1 then return end                              -- 已经是 Collapsed，不重复设
    local name = btn:GetFullName()
    local record = SAVEBTN.changed[name]
    if not record or not valid(record.btn) then
        local okE, enabled = pcall(function() return btn:GetIsEnabled() end)
        SAVEBTN.changed[name] = { btn = btn, vis = vis or 0, enabled = not okE or enabled ~= false }
        out("庞镇生存（铃铛存档）：铃铛菜单的保存按钮已藏起并禁用（%s；原可见性 %s）", why, tostring(vis))
    elseif SAVEBTN.reshow < 5 then
        SAVEBTN.reshow = SAVEBTN.reshow + 1
        out("庞镇生存（铃铛存档）：保存按钮又被显示（可见性 %s），再藏一次（%s）", tostring(vis), why)
    end
    pcall(function() btn:SetIsEnabled(false) end)
    pcall(function() btn:SetVisibility(1) end)                 -- ESlateVisibility::Collapsed
end
function SAVEBTN.restore()
    for name, record in pairs(SAVEBTN.changed) do
        local btn = record.btn
        if not valid(btn) or btn:GetFullName() ~= name then
            SAVEBTN.changed[name] = nil
        elseif pcall(function() btn:SetIsEnabled(record.enabled); btn:SetVisibility(record.vis) end) then
            SAVEBTN.changed[name] = nil
            out("庞镇生存（铃铛存档）：铃铛菜单的保存按钮已放回（离开庞镇；原可见性 %s）", tostring(record.vis))
        end
    end
end
local function menuOpen(m)
    local okA, a = pcall(function() return m:IsActivated() end)
    if okA and type(a) == "boolean" then return a end
    local okV, v = pcall(function() return m:IsVisible() end)
    return okV and v == true
end
-- 11-30 17:32：挂了这两个蓝图函数钩子的那几局，切回真实存档换关卡时 2/5 崩在游戏里（PBZ.exe+0x128678c，栈是
-- "游戏执行被 UE4SS 钩住的函数 → UE4SS → 调回游戏 → 崩"，16:12 那次一模一样）；没挂的 6 次切回 0 次崩。
-- 默认用主循环检查菜单，蓝图钩子保留为调试开关。
ROY.BELL_MENU_HOOK = false
local function saveBtnHook()
    if not ROY.BELL_MENU_HOOK then return end
    if SAVEBTN.hooked or type(RegisterHook) ~= "function" or type(StaticFindObject) ~= "function" then return end
    local function cb(ctx)
        if not saveBtnWant() then return end
        local okM, m = pcall(function() return ctx:get() end)
        if okM and m and valid(m) then SAVEBTN.widgets[m] = true; saveBtnApply(m, "菜单打开") end
    end
    for _, path in ipairs(MENU_FNS) do
        local okF, fn = pcall(StaticFindObject, path)
        if okF and fn and valid(fn) then
            -- 挂到退出为止（运行中撤钩子会崩），回调里判开关；12-08 §523 基础包适配层的"只挂一次"有就走它（老基础包没有 = 照旧直接挂）
            if G.hookOnce then SAVEBTN.hooked = G.hookOnce("royale_bellmenu" .. tostring(ROY), path, cb, cb) == true
            else SAVEBTN.hooked = pcall(RegisterHook, path, cb, cb) end
            out("庞镇生存（铃铛存档）：菜单打开钩子%s（%s）", SAVEBTN.hooked and "已挂上" or "没挂上", path:match("[^:]+$"))
            if SAVEBTN.hooked then return end
        end
    end
end
function ROY.saveBtnStep(tn)
    -- 切存档加载中，旧世界的菜单可能正在销毁。
    if ROY.loading() then return end
    if not saveBtnWant() then
        SAVEBTN.restore()
        SAVEBTN.reshow = 0
        return
    end
    saveBtnHook()
    -- 先补登已创建的实例。通知不可用时限频扫描，兼容已有或复用的菜单。
    if (not SAVEBTN.seeded or not SAVEBTN.notified) and tn >= SAVEBTN.scanAt then
        if not SAVEBTN.notified then
            local ok, result = pcall(NotifyOnNewObject, MENU_PATH, function(menu)
                SAVEBTN.widgets[menu] = true
            end)
            SAVEBTN.notified = ok and result ~= false
        end
        local canScan = true
        if not SAVEBTN.notified and type(StaticFindObject) == "function" then
            local ok, cls = pcall(StaticFindObject, MENU_PATH)
            canScan = not ok or valid(cls)
        end
        if not canScan then
            SAVEBTN.scanAt = tn + 0.2
        elseif heavyOk("bell_save_menu") then
            SAVEBTN.scanAt = tn + 0.2
            for _, menu in ipairs(findAll(MENU_CLS)) do SAVEBTN.widgets[menu] = true end
            SAVEBTN.seeded = SAVEBTN.notified
        end
    end
    for menu in pairs(SAVEBTN.widgets) do
        if not valid(menu) then
            SAVEBTN.widgets[menu] = nil
        elseif menuOpen(menu) then
            saveBtnApply(menu, "菜单开着")
        end
    end
end

-- ESC -> 系统 -> 返回：设置列表会回收条目，按钮用 DevName 识别，切回本体或条目被复用时还原。
local ESCLOAD = { checkedAt = -math.huge, entries = {}, widgets = {} }
local ESCLOAD_PATH = "/Game/PBZContent/UI/Settings/Editors/W_SettingsListEntry_Action.W_SettingsListEntry_Action_C"

local function escLoadEntry(entry)
    local ok, name = pcall(function() return entry.Setting:GetDevName():ToString() end)
    return ok and name == "LoadGame"
end

function ROY.escLoadStep(tn)
    if ROY.loading() then return end
    if not (SAVE and SAVE.inRoyale()) then
        for entry, record in pairs(ESCLOAD.entries) do
            if valid(entry) and entry:GetFullName() == record.name then
                pcall(function() entry:SetIsEnabled(record.enabled) end)
            end
        end
        ESCLOAD.entries, ESCLOAD.checkedAt = {}, -math.huge
        return
    end
    if tn >= ESCLOAD.checkedAt and tn - ESCLOAD.checkedAt < 0.2 then return end
    ESCLOAD.checkedAt = tn
    -- 联机中菜单会被解除暂停。用已创建的控件判断，避免依赖暂停状态或反复全局扫。
    if ESCLOAD.notified == nil then
        local ok, result = pcall(NotifyOnNewObject, ESCLOAD_PATH, function(entry)
            ESCLOAD.widgets[entry] = true
        end)
        ESCLOAD.notified = ok and result ~= false
    end
    if not ESCLOAD.seeded or not ESCLOAD.notified then
        if not heavyOk("esc_load_entry") then ESCLOAD.checkedAt = -math.huge; return end
        local ok, cls = pcall(StaticFindObject, ESCLOAD_PATH)
        if ok and cls and valid(cls) then
            for _, entry in ipairs(findAll("W_SettingsListEntry_Action_C")) do
                ESCLOAD.widgets[entry] = true
            end
            ESCLOAD.seeded = true
        end
    end
    for entry in pairs(ESCLOAD.widgets) do
        local record = ESCLOAD.entries[entry]
        if not valid(entry) then
            ESCLOAD.entries[entry], ESCLOAD.widgets[entry] = nil, nil
        elseif record and entry:GetFullName() ~= record.name then
            ESCLOAD.entries[entry], ESCLOAD.widgets[entry] = nil, nil
        elseif escLoadEntry(entry) then
            pcall(function()
                local enabled = entry:GetIsEnabled()
                if not record then ESCLOAD.entries[entry] = { name = entry:GetFullName(), enabled = enabled } end
                if enabled then entry:SetIsEnabled(false) end
            end)
        elseif record then
            pcall(function() entry:SetIsEnabled(record.enabled) end)
            ESCLOAD.entries[entry] = nil
        end
    end
end

local BELL_FN = "/Script/ProjectPBZ.MelodiousBell:RestoreHealth"
local bellHooked = false
function ROY.installBell()
    saveBtnHook()
    if bellHooked or type(RegisterHook) ~= "function" then return end
    if type(StaticFindObject) == "function" then
        local okF, fn = pcall(StaticFindObject, BELL_FN)
        if not (okF and fn and valid(fn)) then return end
    end
    local function onBell()
        if not ROY.active() or ROY.isOut then return end
        ROY.bellSnap = bellSnapshot()
        ROY.bellAt, ROY.bellRetryAt = now(), 0
        out("庞镇生存：铃铛回血触发，准备写回")
    end
    -- 12-08 §523 基础包适配层的"只挂一次"有就走它（同一个回调、同样只传一个；标签带这一份 ROY：里武林重新载入时照旧再挂，同原来；老基础包没有 = 照旧直接挂）
    if G.hookOnce then bellHooked = G.hookOnce("royale_bell" .. tostring(ROY), BELL_FN, onBell) == true
    else bellHooked = pcall(RegisterHook, BELL_FN, onBell) end
    out("庞镇生存：铃铛钩子%s", bellHooked and "已挂上" or "没挂上（这个版本没有 MelodiousBell）")
end

-- 局内背包的开局 / 还原挂在基础包的规则开始 / 还原上（MP.modeHook：rulesBegin / rulesEnd），
-- 这样先于标准数值 / 饰品读配装、还原在退否决存档之前。观战 / 没上场的人不换。
local function kitKey()
    local epoch, mid = rule().modeEpoch, rule().mid
    if type(epoch) ~= "string" or not epoch:match("^[A-Za-z0-9_]+$") then return nil end
    return ROY.baseEpoch(epoch) .. ":" .. tostring(mid or 0)
end
local function kitBegin(why)
    if not KIT or rule().mode ~= "royale" or not playing() then return false end
    local key = kitKey()
    if not key then return false end
    return KIT.begin(key, why)
end

-- ---------------------------------------------------------------- 刷怪
local function spawnerId(s)
    local id
    pcall(function() id = s.SpawnerID:ToString() end)
    return type(id) == "string" and id or nil
end

local function dist2(a, b)
    if not (a and b) then return 1e18 end
    return (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2
end

-- 附近：唤醒最近的普通刷怪点（每次最多 NEAR_WAKE 个，一局每个点一次）；附近有 Boss 刷怪点就顺带刷一个。
-- 11-29 用户："现在禁止使用游戏的怪物激活，会毁存档，我现在存档上已经有了一批不能杀死的怪，所有的怪物都由 mod 部署"：
-- 不再调游戏刷怪器 AISpawner:ClaimSeqSpawn（游戏刷的怪会记进存档世界）；小怪改由 MOB.step 在 F3 记的点上自己生成
ROY.NATIVE_SPAWNERS = false
local function spawnNearSpawn(tn)
    if not ROY.NATIVE_SPAWNERS then return end
    if tn - ROY.lastNear < NEAR_SEC then return end
    ROY.lastNear = tn
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    if not l then return end
    local cand = {}
    for _, s in ipairs(findAll("AISpawner")) do
        if valid(s) then
            local at
            pcall(function() at = s:K2_GetActorLocation() end)
            local d = dist2(at, l)
            if at and d < NEAR_R * NEAR_R then cand[#cand + 1] = { s = s, at = at, d = d, id = spawnerId(s) } end
        end
    end
    table.sort(cand, function(a, b) return a.d < b.d end)
    local mobs, boss = 0, nil
    for _, c in ipairs(cand) do
        if c.id and not ROY.spawned[c.id] then
            if ROY.isBossSpawner(c.id) then
                if not boss then boss = c end
            elseif mobs < NEAR_WAKE then
                if safe(function() return c.s:ClaimSeqSpawn(false, true, true) end) then
                    mobs = mobs + 1
                    ROY.spawned[c.id] = { at = tn, kind = "near" }
                end
            end
        end
        if mobs >= NEAR_WAKE and boss then break end
    end
    if mobs > 0 or (#cand > 0 and not ROY.nearLogged) then
        ROY.nearLogged = true
        out("庞镇生存（刷怪）：%.0f 米内刷怪点 %d 个，这次唤醒 %d 个（一局每个点一次）", NEAR_R / 100.0, #cand, mobs)
    end
    if false and boss and BOX__.services and not ROY.nearBoss then      -- 11-24 用户：地图原有的 Boss 不再唤醒，自动刷的只有小怪；Boss 统一按 ROY.WAVE_SEC 刷
        local brec = ROY.bossRecOfSpawner and ROY.bossRecOfSpawner(boss.id)
        if brec and BOX__.services.boss.request("near", myPid(), brec, { x = boss.at.X, y = boss.at.Y, z = boss.at.Z }) then
            ROY.spawned[boss.id] = { at = tn, kind = "near", owner = myPid() }
            ROY.nearBoss = true
            ROY.nearBossName = ROY.bossNameOfSpawner(boss.id)
            ROY.fogMark()
            out("庞镇生存：附近共享 Boss 已请求 %s（%s）", boss.id, ROY.bossNameOfSpawner(boss.id) or "?")
        end
    end
end

-- 自己刷的小怪（docs/ROYALE_KIT.md §4）：刷在自己走过的地面点上（每 2 秒记一次），离现在 15–45 米；
-- 身边 80 米内活着的目标数 3 + 每 3 分钟 +1（上限 10），每 8 秒最多补 2 只；150 米外的收掉。只在本机，不同步。
-- 强度随时间（11-24 用户定）：刷出时按开局到现在的分钟数，血上限每分钟 +8%、攻击每分钟 +5%（15 分钟约 ×2.2 / ×1.75）；
-- 5 分钟起加二档、10 分钟起加精英档（tier 3，掉落多一件）
local MOB = { list = {}, crumbs = {}, lastCrumb = -1e9, lastSpawn = -1e9, fails = 0, total = 0, elite = {},
              CRUMB_SEC = 2.0, CRUMB_STEP = 500.0, CRUMB_MAX = 60, EVERY = 8.0, PER = 2,
              NEAR = 8000.0, FAR = 15000.0, MAX = 10, MIN_D = 1500.0, MAX_D = 4500.0, PT_MAX_D = 8000.0, FAIL_MAX = 12,
              TIER_SEC = { 0, 300, 600 }, HP_PER_MIN = 0.08, ATK_PER_MIN = 0.05, SCALE_DELAY = 0.5 }
ROY.MOB = MOB
function MOB.target(elapsed) return math.min(MOB.MAX, 3 + math.floor(math.max(0, elapsed) / 180)) end
function MOB.tier(elapsed)
    local t = 1
    for i, sec in ipairs(MOB.TIER_SEC) do if elapsed >= sec then t = i end end
    return t
end
function MOB.mult(elapsed)
    local m = math.max(0, elapsed) / 60
    return 1 + MOB.HP_PER_MIN * m, 1 + MOB.ATK_PER_MIN * m
end
local function mobAlive(a)
    if not valid(a) then return false end
    local hp
    pcall(function() hp = tonumber(a.AttributeSetBase.Health.CurrentValue) end)
    return hp == nil or hp > 0
end
function MOB.clear(why)
    local n = 0
    local eng = BOX__.services and BOX__.services.engine
    for _, m in ipairs(MOB.list) do
        if valid(m.a) then
            if eng and eng.destroyMob then eng.destroyMob(m.a) end
            n = n + 1
        end
    end
    if n > 0 or MOB.total > 0 then out("庞镇生存（刷怪）：收掉自己刷的小怪 %d 只（这局一共刷了 %d 只，%s）", n, MOB.total, tostring(why)) end
    MOB.list, MOB.crumbs, MOB.lastCrumb, MOB.lastSpawn, MOB.fails, MOB.total, MOB.elite = {}, {}, -1e9, -1e9, 0, 0, {}
end
-- 刷出 SCALE_DELAY 秒后再加强（刚生成那一帧属性集还没按蓝图初始化，写了会被盖掉）
local function mobScale(tn)
    local eng = BOX__.services and BOX__.services.engine
    if not (eng and eng.scaleMob) then return end
    for _, m in ipairs(MOB.list) do
        if not m.scaled and tn - m.at >= MOB.SCALE_DELAY then
            m.scaled = true
            if m.hpMul > 1.001 or m.atkMul > 1.001 then
                local desc, err = eng.scaleMob(m.a, m.hpMul, m.atkMul)
                if err == "not_ready" and tn - m.at < 5.0 then
                    m.scaled = false      -- 属性集还没初始化（读到 0），等会儿再加
                else
                out("庞镇生存（刷怪）：%s 按第 %.1f 分钟加强 血 ×%.2f / 攻 ×%.2f：%s", m.name, m.min, m.hpMul, m.atkMul, desc or ("!! " .. tostring(err)))
                end
            end
        end
    end
end
function MOB.step(tn)
    local eng = BOX__.services and BOX__.services.engine
    if not (eng and eng.spawnMob and ROY.startAt) or MOB.fails >= MOB.FAIL_MAX then return end
    mobScale(tn)
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    if not l then return end
    -- 足迹：站在地上（没在下落）且离上一个点 5 米以上才记
    if tn - MOB.lastCrumb >= MOB.CRUMB_SEC then
        MOB.lastCrumb = tn
        local falling = false
        pcall(function() falling = p1.CharacterMovement:IsFalling() == true end)
        local last = MOB.crumbs[#MOB.crumbs]
        if not falling and (not last or dist2(last, l) >= MOB.CRUMB_STEP * MOB.CRUMB_STEP) then
            MOB.crumbs[#MOB.crumbs + 1] = { X = l.X, Y = l.Y, Z = l.Z }
            if #MOB.crumbs > MOB.CRUMB_MAX then table.remove(MOB.crumbs, 1) end
        end
    end
    if tn - MOB.lastSpawn < MOB.EVERY then return end
    MOB.lastSpawn = tn
    local keep, near = {}, 0
    for _, m in ipairs(MOB.list) do
        if mobAlive(m.a) then
            local at
            pcall(function() at = m.a:K2_GetActorLocation() end)
            local d = dist2(at, l)
            if d > MOB.FAR * MOB.FAR then
                eng.destroyMob(m.a)
            else
                keep[#keep + 1] = m
                if d < MOB.NEAR * MOB.NEAR then near = near + 1 end
            end
        end
    end
    MOB.list = keep
    local elapsed = tn - ROY.startAt
    local want = math.min(MOB.PER, MOB.target(elapsed) - near)
    if want <= 0 then return end
    -- 11-29：怪物都由 mod 部署——优先用 F3 记的小怪点（ROY.POINTS.MOB_POINTS，离你 MIN_D–PT_MAX_D、点上 3 米内没有活着的怪），
    -- 附近一个记过的点都没有才退回足迹点
    local spots = {}
    if ROY.POINTS and ROY.POINTS.MOB_POINTS then
        for _, q in ipairs(ROY.POINTS.MOB_POINTS) do
            local c = { X = q.x, Y = q.y, Z = q.z }
            local d = dist2(c, l)
            if d >= MOB.MIN_D * MOB.MIN_D and d <= MOB.PT_MAX_D * MOB.PT_MAX_D then
                local taken = false
                for _, m in ipairs(MOB.list) do
                    if m.spot and dist2(m.spot, c) < 300 * 300 then taken = true; break end
                end
                if not taken then spots[#spots + 1] = c end
            end
        end
    end
    if #spots == 0 then
        for _, c in ipairs(MOB.crumbs) do
            local d = dist2(c, l)
            if d >= MOB.MIN_D * MOB.MIN_D and d <= MOB.MAX_D * MOB.MAX_D then spots[#spots + 1] = c end
        end
    end
    if #spots == 0 then return end
    local tier = MOB.tier(elapsed)
    local hpMul, atkMul = MOB.mult(elapsed)
    local pool = {}
    for _, m in ipairs(DATA.MOBS or {}) do if (m.tier or 1) <= tier then pool[#pool + 1] = m end end
    if #pool == 0 then return end
    for _ = 1, want do
        local at = table.remove(spots, math.random(#spots))
        local rec = pool[math.random(#pool)]
        local yaw = math.deg(math.atan(l.Y - at.Y, l.X - at.X))
        local a, info = eng.spawnMob(rec.path, { x = at.X, y = at.Y, z = at.Z + 30.0 }, yaw)
        if a then
            MOB.fails, MOB.total = 0, MOB.total + 1
            MOB.list[#MOB.list + 1] = { a = a, at = tn, name = rec.name, hpMul = hpMul, atkMul = atkMul, min = elapsed / 60, spot = at }
            if (rec.tier or 1) >= 3 then
                local addr
                pcall(function() addr = a:GetAddress() end)
                if addr then MOB.elite[addr] = true end
            end
            out("庞镇生存（刷怪）：刷出 %s（%.0f 米外，阵营 %s，身边 %d / 目标 %d）", rec.name, math.sqrt(dist2(at, l)) / 100.0,
                tostring(info), near + 1, MOB.target(elapsed))
            near = near + 1
        else
            MOB.fails = MOB.fails + 1
            out("!! 庞镇生存（刷怪）：%s 刷不出来：%s%s", rec.name, tostring(info),
                MOB.fails >= MOB.FAIL_MAX and string.format("（连续 %d 次失败，这局不再自己刷）", MOB.fails) or "")
        end
        if #spots == 0 then break end
    end
end

local function bossRecOfSpawner(sid)
    for _, b in ipairs(DATA.BOSSES or {}) do
        if b.spawner == sid then return b end
    end
    return nil
end
function ROY.isBossSpawner(sid) return bossRecOfSpawner(sid) ~= nil end
function ROY.bossNameOfSpawner(sid) local b = bossRecOfSpawner(sid); return b and b.name or nil end
ROY.bossRecOfSpawner = bossRecOfSpawner

local function pickBoss(tn, kind)
    -- 12-01 四档难度：挑战 Boss 从本档非守关 Boss（TIERS[n].bosses）、湮灭 Boss 从守关 / 龙柱 Boss（finals）里挑；六十六天用三档合起来的（12-10，TIER.bosses）
    local src = ROY.bossList()
    if haveTiers() and ROY.tier() then
        src = kind == "final" and TIER.finalPool(ROY.tier()) or TIER.challengePool(ROY.tier())
    end
    local pool = {}
    for _, b in ipairs(src) do
        if not ROY.spawned[b.spawner] then pool[#pool + 1] = b end
    end
    if #pool == 0 then
        for _, b in ipairs(src) do pool[#pool + 1] = b end
    end
    if #pool == 0 then return nil end
    return pool[math.random(#pool)]
end

-- 挑战 / 湮灭 Boss 刷在镇上（11-24 用户：挑战 Boss 蛊鹤刷在右后 20137 米，原出生点在梅谷湖那边）：
-- 在庞镇主图的出生点钟（敲钟传送点，地面一定有）里挑一个离自己 50–250 米的，往钟朝向前方挪 4 米；
-- 没有合适的就挑离自己最近、超过 30 米的；都没有才退回 Boss 自己的出生点。Boss 由模组按坐标生成，不依赖原出生点。
ROY.BOSS_NEAR, ROY.BOSS_FAR, ROY.BOSS_MIN = 5000, 25000, 3000
-- 一个场地只能有一个 Boss：所有人还活着 / 还在等生成的 Boss，离场地 40 米内就算占了
ROY.VENUE_R = 4000
-- 12-10 用户：同一个刷新点 Boss 死后 15 分钟内不再刷 Boss（0 = 不限）。按点位出生点 40 米内算，和"有 Boss 占着"同一套
ROY.BOSS_SPOT_CD = 900
function ROY.liveBossSpots()
    local pts = {}
    for stage, key in pairs(ROY.venueOf or {}) do
        local st = BOX__.services and BOX__.services.boss.state(hostPid(), stage)
        if not (st and st.dead) then pts[#pts + 1] = { key = key } end
    end
    local parts = rule().parts or {}
    for pid in pairs(parts) do
        for _, row in ipairs(ROY.markStages() or {}) do
            local st = BOX__.services and BOX__.services.boss.state(tonumber(pid) or pid, row[1])
            if st and not st.dead and tonumber(st.x) then pts[#pts + 1] = { x = tonumber(st.x), y = tonumber(st.y) } end
        end
    end
    -- 11-24 用户：火流星点位上原本就站着一个 Boss（地图自己刷的、之前留下的），模组又往那刷了一个。
    -- 刷 Boss 时（3 分钟一次）把地图里还活着的 Boss（BOSSES 里的类）也算占场地
    -- 11-24 卡顿：以前每种 Boss 类各全图找一遍（约 50 次），刷 Boss 那一帧卡 450–600 ms；改成找一遍 NPC、按类名对
    local names, n = {}, 0
    for _, r in ipairs(DATA.BOSSES or {}) do
        if r.cls then names[r.cls] = true; names[r.cls .. "_C"] = true end
    end
    for _, a in ipairs(findAll("PBZCharacter_NPC") or {}) do
        local cn
        pcall(function() cn = a:GetClass():GetFName():ToString() end)
        if cn and names[cn] and valid(a) and (not G.attrOf or (G.attrOf(a, "Health") or 0) > 0) then
            local okL, al = pcall(function() return a:K2_GetActorLocation() end)
            if okL and al and (math.abs(al.X) > 10000 or math.abs(al.Y) > 10000) then
                pts[#pts + 1] = { x = al.X, y = al.Y }; n = n + 1
            end
        end
    end
    if n > 0 then out("庞镇生存：地图里还活着的 Boss %d 个，它们所在的点位不刷", n) end
    local ms = BOX__.services and BOX__.services.mobs
    if (ROY.BOSS_SPOT_CD or 0) > 0 and ms and ms.deadBossSpots then
        local okD, dead = pcall(ms.deadBossSpots, ROY.BOSS_SPOT_CD)
        if okD and type(dead) == "table" and #dead > 0 then
            local parts = {}
            for _, q in ipairs(dead) do
                pts[#pts + 1] = { x = q.x, y = q.y, cd = true }
                parts[#parts + 1] = string.format("%s 还要 %.0f 秒", tostring(q.stage), ROY.BOSS_SPOT_CD - (now() - q.at))
            end
            out("庞镇生存：%d 个点位的 Boss 死了不到 %d 分钟，先不刷（%s）", #dead, math.floor(ROY.BOSS_SPOT_CD / 60), table.concat(parts, "，"))
        end
    end
    return pts
end
local function venueBusy(s, live)
    for _, q in ipairs(live or {}) do
        if q.key and q.key == s.key then return true end
        if q.x and (q.x - s.x) ^ 2 + (q.y - s.y) ^ 2 < ROY.VENUE_R ^ 2 then return true end
    end
    return false
end
function ROY.townBossSpot(l, live)
    -- 11-24 用户：Boss 刷在原本地图 Boss 的点位上（DATA.ARENAS，比如火流星原来的位置），哪个点刷哪个 Boss 不限；
    -- 一个点同时只放一个 Boss；挑离还活着的玩家中心最近的空点。没有点位数据才退回出生点钟。
    -- 11-29：怪物都由 mod 部署——有 F4 记的 Boss 点（ROY.POINTS.BOSS_POINTS）就只用它们
    local src = (DATA.ARENAS and #DATA.ARENAS > 0) and DATA.ARENAS or (DATA.SPAWNS or {})
    if ROY.POINTS and ROY.POINTS.BOSS_POINTS and #ROY.POINTS.BOSS_POINTS > 0 then
        if not ROY.bossPts then
            ROY.bossPts = {}
            for i, q in ipairs(ROY.POINTS.BOSS_POINTS) do
                ROY.bossPts[i] = { key = "bp" .. i, name = string.format(T("Boss 点 %d", "Boss point %d"), i), x = q.x, y = q.y, z = q.z }
            end
        end
        src = ROY.bossPts
    end
    local spots = {}
    for _, s in ipairs(src) do if not venueBusy(s, live) then spots[#spots + 1] = s end end
    if #spots == 0 then return nil, #src > 0 and "busy" or nil end
    local best, bd = nil, nil
    for _, s in ipairs(spots) do
        local d = l and ((s.x - l.X) ^ 2 + (s.y - l.Y) ^ 2) or 0
        if not bd or d < bd then best, bd = s, d end
    end
    local s = best
    -- 11-24 用户：追命刷在勾魂点位的台阶下面（数据里入口高度 2186，往下探地面探到了台阶底下 712）。
    -- 改用点位原本那个 Boss 的刷怪点（AISpawner）现场坐标：原 Boss 就是从这里刷出来的，高度是游戏自己摆的
    local x, y, z, src = s.x, s.y, s.z + 50, "数据入口"
    local rec
    for _, r in ipairs(DATA.BOSSES or {}) do if r.id == s.key then rec = r; break end end
    if rec and rec.spawner then
        for _, sp in ipairs(findAll("AISpawner") or {}) do
            if valid(sp) and spawnerId(sp) == rec.spawner then
                local okL, at = pcall(function() return sp:K2_GetActorLocation() end)
                if okL and at and (at.X - s.x) ^ 2 + (at.Y - s.y) ^ 2 < 8000 ^ 2 then
                    x, y, z, src = at.X, at.Y, at.Z + 50, "原 Boss 刷怪点 " .. rec.spawner
                end
                break
            end
        end
    end
    -- 地面探测只在离这个高度 3 米内找到地时才用（以前从上往下探会穿过台阶探到底下）
    local p1 = getP1()
    if G.floorBelow and p1 and valid(p1) then
        local okF, has, fz = pcall(G.floorBelow, p1, { X = x, Y = y, Z = z + 300 }, 600)
        if okF and has and fz and math.abs(fz + 50 - z) <= 300 then z = fz + 50 end
    end
    return { x = x, y = y, z = z, name = s.name, key = s.key, src = src }
end
-- 全房间统一一个 Boss（11-24 用户）：房主一个人排时间、选场地；场地按还活着的玩家的中心点挑
function ROY.aliveCenter()
    local sx, sy, sz, n = 0, 0, 0, 0
    for _, pid in ipairs(participantIds and participantIds() or {}) do
        if not (ROY.outPids or {})[pid] then
            local okP, q = pcall(mp.position or function() end, pid)
            if okP and type(q) == "table" and tonumber(q.x or q.X) then
                sx, sy, sz, n = sx + (q.x or q.X), sy + (q.y or q.Y), sz + (q.z or q.Z or 0), n + 1
            end
        end
    end
    if n == 0 then
        local p1 = getP1()
        local l
        if p1 and valid(p1) then pcall(function() l = p1:K2_GetActorLocation() end) end
        return l
    end
    return { X = sx / n, Y = sy / n, Z = sz / n }
end
function ROY.challengeCap()
    if ROY.BOSS_LIVE_MAX then return ROY.BOSS_LIVE_MAX end
    local n = (ROY.POINTS and ROY.POINTS.BOSS_POINTS and #ROY.POINTS.BOSS_POINTS > 0) and #ROY.POINTS.BOSS_POINTS
              or #((DATA.ARENAS and #DATA.ARENAS > 0) and DATA.ARENAS or (DATA.SPAWNS or {}))
    if ROY.infinite() then return math.max(1, n) end      -- 12-03 无限：湮灭 Boss 也是排着的一个，点位全给用
    return math.max(1, n - 1)
end
function ROY.liveChallenges()
    local n = 0
    for stage in pairs(ROY.venueOf or {}) do
        if tostring(stage):match("^challenge") then
            local st = BOX__.services and BOX__.services.boss.state(hostPid(), stage)
            if not (st and st.dead) then n = n + 1 end
        end
    end
    return n
end
local function requestBossAtSpawner(stage, rec)
    local at, where = nil, nil
    if stage ~= "near" then
        local l = ROY.aliveCenter()
        local spot, why = ROY.townBossSpot(l, ROY.liveBossSpots())
        -- 12-01 时长可调后普通 Boss 最多 14 个、点位只有 11 个：普通 Boss 同时活着的给湮灭 Boss 留一个点位（满了先等）
        if spot and stage ~= "final" and ROY.liveChallenges() >= ROY.challengeCap() then spot, why = nil, "busy" end
        if not spot and why == "busy" then
            ROY.spawnErrors = ROY.spawnErrors or {}
            if ROY.spawnErrors[stage] ~= "busy" then out("庞镇生存：%s Boss 等场地——%d 个 Boss 点位都有 Boss 或刚死不到 %d 分钟", stage, #(DATA.ARENAS or DATA.SPAWNS), math.floor((ROY.BOSS_SPOT_CD or 0) / 60)) end
            ROY.spawnErrors[stage] = "busy"
            return false
        end
        if spot then
            at, where = { x = spot.x, y = spot.y, z = spot.z }, spot.name; ROY.bossSrc = spot.src
            ROY.venueOf = ROY.venueOf or {}
            ROY.venueOf[stage] = spot.key
        end
    end
    if not at then
        at = rec.position
        for _, spawner in ipairs(findAll("AISpawner")) do
            if valid(spawner) and spawnerId(spawner) == rec.spawner then
                local ok, value = pcall(function() return spawner:K2_GetActorLocation() end)
                if ok and value then at = { x = value.X, y = value.Y, z = value.Z }; break end
            end
        end
    end
    ROY.bossWhere = ROY.bossWhere or {}
    ROY.bossWhere[stage] = where
    if where then out("庞镇生存：%s Boss %s 刷在原「%s」的点位（%.0f, %.0f, %.0f，位置按%s）", stage, rec.name or rec.id, where, at.x, at.y, at.z, tostring(ROY.bossSrc or "数据入口")) end
    local reason
    if not at then reason = "native spawner is not loaded: " .. rec.spawner
    elseif not BOX__.services or not BOX__.services.boss.request(stage, stage == "near" and myPid() or hostPid(), rec, at) then reason = "authority request unavailable: " .. rec.id end
    ROY.spawnErrors = ROY.spawnErrors or {}
    if reason then
        if ROY.spawnErrors[stage] ~= reason then out("!! Royale %s: %s", stage, reason) end
        ROY.spawnErrors[stage] = reason
        return false
    end
    ROY.spawnErrors[stage] = nil
    if ROY.fogMark then ROY.fogMark() end
    return true
end

-- Choose once per stage; a temporarily unloaded spawner must not reroll the challenge.
local function spawnChallenge(tn, stage)
    local key = "challenge" .. stage
    local kind = ROY.isFinalStage(key) and "final" or "challenge"      -- 12-03 无限：第 11 / 22 / … 个从湮灭 Boss 名单挑
    ROY.requestedBosses = ROY.requestedBosses or {}
    local b = ROY.requestedBosses[key] or pickBoss(tn, kind)
    if not b then return false end
    ROY.requestedBosses[key] = b
    if not requestBossAtSpawner(key, b) then return false end
    ROY.spawned[b.spawner] = { at = tn, kind = kind, owner = hostPid(), boss = b, stage = stage }
    -- 12-01 用户："boss 刷新不要显示原点位之类的"：屏幕提示统一在 Boss 标记出来时发（名字 + 方向 + 距离），这里只记日志
    out("庞镇生存：%s %s 刷新（%s，第 %d 个）", kind == "final" and "湮灭 Boss" or "Boss", b.name, b.spawner, stage)
    return true
end

-- 15 分钟：自己的湮灭 Boss。选离自己最近的未用 Boss 出生点；没有就随机。
local function spawnFinal(tn)
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    local best, bd = nil, 1e18
    for _, b in ipairs(haveTiers() and {} or (DATA.BOSSES or {})) do      -- 12-01：有难度数据就只从本档湮灭 Boss 里挑（pickBoss）
        if not ROY.spawned[b.spawner] then
            for _, s in ipairs(findAll("AISpawner")) do
                if valid(s) and spawnerId(s) == b.spawner then
                    local at
                    pcall(function() at = s:K2_GetActorLocation() end)
                    local d = dist2(at, l)
                    if at and d < bd then best, bd = b, d end
                end
            end
        end
    end
    ROY.requestedBosses = ROY.requestedBosses or {}
    best = ROY.requestedBosses.final or best or pickBoss(tn, "final")
    if not best then return end
    ROY.requestedBosses.final = best
    if not requestBossAtSpawner("final", best) then return false end
    ROY.finalRequested = true
    ROY.spawned[best.spawner] = { at = tn, kind = "final", owner = hostPid(), boss = best }
    -- 12-01：击败湮灭 Boss 不再离场（ROY.SCORE_FINAL 分）；屏幕提示在 Boss 标记出来时发
    out("庞镇生存：湮灭 Boss %s 刷新（%s）", best.name, best.spawner)
end

-- ---------------------------------------------------------------- 掉落
local function randomFrom(pool)
    if type(pool) ~= "table" or #pool == 0 then return nil end
    return pool[math.random(#pool)]
end
local function randomWeapon() return randomFrom(DATA.WEAPONS) end
local function randomShachi() return randomFrom(DATA.SHACHI) end
local function randomAcc()
    local a = randomFrom(DATA.ACCS)
    return a and a.id or nil
end

function ROY.extraBossLoot(_, rec, stage)
    if ROY.KIT_LOOT then return { items = {}, dust = 0 } end      -- 局内背包版：Boss 掉落在最后一击的人那边按局内规则给（ROY.onBossLoot）
    local items = {}
    local function addExtra(kind, id)
        if id then items[#items + 1] = { kind = kind, id = id } end
    end
    local tr = ROY.tierRule()      -- 12-01 一到三档：Boss 只掉自己的兵器（没有就不掉），不随机掉别的
    if tr then
        local d = tr.bossDrop(type(rec) == "table" and rec.id or nil)
        if d then addExtra(d.kind, d.id) end
        for _, c in ipairs(type(rec) == "table" and rec.companions or {}) do      -- 双 Boss：同伴自己的也给
            local cd = tr.bossDrop(c.id)
            if cd then addExtra(cd.kind, cd.id) end
        end
        return { items = items, dust = 0 }
    end
    addExtra("weapon", randomWeapon())
    addExtra("accessory", randomAcc())
    if type(stage) == "string" and stage:match("^challenge%d+$") then addExtra("shachi", randomShachi()) end
    return { items = items, dust = 0 }
end

-- ---------------------------------------------------------------- 12-22 隐藏 Boss：结局左殇（挑战 / 六十六天通用）
-- 用户定：每打死 3 只湮灭 Boss（12-22 后加：同时还要 20 只普通 Boss，见 ROY.hiddenDue）出一次（谁打死都算，A 杀前两只、B 杀第三只也出）；刷在固定的戏梦山庄门口 Boss 点位
-- （ROY.HIDDEN_AT）；一阶段打死，原地出二阶段；二阶段打死 = 200 分 + 大奖励；场上已有别的 Boss 也照刷、可以共存。
-- 湮灭 Boss 打死了几只按各台都有的共享 Boss 名单数（死讯 M_DEAD 人人都收），打死第 3k 只的那台去排。
-- 阶段号：第 k 次的一阶段 challenge(1701 + 4k)、二阶段 challenge(1703 + 4k)——都是奇数，不会被当成湮灭 Boss（10 的倍数），无限局正常排不到
ROY.HIDDEN_EVERY = 3
ROY.HIDDEN_IDS = { "BP_Monster_ZuoShang_Ending", "BP_Monster_ZuoShang_P2" }
ROY.HIDDEN_SCORE = 200
ROY.HIDDEN_AT = { x = -190963.8, y = 111024.8, z = -655.6, yaw = 71.1 }      -- 12-22 用户站在戏梦山庄门口读的位置（抬高 50 厘米）
function ROY.hiddenOn() return ROY.chalRules and ROY.chalRules() and true or false end
function ROY.hiddenStage(phase, k) return "challenge" .. math.floor(1701 + 4 * k + (phase == 2 and 2 or 0)) end
-- 返回 阶段（1 / 2）、第几次；不是隐藏 Boss = nil
function ROY.hiddenPhase(stage)
    local n = tonumber(tostring(stage or ""):match("^challenge(%d+)"))
    if not n or n < 1705 or n > 1999 then return nil end
    local r = (n - 1701) % 4
    if r == 0 then return 1, (n - 1701) // 4 elseif r == 2 then return 2, (n - 1703) // 4 end
    return nil
end
-- 地图 / 头顶标记要加的行（MARK.step）：已经排过的隐藏 Boss 阶段
function ROY.hiddenMarkRows()
    local rows = {}
    if not ROY.hiddenOn() then return rows end
    local ms = BOX__.services and BOX__.services.mobs
    if not (ms and ms.bossDef) then return rows end
    for k = 1, 74 do
        local d1, d2 = ms.bossDef(ROY.hiddenStage(1, k)), ms.bossDef(ROY.hiddenStage(2, k))
        if not d1 and not d2 then break end
        if d1 then rows[#rows + 1] = { ROY.hiddenStage(1, k), "隐藏 Boss", "HIDDEN BOSS" } end
        if d2 then rows[#rows + 1] = { ROY.hiddenStage(2, k), "隐藏 Boss", "HIDDEN BOSS" } end
    end
    return rows
end
-- 场上还有没打死的隐藏 Boss：返回它的阶段号，没有 nil
function ROY.hiddenAlive()
    local ms = BOX__.services and BOX__.services.mobs
    for _, d in pairs(ms and ms.defs or {}) do
        if d.boss and not d.comp and not d.placeholder and not d.dead and ROY.hiddenPhase(d.stage) then return d.stage end
    end
    return nil
end
-- 普通 Boss（不是湮灭、不是隐藏、不是"附近"那种）打死了几只，按共享名单数
function ROY.normalsKilled()
    local ms = BOX__.services and BOX__.services.mobs
    local n = 0
    for _, d in pairs(ms and ms.defs or {}) do
        if d.boss and not d.comp and not d.placeholder and d.dead and d.stage ~= "near" and not ROY.isFinalStage(d.stage) and not ROY.hiddenPhase(d.stage) then n = n + 1 end
    end
    return n
end
function ROY.finalsKilled()
    local ms = BOX__.services and BOX__.services.mobs
    local n = 0
    for _, d in pairs(ms and ms.defs or {}) do
        if d.boss and not d.comp and not d.placeholder and d.dead and ROY.isFinalStage(d.stage) and not ROY.hiddenPhase(d.stage) then n = n + 1 end
    end
    return n
end
function ROY.hiddenRec(i)
    for _, b in ipairs(ROY.bossList()) do if b.id == ROY.HIDDEN_IDS[i] then return b end end
    return nil
end
-- 排第 k 次隐藏 Boss 的第 i 阶段（固定在 ROY.HIDDEN_AT）；同一阶段号只排一次
function ROY.hiddenSpawn(i, k, why)
    local rec = ROY.hiddenRec(i)
    if not rec then out("!! 庞镇生存（隐藏 Boss）：名单里没有 %s，排不了", tostring(ROY.HIDDEN_IDS[i])); return false end
    local stage = ROY.hiddenStage(i, k)
    local at = { x = ROY.HIDDEN_AT.x, y = ROY.HIDDEN_AT.y, z = ROY.HIDDEN_AT.z, yaw = ROY.HIDDEN_AT.yaw }
    local ok, r = pcall(function() return BOX__.services.boss.request(stage, myPid(), rec, at) end)
    out("庞镇生存（隐藏 Boss）：%s → 排第 %d 次 %s（%s）@ (%.0f, %.0f, %.0f)：%s", tostring(why), k, rec.name, stage, at.x, at.y, at.z,
        ok and (r and "排上了" or "没排上") or ("!! " .. tostring(r)))
    -- 出现的播报和标记走普通 Boss 那套（MARK.step 按 ROY.hiddenMarkRows 加行，人人都有）
    return ok and r and true or false
end
-- 12-22 用户"再加一条：同时满足杀死 20 只普通 Boss 和 3 只湮灭 Boss"：第 k 次要 湮灭 ≥ 3k 且 普通 ≥ 20k，哪样后到就在那一只被打死时出。
-- 第 k 次是不是"这一只打死的时候到的"按打死前后比（共享名单数，谁打死都一样）；到了的时候场上还有隐藏左殇 = 这一轮作废，之后也不补
ROY.HIDDEN_NORMALS = 20
function ROY.hiddenDue(finals, normals)
    return math.min(finals // ROY.HIDDEN_EVERY, normals // ROY.HIDDEN_NORMALS)
end
-- 打死 Boss 的那个人调（onBossLoot 里）：stage 是原始阶段名
function ROY.hiddenAfterKill(stage, rec)
    if not ROY.hiddenOn() then return end
    local ph, k = ROY.hiddenPhase(stage)
    if ph == 1 then ROY.hiddenSpawn(2, k, "一阶段被打死，原地出二阶段"); return end
    if ph then return end
    local fin = ROY.isFinalStage(stage)
    local f, nn = ROY.finalsKilled(), ROY.normalsKilled()
    local after = ROY.hiddenDue(f, nn)
    local before = ROY.hiddenDue(f - (fin and 1 or 0), nn - (fin and 0 or 1))
    out("庞镇生存（隐藏 Boss）：已打死 湮灭 Boss %d 只 / 普通 Boss %d 只（每 %d 只湮灭 + %d 只普通出一次，已到 %d 次）", f, nn,
        ROY.HIDDEN_EVERY, ROY.HIDDEN_NORMALS, after)
    if after <= before or after < 1 then return end
    local alive = ROY.hiddenAlive()
    if alive then      -- 12-22 用户"这一轮作废"：场上还有没打死的隐藏左殇（一 / 二阶段都算）就不刷，这一轮不再补
        out("庞镇生存（隐藏 Boss）：第 %d 次条件到了，但场上还有隐藏 Boss（%s）没打死，这一轮作废", after, alive)
        return
    end
    ROY.hiddenSpawn(1, after, string.format("湮灭 Boss %d 只 + 普通 Boss %d 只", f, nn))
end

function ROY.onBossLoot(eid, recipient, rec, stage)
    if recipient ~= myPid() then return true end
    local okH, eH = pcall(ROY.hiddenAfterKill, stage, rec)
    if not okH then out("!! 庞镇生存（隐藏 Boss）：%s", tostring(eH)) end
    local hph = ROY.hiddenPhase(stage)
    if hph == 1 then      -- 一阶段：不算分、不掉落，二阶段打完一起给
        ROY.kills = ROY.kills + 1
        if ctx.notice then ctx.notice(T("击败隐藏 Boss 一阶段", "HIDDEN BOSS PHASE 1 DOWN"), T("第二阶段降临", "PHASE 2 INCOMING"), 3.0) end
        return true
    end
    if ROY.isFinalStage(stage) then stage = "final" end      -- 12-03 无限：第 11 / 22 / … 个按湮灭 Boss 算分 / 掉落
    ROY.kills = ROY.kills + 1
    ROY.myKills = ROY.myKills or { b = 0, e = 0, m = 0 }; ROY.myKills.b = ROY.myKills.b + 1      -- 12-11 挑战排行榜
    local pts = 0
    if ROY.bossScore then local okS, n = pcall(ROY.bossScore, stage, eid); pts = okS and tonumber(n) or 0 end      -- 普通 Boss ROY.SCORE_BOSS、湮灭 Boss ROY.SCORE_FINAL
    local lootSummary
    if ROY.KIT_LOOT and KIT then
        local _, _, summary
        if hph == 2 and KIT.hiddenDrop then _, _, summary = KIT.hiddenDrop() else _, _, summary = KIT.bossDrop(stage, rec) end
        lootSummary = summary
    end      -- 12-01：带上 Boss 记录（一到三档按它查自己的兵器）
    -- 11-30 用户：Boss 只掉三种天赋材料（黑石 / 杀气琥珀碎片 / 记忆之花）——在庞镇存档里打死 Boss 点亮一条链的下一个节点
    -- 11-30 用户第二版单子：Boss 掉黑石 / 杀气琥珀 / 大型记忆之花这三样道具（KIT.bossDrop），不再直接点亮天赋链
    local drop = (not (KIT and KIT.NATIVE) and SAVE and SAVE.inRoyale() and SAVE.bossCollectible) and SAVE.bossCollectible() or nil
    if ctx.notice then
        local sub = rec.name or "?"
        if pts > 0 then sub = sub .. string.format(T(" · +%d 分", " · +%d PTS"), pts) end
        if drop then sub = sub .. " · " .. tostring(drop.name) .. " +1" end
        local title = hph == 2 and T("击败隐藏 Boss", "HIDDEN BOSS DEFEATED") or stage == "final" and T("击败湮灭 Boss", "FINAL BOSS DEFEATED") or T("击败 Boss", "BOSS DEFEATED")
        if lootSummary then
            ctx.notice(title .. " · " .. sub, lootSummary, 3.0)
        else
            ctx.notice(title, sub, 3.0)
        end
    end
    return true
end

local function onKill(ch, rec)
    -- Shared bosses are settled only by authenticated authority + durable award ACK.
    if rec.boss then return end
    -- 共享怪（pbz_royale_mobsync.lua）：击杀 / 掉落由房主确认后在 ROY.onMobKill 给，这里不再给
    local okA, a0 = pcall(function() return ch:GetAddress() end)
    if okA and BOX__.services and BOX__.services.mobs and BOX__.services.mobs.owns(a0) then return end
    -- 局内背包版（docs/ROYALE_KIT.md §3）：60% 只给强化石 / 25% 1 件 / 10% 2 件 / 5% 3 件；每件 50% 药 / 25% 兵器 / 25% 饰品；
    -- 精英（自己刷的 tier 3）多给一件
    ROY.kills = ROY.kills + 1
    local addr
    pcall(function() addr = ch:GetAddress() end)
    local elite = addr and MOB.elite[addr] or false
    if elite then MOB.elite[addr] = nil end
    ROY.myKills = ROY.myKills or { b = 0, e = 0, m = 0 }
    if elite then ROY.myKills.e = ROY.myKills.e + 1 else ROY.myKills.m = ROY.myKills.m + 1 end
    if KIT and KIT.live then KIT.mobDrop(elite and 1 or 0) end
end

-- 刷出请求不是立刻有 actor：把 AISpawner.SpawnedAI 绑定到事件记录，死亡时才知道它是挑战 / 湮灭 Boss。
-- 敌人死亡轮询：只认 100 米内、本机世界里的 NPC。Boss 用事件绑定 + 类名对表。
local function isBossActor(actor)
    local addr
    pcall(function() addr = actor:GetAddress() end)
    if addr and ROY.bossByAddr[addr] then return ROY.bossByAddr[addr] end
    local cls
    pcall(function() cls = actor:GetClass():GetFName():ToString() end)
    if type(cls) ~= "string" then return nil end
    cls = cls:gsub("_C$", "")
    for _, b in ipairs(DATA.BOSSES or {}) do
        if b.cls == cls or cls:find(b.cls, 1, true) then return { rec = b, kind = "roam" } end
    end
    return nil
end

-- 12-21 用户"按耗时改"：实测 3 ms/秒、多半花在反复读 100 多个友好 NPC（村民）的位置上。游戏自带的敌对怪一出现就被
-- HIDE.step 删掉（不算击杀），模组的怪 / Boss / 召唤物这里本来就跳过 → 新号模式下它给不出任何掉落，默认关；
-- 要恢复（比如以后有不删自带怪的模式）改 ROY.POLL_NATIVE = true
ROY.POLL_NATIVE = false
local function pollEnemies(tn)
    if not ROY.POLL_NATIVE then return end
    if tn - ROY.lastPoll < POLL_SEC then return end
    local npcs = npcList(tn)
    if not npcs then return end      -- 这一帧已经有别的全图扫描：下一帧再来
    ROY.lastPoll = tn
    local p1, l = ROY.here()
    if not l then return end
    for _, ch in ipairs(npcs) do
        local addr
        pcall(function() if valid(ch) then addr = ch:GetAddress() end end)
        local rec = addr and ROY.enemies[addr]
        -- 11-24 卡顿：每秒把全世界的 NPC 都读一遍位置 / 血量，打死的也读；越打 NPC 越多。已经结算过的直接跳过
        if addr and not (rec and rec.done) then
            local at
            pcall(function() at = ch:K2_GetActorLocation() end)
            if at and dist2(at, l) < 8000.0 * 8000.0 then
                local hp
                pcall(function() hp = tonumber(ch.AttributeSetBase.Health.CurrentValue) end)
                local dead = (hp ~= nil and hp <= 0)
                if not dead then pcall(function() dead = ch:IsDead() == true end) end
                if not rec then
                    local b = isBossActor(ch)
                    rec = { dead = dead, done = dead, boss = b and b.rec or nil, kind = b and b.kind or nil }
                    -- 12-02：模组怪召出来的（驯犬客的狗）不算击杀、不给掉落
                    if not dead and ROY.summonerOf and ROY.summonerOf(ch) then rec.done, rec.native = true, true end
                    ROY.enemies[addr] = rec
                elseif dead and not rec.dead then
                    rec.dead = true
                    if not rec.done then
                        rec.done = true
                        onKill(ch, rec)
                    end
                elseif not dead then
                    rec.dead = false
                end
            end
        end
    end
end

return haveTiers, participant, playing, livingParticipant, participantIds, memberIds, member, transferEnabled, bellRestore, SAVEBTN, ESCLOAD, kitBegin, spawnerId, dist2, spawnNearSpawn, MOB, spawnChallenge, spawnFinal, isBossActor, pollEnemies, ensureServices, saveIdentity
end
