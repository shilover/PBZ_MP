-- pbz_game_export.lua —— 从 pbz_game.lua 原样搬出来的一段：CDO 标签探针 / 导出 api / 格挡探针 / 观战头顶名字（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local UEHelpers, out, ST, LO, abilityField, E, abilitiesOf, full = P__.UEHelpers, P__.out, P__.ST, P__.LO, P__.abilityField, P__.E, P__.abilitiesOf, P__.full
local pathOf, valid, try, rawProp, shortName, short, sameObj, fnameStr = P__.pathOf, P__.valid, P__.try, P__.rawProp, P__.shortName, P__.short, P__.sameObj, P__.fnameStr
local eachArr, getP1PC, getP1, puppet, gstat, now, attrSetOf, attrOf = P__.eachArr, P__.getP1PC, P__.getP1, P__.puppet, P__.gstat, P__.now, P__.attrSetOf, P__.attrOf
local hpOf, attrAll, setAttr, ascOf, factionComp, factionActors, factionValue, factionName = P__.hpOf, P__.attrAll, P__.setAttr, P__.ascOf, P__.factionComp, P__.factionActors, P__.factionValue, P__.factionName
local anyToStr, montageOf, montageByName, montages, playOn, tagNames, TAG_WAYS, tagsOf = P__.anyToStr, P__.montageOf, P__.montageByName, P__.montages, P__.playOn, P__.tagNames, P__.TAG_WAYS, P__.tagsOf
local SPEC, activeAbilities, cancelMoves, cancelAbilities, yawTo, rootMotionScale, setYaw, placeInFront = P__.SPEC, P__.activeAbilities, P__.cancelMoves, P__.cancelAbilities, P__.yawTo, P__.rootMotionScale, P__.setYaw, P__.placeInFront
local mapName, cutMontage, activeMontage, montageSources, playSeqOn, setLockTarget, yawOf, NO_STEALTH_TAGS = P__.mapName, P__.cutMontage, P__.activeMontage, P__.montageSources, P__.playSeqOn, P__.setLockTarget, P__.yawOf, P__.NO_STEALTH_TAGS
local tagReport, GE_CANDIDATES, geLockHealthClass, animOf, standUp, HEAL_GES, healClass, refill = P__.tagReport, P__.GE_CANDIDATES, P__.geLockHealthClass, P__.animOf, P__.standUp, P__.HEAL_GES, P__.healClass, P__.refill
local lockSelf, unlockSelf, COPY_ATTRS, copyStats, puppetDead, stashAway, removePuppet, bossBarShow = P__.lockSelf, P__.unlockSelf, P__.COPY_ATTRS, P__.copyStats, P__.puppetDead, P__.stashAway, P__.removePuppet, P__.bossBarShow
local bossBarHide, bossBarOf, bossBarDiag, bossBarSet, bossBarVd, hpBarVirtual, attrModSet, forcedActive = P__.bossBarHide, P__.bossBarOf, P__.bossBarDiag, P__.bossBarSet, P__.bossBarVd, P__.hpBarVirtual, P__.attrModSet, P__.forcedActive
local accEquipped, accSlots, geMods, cleanse, bossBarShachiShow, isStoryMap, travelTo, airOf = P__.accEquipped, P__.accSlots, P__.geMods, P__.cleanse, P__.bossBarShachiShow, P__.isStoryMap, P__.travelTo, P__.airOf
local hover, unhide, launch, teleportTo, traceHit, TUBE, floorBelow, montageSection = P__.hover, P__.unhide, P__.launch, P__.teleportTo, P__.traceHit, P__.TUBE, P__.floorBelow, P__.montageSection
local specInput, inputProbe, HOLDC, holdingInputs, montagePause, inputCompInfo = P__.specInput, P__.inputProbe, P__.HOLDC, P__.holdingInputs, P__.montagePause, P__.inputCompInfo
-- ============================================================ §248 CDO 标签要求探针（只读）
-- 为什么：`_tools/gasgraph` 的名字表只能说明"标签在资产里出现过"，分不出是授予还是要求（README §8.2）。
-- GE_Chaos_FireBuff 施加"成功"但 0 份就是这个盲区：要读 GE / 技能 CDO 上真正的 FGameplayTagRequirements。
-- 只读 CDO 属性，不改对象；每个字段都用 pcall 包着，读不到记"读不到"。
do
-- 【适配】StaticFindObject(路径.Default__类_C) / LoadAsset(路径) 找 CDO，rawProp 读 RequireTags / IgnoreTags / GameplayTags
local function cdoTagsStr(c)
    local req, ign = rawProp(c, "RequireTags"), rawProp(c, "IgnoreTags")
    if req ~= nil or ign ~= nil then
        local function cdoReqPart(v)
            if v == nil then return "无" end
            local list = {}
            local tags = rawProp(v, "GameplayTags")
            if tags ~= nil then
                eachArr(tags, function(_, t)
                    local n = rawProp(t, "TagName")
                    local s = n ~= nil and fnameStr(n) or nil
                    if s == nil or s == "" or s == "None" then
                        local okS, r = pcall(function() return t:ToString() end)
                        s = okS and tostring(r) or nil
                    end
                    if s and s ~= "" and s ~= "None" then list[#list + 1] = s end
                end)
            end
            if #list == 0 then
                local okA, arr = pcall(function() return v:GetGameplayTagArray() end)
                if okA and arr ~= nil then
                    eachArr(arr, function(_, t)
                        local n = rawProp(t, "TagName")
                        local s = n ~= nil and fnameStr(n) or nil
                        if s and s ~= "" and s ~= "None" then list[#list + 1] = s end
                    end)
                end
            end
            if #list == 0 then
                local okT, s = pcall(function() return v:ToString() end)
                if okT and type(s) == "string" and s ~= "" then return s end
                return "无"
            end
            return table.concat(list, "+")
        end
        return "需[" .. cdoReqPart(req) .. "] 禁[" .. cdoReqPart(ign) .. "]"
    end
    -- 不是 FGameplayTagRequirements：当成 FGameplayTagContainer
    local tags = rawProp(c, "GameplayTags")
    local list = {}
    if tags ~= nil then
        eachArr(tags, function(_, t)
            local n = rawProp(t, "TagName")
            local s = n ~= nil and fnameStr(n) or nil
            if s and s ~= "" and s ~= "None" then list[#list + 1] = s end
        end)
    end
    if #list > 0 then return table.concat(list, "+") end
    local okT, s = pcall(function() return c:ToString() end)
    if okT and type(s) == "string" and s ~= "" then return s end
    return "读不到"
end

-- 类路径 → CDO。和 attrModInfo 一样：先 StaticFindObject(…Default__X_C)，没有再 LoadAsset(…X) 试一次
-- 【适配】StaticFindObject / LoadAsset
local function cdoOf(path)
    if type(path) ~= "string" then return nil end
    local cls = path:match("%.([%w_]+_C)$")
    local base = path:match("^(.*)%.[^.]+$")
    if not (cls and base) then return nil end
    local cdo = StaticFindObject(base .. ".Default__" .. cls)
    if valid(cdo) then return cdo end
    if type(LoadAsset) == "function" then
        pcall(LoadAsset, base .. "." .. cls:gsub("_C$", ""))
        cdo = StaticFindObject(base .. ".Default__" .. cls)
    end
    return valid(cdo) and cdo or nil
end

-- 读一个 CDO 上的若干标签字段；返回一行字符串（读不到字段写"读不到"）。只读
-- 【适配】同 cdoOf + rawProp（GE: Application/Ongoing/Removal/免疫；技能: ActivationRequired/Blocked、Source/Target）
function E.cdoTags(path, fields)
    local cdo = cdoOf(path)
    if not cdo then return "找不到 CDO（" .. tostring(path) .. "）" end
    local parts = {}
    for _, f in ipairs(fields or {}) do
        local v = rawProp(cdo, f)
        parts[#parts + 1] = f .. "=" .. (v ~= nil and cdoTagsStr(v) or "读不到")
    end
    return table.concat(parts, "；")
end
end

-- ============================================================ 导出

-- ============================================================ §87 全部可格挡：格挡探针用

-- GetOwnedGameplayTags 实测拿不到（§14），只能拿已知的标签名逐个问。父标签也算命中。
-- 探针只在"格挡中掉血"那一刻调、最多 20 次（15:32 崩溃后不再每帧调）
-- 【适配】ASC:HasMatchingGameplayTag({TagName=FName(标签)}) 逐个查 → 命中的标签名数组；没有 ASC → nil
local function tagsMatching(actor, list, requireComplete)
    local asc = ascOf(actor)
    if not valid(asc) then return nil end
    local hit = {}
    for _, t in ipairs(list) do
        local ok, h = pcall(function() return asc:HasMatchingGameplayTag({ TagName = FName(t) }) end)
        if requireComplete and (not ok or type(h) ~= "boolean") then return nil end
        if ok and h == true then hit[#hit + 1] = t end
    end
    return hit
end

-- 格挡残留恢复：只观察精确的 InSpecialPerform 标签及授予它的活动 GE；写操作仅调用一次原生移除 helper。
do
local GR_TAG = "CharacterState.AbilityState.InSpecialPerform"
-- 【适配】FGameplayTag.TagName（FName:ToString）
local function grTagName(t)
    local n = rawProp(t, "TagName")
    if n == nil then return nil end
    local ok, s = true, n
    if type(n) ~= "string" then ok, s = pcall(function() return n:ToString() end) end
    if not ok or type(s) ~= "string" or not s:match("^[%w_]+[%w_%.]*$") or s == "None" then return nil end
    return s
end
-- 【适配】GameplayTag 名字串比较（InSpecialPerform 及子标签），不碰游戏对象
local function grMatch(s)
    return s == GR_TAG or (type(s) == "string" and s:sub(1, #GR_TAG + 1) == GR_TAG .. ".")
end
-- 【适配】FGameplayTagContainer.GameplayTags（TArray<FGameplayTag>，ForEach/get）
local function grContainerHas(c)
    if c == nil then return nil end
    local a = rawProp(c, "GameplayTags")
    if a == nil then return nil end
    local bad, hit = false, false
    local function check(x)
        local s = grTagName(x)
        if not s then bad = true elseif grMatch(s) then hit = true end
    end
    local ok = pcall(function()
        if type(a) == "table" then
            for k, x in pairs(a) do
                if type(k) ~= "number" or k < 1 or k % 1 ~= 0 or k > #a then bad = true else check(x) end
            end
        else
            a:ForEach(function(_, e)
                local decoded, x = pcall(function() return e:get() end)
                if not decoded or x == nil then bad = true else check(x) end
            end)
        end
    end)
    if not ok or bad then return nil end
    return hit
end
-- 【适配】UE4SS TArray:ForEach / 元素 get（借用结构，只在回调里用）
local function grArray(arr, fn)
    if arr == nil then return false end
    if type(arr) == "table" then
        for i, x in pairs(arr) do
            if type(i) ~= "number" or i < 1 or i % 1 ~= 0 or i > #arr or not fn(i, x) then return false end
        end
        return true
    end
    local complete = true
    local ok = pcall(function()
        arr:ForEach(function(i, e)
            local decoded, x = pcall(function() return e:get() end)
            if not decoded or x == nil then complete = false; return end
            if not fn(i, x) then complete = false end
        end)
    end)
    return ok and complete
end
-- 【适配】UGameplayEffectComponent:GetClass / UStruct:GetSuperStruct（TargetTagsGameplayEffectComponent 等精确类名）
local function grComponentIsTarget(c)
    local ok, cls = pcall(function() return c:GetClass() end)
    for depth = 1, 8 do
        if not (ok and valid(cls)) then return nil end
        local n = shortName(full(cls)) or ""
        if n == "TargetTagsGameplayEffectComponent" then return true end
        -- Exact schema-reviewed types only; unknown subclasses may add other tag providers.
        if depth == 1 and (n == "AssetTagsGameplayEffectComponent"
            or n == "AbilitiesGameplayEffectComponent"
            or n == "TargetTagRequirementsGameplayEffectComponent"
            or n == "PreTakeModificationGameplayEffectComponent"
            or n == "AdditionalEffectsGameplayEffectComponent"
            or n == "SendGameplayEventGameplayEffectComponent"
            or n == "ChangeWeaponCooldownReductionGameplayEffectComponent"
            or n == "GrantAndActivateAbilities"
            or n == "PreCalculationModificationGameplayEffectComponent") then return false end
        if n == "GameplayEffectComponent" or n == "Object" then return nil end
        ok, cls = pcall(function() return cls:GetSuperStruct() end)
    end
    return nil
end
-- 【适配】UGameplayEffect.InheritableOwnedTagsContainer.CombinedTags、GEComponents、TargetTags 组件 InheritableGrantedTagsContainer
local function grDefHas(def)
    local hit = false
    local owned = rawProp(def, "InheritableOwnedTagsContainer")
    if owned == nil then return nil end
    local inherited = grContainerHas(rawProp(owned, "CombinedTags"))
    if inherited == nil then return nil end
    hit = inherited
    local comps = rawProp(def, "GEComponents")
    local reason
    local good = grArray(comps, function(_, comp)
        if not valid(comp) then return false end
        local isTarget = grComponentIsTarget(comp)
        if isTarget == nil then reason = "unknown component " .. full(comp); return false end
        if isTarget then
            local ic = rawProp(comp, "InheritableGrantedTagsContainer")
            if ic == nil then return false end
            local h = grContainerHas(rawProp(ic, "CombinedTags"))
            if h == nil then return false end
            hit = hit or h
        end
        return true
    end)
    if not good then return nil, reason end
    return hit
end
-- 【适配】UAbilitySystemComponent:GetGameplayTagCount(CharacterState.AbilityState.InSpecialPerform)
function E.guardRecoveryCount(actor)
    local asc = ascOf(actor)
    if not valid(asc) then return nil end
    local ok, n = pcall(function() return asc:GetGameplayTagCount({ TagName = FName(GR_TAG) }) end)
    return ok and type(n) == "number" and n == n and n >= 0 and n % 1 == 0 and n or nil
end
-- 【适配】ACharacter.Mesh:GetAnimInstance():GetCurrentActiveMontage()（空蒙太奇 = 零地址）
function E.guardRecoveryIdleMontage(actor)
    if not valid(actor) then return nil end
    local mesh = rawProp(actor, "Mesh")
    if not valid(mesh) then return nil end
    local okA, an = pcall(function() return mesh:GetAnimInstance() end)
    if not (okA and valid(an)) then return nil end
    local okM, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if not okM then return nil end
    if mt == nil then return "" end
    if not valid(mt) then
        local okAddress, address = pcall(function() return mt:GetAddress() end)
        if okAddress and address == 0 then return "" end
        return nil
    end
    local okName, name = pcall(function() return mt:GetFullName() end)
    if not okName or type(name) ~= "string" or name == "" or name == "<invalid>" then return nil end
    local s = shortName(name)
    if type(s) ~= "string" or s == "" then return nil end
    return s
end
-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[].Spec.Def / Spec.DynamicGrantedTags
function E.guardRecoveryEffects(actor)
    local asc = ascOf(actor)
    if not valid(asc) then return nil, "没有 ASC" end
    local ages = rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if ages == nil then return nil, "活动 GE 不可读" end
    local found, reason = false, nil
    local good = grArray(ages, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if spec == nil or not valid(def) then reason = "GE Spec/Def 不可读"; return false end
        local h, detail = grDefHas(def)
        if h == nil then reason = "GE 授予标签不可读: " .. full(def) .. " / " .. tostring(detail); return false end
        local dyn = rawProp(spec, "DynamicGrantedTags")
        local dh = grContainerHas(dyn)
        if dh == nil then reason = "GE 动态标签不可读"; return false end
        h = h or dh
        if h then found = true end
        return true
    end)
    if not good then return nil, reason or "活动 GE 遍历失败" end
    return not found
end
-- 【适配】GetDeflectComponent().ReceiveFrames（TMap<int, {HitGameTime, IsDodge, DeflectStrength}>）、世界时间
function E.guardRecoveryReceiveFrames(actor)
    if not valid(actor) then return nil end
    local world = E.worldTime(actor)
    if type(world) ~= "number" or world ~= world or math.abs(world) == math.huge then return nil end
    local ok, dc = pcall(function() return actor:GetDeflectComponent() end)
    if not ok or not valid(dc) then return nil end
    local map = rawProp(dc, "ReceiveFrames")
    if map == nil then return nil end
    local MAX_FRAMES = 64
    local rows, complete, seen = {}, true, 0
    local iterated = pcall(function()
        map:ForEach(function(k, e)
            seen = seen + 1
            if seen > MAX_FRAMES then complete = false; return end
            local id, fr = k, e
            if type(id) ~= "number" then
                local decoded, n = pcall(function() return k:get() end)
                if not decoded then complete = false; return end
                id = n
            end
            local decoded, value = pcall(function() return e:get() end)
            if decoded and value ~= nil then fr = value end
            local t, dodge = rawProp(fr, "HitGameTime"), rawProp(fr, "IsDodge")
            local strength = grTagName(rawProp(fr, "DeflectStrength"))
            if type(id) ~= "number" or id < 0 or id % 1 ~= 0 or type(t) ~= "number"
                or t ~= t or math.abs(t) == math.huge or type(dodge) ~= "boolean" or not strength then
                complete = false; return
            end
            -- Only Lua primitives escape this borrowed map callback.
            rows[id] = { time = t, strength = strength, dodge = dodge }
        end)
    end)
    if not iterated or not complete then return nil end
    return { world = world, frames = rows }
end
-- §421 给角色挂 / 撤一个松散标签（替身的闪避方向 Ability.Action.Hun.Dash.Direction.*）。add=true 挂、false 撤；成功返回 true
-- 【适配】/Script/SGameUtils.Default__AbilityUtils:AddLooseGameplayTagForSystem / RemoveLooseGameplayTagForSystem(ASC, {TagName}, false)
--   （11-23 游戏里对自己角色试过：挂上后 HasMatchingGameplayTag=true，撤掉后 false）
function E.looseTag(actor, tag, add)
    local asc = ascOf(actor)
    if not valid(asc) then return false end
    return pcall(function()
        local lib = StaticFindObject("/Script/SGameUtils.Default__AbilityUtils")
        if not valid(lib) then error("AbilityUtils unavailable") end
        if add then lib:AddLooseGameplayTagForSystem(asc, { TagName = FName(tag) }, false)
        else lib:RemoveLooseGameplayTagForSystem(asc, { TagName = FName(tag) }, false) end
    end) == true
end
-- 【适配】/Script/SGameUtils.Default__AbilityUtils:RemoveLooseGameplayTagForSystem(ASC, InSpecialPerform, false)
function E.guardRecoveryRemove(actor)
    local before = E.guardRecoveryCount(actor)
    local p1 = getP1()
    if before ~= 1 or not valid(p1) or not sameObj(actor, p1) then return false, before, E.guardRecoveryCount(actor) end
    if E.guardRecoveryEffects(actor) ~= true then return false, before, E.guardRecoveryCount(actor) end
    local asc = ascOf(actor)
    local ok = pcall(function()
        local lib = StaticFindObject("/Script/SGameUtils.Default__AbilityUtils")
        if not valid(lib) then error("AbilityUtils unavailable") end
        lib:RemoveLooseGameplayTagForSystem(asc, { TagName = FName(GR_TAG) }, false)
    end)
    local after = E.guardRecoveryCount(actor)
    return ok and after == 0, before, after
end
end

-- §162 替身"放不出招"诊断（11-08 内测：重连后新建的替身整场放招全返回 false、锁不上、刀碰不到）：
-- 一次性读出可能挡住它的东西，拼成一行日志。只读
local PUP_DIAG_TAGS = { "CharacterState.Dead", "CharacterState.Unselectable", "CharacterState.Stand.Invulnerable",
                        "Hitreact.State.Frozen", "CharacterState.StatusInfliction.Frost.Effect", "CharacterState.CanNotBeExecuted",
                        "Dash.Cooldown", "State.Stun", "CharacterState.Stun" }
-- 还读 Mesh.VisibilityBasedAnimTickOption / bNoSkeletonUpdate、Controller
-- 【适配】actor.bHidden、GetActorEnableCollision()、Mesh:IsVisible()、Mesh:GetAnimInstance()、CharacterMovement.MovementMode、ASC:HasMatchingGameplayTag
local function puppetDiag(pup)
    if not valid(pup) then return "替身无效" end
    local p = {}
    local function add(k, f)
        local ok, v = pcall(f)
        p[#p + 1] = k .. "=" .. (ok and tostring(v) or "?")
    end
    add("隐藏", function() return pup.bHidden end)
    add("碰撞", function() return pup:GetActorEnableCollision() end)
    local m = rawProp(pup, "Mesh")
    add("模型", function() return valid(m) end)
    if valid(m) then
        add("模型可见", function() return m:IsVisible() end)
        add("动画更新方式", function() return m.VisibilityBasedAnimTickOption end)
        add("不更新骨骼", function() return m.bNoSkeletonUpdate end)
    end
    add("动画实例", function() return animOf(pup) ~= nil end)
    add("移动模式", function() return rawProp(rawProp(pup, "CharacterMovement"), "MovementMode") end)
    add("控制器", function() return short(pathOf(rawProp(pup, "Controller"))) end)
    add("ASC", function() return valid(ascOf(pup)) end)
    local hit = tagsMatching(pup, PUP_DIAG_TAGS)
    p[#p + 1] = "标签=" .. (hit and (#hit > 0 and table.concat(hit, ",") or "无") or "读不到")
    return table.concat(p, " ")
end

-- §162 坏掉的替身：藏起来、停移动、关碰撞（同 removePuppet），但不放进 npcStore —— 以后永远不复用它。
-- 销毁玩家类角色会崩（v0.11.0），只能留在原地。控制器也不复用（新建替身时会再生成一个）
-- 【适配】同 removePuppet：DisableMovement + SetActorHiddenInGame + SetActorEnableCollision(false)
local function discardPuppet()
    local pup = puppet()
    if valid(pup) then
        local cm = rawProp(pup, "CharacterMovement")
        if valid(cm) then pcall(function() cm:DisableMovement() end) end
        stashAway(pup)      -- §226 作废的更要挪走：永不复用，原地会一直能被锁定
        pcall(function() pup:SetActorHiddenInGame(true) end)
        pcall(function() pup:SetActorEnableCollision(false) end)
        out("替身已作废（藏起、不再复用；%s）：%s", E.parkQuiet(pup, false), short(pathOf(pup)))  -- 挪远已由 §226 stashAway 做
    end
    if ST.npcStore and sameObj(ST.npcStore, pup) then ST.npcStore, ST.npcCtl = nil, nil end
    ST.secondPC, ST.secondPawn, ST.abList, ST.abIdx, ST.pupWeapon, ST.bareTest = nil, nil, nil, 0, nil, nil
    ST.watch.pup = {}
end

-- ============================================================ §167.8 观战头顶名字：每人一个小 UMG 界面，每帧按替身头顶投到屏幕上
-- 局部变量快到 200 个上限：这一段挂在一张表上
local NAMETAG = { logged = {}, BAR_W = 120, BAR_H = 8,
    -- 12-01 用户"所有模式下显示其他人头顶血条时用游戏自带的小怪血条"：小怪头顶那条 = BP_RenewalNPC 的 HPBar 组件里的 WB_EnemyHPBar
    ENEMY_CLS = "/Game/PBZContent/UI/Hud/WB_EnemyHPBar.WB_EnemyHPBar_C", ENEMY_OFF = false }
-- 【适配】不调游戏（每种诊断只记一次日志）
function NAMETAG.log(k, fmt, ...) if not NAMETAG.logged[k] then NAMETAG.logged[k] = true; out(fmt, ...) end end

-- SetAlignmentInViewport(0.5, 1) = 文字底边中点对着头顶。失败返回 nil
-- withBar = true：文字下面多一条 ProgressBar（M3 多人混战头顶血条，不用抢有限的 Boss 血条）；"plain" = 只用模组自己画的那条（能分红绿，自走棋）；"energy" = 再加一条细的金色气条
-- 【适配】WidgetBlueprintLibrary:Create(pc, UserWidget 类) + WidgetTree.RootWidget = TextBlock / VerticalBox + AddToViewport + SetAlignmentInViewport
function NAMETAG.new(pc, withBar)
    local tag
    local fillImg, enemyBar, enBox = nil, nil, nil
    local ok, err = pcall(function()
        local w = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
        local tb = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), w.WidgetTree)
        local pb = nil
        local ecls = (withBar and withBar ~= "plain" and withBar ~= "energy" and not NAMETAG.ENEMY_OFF) and StaticFindObject(NAMETAG.ENEMY_CLS) or nil
        if withBar and valid(ecls) then
            -- 游戏自带小怪血条（WB_EnemyHPBar）：名字下面挂一份，血量 / 杀气调它自己的 ForSeq_UpdateHealth / ForSeq_UpdateShachi
            local box = StaticConstructObject(StaticFindObject("/Script/UMG.VerticalBox"), w.WidgetTree)
            w.WidgetTree.RootWidget = box
            box:AddChildToVerticalBox(tb)
            local eb = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, ecls, pc)
            local vs = box:AddChildToVerticalBox(eb)
            pcall(function() vs:SetHorizontalAlignment(2) end)              -- 2 = Center
            enemyBar = eb
        elseif withBar then
            if withBar == true and not NAMETAG.ENEMY_OFF then NAMETAG.log("ecls", "!! 头顶血条：找不到游戏小怪血条 %s，用模组自己画的", NAMETAG.ENEMY_CLS) end
            local box = StaticConstructObject(StaticFindObject("/Script/UMG.VerticalBox"), w.WidgetTree)
            w.WidgetTree.RootWidget = box
            box:AddChildToVerticalBox(tb)
            -- §310（11-14 实测：引擎默认 ProgressBar 没尺寸，宽度跟名字一样窄、高度很小，掉血看不出来、也看不到底板）：
            -- 自己画：固定大小的深色底板（SizeBox 定尺寸 + Overlay）上面叠一条红色 Image，按血量改红条的宽度
            local W = StaticFindObject("/Script/UMG.SizeBox")
            local outer = StaticConstructObject(W, w.WidgetTree)
            outer:SetWidthOverride(NAMETAG.BAR_W)
            outer:SetHeightOverride(NAMETAG.BAR_H)
            local ov = StaticConstructObject(StaticFindObject("/Script/UMG.Overlay"), w.WidgetTree)
            outer:AddChild(ov)
            local bg = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), w.WidgetTree)
            bg:SetColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.65 })
            local bs = ov:AddChildToOverlay(bg)
            bs:SetHorizontalAlignment(0); bs:SetVerticalAlignment(0)      -- 0 = Fill
            local fbox = StaticConstructObject(W, w.WidgetTree)
            fbox:SetWidthOverride(NAMETAG.BAR_W)
            local fill = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), w.WidgetTree)
            fill:SetColorAndOpacity({ R = 0.85, G = 0.1, B = 0.1, A = 0.95 })
            fbox:AddChild(fill)
            local fs = ov:AddChildToOverlay(fbox)
            fs:SetHorizontalAlignment(1); fs:SetVerticalAlignment(0)      -- 1 = Left：从左往右缩
            local vs = box:AddChildToVerticalBox(outer)
            pcall(function() vs:SetHorizontalAlignment(2) end)              -- 2 = Center：名字长短不影响血条
            pb = fbox
            fillImg = fill
            if withBar == "energy" then
                local eo = StaticConstructObject(W, w.WidgetTree)
                eo:SetWidthOverride(NAMETAG.BAR_W); eo:SetHeightOverride(NAMETAG.BAR_H * 0.6)
                local ev = StaticConstructObject(StaticFindObject("/Script/UMG.Overlay"), w.WidgetTree)
                eo:AddChild(ev)
                local eg = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), w.WidgetTree)
                eg:SetColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.65 })
                local gs = ev:AddChildToOverlay(eg); gs:SetHorizontalAlignment(0); gs:SetVerticalAlignment(0)
                enBox = StaticConstructObject(W, w.WidgetTree)
                enBox:SetWidthOverride(0.0)
                local ei = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), w.WidgetTree)
                ei:SetColorAndOpacity({ R = 1.0, G = 0.72, B = 0.2, A = 0.95 })
                enBox:AddChild(ei)
                local es = ev:AddChildToOverlay(enBox); es:SetHorizontalAlignment(1); es:SetVerticalAlignment(0)
                local bs2 = box:AddChildToVerticalBox(eo); pcall(function() bs2:SetHorizontalAlignment(2) end)
            end
        else
            w.WidgetTree.RootWidget = tb
        end
        local f = tb.Font
        f.Size = 20
        f.OutlineSettings.OutlineSize = 2
        f.OutlineSettings.OutlineColor = { R = 0, G = 0, B = 0, A = 0.85 }
        tb:SetFont(f)
        tb:SetColorAndOpacity({ SpecifiedColor = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }, ColorUseRule = 0 })
        tb:SetJustification(1)
        w:AddToViewport(440)
        w:SetVisibility(1)          -- 先藏（Collapsed），投影成功才显示
        w:SetAlignmentInViewport({ X = 0.5, Y = 1.0 })
        tag = { w = w, tb = tb, pb = pb, fill = fillImg, eb = enemyBar, en = enBox, ally = false, text = nil, pct = -1, spct = -1, shown = false }
    end)
    if not ok then NAMETAG.log("new", "!! 观战头顶名字：界面建不起来：%s", tostring(err)); return nil end
    return tag
end

-- 【适配】TextBlock:SetText(FText)，只在变了时写
function NAMETAG.set(tag, text)
    if not tag or tag.text == text then return end
    tag.text = text
    pcall(function() tag.tb:SetText(FText(text or "")) end)
end

-- 11-15 实测（地上道具的文字标签白色小字不够醒目）：改字号 / 颜色，col = { R, G, B }（0–1）；只在建好后调一次
-- 【适配】TextBlock.Font（Size）+ SetFont、SetColorAndOpacity(SlateColor)
function NAMETAG.style(tag, size, col)
    if not tag or not tag.tb then return end
    pcall(function()
        if size then local f = tag.tb.Font; f.Size = size; tag.tb:SetFont(f) end
        if col then tag.tb:SetColorAndOpacity({ SpecifiedColor = { R = col.R, G = col.G, B = col.B, A = 1.0 }, ColorUseRule = 0 }) end
    end)
end

-- 世界坐标 → 屏幕像素。出参先给好字段再传（§167.4 的经验），返回值 / 出参两种都认；镜头背后返回 false
-- 【适配】PlayerController:ProjectWorldLocationToScreen(位置, 出参 ScreenLocation, 相对视口=false)
function NAMETAG.project(pc, pos)
    local sl = { X = 0.0, Y = 0.0 }
    local ok, r1, r2 = pcall(function() return pc:ProjectWorldLocationToScreen(pos, sl, false) end)
    if not ok then NAMETAG.log("pe", "!! 观战头顶名字：ProjectWorldLocationToScreen 报错：%s", tostring(r1)); return nil end
    if r1 == false then return nil end
    local x, y
    pcall(function() x, y = sl.X, sl.Y end)
    if not (x and (x ~= 0 or y ~= 0)) and type(r2) == "table" then pcall(function() x, y = r2.X, r2.Y end) end
    if not (x and y) or (x == 0 and y == 0) then NAMETAG.log("p0", "观战头顶名字：投影没填坐标（返回 %s / %s）", tostring(r1), type(r2)); return nil end
    return x, y
end

-- 摆到屏幕上：pos = 头顶世界坐标；投不上（镜头背后 / 失败）就藏
-- 【适配】SizeBox:SetWidthOverride（红条宽度），只在百分比变了（或第一次）时写
-- 小怪血条（tag.eb）：ForSeq_UpdateHealth(0~1)；force = 不管变没变都写（盖掉它自己按替身属性画的）
function NAMETAG.bar(tag, pct, force)
    if not tag or not (tag.pb or tag.eb) then return end
    if pct == nil then return end
    if pct < 0 then pct = 0 elseif pct > 1 then pct = 1 end
    local p = math.floor(pct * 100 + 0.5)
    if tag.pct == p and not force then return end
    tag.pct = p
    if tag.eb then
        local ok, err = pcall(function() tag.eb:ForSeq_UpdateHealth(pct) end)
        if not ok then NAMETAG.log("ebhp", "!! 头顶血条：小怪血条 ForSeq_UpdateHealth 失败：%s", tostring(err)) end
        return
    end
    local ok, err = pcall(function() tag.pb:SetWidthOverride(NAMETAG.BAR_W * p / 100) end)     -- §310 红条宽度 = 血量比例
    if not ok then NAMETAG.log("bar", "!! 头顶血条：改宽度失败：%s", tostring(err)) end
end

-- 气条（只有 "energy" 有）：0–1，变了才写
-- 【适配】SizeBox:SetWidthOverride
function NAMETAG.energy(tag, pct)
    if not tag or not tag.en then return end
    local p = math.floor(math.max(0.0, math.min(1.0, pct or 0.0)) * 50 + 0.5)
    if tag.enp == p then return end
    tag.enp = p
    pcall(function() tag.en:SetWidthOverride(NAMETAG.BAR_W * p / 50) end)
end

-- 杀气条（只有小怪血条有）：pct = nil 不动
-- 【适配】WB_EnemyHPBar_C:ForSeq_UpdateShachi(0~1)
function NAMETAG.shachi(tag, pct, force)
    if not tag or not tag.eb or pct == nil then return end
    if pct < 0 then pct = 0 elseif pct > 1 then pct = 1 end
    local p = math.floor(pct * 100 + 0.5)
    if tag.spct == p and not force then return end
    tag.spct = p
    local ok, err = pcall(function() tag.eb:ForSeq_UpdateShachi(pct) end)
    if not ok then NAMETAG.log("ebsh", "!! 头顶血条：小怪血条 ForSeq_UpdateShachi 失败：%s", tostring(err)) end
end

-- 小怪血条按哪个角色显示（游戏自己的 ForSeq_ShowEnemyHPBar(InCharacter)，小怪生成时也是这么挂的）；换了替身才再调
-- 【适配】WB_EnemyHPBar_C:ForSeq_ShowEnemyHPBar(角色)
function NAMETAG.bind(tag, actor)
    if not tag or not tag.eb or not valid(actor) then return end
    if tag.ebOwner and sameObj(tag.ebOwner, actor) then return end
    tag.ebOwner = actor
    tag.pct, tag.spct = -1, -1
    local ok, err = pcall(function() tag.eb:ForSeq_ShowEnemyHPBar(actor) end)
    NAMETAG.log(ok and "ebbind" or "ebbindx", ok and "头顶血条：用游戏小怪血条（WB_EnemyHPBar）" or "!! 头顶血条：ForSeq_ShowEnemyHPBar 失败：%s", tostring(err))
end

-- 11-15 用户："队友的血条应该是绿色的，不应该也是红的"：ally = true 绿条，false 红条（默认红）。只在变了时写
-- 【适配】Image:SetColorAndOpacity（头顶血条的那条 Image）
function NAMETAG.barColor(tag, ally)
    if not tag or not (tag.fill or tag.eb) then return end
    ally = ally == true
    if tag.ally == ally then return end
    tag.ally = ally
    if tag.eb then        -- 小怪血条是游戏的红条，不改它的颜色；队友改成名字绿色
        pcall(function() tag.tb:SetColorAndOpacity({ SpecifiedColor = ally and { R = 0.35, G = 1.0, B = 0.4, A = 1.0 } or { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }, ColorUseRule = 0 }) end)
        return
    end
    local ok, err = pcall(function()
        tag.fill:SetColorAndOpacity(ally and { R = 0.15, G = 0.75, B = 0.2, A = 0.95 } or { R = 0.85, G = 0.1, B = 0.1, A = 0.95 })
    end)
    if not ok then NAMETAG.log("barcol", "!! 头顶血条：改颜色失败：%s", tostring(err)) end
end

-- 【适配】UserWidget:SetPositionInViewport(像素, bRemoveDPIScale=true) + SetVisibility
function NAMETAG.place(tag, pc, pos)
    if not tag or not valid(tag.w) then return false end
    local x, y = nil, nil
    if pos and tag.text and tag.text ~= "" then x, y = NAMETAG.project(pc, pos) end
    local show = x ~= nil
    if show then pcall(function() tag.w:SetPositionInViewport({ X = x, Y = y }, true) end) end
    if show ~= tag.shown then
        tag.shown = show
        pcall(function() tag.w:SetVisibility(show and 3 or 1) end)      -- 3 = HitTestInvisible（不挡鼠标），1 = Collapsed
    end
    return true
end

-- 怪自己头顶那条血条（模组另画了一条时收起来，不然叠两条）。怪是模组刷的、用完就销毁，不用还原
-- 挨打时游戏会把那个组件重新显示（12-29 实测），所以连里面的界面一起调成全透明；界面是第一次显示才建的，掉血时再调一次
-- 大盾挨打扣盾不扣血，游戏照样把它显示出来（12-29 用户截图）→ 位置改成不跟人、挪到头顶 500 米，再怎么显示也看不到
-- 【适配】BP_RenewalNPC.HPBar（WidgetComponent）:SetHiddenInGame(true, true)、:SetAbsolute(true, false, false) + :K2_SetWorldLocation、:GetWidget():SetRenderOpacity(0)
function NAMETAG.npcBarOff(actor)
    if not valid(actor) then return false end
    local ok, err = pcall(function() local c = actor.HPBar; assert(valid(c), "no HPBar"); c:SetHiddenInGame(true, true); local l = actor:K2_GetActorLocation(); c:SetAbsolute(true, false, false); c:K2_SetWorldLocation({ X = l.X, Y = l.Y, Z = l.Z + 50000.0 }, false, {}, true); local w = c:GetWidget(); if valid(w) then w:SetRenderOpacity(0.0) end end)
    if not ok then NAMETAG.log("npcbar", "!! 怪自带的血条没收起来：%s", tostring(err)) end
    return ok
end

-- 【适配】UserWidget:RemoveFromParent
function NAMETAG.remove(tag)
    if tag and valid(tag.w) then pcall(function() tag.w:RemoveFromParent() end) end
end

local api = {
    nameTagNew = NAMETAG.new, nameTagSet = NAMETAG.set, nameTagBar = NAMETAG.bar, nameTagShachi = NAMETAG.shachi, nameTagEnergy = NAMETAG.energy, nameTagBind = NAMETAG.bind, nameTagBarColor = NAMETAG.barColor, nameTagStyle = NAMETAG.style, nameTagPlace = NAMETAG.place, nameTagRemove = NAMETAG.remove, npcBarOff = NAMETAG.npcBarOff,
    hudShow = E.hudShow,      -- §314 界面三态
    noteWorldLoad = E.noteWorldLoad,   -- 12-02 换世界后先不挂武器升级效果（LO.applyGE）
    menuOpen = E.menuOpen,    -- 11-26 游戏菜单真开着（UUU 暂停不算）
    hudLayout = E.hudLayout,  -- 11.23 当前在屏幕上的 HUD（多人房血条认 HUD 换没换）
    tagsMatching = tagsMatching, puppetDiag = puppetDiag, discardPuppet = discardPuppet, stashAway = stashAway,
    guardRecoveryCount = E.guardRecoveryCount, guardRecoveryIdleMontage = E.guardRecoveryIdleMontage, guardRecoveryEffects = E.guardRecoveryEffects, guardRecoveryReceiveFrames = E.guardRecoveryReceiveFrames, guardRecoveryRemove = E.guardRecoveryRemove, looseTag = E.looseTag,
    montageSection = montageSection, specInput = specInput, inputProbe = inputProbe, holdingInputs = holdingInputs, flushInput = HOLDC.flushRun, gameInputBlock = E.gameInputBlock, inputFlushMsg = function() return E.flushMsg end, uiCtxStrip = E.uiCtxStrip, uiCtxRestore = E.uiCtxRestore, combatCtx = function() return E.COMBAT_CTX end, unpause = E.unpause, capsuleSize = E.capsuleSize, spawnFxAt = E.spawnFxAt, fxActive = E.fxActive, worldFx = E.worldFx, abilityField = abilityField, montagePause = montagePause, inputCompInfo = inputCompInfo, holdTaskProbe = E.holdTaskProbe, inputEnsure = E.inputEnsure, worldTime = E.worldTime, linkAbilityInput = E.linkAbilityInput, inputHold = E.inputHold, inputHoldDump = E.inputHoldDump,
    teleportTo = teleportTo, traceHit = traceHit, traceActor = E.traceActor, actorInfo = E.actorInfo, setHidden = E.setHidden, overlapActors = TUBE.overlapActors, hismList = TUBE.hismList, hismInstancesIn = TUBE.hismInstancesIn, hismXf = TUBE.hismXf, hismSetXf = TUBE.hismSetXf, meshHalf = TUBE.meshHalf, tubeProbe = TUBE.probe, floorBelow = floorBelow, laserBeamSpawn = E.laserBeamSpawn, aimComps = E.aimComps, destroyComps = E.destroyComps, rotateComps = E.rotateComps, setControlRot = E.setControlRot, compRotStr = E.compRotStr, bulletSubsysProbe = E.bulletSubsysProbe, findObj = E.findObj, countBullets = E.countBullets, summonCount = E.summonCount, hitSources = E.hitSources, snapshotEffects = E.snapshotEffects, damagePartSnapshot = E.damagePartSnapshot, hitOwnerOf = E.hitOwnerOf, tensionLast = E.tensionLast, bulletDataCandidates = E.bulletDataCandidates, bulletScan = E.bulletScan, bulletWhere = E.bulletWhere,
    laserEmitterSpawn = E.laserEmitterSpawn, vehicleMesh = E.vehicleMesh, playOnMesh = E.playOnMesh, emitterInfo = E.emitterInfo, moveEmitter = E.moveEmitter, destroyActor = E.destroyActor, stopBullets = E.stopBullets,
    full = full, pathOf = pathOf, valid = valid, try = try, rawProp = rawProp, shortName = shortName,
    short = short, sameObj = sameObj, fnameStr = fnameStr, eachArr = eachArr, getP1PC = getP1PC, getP1 = getP1, world = E.world,
    interactKeys = E.interactKeys, interactDown = E.interactDown, canPortalInteract = E.canPortalInteract,
    puppet = puppet, gstat = gstat, now = now, attrSetOf = attrSetOf, attrOf = attrOf, attrReadBatch = E.attrReadBatch, attrBatch = E.attrBatch, hpOf = hpOf, wireVitals = E.wireVitals,
    rootMotionScale = rootMotionScale,
    trainingPosition = E.trainingPosition,
    trainingRedEpoch = E.trainingRedEpoch,
    setAttr = setAttr, setAttrBase = E.setAttrBase, setAttrCur = E.setAttrCur, ascOf = ascOf, factionComp = factionComp, factionActors = factionActors, factionValue = factionValue, factionName = factionName, anyToStr = anyToStr,
    montageOf = montageOf, montageByName = montageByName, playOn = playOn, tagNames = tagNames, tagsOf = tagsOf, activeAbilities = activeAbilities, abilitySpecClass = SPEC.classOf, cancelMoves = cancelMoves, dropAbility = E.dropAbility, cancelAbilities = cancelAbilities,
    yawTo = yawTo, setYaw = setYaw, facePlayer = E.facePlayer, placeInFront = placeInFront, setBraking = E.setBraking, equipWeapon = E.equipWeapon,
    mapName = mapName, retract = E.retract, cutMontage = cutMontage, lockingTarget = E.lockingTarget, lockTargetActor = E.lockTargetActor, setLockTarget = setLockTarget, yawOf = yawOf, stateComp = E.stateComp, abilitiesOf = abilitiesOf, tagReport = tagReport, geLockHealthClass = geLockHealthClass,
    noStealthByGE = E.noStealthByGE, animOf = animOf, standUp = standUp, healClass = healClass, refill = refill, backpack = E.backpack,
    lockSelf = lockSelf, unlockSelf = unlockSelf, copyStats = copyStats, puppetDead = puppetDead, removePuppet = removePuppet, createPuppet = E.createPuppet,
    findMonster = E.findMonster, TAG_WAYS = TAG_WAYS, NO_STEALTH_TAGS = NO_STEALTH_TAGS, GE_CANDIDATES = GE_CANDIDATES, HEAL_GES = HEAL_GES, COPY_ATTRS = COPY_ATTRS,
    montages = montages, isStoryMap = isStoryMap, travelTo = travelTo, airOf = airOf, wireMotion = E.wireMotion, launch = launch, hover = hover, unhide = unhide,
    activeMontage = activeMontage, montageSources = montageSources, playSeqOn = playSeqOn, montageSetPos = E.montageSetPos, montageNotifies = E.montageNotifies, attrAll = attrAll,
    bossBarShow = bossBarShow, bossBarHide = bossBarHide, bossBarOf = bossBarOf, bossBarSet = bossBarSet, bossBarDiag = bossBarDiag,
    bossBarVd = bossBarVd, hpBarVirtual = hpBarVirtual,                                          -- §489 虚血：对手 Boss 血条 / 自己血条
    bossBarShachiShow = bossBarShachiShow, bossBarListed = E.bossBarListed, bossBarSweep = E.bossBarSweep, bossBarChar = E.bossBarChar, weaponUiRefresh = E.weaponUiRefresh, attrModProbe = E.attrModProbe, attrModSet = attrModSet, attrDiff = E.attrDiff,
    weaponLevel = E.weaponLevel, saveVeto = E.saveVeto, difficultyMode = E.difficultyMode, combatConfig = E.combatConfig, configCopy = E.configCopy, configRestore = E.configRestore, geSet = E.geSet, geCounts = E.geCounts, geTags = E.geTags, arrCounts = E.arrCounts, geMods = geMods, cleanse = cleanse,
    guardBFix = E.guardBFix, GUARD_B = E.GUARD_B,
    geFind = E.geFind, geRemoveCls = E.geRemoveCls, geDropHealthLocks = E.geDropHealthLocks, geApplyCls = E.geApplyCls,
    forcedApply = E.forcedApply, forcedRestore = E.forcedRestore, forcedActive = forcedActive, weaponSnapped = E.weaponSnapped,
    loadoutLists = E.loadoutLists, loadoutPush = E.loadoutPush, loadoutPop = E.loadoutPop, loadoutSnapshot = E.loadoutSnapshot,
    hookSaveFns = E.hookSaveFns, unhookAll = E.unhookAll,
    hitsrcInstall = E.hitsrcInstall, hitsrcInfo = E.hitsrcInfo, hitsrcDrain = E.hitsrcDrain,     -- §386 伤害真实出手者（钩子）
    deflectInstall = E.deflectInstall, deflectCount = E.deflectCount,
    takenInstall = E.takenInstall, takenOn = E.takenOn, takenLast = E.takenLast, takenSince = E.takenSince, takenInfo = E.takenInfo,     -- §499 OnTaken
    accEquipped = accEquipped, accAssemble = E.accAssemble, accSlots = accSlots, objCounts = E.objCounts,
    findOrLoad = E.findOrLoad,
    -- 12-08 §520 1a 防回收 + 带缓存的加载（pbz_game_keep.lua）
    -- （pbz_game_keep.lua 在本段之后载入，这里转一手）
    keepObj = function(...) return LO.keepObj(...) end, releaseKept = function(...) return LO.releaseKept(...) end,
    loadKept = function(...) return LO.loadKept(...) end, keptCount = function(...) return LO.keptCount(...) end,
    keepStats = function(...) return LO.keepStats(...) end,
    -- 12-08 §521 包 2（pbz_game_share.lua，也在本段之后载入）：对象身份 / 扫描 / 地图块数 / 观战镜头 / 无敌效果路径
    ident = function(...) return LO.ident(...) end, stillSame = function(...) return LO.stillSame(...) end,
    sameAddr = function(...) return LO.sameAddr(...) end,
    findAll = function(...) return LO.findAll(...) end, levelCount = function(...) return LO.levelCount(...) end,
    camCreate = function(...) return LO.camCreate(...) end, camView = function(...) return LO.camView(...) end,
    camFree = function(...) return LO.camFree(...) end,
    -- 12-08 §522 3a 替身池（pbz_game_pool.lua，也在本段之后载入）：生成 / 复用、藏起、阵营
    pupSpawn = function(...) return LO.pupSpawn(...) end, pupHide = function(...) return LO.pupHide(...) end,
    pupFaction = function(...) return LO.pupFaction(...) end, pupRelation = function(...) return LO.pupRelation(...) end,
    -- 12-08 §523 包 4（pbz_game_tools.lua，也在本段之后载入）：退避重试 / 贴地 / 寻路长度 / 停 AI·叫醒·组件 tick·常驻技能 /
    -- 加载中·过场 / 冻住新角色 / 钩子只挂一次
    backoff = function(...) return LO.backoff(...) end, backoffWait = function(...) return LO.backoffWait(...) end,
    backoffReset = function(...) return LO.backoffReset(...) end,
    mountOf = function(...) return LO.mountOf(...) end,
    snapToFloor = function(...) return LO.snapToFloor(...) end, pathLen = function(...) return LO.pathLen(...) end,
    aiStop = function(...) return LO.aiStop(...) end, aiWake = function(...) return LO.aiWake(...) end,
    compTick = function(...) return LO.compTick(...) end, notResident = function(...) return LO.notResident(...) end,
    gameLoading = function(...) return LO.gameLoading(...) end, inCutscene = function(...) return LO.inCutscene(...) end,
    freezePawn = function(...) return LO.freezePawn(...) end, unfreezePawn = function(...) return LO.unfreezePawn(...) end,
    hookOnce = function(...) return LO.hookOnce(...) end,
    -- 12-25 摆静态模型 / 声音 / 黑屏 / 跳 / 按键（pbz_game_props.lua，也在本段之后载入）
    propAsset = function(...) return LO.propAsset(...) end, propSpawn = function(...) return LO.propSpawn(...) end,
    manSpawn = function(...) return LO.manSpawn(...) end, manPlay = function(...) return LO.manPlay(...) end, manRate = function(...) return LO.manRate(...) end,
    manOk = function(...) return LO.manOk(...) end, manFix = function(...) return LO.manFix(...) end, manMat = function(...) return LO.manMat(...) end, manMatSet = function(...) return LO.manMatSet(...) end,
    propSetMesh = function(...) return LO.propSetMesh(...) end, propMove = function(...) return LO.propMove(...) end,
    propTurn = function(...) return LO.propTurn(...) end, propAttach = function(...) return LO.propAttach(...) end,
    propFree = function(...) return LO.propFree(...) end, halfHeight = function(...) return LO.halfHeight(...) end,
    soundAt = function(...) return LO.soundAt(...) end, soundVolBad = function() return LO.soundVolBad end, blackout = function(...) return LO.blackout(...) end, screenTint = function(...) return LO.screenTint(...) end,
    moveLock = function(...) return LO.moveLock(...) end, jump = function(...) return LO.jump(...) end,
    walkSpeed = function(...) return LO.walkSpeed(...) end, speedCap = function(...) return LO.speedCap(...) end, keyDown = function(...) return LO.keyDown(...) end,
    cdoTags = E.cdoTags,
    alertScaleHook = E.alertScaleHook, ALERT = E.ALERT, alertMonLoad = E.alertMonLoad,
    LO = LO,
}
-- 【适配】通用的原生接口包：玩法 mod 自己的引擎适配（比如 mods/royale 的 pbz_royale_engine.lua）拿它当 env，
-- 适配层不认识具体玩法。opts 里已有的键不覆盖（测试 / 调用方可注入）；本表全部导出 + 引擎全局。
function api.nativeEnv(opts)
    opts = opts or {}
    for key, value in pairs(api) do
        if opts[key] == nil then opts[key] = value end
    end
    opts.G = api
    opts.FName = FName
    -- 12-08 §520：玩法 mod 的加载自己决定留不留（里武林小怪蓝图有自己的标签），这里不替它留在基础包标签下
    opts.loadObject = opts.loadObject or function(path, timing) return LO.loadObject(path, timing, false) end
    opts.findAll = opts.findAll or FindAllOf
    opts.findFirst = opts.findFirst or FindFirstOf
    opts.UEHelpers = UEHelpers
    return opts
end
return api
end
