-- pbz_multi_core.lua —— 从 pbz_multi.lua 原样搬出来的一段：AI 内置对打 / 血条 / 挨打与格挡统计 / 主循环 / ②b 联机替身（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__ = P__.ctx, P__.BOX__
local out, ST, MATCH, G = ctx.out, ctx.ST, ctx.MATCH, ctx.G
local valid, try, rawProp, now, pathOf, short = G.valid, G.try, G.rawProp, G.now, G.pathOf, G.short
local getP1, getP1PC = G.getP1, G.getP1PC

local FRIEND, FOE = "Faction.Player", "Faction.Enemy"
local FX_BLUE = "/Game/PBZContent/VFX/SceneFX/Common/NS_BlueLightBeam_301.NS_BlueLightBeam_301"
local FX_ORANGE = "/Game/PBZContent/VFX/SceneFX/Common/NS_OrangeLightBeam_301.NS_OrangeLightBeam_301"
local T = ctx.T or function(zh, en) return zh end
local RULE
local factionFor, updatePuppetFactions
local hostTakeBuff, onBuffPicked, clearAllBuffFx, updateBuffFx, restoreSpeed
local inMatch, myPid, nameOf, isHost, part, hostPid
local checkHostChange, enter
local MP = {
    on = false, gen = 0, side = {}, store = {}, lastLogic = 0.0, mode = 1,
    RADIUS = 600.0,         -- 开场替身围着你的半径
    FALL = 800.0,           -- 比开场低这么多 = 掉下去了，放回开场位置
    TICK = 1 / 30,
    RETARGET = { 4.0, 8.0 },-- 混战 / 2v2 敌人多久换一次目标（秒，随机）
    STAT_SEC = 10.0,
}
MP.MODES = {
    { name = "围攻 2 人", n = 2, ally = 0, ffa = false },
    { name = "围攻 3 人", n = 3, ally = 0, ffa = false },
    { name = "混战 3 人", n = 3, ally = 0, ffa = true },
    { name = "2v2",       n = 3, ally = 1, ffa = true },
}
MP.MODES_GAME = { "elim", "score", "duel" }     -- 别的 mod 经 MP.addMode 往后加（见下面 MODEX）
BOX__.DUEL = nil
-- 玩法扩展（MP.addMode，比如 mods\royale 的庞镇生存）：多人模块只认这里的通用钩子，不认识具体玩法。
-- 停用 / 没装那个 mod 时 MODEX.defs 里没有它，下面每个挂接点都退回内置玩法的老路。
-- ext = def.make(ctx, mpBase) 的返回值，下面的字段 / 函数都可选：
--   标志（ext.flags 表里，免得和玩法自己的字段撞名）  detached      换图 / 没有同图替身时也自己推进（发包循环里跑规则、换图不收场、别的图也收房主状态）
--         epoch         每局一个局级 epoch（mry= / pidepoch=）：同 mid 换房不继承旧局；换房主换成 <原 epoch>__h…，玩法按 mpBase.baseEpoch 认同一局、接着打
--         personalClock 没有公共倒计时 / 拉回 / 按规则收场，玩法自己结算（ext 调 mpBase.finishMatch）
--         selfPlace     开局不按场地站位（玩法自己放人）；noRank 结束不弹排名；noAi 不带本地 AI；noTeams 固定各自为战
--         noField       不要场地增益 / 围攻保护（noTeams 也带这个效果；要分队但不要场地增益的玩法用它）
--         midJoin       对局中房主批准新进房的非观众参加（名额 capacity()）
--         rejoin        对局中退出的人再进房，还他原来的名额（MP.seatOf）；玩法另给 canReturn(老编号) / onSeat(新编号, 老编号)，只在房主那台调
--         solo          上场 1 人也能开局（默认至少 2 人）
--   数值  lives / tl（开局固定值）、title = { zh, en }（玩法名）、label = { zh, en }（"玩法设置…"那行的摘要）
--   函数  active() canStart() capacity() spawnPlan(pids) onFight(tn) step(tn) onStop(why) onMapLoad()
--         onSelfDeath(killer) onSurrender() onChat(rest) uiWant() fighting() travelF1() holdTravel()
--         hudRows(tn) panel(items, T)
--         onF1(tn)      对局中按 F1 先问它，返回 true = 它用掉了（登楼：休息层准备）；noQuit() = 这时小界面不画"弃权"按钮；
--         selfLock()    返回 false = 这时不给自己挂锁血（12-23）
--         tagRange(pid) 别人头顶名字 / 血条在多少米内才显示（nil = 不限；12-01 庞镇：非榜首 10 米）
--         bigPanel()    返回 true = 对局中打开面板也是大界面（12-29 自走棋：棋盘和商店在面板里）
--         hidePeer(pid) 返回 true = 他的替身一直藏着、不碰撞、不放动作（12-25 躲猫猫）；位置用 mpBase.peerAim(pid)
--         teamMode()    开局（房主 F1）时问分队方式："all" 全员一队（RULE.teams = 1、每人 teamOf = 1、RULE.teamAll = true，
--                       同队阵营 = 互相打不到）/ "none" 各自为战 / nil 按房间的分队设置（noTeams 时一律各自为战）
--         downHold(killer)  命用完要出局时问：返回 true = 先倒地等（RULE.my = 1、RULE.downHeld、关输入，不自动复活），
--                       之后由玩法调 mpBase.reviveSelf(血量比例, 原因) 原地站起，或 mpBase.downOut(原因) 照常出局（再走 onSelfDeath）
local MODEX = { defs = {}, list = {}, seq = 0, retired = {} }
function MODEX.of(m) return MODEX.defs[m or (RULE and RULE.mode) or ""] end
function MODEX.flag(key, m) local x = MODEX.of(m); return x ~= nil and type(x.flags) == "table" and x.flags[key] == true end
function MODEX.teamMode(m)     -- 扩展玩法的分队方式（teamMode 钩子）："all" / "none" / nil
    local x = MODEX.of(m)
    if not (x and type(x.teamMode) == "function") then return nil end
    local okx, v = pcall(x.teamMode)
    if not okx then out("!! 玩法扩展 %s.teamMode 出错：%s", tostring(x.name), tostring(v)); return nil end
    return (v == "all" or v == "none") and v or nil
end
function MODEX.effTeams(m, teams)     -- 对局外面板 / mpo= 用的分队设置：扩展玩法固定各自为战或全员一队时 = 0（不用选队）
    if MODEX.flag("noTeams", m) or MODEX.teamMode(m) ~= nil then return 0 end
    return teams
end
function MODEX.cur()     -- 现在这局用的扩展玩法（在打才算）
    local x = MODEX.of()
    if x and x.active and x.active() then return x end
    return nil
end
-- 扩展玩法给基础联机包的挂接点（ext.hooks 表，基础包经 BASEHOOK.mp.modeHook(名字) 取；没有 = nil，基础包照老路走）：
--   forceFlags   开局快照时强制的开关 { med = true, std = true, … }（这个玩法不管房间设置）
--   forceRule    固定的伤害倍率 / 全部可格挡 { dm = 20, ab = false }；有它 = 这个玩法不跟房间的通用对局规则（面板会写明）
--   forceRes     开局快照时强制的数值项 { acc = 0, accn = 6, accban = "-", … }
--   noRes        true：不写开局精纯杀气 / 暗源 / 获取倍率
--   rulesShow()  开局提示只列这个玩法真正生效的规则：返回 { pvp = 玩家之间会不会互相打 }
--   gearLevel()  标准数值按这个等级算我的伤害倍率 / 发给对方（nil = 照旧 30 级 / 存档等级）
--   peerLevel    true：标准数值下替身按对方发来的等级（wlv=）算，不固定 30 级
--   rulesBegin(phase) / rulesEnd(why)  规则开始 / 还原的最前 / 最后（还原在退否决存档之前）
--   poseWire(tn) / poseRecv(谁, 包, tn)  往状态包里加几行"键=值\n" / 收到带 mbv= 的状态包（可丢、约 30 次/秒，只放丢了没关系的）
--   roomCfg      房主在面板里选的设置 { { 名字, get = function() 现在的值 end, set = function(字符串) end }, … }（值只能是字母数字；set 要自己校验，
--                不合法就不动）：房主对局外随状态包发 mpmc=，换房主时接任的人照原房主的来，离开房间还原自己的（MP.adoptModeCfg）
--   noReady()    我这台现在不能准备（如存档不支持）：返回提示的标题、小字；能准备 = nil。只问这间房的玩法
--   solo() / soloLeave(原因)  12-28 等人时的单人玩法（横版过关）正开着、人在它的临时存档里 / 收掉它切回自己的存档（切着 = 返回 true，下一秒再问）
--   waitPlay(T)  12-28 等人时能玩的单人玩法：房间页给一个按钮 { label, short = 图形界面按钮上的短名, on = 正在玩, act }（MP.waitPlay）
--   waitSolo(T)  12-29 要占着房间打的单人局（登楼 / 里武林挑战）也能等人时玩：返回一组 { key, label, short, stop, enter }，一个子类一个按钮，点了直接开打（pbz_multi_next.lua）
--   away()       12-28 我还在玩法的临时存档里 / 正在切存档（MODEX.away；MP.NEXT 等它完了才换玩法）
--   busy()       对局结束后还在收尾（里武林等庞镇存档落盘、读回真实存档）：返回提示文字 = 这时不能准备 / 开局（MODEX.busy）
-- any = true：不管这一局开没开（开局快照、还原时这局可能还没 / 已经不算"在打"）
function MP.modeFixed(key)      -- 这个玩法是不是自己定死一套规则（开房前就要知道：通用对局规则对它没用，面板不列）
    local x = MODEX.defs[key or ""]
    return x ~= nil and type(x.hooks) == "table" and x.hooks.forceRule ~= nil
end
function MP.fixedRuleTitle()     -- 现在这间房的玩法规则是固定的 → 玩法名（通用对局规则页写明不受影响）；不是 = nil
    if not (MP.inMp and MP.inMp()) then return nil end
    local x = MODEX.defs[MP.roomMode and MP.roomMode() or ""]
    if not (x and type(x.hooks) == "table" and x.hooks.forceRule) then return nil end
    return type(x.title) == "table" and x.title or { tostring(x.name), tostring(x.name) }
end
function MP.modeHook(key, any)
    local x = any and MODEX.of() or MODEX.cur()
    -- 12-13 IGNIZ 日志：RULE.mode 只在淘汰 / 积分 / 扩展玩法开局时写，打对决不改、离开房间不清。打过一局里武林后，
    -- 之后每局对决 / 本地 AI 的开局快照都拿到里武林的 forceFlags（标准数值被关、禁用血瓶失效），开局钩子也跟着跑。
    -- any = true 时：这个玩法正在打，或在多人房里、这间房现在的玩法就是它（不是对决房），才给它的钩子。
    -- 收尾（rulesEnd）照旧给：中途离开房间时也要把它的改动还原，没改过就是空操作
    if x and any and key ~= "rulesEnd" and not (x.active and x.active()) then
        local duel = BOX__.DUEL and BOX__.DUEL.isDuel and BOX__.DUEL.isDuel()
        local inMp = MP.inMp and MP.inMp()
        local rm = (inMp and not duel and MP.roomMode) and MP.roomMode() or nil
        if MODEX.defs[rm or ""] ~= x then
            local tag = tostring(x.name) .. "/" .. tostring(rm) .. "/" .. tostring(duel)
            if MODEX.staleLogged ~= tag then
                MODEX.staleLogged = tag
                out("多人：上一局的玩法 %s 不是现在的玩法（%s），开局不用它的挂接点（%s）", tostring(x.name),
                    duel and "1v1 对决" or (inMp and tostring(rm)) or "不在多人房", tostring(key))
            end
            x = nil
        end
    end
    if x and type(x.hooks) == "table" then return x.hooks[key] end
    return nil
end
-- 12-03 用户"庞镇结束没立刻读档回去，却提示按 F1 开始对局"：哪个扩展玩法还在收尾就返回它的提示（不看这局开没开）
function MODEX.busy()
    for _, x in ipairs(MODEX.list) do
        local f = type(x.hooks) == "table" and x.hooks.busy or nil
        if type(f) == "function" then
            local okb, v = pcall(f)
            if okb and v then return tostring(v) end
        end
    end
    return nil
end
MP.modeBusy = MODEX.busy
-- 12-28 用户："单人横版算是等待其他模式时的填充玩法，别的模式开始了，就退出横版，并优先其他模式"。
-- 开着房间照样打；这期间不自动传送、不套房间的锁血 / 回血、不进观战；对局一开始（对决 = 叫到号）由那个玩法自己收掉
function MODEX.solo()
    for _, x in ipairs(MODEX.list) do
        local f = type(x.hooks) == "table" and x.hooks.solo or nil
        if type(f) == "function" then
            local oks, v = pcall(f)
            if oks and v then return x end
        end
    end
    return nil
end
function MODEX.away()
    for _, x in ipairs(MODEX.list) do
        local f = type(x.hooks) == "table" and x.hooks.away or nil
        if type(f) == "function" then local oka, v = pcall(f); if oka and v then return true end end
    end
    return false
end
function MODEX.soloLeave(why)      -- 返回 true = 正在收
    local x = MODEX.solo()
    if not (x and type(x.hooks.soloLeave) == "function") then return false end
    local okl, v = pcall(x.hooks.soloLeave, why)
    if not okl then out("!! 玩法扩展 %s.soloLeave 出错：%s", tostring(x.name), tostring(v)); return false end
    return v == true
end
function MP.waitPlay(T_)      -- 房间页「等人时玩」的按钮（登楼、里武林一个子类一个）：没在对局、没在切存档时才给
    local rows = {}
    if not (MP.inMp and MP.inMp()) or (RULE and RULE.st ~= "idle") or MP.soloDue() or MODEX.busy() then return rows end
    for _, x in ipairs(MODEX.list) do
        local f = type(x.hooks) == "table" and x.hooks.waitPlay or nil
        if type(f) == "function" then
            local okw, r = pcall(f, T_)
            if okw and type(r) == "table" and r.label and r.act then rows[#rows + 1] = r end
        end
        for _, ws in ipairs(MP.NEXT and MP.NEXT.waitRows(x, T_) or {}) do rows[#rows + 1] = ws end
    end
    return rows
end
function MP.soloDue()      -- 房间里的对局开始了，单人玩法该让位
    if not (MP.inMp and MP.inMp()) then return false end
    if BOX__.DUEL and BOX__.DUEL.isDuel and BOX__.DUEL.isDuel() then return BOX__.DUEL.inMatch() == true end
    return RULE ~= nil and (RULE.st == "cd" or RULE.st == "fight")
end
function MP.soloPlain()      -- 这间房的玩法没有自己的场地（对决 / 淘汰 / 积分）：要人先到房主那张图才开得了
    local m = MP.roomMode and MP.roomMode()
    return m ~= nil and m ~= "" and MODEX.defs[m] == nil
end
function MODEX.noReady()
    local x = MODEX.defs[MP.roomMode and MP.roomMode() or ""]
    local f = x and type(x.hooks) == "table" and x.hooks.noReady or nil
    if type(f) ~= "function" then return nil end
    local okn, title, sub = pcall(f)
    if okn and title then return tostring(title), sub and tostring(sub) or "" end
    return nil
end
function MODEX.each(fname, ...)     -- 每个扩展玩法都通知一遍（各自判断是不是自己的局）
    for _, x in ipairs(MODEX.list) do
        if type(x[fname]) == "function" then
            local okx, err = pcall(x[fname], ...)
            if not okx then out("!! 玩法扩展 %s.%s 出错：%s", tostring(x.name), fname, tostring(err)) end
        end
    end
end
MP.TEAMS = { 0, 1, 3 }       -- 分队：0 各自为战 / 1 两队（历史值，包里 / mp.txt 都是 1）/ 3 三队（§317）
MP.MIN3 = 3                  -- §317 三队至少几个人才开（11-17 用户：4 → 3，3 人一人一队也能开）
function MP.teamCount(t)     -- 几队：0（不分队）/ 2 / 3
    t = tonumber(t)
    if t == 1 then return 2 elseif t == 3 then return 3 end
    return 0
end
function MP.teamsOn(t) return MP.teamCount(t) > 0 end
function MP.viewTeams()      -- §317 面板看的分队设置：房主看自己的；客机看房主发来的（旧房主没发 = 自己的）
    if MP.hostTeams ~= nil and not (isHost and isHost()) then return MP.hostTeams end
    return MP.cfg and MODEX.effTeams(MP.cfg.mode, MP.cfg.teams) or 0
end
MP.BUFFS = { 1, 0 }
MP.SIEGES = { 1, 0 }
MP.LEASH = 3000.0           -- §306 T4：离场地中心的最小拉回距离（半径 ×5 和它取大）
MP.myTeamPick = 0           -- §306 T6：我选的队（0 自动 / 1 队 / 2 队 / 3 队（§317），只在内存）
MP.myWatch = false          -- §318 只看不上场（只在内存）：开局时不参加，对局里进观战镜头
-- 12-01 用户（庞镇）："准备开局和取消对局，需要全员准备确认"：玩法标志 readyCheck 的房间里 F1 = 准备 / 同意取消。
-- 走状态包（丢了下一包补上）：每人 mrdy=s<轮次>（准备开局）/ c<局号>（同意取消）/ -；房主 mrs=<轮次> + mrc=<s|c>:<已确认>/<要确认>。
-- 轮次房主每次进倒计时 / 回自由活动 +1，旧的准备作废。函数在 MP.f1 前面（RDY.*）
MP.RDY = { seq = 1, mine = nil, peer = {}, host = nil, summary = nil }
MP.hostTeams = nil          -- §317 客机：房主对局外的分队设置（包里 mpo=），面板"我的队伍"按它显示；旧房主不发 = 按自己的设置

-- §306 T1：招式名是不是攻击动作。受击 / 破防 / 倒地 / 吃药 / 起身这些名字不算出招窗口里的"正在攻击"
MP.ATK_MONTAGE_BAD = { "_Hit_", "Break", "Knock", "Down", "Stagger", "Repel", "Deflect", "Parry",
                       "Block", "Guard", "Dodge", "Medicine", "Getup", "Dead",
                       -- 验收补：移动 / 换武器 / 表情类动作不是出招（否则站着换武器的人也被当成"正在打"）
                       "Roll", "Jump", "Land", "Equip", "Switch", "Swap", "Emote", "Idle", "Turn", "Walk", "Run", "Sprint" }
function MP.isAtkMontage(name)
    name = tostring(name or "")
    if name == "" then return false end
    for _, k in ipairs(MP.ATK_MONTAGE_BAD) do
        if name:find(k, 1, true) then return false end
    end
    return true
end

-- §306 T1：挨打方本机按"出招窗口"选打中者（不碰状态，ruleTick 只负责收集 cands 调它）。
-- cands 每项：{ pid, atkAt, atkMontage(bool), hitMeAt, aimMe(bool), dist, valid(bool) }
-- 返回 pid, how：window（只有一个窗口）/ window+tie（多个窗口按回报→朝向→距离）/ carry（沿用上一个打中我的）/
--                report（2 秒内的出招方实测回报）/ guess（4 秒 30 米位置猜测）/ nil
MP.HIT_MAXD = 6000.0     -- 12-02：按出招窗口 / 沿用认打中者的最远距离（60 米，远程招也够；里武林各打各的怪隔几百米）
function MP.pickHitter(cands, tn, lastBy, lastAt, victim)
    tn = tonumber(tn) or 0.0
    -- §386 有真实出手者（钩子读到的）就用它，不再按窗口猜；自己打自己（自伤 / 自己召唤物）不算，
    -- 队友打的也不算"打中我的人"（和候选表排除队友同一个规矩）
    if victim then
        local srcPid, srcHow = MP.hitsrcFor(victim, tn)
        if not srcPid then srcPid, srcHow = MP.hitsrcPayload(victim, tn) end
        if srcPid and srcPid ~= myPid() then
            local myTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[myPid()]) or 0
            local sTm = (MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[srcPid]) or 0
            if not (myTm ~= 0 and myTm == sTm) then return srcPid, srcHow or "src" end
        end
        -- 12-02：伤害载荷读到了出手者、却对不上任何玩家（怪 / NPC / 场景）→ 这一下不算任何玩家的。
        -- 以前接着按"谁在出招窗口里"猜，里武林里别人在 300 米外砍怪也会被记成打中我、打死我（"你击倒了 X"）
        if MP.hitsrcNpc(victim, tn) then return nil, "npc" end
    end
    local list = {}
    for _, c in ipairs(cands or {}) do
        if c.valid ~= false and c.pid then list[#list + 1] = c end
    end
    -- §499 OnTaken 钩子挂着：游戏每一下都告诉了我们是谁打的，上面没认出玩家 = 不是玩家打的。
    -- 只剩出手方自己的回报（1 秒内说打中了我）还算证据；出招窗口 / 沿用 / 位置猜测都不再用
    if MP.takenOn() then
        local fresh
        for _, c in ipairs(list) do
            if c.hitMeAt and tn - c.hitMeAt <= 1.0 and (not fresh or c.hitMeAt > fresh.hitMeAt) then fresh = c end
        end
        if fresh then return fresh.pid, "report" end
        return nil, "none"
    end
    -- 12-02：出招窗口 / 沿用上一个都只算 MP.HIT_MAXD 内的人（出手方自己的回报不限距离；读不到位置的不排除）
    local inReach = {}
    for _, c in ipairs(list) do
        local d = tonumber(c.dist)
        if not d or d == math.huge or d <= MP.HIT_MAXD then inReach[#inReach + 1] = c end
    end
    local function near(a, b)
        local da, db = tonumber(a.dist) or math.huge, tonumber(b.dist) or math.huge
        if da ~= db then return da < db end
        return (a.pid or 0) < (b.pid or 0)
    end
    local win = {}
    for _, c in ipairs(inReach) do
        -- 出招窗口：1.2 秒内放过招，或者替身当前正在播攻击动作（霸体 / 出招中挨打不播受击时靠这个）
        if (c.atkAt and tn - c.atkAt <= 1.2) or c.atkMontage == true then
            c._rep = (c.hitMeAt and tn - c.hitMeAt <= 1.0) and true or false
            c._aim = c.aimMe == true
            win[#win + 1] = c
        end
    end
    if #win == 1 then return win[1].pid, "window" end
    if #win > 1 then
        -- 多个窗口：按 rep 优先、再 aim 优先、再距离近（最后才按打出时间新）
        table.sort(win, function(a, b)
            if a._rep ~= b._rep then return a._rep end
            if a._aim ~= b._aim then return a._aim end
            local da, db = tonumber(a.dist) or math.huge, tonumber(b.dist) or math.huge
            if da ~= db then return da < db end
            local aa, bb = tonumber(a.hitMeAt) or -math.huge, tonumber(b.hitMeAt) or -math.huge
            return aa > bb
        end)
        return win[1].pid, "window+tie"
    end
    -- 没有窗口：先看 1 秒内的出招方回报（远程 / 飞行物刚打中、出招动作已经收了的那种，回报说的就是这一下）
    do
        local fresh
        for _, c in ipairs(list) do
            if c.hitMeAt and tn - c.hitMeAt <= 1.0 and (not fresh or c.hitMeAt > fresh.hitMeAt) then fresh = c end
        end
        if fresh then return fresh.pid, "report" end
    end
    -- 再沿用 10 秒内上一个打中我的人（持续伤害跳伤 / 召唤物：这类没人回报）
    if lastBy and lastBy ~= 0 and lastAt and tn - lastAt <= 10.0 then
        for _, c in ipairs(inReach) do
            if c.pid == lastBy then return lastBy, "carry" end
        end
    end
    -- 2 秒内的出招方实测回报：取最近一次
    local rep = {}
    for _, c in ipairs(list) do
        if c.hitMeAt and tn - c.hitMeAt <= 2.0 then rep[#rep + 1] = c end
    end
    if #rep > 0 then
        table.sort(rep, function(a, b)
            local aa, bb = tonumber(a.hitMeAt) or -math.huge, tonumber(b.hitMeAt) or -math.huge
            if aa ~= bb then return aa > bb end
            return near(a, b)
        end)
        return rep[1].pid, "report"
    end
    -- 最后的位置猜测：4 秒内出过招、30 米内最近
    local guess = {}
    for _, c in ipairs(list) do
        if c.atkAt and tn - c.atkAt <= 4.0 and (tonumber(c.dist) or math.huge) <= 3000.0 then
            guess[#guess + 1] = c
        end
    end
    if #guess > 0 then
        table.sort(guess, near)
        return guess[1].pid, "guess"
    end
    return nil, nil
end

-- §306 T2：开局站位（纯函数）。arena = {cx,cy,cz,radius,yaw}；pids 已排序；teamOf = nil 各自为战 / 有则两队。
-- 各自为战：从基准朝向起算等分在圆上、面朝圆心（和 calcArenaSpawn 形状一样，只是角度多了基准朝向）。
-- 两队：1 队以基准朝向 +180° 为中点、2 队以基准朝向为中点；队友之间弦长 250，全部面朝圆心。
-- §317 三队（k = 3）：第 t 队以 基准朝向 +180° + (t-1)×120° 为中点（两队就是 +180° / +360°，和原来一样）。
MP.TEAM_SPAN = 1.44     -- 两队时每队最多占的弧度（约 83°）：π − 1.44 = 1.70，两队最近的敌人弦长 2r·sin(0.85) ≈ 1.5r
MP.TEAM_SPAN3 = 1.0     -- 三队时（中点隔 120°）：2π/3 − 1.0 ≈ 1.09，最近的敌人弦长 ≈ 1.04r
function MP.spawnPlan(arena, pids, teamOf, k)
    local plan = {}
    if not arena then return plan end
    local cx, cy, cz = tonumber(arena.cx) or 0.0, tonumber(arena.cy) or 0.0, tonumber(arena.cz) or 0.0
    local radius = math.max(tonumber(arena.radius) or 400.0, 1.0)
    local base = math.rad(tonumber(arena.yaw) or 0.0)
    local arr = {}
    for _, pid in ipairs(pids or {}) do arr[#arr + 1] = tonumber(pid) end
    table.sort(arr)
    local n = #arr
    if n == 0 then return plan end
    local function add(pid, ang)
        local px, py = cx + radius * math.cos(ang), cy + radius * math.sin(ang)
        local yaw = math.deg((math.atan2 or math.atan)(cy - py, cx - px))
        yaw = (yaw + 180) % 360 - 180
        plan[pid] = { X = px, Y = py, Z = cz, x = px, y = py, z = cz, yaw = yaw }
    end
    if not teamOf then
        for i, pid in ipairs(arr) do add(pid, base + (i - 1) * (2 * math.pi / n)) end
        return plan
    end
    k = (tonumber(k) == 3) and 3 or 2
    local groups = {}
    for t = 1, k do groups[t] = {} end
    for _, pid in ipairs(arr) do
        local tm = tonumber(teamOf[pid]) or 1
        if tm < 1 or tm > k then tm = 1 end
        groups[tm][#groups[tm] + 1] = pid
    end
    local delta = 2 * math.asin(math.min(1.0, 125.0 / radius))    -- 弦长 250（半径太小就按直径摆）
    -- 11-15 房间放到 12 人：一队 5–6 人时按 250 弦长排，两队的两头会在圆上碰到一起（半径 400 的场地 6v6 敌人几乎重叠）。
    -- 每队最多占 TEAM_SPAN（三队 TEAM_SPAN3）弧度，人多就挤近一点、别和别的队碰上
    local function spread(tm, mid)
        local m = #tm
        local span = (k == 3) and MP.TEAM_SPAN3 or MP.TEAM_SPAN
        local d = m > 1 and math.min(delta, span / (m - 1)) or delta
        for i, pid in ipairs(tm) do add(pid, mid + (i - (m + 1) / 2) * d) end
    end
    for t = 1, k do spread(groups[t], base + math.pi + (t - 1) * (2 * math.pi / k)) end
    return plan
end

-- §306 T3：复活点（纯函数）。cands = 候选点（X/Y），enemies = 敌人位置；挑"离最近的敌人最远"的那个。
function MP.pickRespawn(cands, enemies)
    local best, bestD
    for _, c in ipairs(cands or {}) do
        local md = math.huge
        for _, e in ipairs(enemies or {}) do
            local dx = (tonumber(c.X) or 0.0) - (tonumber(e.X) or 0.0)
            local dy = (tonumber(c.Y) or 0.0) - (tonumber(e.Y) or 0.0)
            local d = math.sqrt(dx * dx + dy * dy)
            if d < md then md = d end
        end
        if not best or md > bestD then best, bestD = c, md end
    end
    return best, bestD
end

-- §306 T6：分队（纯函数）。房主指定 force 优先于本人选择 want，剩下"自动"的按编号依次补到人少的一队（一样多补编号小的队）。
-- §317 k = 队数（2 / 3，默认 2）；选了超出队数的（比如三队时选的 3 队、又换回两队）按"自动"
function MP.assignTeams(pids, force, want, k)
    force, want = force or {}, want or {}
    k = (tonumber(k) == 3) and 3 or 2
    local arr = {}
    for _, pid in ipairs(pids or {}) do arr[#arr + 1] = tonumber(pid) end
    table.sort(arr)
    local out, cnt = {}, {}
    for t = 1, k do cnt[t] = 0 end
    local function ok(tm) return tm and tm >= 1 and tm <= k and tm == math.floor(tm) end
    local function take(pid, tm)
        out[pid] = tm
        cnt[tm] = cnt[tm] + 1
    end
    for _, pid in ipairs(arr) do
        local tm = tonumber(force[pid])
        if ok(tm) and not out[pid] then take(pid, tm) end
    end
    for _, pid in ipairs(arr) do
        if not out[pid] then
            local tm = tonumber(want[pid])
            if ok(tm) then take(pid, tm) end
        end
    end
    for _, pid in ipairs(arr) do
        if not out[pid] then
            local best = 1
            for t = 2, k do if cnt[t] < cnt[best] then best = t end end
            take(pid, best)
        end
    end
    return out
end
-- §317 各队人数 → "2 对 2 对 1"
function MP.teamSizes(teamOf, pids, k)
    local cnt = {}
    for t = 1, k do cnt[t] = 0 end
    for _, pid in ipairs(pids) do
        local tm = tonumber(teamOf[pid]) or 1
        if cnt[tm] then cnt[tm] = cnt[tm] + 1 end
    end
    return cnt
end
-- 中途加入的人分哪队（纯函数）：全员一队 → 1；房主指定 > 本人选择 > 现有参赛者里人最少的队（一样少取编号小的）
function MP.joinTeam(pid, teamOf, parts, k, force, want, allOne)
    if allOne then return 1 end
    k = (tonumber(k) == 3) and 3 or 2
    local function ok(tm) tm = tonumber(tm); return tm and tm >= 1 and tm <= k and tm == math.floor(tm) and tm or nil end
    local tm = ok((force or {})[pid]) or ok((want or {})[pid])
    if tm then return tm end
    local cnt = {}
    for t = 1, k do cnt[t] = 0 end
    for p in pairs(parts or {}) do
        local t = p ~= pid and ok((teamOf or {})[p]) or nil
        if t then cnt[t] = cnt[t] + 1 end
    end
    local best = 1
    for t = 2, k do if cnt[t] < cnt[best] then best = t end end
    return best
end
-- 这局是不是"全员一队"：房主本机有 RULE.teamAll；接任房主 / 客机按"分队开着且已知队号全是 1"认（两队局开局时两队都必须有人）
function MP.allOneTeam(rule)
    if not rule or rule.teamAll == true then return rule ~= nil end
    if not (MP.teamsOn(rule.teams) and type(rule.teamOf) == "table") then return false end
    local any = false
    for p in pairs(rule.parts or {}) do
        local t = tonumber(rule.teamOf[p])
        if t then
            if t ~= 1 then return false end
            any = true
        end
    end
    return any
end

local function loc(a) return try("multi loc", function() return a:K2_GetActorLocation() end) end
local function d2(a, b) return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) end
local function LO_short(path) return path and (path:match("([^.]+)$") or path) or "?" end

-- 【适配】SpawnActor(玩家1 的类) + SpawnActor(AIController) + Possess；藏起来的旧的复用（玩家类角色销毁会崩，v0.11.0）
-- 和 pbz_spec.lua 的 spawnOne 一样，各自一份存储（不占 ST.secondPawn，也不和观战的替身混）
local function spawnOne(i, pos, requirePlacement)
    -- 12-08 §522 3a 基础包的替身池（PUPPOOL.spawn → 适配层 G.pupSpawn，同下面这段；存哪个还是 MP.store）就用它；老基础包没有 = 下面照旧
    local PL = ctx.pool
    if PL and PL.spawn and G.pupSpawn then
        return PL.spawn(MP.store, i, pos, { what = "multi", place = requirePlacement and function(pup, p) return MP.initialPlace(pup, p) end or nil })
    end
    local p1 = getP1()
    local st = MP.store[i]
    local pup, ctl
    if st and valid(st.pup) then
        pup, ctl = st.pup, st.ctl
        pcall(function() pup:SetActorHiddenInGame(false) end)
        pcall(function() pup:SetActorEnableCollision(true) end)
        local cm = rawProp(pup, "CharacterMovement")
        if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end
        pcall(function() pup:K2_SetActorLocation(pos, false, {}, true) end)
    else
        local okC, cls = pcall(function() return p1:GetClass() end)
        local world = try("multi world", function() return p1:GetWorld() end)
        if not (okC and valid(cls) and valid(world)) then return nil end
        pup = try("multi spawn", function() return world:SpawnActor(cls, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end)
        if not valid(pup) then return nil end
        local aic = StaticFindObject("/Script/AIModule.AIController")
        ctl = valid(aic) and try("multi aic", function()
            return world:SpawnActor(aic, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end) or nil
        if valid(ctl) then pcall(function() ctl:Possess(pup) end) end
        MP.store[i] = { pup = pup, ctl = ctl }
    end
    if requirePlacement and not MP.initialPlace(pup, pos) then return pup, ctl, false end
    G.copyStats(p1, pup)
    local cm = rawProp(pup, "CharacterMovement")
    if valid(cm) then
        pcall(function() cm.MaxWalkSpeed = math.max(tonumber(rawProp(cm, "MaxWalkSpeed")) or 0, 1400.0) end)
        pcall(function() cm.MaxAcceleration = math.max(tonumber(rawProp(cm, "MaxAcceleration")) or 0, 6000.0) end)
    end
    if valid(ctl) then pcall(function() ctl:ResetIgnoreMoveInput() end) end
    return pup, ctl, true
end

-- 【适配】藏起来留着复用（同 pbz_spec.lua hideOne）
local function hideOne(pup)
    if not valid(pup) then return end
    if ctx and ctx.pool and G.pupHide then return ctx.pool.hide(pup) end     -- 12-08 §522 3a 基础包替身池（同下面）；老基础包没有 = 下面照旧
    G.cancelMoves(pup)
    G.cutMontage(pup)
    local cm = rawProp(pup, "CharacterMovement")
    if valid(cm) then pcall(function() cm:DisableMovement() end) end
    -- §320 先挪出锁定范围（§226）：只藏 + 关碰撞，游戏的锁定照样能选中它（11-15 实测：多人联机结束后原地留下 3 个能锁的空气人）
    if G.stashAway then G.stashAway(pup) end
    pcall(function() pup:SetActorHiddenInGame(true) end)
    pcall(function() pup:SetActorEnableCollision(false) end)
end

-- 【适配】FactionComponent:SetFaction
local function setFaction(pup, want)
    if ctx and ctx.pool and G.pupFaction then return ctx.pool.faction(pup, want) end     -- 12-08 §522 3a（同下面）
    local fc = G.factionComp(pup)
    return valid(fc) and pcall(function() fc:SetFaction({ TagName = FName(want) }) end)
end

local function relation(a, b)
    if ctx and ctx.pool and G.pupRelation then return ctx.pool.relation(a, b) end     -- 12-08 §522 3a（同下面）
    local ok, v = pcall(function() return G.factionComp(a):GetFactionRelation(b) end)
    return ok and tostring(v) or "?"
end

-- ============================================================ AI：照搬观战原型的内置对打（= 本地 AI §75 的招式表）

local function steer(s, target)
    local cur = loc(s.pup)
    if not cur then return end
    local dx, dy = target.X - cur.X, target.Y - cur.Y
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist > 1500.0 then
        pcall(function() s.pup:K2_SetActorLocation({ X = target.X, Y = target.Y, Z = (target.Z or cur.Z) + 20.0 }, false, {}, true) end)
        s.feed = nil
        return
    end
    if dist < 20.0 then s.feed = nil; return end
    local sp = math.min(dist * 3.0, dist > 200.0 and 1400.0 or 600.0)
    local vx, vy = dx / dist * sp, dy / dist * sp
    local cm = rawProp(s.pup, "CharacterMovement")
    if valid(cm) then
        local vz = 0.0
        pcall(function() vz = cm.Velocity.Z end)
        pcall(function() cm.Velocity = { X = vx, Y = vy, Z = vz } end)
    end
    s.feed = { dir = { X = dx / dist, Y = dy / dist, Z = 0.0 }, scale = math.min(1.0, sp / 600.0), left = 12 }
end

local function turn(s, yaw)
    G.setYaw(s.pup, yaw)
    if valid(s.ctl) then pcall(function() s.ctl:SetControlRotation({ Pitch = 0.0, Yaw = yaw, Roll = 0.0 }) end) end
end

local function face(s, tgt)
    local a, b = loc(s.pup), loc(tgt)
    if a and b then turn(s, G.yawTo(a, b)) end
end

local D = "GA_Hun_Double_"
local AI = {
    WC = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/Double/Weapon_Hun_JueYing.Weapon_Hun_JueYing",
    DIST = 300.0, GAP = 0.45,
    COMBOS = {
        { D .. "A_C", D .. "AA_C", D .. "AAA_C" }, { D .. "A_C", D .. "AA_C", D .. "AAA_C", D .. "AAAA_C" },
        { D .. "B_C", D .. "BB_C" }, { D .. "A_C", D .. "AB_C" }, { D .. "B_Dash_C" }, { D .. "SWT_C" },
        { D .. "A_C", D .. "AA_C" } },
    SKILLS = {
        { D .. "JueYing_C_C" }, { D .. "Buff_C" }, { D .. "C_C" },
        { D .. "A_Draw_C" }, { D .. "B_Draw_C" }, { D .. "ATB_C", D .. "ATBB_C", D .. "ATBBB_C" },
        { D .. "BTA_C" }, { D .. "A_DashDraw_Short_C" }, { D .. "B_DashDraw_C" },
        { D .. "A_Snap_C" }, { D .. "B_Snap_C" } },
}

-- 换武器：只改替身自己的武器组件（LO.dressSlot，不碰玩家装备）。换上之后技能表作废重读（每个替身一份缓存，ST.abMapKey = nil 全部作废）
local function dress(s)
    local cwc = rawProp(s.pup, "Character Weapons Component")
    if not valid(cwc) then return end
    s.dressSt = s.dressSt or {}
    ctx.LO.dressSlot(s.pup, getP1(), cwc, ctx.LO.slot(), AI.WC, "混战原型 " .. s.tag .. " 武器", s.dressSt)
    local ok = ctx.LO.heldConfig(s.pup) == AI.WC
    if ok ~= s.armed then
        s.armed = ok
        if ok then ST.abMapKey = nil end
        out("混战原型 %s 手上武器 %s%s", s.tag, LO_short(ctx.LO.heldConfig(s.pup)), ok and "（绝影 ✓）" or "（还不是绝影）")
    end
end

-- 目标候选：敌人打你 / 队友 / 别的敌人（混战）；队友只打敌人
local function pickTarget(s, tn)
    local m = MP.MODES[MP.mode]
    local p1 = getP1()
    local cands = {}
    if s.ally then
        for _, o in ipairs(MP.side) do if not o.ally and valid(o.pup) then cands[#cands + 1] = { pup = o.pup, tag = o.tag } end end
    else
        cands[1] = { pup = p1, tag = "你" }
        if m.ffa then
            -- 2v2（有队友）：敌人只打你和队友，不打另一个敌人（11-10 实测日志里"敌2 打敌1"）
            for _, o in ipairs(MP.side) do
                if o ~= s and valid(o.pup) and (m.ally == 0 or o.ally) then cands[#cands + 1] = { pup = o.pup, tag = o.tag } end
            end
        end
    end
    local c = cands[math.random(#cands)]
    if not c then return end
    if s.tgtTag ~= c.tag then
        s.retargets = (s.retargets or 0) + 1
        G.setLockTarget(s.pup, c.pup)
    end
    s.tgt, s.tgtTag = c.pup, c.tag
    s.tgtUntil = m.ffa and tn + MP.RETARGET[1] + math.random() * (MP.RETARGET[2] - MP.RETARGET[1]) or math.huge
end

local function aiStep(s, tn)
    if not valid(s.tgt) or tn >= (s.tgtUntil or 0) then pickTarget(s, tn) end
    if not valid(s.tgt) then return end
    local a, b = loc(s.pup), loc(s.tgt)
    if not (a and b) then return end
    local dist = d2(a, b)
    if s.seq then
        s.feed = nil
        if tn < s.nextAt then return end
        local n = s.seq[s.si]
        if not n then
            s.seq, s.cdUntil = nil, tn + 0.6 + math.random()
            return
        end
        face(s, s.tgt)
        local ok = ctx.activate(s.pup, n, s.sub, "混战原型 " .. s.tag)
        s.fired, s.failed = (s.fired or 0) + (ok and 1 or 0), (s.failed or 0) + (ok and 0 or 1)
        if ok then s.atkAt = tn end
        s.si, s.nextAt = s.si + 1, tn + AI.GAP + math.random() * 0.2
        if not ok then s.seq, s.cdUntil = nil, tn + 0.5 end
        return
    end
    if G.montageOf(s.pup) ~= "" then s.feed = nil; return end
    if dist > AI.DIST then
        steer(s, { X = b.X - (b.X - a.X) / dist * (AI.DIST - 60), Y = b.Y - (b.Y - a.Y) / dist * (AI.DIST - 60) })
        face(s, s.tgt)
        return
    end
    if tn >= (s.cdUntil or 0) and s.armed then
        local pool = math.random() < 0.7 and AI.COMBOS or AI.SKILLS
        s.seq, s.si, s.nextAt = pool[math.random(#pool)], 1, tn
        return
    end
    -- 等冷却：绕着目标横移，几个替身方向错开，免得挤成一团
    local ang = math.atan(a.Y - b.Y, a.X - b.X) + (s.idx % 2 == 1 and 0.06 or -0.06)
    steer(s, { X = b.X + math.cos(ang) * AI.DIST * 0.8, Y = b.Y + math.sin(ang) * AI.DIST * 0.8 })
    face(s, s.tgt)
end

-- ============================================================ 血条：每个替身一条（游戏最多同时 3 条），认领时跳过已经认领的

local function bossBarStep(s, tn, claimed)
    -- 12-08 §522 3c 注册那一步用基础包的（BARCLAIM.register，同下面，也记下 HUD）；老基础包没有 = 下面照旧
    if ctx and ctx.barClaim and ctx.barClaim.register then
        if ctx.barClaim.register(s, tn, "混战原型", true) then return false end
    elseif not s.barReg then
        if tn < (s.barTryAt or 0) then return false end
        s.barTryAt = tn + 2.0
        local ok, err = G.bossBarShow(s.pup)
        s.barReg = ok
        s.barHud = ok and G.hudLayout and G.hudLayout() or nil
        out("混战原型 %s 血条：RegisterBossHPBar %s", s.tag, ok and "成功" or tostring(err))
        return false
    end
    -- 11.23 mp_probe(40)：换图后注册到了旧 HUD 上、一整局都没血条。每秒看一次在屏幕上的 HUD 换没换，换了就重新注册
    if G.hudLayout and tn >= (s.barHudAt or 0) then
        s.barHudAt = tn + 1.0
        local h = G.hudLayout()
        if h and not G.sameObj(h, s.barHud) then
            out("混战原型 %s 血条：HUD 换了（%s），重新注册", s.tag, short(pathOf(h)))
            if s.barHud then G.bossBarHide(s.pup, s.barHud) end      -- §443 旧 HUD 上那条也撤掉（以前只撤新 HUD 的）
            G.bossBarHide(s.pup)
            s.barReg, s.bar, s.barMiss, s.barTryAt = false, nil, 0, 0
            return false
        end
    end
    -- §450 11-25 mp_probe(43)：对决观众两位选手认领到同一条（…_2147451782），两人的血量每帧轮流写进去、另一条按替身自己的血量画
    -- → "突然满了又掉很多血"。认领到的血条 Init 之后绑的是别人（Character 不是这个替身）→ 放掉重找（不重新注册，自己那条还在）
    if valid(s.bar) and G.bossBarChar and tn >= (s.barOwnAt or 0) then
        s.barOwnAt = tn + 1.0
        local c = G.bossBarChar(s.bar)
        if c and not G.sameObj(c, s.pup) then
            out("§450 混战原型 %s 血条：认领的 %s 绑的是 %s，不是这个替身，放掉重找", s.tag, short(pathOf(s.bar)), short(pathOf(c)))
            s.bar, s.barMiss, s.barKey = nil, 0, nil
            return false
        end
    end
    if not valid(s.bar) then
        s.bar = G.bossBarOf(s.pup, true, claimed)
        if not valid(s.bar) then
            s.barMiss = (s.barMiss or 0) + 1
            if s.barMiss == 15 then
                out("!! 混战原型 %s 血条：注册了但找不到控件", s.tag)
                for _, l in ipairs(G.bossBarDiag(s.pup)) do out("  %s", l) end
                -- 以前到这就一直等着；现在重新注册，最多再试 3 次（找到血条后 barRetry 清零）
                s.barRetry = (s.barRetry or 0) + 1
                if s.barRetry <= 3 then
                    out("混战原型 %s 血条：重新注册（第 %d 次）", s.tag, s.barRetry)
                    G.bossBarHide(s.pup)
                    s.barReg, s.barMiss, s.barTryAt = false, 0, 0
                end
            end
            return false
        end
        s.barRetry = 0
        s.barShOn = nil      -- §295 杀气那条显不显示：下面按房间设置写
        s.nameAt = nil
        out("混战原型 %s 血条：%s", s.tag, short(pathOf(s.bar)))
        -- §443 同一个 HUD 上没人认领的空血条（换 HUD 时留下的，11-25 截图左上那条无名血条）收起来
        if G.bossBarSweep then
            local keep = { s.bar }
            for _, c in ipairs(claimed or {}) do keep[#keep + 1] = c end
            G.bossBarSweep(nil, keep)
        end
    end
    local hp, hm = G.attrOf(s.pup, "Health"), G.attrOf(s.pup, "Health_Max")
    local sc, sm = G.attrOf(s.pup, "Shachi"), G.attrOf(s.pup, "Shachi_Max")
    if s.live then hp, hm, sc, sm = s.hp, s.hpm, s.sh, s.shm end       -- 联机：按那位玩家包里的血量 / 杀气，不看替身自己的
    -- §295 房间设置"对手血条"：1 = 只显示血（杀气那条藏起来）；队友 / 没在对局里的照常显示
    local shOn = not (s.barMode == 1)
    if s.barShOn ~= shOn then s.barShOn = shOn; G.bossBarShachiShow(s.bar, shOn) end
    local v = { hp = (hp and hm and hm > 0) and hp / hm or nil, sh = (shOn and sc and sm and sm > 0) and sc / sm or nil }
    if not s.nameAt or tn - s.nameAt > 1.0 then s.nameAt = tn; v.name = s.name end
    G.bossBarSet(s.bar, v)
    if G.bossBarVd and s.live and v.hp and hm and hm > 0 then pcall(G.bossBarVd, s.bar, v.hp, (s.vd or 0) / hm, s) end   -- §489 斩马刀虚血（vd=）
    return true
end

-- §450 对决观众两条 Boss 血条（同旧版观战 pbz_spec 那两道保护，以前多人这边一道都没有）：
-- ① 撞了同一个控件：控件绑的是谁（Character）谁留着；看不出来就后面那位放掉。放掉 = 清认领、下一拍重找（自己的注册还在，不撤）
function MP.barDedupe(bosses)
    if ctx and ctx.barClaim and ctx.barClaim.dedupe then return ctx.barClaim.dedupe(bosses) end     -- 12-08 §522 3c 基础包同一份（同下面）
    for i = 1, #bosses do
        for j = i + 1, #bosses do
            local a, b = bosses[i], bosses[j]
            if valid(a.bar) and valid(b.bar) and G.sameObj(a.bar, b.bar) then
                local c = G.bossBarChar and G.bossBarChar(a.bar)
                local lose = (c and G.sameObj(c, b.pup)) and a or b
                out("§450 %s 和 %s 认领到同一条血条 %s（绑的 %s），%s 放掉重找", a.tag, b.tag, short(pathOf(a.bar)),
                    c and short(pathOf(c)) or "看不出", lose.tag)
                lose.bar, lose.barMiss, lose.barKey = nil, 0, nil
            end
        end
    end
end
-- ② 先给第一位注册、认领到了再给第二位注册（同一拍注册两条，先认领的人会拿到对方那条还没绑角色的）。
-- 第一位 6 秒还没认领到就不等了（不能因为一边坏了另一边也没有血条）
MP.BAR_WAIT_FIRST = 6.0
function MP.barGate(bosses, i, tn)
    if ctx and ctx.barClaim and ctx.barClaim.gate then return ctx.barClaim.gate(bosses, i, tn, MP.BAR_WAIT_FIRST) end     -- 12-08 §522 3c（同下面）
    local first = bosses[1]
    if i == 1 or #bosses < 2 or not first then return true end
    if valid(first.bar) then first.barWaitAt = nil; return true end
    local b = bosses[i]
    if b.barReg then return true end                        -- 已经注册过的照常认领 / 刷新
    first.barWaitAt = first.barWaitAt or tn
    return tn - first.barWaitAt >= MP.BAR_WAIT_FIRST
end

-- ============================================================ 你挨打 / 格挡统计（看动作名的变化，只读）

local HIT_KEYS = { "_Hit_", "Break", "KnockDown", "Knock", "Down", "Stagger", "Repel" }
local GUARD_KEYS = { "Deflect", "Parry", "Block", "Defense", "Guard" }
local function classify(m)
    for _, k in ipairs(GUARD_KEYS) do if m:find(k, 1, true) then return "guard" end end
    for _, k in ipairs(HIT_KEYS) do if m:find(k, 1, true) then return "hit" end end
    return nil
end

local function selfStep(tn)
    local p1 = getP1()
    if not valid(p1) then return end
    local m = G.montageOf(p1) or ""
    local me = MP.me
    if m ~= me.lastM then
        local k = m ~= "" and classify(m) or nil
        if k == "hit" then
            me.hits = me.hits + 1
            -- 受击动作还没放完又换成另一个受击动作 = 连续被打断（几个人同时砍时最容易乱的地方）
            if me.lastKind == "hit" then me.chain = me.chain + 1 end
            me.names[m] = (me.names[m] or 0) + 1
        elseif k == "guard" then
            me.guards = me.guards + 1
            me.names[m] = (me.names[m] or 0) + 1
        end
        me.lastM, me.lastKind = m, k
    end
    -- 同时有几个替身正在对你出招（最近 0.6 秒内放过招、目标是你、身上有动作）
    local n = 0
    for _, s in ipairs(MP.side) do
        if not s.ally and s.tgt and G.valid(s.tgt) and s.tgtTag == "你" and s.atkAt and tn - s.atkAt < 0.6 then n = n + 1 end
    end
    me.ticks = me.ticks + 1
    if n >= 2 then me.multi2 = me.multi2 + 1 end
    if n >= 3 then me.multi3 = me.multi3 + 1 end
    if n > me.multiMax then me.multiMax = n end
    if tn - (me.refillAt or 0) > 0.5 then
        me.refillAt = tn
        local hp, mx = G.hpOf(p1), G.attrOf(p1, "Health_Max")
        if hp and mx and hp < mx * 0.4 then G.refill(p1); me.refills = me.refills + 1 end
    end
end

-- ============================================================ 主循环

local function logic()
    local tn = now()
    for _, s in ipairs(MP.side) do
        if not valid(s.pup) then MP.stop("替身没了"); return end
    end
    for _, s in ipairs(MP.side) do
        -- 12-08 §520 1c 定时活儿排一帧一项（MP.spreadOk 是基础包 SPREAD；老基础包没有 = 到点就做）
        if tn - (s.dressAt or 0) > 0.25 and (not MP.spreadOk or MP.spreadOk("混战·换装")) then s.dressAt = tn; dress(s) end
        aiStep(s, tn)
        local l = loc(s.pup)
        if l and l.Z < s.az - MP.FALL then
            pcall(function() s.pup:K2_SetActorLocation({ X = s.ax, Y = s.ay, Z = s.az + 50.0 }, false, {}, true) end)
            local cm = rawProp(s.pup, "CharacterMovement")
            if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
            s.falls = (s.falls or 0) + 1
            if s.falls <= 3 then out("混战原型 %s 掉下去了（Z %.0f），放回开场位置", s.tag, l.Z) end
        end
        if tn - (s.hpAt or 0) > 1.0 and (not MP.spreadOk or MP.spreadOk("混战·补血")) then
            s.hpAt = tn
            if ctx and ctx.roomKeep and ctx.roomKeep.refillLow then     -- 12-08 §522 3e 基础包同一份（血 40% / 杀气 20%，同下面）
                if ctx and ctx.roomKeep.refillLow(s.pup, 0.4, 0.2) then s.refills = (s.refills or 0) + 1 end
            else
            local hp, mx = G.attrOf(s.pup, "Health"), G.attrOf(s.pup, "Health_Max")
            if hp and mx and hp < mx * 0.4 then G.setAttr(s.pup, "Health", mx); s.refills = (s.refills or 0) + 1 end
            local sm, sc = G.attrOf(s.pup, "Shachi_Max"), G.attrOf(s.pup, "Shachi")
            if sm and sc and sc < sm * 0.2 then G.setAttr(s.pup, "Shachi", sm) end
            end
        end
    end
    selfStep(tn)
    if tn - (MP.barAt or 0) > 0.2 and (not MP.spreadOk or MP.spreadOk("混战·血条")) then
        MP.barAt = tn
        local claimed = {}
        for _, s in ipairs(MP.side) do
            if valid(s.bar) then claimed[#claimed + 1] = s.bar end
        end
        -- 一个一个认领：前一个没认到之前后一个不注册（同观战原型：新注册的血条 Character 是空的，只能认空的）
        for _, s in ipairs(MP.side) do
            local ok = bossBarStep(s, tn, claimed)
            if valid(s.bar) then
                local dup = false
                for _, c in ipairs(claimed) do if G.sameObj(c, s.bar) then dup = true end end
                if not dup then claimed[#claimed + 1] = s.bar end
            end
            if not ok then break end
        end
    end
    if tn - (MP.statAt or 0) > MP.STAT_SEC then
        local dt = tn - (MP.statAt or tn)
        MP.statAt = tn
        local parts = {}
        for _, s in ipairs(MP.side) do
            parts[#parts + 1] = string.format("%s 打%s 出招 %d 失败 %d 补血 %d 换目标 %d", s.tag, s.tgtTag or "?",
                s.fired or 0, s.failed or 0, s.refills or 0, s.retargets or 0)
            s.fired, s.failed, s.retargets = 0, 0, 0
        end
        local me = MP.me
        local top = {}
        for nm, c in pairs(me.names) do top[#top + 1] = { nm, c } end
        table.sort(top, function(x, y) return x[2] > y[2] end)
        local tops = {}
        for i = 1, math.min(4, #top) do tops[#tops + 1] = string.format("%s×%d", top[i][1], top[i][2]) end
        out("混战原型 [%s] %.0f 秒 | %s | 你：受击 %d（受击中又被打断 %d）格挡类 %d 补血 %d | 同时对你出招 ≥2 人 %.0f%% ≥3 人 %.0f%% 最多 %d 人 | 动作 %s",
            MP.MODES[MP.mode].name, dt, table.concat(parts, "；"), me.hits, me.chain, me.guards, me.refills,
            me.ticks > 0 and me.multi2 * 100 / me.ticks or 0, me.ticks > 0 and me.multi3 * 100 / me.ticks or 0, me.multiMax,
            #tops > 0 and table.concat(tops, " ") or "-")
        MP.me = { hits = 0, chain = 0, guards = 0, refills = 0, ticks = 0, multi2 = 0, multi3 = 0, multiMax = 0, names = {},
                  lastM = me.lastM, lastKind = me.lastKind, refillAt = me.refillAt }
    end
end

-- 锁定点：替身身上的 LockViewTarget 没人摆，一直在地图原点（同 main.lua §19 fixPuppetLockPoint，那个只管对战替身）。
-- 11-10 实测"锁定好像锁了原点"。每帧放到替身胸口
-- 【适配】Actor.LockViewTarget:K2_SetWorldLocation
local LOCK_Z = 40.0
local function fixLockPoint(s)
    local comp = rawProp(s.pup, "LockViewTarget")
    if not valid(comp) then
        if not s.lockWarned then s.lockWarned = true; out("!! 混战原型 %s 没有 LockViewTarget", s.tag) end
        return
    end
    local l = loc(s.pup)
    if not l then return end
    -- 12-08 §522 3b 基础包的 fixPuppetLockPoint（传替身 / 它的表 / 组件，多了"差不到 3 厘米不放"）；老基础包没有 = 照旧每帧放
    local ok
    if ctx and ctx.fixLockPoint then ok = ctx.fixLockPoint(l, s.pup, s, comp) == true
    else ok = pcall(function() comp:K2_SetWorldLocation({ X = l.X, Y = l.Y, Z = l.Z + LOCK_Z }, false, {}, true) end) end
    if not s.lockLogged then
        s.lockLogged = true
        out("混战原型 %s 锁定点每帧跟随：设置%s", s.tag, ok and "成功" or "失败")
    end
end

local function frame()
    for _, s in ipairs(MP.side) do
        if valid(s.pup) then pcall(fixLockPoint, s) end
        local f = s.feed
        if f and f.left > 0 and valid(s.pup) then
            f.left = f.left - 1
            pcall(function() s.pup:AddMovementInput(f.dir, f.scale, true) end)
        end
    end
    local c = os.clock()
    if c - MP.lastLogic >= MP.TICK then
        MP.lastLogic = c
        local ok, err = pcall(MP.logicP)
        if not ok then out("!! 混战原型 -> %s", tostring(err)) end
    end
end
MP.logicP = ctx.prof and ctx.prof("混战原型", logic) or logic

function MP.start()
    if MP.on then return end
    local p1, pc = getP1(), getP1PC()
    if not (valid(p1) and valid(pc)) then out("!! 混战原型：没有玩家1"); return end
    if MATCH.role then out("!! 混战原型：对局中不能开"); return end
    if valid(G.puppet()) then out("!! 混战原型：先按 F6 移除对战用的替身"); return end
    if ctx.specOn and ctx.specOn() then out("!! 混战原型：观战中不能开"); return end
    if ctx.ppOn and ctx.ppOn() then out("!! 混战原型：Phantom Pact 合作联机中不能开"); return end
    if ST.stableTicks < 90 then out("混战原型：世界还在加载，等几秒再按"); return end
    local l = loc(p1)
    local rot = try("multi rot", function() return p1:K2_GetActorRotation() end)
    if not (l and rot) then return end
    local m = MP.MODES[MP.mode]
    MP.side = {}
    for i = 1, m.n do
        -- 围着你摆一圈：第一个在正前方，其余平均分开
        local ang = math.rad(rot.Yaw) + (i - 1) * (2 * math.pi / m.n)
        local pos = { X = l.X + math.cos(ang) * MP.RADIUS, Y = l.Y + math.sin(ang) * MP.RADIUS, Z = l.Z + 50.0 }
        local pup, ctl = spawnOne(i, pos)
        if not valid(pup) then
            out("!! 混战原型：替身 %d 生成失败", i)
            for _, s in ipairs(MP.side) do hideOne(s.pup) end
            MP.side = {}
            return
        end
        local ally = i <= m.ally
        local tag = ally and "队友" or ("敌" .. (i - m.ally))
        local s = { idx = i, tag = tag, ally = ally, pup = pup, ctl = ctl, sub = {}, ax = pos.X, ay = pos.Y, az = l.Z,
                    name = ally and "队友（玩家阵营）" or ("敌人 " .. (i - m.ally)) }
        turn(s, G.yawTo(pos, l))
        MP.side[i] = s
    end
    local facs = {}
    for _, s in ipairs(MP.side) do
        local ok = setFaction(s.pup, s.ally and FRIEND or FOE)
        G.noStealthByGE(s.pup, "混战原型 " .. s.tag .. " 锁血")
        facs[#facs + 1] = string.format("%s %s%s（和你的关系 %s）", s.tag, s.ally and FRIEND or FOE, ok and "" or " 设置失败", relation(s.pup, p1))
    end
    local rel = {}
    for i = 1, #MP.side do
        for j = i + 1, #MP.side do
            rel[#rel + 1] = string.format("%s-%s %s", MP.side[i].tag, MP.side[j].tag, relation(MP.side[i].pup, MP.side[j].pup))
        end
    end
    MP.locked = G.lockSelf(p1)
    MP.me = { hits = 0, chain = 0, guards = 0, refills = 0, ticks = 0, multi2 = 0, multi3 = 0, multiMax = 0, names = {}, lastM = "" }
    out("混战原型开始：模式 %s，%d 个替身；%s；替身之间 %s；你自己锁血 %s",
        m.name, #MP.side, table.concat(facs, "，"), #rel > 0 and table.concat(rel, "，") or "-", MP.locked and "成功" or "失败")
    MP.statAt = now()
    MP.on = true
    MP.gen = MP.gen + 1
    local gen = MP.gen
    -- 12-08 §521 2d 基础包的每帧循环（同一写法：关了 / 代数变了 / 切图就停；不包 pcall，同原来）；老基础包没有 = 下面照旧
    if ctx.loop and ctx.loop("混战原型", function() return MP.on and MP.gen == gen end, function() frame() end) then
        -- 起来了
    elseif type(LoopInGameThreadAfterFrames) == "function" then
        LoopInGameThreadAfterFrames(1, function()
            if not MP.on or MP.gen ~= gen or ST.travel then return true end
            frame()
        end)
    else
        out("!! 混战原型：没有 LoopInGameThreadAfterFrames")
    end
    if ctx.notice then ctx.notice("混战原型：" .. m.name, "小键盘 / 关闭，小键盘 . 切换模式；期间 Esc 菜单不可用", 4.0) end
end

function MP.stop(why)
    if not MP.on then return end
    MP.on = false
    for _, s in ipairs(MP.side) do
        if s.barReg then G.bossBarHide(s.pup) end
        hideOne(s.pup)
    end
    MP.side = {}
    local p1 = getP1()
    if MP.locked and valid(p1) then G.unlockSelf(p1, "混战原型结束") end
    MP.locked = nil
    out("混战原型结束（%s）", why or "")
end

function MP.toggle()
    if MP.on then MP.stop("小键盘 /") else MP.start() end
end

function MP.nextMode()
    MP.mode = MP.mode % #MP.MODES + 1
    local m = MP.MODES[MP.mode]
    out("混战原型：模式换成 %s", m.name)
    if MP.on then MP.stop("换模式"); MP.start()
    elseif ctx.notice then ctx.notice("混战原型模式：" .. m.name, "小键盘 / 开始", 2.0) end
end

-- ============================================================ ②b 联机：多人房间里每位玩家一个替身（docs/MULTI.md）
-- 联机程序把每位玩家的状态包加 src=<编号>（主机 1）交给游戏，main.lua 的 netRecv 交到 MP.feed。
-- 收包驱动：§287 起每个替身一份 PEER（同观战，对战替身的 NET.recvOne / NET.drive 整套）；血条的数还借观战的 SP._live.apply；
-- 没有 PEER 时才用下面借观战旧那套的跟随 / 换装兜底（只跟位置，§223 后不出招）。替身都设敌方阵营、挂锁血，
-- 血条按包里的 hp= 写。判定照旧是防守方：替身在我这台机器打到我，本机真扣血，我的 hp= 随包发给别人。
-- 对局规则（②d）还没做：联机多人开着时自己锁血、低于 40% 补满，打不死
local NETP = { side = {}, list = {}, on = false, gen = 0, IDLE = 3.0, DROP = 15.0, STAT_SEC = 10.0, lastLogic = 0.0, warned = {}, spawnRetry = {} }
local tagDrop        -- 头顶血条界面（M3）；先声明，netIdle / netDrop 里要用
MP.netp = NETP

-- 主脚本之后会把下面这些换成计时包装（PROF.wrap），换完同步过来，段里自己调用时也走包装（和搬出来之前一样）
PARTSYNC = PARTSYNC or {}; PARTSYNC["pbz_multi_core"] = function(k, v) if k == "RULE" then RULE = v elseif k == "myPid" then myPid = v elseif k == "isHost" then isHost = v end end
return out, ST, MATCH, G, valid, try, rawProp, now, pathOf, short, getP1, getP1PC, FRIEND, FOE, FX_BLUE, FX_ORANGE, T, RULE, factionFor, updatePuppetFactions, hostTakeBuff, onBuffPicked, clearAllBuffFx, updateBuffFx, restoreSpeed, inMatch, myPid, nameOf, isHost, part, hostPid, checkHostChange, enter, MP, MODEX, loc, d2, spawnOne, hideOne, setFaction, relation, turn, bossBarStep, LOCK_Z, NETP, tagDrop
end
