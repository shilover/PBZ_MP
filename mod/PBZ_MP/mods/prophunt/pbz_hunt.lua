-- pbz_hunt.lua —— 躲猫猫（变道具 + 感染）：多人房的扩展玩法 "prophunt"（docs/PROPHUNT.md）
-- 流程：全员准备 → 开打 → 各自切到临时存档（里武林的存档切换，真实进度不动）→ 每局：躲藏 → 搜寻 → 小结 → 几局打完结算 → 切回自己的存档
-- 房主说了算：抽人、种子、阶段、砍中、换边、得分；每秒发一次全部状态（S），丢一包下一包补上；换房主时新房主从最后一包接着跑
-- 各台自己算：物件摆在哪、谁先变什么、铃什么时候响（都按同一个种子）；我自己变成什么、朝哪由我说（F）
-- 不用游戏的伤害：全员同队（友方阵营，锁不上、打不到），砍没砍中按距离和方向自己算（R.strike）
--
-- H = require("pbz_hunt")(ctx, mp, d)，d：ROY（里武林，只借存档切换）、R、mkProps；返回多人模块的玩法扩展（pbz_multi_core.lua MODEX 的字段）
return function(ctx, mp, d)
local G, T, now = ctx.G, ctx.T, ctx.now
local out = ctx.out or function() end
local ROY, R = d.ROY, d.R
local function rule() return mp.rule or {} end
local function myPid() return (mp.myPid and mp.myPid()) or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function hostPid() return (mp.hostPid and mp.hostPid()) or 1 end
local function nameOf(pid) return (mp.nameOf and mp.nameOf(pid)) or (tostring(pid) .. "号") end
local function say(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end
local function p1() local a = G.getP1(); return a ~= nil and G.valid(a) and a or nil end
local function locOf(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local function fmt(s) s = math.max(0, math.ceil(s)); return string.format("%d:%02d", math.floor(s / 60), s % 60) end

local H = {
    STEP_SEC = 0.1, SLOT = "PBZMP_Hunt",
    LOAD_MAX = 120.0,          -- 等人进场最多多久
    WATCH_TRIES = 4, WATCH_GAP = 20.0,      -- 观众去场地最多试几次、隔多久
    LEAVE_SEC = 1.5, ENTER_TRIES = 8, ENTER_SEC = 60.0,      -- 试够次数、也过了这么多秒才放弃（存档系统正忙要等）
   
    START = { level = "PBZ_Xigu_WP", X = 4125.0, Y = 289738.0, Z = 1999326.0, yaw = -105.0 },      -- 登楼实测站得住的点
    cfg = { kind = "prop", single = true, sides = {}, laps = 0, seekers = 0, seek = R.SEEK_SEC },      -- kind：prop 变道具 / crowd 混入人群 / veil 隐身；single 单局定胜负 / 不是 = 轮换赛；sides 单局时房主指定谁搜谁躲 { [编号] = { r, nm } }；laps 轮数、seekers 开场几个人搜，0 = 自动
    title = { "躲猫猫", "HIDE AND SEEK" }, label = { "躲猫猫", "HIDE AND SEEK" },
    lives = 1, tl = 7 * 86400,
    flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true, noRank = true, noAi = true, noField = true, readyCheck = true },
}
H.R = R
local P = d.mkProps({ G = G, R = R, W = d.W, mkCrowd = d.mkCrowd, out = out, now = now })
H.P = P
local PH = { "load", "hide", "seek", "res", "over" }
local PHN = {}
for i, k in ipairs(PH) do PHN[k] = i end
-- 按键（名字是 UE 的，{ 键鼠, 手柄 }）：躲的人 换外形、锁定朝向 / 小动作、跳、按住慢走 / 奔跑；搜寻者 搜魂（默认 J / ↑，房间面板里可改）
-- 手柄撞不撞：躲的人出招 / 喝药 / 切武器那几组整组摘了；搜寻者只摘喝药那组（poseStep），↑ ↓ 就空出来了。奔跑跟游戏一样用 RB
local K = { form = { "One", "Gamepad_DPad_Left" }, lock = { "Two", "Gamepad_DPad_Right" }, scan = { "J", "Gamepad_DPad_Up" },
            run = { "LeftShift", "Gamepad_RightShoulder", "Gamepad_LeftShoulder" }, jump = { "SpaceBar", "Gamepad_FaceButton_Bottom" }, slow = { "LeftShift", "Gamepad_LeftShoulder" } }
H.K = K
local KEYNAME = { LeftShift = { "Shift", "SHIFT" }, SpaceBar = { "空格", "SPACE" }, CapsLock = { "Caps", "CAPS" }, ThumbMouseButton = { "鼠标侧键 1", "MOUSE 4" }, ThumbMouseButton2 = { "鼠标侧键 2", "MOUSE 5" },
    One = "1", Two = "2", Three = "3", Four = "4", Five = "5", Six = "6", Seven = "7", Eight = "8", Nine = "9", Zero = "0",
    Gamepad_DPad_Up = "↑", Gamepad_DPad_Down = "↓", Gamepad_DPad_Left = "←", Gamepad_DPad_Right = "→", Gamepad_LeftShoulder = "LB", Gamepad_RightShoulder = "RB",
    Gamepad_FaceButton_Bottom = "A", Gamepad_FaceButton_Right = "B" }
local function keyName(k) local n = KEYNAME[k] or k; return type(n) == "table" and T(n[1], n[2]) or n end
local function onPad() local p = rawget(_G, "PAD"); return p ~= nil and p.using ~= nil and p.using() == true end      -- 手里拿的是不是手柄（基础包 1 秒问一次）
local function kl(name) return "[" .. keyName(K[name][onPad() and 2 or 1]) .. "]" end
-- 搜魂能换成哪些键：游戏里搜寻时空着的。TAKEN = 被占着的，按到了告诉玩家换一个
local SCAN_OK = { { "J", "G", "H", "K", "L", "Z", "X", "C", "V", "B", "N", "M", "Y", "U", "I", "O", "R", "T", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Zero", "CapsLock", "ThumbMouseButton", "ThumbMouseButton2" },
    { "Gamepad_DPad_Up", "Gamepad_DPad_Down", "Gamepad_FaceButton_Right" } }
local SCAN_TAKEN = { "One", "Two", "Q", "E", "F", "P", "SpaceBar", "LeftControl", "LeftShift", "LeftAlt", "Tab",
    "Gamepad_DPad_Left", "Gamepad_DPad_Right", "Gamepad_FaceButton_Bottom", "Gamepad_FaceButton_Left", "Gamepad_FaceButton_Top", "Gamepad_LeftShoulder", "Gamepad_RightShoulder", "Gamepad_LeftTrigger", "Gamepad_RightTrigger" }
local PREFS = { "hunt_scan", "hunt_scan_pad" }      -- 存 net/rules.txt，只管这台电脑
local function pref() local P_ = rawget(_G, "PREF"); return P_ and P_.get and P_.set and P_ or nil end
function H.loadKeys()      -- 用到时读一次
    if H.keysRead or not pref() then return end
    H.keysRead = true
    local two = { K.scan[1], K.scan[2] }
    for i, name in ipairs(PREFS) do
        local v = pref().get(name)
        for _, k in ipairs(SCAN_OK[i]) do if k == v then two[i] = k end end
    end
    K.scan = two      -- 换一张新表：G.keyDown 按表记着键
end
function H.scanKeys() H.loadKeys(); return keyName(K.scan[1]), keyName(K.scan[2]) end

-- 测试开关：mp.txt 同目录有 prophunt_test_on.txt 时才有：里面写 fast = 每个阶段都很短、crowd = 直接打混入人群、veil = 直接打隐身。发出去的包里没有
H.TEST_FILE = ctx.mpFile and (ctx.mpFile:gsub("mp%.txt$", "prophunt_test_on.txt")) or nil
function H.test()
    if H.testAt and now() - H.testAt < 5.0 and now() >= H.testAt then return H.testV end
    H.testAt, H.testV = now(), nil
    local ok, f = pcall(io.open, H.TEST_FILE or "", "r")
    if ok and f then H.testV = f:read("*a") or ""; f:close() end
    return H.testV
end
if d.mkSounds then H.SND = d.mkSounds({ G = G, P = P, T = T, out = out, H = H }) end      -- 声音试听页（测试开关里写了 sound 才有）
if d.mkLooks then H.LOOK = d.mkLooks({ G = G, P = P, R = R, T = T, out = out, H = H }) end      -- 淡影 / 扬沙试看页（写了 look 才有）

-- ---------------------------------------------------------------- 谁在
function H.active()
    local r = rule()
    return r.mode == "prophunt" and (r.st == "cd" or r.st == "fight" or r.st == "end")
end
local function part(pid) return rule().parts ~= nil and rule().parts[pid] ~= nil end
local function mine() return part(myPid()) and not (mp.watchOnly and mp.watchOnly(myPid())) end
local function present(pid)
    if pid == myPid() then return true end
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if tonumber(m.pid) == pid then return true end end
    return false
end
local function crew()      -- 上场、还在房间里、没弃权的人，按编号
    local t, run = {}, H.run
    for pid in pairs(rule().parts or {}) do if present(pid) and not (run and run.out[pid]) then t[#t + 1] = pid end end
    table.sort(t)
    return t
end
H.crew = crew

local function send(op, data)
    if not ctx.relSend then return false end
    local ep = rule().modeEpoch
    if type(ep) ~= "string" or not ep:match("^[A-Za-z0-9_]+$") then return false end
    H.n = (H.n or 0) + 1      -- 可靠通道会把内容一模一样的当重复丢掉：每条都带序号
    local s = "@duel:ph|1|" .. ep .. "|" .. tostring(rule().mid or 0) .. "|" .. op .. "|" .. H.n .. "," .. data
    if #s > 1024 then out("!! 躲猫猫：消息太长没发（%s，%d 字节）", op, #s); return false end
    ctx.relSend("chat", s)
    return true
end

-- ---------------------------------------------------------------- 一场的状态
local function newRun()
    local r = rule()
    P.clear()
    H.run = { kind = (H.test() or ""):match("crowd") or (H.test() or ""):match("veil") or H.cfg.kind, hideSec = R.HIDE_SEC, mid = r.mid, phase = "load", round = 0, rounds = 0, single = H.cfg.single, laps = H.cfg.laps, seekers = H.cfg.seekers, seekSec = H.cfg.seek, men = {}, broken = {}, out = {}, arrived = {}, serial = 0, seen = -1, seed = 0,
              at = now(), rings = {}, reveal = {}, host = isHost() }
    out("躲猫猫：新的一场")
end
local function me() local run = H.run; return run and run.men[myPid()] or nil end
H.me = me
local function hiders()
    local t = {}
    for pid, m in pairs(H.run.men) do if m.role == "h" and present(pid) and not H.run.out[pid] then t[#t + 1] = pid end end
    table.sort(t)
    return t
end
local function caughtAny() for _, m in pairs(H.run.men) do if R.caught(m) then return true end end; return false end      -- 这一局有没有人被抓过
local function seekersLeft() local n = 0; for pid, m in pairs(H.run.men) do if m.role == "s" and present(pid) and not H.run.out[pid] then n = n + 1 end end; return n end
local function crowd() return H.run ~= nil and H.run.kind == "crowd" end
local function veil() return H.run ~= nil and H.run.kind == "veil" end
-- 人群钟：这一局开始后的秒数，房主说了算（路人走到哪、铃什么时候响都按它）
function H.clock() local run = H.run; return run and run.ct0 and now() - run.ct0 or 0 end
P.time = function() return H.clock() end
local function gongs()
    local run = H.run
    if not crowd() or not d.W then return nil end
    if run.gongFor ~= run.seed then run.gongFor, run.gongs, run.gongN = run.seed, d.W.gongs(run.seed, run.hideSec, run.seekSec), nil end
    return run.gongs
end
local function left() local run = H.run; return run.till and math.max(0, run.till - now()) or 0 end
H.left = left

local function encode()
    local run, men = H.run, {}
    local ids = {}
    for pid in pairs(run.men) do ids[#ids + 1] = pid end
    table.sort(ids)
    for _, pid in ipairs(ids) do
        local m = run.men[pid]
        men[#men + 1] = string.format("%d:%s:%d:%d:%s:%d:%d:%d", pid, m.role, m.hits or 0, m.form or 1, m.lock and string.format("%d", math.floor(m.lock + 0.5)) or "-", m.score or 0, m.seekN or 0, m.got or 0)
    end
    local outs = {}
    for pid in pairs(run.out) do outs[#outs + 1] = tostring(pid) end
    return string.format("%d,%d,%d,%d,%d,%d,%d,%s,%s,%d,%d,%d,%d,%d|%s|%s|%s", run.serial, PHN[run.phase], run.round, run.rounds, math.floor(left() * 10 + 0.5), run.seed, run.seekSec, run.won or "-",
        run.kind, run.hideSec, math.floor(H.clock() * 100 + 0.5), run.laps, run.seekers, run.single and 1 or 0, table.concat(men, ";"), R.packSet(run.broken, R.fakes(run.kind)), table.concat(outs, "."))
end
local function sync(force)
    local run = H.run
    if not (run and isHost()) then return end
    if not force and now() - (run.sentAt or -1e9) < 1.0 then return end
    run.sentAt, run.serial = now(), run.serial + 1
    send("S", encode())
end
H.sync = sync

-- ---------------------------------------------------------------- 站哪
local function placeMe()
    local run, a, m = H.run, p1(), me()
    if not (a and m and H.loaded()) or run.placed == run.round then return end
    run.placed = run.round
    local x, y, yaw
    if m.role == "s" then
        local i = 0
        for _, pid in ipairs(crew()) do if run.men[pid] and run.men[pid].role == "s" then if pid == myPid() then break end; i = i + 1 end end
        x, y, yaw = H.START.X - i * 40, H.START.Y - i * 140, H.START.yaw
    else
        local list, i = hiders(), 0
        for k, pid in ipairs(list) do if pid == myPid() then i = k end end
        local an = i / math.max(1, #list) * 2 * math.pi
        x, y, yaw = P.C.x + 500 * math.cos(an), P.C.y + 500 * math.sin(an), math.deg(an)
    end
    local fx, fy = R.freeSpot(R.layout(run.seed, R.covers(run.kind)), x - P.C.x, y - P.C.y, 50.0)      -- 别站进物件里
    x, y = P.C.x + fx, P.C.y + fy
    local z = (P.ground(x, y) or P.C.z) + G.halfHeight(a) + 8.0
    pcall(function() a:K2_SetActorLocation({ X = x, Y = y, Z = z }, false, {}, true) end)
    if ctx.setYaw then pcall(ctx.setYaw, a, yaw) end
    if ctx.setControlRotation then pcall(ctx.setControlRotation, -10.0, yaw, 0.0) end
    run.stoodZ = nil
end

-- ---------------------------------------------------------------- 我现在该是什么样：free 平常 / prop 变成物件 / blind 蒙着眼等 / seek 搜寻
local pose = { hidden = false, black = false, still = false, ctx = nil }
H.pose = pose
function H.want()
    local run, m = H.run, me()
    if not (run and m and mine() and rule().st == "fight" and H.loaded()) or run.out[myPid()] then return "free" end
    if run.phase == "hide" then return m.role == "h" and "prop" or "blind" end
    if run.phase == "seek" then return m.role == "h" and "prop" or "seek" end
    return "free"
end
function H.poseStep(tn, want)
    want = want or H.want()
    local a = p1()
    if not a then return end
    local again = tn - (pose.at or -1e9) >= 1.0 or tn < (pose.at or 0)      -- 游戏自己可能又显示出来 / 恢复画面：1 秒核对一次
    if again then pose.at = tn end
    local hide = want == "prop" and not veil()      -- 隐身的人自己照常看得见自己
    if hide ~= pose.hidden or hide and again then
        G.setHidden(a, hide)
        if hide ~= pose.hidden then out("躲猫猫：%s", hide and (crowd() and "我扮成路人" or "我变成物件") or "我变回自己") end
        pose.hidden = hide
    end
    local black = want == "blind"
    if black ~= pose.black then pose.black = black; G.blackout(black, 0.3)
    elseif black and again then G.blackout(true, 0.1, 1.0) end      -- 刚读完档时游戏自己的淡入会把黑屏顶掉（12-25 双开第一局没黑）
    if black ~= pose.still then pose.still = black; G.moveLock(black) end
    local strip = want == "prop" or black or want == "seek" and tn < (H.run.lockTill or 0)
    if strip and not pose.ctx then
        local list, why = G.uiCtxStrip(G.combatCtx())
        if list and #list > 0 then pose.ctx, pose.stripAt = list, nil
        else pose.stripAt = pose.stripAt or tn end
        if pose.stripAt and tn - pose.stripAt > 6.0 and not pose.stripBad then      -- 刚读完档那一两秒还没挂上，一直没挂上才是真问题
            pose.stripBad = true; out("!! 躲猫猫：出招键摘不掉：%s", tostring(why)) end
        if want ~= "seek" and pose.cut ~= H.run.round and mp.cancelAllMoves then pose.cut = H.run.round; pcall(mp.cancelAllMoves, "躲猫猫") end      -- 一局一次
    elseif not strip and pose.ctx then
        local ok, why = G.uiCtxRestore(pose.ctx)
        if not ok then out("!! 躲猫猫：出招键没全挂回去：%s", tostring(why)) end
        pose.ctx = nil
    end
    -- 搜寻时喝药用不上：摘掉那组，手柄 ↑ ↓、键盘 R / T 才能拿来搜魂
    if want == "seek" and not pose.med and again then
        local path
        for _, p in ipairs(G.combatCtx()) do if p:find("Meidicne", 1, true) then path = p end end      -- 资产名本来就拼错
        local list = path and G.uiCtxStrip({ path })
        if list and #list > 0 then pose.med = list end
    elseif want ~= "seek" and pose.med then G.uiCtxRestore(pose.med); pose.med = nil end
    if want ~= "prop" and pose.walk then G.walkSpeed(a, pose.walk); pose.walk = nil end
end

-- ---------------------------------------------------------------- 阶段
local function role() local m = me(); return m and m.role or nil end
local function enter(phase, why)      -- 每台都走这里
    local run = H.run
    run.phase = phase
    out("躲猫猫：第 %d / %d 局 → %s（%s）", run.round, run.rounds, phase, tostring(why))
    if phase == "hide" then
        run.broken, run.rings, run.reveal, run.lockTill, run.hint, run.scanAt, run.lastAt = {}, {}, {}, nil, nil, nil, nil
        run.stam, run.changes, run.lock, run.swing, run.atk0, run.solid, run.glow = R.STAM, R.CHANGES, nil, nil, nil, {}, {}
        run.form = R.firstForm(run.seed, myPid(), run.kind)
        for pid, m in pairs(run.men) do m.hits, m.lock, m.form, m.imm = 0, nil, R.firstForm(run.seed, pid, run.kind), nil end
        if mine() and role() then
            if role() == "h" then say(T("你来躲", "YOU HIDE"), crowd() and T("混入人群，举止如常", "Blend in, act like the others") or veil() and T("静止时完全隐身", "Stand still to vanish") or T("找个位置藏好", "Find a good spot"), 4.0)
            else say(T("你来搜", "YOU SEEK"), T("躲藏结束后开始搜寻", "The hunt starts when hiding ends"), 4.0) end
        end
    elseif phase == "seek" then
        if mine() and role() == "s" then say(T("开始搜寻", "THE HUNT IS ON"), "", 2.5) elseif mine() and role() then say(T("搜寻开始", "THEY ARE COMING"), "", 2.5) end
    elseif phase == "res" or phase == "over" then
        run.lockTill = nil
    end
end
local function go(phase, sec, why)      -- 房主换阶段
    H.run.till = now() + sec
    enter(phase, why)
    sync(true)
end
local function fast(sec, short) return (H.test() or ""):find("fast", 1, true) and short or sec end
function H.sideOf(pid)      -- 房主指定的边；编号换了人就不算
    local o = H.cfg.sides[pid]
    return o and o.nm == nameOf(pid) and o.r or nil
end
local function roundsLeft()      -- 还在的人各当满几次，还要打几局
    local run, men = H.run, {}
    if run.single then return 0 end
    for _, pid in ipairs(crew()) do men[pid] = run.men[pid] end
    return R.roundsLeft(men, run.laps, run.seekers)
end
local function nextRound()
    local run = H.run
    local men, base = {}, nil
    for _, pid in ipairs(crew()) do
        local o = run.men[pid]
        if o then base = math.min(base or 99, o.seekN or 0) end
    end
    for _, pid in ipairs(crew()) do
        if run.arrived[pid] or pid == myPid() then
            local o = run.men[pid] or { seekN = base }      -- 中途来的：前几轮不补
            men[pid] = { role = "h", score = o.score or 0, seekN = o.seekN or 0, hits = 0 }
        end
    end
    if run.laps < 1 then local n = 0; for _ in pairs(men) do n = n + 1 end; run.laps = R.laps(n) end
    run.men, run.won = men, nil
    run.round = run.round + 1
    run.seed = math.floor(now() * 1000) % 1000000 + run.round * 7 + 1
    local sides = {}
    for pid in pairs(men) do sides[pid] = H.sideOf(pid) end
    for pid in pairs(run.single and R.split(men, sides, run.seed, run.seekers) or R.pickSeekers(men, run.seed, run.seekers)) do men[pid].role, men[pid].seekN = "s", men[pid].seekN + 1 end
    run.rounds = run.round + roundsLeft()
    run.ct0, run.hideSec = now(), fast(R.HIDE_SEC, 15)
    go("hide", run.hideSec, "新一局")
end
local function endRound(won)
    local run = H.run
    if won == "h" then for _, pid in ipairs(hiders()) do run.men[pid].score = run.men[pid].score + R.P_SURVIVE end end
    run.won, run.rounds = won, run.round + roundsLeft()      -- 有人退出就跟着变
    go(run.single and "over" or "res", run.single and R.OVER_SEC or R.RES_SEC, won == "h" and "有人没被抓到" or "全抓到了")
end
local function hostStep(tn)
    local run = H.run
    if run.phase == "load" then
        local all, n = true, 0
        for _, pid in ipairs(crew()) do if run.arrived[pid] then n = n + 1 else all = false end end
        if n >= 2 and (all or tn - run.at >= H.LOAD_MAX) then nextRound()
        elseif #crew() < 2 and tn - run.at >= 5.0 or tn - run.at >= H.LOAD_MAX + 30 then go("over", 3.0, "人不够") end
        return
    end
    local t = left()
    if (run.phase == "hide" or run.phase == "seek") then
        if #hiders() == 0 then endRound("s"); return end
        if seekersLeft() == 0 then endRound("h"); return end
    end
    if run.phase == "hide" then
        if t <= 0 then run.scored = 0; go("seek", run.seekSec, "躲藏结束") end
    elseif run.phase == "seek" then
        local k = math.floor((run.seekSec - t) / R.P_LIVE_SEC)
        if k > (run.scored or 0) then
            for _, pid in ipairs(hiders()) do run.men[pid].score = run.men[pid].score + R.P_LIVE * (k - (run.scored or 0)) end
            run.scored = k
            sync(true)
        end
        if t <= 0 then endRound("h") end
    elseif run.phase == "res" then
        if t <= 0 then if roundsLeft() > 0 then nextRound() else go("over", R.OVER_SEC, "打完了") end end
    elseif run.phase == "over" and t <= 0 and not run.done then
        run.done = true
        if mp.finishMatch then mp.finishMatch("躲猫猫打完") end
    end
end

-- ---------------------------------------------------------------- 砍中
function H.tire(tn)      -- 我扣 1 体力；扣空返回 true（并且一阵子不能出招）
    local run = H.run
    run.stam = math.max(0, (run.stam or R.STAM) - 1)
    if run.stam >= 1 then return false end
    run.stam, run.lockTill = 1, tn + R.EMPTY_LOCK
    say(T("体力耗尽", "OUT OF STAMINA"), string.format(T("%d 秒内无法出招", "No attacks for %d s"), R.EMPTY_LOCK), 3.0)
    return true
end
local function onHit(kind, from, key)      -- 每台都走：b 砍碎假的 / r 砍中一次，扬沙 / c 抓到
    local run, tn = H.run, now()
    local t, id = key:match("^([dp])(%d+)$")
    id = tonumber(id)
    if not id then return end
    if kind == "b" then
        run.broken[id] = true
        P.smash(id)
        run.wrongAt = tn
        if from ~= myPid() then say(string.format(T("%s 砍错了", "%s MISSED"), nameOf(from)), string.format(T("搜寻时间 -%d 秒", "Seeking time -%d s"), R.WRONG_SEC), 1.5) end
        if from == myPid() and role() == "s" then
            if not H.tire(tn) then say(crowd() and T("误伤路人", "WRONG PERSON") or T("砍错了", "WRONG ONE"), string.format(T("体力 %d / %d · 搜寻时间 -%d 秒", "Stamina %d / %d · Seeking time -%d s"), math.floor(run.stam), R.STAM, R.WRONG_SEC), 1.5) end
        end
        return
    end
    local m = run.men[id]
    if t ~= "p" or not m then return end
    local h = P.hid[id]
    if h and h.x then
        if kind == "r" then
            local a = from == myPid() and p1() or nil
            local l = a and locOf(a) or mp.peerAim and mp.peerAim(from) or nil
            P.sand(h, l and l.X, l and l.Y, role() == "s")
        else P.dust(h.x, h.y, h.z + 40.0, 0.8) end
        local d = H.inEar(h); if d then P.ring(h.x, h.y, h.z, d) end end
    if kind == "r" then
        m.hits = math.max(m.hits or 0, 1)
        run.reveal[id] = tn + R.REVEAL_SEC
        if veil() then run.solid[id] = tn + R.VEIL_SHOW end      -- 现形：替身放出来（hidePeer）
        if id == myPid() then say(T("被砍中，快跑", "HIT! RUN"), string.format(T("%d 秒内不会再被砍中", "You cannot be hit again for %d s"), R.IMMUNE_SEC), 3.0)
        elseif from == myPid() then say(T("砍中 ", "HIT ") .. nameOf(id), string.format(T("%d 秒后再砍中即可抓获", "Hit again after %d s to catch"), R.IMMUNE_SEC), 2.5) end
    elseif kind == "c" then
        m.role, m.hits, run.reveal[id] = "s", R.HITS, nil
        P.dropHider(id)
        if id == myPid() then run.lockTill, run.stam, run.atk0, run.swing = tn + R.CAUGHT_LOCK, R.STAM, nil, nil end
        if #hiders() == 0 then return end      -- 最后一个被抓：马上出结果，不再叠一行（12-25 双开：和“落败”压在一起，还叫人去抓人）
        if id == myPid() then
            say(T("你被抓了", "CAUGHT"), run.single and T("转为搜寻者，抓获一人即可获胜", "Seek now: catch someone to win") or T("转为搜寻者", "You are a seeker now"), 4.0)
        else say(string.format(T("%s 抓到 %s", "%s CAUGHT %s"), nameOf(from), nameOf(id)), string.format(T("剩余 %d 人", "%d left"), #hiders()), 3.0) end
    end
end
local function resolve(from, key)      -- 房主裁定
    local run, tn = H.run, now()
    local m = run.men[from]
    if run.phase ~= "seek" or not m or m.role ~= "s" then return false end
    local t, id = tostring(key):match("^([dp])(%d+)$")
    id = tonumber(id)
    local kind
    if t == "d" then
        local o = not crowd() and P.list[id]
        if run.broken[id] or o and o.cover or id < 1 or id > R.fakes(run.kind) then return false end
        kind = "b"
    elseif t == "p" then
        local x = run.men[id]
        if not x or x.role ~= "h" or tn < (x.imm or 0) then return false end
        x.imm = tn + R.IMMUNE_SEC
        if (x.hits or 0) + 1 >= R.HITS then
            kind = "c"
            m.score, m.got = m.score + R.P_CATCH, (m.got or 0) + 1      -- got：这一局亲手抓到几个
            if #hiders() == 1 and caughtAny() then x.score = x.score + R.P_LAST end      -- 开场就一个人躲的不给
        else kind = "r" end
    else return false end
    if kind == "b" then run.till = run.till - R.WRONG_SEC end      -- 砍错：搜寻时间变少，等体力也补不回来
    out("躲猫猫：%s 砍 %s → %s", nameOf(from), key, kind)
    send("H", kind .. "," .. from .. "," .. key)
    onHit(kind, from, key)
    sync(true)
    return true
end
H.resolve = resolve
local function claim(key)
    if isHost() then resolve(myPid(), key) else send("C", key) end
end
function H.swingStep(tn)      -- 我是搜寻者：出了一招 → 这招的前半秒里看身前有没有东西
    local run = H.run
    if not ctx.myAtkInfo then return end
    local id = ctx.myAtkInfo() or 0
    if run.atk0 == nil then run.atk0 = id end
    if id ~= run.atk0 then run.atk0 = id; run.swing = tn + R.SWING end
    if not run.swing or tn < (run.lockTill or 0) then return end
    if tn > run.swing then
        run.swing = nil
        if veil() then H.tire(tn) end      -- 隐身：挥空也扣体力，不然闭着眼到处砍就行；连着出的一串只算一次
        return
    end
    local a = p1()
    local l = a and locOf(a)
    if not l then return end
    local hit = R.strike({ x = l.X, y = l.Y, z = l.Z - G.halfHeight(a), yaw = G.yawOf(a) or 0 }, P.targets(myPid()))
    if not hit then return end
    if G.traceHit(a, { X = l.X, Y = l.Y, Z = l.Z }, { X = hit.x, Y = hit.y, Z = hit.z + 40.0 }, { a }) then return end      -- 隔着墙
    run.swing = nil
    claim(hit.key)
end

-- ---------------------------------------------------------------- 躲的人
local function sayForm()
    local k = crowd() and R.LOOKS[H.run.form] or R.KINDS[H.run.form]
    say(T(k.name[1], k.name[2]), H.run.phase == "seek" and string.format(T("还可更换 %d 次", "%d changes left"), H.run.changes) or "", 1.5)
end
local function sendForm()
    local run, m = H.run, me()
    m.form, m.lock = run.form, run.lock
    send("F", run.form .. "," .. (run.lock and string.format("%d", math.floor(run.lock + 0.5)) or "-"))
end
function H.changeForm()
    local run = H.run
    if H.want() ~= "prop" or veil() then return false end
    if run.phase == "seek" then
        if (run.changes or 0) <= 0 then say(T("更换次数已用完", "NO CHANGES LEFT"), "", 1.5); return false end
        run.changes = run.changes - 1
    end
    run.form = run.form % R.forms(run.kind) + 1
    local h = P.hid[myPid()]
    if run.phase == "seek" and h and h.x then P.dust(h.x, h.y, h.z + 30.0, 0.8) end
    sendForm()
    sayForm()
    return true
end
function H.gesture()      -- 做个小动作（站着才行），轮着来
    local run = H.run
    if H.want() ~= "prop" or not crowd() then return false end
    local i = (run.gestI or 0) % #R.GESTURES + 1
    if not P.gesture(myPid(), i) then return false end
    run.gestI = i
    send("G", tostring(i))
    return true
end
function H.toggleLock()
    local run = H.run
    if H.want() ~= "prop" then return false end
    local a = p1()
    if run.lock then run.lock = nil else run.lock = (a and G.yawOf(a) or 0) % 360 end
    sendForm()
    say(run.lock and T("朝向已锁定", "FACING LOCKED") or T("朝向已解锁", "FACING UNLOCKED"), "", 1.2)
    return true
end

-- ---------------------------------------------------------------- 怎么被发现
function H.ear()      -- 我在哪听：观战时是镜头那里
    local v = not mine() and mp.specViewLoc and mp.specViewLoc() or nil
    if v then return v end
    local a = p1()
    return a and locOf(a) or nil
end
function H.heardScan(from)      -- 搜魂的声音：谁都听得到，离搜的人越近越响；自己搜的按原样
    local o = from ~= myPid() and mp.peerAim and mp.peerAim(from) or nil
    local l = H.ear()
    if not l then return end
    local dist = o and o.X and math.sqrt((o.X - l.X) ^ 2 + (o.Y - l.Y) ^ 2) or math.huge
    P.sound("scan", l.X, l.Y, l.Z, R.loud(dist))
    if veil() then      -- 隐身：扫到的人露出淡影
        local c = o and o.X and { x = o.X, y = o.Y } or from == myPid() and { x = l.X, y = l.Y } or nil
        for _, pid in ipairs(hiders()) do
            local h = P.hid[pid]
            if c and h and h.x and (h.x - c.x) ^ 2 + (h.y - c.y) ^ 2 <= R.SCAN_R ^ 2 then H.run.glow[pid] = now() + R.VEIL_GLOW end
        end
    end
    if role() == "h" and mine() then
        local near = dist <= R.SCAN_R
        say(near and T("搜魂：你在范围内", "SCANNED: IN RANGE") or T("有人搜魂", "SOMEONE IS SCANNING"), near and "" or T("你不在范围内", "You are out of range"), 2.0)
    end
end
function H.scan(tn)      -- 搜魂：只说附近有没有人；大家都听得到
    local run, a = H.run, p1()
    if H.want() ~= "seek" or not a or tn < (run.scanAt or -1e9) + R.SCAN_CD then return false end
    run.scanAt = tn
    send("Q", "1")
    H.heardScan(myPid())
    local l, near = locOf(a), false
    for _, pid in ipairs(hiders()) do
        local h = P.hid[pid]
        if l and h and h.x and (h.x - l.X) ^ 2 + (h.y - l.Y) ^ 2 <= R.SCAN_R ^ 2 then near = true end
    end
    run.hint = { zh = near and "15 米内有人" or "15 米内无人", en = near and "SOMEONE WITHIN 15 m" or "NO ONE WITHIN 15 m", till = tn + 4.0, good = near }
    return true
end
function H.inEar(h)      -- 离我够近就返回离多远，不然 nil
    local a = p1()
    local l = a and locOf(a)
    local d = l and h.x and math.sqrt((h.x - l.X) ^ 2 + (h.y - l.Y) ^ 2)
    return d and d <= R.EAR and d or nil
end
function H.noise(h)      -- 躲的人发出响声：只在 15 米内的搜寻者自己那台放，越近越响（12-25 用户）
    local d = h and role() == "s" and mine() and H.inEar(h)
    if d then P.ring(h.x, h.y, h.z, d) end
end
function H.seekerNear()      -- 我躲着时：有没有搜寻者听得到我
    for pid, m in pairs(H.run.men) do
        local o = m.role == "s" and present(pid) and mp.peerAim and mp.peerAim(pid)
        if o and o.X and H.inEar({ x = o.X, y = o.Y }) then return true end
    end
    return false
end
function H.bellStep(tn)      -- 铃：每台按种子和剩余时间自己算，不用发消息
    local run = H.run
    if not run.bells or run.bellsFor ~= run.seekSec then run.bells, run.bellsFor = R.bells(run.seekSec), run.seekSec end
    local e = run.seekSec - left()
    run.bellIn = nil
    for _, pid in ipairs(hiders()) do
        local shift, i = R.bellShift(run.seed, pid), (run.rings[pid] or 0) + 1
        while run.bells[i] and e >= run.bells[i] + shift do
            if e - run.bells[i] - shift < 2.0 + (tn - (run.wrongAt or -1e9) < 2.0 and R.WRONG_SEC or 0) then      -- 太晚的（刚进来 / 卡住了）不补；砍错扣时间跳过去的要补
                local h = P.hid[pid]
                H.noise(h)      -- 只响、不喷烟（12-25 用户：有烟一眼就看到了）
                if pid == myPid() and H.seekerNear() then say(T("你被听见了", "YOU WERE HEARD"), "", 1.5) end
            end
            run.rings[pid] = i
            i = i + 1
        end
        if pid == myPid() and run.bells[i] then run.bellIn = run.bells[i] + shift - e end
    end
end
function H.gongStep(tn)      -- 混入人群：铃响，路人都停下；谁还在动谁可疑
    local run, list, t = H.run, gongs(), H.clock()
    if not list then return end
    local i = 0
    for k, at in ipairs(list) do if t >= at then i = k end end
    if i > 0 and i ~= run.gongN then
        run.gongN = i
        if t - list[i] < 1.5 then
            local l = H.ear()
            if l then P.sound("halt", l.X, l.Y, l.Z) end
            out("躲猫猫：第 %d 声铃", i)
        end
    end
    run.gongTill = i > 0 and t < list[i] + R.GONG_LEN and list[i] + R.GONG_LEN or nil
end
function H.stillStep(tn)      -- 混入人群：路人不会一直站着，躲的人原地待久了会响
    local run = H.run
    run.stillIn = nil
    for _, pid in ipairs(hiders()) do
        local h = P.hid[pid]
        if h and h.x then
            if not h.sx or (h.x - h.sx) ^ 2 + (h.y - h.sy) ^ 2 > R.STILL_R ^ 2 then h.sx, h.sy, h.sAt = h.x, h.y, tn + R.STILL_SEC end
            if run.gongTill then h.sAt = math.max(h.sAt, tn + R.STILL_AGAIN) end      -- 铃响要求站住，这时不催
            if tn >= h.sAt then
                h.sAt = tn + R.STILL_AGAIN
                H.noise(h)
                if pid == myPid() then      -- 自己听不到这声铃：写明响了、有没有人听见（12-25 用户：“露馅”看不出效果）
                    local near = H.seekerNear()
                    say(near and T("铃响，被听见了", "YOUR BELL WAS HEARD") or T("身上铃响", "YOUR BELL RANG"), near and string.format(T("搜寻者在 %d 米内，快走", "A seeker is within %d m, move"), R.EAR / 100) or T("附近无搜寻者", "No seeker nearby"), 2.0)
                end
            end
            if pid == myPid() and not run.gongTill then run.stillIn = h.sAt - tn end
        end
    end
end
-- 隐身露了多少：0 看不见 / 1 近处看得见 / 2 全场看得见。停下后再留一小会儿，不会一闪一闪
function H.veilLevel(pid, h, v, tn)
    local run, lv = H.run, R.veilLevel(v)
    if tn < (run.glow[pid] or 0) then lv = 2 end
    if lv >= (h.lv or 0) then h.lv, h.lvTill = lv, tn + R.VEIL_KEEP
    elseif tn >= (h.lvTill or 0) then h.lv, h.lvTill = lv, tn + R.VEIL_KEEP end
    return h.lv
end
function H.veilShow(pid, h, v, tn)      -- 我这台把他的淡影画多浓（几倍，0 = 看不见）
    local lv, run = H.veilLevel(pid, h, v, tn), H.run
    if not (mine() and me() and me().role == "s") then return R.VEIL_X.friend end      -- 一起躲的人、观众：一直看得见
    if lv < 1 then return 0 end
    if tn < (run.glow[pid] or 0) then return R.VEIL_X.scan end
    local a = p1()
    local l = a and locOf(a)
    return l and R.veilX(lv, math.sqrt((h.x - l.X) ^ 2 + (h.y - l.Y) ^ 2)) or 0
end
function H.lastStep(tn)      -- 只剩一个人：每 10 秒告诉搜寻者大致方向
    local run, list = H.run, hiders()
    if #list ~= 1 or run.men[list[1]] == nil then run.lastAt = nil; return end
    local duo = seekersLeft() <= 1 or not caughtAny()      -- 开场就一个人躲（两人局，或搜的人设多了）也只在最后 1 分钟
    if duo and left() > R.DUO_SEC then run.lastAt = nil; return end
    if not run.lastAt then run.lastAt = tn; if list[1] == myPid() then say(duo and T("最后 1 分钟", "LAST MINUTE") or T("只剩你了", "YOU ARE THE LAST ONE"), T("搜寻者会得知你的方向", "Seekers get your direction"), 4.0) end; return end
    if tn - run.lastAt < R.LAST_SEC then return end
    run.lastAt = tn
    if role() ~= "s" then return end
    local a, h = p1(), P.hid[list[1]]
    local l = a and locOf(a)
    if not (l and h and h.x) then return end
    local yaw = 0
    pcall(function() yaw = G.getP1PC():GetControlRotation().Yaw end)
    local s = R.SIDES[R.side(l.X, l.Y, yaw, h.x, h.y)]
    run.hint = { zh = "最后一人在" .. s[1], en = "LAST ONE: " .. s[2], till = tn + 4.0, good = true }
end

-- ---------------------------------------------------------------- 收消息
local function onState(from, data)
    if from ~= hostPid() or isHost() then return end
    local run = H.run
    local head, men, broken, outs = data:match("^([^|]*)|([^|]*)|(%x*)|([%d%.]*)$")
    if not head then return end
    local v = {}
    for x in head:gmatch("[^,]+") do v[#v + 1] = x end
    local serial, phase = tonumber(v[1]), PH[tonumber(v[2]) or 0]
    if not serial or not phase or serial <= run.seen then return end
    run.seen = serial
    local round, seed = tonumber(v[3]) or 0, tonumber(v[6]) or 0
    local kind, ct = R.kindOf(v[9]), (tonumber(v[11]) or 0) / 100
    if kind ~= run.kind then run.kind, run.laid = kind, nil end
    run.hideSec = tonumber(v[10]) or run.hideSec
    local off = now() - ct
    if not run.ct0 or round ~= run.round or math.abs(off - run.ct0) > 1.0 then run.ct0 = off
    elseif off < run.ct0 then run.ct0 = off      -- 来得最快的那包最准（晚到的只会让钟偏慢）
    else run.ct0 = run.ct0 + (off - run.ct0) * 0.02 end
    run.rounds, run.seekSec, run.won = tonumber(v[4]) or run.rounds, tonumber(v[7]) or run.seekSec, v[8] ~= "-" and v[8] or nil
    run.laps, run.seekers = tonumber(v[12]) or run.laps, tonumber(v[13]) or run.seekers      -- 接任房主要用
    if v[14] then run.single = v[14] == "1" end
    run.till = now() + (tonumber(v[5]) or 0) / 10
    local fresh = round ~= run.round or seed ~= run.seed
    local list = {}
    for pid, r, hits, form, lock, score, sn, got in men:gmatch("(%d+):(%a):(%d+):(%d+):([%d%-]+):(%d+):(%d+):(%d+)") do
        pid = tonumber(pid)
        local o = run.men[pid] or {}
        list[pid] = { role = r, hits = tonumber(hits), form = tonumber(form), lock = tonumber(lock), score = tonumber(score), seekN = tonumber(sn), got = tonumber(got) }
        if pid == myPid() and not fresh then list[pid].form, list[pid].lock = o.form or list[pid].form, o.lock end      -- 我变成什么由我说了算
    end
    run.men = list
    run.out = {}
    for x in outs:gmatch("%d+") do run.out[tonumber(x)] = true end
    if fresh then run.round, run.seed = round, seed end
    if fresh and (phase == "hide" or phase == "seek") then      -- 新的一局（中间那包丢了就直接从搜寻开始）
        enter("hide", "房主")
        if phase ~= "hide" then enter(phase, "房主") end
    elseif phase ~= run.phase then enter(phase, "房主") end
    for id in pairs(R.unpackSet(broken)) do if not run.broken[id] then run.broken[id] = true; P.smash(id, true) end end
end
function H.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local from, pay = body:match("^@duel@(%d+):(ph|.*)$")
    if not pay then return false end
    local ep, mid, op, _, data = pay:match("^ph|1|([%w_]+)|(%d+)|(%a)|(%d+),(.*)$")
    from = tonumber(from)
    if not ep or #pay > 1000 or ep ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or from == myPid() or not H.active() or not part(from) then return true end
    if not H.run or H.run.mid ~= rule().mid then newRun() end
    local run = H.run
    if op == "S" then onState(from, data)
    elseif op == "A" then run.arrived[from] = true
    elseif op == "F" then
        local form, lock = data:match("^(%d+),([%d%-]+)$")
        local m = run.men[from]
        form = tonumber(form)
        if m and form and form >= 1 and form <= R.forms(run.kind) then
            local h = P.hid[from]
            if form ~= m.form and run.phase == "seek" and h and h.x then P.dust(h.x, h.y, h.z + 30.0, 0.8) end
            m.form, m.lock = form, tonumber(lock)
        end
    elseif op == "Q" then if run.phase == "seek" and run.men[from] and run.men[from].role == "s" then H.heardScan(from) end
    elseif op == "G" then P.gesture(from, tonumber(data) or 0)
    elseif op == "C" then if isHost() then resolve(from, data) end
    elseif op == "H" and from == hostPid() then
        local kind, who, key = data:match("^(%a),(%d+),(%w+)$")
        if kind then onHit(kind, tonumber(who), key) end
    elseif op == "O" then run.out[from] = true; P.dropHider(from); if isHost() then sync(true) end end
    return true
end

-- ---------------------------------------------------------------- 存档：进 / 出（同登楼）
function H.loaded() local S = ROY.SAVE; return H.inSave == true and not H.stale and S ~= nil and S.trial ~= nil and S.trial.hunt == true and S.state == "royale" and not S.busy end
function H.tick()      -- 1 秒一次，不管在不在对局里
    if H.LOOK then H.LOOK.step(now()) end
    H.homeStep()
    local S = ROY.SAVE
    if not S then return end
    local st = rule().st
    if H.active() and (st == "cd" or st == "fight") then
        H.idleAt = nil
        if H.stale and S.trial and S.trial.hunt and S.inRoyale() then      -- 退出后马上又开，人还在上一场的临时存档里：先切回去，再重新进
            if not S.busy then H.stale, H.inSave = nil, false; S.leave("躲猫猫重新进场") end
            return
        end
        H.stale = nil
        if H.enterMid ~= rule().mid then H.enterMid, H.enterN, H.enterAt, H.gaveUp, H.inSave = rule().mid, 0, now(), nil, false end
        if mine() and rule().my ~= 2 and not S.inRoyale() and not S.busy and not S.post and not S.lwait and not H.inSave and not (mp.traveling and mp.traveling()) then
            local no, noSub
            if S.blocked then no, noSub = S.blocked() end      -- 六十六天存档：再试也切不进去（§561）
            if no or H.enterN >= H.ENTER_TRIES and now() - (H.enterAt or 0) >= H.ENTER_SEC then
                if not H.gaveUp and st == "fight" then
                    H.gaveUp = true
                    if no then out("躲猫猫：六十六天存档，不切换，这场不打了")
                    else out("!! 躲猫猫：试了 %d 次都没切到临时存档，这场不打了", H.enterN) end
                    say(no or T("无法切换至临时存档，已退出本场", "COULD NOT SWITCH TO THE TEMPORARY SAVE"), noSub or T("进度未受影响", "Your progress is untouched"), 6.0)
                    if mp.setSelfOut then mp.setSelfOut("切不了存档") end
                    H.onSurrender()
                end
                return
            end
            H.enterN = H.enterN + 1
            local pos = { level = H.START.level, X = H.START.X, Y = H.START.Y, Z = H.START.Z, yaw = H.START.yaw }
            local ok, msg = S.enter("躲猫猫", true, { slot = H.SLOT, level = pos.level, pos = pos, name = T("躲猫猫", "HIDE AND SEEK"), hunt = true,
                onLoaded = function() H.inSave = true; out("躲猫猫：到场地了") end })
            if not ok then out("躲猫猫：还没切成存档（第 %d 次）：%s", H.enterN, tostring(msg)) end
        end
        return
    end
    if S.trial and S.trial.hunt and S.inRoyale() and not S.busy then      -- 不在对局里，人还在临时存档：切回自己的（退房、取消、打完都走这条）
        H.idleAt = H.idleAt or now()
        local wait = now() - H.idleAt
        local ui = ROY.uiBusy and ROY.uiBusy()
        if wait >= H.LEAVE_SEC and (not ui or wait >= 60) then
            H.idleAt, H.inSave, H.stale = nil, false, nil
            S.leave("躲猫猫结束")
        end
    else H.idleAt = nil end
end

-- ---------------------------------------------------------------- 每拍
local function pressed(name, tn)      -- 刚按下那一下
    local down = G.keyDown(K[name])
    local was = H.keyWas and H.keyWas[name]
    H.keyWas = H.keyWas or {}
    H.keyWas[name] = down
    return down and not was
end
-- 改搜魂键：收起面板，8 秒内按下的第一个键就是新的；按键盘改键盘的，按手柄改手柄的
local function capEnd(a, b) H.cap = nil; H.keyWas = nil; H.keyHold = true; say(a, b or "", 2.0) end
function H.capStep()
    local c = H.cap
    if now() >= c.till then return capEnd(T("搜魂键未更改", "SCAN KEY UNCHANGED")) end
    if H.panelOpen and H.panelOpen() then H.cap = nil; return end
    if G.menuOpen and G.menuOpen() then return end
    local function fresh(k)      -- 先松开过、再按下才算
        c.t[k] = c.t[k] or { k }
        local d, was = G.keyDown(c.t[k]) == true, c.was[k]
        c.was[k] = d
        return d and was == false
    end
    local hit, taken
    for i, l in ipairs(SCAN_OK) do for _, k in ipairs(l) do if fresh(k) then hit = hit or { i, k } end end end
    for _, k in ipairs(SCAN_TAKEN) do if fresh(k) then taken = taken or k end end
    if hit then
        local two = { K.scan[1], K.scan[2] }
        two[hit[1]] = hit[2]
        K.scan = two
        if pref() then pref().set(PREFS[hit[1]], hit[2]) end
        out("躲猫猫：搜魂键（%s）→ %s", hit[1] == 1 and "键鼠" or "手柄", hit[2])
        capEnd((hit[1] == 1 and T("搜魂键：", "SCAN KEY: ") or T("手柄搜魂键：", "GAMEPAD SCAN KEY: ")) .. keyName(hit[2]))
    elseif taken then say(T("此键已被占用", "THAT KEY IS TAKEN"), T("请按其他键", "Press another one"), 3.0) end
end
function H.rebind()
    local start = ctx.loop or mp.loop
    if H.cap or not start then return false end
    H.loadKeys()
    if H.hideUi then H.hideUi("改搜魂键") end
    local c = { till = now() + 8.0, was = {}, t = {} }
    H.cap = c
    say(T("请按下新的搜魂键", "PRESS THE NEW SCAN KEY"), T("键鼠、手柄均可", "Keyboard, mouse or gamepad"), 8.0)
    start("躲猫猫·改键", function() return H.cap == c end, function() if H.cap == c then H.capStep() end end,
        { travel = "skip", err = function(e) H.cap = nil; out("!! 躲猫猫（改键）：%s", tostring(e)) end })
    return true
end
function H.keysStep(tn, want)
    -- 面板 / 手柄轮盘开着、正在改键：都不收。关掉那一刻还按着的键（轮盘的 ←、A）要松开了才算
    if G.menuOpen and G.menuOpen() or H.panelOpen and H.panelOpen() or H.cap then H.keyHold = true; return end
    if H.keyHold then H.keyHold = nil; H.keyWas = {}; for name in pairs(K) do H.keyWas[name] = true end end
    H.loadKeys()
    if want == "prop" then
        if pressed("form") then H.changeForm() end
        local a = p1()
        if crowd() then      -- 步子压到和路人一样，按住跑才快
            if pressed("lock") then H.gesture() end
            if a and not pose.walk then pose.walk = G.walkSpeed(a) end
            pose.cap = G.keyDown(K.run) and R.CROWD_RUN or R.CROWD_V
            return
        end
        if not veil() and pressed("lock") then H.toggleLock() end
        if pressed("jump") and a then G.jump(a) end
        local slow = G.keyDown(K.slow)
        pose.slow = slow == true      -- 压速度在 H.frame 里每帧做
        if a and slow and not pose.walk then pose.walk = G.walkSpeed(a)
        elseif a and slow then
        elseif a and pose.walk then G.walkSpeed(a, pose.walk); pose.walk = nil end
    elseif want == "seek" then
        if pressed("scan") then H.scan(tn) end
    end
end
function H.keepIn(tn)      -- 掉到地图下面 / 跑太远：放回场上
    local run, a = H.run, p1()
    local l = a and locOf(a)
    if not l then return end
    local falling = false
    pcall(function() falling = a.CharacterMovement:IsFalling() end)
    if not falling or not run.stoodZ or l.Z > run.stoodZ then run.stoodZ = l.Z end
    local dx, dy = l.X - P.C.x, l.Y - P.C.y
    local far = math.sqrt(dx * dx + dy * dy)
    if run.stoodZ - l.Z < 1200.0 and far <= R.LIMIT then return end
    local k = math.min(1, 2000.0 / math.max(1, far))
    out("躲猫猫：我%s，放回场上", far > R.LIMIT and "离场地太远" or "掉到地图下面")
    if far > R.LIMIT then say(T("已超出场地范围", "OUT OF BOUNDS"), "", 2.0) end
    run.stoodZ = nil
    pcall(function() a:K2_SetActorLocation({ X = P.C.x + dx * k, Y = P.C.y + dy * k, Z = P.C.z + 150.0 }, false, {}, true) end)
end
-- 观众（12-25 用户「好做就马上做掉」；照登楼 docs/TOWER.md §12）：留在自己的存档里，走游戏传送到这块场地（就是联机大厅），
-- 场上的东西照样画；镜头跟着打的人（多人模块）。来之前站在哪由"附近"记着，离开房间时送回去。只看，不发消息、不碰自己的角色
local function hub() return rawget(_G, "ONLINE") end
function H.atScene()
    local O = hub()
    if H.loaded() or not (O and O.atHub) then return false end
    local ok, yes = pcall(O.atHub)
    return ok and yes == true
end
function H.here() return H.loaded() or H.run ~= nil and H.run.scene == true and not mine() end      -- 我这台该不该画场上的东西
function H.saveBusy()
    local S = ROY.SAVE
    return S == nil or S.busy ~= nil and S.busy ~= false or S.post or S.lwait or S.inRoyale() or (mp.busy and mp.busy()) or (mp.traveling and mp.traveling()) or false
end
local function goWatch(tn)
    local run, O = H.run, hub()
    if not (O and O.goHub) or run.phase == "load" or run.phase == "over" or H.saveBusy() then return end
    if (run.watchN or 0) >= H.WATCH_TRIES or tn - (run.watchAt or -1e9) < H.WATCH_GAP then return end
    run.watchN, run.watchAt = (run.watchN or 0) + 1, tn
    if mp.unlockSelf then mp.unlockSelf("去躲猫猫场地观战（游戏会自动存档）") end
    local ok, msg = pcall(O.goHub)
    local went = ok and mp.traveling ~= nil and mp.traveling() == true
    if went then
        H.brought = true
        say(T("前往场地观战", "GOING TO THE ARENA TO WATCH"), T("将自动存档；离开房间后返回原处", "The game saves first; you go back when you leave the room"), 5.0)
    end
    out("躲猫猫：去场地观战（第 %d 次）%s", run.watchN, went and "" or "，没走成：" .. tostring(msg))
end
function H.watchStep(tn)
    local run = H.run
    if tn - (run.sceneAt or -1e9) < 1.0 and tn >= (run.sceneAt or 0) then return end
    run.sceneAt = tn
    local yes = H.atScene()
    if yes and not run.scene then out("躲猫猫：到场地了，观战") end
    run.scene = yes
    if not yes then goWatch(tn) end
end
function H.homeStep()      -- 1 秒一次：离开房间了，还站在送他来的场地上 → 送回来之前的地方
    if not H.brought then return end
    if H.active() or mp.inMp and mp.inMp() then H.homeAt = nil; return end
    H.homeAt = H.homeAt or now()
    if now() - H.homeAt < 3.0 or H.saveBusy() then return end
    H.homeAt, H.brought = nil, nil
    local O = hub()
    if not H.atScene() or not O.leaveHub then return end      -- 已经自己走了
    if mp.unlockSelf then mp.unlockSelf("观战结束回原处") end
    local ok, msg = pcall(O.leaveHub)
    out("躲猫猫：观战结束，%s", ok and tostring(msg) or "!! 送回出错 " .. tostring(msg))
end
local function frameLoop()      -- 物件每帧挪
    if H.loopOn then return end
    local start = ctx.loop or mp.loop
    if not start then if not H.loopBad then H.loopBad = true; out("!! 躲猫猫：没有每帧循环，物件只能一拍一挪") end; return end
    H.loopOn, H.loopGen = true, (H.loopGen or 0) + 1
    local gen = H.loopGen      -- 停了的循环可能还会进来：只有最新那个能动 loopOn，不然每拍多开一个（12-25 越玩越卡的原因）
    local ok = start("躲猫猫·物件", function()
        if H.loopGen ~= gen then return false end
        if H.run and H.here() then return true end
        H.loopOn = false
        return false
    end,
        function() H.frame(now()) end, { travel = "skip", err = function(e) if H.loopErr ~= tostring(e) then H.loopErr = tostring(e); out("!! 躲猫猫（每帧）：%s", H.loopErr) end end })
    if ok == false then H.loopOn = false end
end
local PF = {}      -- 每帧那段花多久：不在 [耗时] 里，卡的时候以前看不出是不是它（12-25）
function H.frame(tn)
    if not H.run then return end
    local c0 = os.clock()
    H.frame_(tn)
    local ms = (os.clock() - c0) * 1000
    PF.n, PF.sum, PF.max, PF.at = (PF.n or 0) + 1, (PF.sum or 0) + ms, math.max(PF.max or 0, ms), PF.at or tn
    if tn - PF.at < 30.0 and tn >= PF.at then return end
    local C = P.crowd
    out("躲猫猫（每帧 30 秒）：%d 帧，平均 %.1f ms、最长 %.0f ms；路人 %d，放动作 %d 次，烟尘在场 %d", PF.n, PF.sum / PF.n, PF.max, C and C.count() or 0, C and C.plays or 0, #P.fx)
    if C then C.plays = 0 end
    PF = {}
end
function H.frame_(tn)
    local run = H.run
    if pose.walk and H.want() == "prop" then
        if crowd() then G.speedCap(p1(), pose.cap or R.CROWD_V) elseif pose.slow then G.speedCap(p1(), R.SLOW_V) end
    end
    P.frame(tn, function(pid)
        local m = run.men[pid]
        return m and m.role == "h" and { lock = pid == myPid() and run.lock or pid ~= myPid() and m.lock or nil,
            show = veil() and function(h, v, t) return H.veilShow(pid, h, v, t) end or nil } or nil
    end, function(pid) return mp.peerAim and mp.peerAim(pid) end)
end
function H.step(tn)
    if rule().st ~= "fight" and rule().st ~= "cd" then return end
    if not H.run or H.run.mid ~= rule().mid then newRun() end
    if rule().st ~= "fight" then return end
    local run = H.run
    local want = H.want()
    if want == "seek" and run.phase == "seek" then H.swingStep(tn) end      -- 这两样要跟手，每次都看
    H.keysStep(tn, want)
    if tn - (run.stepAt or -1e9) < H.STEP_SEC and tn >= (run.stepAt or 0) then return end
    local dt = run.stepAt and math.min(0.5, math.max(0, tn - run.stepAt)) or 0
    run.stepAt = tn
    local host = isHost()
    if host and not part(myPid()) then      -- 观众不接房
        out("!! 躲猫猫：观众成了房主，这场直接结束")
        if mp.finishMatch then mp.finishMatch("观众不接房") end
        return
    end
    if host and not run.host then      -- 我接任房主：接着最后一包跑
        run.host, run.sentAt, run.serial = true, -1e9, run.seen + 100
        run.scored = math.floor((run.seekSec - left()) / R.P_LIVE_SEC)
        for _, pid in ipairs(crew()) do if run.men[pid] then run.arrived[pid] = true end end
        out("躲猫猫：我接任房主，从第 %d 局（%s）接着打", run.round, run.phase)
    elseif not host then run.host = false end
    if not mine() then H.watchStep(tn) end
    if H.here() then
        local play = mine()
        if play then
            if not run.arrived[myPid()] then run.arrived[myPid()] = true end
            if not host and not me() and tn - (run.askAt or -1e9) >= 2.0 then run.askAt = tn; send("A", "1") end
        end
        if run.phase ~= "load" and run.laid ~= run.seed then run.laid = run.seed; P.layout(run.seed, run.broken, run.kind, gongs()) end
        P.step()
        if play and run.phase == "hide" then placeMe() end
        local on = run.phase == "hide" or run.phase == "seek" or run.phase == "res"
        for pid, m in pairs(run.men) do      -- 变成物件的人：该有的补上、不该有的收掉
            if on and m.role == "h" and present(pid) and not run.out[pid] and (pid ~= myPid() or H.want() == "prop") then
                P.hider(pid, pid == myPid() and run.form or m.form or 1, pid == myPid())
            elseif P.hid[pid] then P.dropHider(pid) end
        end
        for pid in pairs(P.hid) do if not run.men[pid] then P.dropHider(pid) end end
        frameLoop()
        if not H.loopOn then H.frame(tn) end
        if play then H.keepIn(tn) end
        if run.phase == "seek" then
            if crowd() then H.gongStep(tn) end
            if crowd() or veil() then H.stillStep(tn) else H.bellStep(tn) end
            H.lastStep(tn)
            for pid, till in pairs(run.reveal) do if tn >= till then run.reveal[pid] = nil end end
            if role() == "s" then run.stam = math.min(R.STAM, (run.stam or R.STAM) + dt / (veil() and R.VEIL_STAM_SEC or R.STAM_SEC)) end
        end
        if play and rule().my == 1 and mp.reviveSelf then mp.reviveSelf(1.0, "躲猫猫不会倒下") end
    end
    H.poseStep(tn)
    if host then
        hostStep(tn)
        if H.run then sync(false) end
    end
end

-- ---------------------------------------------------------------- 多人模块问的
function H.hidePeer(pid)      -- 变成物件的人：替身藏着
    local run = H.run
    local m = run and run.men[pid]
    if m and run.solid and now() < (run.solid[pid] or 0) then return false end      -- 隐身被砍中：现形
    return m ~= nil and m.role == "h" and (run.phase == "hide" or run.phase == "seek") and H.active()
end
function H.tagRange(pid)      -- 头顶名字：躲的人不显示
    local run = H.run
    local m = run and run.men[pid]
    return m and m.role == "h" and run.phase ~= "res" and run.phase ~= "over" and 0 or nil
end
function H.teamMode() return "all" end
function H.minPlayers() return 2 end
function H.canStart(parts)
    local S = ROY.SAVE
    if not S then return false, T("里武林存档模块未载入", "HIDDEN WULIN SAVE MODULE MISSING") end
    local h = ROY.leavingHint and ROY.leavingHint()
    if h then return false, h end
    if S.busy or S.post or S.lwait or S.inRoyale() then return false, T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN") end
    if type(parts) == "table" then
        local n = 0
        for _ in pairs(parts) do n = n + 1 end
        if n > 0 and not parts[myPid()] then return false, T("房主须参战", "THE HOST HAS TO PLAY") end
        if n < H.minPlayers() then return false, string.format(T("需 %d 人方可开局", "NEEDS %d PLAYERS"), H.minPlayers()) end
        if H.cfg.single then
            local s, h = 0, 0
            for pid in pairs(parts) do local r = H.sideOf(pid); if r == "s" then s = s + 1 elseif r == "h" then h = h + 1 end end
            if s == n then return false, T("分边：至少留一人躲藏", "SIDES: LEAVE AT LEAST ONE HIDER") end
            if h == n then return false, T("分边：至少留一人搜寻", "SIDES: LEAVE AT LEAST ONE SEEKER") end
        end
    end
    return true
end
function H.onFight() if not H.run or H.run.mid ~= rule().mid then newRun() end end
function H.onSurrender()
    local run = H.run
    if not run then return end
    run.out[myPid()] = true
    send("O", "1")
    H.poseStep(now(), "free")
    P.dropHider(myPid())
    out("躲猫猫：我退出了")
    if isHost() then sync(true) end
end
function H.downHold() return true end      -- 真倒了（掉下去之类）：下一拍原地站起来
function H.onStop(why)
    if not H.run then return end
    H.poseStep(now(), "free")
    if H.LOOK then H.LOOK.clear() end
    P.clear()
    P.release()
    H.run, H.stale, H.loopOn = nil, true, false
    out("躲猫猫：收尾（%s）", tostring(why))
end
function H.onMapLoad()      -- 换了世界：旧世界里的东西只扔记录；输入 / 黑屏游戏自己重新来
    if H.LOOK then H.LOOK.men = {} end
    P.forget()
    if H.run then H.run.laid, H.run.placed, H.run.scene, H.run.sceneAt = nil, nil, nil, nil end
    pose.hidden, pose.black, pose.still, pose.ctx, pose.walk, pose.at, pose.cut, pose.slow = false, false, false, nil, nil, nil, nil, nil
    pose.med = nil
    H.loopOn = false
end
function H.uiWant() return mine() and rule().my ~= 2 end
function H.fighting() local w = H.want(); return w == "seek" end
function H.travelF1() return false end
function H.holdTravel() return H.active() end

-- ---------------------------------------------------------------- 屏幕
local GOLD, WHITE, RED, GREEN, GRAY = { R = 255, G = 206, B = 120, A = 255 }, { R = 240, G = 236, B = 228, A = 255 }, { R = 255, G = 96, B = 96, A = 255 },
    { R = 110, G = 230, B = 140, A = 255 }, { R = 170, G = 166, B = 158, A = 255 }
function H.hudRows(tn)
    local rows, run = {}, H.run
    local function side(c, col, size) rows[#rows + 1] = { c = c, col = col or WHITE, size = size or 0.75, nolog = true } end
    local function mid(c, col, size) rows[#rows + 1] = { c = c, col = col or WHITE, size = size or 0.8, center = true, nolog = true } end
    if not run then return rows end
    if run.phase == "load" then
        mid(not mine() and T("等待玩家入场…", "WAITING FOR THE PLAYERS...") or H.loaded() and T("等待其他玩家入场…", "WAITING FOR THE OTHERS...") or T("正在切换至临时存档…", "SWITCHING TO THE TEMPORARY SAVE..."), WHITE, 0.8)
        return rows
    end
    local m, t = mine() and me() or nil, left()
    if not run.single then side(string.format(T("第 %d / %d 局", "ROUND %d / %d"), run.round, run.rounds), GOLD, 0.9) end
    if run.phase == "hide" then side(string.format(T("躲藏 %s", "HIDING %s"), fmt(t)), WHITE, 0.9)
    elseif run.phase == "seek" then side(string.format(T("搜寻 %s", "SEEKING %s"), fmt(t)), t <= 30 and RED or WHITE, 0.9) end
    if run.phase ~= "over" then side(string.format(T("躲藏者 %d · 搜寻者 %d", "HIDERS %d · SEEKERS %d"), #hiders(), seekersLeft()), WHITE, 0.75) end
    if not m then
        side(mine() and not run.single and T("下一局参战", "YOU JOIN NEXT ROUND") or (mine() or run.scene) and T("观战中", "SPECTATING")
            or (run.watchN or 0) > 0 and mp.traveling and mp.traveling() and T("正在去场地…", "ON THE WAY TO THE ARENA...")
            or hub() and (run.watchN or 0) < H.WATCH_TRIES and T("观战：等待前往场地", "SPECTATING: WAITING TO GO TO THE ARENA") or T("观战：未能前往场地", "SPECTATING: COULD NOT GET TO THE ARENA"), GRAY, 0.7)
    elseif run.phase == "hide" and m.role == "s" then
        mid(string.format(T("%d 秒后开始搜寻", "THE HUNT STARTS IN %d s"), math.ceil(t)), WHITE, 1.0)
    elseif m.role == "h" and (run.phase == "hide" or run.phase == "seek") then
        local k = run.kind ~= "prop" and R.LOOKS[run.form or 1] or R.KINDS[run.form or 1]
        if not veil() then side(T(k.name[1], k.name[2]) .. (run.lock and T(" · 朝向已锁", " · LOCKED") or ""), GREEN, 0.75) end
        local many = (run.phase == "seek" and string.format(T("（%d）", " (%d)"), run.changes or 0) or "") .. T(" ", "  ")      -- 还能换几次
        if veil() then
            local h = P.hid[myPid()]
            local lv = tn < (run.solid[myPid()] or 0) and 3 or h and h.lv or 0
            if lv == 3 then side(T("已现形", "REVEALED"), RED, 0.9)
            elseif lv == 2 then side(T("淡影 · 全场可见", "SHADOW · SEEN BY ALL"), RED, 0.9)
            elseif lv == 1 then side(string.format(T("淡影 · %d 米内可见", "SHADOW · SEEN WITHIN %d m"), R.VEIL_NEAR / 100), GOLD, 0.9)
            else side(T("隐身中", "UNSEEN"), GREEN, 0.9) end
        elseif crowd() then
            side(kl("form") .. " " .. T("换装束", "DISGUISE") .. many .. kl("lock") .. " " .. T("小动作", "GESTURE"), GRAY, 0.6)
            side(kl("run") .. " " .. T("奔跑", "RUN"), GRAY, 0.6)
        else side(kl("form") .. " " .. T("换外形", "CHANGE") .. many .. kl("lock") .. " " .. T("锁朝向", "LOCK FACING"), GRAY, 0.6) end
        if not crowd() then side(kl("slow") .. " " .. T("慢走", "SLOW WALK") .. T(" ", "  ") .. kl("jump") .. " " .. T("跳", "JUMP"), GRAY, 0.6) end
        if run.phase == "hide" then mid(string.format(T("藏好 · %d 秒", "HIDE · %d s"), math.ceil(t)), WHITE, 0.95)
        elseif run.reveal[myPid()] then mid(T("再中一次即被抓", "ONE MORE HIT"), RED, 0.95)
        elseif run.gongTill then mid(T("铃响 · 驻足", "BELL · STAND STILL"), GOLD, 1.0)
        elseif (crowd() or veil()) and run.stillIn and run.stillIn <= 4.0 then mid(string.format(T("久立不动 · %d 秒后身上铃响", "STANDING TOO LONG · BELL IN %d s"), math.max(1, math.ceil(run.stillIn))), GOLD, 0.9)
        elseif run.kind == "prop" and run.bellIn and run.bellIn <= 3.0 and run.bellIn > 0 then mid(string.format(T("%d 秒后发出响声", "NOISE IN %d s"), math.ceil(run.bellIn)), GOLD, 0.9) end
    elseif run.phase == "seek" and m.role == "s" then
        side(string.format(T("体力 %d / %d", "STAMINA %d / %d"), math.floor((run.stam or R.STAM) + 0.001), R.STAM), (run.stam or R.STAM) < 2 and RED or WHITE, 0.8)
        local cd = (run.scanAt or -1e9) + R.SCAN_CD - tn
        H.loadKeys()
        side(kl("scan") .. " " .. T("搜魂", "SCAN") .. (cd > 0 and string.format(T(" %d 秒", " %d s"), math.ceil(cd)) or ""), cd > 0 and GRAY or GREEN, 0.7)
        if tn < (run.lockTill or 0) then mid(string.format(T("%d 秒内无法出招", "NO ATTACKS FOR %d s"), math.ceil(run.lockTill - tn)), RED, 0.9) end
        if run.gongTill then mid(T("铃响 · 留意未停步者", "BELL · WATCH WHO KEEPS MOVING"), GOLD, 0.95) end
        if run.hint and tn < run.hint.till then mid(T(run.hint.zh, run.hint.en), run.hint.good and GREEN or GRAY, 0.95) end
    end
    if run.phase == "res" then
        mid(run.won == "h" and T("躲藏者胜", "HIDERS WIN") or T("搜寻者胜", "SEEKERS WIN"), GOLD, 1.1)
        mid(run.round < run.rounds and string.format(T("%d 秒后下一局", "NEXT ROUND IN %d s"), math.ceil(t)) or "", WHITE, 0.75)
    elseif run.phase == "over" and run.single and run.won then      -- 单局：按个人算输赢，观众看谁赢
        if m then local w = R.wins(m, run.won); mid(w and T("胜利", "VICTORY") or T("落败", "DEFEAT"), w and GOLD or RED, 1.2)
        else mid(run.won == "h" and T("躲藏者胜", "HIDERS WIN") or T("搜寻者胜", "SEEKERS WIN"), GOLD, 1.2) end
        local left = hiders()
        if run.won == "s" then mid(T("躲藏者已全部抓获", "EVERY HIDER WAS CAUGHT"), WHITE, 0.8)
        else for i = 1, math.min(4, #left) do mid(string.format(T("%s 未被抓获", "%s WAS NEVER CAUGHT"), nameOf(left[i])), WHITE, 0.8) end end
    elseif run.phase == "over" then
        local list = R.ranking(run.men)
        mid(list[1] and string.format(T("%s 获胜", "%s WINS"), nameOf(list[1].pid)) or T("人数不足，本场结束", "NOT ENOUGH PLAYERS"), GOLD, 1.1)
        for i = 1, math.min(3, #list) do mid(string.format(T("%d. %s   %d 分", "%d. %s   %d PTS"), list[i].rank, nameOf(list[i].pid), list[i].score), i == 1 and GOLD or WHITE, 0.8) end
    end
    return rows
end
function H.rosterRows(tn)      -- 右下名单：身份和得分
    local run = H.run
    if not run or run.phase == "load" then return nil end
    local rows = { { c = run.single and T("分边", "SIDES") or T("得分", "SCORE"), col = GOLD, size = 0.7 } }
    for _, x in ipairs(R.ranking(run.men)) do
        local o = run.men[x.pid]
        local gone = run.out[x.pid] or not present(x.pid)
        rows[#rows + 1] = { c = string.format("%s  %s%s", nameOf(x.pid), gone and T("已退出", "LEFT") or run.single and run.phase == "over" and run.won and (R.wins(o, run.won) and T("胜", "WIN") or T("负", "LOSS")) or run.single and R.caught(o) and T("被抓", "CAUGHT") or x.role == "s" and T("搜寻", "SEEK") or T("躲藏", "HIDE"), run.single and "" or "  " .. x.score),
                            col = gone and GRAY or x.pid == myPid() and GREEN or WHITE, size = 0.65 }
    end
    return rows
end

-- ---------------------------------------------------------------- 面板
local LAPS, SEEKS = { 0, 1, 2, 3 }, { 180, 240, 300, 360 }
local function cycle(list, v) for i, x in ipairs(list) do if x == v then return list[i % #list + 1] end end; return list[1] end
local function players()      -- 房间里要上场的人数
    local n = 0
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if not (mp.watchOnly and mp.watchOnly(tonumber(m.pid))) then n = n + 1 end end
    return n
end
function H.panel(items, T_, brief)
    T_ = T_ or T
    local n, c = players(), H.cfg
    local men, picks = {}, { 0 }
    for i = 1, n do men[i] = {} end
    for i = 1, math.min(4, n < 2 and 4 or n - 1) do picks[#picks + 1] = i end
    local laps, seekers = R.laps(n, c.laps), n < 2 and c.seekers or R.seekers(n, c.seekers)
    local auto, games = T_("自动", "AUTO"), R.roundsLeft(men, laps, c.seekers)
    local idle = (rule().st or "idle") == "idle"
    items[#items + 1] = { label = string.format(T_("类型：< %s >", "KIND: < %s >"), H.cfg.kind == "crowd" and T_("混入人群", "BLEND IN") or H.cfg.kind == "veil" and T_("隐身", "UNSEEN") or T_("变道具", "PROPS")),
                          act = idle and function() H.cfg.kind = cycle(R.KIND_LIST, H.cfg.kind) end or nil }
    items[#items + 1] = { label = string.format(T_("赛制：< %s >", "FORMAT: < %s >"), c.single and T_("单局", "ONE ROUND") or T_("轮换赛", "ROTATION")),
                          act = idle and function() c.single = not c.single end or nil }
    local named = 0
    if c.single then
        local hid = 0
        for _, m in ipairs(mp.roster and mp.roster() or {}) do
            local r = not (mp.watchOnly and mp.watchOnly(tonumber(m.pid))) and H.sideOf(tonumber(m.pid))
            if r == "s" then named = named + 1 elseif r == "h" then hid = hid + 1 end
        end
        if H.openSides then
            items[#items + 1] = { label = T_("分边：", "SIDES: ") .. (named + hid < 1 and T_("随机…", "RANDOM...") or string.format(T_("搜 %d · 躲 %d · 随机 %d…", "SEEK %d · HIDE %d · RANDOM %d..."), named, hid, math.max(0, n - named - hid))),
                                  act = idle and H.openSides or nil }
        end
    else
    items[#items + 1] = { label = string.format(T_("轮数：< %s >", "CYCLES: < %s >"), (n < 2 and c.laps < 1) and auto or (c.laps < 1 and auto .. " " or "") .. laps .. (n > 1 and string.format(T_(" · 共 %d 局", " · %d ROUNDS"), games) or "")),
                          act = idle and function() c.laps = cycle(LAPS, c.laps) end or nil }
    end
    if named < 1 then      -- 指定了谁搜，就不用再选几个人
    items[#items + 1] = { label = string.format(T_("开场搜寻者：< %s >", "STARTING SEEKERS: < %s >"), (c.seekers < 1 and auto .. (n > 1 and " " or "") or "") .. (seekers > 0 and string.format(T_("%d 人", "%d"), seekers) or "")),
                          act = idle and function() c.seekers = cycle(picks, n < 2 and c.seekers or math.min(c.seekers, n - 1)) end or nil }
    end
    items[#items + 1] = { label = string.format(T_("搜寻时间：< %d 分钟 >", "SEEKING TIME: < %d min >"), H.cfg.seek / 60), act = idle and function() H.cfg.seek = cycle(SEEKS, H.cfg.seek) end or nil }
    if not brief and H.openRules then items[#items + 1] = { label = T_("规则说明…", "RULES..."), act = H.openRules } end
end
function H.sidesItems(items)      -- 分边页：点名字换边
    local idle = (rule().st or "idle") == "idle"
    if not isHost() then items[#items + 1] = { label = T("由房主设置", "SET BY THE HOST") }; return end
    for _, m in ipairs(mp.roster and mp.roster() or {}) do
        local pid = tonumber(m.pid)
        if pid and not (mp.watchOnly and mp.watchOnly(pid)) then
            local r = H.sideOf(pid)
            items[#items + 1] = { label = string.format("%s：< %s >", nameOf(pid), r == "s" and T("搜寻", "SEEK") or r == "h" and T("躲藏", "HIDE") or T("随机", "RANDOM")),
                                  act = idle and function() local to = r == nil and "s" or r == "s" and "h" or nil; H.cfg.sides[pid] = to and { r = to, nm = nameOf(pid) } or nil end or nil }
        end
    end
    items[#items + 1] = { label = T("全部随机", "ALL RANDOM"), act = idle and function() H.cfg.sides = {} end or nil }
end
function H.tools(items, T_, mode)
    if mode ~= "prophunt" then return end
    T_ = T_ or T
    if H.openRules then items[#items + 1] = { label = T_("躲猫猫规则说明…", "HIDE AND SEEK RULES..."), act = H.openRules } end
    local kb, pad = H.scanKeys()
    items[#items + 1] = { label = string.format(T_("搜魂键：< %s · 手柄 %s >", "SCAN KEY: < %s · GAMEPAD %s >"), kb, pad), act = H.rebind }
    if H.openSounds and H.SND.on() then items[#items + 1] = { label = T_("声音试听…", "SOUND TEST..."), act = H.openSounds } end
    if H.openLooks and H.LOOK.on() then items[#items + 1] = { label = T_("淡影 / 扬沙试看…", "SHADOW AND SAND TEST..."), act = H.openLooks } end
end
function H.rulesItems(items)
    local function row(zh, en) items[#items + 1] = { label = T(zh, en) } end
    row(string.format("2–12 人 · 躲藏 %d 秒", R.HIDE_SEC), string.format("2-12 PLAYERS · %d s TO HIDE", R.HIDE_SEC))
    row("单局：未被抓获者胜；全部抓获则开场搜寻者胜", "ONE ROUND: STAY UNCAUGHT, OR CATCH EVERYONE")
    row("单局：被抓后亲手抓获一人，同样获胜", "ONE ROUND: CAUGHT? CATCH SOMEONE AND STILL WIN")
    row("轮换赛：每轮人人各当一次开场搜寻者，比总分", "ROTATION: EACH STARTS AS SEEKER ONCE, BEST TOTAL")
    row("变道具：躲藏者化为物件", "PROPS: HIDERS TURN INTO OBJECTS")
    row(string.format("混入人群：躲藏者扮成路人，场上另有 %d 人", R.CROWD), string.format("BLEND IN: HIDERS POSE AS TOWNSFOLK AMONG %d OTHERS", R.CROWD))
    row("隐身：静止时无影，移动会显出淡影", "UNSEEN: STAND STILL TO VANISH, MOVING SHOWS A SHADOW")
    row("首次被砍中扬起沙尘，再中即被抓，转为搜寻者", "FIRST HIT KICKS UP SAND, SECOND CATCHES: YOU JOIN THE SEEKERS")
    row(string.format("砍错：搜寻时间 -%d 秒，体力 -1，扣空 %d 秒无法出招", R.WRONG_SEC, R.EMPTY_LOCK), string.format("WRONG TARGET: TIME -%d s, STAMINA -1 (AT ZERO: %d s LOCK)", R.WRONG_SEC, R.EMPTY_LOCK))
    row(string.format("首次被砍中后 %d 秒内不会再被砍中", R.IMMUNE_SEC), string.format("AFTER THE FIRST HIT: SAFE FOR %d s", R.IMMUNE_SEC))
    row("变道具：定时发出响声；跑动会晃动扬尘", "PROPS: NOISE ON A TIMER; RUNNING SHAKES AND KICKS UP DUST")
    row("混入人群：铃响时路人驻足，仍在走动者可疑", "BLEND IN: TOWNSFOLK STOP AT THE BELL, WATCH WHO DOESN'T")
    row(string.format("隐身：慢走仅 %d 米内可见，跑动全场可见并扬尘", R.VEIL_NEAR / 100), string.format("UNSEEN: SLOW WALK SHOWS WITHIN %d m, RUNNING SHOWS TO ALL", R.VEIL_NEAR / 100))
    row("隐身：走近摆设会碰得它晃动", "UNSEEN: BRUSHING PAST OBJECTS MAKES THEM SWAY")
    row(string.format("隐身：被搜魂扫到显影 %.1f 秒，被砍中现形 %d 秒", R.VEIL_GLOW, R.VEIL_SHOW), string.format("UNSEEN: A SCAN SHOWS YOU %.1f s, A HIT %d s", R.VEIL_GLOW, R.VEIL_SHOW))
    row("隐身：搜寻者挥空也会消耗体力", "UNSEEN: MISSED SWINGS COST SEEKERS STAMINA")
    row(string.format("混入人群、隐身：原地超过 %d 秒会发出响声", R.STILL_SEC), string.format("BLEND IN, UNSEEN: STANDING STILL OVER %d s MAKES NOISE", R.STILL_SEC))
    row(string.format("响声仅 %d 米内的搜寻者听得到", R.EAR / 100), string.format("ONLY SEEKERS WITHIN %d m HEAR THE NOISE", R.EAR / 100))
    row(string.format("搜魂：得知 %d 米内是否有人，全场可闻，冷却 %d 秒", R.SCAN_R / 100, R.SCAN_CD), string.format("SCAN: ANYONE WITHIN %d m? ALL HEAR IT. COOLDOWN %d s", R.SCAN_R / 100, R.SCAN_CD))
    local kb, pad = H.scanKeys()
    row(string.format("搜魂键：%s，手柄 %s，可在房间面板更改", kb, pad), string.format("SCAN KEY: %s, GAMEPAD %s (CHANGE IT IN THE ROOM PANEL)", kb, pad))
    row("仅剩一人时，搜寻者会得知其方向（一对一仅最后 1 分钟）", "SEEKERS LEARN THE LAST HIDER'S DIRECTION (1V1: LAST MINUTE)")
    row(string.format("轮换赛得分：每躲 %d 秒 +%d · 躲到最后 +%d", R.P_LIVE_SEC, R.P_LIVE, R.P_SURVIVE), string.format("ROTATION: +%d PER %d s HIDDEN · +%d FOR SURVIVING", R.P_LIVE, R.P_LIVE_SEC, R.P_SURVIVE))
    row(string.format("轮换赛得分：抓获 +%d · 最后一名被抓者 +%d", R.P_CATCH, R.P_LAST), string.format("ROTATION: +%d PER CATCH · +%d FOR THE LAST ONE CAUGHT", R.P_CATCH, R.P_LAST))
    row("场地自带的摆设和桌子不计", "TABLES AND THE ARENA'S OWN SCENERY DON'T COUNT")
end
local function oneOf(key, list) return { key, get = function() return H.cfg[key] end, set = function(v) for _, x in ipairs(list) do if tostring(x) == v then H.cfg[key] = x end end end } end
H.hooks = {
    noReady = function() if ROY.SAVE and ROY.SAVE.blocked then return ROY.SAVE.blocked() end end,      -- §561 六十六天存档
    -- 换房主时沿用的设置（pbz_multi_core.lua 开头 roomCfg）
    roomCfg = {
        oneOf("kind", R.KIND_LIST), oneOf("laps", LAPS), oneOf("seekers", { 0, 1, 2, 3, 4 }), oneOf("seek", SEEKS),
        { "single", get = function() return H.cfg.single end, set = function(v) H.cfg.single = v == "1" end },
        { "sides", get = function()      -- "2s3h"：名字各台写法不一样，只发编号
            local t, ids = {}, {}
            for pid in pairs(H.cfg.sides) do ids[#ids + 1] = pid end
            table.sort(ids)
            for _, pid in ipairs(ids) do local r = H.sideOf(pid); if r and present(pid) then t[#t + 1] = pid .. r end end
            return table.concat(t)
        end, set = function(v)
            H.cfg.sides = {}
            for pid, r in v:gmatch("(%d+)([sh])") do pid = tonumber(pid); H.cfg.sides[pid] = { r = r, nm = nameOf(pid) } end
        end },
    },
    -- 不用 PvP 那套，也没有伤害：标准数值 / 武器平衡 / 硬直 / 冷却全关
    forceFlags = { std = false, bal = false, med = true, stg = false, sycd = false, ctr = true, npos = true, gcd = false, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 100, ab = false },
    forceRes = { acc = 0, accn = 6, accban = "-", dif = 0 },
    noRes = true,
    rulesShow = function() return { pvp = false } end,
}
return H
end
