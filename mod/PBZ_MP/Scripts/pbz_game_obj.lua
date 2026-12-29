-- pbz_game_obj.lua —— 从 pbz_game.lua 原样搬出来的一段：UObject 小工具 / 身份 / 技能激活 / 摆位朝向 / 武器与影之武装（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local UEHelpers, ctx = P__.UEHelpers, P__.ctx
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
local function isValidObject(o)
    return o:IsValid()
end

local function valid(o)
    if o == nil then return false end
    local ok, v = pcall(isValidObject, o)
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
local function readProperty(obj, key)
    return obj[key]
end

local function rawProp(obj, key)
    if obj == nil then return nil end
    local ok, v = pcall(readProperty, obj, key)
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
    -- ST.couchPC = 本地双人的 2P（mods/couch，也是本地控制器）
    if valid(ST.p1pc) and not sameObj(ST.p1pc, ST.secondPC) and not (ST.couchPC and sameObj(ST.p1pc, ST.couchPC)) then return ST.p1pc end
    ST.p1pc = nil
    local pcs = FindAllOf("PlayerController")
    if not pcs then return nil end
    for _, pc in pairs(pcs) do
        if valid(pc) and not sameObj(pc, ST.secondPC) and not (ST.couchPC and sameObj(pc, ST.couchPC)) then
            local ok, isLocal = pcall(function() return pc:IsLocalPlayerController() end)
            if ok and isLocal and valid(rawProp(pc, "Pawn")) then
                ST.p1pc = pc
                return pc
            end
        end
    end
    return nil
end

-- 12-09 同一帧只读一次：帧号 = PROF.fno（基础包每帧 +1）；没在计帧（测试 / 统计关了）或切图冻结中（ST.travel）不缓存。
-- 实测本地 AI 对局里"取玩家"一秒 6.9 ms、"游戏时钟"14.4 ms，都是同一帧里被各段反复调
function E.frameNo()
    local P = PROF
    if not (P and P.on and P.started and P.fno) or ST.travel then return nil end
    return P.fno
end

-- 【适配】玩家1 控制器的 Pawn（同一帧缓存；缓存的失效了就现读）
local function getP1()
    local f = E.frameNo()
    if f and E.p1F == f and valid(E.p1V) then return E.p1V end
    local pc = getP1PC()
    if not pc then return nil end
    local p = rawProp(pc, "Pawn")
    if valid(p) then
        if f then E.p1F, E.p1V = f, p end
        return p
    end
    return nil
end

-- 【适配】当前世界：从玩家1 角色取（getP1 有缓存，只读一个指针）；拿不到才退回 UEHelpers.GetWorld()
-- 12-21 实测：UEHelpers.GetWorld() 每次都 FindAllOf("PlayerController")，一次约 3 ms；里武林寻路 / 地图块数每秒调好几次
function E.world()
    local p = getP1()
    if p then
        local ok, w = pcall(function() return p:GetWorld() end)
        if ok and valid(w) then return w end
    end
    return UEHelpers.GetWorld()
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
-- 12-09 §532：拿不到控制器（主菜单 / 加载中）以前直接返回 os.time()（1970 年起的秒数，十几亿），
-- 那时定的提示 till 比进世界后的时钟大十几亿秒，永远不过期（小键盘 . 在主菜单换混战原型模式，提示一直挂着）。
-- 现在拿不到时接着上一次的值按墙钟往前走；拿到后不倒退（nowOut），返回值始终同一条时间线
local nowBase, nowLast, nowOut, nowWall = 0, nil, 0, nil
-- 【适配】GameplayStatics:GetRealTimeSeconds(玩家1控制器) + 换图归零补偿，拿不到用 os.time
-- 12-09 同一帧返回同一个值（帧内相差不到一帧，要量帧内耗时的地方用的都是 os.clock）
local function now()
    local f = E.frameNo()
    if f and E.nowF == f then return E.nowV end
    local pc = getP1PC()
    if pc then
        local ok, t = pcall(function() return gstat():GetRealTimeSeconds(pc) end)
        if ok and type(t) == "number" then
            if nowLast and t < nowLast - 1.0 then nowBase = nowBase + nowLast end
            nowLast = t
            local v = nowBase + t
            if v < nowOut - 1.0 then nowBase = nowBase + (nowOut - v); v = nowOut end
            nowOut, nowWall = v, os.time()
            if f then E.nowF, E.nowV = f, v end
            return v
        end
    end
    local w = os.time()
    if nowWall and w > nowWall then nowOut = nowOut + (w - nowWall) end
    nowWall = w
    return nowOut
end

-- 【适配】角色的 AttributeSetBase 属性（PBZ 的 BasicAttributeSet），没有就 FindAllOf("BasicAttributeSet") 按 GetOuter 找
local function attrSetOf(actor)
    if not valid(actor) then return nil end
    -- 12-09：同一帧里同一个角色只按完整路径核对一次（pathOf = GetFullName 拼整条路径，读属性一次大半花在这），
    -- 这一帧后面再读直接用核对过的；按地址记，帧号变了整表扔（GC 不会在一帧中间插进来，地址在帧内不会换人）
    local f, addr = E.frameNo(), nil
    if f then
        if E.setF ~= f then E.setF, E.setC = f, {} end
        local okA, a = pcall(function() return actor:GetAddress() end)
        if okA and a then
            addr = a
            local h = E.setC[a]
            if h and valid(h[1]) then return h[1], h[2] end
        end
    end
    local key = pathOf(actor)
    local c = ST.setCache[key]
    if c and valid(c.set) then
        if addr then E.setC[addr] = { c.set, c.how } end
        return c.set, c.how
    end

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
        -- 12-03 两次崩溃前都刷这行（拿着已销毁怪的旧引用、内存被门占了）：每个目标前 3 次写调用栈，好查是谁在读
        ST.setBadN = ST.setBadN or {}
        local nb = (ST.setBadN[key] or 0) + 1
        ST.setBadN[key] = nb
        if nb <= 3 then out("   调用栈（第 %d 次）：%s", nb, ((debug.traceback("", 2) or ""):gsub("%s*\n%s*", " | "))) end
        return nil
    end
    ST.setCache[key] = { set = set, how = how }
    if addr then E.setC[addr] = { set, how } end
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

-- 【适配】同一轮属性采样复用 AttributeSet，逐项读出当前及基础值。
function E.attrReadBatch(actor)
    local set = attrSetOf(actor)
    if not set then return nil end
    return function(name)
        local data = rawProp(set, name)
        return rawProp(data, "CurrentValue"), rawProp(data, "BaseValue")
    end
end

-- 【适配】属性 Health
local function hpOf(actor) return attrOf(actor, "Health") end

-- 【适配】逐帧状态包只用当前值；共用一次属性集查找。
function E.wireVitals(actor)
    local set = attrSetOf(actor)
    if not set then return nil, nil, nil, nil end
    return rawProp(rawProp(set, "Health"), "CurrentValue"),
        rawProp(rawProp(set, "Health_Max"), "CurrentValue"),
        rawProp(rawProp(set, "Shachi"), "CurrentValue"),
        rawProp(rawProp(set, "Shachi_Max"), "CurrentValue")
end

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
function E.writeAttrData(a, v)
    if a == nil then return false end
    local ok1 = pcall(function() a.BaseValue = v end)
    local ok2 = pcall(function() a.CurrentValue = v end)
    return ok1 and ok2
end

-- 【适配】按角色和属性名写入 BaseValue 和 CurrentValue。
local function setAttr(actor, name, v)
    local set = attrSetOf(actor)
    return E.writeAttrData(set and rawProp(set, name), v)
end

-- 【适配】同一次属性同步共用目标属性集，每次仍读取最新的 FGameplayAttributeData。
function E.attrBatch(actor)
    local set = attrSetOf(actor)
    if not set then return nil end
    return function(name)
        return rawProp(rawProp(set, name), "CurrentValue")
    end, function(name, v)
        return E.writeAttrData(rawProp(set, name), v)
    end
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
function E.ascWithActorPath(actor)
    if not valid(actor) then return nil end
    local key = pathOf(actor)
    local c = ST.ascCache[key]
    if valid(c) then return c, key end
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
    return asc, key
end

-- 【适配】通用 ASC 查询，保持只返回组件。
local function ascOf(actor)
    local asc = E.ascWithActorPath(actor)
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

-- 【适配】在同一次保护调用中读取 Mesh、动画实例和当前动作。
function E.readCurrentMontage(actor)
    local mesh = actor.Mesh
    if not (mesh and mesh:IsValid()) then return nil end
    local anim = mesh:GetAnimInstance()
    if not (anim and anim:IsValid()) then return nil end
    return anim:GetCurrentActiveMontage()
end

-- 【适配】当前 Montage 的短名；动作可在同一帧被模组改写，因此每次仍读取实时状态。
local function montageOf(actor)
    if actor == nil then return "" end
    local ok, mt = pcall(E.readCurrentMontage, actor)
    return ok and valid(mt) and (shortName(full(mt)) or "") or ""
end

local montageScanAt = -100
local namedMontage = {}

-- 【适配】已校验对象直接取引擎短名。旧包装缺 GetFName 时退回原路径。
function E.objectShortName(obj)
    local ok, name = pcall(function() return obj:GetFName():ToString() end)
    if ok and type(name) == "string" and name ~= "" then return name end
    return shortName(full(obj))
end
-- 12-09 技能类短名按类对象地址缓存：倒计时摘天赋、替身 Buff 栏清理、取消还在放的招都要把一个角色的全部技能（约 160 个）逐个取名比对，
-- 以前每个都拼全名，一遍 20–30 ms。类对象只在换世界时可能被回收换人，所以换世界（E.noteWorldLoad）清掉；满 4000 个也清
LO.clsNames, LO.clsNamesN = {}, 0
function LO.classShort(cls)
    if not valid(cls) then return nil end
    local okA, a = pcall(function() return cls:GetAddress() end)
    if okA and a then
        local n = LO.clsNames[a]
        if n then return n end
    end
    local n = E.objectShortName(cls)
    if okA and a and n then
        if LO.clsNamesN >= 4000 then LO.clsNames, LO.clsNamesN = {}, 0 end
        LO.clsNames[a], LO.clsNamesN = n, LO.clsNamesN + 1
    end
    return n
end
-- rescan：表里没有时重扫一次（最多 2 秒一次）。§111 紫冥剑召唤动作是替身第一次放 DB 才加载的，建表时还不在内存里
-- 【适配】FindAllOf("AnimMontage") 建一次 名字→资产 表（缓存失效就重建）
local function montageByName(name, rescan, preferExact)
    if preferExact then
        local asset = namedMontage[name] or (montageMap and montageMap[name])
        if valid(asset) then return asset end
        namedMontage[name] = nil
        if type(FindObject) == "function" then
            local ok, found = pcall(FindObject, "AnimMontage", name, 0, 0)
            if ok and valid(found) and E.objectShortName(found) == name then
                namedMontage[name] = found
                return found
            end
        end
    end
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
                    local s = E.objectShortName(mt)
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
-- UE4SS 的 TArray 下标返回指向原槽位的 UScriptStruct。只缓存引用，每拍仍读取当前 ActiveCount。
-- 【适配】复用 TArray 槽位包装，每拍核对数组存储和大小。
function SPEC.slotRefs(items, c, num)
    if c.noSlotRefs or num <= 0 then c.refs = nil; return nil end
    local ok, array, data = pcall(function() return items:GetArrayAddress(), items:GetArrayDataAddress() end)
    if not ok or type(array) ~= "number" or array == 0 or type(data) ~= "number" or data == 0 then
        c.noSlotRefs, c.refs = true, nil
        return nil
    end
    local refs = c.refs
    if refs and refs.array == array and refs.data == data and refs.num == num then
        return refs.slots
    end
    -- 只缓存经验证的实时包装。较旧的适配层没有这些接口时继续按下标读。
    if refs then c.re, c.stale = nil, true end
    c.refs = nil
    local live, first = pcall(function()
        local item = items[1]
        if item:type() == "UScriptStruct" and item:GetStructAddress() == data then return item end
    end)
    if not live or not first then c.noSlotRefs = true; return nil end
    refs = { array = array, data = data, num = num, slots = { first } }
    c.refs = refs
    if not SPEC.refLogged then
        SPEC.refLogged = true
        out("技能槽引用缓存已启用：每拍校验数组存储，按原频率读取激活计数")
    end
    return refs.slots
end
-- 【适配】复用当前 TArray 存储中的槽位包装，或按下标取当次的包装。
function SPEC.slot(items, refs, index)
    if not refs then return items[index] end
    local spec = refs[index]
    if spec == nil then spec = items[index]; refs[index] = spec end
    return spec
end
-- 【适配】下标和 ActiveCount 共用一次保护调用，未激活的格不再进入类名检查。
function SPEC.readActive(items, index, refs)
    local spec = SPEC.slot(items, refs, index)
    if spec ~= nil then return spec, spec.ActiveCount end
end
-- 【适配】整批读取已知槽位。某一格读失败时由调用者逐格重试，保留其他格的结果。
function SPEC.readWatched(items, watch, num, check, refs)
    for i in pairs(watch) do
        if i <= num then
            local spec, n = SPEC.readActive(items, i, refs)
            if type(n) == "number" and n > 0 then check(spec, n) end
        end
    end
end
-- 【适配】技能类直接读对象短名，旧包装仍可走原先的全路径。
function SPEC.classShortName(cls)
    if valid(cls) then return E.objectShortName(cls) or "?" end
    return shortName(full(cls)) or "?"
end

-- 【适配】空 Ability 不能调 GetClass；换槽后读取的是现在的技能类。
function SPEC.classOf(spec)
    local ab = rawProp(spec, "Ability")
    if not valid(ab) then return false, "?" end
    local ok, cls = pcall(function() return ab:GetClass() end)
    if not ok then return false, "?" end
    return true, SPEC.classShortName(cls), cls
end

-- 【适配】ASC.ActivatableAbilities.Items 里 ActiveCount > 0 的技能类短名（want 给了就只看 want 为真的）
local function activeAbilities(actor, want, requireComplete)
    if requireComplete and want then return nil end -- Filtered/cached lists cannot establish absence.
    local note = want and ctx.profNote
    local started = note and os.clock()
    local asc, actorPath = E.ascWithActorPath(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if note then note("·技能·组件与数组", (os.clock() - started) * 1000) end
    if not items then return nil end
    local act, moved, incomplete = {}, false, false
    local nameTime = 0
    local function check(spec, n)
        if requireComplete and (type(n) ~= "number" or n ~= n or n < 0 or n % 1 ~= 0) then incomplete = true end
        if type(n) == "number" and n > 0 then
            local nameAt = note and os.clock()
            local okC, name, cls = SPEC.classOf(spec)
            if requireComplete and (not valid(cls) or type(name) ~= "string" or name == "?" or name == "") then incomplete = true end
            if want and okC and not want(name) then moved = true      -- §82.5 看的格里冒出不该看的 → 位置挪了，不报
            else act[name] = true end
            if nameAt then nameTime = nameTime + (os.clock() - nameAt) end
        end
    end
    if not want then
        local ok = eachArr(items, function(_, spec) check(spec, rawProp(spec, "ActiveCount")) end)
        if requireComplete and (not ok or incomplete) then return nil end
        return act
    end
    if SPEC.epoch ~= ST.ascCache then
        for _, entry in pairs(SPEC.cache) do
            if entry.refs then entry.refs, entry.re, entry.stale = nil, nil, true end
        end
        SPEC.epoch = ST.ascCache
    end
    local key, t = actorPath .. "|" .. tostring(want), os.clock()
    local c = SPEC.cache[key]
    if not c or (not c.direct and t - c.at > SPEC.TTL) then
        local t0 = os.clock()
        c = { at = t, want = want, n = 0, watch = {}, names = {} }
        eachArr(items, function(i, spec)
            if i > c.n then c.n = i end
            local okC, name = SPEC.classOf(spec)
            if okC and want(name) then
                c.watch[i], c.names[i] = true, name
                local n = rawProp(spec, "ActiveCount")
                if type(n) == "number" and n > 0 then act[name] = true end
            end
        end)
        -- §82.4 能按下标直接取（TArray 的 items[i] + GetArrayNum）就不用 ForEach 过每一格：
        -- 拿第一个要看的格对一下名字、对一下数量，对得上才用
        local i1 = next(c.watch)
        local okN, num = pcall(function() return items:GetArrayNum() end)
        if i1 and okN and num == c.n then
            local okE1, e1 = pcall(function() return items[i1] end)
            local okI, name = SPEC.classOf(okE1 and e1 or nil)
            c.direct = okI and name == c.names[i1]
        end
        SPEC.cache[key] = c
        if note then note("·技能·完整建表", (os.clock() - t0) * 1000) end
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
        if not okN or type(num) ~= "number" or num < 0 or num % 1 ~= 0 then SPEC.cache[key] = nil; return act end
        local refs = SPEC.slotRefs(items, c, num)
        -- §82.6 分批重建：数量变了 / 到期 / 位置挪了 → 开始一轮，每次查 CHUNK 格
        if c.re and c.re.n ~= num then c.re, c.stale = nil, true end
        if not c.re and (num ~= c.n or t - c.at > SPEC.TTL or c.stale) then
            c.re, c.stale = { i = 1, n = num, watch = {}, names = {}, ms = 0, calls = 0 }, false
        end
        local re = c.re
        if re then
            local t0 = os.clock()
            local last = math.min(re.n, re.i + SPEC.CHUNK - 1)
            for i = re.i, last do
                local okE, e = pcall(SPEC.slot, items, refs, i)
                local okC, name = SPEC.classOf(okE and e or nil)
                if okC and want(name) then re.watch[i], re.names[i] = true, name end
            end
            local elapsed = (os.clock() - t0) * 1000
            re.i, re.calls, re.ms = last + 1, re.calls + 1, re.ms + elapsed
            if note then note("·技能·分批建表", elapsed) end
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
        local readAt = note and os.clock()
        if not pcall(SPEC.readWatched, items, c.watch, num, check, refs) then
            c.refs = nil
            for i in pairs(c.watch) do
                if i <= num then
                    local okE, e, n = pcall(SPEC.readActive, items, i)
                    if okE and type(n) == "number" and n > 0 then check(e, n) end
                end
            end
        end
        if readAt then
            note("·技能·槽位和激活计数", (os.clock() - readAt - nameTime) * 1000)
            note("·技能·已激活技能识别", nameTime * 1000)
        end
        if moved and not c.re then c.stale = true end
        return act
    end
    local seen = 0
    if type(items) == "table" then
        for i, spec in ipairs(items) do
            seen = i
            if c.watch[i] then check(spec, rawProp(spec, "ActiveCount")) end
        end
    elseif not pcall(function()
        items:ForEach(function(i, e)
            if i > seen then seen = i end
            if c.watch[i] then
                local v = e
                pcall(function() v = e:get() end)
                check(v, rawProp(v, "ActiveCount"))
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
        local name = okC and LO.classShort(cls) or "?"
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
-- 把一招从角色身上拿掉（先收正在放的，再清技能格）；返回拿掉几个
-- 【适配】ASC.ActivatableAbilities.Items[].Handle.Handle + ASC:ClearAbility
function E.dropAbility(actor, key)
    local asc = ascOf(actor)
    local items = asc and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return 0 end
    local hs = {}
    eachArr(items, function(_, spec)
        local ab = rawProp(spec, "Ability")
        local okC, cls = pcall(function() return valid(ab) and ab:GetClass() end)
        local h = rawProp(rawProp(spec, "Handle"), "Handle")
        if okC and cls and h and tostring(LO.classShort(cls)):find(key, 1, true) then hs[#hs + 1] = h end
    end)
    for _, h in ipairs(hs) do LO.clearAbility(asc, h) end
    return #hs
end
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
        local name = okC and LO.classShort(cls) or "?"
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
function LO.heldConfig(actor, slot, cwc)
    cwc = cwc or rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return nil end
    local data = {}
    local ok = pcall(function() cwc:GetCurrentWeapon(slot or LO.slot(), data, false, {}) end)
    if ok and valid(data.WeaponConfig) then return pathOf(data.WeaponConfig) end
    return nil
end

-- 【适配】Character Weapons Component:IsArmed(主槽)
function LO.armed(actor, cwc)
    cwc = cwc or rawProp(actor, "Character Weapons Component")
    local ok, r = pcall(function() return cwc:IsArmed(LO.slot()) end)
    return ok and r == true
end

-- 【适配】StaticFindObject / LoadAsset 武器配置资产，IsA(PBZ_WeaponConfigBase) 校验，路径白名单 WC_ROOT / WCS_ROOT
function LO.config(path)
    if not (path and #path <= 256 and path:match("^/[%w_/%-]+%.[%w_%-]+$")
            and (path:match(LO.WC_ROOT) or path:match(LO.WCS_ROOT))) then return nil end
    local profile = NET and NET.pt
    local pt = profile and os.clock()
    -- 12-08 §520 1a：读过的配置留住不给回收（换影武 / 换装又读一遍 72 ms）；留着的直接用，不再查找
    local cfg = LO.keptGet and LO.keptGet(path) or StaticFindObject(path)
    if profile then pt = profile("·配装·查找配置", pt) end
    if not valid(cfg) and type(LoadAsset) == "function" then
        local miss = LO.cfgMiss[path]
        if miss and now() < miss.at then return nil end
        pcall(LoadAsset, path)
        if profile then pt = profile("·配装·同步加载武器", pt) end
        cfg = StaticFindObject(path)
        if profile then pt = profile("·配装·查找配置", pt) end
        if not valid(cfg) then
            -- 主武器 10 秒后再试；影武配置 10、20、40、60 秒（12-08 §523 通用的退避 LO.backoff，pbz_game_tools.lua；没载入时照旧）
            if LO.backoff then
                miss = miss or {}
                LO.backoff(miss, now(), path:match(LO.WCS_ROOT) and LO.CFG_BACKOFF_WCS or LO.CFG_BACKOFF_WC)
                LO.cfgMiss[path] = miss
                return nil
            end
            local wait = 10
            if path:match(LO.WCS_ROOT) then wait = miss and math.min(60, miss.wait * 2) or 10 end
            LO.cfgMiss[path] = { at = now() + wait, wait = wait }
            return nil
        end
    end
    if not valid(cfg) then return nil end
    LO.cfgMiss[path] = nil
    local ok, yes = pcall(function() return cfg:IsA(StaticFindObject("/Script/PBZCombatAsset.PBZ_WeaponConfigBase")) end)
    if not (ok and yes) then return nil end
    if LO.keepPut then LO.keepPut(path, cfg) end      -- 12-08 §520 1a：对局结束 / 离开房间 / 换世界时放掉（基础包 main.lua）
    -- 12-02 01:07:39 第二次崩（切回真实存档、替身刚生成）：同一个"技能类没加载完就被激活"，这次不是走挂效果。
    -- SetSlotWeapon 会给并激活配置里的技能 / 效果 → 装之前同样查加载标志（LO.configReady），没好返回 nil, "pending"，调用方稍后重试
    if LO.configReady then
        local ready, why = LO.configReady(cfg)
        if profile then profile("·配装·配置就绪检查", pt) end
        if ready == false then
            if LO.keepPut then LO.keepPut(path, cfg) end      -- 12-13 等加载时也留住，别被回收后再读不到（以前之后一直"加载不了"）
            LO.cfgWait = LO.cfgWait or {}
            if not LO.cfgWait[path] then
                LO.cfgWait[path] = true
                out("  武器配置 %s：%s 还没加载完（对象带加载中标志），先不装、稍后重试", tostring(path:match("[^/]+$")), tostring(why))
            end
            return nil, "pending"
        end
        if LO.cfgWait and LO.cfgWait[path] then
            LO.cfgWait[path] = nil
            out("  武器配置 %s：加载完了，现在装", tostring(path:match("[^/]+$")))
        end
    end
    return cfg
end

-- §144 方案 A+：只换某个角色某一格的武器配置（和替身换装同一个调用，不碰背包 / 存档；11-08 实测切武器后保留）。返回 成功, 说明
-- 【适配】Character Weapons Component:SetSlotWeapon(槽, 序号, WeaponConfig)
function LO.setSlot(actor, slot, idx, path)
    local cwc = rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return false, "没有武器组件" end
    local cfg, why = LO.config(path)
    if not cfg then return false, why == "pending" and "pending" or ("配置加载不了 " .. tostring(path)) end
    local ok, err = pcall(function() cwc:SetSlotWeapon(slot, idx, cfg) end)
    if ok and LO.buffDirty then LO.buffDirty(actor) end      -- 12-06 替身换武器会带新技能 / 充能对象：替身 Buff 栏那边再清几遍
    return ok, ok and nil or tostring(err)
end

-- §195 只切武器组的当前序号（两把都已经在组里时，不再 SetSlotWeapon 重建武器）。返回 成功, 说明
-- 【适配】Character Weapons Component:SetCurrentWeapon(槽, 序号)（v0.6.5 探针里的函数，签名 SetCurrentWeapon(SlotTag, Index)）
function LO.switchTo(actor, slot, idx)
    local cwc = rawProp(actor, "Character Weapons Component")
    if not valid(cwc) then return false, "没有武器组件" end
    local ok, err = pcall(function() cwc:SetCurrentWeapon(slot, idx) end)
    if ok and LO.buffDirty then LO.buffDirty(actor) end      -- 12-06 切过去那把的被动可能注册新的充能对象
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

return out, ST, NET, MATCH, PLACE_DIST, LO, abilityField, E, abilitiesOf, dead, full, pathOf, valid, try, rawProp, shortName, short, sameObj, fnameStr, eachArr, getP1PC, getP1, puppet, gstat, now, attrSetOf, attrOf, hpOf, attrAll, setAttr, ascOf, factionComp, factionActors, factionValue, factionName, anyToStr, montageOf, montageByName, montages, playOn, tagNames, TAG_WAYS, tagsOf, SPEC, activeAbilities, cancelMoves, cancelAbilities, yawTo, rootMotionScale, setYaw, placeInFront
end
