-- base_loadout_dress.lua —— 从 base_loadout.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ST, NET, NET_DIR, G, pathOf, valid, rawProp, eachArr = P__.ST, P__.NET, P__.NET_DIR, P__.G, P__.pathOf, P__.valid, P__.rawProp, P__.eachArr
local getP1, now, setAttr, ascOf, equipWeapon, out, activeAbilities, attrOf = P__.getP1, P__.now, P__.setAttr, P__.ascOf, P__.equipWeapon, P__.out, P__.activeAbilities, P__.attrOf
local LO = P__.LO
-- 每次驱动 + 替身放招前：攻击力系数 = 伤害倍率 × （武器平衡系数，没有就按影之武装），写进替身
function LO.rescale(pup, tn, beforeFire)
    local pt = os.clock()      -- 12-02 拆开计时（·攻·*）：驱动里"攻击力"一段 22 ms/秒，分几块看
    LO.atkDm = NET.dmgNow()
    local edge = ST.pupEdgeAt and tn - ST.pupEdgeAt < LO.EDGE_HOLD
    if not edge and BAL.active() and BAL.edgeHeld(tn) then edge = true end      -- 11.22 影武长按保持期
    local f, why = BAL.now(tn)
    if f then LO.atkScale, LO.scaleWhy = NET.atkScale(false) * f, why
    else LO.atkScale, LO.scaleWhy = NET.atkScale(edge), nil end
    if CHR and CHR.muted and CHR.muted(tn) then       -- §255.1 切形态中间步：对方没放这招，不出伤害
        LO.atkScale, LO.scaleWhy = 0, "§255.1 切形态中间步（对方没放这招）×0"
    end
    if SEG1121 and SEG1121.preFactor then                -- §490 黑魔伤大招爆发吼叫：打中前就乘分段，不先扣满再加回
        local pf, pwhy = SEG1121.preFactor(tn)
        if pf then LO.atkScale, LO.scaleWhy = LO.atkScale * pf, (LO.scaleWhy and (LO.scaleWhy .. "；") or "") .. pwhy end
    end
    pt = NET.pt("·攻·平衡系数", pt)
    -- §495 醉剑微醺 / 醉酒、混沌火形态：按替身这时身上的状态再乘一个只管扣血的系数（只乘 Attack，不乘 ShachiAttack = 杀气伤害不变，
    -- 和以前事后改扣血一致）。以前是挨打方先按原值扣、下一帧加回差额
    LO.hpScale, LO.hpWhy = 1, nil
    if STATEF and STATEF.factor then
        local ok, sf, swhy = pcall(STATEF.factor, pup, tn)
        if ok and sf then LO.hpScale, LO.hpWhy = sf, swhy end
    end
    pt = NET.pt("·攻·状态系数", pt)
    -- §144 标准数值：再乘 30 级倍率 ÷ 本机倍率；§148 普通房间：乘 对方那把的倍率 ÷ 本机倍率（本机倍率见 STD.localMult）
    local lf, lwhy = STD.levelScale(edge, pup, BAL.lastAt == tn)
    if not edge and BAL.flatLevel(tn) then lf, lwhy = STD.flatScale(false) end   -- §183 裂斩不吃武器等级倍率
    local lname = STD.active() and "标准数值" or "武器等级"
    if lf ~= 1.0 then
        LO.atkScale = LO.atkScale * lf
        LO.scaleWhy = (LO.scaleWhy and (LO.scaleWhy .. "；") or "") .. string.format("%s %s ×%.2f", lname, lwhy or "", lf)
    end
    -- §207.6 等级系数 ×1 也写进中招日志：本机装着同一把时游戏自己按本机等级乘（替身 Attack 200 / ×100% 实际也是 30 级），
    -- 以前这种情况日志里看不出标准数值 / 等级有没有算上
    LO.lvNote = (lf == 1.0 and lwhy) and string.format("%s %s ×1.00，游戏按本机装着的等级自己乘", lname, lwhy) or nil
    -- §性能（11-19）：以前靠一个全局 LO.stdWhy 去重，多替身武器不同时会来回跳（日志 11-19 一天刷 2370 行同样的字）。
    -- 改成按"名字|说明|系数"记，每种只写一次
    if lwhy then
        LO.stdWhy = LO.stdWhy or {}
        local sk = string.format("%s|%s|%.2f", lname, lwhy, lf)
        if not LO.stdWhy[sk] then
            LO.stdWhy[sk] = true
            local cnt = 0
            for _ in pairs(LO.stdWhy) do cnt = cnt + 1 end
            if cnt <= 30 then out("%s：替身等级系数 ×%.2f（%s）", lname, lf, lwhy) end
        end
    end
    pt = NET.pt("·攻·等级系数", pt)
    -- 放招前只写这招需要的数值，定时复查由正常驱动负责。
    if not beforeFire then
        STD.tick(tn)
        ACC.tick(tn)             -- §170.1
        pt = NET.pt("·攻·标准数值饰品", pt)
    end
    DOT.tn = tn                  -- §199 LO.apply 里按这个时刻算持续伤害的增伤
    LO.apply(pup, NET.ratt)
    NET.pt("·攻·写属性", pt)
end

-- 接收：把对方的攻击侧属性整套写进替身。att 变了、换了替身、或每 2 秒（替身自己的 GE 重新聚合会把值改掉）都重写
function LO.apply(pup, att)
    local names = LO.names(pup)
    if not (names and att and att ~= "") then return end
    local pk = pathOf(pup)
    local mobDiv, mobUp = 1, 1
    if MOBDIV then mobDiv, mobUp = MOBDIV.of(pup, pk) end      -- 12-27 队友替身打怪：除掉游戏"怪打怪"的倍率
    local upOf = { Attack = mobUp, ShachiAttack = mobUp }
    if mobUp ~= 1 then
        local rh, rs = MOBDIV.raw(BAL.last)
        upOf.Attack, upOf.ShachiAttack = rh and 1 or mobUp, rs and 1 or mobUp
    end
    local attKey = pk .. "|" .. att .. (STD.active() and "|std" or "")
    local key = attKey .. "|" .. LO.atkScale .. "|hp" .. tostring(LO.hpScale or 1) .. DOT.key()      -- §199 持续伤害的增伤变了也重写；§495 状态系数变了也重写
        .. "|zm" .. tostring(NET and NET.rzmb) .. (STD.active() and ("|w" .. tostring(NET and NET.rwge)) or "") .. "|md" .. mobDiv .. "|" .. upOf.Attack .. "|" .. upOf.ShachiAttack   -- §349 对方损血增伤 / 武器状态变了也重写
    local first = key ~= LO.appliedKey
    -- §479 替身放了带状态的武器招（黑魔伤大招挂魔剑 Buff 等，ABUF.TRIG）后 LO.ATK_WATCH 帧内：每帧看替身攻击力还是不是模组写的，
    --   被游戏重算了当帧重写。11-30 18:45:50 / 18:46:02 魔剑挂上后 Attack 回到 280（模组写 3.5），大招第一段原始 -3086 = 一下满血；
    --   以前只在中招那一刻发现（§338），第一段一定吃满
    if not LO.dirty and LO.atkWatchTo and ST.ticks <= LO.atkWatchTo then
        local a, w = attrOf(pup, "Attack"), LO.lastWant and LO.lastWant.Attack
        if type(a) == "number" and w and math.abs(a - w) > math.max(0.5, w * 0.01) then
            LO.dirty = "§479 放招后游戏重算了攻击力"
            LO.atkFixN = (LO.atkFixN or 0) + 1
            if LO.atkFixN <= 30 then out("§479 替身放招后攻击力被游戏改成 %.1f（模组写的 %.1f）→ 当帧重写（第 %d 次）", a, w, LO.atkFixN) end
        end
    end
    local forced = LO.dirty                                     -- §338 替身补技能 / 换武器 / 挂摘效果后：不等 60 帧
    if not first and not forced and ST.ticks - (LO.appliedAt or 0) < 60 then return end
    LO.dirty = nil
    local onlyScale = first and attKey == LO.appliedAttKey      -- 只是系数变了：日志短一点
    local pt = NET.pt and os.clock()
    local vals = {}
    for n, v in att:gmatch("([%w_]+):([%-%d%.e+]+)") do vals[n] = tonumber(v) end
    if STD.active() then vals.Attack, vals.ShachiAttack = STD.ATTR.Attack, STD.ATTR.ShachiAttack end   -- §144 攻击用基准
    -- §349 攻击方状态：标准数值时基准 × 替身身上的魔剑 / 狂暴乘数（不是标准数值时对方 att= 里的攻击力已经带着，不再乘）；
    -- 损血增伤两种都乘（对方 att= 里没有它，游戏是在伤害里加的）
    local why349 = {}
    if STD.active() and STD.stateMods then
        local sadd, smadd, scomp, ssig = STD.stateMods(pup)
        for _, a in ipairs({ "Attack", "ShachiAttack" }) do
            vals[a] = (vals[a] + (sadd[a] or 0)) * (1 + (smadd[a] or 0)) * (scomp[a] or 1)
        end
        if ssig ~= "" then why349[#why349 + 1] = ssig end
    end
    local zd, za = 0, 0
    if ABUF then zd, za = ABUF.rzm() end
    if zd > 0 then vals.Attack = (vals.Attack or LO.neutral("Attack")) * (1 + zd); why349[#why349 + 1] = string.format("损血增伤 +%.0f%%", zd * 100) end
    if za > 0 then vals.ShachiAttack = (vals.ShachiAttack or LO.neutral("ShachiAttack")) * (1 + za); why349[#why349 + 1] = string.format("损血杀气 +%.0f%%", za * 100) end
    local sig349 = table.concat(why349, "，")
    if ABUF and sig349 ~= (ABUF.pupSig[pk] or "") then
        ABUF.pupSig[pk] = sig349
        ABUF.pupLogs = (ABUF.pupLogs or 0) + 1
        if ABUF.pupLogs <= 80 or ABUF.pupLogs % 20 == 0 then
            out("§349 替身攻击力跟着对方状态：%s（Attack 按 %.4g、ShachiAttack 按 %.4g 写，再乘系数 ×%.2f）", sig349 ~= "" and sig349 or "没有状态加成",
                vals.Attack or -1, vals.ShachiAttack or -1, LO.atkScale)
        end
    end
    if pt then pt = NET.pt("·攻·状态效果与底值", pt) end
    local read, write
    if G.attrBatch then
        read, write = G.attrBatch(pup)
    else
        read = function(name) return attrOf(pup, name) end
        write = function(name, v) return setAttr(pup, name, v) end
    end
    local nSet, changed, reset = 0, {}, {}
    LO.lastWant = LO.lastWant or {}
    for _, n in ipairs(names) do
        local want = DOT.want(n, (vals[n] or LO.neutral(n)) * (LO.SCALED[n] and LO.atkScale or 1.0) / (mobDiv ~= 1 and MOBDIV.KEYS[n] and mobDiv or 1.0) * (upOf[n] or 1.0)
            * (n == "Attack" and (LO.hpScale or 1) or 1))   -- §199；§495 状态系数只乘 Attack
        local cur = read and read(n)
        if type(cur) == "number" and math.abs(cur - want) > 1e-4 then
            -- §338 包和系数都没变（不是 first）还对不上 = 游戏自己把它改了；只记攻击力两项
            if not first and LO.SCALED[n] then reset[#reset + 1] = string.format("%s %.4g（模组写的 %.4g）", n, cur, want) end
            if write(n, want) then
                nSet = nSet + 1
                if first and #changed < 8 then changed[#changed + 1] = string.format("%s %.4g→%.4g", n, cur, want) end
            end
        end
        if LO.SCALED[n] then LO.lastWant[n] = want end
    end
    if pt then pt = NET.pt("·攻·属性比较与写入", pt) end
    if #reset > 0 then
        LO.resetN = (LO.resetN or 0) + 1
        if LO.resetN <= 30 or LO.resetN % 20 == 0 then
            out("§338 替身攻击力被游戏改过：%s；距上次写 %d 帧，%s发现，已改回（第 %d 次）", table.concat(reset, "，"),
                ST.ticks - (LO.appliedAt or ST.ticks), forced and ("事件「" .. forced .. "」后") or "定时检查", LO.resetN)
        end
    end
    if onlyScale then
        LO.scaleLogs = (LO.scaleLogs or 0) + 1
        -- §86 系数 = 伤害倍率 × 影之武装系数：比伤害倍率还小 = 正在放影之武装
        local dm = LO.atkDm or 100
        local edge = LO.atkScale < dm / 100 - 1e-6
        if LO.scaleLogs <= 10 or LO.scaleLogs % 20 == 0 then
            local why = LO.scaleWhy and ("武器平衡 " .. LO.scaleWhy) or (edge and "放影之武装，PvP 系数")
                or (LO.lastEdge and "影之武装放完，恢复" or "伤害倍率")    -- §106 武器平衡的系数写明是哪招
            if dm ~= 100 and why ~= "伤害倍率" then why = why .. string.format("；伤害倍率 %d%%", dm) end
            if LO.hpWhy then why = why .. "；" .. LO.hpWhy end
            out("  替身攻击力 ×%.0f%%（%s）：%s", LO.atkScale * 100, why, #changed > 0 and table.concat(changed, "，") or "没变")
        end
        LO.lastEdge = edge
    elseif first then
        out("替身攻击属性按对方配装写入：%d 项改动（对方包里 %d 项非中性）%s", nSet,
            (function() local k = 0 for _ in pairs(vals) do k = k + 1 end return k end)(),
            #changed > 0 and ("：" .. table.concat(changed, "，")) or "")
    end
    LO.appliedKey, LO.appliedAttKey, LO.appliedAt = key, attKey, ST.ticks
    if pt then NET.pt("·攻·属性写入日志", pt) end
end

-- 防带偏：装好对方武器 0.5 秒后记下替身的被动技能签名；之后签名变了（本机玩家换装把替身带走了）就按对方武器重装
function LO.passiveSig(pup)
    local names = {}
    for n in pairs(activeAbilities(pup) or {}) do
        if n:find("Passive", 1, true) then names[#names + 1] = n end
    end
    table.sort(names)
    return table.concat(names, " ")
end

function LO.guard(pup)
    if not LO.GUARD or not ST.pupWeapon then return end
    local sig = LO.passiveSig(pup)
    if ST.pupSigAt then
        if ST.ticks >= ST.pupSigAt then ST.pupSig, ST.pupSigAt = sig, nil end
        return
    end
    if not ST.pupSig or sig == ST.pupSig then return end
    if ST.ticks - (LO.guardAt or -1000) < 90 then return end     -- 3 秒内最多重装一次，防来回抖
    LO.guardAt = ST.ticks
    local before, after = {}, {}
    for n in ST.pupSig:gmatch("%S+") do before[n] = true end
    for n in sig:gmatch("%S+") do after[n] = true end
    local d = {}
    for n in pairs(before) do if not after[n] then d[#d + 1] = "-" .. n end end
    for n in pairs(after) do if not before[n] then d[#d + 1] = "+" .. n end end
    local w = ST.pupWeapon
    out("替身配装被改动（%s），按对方武器重装 %s", table.concat(d, " "), w)
    ST.pupWeapon = nil
    equipWeapon(pup, w, "防带偏")
end

-- 排查用（默认不绑键）：模拟"本机玩家换武器"，看防带偏是否生效。第 1 次按：玩家装 Double；第 2 次按：装回。
-- 玩家原配装 [Long, ZhanMaBlade]（v0.15.2 实测 Double 会顶掉第 2 槽）→ 装回 = 先 ZhanMaBlade 再 Long
function LO.debugSwap()
    local p1 = getP1()
    if not valid(p1) then return end
    LO.dbg = not LO.dbg
    local seq = LO.dbg and { "Double" } or { "ZhanMaBlade", "Long" }
    for _, w in ipairs(seq) do
        local ok, err = pcall(function() return p1["Add Weapon And SwitchTo"](p1, FName(w), true, true) end)
        out("[排查] 玩家1 装 %s：%s", w, ok and "调用成功" or ("失败 " .. tostring(err)))
    end
end

-- ============================================================ 替身换装：只改替身自己的武器组件（v0.17.0，pp-weapon 分支）
-- 思路来自 Phantom Pact（moves.lua dressGhost）：不走 Add Weapon And SwitchTo（会写全局装备列表，§29），
-- 而是对替身自己的 Character Weapons Component 调 SetSlotWeapon(槽位, 当前序号, WeaponConfig)。
-- 发送方从自己的武器组件读手上那把的 WeaponConfig 资产路径（wc=），是否拔刀（arm=）。
-- 替身的蓝图会按本机背包把武器改回去，所以每 0.25 秒对一次，不对就重装（同一把失败后 5 秒内不重试）。
-- 每次换装前后都记下"本机玩家手上的 WeaponConfig"，用来实测会不会连带改到玩家。
-- v0.23.0：武器组件 / 影之武装 / 技能路径表 / 给技能 / GE 这几个 LO 函数搬到 pbz_game.lua（游戏适配层）
LO.slot, LO.slotShachi, LO.heldConfig, LO.armed, LO.config = G.LO.slot, G.LO.slotShachi, G.LO.heldConfig, G.LO.armed, G.LO.config
LO.index, LO.give, LO.geClass, LO.applyGE, LO.uiCompOf = G.LO.index, G.LO.give, G.LO.geClass, G.LO.applyGE, G.LO.uiCompOf
LO.setSlot, LO.curIndex, LO.switchTo = G.LO.setSlot, G.LO.curIndex, G.LO.switchTo      -- §144 方案 A+ / §195 切序号
LO.outfitOf, LO.applyOutfit, LO.appcProbe, LO.outfitOk = G.LO.outfitOf, G.LO.applyOutfit, G.LO.appcProbe, G.LO.outfitOk
LO.removeGE, LO.weaponEffects, LO.wgePath, LO.ensureCombat = G.LO.removeGE, G.LO.weaponEffects, G.LO.wgePath, G.LO.ensureCombat      -- §118 武器效果同步 / §239 战斗状态
LO.WGE_STATE, LO.cdoNums = G.LO.WGE_STATE or {}, G.LO.cdoNums       -- §349 攻击方武器状态 / 读默认对象
LO.GE_COMBAT = G.LO.GE_COMBAT      -- §261 PCB.on / off 要它（11-13 实测：漏拷 → nil → StaticFindObject(nil) 报错，每回合开打 §261 都没挂上）
LO.snapInfo, LO.swtCooldown = G.LO.snapInfo, G.LO.swtCooldown      -- §245 Snap 的 Min Snap Range / 切武器冷却
LO.activeInstance, LO.funcsLike, LO.callNoArg, LO.callArgs = G.LO.activeInstance, G.LO.funcsLike, G.LO.callNoArg, G.LO.callArgs  -- §119 紫冥剑实验 / §139.4
LO.bulletsOf = G.LO.bulletsOf      -- §179 紫冥剑肩上的飞剑
LO.propsLike, LO.targetingComp, LO.tcSetLock = G.LO.propsLike, G.LO.targetingComp, G.LO.tcSetLock
LO.paramTypes, LO.lockCandidates, LO.paramList, LO.tcStop = G.LO.paramTypes, G.LO.lockCandidates, G.LO.paramList, G.LO.tcStop

-- §338 替身补技能 / 换武器 / 切序号 / 挂摘效果成功后，游戏可能重算替身的攻击属性（11-15 玩家日志 22:40:02：补 GA_Hun_Tang_Stance_C
-- 1 秒后乱莺 A 打出 −1294，约等于没压过的攻击力 780 算的一下）。以前 LO.apply 只在系数 / 包变了时立刻重写、否则 60 帧查一次，
-- 中间这段打中的就是没压的。现在这些调用成功、而且对象是替身 → 标记，下一帧 LO.apply 立刻重写（按事件，不加轮询）
function LO.atkDirtyFor(actor, why)
    if LO.dirty then return end
    local pup = G.puppet and G.puppet()
    if valid(pup) and valid(actor) and (actor == pup or pathOf(actor) == pathOf(pup)) then LO.dirty = why end
end
do
    local function wrap(name, label)
        local f = LO[name]
        if type(f) ~= "function" then return end
        LO[name] = function(actor, a2, ...)
            local r1, r2 = f(actor, a2, ...)
            if r1 then LO.atkDirtyFor(actor, label .. (type(a2) == "string" and (" " .. (a2:match("([^./]+)$") or a2)) or "")) end
            return r1, r2
        end
    end
    wrap("give", "补技能"); wrap("applyGE", "挂效果"); wrap("removeGE", "摘效果")
    wrap("setSlot", "换武器"); wrap("switchTo", "切武器序号")
end
LO.clearAbility, LO.giveClass, LO.loadObject = G.LO.clearAbility, G.LO.giveClass, G.LO.loadObject      -- §170 饰品换级 / §165.6 动画探针
LO.spawnFx, LO.fxOn = G.LO.spawnFx, G.LO.fxOn
-- §480 §372 / §389 斩马刀重击自伤要的 6 个适配函数一直没挂过来（main.lua 瘦身后 LO 在这里组装，§372 只加在了 pbz_game.lua）：
-- base_wrules 里 `LO.costSpecs and …` 全是 nil → 每局"读不到我的技能格"、默认对象 / 实例 / 被动一个都没改，虚血照样 12 秒后结算成真掉血
-- （11-17 起日志里一次"不扣自己血"都没有）。和 §261 漏拷 GE_COMBAT 同一类。
LO.cdoByName, LO.liveInsts, LO.costSpecs = G.LO.cdoByName, G.LO.liveInsts, G.LO.costSpecs
LO.liveAbilityInstancesByName = G.LO.liveAbilityInstancesByName
LO.chargeSub, LO.chargeObjs, LO.chargeReReg = G.LO.chargeSub, G.LO.chargeObjs, G.LO.chargeReReg
LO.regenEvent = G.LO.regenEvent      -- §483 斩马刀吸血补偿走游戏的回血事件（先补虚血）

function LO.short(path) return path and (path:match("([^.]+)$") or path) or "-" end

-- §195 对局中对方切武器时替身大卡顿（宇 11-09 日志：替身·换装 单帧 150–5574 ms，23:01:38 白影 ↔ 乱影进化切一次卡 5.6 秒）。
-- 以前对方在组里两把之间切一次，替身两格都 SetSlotWeapon 重建一遍（当前格换新的、另一格装回旧的），每次 ~200–400 ms，资源没进内存时 1–5 秒。
-- 现在记着替身武器组两格各装了什么（LO.has，按替身路径），要的那把已经在另一格 → 只 SetCurrentWeapon 切序号；
-- 新武器、而当前格那把正好是对方的另一把 → 新武器装进另一格再切过去（另一格不用再装回旧的）。
-- 切完 SWITCH_CHECK 次驱动后手上不是要的那把 = 这条路不灵：这次连接不再用，退回老办法。net/swap_switch_off.txt 存在 = 整个不用（不用重新部署）
LO.SWITCH_CHECK, LO.switchLogs = 15, 0
function LO.hasOf(pup)
    local p = pathOf(pup)
    if not (LO.has and LO.has.pup == p) then LO.has = { pup = p } end
    return LO.has
end
function LO.switchOk()
    if LO.switchBad then return false end
    if not LO.switchOffAt or now() - LO.switchOffAt > 10 then       -- 开关文件 10 秒看一次（换武器才会走到这里）
        LO.switchOffAt = now()
        local f = io.open(NET_DIR .. "/swap_switch_off.txt", "r")
        LO.switchOffFile = f ~= nil
        if f then f:close() end
    end
    return not LO.switchOffFile
end
-- 主武器槽换成 want：能切序号就切（返回 true），不能就返回 nil 走老办法
function LO.trySwitch(pup, slot, idx, want, held, st)
    if slot ~= LO.slot() or not LO.switchOk() then return nil end
    local h = LO.hasOf(pup)
    local other = idx == 0 and 1 or 0
    local how
    if h[other] ~= want then
        if not (h[idx] and h[idx] == NET.rwcOff) then return nil end     -- 当前格不是对方的另一把：照老办法覆盖当前格
        local ok, err = LO.setSlot(pup, slot, other, want)
        if not ok then out("替身换装（武器）新武器装进另一格（序号 %d）失败 %s，退回老办法", other, tostring(err)); return nil end
        h[other], how = want, "装进另一格再切"
    else
        how = "已在另一格，只切"
    end
    local ok, err = LO.switchTo(pup, slot, other)
    if not ok then
        LO.switchBad = true
        out("!! 替身切武器序号 SetCurrentWeapon 报错 %s：这次连接改回 SetSlotWeapon", tostring(err))
        return nil
    end
    LO.switchLogs = LO.switchLogs + 1
    if LO.switchLogs <= 30 then
        out("替身换装（武器）%s：序号 %d → %d，%s → %s", how, idx, other, LO.short(held), LO.short(want))
    end
    st.switchCheck = { want = want, at = ST.ticks + LO.SWITCH_CHECK, from = idx }
    ST.abMapKey, NET.sub = nil, {}
    return true
end

-- 一个槽位的换装。st = 这个槽位自己的状态（重试节流、换装后核对玩家）
-- 拔刀斩可能先于携带新武器的状态包到。另一格已经装好时，先切序号再让回放取技能表。
function LO.drawReady(pup, name, tn, driving)
    local family = name:match("^GA_Hun_(%w+)_[AB]_Draw_C$")
    if (family ~= "Double" and family ~= "GuiTouBlade") or not NET.rwc then return true end
    local slot = LO.slot()
    local held = LO.heldConfig(pup, slot)
    if not held then return true end
    local function matches(cfg)
        local shortName = LO.short(cfg)
        return shortName:match("^Weapon_Hun_([^_]+)") == family
            or (family == "Double" and shortName:find("JueYing", 1, true) ~= nil)
    end
    if matches(held) then return true end
    if LO.swtHolding(pup) then return false end

    local idx = LO.curIndex(pup, slot)
    if idx == nil then return false end
    idx = math.max(idx, 0)
    local want = LO.hasOf(pup)[idx == 0 and 1 or 0]
    LO.stMain = LO.stMain or {}
    local st = LO.stMain
    if not matches(want) or (matches(NET.rwc) and want ~= NET.rwc) then
        -- 收包时只等。驱动时若对方已确认新配置，可用原有换装流程提前装槽。
        if driving and matches(NET.rwc) then
            local cwc = rawProp(pup, "Character Weapons Component")
            if valid(cwc) then
                LO.dressSlot(pup, getP1(), cwc, slot, NET.rwc, "武器", st)
                return LO.heldConfig(pup, slot, cwc) == NET.rwc
            end
        end
        return false
    end

    if st.switchCheck and st.switchCheck.want == want then return false end
    if not LO.trySwitch(pup, slot, idx, want, held, st) then return false end
    if NET.rwc ~= want then
        NET.rwcPin = { cfg = want, t = tn + 0.30, draw = true }
        NET.rwc = want
    end
    return LO.heldConfig(pup, slot) == want
end

-- 影武换装可能失败。回放系数用游戏组件读到的配置，周期换装顺手刷新这份读数。
function LO.actualShachi(pup, refresh)
    LO.stShachi = LO.stShachi or {}
    local st = LO.stShachi
    local actor = pathOf(pup)
    if refresh or st.heldFor ~= actor then
        st.heldFor, st.held = actor, LO.heldConfig(pup, LO.slotShachi())
    end
    return st.held
end

function LO.dressSlot(pup, p1, cwc, slot, want, label, st)
    if not (want and want ~= "") then return end
    local actor = pathOf(pup)
    local key = actor .. "|" .. want
    local held = LO.heldConfig(pup, slot, cwc)
    local shadow = st == LO.stShachi
    if shadow then st.heldFor, st.held = actor, held end
    if st.switchCheck and ST.ticks >= st.switchCheck.at then     -- §195 切序号后核对
        local c = st.switchCheck
        st.switchCheck = nil
        if held ~= c.want and c.want == want then
            LO.switchBad = true
            out("!! 替身切武器序号后手上是 %s、不是 %s：这次连接改回 SetSlotWeapon", LO.short(held), LO.short(c.want))
            st.swapAt = 0
        end
    end
    if held ~= want and (key ~= st.swapKey or ST.ticks >= (st.swapAt or 0)) then
        st.swapKey, st.swapAt = key, ST.ticks + 150
        local cfg, why = LO.config(want)
        if not cfg then
            if why == "pending" then st.swapAt = ST.ticks + 15; return end      -- 12-02：配置里的技能还没加载完，0.5 秒后再看
            out("替身换装（%s）：对方的 %s 加载不了（路径不合法或不是 WeaponConfig）", label, want)
            return
        end
        local mine = LO.heldConfig(p1, slot)
        local idx = 0
        pcall(function() idx = math.max(cwc:GetCurrentWeaponIndex(slot, false) or 0, 0) end)
        local offShield = SHIELD and SHIELD.isCfg(held) and not SHIELD.isCfg(want)      -- §302 替身换下拙壁盾
        if LO.trySwitch(pup, slot, idx, want, held, st) then
            if offShield then SHIELD.sweep(pup, "替身换下拙壁盾") end
            return
        end
        local pt = os.clock()
        local ok, err = pcall(function() cwc:SetSlotWeapon(slot, idx, cfg) end)
        if NET.pt then NET.pt("·配装·原生装槽", pt) end
        out("替身换装（%s）SetSlotWeapon(序号 %d) %s → %s：%s", label, idx, LO.short(held), LO.short(want),
            ok and "调用成功" or ("失败 " .. tostring(err)))
        if ok and offShield then SHIELD.sweep(pup, "替身换下拙壁盾") end
        if ok and slot == LO.slot() then LO.hasOf(pup)[idx] = want end
        if ok and shadow then st.held = LO.heldConfig(pup, slot, cwc) end
        ST.abMapKey, NET.sub = nil, {}
        st.checkMine = { before = mine, at = ST.ticks + 30 }     -- 1 秒后看玩家这个槽有没有跟着变
        LO.dressed = (LO.dressed or 0) + 1
    end
    if st.checkMine and ST.ticks >= st.checkMine.at then
        local now = LO.heldConfig(p1, slot)
        out("  换装后本机玩家（%s）：%s → %s %s", label, LO.short(st.checkMine.before), LO.short(now),
            now == st.checkMine.before and "（没变 ✓）" or "（!! 变了：替身换装连带改了玩家）")
        st.checkMine = nil
    end
end

-- v0.26.1 替身武器组的另一格（§76）。LO.dressSlot 只换"当前序号"那一格，另一格一直是替身蓝图按本机背包带来的武器；
-- 架势 GA_Hun_*_Stance_C 看整组武器，所以替身常放不出（2026-11-05 全部日志：双刃架势 113/692 成功；
-- 长刀架势换第 0 格时 10/10、换第 1 格时 43/68）。读不到另一格装的是什么，所以记下装过的（LO.offKey），
-- 当前序号 / 想要的武器变了、或架势放不出（activateOnPuppet 清 LO.offKey）时再装一次
function LO.dressOff(pup, cwc)
    local want = NET.rwcOff
    if not want or want == NET.rwc then return end
    local cur = 0
    pcall(function() cur = math.max(cwc:GetCurrentWeaponIndex(LO.slot(), false) or 0, 0) end)
    local other = cur == 0 and 1 or 0
    local key = pathOf(pup) .. "|" .. other .. "|" .. want
    if key == LO.offKey then return end
    LO.offKey = key
    if LO.hasOf(pup)[other] == want then return end      -- §195 切序号后另一格就是对方的另一把：不用再装
    local cfg, why = LO.config(want)
    if not cfg then
        if why == "pending" then LO.offKey = nil; return end      -- 12-02：配置里的技能还没加载完，下次再装（不记成装过）
        out("替身武器组另一格：对方的 %s 加载不了", want)
        return
    end
    local ok, err = pcall(function() cwc:SetSlotWeapon(LO.slot(), other, cfg) end)
    out("替身武器组另一格 SetSlotWeapon(序号 %d) → %s：%s（当前序号 %d）", other, LO.short(want),
        ok and "调用成功" or ("失败 " .. tostring(err)), cur)
    if ok then LO.hasOf(pup)[other] = want end
    ST.abMapKey, NET.sub = nil, {}
end

-- §109 皮肤同步。发送方 of=<皮肤行名>:<肤色>:<帽子藏了 1/0>（读不到的写 -），每 3 秒读一次；
-- 接收方给替身"只改样子"地换上（LO.applyOutfit，签名对上才调），同一个"替身 × 皮肤 × 肤色 × 斗笠"只换一次、3 秒后再补一次
-- （替身蓝图生成后可能按本机存档把外观再刷回去）；换完 1 秒后核对本机玩家的皮肤没被连带改
function LO.encodeOutfit(p1)
    local o = LO.outfitOf(p1)
    if not o then return nil end
    local hat = o.hat == true and "1" or o.hat == false and "0" or "-"
    return string.format("%s:%s:%s", LO.outfitOk(o.outfit) and o.outfit or "-", o.skin and tostring(o.skin) or "-", hat)
end

-- of= 字段 → { outfit, skin, hat }；不合法的部分是 nil，整个没有 = nil（旧版对方 / 本地 AI：替身不动）
function LO.decodeOutfit(s)
    if type(s) ~= "string" or s == "" then return nil end
    local a, b, c = s:match("^([%w_%-]+):([%d%-]+):([01%-])$")
    if not a then return nil end
    local r = { outfit = LO.outfitOk(a) and a or nil, skin = tonumber(b), hat = nil }
    if c == "1" then r.hat = true elseif c == "0" then r.hat = false end
    if r.skin and (r.skin < 0 or r.skin > 3) then r.skin = nil end
    if not (r.outfit or r.skin) then return nil end
    return r
end

function LO.dressOutfit(pup, p1)
    local want = NET.rof
    local st = LO.stOutfit
    if not want then return end
    if not LO.appcProbed then
        LO.appcProbed = true
        out("替身外观组件：%s", LO.appcProbe(pup))
    end
    local key = pathOf(pup) .. "|" .. tostring(want.outfit) .. "|" .. tostring(want.skin) .. "|" .. tostring(want.hat)
    if key ~= st.key or (st.again and ST.ticks >= st.again) then
        local first = key ~= st.key
        st.key, st.again = key, first and ST.ticks + 90 or nil
        local mine = LO.outfitOf(p1)
        local ok, msg = LO.applyOutfit(pup, want.outfit, want.skin, want.hat)
        out("替身皮肤%s → %s 肤色 %s 斗笠%s：%s（%s）", first and "" or "（补一次）", tostring(want.outfit), tostring(want.skin),
            want.hat == true and "藏" or "显示",
            ok and "已换" or "没换成", msg)
        st.checkMine = { before = mine and mine.outfit, at = ST.ticks + 30 }
    end
    if st.checkMine and ST.ticks >= st.checkMine.at then
        local now = LO.outfitOf(p1)
        now = now and now.outfit
        out("  换皮肤后本机玩家：%s → %s %s", tostring(st.checkMine.before), tostring(now),
            now == st.checkMine.before and "（没变 ✓）" or "（!! 变了：替身换皮肤连带改了玩家）")
        st.checkMine = nil
    end
end

function LO.dress(pup, p1)
    local pt = os.clock()
    LO.stOutfit = LO.stOutfit or {}
    local okO, errO = pcall(LO.dressOutfit, pup, p1)       -- §109 皮肤，出错不影响下面的武器
    if not okO and errO ~= LO.outfitErr then LO.outfitErr = errO; out("!! 替身换皮肤出错：%s", tostring(errO)) end
    pt = NET.pt("·配装·外观", pt)
    local cwc = rawProp(pup, "Character Weapons Component")
    if not valid(cwc) then return end
    LO.stMain, LO.stShachi = LO.stMain or {}, LO.stShachi or {}
    local hold = LO.swtHolding(pup)     -- §166 切刀斩那把在另一格、技能还没切过去：主武器两格都先不动
    if not hold then LO.dressSlot(pup, p1, cwc, LO.slot(), NET.rwc, "武器", LO.stMain) end
    pt = NET.pt("·配装·主武器", pt)
    LO.dressSlot(pup, p1, cwc, LO.slotShachi(), NET.rwcs, "影之武装", LO.stShachi)
    pt = NET.pt("·配装·影之武装", pt)
    if not hold then LO.dressOff(pup, cwc) end
    pt = NET.pt("·配装·另一武器槽", pt)
    if NET.rwc and NET.rarm ~= nil and LO.armed(pup, cwc) ~= NET.rarm then
        pcall(function() cwc:SetArmed(LO.slot(), NET.rarm) end)
    end
    NET.pt("·配装·出收鞘", pt)
end

-- §249 报告 §2.4 与 11.20 QuickCharge：这些招有 BD、会打人，但被 isAttackAbility / LO.isEdgeAttack 的排除词挡住
-- （ToZui / Stance / GuardPoint / 名字不带 GA_Hun_ 前缀）。表驱动，别在函数里再散字符串。
-- 值 "edge" = 影之武装（LO.isEdgeAttack 也认，平衡按 0.35 那套）；"atk" = 只算攻击（主武器，不套影武系数）。
-- 不加 GA_Hun_DualHook_GEx_C：抓取处决，对局里禁用（报告 §2.4 / §3.6）。
ATK_EXTRA = {
    GA_Hun_ChiZheCanJian_C_ToZui_C = "atk",
    GA_Hun_YanYueDao_Stance_C = "atk",
    GA_TieKuangQuanTao_GuardPoint_C = "edge",
    GA_TigerCannon_QuickCharge_C = "edge",
    GA_XieShan_LightningIce_PerfectDeflect_C = "atk",
    GA_XieShan_LightningIce_PerfectDeflect_FullCharge_C = "atk",
}

-- 影之武装的攻击技能（开判定窗口用）：路径在 ShachiAbility/ 下，排除被动 / 处决 / 架势类
function LO.isEdgeAttack(n)
    if ATK_EXTRA[n] == "edge" then return true end      -- §249 铁矿拳套 GuardPoint：路径在 ShachiAbility/，但名字带 GuardPoint
    LO.edgeCache = LO.edgeCache or {}
    local c = LO.edgeCache[n]
    if c ~= nil then return c end
    local idx, yes = LO.index(), false
    for _, path in ipairs(idx and idx.map[n] or {}) do
        if path:find("/ShachiAbility/", 1, true) then yes = true end
    end
    for _, bad in ipairs({ "Passive", "Execution", "GuardPoint", "Charge_C", "ChargeBase", "Stance", "Equip", "Switch" }) do
        if n:find(bad, 1, true) then yes = false end
    end
    LO.edgeCache[n] = yes
    return yes
end

-- ============================================================ 天赋 / 饰品被动同步（v0.17.2）
-- 伤害只在防守方算一次：对方打我 = 本机替身的攻击属性 × 我的真实防御。改属性的天赋 / 饰品已经随 att= 过来了，
-- 缺的是"触发型"被动（它们是挂在角色身上的 GA）。替身生成时复制的是**本机玩家**的天赋，不对。
-- 做法：发送方 pas= 列出自己生效的天赋 / 饰品被动；接收方把替身身上不在列表里的清掉（ClearAbility），缺的给上（K2_GiveAbility）。
function LO.isPas(n)
    return n:find("^GA_Talent_") or n:find("^GA_Accessory_") or n:find("^BP_GA_Accessory_")
end

function LO.encodePas(p1)
    local list = {}
    for n in pairs(activeAbilities(p1, LO.isPas) or {}) do     -- §82.6 只看天赋 / 饰品那几格（以前每 3 秒读全部，~26 ms 尖峰）
        if LO.isPas(n) then list[#list + 1] = n end
    end
    table.sort(list)
    return table.concat(list, ",")
end

-- §118 武器效果同步（用户转达的内测反馈："白影、刺骨混沌冰冻不同步，A 看 B 冰冻，B 自己不会被冰冻"）。
-- 冰冻积累不全在招式里：白影的升级 GE_Baiying_FrozenReinforced_Lv1–3 / LockFrozenWhileBlocked（攻击加冰冻积累、
-- 被格挡也积累）、混沌冰形态的 GE_Chaos_FrostBuff 都是挂在攻击者身上的 GE。A 本机是真 A 砍替身 B，有这些 GE → 替身冻住；
-- B 本机是替身 A 砍真 B，替身没有 → 积累不够、B 不冻。发送方 wge= 列出自己身上的武器效果（LO.weaponEffects），
-- 接收方给替身补上、对方没有了的（只限我们上的）去掉
function LO.encodeWge(p1)
    if SHIELD then pcall(SHIELD.watchMine, p1) end           -- §302 我换下拙壁盾：清一次残留
    local list = LO.weaponEffects(p1)
    if LO.wgeLogs == nil then
        LO.wgeLogs = true
        out("我的武器效果（发给对方的 wge=）：%s", list and (#list > 0 and table.concat(list, " ") or "（无）") or "读不到 ActiveGameplayEffects")
    end
    -- §163 影之武装的升级（只在装着时挂）变了就记一行（前 20 次），实测看贪狼铸魂 GE_TanLang_Evolution 发没发出去
    local sq = {}
    for _, id in ipairs(list or {}) do if id:sub(1, 12) == "ShaqiWeapon/" then sq[#sq + 1] = id:sub(13) end end
    sq = table.concat(sq, " ")
    if list and sq ~= (LO.wgeSq or "") and (LO.wgeSqN or 0) < 20 then
        LO.wgeSqN = (LO.wgeSqN or 0) + 1
        out("我的影之武装升级（wge=）：%s", sq ~= "" and sq or "（无）")
    end
    if list then LO.wgeSq = sq end
    -- §349 我身上的武器状态（魔剑 / 狂暴 / 双钺强化 / 鸣剑）变了记一行（前 60 次）：复测看发没发出去、双钺二阶在不在效果表里
    local stl = {}
    for _, id in ipairs(list or {}) do
        if (LO.WGE_STATE and LO.WGE_STATE[id]) or id:find("LuanYing_Buff", 1, true) then stl[#stl + 1] = id:match("([%w_]+)$") end
    end
    stl = table.concat(stl, " ")
    if list and stl ~= (LO.wgeSt or "") and (LO.wgeStN or 0) < 60 then
        LO.wgeStN = (LO.wgeStN or 0) + 1
        out("§349 我的武器状态（wge= 发给对方）：%s", stl ~= "" and stl or "（无）")
    end
    if list then LO.wgeSt = stl end
    return list and table.concat(list, ",") or ""
end

-- §223 观战替身也用这一套：wge / st 由调用方给（st = 这个替身自己的记录表）；不给 = 对战替身（NET.rwge，记录在 LO 上）
function LO.syncWge(pup, wge, st)
    if st == nil then wge, st = NET.rwge, LO end
    if wge == nil then return end          -- 旧版对方没有这个字段：不动替身
    if SHADOWPASSIVES then SHADOWPASSIVES.puppetStep(pup, G.now()) end
    local pp = pathOf(pup)
    local zmOwn = st == LO and NET.rzmb ~= nil        -- §349 对方自己算损血增伤（zmb=）：替身不挂那个 GE，防算两次
    local key = pp .. "|" .. wge .. (zmOwn and "|zm" or "")
        .. (SHADOWPASSIVES and SHADOWPASSIVES.blocked(SHADOWPASSIVES.paths[1]) and "|shadow" or "")
    if key == st.wgeKey then return end
    local tick = ST and ST.ticks or 0
    if st.wgePendingKey == key and tick >= (st.wgeRetryFrom or 0) and tick < (st.wgeRetryAt or 0) then return end
    st.wgeKey = nil
    if st.wgeFor ~= pp then st.wgeFor, st.wgeOn = pp, {} end
    local want, added, removed, n, complete = {}, {}, {}, 0, true
    for id in wge:gmatch("[%w_/]+") do
        n = n + 1
        if not (zmOwn and id == ABUF.ZM_GE)
            and not (SHADOWPASSIVES and SHADOWPASSIVES.blocked(id)) then want[id] = true end
    end
    -- 11.26 游龙头"在线第二炮和真人不一样"：替身补效果以前按 pairs 的随机顺序，GE_YouLongHead_WaterCannon 先于 _V2 挂上时
    -- 替身放出的是单发水炮（动作 Hun_ShaChi_YouLongTou_Skill_01_Start_Montage，11-24 13:57:35 / 11-25 15:46:14），
    -- 真人是连环水炮（AM_Hun_YouLongHead_WaterCannon_Launch_Normal_V2）；先 _V2 后基础那次（11-23 15:03 / 15:04）替身动作和真人一样。
    -- 改：按名字排好，<X>_V2 排在 <X> 前面；<X>_V2 这次新挂、<X> 已经挂着时，把 <X> 摘掉跟在后面重挂
    local order = {}
    for id in pairs(want) do order[#order + 1] = id end
    table.sort(order, function(a, b)
        if a == b .. "_V2" then return true end
        if b == a .. "_V2" then return false end
        return a < b
    end)
    for _, id in ipairs(order) do
        local base = id:match("^(.+)_V2$")
        if base and want[base] and st.wgeOn[base] and not st.wgeOn[id] and not CHG.applied[pp .. "|" .. LO.wgePath(id)] then
            local ok, removedGE = pcall(LO.removeGE, pup, LO.wgePath(base), "替身武器效果 " .. base .. "（_V2 后到，摘掉重挂）")
            if ok and removedGE == true then st.wgeOn[base], CHG.applied[pp .. "|" .. LO.wgePath(base)] = nil, nil end
        end
    end
    for _, id in ipairs(order) do
        local ck = pp .. "|" .. LO.wgePath(id)            -- 和 CHG.upgrade 同一个记号：§92.7 补过的不再上
        if not st.wgeOn[id] and not CHG.applied[ck] then
            local ok, applied, handle = pcall(LO.applyGE, pup, LO.wgePath(id), "替身武器效果 " .. id)
            local value = ok and applied == true and rawProp(handle, "Handle") or nil
            if type(value) == "number" and value >= 0 then
                st.wgeOn[id], CHG.applied[ck] = true, true
                added[#added + 1] = id
            else complete = false end
        end
    end
    for id in pairs(st.wgeOn) do
        if not want[id] then
            local allowed = not (SHADOWPASSIVES and SHADOWPASSIVES.blocked(id)) or SHADOWPASSIVES.allowRemove(pup, LO.wgePath(id))
            local ok, removedGE = false, false
            if allowed then ok, removedGE = pcall(LO.removeGE, pup, LO.wgePath(id), "替身去掉武器效果 " .. id) end
            if ok and removedGE == true then
                st.wgeOn[id], CHG.applied[pp .. "|" .. LO.wgePath(id)] = nil, nil
                removed[#removed + 1] = id
            else complete = false end
        end
    end
    -- A failed add/remove is not cached as success; retries are per actor/state and bounded by ticks.
    if complete then
        st.wgeKey, st.wgePendingKey, st.wgeRetryAt, st.wgeRetryFrom = key, nil, nil, nil
    else
        st.wgePendingKey, st.wgeRetryFrom, st.wgeRetryAt = key, tick, tick + 30
    end
    if #added + #removed > 0 then
        out("替身武器效果同步：对方 %d 个；补上 %s；去掉 %s", n, #added > 0 and table.concat(added, " ") or "-",
            #removed > 0 and table.concat(removed, " ") or "-")
        -- §349 攻击方状态（魔剑 / 狂暴 / 双钺强化 / 鸣剑）挂上 / 摘掉单独记一行，复测看这行
        local sa = {}
        for _, id in ipairs(added) do if LO.WGE_STATE and LO.WGE_STATE[id] or id:find("LuanYing_Buff", 1, true) then sa[#sa + 1] = "+" .. id:match("([%w_]+)$") end end
        for _, id in ipairs(removed) do if LO.WGE_STATE and LO.WGE_STATE[id] or id:find("LuanYing_Buff", 1, true) then sa[#sa + 1] = "-" .. id:match("([%w_]+)$") end end
        if #sa > 0 then
            if st == LO then LO.dirty = LO.dirty or "§349 对方武器状态" end     -- 魔剑 / 狂暴改攻击：下一帧 LO.apply 按新乘数重写
            out("§349 替身武器状态跟着对方：%s", table.concat(sa, " "))
        end
    end
end

-- ============================================================ §349 攻击方身上的武器状态加伤（替身同步 + 斩马刀损血增伤）
-- 原理：挨打方掉多少血由挨打方本机的替身放招算，攻击方自己身上的状态没同步到替身，线上就没有这份加伤
-- （11-16 两开：斩马刀放血后 A 137 = 不放血 137）。分三类：
--  ① 状态 GE（黑魔伤魔剑 / 妖锯狂暴 / 天煞双钺强化一二阶，LO.WGE_STATE；乱莺鸣剑 Buff 以前就发）随 wge= 发，替身挂上同一个 GE →
--     标签门控的额外剑气 / 高倍率判定游戏自己放。发送时机按事件：我放 / 收这几把武器的招后几帧重算 wge=（以前只每 90 帧一次，
--     鸣剑 10 秒的状态前 3 秒的招赶不上）
--  ② 改攻击属性的状态（魔剑 / 狂暴 Attack ×1.2、ShachiAttack ×0.33）：标准数值把攻击锁成基准，STD.writeAttrs（本机）/ LO.apply（替身）
--     都按 STD.stateMods 的乘数锁（以前每 2 秒写回 200：11-16 15:37:31 C1 后 Attack 200→240，15:37:33"属性被改回去了，重写 240→200"）
--  ③ 斩马刀损血增伤（原生 GA_ZhanMa_SustainedBloodPassive：DamageBonusPerSecond / MaxDamageBonus 0.25，按"身上有待结算的虚血"计时；
--     替身血量是同步写进去的、没有虚血，复现不了）：攻击方按模型自己算，发 zmb=<伤害加成>:<杀气加成>；挨打方替身攻击力 ×(1 + 加成)，
--     替身不挂 GE_ZhanMa_SustainedBlood（LO.syncWge）。模型（11-16 木桩 + 两开）：放血招（B / BB / AB …）出手后约 1 秒开始计时，
--     每秒 +0.02（木桩 B 1.04 → B 1.14 → BB 1.16 → A 1.20 → AA 1.22 → AAA 1.24，一秒一下），上限 0.25；最后一次放血 12 秒后
--     虚血结算（两开 B / BB 后都是 12 秒自己掉血 309 / 463），计时结束
ABUF = { TRIG = { "HeiMoShang", "YuuBlade", "ShuangYue", "LuanYing" },
         ATK_GE = { GE_Hun_HeiMoShang_Buff = true, GE_Hun_YuuBlade_Buff = true },
         ZM_GE = "ZhanMaBlade/UpgradeData/GE_ZhanMa_SustainedBlood",
         ZM_CDO = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/ZhanMaBlade/UpgradeData/GA_ZhanMa_SustainedBlood_BP.Default__GA_ZhanMa_SustainedBlood_BP_C",
         ZM_TRIG = "^GA_Hun_ZhanMa_A*B+_C$", ZM_LAG = 1.0, ZM_DELAY = 12.0, ZM_SANE = 0.5,
         ZM_DEF = { DamageBonusPerSecond = 0.02, MaxDamageBonus = 0.25, AngerDamageBonusPerSecond = 0, MaxAngerDamageBonus = 0 },
         ZM_KEYS = { "DamageBonusPerSecond", "MaxDamageBonus", "AngerDamageBonusPerSecond", "MaxAngerDamageBonus" },
         zm = nil, zmP = nil, zmTry = 0, zmLogs = 0, zmCat = "0", due = {}, pupSig = {} }

-- 我放 / 收一个技能（netSend 里新出现 / 消失的那一帧调，事件触发）：这几把武器的招 → 几帧后重算 wge=；放血招 → 开始 / 续上计时
function ABUF.onAbility(n, tn, started)
    for _, k in ipairs(ABUF.TRIG) do
        if n:find(k, 1, true) then
            local t = ST.ticks
            if #ABUF.due < 8 then
                if started then ABUF.due[#ABUF.due + 1] = t + 3; ABUF.due[#ABUF.due + 1] = t + 20     -- 状态多在出手后一会儿才挂上
                else ABUF.due[#ABUF.due + 1] = t + 2 end
            end
            break
        end
    end
    if started and n:match(ABUF.ZM_TRIG) then ABUF.zmHit(tn) end
end

-- netSend 算 wge= 前问：有到点的就重算（到点的清掉）
function ABUF.wgeDue(ticks)
    local hit = false
    for i = #ABUF.due, 1, -1 do
        if ticks >= ABUF.due[i] then hit = true; table.remove(ABUF.due, i) end
    end
    return hit
end

-- 损血增伤的参数：游戏默认对象上读（原生默认值，资产里只写了 MaxDamageBonus 0.25）；读不到 3 次按实测
function ABUF.zmParams()
    if ABUF.zmP then return ABUF.zmP end
    ABUF.zmTry = ABUF.zmTry + 1
    local got = LO.cdoNums and LO.cdoNums(ABUF.ZM_CDO, ABUF.ZM_KEYS)
    local r = got and got.DamageBonusPerSecond
    if r and r > 0 and r < 1 then
        local p = {}
        for _, k in ipairs(ABUF.ZM_KEYS) do p[k] = got[k] or ABUF.ZM_DEF[k] end
        ABUF.zmP = p
        out("§349 斩马刀损血增伤参数（游戏默认对象）：伤害每秒 +%.3f、上限 %.2f；杀气每秒 +%.3f、上限 %.2f", p.DamageBonusPerSecond,
            p.MaxDamageBonus, p.AngerDamageBonusPerSecond, p.MaxAngerDamageBonus)
    elseif ABUF.zmTry >= 3 then
        ABUF.zmP = ABUF.ZM_DEF
        out("§349 斩马刀损血增伤参数：默认对象读不到（%s），按 11-16 木桩实测 每秒 +0.02、上限 0.25（杀气加成不算）",
            got and "DamageBonusPerSecond 不对" or "对象没载入")
    end
    return ABUF.zmP or ABUF.ZM_DEF
end

-- 我放了放血招：没在计时（或上一段虚血已经结算）→ 约 1 秒后开始计时；结束时间往后推到这次 + 12 秒
function ABUF.zmHit(tn)
    local z = ABUF.zm
    if not z or tn >= z.endAt then z = { start = tn + ABUF.ZM_LAG }; ABUF.zm = z end
    z.endAt = tn + ABUF.ZM_LAG + ABUF.ZM_DELAY
end

-- 现在的加成（纯函数）：返回 伤害加成, 杀气加成
function ABUF.zmBonus(z, tn, p)
    if not z or tn >= z.endAt or tn <= z.start then return 0, 0 end
    local s = tn - z.start
    return math.min(p.MaxDamageBonus or 0, (p.DamageBonusPerSecond or 0) * s),
        math.min(p.MaxAngerDamageBonus or 0, (p.AngerDamageBonusPerSecond or 0) * s)
end

-- 发：我身上有损血增伤这件升级（wge= 里有）才发 zmb=（发了 = 新版，对方替身就不挂那个 GE、按这个数乘）
function ABUF.zmWire(tn)
    if not (NET.wgeStr and NET.wgeStr:find(ABUF.ZM_GE, 1, true)) then return "" end
    local p = ABUF.zmParams()
    local d, a = ABUF.zmBonus(ABUF.zm, tn, p)
    if ABUF.zm and tn >= ABUF.zm.endAt then ABUF.zm = nil end
    local cat = d <= 0 and "0" or (d >= (p.MaxDamageBonus or 0) - 1e-6 and "max" or "up")
    if cat ~= ABUF.zmCat then
        ABUF.zmCat, ABUF.zmLogs = cat, ABUF.zmLogs + 1
        if ABUF.zmLogs <= 60 then
            out("§349 我的斩马刀损血增伤：%s（发 zmb=%.2f:%.2f）", cat == "0" and "结束 / 没在损血" or (cat == "max" and "到上限" or "开始计时"), d, a)
        end
    end
    return string.format("zmb=%.2f:%.2f\n", d, a)
end

-- 收：对方的 zmb=（新版才有）→ 伤害加成, 杀气加成；没有 = 0, 0。超过 ZM_SANE 的按 ZM_SANE（游戏上限 0.25）
function ABUF.rzm()
    local s = NET.rzmb
    if type(s) ~= "string" then return 0, 0 end
    local d, a = s:match("^([%d%.]+):([%d%.]+)")
    d, a = tonumber(d) or 0, tonumber(a) or 0
    return math.max(0, math.min(d, ABUF.ZM_SANE)), math.max(0, math.min(a, ABUF.ZM_SANE))
end

-- 11-26 AI 木桩 V2：纯加属性饰品的效果（GE_Accessory_<名>_LvN）挂到替身上 / 不要了摘掉。
-- 每个替身每种效果只挂一份（st.pasGE 记着挂在哪个替身上；换了替身就从头挂）
function LO.syncPasGE(pup, wantGE, st)
    local who = pathOf(pup)
    local rec = st.pasGE
    if not rec or rec.who ~= who then rec = { who = who, on = {} }; st.pasGE = rec end
    local added, removed = {}, {}
    for n, path in pairs(rec.on) do
        if not wantGE[n] then
            LO.removeGE(pup, path, "AI 饰品效果：摘掉 " .. n)
            rec.on[n] = nil; removed[#removed + 1] = n
        end
    end
    for n in pairs(wantGE) do
        if not rec.on[n] then
            local base, lv = n:match("^GE_Accessory_(.+)_Lv(%d)$")
            local path = base and ACC.gePath(base, lv)
            if path and LO.applyGE(pup, path, "AI 饰品效果：挂 " .. n) then rec.on[n] = path; added[#added + 1] = n end
        end
    end
    if #added + #removed > 0 then
        out("替身饰品效果同步：挂上 %s；摘掉 %s", #added > 0 and table.concat(added, " ") or "-", #removed > 0 and table.concat(removed, " ") or "-")
    end
end

-- §223 观战替身也用这一套：pas / st 同 LO.syncWge
function LO.syncPas(pup, pas, st)
    if st == nil then pas, st = NET.rpas, LO end
    if pas == nil then return end
    local std = STD.active()
    local accMode = ACC.mode()
    local key = pathOf(pup) .. "|" .. pas .. (std and "|std" or "") .. "|acc" .. accMode .. "|ban" .. ACC.banNow()   -- §176
    if key == st.pasKey then
        if st.pasReportAt and ST.ticks >= st.pasReportAt then
            st.pasReportAt = nil
            local now = {}
            for n in pairs(activeAbilities(pup) or {}) do if LO.isPas(n) then now[#now + 1] = n end end
            table.sort(now)
            out("  被动同步 2 秒后替身生效的被动：%s；Amplification_Fire=%s", #now > 0 and table.concat(now, " ") or "（无）",
                tostring(attrOf(pup, "Amplification_Fire")))
        end
        return
    end
    local want, wantGE = {}, {}
    for n in pas:gmatch("[%w_]+") do                          -- §170.1 饰品按房间设置换级 / 失效
        local t = ACC.pasName(n, accMode)
        -- 11-26 AI 木桩 V2：AI 装备里的纯加属性饰品发的是效果短名 GE_Accessory_<名>_LvN（真人的 pas= 只有技能）→ 按效果挂到替身上
        if t and t:find("^GE_Accessory_") then wantGE[t] = true
        elseif t then want[t] = true end
    end
    if std then
        for _, n in ipairs(STD.TALENT_GA) do want[n] = true end      -- §144 天赋按基准
        for n, info in pairs(STD.BLOCK_TAL) do if STD.blockOn(n) then want[info.ga] = nil end end     -- §232 屏蔽的天赋替身也不给
    end
    local asc = ascOf(pup)
    if not valid(asc) then return end
    LO.syncPasGE(pup, wantGE, st)
    local have, cleared = {}, {}
    local items = rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    local specs = {}
    local scanned = eachArr(items, function(_, spec)
        local okC, n = G.abilitySpecClass(spec)
        if okC and LO.isPas(n) then
            have[n] = true
            if not want[n] then specs[#specs + 1] = { n = n, h = rawProp(rawProp(spec, "Handle"), "Handle") } end
        end
    end)
    -- 未完整遍历时等下次，避免把尚未看到的被动当成缺失。
    if not scanned then return end
    st.pasKey, st.pasReportAt = key, ST.ticks + 60
    -- 遍历完再清，别在遍历数组时改它
    for _, s in ipairs(specs) do
        local ok, err = pcall(function() asc:ClearAbility({ Handle = s.h }) end)
        cleared[#cleared + 1] = s.n .. (ok and "" or ("（失败 " .. tostring(err) .. "）"))
    end
    local given = {}
    -- 上面已确认 have 中没有待补的被动。由 LO.give 按需找类，技能变了让回放表下次重建。
    local map = {}
    ST.abMapKey = nil
    for n in pairs(want) do
        if not have[n] then
            local cls = LO.give(pup, n, map)
            local okA = false
            if cls then pcall(function() okA = asc:TryActivateAbilityByClass(cls, true) end) end
            given[#given + 1] = n .. (cls and (okA and "（已激活）" or "（已给，激活返回 false，可能本来就自动激活）") or "（给不了）")
        end
    end
    out("替身被动同步：对方 %d 个；清掉替身原有的 %d 个 %s；补上 %d 个 %s；Amplification_Fire=%s",
        (function() local k = 0 for _ in pairs(want) do k = k + 1 end return k end)(),
        #cleared, table.concat(cleared, " "), #given, table.concat(given, " "), tostring(attrOf(pup, "Amplification_Fire")))
end


end
