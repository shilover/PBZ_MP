-- PBZ_MP 游戏适配层（v0.23.0 从 main.lua 原样搬出来，HANDOVER §59）
-- 这里放"直接调游戏"的代码：找玩家 / 替身、属性集（血量 / 杀气 / 攻击侧属性）、ASC 技能与 GameplayEffect、阵营、
-- 动画蒙太奇、武器组件 / 影之武装、替身生成 / 藏起、地图名、对局锁血。网络、对局流程、UI、面板都留在 main.lua。
-- 思路参考 Phantom Pact（pbz.lua 当适配层、coop.lua 通过 api.game.xxx 调）；它没有 LICENSE，只借结构，没有抄代码。
--
-- 用法（main.lua）：local G = require("pbz_game")({ out = out, ST = ST, NET = NET, MATCH = MATCH, PLACE_DIST = PLACE_DIST })
--   返回表 G 里是下面的函数（原名不变）；G.LO 是武器 / GAS 的几个 LO.xxx（main.lua 再挂回自己的 LO 表）。
--   ST / NET / MATCH 是 main.lua 的状态表，同一张表传进来，读写的字段和搬家前完全一样：缓存（setCache、ascCache、tagFn、
--   brakeSaved、MATCH.healPath / bp …）、替身（createPuppet / removePuppet 设 secondPC / secondPawn / pupWeapon / npcStore）、
--   换装后作废技能缓存（ST.abMapKey、NET.sub）、对局锁血（MATCH.lock）。
-- 每个函数上面一行【适配】注释写它用到的游戏类 / 字段；函数体与 v0.20.0 main.lua 逐字相同（只改了所在文件）。
-- 技能路径表 pbz_abilities.lua 不动，只在 LO.index 里 require。

local UEHelpers = require("UEHelpers")

return function(ctx)
local out, ST, NET, MATCH, PLACE_DIST = ctx.out, ctx.ST, ctx.NET, ctx.MATCH, ctx.PLACE_DIST
local LO = {}               -- 武器组件 / GAS 那几个函数原来挂在 main.lua 的 LO 表上，函数体里仍写 LO.xxx
local abilityField          -- §92 才定义（技能 CDO / 实例上的字段，§245 Snap 读 Min Snap Range 用），先声明
local E = {}                -- 只给导出表用的函数挂在这（顶层局部变量快到 Lua 上限 200，§173.12 / HANDOVER）
local montageMap = nil      -- 蒙太奇 名字→资产 缓存（montageByName 建）
local abilitiesOf           -- 前置声明：定义在下面"技能列表"段

-- ============================================================ UObject 小工具（UE4SS 对象：GetFullName / IsValid / 属性读取 / TArray 遍历）

-- §145 2026-11-07 16:28:53 崩溃（和 11-05 09:07:34 同一处 PBZ.exe+0x144c660）：对已销毁的对象调 GetFullName，UE4SS 去读
-- 它的类指针 → 访问违例，外面的 pcall 接不住（不是 Lua 错误）。调 GetFullName 前先问 IsValid（查 GUObjectArray，不读类指针）。
-- 只有 IsValid 明确返回 false 才算失效：结构体 / 属性 / RemoteUnrealParam 这类没有 IsValid 的包装照旧走 GetFullName
-- 【适配】UObject:IsValid() == false
local function dead(o)
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v == false
end

-- 【适配】UObject:GetFullName()（失效对象返回 <invalid>）
local function full(o)
    if o == nil then return "<nil>" end
    if dead(o) then return "<invalid>" end
    local ok, r = pcall(function() return o:GetFullName() end)
    if ok and r ~= nil then return r end
    return "<invalid>"
end

-- 去掉类名前缀，只留对象路径
-- 【适配】full() 去掉类名前缀，只留对象路径（缓存键都用它）
local function pathOf(o)
    local f = full(o)
    return f:match("^%S+ (.+)$") or f
end

-- 【适配】UObject:IsValid()，pcall 包住
local function valid(o)
    if o == nil then return false end
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v == true
end

-- 【适配】pcall 包一层，失败写日志返回 nil
local function try(desc, fn, ...)
    local ok, r = pcall(fn, ...)
    if not ok then
        out("  !! %s -> %s", desc, tostring(r))
        return nil
    end
    return r
end

-- 【适配】obj[key] 读 UPROPERTY（读不到返回 nil，不抛错）
local function rawProp(obj, key)
    if obj == nil then return nil end
    local ok, v = pcall(function() return obj[key] end)
    if ok then return v end
    return nil
end

-- 【适配】路径最后一段（类名 / 资产名）
local function shortName(n)
    if not n then return nil end
    return n:match("([^%.]+)$")
end

-- 【适配】PersistentLevel 之后的部分，日志用
local function short(o)
    local s = type(o) == "string" and o or pathOf(o)
    return s:match("PersistentLevel%.(.+)$") or s
end

-- 【适配】按 GetFullName 比较两个 UObject 是不是同一个
local function sameObj(a, b)
    if a == nil or b == nil or dead(a) or dead(b) then return false end     -- §145 失效对象不调 GetFullName
    local ok1, x = pcall(function() return a:GetFullName() end)
    local ok2, y = pcall(function() return b:GetFullName() end)
    return ok1 and ok2 and x ~= nil and x == y
end

-- 【适配】FName / FText:ToString()
local function fnameStr(n)
    if n == nil then return "nil" end
    local ok, s = pcall(function() return n:ToString() end)
    if ok and s ~= nil then return tostring(s) end
    return tostring(n)
end

-- 遍历 TArray（userdata 用 ForEach，Lua table 用 ipairs）
-- 【适配】TArray:ForEach（元素 :get()），Lua 表走 ipairs
local function eachArr(arr, fn)
    if arr == nil then return false end
    if type(arr) == "table" then
        for i, v in ipairs(arr) do fn(i, v) end
        return true
    end
    local ok = pcall(function()
        arr:ForEach(function(i, e)
            local v = e
            pcall(function() v = e:get() end)
            fn(i, v)
        end)
    end)
    return ok
end

-- ============================================================ 身份：谁是玩家1、谁是替身

-- 旧版用 UEHelpers.GetPlayerController()，它返回 FindAllOf 的第一个本地控制器；
-- CreatePlayer 之后有两个本地控制器，顺序不固定，"玩家1"会在两个角色之间跳。

-- 【适配】FindAllOf("PlayerController") 里 IsLocalPlayerController() 且有 Pawn、不是替身控制器的那个
local function getP1PC()
    if valid(ST.p1pc) and not sameObj(ST.p1pc, ST.secondPC) then return ST.p1pc end
    ST.p1pc = nil
    local pcs = FindAllOf("PlayerController")
    if not pcs then return nil end
    for _, pc in pairs(pcs) do
        if valid(pc) and not sameObj(pc, ST.secondPC) then
            local ok, isLocal = pcall(function() return pc:IsLocalPlayerController() end)
            if ok and isLocal and valid(rawProp(pc, "Pawn")) then
                ST.p1pc = pc
                return pc
            end
        end
    end
    return nil
end

-- 【适配】玩家1 控制器的 Pawn
local function getP1()
    local pc = getP1PC()
    if not pc then return nil end
    local p = rawProp(pc, "Pawn")
    if valid(p) then return p end
    return nil
end

-- 【适配】替身：ST.secondPC.Pawn / ST.secondPawn（v0.13.0 起是 SpawnActor + AIController）
local function puppet()
    if valid(ST.secondPC) then
        local p = rawProp(ST.secondPC, "Pawn")
        if valid(p) then ST.secondPawn = p end
    end
    if valid(ST.secondPawn) then return ST.secondPawn end
    return nil
end

-- 【适配】UEHelpers.GetGameplayStatics()（GameplayStatics 默认对象）
local function gstat()
    if not valid(ST.gs) then ST.gs = UEHelpers.GetGameplayStatics() end
    return ST.gs
end

-- 墙钟时间（秒）。os.clock 是 CPU 时间，多线程下会比真实时间快，不能用
-- §116 GetRealTimeSeconds 是"这张地图加载以来"的秒数，换地图从 0 重算（2026-11-06 16:36 实测：客机"前往主机所在地图"后，
-- 换图前定下的 3 秒提示按新地图的时钟算成还剩 670 秒，"Q317 加入了你的房间"在断开后还挂了十来分钟）。
-- 倒退超过 1 秒就把旧地图走过的时间并进 nowBase，返回值一直往前走；不换图时和原来完全一样
local nowBase, nowLast = 0, nil
-- 【适配】GameplayStatics:GetRealTimeSeconds(玩家1控制器) + 换图归零补偿，拿不到用 os.time
local function now()
    local pc = getP1PC()
    if pc then
        local ok, t = pcall(function() return gstat():GetRealTimeSeconds(pc) end)
        if ok and type(t) == "number" then
            if nowLast and t < nowLast - 1.0 then nowBase = nowBase + nowLast end
            nowLast = t
            return nowBase + t
        end
    end
    return os.time()
end

-- 【适配】角色的 AttributeSetBase 属性（PBZ 的 BasicAttributeSet），没有就 FindAllOf("BasicAttributeSet") 按 GetOuter 找
local function attrSetOf(actor)
    if not valid(actor) then return nil end
    local key = pathOf(actor)
    local c = ST.setCache[key]
    if c and valid(c.set) then return c.set, c.how end

    local set, how = rawProp(actor, "AttributeSetBase"), "prop"
    if not valid(set) then
        set, how = nil, "outer"
        local all = FindAllOf("BasicAttributeSet")
        if all then
            for _, s in pairs(all) do
                if valid(s) then
                    local okO, o = pcall(function() return s:GetOuter() end)
                    if okO and sameObj(o, actor) then set = s; break end
                end
            end
        end
    end
    if not valid(set) then return nil end

    -- 复核：属性集路径必须挂在这个角色下面，否则宁可读不到
    local sp = pathOf(set)
    if sp:sub(1, #key + 1) ~= key .. "." then
        out("!! 属性集不属于目标：%s  vs  %s", short(sp), short(key))
        return nil
    end
    ST.setCache[key] = { set = set, how = how }
    out("属性集锁定 [%s] -> %s (%s)", short(key), short(sp), how)
    return set, how
end

-- 【适配】属性集里的 FGameplayAttributeData：CurrentValue / BaseValue（Health、Shachi、Health_Max、Amplification_* …）
local function attrOf(actor, name)
    local set = attrSetOf(actor)
    if not set then return nil end
    local a = rawProp(set, name)
    if a == nil then return nil end
    return rawProp(a, "CurrentValue"), rawProp(a, "BaseValue")
end

-- 【适配】属性 Health
local function hpOf(actor) return attrOf(actor, "Health") end

-- 属性集里能读到的全部属性名（v0.27.1 找大招用的资源，HANDOVER §78.6）：先按反射列（属性集类和父类的 ForEachProperty，
-- 值带 CurrentValue 的才算），列不出来就试一串猜的名字。名单按第一次的结果缓存（玩家和替身是同一个属性集类）
local ATTR_GUESS = { "Health", "Health_Max", "Shachi", "Shachi_Max", "Infliction", "Infliction_Max", "Anger", "Anger_Max",
                     "Energy", "Energy_Max", "Rage", "Rage_Max", "Ultimate", "Ultimate_Max", "UltimateEnergy", "SpecialEnergy",
                     "Spirit", "Spirit_Max", "Soul", "Soul_Max", "Power", "Power_Max", "Focus", "Focus_Max", "Burst", "Burst_Max" }
-- 【适配】属性集 UClass:ForEachProperty / GetSuperStruct 反射列属性名；返回 { {name, cur, base}, ... }, 名单来源
local function attrAll(actor)
    local set = attrSetOf(actor)
    if not set then return nil end
    if not ST.attrNames then
        local names, seen = {}, {}
        local okC, cls = pcall(function() return set:GetClass() end)
        for _ = 1, 8 do
            if not (okC and valid(cls)) then break end
            pcall(function()
                cls:ForEachProperty(function(p)
                    local n = fnameStr(p:GetFName())
                    local a = rawProp(set, n)
                    if not seen[n] and type(a) == "userdata" and type(rawProp(a, "CurrentValue")) == "number" then
                        seen[n] = true
                        names[#names + 1] = n
                    end
                end)
            end)
            okC, cls = pcall(function() return cls:GetSuperStruct() end)
        end
        local how = "反射"
        if #names == 0 then
            how = "猜名字"
            for _, n in ipairs(ATTR_GUESS) do
                if type(rawProp(rawProp(set, n), "CurrentValue")) == "number" then names[#names + 1] = n end
            end
        end
        ST.attrNames, ST.attrHow = names, how
    end
    local list = {}
    for _, n in ipairs(ST.attrNames) do
        local c, b = attrOf(actor, n)
        list[#list + 1] = { name = n, cur = c, base = b }
    end
    return list, ST.attrHow
end

-- v0.9.0 实测：原先定义在替身段（文件靠后），网络代码校正替身血量时调用它变成调用全局 nil，每帧报错打断判定和发包
-- 【适配】同时写属性的 BaseValue 和 CurrentValue（绕过 GAS 通知，血条可能不刷新，v0.10.5）
local function setAttr(actor, name, v)
    local set = attrSetOf(actor)
    local a = set and rawProp(set, name)
    if a == nil then return false end
    local ok1 = pcall(function() a.BaseValue = v end)
    local ok2 = pcall(function() a.CurrentValue = v end)
    return ok1 and ok2
end

-- 【适配】只写属性的 BaseValue（当前值不动，游戏下次重算时 = 基础值 × 身上效果）
-- 【适配】只写属性的 CurrentValue（基础值不动）
function E.setAttrCur(actor, name, v)
    local set = attrSetOf(actor)
    local a = set and rawProp(set, name)
    if a == nil then return false end
    return (pcall(function() a.CurrentValue = v end))
end
-- 【适配】只写属性的 BaseValue（当前值不动）
function E.setAttrBase(actor, name, v)
    local set = attrSetOf(actor)
    local a = set and rawProp(set, name)
    if a == nil then return false end
    return (pcall(function() a.BaseValue = v end))
end

-- 【适配】角色的 AbilitySystemComponent 属性，没有就 FindAllOf("AbilitySystemComponent") 按 GetOwner 找
local function ascOf(actor)
    if not valid(actor) then return nil end
    local key = pathOf(actor)
    local c = ST.ascCache[key]
    if valid(c) then return c end
    local asc = rawProp(actor, "AbilitySystemComponent")
    if not valid(asc) then
        asc = nil
        local all = FindAllOf("AbilitySystemComponent")
        if all then
            for _, a in pairs(all) do
                if valid(a) then
                    local ok, o = pcall(function() return a:GetOwner() end)
                    if ok and sameObj(o, actor) then asc = a; break end
                end
            end
        end
    end
    if valid(asc) then ST.ascCache[key] = asc end
    return asc
end

-- 【适配】角色的 FactionComponent（没有就 FindAllOf 按 GetOwner 找）
local function factionComp(actor)
    if not valid(actor) then return nil end
    local fc = rawProp(actor, "FactionComponent")
    if valid(fc) then return fc end
    local all = FindAllOf("FactionComponent")
    if all then
        for _, c in pairs(all) do
            if valid(c) then
                local ok, o = pcall(function() return c:GetOwner() end)
                if ok and sameObj(o, actor) then return c end
            end
        end
    end
    return nil
end

-- 带阵营组件的角色（§93 找替身的召唤物）。known[路径] 有的只给 actor / fc / path；没有的再读类名、主人（Owner / Instigator）的路径
-- 【适配】FindAllOf("FactionComponent")、ActorComponent:GetOwner()、Actor:GetOwner() / GetInstigator()
local function factionActors(known)
    local list = {}
    for _, c in pairs(FindAllOf("FactionComponent") or {}) do
        local ok, a = pcall(function() return c:GetOwner() end)
        if ok and valid(a) then
            local e = { actor = a, fc = c, path = pathOf(a) }
            if not (known and known[e.path]) then
                e.cls = full(a):match("^(%S+)") or "?"
                local ok1, o = pcall(function() return a:GetOwner() end)
                e.owner = (ok1 and valid(o)) and pathOf(o) or nil
                local ok2, i = pcall(function() return a:GetInstigator() end)
                e.inst = (ok2 and valid(i)) and pathOf(i) or nil
            end
            list[#list + 1] = e
        end
    end
    return list
end

-- 【适配】FactionComponent:GetCurrnetFaction()（游戏里就拼错成 Currnet）→ GameplayTag；known = 已经找到的阵营组件（可省）
local function factionValue(actor, known)
    local fc = valid(known) and known or factionComp(actor)     -- §194 召唤物传自己记着的组件，不每次 FindAllOf
    if not valid(fc) then return nil end
    local ok, v = pcall(function() return fc:GetCurrnetFaction() end)
    if ok then return v, fc end
    return nil, fc
end

-- 【适配】阵营标签的 TagName（Faction.Player / Faction.Enemy）；known = 已经找到的阵营组件（可省）
local function factionName(actor, known)
    local v = factionValue(actor, known)
    if v == nil then return "?" end
    local tn = rawProp(v, "TagName")
    if tn ~= nil then return fnameStr(tn) end
    return tostring(v)
end

-- 【适配】把 UE 返回的结构体表 / FName 变成可读字符串（日志用）
local function anyToStr(v)
    if type(v) ~= "table" then return tostring(v) end
    local parts = {}
    for k, x in pairs(v) do
        local s = tostring(x)
        if type(x) == "userdata" and rawProp(x, "ToString") then s = fnameStr(x) end
        parts[#parts + 1] = tostring(k) .. "=" .. s
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

-- 【适配】Mesh:GetAnimInstance():GetCurrentActiveMontage() 的短名
local function montageOf(actor)
    local m = rawProp(actor, "Mesh")
    if not valid(m) then return "" end
    local ok, an = pcall(function() return m:GetAnimInstance() end)
    if not ok or not valid(an) then return "" end
    local ok2, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if ok2 and valid(mt) then return shortName(full(mt)) or "" end
    return ""
end

local montageScanAt = -100
-- rescan：表里没有时重扫一次（最多 2 秒一次）。§111 紫冥剑召唤动作是替身第一次放 DB 才加载的，建表时还不在内存里
-- 【适配】FindAllOf("AnimMontage") 建一次 名字→资产 表（缓存失效就重建）
local function montageByName(name, rescan)
    if rescan and montageMap ~= nil and name ~= "" and montageMap[name] == nil and now() - montageScanAt >= 2 then
        montageMap = nil
    end
    if montageMap == nil then
        montageScanAt = now()
        montageMap = {}
        local all = FindAllOf("AnimMontage")
        if all then
            for _, mt in pairs(all) do
                if valid(mt) then
                    local s = shortName(full(mt))
                    if s then montageMap[s] = mt end
                end
            end
        end
        local n = 0
        for _ in pairs(montageMap) do n = n + 1 end
        out("montage 表: %d 个", n)
    end
    local m = montageMap[name]
    if m ~= nil and not valid(m) then montageMap = nil; return montageByName(name) end
    return m
end

-- 【适配】montageByName 建好的 名字→资产 表（原来 main.lua 直接读 montageMap，搬家后换成这个）
local function montages() return montageMap end

-- 【适配】Character:PlayAnimMontage，失败退回 AnimInstance:Montage_Play，返回时长
local function playOn(actor, asset)
    local ok, r = pcall(function() return actor:PlayAnimMontage(asset, 1.0, FName("None")) end)
    if ok and type(r) == "number" and r > 0 then return r end
    local m = rawProp(actor, "Mesh")
    if valid(m) then
        local okA, an = pcall(function() return m:GetAnimInstance() end)
        if okA and valid(an) then
            local ok2, r2 = pcall(function() return an:Montage_Play(asset, 1.0, 0, 0.0, true) end)
            if ok2 and type(r2) == "number" and r2 > 0 then return r2 end
        end
    end
    return nil
end

-- 【适配】GameplayTagContainer.GameplayTags[i].TagName → 字符串数组
local function tagNames(container)
    local res = {}
    if container == nil then return res end
    local arr = rawProp(container, "GameplayTags")
    if arr == nil and type(container) == "table" then arr = container end
    eachArr(arr, function(_, t)
        local tn = rawProp(t, "TagName")
        res[#res + 1] = tn ~= nil and fnameStr(tn) or tostring(t)
    end)
    return res
end

local TAG_WAYS = {
    { "asc:GetOwnedGameplayTags", function(actor, asc) return asc:GetOwnedGameplayTags() end },
    { "asc:K2_GetOwnedGameplayTags", function(actor, asc) return asc:K2_GetOwnedGameplayTags() end },
    { "BlueprintGameplayTagLibrary:GetOwnedGameplayTags", function(actor, asc)
        local lib = StaticFindObject("/Script/GameplayTags.Default__BlueprintGameplayTagLibrary")
        return lib:GetOwnedGameplayTags(actor)
    end },
    { "AbilitySystemBlueprintLibrary:GetOwnedGameplayTags", function(actor, asc)
        local lib = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
        return lib:GetOwnedGameplayTags(actor)
    end },
}

-- 【适配】按 TAG_WAYS 依次试 ASC / 标签库的 GetOwnedGameplayTags（v0.6 实测都是 0 个，§14）
local function tagsOf(actor)
    if ST.tagFn == false then return nil end
    local asc = ascOf(actor)
    if not valid(asc) then return nil end
    if ST.tagFn then
        local ok, c = pcall(ST.tagFn[2], actor, asc)
        if ok then return tagNames(c) end
        return nil
    end
    for _, w in ipairs(TAG_WAYS) do
        local ok, c = pcall(w[2], actor, asc)
        if ok and c ~= nil then
            ST.tagFn = w
            out("取标签方式: %s（当前 %d 个）", w[1], #tagNames(c))
            return tagNames(c)
        end
        out("  取标签 %s 不可用: %s", w[1], tostring(c))
    end
    ST.tagFn = false
    out("!! 所有取标签方式都不可用，只能靠动画名判断受击/弹反")
    return nil
end

-- Training position report; only a validated actor and finite world coordinates.
-- 【适配】AActor:K2_GetActorLocation() returns FVector X/Y/Z, in UE centimeters.
function E.trainingPosition(actor)
    if not valid(actor) then return nil end
    local ok, pos = pcall(function() return actor:K2_GetActorLocation() end)
    if not ok or not pos then return nil end
    local okXYZ, x, y, z = pcall(function() return pos.X, pos.Y, pos.Z end)
    if not okXYZ then return nil end
    for _, v in ipairs({ x, y, z }) do
        if type(v) ~= "number" or v ~= v or math.abs(v) >= 1e9 then return nil end
    end
    if x == nil or y == nil or z == nil then return nil end
    return string.format("%.2f:%.2f:%.2f", x, y, z)
end

-- ============================================================ 观察用：哪些技能处于激活状态

-- v0.6 实测 GameplayTag 三种取法都拿不到（恒为 0 个），改看哪些技能处于激活状态：
-- 出招 / 架势 / 闪避 / 破防都是 GA，ActiveCount 从 0 变 1 就是发生了
-- 2026-11-05 [耗时]（HANDOVER §82.2）：每次遍历全部技能、逐格读 ActiveCount，联机时约 280 ms/秒（每次 ~9.5 ms）。
-- 传 want(技能名) 时：按位置缓存"哪几格是要看的技能"（技能数量变了、want 换了或超过 SPEC.TTL 秒就整遍重建），
-- 平时其他格只过一下 ForEach 回调、不取元素不读属性。激活的格仍现查类名，所以清单过期也不会报错名字，
-- 最坏是 TTL 秒内看不到新加到别的格上的技能
-- §82.5 第四局实测：每 2 秒整遍重建一次（逐格查类名）会造成单帧尖峰，改成 30 秒；数量变了照样马上重建。
-- 要看的格里查到的类名不再是要看的技能（位置挪了）也马上重建
-- §82.6 第五局实测：清单 ~147 格、要看 ~103 格，整遍重建一次 40–50 ms（逐格查类名），30 秒一次还是一次尖峰。
-- 下标直取时改成分批重建：每次调用只查 SPEC.CHUNK 格，旧清单照用到新清单查完再换（数量变了也一样）。
-- 缓存按 角色 + want 分开存（发包看招式、编码被动看天赋 / 饰品，各一份，不互相顶掉）
local SPEC = { cache = {}, TTL = 30.0, CHUNK = 12, logs = 0 }
-- 【适配】ASC.ActivatableAbilities.Items 里 ActiveCount > 0 的技能类短名（want 给了就只看 want 为真的）
local function activeAbilities(actor, want, requireComplete)
    if requireComplete and want then return nil end -- Filtered/cached lists cannot establish absence.
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil end
    local act, moved, incomplete = {}, false, false
    local function check(spec)
        local n = rawProp(spec, "ActiveCount")
        if requireComplete and (type(n) ~= "number" or n ~= n or n < 0 or n % 1 ~= 0) then incomplete = true end
        if type(n) == "number" and n > 0 then
            local ab = rawProp(spec, "Ability")
            -- v0.27.7 先查有效：技能正在加 / 删的格 Ability 可能是空对象，空对象调 GetClass 读 [0x10] 直接崩（pcall 拦不住），
            -- 15:32 / 16:27 两次 UE4SS.dll+0x2be3e7 rd=0x10 都是替身第二次放 GA_Hun_DualHook_DB_C 时
            local okC, cls = false, nil
            if valid(ab) then okC, cls = pcall(function() return ab:GetClass() end) end
            local name = okC and shortName(full(cls)) or "?"
            if requireComplete and (not valid(cls) or type(name) ~= "string" or name == "?" or name == "") then incomplete = true end
            if want and okC and not want(name) then moved = true      -- §82.5 看的格里冒出不该看的 → 位置挪了，不报
            else act[name] = true end
        end
    end
    if not want then
        local ok = eachArr(items, function(_, spec) check(spec) end)
        if requireComplete and (not ok or incomplete) then return nil end
        return act
    end
    local key, t = pathOf(actor) .. "|" .. tostring(want), os.clock()
    local c = SPEC.cache[key]
    if not c or (not c.direct and t - c.at > SPEC.TTL) then
        local t0 = os.clock()
        c = { at = t, want = want, n = 0, watch = {}, names = {} }
        eachArr(items, function(i, spec)
            if i > c.n then c.n = i end
            local ab = rawProp(spec, "Ability")
            local okC, cls = false, nil
            if valid(ab) then okC, cls = pcall(function() return ab:GetClass() end) end      -- v0.27.7 空对象不调 GetClass
            local name = okC and shortName(full(cls)) or "?"
            if okC and want(name) then
                c.watch[i], c.names[i] = true, name
                check(spec)
            end
        end)
        -- §82.4 能按下标直接取（TArray 的 items[i] + GetArrayNum）就不用 ForEach 过每一格：
        -- 拿第一个要看的格对一下名字、对一下数量，对得上才用
        local i1 = next(c.watch)
        if i1 then
            local okE1, e1 = pcall(function() return items[i1] end)          -- 下标取也要在 pcall 里（数量变少会越界）
            local ab1 = okE1 and rawProp(e1, "Ability") or nil
            local okI, nm = false, nil
            if valid(ab1) then okI, nm = pcall(function() return shortName(full(ab1:GetClass())) end) end   -- v0.27.7
            local okN, num = pcall(function() return items:GetArrayNum() end)
            c.direct = okI and nm == c.names[i1] and okN and num == c.n
        end
        SPEC.cache[key] = c
        if SPEC.logs < 20 then         -- §82.5 诊断：清单多大、看几格、下标直取有没有用上、重建花多久
            SPEC.logs = SPEC.logs + 1
            local m = 0
            for _ in pairs(c.watch) do m = m + 1 end
            out("技能清单重建：共 %d 格，要看 %d 格，下标直取 %s，用时 %.1f ms", c.n, m, tostring(c.direct), (os.clock() - t0) * 1000)
        end
        return act
    end
    if c.direct then
        local okN, num = pcall(function() return items:GetArrayNum() end)
        if not okN then SPEC.cache[key] = nil; return act end
        -- §82.6 分批重建：数量变了 / 到期 / 位置挪了 → 开始一轮，每次查 CHUNK 格
        if not c.re and (num ~= c.n or t - c.at > SPEC.TTL or c.stale) then
            c.re, c.stale = { i = 1, n = num, watch = {}, names = {}, ms = 0, calls = 0 }, false
        end
        local re = c.re
        if re then
            local t0 = os.clock()
            local last = math.min(re.n, re.i + SPEC.CHUNK - 1)
            for i = re.i, last do
                local okE, e = pcall(function() return items[i] end)          -- 下标取也要在 pcall 里（重建中数量变少会越界）
                local abI = okE and rawProp(e, "Ability") or nil
                local okC, name = false, nil
                if valid(abI) then okC, name = pcall(function() return shortName(full(abI:GetClass())) end) end   -- v0.27.7
                if okC and name and want(name) then re.watch[i], re.names[i] = true, name end
            end
            re.i, re.calls, re.ms = last + 1, re.calls + 1, re.ms + (os.clock() - t0) * 1000
            if re.i > re.n then
                c.re = nil
                if num == re.n then
                    c.watch, c.names, c.n, c.at = re.watch, re.names, re.n, t
                    if SPEC.logs < 20 then
                        SPEC.logs = SPEC.logs + 1
                        local m = 0
                        for _ in pairs(c.watch) do m = m + 1 end
                        out("技能清单分批重建：共 %d 格，要看 %d 格，%d 次查完，合计 %.1f ms", c.n, m, re.calls, re.ms)
                    end
                end                                  -- 查的过程中数量又变了：下次重来
            end
        end
        for i in pairs(c.watch) do
            if i <= num then
                local okE, e = pcall(function() return items[i] end)
                if okE and e ~= nil then check(e) end
            end
        end
        if moved and not c.re then c.stale = true end
        return act
    end
    local seen = 0
    if type(items) == "table" then
        for i, spec in ipairs(items) do
            seen = i
            if c.watch[i] then check(spec) end
        end
    elseif not pcall(function()
        items:ForEach(function(i, e)
            if i > seen then seen = i end
            if c.watch[i] then
                local v = e
                pcall(function() v = e:get() end)
                check(v)
            end
        end)
    end) then
        seen = -1
    end
    if seen ~= c.n or moved then SPEC.cache[key] = nil end      -- 数量变了（或遍历失败、位置挪了）：下次重建
    return act
end

-- 2026-11-05 10:52:31 回放：替身的架势放不出，动作已经是空的，可上一招 GA_Hun_DualHook_DB_C 的技能还挂着。对方已经出了新招 =
-- 他那边上一招结束了，替身跟着结束：对还挂着的招式技能（GA_Hun_*，不含被动 / 破防挣脱 / 召唤）的实例调 K2_CancelAbility。
-- 只调对象方法、不传结构体（UE4SS 传 GAS 结构体崩过，§19.20）。没有实例的（非实例化技能）取消不了，跳过
-- 【适配】ASC.ActivatableAbilities.Items 里 ActiveCount > 0 的招式技能：NonReplicatedInstances / ReplicatedInstances 的实例 K2_CancelAbility()
local function cancelMoves(actor)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return {} end
    local done = {}
    eachArr(items, function(_, spec)
        local n = rawProp(spec, "ActiveCount")
        if not (type(n) == "number" and n > 0) then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end      -- v0.27.7 空对象不调 GetClass
        local okC, cls = pcall(function() return ab:GetClass() end)
        local name = okC and shortName(full(cls)) or "?"
        if not name:match("^GA_Hun_") or name:find("Passive", 1, true) or name:find("BreakEscape", 1, true)
            or name:find("Summon", 1, true) then return end
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst)
                if valid(inst) and pcall(function() inst:K2_CancelAbility() end) then done[#done + 1] = name end
            end)
        end
    end)
    return done
end

-- §105.3 房间设置"红蓝光反击：关"：只取消名字让 want(name) 返回 true 的、正在跑的技能实例。返回取消掉的名字表。
-- 写法同 cancelMoves：只调对象方法 K2_CancelAbility、不传结构体
-- 【适配】ASC.ActivatableAbilities.Items 里 ActiveCount > 0 且类名符合的技能：各实例 K2_CancelAbility()
local function cancelAbilities(actor, want)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return {} end
    local done = {}
    eachArr(items, function(_, spec)
        local n = rawProp(spec, "ActiveCount")
        if not (type(n) == "number" and n > 0) then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end
        local okC, cls = pcall(function() return ab:GetClass() end)
        local name = okC and shortName(full(cls)) or "?"
        if not want(name) then return end
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst)
                if valid(inst) and pcall(function() inst:K2_CancelAbility() end) then done[#done + 1] = name end
            end)
        end
    end)
    return done
end

-- ============================================================ 替身摆位 / 朝向 / 刹车（CharacterMovement）

-- 【适配】两个位置之间的朝向角（度）
local function yawTo(a, b)
    return math.deg(math.atan(b.Y - a.Y, b.X - a.X))
end

-- §128 动画根运动的位移倍数（1 = 照动画走，0 = 动作照播、人不动）。返回 是否成功, 说明（失败时是报错 / 读回的值）
-- §167.9 实测（11-09 23:06）：观战替身上调用返回失败、报错没记（对战那边 npos 模式从来不看返回值）。
-- 先调函数，不行就直接写 Character 的属性 AnimRootMotionTranslationScale，最后读回来确认
-- 【适配】Character:SetAnimRootMotionTranslationScale(倍数) / 属性 AnimRootMotionTranslationScale
local function rootMotionScale(actor, s)
    if not valid(actor) then return false, "角色无效" end
    local okF, errF = pcall(function() actor:SetAnimRootMotionTranslationScale(s * 1.0) end)
    local okP, errP = true, nil
    if not okF then okP, errP = pcall(function() actor.AnimRootMotionTranslationScale = s * 1.0 end) end
    local got = nil
    pcall(function() got = tonumber(actor.AnimRootMotionTranslationScale) end)
    if got ~= nil and math.abs(got - s) < 1e-3 then
        return true, okF and "函数" or ("函数报错 " .. tostring(errF) .. "，改写属性")
    end
    if okF and got == nil then return true, "函数（属性读不到，没核对）" end
    return false, string.format("函数 %s；属性 %s；读回 %s", okF and "没报错" or tostring(errF),
        okF and "没写" or (okP and "写了" or tostring(errP)), tostring(got))
end

-- 【适配】Actor:K2_SetActorRotation，替身再 SetControlRotation
local function setYaw(actor, yaw)
    local rot = { Pitch = 0.0, Yaw = yaw, Roll = 0.0 }
    pcall(function() actor:K2_SetActorRotation(rot, false) end)
    if valid(ST.secondPC) and sameObj(actor, ST.secondPawn) then
        pcall(function() ST.secondPC:SetControlRotation(rot) end)
    end
end

-- 【适配】K2_GetActorLocation 求朝向，让角色面向玩家1
function E.facePlayer(actor)
    local p1 = getP1()
    if not (valid(actor) and valid(p1)) then return end
    local a = try("face loc", function() return actor:K2_GetActorLocation() end)
    local b = try("face p1", function() return p1:K2_GetActorLocation() end)
    if a and b then setYaw(actor, yawTo(a, b)) end
end

-- 【适配】玩家1 K2_GetActorLocation/Rotation 正前方 dist 处 K2_SetActorLocation，CharacterMovement.Velocity 清零
local function placeInFront(actor, dist)
    local p1 = getP1()
    if not (valid(actor) and valid(p1)) then return false end
    local loc = try("p1 loc", function() return p1:K2_GetActorLocation() end)
    local rot = try("p1 rot", function() return p1:K2_GetActorRotation() end)
    if not (loc and rot) then return false end
    local r = math.rad(rot.Yaw)
    local pos = { X = loc.X + math.cos(r) * dist, Y = loc.Y + math.sin(r) * dist, Z = loc.Z + 20.0 }
    pcall(function() actor:K2_SetActorLocation(pos, false, {}, true) end)
    setYaw(actor, rot.Yaw + 180.0)
    local cm = rawProp(actor, "CharacterMovement")
    if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
    return true
end

-- 没有输入时移动组件会自己刹车，把我们写的速度在两次 tick 之间吃掉；驱动期间关掉刹车
-- 【适配】CharacterMovement.BrakingDecelerationWalking / BrakingFrictionFactor 置 0 / 还原（§3.8）
function E.setBraking(actor, off)
    local cm = rawProp(actor, "CharacterMovement")
    if not valid(cm) then return end
    if off and not ST.brakeSaved then
        ST.brakeSaved = {
            dec = rawProp(cm, "BrakingDecelerationWalking"),
            fac = rawProp(cm, "BrakingFrictionFactor"),
        }
        pcall(function() cm.BrakingDecelerationWalking = 0.0 end)
        pcall(function() cm.BrakingFrictionFactor = 0.0 end)
    elseif not off and ST.brakeSaved then
        local s = ST.brakeSaved
        if s.dec then pcall(function() cm.BrakingDecelerationWalking = s.dec end) end
        if s.fac then pcall(function() cm.BrakingFrictionFactor = s.fac end) end
        pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end)
        ST.brakeSaved = nil
    end
end

-- ============================================================ 武器：Add Weapon And SwitchTo（会改全局装备列表，§29）

-- 【适配】BP_RenewalPlayer_C:"Add Weapon And SwitchTo"(WeaponID, true, true)（§17；§29：会改全局装备列表）
function E.equipWeapon(actor, weaponId, why)
    if not valid(actor) or not weaponId then return false end
    if ST.pupWeapon == weaponId and sameObj(actor, ST.secondPawn) then return true end
    local fn = "Add Weapon And SwitchTo"
    -- v0.7.0 实测：UE4SS 报 "expected 3 parameters, received 4" —— Index 是蓝图的输出参数，只传前 3 个
    local ok, err = pcall(function() return actor[fn](actor, FName(weaponId), true, true) end)
    out("替身换武器 -> %s（%s）：%s", weaponId, why or "", ok and "调用成功" or ("失败 " .. tostring(err)))
    if ok then
        ST.pupWeapon = weaponId
        -- v0.16.0：换装会增删替身的技能，技能类缓存和"武器不匹配替代表"都作废；
        -- 15 帧（约 0.5 秒）后技能稳定了再记替身的被动签名，供防带偏比较
        ST.abMapKey, NET.sub = nil, {}
        ST.pupSig, ST.pupSigAt = nil, ST.ticks + 15
    end
    return ok
end

-- ============================================================ 武器组件 / 影之武装：Character Weapons Component（v0.17.0 §30 / v0.17.4 §34）

LO.WC_ROOT = "^/PBZCombatAsset/ActorData/Players/Hun/Weapon/"
-- v0.17.4：影之武装在 Weapon.Slot.Shachi 槽（PBZ.exe 里的标签：Main / Shachi / Item1 / Item2 / Interact），
-- 配置资产 /PBZCombatAsset/ActorData/Players/Hun/ShaqiWeapon/<名>/Weapon_<名>
LO.WCS_ROOT = "^/PBZCombatAsset/ActorData/Players/Hun/ShaqiWeapon/"

-- 【适配】GameplayTag Weapon.Slot.Main（PBZ.exe 里的武器槽标签）
function LO.slot()
    LO.slotTag = LO.slotTag or { TagName = FName("Weapon.Slot.Main") }
    return LO.slotTag
end

-- 【适配】GameplayTag Weapon.Slot.Shachi（影之武装槽，v0.17.4）
function LO.slotShachi()
    LO.slotTagS = LO.slotTagS or { TagName = FName("Weapon.Slot.Shachi") }
    return LO.slotTagS
end

-- 【适配】Character Weapons Component:GetCurrentWeapon(槽) 的 WeaponConfig 资产路径（v0.17.0，§30）
function LO.heldConfig(actor, slot)
    local cwc = rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return nil end
    local data = {}
    local ok = pcall(function() cwc:GetCurrentWeapon(slot or LO.slot(), data, false, {}) end)
    if ok and valid(data.WeaponConfig) then return pathOf(data.WeaponConfig) end
    return nil
end

-- 【适配】Character Weapons Component:IsArmed(主槽)
function LO.armed(actor)
    local cwc = rawProp(actor, "Character Weapons Component")
    local ok, r = pcall(function() return cwc:IsArmed(LO.slot()) end)
    return ok and r == true
end

-- 【适配】StaticFindObject / LoadAsset 武器配置资产，IsA(PBZ_WeaponConfigBase) 校验，路径白名单 WC_ROOT / WCS_ROOT
function LO.config(path)
    if not (path and #path <= 256 and path:match("^/[%w_/%-]+%.[%w_%-]+$")
            and (path:match(LO.WC_ROOT) or path:match(LO.WCS_ROOT))) then return nil end
    local cfg = StaticFindObject(path)
    if not valid(cfg) and type(LoadAsset) == "function" then
        pcall(LoadAsset, path)
        cfg = StaticFindObject(path)
    end
    if not valid(cfg) then return nil end
    local ok, yes = pcall(function() return cfg:IsA(StaticFindObject("/Script/PBZCombatAsset.PBZ_WeaponConfigBase")) end)
    return (ok and yes) and cfg or nil
end

-- §144 方案 A+：只换某个角色某一格的武器配置（和替身换装同一个调用，不碰背包 / 存档；11-08 实测切武器后保留）。返回 成功, 说明
-- 【适配】Character Weapons Component:SetSlotWeapon(槽, 序号, WeaponConfig)
function LO.setSlot(actor, slot, idx, path)
    local cwc = rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return false, "没有武器组件" end
    local cfg = LO.config(path)
    if not cfg then return false, "配置加载不了 " .. tostring(path) end
    local ok, err = pcall(function() cwc:SetSlotWeapon(slot, idx, cfg) end)
    return ok, ok and nil or tostring(err)
end

-- §195 只切武器组的当前序号（两把都已经在组里时，不再 SetSlotWeapon 重建武器）。返回 成功, 说明
-- 【适配】Character Weapons Component:SetCurrentWeapon(槽, 序号)（v0.6.5 探针里的函数，签名 SetCurrentWeapon(SlotTag, Index)）
function LO.switchTo(actor, slot, idx)
    local cwc = rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return false, "没有武器组件" end
    local ok, err = pcall(function() cwc:SetCurrentWeapon(slot, idx) end)
    return ok, ok and nil or tostring(err)
end

-- 【适配】Character Weapons Component:GetCurrentWeaponIndex(槽, false)；读不到 = nil
function LO.curIndex(actor, slot)
    local cwc = rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return nil end
    local ok, r = pcall(function() return cwc:GetCurrentWeaponIndex(slot or LO.slot(), false) end)
    return (ok and type(r) == "number") and r or nil
end

-- ============================================================ 外观（皮肤）：UPBZAppearanceComponent（§109）
-- PBZ.exe 字符串：System/Player/PBZAppearanceComponent.cpp，蓝图子类 BP_AppearanceComp；函数 GetEffectiveOutfit /
-- GetEffectiveSkinColor / IsEffectiveHatHidden / ApplyOutfitVisual / BP_ApplySkinColor / EquipOutfit / SetSkinColor …
-- 存档 __Advanced__ 槽 PBZAppearanceComponent.Hun.CurrentOutfit = "Hun_OutFit_FengXue"（DT_PBZAppearanceTable 的行名）。
-- 参数签名不知道（盲调崩过，§17 / §90）：先反射列参数，对得上才调用。EquipOutfit / SetSkinColor 会写存档和全局缓存
-- （Cached* 字段），不用；只用"只改样子"的 ApplyOutfitVisual / BP_ApplySkinColor
LO.APPC_CLASSES = { "BP_AppearanceComp_C", "PBZAppearanceComponent" }
LO.appc = {}
-- 按角色缓存，找不到 5 秒内不再 FindAllOf
-- 【适配】FindAllOf(BP_AppearanceComp_C / PBZAppearanceComponent) + GetOwner 挑出这个角色（或它控制器）的外观组件
function LO.appearanceComp(actor)
    if not valid(actor) then return nil end
    local key = pathOf(actor)
    local c = LO.appc[key]
    if c and c.comp and valid(c.comp) then return c.comp end
    if c and not c.comp and os.clock() - c.at < 5.0 then return nil end
    c = { at = os.clock() }
    local ctl = rawProp(actor, "Controller")
    for _, cn in ipairs(LO.APPC_CLASSES) do
        for _, x in pairs(FindAllOf(cn) or {}) do
            if not c.comp and valid(x) then
                local ok, o = pcall(function() return x:GetOwner() end)
                if ok and (sameObj(o, actor) or (valid(ctl) and sameObj(o, ctl))) then c.comp = x end
            end
        end
    end
    LO.appc[key] = c
    return c.comp
end

-- 外观组件的原生类路径（往父类找第一个 /Script/ 的），函数对象 = 它 .. ":" .. 函数名
-- 【适配】UObject:GetClass / UStruct:GetSuperStruct 往上找 "Class /Script/…" 的类
function LO.appcNative(comp)
    local ok, cls = pcall(function() return comp:GetClass() end)
    for _ = 1, 8 do
        if not (ok and valid(cls)) then return nil end
        local p = full(cls):match("^Class (/Script/.+)$")
        if p then return p end
        ok, cls = pcall(function() return cls:GetSuperStruct() end)
    end
    return nil
end

-- 函数签名：{ {参数名, 属性类型}, ... }（含 ReturnValue），没有这个函数 = nil。按"类:函数"缓存
LO.sigCache = {}
-- 【适配】StaticFindObject(<原生类>:<函数>) + UFunction:ForEachProperty（参数名 + FProperty 类型名），只反射不调用
function LO.funcSig(comp, fname)
    local native = LO.appcNative(comp)
    if not native then return nil end
    local key = native .. ":" .. fname
    local c = LO.sigCache[key]
    if c ~= nil then return c or nil end
    local f = StaticFindObject(key)
    if not valid(f) then LO.sigCache[key] = false; return nil end
    local sig = {}
    pcall(function()
        f:ForEachProperty(function(p)
            local t = "?"
            pcall(function() t = fnameStr(p:GetClass():GetFName()) end)
            sig[#sig + 1] = { fnameStr(p:GetFName()), t }
        end)
    end)
    LO.sigCache[key] = sig
    return sig
end

-- 【适配】签名的文字（日志用）
function LO.sigText(sig)
    if not sig then return "（没有这个函数）" end
    local a = {}
    for _, p in ipairs(sig) do a[#a + 1] = p[1] .. ":" .. p[2] end
    return "(" .. table.concat(a, ", ") .. ")"
end

-- 【适配】签名去掉返回值后的参数类型列表
function LO.sigInputs(sig)
    local r = {}
    for _, p in ipairs(sig or {}) do
        if p[1] ~= "ReturnValue" then r[#r + 1] = p[2] end
    end
    return r
end

-- 【适配】皮肤行名白名单：只接受 Hun_OutFit_* 这种（DT_PBZAppearanceTable 的行名）
function LO.outfitOk(id) return type(id) == "string" and #id <= 64 and id:match("^Hun_OutFit_[%w_]+$") ~= nil end

-- 【适配】FName / 字符串 → 名字；空 / None / 读不出来 = nil
local function nameOrNil(x)
    if x == nil then return nil end
    local s = fnameStr(x)
    if s == "" or s == "None" or s == "nil" or s:find("^table:") or s:find("^userdata") then return nil end
    return s
end

-- 读一个角色现在显示的皮肤：{ outfit = 行名, skin = 肤色(EPBZSkinColor 0~3), hat = 帽子藏没藏 }；没有外观组件 = nil
-- 签名是无参才调，不行退回读属性 CurrentOutfit / CurrentSkinColor
-- 【适配】外观组件 GetEffectiveOutfit() / GetEffectiveSkinColor() / IsEffectiveHatHidden()
function LO.outfitOf(actor)
    local comp = LO.appearanceComp(actor)
    if not valid(comp) then return nil end
    local function call0(fn)
        local sig = LO.funcSig(comp, fn)
        if not sig or #LO.sigInputs(sig) ~= 0 then return nil end
        local ok, r = pcall(function() return comp[fn](comp) end)
        if ok then return r end
        return nil
    end
    local r = {}
    local o = call0("GetEffectiveOutfit")
    r.outfit = nameOrNil(o) or (type(o) == "table" and nameOrNil(o.RowName)) or nameOrNil(rawProp(comp, "CurrentOutfit"))
    local s = call0("GetEffectiveSkinColor")
    if type(s) ~= "number" then s = rawProp(comp, "CurrentSkinColor") end
    r.skin = type(s) == "number" and math.floor(s) or nil
    local h = call0("IsEffectiveHatHidden")
    if type(h) == "boolean" then r.hat = h end
    return r
end

-- 只改样子地给角色换皮肤。2026-11-06 10:34 实测签名（替身的 BP_AppearanceComp）：
--   ApplyOutfitVisual(OutfitID:Name, bShowHat:Bool, SkinColor:Enum, bForceApplyMeshes:Bool)、BP_ApplySkinColor(SkinColor:Enum)
-- 按参数名填：Name = 行名；名字带 Hat 的 Bool = 显示斗笠（hat = 斗笠藏了，不知道就显示）；带 Force 的 Bool = true；
-- 带 Skin 的 Enum / Byte = 肤色（不知道给 0）；别的 Bool 给 false；还有别的类型 = 签名对不上，不调。
-- 没给皮肤（只有肤色）或 ApplyOutfitVisual 没带肤色参数时，肤色走 BP_ApplySkinColor。返回 成没成, 说明（带签名）
-- 【适配】外观组件 ApplyOutfitVisual(行名, 显示斗笠, 肤色, true) / BP_ApplySkinColor(肤色)，反射签名后才调
function LO.applyOutfit(actor, outfit, skin, hat)
    local comp = LO.appearanceComp(actor)
    if not valid(comp) then return false, "没有外观组件" end
    local skinOk = type(skin) == "number" and skin >= 0 and skin <= 3
    local msg, okAll, skinDone = {}, true, false
    if LO.outfitOk(outfit) then
        local sig = LO.funcSig(comp, "ApplyOutfitVisual")
        local args, fit, i = {}, sig ~= nil, 0
        for _, p in ipairs(sig or {}) do
            local n, t = p[1], p[2]
            if n ~= "ReturnValue" then
                i = i + 1
                if i == 1 then
                    if t == "NameProperty" then args[i] = FName(outfit) else fit = false end
                elseif t == "BoolProperty" then
                    if n:find("Hat", 1, true) then args[i] = hat ~= true
                    elseif n:find("Force", 1, true) then args[i] = true
                    else args[i] = false end
                elseif (t == "EnumProperty" or t == "ByteProperty") and n:find("Skin", 1, true) then
                    args[i] = skinOk and skin or 0
                    skinDone = skinOk
                else
                    fit = false
                end
            end
        end
        if fit and i >= 1 then
            local ok, err = pcall(function() comp:ApplyOutfitVisual(table.unpack(args, 1, i)) end)
            msg[#msg + 1] = "ApplyOutfitVisual" .. LO.sigText(sig) .. " " .. (ok and "调用成功" or ("失败 " .. tostring(err)))
            okAll = ok
            if not ok then skinDone = false end
        else
            msg[#msg + 1] = "ApplyOutfitVisual 签名对不上，没调 " .. LO.sigText(sig)
            okAll, skinDone = false, false
        end
    end
    if skinOk and not skinDone then
        local sig = LO.funcSig(comp, "BP_ApplySkinColor")
        local ins = LO.sigInputs(sig)
        if sig and #ins == 1 and (ins[1] == "EnumProperty" or ins[1] == "ByteProperty") then
            local ok, err = pcall(function() comp:BP_ApplySkinColor(skin) end)
            msg[#msg + 1] = "BP_ApplySkinColor" .. LO.sigText(sig) .. " " .. (ok and "调用成功" or ("失败 " .. tostring(err)))
        else
            msg[#msg + 1] = "BP_ApplySkinColor 签名对不上，没调 " .. LO.sigText(sig)
        end
    end
    return okAll, table.concat(msg, "；")
end

-- 外观组件上全部函数的签名（排查用，只反射不调用）
-- 【适配】UStruct:ForEachFunction + UFunction:ForEachProperty（只取名字和类型）
function LO.appcProbe(actor)
    local comp = LO.appearanceComp(actor)
    if not valid(comp) then return "没有外观组件" end
    local native = LO.appcNative(comp)
    local cls = native and StaticFindObject(native)
    local fns = {}
    if valid(cls) then
        pcall(function()
            cls:ForEachFunction(function(f)
                local n = fnameStr(f:GetFName())
                fns[#fns + 1] = n .. LO.sigText(LO.funcSig(comp, n))
            end)
        end)
    end
    return string.format("%s（原生类 %s）函数 %d 个：%s", short(pathOf(comp)), tostring(native), #fns, table.concat(fns, " "))
end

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
function LO.give(pup, name, map, again)       -- again = 这次不管"只试一次"（§170 玩家自己的饰品技能每场要再给）
    local key = pathOf(pup) .. "|" .. name
    LO.gaveTried = LO.gaveTried or {}
    if LO.gaveTried[key] and not again then return nil end
    LO.gaveTried[key] = true
    LO.index()
    local cls = map[name]
    if not valid(cls) and LO.abIndex then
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
            if not valid(cls) and type(LoadAsset) == "function" then
                pcall(LoadAsset, (path:gsub("_C$", "")))
                cls = StaticFindObject(path)
            end
            if valid(cls) then break end
        end
    end
    if not valid(cls) then
        out("  给技能 %s：找不到类", name)
        return nil
    end
    local asc = ascOf(pup)
    local ok, err = pcall(function() asc:K2_GiveAbility(cls, 1, -1) end)
    out("  给替身技能 %s：%s", name, ok and "K2_GiveAbility 成功" or ("失败 " .. tostring(err)))
    if ok then map[name] = cls; return cls end
    return nil
end

-- §191 加载不到的路径记下来、60 秒内不再重试：v0.30.3 饰品去重每秒拿一个不存在的路径（GE_Accessory_HighCycle_Survival_1）
-- 同步 LoadAsset 两次，内测"装上就卡"（宇 11-09 日志：0.30.3 每秒一顿，0.30.2 没有）
LO.geMiss = {}
-- 【适配】StaticFindObject / LoadAsset 一个 GameplayEffect 类
function LO.geClass(path)
    local miss = LO.geMiss[path]
    if miss and now() - miss < 60 then return nil end
    local cls = StaticFindObject(path)
    if not valid(cls) and type(LoadAsset) == "function" then
        pcall(LoadAsset, (path:gsub("_C$", "")))
        cls = StaticFindObject(path)
    end
    if not valid(cls) then LO.geMiss[path] = now(); return nil end
    LO.geMiss[path] = nil
    return cls
end

-- §236 受击预测用：资源对象（动画 / 子弹数据），先找内存里的，没有再 LoadAsset（原在 main.lua 的 PDX.obj，挪进适配层）
-- 【适配】StaticFindObject / LoadAsset（路径去掉 .后缀 再加载）
function E.findOrLoad(path)
    local ok, o = pcall(StaticFindObject, path)
    if ok and valid(o) then return o end
    if type(LoadAsset) == "function" then
        local okL, r = pcall(function() return LoadAsset(path:match("^([^.]+)")) end)
        if okL and valid(r) then return r end
        ok, o = pcall(StaticFindObject, path)
        if ok and valid(o) then return o end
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
    local ok = pcall(function() asc:K2_GiveAbility(cls, 1, -1) end)
    if ok then pcall(function() asc:TryActivateAbilityByClass(cls, true) end) end
    return ok
end
-- §165.6 动画长度探针用：按资产路径加载并找到对象（没有返回 nil）
-- 【适配】LoadAsset(路径) + StaticFindObject(路径)
function LO.loadObject(path)
    pcall(function() if type(LoadAsset) == "function" then LoadAsset(path) end end)
    local o
    pcall(function() o = StaticFindObject(path) end)
    return valid(o) and o or nil
end

-- 【适配】ASC:BP_ApplyGameplayEffectToSelf(GE 类, 等级（默认 1）, ASC:MakeEffectContext())；返回成没成功
function LO.applyGE(actor, path, label, lv)
    local cls, asc = LO.geClass(path), ascOf(actor)
    if not (cls and valid(asc)) then out("  %s：%s", label, cls and "没有 ASC" or "找不到 GE"); return false end
    local ok, r = pcall(function() return asc:BP_ApplyGameplayEffectToSelf(cls, lv or 1, asc:MakeEffectContext()) end)
    out("  %s：BP_ApplyGameplayEffectToSelf %s", label, ok and "成功" or ("失败 " .. tostring(r)))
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
    local ok, list = pcall(function() return FindAllOf(name) end)
    return (ok and type(list) == "table") and list or {}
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
        local name = okC and valid(cls) and shortName(full(cls)) or nil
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
        if not valid(o) then return end
        local okR, row = pcall(function() return o:GetTableRow() end)
        local okP, pct = pcall(function() return o:GetPercentage() end)
        local c = { obj = o, row = okR and fnameStr(row) or "?", pct = okP and tonumber(pct) or nil, mine = false }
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
function LO.activeInstance(actor, clsName)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil end
    local found
    eachArr(items, function(_, spec)
        if found then return end
        local n = rawProp(spec, "ActiveCount")
        if not (type(n) == "number" and n > 0) then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end
        local okC, cls = pcall(function() return ab:GetClass() end)
        if not (okC and shortName(full(cls)) == clsName) then return end
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst) if not found and valid(inst) then found = inst end end)
        end
    end)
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
        if not (okC and shortName(full(cls)) == clsName) then return end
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
LO.buffPuppets = {}

function LO.buffHudStep(me, tn)
    if not next(LO.buffPuppets) or tn < (LO.buffHudAt or 0) then return end
    LO.buffHudAt = tn + 0.25
    local world = me:GetWorld()
    if not valid(world) then return end
    local playerAsc = ascOf(me)
    for key, entry in pairs(LO.buffPuppets) do
        local pup = entry.actor
        if not valid(pup) or not sameObj(pup:GetWorld(), world) or sameObj(pup, me) then
            LO.buffPuppets[key] = nil
        else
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
                if ok and shortName(full(cls)) == "GA_Player_BuffTracker_C" then
                    local handle = rawProp(rawProp(spec, "Handle"), "Handle")
                    if type(handle) == "number" then handles[#handles + 1] = handle end
                end
            end)
            for _, handle in ipairs(handles) do
                if LO.clearAbility(asc, handle) then LO.buffHudRebind = world end
            end
        end
    end
    if not next(LO.buffPuppets) then return end
    local sub = LO.chargeSub(me)
    if not valid(sub) then return end
    local charges = LO.chargeObjs(sub, me, LO.buffPuppets)
    if not charges then return end
    -- 先清替身的 HUD 条目，再恢复自己条目的绑定。双方可能使用同一张 Buff 表的同一行。
    for _, charge in ipairs(charges) do
        if charge.puppet and pcall(function() sub:UnregisterChargeObject(charge.obj) end) then
            LO.buffHudRebind = world
        end
    end
    if sameObj(LO.buffHudRebind, world) then
        LO.buffHudRebind = nil
        for _, charge in ipairs(charges) do
            if charge.mine and valid(charge.obj) then LO.chargeReReg(sub, charge.obj) end
        end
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
    if not AL.on then return end
    if t and math.abs(t[1] - x) < 1e-3 and math.abs(t[2] - y) < 1e-3 and math.abs(t[3] - z) < 1e-3 then return end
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
-- 【适配】FindAllOf("DamageTakenPayload"/"DamagePreTakePayload")；载荷.TargetActor / .DamageSource；来源.LastOwnerAvatar
function E.hitOwnerOf(victim)
    if not valid(victim) then return nil end
    local hit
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
                    local owner = rawProp(src, "LastOwnerAvatar")
                    if valid(owner) then hit = { owner = owner, src = src } end
                end
            end
        end
    end
    if not hit then return nil end
    return hit.owner, (pathOf(hit.src) or "")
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
                list[#list + 1] = { name = shortName(full(cls)) or full(cls), cls = cls }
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
            LO.buffPuppets[key] = { actor = to }
            LO.buffHudAt = nil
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
        if valid(h) then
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
local function bossBarSet(bar, v)
    if not valid(bar) then return false end
    local ok = true
    if v.hp then ok = pcall(function() bar:ForSeq_UpdateHealth(v.hp) end) and ok end
    if v.sh then ok = pcall(function() bar:ForSeq_UpdateShachi(v.sh) end) and ok end
    if v.name then ok = pcall(function() bar:ForSeq_SetNameText(FText(v.name)) end) and ok end
    return ok
end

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
local attrModCache = {}      -- 属性名 → { attr = 结构体, op = 运算, src = 路径 } / false（找不到）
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
-- 【适配】PBZBackPackSubsystem:GetEquipmentNormalWeapons() / GetShaqiWeapons() → Array<Name>
function E.loadoutLists()
    local okS, sub = pcall(FindFirstOf, "PBZBackPackSubsystem")
    if not (okS and valid(sub)) then return nil end
    local function read(fn)
        local ok, arr = pcall(function() return sub[fn](sub) end)
        if not ok then return nil end
        local t = {}
        eachArr(arr, function(_, v) local n = nameOfElem(v); if n and n ~= "None" then t[#t + 1] = n end end)
        return t
    end
    return read("GetEquipmentNormalWeapons"), read("GetShaqiWeapons")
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
        local ok, on = pcall(function() return sub:IsEquipAccessory(FName(id)) end)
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
    local ways = {
        { "背包子系统.AssemblyAccessory", function() return sub end, "AssemblyAccessory" },     -- §176.2 先试这个
        { "背包子系统.Inventory", function() return rawProp(sub, "Inventory") end },
        { "背包子系统", function() return sub end },
    }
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
            local n = pathOf(def):match("/([%w_]+)%.[^/]*$")
            if n then set[n] = true end
        end
    end)
    return ok and set or nil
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
function E.geCounts(actor)
    local asc = ascOf(actor)
    local arr = asc and rawProp(rawProp(asc, "ActiveGameplayEffects"), "GameplayEffects_Internal")
    if arr == nil then return nil end
    local cnt = {}
    local ok = eachArr(arr, function(_, age)
        local spec = rawProp(age, "Spec")
        local def = rawProp(spec, "Def")
        if valid(def) then
            local n = pathOf(def):match("/([%w_]+)%.[^/]*$")
            local st = tonumber(rawProp(spec, "StackCount")) or 1
            if n then cnt[n] = (cnt[n] or 0) + math.max(1, st) end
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
        local n = pathOf(def):match("/([%w_]+)%.[^/]*$")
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

-- §113 直接写属性（setAttr）不走 ASC，HUD 的 W_WeaponUI 靠 WaitForAttributeChanged 听属性变化，收不到 → 精纯杀气 / 暗源的显示不动。
-- 写完后按它自己的回调补一下：OnUltimateCharageCountChange / OnUltimateChargeChange（属性变化时它自己调的那两个，NewValue / OldValue），
-- 暗源那格叫 Bullet（BulletNum / BulletText / "Change Bullet"）。参数按反射到的名字填，认不出的参数就不调、只记日志
local WUI_CLASS = "/Game/PBZContent/UI/Hud/W_WeaponUI.W_WeaponUI_C"
local wuiSig, wuiLogged, wuiNArgs = {}, false, {}
-- 蓝图函数的 ForEachProperty 连局部变量一起列（13.1 实测：Temp_* / CallFunc_* / K2Node_*），参数排在最前。
-- 参数先认 CPF_Parm（0x80）标志；UE4SS 不给标志时，按"第一个局部变量名前缀之前的都是参数"
local WUI_LOCAL = { "^Temp_", "^CallFunc_", "^K2Node_" }
-- 返回 { {名字, 类型名, 是不是参数}, ... }，没有这个函数 = false
-- 【适配】StaticFindObject(W_WeaponUI_C:<函数>) + UFunction:ForEachProperty + FProperty:HasAnyPropertyFlags(CPF_Parm)
local function wuiSigOf(fname)
    if wuiSig[fname] ~= nil then return wuiSig[fname] end
    local f = StaticFindObject(WUI_CLASS .. ":" .. fname)
    if not valid(f) then wuiSig[fname] = false; return false end
    local sig, inLocals = {}, false
    pcall(function()
        f:ForEachProperty(function(p)
            local n, t = fnameStr(p:GetFName()), "?"
            pcall(function() t = fnameStr(p:GetClass():GetFName()) end)
            local okF, parm = pcall(function() return p:HasAnyPropertyFlags(0x80) end)
            if not (okF and type(parm) == "boolean") then
                for _, pat in ipairs(WUI_LOCAL) do if n:find(pat) then inLocals = true end end
                parm = not inLocals
            end
            sig[#sig + 1] = { n, t, parm }
        end)
    end)
    wuiSig[fname] = sig
    return sig
end
-- 【适配】按反射到的参数名从 args 里取值、按 FProperty 类型转换（Bool → 布尔，Int → 取整）；局部变量 / 返回值跳过；参数在 args 里找不到 → nil
local function wuiArgs(sig, args)
    local r = {}
    for _, p in ipairs(sig) do
        local n, t = p[1], p[2]
        if p[3] and n ~= "ReturnValue" then
            local v = args[n]
            if v == nil then return nil end
            if t == "BoolProperty" then v = v == true or (type(v) == "number" and v ~= 0)
            elseif t == "IntProperty" or t == "Int64Property" or t == "ByteProperty" then v = math.floor(v + 0.5) end
            r[#r + 1] = v
        end
    end
    return r
end
-- 【适配】签名里的参数部分（日志用）
local function wuiSigText(sig)
    if not sig then return "（没有这个函数）" end
    local a = {}
    for _, p in ipairs(sig) do if p[3] then a[#a + 1] = p[1] .. ":" .. p[2] end end
    return "(" .. table.concat(a, ", ") .. ")"
end
-- old / new = { cnt, chg, sp }（属性值，nil = 没变）；返回日志行（第一次带上各函数的参数和调用结果）
-- 13.1 实测签名：OnUltimateCharageCountChange(OldValue:int, NewValue:int, IsAddUltimateCharge:bool)、
--   OnUltimateChargeChange(NewValue:double, OldValue:double)、Change Bullet()
-- 【适配】FindAllOf("W_WeaponUI_C")（跳过 Default__ 类默认对象）+ 调它的蓝图函数刷新精纯杀气 / 暗源显示
function E.weaponUiRefresh(old, new)
    local lines, calls = {}, {}
    local first = not wuiLogged
    wuiLogged = true
    -- 13.1 实测 4（15:37:55）：OnUltimateCharageCountChange 截成 2 个参数真调进去后游戏崩了（Fatal Error + crashdump），撤掉。
    -- 精纯杀气格数的显示另想办法（见 HANDOVER §113.1），别再直接调这个
    if new.chg then calls[#calls + 1] = { "OnUltimateChargeChange", { NewValue = new.chg, OldValue = old.chg or new.chg } } end
    if new.sp then calls[#calls + 1] = { "Change Bullet", {} } end
    local all, n = FindAllOf("W_WeaponUI_C"), 0
    for _, w in pairs(all or {}) do
        local isDefault = false
        pcall(function() isDefault = fnameStr(w:GetFName()):find("^Default__") ~= nil end)
        if valid(w) and not isDefault then
            n = n + 1
            for _, c in ipairs(calls) do
                local sig = wuiSigOf(c[1])
                local args = sig and wuiArgs(sig, c[2])
                if not sig then lines[#lines + 1] = "  " .. c[1] .. "：没有这个函数"
                elseif not args then lines[#lines + 1] = "  " .. c[1] .. wuiSigText(sig) .. "：参数认不出，没调"
                else
                    -- 13.1 实测 3：IsAddUltimateCharge 没有局部变量前缀、其实是局部变量，UE4SS 报"UFunction expected 2 parameters, received 3"。
                    -- 按它说的个数截掉后面的重试，记住个数（wuiNArgs），以后直接按这个数传
                    local k = wuiNArgs[c[1]]
                    if k and k < #args then for i = #args, k + 1, -1 do args[i] = nil end end
                    local ok, err = pcall(function() w[c[1]](w, table.unpack(args)) end)
                    local want = not ok and tonumber(tostring(err):match("expected (%d+) parameters"))
                    if want and want < #args then
                        wuiNArgs[c[1]] = want
                        for i = #args, want + 1, -1 do args[i] = nil end
                        ok, err = pcall(function() w[c[1]](w, table.unpack(args)) end)
                        if first then lines[#lines + 1] = string.format("  %s 实际只收 %d 个参数，截掉后重试", c[1], want) end
                    end
                    if not ok then lines[#lines + 1] = string.format("  %s%s 失败：%s", c[1], wuiSigText(sig), tostring(err))
                    elseif first then lines[#lines + 1] = string.format("  %s%s 已调（%d 个参数）", c[1], wuiSigText(sig), #args) end
                end
            end
        end
    end
    if n == 0 then lines[#lines + 1] = "  没找到 W_WeaponUI_C（HUD 没显示？）" end
    return lines
end

local shachiVisSaved = {}     -- 血条路径 → 藏之前的可见性（按路径记：同一个控件每次取到的 Lua 对象可能不是同一个）
-- v0.25.0 只显示血量时把杀气条藏起来；show = true 时恢复成藏之前的可见性。返回是否成功
-- 【适配】WB_BossHPBar_C.BreakmeterBar（杀气条控件）:GetVisibility / SetVisibility（ESlateVisibility：1 = Collapsed）
local function bossBarShachiShow(bar, show)
    if not valid(bar) then return false end
    local w = rawProp(bar, "BreakmeterBar")
    if not valid(w) then return false end
    local key = pathOf(bar)
    if show then
        local v = shachiVisSaved[key]
        if v == nil then return true end
        shachiVisSaved[key] = nil
        return (pcall(function() w:SetVisibility(v) end))
    end
    if shachiVisSaved[key] == nil then
        local okV, v = pcall(function() return w:GetVisibility() end)
        shachiVisSaved[key] = (okV and v ~= 1 and v) or 4      -- 4 = SelfHitTestInvisible
    end
    return (pcall(function() w:SetVisibility(1) end))
end

-- ============================================================ 切图：客机去主机所在的地图（v0.24.1，HANDOVER §69）
-- 走游戏敲钟传送那一套：PBZSaveLoadSubsystem:TeleportTo(关卡名, 落点, "") —— 游戏先自动存档、再加载目标关卡。
-- 只往地图表 DT_MapData 里列出的关卡传（关卡名来自网络，不在表里的一律不加载）。思路参考 Phantom Pact，代码自己写的

local MAP_TABLE = "/Game/PBZContent/DataTable/UI/DT_MapData.DT_MapData"
local MAP_SKIP = { [""] = true, None = true, Rhm_Test = true }   -- 表里有、但不是能正常玩的地图
local storyMaps = nil       -- 关卡名 → true；第一次用时从 DT_MapData 读（读不到下次再试）

-- 【适配】Default__DataTableFunctionLibrary:GetDataTableColumnAsString(DT_MapData, "LevelName") → 关卡名集合
local function storyMapSet()
    if storyMaps then return storyMaps end
    local tbl = StaticFindObject(MAP_TABLE)
    local lib = StaticFindObject("/Script/Engine.Default__DataTableFunctionLibrary")
    if not (valid(tbl) and valid(lib)) then return nil end
    local okC, col = pcall(function() return lib:GetDataTableColumnAsString(tbl, FName("LevelName")) end)
    if not okC or col == nil then return nil end
    local set, n, raw = {}, 0, {}
    eachArr(col, function(_, s)
        -- 09:01 实测原始值全是 "RemoteUnrealParam: 0000…"：返回的是 Lua 表、元素没解包（同 §68 的 Boss 血条），要 :get() 出 FString
        if type(s) ~= "string" then pcall(function() local g = s:get(); if g ~= nil then s = g end end) end
        local str = type(s) == "string" and s or fnameStr(s)
        if #raw < 20 then raw[#raw + 1] = str end
        -- 2026-11-05 实测：读到 15 条，可 PBZ_DengDingShanDao_WP（表里确实有）没认出来——导出的字符串带了引号 / 括号之类的外壳。
        -- 现在只取最后一个标识符（写成路径 /Game/Maps/X/PBZ_X.PBZ_X 时也是它），比较不分大小写
        local name = str:match("([%w_]+)[^%w_]*$")
        if name and not MAP_SKIP[name] then set[string.lower(name)], n = true, n + 1 end
    end)
    if n == 0 then return nil end
    out("地图表 DT_MapData：%d 张剧情地图；原始值：%s", n, table.concat(raw, " | "))
    storyMaps = set
    return set
end

-- 【适配】storyMapSet() 里有没有这个关卡名（地图表读不到 = 不认；不分大小写）
local function isStoryMap(level)
    if type(level) ~= "string" or MAP_SKIP[level] then return false end
    local set = storyMapSet()
    return set ~= nil and set[string.lower(level)] == true
end

-- 返回 true = 游戏接下了（之后会存档 + 加载，玩家角色会失效一阵）；不在地图表里 / 找不到子系统 / 调用报错 = false, 原因
-- 【适配】FindFirstOf("PBZSaveLoadSubsystem"):TeleportTo(FName(关卡), FTransform{ 朝向四元数, 落点 Z+lift }, FName(""))
local function travelTo(level, pos, yaw, lift)
    if not isStoryMap(level) then return false, "不在地图表 DT_MapData 里" end
    if not (pos and pos.X and pos.Y and pos.Z) then return false, "没有落点" end
    local sub = FindFirstOf("PBZSaveLoadSubsystem")
    if not valid(sub) then return false, "找不到 PBZSaveLoadSubsystem" end
    local half = math.rad(yaw or 0.0) / 2
    local xf = { Rotation = { X = 0.0, Y = 0.0, Z = math.sin(half), W = math.cos(half) },
                 Translation = { X = pos.X, Y = pos.Y, Z = pos.Z + (lift or 0.0) },
                 Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 } }
    local ok, err = pcall(function() sub:TeleportTo(FName(level), xf, FName("")) end)
    if not ok then return false, "TeleportTo 报错：" .. tostring(err) end
    return true
end

-- 【适配】CharacterMovement：IsFalling()（拿不到看 MovementMode == 3 MOVE_Falling）、Velocity.Z、GetGravityZ()、JumpZVelocity（v0.24.2 空中同步）
local function airOf(actor)
    local cm = valid(actor) and rawProp(actor, "CharacterMovement") or nil
    if not valid(cm) then return nil end
    local s = { falling = false, vz = 0.0, g = 980.0, jumpZ = 700.0, mode = nil }
    pcall(function() s.mode = tonumber(cm.MovementMode) end)
    local okF, f = pcall(function() return cm:IsFalling() end)
    if okF and type(f) == "boolean" then s.falling = f else s.falling = s.mode == 3 end
    pcall(function() s.vz = tonumber(cm.Velocity.Z) or 0.0 end)
    pcall(function() local gz = tonumber(cm:GetGravityZ()); if gz and gz < -1 then s.g = -gz end end)
    pcall(function() local j = tonumber(cm.JumpZVelocity); if j and j > 1 then s.jumpZ = j end end)
    return s
end

-- §99 悬空：远处的地形还没加载出来（World Partition 按区域加载）时让角色不受重力停在原处，加载出来后再放回走路。
-- 【适配】CharacterMovement:SetMovementMode(5 MOVE_Flying / 1 MOVE_Walking, 0)，Velocity 清零
local function hover(actor, on)
    local cm = valid(actor) and rawProp(actor, "CharacterMovement") or nil
    if not valid(cm) then return false end
    local ok = pcall(function() cm:SetMovementMode(on and 5 or 1, 0) end)
    pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end)
    return ok
end

-- §99 引擎处理掉出世界的角色（AActor::FellOutOfWorld）会把它藏起来、关碰撞；替身还在用，就重新显示。没被藏返回 false
-- 【适配】actor.bHidden、SetActorHiddenInGame(false)、SetActorEnableCollision(true)
local function unhide(actor)
    if not valid(actor) then return false end
    local h
    pcall(function() h = actor.bHidden end)
    if h ~= true then return false end
    pcall(function() actor:SetActorHiddenInGame(false) end)
    pcall(function() actor:SetActorEnableCollision(true) end)
    return true
end

-- 【适配】Character:LaunchCharacter(速度, XY 覆盖, Z 覆盖)：移动组件下一帧把速度换成它、切到下落（AI 控制的替身 Jump() 不起作用）
local function launch(actor, vel)
    if not valid(actor) then return false end
    return (pcall(function() actor:LaunchCharacter(vel, true, true) end))
end

-- v0.26.2 安全放置用（§79）：K2_SetActorLocation(…, sweep=false) 什么都不查，2026-11-05 11:50 用户被回合归位放进了墙里。
-- TeleportTo 会查落点会不会卡进几何体，卡了就在附近找空位，找不到返回 false。这个游戏里还没实测过：
-- 调用本身出错（不认这个函数 / 参数）时退回 K2_SetActorLocation，返回 true 和原因，日志里能看到
-- 【适配】actor:K2_TeleportTo(落点, {Pitch=0, Yaw=yaw, Roll=0}) → bool；出错退回 K2_SetActorLocation(落点, false, {}, true)
local function teleportTo(actor, pos, yaw)
    if not valid(actor) then return false end
    local ok, r = pcall(function() return actor:K2_TeleportTo(pos, { Pitch = 0.0, Yaw = yaw or 0.0, Roll = 0.0 }) end)
    if ok then return r == true end
    pcall(function() actor:K2_SetActorLocation(pos, false, {}, true) end)
    return true, "K2_TeleportTo 调用出错，退回直接设坐标：" .. tostring(r)
end

local KSL
-- §167.1 观战镜头碰撞用：从 a 打一条射线到 b（Visibility 通道），打到东西返回碰撞点，没打到 / 出错返回 nil。
-- ignore = 不算的角色（替身、自己）。这个游戏里还没实测过：调用出错时第一次返回 nil + 原因，调用方记日志后不再调
-- 参数：世界上下文, 起点, 终点, TraceTypeQuery1, 不查复杂碰撞, 忽略列表, 不画调试线, OutHit（表，UE4SS 填进去）, 忽略自己, 颜色, 颜色, 0
-- 【适配】Default__KismetSystemLibrary:LineTraceSingle(...) → bool；碰撞点取 OutHit.Location
local function traceHit(ctxObj, a, b, ignore)
    if not valid(KSL) then KSL = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
    if not (valid(KSL) and valid(ctxObj)) then return nil, "找不到 KismetSystemLibrary / 世界上下文" end
    local col = { R = 0.0, G = 0.0, B = 0.0, A = 0.0 }
    local hit = {}
    local ok, r = pcall(function() return KSL:LineTraceSingle(ctxObj, a, b, 0, false, ignore or {}, 0, hit, true, col, col, 0.0) end)
    if not ok then return nil, "LineTraceSingle 报错：" .. tostring(r) end
    if r ~= true then return nil end
    local l = hit.Location or hit.ImpactPoint
    local x, y, z
    pcall(function() x, y, z = l.X, l.Y, l.Z end)
    if not (x and y and z) then return nil, "OutHit 里没有 Location" end
    return { X = x, Y = y, Z = z }
end

local traceActorLogged, actorInfoLogged      -- §167.3 第一次各记一行诊断
-- §167.3 观战镜头"把挡视线的物件藏起来"：同 traceHit，另外给打到的角色（第二个值）。第三个值 = 出错原因。
-- 打到的角色先看 OutHit.HitObjectHandle.Actor（UE5），拿不到再用 OutHit.Component 的 GetOwner()
-- 【适配】Default__KismetSystemLibrary:LineTraceSingle(...)；OutHit.HitObjectHandle.Actor / OutHit.Component:GetOwner()
function E.traceActor(ctxObj, a, b, ignore)
    if not valid(KSL) then KSL = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
    if not (valid(KSL) and valid(ctxObj)) then return nil, nil, "找不到 KismetSystemLibrary / 世界上下文" end
    local col = { R = 0.0, G = 0.0, B = 0.0, A = 0.0 }
    local hit = {}
    local ok, r = pcall(function() return KSL:LineTraceSingle(ctxObj, a, b, 0, false, ignore or {}, 0, hit, true, col, col, 0.0) end)
    if not ok then return nil, nil, "LineTraceSingle 报错：" .. tostring(r) end
    if r ~= true then return nil end
    local x, y, z
    pcall(function() local l = hit.Location or hit.ImpactPoint; x, y, z = l.X, l.Y, l.Z end)
    -- 弱引用（TWeakObjectPtr）在 UE4SS 里要 :Get() 才是对象；§167.3 实测（02:12）一次都没拿到物件
    local function deref(o)
        if o == nil then return nil end
        if not valid(o) then
            local ok, g = pcall(function() return o:Get() end)
            if ok then o = g end
        end
        return valid(o) and o or nil
    end
    local act, comp
    pcall(function() local h = hit.HitObjectHandle; act = h and deref(h.Actor) end)
    pcall(function() comp = deref(hit.Component) end)
    if not act and comp then pcall(function() act = deref(comp:GetOwner()) end) end
    if not traceActorLogged then       -- 第一次打到东西：把 OutHit 里拿到了什么记一行，查"拿不到物件"
        traceActorLogged = true
        local function ty(f) local ok, v = pcall(f); return ok and type(v) .. (v ~= nil and ("/" .. tostring(valid(v))) or "") or ("报错 " .. tostring(v)) end
        out("观战镜头射线：HitObjectHandle=%s .Actor=%s Component=%s → 物件 %s 部件 %s",
            ty(function() return hit.HitObjectHandle end), ty(function() return hit.HitObjectHandle.Actor end),
            ty(function() return hit.Component end), act and full(act) or "nil", comp and full(comp) or "nil")
    end
    return (x and { X = x, Y = y, Z = z }) or { X = b.X, Y = b.Y, Z = b.Z }, act, nil, comp
end

-- §167.3 角色的类名 + 包围盒半径（厘米，取 XY / Z 里最大的半边长）；读不到给 nil
-- 【适配】UObject:GetClass()、Actor:GetActorBounds(false, Origin, BoxExtent)、KismetSystemLibrary:GetComponentBounds(部件, Origin, BoxExtent, SphereRadius)、部件 / 根部件 .Bounds.BoxExtent
function E.actorInfo(actor, comp)
    if not valid(actor) then return nil end
    if not valid(comp) then pcall(function() comp = actor.RootComponent end) end      -- §167.5 重叠查询只给角色，拿根部件算包围盒
    local cls, ext, how
    pcall(function() cls = shortName(full(actor:GetClass())) end)
    local function take(e, tag)
        if ext or type(e) ~= "table" then return end
        local x, y, z
        pcall(function() x, y, z = e.X, e.Y, e.Z end)
        if x and y and z and (x > 0 or y > 0 or z > 0) then ext, how = math.max(x, y, z), tag end
    end
    -- §167.4 实测（03:00）：拿到了物件，大小一直读不到（出参表没填）。出参先给好字段再传，几种办法挨个试，记下哪种管用
    pcall(function()
        local o, e = { X = 0.0, Y = 0.0, Z = 0.0 }, { X = 0.0, Y = 0.0, Z = 0.0 }
        local r1, r2 = actor:GetActorBounds(false, o, e)
        take(e, "GetActorBounds 出参"); take(r2, "GetActorBounds 返回值")
    end)
    if not ext and valid(comp) then
        pcall(function()
            if not valid(KSL) then KSL = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
            local o, e, r = { X = 0.0, Y = 0.0, Z = 0.0 }, { X = 0.0, Y = 0.0, Z = 0.0 }, {}
            local r1, r2 = KSL:GetComponentBounds(comp, o, e, r)
            take(e, "GetComponentBounds 出参"); take(r2, "GetComponentBounds 返回值")
        end)
    end
    if not ext and valid(comp) then
        pcall(function() local b = comp.Bounds; take(b and b.BoxExtent, "部件 Bounds") end)
    end
    if not ext then
        pcall(function() local rc = actor.RootComponent; local b = rc and rc.Bounds; take(b and b.BoxExtent, "根部件 Bounds") end)
    end
    if not actorInfoLogged then
        actorInfoLogged = true
        out("观战镜头：物件信息 %s → 类 %s，半边长 %s（%s）", full(actor), tostring(cls), ext and string.format("%.0f", ext) or "读不到", how or "几种办法都不行")
    end
    return cls, ext
end

-- §167.3 只在本机画面上藏 / 显示一个角色（不改碰撞、不发网络、不进存档）
-- 【适配】Actor:SetActorHiddenInGame(bool)
function E.setHidden(actor, hide)
    if not valid(actor) then return false end
    return pcall(function() actor:SetActorHiddenInGame(hide and true or false) end)
end

-- ============================================================ §167.5 观战镜头"管子"：查镜头和两人之间的物件 / 植被实例
-- 局部变量快到 200 个上限（03:1x 加完这段整个文件载不进）：这一段都挂在一张表上
local TUBE = { logged = {} }
-- 【适配】不调游戏（每种诊断只记一次日志）
function TUBE.log(k, fmt, ...) if not TUBE.logged[k] then TUBE.logged[k] = true; out(fmt, ...) end end

-- 球形区域里有碰撞的角色（世界静态 + 世界动态）。返回角色列表；第三个值 = 出错原因
-- 【适配】KismetSystemLibrary:SphereOverlapActors(世界上下文, 球心, 半径, {ObjectTypeQuery1, ObjectTypeQuery2}, 类过滤 nil, 忽略列表, OutActors 出参)
function TUBE.overlapActors(ctxObj, pos, r, ignore)
    if not valid(KSL) then KSL = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
    if not (valid(KSL) and valid(ctxObj)) then return {}, "找不到 KismetSystemLibrary / 世界上下文" end
    local outA = {}
    local ok, r1, r2 = pcall(function() return KSL:SphereOverlapActors(ctxObj, pos, r, { 0, 1 }, nil, ignore or {}, outA) end)
    if not ok then return {}, "SphereOverlapActors 报错：" .. tostring(r1) end
    local list = {}
    local src = (#outA > 0 and outA) or (type(r2) ~= "boolean" and r2) or outA
    -- 03:24 实测：出参 6 个、全被当成无效 —— 出参表里的元素还要 :get() 才是对象
    eachArr(src, function(_, a)
        if not valid(a) then pcall(function() a = a:get() end) end
        if not valid(a) then pcall(function() a = a:Get() end) end
        if valid(a) then list[#list + 1] = a end
    end)
    TUBE.log("ov", "观战镜头管子：SphereOverlapActors 返回 %s，出参 %d 个，第二返回值 %s → %d 个物件", tostring(r1), #outA, type(r2), #list)
    return list
end

-- 场景里所有实例化静态网格组件（植被、成片的栅栏 / 石头都在这里），带包围球；找一次很慢，调用方别太勤
-- 【适配】FindAllOf("FoliageInstancedStaticMeshComponent" / "HierarchicalInstancedStaticMeshComponent" / "InstancedStaticMeshComponent")、KismetSystemLibrary:GetComponentBounds
function TUBE.hismList()
    local list, all, seen, cnt, t0 = {}, {}, {}, {}, os.clock()
    -- 03:24 实测 HierarchicalInstancedStaticMeshComponent 一个都没找到：植被可能是子类 / 普通实例化网格，几种类名都找、按路径去重
    for _, cls in ipairs({ "FoliageInstancedStaticMeshComponent", "HierarchicalInstancedStaticMeshComponent", "InstancedStaticMeshComponent" }) do
        local got = FindAllOf(cls) or {}
        cnt[#cnt + 1] = cls .. " " .. #got
        for _, c in ipairs(got) do
            local k = valid(c) and full(c)
            if k and not seen[k] then seen[k] = true; all[#all + 1] = c end
        end
    end
    if not valid(KSL) then KSL = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
    for _, c in ipairs(all) do
        if valid(c) then
            local o, e, rr = { X = 0.0, Y = 0.0, Z = 0.0 }, { X = 0.0, Y = 0.0, Z = 0.0 }, {}
            local okB, r1, r2, r3 = pcall(function() return KSL:GetComponentBounds(c, o, e, rr) end)
            local rad
            pcall(function() rad = math.sqrt(e.X * e.X + e.Y * e.Y + e.Z * e.Z) end)
            local nm = full(c) or ""
            -- 03:41 实测缩掉了河流水面模拟的触发器：水面 / 触发器 / 体积这类不碰
            local skip = nm:find("Water", 1, true) or nm:find("Trigger", 1, true) or nm:find("Volume", 1, true)
            if rad and rad > 0 and not skip then list[#list + 1] = { comp = c, o = { X = o.X, Y = o.Y, Z = o.Z }, r = rad } end
        end
    end
    TUBE.log("hl", "观战镜头管子：实例化网格组件 %d 个（%s），读到包围盒 %d 个，用时 %.0f ms", #all, table.concat(cnt, " / "), #list, (os.clock() - t0) * 1000)
    return list
end

-- 组件里和球相交的实例序号
-- 【适配】InstancedStaticMeshComponent:GetInstancesOverlappingSphere(球心, 半径, bSphereInWorldSpace=true) → TArray<int32>
function TUBE.hismInstancesIn(comp, pos, r)
    local idx = {}
    local ok, arr = pcall(function() return comp:GetInstancesOverlappingSphere(pos, r, true) end)
    if not ok then TUBE.log("hi", "!! 观战镜头管子：GetInstancesOverlappingSphere 报错：%s", tostring(arr)); return idx end
    local raw = 0
    eachArr(arr, function(_, v)
        raw = raw + 1
        if type(v) ~= "number" then pcall(function() v = v:get() end) end
        if type(v) ~= "number" then pcall(function() v = v:Get() end) end
        if type(v) == "number" then idx[#idx + 1] = v end
    end)
    if raw > 0 then TUBE.log("hi1", "观战镜头管子：GetInstancesOverlappingSphere 第一次有结果：%d 个，认出序号 %d 个（返回值类型 %s）", raw, #idx, type(arr)) end
    return idx
end

-- 实例变换（世界坐标）；读不到给 nil
-- 【适配】InstancedStaticMeshComponent:GetInstanceTransform(序号, OutInstanceTransform 出参, bWorldSpace=true)
function TUBE.hismXf(comp, i)
    local xf = { Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 }, Translation = { X = 0.0, Y = 0.0, Z = 0.0 }, Scale3D = { X = 0.0, Y = 0.0, Z = 0.0 } }
    local ok, r1, r2 = pcall(function() return comp:GetInstanceTransform(i, xf, true) end)
    if not ok then TUBE.log("gx", "!! 观战镜头管子：GetInstanceTransform 报错：%s", tostring(r1)); return nil end
    if (xf.Scale3D.X == 0 and xf.Scale3D.Y == 0) and type(r2) == "table" then xf = r2 end
    local okR, out1 = pcall(function()
        return { Rotation = { X = xf.Rotation.X, Y = xf.Rotation.Y, Z = xf.Rotation.Z, W = xf.Rotation.W },
                 Translation = { X = xf.Translation.X, Y = xf.Translation.Y, Z = xf.Translation.Z },
                 Scale3D = { X = xf.Scale3D.X, Y = xf.Scale3D.Y, Z = xf.Scale3D.Z } }
    end)
    if not okR or (out1.Scale3D.X == 0 and out1.Scale3D.Y == 0 and out1.Scale3D.Z == 0) then
        TUBE.log("gx0", "!! 观战镜头管子：实例变换读不到（缩放全 0）")
        return nil
    end
    return out1
end

-- 写实例变换（只改本机画面）；最后一个 true = 立刻刷新渲染
-- 【适配】InstancedStaticMeshComponent:UpdateInstanceTransform(序号, 变换, bWorldSpace=true, bMarkRenderStateDirty=true, bTeleport=true)
function TUBE.hismSetXf(comp, i, xf)
    local ok, r = pcall(function() return comp:UpdateInstanceTransform(i, xf, true, true, true) end)
    if not ok then TUBE.log("ux", "!! 观战镜头管子：UpdateInstanceTransform 报错：%s", tostring(r)) end
    return ok
end

-- 组件网格本身的半边长（不含缩放）
-- 【适配】InstancedStaticMeshComponent.StaticMesh:GetBoundingBox() → FBox{Min, Max}
function TUBE.meshHalf(comp)
    local h
    pcall(function()
        local b = comp.StaticMesh:GetBoundingBox()
        h = math.max(b.Max.X - b.Min.X, b.Max.Y - b.Min.Y, b.Max.Z - b.Min.Z) / 2
    end)
    return h
end

-- §167.6 竹子是什么：数几类组件 / 角色，再把离 pos 最近的网格组件和它们的模型名记下来（只读，一次性，可能卡一下）
-- 【适配】FindAllOf(各类名)、SceneComponent:K2_GetComponentLocation()、StaticMeshComponent.StaticMesh、UObject:GetOuter()
function TUBE.probe(pos)
    local t0 = os.clock()
    local counts = {}
    for _, cls in ipairs({ "StaticMeshComponent", "InstancedStaticMeshComponent", "HierarchicalInstancedStaticMeshComponent",
                           "FoliageInstancedStaticMeshComponent", "GrassInstancedStaticMeshComponent", "InstancedFoliageActor",
                           "StaticMeshActor", "LandscapeProxy", "LandscapeStreamingProxy", "PCGComponent", "InstancedActorsManager" }) do
        local ok, got = pcall(FindAllOf, cls)
        counts[#counts + 1] = cls .. "=" .. ((ok and got) and #got or 0)
    end
    out("观战镜头探针：组件 / 角色数量 %s", table.concat(counts, " "))
    local near = {}
    local all = FindAllOf("StaticMeshComponent") or {}
    for _, c in ipairs(all) do
        local l
        pcall(function() l = c:K2_GetComponentLocation() end)
        if l then
            local d = math.sqrt((l.X - pos.X) ^ 2 + (l.Y - pos.Y) ^ 2 + (l.Z - pos.Z) ^ 2)
            if d < 2500 then near[#near + 1] = { c = c, d = d } end
        end
    end
    table.sort(near, function(x, y) return x.d < y.d end)
    for i = 1, math.min(15, #near) do
        local c, mesh, owner = near[i].c, "?", "?"
        pcall(function() mesh = shortName(full(c.StaticMesh)) end)
        pcall(function() owner = shortName(full(c:GetOwner())) end)
        out("  探针 %2d：%.0f 厘米 %s（模型 %s，属于 %s）", i, near[i].d, shortName(full(c)), mesh, owner)
    end
    out("观战镜头探针：25 米内的网格组件 %d 个（共 %d 个），用时 %.0f ms", #near, #all, (os.clock() - t0) * 1000)
end

local floorErr     -- §168 floorBelow 用
-- §168 落点下面有没有地：从 pos 上方 50 往下打一条射线（复用上面的 traceHit，Visibility，bIgnoreSelf 忽略 actor 自己），
-- depth 以内碰到东西 = 有地。返回 true / false，碰到时第二个值是地面 Z（OutHit 没填回来就是 nil）；
-- 射线调用不了返回 nil = 不知道（调用方按以前的做法），只记一次日志。
-- 注意：远处的地形没加载时也是 false（分不清"没加载"和"真是虚空"），调用方自己按距离判断
-- 【适配】traceHit(actor, pos+50, pos-depth, {})
local function floorBelow(actor, pos, depth)
    if not (valid(actor) and pos) or floorErr then return nil end
    local h, err = traceHit(actor, { X = pos.X, Y = pos.Y, Z = pos.Z + 50.0 }, { X = pos.X, Y = pos.Y, Z = pos.Z - (depth or 800.0) }, {})
    if h then return true, h.Z end
    if err and err:find("OutHit", 1, true) then return true, nil end      -- 打到了，只是没拿到碰撞点
    if err then
        floorErr = err
        out("!! 地面探测（LineTraceSingle）用不了，传送防虚空退回只看高度：%s", err)
        return nil
    end
    return false
end

-- §245 Snap 的距离门槛：BP_LightAttack_Snap_Base / BP_HeavyAttack_Snap_Base 的 K2_CanActivateAbility 名字表里是
--   HasLockTarget + Is Snap Target Near（输出 Near）+ Vector_Distance2D 和 Min Snap Range 比大小
--   （CallFunc_LessEqual_DoubleDouble / Greater_DoubleDouble / Vector_Distance2DSquared）+ IsComplexPathValid + IsAbilityActive。
-- 19:08 / 19:09 / 19:17 复测：替身瞄着你（HasLockTarget=true）但 1.5 米贴脸，4 个 Snap 全是 false；而 PvP 3–10 米
-- （00:33 / 01:19 / 14:12）能放出来。所以"太近"是游戏自己的门槛，不是替身放不出。这里只读技能 CDO 上的
-- Min Snap Range / FarSnap / Target Handler，main.lua 放之前先站到范围外（读不到就按默认 300 cm 处理）。
-- 返回 { min = 数 / nil, far = 数 / nil, handler = 标签名 / nil, from = "CDO" / "实例" / "没有这个技能" }；没有返回 nil
-- 【适配】ASC.ActivatableAbilities.Items[i].Ability（CDO）字段（同 abilityField，只读）
function LO.snapInfo(actor, clsName)
    if not (valid(actor) and clsName) then return nil end
    local minR, from = abilityField(actor, clsName, "Min Snap Range")
    local far = abilityField(actor, clsName, "FarSnap")
    local h = abilityField(actor, clsName, "Target Handler")
    local tag
    if h ~= nil then
        local okT, tn = pcall(function() return rawProp(h, "TagName") end)
        if okT and tn ~= nil then tag = fnameStr(tn) end
    end
    return { min = tonumber(minR), far = tonumber(far), handler = tag, from = from }
end

-- §245 切刀斩 / 冲刺切刀斩的门槛（§166 诊断里武器组件上的换武器冷却）：Can Active Switch Attack 看的是
-- GetCurrentChangeWeaponCooldown；替身连续试切刀斩时冷却一直挂着，技能就一直是 false。放之前清一次换武器冷却。
-- 返回 true = 调用成功（不等于冷却真的归零，日志里看后续放不放得出）
-- 【适配】Character Weapons Component:ResetChangeWeaponCooldowns()
function LO.swtCooldown(actor)
    local cwc = valid(actor) and rawProp(actor, "Character Weapons Component") or nil
    if not valid(cwc) then return false end
    local ok = pcall(function() cwc:ResetChangeWeaponCooldowns() end)
    return ok
end

-- ============================================================ §92 蓄力招探针（只读，不改玩法）

-- 当前蒙太奇 + 段落名 + 位置；没有在播返回 nil。段落名读不到是 "?"
-- 【适配】AnimInstance:Montage_GetCurrentSection(蒙太奇) → FName
local function montageSection(actor)
    local an, mt, name, pos = activeMontage(actor)
    if not an then return nil end
    local ok, s = pcall(function() return an:Montage_GetCurrentSection(mt) end)
    return name, (ok and s ~= nil) and (fnameStr(s) or "?") or "?", pos
end

-- 技能清单里叫 name 的那一格的输入状态：{ id = InputID, pressed = InputPressed, active = ActiveCount }；找不到 nil。
-- 逐格查类名（和整遍重建一样贵，~10–40 ms），只在探针开头用、有次数上限
-- 【适配】ASC.ActivatableAbilities.Items[i].{Ability:GetClass(), InputID, InputPressed, ActiveCount}
local function specInput(actor, name)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil end
    local res
    eachArr(items, function(_, spec)
        if res then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end          -- v0.27.7 空对象不调 GetClass（§90）
        local okC, cls = pcall(function() return ab:GetClass() end)
        if okC and shortName(full(cls)) == name then
            res = { id = rawProp(spec, "InputID"), pressed = rawProp(spec, "InputPressed"), active = rawProp(spec, "ActiveCount") }
        end
    end)
    return res
end

-- 游戏自己的输入系统（PBZ.exe 字符串：/Script/SGameInputSystem 的 SGameInputComponent / SGameInputHandler / SGameInputUtils，
-- 资产里蓄力招用 GetSGameInputComponent → IsHolding、OnRelease / OnEarlyRelease / OnSuccessHold）和 GAS 的手动按键入口，
-- 只做反射和查找：类上的函数名（带参数名）、属性名；场上每个 SGameInputComponent 挂在谁身上；ASC 的几个函数在不在。
-- 一个游戏函数都不调用（不知道参数就盲调在 UE4SS 里崩过，§17 / §90）。返回若干行文字
local INPUT_CLASSES = { "/Script/SGameInputSystem.SGameInputComponent", "/Script/SGameInputSystem.SGameInputHandler",
                        "/Script/SGameInputSystem.SGameInputUtils" }
local ASC_FUNCS = { "PressInputID", "ReleaseInputID", "ServerSetInputPressed", "ServerSetInputReleased",
                    "AbilityLocalInputPressed", "AbilityLocalInputReleased", "ServerSetReplicatedEvent" }
-- 【适配】StaticFindObject(/Script/…) + UStruct:ForEachFunction / ForEachProperty（只取名字）+ FindAllOf("SGameInputComponent") + GetOwner
local function inputProbe(p1, pup)
    local lines = {}
    for _, path in ipairs(INPUT_CLASSES) do
        local cls = StaticFindObject(path)
        if not valid(cls) then lines[#lines + 1] = path .. "：找不到"
        else
            local fns, props = {}, {}
            pcall(function()
                cls:ForEachFunction(function(f)
                    local args = {}
                    pcall(function() f:ForEachProperty(function(p) args[#args + 1] = fnameStr(p:GetFName()) or "?" end) end)
                    fns[#fns + 1] = (fnameStr(f:GetFName()) or "?") .. "(" .. table.concat(args, ",") .. ")"
                end)
            end)
            pcall(function() cls:ForEachProperty(function(p) props[#props + 1] = fnameStr(p:GetFName()) or "?" end) end)
            lines[#lines + 1] = string.format("%s：函数 %d 个 %s；属性 %d 个 %s", path, #fns, table.concat(fns, " "), #props, table.concat(props, " "))
        end
    end
    local all = FindAllOf("SGameInputComponent")
    local own = {}
    for _, c in pairs(all or {}) do
        if valid(c) then
            local ok, o = pcall(function() return c:GetOwner() end)
            local who = not (ok and valid(o)) and "?" or sameObj(o, p1) and "玩家1" or sameObj(o, pup) and "替身"
                or sameObj(o, rawProp(p1, "Controller")) and "玩家1的控制器" or sameObj(o, rawProp(pup, "Controller")) and "替身的控制器"
                or short(pathOf(o))
            own[#own + 1] = who
        end
    end
    lines[#lines + 1] = string.format("SGameInputComponent 实例 %d 个：%s", #own, #own > 0 and table.concat(own, "，") or "无")
    local have = {}
    for _, f in ipairs(ASC_FUNCS) do
        have[#have + 1] = f .. "=" .. (valid(StaticFindObject("/Script/GameplayAbilities.AbilitySystemComponent:" .. f)) and "有" or "无")
    end
    lines[#lines + 1] = "ASC 函数：" .. table.concat(have, " ")
    return lines
end

-- §92 角色现在按着哪些输入：它自己和它控制器上的 SGameInputComponent 的 HoldingInputs（18:29 实测玩家1 和玩家1的控制器
-- 各有一个，替身没有）。只读属性，不调组件上的函数。返回 { 输入名 = true }；没有组件 / 读不到返回 nil, 原因。
-- 组件按角色缓存；找不到时 5 秒内不再 FindAllOf。容器类型不知道（TArray / TSet / TMap），ForEach 两个参数里取不是下标的那个
local HOLDC = {}
-- 【适配】FindAllOf("SGameInputComponent") + GetOwner 挑出角色 / 控制器的；读 HoldingInputs，ForEach 取元素（RemoteUnrealParam:get）的名字
local function holdingInputs(actor, requireComplete)
    if not valid(actor) then return nil, "没有角色" end
    local key = pathOf(actor)
    local c = HOLDC[key]
    local stale = not c or (c.comps and #c.comps > 0 and not valid(c.comps[1]))
    if stale or (#c.comps == 0 and os.clock() - c.at > 5.0) then
        local ctl = rawProp(actor, "Controller")
        c = { at = os.clock(), comps = {} }
        for _, x in pairs(FindAllOf("SGameInputComponent") or {}) do
            if valid(x) then
                local ok, o = pcall(function() return x:GetOwner() end)
                if ok and (sameObj(o, actor) or (valid(ctl) and sameObj(o, ctl))) then c.comps[#c.comps + 1] = x end
            end
        end
        HOLDC[key] = c
    end
    if #c.comps == 0 then return nil, "没有输入组件" end
    local names, read = {}, false
    local function add(o)
        if o == nil or type(o) == "number" then return false end
        local okG, v = pcall(function() return o:get() end)
        if okG and v ~= nil then o = v end
        if not valid(o) then return false end
        if not requireComplete then names[shortName(full(o)) or "?"] = true; return true end
        local n = shortName(full(o))
        if type(n) ~= "string" or n == "" or n == "?" or n == "<invalid>" then return false end
        names[n] = true
        return true
    end
    for _, comp in ipairs(c.comps) do
        if requireComplete and not valid(comp) then
            HOLDC[key] = nil -- Rebuild ownership after controller/component replacement.
            return nil, "输入组件已失效"
        end
        local h = rawProp(comp, "HoldingInputs")
        local elementBad = false
        local ok = h ~= nil and pcall(function()
            h:ForEach(function(a, b)
                if not add(type(a) == "number" and b or a) then elementBad = true end
            end)
        end)
        if requireComplete and (not ok or elementBad) then return nil, "HoldingInputs 读取不完整" end
        if ok then read = true end
    end
    if not read then return nil, "HoldingInputs 读不到 / 遍历失败" end
    return names
end

-- §173.12 开打那一刻清掉读秒里按下 / 缓冲住的键（用户："开打时清掉"）：角色 / 控制器上的 SGameInputComponent 的 HoldingInputs 清空，
-- 再试几个"清输入缓冲"的函数名（没有的 pcall 失败，跳过）。不调 PlayerController::FlushPressedKeys：它在引擎里是普通 C++ 虚函数、
-- 不是 UFUNCTION，UE4SS 的 Lua 调不到（15:20 实测一直"失败"）；实测清 HoldingInputs + main.lua CDL 兜底已经够用（按住的重击开打后没放出来）。
-- 第一次调时把输入组件上名字带 Input / Buffer / Cache 的函数列进返回的说明（给下次找真正的缓冲清空函数用）。返回 说明
-- 包在 do … end 里、函数挂在 HOLDC.flushRun（HOLDC 的其它键都是角色路径）：写的时候文件顶层局部变量正好到 Lua 上限 200 个（§173.13 已降到 147）
do
local FLUSH = { probed = false, FNS = { "ClearInput", "ClearInputs", "ClearAllInputs", "ClearInputBuffer", "ClearBufferedInputs",
                "ClearCacheInput", "ClearCachedInput", "FlushInput", "FlushInputs", "ResetInput", "ResetInputs" } }
-- 【适配】SGameInputComponent.HoldingInputs:Empty() + 组件上上述名字的无参函数 + UClass:ForEachFunction（只第一次）
function FLUSH.run(actor)
    if not valid(actor) then return "没有角色" end
    local parts = {}
    holdingInputs(actor)                                  -- 顺便把输入组件找出来（HOLDC 缓存）
    local c = HOLDC[pathOf(actor)]
    for i, comp in ipairs(c and c.comps or {}) do
        local h = rawProp(comp, "HoldingInputs")
        local okE = h ~= nil and pcall(function() h:Empty() end)
        local called = {}
        for _, fn in ipairs(FLUSH.FNS) do
            if pcall(function() comp[fn](comp) end) then called[#called + 1] = fn end
        end
        parts[#parts + 1] = string.format("输入组件#%d HoldingInputs 清空%s%s", i, okE and "成功" or "失败",
            #called > 0 and ("，调了 " .. table.concat(called, ",")) or "")
        if not FLUSH.probed then
            local fns = {}
            pcall(function()
                comp:GetClass():ForEachFunction(function(f)
                    local n = fnameStr(f:GetFName())
                    if n:find("Input") or n:find("Buffer") or n:find("Cache") then fns[#fns + 1] = n end
                end)
            end)
            parts[#parts + 1] = "组件函数（只这一次）：" .. (#fns > 0 and table.concat(fns, ",") or "列不出")
        end
    end
    FLUSH.probed = true
    if not (c and #c.comps > 0) then parts[#parts + 1] = "没有输入组件" end
    return table.concat(parts, "；")
end
HOLDC.flushRun = FLUSH.run

-- §238 开战点：角色胶囊体的半高 / 半径（探落点用）。读不到给 90 / 42
-- 【适配】Character.CapsuleComponent:GetScaledCapsuleHalfHeight / GetScaledCapsuleRadius
function E.capsuleSize(actor)
    local half, rad = 90.0, 42.0
    local cap = valid(actor) and rawProp(actor, "CapsuleComponent") or nil
    if valid(cap) then
        pcall(function() local v = tonumber(cap:GetScaledCapsuleHalfHeight()); if v and v > 10 then half = v end end)
        pcall(function() local v = tonumber(cap:GetScaledCapsuleRadius()); if v and v > 5 then rad = v end end)
    end
    return half, rad
end

-- §238 开战点标记：在世界里某个点放一个 Niagara 特效（默认不挂在角色上、不自动销毁），返回组件 / nil, 错误
-- §246 autoDestroy=true：一次性特效放完自己销毁（火流星补的场地特效用这个，免得一直留在场上）
-- 【适配】LoadAsset NiagaraSystem + Default__NiagaraFunctionLibrary:SpawnSystemAtLocation(世界上下文, 特效, 位置, 朝向, 缩放, bAutoDestroy, bAutoActivate, 池化 0, bPreCullCheck)
function E.spawnFxAt(ctx, path, loc, scale, autoDestroy)
    if not valid(ctx) then return nil, "没有世界上下文" end
    local sys = LO.geClass(path)
    if not sys then return nil, "找不到特效 " .. path end
    local lib = StaticFindObject("/Script/Niagara.Default__NiagaraFunctionLibrary")
    if not valid(lib) then return nil, "找不到 NiagaraFunctionLibrary" end
    local sc = scale or 1.0
    local ok, r = pcall(function()
        return lib:SpawnSystemAtLocation(ctx, sys, loc, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, { X = sc, Y = sc, Z = sc }, autoDestroy == true, true, 0, false)
    end)
    if not ok then return nil, "SpawnSystemAtLocation 报错：" .. tostring(r) end
    if not valid(r) then return nil, "SpawnSystemAtLocation 没返回组件" end
    return r
end

-- §238 特效组件还在放吗（一次性的特效放完就不 Active 了，调用方重放）
-- 【适配】NiagaraComponent:IsActive
function E.fxActive(c)
    if not valid(c) then return false end
    local ok, r = pcall(function() return c:IsActive() end)
    return ok and r == true
end

-- §246 只读：世界里现有的 Niagara 组件 / 子弹 Actor / 后处理组件，给"火流星对比"探针用（不生成、不改任何东西）。
-- 只返回对象本身的信息；相对施法者的位置由 main.lua 按放招那一刻的坐标算。
-- 返回 { { kind="Niagara"/"Bullet"/"PostProcess", id, cls, asset, owner, active, status,
--          loc={X,Y,Z}, scale="x/y/z", radius }, … }；读不到的字段为 nil
-- 【适配】FindAllOf("NiagaraComponent"/"BulletActorBase"/"PostProcessComponent"/"PostProcessVolume"/"BP_HuoLiuXing_Post_001_C")；NiagaraComponent:GetOwner/Asset/IsActive/K2_GetComponentLocation/RelativeScale3D/Bounds.BoxExtent；BulletActorBase:BulletOwnerAvatar/BulletStatus/BulletData/GetOwner/GetInstigator/K2_GetActorLocation/Bounds；PostProcessComponent/PostProcessVolume:GetOwner/K2_GetComponentLocation/Bounds
function E.worldFx()
    local list, seen = {}, {}
    local function clsOf(o)
        local ok, c = pcall(function() return o:GetClass() end)
        return ok and valid(c) and shortName(full(c)) or "?"
    end
    local function locOf(o)
        local ok, l = pcall(function() return o:K2_GetComponentLocation() end)
        if not (ok and l) then ok, l = pcall(function() return o:K2_GetActorLocation() end) end
        return ok and l or nil
    end
    local function scaleOf(o)
        local s
        pcall(function() s = o:GetActorScale3D() end)
        if not (s and s.X) then s = rawProp(o, "RelativeScale3D") end
        if s and s.X then return string.format("%.2f/%.2f/%.2f", s.X or 0, s.Y or 0, s.Z or 0) end
        return nil
    end
    local function radiusOf(o)
        local b = rawProp(o, "Bounds")
        if not b then b = rawProp(rawProp(o, "RootComponent"), "Bounds") end
        local e = b and rawProp(b, "BoxExtent")
        if e and e.X then return math.max(e.X or 0, e.Y or 0, e.Z or 0) end
        return nil
    end
    local function ownerName(o)
        local x = rawProp(o, "BulletOwnerAvatar")
        if not valid(x) then pcall(function() x = o:GetOwner() end) end
        if not valid(x) then pcall(function() x = o:GetInstigator() end) end
        if not valid(x) then return nil end
        return clsOf(x) .. " " .. pathOf(x)
    end
    local function add(kind, o, asset, active, status)
        local id = full(o)
        if id == "<invalid>" or seen[id] then return end
        seen[id] = true
        local loc = locOf(o)
        local ap
        if type(asset) == "string" then ap = asset
        elseif valid(asset) then ap = pathOf(asset) end
        list[#list + 1] = { kind = kind, id = id, cls = clsOf(o), asset = ap, owner = ownerName(o),
            active = active, status = status,
            loc = loc and { X = loc.X, Y = loc.Y, Z = loc.Z } or nil,
            scale = scaleOf(o), radius = radiusOf(o) }
    end
    local okC, cs = pcall(function() return FindAllOf("NiagaraComponent") end)
    for _, c in ipairs(okC and cs or {}) do
        if valid(c) then
            local okA, act = pcall(function() return c:IsActive() end)
            add("Niagara", c, rawProp(c, "Asset"), okA and act == true or nil, nil)
        end
    end
    local okB, bs = pcall(function() return FindAllOf("BulletActorBase") end)
    for _, b in ipairs(okB and bs or {}) do
        if valid(b) then add("Bullet", b, rawProp(b, "BulletData"), nil, rawProp(b, "BulletStatus")) end
    end
    for _, cls in ipairs({ "PostProcessComponent", "PostProcessVolume", "BP_HuoLiuXing_Post_001_C" }) do
        local okP, ps = pcall(function() return FindAllOf(cls) end)
        for _, p in ipairs(okP and ps or {}) do
            if valid(p) then add("PostProcess", p, nil, nil, nil) end
        end
    end
    return list
end

-- §228 硬直关输入：true = SetInputMode_UIOnlyEx(玩家控制器, 不给控件焦点)（引擎 GameViewportClient 不收输入，键盘 / 鼠标 / 手柄都不进游戏；
--   和鼠标面板不 focusable 时同一个调用，实测角色不动）；false = SetInputMode_GameOnly。返回 成功, 出错原因
-- 【适配】WidgetBlueprintLibrary.SetInputMode_UIOnlyEx / SetInputMode_GameOnly（main.lua inputMode 用的同一对函数）
-- §276（移植 0.33 分支 §269.4）0.33 内测："按准备的时候正在按方向键，开打后人一直往那个方向走不听使唤"；用户更正：倒计时关着输入时就在往前走。
-- 关输入（UIOnly）那一刻按着的键 Enhanced Input 还当按着、每帧照样出移动；关着期间松开的键游戏收不到"松开"，开回后还当按着。
-- 所以关和开都清按着的键：① EnhancedInputLibrary.FlushPlayerInput(控制器)（蓝图函数，内部就是 PlayerInput 的 FlushPressedKeys；
-- FlushPressedKeys 本身不是 UFUNCTION 调不到，§173.14）；② 不行再让 Enhanced Input 子系统重建映射、"按着的键松开之前一律不认"
-- （RequestRebuildControlMappings，bIgnoreAllPressedKeysUntilRelease）。结果写进 E.flushMsg 给日志
-- 【适配】Default__EnhancedInputLibrary:FlushPlayerInput、EnhancedInputLocalPlayerSubsystem:RequestRebuildControlMappings(FModifyContextOptions, 0)
function E.flushPressed(pc)
    local lib = StaticFindObject("/Script/EnhancedInput.Default__EnhancedInputLibrary")
    if valid(lib) then
        local ok, err = pcall(function() lib:FlushPlayerInput(pc) end)
        if ok then return "FlushPlayerInput 成功" end
        E.flushErr = tostring(err)
    end
    local player = rawProp(pc, "Player")
    local okS, subs = pcall(function() return FindAllOf("EnhancedInputLocalPlayerSubsystem") end)
    for _, x in pairs(okS and subs or {}) do
        local okO, o = pcall(function() return x:GetOuter() end)
        if valid(x) and okO and sameObj(o, player) then
            local ok, err = pcall(function()
                x:RequestRebuildControlMappings({ bIgnoreAllPressedKeysUntilRelease = true, bForceImmediately = true, bNotifyUserSettings = false }, 0)
            end)
            return ok and ("FlushPlayerInput 不行（" .. tostring(E.flushErr) .. "），改用重建映射、按着的键松开前不认：成功")
                or ("!! 清按着的键都失败：FlushPlayerInput " .. tostring(E.flushErr) .. "；重建映射 " .. tostring(err))
        end
    end
    return "!! 清按着的键失败：FlushPlayerInput " .. tostring(E.flushErr) .. "；没找到 Enhanced Input 子系统"
end

-- §228 关 / 开输入（说明见上面 §228 那段）；§276 关和开都顺带 E.flushPressed
-- 【适配】WidgetBlueprintLibrary.SetInputMode_UIOnlyEx / SetInputMode_GameOnly
function E.gameInputBlock(on)
    local pc = getP1PC()
    if not valid(pc) then return false, "没有玩家控制器" end
    local ok, err = pcall(function()
        local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        if not valid(lib) then error("找不到 WidgetBlueprintLibrary") end
        if on then lib:SetInputMode_UIOnlyEx(pc, nil, 0, false) else lib:SetInputMode_GameOnly(pc, false) end
    end)
    if not ok then return false, tostring(err) end
    do      -- §276 关和开都清：关的那一刻按着的键（倒计时开始时按着前进）会让人在关着输入时一直往前走，开回时再清一次关着期间松开的
        local okF, msg = pcall(E.flushPressed, pc)
        E.flushMsg = okF and msg or ("!! 清按着的键出错：" .. tostring(msg))
    end
    return true
end
end

-- §260 对局里不能开界面：把游戏开界面的输入映射从本机玩家身上摘掉、打完挂回去。
--   IMC_HUDInput = Esc 系统菜单（IA_PushGameSystemMenu）/ 地图（IA_Map）/ 拍照（IA_TakePhoto）/ 感知（IA_Sense_Default）；
--   IMC_Interaction = 交互键（神龛、NPC、宝箱会开界面）。资产名字表里查的（HANDOVER §260），游戏 C++ 自己加的，优先级读不到资产，运行时问子系统
-- 【适配】EnhancedInputLocalPlayerSubsystem（Outer = 玩家1 的 LocalPlayer）:HasMappingContext(IMC, 出参优先级) /
--   RemoveMappingContext(IMC, FModifyContextOptions) / AddMappingContext(IMC, 优先级, FModifyContextOptions)
do
local UICTX = { "/Game/PBZContent/Input/IMC_HUDInput.IMC_HUDInput", "/Game/PBZContent/Input/IMC_Interaction.IMC_Interaction" }
-- §461.1 11-26 用户确认"观战时按攻击之类的会显示血条"：观战（藏着、冻住）时把出招类输入整组摘掉、退出观战挂回。
--   IMC_Default = 轻 / 重攻击、跳、影之武装、大招、锁定、红光闪避；IMC_Deflect = 闪避 / 格挡 / 精防 / 架势；IMC_Execution = 处决；
--   IMC_ChangeWeapon = 切武器 / 切影之武装；IMC_HUDInput_Meidicne = 上下格喝药（资产名本来就拼错）。
--   看视角的 IMC_Locomotion 不摘（自由视角要转镜头）。组名 / 里面的 IA 是 utoc 里读 IMC_* 资产名字表查的
E.COMBAT_CTX = {
    "/PBZInput/IMC_Default.IMC_Default", "/PBZInput/IMC_Deflect.IMC_Deflect", "/PBZInput/IMC_Execution.IMC_Execution",
    "/PBZInput/IMC_ChangeWeapon.IMC_ChangeWeapon", "/Game/PBZContent/Input/IMC_HUDInput_Meidicne.IMC_HUDInput_Meidicne",
}
-- 【适配】玩家1 的 LocalPlayer（PlayerController.Player）+ FindAllOf("EnhancedInputLocalPlayerSubsystem") 里 Outer 是它的那个
local function eiSub()
    local pc = getP1PC()
    local lp = valid(pc) and rawProp(pc, "Player") or nil
    if not valid(lp) then return nil, "没有玩家1 的 LocalPlayer" end
    local okS, subs = pcall(function() return FindAllOf("EnhancedInputLocalPlayerSubsystem") end)
    for _, x in pairs((okS and subs) or {}) do
        local okO, o = pcall(function() return x:GetOuter() end)
        if valid(x) and okO and sameObj(o, lp) then return x end
    end
    return nil, "没找到玩家1 的 Enhanced Input 子系统"
end
-- 【适配】FModifyContextOptions：摘 / 挂输入映射时忽略已按下的键、立刻生效、不通知用户设置
local function ctxOpts()
    return { bIgnoreAllPressedKeysUntilRelease = true, bForceImmediately = true, bNotifyUserSettings = false }
end
-- 挂着返回 true, 优先级（读不到写 nil）；没挂返回 false
-- 【适配】EnhancedInputLocalPlayerSubsystem:HasMappingContext(IMC, 出参优先级)
local function hasCtx(sub, c)
    local o = {}
    local okH, has, p2 = pcall(function() return sub:HasMappingContext(c, o) end)
    if not okH then return nil, nil, tostring(has) end
    if has ~= true then return false end
    local pr = type(p2) == "number" and p2 or nil
    if not pr then
        for _, v in pairs(o) do if type(v) == "number" then pr = v; break end end
    end
    return true, pr and math.floor(pr) or nil
end
-- 摘：返回 摘掉的列表（给 uiCtxRestore）, 日志说明
-- 【适配】EnhancedInputLocalPlayerSubsystem:RemoveMappingContext(IMC, FModifyContextOptions)，摘完再 HasMappingContext 核对
-- §461.1 paths 不传 = UICTX（§260 开界面那两组）；观战传 E.COMBAT_CTX
function E.uiCtxStrip(paths)
    local sub, why = eiSub()
    if not sub then return {}, why end
    local got, parts = {}, {}
    for _, path in ipairs(paths or UICTX) do
        local nm = path:match("%.([%w_]+)$")
        local c = StaticFindObject(path)
        if not valid(c) then parts[#parts + 1] = nm .. " 没加载"
        else
            local has, pr, err = hasCtx(sub, c)
            if has == nil then parts[#parts + 1] = nm .. " 查询失败 " .. tostring(err)
            elseif not has then parts[#parts + 1] = nm .. " 本来没挂"
            else
                local okR, errR = pcall(function() sub:RemoveMappingContext(c, ctxOpts()) end)
                if not okR then okR, errR = pcall(function() sub:RemoveMappingContext(c, {}) end) end
                local still = hasCtx(sub, c)
                if okR and still == false then
                    got[#got + 1] = { path = path, name = nm, prio = pr }
                    parts[#parts + 1] = string.format("%s 已摘（原优先级 %s）", nm, pr and tostring(pr) or "读不到，挂回时按 0")
                else
                    parts[#parts + 1] = string.format("%s !! 摘不掉（%s）", nm, okR and "调用成功但还挂着" or tostring(errR))
                end
            end
        end
    end
    return got, table.concat(parts, "；")
end
-- 挂回 uiCtxStrip 摘掉的（只挂回摘过的；游戏自己又挂上了就不动）。返回 全部成功, 日志说明
-- 【适配】EnhancedInputLocalPlayerSubsystem:AddMappingContext(IMC, 优先级, FModifyContextOptions)
function E.uiCtxRestore(list)
    if not list or #list == 0 then return true, "没有要挂回的" end
    local sub, why = eiSub()
    if not sub then return false, why end
    local allOk, parts = true, {}
    for _, it in ipairs(list) do
        local c = StaticFindObject(it.path)
        if not valid(c) then parts[#parts + 1] = it.name .. " 没加载（换图后游戏会自己挂）"
        elseif hasCtx(sub, c) == true then parts[#parts + 1] = it.name .. " 游戏已经挂回"
        else
            local pr = it.prio or 0
            local okA, errA = pcall(function() sub:AddMappingContext(c, pr, ctxOpts()) end)
            if not okA then okA, errA = pcall(function() sub:AddMappingContext(c, pr, {}) end) end
            if okA and hasCtx(sub, c) == true then parts[#parts + 1] = string.format("%s 已挂回（优先级 %d）", it.name, pr)
            else
                allOk = false
                parts[#parts + 1] = string.format("%s !! 挂回失败（%s）", it.name, okA and "调用成功但没挂上" or tostring(errA))
            end
        end
    end
    return allOk, table.concat(parts, "；")
end
-- 兜底：界面还是开出来、游戏暂停了 → 取消暂停（界面留着，但游戏照常跑、照常挨打）
-- 【适配】GameplayStatics:SetGamePaused(世界上下文, false)
function E.unpause()
    local pc = getP1PC()
    if not valid(pc) then return false, "没有玩家控制器" end
    local ok, err = pcall(function() gstat():SetGamePaused(pc, false) end)
    return ok, ok and nil or tostring(err)
end
-- 11-26 游戏菜单真开着（Esc / 角色菜单）：IsGamePaused 之外还要有"谁暂停的"（WorldSettings.PauserPlayerState）。
-- 相机 mod UUU 的小键盘 0 暂停把 UWorld::IsPaused 直接改成 true、不设暂停者——那不是菜单：模组照常显示 / 藏、不取消暂停。
-- 游戏里实测：Esc 菜单 paused=true pauser=有；UUU 暂停 paused=true pauser=没有。读不到暂停者（结构变了）按暂停算 = 旧行为
-- 【适配】GameplayStatics:IsGamePaused / Controller:GetWorld().PersistentLevel.WorldSettings.PauserPlayerState
function E.menuOpen()
    local pc = getP1PC()
    local okP, p = pcall(function() return gstat():IsGamePaused(pc) end)
    if not (okP and p == true) then return false end
    local okW, who = pcall(function() return pc:GetWorld().PersistentLevel.WorldSettings.PauserPlayerState end)
    if not okW then return true end
    local okV, v = pcall(valid, who)
    return okV and v == true
end
end

-- §140 输入状态同步第 1 步（只读探针）：蓄力招的"等松手"是 C++ 任务 UAbilityTask_WaitSInputHold（PBZ.exe 字符串：OnAlreadyRelease /
-- OnSuccessHold / OnEarlyRelease / OnSuccessRelease / RequiredTime，日志串"No InputAction available (CurrentInput=null, HoldInput=null)"）。
-- 替身走 OnAlreadyRelease。要让替身"按着"，先看清：任务上有哪些属性（输入从哪来）、玩家的输入组件里有什么（CurrentInput？）、
-- 组件有哪些函数。只反射 + 读，不调任何会改状态的函数
-- 一个值写成日志里的一小段：数字 / 布尔 / 字符串照写，对象写短路径，FName 写字符串，容器写元素个数和前几个
-- 【适配】UObject:IsValid / FName:ToString / TArray·TSet·TMap:ForEach（元素 :get()）
local function valStr(v)
    local t = type(v)
    if t == "number" or t == "boolean" or t == "string" or v == nil then return tostring(v) end
    if t ~= "userdata" then return t end
    if valid(v) then return short(pathOf(v)) end
    -- 容器（TArray / TSet / TMap）：ForEach 给 (下标, 元素) 或 (键, 值)；键值都写出来，值是结构体时列它的字段
    local function elemStr(x)
        local okG, g = pcall(function() return x:get() end)
        if okG and g ~= nil then x = g end
        if type(x) ~= "userdata" then return tostring(x) end
        if valid(x) then return shortName(full(x)) or "?" end
        local okS2, s2 = pcall(function() return x:ToString() end)
        if okS2 and type(s2) == "string" then return s2 end
        return "userdata"
    end
    local items, n = {}, 0
    local okE = pcall(function() v:ForEach(function(a, b)
        n = n + 1
        if n <= 4 then items[#items + 1] = (type(a) == "number" and "" or (elemStr(a) .. "→")) .. (b ~= nil and elemStr(b) or "") end
    end) end)
    if okE then return string.format("[%d 个%s]", n, n > 0 and (" " .. table.concat(items, ",")) or "") end
    local okS, sv = pcall(function() return v:ToString() end)
    if okS and type(sv) == "string" then return '"' .. sv .. '"' end
    return "userdata"
end

-- obj 类（含父类，最多 4 层）的全部属性 = 值，和带"pat"的函数（带参数名）
-- 【适配】UObject:GetClass / UStruct:ForEachProperty / ForEachFunction / GetSuperStruct + obj[属性名]
local function dumpObj(obj, fpat)
    local props, funcs = {}, {}
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    for _ = 1, 4 do
        if not valid(c) then break end
        local cn = shortName(full(c)) or "?"
        pcall(function()
            c:ForEachProperty(function(pp)
                local n = fnameStr(pp:GetFName())
                props[#props + 1] = n .. "=" .. valStr(rawProp(obj, n))
            end)
        end)
        if fpat then
            pcall(function()
                c:ForEachFunction(function(f)
                    local n = fnameStr(f:GetFName())
                    if n:find(fpat) then
                        local ps = {}
                        pcall(function() f:ForEachProperty(function(q) ps[#ps + 1] = fnameStr(q:GetFName()) end) end)
                        funcs[#funcs + 1] = cn .. "." .. n .. "(" .. table.concat(ps, ",") .. ")"
                    end
                end)
            end)
        end
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return table.concat(props, " "), table.concat(funcs, " ")
end

-- 返回日志行。who 只用来标注；actor 的输入组件（GetSGameInputComponent）+ 场上所有 WaitSInputHold 任务
-- 【适配】Default__SGameInputUtils:GetSGameInputComponent + FindAllOf("AbilityTask_WaitSInputHold") + 反射读属性
function E.holdTaskProbe(actor, who, withFuncs)
    local lines = {}
    local lib = StaticFindObject("/Script/SGameInputSystem.Default__SGameInputUtils")
    local ok, comp = pcall(function() return lib:GetSGameInputComponent(actor) end)
    if ok and valid(comp) then
        local pr, fn = dumpObj(comp, withFuncs and "." or nil)
        lines[#lines + 1] = string.format("%s 输入组件 %s 属性：%s", who, short(pathOf(comp)), pr)
        if withFuncs then lines[#lines + 1] = "输入组件函数：" .. fn end
    else
        lines[#lines + 1] = string.format("%s 没有输入组件（%s）", who, ok and "返回空" or tostring(comp))
    end
    -- 激光用的是 WaitSInputRelease（OnRelease / OnAlreadyRelease），另外两个顺带看
    for _, cls in ipairs({ "AbilityTask_WaitSInputRelease", "AbilityTask_WaitSInputHold", "AbilityTask_WaitSInputTrigger" }) do
        local tasks = FindAllOf(cls) or {}
        lines[#lines + 1] = string.format("场上 %s 任务 %d 个", cls, #tasks)
        local k = 0
        for _, t in pairs(tasks) do
            if valid(t) and k < 3 then
                k = k + 1
                local pr, fn = dumpObj(t, (withFuncs and k == 1) and "." or nil)
                lines[#lines + 1] = string.format("任务 %s 属性：%s", short(pathOf(t)), pr)
                if fn ~= "" then lines[#lines + 1] = "任务函数：" .. fn end
            end
        end
    end
    -- 角色身上的蓝图组件"Ability Input Component"（玩家激光技能的同名变量指向它，替身的是空）
    local aic = rawProp(actor, "Ability Input Component")
    if valid(aic) then
        local pr, fn = dumpObj(aic, withFuncs and "." or nil)
        lines[#lines + 1] = string.format("%s 角色的 Ability Input Component = %s（%s）属性：%s", who, short(pathOf(aic)),
            shortName(full(aic:GetClass())) or "?", pr)
        if withFuncs and fn ~= "" then lines[#lines + 1] = "Ability Input Component 函数：" .. fn end
    else
        lines[#lines + 1] = string.format("%s 角色的 Ability Input Component = %s", who, valStr(aic))
    end
    -- 激光技能实例：名字带 Input 的属性 / 函数（SInputAbilityInterface 给技能"我认哪个键"？）
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    eachArr(items, function(_, spec)
        local ab = rawProp(spec, "Ability")
        if not valid(ab) or not (shortName(full(ab:GetClass())) or ""):find("DuYan_Bow_Laser", 1, true) then return end
        local inst
        eachArr(rawProp(spec, "NonReplicatedInstances"), function(_, x) if valid(x) then inst = x end end)
        local o = inst or ab
        local list = {}
        pcall(function()
            local c = o:GetClass()
            for _ = 1, 6 do
                if not valid(c) then break end
                local cn = shortName(full(c)) or "?"
                c:ForEachProperty(function(pp)
                    local n = fnameStr(pp:GetFName())
                    if n:find("Input") then list[#list + 1] = cn .. "." .. n .. "=" .. valStr(rawProp(o, n)) end
                end)
                c:ForEachFunction(function(f)
                    local n = fnameStr(f:GetFName())
                    if n:find("Input") then list[#list + 1] = cn .. "." .. n .. "()" end
                end)
                c = c:GetSuperStruct()
            end
        end)
        lines[#lines + 1] = string.format("%s 激光技能（%s）带 Input 的：%s；InputID=%s", who, inst and "实例" or "CDO",
            #list > 0 and table.concat(list, " ") or "无", tostring(rawProp(spec, "InputID")))
    end)
    return lines
end

-- §140 第 2 步：给替身"按着键"。探针（02:16）：玩家的激光等松手任务 AbilityTask_WaitSInputRelease 属性 Input = IA_ShachiAbility_Hold、
-- InputComponent = 角色自己的 PawnInputComponent0（SGameInputComponent，玩家控制时引擎建的）；替身 GetSGameInputComponent 返回空
-- → 任务一开始就 OnAlreadyRelease。做法：替身没有就新建一个 SGameInputComponent 挂在它身上、写进 Pawn.InputComponent，
-- 再往它的 HoldingInputs（键 = InputAction 的表）里加 / 删键。只给实验名单里的招用
-- 【适配】Default__SGameInputUtils:GetSGameInputComponent + StaticConstructObject(SGameInputComponent, 角色) + Pawn.InputComponent
function E.inputEnsure(actor)
    if not valid(actor) then return nil, "没有角色" end
    local lib = StaticFindObject("/Script/SGameInputSystem.Default__SGameInputUtils")
    if not valid(lib) then return nil, "找不到 SGameInputUtils" end
    local ok, c = pcall(function() return lib:GetSGameInputComponent(actor) end)
    if ok and valid(c) then return c, "已有" end
    local cls = StaticFindObject("/Script/SGameInputSystem.SGameInputComponent")
    if not valid(cls) then return nil, "找不到 SGameInputComponent 类" end
    local okN, comp = pcall(function() return StaticConstructObject(cls, actor, FName("PBZMP_SInput")) end)
    if not (okN and valid(comp)) then return nil, "建不出来 " .. tostring(comp) end
    local okA = pcall(function() comp.AbilitySystem = ascOf(actor) end)
    local okS = pcall(function() actor.InputComponent = comp end)
    local ok2, c2 = pcall(function() return lib:GetSGameInputComponent(actor) end)
    local got = (ok2 and valid(c2)) and (sameObj(c2, comp) and "就是新建的" or short(pathOf(c2))) or "还是空"
    -- 02:28 探针：玩家角色的 AbilityInputComponent（蓝图变量名 "Ability Input Component"）SGameInput = PawnInputComponent0，
    -- 替身的是空 → 一起接上
    local aic = rawProp(actor, "Ability Input Component")
    local okI = valid(aic) and pcall(function() aic.SGameInput = comp end)
    return comp, string.format("新建 %s（写 AbilitySystem %s、Pawn.InputComponent %s、AbilityInputComponent.SGameInput %s；GetSGameInputComponent → %s）",
        short(pathOf(comp)), okA and "成功" or "失败", okS and "成功" or "失败", okI and "成功" or "失败", got)
end

-- 现在的游戏世界时间（HoldingInputs 的值 = 按下那一刻的世界时间：02:28 玩家按着时 40.40，任务 StartTime 41.06）
-- 【适配】Default__GameplayStatics:GetTimeSeconds(角色)
function E.worldTime(actor)
    local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    local ok, t = pcall(function() return gs:GetTimeSeconds(actor) end)
    return (ok and type(t) == "number") and t or nil
end

-- 02:28 探针：玩家的激光技能实例变量 "Ability Input Component" = 角色的 AbilityInputComponent，替身的是空（技能是模组直接激活的，
-- 没经过输入组件），替身的等松手任务根本没建。把替身技能实例的这个变量接上角色自己的。返回说明
-- 【适配】ASC.ActivatableAbilities 找激活中的实例（LO.activeInstance）+ 实例["Ability Input Component"] 写
function E.linkAbilityInput(actor, clsName)
    local inst = LO.activeInstance(actor, clsName)
    if not inst then return "技能实例没找到" end
    local aic = rawProp(actor, "Ability Input Component")
    if not valid(aic) then return "角色没有 Ability Input Component" end
    -- §140 实验 3（02:48）：玩家组件的 Controller = 玩家控制器，替身的是空 → 接上替身自己的 AI 控制器
    local ctlNote = ""
    if not valid(rawProp(aic, "Controller")) then
        local ctl = rawProp(actor, "Controller")
        local okC = valid(ctl) and pcall(function() aic.Controller = ctl end)
        ctlNote = string.format("；Controller 接 %s %s，读回 %s", valid(ctl) and short(pathOf(ctl)) or "（替身没控制器）",
            okC and "成功" or "失败", valid(rawProp(aic, "Controller")) and "有" or "空")
    end
    local before = rawProp(inst, "Ability Input Component")
    if valid(before) then return "已经有了" .. ctlNote end
    local ok, err = pcall(function() inst["Ability Input Component"] = aic end)
    local after = rawProp(inst, "Ability Input Component")
    return string.format("写 %s，读回 %s%s", ok and "成功" or ("失败 " .. tostring(err)), valid(after) and "有" or "空", ctlNote)
end

-- 按住 / 松开 iaPath（InputAction 资产路径）。值的类型不知道：按住时先试 value（数字），出错就记下错误。返回 说明, IsHolding 读回
-- 【适配】StaticFindObject(InputAction) + SGameInputComponent.HoldingInputs:Add / Remove + IsHolding(InputAction)
function E.inputHold(comp, iaPath, on, value)
    if not valid(comp) then return "没有组件", nil end
    local ia = StaticFindObject(iaPath)
    if not valid(ia) then return "找不到 " .. iaPath, nil end
    local h = rawProp(comp, "HoldingInputs")
    if h == nil then return "读不到 HoldingInputs", nil end
    local ok, err
    if on then ok, err = pcall(function() h:Add(ia, value) end)
    else ok, err = pcall(function() h:Remove(ia) end) end
    local okH, isH = pcall(function() return comp:IsHolding(ia) end)
    return (on and "加键 " or "删键 ") .. (ok and "成功" or ("失败 " .. tostring(err))), okH and isH or ("IsHolding 出错 " .. tostring(isH))
end

-- 角色 HoldingInputs 里每一项的 键 / 值类型（玩家按着时看值是什么，替身加键时照着写）
-- 【适配】HoldingInputs:ForEach（键值 :get()）
function E.inputHoldDump(actor)
    local lib = StaticFindObject("/Script/SGameInputSystem.Default__SGameInputUtils")
    local ok, c = pcall(function() return lib:GetSGameInputComponent(actor) end)
    if not (ok and valid(c)) then return "没有组件" end
    local h = rawProp(c, "HoldingInputs")
    local list = {}
    local okE, err = pcall(function() h:ForEach(function(a, b)
        local ka, kb = a, b
        pcall(function() ka = a:get() end)
        pcall(function() kb = b:get() end)
        list[#list + 1] = string.format("%s → %s（%s）", valid(ka) and (shortName(full(ka)) or "?") or tostring(ka), tostring(kb), type(kb))
    end) end)
    if not okE then return "遍历失败 " .. tostring(err) end
    return #list > 0 and table.concat(list, "；") or "空"
end

-- §92.8 暂停 / 继续角色当前的蒙太奇（替身"自己马上松手"的蓄力招：停在蓄力段，等对方松手再放）。返回 是否成功, 动作名
-- 【适配】AnimInstance:Montage_Pause(当前蒙太奇) / Montage_Resume(当前蒙太奇)
local function montagePause(actor, pause)
    local an, mt, name = activeMontage(actor)
    if not an then return false, nil end
    local ok = pcall(function() if pause then an:Montage_Pause(mt) else an:Montage_Resume(mt) end end)
    return ok, name
end

-- §92.8 诊断：游戏自己给这个角色找的是哪个输入组件（SGameInputUtils.GetSGameInputComponent，反射查到的签名 (Actor) → 组件），
-- 挂在角色本身 / 它的控制器 / 别处；外加 HoldingInputs 的容器样子（ForEach 第一个参数是下标 = 数组，否则 = 键值 / 集合）。
-- 想让替身"按着"之前要先知道这两样。只在诊断时调，有次数上限
-- 【适配】Default__SGameInputUtils:GetSGameInputComponent(角色) + GetOwner + HoldingInputs:ForEach
local function inputCompInfo(actor)
    if not valid(actor) then return "没有角色" end
    local lib = StaticFindObject("/Script/SGameInputSystem.Default__SGameInputUtils")
    if not valid(lib) then return "找不到 SGameInputUtils" end
    local ok, c = pcall(function() return lib:GetSGameInputComponent(actor) end)
    if not ok then return "调用出错 " .. tostring(c) end
    if not valid(c) then return "没有组件（返回空）" end
    local okO, o = pcall(function() return c:GetOwner() end)
    local who = not (okO and valid(o)) and "?" or sameObj(o, actor) and "角色本身"
        or sameObj(o, rawProp(actor, "Controller")) and "它的控制器" or short(pathOf(o))
    local kind, n = "读不到", 0
    local h = rawProp(c, "HoldingInputs")
    if h ~= nil then
        pcall(function() h:ForEach(function(a) n = n + 1; kind = type(a) == "number" and "数组" or "键值 / 集合" end) end)
        if n == 0 then kind = "空" end
    end
    return string.format("组件挂在%s，HoldingInputs %s（%d 个）", who, kind, n)
end

-- §92 技能实例上的一个字段（诊断用，只读）：替身技能清单里类名是 clsName 的那一格，先看实例（NonReplicated / Replicated），
-- 没有实例看 Ability（CDO）。返回 值, 来源；没有这个技能返回 nil, "没有这个技能"
-- 【适配】ASC.ActivatableAbilities.Items[i].{Ability:GetClass(), NonReplicatedInstances, ReplicatedInstances}[字段]
function abilityField(actor, clsName, field)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return nil, "没有 ASC" end
    local v, from = nil, "没有这个技能"
    eachArr(items, function(_, spec)
        if from ~= "没有这个技能" then return end
        local ab = rawProp(spec, "Ability")
        if not valid(ab) then return end          -- v0.27.7 空对象不调 GetClass（§90）
        local okC, cls = pcall(function() return ab:GetClass() end)
        if not (okC and shortName(full(cls)) == clsName) then return end
        from = "CDO"
        for _, key in ipairs({ "NonReplicatedInstances", "ReplicatedInstances" }) do
            eachArr(rawProp(spec, key), function(_, inst)
                if from == "CDO" and valid(inst) then v, from = rawProp(inst, field), "实例" end
            end)
        end
        if from == "CDO" then v = rawProp(ab, field) end
    end)
    return v, from
end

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
local NAMETAG = { logged = {}, BAR_W = 120, BAR_H = 8 }
-- 【适配】不调游戏（每种诊断只记一次日志）
function NAMETAG.log(k, fmt, ...) if not NAMETAG.logged[k] then NAMETAG.logged[k] = true; out(fmt, ...) end end

-- SetAlignmentInViewport(0.5, 1) = 文字底边中点对着头顶。失败返回 nil
-- withBar = true：文字下面多一条 ProgressBar（M3 多人混战头顶血条，不用抢有限的 Boss 血条）
-- 【适配】WidgetBlueprintLibrary:Create(pc, UserWidget 类) + WidgetTree.RootWidget = TextBlock / VerticalBox + AddToViewport + SetAlignmentInViewport
function NAMETAG.new(pc, withBar)
    local tag
    local fillImg = nil
    local ok, err = pcall(function()
        local w = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
        local tb = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), w.WidgetTree)
        local pb = nil
        if withBar then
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
        tag = { w = w, tb = tb, pb = pb, fill = fillImg, ally = false, text = nil, pct = -1, shown = false }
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
function NAMETAG.bar(tag, pct)
    if not tag or not tag.pb then return end
    if pct == nil then return end
    if pct < 0 then pct = 0 elseif pct > 1 then pct = 1 end
    local p = math.floor(pct * 100 + 0.5)
    if tag.pct == p then return end
    tag.pct = p
    local ok, err = pcall(function() tag.pb:SetWidthOverride(NAMETAG.BAR_W * p / 100) end)     -- §310 红条宽度 = 血量比例
    if not ok then NAMETAG.log("bar", "!! 头顶血条：改宽度失败：%s", tostring(err)) end
end

-- 11-15 用户："队友的血条应该是绿色的，不应该也是红的"：ally = true 绿条，false 红条（默认红）。只在变了时写
-- 【适配】Image:SetColorAndOpacity（头顶血条的那条 Image）
function NAMETAG.barColor(tag, ally)
    if not tag or not tag.fill then return end
    ally = ally == true
    if tag.ally == ally then return end
    tag.ally = ally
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

-- 【适配】UserWidget:RemoveFromParent
function NAMETAG.remove(tag)
    if tag and valid(tag.w) then pcall(function() tag.w:RemoveFromParent() end) end
end

return {
    nameTagNew = NAMETAG.new, nameTagSet = NAMETAG.set, nameTagBar = NAMETAG.bar, nameTagBarColor = NAMETAG.barColor, nameTagStyle = NAMETAG.style, nameTagPlace = NAMETAG.place, nameTagRemove = NAMETAG.remove,
    hudShow = E.hudShow,      -- §314 界面三态
    menuOpen = E.menuOpen,    -- 11-26 游戏菜单真开着（UUU 暂停不算）
    hudLayout = E.hudLayout,  -- 11.23 当前在屏幕上的 HUD（多人房血条认 HUD 换没换）
    tagsMatching = tagsMatching, puppetDiag = puppetDiag, discardPuppet = discardPuppet, stashAway = stashAway,
    guardRecoveryCount = E.guardRecoveryCount, guardRecoveryIdleMontage = E.guardRecoveryIdleMontage, guardRecoveryEffects = E.guardRecoveryEffects, guardRecoveryReceiveFrames = E.guardRecoveryReceiveFrames, guardRecoveryRemove = E.guardRecoveryRemove, looseTag = E.looseTag,
    montageSection = montageSection, specInput = specInput, inputProbe = inputProbe, holdingInputs = holdingInputs, flushInput = HOLDC.flushRun, gameInputBlock = E.gameInputBlock, inputFlushMsg = function() return E.flushMsg end, uiCtxStrip = E.uiCtxStrip, uiCtxRestore = E.uiCtxRestore, combatCtx = function() return E.COMBAT_CTX end, unpause = E.unpause, capsuleSize = E.capsuleSize, spawnFxAt = E.spawnFxAt, fxActive = E.fxActive, worldFx = E.worldFx, abilityField = abilityField, montagePause = montagePause, inputCompInfo = inputCompInfo, holdTaskProbe = E.holdTaskProbe, inputEnsure = E.inputEnsure, worldTime = E.worldTime, linkAbilityInput = E.linkAbilityInput, inputHold = E.inputHold, inputHoldDump = E.inputHoldDump,
    teleportTo = teleportTo, traceHit = traceHit, traceActor = E.traceActor, actorInfo = E.actorInfo, setHidden = E.setHidden, overlapActors = TUBE.overlapActors, hismList = TUBE.hismList, hismInstancesIn = TUBE.hismInstancesIn, hismXf = TUBE.hismXf, hismSetXf = TUBE.hismSetXf, meshHalf = TUBE.meshHalf, tubeProbe = TUBE.probe, floorBelow = floorBelow, laserBeamSpawn = E.laserBeamSpawn, aimComps = E.aimComps, destroyComps = E.destroyComps, rotateComps = E.rotateComps, setControlRot = E.setControlRot, compRotStr = E.compRotStr, bulletSubsysProbe = E.bulletSubsysProbe, findObj = E.findObj, countBullets = E.countBullets, summonCount = E.summonCount, hitSources = E.hitSources, snapshotEffects = E.snapshotEffects, damagePartSnapshot = E.damagePartSnapshot, hitOwnerOf = E.hitOwnerOf, tensionLast = E.tensionLast, bulletScan = E.bulletScan, bulletWhere = E.bulletWhere,
    laserEmitterSpawn = E.laserEmitterSpawn, vehicleMesh = E.vehicleMesh, playOnMesh = E.playOnMesh, emitterInfo = E.emitterInfo, moveEmitter = E.moveEmitter, destroyActor = E.destroyActor, stopBullets = E.stopBullets,
    full = full, pathOf = pathOf, valid = valid, try = try, rawProp = rawProp, shortName = shortName,
    short = short, sameObj = sameObj, fnameStr = fnameStr, eachArr = eachArr, getP1PC = getP1PC, getP1 = getP1,
    puppet = puppet, gstat = gstat, now = now, attrSetOf = attrSetOf, attrOf = attrOf, hpOf = hpOf,
    rootMotionScale = rootMotionScale,
    trainingPosition = E.trainingPosition,
    trainingRedEpoch = E.trainingRedEpoch,
    setAttr = setAttr, setAttrBase = E.setAttrBase, setAttrCur = E.setAttrCur, ascOf = ascOf, factionComp = factionComp, factionActors = factionActors, factionValue = factionValue, factionName = factionName, anyToStr = anyToStr,
    montageOf = montageOf, montageByName = montageByName, playOn = playOn, tagNames = tagNames, tagsOf = tagsOf, activeAbilities = activeAbilities, cancelMoves = cancelMoves, cancelAbilities = cancelAbilities,
    yawTo = yawTo, setYaw = setYaw, facePlayer = E.facePlayer, placeInFront = placeInFront, setBraking = E.setBraking, equipWeapon = E.equipWeapon,
    mapName = mapName, retract = E.retract, cutMontage = cutMontage, lockingTarget = E.lockingTarget, lockTargetActor = E.lockTargetActor, setLockTarget = setLockTarget, yawOf = yawOf, stateComp = E.stateComp, abilitiesOf = abilitiesOf, tagReport = tagReport, geLockHealthClass = geLockHealthClass,
    noStealthByGE = E.noStealthByGE, animOf = animOf, standUp = standUp, healClass = healClass, refill = refill, backpack = E.backpack,
    lockSelf = lockSelf, unlockSelf = unlockSelf, copyStats = copyStats, puppetDead = puppetDead, removePuppet = removePuppet, createPuppet = E.createPuppet,
    findMonster = E.findMonster, TAG_WAYS = TAG_WAYS, NO_STEALTH_TAGS = NO_STEALTH_TAGS, GE_CANDIDATES = GE_CANDIDATES, HEAL_GES = HEAL_GES, COPY_ATTRS = COPY_ATTRS,
    montages = montages, isStoryMap = isStoryMap, travelTo = travelTo, airOf = airOf, launch = launch, hover = hover, unhide = unhide,
    activeMontage = activeMontage, montageSetPos = E.montageSetPos, montageNotifies = E.montageNotifies, attrAll = attrAll,
    bossBarShow = bossBarShow, bossBarHide = bossBarHide, bossBarOf = bossBarOf, bossBarSet = bossBarSet, bossBarDiag = bossBarDiag,
    bossBarShachiShow = bossBarShachiShow, bossBarListed = E.bossBarListed, bossBarSweep = E.bossBarSweep, bossBarChar = E.bossBarChar, weaponUiRefresh = E.weaponUiRefresh, attrModProbe = E.attrModProbe, attrModSet = attrModSet, attrDiff = E.attrDiff,
    weaponLevel = E.weaponLevel, saveVeto = E.saveVeto, difficultyMode = E.difficultyMode, combatConfig = E.combatConfig, configCopy = E.configCopy, configRestore = E.configRestore, geSet = E.geSet, geCounts = E.geCounts, geTags = E.geTags, arrCounts = E.arrCounts, geMods = geMods, cleanse = cleanse,
    geFind = E.geFind, geRemoveCls = E.geRemoveCls, geApplyCls = E.geApplyCls,
    forcedApply = E.forcedApply, forcedRestore = E.forcedRestore, forcedActive = forcedActive, weaponSnapped = E.weaponSnapped,
    loadoutLists = E.loadoutLists, loadoutPush = E.loadoutPush, loadoutPop = E.loadoutPop, loadoutSnapshot = E.loadoutSnapshot,
    hookSaveFns = E.hookSaveFns, unhookAll = E.unhookAll,
    hitsrcInstall = E.hitsrcInstall, hitsrcInfo = E.hitsrcInfo, hitsrcDrain = E.hitsrcDrain,     -- §386 伤害真实出手者（钩子）
    accEquipped = accEquipped, accAssemble = E.accAssemble, accSlots = accSlots, objCounts = E.objCounts,
    findOrLoad = E.findOrLoad,
    cdoTags = E.cdoTags,
    alertScaleHook = E.alertScaleHook, ALERT = E.ALERT,
    LO = LO,
}
end
