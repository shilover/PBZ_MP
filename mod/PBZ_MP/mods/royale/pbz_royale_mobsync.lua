-- pbz_royale_mobsync.lua —— 庞镇生存的共享小怪 / 精英怪（docs/ROYALE_MOBSYNC.md）
--
-- 11-29 用户："不再随机刷玩家身边只有自己可见的小怪……小怪和 Boss 都需要进行同步，并且 A 击杀 B（这只怪）就不能再击杀"；
-- "开场时从随机点中刷 150 个怪（120 普通，30 精英），10 分钟后补满到 200 个（150 普通，50 精英）……精英怪刷新在 Boss 点位"；
-- "这次改动的目的就是想让怪物动作也同步啊"；"能做做成谁先激活这个怪谁跑 ai，然后同步给附近的人"；
-- "记账是不是也可以做到分布式的……房主只负责创建游戏后，分发一次什么时候刷什么怪就行？"
--
-- 11-30 用户："现在理论上已经不需要房主下发都刷什么怪了……玩家走到哪里激活了什么怪，再通知周边的人就行"：
--
-- 分工（没有中心记账、也没有房主名单）：
--   · 哪个点刷什么怪各台自己算：种子 = 这局的 epoch + 局号（大家本来就一样，不用发）。没有固定总数、没有第几分钟补一波（11-30 用户：
--     "现在玩家走到哪里刷到哪里就好，已经不需要这种固定刷怪的机制了"）：每个刷新点一只（3 米内重复的点只算一个；DENSITY 可调占几成），
--     种类 / 朝向按种子掷；编号 = 普通 / 精英 + 点在牌堆里的序号。怪平时不存在，有人走近才生成，强度按生成那一刻的对局时间加强。
--     死了就不再刷。别人发来的编号我还没算（我还没进交手），当场算出来。
--   · 不靠房主（11-30 用户："p2p 传播，是否可以剥离房主？"）：每个人每 SUM_SEC 秒发一次自己知道的 Boss 数 / 死亡数（M_SUM），
--     发现别人知道得比我多，就点名找他要全量（M_SYNC 他的编号：他补死讯 + Boss；各主人顺带补自己的认领）。
--   · 共享 Boss 谁的时钟先到谁排（M_BOSS，带排的人）：场地照旧挑离活着的玩家最近的空点（11-30 用户选"离玩家近"）；
--     编号按阶段固定（BOSS_BASE + 1 + 阶段号），两个人同时排了同一阶段、还没人认领时，排的人 pid 小的为准。
--   · 每只怪的"主人"就是它的权威：第一个走近（NEAR_R 内）的人认领（M_OWN 编号,主人,代数,xyz）。主人那台跑真 AI，
--     血量和死活也由主人判；附近有别人时 5 次/秒发状态（M_ST：位置 / 朝向 / 动作 / 技能 / 目标 / 血量万分比，资源路径只发一次编号 M_NAME）。
--   · 抢主人不靠仲裁、各台按同一规则算：代数大的赢；同一代同时认领，pid 小的赢。主人走远就交还（M_OWN 主人 0，同一代）；
--     主人离房 / 出局、或走近了 5 秒没收到主人消息，附近的人用下一代接手。输了的那台把真 AI 换成替身。
--   · 其他走近的人那台是替身：停 AI、按主人状态摆位置、放同一个技能（伤害靠它打到本机玩家）或蒙太奇。
--   · 血：所有怪都锁血（Health_Min），不会原生死亡。每台读本机那只掉了多少、是不是自己打的（G.hitOwnerOf）：自己打的——
--     我是主人直接扣，不是就发给主人（M_HIT，到锁血底线 = 致命一击）；别人替身打的还原。主人扣到 0 = 死，击杀者 = 打出那一下的人，
--     广播 M_DEAD（只认当前主人发的，一只只死一次）。奖励只在击杀者那台、收到死讯后给一次（env.onKill）。
--   · 脱战（11-29 用户："不光掉线，还有主人跑太远脱战也是，要换主人或者恢复到无主状态"）：主人离自己的怪 LEASH_R 外满 LEASH_SEC 秒就交还；
--     怪 CLAIM_R 内有别人 → 位置血量不变，由他接手；没人 → 回出生点、血回满、无主。认领只在 30 米内，交还在 50 米外，不会来回抢。
-- 线上只有数字 / 逗号 / 分号 / 负号（M_NAME 多一个资源路径，按 /Game/… 字符集校验），逐项按模式和范围校验，不执行线上数据。
--
-- MS = require("pbz_royale_mobsync")(env)，env 里：
--   pid() / hostPid() / participant(pid) / participants() / position(pid) → {x,y,z} / actorOf(pid) / pidOf(actor)
--   send(op, data)（发给房间里所有人）/ log(fmt, ...) / now() / rand
--   mobs = DATA.MOBS（tier 1–2 普通、tier 3 精英）/ points() → { normal = {{x,y,z,yaw}...}, elite = {...} } / mult(秒) → 血倍, 攻倍
--   engine = { spawnMob / scaleMob / mobPrep(a, replica) / mobFocus(a, target) / mobSample(a, st, pidOf) / mobApply(a, s, h, target) / mobRetire(a) / destroyMob }
--   attrOf(a, key) / setAttr(a, key, v) / hitPid(a) → 打的人, 子弹短名, 来源 / pveComp(子弹短名, 来源) → 补回倍数（可选）/ onMyHit(MS)（我打中本机的怪，可选）/ addrOf(a) / locOf(a) / myLoc() / onKill({ id, elite, name, boss, stage, rec })
--   bosses = DATA.BOSSES / bossEngine = 引擎的 B（spawn(rec, eid, pos, replica) → 句柄 / focus(句柄) / despawn(句柄) / retire(句柄)）
--   12-01 四档难度（docs/ROYALE_TIERS.md）：mobs / bosses 也可以是函数（按这局的难度现取名单）；可选
--   tier() → 这局难度（nil = 房主的规则还没收到：先不算名单，种子带上难度）/ level(秒) → 原版怪物等级（nil = 用 mult 的模组加强）
--
-- 共享 Boss（11-29 用户："要改，不然房主离开了游戏就不能进行下去了"）也走这套：房主照旧排时间 / 场地（pbz_royale.lua 的 bossSchedule），
-- 但只发一条 M_BOSS（编号,Boss 序号,阶段,xyz,朝向,排的人）；11-30 起不限房主，谁的时钟先到谁排。谁先走近谁当主人跑 AI，血量 / 死活由主人判，和小怪完全一样。
-- Boss 的生成 / 选目标 / 拆用引擎原来那套（B.spawn：按类找、Chaotic 阵营、锁血、StartAI；B.focus；B.despawn），动作同步用小怪的轻量版。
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
return function(env)
local BOX__ = {}     -- 装箱：active defs locals byAddr bossNext seedStr built hitQ ownQ rates syncServed nameOut nameIn nameN lastScan lastSample lastSt lastSum lastSyncReq lastResend counts keep keepAddr keepN warmFails warmOn warmAt warmStat perf liveStat stateStat corpses corpseAddr stash stashAddr stashN spawnedThisStep tierTag lastMe pathCache pathBudget pathScanMs capWin prewarmQ prewarmN prewarmDone prewarmAt prewarmGap spawnWarmTried spawnWarmLeft（拆分大文件：运行中会被重新赋值的状态装在这张表里，各个拆出去的文件共用，docs/SPLIT_FILES.md）
local MS = {
    DENSITY = { normal = 1.0, elite = 1.0 },     -- 刷新点有几成放怪（按种子挑；1 = 每个点都有）
    ELITE_HP = 1.5, ELITE_ATK = 1.25,            -- 精英在时间加强之上再乘
    PVE_LOG = 30,                                -- §492 打怪补回：前几次写日志
    MAX_ID = 12000,                              -- 12-01：1001–1399 = Boss 同伴（COMP_BASE + 阶段号 × 4 + 第几个）；12-03 无限局：2100–3999 = 第 99 个起的 Boss、4400–11999 = 它们的同伴
    STAGE_MAX = 1999,                            -- 12-03：阶段号上限（challenge1998 ≈ 3 分钟一个刷 100 小时）
    BOSS2_BASE = 2000, COMP2_BASE = 4000,        -- 12-03：阶段号 ≥ 100 的 Boss / 同伴编号段（老段 901–1000 / 1001–1399 不动，旧局编号不变）
    REVIVE_GEN = 1000000,                        -- 12-03 无限局每 30 分钟复活小怪：第 e 次复活后这些怪从第 e × REVIVE_GEN 代算起（旧死讯 / 旧认领一律比它小）
    COMP_BASE = 1000, COMP_MAX = 3, COMP_R = 400.0,      -- 同伴：每个 Boss 最多 3 个，站在主 Boss 两侧每 4 米一个
    NORMAL_SLOTS = 700, ELITE_SLOTS = 150,       -- 编号 = (精英 ? NORMAL_SLOTS : 0) + 槽位
    BOSS_BASE = 900,                             -- Boss 编号从 BOSS_BASE + 1 起（房主排）
    NEAR_R = 8000.0, FAR_R = 15000.0,            -- 80 米内生成（替身），150 米外收掉（12-01 卡顿：110 → 150，走回头路少重新生成）
    -- 12-03 用户"判断距离改成寻路距离"：生成 / 收掉按寻路长度比 NEAR_R / FAR_R（直线先粗筛，寻路 ≥ 直线）；认领 / 脱战 / 选目标照旧直线。
    -- 每只的结果缓存到我走出 PATH_MOVE 或过 PATH_SEC 秒；每次扫描最多新算 PATH_PER 条；算不了（没网格 / 没加载）退回直线；走不到 = 不生成。
    -- 观战（镜头不在网格上）照旧直线。PATH = false 关
    PATH = true, PATH_SEC = 2.0, PATH_MOVE = 500.0, PATH_PER = 10, PATH_SCAN_MS = 16,
    STASH_SEC = 30.0, STASH_MAX = 40,            -- 12-01 卡顿：收掉的小怪先藏这么多秒（最多几只），走回来直接放出来；0 = 不藏、直接销毁
    CLAIM_R = 3000.0,                            -- 走近 30 米 = "激活"，没主就认领
    LEASH_R = 5000.0, LEASH_SEC = 3.0,           -- 主人离自己的怪 50 米外满 3 秒 = 脱战：附近有人就交给他，没人就回出生点、回满血、无主
    LOCAL_MAX = 40,                              -- 每台机器同时最多几只真 actor（主人的 + 替身）
    SPAWN_PER = 1,                               -- 每次扫描（SCAN_SEC）最多生成几只（防卡；12-01 2 → 1）
    HP_UP = 0.6,      -- 报出去的伤害过这么久主人还没扣 = 没算，血补回来
    SCAN_SEC = 0.5, SAMPLE_SEC = 0.25, ST_SEC = 0.2, SUM_SEC = 10.0, FOCUS_SEC = 1.0,
    ST_KEEP = 1.0,                               -- 主人没变化也每秒发一次（替身那边好知道主人还在）
    WATCH_SYNC = 15.0,                           -- 12-02：观战时每这么多秒找房主要一次全量（补错过的认领）
    -- 12-02 观战卡顿（17:31–17:36 日志：观众每新生成一只怪替身 mobs.step 卡 130–630 ms，没生成的 30 秒最长 16 ms）：
    -- 观战时镜头在被看的人身后 4.5 米，只摆 WATCH_NEAR_R 内的、WATCH_FAR_R 外收（藏 30 秒）；进观战 WATCH_DELAY 秒后才开始生成，
    -- 之后新生成的至少隔 WATCH_SPAWN_GAP 秒一只（藏着的放出来不算）
    WATCH_NEAR_R = 4000.0, WATCH_FAR_R = 6000.0, WATCH_DELAY = 3.0, WATCH_SPAWN_GAP = 1.5,
    SILENT_SEC = 5.0,                          -- 走近了这么久没收到主人消息：用下一代接手
    SPOT_R = 1500.0,                             -- 两个刷新点多近算同一个。11-30 是 3 米（F3 记的点和游戏刷怪器常常重合）；
                                                 -- 12-03 用户"过于密集的点降低密度"：改 15 米（413 → 173 个点，出生铃铛 50 米内平均 22 → 9、市集 55 → 19），
                                                 -- 精英先占点。各台要同一个值（编号按它排），改了两边都要新版
    HIT_R = 20000.0,                             -- 报伤害的人离这只怪 200 米内才认
    FRAC = 10000,                                -- 血量按万分比共享（Boss 血多，万分比小伤害会被四舍五入吃掉）
    HIT_MAX = 6000, HIT_RATE = 15000,            -- 一条一只最多扣 60%；一个人每秒最多扣 150%（万分比）
    FOCUS_R = 3000.0,                            -- 主人：30 米内最近的活着的玩家（本人或替身）当目标
    DEAD_PER_PACKET = 60, OWN_PER_PACKET = 20, ST_PER_PACKET = 12, HIT_PER_PACKET = 60,
}
local rand = env.rand or math.random
local function log(...) if env.log then pcall(env.log, ...) end end
-- 12-03 定时活儿一帧一项（里武林主循环给；单独测试没有就不拦）；note = 慢帧统计子项
local function spreadOk(name) if env.spreadOk then return env.spreadOk(name) ~= false end; return true end
local function note(k, ms) if env.note and ms and ms >= 0.5 then pcall(env.note, k, ms) end end
local function noteClassTiming(timing)
    if not timing then return end
    note("·怪·LoadAsset", timing.loadAssetMs)
    note("·怪·加载后查找蓝图", timing.findMs)
end
local function classTimingText(timing)
    if not (timing and timing.cache) then return "" end
    if timing.cache == "命中" then return "，Lua 缓存命中" end
    local text = "，Lua 缓存" .. timing.cache
    if timing.loadAssetMs and timing.findMs then
        return text .. string.format("，LoadAsset %.2f ms，加载后查找 %.2f ms", timing.loadAssetMs, timing.findMs)
    end
    if timing.syncMs then return text .. string.format("，同步加载及查找 %.2f ms", timing.syncMs) end
    return text
end
local function pid() return env.pid() end
local function t() return env.now() end
BOX__.active = false
BOX__.defs, BOX__.locals, BOX__.byAddr = {}, {}, {}
BOX__.bossNext = MS.BOSS_BASE
BOX__.seedStr, BOX__.built = "0:0", {}
BOX__.hitQ, BOX__.ownQ, BOX__.rates, BOX__.syncServed = {}, {}, {}, {}
BOX__.nameOut, BOX__.nameIn = {}, {}             -- 我发出去的资源路径 → 编号；[发送者][编号] → 路径
BOX__.nameN = 0
BOX__.lastScan, BOX__.lastSample, BOX__.lastSt, BOX__.lastSum, BOX__.lastSyncReq, BOX__.lastResend = -1e9, -1e9, -1e9, -1e9, -1e9, -1e9
BOX__.counts = { sent = {}, recv = {}, bytes = 0 }
MS.defs, MS.locals = BOX__.defs, BOX__.locals
-- 12-02 卡顿（mp_probe (49)/(50)：交手中 100–900 ms 的单帧尖峰 20 次里 20 次都是"本机第一次生成某种怪"，游戏同步读蓝图；
-- 倒下复活换世界后又重读一遍）：这局要用的每种怪各生成一只"留类的"藏起来（停 AI、隐藏、关碰撞、停 tick），一直留到对局结束 /
-- 换世界，让蓝图一直在内存里——Lua 里只拿着类的引用不算数，没有实例就会被回收（12-01 记过）。之后真正刷这种怪就不用再读盘。
-- 开局到了出生点（MS.prewarm 被调过 = 难度定了、在庞镇主图、世界稳了）或观战时开始，Boss 先、怪后，
-- 每 WARM_GAP 秒一种，先读离我最近的还没刷的怪那一种；换了世界（复活）留类的随旧世界没了，稳了以后自动重来
-- 12-03 关掉（用户"小怪预加载先去掉"）：藏着的那只"停 AI"停不住（日志 5 分钟重新停 1991 次），
-- 四十多只怪整局在地底下跑 AI / 动画，比偶尔现读一种小怪（实测 110–500 ms 一次）更伤。Boss 实例池不受影响。
MS.bossVer = 0      -- 12-21 Boss 名单 / 生死每变一次 +1（addDef / 换 Boss / confirmDead / reset），里武林按它重算状态行，不再每帧算
MS.WARM = false
MS.WARM_GAP = 0.4
MS.WARM_LIFT = 3000.0      -- 在我头顶这么高生成，马上藏起来
MS.WARM_FAIL = 2           -- 一种怪连续生成失败这么多次就不再试（真刷的时候照常现读）
BOX__.keep, BOX__.keepAddr, BOX__.keepN = {}, {}, 0      -- 路径 → { a, addr }
BOX__.warmFails, BOX__.warmOn, BOX__.warmAt = {}, false, -1e9
BOX__.warmStat = { n = 0, ms = 0, max = 0, logged = false }
-- 分项计时（ms，rateLine 每 30 秒报一次再清零）
BOX__.perf = { scan = 0, spawn = 0, spawnN = 0, spawnMax = 0, sample = 0, rep = 0, warm = 0, total = 0 }
-- 12-03 刷怪距离对照：每拍数一次本机活着的真 actor（主人 + 替身，不算藏着的），30 秒一行里写平均 / 最多
BOX__.liveStat = { n = 0, sum = 0, max = 0, stashSum = 0 }
-- 12-03 诊断（用户"怪打完帧率降了"）：每 STATE_SEC 秒数一次本机主人那几只（替身不跑 AI 不算）此刻在战斗 / 有目标 / 待机，
-- 30 秒一行写平均和最多；Boss 单独数
MS.STATE_SEC = 1.0
BOX__.stateStat = { n = 0, combat = 0, target = 0, idle = 0, unknown = 0, boss = 0, maxCombat = 0, at = -1e9,
    mobFight = 0, maxMobFight = 0, dormant = 0, bossFight = 0 }

local function coord() return BOX__.active and pid() == env.hostPid() end      -- 排怪的人 = 当前房主
local function num(s, lo, hi)
    local n = tonumber(s)
    if not n or n ~= n or n < lo or n > hi then return nil end
    return n
end
local function int(s, lo, hi)
    local n = num(s, lo, hi)
    if not n or n % 1 ~= 0 then return nil end
    return n
end
local function r0(v) return math.floor((v or 0) + 0.5) end
-- Boss 阶段 ↔ 线上数字：near = 0、challengeN = N（1–98）、final = 99；12-03 无限局：challengeN（N ≥ 99）= N + 1（100 起，99 留给 final）
local function stageCode(stage)
    if stage == "near" then return 0 elseif stage == "final" then return 99 end
    local n = type(stage) == "string" and tonumber(stage:match("^challenge(%d+)$"))
    if not n or n < 1 then return nil end
    if n <= 98 then return n end
    return (n + 1 <= MS.STAGE_MAX) and (n + 1) or nil
end
local function stageName(code)
    if code == 0 then return "near" elseif code == 99 then return "final" elseif code and code >= 1 and code <= 98 then return "challenge" .. code
    elseif code and code >= 100 and code <= MS.STAGE_MAX then return "challenge" .. (code - 1) end
end
local function send(op, data)
    BOX__.counts.sent[op] = (BOX__.counts.sent[op] or 0) + 1
    BOX__.counts.bytes = BOX__.counts.bytes + #data
    local ok, r = pcall(env.send, op, data)
    return ok and r ~= false
end
local function chunks(list, per, cb)
    local buf = {}
    for _, s in ipairs(list) do
        buf[#buf + 1] = s
        if #buf >= per then cb(table.concat(buf, ";")); buf = {} end
    end
    if #buf > 0 then cb(table.concat(buf, ";")) end
end
local function fields(s)
    local f = {}
    for x in (s .. ","):gmatch("([^,]*),") do f[#f + 1] = x end
    return f
end
local function items(data)
    if type(data) ~= "string" or #data > 960 or data:find("[^%d,;%-]") then return nil end
    local out = {}
    for item in data:gmatch("[^;]+") do out[#out + 1] = fields(item) end
    return out
end
local function listOf(k)      -- env.mobs / env.bosses：表或函数（12-01 按难度现取）
    local v = env[k]
    if type(v) == "function" then local ok, r = pcall(v); v = ok and r or nil end
    return type(v) == "table" and v or {}
end
MS.listOf = listOf
local function recOf(d)
    if d.comp then      -- Boss 同伴：主 Boss 记录里的第 comp 个
        local main = listOf("bosses")[d.boss]
        return main and (main.companions or {})[d.comp] or nil
    end
    if d.boss then return listOf("bosses")[d.boss] end
    return listOf("mobs")[d.rec]
end
local function nameOf(d) local r = recOf(d); return r and r.name or ("#" .. tostring(d.rec)) end
local function alive(a)
    if a == nil then return false end
    local ok, v = pcall(function() return a:IsValid() end)
    return ok and v == true
end
-- 12-03 14:24 崩溃：复活换世界后新生成的 #188 活金人·棍马上被游戏销毁（锁血没挂上），那块内存被一扇门（BP_SingleDoor_Poverty_C）占了，
-- IsValid 照样是 true，模组 30 秒里一直把门当怪读写（属性集对不上、"no controller"），门被开 / 藏的那一刻游戏崩了。
-- 生成时记下 actor 的名字，之后每 IDENT_SEC 秒核对一次；名字变了 = 原来那只没了，扔掉记录、不再碰它
MS.IDENT_SEC = 0.5
local function fnameOf(a)
    if env.ident then return env.ident(a, "fname") end      -- 12-08 §521 2a 基础包适配层同一份（只比 FName，照旧）
    local ok, n = pcall(function() return a:GetFName():ToString() end)
    return ok and type(n) == "string" and n or nil
end
MS.fnameOf = fnameOf
-- 记下的名字和现在一样（没记 / 读不到名字 = 当作一样，照旧）
function MS.sameActor(a, fname)
    if not fname then return true end
    local n = fnameOf(a)
    if n and n ~= fname then
        MS.identLost = (MS.identLost or 0) + 1
        log("!! 庞镇生存（怪物）：藏着 / 尸体的 actor 已经不是原来那只（原来 %s，现在这块是 %s），不碰（累计 %d 次）", fname, n, MS.identLost)
        return false
    end
    return true
end
local function posOf(p)
    local ok, q = pcall(env.position, p)
    if ok and type(q) == "table" and tonumber(q.x or q.X) then return { x = q.x or q.X, y = q.y or q.Y, z = q.z or q.Z or 0 } end
    return nil
end
local function ownerGone(d) return d.owner ~= 0 and d.owner ~= pid() and not env.participant(d.owner) end

-- ---------------------------------------------------------------- 本机 actor
BOX__.corpses, BOX__.corpseAddr = {}, {}      -- 判死后留着放死亡动画的 actor：{ a, at, addr }
-- 12-01 卡顿：走远 / 换角色收掉的小怪先藏着（编号 → { a, addr, l, at }），STASH_SEC 秒内要再生成同一只就直接放出来
BOX__.stash, BOX__.stashAddr, BOX__.stashN = {}, {}, 0
BOX__.spawnedThisStep = false      -- 这一拍 scan 生成过怪：sample 这一拍不设等级（错开帧）
local function stashDestroy(id)
    local s = BOX__.stash[id]
    if not s then return end
    BOX__.stash[id], BOX__.stashN = nil, BOX__.stashN - 1
    if s.addr then BOX__.stashAddr[s.addr] = nil end
    if alive(s.a) and env.engine.destroyMob and MS.sameActor(s.a, s.l and s.l.fname) then pcall(env.engine.destroyMob, s.a) end
end
local function stashPut(id, l)
    local eng = env.engine
    if (MS.STASH_SEC or 0) <= 0 or not eng.mobPark or not alive(l.a) then return false end
    if BOX__.stashN >= (MS.STASH_MAX or 40) then      -- 满了：最早藏的那只销毁
        local oldId, oldAt
        for sid, s in pairs(BOX__.stash) do if not oldAt or s.at < oldAt then oldId, oldAt = sid, s.at end end
        if oldId then stashDestroy(oldId) end
    end
    local okC, ok = pcall(eng.mobPark, l.a)
    if not (okC and ok) then return false end
    BOX__.stash[id], BOX__.stashN = { a = l.a, addr = l.addr, l = l, at = t() }, BOX__.stashN + 1
    if l.addr then BOX__.stashAddr[l.addr] = true end
    MS.stashed = (MS.stashed or 0) + 1
    return true
end
local function stashSweep(all)
    local now_ = t()
    for id, s in pairs(BOX__.stash) do
        local d = BOX__.defs[id]
        if all or not d or d.dead or now_ - s.at >= MS.STASH_SEC or not alive(s.a) then stashDestroy(id) end
    end
end
-- 12-26 §558 别人当主人的 Boss 在我这台是停了 AI 的替身，从不进战斗，游戏不会给它出血条 → 基础包 MOBBAR 替它注册（老基础包没有 = 没血条）。
-- BAR_R 内出、BAR_OFF_R 外收（用户：40 米内）；我当主人的那只是真怪，游戏自己会显示。me = 我的位置（观战 = 镜头）
MS.BAR_R, MS.BAR_OFF_R = 4000.0, 5000.0
local function barOff(l)
    local B = rawget(_G, "MOBBAR")
    if B and l.bar then pcall(B.off, l.bar, alive(l.a) and MS.sameActor(l.a, l.fname) and l.a or nil) end
    l.bar = nil
end
function MS.barStep(tn, me)
    local B = rawget(_G, "MOBBAR")
    if not B then return end
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        if l.h and l.role == "rep" and l.scaled and d and not d.dead and not (recOf(d) or {}).escort and alive(l.a) then      -- 随从（小雪的疯妇）没有 Boss 血条
            local at = l.pos or d
            local r = l.bar and MS.BAR_OFF_R or MS.BAR_R
            if (at.x - me.X) ^ 2 + (at.y - me.Y) ^ 2 > r ^ 2 then
                if l.bar then barOff(l) end
            else
                l.bar = l.bar or {}
                local ok, err = pcall(B.step, l.bar, l.a, tn, d.frac / MS.FRAC, nameOf(d), env.dispName and env.dispName(nameOf(d)) or nil, l.barEx)
                if not ok and not MS.barErr then MS.barErr = true; log("!! 庞镇生存（怪物）：替身血条出错：%s", tostring(err)) end
            end
        end
    end
end
-- park：Boss 走远 / 脱战 / 换角色时藏进引擎的实例池（不销毁，下次同一种直接拿，12-01 卡顿）；小怪藏进 stash（STASH_SEC 秒）；死了 / 对局结束照旧销毁
local function dropLocal(id, retire, park)
    local l = BOX__.locals[id]
    if not l then return end
    if l.addr then BOX__.byAddr[l.addr] = nil end
    BOX__.locals[id] = nil
    if l.bar then barOff(l) end
    if l.follow and env.engine.followEnd then pcall(env.engine.followEnd, l.a, l) end      -- 12-23 替身每帧跟着走的：先把根运动还回去再藏 / 判死
    if l.h and env.bossEngine then      -- Boss：引擎句柄（占用表 / 锁血 GE 由它清）
        if retire and env.bossEngine.die and l.a and alive(l.a) then      -- 12-23：先走游戏自己的死法，尸体和小怪一样过 CORPSE_SEC 秒收
            local fn = l.fname or fnameOf(l.a)
            local okC, okD, why = pcall(env.bossEngine.die, l.h)
            if okC and okD then
                BOX__.corpses[#BOX__.corpses + 1] = { a = l.a, at = t(), addr = l.addr, fname = fn }
                if l.addr then BOX__.corpseAddr[l.addr] = true end
                log("庞镇生存（怪物）：#%d Boss 走游戏自己的死亡（尸体 %.0f 秒后收）", id, MS.CORPSE_SEC)
                return
            end
            log("庞镇生存（怪物）：#%d Boss 没走游戏的死亡（%s），照旧当场收掉", id, tostring(okC and why or okD))
        end
        if retire and env.bossEngine.retire then pcall(env.bossEngine.retire, l.h)
        elseif park and env.bossEngine.park and not l.h.guardPending then pcall(env.bossEngine.park, l.h)
        else pcall(env.bossEngine.despawn, l.h) end
        return
    end
    if park and not retire and stashPut(id, l) then return end      -- 小怪：藏起来，一会儿内走回来直接放出来
    if l.a and alive(l.a) then
        local eng = env.engine
        if retire and eng.mobDie then      -- 12-01：先让游戏自己走死亡（暗杀能打完、有倒地动画），尸体过一会再拆
            local okC, okD, why = pcall(eng.mobDie, l.a)
            if okC and okD then
                BOX__.corpses[#BOX__.corpses + 1] = { a = l.a, at = t(), addr = l.addr, fname = l.fname }
                if l.addr then BOX__.corpseAddr[l.addr] = true end      -- 尸体仍算模组的怪：别被敌人死亡轮询当成玩家击杀再给一份掉落
                MS.nativeDeaths = (MS.nativeDeaths or 0) + 1
                if MS.nativeDeaths <= 3 then log("庞镇生存（怪物）：#%d 撤锁血、血改 0，走游戏自己的死亡（尸体 %.0f 秒后收）", id, MS.CORPSE_SEC) end
                return
            end
            if not MS.dieWarned then MS.dieWarned = true; log("!! 庞镇生存（怪物）：#%d 没能走游戏的死亡（%s），照旧当场收掉", id, tostring(okC and why or okD)) end
        end
        if retire and eng.mobRetire then pcall(eng.mobRetire, l.a) elseif eng.destroyMob then pcall(eng.destroyMob, l.a) end
    end
end
MS.CORPSE_SEC = 8.0
-- 尸体到时间拆掉（all = 全拆：结束 / 换世界）
local function sweepCorpses(all)
    local now_, keep = t(), {}
    for _, c in ipairs(BOX__.corpses) do
        if all or now_ - c.at >= MS.CORPSE_SEC then
            if alive(c.a) and env.engine.destroyMob and MS.sameActor(c.a, c.fname) then pcall(env.engine.destroyMob, c.a) end
            if c.addr then BOX__.corpseAddr[c.addr] = nil end
        else keep[#keep + 1] = c end
    end
    BOX__.corpses = keep
end
MS.sweepCorpses = sweepCorpses
local function ownString(d) return string.format("%d,%d,%d,%d,%d,%d,%d", d.id, d.owner, d.gen, r0(d.x), r0(d.y), r0(d.z), d.frac) end
local function claim(d, why)      -- 我来当主人：下一代
    d.gen, d.owner, d.heardAt = d.gen + 1, pid(), t()
    BOX__.ownQ[#BOX__.ownQ + 1] = ownString(d)
end
function MS.resync()      -- 12-23 换了房主：编号换了，中间那一下发的认领可能被丢 → 我管着的怪再报一遍（同一代，重复无害）
    for _, d in pairs(BOX__.defs) do
        if d.owner == pid() and not d.dead and not d.placeholder then BOX__.ownQ[#BOX__.ownQ + 1] = ownString(d) end
    end
end
local function release(id, why)      -- 我是主人：交还（同一代、带最后位置）
    local d, l = BOX__.defs[id], BOX__.locals[id]
    if not d or d.owner ~= pid() then return end
    if why ~= "leash" and l and alive(l.a) and env.locOf then
        local at = env.locOf(l.a)
        if at then d.x, d.y, d.z = at.X, at.Y, at.Z end
    end
    d.owner = 0
    BOX__.ownQ[#BOX__.ownQ + 1] = ownString(d)
end

-- ---------------------------------------------------------------- 名单（各台按种子自己算）
local function bossString(d)
    return string.format("%d,%d,%d,%d,%d,%d,%d,%d", d.id, d.boss, stageCode(d.stage), r0(d.x), r0(d.y), r0(d.z), r0(d.yaw), d.by or 0)
end
local function addDef(d)
    local old = BOX__.defs[d.id]
    if old and old.placeholder then      -- 死讯先到（消息乱序）：补上名单内容，但不复活
        for k, v in pairs(d) do if k ~= "frac" and k ~= "owner" and k ~= "gen" then old[k] = v end end
        old.placeholder, old.knownAt = nil, t()
        if old.boss or old.comp then MS.bossVer = MS.bossVer + 1 end      -- 12-21 Boss 名单 / 生死变了的计数（里武林状态行按它重算）
        if old.dead and old.comp and MS.groupSettle then MS.groupSettle(old) end      -- 主 Boss 的在补完同伴后（addCompanions）结算
        return old
    end
    if old then return old end
    d.frac, d.owner, d.gen = MS.FRAC, 0, 0
    d.knownAt = t()      -- 我这台什么时候知道有它的（MS.groupSettle：补名单补来的死 Boss 不给奖励）
    d.hx, d.hy, d.hz = d.x, d.y, d.z      -- 出生点（脱战没人接手时回这里）
    BOX__.defs[d.id] = d
    if d.boss or d.comp then MS.bossVer = MS.bossVer + 1 end
    if d.boss and d.id > BOX__.bossNext then BOX__.bossNext = d.id end
    return d
end
local function tally()
    local n, e, dead, total = 0, 0, 0, 0
    for _, d in pairs(BOX__.defs) do
        if d.dead then dead = dead + 1 end
        if not d.placeholder then
            total = total + 1
            if not d.dead and not d.boss then if d.elite then e = e + 1 else n = n + 1 end end
        end
    end
    return n, e, dead, total
end
MS.counts = tally
local function bossCount() local n = 0; for _, d in pairs(BOX__.defs) do if d.boss and not d.placeholder then n = n + 1 end end; return n end
-- 种子随机数（各台结果一样，不用 math.random）：FNV-1a 32 位 + 线性同余
local function hash32(str)
    local h = 2166136261
    for i = 1, #str do h = ((h ~ str:byte(i)) * 16777619) & 0xFFFFFFFF end
    return h
end
-- 12-01 卡顿：开局按种子定这局的 Boss（pbz_royale ROY.planBosses），各台一样；调用方自己把难度写进 tag
function MS.seedRng(tag)
    local x = hash32(BOX__.seedStr .. "|" .. tostring(tag))
    if x == 0 then x = 1 end
    return function(n)
        x = (x * 1664525 + 1013904223) & 0xFFFFFFFF
        local r = x / 4294967296.0
        if n then return math.floor(r * n) + 1 end
        return r
    end
end
BOX__.tierTag = ""      -- 12-01：种子带上这局难度（各档名单不同，同一个点挑出来的怪不能对不上）
local function rng(tag)
    local x = hash32(BOX__.seedStr .. BOX__.tierTag .. "|" .. tag)
    if x == 0 then x = 1 end
    return function(n)
        x = (x * 1664525 + 1013904223) & 0xFFFFFFFF
        local r = x / 4294967296.0
        if n then return math.floor(r * n) + 1 end
        return r
    end
end
MS.rng = rng
local function shuffled(n, tag)
    local R, o = rng(tag), {}
    for i = 1, n do o[i] = i end
    for i = n, 2, -1 do local j = R(i); o[i], o[j] = o[j], o[i] end
    return o
end
-- 12-21 用户"第一批怪用前两个难度的怪物池，第二批（复活）起用全怪物池"：名单带 src（来自哪一档，只有挑战的三档合表有）时，
-- 第一批只挑 src <= FIRST_SRC_MAX 的；挑出来是空的就退回全表
MS.FIRST_SRC_MAX = 2
local function recPool(elite, first)
    local out, all = {}, {}
    for i, r in ipairs(listOf("mobs")) do
        local tier = r.tier or 1
        if (elite and tier >= 3) or (not elite and tier <= 2) then
            all[#all + 1] = i
            if not (first and r.src and r.src > MS.FIRST_SRC_MAX) then out[#out + 1] = i end
        end
    end
    if #out == 0 then return all end
    return out
end
MS.recPool = recPool
local function slotId(elite, k) return (elite and MS.NORMAL_SLOTS or 0) + k end
MS.slotId = slotId
-- 算出这局的刷新点（每个点一只）。各台按同一个种子，结果一样；只算一次
local function build()
    if BOX__.built[1] then return 0 end
    local tier
    if env.tier then
        tier = env.tier()
        if tier == nil then      -- 房主的规则（难度）还没收到：先不算（名单 / 种子都跟难度走），收到后下一拍再算
            if not MS.tierWaitLogged then MS.tierWaitLogged = true; log("庞镇生存（怪物）：还没收到房主定的难度，先不算刷新点") end
            return 0
        end
        BOX__.tierTag = ":t" .. tostring(tier)
    end
    if env.spotR then      -- 12-03 小怪密度：房主定的米数（各台一样，名单 / 编号按它排）
        local m = tonumber(env.spotR())
        if m then MS.SPOT_R = m > 0 and m * 100 or 300 end      -- 0 = 不限制：只合并重叠记了两遍的点（3 米内）
    end
    local chance = 1      -- 12-03 每个点刷几成（房主定，%），乘在 DENSITY 上
    if env.spawnChance then
        local c = tonumber(env.spawnChance())
        if c and c > 0 and c <= 100 then chance = c / 100 end
    end
    BOX__.built[1] = true
    local pts = env.points and env.points() or {}
    local made, dup = 0, 0
    local taken = {}
    for _, kind in ipairs({ "elite", "normal" }) do      -- 精英先占点：普通点和 Boss 点重合时留精英
        local elite = kind == "elite"
        local pool = (elite and pts.elite or pts.normal) or {}
        local recs = recPool(elite, true)
        local dens = math.max(0, math.min(1, ((MS.DENSITY or {})[kind] or 1) * chance))
        if #pool > 0 and #recs > 0 and dens > 0 then
            local order = shuffled(#pool, "order:" .. kind)
            local R = rng("kind:" .. kind)
            local k = 0
            for i = 1, #pool do
                local p = pool[order[i]]
                local rkeep, rrec, ryaw = R(), R(#recs), R()      -- 每个点固定掷 3 次，各台对得上
                local near = false
                for _, q in ipairs(taken) do
                    if (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 < MS.SPOT_R ^ 2 and math.abs((q.z or 0) - (p.z or 0)) < 500 then near = true; break end
                end
                if near then dup = dup + 1
                elseif rkeep < dens and k < (elite and MS.ELITE_SLOTS or MS.NORMAL_SLOTS) then
                    k = k + 1
                    taken[#taken + 1] = p
                    addDef({ id = slotId(elite, k), rec = recs[rrec], elite = elite, x = p.x, y = p.y, z = p.z or 0,
                             yaw = p.yaw or (ryaw * 360 - 180), wave = 1, slot = k })
                    made = made + 1
                end
            end
        end
    end
    if made > 0 then
        local n2, e2 = tally()
        log("庞镇生存（怪物）：按种子算出刷新点 %d 个（普通 %d / 精英 %d；点位 普通 %d、精英 %d，重合去掉 %d 个（%.0f 米内算一个）；难度 %s、名单 %d 种），有人走近才生成；每个点 %d%% 有怪",
            made, n2, e2, #(pts.normal or {}), #(pts.elite or {}), dup, MS.SPOT_R / 100, tostring(tier or "-"), #listOf("mobs"), math.floor(chance * 100 + 0.5))
    end
    return made
end
MS.build = build
-- 收到怪物编号时我还没算（还没进交手 / 中途进来）：当场算
local function ensure(id)
    if id and id <= MS.BOSS_BASE then build() end
end
-- 排一个共享 Boss（同一阶段只排一次；11-30 起谁都可以排）。rec = DATA.BOSSES 里的记录，pos = { x, y, z }。返回编号 / nil
local function bossId(stage)
    local c = stageCode(stage)
    if not c then return nil end
    if c <= 99 then return MS.BOSS_BASE + 1 + c end
    return MS.BOSS2_BASE + c
end
MS.bossId = bossId
function MS.addBoss(stage, rec, pos)
    if not BOX__.active or stageCode(stage) == nil or type(rec) ~= "table" or type(pos) ~= "table" then return nil end
    local id = bossId(stage)
    if BOX__.defs[id] and not BOX__.defs[id].placeholder then return id end
    local bidx
    for i, r in ipairs(listOf("bosses")) do if r.id == rec.id then bidx = i; break end end
    if not bidx then return nil end
    local x, y, z = tonumber(pos.x or pos.X), tonumber(pos.y or pos.Y), tonumber(pos.z or pos.Z)
    if not (x and y and z) then return nil end
    local d = addDef({ id = id, boss = bidx, stage = stage, rec = 0, elite = false, x = x, y = y, z = z, yaw = tonumber(pos.yaw) or 0, wave = 1, by = pid() })
    MS.addCompanions(d)
    send("M_BOSS", bossString(d))
    log("庞镇生存（怪物）：排 Boss #%d %s（%s）在 (%.0f, %.0f, %.0f)", d.id, tostring(rec.name or rec.id), stage, x, y, z)
    return d.id
end
function MS.bossDef(stage) for _, d in pairs(BOX__.defs) do if d.boss and not d.comp and d.stage == stage then return d end end end
-- ---------------------------------------------------------------- Boss 同伴（12-01：双 Boss，数据表 finals / bosses 的 companions）
-- 同伴不单独排、不单独发：各台收到主 Boss（M_BOSS）就按它的记录 + 位置自己算出同伴（编号 = COMP_BASE + 阶段号 × 4 + 第几个，位置在主 Boss 两侧）。
-- 每个同伴照常有自己的主人 / 血量 / 死讯（认领、对账、M_DEAD 都按编号），但"打完"= 主 Boss 和所有同伴都倒了，结算只一次（groupSettle）
-- 12-01 用户"boss 的名字上也标记一下等级"：本机已生成 = 它生成时定的等级（写进去读回的那个），没生成 = nil（调用方用当前世界等级）。
-- stage 可以是 "final#2" 这种同伴键（d.comp = 2）
function MS.bossLevel(stage)
    local st, k = tostring(stage):match("^(.-)#(%d+)$")
    st, k = st or tostring(stage), tonumber(k)
    for id, d in pairs(BOX__.defs) do
        if d.boss and d.stage == st and ((k == nil and not d.comp) or d.comp == k) then
            local l = BOX__.locals[id]
            if not l then return nil end
            return (l.lvSet and tonumber(l.lvSet.lv)) or l.level
        end
    end
    return nil
end
function MS.compId(mainId, k)
    if mainId > MS.BOSS2_BASE then return MS.COMP2_BASE + (mainId - MS.BOSS2_BASE) * 4 + k end      -- 12-03 阶段号 ≥ 100
    return MS.COMP_BASE + (mainId - MS.BOSS_BASE - 1) * 4 + k
end
local function compPos(main, k)
    local side = (k % 2 == 1) and 1 or -1
    local dist = MS.COMP_R * math.ceil(k / 2)
    local a = math.rad((main.yaw or 0) + 90)
    return main.x + math.cos(a) * dist * side, main.y + math.sin(a) * dist * side, main.z
end
function MS.addCompanions(main)
    local rec = listOf("bosses")[main.boss]
    local list = rec and rec.companions or {}
    for k = 1, MS.COMP_MAX do
        local cid = MS.compId(main.id, k)
        local c = list[k]
        local old = BOX__.defs[cid]
        if c then
            local x, y, z = compPos(main, k)
            if old and not old.placeholder and not old.dead and old.gen == 0 then      -- 排的人换了（同时排）：还没人认领就跟着换
                old.boss, old.x, old.y, old.z, old.yaw, old.by = main.boss, x, y, z, main.yaw, main.by
                old.hx, old.hy, old.hz = x, y, z
                MS.bossVer = MS.bossVer + 1
            elseif not old or old.placeholder then
                addDef({ id = cid, boss = main.boss, comp = k, parent = main.id, stage = main.stage, rec = 0, elite = false,
                         x = x, y = y, z = z, yaw = main.yaw, wave = 1, by = main.by })
            end
        elseif old and not old.placeholder and old.gen == 0 and not old.dead then
            BOX__.defs[cid] = nil      -- 换成的那个 Boss 没这么多同伴
            MS.bossVer = MS.bossVer + 1
        end
    end
    if main.dead then MS.groupSettle(main) end      -- 死讯比名单先到的主 Boss：同伴补齐了再看是不是全倒
end
function MS.members(main)
    local out = {}
    for k = 1, MS.COMP_MAX do
        local c = BOX__.defs[MS.compId(main.id, k)]
        if c and c.comp then out[#out + 1] = c end
    end
    return out
end
-- 12-10：最近 sec 秒内整组倒下的 Boss 的出生点（{x, y, at}）。只收主 Boss、收到过 M_BOSS 的（占位的没有位置）；
-- 整组倒下的时刻 = 主 Boss 和同伴里最晚倒的那只。无限局打完的行会从标记表撤掉，所以直接看这里的名单
function MS.deadBossSpots(sec)
    local out, tn = {}, t()
    for _, d in pairs(BOX__.defs) do
        if d.boss and not d.comp and not d.placeholder and MS.groupDead(d) then
            local at = d.deadAt
            for _, c in ipairs(MS.members(d)) do if c.deadAt and (not at or c.deadAt > at) then at = c.deadAt end end
            if at and tn - at < sec then out[#out + 1] = { x = d.hx or d.x, y = d.hy or d.y, at = at, stage = d.stage } end
        end
    end
    return out
end
function MS.groupDead(main)
    if not main or not main.dead then return false end
    for _, c in ipairs(MS.members(main)) do if not c.dead then return false end end
    return true
end
-- 一个成员倒了：全倒了才结算一次。掉落给打倒主 Boss 的人（各台都知道、和消息先后无关，不会两台都给或都不给）
MS.DOWN_KNOWN = 5.0
function MS.groupSettle(d)
    local main = d.comp and BOX__.defs[d.parent] or d
    if not main or main.placeholder or main.comp then return end
    local members = MS.members(main)
    if not MS.groupDead(main) then
        if #members > 0 then
            local left = 0
            for _, c in ipairs(members) do if not c.dead then left = left + 1 end end
            log("庞镇生存（Boss）：#%d %s 倒了，%s还有 %d 个没倒，等全倒再结算", d.id, nameOf(d), main.dead and "同伴" or "主 Boss / 同伴", left + (main.dead and 0 or 1))
        end
        return
    end
    if main.groupDone then return end
    main.groupDone = true
    -- 12-23 每台都知道一次"这个 Boss 打完了"（不管谁打死的）。中途进来 / 回来的人一次补来的旧死讯不算：那种是刚知道有它就已经死了
    if env.onBossDown and t() - (main.knownAt or t()) >= MS.DOWN_KNOWN then
        local ok, err = pcall(env.onBossDown, { id = main.id, stage = main.stage, name = nameOf(main), killer = main.killer })
        if not ok then log("!! 庞镇生存（Boss）：打完的通知出错 %s", tostring(err)) end
    end
    if #members > 0 then
        log("庞镇生存（Boss）：#%d %s 和 %d 个同伴都倒了，掉落给打倒主 Boss 的 %s 号", main.id, nameOf(main), #members, tostring(main.killer))
    end
    if main.killer == pid() and not main.rewarded then
        main.rewarded = true
        local comps = {}
        for _, c in ipairs(members) do comps[#comps + 1] = recOf(c) end
        local ok, err = pcall(env.onKill or function() end, { id = main.id, elite = false, name = nameOf(main), boss = true, stage = main.stage,
                                                              rec = recOf(main), companions = comps })
        if not ok then log("!! 庞镇生存（怪物）：击杀奖励出错 %s", tostring(err)) end
    end
end

-- ---------------------------------------------------------------- 主人：扣血 / 判死
local function confirmDead(d, killer)
    d.dead, d.killer, d.frac = true, killer, 0
    if d.boss or d.comp then MS.bossVer = MS.bossVer + 1 end
    d.deadAt = d.deadAt or t()      -- 12-10 用户：Boss 死后同一点位 15 分钟内不再刷（ROY.BOSS_SPOT_CD），各台按自己收到死讯的时刻算
    if BOX__.locals[d.id] then dropLocal(d.id, true) end
    if d.boss then MS.groupSettle(d); return end      -- 共享 Boss（含同伴）：全倒了才结算一次
    if d.placeholder and d.id > MS.BOSS_BASE then return end      -- 还没收到的 Boss / 同伴：补上名单时再结算
    if killer == pid() and not d.rewarded then
        d.rewarded = true
        local ok, err = pcall(env.onKill or function() end, { id = d.id, elite = d.elite, name = nameOf(d), boss = d.boss ~= nil, stage = d.stage, rec = recOf(d), revive = d.revive })
        if not ok then log("!! 庞镇生存（怪物）：击杀奖励出错 %s", tostring(err)) end
    end
end
-- 12-01 可能打不死的 Boss（数据表 finals / bosses 的 done_hp，0–1）：血量比例 ≤ 它就算打完。只有主人判（共享血量的权威），
-- 判了走和死亡同一条路（confirmDead + 广播 M_DEAD，击杀者 = 最后打它的人），所以掉落只在击杀者那台给一次、各台一样收掉它
function MS.doneFrac(d)
    if not (d and d.boss) then return nil end
    local r = recOf(d)
    local h = r and tonumber(r.done_hp)
    if not (h and h > 0 and h < 1) then return nil end
    return math.floor(h * MS.FRAC + 0.5)
end
function MS.reachedDone(d, why)
    local lim = MS.doneFrac(d)
    if not lim or d.dead or d.frac > lim then return false end
    log("庞镇生存（Boss）：#%d %s（%s）血量 %.1f%% 到 done_hp %.1f%% 算打完（%s，最后一击 %s 号）", d.id, nameOf(d), tostring(d.stage),
        d.frac / MS.FRAC * 100, lim / MS.FRAC * 100, tostring(why), tostring(d.lastHitBy or "?"))
    return true
end
-- 主人每秒查一次（挨打时已经当场查过；这里兜别的路径改了血量的情况）
MS.DONE_SEC = 1.0
local function doneCheck(tn)
    if tn - (MS.doneAt or -1e9) < MS.DONE_SEC then return end
    MS.doneAt = tn
    for id, d in pairs(BOX__.defs) do
        if d.boss and not d.dead and not d.placeholder and d.owner == pid() and d.frac > 0 and MS.reachedDone(d, "每秒检查") then
            local killer = d.lastHitBy or pid()
            if not env.participant(killer) then killer = pid() end
            local gen = d.gen
            d.frac = 0
            confirmDead(d, killer)
            send("M_DEAD", string.format("%d,%d,%d", id, killer, gen))
        end
    end
end
-- 12-01 三面魔偶的原版流程 BPF_SanTouWaWa_Teleport 会把玩家传到 SanTouWaWaTeleportPoint（关卡流程按标签触发；单独生成的应该不会）。
-- 身边有 Boss 时我一拍里挪了 JUMP_R 以上就记一笔（只记，不拦）
MS.JUMP_R = 5000.0
-- （lastMe 装箱成 BOX__.lastMe，拆分大文件）
local function jumpWatch(me)
    if not me then BOX__.lastMe = nil; return end
    local prev = BOX__.lastMe
    BOX__.lastMe = { X = me.X, Y = me.Y, Z = me.Z }
    if not prev then return end
    local dd = (me.X - prev.X) ^ 2 + (me.Y - prev.Y) ^ 2 + (me.Z - prev.Z) ^ 2
    if dd < MS.JUMP_R ^ 2 then return end
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        if l.h and d and d.boss and not d.dead then
            MS.jumpN = (MS.jumpN or 0) + 1
            if MS.jumpN <= 5 then
                log("!! 庞镇生存（Boss）：Boss #%d %s 在本机时我一下被挪了 %.0f 米（%.0f, %.0f, %.0f → %.0f, %.0f, %.0f），可能是 Boss 的传送流程，也可能是铃铛 / 复活",
                    id, nameOf(d), math.sqrt(dd) / 100, prev.X, prev.Y, prev.Z, me.X, me.Y, me.Z)
            end
            return
        end
    end
end

-- 12-01 我是主人：怪打怪掉了 permille（开关关着不认）。扣到 0 = 死，击杀者 0（谁也不给奖励）；之后玩家再打中就记玩家
-- 12-10 用户"Boss 不吃小怪伤害去掉"：Boss 也认（以前 d.boss 直接不认、还原），done_hp 到了同样算怪打完、谁也不给
function MS.npcHit(id, permille, lethal)
    local d = BOX__.defs[id]
    if not BOX__.active or not d or d.dead or d.placeholder or d.owner ~= pid() or permille < 0 then return false end
    if not (env.mobFight and env.mobFight() == true) then return false end
    local r = BOX__.rates[0]
    local now = t()
    if not r or now - r.at >= 1 then r = { at = now, total = 0 }; BOX__.rates[0] = r end
    permille = math.min(permille, MS.HIT_MAX, math.max(0, MS.HIT_RATE - r.total))
    if permille <= 0 and not lethal then return false end
    r.total = r.total + permille
    d.frac = math.max(0, d.frac - permille)
    if lethal then d.frac = 0 end
    d.hpDirty = true
    d.lastHitBy = nil
    do local l = BOX__.locals[id]; if l then l.lastHitAt, l.lastHitKind = now, l.npcHitKind or "怪" end end
    if d.frac > 0 and MS.reachedDone(d, "怪打") then d.frac = 0 end
    if d.frac <= 0 then
        local gen = d.gen
        confirmDead(d, 0)
        send("M_DEAD", string.format("%d,%d,%d", id, 0, gen))
        log("庞镇生存（怪物互殴）：#%d %s%s 被怪打死，没人拿奖励（主人 %d 判）", id, d.boss and ("Boss " .. tostring(d.stage) .. " ") or (d.elite and "精英 " or ""), nameOf(d), pid())
    end
    return true
end
-- 我是主人：from 打了 permille（万分比），lethal = 打到了锁血底线。扣到 0 = 死，击杀者 = from。返回 true = 认了
-- 12-27 别人报来的伤害等一小会再算：他的替身那一下被怪挡住 / 打在盾上 = 不扣血（同登楼）
MS.judge = {}
function MS.judgeStep(tn)
    while MS.judge[1] and tn - MS.judge[1].at >= env.engine.JUDGE_WAIT do
        local q = table.remove(MS.judge, 1)
        local l = BOX__.locals[q.id]
        local ok, blocked, missed
        if l and l.a == q.a and alive(l.a) then
            l.used = l.used or {}
            ok, blocked, missed = pcall(env.engine.judgeHits, l.a, q.from, q.n, q.clock, env.pidOf, l.used)
        end
        if not ok then blocked, missed = 0, 0 end
        if blocked > 0 then BOX__.defs[q.id].hpDirty = true; MS.blockN = (MS.blockN or 0) + 1; if MS.blockN <= 5 then log("庞镇生存（怪物）：#%d %s 挡住了 %d 号的攻击", q.id, nameOf(BOX__.defs[q.id]), q.from) end end
        if missed > 0 and q.sc > 0 then env.engine.shachiCut(l.a, q.sc * missed) end
        if ok and (q.sh or 0) > 0 then env.engine.shieldCut(l.a, q.sh, missed) end
        if blocked < 1 then MS.hit(q.id, q.from, math.floor(q.v * (1 - blocked) + 0.5), q.le) end
    end
end
-- 队友替身正在打的那只（最近的活怪）该除多少（基础包 MOBDIV）
function MS.allyDiv(pup)
    if not BOX__.active or not env.engine.allyMul then return nil end
    local at = pup:K2_GetActorLocation()
    local best, lv, a
    for id, l in pairs(BOX__.locals) do
        local d = BOX__.defs[id]
        if d and not d.dead and l.level and alive(l.a) then
            local p = l.a:K2_GetActorLocation()
            local dd = (p.X - at.X) ^ 2 + (p.Y - at.Y) ^ 2
            if not best or dd < best then best, lv, a = dd, (l.lvSet and tonumber(l.lvSet.lv)) or l.level, l.a end
        end
    end
    return lv and env.engine.allyMul(lv, a) or nil
end
function MS.hit(id, from, permille, lethal)
    local d = BOX__.defs[id]
    if not BOX__.active or not d or d.dead or d.placeholder or d.owner ~= pid() or not env.participant(from) or permille < 0 then return false end
    if from ~= pid() then
        local q = posOf(from)
        if q and (q.x - d.x) ^ 2 + (q.y - d.y) ^ 2 > MS.HIT_R ^ 2 then return false end
    end
    local r = BOX__.rates[from]
    local now = t()
    if not r or now - r.at >= 1 then r = { at = now, total = 0 }; BOX__.rates[from] = r end
    permille = math.min(permille, MS.HIT_MAX, math.max(0, MS.HIT_RATE - r.total))
    if permille <= 0 and not lethal then return false end
    r.total = r.total + permille
    d.frac = math.max(0, d.frac - permille)
    if lethal then d.frac = 0 end
    d.hpDirty = true
    d.lastHitBy = from
    do      -- 12-03 战斗上限：只有玩家打中才算"挨打马上醒"；顺带记最近一次谁打的（诊断用）
        local l = BOX__.locals[id]
        if l then l.pHitAt, l.lastHitAt, l.lastHitKind = now, now, (from == pid() and "我" or (tostring(from) .. " 号玩家")) end
    end
    if d.frac > 0 and MS.reachedDone(d, "挨打") then d.frac = 0 end      -- 12-01 done_hp：到阈值就算打完，和死亡一样结算
    if d.frac <= 0 then
        local gen = d.gen
        confirmDead(d, from)
        send("M_DEAD", string.format("%d,%d,%d", id, from, gen))
        log("庞镇生存（怪物）：#%d %s%s 被 %d 号击杀（主人 %d 判）", id, d.boss and ("Boss " .. tostring(d.stage) .. " ") or (d.elite and "精英 " or ""), nameOf(d), from, pid())
    end
    return true
end

-- ---------------------------------------------------------------- 消息
local function sendNames()
    local list = {}
    for path, idx in pairs(BOX__.nameOut) do list[#list + 1] = { idx, path } end
    table.sort(list, function(a, b) return a[1] < b[1] end)
    for _, it in ipairs(list) do send("M_NAME", it[1] .. "," .. it[2]) end
end
-- 12-21 用户"复活换怪"：第 ep 次复活后这只的种类 = 种子 + ep + 编号在全怪物池里抽（各台一样）。
-- 中途进来的人没经历那次复活：收到认领的代数（第 ep 次复活后 ≥ ep × REVIVE_GEN）时按它补抽，本机已生成的旧种类收掉重生成
MS.REVIVE_REROLL = true
local function recForEpoch(d, ep, why)
    if not MS.REVIVE_REROLL or d.boss or not ep or ep < 1 or ep == (d.recEp or 0) then return false end
    local recs = recPool(d.elite, false)
    if #recs == 0 then return false end
    local nr = recs[rng("revive:" .. ep .. ":" .. tostring(d.id))(#recs)]
    d.recEp = ep
    if nr == d.rec then return false end
    d.rec = nr
    if why and BOX__.locals[d.id] then
        dropLocal(d.id, true)
        log("庞镇生存（小怪复活）：#%d 按第 %d 次复活换成 %s（%s），本机旧的收掉重生成", d.id, ep, tostring(nameOf and nameOf(d) or nr), why)
    end
    return true
end
MS.recForEpoch = recForEpoch
-- 主人认领 / 交还：各台按同一规则定，不靠仲裁。返回 true = 记下了
local function onOwn(from, id, owner, gen, x, y, z, frac)
    local d = BOX__.defs[id]
    if not d or d.dead or d.placeholder then return false end
    if owner == 0 then      -- 交还：只认当前主人、同一代（脱战回出生点时血量回满，主人说了算）
        if from ~= d.owner or gen ~= d.gen then return false end
        d.owner, d.x, d.y, d.z, d.st, d.frac, d.heardAt = 0, x, y, z, nil, frac, nil
        return true
    end
    if owner ~= from then return false end      -- 只能认领给自己
    local better = gen > d.gen or (gen == d.gen and d.owner ~= 0 and owner < d.owner)
    if not better then
        if d.owner == pid() and gen <= d.gen then BOX__.ownQ[#BOX__.ownQ + 1] = ownString(d) end      -- 我赢了：再告诉他一次
        return false
    end
    if d.owner == pid() and BOX__.locals[id] and BOX__.locals[id].role == "own" then
        log("庞镇生存（怪物）：#%d 主人让给 %d 号（第 %d 代）", id, from, gen)
    end
    d.owner, d.gen, d.heardAt, d.st = owner, gen, t(), nil
    recForEpoch(d, math.floor(gen / MS.REVIVE_GEN), "收到认领")
    d.x, d.y, d.z = x, y, z
    if frac < d.frac then d.frac = frac end
    return true
end
function MS.onMessage(from, op, data)
    -- 12-02：M_SYNC 观众（不上场）也能发——只让各主人重发自己的认领，每人 3 秒最多服务一次
    local anyone = op == "M_SYNC" and type(from) == "number"
    if not BOX__.active or type(op) ~= "string" or from == pid() or not anyone and not env.participant(from) and from ~= env.hostPid() then return false end
    BOX__.counts.recv[op] = (BOX__.counts.recv[op] or 0) + 1
    data = data or ""
    if not anyone and not env.participant(from) then return false end
    if op == "M_BOSS" then      -- 谁都可以排；同一阶段撞了、还没人认领时，排的人 pid 小的为准
        local f = items(data)
        f = f and #f == 1 and f[1]
        if not f or #f ~= 8 then return false end
        local id, bidx, stage = int(f[1], MS.BOSS_BASE + 1, MS.MAX_ID), int(f[2], 1, 256), stageName(int(f[3], 0, MS.STAGE_MAX))
        local x, y, z, yaw = int(f[4], -10000000, 10000000), int(f[5], -10000000, 10000000), int(f[6], -10000000, 10000000), int(f[7], -36000, 36000)
        local by = int(f[8], 1, 2147483647)
        if not (id and bidx and stage and x and y and z and yaw and by and listOf("bosses")[bidx]) or id ~= bossId(stage) then return false end
        local d = BOX__.defs[id]
        if d and not d.placeholder then
            if d.dead or d.gen ~= 0 or not (by < (d.by or 2147483647)) then return true end      -- 已经有人认领 / 我这份排的人 pid 更小：不换
            log("庞镇生存（怪物）：%s Boss 两人同时排了，用 %d 号排的（替掉 %d 号的）", stage, by, d.by or 0)
            d.boss, d.x, d.y, d.z, d.yaw, d.by = bidx, x, y, z, yaw, by
            d.hx, d.hy, d.hz = x, y, z
            MS.addCompanions(d)
            return true
        end
        MS.addCompanions(addDef({ id = id, boss = bidx, stage = stage, rec = 0, elite = false, x = x, y = y, z = z, yaw = yaw, wave = 1, by = by }))
        return true
    elseif op == "M_SUM" then      -- 谁都发；他知道得比我多就点名找他要
        local f = fields(data)
        local nb, dead = int(f[1], 0, MS.MAX_ID), int(f[2], 0, MS.MAX_ID)
        if #f ~= 2 or not nb or not dead then return false end
        build()
        local _, _, myDead = tally()
        if (nb > bossCount() or dead > myDead) and t() - BOX__.lastSyncReq >= 3 then
            BOX__.lastSyncReq = t()
            MS.syncSerial = (MS.syncSerial or 0) + 1
            send("M_SYNC", string.format("%d,%d", from, MS.syncSerial))      -- 带序号：躲开可靠通道按内容去重
            log("庞镇生存（怪物）：%d 号知道得更多（Boss %d / 死 %d，我 %d / %d），找他要全量", from, nb, dead, bossCount(), myDead)
        end
        return true
    end

    if op == "M_NAME" then
        local idx, path = data:match("^(%d+),(/[%w_/%.%-]+)$")
        idx = int(idx, 1, 4096)
        if not idx or #path > 180 then return false end
        BOX__.nameIn[from] = BOX__.nameIn[from] or {}
        BOX__.nameIn[from][idx] = path
    elseif op == "M_OWN" then
        local list = items(data)
        if not list then return false end
        for _, f in ipairs(list) do
            local id, owner, gen = int(f[1], 1, MS.MAX_ID), int(f[2], 0, 2147483647), int(f[3], 0, 2147483647)
            ensure(id)
            local x, y, z = int(f[4], -10000000, 10000000), int(f[5], -10000000, 10000000), int(f[6], -10000000, 10000000)
            local frac = int(f[7], 0, MS.FRAC)
            if #f == 7 and id and owner and gen and x and y and z and frac then onOwn(from, id, owner, gen, x, y, z, frac) end
        end
    elseif op == "M_ST" then
        local list = items(data)
        if not list then return false end
        for _, f in ipairs(list) do
            local id = int(f[1], 1, MS.MAX_ID)
            ensure(id)
            local d = id and BOX__.defs[id]
            if #f == 10 and d and not d.dead and d.owner == from then
                local s = { x = int(f[2], -10000000, 10000000), y = int(f[3], -10000000, 10000000), z = int(f[4], -10000000, 10000000),
                            yaw = int(f[5], -360, 360), actSeq = int(f[6], 0, 2147483647), act = int(f[7], 0, 4096), abil = int(f[8], 0, 4096),
                            target = int(f[9], 0, 2147483647), frac = int(f[10], 0, MS.FRAC) }
                if d.st and d.st.vx and t() - d.st.at < 1.0 and s.frac then      -- 12-25 位置包正在来：这条走可靠通道、可能是晚到的旧位置，只要血量
                    d.heardAt, d.frac = t(), s.frac
                elseif s.x and s.y and s.z and s.yaw and s.actSeq and s.act and s.abil and s.target and s.frac then
                    local names = BOX__.nameIn[from] or {}
                    s.actPath = s.act == 0 and "" or names[s.act]      -- 名字还没到 = nil：先不动，等下一包
                    s.abilPath = s.abil > 0 and names[s.abil] or ""
                    if s.abil > 0 and not names[s.abil] and env.engine and env.engine.nameWait and env.engine.nameWait(d, s.actSeq, t()) then s.actPath = nil end
                    s.at = t()
                    d.x, d.y, d.z, d.yaw, d.st, d.heardAt = s.x, s.y, s.z, s.yaw, s, t()
                    d.frac = s.frac      -- 主人说了算
                end
            end
        end
    elseif op == "M_HIT" then      -- 发给主人的；我不是这只的主人就不管
        local list = items(data)
        if not list then return false end
        for _, f in ipairs(list) do
            local id, v = int(f[1], 1, MS.MAX_ID), int(f[2], 0, MS.FRAC)
            local ext = not id and env.engine.HIT_EXT and int(f[1], env.engine.HIT_EXT + 1, env.engine.HIT_EXT + MS.MAX_ID)
            local xd = ext and BOX__.defs[ext - env.engine.HIT_EXT]
            if xd and #f == 3 and xd.owner == pid() then      -- 附加条目：几成杀气、几刀，说的是紧跟着的那一条
                xd.ext = xd.ext or {}
                xd.ext[from] = { int(f[3], 0, 99) or 1, env.engine.extRead(f[2]) }
            elseif #f == 3 and id and v and (f[3] == "0" or f[3] == "1") and BOX__.defs[id] and BOX__.defs[id].owner == pid() then
                local d, l = BOX__.defs[id], BOX__.locals[id]
                local x = d.ext and d.ext[from]
                d.ext = nil
                if l and alive(l.a) and env.engine.judgeHits and not (x and x[1] == 0) then MS.judge[#MS.judge + 1] = { id = id, a = l.a, from = from, v = v, le = f[3] == "1", at = t(), clock = os.clock(), n = x and x[1] or 1, sc = x and x[2] or 0, sh = x and x[3] or 0 }
                else MS.hit(id, from, v, f[3] == "1") end
            end
        end
    elseif op == "M_HITN" then      -- 12-01 怪物互殴的伤害（谁的机器上看到都报给主人；主人按自己的开关认不认）
        local list = items(data)
        if not list then return false end
        for _, f in ipairs(list) do
            local id, v = int(f[1], 1, MS.MAX_ID), int(f[2], 0, MS.FRAC)
            if #f == 3 and id and v and (f[3] == "0" or f[3] == "1") and BOX__.defs[id] and BOX__.defs[id].owner == pid() and env.participant(from) then MS.npcHit(id, v, f[3] == "1") end
        end
    elseif op == "M_DEAD" then      -- 只认当前主人（或更新一代的主人）发的
        local list = items(data)
        if not list then return false end
        for _, f in ipairs(list) do
            local id, killer, gen = int(f[1], 1, MS.MAX_ID), int(f[2], 0, 2147483647), int(f[3], 0, 2147483647)      -- 击杀者 0 = 被怪打死
            if #f == 3 and id and killer and gen then
                ensure(id)
                local d = BOX__.defs[id]
                if not d then
                    d = { id = id, rec = 1, x = 0, y = 0, z = 0, wave = 1, frac = 0, owner = 0, gen = gen, placeholder = true }
                    BOX__.defs[id] = d
                end
                if not d.dead and (d.placeholder or from == d.owner or gen > d.gen) then confirmDead(d, killer) end      -- 更新一代 = 我还没收到的认领
            end
        end
    elseif op == "M_SYNC" then      -- 有人要全量：被点名的补 Boss / 死讯；各主人补自己的认领、资源编号，状态下一拍重发
        -- 12-02：可带",序号"（可靠通道按内容去重，同样的 M_SYNC 第二次起会被吞掉——双开实测观众要了 N 次房主只收到第一次）
        local tStr, serial = data:match("^(%d+),(%d+)$")
        local target = int(tStr or data, 0, 2147483647)
        if not target or (serial and #serial > 9) then return false end
        if t() - (BOX__.syncServed[from] or -1e9) < 3 then return true end
        BOX__.syncServed[from] = t()
        local mine = {}
        for id, d in pairs(BOX__.defs) do
            if not d.dead and d.owner == pid() then
                mine[#mine + 1] = ownString(d)
                if BOX__.locals[id] then BOX__.locals[id].wire = nil end
            end
        end
        if #mine > 0 then sendNames(); chunks(mine, MS.OWN_PER_PACKET, function(s) send("M_OWN", s) end) end
        if target == pid() then
            local dead, ids, nb = {}, {}, 0
            for id in pairs(BOX__.defs) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                local d = BOX__.defs[id]
                if d.boss and not d.comp and not d.placeholder then send("M_BOSS", bossString(d)); nb = nb + 1 end
                if d.dead then dead[#dead + 1] = string.format("%d,%d,%d", id, d.killer or pid(), d.gen) end
            end
            chunks(dead, MS.DEAD_PER_PACKET, function(s) send("M_DEAD", s) end)
            log("庞镇生存（怪物）：给 %d 号补全量（Boss %d、死 %d）", from, nb, #dead)
        end
    else
        return false
    end
    return true
end

-- ↓ 怪物同步后半：认领 / 生成 / 状态包 / 战斗上限 / 预载 / 统计 搬到 pbz_royale_mobsync2.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("pbz_royale_mobsync2", {
    env = env, BOX__ = BOX__, MS = MS, rand = rand,
    log = log, spreadOk = spreadOk, note = note, noteClassTiming = noteClassTiming,
    classTimingText = classTimingText, pid = pid, t = t, coord = coord,
    r0 = r0, send = send, chunks = chunks, recOf = recOf,
    nameOf = nameOf, alive = alive, fnameOf = fnameOf, posOf = posOf,
    ownerGone = ownerGone, stashSweep = stashSweep, dropLocal = dropLocal, sweepCorpses = sweepCorpses,
    claim = claim, release = release, tally = tally, bossCount = bossCount,
    build = build, doneCheck = doneCheck, jumpWatch = jumpWatch,
})
return MS
end
