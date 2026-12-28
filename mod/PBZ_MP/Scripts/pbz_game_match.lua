-- pbz_game_match.lua —— 从 pbz_game.lua 原样搬出来的一段：对局用：动画实例、补满、背包、锁血 / 替身属性与生成 / Boss 血条（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local out, ST, MATCH, PLACE_DIST, LO, E, full, pathOf = P__.out, P__.ST, P__.MATCH, P__.PLACE_DIST, P__.LO, P__.E, P__.full, P__.pathOf
local valid, try, rawProp, short, sameObj, fnameStr, eachArr, getP1PC = P__.valid, P__.try, P__.rawProp, P__.short, P__.sameObj, P__.fnameStr, P__.eachArr, P__.getP1PC
local getP1, puppet, now, attrOf, hpOf, attrAll, setAttr, ascOf = P__.getP1, P__.puppet, P__.now, P__.attrOf, P__.hpOf, P__.attrAll, P__.setAttr, P__.ascOf
local factionComp, factionName, anyToStr, tagNames, placeInFront, tagReport, geLockHealthClass = P__.factionComp, P__.factionName, P__.anyToStr, P__.tagNames, P__.placeInFront, P__.tagReport, P__.geLockHealthClass
-- ============================================================ 对局用（原在 M4 闭包里）：动画实例、补满、背包、自己锁血

-- 【适配】Mesh:GetAnimInstance()
local function animOf(actor)
    local m = valid(actor) and rawProp(actor, "Mesh") or nil
    if not valid(m) then return nil end
    local ok, an = pcall(function() return m:GetAnimInstance() end)
    return (ok and valid(an)) and an or nil
end

-- 【适配】AnimInstance:Montage_Stop(0.2, 当前蒙太奇)（倒地动作停住后站起）
local function standUp(actor)
    local an = animOf(actor)
    if not an then return end
    local ok, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if ok and valid(mt) then pcall(function() an:Montage_Stop(0.2, mt) end) end
end

-- v0.10.5 用户反馈：补满后血条 UI 不更新（还显示空血，挨一下打才刷新）。直接写属性绕过了 GAS 的属性变化通知。
-- 改成先施加游戏自己的回满效果（会走通知），没补满再直接写兜底。候选来自 pak 扫描（名字表引用 Health/Health_Max）
local HEAL_GES = {
    "/Game/PBZContent/DataTable/Character/GameplayEffects/GE_RevocerHealthAndAnger",   -- 血 + 杀气
    "/Game/PBZContent/Blueprint/Item/GameplayEffect/GE_RegenFullHealth",
}

-- 2026-11-05 10:23:36 崩溃（第 2 回合倒计时补满时）：以前把找到的类对象存在 MATCH.healCls 里永久复用。LoadAsset 来的蓝图类
-- 没有别的东西引用，会被引擎垃圾回收；Lua 手里的引用不拦着回收，之后拿已释放的类去 BP_ApplyGameplayEffectToSelf，
-- 引擎检查"是不是 GameplayEffect 子类"时读到垃圾（dump：PBZ.exe+0x4cabbb8 IsChildOf，栈下面是 UE4SS 的 Lua 调用）。
-- 现在只记"哪个路径能用"，每次用时 StaticFindObject 现找（被回收了就找不到 → 重新 LoadAsset）。类对象不要跨 tick 缓存
-- 【适配】回满 GE 类（GE_RevocerHealthAndAnger / GE_RegenFullHealth），StaticFindObject / LoadAsset（v0.10.5）
local function healClass()
    if MATCH.healPath == false then return nil end        -- 两个候选都没有：不再找
    for _, pkg in ipairs(HEAL_GES) do
        local name = pkg:match("([^/]+)$")
        local path = pkg .. "." .. name .. "_C"
        if MATCH.healPath == nil or MATCH.healPath == path then
            local cls = StaticFindObject(path)
            if not valid(cls) and type(LoadAsset) == "function" then
                if (MATCH.healLoads or 0) < 5 then out("  [步骤] LoadAsset(%s)", path) end
                MATCH.healLoads = (MATCH.healLoads or 0) + 1
                pcall(function() LoadAsset(path) end)
                cls = StaticFindObject(path)
            end
            if MATCH.healPath == nil then out("  回满效果 %s：%s", name, valid(cls) and "找到" or "没有") end
            -- 12-09 用户实测：回满效果用完就被回收，第 2 回合起每回合倒计时都要同步读盘一次（那一帧 184 ms）。
            -- 读到后放进 §520 防回收名单（root set 里的 ObjectLibrary 引用着，不会再被回收，上面 10:23 那种旧指针也就不会出现）；
            -- 离开房间 / 换世界时随标签 base 一起放掉，下次照旧读。仍然每次 StaticFindObject 现找（留住时是命中，几乎不花时间）
            if valid(cls) and LO.keepObj then pcall(LO.keepObj, cls, "base", path) end
            if valid(cls) then MATCH.healPath = path; return cls, name end
        end
    end
    if MATCH.healPath == nil then MATCH.healPath = false end
    return nil
end

-- 【适配】BP_ApplyGameplayEffectToSelf(回满 GE)，没满再直接写 Health / Shachi
local function refill(actor)
    local hm, sm = attrOf(actor, "Health_Max"), attrOf(actor, "Shachi_Max")
    local hp0, sh0 = hpOf(actor) or 0, attrOf(actor, "Shachi") or 0
    if not ((hm and hp0 < hm - 0.5) or (sm and sh0 < sm - 0.5)) then return end
    local cls, name = healClass()
    local how = "直接写"
    if cls then
        local asc = ascOf(actor)
        local ok, r = pcall(function() return asc:BP_ApplyGameplayEffectToSelf(cls, 1.0, {}) end)
        how = string.format("%s（%s）", name, ok and "已施加" or ("失败 " .. tostring(r)))
    end
    local hp1, sh1 = hpOf(actor) or 0, attrOf(actor, "Shachi") or 0
    if hm and hp1 < hm - 0.5 then setAttr(actor, "Health", hm); how = how .. " + 血量直接写" end
    if sm and sh1 < sm - 0.5 then setAttr(actor, "Shachi", sm); how = how .. " + 杀气直接写" end
    if (MATCH.refillLogs or 0) < 12 then
        MATCH.refillLogs = (MATCH.refillLogs or 0) + 1
        out("补满：%s；血量 %.0f → 效果后 %.0f → %.0f；杀气 %.0f → 效果后 %.0f → %.0f", how, hp0, hp1,
            hpOf(actor) or -1, sh0, sh1, attrOf(actor, "Shachi") or -1)
    end
end

-- 补满药瓶（v0.10.10）。v0.10.9 探针：药瓶归背包子系统 PBZBackPackSubsystem 管，
-- ClearMedicineUseTime(MedicineID:Name) 清掉"已用次数"；当前装备的两瓶是 TopMedicineID / BottomMedicineID
-- 【适配】FindFirstOf("PBZBackPackSubsystem")（药瓶，v0.10.9）
function E.backpack()
    if valid(MATCH.bp) then return MATCH.bp end
    local ok, b = pcall(function() return FindFirstOf("PBZBackPackSubsystem") end)
    MATCH.bp = (ok and valid(b)) and b or nil
    return MATCH.bp
end

-- 自己锁血：和替身同一个 GE（v0.9.24 实测能施加，Health_Min → 0.01）
-- 【适配】自己 ASC:BP_ApplyGameplayEffectToSelf(GE_LockHealth)（对局锁血，§20）
local function lockSelf(p1)
    -- 换了角色（读档 / 真死后复活）旧锁就不算数
    if MATCH.lock and MATCH.lockFor == pathOf(p1) then return true end
    MATCH.lock = nil
    local cls = geLockHealthClass()
    local asc = ascOf(p1)
    if not (cls and valid(asc)) then
        out("!! 自己锁血失败：%s", cls and "没有 ASC" or "找不到 GE_LockHealth")
        return false
    end
    out("  [步骤] 自己 BP_ApplyGameplayEffectToSelf(GE_LockHealth)")
    local ok, r = pcall(function() return asc:BP_ApplyGameplayEffectToSelf(cls, 1.0, {}) end)
    MATCH.lock = (ok and type(r) == "table" and r.bPassedFiltersAndWasExecuted == true) and r or nil
    MATCH.lockFor = pathOf(p1)
    out("  自己锁血：%s，返回 %s；之后 %s；Health_Min=%s", ok and "调用成功" or ("失败 " .. tostring(r)),
        anyToStr(r), tagReport(p1), tostring(attrOf(p1, "Health_Min")))
    return MATCH.lock ~= nil
end

-- 解除：按来源效果类移除（参数是类 + 对象 + 整数，都是验证过安全的类型；不传句柄结构体）
-- 【适配】自己 ASC:RemoveActiveGameplayEffectBySourceEffect(GE_LockHealth, nil, -1)
local function unlockSelf(p1, why)
    if not MATCH.lock then return end
    MATCH.lock = nil
    local asc, cls = ascOf(p1), geLockHealthClass()
    out("解除自己的锁血（%s）", why)
    out("  [步骤] RemoveActiveGameplayEffectBySourceEffect(GE_LockHealth, nil, -1)")
    local ok, err = pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(cls, nil, -1) end)
    local rep = tagReport(p1)
    out("  调用%s；之后 %s；Health_Min=%s", ok and "成功" or ("失败 " .. tostring(err)), rep,
        tostring(attrOf(p1, "Health_Min")))
    if rep:find("CanNotBeExecuted=true", 1, true) then
        out("!! 锁血没解除：你现在打不死、也不能被处决。重启游戏即可清除（这个效果不进存档）")
    end
end

-- ============================================================ 替身：属性对齐、生成 / 藏起（v0.13.0 独立角色）

-- 替身默认是 1 级属性（850 血 / 攻击 100），两刀就死；对练时抄玩家1 的数值
local COPY_ATTRS = { "Level", "Health_Max", "Health", "Attack", "Shachi_Max", "Shachi",
                     "ShachiAttack", "Infliction_Max" }

-- 【适配】按 COPY_ATTRS 把玩家1 的属性写进替身（attrOf / setAttr）
local function copyStats(from, to)
    if valid(from) and valid(to) and not sameObj(from, to) then
        local key = pathOf(to)
        if key ~= "<invalid>" then
            local e = LO.buffPuppets[key]
            if not (e and sameObj(e.actor, to)) then LO.buffPuppets[key] = { actor = to } end
            LO.buffDirty(to)
            local ok, err = pcall(LO.buffHudStep, from, now())
            if not ok then out("!! 替身 Buff HUD -> %s", tostring(err)) end
        end
    end
    local parts = {}
    for _, n in ipairs(COPY_ATTRS) do
        local v = attrOf(from, n)
        -- v0.6.3 实测：玩家残血时重建替身，替身也只有残血。血量直接给满
        if n == "Health" then v = attrOf(from, "Health_Max") or v end
        if v ~= nil then
            setAttr(to, n, v)
            parts[#parts + 1] = string.format("%s=%s", n, tostring((attrOf(to, n))))
        end
    end
    out("替身属性已对齐玩家1（写后回读）: %s", table.concat(parts, " "))
end

-- 【适配】替身 Health <= 0
local function puppetDead()
    local c = hpOf(puppet())
    return c ~= nil and c <= 0
end

-- v0.13.0：对手改用"独立角色"（SpawnActor 玩家同类 + AIController），不再 CreatePlayer。
-- 原因（2026-11-04 自测）：CreatePlayer 多出一个本地玩家后游戏菜单永久打不开（移除后也不恢复，根因在 CommonUI 深处没查清）；
-- 独立角色菜单正常、站在地上、124 个技能、出招能伤人（-973.4）。销毁玩家类角色会崩（v0.11.0），所以"移除"= 原地藏起来复用
-- §237 藏起来的替身还能被锁定（内测 11-10 v0.32.1"和 AI 打完有多个锁定空气"）：藏起 + 关碰撞挡不住游戏的锁定，
-- 阵营又只有当前替身归 syncFaction 管——对局中藏起 / 作废的替身永远停在 Faction.Enemy，看不见却锁得上。
-- 藏之前改回友方（和对局外的替身一样，锁定只锁敌人）；far = true（作废、永不复用的）再挪到原地正上方 FAR_UP，出锁定距离。
-- 不往下挪：关了碰撞会掉到 KillZ 被引擎销毁 = 崩（v0.11.0）；停了移动不会往下掉
E.PARK_FAR_UP = 100000.0
-- 【适配】FactionComponent:SetFaction({TagName}) / K2_SetActorLocation(位置, 不扫, {}, 传送)
function E.parkQuiet(pup, far)
    local fc = factionComp(pup)
    local okF = valid(fc) and pcall(function() fc:SetFaction({ TagName = FName("Faction.Player") }) end)
    local okM = nil
    if far then
        local okL, l = pcall(function() return pup:K2_GetActorLocation() end)
        okM = okL and l and pcall(function()
            pup:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = l.Z + E.PARK_FAR_UP }, false, {}, true) end) or false
    end
    return string.format("阵营改友方%s%s", okF and "成功" or "失败",
        far and ("，挪到上方 " .. (okM and "成功" or "失败")) or "")
end

-- 【适配】替身 CharacterMovement:DisableMovement + SetActorHiddenInGame / SetActorEnableCollision（不销毁，v0.11.0 销毁会崩）
local STASH_UP = 100000.0
-- §226 藏起的替身挪到头顶 1 公里外：只藏起来 + 关碰撞，游戏的锁定照样能选中它（内测 11-11："AI 消失以后原地留下一个
-- 可以锁定的空气人"，每召一次 AI 多一个）。移动已停（MOVE_None），不会往下掉；复用时 placeInFront / 观战 spawnOne 会摆回来。
-- 已经藏着的不再挪（免得反复往上叠）。要在 SetActorHiddenInGame(true) 之前调
-- 【适配】Actor:IsHidden / K2_GetActorLocation / K2_SetActorLocation(瞬移)
local function stashAway(pup)
    if not valid(pup) then return end
    local okH, hid = pcall(function() return pup:IsHidden() end)
    if okH and hid then return end
    local l = try("stash loc", function() return pup:K2_GetActorLocation() end)
    if l then pcall(function() pup:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = l.Z + STASH_UP }, false, {}, true) end) end
end

-- 【适配】同上（藏起 + §226 stashAway）
local function removePuppet()
    local pup = puppet()
    if valid(pup) then
        local cm = rawProp(pup, "CharacterMovement")
        if valid(cm) then pcall(function() cm:DisableMovement() end) end
        stashAway(pup)
        pcall(function() pup:SetActorHiddenInGame(true) end)
        pcall(function() pup:SetActorEnableCollision(false) end)
        local q = E.parkQuiet(pup, false)       -- §237 复用的那个不挪远（复用时摆回你面前；§162 怀疑新替身瞬移太远会坏）
        ST.npcStore, ST.npcCtl = pup, ST.secondPC
        out("替身已藏起（不销毁，留着复用；%s）：%s", q, short(pathOf(pup)))
    end
    ST.secondPC, ST.secondPawn, ST.abList, ST.abIdx, ST.pupWeapon, ST.bareTest = nil, nil, nil, 0, nil, nil
    ST.watch.pup = {}
end

-- 【适配】World:SpawnActor(玩家1 的类) + SpawnActor(/Script/AIModule.AIController) + Possess（v0.13.0）；藏起的旧替身复用
function E.createPuppet()
    if valid(puppet()) and not puppetDead() then
        out("替身已存在: %s", short(pathOf(puppet())))
        placeInFront(puppet(), PLACE_DIST)
        return
    end
    if ST.stableTicks < 90 then out("世界还在加载（%d/90），等 3 秒再按", ST.stableTicks); return end
    local p1, pc = getP1(), getP1PC()
    if not (valid(p1) and valid(pc)) then out("!! 没有玩家1"); return end
    local pup, ctl = ST.npcStore, ST.npcCtl
    if valid(pup) then
        -- 复用藏起来的那个
        pcall(function() pup:SetActorHiddenInGame(false) end)
        pcall(function() pup:SetActorEnableCollision(true) end)
        local cm = rawProp(pup, "CharacterMovement")
        if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end      -- MOVE_Walking
        out("替身复用：%s", short(pathOf(pup)))
    else
        local okC, cls = pcall(function() return p1:GetClass() end)
        local world = try("npc world", function() return p1:GetWorld() end)
        local loc = try("npc loc", function() return p1:K2_GetActorLocation() end)
        if not (okC and valid(cls) and valid(world) and loc) then out("!! 造替身：取类 / 世界 / 位置失败"); return end
        local pos = { X = loc.X, Y = loc.Y, Z = loc.Z + 50.0 }
        pup = try("spawn npc", function() return world:SpawnActor(cls, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end)
        if not valid(pup) then out("!! 造替身：SpawnActor 失败"); return end
        -- 玩家类的 AIControllerClass 是空的（SpawnDefaultController 不生效），手动生成 AIController 再 Possess
        local aic = StaticFindObject("/Script/AIModule.AIController")
        ctl = valid(aic) and try("spawn aic", function()
            return world:SpawnActor(aic, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end) or nil
        local okP = valid(ctl) and pcall(function() ctl:Possess(pup) end)
        out("替身（独立角色）：%s；AI 控制器 %s，Possess %s", short(pathOf(pup)), short(pathOf(ctl)),
            okP and "成功" or "失败")
    end
    ST.secondPC, ST.secondPawn, ST.pupWeapon, ST.npcStore = ctl, pup, nil, nil
    -- 阵营交给 M4 的 syncFaction（对局外友方、对局中敌对）
    out("  ASC=%s  阵营=%s  控制器=%s", tostring(valid(ascOf(pup))), factionName(pup), short(pathOf(rawProp(pup, "Controller"))))
    copyStats(p1, pup)
    placeInFront(pup, PLACE_DIST)
    ST.watch.pup = {}
end

-- §116.2 只读诊断（用户 2026-11-06"不确定伤害数值对不对"）：本地 AI 的扣血 = 我打在本机替身身上、游戏算出的伤害 × 系数，
-- 替身只抄了 COPY_ATTRS（等级 / 血 / 攻击 / 杀气），防御类没抄。比一下我和替身的全部属性，看差在哪。
-- 每局变的（血量 / 杀气 / 精纯杀气 / 暗源 / 积累条）不比。返回 { {名字, 我的当前值, 替身的当前值, 我的基础值, 替身的基础值}, ... }, 属性总数
local ATTR_DIFF_SKIP = { Health = true, Shachi = true, UltimateCharge = true, UltimateChargeCount = true, SpiritShadow = true,
                         Infliction = true }
-- 【适配】attrAll(我) / attrAll(替身) 逐个比当前值和基础值，差超过 0.001 的列出来
function E.attrDiff(a, b)
    local la, lb = attrAll(a), attrAll(b)
    if not (la and lb) then return nil end
    local vb = {}
    for _, x in ipairs(lb) do vb[x.name] = x end
    local d = {}
    for _, x in ipairs(la) do
        local y = vb[x.name]
        if y and not ATTR_DIFF_SKIP[x.name] and type(x.cur) == "number" and type(y.cur) == "number"
            and (math.abs(x.cur - y.cur) > 0.001 or math.abs((x.base or 0) - (y.base or 0)) > 0.001) then
            d[#d + 1] = { x.name, x.cur, y.cur, x.base, y.base }
        end
    end
    return d, #la
end

-- 【适配】FindAllOf("Character") 里名字带 Monster、不是玩家1 / 替身的第一个
function E.findMonster()
    local chars = FindAllOf("Character")
    if not chars then return nil end
    local p1, pup = getP1(), puppet()
    for _, c in pairs(chars) do
        if valid(c) and not sameObj(c, p1) and not sameObj(c, pup) and full(c):find("Monster") then
            return c
        end
    end
    return nil
end

-- ============================================================ Boss 血条（v0.24.0：对手的血量 / 杀气用游戏自带的 Boss 血条显示，HANDOVER §68）
-- 资源：/Game/PBZContent/UI/Hud/WB_BossHPBar（W_FrontEndHUDLayout 的 BossPoint 槽位里生成），自带过场用的
-- ForSeq_UpdateHealth / ForSeq_UpdateShachi（参数是 0~1 百分比）、ForSeq_SetNameText（FText）。
-- 注册接口参考 Phantom Pact（它给对方那台机器的 Boss 显示血条）；只借思路，没抄代码。

-- 【适配】FindAllOf("PBZHUDLayout")（W_FrontEndHUDLayout_C 的 C++ 父类）、UserWidget:IsInViewport
-- 11.23 mp_probe(40)：换图后旧 HUD 挂在 GameInstance 下还没回收，以前 FindFirstOf 拿到的是旧的（不在屏幕上）→
-- RegisterBossHPBar"成功"但血条注册在看不见的 HUD 上（多人房 6 次）。改成挑在屏幕上的那个，都不在屏幕上就取最后一个（最新）；
-- 挑中的缓存在 E.HUDPICK，还在屏幕上就直接用，不每次 FindAllOf（helper 挂在 E 上，不占顶层 local）
-- 11.23 线上复测 mp_probe(41) 16:58:20：两个 HUD 的 IsInViewport 都是 false（HUD 不是直接加到视口上的），只能凭顺序猜，
-- 用户仍说换图后不行 → 改成打分：在屏幕上 +4、属于当前本地玩家控制器（GetOwningPlayer = 当前 PC）+2、可见 +1；
-- 同分取后面那个。多个 HUD 时把每个的打分依据写进日志，下次能直接看出挑的对不对
E.HUDPICK = { obj = nil }
function E.hudInView(h)
    local ok, v = pcall(function() return h:IsInViewport() end)
    return ok and v == true
end
-- 【适配】UserWidget:IsInViewport / GetOwningPlayer / GetVisibility
-- 本地双人（mods/couch）给 2P 也建了一份同类的界面：找"我的界面 / 血条"时跳过
function E.hudIsP2(w)
    if not (ST and ST.couchPC) then return false end
    local ok, o = pcall(function() return w:GetOwningPlayer() end)
    return ok and valid(o) and sameObj(o, ST.couchPC)
end
function E.hudScore(h, pc)
    local inv = E.hudInView(h)
    local okO, owner = pcall(function() return h:GetOwningPlayer() end)
    if okO and not valid(owner) then owner = nil end
    local mine = owner ~= nil and pc ~= nil and sameObj(owner, pc)
    local okV, vis = pcall(function() return h:GetVisibility() end)
    local shown = okV and (vis == 0 or vis == 3 or vis == 4)
    local sc = (inv and 4 or 0) + (mine and 2 or 0) + (shown and 1 or 0)
    return sc, string.format("屏幕上=%s 控制器=%s 可见性=%s", tostring(inv),
        mine and "当前" or (owner and "别的" or (okO and "空" or "?")), okV and tostring(vis) or "?")
end
-- §443 11-25 16:15 对决：游戏在 16:04–16:15 之间重建了一个 HUD（…_2147396979），旧的（…_2147402142）分数照样 3（屏幕上都读成 false、
-- 控制器都是当前），以前"缓存的还 ≥ 2 分就一直用" → 开局注册到看不见的旧 HUD、4 次重试都打在旧的上，40 秒后旧 HUD 被回收才换过去，
-- 新 HUD 上留着一条没人写的血条（无名血条）。现在：缓存的最多用到这一秒结束，每秒重扫一次；同分取最新建的
-- （对象名后缀越小越新：2147404768 → 2147402142 → 2147396979 依次建出来），名字读不到再按出现顺序取后面的
function E.hudSuffix(h)
    local ok, p = pcall(pathOf, h)
    return ok and tonumber(tostring(p or ""):match("_(%d+)$") or "") or nil
end
local function hudLayout()
    local P = E.HUDPICK
    local pc = getP1PC()
    local sec = os.time()
    if valid(P.obj) and P.at == sec and E.hudScore(P.obj, pc) >= 2 then return P.obj end
    P.at = sec
    local pick, best, bestSuf, n, rows = nil, -1, nil, 0, {}
    for _, h in pairs(FindAllOf("PBZHUDLayout") or {}) do
        if valid(h) and not E.hudIsP2(h) then
            n = n + 1
            local sc, why = E.hudScore(h, pc)
            local suf = E.hudSuffix(h)
            rows[#rows + 1] = string.format("  [%d] %s 分 %d（%s）", n, short(pathOf(h)), sc, why)
            local newer = suf == nil or bestSuf == nil or suf <= bestSuf
            if sc > best or (sc == best and newer) then pick, best, bestSuf = h, sc, suf end
        end
    end
    if pick and valid(P.obj) and not sameObj(pick, P.obj) then P.prev = P.obj end
    if pick and n > 1 and not sameObj(pick, P.obj) then
        out("HUD：内存里有 %d 个 HUD，用分最高的 %s（%d 分）", n, short(pathOf(pick)), best)
        for _, r in ipairs(rows) do out("%s", r) end
    end
    P.obj = pick
    return pick
end
E.hudLayout = hudLayout

E.HUDVIS = { obj = nil, saved = nil }     -- 挂在 E 上（不占顶层 local，test_gun212 ⑥ 盯着数量）
-- §314（移植 0.33 §269.26）界面三态：整个游戏 HUD 藏 / 显示
-- （ESlateVisibility：0 Visible / 1 Collapsed / 2 Hidden / 3 HitTestInvisible / 4 SelfHitTestInvisible）。藏之前记下原来的值，显示时还原；
-- 换地图后 HUD 是新对象，记的值跟着对象走。返回：HUD 在不在、调用成没成功
-- 【适配】PBZHUDLayout（W_FrontEndHUDLayout_C）:GetVisibility / SetVisibility
function E.hudShow(show)
    local HUDVIS = E.HUDVIS
    local h = hudLayout()
    if not h then return false end
    local okG, v = pcall(function() return h:GetVisibility() end)
    if not okG then return false end
    if not show then
        if v == 1 then return true end
        HUDVIS.obj, HUDVIS.saved = h, v
        return (pcall(function() h:SetVisibility(1) end))
    end
    if v ~= 1 then return true end
    local back = (HUDVIS.obj == h and HUDVIS.saved) or 4
    return (pcall(function() h:SetVisibility(back) end))
end

-- 【适配】PBZHUDLayout:RegisterBossHPBar(Actor)；返回是否调用成功（HUD 不在 = false）
local function bossBarShow(actor)
    local hud = hudLayout()
    if not (hud and valid(actor)) then return false, "没有 HUD" end
    local ok, err = pcall(function() hud:RegisterBossHPBar(actor) end)
    return ok, err
end

-- 【适配】PBZHUDLayout:UnRegisterBossHPBar(Actor)
-- §443 hud 可以指定：换 HUD 时对记下的旧 HUD 撤（以前撤的是新挑出来的 HUD，旧 HUD 上的注册从来没撤过）
local function bossBarHide(actor, hud)
    if hud ~= nil and not valid(hud) then return false end
    hud = hud or hudLayout()
    if not (hud and valid(actor)) then return false end
    return (pcall(function() hud:UnRegisterBossHPBar(actor) end))
end

-- §443 无名血条：11-25 16:16 换 HUD 后，新 HUD 上除了我们新注册的那条，还挂着一条 HUD 建出来时就有的 WB_BossHPBar（…_2147396702），
-- 没人写名字 / 血量，就是截图左上那条空血条（游戏里读到两条都在显示、Character 都读成空）。认领到自己的血条后扫一遍：
-- 同一个 HUD 里、不是我们认领的（keep）、没绑真角色（真 Boss 的条 Character 有值）、还挂在界面上的 → 收起（Collapsed）。
-- 收起过的记在 E.BARSWEPT，之后谁认领到它就放回来（多人房几个替身先后认领，后认领的那条可能刚被前一次扫过）
-- 【适配】FindAllOf("WB_BossHPBar_C")、Widget:GetParent / GetVisibility / SetVisibility（1 = Collapsed，3 = HitTestInvisible）
E.BARSWEPT = {}
function E.bossBarSweep(hud, keep)
    hud = hud or hudLayout()
    if not valid(hud) then return 0 end
    local hp = tostring(pathOf(hud) or "")
    if hp == "" then return 0 end
    local function kept(w)
        if type(keep) ~= "table" then return keep ~= nil and sameObj(w, keep) end
        for _, k in pairs(keep) do if valid(k) and sameObj(w, k) then return true end end
        return false
    end
    local n = 0
    for _, w in pairs(FindAllOf("WB_BossHPBar_C") or {}) do
        local wp = valid(w) and tostring(pathOf(w) or "") or ""
        if wp:sub(1, #hp + 1) == hp .. "." and not kept(w) and not valid(rawProp(w, "Character")) then
            local okP, par = pcall(function() return w:GetParent() end)
            local okV, vis = pcall(function() return w:GetVisibility() end)
            local shown = (not okP or valid(par)) and not (okV and (vis == 1 or vis == 2))
            if shown and pcall(function() w:SetVisibility(1) end) then
                E.BARSWEPT[wp] = true
                n = n + 1
                out("§443 收起没人认领的 Boss 血条 %s（可见性原来 %s）", short(wp), okV and tostring(vis) or "?")
            end
        end
    end
    return n
end
-- 认领到的血条要是之前被收起过，放回来
function E.bossBarUnsweep(bar)
    if next(E.BARSWEPT) == nil or not valid(bar) then return end
    local wp = tostring(pathOf(bar) or "")
    if E.BARSWEPT[wp] then
        E.BARSWEPT[wp] = nil
        pcall(function() bar:SetVisibility(3) end)
        out("§443 认领到之前收起的血条 %s，放回来", short(wp))
    end
end

-- 刚注册、Init 还没跑时血条的 Character 是空的，allowBlank = true 时也认这种。
-- skip = 已经认领了的血条（§141 观战两条血条都是空 Character，第二条要跳过第一条），空的那条不认它
-- 【适配】PBZHUDLayout:GetBossHPBarInstances()（TArray，元素可能是弱引用要 :get()）里 Character 是 actor 的 WB_BossHPBar_C
local function bossBarOf(actor, allowBlank, skip)
    local hud = hudLayout()
    if not (hud and valid(actor)) then return nil end
    local found, blank = nil, nil
    local okA, bars = pcall(function() return hud:GetBossHPBarInstances() end)
    if not okA then return nil end
    eachArr(bars, function(_, b)
        -- v0.24.0 实机：返回值是 Lua 表，元素是没解包的 RemoteUnrealParam（eachArr 的表分支不 :get()）
        if not valid(b) then pcall(function() b = b:get() end) end
        if found or not valid(b) then return end
        local c = rawProp(b, "Character")
        if valid(c) then
            if sameObj(c, actor) then found = b end
        elseif not blank and not (skip and (type(skip) == "table" and (function()
                    for _, k in ipairs(skip) do if sameObj(b, k) then return true end end
                end)() or (type(skip) ~= "table" and sameObj(b, skip)))) then   -- 多人原型：skip 可以是血条列表
            blank = b
        end
    end)
    if not found then
        -- v0.24.0 实机：RegisterBossHPBar(替身) 成功但实例表里 3 次都找不到 → 再到所有 WB_BossHPBar_C 里找 Character 是替身的
        local all = FindAllOf("WB_BossHPBar_C")
        if all then
            for _, w in pairs(all) do
                if not found and valid(w) and sameObj(rawProp(w, "Character"), actor) then found = w end
            end
        end
    end
    local got = found or (allowBlank and blank or nil)
    if got then E.bossBarUnsweep(got) end
    return got
end

-- §450 这条血条绑的角色（Character；刚注册、Init 还没跑时是空的 → nil）。多人对决观众两条血条认领到同一个控件时，
-- 按它判断这条到底是谁的（11-25 mp_probe(43)：先认领的人拿到的是对方那条空血条，Init 之后对方按 Character 也认领它）
-- 【适配】WB_BossHPBar_C.Character
function E.bossBarChar(bar)
    if not valid(bar) then return nil end
    local c = rawProp(bar, "Character")
    if valid(c) then return c end
    return nil
end

-- §276（移植 0.33 分支 §269.2）这条血条还在 HUD 的实例表里吗（观战两条血条每秒核对：被 HUD 收走 / 换掉了就重新注册认领）。拿不到实例表 = 不知道，按在
-- 【适配】PBZHUDLayout:GetBossHPBarInstances()
function E.bossBarListed(bar)
    if not valid(bar) then return false end
    local hud = hudLayout()
    if not hud then return true end
    local okA, bars = pcall(function() return hud:GetBossHPBarInstances() end)
    if not okA then return true end
    local hit = false
    eachArr(bars, function(_, b)
        if not valid(b) then pcall(function() b = b:get() end) end
        if not hit and valid(b) and sameObj(b, bar) then hit = true end
    end)
    return hit
end

-- 诊断（找不到血条时写日志）：实例表里有什么、场景里所有 WB_BossHPBar_C 的 Character / 在不在屏幕上 / 可见性
-- 【适配】PBZHUDLayout:GetBossHPBarInstances()、FindAllOf("WB_BossHPBar_C")、UserWidget:IsInViewport / GetVisibility / GetOuter
local function bossBarDiag(actor)
    local lines = {}
    local function descBar(w)
        local c = rawProp(w, "Character")
        local okV, vis = pcall(function() return w:GetVisibility() end)
        local okI, inv = pcall(function() return w:IsInViewport() end)
        local okO, outer = pcall(function() return w:GetOuter() end)
        return string.format("%s | Character=%s%s | 可见性=%s | 在视口=%s | Outer=%s", short(pathOf(w)),
            valid(c) and short(pathOf(c)) or "空", valid(c) and (sameObj(c, actor) and "（=替身）" or "（不是替身）") or "",
            okV and tostring(vis) or "?", okI and tostring(inv) or "?", okO and valid(outer) and short(pathOf(outer)) or "?")
    end
    local hud = hudLayout()
    lines[#lines + 1] = "HUD = " .. (hud and short(pathOf(hud)) or "没有")
    if hud then
        local okA, bars = pcall(function() return hud:GetBossHPBarInstances() end)
        local n = 0
        if okA then eachArr(bars, function(_, b) if not valid(b) then pcall(function() b = b:get() end) end; n = n + 1; lines[#lines + 1] = "  实例表[" .. n .. "] " .. (valid(b) and descBar(b) or tostring(b)) end) end
        lines[#lines + 1] = string.format("  GetBossHPBarInstances：%s，%d 个（返回值类型 %s）", okA and "调用成功" or ("失败 " .. tostring(bars)), n, type(bars))
    end
    local all, n = FindAllOf("WB_BossHPBar_C"), 0
    for _, w in pairs(all or {}) do
        n = n + 1
        if valid(w) then lines[#lines + 1] = "  场景[" .. n .. "] " .. descBar(w) end
    end
    lines[#lines + 1] = string.format("  FindAllOf(WB_BossHPBar_C)：%d 个", n)
    return lines
end

-- 【适配】WB_BossHPBar_C:ForSeq_UpdateHealth / ForSeq_UpdateShachi(0~1)、ForSeq_SetNameText(FText)；字段 hp / sh / name，没给的不动
-- 【适配】WB_BossHPBar_C.W_ShieldBar:SetBarPercent / UpdateBar(0~1)、.WidgetSwitcher_0:SetActiveWidgetIndex；字段 shield（0~1 / false）
local function bossBarSet(bar, v)
    if not valid(bar) then return false end
    local ok = true
    if v.hp then ok = pcall(function() bar:ForSeq_UpdateHealth(v.hp) end) and ok end
    if v.sh then ok = pcall(function() bar:ForSeq_UpdateShachi(v.sh) end) and ok end
    if v.name then ok = pcall(function() bar:ForSeq_SetNameText(FText(v.name)) end) and ok end
    if v.shield ~= nil then      -- 盾条和杀气条叠在同一格：0 = 杀气、1 = 盾；false = 没盾
        ok = pcall(function()
            if v.shield then
                if v.shieldNew then bar.W_ShieldBar:SetBarPercent(v.shield) else bar.W_ShieldBar:UpdateBar(v.shield) end
            end
            bar.WidgetSwitcher_0:SetActiveWidgetIndex(v.shield and 1 or 0)
        end) and ok
    end
    return ok
end

-- §489 材质参数读 / 写（血条的量条都是 MID 上的 BarRatio_FG / BG / Virtual）
local function midGet(m, k)
    local ok, v = pcall(function() return m:K2_GetScalarParameterValue(FName(k)) end)
    return ok and tonumber(v) or nil
end
local function midSet(m, k, v)
    return pcall(function() m:SetScalarParameterValue(FName(k), v) end)
end

-- §489 对手 Boss 血条上画虚血（对方斩马刀重击的虚血，状态包 vd=）：Boss 血条材质 MI_UI_BarBlood_001_Boss 没有虚损带
-- （BarRatio_Virtual 写了不显示，12-01 实测），借它的暗红"掉血拖尾" BG：FG = (血 − 虚血) / 上限、BG = 血 / 上限 → 虚血那段是暗红。
-- 掉血拖尾动画 / ForSeq_UpdateHealth 会把 BG 拉回去，调用方每步调、这里只在不一样时写。vdP = 0 且之前画过 → ForSeq_UpdateHealth 恢复。
-- st：调用方给的一张表（记"画着没"）。返回 写了没
-- 【适配】WB_BossHPBar_C.HPBar（PBZAnimProgressBar_C）.MID_Bar / .ImageBar:SetBrushFromMaterial；WB_BossHPBar_C:ForSeq_UpdateHealth
local function bossBarVd(bar, hpP, vdP, st)
    if not valid(bar) or type(hpP) ~= "number" then return false end
    st = st or {}
    vdP = (type(vdP) == "number" and vdP > 0.0005) and math.min(vdP, hpP) or 0
    if vdP <= 0 then
        if st.vdOn then
            st.vdOn = nil
            pcall(function() bar:ForSeq_UpdateHealth(hpP) end)
            return true
        end
        return false
    end
    local hb = rawProp(bar, "HPBar")
    local m = valid(hb) and rawProp(hb, "MID_Bar")
    if not valid(m) then return false end
    local fg, bg = math.max(0, hpP - vdP), hpP
    local cf, cb = midGet(m, "BarRatio_FG"), midGet(m, "BarRatio_BG")
    if st.vdOn and cf and cb and math.abs(cf - fg) < 0.002 and math.abs(cb - bg) < 0.002 then return false end
    midSet(m, "BarRatio_FG", fg)
    midSet(m, "BarRatio_BG", bg)
    pcall(function() local rb = rawProp(hb, "RealBar"); if valid(rb) then rb:SetPercent(fg) end end)
    pcall(function() local ab = rawProp(hb, "AnimBar"); if valid(ab) then ab:SetPercent(bg) end end)
    pcall(function() local ib = rawProp(hb, "ImageBar"); if valid(ib) then ib:SetBrushFromMaterial(m) end end)
    st.vdOn = true
    return true
end

-- §489 自己血条上的虚损带（暗红那段）由模组直接画。原版血条脚本 playerhpbar.js 用充能对象上的**单播**委托收虚血变化，
-- buff 栏脚本（我的 + 替身身上那份）也 Bind 同一个委托，谁最后 Bind 谁收得到 → 血条那份常被顶掉：虚血早结算 / 补完了，
-- 血条还按旧占比画着（12-01 本地 AI 实测：虚血 0、BarRatio_Virtual 1.0、FG 0.89，屏幕上一直一截暗红）。
-- 这里照 playerhpbar.js applyVirtualBand 的算法算，不一样才写：FG = 映射(血% × (1 − 虚血占比))、Virtual = 映射(血%)；没虚血 Virtual 0。
-- 返回 写了没, 错误
-- 【适配】WB_PlayerHPBar_V1_C（游戏里用的是 _V1；兼容 WB_PlayerHPBar_C）.AnimHPBar_1：MID_Bar（BarRatio_FG / BarRatio_Virtual）、
--        CurPercent、CachedShowUp、UpdateBar(新, 旧)；widget.HPBarInitRatio；映射同 playerhpbar.js mapHealthPctToBarRatio
-- §489.1 缓存按"当前玩家角色"作键：换图 / 读档换了角色就丢掉旧控件（旧 HUD 会被回收，别再碰它）
local HPW = { w = nil, at = -100, key = nil }
local function hpBarOwn(tn, p1)
    local key = p1 and full(p1) or nil
    if key ~= HPW.key then HPW.key, HPW.w, HPW.at = key, nil, -100 end
    if HPW.w and valid(HPW.w) then return HPW.w end
    HPW.w = nil
    if tn and tn - HPW.at < 5.0 then return nil end
    HPW.at = tn or 0
    for _, cls in ipairs({ "WB_PlayerHPBar_V1_C", "WB_PlayerHPBar_C" }) do
        for _, w in ipairs(FindAllOf(cls) or {}) do
            local b = valid(w) and not E.hudIsP2(w) and rawProp(w, "AnimHPBar_1")
            if valid(b) and valid(rawProp(b, "MID_Bar")) then HPW.w = w; return w end
        end
    end
    return nil
end
local function hpBarMap(w, b, pct)
    local init, cur = rawProp(w, "HPBarInitRatio"), rawProp(b, "CachedShowUp")
    local mn = 0.06
    if type(init) == "number" and init > 0 and type(cur) == "number" and cur > 0 then
        mn = math.max(0.01, math.min(1, 0.06 * init / cur))
    end
    local p = math.max(0.01, math.min(1, pct))
    return mn + (1 - mn) * (p - 0.01) / 0.99, mn
end
local function hpBarVirtual(hpPct, vdRatio, tn, p1)
    local w = hpBarOwn(tn, p1)
    if not w then return false, "没找到玩家血条" end
    local b = rawProp(w, "AnimHPBar_1")
    local m = valid(b) and rawProp(b, "MID_Bar")
    if not valid(m) then HPW.w = nil; return false, "血条没有 MID_Bar" end
    local hpR, mn = hpBarMap(w, b, hpPct)
    local fg, vr = hpR, 0
    if vdRatio and vdRatio > 0 then
        local v = math.min(1, vdRatio)
        local safePct = hpPct * (1 - v)
        if safePct >= 0.01 then
            fg = hpBarMap(w, b, safePct)
        else
            local low = math.max(0, math.min(0.01, hpPct))
            local frac = low > 0 and math.max(0, safePct) / low or 0
            fg = 0.01 + (mn - 0.01) * frac
        end
        vr = hpR
    end
    local cf, cv = midGet(m, "BarRatio_FG"), midGet(m, "BarRatio_Virtual")
    if cf and cv and math.abs(cf - fg) < 0.002 and math.abs(cv - vr) < 0.002 then return false end
    -- 没虚血、带子本来就是 0：FG 归原版血条脚本管（掉血动画），别插手
    if vr == 0 and cv and cv < 0.002 then return false end
    local cur = rawProp(b, "CurPercent")
    local ok = pcall(function() b:UpdateBar(fg, type(cur) == "number" and cur or fg) end)
    if not ok then ok = pcall(function() b:UpdateBar(fg) end) end
    midSet(m, "BarRatio_Virtual", vr)
    return true
end
E.hpBarVirtual = hpBarVirtual

-- §113.1 探针（只反射、不调用）：游戏自己改属性的原生函数在哪个类、参数是什么。exe 里 ModifyCharacterAttributeValue 和
-- ModiferOp / Instant / GetCharacterAttributeValue / MakeAttributeModEffectSpec 挨着，原生组件用 GE_MA_%s_%d_%s（SetByCaller
-- AttributeOpMagnitude）改属性——走这条路 ASC 会广播属性变化，HUD 自己刷新（直接调 HUD 回调会崩，实测 4）
local ATTR_PROBE_FUNCS = { "ModifyCharacterAttributeValue", "MakeAttributeModEffectSpec", "GetAttributeModEffectName",
                           "GetCharacterAttributeValue", "GetAttributeFromCharacter", "MakeOutgoingSpec", "AssignSetByCallerMagnitude",
                           "BP_ApplyGameplayEffectSpecToSelf" }
local attrProbeDone = false
-- 只读；每个会话只跑一次，返回日志行
-- 【适配】FindObjects(Function, 名字) + UFunction:GetFullName / ForEachProperty + FProperty:HasAnyPropertyFlags / GetStruct / GetPropertyClass
function E.attrModProbe()
    if attrProbeDone then return {} end
    attrProbeDone = true
    local lines = {}
    for _, fname in ipairs(ATTR_PROBE_FUNCS) do
        local ok, found = pcall(FindObjects, 4, "Function", fname, 0, 0, true)
        if not ok then lines[#lines + 1] = string.format("  %s：FindObjects 出错 %s", fname, tostring(found)); found = nil end
        local n = 0
        for _, f in pairs(found or {}) do
            if valid(f) then
                n = n + 1
                local full = "?"
                pcall(function() full = f:GetFullName() end)
                local ps = {}
                pcall(function()
                    f:ForEachProperty(function(p)
                        local nm, t, extra, flag = fnameStr(p:GetFName()), "?", "", ""
                        pcall(function() t = fnameStr(p:GetClass():GetFName()) end)
                        pcall(function() extra = "<" .. fnameStr(p:GetStruct():GetFName()) .. ">" end)
                        if extra == "" then pcall(function() extra = "<" .. fnameStr(p:GetPropertyClass():GetFName()) .. ">" end) end
                        pcall(function()
                            if p:HasAnyPropertyFlags(0x400) then flag = " ret" elseif p:HasAnyPropertyFlags(0x100) then flag = " out"
                            elseif not p:HasAnyPropertyFlags(0x80) then flag = " local" end
                        end)
                        ps[#ps + 1] = nm .. ":" .. t .. extra .. flag
                    end)
                end)
                lines[#lines + 1] = string.format("  %s (%s)", full, table.concat(ps, ", "))
            end
        end
        if n == 0 and ok then lines[#lines + 1] = "  " .. fname .. "：没找到" end
    end
    return lines
end

-- §113.1 用游戏自己的改属性函数写属性（实测 5 探针）：
--   /Script/SGameAttributes.AttributeUtils:ModifyCharacterAttributeValue(Character, Attribute:GameplayAttribute, ModiferOp:byte, Value:float)
-- 走 GE_MA_* + ASC，属性变化会广播，HUD（W_WeaponUI 的 WaitForAttributeChanged）自己刷新。
-- GameplayAttribute 结构体不在 Lua 里手搓（里面有 FieldPath）：从游戏自己的 GE_MA_<属性>_<1|0>_Override 的 Modifiers[1].Attribute
-- 读现成的；运算也读它的 ModifierOp（就是 Override），不猜枚举值
local ATTRMOD_DIR = "/PBZCombatAsset/Config/AttributesModifyEffect/"
local ATTRMOD_LIB = "/Script/SGameAttributes.Default__AttributeUtils"
-- §498 12-01：游戏资源里没有 GE_MA_<属性>_*_Override 的属性（游戏自己的 LoadAsset 也加载不到，日志"走直接写"）。
-- 以前每次启动后第一场开局要试 4 个路径 × 找不到再 LoadAsset 再找 ≈ 8 次 StaticFindObject 落空（每次 ~31 ms）= 倒计时那一帧多卡 ~250 ms
local attrModCache = { UltimateChargeGainRateMultiplier = false }      -- 属性名 → { attr = 结构体, op = 运算, src = 路径 } / false（找不到）
-- 【适配】StaticFindObject / LoadAsset GE_MA_<属性>_<1|0>_Override（GameplayEffect 对象或蓝图类默认对象），读 Modifiers[1].Attribute / ModifierOp
local function attrModInfo(attr)
    if attrModCache[attr] ~= nil then return attrModCache[attr] end
    for _, k in ipairs({ "1", "0" }) do
        local nm = "GE_MA_" .. attr .. "_" .. k .. "_Override"
        local base = ATTRMOD_DIR .. nm
        for _, p in ipairs({ base .. "." .. nm, base .. ".Default__" .. nm .. "_C" }) do
            local o = StaticFindObject(p)
            if not valid(o) and type(LoadAsset) == "function" then
                pcall(LoadAsset, base .. "." .. nm)
                o = StaticFindObject(p)
            end
            if valid(o) then
                local info
                pcall(function()
                    local m = o.Modifiers[1]
                    info = { attr = m.Attribute, op = m.ModifierOp, src = p }
                    info.name = m.Attribute.AttributeName:ToString()
                end)
                if info and info.attr ~= nil and info.op ~= nil and (info.name == nil or info.name == attr) then
                    attrModCache[attr] = info
                    return info
                end
            end
        end
    end
    attrModCache[attr] = false
    return false
end
-- 返回 成功?, 说明。成功 = 调用没报错且读回来等于 value（误差 0.01）；失败时调用方自己退回 setAttr
-- 【适配】AttributeUtils 类默认对象:ModifyCharacterAttributeValue(角色, GE_MA 里的 GameplayAttribute, 它的 ModifierOp, value)
local function attrModSet(actor, attr, value)
    if not valid(actor) then return false, "没有角色" end
    local info = attrModInfo(attr)
    if not info then return false, "找不到 GE_MA_" .. attr .. "_*_Override" end
    local lib = StaticFindObject(ATTRMOD_LIB)
    if not valid(lib) then return false, "找不到 " .. ATTRMOD_LIB end
    local ok, err = pcall(function() lib:ModifyCharacterAttributeValue(actor, info.attr, info.op, value) end)
    if not ok then return false, "调用出错 " .. tostring(err) end
    local now = attrOf(actor, attr)
    if not (now and math.abs(now - value) < 0.01) then
        return false, string.format("调用了但值是 %s（要 %s；%s，op=%s）", tostring(now), tostring(value), info.src, tostring(info.op))
    end
    return true, string.format("%s，op=%s", info.src, tostring(info.op))
end

-- §144 标准数值模式用的三个游戏接口（tools/stat_probe 15:55 实测签名；这版 UE4SS 读不出参数标志，输出参数要占位）

-- 本机存档里某把武器 / 影之武装的等级（0 = 没有这把或读不到）。normal = true 主武器，false 影之武装
-- 【适配】FindFirstOf("PBZBackPackSubsystem"):GetWeaponLevel(WeaponID:Name, bIsNormalWeapon:Bool) → Int
function E.weaponLevel(id, normal)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil, "找不到 PBZBackPackSubsystem" end
    local ok, r = pcall(function() return sub:GetWeaponLevel(FName(id), normal and true or false) end)
    if not ok then return nil, tostring(r) end
    return tonumber(r) or 0
end

-- 游戏自带的临时强制配装（11-07 18:1x 新档实测，HANDOVER §144）：只认背包里已有的主武器（没拿到的调用不报错但什么都不发生）；
-- 套上后等级 / 铸魂 / 升级解锁效果全由游戏处理，存档会带 ForcedLoadoutActive / OrigLevel 标记，读回后 Restore 照样还原
-- 【适配】FindFirstOf("PBZBackPackSubsystem"):ApplyForcedWeaponLoadout(WeaponID:Name, WeaponLevel:Int, bForceSnapSoul:Bool)
function E.forcedApply(id, lv, snap)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return false, "找不到 PBZBackPackSubsystem" end
    local ok, r = pcall(function() return sub:ApplyForcedWeaponLoadout(FName(id), lv, snap and true or false) end)
    if not ok then return false, tostring(r) end
    return true
end
-- 【适配】PBZBackPackSubsystem:RestoreForcedWeaponLoadout()
function E.forcedRestore()
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return false, "找不到 PBZBackPackSubsystem" end
    local ok, r = pcall(function() return sub:RestoreForcedWeaponLoadout() end)
    if not ok then return false, tostring(r) end
    return true
end
-- 现在是不是在强制配装中；读不到 = nil
-- 【适配】PBZBackPackSubsystem:HasForcedWeaponLoadout() → Bool
local function forcedActive()
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil end
    local ok, r = pcall(function() return sub:HasForcedWeaponLoadout() end)
    if ok and type(r) == "boolean" then return r end
    return nil
end
-- 这把铸魂过没有；读不到 = nil
-- 【适配】PBZBackPackSubsystem:IsWeaponSnapSouled(WeaponID:Name, IsNormalWeapon:Bool) → Bool
function E.weaponSnapped(id, normal)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil end
    local ok, r = pcall(function() return sub:IsWeaponSnapSouled(FName(id), normal and true or false) end)
    if ok and type(r) == "boolean" then return r end
    return nil
end

-- §144 方案 B（11-07 20:27 二周目实测）：强制配装会把配装清空，用游戏的临时整套配装快照把武器组 / 影之武装装回去、逐格装回饰品；
-- 还原时先 Pop 快照、再 Restore 强制配装（游戏从 ForcedLoadout* 备份恢复原配装）

-- 返回的数组元素在这版 UE4SS 里是 RemoteUnrealParam：先 :get() 再 ToString
-- 【适配】RemoteUnrealParam:get() → FName:ToString()
local function nameOfElem(v)
    local x = v
    pcall(function() x = v:get() end)
    local ok, s = pcall(function() return x:ToString() end)
    if ok and type(s) == "string" then return s end
    return type(x) == "string" and x or nil
end
-- 当前配装的主武器 / 影之武装 ID 列表（读不到 = nil）
-- 【适配】PBZBackPackSubsystem:GetEquipmentNormalWeapons() / GetShaqiWeapons() → Array<Name>；
--        属性 PBZBackPackSubsystem.MainWeapons / ShaqiWeapons（Array<Name>，存档 Inventory 里同名的两项）
-- 12-01：GetShaqiWeapons 在这版里一直读出空（日志"原配装 … / 影 "全是空、庞镇击败缴获只发 w:、禁用影之武装 edg= 一直空），
-- 存档里 ShaqiWeapons 明明装着两把 → 函数读不到（报错或空）就退回读子系统的同名属性
function E.loadoutLists()
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil end
    local function collect(arr)
        local t = {}
        if not eachArr(arr, function(_, v) local n = nameOfElem(v); if n and n ~= "None" then t[#t + 1] = n end end) then return nil end
        return t
    end
    local function read(fn, prop)
        local ok, arr = pcall(function() return sub[fn](sub) end)
        local t = ok and collect(arr) or nil
        if t and #t > 0 then return t end
        local okP, parr = pcall(function() return sub[prop] end)
        local tp = okP and parr ~= nil and collect(parr) or nil
        if tp and #tp > 0 then return tp end
        return t or tp
    end
    return read("GetEquipmentNormalWeapons", "MainWeapons"), read("GetShaqiWeapons", "ShaqiWeapons")
end
-- 【适配】PBZBackPackSubsystem:PushEquippedWeapons(Array<Name>, Array<Name>, 主序号, 影武序号) / PopEquippedWeapons() / HasEquippedWeaponsSnapshot()
function E.loadoutPush(mains, shaqis, mi, si)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return false, "找不到 PBZBackPackSubsystem" end
    local a, b = {}, {}
    for _, id in ipairs(mains) do a[#a + 1] = FName(id) end
    for _, id in ipairs(shaqis) do b[#b + 1] = FName(id) end
    local ok, r = pcall(function() return sub:PushEquippedWeapons(a, b, mi or 0, si or 0) end)
    if not ok then return false, tostring(r) end
    return true
end
-- 【适配】PBZBackPackSubsystem:PopEquippedWeapons()
function E.loadoutPop()
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return false, "找不到 PBZBackPackSubsystem" end
    local ok, r = pcall(function() return sub:PopEquippedWeapons() end)
    if not ok then return false, tostring(r) end
    return true
end
-- §196 在存档子系统的几个存档函数上挂前置钩子（names = { 函数名 = true }，cb(函数名)）；返回 { 路径 = { pre, post } }、挂上的名字列表 / nil, 原因。
-- UE4SS 只拦经过 ProcessEvent 的调用，游戏 C++ 里直调的拦不到
-- 【适配】FindFirstOf("PBZSaveLoadSubsystem"):GetClass():ForEachFunction(回调) / RegisterHook(路径, 回调) → pre, post
function E.hookSaveFns(names, cb)
    if type(RegisterHook) ~= "function" then return nil, "没有 RegisterHook" end
    local okS, sub = pcall(FindFirstOf, "PBZSaveLoadSubsystem")
    local okC, cls = pcall(function() return sub:GetClass() end)
    if not (okS and valid(sub) and okC and valid(cls)) then return nil, "找不到 PBZSaveLoadSubsystem" end
    local hooks, got = {}, {}
    pcall(function() cls:ForEachFunction(function(f)
        local path = full(f):match("^%S+%s+(.+)$")
        local n = path and path:match(":([%w_]+)$")
        if n and names[n] and not hooks[path] then
            local ok, pre, post = pcall(function() return RegisterHook(path, function() cb(n) end) end)
            if ok then hooks[path] = { pre, post }; got[#got + 1] = n end
        end
    end) end)
    return hooks, got
end
-- 撤掉 E.hookSaveFns 挂的；返回撤了几个
-- 【适配】UnregisterHook(路径, pre, post)
function E.unhookAll(hooks)
    local n = 0
    for path, ids in pairs(hooks or {}) do
        if type(UnregisterHook) == "function" and pcall(function() UnregisterHook(path, ids[1], ids[2]) end) then n = n + 1 end
    end
    return n
end
-- 【适配】PBZBackPackSubsystem:HasEquippedWeaponsSnapshot() → Bool；读不到 = nil
function E.loadoutSnapshot()
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil end
    local ok, r = pcall(function() return sub:HasEquippedWeaponsSnapshot() end)
    if ok and type(r) == "boolean" then return r end
    return nil
end
-- 这些饰品里装着的（按给的顺序）；装一件到第 idx 格
-- 【适配】PBZBackPackSubsystem:IsEquipAccessory(ID) → Bool / AssembleAccessory(ID, Index)
local function accEquipped(ids)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil end
    local t = {}
    for _, id in ipairs(ids) do
        local ok, on = pcall(function()
            E.accNames = E.accNames or {}
            local name = E.accNames[id]
            if name == nil then name = FName(id); E.accNames[id] = name end
            return sub:IsEquipAccessory(name)
        end)
        if ok and on == true then t[#t + 1] = id end
    end
    return t
end
-- 【适配】PBZBackPackSubsystem:AssembleAccessory(AccessoryID:Name, Index:Int)
function E.accAssemble(id, idx)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return false, "找不到 PBZBackPackSubsystem" end
    local ok, r = pcall(function() return sub:AssembleAccessory(FName(id), idx) end)
    if not ok then return false, tostring(r) end
    return true
end
local accSlotWay      -- §176 上次读到格子顺序的路子的名字（下次先试它；§222 只存名字，不存拿着旧对象的闭包）
-- §176 装着的饰品按格子顺序（第 1 格在前）：§176.2 先读背包子系统的运行时字段 AssemblyAccessory，再试存档字段 Inventory.AccessoryIDs（按格存、空格 None）。游戏没有"读第几格"的函数，
-- 字段挂在哪个对象上没实测过：依次试 背包子系统 / PBZSaveGame 的 Inventory，再把背包子系统类上的属性挨个看一层；
-- 读到的必须和 IsEquipAccessory 问出来的那几件一样（ids = accEquipped 的结果），不一样（旧存档对象等）不认。返回 列表, 从哪读的 / nil, 原因
-- 【适配】PBZBackPackSubsystem 的 UPROPERTY AssemblyAccessory（§176.2，数组或 map）/ Inventory.AccessoryIDs（TArray<FName>）；UClass:ForEachProperty
local function accSlots(ids)
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil, "找不到 PBZBackPackSubsystem" end
    local want = {}
    for _, id in ipairs(ids or {}) do want[id] = true end
    -- §176.1 读不到时记下每条路是怎么失败的（11-09 实测每局都"读不到"，原因不明），第一次失败整段写进日志
    local diag = {}
    -- §176.2 11-09 探针：运行时没有 PBZSaveGame；背包子系统自己就有存档同名的运行时字段（MainWeapons、CurrentMainWeaponID……），
    -- 饰品是 AssemblyAccessory（另有 Accessories / AccessorySlotTags）。它可能是按格的数组，也可能是 格子标签 → 饰品 的 map：
    -- ForEach 回调 (下标, 元素) 或 (键, 值)，两种都收；map 按键里最后一个数字排（Slot.1、Slot.2……）
    local function slotNum(k)
        local d = tostring(k or ""):match("(%d+)[^%d]*$")
        return tonumber(d) or 999
    end
    local function read(holder, name, field)
        field = field or "AccessoryIDs"
        local arr = rawProp(holder, field)
        if arr == nil then diag[#diag + 1] = name .. "：没有 " .. field; return nil end
        local ents, raw = {}, {}
        local okE
        if type(arr) == "table" and arr.ForEach == nil then      -- 纯 Lua 表（有的 UE4SS 版本把 TArray 转成表）
            okE = true
            for k, v in pairs(arr) do ents[#ents + 1] = { k = k, v = fnameStr(v) } end
        else
            okE = pcall(function()
                arr:ForEach(function(a, b)
                    local ka, vb = a, b
                    pcall(function() ka = a:get() end)
                    pcall(function() vb = b:get() end)
                    if type(ka) ~= "number" then
                        local okT, tn = pcall(function() return ka.TagName end)       -- FGameplayTag 键
                        ka = fnameStr((okT and tn ~= nil) and tn or ka)
                    end
                    ents[#ents + 1] = { k = ka, v = fnameStr(vb) }
                end)
            end)
        end
        table.sort(ents, function(x, y)
            local nx = type(x.k) == "number" and x.k or slotNum(x.k)
            local ny = type(y.k) == "number" and y.k or slotNum(y.k)
            if nx ~= ny then return nx < ny end
            return tostring(x.k) < tostring(y.k)
        end)
        local list, seen, n = {}, {}, 0
        for _, e in ipairs(ents) do
            local sv = e.v
            raw[#raw + 1] = (type(e.k) == "number" and "" or (tostring(e.k) .. "=")) .. sv
            -- 空格：None / 空串；FName 的 ToString 偶尔带数字后缀（AC_X_0），按 want 里的名字认
            if sv ~= "" and sv ~= "None" and sv ~= "nil" then
                if not want[sv] then
                    local base = sv:match("^(.-)_%d+$")
                    if base and want[base] then sv = base end
                end
                if want[sv] and not seen[sv] then list[#list + 1] = sv; seen[sv] = true end
            end
        end
        local rawTxt = "[" .. table.concat(raw, ",") .. "]（" .. type(arr) .. (okE and "" or "，遍历失败") .. "）"
        for id in pairs(want) do
            if not seen[id] then diag[#diag + 1] = name .. "：" .. rawTxt .. " 里没有 " .. id; return nil end
            n = n + 1
        end
        if #list ~= n then diag[#diag + 1] = name .. "：" .. rawTxt .. " 件数和装着的 " .. n .. " 件不一样"; return nil end
        return list
    end
    local directName, directField = "背包子系统.AssemblyAccessory", "AssemblyAccessory"
    local directKey = directName .. "|" .. directField
    local triedDirect = accSlotWay == nil or accSlotWay == directKey
    if triedDirect then
        local okR, list = pcall(read, sub, directName, directField)
        if okR and list then accSlotWay = directKey; return list, directName end
        if not okR then diag[#diag + 1] = directName .. "：读的时候出错 " .. tostring(list) end
    end
    local ways = {
        { "背包子系统.Inventory", function() return rawProp(sub, "Inventory") end },
        { "背包子系统", function() return sub end },
    }
    if not triedDirect then table.insert(ways, 1, { directName, function() return sub end, directField }) end
    -- 存档对象可能不止一个（读档 / 自动存档各一份），挨个试
    local okA, sgs = pcall(FindAllOf, "PBZSaveGame")
    if okA and type(sgs) == "table" then
        for i, sg in ipairs(sgs) do
            if i > 4 then break end
            ways[#ways + 1] = { "PBZSaveGame#" .. i .. ".Inventory", function() return valid(sg) and rawProp(sg, "Inventory") or nil end }
        end
    else
        diag[#diag + 1] = "没有 PBZSaveGame 对象"
    end
    local okC, c = pcall(function() return sub:GetClass() end)
    c = okC and c or nil
    for _ = 1, 3 do                                   -- 子系统类上的属性（往上 3 层父类）
        if not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local pn = fnameStr(p:GetFName())
                ways[#ways + 1] = { "背包子系统." .. pn, function() return rawProp(sub, pn) end }
            end)
        end)
        local okP, sup = pcall(function() return c:GetSuperStruct() end)
        c = okP and sup or nil
    end
    -- §222 只记路子的名字，每次用这次新找到的 sub / 存档对象重建：以前缓存整条（闭包里拿着当时的 sub），
    -- 同图传送 / 切图重载世界后旧子系统已销毁，下一局开打读它的 AssemblyAccessory 读到野指针，游戏直接崩（11-10 20:54 转储）
    local function wayKey(w) return w[1] .. "|" .. tostring(w[3] or "") end
    if accSlotWay then
        for i, w in ipairs(ways) do
            if wayKey(w) == accSlotWay then table.remove(ways, i); table.insert(ways, 1, w); break end
        end
    end
    for _, w in ipairs(ways) do
        local okH, h = pcall(w[2])
        if okH and h ~= nil then
            local okR, list = pcall(read, h, w[1], w[3])
            if okR and list then accSlotWay = wayKey(w); return list, w[1] end
            if not okR then diag[#diag + 1] = w[1] .. "：读的时候出错 " .. tostring(list) end
        end
    end
    return nil, "没找到和 IsEquipAccessory 对得上的 AccessoryIDs", diag
end

-- §144 诊断（21:07 崩溃 = 反复强制配装撑爆 UObject 上限）：现在有多少 Actor / ActorComponent，看换套新建的武器对象会不会被回收。
-- FindAllOf 要遍历全部对象（几十毫秒），只在换套前后调
-- 【适配】FindAllOf("Actor") / FindAllOf("ActorComponent")
function E.objCounts()
    local function n(cls)
        local ok, all = pcall(FindAllOf, cls)
        if not (ok and all) then return 0 end
        local k = 0
        for _ in pairs(all) do k = k + 1 end
        return k
    end
    return n("Actor"), n("ActorComponent")
end

-- 游戏自带的"否决存档"：on = true 进、false 出；同一个来源 ID 进出成对
-- §266 一个来源进两个原因：Reason 0 挡安静的自动存档 + 手动存档，Reason 2 挡铃铛 / 传送 / 触发器的存档（Phantom Pact 1.7 实测；
--   §144 只进 0 时强制配装中的自动档照样写进了 30 级 + 铸魂）。原因 2 用 id .. "_R2" 这个来源 ID，进出都成对
E.VETO_REASONS = { { "", 0 }, { "_R2", 2 } }
-- 【适配】FindFirstOf("PBZSaveLoadSubsystem"):EnterSaveVeto(SourceID:Name, Reason:Enum) / ExitSaveVeto(SourceID:Name)
function E.saveVeto(on, id)
    local okS, sub = pcall(FindFirstOf, "PBZSaveLoadSubsystem")
    if not (okS and valid(sub)) then return false, "找不到 PBZSaveLoadSubsystem" end
    local okAll, errs = true, {}
    for _, v in ipairs(E.VETO_REASONS) do
        local name, reason = id .. v[1], v[2]
        local ok, r
        if on then ok, r = pcall(function() return sub:EnterSaveVeto(FName(name), reason) end)
        else ok, r = pcall(function() return sub:ExitSaveVeto(FName(name)) end) end
        if not ok then okAll = false; errs[#errs + 1] = string.format("原因 %d：%s", reason, tostring(r)) end
    end
    if not okAll then return false, table.concat(errs, "；") end
    local st
    pcall(function() st = sub:GetManagerState() end)
    return true, "原因 0 + 2，存档管理状态 " .. tostring(st)
end

-- §266 对局难度：游戏难度模式（PBZGameSystem:GetDifficultModeByte）和各难度的战斗配置资产。
-- EDifficultMode：0 Handicapped（菜单里没有）/ 1 Easy = 入阵者 / 2 Normal = 破局者 / 3 Hard = 逆天者 / 4 NightMare = 六十六天；
-- 战斗配置 /PBZCombatAsset/Config/GlobalConfig_Combat_<Easy|Normal|Hard|Nightmare>（资产名 Nightmare 是小写 m）。
-- **不调 SetDifficultMode**：切到入阵者会锁成就 / 六十六天、本周目换不回来（游戏文字 UI_SelectDifficutly_12），会碰养成。
-- 只在内存里改配置对象上的数字字段（游戏实时读，Phantom Pact 1.7 实测精防窗口改了就生效），不进存档、重启游戏自己复原。
E.DIFF_ASSET = { [0] = "Handicapped", "Easy", "Normal", "Hard", "Nightmare" }
-- 【适配】FindFirstOf("PBZGameSystem"):GetDifficultModeByte() → Byte
function E.difficultyMode()
    local okS, gs = pcall(FindFirstOf, "PBZGameSystem")
    if not (okS and valid(gs)) then return nil, "找不到 PBZGameSystem" end
    local ok, v = pcall(function() return gs:GetDifficultModeByte() end)
    if not ok then return nil, tostring(v) end
    v = tonumber(v)
    if v == nil or E.DIFF_ASSET[v] == nil then return nil, "读到 " .. tostring(v) end
    return v
end
-- 【适配】StaticFindObject / LoadAsset("/PBZCombatAsset/Config/GlobalConfig_Combat_<名>.GlobalConfig_Combat_<名>")
function E.combatConfig(mode)
    local name = E.DIFF_ASSET[mode]
    if not name then return nil end
    local path = string.format("/PBZCombatAsset/Config/GlobalConfig_Combat_%s.GlobalConfig_Combat_%s", name, name)
    local ok, c = pcall(StaticFindObject, path)
    if not (ok and valid(c)) and type(LoadAsset) == "function" then
        pcall(LoadAsset, path)
        ok, c = pcall(StaticFindObject, path)
    end
    return (ok and valid(c)) and c or nil
end
-- 配置对象上能直接读写的简单字段（浮点 / 整数 / 布尔 / 字节）：{ { name, kind }, … }；结构体 / 表 / 数组 / 对象引用记在 skipped
E.SIMPLE_PROP = { FloatProperty = true, DoubleProperty = true, IntProperty = true, Int64Property = true,
                  BoolProperty = true, ByteProperty = true, UInt32Property = true, Int16Property = true }
-- 【适配】obj:GetClass() / UClass:ForEachProperty / FProperty:GetFName / GetClass / UStruct:GetSuperStruct（只读反射）
function E.configProps(obj)
    local list, skipped = {}, {}
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    for _ = 1, 4 do
        if not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local n, kind = "?", "?"
                pcall(function() n = p:GetFName():ToString() end)
                pcall(function() kind = p:GetClass():GetFName():ToString() end)
                if E.SIMPLE_PROP[kind] then list[#list + 1] = { n, kind } else skipped[#skipped + 1] = n .. ":" .. kind end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return list, skipped
end
-- 【适配】按属性名读配置对象的字段（UE4SS 的 obj[名字]）；不是数字 / 布尔的返回 nil
function E.cfgVal(obj, n)
    local ok, v = pcall(function() return obj[n] end)
    if not ok then return nil end
    if type(v) == "boolean" or type(v) == "number" then return v end
    return nil
end
-- 把 dst 的简单字段改成 src 的值（只改不一样的）。返回 改了的 { { 名, 原值, 新值 }, … }, 没法比的字段 { "名:类型", … }
-- 【适配】obj[名字] = 值（写配置对象的简单字段，写完读回核对）
function E.configCopy(dst, src)
    local props, skipped = E.configProps(dst)
    local changed = {}
    for _, p in ipairs(props) do
        local n = p[1]
        local a, b = E.cfgVal(dst, n), E.cfgVal(src, n)
        if a ~= nil and b ~= nil and a ~= b then
            local ok = pcall(function() dst[n] = b end)
            if ok and E.cfgVal(dst, n) == b then changed[#changed + 1] = { n, a, b } end
        end
    end
    return changed, skipped
end
-- 写回原值（E.configCopy 返回的列表）；返回 写回成功的个数
-- 【适配】obj[名字] = 原值（写回后读回核对）
function E.configRestore(dst, changed)
    local k = 0
    for _, c in ipairs(changed or {}) do
        local ok = pcall(function() dst[c[1]] = c[2] end)
        if ok and E.cfgVal(dst, c[1]) == c[2] then k = k + 1 end
    end
    return k
end

-- 蓝图效果的默认对象直接读 FName；原生类与旧包装沿用原来的路径解析。
function E.effectShortName(def)
    local ok, name = pcall(function() return def:GetFName():ToString() end)
    local bp = ok and type(name) == "string" and name:match("^Default__(GE_[%w_]+)_C$")
    return bp or pathOf(def):match("/([%w_]+)%.[^/]*$")
end

-- 角色身上生效的 GameplayEffect 短名集合（"GE_Talent_EnableTenacity" = true）；读不到返回 nil
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def（只读，同 LO.weaponEffects）
function E.geSet(actor)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local set = {}
    local ok = eachArr(arr, function(_, age)
        local def = rawProp(rawProp(age, "Spec"), "Def")
        if valid(def) then
            local n = E.effectShortName(def)
            if n then set[n] = true end
        end
    end)
    return ok and set or nil
end
-- 撤掉角色身上所有"血量下限"类的效果（GE_*LockHealth* / GE_*MinHealth* / GE_MA_Health_Min*），返回撤了哪些短名。
-- 有些 Boss 自带专用的（毕峰 / 彭猛 / 魔渊 / 荆野 GE_*_LockHealth，左殇 / 大师兄 GE_*_MinHealth*，转阶段用），不撤血降不到 0
-- 【适配】同 E.geSet；先收集类再撤（遍历时撤会改数组）
function E.geDropHealthLocks(actor)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    local names, list = {}, {}
    if arr == nil then return names end
    eachArr(arr, function(_, age)
        local def = rawProp(rawProp(age, "Spec"), "Def")
        local n = valid(def) and E.effectShortName(def) or nil
        local l = n and n:lower() or ""
        if (l:find("lockhealth", 1, true) or l:find("minhealth", 1, true) or l:find("health_min", 1, true)) and not names[n] then
            names[n] = true
            local ok, cls = pcall(function() return def:GetClass() end)
            if ok and valid(cls) then list[#list + 1] = { n, cls } end
        end
    end)
    names = {}
    for _, x in ipairs(list) do if E.geRemoveCls(actor, x[2]) then names[#names + 1] = x[1] end end
    return names
end

-- §249 只读：身上生效 GE 授予的标签（含 GE 默认对象的 GrantedTags + Spec 的动态标签），返回
-- { "CharacterState.AbilityState.X", ... }, { 标签 = GE 短名 }。GetOwnedGameplayTags 实测拿不到（§14），
-- 所以状态对比只能从生效 GE 的授予标签里取；loose tag（不挂 GE 的）这里看不到。
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def.GrantedTags / Spec.DynamicGrantedTags（只读）
function E.geTags(actor)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local list, src, seen = {}, {}, {}
    local ok = eachArr(arr, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if not valid(def) then return end
        local ge = pathOf(def):match("/([%w_]+)%.[^/]*$") or "?"
        local function add(cont)
            if cont == nil then return end
            for _, t in ipairs(tagNames(cont)) do
                if t and t ~= "" and t ~= "None" and not seen[t] then
                    seen[t] = true
                    list[#list + 1] = t
                    src[t] = ge
                end
            end
        end
        add(rawProp(def, "GrantedTags"))
        add(rawProp(spec, "DynamicGrantedTags"))
    end)
    return ok and list or nil, src
end

-- §205 身上生效效果条数 + 技能格数（只读两个数组的长度，不遍历、不取名字）："效果条数 / 技能格数"，读不到返回 nil。
-- 饰品去重用它判断"身上有没有变化"，没变就不做全量扫描（全量扫一次 ~60 ms，§205）
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal:GetArrayNum()、ASC.ActivatableAbilities.Items:GetArrayNum()
function E.arrCounts(actor)
    local asc = ascOf(actor)
    if not valid(asc) then return nil end
    local ge = rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    local ga = rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    local okE, ne = pcall(function() return ge:GetArrayNum() end)
    local okA, na = pcall(function() return ga:GetArrayNum() end)
    if not (okE and okA and type(ne) == "number" and type(na) == "number") then return nil end
    return ne .. "/" .. na
end

-- §170.2 同上，但数每个效果生效了几份（同一个效果可能挂两次 / 叠层：二周目的饰品增伤实测 0.3 × 2）
-- 返回 { 短名 = 份数 }；读不到返回 nil
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def / Spec.StackCount（只读）
function E.geCounts(actor, pick)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local cnt = {}
    local ok = eachArr(arr, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if valid(def) then
            local n = E.effectShortName(def)
            if n and (not pick or pick(n)) then
                local st = tonumber(rawProp(spec, "StackCount")) or 1
                cnt[n] = (cnt[n] or 0) + math.max(1, st)
            end
        end
    end)
    return ok and cnt or nil
end

-- §170.5 每个生效效果改了哪些属性、改多少（pick(短名) 为真的才看）。返回 { { n = 短名, mods = { { a = 属性名, op = ModifierOp, v = 算好的数 }, ... } }, ... }
-- ModifierOp：0 = 加（AddBase），4 = 乘（11-07 探测：招架减伤 op4 0.7、增伤 / 血上限 op0）
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def.Modifiers[j]（Attribute.AttributeName、ModifierOp）+ Spec.Modifiers[j].EvaluatedMagnitude（只读，同 PBZ_StatProbe）
local function geMods(actor, pick)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local list = {}
    eachArr(arr, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if not valid(def) then return end
        local n = E.effectShortName(def)
        if not (n and pick(n)) then return end
        local defs, e = {}, { n = n, mods = {} }
        eachArr(rawProp(def, "Modifiers"), function(j, m)
            local an = nil
            pcall(function() an = m.Attribute.AttributeName:ToString() end)
            defs[j] = { a = an, op = tonumber(rawProp(m, "ModifierOp")) }
        end)
        eachArr(rawProp(spec, "Modifiers"), function(j, ms)
            local d = defs[j] or {}
            local v = tonumber(rawProp(ms, "EvaluatedMagnitude"))
            if d.a and d.op and v then e.mods[#e.mods + 1] = { a = d.a, op = d.op, v = v } end
        end)
        list[#list + 1] = e
    end)
    return list
end

-- §173 交手开始时清掉身上的效果：倒计时里挨的异常状态（冰冻 / 点燃 / 中毒…）、喝药和武器技能给的增益。
-- 遍历生效的效果，pick(短名, 有没有时限, 剩余秒数或 nil, 有没有有限时长（§208）) 为真的按类撤（游戏 FreezeEnd 也是这个调用，§160.1）。
-- 有没有时限：Def.DurationPolicy（0 立即 / 1 永久 / 2 有时限）；读不到看 Spec.Duration（> 0 有时限，永久是 -1）。
-- 先遍历完再撤（边遍历边撤会改数组）；同一个类只撤一次。返回 { 撤掉的短名… }, { 没撤成的短名… }；读不到效果表返回 nil
-- 撤：ASC:RemoveActiveGameplayEffectBySourceEffect(效果类, nil, -1)（同 LO.removeGE / unlockSelf）
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def（DurationPolicy / GetClass）、Spec.Duration、StartWorldTime（只读）、GameplayStatics:GetTimeSeconds + RemoveActiveGameplayEffectBySourceEffect
local function cleanse(actor, pick)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local want, order = {}, {}
    -- §173.11 剩余秒数（只读，给日志）：Spec.Duration −（世界时间 − StartWorldTime）；读不到 = nil
    local okT, now = pcall(function() return StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetTimeSeconds(actor) end)
    now = (okT and type(now) == "number") and now or nil
    eachArr(arr, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if not valid(def) then return end
        -- §208 C++ 里的效果类（/Script/<模块>.Default__<类名>）按类名，以前都叫成模块名 PBZCombatAsset，不同的类会被当成同一个只撤一个
        local p = pathOf(def)
        local n = p:match("^/Script/[%w_]+%.Default__([%w_]+)$") or p:match("/([%w_]+)%.[^/]*$")
        if not n or want[n] ~= nil then return end
        local pol, dur = tonumber(rawProp(def, "DurationPolicy")), tonumber(rawProp(spec, "Duration"))
        local timed = pol == 2 or (pol == nil and dur ~= nil and dur > 0)
        -- §208 有限时长 = 有时限而且 Spec.Duration 读得到、> 0（"真的会到点消失"）；有时限但时长读不到 / ≤ 0 的不算
        -- （日志里 GE_SlitheringSword_GrantPotential 每回合都在、剩余时间一直 "?s"，像常驻的）
        local finite = (pol == 2 or pol == nil) and dur ~= nil and dur > 0
        local start, left = tonumber(rawProp(age, "StartWorldTime")), nil
        if timed and dur and dur > 0 and start and now then left = math.max(0, dur - (now - start)) end
        if not pick(n, timed, left, finite) then want[n] = false; return end
        local okC, cls = pcall(function() return def:GetClass() end)
        want[n] = (okC and valid(cls)) and cls or false
        order[#order + 1] = n
    end)
    local done, fail = {}, {}
    for _, n in ipairs(order) do
        local cls = want[n]
        local ok = cls and pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(cls, nil, -1) end)
        if ok then done[#done + 1] = n else fail[#fail + 1] = n end
    end
    return done, fail
end

-- §225 按路径加载不到的效果（周目饰品加成 GE_Accessory_HighCycle_*，§191）只能从身上生效的那份拿类，摘 / 挂回都按这个类。
-- 返回 { { n = 短名, cls = 类或 nil, c = 份数（含叠层）, lv = 等级 }, ... }（同一个短名合成一条）；读不到效果表返回 nil
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def:GetClass()、Spec.Level、Spec.StackCount（只读）
function E.geFind(actor, pick)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local by, list = {}, {}
    eachArr(arr, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if not valid(def) then return end
        local n = pathOf(def):match("/([%w_]+)%.[^/]*$")
        if not (n and pick(n)) then return end
        local e = by[n]
        if not e then
            local okC, cls = pcall(function() return def:GetClass() end)
            e = { n = n, cls = (okC and valid(cls)) and cls or nil, c = 0, lv = tonumber(rawProp(spec, "Level")) or 1 }
            by[n] = e; list[#list + 1] = e
        end
        e.c = e.c + math.max(1, tonumber(rawProp(spec, "StackCount")) or 1)
    end)
    return list
end
-- 12-23 防御 + B 特殊技（瞬杀 / 影杀 / 裂斩）的解锁：游戏表 DT_WeaponData 的 PersistentGEDatas，黑伤 / 黑伤双刃 / 长形黑伤 10 / 20 / 30 级各一档，
-- 拿哪把武器都常驻。游戏只在读档和铁匠那里升级时挂，直接写等级 + 重装配装不会挂 → 模组改过武器等级的地方要调这个。
-- lvOf("Tang" / "Double" / "Long") → 现在几级（没有 = nil）。只补没有的，不摘。返回 补了几个, 还差几个（类没加载完，过 1 秒再调）；读不到身上效果 = nil
E.GUARD_B = {}
for _, w in ipairs({ { "Tang", "ShunSha" }, { "Double", "YingSha" }, { "Long", "LieZhan" } }) do
    for i = 1, 3 do
        local n = string.format("GE_Weapon_%s_%s_Lv%d", w[1], w[2], i)
        E.GUARD_B[#E.GUARD_B + 1] = { w = w[1], lv = i * 10, n = n, path = string.format("/PBZCombatAsset/ActorData/Players/Hun/Weapon/%s/UpgradeData/%s.%s_C", w[1], n, n) }
    end
end
function E.guardBFix(actor, lvOf)
    local on = E.geFind(actor, function(n) return n:find("^GE_Weapon_%a+_%a+_Lv%d$") ~= nil end)
    if not on then return nil end      -- 读不到身上有什么：不挂，免得叠好几份
    local have, new, miss = {}, 0, 0
    for _, e in ipairs(on) do have[e.n] = true end
    for _, g in ipairs(E.GUARD_B) do
        if (tonumber(lvOf(g.w)) or 0) >= g.lv and not have[g.n] then
            if LO.applyGE(actor, g.path, "特殊技解锁 " .. g.n, 1) == true then new = new + 1 else miss = miss + 1 end
        end
    end
    return new, miss
end
-- 【适配】ASC:RemoveActiveGameplayEffectBySourceEffect(类, nil, -1)；返回调用成没成功
function E.geRemoveCls(actor, cls)
    local asc = ascOf(actor)
    if not (valid(asc) and valid(cls)) then return false end
    return (pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(cls, nil, -1) end))
end
-- 【适配】ASC:BP_ApplyGameplayEffectToSelf(类, 等级, ASC:MakeEffectContext())；返回调用成没成功
function E.geApplyCls(actor, cls, lv)
    local asc = ascOf(actor)
    if not (valid(asc) and valid(cls)) then return false end
    return (pcall(function() asc:BP_ApplyGameplayEffectToSelf(cls, lv or 1, asc:MakeEffectContext()) end))
end

return animOf, standUp, HEAL_GES, healClass, refill, lockSelf, unlockSelf, COPY_ATTRS, copyStats, puppetDead, stashAway, removePuppet, bossBarShow, bossBarHide, bossBarOf, bossBarDiag, bossBarSet, bossBarVd, hpBarVirtual, attrModSet, forcedActive, accEquipped, accSlots, geMods, cleanse
end
