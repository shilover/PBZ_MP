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
    STRAY_R = 3400.0, STRAY_UP = 500.0, STRAY_SEC = 20.0, STRAY_NEAR = 1500.0,  -- 离中心多远 / 离地多高 / 隐身，连着这么久就放回来（空中连招实测滞空 14 秒）；站在地上、人就在这么近 = 在打，不算（入口楼梯那边 36 米也能走）
    CORPSE_SEC = 5.0, MINE_SEC = 8.0, PRELOAD_GAP = 0.3,
    ARENA = { x = 3454.0, y = 287226.0, z = 1999326.0, r = 2400.0 },
    tough = 1,      -- 束缚"伤害"：我们打出的伤害 ×25% = 怪的血 ×4（两台一样）。不改自己的攻击力：分身、跳伤、固定伤害的招不看攻击力，会漏
    ease = 1,       -- 难度（TIER.EASE）：怪的血再乘多少
    defs = {}, floor = 0, mul = 0.5, alive = 5, corpses = {}, queue = {},
}
local A = M.ARENA
local names, nameN, nameIn, hitQ = {}, 0, {}, {}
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
function M.begin(plan, mul, alive)
    M.clear("开新的一层", true)
    M.floor, M.level, M.mul, M.alive = plan.floor, plan.level, mul, alive
    M.bossMul = plan.hp or 1      -- 几只 Boss 一起上时每只再少一点，小怪 / 精英不变
    for i, x in ipairs(plan.list) do
        M.defs[i] = { id = i, rec = x.rec, kind = x.kind, after = x.after, frac = 1, state = "wait", tries = 0 }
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
    local ok, err = pcall(B.step, d.bar, d.a, tn, d.frac, tostring(d.rec.name), o.recName and o.recName(d.rec) or nil)
    if not ok and not barErr then barErr = true; out("!! 登楼（怪）：替身血条出错：%s", tostring(err)) end
end
local function barOff(d)
    local B = rawget(_G, "MOBBAR")
    if B and d.bar then pcall(B.off, d.bar, d.a and same(d) and d.a or nil) end
    d.bar = nil
end
local function drop(d)
    barOff(d)
    if d.a and same(d) then pcall(function() E().destroyMob(d.a) end) end
    d.a, d.full, d.leveled, d.h = nil, nil, nil, nil
end
function M.clear(why, keepCorpses)
    for _, d in ipairs(M.defs) do drop(d) end
    M.defs, hitQ, bad = {}, {}, {}
    if not keepCorpses then
        for _, c in ipairs(M.corpses) do if valid(c.a) and full(c.a) == c.full then pcall(function() E().destroyMob(c.a) end) end end
        M.corpses = {}
    end
end
function M.forget()      -- 换了世界：旧对象一个都不碰，只扔记录
    M.defs, M.corpses, M.queue, hitQ, bad = {}, {}, {}, {}, {}
end
function M.stop()
    M.clear("结束")
    M.queue, names, nameN, nameIn, M.floor, M.poseOut = {}, {}, 0, {}, 0, nil
    pcall(function() E().releaseClasses() end)
end
-- 一层打完：场地里剩下的召唤物（驯犬客的狗、操偶师的人偶…）和关卡自带的怪一起收掉；玩家自己的分身（类名带 Hun）不碰
-- 场地附近现在有哪些怪（名字）：观众用的是自己的存档，本来就在那的不能收
local function around()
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
    d.a, d.full, d.at, d.role = a, full(a), now(), replica and "rep" or "own"
    d.h, d.leveled, d.grounded, d.fought, d.want, d.hp, d.sample, d.wire = { actor = a }, nil, nil, nil, nil, nil, nil, nil
    d.mount, d.rideEnd, d.rideOk, d.stSeen, d.mgAt = nil, nil, nil, nil, nil
    d.homed, d.home, d.strayAt, d.strayFrac, d.bar = nil, nil, nil, nil, nil
    if (tonumber(ms) or 0) > 100 then out("登楼（怪）：%s 现读蓝图 %.0f 毫秒（没提前读到）", tostring(d.rec.name), ms) end
    return true
end
local function spawnStep(tn)      -- 房主：按顺序补，场上不超过 alive 只
    if tn - lastSpawn < M.SPAWN_GAP then return end
    local live = 0
    for _, d in ipairs(M.defs) do if d.state == "live" then live = live + 1 end end
    if live >= M.alive then return end
    for _, d in ipairs(M.defs) do
        if d.state == "wait" and tn >= (d.retryAt or -1e9) and (not d.after or M.defs[d.after].state == "dead") then
            lastSpawn = tn
            local boss = d.kind == "boss" or d.kind == "comp"
            local x, y
            if d.px then x, y = d.px, d.py                              -- 换房主接着刷：原来的位置
            elseif d.after and M.defs[d.after].px then x, y = M.defs[d.after].px, M.defs[d.after].py      -- 二阶段出在一阶段倒下的地方
            else
                local ang = math.rad((d.id * 137) % 360)
                x, y = A.x + math.cos(ang) * (boss and 0 or 1300), A.y + math.sin(ang) * (boss and 0 or 1300)
            end
            x, y = spot(x, y, boss)
            local t = o.targets()[1]
            local l = t and loc(t.a)
            if place(d, { x = x, y = y, z = A.z + 200 }, l and math.deg(math.atan(l.Y - y, l.X - x)) or 0, false) then
                d.state, d.sx, d.sy = "live", x, y
            elseif d.tries >= M.TRIES then
                d.state = "dead"      -- 刷不出来就算它没了，别把人卡在这一层
                out("!! 登楼（怪）：#%d %s 试了 %d 次刷不出来，跳过", d.id, tostring(d.rec.name), d.tries)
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
        hp = M.mul * M.tough * M.ease * ((d.kind == "boss" or d.kind == "comp") and M.bossMul or 1),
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
local function hpCheck(d, host)
    local hp = attr(d.a, "Health")
    if not hp or not d.maxHp then return end
    local floor = (attr(d.a, "Health_Min") or 0) + 0.5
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
        if d.kind ~= "boss" and E().mountGround and tn - d.at < E().MOUNT_GROUND and tn - (d.mgAt or -1e9) >= 0.5 then d.mgAt = tn; pcall(E().mountGround, d.a) end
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
    local list = {}
    if o.others() or o.watched and o.watched() then
        for _, d in ipairs(M.defs) do
            if #list >= e.POSE.MAX then break end
            if d.state == "live" and d.a and d.leveled and d.role == "own" and valid(d.a) then
                local s = e.mobSample(d.a, d.sample, o.pidOf, false)
                if s then
                    d.sample, d.poseAt, d.poseW = s, tn, d.poseW or {}
                    if e.poseChanged(d.poseW, s, tn) then list[#list + 1] = e.poseItem(d.id, s, nameIdx(s.act), nameIdx(s.abil), s.hx and nameIdx(s.hact) or 0) end
                end
            end
        end
    end
    if #list == 0 then M.poseOut = nil; return end
    poseSerial = poseSerial + 1
    M.poseOut = poseSerial .. "," .. o.poseKey() .. ";" .. table.concat(list, ";")
end
function M.poseWire() return o.isHost() and #M.defs > 0 and M.poseOut or nil end
function M.poseRecv(data, from)
    if o.isHost() or not E() or not E().poseRead then return end
    from = from or 0      -- 序号按发的人分开记：换了房主，新房主从 1 数起
    poseBoxes[from] = poseBoxes[from] or {}
    for _, s in ipairs(E().poseRead(data, o.poseKey(), poseBoxes[from]) or {}) do
        local d = M.defs[s.id]
        if d and d.state == "live" and d.st and d.poseFloor == M.floor then      -- 这一层的先由可靠通道报过一次，免得上一层的晚包认错怪
            s.act = s.act == 0 and "" or nameIn[s.act]
            s.abil = s.abil > 0 and nameIn[s.abil] or nil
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
            if now() - (d.poseGot or -1e9) >= 1.0 then d.st = { x = v[2], y = v[3], z = v[4], yaw = v[5], actSeq = v[6], act = v[7] == 0 and "" or nameIn[v[7]], abil = nameIn[v[8]], target = v[9] } end      -- 位置包正在来：这条只要血量
            d.state, d.stAt = "live", now()
            local fr = v[10] / 10000
            if not hitQ[d.id] and now() - (d.sentAt or -1e9) > 0.4 or fr < d.frac then d.frac = fr end      -- 我刚报出去的那几下房主还没算进来，先不听高的
        end
    end
end
function M.renames() names = {} end      -- 有人刚回来：动作名重新报一遍（编号接着往下排），他没收过
function M.onName(data) local i, p = data:match("^(%d+),(/[%w_/%.%-]+)$"); if i and #p <= 180 then nameIn[tonumber(i)] = p end end
function M.onHit(from, data)
    if not o.isHost() then return end
    local f, rest = data:match("^(%d+);(.*)$")
    if tonumber(f) ~= M.floor then return end
    for item in rest:gmatch("[^;]+") do
        local id, pm, le = item:match("^(%d+),(%d+),([01])$")
        if id then M.applyHit(M.defs[tonumber(id)], math.min(6000, tonumber(pm)) / 10000, le == "1", from) end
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
    for i = #M.corpses, 1, -1 do
        local c = M.corpses[i]
        if tn - c.at >= M.CORPSE_SEC then
            if valid(c.a) and full(c.a) == c.full then pcall(function() E().destroyMob(c.a) end) end
            table.remove(M.corpses, i)
        end
    end
    if #M.defs == 0 or not E() then return end
    local host = o.isHost()
    if host then spawnStep(tn) end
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
