-- pbz_multi_elim.lua —— 从 pbz_multi.lua 原样搬出来的一段：②d 对局规则：单局淘汰（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__, out, MATCH, G, valid, try, rawProp = P__.ctx, P__.BOX__, P__.out, P__.MATCH, P__.G, P__.valid, P__.try, P__.rawProp
local now, getP1, getP1PC, FRIEND, FOE, T, RULE, factionFor = P__.now, P__.getP1, P__.getP1PC, P__.FRIEND, P__.FOE, P__.T, P__.RULE, P__.factionFor
local updatePuppetFactions, inMatch, myPid, nameOf, isHost, part, hostPid, MP = P__.updatePuppetFactions, P__.inMatch, P__.myPid, P__.nameOf, P__.isHost, P__.part, P__.hostPid, P__.MP
local MODEX, loc, setFaction, NETP, aiPrefixed = P__.MODEX, P__.loc, P__.setFaction, P__.NETP, P__.aiPrefixed
-- ============================================================ ②d 对局规则：单局淘汰（docs/MULTI.md「混战玩法」1，用户 11-10 定）
-- 主机说了算：F1（或面板"开始多人对局"）开始，当时在房间里、有包的人参加 → 倒计时 CD 秒（大家站起、补满、招不算）→ 交手。
-- 每人 lives 条命：倒下（M4.mpDead：血量到底，或慈母护符那种致命一刀同时破防回血）扣一条；还有命 = RESPAWN 秒后原地站起、补满、
-- INVULN 秒内打不掉血；没命了 = 出局，进观战视角（镜头跟着还活着的人，小键盘 * 换人）。
-- 只剩一个人，或时间到（tl 秒），这一局结束 → 显示排名（活到最后的第一；其余按出局先后，后出局的排前；时间到时还活着的按剩余命数、
-- 再按血量百分比）→ ENDS 秒后所有人回到正常状态（退出观战、站起、补满），等下一局。
-- 字段：每人发 mpd=<局号>:<死了几次>:<状态 0 活着 / 1 倒地等复活 / 2 出局>；主机另发 mpm=<状态>:<局号>:<命数>:<时限>:<剩余秒>:<排名 编号,…>
-- 设置（主机）：命数 1 / 2 / 3 / 5、时限 120 / 180 / 300 / 600 秒、房间人数 3 / 4 / 5 / 6 / 8 / 10 / 12（11-15 从最多 6 放到 12），存 net\mp.txt
RULE = {
    st = "idle", mid = 0, lives = 1, tl = 300, remain = 0, rank = {}, at = 0, parts = {},
    deaths = 0, my = 0, downAt = nil, invulnTill = 0, outOrder = {}, warned = {},
    CD = 3.0, ENDS = 8.0, RESPAWN = 3.0, INVULN = 2.0, LOST = 5.0,
    mode = "elim", teams = 0, buffs = 1, siege = 1,
    teamOf = {}, stats = {}, clientDeaths = {}, teamWant = {}, teamForce = {},
    buffsOnField = {}, myBuffFx = {}, knownBuffKinds = {},
    killer = 0, lastHitBy = 0, lastHitAt = 0, lastHp = nil, lastHitHow = nil, killerHow = nil,
    recentHits = {}, siegeActive = false, siegeTill = 0, siegeCdTill = 0, siegeKeepPid = nil,
    protTill = nil, leashTill = nil, leashAt = 0,
    armorTill = 0, hasteTill = 0, origSpeed = nil,
    pickId = nil, pickTill = 0, koVictim = nil, koTill = 0,
    nextBuffAt = 0, lastPickAt = 0, buffGen = 0, lastPickedItem = nil,
    lastMpbRaw = nil, lastHandledMpbt = nil,
    winTeam = nil, teamScore = nil,
    touched = {}, peerRfp = {}, peerSeen = {},
    mtd = {}, aiState = {}, aiGen = 0, aiAutoSynced = nil,
}
MP.rule = RULE
-- 11-18 用户"我在其他人的房间里无法上场"：默认轮换改回"败者下场（胜者守擂）"，
-- "只有前两位上场（其他人只观战）"保留为观战房专用档（房主在玩法设置里自己选）
MP.cfg = { size = 4, lives = 1, tl = 300, mode = "duel", teams = 0, buffs = 1, siege = 1, duelRot = "loser", rotv = 2, ai = 0, far = "auto" }     -- §295 观众上限不在这里：用房间设置"观战 / 排队人数上限"（联机程序的 maxspec）
MP.SIZES, MP.LIVES, MP.TLS = { 3, 4, 5, 6, 8, 10, 12 }, { 1, 2, 3, 5 }, { 120, 180, 300, 600 }
local ST_NAME = { idle = "没开打", cd = "倒计时", fight = "交手中", ["end"] = "打完了" }
MP.ST_NAME_EN = { idle = "IDLE", cd = "COUNTDOWN", fight = "IN MATCH", ["end"] = "FINISHED" }      -- 12-17：面板显示用

local function ses() return ctx.session and ctx.session() or {} end
-- 12-01 用户："只观战关着，准备时提示我要关只观战"：从"观战"进的房（session mpwatch=1）进房时已经转成 MP.myWatch = true（MP.wire 里 §324），
-- 之后玩家在面板关掉"只观战"只改 MP.myWatch，session 的 mpwatch 一直是 1 → 以前各处 "MP.myWatch or mpwatch == 1" 还当观众（准备 / 上场 / 中途加入都被挡）。
-- 转过之后只看 MP.myWatch；还没转（刚进房、编号没拿到）才看 session
local function watchingMe()
    if MP.joinWatchSet then return MP.myWatch == true end
    return MP.myWatch == true or ses().mpwatch == "1"
end
MP.watchingMe = watchingMe
function MP.inMp() return ses().mp == "1" end
-- Main supplies explicit training/ranked policy; MP supplies authenticated identity.
function MP.setTraining(rules, policy)
    MP.training, MP.trainingPolicy = rules, policy
end
function MP.trainingScope()
    local p = MP.trainingPolicy and MP.trainingPolicy() or {}
    local s = {}
    for k, v in pairs(p) do s[k] = v end
    s.kind = "room"
    if not MP.inMp() then MP.trainingConnected = false; s.enabled = false; return s end
    if not MP.trainingConnected then MP.trainingEpoch = (MP.trainingEpoch or 0) + 1; MP.trainingConnected = true end
    s.session = tostring(s.session or MP.trainingEpoch) .. ":host:" .. hostPid()
    s.authoritative, s.localSlot = isHost(), myPid()
    s.spectator = watchingMe()
    s.deferHP = not (BOX__.DUEL and BOX__.DUEL.isDuel())
    return s
end
function MP.trainingActors()
    local actors = { { actor = getP1(), slot = myPid(), kind = "player" } }
    for _, m in ipairs(MP.trainingMembers()) do
        local side = NETP.side[m.pid]
        if m.isAi and side and valid(side.pup) then actors[#actors + 1] = { actor = side.pup, slot = m.pid, kind = "ai", owned = isHost() } end
    end
    return actors
end
function MP.trainingMembers()
    return MP.inMp() and MP.members() or {}
end
myPid = function() return tonumber(ses().mpid) or 0 end
hostPid = function()
    local s = ses()
    local h = tonumber(s.mphost)
    if h and h > 0 then return h end
    return 1
end
isHost = function()
    local s = ses()
    if s.mphost ~= nil and s.mphost ~= "" then
        return myPid() == hostPid()
    end
    return s.mp == "1" and s.role == "host" and myPid() == 1
end
inMatch = function() return RULE.st ~= "idle" end
part = function(pid) return RULE.parts[pid] ~= nil end

-- 扩展玩法的局级 epoch（ext.epoch）：RULE.modeEpoch，房主发 mry= 和给联机程序 / 服务器的 pidepoch=
function MODEX.validEpoch(epoch)
    return type(epoch) == "string" and #epoch >= 1 and #epoch <= 48 and epoch:match("^[A-Za-z0-9_]+$") ~= nil
end
function MODEX.freshEpoch()
    MODEX.seq = MODEX.seq + 1
    return string.format("%x_%x_%x_%x", os.time(), math.floor((now() % 1000000) * 1000000),
        MODEX.seq, math.random(0, 2147483647))
end
-- 12-23 用户"里武林房主退出也改成接着打"：接任的房主还是换一个新 epoch（联机程序 / 大厅服务器要看到新的才肯再放人进房，
-- 旧房主的迟到包也照旧作废），但前半段沿用原来的：<原 epoch>__h<接任者>x<第几个>。玩法按前半段（MODEX.baseEpoch）认是不是同一局
function MODEX.baseEpoch(epoch)
    if type(epoch) ~= "string" then return nil end
    return epoch:match("^(.-)__h%d+x%d+$") or epoch
end
function MODEX.handEpoch(old)
    local base = MODEX.validEpoch(old) and MODEX.baseEpoch(old) or nil
    if not base then return MODEX.freshEpoch() end
    MODEX.seq = MODEX.seq + 1
    local e = string.format("%s__h%dx%d", base, tonumber(myPid()) or 0, MODEX.seq)
    return MODEX.validEpoch(e) and e ~= old and e or MODEX.freshEpoch()
end
-- 12-23 用户"退出的人能回来接着打"：玩法带 flags.rejoin 时，退出（或掉线、重开游戏）的人再进房，房主认出是同一个人就把他原来的名额还给他。
-- 认人：状态包 mtk= 安装号（net\uid.txt，联机程序本来就发给房里的人）的摘要；每台都记着谁是哪个，换了房主也认得
local seatMine
function MODEX.seatKey()
    if seatMine then return seatMine end
    local id
    pcall(function()
        local f = io.open((ctx.mpFile:gsub("mp%.txt$", "uid.txt")), "r")
        if f then id = f:read("l"); f:close() end
    end)
    if type(id) ~= "string" or #id < 8 then id = string.format("%x:%x", os.time(), math.random(0, 2147483647)) end      -- 读不到：这次开着游戏期间照样认得
    local a, b = 7, 13
    for i = 1, #id do a, b = (a * 31 + id:byte(i)) % 4294967296, (b * 131 + id:byte(i)) % 65536 end
    seatMine = string.format("%08x%04x", a, b)
    return seatMine
end
-- 房主：新来的 pid 是不是这一局里谁回来了。返回 老编号, "back" 可以还他 / "wait" 老编号还没从房间里消失 / "out" 他这局已经出局
function MP.seatOf(pid, tn)
    local keys = RULE.seatKey or {}
    local key = keys[pid]
    if not key or RULE.parts[pid] then return nil end
    local here = {}
    for _, m in ipairs(MP.members()) do here[m.pid] = true end
    for old in pairs(RULE.parts) do
        if old ~= pid and keys[old] == key then
            if here[old] then
                RULE.seatWait = RULE.seatWait or {}
                RULE.seatWait[pid] = RULE.seatWait[pid] or tn
                if tn - RULE.seatWait[pid] < 20.0 then return old, "wait" end
                return nil      -- 两台机器的安装号一样（整个文件夹拷过去的）：当两个人
            end
            local x = MODEX.of()
            local ok, can = pcall(function() return not (x and x.canReturn) or x.canReturn(old) end)
            return old, ok and can and "back" or "out"
        end
    end
end
function MP.seatSwap(new, old)
    RULE.parts[old], RULE.parts[new] = nil, true
    RULE.stats = RULE.stats or {}
    RULE.stats[new], RULE.stats[old] = RULE.stats[old] or { k = 0, d = 0 }, nil
    if RULE.teamOf then RULE.teamOf[new], RULE.teamOf[old] = RULE.teamOf[old], nil end
    if RULE.leftSet then RULE.leftSet[old] = nil end
    for i = #(RULE.outOrder or {}), 1, -1 do if RULE.outOrder[i] == old then table.remove(RULE.outOrder, i) end end
    updatePuppetFactions()
    out("%s：%d 号就是刚才退出的 %d 号，名额还给他，接着打", MP.modeTitle(RULE.mode), new, old)
    local x = MODEX.of()
    if x and x.onSeat then
        local ok, err = pcall(x.onSeat, new, old)
        if not ok then out("!! 多人：接回名额后玩法出错 %s", tostring(err)) end
    end
end
function MODEX.setEpoch(epoch)
    if epoch then RULE.epochBase = MODEX.baseEpoch(epoch) end      -- 换房主中间那一下 epoch 是 nil，这个留着认"还是同一局"；回自由活动才清
    if RULE.modeEpoch and RULE.modeEpoch ~= epoch then MODEX.retired[RULE.modeEpoch] = true end
    if RULE.modeEpoch ~= epoch then RULE.fullNotified = {} end
    RULE.modeEpoch = epoch
end

-- §260（11-19 用户："旧版战斗中不能开游戏界面，新版没同步"）：新版房间不写旧版 1v1 的 MATCH.ready / MATCH.role，
-- 所以 §260 在多人房 / 对决里从来没触发过。这里给出"现在该不该摘掉开界面的输入映射"：
--   多人房（淘汰 / 积分）= 在多人会话里 + 对局进行中（cd / fight / end）+ 我在 parts 里（观战 / 只看不上场不屏蔽）；
--   对决 = pbz_duel 的 DUEL.uiWant（只屏蔽当前上场的两位，ready 从我按 F1 起）。
-- 出局（RULE.my == 2）后仍是 parts，继续屏蔽到整场结束（贴近旧版：回合内倒下 MATCH.role 还在）。
function MP.uiWant()
    if not MP.inMp() then return false end
    local xw = MODEX.cur()
    if xw and xw.uiWant then return xw.uiWant() and true or false end
    if BOX__.DUEL and BOX__.DUEL.isDuel and BOX__.DUEL.isDuel() then
        return (BOX__.DUEL.uiWant and BOX__.DUEL.uiWant()) and true or false
    end
    return (RULE.st ~= "idle" and part(myPid())) and true or false
end
-- 0.36 联机面板用小界面（右侧窄条）还是大界面，所有玩法、所有人（上场 / 观战）同一条规则：
--   我准备好了（等别人），或房间里这一场正在打（倒计时到最后一回合结束）= 小界面；没准备、取消准备、整场打完 = 大界面。
--   返回 "ready"（准备好在等）/ true（在打）/ false
function MP.panelSmall()
    if not MP.inMp() then return false end
    local D = BOX__.DUEL
    if D and D.isDuel and D.isDuel() then
        local st = D.state
        if st == "ready" then return (D.readySet or {})[myPid()] == true and "ready" end
        return st == "cd" or st == "fight" or st == "rend"
    end
    if RULE.st ~= "idle" then
        local x = MODEX.cur()      -- 12-29 对局中也要用大面板操作的玩法（自走棋的棋盘）
        if x and type(x.bigPanel) == "function" and x.bigPanel() == true then return false end
        return RULE.st ~= "end"
    end
    local R = MP.RDY
    return (R and R.active() and R.isMine()) and "ready" or false
end
-- 对局中 F1 连按两次对我来说是什么（小界面底部那个按钮，12-22 用户）："surrender" 对决选手认输 / "forfeit" 这局出局 / "cancel" 房主取消这一场 / nil 没得按
-- 判断和 MP.f1 / DUEL.f1 一样，改那边要一起改
function MP.quitKind()
    if not MP.inMp() then return nil end
    local D, me = BOX__.DUEL, myPid()
    if D and D.isDuel and D.isDuel() then
        if not (D.state == "cd" or D.state == "fight" or D.state == "rend") then return nil end
        if me == D.fa or me == D.fb then return "surrender" end
        return isHost() and "cancel" or nil
    end
    if RULE.st == "idle" or RULE.st == "end" then return nil end
    local xq = MODEX.cur()
    if xq and xq.noQuit and xq.noQuit() then return nil end      -- 12-23 这时 F1 归玩法自己用（登楼的休息层）
    local R = MP.RDY
    if isHost() and not (R and R.active() and R.live()) then return "cancel" end
    return RULE.st == "fight" and part(me) and RULE.mode ~= "score" and RULE.my ~= 2 and "forfeit" or nil
end
local function mpUiSync(why)
    if MATCH and MATCH.uiSync then pcall(MATCH.uiSync, why, MP.uiWant()) end
end
MP.uiSync = mpUiSync

factionFor = function(s)
    -- 11-17：对决里只有交手中的对手是敌对（pbz_duel 在开打 / 回合结束时用 setPeerFaction 切）；空闲时现在大家都显示，
    -- 以前生成时一律 FOE，对决空闲又不锁血，排队的人能把你打掉血
    if BOX__.DUEL and BOX__.DUEL.isDuel() then
        local me = myPid()
        local opp = (me == BOX__.DUEL.fa and BOX__.DUEL.fb) or (me == BOX__.DUEL.fb and BOX__.DUEL.fa) or 0
        if BOX__.DUEL.state == "fight" and opp > 0 and s.idx == opp then return FOE end
        -- §450 观众（不上场的人）：交手中两位选手互为敌对——第一位敌方、第二位玩家方（同旧版观战 §223.2）。
        -- 11-25 mp_probe(43)：两位都是玩家方，绝影分身的阵营跟着主人也是玩家方，身边没有敌人 → 站着不打。
        -- 观众自己藏着；交手中第一位（敌方）和他的分身可能打到观众，所以交手中观众也挂锁血（DUEL.shouldLockSelf，§450.1）
        if BOX__.DUEL.state == "fight" and me ~= BOX__.DUEL.fa and me ~= BOX__.DUEL.fb and s.idx == BOX__.DUEL.fa then return FOE end
        return FRIEND
    end
    -- §306 T3 / T6：出生保护期间敌方替身一律临时改玩家阵营（打不到我、我也打不到他），
    -- 围攻保护也并进这里算：两个保护同时存在时不管哪个先结束，updatePuppetFactions 都能恢复成正确阵营。
    local prot = RULE.protTill ~= nil and now() < RULE.protTill
    local foe = FOE
    if inMatch() and MP.teamsOn(RULE.teams) then
        local myTm = (RULE.teamOf and RULE.teamOf[myPid()]) or 1
        local sTm = (RULE.teamOf and RULE.teamOf[s.idx]) or 2
        if myTm == sTm then return FRIEND end
        foe = MP.teamFaction(myTm, sTm)
    elseif inMatch() then
        foe = MP.FACTION_CHAOS      -- §335 各自为战：谁都和谁敌对（Chaotic 连同阵营都敌对）
    end
    if prot then return FRIEND end
    if RULE.siegeActive and RULE.siegeKeepPid and s.idx ~= RULE.siegeKeepPid then return FRIEND end
    return foe
end

-- §335 用户 11-15："不应该按分队来分阵营么"。游戏阵营关系表 PBZCombatAsset/Config/Faction/PBZ_FactionCalculator_Compiled（11-15 解出来）：
--   Player / Enemy / Enemy2 / Enemy3 两两敌对、各自同阵营友好；Chaotic 和谁都敌对（连 Chaotic 自己）；Thug / MaskAssassin / NPC 和前四个友好。
-- 所以本机看：我这队 = Player，别的队按队号从小到大 = Enemy / Enemy2 / Enemy3，不同的敌队之间也敌对，AI 之间能真打；各自为战 = Chaotic
MP.FACTION_CHAOS = "Faction.Chaotic"
MP.ENEMY_FACTIONS = { "Faction.Enemy", "Faction.Enemy2", "Faction.Enemy3" }
function MP.teamFaction(myTm, sTm)
    if sTm == myTm then return FRIEND end
    local slot = 0
    for t = 1, 4 do
        if t ~= myTm then
            slot = slot + 1
            if t == sTm then return MP.ENEMY_FACTIONS[slot] or FOE end
        end
    end
    return FOE
end

-- 11-15 实测：队友 = 对局里分队开着、和我同一队（看队伍，不看阵营——出生保护 / 围攻保护会把敌人临时改成玩家阵营，
-- 以前血条颜色 / "对手血条"设置按阵营判断，保护那 1–2 秒里敌人的血条变绿）
function MP.isAlly(s)
    if not (s and inMatch() and MP.teamsOn(RULE.teams) and RULE.teamOf) then return false end
    local myTm = RULE.teamOf[myPid()] or 1
    return (RULE.teamOf[s.idx] or 2) == myTm
end

updatePuppetFactions = function()
    for _, s in ipairs(NETP.list) do
        if valid(s.pup) then
            setFaction(s.pup, factionFor(s))
        end
    end
end

function MP.cfgLoad()
    local kv = ctx.readKV and ctx.mpFile and ctx.readKV(ctx.mpFile) or nil
    if not kv then return end
    local function pick(v, list, def)
        v = tonumber(v)
        for _, x in ipairs(list) do if x == v then return v end end
        return def
    end
    MP.cfg.size = pick(kv.size, MP.SIZES, 4)
    MP.cfg.lives = pick(kv.lives, MP.LIVES, 1)
    MP.cfg.tl = pick(kv.tl, MP.TLS, 300)
    MP.cfgModeWant = kv.mode     -- 扩展玩法可能晚一步登记（MP.addMode 时再认）
    MP.cfg.mode = MP.modeKnown(kv.mode) and kv.mode or "duel"
    MP.cfg.duelRot = (kv.duelRot == "both" or kv.duelRot == "loser" or kv.duelRot == "fixed") and kv.duelRot or "loser"
    -- 11-18 旧版的默认值是 fixed（只有前两位上场），很多人没动过这一项，进别人的房就当一辈子观众：
    -- 文件里没有 rotv（这次改动前存的）且还是 fixed → 按新默认改成 loser；自己又选回 fixed 会写 rotv，下次不再动
    if kv.rotv == nil and MP.cfg.duelRot == "fixed" then
        MP.cfg.duelRot = "loser"
        out("多人房间设置：旧默认轮换规则（只有前两位上场）改为败者下场；要观战房请在玩法设置里改回")
    end
    MP.cfg.rotv = 2
    MP.cfg.teams = (tonumber(kv.teams) == 1 and 1) or (tonumber(kv.teams) == 3 and 3) or 0     -- §317 三队 = 3
    MP.cfg.buffs = (kv.buffs == "0" or tonumber(kv.buffs) == 0) and 0 or 1
    MP.cfg.siege = (kv.siege == "0" or tonumber(kv.siege) == 0) and 0 or 1
    local maxAi = math.max(0, (MP.cfg.size or 4) - 1)
    MP.cfg.ai = math.max(0, math.min(maxAi, math.floor(tonumber(kv.ai) or 0)))
    MP.cfg.far = (kv.far == "on" or kv.far == "off") and kv.far or "auto"
end

-- §303 只改这一项：换房主后 MP.cfg 里其余各项是沿用旧房主的（只在内存），整份写会把它们存进新房主自己的 mp.txt
local CFG_KEYS = { "size", "lives", "tl", "mode", "teams", "buffs", "siege", "duelRot", "rotv", "ai", "far" }
local function cfgSave(key)
    if not (ctx.writeFile and ctx.mpFile) then return end
    local disk = ctx.readKV and ctx.readKV(ctx.mpFile)
    if type(disk) ~= "table" then disk = {} end
    if key then disk[key] = tostring(MP.cfg[key]) end
    local lines = {}
    for _, k in ipairs(CFG_KEYS) do
        local v = disk[k]
        if v == nil then v = tostring(MP.cfg[k]) end      -- 文件里还没有的项：用当前值（第一次存）
        lines[#lines + 1] = k .. "=" .. v
    end
    ctx.writeFile(ctx.mpFile, table.concat(lines, "\n") .. "\n")
end
MP.cfgSaveKey = cfgSave

local function hasLocalAi() return ctx.hasAi and ctx.hasAi() == true or false end

local function syncAiCmd(forceN)
    if not (ctx.cmd and isHost()) then return end
    local n = forceN
    if n == nil then
        if MP.cfg.mode == "duel" or MODEX.flag("noAi", MP.cfg.mode) or (BOX__.DUEL and BOX__.DUEL.isDuel()) or not hasLocalAi() then
            n = 0
        else
            n = math.max(0, math.min(tonumber(MP.cfg.ai) or 0, math.max(0, (MP.cfg.size or 4) - 1)))
        end
    end
    ctx.cmd("mpai", "n=" .. tostring(n) .. "\n")
end

-- 12-11 玩法固定房间人数（里武林挑战 / 登楼 = 2）：房主改成这个数并通知联机程序（只改内存），切走时换回原来的。
-- 12-23 以前只在打开"玩法设置"那页时做 → 新图形界面开的房一直是原来的人数；现在发房间标签时（当上房主 / 换玩法）也做
function MP.applyFixedSize()
    local xf = MODEX.of(MP.cfg.mode)
    local okf, n = pcall(function() return xf and xf.fixedSize and xf.fixedSize() end)
    local fixedN = okf and tonumber(n) or nil
    -- 12-24 有人中途退出、还能回来：一直比在场的多留一个空位，免得被观战的人占满
    if fixedN and inMatch() and MODEX.flag("rejoin") then
        local x, here, n1, gone = MODEX.of(), {}, 0, false
        for _, m in ipairs(MP.members()) do here[m.pid] = true; n1 = n1 + 1 end
        for pid in pairs(RULE.parts or {}) do
            if not here[pid] then
                local ok, can = pcall(function() return not (x and x.canReturn) or x.canReturn(pid) end)
                if ok and can then gone = true end
            end
        end
        if gone then fixedN = math.min(12, math.max(fixedN, n1 + 1)) end
    end
    -- 12-23 对局中只改成固定人数、不换回：房主在对局中退出，接任的人自己存的是 4 / 6 人，房间会变成 1/4，外人能挤进来
    if isHost() and (fixedN or not inMatch()) then
        if fixedN and MP.cfg.size ~= fixedN then
            if not MP.sizeBeforeFixed then MP.sizeBeforeFixed, MP.sizeBeforeHeld = MP.cfg.size, MP.sizeHold ~= nil end      -- Held：记下的是只这间房用的人数
            MP.cfg.size = fixedN
            if ctx.cmd then ctx.cmd("mpsize", "n=" .. tostring(fixedN) .. "\n") end
            out("多人房：玩法固定房间人数 %d", fixedN)
        elseif not fixedN and MP.sizeBeforeFixed then
            MP.cfg.size, MP.sizeBeforeFixed = MP.sizeBeforeFixed, nil
            if ctx.cmd then ctx.cmd("mpsize", "n=" .. tostring(MP.cfg.size) .. "\n") end
            out("多人房：房间人数换回 %d", MP.cfg.size)
        end
    end
    return fixedN
end
-- 12-24 用户："任何情况下观众都不接房，直接结束"：房主把不能接任的人报给联机程序（mpnohost），它随房间信息发给所有人，
-- 大家按同一份名单选新房主；一个能接的都没有 = 房间关掉。对局中 = 没上场的；对局外 = 开着只看不上场的；
-- 对决 = 只看不上场 / 轮换外的（排队等上场的算玩家）
function MP.noHostList()
    local D, t = BOX__.DUEL, {}
    local duel = D and D.isDuel and D.isDuel()
    for _, m in ipairs(MP.members()) do
        if not m.isMe and not m.isAi then
            local w
            if duel then      -- 正在打的两位永远能接（打到一半点了「只看不上场」要下一场才算观众）
                w = D.isWatch and D.isWatch(m.pid) and not (D.liveMatch and D.liveMatch() and (m.pid == D.fa or m.pid == D.fb))
            elseif inMatch() then w = not part(m.pid)
            else w = (RULE.peerWatch and RULE.peerWatch[m.pid]) or (NETP.side[m.pid] and NETP.side[m.pid].watch) end
            if w then t[#t + 1] = m.pid end
        end
    end
    return table.concat(t, ",")
end
function MP.hostTend(tn)      -- 房主每半秒看一次：名单变了才发；有人退出时调空位
    if tn - (RULE.tendAt or -1e9) < 0.5 and tn >= (RULE.tendAt or -1e9) then return end
    RULE.tendAt = tn
    local l = MP.noHostList()
    if l ~= (RULE.noHostSent or "") then
        RULE.noHostSent = l
        if ctx.cmd then ctx.cmd("mpnohost", "l=" .. l .. "\n") end
    end
    if inMatch() and MODEX.flag("rejoin") then MP.applyFixedSize() end
end

local function notifyMpTag()
    if ctx.cmd and isHost() then
        MP.applyFixedSize()
        -- 对局中按这局的规则；没开打时按面板当前设置（RULE.mode / teams 开局才写）
        local isD = BOX__.DUEL and BOX__.DUEL.isDuel()
        local live = inMatch() or (isD and BOX__.DUEL.inMatch())
        local m = (isD and "duel") or (live and RULE.mode) or MP.cfg.mode or "elim"
        local tm = (m == "duel") and 0 or (tonumber((live and RULE.teams) or MP.cfg.teams) or 0)
        local st = isD and ((BOX__.DUEL.state == "cd" or BOX__.DUEL.state == "fight") and BOX__.DUEL.state or "idle") or (RULE.st or "idle")
        -- 12-06 快捷入口：扩展玩法可以在标签里加一段附加说明 x（里武林 = 合作 / 对抗、时长、难度），别人的快捷入口按它认房间
        local xs
        local xm = MODEX.of(m)
        local tx = xm and type(xm.hooks) == "table" and xm.hooks.tagX or nil
        if type(tx) == "function" then
            local okx, v = pcall(tx)
            if okx and v ~= nil and tostring(v):match("^[%w%._%-]+$") then xs = tostring(v) end
        end
        local nm, nx
        if MP.NEXT then nm, nx = MP.NEXT.tag() end      -- 12-28 单人局里挂着下一个玩法：列表按下一个写、算没在打，附加说明里带「房主登楼中」
        if nm then
            m, st, xs = nm, "idle", nil
            local ntx = MODEX.defs[nm] and type(MODEX.defs[nm].hooks) == "table" and MODEX.defs[nm].hooks.tagX or nil
            if type(ntx) == "function" then local okx, v = pcall(ntx); if okx and v ~= nil and tostring(v):match("^[%w%._%-]+$") then xs = tostring(v) end end
            xs = (xs and xs .. "-" or "") .. nx
        end
        ctx.cmd("mptag", string.format("m=%s\ntm=%d\nst=%s\n%s", m, tm, st, xs and ("x=" .. xs .. "\n") or ""))
    end
end

function MP.cfgStep(key, list)
    if key == "mode" and MP.isRanked and MP.isRanked() then return end      -- 盟主房不能换玩法
    local cur = MP.cfg[key]
    local i = 1
    for k, v in ipairs(list) do if v == cur then i = k end end
    MP.cfg[key] = list[i % #list + 1]
    if key == "mode" then MP.modeCfgHold = nil end     -- §505 自己改了玩法：以改的为准，离开房间不再还原
    if not (key == "size" and MP.sizeHold ~= nil) then cfgSave(key) end      -- 12-24 盟主房的人数只管这间，不改平时的设置
    if key == "mode" and BOX__.DUEL then BOX__.DUEL.syncModeCmd(now and now() or os.clock()) end
    if key == "mode" and (MP.cfg.mode == "duel" or MODEX.flag("noAi", MP.cfg.mode)) then
        if (MP.cfg.ai or 0) ~= 0 then
            MP.cfg.ai = 0
            cfgSave("ai")
        end
        syncAiCmd(0)
    elseif key == "size" then
        local maxAi = math.max(0, (MP.cfg.size or 4) - 1)
        if (MP.cfg.ai or 0) > maxAi then
            MP.cfg.ai = maxAi
            cfgSave("ai")
            syncAiCmd()
        end
    end
    notifyMpTag()
    out("多人房间设置：%s → %s", key, tostring(MP.cfg[key]))
end

function MP.stepAi()
    if MP.cfg.mode == "duel" or MODEX.flag("noAi", MP.cfg.mode) or (BOX__.DUEL and BOX__.DUEL.isDuel()) or not hasLocalAi() then return end
    local cap = math.max(0, (MP.cfg.size or 4) - 1)
    MP.cfg.ai = ((tonumber(MP.cfg.ai) or 0) + 1) % (cap + 1)
    MP.aiCfgHold = nil        -- 玩家自己改过：以改的为准，离开房间不再还原
    cfgSave("ai")
    syncAiCmd()
    notifyMpTag()
    out("多人房间设置：ai → %s", tostring(MP.cfg.ai))
end

-- 11-15 用户："3 个模式房间人数是一个配置，只是新版 1v1 拆到对战显示里而已"、"新版 1v1 的观战人数不要超过其他两个模式的上限，不要做特例"：
-- 房间人数只有 MP.cfg.size（3–12）一份；新版 1v1 = 2 人上场 + （人数 − 2）观战排队（pbz_duel 开对决时发 cap = 人数 − 2）。
-- 切玩法后把人数再发一遍（mpsize），联机程序按新玩法换上限 / 观众上限
function MP.roomSize() return MP.cfg.size end
-- 12-28 指定了人数的开房（约战的战帖）：这间房按 n 人算，平时存的人数不动，离开房间还原（sizeHold，和接任房主一样）。
-- 点下去时还没进房，现在就改会马上被还原 → 先记着，当上房主那一下才改（MP.takeSize）
function MP.sizeFor(n) MP.sizeWant = { n = n, mode = MP.cfg.mode } end
function MP.takeSize()
    local w = MP.sizeWant
    MP.sizeWant = nil
    if not w or w.mode ~= MP.cfg.mode or w.n == MP.cfg.size or MP.sizeHold ~= nil then return end
    if MP.applyFixedSize() then return end      -- 玩法自己定人数的归它管
    MP.sizeHold, MP.cfg.size = MP.cfg.size, w.n
    out("多人房：这间按 %d 人（平时 %d）", w.n, MP.sizeHold)
end
function MP.stepSize()
    MP.cfgStep("size", MP.SIZES)
    if ctx.cmd then ctx.cmd("mpsize", "n=" .. tostring(MP.cfg.size) .. "\n") end
end
-- 12-25 联机程序只告诉房主上限（客机的 mpmax 一直是 0）→ 房主在状态包里报，客机面板才画得出空位
function MP.sizeWire() return string.format("msz=%d\n", tonumber(MP.cfg.size) or 0) end
-- 12-02 用户"点创建房间先弹出模式，排序 1v1 / 里武林 / 淘汰 / 积分，选哪个开的房就默认是哪个"：
-- 开房前的玩法选择页（main.lua NETUI.page = "hostmode"）用这两个。没装 / 停用的扩展玩法不列；别的扩展玩法排在最后
MP.HOST_ORDER = { "duel", "tower", "royale", "side", "chess", "trio", "prophunt", "lion", "elim", "score" }      -- 12-23 用户：登楼放 1v1 后面、里武林前面；12-28 基础包把后面几个收成「江湖百戏」「群雄混战」（NETUI.GROUPS）
function MP.hostModes(T_)
    T_ = T_ or T
    local list, seen = {}, {}
    local function add(m)
        if seen[m] or not MP.modeKnown(m) then return end
        seen[m] = true
        local title = MODEX.of(m) and MP.modeTitle(m, T_)
                      or m == "duel" and T_("1v1 对决", "1V1 DUEL")
                      or m == "score" and T_("积分赛", "SCORE ATTACK")
                      or T_("单局淘汰", "ELIMINATION")
        -- 12-21 玩法自己的二级菜单（钩子 hostSubs(T) → { key, title, sub, last, size, preset }；里武林 = 挑战 / 六十六天 / 收集）
        local x = MODEX.of(m)
        local hf = x and type(x.hooks) == "table" and x.hooks.hostSubs or nil
        local subs
        if type(hf) == "function" then
            local okh, r = pcall(hf, T_)
            if okh and type(r) == "table" and #r > 0 then subs = r
            elseif not okh then out("!! 开房菜单：玩法 %s 的二级菜单出错 %s", m, tostring(r)) end
        end
        list[#list + 1] = { key = m, title = title, subs = subs }
    end
    for _, m in ipairs(MP.HOST_ORDER) do add(m) end
    for _, m in ipairs(MP.MODES_GAME) do add(m) end
    return list
end
-- 12-06 用户"房间列表里加常驻快捷入口：有这类房间就优先加入，没有就按预设规则开房；显示这个模式在玩的人数"
-- 每个入口：{ key, title, sub, match(tg) = 房间标签是不是这一类, host() = 按预设设好玩法，返回房间人数 }。
-- 扩展玩法的入口走它自己的钩子 quickEntries(T)（返回 { key, title, sub, match, preset, size }），排在前面；1v1 对决排最后。
-- 列表里的人数、挑哪间房、点了以后加入 / 开房都在基础包面板（main.lua 房间列表页）
function MP.quickEntries(T_)
    T_ = T_ or T
    local list = {}
    local order, seen = {}, {}
    for _, m in ipairs(MP.HOST_ORDER) do order[#order + 1] = m end
    for _, m in ipairs(MP.MODES_GAME) do order[#order + 1] = m end
    for _, m in ipairs(order) do
        local x = not seen[m] and MP.modeKnown(m) and MODEX.of(m) or nil
        seen[m] = true
        local qf = x and type(x.hooks) == "table" and x.hooks.quickEntries or nil
        if type(qf) == "function" then
            local okq, es = pcall(qf, T_)
            if okq and type(es) == "table" then
                for _, e in ipairs(es) do
                    local mode, preset, size = m, e.preset, tonumber(e.size)
                    list[#list + 1] = { mode = m, key = e.key, title = e.title, sub = e.sub, match = e.match, open = e.open, hostAct = e.hostAct, note = e.note,      -- hostAct：不开房，自己处理（横版单人 = 打开路线图）
                        host = function()
                            if not MP.setMode(mode) then return nil end
                            if type(preset) == "function" then
                                local okp, err = pcall(preset)
                                if not okp then out("!! 快捷入口 %s：预设出错 %s", tostring(e.key), tostring(err)) end
                            end
                            local xq = MODEX.of(mode)
                            local okx, fixed = pcall(function() return xq and xq.fixedSize and xq.fixedSize() end)
                            if size and MP.cfg.size ~= size and okx and fixed then      -- 人数由玩法定的：只这间房用，自己存的人数不动
                                MP.sizeBeforeFixed = MP.sizeBeforeFixed or MP.cfg.size
                                MP.cfg.size = size
                            elseif size and MP.cfg.size ~= size then
                                local inList = false
                                for _, v in ipairs(MP.SIZES) do
                                    if v == size then inList = true; MP.cfg.size = size; cfgSave("size") end
                                end
                                -- 12-11 档位外的人数（里武林排行榜挑战 = 2 人房）：只这间房用，不存
                                if not inList and size >= 2 and size <= 12 then MP.cfg.size = size end
                            end
                            return MP.cfg.size
                        end }
                end
            elseif not okq then
                out("!! 快捷入口：玩法 %s 出错 %s", m, tostring(es))
            end
        end
    end
    if MP.modeKnown("duel") then
        list[#list + 1] = { mode = "duel", key = "duel", title = T_("1v1 对决", "1V1 DUEL"), sub = T_("默认房间设置", "DEFAULT ROOM SETTINGS"),
            match = function(tg) return tg ~= nil and tg.m == "duel" end,
            host = function() if not MP.setMode("duel") then return nil end; return MP.cfg.size end }
    end
    return list
end
-- 12-11 房间列表标题栏的按钮（面板 nav = "head"）：第一个提供钩子 headButton(T) → { label, act } 的玩法给（里武林 = 排行榜）
function MP.headButton(T_, only)      -- only = 只要这个玩法的（12-23 对战页每张玩法卡用自己的）
    T_ = T_ or T
    local order = {}
    if only then order[1] = only
    else
        for _, m in ipairs(MP.HOST_ORDER) do order[#order + 1] = m end
        for _, m in ipairs(MP.MODES_GAME) do order[#order + 1] = m end
    end
    for _, m in ipairs(order) do
        local x = MP.modeKnown(m) and MODEX.of(m) or nil
        local hf = x and type(x.hooks) == "table" and x.hooks.headButton or nil
        if type(hf) == "function" then
            local okh, b = pcall(hf, T_)
            if okh and type(b) == "table" and b.label then return b end
        end
    end
    return nil
end
function MP.tagRefresh() notifyMpTag() end
-- 12-21 开房二级菜单选了一项：先切玩法、再跑这项的预设；返回这间房的人数（档位外的只这间房用，不存）
function MP.subPreset(mode, e)
    if type(e) ~= "table" or type(e.preset) ~= "function" then return end
    local okp, err = pcall(e.preset)
    if not okp then out("!! 开房菜单 %s/%s：预设出错 %s", tostring(mode), tostring(e.key), tostring(err)) end
end
function MP.hostSub(mode, e)
    if not MP.setMode(mode) then return nil end
    MP.subPreset(mode, e)
    local size = type(e) == "table" and tonumber(e.size) or nil
    if size and size >= 2 and size <= 12 then return size end
    return MP.cfg.size
end
-- 12-25 这间房的玩法 / 难度，我的成绩计不计入排行（玩法钩子 ranks）。房间页「输入大厅服务器参与排行」按钮用
function MP.ranks()
    local m = MP.roomMode()
    if not m or MP.watchingMe() then return false end
    local x = MP.modeKnown(m) and MODEX.of(m) or nil
    local f = x and type(x.hooks) == "table" and x.hooks.ranks or nil
    if type(f) ~= "function" then return false end
    local ok, r = pcall(f)
    if not ok then out("!! 玩法 %s 的 ranks 出错 %s", tostring(m), tostring(r)) end
    return ok and r == true
end
function MP.setMode(m)
    if not MP.modeKnown(m) then return false end
    if MP.cfg.mode ~= m then MP.cfgStep("mode", { m }) end     -- 只有一项的列表 = 直接设成它（同一套存盘 / 对决开关 / AI 清零）
    return true
end
function MP.stepMode()      -- 旧文字面板 / 玩法设置页的「玩法」行：换下一个（图形界面在房间页标题处点开菜单选）
    if MP.NEXT and MP.NEXT.on() then
        local mm = MP.modeMenu()
        local l, i = {}, 1      -- 这里只换玩法，子类在它自己的「类型」行换
        for _, e in ipairs(mm.list) do if l[#l] ~= e.key then l[#l + 1] = e.key end end
        for k, m in ipairs(l) do if m == mm.key then i = k end end
        return MP.modePick(l[i % #l + 1])
    end
    MP.cfgStep("mode", MP.MODES_GAME)     -- 里面 DUEL.syncModeCmd 发 duel on / off
    if ctx.cmd then ctx.cmd("mpsize", "n=" .. tostring(MP.cfg.size) .. "\n") end
    return true
end

local plainName
nameOf = function(pid)
    local t = MP.isRanked and MP.isRanked() and pid ~= myPid() and MP.rankInfo(pid) or nil      -- 12-24 盟主房：称号写在名字前
    local n = plainName(pid)
    return t and t.title ~= "" and ("【" .. t.title .. "】" .. n) or n
end
plainName = function(pid)
    if pid == myPid() then return T("你", "You") end
    local s = NETP.side[pid]
    if s and s.nick and s.nick ~= "" then return aiPrefixed(pid, s.nick) .. T("（" .. pid .. "号）", " (#" .. pid .. ")") end
    local mpl = ses().mpl or ""
    if ctx and ctx.roster and ctx.roster.nick then     -- 12-08 §522 3g 名单串取昵称走基础包 ROSTER（同下面）；老基础包没有 = 下面照旧
        local nm = ctx.roster.nick(mpl, pid)
        if nm then return aiPrefixed(pid, nm) .. T("（" .. pid .. "号）", " (#" .. pid .. ")") end
    else
    for idStr, nm in mpl:gmatch("(%d+):([^,]*)") do
        if tonumber(idStr) == pid and nm ~= "" then return aiPrefixed(pid, nm) .. T("（" .. pid .. "号）", " (#" .. pid .. ")") end
    end
    end
    if MP.isAiPid(pid) then return "[AI] " .. T(pid .. "号", "#" .. pid) end
    if MP.pname and MP.pname[pid] then return MP.pname[pid] .. T("（" .. pid .. "号）", " (#" .. pid .. ")") end
    return T(pid .. "号", "#" .. pid)
end

-- 血条名字：对局里带剩余命数（多条命时）/ 出局 / 积分赛 k/d / 两队前缀
local function renameBars()
    for pid, s in pairs(NETP.side) do
        local base = (s.nick and s.nick ~= "") and (aiPrefixed(pid, s.nick) .. T("（" .. pid .. "号）", " (#" .. pid .. ")"))
                     or (MP.isAiPid(pid) and ("[AI] " .. pid .. "号") or (pid .. "号"))
        local prefix = ""
        if inMatch() and MP.teamsOn(RULE.teams) and RULE.teamOf then
            local myTm = (RULE.teamOf and RULE.teamOf[myPid()]) or 1
            local sTm = (RULE.teamOf and RULE.teamOf[pid]) or 2
            prefix = (myTm == sTm) and T("[队友] ", "[ALLY] ") or T("[敌] ", "[FOE] ")
        end
        local suffix = ""
        -- 11-17 用户"接下来进入对决的人，要在名字上给个标记（即将对决）"：叫号中的两位选手头顶加标记
        if BOX__.DUEL and BOX__.DUEL.isDuel() and BOX__.DUEL.state == "ready" and (pid == BOX__.DUEL.fa or pid == BOX__.DUEL.fb) then
            suffix = BOX__.DUEL.readySet[pid] and T("  （即将对决 · 已准备）", "  (UP NEXT · READY)") or T("  （即将对决）", "  (UP NEXT)")
        end
        if inMatch() and part(pid) then
            if RULE.mode == "score" then
                local st = (RULE.stats and RULE.stats[pid]) or { k = 0, d = 0 }
                suffix = string.format("  %d/%d", st.k or 0, st.d or 0)
            else
                if s.pst == 2 then suffix = T("  出局", "  OUT")
                elseif RULE.lives > 1 then suffix = string.format(T("  剩 %d 命", "  %d LIVES"), math.max(0, RULE.lives - (s.pdeaths or 0))) end
            end
        end
        local nm = prefix .. base .. suffix
        if nm ~= s.name then s.name, s.nameAt = nm, nil end
    end
end

-- ---- 观战视角（自己出局后）：藏起自己、冻住、镜头放到还活着的人身后（小键盘 * 换人）
-- 【适配】SetActorHiddenInGame / CharacterMovement:DisableMovement / PC:SetIgnoreMoveInput / SpawnActor(CameraActor) / SetViewTargetWithBlend
local SPEC = { on = false, cam = nil, idx = 1, target = nil,      -- 12-08 §521 2f 无敌效果路径用适配层那一个常量（老适配层没有 = 照旧写在这里）
               INV_GE = (G and G.INV_GE) or "/Game/PBZContent/Blueprint/FlowGraph/GameplayEffect/GE_FlowInvulnerable.GE_FlowInvulnerable_C" }
MP.specView = SPEC
local function specTargets()
    local list = {}
    local isD = BOX__.DUEL and BOX__.DUEL.isDuel()
    for _, s in ipairs(NETP.list) do
        if valid(s.pup) and not s.idle then
            if isD then
                -- 11-17：只看不上场的人全程观战；不交手的阶段场上所有人都可以看
                local live = BOX__.DUEL.state == "cd" or BOX__.DUEL.state == "fight" or BOX__.DUEL.state == "rend"
                if (not live) or s.idx == BOX__.DUEL.fa or s.idx == BOX__.DUEL.fb then list[#list + 1] = s end
            elseif not inMatch() or (part(s.idx) and s.pst ~= 2) then
                list[#list + 1] = s
            end
        end
    end
    return list
end
local function specStart(kind)
    if SPEC.on then return end
    if MODEX.solo() then return end      -- 12-28 单人横版还没收掉：先别藏人、别抢镜头，切回来以后再进
    local p1, pc = getP1(), getP1PC()
    if not (valid(p1) and valid(pc)) then return end
    SPEC.on, SPEC.idx, SPEC.mi, SPEC.fc = true, 1, 1, nil
    -- 上次退出观战还在等地面加载（specSettle）：它挂的无敌先撤掉，下面重新挂
    if SPEC.settle then
        if SPEC.settle.inv and ctx.LO and ctx.LO.removeGE then ctx.LO.removeGE(p1, SPEC.INV_GE, "重进观战 撤上次的观战无敌") end
        SPEC.settle = nil
    end
    -- 12-08 §521 2f 基础包有同一份"藏起自己"（藏、冻、关移动输入、挂无敌、摘出招输入）就用它；老基础包没有 = 下面照旧
    local SH = ctx.selfHide
    if SH and SH.hide then
        local r = SH.hide(p1, pc, { inv = (ctx.LO and ctx.LO.applyGE) and "多人观战 自己无敌" or nil, strip = not SPEC.ctx })
        if r.invTried then SPEC.inv = r.inv and true or nil end
        if r.stripped then SPEC.ctx = r.ctx end
    else
    pcall(function() p1:SetActorHiddenInGame(true) end)
    local cm = rawProp(p1, "CharacterMovement")
    if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end); pcall(function() cm:DisableMovement() end) end
    pcall(function() pc:SetIgnoreMoveInput(true) end)
    -- §461 11-26 用户："观战的人好像不是完全无敌，突然扣血然后显示我的血条"：多人房 / 对决观战以前只藏人 + 锁血（锁血只保证不死、照样扣血，
    -- 交手中第一位选手在观众那里是敌方，他的招 / 分身能打到藏着的观众）。挂和旧版观战（§223.2）/ 倒计时（§173）同一个游戏无敌效果
    if ctx.LO and ctx.LO.applyGE then SPEC.inv = ctx.LO.applyGE(p1, SPEC.INV_GE, "多人观战 自己无敌") and true or nil end
    -- §461.1 观战时按攻击 / 闪避，藏着的自己会出招、游戏把自己的血条亮出来（11-26 用户确认）：出招类输入整组摘掉，specStop 挂回
    if G.uiCtxStrip and G.combatCtx and not SPEC.ctx then
        local okS, list, desc = pcall(G.uiCtxStrip, G.combatCtx())
        SPEC.ctx = okS and list or nil
        out("§461.1 观战摘出招输入：%s", okS and tostring(desc) or ("!! 出错 " .. tostring(list)))
    end
    end
    -- 12-08 §521 2e 建镜头 / 切视角走基础包 CAM（适配层 G.camCreate / camView）；老基础包没有 = 下面照旧
    local CM = ctx.cam
    if not valid(SPEC.cam) then
        local l = loc(p1)
        if CM and CM.create then
            SPEC.cam = l and CM.create(p1, { X = l.X, Y = l.Y, Z = l.Z + 300.0 }, { Pitch = -20.0, Yaw = 0.0, Roll = 0.0 }, "mp spec cam") or nil
        else
        local cls = StaticFindObject("/Script/Engine.CameraActor")
        SPEC.cam = valid(cls) and l and try("mp spec cam", function()
            return p1:GetWorld():SpawnActor(cls, { X = l.X, Y = l.Y, Z = l.Z + 300.0 }, { Pitch = -20.0, Yaw = 0.0, Roll = 0.0 }) end) or nil
        end
    end
    if valid(SPEC.cam) then
        if CM and CM.view then CM.view(pc, SPEC.cam, 0.5) else pcall(function() pc:SetViewTargetWithBlend(SPEC.cam, 0.5, 0, 0.0, false) end) end
    end
    out("多人：进观战视角（镜头 %s）", valid(SPEC.cam) and "已建" or "建不了，镜头不动")
    local xc = MODEX.defs[RULE.mode or ""]
    local okC, cap = pcall(function() return xc and xc.capacity and xc.capacity() end)
    local full = okC and tonumber(cap) == 1
    if ctx.notice then
        if BOX__.DUEL and BOX__.DUEL.isDuel() then
            ctx.notice(T("观战 1v1 对决", "SPECTATING 1V1 DUEL"),
                       MP.specCam and T("PgUp / PgDn 或小键盘 * 切换视角", "PGUP / PGDN (OR NUM*): CHANGE VIEW")
                       or T("小键盘 * 切换视角", "NUMPAD * SWITCH TARGET"), 3.0)
        elseif MP.seatFull() then
            ctx.notice(MP.seatFullText(), MP.seatFullSub(), 5.0)
        elseif kind == "late" and full then      -- 12-28 名额就这么多（单人登楼）：下一局也轮不到，不写「自动参战」
            ctx.notice(T("对局进行中 · 本局观战", "MATCH IN PROGRESS: SPECTATING"), T("小键盘 * 切换目标", "NUMPAD * SWITCH TARGET"), 4.0)
        elseif kind == "late" then      -- §322 对局中进房
            ctx.notice(T("对局进行中 · 本局观战", "MATCH IN PROGRESS: SPECTATING"), T("下一局自动参战 · 小键盘 * 切换目标", "YOU JOIN THE NEXT MATCH · NUMPAD * SWITCH TARGET"), 4.0)
        elseif kind == "watch" then     -- §318
            ctx.notice(T("观战中", "SPECTATING (WATCH ONLY)"), T("小键盘 * 切换目标", "NUMPAD * SWITCH TARGET"), 3.0)
        else
            ctx.notice(T("你已出局 · 观战中", "YOU ARE OUT: SPECTATING"), T("小键盘 * 切换目标", "NUMPAD * SWITCH TARGET"), 3.0)
        end
    end
end
-- 退出观战后恢复走路 + 撤观战无敌（§461：只撤自己挂的；上场的倒计时无敌在 specStop 之后才挂，不会被这里撤掉）
SPEC.NEAR, SPEC.SETTLE_MAX = 300.0, 8.0
local function specLand(p1, inv)
    local cm = rawProp(p1, "CharacterMovement")
    if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end
    if inv and ctx.LO and ctx.LO.removeGE then ctx.LO.removeGE(p1, SPEC.INV_GE, "多人观战结束 撤自己无敌") end
end
local function groundNear(p1, l)
    return G and G.traceHit and G.traceHit(p1, { X = l.X, Y = l.Y, Z = l.Z + 50.0 }, { X = l.X, Y = l.Y, Z = l.Z - SPEC.NEAR }, { p1 })
end
-- 12-02 双开：退出观战时人陷进地下（码头底下那层）。观战期间镜头跟着别人走，本体那片被卸掉；以前往下打 30 米射线，
-- 打到下面那层就当"有地面"、立刻恢复走路 → 从还没加载回来的上层掉下去。现在只认脚下 3 米内的地面：没有就保持冻住 + 无敌，
-- 镜头回到本体后游戏会把那片加载回来，每几帧看一次，有了再走；SETTLE_MAX 秒还没有才放到正在看的那个人旁边（以前的兜底）
local function specSettle(p1, tgt)
    local st = { at = now(), tgt = tgt, inv = SPEC.inv }
    SPEC.settle = st
    out("多人：退出观战，脚下 %.0f 米内没有地面（那片地图还没加载回来），先停在原地等加载（最多 %.0f 秒）", SPEC.NEAR / 100.0, SPEC.SETTLE_MAX)
    local function finish(how)
        SPEC.settle = nil
        local p = getP1()
        if valid(p) then specLand(p, st.inv) end
        out("多人：退出观战落地：%s（等了 %.1f 秒）", how, now() - st.at)
    end
    -- 12-08 §521 2f 基础包有同一份"等脚下地面"（SELFHIDE.waitGround，每 5 帧看一次）就用它；老基础包没有 = 下面照旧
    local SH = ctx.selfHide
    if SH and SH.waitGround and SH.waitGround({ near = SPEC.NEAR, maxSec = SPEC.SETTLE_MAX, at = st.at,
        current = function() return SPEC.settle == st end, gone = function() SPEC.settle = nil end, land = finish,
        timeout = function(p)
            if st.tgt and G and G.teleportTo then
                local ok = G.teleportTo(p, { X = st.tgt.X + 150.0, Y = st.tgt.Y, Z = st.tgt.Z + 50.0 })
                return "一直没加载回来，放到正在看的人旁边：" .. (ok and "成功" or "失败")
            end
            return "一直没加载回来，也找不到正在看的人，只能原地恢复"
        end }) then return end
    if type(LoopInGameThreadAfterFrames) ~= "function" then finish("没有逐帧回调，直接恢复"); return end
    -- 12-08 §521 2d 基础包的每帧循环（隔 5 帧、不看切图、不包 pcall、返回 true 就停，同下面原来的写法）；老基础包没有 = 下面照旧
    local loopFn = ctx.loop and function(fn) return ctx.loop("多人观战等地面", nil, fn, { frames = 5, travel = "ignore", result = true }) end
        or function(fn) LoopInGameThreadAfterFrames(5, fn); return true end
    loopFn(function()
        if SPEC.settle ~= st then return true end      -- 又进了观战（specStart 接手了）
        local p = getP1()
        if not valid(p) then SPEC.settle = nil; return true end
        local l = loc(p)
        if l and groundNear(p, l) then finish("地面加载回来了，原地恢复"); return true end
        if now() - st.at < SPEC.SETTLE_MAX then return false end
        if st.tgt and G and G.teleportTo then
            local ok = G.teleportTo(p, { X = st.tgt.X + 150.0, Y = st.tgt.Y, Z = st.tgt.Z + 50.0 })
            finish("一直没加载回来，放到正在看的人旁边：" .. (ok and "成功" or "失败"))
        else
            finish("一直没加载回来，也找不到正在看的人，只能原地恢复")
        end
        return true
    end)
end
local function specStop()
    if not SPEC.on then return end
    SPEC.on = false
    local p1, pc = getP1(), getP1PC()
    if valid(p1) then
        pcall(function() p1:SetActorHiddenInGame(false) end)
        -- 11-24 双开：观战时本体冻在出局的地方，镜头跟着别人走，游戏按镜头加载地形，本体脚下那片被卸掉；
        -- 退出时一恢复走路就掉进虚空摔死（房主 18:56:37、客机 18:57:09 都是退出观战 1 秒后满血归零）
        local l = loc(p1)
        if l and G and G.traceHit and not groundNear(p1, l) then
            local tgt
            local list = specTargets()
            local s = list[SPEC.idx] or list[1]
            if s and valid(s.pup) then tgt = loc(s.pup) end
            local cm = rawProp(p1, "CharacterMovement")
            if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end); pcall(function() cm:DisableMovement() end) end
            specSettle(p1, tgt)
        else
            specLand(p1, SPEC.inv)
        end
    end
    SPEC.inv = nil
    if SPEC.ctx then
        local okR, ok, desc = pcall(G.uiCtxRestore, SPEC.ctx)
        out("§461.1 退出观战挂回出招输入：%s", okR and tostring(desc) or ("!! 出错 " .. tostring(ok)))
        SPEC.ctx = nil
    end
    if valid(pc) then
        pcall(function() pc:ResetIgnoreMoveInput() end)
        pcall(function() pc:ResetIgnoreLookInput() end)      -- 11-17 借来的镜头切过固定视角会忽略视角输入，退出时放开
        if valid(p1) then pcall(function() pc:SetViewTargetWithBlend(p1, 0.4, 0, 0.0, false) end) end
    end
    if MP.specCam then MP.specCam.reset() end
    out("多人：退出观战视角")
end
-- 11-17 用户："原有的第三视角和自由视角，PgUp / PgDn 切换都没了"：借观战 mod 的镜头（MP.specCam = SP.extCam，没装观战就没有）。
-- 视角列表：对决 = 侧面中点 / 跟 A / 跟 B / 自由视角（同旧版 1v1 观战）；淘汰 / 积分 = 跟一个人（小键盘 * 换人）/ 自由视角。
-- 0 = 多人房自己的"跟一个人"镜头
SPEC.mi = 1
-- 12-08 §522 2e 基础包有自己的一份侧面镜头 / 避挡（CAM.sideOwn：状态是多人自己的，不借观战 mod 的全局 SP；没装观战 mod 也有避挡）就用它；
-- 老基础包没有 = 照旧等 mods/multi/init.lua 把观战 mod 的 SP.extCam 挂上来（没装观战就只有跟一个人、没有避挡）
if ctx.cam and ctx.cam.sideOwn then MP.specCam = ctx.cam.sideOwn(function(name) return not ctx.spreadOk or ctx.spreadOk(name) end) end
function SPEC.modes()
    local X = MP.specCam
    if not X then return { 0 } end
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return { 1, 2, 3, X.FREE } end
    return { 0, X.FREE }
end
function SPEC.mode()
    local m = SPEC.modes()
    if SPEC.mi > #m then SPEC.mi = 1 end
    return m[SPEC.mi]
end
function SPEC.modeName(m)
    local X = MP.specCam
    if m == 0 or not X then return T("跟随玩家（小键盘 * 切换）", "FOLLOW ONE (NUM* SWITCH)") end
    return X.names[m] or tostring(m)
end
-- d = 1 下一个（PgDn）、-1 上一个（PgUp）
function MP.stepView(d)
    if not SPEC.on then return false end
    local m = SPEC.modes()
    if #m < 2 then return false end
    local was = SPEC.mode()
    SPEC.mi = (SPEC.mi - 1 + d) % #m + 1
    local now_ = SPEC.mode()
    local X = MP.specCam
    if X and (was == X.FREE) ~= (now_ == X.FREE) and valid(SPEC.cam) then X.free(SPEC.cam, now_ == X.FREE) end
    out("多人观战镜头 → %s", SPEC.modeName(now_))
    if ctx.notice then ctx.notice(T("视角：", "CAMERA: ") .. SPEC.modeName(now_), "", 1.5) end
    return true
end
-- 12-02 观战跟一个人的镜头（用户"镜头顺滑度跟之前比差距太大"；取代 §436.2 的 specSmooth）：
-- 以前镜头朝向 = 角色脸朝哪（出招 / 闪避 / 转身整台镜头甩过去）、位置 0.12 秒贴死、两帧隔 0.5 秒就跳。现在照旧版 1v1 观战的手感：
--   看的点按 LOOK_T、镜头位置按 EYE_T 指数跟（先快后慢）；一帧最多补 DT_MAX 秒，卡顿后接着平滑、不跳；
--   镜头方向不看脸朝向，只朝"他往哪走"慢慢偏（YAW_T）：速度（MOVE_T 平滑过）超过 MOVE_MIN 才转，站着打架镜头不动；
--   第一次 / 换人看 / 一下差 JUMP 以上（被摆到远处、传送）才直接到位，那时镜头放在他背后。
-- 纯计算（测试用）：sm = 存状态的表（SPEC），idx = 看的是谁，l = 替身位置，face = 替身朝向（度），tn = 现在
-- 返回 eye（镜头位置）, look（看的点）, yaw（镜头方向，度）
MP.SPEC_CAM = { DIST = 450.0, UP = 200.0, LOOK_Z = 60.0, LOOK_T = 0.3, EYE_T = 0.6, YAW_T = 1.2,
                MOVE_T = 0.3, MOVE_MIN = 150.0, DT_MAX = 0.1, JUMP = 800.0 }
function MP.specFollowCam(sm, idx, l, face, tn)
    -- 12-08 §521 2e 基础包有同一份（CAM.follow，参数照旧传 MP.SPEC_CAM）就用它；老基础包没有 = 下面照旧
    if ctx.cam and ctx.cam.follow then return ctx.cam.follow(MP.SPEC_CAM, sm, idx, l, face, tn) end
    local K, c = MP.SPEC_CAM, sm.fc
    local function eyeOf(p, yawDeg)
        local r = math.rad(yawDeg)
        return { X = p.X - math.cos(r) * K.DIST, Y = p.Y - math.sin(r) * K.DIST, Z = p.Z + K.UP }
    end
    if not c or c.idx ~= idx or (l.X - c.X) ^ 2 + (l.Y - c.Y) ^ 2 + (l.Z - c.Z) ^ 2 > K.JUMP ^ 2 then
        c = { idx = idx, X = l.X, Y = l.Y, Z = l.Z, rx = l.X, ry = l.Y, vx = 0.0, vy = 0.0, yaw = face or 0.0, at = tn }
        c.eye = eyeOf(c, c.yaw)
        sm.fc = c
        return c.eye, { X = c.X, Y = c.Y, Z = c.Z + K.LOOK_Z }, c.yaw
    end
    local raw = tn - c.at
    c.at = tn
    if raw <= 0 then return c.eye, { X = c.X, Y = c.Y, Z = c.Z + K.LOOK_Z }, c.yaw end
    local dt = math.min(K.DT_MAX, raw)
    local function k(T) return 1.0 - math.exp(-dt / T) end
    -- 走动方向：按两帧真实间隔算速度（卡顿那帧不会算出假的高速），再平滑
    local kv = k(K.MOVE_T)
    c.vx = c.vx + ((l.X - c.rx) / raw - c.vx) * kv
    c.vy = c.vy + ((l.Y - c.ry) / raw - c.vy) * kv
    c.rx, c.ry = l.X, l.Y
    if c.vx * c.vx + c.vy * c.vy > K.MOVE_MIN ^ 2 then
        local want = math.deg(math.atan(c.vy, c.vx))
        local d = (want - c.yaw + 180.0) % 360.0 - 180.0      -- 走近的那边转
        c.yaw = c.yaw + d * k(K.YAW_T)
    end
    local kl = k(K.LOOK_T)
    c.X, c.Y, c.Z = c.X + (l.X - c.X) * kl, c.Y + (l.Y - c.Y) * kl, c.Z + (l.Z - c.Z) * kl
    local tgt, ke = eyeOf(c, c.yaw), k(K.EYE_T)
    c.eye = { X = c.eye.X + (tgt.X - c.eye.X) * ke, Y = c.eye.Y + (tgt.Y - c.eye.Y) * ke, Z = c.eye.Z + (tgt.Z - c.eye.Z) * ke }
    return c.eye, { X = c.X, Y = c.Y, Z = c.Z + K.LOOK_Z }, c.yaw
end

-- 每帧：跟一个人（MP.specFollowCam），对决两人用观战 mod 的镜头
local function specFrame()
    if not (SPEC.on and valid(SPEC.cam)) then return end
    local m, X = SPEC.mode(), MP.specCam
    if m ~= 0 and X then
        local a, b
        if BOX__.DUEL and BOX__.DUEL.isDuel() then a, b = NETP.side[BOX__.DUEL.fa], NETP.side[BOX__.DUEL.fb] end
        if m == X.FREE or (a and b and valid(a.pup) and valid(b.pup)) then
            if X.place(SPEC.cam, a, b, m) then return end
        end
    end
    local list = specTargets()
    if #list == 0 then return end
    if SPEC.idx > #list then SPEC.idx = 1 end
    local s = list[SPEC.idx]
    local l = loc(s.pup)
    if not l then return end
    local face = G.yawOf and G.yawOf(s.pup) or 0
    if s.aim and s.aim.Z and MP.hideWant(s) then      -- 玩法让藏着的替身（躲猫猫变成物件的人）一秒才挪一次：镜头按状态包的位置跟
        local a = s.aim
        local age = math.min(math.max(now() - (a.at or now()), 0), 0.15)
        l = { X = a.X + (a.vx or 0) * age, Y = a.Y + (a.vy or 0) * age, Z = a.Z }
        face = s.last and tonumber(s.last.yaw) or face
    end
    local eye, look = MP.specFollowCam(SPEC, s.idx, l, face, now())
    -- 12-02 避挡：借观战 mod 那套（挡着的小物件 / 植被藏掉，地形 / 大建筑把镜头拉近）；没装观战 mod 就不避
    if X and X.occlude then eye = X.occlude(SPEC.cam, eye, look, s) or eye end
    local hx, hy, hz = look.X - eye.X, look.Y - eye.Y, look.Z - eye.Z
    local rot = { Pitch = math.deg(math.atan(hz, math.sqrt(hx * hx + hy * hy))), Yaw = math.deg(math.atan(hy, hx)), Roll = 0.0 }
    pcall(function() SPEC.cam:K2_SetActorLocationAndRotation(eye, rot, false, {}, true) end)
end
MP.specFrameP = ctx.prof and ctx.prof("·多人观战镜头", specFrame) or specFrame
function MP.nextView()
    if not SPEC.on then return false end
    if SPEC.mode() ~= 0 then return MP.stepView(1) end     -- 对决 / 自由视角里小键盘 * = 下一个视角（同旧版观战）
    SPEC.idx = SPEC.idx + 1
    local list = specTargets()
    if SPEC.idx > #list then SPEC.idx = 1 end
    local s = list[SPEC.idx]
    if s and ctx.notice then ctx.notice(T("观战：", "SPECTATING: ") .. nameOf(s.idx), "", 1.5) end
    return true
end

local function getHpRatio(pid)
    local p1 = getP1()
    if pid == myPid() then
        local hp, mx = G.hpOf(p1), G.attrOf(p1, "Health_Max")
        return (hp and mx and mx > 0) and hp / mx or 0
    end
    local s = NETP.side[pid]
    return (s and s.hp and s.hpm and s.hpm > 0) and s.hp / s.hpm or 0
end

local function getLivesLeft(pid)
    if pid == myPid() then return RULE.lives - RULE.deaths end
    local s = NETP.side[pid]
    return RULE.lives - ((s and s.pdeaths) or 0)
end

local function getScoreDiff(pid)
    local st = (RULE.stats and RULE.stats[pid]) or { k = 0, d = 0 }
    return (st.k or 0) - (st.d or 0)
end

-- §334 用户 11-15："击杀优先，同击杀再看谁死的少，死的也一样看剩余血量"（单局淘汰的个人名次；哪一队赢照旧按存活）
local function getKills(pid)
    local st = RULE.stats and RULE.stats[pid]
    return (st and st.k) or 0
end
-- §334.1 排名时算"离开了"：换房主时走掉的前房主（leftSet）+ 现在还连不上、又不是正常出局的
function MP.leftMatch(pid, confirmedMember)
    if RULE.leftSet and RULE.leftSet[pid] then return true end
    if pid == myPid() then return false end
    local s = NETP.side[pid]
    if not s then return not confirmedMember end
    return s.pst ~= 2 and (now() - (s.lastAt or 0)) >= RULE.LOST
end
local function eliminationBefore(a, b)
    -- §334.1 对局中离开 / 掉线的人排在最后（以前按击杀排，换房主时走掉的前房主有击杀就排第一）
    local la, lb = MP.leftMatch(a), MP.leftMatch(b)
    if la ~= lb then return lb end
    local ka, kb = getKills(a), getKills(b)
    if ka ~= kb then return ka > kb end
    local da, db = RULE.lives - getLivesLeft(a), RULE.lives - getLivesLeft(b)     -- 死了几次
    if da ~= db then return da < db end
    local ha, hb = getHpRatio(a), getHpRatio(b)
    if ha ~= hb then return ha > hb end
    return a < b
end
MP.eliminationBefore = eliminationBefore

return ST_NAME, ses, watchingMe, mpUiSync, hasLocalAi, syncAiCmd, notifyMpTag, renameBars, SPEC, specTargets, specStart, specStop, getHpRatio, getLivesLeft, getScoreDiff, eliminationBefore, RULE, factionFor, updatePuppetFactions, inMatch, myPid, nameOf, isHost, part, hostPid
end
