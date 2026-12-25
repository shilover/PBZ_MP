-- pbz_game_props.lua —— 适配层：摆静态模型、在某个位置放声音、黑屏、补跳、读按键（12-25 躲猫猫 docs/PROPHUNT.md；都在游戏里单开试过）。
-- 不认识具体玩法。函数挂在 LO 上，pbz_game_export 转一手导出成 G.propMesh / propSpawn / …
return function(P__)
local out, LO, valid, rawProp, getP1, getP1PC, E = P__.out, P__.LO, P__.valid, P__.rawProp, P__.getP1, P__.getP1PC, P__.E

local function full(path) return path:find("%.[^/]*$") and path or path .. "." .. path:match("([^/]+)$") end
-- 没加载就读，读到的留住（12-25：读进来没人引用会被回收，再拿旧的去用游戏就崩）。tag 用完要 G.releaseKept(tag)
-- 【适配】StaticFindObject / LoadAsset
function LO.propAsset(path, tag)
    local key = full(path)
    return LO.loadKept(key, function(k)
        local o = StaticFindObject(k)
        if valid(o) then return o end
        if type(LoadAsset) == "function" then pcall(LoadAsset, k) end
        o = StaticFindObject(k)
        return valid(o) and o or nil
    end, tag)
end

-- 摆一件：不挡路、能挪。pos = 底部中心（这些模型的中心点都在底部）。返回角色 / nil, 原因
-- 【适配】World:SpawnActor(/Script/Engine.StaticMeshActor) + StaticMeshComponent:SetMobility / SetStaticMesh / SetCollisionEnabled
function LO.propSpawn(mesh, pos, yaw)
    local p1 = getP1()
    if not (valid(p1) and valid(mesh)) then return nil, "没有玩家角色 / 模型" end
    local ok, a = pcall(function()
        local a = p1:GetWorld():SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), { X = pos.X, Y = pos.Y, Z = pos.Z }, { Pitch = 0.0, Yaw = yaw or 0.0, Roll = 0.0 })
        local c = a.StaticMeshComponent
        c:SetMobility(2)
        c:SetStaticMesh(mesh)
        c:SetCollisionEnabled(0)
        return a
    end)
    if ok and valid(a) then return a end
    return nil, tostring(a)
end
-- 【适配】StaticMeshComponent:SetStaticMesh
function LO.propSetMesh(a, mesh)
    if not (valid(a) and valid(mesh)) then return false end
    return (pcall(function() a.StaticMeshComponent:SetStaticMesh(mesh) end))
end
-- 【适配】Actor:K2_SetActorLocationAndRotation
function LO.propMove(a, x, y, z, yaw, roll)
    if not valid(a) then return false end
    return (pcall(function() a:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z }, { Pitch = 0.0, Yaw = yaw or 0.0, Roll = roll or 0.0 }, false, {}, true) end))
end
-- 【适配】Actor:K2_SetActorRotation
function LO.propTurn(a, yaw, roll)
    if not valid(a) then return false end
    return (pcall(function() a:K2_SetActorRotation({ Pitch = 0.0, Yaw = yaw or 0.0, Roll = roll or 0.0 }, false) end))
end
-- 挂在角色身上（跟着走没有延迟；每帧自己挪会落后约 9 厘米）
-- 【适配】Actor:K2_AttachToActor(父, 插槽, 位置 / 旋转 / 缩放都 KeepWorld = 1, 不焊接)
function LO.propAttach(a, to)
    if not (valid(a) and valid(to)) then return false end
    return (pcall(function() a:K2_AttachToActor(to, FName("None"), 1, 1, 1, false) end))
end
-- 【适配】Actor:K2_DestroyActor
function LO.propFree(a) return valid(a) and (pcall(function() a:K2_DestroyActor() end)) or false end

-- 摆一个人：身体模型 + 跟着身体动的几块（头、面具）。没有碰撞、没有 AI，动作走动画蓝图的插槽（能混合）。
-- abp = 动画蓝图路径（不带 _C）。返回 { a = 角色, c = 身体组件 } / nil, 原因（12-25 混入人群，游戏里试过：42 个一起走 80 帧）
-- 【适配】SkeletalMeshActor / SkeletalMeshComponent:SetSkeletalMeshAsset / SetAnimInstanceClass / SetLeaderPoseComponent、Actor:AddComponentByClass
local IDENT = { Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 }, Translation = { X = 0.0, Y = 0.0, Z = 0.0 }, Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 } }
function LO.manSpawn(body, parts, abp, pos, yaw, tag)
    local p1, mesh = getP1(), LO.propAsset(body, tag)
    if not (valid(p1) and valid(mesh)) then return nil, "没有玩家角色 / 模型" end
    local ck = full(abp) .. "_C"
    local cls = LO.loadKept(ck, function(k)      -- 不留住会被回收，之后设上去的是空的（人就僵成十字）
        LO.propAsset(abp, tag)
        local o = StaticFindObject(k)
        return valid(o) and o or nil
    end, tag)
    if not valid(cls) then return nil, "动画蓝图没读到" end
    local a, ps = nil, {}
    local ok, e = pcall(function()
        a = p1:GetWorld():SpawnActor(StaticFindObject("/Script/Engine.SkeletalMeshActor"), { X = pos.X, Y = pos.Y, Z = pos.Z }, { Pitch = 0.0, Yaw = yaw or 0.0, Roll = 0.0 })
        local c, kind = a.SkeletalMeshComponent, StaticFindObject("/Script/Engine.SkeletalMeshComponent")
        c:SetSkeletalMeshAsset(mesh)
        c:SetCollisionEnabled(0)
        c:SetAnimInstanceClass(cls)
        for _, path in ipairs(parts or {}) do
            local h = a:AddComponentByClass(kind, false, IDENT, false)
            h:SetSkeletalMeshAsset(LO.propAsset(path, tag))
            h:SetCollisionEnabled(0)
            h:SetLeaderPoseComponent(c, true, false)
            ps[#ps + 1] = h
        end
    end)
    if ok and valid(a) then return { a = a, c = a.SkeletalMeshComponent, cls = cls, ps = ps } end
    if valid(a) then pcall(function() a:K2_DestroyActor() end) end
    return nil, tostring(e)
end
local function setPar(o, par)
    for k, x in pairs(par.v or {}) do o:SetVectorParameterValue(FName(k), { R = x[1], G = x[2], B = x[3], A = x[4] }) end
    for k, x in pairs(par.s or {}) do o:SetScalarParameterValue(FName(k), x) end
end
-- 换过材质的人，随时再改参数（淡影实时变浓变淡）
-- 【适配】MaterialInstanceDynamic:SetVectorParameterValue / SetScalarParameterValue
function LO.manMatSet(h, par)
    if not (h and valid(h.a) and h.mids) then return false end
    return (pcall(function() for _, o in ipairs(h.mids) do if valid(o) then setPar(o, par) end end end))
end
-- 整个人换成同一种材质（隐身的淡影用半透明的）。par = { v = { 名字 = { 红, 绿, 蓝, 透明 } }, s = { 名字 = 数 } } 改它的参数。返回换了几块 / nil, 原因
-- 【适配】PrimitiveComponent:GetNumMaterials / SetMaterial / CreateDynamicMaterialInstance、MaterialInstanceDynamic:SetVectorParameterValue / SetScalarParameterValue / K2_Get…ParameterValue
function LO.manMat(h, path, tag, par)
    if not (h and valid(h.a)) then return nil, "人没了" end
    local m = LO.propAsset(path, tag)
    if not valid(m) then return nil, "材质没读到" end
    local n = 0
    h.mids = {}
    local ok, e = pcall(function()
        local all = { h.c }
        for _, c in ipairs(h.ps or {}) do all[#all + 1] = c end
        for _, c in ipairs(all) do
            for i = 0, (tonumber(c:GetNumMaterials()) or 0) - 1 do
                if par then
                    local o = c:CreateDynamicMaterialInstance(i, m, FName("None"))
                    if not valid(o) then error("材质参数改不了", 0) end
                    if n == 0 and par.read then      -- 改之前先记下原样，写日志用
                        local t = {}
                        for _, k in ipairs(par.read.s) do local okR, x = pcall(function() return o:K2_GetScalarParameterValue(FName(k)) end); t[#t + 1] = k .. "=" .. tostring(okR and x) end
                        for _, k in ipairs(par.read.v) do
                            local okR, x = pcall(function() local q = o:K2_GetVectorParameterValue(FName(k)); return string.format("%.3f/%.3f/%.3f/%.3f", q.R, q.G, q.B, q.A) end)
                            t[#t + 1] = k .. "=" .. tostring(okR and x)
                        end
                        h.matWas = table.concat(t, " ")
                    end
                    h.mids[#h.mids + 1] = o
                    setPar(o, par)
                else c:SetMaterial(i, m) end
                n = n + 1
            end
        end
    end)
    if ok and n > 0 then return n end
    return nil, tostring(e or "没有材质槽")
end
-- 播一段动作，和上一段混合 0.3 秒；loops 播几遍，from 从第几秒开始
-- 【适配】AnimInstance:PlaySlotAnimationAsDynamicMontage(动作, DefaultSlot, 淡入, 淡出, 倍速, 遍数, 淡出触发, 从几秒)
function LO.manPlay(h, anim, rate, loops, from, tag)
    if not (h and valid(h.a)) then return false, "人没了" end
    local seq = LO.propAsset(anim, tag)
    if not valid(seq) then return false, "动作没读到" end
    local ok, e = pcall(function()
        local ai = h.c:GetAnimInstance()
        h.m = ai:PlaySlotAnimationAsDynamicMontage(seq, FName("DefaultSlot"), 0.3, 0.3, rate or 1.0, loops or 1, -1.0, from or 0.0)
    end)
    return ok, e
end
-- 刚才那段真在放吗
-- 【适配】AnimInstance:Montage_IsPlaying
function LO.manOk(h)
    if not (h and valid(h.a)) then return true end
    if not valid(h.m) then return false end
    local ok, r = pcall(function() return h.c:GetAnimInstance():Montage_IsPlaying(h.m) end)
    return not ok or r == true
end
-- 动画重装一遍（类没变时直接再设一次不起作用，要先清掉）
-- 【适配】SkeletalMeshComponent:SetAnimInstanceClass
function LO.manFix(h)
    if not (h and valid(h.a) and valid(h.cls)) then return false end
    return (pcall(function() h.c:SetAnimInstanceClass(nil); h.c:SetAnimInstanceClass(h.cls) end))
end
-- 【适配】AnimInstance:Montage_SetPlayRate
function LO.manRate(h, rate)
    if not (h and valid(h.a) and valid(h.m)) then return false end
    return (pcall(function() h.c:GetAnimInstance():Montage_SetPlayRate(h.m, rate) end))
end

-- 角色中心到脚底多高（厘米）
-- 【适配】Character.CapsuleComponent:GetScaledCapsuleHalfHeight
function LO.halfHeight(a)
    local ok, h = pcall(function() return a.CapsuleComponent:GetScaledCapsuleHalfHeight() end)
    return ok and tonumber(h) or 96.0
end

-- 在某个位置放一声游戏里的音效；n = 叠几声（环境声大，一声听不清）。返回播放编号（0 / nil = 没放出来）
-- 【适配】AkGameplayStatics:PostEventAtLocation(AkAudioEvent, 位置, 朝向, 世界上下文)
-- vol = 单声音量（1 = 原样）：不是 1 就先放一个声源再设它的音量；调不动时 LO.soundVolBad = 原因，退回原样放
-- 【适配】AkGameplayStatics:SpawnAkComponentAtLocation(世界上下文, AkAudioEvent, 位置, 朝向, 自动放, 放完销毁) → AkComponent:SetOutputBusVolume(倍数)
function LO.soundLoud(lib, p1, ev, pos, vol)
    local ok, r = pcall(function()
        local c = lib:SpawnAkComponentAtLocation(p1, ev, { X = pos.X, Y = pos.Y, Z = pos.Z }, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, true, true)
        if not valid(c) then error("no component", 0) end
        c:SetOutputBusVolume(vol)
        return true
    end)
    if ok then return r end
    LO.soundVolBad = tostring(r)
    out("!! 单声音量调不了：%s", LO.soundVolBad)
end
function LO.soundAt(path, pos, n, tag, vol)
    local lib = StaticFindObject("/Script/AkAudio.Default__AkGameplayStatics")
    local p1, ev = getP1(), LO.propAsset(path, tag)
    if not (valid(lib) and valid(p1) and ev) then return nil end
    local id
    for _ = 1, math.max(1, n or 1) do
        if vol and vol ~= 1 and not LO.soundVolBad and LO.soundLoud(lib, p1, ev, pos, vol) then id = 1; goto continue end
        local ok, r = pcall(function() return lib:PostEventAtLocation(ev, { X = pos.X, Y = pos.Y, Z = pos.Z }, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, p1) end)
        if not ok then
            if not LO.soundErr then LO.soundErr = tostring(r); out("!! 放声音出错：%s", LO.soundErr) end
            return nil
        end
        id = tonumber(r)
        ::continue::
    end
    return id
end

-- 黑屏 / 恢复
-- 【适配】PlayerController.PlayerCameraManager:StartCameraFade(从, 到, 秒, 颜色, 声音也渐弱, 停在末尾) / StopCameraFade
function LO.blackout(on, sec, from)      -- from：从多黑开始（1 = 已经黑着，只是续上）
    local pc = getP1PC()
    if not valid(pc) then return false end
    return (pcall(function()
        local cm = pc.PlayerCameraManager
        if on then cm:StartCameraFade(from or 0.0, 1.0, sec or 0.3, { R = 0.0, G = 0.0, B = 0.0, A = 1.0 }, false, true)
        else cm:StopCameraFade() end
    end))
end
-- 整个屏幕罩一层颜色：from → to（0 看得清，1 全挡住），sec 秒；hold = 到了就一直停在那儿（再调一次淡掉，或 blackout(false)）
-- 【适配】PlayerCameraManager:StartCameraFade
function LO.screenTint(from, to, sec, c, hold)
    local pc = getP1PC()
    if not valid(pc) then return false end
    return (pcall(function() pc.PlayerCameraManager:StartCameraFade(from, to, sec, { R = c[1], G = c[2], B = c[3], A = 1.0 }, false, hold == true) end))
end
-- 【适配】Controller:SetIgnoreMoveInput（计数式的：开几次就要关几次，所以关用 ResetIgnoreMoveInput）
function LO.moveLock(on)
    local pc = getP1PC()
    if not valid(pc) then return false end
    return (pcall(function() if on then pc:SetIgnoreMoveInput(true) else pc:ResetIgnoreMoveInput() end end))
end
-- 出招键摘掉以后跳也没了，自己跳
-- 【适配】Character:Jump()
function LO.jump(a) return valid(a) and (pcall(function() a:Jump() end)) or false end
-- 【适配】Character.CharacterMovement.MaxWalkSpeed；返回改之前的
function LO.walkSpeed(a, v)
    local cm = valid(a) and rawProp(a, "CharacterMovement")
    if not valid(cm) then return nil end
    local old = tonumber(rawProp(cm, "MaxWalkSpeed"))
    if v then pcall(function() cm.MaxWalkSpeed = v end) end
    return old
end
-- 把实际速度压到 v 以内（要每帧调）：按住奔跑键时游戏一直把 MaxWalkSpeed 改回去，只改上限压不住（12-25 实测 130 走成 290）
-- 【适配】CharacterMovement.Velocity
function LO.speedCap(a, v)
    local cm = valid(a) and rawProp(a, "CharacterMovement")
    if not valid(cm) then return false end
    return (pcall(function()
        cm.MaxWalkSpeed = v
        local w = cm.Velocity
        local x, y, z = w.X, w.Y, w.Z
        local s = math.sqrt(x * x + y * y)
        if s > v then cm.Velocity = { X = x * v / s, Y = y * v / s, Z = z } end
    end))
end
-- 这几个键有没有按着（名字 = UE 的 FKey，比如 "One"、"SpaceBar"、"Gamepad_DPad_Up"）
local KEYS = {}
function LO.keyDown(names)
    local pc = getP1PC()
    if not valid(pc) then return false end
    local t = KEYS[names]
    if not t then
        t = {}
        for i, n in ipairs(names) do t[i] = { KeyName = FName(n) } end
        KEYS[names] = t
    end
    return E.interactDown(pc, t) == true
end
end
