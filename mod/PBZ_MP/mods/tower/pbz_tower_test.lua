-- pbz_tower_test.lua —— 登楼第一步：场地测试（docs/TOWER.md §6）
-- 目的只有一个：看那块场地（西谷上空三面魔偶的场地，也就是联机大厅）刷小怪 / 大 Boss 时走位、卡边、帧率行不行。
-- 流程：进入 = 真实进度拷进一次性的槽 PBZMP_Tower、出生点写成场地里（里武林的存档切换）→ 面板上刷怪 / 刷 Boss / 清场 → 回到我的存档。
-- 怪和里武林一样先挂锁血（E.mobPrep），打到底由模组撤锁血走游戏自己的死亡（E.mobDie）：12-23 第二次实测不锁血时，清道夫刚生成那一拍
-- 血量还是 0，连着 30 只一出来就没了。原版掉落就算发了也只进临时槽，切回时一起丢掉。
-- 场上有怪时玩家挂锁血（打不死，低于 40% 补满，倒下次数记日志）；清完场就撤掉——锁血挂着时游戏的 Esc 菜单打不开。
--
-- TT = require("pbz_tower_test")(o)，o：ROY（里武林）、G（游戏接口）、TIER（难度名单）、T、out、notice、now；engine（测试注入）
return function(o)
local ROY, G, TIER = o.ROY, o.G, o.TIER
local T = o.T or function(zh) return zh end
local out = o.out or function() end
local now = o.now

local TT = {
    STEP_SEC = 0.25,
    -- 12-23 在用户游戏里量的：圆形，从中心各方向寻路能走 24–30 米；start 是用户当时站的地方（地面高度，角色中心 1999416 减半身高）
    ARENA = { level = "PBZ_Xigu_WP", x = 3454.0, y = 287226.0, z = 1999326.0, r = 2400.0 },
    START = { level = "PBZ_Xigu_WP", X = 4125.0, Y = 289738.0, Z = 1999326.0, yaw = -105.0 },
    SLOT = "PBZMP_Tower",
    MOBS = 5,                      -- 一次刷几只小怪
    SPAWN_GAP = 0.5,               -- 两只之间隔几秒（第一次读蓝图会卡）
    LEVEL_AT = 0.5, GROUND_AT = 1.2,     -- 生成多久后定等级 / 贴地（属性集要先初始化完）
    HP_MUL = 0.5,                  -- 方案：小怪和 Boss 血量都减半
    OUT_R = 4500.0, OUT_Z = 800.0, -- 离中心多远 / 掉下去多少算出场，拉回中心（12-23 实测入口那侧 33 米、低 1 米处还能走，3200 太小）
    READY_MAX = 1.0,               -- 这么久了血上限还是 0 = 空壳（位置也读成世界原点），拆掉换个点重刷
    TRIES = 5,                     -- 同一只最多换几个点
    ROOM_BOSS = 800.0,             -- Boss 之间留这么宽（空壳推测是刷的点太挤）
    CHASE_FAR = 1200.0,            -- 还没进战斗、离玩家比这远：每 CHASE_SEC 秒让它往玩家走
    CHASE_SEC = 1.5,
    FOCUS_SEC = 1.0,               -- 每隔几秒把玩家定成目标：原版 AI 要靠近才发现人，刷出来会站着发呆
    ROOM = 350.0,                  -- 新刷的离场上的怪至少这么远（12-23 三批刷在同样 5 个点，后来的站到了前面的头顶）
    PAGE = 9,                      -- 选 Boss 一页几只
    LOG_SEC = 5.0,                 -- 每隔几秒记一次每只怪的位置
    STUCK_MOVE = 50.0, STUCK_FAR = 400.0,     -- 在打、这段时间挪动不到半米、离玩家 4 米以上 = 可能卡住
    HEAL_AT = 0.4,
    LEVELS = { 1, 10, 20, 30, 40, 50 },
    -- 体型 / 出招范围大的先列，专门看会不会卡在灯柱和栏杆上
    BIG = { "BP_Monster_Scavenger", "BP_Monster_YuCong_FirstTime", "BP_Monster_LionDancer", "BP_Monster_PowerMan",
            "BP_Monster_WanJun_JinGua", "BP_Monster_Zhuobi", "BP_Monster_MengHua", "BP_Monster_YuCong_P1" },
    level = 10, bossPage = 1, picking = false,
    live = {}, queue = {}, serial = 0,
}
local A = TT.ARENA
local stat = nil                 -- 这一波：{ at, n, dead, stuck, outs, downs }
local locked, playerAddr = false, nil

local function say(a, b, sec) if o.notice then pcall(o.notice, a, b or "", sec or 3.0) end end
local function engine() return o.engine or ROY.engineOf() end
local function valid(a) return a ~= nil and G.valid(a) end
local function loc(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local function d2(l, x, y) return math.sqrt((l.X - x) ^ 2 + (l.Y - y) ^ 2) end
-- 横版（mods/side）借这里打整张地图，由它往 TT 上挂：place 收落点 / onDown 血见底 / onStep 每拍 / quiet 不弹场地提示 / free 不管出没出场地
local function trial() local S = ROY.SAVE; return S and S.trial ~= nil and S.trial.slot == TT.SLOT and not S.trial.tower end
TT.trial, TT.engine = trial, function() return engine() end
function TT.ready() return trial() and ROY.SAVE.state == "royale" and not ROY.SAVE.busy end

-- ---------------------------------------------------------------- 名单
local bosses
function TT.bosses()
    if bosses then return bosses end
    local all, byId, seen = {}, {}, {}
    for n = 1, 3 do for _, b in ipairs(TIER.bosses(n) or {}) do if b.path and not byId[b.id] then byId[b.id] = b; all[#all + 1] = b end end end
    for _, b in ipairs(TIER.HIDDEN or {}) do if b.path and not byId[b.id] then byId[b.id] = b; all[#all + 1] = b end end      -- 左殇的结局两个形态
    for _, b in ipairs({ table.unpack(all) }) do for _, p in ipairs(TIER.PHASE2 and TIER.PHASE2[b.id] or {}) do if not byId[p.id] then byId[p.id] = p; all[#all + 1] = p end end end      -- 各 Boss 的二阶段
    bosses = {}
    for _, id in ipairs(TT.BIG) do if byId[id] and not seen[id] then seen[id] = true; bosses[#bosses + 1] = byId[id] end end
    for _, b in ipairs(all) do if not seen[b.id] then seen[b.id] = true; bosses[#bosses + 1] = b end end
    return bosses
end

-- ---------------------------------------------------------------- 玩家锁血
local function lockPlayer(on, why)
    if on == locked then return end
    local p1 = G.getP1()
    local ge = G.geLockHealthClass and G.geLockHealthClass()
    if not (valid(p1) and ge) then return end
    local ok, done = pcall(on and G.geApplyCls or G.geRemoveCls, p1, ge, 1.0)
    ok = ok and done ~= false
    if ok then locked = on end
    out("%s登楼测试：玩家锁血 %s（%s）%s", ok and "" or "!! ", on and "挂上" or "撤掉", tostring(why), ok and "" or "没成")
end
local function guardPlayer()
    if not locked then return end
    local p1 = G.getP1()
    if not valid(p1) then return end
    local hp, mx = tonumber((G.attrOf(p1, "Health"))), tonumber((G.attrOf(p1, "Health_Max")))
    if not (hp and mx and mx > 0) or hp > mx * TT.HEAL_AT then return end
    if TT.onDown then      -- 有命数的玩法：不自动补血，见底了交给它
        if hp > 1.5 then return end
        TT.onDown(p1)
    elseif hp <= 1.5 and stat then
        stat.downs = stat.downs + 1
        say(T("已触发免死", "YOU WOULD BE DOWN"), string.format(T("第 %d 次，状态已回满", "%d time(s), refilled"), stat.downs), 1.5)
    end
    -- 直接写内存只是看着满了，游戏那份血没变、一重算就掉回去（12-23 第四次：3085 → 18 → 3085 → 74 …，倒下次数因此虚高）
    local okM, r = pcall(G.attrModSet, p1, "Health", mx)
    if not (okM and r) then G.setAttrCur(p1, "Health", mx) end
end

-- ---------------------------------------------------------------- 刷怪
local function put(rec, kind, x, y, z)
    TT.queue[#TT.queue + 1] = { rec = rec, kind = kind, x = x, y = y, z = z, level = TT.level }
end
local function begin()
    if not stat then stat = { at = now(), n = 0, dead = 0, gone = 0, stuck = 0, outs = 0, downs = 0, fail = 0, shells = 0, bad = {} } end
end
-- 从想要的点开始一圈圈往外找：离玩家 5 米以上、离场上和排队的怪 ROOM 以上、不出场地；都不行就用原来的点
local function freeSpot(x, y, boss)
    local taken, room = {}, boss and TT.ROOM_BOSS or TT.ROOM
    for _, b in ipairs(stat and stat.bad or {}) do taken[#taken + 1] = b end
    for _, m in ipairs(TT.live) do local l = m.at and loc(m.a); if l then taken[#taken + 1] = { l.X, l.Y } end end
    for _, q in ipairs(TT.queue) do taken[#taken + 1] = { q.x, q.y } end
    local pl = loc(G.getP1())
    local function free(px, py)
        if (px - A.x) ^ 2 + (py - A.y) ^ 2 > (A.r - 300) ^ 2 then return false end
        if pl and d2(pl, px, py) < 500 then return false end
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
local function spot(x, y, boss, tries)
    x, y = freeSpot(x, y, boss)
    if TT.place then return TT.place(x, y, tries) end      -- 横版小样（mods/side）把落点收进它那条路里
    return x, y
end
-- 指定种类和位置刷一只（横版排关卡用），z = 地面高度，不给就是场地的
-- ex（横版）：hp = 血再乘几倍、elite / drop = 精英 / 掉落点编号，死的时候 TT.onDead(m) 里从 m.q 取
function TT.spawnAt(rec, kind, x, y, z, ex)
    if not (TT.ready() and rec and rec.path) then return false end
    begin()
    put(rec, kind, x, y, z)
    for k, v in pairs(ex or {}) do TT.queue[#TT.queue][k] = v end
    return true
end
function TT.spawnMobs(tier)
    if not TT.ready() then return false end
    local pool = {}
    for _, r in ipairs(TIER.mobs(tier) or {}) do if r.path then pool[#pool + 1] = r end end
    if #pool == 0 then say(T("这一档没有小怪名单", "NO MOB LIST")); return false end
    begin()
    TT.serial = TT.serial + 1
    -- 每次最多两种，换着来：第一次读蓝图每种要卡一下
    local a, b = pool[(TT.serial * 2 - 2) % #pool + 1], pool[(TT.serial * 2 - 1) % #pool + 1]
    for i = 1, TT.MOBS do
        local ang = math.rad(360 / TT.MOBS * i)
        local x, y = spot(A.x + math.cos(ang) * 1000, A.y + math.sin(ang) * 1000)
        put(i % 2 == 1 and a or b, "mob", x, y)
    end
    out("登楼测试：排 %d 只小怪（第 %d 档：%s / %s），等级 %d", TT.MOBS, tier, tostring(a.name), tostring(b.name), TT.level)
    return true
end
function TT.spawnBoss(i)
    if not TT.ready() then return false end
    local rec = TT.bosses()[i or 1]
    if not rec then return false end
    begin()
    local x, y = spot(A.x, A.y, true)
    put(rec, "boss", x, y)
    out("登楼测试：排 Boss %s，等级 %d", tostring(rec.name), TT.level)
    return true
end
-- 原版的随机掉落：BP_RenewalNPC 身上的 LootComp（BP_NPCLootComp），死的时候按 DT_CombatLootDataTable 的概率发尘埃 / 材料 / 兵器。摘掉这一只身上的，不动全局表
function TT.stripLoot(a)
    local ok, r = pcall(function()
        local c = a.LootComp
        if not G.valid(c) then return false end
        c:K2_DestroyComponent(a)
        return true
    end)
    if not (ok and r) and not TT.lootWarn then TT.lootWarn = true; out("!! 登楼测试：原版掉落没摘掉：%s", ok and "没有 LootComp" or tostring(r)) end
    return ok and r
end
local function spawnOne(q)
    local E = engine()
    if not E then out("!! 登楼测试：引擎接口拿不到"); return end
    local l = loc(G.getP1())
    local yaw = l and math.deg(math.atan(l.Y - q.y, l.X - q.x)) or 0
    local a, info, ms = E.spawnMob(q.rec.path, { x = q.x, y = q.y, z = (q.z or A.z) + 200 }, yaw)
    if not a then
        stat.fail = stat.fail + 1
        out("!! 登楼测试：%s 没生成：%s", tostring(q.rec.name), tostring(info))
        return
    end
    local okP, why = E.mobPrep(a, false)      -- 锁血 + 切下落，自己落地
    E.setFaction(a, "Faction.Enemy")
    stat.n = stat.n + 1
    if TT.noLoot then TT.stripLoot(a) end
    TT.live[#TT.live + 1] = { a = a, rec = q.rec, kind = q.kind, at = now(), level = q.level, focusAt = -1e9, h = { actor = a }, q = q, full = a:GetFullName() }
    lockPlayer(true, "场上有怪")
    out("登楼测试：生成 %s（%s），读蓝图 %.0f ms，刚出来血 %s / %s%s", tostring(q.rec.name), q.kind, tonumber(ms) or -1,
        tostring(G.attrOf(a, "Health")), tostring(G.attrOf(a, "Health_Max")), okP and "" or ("；!! 锁血没挂上：" .. tostring(why)))
end
-- 血 / 攻被游戏改回去了没有：是就记一次日志并补写，血量回到上一拍的
local function holdStats(E, m)
    local mx = m.want and m.want.Health_Max
    local k, cur, v = E.levelHold(m.a, m.want, mx and m.hp and m.hp / mx or 1)
    if not k then return end
    m.lost = m.lost or {}
    if not m.lost[k] then m.lost[k] = true; out("!! 登楼测试：%s 的 %s 被改回 %.0f（要 %.0f），补写", tostring(m.rec.name), k, cur, v) end
end
-- 空壳：生成了但属性一直没初始化 → 拆掉，换个点重刷
local function shell(E, m)
    local q = m.q
    q.tries = (q.tries or 0) + 1
    stat.shells, stat.n = stat.shells + 1, stat.n - 1
    stat.bad[#stat.bad + 1] = { q.x, q.y }
    E.destroyMob(m.a)
    local again = q.tries < TT.TRIES
    if again then
        local x, y, z = spot(q.x, q.y, q.kind == "boss", q.tries)
        q.x, q.y, q.z = x, y, z or q.z
        TT.queue[#TT.queue + 1] = q
    else stat.fail = stat.fail + 1 end
    out("!! 登楼测试：%s 是空壳（血上限一直是 0），拆掉，%s", tostring(m.rec.name), again and string.format("换点重刷（第 %d 次）", q.tries) or "不再试")
end
local function setLevel(E, m)
    if (tonumber((G.attrOf(m.a, "Health_Max"))) or 0) <= 0 then return false end      -- 还没初始化：等，别每拍重挂锁血（太久了由 shell 处理）
    if (tonumber((G.attrOf(m.a, "Health_Min"))) or 0) <= 0 then E.mobPrep(m.a, false) end      -- 属性初始化会把刚挂的锁血冲掉，补一次
    local hard = { hp = TT.HP_MUL * (m.q and m.q.hp or 1) }      -- 写法和登楼 / 里武林挑战同一份（E.levelKeep）
    local info, err = E.mobLevel(m.a, m.level, function(k, v) return TIER.bossLv1(m.rec.id, k, v) end, hard)
    if not info then
        if err == "not_ready" then return false end
        out("!! 登楼测试：%s 等级没写上：%s", tostring(m.rec.name), tostring(err))
        return true
    end
    m.want = hard.want or {}
    m.hp = m.want.Health_Max or m.hp
    out("登楼测试：%s Lv%d，血 %.0f（已 ×%.1f），攻 %.0f", tostring(m.rec.name), m.level, tonumber((G.attrOf(m.a, "Health_Max"))) or -1,
        TT.HP_MUL, tonumber((G.attrOf(m.a, "Attack"))) or -1)
    return true
end

-- ---------------------------------------------------------------- 每拍
local function forget(why)
    if #TT.live + #TT.queue > 0 then out("登楼测试：%s，场上记录全扔（不碰旧对象）", why) end
    TT.live, TT.queue, stat, locked = {}, {}, nil, false
end
local function finishWave()
    local sec = now() - stat.at
    out("登楼测试：这一波打完：生成 %d、打死 %d、自己不见 %d、没生成 %d、空壳 %d，用时 %.0f 秒；可能卡住 %d 次、出场拉回 %d 次、你本来倒下 %d 次",
        stat.n, stat.dead, stat.gone, stat.fail, stat.shells, sec, stat.stuck, stat.outs, stat.downs)
    if not TT.quiet then say(T("清场", "CLEAR"), string.format(T("%d 只，%.0f 秒；可能卡住 %d 次，出场 %d 次", "%d killed, %.0f s; stuck %d, out %d"), stat.dead, sec, stat.stuck, stat.outs), 5.0) end
    stat = nil
    lockPlayer(false, "清完场")
end
local lastSpawn, lastLog = -1e9, -1e9
function TT.step()
    if TT.onStep then TT.onStep() end
    if not trial() then
        if stat or #TT.live > 0 or locked then forget("不在临时存档里") end
        playerAddr = nil
        return
    end
    if not TT.ready() then return end
    local p1 = G.getP1()
    if not valid(p1) then return end
    local addr = p1:GetAddress()
    if playerAddr and addr ~= playerAddr then forget("角色换了（过图 / 读档）") end
    playerAddr = addr
    if not stat then return end
    local tn = now()
    if #TT.queue > 0 and tn - lastSpawn >= TT.SPAWN_GAP then
        lastSpawn = tn
        spawnOne(table.remove(TT.queue, 1))
    end
    guardPlayer()
    local E = engine()
    if not E then return end
    local pl = loc(p1)
    local report = tn - lastLog >= TT.LOG_SEC
    if report then lastLog = tn end
    local lines = {}
    for i = #TT.live, 1, -1 do
        local m = TT.live[i]
        -- 名字对不上 = 那只已经没了、内存给了别的对象，不能再碰
        local same = valid(m.a) and select(2, pcall(function() return m.a:GetFullName() end)) == m.full
        local hp = same and tonumber((G.attrOf(m.a, "Health"))) or nil
        if same and m.leveled and m.want and (not hp or hp > 0) then
            holdStats(E, m)
            hp = tonumber((G.attrOf(m.a, "Health"))) or hp
            m.hp = hp
        end
        local floor = same and tonumber((G.attrOf(m.a, "Health_Min"))) or 0
        if not same then
            stat.gone = stat.gone + 1
            out("!! 登楼测试：%s 不见了（不是打死的），在场 %.1f 秒", tostring(m.rec.name), tn - m.at)
            table.remove(TT.live, i)
        elseif not m.leveled and tn - m.at >= TT.READY_MAX and (tonumber((G.attrOf(m.a, "Health_Max"))) or 0) <= 0 then
            table.remove(TT.live, i)
            shell(E, m)
        elseif m.leveled and hp and hp <= math.max(0, floor) + 0.5 then
            stat.dead = stat.dead + 1
            local okD, why = E.mobDie(m.a)
            out("%s登楼测试：打死 %s，用了 %.0f 秒%s", okD and "" or "!! ", tostring(m.rec.name), tn - m.at, okD and "" or ("（走不了原版死亡，直接拆掉：" .. tostring(why) .. "）"))
            if not okD then E.destroyMob(m.a) end
            if TT.onDead then pcall(TT.onDead, m) end
            table.remove(TT.live, i)
        else
            if not m.leveled and tn - m.at >= TT.LEVEL_AT then m.leveled = setLevel(E, m) end
            if not m.grounded and tn - m.at >= TT.GROUND_AT then m.grounded = true; pcall(E.mobGround, m.a) end
            local l = loc(m.a)
            -- 本地双人：盯谁由 mods/couch 定（TT.pickTarget），没有就是 1P；下面的距离都按它盯的那个人算
            if m.leveled and tn - m.focusAt >= TT.FOCUS_SEC then
                m.focusAt = tn
                local okT, foe = false, nil
                if TT.pickTarget and l then okT, foe = pcall(TT.pickTarget, l, m) end
                m.foe = okT and valid(foe) and foe or p1
                local okF, done, whyF = pcall(E.mobAggro, m.h, m.foe)
                if not (okF and done) and not m.focusErr then
                    m.focusErr = true
                    out("!! 登楼测试：%s 定不上目标：%s", tostring(m.rec.name), tostring(okF and whyF or done))
                end
            end
            local pl = valid(m.foe) and loc(m.foe) or pl
            -- 12-23 第四次：目标、仇恨、黑板都写上了，25 米外的小怪还是站着，要二十来米内才进战斗 → 没进战斗就让它自己走过来
            if l and m.leveled and not m.fought and tn - (m.chaseAt or -1e9) >= TT.CHASE_SEC then
                m.chaseAt = tn
                if select(2, pcall(E.mobCombatState, m.a)) == "combat" then
                    m.fought = true
                    out("登楼测试：%s 生成 %.0f 秒后进入战斗，离你 %.0f 米", tostring(m.rec.name), tn - m.at, pl and d2(l, pl.X, pl.Y) / 100 or -1)
                elseif pl and d2(l, pl.X, pl.Y) > TT.CHASE_FAR then
                    local okC, r, whyC = pcall(E.mobPatrol, m.a, pl)
                    if not (okC and r and r ~= 0) and not m.chaseErr then
                        m.chaseErr = true
                        out("!! 登楼测试：%s 走不过来：%s", tostring(m.rec.name), tostring(okC and (whyC or r) or r))
                    end
                end
            end
            if l then
                local r = d2(l, A.x, A.y)
                if not TT.free and tn - m.at > 2 and (r > TT.OUT_R or l.Z < A.z - TT.OUT_Z) then
                    stat.outs = stat.outs + 1
                    out("!! 登楼测试：%s 出场了（离中心 %.0f 米、高差 %.0f 米），拉回中心", tostring(m.rec.name), r / 100, (l.Z - A.z) / 100)
                    pcall(function() m.a:K2_SetActorLocation({ X = A.x, Y = A.y, Z = A.z + 200 }, false, {}, true) end)
                    m.last = nil
                elseif report then
                    local okS, st = pcall(E.mobCombatState, m.a)
                    st = okS and st or "?"
                    local moved = m.last and math.sqrt((l.X - m.last.X) ^ 2 + (l.Y - m.last.Y) ^ 2) or nil
                    local far = pl and d2(l, pl.X, pl.Y) or 0
                    -- 几只一起时会轮流上、在外圈等，停 5 秒很正常 → 连着 3 次（15 秒）没挪才算
                    m.still = moved and moved < TT.STUCK_MOVE and far > TT.STUCK_FAR and st == "combat" and (m.still or 0) + 1 or 0
                    local stuck = m.still >= 3
                    if stuck then stat.stuck = stat.stuck + 1 end
                    lines[#lines + 1] = string.format("%s%s 离中心 %.0f 米 / 离你 %.0f 米 / 挪了 %s 米 / 高差 %.1f 米 / %s / 血 %.0f",
                        stuck and "!!可能卡住 " or "", tostring(m.rec.name), r / 100, far / 100, moved and string.format("%.1f", moved / 100) or "-",
                        (l.Z - A.z) / 100, tostring(st), hp or -1)
                    m.last = { X = l.X, Y = l.Y }
                end
            end
        end
    end
    if #lines > 0 then out("登楼测试（每 %.0f 秒）：%s", TT.LOG_SEC, table.concat(lines, "；")) end
    if #TT.live == 0 and #TT.queue == 0 then finishWave() end
end

-- ---------------------------------------------------------------- 进 / 出 / 清场
function TT.clear(why)
    TT.queue = {}
    local E = engine()
    for _, m in ipairs(TT.live) do
        local same = valid(m.a) and select(2, pcall(function() return m.a:GetFullName() end)) == m.full
        if same and E then E.destroyMob(m.a) end
    end
    if #TT.live > 0 then out("登楼测试：清掉 %d 只（%s）", #TT.live, tostring(why)) end
    TT.live, stat = {}, nil
    lockPlayer(false, "清场")
end
-- opt（横版整张地图用）：pos 出生点、name 名字、onLoaded 读完做什么
function TT.enter(opt)
    opt = opt or {}
    local pos, name = opt.pos or TT.START, opt.name or T("登楼：场地测试", "TOWER: ARENA TEST")
    local S = ROY.SAVE
    if ROY.active and ROY.active() then say(T("里武林对局中，请先结束对局", "FINISH THE HIDDEN WULIN MATCH FIRST")); return false end
    if S.busy or S.post or S.lwait or S.inRoyale() then say(T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN")); return false end
    local ok, msg = S.enter("登楼场地测试", true, { slot = TT.SLOT, level = pos.level, pos = pos, name = name, mutate = opt.mutate,
        onLoaded = opt.onLoaded or function()
            out("登楼测试：到场地了")
            say(T("登楼：场地测试", "TOWER: ARENA TEST"), T("Home 面板 → 场地测试 里刷怪", "Spawn monsters from the panel"), 5.0)
        end })
    if not ok then say(T("切换失败", "NOT SWITCHED"), msg) end
    return ok
end
function TT.leave()
    TT.clear("回到自己的存档")
    local ok, msg = ROY.SAVE.leave("登楼测试结束")
    if not ok then say(T("切回失败", "NOT SWITCHED BACK"), msg) end
    return ok
end

-- ---------------------------------------------------------------- 面板
function TT.items(items, T_)
    T_ = T_ or T
    local function row(label, act) items[#items + 1] = { label = label, act = act } end
    if not trial() then
        row(T_("进入场地测试（使用临时存档，不影响原进度）", "ENTER ARENA TEST (TEMPORARY SAVE)"), function() TT.enter() end)
        row(T_("    需载入一次；沿用当前角色与装备，结束后自动还原", "    One load; your own character, restored afterwards"))
        return
    end
    if not TT.ready() then row(T_("正在切换存档…", "SWITCHING SAVES...")); return end
    local list = TT.bosses()
    if TT.picking then      -- 选 Boss：一页 PAGE 只，点名字直接刷
        local pages = math.max(1, math.ceil(#list / TT.PAGE))
        for i = (TT.bossPage - 1) * TT.PAGE + 1, math.min(#list, TT.bossPage * TT.PAGE) do
            row(string.format(T_("刷 %s", "SPAWN %s"), tostring(list[i].name)), function() TT.spawnBoss(i) end)
        end
        row(string.format(T_("下一页（%d / %d）", "NEXT PAGE (%d / %d)"), TT.bossPage, pages), function() TT.bossPage = TT.bossPage % pages + 1 end)
        row(T_("上一页", "PREVIOUS PAGE"), function() TT.bossPage = (TT.bossPage - 2) % pages + 1 end)
        row(T_("回到刷怪菜单", "BACK TO THE SPAWN MENU"), function() TT.picking = false end)
        return
    end
    row(string.format(T_("怪物等级：< %d >", "MONSTER LEVEL: < %d >"), TT.level), function()
        local at = 1
        for i, v in ipairs(TT.LEVELS) do if v == TT.level then at = i end end
        TT.level = TT.LEVELS[at % #TT.LEVELS + 1]
    end)
    for n, name in ipairs({ T_("组1", "GROUP 1"), T_("组2", "GROUP 2"), T_("组3", "GROUP 3") }) do
        row(string.format(T_("刷 %d 只小怪（%s）", "SPAWN %d MOBS (%s)"), TT.MOBS, name), function() TT.spawnMobs(n) end)
    end
    row(string.format(T_("选 Boss 来刷…（%d 只，大体型的在第一页）", "SPAWN A BOSS... (%d, BIG ONES FIRST)"), #list), function() TT.picking = true end)
    row(string.format(T_("清场（现在 %d 只）", "CLEAR (%d ALIVE)"), #TT.live + #TT.queue), function() TT.clear("面板") end)
    row(T_("结束测试，返回我的存档", "END TEST, BACK TO MY SAVE"), TT.leave)
end
return TT
end
