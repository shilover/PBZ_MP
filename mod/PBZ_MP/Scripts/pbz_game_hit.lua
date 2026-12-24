-- pbz_game_hit.lua —— 从 pbz_game.lua 原样搬出来的一段：伤害出手者 / 地图名 / 动画 / 锁定 / 状态组件 / 技能列表（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local UEHelpers, ctx, out, NET, LO, E, abilitiesOf, full = P__.UEHelpers, P__.ctx, P__.out, P__.NET, P__.LO, P__.E, P__.abilitiesOf, P__.full
local pathOf, valid, rawProp, shortName, short, sameObj, fnameStr, eachArr = P__.pathOf, P__.valid, P__.rawProp, P__.shortName, P__.short, P__.sameObj, P__.fnameStr, P__.eachArr
local puppet, attrOf, ascOf, anyToStr, rotQuat, emitterList = P__.puppet, P__.attrOf, P__.ascOf, P__.anyToStr, P__.rotQuat, P__.emitterList
-- §139.7 10:56 探针：子弹接口 BulletInterface 有 Initialize(Parent, OwnerAvatar, SourceAbility, Data, bDebug) / Start()。
-- CreateBullet 只造出来（所有者空、状态 0），要再 Initialize(nil, 替身, 替身激光技能, 子弹数据, false) + Start()。返回 说明
-- 【适配】发射器:Initialize(…) / Start()（BulletInterface）
local function bulletInitStart(e, pup, inst, bd)
    local okI, errI = pcall(function() e:Initialize(nil, pup, inst, bd, false) end)
    local okS, errS = pcall(function() e:Start() end)
    return string.format("Initialize %s，Start %s", okI and "成功" or ("失败 " .. tostring(errI):sub(-80)),
        okS and "成功" or ("失败 " .. tostring(errS):sub(-80)))
end

-- 生成（说明见上）
-- 【适配】技能实例.BulletData:CreateBullet(Transform, Object)（返回值是接口，拿不到时按新出现的找）
function E.laserEmitterSpawn(inst, pup, at, rot, bdOver)
    local bd = bdOver or rawProp(inst, "BulletData")      -- §139.8 眼睛用另一份子弹数据 BD_DuYan_Bow_Eye
    if not valid(bd) then return nil, "技能没有子弹数据" end
    local loc = at
    if not loc then
        local ok, l = pcall(function() return pup:K2_GetActorLocation() end)
        loc = ok and l or nil
    end
    if not loc then return nil, "读不到位置" end
    local before = {}
    for _, e in ipairs(emitterList()) do before[#before + 1] = e end
    local tf = { Rotation = rotQuat(rot or {}), Translation = { X = loc.X, Y = loc.Y, Z = loc.Z }, Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 } }
    -- 世界上下文给替身 / 技能实例都一样（所有者空、状态 0）：所有者等由下面 Initialize 填
    local ok, r = pcall(function() return bd:CreateBullet(tf, pup) end)
    if not ok then return nil, "CreateBullet 失败 " .. tostring(r):sub(-100) end
    local e, how
    local okR, robj = pcall(function() return r and r:GetObject() end)
    if okR and valid(robj) then e, how = robj, "返回值" end
    if not e and valid(r) and type(r) == "userdata" then
        local okN = pcall(function() return r:GetFullName() end)
        if okN then e, how = r, "返回值" end
    end
    if not e then
        for _, x in ipairs(emitterList()) do
            local old = false
            for _, b in ipairs(before) do if sameObj(b, x) then old = true end end
            if not old and valid(x) then e, how = x, "按新出现的找" end
        end
    end
    if not e then return nil, "调用成功但没找到新的发射器（返回 " .. tostring(r) .. "）" end
    return e, how .. "；" .. bulletInitStart(e, pup, inst, bd)
end

-- 发射器现在的状态（记日志）
-- 【适配】发射器变量 BulletOwnerAvatar / BulletSourceAbility / BulletStatus + K2_GetActorLocation / Rotation
function E.emitterInfo(e)
    if not valid(e) then return "无效" end
    local o, a = rawProp(e, "BulletOwnerAvatar"), rawProp(e, "BulletSourceAbility")
    local okL, l = pcall(function() return e:K2_GetActorLocation() end)
    local okR, r = pcall(function() return e:K2_GetActorRotation() end)
    return string.format("%s 所有者 %s 来源技能 %s 状态 %s 位置 %s 朝向 %s", shortName(full(e)),
        valid(o) and shortName(full(o)) or "空", valid(a) and shortName(full(a)) or "空", tostring(rawProp(e, "BulletStatus")),
        okL and l and string.format("(%.0f, %.0f, %.0f)", l.X, l.Y, l.Z) or "?",
        okR and r and string.format("(P%.0f Y%.0f)", r.Pitch, r.Yaw) or "?")
end

-- 发射器转到 rot、挪到 at（光柱扫的时候跟着；11:03 实测发射器停在生成时的位置不动，打人的子弹从那儿出）。返回 是否成功
-- 【适配】发射器:SetBulletTransform(Transform)（BulletInterface），不行退回 Actor:K2_SetActorLocationAndRotation
function E.moveEmitter(e, at, rot)
    if not (valid(e) and at) then return false end
    local tf = { Rotation = rotQuat(rot or {}), Translation = { X = at.X, Y = at.Y, Z = at.Z }, Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 } }
    if pcall(function() e:SetBulletTransform(tf) end) then return true end
    return pcall(function() e:K2_SetActorLocationAndRotation(at, { Pitch = rot.Pitch, Yaw = rot.Yaw, Roll = 0.0 }, false, {}, true) end)
end

-- 收掉发射器：先按子弹自己的 Deactivate(0)（11:03 只 K2_DestroyActor 时场上发射器一个没少），再删 actor。返回 是否成功
-- 【适配】发射器:Deactivate(TimeToDestroy)（BulletInterface）+ Actor:K2_DestroyActor
function E.destroyActor(e)
    if not valid(e) then return false end
    local okD = pcall(function() e:Deactivate(0.0) end)
    local okK = pcall(function() e:K2_DestroyActor() end)
    return okD or okK
end

-- §362 对局结束收掉某个角色名下还在场上的子弹 / 发射器（圣母邪扇 DB"寒冰造物"冰晶 BD_Hun_XieShan_DB_Ice_*_Spawner 留场 9.6–15 秒、
-- 火柱 / 雷场这类留场判定）。子弹可能是池子里复用的：只调子弹自己的 Deactivate(0)（游戏收子弹的正路），不 K2_DestroyActor。
-- 只认 BulletOwnerAvatar = owner 且状态 2（在跑）的。返回 收掉的个数, 摘要（"类名×个数 …"）
-- 【适配】FindAllOf("BulletActorBase") + BulletOwnerAvatar / BulletStatus + BulletInterface:Deactivate
-- §362.2 byClass = true：不只认 owner 本人，主人和 owner 同一个角色类的都算（替身是 SpawnActor 玩家 1 的类，
-- 这样 1v1 替身、多人房每个替身、自己一次扫完）
function E.stopBullets(owner, byClass)
    if not valid(owner) then return 0, "没有主人" end
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    local n, kinds = 0, {}
    local okC, cls = pcall(function() return owner:GetClass() end)
    local function mine(o)
        if sameObj(o, owner) then return true end
        if not (byClass and okC and valid(cls) and valid(o)) then return false end
        local okO, oc = pcall(function() return o:GetClass() end)
        return okO and sameObj(oc, cls)
    end
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and rawProp(b, "BulletStatus") == 2 and mine(rawProp(b, "BulletOwnerAvatar")) then
            local cls = full(b):match("^(%S+)") or "?"
            if pcall(function() b:Deactivate(0.0) end) then
                n = n + 1
                kinds[cls] = (kinds[cls] or 0) + 1
            end
        end
    end
    local parts = {}
    for k, c in pairs(kinds) do parts[#parts + 1] = k .. "×" .. c end
    table.sort(parts)
    return n, #parts > 0 and table.concat(parts, " ") or "没有"
end

-- （obj 给了就列它全部函数：10:28 子系统里没有 CreateBullet，exe 里它挨着 GetBulletClass / NewData，多半是子弹数据自己的函数）
-- §139.6 只读：子弹子系统（光柱伤害发射器 BP_PBZ_ProjectileEmitter_C < BulletActorBase 是它生成的）里名字带
-- Bullet / Create / Spawn 的函数和参数（名字:类型）。返回 日志行列表
-- 【适配】FindFirstOf("BulletSubsystem") / StaticFindObject + UStruct:ForEachFunction / UFunction:ForEachProperty
function E.bulletSubsysProbe(obj, isClass)
    local lines = {}
    local sub = obj
    if not sub then
        local ok, s1 = pcall(function() return FindFirstOf("BulletSubsystem") end)
        sub = ok and s1 or nil
    end
    if not valid(sub) then return { "BulletSubsystem 找不到" } end
    lines[1] = "对象 " .. full(sub)
    local okC, c = pcall(function() return sub:GetClass() end)
    c = okC and c or nil
    if isClass then c = sub end         -- §139.7 直接给类（接口 /Script/SGameCombatSystem.BulletInterface）：只看它自己
    for _ = 1, isClass and 1 or 6 do
        if not valid(c) then break end
        pcall(function()
            c:ForEachFunction(function(f)
                local n = fnameStr(f:GetFName())
                if obj or n:find("Bullet") or n:find("Create") or n:find("Spawn") then
                    local ps = {}
                    pcall(function() f:ForEachProperty(function(pr)
                        local t = "?"
                        pcall(function() t = fnameStr(pr:GetClass():GetFName()) end)
                        ps[#ps + 1] = fnameStr(pr:GetFName()) .. ":" .. t
                    end) end)
                    lines[#lines + 1] = n .. "(" .. table.concat(ps, ", ") .. ")"
                end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return lines
end

-- 【适配】从共同父类一次查子弹数据，只对名称匹配的候选检查继承链。
-- 返回 { { obj, name, match }, ... }；查不到父类或继承链时由调用方退回逐类查询。
function E.bulletDataCandidates(classes, pick)
    local base = "PBZ_DamageBulletDataBase"
    local objects = LO.findAll(base)      -- 12-08 §521 2c 适配层同一份 pcall(FindAllOf)
    if #objects == 0 then return nil end
    local allowed, result = {}, {}
    for _, name in ipairs(classes) do allowed[name] = true end
    for _, obj in ipairs(objects) do
        local okName, name = pcall(function() return obj:GetFName():ToString() end)
        local match = okName and type(name) == "string" and pick(name)
        if match then
            local okClass, accepted = pcall(function()
                local cls = obj:GetClass()
                while valid(cls) do
                    local short = E.objectShortName(cls)
                    if allowed[short] then return true end
                    if short == base then return false end
                    cls = cls:GetSuperStruct()
                end
            end)
            if not okClass or accepted == nil then return nil end
            if accepted then result[#result + 1] = { obj = obj, name = name, match = match } end
        end
    end
    return result
end

-- §139.7 只读：场上所有子弹按"所有者 / 类"数一下（看光柱发射器有没有再生成打人的子弹），who(owner) 返回 "我" / "替身" / nil
-- 【适配】FindAllOf("BulletActorBase") + 子弹变量 BulletOwnerAvatar / BulletStatus
function E.bulletScan(who)
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    if not (ok and l) then return "没有子弹" end
    local cnt = {}
    for _, b in ipairs(l) do
        if valid(b) then
            local w = who(rawProp(b, "BulletOwnerAvatar")) or "别人"
            local k = w .. ":" .. shortName(full(b)):gsub("_%d+$", "") .. "/" .. tostring(rawProp(b, "BulletStatus"))
            cnt[k] = (cnt[k] or 0) + 1
        end
    end
    local out = {}
    for k, n in pairs(cnt) do out[#out + 1] = k .. "×" .. n end
    table.sort(out)
    return #out > 0 and table.concat(out, " ") or "没有子弹"
end

-- §139.7 只读：子弹挂在哪（接口 GetBulletAttachParent）和位置
-- 【适配】发射器:GetBulletAttachParent(ParentComp, Socket) / K2_GetActorLocation
function E.bulletWhere(b)
    if not valid(b) then return "无效" end
    local okL, l = pcall(function() return b:K2_GetActorLocation() end)
    local par = "?"
    pcall(function()
        local outp = {}
        local r = b:GetBulletAttachParent(outp, outp)
        par = tostring(r) .. " " .. tostring(outp.ParentComp and full(outp.ParentComp) or "") .. " " .. tostring(outp.Socket or "")
    end)
    return string.format("位置 %s 挂在 %s", okL and l and string.format("(%.0f, %.0f, %.0f)", l.X, l.Y, l.Z) or "?", par)
end

-- §139.9 某个角色名下某类子弹（状态 2 = 在跑）有几颗：我的光柱有没有眼睛（BP_DuYanBow_Bullet_Eye_C）
-- 【适配】FindAllOf(子弹类) + 子弹变量 BulletOwnerAvatar / BulletStatus
function E.countBullets(cls, owner)
    local ok, l = pcall(function() return FindAllOf(cls) end)
    local n = 0
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and rawProp(b, "BulletStatus") == 2 and sameObj(rawProp(b, "BulletOwnerAvatar"), owner) then n = n + 1 end
    end
    return n
end

-- §184 某个角色名下、名字带 pat 的召唤物还有几个（紫冥剑火枪收没收掉）。返回 个数, 摘要（"类名×个数 …"，日志用）
-- 算两种：① 子弹 BulletActorBase（BulletOwnerAvatar = owner、状态 2 = 在跑；子弹可能是池子里复用的，所以看状态不看在不在）；
-- ② extra 里的类（如 BP_ZiMingJian_FlyingGun_C，万一枪本身不是子弹）：主人 / 发起者 = owner、没隐藏
-- §212 pat 也可以是一组名字片段（任一个对上就算；紫冥剑的锤 / 伞 / 飞镖一次扫完）
-- 【适配】FindAllOf("BulletActorBase") + BulletOwnerAvatar / BulletStatus；FindAllOf(类) + Actor:GetOwner() / GetInstigator() / bHidden
function E.summonCount(owner, pat, extra)
    if not valid(owner) then return 0, "没有主人" end
    local pats = type(pat) == "table" and pat or { pat }
    local function named(p)
        for _, x in ipairs(pats) do if p:find(x, 1, true) then return true end end
        return false
    end
    local n, kinds, seen = 0, {}, {}
    local function add(a)
        local p = full(a)
        if seen[p] then return end
        seen[p] = true
        n = n + 1
        local cls = p:match("^(%S+)") or "?"
        kinds[cls] = (kinds[cls] or 0) + 1
    end
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and named(full(b)) and rawProp(b, "BulletStatus") == 2
           and sameObj(rawProp(b, "BulletOwnerAvatar"), owner) then add(b) end
    end
    for _, cls in ipairs(extra or {}) do
        local okC, lc = pcall(function() return FindAllOf(cls) end)
        for _, a in ipairs(okC and lc or {}) do
            if valid(a) and rawProp(a, "bHidden") ~= true then
                local ok1, o = pcall(function() return a:GetOwner() end)
                local ok2, i = pcall(function() return a:GetInstigator() end)
                if (ok1 and sameObj(o, owner)) or (ok2 and sameObj(i, owner)) then add(a) end
            end
        end
    end
    local parts = {}
    for k, c in pairs(kinds) do parts[#parts + 1] = k .. "×" .. c end
    table.sort(parts)
    return n, #parts > 0 and table.concat(parts, " ") or "没有"
end

-- §139.7 按路径找对象（类 / 接口），找不到 nil
-- 【适配】StaticFindObject
function E.findObj(path)
    local ok, o = pcall(function() return StaticFindObject(path) end)
    return ok and valid(o) and o or nil
end

-- §371 这一帧打到 victim 的伤害来源（认黑魔伤魔剑的额外剑气，base_loadout.lua HQX）。两路：
-- ① 伤害载荷对象 DamageTakenPayload / DamagePreTakePayload（usmap：DamageSource 接口、TargetActor、HitLocation…）：
--    TargetActor = victim、上一次（seen）没见过的 → DamageSource（子弹）的 BulletData 资产名（读不到 BulletData 就用来源的类名）
-- ② owner 名下的子弹（BulletObjectBase：刀的扫掠判定 / 剑气重叠判定；BulletActorBase：剑气波 / 发射器）→ { bd = BulletData 资产名, st = BulletStatus }
--    （EBulletStatus：0 没初始化、1 就绪、2 在跑、3 已停用）。payOnly = 只要 ①（记底用）
-- 返回 { pay = { 资产名… }, live = { … }, seen = 这次看到的全部载荷（下次传回来） }
-- 游戏里没验证过载荷对象能不能找到、接口属性读出来是不是对象（HANDOVER §371 待实测）
-- 【适配】FindAllOf("DamageTakenPayload"/"DamagePreTakePayload"/"BulletObjectBase"/"BulletActorBase")；载荷.TargetActor / .DamageSource；子弹.BulletOwnerAvatar / .BulletStatus / .BulletData
function E.hitSources(victim, owner, seen, payOnly)
    local r = { pay = {}, live = {}, seen = {} }
    local function bdName(o)
        local bd = rawProp(o, "BulletData")
        if valid(bd) then return shortName(pathOf(bd)) end
        return nil
    end
    for _, cls in ipairs({ "DamageTakenPayload", "DamagePreTakePayload" }) do
        local ok, l = pcall(function() return FindAllOf(cls) end)
        for _, p in ipairs(ok and l or {}) do
            if valid(p) then
                local key = full(p)
                local src = rawProp(p, "DamageSource")
                if src ~= nil and not valid(src) then
                    local okO, o = pcall(function() return src:GetObject() end)     -- 接口属性万一包了一层
                    if okO and valid(o) then src = o end
                end
                -- 11.22 实机：载荷是池化对象，每一下都是同一个 DamageTakenPayload_xxx，只有 DamageSource（子弹模块）换了。
                -- 只按载荷名记"见过"，第二下起永远当旧的（11.21 分件倍率一次都没生效）→ 按"载荷 + 这一下的来源"记
                local sig = key .. "|" .. (valid(src) and full(src) or "?")
                r.seen[key] = sig
                if not (seen and seen[key] == sig) and sameObj(rawProp(p, "TargetActor"), victim) then
                    local n = valid(src) and (bdName(src) or ("?" .. (shortName(full(src):match("^(%S+)")) or "?"))) or "?来源读不到"
                    -- §438 绝影分身（BP_Monster_Hun_Summon_Double）打的：分身的普通招判定名和本体同名、没有 _Summon 后缀
                    -- （11-24 23:32 双开：分身 10 秒十几下全按原值），按出手者认，记成伪判定名 JueYingClone（平衡表 segments 有它）
                    local ownr = valid(src) and rawProp(src, "LastOwnerAvatar") or nil
                    if valid(ownr) and (full(ownr) or ""):find("Summon_Double", 1, true) then n = "JueYingClone" end
                    r.pay[#r.pay + 1] = n
                end
            end
        end
    end
    if payOnly or not valid(owner) then return r end
    for _, cls in ipairs({ "BulletObjectBase", "BulletActorBase" }) do
        local ok, l = pcall(function() return FindAllOf(cls) end)
        for _, b in ipairs(ok and l or {}) do
            if valid(b) then
                local st = rawProp(b, "BulletStatus")
                if (st == 2 or st == 3) and sameObj(rawProp(b, "BulletOwnerAvatar"), owner) then
                    r.live[#r.live + 1] = { bd = bdName(b), st = st }
                end
            end
        end
    end
    return r
end

-- Exact effect snapshots for reversible, session-scoped passive suppression.
-- 【适配】只读ActiveGameplayEffects.Spec，精确匹配类路径并保留永久单栈升级的等级。
function E.snapshotEffects(actor, paths)
    local result = { complete = false, effects = {} }
    local asc = ascOf(actor)
    local arr = valid(asc) and rawProp(rawProp(asc, 'ActiveGameplayEffects'), 'GameplayEffects_Internal') or nil
    if arr == nil then return result end
    for _, path in ipairs(paths or {}) do result.effects[path] = { active = false, count = 0 } end
    local complete = true
    local ok = eachArr(arr, function(_, age)
        local spec = rawProp(age, 'Spec')
        local def = rawProp(spec, 'Def')
        if not valid(def) then complete = false; return end
        local path = pathOf(def):gsub('%.Default__', '.')
        local e = result.effects[path]
        if not e then return end
        e.active, e.count = true, e.count + 1
        e.level, e.stacks = tonumber(rawProp(spec, 'Level')), tonumber(rawProp(spec, 'StackCount'))
        e.duration, e.inhibited = tonumber(rawProp(spec, 'duration')), rawProp(age, 'bIsInhibited')
        e.safeRemoval = true
        -- This upgrade grants an active passive. Read its actual runtime policy, never guess the C++ default.
        if path:find('GE_ShachiWeapon_YouLongCha_UpgradeAttack_1.', 1, true) then
            local count, safe = 0, true
            local read = eachArr(rawProp(def, 'GEComponents'), function(_, component)
                local okC, cls = pcall(function() return component:GetClass() end)
                if okC and valid(cls) and shortName(pathOf(cls)) == 'GrantAndActivateAbilities' then
                    local readConfigs = eachArr(rawProp(component, 'GrantAbilityConfigs'), function(_, config)
                        count = count + 1
                        local policy = tonumber(rawProp(config, 'RemovalPolicy'))
                        e.removalPolicy = policy
                        if policy ~= 0 then safe = false end
                    end)
                    if not readConfigs then safe = false end
                end
            end)
            e.safeRemoval = read and count > 0 and safe
        end
        if e.count ~= 1 or type(e.level) ~= 'number' or not (e.level > 0 and e.level <= 100)
            or e.stacks ~= 1 or not (e.duration and e.duration < 0) or e.inhibited ~= false then complete = false end
    end)
    result.complete = ok and complete
    return result
end

-- Diagnostic snapshot, not an event stream: pooled payloads have no reflected event ID.
-- 【适配】只读载荷 TargetActor / DamageSource / BulletData / LastOwnerAvatar；不代表事件身份。
function E.damagePartSnapshot(victim, owner)
    local r = { records = {}, complete = true, eventIdentity = false }
    if not valid(victim) or not valid(owner) then r.complete = false; return r end
    r.victim, r.owner = full(victim), full(owner)
    for _, cls in ipairs({ 'DamageTakenPayload', 'DamagePreTakePayload' }) do
        local ok, list = pcall(function() return FindAllOf(cls) end)
        if not ok then r.complete = false end
        for _, p in ipairs(ok and list or {}) do
            if valid(p) and sameObj(rawProp(p, 'TargetActor'), victim) then
                if #r.records >= 128 then r.complete = false; break end
                local src = rawProp(p, 'DamageSource')
                if src ~= nil and not valid(src) then
                    local okO, obj = pcall(function() return src:GetObject() end)
                    if okO and valid(obj) then src = obj end
                end
                local bd = valid(src) and rawProp(src, 'BulletData') or nil
                local actual = valid(src) and rawProp(src, 'LastOwnerAvatar') or nil
                local ownership = 'unknown'
                if valid(actual) then ownership = sameObj(actual, owner) and 'match' or 'mismatch' end
                r.records[#r.records + 1] = {
                    key = cls .. ':' .. full(p), phase = cls,
                    source = valid(src) and full(src) or '',
                    bd = valid(bd) and shortName(pathOf(bd)) or '',
                    ownership = ownership,
                    actualOwner = valid(actual) and full(actual) or '',
                    status = valid(src) and tonumber(rawProp(src, 'BulletStatus')) or nil,
                }
            end
        end
    end
    table.sort(r.records, function(a, b) return a.key < b.key end)
    return r
end

-- §425.5 游戏自己记的防御结果（只读）：张力系统按"boss"开会话，TensionWorldSubsystem.SessionsByBoss[角色].BossState.RecentEvents
--   是 OutcomeRecord（OutcomeTag = Outcome.Defense.PerfectDeflect / NormalBlock / GuardBreak / HitWhileBlocking / NoResponseHit …，Time = 游戏时间）。
--   11-23 打 boss 实测：精防 → Defense.PerfectDeflect、普防 → Defense.NormalBlock，和操作对得上。
--   只用 Find(角色) 单次查：表的键是 WeakObject，ForEach 推键会报 "GetParam is not supported"，别遍历。
--   返回 nil, 原因（没会话等）或 { now = 游戏时间, n = 条数, ev = { {tag=, t=}, … 最后 max 条 } }
-- 【适配】FindFirstOf("TensionWorldSubsystem").SessionsByBoss:Find(actor)；TensionSession.BossState.RecentEvents；FGameplayTag.TagName
function E.tensionLast(actor, max)
    if not valid(actor) then return nil, "没有角色" end
    local sub = E.tensionSub
    if not valid(sub) then sub = FindFirstOf("TensionWorldSubsystem"); E.tensionSub = sub end
    if not valid(sub) then return nil, "没有张力子系统" end
    local m = rawProp(sub, "SessionsByBoss")
    if m == nil then return nil, "读不到会话表" end
    local okF, v = pcall(function() return m:Find(actor) end)
    if not okF or v == nil then return nil, "没有会话" end
    local okG, sv = pcall(function() return v:get() end)
    if okG and sv ~= nil then v = sv end
    local ev = rawProp(rawProp(v, "BossState"), "RecentEvents")
    if ev == nil then return nil, "读不到事件" end
    local cnt = 0
    pcall(function() cnt = #ev end)
    local r = { n = cnt, ev = {} }
    for i = math.max(1, cnt - (max or 3) + 1), cnt do
        local okE, e = pcall(function()
            local x = ev[i]
            local okX, xv = pcall(function() return x:get() end)
            if okX and xv ~= nil then x = xv end
            local tn = rawProp(rawProp(x, "OutcomeTag"), "TagName")
            local s = type(tn) == "string" and tn or (tn and tn:ToString()) or "?"
            return { tag = (s:gsub("^Outcome%.", "")), t = tonumber(rawProp(x, "Time")) or -1 }
        end)
        if okE and e then r.ev[#r.ev + 1] = e end
    end
    pcall(function() r.now = UEHelpers.GetGameplayStatics():GetTimeSeconds(actor) end)
    return r
end

-- §386 无钩子路径：挨打者最近一次伤害的出手角色。
-- 为什么不用钩子：2026-11-18 实测（A/B 各一局）——只挂 DealDamageToAvatar、回调一次都没进，多人房两个人同时生成替身时
-- 第二下 BP_ApplyGameplayEffectToSelf(GE_LockHealth) 仍会 Fatal Error（crash_2026_11_18_19_52_36）；不挂钩子同一流程不崩。
-- 所以改成读游戏自己的伤害载荷（对象池里的 UObject）：TargetActor = 挨打者，DamageSource = 伤害来源（子弹 / 扫掠模块），
-- 来源的 LastOwnerAvatar 就是出手角色。只在挨打者掉血那一拍调用（调用方限频），读不到返回 nil，调用方照旧走猜测。
-- 12-01 第三个返回值 = 来源的子弹数据短名（BulletData 资产 FName，和 §492 BDSEG.applied 的键同一种写法；读不到 nil），
-- 庞镇打怪按它把 §492 改小的子弹补回原版（pbz_royale.lua ROY.pveComp）。出手者读不到时也照样返回来源和子弹名（第一个是 nil）。
-- 【适配】FindAllOf("DamageTakenPayload"/"DamagePreTakePayload")；载荷.TargetActor / .DamageSource；来源.LastOwnerAvatar / .BulletData
function E.hitOwnerOf(victim)
    if not valid(victim) then return nil end
    -- §499 OnTaken 钩子挂上了：只认它当场记下的那一下（载荷对象全局只有一个、每刀覆盖，事后翻不准）；
    -- 1 秒内没有记录 = 不是被谁打的（自伤 / 模组改血 / 掉落）→ 返回 nil，不再去翻载荷池
    if E.takenOn() then
        local r = E.takenLast(victim, 1.0)
        if not r then return nil end
        return valid(r.owner) and r.owner or nil, r.srcPath or "", r.bd, r
    end
    local hit, anySrc
    for _, cls in ipairs({ "DamageTakenPayload", "DamagePreTakePayload" }) do
        local ok, l = pcall(function() return FindAllOf(cls) end)
        for _, p in ipairs(ok and l or {}) do
            if valid(p) and sameObj(rawProp(p, "TargetActor"), victim) then
                local src = rawProp(p, "DamageSource")
                if src ~= nil and not valid(src) then
                    local okO, o = pcall(function() return src:GetObject() end)     -- 接口属性万一包了一层
                    if okO and valid(o) then src = o end
                end
                if valid(src) then
                    anySrc = src
                    local owner = rawProp(src, "LastOwnerAvatar")
                    if valid(owner) then hit = { owner = owner, src = src } end
                end
            end
        end
    end
    local src = hit and hit.src or anySrc
    if not src then return nil end
    local bd = rawProp(src, "BulletData")
    local bdn = valid(bd) and shortName(pathOf(bd)) or nil
    return hit and hit.owner or nil, (pathOf(src) or ""), bdn
end

-- ============================================================ §499 伤害出手者：蓝图事件 OnTaken（每一下当场记）
-- 游戏每结算一下伤害，就给挨打者发 GameplayEvent.Damage.Taken；玩家 / 替身 / 小怪身上常驻的通用被动
-- GA_CommonUtilitiesPassive 用蓝图自定义事件 OnTaken(Payload) 接住。它走 ProcessEvent，UE4SS 能挂，不是 §386 那种
-- C++ 直接互调的原生函数（那类挂上就崩、回调也进不来）。12-02 单开实测：AI 打我 / 我打 AI / 怪打我 / 剑客打怪 /
-- 点燃跳伤 / 两个 AI 同一帧砍我，每一下都各来一次，出手者全对，两个替身同时生成也不崩。
-- 每一下回调两次（同一个伤害来源对象），按来源地址 50 ms 内去重。回调里现读挨打者血量 = 刚扣完这一下，
-- 同一挨打者相邻两条的差就是这一下的伤害（同一帧挨多刀也拆得开）。
-- 载荷（DamageTakenPayload）：TargetActor 挨打者、DamageSource 来源（接口，先 GetObject）、DamageCause 原因标签；没有伤害值。
-- 来源：子弹 / 扫掠模块 BulletAttackModule.LastOwnerAvatar = 出手角色（召唤物打的就是召唤物本身）；
--       持续伤害 DamageSource_GameplayEffect.SourceAvatar（弱引用，:Get()）= 施加者。
-- 开关：net/taken_off.txt 存在就不挂（挂上之后撤不掉，要重启游戏）。
-- 【适配】RegisterHook(GA_CommonUtilitiesPassive_C:OnTaken)；Payload:get().OptionalObject；UObject:GetAddress
do
    local TK = { installed = false, off = false, tryAt = -100, why = "还没试", byVic = {}, n = 0, dup = 0, errs = 0,
                 KEEP = 16, PURGE = 256 }
    E.TK = TK
    TK.PATH = "/PBZCombatAsset/Prototypes/Abilities/GA_CommonUtilitiesPassive.GA_CommonUtilitiesPassive_C:OnTaken"
    local function addrOf(o)
        if o == nil then return nil end
        local ok, a = pcall(function() return o:GetAddress() end)
        return ok and a or nil
    end
    local function purge(t)
        for k, l in pairs(TK.byVic) do
            local last = l[#l]
            if not last or t - last.t > 10.0 then TK.byVic[k] = nil end
        end
    end
    local function record(p)
        local pl = p:get().OptionalObject
        if not valid(pl) then return end
        local tgt = rawProp(pl, "TargetActor")
        local va = addrOf(tgt)
        if not va then return end
        local src = rawProp(pl, "DamageSource")
        if src ~= nil and not valid(src) then
            local okO, o = pcall(function() return src:GetObject() end)
            if okO and o ~= nil then src = o end
        end
        local srcAddr = addrOf(src)
        local t = os.clock()
        local list = TK.byVic[va]
        if list then
            local last = list[#list]
            if last and last.srcAddr == srcAddr and t - last.t < 0.05 then TK.dup = TK.dup + 1; return end
        else
            list = {}
            TK.byVic[va] = list
        end
        local owner, kind = nil, "?"
        local ow = valid(src) and rawProp(src, "LastOwnerAvatar") or nil
        if valid(ow) then
            owner, kind = ow, "hit"
        elseif valid(src) then
            local w = rawProp(src, "SourceAvatar")
            local okG, av = pcall(function() return w:Get() end)
            if okG and valid(av) then owner, kind = av, "ge" end
        end
        local cause
        pcall(function() cause = pl.DamageCause.TagName:ToString() end)
        if TK.onCause then TK.onCause(tgt, src, cause) end
        local hp
        pcall(function() hp = tgt.AttributeSetBase.Health.CurrentValue end)
        local bdn
        if kind == "hit" then
            local bd = rawProp(src, "BulletData")
            if valid(bd) then bdn = shortName(pathOf(bd)) end
        end
        list[#list + 1] = { t = t, victim = tgt, owner = owner, kind = kind, cause = cause, hp = tonumber(hp),
                            srcAddr = srcAddr, srcPath = valid(src) and pathOf(src) or "", bd = bdn }
        if #list > TK.KEEP then table.remove(list, 1) end
        TK.n = TK.n + 1
        if TK.n % TK.PURGE == 0 then purge(t) end
    end
    local function cb(_, p)
        if not TK.installed then return end
        local ok, err = pcall(record, p)
        if not ok and TK.errs < 20 then
            TK.errs = TK.errs + 1
            out("!! §499 OnTaken 回调出错：%s", tostring(err))
        end
    end
    -- 挂钩子（只挂一次，挂到游戏退出）。蓝图类要已经加载（场上有角色）才找得到函数，没找到 5 秒后再试。返回 是否挂上, 说明
    function E.takenInstall(netDir)
        if TK.installed then return true, TK.why end
        if TK.off then return false, TK.why end
        local t = os.clock()
        if t - TK.tryAt < 5 then return false, TK.why end
        TK.tryAt = t
        local f = io.open((netDir or ctx.NET_DIR or "net") .. "/taken_off.txt", "r")
        if f then
            f:close()
            TK.off, TK.why = true, "net/taken_off.txt"
            out("§499 伤害出手者：有 net/taken_off.txt，不挂 OnTaken（记凶手退回旧的猜测）")
            return false, TK.why
        end
        if type(RegisterHook) ~= "function" then TK.why = "没有 RegisterHook"; return false, TK.why end
        local okF, fnObj = pcall(StaticFindObject, TK.PATH)
        if not (okF and valid(fnObj)) then TK.why = "OnTaken 还没加载"; return false, TK.why end
        local ok, err = pcall(RegisterHook, TK.PATH, cb)
        if not ok then
            TK.why = "RegisterHook 失败：" .. tostring(err):sub(1, 80)
            out("!! §499 伤害出手者：%s（记凶手退回旧的猜测）", TK.why)
            return false, TK.why
        end
        TK.installed, TK.why = true, "已挂"
        out("§499 伤害出手者：挂上 GA_CommonUtilitiesPassive:OnTaken，每一下都按游戏记的出手者算（net/taken_off.txt 可关，重启生效）")
        return true, TK.why
    end
    function E.takenOn() return TK.installed end
    -- 挨打者 maxAge 秒内最后一下（{ t, victim, owner, kind = hit / ge / ?, cause, hp, srcPath, bd }），没有 nil
    function E.takenLast(victim, maxAge)
        local va = addrOf(victim)
        local l = va and TK.byVic[va]
        local r = l and l[#l]
        if not r or os.clock() - r.t > (maxAge or 1.0) then return nil end
        return r
    end
    -- 挨打者 t0（os.clock）之后的每一下，按时间先后；每条多一个 dmg = 和前一条的血量差（第一条和 hp0 比）
    function E.takenSince(victim, t0, hp0)
        local va = addrOf(victim)
        local l = va and TK.byVic[va]
        local res = {}
        if not l then return res end
        local prev = tonumber(hp0)
        for _, r in ipairs(l) do
            if r.t > (t0 or 0) then
                local c = {}
                for k, v in pairs(r) do c[k] = v end
                if prev and r.hp then c.dmg = math.max(0, prev - r.hp) end
                prev = r.hp or prev
                res[#res + 1] = c
            elseif r.hp then
                prev = r.hp
            end
        end
        return res
    end
    -- 12-23 游戏自己判的精防次数（登楼"精防回血"）。人人有的天赋技能 GA_Talent_PerfectDeflectRecoveryShachi 等 GameplayEvent.Damage.Pretake，
    -- 载荷 DamageCause = Damage.Cause.Deflect.Perfect 就回杀气；同一类蓝图事件，挂它的回调只读标签。动作名不可靠：
    -- 精防多数放 DF_ / DB_ / DH_ / Deflect_*，和普防同名，AM_Hun_PD_* 只是带反击的那几下（12-23 用户那局 100 多次格挡只认出 5 次）。
    -- OnTaken 那边记的 DamageCause 也一起看（天赋没点 / 函数名变了时靠它）；两条都没有 = nil
    -- 【适配】RegisterHook(GA_Talent_PerfectDeflectRecoveryShachi_C:EventReceived_…)；DamagePreTakePayload.TargetActor / DamageCause / DamageSource
    local PD = { installed = false, tryAt = -100, by = {}, errs = 0, PATH =
        "/PBZCombatAsset/Prototypes/Abilities/Talent/GA_Talent_PerfectDeflectRecoveryShachi.GA_Talent_PerfectDeflectRecoveryShachi_C:EventReceived_DFC95E4B4DC663AEB9E9359B90DF5689" }
    E.PD = PD
    local PERFECT = "Damage.Cause.Deflect.Perfect"
    local function pdCount(tgt, src, cause, from)
        if type(cause) ~= "string" or cause:sub(1, #PERFECT) ~= PERFECT then return end
        local va = addrOf(tgt)
        if not va then return end
        local r = PD.by[va] or { n = 0, t = -1e9 }
        PD.by[va] = r
        local t, sa = os.clock(), addrOf(src)
        -- 每一下回调两次；两条来源都看到同一下时只算一次
        if (t - r.t < 0.05 and sa == r.src) or (t - r.t < 0.1 and r.from ~= nil and r.from ~= from) then return end
        r.n, r.t, r.src, r.from = r.n + 1, t, sa, from
    end
    TK.onCause = function(tgt, src, cause) pdCount(tgt, src, cause, "taken") end
    function E.deflectInstall()
        if PD.installed then return true end
        local t = os.clock()
        if t - PD.tryAt < 5 or type(RegisterHook) ~= "function" then return false end
        PD.tryAt = t
        local okF, fnObj = pcall(StaticFindObject, PD.PATH)
        if not (okF and valid(fnObj)) then return false end
        local ok, err = pcall(RegisterHook, PD.PATH, function(_, p)
            local okC, e = pcall(function()
                local pl = p:get().OptionalObject
                if not valid(pl) then return end
                local cause = pl.DamageCause.TagName:ToString()
                if cause:sub(1, #PERFECT) == PERFECT then pdCount(rawProp(pl, "TargetActor"), rawProp(pl, "DamageSource"), cause, "pretake") end
            end)
            if not okC and PD.errs < 5 then PD.errs = PD.errs + 1; out("!! 精防计数回调出错：%s", tostring(e)) end
        end)
        PD.installed = ok
        out("%s精防计数：%s", ok and "" or "!! ", ok and "挂上游戏的精防判定" or ("挂不上 " .. tostring(err):sub(1, 80)))
        return ok
    end
    -- 这个角色到现在被游戏判了几次精防；两条路都没有 = nil
    function E.deflectCount(actor)
        if not PD.installed and not TK.installed then return nil end
        local va = addrOf(actor)
        local r = va and PD.by[va]
        return r and r.n or 0, r and r.from
    end
    function E.takenInfo()
        return { installed = TK.installed, off = TK.off, why = TK.why, n = TK.n, dup = TK.dup, errs = TK.errs }
    end
    -- 测试用：直接塞一条记录（不经过钩子）
    function E.takenTestRecord(rec)
        TK.installed = true
        local va = addrOf(rec.victim) or rec.va
        TK.byVic[va] = TK.byVic[va] or {}
        rec.t = rec.t or os.clock()
        table.insert(TK.byVic[va], rec)
    end
end

-- §139.3 角色控制器的朝向（替身 = 它的 AI 控制器；技能瞄准 / 光柱没锁定目标时看 GetControlRotation）。返回 是否成功
-- 【适配】Pawn:GetController():SetControlRotation
function E.setControlRot(actor, rot)
    local ok, c = pcall(function() return actor:GetController() end)
    if not (ok and valid(c)) then return false end
    return pcall(function() c:SetControlRotation({ Pitch = rot.Pitch, Yaw = rot.Yaw, Roll = 0.0 }) end)
end

-- ============================================================ §386 伤害"真实出手者"（钩子）
-- 目标：多人房掉血那一刻，从游戏自己的伤害函数参数里读出出手者（Instigator / DamageSource / 子弹主人 / 召唤物主人），
-- 交给 pbz_multi.lua 的 MP.hitsrcSink 映射成玩家编号，替代"谁最近出过招"的猜测。
-- 开关（文件最多 5 秒看一次）：net/hitsrc_probe.on 存在 = 开；不存在 = 关（整套退回旧猜测）；net/hitsrc_off.txt = 强制关。
-- 名单（§386 返工）：hitsrc_probe.on 的内容 = 要挂的钩子，一行一个短名（OnDamage / TakeDamage / DealDamageToAvatar /
--   DealDamageCustom / BPI_TakeDamage）；空文件 = 只挂最稳的 DealDamageToAvatar；不在名单里的不 RegisterHook。
-- 崩溃防护（2026-11-17 20:21 多人房 Fatal Error 后返工）：
--   1) 回调第一行先写 "§386 进入 <函数>"，前 20 次立刻刷盘；前 3 次每读一个参数前写 "读 <参数名>" 并刷盘。
--   2) 只读 FProperty 类型是 ObjectProperty 的参数（先 IsValid，再取全名）；Float / Int 等数值参数只取值；
--      StructProperty / InterfaceProperty / 数组 / Map / 未知类型一律不 :get()、不读字段、不调方法，只记类型名。
--   3) 回调里不调 GetOwner / GetInstigator / GetOuter；self / 挨打者 / 出手者只记引用 + 路径，入队，
--      下一帧由 E.hitsrcDrain（pbz_multi 的 ruleTick 调）交给 MP.hitsrcSink 再映射。
-- 规矩：钩子只装一次、装到游戏退出（UE4SS 运行中撤原生钩子会崩），所以换名单要重启游戏。
-- 候选函数（ScriptObjects 里能查到的 UFunction，详见报告）：
--   PBZCharacter:OnDamage（角色受击事件）、AttributeComponent:TakeDamage（伤害总入口）、
--   BulletAttackModule:DealDamageToAvatar / DealDamageCustom（子弹命中）、Damage_BPI:BPI_TakeDamage（可破坏物，兜底）。
--   两个 GetDamageSourceOwner getter 钩子已删（返回值在 pre 阶段未初始化，风险大）。
-- 【适配】RegisterHook("/Script/类:函数", 回调)；回调 varargs 是 RemoteUnrealParam（:get()）；UObject:IsValid / GetFullName / GetClass
do
    local flushLog = ctx.logFlush        -- main.lua 给：LOGBUF.flush（立刻落盘，崩了也不丢"进入 / 读参数"）
    local HS = {
        installed = false, off = false, probe = false, sink = nil,
        fns = {}, sig = {}, cand = {}, calls = 0, enter = {},
        errs = 0, logs = 0, logAt = 0, chkAt = 0, chkT = 0, netDir = "net", why = nil,
        list = {}, unknown = {}, defaulted = false, q = {}, drop = 0, stale = 0,
        ENTER_LOG = 20, READ_LOG = 3, QMAX = 64, QAGE = 2.0,
    }
    E.HS = HS
    HS.DEFAULT = "DealDamageToAvatar"
    HS.cand = {
        { name = "OnDamage",         path = "/Script/ProjectPBZ.PBZCharacter:OnDamage" },
        { name = "TakeDamage",       path = "/Script/SGameAttributes.AttributeComponent:TakeDamage" },
        { name = "DealDamageToAvatar", path = "/Script/SGameCombatSystem.BulletAttackModule:DealDamageToAvatar" },
        { name = "DealDamageCustom", path = "/Script/SGameCombatSystem.BulletAttackModule:DealDamageCustom" },
        { name = "BPI_TakeDamage",   path = "/Script/AkashaEffects.Damage_BPI:BPI_TakeDamage" },
    }
    local function flushNow()
        if flushLog then pcall(flushLog) end
    end
    local function candOf(name)
        for _, c in ipairs(HS.cand) do if c.name == name then return c end end
    end
    local function allNames()
        local a = {}
        for _, c in ipairs(HS.cand) do a[#a + 1] = c.name end
        return table.concat(a, " / ")
    end

    -- RemoteUnrealParam / LocalUnrealParam → 里面的值；UObject / 普通值原样返回
    local function uw(v)
        if v == nil then return nil end
        local ok, g = pcall(function() return v:get() end)
        if ok and g ~= nil then return g end
        return v
    end
    -- 读属性（UObject 的 UPROPERTY 走 obj[key]），读不到 nil；只对确认有效的对象用
    local function fld(o, k)
        if o == nil then return nil end
        local ok, v = pcall(function() return o[k] end)
        if ok then return uw(v) end
        return nil
    end
    -- 日志用：有效 UObject 给全名；失效对象 / 结构体表不碰 GetFullName
    local function descOf(o)
        o = uw(o)
        if o == nil then return "nil" end
        if valid(o) then
            local ok, f = pcall(function() return o:GetFullName() end)
            return ok and f or "?"
        end
        if type(o) == "table" then return "结构体/表" end
        return "<失效>"
    end
    -- 只给有效对象取路径；失效对象返回 nil（不调 GetFullName，§145）
    local function pathOfObj(o)
        if not valid(o) then return nil end
        local ok, f = pcall(function() return o:GetFullName() end)
        if not ok or f == nil then return nil end
        return f:match("^%S+ (.+)$") or f
    end
    -- 类名：只对有效对象；GetClass 属于"取类名"那一档，允许
    local function clsOf(o)
        if not valid(o) then return nil end
        local ok, c = pcall(function() return o:GetClass() end)
        if not (ok and c ~= nil) then return nil end
        local ok2, f = pcall(function() return c:GetFullName() end)
        return ok2 and f or nil
    end

    -- 参数读取白名单：只有对象 / 数值参数才 :get()；结构体 / 接口 / 容器 / 未知类型只记类型名
    local READ_OBJ = { ObjectProperty = true }
    local READ_NUM = { FloatProperty = true, DoubleProperty = true, IntProperty = true, Int64Property = true,
                       ByteProperty = true, Int8Property = true, Int16Property = true, UInt32Property = true }
    local DMG_K = { HPDamageValue = true, Damage = true, BaseDamage = true, UnmitigatedDamage = true,
                    MitigatedDamage = true, DamageAmount = true, DamageValue = true, FinalDamage = true }

    local function addSrc(list, v)
        v = uw(v)
        if not valid(v) then return end
        for _, x in ipairs(list) do
            if x == v or sameObj(x, v) then return end
        end
        list[#list + 1] = v
    end

    -- 一次钩子的全部处理：self + 每个参数 → 挨打者 / 出手候选 / 伤害值（只读白名单，见文件头）
    local function handle(name, hctx, nth, ...)
        local early = nth <= HS.ENTER_LOG      -- 前 20 次：进入 / 自身行都刷盘
        local trace = nth <= HS.READ_LOG       -- 前 3 次：读每个参数前写一行
        local function tracef(f, ...)
            if not trace then return end
            out(f, ...)
            flushNow()
        end

        -- 1) self：RegisterHook 给的函数接收者；必须先看有效，失效就不碰参数
        tracef("§386   读 self（%s）", name)
        local okS, self = pcall(function() return hctx:get() end)
        if not okS or self == nil then
            out("§386 跳过 %s：self 读不到（%s）", name, tostring(self))
            return
        end
        if not valid(self) then
            out("§386 跳过 %s：self 无效", name)
            return
        end
        local selfPath = pathOfObj(self)
        local selfCls = clsOf(self) or ""
        local selfIsComp = selfCls:find("Component", 1, true) ~= nil
        if early then
            out("§386   自身 %s：%s", name, tostring(selfPath or selfCls))
            flushNow()
        end

        local acc = { dmg = nil, victim = nil, vpath = nil, sources = {}, pdesc = {} }

        -- 2) 子弹命中模块：出手者记在模块自己的 LastOwnerAvatar（读属性，不调方法）；最先读，作为第一候选
        if name == "DealDamageToAvatar" or name == "DealDamageCustom" then
            tracef("§386   读 self.LastOwnerAvatar（属性）")
            local owner = fld(self, "LastOwnerAvatar")
            if valid(owner) then addSrc(acc.sources, owner) end
        end

        -- 3) 参数：只 :get() 白名单里的类型；结构体 / 接口 / 容器一律不读
        local n = select("#", ...)
        local params = { ... }                 -- 只放 RemoteUnrealParam 包装，不提前 :get()
        local sig = HS.sig[name]
        for i = 1, n do
            local meta = sig and sig[i]
            local pname = meta and meta.name or ("参数" .. i)
            local ptype = meta and meta.type or "?"
            local raw = params[i]
            if READ_OBJ[ptype] then
                tracef("§386   读 参数%d %s（%s）", i, pname, ptype)
                local ok, v = pcall(function() return raw:get() end)
                if not ok then
                    acc.pdesc[i] = pname .. "：读失败"
                elseif v == nil then
                    acc.pdesc[i] = pname .. "：nil"
                elseif not valid(v) then
                    acc.pdesc[i] = pname .. "：无效对象"
                    tracef("§386   参数%d %s 无效，跳过", i, pname)
                else
                    local p = pathOfObj(v)
                    acc.pdesc[i] = pname .. "：" .. tostring(p or "?")
                    -- DealDamageToAvatar / DealDamageCustom 的参数 1 = TargetAvatar（日志原文）
                    if i == 1 and (name == "DealDamageToAvatar" or name == "DealDamageCustom") and acc.victim == nil then
                        acc.victim, acc.vpath = v, p
                    end
                    -- 其余 UObject 参数只记路径，不当出手者：语义没确认（AttackerAttributes 可能是挨打方自己的组件，
                    -- 当来源会让 MP.hitSourcePid 把这一下记成"挨打者自己打自己"）
                end
            elseif READ_NUM[ptype] then
                tracef("§386   读 参数%d %s（%s）", i, pname, ptype)
                local ok, v = pcall(function() return raw:get() end)
                if ok and type(v) == "number" then
                    acc.pdesc[i] = pname .. "：" .. tostring(v)
                    if acc.dmg == nil and DMG_K[pname] then acc.dmg = v end
                else
                    acc.pdesc[i] = pname .. "：读失败"
                end
            else
                -- StructProperty / InterfaceProperty / Array / Map / 未知：这一轮只记类型名，不 :get()
                tracef("§386   跳过 参数%d %s（%s，不读）", i, pname, ptype)
                acc.pdesc[i] = pname .. "：" .. ptype .. "（不读）"
            end
        end

        -- 4) 挨打者：DealDamage* 用参数 1（TargetAvatar）；其余钩子 self 就是挨打者，
        --    AttributeComponent 的 self 是组件，下一帧在 MP.hitsrcSink 里才 GetOwner（回调里不调）
        if acc.victim == nil and name ~= "DealDamageToAvatar" and name ~= "DealDamageCustom" then
            acc.victim, acc.vpath = self, selfPath
        end

        -- 探针日志：限频（最短 0.05 秒一条）+ 前 60 条，之后每 200 条一条
        if HS.probe and (HS.logs < 60 or HS.logs % 200 == 0) then
            local t = os.clock()
            if t - HS.logAt >= 0.05 then
                HS.logAt = t
                HS.logs = HS.logs + 1
                local ps = {}
                for i = 1, math.min(n, 6) do ps[#ps + 1] = acc.pdesc[i] or "?" end
                out("§386 探针 %s：self=%s 挨打=%s 出手=%s 伤害=%s 参数%d（%s）", name,
                    descOf(self), descOf(acc.victim), descOf(acc.sources[1]), tostring(acc.dmg), n,
                    table.concat(ps, " / "))
            end
        end

        -- 5) 入队：回调里到此为止，不调 GetOwner / GetInstigator / GetOuter、不做 FindAllOf。
        --    下一帧 E.hitsrcDrain 再交给 MP.hitsrcSink 映射成玩家编号。
        if HS.sink then
            local q = HS.q
            if #q >= HS.QMAX then
                table.remove(q, 1)
                HS.drop = HS.drop + 1
            end
            q[#q + 1] = { fn = name, self = self, selfPath = selfPath, selfCls = selfCls,
                          selfIsComponent = selfIsComp, victim = acc.victim, victimPath = acc.vpath,
                          sources = acc.sources, dmg = acc.dmg, nth = nth, enq = os.clock() }
        end
    end

    local function netDirOf()
        if ctx.NET_DIR then return ctx.NET_DIR end
        if NET and NET.RULES_FILE then
            local d = tostring(NET.RULES_FILE):match("^(.*)[/\\][^/\\]+$")
            if d then return d end
        end
        return "net"
    end
    local function fileOn(name)
        local f = io.open(HS.netDir .. "/" .. name, "r")
        if f then f:close(); return true end
        return false
    end
    -- 读 hitsrc_probe.on 的内容（不存在 = nil）；内容就是钩子名单
    local function readOn()
        local f = io.open(HS.netDir .. "/hitsrc_probe.on", "r")
        if not f then return nil end
        local ok, text = pcall(f.read, f, "*a")
        f:close()
        return ok and tostring(text or "") or ""
    end
    -- 名单解析：一行一个短名（也认逗号 / 分号 / 空格分隔）；# 后面当注释；不认识的名字单独记下来
    local function parseNames(text)
        local want, unknown, seen = {}, {}, {}
        for line in tostring(text or ""):gmatch("[^\r\n]+") do
            line = line:gsub("^\239\187\191", ""):gsub("#.*$", "")
            for tok in line:gmatch("[^,%s;]+") do
                local found
                for _, c in ipairs(HS.cand) do
                    if c.name:lower() == tok:lower() then found = c.name; break end
                end
                if found then
                    if not seen[found] then seen[found] = true; want[#want + 1] = found end
                else
                    unknown[#unknown + 1] = tok
                end
            end
        end
        return want, unknown
    end
    -- 装钩子时反射一次函数参数（名字 + FProperty 类型名），只读、不调用。
    -- 之后回调按类型决定读不读：真实日志里的参数名只用来写日志 / 认 TargetAvatar / 伤害名。
    -- 【适配】UFunction:ForEachProperty + FProperty:GetClass():GetFName()
    local function fnParams(path)
        local ok, f = pcall(function() return StaticFindObject(path) end)
        if not (ok and valid(f)) then return nil end
        local ps = {}
        pcall(function()
            f:ForEachProperty(function(pr)
                local nm, t = "?", "?"
                pcall(function() nm = fnameStr(pr:GetFName()) end)
                pcall(function() t = fnameStr(pr:GetClass():GetFName()) end)
                ps[#ps + 1] = { name = nm, type = t }
            end)
        end)
        return ps
    end

    local function hitsrcCb(name)
        return function(hctx, ...)
            if not HS.installed or HS.off or not HS.probe then return end
            -- ① "进入"必须是第一行：写它之前不碰 hctx / 参数。前 20 次立刻刷盘，崩了也能看出是哪个钩子。
            local nth = (HS.enter[name] or 0) + 1
            HS.enter[name] = nth
            HS.calls = HS.calls + 1
            out("§386 进入 %s", name)
            if nth <= HS.ENTER_LOG then flushNow() end
            -- ② 开关文件最多 5 秒看一次（只看文件，不碰游戏对象）
            local t = os.time()
            if t ~= HS.chkAt then
                HS.chkAt = t
                if t - HS.chkT >= 5 then
                    HS.chkT = t
                    HS.off = fileOn("hitsrc_off.txt")
                    HS.probe = fileOn("hitsrc_probe.on")
                    HS.netDir = netDirOf()
                    -- 探针文件删了 / off 文件出现：告诉多人那边整套停（退回旧猜测）
                    if (HS.off or not HS.probe) and not HS.offTold then
                        HS.offTold = true
                        if HS.sink then pcall(HS.sink, { off = true }) end
                    elseif not HS.off and HS.probe then
                        HS.offTold = nil
                    end
                end
            end
            if HS.off or not HS.probe then return end
            -- ③ 再处理 self / 参数（handle 里只读白名单，见文件头）
            local ok, err = pcall(handle, name, hctx, nth, ...)
            if not ok and HS.errs < 20 then
                HS.errs = HS.errs + 1
                out("!! §386 钩子 %s 回调出错：%s", name, tostring(err))
            end
        end
    end

    -- 装钩子（只装一次；装到游戏退出）。默认关：net/hitsrc_probe.on 存在才挂（它同时也是探针明细开关）；
    -- net/hitsrc_off.txt 存在时即使有 probe.on 也不挂。返回 是否生效, 说明
    function E.hitsrcInstall(opts)
        opts = opts or {}
        if opts.sink then HS.sink = opts.sink end
        HS.netDir = opts.netDir or netDirOf()
        HS.off = fileOn("hitsrc_off.txt")
        local text = readOn()
        HS.probe = text ~= nil
        if HS.off then return false, "hitsrc_off.txt" end
        if not HS.probe then return false, "没有 hitsrc_probe.on（默认关）" end
        if HS.installed then
            return (HS.got or 0) > 0, HS.why
        end
        if type(RegisterHook) ~= "function" then
            HS.why = "没有 RegisterHook"
            return false, HS.why
        end
        local want, unknown = parseNames(text)
        HS.unknown = unknown
        HS.defaulted = (#want == 0)
        if HS.defaulted then want = { HS.DEFAULT } end       -- 空文件 / 只有注释 = 只挂最稳的那个
        if #unknown > 0 then
            out("!! §386 钩子名单不认识：%s（候选只有 %s）", table.concat(unknown, "、"), allNames())
        end
        HS.list = want
        out("§386 钩子名单：%s（%s）", table.concat(want, " / "),
            HS.defaulted and "空文件 → 默认只挂 " .. HS.DEFAULT or "按 hitsrc_probe.on 的内容")
        local got, fails = 0, {}
        for _, name in ipairs(want) do
            local c = candOf(name)
            if c and not HS.fns[c.name] then
                local ps = fnParams(c.path)
                HS.sig[c.name] = ps
                if ps and #ps > 0 then
                    local a = {}
                    for _, p in ipairs(ps) do a[#a + 1] = p.name .. ":" .. p.type end
                    out("§386 候选 %s 参数 %d 个：%s", c.name, #ps, table.concat(a, ", "))
                else
                    out("!! §386 候选 %s 反射不到签名：回调只记进入，不读参数", c.name)
                end
                local ok, err = pcall(function() return RegisterHook(c.path, hitsrcCb(c.name)) end)
                if ok then
                    HS.fns[c.name] = true
                    got = got + 1
                else
                    fails[#fails + 1] = c.name .. "（" .. tostring(err):sub(1, 60) .. "）"
                end
            end
        end
        HS.installed = got > 0
        HS.got = got
        HS.why = string.format("%d/%d 个钩子%s", got, #want,
            #fails > 0 and ("；没挂上 " .. table.concat(fails, "、")) or "")
        out("§386 伤害出手者：%s（%s；%s）", got > 0 and "已挂" or "一个都没挂上", HS.why,
            HS.off and "hitsrc_off.txt 关着" or (HS.probe and "探针开" or "探针关"))
        return got > 0, HS.why
    end
    -- 下一帧（pbz_multi 的 ruleTick）调用：把回调里记下的记录交给 MP.hitsrcSink 再映射。
    -- GetOwner / GetInstigator / GetOuter 只会在这一侧（正常逻辑）发生，不在钩子回调里。
    function E.hitsrcDrain()
        local q = HS.q
        if #q == 0 then return 0 end
        HS.q = {}
        local n = 0
        local nowC = os.clock()
        for _, rec in ipairs(q) do
            -- 钩子可能在不联机时响、记录一直排到下次进房：太旧的丢掉，别把几分钟前的一下当成刚打中
            if rec.enq and nowC - rec.enq > HS.QAGE then
                HS.stale = HS.stale + 1
            elseif HS.sink then
                local ok, err = pcall(HS.sink, rec)
                if ok then
                    n = n + 1
                elseif HS.errs < 30 then
                    HS.errs = HS.errs + 1
                    out("!! §386 回调转交失败（%s）：%s", tostring(rec.fn), tostring(err))
                end
            end
        end
        return n
    end
    function E.hitsrcInfo()
        return { installed = HS.installed, off = HS.off, probe = HS.probe, why = HS.why, calls = HS.calls,
                 hooked = HS.fns, logs = HS.logs, list = HS.list, unknown = HS.unknown,
                 defaulted = HS.defaulted, sig = HS.sig, enter = HS.enter, queued = #HS.q, drop = HS.drop,
                 stale = HS.stale, cand = HS.cand }
    end
end

-- ============================================================ 地图名

-- 【适配】Actor:GetWorld() 的短名（= 地图名，双方比对是不是同一张图）
local function mapName(actor)
    local ok, w = pcall(function() return actor:GetWorld() end)
    return ok and (shortName(full(w)) or "?") or "?"
end

-- ============================================================ 动画：收招（Montage_Stop）

-- "收招"：把当前正在播的动作（攻击）淡出 0.3 秒中断掉。
-- 用户建议（v0.9.1）：没有真正的"被弹开"动作时，用收招代替受击硬直。中断攻击动作也会结束这一刀的技能和伤害判定
-- 【适配】AnimInstance:Montage_Stop(0.3, 当前蒙太奇)
function E.retract(actor)
    local m = rawProp(actor, "Mesh")
    if not valid(m) then return nil end
    local okA, an = pcall(function() return m:GetAnimInstance() end)
    if not (okA and valid(an)) then return nil end
    local okM, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if not (okM and valid(mt)) then return "（没有正在播的动作）" end
    local name = shortName(full(mt))
    local ok = pcall(function() an:Montage_Stop(0.3, mt) end)
    return ok and name or nil
end

-- v0.23.1 立刻停招（不淡出）：淡出的那 0.3 秒里招式的伤害窗口还在，22:44:16 替身播了受击，下一秒那刀照样砍中玩家。
-- 返回停掉的动作名；没有正在播的动作返回 nil
-- 【适配】AnimInstance:Montage_Stop(0.0, 当前蒙太奇)
local function cutMontage(actor)
    local m = rawProp(actor, "Mesh")
    if not valid(m) then return nil end
    local okA, an = pcall(function() return m:GetAnimInstance() end)
    if not (okA and valid(an)) then return nil end
    local okM, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if not (okM and valid(mt)) then return nil end
    local name = shortName(full(mt))
    local ok = pcall(function() an:Montage_Stop(0.0, mt) end)
    return ok and name or nil
end

-- ============================================================ 追帧（v0.27.0，docs/LATENCY_DESIGN.md §5）

-- 角色当前在播的蒙太奇：返回 AnimInstance, 蒙太奇, 短名, 当前位置（秒）；没有返回 nil
-- 【适配】Mesh:GetAnimInstance():GetCurrentActiveMontage() + Montage_GetPosition(蒙太奇)
local function activeMontage(actor)
    local m = rawProp(actor, "Mesh")
    if not valid(m) then return nil end
    local okA, an = pcall(function() return m:GetAnimInstance() end)
    if not (okA and valid(an)) then return nil end
    local okM, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if not (okM and valid(mt)) then return nil end
    local okP, pos = pcall(function() return an:Montage_GetPosition(mt) end)
    return an, mt, shortName(full(mt)) or "?", (okP and type(pos) == "number") and pos or nil
end

-- 12-02 诊断：临时动作（/Engine/Transient.AnimMontage_数字 = 游戏拿一段普通动画现场包出来的动作）原本是哪段动画。
-- 返回 { len = 时长秒, parts = { "槽名:动画路径", ... } }；读不到返回 nil, 原因
-- 【适配】UAnimMontage.SlotAnimTracks[].SlotName / AnimTrack.AnimSegments[].AnimReference，GetPlayLength()
local function montageSources(mt)
    if not valid(mt) then return nil, "no montage" end
    local res = { parts = {}, seqs = {} }      -- seqs = { {path = 原始动画路径, slot = 槽名}, ... }，12-02 怪物同步改发它
    pcall(function() res.len = mt:GetPlayLength() end)
    local okT = eachArr(rawProp(mt, "SlotAnimTracks"), function(_, tr)
        local slot = fnameStr(rawProp(tr, "SlotName"))
        eachArr(rawProp(rawProp(tr, "AnimTrack"), "AnimSegments"), function(_, seg)
            local r = rawProp(seg, "AnimReference")
            res.parts[#res.parts + 1] = tostring(slot) .. ":" .. (valid(r) and (full(r) or "?") or "?")
            if valid(r) then res.seqs[#res.seqs + 1] = { path = pathOf(r), slot = slot } end
        end)
    end)
    if not okT then return nil, "SlotAnimTracks unreadable" end
    return res
end

-- 12-02：把一段普通动画（AnimSequence）按游戏自己的做法现场包成临时动作在 actor 身上播（= 主人那台那只怪的临时动作）。
-- 返回 临时动作对象 / nil, 原因
-- 【适配】AnimInstance:PlaySlotAnimationAsDynamicMontage(动画, 槽名, 淡入, 淡出, 速率, 循环次数, 淡出触发时间, 起始时间)
local function playSeqOn(actor, seq, slot)
    local m = rawProp(actor, "Mesh")
    if not valid(m) then return nil, "no mesh" end
    local okA, an = pcall(function() return m:GetAnimInstance() end)
    if not (okA and valid(an)) then return nil, "no anim instance" end
    local ok, r = pcall(function()
        return an:PlaySlotAnimationAsDynamicMontage(seq, FName(slot or "DefaultSlot"), 0.25, 0.25, 1.0, 1, -1.0, 0.0)
    end)
    if ok and valid(r) then return r end
    return nil, ok and "returned nil" or tostring(r)
end

-- 当前蒙太奇往后跳到 pos 秒。返回 是否成功, 短名, 跳之前的位置
-- 【适配】AnimInstance:Montage_SetPosition(蒙太奇, 秒)
function E.montageSetPos(actor, pos)
    local an, mt, name, cur = activeMontage(actor)
    if not an then return false, nil, nil end
    local ok = pcall(function() an:Montage_SetPosition(mt, pos) end)
    return ok, name, cur
end

-- 当前蒙太奇的通知（AnimNotify / AnimNotifyState）：{ {cls=类短名, t=开始秒, d=持续秒}, ... }，按开始时间排序；读不到返回 nil
-- 时间：FAnimNotifyEvent 继承 FAnimLinkableElement，LinkMethod 0 = Absolute（LinkValue 就是蒙太奇时间），
-- 其他 = 相对所在片段（SegmentBeginTime + LinkValue）；再加 TriggerTimeOffset。实机还没验证过这几个字段读不读得到
-- 读的字段：Notify / NotifyStateClass / LinkMethod / LinkValue / SegmentBeginTime / TriggerTimeOffset / Duration
-- 【适配】UAnimMontage.Notifies（TArray<FAnimNotifyEvent>）
function E.montageNotifies(actor)
    local _, mt, name = activeMontage(actor)
    if not mt then return nil end
    local arr = rawProp(mt, "Notifies")
    if arr == nil then return nil, name end
    local list, num = {}, nil
    pcall(function() num = arr:GetArrayNum() end)
    local okIter = eachArr(arr, function(_, ev)
        local cls
        local st = rawProp(ev, "NotifyStateClass")
        if valid(st) then cls = shortName(full(st)) else
            local n = rawProp(ev, "Notify")
            if valid(n) then cls = shortName(full(n)) end
        end
        local lm = tonumber(rawProp(ev, "LinkMethod")) or 0
        local lv = tonumber(rawProp(ev, "LinkValue")) or 0
        local sb = tonumber(rawProp(ev, "SegmentBeginTime")) or 0
        local t = (lm == 0 and lv or sb + lv) + (tonumber(rawProp(ev, "TriggerTimeOffset")) or 0)
        list[#list + 1] = { cls = cls or "?", t = t, d = tonumber(rawProp(ev, "Duration")) or 0, state = valid(st) }
    end)
    table.sort(list, function(a, b) return a.t < b.t end)
    return list, name, { num = num, ok = okIter }      -- 诊断：§78.1 实机全是空列表，要分清是数组本来就空还是遍历失败
end

-- ============================================================ 锁定（v0.23.3）

-- 这个角色锁定着谁（硬锁定；软锁定不算）。没锁 / 读不到返回 nil；第二个返回值 = 从哪读到的
-- §132（2026-11-07 用户："我锁定他了，但是我的枪打不到他，他的也打不到我"）：真人对战里收到的 lk 一直是 0；
-- 日志里"对方锁定着你"全是假对手发的（它永远发 lk=1），真人锁定从没验证过。§119 实测看到你锁替身时目标存在你的
-- 瞄准组件（Targeting Component.LockTarget = 替身的 CharacterMesh0）——GetLockingTarget 读不到时问瞄准组件
-- 【适配】PBZCharacter:GetLockingTarget(bIgnoreSoftLocking = true)（v0.9.10 锁定探针，§19.15）；TargetingComponent:HasLockTarget()
function E.lockingTarget(actor)
    if not valid(actor) then return nil end
    local ok, t = pcall(function() return actor:GetLockingTarget(true) end)
    if ok and valid(t) then return t, "GetLockingTarget" end
    local tc = LO.targetingComp(actor)
    if tc then
        local okH, has = pcall(function() return tc:HasLockTarget() end)
        if okH and has == true then return tc, "瞄准组件" end
    end
    return nil
end

-- 11-15 实测（多人房锁定了对手，Boss 血条一直不出）：GetLockingTarget 读不到时 lockingTarget 退回的是瞄准组件本身（只能说明"锁着"），
-- 认不出锁的是谁。这里再读瞄准组件的 LockTarget（ComponentSocket{Component, SocketName}，Component = 对方身上的锁定点），取它的 Owner = 被锁的角色
-- 【适配】TargetingComponent.LockTarget.Component:GetOwner()
function E.lockTargetActor(actor)
    local t, from = E.lockingTarget(actor)
    if not t then return nil end
    if from ~= "瞄准组件" then return t end
    local okV, comp = pcall(function() local v = t.LockTarget; return v and v.Component end)
    if okV and valid(comp) then
        local okO, o = pcall(function() return comp:GetOwner() end)
        if okO and valid(o) then return o end
    end
    return nil
end

-- 把角色的锁定目标设成 target（替身没有锁定系统在管，让它的招式像对方那样追着你打）。返回是否写成功
-- 【适配】角色的 LockTargetActor / TrueLockTargetActor 属性（§19.15 探针里列出的玩家锁定字段）
local function setLockTarget(actor, target)
    if not valid(actor) then return false end
    local ok1 = pcall(function() actor.LockTargetActor = target end)
    local ok2 = pcall(function() actor.TrueLockTargetActor = target end)
    return ok1 or ok2
end

-- 角色当前朝向（度）
-- 【适配】Actor:K2_GetActorRotation().Yaw
local function yawOf(actor)
    local ok, r = pcall(function() return actor:K2_GetActorRotation() end)
    return (ok and r and type(r.Yaw) == "number") and r.Yaw or nil
end

-- ============================================================ 角色状态组件

-- 【适配】角色的 Actor State Component（ActorStateComponent）
function E.stateComp(actor) return valid(actor) and rawProp(actor, "Actor State Component") or nil end

-- ============================================================ 技能列表（ASC.ActivatableAbilities）

-- 【适配】ASC.ActivatableAbilities.Items[i].Ability:GetClass() → { name, cls } 列表
abilitiesOf = function(actor)
    local asc = ascOf(actor)
    if not valid(asc) then return nil end
    local list = {}
    local cont = rawProp(asc, "ActivatableAbilities")
    local items = cont and rawProp(cont, "Items")
    local ok = eachArr(items, function(_, spec)
        local ab = rawProp(spec, "Ability")
        if valid(ab) then
            local okC, cls = pcall(function() return ab:GetClass() end)
            if okC and valid(cls) then
                list[#list + 1] = { name = E.objectShortName(cls) or full(cls), cls = cls }
            end
        end
    end)
    if not ok then out("  !! 遍历 ActivatableAbilities.Items 失败 (%s)", type(items)) end
    return list
end

-- ============================================================ 防暗杀 / 锁血：GE_LockHealth（v0.9.21–v0.9.25）

local NO_STEALTH_TAGS = { "CharacterState.Forbid.StealthExecuteTarget", "AI.State.Combat", "CharacterState.CanNotBeExecuted" }

-- 【适配】ASC:HasMatchingGameplayTag 查 NO_STEALTH_TAGS 三个标签（日志用）
local function tagReport(actor)
    local asc = ascOf(actor)
    local parts = {}
    for _, t in ipairs(NO_STEALTH_TAGS) do
        local ok, h = pcall(function() return asc:HasMatchingGameplayTag({ TagName = FName(t) }) end)
        parts[#parts + 1] = t:match("[^.]+$") .. "=" .. (ok and tostring(h) or "?")
    end
    return table.concat(parts, " ")
end

-- v0.9.22 实测：GE_LockHealth 不在内存，旧版 LoadAsset 失败被 pcall 静默吞掉。
-- v0.9.23：多个候选（都挂 CanNotBeExecuted）× 多种路径写法，每一步都记日志
local GE_CANDIDATES = {
    "/PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealth",
    "/PBZCombatAsset/ActorData/Players/Hun/Weapon/HeiMoShang/GE_Hun_Climax_LockHealth",
    "/PBZCombatAsset/ActorData/Mobs/045_JingYe/GE_JingYe_LockHealth",
    "/PBZCombatAsset/ActorData/Mobs/077_LengTu/GameplayEffect/GE_LengTu_LockHealth",
}
-- 【适配】GE_LockHealth 类：先 StaticFindObject，不在内存就 LoadAsset（几个候选路径，v0.9.23）
local function geLockHealthClass()
    for _, pkg in ipairs(GE_CANDIDATES) do
        local name = pkg:match("([^/]+)$")
        local clsPath = pkg .. "." .. name .. "_C"
        out("  [步骤] StaticFindObject(%s)", clsPath)
        local cls = StaticFindObject(clsPath)
        out("    -> %s", valid(cls) and "找到" or "没有")
        if valid(cls) then return cls, name .. " 已在内存" end
    end
    out("  LoadAsset 类型=%s", type(LoadAsset))
    if type(LoadAsset) ~= "function" then return nil, "没有 LoadAsset" end
    for _, pkg in ipairs(GE_CANDIDATES) do
        local name = pkg:match("([^/]+)$")
        local clsPath = pkg .. "." .. name .. "_C"
        for _, arg in ipairs({ clsPath, pkg .. "." .. name, pkg }) do
            out("  [步骤] LoadAsset(%s)", arg)
            local ok, r = pcall(function() return LoadAsset(arg) end)
            out("  LoadAsset(%s) -> %s %s", arg, ok and "成功" or "失败", ok and anyToStr(r) or tostring(r))
            local cls = StaticFindObject(clsPath)
            if valid(cls) then return cls, name .. " LoadAsset 加载" end
            if ok and valid(r) and tostring(pathOf(r)):find("_C$") then return r, name .. " LoadAsset 返回" end
        end
    end
    return nil, "找不到"
end

-- 【适配】给替身 ASC:BP_ApplyGameplayEffectToSelf(GE_LockHealth, 1.0, {})（挂 CanNotBeExecuted + Health_Min，v0.9.24）
function E.noStealthByGE(pup, why)
    pup = pup or puppet()
    if not valid(pup) then out("!! 先按 F12 造替身"); return false end
    local asc = ascOf(pup)
    out("== 方案 B 开始（%s）==", why or "")
    local cls, how = geLockHealthClass()
    out("== 方案 B：施加 GE_LockHealth（%s）== 效果类 %s（%s）；之前 %s；Health_Min=%s",
        why or "", cls and short(pathOf(cls)) or "<无>", how, tagReport(pup), tostring(attrOf(pup, "Health_Min")))
    if not cls then return false end
    out("  [步骤] BP_ApplyGameplayEffectToSelf(GE_LockHealth, 1.0, 空上下文)")
    local ok, r = pcall(function() return asc:BP_ApplyGameplayEffectToSelf(cls, 1.0, {}) end)
    out("  调用%s，返回 %s", ok and "成功" or ("失败 " .. tostring(r)), anyToStr(r))
    out("  之后 %s；Health_Min=%s", tagReport(pup), tostring(attrOf(pup, "Health_Min")))
    return ok and type(r) == "table" and r.bPassedFiltersAndWasExecuted == true
end

return mapName, cutMontage, activeMontage, montageSources, playSeqOn, setLockTarget, yawOf, NO_STEALTH_TAGS, tagReport, GE_CANDIDATES, geLockHealthClass, abilitiesOf
end
