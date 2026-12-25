-- base_peer.lua —— 从 main.lua 原样搬出来的一段：§223.8 / §229 / §456 木桩 / §223 观战替身（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local VERSION, ROOT, NET_DIR, REC_DIR, ST, NET, MATCH, out = P__.VERSION, P__.ROOT, P__.NET_DIR, P__.REC_DIR, P__.ST, P__.NET, P__.MATCH, P__.out
local G, pathOf, valid, try, getP1PC, getP1, puppet, now = P__.G, P__.pathOf, P__.valid, P__.try, P__.getP1PC, P__.getP1, P__.puppet, P__.now
local attrOf, hpOf, setAttr, montageOf, setYaw, setBraking, mapName, fileWrite = P__.attrOf, P__.hpOf, P__.setAttr, P__.montageOf, P__.setYaw, P__.setBraking, P__.mapName, P__.fileWrite
local fileReadKV, RECM, isAttackAbility, playNamed, suppressLocalReact, AIR, fixPuppetLockPoint, REL = P__.fileReadKV, P__.RECM, P__.isAttackAbility, P__.playNamed, P__.suppressLocalReact, P__.AIR, P__.fixPuppetLockPoint, P__.REL
local M4, bind = P__.M4, P__.bind
-- ============================================================ §223.8 鬼魅闪身诊断（只读） / §229 替身放不出红光反击 / 鬼魅闪身
-- 全局表（最外层 local 已经很多，不再加）
-- §342 招式伤害统计（base_dstat.lua；面板页 "dstat"，在本地 AI 那两页里进）
-- §352 本地 AI 按真人那套：我还在放的招（act=）、替身挨打 / 被控（pst=）（base_aisync.lua）
AISYNC = BASEPARTS.load("aisync", { out = function(...) return out(...) end, NET = NET, ST = ST, G = G, isAttackAbility = isAttackAbility,
    dummyStay = function() return TRAINCTX ~= nil and TRAINCTX.stay() end,     -- §456 木桩什么时候报 trainPos=
    attrOf = function(...) return attrOf(...) end })      -- §353 psq=：替身本机杀气
-- §469 召唤物动作同步（base_summonsync.lua）：挨打方发 smn=、召唤方把自己的召唤物当木偶播
SMSYNC = BASEPARTS.load("summonsync", { out = function(...) return out(...) end, NET = NET, ST = ST, G = G, NET_DIR = NET_DIR,
    attrOf = function(...) return attrOf(...) end,
    summon = function() return SUMMON end,
    inMatch = function() return NET.fighting() or MATCH.state == "cd" end,
    -- 我是挨打方：要报的召唤物（替身召出来的）和它们的招式号。对决 = 对手那个替身那份；多人房非对决 = 不发（nil）；旧版 1v1 = 全局那份
    oppSummons = function()
        local mp = BASEHOOK.mp
        if mp and mp.duelOppSummons then
            local m, a = mp.duelOppSummons()
            if m then return m, a end
        end
        if mp and mp.inMp and mp.inMp() then return nil end
        return SUMMON.mine, SUMMON.arm
    end,
    -- 这个是不是哪个替身的召唤物（对决里每个对手一份 SUMMON）
    otherSummon = function(path)
        local mp = BASEHOOK.mp
        local set = mp and mp.peerSummonPaths and mp.peerSummonPaths()
        return set ~= nil and set[path] ~= nil
    end,
    -- 旧版 1v1：替身也刚放召唤、这个离替身更近 → 先别认成我的
    pupArmNear = function(a, p1, tn)
        if not (ST.summonArmAt and tn - ST.summonArmAt < SUMMON.WINDOW) then return false end
        local pup = puppet()
        if not (valid(pup) and valid(p1)) then return false end
        local u = try("smsync a", function() return a:K2_GetActorLocation() end)
        local b = try("smsync pup", function() return pup:K2_GetActorLocation() end)
        local c = HERE and HERE.loc(p1) or try("smsync p1", function() return p1:K2_GetActorLocation() end)     -- §520 1b
        if not (u and b and c) then return false end
        return (u.X - b.X) ^ 2 + (u.Y - b.Y) ^ 2 < (u.X - c.X) ^ 2 + (u.Y - c.Y) ^ 2
    end,
    unlock = function(a, why) return LO.removeGE(a, "/PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealth.GE_LockHealth_C", why) end })
SMSYNC.step = PROF.wrap("替身·召唤物同步", SMSYNC.step)
DSTAT = BASEPARTS.load("dstat", { out = function(...) return out(...) end, NET = NET, G = G,
    touchTotal = function(id) return (TOUCH.dmg and TOUCH.dmg[id]) or (TOUCH.lingerDmg and TOUCH.lingerDmg[id]) end })     -- §342.4 T / 颜色模块里经 EXTCTX 现取（这里的 T / COL_* 是 nil）
TRAINUI = BASEPARTS.load("training_ui", {
    command = function(...) local X = EXTCTX; if X and X.netuiCmd then return X.netuiCmd(...) end end,
    training = function() return TRAINING end, now = function() return now() end,     -- §456 木桩页的无限 HP；拖动条计时
    status = function() return NET.rtrainUnsupported end })
TRAINCTX = {}
function TRAINCTX.roomScope()
    local X = EXTCTX
    local lb = X and X.NETUI and X.NETUI.lobby or {}
    local known = lb.mode ~= nil and lb.mode ~= ""
    local ranked = lb.mode == "ranked" or lb.rk == "1"
    return { enabled = known and not ranked, training = known and not ranked, ranked = ranked }
end
function TRAINCTX.scope()
    local mp = BASEHOOK.mp
    if mp and mp.inMp and mp.inMp() and mp.trainingScope then return mp.trainingScope() end
    local X = EXTCTX
    local lb = X and X.NETUI and X.NETUI.lobby or {}
    local ai = lb.mode == "ai" and lb.rk ~= "1" and NET.rai ~= false
    return { kind = "local_ai", enabled = ai, training = ai, ranked = not ai, authoritative = true,
        spectator = false, localSlot = 1, session = ai and ("ai:" .. tostring(MATCH.id or 0)) or nil }
end
function TRAINCTX.emptyBreak(pup)
    if not (TRAINING and TRAINING.allowed() and NET.rdummy and MATCH.state == "fight"
        and NET.rtrainChi == "empty" and not NET.rtrainAiChi) then
        TRAINCTX.emptyBreakToken = nil
        return
    end
    if not valid(pup) then return end
    local token = tostring(MATCH.id) .. ":" .. tostring(MATCH.round) .. ":" .. pathOf(pup)
    if TRAINCTX.emptyBreakToken == token then return end
    TRAINCTX.emptyBreakToken = token
    setAttr(pup, "Shachi", 0)
    local ok = RECM.activateOnPuppet(pup, "GA_Hun_BreakEscape_C", NET.sub, "木桩空杀气破防")
    if not ok then out("木桩空杀气：本轮破防技能未激活，不重复强制播放") end
end
-- ============================================================ §456 木桩（用户 11-26 新功能单）
-- 木桩的杀气以替身为准（psq=，§353）。替身在你游戏里并没有真的举架势挡下（替身没有输入，架势技能撑不住），
-- 普防是联机程序判的 → 游戏不扣替身杀气，杀气条一直满、格挡也永远不会被打破（"杀气完全看不见"）。
-- 普防结果回来时，最近 BLOCK_SEEN 秒里替身杀气没掉过（游戏自己没扣）就由模组扣 BLOCK_CHI（同联机程序 §353 之前的模型）；
-- 扣到 0 播破防（同"清空（破防）"那条路）。杀气锁满（无限杀气）时不扣
TRAINCTX.BLOCK_CHI, TRAINCTX.BLOCK_SEEN = 300, 0.6
function TRAINCTX.on() return NET.rdummy == true and TRAINING ~= nil and TRAINING.allowed() end
function TRAINCTX.blockChi(pup, tn)
    if not TRAINCTX.on() or NET.rtrainChi == "locked" or not valid(pup) then return nil end
    if not (AISYNC and AISYNC.ownShachi and AISYNC.ownShachi()) then return nil end
    if TRAINCTX.chiDropAt and tn - TRAINCTX.chiDropAt < TRAINCTX.BLOCK_SEEN then return "游戏已扣替身杀气" end
    local cur = attrOf(pup, "Shachi")
    if type(cur) ~= "number" then return nil end
    local after = math.max(0, cur - TRAINCTX.BLOCK_CHI)
    setAttr(pup, "Shachi", after)
    TRAINCTX.chiSeen, TRAINCTX.chiFloor = after, after
    if after <= 0 then
        local ok = RECM.activateOnPuppet(pup, "GA_Hun_BreakEscape_C", NET.sub, "木桩普防杀气打空")
        return string.format("木桩普防扣杀气 %.0f → 0，破防%s", cur, ok and "" or "（破防技能没激活）")
    end
    return string.format("木桩普防扣杀气 %.0f → %.0f", cur, after)
end
-- 每收一包（NET.recvOne）：① 记替身杀气什么时候掉过；② 杀气"损耗后不恢复"（trainChi=normal）：交手中只许往下走；
-- ③ 精纯杀气 / 暗源：无限 = 一直补满；N 个 = 每回合（换回合 / 改设置时）定成 N、之后不补（大招 / 影之武装用掉就没了）
function TRAINCTX.packet(pup, tn)
    if not (TRAINCTX.on() and valid(pup)) then TRAINCTX.chiFloor, TRAINCTX.chiSeen, TRAINCTX.resTok = nil, nil, nil; return end
    local cur = attrOf(pup, "Shachi")
    if type(cur) == "number" then
        -- §456.2 完美招架：替身没举架势也会被游戏按中招 / 普通格挡扣杀气（每刀约 300；11-26 实测 800 → 500 → 51 → 0 破防），
        -- 而一套连段只回一次"精防"结果、回来时杀气已经扣了。完美招架本来每刀都精防、不该掉杀气 → 交手中掉的杀气一律补回
        -- （包括被不可防御招打中那几下；木桩自己出招一般用精纯杀气 / 暗源，不吃杀气）
        if NET.rtrainGuard == "perfect" and MATCH.state == "fight" and TRAINCTX.chiSeen and cur < TRAINCTX.chiSeen - 0.5 then
            setAttr(pup, "Shachi", TRAINCTX.chiSeen)
            TRAINCTX.parryKept = (TRAINCTX.parryKept or 0) + 1
            if TRAINCTX.parryKept <= 5 then out("§456.2 木桩完美招架：游戏扣的杀气 %.0f → %.0f 补回（第 %d 次）", TRAINCTX.chiSeen, cur, TRAINCTX.parryKept) end
            cur = TRAINCTX.chiSeen
        end
        if TRAINCTX.chiSeen and cur < TRAINCTX.chiSeen - 0.5 then TRAINCTX.chiDropAt = tn end
        if NET.rtrainChi == "normal" and MATCH.state == "fight" then
            if TRAINCTX.chiFloor and cur > TRAINCTX.chiFloor + 0.5 then setAttr(pup, "Shachi", TRAINCTX.chiFloor); cur = TRAINCTX.chiFloor
            else TRAINCTX.chiFloor = cur end
        else TRAINCTX.chiFloor = nil end
        TRAINCTX.chiSeen = cur
    end
    TRAINCTX.resTok = TRAINCTX.resTok or {}
    for _, r in ipairs({ { "UltimateChargeCount", NET.rtrainUlt }, { "SpiritShadow", NET.rtrainSp } }) do
        local attr, want = r[1], r[2]
        local c, mx = attrOf(pup, attr), attrOf(pup, attr .. "_Max")
        if want == "normal" then
            TRAINCTX.resTok[attr] = nil      -- 11-26 AI 木桩 V2"通常"：不补也不定数，按游戏原样
        elseif type(c) == "number" and type(mx) == "number" and mx > 0 then
            if want == nil or want == "inf" then
                if c < mx then setAttr(pup, attr, mx) end
                TRAINCTX.resTok[attr] = nil
            else
                local n = math.min(tonumber(want) or mx, mx)
                local tok = tostring(MATCH.id) .. ":" .. tostring(MATCH.round) .. ":" .. tostring(want)
                if TRAINCTX.resTok[attr] ~= tok then
                    TRAINCTX.resTok[attr] = tok
                    if math.abs(c - n) > 0.01 then setAttr(pup, attr, n) end
                    out("§456 木桩%s：定成 %d 个（第 %s 回合，原来 %.0f，上限 %.0f）", attr == "SpiritShadow" and "暗源" or "精纯杀气", n, tostring(MATCH.round), c, mx)
                end
            end
        end
    end
end
-- 精纯杀气是有限个数时，替身放大招不再自动补 1 格（ULT.topUp）
function TRAINCTX.ultCapped() return TRAINCTX.on() and NET.rtrainUlt ~= nil and NET.rtrainUlt ~= "inf" end
-- §456 自动归位（用户 11-26）：准备后进入对局的那一下（第 1 回合倒计时）归位一次，之后不再归位
function TRAINCTX.returns(round) return NET.rdummy == true and NET.rtrainReturn ~= false and (round or 1) <= 1 end
-- 木桩站在游戏把它放的地方（不归位、不跟随）：除了第 1 回合倒计时（开了自动归位时）那一下，一直如此
function TRAINCTX.stay() return NET.rdummy == true and not (MATCH.state == "cd" and TRAINCTX.returns(MATCH.round)) end
TRAINING = BASEPARTS.load("training", { G = G, DSTAT = DSTAT, NET_DIR = NET_DIR,
    dummy = function() return NET.rdummy == true end,     -- §456
    T = function(a, b) local X = EXTCTX; return X and X.T and X.T(a, b) or a end,
    scope = TRAINCTX.scope,
    members = function()
        local mp = BASEHOOK.mp
        if mp and mp.inMp and mp.inMp() and mp.trainingMembers then return mp.trainingMembers() end
        return {}
    end,
    actors = function()
        local mp = BASEHOOK.mp
        if mp and mp.inMp and mp.inMp() and mp.trainingActors then return mp.trainingActors() end
        return { { actor = puppet(), kind = "ai" } }
    end,
    onConfig = function(cfg, wire)
        local X, s = EXTCTX, TRAINCTX.scope()
        if X and X.netuiCmd and s.kind == "local_ai" and s.authoritative then X.netuiCmd("aicfg", wire) end
    end })

DIAG = BASEPARTS.load("diag", { ST = ST, NET_DIR = NET_DIR, G = G,
    isAttackAbility = isAttackAbility, playNamed = playNamed, dge = function() return DGE end,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end, hpOf = function(...) return hpOf(...) end, montageOf = function(...) return montageOf(...) end })

-- ============================================================ §223 观战：两个替身各自完整走对战替身那一套
-- 用户 11-10："观战理论上就应该是两个替身完整的播放自己的事实状态。对战时候是一个替身一个自己"。
-- 对战替身收包（NET.recvOne）和驱动（NET.drive）的状态散在 NET / ST / LO 和各模块表里，只有一份（给唯一的对手用）。
-- 观战的每个替身一份：PEER.new 时把这些表的字段深拷一份；PEER.run 时把这一份换进去、跑完换回来（只换字段，表本身不换，
-- 函数里引用的还是同一张表）。跑的时候 PEER.on = true：不判定、不回报、不改攻击力；"你"（锁定、瞄准、光柱）= 另一个替身（PEER.tgt）。
-- 全局（主代码块 local 已满 200 个）
PEER = { on = false, cur = nil,
         MODS = { "NET", "AIR", "DGE", "DDIR", "INF", "CHG", "ANIM", "ZMX", "BOWN", "BOWAIM", "BOWEYE", "ULT", "PHEAL", "LAT", "PRED",
                  "NPM", "RMS", "SUMMON", "PUPFC" },
         -- ST / LO 太大、大部分是本机自己的：只换替身用的这些
         STK = { "ticks", "secondPC", "secondPawn", "pupAtkAt", "lockSetKey", "lockAim", "lockLogAt", "lockLogs", "pupEdgeAt",
                 "pupWeapon", "summonArmAt", "summonArmId", "lastPupAction", "abMap", "abMapKey", "pupHpSeen", "failN", "dashCd", "cutForNew",
                 "cancelForNew", "unarmForNew", "snapAlt", "dressForSwt", "armForNew", "alreadyOn", "swtDiag", "snapLockN",
                 "protectedFor", "reequipIn", "feed", "feedLeft", "inputOpenFor", "speedFor", "lagSince", "heldSnaps", "holdLogAt",
                 "snaps", "snapLogAt", "lockFixLogged", "pupOwnName", "pupOwnFrames", "pupFell", "chaosTry", "swtPin", "pupSig", "pupSigAt",
                 "yawSet", "yawSetAt", "pupAnim", "pupAnimFor", "pupMtAddr", "pupMtName", "lockLast" },
         -- 每帧那次（PEER.frame：喂摇杆、掐本机反应、锁定点、严格跟随）只用到这些
         STK_FRAME = { "ticks", "secondPC", "secondPawn", "feed", "feedLeft", "pupOwnName", "pupOwnFrames", "lockFixLogged",
                       "pupAnim", "pupAnimFor", "pupMtAddr", "pupMtName", "lockLast" },      -- 12-02 卡顿：每帧那次的缓存也按替身分开
         NETK_FRAME = { "driving", "suppressed", "assassBlocked", "reequipIn" },
         -- §223.6 LO 上每个替身各自的状态（审查：以前误放了 outfitOk / switchTo / fxOn 三个函数，换的时候被置 nil，
         -- 每个带 of= 的包收到一半就报错；还漏了 appliedKey / appliedAttKey）。名单按"LO 上运行时赋值、不是函数"的全部字段逐个定的：
         -- 常量（EDGE_SCALE / ZM_HEAL …）、按类 / 路径做键的缓存（edgeCache / sigCache / abIndex / geMiss / appc）、只限制日志条数的计数共用
         LOK = { "appliedAt", "appliedKey", "appliedAttKey", "atkDm", "atkScale", "dressed", "gaveTried", "guardAt", "has", "lastEdge",
                 "offKey", "stMain", "stOutfit", "stShachi", "switchBad", "switchOffAt", "swtHold", "wgeKey", "wgeFor", "wgeOn",
                 "wgePendingKey", "wgeRetryAt", "wgeRetryFrom",
                 "pasKey", "pasReportAt", "dressErr", "pasErr", "wgeErr", "outfitErr", "scaleWhy", "lvNote" },
         LO_INIT = { atkScale = 1.0 } }     -- 新替身那份的初值（其余 nil，代码里都按 "or {}" / "or 0" 用）

-- §223.6 保险：名单里混进了函数（换的时候会把函数置 nil）→ 去掉并记一行
-- （包在函数里：主代码块的 local 已满 200 个）
;(function()
    for _, pair in ipairs({ { "STK", ST }, { "STK_FRAME", ST }, { "LOK", LO } }) do
        local keep = {}
        for _, k in ipairs(PEER[pair[1]]) do
            if type(pair[2][k]) == "function" then out("!! PEER.%s 里的 %s 是函数，不能当状态换，已去掉", pair[1], k)
            else keep[#keep + 1] = k end
        end
        PEER[pair[1]] = keep
    end
end)()

PEER.ST = ST          -- tests/test_spec_peer.py 看对战那份 ST 有没有被动过
PEER.LOT = LO         -- tests/test_spec_peer.py 看 LO 上的函数有没有被换掉
-- 全局模块：换的时候直接把全局名字指向这个替身自己那张表（只放状态；函数经元表取原模块的），换回来再指回原表 ——
-- 不抄字段，换一次几微秒（11-10 第一版逐个抄 259 个字段，一次 1.2 毫秒，观战每秒 240 次 ≈ 280 毫秒，不能用）。
-- NET / AIR 是主代码块的 local（函数里是上值，换不了名字）：逐个换字段，不新建表
PEER.GLOB = { "DGE", "DDIR", "INF", "CHG", "ANIM", "ZMX", "BOWN", "BOWAIM", "BOWEYE", "ULT", "PHEAL", "LAT", "PRED", "NPM", "RMS", "SUMMON", "PUPFC" }
PEER.ORIG = {}
for _, n in ipairs(PEER.GLOB) do PEER.ORIG[n] = _G[n] end

-- F4a：换入换出的机制（tables / deep / fields / meta / swapIn / swapOut / hostNet / note / run / get）在 fornet_match.lua，装到这张表上；
-- 名单（GLOB / ORIG / STK / STK_FRAME / NETK_FRAME / LOK）和 PEER.new 里"对手相关的从头来"是影之刃零的，留在这里
FMATCH.peerInstall(PEER, { NET = NET, AIR = AIR, LO = LO, ST = ST })
-- 12-02 拆开计时：换进换出本身花多少（PEER.run 整个 − 里面收包 / 驱动 / 每帧 = 换的开销；NET / AIR 逐个字段换单独记）
if PROF and PROF.wrap then
    PEER.run = PROF.wrap("·替身换入换出总(PEER.run)", PEER.run)
    PEER.swapIn, PEER.swapOut = PROF.wrap("·换·进(NET/AIR)", PEER.swapIn), PROF.wrap("·换·出(NET/AIR)", PEER.swapOut)
end

-- 一个观战替身的一份状态。pup / ctl = 替身和它的 AI 控制器，tag = "A" / "B"
function PEER.new(tag, pup, ctl)
    local mods, skip = PEER.tables(), {}
    for _, v in pairs(_G) do if type(v) == "table" then skip[v] = true end end
    for _, m in pairs(mods) do skip[m] = true end
    skip[ST], skip[LO], skip[MATCH], skip[G] = true, true, true, true
    local st = { tag = tag, m = {}, st = { ticks = 0, secondPC = ctl, secondPawn = pup }, lo = {}, fired = 0, failed = 0,
                 save = { NET = {}, AIR = {}, st = {}, lo = {} } }
    for name, m in pairs(mods) do st.m[name] = PEER.deep(PEER.fields(m), {}, skip) end
    for _, n in ipairs(PEER.GLOB) do setmetatable(st.m[n], PEER.meta(PEER.ORIG[n])) end
    -- 对手相关的从头来：第一个包按"新连接"清计数（NET.recvOne），NET.sub 是替身自己的招式替代表
    local n = st.m.NET
    for _, k in ipairs({ "rab", "raccban", "rai", "raim", "raimAt", "rarm", "ratt", "rav", "rbar", "rbo", "rbrkAt", "rdead", "rdm",
                         "remoteHp", "remoteHpm", "reye", "rgd", "rlk", "rlvS", "rlvW", "rmap", "rnm", "rof", "rpas", "rsh", "rshm",
                         "rwc", "rwcCur", "rwcOff", "rwcPin", "rwcs", "rwge", "rzmb", "rvd", "rmt", "rarena", "rasp", "rrdy", "rquit", "rrly", "rStanceAt", "reequipIn",
                         "pos", "vel", "brkIn", "hrIn", "dfrIn", "mresIn", "medIn", "subIn", "lastHrAt", "lastHrTag",
                         "trvIn", "rtrv", "rtrvAt" }) do n[k] = nil end     -- 对方的（§436 trv= 场景动作）
    st.m.NPM.travFly, st.m.NPM.zOffAt, st.m.NPM.trav = nil, nil, nil       -- §436 这个替身自己的悬空 / 高度计时从头来
    n.lastSeq, n.lastRecvAt, n.driving, n.sub, n.wTried, n.rx, n.evIn, n.evLost = -1, -100, false, {}, nil, 0, 0, 0
    n.results, n.resId, n.resV, n.resAtk, n.remoteHp, n.rflag, n.rres = {}, 0, {}, {}, nil, {}, {}
    st.m.INF.r, st.m.INF.pup = nil, {}
    for _, k in ipairs(PEER.LOK) do st.lo[k] = PEER.LO_INIT[k] end
    if tag == "A" then PEER.host = st end      -- A = 主机那一路（主机下场时是第一位选手，房间规矩字段主机转发时换成了主机的）
    -- §528 红 / 蓝光钩子（§247 放大、§506 叠怪物版）以前只在 MATCH.autoCreate（旧版 1v1 / 本地 AI 的替身生成）里挂，
    -- 新版房间的替身走这里、从来不挂 → 一开游戏就进房间打（12-09 12:51 那次启动），整局都没有放大、没有怪物版。挂过一次就直接返回
    if ALS and ALS.ensure then pcall(ALS.ensure, "多人替身生成") end
    -- §533.1 多人 / 对决替身（tag "<编号>号"）生成时接一次输入（中途生成的替身等不到下一次倒计时）；观战替身（A / B）不判定，不接
    if tostring(tag):match("^%d+号") and BLK and BLK.tenAttach then
        local okT, msgT = pcall(BLK.tenAttach, pup)
        if msgT then out("§533.1 替身 %s 生成：接输入：%s", tostring(tag), okT and tostring(msgT) or ("出错 " .. tostring(msgT))) end
    end
    return st
end

function PEER.tgt()
    return PEER.on and PEER.cur and PEER.cur.tgt or getP1()
end

-- 观战代码用（tgt = 另一个替身）。收包 + 驱动一次换完：inbox = 上次以来攒下的包（同 netStep：先 netRecv 再驱动）
function PEER.recv(st, tgt, t, tn)
    st.tgt = tgt
    return PEER.run(st, function() NET.recvOne(tgt, tn, t) end)
end

function PEER.step(st, tgt, tn, inbox)
    st.tgt = tgt
    st.st.ticks = (st.st.ticks or 0) + 1
    local packetCount = inbox and #inbox or 0
    local started = PROF and PROF.on and not PEER.on and os.clock()
    local packetMs, driveMs
    if started then
        local parts = st.profileBuffer or {}
        for key in pairs(parts) do parts[key] = nil end
        st.profileBuffer, st.profileParts = parts, parts
    end
    local ok, err = PEER.run(st, function()
        local receiveAt = os.clock()
        for i = 1, packetCount do
            local okR, errR = pcall(NET.recvOne, tgt, tn, inbox[i])
            if not okR then out("!! 观战 %s 收包出错：%s", st.tag, tostring(errR)) end
        end
        if PROF and PROF.fin then PROF.fin("·替身收包(PEER)", receiveAt) end
        local driveAt = os.clock()
        if started then packetMs = (driveAt - receiveAt) * 1000 end
        PEER.driveNow(tgt, tn)
        if PROF and PROF.fin then PROF.fin("·替身驱动(PEER)", driveAt) end
        if started then driveMs = (os.clock() - driveAt) * 1000 end
    end)
    if started then
        local elapsed = (os.clock() - started) * 1000
        local parts = st.profileParts
        st.profileParts = nil
        -- 每个替身两秒最多一条；大尖峰即使撞到间隔也单列。
        if elapsed >= 30 and (elapsed >= 100 or started - (st.profileLogAt or -math.huge) >= 2) then
            st.profileLogAt = started
            local largest = {}
            for name, ms in pairs(parts) do
                if ms >= 0.5 then largest[#largest + 1] = { name, ms } end
            end
            table.sort(largest, function(a, b) return a[2] > b[2] end)
            local details = {}
            for i = 1, math.min(10, #largest) do
                details[i] = string.format("%s %.1f", largest[i][1], largest[i][2])
            end
            local first = packetCount > 0 and inbox[1]
            local last = packetCount > 0 and inbox[packetCount]
            out("[耗时] 替身回放尖峰 %s（帧 %d）：%.1f ms，收包 %.1f ms / %d 个（seq %s–%s），驱动 %.1f ms，其他 %.1f ms；分项 ms（有嵌套）：%s",
                tostring(st.tag), PROF.fno or 0, elapsed, packetMs or -1, packetCount,
                tostring(first and first.seq or "-"), tostring(last and last.seq or "-"), driveMs or -1,
                packetMs and driveMs and math.max(0, elapsed - packetMs - driveMs) or -1, table.concat(details, "，"))
        end
    end
    return ok, err
end

function PEER.drive(st, tgt, tn) return PEER.step(st, tgt, tn, nil) end

-- 12-08 §520 1d 攒包的两样（从多人 MP.peerQueue / peerStep 挪过来，多人 / 观战共用）：
-- PEER.push(箱, 包, 上限)：放进攒着的包里，超过上限扔最老的（逻辑停了——切图——时别一直攒）。返回箱子（没有就新建）
PEER.INBOX_CAP = 90
function PEER.push(box, p, cap)
    box = box or {}
    box[#box + 1] = p
    cap = cap or PEER.INBOX_CAP
    while #box > cap do table.remove(box, 1) end
    return box
end
-- PEER.newest(箱)：攒了好几个包时只留序号（seq）最大的那个（同序号取后来的）= 中间几个当丢了。
-- 包里的字段本来按"丢包也没事"设计（位置是最新值，出招 / 受击 / 结果都带序号或是最近几条的累计）。返回新箱子, 跳过几个。
-- 对决不用（对决逐个收，调用方自己判断）
function PEER.newest(box)
    if not box or #box <= 1 then return box, 0 end
    local best, bs = nil, nil
    for _, pk in ipairs(box) do
        local q = tonumber(pk.seq) or -1
        if not bs or q >= bs then best, bs = pk, q end
    end
    return { best }, #box - 1
end

function PEER.driveNow(tgt, tn)
    local pt = os.clock()
    local pup = puppet()
    pt = NET.pt("·替身·角色查找", pt)
    if valid(pup) and NET.pos and tn - (NET.lastRecvAt or -100) < 1.0 then
        if not NET.driving then setBraking(pup, true); NET.driving = true end      -- 同 netStep
        NET.drive(tgt, pup, tn)
    elseif NET.driving then
        NET.driving = false
        AIR.queue, AIR.launched = {}, false
        if valid(pup) then setBraking(pup, false) end
    end
    pt = NET.pt("·替身·基础驱动", pt)
    SUMMON.step(tgt, pup, tn)       -- 同 onTick：替身的召唤物跟着替身的阵营
    NET.pt("·替身·召唤物更新", pt)
end

-- 每帧（同 startFeedLoop 里替身的那几件）：喂摇杆、掐掉本机打出来的反应、锁定点跟着走、严格跟随放位置
function PEER.frame(st, tgt)
    st.tgt = tgt
    return PEER.run(st, PEER.frameNow, true)
end

-- 12-02 卡顿：st.lod = { react = N, follow = N, lock = N }（多人模块按"离我多远 / 是不是我锁定的 / 刚打过我"每 0.25 秒定，
-- 对决 / 观战两位选手不设 = 每帧全做）：这三件每 N 帧做一次。跳过的帧替身靠驱动时设的速度 + 摇杆自己走，不会停住
function PEER.frameNow()
    local st = PEER.cur
    local lod = st and st.lod
    local fc = 0
    if st then st.fc = (st.fc or 0) + 1; fc = st.fc end
    local function due(k) local n = lod and lod[k] or 1; return n <= 1 or fc % n == 0 end
    if (ST.feedLeft or 0) > 0 and ST.feed then
        ST.feedLeft = ST.feedLeft - 1
        local f = ST.feed
        if valid(f.pup) then pcall(function() f.pup:AddMovementInput(f.dir, f.scale, true) end) end
    end
    local fin = PROF and PROF.fin
    if due("react") then
        local t0 = os.clock()
        pcall(ST.rawReact or suppressLocalReact)
        if fin then fin("·替身压受击(PEER)", t0) end
    end
    if due("follow") then
        local t0 = os.clock()
        NPM.placed = nil
        pcall(NPM.frame)
        if fin then fin("·替身跟随(PEER)", t0) end
    end
    if due("lock") then
        local t0 = os.clock()
        pcall(ST.rawLock or fixPuppetLockPoint, NPM.placed)
        if fin then fin("·替身锁定点(PEER)", t0) end
    end
end

-- §141 观战：小键盘 * 换镜头（侧面中点 / 跟 A / 跟 B / 自由视角）。代码在 pbz_spec.lua；
-- 小键盘数字和 + - 是 PBZ_MC 的。包一层函数：主代码块的 local 已满 200 个
-- L3（docs/FORNET_LAYERS.md）：观战 / 多人是往基础联机包上加的 mod（mods\spec、mods\multi，各自提供服务 spec / multi = 构造函数）。
-- 基础联机包作为 mod 运行时，等全部 mod 装完（事件 4n.modsLoaded）再接上；老布局 / 测试照旧当场 require
ST.underMods = FORNET and FORNET.modsys and FORNET.modsys.DIR and FORNET_BASE ~= nil or false
function ST.whenMods(fn) if ST.underMods then FORNET.on("4n.modsLoaded", fn) else fn() end end
function ST.optMk(svc, file)
    if ST.underMods then
        local mk = FORNET.use(svc)
        if type(mk) == "function" then return true, mk end
        return false, "mod " .. svc .. " 没装 / 没启用"
    end
    local ok, mk = pcall(require, file)
    if not ok then ok, mk = pcall(dofile, (((FORNET or {}).GAME_DIR or (ROOT .. "/Scripts")) .. "/" .. file .. ".lua")) end
    return ok, mk
end
-- L3：观战是往基础联机包上加的 mod（mods\spec）：自己构造、自己订阅 BASEHOOK 的事件（pbz_spec.lua 的 SP.attach）。
-- 基础联机包只提供"驱动替身 / 藏角色要用的上下文"（服务 pvp.driverCtx），不再按名字调观战。老布局 / 测试（没有 mod 机制）在这里当场接上
BASEX = BASEX or {}
function BASEX.driverCtx()
    return { out = out, ST = ST, MATCH = MATCH, G = G, activate = RECM.activateOnPuppet, isAttack = isAttackAbility,
                loadRecording = RECM.loadRecording, recDir = REC_DIR, LO = LO,
                replayable = RECM.replayable, playNamed = playNamed, netCmd = M4.cmd, readKV = fileReadKV, writeFile = fileWrite,
                rulesFile = NET.RULES_FILE, flash = M4.flash, NET = NET, safePlace = M4.safePlace,
                -- §223 观战的两个替身各自完整走对战替身那一套（PEER）
                peer = PEER,
                spreadOk = function(name) return SPREAD.ok(name) end,     -- 12-08 §520 1c 观战的定时活儿也排一帧一项（老基础包没有 = 照旧每到点就做）
                world = WORLD, loop = LOOP and LOOP.start, cam = CAM, selfHide = SELFHIDE,     -- 12-08 §521 包 2（老基础包没有 = nil，观战退回自己的）
                pool = PUPPOOL, barClaim = BARCLAIM, ohTag = OHTAG, roomKeep = ROOMKEEP,     -- 12-08 §522 包 3（老基础包没有 = nil，观战退回自己的）
                mapGo = function() local p1 = getP1(); if M4.mapgo.check(p1) == "ok" then M4.mapgo.go(p1, true) end end,
                -- §168.5 观战也走游戏传送：离主机多远（米）、同图传到主机身边、是不是在传送中
                hostDist = function() return M4.mapgo.dist(getP1()) end,
                toHost = function() return M4.mapgo.toHost(getP1(), true) end,
                -- 观战者收的包不走 NET.recvOne，lobbyStep 不调 MAPGO.step（11-09 实测：传到了，观战一直不开）：这里替它确认到达
                -- §168.6 屏幕中间的提示（观战者连着时联机面板的状态行不显示，用对局外提示那一块）
                notice = function(title, sub, sec)
                    MATCH.toast = { rows = { { c = title, col = COL_ORANGE, size = 1.3 }, sub and { c = sub, col = COL_LABEL } or nil }, till = now() + (sec or 2.0) }
                end,
                travelling = function()
                    if ST.travel then return true end
                    local p1, pd = getP1(), M4.mapgo.pending
                    if pd and valid(p1) and (pd.done or (not pd.same and mapName(p1) == pd.map)) then M4.mapgo.step(p1, mapName(p1)) end
                    return M4.mapgo.pending ~= nil
                end }
end
if not ST.underMods then
    local ok, mk = pcall(require, "pbz_spec")
    if not ok then ok, mk = pcall(dofile, (((FORNET or {}).GAME_DIR or (ROOT .. "/Scripts")) .. "/pbz_spec.lua")) end
    if ok and type(mk) == "function" then
        ST.spec = mk(BASEX.driverCtx())
        local S = FORNET and FORNET.modsys
        ST.spec.attach({ on = BASEHOOK.on, ask = BASEHOOK.on, bind = bind, me = "spec",
                         activity = (S and S.acquire) and { acquire = function(k) return S.acquire("spec", k) end, release = function(k) return S.release("spec", k) end, owner = S.holder } or nil,
                         panelOpen = function() return M4.panelOpen() end, multi = function() return BASEHOOK.mp end })
    else
        out("!! 加载 pbz_spec.lua 失败，观战：%s", tostring(mk))
    end
end
-- L5：多人 / 对决对局的占用锁（owner = multi）。没有 mod 机制（老布局 / 测试）只记日志。
-- 离开房间（会话 role=none）时兜底放开（对局中掉线不一定走得到 onMatchEnd）
function ST.mpLock(on, what)
    local S = FORNET and FORNET.modsys
    if not (S and S.acquire) then out("对局占用锁：%s", what); return end
    if on then
        local ok, who = S.acquire("multi", "match")
        ST.mpLockHeld = ok and true or nil
        out("对局占用锁：%s，%s", what, ok and "已占" or ("没占上（" .. tostring(who) .. " 占着），照常开"))
    elseif ST.mpLockHeld then
        S.release("multi", "match"); ST.mpLockHeld = nil
        out("对局占用锁：%s，已放开", what)
    end
end
-- 12-08 §520 1a 留住的资源（替身武器配置 / 效果类 / 蒙太奇）只在离开房间（下面）和换世界（main.lua M4.forgetWorld）时放：
-- 同一个房间里下一局还要用同一批（每局都放的话开局又同步读一遍，12-08 那局开局 881 ms），上限见 pbz_game_keep.lua
BASEHOOK.on("base.session", function(was, kv)
    if ST.mpLockHeld and (kv and kv.role or "none") == "none" then ST.mpLock(false, "离开房间") end     -- 多人房 connected 不一定是 1（换房主时 role 也会变），只认离开
    if HERE and (kv and kv.role or "none") == "none" and was and was ~= "none" then HERE.releaseKept("离开房间") end     -- §520 1a
    if MATCH.uiSync then MATCH.uiSync("联机会话变化") end     -- §260 兜底：离开房间 / 换房主 / 掉线时重算一次（幂等）
end)
-- 多人混战 / 2v2 单机原型（pbz_multi.lua）：小键盘 / 开关、小键盘 . 换模式（观战原型以前用这两个键，现在没绑）。
-- 文件不在（发布包不带）就不绑。包一层函数：主代码块的 local 已满
-- L5：多人是往基础联机包上加的 mod（mods\multi）：自己构造、自己订阅 BASEHOOK 的事件（pbz_multi.lua 的 MP.attach）。
-- 基础联机包只提供构造用的上下文（服务 pvp.multiCtx）；老布局 / 测试（没有 mod 机制）在这里当场接上
function BASEX.multiCtx()
    return { out = out, ST = ST, MATCH = MATCH, G = G, activate = RECM.activateOnPuppet, LO = LO, prof = PROF.wrap,
                profNote = PROF.note,      -- 12-03 慢帧统计的子项（只进这一帧的分项）
                -- 12-03 这一帧是不是发包帧（这一帧已经发过，或者前面帧留下的待发这一帧要补）；12-08 改用基础包 SPREAD 的判断
                isSendFrame = function() return SPREAD.isSendFrame() end,
                spreadOk = function(name) return SPREAD.ok(name) end,     -- 12-08 一帧一个名额（基础包共用，里武林的 heavyOk 走这里）
                -- 12-08 §520 包 1：各玩法共用的机制（老基础包没有这些字段 = nil，玩法退回自己原来的做法）
                sendBlocked = function() return SPREAD.sendBlocked() end,       -- 1c 这一帧要不要整帧让开发包（不连续让两帧）
                here = function() return HERE.get() end, myMap = function() return HERE.myMap() end,     -- 1b 同一帧只读一次
                peerPush = PEER.push, peerNewest = PEER.newest,                  -- 1d 攒包：上限 / 只收最新
                lod = LOD,                                                       -- 1e 替身分档 + 按帧率自动开关
                -- 12-08 §521 包 2（老基础包没有 = nil，玩法退回自己的）：世界代号 / 登记 / 共享扫描 / 地图块数；报错去重限频；每帧循环；分项计时；
                -- 观战镜头 / 藏自己 / 等地面（CAM / SELFHIDE，base_cam.lua）
                world = WORLD, errlog = ERRLOG and ERRLOG.new, loop = LOOP and LOOP.start,
                profScope = PROF and PROF.scope, cam = CAM, selfHide = SELFHIDE,
                -- 12-08 §522 包 3（老基础包没有 = nil，玩法退回自己的）：替身池 / 锁定点（传替身）/ Boss 血条认领 / 头顶条 / 低血补满·在线超时 /
                -- 连按两次 / 跟到房主 / 名单
                pool = PUPPOOL, fixLockPoint = function(l, pup, rec, comp) return (ST.rawLock or fixPuppetLockPoint)(l, pup, rec, comp) end,
                barClaim = BARCLAIM, ohTag = OHTAG, roomKeep = ROOMKEEP, press2 = PRESS2, followHost = FOLLOWHOST, roster = ROSTER,
                -- 12-08 §523 包 4（老基础包没有 = nil，玩法退回自己的）：m:ss / 角度折算、脱困恢复操作（对决 / 多人房面板以后也能用）
                tools = TOOLS, fixControl = CTRLFIX and CTRLFIX.restore,
                cmd = function(c, extra) local X = EXTCTX; if X and X.netuiCmd then X.netuiCmd(c, extra) end end,
                T = function(zh, en) local X = EXTCTX; return (X and X.T) and X.T(zh, en) or zh end,
                specOn = function() return ST.spec and ST.spec.on end, ppOn = function() return M4.ppOn() end,   -- PP 是 M4 里的 local，这里看不到（11-10 实测报 nil）
                spec = function() return ST.spec end, session = function() return MATCH.session end,     -- 多人混战 ②b：借观战的收包驱动；会话里的 mp= / mpid=
                mpDead = M4.mpDead, fallDown = M4.fallDown, safePlace = M4.safePlace,      -- ②d 倒下判定 / 倒地动作（1v1 那套）
                -- 11-17 跨地图去房主那里（旧版 MAPGO 那套游戏传送）；mapLabel = 游戏里的地名
                goToMap = function(map, pos, yaw, same) return M4.mapgo.goToPeer(map, pos, yaw, same) end,
                version = VERSION,     -- 11-17 房间里比各人的版本
                arnRefresh = function(why) ARN.refresh(nil, why) end,     -- 11-17 对决开战点光柱
                mapLabel = function(map, pos) return M4.mapgo.label(map, pos) end,
                readKV = fileReadKV, writeFile = fileWrite, mpFile = NET_DIR .. "/mp.txt",     -- ②d 多人房间设置（人数 / 命数 / 时限）
                hasAi = function() local X = EXTCTX; local N = X and X.NETUI; return N and N.lobby and N.lobby.hasai == "1" end,
                aiLevel = function() local X = EXTCTX; local N = X and X.NETUI; return tonumber(N and N.lobby and N.lobby.ailevel) end,
                lobbyErr = function() local X = EXTCTX; local N = X and X.NETUI; return N and N.lobby and N.lobby.err or "" end,     -- 联机程序拒绝 / 断开的原因（只留 10 秒）
                tenAttach = function(pup) return BLK and BLK.tenAttach and BLK.tenAttach(pup) end,     -- §533.1 倒计时给每个替身接输入（张力会话）
                myAtkInfo = function() local id = NET.myAtkId or 0; return id, NET.myAtkAt or 0, NET.evName and NET.evName[id] end,
                -- §357 我最近这一招的技能还挂在我身上（还在放）：多人房 AI 掉血归属用，起手慢 / 后段才打到的招不再过了 0.6 秒就不算
                myAtkLive = function() local n = NET.evName and NET.evName[NET.myAtkId or 0]; return n ~= nil and NET.prevAbs ~= nil and NET.prevAbs[n] ~= nil end,
                -- §538 这个替身还在放攻击招吗（true / false / nil 读不到）：房主按 AI 编号报给联机程序里的多人房 AI（mpab=）
                attackBusy = function(pup) if not (AISYNC and AISYNC.attackBusy) then return nil end return AISYNC.attackBusy(pup) end,
                calcTouch = function(id, d, tn, prevDmg, capKey) return TOUCH.calc(id, d, tn, true, prevDmg, true, capKey) end,
                flushTouchCap = function(capKey, dmg) if AIF and AIF.flush then AIF.flush(capKey, dmg) end end,
                -- ②d 多行提示（排名）：rows = { { 文字, "title" | "me" | "row" [, 字号] }, … }
                toast = function(rows, sec)
                    local r = {}
                    for i, x in ipairs(rows) do
                        r[#r + 1] = { c = x[1], col = x[2] == "title" and COL_ORANGE or x[2] == "me" and COL_GREEN or COL_WHITE, size = x[3] or (i == 1 and 1.3 or nil) }     -- 11-15 第三项 = 字号（结算人多时变小）
                    end
                    MATCH.toast = { rows = r, till = now() + (sec or 3.0) }
                end,
                notice = function(title, sub, sec)
                    MATCH.toast = { rows = { { c = title, col = COL_ORANGE, size = 1.3 }, sub and { c = sub, col = COL_LABEL } or nil }, till = now() + (sec or 2.0) }
                end,
                -- §291 多人房间规则接线与生命周期
                recvRules = NET.recvRules,
                adoptHostRules = NET.adoptHostRules,
                restoreLocalRules = NET.restoreLocalRules,
                rulesSnapshot = NET.rulesSnapshot,
                rulesClear = NET.rulesClear,
                rulesBegin = function(phase, why, first, tn) return NET.rulesBegin(nil, phase, why, first, tn) end,
                rulesEnd = function(why) return NET.rulesEnd(nil, why) end,
                rulesRespawn = function() return NET.rulesRespawn(nil) end,
                wbanGateMulti = WBAN.gateMulti,
                -- L5：多人 / 对决对局开打占"对局"、结束放开（独立玩法据此不开局；1v1 照旧，见 BASEHOOK.take）
                onMatchStart = function(mid) ST.mpLock(true, "多人对局 mid=" .. tostring(mid) .. " 开始") end,
                onMatchEnd = function(mid, why)
                    ST.mpLock(false, "多人对局 mid=" .. tostring(mid) .. " 结束（" .. tostring(why) .. "）")
                end,
                arnLock = function() ARN.lock() end,
                arnUnlock = function(why) ARN.unlock(why) end,
                getArena = function()
                    local p1 = getP1()
                    if not valid(p1) then return nil end
                    local sp = ARN.fromSaved(p1)
                    if not sp then return nil end
                    local s = ARN.saved
                    if not (s and s.x and s.y and s.z) then return nil end
                    -- §307 D1：多给朝向 / 地图（对决定场地、判同图）
                    return { cx = tonumber(s.x), cy = tonumber(s.y), cz = tonumber(s.z), radius = tonumber(sp.d) or 400.0,
                             yaw = tonumber(s.yaw) or 0.0, map = s.map }
                end,
                setYaw = setYaw,
                setControlRotation = function(pitch, yaw, roll)
                    pcall(function() getP1PC():SetControlRotation({ Pitch = pitch or -10.0, Yaw = yaw, Roll = roll or 0.0 }) end)
                end,
                -- 新版 1v1 对决（pbz_duel.lua）额外服务钩子
                loadDuel = function(c, base)
                    local okD, mkD = ST.optMk("duel", "pbz_duel")     -- L3：mod 布局下由多人 mod 提供服务 duel
                    return (okD and type(mkD) == "function") and mkD(c, base) or nil
                end,
                relSend = function(...) return REL.send(...) end,
                barMode = function() return NET.barMode() end,      -- §295 对手血条档位（2 血量+杀气 / 1 只显示血 / 0 不显示）
                -- §295 观众上限 = 观战 / 排队人数上限。§312 实测：这里（文件末尾块）看不见面板段的 local NETUI，以前恒为 nil →
                -- 面板一直显示 4、点一下永远改成 6；经全局 EXTCTX 拿
                maxSpec = function() local X = EXTCTX; local N = X and X.NETUI; return tonumber(N and N.lobby and N.lobby.maxspec) end,
                rfpPeer = function(v) if not PEER.on then RFP.onPacket(v, now()) end end,
                smnPeer = function(t, tn) if SMSYNC then SMSYNC.setPeer(t.smv); SMSYNC.recv(t.smn, tn) end end,     -- §469 对决：对手包里的 smv= / smn=     -- §295 对决：选手按对手包里的 rfp= 比（房主当观众时没有房主的）
                myRfp = function() return RFP and RFP.wire and RFP.wire() or "-" end,     -- §299 "局号:指纹"，不在对局里是 "-"
                -- §307 D6：对决 cd / fight 的清理照旧版 enter() 补齐（只对我自己；替身不在 ST.secondPawn 里）。
                -- 都用 pcall 包，失败记日志，不让一处挂不上把整个对决阶段卡住。
                cdStart = function(p1)
                    if not valid(p1) then return end
                    if HLFX then
                        local ok, err = pcall(HLFX.clearFx, "对决回合倒计时")
                        if not ok then out("!! §307 对决回合倒计时清特效失败：%s", tostring(err)) end
                    end
                    local okS, errS = pcall(SHIELD.sweep, p1, "对决回合倒计时")
                    if not okS then out("!! §307 对决回合倒计时清拙壁盾失败：%s", tostring(errS)) end
                    local okU, errU = pcall(G.standUp, p1)
                    if not okU then out("!! §307 对决回合倒计时站起失败：%s", tostring(errU)) end
                    local okR, errR = pcall(G.refill, p1)
                    if not okR then out("!! §307 对决回合倒计时补满失败：%s", tostring(errR)) end
                    -- 验收改：main.lua 里没有 ctx（原来写成 ctx.cdStart，进对决倒计时就报错、RT.cdStart 根本没调）
                    local okC, errC = pcall(RT.cdStart, p1)
                    if not okC then out("!! §307 对决 RT.cdStart 失败：%s", tostring(errC)) end
                end,
                fightStart = function(p1)
                    if not valid(p1) then return end
                    local okF, errF = pcall(RT.fightStart, p1)      -- 验收改：同上，不是 ctx.fightStart
                    if not okF then out("!! §307 对决 RT.fightStart 失败：%s", tostring(errF)) end
                    local okR, errR = pcall(G.refill, p1)
                    if not okR then out("!! §307 对决开打补满失败：%s", tostring(errR)) end
                    local okB, errB = pcall(RT.begin, p1)
                    if not okB then out("!! §307 对决 RT.begin 失败：%s", tostring(errB)) end
                    local okP, errP = pcall(PCB.on, p1, "对决回合开打")
                    if not okP then out("!! §307 对决战斗状态挂不上：%s", tostring(errP)) end
                end,
                pcbOff = function(why)
                    local p1 = getP1()
                    if not valid(p1) then return end
                    local ok, err = pcall(PCB.off, p1, why or "对决结束")
                    if not ok then out("!! §307 对决撤战斗状态失败：%s", tostring(err)) end
                end,
                wbanSelf = function()
                    local m = WBAN.selfCheck()
                    if m then return m[1], m[2] end
                end,
                rfpOverride = function()
                    -- §307 D4：多人实例（pbz_multi）手里有对决 / 多人的准确值（多人时限用对局里收到的 RULE.tl）；
                    -- 没有实例时退回本文件按 cfg 算的版本
                    local sm = BASEHOOK.mp
                    if sm and sm.rfpOverride then
                        local v = sm.rfpOverride()
                        if v then return v end
                    end
                    return NET.duelRfpOverride()
                end,
                unshield = function(p1) return RT.unshield(p1) end,
                deadHp = DEAD_HP,
                bestOf = NET.bestOf,
                boCfg = function() return NET.boCfg end,
                boSet = function(n) NET.boSet(n) end,
                boNext = NET.boNext,
                tlCfg = function() return NET.resCfg.tl end,
                tlSet = function(n) NET.resSet("tl", n) end,
                tlNext = function(n) return NET.resNext("tl", n) end,
                resText = NET.resText,
                toWin = NET.toWin,
                tlLimit = RT.limit,
                rdyTimeout = function()
                    -- §309（11-14 实测）：FORNET.ask 返回两个值（答案、谁答的），直接塞进 tonumber 就成了 tonumber(答案, "spec")
                    -- → 报错，准备超时变 0："[0s]"、刚叫号就"准备超时且无人可替补，已暂停轮换"。只取第一个值
                    local r = tonumber((BASEHOOK.ask("base.rdyto")))        -- 观战 mod 的排队规矩（rdyto）；没装观战按 10 秒
                    return (r and r > 0) and r or 10
                end,
                hostRulesKv = function()
                    -- §293.1 按状态包同一套键表生成（以后加的规则键自动带上，不用再改这里）
                    local parts = { "bar=" .. tostring(NET.barCfg), "bo=" .. tostring(NET.boCfg), "dm=" .. tostring(NET.dmCfg), "ab=" .. tostring(NET.abCfg) }
                    for _, k in ipairs(NET.FLAG_KEYS) do parts[#parts + 1] = (NET.FLAG_WIRE[k] or k) .. "=" .. tostring(NET.flagCfg[k]) end
                    for _, k in ipairs(NET.RES_KEYS) do parts[#parts + 1] = k .. "=" .. tostring(NET.resCfg[k]) end
                    parts[#parts + 1] = "accban=" .. tostring(NET.accBanCfg or "")
                    parts[#parts + 1] = "cfgh=" .. tostring(CFG.wire())      -- §295 房主当观众时不发状态包：数值表哈希也得经这里给，选手才会来要表
                    for _, k in ipairs(WBAN.KINDS) do parts[#parts + 1] = k .. "=" .. tostring(WBAN.cfg[k] or "") end
                    return table.concat(parts, ";")
                end }
end
if not ST.underMods then
    local ok, mk = ST.optMk("multi", "pbz_multi")
    if ok and type(mk) == "function" then
        BASEHOOK.setMp(mk(BASEX.multiCtx()))
        if BASEHOOK.mp.attach then BASEHOOK.mp.attach({ on = BASEHOOK.on, ask = BASEHOOK.on, bind = bind, panelOpen = function() return M4.panelOpen() end }) end
    else
        out("没有多人（%s），跳过", tostring(mk))
    end
end
-- X1 扩展包（docs/EXTENSIONS.md）：扫 ext\<名>\，沙箱里跑 init.lua；没有目录就只多一页"无扩展"。包一层函数：主代码块的 local 已满
ST.ext = (function()
    local ok, mk = pcall(require, "fornet_ext")     -- F5：扩展包框架归 fornet（以前 pbz_ext.lua）
    if ok and FORNET and FORNET.adopt then mk = FORNET.adopt("fornet_ext", mk) end     -- F6：实例登记到宿主（FORNET.mods）
    if not ok then ok, mk = pcall(dofile, ROOT .. "/Scripts/fornet_ext.lua") end
    if not (ok and type(mk) == "function") then out("没有 fornet_ext.lua（扩展包），跳过：%s", tostring(mk)); return nil end
    local X = EXTCTX     -- 面板那段导出的 T / netuiCmd / NETUI / 颜色（那些是它的 local，这里看不见）
    if not X then out("!! EXTCTX 没定义（面板那段没跑到？），扩展包跳过"); return nil end
    local okM, ext = pcall(mk, { out = out, ROOT = ROOT, T = X.T, CONSENT = CONSENT, PREF = PREF, VERSION = VERSION, COL = X.COL,
                                 readKV = fileReadKV, writeFile = fileWrite, netuiCmd = X.netuiCmd, flash = X.netuiFlash,
                                 transport = function() local r = (X.NETUI.lobby or {}).route; return (r == "bridge" or r == "bridgewait") and "bridge" or "udp" end })     -- F4c-2："bridge" = 经扩展包的桥接 DLL   -- lb.route 同 netRouteName
    if not okM then out("!! fornet_ext.lua 初始化失败：%s", tostring(ext)); return nil end
    local okS, e = pcall(ext.scan)
    if not okS then out("!! 扩展包扫描出错：%s", tostring(e)) end
    return ext
end)()
if CONSENT and CONSENT.betaSweep then pcall(CONSENT.betaSweep) end     -- 11-15 内测包（有 beta_defaults.txt）：已登记的同意项默认同意；后登记的打开面板时再过一遍
-- v0.18.6：回车 / Esc 只在游戏内输入框打开时有用（确定 / 取消），平时直接忽略
-- 11-14 快速点击：左键钩子只记"按下了一次"（面板关着时不记），哪个按钮被点由面板每拍按悬停判断（fornet_ui.lua guiClicked）。注册不上只记日志
do
    local okL, errL = pcall(function()
        if Key.LEFT_MOUSE_BUTTON == nil then error("没有 Key.LEFT_MOUSE_BUTTON") end
        bind(Key.LEFT_MOUSE_BUTTON, function() if BASEUI.lmbDown then BASEUI.lmbDown() end end, "联机面板 左键", true)
    end)
    if not okL then out("!! 左键钩子注册不上（%s），联机面板只靠 IsPressed 判断点击", tostring(errL)) end
end
for _, kb in ipairs({ { "PAGE_UP", "up" }, { "PAGE_DOWN", "down" }, { "END", "ok" }, { "RETURN", "enter" }, { "ESCAPE", "esc" } }) do
    bind(Key[kb[1]], function()
        -- §342 面板关着、对手是木桩：End = 招式伤害统计清零（面板开着照旧是确定；平时面板关着 End 什么都不做）
        -- §342.4 这里在 M4 闭包外，看不见面板段的 local NETUI（11-16 前写成 NETUI.open = 每按 End 报错、连面板确定都没了），走 EXTCTX
        if kb[2] == "ok" and NET.rdummy and DSTAT then
            local X = EXTCTX
            if not (X and X.NETUI and X.NETUI.open) then DSTAT.reset("End", now()); return end
        end
        M4.netui(kb[2])
    end, "联机面板 " .. kb[2], true)
end



end
