-- pbz_lion_stage.lua —— 舞狮对决里碰游戏的部分：木桩区域、狮头、上桩 / 落桩、火球（12-27 读蓝图字节码 + 进游戏试出来的）
-- 原版流程是处决小狮子抢狮头；这里直接装：
--   · 狮头 = 主武器槽换成临时武器 Weapon_Hun_Temp_HouHouHouHead（只动武器组件，不碰背包和存档）
--   · 上桩 = 站在桩边面朝它，调区域自己的 JumpAction（和按跳一样），游戏给 GA_StandingOnPole：走、翻、喷火、采青都是原版的
--   · 落桩 = 发 Ability.SpecialMove.Pole.ForceExit，人跳下来，狮头自己收走换回原来的兵器
--   · 别人的火球：替身站桩只摆动作不放技能，喷的人告诉大家，各台用他的替身照发一颗；打没打中由挨打的人那台说了算
return function(d)
local G, R, out, now = d.G, d.R, d.out, d.now
local LO = G.LO
local S = {
    C = { x = 3454.0, y = 287226.0, z = 1999326.0 },      -- 场地中心（登楼、躲猫猫同一块）
    AREA = "/Game/PBZContent/Blueprint/TriggerVolume/BP_LionDance_Area.BP_LionDance_Area_C",
    POLE = "/Game/RenewalContent/Actors/SpecialMove/Volume/BP_LionDancing_Pole_Base.BP_LionDancing_Pole_Base_C",
    HEAD = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/Temp_HouHouHouHead/Weapon_Hun_Temp_HouHouHouHead.Weapon_Hun_Temp_HouHouHouHead",
    BUFF = "/Game/RenewalContent/Actors/SpecialMove/GE/GE_HouHouHouHead_CabbageBuff.GE_HouHouHouHead_CabbageBuff_C",
    FIRE = "/PBZCombatAsset/ActorData/Players/Hun/Abilities/LionHeadHouHouHou/BulletData_Hun_LionDanceHead_FireBall",
    T_HEAD = "CharacterState.HasTempWeapon.HouHouHouHead", T_POLE = "Ability.SpecialMove.Pole", T_BUFF = "CharacterState.AbilityState.LionDancer.CabbageBuff",
    T_COOL = "CharacterState.AbilityState.LionDancer.Cooldown",
    SCALE = 9,                  -- 区域原来 10 米见方：出了区域游戏就收走上桩的能力（登楼 §573.2）
    PER = 4, SINK = 4.5,        -- 一拍立几根 / 收桩后几秒再删
    FIRE_AT = 0.25, FIRE_UP = 92, FIRE_LOOP = 0.6,      -- 同登楼（pbz_tower_mobs.lua M.FIRE_*）
}
local st      -- { a, full, list, n, off, idle = {}, due = {} }
local valid = G.valid
local function full(o) local ok, n = pcall(function() return o:GetFullName() end); return ok and n or nil end
local function alive() return st ~= nil and valid(st.a) and full(st.a) == st.full end      -- 光看 valid 不够：内存可能被别的对象占了
local function tagged(a, tag)
    local ok, r = pcall(function() return a.AbilitySystemComponent:HasMatchingGameplayTag({ TagName = FName(tag) }) end)
    return ok and r == true
end
local said = {}
local function once(key, fmt, ...) if not said[key] then said[key] = true; out(fmt, ...) end end
function S.me() local a = G.getP1(); return a ~= nil and valid(a) and a or nil end
function S.onPole(a) a = a or S.me(); return a ~= nil and tagged(a, S.T_POLE) end
function S.wearing(a) a = a or S.me(); return a ~= nil and tagged(a, S.T_HEAD) end
function S.big() local a = S.me(); return a ~= nil and tagged(a, S.T_BUFF) end
function S.cooling() local a = S.me(); return a ~= nil and tagged(a, S.T_COOL) end
function S.falling(a) local ok, f = pcall(function() return a.CharacterMovement:IsFalling() end); return ok and f == true end
function S.ground(x, y)
    local a = S.me()
    local h = a and G.traceHit(a, { X = x, Y = y, Z = S.C.z + 200 }, { X = x, Y = y, Z = S.C.z - 400 }, { a })
    return h and h.Z or S.C.z
end

-- ---------------------------------------------------------------- 木桩
function S.list() return st and not st.off and st.list or nil end
function S.ready() return st ~= nil and not st.off and st.n >= #st.list end
function S.gone() return st == nil end
function S.build(list)      -- 立一套新的；上一套没拆完就先等
    if st then return false end
    local t0 = os.clock()
    local ok, a = pcall(function()
        local cls = LO.loadObject(S.AREA)
        local x = G.world():SpawnActor(cls, { X = S.C.x, Y = S.C.y, Z = S.C.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        x:SetActorScale3D({ X = S.SCALE, Y = S.SCALE, Z = 3 })
        return x
    end)
    if not ok or not valid(a) then once("area", "!! 舞狮对决：木桩区域没摆出来：%s", tostring(a)); return false end
    st = { a = a, full = full(a), list = list, n = 0, act = {}, due = {}, idle = {} }
    out("舞狮对决：木桩区域摆好（%.0f 毫秒），共 %d 根", (os.clock() - t0) * 1000, #list)
    return true
end
local function raise()      -- 一拍立几根
    local ok, err = pcall(function()
        local cls = LO.loadObject(S.POLE)
        for _ = 1, S.PER do
            local o = st.list[st.n + 1]
            if not o then return end
            local h = math.rad(o.yaw) / 2
            st.a:SpawnPole({ Rotation = { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) }, Translation = { X = S.C.x + o.x, Y = S.C.y + o.y, Z = S.C.z + o.top - R.TALL }, Scale3D = { X = 1, Y = 1, Z = 1 } }, true, cls, false)
            st.n = st.n + 1
        end
    end)
    if not ok then st.n = st.n + 1; once("pole", "!! 舞狮对决：立木桩出错：%s", tostring(err)) end
    if st.n >= #st.list then      -- 对上号：哪个对象是第几根
        pcall(function()
            st.a.ActivatedPoles:ForEach(function(_, e)
                local p = e:get()
                if not valid(p) then return end
                local l = p:K2_GetActorLocation()
                local o = R.nearest(st.list, l.X - S.C.x, l.Y - S.C.y, 20)
                if o then st.act[o.id] = p end
            end)
        end)
        local n = 0
        for _ in pairs(st.act) do n = n + 1 end
        out("%s舞狮对决：木桩立好 %d / %d 根", n == #st.list and "" or "!! ", n, #st.list)
    end
end
function S.sink()      -- 收桩：站在上面的人由游戏放下来，过几秒再拆
    if not st or st.off then return end
    st.off = now()
    if alive() then
        local ok, err = pcall(function() st.a:DeactivateAllPoles() end)
        if not ok then once("sink", "!! 舞狮对决：收木桩出错：%s", tostring(err)) end
    end
end
local function wreck()
    if alive() then
        pcall(function()
            local t = {}
            for _, k in ipairs({ "ActivatedPoles", "DeactivatedPoles" }) do st.a[k]:ForEach(function(_, e) t[#t + 1] = e:get() end) end
            for _, p in ipairs(t) do if valid(p) then p:K2_DestroyActor() end end
        end)
        pcall(function() st.a:K2_DestroyActor() end)
    end
    st = nil
end
function S.forget() st = nil end      -- 换了世界：旧对象只扔记录
function S.occupy(taken)      -- taken = { [桩号] = true }：别人脚下那几根，免得我跳过去叠在一起
    if not alive() then return end
    st.taken = st.taken or {}
    for id, p in pairs(st.act) do
        local on = taken[id] == true
        if on ~= (st.taken[id] == true) and valid(p) then
            st.taken[id] = on or nil
            pcall(function() p.Occupied = on end)
        end
    end
end
function S.standingOn(a)      -- 脚下是第几根
    a = a or S.me()
    if not (a and st) then return nil end
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    local o = ok and l and R.nearest(st.list, l.X - S.C.x, l.Y - S.C.y, 90)
    return o and o.id or nil
end

-- ---------------------------------------------------------------- 狮头、上桩、落桩（都是我自己）
function S.wear(tn)      -- 戴上了返回 true；资源没加载完就过会再来
    local a = S.me()
    if not a then return false end
    if S.wearing(a) then return true end
    if tn - (S.wearAt or -1e9) < 0.4 then return false end
    S.wearAt = tn
    local slot = LO.slot()
    local idx = math.max(0, LO.curIndex(a, slot) or 0)
    local ok, why = LO.setSlot(a, slot, idx, S.HEAD)
    if not ok and why ~= "pending" then once("wear", "!! 舞狮对决：狮头没戴上：%s", tostring(why)) end
    return S.wearing(a)
end
function S.jump() return alive() and (pcall(function() st.a:JumpAction() end)) or false end
function S.noClimb() if alive() then pcall(function() st.a.PolesPlayerCanJump:Empty() end) end end      -- 落桩以后不能再爬上去
function S.drop()      -- 我落桩
    local a = S.me()
    if not a then return false end
    S.noClimb()
    local lib, tag = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary"), { TagName = FName("Ability.SpecialMove.Pole.ForceExit") }
    local ok, err = pcall(function() lib:SendGameplayEventToActor(a, tag, { EventTag = tag, Instigator = a, Target = a, EventMagnitude = 0 }) end)
    if not ok then once("drop", "!! 舞狮对决：落桩事件没发出去：%s", tostring(err)) end
    return ok
end
function S.clean() local a = S.me(); if a and tagged(a, S.T_BUFF) then pcall(LO.removeGE, a, S.BUFF, "舞狮对决：上一回合采的青") end end
-- 平衡就是杀气条：几格就画几成，血一直满。对方那边的杀气条按我发的数画，也跟着动
local function barTo(a, frac)      -- 不写 0：打空由我们判，别让游戏自己先破防
    local mx = tonumber((G.attrOf(a, "Shachi_Max")))
    return mx and mx > 0 and mx * math.max(0.02, frac) or nil
end
function S.balance(frac)      -- 格数变了：走游戏自己的改属性，血条马上动
    local a = S.me()
    local v = a and barTo(a, frac)
    if v then
        local ok, r = pcall(G.attrModSet, a, "Shachi", v)
        if not (ok and r) then pcall(G.setAttr, a, "Shachi", v) end
    end
    local hx = a and tonumber((G.attrOf(a, "Health_Max")))
    if hx and hx > 0 then pcall(G.setAttr, a, "Health", hx) end
end
function S.hold(frac)      -- 每拍：杀气会自己回，不压住的话条是满的、格数却少了（12-28 用户反馈）
    local a = S.me()
    local v, c = a and barTo(a, frac), a and tonumber((G.attrOf(a, "Shachi")))
    if v and c and math.abs(c - v) > 1 then pcall(G.setAttr, a, "Shachi", v) end
end
-- 火球不带杀气伤害：不然我这台先把对手替身的杀气条打空又补回来，挨打的人还会在还剩一格时被游戏破防、摔下桩（12-28 日志）。
-- 我的攻击属性随状态包发给别人，他们那边我的替身也跟着是这个数。临时存档，打完读回自己的进度就没了
S.NO_CHI = 0.01
function S.noChi()
    local a = S.me()
    local c = a and tonumber((G.attrOf(a, "ShachiAttack")))
    if not c or c <= S.NO_CHI * 2 then return end
    local ok, r = pcall(G.attrModSet, a, "ShachiAttack", S.NO_CHI)
    if not (ok and r) then pcall(G.setAttr, a, "ShachiAttack", S.NO_CHI) end
    once("chi", "舞狮对决：火球不带杀气伤害（ShachiAttack %s → %s）", tostring(c), tostring((G.attrOf(a, "ShachiAttack"))))
end

-- ---------------------------------------------------------------- 锁定、火球
local function lockPoint(a)
    for _, e in pairs(a:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.ActorComponent"))) do
        local okG, c = pcall(function() return e:get() end)
        c = okG and c or e
        if valid(c) and c:GetFName():ToString() == "LockViewTarget" then return c end      -- 玩家身上的锁定点叫这个（Boss 的叫 LockOn…）
    end
end
function S.lock(target)      -- 没锁就锁上（火朝身体方向喷，没锁会乱喷）；返回锁着没有
    local a = S.me()
    if not (a and target and valid(target)) then return false end
    local ok, r = pcall(function()
        local tc = LO.targetingComp(a)
        if not tc then return false end
        if tc:HasLockTarget() then return true end
        local c = lockPoint(target)
        if not c then return false end
        local _, _, has = LO.tcSetLock(tc, { Component = c, SocketName = FName("None") })
        return has == true
    end)
    if not ok then once("lock", "!! 舞狮对决：锁定出错：%s", tostring(r)) end
    return ok and r == true
end
function S.unlock() local a = S.me(); local tc = a and LO.targetingComp(a); if tc then LO.tcStop(tc) end end
function S.aim(foes)      -- 我这口火朝哪：锁着人就是正对着的那个（foes = { { pid, a } }），没锁就只有朝向；返回 编号或 0, 朝向
    local a = S.me()
    if not a then return 0, 0 end
    local yaw, l, best, off = a:K2_GetActorRotation().Yaw, a:K2_GetActorLocation(), 0, 25.0
    local ok, has = pcall(function() return LO.targetingComp(a):HasLockTarget() end)
    if ok and has then
        for _, f in ipairs(foes) do
            local m = f.a:K2_GetActorLocation()
            local d = math.abs((math.deg(math.atan(m.Y - l.Y, m.X - l.X)) - yaw + 540) % 360 - 180)
            if d < off then best, off = f.pid, d end
        end
    end
    return best, math.floor(yaw % 360 + 0.5)
end
local shot = { n = 0 }
function S.myShot()      -- 我刚起了一口火没有（每拍问）：连点时同一个动作从中间接着播，看进度往回跳
    local a = S.me()
    if not a then return false end
    local _, _, name, pos = G.activeMontage(a)
    name, pos = name or "", pos or 0
    local yes = name:find("LionHead_.*Attack_") ~= nil and (name ~= shot.name or pos < (shot.pos or 0) - 0.05)
    shot.name, shot.pos = name, pos
    return yes
end
function S.queue(pid, big, target, yaw)      -- 别人喷了一口
    if not st or st.off then return end
    if #st.due < 24 then st.due[#st.due + 1] = { at = now() + S.FIRE_AT, pid = pid, big = big, target = target, yaw = yaw } end
end
function S.pitch(far, up, big)      -- 弹体会往下掉（初速 2000，重力倍率 普通 0.3 / 大火球 1.0，读弹体数据来的）：照直线发，大火球远了就砸在桩上
    local t = far / 2000
    return math.deg(math.atan(up + 490 * (big and 1.0 or 0.3) * t * t, far))
end
local function fireBall(a, big, target, face)
    local path = S.FIRE .. (big and "_Large" or "")
    local i, bd = LO.activeInstance(a, "GA_CommonUtilitiesPassive_C"), LO.loadObject(path .. "." .. path:match("[^/]+$"))
    if not i or not valid(bd) then return nil, "没有技能实例 / 弹体数据" end
    local l, yaw, pitch = a:K2_GetActorLocation(), face or a:K2_GetActorRotation().Yaw, 0
    if target and valid(target) then
        local m = target:K2_GetActorLocation()
        local dx, dy = m.X - l.X, m.Y - l.Y
        yaw, pitch = math.deg(math.atan(dy, dx)), S.pitch(math.sqrt(dx * dx + dy * dy), m.Z - l.Z - S.FIRE_UP, big)
    end
    local r = math.rad(yaw)
    return G.laserEmitterSpawn(i, a, { X = l.X + math.cos(r) * 25, Y = l.Y + math.sin(r) * 25, Z = l.Z + S.FIRE_UP }, { Pitch = pitch, Yaw = yaw, Roll = 0 }, bd)
end
-- 大火球擦到桩子就炸成普通爆炸，光看弹体名会当成小火：记着每人喷了哪几口、该什么时候到，挨打时按最对得上的那口算
function S.fly(tn, pid, a, big)
    local me, far = S.me(), 0
    if me then local l, m = a:K2_GetActorLocation(), me:K2_GetActorLocation(); far = math.sqrt((m.X - l.X) ^ 2 + (m.Y - l.Y) ^ 2) end
    st.air = st.air or {}
    st.air[#st.air + 1] = { pid = pid, big = big, at = tn + far / 2000 }
    while #st.air > 40 do table.remove(st.air, 1) end
end
function S.wasBig(tn, pid)      -- 刚挨的这一下是不是他的大火球；对上的那口用掉
    local best, off = nil, 0.6
    for i, o in ipairs(st and st.air or {}) do local d = math.abs(tn - o.at); if o.pid == pid and d < off then best, off = i, d end end
    return best ~= nil and table.remove(st.air, best).big == true
end
function S.balls(tn, actorOf)      -- 到点的发出去
    while st and st.due[1] and tn >= st.due[1].at do
        local o = table.remove(st.due, 1)
        local a, t = actorOf(o.pid), o.target and actorOf(o.target)
        if a and valid(a) then
            pcall(function()
                local _, _, name, pos = G.activeMontage(a)
                if name and name:find("LionHead_.*Attack_") and (pos or 0) > S.FIRE_LOOP + 0.3 then G.montageSetPos(a, S.FIRE_LOOP) end      -- 替身的动作也接着再播一口
            end)
            local ok, e, why = pcall(fireBall, a, o.big, t, o.yaw)
            S.fly(tn, o.pid, a, o.big)
            if not (ok and e) then once("ball", "!! 舞狮对决：替身的火球没发出来：%s", tostring(ok and why or e)) end
        end
    end
end
function S.rehead(tn, a, g)      -- 替身挨一口火，游戏就把它的狮头收了（临时武器），基础包 5 秒才核对一次：这里马上补戴
    if S.wearing(a) then return end
    if tn - (g.headAt or -1e9) < 0.3 then return end
    g.headAt = tn
    local slot = LO.slot()
    local idx = math.max(0, LO.curIndex(a, slot) or 0)
    local ok, why = LO.setSlot(a, slot, idx, S.HEAD)
    if not ok and why ~= "pending" then once("rehead", "!! 舞狮对决：替身的狮头没补上：%s", tostring(why)) end
end
function S.mates(tn, pids, actorOf)      -- 替身被打一下后站桩的姿势会没了：补上（登楼 matesStep）
    if not st then return end
    for _, pid in ipairs(pids) do
        local a, g = actorOf(pid), st.idle[pid] or {}
        st.idle[pid] = g
        if a and valid(a) then
            S.rehead(tn, a, g)
            local _, mt, name = G.activeMontage(a)
            name = name or ""
            if name:find("LionHead_.*Battle_Idle") then g.mt = mt end
            if name == "" and g.name == "" and valid(g.mt) and tn - (g.at or -1e9) > 0.5 then g.at = tn; G.playOn(a, g.mt) end
            g.name = name
        end
    end
end
-- 我挨了几下：游戏每一下伤害当场记着谁、哪颗弹体打的（§499 OnTaken）。同一口火的弹体和爆开隔得很近，只算一下
function S.hits()
    local a = S.me()
    if not a then return {} end
    local t, since = {}, S.seenAt or os.clock()
    for _, h in ipairs(G.takenSince(a, since, nil)) do
        since = math.max(since, h.t)
        if tostring(h.bd):find("LionDance", 1, true) or tostring(h.bd):find("LionDancer", 1, true) then
            t[#t + 1] = { t = h.t, owner = h.owner, big = tostring(h.bd):find("Large", 1, true) ~= nil, bd = h.bd }
        else once("other" .. tostring(h.bd), "舞狮对决：挨了一下不是火球的（%s），不算", tostring(h.bd)) end
    end
    S.seenAt = since
    return t
end
function S.now() return os.clock() end      -- S.hits 里 t 用的钟
function S.seen() S.seenAt = os.clock() end      -- 这之前挨的都不算
function S.step(tn)
    if not st then return end
    if not alive() then st = nil; return end
    if st.off then if tn - st.off >= S.SINK then wreck() end; return end
    if st.n < #st.list then raise() end
end
return S
end
