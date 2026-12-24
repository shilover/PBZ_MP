-- base_oppbar.lua —— 从 main.lua 原样搬出来的一段：对手血条 + §406 破军冲锋减伤（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local NET_DIR, REC_DIR, PLACE_DIST, ST, NET, MATCH, abilitiesOf, out = P__.NET_DIR, P__.REC_DIR, P__.PLACE_DIST, P__.ST, P__.NET, P__.MATCH, P__.abilitiesOf, P__.out
local G, pathOf, valid, try, rawProp, short, sameObj, getP1 = P__.G, P__.pathOf, P__.valid, P__.try, P__.rawProp, P__.short, P__.sameObj, P__.getP1
local puppet, attrOf, hpOf, setAttr, ascOf, factionComp, factionValue, factionName = P__.puppet, P__.attrOf, P__.hpOf, P__.setAttr, P__.ascOf, P__.factionComp, P__.factionValue, P__.factionName
local montageByName, playOn, tagsOf, facePlayer, placeInFront, stateComp, removePuppet, createPuppet = P__.montageByName, P__.playOn, P__.tagsOf, P__.facePlayer, P__.placeInFront, P__.stateComp, P__.removePuppet, P__.createPuppet
local findMonster, montages, pupAction, RECM, PROBE, M4 = P__.findMonster, P__.montages, P__.pupAction, P__.RECM, P__.PROBE, P__.M4

local function readExecConditions()
    out("========== 处决条件表 ==========")
    local p1, pup = getP1(), puppet()
    for _, e in ipairs({ { "玩家1", p1 }, { "替身", pup } }) do
        local sc = stateComp(e[2])
        if valid(sc) then
            out("[步骤] %s GetCurrentStates(out 数组)", e[1])
            local arr = {}
            local ok, r = pcall(function() return sc:GetCurrentStates(arr) end)
            out("  调用%s，返回 %s", ok and "成功" or ("失败 " .. tostring(r)), tostring(r))
            PROBE.dumpAny("  " .. e[1] .. " 当前状态(out)", arr)
            if type(r) == "table" then PROBE.dumpAny("  " .. e[1] .. " 当前状态(返回)", r) end
            for _, t in ipairs({ "CharacterState.InCombat", "CharacterState.Native.Focusing", "Targeting.Target.Combat",
                                 "CharacterState.Native.Attitude.Jogging" }) do
                local okC, c = pcall(function() return sc:CanActivateNewState({ TagName = FName(t) }) end)
                out("  %s CanActivateNewState(%s) = %s", e[1], t, okC and tostring(c) or "调用失败")
            end
        end
    end
    local wc = rawProp(p1, "Character Weapons Component")
    local gc = valid(wc) and rawProp(wc, "GlobalConfig") or nil
    if valid(gc) then
        out("[步骤] 全局配置 GetExecutionConditions(out Map)")
        local m = {}
        local ok, r = pcall(function() return gc:GetExecutionConditions(m) end)
        out("  调用%s，返回 %s", ok and "成功" or ("失败 " .. tostring(r)), tostring(r))
        PROBE.dumpAny("  条件表(out)", m)
        if type(r) == "table" then PROBE.dumpAny("  条件表(返回)", r) end
    end
    out("========== 处决条件表结束 ==========")
end

local function deepDump()
    out("========== 深度 dump ==========")
    local p1, pup = getP1(), puppet()
    for _, e in ipairs({ { "玩家1", p1 }, { "替身", pup } }) do
        if valid(e[2]) then
            PROBE.dumpAttrs(e[2], e[1])
            local tags = tagsOf(e[2])
            out("[%s] 当前标签(%d): %s", e[1], tags and #tags or -1, tags and table.concat(tags, " ") or "-")
            local abs = abilitiesOf(e[2])
            if abs then
                out("[%s] 技能 %d 个:", e[1], #abs)
                for i, a in ipairs(abs) do out("    [%d] %s", i, a.name) end
            end
        end
    end
    PROBE.weaponProbe()
    out("-- 阵营函数签名 --")
    for _, f in ipairs({ "GetFactionRelation", "GetFactionRelationWithTag", "SetFactionRelationOverride",
                         "SetFaction", "GetCurrnetFaction" }) do
        PROBE.dumpFnParams("/Script/SGameCombatSystem.FactionComponent:" .. f)
    end
    out("========== dump 结束 ==========")
end

local ENEMY = "Faction.Enemy"

local function makeHostileQuiet()
    local pup, p1 = puppet(), getP1()
    local fc = factionComp(pup)
    if not valid(fc) then out("!! 替身没有阵营组件"); return end
    local ok, err = pcall(function() return fc:SetFaction({ TagName = FName(ENEMY) }) end)
    local rel = "?"
    pcall(function() rel = tostring(factionComp(p1):GetFactionRelation(pup)) end)
    out("替身阵营 -> %s（SetFaction %s%s）；玩家1→替身 关系=%s（2=敌对）",
        factionName(pup), tostring(ok), ok and "" or (" " .. tostring(err)), rel)
end

-- v0.10.12 曾靠"每局重建第二玩家"让游戏补满药瓶；v0.13.0 改独立角色后不再有这个副作用，每局开始不再重建
MATCH.rebuildPuppet = nil
-- §238 对手替身生成 / 收起 = 对手连上 / 断开（换图后重新生成也算）：开战点标记跟着（事件，不轮询）
-- §247 红光 / 蓝光出招提示放大 ×3（钩子在 pbz_game.lua E.alertScaleHook）。替身生成时挂（那时技能蓝图肯定加载了），挂上一次就不再挂；
-- net/alert_scale_off.txt 存在 = 不放大（已挂的钩子不撤，只关开关）。全局表：main.lua 顶层 local 已满
-- §506 net/alert_mon_off.txt 存在 = 替身红蓝光不叠怪物版（默认叠，带怪物音效）
ALS = { OFF = NET_DIR .. "/alert_scale_off.txt", MON_OFF = NET_DIR .. "/alert_mon_off.txt" }
function ALS.ensure(why)
    local f = io.open(ALS.OFF, "r")
    G.ALERT.on = f == nil
    if f then f:close() end
    local fm = io.open(ALS.MON_OFF, "r")
    if G.ALERT.MON then G.ALERT.MON.on = fm == nil end
    if fm then fm:close() end
    if G.ALERT.MON and G.ALERT.MON.on and G.alertMonLoad and why ~= "模组加载" then pcall(G.alertMonLoad) end   -- 模组刚加载时引擎可能还没好，等替身生成再读
    if not G.ALERT.on and not (G.ALERT.MON and G.ALERT.MON.on) then return end
    if G.ALERT.hooked then return end
    local ok, r, info = pcall(G.alertScaleHook)
    if not ok then out("!! §247 出招提示放大挂钩子出错（%s）：%s", why, tostring(r))
    elseif not r then out("§247 出招提示放大（%s）：%s，下次替身生成再试", why, tostring(info)) end
end
MATCH.autoCreate = function(...)
    local r = table.pack(createPuppet(...))
    local ok, err = pcall(ARN.onOpponent, true)
    if not ok then out("!! 开战点标记出错：%s", tostring(err)) end
    pcall(ALS.ensure, "替身生成")
    return table.unpack(r, 1, r.n)
end
pcall(ALS.ensure, "模组加载")      -- 游戏里重载脚本时蓝图已加载，直接挂上；刚开游戏还没加载就等替身生成
MATCH.autoRemove = function(...)
    local r = table.pack(removePuppet(...))
    local ok, err = pcall(ARN.onOpponent, false)
    if not ok then out("!! 开战点标记出错：%s", tostring(err)) end
    return table.unpack(r, 1, r.n)
end

-- 对练期间替身不能死：血量低于 30% 就补满（掉血仍会照常记进日志）
local function keepPuppetAlive()
    local pup = puppet()
    if not valid(pup) then return end
    if NET.driving then return end   -- 联网时替身血量以对方回报为准，不自动补满
    local c = hpOf(pup)
    local m = attrOf(pup, "Health_Max")
    if c and m and c > 0 and c < m * 0.3 then
        setAttr(pup, "Health", m)
        out("替身血量 %.0f < 30%%，补满到 %.0f", c, m)
    end
end

local function makeHostile()
    local pup, p1 = puppet(), getP1()
    if not valid(pup) then out("!! 先按 F12 造替身"); return end
    out("===== 替身改敌对 =====")
    out("改前: 玩家1=%s 替身=%s", factionName(p1), factionName(pup))
    PROBE.relationProbe(p1, pup, "改前 玩家1→替身")
    local mon = valid(ST.testMonster) and ST.testMonster or findMonster()
    local vm = mon and factionValue(mon) or nil
    out("参照怪物: %s 阵营=%s", short(pathOf(mon)), mon and factionName(mon) or "?")
    if vm == nil then out("!! 场景里没找到怪物，先按 F12 生成一只"); return end
    local fc = factionComp(pup)
    local ok, err = pcall(function() return fc:SetFaction(vm) end)
    out("SetFaction -> %s %s", tostring(ok), ok and "" or tostring(err))
    out("改后: 替身=%s", factionName(pup))
    PROBE.relationProbe(p1, pup, "改后 玩家1→替身")
    PROBE.relationProbe(pup, p1, "改后 替身→玩家1")
    PROBE.relationProbe(mon, p1, "对照 怪物→玩家1")
    placeInFront(pup, PLACE_DIST)
    out("===== 完成：试试锁定替身、砍它，看日志有没有 [替身] ★ 血量 =====")
end

-- v0.6 实测按名字筛出来的前几个是 AM_Hun_Attack_Failed / *_HD_Attacker* 这类交互动画，不是真攻击；
-- 改成优先用你录制里出现过的 *_Attack_* 动画
local function attackCandidates()
    if ST.atkList and #ST.atkList > 0 then return ST.atkList end
    local list, seen = {}, {}
    for _, f in ipairs(RECM.loadRecording(REC_DIR .. "/last.txt") or {}) do
        if f.m:find("_Attack_") and not seen[f.m] then seen[f.m] = true; list[#list + 1] = f.m end
    end
    if #list > 0 then
        out("攻击动画候选 %d 个（来自最近录制）: %s", #list, table.concat(list, ", "))
    else
        montageByName("")
        for n in pairs(montages() or {}) do
            if n:match("^Hun_.+_Attack_[AB]+_Montage$") then list[#list + 1] = n end
        end
        table.sort(list)
        out("攻击动画候选 %d 个（没有录制，按 Hun_*_Attack_A/B 筛）", #list)
    end
    ST.atkList = list
    return list
end

local function testMontageAttack()
    local pup = puppet()
    if not valid(pup) then out("!! 先按 F12"); return end
    local list = attackCandidates()
    if #list == 0 then out("!! 没有候选动画"); return end
    ST.atkIdx = ST.atkIdx % #list + 1
    local name = list[ST.atkIdx]
    placeInFront(pup, 200.0)
    facePlayer(pup)
    local asset = montageByName(name)
    local r = asset and playOn(pup, asset)
    if r then pupAction(name, string.format("①a 动画 %d/%d 时长%.2fs", ST.atkIdx, #list, r))
    else out("!! 播放失败: %s", name) end
end

local function testAbility()
    local pup = puppet()
    if not valid(pup) then out("!! 先按 F12"); return end
    if not ST.abList then
        -- 只挑普攻连段（GA_Hun_<武器>_A/AA/B... _C），别去激活被动、处决、复活这类技能
        ST.abList = {}
        for _, a in ipairs(abilitiesOf(pup) or {}) do
            if a.name:match("^GA_Hun_%w+_[AB]+_C$") then ST.abList[#ST.abList + 1] = a end
        end
        local names = {}
        for _, a in ipairs(ST.abList) do names[#names + 1] = a.name end
        out("替身普攻技能 %d 个: %s", #ST.abList, table.concat(names, " "))
    end
    if #ST.abList == 0 then out("!! 替身没有可激活技能"); return end
    ST.abIdx = ST.abIdx % #ST.abList + 1
    local a = ST.abList[ST.abIdx]
    placeInFront(pup, 200.0)
    facePlayer(pup)
    local asc = ascOf(pup)
    local ok, r = pcall(function() return asc:TryActivateAbilityByClass(a.cls, true) end)
    pupAction(a.name, string.format("①b 技能 %d/%d 返回=%s", ST.abIdx, #ST.abList, ok and tostring(r) or ("错误 " .. tostring(r))))
end

local function spawnTestMonster()
    local p1 = getP1()
    local mon = findMonster()
    if not (valid(p1) and valid(mon)) then out("!! 场景里没有可复制的怪物"); return end
    local world = try("world", function() return p1:GetWorld() end)
    local cls = try("mon class", function() return mon:GetClass() end)
    local loc = try("p1 loc", function() return p1:K2_GetActorLocation() end)
    local rot = try("p1 rot", function() return p1:K2_GetActorRotation() end)
    if not (world and cls and loc and rot) then return end
    local r = math.rad(rot.Yaw)
    local pos = { X = loc.X + math.cos(r) * 400.0, Y = loc.Y + math.sin(r) * 400.0, Z = loc.Z + 50.0 }
    local a = try("spawn monster", function() return world:SpawnActor(cls, pos, rot) end)
    ST.testMonster = a
    ST.watch.mon = {}
    out("对照怪: %s 阵营=%s 血量=%s", short(pathOf(a)), factionName(a), tostring((hpOf(a))))
end

-- v0.17.7 斩马刀吸血比例实测（排查用，临时绑 F12）。说明里写着吸血"对人偶、金身、幻体无效"，替身大概被当成其中之一，
-- 所以先在单机打怪量出"怪掉多少血、我回多少血"，PvP 里再按对方回报的伤害由模组给自己补。
-- 怪用 Phantom Pact 的 cmd.txt：spawnenemy BP_Monster_MaleThug_Sword_Blue 300。每按一次走一步，血量变化看 [玩家1] / [对照怪] ★ 行
LO.ZM_STEPS = { "准备", "GA_Hun_ZhanMa_SWT_C", "GA_Hun_ZhanMa_A_C", "GA_Hun_ZhanMa_AA_C", "GA_Hun_ZhanMa_AAA_C",
                "GA_Hun_ZhanMa_AAAA_C", "GA_Hun_ZhanMa_AB_C", "GA_Hun_ZhanMa_B_C" }
function LO.zmProbe()
    local p1 = getP1()
    if not valid(p1) then return end
    LO.zmStep = (LO.zmStep or 0) % #LO.ZM_STEPS + 1
    local step = LO.ZM_STEPS[LO.zmStep]
    local mon = valid(ST.testMonster) and ST.testMonster or nil
    if step == "准备" or not mon then
        -- 离我最近的怪
        local best, bestD = nil, 1e12
        local a = try("zm loc", function() return p1:K2_GetActorLocation() end)
        for _, m in ipairs(FindAllOf("PBZCharacter") or {}) do
            if valid(m) and not sameObj(m, p1) and not sameObj(m, ST.secondPawn) and (hpOf(m) or 0) > 0 then
                local b = try("zm m", function() return m:K2_GetActorLocation() end)
                local d = (a and b) and ((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) or 1e12
                if d < bestD then best, bestD = m, d end
            end
        end
        ST.testMonster, ST.watch.mon = best, {}
        mon = best
        -- 第一轮（15:56）怪只有 500 血，切刀一下就死了，还一直打我：把怪的血抬到 30000、停掉它的 AI
        if valid(mon) then
            setAttr(mon, "Health_Max", 30000); setAttr(mon, "Health", 30000)
            pcall(function()      -- 只停逻辑（12-08 §523 适配层通用的 G.aiStop；假 G 没有时照旧）
                if G.aiStop then G.aiStop(mon, "PBZ_MP zm probe", true) else mon:GetController().BrainComponent:StopLogic("PBZ_MP zm probe") end
            end)
        end
        local hm = attrOf(p1, "Health_Max")
        if hm then setAttr(p1, "Health", hm * 0.5) end
        out("== 斩马刀吸血实测 准备：对照怪 %s（距离 %.0f，血量 %s），我的血量压到一半 %.1f ==",
            mon and short(pathOf(mon)) or "没有", math.sqrt(bestD), tostring(mon and hpOf(mon)), hpOf(p1) or -1)
        if step == "准备" then return end
    end
    -- 怪拉到我正前方 220、我转向它
    local a = try("zm loc", function() return p1:K2_GetActorLocation() end)
    local rot = try("zm rot", function() return p1:K2_GetActorRotation() end)
    if a and rot and valid(mon) then
        local r = math.rad(rot.Yaw)
        pcall(function() mon:K2_SetActorLocation({ X = a.X + math.cos(r) * 220, Y = a.Y + math.sin(r) * 220, Z = a.Z }, false, {}, true) end)
    end
    local cls
    for _, x in ipairs(abilitiesOf(p1) or {}) do if x.name == step then cls = x.cls end end
    local ok, r = false, "玩家身上没有这个技能"
    if cls then ok, r = pcall(function() return ascOf(p1):TryActivateAbilityByClass(cls, true) end) end
    out("== 斩马刀吸血实测 %d/%d：%s → %s；我 %.1f，怪 %s ==", LO.zmStep, #LO.ZM_STEPS, step,
        ok and tostring(r) or tostring(r), hpOf(p1) or -1, tostring(valid(mon) and hpOf(mon)))
end

-- ============================================================ 对手血条（v0.24.0，HANDOVER §68）
-- 用户 2026-11-05："能调用 boss 的血条杀气条的 ui 显示对手的血量和杀气状态么"。
-- 替身驱动中（联机、对方数据新鲜）就给替身注册一条游戏自带的 Boss 血条（PBZHUDLayout:RegisterBossHPBar），
-- 数值不靠血条自己听替身属性（替身杀气在本机每 10 帧补满，见 netStep），而是按对方回报直接写：
-- 血量 = hp / hpm，杀气 = sh / shm（对方旧版没有 sh= 就不写杀气），名字 = 对方昵称。
-- 血条 Init 时会绑替身的属性变化，替身属性一变它会把条拉回替身的值，所以替身的血量 / 杀气一变就重写一次，另外每秒兜底重写。
local OPPBAR = { on = true, actor = nil, bar = nil, at = 0.0, tries = 0, gaveUp = false, last = {}, pupHp = nil, pupSh = nil,
                 nameAt = nil }
OPPBAR.RETRY = 3.0            -- 注册后几秒内没找到血条就重新注册
OPPBAR.TRIES = 3              -- 连续几次找不到就放弃（重连 / 换替身后再试）

function OPPBAR.hide(why)
    if OPPBAR.actor then
        if OPPBAR.bar then pcall(G.bossBarShachiShow, OPPBAR.bar, true) end   -- v0.25.0 还回去：真 Boss 可能用同一个控件
        G.bossBarHide(OPPBAR.actor)
        out("对手血条：收起（%s）", why)
    end
    OPPBAR.actor, OPPBAR.bar, OPPBAR.last, OPPBAR.nameAt = nil, nil, {}, nil
end

function OPPBAR.name()
    -- §276.8（移植 0.33 分支 §269.9）主机下场（rly=）时对面是第一 / 第二位选手，lobby.txt 的 peername 是主机；用包里的 nm=（对方联机程序加的昵称）
    if NET.rrly and (NET.rnm or "") ~= "" then return WORDS and WORDS.mask(NET.rnm) or NET.rnm end
    return M4.peerName() or M4.T("对手", "OPPONENT")
end

function OPPBAR.step(tn)
    local function clamp01(x) return math.max(0.0, math.min(1.0, x)) end
    local pup = puppet()
    local mode = NET.barMode()      -- v0.25.0 房间设置：2 血量+杀气 / 1 只显示血 / 0 不显示
    -- §276.8（移植 0.33 分支 §269.9）观战时不注册（11-13 内测日志：切到观战的同一秒晚到一个对战包、又生成了对战替身并注册血条，观战 A 认领到同一个控件，
    -- 1 秒后对手血条收起 → A 那条没了，22 分钟没名字 / 不扣血）。观战的两条血条归 pbz_spec 管
    local specOn = BASEHOOK.otherScene()      -- L3：观战（别的玩法占着对局）时不注册
    local want = OPPBAR.on and NET.driving and valid(pup) and not M4.ppOn() and mode > 0 and not specOn
    if not want then
        if OPPBAR.actor then
            OPPBAR.hide(not valid(pup) and "替身不在了" or (specOn and (BASEHOOK.title(specOn) .. "中")) or (M4.ppOn() and "Phantom Pact 连着")
                        or (mode == 0 and "房间设置不显示") or "对方数据中断")
        end
        OPPBAR.gaveUp, OPPBAR.tries = false, 0
        return
    end
    if OPPBAR.actor and not sameObj(OPPBAR.actor, pup) then OPPBAR.hide("换了替身") end
    if OPPBAR.gaveUp then return end
    -- 找血条；没有就（每 OPPBAR.RETRY 秒最多一次）注册
    -- v0.24.0 实机：给替身注册后 HUD 显示的是自己 WidgetTree 里那条 WB_BossHPBar，Character 一直是空的（没绑到替身）→
    -- 实例表里 Character 空的那条也认（真 Boss 的条都有 Character）
    -- 2026-11-05 [耗时]（§82.1）：替身的血条 Character 是空的，bossBarOf 每次都走 FindAllOf("WB_BossHPBar_C")，约 150 ms/秒。
    -- 找到后缓存，每 30 次驱动（约 1 秒）复核一次
    local bar = nil
    if OPPBAR.actor then
        if valid(OPPBAR.bar) and ST.ticks % 30 ~= 0 then bar = OPPBAR.bar else bar = G.bossBarOf(pup, true) end
    end
    if not bar then
        if OPPBAR.actor and tn - OPPBAR.at < OPPBAR.RETRY then return end    -- 刚注册，等 HUD 生成
        if OPPBAR.tries >= OPPBAR.TRIES then
            OPPBAR.gaveUp = true
            out("!! 对手血条：注册 %d 次都没找到血条，放弃（重连后再试）", OPPBAR.tries)
            return
        end
        if OPPBAR.actor then
            out("对手血条：注册后 %.0f 秒还没找到血条，诊断：", OPPBAR.RETRY)
            for _, l in ipairs(G.bossBarDiag(pup)) do out("  %s", l) end
        end
        OPPBAR.tries, OPPBAR.at = OPPBAR.tries + 1, tn
        local ok, err = G.bossBarShow(pup)
        OPPBAR.actor = ok and pup or nil
        OPPBAR.bar, OPPBAR.last, OPPBAR.nameAt = nil, {}, nil
        out("对手血条：注册第 %d 次 %s", OPPBAR.tries, ok and "成功" or ("失败：" .. tostring(err)))
        return
    end
    if not sameObj(bar, OPPBAR.bar) then
        OPPBAR.bar, OPPBAR.last, OPPBAR.nameAt, OPPBAR.tries = bar, {}, tn, 0
        out("对手血条：已显示（%s）", short(pathOf(bar)))
        if G.bossBarSweep then G.bossBarSweep(nil, { bar }) end     -- §443 同一个 HUD 上没人认领的空血条收起来
    end
    -- 替身自己的属性变了 → 血条被拉回替身的值了，重写
    local pHp, pSh = hpOf(pup), attrOf(pup, "Shachi")
    local dirty = pHp ~= OPPBAR.pupHp or pSh ~= OPPBAR.pupSh or ST.ticks % 30 == 0
    OPPBAR.pupHp, OPPBAR.pupSh = pHp, pSh
    local v, L = {}, OPPBAR.last
    if NET.remoteHp and NET.remoteHpm and NET.remoteHpm > 0 then
        local p = clamp01(NET.remoteHp / NET.remoteHpm)
        if dirty or not L.hp or math.abs(p - L.hp) > 0.0005 then v.hp = p end
    end
    -- v0.25.0 只显示血：杀气条藏起来（档位变了或血条被拉回时重做）；对方本来也不发杀气了
    local shOn = mode >= 2 or NET.rdummy == true      -- §456 木桩一律显示杀气条（用户 11-26"AI 木桩的杀气完全看不见"）
    if shOn ~= L.shOn or (dirty and not shOn) then
        if G.bossBarShachiShow(bar, shOn) then
            if shOn ~= L.shOn and L.shOn ~= nil or not shOn and L.shOn == nil then out("对手血条：杀气条%s", shOn and "显示" or "藏起（房间设置只显示血）") end
            L.shOn = shOn
        elseif not OPPBAR.shErr then
            OPPBAR.shErr = true
            out("!! 对手血条：藏 / 显示杀气条失败（WB_BossHPBar_C.BreakmeterBar 不在？）")
        end
    end
    if shOn and NET.rsh and NET.rshm and NET.rshm > 0 and NET.rsh >= 0 then
        local p = clamp01(NET.rsh / NET.rshm)
        if dirty or not L.sh or math.abs(p - L.sh) > 0.0005 then v.sh = p end
    end
    -- §276 诊断（0.33 内测"对方黄条一直是满的"）：每 15 秒记一次包里的杀气和写进血条的比例；该显示却没收到杀气记原因
    if tn - (OPPBAR.diagAt or -100) > 15.0 then
        OPPBAR.diagAt = tn
        local why = not shOn and ("档位 " .. tostring(mode) .. " 不显示杀气")
                    or (not NET.rsh and "包里没有 sq=（对方是 §276 之前的版本：杀气被联机程序当身份字段删了）")
                    or ((NET.rsh < 0 or not NET.rshm or NET.rshm <= 0) and "对方发的杀气 -1（对方那边的档位 < 2）") or nil
        out("对手血条诊断：血 %s/%s，杀气 %s/%s → 杀气条 %s；替身自己的杀气 %s",
            tostring(NET.remoteHp), tostring(NET.remoteHpm), tostring(NET.rsh), tostring(NET.rshm),
            why or string.format("写 %.2f", L.sh or v.sh or -1), tostring(pSh))
    end
    local name = OPPBAR.name()
    -- 名字：换了就写；血条刚出来 1 秒后再写一次（Init 可能晚于我们，把名字改回角色名）
    if name ~= L.name or (OPPBAR.nameAt and tn - OPPBAR.nameAt > 1.0) then
        v.name = name
        if OPPBAR.nameAt and tn - OPPBAR.nameAt > 1.0 then OPPBAR.nameAt = nil end
    end
    -- §489 对方的斩马刀虚血（vd=）：Boss 血条上 FG = 血 − 虚血、暗红拖尾 = 血；每步调，不一样才写（掉血动画会把它拉回去）
    if G.bossBarVd and NET.remoteHp and NET.remoteHpm and NET.remoteHpm > 0 then
        if v.hp then pcall(G.bossBarSet, bar, { hp = v.hp }); L.hp = v.hp; v.hp = nil end   -- 先写血，再盖虚血
        pcall(G.bossBarVd, bar, clamp01(NET.remoteHp / NET.remoteHpm), (NET.rvd or 0) / NET.remoteHpm, L)
    end
    if v.hp or v.sh or v.name then
        if G.bossBarSet(bar, v) then
            L.hp, L.sh, L.name = v.hp or L.hp, v.sh or L.sh, v.name or L.name
            if v.name then out("对手血条：名字写成 %s", v.name) end
        elseif not OPPBAR.setErr then
            OPPBAR.setErr = true
            out("!! 对手血条：写数值失败（ForSeq_UpdateHealth / ForSeq_UpdateShachi / ForSeq_SetNameText）")
        end
    end
end

-- ============================================================ §406 破军冲锋减伤（改成真正削承伤倍率）

-- §406 破军冲锋减伤：改成真正削承伤倍率（§269.25 那版是给攻击方补攻击力，实测冲锋中 m=0 时无效，已整段撤掉）。
-- 资产：DB 挂 GE_PoJun_ChargeDamageReduction（Physical / ImpactShachi ×0.2）和 GE_StrongDefence（×0.7）；
-- 铸魂 Evolution 后 DB 还挂 GE_IgnoreAllDamage（五个承伤倍率 Override 0 = 完全免伤，实测起手约 1.8 秒）。
-- 做法：不撤 GE、也不动攻击力，只在冲锋期间把**挨打方自己**的承伤倍率当前值改成
--   m0 × (1 − r × keep)：m0 = 不在冲锋时的值（每 3 帧空闲时刷新，饰品 / 护体都算进去），
--   m = 冲锋中游戏算出来的值，r = 1 − m/m0 是原减伤，keep = 数值表 co= 的 PoJunDR（默认 0.25）。
--   只写 CurrentValue（BaseValue 不动，游戏重算时还能回到原样）；结束后写回 m0（游戏自己重算过就不写）。
-- 只在武器平衡开着（BAL.active）且交手中（NET.fighting）时做。另：结束后 0.3 秒还有 EndurePhase → 撤 GE（§269.25 的"用一次一直减伤"兜底）。
PJ = { GA = { GA_Hun_PoJun_DB_C = true, GA_Hun_PoJun_DB_02_C = true },
       ATTR = { "TakenReductionMultiplier_Physical", "TakenReductionMultiplier_Elemental", "TakenReductionMultiplier_ImpactShachi" },
       TAG = "CharacterState.AbilityState.PoJun.EndurePhase",
       GE = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/PoJun/GE_PoJun_ChargeDamageReduction.GE_PoJun_ChargeDamageReduction_C",
       on = false, base = {}, want = {}, r = {}, checkAt = nil, logged = false, n = 0, removed = 0, skipped = 0 }
function PJ.keep()
    local v = tonumber(BAL.cost("PoJunDR"))
    if not v then v = 0.25 end
    if v < 0 then v = 0 elseif v > 1 then v = 1 end
    return v
end
function PJ.inCharge()
    local abs = ST.watch and ST.watch.p1 and ST.watch.p1.abs
    if type(abs) ~= "table" then return false end
    for n in pairs(PJ.GA) do if abs[n] then return true end end
    return false
end
-- 不在冲锋时刷新 m0（当前值 = 那时游戏算出来的承伤倍率）
function PJ.readBase(p1)
    for _, n in ipairs(PJ.ATTR) do
        local m = attrOf(p1, n)
        if type(m) == "number" and m > 0.001 then PJ.base[n] = m end
    end
end
function PJ.scale(p1)
    local keep, done = PJ.keep(), {}
    for _, n in ipairs(PJ.ATTR) do
        local m0, m = PJ.base[n], attrOf(p1, n)
        if m0 and type(m) == "number" and m < m0 - 0.0001 then
            if not PJ.want[n] or math.abs(m - PJ.want[n]) > 0.0001 then PJ.r[n] = 1 - m / m0 end
            local r = PJ.r[n] or 0
            local want = m0 * (1 - r * keep)
            PJ.want[n] = want
            if math.abs(m - want) > 0.001 then
                local ok = G.setAttrCur and G.setAttrCur(p1, n, want) or setAttr(p1, n, want)
                if ok then done[#done + 1] = string.format("%s %.2f→%.2f（原减伤 %.0f%%）",
                    (n:gsub("TakenReductionMultiplier_", "")), m, want, r * 100) end
            end
        end
    end
    if #done > 0 and not PJ.logged then
        PJ.logged = true
        out("§406 破军冲锋减伤：保留原减伤的 %.0f%%（co= PoJunDR）；%s", keep * 100, table.concat(done, "，"))
    end
end
-- 结束 / 中途改设置：把写过的那几个写回 m0（游戏自己重算过就不碰）
function PJ.clearWant(p1, restore)
    for _, n in ipairs(PJ.ATTR) do
        local w, m0 = PJ.want[n], PJ.base[n]
        if restore and w and m0 then
            local cur = attrOf(p1, n)
            if type(cur) == "number" and math.abs(cur - w) < 0.01 then
                if G.setAttrCur then G.setAttrCur(p1, n, m0) else setAttr(p1, n, m0) end
            end
        end
        PJ.want[n], PJ.r[n] = nil, nil
    end
end
function PJ.tagLeft(p1)
    if not (G.tagsMatching and valid(p1)) then return nil end
    local ok, t = pcall(G.tagsMatching, p1, { PJ.TAG })
    if not ok or type(t) ~= "table" or #t == 0 then return nil end
    return table.concat(t, ",")
end
function PJ.step(p1, tn)
    if not valid(p1) then PJ.on, PJ.want, PJ.r, PJ.checkAt = false, {}, {}, nil; return end
    if PJ.inCharge() then
        if not PJ.on then PJ.on, PJ.logged, PJ.n = true, false, PJ.n + 1 end
        if BAL.active() and NET.fighting() and PJ.keep() < 1 then
            if not next(PJ.base) then
                if PJ.skipped < 3 then
                    PJ.skipped = PJ.skipped + 1
                    out("§406 破军冲锋减伤：还没记到基础承伤（不在冲锋时没读到），这次不削")
                end
            else
                PJ.scale(p1)
            end
        elseif PJ.want[PJ.ATTR[1]] then
            PJ.clearWant(p1, true)      -- 打到一半把武器平衡关了 / 离开交手 / keep 改成 1：写回去
        end
    else
        if PJ.on then
            PJ.on = false
            PJ.clearWant(p1, true)
            PJ.checkAt = tn + 0.3
        end
        PJ.readBase(p1)
    end
    if PJ.checkAt and tn >= PJ.checkAt then
        PJ.checkAt = nil
        local left = PJ.tagLeft(p1)
        if left then
            PJ.removed = PJ.removed + 1
            out("§406 破军冲锋结束 0.3 秒后减伤还挂着（%s），撤掉（第 %d 次）", left, PJ.removed)
            LO.removeGE(p1, PJ.GE, "§406 撤破军冲锋减伤")
        end
    end
end
-- §406 end

return keepPuppetAlive, OPPBAR
end
