-- pbz_chess_stage.lua —— 自走棋碰游戏的都在这：刷棋子、摆位、开关 AI、伤害系数、判倒下、藏自己、镜头、头顶字（docs/AUTOCHESS.md）
-- 场上两队各是一个阵营，靠游戏自己的 AI 互打；模组只写系数、判倒下、拉回出界的、推一把发呆的。
-- 换世界 / 换角色只扔引用（ST.forget），不碰旧世界的东西。
-- ST = require("pbz_chess_stage")({ G, ROY, TT, R, T, out, clock, selfHide, loop })
return function(o)
local G, ROY, TT, R, T, out, clock = o.G, o.ROY, o.TT, o.R, o.T, o.out, o.clock
local ST = {
    CELL = 250.0, GAP = 200.0, YAW = -115.5,          -- 一格多宽、第一行离中线多远、己方面朝哪
    SCATTER = 1500.0, SLOTS = 12, ROOM = 350.0, SPAWN_GAP = 0.5, READY_MAX = 1.5, TRIES = 5,      -- 先在外圈散开刷（太挤会刷成没有属性的空壳），有了属性再进格子
    GROUND_AT = 0.6, WAKE = 3.6,                      -- 叫醒后多久当作开打（实测约 3.4 秒才回到战斗）
    OUT_R = 5000.0, OUT_Z = 700.0,                    -- 掉出地面 / 跑没影了才救回来；打远了不管，镜头跟得上（12-29 用户：拉回来有点怪）
    KEEP_R = 2000.0,                                  -- 瞬移、召唤、救回来的落点最多离中心多远（脚下一定有地）
    WALK_R = 1200.0, WALK_GAP = 1.5,                  -- 离中心超过这么远、又没在出招：自己走回来，最多隔这么久叫一次（用户：瞬移去掉，走回来保留）
    STUCK = 5.0, STUCK_MOVE = 50.0, CHECK = 1.0,
    AGGRO = "stuck",                                  -- 指定目标："none" 从不 / "stuck" 只给发呆的 / "death" 开战和目标倒下时也指定
    PUSH = true,                                      -- 发呆的推一把（走过去）；验证"会不会自己打"时关掉
    FACTION = { a = "Faction.Enemy", b = "Faction.Enemy2" }, NEUTRAL = "Faction.Environment",
    DEALT = { "DealtReductionMultiplier_Physical", "DealtReductionMultiplier_Elemental" },
    TAKEN = { "TakenReductionMultiplier_Physical", "TakenReductionMultiplier_Elemental" },
    CAM = { dist = 2300.0, pitch = 42.0, fov = 60.0, yaw = 0.0,
        near = 1700.0, far = 6000.0, side = 0.80, up = 0.66, soft = 0.7 },      -- 跟拍：最近 / 最远、棋子最多占到画面多宽多高、跟得多慢（秒）
}
-- 场地正中 = 地上那个大圆台的圆心，YAW 顺着红毯：地板左右对称（12-29 用户；从镜头截图反算，圆台半径约 10.2 米）
local A = { level = TT.ARENA.level, x = TT.ARENA.x - 162.0, y = TT.ARENA.y + 367.0, z = TT.ARENA.z }
ST.A = A
local F                 -- 这一场：{ list, queue, at, state = "deploy" / "wait" / "wake" / "fight", tally = { a, b }, fightAt, stat }
local ME                -- 藏自己和镜头：{ p1, addr, cam, hid, faction }

local function engine() return ROY.engineOf() end
local function valid(a) return a ~= nil and G.valid(a) end
local function loc(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local function full(a) local ok, s = pcall(function() return a:GetFullName() end); return ok and s or nil end
local function mine(m) return valid(m.a) and full(m.a) == m.full end      -- 内存可能已经是别的东西了，碰之前都核对
ST.mine = mine
local function d2(l, x, y) return math.sqrt((l.X - x) ^ 2 + (l.Y - y) ^ 2) end

-- ---------------------------------------------------------------- 棋盘 → 世界坐标
function ST.pos(side, cell, shift)      -- shift = 往右挪几格（三列的小棋盘居中用）
    local row, col = R.rowCol(cell)
    local s = (side == "a") ~= (ST.far == true) and 1 or -1      -- ST.far = 这一场我从场地对面看，我的棋子也在那边
    local f = math.rad(ST.YAW)
    local back, right = s * (ST.GAP + (row - 1) * ST.CELL), s * (col + (shift or 0.0) - (R.COLS + 1) / 2) * ST.CELL      -- 对面整个转半圈
    return A.x - math.cos(f) * back - math.sin(f) * right, A.y - math.sin(f) * back + math.cos(f) * right, s == 1 and ST.YAW or ST.YAW + 180.0
end
local function scatter(i)
    local r = math.rad(360.0 * (i - 1) / ST.SLOTS)
    return A.x + math.cos(r) * ST.SCATTER, A.y + math.sin(r) * ST.SCATTER
end
local function freeSlot(from)      -- 外圈上旁边没有棋子的下一个点；都挤就用原来那个
    for k = 0, ST.SLOTS - 1 do
        local i = (from - 1 + k) % ST.SLOTS + 1
        local x, y = scatter(i)
        local ok = true
        for _, m in ipairs(F.list) do
            local l = mine(m) and loc(m.a)
            if l and d2(l, x, y) < ST.ROOM then ok = false; break end
        end
        if ok then return i end
    end
    return from
end

-- ---------------------------------------------------------------- 伤害系数
local function writeAttr(m, attr, mul)
    local base = m.base[attr]
    if base == nil then
        base = tonumber((G.attrOf(m.a, attr)))
        if not base then m.noAttr = attr; return false end
        m.base[attr] = base
    end
    local want = base * mul
    m.want[attr] = want
    local ok, why = G.attrModSet(m.a, attr, want)
    if not ok then ok = G.setAttrCur(m.a, attr, want); m.how = "cur" end
    local now = tonumber((G.attrOf(m.a, attr)))
    if not (ok and now and math.abs(now - want) < 0.01) then
        F.stat.coefBad = F.stat.coefBad + 1
        if F.stat.coefBad <= 6 then out("!! 自走棋：%s 的 %s 写不成 %.3f（现在 %s，%s）", m.u.id, attr, want, tostring(now), tostring(why)) end
        return false
    end
    return true
end
function ST.coef(m, dealt, taken)
    m.dealt, m.taken = dealt, taken
    local ok = true
    for _, k in ipairs(ST.DEALT) do ok = writeAttr(m, k, dealt) and ok end
    for _, k in ipairs(ST.TAKEN) do ok = writeAttr(m, k, taken) and ok end
    return ok
end
-- ---------------------------------------------------------------- 特点引擎（pbz_chess_skill）要的手脚。m.hp = 剩几成，m.life = 实际血量
local K
local function xy(m) local l = loc(m.a); if l then m.x, m.y, m.z = l.X, l.Y, l.Z end return m.x ~= nil end
local function setLife(m, v)
    m.life = math.max(0.0, math.min(m.hpMax, v))
    G.attrModSet(m.a, "Health", m.life)
end
local function moveTo(m, x, y)      -- 出了圆台就收回来
    local d = math.sqrt((x - A.x) ^ 2 + (y - A.y) ^ 2)
    if d > ST.KEEP_R then x, y = A.x + (x - A.x) * ST.KEEP_R / d, A.y + (y - A.y) * ST.KEEP_R / d end
    if (pcall(function() m.a:K2_SetActorLocation({ X = x, Y = y, Z = (m.z or A.z + 100.0) + 15.0 }, false, {}, true) end)) then m.x, m.y = x, y; m.mark = nil end
end
local function tagDrop(m) if m.tag then pcall(G.nameTagRemove, m.tag); m.tag = nil end end
local die
local GA = {}      -- 招式路径 → 类（开局时读好）
local api = { rnd = o.rnd or math.random }
function api.dist(a, b) if not (a.x and b.x) then return 99.0 end return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) / 100.0 end
function api.heal(m, x) if mine(m) and not m.dead and m.life then setLife(m, m.life + m.hpMax * x); m.hp = m.life / m.hpMax end end
function api.hit(m, x, by)
    if not mine(m) or not m.life then return false end
    local v = m.life - m.hpMax * x
    if v <= (m.lo or 0) + 0.5 then m.by = by; die(m); return false end      -- die 里算倒下，这边不用再算
    setLife(m, v)
    K.hp(m, v / m.hpMax, clock())
    return false
end
function api.speed(m, x) if mine(m) then pcall(function() m.a.CustomTimeDilation = x end) end end
local function beside(m, v, r)      -- v 身后一点（背着 m 那边）
    local dx, dy = v.x - m.x, v.y - m.y
    local d = math.max(1.0, math.sqrt(dx * dx + dy * dy))
    return v.x + dx / d * r, v.y + dy / d * r
end
function api.leap(m, v) if mine(m) and mine(v) and m.x and v.x then local x, y = beside(m, v, 150.0); moveTo(m, x, y); pcall(engine().mobAggro, { actor = m.a }, v.a) end end
function api.pull(v, m) if mine(m) and mine(v) and m.x and v.x then local x, y = beside(v, m, -160.0); moveTo(v, x, y) end end
function api.cast(m, path, again)
    local cls = GA[path]
    if not (mine(m) and valid(cls)) then return end
    local asc = G.ascOf(m.a)
    if not valid(asc) then return end
    local function go() local ok, r = pcall(function() return asc:TryActivateAbilityByClass(cls, true) end); return ok and r == true end
    pcall(G.cutMontage, m.a)
    local ok = go()
    if not ok and not m.given then m.given = true; pcall(function() asc:K2_GiveAbility(cls, 1, -1) end); ok = go() end
    local s = ST.casts[m.u.id] or { ok = 0, no = 0 }
    ST.casts[m.u.id] = s
    m.recast = nil
    if ok then s.ok = s.ok + 1
    elseif (again or 0) < 2 then m.recast = { path = path, at = clock() + 0.5, n = (again or 0) + 1 }      -- 正挨打 / 正出招时放不出，半秒后再试
    else s.no = s.no + 1 end
end
function api.summon(m, id, i) F.queue[#F.queue + 1] = { by0 = m, u = { id = id, star = m.u.star }, side = m.side, cell = nil, sub = true, tries = 0, slot = 1, near = { x = (m.x or A.x) + 120.0 * i, y = m.y or A.y } } end
function api.revive(m, x) m.gone = true; F.queue[#F.queue + 1] = { u = m.u, side = m.side, cell = m.cell, tries = 0, slot = 1, near = { x = m.x or A.x, y = m.y or A.y }, hp0 = x } end
function api.gold(side, n) if ST.onGold then ST.onGold(side, n) end end
function api.fired(m, s, why)
    F.stat.fired = (F.stat.fired or 0) + 1
    if why ~= "every" or s.pick then m.saidN = (m.saidN or 0) + 1; m.say, m.sayTill = s, clock() + 1.6 end
end
K = o.skill(R, api)
ST.K, ST.casts = K, {}
local SY      -- 真人对真人看同一场（pbz_chess_sync）；F.rep = 我这台只是照着摆

local function coefStep(m, tn)
    local dead = F.dead[m.side]
    local f = m.job == "ci" and m.k and K.foe(m)
    local d, t = R.coef(m.u, F.tally[m.side], dead, F.fightAt and tn - F.fightAt or 0.0, f ~= nil and f ~= false and f.hp < 0.5)
    if m.k then local d2_, t2 = K.coef(m); d, t = d * d2_, t * t2 end
    d = d * F.boost[m.side]
    if not m.dealt or math.abs(d - m.dealt) > 0.001 or math.abs(t - m.taken) > 0.001 then ST.coef(m, d, t); return end
    if tn - (m.coefAt or 0) < ST.CHECK then return end
    m.coefAt = tn
    for attr, want in pairs(m.want) do      -- 被游戏改回去了就再写
        local now = tonumber((G.attrOf(m.a, attr)))
        if now and math.abs(now - want) > 0.01 then F.stat.rewrote = F.stat.rewrote + 1; writeAttr(m, attr, want / m.base[attr]) end
    end
end

-- ---------------------------------------------------------------- 预先读蓝图（开局黑屏里做，读一只要 0.1–3 秒）
local LOAD
function ST.preload(ids, done)
    LOAD = { list = ids, i = 0, done = done, at = clock(), ms = 0 }
end
function ST.loading() if LOAD then return LOAD.i, #LOAD.list end end
local LATER = {}      -- 别人带的棋子：等空闲时一只一只读
function ST.more(ids) for _, id in ipairs(ids) do if not ST.read[id] then LATER[#LATER + 1] = id end end end
ST.read = {}
local function loadStep()
    if not LOAD then
        if F or #LATER == 0 then return end
        LOAD = { list = { table.remove(LATER) }, i = 0, ms = 0, later = true }
    end
    LOAD.i = LOAD.i + 1
    local id = LOAD.list[LOAD.i]
    if not id then
        local d, n = LOAD.done, LOAD.i - 1
        if not LOAD.later and G.LO and G.LO.geClass then pcall(G.LO.geClass, ST.FADE_FX) end      -- 第一只倒下时别现读
        if not LOAD.later then out("自走棋：%d 种棋子读好了，共 %d ms", n, LOAD.ms) end
        LOAD = nil
        if d then d() end
        return
    end
    if ST.read[id] then return loadStep() end
    ST.read[id] = true
    local t0 = clock()
    local ok, cls = pcall(engine().loadMobClass, R.UNIT[id].path)
    local ms = (clock() - t0) * 1000 // 1 | 0
    LOAD.ms = LOAD.ms + ms
    local ga = R.UNIT[id].sk and R.UNIT[id].sk.ga
    if ga and not GA[ga] then      -- 绝技要放的原版招式
        local okg = pcall(function() LoadAsset(ga:gsub("_C$", "")); GA[ga] = StaticFindObject(ga) end)
        if okg and valid(GA[ga]) then if G.keepObj then pcall(G.keepObj, GA[ga], "chess", ga) end else GA[ga] = nil; out("!! 自走棋：%s 的招式读不到 %s", id, ga) end
    end
    if ok and valid(cls) then if G.keepObj then pcall(G.keepObj, cls, "chess", R.UNIT[id].path) end
    else out("!! 自走棋：%s 读不到：%s", id, tostring(cls)) end
end

-- ---------------------------------------------------------------- 刷棋子
local function spawnOne(q)
    if not q.near then q.slot = freeSlot(q.slot) end
    local E, x, y = engine(), scatter(q.slot)
    if q.near then      -- 打着打着召出来的：在旁边找块空地，太挤游戏不给生成
        local best = -1.0
        for i = q.tries, q.tries + 47 do
            local w, r = i * 0.785, 200.0 + (i // 8 % 6) * 160.0
            local px, py = q.near.x + math.cos(w) * r, q.near.y + math.sin(w) * r
            if (px - A.x) ^ 2 + (py - A.y) ^ 2 <= ST.KEEP_R ^ 2 then
                local d = 1e9
                for _, m in ipairs(F.list) do if m.x and (m.state ~= "dead" or m.a) then d = math.min(d, (m.x - px) ^ 2 + (m.y - py) ^ 2) end end
                if d > best then best, x, y = d, px, py end
                if d >= 380.0 ^ 2 then break end      -- 别人还在走，多留一点
            end
        end
    end
    local a, info, ms = E.spawnMob(R.UNIT[q.u.id].path, { x = x, y = y, z = A.z + 200.0 }, 0.0)
    if (ms or 0) > 100 then out("自走棋：%s 现读蓝图 %d ms", q.u.id, math.floor(ms)) end
    if not a then
        q.tries = q.tries + 1
        out("!! 自走棋：%s 刷不出来（第 %d 次）：%s", q.u.id, q.tries, tostring(info))
        if q.tries < ST.TRIES then q.slot = q.slot % ST.SLOTS + 1; F.queue[#F.queue + 1] = q else F.stat.lost = F.stat.lost + 1 end
        return
    end
    local m = { a = a, full = full(a), u = q.u, side = q.side, cell = q.cell, q = q, at = clock(), state = "new", base = {}, want = {}, hits = 0, sub = q.sub, by0 = q.by0, job = R.UNIT[q.u.id].job, dead = false }
    if q.near then m.x, m.y = x, y end      -- 紧接着召的下一只要躲开它
    F.list[#F.list + 1] = m
    if SY and SY.role() then
        if q.cell and not q.near then m.id = SY.id(q.cell, q.side) elseif q.id then m.id = q.id else m.id = SY.nextId(); SY.sub(m) end
    end
    pcall(E.mobPrep, a, F.rep == true)
    if G.LO and G.LO.animFull then      -- 镜头远，原版会跳帧更新动画，看着一顿一顿
        local okA, s = pcall(G.LO.animFull, a)
        if not ST.fullSaid then ST.fullSaid = true; out("自走棋：%s 动画改成每帧更新（%s）", q.u.id, tostring(s)) end
    end
    if TT.stripLoot then pcall(TT.stripLoot, a) end
    local was, why = E.setFaction(a, ST.FACTION[q.side])
    if not was then out("!! 自走棋：%s 阵营没改成：%s", q.u.id, tostring(why)) end
end
local function place(m)
    if not m.cell or m.q.near then return end      -- 召出来的就站在刷出来的地方
    local x, y, yaw = ST.pos(m.side, m.cell, F.shift)
    pcall(function() m.a:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = A.z + 110.0 }, { Pitch = 0.0, Yaw = yaw, Roll = 0.0 }, false, {}, true) end)
end
local function drop(m) for i, v in ipairs(F.list) do if v == m then table.remove(F.list, i); return end end end
-- 原版自带无敌 / 自己召怪的几只：摘掉那个效果、停掉那个常驻被动（U 表后面的 STRIP）
local function strip(m, tn)
    local v = R.STRIP[m.u.id]
    if not (v and mine(m)) then return end
    local ge = v.ge and G.LO and G.LO.geClass and G.LO.geClass(v.ge)
    local a = ge and G.geRemoveCls and G.geRemoveCls(m.a, ge)
    local ok, b = pcall(function() return v.ga and G.cancelAbilities(m.a, function(n) return tostring(n):find(v.ga, 1, true) ~= nil end) or {} end)
    if v.clear and G.dropAbility then local okd, n = pcall(G.dropAbility, m.a, v.clear); b = okd and n or 0 end      -- 整招拿掉，AI 就放不出来
    if not ST.strips[m.u.id] then ST.strips[m.u.id] = true; out("自走棋：%s 摘掉原版的 %s：效果 %s、被动 %s", m.u.id, v.why, tostring(a), type(b) == "table" and tostring(#b) or tostring(b)) end
end
ST.strips, ST.engine = {}, engine
local function readyStep(m, tn)      -- 有了属性 → 停 AI、进格子、写系数
    local hm = tonumber((G.attrOf(m.a, "Health_Max"))) or 0
    if m.state == "new" then
        if hm > 0 then
            engine().aiOff(m.a)
            m.hpMax = hm
            place(m)
            m.state, m.setAt = "placed", tn
        elseif tn - m.at > ST.READY_MAX then      -- 空壳
            engine().destroyMob(m.a)
            drop(m)
            m.q.tries = m.q.tries + 1
            if m.q.tries < ST.TRIES then m.q.slot = m.q.slot % ST.SLOTS + 1; F.queue[#F.queue + 1] = m.q else F.stat.lost = F.stat.lost + 1 end
            F.stat.shell = F.stat.shell + 1
        end
    elseif m.state == "placed" and tn - m.setAt > ST.GROUND_AT then
        pcall(function() engine().mobGround(m.a) end)
        m.state = "ready"
        m.hp, m.life = 1.0, m.hpMax
        if K.off or not (R.UNIT[m.u.id].sk or {}).first then strip(m) end
        xy(m)
        F.stat.ready = F.stat.ready + 1
        if F.rep then      -- 照着摆的：血和胜负都听对面，这边打不掉血
            m.k = { en = 0 }
            for _, k in ipairs(ST.TAKEN) do writeAttr(m, k, 0.0) end
            if F.fightAt or F.state == "wake" then m.state = "fight" end
            return
        end
        K.add(m)
        coefStep(m, tn)
        if F.fightAt or F.state == "wake" then      -- 半路上场：马上开打
            if m.q.hp0 then setLife(m, m.hpMax * m.q.hp0); m.hp = m.q.hp0 end
            if not engine().aiOn(m.a) and engine().mobWakeAI then pcall(engine().mobWakeAI, m.a) end      -- 上场时 StopAI 过，只有 StartAI 叫得醒（12-29：召出来的狗一直发呆）
            m.state = "fight"
        end
    end
end

-- teams = { a = { [格号] = 棋子 }, b = … }；opt（三阵对决用）= { tally = 羁绊换一种算法, boost = { a, b } 整队伤害再乘多少, shift }
function ST.deploy(teams, opt)
    opt = opt or {}
    if F then ST.clear("换一场") end
    ST.face(SY ~= nil and SY.far())
    F = { list = {}, queue = {}, plan = {}, at = clock(), lastSpawn = -100, state = "deploy", tally = opt.tally or { a = R.tally(teams.a), b = R.tally(teams.b) }, boost = opt.boost or { a = 1.0, b = 1.0 }, shift = opt.shift, dead = { a = 0, b = 0 }, total = { a = 0, b = 0 },
          stat = { coefBad = 0, rewrote = 0, lost = 0, shell = 0, ready = 0, stuck = 0, out = 0, gone = 0, fighting = 0 } }
    for c = 1, R.CELLS do      -- 两边轮着刷
        for _, side in ipairs({ "a", "b" }) do
            local u = teams[side][c]
            if u then
                local x, y = ST.pos(side, c, opt.shift)
                F.plan[#F.plan + 1] = { X = x, Y = y, Z = A.z }
                F.total[side] = F.total[side] + 1; F.queue[#F.queue + 1] = { u = u, side = side, cell = c, tries = 0, slot = #F.queue % ST.SLOTS + 1 }
            end
        end
    end
    F.rep = SY ~= nil and SY.rep()
    K.reset(F.tally)
    out("自走棋：摆阵 %d 对 %d", F.total.a, F.total.b)
end
function ST.phase() return F and F.state or nil end
function ST.start()      -- 都摆好后叫醒
    if not F or F.state ~= "wait" then return false end
    if SY and SY.role() then SY.waiting(); if SY.hold() then return false end end      -- 等对面也摆好
    local E = engine()
    for _, m in ipairs(F.list) do if mine(m) and not E.aiOn(m.a) and E.mobWakeAI then pcall(E.mobWakeAI, m.a) end end
    F.state, F.wakeAt = "wake", clock()
    return true
end

local function foeOf(m)      -- 最近的对手
    local l, best = loc(m.a), nil
    if not l then return nil end
    for _, v in ipairs(F.list) do
        if v.side ~= m.side and v.state ~= "dead" and mine(v) then
            local p = loc(v.a)
            local d = p and d2(p, l.X, l.Y)
            if d and (not best or d < best[2]) then best = { v, d, p } end
        end
    end
    if best then return best[1], best[2], best[3] end
end
local function push(m, why)      -- 走过去 / 指定目标
    local f, d, p = foeOf(m)
    if not f then return end
    local E = engine()
    if ST.AGGRO ~= "none" then pcall(E.mobAggro, { actor = m.a }, f.a); m.foe = f end
    if d > 300.0 then pcall(E.mobPatrol, m.a, { x = p.X, y = p.Y, z = p.Z }) end
    if why then out("自走棋：%s（%s）%s，离对手 %.1f 米", m.u.id, m.side, why, d / 100) end
end
-- 退场：放游戏自带的死亡消散，烟最浓的时候收掉人；特效放不出来就直接收
ST.FADE_FX = "/PBZVFXPack/VFX/BattleFX/Common/NS_DeathDissolve_001.NS_DeathDissolve_001"      -- 连尸体的材质一起化掉
ST.LIE, ST.FADE = 1.6, 2.0                 -- 倒地躺多久、消散开始到收掉人
ST.OUT_LOSE, ST.OUT_WIN, ST.OUT_GAP = 0.5, 2.4, 0.15   -- 打完后：输的一边先站住多久、赢的一边留多久、一只接一只隔多久
local function fadeStep(m, tn)
    if not m.fadeAt or tn < m.fadeAt then return end
    if not mine(m) then m.a, m.fadeAt = nil, nil; return end
    if not m.fading then
        m.fading = tn
        tagDrop(m)
        if G.LO and G.LO.spawnFx then
            local ok, r, how = pcall(G.LO.spawnFx, m.a, ST.FADE_FX)
            if not (ok and r) and not ST.fxSaid then ST.fxSaid = true; out("!! 自走棋：消散特效放不出：%s", tostring(how or r)) end
        end
    elseif tn - m.fading >= ST.FADE then
        pcall(engine().destroyMob, m.a)
        m.a, m.fadeAt = nil, nil
    end
end
-- 打完了：还站着的收招停手，输的一边先散、赢的一边多站一会儿。win = a / b / 其他（两边一起散）
function ST.finish(win)
    if not F or F.state == "end" then return end
    local tn, E, n = clock(), engine(), { a = 0, b = 0 }
    F.sec, F.state, F.queue = F.fightAt and tn - F.fightAt or 0.0, "end", {}
    for _, m in ipairs(F.list) do
        if m.state ~= "dead" and mine(m) then
            pcall(E.aiOff, m.a)
            pcall(G.cutMontage, m.a)
            if G.stopBullets then pcall(G.stopBullets, m.a, false) end
            api.speed(m, 1.0)
            m.fadeAt = tn + (win == m.side and ST.OUT_WIN or ST.OUT_LOSE) + n[m.side] * ST.OUT_GAP
            n[m.side] = n[m.side] + 1
        end
    end
end
function die(m, how)
    if m.state == "dead" then return end
    local E = engine()
    if m.h and E.followEnd and mine(m) then pcall(E.followEnd, m.a, m.h) end
    if how == "hide" then pcall(E.destroyMob, m.a)
    elseif how ~= "gone" then
        local ok, done = pcall(E.mobDie, m.a)
        if not (ok and done) then pcall(E.destroyMob, m.a) end
    else F.stat.gone = F.stat.gone + 1; out("!! 自走棋：%s（%s）凭空没了", m.u.id, m.side) end
    if m.k and F.fightAt and not F.rep then K.down(m, m.by) end      -- 遗言、击倒、阴阳（要在标记倒下之前）
    m.state, m.deadAt, m.hp, m.life, m.dead = "dead", clock(), 0, 0, true
    if how ~= "gone" then m.fadeAt = m.deadAt + (m.gone and 0.0 or ST.LIE) end      -- 要重生的不躺
    if not m.sub then F.dead[m.side] = F.dead[m.side] + 1 end
    if ST.onDeath then pcall(ST.onDeath, m) end
    if ST.AGGRO == "death" then for _, v in ipairs(F.list) do if v.foe == m and v.state == "fight" and mine(v) then push(v) end end end
end
local function fightStep(m, tn)
    if not mine(m) then die(m, "gone"); return end
    local hp, lo = tonumber((G.attrOf(m.a, "Health"))), tonumber((G.attrOf(m.a, "Health_Min"))) or 0
    if hp then
        m.life, m.lo = hp, lo
        if hp <= lo + 0.5 then die(m); return end
        K.hp(m, hp / math.max(1.0, m.hpMax), tn)
        if m.state == "dead" then return end
    end
    coefStep(m, tn)
    if F.state ~= "fight" then return end
    if m.stripAt and tn >= m.stripAt then m.stripAt = nil; strip(m) end
    if m.recast and tn >= m.recast.at then api.cast(m, m.recast.path, m.recast.n) end
    local pct, every = R.heal(m.u, F.tally[m.side])
    if pct and hp and tn - (m.healAt or F.fightAt) >= every then
        m.healAt = tn
        if hp < m.hpMax then api.heal(m, pct) end
    end
    local l = m.x and { X = m.x, Y = m.y, Z = m.z }
    if not l then return end
    if m.k.stun and tn < m.k.stun then m.mark = nil; return end      -- 定着的不算发呆
    if d2(l, A.x, A.y) > ST.OUT_R or l.Z < A.z - ST.OUT_Z then
        F.stat.out = F.stat.out + 1
        out("自走棋：%s（%s）掉出了场地，救回来", m.u.id, m.side)
        m.z = A.z + 100.0
        moveTo(m, l.X, l.Y)
        m.mark = nil
        return
    end
    local busy = (G.montageOf(m.a) or "") ~= ""
    if not busy and d2(l, A.x, A.y) > ST.WALK_R and tn - (m.backAt or -100) >= ST.WALK_GAP then
        m.backAt = tn
        F.stat.back = (F.stat.back or 0) + 1
        pcall(engine().mobPatrol, m.a, { x = A.x, y = A.y, z = A.z })
    end
    -- 发呆：5 秒没挪动、也没出招
    if not m.mark or busy or d2(l, m.mark.x, m.mark.y) > ST.STUCK_MOVE then m.mark = { x = l.X, y = l.Y, at = tn }
    elseif tn - m.mark.at >= ST.STUCK then
        F.stat.stuck = F.stat.stuck + 1
        m.mark.at = tn
        if ST.PUSH then push(m, "5 秒没动") else out("自走棋：%s（%s）5 秒没动", m.u.id, m.side) end
    end
end

-- 每 0.25 秒一次
function ST.step()
    if ME and not ST.same() then return end      -- 角色换了，等上层收尾
    loadStep()
    if not F then return end
    local tn = clock()
    if F.state == "end" then for _, m in ipairs(F.list) do fadeStep(m, tn) end return end
    if SY then SY.step(F); if not F then return end end      -- 断了会当场重摆
    if #F.queue > 0 and (tn - F.lastSpawn >= ST.SPAWN_GAP or F.queue[1].near) then F.lastSpawn = tn; spawnOne(table.remove(F.queue, 1)) end
    if F.state == "deploy" then
        for i = #F.list, 1, -1 do
            local m = F.list[i]
            if not mine(m) then drop(m); F.stat.lost = F.stat.lost + 1 else readyStep(m, tn) end
        end
        if #F.queue == 0 and F.stat.ready == #F.list then
            F.state = "wait"
            out("自走棋：摆好了，用了 %.1f 秒（空壳 %d，没刷出来 %d，系数没写成 %d）", tn - F.at, F.stat.shell, F.stat.lost, F.stat.coefBad)
        end
        return
    end
    if F.rep then
        for i = #F.list, 1, -1 do
            local m = F.list[i]
            if m.state == "new" or m.state == "placed" then if mine(m) then readyStep(m, tn) else drop(m) end
            elseif m.state == "dead" and m.a then if not mine(m) then m.a = nil else fadeStep(m, tn) end end
        end
        return
    end
    if F.state == "wait" then return end
    if F.state == "wake" and tn - F.wakeAt >= ST.WAKE then
        F.state, F.fightAt = "fight", tn
        for _, m in ipairs(F.list) do if m.state == "ready" and mine(m) then xy(m) end end
        K.start(tn)
        for _, m in ipairs(F.list) do
            if m.state == "ready" then
                m.state = "fight"
                local s = not K.off and R.UNIT[m.u.id].sk
                if s and s.first then m.stripAt = tn + s.first else strip(m) end      -- AI 一开可能又挂回来；开场无敌的到点再摘
                if ST.AGGRO == "death" and mine(m) then push(m) end
            end
        end
        if ST.onFight then pcall(ST.onFight) end
    end
    for i = 1, #F.list do local m = F.list[i]; if m.k and m.state ~= "dead" and mine(m) then xy(m) end end      -- 位置一拍只读一次
    if F.fightAt then
        for i = #F.list, 1, -1 do      -- 半路召出来的 / 救起来的，等它有属性
            local m = F.list[i]
            if m.state == "new" or m.state == "placed" then if mine(m) then readyStep(m, tn) else drop(m) end end
        end
        K.step(tn)
    end
    for i = 1, #F.list do
        local m = F.list[i]
        if m and (m.state == "ready" or m.state == "fight") then fightStep(m, tn)
        elseif m.state == "dead" and m.a then if not mine(m) then m.a = nil else fadeStep(m, tn) end end      -- 尸体被游戏删了就扔掉引用：内存一收再读就崩，pcall 挡不住（12-28 19:23）
    end
end
-- 两边此刻：{ a = { alive, main（不算召出来的，扣命用）, total, ratio }, b = …, sec = 打了多久 }
function ST.status()
    if not F then return nil end
    local s = { a = { alive = 0, main = 0, total = F.total.a, ratio = 0.0 }, b = { alive = 0, main = 0, total = F.total.b, ratio = 0.0 }, sec = F.sec or F.fightAt and clock() - F.fightAt or 0.0, stat = F.stat }
    for _, m in ipairs(F.list) do
        if m.state ~= "dead" then
            local k = s[m.side]
            k.alive = k.alive + 1
            if not m.sub then k.main = k.main + 1; k.ratio = k.ratio + math.min(1.0, m.hp or 1.0) / math.max(1, F.total[m.side]) end
        end
    end
    if F.fightAt then for _, q in ipairs(F.queue) do local k = s[q.side]; k.alive = k.alive + 1; if not q.sub then k.main = k.main + 1 end end end      -- 正在上场的也算在
    return s
end
function ST.pieces() return F and F.list or {} end
if o.sync then
    SY = o.sync({ G = G, R = R, A = A, engine = engine, clock = clock, out = out, mine = mine, speed = api.speed, die = function(m, how) die(m, how) end,
        onFight = function() for _, m in ipairs(F.list) do if m.state == "ready" then m.state = "fight" end end if ST.onFight then pcall(ST.onFight) end end,
        addSub = function(id, u, side, x, y) if F and F.rep then F.queue[#F.queue + 1] = { id = id, u = u, side = side, sub = true, tries = 0, slot = 1, near = { x = x, y = y } } end end })
    ST.sync = SY
end

-- ---------------------------------------------------------------- 头顶字：名字 + 星级，绿 = 自己
local function tagText(m) return string.rep("★", m.u.star) .. " " .. T(R.UNIT[m.u.id].name, R.UNIT[m.u.id].en) end
local GREEN, RED = { R = 0.45, G = 1.0, B = 0.5 }, { R = 1.0, G = 0.55, B = 0.45 }
local function tagNew(m, pc)      -- 怪自带的那条收起来，只留这一条：自己绿、对手红
    m.tagAt = clock() + 2.0
    local sk = R.UNIT[m.u.id].sk
    m.ult = sk ~= nil and sk.on == "full"
    m.tag = G.nameTagNew(pc, m.ult and "energy" or "plain")
    m.said = nil
    if not m.tag then return end
    m.barHp = nil
    if G.npcBarOff then G.npcBarOff(m.a) end
    G.nameTagStyle(m.tag, 16, m.side == "a" and GREEN or RED)
    if m.side == "a" then G.nameTagBarColor(m.tag, true) end
    G.nameTagSet(m.tag, tagText(m))
end
local BUG = o.bug and o.bug({ G = G, clock = clock, covered = o.covered, out = out })      -- 顶上的比分条
function ST.bug(d) if BUG then BUG.set(ME and d or nil) end return BUG ~= nil end
function ST.frame()      -- 每帧：摆头顶字、镜头跟着场上的棋子
    if not (ME and ST.same()) then return end
    local pc = G.getP1PC()
    if not valid(pc) then return end
    local pts = {}
    if F and SY then SY.frame(F) end
    if F and G.nameTagNew then
        local hide = o.covered and o.covered()
        for _, m in ipairs(F.list) do
            if m.state == "dead" or m.state == "new" or F.state == "end" then tagDrop(m)
            elseif mine(m) then
                if not m.tag and clock() >= (m.tagAt or 0) then tagNew(m, pc) end
                local l = loc(m.a)
                if l and F.state ~= "deploy" then pts[#pts + 1] = l end
                if m.tag then
                    if m.hp and m.hp ~= m.barHp then m.barHp = m.hp; if G.npcBarOff then G.npcBarOff(m.a) end; G.nameTagBar(m.tag, m.hp) end
                    if m.ult and m.k and G.nameTagEnergy then G.nameTagEnergy(m.tag, m.k.en / K.FULL) end
                    local say = m.say and clock() < m.sayTill and m.say or nil
                    if say ~= m.said then m.said = say; G.nameTagSet(m.tag, say and "「" .. T(say.name, say.en) .. "」" or tagText(m)) end
                    G.nameTagPlace(m.tag, pc, l and not hide and { X = l.X, Y = l.Y, Z = l.Z + 125.0 } or nil)
                end
            end
        end
    end
    if F and F.state == "deploy" then pts = F.plan      -- 还在摆：先对准整个阵型，开打时镜头已经到位（12-29 用户「要过一会才开始跟踪」）
    elseif F and F.state == "end" then pts = F.pts or pts elseif F then F.pts = #pts > 0 and pts or F.pts end      -- 打完镜头停在最后那一幕，看着他们退场
    ST.follow(pts)
    if BUG then BUG.frame() end
end

-- ---------------------------------------------------------------- 屏幕上方一行字（回合、双方存活、倒计时）
local HUD = {}
local function hudDrop() if BUG then BUG.drop() end if HUD.tag then pcall(G.nameTagRemove, HUD.tag); HUD.tag, HUD.shown = nil, nil end end
function ST.hud(s)      -- nil / "" = 收起
    if not (ME and ST.same() and G.nameTagNew) then return end
    if not HUD.tag then
        if not s or s == "" then return end
        HUD.tag = G.nameTagNew(G.getP1PC())
        if not HUD.tag then return end
        G.nameTagStyle(HUD.tag, 24, { R = 0.95, G = 0.9, B = 0.78 })
        pcall(function() HUD.tag.w:SetPositionInViewport({ X = 72.0, Y = 26.0 }, false); HUD.tag.w:SetAlignmentInViewport({ X = 0.0, Y = 0.0 }) end)
    end
    if s and s ~= "" then G.nameTagSet(HUD.tag, s) end
    local show = s ~= nil and s ~= "" and not (G.menuOpen and G.menuOpen()) and not (o.covered and o.covered())      -- 面板自己有回合和倒计时，叠着会透出来
    if show ~= HUD.shown then HUD.shown = show; pcall(function() HUD.tag.w:SetVisibility(show and 3 or 1) end) end      -- 3 = 显示但不挡鼠标
end

-- ---------------------------------------------------------------- 藏自己 + 镜头
function ST.same() return ME ~= nil and valid(G.getP1()) and G.getP1():GetAddress() == ME.addr end
local LOOK      -- 镜头此刻看哪、离多远：{ x, y, d, at }
local function camAt()
    local C = ST.CAM
    LOOK = LOOK or { x = A.x, y = A.y, d = C.dist, at = clock() }
    local yaw, pr = ST.YAW + C.yaw + (ST.far and 180.0 or 0.0), math.rad(C.pitch)
    local r = math.rad(yaw)
    return { X = LOOK.x - math.cos(r) * LOOK.d * math.cos(pr), Y = LOOK.y - math.sin(r) * LOOK.d * math.cos(pr), Z = A.z + LOOK.d * math.sin(pr) }, { Pitch = -C.pitch, Yaw = yaw, Roll = 0.0 }
end
local function camPut()
    local p, rot = camAt()
    return (pcall(function() ME.cam:K2_SetActorLocationAndRotation(p, rot, false, {}, true) end))
end
-- 要看全这些点该看哪、离多远。没有点 = 开局的样子（正对场地中心）
function ST.frameOf(pts)
    local C = ST.CAM
    if #pts == 0 then return A.x, A.y, C.dist end
    local r, pr = math.rad(ST.YAW + C.yaw + (ST.far and 180.0 or 0.0)), math.rad(C.pitch)
    local fx, fy, rx, ry = math.cos(r), math.sin(r), -math.sin(r), math.cos(r)
    local a1, a2, b1, b2 = math.huge, -math.huge, math.huge, -math.huge
    for _, l in ipairs(pts) do      -- a = 往前多远，b = 往右多远
        local a, b = (l.X - A.x) * fx + (l.Y - A.y) * fy, (l.X - A.x) * rx + (l.Y - A.y) * ry
        a1, a2, b1, b2 = math.min(a1, a), math.max(a2, a), math.min(b1, b), math.max(b2, b)
    end
    local ca, cb = (a1 + a2) / 2, (b1 + b2) / 2
    local ha, hb = (a2 - a1) / 2, (b2 - b1) / 2
    local tx = math.tan(math.rad(C.fov / 2))
    local ty = tx * 9 / 16
    local near = ha * math.cos(pr)      -- 靠镜头这边的棋子离镜头更近，得多退这么远
    local d = near + math.max(hb / (tx * C.side), ha * math.sin(pr) / (ty * C.up))
    return A.x + fx * ca + rx * cb, A.y + fy * ca + ry * cb, math.max(C.near, math.min(C.far, d))
end
function ST.follow(pts)
    if not (ME and valid(ME.cam)) then return end
    local x, y, d = ST.frameOf(pts)
    if not LOOK then camAt() end
    local dt = math.min(0.1, clock() - LOOK.at)      -- 卡了一下也不跳
    LOOK.at = clock()
    local k = 1.0 - math.exp(-dt / ST.CAM.soft)
    local mx, my, md = (x - LOOK.x) * k, (y - LOOK.y) * k, (d - LOOK.d) * k
    if math.abs(mx) + math.abs(my) + math.abs(md) < 0.2 then return end
    LOOK.x, LOOK.y, LOOK.d = LOOK.x + mx, LOOK.y + my, LOOK.d + md
    camPut()
end
function ST.face(far)      -- 从场地哪一头看：和真人对上时，两人面对面
    if (ST.far == true) == (far == true) then return end
    ST.far = far == true
    if ME and valid(ME.cam) then camPut() end
end
function ST.turn(dyaw, dpitch)      -- 转镜头：按一下转一点
    if not (ME and valid(ME.cam)) then return false end
    local C = ST.CAM
    C.yaw = (C.yaw + (dyaw or 0) + 180.0) % 360.0 - 180.0
    C.pitch = math.max(20.0, math.min(75.0, C.pitch + (dpitch or 0)))
    return camPut()
end
function ST.open()
    local p1, pc = G.getP1(), G.getP1PC()
    if ME then return true end
    if not (valid(p1) and valid(pc)) then return false, "no player" end
    LOOK = nil
    local p, rot = camAt()
    local cam = G.camCreate(p1, p, rot, "自走棋镜头")
    if not valid(cam) then return false, "no camera" end
    pcall(function() cam.CameraComponent.bConstrainAspectRatio = false; cam.CameraComponent:SetFieldOfView(ST.CAM.fov) end)
    ME = { p1 = p1, addr = p1:GetAddress(), cam = cam }
    ST.turn(0, 0)      -- 12-28 实测：SpawnActor 那次把俯角写进了侧倾（俯 0 / 侧倾 -42），建好后要再设一次
    ME.hid = o.selfHide.hide(p1, pc, { look = true, inv = "自走棋", strip = true })
    local was, why = engine().setFaction(p1, ST.NEUTRAL)
    ME.faction = was
    if not was then out("!! 自走棋：自己的阵营没改成中立：%s", tostring(why)) end
    G.camView(pc, cam, 0.0)
    local me = ME
    if G.LO and G.LO.animBudget then      -- 镜头又高又远，原版会让怪隔帧才更新动画；下棋时关掉，离场再开
        local okB, e = G.LO.animBudget(false)
        out("自走棋：动画预算%s", okB and "关了" or "没关成：" .. tostring(e))
    end
    if o.loop then o.loop("自走棋", function() return ME == me end, ST.frame, { travel = "skip", err = function(e) if not me.err then me.err = true; out("!! 自走棋：头顶字出错 %s", tostring(e)) end end }) end
    return true
end
function ST.view()      -- 镜头被大招切走了就切回来
    if not (ME and ST.same() and valid(ME.cam)) then return end
    local pc = G.getP1PC()
    local ok, v = pcall(function() return pc:GetViewTarget() end)
    if ok and valid(v) and v:GetAddress() ~= ME.cam:GetAddress() then ME.cuts = (ME.cuts or 0) + 1; G.camView(pc, ME.cam, 0.2) end
end

-- ---------------------------------------------------------------- 收
function ST.clear(why)      -- 收掉场上的棋子（还在同一个世界）
    if SY then SY.stop(why) end
    if not F then return end
    local E, n = engine(), 0
    for _, m in ipairs(F.list) do
        tagDrop(m)
        if mine(m) then n = n + 1; pcall(E.destroyMob, m.a) end
    end
    local s = F.stat
    out("自走棋：收场（%s）清掉 %d 只；发呆 %d、走回来 %d、掉出去 %d、凭空没了 %d、系数被改回 %d 次", tostring(why), n, s.stuck, s.back or 0, s.out, s.gone, s.rewrote)
    F = nil
    ST.face(false)
end
function ST.forget(why)      -- 换了世界：只扔引用
    if SY then SY.stop(why); SY.floor = nil end
    if F or ME or LOAD then out("自走棋：扔掉引用（%s）", tostring(why)) end
    if F then for _, m in ipairs(F.list) do tagDrop(m) end end
    hudDrop()
    F, ME, LOAD = nil, nil, nil
    GA, ST.read, LATER = {}, {}, {}
    if G.releaseKept then pcall(G.releaseKept, "chess") end
end
function ST.close(why)
    if ME and not ST.same() then ST.forget(why); return end
    ST.clear(why)
    hudDrop()
    LOAD = nil
    GA, ST.read, LATER = {}, {}, {}      -- 放掉了就要重读，不然下一场开打时才现读，卡好几秒
    if G.releaseKept then pcall(G.releaseKept, "chess") end
    local me = ME
    if not me then return end
    ME = nil
    local p1, pc = G.getP1(), G.getP1PC()
    if me.faction then engine().setFaction(p1, me.faction) end
    if me.hid.inv then o.selfHide.uninv(p1, "自走棋结束") end
    if me.hid.ctx then pcall(G.uiCtxRestore, me.hid.ctx) end
    pcall(function() pc:ResetIgnoreMoveInput(); pc:ResetIgnoreLookInput() end)
    pcall(function() p1.CharacterMovement:SetMovementMode(1, 0) end)
    pcall(function() p1:SetActorHiddenInGame(false) end)
    if G.LO and G.LO.animBudget then G.LO.animBudget(true) end
    G.camView(pc, p1, 0.0)
    if valid(me.cam) then pcall(function() me.cam:K2_DestroyActor() end) end
    out("自走棋：离场（%s）", tostring(why))
end
return ST
end
