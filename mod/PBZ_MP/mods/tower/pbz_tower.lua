-- pbz_tower.lua —— 登楼（类似鬼泣的血宫）：多人房的扩展玩法 "tower"（docs/TOWER.md）
-- 流程：全员准备 → 开打 → 各自切到临时存档（里武林的存档切换，真实进度不动）→ 准备层 → 一层层打 → 结算 → 切回自己的存档
-- 三种玩法（12-23 用户）：chal 挑战（51 层）/ rush Boss Rush（30 层都是 Boss）/ custom 自定义关卡。流程一样，差别全在这一局的计划 run.plan（pbz_tower_rules.lua）
--   玩哪种由房主在 K 消息里说；自定义关卡的内容队友用 G 要、房主用 L 一片片发，队友收齐了才算进场
-- 房主说了算：在哪一层、什么阶段、倒计时、怪的生死；每秒发一次全部状态（S），队友照着走，丢一包下一包补上；换房主时新房主从最后一包接着跑
-- 阶段：load 等人进场 / prep 准备层和休息层（不计时、可换装，全员 F1 继续）/ fight 打 / inter 层间 / pick Boss 后三选一 / over 结算
--
-- TW = require("pbz_tower")(ctx, mp, d)，d：ROY（里武林）、TIER、R、mkBody、mkMobs；返回多人模块的玩法扩展（pbz_multi_core.lua MODEX 的字段）
return function(ctx, mp, d)
local G, T, now = ctx.G, ctx.T, ctx.now
local out = ctx.out or function() end
local ROY, R = d.ROY, d.R
local function rule() return mp.rule or {} end
local function myPid() return (mp.myPid and mp.myPid()) or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function hostPid() return (mp.hostPid and mp.hostPid()) or 1 end
local function nameOf(pid) return (mp.nameOf and mp.nameOf(pid)) or (tostring(pid) .. "号") end
local function say(a, b, sec) if ctx.notice then pcall(ctx.notice, a, b or "", sec or 3.0) end end
local function valid(a) return a ~= nil and G.valid(a) end
local function p1() local a = G.getP1(); return valid(a) and a or nil end
local function SENT(s) return (s:gsub("%u[%u']+", function(w) return w:lower() end):gsub("^%l", string.upper)) end      -- 屏幕文字的英文全大写，图形界面里换成正常大小写
local function fmt(s) s = math.max(0, math.floor(s + 0.5)); return string.format("%d:%02d", math.floor(s / 60), s % 60) end

local TW = {
    STEP_SEC = 0.1, SLOT = "PBZMP_Tower",
    LOAD_MAX = 150.0,          -- 等人进场最多多久
    OVER_SEC = 8.0,            -- 结算停多久再收场
    LEAVE_SEC = 1.5,
    REVIVE_HP = 0.5,           -- 倒下的人等队友打完这层，半血站起来（12-23 用户：不要站在旁边 4 秒救，进入下一层时复活）
    ENTER_TRIES = 8, ENTER_SEC = 60.0,      -- 试够次数、也过了这么多秒才放弃（存档系统正忙要等）
   
    START = { level = "PBZ_Xigu_WP", X = 4125.0, Y = 289738.0, Z = 1999326.0, yaw = -105.0 },
    caps = "tower_ease,tower_duo2",      -- 告诉房主我认难度、认双人加难的名单（TW.canStart）
    cfg = { team = 1, variant = "chal", map = nil, bind = 0, ease = 1 },        -- 房主选的：1 单人 / 2 双人；哪种玩法；自定义用哪个关卡 { name, author, id, rev, data }；束缚（R.BINDS 的编号）；难度（TIER.EASE）
    ROOM = 4,                  -- 房间人数：上场的 1 / 2 个，多出来的观战（12-24 用户）
    WATCH_TRIES = 4, WATCH_GAP = 20.0,      -- 观众去场地最多试几次、隔多久
    PIECE = 600,               -- 自定义关卡一片多少字节（可靠通道一条最多 1024）
    run = nil, last = nil,
    title = { "登楼", "THE TOWER" }, label = { "登楼", "TOWER" },
    lives = 1, tl = 7 * 86400,
    -- 没有公共倒计时、自己放人、不带 AI、一个人也能开；全员准备才开局。中途不进新人；退出的人再进来还他位置
    flags = { detached = true, epoch = true, personalClock = true, selfPlace = true, ownGear = true, noRank = true, noAi = true, noField = true,
              solo = true, readyCheck = true, rejoin = true },
}
TW.R = R
local PH = { "load", "prep", "fight", "inter", "pick", "over" }
local PHN = {}
for i, k in ipairs(PH) do PHN[k] = i end
local WHY = { time = { "时间到", "TIME UP" }, down = { "全员倒下", "EVERYONE DOWN" }, out = { "已放弃", "GAVE UP" }, win = { "登顶", "TOP REACHED" } }
local WHYS = { "time", "down", "out", "win" }
local VAR = { chal = { "挑战", "CHALLENGE" }, rush = { "Boss Rush", "BOSS RUSH" }, custom = { "自定义", "CUSTOM" } }
TW.VAR, TW.VARS = VAR, { "chal", "rush", "custom" }

local BODY = d.mkBody({ G = G, R = R, KIT = ROY.KIT, out = out, now = now, FName = d.FName, ACC = d.ACC, cfgObj = d.cfgObj })
TW.BODY = BODY
local MOBS

-- ---------------------------------------------------------------- 谁在
function TW.active()
    local r = rule()
    return r.mode == "tower" and (r.st == "cd" or r.st == "fight" or r.st == "end")
end
local function part(pid) return rule().parts ~= nil and rule().parts[pid] ~= nil end
local function mine() return part(myPid()) and not (mp.watchOnly and mp.watchOnly(myPid())) end
local function present(pid)
    if pid == myPid() then return true end
    for _, m in ipairs(mp.roster and mp.roster() or {}) do if tonumber(m.pid) == pid then return true end end
    return false
end
local function crew()      -- 还在打的人（没放弃、还在房间里、不是刚回来还没上场的），按编号
    local t, run = {}, TW.run
    for pid in pairs(rule().parts or {}) do
        if present(pid) and not (run and (run.out[pid] or run.wait[pid])) then t[#t + 1] = pid end
    end
    table.sort(t)
    return t
end
local function others()
    for pid in pairs(rule().parts or {}) do if pid ~= myPid() and present(pid) then return true end end
    return false
end
local function watched()      -- 房里有没有观众（1 秒看一次）
    local tn = now()
    if TW.watchedAt and tn - TW.watchedAt < 1.0 and tn >= TW.watchedAt then return TW.watchedYes end
    TW.watchedAt, TW.watchedYes = tn, false
    for _, m in ipairs(mp.roster and mp.roster() or {}) do
        local pid = tonumber(m.pid)
        if pid and pid ~= myPid() and not part(pid) then TW.watchedYes = true; break end
    end
    return TW.watchedYes
end
local function state(pid)      -- 0 活着 / 1 倒地 / 2 出局
    if pid == myPid() then return tonumber(rule().my) or 0 end
    return mp.pstOf and tonumber(mp.pstOf(pid)) or 0
end
local function team() local n = 0; for _ in pairs(rule().parts or {}) do n = n + 1 end; return n >= 2 and 2 or 1 end

-- ---------------------------------------------------------------- 收发（和里武林同一条可靠通道，前缀 tw）
local function send(op, data)
    if not (others() or watched()) or not ctx.relSend then return false end
    local ep = rule().modeEpoch
    if type(ep) ~= "string" or not ep:match("^[A-Za-z0-9_]+$") then return false end
    local s = "@duel:tw|1|" .. ep .. "|" .. tostring(rule().mid or 0) .. "|" .. op .. "|" .. data
    if #s > 1024 then return false end
    ctx.relSend("chat", s)
    return true
end
MOBS = d.mkMobs({
    G = G, R = R, out = out, now = now, engine = function() return ROY.engineOf() end,
    recName = function(r) return TW.recName(r) end,
    onLoad = function(rec, ms) if ROY.noteBossLoad then ROY.noteBossLoad(rec, ms) end end,
    isHost = isHost, myPid = myPid, others = others, watched = watched, send = send, isSendFrame = mp.isSendFrame,
    poseKey = function() return tostring(rule().mid or 0) end,
    members = function() local t = {}; for _, m in ipairs(mp.roster and mp.roster() or {}) do local pid = tonumber(m.pid); if pid and pid ~= myPid() then t[#t + 1] = pid end end; return t end,
    actorOf = function(pid) local a = mp.actorOf and mp.actorOf(pid); return valid(a) and a or nil end,
    pidOf = function(a) return mp.pidOf and mp.pidOf(a) or nil end,
    targets = function()
        local t = {}
        for _, pid in ipairs(crew()) do
            local a = state(pid) == 0 and (pid == myPid() and p1() or mp.actorOf and mp.actorOf(pid)) or nil
            if valid(a) then t[#t + 1] = { pid = pid, a = a } end
        end
        return t
    end,
    npcs = function() local ok, l = pcall(FindAllOf, "PBZCharacter_NPC"); return ok and type(l) == "table" and l or {} end,
    dmgMul = function(bd, src) return BODY.dmgMul(R.hitKind(bd, src)) end,
    mobHp = function(f, v) return TW.run and TW.run.plan and TW.run.plan.mobHp(f, v) or v end,
    bossLv1 = d.TIER.bossLv1,
    weaponMult = function() local run = TW.run; return run and run.plan and ROY.KIT and ROY.KIT.mult and ROY.KIT.mult(run.plan.weaponLevel(run.floor)) or 1 end,      -- 这层的兵器等级 → 伤害倍率（每级 +10%）
    onBonus = function(bd, src, extra) BODY.note(R.hitKind(bd, src), extra) end,
    onKill = function(m) TW.onKill(m) end,
})
TW.MOBS = MOBS
-- 开局那次提前读：第一段要用的 + 这一局后面读一次特别慢的（net/royale_bossload.txt 记着，彭猛 3–5 秒），最慢的先读、加起来不超过 SLOW_MAX。
-- 12-24 用户"时不时会卡一下"：以前到了那一层的休息层才读，打到一半停两三秒
TW.SLOW_MS, TW.SLOW_MAX = 800, 10000
function TW.slowRecs(plan, duo)
    local first, slow, seen, sum = plan.preload(1, duo), {}, {}, 0
    for _, r in ipairs(first) do seen[r.path] = true end
    for f = 2, plan.top do
        for _, x in ipairs(plan.floor(f, duo).list) do
            local ms = not seen[x.rec.path] and ROY.bossLoadOf and tonumber(ROY.bossLoadOf(x.rec))
            seen[x.rec.path] = true
            if ms and ms >= TW.SLOW_MS then slow[#slow + 1] = { r = x.rec, ms = ms, i = #slow } end
        end
    end
    table.sort(slow, function(a, b) if a.ms ~= b.ms then return a.ms > b.ms end return a.i < b.i end)
    for _, s in ipairs(slow) do if sum + s.ms <= TW.SLOW_MAX then sum = sum + s.ms; first[#first + 1] = s.r end end
    return first
end

-- ---------------------------------------------------------------- 一局
local function newRun()
    TW.run = { mid = rule().mid, phase = "load", floor = 1, cleared = 0, applied = 0, remain = R.START, sec = 0, bosses = 0, kills = 0, downs = 0,
               ready = {}, picked = {}, arrived = {}, out = {}, hurt = {}, rk = {}, wait = {}, perks = {}, at = now(), team = team(), host = isHost(),
               serial = 0, sentAt = -1e9, bind = 0, bindOk = {}, ease = 1 }
    TW.run.key = tostring(mp.baseEpoch and mp.baseEpoch(rule().modeEpoch) or rule().modeEpoch) .. ":" .. tostring(rule().mid)
    TW.last = nil
    BODY.reset()
    MOBS.tough, MOBS.ease = 1, 1
    if isHost() then TW.useEase(TW.cfg.variant == "custom" and 1 or TW.cfg.ease) end
    if isHost() then TW.useBind(R.bindOk(TW.cfg.bind), "开局") end
    if isHost() then TW.setPlan(TW.cfg.variant, TW.cfg.map) end      -- 队友等房主的 K 消息
    out("登楼：开局（局号 %s，%s）", tostring(rule().mid), TW.run.team == 2 and "双人" or "单人")
end
-- ---- 难度（12-24 用户）：挑战和 Boss Rush 四档，只改怪物的血，正常以外不上榜。开局前房主选，开局后不变；队友从 S 消息里拿
local EASE = d.TIER.EASE
local function easeText(e, T_) return d.TIER.easeText(e, T_ or T) end
function TW.useEase(e)
    e = d.TIER.easeOk(e)
    if TW.run.ease ~= e then out("登楼：难度 %s，怪物血量 %d%%", EASE[e][2], EASE[e][1]) end
    TW.run.ease, MOBS.ease = e, EASE[e][1] / 100
end
function TW.setEase(e)
    TW.cfg.ease = d.TIER.easeOk(e)
    out("登楼：房主选难度 %s", EASE[TW.cfg.ease][2])
    if mp.tagRefresh then pcall(mp.tagRefresh) end
end
function TW.easeNow()
    local run = TW.run
    if run and TW.active() then return run.ease end
    return TW.cfg.variant == "custom" and 1 or TW.cfg.ease
end
-- ---- 束缚（12-24 用户）：准备层（或开局前）由房主选，双人两个人一样；第 1 层一开打就定死。队友从 S 消息里拿
local function bindText(code) return R.bindText(code, function(zh) return zh end) or "没带" end
function TW.useBind(code, why)
    local run = TW.run
    code = R.bindOk(code)
    local new = run.bind ~= code
    run.bind, BODY.bind, MOBS.tough = code, code, 100 / R.bindVal(code, "dmg")
    if not new then return false end
    out("登楼：束缚 → %s，×%.2f（%s）", bindText(code), R.bindPct(code) / 100, tostring(why))
    if run.phase == "prep" and TW.fit() then      -- 已经在准备层：血上限和药马上按新的来，看得见
        BODY.applyStats(p1(), run.plan.grown(1), true, "换束缚")
        BODY.potFill("换束缚")
    end
    return true
end
function TW.accN(run)      -- 现在生效几件饰品：成长给的件数和束缚的上限取小的
    return math.min(run.plan.accSlots(run.floor), R.bindVal(run.bind, "acc"))
end
function TW.canBind()      -- 现在能不能换：开局前的房主，或者第 1 层开打前的准备层（房主）
    if not isHost() then return false end
    if (rule().st or "idle") == "idle" then return true end
    local run = TW.run
    return TW.active() and run ~= nil and run.phase == "prep" and run.floor == 1 and run.cleared == 0
end
function TW.setBind(code)
    if not TW.canBind() then return false end
    TW.cfg.bind = R.bindOk(code)
    local run = TW.run
    if run and TW.active() and TW.useBind(TW.cfg.bind, "房主改") then
        run.ready, run.meReady = {}, nil      -- 改了就重新准备：队友可能还没看见
        TW.sync(true)
    end
    return true
end
-- 这一局玩什么。map 只有自定义要：{ name, author, id, rev, data }
function TW.setPlan(variant, map)
    local run = TW.run
    if variant == "custom" then
        local level, why = R.decode(map and map.data)
        if not level then out("!! 登楼：自定义关卡用不了：%s", tostring(why and why[2])); return false end
        run.map = { name = map.name, author = map.author, id = map.id, rev = R.hash(map.data), data = map.data }
        run.plan = R.custom(run.key, level)
    else run.map, run.plan = nil, variant == "rush" and R.rush(run.key) or R.plan(run.key) end
    run.variant = run.plan.variant
    out("登楼：这一局是%s%s，共 %d 层", VAR[run.variant][1], run.map and string.format("「%s」（%s，内容 %s）", tostring(run.map.name), tostring(run.map.author), run.map.rev) or "", run.plan.top)
    return true
end
local function varName(run)
    if run.map then return tostring(run.map.name) end
    return T(VAR[run.variant or "chal"][1], VAR[run.variant or "chal"][2])
end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
local function pack(set) local t = {}; for pid in pairs(set) do t[#t + 1] = tostring(pid) end; table.sort(t); return table.concat(t, ",") end
local function unpackSet(s) local t = {}; for x in tostring(s or ""):gmatch("%d+") do t[tonumber(x)] = true end; return t end
local function left(run) return run.till and math.max(0, run.till - now()) or 0 end
local function sync(force)
    local run = TW.run
    if not run or not isHost() then return end
    local tn = now()
    if not force and tn - run.sentAt < 1.0 then return end
    run.sentAt, run.serial = tn, run.serial + 1
    send("S", string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d|%s|%s|%s|%s", run.serial, PHN[run.phase], run.floor, run.cleared,
        math.floor(run.remain * 10), math.floor(run.sec * 10), run.bosses, run.kills, run.downs, math.floor(left(run) * 10),
        math.floor((run.mul or R.hpMul(run.team)) * 100), run.alive or R.aliveMax(run.team), run.why and run.whyN or 0, run.bind, run.ease, run.duo and 1 or 0,
        run.phase == "fight" and MOBS.deadMask() or "", pack(run.ready), pack(run.out), pack(run.wait)))
    if run.plan and (run.phase == "load" or next(run.wait) or tn - (run.askAt or -1e9) < 3.0) then      -- 还有人在进场、有观众在问：告诉他们玩的是哪种、哪个关卡
        send("K", run.serial .. "," .. run.variant .. (run.map and "," .. run.map.rev or ""))
    end
    for pid, b in pairs(run.backs or {}) do      -- 刚回来的人：他原来是几号、选过哪些强化；他进场以后就不用再发
        if run.wait[pid] and not run.arrived[pid] then send("B", string.format("%d,%d,%d,%s", run.serial, pid, b.old, b.perks)) end
    end
end
TW.sync = sync
-- 现在能不能动我自己的角色：在临时存档里、不是刚回来还没补齐成长的（没进临时存档时手上是真实角色，一律不碰）
local function fit() return mine() and TW.loaded() and not TW.run.late end
TW.fit = fit

-- 打完一层（每台各做自己的）：成长、药、铸魂；倒着的人半血站起来
local function onCleared(f)
    local a, run = p1(), TW.run
    if not mine() then return end
    if not fit() then run.late = true; return end      -- 我刚回来，还没进场：进场时一次补齐（TW.catchUp）
    BODY.perkLog(f)
    local P = run.plan
    if P.grows(f) and mine() and not run.out[myPid()] then BODY.applyStats(a, P.grown(f + 1), false, string.format("打完第 %d 层", f)) end
    if P.hasBoss(f) and f < P.top and mine() then BODY.potAdd(1, string.format("打完第 %d 层的 Boss", f)) end
    if f < P.top and P.snapped(f + 1) and not P.snapped(f) then say(T("兵器全部铸魂", "ALL WEAPONS AWAKENED"), T("之后不再成长", "No more growth from here"), 4.0) end
end
local function standUp(why)
    if rule().my == 1 and mp.reviveSelf and mp.reviveSelf(TW.REVIVE_HP, why) then
        TW.down = nil
        local a = p1()
        local mx = a and tonumber((G.attrOf(a, "Health_Max")))
        if mx then BODY.setAttr(a, "Health", mx * TW.REVIVE_HP) end
        out("登楼：我站起来了（%s）", why)
        return true
    end
end
local function gear(f, why) if fit() then BODY.setLevels(TW.run.plan.weaponLevel(f), TW.run.plan.snapped(f), why) end end

-- 进入一个阶段（房主自己换、队友收到 S 时照着换）
local function enter(phase, floor, why)
    local run = TW.run
    local was = run.phase
    run.phase, run.floor, run.phaseAt = phase, floor, now()
    run.ready, run.picked, run.offer, run.mePicked, run.meReady = {}, {}, nil, nil, nil
    out("登楼：%s → %s，第 %d 层%s", was, phase, floor, why and ("（" .. why .. "）") or "")
    if phase ~= "fight" and (TW.loaded() or run.scene) then MOBS.sweep(phase, run.scene) end
    if phase == "prep" then
        run.till = nil
        gear(floor, "休息层")
        if floor == 1 and fit() then BODY.clean(p1(), true); BODY.applyStats(p1(), run.plan.grown(1), true, "开局"); BODY.potFill("开局") end
        MOBS.clear("休息层", true)      -- 刚打死的留着把死亡动作播完，到时间自己收（12-23：以前这里连尸体一起收，看着像 Boss 直接消失）
        if mine() or run.scene then MOBS.preload(floor == 1 and TW.slowRecs(run.plan, run.team == 2) or run.plan.preload(floor, run.team == 2)) end
    elseif phase == "inter" then
        run.till = now() + R.INTER
        gear(floor, "层间")
    elseif phase == "pick" then
        run.till = now() + R.PICK_SEC
        gear(math.min(run.plan.top, floor + 1), "Boss 后")
        if fit() and not run.out[myPid()] and not run.wait[myPid()] then
            run.offer = R.offer(run.plan.seed, floor, myPid(), R.bindVal(run.bind, "med") == 1)
            say(T("选一项强化", "CHOOSE AN UPGRADE"), not TW.PICK and T("按 1 / 2 / 3", "Press 1 / 2 / 3") or "", TW.PICK and 1.2 or 4.0)      -- 有窗口：马上就弹（pbz_tower_pick.lua）
        end
    elseif phase == "fight" then
        run.till, run.hurt, run.myHurt, run.lastHp, run.downAt = nil, {}, false, nil, nil
        if mine() then BODY.persistCheck() end
        if floor == 1 and fit() then      -- 准备层里可能换过药 / 饰品，游戏也可能晚一点才挂存档带的加成：出发时按最终的样子再来一次
            BODY.clean(p1(), true); BODY.applyStats(p1(), run.plan.grown(1), true, "出发"); BODY.potFill("出发")
        end
        if isHost() then
            local n = #crew()
            run.mul, run.alive, run.duo = R.hpMul(n), math.max(R.aliveMax(n, run.variant ~= "custom"), run.plan.floor(floor, n >= 2).alive or 0), n >= 2      -- run.duo：这层用双人那份名单，随 S 发给队友和观众；剩一个人时从下一层起回到单人的
        end
        if run.wait[myPid()] then MOBS.clear("刚回来，这层不上场"); MOBS.floor = 0; return end
        local pl = run.plan.floor(floor, run.duo)
        if TW.testRide and pl.kind == "mob" and not others() then pl = TW.ridePlan(pl) end
        MOBS.begin(pl, run.mul or R.hpMul(run.team), run.alive or R.aliveMax(run.team))
        local sub = pl.kind == "mob" and string.format(T("%d 只", "%d enemies"), #pl.list)
                    or pl.name and T(pl.name[1], pl.name[2])
                    or TW.bossLine(pl)
        say(floor >= run.plan.top and T("顶层", "TOP FLOOR") or string.format(T("第 %d 层", "FLOOR %d"), floor), sub, 2.5)
    elseif phase == "over" then
        run.till = now() + TW.OVER_SEC
        MOBS.clear("结算", true)
        TW.finish()
    end
    if phase ~= "fight" and phase ~= "over" then standUp("这层打完了") end
    if mp.uiSync then pcall(mp.uiSync, "登楼 " .. phase) end
    TW.lockStep(true)
end
local function go(phase, floor, why)      -- 房主换阶段
    enter(phase, floor, why)
    sync(true)
end
function TW.finish()
    local run = TW.run
    TW.last = { cleared = run.cleared, top = run.plan and run.plan.top or 0, sec = run.sec, kills = run.kills, bosses = run.bosses, downs = run.downs, why = run.why or "time", team = run.team,
        bind = run.bind, ease = run.ease, pts = run.plan and run.ease == 1 and R.bindScore(run.variant, run.cleared, run.plan.top, run.bind) }
    out("登楼：结束（%s）：打完 %d 层，用时 %.0f 秒，Boss %d，击杀 %d，倒下 %d 次；束缚 %s，折算 %s", (WHY[TW.last.why] or WHY.time)[1], run.cleared, run.sec, run.bosses, run.kills, run.downs,
        bindText(run.bind), TW.last.pts and R.pts(TW.last.pts) or "不算")
    TW.submit()
end
function TW.submit()
    local run = TW.run
    local me = myPid() > 0 and myPid() or run.me or 0      -- 直接退出房间时会话已经没了，用退出前的编号
    if run.submitted or not part(me) or mp.watchOnly and mp.watchOnly(me) then return false end
    run.submitted = true
    if run.cleared < 1 or not run.plan then return false end
    if run.tested then out("登楼：这局开过测试，成绩不上榜"); return false end
    if run.ease > 1 then out("登楼：难度 %s，成绩不上榜", EASE[run.ease][2]); return false end
    local t = { sc = run.cleared, b = run.bosses, e = run.downs, m = run.kills, sec = run.sec, lv = run.plan.weaponLevel(math.max(1, run.cleared)), k = (run.team == 2 and 5 or 4) + (run.variant == "rush" and 2 or 0), bind = run.bind }
    if run.team == 2 then
        for pid in pairs(rule().parts or {}) do
            if pid ~= me then t.mate, t.mateNick = run.rk[pid] or "", nameOf(pid) end
        end
    end
    local rk = ROY.rankedSvc and ROY.rankedSvc()
    if run.variant == "custom" then      -- 自定义关卡不进排行榜，只争这个关卡的"最高进度"；没上传过的（没有编号）不报
        if not run.map.id or run.map.id == "" then out("登楼：这个关卡没上传过，不记最高进度"); return false end
        local sent = rk and rk.levelRec and rk.levelRec({ id = run.map.id, rev = run.map.rev, sc = run.cleared, sec = run.sec, duo = run.team == 2, mate = t.mate, mateNick = t.mateNick })
        out("登楼：自定义关卡「%s」打完 %d 层 → 最高进度 %s", tostring(run.map.name), run.cleared, sent and "报了" or "没报（武林盟主没启用 / 没同意 / 没填服务器）")
        return sent
    end
    local ok = rk and rk.towerSubmit and (run.variant ~= "rush" or rk.towerRush) and (run.bind == 0 or rk.towerBind) and rk.towerSubmit(t)
    out("登楼：战绩 → 排行榜 %s", ok and "交了" or "没交（武林盟主没启用 / 没同意 / 没填服务器）")
    return ok
end

-- ---------------------------------------------------------------- 房主：推进
function TW.over(why)
    local run = TW.run
    if not run or run.phase == "over" then return end
    run.why = why
    for i, k in ipairs(WHYS) do if k == why then run.whyN = i end end
    go("over", run.floor, why)
end
function TW.onKill(m)
    local run = TW.run
    if not run or not isHost() then return end
    run.kills = run.kills + 1
    if m.kind == "boss" then run.bosses = run.bosses + 1 end
    local add = (m.sec or R.killSec(m.kind)) * R.bindVal(run.bind, "time") / 100
    run.remain = run.remain + add
    run.gain = { sec = add, at = now() }
end
local function afterFloor(f)      -- 打完 f 层（三选一也结束了）去哪
    if TW.run.plan.isRest(f) then go("prep", f + 1) else go("inter", f + 1) end
end
local function hostStep(tn, dt)
    local run = TW.run
    for pid in pairs(run.wait) do      -- 回来的人：没走、到场地了，等这层打完（休息层 / 层间）就算上场
        if not part(pid) or not present(pid) then run.wait[pid] = nil
        elseif run.arrived[pid] and (run.phase == "prep" or run.phase == "inter") then
            run.wait[pid], run.rkSent = nil, nil      -- 他还不知道我的排位身份，再报一次
            out("登楼：%s 接着上场（第 %d 层）", nameOf(pid), run.floor)
            sync(true)
        end
    end
    local men = crew()
    if #men == 0 and run.phase ~= "over" then return TW.over("out") end
    if not run.plan then      -- 关卡读不出来，或者还没收到关卡房主就走了：这局没法打
        if not run.noPlan then
            run.noPlan = true
            say(T("关卡获取失败，本局取消", "LEVEL DATA MISSING, MATCH CANCELLED"), "", 5.0)
            if mp.finishMatch and rule().st == "fight" then mp.finishMatch("登楼没有关卡") end
        end
        return
    end
    if run.phase == "load" then
        local miss = {}
        for _, pid in ipairs(men) do if not run.arrived[pid] then miss[#miss + 1] = pid end end
        if #miss > 0 and tn - run.at >= TW.LOAD_MAX then
            for _, pid in ipairs(miss) do run.out[pid] = true; out("!! 登楼：%s %.0f 秒没进场，这局不等了", nameOf(pid), TW.LOAD_MAX) end
        elseif #miss == 0 then go("prep", 1) end
    elseif run.phase == "prep" then
        local ok = true
        for _, pid in ipairs(men) do if not run.ready[pid] then ok = false end end
        run.bindBad = nil
        if run.bind ~= 0 then      -- 队友的版本不认束缚：他那边打出的伤害不会变，成绩就不算数了
            for _, pid in ipairs(men) do if pid ~= myPid() and not run.bindOk[pid] then ok, run.bindBad = false, pid end end
        end
        if ok and MOBS.preloading() == 0 and not BODY.busy() then go("fight", run.floor) end
    elseif run.phase == "inter" then
        if tn >= run.till and not BODY.busy() then go("fight", run.floor) end
    elseif run.phase == "pick" then
        local ok = true
        for _, pid in ipairs(men) do if not run.picked[pid] then ok = false end end
        if ok or tn >= run.till + 3 then afterFloor(run.floor) end
    elseif run.phase == "fight" then
        run.remain, run.sec = run.remain - dt, run.sec + dt
        local up = 0
        for _, pid in ipairs(men) do if state(pid) == 0 then up = up + 1 end end
        if up > 0 then run.downAt = nil else run.downAt = run.downAt or tn end
        if MOBS.done() then
            local f = run.floor
            run.cleared = f
            if count(run.hurt) == 0 then local sec = run.plan.noHitSec(f) * R.bindVal(run.bind, "time") / 100; run.remain = run.remain + sec; run.gain = { sec = sec, at = tn, nohit = true }; out("登楼：第 %d 层无伤 +%s 秒", f, R.pts(sec * 100)) end
            TW.applyCleared()
            if f >= run.plan.top then return TW.over("win") end
            if run.plan.picks(f) then go("pick", f) else afterFloor(f) end
        elseif run.downAt and tn - run.downAt >= 1.0 then TW.over("down")
        elseif run.remain <= 0 then run.remain = 0; TW.over("time") end
    elseif run.phase == "over" then
        if tn >= run.till and mp.finishMatch and rule().st == "fight" then mp.finishMatch("登楼结束") end
    end
end
function TW.applyCleared()      -- cleared 涨了几层就补几层的（队友丢了几包也不会漏）
    local run = TW.run
    while run.applied < run.cleared do run.applied = run.applied + 1; onCleared(run.applied) end
end

-- ---------------------------------------------------------------- 收消息
local function onState(from, data)
    local run = TW.run
    if from ~= hostPid() or isHost() or not run.plan then return end      -- 还不知道玩的是什么：等 K（和关卡内容），房主每秒会再发
    local head, mask, ready, outs, waits = data:match("^([%d,]+)|([01]*)|([%d,]*)|([%d,]*)|([%d,]*)$")
    if not head then return end
    local v = {}
    for x in head:gmatch("%d+") do v[#v + 1] = tonumber(x) end
    if #v < 13 or not PH[v[2]] then return end
    if run.hostFrom == from and v[1] <= (run.seen or 0) then return end      -- 旧包
    run.hostFrom, run.seen = from, v[1]
    run.remain, run.sec, run.bosses, run.kills, run.downs = v[5] / 10, v[6] / 10, v[7], v[8], v[9]
    run.mul, run.alive, run.syncAt = v[11] / 100, v[12], now()
    run.why = WHYS[v[13]]
    TW.useEase(v[15])
    run.duo = v[16] == 1      -- 旧版房主不发 = 他刷的是原来那份
    if TW.useBind(v[14] or 0, "房主定的") then run.meReady = nil end      -- 要在换阶段之前
    run.out, run.wait = unpackSet(outs), unpackSet(waits)
    if v[4] > 0 and run.phase == "load" and mine() and not TW.loaded() then run.late = true end
    if v[4] > run.cleared then run.cleared = v[4]; TW.applyCleared() end
    local phase = PH[v[2]]
    if phase ~= run.phase or v[3] ~= run.floor then enter(phase, v[3]) end
    run.till = v[10] > 0 and now() + v[10] / 10 or run.till
    run.ready = unpackSet(ready)
    if run.meReady ~= nil and phase == "prep" and (run.ready[myPid()] == true) ~= run.meReady then send("R", run.floor .. "," .. (run.meReady and 1 or 0) .. "," .. v[1]) end
    if phase == "fight" and mask ~= "" then MOBS.onMask(run.floor, mask) end
end
function TW.onChat(rest)
    if type(rest) ~= "string" then return false end
    local body = rest:match("^[^|]*|(@duel@.*)$") or rest
    local from, pay = body:match("^@duel@(%d+):(tw|.*)$")
    if not pay then return false end
    local ep, mid, op, data = pay:match("^tw|1|([%w_]+)|(%d+)|(%a)|(.*)$")
    from = tonumber(from)
    if not ep or #pay > 1000 or ep ~= rule().modeEpoch or tonumber(mid) ~= rule().mid or from == myPid() or not TW.active() then return true end
    if not part(from) and not (op == "V" or op == "G") then return true end      -- 不上场的人只能问、不能改
    if not TW.run or TW.run.mid ~= rule().mid then newRun() end
    local run = TW.run
    if op == "S" then onState(from, data)
    elseif op == "M" and from == hostPid() then MOBS.onState(data)
    elseif op == "N" and from == hostPid() then MOBS.onName(data)
    elseif op == "X" then MOBS.onHit(from, data)
    elseif op == "H" then local f, off = data:match("^(%d+),%d+(,?0?)$"); if f then MOBS.onHead(from, tonumber(f), off == ",0") end
    elseif op == "J" then MOBS.onFire(from, tonumber(data:match("^(%d+),%d+$")))
    elseif op == "Q" then MOBS.onPoles(from, data, from == hostPid())
    elseif op == "F" and from == hostPid() then MOBS.onFeet(data)
    elseif op == "D" and from == hostPid() then
        local f, id, who = data:match("^(%d+),(%d+),(%d+)$")
        if f then MOBS.onDead(tonumber(f), tonumber(id), tonumber(who)) end
    elseif op == "K" and from == hostPid() then TW.onKind(data)
    elseif op == "G" then if isHost() and run.map and data:match("^%x+") == run.map.rev then TW.sendMap() end
    elseif op == "L" and from == hostPid() then TW.onPiece(data)
    elseif op == "V" then      -- 观众问玩的是哪种 / 刚到场地：玩法、怪的动作名单再说一遍
        if isHost() then
            if run.askAt == nil then out("登楼：%s 在观战", nameOf(from)) end
            run.askAt = now()
            MOBS.renames()
            sync(true)
        end
    elseif op == "A" then
        run.arrived[from] = true
        run.rk[from] = data:match("^(%x*)")
        run.bindOk[from] = data:find(",b1$") ~= nil or nil      -- 他的版本认束缚
    elseif op == "R" then
        local f, on = data:match("^(%d+),([01])")
        if isHost() and tonumber(f) == run.floor and run.phase == "prep" then run.ready[from] = on == "1" or nil; sync(true) end
    elseif op == "P" then
        local f, _, id = data:match("^(%d+),(%d+),?(%a*)$")
        if tonumber(f) == run.floor and not run.picked[from] then
            run.picked[from] = true
            if R.PERK[id] then run.perks[from] = (run.perks[from] and run.perks[from] .. "." or "") .. id end      -- 记着：他退出再回来时还给他
        end
    elseif op == "B" and from == hostPid() then
        local _, pid, old, perks = data:match("^(%d+),(%d+),(%d+),([%a%.]*)$")
        pid, old = tonumber(pid), tonumber(old)
        if pid == myPid() and (run.late or not TW.loaded()) then run.back, run.late = run.back or { old = old, perks = perks }, true      -- 几秒内就重进的人还在场地里，什么都没丢
        elseif pid then TW.seatMove(pid, old) end
    elseif op == "U" then if tonumber(data:match("^(%d+)")) == run.floor then run.hurt[from] = true end
    elseif op == "T" then run.tested = true      -- 队友开了测试：这局都不上榜
    elseif op == "W" then if isHost() then run.downs = run.downs + 1 end
    elseif op == "O" then run.out[from] = true; if isHost() then sync(true) end end
    return true
end

-- 队友：房主说这局玩哪种；自定义的关卡内容没有就要
function TW.onKind(data)
    local run = TW.run
    if run.plan or isHost() then return end
    local _, v, rev = data:match("^(%d+),(%a+),?(%x*)$")
    if not VAR[v] then return end
    if v ~= "custom" then TW.setPlan(v); return end
    if run.got and run.got.rev == rev and run.got.n and now() - run.got.at < 3.0 then return end      -- 正在一片片收
    if not (run.got and run.got.rev == rev) then run.got = { rev = rev, parts = {}, at = now() } end
    run.got.at = now()
    send("G", rev .. "," .. math.floor(now() * 10))
end
function TW.sendMap()
    local m = TW.run.map
    local n = math.ceil(#m.data / TW.PIECE)
    TW.mapSerial = (TW.mapSerial or 0) + 1      -- 可靠通道按内容去重：重发的带上序号
    local function c(x) return (tostring(x or ""):gsub("[|~\r\n]", " ")) end
    for i = 1, n do
        send("L", string.format("%s,%d,%d,%d,%s|%s~%s|%s", m.rev, i, n, TW.mapSerial, c(m.id), c(m.name), c(m.author), m.data:sub((i - 1) * TW.PIECE + 1, i * TW.PIECE)))
    end
end
function TW.onPiece(data)
    local run = TW.run
    local rev, i, n, id, name, author, body = data:match("^(%x+),(%d+),(%d+),%d+,(%w*)|([^|~]*)~([^|]*)|(.*)$")
    i, n = tonumber(i), tonumber(n)
    local g = run.got
    if run.plan or not (g and g.rev == rev) or n < 1 or n > 20 or i < 1 or i > n then return end
    g.parts[i], g.n, g.at = body, n, now()
    for k = 1, n do if not g.parts[k] then return end end
    local all = table.concat(g.parts)
    run.got = nil
    if R.hash(all) ~= rev then out("!! 登楼：收到的关卡对不上，重新要"); return end
    if not TW.setPlan("custom", { id = id, name = WORDS and WORDS.mask(name) or name, author = WORDS and WORDS.mask(author) or author, data = all }) then
        say(T("当前版本不支持此关卡", "YOUR VERSION CAN'T PLAY THIS LEVEL"), T("请更新模组", "Please update the mod"), 6.0)
        if not mine() then run.noWatch = true; return end
        if mp.setSelfOut then mp.setSelfOut("关卡用不了") end
        TW.onSurrender()
    end
end

-- ---------------------------------------------------------------- 我自己
local function setReady(on, why)
    local run = TW.run
    run.meReady = on
    if isHost() then run.ready[myPid()] = on or nil; sync(true)
    else run.ready[myPid()] = on or nil; send("R", run.floor .. "," .. (on and 1 or 0) .. "," .. math.floor(now() * 10)) end
    out("登楼：%s（%s）", on and "我准备好了" or "取消准备", why)
end
-- F1：准备层 / 休息层 = 准备；打的时候不管（多人模块：连按两次放弃）；其余阶段吃掉，免得误按成放弃
function TW.onF1()
    local run = TW.run
    if not (TW.active() and rule().st == "fight" and run and mine()) or run.phase == "fight" or rule().my == 2 then return false end
    if run.phase ~= "prep" then return true end
    if run.meReady and run.ready[myPid()] then setReady(false, "F1"); say(T("已取消准备", "NOT READY"), "", 1.5); return true end
    setReady(true, "F1")
    say(T("已准备", "READY"), #crew() > 1 and T("等待队友", "Waiting for your teammate") or "", 1.5)
    return true
end
function TW.noQuit() return TW.active() and TW.run ~= nil and TW.run.phase ~= "fight" end      -- 小界面底部不画"弃权"（这时 F1 是准备）
function TW.pick(i, why)
    local run = TW.run
    if not (run and run.phase == "pick" and run.offer and not run.mePicked and run.offer[i]) then return false end
    run.mePicked = run.offer[i].id
    BODY.addPerk(p1(), run.mePicked)
    say(T("已选择", "CHOSEN"), T(run.offer[i].zh, run.offer[i].en), 2.0)
    run.picked[myPid()] = true
    send("P", run.floor .. "," .. math.floor(now() * 10) .. "," .. run.mePicked)
    run.perks[myPid()] = (run.perks[myPid()] and run.perks[myPid()] .. "." or "") .. run.mePicked
    out("登楼：三选一 %d（%s）", i, tostring(why))
    return true
end
function TW.onSurrender()
    local run = TW.run
    if not run then return end
    run.out[myPid()] = true
    send("O", tostring(math.floor(now() * 10)))
    out("登楼：我放弃了，打完 %d 层", run.cleared)
    if isHost() then sync(true) end
end
function TW.giveUp()      -- 面板里的"放弃"（休息时用），3 秒内点两次
    if not (TW.active() and TW.run and rule().my ~= 2) then return end
    if not (TW.giveAt and now() - TW.giveAt < 3.0) then TW.giveAt = now(); say(T("再次点击放弃本局", "CLICK AGAIN TO GIVE UP"), "", 2.5); return end
    TW.giveAt = nil
    if mp.setSelfOut then mp.setSelfOut("登楼放弃") end
    TW.onSurrender()
end
-- 血打空了（多人模块问）：一律先倒地；队友打完这层就站起来（enter → standUp），全倒下就结束
function TW.downHold(killer)
    local run = TW.run
    if not run or run.phase == "over" then return true end
    TW.down = true
    if isHost() then run.downs = run.downs + 1 else send("W", tostring(math.floor(now() * 10))) end
    out("登楼：我倒下了（第 %d 层）", run.floor)
    if not run.myHurt then      -- 倒下 = 这层挨过打，怎么倒的都算（持续伤害耗死的没有挨打记录）
        run.myHurt, run.hurt[myPid()] = true, true
        if not isHost() then send("U", run.floor .. "," .. math.floor(now() * 10)) end
    end
    if #crew() > 1 then
        say(T("你倒下了", "YOU ARE DOWN"), T("队友通过本层后，你将以半血复活", "You get back up at half HP when your teammate clears this floor"), 4.0)
    end
    return true
end
-- 自己锁血：打的时候挂着（不然会真死、被送回铃铛换图）；准备层撤掉——挂着时游戏的 Esc 菜单打不开、没法换装
function TW.selfLock() return not (TW.active() and TW.run and TW.run.phase == "prep" and TW.loaded()) end
-- 人掉到地图下面：放回场边，不然游戏直接判死（12-23 用户看到"掉地图外了"）。只认"从最后站着的地方往下掉了 15 米以上"：
-- 入口外的楼梯可以随便下，用户说当一种逃课、能接受，所以不按离中心多远 / 站多低来拉
TW.FALL_MAX = 1500.0
function TW.keepIn(a, tn)
    if not a or tn - (TW.keepAt or -1e9) < 0.1 then return end
    TW.keepAt = tn
    local ok, l, falling = pcall(function() return a:K2_GetActorLocation(), a.CharacterMovement:IsFalling() end)
    if not ok or not l then return end
    local A = MOBS.ARENA
    local dx, dy = l.X - A.x, l.Y - A.y
    -- 打的时候走下楼梯：提醒一句（用户 12-23）。回到场上才会再提醒，两次至少隔 20 秒
    if not falling then
        local down = l.Z < A.z - 100 and dx * dx + dy * dy > 2600 ^ 2
        if not down then TW.onStairs = false
        elseif not TW.onStairs and TW.run and TW.run.phase == "fight" then
            TW.onStairs = true
            if tn - (TW.stairsAt or -1e9) >= 20 then TW.stairsAt = tn; say(T("逃课也是要花时间的哦", "CHEESING COSTS TIME TOO"), "", 3.0) end
        end
    end
    if not falling or not TW.stoodZ or l.Z > TW.stoodZ then TW.stoodZ = l.Z; return end
    if TW.stoodZ - l.Z < TW.FALL_MAX then return end
    local k = math.min(1, 2000 / math.max(1, math.sqrt(dx * dx + dy * dy)))
    out("登楼：我掉到地图下面了（往下掉了 %.0f 米），放回场边", (TW.stoodZ - l.Z) / 100)
    TW.stoodZ = nil
    pcall(function() a:K2_SetActorLocation({ X = A.x + dx * k, Y = A.y + dy * k, Z = A.z + 150 }, false, {}, true) end)
end
function TW.lockStep(force)
    local a = p1()
    if not a or not mine() or not TW.loaded() then return end
    if not force and now() - (TW.lockAt or -1e9) < 0.5 then return end
    TW.lockAt = now()
    local on = (tonumber((G.attrOf(a, "Health_Min"))) or 0) > 0
    if TW.selfLock() then
        if not on then
            if mp.lockSelf then mp.lockSelf() end
            local ge = (tonumber((G.attrOf(a, "Health_Min"))) or 0) <= 0 and G.geLockHealthClass and G.geLockHealthClass()
            if ge then pcall(G.geApplyCls, a, ge, 1.0) end
        end
    elseif on then
        if mp.unlockSelf then mp.unlockSelf("登楼休息层") end
        local ge = (tonumber((G.attrOf(a, "Health_Min"))) or 0) > 0 and G.geLockHealthClass and G.geLockHealthClass()
        if ge then pcall(G.geRemoveCls, a, ge) end
    end
end

-- ---------------------------------------------------------------- 存档：进 / 出
function TW.loaded() local S = ROY.SAVE; return TW.inSave == true and not TW.stale and S ~= nil and S.trial ~= nil and S.trial.tower == true and S.state == "royale" and not S.busy end
function TW.tick()      -- 1 秒一次，不管在不在对局里
    TW.homeStep()
    local S = ROY.SAVE
    if not S then return end
    local st = rule().st
    if TW.active() and (st == "cd" or st == "fight") then
        TW.idleAt = nil
        if TW.stale and S.trial and S.trial.tower and S.inRoyale() then      -- 退出后马上又回来，人还在上一次的临时存档里：先切回去，再重新进
            if not S.busy then TW.stale, TW.inSave = nil, false; S.leave("登楼重新进场") end
            return
        end
        TW.stale = nil
        if TW.enterMid ~= rule().mid then TW.enterMid, TW.enterN, TW.enterAt, TW.gaveUp, TW.inSave = rule().mid, 0, now(), nil, false end
        if mine() and rule().my ~= 2 and not S.inRoyale() and not S.busy and not S.post and not S.lwait and not TW.inSave and not (mp.traveling and mp.traveling()) then
            local no, noSub
            if S.blocked then no, noSub = S.blocked() end      -- 六十六天存档：再试也切不进去（§561）
            if no or TW.enterN >= TW.ENTER_TRIES and now() - (TW.enterAt or 0) >= TW.ENTER_SEC then
                if not TW.gaveUp and st == "fight" then
                    TW.gaveUp = true
                    if no then out("登楼：六十六天存档，不切换，这局不打了")
                    else out("!! 登楼：试了 %d 次都没切到临时存档，这局不打了", TW.enterN) end
                    say(no or T("未能切换至临时存档，本局取消", "COULD NOT SWITCH TO THE TEMPORARY SAVE"), noSub or T("原进度未受影响", "Your progress is untouched"), 6.0)
                    if mp.setSelfOut then mp.setSelfOut("切不了存档") end
                    TW.onSurrender()
                end
                return
            end
            TW.enterN = TW.enterN + 1
            local idx = 0
            for i, pid in ipairs(crew()) do if pid == myPid() then idx = i - 1 end end
            local pos = { level = TW.START.level, X = TW.START.X - idx * 300, Y = TW.START.Y, Z = TW.START.Z, yaw = TW.START.yaw }
            local ok, msg = S.enter("登楼", true, { slot = TW.SLOT, level = pos.level, pos = pos, name = T("登楼", "THE TOWER"), mutate = BODY.mutate, tower = true,
                onLoaded = function()
                    TW.inSave = true
                    out("登楼：到场地了")
                    if TW.active() and TW.run then
                        TW.run.arrived[myPid()] = true
                        TW.arriveAt = nil
                    end
                end })
            if not ok then out("登楼：还没切成存档（第 %d 次）：%s", TW.enterN, tostring(msg)) end
        end
        return
    end
    -- 不在登楼对局里，人还在登楼的临时存档：切回自己的（离开房间、取消、打完都走这条）
    if S.trial and S.trial.tower and S.inRoyale() and not S.busy then
        TW.idleAt = TW.idleAt or now()
        local wait = now() - TW.idleAt
        local ui = ROY.uiBusy and ROY.uiBusy()
        if wait >= TW.LEAVE_SEC and (not ui or wait >= 60) then
            TW.idleAt, TW.inSave, TW.stale = nil, false, nil
            S.leave("登楼结束")
        end
    else TW.idleAt = nil end
end

-- ---------------------------------------------------------------- 每拍
function TW.step(tn)
    if rule().st ~= "fight" and rule().st ~= "cd" then return end
    if not TW.run or TW.run.mid ~= rule().mid then newRun() end
    if rule().st ~= "fight" then return end
    local run = TW.run
    if tn - (run.stepAt or -1e9) < TW.STEP_SEC then return end
    local dt = run.stepAt and math.min(0.5, tn - run.stepAt) or 0
    run.stepAt = tn
    local host = isHost()
    if host and not part(myPid()) then      -- 观众不接房（联机程序选房主时就排除了），万一轮到了：直接结束
        out("!! 登楼：观众成了房主，这局直接结束")
        if mp.finishMatch then mp.finishMatch("观众不接房") end
        return
    end
    if host and not run.host then      -- 我接任房主
        run.host = true
        run.sentAt, run.serial = -1e9, (run.seen or 0) + 100
        if run.wait[myPid()] then      -- 我刚回来、还没上场，队友又走了：这层从头打
            run.wait[myPid()] = nil
            if run.phase == "fight" then go("prep", run.floor, "队友走了，这层重打") end
        elseif run.phase == "fight" then MOBS.promote() end
        out("登楼：我接任房主，从第 %d 层（%s）接着打", run.floor, run.phase)
    elseif not host then run.host = false end
    if mine() then run.me = myPid() end
    if mine() and TW.loaded() and run.late and run.plan then TW.catchUp(tn) end
    if mine() and TW.loaded() and not run.late and run.plan then
        run.arrived[myPid()] = true
        if (run.phase == "load" or run.wait[myPid()] or run.phase == "prep" and run.floor == 1 and run.bind ~= 0) and not host and tn - (TW.arriveAt or -1e9) >= 2.0 then
            TW.arriveAt = tn
            local rk = ROY.rankedSvc and ROY.rankedSvc()
            send("A", (rk and rk.myPid and tostring(rk.myPid()):match("^%x*") or "") .. "," .. math.floor(tn * 10) .. ",b1")
        elseif host and others() and not run.rkSent and run.phase ~= "load" and next(run.wait) == nil then
            run.rkSent = true
            local rk = ROY.rankedSvc and ROY.rankedSvc()
            send("A", (rk and rk.myPid and tostring(rk.myPid()):match("^%x*") or "") .. "," .. math.floor(tn * 10) .. ",b1")
        end
        BODY.step(tn, run.phase ~= "fight")
        if not BODY.busy() then BODY.persistStep(p1(), tn); BODY.dmgStep(tn) end
        BODY.potSync()
        BODY.potDry()
        TW.lockStep()
        local a = p1()
        if run.phase ~= "load" and run.phase ~= "over" then TW.keepIn(a, tn) end
        if run.halfTill then
            local hp, mx = a and tonumber((G.attrOf(a, "Health"))), a and tonumber((G.attrOf(a, "Health_Max")))
            if TW.cheat or tn >= run.halfTill or run.phase == "fight" and not run.wait[myPid()] then run.halfTill = nil
            elseif hp and mx and hp >= mx - 0.5 then BODY.setAttr(a, "Health", mx * TW.REVIVE_HP); out("登楼：游戏把血补满了，压回半血") end
        end
        if BODY.cheatStep(a, TW.cheat == true) and not run.tested then run.tested = true; send("T", tostring(math.floor(tn * 10))) end
        if run.phase ~= "load" and run.phase ~= "over" then BODY.accStep(a, TW.accN(run)) end
        if run.phase == "prep" then BODY.clean(a) end
        if run.phase == "fight" and not run.wait[myPid()] then
            local hp = a and tonumber((G.attrOf(a, "Health")))
            if hp and run.lastHp and hp < run.lastHp - 1 and not run.myHurt and BODY.wasHit(a) then
                run.myHurt, run.hurt[myPid()] = true, true
                if not host then send("U", run.floor .. "," .. math.floor(tn * 10)) end
            end
            run.lastHp = hp
            BODY.deflectStep(a)
        elseif run.phase == "pick" and run.offer and not run.mePicked and run.till and tn >= run.till then
            TW.pick(R.rng(run.plan.seed .. run.floor .. myPid())(3), "没选，自动")
        end
        if rule().my == 1 and run.phase ~= "fight" and run.phase ~= "over" then standUp("这层打完了") end
        MOBS.step(tn)
    end
    if not mine() then TW.watchStep(tn) end
    if host then
        hostStep(tn, dt)
        if TW.run then sync(false) end
    end
end

-- ---------------------------------------------------------------- 观众（12-24 用户："其他人进来是观战么，能看到我和怪物么" → 做）
-- 观众留在自己的存档里，走游戏传送到联机大厅（就是这块场地），镜头跟着打的人（多人模块）。怪照队友那套摆替身，
-- 但不报伤害、不碰自己的角色。来之前站在哪由"附近"记着（hub_back），离开房间时送回去
local function hub() return rawget(_G, "ONLINE") end
function TW.atScene()
    local H = hub()
    if TW.loaded() or not (H and H.atHub) then return false end
    local ok, yes = pcall(H.atHub)
    return ok and yes == true
end
function TW.saveBusy()
    local S = ROY.SAVE
    return S == nil or S.busy ~= nil and S.busy ~= false or S.post or S.lwait or S.inRoyale() or (mp.busy and mp.busy()) or (mp.traveling and mp.traveling()) or false
end
local function goWatch(tn)
    local run, H = TW.run, hub()
    if run.noWatch or not (H and H.goHub) or run.phase == "over" or TW.saveBusy() then return end
    if (run.watchN or 0) >= TW.WATCH_TRIES or tn - (run.watchAt or -1e9) < TW.WATCH_GAP then return end
    if tn - run.at < 5.0 and not (mp.watchOnly and mp.watchOnly(myPid())) then return end      -- 可能是退出的人刚回来，等房主认出来，别白传一趟
    run.watchN, run.watchAt = (run.watchN or 0) + 1, tn
    if mp.unlockSelf then mp.unlockSelf("去登楼场地观战（游戏会自动存档）") end
    local ok, msg = pcall(H.goHub)
    local went = ok and mp.traveling ~= nil and mp.traveling() == true
    if went then
        TW.brought = true
        say(T("前往登楼场地观战", "GOING TO THE ARENA TO WATCH"), T("将自动存档；离开房间后返回原处", "The game saves first; you go back when you leave the room"), 5.0)
    end
    out("登楼：去场地观战（第 %d 次）%s", run.watchN, went and "" or "，没走成：" .. tostring(msg))
end
function TW.watchStep(tn)
    local run = TW.run
    local function ask()
        run.asked = tn
        send("V", tostring(math.floor(tn * 10)))
    end
    if not run.plan or not run.seen then      -- 还不知道玩哪种、打到哪
        if tn - (run.asked or -1e9) >= 2.0 then ask() end
        return
    end
    if tn - (run.sceneAt or -1e9) >= 1.0 then
        run.sceneAt = tn
        if TW.atScene() then
            if not run.scene then
                run.scene = MOBS.natives()      -- 我这个存档里场地上本来就有的，收召唤物时不碰
                out("登楼：到场地了，观战")
                MOBS.preload(run.plan.preload(run.floor, run.team == 2))
                ask()      -- 动作名单在我来之前就发过了
            end
            -- 传送换了世界，怪的名单跟着清掉了：这一层重新列一遍，位置和死活等下一包
            if run.phase == "fight" and #MOBS.defs == 0 then MOBS.begin(run.plan.floor(run.floor, run.duo), run.mul or R.hpMul(run.team), run.alive or R.aliveMax(run.team)) end
        else run.scene = nil end
    end
    if run.scene then MOBS.step(tn) elseif run.phase ~= "load" then goWatch(tn) end
end
function TW.homeStep()      -- 1 秒一次：离开房间了，还站在送他来的场地上 → 送回来之前的地方
    if not TW.brought then return end
    local H = hub()
    if TW.active() or mp.inMp and mp.inMp() then TW.homeAt = nil; return end
    TW.homeAt = TW.homeAt or now()
    if now() - TW.homeAt < 3.0 or TW.saveBusy() then return end
    TW.homeAt, TW.brought = nil, nil
    if not TW.atScene() or not H.leaveHub then return end      -- 已经自己走了
    if mp.unlockSelf then mp.unlockSelf("观战结束回原处") end
    local ok, msg = pcall(H.leaveHub)
    out("登楼：观战结束，%s", ok and tostring(msg) or "!! 送回出错 " .. tostring(msg))
end
-- ---------------------------------------------------------------- 退出 / 回来（12-23 用户："退出的人能回来接着打"、"直接退出房间也交成绩"）
-- 回来的人：多人模块认出是同一个人（MP.seatOf）→ 房主 canReturn / onSeat 把旧编号换成新编号 → 他切到临时存档、一次补齐成长和强化 →
-- 等这一层打完再上场（run.wait）。半血回来（和倒下后复活的人一样），药是离开时剩的，免得靠退出重进回血回药
function TW.canReturn(old) local run = TW.run; return run ~= nil and run.phase ~= "over" and not run.out[old] end
function TW.seatMove(new, old)
    local run = TW.run
    if new == old or not run then return end
    for _, t in ipairs({ run.rk, run.perks }) do if t[old] ~= nil then t[new], t[old] = t[old], nil end end
    for _, t in ipairs({ run.ready, run.picked, run.arrived, run.hurt, run.wait, run.bindOk }) do t[old] = nil end
end
function TW.onSeat(new, old)
    local run = TW.run
    if not run then return end
    TW.seatMove(new, old)
    run.arrived[new] = nil
    if run.phase == "load" then run.at = now() end      -- 重新等他进场
    if run.phase ~= "load" and not (run.phase == "prep" and run.floor == 1) then run.wait[new] = true else run.wait[new] = nil end
    run.backs = run.backs or {}
    run.backs[new] = { old = old, perks = run.perks[new] or "" }
    MOBS.renames()
    say(string.format(T("%s 已归队", "%s IS BACK"), nameOf(new)), T("通过本层后上场", "Joins after this floor"), 3.0)
    out("登楼：%s 回来了（原来 %d 号），强化：%s", nameOf(new), old, run.perks[new] or "没选过")
    sync(true)
end
function TW.catchUp(tn)      -- 我回来了，已经在临时存档里：把成长、兵器等级、强化、药一次补齐
    local run = TW.run
    run.lateAt = run.lateAt or tn
    if run.phase == "load" and tn - run.lateAt < 5.0 or not run.back and tn - run.lateAt < 5.0 then return end      -- 等房主说现在第几层、选过什么
    run.late, run.applied = nil, run.cleared
    local a, lf = p1(), TW.left
    if not (lf and lf.key == run.key) then lf = nil end
    BODY.clean(a, true)
    BODY.applyStats(a, run.plan.grown(run.cleared + 1), true, "回来")
    local n = 0
    for id in (run.back and run.back.perks or ""):gmatch("%a+") do if BODY.addPerk(a, id) then n = n + 1 end end
    run.perks[myPid()] = run.back and run.back.perks ~= "" and run.back.perks or nil
    gear(run.floor, "回来")
    BODY.potFill("回来", lf and lf.pots or { 1, 1 })
    local mx = tonumber((G.attrOf(a, "Health_Max")))
    if mx then BODY.setAttr(a, "Health", mx * TW.REVIVE_HP) end
    run.halfTill = tn + 12      -- 12-23 17:04 实测：读完档约 5 秒后游戏自己补满一次，那次压回来（TW.step）
    MOBS.preload(run.plan.preload(run.floor, run.team == 2))
    say(T("欢迎归来", "WELCOME BACK"), run.wait[myPid()] and T("通过本层后上场", "You join when this floor is cleared") or "", 4.0)
    out("登楼：回来补齐：打完 %d 层，强化 %d 项，半血，药 %s", run.cleared, n, lf and "接着离开时剩的" or "各 1 次")
    TW.lockStep(true)
end
function TW.quit()      -- 这一局没打完就收尾：退出房间 / 取消
    local run = TW.run
    if not run or run.phase == "over" or run.phase == "load" then return end
    if TW.loaded() and not run.late then TW.left = { key = run.key, pots = BODY.potLeft() } end
    if run.submitted or run.cleared < 1 or not run.me then return end      -- run.me：这局上过场的人才有
    -- 双人也交：队友打完还会再交，一队只留最好的（只让留下的人交的话，两人前后脚退出就谁都没交）
    out("登楼：没打完就退出了，按打完 %d 层交成绩", run.cleared)
    TW.submit()
end
function TW.onFight() if not TW.run or TW.run.mid ~= rule().mid then newRun() end end
function TW.onStop(why)
    if not TW.run then return end
    TW.quit()
    MOBS.stop()
    BODY.reset()
    TW.run, TW.down, TW.stale = nil, nil, true
    out("登楼：收尾（%s）", tostring(why))
end
function TW.onMapLoad()
    MOBS.forget()
    if TW.run then TW.run.scene, TW.run.sceneAt = nil, nil end
    TW.lockAt = nil
end

-- ---------------------------------------------------------------- 多人模块问的
function TW.teamMode() return "all" end
function TW.capacity() return TW.active() and team() or TW.cfg.team end
function TW.minPlayers() return TW.cfg.team == 2 and 2 or nil end
function TW.fixedSize() return TW.ROOM end
function TW.canStart(parts)
    local S = ROY.SAVE
    if not S then return false, T("里武林存档模块未载入", "HIDDEN WULIN SAVE MODULE MISSING") end
    local h = ROY.leavingHint and ROY.leavingHint()
    if h then return false, h end
    if S.busy or S.post or S.lwait or S.inRoyale() then return false, T("存档切换中，请稍候", "SAVE STILL SWITCHING, TRY AGAIN") end
    if TW.cfg.variant == "custom" and not (TW.cfg.map and R.decode(TW.cfg.map.data)) then return false, T("请先选择自定义关卡（房间面板 → 关卡）", "PICK A CUSTOM LEVEL FIRST (ROOM PANEL → LEVEL)") end
    if type(parts) == "table" and next(parts) ~= nil and not parts[myPid()] then      -- 玩哪种、束缚、关卡都在房主这台，他得上场
        return false, T("房主须亲自上场；如需观战，请由对方创建房间", "THE HOST HAS TO PLAY: TO WATCH SOMEONE, LET THEM HOST")
    end
    if TW.cfg.team == 2 and type(parts) == "table" and count(parts) < 2 then return false, T("双人模式需 2 人方可开局", "DUO NEEDS 2 PLAYERS") end
    if TW.cfg.team == 2 and TW.cfg.variant ~= "custom" and mp.peerCap and type(parts) == "table" then      -- 队友是旧版：他按原来的名单摆怪，多出来的看不见
        for pid in pairs(parts) do
            if pid ~= myPid() and not mp.peerCap(pid, "tower_duo2") then
                return false, string.format(T("%s 的模组版本过旧，请更新后再开双人", "%s'S MOD IS TOO OLD FOR DUO: ASK FOR AN UPDATE"), nameOf(pid))
            end
        end
    end
    if TW.easeNow() > 1 and mp.peerCap and type(parts) == "table" then      -- 队友是旧版：他那边怪的血不会变，还会把成绩当正常档交上去
        for pid in pairs(parts) do
            if pid ~= myPid() and not mp.peerCap(pid, "tower_ease") then
                return false, string.format(T("%s 的模组版本不支持此难度，请改回正常或更新", "%s'S MOD IS TOO OLD FOR DIFFICULTIES: USE NORMAL OR ASK FOR AN UPDATE"), nameOf(pid))
            end
        end
    end
    return true
end
function TW.recName(r)
    local n = r.en and T(r.name, r.en) or ROY.dispName and ROY.dispName(r.name) or r.name
    return (n:gsub("（隐藏 · 一阶段）", "（一阶段）"):gsub("（隐藏 · 二阶段）", "（真龙之躯）"))
end
-- 这层是谁：一起上的几只连着写；守底两阶段的只写一阶段（二阶段是谁不剧透），后面注明。顶层左殇照旧只写一阶段
function TW.bossLine(pl, sep)
    local t = {}
    for _, x in ipairs(pl.list) do if not x.after and (x.kind == "boss" or x.kind == "comp") then t[#t + 1] = TW.recName(x.rec) end end
    local s = table.concat(t, sep or " + ")
    if pl.phases then s = s:gsub("：第一阶段", ""):gsub(",? ?%(?[Pp][Hh][Aa][Ss][Ee] 1%)?", "") .. T("（两阶段）", " (2 PHASES)") end
    return s
end
function TW.uiWant() return mine() and rule().my ~= 2 and not (TW.run and TW.run.phase == "prep" and TW.loaded()) end
function TW.fighting() return rule().st == "fight" and mine() and rule().my == 0 and TW.run ~= nil and TW.run.phase == "fight" and not TW.run.wait[myPid()] end
function TW.travelF1() return false end
function TW.holdTravel() return TW.active() end

-- ---------------------------------------------------------------- 屏幕
local GOLD, WHITE, RED, GREEN, GRAY = { R = 255, G = 206, B = 120, A = 255 }, { R = 240, G = 236, B = 228, A = 255 }, { R = 255, G = 96, B = 96, A = 255 },
    { R = 110, G = 230, B = 140, A = 255 }, { R = 170, G = 166, B = 158, A = 255 }
-- Boss Rush：准备 / 休息 / 选强化时写出下一层是谁（12-23 用户）。单只 Boss 没有组合名，一行写完
local function nextUp(P, f, mid)
    if not (P.shown and f <= P.top and P.shown(f)) then return end
    local d = P.floor(f)
    local who = TW.bossLine(d, "  +  ")
    mid(string.format(T("下一关（第 %d 层）：%s", "NEXT (FLOOR %d): %s"), f, d.name and T(d.name[1], d.name[2]) or who), GOLD, 0.85)
    if d.name then mid(who, GOLD, 0.75) end
end
function TW.nextRows()      -- 三选一窗口底下写的下一关
    local t, run = {}, TW.run
    nextUp(run.plan, run.floor + 1, function(s) t[#t + 1] = s end)
    return t
end
local function times(code) return string.format("×%.2f", R.bindPct(code) / 100) end
function TW.resultText(l)
    return string.format(l.cleared >= l.top and T("登顶！全部 %d 层", "TOP REACHED! ALL %d FLOORS") or T("通过 %d 层", "%d FLOORS CLEARED"), l.cleared),
        string.format(T("用时 %s · Boss %d · 击杀 %d · 倒下 %d 次", "TIME %s · BOSSES %d · KILLS %d · DOWNED %d"), fmt(l.sec), l.bosses, l.kills, l.downs),
        l.pts and (string.format(T("折算 %s 分", "SCORE %s"), R.pts(l.pts)) .. ((l.bind or 0) ~= 0 and "  ·  " .. T("束缚 ", "VOWS ") .. times(l.bind) or "")) or (l.ease or 1) > 1 and T("难度：", "DIFFICULTY: ") .. easeText(l.ease) or false,
        (l.bind or 0) ~= 0 and T("束缚：", "VOWS: ") .. R.bindText(l.bind, T) or nil      -- 单独一行：五项全带时和分数写在一行会伸到右边那一栏里
end
function TW.hudRows(tn)
    local rows, run = {}, TW.run
    local function side(c, col, size) rows[#rows + 1] = { c = c, col = col or WHITE, size = size or 0.75, nolog = true } end
    local function mid(c, col, size) rows[#rows + 1] = { c = c, col = col or WHITE, size = size or 0.8, center = true, nolog = true } end
    if not run then
        if TW.last then
            local a, b, c, d = TW.resultText(TW.last)
            mid(a, GOLD, 1.1); mid(b, WHITE, 0.75)
            if c then mid(c, GOLD, 0.8) end
            if d then mid(d, GRAY, 0.7) end
        end
        return rows
    end
    if not mine() then      -- 观众
        side(run.scene and T("观战中", "SPECTATING") or (run.watchN or 0) > 0 and mp.traveling and mp.traveling() and T("正在去场地…", "ON THE WAY TO THE ARENA...")
            or hub() and not run.noWatch and (run.watchN or 0) < TW.WATCH_TRIES and T("观战：等待前往场地", "SPECTATING: WAITING TO GO TO THE ARENA")
            or T("登楼：无法观看场内", "TOWER: CAN'T SEE THE ARENA"), GRAY, 0.7)
        if run.phase == "load" or not run.plan then mid(T("等待玩家入场…", "WAITING FOR THE PLAYERS..."), WHITE, 0.8); return rows end
    end
    if run.phase == "load" or not run.plan then
        if run.plan then mid(string.format(T("%s · 共 %d 层", "%s · %d FLOORS"), varName(run), run.plan.top), GOLD, 0.9) end
        mid(TW.loaded() and T("等待队友入场…", "WAITING FOR YOUR TEAMMATE...") or T("正在切换至临时存档…", "SWITCHING TO THE TEMPORARY SAVE..."), WHITE, 0.8)
        return rows
    end
    if mine() and (run.late or run.wait[myPid()]) then
        mid(run.late and T("正在重返本局…", "RETURNING TO THE MATCH...") or string.format(T("已归队，通过第 %d 层后上场", "BACK IN: YOU JOIN AFTER FLOOR %d"), run.floor), GREEN, 0.85)
    end
    local rem = run.remain
    if run.phase == "fight" and not isHost() then rem = rem - math.min(2, tn - (run.syncAt or tn)) end
    local P = run.plan
    side(run.floor >= P.top and string.format(T("%s · 顶层", "%s · TOP FLOOR"), varName(run)) or string.format(T("%s · 第 %d / %d 层", "%s · FLOOR %d / %d"), varName(run), run.floor, P.top), GOLD, 0.9)
    if run.ease > 1 then side(easeText(run.ease), GOLD, 0.65) end
    side(string.format(T("剩余 %s", "TIME %s"), fmt(rem)) .. (run.phase ~= "fight" and T("（计时暂停）", " (PAUSED)") or ""), run.phase == "fight" and rem <= 30 and RED or WHITE, 0.9)
    if TW.cheat then side(T("测试：攻击 10000 · 无敌", "TEST: 10000 ATK, INVULNERABLE"), RED, 0.7) elseif run.tested then side(T("已启用测试，不计入排行", "TESTED, NOT RANKED"), GRAY, 0.7) end
    if run.gain and tn - run.gain.at < 2.0 then side("+" .. R.pts(run.gain.sec * 100) .. T(" 秒", " s") .. (run.gain.nohit and T(" 无伤", " NO HIT") or ""), GREEN, 0.7) end
    side(string.format(T("怪物 %d 级", "ENEMIES LV %d"), P.level(run.floor)), WHITE, 0.75)
    local wl = mine() and BODY.weaponLv()
    if wl then side(string.format(T("兵器 %d 级", "WEAPONS LV %d"), wl) .. (BODY.snap and T(" 已铸魂", " AWAKENED") or wl >= R.WEAPON_CAP and T("（满）", " (MAX)") or ""), WHITE, 0.75) end
    if run.phase == "fight" and not run.wait[myPid()] and #MOBS.defs > 0 then side(string.format(T("剩余 %d 只", "%d LEFT"), MOBS.left()), WHITE, 0.7) end
    if BODY.pdShow and tn - BODY.pdShow.at < 1.5 and BODY.pdShow.hp >= 1 then side(string.format(T("精防回血 +%d", "DEFLECT HEAL +%d"), math.floor(BODY.pdShow.hp + 0.5)), GREEN, 0.75) end
    local pk = BODY.perkText(T)
    if pk then side(pk, GRAY, 0.6) end
    if run.bind ~= 0 then
        side(T("束缚 ", "VOWS ") .. times(run.bind), GOLD, 0.7)
        if run.phase ~= "over" and not (run.phase == "prep" and run.floor == 1) then side(R.bindText(run.bind, T), GRAY, 0.6) end      -- 这两处中间已经写了
    end
    if run.phase == "prep" then
        local men, n = crew(), 0
        for _, pid in ipairs(men) do if run.ready[pid] then n = n + 1 end end
        -- 版式是用户 12-23 在截图上标的：标题 / 换装 + 饰品几件 / 饰品名字 / 下一关
        mid(run.floor == 1 and T("准备层", "PREPARATION") or T("休息层", "REST"), WHITE, 1.1)
        if not mine() then mid(string.format(T("玩家整备中，已准备 %d / %d", "PLAYERS ARE GEARING UP, READY %d / %d"), n, #men), WHITE, 0.85)
        elseif run.ready[myPid()] then
            mid(MOBS.preloading() > 0 and string.format(T("正在载入怪物（剩余 %d 种）", "LOADING ENEMIES (%d LEFT)"), MOBS.preloading()) or string.format(T("已准备 %d / %d", "READY %d / %d"), n, #men), GREEN)
        else
            local n = TW.accN(run)
            mid(n > 0 and string.format(T("可更换装备，饰品前 %d 件生效 · F1 准备", "GEAR UP · ACCESSORIES: %d · F1 TO READY"), n)
                or T("可更换装备，饰品不生效 · F1 准备", "GEAR UP · ACCESSORIES OFF · F1 TO READY"), WHITE, 0.85)
        end
        local at = mine() and BODY.accText(T, TW.accN(run))
        if at then mid(at, WHITE, 0.7) end
        if run.floor == 1 then
            if run.bindBad then mid(string.format(T("%s 的模组版本不支持束缚，请移除束缚或更新", "%s'S MOD IS TOO OLD FOR VOWS: REMOVE THEM OR ASK FOR AN UPDATE"), nameOf(run.bindBad)), RED, 0.8)
            elseif run.bind ~= 0 then mid(T("束缚：", "VOWS: ") .. R.bindText(run.bind, T), GOLD, 0.7)      -- 倍率右边那栏有
                local g = run.ease == 1 and TW.goalText(T, run.variant, P.top, run.bind)
                if g then mid(g, GRAY, 0.7) end
            elseif isHost() and run.ease == 1 then mid(T("欲求更高分数，可在 Home 面板施加束缚", "WANT A HIGHER SCORE? ADD VOWS IN THE HOME PANEL"), GRAY, 0.7) end
        end
        nextUp(P, run.floor, mid)
    elseif run.phase == "inter" then mid(string.format(T("%d 秒后第 %d 层", "%d s TO FLOOR %d"), math.ceil(left(run)), run.floor), WHITE)
        local wl2 = P.weaponLevel(run.floor)
        local up = wl2 > P.weaponLevel(math.max(1, run.floor - 1)) and T("兵器升到 %d 级，怪物 %d 级", "WEAPONS UP TO LV %d, ENEMIES LV %d") or nil
        mid(up and string.format(up, wl2, P.level(run.floor)) or string.format(T("怪物 %d 级", "ENEMIES LV %d"), P.level(run.floor)), GREEN, 0.7)
    elseif run.phase == "pick" and TW.PICK and TW.PICK.shown() then      -- 窗口开着：都写在窗口里了
    elseif run.phase == "pick" then
        if run.offer and not run.mePicked then
            mid(string.format(T("选一项强化（%d 秒）", "CHOOSE AN UPGRADE (%d s)"), math.ceil(left(run))), GOLD, 0.9)
            for i, p in ipairs(run.offer) do mid(string.format("%d   %s", i, T(p.zh, p.en)), WHITE, 0.8) end
        else mid(mine() and T("等待队友选择…", "WAITING FOR YOUR TEAMMATE...") or T("玩家选择强化中…", "PLAYERS ARE CHOOSING UPGRADES..."), GRAY) end
        nextUp(P, run.floor + 1, mid)
    elseif run.phase == "over" then
        local l = TW.last or run
        local a, b, c, d = TW.resultText(l)
        mid(T((WHY[l.why] or WHY.time)[1], (WHY[l.why] or WHY.time)[2]), l.why == "win" and GOLD or RED, 0.9)
        mid(a, GOLD, 1.1); mid(b, WHITE, 0.75)
        if c then mid(c, GOLD, 0.8) end
        if d then mid(d, GRAY, 0.7) end
    end
    if run.phase == "fight" then
        if TW.down and rule().my == 1 then
            mid(#crew() > 1 and T("你倒下了 · 队友通过本层后复活", "DOWN · YOU RETURN WHEN YOUR TEAMMATE CLEARS THIS FLOOR") or T("你倒下了", "YOU ARE DOWN"), RED)
        else
            for _, pid in ipairs(crew()) do
                if pid ~= myPid() and state(pid) == 1 then mid(string.format(T("%s 倒下了，通过本层后复活", "%s IS DOWN: CLEAR THIS FLOOR TO BRING THEM BACK"), nameOf(pid)), GREEN, 0.75) end
            end
        end
    end
    return rows
end

-- ---------------------------------------------------------------- 面板
function TW.rulesPages()
    return {
        { T("共三种玩法，由房主在房间面板切换；单双人随房间人数", "THREE MODES, PICKED BY THE HOST; SOLO OR DUO BY ROOM SIZE"),
          T("挑战：51 层，第 5 层 Boss、第 10 层湮灭 Boss，顶层左殇", "CHALLENGE: 51 FLOORS, BOSS EVERY 5TH, ZUO SHANG ON TOP"),
          string.format(T("Boss Rush：%d 层皆为 Boss，16 层起双 Boss，21 层起三 Boss", "BOSS RUSH: %d FLOORS, PAIRS FROM 16, TRIOS FROM 21"), R.RUSH_TOP),
          T("房间上限 4 人：1 至 2 人上场，其余观战", "4 IN A ROOM: 1 OR 2 PLAY, THE REST WATCH"),
          T("自定义：由玩家创作的关卡，可下载或自行编辑", "CUSTOM: PLAYER-MADE LEVELS; DOWNLOAD OR BUILD YOUR OWN"),
          T("挑战与 Boss Rush 均设单人、双人排行榜：先比折算分，再比用时", "CHALLENGE AND BOSS RUSH HAVE SOLO / DUO BOARDS: SCORE, THEN TIME"),
          T("难度：简单 / 极易 / Baby 怪物生命 75% / 50% / 25%，不计入排行", "DIFFICULTY: EASY / VERY EASY / BABY = 75 / 50 / 25% ENEMY HP, UNRANKED"),
          T("自定义不计入排行，各关卡仅记录最高进度的玩家（或队伍）", "CUSTOM LEVELS KEEP ONLY THEIR SINGLE BEST RUN"),
          T("每人限上传一个关卡；修改重传视为新关卡，记录清零", "ONE UPLOAD EACH; UPLOADING A CHANGED LEVEL RESETS ITS RECORD") },
        { string.format(T("初始时限 %s；击败怪物与整层无伤均可加时：", "START WITH %s; KILLS AND NO-HIT FLOORS ADD TIME:"), fmt(R.START)),
          string.format(T("小怪 +%d 秒，精英 +%d，Boss +%d，Boss 同伴 +%d", "MOB +%d s, ELITE +%d, BOSS +%d, BOSS ALLY +%d"), R.KILL.mob, R.KILL.elite, R.KILL.boss, R.KILL.comp),
          string.format(T("整层无伤：+%d–%d 秒，Boss 层 +%d–%d（双人须均无伤）", "NO-HIT FLOOR: MOBS +%d-%d s, BOSS +%d-%d (DUO: BOTH)"), R.NOHIT[1], R.NOHIT[3], R.NOHIT[1] * R.NOHIT_BOSS, R.NOHIT[3] * R.NOHIT_BOSS),
          T("时间耗尽或全员倒下即结束；休息与层间不计时", "ENDS WHEN TIME RUNS OUT OR EVERYONE IS DOWN; RESTS ARE NOT TIMED"),
          T("层间不恢复生命；通过 Boss 层补充 1 瓶药", "NO HEALING BETWEEN FLOORS; BOSS FLOORS REFILL ONE POTION"),
          T("单人时怪物生命减半，双人不减", "HALF ENEMY HP SOLO, FULL HP IN DUO"),
          T("双人：队友通过本层后，倒下者以半血复活", "DUO: A DOWNED PLAYER RETURNS AT HALF HP ONCE THE FLOOR IS CLEARED"),
          T("双人：中途退出后可重返，当前层通过后上场", "DUO: LEFT BY ACCIDENT? REJOIN AND PLAY FROM THE NEXT FLOOR") },
        { T("使用临时存档，开放全部兵器，不影响原进度", "PLAYED ON A TEMPORARY SAVE WITH ALL WEAPONS; YOUR PROGRESS IS UNTOUCHED"),
          T("兵器等级随怪物等级同步提升，上限 30 级", "YOU GROW WITH THE ENEMIES: WEAPON LEVEL = ENEMY LEVEL, UP TO 30"),
          T("怪物每升 5 级提升一次属性，共 8 次；挑战每个 Boss 层三选一", "MORE STATS EVERY 5 ENEMY LEVELS; CHALLENGE BOSSES GIVE AN UPGRADE"),
          T("Boss Rush 每层均可休息；15 层前单数层三选一，其后每层皆有", "BOSS RUSH: REST EVERY FLOOR; UPGRADES ON ODD FLOORS, ALL FROM 15"),
          T("怪物超过 40 级后，兵器全部铸魂，此后不再成长", "PAST ENEMY LEVEL 40 ALL WEAPONS ARE AWAKENED; NO MORE GROWTH"),
          T("挑战每层 +1 级，Boss Rush 每层 +2 级，自定义由作者设定", "ENEMIES GAIN 1 LEVEL PER FLOOR, 2 IN BOSS RUSH, CUSTOM VARIES"),
          T("主武器伤害均衡：弱者提升、强者降低，缩小差距", "MAIN WEAPONS EVENED OUT: WEAK ONES UP, STRONG ONES DOWN"),
          T("准备层与休息层可更换装备；饰品初始生效 2 件，逐步开放", "CHANGE GEAR WHILE RESTING; 2 ACCESSORIES AT FIRST, MORE LATER") },
        TW.bindRules(),
    }
end
function TW.rulesItems(items)
    local pages = TW.rulesPages()
    TW.rulesPg = math.min(TW.rulesPg or 1, #pages)
    for _, s in ipairs(pages[TW.rulesPg]) do items[#items + 1] = { label = s } end
    items[#items + 1] = { label = string.format(T("下一页（%d / %d）", "NEXT PAGE (%d / %d)"), TW.rulesPg, #pages), act = function() TW.rulesPg = TW.rulesPg % #pages + 1 end }
end
-- 束缚说明页：数字全从 R.BINDS 现算
function TW.bindRules()
    local t = { T("束缚：于第 1 层开战前选定，限制越多，折算分越高", "VOWS: CHOSEN BEFORE FLOOR 1; MORE LIMITS, HIGHER SCORE"),
                string.format(T("折算分 =（层数 + 登顶奖励）× 倍率；登顶：挑战 +%d，Boss Rush +%d", "SCORE = (FLOORS + TOP BONUS) × RATE; TOP: CHALLENGE +%d, RUSH +%d"), R.BIND_TOP.chal, R.BIND_TOP.rush) }
    for _, b in ipairs(R.BINDS) do
        local s = {}
        for i = 2, #b.steps do s[#s + 1] = R.bindStepText((i - 1) * b.at, b.id, T) .. " +" .. b.add[i] .. "%" end
        t[#t + 1] = T(b.zh, b.en) .. "：" .. table.concat(s, T("，", ", "))
    end
    t[#t + 1] = string.format(T("加成累加，最高 ×%.2f；双人由房主选定，双方一致", "BONUSES ADD UP, ×%.2f AT MOST; IN DUO THE HOST PICKS FOR BOTH"), R.bindPct(R.BIND_MAX) / 100)
    t[#t + 1] = T("自定义关卡可施加束缚，但不折算分数", "CUSTOM LEVELS CAN USE VOWS TOO, BUT HAVE NO SCORE")
    return t
end
function TW.goalText(T_, variant, top, code)      -- 带这些束缚，打到第几层就超过不带束缚登顶
    local g = R.bindGoal(variant, top, code)
    if not g then return nil end
    if g >= top then return T_("登顶方可超越无束缚登顶的成绩", "CLEAR THE TOP TO BEAT A CLEAR WITHOUT VOWS") end
    return string.format(T_("通过第 %d 层即可超越无束缚登顶的成绩", "CLEAR FLOOR %d TO BEAT A FULL CLEAR WITHOUT VOWS"), g)
end
local TOPS = { chal = R.TOP, rush = R.RUSH_TOP }
function TW.bindNow() local run = TW.run; return run and TW.active() and run.bind or TW.cfg.bind end
local function bindVariant() local run = TW.run; return run and TW.active() and run.variant or TW.cfg.variant end
function TW.bindLabel(T_)
    local c = TW.bindNow()
    return T_("束缚：", "VOWS: ") .. (c ~= 0 and times(c) or T_("没带", "NONE"))
end
-- 选束缚的页（按行列表：对局中右边的窄条、旧文字面板）；大界面里另外画（TW.bindDraw）
function TW.bindItems(items)
    local can, c = TW.canBind(), TW.bindNow()
    for _, b in ipairs(R.BINDS) do
        items[#items + 1] = { label = string.format("%s：< %s >  +%d%%", T(b.zh, b.en), R.bindStepText(c, b.id, T), b.add[R.bindStep(c, b.id)]),
            act = can and function() TW.setBind(R.bindNext(TW.bindNow(), b.id)) end or nil }
    end
    items[#items + 1] = { label = string.format(T("折算倍率 %s", "RATE %s"), times(c)), col = GOLD }
    local v = bindVariant()
    local g = TW.easeNow() == 1 and TW.goalText(T, v, TOPS[v], c)
    if g then items[#items + 1] = { label = g } end
    if TW.easeNow() > 1 then items[#items + 1] = { label = T("当前难度不计入排行，亦不折算分数", "THIS DIFFICULTY HAS NO SCORE") } end
    if v == "custom" then items[#items + 1] = { label = T("自定义关卡不折算分数", "CUSTOM LEVELS HAVE NO SCORE") } end
    if can and c ~= 0 then items[#items + 1] = { label = T("全部移除", "REMOVE ALL"), act = function() TW.setBind(0) end } end
    if not can then items[#items + 1] = { label = isHost() and T("第 1 层开战后不可更改", "LOCKED ONCE FLOOR 1 STARTS") or T("由房主选定，双方一致", "THE HOST PICKS FOR BOTH") } end
end
local BWHAT = {
    dmg = { "所有造成的伤害，破防不受影响", "All damage you deal; breaking is unchanged" },
    time = { "击败与无伤所加时间，初始时限不变", "Time gained from kills and no-hit floors; the starting time is unchanged" },
    hp = { "自身生命上限", "Your maximum health" },
    acc = { "生效件数上限，依栏位顺序；初期仅 2 件生效", "How many count, in slot order; early floors start with 2 anyway" },
    med = { "全程无药，击败 Boss 亦不补充", "No potions at all, not even after bosses" },
}
function TW.bindDraw(U)
    local K, C, can, c = U.K, U.COL, TW.canBind(), TW.bindNow()
    U.heading(T("束缚", "Vows"), 60, 128, can and T("自我限制，换取更高折算分", "Limit yourself for a higher score") or isHost() and T("第 1 层开战后不可更改", "Locked once floor 1 starts") or T("由房主选定，双方一致", "The host picks for both"))
    U.box(60, 160, 960, 610)
    local y = 178
    for _, b in ipairs(R.BINDS) do
        local on = R.bindStep(c, b.id)
        U.text(T(b.zh, SENT(b.en)), 86, y + 22, 200, 24, on > 1 and C.GOLD or C.PAPER)
        U.text(K.cut(T(BWHAT[b.id][1], BWHAT[b.id][2]), 17, 690), 290, y + 22, 700, 17, C.MUTE)
        local x = 86
        for i = 1, #b.steps do
            local code = (i - 1) * b.at
            local s = i == 1 and T("无", "Off") or b.id == "med" and T("禁药", "No potions") or SENT(R.bindStepText(code, b.id, T))
            x = x + 12 + U.chip(x, y + 48, s .. (b.add[i] > 0 and "   +" .. b.add[i] .. "%" or ""), i == on, { size = 20,
                act = can and i ~= on and function() TW.setBind(TW.bindNow() + (i - R.bindStep(TW.bindNow(), b.id)) * b.at) end or nil })
        end
        y = y + 116
    end
    U.box(1044, 160, 496, 610)
    U.text(T("折算倍率", "Rate"), 1064, 196, 450, 20, C.MUTE)
    U.text(times(c), 1064, 250, 450, 54, C.GOLD)
    local v = bindVariant()
    local yy = 316
    local function para(s, col) for _, l in ipairs(K.wrap(s, 20, 450, 4)) do U.text(l, 1064, yy, 460, 20, col or C.PAPER); yy = yy + 30 end yy = yy + 10 end
    if v == "custom" then para(T("自定义关卡可施加束缚，但不折算分数。", "Custom levels can use vows, but have no score."))
    elseif TW.easeNow() > 1 then para(T("当前难度不计入排行，施加束缚亦不折算分数。", "This difficulty is not ranked, so vows give no score."))
    else
        para(string.format(T("折算分 =（通过层数，登顶另 +%d）× 倍率", "Score = (floors cleared, +%d for the top) × rate"), R.BIND_TOP[v]))
        local g = TW.goalText(T, v, TOPS[v], c)
        if g then para(SENT(g) .. T("。", "."), C.GOLD) else para(string.format(T("无束缚登顶为 %d 分。", "A full clear without vows is %d points."), TOPS[v] + R.BIND_TOP[v])) end
        para(T("排行榜依折算分排序，同分比较用时。", "The board ranks by score, then time."), C.MUTE)
    end
    if can and c ~= 0 then U.button(1064, 696, 456, 54, T("全部移除", "Remove all"), { size = 20, act = function() TW.setBind(0) end }) end
    U.button(1290, 782, 250, 52, T("返回", "Back"), { size = 21, act = TW.closeBinds })
end
local function board(T_)
    local rk = ROY.rankedSvc and ROY.rankedSvc()
    if not (rk and rk.openTowerFrom) then return nil end
    return { label = T_("登楼排行榜", "TOWER BOARD"), act = function() rk.openTowerFrom("here", TW.cfg.team, TW.cfg.variant) end }
end
function TW.panel(items, T_, brief)      -- 房主的玩法设置；brief = 房间面板里只要能换的那几行
    T_ = T_ or T
    local idle = (rule().st or "idle") == "idle"
    local nextV
    for i, v in ipairs(TW.VARS) do if v == TW.cfg.variant then nextV = TW.VARS[i % #TW.VARS + 1] end end
    items[#items + 1] = { label = string.format(T_("类型：< %s >", "KIND: < %s >"), T_(VAR[TW.cfg.variant][1], VAR[TW.cfg.variant][2])), act = idle and function() TW.setVariant(nextV) end or nil }
    if TW.cfg.variant == "custom" then
        items[#items + 1] = { label = T_("关卡：", "LEVEL: ") .. (TW.cfg.map and TW.cfg.map.name or T_("未选择", "NONE")) .. (idle and TW.openMaps and "…" or ""), act = idle and TW.openMaps or nil }
    end
    items[#items + 1] = { keep = true, label = string.format(T_("人数：< %s >", "PLAYERS: < %s >"), TW.cfg.team == 2 and T_("双人合作", "DUO") or T_("单人", "SOLO"))
        .. (idle and T_("（随房间人数）", " (BY ROOM SIZE)") or "") }      -- 12-29 不能手动选了，见 TW.autoTeam
    if TW.cfg.variant ~= "custom" then
        items[#items + 1] = { label = string.format(T_("难度：< %s >", "DIFFICULTY: < %s >"), easeText(TW.easeNow(), T_)), act = idle and function() TW.setEase(TW.cfg.ease % #EASE + 1) end or nil }
    end
    if TW.openBinds then items[#items + 1] = { label = TW.bindLabel(T_) .. (idle and "…" or ""), act = idle and TW.openBinds or nil } end
    if brief then return end
    if TW.openRules then items[#items + 1] = { label = T_("规则说明…", "RULES..."), act = TW.openRules } end
    local b = board(T_)
    if b then items[#items + 1] = { label = b.label .. "…", act = b.act } end
end
-- 测试开关只在 mp.txt 同目录有 tower_test_on.txt 时出现（和里武林的测试入口一样），发出去的包里没有
TW.TEST_FILE = ctx.mpFile and (ctx.mpFile:gsub("mp%.txt$", "tower_test_on.txt")) or nil
function TW.testOn()
    local ok, f = pcall(io.open, TW.TEST_FILE or "", "r")
    if ok and f then f:close(); return true end
    return false
end
-- 测试：这一层的小怪全换成骑兵（马匪 / 无面枪骑兵轮着来，精英不换），看马会不会自己倒。只单人
function TW.ridePlan(pl)
    local riders, list = {}, {}
    for t = 1, 2 do for _, m in ipairs(d.TIER.mobs(t) or {}) do if tostring(m.path):find("_Rider", 1, true) then riders[#riders + 1] = m end end end
    if #riders == 0 then out("!! 登楼：名单里没有骑兵"); return pl end
    for i, x in ipairs(pl.list) do list[i] = x.kind == "mob" and { rec = riders[(i - 1) % #riders + 1], kind = "mob", after = x.after } or x end
    TW.run.tested = true
    -- 10 级（往上抬）14:36 验证过；往下降的那种只在 1、2 层，所以按这层本来的等级
    local lv = pl.level
    out("登楼：测试，这层小怪换成骑兵，%d 级", lv)
    return { floor = pl.floor, kind = pl.kind, level = lv, list = list }
end
-- 12-29 用户「根据房间人数自动切换单人还是双人」：没开打时按要上场的人数定（MP.autoTeam 调，不管从哪个入口开的房）。
-- 版本太旧、双人开不了的人不算（canStart 会拦），他照旧观战
function TW.autoTeam(pids)
    if TW.active() then return nil end
    local n = 0
    for _, pid in ipairs(pids) do
        if pid == myPid() or not mp.peerCap or (TW.cfg.variant == "custom" or mp.peerCap(pid, "tower_duo2")) and (TW.easeNow() == 1 or mp.peerCap(pid, "tower_ease")) then n = n + 1 end
    end
    local want = n >= 2 and 2 or 1
    if want == TW.cfg.team then return nil end
    TW.setTeam(want)
    return want
end
function TW.setTeam(n)
    TW.cfg.team = n == 2 and 2 or 1
    out("登楼：%s", TW.cfg.team == 2 and "双人" or "单人")
    if mp.tagRefresh then pcall(mp.tagRefresh) end
end
function TW.setVariant(v, map)
    TW.cfg.variant = VAR[v] and v or "chal"
    if map then TW.cfg.map = map end
    out("登楼：房主选 %s%s", VAR[TW.cfg.variant][1], TW.cfg.variant == "custom" and ("「" .. tostring(TW.cfg.map and TW.cfg.map.name or "还没选") .. "」") or "")
    if mp.tagRefresh then pcall(mp.tagRefresh) end
end
function TW.tools(items, T_, mode)      -- 房间面板，人人可见
    if mode ~= "tower" then return end
    T_ = T_ or T
    local run = TW.run
    if TW.active() and run and mine() and rule().my ~= 2 then
        if run.phase == "pick" and run.offer and not run.mePicked then
            for i, p in ipairs(run.offer) do items[#items + 1] = { label = i .. ". " .. T_(p.zh, p.en), act = function() TW.pick(i, "面板") end } end
        elseif run.phase == "prep" then
            items[#items + 1] = { label = run.ready[myPid()] and T_("取消准备（F1）", "NOT READY (F1)") or string.format(T_("准备就绪，前往第 %d 层（F1）", "READY FOR FLOOR %d (F1)"), run.floor), act = TW.onF1 }
            if run.floor == 1 and TW.openBinds then items[#items + 1] = { label = TW.bindLabel(T_) .. "…", act = TW.openBinds } end
        end
        if run.phase ~= "fight" and run.phase ~= "over" then items[#items + 1] = { label = T_("放弃本局（点击两次）", "GIVE UP (CLICK TWICE)"), act = TW.giveUp } end
    end
    if TW.cheat or TW.testRide or TW.testOn() then
        items[#items + 1] = { label = string.format(T_("测试：攻击 10000 + 无敌：< %s >（不计入排行）", "TEST: 10000 ATTACK + INVULNERABLE: < %s > (NOT RANKED)"), TW.cheat and T_("开", "ON") or T_("关", "OFF")),
            act = function() TW.cheat = not TW.cheat; out("登楼：测试开关 → %s", TW.cheat and "开" or "关") end }
        if not others() then
            items[#items + 1] = { label = string.format(T_("测试：小怪替换为骑兵：< %s >（下层生效，不计入排行）", "TEST: ALL MOBS ARE RIDERS: < %s > (FROM NEXT FLOOR, NOT RANKED)"), TW.testRide and T_("开", "ON") or T_("关", "OFF")),
                act = function() TW.testRide = not TW.testRide; out("登楼：测试骑兵 → %s", TW.testRide and "开" or "关") end }
        end
    end
    if TW.openRules then items[#items + 1] = { label = T_("登楼规则说明…", "TOWER RULES..."), act = TW.openRules } end
end
-- 房间标签：人数 s / d，后面 t 挑战 / r Boss Rush / c 自定义（0.36.03 以前只有 t）；正常以外的难度再带 .h2–.h4（旧版认不出，不会误进）
local TAGV = { t = "chal", r = "rush", c = "custom" }
function TW.parseTag(x)
    local a, b, h = tostring(x or ""):match("^([sd])%.([trc])(.*)$")
    local e = h == "" and 1 or tonumber(tostring(h):match("^%.h([2-4])$"))
    if not e then return nil end
    return a, TAGV[b], e
end
local function roomCfg(key, ok) return { key, get = function() return TW.cfg[key] end, set = function(v) v = ok(v); if v ~= nil then TW.cfg[key] = v end end } end
TW.hooks = {
    noReady = function() if ROY.SAVE and ROY.SAVE.blocked then return ROY.SAVE.blocked() end end,      -- §561 六十六天存档
    -- 换房主时沿用的设置（pbz_multi_core.lua 开头 roomCfg）。自定义关卡的内容在原房主电脑上，接任的人要自己再选
    roomCfg = {
        roomCfg("variant", function(v) return VAR[v] and v or nil end),
        roomCfg("team", function(v) return v == "2" and 2 or v == "1" and 1 or nil end),
        roomCfg("ease", function(v) return d.TIER.easeOk(tonumber(v)) end),
        roomCfg("bind", function(v) return R.bindOk(v) end),
    },
    -- 12-25 怪物的位置包（和里武林同一套，docs/MOB_SYNC_V2.md）
    poseWire = function() local l = MOBS.poseWire(); return l and ("mbv=1\nmb=" .. l .. "\n") or "mbv=1\n" end,
    poseRecv = function(from, pkt) MOBS.posePeer(from); if pkt.mb and from == hostPid() then MOBS.poseRecv(pkt.mb, from) end end,
    -- 打的是怪，不用 PvP 那套：标准数值 / 武器平衡 / 精防硬直 / 各种冷却全关，伤害 100%
    forceFlags = { std = false, bal = false, med = true, stg = false, sycd = false, ctr = true, npos = true, gcd = false, dgc = false, swk = false, pdsh = false },
    forceRule = { dm = 100, ab = false },
    forceRes = { acc = 0, accn = 6, accban = "-", dif = 0 },
    noRes = true,
    rulesShow = function() return { pvp = false } end,
    autoTeam = function(pids) return TW.autoTeam(pids) end,
    -- 12-29 没开打的房都是双人的：再来一个就两个人打（快捷入口「双人」按 d 找房，旧版也认）
    tagX = function() return ((TW.cfg.team == 2 or not TW.active()) and "d" or "s") .. (TW.cfg.variant == "rush" and ".r" or TW.cfg.variant == "custom" and ".c" or ".t") .. (TW.easeNow() > 1 and ".h" .. TW.easeNow() or "") end,
    ranks = function()      -- 12-25 计入排行（TW.submit 同一套条件）。没开局时队友不知道房主选了什么，按计入排行算
        local run = TW.run
        if run and TW.active() then return run.variant ~= "custom" and run.ease == 1 end
        return not isHost() or TW.cfg.variant ~= "custom" and TW.easeNow() == 1
    end,
    waitSolo = function(T_)      -- 12-29 房间页「等人时玩」：单人挑战 / Boss Rush 各一个按钮，难度照旧用上次选的
        T_ = T_ or T
        local function row(v, label, short)
            return { key = v, label = label, short = short, stop = T_("取消登楼", "Cancel"), enter = function()
                local n, old = TW.cfg.team, TW.cfg.variant
                TW.setTeam(1); TW.setVariant(v)
                return function() TW.setTeam(n); TW.setVariant(old) end
            end }
        end
        return { row("chal", T_("等人时玩登楼挑战", "Play The Tower"), T_("登楼挑战", "Tower")),
                 row("rush", T_("等人时玩 Boss Rush", "Play Boss Rush"), "Boss Rush") }
    end,
    headButton = function(T_) return board(T_ or T) end,
    hostSubs = function(T_)      -- 和里武林一样先选大类；单人 / 双人随房间人数（TW.autoTeam）
        T_ = T_ or T
        local SUB = { chal = { "51 层 · 每 5 层一个 Boss · 排行榜", "51 FLOORS · BOSS EVERY 5TH · LEADERBOARD" },
                      rush = { string.format("%d 层全是 Boss · 排行榜", R.RUSH_TOP), string.format("%d BOSSES IN A ROW · LEADERBOARD", R.RUSH_TOP) },
                      custom = { "玩家创作的关卡，可下载游玩，亦可编辑上传", "PLAYER-MADE LEVELS: DOWNLOAD, BUILD AND SHARE" } }
        local t = {}
        for i, v in ipairs(TW.VARS) do
            t[i] = { key = v, title = T_(VAR[v][1], VAR[v][2]), sub = T_(SUB[v][1], SUB[v][2]), last = TW.cfg.variant == v, size = TW.ROOM, preset = function() TW.setVariant(v) end,
                     page = v == "custom" and TW.openMaps or nil, pageTitle = v == "custom" and T_("关卡列表", "LEVELS") or nil }
        end
        return t
    end,
    quickEntries = function(T_)
        T_ = T_ or T
        local t = {}
        for _, v in ipairs({ "chal", "rush" }) do
            for n = 1, 2 do
                t[#t + 1] = { key = "tower_" .. v .. (n == 2 and "_duo" or "_solo"), size = TW.ROOM,
                    open = function(tg) return (tonumber(tg and tg.n) or 1) < n end,      -- 够人了，再进去只能观战
                    title = string.format(n == 2 and T_("登楼 %s（双人）", "TOWER %s (DUO)") or T_("登楼 %s（单人）", "TOWER %s (SOLO)"), T_(VAR[v][1], VAR[v][2])),
                    match = function(tg)      -- 单人只开自己的房
                        if n ~= 2 or tg == nil or tg.m ~= "tower" then return false end
                        local a, b, e = TW.parseTag(tg.x)
                        return a == "d" and b == v and e == 1
                    end,
                    preset = function() TW.setTeam(n); TW.setVariant(v); TW.setEase(1) end }      -- 快速入口 = 能上榜的正常难度，进房后可改
            end
        end
        return t
    end,
}
return TW
end
