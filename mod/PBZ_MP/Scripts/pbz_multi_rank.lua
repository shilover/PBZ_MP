-- pbz_multi_rank.lua —— 从 pbz_multi.lua 原样搬出来的一段：排名提示 / §336 倒地关输入与护体 / 改属性（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__, out, ST, G, valid, rawProp, now = P__.ctx, P__.BOX__, P__.out, P__.ST, P__.G, P__.valid, P__.rawProp, P__.now
local getP1, getP1PC, FX_BLUE, FX_ORANGE, T, RULE, updatePuppetFactions, hostTakeBuff = P__.getP1, P__.getP1PC, P__.FX_BLUE, P__.FX_ORANGE, P__.T, P__.RULE, P__.updatePuppetFactions, P__.hostTakeBuff
local onBuffPicked, clearAllBuffFx, updateBuffFx, restoreSpeed, inMatch, myPid, nameOf, isHost = P__.onBuffPicked, P__.clearAllBuffFx, P__.updateBuffFx, P__.restoreSpeed, P__.inMatch, P__.myPid, P__.nameOf, P__.isHost
local part, hostPid, checkHostChange, enter, MP, MODEX, loc, NETP = P__.part, P__.hostPid, P__.checkHostChange, P__.enter, P__.MP, P__.MODEX, P__.loc, P__.NETP
local aiSpotFromPlan, nfErr, ST_NAME, ses, watchingMe, mpUiSync, hasLocalAi, syncAiCmd = P__.aiSpotFromPlan, P__.nfErr, P__.ST_NAME, P__.ses, P__.watchingMe, P__.mpUiSync, P__.hasLocalAi, P__.syncAiCmd
local notifyMpTag, renameBars, specStart, specStop, getHpRatio = P__.notifyMpTag, P__.renameBars, P__.specStart, P__.specStop, P__.getHpRatio
-- ---- 排名提示（多行）
local function showRank()
    local rows = {}
    if MP.teamsOn(RULE.teams) then
        local myTm = (RULE.teamOf and RULE.teamOf[myPid()]) or 1
        local winTm = (RULE.rank and #RULE.rank > 0 and RULE.teamOf and RULE.teamOf[RULE.rank[1]]) or 1
        local titleMsg
        if RULE.mode == "score" then
            local k = MP.teamCount(RULE.teams)
            local ts = {}
            for t = 1, k do ts[t] = 0 end
            if RULE.teamOf then
                for pid, tm in pairs(RULE.teamOf) do
                    local st = RULE.stats and RULE.stats[pid]
                    local diff = st and ((st.k or 0) - (st.d or 0)) or 0
                    ts[tm] = (ts[tm] or 0) + diff
                end
            end
            local tmWon = (winTm == myTm)
            local parts_ = {}
            for t = 1, k do parts_[#parts_ + 1] = string.format(T("%d 队 %d 分", "TEAM %d: %d"), t, ts[t] or 0) end
            local head = tmWon and T("我方获胜", "YOUR TEAM WON") or T("我方落败", "YOUR TEAM LOST")
            if not part(myPid()) then head = string.format(T("%d 队胜", "TEAM %d WON"), winTm) end      -- §318 观众
            titleMsg = string.format("%s（%s）", head, table.concat(parts_, k == 2 and T(" vs ", " VS ") or " · "))
        else
            local tmWon = (winTm == myTm)
            titleMsg = tmWon and T("我方获胜", "YOUR TEAM WON") or T("我方落败", "YOUR TEAM LOST")
            if not part(myPid()) then titleMsg = string.format(T("%d 队胜", "TEAM %d WON"), winTm) end    -- §318 观众
        end
        rows[#rows + 1] = { titleMsg, "title" }
    else
        rows[#rows + 1] = { T("本局结束", "MATCH ENDED"), "title" }
    end

    -- 11-15 用户截图"这个优化下"：两队时每行标 [我队] / [对方]（以前看不出谁是哪队）；行缩短（名次写成 1. 2.、去掉"差"字）、人多时字变小
    local n = #RULE.rank
    local rowSize = n > 8 and 0.7 or n > 4 and 0.8 or 0.9
    local myTm = MP.teamsOn(RULE.teams) and RULE.teamOf and (RULE.teamOf[myPid()] or 1) or nil
    for i, pid in ipairs(RULE.rank) do
        local st = (RULE.stats and RULE.stats[pid]) or { k = 0, d = 0 }
        local k, d = st.k or 0, st.d or 0
        local diff = k - d
        local diffStr = diff >= 0 and ("+" .. diff) or tostring(diff)
        local hpPct = math.floor(getHpRatio(pid) * 100 + 0.5)
        local lab = (i == 1 and not MP.teamsOn(RULE.teams)) and T("1.（获胜）", "1. (WINNER)") or (i .. ".")
        local tm = ""
        if myTm then tm = ((RULE.teamOf[pid] or 2) == myTm) and T("[我队] ", "[MY TEAM] ") or T("[对方] ", "[ENEMY] ") end
        local rowText = string.format(T("%s %s%s   击败 %d  阵亡 %d  %s   生命 %d%%", "%s %s%s   K %d  D %d  %s   HP %d%%"),
            lab, tm, nameOf(pid), k, d, diffStr, hpPct)
        rows[#rows + 1] = { rowText, pid == myPid() and "me" or "row", rowSize }
    end

    if ctx.toast then ctx.toast(rows, RULE.ENDS) elseif ctx.notice then ctx.notice(rows[1][1], rows[2] and rows[2][1] or "", RULE.ENDS) end
    local t = {}
    for i, pid in ipairs(RULE.rank) do t[#t + 1] = i .. "." .. nameOf(pid) end
    out("多人对局结束（局号 %d）：%s", RULE.mid, table.concat(t, "  "))
end

-- §336 倒地到复活这段关输入（以前倒地后还能出招、打出的伤害照算：用户 11-15 22:20:51 倒地后连放黑魔伤 A / AA 到复活）
local function downLock(on, why)
    if (on and RULE.downLocked) or (not on and not RULE.downLocked) then return end
    if on and ctx.uiBusy and ctx.uiBusy() then return end      -- 面板开着：输入本来就不进游戏
    local ok, err = false, "没有 gameInputBlock"
    if G.gameInputBlock then ok, err = G.gameInputBlock(on) end
    -- 12-01：开回失败（换世界加载中没有玩家控制器）时留着"关着"的记号，下次开回（救起 / 复活）再试；
    -- 以前这里直接清掉，庞镇复活传送加载时被"对局收尾"清了记号，站起后输入一直是"只给界面"，人动不了
    if on then RULE.downLocked = ok and true or nil
    elseif ok then RULE.downLocked = nil end
    out("多人对局：%s输入（%s）%s", on and "关" or "开回", why or "-", ok and "" or ("：!! " .. tostring(err)))
end
MP._downLock = downLock

-- §336 护体改成真减伤：10 秒内把自己的承伤倍率 TakenReductionMultiplier_Physical / _Elemental 乘 0.5，到时间 / 对局收尾写回
-- （以前是挨打后退一半血：一刀致死的挡不住，300% 伤害下几乎感觉不到——用户 11-15）
MP.ARMOR_ATTRS = { "TakenReductionMultiplier_Physical", "TakenReductionMultiplier_Elemental" }
local function armorSet(on)
    local p1 = getP1()
    if not valid(p1) then RULE.armorOrig = nil; return end
    local done = {}
    if on then
        RULE.armorOrig = RULE.armorOrig or {}
        for _, a in ipairs(MP.ARMOR_ATTRS) do
            local cur = G.attrOf and G.attrOf(p1, a)
            if cur then
                if RULE.armorOrig[a] == nil then RULE.armorOrig[a] = cur end
                local v = RULE.armorOrig[a] * 0.5
                if G.setAttr then pcall(G.setAttr, p1, a, v) end
                done[#done + 1] = string.format("%s %.2f→%.2f（读回 %s）", a:gsub("TakenReductionMultiplier_", ""), RULE.armorOrig[a], v, tostring(G.attrOf(p1, a)))
            end
        end
    elseif RULE.armorOrig then
        for a, v in pairs(RULE.armorOrig) do
            if G.setAttr then pcall(G.setAttr, p1, a, v) end
            done[#done + 1] = string.format("%s 写回 %.2f", a:gsub("TakenReductionMultiplier_", ""), v)
        end
        RULE.armorOrig = nil
    end
    if #done > 0 then out("多人：护体%s：%s", on and "生效" or "结束", table.concat(done, "；")) end
end
MP._armorSet = armorSet

restoreSpeed = function()
    downLock(false, "对局收尾")
    if RULE.armorOrig then armorSet(false) end
    if RULE.hasteTill or RULE.origSpeed then
        local p1 = getP1()
        if valid(p1) then
            local cm = rawProp(p1, "CharacterMovement")
            if valid(cm) and RULE.origSpeed then
                pcall(function() cm.MaxWalkSpeed = RULE.origSpeed end)
            end
        end
        RULE.hasteTill, RULE.origSpeed = nil, nil
    end
end

clearAllBuffFx = function()
    if RULE.myBuffFx then
        for _, entry in pairs(RULE.myBuffFx) do
            if entry and valid(entry.comp) and G.destroyComps then
                G.destroyComps({ entry.comp })
            end
            if entry and entry.tag and G.nameTagRemove then G.nameTagRemove(entry.tag) end
        end
        RULE.myBuffFx = {}
    end
end

updateBuffFx = function(newBuffs)
    local p1 = getP1()
    RULE.myBuffFx = RULE.myBuffFx or {}
    local newSet = {}
    for _, b in ipairs(newBuffs or {}) do
        newSet[b.id] = b
    end
    for bid, entry in pairs(RULE.myBuffFx) do
        if not newSet[bid] then
            if entry and valid(entry.comp) and G.destroyComps then
                G.destroyComps({ entry.comp })
            end
            if entry and entry.tag and G.nameTagRemove then G.nameTagRemove(entry.tag) end
            RULE.myBuffFx[bid] = nil
        end
    end
    for _, b in ipairs(newBuffs or {}) do
        if not RULE.myBuffFx[b.id] then
            local path = b.kind == "heal" and FX_BLUE or FX_ORANGE
            local comp = nil
            if G.spawnFxAt then
                comp = G.spawnFxAt(p1, path, { X = b.x, Y = b.y, Z = b.z }, 1.0)
            end
            -- 11-15 用户："地上的道具不太明显"：光柱上加文字标签（借头顶名字那套 UMG 投影，MP.placeTags 每帧摆）
            local tag = nil
            local pc = getP1PC and getP1PC() or nil
            if G.nameTagNew and valid(pc) then
                tag = G.nameTagNew(pc, false)
                local nm = MP.BUFF_LABEL and MP.BUFF_LABEL[b.kind]
                if tag and G.nameTagSet then G.nameTagSet(tag, nm and T(nm[1], nm[2]) or T("道具", "ITEM")) end
                if tag and G.nameTagStyle then G.nameTagStyle(tag, 30, MP.BUFF_COL[b.kind]) end     -- 11-15 实测：白色小字不醒目，放大 + 按种类上色
            end
            RULE.myBuffFx[b.id] = { comp = comp, kind = b.kind, x = b.x, y = b.y, z = b.z, tag = tag, pc = pc }
        end
        RULE.knownBuffKinds = RULE.knownBuffKinds or {}
        RULE.knownBuffKinds[b.id] = b.kind
    end
end

-- 11-15 用户："获得过一次加血道具，似乎没生效"：日志里血其实加上了（433.9 → 1668.1），但直接写 Health 屏幕血条不刷新（§231 同一个坑）。
-- 改我自己的属性先走游戏的改属性函数（G.attrModSet → ModifyCharacterAttributeValue，ASC 广播 → HUD 刷新），不行再直接写；换路时记一行
local function myAttrSet(p1, attr, v)
    local ok, msg = false, "没有 attrModSet"
    if G.attrModSet then
        local okC, r1, r2 = pcall(G.attrModSet, p1, attr, v)
        if okC then ok, msg = r1, r2 else msg = tostring(r1) end
    end
    if not ok then G.setAttr(p1, attr, v) end
    local way = ok and "改属性函数" or "直接写"
    MP.attrWay = MP.attrWay or {}
    if MP.attrWay[attr] ~= way then MP.attrWay[attr] = way; out("多人：改我的 %s 走%s（%s）", attr, way, tostring(msg)) end
end

MP.BUFF_LABEL = { heal = { "＋ 回血", "+ HEAL" }, shachi = { "＋ 杀气", "+ SHACHI" }, armor = { "护体", "ARMOR" }, haste = { "疾行", "HASTE" } }
MP.BUFF_TAG_UP = 160.0      -- 标签离地高度（光柱中段）
MP.BUFF_COL = { heal = { R = 0.35, G = 1.0, B = 0.45 }, shachi = { R = 1.0, G = 0.6, B = 0.2 }, armor = { R = 0.45, G = 0.75, B = 1.0 }, haste = { R = 1.0, G = 0.9, B = 0.3 } }
local BUFF_NAMES = {
    heal = { zh = "回血", en = "HEAL" },
    shachi = { zh = "杀气", en = "SHACHI" },
    armor = { zh = "护体（10 秒）", en = "ARMOR (10S)" },
    haste = { zh = "疾行（10 秒）", en = "HASTE (10S)" },
}

onBuffPicked = function(bid, taker, tn)
    if RULE.pickId == bid then
        RULE.pickId, RULE.pickTill = nil, nil
    end
    local kind = (RULE.knownBuffKinds and RULE.knownBuffKinds[bid]) or "heal"
    local bInfo = BUFF_NAMES[kind] or BUFF_NAMES.heal
    local bName = T(bInfo.zh, bInfo.en)
    local p1 = getP1()
    if taker == myPid() then
        if ctx.notice then ctx.notice(string.format(T("你拾取了 %s", "YOU PICKED UP %s"), bName), "", 2.0) end
        out("多人：你捡到 %s", bName)
        if valid(p1) then
            if kind == "heal" then
                local hp, mx = G.hpOf(p1), G.attrOf(p1, "Health_Max")
                if hp and mx then myAttrSet(p1, "Health", math.min(mx, hp + mx * 0.4)) end
            elseif kind == "shachi" then
                local sm = G.attrOf(p1, "Shachi_Max")
                if sm then myAttrSet(p1, "Shachi", sm) end
            elseif kind == "armor" then
                RULE.armorTill = tn + 10.0
                armorSet(true)
            elseif kind == "haste" then
                local cm = rawProp(p1, "CharacterMovement")
                if valid(cm) then
                    if not RULE.hasteTill then
                        RULE.origSpeed = tonumber(rawProp(cm, "MaxWalkSpeed")) or 600.0
                    end
                    pcall(function() cm.MaxWalkSpeed = (RULE.origSpeed or 600.0) * 1.3 end)
                    RULE.hasteTill = tn + 10.0
                    -- §336 读回核对（以前没核对，用户说"没感觉"）；1 秒后再记一次实际跑动速度，看游戏认不认这个值
                    out("多人：疾行 MaxWalkSpeed %.0f → 写 %.0f，读回 %s", RULE.origSpeed or 0, (RULE.origSpeed or 600.0) * 1.3, tostring(rawProp(cm, "MaxWalkSpeed")))
                    RULE.hasteProbeAt = tn + 1.0
                end
            end
        end
    else
        local takerName = nameOf(taker)
        if ctx.notice then ctx.notice(string.format(T("%s 拾取了 %s", "%s PICKED UP %s"), takerName, bName), "", 2.0) end
        out("多人：%s 捡到 %s", takerName, bName)
    end
end

hostTakeBuff = function(bid, taker, tn)
    if not part(taker) then return end
    if taker == myPid() then
        if RULE.my ~= 0 then return end
    else
        local s = NETP.side[taker]
        if not s or (s.pst or 0) ~= 0 or s.fallen then return end
    end
    local foundIdx = nil
    for idx, b in ipairs(RULE.buffsOnField or {}) do
        if b.id == bid then foundIdx = idx; break end
    end
    if not foundIdx then return end
    table.remove(RULE.buffsOnField, foundIdx)
    RULE.lastPickedItem = { id = bid, taker = taker }
    onBuffPicked(bid, taker, tn)
    updateBuffFx(RULE.buffsOnField)
end

-- 回到正常状态（开局倒计时 / 一局结束后）
local function restoreAll()
    specStop()
    restoreSpeed()
    clearAllBuffFx()
    RULE.deaths, RULE.my, RULE.downAt, RULE.invulnTill = 0, 0, nil, 0
    RULE.downHeld, RULE.reviveFrac = nil, nil
    RULE.killer = 0
    RULE.lastHitBy, RULE.lastHitAt = nil, nil
    RULE.lastHitHow, RULE.killerHow = nil, nil
    RULE.protTill, RULE.leashTill, RULE.leashAt = nil, nil, 0
    RULE.lastHp = nil
    RULE.armorTill, RULE.hasteTill, RULE.origSpeed = nil, nil, nil
    RULE.siegeActive = false
    RULE.siegeTill, RULE.siegeCdTill = nil, nil
    RULE.recentHits = {}
    RULE.buffsOnField = {}
    RULE.pickId, RULE.pickTill = nil, nil
    RULE.koVictim, RULE.koTill = nil, nil
    RULE.lastPickedItem = nil
    RULE.mtd = {}
    RULE.mta, RULE.mtaSeg = {}, {}     -- §335
    RULE.aiState = {}
    local p1 = getP1()
    if valid(p1) then G.standUp(p1); G.refill(p1) end
    for _, s in pairs(NETP.side) do
        if s.fallen then s.fallen = false; G.standUp(s.pup) end
        s.pst, s.pdeaths, s.lastMpkDeaths = 0, 0, 0
        s.aiTrackedHp, s.aiContactAt = nil, nil
    end
    updatePuppetFactions()
end

local function calcArenaSpawn(cx, cy, cz, radius, idx, total)
    total = (total and total > 0) and total or 1
    idx = (idx and idx >= 1) and idx or 1
    radius = tonumber(radius) or 400.0
    cx, cy, cz = tonumber(cx) or 0.0, tonumber(cy) or 0.0, tonumber(cz) or 0.0
    local angle = (idx - 1) * (2 * math.pi / total)
    local px = cx + radius * math.cos(angle)
    local py = cy + radius * math.sin(angle)
    local pz = cz
    local rad = (math.atan2 or math.atan)(cy - py, cx - px)
    local yaw = math.deg(rad)
    yaw = (yaw + 180) % 360 - 180
    return { X = px, Y = py, Z = pz, x = px, y = py, z = pz }, yaw
end

-- §306 T2：房主开局用的场地。存过场地就用（半径至少 4 米、基准朝向统一 0）；没有就用房主当前位置当中心
-- （半径 6 米、基准朝向 = 房主朝向），这样任何图都总有固定开战点，客机按广播的 mpa/mpay 算出来的点和房主一致。
function MP.buildArena()
    local a = ctx.getArena and ctx.getArena() or nil
    if a and a.cx and a.cy and a.cz then
        return { cx = tonumber(a.cx) or 0.0, cy = tonumber(a.cy) or 0.0, cz = tonumber(a.cz) or 0.0,
                 radius = math.max(tonumber(a.radius) or 400.0, 400.0), yaw = 0.0, auto = false }
    end
    local p1 = getP1()
    local l = valid(p1) and loc(p1) or nil
    if not l then return nil end
    local yaw = 0.0
    if G.yawOf then
        local ok, y = pcall(G.yawOf, p1)
        if ok and tonumber(y) then yaw = tonumber(y) end
    end
    return { cx = l.X, cy = l.Y, cz = l.Z, radius = 600.0, yaw = yaw, auto = true }
end

-- §364 倒计时开始：自己和每个替身还在放的招式技能取消（开打前放的大招第二段带进交手，用户 11-16 偃月刀大招）
function MP.cancelAllMoves(why)
    local list = { { getP1(), "自己" } }
    for pid, s in pairs(NETP.side) do list[#list + 1] = { s.pup, "替身 " .. tostring(pid) } end
    for _, w in ipairs(list) do
        if valid(w[1]) then
            local okC, gone = pcall(G.cancelMoves, w[1])
            if okC and gone and #gone > 0 then out("§364 %s：取消%s还在放的招 %s", why, w[2], table.concat(gone, ",")) end
            -- §533.1 同旧版倒计时（base_match §425.7）：每个替身接上输入组件 + 技能输入组件的控制器，游戏才给它开张力会话，
            -- 挨打方判精防 / 普防能按游戏自己记的结果（BLK.gameKind），不只靠杀气兜底
            if w[1] ~= list[1][1] and ctx.tenAttach then
                local okT, msgT = pcall(ctx.tenAttach, w[1])
                if msgT then out("§533.1 %s：给%s接输入：%s", why, w[2], okT and tostring(msgT) or ("出错 " .. tostring(msgT))) end
            end
        end
    end
end

enter = function(st, tn, why)
    local was = RULE.st
    if isHost() and (st == "idle" or st == "cd") and st ~= was then MP.RDY.seq = MP.RDY.seq + 1 end      -- 12-01 准备作废
    RULE.st, RULE.at = st, tn
    mpUiSync("多人 " .. tostring(st))          -- §260 只在状态迁移上同步（uiSync 自己幂等）
    if st == "cd" then
        MP.cancelAllMoves("多人倒计时")       -- §364
        if ctx.onMatchEnd and RULE.matchStarted then
            ctx.onMatchEnd(RULE.activeMid or RULE.mid, "重新开始")
            RULE.matchStarted = false
            RULE.activeMid = nil
        end
        if ctx.onMatchStart and not RULE.matchStarted then
            RULE.matchStarted = true
            RULE.activeMid = RULE.mid
            ctx.onMatchStart(RULE.mid)
        end

        restoreAll()
        RULE.outOrder, RULE.rank, RULE.warned = {}, {}, {}
        RULE.leftSet = {}      -- §334.1 对局中离开 / 掉线的人

        if ctx.rulesSnapshot then ctx.rulesSnapshot() end

        -- §306 T2：房主在这一刻定开战点（没存场地 = 房主当前位置），客机用主机包里的 mpa/mpay
        if isHost() then RULE.arena = MP.buildArena() end
        local spawnPlan = nil
        if RULE.arena then
            local ps = {}
            for pid in pairs(RULE.parts) do ps[#ps + 1] = pid end
            table.sort(ps)
            spawnPlan = MP.spawnPlan(RULE.arena, ps, MP.teamsOn(RULE.teams) and RULE.teamOf or nil, MP.teamCount(RULE.teams))
            -- 扩展玩法自己的出生点（比如庞镇生存每人一个钟点），不用圆周开战点
            local xs = MODEX.of()
            if xs and xs.spawnPlan then spawnPlan = xs.spawnPlan(ps) end
        end
        if isHost() then
            RULE.aiState = {}
            for pid in pairs(RULE.parts) do
                if MP.isAiPid(pid) then
                    RULE.aiGen = (RULE.aiGen or 0) + 1
                    local fallback = RULE.arena and { X = RULE.arena.cx, Y = RULE.arena.cy, Z = RULE.arena.cz, yaw = RULE.arena.yaw or 0.0 }
                    local pt = aiSpotFromPlan(spawnPlan and spawnPlan[pid], fallback)
                    RULE.aiState[pid] = { st = "cd", gen = RULE.aiGen, x = pt.X, y = pt.Y, z = pt.Z, yaw = pt.yaw }
                end
            end
        end
        if not MODEX.flag("selfPlace") and RULE.arena and spawnPlan and part(myPid()) then
            local target = spawnPlan[myPid()]
            local p1 = getP1()
            if target and valid(p1) and ctx.safePlace then
                local anchor = { X = RULE.arena.cx, Y = RULE.arena.cy, Z = RULE.arena.cz + 20.0 }
                local yaw = tonumber(target.yaw) or 0.0
                ctx.safePlace(p1, target, anchor, yaw, "多人对局开战归位")
                if ctx.setYaw then ctx.setYaw(p1, yaw) end
                if ctx.setControlRotation then ctx.setControlRotation(-10.0, yaw, 0.0) end
            end
            if ctx.arnLock then ctx.arnLock() end
        end
        -- §318 只看不上场 / §322 对局开始时不在参加名单里（比如倒计时里刚进房）：整局观战镜头，打完 restoreAll 收。
        -- 在别的图的人收不到房主的对局状态（feed 里先按地图挡掉），不会走到这里
        if not part(myPid()) then specStart(MP.myWatch and "watch" or "late") end

        -- §306 T4：房间名单里有、但这次没包 / 不在本图的人点名（不拦开局）
        -- 验收改：不单独弹（会被下面"X 秒后开打"那条马上盖掉），名字并进倒计时提示的第二行
        local absent, watching = {}, {}
        for _, m in ipairs(MP.members and MP.members() or {}) do
            if not RULE.parts[m.pid] then
                local ws = NETP.side[m.pid]
                if (m.pid == myPid() and MP.myWatch) or (ws and ws.watch) then watching[#watching + 1] = m.name     -- §318
                else absent[#absent + 1] = m.name end
            end
        end
        if #absent > 0 then out(MP.RDY.capFull() and "多人对局：%s 没排上名额，这局观战" or "多人对局：%s 不在这张图 / 没包，这局不参加", table.concat(absent, "、")) end

        if ctx.rulesBegin then ctx.rulesBegin("cd", "多人对局倒计时", true, tn) end
        -- 11-17 排查补齐（同对决 / 旧版 1v1 的 enter("cd")）：倒计时无敌 + 清火流星特效 / 拙壁盾、站起、补满
        if part(myPid()) and ctx.cdStart then
            local p1 = getP1()
            if valid(p1) then ctx.cdStart(p1) end
        end

        local who = {}
        for pid in pairs(RULE.parts) do who[#who + 1] = nameOf(pid) end
        local subInfo
        if RULE.mode == "score" then
            subInfo = string.format(T("%d 人 · 积分赛 · 时限 %d 秒", "%d PLAYERS · SCORE ATTACK · TIME %d S"), #who, RULE.tl)
        elseif RULE.tl >= 86400 then      -- 自己管输赢的玩法（自走棋、三阵对决）：没有命数和时限
            subInfo = string.format(T("%d 人", "%d PLAYERS"), #who)
        else
            subInfo = string.format(T("%d 人 · 每人 %d 条命 · 时限 %d 秒", "%d PLAYERS · %d LIVES · TIME %d S"), #who, RULE.lives, RULE.tl)
        end
        if #absent > 0 then
            subInfo = subInfo .. string.format(MP.RDY.capFull() and T(" · %s 观战", " · %s WATCHING") or T(" · %s 位于其他地图，不参战", " · %s NOT ON THIS MAP, SKIPPED"), table.concat(absent, "、"))
        end
        if #watching > 0 then
            subInfo = subInfo .. string.format(T(" · %s 仅观战", " · %s WATCHING"), table.concat(watching, "、"))
            out("多人对局：%s 只看不上场", table.concat(watching, "、"))
        end
        if MP.seatFull() then
            if ctx.notice then ctx.notice(MP.seatFullText(), MP.seatFullSub(), 5.0) end
        elseif ctx.notice then ctx.notice(string.format(T("多人对局 · %d 秒后开战", "STARTING IN %d S"), RULE.CD), subInfo, RULE.CD) end
    elseif st == "fight" then
        -- 中途进房可能直接收到交手状态，先锁定玩法规则再应用。
        if was ~= "cd" and ctx.rulesSnapshot then ctx.rulesSnapshot() end
        if isHost() and RULE.aiState then
            for pid, ast in pairs(RULE.aiState) do
                if part(pid) then ast.st = "fight" end
            end
        end
        if ctx.rulesBegin then ctx.rulesBegin("fight", "多人对局开打", false, tn) end
        if ctx.arnUnlock then ctx.arnUnlock("多人开打") end
        -- 11-17 排查补齐（同对决 / 旧版 1v1 的 enter("fight")）：开打清 buff / debuff、清倒计时里按下的键、收留场召唤物、
        -- 挂上"战斗中"状态（风雷剑 / 炽刃火形等要它）
        if part(myPid()) and ctx.fightStart then
            local p1 = getP1()
            if valid(p1) then ctx.fightStart(p1) end
        end
        local xf = MODEX.of()
        if xf and part(myPid()) and not watchingMe() and xf.onFight then xf.onFight(tn) end
        if xf then mpUiSync("扩展玩法开打") end
        updatePuppetFactions()
        -- §322 中途进房（第一次收到房主的对局状态就是交手中）/ 只看不上场：这局不参加，进观战镜头，不弹"开打！"
        local benchedMe = not part(myPid())
        if benchedMe then specStart(MP.myWatch and "watch" or "late") end
        -- 12-01 用户："中途可以直接参战"：可中途加入的玩法里，进来先观战几秒，等房主接纳后自动进场；写明，别让人以为只能看
        local ls = RULE.lastSeat
        if benchedMe and MODEX.flag("rejoin") and not watchingMe() and ls and ls.base == RULE.epochBase and ls.mid == RULE.mid then
            if ctx.notice then ctx.notice(T("正在重返本局", "RETURNING TO THIS MATCH"), T("房主确认后自动入场", "YOU ENTER AUTOMATICALLY ONCE THE HOST RECOGNIZES YOU"), 5.0) end
            out("%s：回到刚才退出的那一局，等房主还我名额", MP.modeTitle(RULE.mode))
        elseif benchedMe and MODEX.flag("midJoin") and not watchingMe() and not MP.seatFull() and ctx.notice then      -- 名额满了不会接纳，别写「自动入场」
            ctx.notice(T("对局进行中，正在加入", "MATCH IN PROGRESS, JOINING"), T("房主确认后自动入场", "YOU ENTER AUTOMATICALLY ONCE THE HOST ADMITS YOU"), 5.0)
            out("%s：中途进房，先观战，等房主接纳（我发 mwo=0）", MP.modeTitle(RULE.mode))
        end
        -- 12-11 用户："里武林开始的时候总能看到 开打！每人 1 条命"：扩展玩法（里武林等）的命数 / 复活按自己的规则，
        -- RULE.lives 只是占位的 1，开始提示由扩展自己发（里武林："里武林 · 开始"），这里不再弹
        if ctx.notice and not benchedMe and not xf then
            if RULE.mode == "score" then
                ctx.notice(T("开战！", "FIGHT!"), T("积分赛 · 击倒后就近复活", "SCORE ATTACK (RESPAWN NEARBY)"), 1.5)
            else
                ctx.notice(T("开战！", "FIGHT!"), string.format(T("每人 %d 条命", "%d LIVES EACH"), RULE.lives), 1.5)
            end
        end
    elseif st == "end" then
        MODEX.each("onStop", "对局结束")
        RULE.mtd = {}
        RULE.mta, RULE.mtaSeg = {}, {}     -- §335
        if isHost() and RULE.aiState then
            for _, ast in pairs(RULE.aiState) do ast.st = "idle"; ast.respawnAt = nil end
        end
        if ctx.rulesEnd then ctx.rulesEnd("多人对局结束") end
        if ctx.arnUnlock then ctx.arnUnlock("多人结束") end
        if ctx.pcbOff then ctx.pcbOff("多人对局结束") end     -- 11-17 撤"战斗中"状态
        if ctx.unshield then local p1 = getP1(); if valid(p1) then ctx.unshield(p1) end end
        if ctx.onMatchEnd and RULE.matchStarted then
            ctx.onMatchEnd(RULE.activeMid or RULE.mid, "对局结束")
            RULE.matchStarted = false
            RULE.activeMid = nil
        end
        if not MODEX.flag("noRank") then showRank() end
        restoreSpeed()
        clearAllBuffFx()
        -- §306 T3/T4：对局结束也要立刻清掉出生保护和拉回倒计时
        RULE.protTill, RULE.leashTill = nil, nil
        updatePuppetFactions()
    elseif st == "idle" then
        MODEX.each("onStop", "回自由活动")
        MODEX.setEpoch(nil)
        RULE.epochBase = nil
        if was ~= "end" and was ~= "idle" then
            if ctx.rulesEnd then ctx.rulesEnd(why or "多人对局取消/回自由活动") end
        end
        if ctx.rulesClear then ctx.rulesClear() end
        RULE.arena = nil
        if ctx.arnUnlock then ctx.arnUnlock("多人回自由活动") end
        if ctx.pcbOff then ctx.pcbOff("多人回自由活动") end     -- 11-17 撤"战斗中"状态
        if ctx.onMatchEnd and RULE.matchStarted then
            ctx.onMatchEnd(RULE.activeMid or RULE.mid, why or "对局取消")
            RULE.matchStarted = false
            RULE.activeMid = nil
        end
        restoreAll()
        RULE.parts = {}
        RULE.teamOf = {}
        RULE.teamAll = nil
        updatePuppetFactions()
        if was ~= "end" and was ~= "idle" and ctx.notice then ctx.notice(T("多人对局取消", "MATCH CANCELLED"), "", 2.0) end
    end
    renameBars()
    notifyMpTag()
    out("多人对局：%s → %s（局号 %d）", ST_NAME[was] or was, ST_NAME[st] or st, RULE.mid)
end

-- §505 接任房主沿用这间房的玩法。12-08 双开实测：对决房房主断开，接任的客机自己 mp.txt 存的是 royale →
-- DUEL.isDuel()（房主看自己的 MP.cfg.mode）是假，对决接任那支（选手房主离开判对手赢）没走，房间变成里武林、
-- 屏幕又写"单局淘汰"。客机这边知道的房间玩法：对决看 DUEL.remoteDuel、对局中看 RULE.mode、对局外看房主发的 mpmo=。
-- 只改内存，离开房间还原（mp.txt 不动），同 aiCfgHold；接任后自己在面板改了玩法就以改的为准
function MP.adoptRoomMode()
    local m
    if BOX__.DUEL and BOX__.DUEL.remoteDuel then m = "duel"
    elseif inMatch() and RULE.mode then m = RULE.mode
    else m = MP.hostIdleMode end
    if not m or m == MP.cfg.mode or not (MP.modeKnown and MP.modeKnown(m)) then return false end
    if MP.modeCfgHold == nil then MP.modeCfgHold = MP.cfg.mode end
    out("§505 接任房主：玩法沿用这间房的 %s（自己存的是 %s；只改内存，离开房间还原）", m, tostring(MP.cfg.mode))
    MP.cfg.mode = m
    return true
end

-- 12-25 接任房主沿用这间房的规则（分队 / 命数 / 时限…）：只改内存，自己存的先记下，离开房间还原；之后自己在面板改过的以改的为准
MP.RULE_KEYS = { "teams", "buffs", "siege", "lives", "tl" }
function MP.adoptRoomRules(src)
    for _, k in ipairs(MP.RULE_KEYS) do
        local v, cur = src[k], MP.cfg[k]
        if v ~= nil and v ~= cur then
            MP.ruleHold = MP.ruleHold or {}
            local o = MP.ruleHold[k]
            if o and o.now == cur then o.now = v else MP.ruleHold[k] = { mine = cur, now = v } end
            MP.cfg[k] = v
        end
    end
end
function MP.dropRoomRules()
    for k, o in pairs(MP.ruleHold or {}) do if MP.cfg[k] == o.now then MP.cfg[k] = o.mine end end
    MP.ruleHold = nil
end
-- 12-25 用户："也沿用原房主的"：玩法自己的设置（躲猫猫的类型 / 赛制 / 分边、里武林的难度 / 时长、登楼的难度 / 束缚…），钩子 roomCfg
local function modeCfgRows(m)
    local x = MODEX.defs[m or ""]
    return x and type(x.hooks) == "table" and type(x.hooks.roomCfg) == "table" and x.hooks.roomCfg or nil
end
local function cfgVal(r)
    local ok, v = pcall(r.get)
    if not ok or v == nil then return nil end
    if v == true then v = "1" elseif v == false then v = "0" elseif math.type(v) == "float" and v % 1 == 0 then v = math.floor(v) end
    v = tostring(v)
    return v:match("^[%w_]*$") and v or nil
end
function MP.modeCfgWire(m)      -- "mpmc=玩法,名字.值,名字.值"
    local rows = modeCfgRows(m)
    if not rows then return "" end
    local t = { m }
    for _, r in ipairs(rows) do local v = cfgVal(r); if v then t[#t + 1] = r[1] .. "." .. v end end
    return "mpmc=" .. table.concat(t, ",") .. "\n"
end
function MP.adoptModeCfg()
    local s = MP.hostModeCfg
    local m = s and s:match("^[%a_]+")
    local rows = m and m == MP.cfg.mode and modeCfgRows(m)
    if not rows then return false end
    local want, hold = {}, MP.modeSetHold and MP.modeSetHold.m == m and MP.modeSetHold or { m = m, v = {} }
    for k, v in s:gmatch(",([%w_]+)%.([%w_]*)") do want[k] = v end
    local before, n = {}, 0
    for _, r in ipairs(rows) do before[r[1]] = cfgVal(r) end      -- 先都记下：前一项可能连带改后一项
    for _, r in ipairs(rows) do if want[r[1]] and want[r[1]] ~= cfgVal(r) then pcall(r.set, want[r[1]]); n = n + 1 end end
    for _, r in ipairs(rows) do
        local k = r[1]
        local now_, o = cfgVal(r), hold.v[k]
        if o and o.now == before[k] then o.now = now_ elseif now_ ~= before[k] then hold.v[k] = { mine = before[k], now = now_ } end
    end
    MP.modeSetHold = hold
    if n > 0 then out("接任房主：%s 的设置沿用原房主的（%s）", m, s) end
    return n > 0
end
function MP.dropModeCfg()      -- 离开房间：自己没再改过的还原
    local hold = MP.modeSetHold
    MP.modeSetHold = nil
    local rows = hold and modeCfgRows(hold.m)
    if not rows then return end
    local back = {}
    for _, r in ipairs(rows) do local o = hold.v[r[1]]; if o and o.mine and cfgVal(r) == o.now then back[r] = o.mine end end
    for _, r in ipairs(rows) do if back[r] and cfgVal(r) ~= back[r] then pcall(r.set, back[r]) end end
end
checkHostChange = function(tn)
    MP.RDY.room()
    local curHost = hostPid()
    if MP.modeSetWant and isHost() and MP.inMp() and not inMatch() and not MODEX.busy() then      -- 对局中接任的等打完再换：这一局照原来锁定的打
        MP.modeSetWant = nil
        if MP.adoptModeCfg() then notifyMpTag() end
    end
    if not MP.inMp() then MP.roomPlayed = nil elseif inMatch() then MP.roomPlayed = RULE.mode end      -- 这间房里打过哪种玩法（RULE 里的规则才是这间房的）
    if MP.inMp() and BOX__.lastHostPid ~= nil and curHost ~= BOX__.lastHostPid and isHost() then      -- §505 先于下面按玩法发标签
        MP.adoptRoomMode()
        if MP.hostSize and not MP.isRanked() then      -- 12-25 房间几个位置也沿用
            if MP.sizeHold == nil then MP.sizeHold = MP.cfg.size end
            MP.cfg.size = MP.hostSize
            if ctx.cmd then ctx.cmd("mpsize", "n=" .. tostring(MP.cfg.size) .. "\n") end
        end
        if inMatch() then MP.modeSetWant = true else MP.adoptModeCfg() end
    end
    -- 12-08 AI 对战时开的新版等人房间转正（session aiwait=1）：这间房固定是 1v1 对决，只改内存，离开房间还原（同 §505）
    if MP.inMp() and isHost() and ses().aiwait == "1" and MP.cfg.mode ~= "duel" and MP.modeCfgHold == nil
       and MP.modeKnown and MP.modeKnown("duel") then
        MP.modeCfgHold = MP.cfg.mode
        out("AI 对战的等人房间有人进来：这间房按 1v1 对决（自己存的是 %s；只改内存，离开房间还原）", tostring(MP.cfg.mode))
        MP.cfg.mode = "duel"
    end
    -- 12-24 武林盟主房同样固定跑 1v1 对决（只改内存，离开房间还原）
    if MP.isRanked and MP.isRanked() and isHost() and MP.cfg.mode ~= "duel" and MP.modeKnown and MP.modeKnown("duel") then
        if MP.modeCfgHold == nil then MP.modeCfgHold = MP.cfg.mode end
        MP.cfg.mode = "duel"
    end
    if MP.isRanked and MP.isRanked() and isHost() and MP.sizeHold == nil then      -- 人数也按开房时的（默认 4），离开房间还原
        MP.sizeHold = MP.cfg.size
        MP.cfg.size = tonumber(ses().mpmax) and tonumber(ses().mpmax) >= 2 and tonumber(ses().mpmax) or 4
    end
    -- 12-02 用户截图：里武林房在房间列表（服务器大厅 / 局域网）显示成 [淘汰]。房间标签（mptag，m = 玩法）以前只在
    -- 已经是房主时改设置 / 对局状态变才发；开房前选的玩法（开房页 MP.setMode、mp.txt 存的）从没发过 → 联机程序按默认
    -- m=elim 挂出去（积分赛同样显示 [淘汰]；对决靠 pbz_duel 自己发所以没事）。现在：当上房主（开房 / 接任）就发一次
    if MP.inMp() and isHost() and (tonumber(myPid()) or 0) > 0 then
        if not RULE.tagSent then
            RULE.tagSent = true
            MP.takeSize()
            notifyMpTag()
            out("多人：当上房主，房间标签按玩法 %s 发一次", tostring(MP.cfg.mode))
        end
        MP.hostTend(tn)
    else
        RULE.tagSent, RULE.noHostSent = nil, nil
    end
    -- §326.3 开房后按存好的 AI 数量（net\mp.txt 的 ai=）补发一次 mpai。以前这段只在 lastHostPid 第一次赋值时跑：
    -- 游戏一启动（还没开房）就跑过了，之后开房永远不发，AI 要在面板里再点一次才进来（优化会话 14:08 服务器大厅 / 13:5x 局域网实测）。
    -- 现在：每进一个多人房、拿到编号后判一次（只有房主发）；离开房间清标记。换房主时下面那支把标记设成新房主，
    -- 新房主不补发（AI 随旧房主消失，§326 的设计）
    if not MP.inMp() then
        if MP.sizeWant then      -- 30 秒还没开成就算了，别套到下一间
            MP.sizeWant.at = MP.sizeWant.at or tn
            if tn - MP.sizeWant.at > 30 then MP.sizeWant = nil end
        end
        RULE.aiAutoSynced = nil
        MP.NEXT.reset()
        BOX__.lastHostPid = nil         -- 离开房间：下一个房间重新记房主（以前留着，下个房间房主编号不同会被当成换房主）
        if MP.aiCfgHold ~= nil then MP.cfg.ai, MP.aiCfgHold = MP.aiCfgHold, nil end     -- 接任房主时临时归零的 AI 数量还原
        if MP.sizeHold ~= nil then
            MP.cfg.size, MP.sizeHold = MP.sizeHold, nil
            if MP.sizeBeforeHeld then MP.sizeBeforeFixed, MP.sizeBeforeHeld = nil, nil end
        end
        if MP.modeCfgHold ~= nil then MP.cfg.mode, MP.modeCfgHold = MP.modeCfgHold, nil end     -- §505 接任时沿用的玩法还原
        MP.dropRoomRules()
        MP.dropModeCfg()
        MP.modeSetWant = nil
    elseif RULE.aiAutoSynced == nil and (tonumber(myPid()) or 0) > 0 then
        local want = isHost() and not (BOX__.DUEL and BOX__.DUEL.isDuel()) and (tonumber(MP.cfg.ai) or 0) > 0 and MP.cfg.mode ~= "duel"
        if not want then
            RULE.aiAutoSynced = myPid()
        elseif hasLocalAi() then      -- 联机程序还没报 hasai= 时下一次再判（不记标记）
            RULE.aiAutoSynced = myPid()
            syncAiCmd()
            out("多人：开房按设置补发 AI 数量 %s", tostring(MP.cfg.ai))
        end
    end
    if BOX__.lastHostPid == nil then
        BOX__.lastHostPid = curHost
        return
    end
    if BOX__.lastHostPid ~= nil and curHost ~= BOX__.lastHostPid then
        local prevHost = BOX__.lastHostPid
        BOX__.lastHostPid = curHost
        if MODEX.flag("epoch") and inMatch() then
            MODEX.setEpoch(isHost() and MODEX.handEpoch(RULE.modeEpoch) or nil)
            RULE.detTickAt, RULE.detTickMid = nil, nil
        end
        RULE.aiAutoSynced = curHost
        RULE.aiState = {}
        RULE.mtd = {}
        RULE.mta, RULE.mtaSeg = {}, {}     -- §335
        if isHost() then      -- 接任房主：旧房主的 AI 跟着没了，面板先显示 0；只改内存，离开房间时还原（mp.txt 里的值不动）
            if MP.aiCfgHold == nil then MP.aiCfgHold = MP.cfg.ai end
            MP.cfg.ai = 0
        end
        if BOX__.DUEL and BOX__.DUEL.isDuel() then
            BOX__.DUEL.onHostChanged(curHost, isHost(), tn, prevHost)
            return
        end
        local oldName = nameOf(prevHost)
        local hName = nameOf(curHost)

        if inMatch() then
            local stateAge = RULE.lastHostStateAt and (tn - RULE.lastHostStateAt) or 999.0
            -- 12-23：各台自己计时的玩法（里武林 / 登楼）不靠房主每秒的状态，房主崩溃 / 断网时两人房要 15 秒才接任，也照样接着打
            local canSeamless = (RULE.lastHostStateAt ~= nil) and (stateAge <= (MODEX.flag("personalClock") and 60.0 or 5.0))

            if isHost() then
                if not canSeamless then
                    enter("idle", tn)
                    local reason = (RULE.lastHostStateAt == nil) and T("未收到对局状态 · 本局取消", "NO MATCH STATE, MATCH CANCELLED") or T("对局状态已失效 · 本局取消", "MATCH STATE TOO OLD, MATCH CANCELLED")
                    local msg = string.format(T("%s 成为房主（%s）", "NEW HOST: %s (%s)"), hName, reason)
                    if ctx.notice then ctx.notice(msg, "", 2.0) end
                    out("多人对局：%s", msg)
                else
                    -- 无缝接任裁判：剩余时间按收到时刻往下扣
                    if RULE.st == "fight" then
                        RULE.at = (RULE.lastHostStateAt or tn) - (RULE.tl - (RULE.remain or RULE.tl))
                    end
                    -- 离开的前房主按出局/离开处理
                    if prevHost and prevHost > 0 then
                        if NETP.side[prevHost] then NETP.side[prevHost].pst = 2 end
                        local seen = false
                        for _, x in ipairs(RULE.outOrder) do if x == prevHost then seen = true end end
                        if not seen then RULE.outOrder[#RULE.outOrder + 1] = prevHost end
                        RULE.leftSet = RULE.leftSet or {}; RULE.leftSet[prevHost] = true
                    end
                    -- 道具 ID 顺延与刷新
                    local maxBid = 0
                    for _, b in ipairs(RULE.buffsOnField or {}) do
                        if b.id and b.id > maxBid then maxBid = b.id end
                        -- §312 实测（11-14 19:32 / 23:43）：客机从房主广播解析的道具没有 dieAt，接任后房主那段按 tn < b.dieAt 过期
                        -- → 每帧报 attempt to compare number with nil（23:43 一次 529 行）。按最长寿命补上（旧房主刷出来最多 30 秒）
                        if not b.dieAt then b.dieAt = tn + 30.0 end
                    end
                    RULE.buffGen = math.max(RULE.buffGen or 0, maxBid)
                    RULE.nextBuffAt = tn + 20.0
                    -- 沿用旧房主规则，不写进本地设置文件
                    if ctx.adoptHostRules then ctx.adoptHostRules() end
                    MP.adoptRoomRules(RULE)      -- 玩法上面 MP.adoptRoomMode 已经沿用

                    local msg = string.format(T("%s 成为房主", "NEW HOST: %s"), hName)
                    if ctx.notice then ctx.notice(msg, "", 2.0) end
                    out("多人对局：%s", msg)
                end
            else
                -- 客机端：标记离开的前房主出局
                if prevHost and prevHost > 0 then
                    if NETP.side[prevHost] then NETP.side[prevHost].pst = 2 end
                    local seen = false
                    for _, x in ipairs(RULE.outOrder) do if x == prevHost then seen = true end end
                    if not seen then RULE.outOrder[#RULE.outOrder + 1] = prevHost end
                    RULE.leftSet = RULE.leftSet or {}; RULE.leftSet[prevHost] = true
                end
                local msg = string.format(T("%s 成为房主", "NEW HOST: %s"), hName)
                if ctx.notice then ctx.notice(msg, "", 2.0) end
                out("多人对局：%s", msg)
            end
        else
            -- 对局外（idle）
            if isHost() then
                if ctx.adoptHostRules then ctx.adoptHostRules() end
                -- 12-25 用户：躲猫猫房的房主走了，接任的人那边标题和准备按钮变成单局淘汰。以前这里拿 RULE.mode 盖掉上面刚沿用的玩法，
                -- 房间里没打过的话那是默认的 elim，打过再换玩法的话是上一局的。玩法只认 MP.adoptRoomMode；别的规则这间房打过这个玩法才沿用
                if MP.roomPlayed == MP.cfg.mode then MP.adoptRoomRules(RULE) end
                if MP.hostTeams ~= nil and not MODEX.of(MP.cfg.mode) and MP.cfg.mode ~= "duel" then MP.adoptRoomRules({ teams = MP.hostTeams }) end      -- 对局外的分队房主一直在报
            end
            local msg = string.format(T("%s 成为房主", "NEW HOST: %s"), hName)
            if ctx.notice then ctx.notice(msg, "", 2.0) end
            out("多人对局：%s", msg)
            if isHost() then
                local msg2 = T("你已成为房主 · F1 开始", "YOU ARE NOW MATCH HOST, PRESS F1 TO START")
                if ctx.notice then ctx.notice(msg2, "", 3.0) end
                out("多人对局：%s", msg2)
            end
        end
    end
    BOX__.lastHostPid = curHost
end

-- 11-17 排查补齐：3 秒内按两次 F1 才算（同旧版 1v1 / 对决的认输、停止）
MP.ARM_SEC = 3.0
local function f1Arm(kind, tn)
    -- 12-08 §522 3f 基础包的"连按两次"（同下面，记在 MP.armKind / armAt）；老基础包没有 = 下面照旧
    if ctx and ctx.press2 and ctx.press2.hit then return ctx.press2.hit(MP, kind, tn, MP.ARM_SEC, "armKind", "armAt") end
    if MP.armKind == kind and MP.armAt and tn - MP.armAt <= MP.ARM_SEC then MP.armKind, MP.armAt = nil, nil; return true end
    MP.armKind, MP.armAt = kind, tn
    return false
end
local RDY = MP.RDY
local function rdyWatchMe() return watchingMe() end
function RDY.active()      -- 这间房要不要全员确认（房主看玩法标志；客机看房主 3 秒内发没发轮次）
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return false end
    if isHost() then return MODEX.flag("readyCheck", (inMatch() and RULE.st ~= "end") and RULE.mode or MP.cfg.mode) end
    return RDY.host ~= nil and now() - RDY.host.at < 3.0
end
function RDY.live() return inMatch() and RULE.st ~= "end" end
-- 12-29 用户"没按 F1 会自动开局"：准备只对这间房的这位房主算数。轮次是各台自己数的，以前房主走了由我接任时，
-- 上一局按给旧房主的准备还留着，碰巧和我自己数的轮次一样就算"已准备 1/1"，当场开局；离开房间也不清。
-- 房主换了 / 离开房间就全部作废；轮次从一个随机数起，别人（旧版客机不会清）带着上一位房主的轮次也对不上
function RDY.room()
    local key = MP.inMp() and hostPid() or 0
    if key == RDY.key then return end
    if RDY.mine then out("多人对局：房主换了 / 离开房间，之前的准备作废") end
    RDY.key, RDY.mine, RDY.peer, RDY.host, RDY.summary = key, nil, {}, nil, nil
    RDY.seq = (os.time() % 100000) * 1000 + math.random(0, 999)
end
function RDY.want()      -- 现在算数的确认
    RDY.room()
    if RDY.live() then return "c" .. tostring(RULE.mid) end
    return "s" .. tostring(isHost() and RDY.seq or (RDY.host and RDY.host.seq or 0))
end
function RDY.isMine() return RDY.mine ~= nil and RDY.mine == RDY.want() end
-- 要上场的人（还没按名额截）。开局 = 房间里不是 AI、不是只看不上场、装了这个玩法的人；取消 = 还在房间里的这局参赛者
function RDY.players()
    local list = {}
    for _, m in ipairs(MP.members()) do
        local pid = m.pid
        if not m.isAi then
            if RDY.live() then
                if RULE.parts[pid] then list[#list + 1] = pid end
            else
                local side = NETP.side[pid]
                local watch
                if m.isMe then watch = rdyWatchMe()
                else watch = (RULE.peerWatch and RULE.peerWatch[pid]) or (side and side.watch) end
                if not watch and (m.isMe or MP.peerHasMode(pid, MP.cfg.mode)) then list[#list + 1] = pid end
            end
        end
    end
    return list
end
function RDY.need()      -- 房主：要确认的人
    local list = RDY.players()
    -- 12-11 玩法给了上场名额（里武林排行榜挑战：单人 1 / 双人 2）：房主自己先占，多出来的人这局只观战、不用准备
    if not RDY.live() then
        -- 12-24 客机按房主发来的名额（mrn=）算：自己这台的玩法设置和这间房无关，以前客机会把观战的人也写成"未准备"
        local cap = RDY.hostCap()
        if cap and cap >= 1 and #list > cap then
            table.sort(list, function(a, b)
                local h = hostPid()
                if (a == h) ~= (b == h) then return a == h end
                return a < b
            end)
            local cut = {}
            for i = 1, cap do cut[i] = list[i] end
            if RDY.capNoted ~= #list then
                RDY.capNoted = #list
                out("多人对局（全员确认）：这个玩法只能 %d 人上场，房间里 %d 人，多出来的只观战", cap, #list)
            end
            list = cut
        end
    end
    return list
end
-- 下一局我不上场：开着只观战，或名额满了没排上（单人登楼 / 单人挑战里后进来的人）。这种人按 F1 没用，界面别叫他准备
function RDY.watching()
    if not RDY.active() or RDY.live() then return false end
    if rdyWatchMe() then return true end
    for _, pid in ipairs(RDY.need()) do if pid == myPid() then return false end end
    return RDY.hostCap() ~= nil      -- 名额不限却不在名单里 = 没装这个玩法之类，照旧
end
-- 正在打、我没上场，是因为名额满了（不是开着仅观战，也不是在等房主接纳）
function RDY.capFull()
    local cap, n = RDY.active() and RDY.live() and RDY.hostCap() or nil, 0
    for _ in pairs(RULE.parts or {}) do n = n + 1 end
    return cap ~= nil and n >= cap
end
function MP.seatFull() return RDY.capFull() and not part(myPid()) and not watchingMe() end
function MP.seatFullText(T_) return MP.NEXT.waitSeat(T_) or (T_ or T)("本局名额已满 · 观战中", "MATCH IS FULL: SPECTATING") end
function MP.seatFullSub()      -- 房主等人时自己先玩着：写接下来玩什么、按 F1 准备
    local r = MP.NEXT.waitSeat() and MP.NEXT.hudRow()
    return r and r.c or T("小键盘 * 切换目标", "NUMPAD * SWITCH TARGET")
end
function RDY.hostCap()      -- 这个玩法最多几个人上场（nil = 不限）
    if not isHost() then return RDY.host and RDY.host.cap or nil end
    local x = MODEX.of(MP.cfg.mode)
    local okc, cap = pcall(function() return x and x.capacity and x.capacity() end)
    return okc and tonumber(cap) or nil
end
function RDY.tokenOf(pid) if pid == myPid() then return RDY.mine end; return RDY.peer[pid] end
-- 房主每次发包 / 按 F1 后：人齐了就开局（对局中不再投票取消：12-01 用户改回个人弃权）
function RDY.step(tn)
    if not isHost() or not MP.inMp() or not RDY.active() then RDY.summary = nil; return end
    MP.autoTeam()
    if RDY.live() or RULE.st == "end" then RDY.summary = nil; return end
    local want, need, ok, miss = RDY.want(), RDY.need(), 0, {}
    for _, pid in ipairs(need) do
        if RDY.tokenOf(pid) == want then ok = ok + 1 else miss[#miss + 1] = nameOf(pid) end
    end
    local live = RDY.live()
    -- 12-11 玩法要的最少上场人数（里武林双人挑战 = 2）：人不够就等，进度写成 准备数 / 最少人数，客机 HUD 看得到"1/2"
    local minN
    do
        local x = MODEX.of(MP.cfg.mode)
        local okm, n = pcall(function() return x and x.minPlayers and x.minPlayers() end)
        minN = okm and tonumber(n) or nil
        if MP.team3(MP.cfg.mode) then minN = math.max(minN or 0, MP.MIN3) end      -- 12-29 三队人不够：等人，别每 5 秒开一次、弹一次
    end
    local short = minN ~= nil and #need < minN
    local sum = string.format("%s:%d/%d", live and "c" or "s", ok, short and minN or #need)
    if sum ~= RDY.summary then
        RDY.summary = sum
        if ok > 0 then out("多人对局（全员确认）：%s %d/%d%s", live and "同意取消" or "已准备", ok, #need,
                           #miss > 0 and ("，还差 " .. table.concat(miss, "、")) or "") end
    end
    if #need == 0 or ok < #need then return end
    if short then
        if RDY.shortNoted ~= #need then
            RDY.shortNoted = #need
            out("多人对局（全员确认）：这个玩法要 %d 人才开局，现在 %d 人，等人", minN, #need)
        end
        return
    end
    RDY.shortNoted = nil
    if MODEX.busy() then return end      -- 12-03 还在切回存档：人齐了也先不开，收尾完下一包再开
    do
        if tn - (RDY.tryAt or -1e9) < 5.0 then return end      -- 开不了（canStart 拦下等）时别每包都试、都弹提示
        RDY.tryAt = tn
        if MODEX.solo() then      -- 12-28 我还在单人横版里：先收掉、切回自己的存档，切完这里接着开
            out("多人对局：全员已准备，先收掉单人玩法再开局")
            MODEX.soloLeave("开局")
            return
        end
        local parts = {}
        for _, pid in ipairs(need) do parts[pid] = true end
        out("多人对局：全员已准备（%d 人），开局", #need)
        MP.f1(parts)
    end
end
-- 我按 F1（readyCheck 房间，对局外）：准备 / 取消准备
function RDY.f1(tn)
    local busy = MODEX.busy()
    if busy then      -- 12-03 对局刚结束、还在切回存档：不准备（准备了房主会马上再开一局）
        RDY.mine = nil
        out("多人对局：F1 没算准备（%s）", busy)
        if ctx.notice then ctx.notice(T("请稍候", "PLEASE WAIT"), busy, 2.5) end
        return
    end
    do
        if rdyWatchMe() then      -- 只看不上场的房主照样当裁判：人齐了照样开（下面 RDY.step）
            if ctx.notice then ctx.notice(T("仅观战，无需准备", "WATCH-ONLY: NO READY NEEDED"), T("参战请先关闭“仅观战”", "TURN OFF WATCH-ONLY TO PLAY"), 2.5) end
        elseif RDY.watching() then
            RDY.mine = nil
            out("多人对局：F1 没算准备（名额已满，本局观战）")
            if ctx.notice then ctx.notice(T("名额已满 · 本局观战", "FULL: YOU ARE SPECTATING"), T("开局后自动观战", "SPECTATING STARTS WITH THE MATCH"), 2.5) end
        elseif RDY.isMine() then
            RDY.mine = nil
            out("多人对局：我取消准备")
            if ctx.notice then ctx.notice(T("已取消准备", "NOT READY"), "", 2.0) end
        elseif MODEX.noReady() then      -- §561 这个玩法用不了我现在的存档
            local title, sub = MODEX.noReady()
            out("多人对局：F1 没算准备（%s）", title)
            if ctx.notice then ctx.notice(title, sub, 6.0) end
        else
            RDY.mine = RDY.want()
            out("多人对局：我已准备")
            if ctx.notice then ctx.notice(T("已准备", "READY"), MP.teamShortText() or T("全员准备后自动开局 · 再按 F1 取消", "STARTS WHEN EVERYONE IS READY; F1 AGAIN TO UNREADY"), 2.5) end
        end
    end
    if isHost() then RDY.step(tn) end
end
-- 屏幕上的进度（房主自己算的 / 客机收到的）
function RDY.progress()
    if not RDY.active() then return nil end      -- 不用全员准备的玩法：别留着上一个玩法的进度
    local c = isHost() and RDY.summary or (RDY.host and RDY.host.cnt)
    local k, a, b = tostring(c or ""):match("^([sc]):(%d+)/(%d+)$")
    if not k then return nil end
    return k, tonumber(a), tonumber(b)
end
function RDY.wire()
    if not RDY.active() and not RDY.mine then return "" end
    local s = "mrdy=" .. (RDY.mine or "-") .. "\n"
    if isHost() and RDY.active() then
        s = s .. "mrs=" .. tostring(RDY.seq) .. "\n" .. (RDY.summary and ("mrc=" .. RDY.summary .. "\n") or "")
        local cap = RDY.hostCap()      -- 对局中也发：没上场的人按它知道是名额满了（MP.seatFull）
        if cap then s = s .. string.format("mrn=%d\n", cap) end
    end
    return s
end

function MP.f1(forceParts)
    local tn = now()
    -- 11-17 排查补齐（同旧版 1v1 matchStart）：Phantom Pact 合作联机中不准备、不开局（对局中的认输 / 取消照常）。
    -- 血量 0 的检查不搬：房间里对局外锁血会把血钳在 0.01，倒计时本来就补满
    local busy = not inMatch() and not (BOX__.DUEL and BOX__.DUEL.isDuel() and BOX__.DUEL.inMatch())
    if busy and ctx.ppOn and ctx.ppOn() then
        if ctx.notice then ctx.notice(T("Phantom Pact 合作联机中", "PHANTOM PACT CO-OP IS ON"), T("请先断开后再开局", "DISCONNECT IT FIRST"), 3.0) end
        return
    end
    if not forceParts and MODEX.solo() and MP.soloPlain() and #MP.members() >= 2 then      -- 12-28 单人横版里按 F1 = 去打这间房的：先切回自己的存档
        MODEX.soloLeave("F1")
        if ctx.notice then ctx.notice(T("正在返回原存档", "RETURNING TO YOUR SAVE"), T("载入后再按 F1", "Press F1 again once loaded"), 5.0) end
        return
    end
    if not forceParts and MP.NEXT.toggle() then return end      -- 12-28 房主挂着下一个玩法、我在观战：F1 = 准备那个
    if BOX__.DUEL and BOX__.DUEL.isDuel() then return BOX__.DUEL.f1() end
    local xt = inMatch() and MODEX.of() or nil
    if not forceParts and xt and xt.onF1 and xt.onF1(tn) then return end      -- 12-23 玩法自己用 F1（登楼：准备层 / 休息层按 F1 = 准备）
    if xt and xt.travelF1 and xt.travelF1() and MP.travelF1(tn) then return end
    if not forceParts and RDY.active() and not RDY.live() then return RDY.f1(tn) end      -- 12-01 全员确认的房间：对局外 F1 = 准备
    -- 12-01 用户："全员同意取消没意义，还是用个人弃权"/"房主也是弃权"：readyCheck 的房间对局中房主也是 F1 按两次 = 自己弃权，没有取消整局
    if not isHost() or (RDY.active() and RDY.live()) then
        -- 11-17 排查补齐：单局淘汰交手中客机 3 秒内按两次 F1 = 弃权（这局出局、进观战）；积分赛没有出局，不能弃权
        if RULE.st == "fight" and part(myPid()) and RULE.mode ~= "score" and RULE.my ~= 2 then
            if f1Arm("surrender", tn) then
                RULE.deaths, RULE.my = RULE.lives, 2
                local xo = MODEX.of()
                if xo and xo.onSurrender then xo.onSurrender() end
                mpUiSync("多人弃权")
                out("多人对局：我弃权（这局出局）")
                specStart()
                if ctx.notice then ctx.notice(T("已弃权", "YOU GAVE UP"), T("本局出局 · 观战中", "OUT FOR THIS MATCH; SPECTATING"), 2.5) end
            elseif ctx.notice then
                ctx.notice(T("再按 F1 弃权 · 本局出局", "PRESS F1 AGAIN TO GIVE UP (OUT FOR THIS MATCH)"), "", 2.5)
            end
            return
        end
        if MP.travelF1(tn) then return end
        if ctx.notice then ctx.notice(T("由房主开局 · 无需准备", "THE HOST STARTS THE MATCH (NO READY CHECK)"), inMatch() and T("当前：" .. (ST_NAME[RULE.st] or RULE.st), "NOW: " .. ((MP.ST_NAME_EN or {})[RULE.st] or RULE.st)) or "", 2.0) end
        return
    end
    if inMatch() and RULE.st ~= "end" then
        -- 11-17 排查补齐：以前按一下就取消整局，现在 3 秒内按两次才取消
        if not f1Arm("cancel", tn) then
            if ctx.notice then ctx.notice(T("再按 F1 取消本局", "PRESS F1 AGAIN TO CANCEL THE MATCH"), "", 2.5) end
            return
        end
        out("多人对局：主机取消")
        enter("idle", tn)
        return
    end
    -- §318 只看不上场的人（含房主自己）不参加；房主只看时照样当裁判
    local parts, n = {}, 0
    local watchers = {}
    if forceParts then      -- 12-01 全员确认开局：名单 = 都按了准备的人（在别的图的也算，扩展玩法自己传送）
        for pid in pairs(forceParts) do parts[pid], n = true, n + 1 end
    else
        if watchingMe() then watchers[#watchers + 1] = nameOf(myPid()) else parts[myPid()], n = true, 1 end
        for pid, s in pairs(NETP.side) do
            if not s.idle and tn - (s.lastAt or 0) < RULE.LOST then
                if s.watch then watchers[#watchers + 1] = nameOf(pid) else parts[pid], n = true, n + 1 end
            end
        end
    end
    local minN = MODEX.flag("solo", MP.cfg.mode) and 1 or 2      -- 玩法标志 solo：一个人也能开
    if n < minN then
        if ctx.notice then
            if minN == 1 then
                ctx.notice(T("无人参战", "NO PLAYERS"), T("请先关闭“仅观战”", "TURN OFF WATCH-ONLY TO START"), 3.0)
            elseif #watchers > 0 then
                ctx.notice(string.format(T("参战人数不足 2 人（当前 %d 人）", "FEWER THAN 2 PLAYERS (%d)"), n),
                           string.format(T("仅观战：%s", "WATCH ONLY: %s"), table.concat(watchers, "、")), 3.0)
            else
                ctx.notice(T("房间内暂无其他玩家", "NO ONE ELSE IN ROOM"), T("等待其他玩家抵达同一地图后开始", "WAIT FOR OTHERS TO JOIN"), 2.5)
            end
        end
        return
    end

    local wantMode = MP.cfg.mode
    local wantTeams = MP.cfg.teams
    local wantBuffs = MP.cfg.buffs
    local wantSiege = MP.cfg.siege
    local teamAll = false      -- 全员一队（扩展玩法 teamMode "all"）
    local wx = MODEX.of(wantMode)
    if wx then
        local ok, why = true, nil
        if wx.canStart then ok, why = wx.canStart(parts) end
        if not ok then
            if ctx.notice then ctx.notice(string.format(T("无法开始%s", "CAN'T START %s"), MP.modeTitle(wantMode)), tostring(why or ""), 4.0) end
            out("多人对局：不能开始%s（%s）", MP.modeTitle(wantMode), tostring(why))
            return
        end
        if MODEX.flag("noTeams", wantMode) then wantTeams, wantBuffs, wantSiege = 0, 0, 0 end     -- 固定各自为战、无场地增益 / 围攻保护
        if MODEX.flag("noField", wantMode) then wantBuffs, wantSiege = 0, 0 end
        local tmode = MODEX.teamMode(wantMode)     -- 扩展玩法自己定分队方式（比如合作 = 全员一队）
        if tmode == "all" then wantTeams, teamAll = 1, true
        elseif tmode == "none" then wantTeams = 0 end
        -- 没装这个玩法的人这局不上场（观战）
        for pid in pairs(parts) do
            if pid ~= myPid() and not MP.peerHasMode(pid, wantMode) then
                parts[pid], n = nil, n - 1
                watchers[#watchers + 1] = nameOf(pid)
                out("多人对局：%s 没装玩法 %s，这局观战", nameOf(pid), tostring(wantMode))
            end
        end
    elseif not MP.modeKnown(wantMode) then
        out("多人对局：玩法 %s 没有装，不能开局", tostring(wantMode))
        return
    end

    -- §317 三队至少 MP.MIN3 人；每个参加者都要认得三队（发过 mt3=）
    if MP.teamCount(wantTeams) == 3 then
        if n < MP.MIN3 then
            local msg = string.format(T("三队至少需 %d 人（当前 %d 人）", "THREE TEAMS NEEDS AT LEAST %d PLAYERS (%d NOW)"), MP.MIN3, n)
            if ctx.notice then ctx.notice(msg, "", 3.0) end
            out("多人对局：%s", msg)
            return
        end
        for pid in pairs(parts) do
            if pid ~= myPid() then
                local s = NETP.side[pid]
                if not (s and s.has3) then
                    local msg = string.format(T("%d 号版本过低，不支持三队", "PLAYER #%d IS ON AN OLD VERSION WITHOUT THREE TEAMS"), pid)
                    if ctx.notice then ctx.notice(msg, "", 3.0) end
                    out("多人对局：%s", msg)
                    return
                end
            end
        end
    end
    -- 版本门槛：主机按 F1 开局时，如果选了积分赛或两队，所有参加者必须发过 mpk=（= 新版本）；有人没发就不开局，提示"X 号版本太旧，只能单局淘汰 / 各自为战"。
    if wantMode == "score" or MP.teamsOn(wantTeams) then
        for pid in pairs(parts) do
            if pid ~= myPid() then
                local s = NETP.side[pid]
                if not (s and s.hasMpk) then
                    local msg = string.format(T("%d 号版本过低，仅支持单局淘汰 / 各自为战", "PLAYER #%d IS ON AN OLD VERSION, CAN ONLY PLAY ELIMINATION / FFA"), pid)
                    if ctx.notice then ctx.notice(msg, "", 3.0) end
                    out("多人对局：%s", msg)
                    return
                end
            end
        end
    end

    -- 禁用武器/影之武装检查
    -- 12-22 ownGear：里武林用自己存档里的装备，真实角色身上装着什么不查
    if ctx.wbanGateMulti and not MODEX.flag("ownGear") then
        local wparts = parts
        if forceParts then
            wparts = {}
            for pid in pairs(parts) do if pid == myPid() or NETP.side[pid] then wparts[pid] = true end end
        end
        local ok, errMsg = ctx.wbanGateMulti(wparts, function(id) return NETP.side[id] end, nameOf)
        if not ok then
            if ctx.notice then ctx.notice(T(errMsg, errMsg), "", 3.0) end
            return
        end
    end

    -- §318 分队时每队都要有人（11-15 实测：4 人全点进 2 队 → "0 对 4" 照开，一开打就判 2 队胜、当场结束）
    if MP.teamsOn(wantTeams) and not teamAll then
        local k = MP.teamCount(wantTeams)
        local pids = {}
        for pid in pairs(parts) do pids[#pids + 1] = pid end
        table.sort(pids)
        local cnt = MP.teamSizes(MP.assignTeams(pids, RULE.teamForce, RULE.teamWant, k), pids, k)
        for t = 1, k do
            if cnt[t] == 0 then
                local msg = string.format(T("%d 队无人，无法开局", "TEAM %d IS EMPTY, CAN'T START"), t)
                local strs = {}
                for i = 1, k do strs[i] = tostring(cnt[i]) end
                local sub = string.format(T("当前 %s；请在房间成员中调整队伍，或恢复自动", "NOW %s; CHANGE TEAMS IN ROOM MEMBERS OR SET AUTO"), table.concat(strs, T(" 对 ", " VS ")))
                if ctx.notice then ctx.notice(msg, sub, 3.0) end
                out("多人对局：%s（%s）", msg, table.concat(strs, " 对 "))
                return
            end
        end
    end

    RULE.parts = parts
    RULE.lives = (wx and wx.lives) or MP.cfg.lives
    RULE.tl = (wx and wx.tl) or MP.cfg.tl
    RULE.mode, RULE.teams, RULE.buffs, RULE.siege = wantMode, wantTeams, wantBuffs, wantSiege
    RULE.mid = RULE.mid + 1
    MODEX.setEpoch(wx and MODEX.flag("epoch", wantMode) and MODEX.freshEpoch() or nil)

    -- §306 T6：分队用 assignTeams（房主指定 > 本人选择 > 按编号补人少的一队，一样多补 1 队）。
    -- 人数奇数照开，提示"人数不齐：x 对 y"。
    RULE.teamOf = {}
    RULE.teamAll = teamAll or nil
    if teamAll then
        for pid in pairs(parts) do RULE.teamOf[pid] = 1 end
    elseif MP.teamsOn(wantTeams) then
        local k = MP.teamCount(wantTeams)
        local pids = {}
        for pid in pairs(parts) do pids[#pids + 1] = pid end
        table.sort(pids)
        RULE.teamOf = MP.assignTeams(pids, RULE.teamForce, RULE.teamWant, k)
        local cnt = MP.teamSizes(RULE.teamOf, pids, k)
        local even, strs = true, {}
        for t = 1, k do
            strs[t] = tostring(cnt[t])
            if cnt[t] ~= cnt[1] then even = false end
        end
        if not even then
            local msg = string.format(T("人数不齐：%s", "UNBALANCED TEAMS: %s"), table.concat(strs, T(" 对 ", " VS ")))
            if ctx.notice then ctx.notice(msg, "", 2.0) end
            out("多人对局：%s", msg)
        end
    end

    RULE.stats = {}
    for pid in pairs(parts) do
        RULE.stats[pid] = { k = 0, d = 0 }
    end
    RULE.buffsOnField = {}
    RULE.nextBuffAt = tn + 20.0

    out("多人对局开始（%s%s）：%d 人，每人 %d 条命，时限 %d 秒",
        wantMode == "score" and "积分赛" or (MODEX.of(wantMode) and MP.modeTitle(wantMode, function(a) return a end)) or "单局淘汰",
        (teamAll and "·全员一队") or (MP.teamCount(wantTeams) == 3 and "·三队") or (MP.teamsOn(wantTeams) and "·两队") or "",
        n, RULE.lives, RULE.tl)
    enter("cd", tn)
end

-- 状态包字段（main.lua 发包时拼上）
-- 12-03：detached 扩展玩法（里武林）没有同图替身时的规则推进循环。每帧看一次，到点（ruleTick 自己有 30 次/秒门槛）就推；
-- 基础包这一帧要发状态包就让到下一帧（连续让过一次就不再让，免得每帧都是发包帧时推不动）。对局回到 idle / 不在多人房就停
MP.DET_LOOP = true
function MP.detLoopStart()
    if not MP.DET_LOOP or type(LoopInGameThreadAfterFrames) ~= "function" then return false end
    if MP.detLoopOn then return true end
    MP.detLoopOn = true
    MP.detLoopGen = (MP.detLoopGen or 0) + 1
    local gen, yielded = MP.detLoopGen, false
    out("多人对局：扩展玩法改在单独的每帧循环里推进（让开发包帧）")
    -- 12-08 §521 2d 基础包的每帧循环：代数变了 / 不在扩展玩法对局里就停（停时记下 detLoopOn = false），切图时这一帧不做、接着跑（同原来）；
    -- 老基础包没有 = 下面照旧
    if ctx.loop and ctx.sendBlocked then
        local started = ctx.loop("扩展玩法独立帧", function()
            if MP.detLoopGen ~= gen then return false end
            if not (MODEX.flag("detached") and RULE.st ~= "idle" and MP.inMp()) then MP.detLoopOn = false; return false end
            return true
        end, function()
            if (ST.stableTicks or 0) < 90 or not MP.ruleTickP then return end
            if ctx.sendBlocked() then
                MP.detYield = (MP.detYield or 0) + 1
                return
            end
            local ok, err = pcall(MP.detRuleTickP, now())
            if not ok then nfErr("扩展玩法对局", err) end
        end, { travel = "skip" })
        if started then return true end
    end
    LoopInGameThreadAfterFrames(1, function()
        if MP.detLoopGen ~= gen then return true end
        if not (MODEX.flag("detached") and RULE.st ~= "idle" and MP.inMp()) then MP.detLoopOn = false; return true end
        if ST.travel or (ST.stableTicks or 0) < 90 or not MP.ruleTickP then return end
        -- 12-08 §520 1c 基础包有 SPREAD.sendBlocked（发包帧让开、不连续让两帧，和别的定时活儿同一个判断）就用它
        if ctx.sendBlocked then
            if ctx.sendBlocked() then
                MP.detYield = (MP.detYield or 0) + 1
                return
            end
        elseif not yielded and ctx.isSendFrame and ctx.isSendFrame() then
            yielded = true
            MP.detYield = (MP.detYield or 0) + 1
            return
        end
        yielded = false
        local ok, err = pcall(MP.detRuleTickP, now())
        if not ok then nfErr("扩展玩法对局", err) end
    end)
    return true
end
-- 12-24 双开实测：房主走了、只剩观众 → 房间关掉，原因只在联机面板里，面板关着时什么都看不到。
-- 从房间里断开后 3 秒内联机程序给了原因就在屏幕上写出来（被拒绝、被拉黑同样走这里）；自己点离开没有原因，不写
local function leftWhy(tn)
    local why = ctx.lobbyErr and ctx.lobbyErr() or ""
    if why ~= BOX__.errLast then BOX__.errLast, BOX__.errAt = why, tn end
    if MP.inMp() then BOX__.wasIn, BOX__.leftAt, BOX__.whyAgain = true, nil, nil; return end
    -- 这一局收尾时会弹"对局已取消"，把原因盖掉（实测只看得到 2 秒）：收尾完再写一次
    if BOX__.whyAgain and not NETP.on and RULE.st == "idle" then
        if ctx.notice then ctx.notice(BOX__.whyAgain, "", 6.0) end
        BOX__.whyAgain = nil
    end
    if BOX__.wasIn then BOX__.wasIn, BOX__.leftAt = nil, tn end
    if not BOX__.leftAt then return end
    if tn - BOX__.leftAt > 3.0 then BOX__.leftAt = nil; return end
    if why == "" or BOX__.errAt < BOX__.leftAt - 2.0 then return end      -- 早就有的那条是别的事
    BOX__.leftAt = nil
    out("多人：已离开房间，原因：" .. why)
    if ctx.notice then ctx.notice(why, "", 6.0) end
    if NETP.on or RULE.st ~= "idle" then BOX__.whyAgain = why end
end
function MP.wire(tn)
    leftWhy(tn)
    if checkHostChange then checkHostChange(tn) end
    if BOX__.DUEL and (BOX__.DUEL.isDuel() or BOX__.DUEL.prevInMp or BOX__.DUEL.duelCmdSent) then
        BOX__.DUEL.step(tn)
    end
    -- §324 从"观战"进的房（联机程序 mpwatch=1）：一拿到编号就开 §318 的"只看不上场"（状态包 mwo=1；对决那份在 pbz_duel）；
    -- 这里自动开的离开房间时关掉，下次正常加入不受影响
    if MP.inMp() then
        if not MP.joinWatchSet and ses().mpwatch == "1" and myPid() > 0 then
            MP.joinWatchSet = true
            MP.myWatch = true
            out("多人：从观战进房，设为只看不上场（编号 " .. myPid() .. "）")
        end
    elseif MP.joinWatchSet then
        MP.joinWatchSet = nil
        MP.myWatch = false
    end
    if not MP.inMp() then
        MP.hostSize, MP.hostModeCfg = nil, nil
        if MODEX.flag("detached") and RULE.st ~= "idle" then
            -- 与 netFrame 共用宽限：换图后没有替身循环也必须能退出这局。
            NETP.noMpAt = NETP.noMpAt or tn
            if tn - NETP.noMpAt > 3.0 then MP.netStop("不在多人会话里了") end
        end
        return ""
    end
    NETP.noMpAt = nil
    if BOX__.DUEL and BOX__.DUEL.isDuel() then
        do local okN, errN = pcall(MP.NEXT.duelStep, tn); if not okN then nfErr("接下来玩什么", errN) end end
        return (isHost() and "pidepoch=\n" .. MP.sizeWire() .. MP.soloWire() or "") .. BOX__.DUEL.wire(tn) .. (MP.training and MP.training.wire() or "")
    end
    -- 换图后可能一直没有同图替身，netFrame 不运行；detached 扩展玩法在发包循环里推进规则。
    -- 12-03 慢帧统计：一个人在图上时里武林整拍（~100 ms/秒）跟发包（~110 ms/秒）挤在同一帧（发包帧），慢帧多半是它俩叠起来。
    -- 改成单独一个每帧循环推进、让开发包帧（MP.detLoopStart）；没有每帧循环时照旧在这里推
    if MODEX.flag("detached") and RULE.st ~= "idle" and MP.ruleTickP and ST.stableTicks >= 90 then
        if not MP.detLoopStart() then
            local ok, err = pcall(MP.ruleTickP, tn)
            if not ok then nfErr("扩展玩法对局", err) end
        end
    end
    local s = string.format("mpd=%d:%d:%d\n", RULE.mid, RULE.deaths, RULE.my)
    if MP.training then s = s .. MP.training.wire() end
    local pw = MP.modeHook("poseWire")      -- 12-25 玩法自己要放进状态包的（怪物的位置包，docs/MOB_SYNC_V2.md）
    if pw then
        local okP, line = pcall(pw, tn)
        if okP and type(line) == "string" then s = s .. line elseif not okP then nfErr("玩法位置包", line) end
    end
    if isHost() and (not MODEX.flag("epoch") or not inMatch() or not MODEX.validEpoch(RULE.modeEpoch)) then
        s = s .. "pidepoch=\n"    -- 显式撤销旧 fence；字段缺失表示兼容旧客户端而非撤销。
    end
    s = s .. string.format("mtp=%d\n", tonumber(MP.myTeamPick) or 0)    -- §306 T6：我选的队（0 自动 / 1 / 2 / 3）
    s = s .. string.format("mtn=%d\n", MP.myTeamN or 0)
    s = s .. (MP.myWatch and "mwo=1\n" or "mwo=0\n")    -- 明确的非观众标记供生存房主批准中途加入
    if isHost() then local okR, errR = pcall(RDY.step, tn); if not okR then nfErr("全员确认", errR) end end
    do local okN, errN = pcall(MP.NEXT.step, tn); if not okN then nfErr("接下来玩什么", errN) end end
    s = s .. RDY.wire()                                    -- 12-01 准备 / 同意取消
    s = s .. MP.NEXT.wire()                                -- 12-28 接下来玩什么
    s = s .. "mtk=" .. MODEX.seatKey() .. "\n"             -- 12-23 退出的人回来时认人用（MP.seatOf）
    if inMatch() and part(myPid()) then      -- 我在打的是哪一局：退出后再进同一局时提示用
        RULE.seatKey = RULE.seatKey or {}; RULE.seatKey[myPid()] = MODEX.seatKey()
        local ls = RULE.lastSeat
        if not ls or ls.base ~= RULE.epochBase or ls.mid ~= RULE.mid then RULE.lastSeat = { base = RULE.epochBase, mid = RULE.mid } end
    end
    if #MODEX.list > 0 then s = s .. "mxm=" .. MP.modeNames() .. "\n" end     -- 我装了哪些扩展玩法（房主开局 / 中途加入时看）
    s = s .. "mt3=1\n"                                                    -- §317 我认得三队（房主开三队前查）
    if isHost() and not inMatch() then s = s .. string.format("mpo=%d\n", tonumber(MODEX.effTeams(MP.cfg.mode, MP.cfg.teams)) or 0) end    -- §317 对局外的分队设置给客机面板
    if isHost() and not inMatch() then s = s .. MP.teamWire() end      -- 12-22 分好的队给客机面板
    if isHost() then s = s .. MP.sizeWire() .. MP.soloWire() end
    if isHost() and not inMatch() then s = s .. "mpmo=" .. tostring(MP.cfg.mode or "elim") .. "\n" .. MP.modeCfgWire(MP.cfg.mode) end    -- 12-02 对局外房主选的玩法（客机面板的玩法入口 MP.roomMode）
    s = s .. string.format("mpk=%d:%d:%d\n", RULE.mid, RULE.deaths, RULE.killer or 0)
    local hitList = {}
    for pid, at in pairs(RULE.touched or {}) do
        if tn - at <= 2.0 then
            hitList[#hitList + 1] = pid
        else
            RULE.touched[pid] = nil
        end
    end
    table.sort(hitList)
    if #hitList > 0 then
        s = s .. string.format("mph=%s\n", table.concat(hitList, ","))
    end
    if RULE.koVictim and tn < (RULE.koTill or 0) then
        s = s .. string.format("ko=%d\n", RULE.koVictim)
    end
    if RULE.pickId and tn < (RULE.pickTill or 0) then
        s = s .. string.format("pick=%d\n", RULE.pickId)
    end
    if RULE.st == "fight" and part(myPid()) and RULE.mtd then
        local mArr = {}
        for k, e in pairs(RULE.mtd) do
            if e and (e.dmg or 0) > 0.5 and tn - (e.at or 0) <= 5.0 then
                mArr[#mArr + 1] = e
            else
                if ctx.flushTouchCap then ctx.flushTouchCap(k, e and e.dmg) end
                RULE.mtd[k] = nil
            end
        end
        if #mArr > 0 then
            table.sort(mArr, function(a, b)
                if a.pid ~= b.pid then return a.pid < b.pid end
                return a.mid < b.mid
            end)
            local mStrs = {}
            for _, e in ipairs(mArr) do
                mStrs[#mStrs + 1] = string.format("%d:%d:%.1f", e.pid, e.mid, e.dmg)
            end
            s = s .. "mtd=" .. table.concat(mStrs, ",") .. "\n"
        end
    end
    -- §335 房主报 AI 打 AI：mta=<出手 AI>:<挨打 AI>:<段>:<这一段累计伤害>（联机程序里挨打的 AI 按 出手:段 记累计扣差值）
    if isHost() and RULE.st == "fight" and RULE.mta then
        local arr = {}
        for k, e in pairs(RULE.mta) do
            if e and (e.dmg or 0) > 0.5 and tn - (e.at or 0) <= 5.0 then arr[#arr + 1] = e
            else RULE.mta[k] = nil end
        end
        if #arr > 0 then
            table.sort(arr, function(a, b)
                if a.vic ~= b.vic then return a.vic < b.vic end
                if a.atk ~= b.atk then return a.atk < b.atk end
                return a.seg < b.seg
            end)
            local strs = {}
            for _, e in ipairs(arr) do strs[#strs + 1] = string.format("%d:%d:%d:%.1f", e.atk, e.vic, e.seg, e.dmg) end
            s = s .. "mta=" .. table.concat(strs, ",") .. "\n"
        end
    end
    if isHost() and inMatch() then
        if MODEX.flag("epoch") and MODEX.validEpoch(RULE.modeEpoch) then
            s = s .. "mry=" .. RULE.modeEpoch .. "\npidepoch=" .. RULE.modeEpoch .. "\n"
        end
        local ps = {}
        for pid in pairs(RULE.parts) do ps[#ps + 1] = pid end
        table.sort(ps)
        local remain = RULE.st == "fight" and math.max(0, math.floor(RULE.tl - (tn - RULE.at))) or RULE.tl
        local livesOut = RULE.mode == "score" and 99 or RULE.lives
        s = s .. string.format("mpm=%s:%d:%d:%d:%d:%s:%s\n", RULE.st, RULE.mid, livesOut, RULE.tl, remain,
                               table.concat(ps, ","), table.concat(RULE.rank, ","))
        s = s .. string.format("mpx=%s:%d:%d:%d\n", RULE.mode or "elim", RULE.teams or 0, RULE.buffs or 1, RULE.siege or 1)
        if MP.teamsOn(RULE.teams) and RULE.teamOf then
            local tArr = {}
            for _, pid in ipairs(ps) do
                tArr[#tArr + 1] = string.format("%d:%d", pid, RULE.teamOf[pid] or 1)
            end
            s = s .. string.format("mpt=%s\n", table.concat(tArr, ","))
        end
        local sArr = {}
        for _, pid in ipairs(ps) do
            local st = (RULE.stats and RULE.stats[pid]) or { k = 0, d = 0 }
            sArr[#sArr + 1] = string.format("%d:%d:%d", pid, st.k or 0, st.d or 0)
        end
        s = s .. string.format("mps=%s\n", table.concat(sArr, ","))
        local bArr = {}
        for _, b in ipairs(RULE.buffsOnField or {}) do
            bArr[#bArr + 1] = string.format("%d@%.1f@%.1f@%.1f@%s", b.id, b.x, b.y, b.z, b.kind)
        end
        s = s .. string.format("mpb=%s\n", table.concat(bArr, ";"))
        if RULE.lastPickedItem then
            s = s .. string.format("mpbt=%d:%d\n", RULE.lastPickedItem.id, RULE.lastPickedItem.taker)
        end
        if RULE.arena then
            s = s .. string.format("mpa=%.1f:%.1f:%.1f:%.1f\n", RULE.arena.cx, RULE.arena.cy, RULE.arena.cz, RULE.arena.radius)
            s = s .. string.format("mpay=%.1f\n", tonumber(RULE.arena.yaw) or 0.0)    -- §306 T2：基准朝向（旧客户端不认）
        end
        if RULE.aiState then
            local aiPids = {}
            for apid in pairs(RULE.aiState) do
                if part(apid) then aiPids[#aiPids + 1] = apid end
            end
            if #aiPids > 0 then
                table.sort(aiPids)
                local aiArr = {}
                for _, apid in ipairs(aiPids) do
                    local ast = RULE.aiState[apid]
                    aiArr[#aiArr + 1] = string.format("%d:%s:%d:%.1f:%.1f:%.1f:%.1f",
                        apid, ast.st or "cd", ast.gen or 1, ast.x or 0.0, ast.y or 0.0, ast.z or 0.0, ast.yaw or 0.0)
                end
                s = s .. "mpai=" .. table.concat(aiArr, ",") .. "\n"
                if RULE.st == "fight" and MP.aiBusyWire then s = s .. MP.aiBusyWire(tn) end     -- §538 AI 替身还在不在放招
            end
        end
    end
    return s
end

-- 客机：主机包里的 mpm=
local function hostState(t, tn)
    local st, mid, lv, tl, remain, ps, rk = (t.mpm or ""):match("^(%a+):(%d+):(%d+):(%d+):(%d+):([%d,]*):([%d,]*)$")
    if not st then return end
    mid, lv, tl, remain = tonumber(mid), tonumber(lv), tonumber(tl), tonumber(remain)
    local incomingMode = (t.mpx or ""):match("^([%a_]+):")
    local epochState = MODEX.flag("epoch", incomingMode or RULE.mode)
    local epochChanged = false
    if incomingMode and not MP.modeKnown(incomingMode) and not (RULE.unknownWarned == incomingMode) then
        RULE.unknownWarned = incomingMode     -- 房主用的扩展玩法本机没装：房主不会让我上场，只提示一次
        out("多人：房主的玩法 %s 本机没装，这局观战", incomingMode)
        if ctx.notice then ctx.notice(T("本机未安装房主所选玩法", "HOST'S GAME MODE NOT INSTALLED"), tostring(incomingMode), 4.0) end
    end
    if epochState then
        if isHost() or tonumber(t.src) ~= hostPid() then return end
        if checkHostChange then checkHostChange(tn) end
        if not MODEX.validEpoch(t.mry) or MODEX.retired[t.mry] then return end
        if t.mry == RULE.modeEpoch and mid ~= RULE.mid then return end
        epochChanged = RULE.modeEpoch ~= t.mry
        if epochChanged and mid == RULE.mid and RULE.st ~= "idle" and RULE.epochBase and MODEX.baseEpoch(t.mry) == RULE.epochBase then
            epochChanged = false      -- 12-23 房主换人、还是同一局：不重新开场
        end
        MODEX.setEpoch(t.mry)
        if epochChanged then RULE.detTickAt, RULE.detTickMid = nil, nil end
    end
    RULE.lastHostStateAt = tn
    RULE.remain = remain
    RULE.remainAt = tn       -- §306 T5：客机按收到时刻往下扣剩余时间

    if t.mpa and t.mpa ~= "" then
        local cx, cy, cz, rad = t.mpa:match("^([%d%.%-]+):([%d%.%-]+):([%d%.%-]+):([%d%.%-]+)$")
        if cx and cy and cz and rad then
            local ayaw = 0.0
            if t.mpay and t.mpay ~= "" then ayaw = tonumber(t.mpay) or 0.0 end
            RULE.arena = { cx = tonumber(cx), cy = tonumber(cy), cz = tonumber(cz), radius = tonumber(rad), yaw = ayaw, auto = false }
        end
    else
        RULE.arena = nil
    end

    if t.mpx and t.mpx ~= "" then
        local m_mode, m_teams, m_buffs, m_siege = t.mpx:match("^([%a_]+):(%d+):(%d+):(%d+)$")
        if m_mode then
            RULE.mode = m_mode
            RULE.teams = tonumber(m_teams) or 0
            RULE.buffs = tonumber(m_buffs) or 1
            RULE.siege = tonumber(m_siege) or 1
        end
    end

    if t.mpt and t.mpt ~= "" then
        RULE.teamOf = RULE.teamOf or {}
        local teamsChanged = false
        for pidStr, tmStr in t.mpt:gmatch("(%d+):(%d+)") do
            local pid, tm = tonumber(pidStr), tonumber(tmStr)
            if RULE.teamOf[pid] ~= tm then
                RULE.teamOf[pid] = tm
                teamsChanged = true
            end
        end
        if teamsChanged then
            updatePuppetFactions()
            renameBars()
        end
    end

    if t.mps and t.mps ~= "" then
        RULE.stats = RULE.stats or {}
        local statsChanged = false
        for pidStr, kStr, dStr in t.mps:gmatch("(%d+):(%d+):(%d+)") do
            local pid, k, d = tonumber(pidStr), tonumber(kStr), tonumber(dStr)
            local stEntry = RULE.stats[pid]
            if not stEntry or stEntry.k ~= k or stEntry.d ~= d then
                RULE.stats[pid] = { k = k, d = d }
                statsChanged = true
            end
            local sPeer = NETP.side[pid]
            if sPeer then
                sPeer.lastMpkDeaths = math.max(sPeer.lastMpkDeaths or 0, d)
            end
        end
        if statsChanged and RULE.mode == "score" then
            renameBars()
        end
    end

    if t.mpb ~= nil then
        if t.mpb ~= RULE.lastMpbRaw then
            RULE.lastMpbRaw = t.mpb
            local newBuffs = {}
            for bStr in t.mpb:gmatch("[^;]+") do
                local bid, bx, by, bz, bkind = bStr:match("^(%d+)@([%d.-]+)@([%d.-]+)@([%d.-]+)@(%a+)$")
                if bid then
                    newBuffs[#newBuffs + 1] = {
                        id = tonumber(bid),
                        x = tonumber(bx),
                        y = tonumber(by),
                        z = tonumber(bz),
                        kind = bkind,
                    }
                end
            end
            updateBuffFx(newBuffs)
            RULE.buffsOnField = newBuffs
        end
    end

    if t.mpbt and t.mpbt ~= "" and t.mpbt ~= RULE.lastHandledMpbt then
        RULE.lastHandledMpbt = t.mpbt
        local bid, taker = t.mpbt:match("^(%d+):(%d+)$")
        if bid and taker then
            bid, taker = tonumber(bid), tonumber(taker)
            onBuffPicked(bid, taker, tn)
        end
    end

    local oldMid, wasPart = RULE.mid, part(myPid())
    RULE.mid, RULE.lives, RULE.tl = mid, lv, tl
    RULE.parts = {}
    for pid in ps:gmatch("%d+") do RULE.parts[tonumber(pid)] = true end
    RULE.rank = {}
    for pid in rk:gmatch("%d+") do RULE.rank[#RULE.rank + 1] = tonumber(pid) end

    if st == RULE.st and mid == oldMid and not epochChanged then
        -- 房主后续批准中途加入（midJoin）：先退出临时观战，再让扩展玩法启动个人流程。
        local xj = (MODEX.flag("midJoin") or MODEX.flag("rejoin")) and MODEX.of() or nil
        if xj and st == "fight" and not wasPart and part(myPid())
            and not watchingMe() and RULE.my ~= 2 then
            specStop()
            if ctx.fightStart then
                local p1 = getP1()
                if valid(p1) then ctx.fightStart(p1) end
            end
            if xj.onFight then xj.onFight(tn) end
            mpUiSync("扩展玩法中途加入")
        end
        return
    end
    -- 12-22 双开：开打那一秒新旧两种包交替到，客机在"交手中 / 倒计时"之间来回跳了 6 次（每次都重进观战、重做开局准备）。
    -- 同一局只往前走（倒计时 → 交手 → 打完），刚切过去 3 秒内的旧状态当过期包丢掉
    local ORDER = { cd = 1, fight = 2, ["end"] = 3 }
    if mid == oldMid and not epochChanged and (ORDER[st] or 9) < (ORDER[RULE.st] or 0) and tn - (RULE.at or -1e9) < 3.0 then return end
    local pc = MODEX.flag("personalClock")
    if pc and (mid ~= oldMid or epochChanged) and st == "fight" then restoreAll() end
    -- personalClock：个人时钟从本机到场开始，不按房主的公共剩余时间回拨。
    enter(st, st == "fight" and not pc and (tn - (tl - remain)) or tn)
end

return downLock, armorSet, restoreAll, calcArenaSpawn, f1Arm, RDY, hostState, hostTakeBuff, onBuffPicked, clearAllBuffFx, updateBuffFx, restoreSpeed, checkHostChange, enter
end
