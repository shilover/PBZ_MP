-- pbz_royale_setup.lua —— 从 pbz_royale.lua 原样搬出来的一段：开局数据：刷怪点 / Boss 池 / 四档难度表接线（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp = P__.ctx, P__.mp
local out = (ctx and ctx.out) or function() end
local T = (ctx and ctx.T) or function(zh, _) return zh end
local now = (ctx and ctx.now) or os.clock
local G = (ctx and ctx.G) or {}
local getP1 = G.getP1 or (ctx and ctx.getP1) or function() return nil end
local valid = G.valid or function(obj)
    if obj == nil then return false end
    local ok, result = pcall(function() return obj:IsValid() end)
    return ok and result == true
end
local ensureServices, saveIdentity

-- 11-29 开发时记的点 + 游戏自带刷怪器（tools/gen_royale_points.py 生成）：共享怪物（pbz_royale_mobsync.lua）的刷新点
local okP, POINTS = pcall(require, "pbz_royale_points")
local okD, DATA = pcall(require, "pbz_royale_data")
if not okD or type(DATA) ~= "table" then
    DATA = { WORLD = "PBZ_Pangzhen_WP", SPAWNS = {}, BOSSES = {}, WEAPONS = {}, SHACHI = {}, ACCS = {} }
    out("!! 庞镇生存：pbz_royale_data.lua 读不到，缺数据时禁止开局")
end
-- 11-30 用户："这个 boss 好像骑在马上，但是马没刷出来，而且他是一个精英怪，不是 boss"（巨锤客：万钧）。
-- 精英 / 骑马的不进 Boss 池（名字带 Elite 的两个暴徒也是精英）
local BOSS_EXCLUDE = { BP_Monster_WanJun_JinGua = true, BP_Monster_MobMan_Elite = true, BP_Monster_MobMan_Elite_Sword = true }
do
    local keep = {}
    for _, b in ipairs(DATA.BOSSES or {}) do if not BOSS_EXCLUDE[b.id] then keep[#keep + 1] = b end end
    DATA.BOSSES = keep
end

-- 12-01 四档难度（docs/ROYALE_TIERS.md）：数据表 pbz_royale_tiers.lua（tools/gen_royale_tiers.py 生成）+ 纯逻辑 pbz_royale_tier.lua。
-- 数据表读不到：怪 / Boss 名单退回 pbz_royale_data.lua 的旧名单、不设原版等级、掉落照旧（日志带 !!）
local okTD, TIERS_DATA = pcall(require, "pbz_royale_tiers")
if not okTD or type(TIERS_DATA) ~= "table" then
    out("!! 庞镇生存（难度）：pbz_royale_tiers.lua 读不到（%s），四档难度只有名字，名单 / 掉落照旧", tostring(TIERS_DATA))
    TIERS_DATA = nil
end
-- 12-17 用户"英文版 Boss 名字还是中文"：游戏 Game.locres 里同一文本键的英文名（pbz_royale_names_en.lua）
local okNE, NAMES_EN = pcall(require, "pbz_royale_names_en")
if not okNE or type(NAMES_EN) ~= "table" then NAMES_EN = {} end
local okTR, mkTier = pcall(require, "pbz_royale_tier")
local TIER = okTR and type(mkTier) == "function" and mkTier(TIERS_DATA) or nil
if not TIER then out("!! 庞镇生存（难度）：pbz_royale_tier.lua 读不到（%s）", tostring(mkTier)) end

local ROY = {
    on = false,
    isOut = false,
    cleared = false,
    placed = false,
    startAt = nil,
    challengeAt = {},
    finalAt = nil,
    finalSpawned = false,
    outPids = {},
    kills = 0,
    stats = {},
    spawned = {},       -- spawnerId -> { at, kind, owner }
    bossActors = {},    -- { rec, kind, owner, spawner }，刷出后由 trackBosses 绑定 actor
    bossByAddr = {},    -- actor addr -> { rec, kind }
    enemies = {},       -- actor addr -> { dead, boss, done }
    bellSnap = nil,
    bellAt = 0,
    lastPoll = 0,
    lastNear = 0,
    lastBeat = 0,
    lastNotice = 0,
    xfer = {},          -- transferId -> true（胜者：已入包）
    xferAck = {},       -- transferId -> true（败者：已移除）
    pendingXfer = {},   -- transferId -> 发送时的配装快照（败者回执时按这份移除）
    xferSeq = 0,
    ledger = {},        -- pid -> { items = n, dust = n }
}

local RUN_SEC, CHALLENGE_SEC, FINAL_SEC = 1200, 180, 900
-- 11-24 用户：Boss 统一刷新，每 3 分钟一个；场地不限原 Boss（镇上 12 个出生点钟），一个场地同时只能有一个 Boss。
-- 第 15 分钟那个就是湮灭 Boss（击败离开战场），其余是普通 Boss（challenge1..N）。
-- 12-01 用户四档难度单子（docs/ROYALE_TIERS.md §2，四档都改）：3 / 6 / 9 / 12 分钟各一个本档的非守关 Boss，15 分钟湮灭 Boss，18 分钟那个去掉
ROY.WAVE_SEC = CHALLENGE_SEC
ROY.CHALLENGES = 10      -- 12-01 用户：普通 Boss 固定每 3 分钟一个、最多 10 个（= 点位 11 个留一个给湮灭 Boss），之后的时间留给玩家 PvP
-- 怪物 / Boss 显示名：英文界面用游戏自己的英文名，查不到照旧中文
function ROY.dispName(zh)
    if zh == nil then return nil end
    return T(zh, NAMES_EN[zh] or zh)
end
function ROY.waveTimes(t0)
    local t = {}
    if ROY.infinite and ROY.infinite() then return t end      -- 12-03 无限时长：不排固定时间表，按 3 分钟一跳现排（ROY.infStep）
    local wave, final = ROY.waveSec(), ROY.finalSec()      -- 12-01 对局时长可调：20 分钟 = 3 分钟一个 / 15 分钟通关（原来的）
    local at = wave
    while at < final - 1 and #t < ROY.CHALLENGES do
        t[#t + 1] = t0 + at
        at = at + wave
    end
    return t
end
local POLL_SEC, NEAR_R, NEAR_SEC, NEAR_WAKE = 1.0, 20000.0, 20.0, 8      -- 11-24：100 米 / 30 秒 / 4 个 → 200 米 / 20 秒 / 8 个
local COL_ORANGE = { R = 255, G = 168, B = 48, A = 255 }
local COL_WHITE = { R = 235, G = 235, B = 235, A = 255 }
local COL_GREEN = { R = 110, G = 230, B = 140, A = 255 }
local COL_RED = { R = 255, G = 96, B = 96, A = 255 }
local COL_GRAY = { R = 165, G = 165, B = 165, A = 255 }      -- 12-03 右下玩家列表：已退出这局的

local function myPid() return (mp.myPid and mp.myPid()) or 0 end
local function myMap()
    local cache = ROY.stepMap
    if cache and cache.generation == ROY.worldGen and cache.name then return cache.name end
    -- 12-08 §520 1b 基础包有同一帧只读一次的地图名（mp.myMap）就用它；没有 = 照旧现读
    local name = (mp.myMap and mp.myMap()) or (mp.mapName and mp.mapName()) or nil
    if cache and name and name ~= "?" then cache.generation, cache.name = ROY.worldGen, name end
    return name
end
local function rule() return mp.rule or {} end
local function fmt(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end
local function safe(fn, ...)
    local ok, result = pcall(fn, ...)
    if not ok then out("!! 庞镇生存：%s", tostring(result)) end
    return ok and result ~= false, result
end
local function findAll(cls)
    if G.findAll then return G.findAll(cls) end      -- 12-08 §521 2c 基础包适配层同一份（老基础包没有 = 下面照旧）
    local ok, list = pcall(FindAllOf, cls)
    return ok and list or {}
end
-- 12-01 卡顿：全图扫描（FindAllOf 一类）每帧最多做一项。剧情 / 门 / 钟 / 自带怪几个 5 秒、2 秒、1 秒的定时以前从同一刻清零，
-- 总在同一帧一起跑；现在到点了但这一帧已经有别的扫描，就顺延到下一帧（定时不记，下一帧接着到点）。
-- HEAVY.force = true（加载时清理一口气全做）时不拦
-- 排队：被顺延的记下从哪一帧开始等（wait[名字] = { since, req }），之后先让等得最久的做，免得排在后面的一项一直轮不到；
-- 两帧没再来要的（条件变了，不用做了）不算在排队里
-- 12-03 摊开（用户站着不动 1% low 只有 20：模组定时活儿——怪物采样 / 状态检查 / 扫描、门、5 秒世界检查——会挤在同一帧）：
-- 这些定时活儿也走这个名额，一帧只做一项；基础包这一帧要发状态包（发包帧，~10 ms）时整帧让开，但不连续让两次（防一直撞上）；
-- 一项等了 SPREAD_FORCE 帧还没轮到就照做（不让定时拖太久）
local HEAVY = { frame = 0, used = -1, force = false, skipped = 0, inStep = false, wait = {},
    sendBlock = false, blockedAt = -10, sendYield = 0, forced = 0, SPREAD_FORCE = 6, SEND_YIELD = true }
ROY.HEAVY = HEAVY
local function heavyOk(name)
    if HEAVY.force or not HEAVY.inStep then return true end      -- 只管主循环里的；别处直接调（加载时清理、开发工具）不拦
    -- 12-08 基础包有共用的一帧一个名额（SPREAD）就走它：和基础包自己的定时活儿（饰品 / 标准数值复查、配装采样、替身 Buff 栏）
    -- 抢同一个名额，不会两边各做一项叠在一帧；老基础包没有 = 照旧用下面自己的排队
    if mp and mp.spreadOk then
        local ok, why = mp.spreadOk("里武林·" .. name)
        if not ok then
            HEAVY.skipped = HEAVY.skipped + 1
            if why == "send" then HEAVY.sendYield = HEAVY.sendYield + 1 end
        elseif why == "forced" then
            HEAVY.forced = HEAVY.forced + 1
        end
        return ok
    end
    local me = HEAVY.wait[name]
    if me and me.req < HEAVY.frame - 1 then HEAVY.wait[name], me = nil, nil end      -- 上次排队后没再来要过：旧的不算
    local function defer()
        if me then me.req = HEAVY.frame else HEAVY.wait[name] = { since = HEAVY.frame, req = HEAVY.frame } end
        HEAVY.skipped = HEAVY.skipped + 1
        return false
    end
    if me and HEAVY.frame - me.since >= HEAVY.SPREAD_FORCE then      -- 等太久了：这一帧照做（不占名额判断）
        HEAVY.wait[name] = nil
        HEAVY.used = HEAVY.frame
        HEAVY.forced = HEAVY.forced + 1
        return true
    end
    if HEAVY.sendBlock then HEAVY.sendYield = HEAVY.sendYield + 1; return defer() end
    if HEAVY.used == HEAVY.frame then return defer() end
    for n, w in pairs(HEAVY.wait) do
        if w.req < HEAVY.frame - 1 then HEAVY.wait[n] = nil      -- 不再来要了
        elseif n ~= name and w.since < (me and me.since or HEAVY.frame) then return defer() end
    end
    HEAVY.wait[name] = nil
    HEAVY.used = HEAVY.frame
    return true
end
-- 自带怪轮询（1 秒）和清自带怪（2 秒）以前各扫一遍全部 NPC：共用一份，1 秒内的直接拿；过期了要重扫也占这一帧的扫描名额
local NPCS = { at = -1e9, list = {}, gen = nil }
ROY._heavyOk = heavyOk      -- 测试用
local function npcList(tn)
    -- 12-08 §521 2c 基础包有按世界代号的共享扫描缓存（mp.world.scan）就用它：1 秒内直接拿，要重扫先占这一帧的扫描名额；
    -- 换图（基础包加载钩子）/ 读档前（ROY.dropWorldRefs 也让基础包 +1）自动过期。老基础包没有 = 下面照旧自己缓存
    local W = mp and mp.world
    if W and W.scan then return W.scan("PBZCharacter_NPC", 1.0, tn, function() return heavyOk("npcs") end) end
    if NPCS.gen == ROY.worldGen and tn >= NPCS.at and tn - NPCS.at < 1.0 then return NPCS.list end
    if not heavyOk("npcs") then return nil end
    NPCS.list, NPCS.at, NPCS.gen = findAll("PBZCharacter_NPC"), tn, ROY.worldGen
    return NPCS.list
end
function ROY.npcForget()
    NPCS.list, NPCS.at, NPCS.gen = {}, -1e9, nil
    local W = mp and mp.world
    if W and W.scanForget then W.scanForget("PBZCharacter_NPC") end      -- §521 共享缓存那份也扔
end
-- 12-01 用户选"用地图块数量"：门 / 宝箱 / 钟 / 自带怪会随走动流式加载出来，以前按 2 / 5 秒定时全图扫；
-- 现在每秒读一次世界已加载的地图块数（UWorld.Levels，读一个数很便宜），变了 = 有新地块进来（或卸掉），稳 STREAM_SETTLE 秒后才扫；
-- 兜底 STREAM_FALLBACK 秒扫一次。读不到块数（没有 UEHelpers / 读失败）就照旧按原来的间隔
-- 12-08 §521 2c 块数记录 / 该不该扫的规则挪到基础包（mp.world.stream / streamStep / streamDue，秒数仍是下面这几个）；老基础包没有 = 照旧自己记
local WSTR = mp and mp.world and mp.world.streamStep and mp.world or nil
local STREAM = WSTR and WSTR.stream or { gen = 0, n = nil, at = -1e9, readAt = -1e9, changes = 0, ok = false }
ROY.STREAM = STREAM
ROY.STREAM_READ_SEC, ROY.STREAM_SETTLE, ROY.STREAM_FALLBACK = 1.0, 0.5, 30.0
function ROY.levelCount()
    if ROY.levelCountFn then return ROY.levelCountFn() end
    local p1 = ROY.here and ROY.here() or nil      -- 12-21：给自己角色，适配层从它取世界（不走 UEHelpers 的全局搜索）
    if G.levelCount then return G.levelCount(p1) end      -- 12-08 §521 2c 适配层同一份
    local okU, UEH = pcall(require, "UEHelpers")
    if not okU or type(UEH) ~= "table" or type(UEH.GetWorld) ~= "function" then return nil end
    local n
    pcall(function() local w = (p1 and p1:GetWorld()) or UEH.GetWorld(); if valid(w) then n = w.Levels:GetArrayNum() end end)
    return tonumber(n)
end
function ROY.streamStep(tn)
    if WSTR then return WSTR.streamStep(tn, ROY.STREAM_READ_SEC, ROY.levelCount) end
    if tn >= STREAM.readAt and tn - STREAM.readAt < ROY.STREAM_READ_SEC then return end
    STREAM.readAt = tn
    local n = ROY.levelCount()
    STREAM.ok = n ~= nil
    if n and n ~= STREAM.n then
        if STREAM.n then STREAM.changes = STREAM.changes + 1 end
        STREAM.n, STREAM.gen, STREAM.at = n, STREAM.gen + 1, tn
    end
end
function ROY.streamForget()
    if WSTR then return WSTR.streamForget() end
    STREAM.n, STREAM.readAt = nil, -1e9
end      -- 换世界：块数从头记
-- 这项扫描该不该做（at = 上次做的时刻，seen = 上次做时的块数代号，oldSec = 原来的间隔）
-- 12-01 23:38 跑动实测：跑起来块数几乎每秒都变（±1–60，4678–4977），块数不变时末尾几块也换了 → 光看"变了"跑动中会比原来扫得更勤。
-- 所以：至少隔 oldSec（和原来一样），并且块数变过才扫；站着 / 原地打架块数不变就不扫，兜底 STREAM_FALLBACK 秒
local function streamDue(at, seen, tn, oldSec)
    if WSTR then return WSTR.streamDue(at, seen, tn, oldSec, ROY.STREAM_SETTLE, ROY.STREAM_FALLBACK) end
    at = at or -1e9
    if tn < at then return true end      -- 时钟倒退（换世界）
    if tn - at < oldSec then return false end
    if not STREAM.ok then return true end      -- 读不到块数：照原来的间隔
    if seen ~= STREAM.gen and tn - STREAM.at >= ROY.STREAM_SETTLE then return true end
    return tn - at >= ROY.STREAM_FALLBACK
end
-- 12-01 卡顿：主循环里好几项各自读一遍自己的位置；同一帧只读一次（HEAVY.frame 每帧 +1）
local HERE = { frame = -1 }
function ROY.here()
    -- 只在主循环里按帧缓存；开发预览循环等在主循环外调的每次现读
    if HEAVY.inStep and HERE.frame == HEAVY.frame and HERE.p1 and valid(HERE.p1) then return HERE.p1, HERE.l end
    -- 12-08 §520 1b 基础包有按帧缓存的自己角色 + 位置（mp.here，PROF.fno）就用它：和基础包驱动、多人同一帧共用一次读；
    -- 没有（老基础包）= 照旧自己读、按 HEAVY.frame 缓存
    if mp.here then
        local p1, l = mp.here()
        if HEAVY.inStep then HERE.frame, HERE.p1, HERE.l = HEAVY.frame, p1, l end
        return p1, l
    end
    local p1 = getP1()
    local l
    if p1 and valid(p1) then pcall(function() l = p1:K2_GetActorLocation() end) else p1 = nil end
    HERE.frame, HERE.p1, HERE.l = HEAVY.frame, p1, l
    return p1, l
end
local function idOk(s) return type(s) == "string" and s:match("^[%w_]+$") ~= nil end

-- ---------------------------------------------------------------- 局内背包（docs/ROYALE_KIT.md）
-- 开局只有木剑 + 3 次药；掉落 / 强化 / PvP 缴获都只进局内背包（临时配装），不碰真背包和存档。
local ACC_NAME, ACC_IDS = {}, {}
for _, a in ipairs(DATA.ACCS or {}) do ACC_NAME[a.id] = a.name; ACC_IDS[#ACC_IDS + 1] = a.id end
-- 显示名（kind = weapon / shachi / accessory / medicine；12-21 遗物拾取提示也用）
function ROY.itemName(kind, id)
    if kind == "accessory" then return ROY.dispName(ACC_NAME[id]) or id end      -- 12-17：英文界面显示英文名
    if kind == "medicine" then return ROY.dispName(ROY.MED_NAME and ROY.MED_NAME[id]) or id end   -- 12-17：药以前没有名字表，显示的是内部编号
    return ROY.dispName((DATA.NAMES or {})[id]) or id
end
local ACC_POOL = ACC_IDS
-- 12-17：药的中文名（catalog.json，17 种全）；英文界面由 ROY.dispName 按中文名查 pbz_royale_names_en
ROY.MED_NAME = {
    Hulu = "药葫芦", GuiShen = "归神汤", RongQi = "容器维护液体", NingFengDan = "凝锋丹",
    Medicine_Duration = "慈花甘露", Medicine_Recover = "不尽水", Medicine_ResistanceElement = "青蛇药剂",
    Medicine_Interrupt = "幽冥鬼药", Medicine_ShachiAttack = "杀气溶血催化剂", Medicine_AdditionalRecover = "济生神药",
    KuYe = "苦叶露", Kuye = "苦叶露", FeiJiu = "沸酒酿", Medicine_Ghost = "幻体灵药", Medicine_Element = "法事药酒",
    Medicine_UltimateCharge = "长生饮", JinJiHeJi = "禁忌合剂", Medicine_Attack = "悲鸣药",
}
local okK, mkKit = pcall(require, "pbz_royale_kit")
local KIT_G = setmetatable({
    -- 11-29：背包子系统 HasWeapon(ID, 是主武器)；新号开局看看有没有木剑
    hasWeapon = function(id)
        local ok, r = pcall(function()
            local b = FindFirstOf("PBZBackPackSubsystem")
            if not (b and b:IsValid()) then return nil end
            return b:HasWeapon(FName(id), true) == true
        end)
        if ok then return r end
        return nil
    end,
}, { __index = G })
local KIT = okK and type(mkKit) == "function" and mkKit({
    G = KIT_G, out = out, T = T,
    notice = function(a, b, sec) if ctx.notice then ctx.notice(a, b, sec) end end,
    file = ctx.royaleKitPath or (ctx.mpFile and (ctx.mpFile .. ".royale-kit")),
    ledger = ctx.royaleRestorePath or (ctx.mpFile and (ctx.mpFile .. ".royale-restore")),
    io = ctx.royaleKitIo,
    pools = { weapon = DATA.WEAPONS or {}, shachi = DATA.SHACHI or {}, accessory = ACC_POOL },
    accIds = ACC_IDS,
    owned = function(kind, id)
        local s = ensureServices and ensureServices()
        if not s then return nil end
        local ok, r = pcall(function() return s.engine.inventory().owned(kind, id) end)
        if not ok then return nil end
        return r      -- 12-10：别写 ok and r or nil，r = false（没有）会被变成 nil（读不到）
    end,
    itemName = function(kind, id) return ROY.itemName(kind, id) end,
    dispName = function(zh) return ROY.dispName(zh) end,
    grant = function(kind, id, n) return ROY.grantLocal and ROY.grantLocal(kind, id, n or 1) end,      -- 新号模式：掉落直接进游戏背包
    -- 11-30 新号模式掉落（docs/ROYALE_KIT.md §6）：材料 / 黑石 / 记忆之花的数量、药有没有、尘埃、暗源、天赋
    count = function(id) return ROY.propCount and ROY.propCount(id) end,
    medOwned = function(id) return ROY.medOwned and ROY.medOwned(id) end,
    tierRemove = function() return TIER and TIER.POOL_REMOVE or {} end,      -- 12-22 隐藏 Boss 从全部兵器里挑时，各自 Boss 专属的不给
    dust = function(n) return ROY.addDust and ROY.addDust(n) end,
    spirit = function() return ROY.spiritAdd and ROY.spiritAdd(ROY.ELITE_SPIRIT, "掉落") end,
    talentHave = function() return ROY.talentHave and ROY.talentHave() end,
    talentApply = function(n) return ROY.talentSet and ROY.talentSet(n, true) end,
    -- 宝箱开出来 = 杀一只精英（11-30 用户）：精英那份暗源也给
    eliteSpirit = function(why, title, extra, sec) return ROY.eliteSpirit and ROY.eliteSpirit(why, title, extra, sec) end,
    talentRemove = function(n) return ROY.talentSet and ROY.talentSet(n, false) end,
    tierRule = function() return ROY.tierRule and ROY.tierRule() end,      -- 12-01 四档难度：一到三档的掉落规则
    attrKeep = function(why, onlyMissing) return ROY.attrRefresh and ROY.attrRefresh(why, onlyMissing) end,
}) or nil
if not KIT then out("!! 庞镇生存：局内背包模块读不到（%s）", tostring(mkKit)) end
ROY.KIT, ROY.KIT_LOOT = KIT, KIT ~= nil
-- 庞镇专属存档（pbz_royale_save.lua，11-30）：进庞镇读隐藏槽里的庞镇角色，退出读回真实进度
local okSV, mkSave = pcall(require, "pbz_royale_save")
local SAVE = okSV and type(mkSave) == "function" and mkSave({
    out = out, T = T,
    beforeTravel = function(level) if ROY.dropWorldRefs then ROY.dropWorldRefs("读档 " .. tostring(level)) end end,
    notice = function(a, b, sec) if ctx.notice then ctx.notice(a, b, sec) end end,
    file = ctx.royaleSavePath or (ctx.mpFile and (ctx.mpFile .. ".royale-save")),
    io = ctx.royaleSaveIo, ue = ctx.royaleSaveUe,
    -- 12-02：读档前把存档位置写成这局分到的出生点（只开局切进去时；已经到过出生点 / 还没分到就不给）
    spawnPos = function()
        if ROY.arrived or not ROY.spawnFor then return nil end
        local sp = ROY.spawnFor(myPid())
        if not (sp and sp.tele) then return nil end
        return { level = sp.level or DATA.WORLD, X = sp.X, Y = sp.Y, Z = sp.Z, yaw = sp.yaw, name = sp.name }
    end,
}) or nil
if not SAVE then out("!! 庞镇生存：专属存档模块读不到（%s）", tostring(mkSave)) end
ROY.SAVE = SAVE
-- 正在切存档（读档加载中）：碰世界里的东西都等加载完（11-30 切回时崩溃）
function ROY.loading() return SAVE ~= nil and SAVE.busy ~= nil and SAVE.busy ~= false end
ROY.POINTS = (okP and type(POINTS) == "table") and POINTS or nil      -- MOB_POINTS / BOSS_POINTS / GAME_SPAWNERS
if not ROY.POINTS then out("庞镇生存：pbz_royale_points.lua 读不到（只影响开发时记的点，不影响开局）") end

-- 宝箱（pbz_royale_chest.lua / docs/ROYALE_CHEST.md）：对局中开过的宝箱临时变回没开，开出来 = 杀一只精英的奖励（新号模式）；结束关回开过
local okC, mkChest = pcall(require, "pbz_royale_chest")
local CHEST = KIT and okC and type(mkChest) == "function" and mkChest({
    out = out, valid = valid, kit = KIT, world = DATA.WORLD,
    ident = G and G.ident, sameAddr = G and G.sameAddr,      -- 12-08 §521 2a 基础包适配层的对象身份（老基础包没有 = nil，宝箱用自己的）
    infinite = function() return ROY.infinite() end,
    findAll = function(cls) return findAll(cls) end,
    fname = function(s) return FName(s) end,
    playerLoc = function()
        local p1 = getP1()
        local l
        if p1 and valid(p1) then pcall(function() l = p1:K2_GetActorLocation() end) end
        return l
    end,
    dust = function()
        local p1, v = getP1(), nil
        if p1 and valid(p1) then pcall(function() v = tonumber(p1.ConsciousnessDust) end) end
        return v
    end,
    manager = function()
        local ok, m = pcall(FindFirstOf, "PBZLevelActorManager")
        return ok and m or nil
    end,
}) or nil
if KIT and not CHEST then out("!! 庞镇生存：宝箱模块读不到（%s）", tostring(mkChest)) end
ROY.CHEST = CHEST

-- 合作 / 对抗（pbz_royale_teams.lua，11-29 用户第 7 条）：房主设置、合作倒地等队友救、对抗只剩一队提示获胜
local okTm, mkTeams = pcall(require, "pbz_royale_teams")
local TEAMS = okTm and type(mkTeams) == "function" and mkTeams({
    mp = mp, out = out, T = T, now = now,
    notice = function(a, b, sec) if ctx.notice then ctx.notice(a, b, sec) end end,
    file = ctx.royaleModePath or (ctx.mpFile and (ctx.mpFile .. ".royale-mode")),
    io = ctx.royaleModeIo,
    outPids = function() return ROY.outPids end,
    isOut = function() return ROY.isOut == true end,
    bleedOut = function(why, killer) return ROY.deathBegin and ROY.deathBegin(killer, why) end,      -- 11-30：没人救 → 复活
    onCoopSet = function(on) return ROY.onCoopSet and ROY.onCoopSet(on) end,
}) or nil
if not TEAMS then out("!! 庞镇生存：合作 / 对抗模块读不到（%s），按对抗（各自为战）", tostring(mkTeams)) end
ROY.TEAMS = TEAMS

function ROY.active()
    local r = rule()
    return r.mode == "royale" and (r.st == "cd" or r.st == "fight" or r.st == "end")
end

-- ---------------------------------------------------------------- 出生点 / 地图
-- 出生点（11-24 查清根因，docs/ROYALE.md 第 8 行）：
--   以前的坐标来自 pbz_places.lua，那份表名字和坐标错了一行（名字键 Bell_SZ_0NN 配的是上一行的钟坐标）：
--   "老根头家"(-259416, 49062) 其实是 Bell_SZ_023 的坐标，DT_BellData 写着 MapID = HouJie（后街关卡），放进庞镇关卡就是悬空石块那片。
--   现在 tools/gen_royale_data.py 直接读游戏钟表 DT_BellData：只收 MapID = PangZhen（DT_MapData → PBZ_Pangzhen_WP）的 12 个钟，
--   落点 = TeleportTransform（敲钟传送时游戏放人的地方），开局走游戏自己的传送（G.travelTo）。
--   运行时钟表（engine.bellTable）只在第一次归位时核对一次，对不上写日志、不改出生点。
-- 名额 16 个（F11，累计不回收）但庞镇镇上只有 12 个钟：11-29 起主机每局洗牌分配（ROY.dealSpawns），钟分完了才复用
ROY.SLOTS = math.max(16, #DATA.SPAWNS)
function ROY.spawnRows() return DATA.SPAWNS end
local function bellCheck()
    if ROY.bellChecked then return end
    ROY.bellChecked = true
    local s = ensureServices and ensureServices()
    local eng = s and s.engine
    if not (eng and eng.bellTable) then return end
    local ok, tbl, info = pcall(eng.bellTable)
    if not ok or type(tbl) ~= "table" then
        out("庞镇生存（出生点）：核对游戏钟表没读到（%s），按生成的数据", tostring(ok and info or tbl))
        return
    end
    local bad = {}
    for _, sp in ipairs(DATA.SPAWNS) do
        local b = tbl[sp.key]
        if not b then bad[#bad + 1] = sp.key .. " 表里没有"
        elseif tostring(b.level or ""):lower() ~= tostring(sp.level or DATA.WORLD):lower() then
            bad[#bad + 1] = string.format("%s 关卡 %s", sp.key, tostring(b.level or b.map))
        elseif math.abs((b.x or 0) - sp.x) + math.abs((b.y or 0) - sp.y) + math.abs((b.z or 0) - sp.z) > 300 then
            bad[#bad + 1] = string.format("%s 传送点 (%.0f, %.0f, %.0f)", sp.key, b.x or 0, b.y or 0, b.z or 0)
        end
    end
    out("庞镇生存（出生点）：核对游戏钟表（%s）：%d 个出生点%s", tostring(info), #DATA.SPAWNS,
        #bad == 0 and "全对得上" or ("，!! 对不上：" .. table.concat(bad, "、") .. "（游戏更新了？重跑 tools/gen_royale_data.py）"))
end
local function spawnAt(index)
    local list = DATA.SPAWNS
    if not index or index < 1 or index > ROY.SLOTS or #list == 0 then return nil end
    local s = list[(index - 1) % #list + 1]
    return { X = s.x, Y = s.y, Z = s.z, x = s.x, y = s.y, z = s.z, yaw = s.yaw or 0.0, name = s.name, key = s.key, idx = index,
             level = s.level, tele = s.level ~= nil }
end

-- 旧的固定分配（参赛者按 pid 排序、第 N 个拿第 N 个钟）：现在只在客机等不到主机分配时兜底
local function legacySpawn(pid)
    local pids = {}
    for id in pairs(rule().parts or {}) do pids[#pids + 1] = id end
    table.sort(pids)
    if #pids == 0 then return spawnAt(pid) end
    for index, id in ipairs(pids) do if id == pid then return spawnAt(index) end end
    return nil
end

-- 11-29 用户："玩家分配的铃铛，每次都随机"：每局（epoch）由主机洗牌分配，经 ry|hs 发给大家，客机不自己随机。
--   · 牌堆 = 这局还没人用的钟洗乱；发完了（人比 12 个钟多）再把全部钟洗一遍接着发（这时才会复用）
--   · 中途进的人从牌堆继续发；已经分了的不再变
--   · ROY.spawnOf[pid] = 钟的序号（DATA.SPAWNS 下标）；ensureRound 换局时清空 → 每局重新随机
local function amHost() return mp.isHost and mp.isHost() == true end      -- isHost 在后面才定义
ROY.random = function(n) return math.random(n) end      -- 测试可替换
ROY.SPAWN_WAIT = 20.0      -- 客机开打后等主机分配这么久还没收到，才按旧的固定顺序兜底（日志带 !!）
ROY.spawnOf, ROY.spawnDeck = {}, {}
local function spawnPidOk(pid) return type(pid) == "number" and pid % 1 == 0 and pid >= 1 and pid <= 64 end
local function refillDeck()
    local n = #DATA.SPAWNS
    if n == 0 then return end
    local used, deck = {}, {}
    for _, b in pairs(ROY.spawnOf) do used[b] = true end
    for b = 1, n do if not used[b] then deck[#deck + 1] = b end end
    if #deck == 0 then for b = 1, n do deck[b] = b end end      -- 钟都分完了：全部再洗一遍（复用）
    for i = #deck, 2, -1 do
        local j = ROY.random(i)
        deck[i], deck[j] = deck[j], deck[i]
    end
    ROY.spawnDeck = deck
end
-- 主机：给还没分到钟的参赛者发钟；返回这次新发了几个
function ROY.dealSpawns(pids)
    if not amHost() or #DATA.SPAWNS == 0 then return 0 end
    local dealt, parts = 0, {}
    local list = pids
    if not list then
        list = {}
        for id in pairs(rule().parts or {}) do list[#list + 1] = id end
        table.sort(list)
    end
    for _, pid in ipairs(list) do
        if spawnPidOk(pid) and not ROY.spawnOf[pid] then
            if #ROY.spawnDeck == 0 then refillDeck() end
            local b = table.remove(ROY.spawnDeck)
            ROY.spawnOf[pid] = b
            dealt = dealt + 1
            parts[#parts + 1] = string.format("%d 号 → %d「%s」", pid, b, DATA.SPAWNS[b].name or "?")
        end
    end
    if dealt > 0 then
        ROY.dealAt, ROY.dealSt, ROY.dealEpoch = now(), rule().st, rule().modeEpoch
        out("庞镇生存（出生点）：主机随机分配铃铛：%s（牌堆还剩 %d；epoch %s / 局号 %s / 状态 %s）", table.concat(parts, "、"), #ROY.spawnDeck,
            tostring(rule().modeEpoch), tostring(rule().mid), tostring(rule().st))
        ROY.spawnDirty = true
    end
    return dealt
end
-- ry|hs 里的分配段 "pid:钟,pid:钟"
function ROY.spawnWire()
    local pids = {}
    for pid in pairs(ROY.spawnOf) do pids[#pids + 1] = pid end
    table.sort(pids)
    local parts = {}
    for _, pid in ipairs(pids) do parts[#parts + 1] = pid .. ":" .. ROY.spawnOf[pid] end
    return table.concat(parts, ",")
end
local function readSpawnWire(list)
    local got, changed = {}, {}
    for pidText, bText in (list or ""):gmatch("(%d+):(%d+)") do
        local pid, b = tonumber(pidText), tonumber(bText)
        if spawnPidOk(pid) and b >= 1 and b <= #DATA.SPAWNS then got[pid] = b end
    end
    for pid, b in pairs(got) do
        if ROY.spawnOf[pid] ~= b then
            changed[#changed + 1] = string.format("%d 号 → %d「%s」%s", pid, b, DATA.SPAWNS[b].name or "?",
                ROY.spawnOf[pid] and string.format("（原来 %d）", ROY.spawnOf[pid]) or "")
            ROY.spawnOf[pid] = b
        end
    end
    if #changed > 0 then
        table.sort(changed)
        out("庞镇生存（出生点）：收到主机分配的铃铛：%s", table.concat(changed, "、"))
    end
end

function ROY.spawnFor(pid)
    pid = tonumber(pid)
    if not spawnPidOk(pid) then return nil end
    local parts = rule().parts or {}
    if next(parts) ~= nil and not parts[pid] then return nil end
    if not ROY.spawnOf[pid] and amHost() and next(parts) ~= nil then ROY.dealSpawns() end
    local b = ROY.spawnOf[pid]
    if b then
        local sp = spawnAt(b)
        if sp then sp.slot = pid end
        return sp
    end
    if amHost() and next(parts) == nil then return spawnAt(pid) end
    -- 客机：等主机分配；开打 SPAWN_WAIT 秒还没收到才按旧的固定顺序兜底
    -- 11-30 双开实测：开局两边都在读庞镇存档，主机加载 50 多秒，客机自己的 20 秒先到 → 按旧顺序兜底、和主机发的钟不一样。
    -- 改成只数"主机有消息过来"的这段时间（主机停了 3 秒以上再回来就从回来那刻重数）；主机一直没消息就等到 SPAWN_WAIT × 4 才兜底
    local seen = ROY.fightSeenAt
    if amHost() or not seen then return nil end
    local tn = now()
    local heard = ROY.hostHeardAt and tn - ROY.hostHeardAt <= 3.0
    local from = math.max(seen, ROY.hostBackAt or seen)
    if not ((heard and tn - from >= ROY.SPAWN_WAIT) or tn - seen >= ROY.SPAWN_WAIT * 4) then return nil end
    if not ROY.spawnFallbackLogged then
        ROY.spawnFallbackLogged = true
        out("!! 庞镇生存（出生点）：开打 %.0f 秒没收到主机分配的铃铛（主机版本旧 / 消息丢了？），按旧的固定顺序", now() - seen)
    end
    return legacySpawn(pid)
end

function ROY.spawnPlan(pids)
    local ordered, seen, plan = {}, {}, {}
    for _, pid in ipairs(pids or {}) do
        if spawnPidOk(pid) and not seen[pid] then
            seen[pid] = true
            ordered[#ordered + 1] = pid
        end
    end
    table.sort(ordered)
    ROY.dealSpawns(ordered)
    for index, pid in ipairs(ordered) do
        local sp = ROY.spawnOf[pid] and spawnAt(ROY.spawnOf[pid]) or spawnAt(index)
        if sp then plan[pid] = sp end
    end
    return plan
end

-- 对局结束后切回真实存档还没完（等庞镇存档落盘 / 读真实进度 / 换自动存档）：返回提示；没在切 = nil
function ROY.leavingHint()
    if not SAVE then return nil end
    if SAVE.busy == "leave" or SAVE.lwait or (SAVE.post and SAVE.post.final == "real") then      -- 不看 state=leaving：重进游戏时可能残留
        return T("对局已结束 · 正在保存并切回原存档，请稍候（暂勿按 F1）", "MATCH OVER · SAVING AND SWITCHING BACK TO YOUR SAVE, PLEASE WAIT")
    end
    return nil
end
function ROY.canStart(parts)
    local lh = ROY.leavingHint()
    if lh then return false, lh end
    if SAVE and SAVE.trial then return false, T("登楼测试中，请先在登楼页返回原存档", "TOWER TEST RUNNING: GO BACK TO YOUR SAVE FIRST") end
    -- 12-11 用户"双人挑战要 2 人才开局"：人不够不开（全员确认那边也按 ROY.minPlayers 等人）
    local minN = ROY.minPlayers and ROY.minPlayers()
    if minN and type(parts) == "table" then
        local n = 0
        for _ in pairs(parts) do n = n + 1 end
        if n < minN then return false, string.format(T("双人挑战需 %d 人方可开局", "DUO CHALLENGE NEEDS %d PLAYERS"), minN) end
    end
    -- 12-24 队友是旧版：他那边不认难度，还会把成绩当正常档交上去
    if ROY.isChallenge() and TIER.easeOk(ROY.cfg.ease) > 1 and mp.peerCap and type(parts) == "table" then
        for pid in pairs(parts) do
            if pid ~= myPid() and not mp.peerCap(pid, "royale_ease") then
                return false, string.format(T("%s 的模组版本不支持此难度，请改回正常或更新", "%s'S MOD IS TOO OLD FOR DIFFICULTIES: USE NORMAL OR ASK FOR AN UPDATE"), mp.nameOf and mp.nameOf(pid) or tostring(pid))
            end
        end
    end
    if #DATA.SPAWNS == 0 or #DATA.BOSSES == 0 then
        return false, T("玩法数据缺失，无法开局", "ROYALE DATA MISSING")
    end
    -- 11-24 用户："无论在哪张地图，都可以开启并传送"：不再要求先到庞镇主图，开局每人自己走游戏传送去出生点（placeMe）
    local s = ensureServices()
    if not s or not s.journal.healthy() then
        return false, T("对局记录不可用，无法开局", "ROYALE JOURNAL UNAVAILABLE")
    end
    local identity = saveIdentity()
    if not identity then return false, T("无法确认当前存档身份", "SAVE IDENTITY UNAVAILABLE") end
    if not s.engine.inventory().ready() then return false, T("背包读写接口不可用", "INVENTORY UNAVAILABLE") end
    if not KIT then return false, T("局内背包模块未载入", "RUN-KIT MODULE MISSING") end
    if not s.transfer.audit() then return false, T("存档对账尚不可用", "RECONCILIATION UNAVAILABLE") end
    for _, record in ipairs(s.transfer.pending()) do
        if record.ownerKey == identity and record.phase == "review" then
            return false, T("请先核对未决战利品事务", "LOOT RECONCILIATION REQUIRED")
        end
    end
    return true
end

-- 开局去出生点：走游戏自己的敲钟传送（G.travelTo = PBZSaveLoadSubsystem:TeleportTo：游戏加载那片地形、把人放在钟的传送点）。
--   · 游戏传送会先自动存档，而这时局内配装（木剑 / 卸饰品 / 药量）已经换上：只在 DIF 的对局否决存档进去了才传，
--     没进（DIF.veto 不是 true）就不传、直接摆人，日志写明
--   · 传送触发换图回调（onMapLoad 把 ROY.placed 清掉）→ 下一拍回到这里：人在传送点 20 米内才算归位、开始计时；
--     ROY.tp 记着这一局已经传过，不会重复传
--   · 游戏不接 / 60 秒还没到（加载慢的电脑留够时间）才退回直接摆人
--   · 计时开始后再换图（自己敲钟去别处）照旧拉回出生点（旧设计），不再走游戏传送
ROY.TP_WAIT, ROY.TP_NEAR = 60.0, 2000.0
ROY.TP_RETRY = 10.0
local function directPlace(sp, why, p1)
    -- 人不在庞镇主图（后街 / 别的图开的局）：坐标摆过去就是没加载的地方，不能直接摆；过 TP_RETRY 秒再试游戏传送
    if myMap() ~= DATA.WORLD then
        local tn = now()
        if not ROY.offMapAt or tn - ROY.offMapAt >= ROY.TP_RETRY then
            ROY.offMapAt = tn
            out("!! 庞镇生存（出生点）：人在 %s、不在庞镇主图，不能直接摆；%.0f 秒后再试游戏传送", tostring(myMap()), ROY.TP_RETRY)
        end
        if ROY.tp and tn - (ROY.tp.at or tn) >= ROY.TP_RETRY then ROY.tp = nil end
        return false
    end
    if not mp.placeSelf then return false end
    if ROY.frozen then ROY.unfreeze("直接摆人前") end
    local ok, placed = pcall(mp.placeSelf, sp.X, sp.Y, sp.Z + 80.0, sp.yaw or 0.0, sp.X, sp.Y, sp.Z + 200.0)
    if not ok or placed == false then return false end
    ROY.placed = true
    out("庞镇生存（出生点）：%s → 直接摆到出生点 %d「%s」（%.0f, %.0f, %.0f）", why or "归位", sp.idx, sp.name or "?", sp.X, sp.Y, sp.Z)
    if ctx.notice then ctx.notice(T("里武林 · 出发", "HIDDEN WULIN - GO"), string.format(T("出生点：%s", "SPAWN: %s"), ROY.dispName(sp.name) or "?"), 3.0) end
    return true
end
local function vetoOn()
    local okD, dif = pcall(rawget, _G, "DIF")
    if not okD or type(dif) ~= "table" then return true, "没有 DIF（测试环境）" end
    return dif.veto == true, "DIF.veto = " .. tostring(dif.veto)
end
local function placeMe(why)
    -- 先切到庞镇存档（11-30）；庞镇存档被拒（对不上）也不摆人——不能拿真实存档玩庞镇（门 / 怪 / 剧情的改动会写进真实进度）
    -- 11-30 实测：造新号时第一次加载后马上传送，3 秒后"剧情设成已完成"又重读一次存档，把已经传到的人读回新号默认出生点（虚空），
    -- 之后干等 60 秒才直接摆人。新号的剧情重读做完（SAVE.storyReload 清掉）之前不传，只传一次
    if SAVE and ROY.SAVE_REQUIRED and (SAVE.busy or SAVE.storyReload or not SAVE.inRoyale()) then return false end
    local p1 = getP1()
    if not (p1 and valid(p1)) then return false end
    if SAVE and ROY.SAVE_REQUIRED and not ROY.arrived and myMap() == DATA.WORLD then
        return ROY.placeAfterSave(p1)
    end
    local me = myPid()
    local sp = ROY.spawnFor(me)
    if not sp then return false end
    local tn = now()
    local tp = ROY.tp
    -- ROY.arrived：这局自己已经到过出生点（以前用 ROY.startAt；11-29 起 startAt 是主机的共同时钟，客机没传送前就可能收到）
    if ROY.arrived or not sp.tele or not G.travelTo then
        return directPlace(sp, ROY.arrived and ((why or "归位") .. "（开局后换图，拉回出生点）") or why, p1)
    end
    if not (tp and tp.key == sp.key) and myMap() == (sp.level or DATA.WORLD) then
        -- 12-02：读庞镇存档前已经把存档位置写成出生点（pbz_royale_save S.spawnPos）→ 读完就在这里，不用再走一次游戏传送（再加载一次）
        local l0
        pcall(function() l0 = p1:K2_GetActorLocation() end)
        local d0 = l0 and math.sqrt((l0.X - sp.X) ^ 2 + (l0.Y - sp.Y) ^ 2 + (l0.Z - sp.Z) ^ 2) or 1e9
        if d0 <= ROY.TP_NEAR then
            ROY.tp = { key = sp.key, at = tn, ok = true, loads = 0 }
            ROY.placed = true
            out("庞镇生存（出生点）：读档就在出生点 %d「%s」（离传送点 %.1f 米），不用再传", sp.idx, sp.name or "?", d0 / 100.0)
            if ROY.sweepWorld then ROY.sweepWorld("到出生点") end
            if ctx.notice then ctx.notice(T("里武林 · 出发", "HIDDEN WULIN - GO"), string.format(T("出生点：%s", "SPAWN: %s"), ROY.dispName(sp.name) or "?"), 3.0) end
            return true
        end
    end
    if not (tp and tp.key == sp.key) then
        bellCheck()
        local veto, vwhy = vetoOn()
        if not veto then
            ROY.tp = { key = sp.key, at = tn, ok = false }
            out("!! 庞镇生存（出生点）：对局否决存档没进（%s），游戏传送会先自动存档局内配装，不传，改成直接摆人", vwhy)
            return directPlace(sp, why, p1)
        end
        local level = sp.level or DATA.WORLD
        -- 11-29：否决存档拦不住游戏传送的存档（11-24 11:52:55 那次把局内木剑写进了存档），传送前先把局内背包暂停、原配装换回；
        -- 到了以后"开打"那次 kitBegin 按同一个 key 接着开
        if KIT and KIT.live and KIT.suspend then KIT.suspend("游戏传送去出生点前，它会存档") end
        local okT, res, err = pcall(G.travelTo, level, { X = sp.X, Y = sp.Y, Z = sp.Z }, sp.yaw or 0.0, 0.0)
        local accepted = okT and res == true
        ROY.tp = { key = sp.key, at = tn, ok = accepted }
        if accepted then rawset(_G, "PBZ_TRAVEL_UNTIL", os.time() + 45) end      -- 加载期间基础包别报"驱动停摆"（11-29）
        out("庞镇生存（出生点）：游戏传送去出生点 %d「%s」（%s %s，传送点 %.0f, %.0f, %.0f，朝向 %.0f）：%s", sp.idx, sp.name or "?",
            sp.key or "?", level, sp.X, sp.Y, sp.Z, sp.yaw or 0.0,
            accepted and "游戏接下了，等加载" or ("!! " .. tostring(okT and err or res) .. "，改成直接摆人"))
        if not accepted then return directPlace(sp, why, p1) end
        if ctx.notice then ctx.notice(T("里武林 · 传送中", "HIDDEN WULIN - TRAVELLING"), string.format(T("出生点：%s", "SPAWN: %s"), ROY.dispName(sp.name) or "?"), 3.0) end
        return false
    end
    if not tp.ok then return directPlace(sp, why, p1) end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    local d = l and math.sqrt((l.X - sp.X) ^ 2 + (l.Y - sp.Y) ^ 2 + (l.Z - sp.Z) ^ 2) or 1e9
    if d <= ROY.TP_NEAR then
        ROY.placed = true
        rawset(_G, "PBZ_TRAVEL_UNTIL", nil)
        out("庞镇生存（出生点）：游戏传送到了出生点 %d「%s」（离传送点 %.1f 米，用时 %.1f 秒，换图回调 %d 次）", sp.idx, sp.name or "?",
            d / 100.0, tn - tp.at, tp.loads or 0)
        if ROY.sweepWorld then ROY.sweepWorld("到出生点") end
        if ctx.notice then ctx.notice(T("里武林 · 出发", "HIDDEN WULIN - GO"), string.format(T("出生点：%s", "SPAWN: %s"), ROY.dispName(sp.name) or "?"), 3.0) end
        return true
    end
    if tn - tp.at < ROY.TP_WAIT then return false end
    out("!! 庞镇生存（出生点）：游戏传送 %.0f 秒还没到（离传送点 %.0f 米，换图回调 %d 次），改成直接摆人", tn - tp.at, d / 100.0, tp.loads or 0)
    tp.ok = false
    return directPlace(sp, why, p1)
end

-- ---------------------------------------------------------------- 系统 / 物品
local function backpack()
    local ok, bp = pcall(function() return G.backpack and G.backpack() end)
    return ok and bp or nil
end

-- 掉落进背包时弹不弹游戏自己的"获得物品"展示（12-03 用户：怪多时被展示卡住容易死 → 默认不弹，只用模组提示）
ROY.GAME_POPUP = false
-- 12-17 用户"新药发下来是 0 个、用完的状态"：PushMedicineToInventory 加的条目次数 0 → 补满到上限
function ROY.medFill(id)
    local bp = backpack()
    if not (bp and idOk(id)) then return false end
    local ok, r = pcall(function()
        local ent = bp.MedicineInfos:Find(FName(id)):get()
        local mx = math.max(1, tonumber(ent.MaxTime) or 1)
        ent:SetCurrentTime(mx)
        pcall(function() ent:SetDisplayTime(mx) end)
        return tonumber(ent.CurrentTime) == mx and mx or nil
    end)
    out("庞镇生存（掉落）：新药 %s 次数补满 → %s", id, ok and tostring(r) or ("失败：" .. tostring(r)))
    if KIT and KIT.potionUi then KIT.potionUi() end
    if KIT and KIT.potionIconRestore then KIT.potionIconRestore(id) end
    return ok and r ~= nil
end
-- 12-17 用户"新饰品和新药同时获得时，饰品装备界面只有介绍没有装备按钮，游戏卡住"→"获得新饰品不弹界面"：
-- PushAccessoryToInventory 没有"弹不弹"参数，游戏一定弹拾取界面 W_pickupgear_C（新饰品 / 新药 / 兵器共用）。
-- 给完饰品 3 秒内看到它激活着就调它自己的 DeactivateWidget 关掉（游戏内实测：关掉后 HUD 回来、人能走）
ROY.PICKUP_CLOSE_SEC = 3
function ROY.pickupCloseStep()
    local untilT = ROY.pickupCloseUntil
    if not untilT then return end
    if os.clock() > untilT then ROY.pickupCloseUntil = nil; return end
    if type(FindAllOf) ~= "function" then return end
    for _, w in ipairs(FindAllOf("W_pickupgear_C") or {}) do
        local act = false
        pcall(function() act = w:IsActivated() == true end)
        if act then
            local ok, err = pcall(function() w:DeactivateWidget() end)
            out("庞镇生存（掉落）：关掉游戏的拾取界面（新饰品不弹）→ %s", ok and "关了" or ("失败：" .. tostring(err)))
        end
    end
end
local function grantLocal(kind, id, count)
    if not idOk(id) then return false end
    if kind ~= "prop" and ROY.CORPSE and ROY.CORPSE.invalidate then ROY.CORPSE.invalidate("掉落 " .. tostring(id)) end      -- 12-21 背包变了：墓"能不能拿"重算
    local bp = backpack()
    if not bp then return false end
    count = math.max(1, math.floor(tonumber(count) or 1))
    local ok
    if kind == "weapon" or kind == "shachi" then
        -- 12-03 用户"首次掉落的展示动画在怪多时会卡住、容易死，全部用模组提示"：第三个参数 bPushWidget 改 false，不弹游戏的获得界面
        ok = safe(function() return bp:AddWeaponItem(FName(id), kind == "weapon", ROY.GAME_POPUP == true, false, false) end)
    elseif kind == "accessory" then
        ok = safe(function() return bp:PushAccessoryToInventory(FName(id), false) end)
        ROY.pickupCloseUntil = os.clock() + ROY.PICKUP_CLOSE_SEC
        pcall(ROY.pickupCloseStep)
    elseif kind == "medicine" then
        -- 12-17 实测（游戏 build 26936481）：这个函数现在要 3 个参数（多了一个布尔），传 2 个直接报错 → 新药一次都没发出去过。
        -- 先按 3 个传，旧版游戏报参数个数不对再按 2 个
        ok = safe(function()
            local okN, r = pcall(function() return bp:PushMedicineToInventory(FName(id), false, false) end)
            if okN then return r end
            return bp:PushMedicineToInventory(FName(id), false)
        end)
        if ROY.medOwned(id) == true then ROY.medFill(id) end
    else
        -- 11-30：道具加完读回数量核对；拿掉过、条目还在、数量 0 的加不上（书页实测过）→ 直接把数量写上去
        -- 11-30 用户"能弹出游戏内的提示么，就像获得武器一样"：AddPropsByMap(表, true) 会弹游戏自己的获得物品界面（商店买东西走的就是它；
        -- 实测长板金属、黑石都弹，按 Space 确定）；AddPropsToBackPack 不弹。
        -- 12-03 用户"怪多时被展示卡住容易死，全部用模组提示"：默认不弹（ROY.GAME_POPUP = true 恢复），先 AddPropsToBackPack，
        -- 加不上（数量 0 的旧条目）再 AddPropsByMap，第二个参数同样不弹
        local popup = ROY.GAME_POPUP == true
        local before = ROY.propCount(id)
        local first, second = "AddPropsToBackPack", "AddPropsByMap"
        local function viaBack() return bp:AddPropsToBackPack(count, FName(id), popup) end
        local function viaMap() return bp:AddPropsByMap({ [FName(id)] = count }, popup) end
        if popup then first, second = second, first; viaBack, viaMap = viaMap, viaBack end
        ok = safe(viaBack)
        local after = ROY.propCount(id)
        if before and after and after < before + count then
            out("庞镇生存（掉落）：%s 用 %s 没加上，改用 %s", id, first, second)
            ok = safe(viaMap)
            after = ROY.propCount(id)
        end
        if before and after and after < before + count then
            pcall(function()
                local ent = bp.Inventories:Find(FName(id)):get()
                ent.CurrentAmount = before + count
                if (tonumber(ent.MaxAmount) or 0) < before + count then ent.MaxAmount = before + count end
            end)
            after = ROY.propCount(id)
            out("庞镇生存（掉落）：%s 加完数量没变（%d），直接写数量 → %s", id, before, tostring(after))
        end
        if before and after then ok = after >= before + count end
        if ok and ROY.attrItem(id) then ROY.attrRefresh("拿到 " .. id) end
    end
    return ok
end

-- 背包里这个道具有几个（运行时 Inventories：FName → { CurrentAmount, ... }）；没有 = 0，读不到 = nil
function ROY.propCount(id)
    local bp = backpack()
    if not (bp and idOk(id)) then return nil end
    local ok, n = pcall(function()
        local m = bp.Inventories
        if not m:Contains(FName(id)) then return 0 end
        local v = m:Find(FName(id))
        local okG, ent = pcall(function() return v:get() end)
        return tonumber((okG and ent or v).CurrentAmount) or 0
    end)
    return ok and n or nil
end
-- 有没有这种药（MedicineInfos 里有这一条）；读不到 nil
function ROY.medOwned(id)
    local bp = backpack()
    if not (bp and idOk(id)) then return nil end
    local ok, r = pcall(function() return bp.MedicineInfos:Contains(FName(id)) == true end)
    if not ok then return nil end
    return r      -- 12-10：以前 ok and r or nil 把"没有"(false) 变成 nil，新药一次都掉不出来
end

-- 加属性道具（11-30 实测）：物品表 AddAttributeGE，效果等级 = 背包里的数量（最多 10）。游戏只在捡起时挂，
-- 模组往背包里加不会挂 → 拿到后按数量重挂（先摘再挂）。实测 黑石 2 个 = 攻击 / 杀气攻击 +20%、杀气琥珀 1 = 杀气上限 +10%、
-- 大型记忆之花 1 = 血上限 / 状态积累上限 +10%
ROY.ATTR_GE_DIR = "/Game/PBZContent/Blueprint/Item/GameplayEffect/Permanent/"
ROY.ATTR_GES = { { ge = "GE_ShachiCore", ids = { "Item_001" } }, { ge = "GE_SecondWind", ids = { "Item_002" } },
                 { ge = "GE_LargeMemoryFlower", flower = true } }
function ROY.attrItem(id)
    return id == "Item_001" or id == "Item_002" or (type(id) == "string" and id:match("^FA_%d+$") ~= nil)
end
local function geClassOf(path)
    local cls
    pcall(function() cls = StaticFindObject(path) end)
    if not valid(cls) then
        pcall(function() if type(LoadAsset) == "function" then LoadAsset(path) end end)
        pcall(function() cls = StaticFindObject(path) end)
    end
    return valid(cls) and cls or nil
end
-- 12-22 用户"天赋界面大型花还是不够点"：天赋界面只数花瓣也集齐的大型花（abilitywidget.js gethasBigMemoryFlowerCount →
-- IsCompletedMemoryFlower），只加整朵花 FA_* 是 0 / 6、不算。补上它的花瓣 F_*（真实存档里花瓣也一直留在背包）。
-- 实测 FA_0205 补 6 片后算集齐，花的数量和加成都不变
function ROY.flowerPetals(id)
    local bp = backpack()
    if not (bp and idOk(id)) then return nil end
    local names, added = {}, 0
    local ok, err = pcall(function()
        local r = bp:GetOrderedMemoryFlowerPetals(FName(id))
        for i = 1, #r do
            local x = r[i]
            pcall(function() x = x:get() end)
            names[#names + 1] = x:ToString()
        end
        for _, p in ipairs(names) do
            if ROY.propCount(p) == 0 then bp:AddPropsToBackPack(1, FName(p), false); added = added + 1 end
        end
    end)
    if not ok then out("!! 庞镇生存（记忆之花）：%s 补花瓣失败：%s", id, tostring(err)); return nil end
    if added > 0 then out("庞镇生存（记忆之花）：%s 补花瓣 %d / %d 片", id, added, #names) end
    return added
end
-- onlyMissing = true：身上正好一份的不动；一份都没有的补上，多出来的收成一份（5 秒检查里用）。
-- 12-22：读庞镇存档后约 3 秒，游戏自己也按背包挂一份，和模组开局挂的那份叠成两份（攻击 100 → 300，应是 200）
function ROY.attrRefresh(why, onlyMissing)
    local p1 = getP1()
    if not (p1 and valid(p1)) then return false end
    local asc
    pcall(function() asc = p1.AbilitySystemComponent end)
    if not valid(asc) then return false end
    local parts = {}
    for _, row in ipairs(ROY.ATTR_GES) do
        local n = 0
        if row.flower then
            for _, id in ipairs((KIT and KIT.FLOWER) or {}) do
                if (ROY.propCount(id) or 0) > 0 then
                    n = n + 1
                    if not onlyMissing then ROY.flowerPetals(id) end      -- 开局 / 刚拿到时补，5 秒检查不管
                end
            end
        else
            for _, id in ipairs(row.ids) do n = n + (ROY.propCount(id) or 0) end
        end
        n = math.min(10, n)
        local cls = n > 0 and geClassOf(ROY.ATTR_GE_DIR .. row.ge .. "." .. row.ge .. "_C") or nil
        if cls then
            local have = 0
            pcall(function() have = tonumber(asc:GetGameplayEffectCount(cls, nil, true)) or 0 end)
            local extra = onlyMissing and have > 1
            if not (onlyMissing and have == 1) and not (extra and ROY.attrStuck == asc:GetAddress()) then
                pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(cls, nil, -1) end)
                local left = 0
                pcall(function() left = tonumber(asc:GetGameplayEffectCount(cls, nil, true)) or 0 end)
                if left > 0 then      -- 摘不掉就别再加，不然越叠越多；这个角色之后也不再试着收
                    ROY.attrStuck = asc:GetAddress()
                    parts[#parts + 1] = string.format("!! %s 摘不干净（还剩 %d 份），不再加", row.ge, left)
                else
                    local ok = pcall(function() asc:BP_ApplyGameplayEffectToSelf(cls, n, asc:MakeEffectContext()) end)
                    parts[#parts + 1] = string.format("%s 等级 %d %s%s", row.ge, n, ok and "挂上" or "!! 失败",
                        extra and string.format("（原来叠了 %d 份，收成一份）", have) or "")
                end
            end
        end
    end
    if #parts > 0 then out("庞镇生存（道具属性）：%s：%s", tostring(why), table.concat(parts, "；")) end
    return true
end

ROY.grantLocal = grantLocal
-- 12-06 一个人时房主每 2 秒照发 cfg / sc / hs，又收回自己发的，两边各记一行"可靠事件"（5 分钟 126 KB，占日志 42%）。
-- 这三条收方都不处理自己发的（cfg 只改自己本来的值），房里没别人就不发；有人进来下一拍照常发（本来就是周期重发 / 丢包补发）。
-- ROY.SKIP_ALONE = false 退回旧做法
ROY.SKIP_ALONE = true
local ALONE_OPS = { cfg = true, sc = true, hs = true, M_SUM = true }      -- M_SUM：怪物同步每 10 秒对账，自己收到和自己一样 = 不动
local function aloneInRoom()
    local me = myPid()
    if mp.rosterAlone then return mp.rosterAlone(mp.roster and mp.roster() or {}, me) end      -- 12-08 §523 基础包 ROSTER.alone（老基础包没有 = 下面照旧）
    for _, row in ipairs(mp.roster and mp.roster() or {}) do
        local pid = tonumber(row.pid)
        if pid and pid ~= me then return false end
    end
    return true
end
local function rel(payload)
    local epoch = rule().modeEpoch
    if type(epoch) ~= "string" or #epoch > 48 or not epoch:match("^[A-Za-z0-9_]+$") then return false end
    local body = payload:match("^ry|(.*)$")
    if not body or not ctx.relSend then return false end
    if ROY.SKIP_ALONE and ALONE_OPS[body:match("^([%w_]+)") or ""] and aloneInRoom() then
        ROY.aloneSkipped = (ROY.aloneSkipped or 0) + 1
        return false
    end
    local wire = "@duel:ry|3|" .. epoch .. "|" .. tostring(rule().mid or 0) .. "|" .. body
    if #wire > 1024 then return false end
    ctx.relSend("chat", wire)
    return true
end
local function isHost() return mp.isHost and mp.isHost() == true end
local function hostPid() return (mp.hostPid and mp.hostPid()) or 1 end

-- 主脚本之后会把下面这些换成计时包装（PROF.wrap），换完同步过来，段里自己调用时也走包装（和搬出来之前一样）
PARTSYNC = PARTSYNC or {}; PARTSYNC["pbz_royale_setup"] = function(k, v) if k == "ensureServices" then ensureServices = v elseif k == "saveIdentity" then saveIdentity = v end end
return out, T, now, G, getP1, valid, ensureServices, saveIdentity, DATA, TIERS_DATA, TIER, ROY, RUN_SEC, CHALLENGE_SEC, FINAL_SEC, POLL_SEC, NEAR_R, NEAR_SEC, NEAR_WAKE, COL_ORANGE, COL_WHITE, COL_GREEN, COL_RED, COL_GRAY, myPid, myMap, rule, fmt, safe, findAll, HEAVY, heavyOk, npcList, STREAM, streamDue, idOk, KIT, SAVE, CHEST, TEAMS, spawnAt, readSpawnWire, placeMe, backpack, grantLocal, rel, isHost, hostPid
end
