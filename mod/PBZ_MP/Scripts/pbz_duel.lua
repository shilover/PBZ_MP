-- pbz_duel.lua —— LanBattle 新版 1v1 对决模式逻辑（TASK_duel / HANDOVER §290-§291）
-- 与多人联机基底（pbz_multi.lua）仅通过小服务接口 mp 交互，不直接碰 UE4 / NETP 内部细节。
-- 状态机：idle -> ready -> cd -> fight -> rend -> cd / end -> (8秒后) ready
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
local out = (ctx and ctx.out) or function() end
local T = (ctx and ctx.T) or function(zh, _) return zh end
local nowFn = (ctx and ctx.now) or os.clock
-- 12-08 §522 3i：多人给的 mp 表里删掉了原样转 base ctx 的那串（mpBase 纯转发），对决直接调 ctx；没有 = 什么都不做（同原来那层包装）。
-- feedRules 对应 ctx.recvRules；hostRulesKv 没有 = ""
local BC = {}
for _, k in ipairs({ "cmd", "arnLock", "arnUnlock", "arnRefresh", "pcbOff", "rulesSnapshot", "rulesBegin", "onMatchStart", "onMatchEnd", "wbanSelf" }) do
    BC[k] = function(...) local f = ctx and ctx[k]; if f then return f(...) end end
end
BC.feedRules = function(tbl) local f = ctx and ctx.recvRules; if f then f(tbl) end end
BC.hostRulesKv = function() return (ctx and ctx.hostRulesKv and ctx.hostRulesKv()) or "" end

local CD_SEC = 3.0
local REND_SEC = 2.5
local NEXT_WAIT_SEC = 8.0
local RULES_BC_SEC = 3.0
local STATE_BC_SEC = 1.0
local HP_TIE_EPS = 1e-4

local DUEL = {
    -- 配置选项档位（由 pbz_multi cfgLoad/cfgSave 持久化到 net/mp.txt）
    ROTS = { "loser", "both", "fixed" },      -- 11-17 fixed = 只有前两位上场、其他人一直观战（旧版"只观战不排队"）

    state = "idle",      -- idle | ready | cd | fight | rend | end
    loop = false,        -- 房主按 F1 开启轮换后保持为 true，直到手动停或人数 < 2
    mid = 0,
    fa = 0,
    fb = 0,
    round = 0,
    winsA = 0,
    winsB = 0,
    stateAt = 0,
    stateTill = nil,
    remSync = 0,
    remSyncAt = 0,

    order = {},          -- pid 数组（按加入顺序）
    watch = {},          -- [pid] = true 表示"只看不上场"
    myWatch = false,
    readySet = {},       -- [pid] = true（ready 阶段已按 F1 准备）
    stats = {},          -- [pid] = { w = 0, l = 0 } 房间内临时战绩（不落盘、不排位）

    myDown = false,
    downRound = nil,
    downMid = nil,
    fightHp = nil,
    fellA = nil,
    fellB = nil,

    duelCmdSent = false,
    lastSentCap = nil,
    duelLiveSent = false,
    lastSetFa = 0,
    lastSetFb = 0,

    matchStarted = false,
    activeMid = nil,
    wasFighter = false,
    rulesSnappedMid = nil,

    lastWinPid = 0,
    lastLoserPid = 0,
    lastEndWhy = "",
    remoteDuel = false,
    lastBcAt = 0,
    lastBcKey = "",
    lastRuAt = 0,
    lastRemSec = nil,
    tlSec = 0,
    peerPkts = {},       -- [pid] = { hp, hpm, mpd, nm } 状态包快照（测试无替身时也可用）

    appliedKey = nil,    -- 记录已在本机生效的 "mid:round:state" 避免重复触发阶段钩子
    prevHost = nil,
    prevInMp = false,

    -- §307 D1：这一场的场地（房主在第 1 回合 cd 定：F2 存的场地，否则房主当前位置 + 朝向、半径 400）
    arena = nil,         -- { cx, cy, cz, yaw, radius, map }
    arenaMid = nil,
    arenaKv = nil,       -- 发给别人的 "cx:cy:cz:yaw:radius"
    arenaMap = nil,      -- 场地在哪张图（和本地 G.mapName 比，判断观众 / 选手是不是同图）
    lastArenaBc = nil,   -- 上一次经可靠聊天广播的场地
    placedKey = nil,     -- "mid:round"：这一回合已经归位过（场地晚到也不会再挪）
    -- §307 D5：本回合自己掉的血（只算掉，回血不抵）
    dtk = 0,
    dtkMid = nil,
    dtkRound = nil,
    peerDtk = {},        -- [pid] = { mid, rd, v }
    -- §307 D8：这一回合已经播过倒地（按 "mid:round" 去重）
    fellKey = nil,
    -- §307 D3：F1 双击确认（认输 / 房主停止轮换）
    f1Arm = nil,         -- { kind = "surrender" | "stop", at = tn }
    infoCache = nil,     -- 给 BASEHOOK.mp.duelInfo 复用，别每次造表
}

local function ensureStats(pid)
    if not pid or pid <= 0 then return nil end
    local s = DUEL.stats[pid]
    if not s then s = { w = 0, l = 0 }; DUEL.stats[pid] = s end
    return s
end

local function listHas(arr, val)
    for i = 1, #arr do if arr[i] == val then return i end end
    return nil
end

local function listRemove(arr, val)
    for i = #arr, 1, -1 do
        if arr[i] == val then table.remove(arr, i) end
    end
end

local function moveToTail(pid)
    if not pid or pid <= 0 then return end
    listRemove(DUEL.order, pid)
    DUEL.order[#DUEL.order + 1] = pid
end

-- 11-17 用户"旧版有房主设置，其他人只能观战，从 3 号开始永远不下场"：轮换规则 fixed。
-- 房主算：自己没开只看不上场的人里排在前两位的上场，其余的人当只看不上场（不出现、一直观战）；
-- 发给客机的 mdq= 里只看不上场那一位就是这个结果，客机不用知道规则
local function fixedPair()
    -- 11-18 客机也一直知道房主的轮换规则（状态包 mdr=），不靠房主发来的 mdq 里"被 fixed 排除"的标记
    if not mp.isHost() and DUEL.remoteRot ~= nil then return DUEL.remoteRot == "fixed" end
    return mp.isHost() and DUEL.rot() == "fixed"
end
local function personalQueue()
    local q = {}
    for i = 1, #DUEL.order do
        local pid = DUEL.order[i]
        if pid and pid > 0 and not DUEL.watch[pid] then
            q[#q + 1] = pid
        end
    end
    return q
end
function DUEL.isWatch(pid)
    if not pid or pid <= 0 then return false end
    if DUEL.watch[pid] then return true end
    if not fixedPair() then return false end
    local q = personalQueue()
    return pid ~= q[1] and pid ~= q[2]
end
local function activeQueue()
    local q = personalQueue()
    if fixedPair() then q = { q[1], q[2] } end
    return q
end

local function syncRoster(rosterList)
    local present = {}
    local sorted = {}
    for _, p in ipairs(rosterList or {}) do
        local pid = tonumber(p.pid)
        if pid and pid > 0 and not present[pid] then
            present[pid] = true
            sorted[#sorted + 1] = pid
        end
    end
    table.sort(sorted)
    -- 新人按 pid 递增（即加入顺序）追加到队尾
    for _, pid in ipairs(sorted) do
        if not listHas(DUEL.order, pid) then
            DUEL.order[#DUEL.order + 1] = pid
        end
        ensureStats(pid)
    end
    -- 已离开房间的人移出队列与临时表（保留或清理：按离开移除 watch/ready）
    for i = #DUEL.order, 1, -1 do
        local pid = DUEL.order[i]
        if not present[pid] then
            table.remove(DUEL.order, i)
            DUEL.watch[pid] = nil
            DUEL.readySet[pid] = nil
        end
    end
    -- 本地 myWatch 同步给自己对应的 pid（房主或待广播时用）
    local me = mp.myPid()
    if me and me > 0 and DUEL.myWatch then
        DUEL.watch[me] = true
    end
    return present
end

local function sendDuelCmd(fa, fb, live)
    fa = fa or 0
    fb = fb or 0
    if fa ~= DUEL.lastSetFa or fb ~= DUEL.lastSetFb then
        DUEL.lastSetFa, DUEL.lastSetFb = fa, fb
        BC.cmd("duelset", string.format("fa=%d\nfb=%d\n", fa, fb))
    end
    if live ~= nil and live ~= DUEL.duelLiveSent then
        DUEL.duelLiveSent = live
        BC.cmd("duelphase", string.format("live=%d\n", live and 1 or 0))
    end
end

local function fireMatchStart(mid)
    if DUEL.matchStarted and DUEL.activeMid == mid then return end
    if DUEL.matchStarted then
        BC.onMatchEnd(DUEL.activeMid, "重新开始")
    end
    DUEL.matchStarted = true
    DUEL.activeMid = mid
    BC.onMatchStart(mid)
end

local function fireMatchEnd(why)
    if not DUEL.matchStarted then return end
    local mid = DUEL.activeMid
    DUEL.matchStarted = false
    DUEL.activeMid = nil
    BC.onMatchEnd(mid, why or "对局结束")
end

local function remainNow(tn)
    if DUEL.isHostCache then
        if not DUEL.stateTill then return 0 end
        return math.max(0, DUEL.stateTill - tn)
    end
    if not DUEL.remSyncAt or DUEL.remSync <= 0 then return 0 end
    return math.max(0, DUEL.remSync - (tn - DUEL.remSyncAt))
end

local function remSecInt(tn)
    return math.max(0, math.ceil(remainNow(tn)))
end

local function oppOf(myPid)
    if myPid == DUEL.fa then return DUEL.fb end
    if myPid == DUEL.fb then return DUEL.fa end
    return 0
end

-- ---- §307 D1：开战点 / 归位 / 观众摆位 / 同图判定
-- 房主在第 1 回合 cd 定场地：有 F2 存的就用，否则用房主当前位置 + 当前朝向、半径 400。
-- 两位选手沿场地朝向面对面：fa 在中心 − 朝向×半径，fb 在中心 + 朝向×半径；观众同图且离中心 > 30 米时放到侧面 8 米、面朝中心。
-- 12-08 §523 基础包 TOOLS 有同一份（角度折算 / m:ss）就用它；老基础包没有 = 下面照旧
local function normYaw(yaw)
    local tools = ctx and ctx.tools
    if tools and tools.normYaw then return tools.normYaw(yaw) end
    yaw = tonumber(yaw) or 0.0
    return (yaw + 180.0) % 360.0 - 180.0
end

-- §307 D7：HUD 剩余时间用 m:ss；最后 10 秒照旧按秒显示
local function mmss(sec)
    local tools = ctx and ctx.tools
    if tools and tools.mmss then return tools.mmss(sec) end
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end
local function remText(rem)
    rem = math.max(0, math.floor(tonumber(rem) or 0))
    if rem <= 10 then return string.format("[%ds]", rem) end
    return "[" .. mmss(rem) .. "]"
end

local function arenaToken(a)
    if not a then return nil end
    return string.format("%.1f:%.1f:%.1f:%.2f:%.1f", a.cx or 0, a.cy or 0, a.cz or 0, a.yaw or 0, a.radius or 400.0)
end

local function parseArena(tok)
    if type(tok) ~= "string" or tok == "" then return nil end
    local cx, cy, cz, yaw, r = tok:match("^([%d%.%-]+):([%d%.%-]+):([%d%.%-]+):([%d%.%-]+):([%d%.%-]+)$")
    if not cx then return nil end
    return { cx = tonumber(cx) or 0.0, cy = tonumber(cy) or 0.0, cz = tonumber(cz) or 0.0,
             yaw = normYaw(yaw), radius = tonumber(r) or 400.0 }
end

local function setArena(a, map)
    if not (a and a.cx and a.cy and a.cz) then return false end
    a.map = (map and map ~= "") and map or nil
    local kv = arenaToken(a)
    local changed = (DUEL.arenaKv ~= kv or DUEL.arenaMap ~= a.map)
    DUEL.arena, DUEL.arenaKv, DUEL.arenaMap = a, kv, a.map
    return true, changed
end

-- 房主选场地。§476（11.30 用户"改成和旧版房间相同，玩家对决位置根据最后一次站立的位置进行匹配"）：
--   以前叫号那一刻就用房主当时站的位置当场地中心（= 上一场刚打完的位置），之后怎么走都不改。
--   现在：有 F2 存的场地照旧用（叫号时就定，好显示开战点光柱）；没有就到两人都准备好、开打那一刻（final）才定，
--   以"锚点选手"最后一次站立的位置为准：房主自己上场就是房主（同旧版"主机原地不动"），不然是 fa，读不到换 fb，
--   再读不到退回房主自己的位置。锚点选手原地不动、朝向不变，对手放到他正前方 2×半径、面对面。
local function pickArenaHost(tn, final)
    if not mp.isHost() then return end
    local cx, cy, cz, r, yaw, map = mp.getArena()
    local how = "F2 存的场地"
    if not (cx and cy and cz) then
        if not final then return end
        local me = mp.myPid()
        local anchors = (me == DUEL.fa or me == DUEL.fb) and { me } or { DUEL.fa, DUEL.fb }
        local ax, ay, az, ayaw, amap, apid
        for _, pid in ipairs(anchors) do
            if pid and pid > 0 then
                if pid == me then ax, ay, az, ayaw, amap = mp.selfPos()
                elseif mp.peerPos then ax, ay, az, ayaw, amap = mp.peerPos(pid) end
                if ax then apid = pid; break end
            end
        end
        if not ax then
            ax, ay, az, ayaw, amap = mp.selfPos()
            if not ax then return end
            apid = me
            how = "房主自己的位置（读不到选手位置）"
        else
            how = string.format("%s 最后站的位置 (%.0f, %.0f)", (apid == me) and "房主自己" or (mp.nameOf and mp.nameOf(apid) or tostring(apid)), ax, ay)
        end
        r = 400.0
        local rad = math.rad(tonumber(ayaw) or 0.0)
        cx, cy, cz = ax + math.cos(rad) * r, ay + math.sin(rad) * r, az
        -- fa 站 中心 − 朝向×r 面朝 yaw；fb 站 中心 + 朝向×r 面朝 yaw+180：锚点是 fb 时把场地朝向转 180°，他仍站在原地、面朝原来的方向
        yaw = (apid == DUEL.fb) and normYaw((tonumber(ayaw) or 0.0) + 180.0) or (tonumber(ayaw) or 0.0)
        map = amap
    end
    setArena({ cx = tonumber(cx) or 0.0, cy = tonumber(cy) or 0.0, cz = tonumber(cz) or 0.0,
               yaw = normYaw(yaw), radius = tonumber(r) or 400.0 }, map)
    DUEL.arenaMid = DUEL.mid
    DUEL.placedKey = nil
    out("对决：第 %d 场场地（%s）中心 (%.0f, %.0f, %.0f)，朝向 %.0f，半径 %.0f，地图 %s",
        DUEL.mid or 0, how, DUEL.arena.cx, DUEL.arena.cy, DUEL.arena.cz, DUEL.arena.yaw, DUEL.arena.radius,
        tostring(DUEL.arena.map or "?"))
end

local function sameArenaMap()
    local a = DUEL.arena
    if not (a and a.map) then return true end           -- 场地是哪张图不知道：不拦
    local myMap = mp.mapName()
    return not (myMap and myMap ~= a.map)
end

-- 选手每回合 cd 归位（两人沿场地朝向面对面；朝向对方）
local function placeFighterRound(tn)
    local a = DUEL.arena
    if not a then return false end
    local me = mp.myPid()
    if me ~= DUEL.fa and me ~= DUEL.fb then return false end
    if not sameArenaMap() then
        mp.notice(T("不在对决地图 · 双击 F1 前往", "WRONG MAP · F1 x2 TO TRAVEL"), "", 4.0)
        return false
    end
    local rad = math.rad(a.yaw or 0.0)
    local side = (me == DUEL.fa) and -1.0 or 1.0
    local x = a.cx + math.cos(rad) * (a.radius or 400.0) * side
    local y = a.cy + math.sin(rad) * (a.radius or 400.0) * side
    local yaw = (me == DUEL.fa) and (a.yaw or 0.0) or normYaw((a.yaw or 0.0) + 180.0)
    mp.placeSelf(x, y, a.cz, yaw, a.cx, a.cy, a.cz)
    DUEL.placedKey = string.format("%d:%d", DUEL.mid or 0, DUEL.round or 0)
    out("对决：我 %s，归位到 (%.0f, %.0f) 朝向 %.0f（场地中心 %.0f, %.0f）", me == DUEL.fa and "fa" or "fb",
        x, y, yaw, a.cx, a.cy)
    return true
end

-- 观众：同图、离场地中心 > 30 米 → 放到侧面 8 米（不在两位选手连线上），面朝中心；不同图提示（D1）
local function placeSpectatorRound(tn)
    local a = DUEL.arena
    if not a then return end
    local me = mp.myPid()
    if me == DUEL.fa or me == DUEL.fb then return end
    local myMap = mp.mapName()
    if a.map and myMap and a.map ~= myMap then
        mp.notice(T("对决在其他地图 · 双击 F1 前往", "DUEL ON ANOTHER MAP · F1 x2 TO TRAVEL"), "", 4.0)
        return
    end
    local x, y = mp.selfPos()
    if not (x and y) then return end
    local dx, dy = x - a.cx, y - a.cy
    if dx * dx + dy * dy <= 3000.0 * 3000.0 then return end      -- 30 米内不挪
    local ang = math.rad(a.yaw or 0.0) + math.pi / 2.0            -- 场地朝向的侧面
    local px, py = a.cx + math.cos(ang) * 800.0, a.cy + math.sin(ang) * 800.0
    local face = math.deg((math.atan2 or math.atan)(a.cy - py, a.cx - px))
    mp.placeSelf(px, py, a.cz, face, a.cx, a.cy, a.cz)
    out("对决：观众离场地 %.0f 米，摆到侧面 (%.0f, %.0f) 面朝中心", math.sqrt(dx * dx + dy * dy) / 100.0, px, py)
end

-- 每回合 cd 两人都站起来（选手自己的用 Self，观众 / 另一位用 Peer）
local function standBoth()
    local me = mp.myPid()
    for _, pid in ipairs({ DUEL.fa, DUEL.fb }) do
        if pid and pid > 0 then
            if pid == me then mp.standSelf() else mp.standPeer(pid) end
        end
    end
end

-- §307 D8：按这一回合的赢家给输家播倒地（自己输了用 fallSelf，其余用 fallPeer；平局两边都倒）
local function applyRoundFall(winner, mid, rd)
    mid, rd = mid or DUEL.mid, rd or DUEL.round
    local key = string.format("%d:%d", mid or 0, rd or 0)
    if DUEL.fellKey == key then return end
    DUEL.fellKey = key
    local me = mp.myPid()
    local targets = {}
    if winner == DUEL.fa or winner == DUEL.fb then
        targets[1] = (winner == DUEL.fa) and DUEL.fb or DUEL.fa
    else
        targets = { DUEL.fa, DUEL.fb }
    end
    for _, pid in ipairs(targets) do
        if pid and pid > 0 then
            if pid == me then mp.fallSelf() else mp.fallPeer(pid) end
        end
    end
end

-- §307 D3 / D8：屏幕提示（本地 + 可靠聊天广播一份；旧客户端不认 kind 就忽略）
local function announceText(kind, pid)
    local nm = mp.nameOf(pid)
    if kind == "surr" then
        return string.format(T("%s 认输", "%s SURRENDERS"), nm)
    elseif kind == "leave" then
        return string.format(T("%s 掉线 · 不计胜负", "%s DISCONNECTED · NO CONTEST"), nm)
    elseif kind == "left" then      -- 12-24 武林盟主：离开 / 掉线的判负
        return string.format(T("%s 离场 · 判负", "%s LEFT · DEFEAT"), nm)
    end
    return nil
end
-- 12-28 可靠通道把最近 128 条里一字不差的消息当重复丢掉：第二次换走对决的 off|、"准备 → 取消 → 再准备"的第二个 r| 对方都收不到。
-- 同样的话再发时在数字前补 0（收方按数字读，旧版也认），第一次照原样
function DUEL.say(fmt, v)
    v = type(v) == "number" and string.format("%d", v) or tostring(v)
    local key = fmt .. v
    DUEL.said = DUEL.said or {}
    local n = DUEL.said[key] or 0
    DUEL.said[key] = n + 1
    mp.relChat(string.format(fmt, ("0"):rep(n % 64) .. v))
end

local function showAnnounce(kind, pid)
    local msg = announceText(kind, pid)
    if msg then mp.notice(msg, msg, 3.5) end
end
local function announce(kind, pid)
    if DUEL.rank then DUEL.rank.mark(kind, pid) end
    showAnnounce(kind, pid)
    DUEL.say("t|" .. kind .. "|%s", pid or 0)
end

-- 回合 / 一场的结果另发一份（房主当观众时状态包走可靠聊天，这份保证各端都知道赢家 / 输家）
local function sendOutcome(winner, loser, mid, rd)
    mid, rd = mid or DUEL.mid, rd or DUEL.round
    DUEL.lastWinPid, DUEL.lastLoserPid = winner or 0, loser or 0
    mp.relChat(string.format("o|%d|%d|%d|%d", winner or 0, loser or 0, mid or 0, rd or 0))
end

-- §307 D3：F1 双击确认（3 秒内第二次）
local function f1ArmCheck(kind, tn)
    -- 12-08 §522 3f 基础包的"连按两次"（同下面：3 秒内同一种第二次算；记录照旧放 DUEL.f1Arm，按成了清掉）；老基础包没有 = 下面照旧
    if ctx and ctx.press2 and ctx.press2.hit then
        local st = DUEL.f1Arm or {}
        local hit = ctx.press2.hit(st, kind, tn, 3.0)
        DUEL.f1Arm = (not hit) and st or nil
        return hit
    end
    local a = DUEL.f1Arm
    if a and a.kind == kind and tn - (a.at or 0) <= 3.0 then
        DUEL.f1Arm = nil
        return true
    end
    DUEL.f1Arm = { kind = kind, at = tn }
    return false
end

-- 叫号时：选手和房主 / 对手不在同一张图 → 提示（F1 那里会拒绝准备）
local function mapWarnReady()
    if DUEL.state ~= "ready" then return end
    local me = mp.myPid()
    if me ~= DUEL.fa and me ~= DUEL.fb then return end
    local ref = mp.isHost() and oppOf(me) or mp.hostPid()
    if ref and ref > 0 and not mp.sameMapAs(ref) then
        if mp.isHost() then     -- 11-17：房主自己就在对决地图，以前也提示"去房主所在地图"
            mp.notice(string.format(T("等待 %s 到场", "WAITING FOR %s"), mp.nameOf(ref)), "", 4.0)
        else
            mp.notice(T("不在对决地图 · 双击 F1 前往", "WRONG MAP · F1 x2 TO TRAVEL"), "", 4.0)
        end
    end
end

-- 11-17：不交手的阶段（待机 / 即将对决 / 一场结束）大家都在场上；只看不上场的人一直观战
local freePhaseView
-- 只看不上场的结果变了（房主改轮换规则 / 有人进出改变了前两位）：不交手的阶段马上进 / 出观战
local function recheckView()
    if not (DUEL.state == "idle" or DUEL.state == "ready" or DUEL.state == "end") then return end
    local me = mp.myPid()
    if not me or me <= 0 then return end
    local w = DUEL.myWatch or DUEL.isWatch(me) or false
    if w ~= (DUEL.viewWatch or false) then freePhaseView("只看不上场变了") end
end
function freePhaseView(why)
    local me = mp.myPid()
    local w = DUEL.myWatch or (me and me > 0 and DUEL.isWatch(me)) or false
    DUEL.viewWatch = w
    if w then mp.specStart() else mp.specStop(why) end
end

local function cleanupFighter(why)
    if DUEL.wasFighter then
        local opp = oppOf(mp.myPid())
        if opp > 0 then mp.setPeerFaction(opp, false) end
        BC.pcbOff(why or "结束对决")       -- §307 D6：离开交手撤掉 §261 的战斗状态
        mp.unshield()
        BC.arnUnlock(why or "结束对决")
        mp.rulesEnd(why or "结束对决")
        mp.unlockSelf(why or "观众/闲置不锁血")
        DUEL.wasFighter = false
        DUEL.rulesSnappedMid = nil
    end
    DUEL.myDown = false
    DUEL.downRound = nil
    DUEL.downMid = nil
    DUEL.fightHp = nil
end

-- §260：对局中不能开界面（只在事件上调，uiSync 自己幂等）。只屏蔽当前上场的两位；
-- ready 阶段从我按了 F1 起算，被换下 / 准备被撤 / 离开房间就挂回。
function DUEL.uiWant()
    if not DUEL.isDuel() then return false end
    local me = mp.myPid()
    if not (me and me > 0 and (me == DUEL.fa or me == DUEL.fb)) then return false end
    local st = DUEL.state
    if st == "cd" or st == "fight" or st == "rend" then return true end
    if st == "ready" then return DUEL.readySet[me] and true or false end
    return false
end
local function duelUiSync(why)
    if mp.uiSync then pcall(mp.uiSync, why) end
end

-- 本机进入对决阶段时统一执行规则 / 位置 / 观战镜头（房主与客机共用这一处逻辑）
local function applyLocalPhase(tn)
    local st, mid, rd, fa, fb = DUEL.state, DUEL.mid, DUEL.round, DUEL.fa, DUEL.fb
    local key = string.format("%d:%d:%s:%d:%d", mid, rd, st, fa, fb)
    if DUEL.appliedKey == key then return end
    DUEL.appliedKey = key
    if BC.arnRefresh then BC.arnRefresh("对决 " .. tostring(st)) end     -- 11-17 开战点光柱跟着阶段放 / 收

    local myPid = mp.myPid()
    local fighter = myPid > 0 and (myPid == fa or myPid == fb)
    duelUiSync("对决 " .. tostring(st))     -- §260 进 / 出对局阶段
    DUEL.rank.phase(tn)                     -- 12-24 武林盟主：开局 / 比分 / 打完报给排位插件（普通对决不做）
    -- §450 观众：交手中两位选手互为敌对（factionFor），进 / 出交手都重排一次（选手自己仍由下面 setPeerFaction 切）
    if not fighter and mp.syncFactions then pcall(mp.syncFactions) end

    if st == "idle" then
        fireMatchEnd(DUEL.lastEndWhy ~= "" and DUEL.lastEndWhy or "回到待机")
        standBoth()
        cleanupFighter("回到待机")
        freePhaseView("回到待机")
        DUEL.fellA, DUEL.fellB, DUEL.fellKey = nil, nil, nil
        return
    end

    if st == "ready" then
        -- 11-17 用户定（贴近旧版）：叫号（即将对决）时所有人都还在场上、可见；两人都按 F1 开打（倒计时）起其他人才进观战；
        -- 只看不上场的人全程观战
        standBoth()
        cleanupFighter("等待准备")
        freePhaseView("等待准备")
        mapWarnReady()                    -- §307 D1：不在房主那张图 → 提示（F1 准备会拒绝）
        DUEL.fellA, DUEL.fellB, DUEL.fellKey = nil, nil, nil
        return
    end

    if st == "end" then
        fireMatchEnd(DUEL.lastEndWhy ~= "" and DUEL.lastEndWhy or "对局结束")
        cleanupFighter("对局结束")
        freePhaseView("对局结束")      -- 11-17：一场打完所有人再出现（只看不上场的除外）
        -- §307 D7：一场结束（选手看胜负，观众看谁赢）
        if DUEL.lastWinPid and DUEL.lastWinPid > 0 then
            local nm = mp.nameOf(DUEL.lastWinPid)
            if fighter then
                if ctx.notice then
                    ctx.notice(DUEL.lastWinPid == myPid and T("胜利", "VICTORY") or T("败北", "DEFEAT"),
                               DUEL.lastWinPid == myPid and T("技高一筹", "WELL FOUGHT") or T("来日再战", "ANOTHER DAY"), 4.0)
                end
            else
                mp.notice(string.format(T("%s 胜", "%s WINS"), nm), "", 4.0)
            end
        else
            local w = DUEL.whyText(DUEL.lastEndWhy)
            mp.notice(w ~= "" and w or T("对决结束", "DUEL OVER"), "", 4.0)
        end
        return
    end

    -- active match: cd | fight | rend
    mp.pruneNonFighters(fa, fb)
    if st == "cd" then
        fireMatchStart(mid)
        standBoth()                       -- §307 D8：下回合 cd 两人都站起来
        if mp.cancelAllMoves then mp.cancelAllMoves("对决倒计时") end     -- §364 开打前放的招别带进交手
        DUEL.fellA, DUEL.fellB, DUEL.fellKey = nil, nil, nil
        DUEL.dtk, DUEL.dtkMid, DUEL.dtkRound = 0, mid, rd      -- §307 D5：新回合重新累计受伤
        if fighter then
            local opp = oppOf(myPid)
            mp.specStop("上场对决")
            DUEL.wasFighter = true
            if rd == 1 or DUEL.rulesSnappedMid ~= mid then
                BC.rulesSnapshot()
                DUEL.rulesSnappedMid = mid
            end
            mp.refillSelf()
            mp.lockSelf()
            -- §307 D1：每回合都锁操作；有场地就归位（没有场地也锁）
            if DUEL.arena and DUEL.placedKey ~= string.format("%d:%d", mid or 0, rd or 0) then
                placeFighterRound(tn)
            end
            BC.arnLock()
            mp.cdStart()
            BC.rulesBegin("cd", "第 " .. rd .. " 回合倒计时", rd == 1, tn)
            if opp > 0 then mp.setPeerFaction(opp, false) end
            DUEL.myDown = false
            DUEL.downRound = nil
            DUEL.downMid = nil
        else
            cleanupFighter("观众不锁血")
            mp.specStart({ fa, fb }, tn)
            placeSpectatorRound(tn)       -- §307 D1：观众太远就摆到场地侧面
        end
        -- §307 D7：cd 开始（选手和观众都提示）
        if ctx.notice then
            ctx.notice(string.format(T("第 %d 回合", "ROUND %d"), rd), "", 2.5)
        end
    elseif st == "fight" then
        fireMatchStart(mid)
        if fighter then
            local opp = oppOf(myPid)
            mp.specStop("上场对决")
            if not DUEL.wasFighter then
                DUEL.wasFighter = true
                if DUEL.rulesSnappedMid ~= mid then
                    BC.rulesSnapshot()
                    DUEL.rulesSnappedMid = mid
                end
                mp.lockSelf()
            end
            BC.arnUnlock("开打")
            mp.fightStart()
            BC.rulesBegin("fight", "第 " .. rd .. " 回合开打", false, tn)
            if opp > 0 then mp.setPeerFaction(opp, true) end
            DUEL.myDown = false
            DUEL.downRound = nil
            DUEL.downMid = nil
            DUEL.fightHp = select(1, mp.selfHp())
        else
            cleanupFighter("观众不锁血")
            mp.specStart({ fa, fb }, tn)
        end
        mp.notice(T("开战！", "FIGHT!"), "", 1.5)       -- §307 D7：开打（选手和观众）
    elseif st == "rend" then
        if fighter then
            local opp = oppOf(myPid)
            if opp > 0 then mp.setPeerFaction(opp, false) end
            BC.pcbOff("第 " .. tostring(rd) .. " 回合结束")      -- §307 D6：和旧版 rend 一样撤掉战斗状态
            -- §307 D7：回合结果（胜 / 负 / 平局重打）
            if DUEL.lastWinPid and DUEL.lastWinPid > 0 then
                if DUEL.lastWinPid == myPid then
                    mp.notice(T("本回合胜", "ROUND WON"), "", 2.5)
                else
                    mp.notice(T("本回合负", "ROUND LOST"), "", 2.5)
                end
            else
                mp.notice(T("平局 · 重赛", "DRAW · REMATCH"), "", 2.5)
            end
        else
            mp.specStart({ fa, fb }, tn)
            if DUEL.lastWinPid and DUEL.lastWinPid > 0 then
                mp.notice(string.format(T("%s 胜此回合", "%s TAKES THE ROUND"), mp.nameOf(DUEL.lastWinPid)), "", 2.5)
            else
                mp.notice(T("平局 · 重赛", "DRAW · REMATCH"), "", 2.5)
            end
        end
    end
end

-- 场地比 cd 状态晚到时（可靠聊天 / 状态包分两条路），补一次归位；已经归位过就不再挪
local function placeIfNeeded(tn)
    if DUEL.state ~= "cd" then return end
    local me = mp.myPid()
    local key = string.format("%d:%d", DUEL.mid or 0, DUEL.round or 0)
    if me == DUEL.fa or me == DUEL.fb then
        if DUEL.placedKey ~= key then placeFighterRound(tn) end
    else
        placeSpectatorRound(tn)
    end
end

-- ---- 序列化 / 解析网络消息（状态包 mdu=/mdq= 与 REL @duel:）

local function formatMdu(tn)
    return string.format("%d:%d:%d:%d:%d:%d:%s:%d",
        DUEL.mid or 0, DUEL.fa or 0, DUEL.fb or 0, DUEL.round or 0,
        DUEL.winsA or 0, DUEL.winsB or 0, DUEL.state or "idle", remSecInt(tn))
end

local function formatMdq()
    local parts = {}
    for i = 1, #DUEL.order do
        local pid = DUEL.order[i]
        local st = ensureStats(pid)
        -- 11-18 只发"自己选的只看不上场"；fixed（只有前两位上场）由 mdr= 让客机自己算，
        -- 不然客机关掉只看后，房主发回来的 mdq 还是 1，客机会以为房主没收到、一直补发
        parts[#parts + 1] = string.format("%d:%d:%d:%d:%d",
            pid,
            DUEL.watch[pid] and 1 or 0,
            st and st.w or 0,
            st and st.l or 0,
            DUEL.readySet[pid] and 1 or 0)
    end
    return table.concat(parts, ",")
end

local function parseMdq(str)
    if not str or str == "" then
        if str == "" then DUEL.order = {} end
        return
    end
    local ord, watch, rdy = {}, {}, {}
    for tok in str:gmatch("[^,]+") do
        local pid, w, wn, ls, r = tok:match("^(%d+):([01]):(%d+):(%d+):([01])$")
        pid = tonumber(pid)
        if pid and pid > 0 then
            ord[#ord + 1] = pid
            if w == "1" then watch[pid] = true end
            if r == "1" then rdy[pid] = true end
            local st = ensureStats(pid)
            st.w, st.l = tonumber(wn) or 0, tonumber(ls) or 0
        end
    end
    if #ord > 0 then
        DUEL.order = ord
        DUEL.watch = watch
        -- §476 房主还没收到我的 r / u 时下发的旧名单别把我本机刚改的准备盖回去（2 秒内以本机为准，对上了就清）
        local meR = mp.myPid()
        if meR and meR > 0 and not mp.isHost() and DUEL.myRdyAt then
            if nowFn() - DUEL.myRdyAt < 2.0 and (rdy[meR] and true or false) ~= (DUEL.myRdyWant and true or false) then
                rdy[meR] = DUEL.myRdyWant and true or nil
            else
                DUEL.myRdyAt = nil
            end
        end
        local wasR = meR and DUEL.readySet[meR]
        DUEL.readySet = rdy
        if meR and meR > 0 and (wasR and true or false) ~= (rdy[meR] and true or false) then duelUiSync("对决 准备同步") end
        -- 11-17 实测：客机切"只看不上场"的那条消息房主没收到，房主一直按旧的算。房主名单里我的标记和本机对不上就补发。
        -- 11-18 用户"我在其他人的房间里无法上场，我只观战都关着"：补发不再只发 3 次（房主旧版 / 丢包就永远卡着），
        -- 隔 3 秒一直补到对上为止；状态包也带 dwo=，房主认这个就不用等聊天。
        local me = mp.myPid()
        if me and me > 0 and not mp.isHost() and listHas(ord, me) then
            local hostW = watch[me] and true or false
            local mine = DUEL.myWatch and true or false
            if hostW ~= mine then
                local t = nowFn()
                if not DUEL.watchResendAt or t - DUEL.watchResendAt >= 3.0 then
                    DUEL.watchResendAt = t
                    DUEL.watchResendN = (DUEL.watchResendN or 0) + 1
                    DUEL.say("w|%s|" .. (mine and "1" or "0"), me)
                    if DUEL.watchResendN == 3 then
                        out("对决：房主还没收到我的只看不上场设置（继续每 3 秒补发，状态包也带着）")
                    end
                end
            end
            if mine then DUEL.watch[me] = true end
        end
    end
end

-- 12-24 双开实测：状态包和可靠消息是两条路，刚换阶段那一两秒旧的那份还会到（倒计时 → 又变回即将对决 → 又倒计时），
-- 盟主记分会以为这场没了、当场报结束。同一个房主、更早的那份，在换阶段后 STALE_SEC 内不认；真退回去的（取消 / 停止）房主会一直发，过了就认
local ORD, STALE_SEC = { idle = 0, ready = 1, cd = 2, fight = 3, rend = 4, ["end"] = 5 }, 2.0
local function staleState(nMid, nRd, st, tn, rel)
    if DUEL.stateFrom ~= mp.hostPid() then return false end      -- 换了房主：照新房主的
    local mid, rd = DUEL.mid or 0, DUEL.round or 0
    local older = nMid < mid or nMid == mid and (nRd < rd or nRd == rd and (ORD[st] or 0) < (ORD[DUEL.state] or 0))
    if not older then return false end
    return tn - (DUEL.stateAt or 0) < STALE_SEC or (rel and tn - (DUEL.mduAt or -100) < 1.0)      -- 可靠消息重发会晚好几秒：房主的状态包还在到就听状态包的
end

local function applyNetState(mduStr, mdqStr, tn, mdaStr, mdmStr, rel)
    if mdqStr ~= nil then parseMdq(mdqStr) end
    if not mduStr or mduStr == "" then return false end
    local mid, fa, fb, rd, wa, wb, st, rem = mduStr:match("^(%d+):(%d+):(%d+):(%d+):(%d+):(%d+):(%a+):(%d+)$")
    if not st then return false end
    local nMid = tonumber(mid) or 0
    local nFa = tonumber(fa) or 0
    local nFb = tonumber(fb) or 0
    local nRd = tonumber(rd) or 0
    local nWa = tonumber(wa) or 0
    local nWb = tonumber(wb) or 0
    local nRem = tonumber(rem) or 0
    if staleState(nMid, nRd, st, tn, rel) then return false end
    DUEL.stateFrom = mp.hostPid()
    if not rel then DUEL.mduAt = tn end
    DUEL.netAt, DUEL.leftAt = tn, nil

    local changed = (DUEL.mid ~= nMid or DUEL.fa ~= nFa or DUEL.fb ~= nFb or DUEL.round ~= nRd or DUEL.state ~= st)
    DUEL.mid, DUEL.fa, DUEL.fb = nMid, nFa, nFb
    DUEL.round, DUEL.winsA, DUEL.winsB = nRd, nWa, nWb
    DUEL.state = st
    DUEL.remoteDuel = true

    if changed or math.abs(remainNow(tn) - nRem) > 1.5 then
        DUEL.remSync = nRem
        DUEL.remSyncAt = tn
    end
    if changed then DUEL.stateAt = tn end
    -- §307 D1：新的第 1 回合前把上一场的旧场地清掉（场地在 a| 里先到的话已经标了 arenaMid，不会被清）
    if st == "ready" and DUEL.arena and DUEL.arenaMid ~= nMid then
        DUEL.arena, DUEL.arenaKv, DUEL.arenaMap, DUEL.lastArenaBc = nil, nil, nil, nil
    end
    -- §307 D1：场地跟着状态一起到（mda= / mdm=；旧客户端不认这两个字段，忽略也不报错）
    local arenaChanged = false
    if mdaStr and mdaStr ~= "" then
        local okA, ch = setArena(parseArena(mdaStr), mdmStr)
        arenaChanged = okA and ch
        if okA then DUEL.arenaMid = nMid end
    end
    applyLocalPhase(tn)
    if arenaChanged then placeIfNeeded(tn) end
    if mp.renameBars then mp.renameBars() end      -- 11-17 头顶"（即将对决）"
    recheckView()
    return true
end

local function broadcastHostState(tn, force)
    if not mp.isHost() or not DUEL.isDuel() then return end
    local mdu = formatMdu(tn)
    local mdq = formatMdq()
    local key = mdu .. "|" .. mdq
    local gap = (DUEL.state == "idle") and 2.5 or STATE_BC_SEC
    if force or key ~= DUEL.lastBcKey or (tn - DUEL.lastBcAt) >= gap then
        DUEL.lastBcAt = tn
        DUEL.lastBcKey = key
        if DUEL.arenaKv and (force or DUEL.arenaKv ~= DUEL.lastArenaBc) then
            DUEL.lastArenaBc = DUEL.arenaKv
            mp.relChat(string.format("a|%d|%s|%s", DUEL.mid or 0, DUEL.arenaKv, tostring(DUEL.arenaMap or "")))
        end
        mp.relChat("s|" .. mdu .. "|" .. mdq)
        if mp.renameBars then mp.renameBars() end
        recheckView()
    end
    if force or (tn - DUEL.lastRuAt) >= RULES_BC_SEC then
        local rkv = BC.hostRulesKv()
        if rkv and rkv ~= "" then
            DUEL.lastRuAt = tn
            if DUEL.lastRu and rkv ~= DUEL.lastRu then DUEL.ruN = ((DUEL.ruN or 0) + 1) % 64 end      -- 规则改过去又改回来：尾巴多几个分号，别被当成重复的
            DUEL.lastRu = rkv
            mp.relChat("ru|" .. rkv .. (";"):rep(DUEL.ruN or 0))
        end
    end
end

-- ---- 房主推进状态机

local function resetToIdle(why, tn)
    DUEL.loop = false
    DUEL.state = "idle"
    DUEL.fa, DUEL.fb = 0, 0
    DUEL.round, DUEL.winsA, DUEL.winsB = 0, 0, 0
    DUEL.stateTill = nil
    DUEL.readySet = {}
    DUEL.myRdyAt = nil            -- §476
    DUEL.lastEndWhy = why or ""
    sendDuelCmd(0, 0, false)
    mp.notifyTag("idle")
    applyLocalPhase(tn)
    broadcastHostState(tn, true)
end

local function startReadyPair(fa, fb, tn)
    DUEL.mid = (DUEL.mid or 0) + 1
    DUEL.fa, DUEL.fb = fa, fb
    DUEL.round = 0
    DUEL.winsA, DUEL.winsB = 0, 0
    DUEL.readySet = {}
    DUEL.myRdyAt = nil            -- §476
    DUEL.state = "ready"
    DUEL.stateAt = tn
    DUEL.stateTill = nil          -- 11-17：叫号后没有期限，一直等两人按 F1
    DUEL.lastEndWhy = ""
    DUEL.lastWinPid, DUEL.lastLoserPid = 0, 0
    -- §307 D1：新一场由房主在第 1 回合 cd 重新选场地（上一场的作废）
    DUEL.arena, DUEL.arenaKv, DUEL.arenaMap, DUEL.arenaMid = nil, nil, nil, nil
    DUEL.lastArenaBc, DUEL.placedKey = nil, nil
    DUEL.fellKey, DUEL.peerDtk = nil, {}
    -- 11-17 排查补齐：叫号时就定场地（以前第 1 回合倒计时才定），即将对决时两边就能看到蓝 / 橙开战点光柱（同旧版 1v1）
    if mp.isHost() then pickArenaHost(tn, false) end       -- §476 叫号时只定 F2 场地；没有就等开打那一刻
    sendDuelCmd(fa, fb, false)
    mp.notifyTag("idle")
    applyLocalPhase(tn)
    broadcastHostState(tn, true)
end

local function startRoundCd(rd, tn)
    DUEL.round = rd
    DUEL.state = "cd"
    DUEL.stateAt = tn
    DUEL.stateTill = tn + CD_SEC
    -- 12-25 先定下这一场的规则再取时限：对局中的取值函数读的是快照，不先换掉就拿到上一场的（改了时限晚一场才生效；
    -- 改过再开盟主房时带着旧时限进去，两边指纹对不上、整场不计分）。房主只观战时也要换
    if rd == 1 and DUEL.rulesSnappedMid ~= DUEL.mid then BC.rulesSnapshot(); DUEL.rulesSnappedMid = DUEL.mid end
    DUEL.tlSec = mp.tlLimit()
    if rd == 1 and mp.isHost() and not (DUEL.arena and DUEL.arenaMid == DUEL.mid) then pickArenaHost(tn, true) end      -- §307 D1：房主第 1 回合定场地（11-17 起叫号时已定，这里兜底）
    -- 11-17：倒计时起就算开打（联机程序 live=1 → 只有两位选手发包、其他人看不到也不发），以前到交手才 live
    if mp.isHost() then sendDuelCmd(DUEL.fa, DUEL.fb, true) end
    mp.notifyTag("cd")
    applyLocalPhase(tn)
    broadcastHostState(tn, true)
end

local function startFight(tn)
    DUEL.state = "fight"
    DUEL.stateAt = tn
    local tl = DUEL.tlSec and DUEL.tlSec > 0 and DUEL.tlSec or mp.tlLimit()
    DUEL.tlSec = tl
    DUEL.stateTill = (tl and tl > 0) and (tn + tl) or nil
    sendDuelCmd(DUEL.fa, DUEL.fb, true)
    mp.notifyTag("fight")
    applyLocalPhase(tn)
    broadcastHostState(tn, true)
end

-- 结束原因内部一直用中文串（日志 / 判断用），上屏在这里换成短词；以前英文界面直接显示中文
local WHY = { ["击倒"] = { "击倒", "KO" }, ["认输"] = { "认输", "SURRENDER" }, ["对手离开，判胜"] = { "对手离场", "OPPONENT LEFT" }, ["选手离开，对手获胜"] = { "对手离场", "OPPONENT LEFT" },
              ["选手离开，本场取消"] = { "对决取消", "DUEL CANCELLED" }, ["房主取消了这一场（不计）"] = { "对决取消", "DUEL CANCELLED" }, ["房主切换模式"] = { "玩法已更换", "MODE CHANGED" } }
function DUEL.whyText(w)
    if not w or w == "" then return "" end
    local t = WHY[w]
    if t then return T(t[1], t[2]) end
    return (w:find("^时间到") or w:find("^TIME UP")) and w or ""
end

local function finishMatch(winnerPid, loserPid, why, tn)
    local mid, rd = DUEL.mid, DUEL.round
    if winnerPid and winnerPid > 0 and loserPid and loserPid > 0 then
        local sw, sl = ensureStats(winnerPid), ensureStats(loserPid)
        if sw then sw.w = sw.w + 1 end
        if sl then sl.l = sl.l + 1 end
        local rot = DUEL.rot()
        if rot ~= "fixed" then         -- fixed：前两位一直是这两位，不轮换
            moveToTail(loserPid)
            if rot == "both" then moveToTail(winnerPid) end
        end
        applyRoundFall(winnerPid, mid, rd)       -- §307 D8：最后这一回合也按输家播倒地
    end
    DUEL.lastEndWhy = why or "对局结束"
    -- §307 D7 / D8：先把赢家 / 输家发给各端（状态包 mdw= 也会带一份），旧客户端不认就不认
    sendOutcome(winnerPid or 0, loserPid or 0, mid, rd)
    DUEL.state = "end"
    DUEL.stateAt = tn
    DUEL.stateTill = DUEL.loop and (tn + NEXT_WAIT_SEC) or nil
    sendDuelCmd(DUEL.fa, DUEL.fb, false)
    mp.notifyTag("idle")
    applyLocalPhase(tn)
    broadcastHostState(tn, true)
end

-- §307 D2：房主从 ready 进 cd 前复核两位选手的禁用武器 / 影之武装。
-- 不过 = 那位当作没准备（走现有的准备超时换人路径），横幅点名，并给本人发一条提示。
local function tellPid(pid, code)
    if not (pid and pid > 0) then return end
    DUEL.say("e|%s|" .. code, pid)
end

local function wbanGateBeforeCd(tn)
    if not mp.wbanGateMulti then return true end
    local me = mp.myPid()
    local meFighter = (me == DUEL.fa or me == DUEL.fb)
    if meFighter then
        local okSelf, msgSelf = mp.wbanGateMulti({})       -- 房主自己也是选手：先查自己
        if not okSelf then
            DUEL.readySet[me] = nil
            duelUiSync("对决 准备被撤")
            mp.notice(msgSelf, msgSelf, 4.0)
            broadcastHostState(tn, true)
            return false
        end
    end
    -- 验收改：房主是观众时 gateMulti 带 skipSelf（不查房主自己），下面照样逐个查两位选手；
    -- 原来这里直接 return true，房主装着禁用武器时两位选手就完全不查了
    local bad = false
    for _, pid in ipairs({ DUEL.fa, DUEL.fb }) do
        if pid > 0 and pid ~= me and DUEL.readySet[pid] then
            local ok, msg = mp.wbanGateMulti({ [pid] = true }, not meFighter)
            if not ok then
                DUEL.readySet[pid] = nil
                bad = true
                mp.notice(msg, msg, 4.0)
                tellPid(pid, "wban")
                out("对决：%d 号复核没通过（%s），当作没准备", pid, tostring(msg))
            end
        end
    end
    if bad then broadcastHostState(tn, true); return false end
    return true
end

local function tryStartCd(tn)
    if not (DUEL.readySet[DUEL.fa] and DUEL.readySet[DUEL.fb]) then return false end
    if not wbanGateBeforeCd(tn) then return false end
    if not DUEL.rank.gate(tn) then duelUiSync("对决 准备被撤"); broadcastHostState(tn, true); return false end
    if mp.isHost() then pickArenaHost(tn, true) end        -- §476 每场开打那一刻按最后站的位置重定
    startRoundCd(1, tn)
    return true
end

local function callNextMatch(tn, reason)
    local q = activeQueue()
    if #q < 2 then
        resetToIdle(reason or "可上场人数不足 2 人", tn)
        mp.toast("可上场人数不足 2 人，暂停轮换", "FEWER THAN 2 ELIGIBLE PLAYERS; PAUSED")
        return false
    end
    startReadyPair(q[1], q[2], tn)
    return true
end

local function resolveFightHp(pid, pkt)
    if pid == mp.myPid() then
        local hp, hpm = mp.selfHp()
        return hp, hpm
    end
    if pkt then return pkt.hp, pkt.hpm end
    return nil, nil
end

local function isFighterDown(pid, pkt)
    local tag = string.format("%d:%d", DUEL.mid, DUEL.round)
    if pid == mp.myPid() then
        return DUEL.myDown and DUEL.downMid == DUEL.mid and DUEL.downRound == DUEL.round
    end
    return pkt and pkt.mpd == tag
end

local function resolvePkt(pid)
    local pkt = mp.peerPacket(pid)
    if pkt then return pkt end
    return DUEL.peerPkts[pid]
end

-- §307 D5：这一回合自己掉了多少血（只算掉；对手旧版没发 dtk= 就是 nil → 退回血量比）
local function takenOf(pid, pkt)
    if pid == mp.myPid() then
        if DUEL.dtkMid == DUEL.mid and DUEL.dtkRound == DUEL.round then return DUEL.dtk end
        return nil
    end
    local d = DUEL.peerDtk[pid]
    if d and d.mid == DUEL.mid and d.rd == DUEL.round then return d.v end
    return nil
end

local function tickHost(tn)
    local present = syncRoster(mp.roster())

    -- 掉线 / 离开检查（ready / cd / fight / rend）
    if DUEL.state == "ready" or DUEL.state == "cd" or DUEL.state == "fight" or DUEL.state == "rend" then
        local aOk = DUEL.fa > 0 and present[DUEL.fa]
        local bOk = DUEL.fb > 0 and present[DUEL.fb]
        if not aOk or not bOk then
            if DUEL.state == "ready" then
                DUEL.fa, DUEL.fb = 0, 0
                DUEL.readySet = {}
                if DUEL.loop then
                    callNextMatch(tn, "待选选手离开")
                else
                    resetToIdle("待选选手离开", tn)
                end
                return
            else
                local survivor = aOk and DUEL.fa or (bOk and DUEL.fb or 0)
                local leaver = aOk and DUEL.fb or DUEL.fa
                -- §307 D8：选手中途离开（MP.members 名单里没了）= 这一场不计胜负（同旧版"对方掉线，对局取消"），
                -- 留下的选手留在队首，8 秒后叫下一位（finishMatch 0/0 不记战绩、不轮换）
                -- 12-24 武林盟主：离开 / 掉线的判负；只有我（房主）收不到他、对手还收得到 = 不计（docs/RANKED_DUEL.md 第 2 节第 1 条）
                if DUEL.rank.on() and DUEL.rank.leaverLoses(leaver, survivor, tn) then
                    out("对决：选手 pid=%d 离开房间，判负（留下的 pid=%d）", leaver, survivor)
                    announce("left", leaver)
                    finishMatch(survivor, leaver, "对手离开，判胜", tn)
                    return
                end
                out("对决：选手 pid=%d 离开房间，这一场不计（留下的 pid=%d）", leaver, survivor)
                announce("leave", leaver)
                finishMatch(0, 0, "选手离开，本场取消", tn)
                if #activeQueue() < 2 then
                    DUEL.loop = false
                    DUEL.stateTill = nil
                end
                return
            end
        end
    end

    if DUEL.state == "ready" then
        -- 若某位被点名选手切了只看不上场，立即重抽
        if DUEL.watch[DUEL.fa] or DUEL.watch[DUEL.fb] then
            callNextMatch(tn, "选手切为观战")
            return
        end
        if DUEL.readySet[DUEL.fa] and DUEL.readySet[DUEL.fb] then
            if tryStartCd(tn) then return end      -- §307 D2：进 cd 前房主再复核禁用武器 / 影之武装
        end
        -- 11-17 用户："30 秒自动轮换机制去掉，人不在房主可以给他换下去"：叫号后一直等两人按 F1，不再准备超时换人
        -- （房主在成员页调顺序换人；对决不再用房间设置"轮到的人不准备多久算放弃"）
    elseif DUEL.state == "cd" then
        if DUEL.stateTill and tn >= DUEL.stateTill then
            startFight(tn)
            return
        end
    elseif DUEL.state == "fight" then
        local pktA = resolvePkt(DUEL.fa)
        local pktB = resolvePkt(DUEL.fb)
        local downA = isFighterDown(DUEL.fa, pktA)
        local downB = isFighterDown(DUEL.fb, pktB)

        local roundWin = nil   -- 0 = 平局重打，fa / fb = 胜方 pid
        local why = nil
        if downA and downB then
            roundWin, why = 0, "双方同时倒下，平局重打"
        elseif downA then
            roundWin, why = DUEL.fb, "击倒"
        elseif downB then
            roundWin, why = DUEL.fa, "击倒"
        elseif DUEL.stateTill and tn >= DUEL.stateTill then
            -- §307 D5：先比这一回合各自掉的血（多的输，一样平局）；对手旧版没发 dtk= 才退回血量百分比
            local ta, tb = takenOf(DUEL.fa, pktA), takenOf(DUEL.fb, pktB)
            if ta and tb then
                if ta < tb - HP_TIE_EPS then
                    roundWin, why = DUEL.fa, string.format(T("时间到 · 伤势 %.0f : %.0f", "TIME UP · DAMAGE %.0f : %.0f"), ta, tb)
                elseif tb < ta - HP_TIE_EPS then
                    roundWin, why = DUEL.fb, string.format(T("时间到 · 伤势 %.0f : %.0f", "TIME UP · DAMAGE %.0f : %.0f"), tb, ta)
                else
                    roundWin, why = 0, string.format(T("时间到 · 伤势相同（%.0f）", "TIME UP · EVEN DAMAGE (%.0f)"), ta)
                end
            else
                local missA = not ta and ((DUEL.fa == mp.myPid()) and "自己" or "对方")
                local missB = not tb and ((DUEL.fb == mp.myPid()) and "自己" or "对方")
                out("对决：没收到%s的本回合受伤（旧版 / 还没到），时间到按血量比判",
                    (missA and missB) and (missA .. "、" .. missB) or (missA or missB or "?"))
                local hpA, hpmA = resolveFightHp(DUEL.fa, pktA)
                local hpB, hpmB = resolveFightHp(DUEL.fb, pktB)
                local pctA = (hpA and hpmA and hpmA > 0) and (hpA / hpmA) or 1.0
                local pctB = (hpB and hpmB and hpmB > 0) and (hpB / hpmB) or 1.0
                if pctA > pctB + HP_TIE_EPS then
                    roundWin, why = DUEL.fa, string.format("时间到，血量比占优（%.0f%% : %.0f%%）", pctA * 100, pctB * 100)
                elseif pctB > pctA + HP_TIE_EPS then
                    roundWin, why = DUEL.fb, string.format("时间到，血量比占优（%.0f%% : %.0f%%）", pctB * 100, pctA * 100)
                else
                    roundWin, why = 0, string.format("时间到且血量比相同（%.0f%%），平局重打", pctA * 100)
                end
            end
        end

        if roundWin ~= nil then
            local loser = (roundWin == DUEL.fa) and DUEL.fb or (roundWin == DUEL.fb) and DUEL.fa or 0
            if roundWin == DUEL.fa then DUEL.winsA = DUEL.winsA + 1
            elseif roundWin == DUEL.fb then DUEL.winsB = DUEL.winsB + 1 end
            local need = mp.toWin(mp.bestOf())
            if DUEL.winsA >= need or DUEL.winsB >= need then
                local w = (DUEL.winsA >= need) and DUEL.fa or DUEL.fb
                local l = (w == DUEL.fa) and DUEL.fb or DUEL.fa
                finishMatch(w, l, why, tn)
            else
                -- §307 D8：各端按这一回合的输家播倒地（选手自己是输家就 fallSelf）
                sendOutcome(roundWin, loser, DUEL.mid, DUEL.round)
                applyRoundFall(roundWin, DUEL.mid, DUEL.round)
                DUEL.lastEndWhy = why or ""
                DUEL.state = "rend"
                DUEL.stateAt = tn
                DUEL.stateTill = tn + REND_SEC
                mp.notifyTag("fight")
                applyLocalPhase(tn)
                broadcastHostState(tn, true)
            end
            return
        end
    elseif DUEL.state == "rend" then
        if DUEL.stateTill and tn >= DUEL.stateTill then
            startRoundCd(DUEL.round + 1, tn)
            return
        end
    elseif DUEL.state == "end" then
        if DUEL.loop and DUEL.stateTill and tn >= DUEL.stateTill then
            callNextMatch(tn, "可上场人数不足 2 人")
            return
        end
    end
    -- 11-17 用户定（贴近旧版）：没有"开启对决轮换"这一步。房里能上场的够 2 人就自动叫先进来的两位进"即将对决"，各自按 F1 开打
    if (DUEL.state == "idle" or (DUEL.state == "end" and not DUEL.stateTill)) and #activeQueue() >= 2 then
        DUEL.loop = true
        callNextMatch(tn, "自动叫号")
        return
    end

    broadcastHostState(tn, false)
end

-- 12-24 武林盟主跑在对决房里的部分（记分 / 离开算谁的 / 复核 / 命中统计）
PART("pbz_duel_rank", { ctx = ctx, mp = mp, out = out, T = T, nowFn = nowFn, DUEL = DUEL, BC = BC, oppOf = oppOf })

-- ↓ 这一段搬到 pbz_duel_room.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("pbz_duel_room", {
    ctx = ctx, mp = mp, out = out, T = T, BC = BC,
    nowFn = nowFn, NEXT_WAIT_SEC = NEXT_WAIT_SEC, DUEL = DUEL, listHas = listHas,
    activeQueue = activeQueue, syncRoster = syncRoster, sendDuelCmd = sendDuelCmd, fireMatchEnd = fireMatchEnd,
    remSecInt = remSecInt, oppOf = oppOf, remText = remText, parseArena = parseArena,
    setArena = setArena, applyRoundFall = applyRoundFall, showAnnounce = showAnnounce, announce = announce,
    f1ArmCheck = f1ArmCheck, freePhaseView = freePhaseView, cleanupFighter = cleanupFighter, duelUiSync = duelUiSync,
    applyLocalPhase = applyLocalPhase, placeIfNeeded = placeIfNeeded, formatMdu = formatMdu, formatMdq = formatMdq,
    applyNetState = applyNetState, broadcastHostState = broadcastHostState, resetToIdle = resetToIdle, startReadyPair = startReadyPair,
    finishMatch = finishMatch, tellPid = tellPid, tryStartCd = tryStartCd, callNextMatch = callNextMatch,
    tickHost = tickHost,
})
return DUEL
end

