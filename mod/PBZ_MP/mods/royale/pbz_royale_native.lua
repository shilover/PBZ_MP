-- pbz_royale_native.lua —— 从 pbz_royale.lua 原样搬出来的一段：地图自带怪清理 / 门 / 钟 / 宝箱（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp, BOX__, out, T, now, G, getP1 = P__.ctx, P__.mp, P__.BOX__, P__.out, P__.T, P__.now, P__.G, P__.getP1
local valid, ensureServices, DATA, ROY, myPid, rule, findAll, HEAVY = P__.valid, P__.ensureServices, P__.DATA, P__.ROY, P__.myPid, P__.rule, P__.findAll, P__.HEAVY
local heavyOk, npcList, STREAM, streamDue, idOk, KIT, SAVE, TEAMS = P__.heavyOk, P__.npcList, P__.STREAM, P__.streamDue, P__.idOk, P__.KIT, P__.SAVE, P__.TEAMS
local grantLocal, rel, isHost, participant, playing, participantIds, transferEnabled, SAVEBTN = P__.grantLocal, P__.rel, P__.isHost, P__.participant, P__.playing, P__.participantIds, P__.transferEnabled, P__.SAVEBTN
local ESCLOAD, dist2, MOB, isBossActor = P__.ESCLOAD, P__.dist2, P__.MOB, P__.isBossActor
-- ---------------------------------------------------------------- 地图自带的怪（11-29）
-- 用户："地图所有怪都是自带的，这个能清理掉么，只保留玩法刷的怪"。不杀、不删（打死 / 删掉会记进存档世界）：
-- 对局中把敌对阵营的自带 NPC 藏起来 + 关碰撞 + 停 tick + 停 AI，对局结束原样放回。玩法自己刷的（MOB.list / Boss）不碰。
-- 关卡随走动流式加载，新出现的 2 秒补扫一次（挂在对局的 2 秒步进上，不另开定时）。
local HIDE = { on = true, list = {}, byAddr = {}, at = -1e9, n = 0, kinds = {}, names = {}, gone = 0 }
HIDE.DESTROY = true
-- 11-30 用户："庞镇存档，杀死全部原生怪吧"：先照游戏的改属性函数把血改成 0（游戏自己判死、记进庞镇存档，以后不再刷），不行再删；
-- 怪物类（BP_Monster_*）不管阵营一律算（11-30 图 2 有没清掉的）
-- 12-01 用户双开："死一次突然多了一堆资源和武器（游戏自带图标的掉落提示）"：血改 0 = 游戏按玩家击杀发原版掉落
-- （每次复活传到新铃铛、那片自带怪载入就被杀一批）→ 改成直接删（K2_DestroyActor 不走死亡、不掉东西），用户定
HIDE.KILL = false
ROY.HIDE = HIDE
HIDE.HOSTILE = { "Enemy", "Chaotic", "Monster", "Hostile" }
local function hostileFaction(f)
    if type(f) ~= "string" then return false end
    for _, k in ipairs(HIDE.HOSTILE) do if f:find(k, 1, true) then return true end end
    return false
end
local function setHidden(ch, hide)
    pcall(function() ch:SetActorHiddenInGame(hide) end)
    pcall(function() ch:SetActorEnableCollision(not hide) end)
    pcall(function() ch:SetActorTickEnabled(not hide) end)
    pcall(function()
        local c = ch.Controller
        if c and valid(c) then
            local b = c.BrainComponent
            if b and valid(b) then
                if hide then b:PauseLogic("royale") else b:ResumeLogic("royale") end
            end
            c:SetActorTickEnabled(not hide)
        end
    end)
end
-- 12-01：藏起来的门 / 剧情触发 / 自带怪记下身份（地址 + 全名），结束放回前核对；对不上（世界分区卸掉了、内存给了别的对象）不碰、记日志
HIDE.idOf = setmetatable({}, { __mode = "k" })
local function hideStamp(a)
    local e = BOX__.services and BOX__.services.engine
    if e and e.ident then local ok, id = pcall(e.ident, a); if ok then HIDE.idOf[a] = id end end
end
local function hideSame(a, what)
    local e = BOX__.services and BOX__.services.engine
    if e and e.stillSame then
        local ok, same = pcall(e.stillSame, a, HIDE.idOf[a], what)
        return ok and same == true
    end
    return valid(a)
end
-- 12-02 用户双开截图"怪物不同步"：驯犬客（模组的怪）放技能召出的狗 BP_Monster_Dog_C 被当成游戏自带怪删掉了。
-- 用户选"各台各自留着"：主人 / 替身各自放技能各自召，召出来的都留着（各台的狗不同步），
-- 不算击杀、不给掉落；召唤它的那只怪死了 / 收掉 / 藏起来就一起删。
-- 认法：召唤物的 Instigator / Owner 是模组的怪；读不到时按"刚生成（SUMMON_AGE 秒内）+ 离模组的怪 SUMMON_R 内"认最近那只
HIDE.SUMMON_AGE = 20.0
HIDE.SUMMON_R = 1500.0
HIDE.summons = {}      -- 地址 → { a = 召唤物, by = 召唤者地址, cn = 类名 }
local function summonerOf(ch)
    local mobs = BOX__.services and BOX__.services.mobs
    if not (mobs and mobs.active) then return nil end
    for _, k in ipairs({ "GetInstigator", "GetOwner" }) do
        local by
        pcall(function()
            local o = ch[k](ch)
            if o and o:IsValid() then by = o:GetAddress() end
        end)
        if by and mobs.active(by) then return by, k end
    end
    if not mobs.activeList then return nil end
    local age
    pcall(function() age = tonumber(ch:GetGameTimeSinceCreation()) end)
    if not age or age > HIDE.SUMMON_AGE then return nil end
    local at
    pcall(function() at = ch:K2_GetActorLocation() end)
    if not at then return nil end
    local best, bd = nil, HIDE.SUMMON_R * HIDE.SUMMON_R
    for _, m in ipairs(mobs.activeList()) do
        local ml
        pcall(function() ml = m.a:K2_GetActorLocation() end)
        if ml then
            local d = dist2(at, ml)
            if d < bd then best, bd = m.addr, d end
        end
    end
    if best then return best, string.format("刚生成 %.1f 秒、离它 %.1f 米", age, math.sqrt(bd) / 100) end
    return nil
end
ROY.summonerOf = summonerOf
-- 召唤者没了就收召唤物（每秒一次，只看记下的几只）
function HIDE.summonStep(tn)
    if tn - (HIDE.summonAt or -1e9) < 1.0 then return end
    HIDE.summonAt = tn
    local mobs = BOX__.services and BOX__.services.mobs
    for addr, s in pairs(HIDE.summons) do
        local ok = false
        pcall(function() ok = valid(s.a) end)
        if not ok then
            HIDE.summons[addr] = nil
        elseif not (mobs and mobs.active and mobs.active(s.by)) then
            HIDE.summons[addr] = nil
            pcall(function() s.a:K2_DestroyActor() end)
            out("庞镇生存（召唤物）：%s 的召唤者不在了（死了 / 收掉 / 藏起来），一起删掉", tostring(s.cn))
        end
    end
end
function HIDE.summonClear(why)
    local n = 0
    for _, s in pairs(HIDE.summons) do
        if why ~= "forget" then pcall(function() if valid(s.a) then s.a:K2_DestroyActor(); n = n + 1 end end) end
    end
    HIDE.summons = {}
    if n > 0 then out("庞镇生存（召唤物）：%s，删掉 %d 只", tostring(why), n) end
end
function HIDE.step(tn)
    if HIDE.on then HIDE.summonStep(tn) end
    if not HIDE.on or not streamDue(HIDE.at, HIDE.atGen, tn, 2.0) then return end      -- 12-01：地图块数变了才扫（见 STREAM）
    local npcs = npcList(tn)
    if not npcs then return end
    HIDE.at, HIDE.atGen = tn, STREAM.gen
    local ours = {}
    for _, m in ipairs(MOB.list or {}) do pcall(function() ours[m.a:GetAddress()] = true end) end
    for addr in pairs(ROY.bossByAddr or {}) do ours[addr] = true end
    for _, a in pairs(ROY.bossActors or {}) do pcall(function() ours[a:GetAddress()] = true end) end
    local added = 0
    for _, ch in ipairs(npcs) do
        local addr
        pcall(function() if valid(ch) then addr = ch:GetAddress() end end)
        local shared = false
        if addr and not HIDE.byAddr[addr] and not ours[addr] and BOX__.services and BOX__.services.mobs and BOX__.services.mobs.owns then
            pcall(function() shared = BOX__.services.mobs.owns(addr) == true end)      -- 共享怪物系统刷的（pbz_royale_mobsync.lua）
        end
        if not shared and addr and BOX__.services and BOX__.services.engine and BOX__.services.engine.isOurs then
            pcall(function() shared = BOX__.services.engine.isOurs(addr) == true end)      -- 模组引擎自己生成的（Boss 半路还没登记的也算）
        end
        if shared then HIDE.byAddr[addr] = "ours" end
        if addr and not HIDE.byAddr[addr] and not ours[addr] then
            local by, how = summonerOf(ch)
            if by then
                local cn = "?"
                pcall(function() cn = ch:GetClass():GetFName():ToString() end)
                HIDE.byAddr[addr] = "summon"
                HIDE.summons[addr] = { a = ch, by = by, cn = cn }
                local ease, eng = ROY.easeMul(), BOX__.services and BOX__.services.engine      -- 12-24 挑战难度：召唤物的血也跟着少（本机自己那份，只写这一次）
                if ease and eng and eng.easeHealth then pcall(eng.easeHealth, ch, ease) end
                -- 不算击杀、不给掉落：敌人死亡轮询那边先记成已结算
                local er = ROY.enemies[addr]
                if er then er.done, er.native = true, true
                else ROY.enemies[addr] = { dead = false, done = true, native = true } end
                out("庞镇生存（召唤物）：%s 是模组怪召出来的（依据 %s），留着、不算击杀不给掉落", cn, tostring(how))
            end
        end
        if addr and not HIDE.byAddr[addr] and not ours[addr] then
            local f = "?"
            pcall(function() f = G.factionName(ch) end)
            local dead = false
            pcall(function() dead = ch:IsDead() == true end)
            local cn0 = "?"
            pcall(function() cn0 = ch:GetClass():GetFName():ToString() end)
            if (hostileFaction(f) or cn0:find("^BP_Monster_")) and not dead then
                -- 不算击杀、不给掉落。11-30 实测：pollEnemies 可能先把它记成活着的敌人，那条记录也要标成已结算，
                -- 否则血改 0 后下一轮轮询当成玩家击杀（开局清 9 只给了 7 次掉落）
                local er = ROY.enemies[addr]
                if er then er.dead, er.done, er.native = true, true, true
                else ROY.enemies[addr] = { dead = true, done = true, native = true } end
                local killed = false
                -- 11-30 用户截图"剧情并没有被清理掉"：靠近关卡自带 Boss（鬼差队长：火流星）的场地，游戏刷出 Boss，
                -- 这里把它血改 0 = 游戏走 Boss 被打败的流程：换二阶段（_P2）、播剧情台词、人被定住约 40 秒。
                -- 关卡自带的 Boss（类名在 Boss 表里，含二阶段）不杀、直接删，不走死亡流程
                local nativeBoss = isBossActor(ch) ~= nil
                if nativeBoss then HIDE.bossGone = (HIDE.bossGone or 0) + 1 end
                if HIDE.KILL and G.attrModSet and not nativeBoss then
                    pcall(function() killed = G.attrModSet(ch, "Health", 0) ~= false end)
                end
                if killed then HIDE.killed = (HIDE.killed or 0) + 1 end
                -- 11-30 复测：藏起来没用（用户"没藏到"）。用户：这个存档就是模式自己的，被改掉不要紧 → 直接删掉（不算击杀），删不掉再藏
                local gone = killed or (HIDE.DESTROY and pcall(function() ch:K2_DestroyActor() end))
                if gone then
                    HIDE.byAddr[addr] = "gone"
                    HIDE.gone = (HIDE.gone or 0) + 1
                else
                    hideStamp(ch)
                    setHidden(ch, true)
                    HIDE.byAddr[addr] = true
                    HIDE.list[#HIDE.list + 1] = ch
                end
                local cn = "?"
                pcall(function() cn = ch:GetClass():GetFName():ToString() end)
                HIDE.names[cn] = (HIDE.names[cn] or 0) + 1
                added = added + 1
            else
                HIDE.byAddr[addr] = "skip"
                HIDE.kinds[f] = (HIDE.kinds[f] or 0) + 1
            end
        end
    end
    if added > 0 then
        HIDE.n = HIDE.n + added
        local k = {}
        for c, v in pairs(HIDE.names) do k[#k + 1] = c .. "×" .. v end
        out("庞镇生存（自带怪）：清掉 %d 只（这局共 %d 只，杀掉 %d / 删掉 %d（其中自带 Boss %d）/ 藏起来 %d）：%s", added, HIDE.n, HIDE.killed or 0,
            (HIDE.gone or 0) - (HIDE.killed or 0), HIDE.bossGone or 0, #HIDE.list, table.concat(k, "，"))
    end
end
-- 11-29 用户："所有需要影武器 / 剧情开启的门都能设置成开启么"。直接 Break / 开门会记进存档世界，
-- 所以也走"藏起来 + 关碰撞、结束放回"：影之武装障碍都继承 BP_GameplayBlocker_Base_C（火 / 拙壁盾 / 幻象屏障 / 缝隙…），
-- 剧情门是 BP_Block_Door / BP_Block_Gate。5 秒补扫一次随走动加载出来的
-- 11-30：上锁 / 要钥匙的门（BP_DoubleDoor_XiaoKang 等）没开 → 门一律按门基类 BP_BlockBase_C 找（单开门 / 双开门 / 剧情门 / 钥匙门都继承它）
HIDE.BLOCKERS = { "BP_GameplayBlocker_Base_C", "BP_BlockBase_C" }
-- BP_HangingGift：同一个基类，但不是门。BP_GapBlocker（缝隙）：要钩爪影之武装才能飞过去的地方，破掉 = 钩爪点全开放，
-- 11-30 用户跑动 / 跳跃时游戏钩爪自己触发、连飞好远（GA_GrapplingHook_Old_C，一次约 300 米）→ 不破，保持游戏原样
HIDE.DOOR_SKIP = { BP_HangingGift_C = true, BP_GapBlocker_C = true }
HIDE.OPEN_FNS = { _blocker = { "Break" }, BP_Block_Gate_C = { "OpenDoorNoAnim" }, BP_Block_Door_C = { "OpenDoorF", "OpenDoorB" },
                  _door = { "OpenDoorNoAnim", "OpenDoorF", "OpenDoorB" } }
HIDE.doorHow = {}
HIDE.DOOR_ALWAYS_HIDE = true
-- 11-30 用户截图：反锁的门（门闩在另一边，交互提示"打不开"）没开。以前"调用不报错"就算开了，OpenDoorF 对反锁门不报错也不开。
-- 门蓝图（BP_BlockBase / _Normal）：DoorOpen = 真开了；OpenDoorState / OpenDoorByte（E_OpenDoorState：None / Latch / Lock × Front / Back）；
-- 钥匙门 SetEnoughLockItems。现在每试一种都读 DoorOpen，没开就换下一种：先当钥匙够了，再正面 / 背面（门闩那边）开；
-- 都不行就把门状态改成"没锁"再开；返回用的办法（没开返回 nil）
local function doorOpen(a) local v = false; pcall(function() v = a.DoorOpen == true end); return v end
function HIDE.openDoor(a)
    if doorOpen(a) then return "本来开着" end
    local st0 = "?"
    pcall(function() st0 = tostring(a.OpenDoorState) end)
    pcall(function() a:SetEnoughLockItems(true) end)
    for _, fn in ipairs(HIDE.OPEN_FNS._door) do
        pcall(function() a[fn](a) end)
        if doorOpen(a) then return fn .. "（状态 " .. st0 .. "）" end
    end
    pcall(function() a.OpenDoorState = 0 end)
    pcall(function() a.OpenDoorByte = 0 end)
    for _, fn in ipairs(HIDE.OPEN_FNS._door) do
        pcall(function() a[fn](a) end)
        if doorOpen(a) then return "改成没锁 + " .. fn .. "（原状态 " .. st0 .. "）" end
    end
    return nil
end
HIDE.doors, HIDE.doorAddr, HIDE.doorAt, HIDE.doorKinds = {}, {}, -1e9, {}
HIDE.doorPend = {}
local function finishPendingDoors()
    for i = #HIDE.doorPend, 1, -1 do
        local r = HIDE.doorPend[i]
        local open, gone = false, not valid(r.a)
        if not gone then pcall(function() open = r.a.DoorOpen == true end) end
        r.n = r.n + 1
        if gone or open or r.n >= 2 then
            table.remove(HIDE.doorPend, i)
            local how = open and "开门动画后开了" or (gone and "没了" or "藏起来")
            if not open and not gone then
                out("!! 庞镇生存（门 / 障碍）：%s 等了两轮还没开，藏起来", r.cn)
                hideStamp(r.a)
                pcall(function() r.a:SetActorHiddenInGame(true) end)
                pcall(function() r.a:SetActorEnableCollision(false) end)
                HIDE.doors[#HIDE.doors + 1] = r.a
            end
            HIDE.doorHow[r.cn .. "：" .. how] = (HIDE.doorHow[r.cn .. "：" .. how] or 0) + 1
        end
    end
end

local function handleDoor(a, cls)
    local addr
    pcall(function() if valid(a) then addr = a:GetAddress() end end)
    if addr and not HIDE.doorAddr[addr] then
        HIDE.doorAddr[addr] = true
        local hidden, cn = false, "?"
        pcall(function() hidden = a.bHidden == true end)
        pcall(function() cn = a:GetClass():GetFName():ToString() end)
        if not hidden and not HIDE.DOOR_SKIP[cn] then
            -- 11-30 复测：藏起来 + 关碰撞过不去（用户"不行"）。存档被改不要紧 → 先调游戏自己的：障碍 Break、剧情门开门；都不行再藏
            local how = nil
            if cls == "BP_BlockBase_C" then
                how = HIDE.openDoor(a)
            else
                local list = HIDE.OPEN_FNS[cn] or HIDE.OPEN_FNS._blocker
                for _, fn in ipairs(list) do
                    if pcall(function() a[fn](a) end) then how = fn; break end
                end
            end
            -- 11-30 晚用户截图：上锁的双开门（BP_DoubleDoor_XiaoKang）调 OpenDoorNoAnim 后 DoorOpen 读成真、门扇却没动，照样挡路；
            -- 单开门藏起来的反而都能过。DoorOpen 靠不住 → 门（BP_BlockBase 一族）开门调用照试（剧情状态记成开了），之后一律藏起来 + 关碰撞
            if cls == "BP_BlockBase_C" and HIDE.DOOR_ALWAYS_HIDE then
                HIDE.doorHow[cn .. "：" .. (how or "没开") .. " + 藏起来"] = (HIDE.doorHow[cn .. "：" .. (how or "没开") .. " + 藏起来"] or 0) + 1
                hideStamp(a)
                pcall(function() a:SetActorHiddenInGame(true) end)
                pcall(function() a:SetActorEnableCollision(false) end)
                HIDE.doors[#HIDE.doors + 1] = a
            -- 11-30 实测：单开门（BP_SingleDoor_Poverty）开门动画播完才把 DoorOpen 写成真，当场读不到 → 先等两轮（约 10 秒）再判
            elseif how or cls ~= "BP_BlockBase_C" then
                HIDE.doorHow[cn .. "：" .. (how or "藏起来")] = (HIDE.doorHow[cn .. "：" .. (how or "藏起来")] or 0) + 1
                if not how then
                    hideStamp(a)
                    pcall(function() a:SetActorHiddenInGame(true) end)
                    pcall(function() a:SetActorEnableCollision(false) end)
                    HIDE.doors[#HIDE.doors + 1] = a
                end
            else
                HIDE.doorPend[#HIDE.doorPend + 1] = { a = a, cn = cn, n = 0 }
            end
            HIDE.doorKinds[cn] = (HIDE.doorKinds[cn] or 0) + 1
            return true
        end
    end
end

-- 补扫分帧：每拍最多查一个类，或处理一批返回的对象。
function HIDE.doorStep(tn)
    if not HIDE.on then return end
    local scan = HIDE.doorScan
    if not scan then
        local pending = #HIDE.doorPend > 0 and (tn - HIDE.doorAt >= 5.0 or tn < HIDE.doorAt)
        if not pending and not streamDue(HIDE.doorAt, HIDE.doorGen, tn, 5.0) then return end
    end
    if not heavyOk("door") then return end
    local spread = HEAVY.inStep and not HEAVY.force
    if not scan then
        HIDE.doorAt, HIDE.doorGen = tn, STREAM.gen
        if not spread and HIDE.openMovables then pcall(HIDE.openMovables) end
        finishPendingDoors()
        scan = { classIndex = 1, actorIndex = 1, added = 0 }
        HIDE.doorScan = scan
    end
    while scan.classIndex <= #HIDE.BLOCKERS do
        local cls = HIDE.BLOCKERS[scan.classIndex]
        if not scan.actors then
            scan.actors, scan.actorIndex = findAll(cls), 1
            if spread and #scan.actors > 0 then return end
        end
        local stopAt = spread and math.min(scan.actorIndex + 15, #scan.actors) or #scan.actors
        for i = scan.actorIndex, stopAt do
            if handleDoor(scan.actors[i], cls) then scan.added = scan.added + 1 end
        end
        scan.actorIndex = stopAt + 1
        if stopAt >= #scan.actors then
            scan.actors, scan.classIndex = nil, scan.classIndex + 1
        end
        if spread then return end
    end
    if spread and HIDE.openMovables then
        local i = scan.movableIndex or 1
        local cls = HIDE.MOVABLES[i]
        if cls then
            pcall(HIDE.openMovables, cls)
            scan.movableIndex = i + 1
            return
        end
    end
    HIDE.doorScan = nil
    local added = scan.added
    if added > 0 then
        local k = {}
        for c, v in pairs(HIDE.doorHow) do k[#k + 1] = c .. "×" .. v end
        out("庞镇生存（门 / 障碍）：打开 %d 个（这局累计：%s）", added, table.concat(k, "，"))
    end
end
-- 11-30 用户："所有剧情都要标记成已完成，比如幻鬼酒馆门口就会触发一句话，并强制移动"。剧情状态在存档 EventPipeline 段，
-- 游戏里改不了（LoadGame 拿到的 JSON 包装是空的）→ 对局中把剧情流程 actor（BP_FlowActor，庞镇 32 个）关碰撞 + 停 tick，走过不触发；结束放回
HIDE.BELL_KEEP_CM = 500
HIDE.KEEP_BELL_FLOWS = false
-- 11-30 用户"幻鬼酒馆开门这种能一次性都筛选出来清理掉么"：庞镇实测还有按 E 触发的剧情交互（BP_FlowInteractActor 39 个 + 龙柱 / 稻草人 /
-- 面相树各 1，幻鬼酒馆开门就是这种）和地上的记忆之花（BP_FlowInteract_MemoryFlower 24 个，记忆之花改成只有 Boss 掉）——一起关；钟旁边的留着
HIDE.STORY = { "BP_FlowActor_C", "BP_FlowInteractActor_C", "BP_FlowInteractActor_DragonPillar_C", "BP_FlowInteractActor_Male_ScareCrow1_C",
               "BP_FlowInteractActor_VisageTreeA_C", "BP_FlowInteract_MemoryFlower_C" }
-- 11-30 用户"不需要的部分直接不加载"：自带怪 / 自带 Boss 不是一开始就在，是走进刷怪触发区（BP_AISpawnerTriggerVolume 39 个、
-- BP_PBZAISpawnerTriggerVolume 22 个）才叫刷怪点刷出来——关掉触发区的碰撞，它们就不刷（模组自己的怪 / Boss 走 SpawnActor，不经过触发区）
HIDE.STORY[#HIDE.STORY + 1] = "BP_AISpawnerTriggerVolume_C"
HIDE.STORY[#HIDE.STORY + 1] = "BP_PBZAISpawnerTriggerVolume_C"
HIDE.STORY_HIDE = { BP_FlowInteract_MemoryFlower_C = true }      -- 这些连样子也藏（地上的记忆之花）      -- 类名要带 _C（11-30 实测庞镇载入 79 个）
HIDE.story, HIDE.storyAddr, HIDE.storyAt = {}, {}, -1e9
function HIDE.storyStep(tn)
    if not HIDE.on or tn - HIDE.storyAt < 5.0 or not heavyOk("story") then return end
    HIDE.storyAt = tn
    -- 11-30 用户"铃铛不能交互了（点天赋、强化武器都要能用）"：铃铛自己的流程也是 BP_FlowActor（实测庞镇 7 个钟里
    -- 有 2 个 BP_FlowActor 就在钟上 0–2.6 米、外加 BP_BellTeleportFlowActor），一起关掉后钟就点不了。
    -- 钟 5 米内的、类名带 Bell 的不关；已经关了的、后来钟加载出来在旁边的，放回去
    local bells = {}
    for _, b in ipairs(findAll("BP_MelodiousBell_C")) do
        pcall(function() bells[#bells + 1] = b:K2_GetActorLocation() end)
    end
    local function nearBell(a)
        local ok, l = pcall(function() return a:K2_GetActorLocation() end)
        if not ok or not l then return false end
        for _, b in ipairs(bells) do
            local dx, dy, dz = l.X - b.X, l.Y - b.Y, l.Z - b.Z
            if dx * dx + dy * dy + dz * dz < HIDE.BELL_KEEP_CM * HIDE.BELL_KEEP_CM then return true end
        end
        return false
    end
    for i = #HIDE.story, 1, -1 do
        local r = HIDE.story[i]
        if HIDE.KEEP_BELL_FLOWS and valid(r.a) and nearBell(r.a) then
            pcall(function() r.a:SetActorEnableCollision(r.col) end)
            pcall(function() r.a:SetActorTickEnabled(true) end)
            table.remove(HIDE.story, i)
            out("庞镇生存（剧情）：钟旁边的流程放回去（钟后加载出来的）")
        end
    end
    local added = 0
    for _, cls in ipairs(HIDE.STORY) do
        for _, a in ipairs(findAll(cls)) do
            local addr
            pcall(function() if valid(a) then addr = a:GetAddress() end end)
            local cn = ""
            pcall(function() cn = a:GetClass():GetFName():ToString() end)
            if HIDE.KEEP_BELL_FLOWS and addr and not HIDE.storyAddr[addr] and (cn:find("Bell", 1, true) or nearBell(a)) then
                HIDE.storyAddr[addr] = "bell"
                HIDE.storyBell = (HIDE.storyBell or 0) + 1
            end
            if addr and not HIDE.storyAddr[addr] then
                HIDE.storyAddr[addr] = true
                local col = true
                hideStamp(a)
                pcall(function() col = a:GetActorEnableCollision() end)
                pcall(function() a:SetActorEnableCollision(false) end)
                pcall(function() a:SetActorTickEnabled(false) end)
                local hid = false
                if HIDE.STORY_HIDE[cn] then hid = pcall(function() a:SetActorHiddenInGame(true) end) end
                HIDE.story[#HIDE.story + 1] = { a = a, col = col ~= false, hid = hid }
                added = added + 1
            end
        end
    end
    if added > 0 then out("庞镇生存（剧情）：关掉 %d 个剧情触发（这局共 %d 个；钟的流程留着 %d 个）", added, #HIDE.story, HIDE.storyBell or 0) end
end
-- 11-30 用户"开启庞镇模式时会重新加载存档 / 地图，那时候处理"：剧情 / 交互 / 门 / 触发区都在地图常驻的基础层里，加载完一次到齐，
-- 读完庞镇存档、到了出生点各立刻扫一遍（不等对局 tick 的 2–5 秒间隔）；对局 tick 里的扫描留着兜底
-- 11-30 用户：幻鬼酒馆通往地下室的暗道关着。暗道是 BP_MoveableStuff_CollisionLandscape_ground（地面会动的那块），
-- 实测对它调一次 DoPositiveAction 就开了（开关 BP_SwitchDevice 不用管）。同类的可动地面 / 门 / 架子 / 挡板都按这个开
HIDE.MOVABLES = { "BP_MoveableStuff_CollisionLandscape_ground_C", "BP_MoveableStuff_CollisionLandscape_door_C",
                  "BP_MoveableStuff_CollisionLandscape_C", "BP_MoveableStuff_Shelf_C", "BP_MoveableStuff_Blocker_C" }
HIDE.movableDone = {}
function HIDE.openMovables(onlyClass)
    local n, names = 0, {}
    local classes = onlyClass and { onlyClass } or HIDE.MOVABLES
    for _, cls in ipairs(classes) do
        for _, a in ipairs(findAll(cls)) do
            local addr
            pcall(function() if valid(a) then addr = a:GetAddress() end end)
            if addr and not HIDE.movableDone[addr] then
                HIDE.movableDone[addr] = true
                local on = false
                pcall(function() on = a.CurSwitchState == true end)
                if not on and pcall(function() a:DoPositiveAction() end) then
                    n = n + 1
                    names[cls] = (names[cls] or 0) + 1
                end
            end
        end
    end
    if n > 0 then
        local t = {}
        for c, v in pairs(names) do t[#t + 1] = c .. "×" .. v end
        out("庞镇生存（暗道 / 机关）：打开 %d 个：%s", n, table.concat(t, "，"))
    end
end
ROY.RUNTIME_BELLS = false
function ROY.sweepWorld(why)
    if not HIDE.on then return end
    ROY.sweepPending = nil      -- 这次就是换世界后那一遍
    local tn = now()
    pcall(HIDE.openMovables)
    local svc = BOX__.services
    if not svc and ensureServices then local okS, r = pcall(ensureServices); svc = okS and r or nil end
    local eng = svc and svc.engine
    -- 11-30 17:04 崩溃：activateBells 运行时往 BellManager.ActivateBellIDs（TSet）里 Add，这版 UE4SS 每次都"TArray index out of range"
    -- （每局 187 次），同一秒游戏崩在 UE4SS 里（读 0xb5，crash_2026_11_30_17_04_52）。激活过的钟改由剧情合并写进庞镇存档
    -- （pbz_royale_story.lua，8f3adce7），运行时这段关掉
    if ROY.RUNTIME_BELLS and eng and eng.activateBells and SAVE and SAVE.inRoyale and SAVE.inRoyale() then
        local okB, nb, errB = pcall(eng.activateBells, eng.bellIds or {})
        if not okB or (nb or 0) > 0 or errB then
            out("庞镇生存（铃铛）：标成已激活 %s 个%s", okB and tostring(nb) or "?", okB and (errB and ("；!! " .. errB) or "") or ("；!! " .. tostring(nb)))
        end
    end
    HIDE.storyAt, HIDE.doorAt, HIDE.at = -1e9, -1e9, -1e9
    local n0, d0 = #HIDE.story, HIDE.n
    HEAVY.force = true      -- 加载时清理一口气全做（本来就在加载 / 传送后的那一下）
    ROY.npcForget()
    pcall(HIDE.storyStep, tn)
    pcall(HIDE.doorStep, tn)
    pcall(HIDE.step, tn)
    HEAVY.force = false
    out("庞镇生存（加载时清理 · %s）：剧情 / 交互 / 触发区 %d 个，自带怪 %d 只", tostring(why), #HIDE.story - n0, HIDE.n - d0)
end
function HIDE.restore(why)
    local ns = 0
    for _, r in ipairs(HIDE.story) do
        if hideSame(r.a, "剧情触发") then
            pcall(function() r.a:SetActorEnableCollision(r.col) end)
            pcall(function() r.a:SetActorTickEnabled(true) end)
            if r.hid then pcall(function() r.a:SetActorHiddenInGame(false) end) end
            ns = ns + 1
        end
    end
    if #HIDE.story > 0 then out("庞镇生存（剧情）：放回 %d 个剧情触发（%s）", ns, tostring(why)) end
    HIDE.story, HIDE.storyAddr, HIDE.storyAt, HIDE.storyBell = {}, {}, -1e9, 0
    HIDE.movableDone = {}
    local nd = 0
    for _, a in ipairs(HIDE.doors) do
        if hideSame(a, "门 / 障碍") then
            pcall(function() a:SetActorHiddenInGame(false) end)
            pcall(function() a:SetActorEnableCollision(true) end)
            nd = nd + 1
        end
    end
    if #HIDE.doors > 0 then
        local k = {}
        for c, v in pairs(HIDE.doorKinds) do k[#k + 1] = c .. "×" .. v end
        out("庞镇生存（门 / 障碍）：放回 %d 个（%s）：%s", nd, tostring(why), table.concat(k, "，"))
    end
    HIDE.doors, HIDE.doorAddr, HIDE.doorAt, HIDE.doorKinds, HIDE.doorHow, HIDE.doorPend = {}, {}, -1e9, {}, {}, {}
    HIDE.doorScan = nil
    local n = 0
    for _, ch in ipairs(HIDE.list) do
        if hideSame(ch, "自带怪") then setHidden(ch, false); n = n + 1 end
    end
    if #HIDE.list > 0 then
        local k = {}
        for f, c in pairs(HIDE.kinds) do k[#k + 1] = f .. "×" .. c end
        out("庞镇生存（自带怪）：放回 %d 只（%s）；没藏的阵营：%s", n, tostring(why), #k > 0 and table.concat(k, "，") or "无")
    end
    HIDE.summonClear(why or "结束")
    HIDE.list, HIDE.byAddr, HIDE.n, HIDE.kinds, HIDE.at, HIDE.names, HIDE.gone, HIDE.killed, HIDE.bossGone = {}, {}, 0, {}, -1e9, {}, 0, 0, 0
    HIDE.idOf = setmetatable({}, { __mode = "k" })
end
-- 12-01：换世界（读档前 / 每次换图回调）手上旧世界对象的记录全扔掉、一个都不碰。以前只在读档前扔，
-- 对局中倒下复活走游戏传送 / 开局传送 / 跨图换过世界后，结束时照样去写旧世界的门、剧情触发、自带怪、雾门数组、钟……
function ROY.forgetWorldRefs(why)
    SAVEBTN.seeded, SAVEBTN.scanAt = nil, -math.huge
    ESCLOAD.seeded, ESCLOAD.checkedAt = nil, -math.huge
    local nd, ns, nl = #HIDE.doors + #HIDE.doorPend, #HIDE.story, #HIDE.list
    HIDE.story, HIDE.storyAddr, HIDE.storyAt = {}, {}, -1e9
    HIDE.doors, HIDE.doorAddr, HIDE.doorPend = {}, {}, {}
    HIDE.doorScan = nil
    HIDE.list, HIDE.byAddr = {}, {}
    HIDE.summonClear("forget")      -- 换世界：旧世界的召唤物只扔记录、不碰
    local nc = ROY.CORPSE and ROY.CORPSE.forgetWorld and ROY.CORPSE.forgetWorld() or 0      -- 12-22 遗物石碑：同上
    HIDE.movableDone = {}
    HIDE.idOf = setmetatable({}, { __mode = "k" })
    local eng = BOX__.services and BOX__.services.engine
    local engMsg
    if eng and eng.forgetWorld then
        local ok, m = pcall(eng.forgetWorld, why)
        if not ok then engMsg = "!! " .. tostring(m) else engMsg = m end      -- m = nil：引擎那边没东西要扔
    end
    if nd + ns + nl + nc > 0 or engMsg then
        local parts = {}
        if nd > 0 then parts[#parts + 1] = "门 / 障碍 " .. nd end
        if ns > 0 then parts[#parts + 1] = "剧情触发 " .. ns end
        if nl > 0 then parts[#parts + 1] = "自带怪 " .. nl end
        if nc > 0 then parts[#parts + 1] = "遗物石碑 " .. nc end
        if engMsg then parts[#parts + 1] = engMsg end
        out("庞镇诊断（换世界扔旧引用 · %s）：%s——不再去还原它们", tostring(why), table.concat(parts, "，"))
    end
end

-- ---------------------------------------------------------------- 倒计时 / 出局 / 通关
local function setOutState()
    if mp.setSelfOut then mp.setSelfOut("royale"); return end
    local r = rule()
    r.my = 2
    r.deaths = math.max(tonumber(r.deaths) or 0, tonumber(r.lives) or 1)
end

function ROY.out(why, title, sub)
    if ROY.isOut then return end
    if why ~= "time" and why ~= "pvp" then why = "out" end
    ROY.isOut = true
    if ROY.d66On and ROY.d66On() then pcall(ROY.chalSubmit, "弃权") end      -- 12-21 六十六天：弃权交一次
    setOutState()
    if mp.specStart then pcall(mp.specStart) end
    rel(string.format("ry|o|%d|%s", myPid(), tostring(why or "time")))
    ROY.outPids[myPid()] = why or "time"
    -- 12-01 文案：倒下不出局（复活），出局只剩 弃权 / 房主没结算 / 旧版多人模块被击败 三种
    local msg = title or (why == "time") and T("时间到 · 房主没结算", "TIME UP · NO RESULT FROM HOST")
                or (why == "pvp") and T("被击败", "DEFEATED")
                or T("已弃权", "YOU FORFEITED")
    if ctx.notice then ctx.notice(msg, sub or T("观战到这局结束，这局不能再进", "SPECTATING TILL THE END; YOU CAN'T REJOIN THIS MATCH"), sub and 8.0 or 4.0) end
    out("庞镇生存：%s（%s）", msg, tostring(why))
end
-- 12-02：庞镇存档被拒（对不上）→ 这局观战（房主那边按出局记，和弃权同一条 ry|o）
function ROY.saveOut()
    ROY.saveRefusedOut = true
    ROY.out("out", T("庞镇存档有问题 · 这局只能观战", "ROYALE SAVE PROBLEM · SPECTATING THIS MATCH"),
        T("需要重置：Home 面板 → 点「重置庞镇存档」（点两次确认），下一局开新号上场", "RESET NEEDED: HOME PANEL → RESET ROYALE SAVE (CLICK TWICE), NEW CHARACTER NEXT MATCH"))
end

function ROY.clear(why)
    if ROY.isOut then return end
    ROY.cleared = true
    ROY.isOut = true
    ROY.outPids[myPid()] = "clear"
    setOutState()
    if mp.specStart then pcall(mp.specStart) end
    rel(string.format("ry|c|%d|%s", myPid(), tostring(why or "final")))
    if ctx.notice then ctx.notice(T("通关 · 已离开战场", "EXTRACTED"), T("带着本局战利品离开", "YOU LEAVE WITH YOUR LOOT"), 5.0) end
    out("庞镇生存：通关并离开战场")
end

function ROY.onSelfDeath(killer)
    if ROY.isOut then return end
    ROY.isOut = true
    setOutState()
    if mp.specStart then pcall(mp.specStart) end
    ROY.outPids[myPid()] = "pvp"
    rel(string.format("ry|o|%d|pvp", myPid()))
    -- Guess/carry attribution can point at the last PvP opponent after a PvE death.
    local how = rule().killerHow or rule().lastHitHow
    if TEAMS and TEAMS.sameTeam(myPid(), killer) then      -- 合作 / 同队：不缴获局内背包
        out("庞镇（对抗）：击败者 %s 和我同队，不发局内背包", tostring(killer))
    elseif how == "pay" or how == "src" then
        ROY.sendTransfer(killer)
        ROY.sendKit(killer)
    end
    out("庞镇生存：我被 %s 击败，本局结束", tostring(killer))
end

-- ---------------------------------------------------------------- PvP 缴获（局内背包）
-- 被击败：把局内背包清单发给击败者（ry|k|击败者|w:Id,s:Id,a:Id|强化石），他拿他存档里有、局内还没有的
function ROY.sendKit(killer)
    killer = tonumber(killer) or 0
    if not (KIT and KIT.st) or not participant(killer) or killer == myPid() then return false end
    local items, stone = KIT.wire()
    local ok = rel(string.format("ry|k|%d|%s|%d", killer, items or "", stone or 0))
    out("庞镇生存（PvP）：局内背包清单发给 %d 号：%s（强化石 %d）%s", killer, items ~= "" and items or "-", stone or 0, ok and "" or "（没发出去）")
    return ok
end

-- ---------------------------------------------------------------- 分数 / 复活（11-30 用户 8 条，docs/ROYALE_KIT.md §7）
--   · 倒下不出局：在已加载的钟里复活——被怪打死去离倒下位置最近的钟，被玩家打死去最远的钟（12-06 用户重申）。
--   · 分数：击败一个玩家 = 拿走他的全部分数 + 1；普通 Boss +10、湮灭 Boss +30（击败不离场）、精英 +1（12-01 用户）；
--     倒下（被玩家 / 被怪）自己的分数清零（用户选的）
--   · 分数房主权威：事件发给房主（ry|dd 我倒下 / ry|bs 我打死 Boss），房主算好整表广播（ry|sc|序号|pid:分,…），每 2 秒重发一次
--   · 击败玩家：药回满、暗源回满、尘埃 KILL_DUST；再加对方身上装着的两把主武器 / 两把影武里自己没有的（复制一份，对方不扣）
--   · 时间到：房主宣布分数最高的人获胜（ry|win）并收场；分数最高的人全图标记（光柱 + 文字 + 地图）
ROY.RESPAWN_SEC = 5.0      -- 模组倒地至少等 5 秒
ROY.KILL_DUST = 5000
ROY.SCORE_BOSS, ROY.SCORE_FINAL = 10, 30      -- 12-01 用户：普通 Boss 5 → 10、湮灭 Boss 20 → 30
ROY.SCORE_ELITE = 1      -- 12-01 用户"精英怪给 1 分"（开宝箱不给）
ROY.WIN_PRIZE = "I_060002"      -- 11-30 用户："单局胜利的人奖励一颗榕树之心"（并列第一都给）
ROY.score, ROY.scoreSeq, ROY.scoreSeen, ROY.deathN = {}, 0, {}, 0

local function pidName(pid) return (mp.nameOf and mp.nameOf(pid)) or T(tostring(pid) .. "号", "#" .. tostring(pid)) end
local function scoreOf(pid) return tonumber((ROY.score or {})[tonumber(pid) or -1]) or 0 end
ROY.scoreOf = scoreOf
-- 12-21 六十六天排行榜按"这局最高分"：倒下清分 / 被拿走不影响，分数一变就记下自己到过的最高
local function notePeak()
    local v = scoreOf(myPid())
    if v > (ROY.peakScore or 0) then ROY.peakScore = v end
end
ROY.notePeak = notePeak
local function scoreWire()
    local t = {}
    for pid, n in pairs(ROY.score or {}) do
        n = math.floor(tonumber(n) or 0)
        if n > 0 then t[#t + 1] = pid .. ":" .. n end
    end
    table.sort(t)
    return table.concat(t, ",")
end
local function scoreBroadcast(why)
    if not isHost() then return end
    ROY.scoreSeq = (ROY.scoreSeq or 0) + 1
    ROY.scoreSeenSeq, ROY.scoreFrom = ROY.scoreSeq, myPid()
    local w = scoreWire()
    notePeak()
    rel(string.format("ry|sc|%d|%s", ROY.scoreSeq, w))
    out("庞镇（分数）：%s → %s", tostring(why), w ~= "" and w or "全是 0")
end
-- 房主：套一条分数事件（from = 发来的人；房主自己的事件直接调这里）
function ROY.scoreEvent(from, op, data)
    if not isHost() then return false end
    from = tonumber(from)
    if not from then return false end
    ROY.scoreSeen = ROY.scoreSeen or {}
    if op == "dd" then
        local n, killer, kind = tostring(data):match("^(%d+)|(%d+)|([pe])$")
        n, killer = tonumber(n), tonumber(killer)
        if not n then return false end
        local key = "d" .. from .. ":" .. n
        if ROY.scoreSeen[key] then return true end
        ROY.scoreSeen[key] = true
        if ROY.chalOn() then      -- 12-11 挑战：分数不清，世界等级 -10
            ROY.chalDropAdd(string.format("%s 倒下（第 %d 次）", pidName(from), n))
            return true
        end
        local lost = scoreOf(from)
        ROY.score[from] = 0
        if kind == "p" and killer and killer ~= from and participant(killer) and not (TEAMS and TEAMS.sameTeam(from, killer)) then
            ROY.score[killer] = scoreOf(killer) + lost + 1
            scoreBroadcast(string.format("%s 击败 %s（拿走 %d 分 + 1）", pidName(killer), pidName(from), lost))
        else
            scoreBroadcast(string.format("%s 倒下（被怪 / 来源不明），%d 分清零", pidName(from), lost))
        end
        return true
    elseif op == "bs" then
        local stage, key = tostring(data):match("^([%w_]+)|([%w_]+)$")
        if not stage then return false end
        local k = "b" .. key
        if ROY.scoreSeen[k] then return true end
        ROY.scoreSeen[k] = true
        local add = ROY.stagePoints(stage)
        ROY.score[from] = scoreOf(from) + add
        scoreBroadcast(string.format("%s 击败%s Boss +%d", pidName(from), stage == "final" and "湮灭" or "", add))
        return true
    elseif op == "es" then      -- 12-01 击杀精英（key = 怪物编号，同一只只算一次）
        local key = tostring(data):match("^([%w_]+)$")
        if not key then return false end
        local k = "e" .. key
        if ROY.scoreSeen[k] then return true end
        ROY.scoreSeen[k] = true
        ROY.score[from] = scoreOf(from) + ROY.SCORE_ELITE
        scoreBroadcast(string.format("%s 击杀精英 +%d", pidName(from), ROY.SCORE_ELITE))
        return true
    end
    return false
end
local function scoreSend(op, data)
    if isHost() then return ROY.scoreEvent(myPid(), op, data) end
    local q = ROY.scorePend or {}      -- 12-23 房主可能已经不在了（两人房要 15 秒才接任）：记着，换了房主把他没来得及算的补上
    q[#q + 1] = { op = op, data = data, at = now() }
    if #q > 40 then table.remove(q, 1) end
    ROY.scorePend = q
    return rel("ry|" .. op .. "|" .. data)
end
-- 客机：收房主的整表（换房主后新房主的序号可能更小：换了发送人就重新认）
function ROY.onScore(from, data)
    local seq, list = tostring(data):match("^(%d+)|([%d:,]*)$")
    seq = tonumber(seq)
    if not seq then return end
    if from == ROY.scoreFrom and seq < (ROY.scoreSeenSeq or 0) then return end
    ROY.scoreFrom, ROY.scoreSeenSeq = from, seq
    ROY.scoreRxAt = now()
    ROY.scoreSeq = math.max(ROY.scoreSeq or 0, seq)      -- 以后自己当了房主接着往上编
    local t = {}
    for pid, n in list:gmatch("(%d+):(%d+)") do t[tonumber(pid)] = tonumber(n) end
    ROY.score = t
    notePeak()
end
-- 一只 Boss 值几分（房主和打死的人同一套）：湮灭 Boss / 隐藏 Boss 二阶段 200（12-22）/ 普通 Boss
function ROY.stagePoints(stage)
    stage = tostring(stage or "")
    if stage == "final" then return ROY.SCORE_FINAL end
    local hp = ROY.hiddenPhase and ROY.hiddenPhase(stage)
    if hp == 2 then return ROY.HIDDEN_SCORE or 200 elseif hp == 1 then return 0 end
    return ROY.SCORE_BOSS
end
-- 打死 Boss（我是最后一击、主人确认过的）：报分
function ROY.bossScore(stage, id)
    stage = tostring(stage or "")
    if not stage:match("^[%w_]+$") then stage = "boss" end
    local key = (stage .. "_" .. tostring(id or "?")):gsub("[^%w_]", "_"):sub(1, 60)
    scoreSend("bs", stage .. "|" .. key)
    local add = ROY.stagePoints(stage)
    out("庞镇（分数）：我击败%s Boss（%s）+%d", stage == "final" and "湮灭" or "", key, add)
    return add
end
-- 打死精英（房主确认过、只来一次）：报分
function ROY.eliteScore(id, revive)
    local key = ("m_" .. tostring(id or "?") .. ((tonumber(revive) or 0) > 0 and ("_r" .. tostring(revive)) or "")):gsub("[^%w_]", "_"):sub(1, 60)
    scoreSend("es", key)
    out("庞镇（分数）：我击杀精英（%s）+%d", key, ROY.SCORE_ELITE)
    return ROY.SCORE_ELITE
end

-- ---------------------------------------------------------------- 12-11 挑战模式：每人 3 条命、倒下分数不清、每倒一次世界等级 -10
-- 用户："挑战模式，3 条命，每死一次世界等级减 10，最低为 1，第 3 次死亡游戏结束"→ 命数选"每人各 3 条"：
--   谁倒下世界等级都 -10（全房间一个世界等级）；某人倒满 3 次 = 他出局（观战，战绩交挑战排行榜），都出局了整局结束（房主"生存全部结束"）。
--   世界等级 = 时间涨的那条线减去倒下扣的：房主收到倒下（ry|dd，同一次只算一回）记一个时刻，整张表 ry|wl|<秒,秒,…> 广播、跟 cfg 一起每 2 秒重发；
--   各台按表算（ROY.chalLevel），倒下那一刻的等级 -10（最低 1），之后照旧每 3 分钟 +1。已经刷出来的怪不变，新刷的按新等级
ROY.CHAL_LIVES, ROY.CHAL_LV_DROP, ROY.CHAL_LV_DROP_DUO = 3, 10, 5
-- 12-11 用户"双人模式改成掉 5 级"：一次倒下掉几级（单人 10 / 双人 5）；n = 难度档，不给 = 这局的
function ROY.chalLvDrop(n)
    local TR = ROY.TIER
    local team = TR and TR.chalTeam and TR.chalTeam(n or ROY.tier() or ROY.tierShown())
    return (team and team >= 2) and ROY.CHAL_LV_DROP_DUO or ROY.CHAL_LV_DROP
end
ROY.chalDrops, ROY.chalLivesUsed, ROY.myKills = {}, 0, { b = 0, e = 0, m = 0 }
function ROY.chalOn() return ROY.isChallenge ~= nil and ROY.isChallenge(ROY.tier()) end
-- 12-11 后来：挑战分单人（第 5 档）/ 双人（第 6 档）。几个人一队：这局锁定的难度（对局外按房主面板选的）；不是挑战 = nil
-- 12-23 用户：挑战里 Boss 的等级属性修好（以前一挨打血就掉回 1 级）+ 每只 Boss 给兵器升级。血和登楼一样：单人减半、双人不减。
-- 只在挑战：收集 / 六十六天一开局就十几、二十几级，又没有兵器奖励，照修的话血会一下变成好几倍。nil = 照旧
ROY.CHAL_BOSS_HP = { 0.5, 1.0 }
function ROY.bossHpMul()
    if not ROY.chalOn() then return nil end
    return (ROY.CHAL_BOSS_HP[ROY.chalTeam() or 1] or 1.0) * (ROY.easeMul() or 1)
end
function ROY.chalTeam(n)
    local TR = ROY.TIER
    if n == nil then n = (ROY.active and ROY.active() and ROY.tier()) or ROY.cfg.tier end
    return TR and TR.chalTeam and TR.chalTeam(n) or nil
end
-- 双人：分数和击杀两人共享 = 两人相加（各台都按相加的显示、上传）。队友的击杀经 ry|ck|Boss,精英,小怪 每 2 秒发一次（statusTick）
ROY.peerKills = {}
ROY.peerRk = {}      -- 12-11 用户"双人榜一队一行"：队友的排位身份（随 ry|ck 第 4 项发，交战绩时一起报，服务器按两人记一行）
local function myRkPid()
    local rk = ROY.rankedSvc and ROY.rankedSvc()
    local ok, v = pcall(function() return rk and rk.myPid and rk.myPid() end)
    v = ok and tostring(v or "") or ""
    return v:match("^%x+$") and #v <= 16 and v or ""
end
function ROY.chalKillsWire()
    local k = ROY.myKills or {}
    return string.format("%d,%d,%d,%s", k.b or 0, k.e or 0, k.m or 0, myRkPid())
end
function ROY.onChalKills(from, data)
    data = tostring(data or "")
    local b, e, m, rk = data:match("^(%d+),(%d+),(%d+),?(%x*)$")
    if not b or #data > 60 then return end
    ROY.peerKills[from] = { b = tonumber(b), e = tonumber(e), m = tonumber(m) }
    if rk ~= "" and #rk <= 16 then ROY.peerRk[from] = rk end
end
-- 这局要显示 / 上传的分数和击杀：单人 = 我自己的；双人 = 这局上场的人加起来
function ROY.chalTotals(me)
    me = me or myPid()
    local k = ROY.myKills or {}
    local t = { sc = scoreOf(me) or 0, b = k.b or 0, e = k.e or 0, m = k.m or 0 }
    if (ROY.chalTeam() or 1) >= 2 then
        for pid in pairs(rule().parts or {}) do
            if pid ~= me then
                local pk = ROY.peerKills[pid] or {}
                t.sc = t.sc + (scoreOf(pid) or 0)
                t.b, t.e, t.m = t.b + (pk.b or 0), t.e + (pk.e or 0), t.m + (pk.m or 0)
            end
        end
    end
    return t
end
function ROY.chalDropWire()
    local t = {}
    for _, d in ipairs(ROY.chalDrops or {}) do t[#t + 1] = string.format("%.0f", d) end
    return table.concat(t, ",")
end
-- 客机：房主的整张表（只会变长；短了 = 换了房主或者乱序，按长的留）
function ROY.onChalDrops(data)
    local list = {}
    for v in tostring(data or ""):gmatch("(%d+)") do list[#list + 1] = tonumber(v) end
    if #list > 64 then return end
    table.sort(list)
    local before = #(ROY.chalDrops or {})
    if #list < before then return end
    ROY.chalDrops = list
    if #list > before then ROY.chalDropNotice(#list - before) end
end
function ROY.chalDropNotice(n)
    local lv = ROY.worldLevel and ROY.worldLevel(now())
    out("庞镇生存（挑战）：有人倒下，世界等级 -%d（现在 %s，第 %d 次）", ROY.chalLvDrop() * (n or 1), tostring(lv), #(ROY.chalDrops or {}))
    if ctx.notice then
        ctx.notice(string.format(T("世界等级 -%d", "WORLD LEVEL -%d"), ROY.chalLvDrop() * (n or 1)),
            lv and string.format(T("现在 %d 级", "NOW LEVEL %d"), lv) or "", 3.0)
    end
end
-- 房主：一次倒下记进表、广播
function ROY.chalDropAdd(why)
    if not isHost() then return end
    local base = ROY.fightSeenAt or ROY.startAt
    if not base then return end
    ROY.chalDrops = ROY.chalDrops or {}
    ROY.chalDrops[#ROY.chalDrops + 1] = math.max(0, now() - base)
    table.sort(ROY.chalDrops)
    rel("ry|wl|" .. ROY.chalDropWire())
    out("庞镇生存（挑战）：%s，世界等级表 %s", tostring(why), ROY.chalDropWire())
    ROY.chalDropNotice(1)
end
-- 世界等级（挑战）：sec = 和 ROY.mobLevel 同一个起点的秒数
function ROY.chalLevel(n, sec)
    local TR = ROY.TIER
    local lo, hi
    if TR then lo, hi = TR.levelRange(n) end
    if not lo then return nil end
    local step = TR.LEVEL_STEP_SEC or 180
    sec = math.max(0, tonumber(sec) or 0)
    local base, baseSec = lo, 0
    for _, d in ipairs(ROY.chalDrops or {}) do
        if d > sec then break end
        local cur = math.min(hi, base + math.floor((d - baseSec) / step + 1e-9))
        base, baseSec = math.max(lo, cur - ROY.chalLvDrop(n)), d
    end
    return math.min(hi, base + math.floor((sec - baseSec) / step + 1e-9))
end
-- 这局交挑战排行榜（我这局有上场、是挑战；每局只交一次）。走排位 mod 的插件（RCHAL，签名 = 排位身份）
-- 12-21 六十六天也交（第 3 个榜，一人一行）：分数 = 这局最高分（ROY.peakScore），击杀是自己的。
-- 用户"无限模式对局结束不好定义，应该是玩家死亡时 / 弃权时 / 离开房间时来做"：六十六天每次倒下 / 弃权 / 离开房间（rulesEnd）都交，
-- 不限每局一次（数字和上次交的一样就不重发）；带这局编号 rid，服务器按它数局数、每人只留最好的
function ROY.d66On() local TR = ROY.TIER; return TR ~= nil and TR.SIXTYSIX ~= nil and ROY.tier() == TR.SIXTYSIX end
-- ---------------------------------------------------------------- 12-23 退出的人回来接着打
-- 用户："退出的人能回来接着打"。房主认出是同一个人（多人模块 MP.seatOf）→ canReturn 问能不能回 → onSeat 把旧编号名下的东西挪到新编号，
-- 再告诉所有人（ry|seat，30 秒内每 2 秒发一次，他可能还没收到这局的状态）。倒下次数 / 分数以房主为准；挑战的装备由他自己那台记着
function ROY.deathsOf(pid)      -- 挑战：这个人倒过几次
    if pid == myPid() then return ROY.deathN or 0 end
    local n = 0
    for k in pairs(ROY.scoreSeen or {}) do
        local a, b = tostring(k):match("^d(%d+):(%d+)$")
        if tonumber(a) == pid then n = math.max(n, tonumber(b)) end
    end
    -- 原来的房主自己倒下不发消息，接任的人只知道总次数：两个人的局 = 总数减我的
    if (ROY.chalTeam() or 1) == 2 then n = math.max(n, #(ROY.chalDrops or {}) - (ROY.deathN or 0)) end
    return n
end
function ROY.canReturn(old)
    if (ROY.outPids or {})[old] then return false end
    return not (ROY.chalOn() and ROY.deathsOf(old) >= ROY.CHAL_LIVES)
end
function ROY.seatMove(new, old)
    for _, t in ipairs({ ROY.score, ROY.peerKills, ROY.peerRk, ROY.spawnOf }) do
        if type(t) == "table" and t[old] ~= nil then t[new], t[old] = t[old], nil end
    end
    for _, c in pairs(ROY.CORPSE and ROY.CORPSE.list or {}) do if c.owner == old then c.owner = new end end
end
function ROY.onSeat(new, old)
    local k, d = ROY.peerKills[old] or {}, ROY.chalOn() and ROY.deathsOf(old) or 0
    ROY.seats = ROY.seats or {}
    ROY.seats[new] = { till = now() + 30, wire = string.format("%d|%d|%d|%d,%d,%d", new, old, d, k.b or 0, k.e or 0, k.m or 0) }
    ROY.seatMove(new, old)
    ROY.spawnDirty = true
    scoreBroadcast(string.format("%d 号回来了（原来 %d 号）", new, old))
    ROY.seatTick()
end
function ROY.seatTick()
    if not isHost() then return end
    local tn = now()
    for pid, s in pairs(ROY.seats or {}) do
        if tn > s.till then ROY.seats[pid] = nil
        else ROY.seatSerial = (ROY.seatSerial or 0) + 1; rel(string.format("ry|seat|%d|%s", ROY.seatSerial, s.wire)) end      -- 带序号：一字不差的包会被当重复丢掉
    end
end
local function seatNow() return tostring(ROY.baseEpoch(rule().modeEpoch or ROY.epoch)) .. ":" .. tostring(rule().mid) end
function ROY.onSeatMsg(data)
    local new, old, d, b, e, m = tostring(data):match("^%d+|(%d+)|(%d+)|(%d+)|(%d+),(%d+),(%d+)$")
    new, old, d = tonumber(new), tonumber(old), tonumber(d)
    if not new then return end
    if new ~= myPid() then return ROY.seatMove(new, old) end
    if ROY.back or not ROY.tier() then return end      -- 还没收到这局的难度：等下一次
    local kp = ROY.keep and ROY.keep.key == seatNow() and ROY.keep or nil
    local k, mk = kp and kp.kills or {}, ROY.myKills or {}
    ROY.back = { old = old, gear = ROY.chalOn() and kp and kp.gear or nil, worn = kp and kp.worn }
    ROY.deathN = math.max(ROY.deathN or 0, d, ROY.chalOn() and 0 or kp and kp.deathN or 0)
    if ROY.chalOn() then ROY.chalLivesUsed = math.max(ROY.chalLivesUsed or 0, d) end
    ROY.myKills = { b = math.max(mk.b or 0, k.b or 0, tonumber(b)), e = math.max(mk.e or 0, k.e or 0, tonumber(e)), m = math.max(mk.m or 0, k.m or 0, tonumber(m)) }
    if kp then ROY.peakScore = math.max(ROY.peakScore or 0, kp.peak or 0) end
    ROY.seatMove(new, old)
    out("庞镇生存：接回原来的位置（原来 %d 号）：倒过 %d 次，击杀 %d / %d / %d，%s", old, d, ROY.myKills.b, ROY.myKills.e, ROY.myKills.m,
        kp and "本机还记着离开时的样子" or "本机没有记录（重开过游戏）")
    if ctx.notice then
        ctx.notice(T("欢迎回来，接着打", "WELCOME BACK"), ROY.chalOn() and string.format(T("分数保留 · 还剩 %d 条命", "SCORE KEPT · %d LIVES LEFT"), math.max(0, ROY.CHAL_LIVES - ROY.chalLivesUsed))
            or T("分数接着算", "YOUR SCORE IS KEPT"), 4.0)
    end
end
function ROY.seatKeep(why)      -- 退出房间那一下（角色还在庞镇存档里）
    if not (ROY.mid and ROY.epoch and (ROY.myStart or ROY.startAt)) or ROY.isOut then return end
    local kp = { key = tostring(ROY.baseEpoch(ROY.epoch)) .. ":" .. tostring(rule().mid), kills = ROY.myKills, peak = ROY.peakScore, deathN = ROY.deathN }
    local C = ROY.CORPSE
    if ROY.chalOn() and C and C.bagWire and ROY.SAVE and ROY.SAVE.state == "royale" and not ROY.SAVE.busy then
        local ok, w = pcall(C.bagWire)
        if ok and w ~= "" then
            local on = {}
            for _, it in ipairs(C.equipped()) do on[#on + 1] = it.k .. ":" .. it.id end
            kp.gear, kp.worn = w, table.concat(on, ",")
        elseif not ok then out("!! 里武林（接回）：离开时的装备没记下：%s", tostring(w)) end
        if ROY.back and ROY.back.gear and not kp.gear then kp.gear, kp.worn = ROY.back.gear, ROY.back.worn end
    end
    ROY.keep = kp
end
function ROY.seatGear(tn)
    local b = ROY.back
    if not b.gear or ROY.dead or not (ROY.CORPSE and ROY.arrived) or tn - ROY.arrived < 1.0 then return end
    local g = b.gear
    b.gear = nil
    local ok, err = pcall(ROY.CORPSE.bagBack, g, b.worn)
    if not ok then out("!! 里武林（接回）：还装备出错 %s", tostring(err)) end
end

local function midHex(mid)      -- 这局编号 → 8 位十六进制（乘 31 累加取模，只用来分辨局）
    local h, str = 7, tostring(mid or "")
    for i = 1, #str do h = (h * 31 + str:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end
-- 12-23 直接退出房间时会话已经没了，编号读回来是 0 → 以前退出房间一次都没交上。改用退出前的编号（ROY.lastMe，chalNote 记）
function ROY.chalNote()
    local me = myPid()
    if me > 0 and participant(me) then ROY.lastMe = me end
end
function ROY.chalSubmit(why)
    local d66 = ROY.d66On()
    if not (ROY.chalOn() or d66) then return false end
    if not d66 and ROY.chalSubmitted == rule().mid then return false end
    if not d66 and ROY.ease() > 1 then      -- 12-24 用户：正常以外的难度不上榜
        ROY.chalSubmitted = rule().mid
        out("庞镇生存（挑战）：难度 %s，成绩不上榜（%s）", ROY.TIER.easeName(ROY.ease()), tostring(why))
        return false
    end
    local me, quit = myPid(), false
    if me <= 0 then me, quit = ROY.lastMe or 0, true end
    local inIt = participant(me) or quit and (rule().parts or {})[me] ~= nil      -- participant 要求人还在房间里
    if not (inIt and (ROY.myStart or ROY.startAt)) then return false end
    -- 双人退出时也交：队友打完还会再交，服务器一队只留最好的。只让留下的人交的话，两人前后脚退出就谁都没交（12-23 17:31 双开）
    local t
    if d66 then
        notePeak()
        local k = ROY.myKills or {}
        t = { sc = ROY.peakScore or 0, b = k.b or 0, e = k.e or 0, m = k.m or 0, k = 3, rid = midHex(tostring(ROY.baseEpoch(ROY.epoch)) .. ":" .. tostring(rule().mid)) }
        local sig = string.format("%s|%d|%d|%d|%d", tostring(rule().mid), t.sc, t.b, t.e, t.m)
        if ROY.d66Sig == sig then return false end
        ROY.d66Sig = sig
    else
        ROY.chalSubmitted = rule().mid
        t = ROY.chalTotals(me)      -- 双人 = 两人相加
        t.k = ROY.chalTeam() or 1      -- 上哪个榜：1 单人 / 2 双人
    end
    t.sec = math.max(0, now() - (not ROY.back and ROY.myStart or ROY.startAt or ROY.myStart))      -- 接回来的人按整局算
    t.lv = ROY.worldLevel and ROY.worldLevel(now()) or 0
    if t.k == 2 then      -- 12-11 一队一行：报上队友（排位身份 + 昵称；对方没装 / 没启用武林盟主时只有昵称）
        for pid in pairs(rule().parts or {}) do
            if pid ~= me then
                t.mate = ROY.peerRk[pid] or ""
                t.mateNick = (mp and mp.nameOf and mp.nameOf(pid)) or (tostring(pid) .. "号")
                break
            end
        end
    end
    local rk = ROY.rankedSvc and ROY.rankedSvc()
    local ok = rk and rk.chalSubmit and rk.chalSubmit(t)
    out("庞镇生存（挑战）：这局战绩（%s，%s）分 %d / Boss %d / 精英 %d / 小怪 %d / %.0f 秒 / 等级 %s → 排行榜 %s", tostring(why), t.k == 3 and "六十六天·最高分" or t.k == 2 and "双人" or "单人", t.sc, t.b or 0, t.e or 0, t.m or 0,
        t.sec, tostring(t.lv), ok and "交了" or "没交（武林盟主没启用 / 没同意）")
    return ok
end

-- 倒下：发分数事件和 PvP 战利品，记录击杀来源和倒下位置供复活使用。
function ROY.deathBegin(killer, why)
    local tn = now()
    if ROY.d66On and ROY.d66On() then pcall(ROY.chalSubmit, "倒下") end      -- 12-21 六十六天：倒下就交一次（分数清零前，按这局最高分）
    if ROY.rguard then ROY.rguardEnd("!! 无敌中又倒下了") end
    if ROY.veil then ROY.veilEnd("又倒下了") end
    if ROY.CORPSE then local okC, e = pcall(ROY.CORPSE.onDeath, why); if not okC then out("!! 里武林（遗物）：%s", tostring(e)) end end      -- 12-21 倒下留遗物
    ROY.deathN = (ROY.deathN or 0) + 1
    local n = ROY.deathN
    killer = tonumber(killer) or 0
    -- 猜的凶手（guess / carry）可能是上一个交过手的人，被怪打死也会指过去：只认伤害载荷 / 来源读到的
    local how = rule().killerHow or rule().lastHitHow
    local pvp = killer ~= 0 and killer ~= myPid() and participant(killer) and (how == "pay" or how == "src")
        and not (TEAMS and TEAMS.sameTeam(myPid(), killer))
    local chal = ROY.chalOn()      -- 12-11 挑战：分数不清、扣一条命
    local lost = chal and 0 or scoreOf(myPid())
    if not chal then ROY.score[myPid()] = 0 end      -- 房主广播前先在本机清掉（HUD）
    local livesLeft
    if chal then
        ROY.chalLivesUsed = (ROY.chalLivesUsed or 0) + 1
        livesLeft = math.max(0, ROY.CHAL_LIVES - ROY.chalLivesUsed)
    end
    scoreSend("dd", string.format("%d|%d|%s", n, pvp and killer or 0, pvp and "p" or "e"))
    if pvp then ROY.sendSpoils(killer, n) end
    local _, l = ROY.here()
    local hp = mp.selfHp and mp.selfHp()
    ROY.dead = { at = tn, killer = killer, n = n, pvp = pvp, native = hp and hp <= 0,
        pos = l and { X = l.X, Y = l.Y, Z = l.Z } }
    if chal and livesLeft <= 0 then
        out("庞镇生存（挑战）：%d 条命用完，这局结束", ROY.CHAL_LIVES)
        ROY.chalSubmit("命用完")
        ROY.out("out", T("挑战结束 · 3 条命用完", "CHALLENGE OVER · NO LIVES LEFT"),
            ROY.ease() > 1 and T("这个难度不上榜；你的存档马上切回", "THIS DIFFICULTY IS NOT RANKED; BACK TO YOUR SAVE")
                or T("战绩已交挑战排行榜；你的存档马上切回", "RESULT SENT TO THE CHALLENGE BOARD; BACK TO YOUR SAVE"))
        return true
    elseif chal then
        if ctx.notice then
            ctx.notice(T("你倒下了", "YOU DIED"), string.format(T("还剩 %d 条命 · 世界等级 -%d · 分数保留", "%d LIVES LEFT · WORLD LEVEL -%d · SCORE KEPT"),
                livesLeft, ROY.chalLvDrop()), 4.0)
        end
    elseif ctx.notice then
        ctx.notice(pvp and string.format(T("被 %s 击败", "DEFEATED BY %s"), pidName(killer)) or T("你倒下了", "YOU DIED"),
            string.format(T("等待复活%s", "WAITING TO RESPAWN%s"),
                lost > 0 and string.format(T(" · 失去 %d 分", " · LOST %d PTS"), lost) or ""), 4.0)
    end
    out("庞镇生存：我倒下（%s，凶手 %s，依据 %s，%s），分数 %d 清零，%.0f 秒后复活", tostring(why or "倒下"), tostring(killer),
        tostring(how), pvp and "算玩家击败" or "不算玩家击败", lost, ROY.RESPAWN_SEC)
    return true
end
-- 被击败：把身上装着的主武器 / 影武（各最多 2 把，木剑不算）发给击败者（ry|kk|击败者|第几次倒下|w:Id,s:Id）
function ROY.sendSpoils(killer, n)
    local list = {}
    local okL, m, s = pcall(function() return G.loadoutLists and G.loadoutLists() end)
    if ROY.CORPSE and ROY.CORPSE.enabled() then okL = false end      -- 12-21 有遗物的玩法：兵器在石碑上，不再复制给击败者（药 / 暗源 / 尘埃奖励照给）
    if okL then
        local nw, ns = 0, 0
        for _, id in ipairs(m or {}) do
            if nw < 2 and idOk(id) and id ~= (KIT and KIT.START_WEAPON) then nw = nw + 1; list[#list + 1] = "w:" .. id end
        end
        for _, id in ipairs(s or {}) do
            if ns < 2 and idOk(id) then ns = ns + 1; list[#list + 1] = "s:" .. id end
        end
    end
    local items = table.concat(list, ",")
    local ok = rel(string.format("ry|kk|%d|%d|%s", killer, n, items))
    out("庞镇生存（PvP）：身上的兵器发给击败者 %d 号：%s%s", killer, items ~= "" and items or "-", ok and "" or "（没发出去）")
    return ok
end
-- 我击败了别人：药回满、暗源回满、尘埃、对方身上兵器里我没有的
function ROY.killReward(from, items)
    local got, names = 0, {}
    if KIT and KIT.lootGear then
        local okG, n, nm = pcall(KIT.lootGear, items)
        if okG then got, names = n or 0, nm or {} else out("!! 庞镇生存（PvP）：拿兵器出错 %s", tostring(n)) end
    end
    local pot = KIT and KIT.potionFull and KIT.potionFull() or false
    local sp = ROY.spiritAdd(999, "击败玩家")
    local dust = ROY.addDust(ROY.KILL_DUST)
    out("庞镇生存（PvP）：击败 %s：兵器 %d 件（%s）、药回满 %s、暗源 +%s、尘埃 +%d %s", pidName(from), got,
        #names > 0 and table.concat(names, "、") or "-", tostring(pot), tostring(sp), ROY.KILL_DUST, dust and "" or "（!! 没加上）")
    if ctx.notice then
        local sub = string.format(T("药 / 暗源回满 · 尘埃 +%d", "POTIONS / SPARK FULL · DUST +%d"), ROY.KILL_DUST)
        if got > 0 then sub = sub .. string.format(T(" · 兵器 %d 件", " · %d WEAPONS"), got) end
        ctx.notice(string.format(T("击败 %s", "DEFEATED %s"), pidName(from)), sub, 3.0)
    end
    return got
end
-- 钟的落点：游戏敲钟传送放人的地方（DT_BellData.TeleportTransform）。钟模型本身的坐标会卡在钟里，摆不上
-- （12-04 20:13 "空铃铛落点不可用"就是这样）。表读一次缓存；读不到退回 DATA.SPAWNS（只有庞镇 12 个）。
ROY.BELL_MATCH_R = 3000.0      -- 钟模型离它的传送点多远以内算同一个钟
function ROY.bellLandings()
    if ROY.bellLandList then return ROY.bellLandList end
    local list = {}
    local s = ensureServices and ensureServices()
    local eng = s and s.engine
    if eng and eng.bellTable then
        local ok, tbl = pcall(eng.bellTable)
        if ok and type(tbl) == "table" then
            for key, b in pairs(tbl) do
                if b.x and b.y and b.z then
                    list[#list + 1] = { X = b.x, Y = b.y, Z = b.z, yaw = b.yaw or 0.0, key = key }
                end
            end
        end
    end
    if #list == 0 then
        for _, sp in ipairs(DATA.SPAWNS or {}) do
            list[#list + 1] = { X = sp.x, Y = sp.y, Z = sp.z, yaw = sp.yaw or 0.0, key = sp.key, name = sp.name }
        end
        out("庞镇生存（复活）：游戏钟表没读到，钟的落点只认 %d 个出生铃铛", #list)
    else
        ROY.bellLandList = list
        out("庞镇生存（复活）：钟的落点 %d 个（游戏钟表）", #list)
    end
    for _, sp in ipairs(DATA.SPAWNS or {}) do      -- 补中文名
        for _, b in ipairs(list) do if b.key == sp.key then b.name = sp.name end end
    end
    return list
end
-- 当前世界已加载的钟（findAll MelodiousBell，同一个世界的），每个换成它的传送落点，按离 origin 的三维距离排序。
-- far = true 从远到近，否则从近到远。canUse(落点) 过滤。返回 { {pos, d, name}, … }
function ROY.loadedBells(origin, p1, far, canUse)
    if not origin then return {} end
    local okW, world = pcall(function() return p1:GetWorld() end)
    if not okW or not valid(world) then return {} end
    local lands = ROY.bellLandings()
    local res, seen = {}, {}
    for _, bell in ipairs(findAll("MelodiousBell")) do
        if valid(bell) then
            local ok, pos = pcall(function()
                local bellWorld = bell:GetWorld()
                if not valid(bellWorld) or bellWorld:GetAddress() ~= world:GetAddress() then return nil end
                return bell:K2_GetActorLocation()
            end)
            if ok and pos then
                local land, ld
                for _, b in ipairs(lands) do
                    local d = dist2(b, pos)
                    if d <= ROY.BELL_MATCH_R ^ 2 and (not ld or d < ld) then land, ld = b, d end
                end
                if not land then      -- 表里对不上（不该有）：退回钟模型坐标，摆不上会换下一个
                    land = { X = pos.X, Y = pos.Y, Z = pos.Z, name = "钟模型坐标" }
                end
                if not seen[land] and (not canUse or canUse(land)) then
                    seen[land] = true
                    res[#res + 1] = { pos = land, d = dist2(land, origin), name = land.name or land.key }
                end
            end
        end
    end
    table.sort(res, function(a, b) if far then return a.d > b.d end return a.d < b.d end)
    return res
end
function ROY.farthestLoadedBell(origin, p1, canUse)
    local c = ROY.loadedBells(origin, p1, true, canUse)[1]
    if c then return c.pos, c.d end
end
-- 按顺序试着摆到候选钟上（最多 3 个），返回摆上的那个
function ROY.placeAtBells(p1, cands, why)
    if not mp.placeSelf then return nil end
    for i = 1, math.min(3, #cands) do
        local c = cands[i]
        local okP, res = pcall(mp.placeSelf, c.pos.X, c.pos.Y, c.pos.Z + 80.0, c.pos.yaw or 0.0,
            c.pos.X, c.pos.Y, c.pos.Z + 80.0)
        out("庞镇生存（%s）：钟「%s」（离参照点 %.0f 米）%s", why, tostring(c.name), math.sqrt(c.d) / 100,
            okP and res == true and "摆上了" or "!! 摆不上")
        if okP and res == true then return c end
    end
    return nil
end

-- 读完庞镇存档后保留实际落点，有其他参赛者贴近才挪到当前世界的空铃铛。
function ROY.placeAfterSave(p1)
    local ok, origin = pcall(function() return p1:K2_GetActorLocation() end)
    if not ok or not origin then return false end
    local others = {}
    local me = myPid()
    for _, pid in ipairs(participantIds()) do
        if pid ~= me and not ROY.outPids[pid] and mp.position and not (mp.watchOnly and mp.watchOnly(pid)) then
            local pos = mp.position(pid)
            if pos then others[#others + 1] = pos end
        end
    end
    local radius2 = 1000 ^ 2
    local function vacant(pos)
        for _, other in ipairs(others) do
            if dist2(pos, other) <= radius2 then return false end
        end
        return true
    end
    if vacant(origin) then
        out("庞镇生存（出生点）：读档落点 10 米内无其他玩家，原地开局")
    else
        local cands = ROY.loadedBells(origin, p1, true, function(pos)
            return dist2(pos, origin) > radius2 and vacant(pos)
        end)
        if #cands > 0 and mp.placeSelf then
            local c = ROY.placeAtBells(p1, cands, "出生点")
            if c then
                out("庞镇生存（出生点）：落点 10 米内有其他玩家，坐标传送到空铃铛「%s」", tostring(c.name))
            else
                out("!! 庞镇生存（出生点）：空铃铛落点不可用，原地开局")
            end
        else
            out("!! 庞镇生存（出生点）：附近有其他玩家，但没有可用的已加载空铃铛，原地开局")
        end
    end
    ROY.placed = true
    return true
end

-- 复活落点（12-06 用户重申规则）：只在当前世界已加载的钟里挑，按离倒下位置算——
--   被玩家打死 → 最远的钟；被怪打死 / 来源不明 → 最近的钟。
-- 12-03 d55db824 起只管被玩家打死那种、怪打死交给游戏原版复活：可多人房锁血，模组判倒时角色常常没真死，
-- 于是"原地复活"（12-04 / 12-05 日志一半是这样）；真死时游戏又把人送到它自己的复活点（不是最近的钟）。
-- 现在两种都由模组摆；游戏已经把人挪走的也照样按倒下位置重挑。没有可用的钟才留在原地 / 游戏复活点。
function ROY.respawnStep(tn)
    local d = ROY.dead
    if not d then return end
    if ROY.isOut or tonumber(rule().my) ~= 1 then ROY.dead = nil; return end
    if tn - d.at < ROY.RESPAWN_SEC or ROY.gameLoading() or not ROY.settled(tn) then return end
    local p1 = getP1()
    if not valid(p1) then return end
    local hp = mp.selfHp and mp.selfHp()
    if not hp then return end
    if hp <= 0 then
        d.native = true
        return
    end
    if d.native and hp <= (mp.deadHp and mp.deadHp() or 1.0) then return end

    local cands = {}
    if mp.placeSelf then
        local origin = d.pos
        if not origin then local _, l = ROY.here(); origin = l end
        local okB, list = pcall(ROY.loadedBells, origin, p1, d.pvp)
        if okB and type(list) == "table" then cands = list
        else out("!! 庞镇生存（复活）：挑钟出错 %s", tostring(list)) end
    end
    if not mp.reviveSelf(1.0, "庞镇复活") then return end
    ROY.dead = nil
    ROY.rguardBegin(tn)
    ROY.veilBegin(tn)      -- 12-22 复活保护：30 秒内怪不发现我，出手就取消

    local which = d.pvp and "被玩家击败 → 最远的钟" or "被怪打死 → 最近的钟"
    out("庞镇生存（复活）：%s，已加载的钟 %d 个%s", which, #cands, d.native and "（游戏已真死复活过）" or "")
    local c = #cands > 0 and ROY.placeAtBells(p1, cands, "复活") or nil
    local how
    if c then
        how = (d.pvp and T("最远的铃铛", "FARTHEST BELL") or T("最近的铃铛", "NEAREST BELL")) .. " · " .. tostring(ROY.dispName(c.name) or c.name)
    else
        how = d.native and T("已在游戏复活点站起", "AT THE GAME RESPAWN POINT") or T("原地复活", "IN PLACE")
        out("!! 庞镇生存（复活）：没有能摆上的已加载铃铛，%s", d.native and "留在游戏复活点" or "原地站起")
    end
    out("庞镇生存（复活）：%s（倒下 %.1f 秒）", how, tn - d.at)
    ROY.respawnHow = how
    ROY.respawnNotice()
end
-- 12-02 用户"刚传送加载完、屏幕还没亮就被怪杀了"（01:37 / 01:38 两次：落地后游戏先卡 8–10 秒——换世界后 Boss 重新预载，
-- 彭猛一只同步读 3–16 秒——卡完 4–5 秒就挨打，到死一招没出）→ 复活后全程无敌：
--   · 站起那一刻开始；游戏传送换世界会换新角色，新角色一出来就重挂（GE_FlowInvulnerable，和新角色冻住同一个）
--   · 到了铃铛之后，玩家第一次推摇杆 / 按下新的键就撤；最多 RESPAWN_GUARD_SEC 秒（用户定 30）
--   · 这 30 秒只算游戏在走的时间：一帧最多算 RGUARD_DT_MAX 秒（Boss 预载卡 9 秒那一帧不吃掉保护时间）；游戏报还在加载也不算
--   · 诊断：保护期间每秒一行"游戏加载中 / 移动输入 / 按着的键 / 位置"
ROY.RESPAWN_GUARD_SEC = 30.0
ROY.RGUARD_DT_MAX = 0.5
ROY.RGUARD_MOVE = 0.3          -- 移动输入超过这么多算玩家推了摇杆 / 按了方向键
ROY.RGUARD_HARD_MAX = 150.0    -- 从站起算的保护上限
-- 复活提示：落点 · 自动装上几件（ROY.CORPSE.reequip 之后再写一次，gear 才有） · 复活保护
function ROY.respawnNotice(gear)
    if not ctx.notice then return end
    ctx.notice(T("复活", "RESPAWNED"), tostring(ROY.respawnHow or "") .. (gear and gear > 0 and string.format(T(" · 已装上 %d 件", " · %d EQUIPPED"), gear) or "")
        .. string.format(T(" · %d 秒内怪不会发现你，出手即取消", " · UNSEEN BY MOBS FOR %d S, ENDS WHEN YOU ATTACK"), math.floor(ROY.VEIL_SEC)), 4.0)
end
function ROY.rguardBegin(tn)
    if ROY.rguard then ROY.rguardEnd("又一次复活") end
    ROY.rguard = { at = tn, last = tn, live = 0.0, diagAt = -1e9 }
    out("庞镇复活（无敌）：开始，传送 / 加载期间都无敌，到了以后第一次操作或 %.0f 秒（游戏时间）撤", ROY.RESPAWN_GUARD_SEC)
end
function ROY.rguardEnd(why)
    local g = ROY.rguard
    if not g then return end
    ROY.rguard = nil
    local p1 = getP1()
    local addr
    if p1 and valid(p1) then pcall(function() addr = p1:GetAddress() end) end
    local removed = false
    if g.inv and addr and addr == g.addr and G.LO and G.LO.removeGE and not ROY.frozen then
        removed = G.LO.removeGE(p1, ROY.FREEZE_GE, "庞镇复活：撤掉无敌") ~= false
    end
    out("庞镇复活（无敌）：结束（%s）；到了以后护了 %.1f 秒（游戏时间），从站起算 %.1f 秒；%s", tostring(why), g.live or 0,
        now() - (g.at or now()), g.inv and (removed and "无敌已撤" or "角色已换 / 冻住中，不用撤") or "这次没挂上无敌")
end
-- 游戏自己的"正在加载关卡"标记（PBZGameInstance.IsLoadingLevel，usmap 查到的 Bool）；读不到返回 nil
ROY.RG_GI = nil
function ROY.gameLoading()
    if G and G.gameLoading then return G.gameLoading() end      -- 12-08 §523 基础包适配层同一份（老基础包没有 = 下面照旧）
    local gi = ROY.RG_GI
    if not (gi and valid(gi)) then
        gi = nil
        local okA, list = pcall(FindAllOf, "PBZGameInstance")
        for _, o in pairs(okA and list or {}) do
            local nm
            pcall(function() nm = o:GetFullName() end)
            if valid(o) and not (type(nm) == "string" and nm:find("Default__", 1, true)) then gi = o; break end
        end
        ROY.RG_GI = gi
    end
    if not gi then return nil end
    local ok, v = pcall(function() return gi.IsLoadingLevel end)
    if ok and type(v) == "boolean" then return v end
    return nil
end
-- 玩家这一刻的操作：移动输入大小（驱动组件的 GetCurrentMoveInputWorldSpace，冲刺技能读的就是它）+ 按着的输入名
local function rguardInput(p1)
    local mv
    local okL, ld = pcall(function() return p1:GetLocomotionDriverComponent() end)
    if okL and valid(ld) then
        local ok, v = pcall(function() return ld:GetCurrentMoveInputWorldSpace() end)
        if ok and v then mv = math.sqrt((v.X or 0) ^ 2 + (v.Y or 0) ^ 2) end
    end
    local held
    if G.holdingInputs then
        local okH, h = pcall(G.holdingInputs, p1)
        if okH and type(h) == "table" then held = h end
    end
    return mv, held
end
function ROY.rguardStep(tn)
    local g = ROY.rguard
    if not g then return end
    if rule().st ~= "fight" or not playing() or ROY.isOut then ROY.rguardEnd("对局不在交手 / 出局"); return end
    if tn - g.at >= ROY.RGUARD_HARD_MAX then ROY.rguardEnd(string.format("从站起算超过 %.0f 秒，兜底撤", ROY.RGUARD_HARD_MAX)); return end
    local dt = math.max(0, math.min(tn - (g.last or tn), ROY.RGUARD_DT_MAX))
    g.last = tn
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local addr
    pcall(function() addr = p1:GetAddress() end)
    if addr ~= g.addr or (not g.inv and tn >= (g.retryAt or 0)) then
        if addr ~= g.addr then g.base = nil end      -- 新角色：按着的键重新记底
        g.addr = addr
        g.inv = G.LO and G.LO.applyGE and G.LO.applyGE(p1, ROY.FREEZE_GE, "庞镇复活：无敌（传送 / 加载中）") == true
        g.retryAt = tn + 1.0
        g.n = (g.n or 0) + 1
        if g.n <= 6 then
            out("庞镇复活（无敌）：%s挂上%s", g.n == 1 and "" or "换了角色，重新", g.inv and "了" or "失败（1 秒后再试）")
        end
    end
    local loading = ROY.gameLoading()
    if not g.arrivedAt and not loading then
        g.arrivedAt = tn
        out("庞镇复活（无敌）：到了（从站起 %.1f 秒），游戏加载中 %s；开始等玩家操作", tn - g.at, tostring(loading))
        if ROY.CORPSE and ROY.CORPSE.enabled() then
            ROY.CORPSE.handFix("复活到了")
            local okE, names = pcall(ROY.CORPSE.reequip, "复活到了")      -- 12-22 背包里的武器 / 影武 / 药装进空格，还有空格领一次补给
            if okE and type(names) == "table" and #names > 0 then ROY.respawnNotice(#names)
            elseif not okE then out("!! 里武林（复活装备）：%s", tostring(names)) end
        end
    end
    local mv, held = rguardInput(p1)
    if tn - g.diagAt >= 1.0 then
        g.diagAt = tn
        local names = {}
        for k in pairs(held or {}) do names[#names + 1] = tostring(k) end
        table.sort(names)
        local l
        pcall(function() l = p1:K2_GetActorLocation() end)
        out("庞镇复活（无敌诊断）：%s 游戏加载中 %s，移动输入 %s，按着 %s，位置 (%.0f, %.0f, %.0f)，无敌 %s，到了以后护了 %.1f 秒",
            g.arrivedAt and "已到" or "传送中", tostring(loading), mv and string.format("%.2f", mv) or "读不到",
            held and (#names > 0 and table.concat(names, " ") or "无") or "读不到", l and l.X or 0, l and l.Y or 0, l and l.Z or 0,
            g.inv and "有" or "没挂上", g.live or 0)
    end
    if not g.arrivedAt or loading == true then return end
    g.live = (g.live or 0) + dt
    if g.base == nil then g.base = held or {}; return end      -- 到了以后第一次读：之前就按着的键不算
    local newKey
    for k in pairs(held or {}) do if not g.base[k] then newKey = k; break end end
    if (mv and mv > ROY.RGUARD_MOVE) or newKey then
        ROY.rguardEnd(newKey and ("玩家按了 " .. tostring(newKey)) or string.format("玩家推了方向（%.2f）", mv))
    elseif g.live >= ROY.RESPAWN_GUARD_SEC then
        ROY.rguardEnd(string.format("到了以后 %.0f 秒没操作", ROY.RESPAWN_GUARD_SEC))
    end
end
function ROY.downHold(killer)
    if ROY.isOut or not (mp.reviveSelf and mp.downOut) then return false end      -- 多人模块旧：照旧出局（onSelfDeath）
    if TEAMS and TEAMS.downHold(killer) == true then return true end      -- 合作：先倒地等队友救，没人救再走复活
    return ROY.deathBegin(killer, "倒下")
end
-- 时间到（房主）：分数最高的获胜，广播后收场
local function standingsExit(pid, confirmedMember)
    local why = ROY.outPids[pid]
    if why then return why end
    if pid == myPid() and ROY.isOut then return "out" end
    if mp.leftMatch and mp.leftMatch(pid, confirmedMember) then return "left" end
end

function ROY.leaders()
    local best, list = 0, {}
    local present = mp.roomMembers and mp.roomMembers()
    for pid, n in pairs(ROY.score or {}) do
        n = tonumber(n) or 0
        if participant(pid) and n > 0 and (not present or present[pid]) and not standingsExit(pid) then
            if n > best then best, list = n, { pid } elseif n == best then list[#list + 1] = pid end
        end
    end
    table.sort(list)
    return list, best
end
-- 我在获胜名单里：给一颗榕树之心（每局一次；进的是现在读着的庞镇存档的背包）
local function winPrize(list)
    local me = false
    for _, pid in ipairs(list) do if pid == myPid() then me = true end end
    if not me or not participant(myPid()) or ROY.prizeMid == rule().mid then return false end
    ROY.prizeMid = rule().mid
    local ok = grantLocal("prop", ROY.WIN_PRIZE, 1)
    out("庞镇生存：获胜奖励 榕树之心（%s）%s", ROY.WIN_PRIZE, ok and "已加进背包" or "!! 没加上")
    return ok
end
local function winText(list, best)
    if #list == 0 then return T("时间到 · 没有人得分", "TIME UP · NO SCORE"), "" end
    local names, me = {}, false
    for _, pid in ipairs(list) do names[#names + 1] = pidName(pid); if pid == myPid() then me = true end end
    return me and T("你获胜了！", "YOU WIN!") or string.format(T("%s 获胜", "%s WINS"), table.concat(names, "、")),
        string.format(T("时间到 · %d 分", "TIME UP · %d PTS"), best)
end
function ROY.onWin(data)
    local pids, best = tostring(data):match("^([%d,]*)|(%d+)$")
    if not pids then return end
    local list = {}
    for pid in pids:gmatch("%d+") do list[#list + 1] = tonumber(pid) end
    ROY.winMid = rule().mid
    local a, b = winText(list, tonumber(best) or 0)
    if winPrize(list) then b = b .. T(" · 获得榕树之心", " · GOT THE BANYAN'S HEART") end
    if ctx.notice then ctx.notice(a, b, 8.0) end
    out("庞镇生存：时间到，获胜 %s（%s 分）", pids ~= "" and pids or "没有人", tostring(best))
end
function ROY.finishByScore(why)
    if not isHost() or ROY.winMid == rule().mid then return end
    ROY.winMid = rule().mid
    local list, best = ROY.leaders()
    local ids = {}
    for _, pid in ipairs(list) do ids[#ids + 1] = tostring(pid) end
    scoreBroadcast("结算前最后一次")
    rel(string.format("ry|win|%s|%d", table.concat(ids, ","), best))
    local a, b = winText(list, best)
    if winPrize(list) then b = b .. T(" · 获得榕树之心", " · GOT THE BANYAN'S HEART") end
    if ctx.notice then ctx.notice(a, b, 8.0) end
    out("庞镇生存：%s，获胜 %s（%d 分），收场", tostring(why), #ids > 0 and table.concat(ids, ",") or "没有人", best)
    if mp.finishMatch then mp.finishMatch("庞镇时间到") end
end

-- ---------------------------------------------------------------- PvP 转移
function ROY.transferReady()
    local s = ensureServices()
    return s ~= nil and s.journal.healthy() and s.transfer.ready() == true
end
function ROY.sendTransfer(killer)
    killer = tonumber(killer) or 0
    if not transferEnabled() or not participant(killer) or killer == myPid() then return false end
    local s = ensureServices()
    if not s then return false end
    return s.transfer.offer(killer)
end

local function transferTick(tn)
    local s = ensureServices()
    if s then
        s.transfer.step(tn)
        ROY.pendingXfer = s.transfer.pending()
    end
end
local function transferBusy()
    return BOX__.services ~= nil and BOX__.services.transfer.busy() == true
end

-- 12-23 用户"里武林房主退出也改成接着打"：换了房主、还是同一局（epoch 前半段和局号都一样）。
-- 计时、分数、遗物、死了哪些怪、Boss 排期各台本来就都有一份，不清空；接任的人只补房主才有的那几样
function ROY.baseEpoch(epoch) return mp.baseEpoch and mp.baseEpoch(epoch) or epoch end
function ROY.handover(epoch, s)
    ROY.epoch = epoch
    s.transfer.reset(epoch, ROY.mid)
    local host = isHost()
    if host then
        ROY.lockTier("接任房主")
        ROY.configMid, ROY.spawnDirty, ROY.hsAt, ROY.lastBeat = ROY.mid, true, -1e9, -1e9
    end
    local n, rx = 0, ROY.scoreRxAt or -1e9
    local q = ROY.scorePend or {}
    ROY.scorePend = {}
    for _, e in ipairs(q) do      -- 旧房主最后一张分数表之后的事件：他没算进去
        if e.at > rx then n = n + 1; if host then ROY.scoreEvent(myPid(), e.op, e.data) else rel("ry|" .. e.op .. "|" .. e.data) end end
    end
    if ROY.CORPSE and ROY.CORPSE.handover then ROY.CORPSE.handover() end
    if s.mobs and s.mobs.resync then s.mobs.resync() end
    out("庞镇生存：换了房主（%s），接着打这一局：已进行 %s，难度 %s，补报分数事件 %d 条", host and "我接任" or (tostring(mp.hostPid and mp.hostPid() or "?") .. " 号"),
        ROY.startAt and string.format("%.0f 秒", now() - ROY.startAt) or "还没开始计时", tostring(ROY.tier()), n)
end

local function ensureRound()
    local mid, epoch = rule().mid, rule().modeEpoch
    if type(epoch) ~= "string" or #epoch > 48 or not epoch:match("^[A-Za-z0-9_]+$") then return false end
    if ROY.mid == mid and ROY.epoch == epoch then return true end
    if ROY.mid == mid and ROY.epoch and ROY.baseEpoch(epoch) == ROY.baseEpoch(ROY.epoch) and BOX__.services then
        ROY.handover(epoch, BOX__.services)
        return true
    end
    -- 11-29：第一局倒计时那一下局号还没定（空 / 0）就先发了一次钟，局号一定下来这里清空又发一次 → 一局抽两次。
    -- 同一个 epoch、只是局号从"没定"变成定了：已经发的钟留着
    -- 11-29 复测仍抽两次（倒计时先发、紧接着局号 / epoch 一变又清）：改成"刚发过（5 秒内）就留着"——两局之间至少隔一整局，不会误留
    -- 11-30 复测：开局那一下 epoch 也会变，所以不能要求同一个 epoch；只认"还没进倒计时（空闲）时发的、5 秒内"的那一次
    -- （正常换下一轮时上一轮是在倒计时 / 交手里发的，不会误留）
    local keepSpawn = next(ROY.spawnOf or {}) ~= nil and now() - (ROY.dealAt or -1e9) < 5.0
        and (ROY.epoch == epoch or ROY.dealEpoch == epoch or ROY.dealSt == "idle" or ROY.dealSt == nil)
    -- 11-30 实测（单人房 F1）：倒计时里先按新 epoch 发了钟、ensureRound 才把 ROY.epoch 换过来 → 又清空重发（6「景炀轩」→ 5「八卦阁前路口」）。
    -- 发钟时记下的 epoch 就是这一局的，留着
    local keptOf, keptDeck = ROY.spawnOf, ROY.spawnDeck
    local s = ensureServices()
    if not s then return false end
    s.transfer.reset(epoch, mid)
    if not s.boss.reset(epoch, mid) then return false end
    if s.mobs then
        s.mobs.reset(ROY.baseEpoch(epoch), mid)      -- 种子按原来的 epoch：换房主以后才进来的人算出同一份名单
        if s.mobs.setRange then pcall(ROY.applyMobRange, s.mobs) end
    end
    ROY.epoch = epoch
    ROY.mid, ROY.on, ROY.isOut, ROY.cleared, ROY.placed = mid, false, false, false, false
    ROY.saveRefusedOut = nil
    ROY.startAt, ROY.finalAt, ROY.finalSpawned, ROY.finalRequested = nil, nil, false, false
    ROY.fightSeenAt = nil
    ROY.finalState, ROY.bossErrors, ROY.adoptKey, ROY.adoptUntil = nil, {}, nil, nil
    ROY.requestedBosses, ROY.spawnErrors, ROY.nearBoss, ROY.venueOf = {}, {}, false, {}
    ROY.bossPlanned, ROY.prewarmAgain = nil, nil
    ROY.challengeAt, ROY.challengeDone, ROY.challengeTryAt = {}, {}, {}
    ROY.infReset()
    ROY.outPids, ROY.spawned, ROY.enemies, ROY.bossActors, ROY.bossByAddr = {}, {}, {}, {}, {}
    ROY.xfer, ROY.xferAck, ROY.pendingXfer, ROY.notices = {}, {}, {}, {}
    ROY.kills, ROY.lastNear, ROY.lastPoll, ROY.lastBeat, ROY.lastTrack = 0, -1e9, -1e9, -1e9, -1e9
    if ROY.testStageReset then ROY.testStageReset() end      -- 12-22 测试刷 Boss 的阶段号每局从头排
    ROY.bellSnap, ROY.statePayload, ROY.configMid, ROY.allOutAt = nil, nil, nil, nil
    ROY.kitLooted, ROY.nearLogged, ROY.kitCheckAt, ROY.tp = {}, false, -1e9, nil
    ROY.score, ROY.scoreSeq, ROY.scoreSeen, ROY.scoreFrom, ROY.scoreSeenSeq = {}, 0, {}, nil, 0      -- 11-30 分数 / 复活
    ROY.scorePend, ROY.scoreRxAt = {}, nil
    ROY.back, ROY.seats, ROY.chalSubmitted, ROY.d66Sig = nil, {}, nil, nil      -- 12-23
    ROY.deathN, ROY.dead, ROY.winMid, ROY.prizeMid = 0, nil, nil, nil
    ROY.chalDrops, ROY.chalLivesUsed, ROY.myKills = {}, 0, { b = 0, e = 0, m = 0 }      -- 12-11 挑战：世界等级表 / 命数 / 我的击杀
    ROY.peakScore = 0      -- 12-21 六十六天排行榜：这局最高分
    ROY.peerKills = {}      -- 12-11 双人挑战：队友的击杀
    ROY.tierFlipLogged, ROY.configAskAt = nil, nil
    ROY.hostTier, ROY.hostTierMid, ROY.roundTier, ROY.roundTierMid = nil, nil, nil, nil
    ROY.roundMinMid, ROY.roundSpotMid, ROY.roundChanceMid = nil, nil, nil
    ROY.hostMinMid, ROY.hostSpotMid, ROY.hostChanceMid = nil, nil, nil
    ROY.roundLootMid, ROY.hostLootMid = nil, nil      -- 12-15 掉落方式
    ROY.midSaveAt, ROY.midSaveWait, ROY.forfeitAt = nil, nil, nil
    ROY.lockTier("新的一局")      -- 12-01 难度：房主进一局时锁定（客机等 ry|cfg）
    if ROY.leadDrop then ROY.leadDrop("新的一局") end
    -- 11-29：铃铛每局重新随机（主机发）、计时以主机为准（ROY.clock）
    ROY.spawnOf, ROY.spawnDeck, ROY.spawnDirty, ROY.spawnFallbackLogged, ROY.hsAt = {}, {}, false, false, -1e9
    if keepSpawn then ROY.spawnOf, ROY.spawnDeck, ROY.spawnDirty = keptOf, keptDeck, true end
    ROY.arrived, ROY.myStart, ROY.waitLogged = nil, nil, nil
    ROY.hostHeardAt, ROY.hostBackAt = nil, nil
    ROY.clock = { src = nil, samples = {}, n = 0, logAt = -1e9, devMax = 0 }
    if TEAMS then TEAMS.reset() end
    MOB.clear("新的一局")
    return true
end

return HIDE, pidName, scoreWire, standingsExit, transferTick, transferBusy, ensureRound
end
