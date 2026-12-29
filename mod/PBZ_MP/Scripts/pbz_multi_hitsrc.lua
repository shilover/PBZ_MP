-- pbz_multi_hitsrc.lua —— 从 pbz_multi.lua 原样搬出来的一段：§386 伤害真实出手者 → 玩家编号（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, BOX__, out, ST, G, valid, rawProp, now = P__.ctx, P__.BOX__, P__.out, P__.ST, P__.G, P__.valid, P__.rawProp, P__.now
local pathOf, short, getP1, FRIEND, FOE, RULE, factionFor, clearAllBuffFx = P__.pathOf, P__.short, P__.getP1, P__.FRIEND, P__.FOE, P__.RULE, P__.factionFor, P__.clearAllBuffFx
local restoreSpeed, inMatch, myPid, nameOf, enter, MP, MODEX, loc = P__.restoreSpeed, P__.inMatch, P__.myPid, P__.nameOf, P__.enter, P__.MP, P__.MODEX, P__.loc
local d2, spawnOne, hideOne, setFaction, relation, NETP, tagDrop = P__.d2, P__.spawnOne, P__.hideOne, P__.setFaction, P__.relation, P__.NETP, P__.tagDrop
-- ============================================================ §386 伤害"真实出手者"：钩子读数 → 玩家编号
-- pbz_game.lua 的钩子（默认关：net/hitsrc_probe.on 存在才挂；net/hitsrc_off.txt 强制关）在掉血那一刻把
-- 出手 actor（InstigatorCharacter / DamageSource / 子弹主人 / 召唤物主人）交到这里；这里映射成玩家编号，
-- 按"挨打者 + 时间"暂存，供 AI 掉血归属（shouldAttributeAiDrop）和我挨打（pickHitter）优先使用。
-- 映射不上 / 钩子没挂上 / 记录过期 → MP.hitsrcFor 返回 nil，调用方照旧走原来的猜测，行为不变。
local HSRC = { on = false, now = nil, byVic = {}, n = 0, logs = 0, miss = 0, why = nil,
               WIN = 1.5, KEEP = 20.0, lastDiag = {}, npcBy = {}, npcLogs = 0 }
MP.hsrc = HSRC

-- 钩子回调在游戏线程里跑：不给它调 now()（那会走 GameplayStatics），时间由 ruleTick 每秒 30 次写进来。
-- §386 返工：回调里也不调 GetOwner / GetInstigator / GetOuter；钩子把 self / 挨打者 / 出手者记下来，
-- ruleTick 里 G.hitsrcDrain() 再把记录交给 MP.hitsrcSink（下一帧、正常逻辑）去映射。
function MP.hitsrcSetNow(tn)
    HSRC.now = tonumber(tn) or HSRC.now
end
function MP.hitsrcSetOn(on)
    HSRC.on = on == true
end
function MP.hitsrcNow()
    return HSRC.now or now()
end

local function hsrcUnwrap(v)
    if v == nil then return nil end
    local ok, g = pcall(function() return v:get() end)
    if ok and g ~= nil then return g end
    return v
end
-- 同一个对象：优先用适配层导出的 G.sameObj（main.lua 里 sameObj 是 local，测试里也不一定有全局）
local function hsrcSame(a, b)
    if G.sameObj then return G.sameObj(a, b) == true end
    if type(sameObj) == "function" then return sameObj(a, b) == true end
    return a == b
end

-- 出手 actor → 玩家编号：我自己 / 我的替身（= 别人在本机的替身）/ 子弹主人 / 召唤物主人 / 控制器的主人。
-- 返回 nil = 认不出（调用方退回旧猜测）。
function MP.hitSourcePid(a)
    if a == nil then return nil end
    local ta = type(a)
    if ta == "number" then return a end
    if ta == "string" then return tonumber(a) end
    local p1 = getP1()
    local function known(x)
        if not valid(x) then return nil end
        if valid(p1) and hsrcSame(x, p1) then return myPid() end
        for _, s in ipairs(NETP.list or {}) do
            if valid(s.pup) and hsrcSame(x, s.pup) then return s.idx end
        end
        for id, s in pairs(NETP.side or {}) do
            if valid(s.pup) and hsrcSame(x, s.pup) then return id end
        end
        return nil
    end
    local seen = {}
    for _ = 1, 5 do
        local pid = known(a)
        if pid then return pid end
        local id = tostring(a)
        if seen[id] then break end
        seen[id] = true
        -- 子弹（BulletOwnerAvatar）/ GE 来源（SourceAvatar）/ 子弹模块（LastOwnerAvatar）/
        -- 伤害接口（DamageSource / AttackSource）/ 控制器（Pawn）
        local nxt = hsrcUnwrap(rawProp(a, "InstigatorCharacter")) or hsrcUnwrap(rawProp(a, "BulletOwnerAvatar"))
            or hsrcUnwrap(rawProp(a, "SourceAvatar")) or hsrcUnwrap(rawProp(a, "LastOwnerAvatar"))
            or hsrcUnwrap(rawProp(a, "DamageSource")) or hsrcUnwrap(rawProp(a, "AttackSource"))
            or hsrcUnwrap(rawProp(a, "Pawn"))
        if nxt == nil and valid(a) then
            local ok, o = pcall(function() return a:GetOwner() end)
            if ok then nxt = hsrcUnwrap(o) end
            if not valid(nxt) then
                local ok2, i = pcall(function() return a:GetInstigator() end)
                if ok2 then nxt = hsrcUnwrap(i) end
            end
        end
        if nxt == nil then break end
        -- 已经销毁的对象做 == 会抛"Expected a live … userdata"（11-24 庞镇小怪死了 / 收掉后，整块多人逻辑那一帧都跳过）
        local okE, same = pcall(function() return rawequal(nxt, a) or hsrcSame(nxt, a) end)
        if not okE or same or not valid(nxt) then break end
        a = nxt
    end
    return nil
end

-- 钩子转交：rec = { fn, victim, sources = { actor… }, dmg, tn = 可选（测试用） }；rec.off = 钩子那边发现 hitsrc_off.txt
-- §386 返工：只在 ruleTick（下一帧）由 G.hitsrcDrain 调；这里的 GetOwner / GetInstigator 不在钩子回调里跑。
function MP.hitsrcSink(rec)
    if rec and rec.off then
        HSRC.on = false
        HSRC.why = "hitsrc_off.txt"
        return
    end
    if not HSRC.on or rec == nil then return end
    -- 钩子那边 self 是 AttributeComponent 时，挨打者是它的主人；取主人在下一帧做（回调里不做）
    local victim = rec.victim
    if rec.selfIsComponent and valid(rec.self) then
        local ok, o = pcall(function() return rec.self:GetOwner() end)
        if ok and valid(o) then victim = o end
    end
    if not valid(victim) then return end
    local at = tonumber(rec.tn) or MP.hitsrcNow()
    local vp = pathOf(victim)
    if not vp or vp == "" or vp == "<nil>" or vp == "<invalid>" then return end
    local src, srcPath
    for _, s in ipairs(rec.sources or {}) do
        local pid = MP.hitSourcePid(s)
        if pid then
            src, srcPath = pid, (valid(s) and pathOf(s) or "?")
            break
        end
    end
    if not src then
        HSRC.miss = HSRC.miss + 1
        return
    end
    local old = HSRC.byVic[vp]
    HSRC.byVic[vp] = { pid = src, at = at, dmg = tonumber(rec.dmg), fn = rec.fn, srcPath = srcPath, how = "src" }
    HSRC.n = HSRC.n + 1
    -- 映射日志只在前 20 次 / 换了人时写，别每下都刷
    if not old or old.pid ~= src or at - old.at > 1.0 then
        if HSRC.logs < 20 then
            HSRC.logs = HSRC.logs + 1
            out("§386 命中来源：%s → %s（%s%s）", short(victim), tostring(nameOf and nameOf(src) or src),
                tostring(rec.fn or "?"), rec.dmg and string.format("，%.0f 伤害", rec.dmg) or "")
        end
    end
    -- 旧记录定期清（可破坏物 / 木桩也会进来，别一直涨）
    if HSRC.n % 200 == 0 then
        for k, r in pairs(HSRC.byVic) do
            if at - (r.at or 0) > HSRC.KEEP then HSRC.byVic[k] = nil end
        end
    end
end

-- 挨打者 + 时间 → 真实出手者编号, 依据, 记录。没有 / 过期返回 nil
function MP.hitsrcFor(victim, tn)
    if not HSRC.on or not valid(victim) then return nil end
    local vp = pathOf(victim)
    local r = vp and HSRC.byVic[vp]
    if not r or not r.pid then return nil end
    local at = tonumber(tn) or MP.hitsrcNow()
    if at - (r.at or 0) > HSRC.WIN or at < (r.at or 0) - 1.0 then return nil end
    return r.pid, r.how or "src", r
end

-- §386 无钩子路径（默认）：挨打者掉血那一拍，从游戏的伤害载荷读 LastOwnerAvatar（pbz_game 的 G.hitOwnerOf）。
-- 实测（11-18）：挂钩子后多人房同时生成替身会在 BP_ApplyGameplayEffectToSelf 崩，这个路径不挂钩子。
-- 2026-11-18 第二版（用户实测"击杀还算 AI 头上"）：不再 0.25 秒复用可能过期的结果；
-- 这一拍载荷读不到 / 已经被下一刀覆盖时，退回 1.5 秒内该挨打者最后一条载荷记录，最后才让调用方去猜。
local HPAY = { n = 0, logs = 0 }
MP.hpay = HPAY
-- §499 OnTaken 钩子挂上没有（适配层 G.takenOn）
function MP.takenOn()
    return type(G.takenOn) == "function" and G.takenOn() == true
end
-- §499 召唤物 → 主人：召唤物打的那一下，游戏记的出手者是召唤物自己（12-02 实测剑客召集令的剑客），身上也没有主人字段。
-- 按出生时间认（和 §451 同一个思路）：
--   ① 替身自己那份 SUMMON（s.peer.m.SUMMON.mine）已经认出来的 → 那个替身的；
--   ② 出生时间（现在 − GetGameTimeSinceCreation）前后谁放过召唤招：我看 ST.p1SummonAt，替身看它那份 st.summonArmAt，
--      出生在放招前 0.5 秒到放招后 SUMMON_BORN_WIN 秒内算，几个都对得上取时间最近的；
--   ③ 谁都没放过 → 不是玩家的（怪的召唤物），返回 nil。
-- 按路径 + 出生时间缓存（名字被新召唤物复用时出生时间对不上，重认）。
MP.SUMMON_BORN_WIN = 5.0
MP.sumOwner = {}
MP.sumOwnerN = 0
local function summonAge(a)
    local ok, v = pcall(function() return a:GetGameTimeSinceCreation() end)
    return ok and tonumber(v) or nil
end
function MP.summonPid(a)
    if not valid(a) then return nil end
    local key = pathOf(a)
    if not key or key == "" then return nil end
    local tn = now()
    local age = summonAge(a)
    local born = age and (tn - age) or nil
    local c = MP.sumOwner[key]
    if c and (not born or not c.born or math.abs(c.born - born) < 0.5) then return c.pid end
    local pid, why
    for id, s in pairs(NETP.side or {}) do
        local m = s.peer and s.peer.m and s.peer.m.SUMMON
        if m and m.mine and m.mine[key] ~= nil then pid, why = id, "替身那份已认出"; break end
    end
    if not pid and born then
        local bestDt
        local function consider(id, castAt)
            castAt = tonumber(castAt)
            if id and castAt and born >= castAt - 0.5 and born <= castAt + MP.SUMMON_BORN_WIN then
                local dt = born - castAt
                if not bestDt or math.abs(dt) < math.abs(bestDt) then pid, bestDt = id, dt end
            end
        end
        consider(myPid(), ST and ST.p1SummonAt)
        for id, s in pairs(NETP.side or {}) do consider(id, s.peer and s.peer.st and s.peer.st.summonArmAt) end
        if pid then why = string.format("出生在放召唤招后 %.1f 秒", bestDt) end
    end
    MP.sumOwnerN = MP.sumOwnerN + 1
    if MP.sumOwnerN % 200 == 0 then MP.sumOwner = {} end
    MP.sumOwner[key] = { pid = pid, born = born }
    -- 证据一起记：出生几秒前、每个人上次放召唤招是几秒前（放的什么），认错时一眼看出来
    local ev = {}
    local function ago(at) return at and string.format("%.1f 秒前", tn - at) or "没放过" end
    ev[#ev + 1] = "你 " .. ago(ST and tonumber(ST.p1SummonAt))
    for id, s in pairs(NETP.side or {}) do
        local st = s.peer and s.peer.st
        ev[#ev + 1] = string.format("%s %s%s", tostring(nameOf and nameOf(id) or id), ago(st and tonumber(st.summonArmAt)),
            (st and st.summonName) and ("（" .. tostring(st.summonName) .. "）") or "")
    end
    out("§499 召唤物 %s 出手：%s；出生 %s，放召唤招：%s", short(a),
        pid and string.format("算 %s 的（%s）", tostring(nameOf and nameOf(pid) or pid), why)
            or (born and "出生前后没人放过召唤招，不算玩家的" or "读不到出生时间，不算玩家的"),
        born and string.format("%.1f 秒前", tn - born) or "?", table.concat(ev, "；"))
    return pid
end

-- §499 挨打者 t0（os.clock）之后挨的每一下按出手者分：返回 { [pid] = 伤害 }, 总伤害, 条数（钩子没挂 / 没记录 = nil）。
-- 每下伤害 = 钩子回调里现读的血量差（同一帧挨好几下也拆得开）；认不出玩家的（怪 / 场景）记在键 0
function MP.takenShares(victim, t0, hp0)
    if not (MP.takenOn() and type(G.takenSince) == "function" and t0) then return nil end
    local ok, hits = pcall(G.takenSince, victim, t0, hp0)
    if not ok or type(hits) ~= "table" or #hits == 0 then return nil end
    local by, total = {}, 0
    for _, h in ipairs(hits) do
        local d = tonumber(h.dmg) or 0
        if d > 0 then
            local pid = h.owner and MP.hitSourcePid(h.owner) or nil
            if not pid and h.owner and tostring(pathOf(h.owner) or ""):find("Summon", 1, true) then pid = MP.summonPid(h.owner) end
            pid = pid or 0
            by[pid] = (by[pid] or 0) + d
            total = total + d
        end
    end
    return by, total, #hits
end

-- §530.2 基础包经 BASEHOOK.mp（= MP）问"我是几号"：以前 MP 上没有 myPid（只在扩展玩法的接口表上），
-- MRES.onPkt 认不出哪条回报是写给我的，对方回报的斩马刀吸血 / 精防 / 普防全丢（12-09 14:49 FFFD 记了 20 多条，我这边一条没收）
function MP.myPid() return myPid() end
-- §530 新版房间挨打方回报 mres= 用：这个玩家的替身在本机最近放的那一招（远端招式号），没有 nil
function MP.peerLastEv(pid)
    local s = NETP.side and NETP.side[pid]
    local ev = s and s.peer and s.peer.lastEv
    return ev and ev.id or nil
end
-- §530 我刚格挡了一下，是谁打的：离我最近、win 秒内出过招的替身（队友不算）。返回 编号, 那一招的远端招式号, 招名
function MP.attackerNear(p1, tn, win)
    local myLoc = loc(p1)
    local best, bestD
    for id, s in pairs(NETP.side or {}) do
        local ev = s.peer and s.peer.lastEv
        local at = math.max(ev and ev.at or -100, s.atkAt or -100)
        local mate = MP.teamsOn and MP.teamsOn(RULE.teams) and RULE.teamOf and RULE.teamOf[id] ~= nil
            and RULE.teamOf[id] ~= 0 and RULE.teamOf[id] == RULE.teamOf[myPid()]
        if valid(s.pup) and not s.idle and not mate and tn - at <= (win or 1.5) then
            local sl = loc(s.pup)
            local d = (myLoc and sl) and d2(myLoc, sl) or math.huge
            if not bestD or d < bestD then best, bestD = id, d end
        end
    end
    if not best then return nil end
    local ev = NETP.side[best].peer and NETP.side[best].peer.lastEv
    return best, ev and ev.id or nil, ev and ev.name or nil
end

-- 12-02：载荷读到的出手者（已确认对不上任何玩家 / 替身）是不是"非玩家"。
-- 召唤物（绝影分身 BP_Monster_Hun_Summon_Double_C 的 Owner 是它自己的 AI 控制器，往上找不到主人）按 MP.summonPid 认：
-- 认出是哪个玩家的就不是非玩家；出生前后没有玩家放过召唤招（怪召出来的）才算非玩家
function MP.isNpcActor(a)
    if not valid(a) then return false end
    if MP.hitSourcePid(a) then return false end
    local p = tostring(pathOf(a) or "")
    if p:find("Summon", 1, true) then return MP.summonPid(a) == nil end
    return true
end
-- 这个挨打者最近 HSRC.WIN 秒内挨的一下是不是怪 / NPC 打的（由 MP.hitsrcPayload 记）
function MP.hitsrcNpc(victim, tn)
    if not valid(victim) then return false end
    local vp = pathOf(victim)
    local r = vp and HSRC.npcBy[vp]
    if not r then return false end
    local at = tonumber(tn) or MP.hitsrcNow()
    local pr = HSRC.byVic[vp]
    if pr and pr.at and pr.at > r.at then return false end      -- 之后又读到了玩家打的那一下
    return at - (r.at or 0) <= HSRC.WIN
end

function MP.hitsrcPayload(victim, tn)
    if not valid(victim) then return nil end
    local vp = pathOf(victim)
    if not vp then return nil end
    local at = tonumber(tn) or MP.hitsrcNow()
    local rec = HSRC.byVic[vp]
    if type(G.hitOwnerOf) == "function" then
        local ok, owner, srcPath = pcall(G.hitOwnerOf, victim)
        if ok and valid(owner) then
            local pid = MP.hitSourcePid(owner)
            if pid then
                rec = { pid = pid, at = at, fn = "payload", srcPath = srcPath, how = "pay" }
                HSRC.byVic[vp] = rec
                HPAY.n = HPAY.n + 1
                if HPAY.logs < 20 then
                    HPAY.logs = HPAY.logs + 1
                    out("§386 命中来源（载荷）：%s → %s（%s）", short(victim), tostring(nameOf and nameOf(pid) or pid), tostring(srcPath or "?"))
                end
                return pid, "pay", rec
            end
            local sp = tostring(pathOf(owner) or ""):find("Summon", 1, true) and MP.summonPid(owner) or nil
            if sp then
                rec = { pid = sp, at = at, fn = "payload", srcPath = srcPath, how = "summon" }
                HSRC.byVic[vp] = rec
                return sp, "summon", rec
            end
            if MP.isNpcActor(owner) then
                HSRC.npcBy[vp] = { at = at, name = short(owner) }
                if HSRC.npcLogs < 20 then
                    HSRC.npcLogs = HSRC.npcLogs + 1
                    out("§386 命中来源（载荷）：%s ← 怪 / NPC %s，不算玩家", short(victim), short(owner))
                end
                return nil, "npc"      -- 这一下是怪打的：别再往下拿 1.5 秒内上一个玩家的记录顶上（12-02 补）
            end
        end
    end
    -- §499 钩子挂着：这一拍没有记录 = 不是谁打的（自伤 / 模组改血），不拿旧记录顶
    if MP.takenOn() then return nil end
    -- 这一拍没读到：用 1.5 秒内该挨打者最后一条载荷记录（多半就是打死它的那一下）。
    -- 不要退回"附近哪个 AI 刚出过招"——11-18 实测那会把玩家的击杀记到 AI 头上。
    if rec and rec.pid and at - (rec.at or 0) <= HSRC.WIN then return rec.pid, rec.how or "pay", rec end
    return nil
end

-- 装钩子（只装一次；之后 5 秒最多重试一次开关）。返回是否生效
function MP.installHitsrc()
    if HSRC.on then return true end
    local t = os.time()
    if HSRC.tryAt and t - HSRC.tryAt < 5 then return false end
    HSRC.tryAt = t
    if type(G.hitsrcInstall) ~= "function" then
        HSRC.why = "适配层没有 hitsrcInstall"
        return false
    end
    local ok, on, why = pcall(function() return G.hitsrcInstall({ sink = MP.hitsrcSink }) end)
    if not ok then
        HSRC.why = tostring(on)
        return false
    end
    HSRC.why = why
    HSRC.on = on == true
    if HSRC.on then
        if not HSRC.said then
            HSRC.said = true
            out("§386 伤害出手者：就用游戏报的出手者（%s）", tostring(why or ""))
        end
    elseif not HSRC.warned then
        HSRC.warned = true
        out("§386 伤害出手者：没就绪（%s），继续用原来的猜测", tostring(why or HSRC.why))
    end
    return HSRC.on
end

-- 倒下诊断：最后一段伤害记给谁 / 依据 / 我离挨打者多远 / 最近友方替身多远 / 我最近一招多久前
-- kind = "ai" / "me"；killer / how 只在 kind = "me" 时给（ruleTick 已经算好的凶手）
function MP.hitsrcDiag(kind, victim, tn, killer, how)
    if not valid(victim) then return end     -- §386 载荷路径不挂钩子，HSRC.on 关着也要写诊断
    local at = tonumber(tn) or MP.hitsrcNow()
    local vp = pathOf(victim)
    if not vp then return end
    -- 同一个挨打者 1 秒内只写一行（AI 可能同一帧被多段打死）
    if HSRC.lastDiag[vp] and at - HSRC.lastDiag[vp] < 1.0 then return end
    HSRC.lastDiag[vp] = at
    local idx = nil
    for _, s in ipairs(NETP.list or {}) do
        if valid(s.pup) and hsrcSame(s.pup, victim) then idx = s.idx; break end
    end
    local who, why, dmg = killer, how, nil
    local bestAt = 0
    if kind == "ai" and idx then
        -- 取 mtd / mta 里最新的那一段（不能只看 mtd：可能我 5 秒前打过一下，最后是别的 AI 打死的）
        local best, bestHow
        local pre = tostring(idx) .. ":"
        for k, e in pairs(RULE.mtd or {}) do
            if type(k) == "string" and k:sub(1, #pre) == pre and (not best or (e.at or 0) > (best.at or 0)) then
                best, bestHow = e, "mtd"
            end
        end
        for _, e in pairs(RULE.mta or {}) do
            if e.vic == idx and (not best or (e.at or 0) > (best.at or 0)) then
                best, bestHow = e, "mta"
            end
        end
        if best then
            bestAt = best.at or 0
            if bestHow == "mtd" then
                who, why, dmg = myPid(), best.how or "window", best.dmg          -- mtd 只由本机自己造成：记给"你"
            else
                who, why, dmg = best.atk, best.how or "mta", best.dmg
            end
        end
    end
    local rec = HSRC.byVic[vp]
    if rec and at - (rec.at or 0) > 5.0 then rec = nil end     -- 太老的记录不写进诊断（窗口只有 1.5 秒）
    -- 钩子记录比 mtd / mta 还新：最后一段就是它（我挨打时 killer 也是按 src 选的，这里再兜一次）
    if rec and rec.pid and (rec.at or 0) >= bestAt and ((kind == "me" and rec.pid ~= myPid()) or idx) then
        who, why, dmg = rec.pid, "src", rec.dmg
    end
    local p1 = getP1()
    local vl = loc(victim)
    local pl = valid(p1) and loc(p1) or nil
    local myD = (pl and vl) and d2(pl, vl) or nil
    local nearName, nearD
    for _, o in ipairs(NETP.list or {}) do
        if o.idx ~= idx and valid(o.pup) and factionFor and factionFor(o) == FRIEND then
            local ol = loc(o.pup)
            local d = (ol and vl) and d2(ol, vl) or nil
            if d and (not nearD or d < nearD) then nearName, nearD = nameOf(o.idx), d end
        end
    end
    local atkAt
    if ctx.myAtkInfo then local _, a = ctx.myAtkInfo(); atkAt = a end
    local age = atkAt and (at - atkAt) or nil
    local parts = {}
    parts[#parts + 1] = string.format("%s 倒下", kind == "me" and "我" or (idx and nameOf(idx) or "挨打者"))
    parts[#parts + 1] = string.format("最后一段记给 %s（依据 %s%s）", who and nameOf(who) or "无",
        tostring(why or "无"), dmg and string.format("，%.0f", dmg) or "")
    if rec then
        parts[#parts + 1] = string.format("钩子记录 %s（%s，%.1f 秒前%s）",
            rec.pid and nameOf(rec.pid) or "读不到", tostring(rec.fn or "?"), at - (rec.at or at),
            rec.dmg and string.format("，%.0f 伤害", rec.dmg) or "")
    else
        parts[#parts + 1] = "钩子记录 无"
    end
    parts[#parts + 1] = string.format("我离挨打者 %s", myD and string.format("%.0f", myD) or "?")
    parts[#parts + 1] = string.format("最近友方替身 %s 离 %s", nearName or "无", nearD and string.format("%.0f", nearD) or "?")
    parts[#parts + 1] = string.format("我最近一招 %s", age and string.format("%.1f 秒前", age) or "无")
    out("§386 受击归属：%s", table.concat(parts, "；"))
end

function MP.aiSet()
    local s = ctx.session and ctx.session() or {}
    local map, list = {}, {}
    for idStr in (s.mpai or ""):gmatch("(%d+)") do
        local id = tonumber(idStr)
        if id and id > 0 and not map[id] then
            map[id] = true
            list[#list + 1] = id
        end
    end
    table.sort(list)
    return map, list
end

function MP.isAiPid(pid)
    pid = tonumber(pid)
    if not (pid and pid > 0) then return false end
    local set = MP.aiSet()
    if set[pid] then return true end
    local side = NETP.side[pid]
    if side and type(side.nick) == "string" and side.nick:sub(1, 4) == "[AI]" then return true end
    local s = ctx.session and ctx.session() or {}
    for idStr, nm in (s.mpl or ""):gmatch("(%d+):([^,]*)") do
        if tonumber(idStr) == pid and nm:sub(1, 4) == "[AI]" then return true end
    end
    return false
end

local function aiPrefixed(pid, nm)
    if ctx and ctx.roster and ctx.roster.ai then return ctx.roster.ai(nm, MP.isAiPid(pid)) end     -- 12-08 §522 3g 基础包 ROSTER（同下面）
    if type(nm) ~= "string" then nm = "" end
    if MP.isAiPid(pid) and nm:sub(1, 4) ~= "[AI]" then
        return nm == "" and "[AI]" or ("[AI] " .. nm)
    end
    return nm
end

local function aiSpotFromPlan(target, fallback)
    if not target then target = fallback end
    if not target then return { X = 0.0, Y = 0.0, Z = 0.0, yaw = 0.0 } end
    local tx = tonumber(target.X or target.x) or 0.0
    local ty = tonumber(target.Y or target.y) or 0.0
    local tz = tonumber(target.Z or target.z) or 0.0
    local p1 = getP1 and getP1()
    if valid(p1) and G.floorBelow then
        local hasF, fz = G.floorBelow(p1, { X = tx, Y = ty, Z = tz + 100.0 }, 800.0)
        if hasF and fz then tz = fz + 30.0 end
    end
    return { X = tx, Y = ty, Z = tz, yaw = tonumber(target.yaw) or 0.0 }
end

local function live() local sp = ctx.spec and ctx.spec(); return sp and sp._live end

-- §287 多人替身走对战替身那一套（同观战 §223.1）：每个远端玩家一份 PEER 状态（main.lua 的全局 PEER；ctx.peer 优先，测试注入用）。
-- §223 起观战的 pktApply 对 s.live 只记血条的数就返回（招式等交给 PEER.recv），多人这边一直借它 → 替身只跟位置、不出招 / 不换装（11-13 审查）。
-- 有 PEER 时：出招 / 受击 / 破防 / 喝药 / 技能内动作 / 换装 / 皮肤 / 武器效果 / 被动 / att= 攻击属性 / 锁定 / 空中 / 闪避方向 / 异常状态 /
-- 蓄力松手 / 召唤物 / 位置（NPM 严格跟随）全由 NET.recvOne + NET.drive 做；下面的 followOne / walkTurn / dressOne 只在没有 PEER 时兜底
local function peerMod() local p = ctx.peer or rawget(_G, "PEER"); return type(p) == "table" and type(p.new) == "function" and p or nil end
MP.TGT_RANGE, MP.TGT_ANGLE = 3000.0, 75.0

-- 等游戏真正把角色放到包位置附近，再交给 PEER。冷生成时偶尔会得到留在原点的角色。
function MP.initialPlace(pup, pos)
    local function near(cur)
        return cur and type(cur.X) == "number" and type(cur.Y) == "number" and type(cur.Z) == "number"
            and d2(cur, pos) <= 300.0 and math.abs(cur.Z - pos.Z) <= 300.0
    end
    if near(loc(pup)) then return true end
    pcall(function() pup:K2_SetActorLocation(pos, false, {}, true) end)
    return near(loc(pup)) == true
end

local function netSpawn(pid, t, tn)
    local retry = NETP.spawnRetry[pid]
    if retry and tn < retry.at then return nil, "等待替身位置就绪" end
    local x, y, z = tonumber(t.x), tonumber(t.y), tonumber(t.z)
    if not (x and y) then return nil end
    local p1 = getP1()
    local l = valid(p1) and loc(p1)
    local pos = { X = x, Y = y, Z = (z or (l and l.Z) or 0) + 50.0 }
    local key = "n" .. pid
    local pup, ctl, placed = spawnOne(key, pos, true)
    if not valid(pup) then
        NETP.spawnRetry[pid] = { at = tn + 1.0, tries = retry and retry.tries or 0 }
        if not NETP.warned[pid] then NETP.warned[pid] = true; out("!! 多人：%d 号的替身生成失败", pid) end
        return nil, "替身生成失败"
    end
    if not placed then
        local tries = (retry and retry.tries or 0) + 1
        NETP.spawnRetry[pid] = { at = tn + (tries < 4 and 0.5 or 2.0), tries = tries }
        pcall(function() pup:SetActorHiddenInGame(true) end)
        pcall(function() pup:SetActorEnableCollision(false) end)
        -- 同一对象等一拍再试。两次仍摆不动时最多换两个新对象，免得每包都造空壳。
        if tries == 2 or tries == 4 then MP.store[key] = nil end
        if tries <= 4 then out("多人：%d 号替身位置未就绪（第 %d 次），稍后重试", pid, tries) end
        return nil, "等待替身位置就绪"
    end
    NETP.spawnRetry[pid] = nil
    local s = { idx = pid, tag = pid .. "号", pup = pup, ctl = ctl, sub = {}, cnt = {}, live = true, ax = pos.X, ay = pos.Y, az = pos.Z,
                name = pid .. "号", cm = rawProp(pup, "CharacterMovement"), lockComp = rawProp(pup, "LockViewTarget") }
    NETP.spawnAt = now()       -- 饰品去重只在替身刚生成后的一阵子做（MP.accWindow）
    local fac = factionFor and factionFor(s) or FOE
    local okF = setFaction(pup, fac)
    G.noStealthByGE(pup, "多人 " .. s.tag .. " 锁血")
    local PM = peerMod()
    if PM then s.peer = PM.new(s.tag, pup, ctl) end     -- §287 这个替身自己那份"对战替身"状态
    NETP.side[pid] = s
    NETP.list = {}
    for _, v in pairs(NETP.side) do NETP.list[#NETP.list + 1] = v end
    table.sort(NETP.list, function(a, b) return a.idx < b.idx end)
    out("多人：%d 号的替身生成（阵营 %s%s，和你的关系 %s；%s）", pid, fac, okF and "" or " 设置失败", valid(p1) and relation(pup, p1) or "?",
        s.peer and "走对战替身那一套" or "!! 没有 PEER，只跟位置")
    return s
end

local function netIdle(s, on, why)
    if s.idle == on then return end
    s.idle = on
    s.lodTier = nil      -- 12-02：藏 / 显示由这里管，替身分档下次从头定（别留着"藏起来那档"却已经显示了）
    -- §320 藏起来时挪到头顶外、停移动（§226：只藏 + 关碰撞还能被锁定，对局里藏起来的观众也会被正在打的人锁上）；
    -- 显示时摆回最新的包位置（没包就回原处）、恢复走路，再显示
    local cm = rawProp(s.pup, "CharacterMovement")
    if on then
        s.stashFrom = loc(s.pup)
        if valid(cm) then pcall(function() cm:DisableMovement() end) end
        if G.stashAway then G.stashAway(s.pup) end
    else
        local t = s.last or {}
        local x, y, z = tonumber(t.x), tonumber(t.y), tonumber(t.z)
        local back = (x and y and z) and { X = x, Y = y, Z = z + 50.0 } or s.stashFrom
        if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end
        if back then pcall(function() s.pup:K2_SetActorLocation(back, false, {}, true) end) end
        s.stashFrom = nil
    end
    pcall(function() s.pup:SetActorHiddenInGame(on) end)
    pcall(function() s.pup:SetActorEnableCollision(not on) end)
    if on then
        if s.barReg then G.bossBarHide(s.pup) end
        s.barReg, s.bar, s.barMiss = false, nil, 0
        if tagDrop then tagDrop(s) end
    end
    out("多人 %s：%s", s.tag, why or (on and "没包了 / 不在这张图，藏起来" or "又有包了，显示"))
end

local function netDrop(s, why)
    if s.barReg then G.bossBarHide(s.pup) end
    if NETP.boss == s then NETP.boss = nil end
    if tagDrop then tagDrop(s) end
    if s.followReady then G.rootMotionScale(s.pup, 1.0) end
    hideOne(s.pup)
    NETP.side[s.idx] = nil
    if NETP.pmap then NETP.pmap[s.idx] = nil end
    local keep = {}
    for _, v in ipairs(NETP.list) do if v ~= s then keep[#keep + 1] = v end end
    NETP.list = keep
    out("多人：%s 的替身收起（%s）", s.tag, why)
end

function MP.netStop(why)
    NETP.feedDiag, NETP.spawnRetry = nil, {}
    NETP.fps, NETP.fpsNow, NETP.farAuto, NETP.farAt, NETP.farOffAt, NETP.farHold = nil, nil, nil, nil, nil, nil     -- 12-02 帧率自动开关：每个房间从头算
    if MP.LOD and MP.LOD.farReset then MP.LOD.farReset() end      -- 12-08 §520 1e 基础包那份也从头算
    if not NETP.on and not (RULE and MODEX.flag("detached") and RULE.st ~= "idle") then return end
    NETP.on = false
    NETP.noMpAt = nil
    BOX__.lastHostPid = nil
    for _, s in ipairs(NETP.list) do
        if s.barReg then G.bossBarHide(s.pup) end
        if tagDrop then tagDrop(s) end
        if s.followReady then G.rootMotionScale(s.pup, 1.0) end
        hideOne(s.pup)
    end
    NETP.boss = nil
    NETP.side, NETP.list = {}, {}
    if inMatch and inMatch() and enter then enter("idle", now(), "多人断开: " .. tostring(why or "")) end
    -- 12-02 双开实测：对局中断开（enter idle 把这局的 epoch 记成作废）→ 重进同一个房间，房主发的还是这局，
    -- hostState 按作废全丢，一直停在"没开打"：不刷怪、没有"关掉只观战 · 中途加入"那行。作废名单只用来挡同一个房间里
    -- 打完那局的迟到包，离开房间就清掉
    local nRet = 0
    for _ in pairs(MODEX.retired) do nRet = nRet + 1 end
    MODEX.retired, RULE.modeEpoch, RULE.epochBase = {}, nil, nil
    RULE.seatKey, RULE.seatWait = {}, {}      -- 12-23 编号只在一间房里有意义
    if MP.NEXT then MP.NEXT.reset() end
    MP.hostSolo, MP.hostSoloEnd, MP.hostSeen, MP.pname = nil, nil, nil, nil
    MP.hostIdleMode = nil      -- 12-02 上一间房房主选的玩法
    if nRet > 0 then out("多人：离开房间，清掉作废的局号 %d 个（重进同一局能接上）", nRet) end
    if MP.rule and MP.rule.st ~= "idle" then MP.rule.st, MP.rule.parts, MP.rule.my, MP.rule.deaths = "idle", {}, 0, 0 end
    if MP.rule then MP.rule.protTill, MP.rule.leashTill = nil, nil end
    if MP.rule then
        MP.rule.mtd, MP.rule.aiState, MP.rule.aiAutoSynced = {}, {}, nil
    end
    if MP.hsrc then MP.hsrc.byVic, MP.hsrc.now, MP.hsrc.lastDiag = {}, nil, {} end     -- §386 旧世界的出手记录作废
    if restoreSpeed then restoreSpeed() end
    if clearAllBuffFx then clearAllBuffFx() end
    if MP.specStopX then MP.specStopX() end
    local p1 = getP1()
    if NETP.locked and valid(p1) then G.unlockSelf(p1, "多人联机结束") end
    NETP.locked = nil
    pcall(MP.cfgLoad)
    if ctx.restoreLocalRules then ctx.restoreLocalRules() end
    out("多人联机结束（%s）", why or "")
end

-- ---- 每帧 / 每次逻辑的几块，分开计时（[耗时] 里的"·多人*"，§82 PROF）。11-10 18:08 第一次实测：2 个替身时
-- 多人模块 84–113 ms/秒、收包 41–59 ms/秒、饰品去重 35–58 ms/秒，帧率 97 → 45–60
local function wrap(name, fn) return ctx.prof and ctx.prof(name, fn) or fn end

-- §251.2 多人替身自己的跟随预处理 / 一步计算。原来借观战的 SP.followPrep / SP.followStep，0.34 §223.2 把观战改走对战的
-- NET.drive + NPM 后那两个函数删了（integ/0.35 冒烟：pbz_multi.lua:589 每帧 followStep 为 nil）。这里照 9f87d2c 删掉前的原文搬成本地，
-- 多人替身的位置跟随和 mesh 分支上测过的一致；以后多人替身也并进 NET.drive 时整段删掉
local FOLLOW_K, FOLLOW_SNAP, FOLLOW_AHEAD = 14.0, 600.0, 0.25
local FOLLOW_VMAX, FOLLOW_XMAX = 10000.0, 400.0
local function followPrep(s)
    if s.followReady then return end
    s.followReady = true
    local ok, how = G.rootMotionScale(s.pup, 0.0)
    local cm = rawProp(s.pup, "CharacterMovement")
    if valid(cm) then
        pcall(function() cm.MaxWalkSpeed = math.max(tonumber(rawProp(cm, "MaxWalkSpeed")) or 0, 1400.0) end)
        pcall(function() cm.MaxAcceleration = math.max(tonumber(rawProp(cm, "MaxAcceleration")) or 0, 6000.0) end)
    end
    out("多人 %s：严格跟随位置（根运动关 %s：%s）", tostring(s.name or s.tag or "?"), ok and "成功" or "失败", tostring(how))
end
local function followStep(cur, aim, tn, dt)
    local age = math.max(tn - aim.at, 0)
    local a = math.min(age, FOLLOW_AHEAD)
    local vx, vy = aim.vx or 0, aim.vy or 0
    local v = math.sqrt(vx * vx + vy * vy)
    if v > FOLLOW_VMAX then vx, vy = vx / v * FOLLOW_VMAX, vy / v * FOLLOW_VMAX end
    local ex, ey = vx * a, vy * a
    local e = math.sqrt(ex * ex + ey * ey)
    if e > FOLLOW_XMAX then ex, ey = ex / e * FOLLOW_XMAX, ey / e * FOLLOW_XMAX end
    local ax, ay = aim.X + ex, aim.Y + ey
    local cx, cy = cur.X, cur.Y
    dt = math.min(math.max(dt, 0), 0.1)
    if age < FOLLOW_AHEAD then cx, cy = cx + vx * dt, cy + vy * dt end
    local dx, dy = ax - cx, ay - cy
    local err = math.sqrt((ax - cur.X) ^ 2 + (ay - cur.Y) ^ 2)
    if err > FOLLOW_SNAP then return ax, ay, true, err end
    local k = math.min(1.0, FOLLOW_K * math.max(dt, 0))
    return cx + dx * k, cy + dy * k, false, err
end
MP._followStep = followStep     -- 测试用

-- §538 房主（MP.wire 交手中）报每个 AI 替身还在不在放招：mpab=<AI 编号>:<1 还挂着攻击技能 / 0 没有>:<替身收到的最后一个招式号>,…
-- （1v1 的 trainBusy= 只有一个替身、多人房不发 → 多人房 AI 不等招放完就出下一招，12-22 用户实测）。
-- 招式号让 AI 分得清"没在放"是放完了、还是刚发的招替身还没收到。读不到的不报，联机程序按保守间隔出招：
-- 替身没了 / 藏着、倒下、只同步位置 / 藏起来那两档（根本不放招）、技能列表读不出来。
-- 每个 AI 每 AB_EVERY 个包读一次（按编号错开），收到新招那一包马上读
MP.AB_EVERY = 3
function MP.aiBusyWire(tn)
    if not ctx.attackBusy then return "" end
    MP.abN = (MP.abN or 0) + 1
    local PM, arr = peerMod(), {}
    for _, s in ipairs(NETP.list or {}) do
        if s.peer and RULE.aiState and RULE.aiState[s.idx] then
            local v
            if valid(s.pup) and not s.idle and not s.fallen and s.lodTier ~= "pos" and s.lodTier ~= "hide" then
                local ev = PM and PM.get and tonumber(PM.get(s.peer, "NET", "lastEvIn")) or 0
                if ev ~= s.abEv or (MP.abN + s.idx) % MP.AB_EVERY == 0 then
                    s.abBusy, s.abEv = ctx.attackBusy(s.pup), ev
                end
                v = s.abBusy
            else
                s.abBusy, s.abEv = nil, nil
            end
            if v ~= nil then arr[#arr + 1] = string.format("%d:%d:%d", s.idx, v and 1 or 0, s.abEv) end
        end
    end
    return #arr > 0 and ("mpab=" .. table.concat(arr, ",") .. "\n") or ""
end

-- 主脚本之后会把下面这些换成计时包装（PROF.wrap），换完同步过来，段里自己调用时也走包装（和搬出来之前一样）
PARTSYNC = PARTSYNC or {}; PARTSYNC["pbz_multi_hitsrc"] = function(k, v) if k == "RULE" then RULE = v elseif k == "factionFor" then factionFor = v elseif k == "clearAllBuffFx" then clearAllBuffFx = v elseif k == "restoreSpeed" then restoreSpeed = v elseif k == "inMatch" then inMatch = v elseif k == "nameOf" then nameOf = v elseif k == "enter" then enter = v elseif k == "tagDrop" then tagDrop = v end end
return hsrcSame, aiPrefixed, aiSpotFromPlan, live, peerMod, netSpawn, netIdle, netDrop, wrap, followPrep, followStep
end
