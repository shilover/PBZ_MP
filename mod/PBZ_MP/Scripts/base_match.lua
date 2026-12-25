-- base_match.lua —— 从 main.lua 原样搬出来的一段：M4 对局流程 + §291 共用规则生命周期 + §210 规则指纹（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ROOT, NET_DIR, REC_DIR, ST, NET, MATCH, abilitiesOf, out = P__.ROOT, P__.NET_DIR, P__.REC_DIR, P__.ST, P__.NET, P__.MATCH, P__.abilitiesOf, P__.out
local G, pathOf, valid, try, rawProp, short, sameObj, fnameStr = P__.G, P__.pathOf, P__.valid, P__.try, P__.rawProp, P__.short, P__.sameObj, P__.fnameStr
local getP1PC, getP1, puppet, now, attrOf, hpOf, factionComp, factionName = P__.getP1PC, P__.getP1, P__.puppet, P__.now, P__.attrOf, P__.hpOf, P__.factionComp, P__.factionName
local montageByName, playOn, setYaw, mapName, montages, setLockTarget, FN, fileReadKV = P__.montageByName, P__.playOn, P__.setYaw, P__.mapName, P__.montages, P__.setLockTarget, P__.FN, P__.fileReadKV
local firstExisting, REL, CD_SEC, FIGHT_SHOW = P__.firstExisting, P__.REL, P__.CD_SEC, P__.FIGHT_SHOW
local SPAWN_D, DEAD_HP, TEXT_Z, LOST_SEC = 500.0, 1.0, 230.0, FMATCH.TIMES.LOST
-- v0.10.2 用户反馈：文字"打印在游戏场景里而不是 UI 上"。改成每帧摆到镜头正前方 HUD_D、往上 HUD_UP，朝向镜头
local HUD_D, HUD_UP, HUD_SIZE = 200.0, 38.0, 12.0     -- v0.14.2：16 → 12，长句在 1600 宽窗口里会贴边 / 出屏
local ARENA_FILE = REC_DIR .. "/arena.txt"
local DEATH_ANIMS = { "AM_Hun_Dead_F", "AM_Hun_Dead_B" }
-- v0.23.1 慈母护符（AC_BreakRegen：破防时回复最大生命 10%，精炼 20%）。2026-11-04 22:42:56 / 22:43:24 实测：致命一刀同时
-- 打破架势，锁血把血量钳在 0.01，同一帧护符又补回 20%，每帧轮询只看到 617.1（= 0.01 + 3085.5 × 20%），永远到不了 DEAD_HP。
-- 所以：戴着它的话，血量刚变成"下限 + 回血量"也算倒下（不是致命的一刀落不到下限上，回完血不会正好是这个数）
local BREAK_REGEN = { GA_Accessory_BreakRegen_Lv1_C = 0.10, GA_Accessory_BreakRegen_Lv2_C = 0.20 }
local function breakRegenFrac(p1, tn)
    local c = MATCH.brCache
    if not c or c.key ~= pathOf(p1) or tn - c.at > 10.0 then
        c = { key = pathOf(p1), at = tn, frac = nil }
        for _, a in ipairs(abilitiesOf(p1) or {}) do
            if BREAK_REGEN[a.name] then c.frac = math.max(c.frac or 0, BREAK_REGEN[a.name]) end
        end
        if c.frac and not (MATCH.brCache and MATCH.brCache.frac) then
            out("戴着慈母护符（破防回复 %.0f%% 最大生命）：致命一刀同时破防也算倒下", c.frac * 100)
        end
        MATCH.brCache = c
    end
    return c.frac
end
local function savedByBreakRegen(p1, hp, tn)
    local frac = breakRegenFrac(p1, tn)
    local max = attrOf(p1, "Health_Max")
    if not (frac and max and max > 0) then return false end
    local floor = attrOf(p1, "Health_Min") or 0
    if math.abs(hp - (floor + frac * max)) >= 0.5 then return false end
    -- 2026-12-24 00:28:57 登楼误判：喝药回血每次 +22，正好停在 338.2（护符那个数是 337.8），没挨打也判了倒下。
    -- 护符只在破防那一下补血，那时杀气必定见底（历史日志 388 次破防，95% ≤ 32）；杀气还多 = 不是破防，只是血量碰巧相等
    local chi, chiMax = attrOf(p1, "Shachi"), attrOf(p1, "Shachi_Max")
    return not chi or chi <= math.max(40.0, 0.2 * (chiMax or 0))
end

-- v0.23.0：动画实例 / 站起 / 补满 / 背包 / 自己锁血搬到 pbz_game.lua（游戏适配层）
local animOf, standUp, refill, backpack, lockSelf, unlockSelf = G.animOf, G.standUp, G.refill, G.backpack, G.lockSelf, G.unlockSelf

local function deathAnim()
    if MATCH.deathName == nil then
        MATCH.deathName = firstExisting(DEATH_ANIMS) or false
        if not MATCH.deathName then
            montageByName("")
            for n in pairs(montages() or {}) do
                if n:find("Hun") and n:find("Dead") then MATCH.deathName = n; break end
            end
        end
        out("倒地动作: %s", tostring(MATCH.deathName))
    end
    return MATCH.deathName or nil
end

-- 播倒地动作，快播完时暂停在最后一帧（holdStep），下一回合 standUp 再停掉
local function fallDown(actor, who)
    local name = deathAnim()
    local dur = (name and valid(actor)) and playOn(actor, montageByName(name)) or nil
    if dur and sameObj(actor, ST.secondPawn) then ST.pupOwnName, ST.pupOwnFrames = name, 300 end
    out("  %s倒地 %s（%s）", who, tostring(name), dur and string.format("%.2f 秒", dur) or "播放失败")
    if dur then MATCH.hold[#MATCH.hold + 1] = { actor = actor, at = now() + math.max(0.1, dur - 0.15) } end
end

local function holdStep(tn)
    local keep = {}
    for _, h in ipairs(MATCH.hold) do
        if tn >= h.at then
            local an = animOf(h.actor)
            local ok, mt = pcall(function() return an:GetCurrentActiveMontage() end)
            if ok and valid(mt) then pcall(function() an:Montage_Pause(mt) end) end
        else
            keep[#keep + 1] = h
        end
    end
    MATCH.hold = keep
end

-- v0.10.10 实测：ClearMedicineUseTime 之后药不仅没回，剩下的也用不了了（开新局数字看着回了，但仍不能用）。
-- 这个函数不是"补满"，已停用。v0.10.11 起 refillPotions 什么都不调
local POTION_REFILL_ENABLED = false

local function refillPotions(why)
    if not POTION_REFILL_ENABLED then
        if why == "F2 手动" then out("补药瓶已停用（ClearMedicineUseTime 会让药用不了）") end
        return
    end
    local bp = backpack()
    if not bp then out("!! 补药瓶：找不到背包子系统 PBZBackPackSubsystem"); return end
    local done = {}
    for _, k in ipairs({ "TopMedicineID", "BottomMedicineID" }) do
        local id = fnameStr(rawProp(bp, k))
        if id and id ~= "" and id ~= "None" then
            local ok, err = pcall(function() bp:ClearMedicineUseTime(FName(id)) end)
            done[#done + 1] = string.format("%s=%s", id, ok and "已清" or ("失败 " .. tostring(err)))
        end
    end
    out("补药瓶（%s）：ClearMedicineUseTime %s", why, #done > 0 and table.concat(done, "，") or "没有装备药")
end

-- ---- v0.26.2 安全放置（§79）。用户 2026-11-05："4 做个保护"——11:50 回合归位把人放进了墙里（K2_SetActorLocation 不查碰撞）。
-- 回合归位（只对 AI）、连上时放到主机身边、切图后掉出地图拉回、退出观战都走这里：
--   1) G.teleportTo（引擎的传送：落点卡进几何体就在附近找空位，找不到返回 false）
--   2) 放不下就沿"起点 → 落点"往起点缩：2/3、1/3 处再试。起点是对方站着的地方（主机身上 / 开局时主机站的点），能站
--   3) 都放不下就留在原地，只记日志，不硬塞
--   4) 放下后 SAFE_GUARD 秒内掉出地图 → 放回去（见 SAFE.step）
-- §168 线上反馈"传送太容易掉虚空"，加强：
--   a) 落点先探地（HOV.floor 往下 SAFE.DEPTH）：近处（传送距离 ≤ HOV.FAR，地形肯定加载了）下面没地的点直接不用；
--      有地的点优先；都没地就留在原地（以前照放 → 悬崖边 / 主机脚下在你这边是空的就掉下去）
--   b) 远处（地形可能还没加载，探不出来）照放，但由这里统一悬空等地（HOV.hold，带 back = 传送前站稳的地方、alts = 其余候选点）
--   c) 防掉落 3 → 10 秒；除了掉了 SAFE_FALL，还看"在往下掉、掉了 SAFE.VOID 以上、下面 SAFE.VOID_DEPTH 都没地"= 虚空，早点拉回
--   d) 拉回时：起点下面有地 → 起点；否则传送前站稳的地方（GROUND）；都没有才按以前放回起点。拉回后悬空等地站住
local SAFE_FALL, SAFE_GUARD = 1500.0, 10.0
local SAFE = { guard = nil, VOID = 400.0, DEPTH = 800.0, VOID_DEPTH = 3000.0 }

local function safePlace(actor, target, anchor, yaw, why, alts)
    if not valid(actor) then return nil end
    local was = try("safe from", function() return actor:K2_GetActorLocation() end)
    local from = anchor or was
    local back = GROUND.get(mapName(actor))
    local cands = { target }
    for _, a in ipairs(alts or {}) do cands[#cands + 1] = a end
    if anchor then
        for _, f in ipairs({ 2 / 3, 1 / 3 }) do
            cands[#cands + 1] = { X = anchor.X + (target.X - anchor.X) * f, Y = anchor.Y + (target.Y - anchor.Y) * f,
                                  Z = anchor.Z + (target.Z - anchor.Z) * f }
        end
    end
    local far = was ~= nil and math.sqrt((target.X - was.X) ^ 2 + (target.Y - was.Y) ^ 2) > HOV.FAR
    -- 试的顺序：下面有地的 → 不知道的 → （只有远处）探出来没地的
    local order, fls, noFloor = {}, {}, 0
    for i, c in ipairs(cands) do fls[i] = HOV.floor(actor, c, SAFE.DEPTH) end
    for _, want in ipairs({ true, "nil", false }) do
        for i = 1, #cands do
            local f = fls[i]
            if (want == "nil" and f == nil) or (want ~= "nil" and f == want) then
                if f == false and not far then noFloor = noFloor + 1 else order[#order + 1] = i end
            end
        end
    end
    for _, i in ipairs(order) do
        local c = cands[i]
        local ok, how = G.teleportTo(actor, c, yaw)
        if ok then
            local cm = rawProp(actor, "CharacterMovement")
            if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
            if from then SAFE.guard = { actor = actor, from = from, back = back, z = c.Z, till = now() + SAFE_GUARD, why = why } end
            if i > 1 then out("%s：原落点放不下（会卡进地形 / 下面没地），改放到第 %d 个候选点 (%.0f, %.0f, %.0f)", why, i, c.X, c.Y, c.Z) end
            if how then out("%s：%s", why, how) end
            if far then     -- §99 / §168 跳得远：落点的地形可能还没加载，先悬空等地；等不到放回传送前站稳的地方
                local rest = {}
                for j, o in ipairs(cands) do if j ~= i then rest[#rest + 1] = o end end
                HOV.hold(actor, { X = c.X, Y = c.Y, Z = c.Z }, why, now(), { back = back, alts = rest })
            end
            return c
        end
    end
    if noFloor > 0 then
        out("!! %s：%d 个落点下面没地（悬崖 / 虚空，存档进度不同时主机脚下在你这边可能是空的），%d 个放不下，留在原地",
            why, noFloor, #cands - noFloor)
    else
        out("!! %s：%d 个落点都放不下（会卡进地形），留在原地", why, #cands)
    end
    return nil
end

-- lobbyStep 每次调：放下后掉出地图 → 放回起点 / 传送前站稳的地方
function SAFE.step()
    local g = SAFE.guard
    if not g then return end
    if BASEHOOK.otherScene() then SAFE.guard = nil; return end      -- §141 观战（别的玩法占着对局）时角色藏着、冻着，不挪它
    if now() > g.till or not valid(g.actor) then SAFE.guard = nil; return end
    if HOV.has(g.actor) then return end     -- 悬空等地中，HOV 管
    local loc = try("safe guard", function() return g.actor:K2_GetActorLocation() end)
    if not loc then return end
    local drop = g.z - loc.Z
    local void = drop > SAFE_FALL
    if not void and drop > SAFE.VOID then
        local st = G.airOf(g.actor)
        void = st ~= nil and st.falling and HOV.floor(g.actor, loc, SAFE.VOID_DEPTH) == false
    end
    if not void then return end
    SAFE.guard = nil
    local to, what = g.from, "起点"
    if g.back and HOV.floor(g.actor, g.from, SAFE.DEPTH) ~= true then to, what = g.back, "传送前站的地方" end
    pcall(function() g.actor:K2_SetActorLocation(to, false, {}, true) end)
    local cm = rawProp(g.actor, "CharacterMovement")
    if valid(cm) then pcall(function() cm.Velocity = { X = 0.0, Y = 0.0, Z = 0.0 } end) end
    out("!! %s 之后掉出地图（往下掉了 %.0f，落点外面是虚空？），放回%s (%.0f, %.0f, %.0f)", g.why, drop, what, to.X, to.Y, to.Z)
    HOV.hold(g.actor, to, g.why .. "（掉下去放回）", now(), { back = (to ~= g.back) and g.back or nil })
end

local function setArena(x, y, z, yaw)
    MATCH.arena = { x = x, y = y, z = z, yaw = yaw }
    local r = math.rad(yaw)
    -- 中心在主机按 F4 时所站位置的正前方 SPAWN_D：主机出生点 = 原地，客机在中心另一侧 SPAWN_D
    MATCH.center = { X = x + math.cos(r) * SPAWN_D, Y = y + math.sin(r) * SPAWN_D, Z = z }
end

local function spawnPoint()
    local sp = MATCH.sp      -- §238 检查过的开战点
    if sp then
        local p = MATCH.role == "host" and sp.host or sp.cli
        return { X = p.X, Y = p.Y, Z = p.Z }, MATCH.role == "host" and sp.yaw or sp.yaw + 180.0
    end
    local c, r = MATCH.center, math.rad(MATCH.arena.yaw)
    local s = MATCH.role == "host" and -1 or 1
    local yaw = MATCH.role == "host" and MATCH.arena.yaw or MATCH.arena.yaw + 180.0
    return { X = c.X + math.cos(r) * SPAWN_D * s, Y = c.Y + math.sin(r) * SPAWN_D * s, Z = c.Z + 20.0 }, yaw
end

-- ---- v0.15.0 中英文切换（用户 2026-11-04："exe 加中英文切换，游戏里新增的文字也一起切"）。（→ fornet_core.lua，F3）
-- LANG / langPoll / T 在 fornet_core.lua；中文字体路径在上面装模块时给（LANG.umg 由 UMG 那段设）
local LANG, langPoll, T = FN.LANG, FN.langPoll, FN.T

-- ---- 屏幕文字：在场地中心上方生成一个 TextRenderActor，每帧转向镜头。
-- 引擎默认字体没有中文字形；中文走 LANG.font（见上）
local function textActor(p1)
    if valid(MATCH.text) then return MATCH.text end
    if MATCH.textFailed then return nil end
    MATCH.textFailed = true            -- 只试一次，失败就只写日志
    local cls = StaticFindObject("/Script/Engine.TextRenderActor")
    local world = try("text world", function() return p1:GetWorld() end)
    out("  [步骤] 生成文字 TextRenderActor（类 %s，世界 %s）", tostring(valid(cls)), tostring(valid(world)))
    local a = (valid(cls) and valid(world)) and try("spawn text", function()
        return world:SpawnActor(cls, { X = 0.0, Y = 0.0, Z = 0.0 }, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 })
    end) or nil
    local comp = valid(a) and rawProp(a, "TextRender") or nil
    if not valid(comp) then out("!! 生成屏幕文字失败，比分只写日志"); return nil end
    pcall(function() comp:SetWorldSize(HUD_SIZE) end)
    pcall(function() comp:SetHorizontalAlignment(1) end)     -- EHTA_Center
    pcall(function() comp:SetVerticalAlignment(1) end)       -- EVRTA_TextCenter
    pcall(function() comp:SetTextRenderColor({ R = 255, G = 215, B = 90, A = 255 }) end)
    MATCH.text, MATCH.textComp, MATCH.textFailed, MATCH.shown = a, comp, false, false
    out("  文字已生成：%s", short(pathOf(a)))
    return a
end

local function setText(s)
    local comp = MATCH.textComp
    if s == MATCH.shown or not valid(comp) then return end
    MATCH.shown = s
    pcall(function() MATCH.text:SetActorHiddenInGame(s == nil) end)
    if not s then return end
    -- v0.10.0 / v0.10.2 两次"倒计时第一行字一出来就崩"的真正原因：这个 UE4SS 里 FText 的类型是 userdata（可调用），
    -- 不是 function，旧写法于是把 Lua 字符串直接传给了 FText 参数 → UE4SS 崩。F2 测试里先 FText(...) 再传就没事（5/5）
    local okF, ft = pcall(function() return FText(s) end)
    if not okF then
        if not MATCH.textErr then MATCH.textErr = true; out("!! 构造 FText 失败：%s，不显示文字", tostring(ft)) end
        return
    end
    local ok, err = pcall(function() comp:K2_SetText(ft) end)
    if not ok and not MATCH.textErr then MATCH.textErr = true; out("!! 设置文字失败：%s", tostring(err)) end
end

-- v0.14.1 HUD（用户 2026-11-04："分两行，NOT READY 红字、READY 绿字"，"其他部分的文字也做一下"）。
-- F3b-6（docs/FORNET_SPLIT.md）：屏幕文字底座（颜色 / UMG / 3D TextRender 退路 / hudLog）搬到 fornet_hud.lua；这里只装模块、取别名，行为一字不差
local HD = (function()
    local ok, mk = pcall(require, "fornet_hud")
    if ok and FORNET and FORNET.adopt then mk = FORNET.adopt("fornet_hud", mk) end     -- F6：实例登记到宿主（FORNET.mods）
    if not ok then ok, mk = pcall(dofile, ROOT .. "/Scripts/fornet_hud.lua") end
    if not (ok and type(mk) == "function") then error("fornet_hud.lua 加载失败：" .. tostring(mk)) end
    -- 11-26：fornet_hud 只拿 gstat 问 IsGamePaused（游戏菜单开着就藏屏幕文字 / 准备对局中取消暂停）→ 换成"游戏菜单真开着"，UUU 相机 mod 的暂停不算
    local menuStat = { IsGamePaused = function() return G.menuOpen() == true end }
    local hd = mk({ out = out, valid = valid, try = try, rawProp = rawProp, getP1PC = getP1PC, gstat = function() return menuStat end, LANG = LANG, HUD_SIZE = HUD_SIZE,
                    MATCH = MATCH, setText = setText, ST = ST })
    -- 12-24 用户（截图）："快占一半屏幕了，最多只能占 1/5"：靠右的行（side / corner）超宽就换行——先在 " · " 和连续空格处断，再在逗号 / 括号 / 空格处断，
    -- 只超一点点的、或者断不开的缩小字号。所有玩法都走这里
    local okF, mkF = pcall(require, "base_hudfold")
    if not okF then okF, mkF = pcall(dofile, ROOT .. "/Scripts/base_hudfold.lua") end
    if okF and type(mkF) == "function" then
        local fold, show = mkF(hd.HUD_PX), hd.showHud
        MATCH.hudFold = fold
        hd.showHud = function(rows) return show(rows and fold(rows)) end
    else out("!! 右侧文字换行没装上：%s", tostring(mkF)) end
    return hd
  end)()     -- 缩进：这段在 M4 闭包里，test_forget_world 用第 0 列的 end)() 找闭包结尾
local COL_LABEL, COL_WHITE, COL_GRAY, COL_GREEN, COL_RED, COL_ORANGE = HD.COL_LABEL, HD.COL_WHITE, HD.COL_GRAY, HD.COL_GREEN, HD.COL_RED, HD.COL_ORANGE
FMATCH.COL.RED = COL_RED     -- F4a：RFP.rows（双方规则不一致的横幅）用
local HUD, HUD_PX, HUD_ROWS, HUD_Y = HD.HUD, HD.HUD_PX, HD.HUD_ROWS, HD.HUD_Y
local hudLog, setHud, showHud, umgColor, umgRoot, umgSet = HD.hudLog, HD.setHud, HD.showHud, HD.umgColor, HD.umgRoot, HD.umgSet

-- v0.10.3 用户反馈"文字非常晃"：主循环 33ms 才摆一次，镜头每帧都在动，文字总慢半拍。
-- 改成摆好一次后挂到 PlayerCameraManager 上（KeepWorld），由引擎每帧带着走。
-- 挂之前先确认 PlayerCameraManager 自己的位置就是镜头位置；不是的话退回"每帧摆一次"（startFeedLoop 里调 M4.place）
local function hudPose()
    local cm, cam, cr
    pcall(function()
        cm = getP1PC().PlayerCameraManager
        cam, cr = cm:GetCameraLocation(), cm:GetCameraRotation()
    end)
    if not (cam and cr) then return nil end
    local yw, pt = math.rad(cr.Yaw), math.rad(cr.Pitch)
    local fx, fy, fz = math.cos(pt) * math.cos(yw), math.cos(pt) * math.sin(yw), math.sin(pt)
    -- 文字正面朝 +X（v0.10.1 的 F2 测试：转向镜头后能正常读），所以朝向 = 镜头方向反过来
    return cm, cam, { X = cam.X + fx * HUD_D, Y = cam.Y + fy * HUD_D, Z = cam.Z + fz * HUD_D + HUD_UP },
        { Pitch = -cr.Pitch, Yaw = cr.Yaw + 180.0, Roll = 0.0 }
end

local function placeText()
    local a = MATCH.text
    if not (valid(a) and MATCH.shown) then return end
    if MATCH.hudMode == "attached" and valid(MATCH.hudParent) then return end
    local cm, cam, pos, rot = hudPose()
    if not pos then return end
    pcall(function() a:K2_SetActorLocationAndRotation(pos, rot, false, {}, true) end)
    if MATCH.hudMode ~= nil and not (MATCH.hudMode == "attached" and not valid(MATCH.hudParent)) then return end
    -- 第一次（或挂的镜头管理器没了）：试着挂上去
    local okL, cml = pcall(function() return cm:K2_GetActorLocation() end)
    local d = (okL and cml) and math.sqrt((cml.X - cam.X) ^ 2 + (cml.Y - cam.Y) ^ 2 + (cml.Z - cam.Z) ^ 2) or -1
    if d < 0 or d > 50.0 then
        MATCH.hudMode = "frame"
        out("文字跟镜头：镜头管理器位置离镜头 %.0f，不能挂，改为每帧摆位", d)
        return
    end
    out("  [步骤] 文字 K2_AttachToActor(PlayerCameraManager, None, KeepWorld×3, false)")
    local ok, r = pcall(function() return a:K2_AttachToActor(cm, FName("None"), 1, 1, 1, false) end)
    if ok and r ~= false then
        MATCH.hudMode, MATCH.hudParent = "attached", cm
        out("文字已挂到镜头上（镜头管理器离镜头 %.0f），返回 %s", d, tostring(r))
    else
        MATCH.hudMode = "frame"
        out("文字挂到镜头失败（%s），改为每帧摆位", ok and tostring(r) or tostring(r))
    end
end

-- 每帧调用（startFeedLoop）：只在挂不上镜头时才摆位
local function placeTextFrame()
    if MATCH.hudMode == "frame" and MATCH.shown then
        local _, _, pos, rot = hudPose()
        if pos then pcall(function() MATCH.text:K2_SetActorLocationAndRotation(pos, rot, false, {}, true) end) end
    end
end

-- 2) 替身阵营跟着对局走（用户 2026-11-03 23:5x）：对局外和玩家同阵营（友方，不会互砍），
--    倒计时开始到对局结束是敌对。替身由 CreatePlayer 造出来时本来就是 Faction.Player
local FRIEND, FOE = "Faction.Player", "Faction.Enemy"

-- §194.2 替身的阵营组件：按替身路径记一个（换了替身重找）。11-10 双开复测：分身放完以后 替身·召唤物 一直 ~24 ms/秒，
-- 是召唤物跟随每 6 次驱动读一次替身阵营 factionName(pup)，替身没有 FactionComponent 属性就退回 FindAllOf("FactionComponent")
-- 全图扫（syncFaction 每 15 次驱动也这样读一次）
PUPFC = { key = nil, fc = nil }
function PUPFC.of(pup)
    local k = pathOf(pup)
    if PUPFC.key ~= k or not valid(PUPFC.fc) then PUPFC.key, PUPFC.fc = k, factionComp(pup) end
    return PUPFC.fc
end

local function syncFaction(force)
    local pup = puppet()
    if not valid(pup) or MATCH.zmHold then return end
    if not force and ST.ticks % 15 ~= 0 then return end
    -- §173 倒计时无敌没挂上（RT.shield == false）：倒计时里替身当友方，不互砍
    local want = (MATCH.role and MATCH.state ~= "idle" and not (MATCH.state == "cd" and RT.shield == false)) and FOE or FRIEND
    local pfc = PUPFC.of(pup)          -- §194.2 替身的阵营组件记着用（替身身上没有 FactionComponent 属性时 factionComp 每次全图扫）
    local cur = factionName(pup, pfc)
    if cur == want or (MATCH.facRetryAt and now() < MATCH.facRetryAt) then return end
    local fc = pfc
    local ok = valid(fc) and pcall(function() fc:SetFaction({ TagName = FName(want) }) end)
    local rel = "?"
    pcall(function() rel = tostring(factionComp(getP1()):GetFactionRelation(pup)) end)
    out("替身阵营 %s -> %s（%s）；玩家1→替身 关系=%s（%s）", cur, want, ok and "成功" or "失败", rel,
        want == FOE and "对局中：敌对，2=敌对" or "对局外：友方")
    MATCH.facRetryAt = (not ok) and now() + 5.0 or nil
end

-- 3) §94 替身的召唤物阵营跟着替身（v0.27.14）。绝影分身 GA_Hun_Double_JueYing_Clone_C 这类召唤物生成时是玩家阵营，
--    替身对局中是敌对 → 本机看到的是对方的分身回头砍替身（2026-11-05 19:13 日志：替身放分身后自己一直掉杀气），
--    对方那边看到的是砍你。替身放名字带 Clone / Summon 的招后 WINDOW 秒内、对局中每 BG_EVERY 次驱动（影之武装的召唤被动不走出招事件）
--    扫一遍带阵营组件的角色：主人（Owner / Instigator）是替身或替身控制器的，阵营改成和替身一样
-- 全局（不是 local）：主代码块的 local 已满 200 个
SUMMON = { WINDOW = 5.0, EVERY = 6, BG_EVERY = 150, LOG_MAX = 8, kind = {}, nKind = 0, mine = {}, fc = {}, fail = {}, GIVE_UP = 3, oldLogged = {},
           st = {}, arm = {}, REVERT_MAX = 4, AFTER_FOUND = 0.5, found = nil, EDGE = { "JianKeZhaoJiLing", "CaoOuSiXian", "KuYeSiZhuChuan", "XuKongHuaShan" } }
SUMMON.BACKOFF = { first = 1, mul = 2 }     -- 12-08 §523 召唤物阵营设不上：1、2、4… 秒后再设（G.backoff，记在 SUMMON.fail[路径] 的 n / at）
-- §242 哪些招之后要去找替身的召唤物：名字带 Clone / Summon 的（§94），以及 4 件召唤类影之武装的召唤招
-- （GA_JianKeZhaoJiLing_Normal_01 / GA_CaoOuSiXian_Normal_01 / GA_KuYeSiZhuChuan_Normal_01 / GA_XuKongHuaShan_Skill / Reborn；
--  这 4 件的名字里没有 Summon，以前 ST.summonArmAt 不置位 → 召出来的东西永远认不出、阵营不改，打不到人）
-- net/summon_fix_off.txt 存在 = 只保留 §94 原来的（名字带 Clone / Summon、只认 BP_Monster_Hun_Summon_*）
SUMMON.FIX_OFF = (NET_DIR or "net") .. "/summon_fix_off.txt"
function SUMMON.fixOff()
    local f = io.open(SUMMON.FIX_OFF, "r")
    if f then f:close(); return true end
    return false
end
function SUMMON.armName(name)
    if not name or name:find("Passive", 1, true) then return false end
    if name:find("Clone", 1, true) or name:find("Summon", 1, true) then return true end
    if SUMMON.fixOff() then return false end
    for _, fam in ipairs(SUMMON.EDGE) do
        if name:find(fam, 1, true) then return true end
    end
    return false
end

-- §194 线上"绝影分身有几率大卡顿"（宇 11-09 日志）：分身认出来以后每 EVERY 次驱动（~15 次/秒）对一遍阵营，
-- 分身身上没有 FactionComponent 属性，factionName / factionComp 每次都退回 FindAllOf("FactionComponent") 全图扫；
-- 改阵营又一直失败（4584 行"阵营 -> Faction.Enemy（失败）：跟着替身"，一个分身 ~300 次），3–4 个分身同时在时
-- 光这一项 44 ms/秒、怪多的图更重。现在：阵营组件用扫描时拿到的那个（SUMMON.fc）；失败后隔 1 / 2 / 4 秒再试，
-- 连败 GIVE_UP 次就不再管这个召唤物；成功的照记日志，失败只记第一次和放弃那次
function SUMMON.set(a, want, why, tn)
    local p = pathOf(a)
    local f = SUMMON.fail[p]
    if f and (f.n >= SUMMON.GIVE_UP or (tn and tn < f.at)) then return false end
    local fc = SUMMON.fc[p]
    if not valid(fc) then fc = factionComp(a); SUMMON.fc[p] = fc end
    local ok, err = false, "没有阵营组件"
    if valid(fc) then ok, err = pcall(function() fc:SetFaction({ TagName = FName(want) }) end) end
    if ok then
        SUMMON.fail[p] = nil
        -- §194.1 设完马上读回：读回不是要的（游戏不认这次写 / 我们读的不是同一个东西）→ 记一次、不再设，免得每次核对都"要改"
        local rb = factionName(a, fc)
        local s = SUMMON.st[p] or { reverts = 0 }
        SUMMON.st[p] = s
        if rb ~= want then
            s.stuck, s.want = true, want
            SUMMON.mine[p], SUMMON.fc[p] = nil, nil       -- §194.2 不再跟（读回 None 多半是分身正在消失）：跟随循环里也不再碰它
            out("替身的召唤物 %s 阵营设成 %s 调用成功，但马上读回是 %s：读写对不上，不再反复设（%s）", short(a), want, tostring(rb), why)
            return false
        end
        s.want, s.setAt = want, tn
        -- §245 每次设成功都把锁定目标重指你（AI 会自己转身 / 回主人身边）：以前只记日志那一次设，
        -- 之后召唤物再锁回替身就不管了 → 用户看到"都围着替身、不打本机玩家"。
        if want == FOE then setLockTarget(a, PEER.tgt()) end
        if s.logged ~= want then        -- 每个召唤物每种阵营只记一次成功（对局开始 / 结束翻转时各记一次）
            s.logged = want
            out("替身的召唤物 %s 阵营 -> %s（成功，读回 %s）：%s", short(a), want, tostring(rb), why)
        end
        return true
    end
    f = f or { n = 0 }
    -- 失败后等 1、2、4… 秒再设（12-08 §523 适配层通用的退避 G.backoff：first = 1，第 n 次等 2^(n−1)；假 G 没有时照旧）
    if G.backoff then G.backoff(f, tn or 0, SUMMON.BACKOFF) else f.n, f.at = f.n + 1, (tn or 0) + 2 ^ f.n end
    SUMMON.fail[p] = f
    if f.n == 1 then out("替身的召唤物 %s 阵营 -> %s（失败 %s）：%s", short(a), want, tostring(err), why)
    elseif f.n == SUMMON.GIVE_UP then out("替身的召唤物 %s 阵营连续 %d 次改不了，不再管它", short(a), f.n) end
    return false
end

-- §118 绝影分身 BP_Monster_Hun_Summon_Double_C 的 Owner 是它自己的 AI 控制器、Instigator 是它自己（2026-11-05 21:54–22:18
-- 日志 8 次"主人不是替身，不改"），按主人认不出。替身刚放召唤后新出现的算替身的；
-- §242 剑客召集令 / 草偶丝线 / 枯叶丝竹串 / 虚空化山 召出来的 NPC / 场地物也是主人认不出（不是 BP_Monster_Hun_Summon_ 开头），
-- 以前这条直接 return nil → 阵营一直是玩家方，不打人（实测 4 件召唤后 5 秒 0 伤害）。现在召唤窗口里新出现的阵营角色都算，
-- 只有"我自己这几秒也放过召唤"时才按离谁近分；主人明确是我 / 替身的仍然按主人（上面先判过，进不来）。
-- §450 这几样永远不是召唤物（11-25 mp_probe(43) 观战：把观众自己的角色、另一位选手的替身、关卡里摆的柴堆 BP_Firewood_003_C 都认成了
-- "替身刚放召唤后新出现"、改了阵营，还一直跟着替身改）：玩家角色类（自己 / 所有替身都是 BP_Renewal_Hun_C）、
-- 关卡里摆好的东西（世界分区的 Actor 名带 _UAID_，运行时生成的召唤物没有）、本机自己的角色
function SUMMON.never(e)
    if e.cls == "BP_Renewal_Hun_C" then return "玩家角色类" end
    if e.path and e.path:find("_UAID_", 1, true) then return "关卡里摆的" end
    local okM, me = pcall(getP1)
    if okM and valid(me) and e.path == pathOf(me) then return "本机角色" end
    return nil
end

-- §451 11-25 mp_probe(45)/(46) 两边都用绝影：本机自己几秒前放的分身被认成"替身的"、改成敌方、锁定我
-- （一个分身不动 / 两个分身都打一个人）。原因：替身一放召唤，第一遍扫描只当基准、不记已有的，
-- 下一遍我那个还活着的分身就成了"第一次见"→ 类名直接认（我放的超过 5 秒）或"离替身更近"（对打时常常更近）。
-- 冷却中空放的分身招也会照发过来，同样开扫描把我的分身认走。
-- 修：召唤物存在的时间比替身这招放出到现在还长（+ AGE_SLACK）= 替身放之前就在了，不是这次召出来的。
-- 读不到存在时间就照旧判。慢动作时游戏时间走得慢，读到的偏短 → 只会退回照旧判，不会把真召唤物挡掉。
SUMMON.AGE_SLACK = 0.5
function SUMMON.ageOf(actor)
    local ok, v = pcall(function() return actor:GetGameTimeSinceCreation() end)
    if ok and type(v) == "number" then return v end
    return nil
end

function SUMMON.byClass(e, pup, p1, tn)
    if not (ST.summonArmAt and tn - ST.summonArmAt < SUMMON.WINDOW) then return nil end
    if SUMMON.never and SUMMON.never(e) then return nil end
    local age = e.actor and SUMMON.ageOf and SUMMON.ageOf(e.actor)
    if age and age > tn - ST.summonArmAt + (SUMMON.AGE_SLACK or 0.5) then
        SUMMON.oldLogged = SUMMON.oldLogged or {}
        if not SUMMON.oldLogged[e.path] then
            SUMMON.oldLogged[e.path] = true
            out("  §451 %s 已经存在 %.1f 秒，替身这招才放出 %.1f 秒：放之前就在（多半是我自己的），不算替身的",
                short(e.actor), age, tn - ST.summonArmAt)
        end
        return nil
    end
    if SUMMON.fixOff() then
        if not (e.cls and e.cls:find("^BP_Monster_Hun_Summon_")) then return nil end
        if not (ST.p1SummonAt and tn - ST.p1SummonAt < SUMMON.WINDOW) then return "类名，替身刚放召唤" end
    end
    local p1Path = valid(p1) and pathOf(p1) or nil
    if p1Path and (e.owner == p1Path or e.inst == p1Path) then return nil end
    local a = try("summon loc", function() return e.actor:K2_GetActorLocation() end)
    local b = try("pup loc", function() return pup:K2_GetActorLocation() end)
    local c = valid(p1) and try("p1 loc", function() return p1:K2_GetActorLocation() end)
    if not (a and b) then return nil end
    if ST.p1SummonAt and tn - ST.p1SummonAt < SUMMON.WINDOW and c then
        local function d2(u, v) return (u.X - v.X) ^ 2 + (u.Y - v.Y) ^ 2 end
        if d2(a, b) < d2(a, c) then return "两边都放了召唤、离替身更近" end
        return nil
    end
    if e.cls and e.cls:find("^BP_Monster_Hun_Summon_") then return "类名，替身刚放召唤" end
    return "替身刚放召唤后新出现"
end

function SUMMON.step(p1, pup, tn)
    if not valid(pup) then return end
    local want
    for p, a in pairs(SUMMON.mine) do         -- 已认出的：对局开始 / 结束时替身阵营会变，跟着改
        if not valid(a) then SUMMON.mine[p], SUMMON.fc[p], SUMMON.fail[p], SUMMON.st[p] = nil, nil, nil, nil
            if rawget(SUMMON, "arm") then SUMMON.arm[p] = nil end      -- §469
        elseif ST.ticks % SUMMON.EVERY == 0 and not (SUMMON.fail[p] and SUMMON.fail[p].n >= SUMMON.GIVE_UP) then
            local s = SUMMON.st[p]
            want = want or factionName(pup, PUPFC.of(pup))
            -- §245 每轮核对都重指锁定目标（阵营没变也指）：召唤物的 AI 会自己转身 / 回主人身边，
            -- 只改一次阵营不够，用户看到的是"围着替身、不打本机玩家"。
            if want == FOE then setLockTarget(a, PEER.tgt()) end
            if s and s.want and s.want ~= want then s.stuck, s.gaveUp, s.next, s.reverts, s.setAt = nil, nil, nil, 0, nil end   -- 对局开始 / 结束翻了：重新来
            if not (s and (s.stuck or s.gaveUp or (s.next and tn < s.next))) then
                local cur = factionName(a, SUMMON.fc[p])
                if cur ~= want then
                    -- §194.1 11-10 双开：设成功后下一次核对又不是 Enemy，同一个分身每秒设 4–5 次（264 行），替身·召唤物 26–44 ms/秒。
                    -- 设成功过、读回也对，现在又变了 = 被游戏改回：记第一次（改回成什么、隔了几秒），1 / 2 / 4 / 8 秒后再设，REVERT_MAX 次后不管
                    if s and s.want == want and s.setAt then
                        s.reverts = s.reverts + 1
                        if s.reverts == 1 then
                            out("替身的召唤物 %s 阵营被改回 %s（设成 %s 后 %.1f 秒）", short(a), tostring(cur), want, tn - s.setAt)
                        end
                        if s.reverts > SUMMON.REVERT_MAX then
                            s.gaveUp = true
                            SUMMON.mine[p], SUMMON.fc[p] = nil, nil      -- §194.2 不再跟
                            out("替身的召唤物 %s 阵营被改回 %d 次，不再管它（最后是 %s）", short(a), s.reverts - 1, tostring(cur))
                        else
                            s.next = tn + 2 ^ (s.reverts - 1)
                        end
                    end
                    if not (s and s.gaveUp) then SUMMON.set(a, want, "跟着替身", tn) end
                end
            end
        end
    end
    -- §245 召唤窗口结束记一行：认出来几个、几个已经是敌对（下次实测一眼看出阵营 / 锁定有没有生效）。
    -- 放在扫描的节流判断前面：扫描每 BG_EVERY 次才来一遍，窗口结束那一刻不一定正好撞上。
    if ST.summonArmAt and tn - ST.summonArmAt >= SUMMON.WINDOW and SUMMON.sumAt ~= ST.summonArmAt then
        SUMMON.sumAt = ST.summonArmAt
        local n, foes, names = 0, 0, {}
        for p, a in pairs(SUMMON.mine) do
            if valid(a) then
                n = n + 1
                local f = factionName(a, SUMMON.fc[p])
                if f == FOE then foes = foes + 1 end
                if #names < 6 then names[#names + 1] = short(a) .. "=" .. tostring(f) end
            end
        end
        out("§245 召唤窗口结束（%s）：认出来 %d 个召唤物，其中敌对 %d 个%s", tostring(ST.summonName or "?"),
            n, foes, #names > 0 and ("：" .. table.concat(names, " ")) or "")
    end
    local armed = ST.summonArmAt ~= nil and tn - ST.summonArmAt < SUMMON.WINDOW
    -- §194.3 这次放召唤已经认出替身的召唤物了：再多扫 AFTER_FOUND 秒（一招出好几个的接着认），之后这一招不再每 6 次驱动全图扫
    -- （11-10 13:49 实测：放分身后那 5 秒 ·召唤物扫描 19.8 / 12.1 ms/秒，几乎全是找到之后还在扫）。漏掉的晚出现的由对局中后台扫描兜
    local f = SUMMON.found
    if armed and f and f.arm == ST.summonArmAt and tn - f.at > SUMMON.AFTER_FOUND then armed = false end
    if armed then
        if ST.ticks % SUMMON.EVERY ~= 0 then return end
    elseif not (MATCH.role and MATCH.state ~= "idle" and ST.ticks % SUMMON.BG_EVERY == 0) then
        return
    end
    -- 刚放召唤的第一遍只当基准（召唤物要等动作放到那一帧才出来），之后新出现又不是替身的写进日志，认不出主人时好查
    local quiet = SUMMON.armSeen ~= ST.summonArmAt
    SUMMON.armSeen = ST.summonArmAt
    if quiet then SUMMON.logged = 0 end
    if SUMMON.nKind > 3000 then SUMMON.kind, SUMMON.nKind = {}, 0 end
    local pupPath, p1Path = pathOf(pup), pathOf(p1)
    local pcPath = valid(ST.secondPC) and pathOf(ST.secondPC) or nil
    for _, e in ipairs(G.factionActors(SUMMON.kind)) do
        if e.cls and e.path ~= pupPath and e.path ~= p1Path then        -- 第一次见
            local link = (e.owner == pupPath and "Owner=替身") or (e.inst == pupPath and "Instigator=替身")
                or (pcPath and (e.owner == pcPath or e.inst == pcPath) and "主人=替身控制器")
                or (armed and not quiet and SUMMON.byClass(e, pup, p1, tn)) or nil
            -- §245 刚放召唤的第一遍是基准帧，这时新出现的先别记成 other（记了以后再也不看它；
            -- 召唤物经常正好在这一帧生成 → 整个窗口都认不出来）。下一帧再看。
            if link or not (armed and quiet) then
                SUMMON.kind[e.path], SUMMON.nKind = link and "pup" or "other", SUMMON.nKind + 1
            end
            if link then
                if armed and not (SUMMON.found and SUMMON.found.arm == ST.summonArmAt) then SUMMON.found = { arm = ST.summonArmAt, at = tn } end   -- §194.3
                SUMMON.mine[e.path], SUMMON.fc[e.path] = e.actor, e.fc
                -- §469 召唤物同步：这一个是对方哪一招召的（ST.summonArmId = 替身放这招时的"远端#号"）、同类第几个
                if armed and ST.summonArmId and SMSYNC and SMSYNC.noteArm then
                    if rawget(SUMMON, "arm") == nil then SUMMON.arm = {} end     -- 观战 / 对决替身那份 SUMMON 带元表：别读到全局那份
                    SMSYNC.noteArm(SUMMON.arm, e.path, ST.summonArmId, e.cls)
                end
                SUMMON.set(e.actor, factionName(pup, PUPFC.of(pup)), string.format("%s，%s", e.cls, link), tn)
            elseif armed and not quiet and SUMMON.logged < SUMMON.LOG_MAX then
                SUMMON.logged = SUMMON.logged + 1
                out("  替身放召唤后新出现 %s（%s）Owner=%s Instigator=%s 阵营=%s：主人不是替身，不改",
                    short(e.actor), e.cls, short(e.owner or "-"), short(e.inst or "-"), factionName(e.actor))
            end
        end
    end
end

-- ---- v0.21.0 和 Phantom Pact（第三方合作模组，装在同级的 PBZCoop）共存。两边同时联机 = 它给对方生成友方无敌幽灵、
-- 我们再生成敌对替身，画面上两个对手、锁血 / 死亡流程互相干扰。它的中继每秒重写一行 PBZCoop/net_status.txt：
--   role=host via=steam connected=no peer=- … stopped=… time=<unix 秒>
-- connected=yes（且没有 stopped=yes、time 不旧于 PP_STALE 秒）= 它在联机：我们不生成 / 藏起替身、F1 不能准备、面板状态行提示。
-- 文件不存在 = 没装；读不到 / 格式不对（它写到一半）沿用上次结果，坏满 PP_STALE 秒才当断开。每秒最多读一次，全程不报错
local PP = { on = false, at = 0, goodAt = 0, info = nil, why = "未检测", warnTill = 0 }
local PP_STALE = 10
PP.FILE = (ROOT:match("^(.*)/[^/]+$") or "..") .. "/PBZCoop/net_status.txt"

-- 一行 k=v（空格分隔）→ 表；没有合法的 connected 字段 = 格式不对，返回 nil
function PP.parse(text)
    local t = {}
    for k, v in (tostring(text or "")):match("^[^\r\n]*"):gmatch("([%w_]+)=(%S*)") do t[k] = v end
    if t.connected ~= "yes" and t.connected ~= "no" then return nil end
    return t
end

local function ppRead()
    local okO, f = pcall(io.open, PP.FILE, "r")
    if not okO or not f then return nil, "missing" end
    local okR, data = pcall(f.read, f, "*a")
    pcall(f.close, f)
    local info = okR and PP.parse(data) or nil
    if not info then return nil, "bad" end
    return info
end

-- 返回 PP.on。状态变化写一行日志；我们的对局中它连上 → 再记一行 + 屏幕提示一次（PP.warnTill）
function PP.poll()
    local t = os.time()
    if t < PP.at then return PP.on end
    PP.at = t + 1
    local info, err = ppRead()
    local on, why = PP.on, PP.why
    if info then
        PP.goodAt, PP.info = t, info
        local ts = tonumber(info.time)
        if info.connected ~= "yes" then on, why = false, "connected=no"
        elseif info.stopped == "yes" then on, why = false, "stopped=yes"
        elseif ts and math.abs(t - ts) > PP_STALE then on, why = false, string.format("状态文件 %d 秒没更新", t - ts)
        else on, why = true, "connected=yes" end
    elseif err == "missing" then
        on, why = false, "没有 net_status.txt"
    elseif t - PP.goodAt > PP_STALE then
        on, why = false, "net_status.txt 格式不对"
    end
    if on ~= PP.on then
        PP.on = on
        local i = PP.info or {}
        if on then
            out("Phantom Pact 合作联机已连上（role=%s via=%s peer=%s）：PvP 暂停——不生成替身、不能准备",
                tostring(i.role), tostring(i.via), tostring(i.peer))
            if MATCH.role then
                out("!! PvP 对局 #%d 进行中检测到 Phantom Pact 也连上了：两个模组的对手会叠在一起，建议认输后在 F5 面板里离开 Phantom Pact", MATCH.id)
                PP.warnTill = t + 5
            end
        else
            out("Phantom Pact 合作联机已断开（%s），PvP 恢复正常", why)
        end
    end
    PP.why = why
    return on
end

function PP.text()
    return T("Phantom Pact 联机中，请先在 F5 面板离开", "PHANTOM PACT CO-OP IS ON - LEAVE IT IN ITS PANEL FIRST")
end

function PP.rows()
    return { { c = T("Phantom Pact 合作联机中", "PHANTOM PACT CO-OP IS ON"), col = COL_ORANGE, size = 1.3 },
             { c = T("请先在 F5 面板离开", "LEAVE IT IN ITS F5 PANEL FIRST"), col = COL_LABEL } }
end

-- 对局中它刚连上时的一次性提示（5 秒）
function PP.warnRows()
    return os.time() < PP.warnTill and PP.rows() or nil
end

local function iWon()
    return (MATCH.role == "host" and MATCH.win == "h") or (MATCH.role == "client" and MATCH.win == "c")
end

local QUIT_SEC = 3

local function scoreRow()
    return { c = string.format(T("我方   %d : %d   对方", "YOU   %d : %d   OPPONENT"), MATCH.me, MATCH.op), col = COL_WHITE }
end

-- 对局中的提示（HUD 行，见 setHud）
-- 11-17 排查补齐："不是默认值的规则"整份（§86）。12-24 起只写日志，屏幕上用 NET.rulesBrief
function NET.rulesList(room)
    local rules = {}
    local dm = MATCH.dmPct or 100
    if dm ~= 100 then rules[#rules + 1] = string.format(T("伤害 %d%%", "DAMAGE %d%%"), dm) end
    if MATCH.ab then rules[#rules + 1] = T("全部可格挡", "ALL MOVES BLOCKABLE") end
    if not room and (MATCH.tl or 0) ~= NET.RES_DEF.tl then       -- §173 回合时限不是默认 180 秒时写出来（房间的时限另有显示，不在这里写）
        local tx = NET.resText("tl", MATCH.tl or 0)
        rules[#rules + 1] = (MATCH.tl or 0) > 0 and string.format(T("限时 %s", "TIME LIMIT %s"), T(tx[1], tx[2])) or T("不限时", "NO TIME LIMIT")
    end
    if MATCH.flags and MATCH.flags.ctr == false then rules[#rules + 1] = T("无红蓝光反击", "NO RED/BLUE COUNTERS") end   -- §105.3
    if MATCH.flags and MATCH.flags.bal then rules[#rules + 1] = T("武器平衡", "WEAPON BALANCE") end                     -- §106.5
    if MATCH.flags and MATCH.flags.med == false then rules[#rules + 1] = T("禁用血瓶", "NO POTIONS") end                -- §108
    if MATCH.flags and MATCH.flags.dgc then rules[#rules + 1] = T("闪避扣杀气", "DODGE COSTS SHACHI") end             -- §216
    if MATCH.flags and MATCH.flags.sycd then rules[#rules + 1] = T("瞬影冷却", "FLASH STEP COOLDOWN") end             -- §216
    if MATCH.flags and MATCH.flags.swk then rules[#rules + 1] = T("切武器保持杀气", "SWITCH KEEPS SHACHI") end         -- 11-16
    if MATCH.flags and MATCH.flags.pdsh then rules[#rules + 1] = string.format(T("被精防损失 %d 杀气", "DEFLECTED: -%d SHACHI"), PDSH.amt()) end   -- §423
    if MATCH.flags and MATCH.flags.stg then rules[#rules + 1] = string.format(T("连续精防 %d 次触发硬直：近战 %g 秒 / 远程 %g 秒", "%d DEFLECTS → STAGGER %gS MELEE / %gS RANGED"), STG.need(), STG.sec(), STG.secRanged()) end   -- §228 / §422
    if STD.active() then rules[#rules + 1] = T("标准数值", "STANDARD STATS") end
    do   -- 0.34：这一局用哪份数值表（主机那份 / 本地）、和服务器下发的是否一致（TASK_0.34 §4 边界：主机表同步保留但要告知）
        local role = MATCH.session and MATCH.session.role
        local fromHost = role == "client" and CFG.rHash and CFG.rHash ~= CFG.localHash and CFG.haveHash == CFG.rHash
        local h = fromHost and CFG.rHash or CFG.localHash
        if h and h ~= "" then
            local srv = CFG.srvHash
            local same = (not fromHost) and CFG.localSrc == "大厅服务器"      -- 本地这份就是大厅服务器下发的那份（localHash 是重编码后的，不能和下发文件的哈希直接比）
            local hostDiff = role == "client" and CFG.rHash and CFG.rHash ~= CFG.localHash and not fromHost     -- §255.4 B：主机的表和我不同、又没收到 → 这一场两边不对称，横幅不能写"一致"
            local note = hostDiff and T("，房主的 " .. tostring(CFG.rHash):sub(1, 8) .. " 未收到，沿用本地", ", HOST " .. tostring(CFG.rHash):sub(1, 8) .. " NOT RECEIVED, USING LOCAL")
                or same and T("，与服务器一致", ", MATCHES SERVER") or (srv and srv ~= "" and T("，与服务器不一致", ", DIFFERS FROM SERVER") or "")
            rules[#rules + 1] = string.format(T("数值表 %s%s%s", "STAT TABLE %s%s%s"), fromHost and T("房主 ", "HOST ") or "", tostring(h):sub(1, 8), note)
        end
    end
    do local am = ACC.mode(); if am ~= 0 then rules[#rules + 1] = T("饰品" .. ACC.MODE_NAME[am], "ACCESSORIES " .. ({ "UNREFINED", "FULLY REFINED", "DISABLED" })[am]) end end   -- §170.1                                         -- §144
    do local an = ACC.limitNow(); if an < 6 then rules[#rules + 1] = string.format(T("饰品仅前 %d 件生效", "FIRST %d ACCESSORIES ONLY"), an)
        .. (ACC.slotGuess and T("（按图鉴顺序）", " (BY CATALOG ORDER)") or "") end end   -- §176；§176.1 读不到格子顺序时写明
    if ACC.banNow() ~= NET.ACCBAN_DEF then rules[#rules + 1] = T("禁用饰品：", "BANNED: ") .. T(ACC.banText(ACC.banNow(), 1), ACC.banText(ACC.banNow(), 2)) end   -- §176 和默认名单不一样才显示
    for _, k in ipairs(WBAN.KINDS) do      -- §180 禁用武器 / 影之武装：名单非空才显示
        local b, kn = WBAN.now(k), WBAN.KIND_NAME[k]
        if b ~= "-" then rules[#rules + 1] = T("禁用" .. kn[1] .. "：", "BANNED " .. kn[2] .. "S: ") .. T(WBAN.text(k, b, 1), WBAN.text(k, b, 2)) end
    end
    if CFG.srcNote and (STD.active() or (MATCH.flags and MATCH.flags.bal)) then
        rules[#rules + 1] = T("沿用本地数值表（与房主不一致）", "LOCAL TABLES (HOST MISMATCH)")                               -- §158
    end
    if MATCH.res then   -- §113 / §113.2
        local tx = NET.resText("resm", MATCH.res.resm or 0)
        rules[#rules + 1] = string.format(T("精纯杀气 %d · 暗源 %d（%s）", "ULT %d · EDGE %d (%s)"), MATCH.res.ult0, MATCH.res.sp0, T(tx[1], tx[2]))
        if (MATCH.res.ultx or 100) ~= 100 then rules[#rules] = rules[#rules] .. string.format(T(" · 精纯杀气获取 %d%%", " · ULT GAIN %d%%"), MATCH.res.ultx) end   -- §113.4（§142 用户：写全"精纯杀气"，"杀气"是另一样东西）
    end
    return rules
end
-- 12-22 用户："哪些是里武林实际没在用的限制"：玩法给了 rulesShow 钩子（里武林）→ 只列它真正生效的，返回一组一组（每组单独起行）
-- show.pvp = 玩家之间会互相打（合作时伤害 / 平衡 / 硬直都用不上，不写）
function NET.modeRules(show)
    local f, groups = MATCH.flags or {}, {}
    if show.pvp then
        local g = {}
        if (MATCH.dmPct or 100) ~= 100 then g[#g + 1] = string.format(T("伤害 %d%%", "DAMAGE %d%%"), MATCH.dmPct) end
        if f.bal then g[#g + 1] = T("武器平衡", "WEAPON BALANCE") end
        if f.stg then g[#g + 1] = string.format(T("连续精防 %d 次触发硬直", "%d DEFLECTS → STAGGER"), STG.need()) end
        if #g > 0 then
            g[1] = T("仅玩家之间：", "BETWEEN PLAYERS ONLY: ") .. g[1]
            groups[#groups + 1] = g
        end
    end
    if f.sycd then groups[#groups + 1] = { T("瞬影冷却", "FLASH STEP COOLDOWN") } end
    return groups
end
-- 12-24 倒计时屏幕上只列开打前用得上的几条：伤害、时限、禁用的东西；其余在规则页里看，整份（含数值表编号）照旧写进日志（NET.rulesLog）。
-- 局数在对决自己的标题里（"抢 N"）。lv：0 = 禁用的都写名字，1 = 武器 / 影之武装只写件数（装着禁用的本来就准备不了），2 = 饰品也只写件数
function NET.rulesBrief(room, lv)
    local g, f = {}, MATCH.flags or {}
    local dm = MATCH.dmPct or 100
    if dm ~= 100 then g[#g + 1] = string.format(T("伤害 %d%%", "DAMAGE %d%%"), dm) end
    local d = room and BASEHOOK.mp and BASEHOOK.mp.duelInfo and BASEHOOK.mp.duelInfo() or nil
    local tl = d and d.tl or not room and (MATCH.tl or 0) or nil      -- 单局淘汰 / 积分赛的时限另有显示
    if tl then
        local tx = NET.resText("tl", tl)
        g[#g + 1] = tl > 0 and string.format(T("限时 %s", "TIME LIMIT %s"), T(tx[1], tx[2])) or T("不限时", "NO TIME LIMIT")
    end
    if MATCH.ab then g[#g + 1] = T("全部可格挡", "ALL MOVES BLOCKABLE") end
    if f.med == false then g[#g + 1] = T("禁用血瓶", "NO POTIONS") end
    -- 用的是房主那份数值表、或者两边的表对不上：要告诉玩家（TASK_0.34 §4），但不写编号
    local role = MATCH.session and MATCH.session.role
    if CFG.srcNote and (STD.active() or f.bal) then g[#g + 1] = T("数值与房主不一致", "STATS DIFFER FROM HOST")
    elseif role == "client" and CFG.rHash and CFG.rHash ~= CFG.localHash then
        g[#g + 1] = CFG.haveHash == CFG.rHash and T("采用房主数值", "USING HOST STATS") or T("数值与房主不一致", "STATS DIFFER FROM HOST")
    end
    local function ban(zh, en, ens, list, zt, et, full)
        local n = select(2, list:gsub("[%w_]+", ""))
        if n == 0 then return end
        g[#g + 1] = full and T("禁用" .. zh .. "：" .. zt, "BANNED " .. ens .. ": " .. et)
            or string.format(T("禁用" .. zh .. " %d 件", "%d " .. (n == 1 and en or ens):gsub("PHANTOM ", "") .. " BANNED"), n)
    end
    if ACC.mode() == 3 then g[#g + 1] = T("饰品失效", "ACCESSORIES DISABLED")
    else local b = ACC.banNow(); ban("饰品", "ACCESSORY", "ACCESSORIES", b, ACC.banText(b, 1), ACC.banText(b, 2), lv < 2) end
    for _, k in ipairs(WBAN.KINDS) do
        local b, kn = WBAN.now(k), WBAN.KIND_NAME[k]
        ban(kn[1], kn[2], kn[2] .. "S", b, WBAN.text(k, b, 1), WBAN.text(k, b, 2), lv < 1)
    end
    return g
end
function NET.rulesLog(room)      -- 每次倒计时写一行整份规则
    local t, at = os.clock(), NET.rulesLogAt
    NET.rulesLogAt = t
    if at and t - at < 2 then return end
    out("本局规则：%s", table.concat(NET.rulesList(room), " · "))
end
-- 右侧栏的行排到哪里（1920×1080 画布；行高算法同 fornet_hud 右侧栏）：从高度 16% 起，到 74% 为止，再往下是游戏的武器栏；最多 17 行。
-- 窗口高度不到 480 时游戏界面不再跟着缩小，文字相对大 1/15（816×489 截图量的），按这种最挤的情况算
NET.SIDE_H, NET.SIDE_ROWS = (0.74 - 0.16) * 1080 * 15 / 16, 17
function NET.sideFits(rows)
    local h, n = 0, 0
    for _, r in ipairs(MATCH.hudFold and MATCH.hudFold(rows) or rows) do
        if r.side then h, n = h + 34 * ((r.size or 1) * 1.3 + 0.15), n + 1 end
    end
    return h <= NET.SIDE_H and n <= NET.SIDE_ROWS, h, n
end
-- 折好行的规则行（size 可选；房间里放右侧用小一点的字）。above = 右侧栏里排在前面的行：放不下时名单改写件数
function NET.rulesRows(size, room, above)
    local sf = BASEHOOK.modeHook("rulesShow", true)
    local show = type(sf) == "function" and sf() or nil
    local function build(groups)
        local rows = {}
        for _, g in ipairs(groups) do
            for _, ln in ipairs(RT.wrapRules(g, RT.RULE_W)) do rows[#rows + 1] = { c = ln, col = COL_ORANGE, size = size } end
        end
        if room and CFG.srvNewer then        -- 旧版 1v1 的倒计时自己另写这一行
            rows[#rows + 1] = { c = T("服务器数值表版本较新，本场沿用内置数值，请更新模组", "SERVER TABLE IS NEWER THAN YOUR MOD: UPDATE"),
                                col = COL_RED, size = size, nolog = true }
        end
        return rows
    end
    if show then return build(NET.modeRules(show)) end
    NET.rulesLog(room)
    for lv = 0, 2 do
        local rows = build({ NET.rulesBrief(room, lv) })
        if lv == 2 or not above then return rows end
        local all = {}
        for _, r in ipairs(above) do if not r.center then all[#all + 1] = { c = r.c, l = r.l, v = r.v, size = r.size, side = true } end end
        for _, r in ipairs(rows) do all[#all + 1] = { c = r.c, size = r.size, side = true } end
        if NET.sideFits(all) then return rows end
    end
end

local function matchRows(tn)
    local s, el = MATCH.state, tn - MATCH.t0
    if MATCH.quitArm then
        local left = QUIT_SEC - (tn - MATCH.quitArm)
        if left > 0 then
            return { { c = T("认输？", "SURRENDER?"), col = COL_RED, size = 1.6 },
                     { c = string.format(T("再按 F1 确认（%d）", "PRESS F1 AGAIN TO CONFIRM  (%d)"), math.ceil(left)), col = COL_LABEL } }
        end
        MATCH.quitArm = nil
        out("认输确认超时，继续对局")
    end
    if s == "cd" then
        local bo = (MATCH.toWin or 2) * 2 - 1     -- v0.26.3 回合数后面带上局数
        local rows = { { c = string.format(T("第 %d 回合 · %d 局 %d 胜", "ROUND %d · BEST OF %d"), MATCH.round, bo, MATCH.toWin or 2), col = COL_LABEL, size = 1.2 } }
        -- §86 第二行：不是默认值的规则（免得双方不知道）；11-17 拆到 NET.rulesList，房间倒计时共用
        for _, r in ipairs(NET.rulesRows()) do rows[#rows + 1] = r end
        for _, r in ipairs(RFP.rows() or {}) do rows[#rows + 1] = r end     -- §210 双方规则不一致
        if CFG.srvNewer then         -- §210 大厅服务器的数值表比我的模组新、没用上（规则指纹也会和新版本对不上）
            rows[#rows + 1] = { c = T("服务器数值表版本较新，本场沿用内置数值，请更新模组", "SERVER TABLE IS NEWER THAN YOUR MOD: UPDATE"),
                                col = COL_RED, size = 0.8, nolog = true }
        end
        for _, r in ipairs(FMATCH.rowsOf("cd", tn)) do rows[#rows + 1] = r end     -- 规则来源 / 扩展加的行（排位：我的积分 / 名次）
        rows[#rows + 1] = { c = tostring(math.max(1, math.ceil(CD_SEC - el))), col = COL_WHITE, size = 2.2 }
        return rows
    elseif s == "fight" then
        local rows = {}
        if el < FIGHT_SHOW then rows[1] = { c = T("开战！", "FIGHT!"), col = COL_ORANGE, size = 2.4 } end
        local left = RT.left(tn)          -- §173 回合时限：剩余时间（最后 10 秒红色放大）；每秒都变，不写【提示】日志
        if left then
            local sec = math.ceil(left)
            -- 12-08 §523 m:ss 用基础包 TOOLS.mmss（同一个写法；负数照旧自己拼）
            local mm = (TOOLS and sec >= 0) and TOOLS.mmss(sec) or string.format("%d:%02d", math.floor(sec / 60), sec % 60)
            rows[#rows + 1] = { c = mm, col = sec <= 10 and COL_RED or COL_WHITE,
                                size = sec <= 10 and 1.2 or 0.8, nolog = true }
        end
        local gh = GCD.hint(tn)           -- §184 我在紫冥剑 DB 里、火枪还在场 / 冷却中（每秒都变，不写日志）
        if gh then rows[#rows + 1] = { c = T(gh[1], gh[2]), col = COL_ORANGE, size = 0.8, nolog = true } end
        for _, dh in ipairs(DCD.hintRows(tn) or {}) do       -- §200 刚拦掉的闪避：冷却还剩几秒
            rows[#rows + 1] = { c = T(dh[1], dh[2]), col = COL_ORANGE, size = 0.8, nolog = true }
        end
        for _, r in ipairs(RFP.rows() or {}) do rows[#rows + 1] = r end     -- §210 双方规则不一致（交手中也挂着）
        for _, r in ipairs(DSTAT and DSTAT.hudRows(tn) or {}) do rows[#rows + 1] = r end     -- §342 木桩 DPS（右侧）
        return #rows > 0 and rows or nil
    elseif s == "rend" then
        local head
        if MATCH.win == "d" then head = { c = T("平局", "DRAW"), col = COL_GRAY, size = 1.8 }
        elseif iWon() then head = { c = T("本回合胜", "ROUND WON"), col = COL_GREEN, size = 1.8 }
        else head = { c = T("本回合负", "ROUND LOST"), col = COL_RED, size = 1.8 } end
        local ri = RT.info
        if ri and ri.round == MATCH.round then      -- §173 时间到判的
            local me, op = ri.h, ri.c
            if MATCH.role == "client" then me, op = ri.c, ri.h end
            return { head, { c = string.format(T("时间到 · 承受伤害 我方 %.0f / 对方 %.0f", "TIME UP · DAMAGE TAKEN YOU %.0f / OPPONENT %.0f"), me, op),
                             col = COL_ORANGE }, scoreRow() }
        end
        return { head, scoreRow() }
    elseif s == "end" then
        local won = MATCH.me > MATCH.op
        return { { c = won and T("胜利", "VICTORY") or T("败北", "DEFEAT"), col = won and COL_GREEN or COL_RED, size = 2.4 }, scoreRow() }
    end
    return nil
end


-- 对局非正常结束时的一次性提示，显示 TOAST_SEC 秒
local TOAST_SEC = 3.0
-- 值是函数：按显示那一刻的语言生成
local TOAST_OF = {
    ["按 F1 弃权"] = function() return { { c = T("你已认输", "YOU SURRENDERED"), col = COL_RED, size = 1.6 },
                                        { c = T("对局结束", "MATCH OVER"), col = COL_GRAY } } end,
    ["对方弃权"] = function() return { { c = T("对方认输", "OPPONENT SURRENDERED"), col = COL_GREEN, size = 1.6 },
                                      { c = T("你获胜了", "YOU WIN"), col = COL_LABEL } } end,
    -- v0.22.0：客机错过了结算画面（那几秒没收到包），靠主机的可靠事件 mend 补上结果
    ["对局结果"] = function() local won = MATCH.me > MATCH.op
                       return { { c = won and T("胜利", "VICTORY") or T("败北", "DEFEAT"), col = won and COL_GREEN or COL_RED, size = 2.0 },
                                scoreRow() } end,
    ["对方掉线"] = function() return { { c = T("对方掉线", "OPPONENT DISCONNECTED"), col = COL_ORANGE, size = 1.6 },
                                      { c = T("对局取消", "MATCH CANCELLED"), col = COL_GRAY } } end,
    ["主机结束了对局"] = function() return { { c = T("房主结束了对局", "MATCH ENDED BY HOST"), col = COL_ORANGE, size = 1.6 } } end,
    -- §85 用户："从 AI 切换到真人时要给一个提示，XXXX 加入你的房间，AI 对战已关闭"。名字 = 对方状态包的 nm=（没有就不写名字；
    -- 联机程序限 24 字。clipText 定义在后面，这里用不了——lint_order 会报）
    ["真人玩家加入"] = function()
        local nm = NET.swapName
        local head
        if NET.swapAsClient then      -- §116 我是客机：是我加入了别人的房间
            head = nm and string.format(T("你加入了 %s 的房间", "YOU JOINED %s'S ROOM"), nm) or T("你加入了对方的房间", "YOU JOINED THE ROOM")
        else
            head = nm and string.format(T("%s 加入了你的房间", "%s JOINED YOUR ROOM"), nm) or T("有玩家加入了你的房间", "A PLAYER JOINED YOUR ROOM")
        end
        return { { c = head, col = COL_GREEN, size = 1.6 },
                 { c = T("AI 对战已结束，双方按 F1 准备", "AI BATTLE CLOSED - BOTH PRESS F1 TO FIGHT"), col = COL_LABEL } } end,
    -- §85 用户："XXXX 已离开房间。AI 对战已重新开始"
    ["真人玩家离开"] = function()
        local nm = NET.swapName
        return { { c = nm and string.format(T("%s 已离开房间", "%s LEFT THE ROOM"), nm) or T("对方已离开房间", "THE PLAYER LEFT THE ROOM"),
                   col = COL_ORANGE, size = 1.6 },
                 { c = T("AI 对战已重新开始，按 F1 准备", "AI BATTLE RESTARTED - PRESS F1 TO FIGHT"), col = COL_LABEL } } end,

}

local function wireUpdate()
    local w = MATCH.wire
    if MATCH.role == "host" then
        w.mt = FMATCH.mtEncode()
        local a = MATCH.arena
        w.arena = FMATCH.arenaEncode(a)
        w.asp = ARN.encode(MATCH.sp)          -- §238 开战点（对局外 ARN.refresh 填存过的）
    else
        w.mt, w.arena, w.asp = "", "", ""
    end
    w.dead = MATCH.role and MATCH.dead or 0
    w.rdy = MATCH.ready and 1 or 0
end

-- §260 用户 11-12："按 F1 确认后，到本场战斗结束前，不能 Esc 进菜单"，细化成"任何打开界面的操作都不能进行"。
--   准备（F1）或在对局里（倒计时 / 交手 / 回合结算 / 结算）时，把游戏开界面的输入映射摘掉（G.uiCtxStrip：Esc 菜单 / 地图 / 拍照 / 感知 + 交互键），
--   取消准备 / 回自由活动挂回。只在事件上调（F1、enter、开局被拒、地图 / 对手变化、掉线），不轮询。
--   兜底（用户："不好做的话，打开界面依然受到伤害也行"）：界面还是开出来、游戏暂停了 → 取消暂停（umgHud 本来就在看暂停切换）
-- 11-19：新版房间（多人房 / 对决）不写 MATCH.ready / MATCH.role，所以这里再问一句玩法 mod（BASEHOOK.mp.uiWant）；
--   want 也可以由调用方显式给（测试 / 特殊场景）
MATCH.uib = { on = false, list = nil, pauseN = 0 }
function MATCH.uiSync(why, want)
    local u = MATCH.uib
    if want == nil then
        want = (MATCH.ready or MATCH.role ~= nil) and true or false
        if not want then
            local mp = BASEHOOK and BASEHOOK.mp
            if mp and mp.uiWant then
                local ok, w = pcall(mp.uiWant)
                want = (ok and w) and true or false
            end
        end
    end
    if want == u.on then return end
    if want then
        local okS, list, desc = pcall(G.uiCtxStrip)
        if not okS then out("!! §260 摘输入映射失败：%s（%s）", tostring(list), why or "-"); return end
        u.on, u.list = true, list
        out("§260 准备 / 对局中不能开界面（%s）：%s", why or "-", tostring(desc))
        -- 兜底：开始屏蔽时游戏已经暂停（开局前菜单就开着）= 不会再触发暂停翻转，这里补一次取消暂停
        if list and #list > 0 then
            local okP, paused = pcall(function() return G.menuOpen() end)     -- 11-26 游戏菜单真开着（UUU 相机 mod 的暂停不算）
            if okP and paused == true then MATCH.uiPaused() end
        end
    else
        local okR, ok, desc = pcall(G.uiCtxRestore, u.list)
        if not okR then out("!! §260 挂回输入映射失败：%s（%s）", tostring(ok), why or "-"); return end
        out("§260 开界面恢复（%s）：%s", why or "-", tostring(desc))
        if ok then u.on, u.list = false, nil end     -- 挂不回：留着 on，下一个事件再试
    end
end
function MATCH.uiPaused()
    local u = MATCH.uib
    if not u.on then return end
    local ok, err = G.unpause()
    u.pauseN = u.pauseN + 1
    if u.pauseN <= 20 then out("§260 准备 / 对局中游戏被暂停（界面开出来了）→ 取消暂停，照常挨打：%s（第 %d 次）", ok and "成功" or ("!! " .. tostring(err)), u.pauseN) end
end

-- ============================================================ §291 1v1 与多人共用规则生命周期函数
function NET.adoptHostRules()
    if NET.rdm then NET.dmCfg = NET.rdm end
    if NET.rab ~= nil then NET.abCfg = NET.rab end
    if NET.rbar ~= nil then NET.barCfg = NET.rbar end
    if NET.rbo ~= nil then NET.boCfg = NET.rbo end
    for _, k in ipairs(NET.FLAG_KEYS) do
        if NET.rflag[k] ~= nil then NET.flagCfg[k] = NET.rflag[k] end
    end
    if NET.flagFix then NET.flagFix() end
    for _, k in ipairs(NET.RES_KEYS) do
        if NET.rres[k] ~= nil then NET.resCfg[k] = NET.rres[k] end
    end
    if NET.raccban ~= nil then NET.accBanCfg = NET.raccban end
    if WBAN and WBAN.r then
        if WBAN.r.wpnban then WBAN.cfg.wpnban = WBAN.r.wpnban end
        if WBAN.r.edgeban then WBAN.cfg.edgeban = WBAN.r.edgeban end
    end
    if CFG and CFG.have and CFG.haveHash then
        CFG.local_ = CFG.decode(CFG.encode(CFG.have))
        CFG.localStr = CFG.encode(CFG.have)
        CFG.localHash = CFG.haveHash
        CFG.use(CFG.have)
    end
end

function NET.restoreLocalRules()
    if NET.defFill then NET.defFill() end      -- 先回默认：没改过的项文件里没有，不填就留着刚才那位主机的
    NET.barLoad()
    NET.boLoad()
    NET.dmLoad()
    NET.flagLoad()
    NET.abLoad()
    NET.resLoad()
    NET.accBanLoad()
    if WBAN and WBAN.load then WBAN.load() end
    if CFG and CFG.pick then CFG.pick() end
end

function NET.rulesSnapshot()
    NET.rulesClear()              -- 先清：多人对局里 allBlock / resOf 等会读快照，不清就拿到上一场的
    MATCH.dmPct = NET.dmgPct()
    MATCH.ab = NET.allBlock()
    MATCH.flags = NET.flagsNow()
    local ff = BASEHOOK.modeHook("forceFlags", true)      -- 玩法自己定死的开关（庞镇：标准数值 / 武器平衡 / 血瓶都开）
    if type(ff) == "table" then
        for k, v in pairs(ff) do if MATCH.flags[k] ~= nil or NET.FLAG_DEF[k] ~= nil then MATCH.flags[k] = v end end
    end
    MATCH.res = NET.resNow()
    local fo = BASEHOOK.modeHook("forceRule", true)      -- 12-22 玩法固定一套规则：伤害倍率 / 全部可格挡
    if type(fo) == "table" then
        if fo.dm then MATCH.dmPct = fo.dm end
        if fo.ab ~= nil then MATCH.ab = fo.ab end
    end
    local fr = BASEHOOK.modeHook("forceRes", true)      -- 12-22 玩法自己定死的数值项（里武林：饰品按存档原样、不限件数、不禁）
    if type(fr) == "table" then for k, v in pairs(fr) do MATCH.res[k] = v end end
end

function NET.rulesClear()
    MATCH.dmPct = nil
    MATCH.ab = nil
    MATCH.flags = nil
    MATCH.res = nil
end

function NET.rulesBegin(p1, phase, why, first, tn)
    if not valid(p1) then p1 = getP1() end
    if not valid(p1) then return end
    tn = tn or now()
    local pt = os.clock()
    local mh = BASEHOOK.modeHook("rulesBegin", true)      -- 玩法自己的开局（庞镇：换局内配装），先于标准数值 / 饰品读配装
    if type(mh) == "function" then
        local okM, errM = pcall(mh, phase, why)
        if not okM then out("!! 玩法开局挂接点出错：%s", tostring(errM)) end
    end
    local zmcAt = os.clock()
    UICH.matched = true
    local okZ, errZ = pcall(ZMC.restore, p1, why or (phase == "cd" and "倒计时" or "开打"), nil, ZMC.dm())     -- §500.1 交手中自伤 = 原值 × 伤害倍率
    if not okZ then out("!! §372 斩马刀原版自伤参数恢复失败：%s", tostring(errZ)) end
    NET.pt("·开战·斩马刀准备", zmcAt)
    if phase == "cd" then
        if first == nil then first = (MATCH.round == 1) end
        if first then
            CFG.begin()                    -- §158 这一场用主机的数值表（客机收齐了）还是本地的（1v1 first = 第 1 回合；多人 = 每场开局）
            RFP.begin(tn)                  -- §210 规则都定下了：算这一场的规则指纹、发给对方
            STD.lv, STD.eq.at = {}, -100   -- §148 两场之间可能升过级 / 换过配装：等级缓存每场重读
        end
        pt = NET.pt("·开战·规则准备", pt)
        STD.capture(p1)                                                 -- §170.5 先记对局前的属性（饰品还没换）
        pt = NET.pt("·开战·属性快照", pt)
        ACC.apply(p1)                                                   -- §170.1（§170.5 先于标准数值：锁定属性要按换过的饰品算） 饰品等级
        if ACC.mine then ACC.at = tn end
        pt = NET.pt("·开战·饰品", pt)
        if why then
            DIF.apply(why)
            STD.apply(p1, why)
            NET.resApply(p1, why)
        else
            local pd = os.clock()
            DIF.apply("第 " .. MATCH.round .. " 回合倒计时")              -- §266 整场否决存档 + 对局难度（一场只改一次）
            pd = NET.pt("·开战细·对局难度", pd)
            STD.apply(p1, "第 " .. MATCH.round .. " 回合倒计时")         -- §144 标准数值（先于 §113：精纯杀气 / 暗源的上限由它定）
            pd = NET.pt("·开战细·标准数值", pd)
            NET.resApply(p1, "第 " .. MATCH.round .. " 回合倒计时")      -- §113
            NET.pt("·开战细·开局资源", pd)
        end
        pt = NET.pt("·开战·标准数值及资源", pt)
        CDL.snap(p1)                                                    -- §173.7 倒计时里拦掉的大招 / 影武扣的资源按这个写回
        GCD.reset(why or ("第 " .. MATCH.round .. " 回合开局"))                   -- §184 火枪冷却每回合清零
        DCD.reset(why or ("第 " .. MATCH.round .. " 回合开局"))                   -- §200 闪避冷却每回合清零
        pt = NET.pt("·开战·快照与冷却清零", pt)
        if first then NET.attrDiffLog(p1); NET.pt("·开战·属性对比日志", pt) end             -- §116.2 只读：我和替身的属性差在哪
    elseif phase == "fight" then
        pt = NET.pt("·开战·规则准备", pt)
        STD.capture(p1)                                                 -- §170.5 先记对局前的属性（饰品还没换）
        pt = NET.pt("·开战·属性快照", pt)
        ACC.apply(p1)                                                   -- §170.1（§170.5 先于标准数值：锁定属性要按换过的饰品算）
        if ACC.mine then ACC.at = tn end
        pt = NET.pt("·开战·饰品", pt)
        if why then
            DIF.apply(why)
            STD.apply(p1, why)
            NET.resApply(p1, why)
        else
            DIF.apply("第 " .. MATCH.round .. " 回合开打")                -- §266 客机直接从交手跟进来的（没经过倒计时）
            STD.apply(p1, "第 " .. MATCH.round .. " 回合开打")           -- §144
            NET.resApply(p1, "第 " .. MATCH.round .. " 回合开打")        -- §113 倒计时里的回满效果可能补满了它们，开打再写一次
        end
        NET.pt("·开战·标准数值及资源", pt)
    end
end

function NET.rulesEnd(p1, why)
    if not valid(p1) then p1 = getP1() end
    local okC, errC = pcall(RT.endCleanse, p1, why or "对局结束")      -- §362 打完清 buff / debuff（妖气侵蚀等），先于饰品 / 标准数值还原
    if not okC then out("!! §362 对局结束清状态失败：%s", tostring(errC)) end
    GCD.reset(why or "对局结束")      -- §184 火枪冷却清零
    DCD.reset(why or "对局结束")      -- §200 闪避冷却清零
    local okZ, errZ = pcall(ZMC.restore, p1, why or "对局结束")     -- §372 斩马刀重击自伤写回原值（单机照旧）
    if not okZ then out("!! §372 斩马刀重击自伤写回失败：%s", tostring(errZ)) end
    if valid(p1) then ACC.restore(p1) end          -- §170.1 饰品换回（§170.5 先于标准数值还原：还原的属性是饰品没换时记的）
    if valid(p1) then STD.restore(p1) end          -- §144 先还原血上限等，再回满
    CFG.finish()             -- §158 数值表换回本地
    if valid(p1) then refill(p1) end
    if valid(p1) then NET.resRestore(p1) end       -- §113 还原对局前的精纯杀气 / 暗源
    local mh = BASEHOOK.modeHook("rulesEnd", true)      -- 玩法自己的还原（庞镇：换回配装 / 饰品 / 药量），在退否决存档之前
    if type(mh) == "function" then
        local okM, errM = pcall(mh, why)
        if not okM then out("!! 玩法还原挂接点出错：%s", tostring(errM)) end
    end
    DIF.restore(why or "对局结束")      -- §266 难度配置改回；临时改动都还原完了再退否决存档（放最后）
    local okU, errU = pcall(UICH.rebind, p1, why or "对局结束")     -- §372 我的充能对象重新注册：buff 栏 / 血条重新绑上（虚血显示）
    if not okU then out("!! §372 充能重绑失败：%s", tostring(errU)) end
end

function NET.rulesRespawn(p1)
    if not valid(p1) then p1 = getP1() end
    if not valid(p1) then return end
    local r = MATCH.res or NET.resNow()
    if (r.resm or 0) == 1 then
        local want = { UltimateChargeCount = r.ult0, UltimateCharge = 0, SpiritShadow = r.sp0 }
        local parts, prev = {}, {}
        for a, v in pairs(want) do
            local c = attrOf(p1, a)
            if c and math.abs(c - v) > 0.01 then
                if not NET.resWrite(p1, a, v) then prev[a] = c end
                parts[#parts + 1] = string.format("%s %.1f → %d", a, c, v)
            end
        end
        if #parts > 0 then out("复活资源（多人每局重置）：%s", table.concat(parts, "，")) end
        if next(prev) then NET.resUi(p1, prev) end
    end
end

local function enter(p1, s, tn, why)
    if s == "cd" then      -- L3 对局占用锁：被独立玩法占着就不开局，直接回自由活动（把这一场的状态清干净）
        local okT, who = BASEHOOK.take()
        if not okT then
            out("!! 对局被 %s 占着，不开局", tostring(who))
            if s ~= MATCH.state then return enter(p1, "idle", tn, "对局被别的玩法占着") end
            return
        end
    end
    MATCH.state, MATCH.t0 = s, tn
    local pe = os.clock()     -- 12-09 进对局那一帧拆开看（只计时）
    MATCH.uiSync("对局 " .. s)                                         -- §260 进对局（回自由活动在最后清完 role 再调）
    FMATCH.fire("enter", s, why, p1, tn)     -- F4b：对局事件（规则来源 / 扩展可挂：排位计分、第三方统计……）
    if s ~= "cd" then ARN.unlock(s == "fight" and "开打" or s) end     -- §238 开打先开回输入（下面 RT.fightStart 再清按着的键）
    ARN.mine = false
    ARN.refresh(p1, "对局 " .. s)                                         -- §238 交手收标记、其余按这一场的点标
    syncFaction(true)
    pe = NET.pt("·进阶段·界面事件标记阵营", pe)
    if s == "cd" then
        if HLFX then pcall(HLFX.clearFx, "第 " .. tostring(MATCH.round) .. " 回合") end   -- §246 回合重置：清掉上一回合补出来的火流星特效
        FMATCH.roundReset()     -- F4a：清这一回合的记录；第 1 回合把"准备"用掉（§110.12，实现在 fornet_match.lua）
        NET.streak = {}
        standUp(p1); standUp(puppet())
        pe = NET.pt("·倒计时细·清特效与站起", pe)
        -- §364 倒计时开始：两边还在放的招式技能取消（用户 11-16"开打前放偃月刀大招、马上开战，大招第二刀还能放出来，没刷新掉"）
        for _, who in ipairs({ { p1, "自己" }, { puppet(), "替身" } }) do
            local okC, gone = pcall(G.cancelMoves, who[1])
            if okC and gone and #gone > 0 then out("§364 倒计时取消%s还在放的招：%s", who[2], table.concat(gone, ",")) end
        end
        pe = NET.pt("·倒计时细·取消还在放的招", pe)
        do local okT, msgT = pcall(BLK.tenAttach, puppet())     -- §425.7 让游戏给替身开张力会话（精防 / 普防按游戏结果判要用）
            if msgT then out("§425.7 倒计时给替身接输入：%s", okT and msgT or ("出错 " .. tostring(msgT))) end end
        pe = NET.pt("·倒计时细·替身接输入", pe)
        local pos, yaw = spawnPoint()
        -- v0.26.0 强制归位只对 AI 对手（用户："主要是为了给 AI 在开战前保持一定距离，真人对战不需要"）：
        -- AI 只会跟着你走，不归位就贴着脸开打；真人自己会拉开距离，各自留在原地
        -- §238 用户 11-11："倒计时开始时各自归位"：有检查过的开战点（MATCH.sp）时真人对战也归位
        if (NET.rai or MATCH.sp) and not (NET.rdummy and not TRAINCTX.returns(MATCH.round)) then     -- §456 木桩只在第 1 回合归位
            -- v0.26.2 安全放置（§79）：起点 = 开局时主机站的点（主机自己的出生点就是它，不用缩）
            local a = MATCH.arena
            local anchor = (MATCH.role ~= "host" and a) and { X = a.x, Y = a.y, Z = a.z + 20.0 } or nil
            safePlace(p1, pos, anchor, yaw, "第 " .. MATCH.round .. " 回合归位")
            setYaw(p1, yaw)
            pcall(function() getP1PC():SetControlRotation({ Pitch = -10.0, Yaw = yaw, Roll = 0.0 }) end)
        end
        pe = NET.pt("·倒计时细·归位", pe)
        ARN.lock()                                         -- §238 倒计时里不能操作，开打开回
        refillPotions("第 " .. MATCH.round .. " 回合")     -- 已停用，只留着日志入口
        if MATCH.round == 1 and MATCH.rebuildPuppet and not (NET.rdummy and NET.rtrainReturn == false) then
            local okR, errR = pcall(MATCH.rebuildPuppet, "对局 #" .. MATCH.id .. " 开始")
            if not okR then out("!! 重建替身 -> %s", tostring(errR)) end
        end
        pe = NET.pt("·倒计时细·锁操作与重建替身", pe)
        if not lockSelf(p1) then
            out("!! 锁血失败，为了不真死，对局中止")
            MATCH.state = "idle"
        end
        refill(p1)
        if MATCH.round == 1 then MATCH.tl = NET.rdummy and 0 or RT.limit() end   -- §173 回合时限这一场定下（客机按主机的 tl=）；§342 木桩不限时
        pe = NET.pt("·倒计时细·锁血回满", pe)
        RT.cdStart(p1)                                              -- §173 倒计时无敌（挂不上 → 替身倒计时里当友方）
        pe = NET.pt("·倒计时细·挂无敌", pe)
        pcall(SHIELD.sweep, p1, "第 " .. MATCH.round .. " 回合倒计时")         -- §302 拙壁盾残留
        pcall(SHIELD.sweep, puppet(), "第 " .. MATCH.round .. " 回合倒计时")
        syncFaction(true)
        pe = NET.pt("·倒计时细·盾残留与阵营", pe)
        NET.rulesBegin(p1, "cd", "第 " .. MATCH.round .. " 回合倒计时", MATCH.round == 1, tn)
        out("== 第 %d 回合 倒计时 %.0f 秒（我 %d : %d 对方）；我是%s，%s ==",
            MATCH.round, CD_SEC, MATCH.me, MATCH.op, MATCH.role == "host" and "主机" or "客机",
            (NET.rai or MATCH.sp) and not (NET.rdummy and not TRAINCTX.returns(MATCH.round)) and string.format("%s，归位到出生点 (%.0f, %.0f) 朝向 %.0f%s", NET.rai and "对手是 AI" or "真人对战",
                pos.X, pos.Y, yaw, MATCH.sp and string.format("（开战点，两人相距 %.0f 米）", MATCH.sp.d * 2 / 100.0) or "")
                or "本回合不强制归位")
        if MATCH.state ~= "idle" then return end
        s = "idle"
    end
    FMATCH.sendResult(s)     -- v0.22.0 主机的回合 / 对局结果另发一份可靠事件（客机结算那几秒丢包时靠它补上；F4a：实现在 fornet_match.lua）
    if s == "fight" then
        if MATCH.tl == nil then MATCH.tl = RT.limit() end              -- §173 客机直接从交手跟进来的（没经过倒计时）
        local pf = os.clock()
        RT.fightStart(p1)                                               -- §173 撤倒计时无敌、清掉异常状态 / 增益（自己 + 替身）
        pf = NET.pt("·开打·清状态合计", pf)
        -- 规则开打：STD.capture(p1) -> ACC.apply -> DIF.apply -> STD.apply -> NET.resApply
        NET.rulesBegin(p1, "fight", "第 " .. MATCH.round .. " 回合开打", false, tn)
        pf = NET.pt("·开打·规则", pf)
        refill(p1)                                                      -- §173 清完状态回满（血 / 杀气）
        RT.begin(p1)                                                    -- §173 受伤从这里开始算
        PCB.on(p1, "第 " .. MATCH.round .. " 回合开打")                -- §261 交手中自己是战斗状态（风雷剑等增益要它）
        NET.pt("·开打·回满与战斗状态", pf)
        out("== 第 %d 回合 开打 ==", MATCH.round)
        if TAGD then pcall(TAGD.schedule, tn) end      -- §249 状态对比：第 1 回合开打后 3 秒（只排一次）
    elseif s == "rend" then
        if TRAINING and NET.rdummy then TRAINING.roundEnd(tostring(MATCH.id) .. ":" .. tostring(MATCH.round), tn) end
        PCB.off(p1, "第 " .. tostring(MATCH.round) .. " 回合结束")      -- §261
        if HLFX then pcall(HLFX.clearFx, "第 " .. tostring(MATCH.round) .. " 回合结束") end   -- §246 回合结束也清
        out("== 第 %d 回合结束：%s（我 %d : %d 对方）==", MATCH.round,
            MATCH.win == "d" and ((RT.info and RT.info.round == MATCH.round) and "时间到、受伤一样，平局不计分" or "同时倒下，平局不计分")
                or (iWon() and "我赢" or "对方赢"), MATCH.me, MATCH.op)      -- §173.9 限时判的平局不是"同时倒下"
    elseif s == "end" then
        if NET.rdummy and NET.rtrainHpRegen == false and TRAINING and TRAINING.allowed() then
            TRAINCTX.restartAt = tn + 1
        end
        PCB.off(p1, "对局结束")                                          -- §261
        if HLFX then pcall(HLFX.clear, "对局结束") end   -- §246 对局结束：补出来的特效全清、探针次数归零
        out("== 对局结束：%s %d : %d ==", MATCH.me > MATCH.op and "胜利" or "失败", MATCH.me, MATCH.op)
    elseif s == "idle" then
        if HLFX then pcall(HLFX.clear, "对局结束") end   -- §246 回自由活动也清（弃权 / 掉线可能没经过 end）
        out("== 对局结束（%s），回到自由活动 ==", why or "-")
        -- v0.17.10：对局外不再锁血（见下面"陪练保护"），对局一结束就解锁，不管还连没连着
        if not LO.IDLE_LOCK or tn - NET.lastRecvAt > 1.0 then unlockSelf(p1, why or "对局结束") end
        RT.unshield(p1)          -- §173 倒计时里结束的（弃权 / 掉线）：无敌撤掉
        PCB.off(p1, why or "回自由活动")      -- §261 交手中断开 / 弃权直接回自由活动的也撤
        MATCH.tl, RT.info, MATCH.sp = nil, nil, nil       -- §238 开战点每场重定
        standUp(p1); standUp(puppet())
        NET.rulesEnd(p1, why or "对局结束")      -- 规则还原：ACC.restore -> STD.restore -> CFG.finish -> refill -> NET.resRestore(p1) -> DIF.restore(why or "对局结束")
        -- 1v1 不清快照（MATCH.res 等对局后照旧留着，ACC 的空闲扫描等会读它；和以前一样）。多人对局结束才清（pbz_multi 的 enter idle）
        FMATCH.idleReset()       -- res / role / hold / dead / lastTx / ready / quitArm 清掉（F4a：实现在 fornet_match.lua）
        MATCH.toast = TOAST_OF[why or ""] and { rows = TOAST_OF[why](), till = tn + TOAST_SEC } or nil
        showHud(nil)
        syncFaction(true)
        ARN.refresh(p1, "回自由活动")       -- §238 这一场的点清掉了，换回存的
        MATCH.uiSync("回自由活动")          -- §260 界面开回
        BASEHOOK.give()                    -- L3 放开对局占用
    end
end

local function startMatchNow()
    local p1 = getP1()
    if not valid(p1) then return end
    local tn = now()
    if HLFX then pcall(HLFX.clear, "新对局") end     -- §246 新对局从干净的计数开始
    if not valid(puppet()) then out("!! 对手还没生成，不能开局"); return end
    if (hpOf(p1) or 0) <= 0 and not MATCH.lock then
        out("!! 你现在是真死状态（血量 0），不能开局：等游戏复活你，或者重启游戏")
        return
    end
    if FMATCH.rulesWaiting() then   -- 定死的规则（排位）还没从服务器拿到，不开局（F1 那里也拦，这里兜底：准备后规则才丢的情况）
        out("!! %s", FMATCH.rulesWaitLog("start"))
        MATCH.ready = false
        MATCH.uiSync("排位规则没到")                     -- §260
        MATCH.toast = { rows = FMATCH.rulesWaitRows(), till = tn + TOAST_SEC }
        return
    end
    if not WBAN.gate(tn) then wireUpdate(); return end     -- §180 自己 / 对方装着禁用武器、影之武装 → 不开局
    local loc = try("arena loc", function() return p1:K2_GetActorLocation() end)
    local rot = try("arena rot", function() return p1:K2_GetActorRotation() end)
    if not (loc and rot) then return end
    MATCH.role, MATCH.round, MATCH.me, MATCH.op = "host", 1, 0, 0
    MATCH.toWin = NET.toWin()     -- v0.26.3 局数开局时定下，对局中改设置不影响这一局
    NET.rulesSnapshot()           -- §291 伤害倍率、可格挡、开关、开局资源等开局时定下
    MATCH.id = (MATCH.id or 0) + 1
    do local lk = FMATCH.lockedBy(); if lk and lk.rules() and lk.startLog then out("%s", lk.startLog(false)) end end     -- 定死规则（排位）：用的是哪份
    if MATCH.dmPct ~= 100 then out("伤害倍率 %d%%（这一局）", MATCH.dmPct) end
    out("红蓝光反击：%s；武器平衡：%s；血瓶：%s；开局精纯杀气 %d（获取 %d%%）、暗源 %d、%s（这一局）", MATCH.flags.ctr and "开" or "关",
        MATCH.flags.bal and "开" or "关", MATCH.flags.med and "开" or "关", MATCH.res.ult0, MATCH.res.ultx, MATCH.res.sp0, NET.resText("resm", MATCH.res.resm)[1])
    local saved, myMap = fileReadKV(ARENA_FILE), mapName(p1)
    local cx, cy, cz, cyaw = saved and tonumber(saved.x), saved and tonumber(saved.y), saved and tonumber(saved.z),
        saved and tonumber(saved.yaw)
    if cx and cy and cz and cyaw and saved.map == myMap then
        -- 存的是场地中心；setArena 要的是"主机出生点"（中心往回 SPAWN_D）
        local r = math.rad(cyaw)
        setArena(cx - math.cos(r) * SPAWN_D, cy - math.sin(r) * SPAWN_D, cz, cyaw)
        out("== 发起对局 #%d（先赢 %d 回合），用 F2 存的场地：中心 (%.0f, %.0f) ==", MATCH.id, MATCH.toWin, cx, cy)
        MATCH.sp = ARN.decode(saved.sp)       -- §238 F2 时检查过的开战点；旧的 arena.txt 没有就现查
        if not MATCH.sp then
            local why
            MATCH.sp, why = ARN.check(p1, cx, cy, cz, cyaw)
            if not MATCH.sp then out("!! 开战点：存的场地放不下两个点（%s），这一场真人对战不强制归位", tostring(why and why[1])) end
        end
    else
        setArena(loc.X, loc.Y, loc.Z, rot.Yaw)
        out("== 发起对局 #%d（先赢 %d 回合）：%s，场地中心在你正前方 %.0f ==", MATCH.id, MATCH.toWin,
            saved and ("存的场地在别的地图 " .. tostring(saved.map)) or "没有用 F2 存过场地", SPAWN_D)
        local why
        MATCH.sp, why = ARN.check(p1, MATCH.center.X, MATCH.center.Y, loc.Z, rot.Yaw)     -- §238 现查
        if not MATCH.sp then out("!! 开战点：你面前放不下两个点（%s），这一场真人对战不强制归位", tostring(why and why[1])) end
    end
    if MATCH.sp then out("开战点：两人各离中心 %.0f 米（蓝 = 主机，橙 = 客机）", MATCH.sp.d / 100.0) end
    textActor(p1)
    enter(p1, "cd", tn)
    wireUpdate()
end

-- §180 禁用武器 / 影之武装的开局关卡（WBAN 段在房间设置那里）。屏幕提示 = 一条橙字 + 一行灰字
function WBAN.toast(msg, tn)
    MATCH.toast = { rows = { { c = T(msg[1], msg[2]), col = COL_ORANGE, size = 1.3 },
                             { c = T("房间规则禁用以下武器 / 影之武装", "BANNED BY THE ROOM RULES (PANEL -> ROOM SETTINGS)"), col = COL_GRAY } },
                    till = tn + TOAST_SEC }
end
-- 主机开局前（F1 准备、startMatchNow——两边都准备好的自动开局也走它）：先查自己，再复核对方状态包的 wpn= / edg=（以主机为准，
-- 不只靠对方自己查）。不通过 → 主机取消准备、屏幕提示，经可靠事件 wban 告诉客机（客机取消准备并提示）。返回 true = 可以开
function WBAN.gate(tn)
    local msg, k, h = WBAN.selfCheck()
    local code = "host"
    if not msg then
        msg, code, k, h = WBAN.peerCheck(NET.rnm and WORDS and WORDS.mask(NET.rnm) or NET.rnm)
    end
    if not msg then return true end
    out("!! 不能开局：%s", msg[1])
    MATCH.ready = false
    MATCH.uiSync("禁用武器不开局")                     -- §260
    WBAN.toast(msg, tn)
    -- 给客机：wban <原因> <名单键> <中文名>|<英文名>（原因 host = 主机自己装着、hit = 你装着、none = 主机收不到你的配装）
    if code ~= "old" and (MATCH.session and MATCH.session.role) ~= "client" and tn - NET.lastRecvAt <= 1.0 then
        REL.send("wban", string.format("%s %s %s|%s", code, k or "-", h and h[1] or "-", h and h[2] or "-"))
    end
    return false
end

-- §291 多人对局开局前复核：主机自己 + 所有参战者
function WBAN.gateMulti(parts, getSide, getName, skipSelf)
    -- §307 skipSelf：对决里房主只当观众时不查房主自己（他不上场），只查传进来的选手
    local msg, k, h
    if not skipSelf then msg, k, h = WBAN.selfCheck() end
    if msg then
        out("!! 不能开局：%s", msg[1])
        return false, msg[1]
    end
    for pid in pairs(parts or {}) do
        local myId = (BASEHOOK.mp and BASEHOOK.mp.myPid and BASEHOOK.mp.myPid()) or 1
        -- 多人房的本地 AI 不查（同 1v1 的 WBAN.peerCheck）：它不报装备，会被当成旧版本，房里有 AI 就一直开不了局（12-22 双开）
        local isAi = BASEHOOK.mp and BASEHOOK.mp.isAiPid and BASEHOOK.mp.isAiPid(pid)
        if pid ~= myId and not isAi then
            local s = getSide and getSide(pid)
            local peerName = (getName and getName(pid)) or (s and s.nick) or (pid .. " 号")
            local wpnList = s and s.wpn and WBAN.parse(s.wpn)
            local edgList = s and s.edg and WBAN.parse(s.edg)
            local lists = { wpnban = wpnList, edgeban = edgList }
            for _, kind in ipairs(WBAN.KINDS) do
                local ban = WBAN.of(kind)
                if ban ~= "-" then
                    local kn = WBAN.KIND_NAME[kind]
                    local l = lists[kind]
                    if l == nil then
                        local m = string.format("%s 版本过低，无法核对%s（房间禁用部分%s），无法开局", peerName, kn[1], kn[1])
                        out("!! 不能开局：%s", m)
                        return false, m
                    end
                    if l == false then
                        local m = string.format("%s 的%s信息缺失（房间禁用部分%s），无法开局", peerName, kn[1], kn[1])
                        out("!! 不能开局：%s", m)
                        return false, m
                    end
                    local hit = WBAN.hitsOf(kind, l, ban)
                    if hit then
                        local m = string.format("%s 携带禁用%s %s，更换后方可开局", peerName, kn[1], hit[1])
                        out("!! 不能开局：%s", m)
                        return false, m
                    end
                end
            end
        end
    end
    return true
end

-- ============================================================ §210 规则指纹（用户 11-10："之前 30.2 没拿到 30.3 服务器配置……这种能做保底方案么"
-- → 选了"规则指纹 + 表版本号"）。11-09 服务器排位规则加了 std=1 / acc=1，0.30.2 不认就跳过，和 0.30.3 对打时两边按不同数值打、谁也看不出来。
-- 新字段旧版不认 = 悄悄跳过，这是根子；这里不靠"记得改最低版本"，而是比"两边这一场实际用上的规则"：
--   每场第 1 回合倒计时（MATCH.* 和数值表都定下以后）把局数 / 伤害 / 可格挡 / 时限 / 各开关 / 开局资源 / 饰品 / 禁用名单 /
--   这一场用的数值表哈希拼成一串（RFP.text），算个短指纹。状态包发 rfp=<局号>:<指纹>，可靠事件 rfpx 发整串一次（对不上时说清哪项不一样）。
--   对方指纹不一样 → 横幅写哪几项不一样；对方 RFP.WAIT 秒还没发指纹（旧版本）→ 横幅写"对方版本旧"。普通房间只提示不拦（v0.25.0 用户定）。
--   武林盟主：联机程序把我的指纹报给服务器（RFP），服务器自己比两边的——指纹在开局那一刻就报了，打输了再改也没用；
--   对不上 → 这一场不计分（服务器配置 rfp=check：两边都报了才比；rfp=require：没报的（旧版）也不计分；rfp=off：不管）。
-- 以后新加"影响数值的房间规则 / 排位规则"，要把它加进 RFP.text（或放进 MATCH.flags / MATCH.res，那两张表整张都进），不然新旧版本对打又看不出来
RFP = FMATCH.RFP     -- F4a（docs/FORNET_SPLIT.md）：§210 规则指纹的实现在 fornet_match.lua（NAME 表在装模块时给；横幅颜色由 FMATCH.COL.RED）
REL.on.rfpx = function(rest) RFP.onText(rest) end        -- §210 对方这一场的规则整串（对不上时说清哪项）

REL.on.wban = function(rest)       -- §180 客机：主机复核没通过（结果以主机为准）
    local code, k, zh, en = rest:match("^(%S+)%s+(%S+)%s+(.-)|(.*)$")
    local kn = WBAN.KIND_NAME[k or ""] or WBAN.KIND_NAME.wpnban
    local msg
    if code == "hit" then
        msg = { "禁用" .. kn[1] .. " " .. zh .. " · 请更换", "BANNED " .. kn[2] .. ": " .. en .. " · SWAP IT" }
    elseif code == "host" then
        msg = { "房主携带禁用" .. kn[1] .. " " .. zh .. "，等待房主更换", "THE HOST HAS A BANNED " .. kn[2] .. " (" .. en .. ")" }
    else
        msg = { "房主未收到你的" .. kn[1] .. "信息，无法开局", "THE HOST CAN'T SEE YOUR " .. kn[2] .. "S - CAN'T START" }
    end
    out("!! 主机拒绝开局：%s", msg[1])
    MATCH.ready = false
    MATCH.uiSync("主机拒绝开局")                     -- §260
    WBAN.toast(msg, now())
    wireUpdate()
end

-- v0.13.1：联机会话（旁车 / 联机窗口写 net/session.txt：role=host|client，connected=0|1，peer=…）。
-- 没有这个文件（幽灵测试）时按主机处理
local SESSION_FILE = NET_DIR .. "/session.txt"
local sessionRole = FMATCH.sessionRole     -- F4a：实现在 fornet_match.lua（MATCH.session 的 matchhost / role）

return SPAWN_D, DEAD_HP, LOST_SEC, ARENA_FILE, savedByBreakRegen, refill, lockSelf, unlockSelf, fallDown, holdStep, refillPotions, SAFE, safePlace, setArena, LANG, langPoll, T, textActor, COL_LABEL, COL_WHITE, COL_GRAY, COL_GREEN, COL_RED, COL_ORANGE, HUD, HUD_PX, HUD_ROWS, HUD_Y, hudLog, showHud, umgColor, umgRoot, umgSet, placeText, placeTextFrame, FRIEND, syncFaction, PP, QUIT_SEC, matchRows, TOAST_SEC, TOAST_OF, wireUpdate, enter, startMatchNow, SESSION_FILE, sessionRole
end
