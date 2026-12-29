-- pbz_side.lua —— 横版过关（分支 exp/side-scroll，docs/SIDE_SCROLL.md）
-- 借登楼的场地测试（临时存档、刷怪、锁血、清场），自己管：侧面镜头、把人和怪留在路上、出招朝向、一波波推进、场景之间怎么走。
-- 关卡在 pbz_side_levels.lua：arena = 手感测试那块场地；xigu = 悲泣溪谷，五个场景、两次岔路、有命数。
--
-- SD = require("pbz_side")(o)，o：G、ST、TT（登楼场地测试）、TIER（怪物名单）、CAM（pbz_side_cam）、LEVELS、LANES（路的点）、T、out、notice、clock、loop（LOOP.start）、matchOn（房间里的对局开始了没有）
return function(o)
local G, ST, TT, C = o.G, o.ST, o.TT, o.CAM
local T, out, clock = o.T, o.out, o.clock or os.clock
local A = TT.ARENA
local P, LOOT, ROY = o.SAVE, o.LOOT or {}, o.ROY or {}      -- 横版存档 / 固定产出 / 里武林（三维效果）
local SD = {
    MARK = "▼", MARK_R = 400.0, DOOR_NEAR = 1200.0, HINT_SEC = 4.0,      -- 小路 / 暗路 / 英雄帖门口的记号、走到多近才显示；联机时队友多近才一起进
    -- 双人：小怪几倍、Boss 场另带几只、小怪 / Boss 的血几倍、等级加几级、同时最多几只
    DUO = { MOBS = 1.6, ADDS = 2, HP_MOB = 1.3, HP_BOSS = 1.8, LV = 2, ALIVE = 8 },
    -- 二阶段（同登楼守底）：两个阶段各 0.6 倍血，玉琮后面三只各 0.3
    HANG_SEC = 2.5, HANG_UP = 45.0,
    -- 有的 Boss 认了目标也站着等人先动手（白赤练两个阶段，12-28 实测贴到 3 米都不动）→ 几秒没进战斗就挂上"战斗中"
    -- Boss 开打后这么久没挪地方、没出招、离人又远 = 卡在石头 / 栅栏里了（红衣女剑客，12-28 实测站了 30 秒）→ 挪到离人 STUCK_TO 的路中间
    STUCK_SEC = 8.0, STUCK_FAR = 600.0, STUCK_TO = 350.0,
    ROUSE_SEC = 4.0, ROUSE_TAG = "AI.State.Combat",
    PHASE_HP = 0.6, PHASE_HP3 = 0.3, PHASE_OFF = { 0.0, -250.0, 250.0 },
    -- Boss 自己的随从（大师兄 6 个七星弟子、小雪 7 种疯妇，同登楼）：血 = 同关小怪的一半，围着他站（沿路差多少 / 里外）
    ESCORT_HP = 0.5, ESCORT_AT = { { -220.0, 110.0 }, { -220.0, -110.0 }, { 20.0, 150.0 }, { 20.0, -150.0 }, { 260.0, 110.0 }, { 260.0, -110.0 }, { -440.0, 0.0 } },
    -- 舞狮尊主的二阶段原版要跳上木桩打，横版的路只有几米宽，站不下 → 挂上原版"他是帮手"那个标签（只有他的招式池认），不跳桩，一直在地上打
    GROUND = { BP_Monster_LionDancer_P2 = "CharacterState.AbilityState.LionDancer.FriendlyNPC" },
    EXIT_HOLD = 1.5, SIGN_BACK = 380.0,      -- 出口开了多久后才能走 / 岔路牌离尽头多远（贴着尽头会被屏幕右边切掉）
    CLIMB_SEC = 0.25, CLIMB_MOVE = 12.0, CLIMB_MIN = 35.0, CLIMB_MAX = 170.0, CLIMB_AHEAD = { 70.0, 110.0, 150.0 },      -- 顶着坎多久没动就抬、抬多高的坎、往前看多远
    JAM_SEC = 2.0, JAM_MOVE = 80.0, JAM_AHEAD = { 180.0, 260.0, 350.0 },      -- 推了多久没挪出这么远就算卡住、挪到前面多远
    on = false, fix = true, half = 200.0, laneYaw = 165.0,      -- 165 = 从进场那侧看过去，左右横穿场地
    DISTS = { { 1000.0, "近", "NEAR" }, { 1250.0, "中", "MID" }, { 1600.0, "远", "FAR" } }, HALVES = { 150.0, 200.0, 300.0 },
    MOB_EXTRA = 40.0,                -- 怪比人多给一点宽度
    LEN = 1900.0,                    -- 半长
    HOLD = 0.10, FACE_MIN = 15.0, CHECK = 0.35,      -- 出招后按住朝向多久 / 差几度才转 / 多久后看结果
    KEEP_DIR = 0.25,                 -- 松开方向多久内仍按那个方向出招
    NEAR = 0.6,                      -- 镜头到路这段距离，前几成里的东西不画
    VIEW_SEC = 0.25, CUT_MAX = 8.0, LOG_SEC = 5.0,
    FALL = 800.0, DROP = 120.0, DROP_SEC = 0.4, SUNK = 200.0, OUT_BY = 60.0, OUT_SEC = 1.5,      -- 掉多深算掉下去；出了路边又低于路面 / 一直推不回来，过多久放回路中间
    bossId = "BP_Monster_HookMan",
    LIVES = 3, INV_SEC = 2.5, HEAL = 0.5,      -- 一个场景几条命 / 倒下后无敌几秒 / 换场景回多少血
    HARDS = { { -5, "简单", "EASY", "Easy" }, { 0, "普通", "NORMAL", "Normal" }, { 8, "困难", "HARD", "Hard" } }, hard = 0, HARD_STEP = 1,      -- 比这一大关的怪物等级（lvl）加减几级，每过一个场景再加几级
    ELITE_HP = 2.5, ELITE_SCALE = 1.15, AGAIN_HEAL = 0.2,      -- 精英血几倍、放大多少 / 已经拿过的掉落点再打回多少血
    DOOR_R = 180.0, DOOR_EDGE = 70.0, DOOR_HOLD = 0.3, CHEST_R = 150.0,      -- 小岔路口：离口子多近、离路边多近、推多久 / 多近开宝箱
    LID = -105.0,      -- 宝箱盖掀开多少度
    ATTR_SEC = 5.0, BELL_SEC = 8.0,      -- 三维效果多久核对一次 / 铃铛多久补锁一次
    CHEST = "/Game/PBZContent/Environments/IP/Chest_Gold/Mesh/SM_Chest_Gold_",
    FADE = 0.35, LOAD_MIN = 1.0, LOAD_FAR = 2.0, FAR = 15000.0, LOAD_MAX = 15.0, LOAD_DEEP = 30.0, DEEP = 130.0,      -- 换场景：黑屏几秒 / 至少等多久 / 最多等多久（地面没加载出来时）/ 探到的地面比路低 DEEP（关卡表 deep 单独写）以上 = 桥面没出来，最多等 LOAD_DEEP；LOAD_FAR = 去 FAR 以外至少等多久
    IN_AT = 250.0, EXIT = 170.0, PICK = 40.0,          -- 进场站在哪 / 离尽头多远算走出去 / 岔路要偏里（外）多少才算选了
    SWEEP_SEC = 2.0, SWEEP_R = 12000.0, SUMMON_AGE = 20.0, SUMMON_R = 1500.0,      -- 清地图自带的怪
    HOME_R = 750.0, FLY = 250.0, FLY_HALF = 420.0,      -- 会飞的 Boss 绕多大的圈 / 离地多高算在飞 / 飞着时里外给多宽
    HUSH = { "BP_Rubbish_C", "BP_Rubbish_b_C", "BP_Rubbish_A_C", "BP_Chest_C" }, HUSH_SEC = 1.5, HUSH_R = 8000.0,      -- 原版会随机给东西的物件
}
local S = nil
local PATHS = {}

local function valid(a) return a ~= nil and G.valid(a) end
-- 屏幕中间一次只显示一条，后来的盖掉前面的。12-28 用户：Boss 掉了武器却没提示 = 「获得」和「前进 →」同一帧发，被盖掉了。
-- 所以掉落走 sayLoot：显示期间，前进 / 岔路 / 场景名 / 过关（saySoft）排在后面等它显示完；倒下、败北这些（say）照样马上显示
local LOUD = { till = -1e9, q = {} }
local function show(m)
    if o.notice then pcall(o.notice, m[1], m[2] or "", m[3] or 3.0) end
    LOUD.cur = m
    LOUD.till = m.loot and clock() + (m[3] or 3.0) or #LOUD.q > 0 and clock() + math.min(m[3] or 3.0, 2.0) or -1e9
end
local function say(a, b, sec) LOUD.q = {}; show({ a, b, sec }) end
local function queue(m) if #LOUD.q > 0 or clock() < LOUD.till then LOUD.q[#LOUD.q + 1] = m else show(m) end end
local function sayLoot(a, b, sec, names) queue({ a, b, sec, loot = true, names = names }) end
local function saySoft(a, b, sec, fresh)      -- fresh = 到新地方了，还没轮到的「前进」「岔路」作废
    if fresh then for i = #LOUD.q, 1, -1 do if not LOUD.q[i].loot then table.remove(LOUD.q, i) end end end
    queue({ a, b, sec })
end
-- 过关：和这一下掉的东西并成一条马上显示。12-28 实测：排在 6 秒的 Boss 掉落后面，人先走到下一关，评价就没了
local function sayClear(a, b)
    local got = {}
    if LOUD.cur and LOUD.cur.names and clock() < LOUD.till then got[1] = LOUD.cur[2] end
    for _, m in ipairs(LOUD.q) do if m.names then got[#got + 1] = m[2] end end
    LOUD.q = {}
    show({ a, #got > 0 and b .. "    " .. T("掉落：", "LOOT: ") .. table.concat(got, " · ") or b, 8.0, loot = true })
end
local function sayStep() if #LOUD.q > 0 and clock() >= LOUD.till then show(table.remove(LOUD.q, 1)) end end
local function same(a, b) return valid(a) and valid(b) and a:GetAddress() == b:GetAddress() end
local function loc(a) local ok, l = pcall(function() return a:K2_GetActorLocation() end); return ok and l or nil end
local errs = {}
local function guard(name, fn, ...)      -- 每帧跑的：同一处只记前 3 次错
    local ok, r = pcall(fn, ...)
    if ok then return r end
    errs[name] = (errs[name] or 0) + 1
    if errs[name] <= 3 then out("!! 横版（%s）：%s", name, tostring(r)) end
end
local FK = {}
local function axis(pc, n)
    local k = FK[n]; if not k then k = { KeyName = FName(n) }; FK[n] = k end
    local ok, v = pcall(function() return pc:GetInputAnalogKeyState(k) end)
    return ok and tonumber(v) or 0.0
end
local function bosses() return TT.bosses() end
-- 联机（pbz_side_coop.lua 挂上 SD.net）：场上的怪、清场、谁说了算都走它；单人时照旧用登楼的场地测试
local function guest() return SD.net ~= nil and not SD.net.host() end
local function live() if SD.net then return SD.net.live() end return TT.live end
local function left() if SD.net then return SD.net.left() end return #TT.live + #TT.queue end
local function clearMobs(why) if SD.net then SD.net.clear(why) else TT.clear(why) end end
local function sync() if SD.net then SD.net.sync(true) end end
-- 一局 = 从悲泣溪谷往后一关接一关；英雄帖按局数。联机时两人共用一份，不写进存档
local function tour() if SD.net then return SD.net.tour end return P and P.D.tour or nil end
local function letters() local n = 0; for _ in pairs(tour() and tour().letters or {}) do n = n + 1 end return n end
local function tourEnter(id)
    local t = tour()
    if not t then return end
    if t.path[#t.path] == id then return end
    local ok = false
    for _, x in ipairs(t.to or {}) do if x == id then ok = true end end
    if not ok or id == o.LEVELS.ORDER[1] then t.path, t.letters = {}, {} end
    t.path[#t.path + 1], t.to = id, {}
end
local function byId(list, id) for _, r in ipairs(list) do if r.id == id then return r end end return nil end
local EXTRA = { EMei_Sword_Top = { id = "BP_Monster_EMei_Sword_Top", name = "红衣女剑客", en = "Red-Robed Swordswoman", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_Sword_Top.BP_Monster_EMei_Sword_Top_C" } }
-- 12-28 用户：原版有二阶段的 Boss 两个阶段连打，和登楼守底同一张表（TIER.PHASE2）。一起上好几只的场次不接
local flat = {}
local function phase2(d)
    if not d.boss or d.more then return nil end
    local t = o.TIER.PHASE2 and o.TIER.PHASE2["BP_Monster_" .. (d.boss[3] or "")]
    if not t or not SD.GROUND[t[1].id] then return t or nil end
    flat[t] = flat[t] or { { id = t[1].id, name = t[1].name, en = t[1].en, path = t[1].path, cls = t[1].cls } }      -- 不带登楼跳桩那几项，不然会摆出木桩区域
    return flat[t]
end
local function bossRec(id) return byId(bosses(), id and "BP_Monster_" .. id or SD.bossId) or EXTRA[id or ""] or bosses()[1] end
local function escortOf(d) return d.boss and not d.more and bossRec(d.boss[3]).escort or {} end
-- 只在二阶段才上的同伴：大师兄的红衣女剑客（原版她跟着绝望剑意一起出）
local function mates2(d, two)
    local t = {}
    for _, c in ipairs(two and bossRec(d.boss[3]).companions or {}) do if not c.escort then t[#t + 1] = c end end
    return t
end
local function mobRec(id) for n = 1, 3 do local r = byId(o.TIER.mobs(n) or {}, "BP_Monster_" .. id); if r then return r end end return nil end
local function laneOf(sc, lv)
    if not sc.lane then return { x = A.x, y = A.y, z = A.z, yaw = SD.laneYaw } end
    if not PATHS[sc.lane] then PATHS[sc.lane] = C.path(o.LANES[sc.lane]) end
    PATHS[sc.lane].pitch = sc.pitch or lv.pitch
    return PATHS[sc.lane]
end
local function hpMax(p1) local mx = tonumber((G.attrOf(p1, "Health_Max"))); return mx and mx > 0 and mx or nil end

-- ---------------------------------------------------------------- 开 / 关
function SD.can()
    if S then return false, T("横版已开启", "ALREADY RUNNING") end
    if not TT.ready() then return false, T("请先进入测试场地", "ENTER THE ARENA FIRST") end
    if ST.travel then return false, T("场景载入中，请稍候", "STILL LOADING") end
    if ST.couchPC then return false, T("请先移除 2P", "REMOVE PLAYER 2 FIRST") end
    if not SD.net and o.matchOn and o.matchOn() then return false, T("房间对局进行中", "A MATCH IS RUNNING IN YOUR ROOM") end      -- 只是开着房等人不拦（12-28 用户）
    if not (valid(G.getP1()) and valid(G.getP1PC())) then return false, T("角色尚未就绪", "CHARACTER NOT READY") end
    return true
end
local function lookInput(pc, on)
    pcall(function() pc:ResetIgnoreLookInput() end)
    if not on then pcall(function() pc:SetIgnoreLookInput(true) end) end
end
local function putPlayer(p1, s, t, why)
    local x, y = C.toWorld(S.L, s, t)
    p1:K2_SetActorLocation({ X = x, Y = y, Z = C.zAt(S.L, s) + 110.0 }, false, {}, true)
    G.setYaw(p1, C.yawAt(S.L, s))
    S.cam_ = {}      -- 镜头直接到位
    out("横版：人摆到 %.0f 米处（%s）", s / 100, tostring(why))
end
local function camStep(pc, a, dt)
    local eye, rot = C.frame(S.cam_, S.L, S.b, a, dt, S.dir)
    S.cam:K2_SetActorLocationAndRotation(eye, rot, false, {}, true)
    local near = C.DIST * (S.sc and S.sc.near or SD.NEAR)      -- 有的场景镜头这一侧有棚子 / 墙，单独放大（关卡表里写 near）
    if S.cine and S.near ~= near then S.near = near; S.cam.CameraComponent.CustomNearClippingPlane = near end
    pc:SetControlRotation(rot)      -- 走路、出招方向都按它算；锁定时游戏会转它，这里每帧转回来
end
local function invul(p1, on, why)      -- 倒下后短暂无敌
    local LO = G.LO
    if not (LO and LO.applyGE and valid(p1)) then return end
    if on then S.invAt = clock(); pcall(LO.applyGE, p1, LO.INV_GE, why) else pcall(LO.removeGE, p1, LO.INV_GE, why) end
end

-- ---------------------------------------------------------------- 屏幕上的字：命数、岔路牌
local HUD = {}
local function hudDrop() if HUD.tag then pcall(G.nameTagRemove, HUD.tag); HUD.tag = nil end end
local function hudText()
    if S.lv.arena or not S.sc then return "" end
    return string.format("%s  %s      %s", T(S.sc.name, S.sc.en), S.sc.side and T("小路", "SIDE PATH") or S.sc.secret and T("暗路", "HIDDEN PATH") or string.format("%d / %d", #S.route, S.lv.steps or #S.route), string.rep("● ", S.lives) .. string.rep("○ ", SD.LIVES - S.lives))
end
local function hudStep(pc)
    if S.lv.arena or not G.nameTagNew then return end
    if not HUD.tag then
        HUD.tag = G.nameTagNew(pc)
        if not HUD.tag then return end
        G.nameTagStyle(HUD.tag, 22, { R = 0.95, G = 0.9, B = 0.78 })
        pcall(function() HUD.tag.w:SetPositionInViewport({ X = 72.0, Y = 26.0 }, false) end)      -- 左上角，比 Boss 血条高（三只 Boss 时最左那条伸到这底下）
        pcall(function() HUD.tag.w:SetAlignmentInViewport({ X = 0.0, Y = 0.0 }) end)
        HUD.shown = nil
    end
    G.nameTagSet(HUD.tag, hudText())
    local show = not S.trans and not (G.menuOpen and G.menuOpen())
    if show ~= HUD.shown then HUD.shown = show; pcall(function() HUD.tag.w:SetVisibility(show and 3 or 1) end) end      -- 3 = 显示但不挡鼠标，1 = 收起
end
local function signsDrop()
    for _, g in ipairs(S and S.signs or {}) do if g.tag then pcall(G.nameTagRemove, g.tag) end end
    if S then S.signs = nil end
end
local function signsStep(pc)
    for _, g in ipairs(S.signs or {}) do
        if not g.tag and G.nameTagNew then
            g.tag = G.nameTagNew(pc)
            if g.tag then G.nameTagStyle(g.tag, 24, { R = 1.0, G = 0.78, B = 0.3 }); G.nameTagSet(g.tag, g.text) end
        end
        if g.tag then G.nameTagPlace(g.tag, pc, g.pos) end
    end
end

-- 精英头顶的字：跟着怪走，死了 / 换场景就撤
local function eliteStep(pc)
    local seen = {}
    S.etags = S.etags or {}
    for _, m in ipairs(live()) do
        if m.q and m.q.elite and valid(m.a) then
            seen[m] = true
            local g = S.etags[m]
            if not g and G.nameTagNew then
                g = G.nameTagNew(pc); S.etags[m] = g
                if g then G.nameTagStyle(g, 20, { R = 1.0, G = 0.78, B = 0.3 }); G.nameTagSet(g, T("精英", "ELITE") .. " · " .. ((ROY.dispName and ROY.dispName(m.rec.name)) or m.rec.name or "")) end
                pcall(function() m.a:SetActorScale3D({ X = SD.ELITE_SCALE, Y = SD.ELITE_SCALE, Z = SD.ELITE_SCALE }) end)
            end
            local l = g and loc(m.a)
            if l then G.nameTagPlace(g, pc, { X = l.X, Y = l.Y, Z = l.Z + 150.0 }) end
        end
    end
    for m, g in pairs(S.etags) do if not seen[m] then pcall(G.nameTagRemove, g); S.etags[m] = nil end end
end

-- ---------------------------------------------------------------- 掉落、宝箱、小岔路
local function dropId(sc, kind) return S.lv.id .. "." .. sc.id .. "." .. kind end
local function heal(k)
    local p1 = G.getP1()
    local mx = valid(p1) and hpMax(p1)
    if mx then pcall(G.attrModSet, p1, "Health", math.min(mx, (tonumber((G.attrOf(p1, "Health"))) or 0) + mx * k)) end
end
local function drop(id)
    local list = LOOT[id]
    if not (P and list) or S.dropped[id] then return end
    S.dropped[id] = true
    local names = P.claim(id, list)
    if names and #names > 0 then sayLoot(id:find("%.boss$") and T("Boss 掉落", "BOSS LOOT") or id:find("%.elite$") and T("精英掉落", "ELITE LOOT") or T("获得", "ACQUIRED"),
        table.concat(names, " · "), (#names > 3 or id:find("%.boss$")) and 6.0 or 4.0, true)
    else heal(SD.AGAIN_HEAL); sayLoot(T("已收集", "ALREADY COLLECTED"), T("气血恢复少许", "A little health restored"), 2.0) end
    if S.done then P.write("过关后开箱") end      -- 过关时已经存过了，这一份补存
end
-- 这个场景（连它的小岔路）还有几个掉落点没拿过
function SD.left(lv, id, deep)
    local n, all = 0, 0
    for _, k in ipairs({ "elite", "chest", "boss" }) do
        local d = lv.id .. "." .. id .. "." .. k
        if LOOT[d] then all = all + 1; if P and not P.claimed(d) then n = n + 1 end end
    end
    if deep ~= false then for _, d in ipairs(lv.scenes[id].doors or {}) do if not d.secret then local a, b = SD.left(lv, d.to, false); n, all = n + a, all + b end end end
    return n, all
end
local function leftText(lv, id)
    local n = SD.left(lv, id)
    return n > 0 and string.format(T("  未收集 %d", "  %d LEFT"), n) or T("  已收齐", "  COMPLETE")
end
local function mesh(name, x, y, z, yaw)
    local ok, a = pcall(function()
        local path = SD.CHEST .. name .. ".SM_Chest_Gold_" .. name
        local m = StaticFindObject(path)
        if not (m and m:IsValid()) then m = LoadAsset(path) end
        local act = G.world():SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), { X = x, Y = y, Z = z }, { Pitch = 0.0, Yaw = yaw, Roll = 0.0 })
        act.StaticMeshComponent:SetMobility(2)
        act.StaticMeshComponent:SetStaticMesh(m)
        pcall(function() act.StaticMeshComponent:SetCollisionEnabled(0) end)
        return act
    end)
    if not (ok and valid(a)) then out("!! 横版：宝箱摆不出来（%s）：%s", name, tostring(a)); return nil end
    return a
end
local function chestDrop(world)
    local c = S and S.chest
    if not c then return end
    if c.tag then pcall(G.nameTagRemove, c.tag) end
    if world ~= false then for _, a in ipairs({ c.box, c.lid }) do if valid(a) then pcall(function() a:K2_DestroyActor() end) end end end
    S.chest = nil
end
local function chestPut(p1)
    local c = S.sc.chest
    if not c or S.chest then return end
    local s, t = c[1], c[2]
    local x, y = C.toWorld(S.L, s, t)
    local z = C.zAt(S.L, s)
    local hit = G.traceHit(p1, { X = x, Y = y, Z = z + 200.0 }, { X = x, Y = y, Z = z - 300.0 }, { p1 })
    if hit then z = hit.Z end
    local yaw = C.yawAt(S.L, s)      -- 长边朝镜头；盖子的铰链在箱子后沿：往里 45、往上 62 厘米（12-26 量的模型尺寸）
    local lx, ly = C.toWorld(S.L, s, t + 45.0)
    S.chest = { s = s, t = t, x = x, y = y, z = z, yaw = yaw, id = dropId(S.sc, "chest"), box = mesh("Chest", x, y, z, yaw), lid = mesh("Lid", lx, ly, z + 62.0, yaw) }
    S.chest.open = S.dropped[S.chest.id] or false
    if S.chest.open then S.chest.openAt = -1e9 end
end
local function fighting() return left() > 0 end
function SD.openChest(id)      -- 队友那边开的
    local c = S and S.chest
    if c and c.id == id and not c.open then c.open, c.openAt = true, clock(); drop(id) end
end
local function chestStep(pc, s, t)
    local c = S.chest
    if not c then return end
    if c.openAt then      -- 掀盖
        local k = math.min(1.0, (clock() - c.openAt) / 0.35)
        if valid(c.lid) then c.lid:K2_SetActorRotation({ Pitch = 0.0, Yaw = c.yaw, Roll = SD.LID * k }, true) end
        if k >= 1.0 then c.openAt = nil end
    end
    if c.open then if c.tag then pcall(G.nameTagRemove, c.tag); c.tag = nil end return end
    if not c.tag and G.nameTagNew then
        c.tag = G.nameTagNew(pc)
        if c.tag then G.nameTagStyle(c.tag, 20, { R = 1.0, G = 0.85, B = 0.45 }); G.nameTagSet(c.tag, P and P.claimed(c.id) and T("宝箱 · 已收集", "CHEST (COLLECTED)") or T("宝箱", "CHEST")) end
    end
    if c.tag then G.nameTagPlace(c.tag, pc, { X = c.x, Y = c.y, Z = c.z + 150.0 }) end
    if fighting() or (s - c.s) ^ 2 + (t - c.t) ^ 2 > SD.CHEST_R ^ 2 then return end
    c.open, c.openAt = true, clock()
    drop(c.id)
    if SD.net then SD.net.tell("C", c.id) end
end
-- 往画面里 / 外推了多少（1 = 往里推满）
local function pushDeep(pc, p1, s)
    local ok, v = pcall(function() return p1:GetLastMovementInputVector() end)
    if ok and v then
        local r = math.rad(C.yawAt(S.L, s))
        local k = v.X * math.sin(r) - v.Y * math.cos(r)
        if math.abs(k) > 0.3 then return k end
    end
    return axis(pc, "W") - axis(pc, "S") + axis(pc, "Gamepad_LeftY")
end
local transit
-- 记号：走到 MARK_R 以内才出现，离远了就收起
local function markStep(pc, key, s, t, ds, side, on)
    S.dsigns = S.dsigns or {}
    local g = S.dsigns[key]
    local wi, wo = C.widthAt(S.L, ds, SD.half)
    local dt = side > 0 and wi or -wo
    local show = on and (s - ds) ^ 2 + (t - dt) ^ 2 < SD.MARK_R ^ 2
    if show and not g and G.nameTagNew then
        g = G.nameTagNew(pc); S.dsigns[key] = g
        if g then G.nameTagStyle(g, 22, { R = 0.95, G = 0.9, B = 0.78 }); G.nameTagSet(g, SD.MARK) end
    elseif not show and g then pcall(G.nameTagRemove, g); S.dsigns[key] = nil; g = nil end
    if g then
        local x, y = C.toWorld(S.L, ds, dt)
        G.nameTagPlace(g, pc, { X = x, Y = y, Z = C.zAt(S.L, ds) + (side > 0 and 190.0 or 60.0) })
    end
    return show
end
-- 站在口子上往那边推了 DOOR_HOLD 秒
local function pushed(pc, p1, key, s, t, ds, side, tn)
    local wi, wo = C.widthAt(S.L, s, SD.half)
    local edge = side > 0 and wi - t or wo + t
    if math.abs(s - ds) >= SD.DOOR_R or edge >= SD.DOOR_EDGE or pushDeep(pc, p1, s) * side <= 0.5 then
        if S.doorKey == key then S.doorAt, S.doorKey = nil, nil end
        return false
    end
    if S.doorKey ~= key then S.doorKey, S.doorAt = key, tn end
    if tn - S.doorAt < SD.DOOR_HOLD then return false end
    S.doorAt, S.doorKey = nil, nil
    return true
end
function SD.enterDoor(i, s)
    local d = S and not S.trans and S.sc.doors and S.sc.doors[i]
    local key = d and S.sc.id .. "." .. i
    if not d or S.used[key] or fighting() or S.done then return false end
    S.used[key] = true
    S.back = not d.secret and { sc = S.sc, stage = S.stage, wait = S.wait, exit = S.exit, b = S.b, s = s or d.s } or nil
    transit(d.to, d.secret and "暗路" or "小岔路")
    return true
end
local function hint(tn) if tn - (S.hintAt or -1e9) >= SD.HINT_SEC then S.hintAt = tn; say(T("等待队友", "WAITING FOR YOUR TEAMMATE"), "", 2.0) end end
local function doorStep(pc, p1, s, t, tn)
    local free = not fighting() and not S.done
    for i, d in ipairs(S.sc.doors or {}) do
        local key = S.sc.id .. "." .. i
        markStep(pc, key, s, t, d.s, d.side, free and not S.used[key])
        if free and not S.used[key] and pushed(pc, p1, key, s, t, d.s, d.side, tn) then
            if guest() then SD.net.tell("D", S.sc.id .. "." .. i)
            elseif SD.net and not SD.net.near(SD.DOOR_NEAR) then hint(tn)
            else SD.enterDoor(i, s) end
            return
        end
    end
    local q, tr = S.sc.letter, tour()
    if q and tr then
        local on = not fighting() and not tr.letters[S.lv.id]
        markStep(pc, S.sc.id .. ".letter", s, t, q[1], q[2], on)
        if on and pushed(pc, p1, "letter", s, t, q[1], q[2], tn) then SD.letter(S.lv.id); if SD.net then SD.net.tell("L", S.lv.id) end end
    end
end
function SD.letter(id)
    local tr = tour()
    if not (S and tr and o.LEVELS[id]) or tr.letters[id] then return end
    tr.letters[id] = true
    sayLoot(T("获得英雄帖", "INVITATION FOUND"), "", 3.0)
    out("横版：英雄帖 %s，这一局 %d 张", id, letters())
end
local function tagsDrop()
    for _, g in pairs(S and S.dsigns or {}) do pcall(G.nameTagRemove, g) end
    for _, g in pairs(S and S.etags or {}) do pcall(G.nameTagRemove, g) end
    if S then S.dsigns, S.etags = nil, nil end
end
local function lockBells(on)      -- 不让用铃铛（存档 / 传送 / 菜单），也不让从地图传送
    local E = TT.engine()
    if not E then return end
    if E.bellLock then pcall(E.bellLock, on) end
    if E.teleportBlock then pcall(E.teleportBlock, on, E.bellIds or {}) end
end
local function saveRun(why)
    if not P or S.lv.arena then return end
    if SD.net then P.write(why .. "，联机"); return end      -- 联机不动单人「继续」那份进度
    P.D.run = not S.done and #S.route > 0 and { lv = S.lv.id, sc = S.route[#S.route], route = S.route, lives = S.lives, downs = S.downs, cont = S.cont, sec = clock() - S.runAt, hard = tostring(SD.hard), hurt = S.hurt } or nil
    P.write(why)
end

-- ---------------------------------------------------------------- 换场景：黑屏 → 搬人 → 等地面加载 → 亮
local openExit
local function arrive(sc, back)
    S.dropped = S.dropped or {}
    if back then      -- 从小岔路回来：接着原来打到的地方
        S.stage, S.wait, S.b = back.stage, back.wait, back.b
        if back.exit then openExit() end
        saveRun("从小路回来")
        sync()
        return
    end
    if not sc.side then S.route[#S.route + 1] = sc.id; S.enter = { lives = S.lives, downs = S.downs, cont = S.cont, hurt = S.hurt } end      -- 重打本场景退回到这里
    saveRun("到了 " .. sc.name)
    S.wait = sc.waves[1].go ~= nil
    S.b = S.wait and { lo = 0.0, hi = sc.waves[1].hi } or S.b
    S.stage = 0
    if not S.wait then SD.enterStage(1) end
    if S.lv.arena then say(T(S.lv.name, S.lv.en), T(S.lv.hint, S.lv.hintEn), 3.0)
    else saySoft(T(sc.name, sc.en), #S.route == 1 and T(S.lv.name, S.lv.en) or "", 3.0, true) end
    sync()
end
transit = function(id, why, again, back)
    local sc = S.lv.scenes[id]
    signsDrop()
    tagsDrop()
    S.exit, S.stage, S.face = false, nil, nil
    S.trans = { sc = sc, at = clock(), phase = "out", why = why, back = back }
    if again then S.route[#S.route] = nil; S.used = {} end
    if SD.net and SD.net.host() then SD.net.seq = SD.net.seq + 1; S.seq, S.tagAgain, S.tagBack = SD.net.seq, again, back ~= nil; sync() end
    G.blackout(true, SD.FADE)
    out("横版：去 %s（%s）", sc.name, tostring(why))
end
local function transStep(p1, pc, tn)
    local tr = S.trans
    if tr.phase == "out" then
        if tn - tr.at < SD.FADE + 0.05 then return end
        clearMobs("换场景")
        chestDrop()
        S.sc, S.L = tr.sc, laneOf(tr.sc, S.lv)
        S.b, S.dir, S.seen, S.mobs = { lo = 0.0, hi = S.L.len }, 1, {}, {}
        S.hushAt = nil
        TT.level = math.max(1, (S.lv.lvl or 20) + SD.hard + SD.HARD_STEP * #S.route)
        local _, inv = G.freezePawn(p1, "横版换场景")
        local was = loc(p1)
        putPlayer(p1, tr.back and tr.back.s or SD.IN_AT, SD.net and (guest() and -80.0 or 80.0) or 0.0, tr.why)
        local now = loc(p1)
        tr.min = was and now and (was.X - now.X) ^ 2 + (was.Y - now.Y) ^ 2 + (was.Z - now.Z) ^ 2 > SD.FAR ^ 2 and SD.LOAD_FAR or SD.LOAD_MIN      -- 去远处：贴图晚到，多黑一会
        camStep(pc, loc(p1), 0.0)
        G.camView(pc, S.cam, 0.0)
        tr.inv, tr.phase, tr.at, tr.load, tr.kinds = inv, "load", tn, {}, 0
        local got = {}
        for _, d in ipairs(tr.back and {} or tr.sc.waves) do      -- 这一场景要用的怪先读好，开打后不卡
            local ids = {}
            for _, m in ipairs(d.mobs or {}) do ids[#ids + 1] = mobRec(m[3]) end
            if d.boss then ids[#ids + 1] = bossRec(d.boss[3]) end
            local two = phase2(d)
            for _, t in ipairs({ two or {}, escortOf(d), mates2(d, two) }) do for _, r in ipairs(t) do ids[#ids + 1] = r end end
            for _, b in ipairs(d.more or {}) do ids[#ids + 1] = bossRec(b[3]) end
            for _, r in ipairs(ids) do if not got[r.path] then got[r.path] = true; tr.load[#tr.load + 1] = r.path end end
        end
        return
    end
    if #tr.load > 0 then
        local E = TT.engine()
        local path = table.remove(tr.load)
        if E and E.loadMobClass then pcall(E.loadMobClass, path, {}); tr.kinds = tr.kinds + 1 end
        return
    end
    if tn - tr.at < (tr.min or SD.LOAD_MIN) then return end
    local a = loc(p1)
    if not a then return end
    local z = C.zAt(S.L, (C.toLane(S.L, a)))
    local hit = G.traceHit(p1, { X = a.X, Y = a.Y, Z = z + 250.0 }, { X = a.X, Y = a.Y, Z = z - 500.0 }, { p1 })
    -- 12-28 用户：码头栈桥一进来就掉到桥下。桥面还没加载时会探到下面的河床，以前当成地面就放行了
    local deep = hit ~= nil and hit.Z - z < -(tr.sc.deep or SD.DEEP)
    if deep then tr.deepAt = tn end
    if (not hit or G.gameLoading() == true) and tn - tr.at < SD.LOAD_MAX or deep and tn - tr.at < SD.LOAD_DEEP or not deep and tr.deepAt and tn - tr.deepAt < 0.5 then
        if tn - (tr.told or tr.at) > 3.0 then tr.told = tn; saySoft(T("场景载入中", "LOADING THE AREA"), "", 2.0) end
        return
    end
    if deep then out("!! 横版：等了 %.0f 秒，脚下还是低 %.0f 厘米，照样放开", tn - tr.at, z - hit.Z) end
    if hit then p1:K2_SetActorLocation({ X = a.X, Y = a.Y, Z = hit.Z + (G.capsuleSize(p1) or 90.0) + 5.0 }, false, {}, true)
    else out("!! 横版：等了 %.0f 秒还没探到地面，照样放开", tn - tr.at) end
    G.unfreezePawn(p1, tr.inv, "横版换场景")
    if ROY.attrRefresh and P then pcall(ROY.attrRefresh, "横版进场", true) end
    if not tr.back and not tr.sc.side then heal(S.refill and 1.0 or SD.HEAL); if P then P.refill() end end
    lockBells(true)
    chestPut(p1)
    out("横版：到了 %s，等了 %.1f 秒，先读了 %d 种怪，地面差 %s 厘米", tr.sc.name, tn - tr.at, tr.kinds, hit and string.format("%.0f", hit.Z - z) or "?")
    S.refill, S.trans, S.cam_ = false, nil, {}
    G.screenTint(1.0, 0.0, 0.5, { 0.0, 0.0, 0.0 }, false)
    arrive(tr.sc, tr.back)
end
-- 血见底（有命数的关卡）：丢一条命，补满、短暂无敌；没命了从这个场景重来
local function down(p1)
    if not S or S.trans or S.done or SD.net then return end
    S.downs, S.lives = S.downs + 1, S.lives - 1
    out("横版：倒下，剩 %d 条命", S.lives)
    if S.lives > 0 then
        invul(p1, true, "横版：倒下后无敌")
        G.screenTint(0.45, 0.0, 0.6, { 0.5, 0.0, 0.0 }, false)
        say(T("倒下", "DOWN"), string.format(T("剩余 %d 命", "%d LEFT"), S.lives), 2.0)
    else
        S.cont, S.lives, S.refill = S.cont + 1, SD.LIVES, true
        say(T("败北", "DEFEATED"), T("从本场景重新开始", "Back to the start of this area"), 3.0)
        S.back = nil
        transit(S.route[#S.route], "败北", true)
    end
end
-- 联机：谁倒下都算在共用的命里（房主算），没命了两个人一起从这个场景重来
function SD.teamDown(who)
    if not S or S.done then return end
    S.downs, S.lives = S.downs + 1, S.lives - 1
    out("横版：%s 倒下，剩 %d 条命", tostring(who), S.lives)
    if S.lives > 0 or S.trans then S.lives = math.max(1, S.lives); sync(); return end
    S.cont, S.lives, S.refill, S.back = S.cont + 1, SD.LIVES, true, nil
    say(T("败北", "DEFEATED"), T("从本场景重新开始", "Back to the start of this area"), 3.0)
    transit(S.route[#S.route], "败北", true)
end

-- 电影镜头能单独设"多近的东西不画"：镜头和路之间的树干、石头、枝叶直接看不见（12-26 在溪谷里试过；普通镜头没有这一项，控制台命令在正式版不生效）
local function mkCam(p1)
    local cam, cine
    pcall(function()
        local cls, l = StaticFindObject("/Script/CinematicCamera.CineCameraActor"), loc(p1)
        local a = G.world():SpawnActor(cls, { X = l.X, Y = l.Y, Z = l.Z + 200.0 }, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 })
        if valid(a) then
            cam = a
            a.CameraComponent.FocusSettings.FocusMethod = 0      -- 不要景深虚化
            a.CameraComponent.bOverride_CustomNearClippingPlane = true
            cine = true
        end
    end)
    if not cine then
        if valid(cam) then pcall(function() cam:K2_DestroyActor() end) end
        out("!! 横版：电影镜头建不起来，用普通镜头（近处的东西会挡住）")
        cam = G.camCreate(p1, nil, nil, "横版镜头")
    end
    if not valid(cam) then return nil end
    local ok, e = pcall(function() local c = cam.CameraComponent; c.bConstrainAspectRatio = false; c:SetFieldOfView(C.FOV) end)
    if not ok then out("!! 横版：镜头视野设不了：%s", tostring(e)) end
    return cam, cine
end
function SD.mobDead(m)
    if not S or not m.q then return end
    if m.q.first and S.p2 and valid(m.a) then local l = loc(m.a); if l then S.p2.x, S.p2.y = l.X, l.Y end end
    if m.q.drop then drop(m.q.drop) end
end
function SD.start(id, resume)
    local ok, why = SD.can()
    if not ok then say(T("无法开始", "CAN'T START"), why); return false end
    local p1, pc = G.getP1(), G.getP1PC()
    clearMobs("开始横版")
    local cam, cine = mkCam(p1)
    if not valid(cam) then out("!! 横版：镜头建不起来"); say(T("无法开始", "CAN'T START"), T("镜头创建失败", "NO CAMERA")); return false end
    local lv = o.LEVELS[id or "arena"]
    S = { cam = cam, cine = cine, cam_ = {}, p1Addr = p1:GetAddress(), lv = lv, L = laneOf({}, lv), b = { lo = -SD.LEN, hi = SD.LEN }, at = clock(), last = clock(), frames = 0, dir = 1, level0 = TT.level, seen = {}, summons = {}, used = {}, dropped = {} }
    S.resume = resume
    SD.on, errs = true, {}
    TT.place, TT.quiet = SD.place, not lv.arena
    if not lv.arena then
        TT.free, TT.onDown = true, down
        if not resume then tourEnter(lv.id) end
        if lv.gate and P then P.D.open[lv.id] = true end      -- 隐藏的一关：进去过才在路线图上画出来
        TT.noLoot = true
        TT.onDead = SD.mobDead
    end
    lookInput(pc, false)
    SD.restart()
    if not S.trans then G.camView(pc, cam, 0.0) end
    local me = S
    o.loop("横版", function() return S == me end, function() SD.frame() end, { travel = "skip", err = function(er) guard("主循环", error, er) end })
    return true
end
-- world = false：正在换世界，不碰场上的东西
function SD.stop(why, world)
    local me = S
    if not me then return end
    signsDrop()
    tagsDrop()
    hudDrop()
    chestDrop(world)
    if world ~= false and not me.lv.arena then lockBells(false) end
    if me.invAt and world ~= false then invul(G.getP1(), false, "横版结束") end
    TT.noLoot = nil
    S, SD.on, TT.place, TT.quiet, TT.free, TT.onDown, TT.onDead, TT.level = nil, false, nil, nil, nil, nil, nil, me.level0
    out("横版：结束（%s）", tostring(why))
    if world == false then return end
    local pc, p1 = G.getP1PC(), G.getP1()
    if me.trans then
        if me.trans.phase == "load" and valid(p1) then G.unfreezePawn(p1, me.trans.inv, "横版结束") end
        G.blackout(false)
    end
    if valid(pc) then lookInput(pc, true); if valid(p1) then G.camView(pc, p1, 0.0) end end
    if valid(me.cam) then pcall(function() me.cam:K2_DestroyActor() end) end
end

-- 整张地图的关卡：不在临时存档里就先切过去，读完自动开始。resume = 接着上次的场景打
function SD.play(id, resume)
    local lv = o.LEVELS[id]
    if S then SD.stop("换关卡") end
    local run = resume and P and P.D.run or nil
    if run and (run.lv ~= id or not lv.scenes[run.sc]) then run = nil end
    if run then SD.hard = tonumber(run.hard) or SD.hard end
    if not SD.net and o.matchOn and o.matchOn() then say(T("房间对局进行中", "A MATCH IS RUNNING IN YOUR ROOM")); return false end
    if TT.ready() then
        if P and not SD.char then say(T("请先返回自己的存档", "RETURN TO YOUR SAVE FIRST")); return false end
        if lv.level and SD.level ~= lv.level then return SD.travel(id, run) end
        return SD.start(id, run)
    end
    local L = laneOf(lv.scenes[run and run.sc or lv.first], lv)
    local x, y = C.toWorld(L, SD.IN_AT, 0.0)
    if not TT.enter({ name = T(lv.name, lv.en), pos = { level = lv.level, X = x, Y = y, Z = C.zAt(L, SD.IN_AT) + 20.0, yaw = C.yawAt(L, SD.IN_AT) }, mutate = P and P.mutate, onLoaded = function() out("横版：地图读完了") end }) then return false end
    SD.char, SD.level = true, lv.level
    SD.solo, SD.quit = SD.net == nil, nil
    SD.pending = { id = id, run = run }
    return true
end
-- 12-28 用户：单人横版是等人时的填充玩法，房间里别的玩法一开始就让位（没存的进度丢了没关系）
SD.UI_WAIT, SD.QUIT_RETRY = 20, 10      -- 过场 / 菜单 / 铃铛界面开着时读档会崩：最多等几秒 / 没切成隔几秒再试
function SD.soloOn() return SD.solo == true and TT.trial() == true end      -- 人在单人横版的临时存档里（联机那局的不算）
function SD.leaveSolo(why)      -- 收掉单人横版、切回自己的存档。true = 正在切（还在加载时先记着，之后每秒再试）
    if not SD.soloOn() then return false end
    if not SD.quit then
        SD.quit = { at = clock(), why = why }
        out("横版：让位给房间里的对局（%s）", tostring(why))
        if S then SD.stop("让位：" .. tostring(why)) end
    end
    local q, p = SD.quit, SD.pending
    if ST.travel or not TT.ready() or not valid(G.getP1()) then return true end
    if p and p.addr and G.getP1():GetAddress() == p.addr and clock() - p.t0 <= 90 then return true end      -- 正在去下一张图
    if ROY.uiBusy and ROY.uiBusy() and clock() - q.at < SD.UI_WAIT then return true end
    if q.tried and clock() - q.tried < SD.QUIT_RETRY then return true end
    q.tried, SD.pending = clock(), nil
    TT.leave()
    return true
end
-- 传送：基础包的 G.travelTo 只认地图表里的关卡（防联机对手乱报关卡名）；竹林古屋原版靠剧情进、不在表里，关卡表写 raw = true 的直接调游戏那个函数
function SD.teleport(lv, pos, yaw)
    if not lv.raw then return G.travelTo(lv.level, pos, yaw, 0.0) end
    local sub = FindFirstOf("PBZSaveLoadSubsystem")
    if not G.valid(sub) then return false, "找不到 PBZSaveLoadSubsystem" end
    local h = math.rad(yaw) / 2
    sub:TeleportTo(FName(lv.level), { Rotation = { X = 0.0, Y = 0.0, Z = math.sin(h), W = math.cos(h) }, Translation = pos, Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 } }, FName(""))
    return true
end
-- 已经在横版的号里，换到另一张地图的大关卡：走游戏自己的传送（12-26 实测：溪谷 → 庞镇约 30 秒，临时存档、收集都还在）
function SD.travel(id, run)
    local lv = o.LEVELS[id]
    local L = laneOf(lv.scenes[run and run.sc or lv.first], lv)
    local x, y = C.toWorld(L, SD.IN_AT, 0.0)
    if S then SD.stop("换大关卡") end
    clearMobs("换大关卡")
    local ok, r, e = pcall(SD.teleport, lv, { X = x, Y = y, Z = C.zAt(L, SD.IN_AT) + 20.0 }, C.yawAt(L, SD.IN_AT))
    if not (ok and r) then out("!! 横版：传送去 %s 没成：%s", lv.name, tostring(e or r)); say(T("传送失败", "TRAVEL FAILED"), T("请再试一次", "Please try again")); return false end
    rawset(_G, "PBZ_TRAVEL_UNTIL", os.time() + 45)      -- 加载期间基础包别报"驱动停摆"
    say(T(lv.name, lv.en), T("启程", "On the way"), 4.0)
    out("横版：传送去 %s", lv.name)
    SD.pending = { id = id, run = run, from = SD.level, addr = G.getP1():GetAddress(), t0 = clock() }
    SD.level = lv.level
    return true
end
function TT.onStep()
    local p = SD.pending
    if not p then
        if not TT.trial() then SD.solo, SD.quit = nil, nil; if SD.char then SD.char, SD.level = nil, nil end end
        return
    end
    if SD.quit and TT.trial() then return end      -- 要让位了：到了新地图也不开始，等 SD.leaveSolo 切回去
    if not TT.trial() then SD.pending = nil; return end      -- 没切成，还在自己的存档里
    if not (TT.ready() and valid(G.getP1()) and valid(G.getP1PC())) or ST.travel then p.at = nil; return end
    if p.addr then      -- 传送：等换成新角色才算到；90 秒没到就算了
        if G.getP1():GetAddress() == p.addr then
            if clock() - p.t0 > 90 then SD.pending, SD.level = nil, p.from; out("!! 横版：传送一直没走") end
            return
        end
        p.addr = nil
    end
    p.at = p.at or clock()
    if clock() - p.at < 1.0 then return end      -- 角色刚出来，稳一秒
    if rawget(_G, "PBZ_TRAVEL_UNTIL") then rawset(_G, "PBZ_TRAVEL_UNTIL", nil) end
    SD.pending = nil
    SD.start(p.id, p.run)
end

-- ---------------------------------------------------------------- 一波波推进
local function spawnStage(d)
    local list = {}
    local duo = SD.net and SD.net.duo()
    local two = phase2(d)
    S.p2 = nil
    local function add(rec, kind, m)
        local x, y = C.toWorld(S.L, m[1], m[2])
        local elite = kind == "mob" and m[4] == "E"
        local id = (elite or kind == "boss") and S.sc.id and dropId(S.sc, elite and "elite" or "boss") or nil
        if m.add then id = nil end
        S.waveDrop = LOOT[id or ""] and id or S.waveDrop
        if m.first then id = nil end      -- 还有二阶段：东西等二阶段倒了再掉
        local hp = elite and SD.ELITE_HP or (kind == "boss" or m.escort) and m[4] or nil
        if duo then hp = (hp or 1) * (kind == "boss" and SD.DUO.HP_BOSS or SD.DUO.HP_MOB) end
        list[#list + 1] = { rec = rec, kind = kind, x = x, y = y, z = C.zAt(S.L, m[1]), ex = { elite = elite, hp = hp, drop = LOOT[id or ""] and id or nil, first = m.first, after = m.after, clear = m.clear, off = m.off } }
    end
    S.waveDrop = nil
    if d.boss then
        local b, k = d.boss, #list + 1
        add(bossRec(b[3]), "boss", two and { b[1], b[2], b[3], (b[4] or 1) * SD.PHASE_HP, first = true } or b)
        local esc = escortOf(d)      -- 随从排在二阶段前面：名单里夹在中间的那几只也倒了，二阶段才出
        for i, r in ipairs(esc) do
            local at = SD.ESCORT_AT[i] or { 0.0, 0.0 }
            local s = b[1] + at[1]
            local wi, wo = C.widthAt(S.L, s, SD.half)
            add(r, "mob", { s, C.clampN(b[2] + at[2], 50 - wo, wi - 50), nil, SD.ESCORT_HP, escort = true })
        end
        for i, r in ipairs(two or {}) do      -- 二阶段：一阶段倒下的地方出；玉琮三只一起上，前后错开
            add(r, "boss", { b[1], b[2], nil, (b[4] or 1) * (#two > 1 and SD.PHASE_HP3 or SD.PHASE_HP), after = k, clear = #esc > 0 or nil, off = SD.PHASE_OFF[i] or 0, add = i > 1 })
        end
        for i, r in ipairs(mates2(d, two)) do      -- 红衣女剑客：一起出，站旁边
            add(r, "boss", { b[1], b[2], nil, (b[4] or 1) * SD.PHASE_HP, after = k, clear = #esc > 0 or nil, off = SD.PHASE_OFF[i + 1] or 0, add = true })
        end
        for _, b in ipairs(d.more or {}) do add(bossRec(b[3]), "boss", { b[1], b[2], b[3], b[4], add = true }) end      -- 一起上的几只算一份掉落
    end
    local pool = {}
    for _, r in ipairs(o.TIER.mobs(1) or {}) do if r.path then pool[#pool + 1] = r end end
    local mobs = d.mobs or {}
    if duo then mobs = SD.duoMobs(d) end
    for i, m in ipairs(mobs) do
        local rec = m[3] and mobRec(m[3]) or pool[(S.pick + i % 2) % #pool + 1]      -- 没指定的一波两种，免得读蓝图卡太多次
        if not rec then out("!! 横版：名单里没有 %s", tostring(m[3])); rec = pool[1] end
        add(rec, "mob", m)
    end
    S.pick = S.pick + 2
    if SD.net then SD.net.begin(list, TT.level + (duo and SD.DUO.LV or 0)); return end
    for _, q in ipairs(list) do
        if q.ex.after then S.p2 = S.p2 or {}; S.p2[#S.p2 + 1] = q else TT.spawnAt(q.rec, q.kind, q.x, q.y, q.z, q.ex) end
    end
end
-- 单人：一阶段清完了，二阶段上（双人走登楼那套，房主的名单里自己接着刷）
local function nextPhase()
    local t = S.p2
    if not t then return false end
    S.p2 = nil
    for _, q in ipairs(t) do
        local x, y, z = SD.place(t.x or q.x, t.y or q.y, nil, q.ex.off)
        TT.spawnAt(q.rec, q.kind, x, y, z, q.ex)
    end
    out("横版：二阶段，%s 等 %d 只", tostring(t[1].rec.name), #t)
    return true
end
-- 双人时这一波的小怪：普通波按比例多出几只（照抄不是精英的，左右错开），单 Boss 的场另带两只；几只 Boss 一起上的不加
function SD.duoMobs(d)
    local t, plain = {}, {}
    for i, m in ipairs(d.mobs or {}) do t[i] = m; if m[4] ~= "E" and m[3] then plain[#plain + 1] = m end end
    local n = math.ceil(#t * SD.DUO.MOBS) - #t
    if d.boss then
        if d.more or #escortOf(d) > 0 then return t end      -- 自己带着一帮的 Boss 不再加
        n = SD.DUO.ADDS
        for _, w in ipairs(S.sc.waves) do for _, m in ipairs(w.mobs or {}) do if #plain == 0 and m[4] ~= "E" and m[3] then plain[1] = m end end end
        if #plain == 0 then for _, w in ipairs(S.lv.scenes[S.lv.first].waves) do for _, m in ipairs(w.mobs or {}) do if #plain == 0 and m[4] ~= "E" and m[3] then plain[1] = m end end end end
        for k = 1, #plain > 0 and n or 0 do t[#t + 1] = { d.boss[1] + (k == 1 and 260.0 or -900.0), k == 1 and 110.0 or -90.0, plain[1][3] } end
        return t
    end
    for k = 1, #plain > 0 and n or 0 do
        local m = plain[(k - 1) % #plain + 1]
        t[#t + 1] = { m[1] + 130.0 * (k % 2 == 1 and 1 or -1), m[2] > 0 and m[2] - 130.0 or m[2] + 130.0, m[3] }
    end
    return t
end
function SD.enterStage(i)
    local d = S.sc.waves[i]
    S.stage, S.wait = i, false
    S.b = { lo = d.lo, hi = d.hi }
    spawnStage(d)
    sync()
    out("横版：%s 第 %d 段，%.0f 到 %.0f 米", S.sc.name, i, d.lo / 100, d.hi / 100)
end
function SD.restart()
    if not S then return false end
    clearMobs("横版从头开始")
    signsDrop()
    S.pick, S.runAt, S.done, S.exit = S.pick or 0, clock(), false, false
    S.stat = { atk = 0, bad0 = 0, bad1 = 0, turned = 0, push = 0, mobPush = 0, cut = 0 }      -- 每遍重新数，两档朝向好对比
    S.lives, S.downs, S.cont, S.route, S.refill, S.hurt, S.hp0 = SD.LIVES, 0, 0, {}, true, 0.0, nil
    S.used, S.dropped, S.back, S.world = {}, {}, nil, nil
    chestDrop()
    tagsDrop()
    if not S.lv.arena then
        if S.trans and S.trans.phase == "load" then G.unfreezePawn(G.getP1(), S.trans.inv, "横版从头开始") end
        local r = S.resume
        S.resume = nil
        if r then
            S.lives, S.downs, S.cont, S.runAt, S.hurt = r.lives, r.downs, r.cont, clock() - r.sec, r.hurt or 0.0
            for i = 1, #r.route - 1 do S.route[i] = r.route[i] end
        end
        transit(r and r.sc or S.lv.first, r and "接着打" or "从头开始")
        return true
    end
    S.sc = S.lv.scenes[S.lv.first]
    S.L = laneOf(S.sc, S.lv)
    putPlayer(G.getP1(), S.sc.start, 0.0, "从头开始")
    arrive(S.sc)
    return true
end
-- 重打本场景 = 这一场不算：命数、倒下次数、受伤退回刚进来的样子（12-28 用户：不补命又不清受伤的话纯亏）。败北过的照样是败北过
function SD.again()
    if not (S and S.sc and not S.trans and not S.done) then return false end
    local e = S.enter
    if e then S.lives, S.downs, S.hurt = e.lives, e.downs, e.hurt end
    S.refill, S.back = true, nil
    transit(S.route[#S.route], "重打本场景", true)
    return true
end
function SD.jump(id) if S and S.lv.scenes[id] and not S.trans then S.done = false; transit(id, "跳场景"); return true end return false end      -- 开发测试
-- 岔路牌：里侧一个、外侧一个
openExit = function()
    local nx = S.sc.next
    S.exit, S.exitAt, S.b, S.stage = true, clock(), { lo = 0.0, hi = S.L.len }, nil
    local s = S.L.len - SD.SIGN_BACK
    S.signs = {}
    for i, id in ipairs(nx) do
        local n = S.lv.scenes[id]
        local t = #nx == 1 and 0.0 or i == 1 and 150.0 or -150.0
        local x, y = C.toWorld(S.L, s, t)
        S.signs[i] = { text = #nx == 1 and T(n.name, n.en) .. " →" or (i == 1 and "↗ " or "↘ ") .. T(n.tag or n.name, n.tagEn or n.en) .. (P and leftText(S.lv, id) or ""), pos = { X = x, Y = y, Z = C.zAt(S.L, s) + (i == 1 and 260.0 or 130.0) } }
    end
    if #nx == 1 then saySoft(T("前进 →", "GO →"), "", 2.5)
    else saySoft(T("前方岔路", "FORK AHEAD"), T("靠里走上路，靠外走下路", "Far side: upper path. Near side: lower path."), 4.0) end
    out("横版：%s 打完，出口开了（%d 条路）", S.sc.name, #nx)
    sync()
end
local function worldExit()      -- 过关后：通往下一大关的牌子（两块 = 岔路）
    local nx = {}
    for _, id in ipairs(S.sc.secret and { S.sc.secret } or S.lv.next or {}) do if o.LEVELS[id] then nx[#nx + 1] = id end end
    if tour() then tour().to = nx end
    if #nx == 0 or S.lv.arena then return end
    S.world = nx
    S.signs = {}
    local s = S.L.len - SD.SIGN_BACK
    for i, id in ipairs(nx) do
        local n = o.LEVELS[id]
        local x, y = C.toWorld(S.L, s, #nx == 1 and 0.0 or i == 1 and 150.0 or -150.0)
        local text = n.gate and string.format(T("%s · 英雄帖 %d / %d", "%s: INVITATIONS %d / %d"), T(n.name, n.en), math.min(letters(), n.gate), n.gate) or T("下一关：" .. n.name, "NEXT: " .. n.en)
        S.signs[i] = { text = (#nx == 1 and "" or i == 1 and "↗ " or "↘ ") .. text .. (#nx == 1 and " →" or ""), pos = { X = x, Y = y, Z = C.zAt(S.L, s) + (i == 1 and 260.0 or 130.0) } }
    end
end
-- 评价（12-28 用户）：败北过 C；倒下 2 次 B、1 次 A；没倒下 S，整关受伤合计不到半条血 SS，一下没挨 SSS。双人共用命数，受伤各算各的
SD.RANKS, SD.HURT_SS = { "SSS", "SS", "S", "A", "B", "C" }, 0.5
local function better(a, b) for _, r in ipairs(SD.RANKS) do if r == a then return true elseif r == b then return false end end return false end
function SD.rankOf(downs, cont, hurt)
    if cont > 0 then return "C" elseif downs > 0 then return downs == 1 and "A" or "B" end
    return hurt < 0.001 and "SSS" or hurt <= SD.HURT_SS and "SS" or "S"
end
-- 受伤 = 每次掉血占血上限的几成，整关加起来。只算挨打（通用被动记的那一下）：自己耗血的招、换装备血上限变了不算；没挂上那个钩子就掉血都算
local function hurtStep(p1)
    local hp, top = tonumber((G.attrOf(p1, "Health"))), tonumber((G.attrOf(p1, "Health_Max")))
    if not (hp and top and top > 0) then return end
    local was = S.hp0
    S.hp0 = { hp, top }
    if not was or was[2] ~= top or hp >= was[1] - 0.05 then return end
    if G.takenOn and G.takenOn() and not G.takenLast(p1, 0.5) then return end
    S.hurt = S.hurt + (was[1] - math.max(0, hp)) / top
end
local function finish()
    local sec = clock() - S.runAt
    S.stage, S.done, S.exitAt = nil, true, clock()
    S.b = S.L.len and { lo = 0.0, hi = S.L.len } or { lo = -SD.LEN, hi = SD.LEN }
    if S.lv.arena then saySoft(T("过关", "STAGE CLEAR"), string.format(T("用时 %d 秒", "%d s"), math.floor(sec)), 5.0)
    else
        local rank = SD.rankOf(S.downs, S.cont, S.hurt)
        SD.last = { rank = rank, sec = sec, downs = S.downs, cont = S.cont, hurt = S.hurt }
        if P then
            local old = P.D.clear[S.lv.id]
            local keep = old and better(old.rank, rank)
            P.D.clear[S.lv.id] = { rank = keep and old.rank or rank, sec = math.min(old and old.sec > 0 and old.sec or sec, sec), n = (old and old.n or 0) + 1 }
            P.D.open[S.lv.id] = true      -- 跟着房主打通的、自己还没开放的关：以后自己也能选
            if S.sc.secret then P.D.open[S.sc.secret], P.D.open[S.lv.id .. "_" .. S.sc.secret] = true, true      -- 走通的暗路：以后路线图上画出来
            else for _, nx in ipairs(S.lv.next or {}) do if not o.LEVELS[nx].gate then P.D.open[nx] = true end end end
        end
        sayClear(string.format(T("过关 · %s", "STAGE CLEAR: %s"), rank), string.format(T("用时 %d:%02d · 倒下 %d 次 · 受伤 %.0f%%", "%d:%02d, down %d, damage taken %.0f%%"), math.floor(sec / 60), math.floor(sec % 60), S.downs, math.ceil(S.hurt * 100)))
    end
    worldExit()
    if not S.lv.arena then saveRun("过关") end
    sync()
    out("横版：过关，用时 %.0f 秒，倒下 %d 次、重来 %d 次，受伤 %.1f%%，路线 %s", sec, S.downs, S.cont, S.hurt * 100, table.concat(S.route, " → "))
end
-- 走出去了没有，选了哪条（1 靠里 / 2 靠外）。要正往右推才算：最后一只常常就倒在出口上，不然牌子还没看到就被带走
local function goWay(n, s, t, tn)
    local here = s >= S.L.len - SD.EXIT
    local i = here and S.pushDir == 1 and tn - (S.pushAt or -1e9) <= 0.2 and (n == 1 and 1 or t > SD.PICK and 1 or t < -SD.PICK and 2) or nil
    if not SD.net then return i end
    return SD.net.way(here, i, function() hint(tn) end)
end
function SD.exitGap(l) return S and S.L.len and S.L.len - SD.EXIT - C.toLane(S.L, l) or 0 end      -- 那个人离出口还差多远（负 = 到了）
local function nextLevel(id)
    local n = o.LEVELS[id]
    if n.gate and letters() < n.gate and not (P and P.D.open[id]) then
        if clock() - (S.gateAt or -1e9) >= SD.HINT_SEC then S.gateAt = clock(); say(T("英雄帖不足", "NOT ENOUGH INVITATIONS"), string.format("%d / %d", letters(), n.gate), 2.5) end
        return
    end
    if SD.net then SD.net.level(id) else SD.play(id) end
end
-- 这一波清完了：放开往前 / 开出口 / 过关
local function waveDone()
    if nextPhase() then return end
    for _, a in ipairs(S.summons) do if valid(a) then pcall(function() a:K2_DestroyActor() end) end end
    S.summons = {}
    if S.waveDrop then drop(S.waveDrop); S.waveDrop = nil end      -- 该掉的那只自己不见了也照给
    local nx = S.sc.waves[S.stage + 1]
    if nx then
        S.wait, S.b = true, { lo = S.L.len and 0.0 or S.b.lo, hi = nx.hi }      -- 左边也放开：能回头进小岔路
        saySoft(T("前进 →", "GO →"), "", 2.5)
        out("横版：第 %d 段打完，放开到 %.0f 米", S.stage, nx.hi / 100)
        sync()
    elseif S.sc.side then
        S.stage, S.b = nil, { lo = 0.0, hi = S.L.len }
        saySoft(T("前进 →", "GO →"), T("取走宝箱，向右返回主路", "Take the chest, then head right to go back"), 3.0)
        sync()
    elseif S.sc.next then openExit()
    else finish() end
end
local function stageStep(s, t)
    local tn = clock()
    if S.done then
        if not S.world or tn - S.exitAt < SD.EXIT_HOLD then return end
        local i = goWay(#S.world, s, t, tn)
        if i then nextLevel(S.world[i]) end
        return
    end
    if S.sc.side and S.stage == nil then      -- 小岔路打完：往右走出去，回到原处
        if goWay(1, s, t, tn) then
            local bk = S.back
            S.back = nil
            if bk then transit(bk.sc.id, "回到主路", false, bk) end
        end
        return
    end
    if S.exit then
        if tn - S.exitAt < SD.EXIT_HOLD then return end      -- 要过一会才算
        local nx = S.sc.next
        local i = goWay(#nx, s, t, tn)
        if i then transit(nx[i], #nx == 1 and "前进" or i == 1 and "上路" or "下路") end
        return
    end
    if not S.stage or guest() then return end      -- 队友那台：第几波、清没清完都听房主的（SD.follow）
    if S.wait then
        if SD.net then s = SD.net.lead(s) end      -- 谁先走到都算；人没到齐先不开打
        if s and s >= S.sc.waves[S.stage + 1].go then SD.enterStage(S.stage + 1) end
        return
    end
    if left() == 0 then waveDone() end
end
-- 房主现在的样子（发给队友）/ 队友照着走
function SD.phase()
    if not S or S.trans or not S.sc then return "t", 0 end
    if S.done then return "d", 0 elseif S.exit then return "e", 0 elseif S.stage == nil then return "s", 0 end
    return S.wait and "g" or "f", S.stage
end
function SD.follow(st)
    if not S or S.trans or S.lv.id ~= st.lv then return end
    S.lives, S.downs, S.cont = st.lives, st.downs, st.cont
    if S.seq == nil and S.sc and S.sc.id == st.sc and not st.back then S.seq = st.seq end
    local sc = S.lv.scenes[st.sc]
    if S.seq ~= st.seq then
        if not sc then return end
        if st.again then
            S.refill, S.back = true, nil
            local e = S.enter
            if e and st.cont <= e.cont then S.hurt = e.hurt; say(T("重打本场景", "RETRYING"), "", 2.0)      -- 房主点的重打：我的受伤也退回去
            else say(T("败北", "DEFEATED"), T("从本场景重新开始", "Back to the start of this area"), 3.0) end
        end
        local bk
        if st.back then
            bk = S.back and S.back.sc == sc and S.back or { sc = sc, stage = st.stage, wait = true, b = { lo = 0.0, hi = 1e9 }, s = SD.IN_AT }
            S.back = nil
        elseif S.sc then
            for i, d in ipairs(S.sc.doors or {}) do
                if d.to == st.sc then
                    S.used[S.sc.id .. "." .. i] = true
                    if not d.secret then S.back = { sc = S.sc, stage = S.stage, wait = S.wait, exit = S.exit, b = S.b, s = d.s } end
                end
            end
        end
        S.seq = st.seq
        transit(st.sc, "跟房主", st.again and S.route[#S.route] == st.sc, bk)
        return
    end
    local ph, k = SD.phase()
    if ph == st.ph and k == st.stage then return end
    if st.ph == "f" and sc.waves[st.stage] and (k ~= st.stage or ph == "g") then SD.enterStage(st.stage)
    elseif st.ph == "g" and ph == "f" and k == st.stage then waveDone()
    elseif st.ph == "g" and ph == "g" and k < st.stage then S.stage = st.stage; S.b = { lo = 0.0, hi = sc.waves[st.stage + 1] and sc.waves[st.stage + 1].hi or S.L.len }
    elseif (st.ph == "e" or st.ph == "s" or st.ph == "d") and (ph == "f" or ph == "g") then S.stage = #sc.waves; waveDone() end
end
function SD.busyFight() return S ~= nil and not S.trans and S.stage ~= nil and S.stage > 0 and not S.wait and not S.exit and not S.done end
-- 地图自带的怪：路附近的直接删（临时存档，不算击杀、没有掉落）；我们的怪召出来的留着，这一波打完再删
local function summoned(ch)
    for _, k in ipairs({ "GetInstigator", "GetOwner" }) do
        local ok, w = pcall(function() return ch[k](ch) end)
        if ok and valid(w) then for _, m in ipairs(live()) do if same(m.a, w) then return true end end end
    end
    local ok, age = pcall(function() return tonumber(ch:GetGameTimeSinceCreation()) end)
    if not (ok and age and age <= SD.SUMMON_AGE) then return false end
    local l = loc(ch)
    for _, m in ipairs(live()) do
        local q = valid(m.a) and loc(m.a)
        if l and q and (q.X - l.X) ^ 2 + (q.Y - l.Y) ^ 2 < SD.SUMMON_R ^ 2 then return true end
    end
    return false
end
local function sweep(a)
    local E = TT.engine()
    if S.lv.arena or type(FindAllOf) ~= "function" or not (E and E.isOurs) then return end
    local n, names = 0, {}
    for _, ch in pairs(FindAllOf("PBZCharacter_NPC") or {}) do
        if valid(ch) then
            local addr = ch:GetAddress()
            if not S.seen[addr] then
                local l = loc(ch)
                local cn = select(2, pcall(function() return ch:GetClass():GetFName():ToString() end))
                if E.isOurs(addr) or not tostring(cn):find("^BP_Monster_") then S.seen[addr] = true
                elseif l and (l.X - a.X) ^ 2 + (l.Y - a.Y) ^ 2 < SD.SWEEP_R ^ 2 then
                    if summoned(ch) then TT.stripLoot(ch); S.seen[addr] = true; S.summons[#S.summons + 1] = ch
                    elseif pcall(function() ch:K2_DestroyActor() end) then n = n + 1; names[#names + 1] = tostring(cn) end
                end
            end
        end
    end
    if n > 0 then out("横版：删掉地图自带的怪 %d 只：%s", n, table.concat(names, "，")) end
end
-- 路边的杂物堆 / 原版宝箱：捡了按原版的表给东西（有的带概率），横版的产出全是固定的 → 走近的藏掉、关碰撞（一次扫一类，轮着来，跟着加载慢慢补）
local function hush(a)
    if S.lv.arena or type(FindAllOf) ~= "function" then return end
    local n = 0
    S.hushI = (S.hushI or 0) % #SD.HUSH + 1
    for _, b in pairs(FindAllOf(SD.HUSH[S.hushI]) or {}) do
        if valid(b) then
            local addr, l = b:GetAddress(), loc(b)
            if not S.seen[addr] and l and (l.X - a.X) ^ 2 + (l.Y - a.Y) ^ 2 < SD.HUSH_R ^ 2 then
                S.seen[addr] = true
                if pcall(function() b:SetActorEnableCollision(false); b:SetActorHiddenInGame(true) end) then n = n + 1 end
            end
        end
    end
    if n > 0 then out("横版：收起原版的杂物 / 宝箱 %d 个", n) end
end
-- 场地测试刷怪落点：收进路里（面板上另外刷的、空壳换点重刷的）
-- tries：第几次重刷，前后挪开、慢慢抬高（舞狮馆门前那种落点被挡住，刷出来没血）
function SD.place(x, y, tries, off)
    if not S then return x, y end
    local s, t = C.toLane(S.L, { X = x, Y = y })
    s = s + (off or 0)
    if tries then s, t = s + (tries % 2 == 0 and -1 or 1) * tries * 220, 0.0 end
    s = C.clampN(s, S.b.lo + 100, S.b.hi - 100)
    local wi, wo = C.widthAt(S.L, s, SD.half)
    x, y = C.toWorld(S.L, s, C.clampN(t, 50 - wo, wi - 50))
    return x, y, C.zAt(S.L, s) + (tries or 0) * 60.0
end

-- ---------------------------------------------------------------- 每帧
local function shove(a, l, d) a:K2_SetActorLocation({ X = l.X + d.X, Y = l.Y + d.Y, Z = l.Z }, true, {}, false) end      -- 带碰撞挪
-- 模组刷的 Boss 没有刷怪点：四个灭法之法绕着刷怪点飞，没有就沿直线飞走 → 写成这一波的中间，半径收进这一段（同登楼 / 里武林）
local function homeStep(m, l)
    local f = G.LO and G.LO.spawnHome
    if m.homed or m.kind ~= "boss" or not f then return end
    m.home = m.home or {}
    local s = C.toLane(S.L, l)
    m.homeAt = m.homeAt or (function() local c = C.clampN(s, S.b.lo + SD.HOME_R, math.max(S.b.lo + SD.HOME_R, S.b.hi - SD.HOME_R)); local x, y = C.toWorld(S.L, c, 0.0); return { X = x, Y = y, Z = C.zAt(S.L, c) } end)()
    local note, err = f(m.home, m.a, m.rec.path, m.homeAt, SD.HOME_R, clock())
    m.homed = m.home.homed
    if note then out("%s横版：%s %s", err and "!! " or "", tostring(m.rec.name), note) end
end
-- 刷出来几秒了还没动手、人却停在半空（一阶段正抓着人时倒下，二阶段刷在尸体上头，飞着不下来）：放回地面
local function stuckStep(m, l, s, me, tn)
    if m.kind ~= "boss" or not m.fought then return end
    local k = m.stuckAt
    if not k or (l.X - k.X) ^ 2 + (l.Y - k.Y) ^ 2 > 60 ^ 2 or math.abs(s - me) < SD.STUCK_FAR or (G.montageOf(m.a) or "") ~= "" then m.stuckAt = { X = l.X, Y = l.Y, at = tn }; return end
    if tn - k.at < SD.STUCK_SEC then return end
    m.stuckAt = nil
    local to = me + (s > me and 1 or -1) * SD.STUCK_TO
    local x, y = C.toWorld(S.L, to, 0.0)
    local z
    x, y, z = SD.place(x, y)
    out("横版：%s 在 %.0f 米处卡住了，挪到你旁边", tostring(m.rec.name), s / 100)
    pcall(function() m.a:K2_SetActorLocation({ X = x, Y = y, Z = z + (G.capsuleSize(m.a) or 90.0) + 5.0 }, false, {}, true) end)
end
local function rouseStep(m, tn)
    m.rouseAt = m.rouseAt or tn
    if m.fought or m.roused or m.kind ~= "boss" or not G.looseTag or tn - m.rouseAt < SD.ROUSE_SEC then return end
    m.roused = true
    local E = TT.engine()
    if E and select(2, pcall(E.mobCombatState, m.a)) == "combat" then return end
    out("%s横版：%s 站着没动手，叫起来", G.looseTag(m.a, SD.ROUSE_TAG, true) and "" or "!! 标签没挂上，", tostring(m.rec.name))
end
local function hangStep(m, l, up, tn)
    m.hangAt = m.hangAt or tn
    if m.fought or (m.hangN or 0) >= 3 or tn - m.hangAt < SD.HANG_SEC then return end
    m.hangAt = tn
    local half = G.capsuleSize(m.a) or 90.0
    if up - half < SD.HANG_UP then return end
    m.hangN = (m.hangN or 0) + 1
    local cm = m.a.CharacterMovement
    out("横版：%s 刷出来停在半空（离地 %.0f 厘米，移动模式 %s），放回地面", tostring(m.rec.name), up - half, tostring(select(2, pcall(function() return cm.MovementMode end))))
    pcall(function()
        m.a:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = l.Z - up + half + 5.0 }, false, {}, true)
        cm:StopMovementImmediately(); cm:SetMovementMode(1, 0)
    end)
end
-- 限位往回推是带碰撞的：被打出栈桥、掉到桥身外面就推不回来了（12-28 水岸码头，人和 Boss 都泡在桥下）
local function strayed(k, l, s, t, half)
    local wi, wo = C.widthAt(S.L, s, half)
    local up, over = l.Z - C.zAt(S.L, s), math.max(t - wi, -t - wo)
    if up < -SD.FALL then return true end
    S.stray = S.stray or {}
    local need = over > SD.OUT_BY and (up < -SD.DROP and SD.DROP_SEC or up < SD.FLY and SD.OUT_SEC) or up < -SD.SUNK and SD.OUT_SEC or nil
    if not need then S.stray[k] = nil; return false end
    local tn = clock()
    S.stray[k] = S.stray[k] or tn
    if tn - S.stray[k] < need then return false end
    S.stray[k] = nil
    return true
end
local function fenceStep(p1, a)
    local s0, t0 = C.toLane(S.L, a)
    if strayed("me", a, s0, t0, SD.half) then putPlayer(p1, C.clampN(s0, S.b.lo + 100, S.b.hi - 100), 0.0, "掉下去了"); return end
    local d = C.fence(S.L, S.b, SD.half, a)
    if d then S.stat.push = S.stat.push + 1; shove(p1, a, d) end
    local mb = { lo = S.b.lo - SD.MOB_EXTRA, hi = S.b.hi + SD.MOB_EXTRA }
    S.mobs = {}
    local far = guest()
    for _, m in ipairs(live()) do
        if far and valid(m.a) then      -- 队友那台是替身：位置听房主的，只记下来给出招找目标
            local l = loc(m.a)
            if l then S.mobs[#S.mobs + 1] = { X = l.X, Y = l.Y, m = m } end
        elseif m.leveled and valid(m.a) then
            local tag = not m.ground and m.rec and SD.GROUND[m.rec.id]
            if tag then m.ground = true; out("%s横版：%s 不跳木桩", G.looseTag and G.looseTag(m.a, tag, true) and "" or "!! 标签没挂上，", tostring(m.rec.name)) end
            local l = loc(m.a)
            if l then
                if not SD.net then homeStep(m, l) end
                local s, t = C.toLane(S.L, l)
                local up = l.Z - C.zAt(S.L, s)
                hangStep(m, l, up, clock())
                rouseStep(m, clock())
                stuckStep(m, l, s, s0, clock())
                if strayed(m, l, s, t, SD.half + SD.MOB_EXTRA) then      -- 怪掉下去了：不拉回来这一波永远清不完
                    local c = C.clampN(s, S.b.lo + 200, S.b.hi - 200)
                    local x, y = C.toWorld(S.L, c, 0.0)
                    pcall(function() m.a:K2_SetActorLocation({ X = x, Y = y, Z = C.zAt(S.L, c) + 150.0 }, false, {}, true) end)
                    m.falls = (m.falls or 0) + 1
                    if m.falls <= 3 then out("横版：%s 掉下去了，拉回 %.0f 米处", tostring(m.rec.name), c / 100) end
                    l = { X = x, Y = y, Z = C.zAt(S.L, c) + 150.0 }
                end
                local md = C.fence(S.L, mb, up > SD.FLY and SD.FLY_HALF or SD.half + SD.MOB_EXTRA, l)
                if md then S.stat.mobPush = S.stat.mobPush + 1; shove(m.a, l, md); l = { X = l.X + md.X, Y = l.Y + md.Y, Z = l.Z } end
                S.mobs[#S.mobs + 1] = { X = l.X, Y = l.Y, m = m }
            end
        end
    end
end
-- 玩家现在往哪边推：角色收到的移动输入（改过键位也认），出招时收不到就看 A / D 和左摇杆。返回 -1 … 1
local function push(pc, p1, s)
    local ok, v = pcall(function() return p1:GetLastMovementInputVector() end)
    if ok and v then
        local r = math.rad(C.yawAt(S.L, s))
        local k = v.X * math.cos(r) + v.Y * math.sin(r)
        if math.abs(k) > 0.3 then return k end
    end
    return axis(pc, "D") - axis(pc, "A") + axis(pc, "Gamepad_LeftX")
end
-- 一直往一边推、几秒没挪动：被矮箱子 / 树根 / 看不见的东西卡住（12-27 陆家村被抬进一口棺材里出不来）→ 放到前面两三米的路中间
local function jamStep(p1, s, d, tn)
    local j = S.jam
    if not j or j.d ~= d or math.abs(s - j.s) > SD.JAM_MOVE then S.jam = { s = s, d = d, at = tn }; return end
    if tn - j.at < SD.JAM_SEC then return end
    S.jam = { s = s, d = d, at = tn }
    local half = G.capsuleSize(p1) or 90.0
    for _, r in ipairs(SD.JAM_AHEAD) do
        local s2 = s + d * r
        if s2 < S.b.lo or s2 > S.b.hi then return end
        local x, y = C.toWorld(S.L, s2, 0.0)
        local z = C.zAt(S.L, s2)
        for _, m in ipairs(S.mobs or {}) do if (m.X - x) ^ 2 + (m.Y - y) ^ 2 < 150.0 ^ 2 then return end end
        local hit = G.traceHit(p1, { X = x, Y = y, Z = z + 180.0 }, { X = x, Y = y, Z = z - 120.0 }, { p1 })
        if hit and math.abs(hit.Z - z) < 45.0 then
            p1:K2_SetActorLocation({ X = x, Y = y, Z = hit.Z + half + 5.0 }, false, {}, true)
            S.jam, S.climb, S.stat.jam = nil, nil, (S.stat.jam or 0) + 1
            if S.stat.jam <= 20 then out("横版：%s %.1f 米处卡住了，挪到 %.1f 米", S.sc and S.sc.name or "", s / 100, s2 / 100) end
            return true
        end
    end
end
-- 顶着坎走不动：把人抬上去（12-26 溪口 30 米处有道近 1 米的石坎，正面太陡，把 MaxStepHeight 加到 140 也上不去）。只管沿曲线路走的关卡
local function climbStep(pc, p1, a, tn)
    if not S.L.pts then return end
    local s, t = C.toLane(S.L, a)
    local k = push(pc, p1, s)
    local c = S.climb
    if math.abs(k) < 0.5 or (G.montageOf(p1) or "") ~= "" then S.climb, S.jam = nil, nil; return end
    local d = k > 0 and 1 or -1
    if jamStep(p1, s, d, tn) then return end
    if not c or c.d ~= d or math.abs(s - c.s) > SD.CLIMB_MOVE then S.climb = { s = s, d = d, at = tn }; return end
    if tn - c.at < SD.CLIMB_SEC then return end
    S.climb = { s = s, d = d, at = tn }      -- 抬不了就过一会再试
    local half = G.capsuleSize(p1) or 90.0
    local feet = a.Z - half
    for _, r in ipairs(SD.CLIMB_AHEAD) do
        local s2 = s + d * r
        if s2 < S.b.lo or s2 > S.b.hi then return end
        local x, y = C.toWorld(S.L, s2, t)
        for _, m in ipairs(S.mobs or {}) do if (m.X - x) ^ 2 + (m.Y - y) ^ 2 < 120.0 ^ 2 then return end end      -- 是被怪挡住的
        local hit = G.traceHit(p1, { X = x, Y = y, Z = feet + SD.CLIMB_MAX + 30.0 }, { X = x, Y = y, Z = feet - 50.0 }, { p1 })
        local up = hit and hit.Z - feet
        if up and up >= SD.CLIMB_MIN and up <= SD.CLIMB_MAX then
            p1:K2_SetActorLocation({ X = x, Y = y, Z = hit.Z + half + 5.0 }, false, {}, true)
            S.climb, S.stat.climb = nil, (S.stat.climb or 0) + 1
            if S.stat.climb <= 20 then out("横版：%s %.1f 米处有坎，抬上去 %.0f 厘米", S.sc and S.sc.name or "", s / 100, up) end
            return
        end
    end
end
local function off(a, b) return math.abs(C.wrap(a - b)) end
local function faceStep(pc, p1, a, tn)
    local s = C.toLane(S.L, a)
    local lane = C.yawAt(S.L, s)
    local k = push(pc, p1, s)
    if math.abs(k) > 0.3 then S.pushDir, S.pushAt = k > 0 and 1 or -1, tn end
    local yaw = G.yawOf(p1) or lane
    local mn = G.montageOf(p1) or ""
    if mn ~= S.mn then
        S.mn = mn
        if C.isAttack(mn) then
            local dir = (S.pushAt and tn - S.pushAt <= SD.KEEP_DIR) and S.pushDir or S.dir
            local want, i = C.aim(S.L, a, dir, S.mobs or {})
            local bad = off(yaw, want) > 60
            S.stat.atk = S.stat.atk + 1
            if bad then S.stat.bad0 = S.stat.bad0 + 1 end
            S.dir = dir
            S.face = { want = want, at = tn, mn = mn, from = yaw, who = i and S.mobs[i].m.rec.name or "没有目标", hard = G.lockingTarget and G.lockingTarget(p1) ~= nil }
        end
    end
    local f = S.face
    if f then
        if SD.fix and not f.hard and tn - f.at <= SD.HOLD then
            if off(yaw, f.want) > SD.FACE_MIN then
                G.setYaw(p1, f.want)
                if not f.turned then f.turned = true; S.stat.turned = S.stat.turned + 1 end
            end
        elseif tn - f.at >= SD.CHECK then
            local bad = off(yaw, f.want) > 60
            if bad then S.stat.bad1 = S.stat.bad1 + 1 end
            S.logN = (S.logN or 0) + 1
            if bad or S.logN <= 30 then
                out("横版出招 %s：该朝 %.0f 度（%s），出手时差 %.0f 度，%s%.2f 秒后差 %.0f 度%s", f.mn, C.wrap(f.want - lane), tostring(f.who), off(f.from, f.want),
                    f.turned and "转过，" or "", SD.CHECK, off(yaw, f.want), f.hard and "（锁定中，不转）" or "")
            end
            S.face = nil
        end
    elseif mn == "" then S.dir = C.side(S.L, yaw, s) end      -- 出招中不改：镜头不跟着转身来回晃
end
-- 大招 / 处决自己切镜头：让它放完再切回来；切回人身上 = 放完了
local function viewStep(pc, p1, tn)
    local ok, v = pcall(function() return pc:GetViewTarget() end)
    if not ok or same(v, S.cam) then S.cutAt = nil; return end
    if not S.cutAt then
        S.cutAt, S.stat.cut = tn, S.stat.cut + 1
        if S.stat.cut <= 10 then out("横版：镜头被切走（%s）", valid(v) and G.short(G.pathOf(v)) or "?") end
    end
    if same(v, p1) or (G.montageOf(p1) or "") == "" or tn - S.cutAt > SD.CUT_MAX then S.cutAt = nil; G.camView(pc, S.cam, 0.3) end
end
local function report(tn, a)
    local dt = tn - (S.logAt or S.at)
    SD.fps = dt > 0 and S.frames / dt or 0
    S.logAt, S.frames = tn, 0
    local s, t = C.toLane(S.L, a)
    local k = S.stat
    out("横版（每 %.0f 秒）：帧率 %.0f，最长一帧 %.0f 毫秒；第 %s 段%s，人在 %.1f 米 / 里外 %.1f 米，怪 %d 只；朝向%s：出招 %d 次，出手时朝错 %d 次，转 %d 次，结果朝错 %d 次；限位 人 %d 帧 / 怪 %d 次，镜头被切 %d 次",
        SD.LOG_SEC, SD.fps, (S.maxDt or 0) * 1000, (S.sc and S.sc.name or "") .. tostring(S.stage or "-"), S.wait and "（等前进）" or S.exit and "（等走出去）" or "", s / 100, t / 100, #live(),
        SD.fix and "修正" or "原版", k.atk, k.bad0, k.turned, k.bad1, k.push, k.mobPush, k.cut)
    S.maxDt = 0
end
function SD.frame()
    local p1, pc = G.getP1(), G.getP1PC()
    if not (S and valid(p1) and valid(pc)) then SD.stop("角色没了", false); return end
    if p1:GetAddress() ~= S.p1Addr then SD.stop("换了角色"); return end
    if not TT.ready() then SD.stop("离开了测试场地"); return end
    if ST.couchPC then SD.stop("加入了 2P"); return end
    if not valid(S.cam) then SD.stop("镜头没了"); return end
    local tn = clock()
    local dt = tn - S.last
    S.last, S.frames = tn, S.frames + 1
    if dt > (S.maxDt or 0) then S.maxDt = dt end
    local a = loc(p1)
    if not a then return end
    guard("提示", sayStep)
    if S.trans then S.hp0 = nil; guard("换场景", transStep, p1, pc, tn); return end
    if not S.done and not S.lv.arena then guard("受伤", hurtStep, p1) end
    guard("限位", fenceStep, p1, a)
    if SD.bot then guard("自动走打", SD.bot, p1, a, S.mobs or {}, S) end      -- 开发测试（pbz_side_test.lua）
    guard("上坎", climbStep, pc, p1, a, tn)
    guard("朝向", faceStep, pc, p1, a, tn)
    guard("镜头", camStep, pc, a, dt)
    local ls, lt = C.toLane(S.L, a)
    guard("推进", stageStep, ls, lt)
    if not S then return end      -- 走出最后一关：已经在去下一大关的路上
    if P and not S.trans and not S.lv.arena then
        guard("宝箱", chestStep, pc, ls, lt)
        guard("小岔路", doorStep, pc, p1, ls, lt, tn)
        guard("精英", eliteStep, pc)
        guard("收起界面", P.step)
        if tn - (S.attrAt or 0) >= SD.ATTR_SEC then S.attrAt = tn; if ROY.attrRefresh then guard("三维", ROY.attrRefresh, "横版核对", true) end end
        if tn - (S.bellAt or 0) >= SD.BELL_SEC then S.bellAt = tn; guard("铃铛", lockBells, true) end
    end
    if S.signs then guard("岔路牌", signsStep, pc) end
    if S.invAt and tn - S.invAt >= SD.INV_SEC then S.invAt = nil; invul(p1, false, "横版：无敌到点") end
    if tn - (S.viewAt or 0) >= SD.VIEW_SEC then S.viewAt = tn; guard("镜头归属", viewStep, pc, p1, tn); guard("命数", hudStep, pc) end
    if tn - (S.sweepAt or -1e9) >= SD.SWEEP_SEC then S.sweepAt = tn; guard("清自带怪", sweep, a) end
    if tn - (S.hushAt or -1e9) >= SD.HUSH_SEC then S.hushAt = tn; guard("收原版杂物", hush, a) end
    if tn - (S.logAt or S.at) >= SD.LOG_SEC then guard("日志", report, tn, a) end
end

-- 清场会撤玩家锁血：血见底时撤 = 真死（双人小样 12-26 实测）→ 先回满
local clear = TT.clear
function TT.clear(why)
    local p1 = TT.ready() and G.getP1()
    if valid(p1) then
        local mx, hp = hpMax(p1), tonumber((G.attrOf(p1, "Health"))) or 0
        if mx and (not (S and not S.lv.arena) or hp <= 1.5) then pcall(G.attrModSet, p1, "Health", mx) end
    end
    return clear(why)
end
local leave = TT.leave
function TT.leave() SD.stop("离开场地"); return leave() end
function SD.onMapPre() SD.stop("要换图了", false) end
function SD.state() return S end

-- ---------------------------------------------------------------- 设置 / 面板
function SD.stageLeft(id)
    local n, all = 0, 0
    local lv = o.LEVELS[id]
    for sid, sc in pairs(lv.scenes) do      -- 暗路没走通过就不算进去，免得数字泄底
        if not sc.secret or P and P.D.open[id .. "_" .. sc.secret] then local a, b = SD.left(lv, sid, false); n, all = n + a, all + b end
    end
    return n, all
end
-- 重置横版存档（同里武林的「重置庞镇存档」）：5 秒内点两次，回到刚开号的样子。地图页、收集一览、房间面板都有
function SD.wipeLabel(T_)
    T_ = T_ or T
    if SD.wipe and os.time() - SD.wipe < 5 then return T_("再点一次：重置横版存档", "CLICK AGAIN TO RESET") end
    return T_("重置横版存档", "RESET SAVE")
end
function SD.wipeClick()
    if S or SD.pending or TT.trial() or not P then SD.wipe = nil; say(T("请先返回自己的存档", "RETURN TO YOUR SAVE FIRST")); return end
    if not (SD.wipe and os.time() - SD.wipe < 5) then SD.wipe = os.time(); return end
    SD.wipe = nil
    local ok = P.reset()
    if SD.onWipe then pcall(SD.onWipe) end
    say(ok and T("横版存档已重置", "SAVE RESET") or T("重置失败", "RESET FAILED"), ok and T("下次进关从头开始", "Your next run starts fresh") or "", 3.0)
end
function SD.viewItems(row, T_, more)      -- more = 单独一页，返回由那一页自己给
    local h, a, f = P.triple()
    local k = {}
    for c in pairs(P.D.got) do local p = c:sub(1, 1); k[p] = (k[p] or 0) + 1 end
    row(string.format(T_("主武器 %d / 25 · 影之武装 %d / 24", "WEAPONS %d / 25, PHANTOM EDGES %d / 24"), k.w or 0, k.s or 0))
    row(string.format(T_("饰品 %d / 66 · 药 %d / 17", "ACCESSORIES %d / 66, MEDICINE %d / 17"), k.a or 0, k.m or 0))
    row(string.format(T_("黑石 %d / 10 · 杀气琥珀 %d / 10 · 大型记忆之花 %d / 10", "BLACK STONE %d / 10, AMBER %d / 10, FLOWER %d / 10"), h, a, f))
    row(string.format(T_("收藏（文书 / 书页 / 书 / 宝藏 / 传记）%d / %d", "COLLECTIBLES %d / %d"), k.c or 0, P.COLLECT))
    local lv = o.LEVELS[SD.viewing]
    if lv then      -- 某一大关：每个场景还剩几处
        for _, sid in ipairs(lv.list or {}) do
            local n, all = SD.left(lv, sid)
            if all > 0 then row(string.format(T_("%s · %s：%d / %d", "%s, %s: %d / %d"), T_(lv.name, lv.en), T_(lv.scenes[sid].name, lv.scenes[sid].en), all - n, all)) end
        end
        if not more then row(T_("返回", "BACK"), function() SD.viewing = true end) end
        return
    end
    for _, id in ipairs(o.LEVELS.ORDER) do
        local v = o.LEVELS[id]
        local n, all = SD.stageLeft(id)
        if v.gate and not P.D.open[id] then      -- 隐藏的一关不提
        elseif id == o.LEVELS.ORDER[1] or P.D.open[id] then row(string.format(T_("%s：%d / %d…", "%s: %d / %d..."), T_(v.name, v.en), all - n, all), function() SD.viewing = id end)
        else row(string.format(T_("%s：未开放", "%s: LOCKED"), T_(v.name, v.en))) end
    end
    row(SD.wipeLabel(T_), SD.wipeClick)
    if not more then row(T_("返回", "BACK"), function() SD.viewing = false end) end
end
local function nextOf(list, cur, get)
    for i, v in ipairs(list) do if get(v) == cur then return list[i % #list + 1] end end
    return list[1]
end
function SD.turnLane()
    SD.laneYaw = C.wrap(SD.laneYaw + 45.0)
    if S and S.lv.arena then SD.restart() end
end
-- 返回我的存档：正在打一局时 5 秒内点两次才走（12-28 用户按手柄 B 想关面板，误点到它，一局没了）
function SD.leaveLabel(T_)
    if SD.quitAsk and os.time() - SD.quitAsk < 5 then return (T_ or T)("再点一次：返回我的存档", "CLICK AGAIN TO LEAVE") end
    return (T_ or T)("返回我的存档", "BACK TO MY SAVE")
end
function SD.leaveClick()
    if S and not (SD.quitAsk and os.time() - SD.quitAsk < 5) then SD.quitAsk = os.time(); return end
    SD.quitAsk = nil
    return TT.leave()
end
function SD.bossName(id) local r = bossRec(id); return r and (T(r.name, r.en or ROY.dispName and ROY.dispName(r.name) or r.name):gsub("（隐藏 · 一阶段）", ""):gsub("（隐藏 · 二阶段）", "")) or id end
-- 12-28 用户：点了进入 / 继续 / 重打就收掉联机面板，不然路线图一直盖着。没进成（房间在打、关卡没开）留着，好看原因
function SD.entered(fn, ...)
    local a, n = { ... }, select("#", ...)
    return function()
        local ok = fn(table.unpack(a, 1, n))
        if ok and SD.hideUi then SD.hideUi("进横版") end
        return ok
    end
end
function SD.items(items, T_, more)      -- more = 从路线图过来的：不再列关卡
    T_ = T_ or T
    local function row(label, act) items[#items + 1] = { label = label, act = act } end
    if SD.pending then row(T_("正在载入场景…", "LOADING...")); return end
    local lv = S and not S.lv.arena
    if SD.viewing and P then SD.viewItems(row, T_, more); return end
    if SD.net then
        if SD.net.host() and lv and not S.done then row(T_("重打本场景", "RETRY THIS AREA"), SD.entered(SD.again)) end
        return
    end
    if not S and P and not more then
        local r = P.D.run
        local l = r and o.LEVELS[r.lv]
        if l and l.scenes[r.sc] then row(string.format(T_("继续：%s · %s（%d / %d）", "CONTINUE: %s, %s (%d / %d)"), T_(l.name, l.en), T_(l.scenes[r.sc].name, l.scenes[r.sc].en), #r.route, l.steps), SD.entered(SD.play, r.lv, true)) end
        for _, id in ipairs(o.LEVELS.ORDER) do
            local v = o.LEVELS[id]
            if v.first and (id == o.LEVELS.ORDER[1] or P.D.open[id]) then
                local n, all = SD.stageLeft(id)
                local c = P.D.clear[id]
                row(string.format(T_("%s（掉落点 %d / %d%s）", "%s (LOOT %d / %d%s)"), T_(v.name, v.en), all - n, all, c and T_(" · 最佳 ", ", BEST ") .. c.rank or ""), SD.entered(SD.play, id))
            end
        end
    end
    if P and not S and not more then      -- 路线图上有自己的收集一览
        row(string.format(T_("收集一览（%d 样）…", "COLLECTION (%d)..."), P.count()), function() SD.viewing = true end)
    end
    if (lv or not S) and not more then      -- 设置页不列：路线图上有
        local h = SD.HARDS[2]
        for _, v in ipairs(SD.HARDS) do if v[1] == SD.hard then h = v end end
        row(string.format(T_("难度：< %s >", "DIFFICULTY: < %s >"), T_(h[2], h[3])), function() SD.hard = nextOf(SD.HARDS, SD.hard, function(v) return v[1] end)[1] end)
    end
    -- 测试场地、刷怪、路宽这些是开发用的：net/side_test_on.txt 在才有（SD.dev，启动时看一次），玩家看不到（12-28 用户）
    if not SD.dev and not lv then
        if TT.ready() then row(T_("返回我的存档", "BACK TO MY SAVE"), TT.leave) elseif TT.trial() then row(T_("正在切换存档…", "SWITCHING SAVES...")) end
    elseif not TT.ready() or TT.picking then TT.items(items, T_); return end
    if not SD.dev then
        if lv then row(T_("从头开始", "RESTART"), SD.entered(SD.restart)) end
        if lv and not S.done then row(T_("重打本场景", "RETRY THIS AREA"), SD.entered(SD.again)) end
    elseif not S then row(T_("手感测试场地", "TEST ARENA"), function() SD.start("arena") end)
    else
        row(string.format(T_("结束横版（当前 %s 帧）", "STOP (%s FPS)"), SD.fps and string.format("%.0f", SD.fps) or "-"), function() SD.stop("面板") end)
        row(T_("从头开始", "RESTART"), SD.entered(SD.restart))
        if lv and not S.done then row(T_("重打本场景", "RETRY THIS AREA"), SD.entered(SD.again)) end
    end
    row(SD.fix and T_("出招朝向：< 自动修正 >", "ATTACK FACING: < ASSISTED >") or T_("出招朝向：< 原版 >", "ATTACK FACING: < ORIGINAL >"), function() SD.fix = not SD.fix end)
    local d = SD.DISTS[2]
    for _, v in ipairs(SD.DISTS) do if v[1] == C.DIST then d = v end end
    row(string.format(T_("镜头远近：< %s >", "CAMERA: < %s >"), T_(d[2], d[3])), function() C.DIST = nextOf(SD.DISTS, C.DIST, function(v) return v[1] end)[1] end)
    if SD.dev then row(string.format(T_("路面宽度：< %.0f 米 >", "LANE WIDTH: < %.0f M >"), SD.half / 50), function() SD.half = nextOf(SD.HALVES, SD.half, function(v) return v end) end) end
    if lv then
        row(SD.leaveLabel(T_), SD.leaveClick)
        return
    end
    if not SD.dev then return end
    row(T_("更换背景方向", "TURN THE LANE"), SD.turnLane)
    row(string.format(T_("关底 Boss：< %s >", "BOSS: < %s >"), tostring((bossRec() or {}).name)), function() SD.bossId = (nextOf(bosses(), SD.bossId, function(b) return b.id end) or {}).id end)
    TT.items(items, T_)
end
return SD
end
