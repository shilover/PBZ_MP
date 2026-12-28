-- pbz_tower_mobs.lua —— 登楼的怪：按层刷、血量、死亡，以及双人时的同步（docs/TOWER.md §2、§7）
-- 里武林那套（pbz_royale_mobsync）是给大地图写的（走近才生成、谁近谁当主人）；这里两个人一直在同一块小场地，做简单的：
--   · 房主那台跑真怪（AI、血量、死活都由它判），另一台放替身（停 AI，按房主发的位置 / 动作摆，放同一个技能，靠它打到本机玩家）
--   · 每台只认自己打的那几下：房主直接扣，队友报给房主（X）；别人替身在我这边打出来的一律还原
--   · 怪都挂锁血，血到底由房主判死，再走游戏自己的死亡动作
--   · 换房主：新房主把替身拆掉，按最后的位置和血量重新刷成真怪（promote）
-- 每层的名单各台按种子自己算（pbz_tower_rules），线上只有编号
--
-- M = require("pbz_tower_mobs")(o)，o：G、R、engine()、out、now
--   isHost() / myPid() / targets() → { {pid, a}… } 能打的人 / actorOf(pid) / pidOf(actor) / others() → 房里还有没有别的参赛者 / watched() → 房里有没有观众
--   横版（mods/side）也用这一份，多给三个：spot(d, 是不是 Boss, 第几次) → x, y, z 落点自己定 / onPlaced(d) 刚生成 / onDie(d) 这台上死了一只（两台都会叫）
--   send(op, data) / dmgMul(子弹短名, 来源) → 我这一下乘多少 / onKill(d, 谁) / onSpawnFail(d)
return function(o)
local G, R = o.G, o.R
local out, now = o.out or function() end, o.now
local M = {
    SPAWN_GAP = 0.35, LEVEL_AT = 0.4, GROUND_AT = 1.2, READY_MAX = 1.0, TRIES = 5,
    ROOM = 350.0, ROOM_BOSS = 800.0, FROM_PLAYER = 600.0,
    OUT_R = 4500.0, OUT_Z = 800.0,
    FOCUS_SEC = 1.0, CHASE_SEC = 1.5, CHASE_FAR = 1200.0,
    ST_SEC = 0.2, REP_SEC = 0.1, KEEP_SEC = 1.0, PER_PACKET = 10,
    IMMUNE_SEC = 30.0, STALL_SEC = 60.0,
    HOME_R = 1700.0,      -- 灭法之法绕着场地中心飞的半径（原版 2500，场地才 2400）
    KIDS_SEC = 0.5,                -- Boss 自己召的随从多久看一次
    FIRE_AT = 0.25, FIRE_UP = 92, FIRE_LOOP = 0.6,      -- 队友喷火：收到后多少秒出火球（本人起手 0.34 秒，路上算掉一点）、离身体中心多高、连点时动作从第几秒接着播（12-27 量的）
    OFF_AT = { 0.1, 0.6, 1.4 },    -- 他离开桩后第几秒清脚的目标点
    HEAD_WAIT = 15.0,              -- 队友先抢到狮头：我这边剩下的小狮子再留多少秒（让我也有机会抢），到点收掉
    STAND_Z = 270.0,               -- 他站在地上最高约 214
    PERCH_Z = 320.0,               -- 会跳桩的 Boss 在房主那边高过这么多 = 站在桩上（站地上约 214）
    SINK_SEC = 4.0,                -- 收掉的木桩沉多久再删
    POLE_PER = 30, POLE_NEAR = 3,      -- 木桩一条消息最多几根 / 差几厘米以内算同一根
    STAGE_SEC = 4.0,               -- Boss 倒下多久后拆掉给他摆的关卡物件（木桩沉下去要几秒）
    STRAY_R = 3400.0, STRAY_UP = 500.0, STRAY_SEC = 20.0, STRAY_NEAR = 1500.0,  -- 离中心多远 / 离地多高 / 隐身，连着这么久就放回来（空中连招实测滞空 14 秒）；站在地上、人就在这么近 = 在打，不算（入口楼梯那边 36 米也能走）
    CORPSE_SEC = 5.0, MINE_SEC = 8.0, PRELOAD_GAP = 0.3,
    ARENA = { x = 3454.0, y = 287226.0, z = 1999326.0, r = 2400.0 },
    tough = 1,      -- 束缚"伤害"：我们打出的伤害 ×25% = 怪的血 ×4（两台一样）。不改自己的攻击力：分身、跳伤、固定伤害的招不看攻击力，会漏
    ease = 1,       -- 难度（TIER.EASE）：怪的血再乘多少
    defs = {}, floor = 0, mul = 0.5, alive = 5, corpses = {}, queue = {},
}
local A = M.ARENA
local names, nameN, nameIn, hitQ = {}, 0, {}, {}
local judge = {}      -- 队友报来、等着判挡没挡住的伤害
local lastSpawn, lastSt, lastRep, serial, lastPre = -1e9, -1e9, -1e9, 0, -1e9
local bad = {}

local function E() return o.engine() end
local function valid(a) return a ~= nil and G.valid(a) end
local function loc(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local function full(a) local ok, n = pcall(function() return a:GetFullName() end); return ok and n or nil end
local function same(d) return d.a ~= nil and valid(d.a) and full(d.a) == d.full end      -- 名字对不上 = 那只没了、内存给了别的对象
local function attr(a, k) return tonumber((G.attrOf(a, k))) end
local function d2(l, x, y) return math.sqrt((l.X - x) ^ 2 + (l.Y - y) ^ 2) end
local function setAttr(a, k, v)
    local ok, r = pcall(G.attrModSet, a, k, v)
    if ok and r then return true end
    if G.setAttrBase and k ~= "Health" and k ~= "Shachi" then pcall(G.setAttrBase, a, k, v) end
    pcall(G.setAttrCur, a, k, v)
    return false
end
local function r0(v) return math.floor((tonumber(v) or 0) + 0.5) end

-- ---------------------------------------------------------------- 开一层 / 收掉
-- 队友替身正在打的那只（最近的活怪）该除多少（基础包 MOBDIV）
function M.allyDiv(pup)
    if not (M.floor > 0 and E() and E().allyMul) then return nil end
    local at, best, a = pup:K2_GetActorLocation(), nil, nil
    for _, d in ipairs(M.defs) do
        if d.state ~= "dead" and d.leveled and d.a and valid(d.a) then
            local p = d.a:K2_GetActorLocation()
            local dd = (p.X - at.X) ^ 2 + (p.Y - at.Y) ^ 2
            if not best or dd < best then best, a = dd, d.a end
        end
    end
    return E().allyMul(M.level, a)
end
function M.begin(plan, mul, alive)
    M.clear("开新的一层", true)
    M.floor, M.level, M.mul, M.alive = plan.floor, plan.level, mul, alive
    if MOBDIV then MOBDIV.src, MOBDIV.box = M.allyDiv, {} end
    M.bossMul = plan.hp or 1      -- 几只 Boss 一起上时每只再少一点，小怪 / 精英不变
    for i, x in ipairs(plan.list) do
        M.defs[i] = { id = i, rec = x.rec, kind = x.kind, after = x.after, also = x.also, clear = x.clear, part = x.hp, sec = x.sec, q = x.q, px = x.px, py = x.py, frac = 1, state = "wait", tries = 0 }
    end
    out("登楼（怪）：第 %d 层，%d 只，等级 %d，血 ×%.2f%s%s%s，同时最多 %d 只", M.floor, #M.defs, M.level, M.mul, M.bossMul ~= 1 and string.format("（Boss 再 ×%.2f）", M.bossMul) or "",
        M.tough ~= 1 and string.format("（束缚再 ×%.2f）", M.tough) or "", M.ease ~= 1 and string.format("（难度再 ×%.2f）", M.ease) or "", alive)
end
-- 队友 / 观众那台的 Boss 血条（基础包 MOBBAR，§558；老基础包没有 = 没血条）。房主那台是真怪，游戏自己会显示
local barErr
local function barStep(d, tn)
    local B = rawget(_G, "MOBBAR")
    if not B or d.role ~= "rep" or d.kind ~= "boss" and d.kind ~= "comp" then return end
    d.bar = d.bar or {}
    local ok, err = pcall(B.step, d.bar, d.a, tn, d.frac, tostring(d.rec.name), o.recName and o.recName(d.rec) or nil, d.barEx)
    if not ok and not barErr then barErr = true; out("!! 登楼（怪）：替身血条出错：%s", tostring(err)) end
end
local function barOff(d)
    local B = rawget(_G, "MOBBAR")
    if B and d.bar then pcall(B.off, d.bar, d.a and same(d) and d.a or nil) end
    d.bar = nil
end
-- 有的 Boss 的招要靠关卡里的物件（舞狮尊主跳桩要"舞狮区域"）：他上场时每台各摆一个在场地正中，他没了就收掉
local stage      -- { a, full, d, off }
local function stageOn(d)
    if not d.rec.stage or stage and stage.d == d then return end
    if stage then gearOff(stage); pcall(function() stage.a:K2_DestroyActor() end); stage = nil end
    local t0 = os.clock()
    local ok, a = pcall(function()
        local cls = E().loadMobClass(d.rec.stage)
        local x = G.world():SpawnActor(cls, { X = A.x, Y = A.y, Z = A.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        local k = d.rec.stageScale or 1
        x:SetActorScale3D({ X = k, Y = k, Z = 3 })      -- 原来只有 6 米高，在桩上一跳就出去了
        return x
    end)
    if not ok or not valid(a) then out("!! 登楼（怪）：%s 要用的关卡物件没摆出来：%s", tostring(d.rec.name), tostring(a)); return end
    stage = { a = a, full = full(a), d = d, mine = {}, inbox = {}, guests = {}, marked = {}, sunk = {}, copied = {} }
    out("登楼（怪）：%s 要用的关卡物件摆好了（%.0f 毫秒）", tostring(d.rec.name), (os.clock() - t0) * 1000)
end
-- 他身上抢来的临时武器（狮头）：喷火照兵器等级乘。改的是内存里的武器配置，所有玩法共用，收尾一定改回去
local function gearSet(s, mul)
    local ok, n = pcall(function()
        local cfg, k = StaticFindObject(s.d.rec.gear), 0
        if not valid(cfg) then return 0 end
        local first = s.gearWas == nil
        if first then s.gearWas = {} end
        cfg["Weapon Attack Multipliers"]:ForEach(function(tag, x)
            local name = tag:get().TagName:ToString()
            if first then s.gearWas[name] = tonumber(x:get()) end
            if s.gearWas[name] then x:set(s.gearWas[name] * mul); k = k + 1 end
        end)
        return k
    end)
    return ok and n > 0, n
end
local function gearOff(s) if s and s.gearWas then gearSet(s, 1); s.gearWas = nil end end
local function gearStep(s, tn)
    if not s.d.rec.gear or s.gearWas or tn - (s.gearAt or -1e9) < 2 then return end      -- 没加载的对象找一次约 31 毫秒，2 秒试一次
    s.gearAt = tn
    local mul = (o.weaponMult and o.weaponMult() or 1) * (s.d.rec.gearX or 1)
    if gearSet(s, mul) then out("登楼（怪）：抢来的狮头跟着兵器等级，伤害 ×%.1f", mul) end
end
local function stageOff(d)      -- 先让木桩沉下去、站在上面的人下来，过几秒再拆
    if not stage or stage.off or d and stage.d ~= d then return end
    stage.off = now()
    gearOff(stage)
    if valid(stage.a) and full(stage.a) == stage.full then pcall(function() stage.a:DeactivateAllPoles() end) end
end
local function stageStep(tn)
    if not stage or not stage.off or tn - stage.off < M.STAGE_SEC then return end
    if valid(stage.a) and full(stage.a) == stage.full then
        pcall(function()      -- 木桩一起删，不留在场地底下
            local t = {}
            for _, k in ipairs({ "ActivatedPoles", "DeactivatedPoles" }) do stage.a[k]:ForEach(function(_, e) t[#t + 1] = e:get() end) end
            for _, x in ipairs(stage.sunk) do t[#t + 1] = x.a end
            for _, p in ipairs(t) do if valid(p) then p:K2_DestroyActor() end end
        end)
        pcall(function() stage.a:K2_DestroyActor() end)
    end
    stage = nil
end
-- 他自己召的随从生来没有等级（500 血，一刀没）：跟着这层的等级。原版最后一只打不死、只能处决，锁血线是"Boss 血的 1%"，
-- 比它自己的血还高就一滴都掉不了（12-27 用户"一个打不动"）→ 换成按它自己的血算，打到底就能处决
local LOCK = "/PBZCombatAsset/Prototypes/GameplayEffects/GE_LockHealthButCanExecuted.GE_LockHealthButCanExecuted_C"
local around
local function tagged(a, tag)
    local ok, r = pcall(function() return a.AbilitySystemComponent:HasMatchingGameplayTag({ TagName = FName(tag) }) end)
    return ok and r == true
end
local function myKids(s)
    local t = {}
    local mine = {}      -- 这层本来就排了同一种小怪（双人配的小兵）：那不是他召的
    for _, d in ipairs(M.defs) do if d.full then mine[d.full] = true end end
    for f, a in pairs(around()) do if f:find(s.d.rec.kids, 1, true) and not mine[f] then t[f] = a end end
    return t
end
-- 戴着狮头（12-27 双开）：① 火朝身体的方向喷，没锁定目标就乱喷 → 没锁就锁他；② 小狮子两台各召各的，他要等房主那台的
-- 死光才肯在桩上出手（之前只挑衅）→ 谁先抢到告诉大家，别人那里剩下的过一会收掉
local headN = 0
local function lockPoint(a)
    for _, e in pairs(a:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.ActorComponent"))) do
        local okG, c = pcall(function() return e:get() end)
        c = okG and c or e
        if valid(c) and c:GetFName():ToString():find("LockOn", 1, true) then return c end
    end
end
local function headStep(s, tn)
    if not s.d.rec.head or not s.d.a then return end
    local me = o.actorOf(o.myPid())
    local on = me and valid(me) and tagged(me, s.d.rec.head) or false
    if on and not s.head then headN = headN + 1; o.send("H", M.floor .. "," .. headN) end
    s.head = on
    if on then s.headAt = tn end
    if on and tn - (s.lockAt or -1e9) >= 1 then
        s.lockAt = tn
        pcall(function()
            local tc = G.LO.targetingComp(me)
            if not tc or tc:HasLockTarget() then return end
            local c = lockPoint(s.d.a)
            if not c then return end
            local _, _, has = G.LO.tcSetLock(tc, { Component = c, SocketName = FName("None") })
            if not s.lockSaid then s.lockSaid = true; out("登楼（怪）：戴着狮头，锁定 %s：%s", tostring(s.d.rec.name), tostring(has)) end
        end)
    end
    if s.mate and tn >= s.mate.at then
        local n = 0
        for f, a in pairs(myKids(s)) do
            if s.mate.kids[f] and (attr(a, "Health") or 0) > 0 then
                n = n + 1
                pcall(function() G.LO.removeGE(a, LOCK, "登楼：收掉剩下的随从") end)
                pcall(function() G.attrModSet(a, "Health", 0) end)
            end
        end
        s.mate = nil
        if n > 0 then out("登楼（怪）：队友抢到狮头 %.0f 秒了，收掉我这边剩下的 %d 只随从", M.HEAD_WAIT, n) end
    end
end
-- 队友在桩上把他的杀气打空：替身在房主这边不会真喷火，杀气写成 0 游戏也不触发破防（只认真的打中）→ 用他的替身在原地补一下，
-- 他才会摔下桩躺着（12-27 双开：差最后一口，两边一起下了桩，他却没倒）
local BREAK_BD = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/NiTouChe/BD_NiTouChe_Overlap.BD_NiTouChe_Overlap"
local function breakBoss(s, from)
    local tn = now()
    if s.brkAt and tn - s.brkAt < 10 then return true end
    local ok, r = pcall(function()
        local a, pup = s.d.a, o.actorOf(from)
        local i, bd = pup and G.LO.activeInstance(pup, "GA_CommonUtilitiesPassive_C"), G.LO.loadObject(BREAK_BD)
        if not i or not valid(bd) then return false end
        local l = a:K2_GetActorLocation()
        G.attrModSet(a, "Shachi", 1)
        s.brkEm = G.laserEmitterSpawn(i, pup, { X = l.X, Y = l.Y, Z = l.Z - 60 }, { Pitch = 0, Yaw = 0, Roll = 0 }, bd)
        return s.brkEm ~= nil
    end)
    s.brkAt = tn
    out("%s登楼（怪）：%s 号打空了 %s 的杀气，补上破防%s", ok and r and "" or "!! ", tostring(from), tostring(s.d.rec.name), ok and r and "" or "没成：" .. tostring(r))
    return ok and r
end
local function poleEnd(s) local ok, err = pcall(function() s.a:DeactivateAllPoles() end); if not ok then out("!! 登楼（怪）：收木桩出错：%s", tostring(err)) end end
local function breakStep(s, tn)
    if s.brkEm and tn - s.brkAt > 0.8 then pcall(G.destroyActor, s.brkEm); s.brkEm = nil end
    if s.endAt and tn >= s.endAt then s.endAt = nil; if #s.a.ActivatedPoles > 0 then poleEnd(s) end end
end
function M.onHead(from, floor, off)      -- 队友抢到狮头 / 被打下桩。小狮子 只记现在场上这几只：下一次跳桩新召的不算
    local s = stage
    if not s or s.off or floor ~= M.floor or not s.d.rec.kids then return end
    s.heads = s.heads or {}
    s.heads[from] = not off or nil
    if off then
        -- 12-27 用户「客机被打下来了，木桩阶段 boss 应该也结束才对」：游戏只收了他那台的桩，房主这边的 Boss 不知道，会一直站在桩上、
        -- 小狮子也不再来 → 房主也收。还有别人戴着狮头就先不收
        if o.isHost() and not s.head and next(s.heads) == nil and #s.a.ActivatedPoles > 0 then
            out("登楼（怪）：%s 号被打下木桩，木桩阶段结束", tostring(from))
            local c, m = attr(s.d.a, "Shachi"), attr(s.d.a, "Shachi_Max")
            if c and m and c < m * 0.08 and breakBoss(s, from) then s.endAt = now() + 1.5 else poleEnd(s) end      -- 他那边先打空、桩先没了：我这边只差一口
        end
        return
    end
    local t = {}
    for f in pairs(myKids(s)) do t[f] = true end
    s.mate = { at = now() + M.HEAD_WAIT, kids = t }
end
-- 木桩（12-27 双开用户「主机和客机的木桩好像不一样，所以主机看着客机没在木桩上」）：每台自己随机立，对不上 → 互相照着立：
--   · Boss 立的听房主的：别人把自己随机出来的收掉，在房主那些位置立起来
--   · 处决小狮子时游戏给本机玩家另立几根能跳上去的，归他自己：发给房主，房主照着立，再随房主的名单到大家那里
--   · 谁脚下那根（玩家 / Boss）也标上，免得别人跳到同一根
local POLE = "/Game/RenewalContent/Actors/SpecialMove/Volume/BP_LionDancing_Pole_%s.BP_LionDancing_Pole_%s_C"
local function poles(s)
    local t = {}
    s.a.ActivatedPoles:ForEach(function(_, e)
        local p = e:get()
        if not valid(p) then return end
        local l, r = p:K2_GetActorLocation(), p:K2_GetActorRotation()
        local x = { a = p, x = r0(l.X - A.x), y = r0(l.Y - A.y), z = r0(l.Z - A.z), yaw = r0(r.Yaw), jump = p.PlayerCanJump == true, link = p.CanCreateLink == true,
            cls = p:GetClass():GetFName():ToString():match("_Pole_(%a+)_C$") or "Base" }
        x.k = x.x .. "," .. x.y .. "," .. x.z
        x.occ = p.Occupied == true and not s.marked[x.k]
        t[#t + 1] = x
    end)
    return t
end
local function near(p, q) return p.cls == q.cls and math.abs(p.x - q.x) <= M.POLE_NEAR and math.abs(p.y - q.y) <= M.POLE_NEAR and math.abs(p.z - q.z) <= M.POLE_NEAR end
local function pick(list, w) for _, p in ipairs(list) do if near(p, w) then return p end end end
-- 立新的之前先清空他的备用池：SpawnPole 会拿正在下沉的那根再立，下沉动画播完模型就沉在地下 5 米（12-27 用户「客机看boss的木桩不存在」；
-- 自己被打下桩时游戏会把这台的桩全沉了，也是这样）。清出来的让它沉完再删
local function poolClear(s, tn)
    local t = {}
    s.a.DeactivatedPoles:ForEach(function(_, e) local p = e:get(); if valid(p) then t[#t + 1] = p end end)
    for _, p in ipairs(t) do s.a:UnregisterPole(p); s.sunk[#s.sunk + 1] = { a = p, at = tn } end
end
local function sunkStep(s, tn)
    while s.sunk[1] and tn - s.sunk[1].at > M.SINK_SEC do
        local p = table.remove(s.sunk, 1).a
        if valid(p) then p:K2_DestroyActor() end
    end
end
local function polePut(s, w)
    if #s.a.DeactivatedPoles > 0 then poolClear(s, now()) end
    local h, cls = math.rad(w.yaw) / 2, E().loadMobClass(string.format(POLE, w.cls, w.cls))
    s.a:SpawnPole({ Rotation = { X = 0, Y = 0, Z = math.sin(h), W = math.cos(h) }, Translation = { X = A.x + w.x, Y = A.y + w.y, Z = A.z + w.z }, Scale3D = { X = 1, Y = 1, Z = 1 } }, w.jump, cls, w.link)
end
local function poleCut(s, p) s.marked[p.k] = nil; s.a:DeactivatePole(p.a) end
local function poleMark(s, p, on)
    if on and not p.occ and not s.marked[p.k] then s.marked[p.k] = true; p.a.Occupied = true
    elseif not on and s.marked[p.k] then s.marked[p.k] = nil; p.a.Occupied = false end
end
-- 我这台的木桩里哪些归我：能跳上去的。别的是他的替身在我这边自己补的，不要（12-27 有一根悬在半空）
local function polesMine(s, have)
    for _, p in ipairs(have) do
        if pick(s.mine, p) then p.own = true
        elseif p.jump and not (s.want and pick(s.want, p)) and not pick(s.copied, p) then p.own = true; s.mine[#s.mine + 1] = p end
    end
end
local function polesSend(s, have, tn, host)
    local t = {}
    for _, p in ipairs(have) do
        if host or p.own or p.occ then t[#t + 1] = string.format("%d,%d,%d,%d,%d,%s", p.x, p.y, p.z, p.yaw, (p.jump and 1 or 0) + (p.link and 2 or 0) + (p.occ and 4 or 0) + (p.own and 8 or 0), p.cls) end
    end
    local all = table.concat(t, ";")
    if all == (s.poleLast or "") and (all == "" or tn - s.poleAt < 5) then return end      -- 没变也 5 秒补一次（刚进来的观众）
    s.poleLast, s.poleAt, s.poleN = all, tn, (s.poleN or 0) + 1
    local parts = math.max(1, math.ceil(#t / M.POLE_PER))
    for k = 1, parts do o.send("Q", string.format("%d,%d,%d,%d|%s", M.floor, s.poleN, k, parts, table.concat(t, ";", (k - 1) * M.POLE_PER + 1, math.min(#t, k * M.POLE_PER)))) end
end
function M.onPoles(from, data, isHost)
    local f, n, k, parts, rest = tostring(data):match("^(%d+),(%d+),(%d+),(%d+)|(.*)$")
    local s = stage
    if not f or not s or s.off or tonumber(f) ~= M.floor or not (isHost or o.isHost()) then return end
    local c = s.inbox[from]
    if not c or c.n ~= n then c = { n = n, got = 0, p = {} }; s.inbox[from] = c end
    k, parts = tonumber(k), tonumber(parts)
    if not c.p[k] then c.p[k] = rest; c.got = c.got + 1 end
    if c.got < parts then return end
    local t = {}
    for i = 1, parts do
        for x, y, z, yaw, fl, cls in (c.p[i] or ""):gmatch("(-?%d+),(-?%d+),(-?%d+),(-?%d+),(%d+),(%a+)") do
            fl = tonumber(fl)
            t[#t + 1] = { x = tonumber(x), y = tonumber(y), z = tonumber(z), yaw = tonumber(yaw), jump = fl % 2 == 1, link = fl & 2 ~= 0, occ = fl & 4 ~= 0, own = fl & 8 ~= 0, cls = cls }
        end
    end
    if isHost then s.want = t else s.guests[from] = s.guests[from] or { put = {} }; s.guests[from].list = t end
end
local function poleSay(s, who, cut, put, n)
    if cut + put > 0 and (s.poleSaid or 0) < 12 then s.poleSaid = (s.poleSaid or 0) + 1; out("登楼（怪）：木桩照%s的摆：收掉 %d 根，立 %d 根，共 %d 根", who, cut, put, n) end
end
local function polesFollow(s, have)      -- 我不是房主：和他的名单一样，我自己那几根除外
    local want, cut, put = s.want, 0, 0
    if not want then return end
    if #want == 0 and #have > 0 then      -- 他那边收桩了：我也收（站在上面的人由游戏放下来）
        s.mine, s.copied, s.headAt = {}, {}, nil
        s.a:DeactivateAllPoles()
        poleSay(s, "房主", #have, 0, 0)
        return
    end
    if #have == 0 and #want > 0 and s.headAt and now() - s.headAt < 3 then      -- 刚才还戴着狮头，桩一下全没了 = 我被打下来了
        s.headAt, s.mine, s.copied = nil, {}, {}
        headN = headN + 1
        o.send("H", M.floor .. "," .. headN .. ",0")
        s.want = nil      -- 等他的新名单
        return
    end
    for _, p in ipairs(have) do
        local w = pick(want, p)
        if w then poleMark(s, p, w.occ) elseif not p.own then poleCut(s, p); cut = cut + 1 end
    end
    for _, w in ipairs(want) do if not pick(have, w) and not pick(s.mine, w) then polePut(s, w); s.copied[#s.copied + 1] = w; put = put + 1 end end      -- 照着立的不算我的。我自己的那根沉了，他还没跟上：不补
    poleSay(s, "房主", cut, put, #want)
end
local function polesGuests(s, have)      -- 我是房主：别人抢狮头带出来的那几根，照着立；他那边没了，我也收
    local occ = {}
    for pid, g in pairs(s.guests) do
        local cut, put = 0, 0
        for _, w in ipairs(g.list) do
            local p = pick(have, w)
            if p then occ[p] = occ[p] or w.occ elseif w.own and not pick(g.put, w) then polePut(s, w); g.put[#g.put + 1] = w; put = put + 1 end
        end
        for i = #g.put, 1, -1 do
            if not pick(g.list, g.put[i]) then
                local p = pick(have, g.put[i])
                if p then poleCut(s, p); p.gone = true; cut = cut + 1 end
                table.remove(g.put, i)
            end
        end
        poleSay(s, " " .. tostring(pid) .. " 号", cut, put, #g.list)
    end
    for _, p in ipairs(have) do if not p.gone then poleMark(s, p, occ[p]) end end
end
local function poleStep(s, tn)
    local ok, err = pcall(function()
        local host, have = o.isHost(), poles(s)
        sunkStep(s, tn)
        if not host then polesMine(s, have) end
        polesSend(s, have, tn, host)
        if host then polesGuests(s, have) else polesFollow(s, have) end
    end)
    if not ok and not s.poleErr then s.poleErr = true; out("!! 登楼（怪）：对齐木桩出错：%s", tostring(err)) end
end
-- 他的两只脚（12-27 双开用户「客机看boss在地上」）：跳桩被动每帧把左右脚钉在 OccupiedPoleA / B 那两根上。别人那台记的是自己随机立的、
-- 已经被收掉沉进地下的桩 → 脚钉在地下，身子跟着被拽下去两米。房主发他现在踩哪两根，别人照着指
local function feetInst(s)
    if s.footI and valid(s.footI) then return s.footI end
    local tn = now()
    if not s.d.a or tn - (s.footAt or -1e9) < 1 then return nil end
    s.footAt, s.footI = tn, G.LO.activeInstance(s.d.a, s.d.rec.feet)
    return s.footI
end
local FOOT = { "OccupiedPoleA", "OccupiedPoleB" }
local function feetSend(s, tn)
    local i = feetInst(s)
    if not i then return end
    local t = {}
    for k, name in ipairs(FOOT) do
        local p = i[name]
        if not valid(p) then return end
        local l = p:K2_GetActorLocation()
        t[k] = string.format("%d,%d,%d", r0(l.X - A.x), r0(l.Y - A.y), r0(l.Z - A.z))
    end
    local all = table.concat(t, ";")
    if all == s.footLast and tn - s.footSent < 2 then return end
    s.footLast, s.footSent, s.footN = all, tn, (s.footN or 0) + 1
    o.send("F", M.floor .. "|" .. all .. "|" .. s.footN)
end
function M.onFeet(data)
    local f, a, b = tostring(data):match("^(%d+)|([%d,%-]+);([%d,%-]+)|%d+$")
    local s = stage
    if f and s and not s.off and tonumber(f) == M.floor and not o.isHost() and (not s.feet or s.feet[1] ~= a or s.feet[2] ~= b) then s.feet, s.footP, s.footTry = { a, b }, nil, nil end
end
local function feetFollow(s, tn)
    if not s.feet then return end
    local i = feetInst(s)
    if not i then return end
    local P = s.footP
    if P and not (valid(P[1]) and valid(P[2]) and P[1].Activated == true and P[2].Activated == true) then P = nil end
    if not P then
        if tn - (s.footTry or -1e9) < 0.3 then return end      -- 那根还没照着立出来：过一会再找
        s.footTry = tn
        local at = {}
        for _, p in ipairs(poles(s)) do at[p.k] = p.a end
        P = { at[s.feet[1]], at[s.feet[2]] }
        if not (P[1] and P[2]) then return end
        s.footP = P
    end
    for k, name in ipairs(FOOT) do
        local cur = i[name]
        if not valid(cur) or cur:GetAddress() ~= P[k]:GetAddress() then i[name] = P[k] end
    end
end
-- 队友戴着狮头喷火（12-27 用户「1号 看不到2号吐出去的弹药」）：火球是 GA_StandingOnPole 自己发的，替身站桩只摆动作、不放这个技能 →
-- 喷的人每起一口发一条 J，别人用他的替身照样发一颗。只是看的：替身打中怪不算数（扣血扣杀气由他那台报）。
-- 别靠看替身的动作猜：连点时是同一个动作从 0.6 秒处反复接着播，0.45 秒一颗，替身只看得到第一口（用户「主机只能看见第一炮」）
local FIRE_BD = "/PBZCombatAsset/ActorData/Players/Hun/Abilities/LionHeadHouHouHou/BulletData_Hun_LionDanceHead_FireBall.BulletData_Hun_LionDanceHead_FireBall"
local function fireBall(s, a)
    local i, bd = G.LO.activeInstance(a, "GA_CommonUtilitiesPassive_C"), G.LO.loadObject(FIRE_BD)
    if not i or not valid(bd) then return end
    local l, yaw, pitch = a:K2_GetActorLocation(), a:K2_GetActorRotation().Yaw, 0
    local m = valid(s.d.a) and s.d.a:K2_GetActorLocation()
    if m then
        local dx, dy = m.X - l.X, m.Y - l.Y
        local to = math.deg(math.atan(dy, dx))
        if math.abs((to - yaw + 540) % 360 - 180) < 45 then yaw, pitch = to, math.deg(math.atan(m.Z - 60 - l.Z - M.FIRE_UP, math.sqrt(dx * dx + dy * dy))) end      -- 他锁着 Boss：朝他身子
    end
    local r = math.rad(yaw)
    G.laserEmitterSpawn(i, a, { X = l.X + math.cos(r) * 25, Y = l.Y + math.sin(r) * 25, Z = l.Z + M.FIRE_UP }, { Pitch = pitch, Yaw = yaw, Roll = 0 }, bd)
end
local fireN = 0
local function myFire(s)
    if not s.head then s.fireName = nil; return end
    local me = o.actorOf(o.myPid())
    if not valid(me) then return end
    local _, _, name, pos = G.activeMontage(me)
    name, pos = name or "", pos or 0
    if name:find("LionHead_.*Attack_") and (name ~= s.fireName or pos < s.firePos - 0.05) then fireN = fireN + 1; o.send("J", M.floor .. "," .. fireN) end
    s.fireName, s.firePos = name, pos
end
function M.onFire(from, floor)
    local s = stage
    if not s or s.off or floor ~= M.floor then return end
    s.look = s.look or {}
    local g = s.look[from] or {}
    s.look[from], g.due = g, g.due or {}
    if #g.due < 8 then g.due[#g.due + 1] = now() + M.FIRE_AT end
    local a = o.actorOf(from)
    local ok, _, _, name, pos = pcall(G.activeMontage, a)
    if ok and name and name:find("LionHead_.*Attack_") and (pos or 0) > M.FIRE_LOOP + 0.3 then pcall(G.montageSetPos, a, M.FIRE_LOOP) end      -- 替身的动作也接着再播一口
end
local function matesStep(s, tn)
    myFire(s)
    s.look = s.look or {}
    for pid, g in pairs(s.look) do
        local a = o.actorOf(pid)
        while g.due and g.due[1] and tn >= g.due[1] do
            table.remove(g.due, 1)
            if valid(a) then fireBall(s, a) end
        end
    end
    for pid in pairs(s.heads or {}) do
        local a, g = o.actorOf(pid), s.look[pid] or {}
        s.look[pid] = g
        if valid(a) then
            local _, mt, name = G.activeMontage(a)
            name = name or ""
            if name:find("LionHead_.*Battle_Idle") then g.idle = mt end
            -- 被 Boss 打到，替身自己摆一下"被击飞"，之后站桩的姿势就没了 → 补上
            if name == "" and g.name == "" and valid(g.idle) and tn - (g.idleAt or -1e9) > 0.5 then g.idleAt = tn; G.playOn(a, g.idle) end
            g.name = name
        end
    end
end
local function standsOn(cm)      -- 脚下是不是别的角色（有胶囊体的）
    local ok, w = pcall(function()
        local c = cm.CurrentFloor.HitResult.Component
        c = c and c.Get and c:Get() or c
        local w = valid(c) and c:GetOwner()
        return valid(w) and valid(w.CapsuleComponent) and w or nil
    end)
    return ok and w or nil
end
-- 他摔下桩躺着时偶尔身子吊在半空，躺多久就多久砍不到（12-27 双开）：跳桩被动把两只脚的 IK 目标点钉在桩顶，收得不干净就一直留着 →
-- 一离开桩就清掉（每台各清各的）。人还停在高处的，房主放回地面
local function offPole(s, tn)
    local a = s.d.a
    if not s.d.rec.perch or not valid(a) then return end
    if tagged(a, s.d.rec.perch) then s.up, s.offAt, s.offN, s.offDown = true, nil, 0, nil; return end
    if not s.up then return end
    s.offAt = s.offAt or tn
    local dt = tn - s.offAt
    if s.offN < 3 and dt >= M.OFF_AT[s.offN + 1] then
        s.offN = s.offN + 1
        local before = a.Mesh:GetSocketLocation(FName("pelvis")).Z - a:K2_GetActorLocation().Z
        for _, e in pairs(a:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.ActorComponent"))) do
            local okG, c = pcall(function() return e:get() end)
            c = okG and c or e
            if valid(c) and c:GetFName():ToString() == "IKRig" then c:ClearAllGoals() end
        end
        if before > 100 then out("登楼（怪）：%s 下了桩身子还吊着（骨盆比人高 %.0f 厘米），清掉脚的目标点", tostring(s.d.rec.name), before) end
    end
    if dt > 14 then s.up = nil; return end
    if not o.isHost() or tn - (s.offLook or -1e9) < 0.3 then return end
    s.offLook = tn
    local l, cm = a:K2_GetActorLocation(), a.CharacterMovement
    local on = standsOn(cm)
    if on then      -- 正好落在玩家 / 小狮子头上：往旁边挪开，让他自己掉下去
        local q = on:K2_GetActorLocation()
        local dx, dy = l.X - q.X, l.Y - q.Y
        if dx * dx + dy * dy < 1 then dx, dy = A.x - l.X, A.y - l.Y end
        local r = math.max(1, math.sqrt(dx * dx + dy * dy))
        out("登楼（怪）：%s 摔在 %s 头上，挪开", tostring(s.d.rec.name), tostring(full(on)):match("([%w_]+)$") or "?")
        a:K2_SetActorLocation({ X = q.X + dx / r * 220, Y = q.Y + dy / r * 220, Z = l.Z }, false, {}, true)
        cm:SetMovementMode(3, 0)
        return
    end
    if (dt > 2.5 and l.Z - A.z > M.PERCH_Z or dt > 0.8 and cm.MovementMode == 1 and l.Z - A.z > M.STAND_Z) and (s.offDown or 0) < 4 then      -- 1 = 已经"站住"了却这么高：踩着别的东西
        s.offDown = (s.offDown or 0) + 1
        out("登楼（怪）：%s 下了桩人还停在半空（离地 %.0f 厘米，移动模式 %s），放回地面", tostring(s.d.rec.name), l.Z - A.z, tostring(cm.MovementMode))
        a:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = A.z + 240 }, false, {}, true)
        cm:SetMovementMode(3, 0)
    end
end
local function feetStep(tn)
    local s = stage
    if not s or s.off or not s.d.rec.feet or not valid(s.a) then return end
    breakStep(s, tn)
    local okM, eM = pcall(matesStep, s, tn)
    if not okM and not s.lookErr then s.lookErr = true; out("!! 登楼（怪）：替队友喷火出错：%s", tostring(eM)) end
    local okU, eU = pcall(offPole, s, tn)
    if not okU and not s.upErr then s.upErr = true; out("!! 登楼（怪）：下桩收尾出错：%s", tostring(eU)) end
    local ok, err = pcall(o.isHost() and feetSend or feetFollow, s, tn)
    if not ok and not s.footErr then s.footErr = true; out("!! 登楼（怪）：对齐 Boss 的脚出错：%s", tostring(err)) end
end
local function kidsStep(tn)
    local s = stage
    if not s or s.off or not s.d.rec.kids or tn - (s.kidsAt or -1e9) < M.KIDS_SEC then return end
    s.kidsAt, s.kids = tn, s.kids or {}
    gearStep(s, tn)
    headStep(s, tn)
    poleStep(s, tn)
    for f, a in pairs(myKids(s)) do
        local mx = attr(a, "Health_Max") or 0
        if mx > 0 then
            local k = s.kids[f]
            if not k then
                k = { frac = 1 }
                s.kids[f] = k
                local ok, want = pcall(function() return (E().levelKeep(a, M.level, { frac = 1, hp = M.mul * M.tough * M.ease * (s.d.rec.kidsHp or 1) })) end)
                if ok then k.want = want else out("!! 登楼（怪）：随从定等级出错：%s", tostring(want)) end
                s.kidN = (s.kidN or 0) + 1
                if s.kidN <= 3 then out("登楼（怪）：%s 召的随从跟到 %d 级，血 %.0f → %.0f", tostring(s.d.rec.name), M.level, mx, attr(a, "Health_Max") or -1) end
            else
                k.frac = math.max(0.001, math.min(1, (attr(a, "Health") or mx) / mx))
                if k.want then pcall(function() E().levelHold(a, k.want, k.frac) end) end
            end
            if not k.lock and (attr(a, "Health_Min") or 0) > 1 then
                k.lock = true
                local why = "登楼：最后一只随从"
                pcall(function() G.LO.removeGE(a, LOCK, why) end)
                local ok, r = pcall(function() return G.LO.applyGE(a, LOCK, why) end)
                out("%s登楼（怪）：最后一只随从的锁血线改成按它自己的血算（%.0f / %.0f）", ok and r == true and "" or "!! ", attr(a, "Health_Min") or -1, attr(a, "Health_Max") or -1)
            end
        end
    end
end
local function perched(d)      -- 站在桩上：本来就在半空，别当成飞丢了
    if not d.rec.perch or not d.a then return false end
    local ok, r = pcall(function() return d.a.AbilitySystemComponent:HasMatchingGameplayTag({ TagName = FName(d.rec.perch) }) end)
    return ok and r == true
end
local function drop(d)
    barOff(d)
    stageOff(d)
    if d.a and same(d) then pcall(function() E().destroyMob(d.a) end) end
    d.a, d.full, d.leveled, d.h = nil, nil, nil, nil
end
function M.clear(why, keepCorpses)
    for _, d in ipairs(M.defs) do drop(d) end
    M.defs, hitQ, bad, judge = {}, {}, {}, {}
    if not keepCorpses then
        for _, c in ipairs(M.corpses) do if valid(c.a) and full(c.a) == c.full then pcall(function() E().destroyMob(c.a) end) end end
        M.corpses = {}
    end
end
function M.forget()      -- 换了世界：旧对象一个都不碰，只扔记录
    M.defs, M.corpses, M.queue, hitQ, bad, judge = {}, {}, {}, {}, {}, {}
    gearOff(stage)
    stage = nil
end
function M.stop()
    if MOBDIV then MOBDIV.src = nil end
    M.clear("结束")
    M.queue, names, nameN, nameIn, M.floor, M.poseOut = {}, {}, 0, {}, 0, nil
    pcall(function() E().releaseClasses() end)
end
-- 一层打完：场地里剩下的召唤物（驯犬客的狗、操偶师的人偶…）和关卡自带的怪一起收掉；玩家自己的分身（类名带 Hun）不碰
-- 场地附近现在有哪些怪（名字）：观众用的是自己的存档，本来就在那的不能收
function around()
    local t = {}
    for _, a in ipairs(o.npcs and o.npcs() or {}) do
        local okC, cn = pcall(function() return a:GetClass():GetFName():ToString() end)
        if okC and type(cn) == "string" and cn:find("^BP_Monster_") and not cn:find("Hun", 1, true) and valid(a) then
            local l, f = loc(a), full(a)
            if l and f and d2(l, A.x, A.y) < 8000 and math.abs(l.Z - A.z) < 5000 then t[f] = a end
        end
    end
    return t
end
function M.natives() local t = {}; for f in pairs(around()) do t[f] = true end; return t end
function M.sweep(why, spare)
    local keep, n = {}, 0
    for _, d in ipairs(M.defs) do if d.full then keep[d.full] = true end end
    for _, c in ipairs(M.corpses) do if c.full then keep[c.full] = true end end
    for f, a in pairs(around()) do
        if not keep[f] and not (spare and spare[f]) and pcall(function() a:K2_DestroyActor() end) then n = n + 1 end
    end
    if n > 0 then out("登楼（怪）：收掉场地里剩的 %d 只召唤物（%s）", n, tostring(why)) end
    return n
end
function M.left() local n = 0; for _, d in ipairs(M.defs) do if d.state ~= "dead" then n = n + 1 end end; return n end
function M.done() return #M.defs > 0 and M.left() == 0 end
function M.deadMask()
    local t = {}
    for i, d in ipairs(M.defs) do t[i] = d.state == "dead" and "1" or "0" end
    return table.concat(t)
end

-- 提前读蓝图（休息层）：每 PRELOAD_GAP 秒一种，读进来的类由里武林引擎留住、整局不回收
function M.preload(recs)
    M.queue = {}
    local seen = {}
    for _, r in ipairs(recs) do if not seen[r.path] then seen[r.path] = true; M.queue[#M.queue + 1] = r end end
    M.preN, M.preMs = #M.queue, 0
end
function M.preloading() return #M.queue end
local function preStep(tn)
    if #M.queue == 0 or tn - lastPre < M.PRELOAD_GAP then return end
    lastPre = tn
    local rec = table.remove(M.queue, 1)
    local path = rec.path
    local e, t0 = E(), os.clock()
    if e and e.loadMobClass then
        local ok, err = pcall(e.loadMobClass, path)
        if not ok then out("!! 登楼（怪）：%s 读不进来：%s", path, tostring(err)) end
    end
    local ms = (os.clock() - t0) * 1000
    M.preMs = (M.preMs or 0) + ms
    if ms >= 500 and o.onLoad then pcall(o.onLoad, rec, ms) end      -- 特别慢的记下来，以后开局一起读（TW.slowRecs）
    if #M.queue == 0 then out("登楼（怪）：提前读了 %d 种，共 %.0f 毫秒", M.preN or 0, M.preMs) end
end

-- ---------------------------------------------------------------- 生成
local function spot(x, y, boss)      -- 从想要的点一圈圈往外找：离人远一点、离别的怪远一点、不出场地
    local taken, room = {}, boss and M.ROOM_BOSS or M.ROOM
    for _, b in ipairs(bad) do taken[#taken + 1] = b end
    for _, d in ipairs(M.defs) do local l = d.a and loc(d.a); if l then taken[#taken + 1] = { l.X, l.Y } end end
    local men = {}
    for _, t in ipairs(o.targets()) do men[#men + 1] = loc(t.a) end
    local function free(px, py)
        if (px - A.x) ^ 2 + (py - A.y) ^ 2 > (A.r - 300) ^ 2 then return false end
        for _, l in ipairs(men) do if d2(l, px, py) < M.FROM_PLAYER then return false end end
        for _, t in ipairs(taken) do if (t[1] - px) ^ 2 + (t[2] - py) ^ 2 < room ^ 2 then return false end end
        return true
    end
    if free(x, y) then return x, y end
    for ring = 1, 10 do
        for k = 0, 11 do
            local a = math.rad(k * 30 + ring * 15)
            local px, py = x + math.cos(a) * ring * 400, y + math.sin(a) * ring * 400
            if free(px, py) then return px, py end
        end
    end
    return x, y
end
local function place(d, pos, yaw, replica)
    local e = E()
    if not e then return false end
    local a, info, ms = e.spawnMob(d.rec.path, pos, yaw)
    if not a then
        d.tries = d.tries + 1
        d.retryAt = now() + 0.5 * d.tries
        out("!! 登楼（怪）：#%d %s 没生成（第 %d 次）：%s", d.id, tostring(d.rec.name), d.tries, tostring(info))
        return false
    end
    pcall(e.mobPrep, a, replica)
    pcall(e.setFaction, a, "Faction.Enemy")
    if (d.kind == "boss" or d.kind == "comp") and G.LO and G.LO.bossMarks then      -- 12-27 大招落点标记放场地正中，不然朝世界原点飞、挡在角落
        local note = G.LO.bossMarks(d.rec.path, { X = A.x, Y = A.y, Z = A.z })
        if note then out("登楼（怪）：%s %s", tostring(d.rec.name), note) end
    end
    d.a, d.full, d.at, d.role = a, full(a), now(), replica and "rep" or "own"
    stageOn(d)
    if o.onPlaced then o.onPlaced(d) end
    d.h, d.leveled, d.grounded, d.fought, d.want, d.hp, d.sample, d.wire = { actor = a }, nil, nil, nil, nil, nil, nil, nil
    d.mount, d.rideEnd, d.rideOk, d.stSeen, d.mgAt = nil, nil, nil, nil, nil
    d.homed, d.home, d.strayAt, d.strayFrac, d.bar, d.barW, d.barEx = nil, nil, nil, nil, nil, nil, nil
    if (tonumber(ms) or 0) > 100 then out("登楼（怪）：%s 现读蓝图 %.0f 毫秒（没提前读到）", tostring(d.rec.name), ms) end
    return true
end
local function cleared(d)      -- 它前面那批（一阶段连随从）都倒下了
    for i = 1, d.after do if M.defs[i].state ~= "dead" then return false end end
    for i = d.after + 1, d.id - 1 do local x = M.defs[i]; if not x.after and x.state ~= "dead" then return false end end
    return true
end
local function spawnStep(tn)      -- 房主：按顺序补，场上不超过 alive 只
    if tn - lastSpawn < M.SPAWN_GAP then return end
    local live = 0
    for _, d in ipairs(M.defs) do if d.state == "live" then live = live + 1 end end
    local fullUp = live >= M.alive      -- 满了也放二阶段的 Boss 上来：不然双人配的小怪占着位子，玉琮三只只出两只
    for _, d in ipairs(M.defs) do
        if (not fullUp or d.after and d.kind == "boss") and d.state == "wait" and tn >= (d.retryAt or -1e9) and (not d.after or M.defs[d.after].state == "dead") and (not d.also or M.defs[d.also].state == "dead") and (not d.clear or cleared(d)) then
            lastSpawn = tn
            local boss = d.kind == "boss" or d.kind == "comp"
            local x, y
            if d.px then x, y = d.px, d.py                              -- 换房主接着刷：原来的位置
            elseif d.after and M.defs[d.after].px then x, y = M.defs[d.after].px, M.defs[d.after].py      -- 二阶段出在一阶段倒下的地方
            else
                local ang = math.rad((d.id * 137) % 360)
                x, y = A.x + math.cos(ang) * (boss and 0 or 1300), A.y + math.sin(ang) * (boss and 0 or 1300)
            end
            local z = A.z
            if o.spot then x, y, z = o.spot(d, boss, d.tries) else x, y = spot(x, y, boss) end
            local t = o.targets()[1]
            local l = t and loc(t.a)
            if place(d, { x = x, y = y, z = z + 200 }, l and math.deg(math.atan(l.Y - y, l.X - x)) or 0, false) then
                d.state, d.sx, d.sy = "live", x, y
            elseif d.tries >= M.TRIES then
                d.state = "dead"      -- 刷不出来就算它没了，别把人卡在这一层
                out("!! 登楼（怪）：#%d %s 试了 %d 次刷不出来，跳过", d.id, tostring(d.rec.name), d.tries)
                if o.onDie then o.onDie(d) end
                if o.onSpawnFail then o.onSpawnFail(d) end
            end
            return
        end
    end
end

-- 等级、血量：写法和补写在共用的怪物引擎里（E.levelKeep / E.levelHold，里武林挑战的 Boss 同一份）；这里只定登楼自己的倍数
local function setLevel(d)
    local e = E()
    if (attr(d.a, "Health_Max") or 0) <= 0 then return false end
    if (attr(d.a, "Health_Min") or 0) <= 0 then pcall(e.mobPrep, d.a, d.role == "rep") end
    setAttr(d.a, "Level", M.level)
    d.want = e.levelKeep(d.a, M.level, {
        frac = d.frac,
        hp = M.mul * M.tough * M.ease * ((d.kind == "boss" or d.kind == "comp") and (d.part or M.bossMul) or d.part or 1),
        lv1Of = function(k, v)
            if k == "Health_Max" and d.kind == "mob" and o.mobHp then v = o.mobHp(M.floor, v) end      -- 小怪血量往中间拉
            return o.bossLv1 and o.bossLv1(d.rec.id, k, v) or v
        end,
    })
    d.maxHp = d.want.Health_Max or attr(d.a, "Health_Max") or 1
    d.hp = d.maxHp * d.frac
    if d.role == "own" then      -- 后两个是从怪身上读回来的真实值
        out("登楼（怪）：%s Lv%d，血 %.0f，攻 %.0f（读回 %.0f / %.0f）", tostring(d.rec.name), M.level, d.maxHp, attr(d.a, "Attack") or -1, attr(d.a, "Health") or -1, attr(d.a, "Health_Max") or -1)
    end
    return true
end
local function holdStats(d)      -- 被游戏改回去了就补写
    local k, cur, v = E().levelHold(d.a, d.want, d.frac)
    if k and not d.lost then d.lost = true; out("!! 登楼（怪）：%s 的 %s 被改回 %.0f（要 %.0f），补写", tostring(d.rec.name), k, cur, v) end
end

-- ---------------------------------------------------------------- 伤害 / 死亡
local function die(d, who)      -- 本机这只走死亡动作
    barOff(d)
    stageOff(d)
    if d.a and same(d) then
        local l = loc(d.a)
        if l then d.px, d.py = l.X, l.Y end
        local okC, ok, why = pcall(function() return E().mobDie(d.a) end)
        if okC and ok then M.corpses[#M.corpses + 1] = { a = d.a, full = d.full, at = now() }
        else
            out("!! 登楼（怪）：%s 走不了游戏的死亡（%s），直接拆掉", tostring(d.rec.name), tostring(okC and why or ok))
            pcall(function() E().destroyMob(d.a) end)
        end
    end
    d.a, d.full, d.h, d.state, d.frac = nil, nil, nil, "dead", 0
    if o.onDie then o.onDie(d) end
end
local function kill(d, who)      -- 房主判死
    if d.state == "dead" then return end
    d.killer = who
    die(d, who)
    out("登楼（怪）：打死 %s（%s 号），还剩 %d 只", tostring(d.rec.name), tostring(who or "?"), M.left())
    o.send("D", string.format("%d,%d,%d", M.floor, d.id, who or 0))
    if o.onKill then o.onKill(d, who) end
end
function M.applyHit(d, frac, lethal, who)      -- 房主：扣共享血量
    if not d or d.state ~= "live" or frac <= 0 and not lethal then return end
    d.frac = math.max(0, d.frac - frac)
    d.hitBy, d.progAt = who, now()
    if lethal or d.frac <= 0.0005 or (d.rec.done_hp and d.frac <= d.rec.done_hp) then return kill(d, who) end
end
function M.lookHits(d)      -- 客机：我砍中几刀、扣了几成杀气，攒着和扣血一起报
    if not E().lookHits then return end
    d.look = d.look or {}
    local n, sc, sh = E().lookHits(d.a, d.look, o.pidOf, o.myPid())
    local q = hitQ[d.id]
    if n > 0 or q then
        q = q or { f = 0 }
        q.n, q.sc, q.sh = (q.n or 0) + n, (q.sc or 0) + sc, (q.sh or 0) + (sh or 0)
        hitQ[d.id] = q
    end
end
local function hpCheck(d, host)
    local hp = attr(d.a, "Health")
    if not hp or not d.maxHp then return end
    local floor = (attr(d.a, "Health_Min") or 0) + 0.5
    if not host then M.lookHits(d) end
    if d.hp and hp < d.hp - 0.01 then
        local okH, owner, src, bd = pcall(G.hitOwnerOf, d.a)
        if not okH then owner, src, bd = nil, nil, nil end
        local who = owner and o.pidOf(owner) or nil
        local tn, me = now(), o.myPid()
        if who == me then d.myAt = tn end
        -- 认不出出手者（持续伤害、召唤物）：一个人时都算我的；两个人时我刚打过它才算我的
        local mine = who == me or (who == nil and (not o.others() or (d.myAt ~= nil and tn - d.myAt <= M.MINE_SEC)))
        if mine then
            local lost = d.hp - math.max(0, hp)
            local k = o.dmgMul and o.dmgMul(bd, src) or 1
            local frac = lost * k / d.maxHp
            if k > 1 and o.onBonus then o.onBonus(bd, src, lost * (k - 1)) end
            local lethal = hp <= floor
            if host then M.applyHit(d, frac, lethal, me)
            else
                local q = hitQ[d.id] or { f = 0 }
                q.f, q.lethal = q.f + frac, q.lethal or lethal
                if E().lookHits then q.n, q.sc = q.n or 0, q.sc or 0 end
                hitQ[d.id] = q
                d.frac = math.max(0.0005, d.frac - frac)      -- 本机先扣，房主的状态包会更正
            end
        end
        if d.state == "dead" or not d.a then return end
    end
    local want = math.max(floor + 0.5, d.frac * d.maxHp)
    -- 停在锁血下限（满血的 1%）上的一定要抬起来：剩的血比下限还少时只差 1 点，落在容差里不补 → 之后谁打都看不出掉血，永远打不死（12-26 第 38 层铁面）
    if hp <= floor or math.abs(hp - want) > math.max(1, d.maxHp * 0.0005) then setAttr(d.a, "Health", want); hp = attr(d.a, "Health") or want end
    d.hp = hp
end

-- ---------------------------------------------------------------- 真怪：盯人、走过来、不出场
local function nearest(l)
    local best, bd
    for _, t in ipairs(o.targets()) do
        local tl = loc(t.a)
        if tl then local d = d2(tl, l.X, l.Y); if not bd or d < bd then best, bd = t, d end end
    end
    return best, bd
end
-- 保险：小怪身上的免伤一直不掉（名单里漏了的）→ 摘掉，别把人卡在这一层
local function isImmune(n) return n:find("IgnoreAllDamage", 1, true) ~= nil or n:find("Invulnerable", 1, true) ~= nil or n:find("UnSelectable", 1, true) ~= nil end
local function immuneStep(d, tn)
    if not G.geFind or d.kind == "boss" or d.kind == "comp" or tn - (d.immSeen or -1e9) < 2.0 then return end
    d.immSeen = tn
    local list = G.geFind(d.a, isImmune) or {}
    if #list == 0 then d.immAt = nil; return end
    d.immAt = d.immAt or tn
    if tn - d.immAt < M.IMMUNE_SEC then return end
    for _, e in ipairs(list) do
        out("!! 登楼（怪）：%s 一直免伤（%s），%s", tostring(d.rec.name), e.n, e.cls and G.geRemoveCls(d.a, e.cls) and "摘掉" or "摘不掉")
    end
    d.immAt = nil
end
-- 骑马的（无面枪骑兵 / 马贼 / 荆野 / 万钧…）：原版脚本 AIScript_Rider 在破防、半血、被处决时落马，马跟着死（DropFromHorseOnBreak / OnHalfHealth）。
-- 记一行什么时候下的马，好分清是原版落马还是被我们弄下来的
local function rideStep(d, tn)
    if d.rideEnd or not G.mountOf then return end
    local m = G.mountOf(d.a)
    if m then
        d.mount = true
        if E().mountGround and tn - d.at < E().MOUNT_GROUND and tn - (d.mgAt or -1e9) >= 0.5 then d.mgAt = tn; pcall(E().mountGround, d.a) end
        if not d.rideOk and tn - d.at >= 3.0 then d.rideOk = true; out("登楼（骑马）：%s 出来 3 秒了，还骑着", tostring(d.rec.name)) end
    elseif d.mount then
        d.rideEnd = true
        out("登楼（骑马）：%s 下马了，出来 %.1f 秒、剩血 %.0f%%、%s", tostring(d.rec.name), tn - d.at, 100 * (attr(d.a, "Health") or 0) / math.max(1, attr(d.a, "Health_Max") or 1),
            d.frac < 0.9999 and "挨过打" or "!! 还没挨打")
    end
end
-- 刷怪点写成场地中心，灭法之法绕着它飞的半径收进场地（为什么见基础包 LO.spawnHome）
local function homeStep(d, tn)
    local f = G.LO and G.LO.spawnHome
    if d.homed or not f then return end
    d.home = d.home or {}
    local note, err = f(d.home, d.a, d.rec.path, { X = A.x, Y = A.y, Z = A.z }, M.HOME_R, tn)
    d.homed = d.home.homed
    if note then out("%s登楼（怪）：%s %s", err and "!! " or "", tostring(d.rec.name), note) end
end
-- 拉回场地：骑着马的连马一起搬，只搬人会从马上掉下来
local function haul(d)
    local a = G.mountOf and G.mountOf(d.a) or d.a
    pcall(function() a:K2_SetActorLocation({ X = A.x, Y = A.y, Z = A.z + 200 }, false, {}, true) end)
end
-- 放回来：只挪位置，飞到一半的那套动作还接着走（隐身、不受阻挡、悬空都还在）→ 先收招停 AI，再恢复显形 / 碰撞 / 下落，重新开 AI
local function reset(d)
    local a = d.a
    if G.mountOf and G.mountOf(a) then return haul(d) end
    pcall(function() if G.aiStop then G.aiStop(a, "PBZ tower reset") end end)
    pcall(function() G.cancelAbilities(a, E().notResident) end)
    pcall(function() if G.cutMontage then G.cutMontage(a) end end)
    haul(d)
    local ok, err = pcall(E().mobWake, a, { x = A.x, y = A.y, z = A.z + 200 }, 0, false)
    if not ok then out("!! 登楼（怪）：%s 放回来时出错：%s", tostring(d.rec.name), tostring(err)) end
    d.focusAt, d.grounded, d.strayAt = nil, nil, nil
end
-- 保险：在场外、半空或者隐着身，连着 STRAY_SEC 秒都没回来、也没人打到它
local function strayStep(d, l, tn)
    if d.kind ~= "boss" and d.kind ~= "comp" then return false end
    local r, up, hid = d2(l, A.x, A.y), l.Z - A.z, false
    if perched(d) then d.strayAt = nil; return false end
    pcall(function() hid = d.a.bHidden == true end)
    local _, far = nearest(l)
    if not (r > M.STRAY_R and (far or 1e9) > M.STRAY_NEAR or up > M.STRAY_UP or hid) or d.strayFrac ~= d.frac then d.strayAt, d.strayFrac = nil, d.frac; return false end
    d.strayAt = d.strayAt or tn
    if tn - d.strayAt < M.STRAY_SEC then return false end
    out("!! 登楼（怪）：%s %.0f 秒没回到场上（离中心 %.0f 米、高 %.0f 米%s），放回场地中间", tostring(d.rec.name), tn - d.strayAt, r / 100, up / 100, hid and "、隐身" or "")
    reset(d)
    return true
end
local function drive(d, tn)
    local e, l = E(), loc(d.a)
    if not l then return end
    homeStep(d, tn)
    if tn - d.at > 2 and (d2(l, A.x, A.y) > M.OUT_R or l.Z < A.z - M.OUT_Z) then
        out("!! 登楼（怪）：%s 出场了（离中心 %.0f 米、高 %.0f 米），拉回中心", tostring(d.rec.name), d2(l, A.x, A.y) / 100, (l.Z - A.z) / 100)
        if d.kind == "boss" or d.kind == "comp" then reset(d) else haul(d) end
        return
    end
    if strayStep(d, l, tn) then return end
    if tn - (d.focusAt or -1e9) < M.FOCUS_SEC then return end
    d.focusAt = tn
    local t, far = nearest(l)
    if not t then return end
    if (d.kind == "mob" or d.kind == "elite") and far > 1500 and tn - math.max(d.at, d.progAt or 0) > M.STALL_SEC then      -- 一分钟没人打到它又离得远：可能卡在哪了，拉回中间
        d.progAt = tn
        out("登楼（怪）：%s 一分钟没挨打、离人 %.0f 米，挪到场地中间", tostring(d.rec.name), far / 100)
        haul(d)
    end
    local ok, done, why = pcall(e.mobAggro, d.h, t.a)
    if not (ok and done) and not d.focusErr then d.focusErr = true; out("!! 登楼（怪）：%s 定不上目标：%s", tostring(d.rec.name), tostring(ok and why or done)) end
    if d.fought or tn - (d.chaseAt or -1e9) < M.CHASE_SEC then return end
    d.chaseAt = tn
    if select(2, pcall(e.mobCombatState, d.a)) == "combat" then d.fought = true
    elseif far > M.CHASE_FAR and not d.mount then pcall(e.mobPatrol, d.a, loc(t.a)) end      -- 原版要二十来米内才进战斗：远的先让它走过来
end

-- ---------------------------------------------------------------- 同步
local function nameIdx(path)
    if not path or path == "" then return 0 end
    if not names[path] then nameN = nameN + 1; names[path] = nameN; o.send("N", nameN .. "," .. path) end
    return names[path]
end
local function sendState(tn)
    if tn - lastSt < M.ST_SEC or not (o.others() or o.watched and o.watched()) then return end
    lastSt = tn
    local list = {}
    for _, d in ipairs(M.defs) do
        if d.state == "live" and d.a and d.leveled then
            local fast = d.poseAt and tn - d.poseAt < 0.3
            local ok, s = true, fast and d.sample or nil
            if not s then ok, s = pcall(E().mobSample, d.a, d.sample, o.pidOf, false) end
            if ok and s then
                d.sample = s
                local w = d.wire
                if not w or tn - d.wireAt >= M.KEEP_SEC or math.abs(d.frac - w.frac) > 0.0005      -- 有位置包时这条只管血量和每秒一次的保底
                    or not (fast and M.poseAll()) and (s.actSeq ~= w.actSeq or s.target ~= w.target or (s.x - w.x) ^ 2 + (s.y - w.y) ^ 2 + (s.z - w.z) ^ 2 >= 100 or math.abs(s.yaw - w.yaw) >= 3) then
                    list[#list + 1] = string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d", d.id, r0(s.x), r0(s.y), r0(s.z), r0(s.yaw), s.actSeq,
                        nameIdx(s.act), nameIdx(s.abil), s.target or 0, r0(d.frac * 10000))
                    d.wire, d.wireAt = { x = s.x, y = s.y, z = s.z, yaw = s.yaw, actSeq = s.actSeq, target = s.target, frac = d.frac }, tn
                end
            end
        end
    end
    for i = 1, #list, M.PER_PACKET do      -- 末尾带序号：可靠通道会把一字不差的包当重复丢掉
        serial = serial + 1
        o.send("M", M.floor .. ";" .. table.concat(list, ";", i, math.min(#list, i + M.PER_PACKET - 1)) .. ";" .. serial)
    end
end
-- 12-25 位置包（引擎 E.poseItem / poseRead）：约 15 次/秒，经状态包发，丢了下一包补
local peers, poseBoxes, poseSerial, lastPose = {}, {}, 0, -1e9
function M.posePeer(pid) peers[pid] = now() end
function M.poseAll()
    for _, pid in ipairs(o.members and o.members() or {}) do if now() - (peers[pid] or -1e9) > 10 then return false end end
    return true
end
function M.poseStep()
    local e, tn = E(), now()
    if tn - lastPose < e.POSE.SEC - 0.004 then return end
    if o.isSendFrame and not M.poseYield and o.isSendFrame() then M.poseYield = true; return end
    M.poseYield, lastPose = nil, tn
    local list, bars = {}, {}
    if o.others() or o.watched and o.watched() then
        for _, d in ipairs(M.defs) do
            if #list >= e.POSE.MAX then break end
            if d.state == "live" and d.a and d.leveled and d.role == "own" and valid(d.a) then
                local s = e.mobSample(d.a, d.sample, o.pidOf, false)
                if s then
                    d.sample, d.poseAt, d.poseW = s, tn, d.poseW or {}
                    if e.barItem then
                        d.barW = d.barW or {}
                        local it = e.barItem(d.barW, d.id, d.a, tn)
                        if it then bars[#bars + 1] = it end
                    end
                    if e.poseChanged(d.poseW, s, tn) then list[#list + 1] = e.poseItem(d.id, s, nameIdx(s.act), nameIdx(s.abil), s.hx and nameIdx(s.hact) or 0) end
                end
            end
        end
    end
    for _, it in ipairs(bars) do list[#list + 1] = it end
    if #list == 0 then M.poseOut = nil; return end
    poseSerial = poseSerial + 1
    M.poseOut = poseSerial .. "," .. o.poseKey() .. ";" .. table.concat(list, ";")
end
function M.poseWire() return o.isHost() and #M.defs > 0 and M.poseOut or nil end
-- 动作 / 技能的编号换成名字。act 空着 = 名字还没到，先不放（技能名没到最多等 E.NAME_WAIT 秒）
local function named(d, s, act, abil)
    s.ids = { act, abil }
    s.act = act == 0 and "" or nameIn[act]
    s.abil = abil > 0 and nameIn[abil] or nil
    if abil > 0 and not s.abil and E() and E().nameWait and E().nameWait(d, s.actSeq, now()) then s.act = nil end
end
function M.poseRecv(data, from)
    if o.isHost() or not E() or not E().poseRead then return end
    from = from or 0      -- 序号按发的人分开记：换了房主，新房主从 1 数起
    poseBoxes[from] = poseBoxes[from] or {}
    local got = E().poseRead(data, o.poseKey(), poseBoxes[from]) or {}
    for id, b in pairs(got.bars or {}) do
        local d = M.defs[id]
        if d and d.state == "live" and d.poseFloor == M.floor then
            d.barEx = b
            if d.a and d.role == "rep" and d.leveled and valid(d.a) then M.lookHits(d); E().shachiTo(d.a, b.shachi); E().shieldTo(d.a, b.shield); if d.look then d.look.sc, d.look.sh = attr(d.a, "Shachi"), attr(d.a, "Shield") end end
        end
    end
    for _, s in ipairs(got) do
        local d = M.defs[s.id]
        if d and d.state == "live" and d.st and d.poseFloor == M.floor then      -- 这一层的先由可靠通道报过一次，免得上一层的晚包认错怪
            named(d, s, s.act, s.abil)
            s.hpath = s.hact and (s.hact == 0 and "" or nameIn[s.hact])
            d.st, d.stAt, d.poseGot = s, now(), now()
            if d.a and d.h and d.h.follow then d.stSeen = s; E().followTo(d.h, s) end
        end
    end
end
local function poseLoop()
    local e = E()
    if M.posing or not (e and e.poseItem and o.poseKey) then return end
    local L = o.LOOP or rawget(_G, "LOOP")
    if not L then M.posing = true; M.poseStep(); M.posing = nil; return end
    M.posing = true
    if not L.start("tower.pose", function()
        if #M.defs > 0 and o.isHost() and E() then return true end
        M.posing, M.poseOut = nil, nil
        return false
    end, M.poseStep, { travel = "skip", err = function(x) if not M.poseErr then M.poseErr = true; out("!! 登楼（怪）：位置包出错：%s", tostring(x)) end end }) then M.posing = nil end
end
function M.onState(data)      -- 队友收房主的怪
    local f = tonumber(data:match("^(%d+);"))
    if f ~= M.floor or o.isHost() then return end
    for item in data:gmatch("[^;]+") do
        local v = {}
        for x in item:gmatch("%-?%d+") do v[#v + 1] = tonumber(x) end
        local d = #v == 10 and M.defs[v[1]] or nil
        if d and d.state ~= "dead" then
            d.poseFloor = M.floor
            if now() - (d.poseGot or -1e9) >= 1.0 then d.st = { x = v[2], y = v[3], z = v[4], yaw = v[5], actSeq = v[6], target = v[9] }; named(d, d.st, v[7], v[8]) end      -- 位置包正在来：这条只要血量
            d.state, d.stAt = "live", now()
            local fr = v[10] / 10000
            if not hitQ[d.id] and now() - (d.sentAt or -1e9) > 0.4 or fr < d.frac then d.frac = fr end      -- 我刚报出去的那几下房主还没算进来，先不听高的
        end
    end
end
function M.renames() names = {} end      -- 有人刚回来：动作名重新报一遍（编号接着往下排），他没收过
function M.onName(data)
    local i, p = data:match("^(%d+),(/[%w_/%.%-]+)$")
    if not i or #p > 180 then return end
    nameIn[tonumber(i)] = p
    for _, d in ipairs(M.defs) do local s = d.st; if s and s.ids and s.act == nil then named(d, s, s.ids[1], s.ids[2]) end end
end
-- 队友报来的伤害等一小会再算：看他的替身那一下是不是被怪挡住了（挡住 / 打在盾上 = 不扣血，和房主自己打一样）
local function judgeStep(tn)
    while judge[1] and tn - judge[1].at >= E().JUDGE_WAIT do
        local q = table.remove(judge, 1)
        local d = q.d
        if d.state == "live" and d.a == q.a then
            d.used = d.used or {}
            local ok, blocked, missed = pcall(E().judgeHits, d.a, q.from, q.n, q.clock, o.pidOf, d.used)
            if ok and blocked > 0 then d.blockN = (d.blockN or 0) + 1; if d.blockN == 1 then out("登楼（怪）：%s 挡住了 %s 号的攻击", tostring(d.rec.name), tostring(q.from)) end end
            if ok and missed > 0 and q.sc > 0 then d.scOwed = (d.scOwed or 0) + q.sc * missed; E().shachiCut(d.a, q.sc * missed) end
            local st = stage
            if st and st.d == d and not st.off and st.heads and st.heads[q.from] and (attr(d.a, "Shachi") or 99) <= 2 then breakBoss(st, q.from) end
            if ok and (q.sh or 0) > 0 then E().shieldCut(d.a, q.sh, missed) end
            if not ok then blocked = 0 end
            if blocked < 1 then M.applyHit(d, q.f * (1 - blocked), q.le, q.from) end
        end
    end
end
function M.onHit(from, data)
    if not o.isHost() then return end
    local f, rest = data:match("^(%d+);(.*)$")
    if tonumber(f) ~= M.floor then return end
    for item in rest:gmatch("[^;]+") do
        local id, pm, le = item:match("^(%d+),(%d+),(%d+)$")
        id = tonumber(id)
        local ext = E() and E().HIT_EXT or math.huge
        local d = id and M.defs[id > ext and id - ext or id]
        local x = d and d.ext and d.ext[from]      -- 这一条前面的附加条目 { 几刀, 几成杀气 }；旧版没有 = 当一刀判
        if d and id > ext then d.ext = d.ext or {}; d.ext[from] = { tonumber(le), E().extRead(pm) }
        elseif d and d.a and E().judgeHits and not (x and x[1] == 0) then
            d.ext = nil
            judge[#judge + 1] = { d = d, a = d.a, f = math.min(6000, tonumber(pm)) / 10000, le = le == "1", from = from, at = now(), clock = os.clock(), n = x and x[1] or 1, sc = x and x[2] or 0, sh = x and x[3] or 0 }
        elseif d then d.ext = nil; M.applyHit(d, math.min(6000, tonumber(pm)) / 10000, le == "1", from) end
    end
end
function M.onDead(floor, id, who)
    if floor ~= M.floor or o.isHost() then return end
    local d = M.defs[id]
    if d and d.state ~= "dead" then d.killer = who; die(d, who) end
end
function M.onMask(floor, mask)      -- 房主每秒发的生死表：补丢掉的死讯
    if floor ~= M.floor or o.isHost() then return end
    for i, d in ipairs(M.defs) do if mask:sub(i, i) == "1" and d.state ~= "dead" then die(d) end end
end
local function sendHits(tn)
    local t = {}
    for id, q in pairs(hitQ) do
        if q.n then t[#t + 1] = string.format("%d,%d,%d", id + E().HIT_EXT, E().extPack(q.sc, q.sh), q.n) end
        t[#t + 1] = string.format("%d,%d,%d", id, math.min(6000, r0(q.f * 10000)), q.lethal and 1 or 0)
        if M.defs[id] then M.defs[id].sentAt = tn end
    end
    hitQ = {}
    if #t > 0 then serial = serial + 1; o.send("X", M.floor .. ";" .. table.concat(t, ";") .. ";" .. serial) end
end
local function replicaStep(d, tn)
    local s = d.st
    if not s then return end
    if not d.a then
        if tn >= (d.retryAt or -1e9) and tn - lastSpawn >= 0.2 and d.tries < M.TRIES * 2 then
            lastSpawn = tn
            place(d, { x = s.x, y = s.y, z = s.z + 20 }, s.yaw, true)
        end
        return
    end
    local cur = { x = s.x, y = s.y, z = s.z }
    d.pos = cur
    if E().followTo then      -- 每帧匀速跟（以前每 0.1 秒摆一次，和出招自带的位移打架 = 一直抖）
        d.h.follow = true
        if d.stSeen ~= s then d.stSeen = s; E().followTo(d.h, s) end
    end
    local ok, r, why = pcall(E().mobApply, d.a, { x = cur.x, y = cur.y, z = cur.z, yaw = s.yaw, actSeq = s.actSeq, act = s.act, abil = s.abil, age = s.age }, d.h,
        s.target and s.target > 0 and o.actorOf(s.target) or nil)
    if not (ok and r) and not d.applyErr then d.applyErr = true; out("!! 登楼（怪）：%s 的替身摆不上：%s", tostring(d.rec.name), tostring(ok and why or r)) end
end
-- 我接任房主：替身换成真怪，位置和血量照旧
function M.promote()
    local n = 0
    for _, d in ipairs(M.defs) do
        if d.state ~= "dead" then
            if d.st then d.px, d.py = d.st.x, d.st.y end
            drop(d)
            d.state, d.tries, d.retryAt, n = "wait", 0, nil, n + 1
        end
    end
    names, nameN, hitQ = {}, 0, {}
    out("登楼（怪）：接任房主，%d 只重新刷成真怪", n)
end

-- 队友那台：替身每帧跟着走
local followErr
local function followAll()
    local e = E()
    for _, d in ipairs(M.defs) do
        if d.a and d.role == "rep" and d.state == "live" and d.h.follow then
            local s = d.st
            if s and s.vx and s.actSeq ~= d.h.appliedSeq and e.mobAct then      -- 新招下一帧就放
                local t = s.target > 0 and o.actorOf(s.target) or nil
                if t then pcall(e.mobFocus, d.a, t) end
                pcall(e.mobAct, d.a, s, d.h)
            end
            d.h.perch = d.rec.perch and s and s.z - A.z > M.PERCH_Z or nil
            local ok, err = pcall(e.followStep, d.a, d.h)
            if not ok and not followErr then followErr = true; out("!! 登楼（怪）：替身每帧跟随出错：%s", tostring(err)) end
        end
    end
end
local function followLoop()
    if M.following or not E().followStep then return end
    local L = o.LOOP or rawget(_G, "LOOP")
    if not L then return followAll() end
    M.following = true
    local ok = L.start("tower.rep", function()
        if #M.defs > 0 and not o.isHost() and E() then return true end
        M.following = false
        return false
    end, followAll, { travel = "skip" })
    if not ok then M.following = false; followAll() end
end
-- ---------------------------------------------------------------- 每拍（约 0.1 秒）
function M.step(tn)
    preStep(tn)
    stageStep(tn)
    kidsStep(tn)
    feetStep(tn)
    for i = #M.corpses, 1, -1 do
        local c = M.corpses[i]
        if tn - c.at >= M.CORPSE_SEC then
            if valid(c.a) and full(c.a) == c.full then pcall(function() E().destroyMob(c.a) end) end
            table.remove(M.corpses, i)
        end
    end
    if #M.defs == 0 or not E() then return end
    local host = o.isHost()
    if host then judgeStep(tn); spawnStep(tn) end
    local rep = not host and tn - lastRep >= M.REP_SEC
    if rep then lastRep = tn end
    for _, d in ipairs(M.defs) do
        if d.state == "live" then
            if d.a and not same(d) then      -- 自己没了（不是打死的）：房主重刷，队友等下一包重摆
                out("!! 登楼（怪）：%s 不见了（不是打死的），重刷", tostring(d.rec.name))
                d.a, d.full, d.leveled = nil, nil, nil
                d.tries = d.tries + 1
                if host then d.state = d.tries < M.TRIES and "wait" or "dead"; d.retryAt = tn + 0.5 end
            end
            if d.a then
                local age = tn - d.at
                if not d.leveled then
                    if age >= M.READY_MAX and (attr(d.a, "Health_Max") or 0) <= 0 then      -- 空壳：拆掉换个点
                        bad[#bad + 1] = { d.sx or 0, d.sy or 0 }
                        drop(d)
                        d.tries = d.tries + 1
                        out("!! 登楼（怪）：%s 是空壳，换点重刷（第 %d 次）", tostring(d.rec.name), d.tries)
                        if host then d.state = d.tries < M.TRIES and "wait" or "dead"; d.px = nil end
                    elseif age >= M.LEVEL_AT then d.leveled = setLevel(d) end
                else
                    holdStats(d)
                    hpCheck(d, host)
                    if d.a then immuneStep(d, tn); barStep(d, tn) end
                end
            end
            if d.a and d.state == "live" and d.role == "own" then
                if not d.grounded and tn - d.at >= M.GROUND_AT then d.grounded = true; pcall(E().mobGround, d.a) end
                rideStep(d, tn)
                if d.leveled then drive(d, tn) end
            end
        end
        if rep and d.state == "live" then replicaStep(d, tn) end
    end
    if host then sendState(tn); poseLoop() else sendHits(tn); followLoop() end
end
return M
end
