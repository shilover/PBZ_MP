-- pbz_game_travel.lua —— 从 pbz_game.lua 原样搬出来的一段：切图传送 / 观战镜头管子 / 蓄力探针（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local out, LO, abilityField, E, full, pathOf, valid, rawProp = P__.out, P__.LO, P__.abilityField, P__.E, P__.full, P__.pathOf, P__.valid, P__.rawProp
local shortName, short, sameObj, fnameStr, eachArr, getP1PC, gstat, ascOf = P__.shortName, P__.short, P__.sameObj, P__.fnameStr, P__.eachArr, P__.getP1PC, P__.gstat, P__.ascOf
local activeMontage = P__.activeMontage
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

-- 【适配】CharacterMovement：IsFalling()，读不到时用 MOVE_Falling 判定。
function E.isFalling(cm, mode)
    local ok, falling = pcall(function() return cm:IsFalling() end)
    if ok and type(falling) == "boolean" then return falling end
    return (mode or tonumber(rawProp(cm, "MovementMode"))) == 3
end

-- 【适配】状态包从同一个移动组件读三轴速度；只采样包里用到的空中状态。
function E.wireMotion(actor)
    local cm = rawProp(actor, "CharacterMovement")
    if not valid(cm) then return 0.0, 0.0, nil end
    local v = rawProp(cm, "Velocity")
    local ok, vx, vy, vz = pcall(function() return v.X, v.Y, v.Z end)
    if not ok then vx, vy, vz = rawProp(v, "X"), rawProp(v, "Y"), rawProp(v, "Z") end
    return tonumber(vx) or 0.0, tonumber(vy) or 0.0, { falling = E.isFalling(cm), vz = tonumber(vz) or 0.0 }
end

-- 【适配】替身空中控制还需要重力、跳跃速度和移动模式。
local function airOf(actor)
    local cm = valid(actor) and rawProp(actor, "CharacterMovement") or nil
    if not valid(cm) then return nil end
    local s = { falling = false, vz = 0.0, g = 980.0, jumpZ = 700.0, mode = nil }
    pcall(function() s.mode = tonumber(cm.MovementMode) end)
    s.falling = E.isFalling(cm, s.mode)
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
function E.spawnFxAt(ctx, path, loc, scale, autoDestroy, yaw)
    if not valid(ctx) then return nil, "没有世界上下文" end
    local sys = LO.geClass(path)
    if not sys then return nil, "找不到特效 " .. path end
    local lib = StaticFindObject("/Script/Niagara.Default__NiagaraFunctionLibrary")
    if not valid(lib) then return nil, "找不到 NiagaraFunctionLibrary" end
    local sc = scale or 1.0
    local ok, r = pcall(function()
        return lib:SpawnSystemAtLocation(ctx, sys, loc, { Pitch = 0.0, Yaw = yaw or 0.0, Roll = 0.0 }, { X = sc, Y = sc, Z = sc }, autoDestroy == true, true, 0, false)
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
-- 【适配】查询原版 IA_Interaction 的当前有效键位。自定义门旁可能没有原版交互目标，
-- 此时 IMC_Interaction 未激活，QueryKeysMappedToAction 为空，使用游戏默认的 E / B。
function E.interactKeys()
    local sub = eiSub()
    local action = StaticFindObject("/Game/PBZContent/Input/InputActions/IA_Interaction.IA_Interaction")
    local keys = {}
    if sub and valid(action) then
        local ok, mapped = pcall(function() return sub:QueryKeysMappedToAction(action) end)
        if ok then
            eachArr(mapped, function(_, key)
                local name = rawProp(key, "KeyName")
                if name then keys[#keys + 1] = { KeyName = name } end
            end)
        end
    end
    if #keys > 0 then return keys end
    return { { KeyName = FName("E") }, { KeyName = FName("Gamepad_FaceButton_Right") } }, true
end

-- 【适配】IsInputKeyDown 读交互 FKey，传送门负责检查游戏菜单和战斗状态。
function E.interactDown(pc, keys)
    if not valid(pc) then return nil end
    local ok, down = pcall(function()
        for _, key in ipairs(keys) do
            if pc:IsInputKeyDown(key) then return true end
        end
        return false
    end)
    if ok then return down end
end

-- 【适配】原版战斗和死亡标签。读取失败返回 nil，由调用者拒绝传送。
function E.canPortalInteract(actor)
    local ok, allowed = pcall(function()
        local asc = ascOf(actor)
        if not valid(asc) then return false end
        return asc:HasMatchingGameplayTag({ TagName = FName("CharacterState.InCombat") }) == false
            and asc:HasMatchingGameplayTag({ TagName = FName("CharacterState.Dead") }) == false
    end)
    if ok then return allowed end
end
-- 摘：返回 摘掉的列表（给 uiCtxRestore）, 日志说明
-- 【适配】EnhancedInputLocalPlayerSubsystem:RemoveMappingContext(IMC, FModifyContextOptions)，摘完再 HasMappingContext 核对
-- §461.1 paths 不传 = UICTX（§260 开界面那两组）；观战传 E.COMBAT_CTX
-- 【适配】摘掉当前启用的输入映射，记录优先级供 uiCtxRestore 恢复；观战传 E.COMBAT_CTX。
-- 12-24 同一组可能有好几处同时要摘（对局中不能开界面 / 观战 / 手柄面板）：E.ctxOut[路径] = 正摘着它的那些条目（弱引用，
-- 哪处把清单扔了就不再算）。别处已经摘了 = 只登记；挂回时别处还摘着 = 不挂，最后一处放手才挂
E.ctxOut = {}
local function ctxHeld(path, me)
    for it in pairs(E.ctxOut[path] or {}) do if it ~= me and not it.done and not it.failed then return it end end
end
local function ctxAdd(it)
    local set = E.ctxOut[it.path] or setmetatable({}, { __mode = "k" })
    E.ctxOut[it.path] = set
    set[it] = true
    return it
end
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
            elseif not has then
                local other = ctxHeld(path)
                if other then got[#got + 1] = ctxAdd({ path = path, name = nm, prio = other.prio }) end
                parts[#parts + 1] = nm .. (other and " 别处已经摘了" or " 本来没挂")
            else
                local okR, errR = pcall(function() sub:RemoveMappingContext(c, ctxOpts()) end)
                if not okR then okR, errR = pcall(function() sub:RemoveMappingContext(c, {}) end) end
                local still = hasCtx(sub, c)
                if okR and still == false then
                    got[#got + 1] = ctxAdd({ path = path, name = nm, prio = pr })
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
    if not sub then for _, it in ipairs(list) do it.failed = true end; return false, why end
    local allOk, parts = true, {}
    for _, it in ipairs(list) do
        local c = StaticFindObject(it.path)
        it.failed = nil
        if it.done then
        elseif ctxHeld(it.path, it) then it.done = true; parts[#parts + 1] = it.name .. " 别处还摘着，先不挂"
        elseif not valid(c) then it.done = true; parts[#parts + 1] = it.name .. " 没加载（换图后游戏会自己挂）"
        elseif hasCtx(sub, c) == true then it.done = true; parts[#parts + 1] = it.name .. " 游戏已经挂回"
        else
            local pr = it.prio or 0
            local okA, errA = pcall(function() sub:AddMappingContext(c, pr, ctxOpts()) end)
            if not okA then okA, errA = pcall(function() sub:AddMappingContext(c, pr, {}) end) end
            if okA and hasCtx(sub, c) == true then it.done = true; parts[#parts + 1] = string.format("%s 已挂回（优先级 %d）", it.name, pr)
            else
                it.failed = true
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
    -- §593 StaticFindObject 找不到时每次 40 多 ms：找不到就记住，这个世界里不再找（E.noteWorldLoad 清）
    LO.iaMiss = LO.iaMiss or {}
    if LO.iaMiss[iaPath] then return "找不到（不再找）" .. iaPath, nil end
    local ia = StaticFindObject(iaPath)
    if not valid(ia) then LO.iaMiss[iaPath] = true; return "找不到 " .. iaPath, nil end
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

return bossBarShachiShow, isStoryMap, travelTo, airOf, hover, unhide, launch, teleportTo, traceHit, TUBE, floorBelow, montageSection, specInput, inputProbe, HOLDC, holdingInputs, montagePause, inputCompInfo, abilityField
end
