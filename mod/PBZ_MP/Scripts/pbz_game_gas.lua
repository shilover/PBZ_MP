-- pbz_game_gas.lua —— 从 pbz_game.lua 原样搬出来的一段：GAS：技能表、给技能、放招（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local out, NET, LO, E, dead, full, pathOf, valid = P__.out, P__.NET, P__.LO, P__.E, P__.dead, P__.full, P__.pathOf, P__.valid
local rawProp, shortName, sameObj, fnameStr, eachArr, now, ascOf = P__.rawProp, P__.shortName, P__.sameObj, P__.fnameStr, P__.eachArr, P__.now, P__.ascOf
-- ============================================================ GAS：技能路径表 pbz_abilities.lua + 给技能 / GameplayEffect

-- 技能名 → 完整路径表（pbz_abilities.lua），第一次用时加载
-- 【适配】require("pbz_abilities")：技能类名 → 完整路径表（tools/gen_abilities.py 从 IoStore 生成，v0.17.0，§30）
function LO.index()
    if LO.abIndex == nil then
        local ok, t = pcall(require, "pbz_abilities")
        LO.abIndex = (ok and type(t) == "table") and t or false
        out("技能路径表 pbz_abilities：%s", LO.abIndex and "已加载" or ("加载失败 " .. tostring(t)))
    end
    return LO.abIndex
end

-- 替身没有某个技能：按 pbz_abilities.lua 的路径加载并 K2_GiveAbility（Phantom Pact game.playMove 的兜底）。每个"替身×技能"只试一次
-- 【适配】按 pbz_abilities 的路径 StaticFindObject / LoadAsset 技能类，ASC:K2_GiveAbility(cls, 1, -1)（v0.17.0，§30）
-- 【适配】residentOnly 用于换刀尚未完成的拔刀斩，只查已加载的技能类。
function LO.give(pup, name, map, again, residentOnly)       -- again = 这次不管"只试一次"（§170 玩家自己的饰品技能每场要再给）
    local key = pathOf(pup) .. "|" .. name
    LO.gaveTried = LO.gaveTried or {}
    if LO.gaveTried[key] and not again then return nil end
    LO.gaveTried[key] = true
    local profile = NET and NET.pt
    local pt = profile and os.clock()
    local cls = map[name]
    if not valid(cls) and LO.index() then
        -- 表里是类的完整路径（v0.17.2）。同名有多份时优先对方武器的目录（例：绝影版 Double 招式在 DoubleBalde/Default/JueYing/）
        local paths = {}
        for _, path in ipairs(LO.abIndex.map[name] or {}) do
            if NET.rwc and NET.rwc:find("JueYing", 1, true) and path:find("JueYing", 1, true) then
                table.insert(paths, 1, path)
            else
                paths[#paths + 1] = path
            end
        end
        for _, path in ipairs(paths) do
            cls = StaticFindObject(path)
            if not valid(cls) and not residentOnly and type(LoadAsset) == "function" then
                local loadAt = profile and os.clock()
                pcall(LoadAsset, (path:gsub("_C$", "")))
                if profile then profile("·放·同步加载技能", loadAt) end
                cls = StaticFindObject(path)
            end
            if valid(cls) then break end
        end
    end
    if profile then pt = profile("·放·补技能查类", pt) end
    if not valid(cls) then
        if residentOnly then
            LO.gaveTried[key] = nil
            return nil
        end
        out("  给技能 %s：找不到类", name)
        return nil
    end
    -- 12-02：技能类没加载完不给（给了可能马上被激活 → 跳空地址），也不算"试过"，下次再给
    if LO.classReady and LO.classReady(cls) == false then
        LO.gaveTried[key] = nil
        return nil
    end
    local asc = ascOf(pup)
    if profile then pt = profile("·放·补技能准备", pt) end
    local ok, err = pcall(function() asc:K2_GiveAbility(cls, 1, -1) end)
    if profile then profile("·放·原生给技能", pt) end
    out("  给替身技能 %s：%s", name, ok and "K2_GiveAbility 成功" or ("失败 " .. tostring(err)))
    if ok then map[name] = cls; if LO.buffDirty then LO.buffDirty(pup) end; return cls end
    return nil
end

-- §191 加载不到的路径记下来、60 秒内不再重试：v0.30.3 饰品去重每秒拿一个不存在的路径（GE_Accessory_HighCycle_Survival_1）
-- 同步 LoadAsset 两次，内测"装上就卡"（宇 11-09 日志：0.30.3 每秒一顿，0.30.2 没有）
LO.geMiss = {}
-- 【适配】StaticFindObject / LoadAsset 一个 GameplayEffect 类
function LO.geClass(path)
    local miss = LO.geMiss[path]
    if miss and now() - miss < 60 then return nil end
    local cls = LO.keptGet and LO.keptGet(path)      -- 12-08 §520 1a：留着的直接用
    if cls then return cls end
    cls = StaticFindObject(path)
    if not valid(cls) and type(LoadAsset) == "function" then
        pcall(LoadAsset, (path:gsub("_C$", "")))
        cls = StaticFindObject(path)
    end
    if not valid(cls) then LO.geMiss[path] = now(); return nil end
    LO.geMiss[path] = nil
    if LO.keepPut then LO.keepPut(path, cls) end
    return cls
end

-- §236 受击预测用：资源对象（动画 / 子弹数据），先找内存里的，没有再 LoadAsset（原在 main.lua 的 PDX.obj，挪进适配层）
-- 【适配】StaticFindObject / LoadAsset（路径去掉 .后缀 再加载）
function E.findOrLoad(path)
    local kept = LO.keptGet and LO.keptGet(path)      -- 12-08 §520 1a：留着的直接用；新读到的留住
    if kept then return kept end
    local function keep(o) if LO.keepPut then LO.keepPut(path, o) end; return o end
    local ok, o = pcall(StaticFindObject, path)
    if ok and valid(o) then return keep(o) end
    if type(LoadAsset) == "function" then
        local okL, r = pcall(function() return LoadAsset(path:match("^([^.]+)")) end)
        if okL and valid(r) then return keep(r) end
        ok, o = pcall(StaticFindObject, path)
        if ok and valid(o) then return keep(o) end
    end
    return nil
end

-- §170 饰品换级用：按 Handle 清掉一个技能格 / 给一个技能类并试着激活（被动技能一般自己激活）
-- 【适配】ASC:ClearAbility({ Handle = h })；返回成没成功
function LO.clearAbility(asc, h)
    return (pcall(function() asc:ClearAbility({ Handle = h }) end))
end
-- 【适配】ASC:K2_GiveAbility(类, 1, -1) + ASC:TryActivateAbilityByClass(类, true)；返回给没给成
function LO.giveClass(asc, cls)
    -- 12-02：技能类还没加载完就激活会跳空地址（见 LO.applyGE 上面的说明）；没加载完先不给，调用方当没给成
    if LO.classReady and LO.classReady(cls) == false then return false end
    local ok = pcall(function() asc:K2_GiveAbility(cls, 1, -1) end)
    if ok then
        pcall(function() asc:TryActivateAbilityByClass(cls, true) end)
        if LO.buffDirty then LO.buffDirty() end          -- 12-06 不知道是谁的 ASC：所有替身都标一下（只是记个时间）
    end
    return ok
end
-- §165.6 动画长度探针用：按资产路径加载并找到对象（没有返回 nil）
-- 12-08 §520 1a：keepTag（第三个参数）= 留在哪个标签下，默认 "base"；false = 不留不缓存（玩法自己管，如里武林小怪蓝图）。
-- 留着的直接返回（DEFANIM 格挡动作、回放补播的蒙太奇、动画长度探针都走这里）
-- 【适配】LoadAsset(路径) + StaticFindObject(路径)
function LO.loadObject(path, timing, keepTag)
    if keepTag ~= false and LO.keptGet then
        local kept = LO.keptGet(path, keepTag)
        if kept then
            if timing then timing.loadAssetMs, timing.findMs, timing.cache = 0, 0, "命中" end
            return kept
        end
    end
    local started = timing and os.clock()
    pcall(function() if type(LoadAsset) == "function" then LoadAsset(path) end end)
    if timing then
        timing.loadAssetMs = (os.clock() - started) * 1000
        started = os.clock()
    end
    local o
    pcall(function() o = StaticFindObject(path) end)
    o = valid(o) and o or nil
    if timing then timing.findMs = (os.clock() - started) * 1000 end
    if o and keepTag ~= false and LO.keepPut then LO.keepPut(path, o, keepTag) end
    return o
end

-- 【适配】ASC:BP_ApplyGameplayEffectToSelf(GE 类, 等级（默认 1）, ASC:MakeEffectContext())；返回成没成功
-- 12-02 00:01:49 崩溃（完整转储）：进庞镇存档、世界加载 60 秒后 3 秒，给刚生成的 2 号替身补对方的武器效果
-- GE_Weapon_MiaoShouFeiDao_CommonUpgrade → 这个 GE 顺带"给并激活"妙手飞刀被动技能，技能蓝图类还没加载完（函数对象
-- 带 RF_NeedPostLoad、Func 还是空）→ UFunction::Invoke 跳空地址。11-24 12:07 那次（换图后约 1 秒挂标准数值 30 级效果）同一签名。
-- 规避（用户 12-02 定"按标记判断"）：挂 GE 前看 GE 自己和它 GrantAndActivateAbilities 会给的技能类（含默认对象、每个函数）
-- 还带不带"没加载完"的对象标志（RF_NeedLoad / RF_NeedPostLoad / RF_NeedPostLoadSubobjects）；带着就先不挂、返回 false，
-- 调用方（替身武器效果同步 30 拍后 / 标准数值下次）自己重试。这版 UE4SS 读不到标志时退回旧办法：换世界 15 秒内不挂 /UpgradeData/ 下的
LO.WORLD_SETTLE = 15
LO.worldAt, LO.settleSkip, LO.classOk, LO.geWait = nil, {}, {}, {}
LO.cfgMiss = {}             -- 同一武器找不到时限制同步加载，内存查询照常。
function E.noteWorldLoad()
    LO.worldAt, LO.settleSkip, LO.classOk, LO.geWait = now(), {}, {}, {}
    LO.buffPuppets, LO.buffNext = {}, nil      -- 12-06 旧世界的替身：只丢引用，不碰（valid() 兜不住已释放的对象）
    LO.cfgMiss = {}
    LO.iaMiss = {}                         -- 12-29 §593 找不到的按键资源（E.inputHold）：换世界再找一次
    LO.markA = nil                         -- 12-27 大招落点标记（LO.bossMarks）：旧世界的只丢引用
    LO.clsNames, LO.clsNamesN = {}, 0      -- 12-09 技能类短名缓存（按地址）：旧世界的类可能被回收、地址给别的类用
end
local function geSettling(path)
    if not LO.worldAt or type(path) ~= "string" or not path:find("/UpgradeData/", 1, true) then return false end
    return now() - LO.worldAt < LO.WORLD_SETTLE
end
-- 【适配】UE4SS UObject:HasAnyFlags(EObjectFlags)；全局 EObjectFlags 表没有就用 UE 5.7 的值（0x400 / 0x1000 / 0x2000）
local function notReadyFlags()
    if LO.NOT_READY_FLAGS then return LO.NOT_READY_FLAGS end
    local a, b, c = 0x400, 0x1000, 0x2000
    local t = rawget(_G, "EObjectFlags")
    if t ~= nil then
        pcall(function()
            a = tonumber(t.RF_NeedLoad) or a
            b = tonumber(t.RF_NeedPostLoad) or b
            c = tonumber(t.RF_NeedPostLoadSubobjects) or c
        end)
    end
    LO.NOT_READY_FLAGS = a | b | c
    return LO.NOT_READY_FLAGS
end
-- true = 还没加载完；false = 好了；nil = 读不到标志
local function objPending(o)
    if not valid(o) then return true end
    local ok, r = pcall(function() return o:HasAnyFlags(notReadyFlags()) end)
    if not ok or type(r) ~= "boolean" then return nil end
    return r
end
-- 一个类（自己 + 默认对象 + 每个函数）加载完没：true / false, 没好的那个 / nil, 原因（读不到标志）
-- 【适配】UClass:GetCDO / ForEachFunction
function LO.classReady(cls)
    if not valid(cls) then return false, "类无效" end
    local key = pathOf(cls)
    if LO.classOk[key] then return true end
    local p = objPending(cls)
    if p == nil then return nil, "读不到对象标志" end
    if p then return false, shortName(key) or key end
    local cdo
    pcall(function() cdo = cls:GetCDO() end)
    if cdo ~= nil and objPending(cdo) then return false, "Default__" .. tostring(shortName(key)) end
    local bad
    pcall(function()
        cls:ForEachFunction(function(f)
            if bad == nil and objPending(f) then
                local n = "?"
                pcall(function() n = f:GetFName():ToString() end)
                bad = n
            end
        end)
    end)
    if bad then return false, tostring(shortName(key)) .. ":" .. bad end
    LO.classOk[key] = true
    return true
end
-- 武器配置（PBZ_MainWeaponConfig / PBZ_SubWeaponConfig）会给的技能类 + 效果（效果按 geReady 再查它给的技能）都加载完没
-- 【适配】配置蓝图字段（usmap / weapon_mult.py 查到）：Equip / Owning (Passive) Abilities、Change Weapon Abilities、Change Armed Ability、Equip / Owning Effects
LO.CFG_ABILITY_FIELDS = { "Equip Abilities", "Owning Abilities", "Equip Passive Abilities", "Owning Passive Abilities", "Change Weapon Abilities" }
LO.CFG_EFFECT_FIELDS = { "Equip Effects", "Owning Effects" }
function LO.configReady(cfg)
    local p = objPending(cfg)
    if p == nil then return nil, "读不到对象标志" end
    if p then return false, shortName(pathOf(cfg)) end
    local res, reason = true, nil
    local function check(v, isGE)
        if res ~= true or v == nil then return end
        local okV, isObj = pcall(function() return v.IsValid ~= nil end)
        if not (okV and isObj) then return end      -- 不是对象（结构等）：读不到就不查
        -- 12-13 用户转 FFFD"你火流星是金瓜、软剑是关刀"：配置里空着的技能 / 效果格（null 引用）以前按"类无效"算没加载完，
        -- 这把武器永远 pending、替身一直拿着本机自己的武器（12-02 起影武换装 0 次成功）。空格不会被给 / 激活，跳过
        if not valid(v) then return end
        local r, w
        if isGE then r, w = LO.geReady(v) else r, w = LO.classReady(v) end
        if r ~= true then res, reason = r, w end
    end
    for _, f in ipairs(LO.CFG_ABILITY_FIELDS) do eachArr(rawProp(cfg, f), function(_, v) check(v, false) end) end
    check(rawProp(cfg, "Change Armed Ability"), false)
    for _, f in ipairs(LO.CFG_EFFECT_FIELDS) do eachArr(rawProp(cfg, f), function(_, v) check(v, true) end) end
    return res, reason
end
-- GE 自己 + 它 GrantAndActivateAbilities.GrantAbilityConfigs[].Ability 给的技能类都加载完没（同 classReady 的返回）
-- 【适配】GE 默认对象 GEComponents、组件类名 GrantAndActivateAbilities、FGameplayAbilitySpecConfig.Ability
function LO.geReady(geCls)
    local r, why = LO.classReady(geCls)
    if r ~= true then return r, why end
    local cdo
    pcall(function() cdo = geCls:GetCDO() end)
    if cdo == nil then return true end
    local res, reason = true, nil
    eachArr(rawProp(cdo, "GEComponents"), function(_, comp)
        if res ~= true or comp == nil then return end
        local okC, cc = pcall(function() return comp:GetClass() end)
        if okC and valid(cc) and shortName(pathOf(cc)) == "GrantAndActivateAbilities" then
            eachArr(rawProp(comp, "GrantAbilityConfigs"), function(_, cfg)
                if res ~= true then return end
                local ab = rawProp(cfg, "Ability")
                if ab ~= nil and valid(ab) then      -- 12-13 空格跳过（同 configReady）
                    local r2, w2 = LO.classReady(ab)
                    if r2 ~= true then res, reason = r2, w2 end
                end
            end)
        end
    end)
    return res, reason
end
function LO.applyGE(actor, path, label, lv)
    local w = LO.geWait[path]
    if w and now() - w.last < 1.0 then return false end      -- 刚查过没加载完：1 秒内不再查
    local cls, asc = LO.geClass(path), ascOf(actor)
    if not (cls and valid(asc)) then out("  %s：%s", label, cls and "没有 ASC" or "找不到 GE"); return false end
    local ready, why = LO.geReady(cls)
    if ready == nil then
        if not LO.flagWarned then LO.flagWarned = true; out("!! 挂效果前查加载标志：%s，退回按换世界后 %d 秒判断", tostring(why), LO.WORLD_SETTLE) end
        if geSettling(path) then
            if not LO.settleSkip[path] then
                LO.settleSkip[path] = true
                out("  %s：换世界 %.0f 秒内先不挂（武器升级效果会激活技能，技能类可能还没加载完），稍后重试", tostring(label), now() - LO.worldAt)
            end
            return false
        end
    elseif ready == false then
        local t = now()
        if not w then
            LO.geWait[path] = { first = t, last = t, logged = 0 }
            w = LO.geWait[path]
            out("  %s：%s 还没加载完（对象带加载中标志），先不挂、稍后重试", tostring(label), tostring(why))
        end
        w.last = t
        if t - w.first >= 30 and w.logged < 1 then
            w.logged = 1
            out("!! %s：等了 %.0f 秒 %s 还没加载完，继续等", tostring(label), t - w.first, tostring(why))
        end
        return false
    end
    if w then
        out("  %s：等了 %.1f 秒，加载完了，现在挂", tostring(label), now() - w.first)
        LO.geWait[path] = nil
    end
    local ok, r = pcall(function() return asc:BP_ApplyGameplayEffectToSelf(cls, lv or 1, asc:MakeEffectContext()) end)
    out("  %s：BP_ApplyGameplayEffectToSelf %s", label, ok and "成功" or ("失败 " .. tostring(r)))
    if ok and LO.buffDirty then LO.buffDirty(actor) end      -- 12-06 效果可能顺带给技能（GrantAbilities）
    return ok, r
end

-- 【适配】ASC:RemoveActiveGameplayEffectBySourceEffect(GE 类, nil, -1)。label 为 nil 时不记日志（§159 冲刺冷却每次都清）；返回调用成没成功
function LO.removeGE(actor, path, label)
    local cls, asc = LO.geClass(path), ascOf(actor)
    if not (cls and valid(asc)) then return false end
    local ok, r = pcall(function() asc:RemoveActiveGameplayEffectBySourceEffect(cls, nil, -1) end)
    if label then out("  %s：RemoveActiveGameplayEffectBySourceEffect %s", label, ok and "成功" or ("失败 " .. tostring(r))) end
    return ok
end

-- §239 替身保持战斗状态（CharacterState.InCombat）：GE_Chaos_*Buff 等效果要求目标处于战斗状态。
-- /SGameAI/GameplayEffect/GE_InBossFight.GE_InBossFight_C 赋予 CharacterState.InCombat.Boss 标签，无额外条件
LO.GE_COMBAT = "/SGameAI/GameplayEffect/GE_InBossFight.GE_InBossFight_C"

-- 【适配】ASC:HasMatchingGameplayTag({ TagName = FName("CharacterState.InCombat") }) + 施加 GE_InBossFight
function LO.ensureCombat(actor)
    local asc = ascOf(actor)
    if not valid(asc) then return false end
    local okH, has = pcall(function() return asc:HasMatchingGameplayTag({ TagName = FName("CharacterState.InCombat") }) end)
    if okH and has then return true end
    return LO.applyGE(actor, LO.GE_COMBAT, "替身进入战斗状态")
end

-- §118 身上生效的武器效果 GE：武器升级（白影 GE_Baiying_FrozenReinforced_Lv1–3 / LockFrozenWhileBlocked 加冰冻积累、
-- 混沌 GE_Weapon_ChaosBlade_Lv15 …）和形态 / 增益（混沌冰形态 GE_Chaos_FrostBuff、GE_BaiYing_Buff）。
-- 只要路径在 WGE_ROOT 下、而且不直接改属性的（Def.Modifiers 为空：改属性的已经随 att= 过去，再上一份会算两次）。
-- §163 影之武装的升级在 WGE_SHAQI 下（贪狼铸魂 GE_TanLang_Evolution 给 CharacterState.WeaponUpgrade.TanLang.Evolution，
-- 贪狼三招有这个标签才放紫火子弹 BulletData_TanLang_GhostFire），短名前面带 "ShaqiWeapon/"（主武器目录里没有叫这个的）。
-- 返回 { "BaiYing/UpgradeData/GE_Baiying_FrozenReinforced_Lv1", "ShaqiWeapon/TanLang/UpgradeData/GE_TanLang_Evolution", … }
-- （去重、排序）；读不到容器返回 nil
LO.WGE_ROOT, LO.wgeMods = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/", {}
LO.WGE_HUN, LO.WGE_SHAQI = "/PBZCombatAsset/ActorData/Players/Hun/", "ShaqiWeapon/"
-- §349 攻击方身上的武器状态（招式按它换判定 / 加伤），不管有没有 Modifiers、名字带不带 Buff 都发（下面的规则漏了这几个）：
--   黑魔伤魔剑 GE_Hun_HeiMoShang_Buff（Attack ×1.2 + 标签 HeiMoShang.Buff，45 处动作按它多放剑气）、
--   妖锯狂暴 GE_Hun_YuuBlade_Buff（Attack ×1.2）、天煞双钺强化一 / 二阶（标签 ShuangYue.Enhanced.Phase1 / 2，142 处动作换高倍率判定，
--   一阶重击 +25%、二阶全部 +50% 走 PreCalc 组件）。资产字段见 _tools/gasgraph/PvP基础数据/状态加伤.md、状态门控判定.csv。
--   带 Modifiers 的两个会改替身攻击属性：LO.apply 每次按"对方配装 × 这两个的乘数"整个重写，不会算两次（§349）
LO.WGE_STATE = { ["HeiMoShang/GE_Hun_HeiMoShang_Buff"] = true, ["YuuBlade/GE_Hun_YuuBlade_Buff"] = true,
                 ["ShuangYue/GameplayEffects/GE_ShuangYue_Reinforcement_Phase1"] = true,
                 ["ShuangYue/GameplayEffects/GE_ShuangYue_Reinforcement_Phase2"] = true }

-- 【适配】ASC.ActiveGameplayEffects.GameplayEffects_Internal[i].Spec.Def（只读属性，不调函数）、GE 默认对象的 Modifiers
function LO.weaponEffects(actor)
    local asc = ascOf(actor)
    if not valid(asc) then return nil end
    local arr = rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local seen, list = {}, {}
    local okE = eachArr(arr, function(_, age)
        local def = rawProp(rawProp(age, "Spec"), "Def")
        if not valid(def) then return end
        local p = pathOf(def)        -- /PBZCombatAsset/…/GE_X.Default__GE_X_C
        local id = p:sub(1, #LO.WGE_ROOT) == LO.WGE_ROOT and p:sub(#LO.WGE_ROOT + 1):match("^([%w_/]+)%.") or nil
        if not id and p:sub(1, #LO.WGE_HUN + #LO.WGE_SHAQI) == LO.WGE_HUN .. LO.WGE_SHAQI then     -- §163 影之武装
            id = p:sub(#LO.WGE_HUN + 1):match("^([%w_/]+)%.")
        end
        if not id or seen[id] then return end
        seen[id] = true
        if LO.wgeMods[id] == nil then
            local n = 0
            local okM = eachArr(rawProp(def, "Modifiers"), function() n = n + 1 end)
            LO.wgeMods[id] = okM and n or -1         -- 读不到 Modifiers = 不知道，不发
        end
        -- 只要升级和增益（名字带 Buff）；同目录下还有挨打方身上的效果（白影 GameplayEffects/GE_BaiYing_AssaultTriggered），不发。
        -- §159 升级 GE 多数在 UpgradeData/，双月 / 破军的在 WeaponUpgrade/（双月进阶冲刺要的 CanSwiftDash 就在这里，以前漏了）
        -- §163 影之武装黄金火铳的升级在 Upgrade/（主武器没有这个目录）
        local isUpg = id:find("/UpgradeData/", 1, true) or id:find("/WeaponUpgrade/", 1, true) or id:find("/Upgrade/", 1, true)
            or (id:match("([^/]+)$") or ""):find("Buff", 1, true)
        if (LO.wgeMods[id] == 0 and isUpg) or LO.WGE_STATE[id] then list[#list + 1] = id end
    end)
    if not okE then return nil end
    table.sort(list)
    return list
end

-- §349 读一个默认对象（CDO）上的几个数字属性（只读）。返回 { 名 = 数 }（读不到的不在表里）；对象还没载入返回 nil
-- 【适配】StaticFindObject(<包路径>.Default__<类>_C) + 直接读属性
function LO.cdoNums(path, names)
    local okF, o = pcall(StaticFindObject, path)
    if not (okF and valid(o)) then return nil end
    local t = {}
    for _, n in ipairs(names) do
        local v = rawProp(o, n)
        if type(v) == "number" then t[n] = v end
    end
    return t
end

-- §389 按技能类名拿整个类的默认对象（CDO）：pbz_abilities 里是 "<包路径>.<类名>_C"，
-- CDO 是 "<包路径>.Default__<类名>_C"（和 §349 LO.cdoNums 读的写法一样）。给 §372 / §389 补"不在技能格里的招"用。
-- allowLoad 默认不加载：对局开始时把整把武器的技能资产全 LoadAsset 一次会卡；类没载入就跳过，等它真被放出来
-- （那时资产已载入）再由 onAbility 补。true 时找不到才 LoadAsset 一次（测试 / 手动排查用）。
-- 【适配】require("pbz_abilities").map[类名] → StaticFindObject(<包>.Default__<类>)；allowLoad 时没有就 LoadAsset 一次再找
function LO.cdoByName(name, allowLoad)
    if type(name) ~= "string" or name == "" then return nil end
    LO.index()
    local paths = LO.abIndex and LO.abIndex.map and LO.abIndex.map[name]
    if type(paths) ~= "table" then return nil end
    for _, path in ipairs(paths) do
        local pkg, cls = path:match("^(.-)%.([^%.]+)$")
        if pkg and cls then
            local cdoPath = pkg .. ".Default__" .. cls
            local o = StaticFindObject(cdoPath)
            if not valid(o) and allowLoad and type(LoadAsset) == "function" then
                pcall(LoadAsset, (path:gsub("_C$", "")))
                o = StaticFindObject(cdoPath)
            end
            if valid(o) then return o end
        end
    end
    return nil
end

-- §389.1 所有活着的某类对象（技能实例 / 被动实例）；FindAllOf 按类短名，读不到返回 {}（不抛）。
-- 斩马刀自伤那段要直接改"开打前就建好的技能实例"，不能只靠技能格（多人房 / 对决里经常读不到 ActivatableAbilities）。
-- 【适配】FindAllOf(类短名)
function LO.liveInsts(name)
    if type(name) ~= "string" or name == "" then return {} end
    local list = LO.findAll(name)      -- 12-08 §521 2c 适配层同一份 pcall(FindAllOf)（出错 / 没有 = 空表）
    -- §488 FindAllOf 按类名会把**子类**的实例也带出来：扫父类 GA_Hun_ZhanMa_HeavyAttack_Base_C（原值 0.05）时把 B / BB / AB …
    -- 所有重击实例都写成父类的目标值（12-01 实测交手中 B 实例被写成 0.005、对局后写回成 0.05）。只留类名正好是 name 的；类名读不到的照留
    local out = {}
    for _, o in ipairs(list) do
        local okC, cls = pcall(function() return o:GetClass() end)
        local cn = okC and valid(cls) and E.objectShortName(cls) or nil
        if cn == nil or cn == name then out[#out + 1] = o end
    end
    return out
end

-- 【适配】FindAllOf("GameplayAbility") 包含子类。按实际类归组，避免每个斩马刀类都遍历一次全局对象表。
function LO.liveAbilityInstancesByName(names)
    local ok, list = pcall(FindAllOf, "GameplayAbility")
    if not (ok and type(list) == "table" and #list > 0) then return nil end
    local byName = {}
    for _, n in ipairs(names) do byName[n] = {} end
    for _, obj in ipairs(list) do
        if valid(obj) then
            local okClass, cls = pcall(function() return obj:GetClass() end)
            local name = okClass and valid(cls) and E.objectShortName(cls)
            if not name or name == "" or name == "<invalid>" then return nil end   -- 读不全则退回逐类查询
            local group = byName[name]
            if group then group[#group + 1] = obj end
        end
    end
    return byName
end

-- §372 角色技能格里类名匹配 pat、默认对象上有数字属性 prop 的技能（斩马刀重击的 HealthCostPercent 是蓝图变量，
-- 父类 GA_Hun_ZhanMa_HeavyAttack_Base）。返回 { { name, cdo = 默认对象, cdoV = 默认对象上的值, insts = { 实例… } }, … }；没 ASC 返回 nil
-- 【适配】ASC.ActivatableAbilities.Items[i].Ability（= 技能的默认对象）、NonReplicatedInstances / ReplicatedInstances
function LO.costSpecs(actor, pat, prop)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil end
    local list = {}
    eachArr(items, function(_, spec)
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end
        local okC, cls = pcall(function() return ab:GetClass() end)
        local name = okC and valid(cls) and E.objectShortName(cls) or nil
        if not (name and name:find(pat)) then return end
        local v = rawProp(ab, prop)
        if type(v) ~= "number" then return end
        local s = { name = name, cdo = ab, cdoV = v, insts = {} }
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst) if valid(inst) then s.insts[#s.insts + 1] = inst end end)
        end
        list[#list + 1] = s
    end)
    return list
end

-- §483 给角色发斩马刀被动的回血事件 GameplayEvent.Ability.ZhanMa.RegenHealth（原版是吸血血珠飞到身上时发的）。
-- 被动收到后按 EventMagnitude 回血：有虚血先补虚血，没有补真血量（12-01 实测：没虚血时 100 → +15、200 → +30，即 ×0.15
-- LightAttackLifeStealToRealHealthMultiplier；有虚血时按数值 1:1 补虚血，01:0x 直接读虚血实测，并重新开始结算计时）。血条自己刷新。
-- 返回 是否发出去了, 错误
-- 【适配】/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary:SendGameplayEventToActor(Actor, Tag, FGameplayEventData)
function LO.regenEvent(actor, magnitude)
    if not valid(actor) or type(magnitude) ~= "number" or magnitude <= 0 then return false, "参数不对" end
    local lib = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
    if not valid(lib) then return false, "找不到 AbilitySystemBlueprintLibrary" end
    local tag = { TagName = FName("GameplayEvent.Ability.ZhanMa.RegenHealth") }
    local ok, err = pcall(function()
        lib:SendGameplayEventToActor(actor, tag, { EventTag = tag, Instigator = actor, Target = actor, EventMagnitude = magnitude })
    end)
    return ok, ok and nil or tostring(err)
end

-- §372 这个世界的充能子系统（UIChargeSubsystem，世界子系统：玩家和替身的充能对象都注册在同一个里，游戏界面的
-- 血条 / buff 栏脚本（playerhpbar.js / ga_player_bufftracker.js）订阅它的注册 / 注销事件）。按 Outer = 角色所在世界挑
-- 【适配】FindAllOf("UIChargeSubsystem")、UObject:GetOuter()、Actor:GetWorld()
function LO.chargeSub(actor)
    local list = FindAllOf("UIChargeSubsystem") or {}
    local okW, w = pcall(function() return actor:GetWorld() end)
    for _, s in ipairs(list) do
        if valid(s) and okW and valid(w) then
            local okO, o = pcall(function() return s:GetOuter() end)
            if okO and sameObj(o, w) then return s end
        end
    end
    if #list == 1 and valid(list[1]) then return list[1] end
    return nil
end

-- §372 子系统里已注册的充能对象：{ { obj, row = TableRow, pct = 0..1, mine = 外层链上有 me（技能实例 → 角色）, chain = 外层短名 }, … }
-- 【适配】UIChargeSubsystem:GetChargeObjects()（TArray）、UIChargeObject:GetTableRow() / GetPercentage()、UObject:GetOuter()、
--        外层是技能实例时再问 GameplayAbility:GetAvatarActorFromActorInfo()
function LO.chargeObjs(sub, me, puppets)
    local okG, arr = pcall(function() return sub:GetChargeObjects() end)
    if not okG then return nil end
    local list = {}
    eachArr(arr, function(_, o)
        -- §484 返回值是 Lua 表时元素是包着的参数（eachArr 的表分支不解包），先 :get() 再判有效：
        -- 以前这里全被当成无效丢掉 → 日志一直"我的 0 个 / 不是我的 0 个"、UICH.vd 读不到（12-01 用 PBZ_AgentCtl :get() 后能读到）
        pcall(function() o = o:get() end)
        if not valid(o) then return end
        local okR, row = pcall(function() return o:GetTableRow() end)
        local okP, pct = pcall(function() return o:GetPercentage() end)
        local mx = rawProp(o, "max")
        local c = { obj = o, row = okR and fnameStr(row) or "?", pct = okP and tonumber(pct) or nil, mine = false,
                    max = type(mx) == "number" and mx or nil }
        local cur, names = o, {}
        for _ = 1, 5 do
            local okO, up = pcall(function() return cur:GetOuter() end)
            if not (okO and valid(up)) then break end
            names[#names + 1] = shortName(full(up)) or "?"
            if sameObj(up, me) then c.mine = true; break end
            if puppets and puppets[pathOf(up)] then c.puppet = true; break end
            local okA, av = pcall(function() return up:GetAvatarActorFromActorInfo() end)
            if okA and valid(av) and sameObj(av, me) then c.mine = true; break end
            if puppets and okA and valid(av) and puppets[pathOf(av)] then c.puppet = true; break end
            cur = up
        end
        c.chain = table.concat(names, "<")
        list[#list + 1] = c
    end)
    return list
end

-- §372 把一个充能对象在子系统上注销再注册：订阅它的界面脚本先收到"注销"（解绑、清条目），再收到"注册"（重新绑值委托）。
-- 返回 注销成没成, 注册成没成
-- 【适配】UIChargeSubsystem:UnregisterChargeObject(obj) / RegisterChargeObject(obj)（exe 反射名，11-17 查）
function LO.chargeReReg(sub, obj)
    local okU = pcall(function() sub:UnregisterChargeObject(obj) end)
    local okR = pcall(function() sub:RegisterChargeObject(obj) end)
    return okU, okR
end

-- 【适配】武器效果的短名（"BaiYing/UpgradeData/GE_X"）→ GE 类路径（"/PBZCombatAsset/…/GE_X.GE_X_C"）
function LO.wgePath(id)
    local name = id:match("([%w_]+)$")
    if id:sub(1, #LO.WGE_SHAQI) == LO.WGE_SHAQI then return LO.WGE_HUN .. id .. "." .. name .. "_C" end    -- §163 影之武装
    return LO.WGE_ROOT .. id .. "." .. name .. "_C"
end

-- §119 角色身上正在放的某个技能的实例（ActiveCount > 0 那一格的 NonReplicated / Replicated 实例）；没有返回 nil
-- 【适配】ASC.ActivatableAbilities.Items[i].{ActiveCount, Ability:GetClass(), NonReplicatedInstances, ReplicatedInstances}
-- anyCount = true：不看 ActiveCount（被动技能的格子 ActiveCount 是 0，§489.3 斩马刀被动用）
function LO.activeInstance(actor, clsName, anyCount, hint)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil end
    local function inspect(spec)
        if not anyCount then
            local n = rawProp(spec, "ActiveCount")
            if not (type(n) == "number" and n > 0) then return nil end
        end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return nil end
        local okC, cls = pcall(function() return ab:GetClass() end)
        if not (okC and (LO.classShort and LO.classShort(cls) or shortName(full(cls))) == clsName) then return nil end
        local found
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst) if not found and valid(inst) then found = inst end end)
            if found then return found end
        end
    end
    -- 只有传入 hint 的被动调用才用下标；空表表示首次查询并记录槽位。
    local count
    if hint then
        if type(items) == "table" then
            count = #items
        else
            local ok, n = pcall(function() return items:GetArrayNum() end)
            if ok then count = n end
        end
        if count and count == hint.count and hint.index ~= nil then
            local ok, spec = pcall(function() return items[hint.index] end)
            local inst = ok and inspect(spec)
            if inst then return inst, hint end
        end
    end
    local found, index
    eachArr(items, function(i, spec)
        if found then return end
        found = inspect(spec)
        if found then index = i end
    end)
    if hint and found and count then return found, { count = count, index = index } end
    return found
end

-- §449 只读：角色身上某个技能（不管在不在放）的实例上几个变量。返回 "名=值 …" 或说明
-- 【适配】ASC.ActivatableAbilities.Items[i].{ActiveCount, Ability:GetClass(), NonReplicatedInstances, ReplicatedInstances}
function LO.instVars(actor, clsName, names)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return "读不到技能列表" end
    local found, act
    eachArr(items, function(_, spec)
        if found then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end
        local okC, cls = pcall(function() return ab:GetClass() end)
        if not (okC and (LO.classShort and LO.classShort(cls) or shortName(full(cls))) == clsName) then return end
        act = rawProp(spec, "ActiveCount")
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst) if not found and valid(inst) then found = inst end end)
        end
        if not found then found = false end
    end)
    if found == nil then return "没有这个技能" end
    if not found then return string.format("技能在（ActiveCount %s），没有实例（每次放才建）", tostring(act)) end
    local t = { "ActiveCount=" .. tostring(act) }
    for _, k in ipairs(names or {}) do
        local ok, v = pcall(function() return found[k] end)
        t[#t + 1] = k .. "=" .. (ok and tostring(v) or "读不到")
    end
    return table.concat(t, " ")
end

-- §479 写技能实例变量（每个角色一个实例，放过一次后一直在）：kv = { 名字 = 值 }，只写现在不等于目标值的。
-- 返回 写成了几个, 说明（"CanRelease true→false"…；没实例 / 读不到也写在说明里）
-- §479 角色身上某个技能的实例（不管在不在放；放过一次后一直在）。返回 实例 / false（技能在、没实例）/ nil（没这个技能 / 读不到）
function LO.anyInstance(actor, clsName)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil end
    local found
    eachArr(items, function(_, spec)
        if found then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end
        local okC, cls = pcall(function() return ab:GetClass() end)
        if not (okC and (LO.classShort and LO.classShort(cls) or shortName(full(cls))) == clsName) then return end
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst) if not found and valid(inst) then found = inst end end)
        end
        if not found then found = false end
    end)
    return found
end
function LO.instSet(actor, clsName, kv)
    local found = LO.anyInstance(actor, clsName)
    if not found then return 0, found == nil and "没有这个技能（或读不到技能列表）" or "没有实例" end
    local n, t = 0, {}
    for k, v in pairs(kv) do
        local ok, cur = pcall(function() return found[k] end)
        if ok and cur ~= v then
            local okW = pcall(function() found[k] = v end)
            local okR, now2 = pcall(function() return found[k] end)
            local done = okW and okR and now2 == v
            if done then n = n + 1 end
            t[#t + 1] = string.format("%s %s→%s%s", k, tostring(cur), tostring(v), done and "" or "（没写进去）")
        elseif not ok then t[#t + 1] = k .. " 读不到" end
    end
    return n, #t > 0 and table.concat(t, " ") or "都已是目标值"
end

-- §119 对象的类（含父类）里名字匹配 pat 的函数和参数名（只反射不调用）。返回 { "TrySummonHuoQiang()", … }
-- 【适配】UObject:GetClass() / UStruct:ForEachFunction / GetSuperStruct + UFunction:ForEachProperty
function LO.funcsLike(obj, pat)
    local list = {}
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    for _ = 1, 3 do
        if not valid(c) then break end
        pcall(function()
            c:ForEachFunction(function(f)
                local n = fnameStr(f:GetFName())
                if n:find(pat) then
                    local ps = {}
                    pcall(function() f:ForEachProperty(function(p) ps[#ps + 1] = fnameStr(p:GetFName()) end) end)
                    list[#list + 1] = n .. "(" .. table.concat(ps, ",") .. ")"
                end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return list
end

-- §119 对象（类含父类）里名字含 pats 里任一段的属性和当前值（只读；数字 / 布尔 / 字符串照写，别的写类型）。返回 "名=值 …"
-- 【适配】UObject:GetClass() / UStruct:ForEachProperty / GetSuperStruct + obj[属性名]
function LO.propsLike(obj, pats)
    local list = {}
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    for _ = 1, 3 do
        if not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local n = fnameStr(p:GetFName())
                local hit = false
                for _, s in ipairs(pats) do if n:find(s, 1, true) then hit = true end end
                if hit and not n:find("CallFunc_", 1, true) and not n:find("K2Node_", 1, true) and not n:find("Temp_", 1, true) then
                    local v = rawProp(obj, n)
                    local t = type(v)
                    list[#list + 1] = n .. "=" .. ((t == "number" or t == "boolean" or t == "string") and tostring(v) or t)
                end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return table.concat(list, " ")
end

-- §119 角色的瞄准组件（子弹的 BP_BulletTargetSelector_LockTarget 经 GetTargetingComponent 问它锁定了谁）
-- 【适配】角色属性 "Targeting Component"（BP_TargetingComponent_C）/ "PBZTargeting"
function LO.targetingComp(actor)
    if not valid(actor) then return nil end
    for _, k in ipairs({ "Targeting Component", "PBZTargeting", "TargetingComponent" }) do
        local c = rawProp(actor, k)
        if valid(c) then return c, k end
    end
    return nil
end

-- §119 诊断：挂在 actor 身上的特效——NiagaraComponent（主人是它）的特效资产名 + 激活没有，外加模型的 OverlayMaterial。
-- 只读；返回 { "NS_xxx(激活)", … }, 叠加材质名
-- 【适配】FindAllOf("NiagaraComponent") + GetOwner / Asset / IsActive；Mesh.OverlayMaterial
function LO.fxOn(actor)
    local list = {}
    for _, c in pairs(FindAllOf("NiagaraComponent") or {}) do
        local okO, o = pcall(function() return c:GetOwner() end)
        if okO and sameObj(o, actor) then
            local a = rawProp(c, "Asset")
            local okA, act = pcall(function() return c:IsActive() end)
            list[#list + 1] = (valid(a) and shortName(full(a)) or "?") .. ((okA and act) and "(激活)" or "")
        end
    end
    table.sort(list)
    local mesh = rawProp(actor, "Mesh")
    local ov = valid(mesh) and rawProp(mesh, "OverlayMaterial")
    return list, valid(ov) and shortName(full(ov)) or "-"
end

-- §119 在角色身上放一个 Niagara 特效（紫冥剑布局闪避的金光；真人那边是技能自己放的，替身的技能早收了）。
-- 先 SpawnSystemAttached 挂在角色模型上（跟着闪避走），不行退回 SpawnSystemAtLocation。返回 是否成功, 用的哪个 / 错误
-- 【适配】LoadAsset NiagaraSystem + Default__NiagaraFunctionLibrary:SpawnSystemAttached / SpawnSystemAtLocation
function LO.spawnFx(actor, path)
    local sys = LO.geClass(path)
    if not sys then return false, "找不到特效 " .. path end
    local lib = StaticFindObject("/Script/Niagara.Default__NiagaraFunctionLibrary")
    if not valid(lib) then return false, "找不到 NiagaraFunctionLibrary" end
    local mesh = rawProp(actor, "Mesh")
    local zero, one = { X = 0.0, Y = 0.0, Z = 0.0 }, { X = 1.0, Y = 1.0, Z = 1.0 }
    local rot0 = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    if valid(mesh) then
        local ok, err = pcall(function()
            lib:SpawnSystemAttached(sys, mesh, FName("None"), zero, rot0, 0, true, true, 0, true)
        end)
        if ok then return true, "SpawnSystemAttached" end
        LO.fxErr = tostring(err)
    end
    local okL, loc = pcall(function() return actor:K2_GetActorLocation() end)
    if not (okL and loc) then return false, "读不到位置；挂上去失败 " .. tostring(LO.fxErr) end
    local okR, rot = pcall(function() return actor:K2_GetActorRotation() end)
    local ok2, err2 = pcall(function()
        lib:SpawnSystemAtLocation(actor, sys, loc, okR and rot or rot0, one, true, true, 0, true)
    end)
    if ok2 then return true, "SpawnSystemAtLocation（挂上去失败 " .. tostring(LO.fxErr):sub(-60) .. "）" end
    return false, "两种都失败：" .. tostring(LO.fxErr):sub(-60) .. " / " .. tostring(err2):sub(-60)
end

-- §119 让瞄准组件锁定 target：SetLockTarget(target)，再问 HasLockTarget()。返回 是否调用成功, 错误, HasLockTarget 的结果
-- 18:41 实测：传角色本身报"Expected a live, compatible … userdata"——参数不是 Actor
-- 【适配】TargetingComponent:SetLockTarget(对象) / HasLockTarget()
function LO.tcSetLock(tc, target)
    local ok, err = pcall(function() tc:SetLockTarget(target) end)
    local okH, has = pcall(function() return tc:HasLockTarget() end)
    return ok, err, okH and has or ("问不了 " .. tostring(has))
end

-- §119 一个 FProperty 的 名字、类型、对象类 / 结构体名、结构体（只反射）
-- 【适配】FProperty:GetFName / GetClass / GetPropertyClass / GetStruct
function LO.propInfo(p)
    local n, t, pc, st = "?", "?", nil, nil
    pcall(function() n = fnameStr(p:GetFName()) end)
    pcall(function() t = fnameStr(p:GetClass():GetFName()) end)
    pcall(function() pc = fnameStr(p:GetPropertyClass():GetFName()) end)
    if t == "StructProperty" then
        pcall(function() st = p:GetStruct(); pc = fnameStr(st:GetFName()) end)
    end
    return n, t, pc, st
end

-- §119 瞄准组件取消锁定
-- 【适配】TargetingComponent:StopLockTarget()
function LO.tcStop(tc)
    return pcall(function() tc:StopLockTarget() end)
end

-- §119 对象的类（含父类）里函数 fname 的参数：{ {n, t, cls, fields = { {n, t, cls}, … } (结构体才有)}, … }；没找到返回 nil
-- 【适配】UStruct:ForEachFunction / GetSuperStruct + UFunction:ForEachProperty + 结构体 UScriptStruct:ForEachProperty
function LO.paramList(obj, fname)
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    local res = nil
    for _ = 1, 4 do
        if res or not valid(c) then break end
        pcall(function()
            c:ForEachFunction(function(f)
                if res or fnameStr(f:GetFName()) ~= fname then return end
                res = {}
                pcall(function()
                    f:ForEachProperty(function(p)
                        local n, t, pc, st = LO.propInfo(p)
                        local e = { n = n, t = t, cls = pc }
                        if st then
                            e.fields = {}
                            pcall(function()
                                st:ForEachProperty(function(q)
                                    local qn, qt, qc = LO.propInfo(q)
                                    e.fields[#e.fields + 1] = { n = qn, t = qt, cls = qc }
                                end)
                            end)
                        end
                        res[#res + 1] = e
                    end)
                end)
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return res
end

-- §119 paramList 的文字版（日志用）
-- 【适配】同 paramList（只反射）
function LO.paramTypes(obj, fname)
    local l = LO.paramList(obj, fname)
    if not l then return "（没找到）" end
    local ps = {}
    for _, e in ipairs(l) do
        local s = e.n .. ":" .. e.t .. (e.cls and ("<" .. e.cls .. ">") or "")
        if e.fields then
            local fs = {}
            for _, f in ipairs(e.fields) do fs[#fs + 1] = f.n .. ":" .. f.t .. (f.cls and ("<" .. f.cls .. ">") or "") end
            s = s .. "{" .. table.concat(fs, ", ") .. "}"
        end
        ps[#ps + 1] = s
    end
    return table.concat(ps, ", ")
end

-- §119 角色身上可能被别人锁定的目标对象（给 SetLockTarget 试）：LockViewTarget 等组件属性 + 名字带 Target 的组件
-- 【适配】角色属性 LockViewTarget / "Target Component" / TargetComponent + Actor:K2_GetComponentsByClass(ActorComponent)
function LO.lockCandidates(actor)
    local list, seen = {}, {}
    local function add(name, o)
        if valid(o) and not seen[pathOf(o)] then seen[pathOf(o)] = true; list[#list + 1] = { name = name, obj = o } end
    end
    for _, k in ipairs({ "LockViewTarget", "Target Component", "TargetComponent", "LockOnTarget", "TargetableComponent" }) do
        add(k, rawProp(actor, k))
    end
    local cls = StaticFindObject("/Script/Engine.ActorComponent")
    local ok, comps = pcall(function() return actor:K2_GetComponentsByClass(cls) end)
    if ok and comps then
        eachArr(comps, function(_, c)
            local n = shortName(full(c)) or ""
            local cn = (full(c):match("^(%S+)") or "")
            if (n .. cn):find("Target") or (n .. cn):find("Lock") then add(cn .. " " .. n, c) end
        end)
    end
    return list
end

-- §139.4 调对象上一个带参数的蓝图函数（R2 松手事件 OnRelease_<guid>(TimeHeld)）。返回 是否调用成功, 错误
-- 【适配】obj:<函数名>(参数…)
function LO.callArgs(obj, fname, ...)
    if not valid(obj) then return false, "对象无效" end
    local args = { ... }
    return pcall(function() obj[fname](obj, table.unpack(args)) end)
end

-- §119 调对象上一个不带参数的蓝图函数。返回 是否调用成功, 错误
-- 【适配】obj:<函数名>()
function LO.callNoArg(obj, fname)
    if not valid(obj) then return false, "对象无效" end
    return pcall(function() obj[fname](obj) end)
end

-- §192 某个角色身上挂着的子弹 actor（紫冥剑肩上的飞剑 BP_Hun_ZIMingJian_FlyingSword_Aim_C 等）：
-- 按子弹的 BulletOwnerAvatar（没有再看 GetOwner）认主人。返回 { { actor = 子弹, fired = 布尔 或 nil }, … }
-- 【适配】FindAllOf(类名) / 子弹属性 BulletOwnerAvatar、Fired? / AActor:GetOwner()
function LO.bulletsOf(owner, clsName, firedKey)
    local list = {}
    if not valid(owner) then return list end
    local okA, all = pcall(function() return FindAllOf(clsName) end)
    for _, b in ipairs(okA and all or {}) do
        if valid(b) then
            local o = rawProp(b, "BulletOwnerAvatar")
            if not valid(o) then
                local okO, oo = pcall(function() return b:GetOwner() end)
                o = okO and oo or nil
            end
            if sameObj(o, owner) then
                local fired = nil         -- 不能写成 type(f) == "boolean" and f or nil：f = false 时会变成 nil
                if firedKey then
                    local f = rawProp(b, firedKey)
                    if type(f) == "boolean" then fired = f end
                end
                list[#list + 1] = { actor = b, fired = fired }
            end
        end
    end
    return list
end

-- 替身自己的 UI 逻辑组件（按 Owner 找）
-- 【适配】FindAllOf("BP_UIGameplayLogicComponent_C") 按 GetOwner 找（v0.17.6 debuff 图标排查，§36）
function LO.uiCompOf(actor)
    for _, c in ipairs(FindAllOf("BP_UIGameplayLogicComponent_C") or {}) do
        local ok, owner = pcall(function() return c:GetOwner() end)
        if ok and sameObj(owner, actor) then return c end
    end
    return nil
end

-- 玩家 HUD 在每个世界里共用。只处理本 Mod 创建的替身，包括藏起待复用的角色。
-- 替身是玩家同类角色，身上的 GA_Player_BuffTracker 和充能对象会顶掉玩家自己 Buff 栏 / 血条的绑定（§372）：
-- 清掉替身的 Buff 追踪技能、把替身的充能对象从子系统注销，再把我的重新注册。
-- 12-06：以前每 0.25 秒对每个替身做一遍（遍历替身全部技能 + 遍历子系统全部充能对象、逐个爬外层链），
-- 替身收起 / 藏进池子后条目还在 → 一直跑到换世界：12-05 17:24–18:06 每秒 4 帧 50–90 ms、1% low 30 → 10–14。
-- 而这些东西只在替身生成 / 换武器 / 给技能 / 挂效果时才会出现 → 改成那些时候标脏（LO.buffDirty），
-- 标脏后按 BUFF_PASSES 再查几遍（技能 / 充能对象可能晚几帧才挂上），之后不再碰。
-- 少遍历 GetChargeObjects 也少碰它里面可能已释放的对象（§489.1 那里读野指针崩过）。
LO.buffPuppets = {}
LO.BUFF_PASSES = { 0, 0.5, 2.0 }       -- 标脏后多少秒各查一遍
LO.buffStats = { passes = 0, ms = 0 }

-- 标脏：actor = 那个替身（不在名单里就什么都不做）；不给 = 所有替身
function LO.buffDirty(actor)
    if not next(LO.buffPuppets) then return end
    local t = now()
    local function mark(e)
        e.from, e.pass = t, 1
        if not LO.buffNext or t < LO.buffNext then LO.buffNext = t end
    end
    if actor == nil then
        for _, e in pairs(LO.buffPuppets) do mark(e) end
        return
    end
    local key = pathOf(actor)
    local e = key and LO.buffPuppets[key]
    if e then mark(e) end
end

-- 清一个替身：Buff 追踪技能 + 界面逻辑组件。返回 是否要重绑我的
local function buffCleanPuppet(entry, pup, playerAsc, world)
    local rebind = false
    if not entry.uiDisabled then
        local ui = LO.uiCompOf(pup)
        if valid(ui) then
            local stopped = pcall(function() ui:Deactivate() end)
            local tickOff = pcall(function() ui:SetComponentTickEnabled(false) end)
            entry.uiDisabled = stopped and tickOff
        end
    end
    local asc = ascOf(pup)
    local items = valid(asc) and not sameObj(asc, playerAsc)
        and rawProp(rawProp(asc, "ActivatableAbilities"), "Items") or nil
    local handles = {}
    eachArr(items, function(_, spec)
        local ability = rawProp(spec, "Ability")
        local ok, cls = false, nil
        if valid(ability) then ok, cls = pcall(function() return ability:GetClass() end) end
        if ok and (LO.classShort and LO.classShort(cls) or shortName(full(cls))) == "GA_Player_BuffTracker_C" then
            local handle = rawProp(rawProp(spec, "Handle"), "Handle")
            if type(handle) == "number" then handles[#handles + 1] = handle end
        end
    end)
    for _, handle in ipairs(handles) do
        if LO.clearAbility(asc, handle) then rebind = true end
    end
    return rebind
end

function LO.buffHudStep(me, tn)
    if not LO.buffNext or tn < LO.buffNext then return end      -- 平时这一行就返回
    local t0 = os.clock()
    LO.buffNext = nil
    local world = me:GetWorld()
    if not valid(world) then return end
    local playerAsc = ascOf(me)
    local ran, rebind = false, false
    for key, entry in pairs(LO.buffPuppets) do
        if entry.pass then
            local due = entry.from + (LO.BUFF_PASSES[entry.pass] or 0)
            if tn >= due then
                local pup = entry.actor
                if not valid(pup) or not sameObj(pup:GetWorld(), world) or sameObj(pup, me) then
                    LO.buffPuppets[key] = nil
                else
                    ran = true
                    if buffCleanPuppet(entry, pup, playerAsc, world) then rebind = true end
                    entry.pass = entry.pass + 1
                    if not LO.BUFF_PASSES[entry.pass] then entry.pass = nil end
                end
            end
            if entry.pass then
                local nx = entry.from + LO.BUFF_PASSES[entry.pass]
                if not LO.buffNext or nx < LO.buffNext then LO.buffNext = nx end
            end
        end
    end
    if not ran then return end
    local sub = LO.chargeSub(me)
    local charges = valid(sub) and LO.chargeObjs(sub, me, LO.buffPuppets) or nil
    if charges then
        -- 先清替身的 HUD 条目，再恢复自己条目的绑定。双方可能使用同一张 Buff 表的同一行。
        for _, charge in ipairs(charges) do
            if charge.puppet and pcall(function() sub:UnregisterChargeObject(charge.obj) end) then rebind = true end
        end
        if rebind or sameObj(LO.buffHudRebind, world) then
            LO.buffHudRebind = nil
            for _, charge in ipairs(charges) do
                if charge.mine and valid(charge.obj) then LO.chargeReReg(sub, charge.obj) end
            end
        end
    elseif rebind then
        LO.buffHudRebind = world        -- 这次拿不到子系统：下次查的时候补重绑
    end
    local st = LO.buffStats
    st.passes, st.ms = st.passes + 1, st.ms + (os.clock() - t0) * 1000
    if st.passes <= 5 or st.passes % 50 == 0 then
        out("替身 Buff 栏清理：第 %d 遍，这遍 %.1f ms（累计 %.0f ms）", st.passes, (os.clock() - t0) * 1000, st.ms)
    end
end

-- §247 红光 / 蓝光出招提示放大（用户 11-11："左右，上下都放大到原来的3倍"）。
-- 提示特效 NS_AttackAlertHun_Red_001 / _Blue_001 不是 C++ 生成的：技能里的蓝图动作 GAAction_WeaponParticle（SGameCombatSystem
-- 插件内容，GAAction_WeaponParticleFrame 是它的子类）调 SpawnSystemAttached 生成，生成的组件放进动作的 "Niagara Comps" 数组
-- （_tools/gasgraph 读 GA_Hun_Tang_C / GAAction_WeaponParticle 名字表得出）。做法：在这个蓝图的生成函数上挂钩子（事件，不轮询），
-- 回调里看 "Niagara Comps"，特效名带 AttackAlertHun_Red / _Blue 的组件 RelativeScale3D ×倍数（三个轴一起，"左右、上下"都 ×3）。
-- 同一个组件只放大一次：记住放大后的值，现在就是这个值 = 已放大；池化组件重新生成时缩放被游戏重设，和记的不一样 → 再放大。
-- 钩子挂上就不撤（UE4SS 撤钩子会崩）；关掉只把 AL.on 置 false。回调不读蓝图函数参数（v0.12.3 读参数崩过），只读 ctx 自己。
-- 【适配】蓝图类 GAAction_WeaponParticle_C 的函数（钩子）+ 变量 "Niagara Comps" / NiagaraEffect + NiagaraComponent:GetAsset /
--   RelativeScale3D / SetRelativeScale3D
E.ALERT = { CLS = "/SGameCombatSystem/Weapon/Action/GAAction_WeaponParticle.GAAction_WeaponParticle_C",
    FNS = { "Spawn Particles", "Play Particle", "Received_ActionBegin" },
    PAT = { "NS_AttackAlertHun_Red", "NS_AttackAlertHun_Blue" },
    mult = 3.0, on = true, hooked = false, done = {}, nDone = 0, calls = 0, seen = 0, scaled = 0, err = nil }
-- 【适配】NiagaraComponent:GetAsset → 特效资产名，带 NS_AttackAlertHun_Red / _Blue 的是出招提示：返回名字，别的返回 nil
local function alertName(c)
    if c == nil or dead(c) then return nil end
    local okA, a = pcall(function() return c:GetAsset() end)
    if not okA or a == nil or dead(a) then return nil end
    local okN, n = pcall(function() return a:GetFName():ToString() end)
    if not okN or type(n) ~= "string" then return nil end
    for _, p in ipairs(E.ALERT.PAT) do if n:find(p, 1, true) then return n end end
    return nil
end
-- 【适配】NiagaraComponent.RelativeScale3D / SetRelativeScale3D / GetAddress：出招提示组件三个轴 ×E.ALERT.mult，同一个组件只放大一次
-- 【适配】GetAttachParent():GetOwner() identifies the actor owning a red Niagara alert.
-- No UObject references are retained; post-spawn events also recognize pooled reuse.
E.TRAIN_RED = { seq = 0, actors = {}, comps = {}, count = 0, actorCount = 0 }
-- 【适配】Niagara GetAttachParent/GetOwner, validated actor path and finite scalar cache only.
local function trainingRedObserve(c, key, name, x, y, z, fresh)
    if not name:find("NS_AttackAlertHun_Red", 1, true) then return end
    local tr = E.TRAIN_RED
    local old = tr.comps[key]
    if not fresh and old and old[1] == x and old[2] == y and old[3] == z then return end
    local ok, actor = pcall(function() return c:GetAttachParent():GetOwner() end)
    if not ok or not valid(actor) then return end
    local actorKey = pathOf(actor)
    if tr.count >= 400 or tr.actorCount >= 400 then tr.comps, tr.actors, tr.count, tr.actorCount = {}, {}, 0, 0 end
    if not tr.comps[key] then tr.count = tr.count + 1 end
    if not tr.actors[actorKey] then tr.actorCount = tr.actorCount + 1 end
    tr.comps[key] = { x, y, z }
    tr.seq = tr.seq + 1
    tr.actors[actorKey] = tr.seq
end
-- 【适配】Read the bounded red-alert epoch cache by validated actor path.
function E.trainingRedEpoch(actor)
    if not valid(actor) then return 0 end
    return E.TRAIN_RED.actors[pathOf(actor)] or 0
end
-- §506 替身的红 / 蓝光再叠一份怪物版（用户 12-08：×3 放大游戏里看不出变化——特效贴图大小不跟组件缩放走）。
-- 怪物版 NS_AttackAlert_Red_001 / _Blue_001 自带音效（特效里的音频发射器：Wwise SFX_Combat_VFX_Monster_YuDi_Red / _Blue），
-- 播特效就有声音。只给替身（挂在玩家角色类、控制器不是玩家控制器）叠，自己出招不叠；原来的玩家版留着不动。
-- 开关：net/alert_mon_off.txt（main.lua ALS.ensure 读）。函数放表里，不加最外层 local。
E.ALERT.MON = { on = true, n = 0, err = nil, sys = {},
    MAP = { { "NS_AttackAlertHun_Red", "/PBZVFXPack/VFX/BattleFX/Common/NS_AttackAlert_Red_001.NS_AttackAlert_Red_001" },
            { "NS_AttackAlertHun_Blue", "/PBZVFXPack/VFX/BattleFX/Common/NS_AttackAlert_Blue_001.NS_AttackAlert_Blue_001" } } }
-- 【适配】StaticFindObject / LoadAsset 怪物红蓝光 NiagaraSystem（挂钩子 / 替身生成时预载，出招那帧只用已加载的，不同步读盘）
function E.alertMonLoad()
    local M = E.ALERT.MON
    for _, row in ipairs(M.MAP) do
        local path = row[2]
        if not valid(M.sys[path]) then
            local s = StaticFindObject(path)
            if not valid(s) and type(LoadAsset) == "function" then pcall(LoadAsset, path); s = StaticFindObject(path) end
            M.sys[path] = valid(s) and s or nil
            out("§506 怪物红蓝光 %s：%s", path:match("([^.]+)$"), valid(s) and "已加载" or "没找到")
        end
    end
end
-- 【适配】NiagaraComponent:GetAttachParent():GetOwner() + Owner.Controller 类名：挂在 AI 控制的玩家角色（替身）上才算，返回父组件
function E.ALERT.MON.onPuppet(c)
    local okP, parent = pcall(function() return c:GetAttachParent() end)
    if not okP or not valid(parent) then return nil end
    local okO, actor = pcall(function() return parent:GetOwner() end)
    if not okO or not valid(actor) then return nil end
    local cls = ""
    pcall(function() cls = actor:GetClass():GetFName():ToString() end)
    if not cls:find("Hun", 1, true) then return nil end            -- 只认玩家角色类（BP_Renewal_Hun_C），怪物不管
    local ctrl = rawProp(actor, "Controller")
    if not valid(ctrl) then return nil end
    local cn = ""
    pcall(function() cn = ctrl:GetClass():GetFName():ToString() end)
    if cn:find("PlayerController", 1, true) then return nil end    -- 我自己
    return parent
end
-- 【适配】Default__NiagaraFunctionLibrary:SpawnSystemAttached（同父组件 / 插槽 / 相对位置旋转，KeepRelativeOffset，自动销毁）
function E.ALERT.MON.copy(c, name, parent)
    local M = E.ALERT.MON
    local path
    for _, row in ipairs(M.MAP) do if name:find(row[1], 1, true) then path = row[2] end end
    local sys = path and M.sys[path]
    if not valid(sys) then return end
    local lib = StaticFindObject("/Script/Niagara.Default__NiagaraFunctionLibrary")
    if not valid(lib) then return end
    local okS, sock = pcall(function() return c:GetAttachSocketName() end)
    local loc, rot = { X = 0.0, Y = 0.0, Z = 0.0 }, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    pcall(function() local r = c.RelativeLocation; loc = { X = r.X, Y = r.Y, Z = r.Z } end)
    pcall(function() local r = c.RelativeRotation; rot = { Pitch = r.Pitch, Yaw = r.Yaw, Roll = r.Roll } end)
    local ok, r = pcall(function()
        return lib:SpawnSystemAttached(sys, parent, okS and sock or FName("None"), loc, rot, 0, true, true, 0, true)
    end)
    if ok and valid(r) then
        M.n = M.n + 1
        if M.n <= 5 or M.n % 50 == 0 then out("§506 替身%s：叠了一份怪物版（第 %d 次）", name:find("Red", 1, true) and "红光" or "蓝光", M.n) end
    elseif not M.err then
        M.err = tostring(r); out("!! §506 叠怪物红蓝光失败（%s）：%s", name, M.err)
    end
end
-- 【适配】Niagara RelativeScale3D/SetRelativeScale3D/GetAddress; observe before scale deduplication.
local function alertScaleComp(c, observe, fresh)
    local AL = E.ALERT
    local name = alertName(c)
    if not name then return end
    AL.seen = AL.seen + 1
    local x, y, z
    pcall(function() local s = c.RelativeScale3D; x, y, z = s.X, s.Y, s.Z end)
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return end
    local okK, key = pcall(function() return c:GetAddress() end)
    if not okK or key == nil then key = tostring(c) end
    local t = AL.done[key]
    if observe then trainingRedObserve(c, key, name, x, y, z, fresh) end
    if not AL.on and not AL.MON.on then return end
    if t and math.abs(t[1] - x) < 1e-3 and math.abs(t[2] - y) < 1e-3 and math.abs(t[3] - z) < 1e-3 then return end
    -- 这个组件是新生成的（或池化重设过）：替身身上的叠一份怪物版，每次生成只叠一次
    if AL.MON.on then
        local parent = AL.MON.onPuppet(c)
        if parent then pcall(AL.MON.copy, c, name, parent) end
    end
    if not AL.on then
        if AL.nDone >= 400 then AL.done, AL.nDone = {}, 0 end
        if not t then AL.nDone = AL.nDone + 1 end
        AL.done[key] = { x, y, z }          -- 不放大时也记下，同一次生成不重复叠
        return
    end
    local m = AL.mult
    local nx, ny, nz = x * m, y * m, z * m
    local ok, e = pcall(function() c:SetRelativeScale3D({ X = nx, Y = ny, Z = nz }) end)
    if not ok then
        if not AL.err then AL.err = tostring(e); out("!! §247 出招提示放大失败（%s）：%s", name, AL.err) end
        return
    end
    if AL.nDone >= 400 then AL.done, AL.nDone = {}, 0 end   -- 只防表无限长；清了顶多同一个组件再判一次（值对得上就跳过）
    if not t then AL.nDone = AL.nDone + 1 end
    AL.done[key] = { nx, ny, nz }
    AL.scaled = AL.scaled + 1
    if AL.scaled <= 5 or AL.scaled % 50 == 0 then
        out("§247 出招提示放大（第 %d 次）%s：%.2f/%.2f/%.2f → %.2f/%.2f/%.2f", AL.scaled, name, x, y, z, nx, ny, nz)
    end
end
-- 【适配】GAAction_WeaponParticle_C 生成函数的钩子回调：只读 ctx 自己的 "Niagara Comps" / NiagaraEffect（不读蓝图参数）
local function alertHookCb(hctx, observe, fresh)
    local AL = E.ALERT
    AL.calls = AL.calls + 1
    pcall(function()
        local self = hctx:get()
        if self == nil or dead(self) then return end
        local seen = {}
        local function visit(c)
            if c == nil then return end
            local ok, key = pcall(function() return c:GetAddress() end)
            key = ok and key or tostring(c)
            if seen[key] then return end
            seen[key] = true
            alertScaleComp(c, observe, fresh)
        end
        eachArr(rawProp(self, "Niagara Comps"), function(_, c) visit(c) end)
        visit(rawProp(self, "NiagaraEffect"))
    end)
    return nil
end
-- 挂钩子（只挂一次；蓝图类还没加载就返回 false，下次事件再试）。返回 是否挂上, 说明
-- 【适配】RegisterHook 挂到 GAAction_WeaponParticle_C 的 E.ALERT.FNS 上（StaticFindObject 找类）
function E.alertScaleHook()
    local AL = E.ALERT
    if AL.hooked then return true, "已挂" end
    if type(RegisterHook) ~= "function" then return false, "没有 RegisterHook" end
    local cls = StaticFindObject(AL.CLS)
    if cls == nil or dead(cls) or not valid(cls) then return false, "蓝图类还没加载" end
    local have, all = {}, {}
    pcall(function()
        cls:ForEachFunction(function(f)
            local n = "?"
            pcall(function() n = f:GetFName():ToString() end)
            have[n] = true
            all[#all + 1] = n
        end)
    end)
    out("§247 GAAction_WeaponParticle 的函数 %d 个：%s", #all, table.concat(all, " / "))
    local got = {}
    for _, fn in ipairs(AL.FNS) do
        if have[fn] then
            -- pre / post 都跑同一个回调：不管 UE4SS 哪个先调，生成后那次都能看到新组件；已放大的会跳过
            local fresh = fn ~= "Received_ActionBegin"
            local ok, e = pcall(function()
                RegisterHook(AL.CLS .. ":" .. fn,
                    function(hctx) return alertHookCb(hctx, false, false) end,
                    function(hctx) return alertHookCb(hctx, true, fresh) end)
            end)
            got[#got + 1] = fn .. (ok and " 成功" or (" 失败 " .. tostring(e)))
            if ok then AL.hooked = true end
        end
    end
    local info = #got > 0 and table.concat(got, "，") or "一个函数都没找到"
    out("§247 出招提示放大 ×%.1f · 挂钩子：%s", AL.mult, info)
    return AL.hooked, info
end

-- §139.1 替身的激光柱：真人的激光 = 弓上射出的一道持续光柱（SpawnLoopLaserNS 生成、挂在弓上）+ 两只眼睛按节奏打。
-- 替身走"早松开了"那条路，只有眼睛、没有光柱。让它的激光技能自己调 SpawnLoopLaserNS，返回这次新生成的 Niagara 组件
-- 【适配】技能实例:SpawnLoopLaserNS() + 技能变量 "Niagara Comps"（数组）/ LaserNS
-- §139.4 照技能生成的那份光柱，自己再生成一份一样的（同特效、同父组件 / 插槽 / 偏移）。返回 组件 或 nil, 错误
-- 【适配】NiagaraComponent:GetAsset / GetAttachParent / GetAttachSocketName / RelativeLocation + Default__NiagaraFunctionLibrary:SpawnSystemAttached
local function ownBeamCopy(c, inst)
    local lib = StaticFindObject("/Script/Niagara.Default__NiagaraFunctionLibrary")
    if not valid(lib) then return nil, "找不到 NiagaraFunctionLibrary" end
    local okA, sys = pcall(function() return c:GetAsset() end)
    if not (okA and valid(sys)) then sys = rawProp(inst, "LazerNSSystem") end
    local okP, parent = pcall(function() return c:GetAttachParent() end)
    local okS, sock = pcall(function() return c:GetAttachSocketName() end)
    if not (valid(sys) and okP and valid(parent)) then return nil, "读不到特效 / 父组件" end
    local loc = { X = 0.0, Y = 0.0, Z = 0.0 }
    pcall(function() local r = c.RelativeLocation; loc = { X = r.X, Y = r.Y, Z = r.Z } end)
    local ok, r = pcall(function()
        return lib:SpawnSystemAttached(sys, parent, okS and sock or FName("None"), loc, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, 0, false, true, 0, true)
    end)
    if ok and valid(r) then return r end
    return nil, tostring(r)
end

-- §139.1 替身的激光柱（说明见上）：让技能调 SpawnLoopLaserNS 生成一份，换成自己生成的（§139.4）。返回 组件列表, 说明
-- 【适配】技能实例:SpawnLoopLaserNS() + 技能变量 "Niagara Comps"（数组）/ LaserNS
function E.laserBeamSpawn(inst)
    local function collect()
        local list = {}
        local function add(c)
            if not valid(c) then return end
            for _, o in ipairs(list) do if sameObj(o, c) then return end end
            list[#list + 1] = c
        end
        eachArr(rawProp(inst, "Niagara Comps"), function(_, c) add(c) end)
        add(rawProp(inst, "LaserNS"))
        return list
    end
    local before = collect()
    local ok, err = LO.callNoArg(inst, "SpawnLoopLaserNS")
    if not ok then return nil, tostring(err) end
    local after, new = collect(), {}
    for _, c in ipairs(after) do
        local old = false
        for _, b in ipairs(before) do if sameObj(b, c) then old = true end end
        if not old then new[#new + 1] = c end
    end
    if #new == 0 then new = after end          -- 技能复用了原来的组件
    -- §139.4 技能的那份挂在技能变量上：技能每帧按替身的锁定目标 / AI 朝向转它（光柱一直对着你），一段照完还会把它关掉
    -- （光柱一段一段断开）。换成自己生成的一份，技能的那份收掉；自己生成不了就还用技能的
    local own, err = {}, nil
    for _, c in ipairs(new) do
        local o, e = ownBeamCopy(c, inst)
        if o then
            own[#own + 1] = o
            pcall(function() c:Deactivate() end)
            pcall(function() c:K2_DestroyComponent(c) end)
        else own[#own + 1] = c; err = e end
    end
    return own, string.format("原有 %d 个，自己生成 %d/%d%s", #before, err and 0 or #own, #new, err and ("：" .. err:sub(-80)) or "")
end

-- 组件（光柱）朝向 to 点（同技能自己的 UpdateLaserRotation：FindLookAtRotation → SetWorldRotation）。返回 转了几个
-- 【适配】SceneComponent:K2_GetComponentLocation / K2_SetWorldRotation
function E.aimComps(comps, to)
    local n = 0
    if not to then return 0 end
    for _, c in ipairs(comps or {}) do
        local okL, a = pcall(function() return c:K2_GetComponentLocation() end)
        if valid(c) and okL and a then
            local dx, dy, dz = to.X - a.X, to.Y - a.Y, to.Z - a.Z
            local rot = { Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))), Yaw = math.deg(math.atan(dy, dx)), Roll = 0.0 }
            if pcall(function() c:K2_SetWorldRotation(rot, false, {}, false) end) then n = n + 1 end
        end
    end
    return n
end

-- 收掉组件（光柱）。返回 收了几个
-- 【适配】NiagaraComponent:Deactivate + ActorComponent:K2_DestroyComponent
function E.destroyComps(comps)
    local n = 0
    for _, c in ipairs(comps or {}) do
        if valid(c) then
            pcall(function() c:Deactivate() end)
            if pcall(function() c:K2_DestroyComponent(c) end) then n = n + 1 end
        end
    end
    return n
end

-- §139.3 组件（光柱）直接转到 rot（对方发来的镜头朝向；真人的光柱就是镜头朝向）。返回 转了几个
-- 【适配】SceneComponent:K2_SetWorldRotation
function E.rotateComps(comps, rot)
    local n = 0
    for _, c in ipairs(comps or {}) do
        if valid(c) and pcall(function() c:K2_SetWorldRotation({ Pitch = rot.Pitch, Yaw = rot.Yaw, Roll = 0.0 }, false, {}, false) end) then n = n + 1 end
    end
    return n
end

-- §139.4 组件 / 角色的世界朝向，记日志用。返回 "(P.. Y..)" 或 "?"
-- 【适配】SceneComponent:K2_GetComponentRotation / Actor:K2_GetActorRotation
function E.compRotStr(o)
    if not valid(o) then return "?" end
    local ok, r = pcall(function() return o:K2_GetComponentRotation() end)
    if not (ok and r) then ok, r = pcall(function() return o:K2_GetActorRotation() end) end
    return ok and r and string.format("(P%.0f Y%.0f)", r.Pitch, r.Yaw) or "?"
end

-- §139.7 光柱的伤害：真人按住激光时技能用子弹数据 BD_GA_DuYanBow_Laser_Emitter 的 CreateBullet(SpawnTransform, WorldContextObject)
-- 生成发射器 BP_PBZ_ProjectileEmitter_C（10:22 / 10:32 探针），替身从来不生成 → 替身光柱没伤害。这里照样让替身技能的子弹数据生成一个：
-- 位置 = 光柱的位置，朝向 = rot，世界上下文 = 替身；再 Initialize + Start（§139.7 下面）。返回 发射器 或 nil, 说明
-- 朝向（度）→ 四元数，CreateBullet 的 Transform 要用
-- 【适配】同 FRotator::Quaternion 的公式（纯计算）
local function rotQuat(r)
    local p, y, ro = math.rad(r.Pitch or 0) / 2, math.rad(r.Yaw or 0) / 2, math.rad(r.Roll or 0) / 2
    local SP, CP, SY, CY, SR, CR = math.sin(p), math.cos(p), math.sin(y), math.cos(y), math.sin(ro), math.cos(ro)
    return { X = CR * SP * SY - SR * CP * CY, Y = -CR * SP * CY - SR * CP * SY,
             Z = CR * CP * SY - SR * SP * CY, W = CR * CP * CY + SR * SP * SY }
end

-- 场上所有光柱发射器
-- 【适配】FindAllOf("BP_PBZ_ProjectileEmitter_C")
local function emitterList()
    local ok, l = pcall(function() return FindAllOf("BP_PBZ_ProjectileEmitter_C") end)
    return ok and l or {}
end

-- §441 角色带着的另一个骨骼网格（泥头车的车：骨架 HorseCart_Skeleton）。先找角色自己的组件，找不到再在场上
-- 所有骨骼网格里挑名字 / 网格资产带 key、离角色最近（8 米内）的。返回 组件, 说明
-- 【适配】Actor:K2_GetComponentsByClass(SkeletalMeshComponent) / FindAllOf("SkeletalMeshComponent") /
--         组件.SkeletalMeshAsset（旧名 SkeletalMesh）/ K2_GetComponentLocation
function E.vehicleMesh(actor, key)
    if not valid(actor) then return nil, "角色无效" end
    local own = rawProp(actor, "Mesh")
    local function hit(c)
        if not valid(c) or sameObj(c, own) then return false end
        local s = full(c)
        local m = rawProp(c, "SkeletalMeshAsset") or rawProp(c, "SkeletalMesh")
        if valid(m) then s = s .. " " .. full(m) end
        return s:find(key, 1, true) ~= nil
    end
    local cls = StaticFindObject("/Script/Engine.SkeletalMeshComponent")
    local ok, comps = pcall(function() return actor:K2_GetComponentsByClass(cls) end)
    local found
    if ok and comps then eachArr(comps, function(_, c) if not found and hit(c) then found = c end end) end
    if found then return found, "角色自己的组件 " .. (shortName(full(found)) or "?") end
    local okL, al = pcall(function() return actor:K2_GetActorLocation() end)
    if not okL or not al then return nil, "读不到角色位置" end
    local okA, all = pcall(function() return FindAllOf("SkeletalMeshComponent") end)
    local best, bd2, n = nil, 800 * 800, 0
    if okA and all then
        for _, c in pairs(all) do
            if hit(c) then
                n = n + 1
                local okP, p = pcall(function() return c:K2_GetComponentLocation() end)
                if okP and p then
                    local d2 = (p.X - al.X) ^ 2 + (p.Y - al.Y) ^ 2
                    if d2 < bd2 then best, bd2 = c, d2 end
                end
            end
        end
    end
    if best then
        local okO, outer = pcall(function() return best:GetOuter() end)
        if not okO then outer = nil end
        return best, string.format("场上第 %d 个里最近的 %s（%.0f 厘米，属于 %s）", n, shortName(full(best)) or "?",
            math.sqrt(bd2), valid(outer) and (shortName(full(outer)) or "?") or "?")
    end
    return nil, string.format("场上带 %s 的骨骼网格 %d 个，8 米内没有", key, n)
end

-- §441 在指定骨骼网格组件上播动作（组件的 AnimInstance:Montage_Play）。返回 时长 或 nil, 说明
function E.playOnMesh(comp, asset)
    if not valid(comp) or not valid(asset) then return nil, "组件或动作无效" end
    local okA, an = pcall(function() return comp:GetAnimInstance() end)
    if not okA or not valid(an) then return nil, "组件没有 AnimInstance" end
    local ok2, r2 = pcall(function() return an:Montage_Play(asset, 1.0, 0, 0.0, true) end)
    if ok2 and type(r2) == "number" and r2 > 0 then return r2, "Montage_Play 成功" end
    return nil, "Montage_Play " .. (ok2 and ("返回 " .. tostring(r2)) or ("出错 " .. tostring(r2):sub(-80)))
end

return rotQuat, emitterList
end
