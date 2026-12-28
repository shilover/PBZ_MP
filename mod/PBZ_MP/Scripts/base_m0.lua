-- base_m0.lua —— 从 main.lua 原样搬出来的一段：M0 状态 / dump / 实验 + 替身不能被暗杀（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local VERSION, ATK_HOLD, ST, NET, REP, out, G, pathOf = P__.VERSION, P__.ATK_HOLD, P__.ST, P__.NET, P__.REP, P__.out, P__.G, P__.pathOf
local valid, try, rawProp, getP1, puppet, now, attrSetOf, attrOf = P__.valid, P__.try, P__.rawProp, P__.getP1, P__.puppet, P__.now, P__.attrSetOf, P__.attrOf
local hpOf, setAttr, ascOf, factionName, montageOf, setBraking, stateComp, tagReport = P__.hpOf, P__.setAttr, P__.ascOf, P__.factionName, P__.montageOf, P__.setBraking, P__.stateComp, P__.tagReport
local noStealthByGE, NO_STEALTH_TAGS, setLockTarget, yawOf, drivePuppet, netJudge, AIR, netSend = P__.noStealthByGE, P__.NO_STEALTH_TAGS, P__.setLockTarget, P__.yawOf, P__.drivePuppet, P__.netJudge, P__.AIR, P__.netSend
local netRecv, PUPPET_NO_LOCAL_DAMAGE = P__.netRecv, P__.PUPPET_NO_LOCAL_DAMAGE
-- 联网时替身在本机不吃伤害：把属性集里所有 TakenVulnerabilityMultiplier_*（承受伤害倍率，默认 1.0）设为 0。
-- 每个替身只做一次。替身的血量完全由对方回报决定
local function protectPuppet(pup)
    local key = pathOf(pup)
    if ST.protectedFor == key then return end
    ST.protectedFor = key
    local set = attrSetOf(pup)
    if not valid(set) then return end
    local names = {}
    local okC, c = pcall(function() return set:GetClass() end)
    for _ = 1, 4 do
        if not (okC and valid(c)) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local n = "?"
                pcall(function() n = p:GetFName():ToString() end)
                if n:find("^TakenVulnerabilityMultiplier_") then names[#names + 1] = n end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        okC, c = okS, sup
    end
    -- v0.10.13 用户反馈：斩马刀杀气重击的耗血 / 吸血在 PvP 里不更新血条（打怪正常）。原因是这里把替身的
    -- 承受伤害倍率设成 0，我的刀在本机打出 0 伤害，按伤害算的吸血 / 耗血也都是 0。
    -- 现在替身有 GE_LockHealth（血量最低 0.01）兜底不会死，血量每帧按对方回报改回去，不再需要本机免伤。
    -- 代价：吸血按"本机替身"的防御算（属性抄的是我自己），被对方精防的那一刀本机也可能吸到血 —— 近似值
    local done = 0
    if PUPPET_NO_LOCAL_DAMAGE then
        for _, n in ipairs(names) do if setAttr(pup, n, 0.0) then done = done + 1 end end
    end
    out("替身本机伤害：%s（%d 个承受伤害倍率）", PUPPET_NO_LOCAL_DAMAGE and "免伤（倍率设 0）" or "正常吃伤害，血量再按对方回报改回",
        #names)
    -- 保底：血量下限设为 1。暗杀等"直接把血量写 0"的效果绕过伤害倍率；如果属性集按 Health_Min 钳制血量，替身就死不了
    -- （是否真的钳制待实测：被打到 1 停住即有效）
    local okMin = setAttr(pup, "Health_Min", 1.0)
    out("替身血量下限 Health_Min -> %s（%s）", tostring(attrOf(pup, "Health_Min")), okMin and "写入成功" or "写入失败")
end

-- 锁定点：替身身上的 LockViewTarget（ATPCLockOnTargetLocationComponent）本来由那个玩家自己的锁定系统摆放，
-- 替身没人管，一直在地图原点 (0,0,0)。v0.9.10 锁定探针：镜头锁的正是它，离替身 118693 → 镜头对着"场地中央"。
-- 每帧把它放到替身胸口
local LOCK_Z = 40.0

-- 12-02 卡顿：l = 这一帧已经知道的替身位置（多人 / 观战每帧那次由跟随传进来，省一次读位置）；
-- 和上次放的差不到 3 厘米就不放（放一次锁定点 ≈ 90 µs）；"每个替身记一次"不再每帧 GetFullName
-- 12-08 §522 3b：替身和记账表可以传进来（多人每个替身一份，rec = 那个替身的表，comp = 生成时记下的锁定点组件）；
-- 不传 = 照旧对战替身 ST.secondPawn、记在 ST 上、第一次放写一行日志（传了 rec 不写：多人那边原来就不写）。返回 放了没有
local function fixPuppetLockPoint(l, pup, rec, comp)
    local logIt = rec == nil
    rec = rec or ST
    pup = pup or ST.secondPawn
    if not valid(pup) then return end
    comp = comp or rawProp(pup, "LockViewTarget")
    if not valid(comp) then return end
    if not (l and l.X) then
        local okL
        okL, l = pcall(function() return pup:K2_GetActorLocation() end)
        if not (okL and l) then return end
    end
    -- UE4SS 可能为同一个组件返回新的 Lua 包装。用原生地址跨帧识别它。
    local hasAddress, address = pcall(function() return comp:GetAddress() end)
    local key = (hasAddress and address and address ~= 0) and address or comp
    local last = rec.lockLast
    if last and rawequal(last.key, key) and (last.X - l.X) ^ 2 + (last.Y - l.Y) ^ 2 + (last.Z - l.Z) ^ 2 < 9.0 then return false end
    local ok = pcall(function()
        comp:K2_SetWorldLocation({ X = l.X, Y = l.Y, Z = l.Z + LOCK_Z }, false, {}, true)
    end)
    if ok then rec.lockLast = { key = key, X = l.X, Y = l.Y, Z = l.Z } end
    if not logIt then return ok end
    if not rawequal(ST.lockFixLogged, key) then
        ST.lockFixLogged = key
        local okA, a = pcall(function() return comp:K2_GetComponentLocation() end)
        out("替身锁定点每帧跟随：设置%s，现在在 %s（替身 %s）", ok and "成功" or "失败",
            okA and a and string.format("(%.0f, %.0f, %.0f)", a.X, a.Y, a.Z) or "?",
            string.format("(%.0f, %.0f, %.0f)", l.X, l.Y, l.Z))
    end
end

-- 替身保持"战斗中"状态，使其不可被暗杀（v0.9.17）。
-- v0.9.16 只读探针：全局配置 GetCharacterCombatStateTag() = CharacterState.InCombat；
-- 角色状态组件 ActorStateComponent 有 TryActivateNewState(NewStateTag:GameplayTag) / CanActivateNewState / InExactState。
-- 参数是单个 GameplayTag 简单结构体（同 HasMatchingGameplayTag，安全），不需要传 GameplayTagContainer（会崩）。
-- 推测暗杀（Execution.Type.Stealth）要求目标未进入战斗；替身没有 AI 永远不进战斗，所以随时能被暗杀
local COMBAT_TAG = "CharacterState.InCombat"

local function inCombatInfo(actor)
    local sc = stateComp(actor)
    local tag = { TagName = FName(COMBAT_TAG) }
    local okE, e = pcall(function() return sc:InExactState(tag) end)
    local okC, c = pcall(function() return sc:InChildState(tag) end)
    local okH, h = pcall(function() return ascOf(actor):HasMatchingGameplayTag(tag) end)
    return string.format("状态=%s 子状态=%s 标签=%s", okE and tostring(e) or "?", okC and tostring(c) or "?",
        okH and tostring(h) or "?"), (okE and e) or (okC and c) or (okH and h)
end

local function keepPuppetInCombat(pup, force)
    local sc = stateComp(pup)
    if not valid(sc) then return end
    local info, inCombat = inCombatInfo(pup)
    if inCombat and not force then return end
    local tag = { TagName = FName(COMBAT_TAG) }
    local okCan, can = pcall(function() return sc:CanActivateNewState(tag) end)
    local okTry, r = pcall(function() return sc:TryActivateNewState(tag) end)
    local after = inCombatInfo(pup)
    NET.combatTries = (NET.combatTries or 0) + 1
    if NET.combatTries <= 5 or NET.combatTries % 30 == 0 or force then
        out("替身切入战斗状态 #%d：之前 %s；CanActivateNewState=%s；TryActivateNewState=%s；之后 %s；玩家1 %s",
            NET.combatTries, info, okCan and tostring(can) or "调用失败", okTry and tostring(r) or ("调用失败 " .. tostring(r)),
            after, (inCombatInfo(getP1())))
    end
end

-- ---- v0.22.0 可靠事件通道（HANDOVER §51）。逐帧的位置 / 动作 / 准备 / 装备照旧走状态包（最新覆盖：丢一包下一包就补上）；
-- F3c-1（docs/FORNET_SPLIT.md）：通道本身（REL 表 / write / readIn / send / poll / 加载时读旧 rel_in）搬到 fornet_net.lua；
-- 事件处理（REL.on.xxx）留在各段里。这里只装模块、取别名，行为一字不差
local REL = FNET.REL     -- 模块在上面 v0.27.0 延迟那段装（FNET），这里只取别名

-- 12-08 一帧一个名额（从里武林的 HEAVY 挪到基础包，所有玩法共用；用户：本地 AI 1% low 掉到十几，
-- 饰品复查 / 天赋装备复查 / 配装采样 / 替身 Buff 栏这些定时活儿各按各的时间跑，撞在同一帧就 50–100 ms）。
-- SPREAD.ok(名字)：这一帧（PROF.fno）已经有别的定时活儿做过，或者这一帧是发包帧，就返回 false，调用方下次再来问（定时不记）。
-- 排队：被顺延的记下从哪一帧开始等，先让等得最久的做；STALE 帧没再来要的（条件变了）不算；等了 FORCE 帧照做。
-- 发包帧整帧让开，但不连续让两帧（帧率 ≤ 30 时每帧都发包）。里武林的 heavyOk 也走这里（经 MP.spreadOk）。
-- 只管"晚几帧做也没关系"的定时活儿；对局状态切换、收包、判定这些照旧当场做
SPREAD = SPREAD or { used = -1, wait = {}, blockFno = -1, block = false, blockedAt = -10,
    FORCE = 8, STALE = 3, SEND_YIELD = true, on = true, n = { ok = 0, defer = 0, send = 0, forced = 0 } }
function SPREAD.fno() return (PROF and PROF.fno) or 0 end
-- 这一帧是不是发包帧：这一帧已经发过，或者前面帧留下的发包这一帧要补（驱动帧自己刚排的不算——它下一帧才发）
function SPREAD.isSendFrame()
    local f = SPREAD.fno()
    if NET.sendFno ~= nil and NET.sendFno == f then return true end
    return NET.sendDue == true and NET.sendDueFno ~= f
end
-- 12-08 §520 这一帧要不要整帧让开发包（每帧第一次问时定下来，之后同一帧问的都一样）：发包帧让开，但不连续让两帧。
-- SPREAD.ok 和单独的每帧循环（多人 MP.detLoopStart 推扩展玩法）共用这一个判断，以前 detLoop 自己数"让过没有"
function SPREAD.sendBlocked()
    local f, S = SPREAD.fno(), SPREAD
    if S.blockFno ~= f then          -- 这一帧第一次问：定下这一帧要不要整帧让开发包
        S.blockFno = f
        S.block = S.SEND_YIELD and SPREAD.isSendFrame() and S.blockedAt ~= f - 1
        if S.block then S.blockedAt = f end
    end
    return S.block
end
-- 12-08 §520 SPREAD.force = true 时不拦（里武林 HEAVY.force 的意思：加载时清理之类一口气全做）。
-- SPREAD.run(fn, ...)：只在 fn 里面不拦，出来恢复原值
function SPREAD.run(fn, ...)
    local was = SPREAD.force
    SPREAD.force = true
    local r = table.pack(pcall(fn, ...))
    SPREAD.force = was
    if not r[1] then error(r[2], 0) end
    return table.unpack(r, 2, r.n)
end
function SPREAD.ok(name)
    if not SPREAD.on or SPREAD.force then return true end
    local f, S = SPREAD.fno(), SPREAD
    SPREAD.sendBlocked()
    S.miss = S.miss or {}
    local ms = S.miss[name]      -- 12-22：被拒了几帧（不管隔多久问一次）。问得不勤的（0.25 秒一次、或套在别的活儿里面问）排队记录每次都过期，
                                 -- 以前永远等不到"等太久照做"：12-09 起头顶血条一次都没建成、观战植被列表再没刷新过
    local me = S.wait[name]
    if me and me.req < f - S.STALE then S.wait[name], me = nil, nil end
    local function defer(why)
        if me then me.req = f else S.wait[name] = { since = f, req = f } end
        if not ms then S.miss[name] = { n = 1, f = f } elseif ms.f ~= f then ms.n, ms.f = ms.n + 1, f end
        S.n.defer = S.n.defer + 1
        if why == "send" then S.n.send = S.n.send + 1 end
        return false, why
    end
    if me and f - me.since >= S.FORCE or ms and ms.n >= S.FORCE and ms.f ~= f then      -- 等太久了 / 被拒了 8 帧：这一帧照做
        S.wait[name], S.miss[name] = nil, nil
        S.used = f
        S.n.forced = S.n.forced + 1
        return true, "forced"
    end
    if S.block then return defer("send") end
    if S.used == f then return defer("busy") end
    for n, w in pairs(S.wait) do
        if w.req < f - S.STALE then S.wait[n] = nil
        elseif n ~= name and w.since < (me and me.since or f) then return defer("queue") end
    end
    S.wait[name], S.miss[name] = nil, nil
    S.used = f
    S.n.ok = S.n.ok + 1
    local c = os.clock()          -- 每分钟一行统计（有活儿才写）
    if not S.logAt then S.logAt = c elseif c - S.logAt >= 60 then
        out("[耗时] 一帧一项（定时活儿错开）：60 秒做了 %d 次，顺延 %d 次（其中让开发包帧 %d），等太久照做 %d 次",
            S.n.ok, S.n.defer, S.n.send, S.n.forced)
        S.logAt, S.n = c, { ok = 0, defer = 0, send = 0, forced = 0 }
    end
    return true
end

-- §82.4 驱动的后一半：发包。startDriver 在驱动之后的下一帧调；帧率 ≤ 30 没有空帧时，下一次驱动之前先补上。
-- 全局字段（主代码块 local 已满 200 个）
function NET.sendStep()
    if not NET.sendDue then return end
    NET.sendDue = false
    NET.sendFno = PROF and PROF.fno      -- 12-03：这一帧是发包帧（定时活儿让开这一帧，SPREAD）
    if ST.travel then return end            -- 切图冻结中不碰游戏对象
    local p1 = getP1()
    if valid(p1) then netSend(p1, now()) end
end

local function netStep()
    local p1 = getP1()
    if not valid(p1) then return end
    local tn = now()
    REL.poll()
    netRecv(p1, tn)
    netJudge(p1, tn)
    if TRAINING then
        TRAINING.step(tn)
        if TRAINING.infinite("hp") and NET.judgeHp then NET.judgeHp = hpOf(p1) end
    end
    -- 2026-11-05：以前每 2 次发一包（驱动又只有 15.6 次 / 秒，对面只收到 7.8 帧 / 秒）。现在每次都发，约 30 包 / 秒
    -- §82.4：ST.SPLIT 时发包挪到下一帧（NET.sendStep），和收包 / 驱动替身错开，单帧不再一口气做完
    if NET.sampleStep then NET.sampleStep(p1, tn) end      -- 12-08 配装采样挪出发包帧，在这里按名额一项一项刷新
    if ST.SPLIT then NET.sendDue, NET.sendDueFno = true, PROF and PROF.fno
    else NET.sendFno = PROF and PROF.fno; netSend(p1, tn) end

    -- 远端数据 1 秒内新鲜才驱动，避免旧文件把替身钉在过期位置
    local pup = puppet()
    local fresh = NET.pos and tn - NET.lastRecvAt < 1.0
    if not REP.on and valid(pup) and fresh then
        if not NET.driving then setBraking(pup, true); NET.driving = true end
        NET.drive(p1, pup, tn)
    elseif NET.driving then
        NET.driving = false
        AIR.queue, AIR.launched = {}, false
        if valid(pup) then setBraking(pup, false) end
        out("远端数据中断，替身停止跟随（共收包 %d，事件 %d，丢事件 %d）", NET.rx, NET.evIn, NET.evLost)
    end
    if fresh and ST.ticks % 150 == 0 then
        -- v0.9.5 实测：统计行还按旧的 deflect 计数，精防/普通防御一直显示 0，改按新类型
        out("网络 | 收包 %d 事件 %d 丢事件 %d 跟随误差 %.0f 瞬移 %d | 我判定 中%d 精防%d 普防%d 空%d | 对方回报 中%d 精防%d 普防%d 空%d",
            NET.rx, NET.evIn, NET.evLost, NET.lastErr or -1, ST.snaps or 0,
            NET.judged.hit or 0, NET.judged.parry or 0, NET.judged.block or 0, NET.judged.miss or 0,
            NET.applied.hit or 0, (NET.applied.parry or 0) + (NET.applied.deflect or 0), NET.applied.block or 0,
            NET.applied.miss or 0)
        if (NET.suppressed or 0) > 0 then out("      已掐掉替身的本机受击/破防动作 %d 次", NET.suppressed) end
        ANIM.report()
        if FIREK then FIREK.report() end      -- §243 真技能 / 画面兜底分开计数
        PRED.report()      -- §104
    end
    if fresh and ST.ticks % 300 == 150 then LAT.report() end      -- v0.27.0 每 10 秒一行延迟统计
end

-- §223 驱动替身的这一帧（以前写在 netStep 里）。观战的两个替身也走这里（PEER.run 里，p1 = 另一个替身，不判定），
-- 对战时 p1 = 玩家1。§223.2 起观战连位置 / 跑步 / 朝向也走这里（drivePuppet / NPM，观战一律严格跟随），和对战完全同一份
function NET.drive(p1, pup, tn)
    local pt = os.clock()
    NET.ruleScope(true)     -- 12-02：这一拍驱动里规则只问一次
    -- v0.23.3 锁定：用户 2026-11-04"我躲开之后它锁不到我，一直向着空气连"。对方在他那边锁定着我（lk=1）时，他的招式由
    -- 他的游戏追着我打；替身在这边没有目标，只会照包里的朝向直直砍出去。所以：替身的锁定目标设成我（让游戏自己的
    -- 追踪生效），出招期间（ATK_HOLD 秒）朝向也不用包里的，而是每帧对准我
    local lockKey = pathOf(pup) .. (NET.rlk and "|1" or "|0")
    if ST.lockSetKey ~= lockKey then
        ST.lockSetKey = lockKey
        local okL = setLockTarget(pup, NET.rlk and p1 or nil)
        -- §132 替身的瞄准组件（火枪等按它找目标）也跟着：对方锁你 → 锁你（你的锁定点每驱动一次放到你胸口，ZMX.step）；
        -- 不锁 → 撤掉（§119 原来只在不锁时撤、锁的时候只有召唤才锁）
        local tcP = LO.targetingComp(pup)
        if tcP then
            if NET.rlk then ZMX.p1Lock(true, "对方锁定你"); ZMX.tcLock(tcP) else LO.tcStop(tcP) end
        end
        out("替身锁定目标 → %s（%s）", NET.rlk and "玩家1（对方锁定着你）" or "无", okL and "写入成功" or "写入失败")
    end
    local spec = PEER.on
    local yaw = NET.yaw
    if NET.rlk and ST.pupAtkAt and tn - ST.pupAtkAt < ATK_HOLD then
        local a = try("pup loc", function() return pup:K2_GetActorLocation() end)
        local b = try("p1 loc", function() return p1:K2_GetActorLocation() end)
        if a and b then
            yaw = math.deg(math.atan(b.Y - a.Y, b.X - a.X))
            -- 诊断：上一帧对准的朝向有没有被招式自己的转向盖掉（差很多 = 要换办法，比如动作扭曲目标）
            local cur = yawOf(pup)
            if cur and ST.lockAim and (not ST.lockLogAt or tn - ST.lockLogAt > 1.0) and (ST.lockLogs or 0) < 30 then
                local d = math.abs((cur - ST.lockAim + 180) % 360 - 180)
                ST.lockLogAt, ST.lockLogs = tn, (ST.lockLogs or 0) + 1
                out("替身出招对准你：上一帧要的朝向 %.0f，实际 %.0f（差 %.0f°%s），包里的朝向 %.0f",
                    ST.lockAim, cur, d, d > 20 and "，被招式转向盖掉了？" or "", NET.yaw)
            end
            ST.lockAim = yaw
        end
    else
        ST.lockAim = nil
    end
    pt = NET.pt("·驱·锁定朝向", pt)
    local tgt, why = LAT.target(tn)                                 -- v0.27.0 追外推后的位置
    if NPM.readMode(tn) == "net" then           -- §128.1 全程跟网络位置：出招 / 受击时也外推，急转 / 没时间戳不外推
        local age = LAT.age(LAT.peerTs, tn)
        -- §436.2 我在观战：不按包龄往前推（看的人不需要"预测对方现在在哪"，推了对方一停替身就冲出去再拉回），
        -- 只从收到包起推 WATCH_EXTRA 秒补两包之间的空当
        local watch = NPM.watching()
        NPM.extraMax = watch and NPM.WATCH_EXTRA or nil
        NPM.setTarget(pup, NET.pos, NET.vel, watch and (NET.lastRecvAt or tn) or NPM.stamp(tn, age),
            why == "急转" or why == "急停" or not age, AIR.rair,
            NET.rtrv == true and tn - (NET.rtrvAt or -100) < NPM.TRV_HOLD)     -- §436 对方在爬墙 / 翻越：高度也跟
        local a = NPM.aim(tn)
        tgt = { X = a.X, Y = a.Y, Z = NET.pos.Z }
    end
    pt = NET.pt("·驱·外推目标", pt)
    NET.lastErr = drivePuppet(pup, tgt, NET.vel, yaw)
    pt = NET.pt("·驱·摆位移动", pt)
    DGE.step(pup, tn)          -- §118 替身闪避方向跟对方一样
    DDIR.step(pup, tn)         -- §421 挂上的闪避方向标签到时撤回
    pt = NET.pt("·驱·闪避方向", pt)
    INF.step(pup, tn)          -- §160 替身的冰冻 / 点燃 / 中毒…跟对方一样（本机自己积出来的撤掉）
    pt = NET.pt("·驱·异常状态", pt)
    AIR.step(p1, pup, tn)      -- v0.24.2 对方在空中 → 替身起跳；排队的空中招
    pt = NET.pt("·驱·空中", pt)
    HOV.watchPuppet(pup, tn, AIR.rair == true)   -- §99 对方在地上替身却往下掉 / 被引擎藏起 → 悬空、重新显示
    pt = NET.pt("·驱·悬空检查", pt)
    LAT.step(tn)               -- v0.27.0 追帧：等替身开始播这招的蒙太奇
    pt = NET.pt("·驱·追帧", pt)
    ANIM.step(tn)              -- §100 放成功却没换动作：重放 / 直接播
    pt = NET.pt("·驱·补播动作", pt)
    if DIAG and DIAG.PDX then pcall(DIAG.PDX.step, tn) end      -- §229.5 红光直接播的子弹按时间生成
    if TAGD then pcall(TAGD.step, tn) end    -- §249 状态对比：到点前只比一个时间戳，排过才做事
    pt = NET.pt("·驱·诊断", pt)
    if not spec then
        ULT.step(p1, tn)       -- 大招资源诊断
        pt = NET.pt("·驱·大招资源", pt)
    end
    CHG.step(p1, pup, tn)      -- §92 蓄力松手、输入和专项维护
    pt = NET.pt("·驱·大招蓄力", pt)
    LUTE.step(pup, tn)         -- §430 破阵曲：替身自己进了循环、对方没在按 → 收招
    ZMX.step(pup, tn)          -- §119 紫冥剑实验（只在替身刚放 DB 时读）
    if LDASH.pend then pcall(LDASH.step, tn) end      -- §448 移商换羽：到点扫一次子弹
    if LDR.pend then local okR, eR = pcall(LDR.step, pup, tn); if not okR then out("§479 移商换羽补红音刃出错：%s", tostring(eR)) end end
    if YYE.pend or YYE.rel then local okY, eY = pcall(YYE.step, pup, tn); if not okY then out("§479.1 偃月刀大招提前收招出错：%s", tostring(eY)) end end
    pt = NET.pt("·驱·影武专项", pt)
    -- 替身的架势在本机保持满值：破防应由对方判定，不能被我本机的刀打出来（v0.9.5 日志里有本机 BreakEscape）
    if ST.ticks % 10 == 0 then
        local mx, cur = attrOf(pup, "Shachi_Max"), attrOf(pup, "Shachi")
        ST.pupShMax = mx                                                  -- §357 每帧补杀气（TOUCH.keepShachi）用，省得每帧读上限
        if mx and cur and cur < mx and not (AISYNC and AISYNC.ownShachi()) then setAttr(pup, "Shachi", mx) end   -- §353 本地 AI 交手中不补
        -- §113 暗源同理：对方放成功了才会发来，替身自己不在铃铛回复，以前打几局就耗光、影之武装放不出来
        local smx, scur = attrOf(pup, "SpiritShadow_Max"), attrOf(pup, "SpiritShadow")
        if smx and scur and scur < smx and not (NET.rai and TRAINING and TRAINING.allowed()) then setAttr(pup, "SpiritShadow", smx) end
    end
    pt = NET.pt("·驱·补杀气暗源", pt)
    protectPuppet(pup)
    pt = NET.pt("·驱·保护", pt)
    -- v0.16.0 配装同步：对方的攻击属性写进替身；替身被本机玩家换装带偏就重装对方武器
    -- v0.23.7 替身在放对方的影之武装（EDGE_HOLD 秒内）：攻击力乘 PvP 系数，放完恢复（LO.apply 里乘）
    -- §86 再乘房间的伤害倍率（对局中用开局时定下的）
    LO.rescale(pup, tn)        -- §106 再乘武器平衡系数（族 / 单招）
    pt = NET.pt("·驱·攻击力", pt)
    local dressAt = pt
    if ST.ticks % 15 == 0 then
        LO.guard(pup)
        pt = NET.pt("·配装·防带偏", pt)
    end
    if ST.ticks % 8 == 0 then
        local okD, errD = pcall(LO.dress, pup, spec and getP1() or p1)      -- 第二个参数是本机玩家（换装后核对它没被带偏）
        if not okD and errD ~= LO.dressErr then LO.dressErr = errD; out("!! 替身换装出错：%s", tostring(errD)) end
        pt = NET.pt("·配装·换装", pt)
    end
    if ST.ticks % 15 == 7 then
        local okP, errP = pcall(LO.syncPas, pup)
        if not okP and errP ~= LO.pasErr then LO.pasErr = errP; out("!! 替身被动同步出错：%s", tostring(errP)) end
        pt = NET.pt("·配装·被动同步", pt)
    end
    if ST.ticks % 15 == 11 then
        local okW, errW = pcall(LO.syncWge, pup)
        if not okW and errW ~= LO.wgeErr then LO.wgeErr = errW; out("!! 替身武器效果同步出错：%s", tostring(errW)) end
        NET.pt("·配装·武器效果", pt)
    end
    pt = NET.pt("·驱·定期配装", dressAt)
    -- v0.9.17 / §239 替身战斗状态：原先尝试 ActorStateComponent 恒 false；§239 改走 ASC 施加 GE_InBossFight（赋予 CharacterState.InCombat.Boss）
    if ST.ticks % 30 == 3 and not LO.chaosOff() then
        pcall(LO.ensureCombat, pup)
    end
    pt = NET.pt("·驱·战斗状态", pt)
    if NET.reequipIn then
        NET.reequipIn = NET.reequipIn - 1
        if NET.reequipIn <= 0 then
            NET.reequipIn = nil
            local w = ST.pupWeapon
            ST.pupWeapon, NET.wTried = nil, nil      -- 强制下一包重新装备远端武器
            out("暗杀拦截后重新给替身装武器（之前 %s）", tostring(w))
        end
    end
    -- 血量只听对方：本机掉的血补回对方回报的值（v0.9.10 实测：被校正成 600 后本机三刀砍死）
    local c = hpOf(pup)
    if c and c > 0 and NET.remoteHp and NET.remoteHp > 0 then
        local want = TOUCH.localCur(NET.remoteHp)                -- §207 / §301
        if c < want - 1 then
            TOUCH.harvest(pup, tn, c)                            -- §357 写回去之前先把这次掉血记成碰到
            setAttr(pup, "Health", want)
            if not PEER.on then ST.pupHpSeen = want end
        end
    end
    pt = NET.pt("·驱·血量", pt)
    TOUCH.distStep(p1, pup, tn)                                  -- §357 落空诊断（只在本地 AI、出招 3 秒内）
    pt = NET.pt("·驱·落空诊断", pt)
    NET.ruleScope(false)
end


-- ============================================================ M0：状态 / dump / 实验
local PROBE = BASEPARTS.load("probe", { ST = ST, VERSION = VERSION, G = G,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end, hpOf = function(...) return hpOf(...) end, attrOf = function(...) return attrOf(...) end,
    factionName = function(...) return factionName(...) end, montageOf = function(...) return montageOf(...) end })

-- ============================================================ 让替身不能被暗杀（v0.9.21）
-- v0.9.20 读出处决条件表：Execution 通道里 Execution.Type.Stealth（暗杀）的 TargetIgnoredTags 含
--   AI.State.Combat、CharacterState.Forbid.StealthExecuteTarget、CharacterState.CanNotBeExecuted、CharacterState.Unselectable、
--   CharacterState.Stand.Invulnerable、CharacterState.Dead、CharacterType.AI.Boss …（目标有其一就不能被暗杀）
-- 而 Execution.Type.Combat（普通处决）的忽略表里没有 Forbid.StealthExecuteTarget —— 它只禁暗杀，最理想。
-- 方案 A（F2，零风险）：状态机能切就切（TryActivateNewState 单标签参数）
-- 方案 B（F4）：施加 /PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealth —— 名字表：TargetTagsGameplayEffectComponent +
--   CharacterState.CanNotBeExecuted + Health_Min（同时锁血）。用 ASC:BP_ApplyGameplayEffectToSelf(类, 等级, 空上下文)；
--   UE 源码里空上下文由函数内部 MakeEffectContext 补上。代价：CanNotBeExecuted 也禁普通处决（普通处决本来还没做同步）
local GE_LOCKHEALTH = "/PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealth"

local function noStealthByState()
    local pup = puppet()
    if not valid(pup) then out("!! 先按 F12 造替身"); return end
    local sc = stateComp(pup)
    out("== 方案 A：状态机 == 之前 %s", tagReport(pup))
    for _, t in ipairs(NO_STEALTH_TAGS) do
        local tag = { TagName = FName(t) }
        local okC, can = pcall(function() return sc:CanActivateNewState(tag) end)
        local okT, r = false, nil
        if okC and can then okT, r = pcall(function() return sc:TryActivateNewState(tag) end) end
        out("  %s：CanActivateNewState=%s TryActivateNewState=%s", t, okC and tostring(can) or "调用失败",
            (okC and can) and (okT and tostring(r) or "调用失败") or "（没试）")
    end
    out("  之后 %s", tagReport(pup))
end

-- v0.9.24 实测：LoadAsset 加载成功 → 施加后 CanNotBeExecuted false→true，整局再没触发暗杀（无暗杀按钮）。
-- v0.9.25：每秒检查一次，新替身自动施加一次（每个替身最多试 3 次，失败间隔 5 秒）；F2 保留手动
local function startNoStealthLoop()
    if type(LoopInGameThreadWithDelay) ~= "function" then return end
    LoopInGameThreadWithDelay(1000, function()
        pcall(function()
            if ST.travel then return end    -- 切图冻结中（MAPGO.freeze）
            local pup = puppet()
            if not valid(pup) or ST.bareTest then return end
            local key = tostring(pathOf(pup))
            local g = ST.noStealth
            if not g or g.key ~= key then g = { key = key, tries = 0, at = 0, done = false }; ST.noStealth = g end
            if g.done or g.tries >= 3 or os.time() - g.at < 5 then return end
            g.tries, g.at = g.tries + 1, os.time()
            g.done = noStealthByGE(pup, "自动 第" .. g.tries .. "次") and true or false
        end)
    end)
end

-- 主脚本之后会把下面这些换成计时包装（PROF.wrap），换完同步过来，段里自己调用时也走包装（和搬出来之前一样）
PARTSYNC = PARTSYNC or {}; PARTSYNC["base_m0"] = function(k, v) if k == "protectPuppet" then protectPuppet = v end end
return protectPuppet, fixPuppetLockPoint, REL, netStep, PROBE, startNoStealthLoop
end
