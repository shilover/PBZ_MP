-- base_summonsync.lua —— §469 召唤物动作同步：挨打方说了算，召唤方只当木偶播（docs/SUMMON_SYNC_469_PLAN.md）
-- 用户 11.29："所有召唤类的影武和武器技能（比如绝影的召唤分身），统一做动作同步"。
-- 以前两台机器上的召唤物各自由游戏 AI 驱动：召唤方（A）看到的分身和挨打方（B）那边打人的分身（B 游戏里替身召出来的）各走各的。
-- 伤害一直是挨打方的游戏判（B 那边的分身打 B）。现在：
--   B（挨打方）：替身召出来的召唤物（SUMMON.mine，§94 / §242 认出的）里类名是 BP_Monster_*_Summon* 的，
--                每 ~0.1 秒把位置 / 朝向 / 蒙太奇 / 播到哪 / 血量比例写进状态包 smn=（只在对方带 smv=1、我在倒计时 / 交手、对方不是本地 AI 时）
--   A（召唤方）：我放召唤招后 0.3–3 秒扫一遍我自己的召唤物（按存在时间对上这一招），对方 smn= 到了就按 (招式号, 类名) 配对：
--                停掉游戏 AI（BrainComponent:StopLogic）、关根运动、锁血，按包里的位置 / 蒙太奇播；1 秒没包 / 回合切换还给游戏 AI，
--                对方那边没了的藏起来 + 关碰撞（不销毁：删角色有崩溃前科，等寿命 GE 自己收）
-- 配对 ID = A 放这一招的招式号（B 那边替身放出来时日志写"远端#<号>"，pupAction 记下来 → ST.summonArmId）+ 同类序号
-- 线格式：smv=1（每包）；smn=<号>.<序号>:<类>:<x>:<y>:<z>:<yaw>:<蒙太奇|->:<播到哪>:<血量比例>;…（最多 6 条，没有写 smn=-）
-- 旧版不认这两个键 → 照旧（各自 AI）。总开关 net/summon_sync_off.txt：两头不发不收、已接管的全部还给游戏 AI；
-- 锁血单独关 net/summon_lock_off.txt。不挂钩子、不用 ForEachProperty、不销毁角色，每个引擎调用都 pcall，碰角色前先 valid。
return function(ctx)
local NET, ST, G = ctx.NET, ctx.ST, ctx.G
local function out(...) return ctx.out(...) end
local valid = function(a) return a ~= nil and G.valid(a) end
local function short(a) local ok, s = pcall(G.short, a); return ok and tostring(s) or "?" end

local S = { CLS_OK = "^BP_Monster_.+_Summon", MAX = 6, SCAN_FROM = 0.3, SCAN_TO = 3.0, SCAN_EVERY = 6, RX_TIMEOUT = 1.0,
            EXTRAP = 0.15, SNAP = 500.0, PULL = 60.0, LERP = 0.35, INPUT_FULL = 300.0, POS_TOL = 0.25, HP_TOL = 0.05,
            WIRE_EVERY = 3, LOG_MAX = 8, OFF_EVERY = 5.0, PRUNE_EVERY = 30,
            OFF = (ctx.NET_DIR or "net") .. "/summon_sync_off.txt", LOCK_OFF = (ctx.NET_DIR or "net") .. "/summon_lock_off.txt",
            casts = {}, items = {}, seen = {}, nSeen = 0, noMt = {}, rsmv = false, rx = nil, rxPrev = nil, rxAt = -100, rxSeq = 0,
            wireN = 0, wireStr = nil, logs = 0, offV = false, offAt = nil }

local function fileExists(p)
    local f = io.open(p, "r")
    if f then f:close(); return true end
    return false
end

-- 总开关（不每帧读盘：最多 OFF_EVERY 秒看一次）
function S.off(tn)
    tn = tn or 0
    if S.offAt == nil or tn - S.offAt >= S.OFF_EVERY or tn < S.offAt then
        S.offAt = tn
        local v = fileExists(S.OFF)
        if v ~= S.offV then out("§469 召唤物同步%s（net/summon_sync_off.txt）", v and "关了" or "开着") end
        S.offV = v
    end
    return S.offV
end

-- 每局最多 LOG_MAX 行的日志（releaseAll 清零）
local function logN(fmt, ...)
    if S.logs >= S.LOG_MAX then return end
    S.logs = S.logs + 1
    out(fmt, ...)
end

function S.clsShort(cls)
    return (tostring(cls or "?"):gsub("^BP_Monster_", ""):gsub("_C$", ""))
end
function S.clsOk(cls) return type(cls) == "string" and cls:find(S.CLS_OK) ~= nil end

local function locOf(a)
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    if ok and l then return l end
    return nil
end

-- ============================================================ 编解码
-- e = { id, k, cls(短名), x, y, z, yaw, mt(短名或 nil), pos, hp }
function S.encodeOne(e)
    return string.format("%d.%d:%s:%.0f:%.0f:%.0f:%.0f:%s:%.2f:%.2f", e.id, e.k, e.cls, e.x, e.y, e.z, e.yaw,
        (e.mt and e.mt ~= "") and e.mt or "-", e.pos or 0, e.hp or 1)
end
function S.decode(smn)
    local list = {}
    if smn == nil or smn == "" or smn == "-" then return list end
    for part in smn:gmatch("[^;]+") do
        local f = {}
        for x in (part .. ":"):gmatch("([^:]*):") do f[#f + 1] = x end
        local id, k = (f[1] or ""):match("^(%d+)%.(%d+)$")
        local x, y, z, yaw = tonumber(f[3]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6])
        if id and f[2] and f[2] ~= "" and x and y and z then
            list[#list + 1] = { id = tonumber(id), k = tonumber(k), key = id .. "." .. k, cls = f[2], x = x, y = y, z = z,
                                yaw = yaw or 0, mt = (f[7] and f[7] ~= "-" and f[7] ~= "") and f[7] or nil,
                                pos = tonumber(f[8]) or 0, hp = tonumber(f[9]) }
        end
    end
    return list
end

-- ============================================================ B（挨打方）：发 smn=
-- 对方带没带 smv=1（收包时记）
function S.setPeer(v) S.rsmv = (v == "1" or v == true) end

function S.wire(p1, tn)
    if S.off(tn) then return "" end
    local head = "smv=1\n"
    if not S.rsmv or NET.rai or not (ctx.inMatch and ctx.inMatch()) then S.wireStr = nil; return head end
    S.wireN = S.wireN + 1
    if S.wireStr and S.wireN % S.WIRE_EVERY ~= 1 then return head .. S.wireStr end
    local mine, arm = nil, nil
    if ctx.oppSummons then mine, arm = ctx.oppSummons() end
    if mine == nil then S.wireStr = nil; return head end     -- 多人房（不是对决选手）：不发
    if next(mine) == nil then
        S.wireStr = "smn=-\n"
        return head .. S.wireStr
    end
    local me = valid(p1) and locOf(p1) or nil
    local list = {}
    for path, a in pairs(mine) do
        local r = arm and arm[path]
        if type(r) == "table" and r.id and r.cls and S.clsOk(r.cls) and valid(a) then
            local l = locOf(a)
            if l then
                local yaw = 0
                pcall(function() yaw = a:K2_GetActorRotation().Yaw or 0 end)
                local mt, pos = nil, 0
                pcall(function() local _, _, n, p = G.activeMontage(a); mt, pos = n, p or 0 end)
                local hp = 1
                pcall(function()
                    local h, hm = ctx.attrOf(a, "Health"), ctx.attrOf(a, "Health_Max")
                    if h and hm and hm > 0 then hp = math.max(0, math.min(1, h / hm)) end
                end)
                local d = me and ((l.X - me.X) ^ 2 + (l.Y - me.Y) ^ 2) or 0
                list[#list + 1] = { id = r.id, k = r.k or 1, cls = S.clsShort(r.cls), x = l.X, y = l.Y, z = l.Z, yaw = yaw,
                                    mt = mt, pos = pos, hp = hp, d = d }
            end
        end
    end
    table.sort(list, function(u, v) return u.d < v.d end)            -- 超过 MAX 只发离我最近的
    while #list > S.MAX do table.remove(list) end
    table.sort(list, function(u, v) if u.id ~= v.id then return u.id < v.id end return u.k < v.k end)
    local parts = {}
    for i, e in ipairs(list) do parts[i] = S.encodeOne(e) end
    S.wireStr = "smn=" .. (#parts > 0 and table.concat(parts, ";") or "-") .. "\n"
    return head .. S.wireStr
end

-- B：替身召出来的召唤物认出来时（SUMMON.step）记它是对方哪一招召的、同类第几个。arm 是这个替身那份 SUMMON.arm
function S.noteArm(arm, path, id, cls)
    if not (arm and path and id) then return end
    local k = 1
    for _, r in pairs(arm) do
        if type(r) == "table" and r.id == id and r.cls == cls then k = math.max(k, (r.k or 0) + 1) end
    end
    arm[path] = { id = id, cls = cls, k = k }
end

-- ============================================================ A（召唤方）：收 smn=
function S.recv(smn, tn)
    if smn == nil then return end
    if S.off(tn) then return end
    local list = S.decode(smn)
    local by = {}
    for _, e in ipairs(list) do by[e.key] = e end
    S.rxPrev, S.rx, S.rxAt, S.rxSeq = S.rx, { at = tn, list = list, by = by }, tn, S.rxSeq + 1
end

-- 我放出一招（ULT.emit）。是召唤招、对方会发 smn= 才记
function S.onMyCast(evId, n, tn)
    if not (evId and n) or not S.rsmv then return end
    local SM = ctx.summon and ctx.summon()
    if not (SM and SM.armName and SM.armName(n)) then return end
    if S.off(tn) then return end
    S.casts[#S.casts + 1] = { id = evId, n = n, at = tn }
    while #S.casts > 4 do table.remove(S.casts, 1) end
end

-- 放召唤招后 SCAN_FROM–SCAN_TO 秒、每 SCAN_EVERY 次驱动扫一遍我自己的召唤物
function S.scanMine(p1, tn)
    local SM = ctx.summon and ctx.summon()
    if not SM then return 0 end
    local active = {}
    for _, c in ipairs(S.casts) do
        local dt = tn - c.at
        if dt >= S.SCAN_FROM and dt <= S.SCAN_TO then active[#active + 1] = c end
    end
    if #active == 0 then return 0 end
    if S.nSeen > 3000 then S.seen, S.nSeen = {}, 0 end
    local okL, list = pcall(G.factionActors, S.seen)
    if not okL or type(list) ~= "table" then return 0 end
    local n = 0
    for _, e in ipairs(list) do
        if e.cls and e.path and not S.seen[e.path] and not S.items[e.path] then
            local why = nil
            if not S.clsOk(e.cls) then why = "类名"
            elseif SM.never and SM.never(e) then why = "never"
            elseif (SM.mine and SM.mine[e.path]) or (ctx.otherSummon and ctx.otherSummon(e.path)) then why = "替身的" end
            if why then
                S.seen[e.path], S.nSeen = true, S.nSeen + 1
            elseif valid(e.actor) then
                local age = SM.ageOf and SM.ageOf(e.actor)
                local slack = SM.AGE_SLACK or 0.5
                local cast = nil
                for i = #active, 1, -1 do        -- 最近那一招优先；存在时间比这招放出还长的不是这招召的
                    local c = active[i]
                    if age == nil or age <= tn - c.at + slack then cast = c; break end
                end
                local fac = "?"
                pcall(function() fac = G.factionName(e.actor, e.fc) end)
                if not cast then
                    S.seen[e.path], S.nSeen = true, S.nSeen + 1          -- 放之前就在（别人的 / 上一招的）
                elseif fac ~= "Faction.Player" then
                    S.seen[e.path], S.nSeen = true, S.nSeen + 1          -- 不是我这边的阵营（替身的已改成敌对）
                elseif ctx.pupArmNear and ctx.pupArmNear(e.actor, p1, tn) then
                    -- 替身也刚放了召唤、这个离替身更近：先不认（SUMMON.step 多半马上认走），下一遍再看
                else
                    S.seen[e.path], S.nSeen = true, S.nSeen + 1
                    S.items[e.path] = { path = e.path, actor = e.actor, id = cast.id, cls = S.clsShort(e.cls), age = age or 0,
                                        st = "free", at = tn }
                    n = n + 1
                    out("§469 我的召唤物 %s（%s）认作 #%d %s 召的（存在 %.2f 秒）", short(e.actor), S.clsShort(e.cls), cast.id,
                        tostring(cast.n), age or -1)
                end
            end
        end
    end
    return n
end

-- ============================================================ A：接管 / 还回去
function S.link(it, e, how, tn)
    local a = it.actor
    if not valid(a) then S.items[it.path] = nil; return false end
    -- 只停行为树逻辑、不关 tick（12-08 §523 适配层通用的 G.aiStop，没有行为树算停不了；老适配层 / 假 G 没有时照旧）
    local okS, errS = pcall(function()
        if G.aiStop then
            if not G.aiStop(a, "PBZ_MP §469", true) then error("没有 AI 行为树") end
        else a:GetController().BrainComponent:StopLogic("PBZ_MP §469") end
    end)
    if not okS then
        it.st = "nolink"
        logN("§469 未配对：%s 停不了游戏 AI（%s），不驱动、照旧由 AI 打", short(a), tostring(errS))
        return false
    end
    pcall(G.rootMotionScale, a, 0)
    it.locked = false
    if not fileExists(S.LOCK_OFF) and G.noStealthByGE then
        local okG, r = pcall(G.noStealthByGE, a, "§469 召唤物木偶")
        it.locked = okG and r and true or false
    end
    it.st, it.key, it.linkAt, it.seenSeq = "linked", e.key, tn, nil
    out("§469 接管 %s ↔ 对方 #%s %s（%s；锁血 %s）", short(a), e.key, e.cls, how, it.locked and "是" or "否")
    return true
end

local function unlock(it, why)
    if it.locked and ctx.unlock then pcall(ctx.unlock, it.actor, why) end
    it.locked = false
end

-- 还给游戏 AI（只对接管着的；藏起来的不动）
function S.release(it, why)
    if it.st ~= "linked" then return end
    it.st, it.key = "free", nil
    local a = it.actor
    if not valid(a) then S.items[it.path] = nil; return end
    if G.aiWake then pcall(G.aiWake, a, true)      -- 12-08 §523 只 RestartLogic（不动 tick，同原来）
    else pcall(function() a:GetController().BrainComponent:RestartLogic() end) end
    pcall(G.rootMotionScale, a, 1)
    unlock(it, "§469 召唤物还给 AI")
    out("§469 %s 还给游戏 AI（%s）", short(a), why)
end

-- 对方那边这个召唤物没了：藏起来 + 关碰撞，不销毁
function S.gone(it)
    it.st = "gone"
    local a = it.actor
    if not valid(a) then S.items[it.path] = nil; return end
    pcall(G.setHidden, a, true)
    pcall(function() a:SetActorEnableCollision(false) end)
    unlock(it, "§469 召唤物对方那边没了")
    out("§469 对方那边 #%s 没了：%s 藏起来、关碰撞（不销毁）", tostring(it.key), short(a))
end

function S.releaseAll(why)
    local n = 0
    for _, it in pairs(S.items) do
        if it.st == "linked" then S.release(it, why or "全部还回"); n = n + 1 end
    end
    S.items, S.casts, S.wireStr, S.rx, S.rxPrev, S.logs = {}, {}, nil, nil, nil, 0
    if n > 0 then out("§469 全部还给游戏 AI：%d 个（%s）", n, tostring(why)) end
    return n
end

-- 新连接 / 对方重启：还回去 + 对方的标记清掉
function S.reset(why)
    S.releaseAll(why)
    S.rsmv, S.rxAt, S.seen, S.nSeen = false, -100, {}, 0
end

-- 换世界：旧世界的对象只丢引用，不碰
function S.forget()
    S.items, S.casts, S.seen, S.nSeen, S.rx, S.rxPrev, S.wireStr, S.rxAt = {}, {}, {}, 0, nil, nil, nil, -100
end

-- ============================================================ A：配对
function S.pair(tn)
    local rx = S.rx
    local used = {}
    for path, it in pairs(S.items) do
        if not valid(it.actor) then S.items[path] = nil
        elseif it.st == "linked" then
            if rx.by[it.key] then used[it.key] = true else S.gone(it) end
        end
    end
    local gB, ids = {}, {}
    for _, e in ipairs(rx.list) do
        ids[e.id] = ids[e.id] or {}
        ids[e.id][e.cls] = true
        if not used[e.key] then
            local g = e.id .. "|" .. e.cls
            gB[g] = gB[g] or {}
            table.insert(gB[g], e)
        end
    end
    local gA = {}
    for _, it in pairs(S.items) do
        if it.st == "free" then
            local g = it.id .. "|" .. it.cls
            gA[g] = gA[g] or {}
            table.insert(gA[g], it)
            -- 对方这一招有召唤物、但没有同类的：类不同绝不配，A 这个留给游戏 AI
            if ids[it.id] and not ids[it.id][it.cls] and not it.logged then
                it.logged = true
                local have = {}
                for c in pairs(ids[it.id]) do have[#have + 1] = c end
                table.sort(have)
                logN("§469 未配对：我的 %s（#%d）对方那边是 %s，类不同不配，照旧由游戏 AI 打", it.cls, it.id, table.concat(have, ","))
            end
        end
    end
    local n = 0
    for g, bl in pairs(gB) do
        local al = gA[g]
        if al and #al > 0 then
            table.sort(al, function(u, v) if u.age ~= v.age then return u.age > v.age end return u.path < v.path end)
            table.sort(bl, function(u, v) return u.k < v.k end)
            if #al == #bl then
                for i = 1, #al do if S.link(al[i], bl[i], "按顺序", tn) then n = n + 1 end end
            else
                local free = {}
                for i, it in ipairs(al) do free[i] = it end
                for _, e in ipairs(bl) do
                    local best, bi, bd = nil, nil, math.huge
                    for i, it in ipairs(free) do
                        local l = valid(it.actor) and locOf(it.actor)
                        local d = l and ((l.X - e.x) ^ 2 + (l.Y - e.y) ^ 2) or 1e18
                        if d < bd then best, bi, bd = it, i, d end
                    end
                    if best then
                        table.remove(free, bi)
                        if S.link(best, e, "数量不同，按距离", tn) then n = n + 1 end
                    end
                end
                for _, it in ipairs(free) do
                    if not it.logged then
                        it.logged = true
                        logN("§469 未配对：我的 %s（#%d）比对方多，照旧由游戏 AI 打", it.cls, it.id)
                    end
                end
            end
        end
    end
    return n
end

-- ============================================================ A：每帧驱动
function S.syncAnim(it, e, age)
    if not e.mt then return end
    local a = it.actor
    local want = (e.pos or 0) + (age or 0)
    local cur, pos = nil, nil
    pcall(function() local _, _, n, p = G.activeMontage(a); cur, pos = n, p end)
    if cur ~= e.mt then
        if S.noMt[e.mt] then return end
        local okA, asset = pcall(G.montageByName, e.mt, true)
        if not (okA and asset) then
            S.noMt[e.mt] = true            -- 不再每包重扫蒙太奇表
            logN("§469 播放失败：本机没有蒙太奇 %s（%s），只跟位置", e.mt, it.cls)
            return
        end
        pcall(G.playOn, a, asset)
        pcall(G.montageSetPos, a, want)
    elseif pos and math.abs(pos - want) > S.POS_TOL then
        pcall(G.montageSetPos, a, want)
    end
end

function S.syncHp(it, e)
    if not (e.hp and it.locked) then return end
    local a = it.actor
    local h, hm = nil, nil
    pcall(function() h, hm = ctx.attrOf(a, "Health"), ctx.attrOf(a, "Health_Max") end)
    if not (h and hm and hm > 0) then return end
    if math.abs(h / hm - e.hp) > S.HP_TOL then pcall(G.setAttr, a, "Health", math.max(1, hm * e.hp)) end
end

function S.drive(tn)
    local rx, pv = S.rx, S.rxPrev
    local age = math.max(0, tn - rx.at)
    local ex = math.min(age, S.EXTRAP)
    for path, it in pairs(S.items) do
        if it.st == "linked" then
            local a = it.actor
            local e = rx.by[it.key]
            if not valid(a) then S.items[path] = nil
            elseif e then
                local tx, ty, tz = e.x, e.y, e.z
                local p = pv and pv.by[it.key]
                if p and rx.at > pv.at then
                    local dt = rx.at - pv.at
                    tx, ty, tz = tx + (e.x - p.x) / dt * ex, ty + (e.y - p.y) / dt * ex, tz + (e.z - p.z) / dt * ex
                end
                local l = locOf(a)
                if l then
                    local dx, dy, dz = tx - l.X, ty - l.Y, tz - l.Z
                    local dh = math.sqrt(dx * dx + dy * dy)
                    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                    if d > S.SNAP then
                        pcall(function() a:K2_SetActorLocation({ X = tx, Y = ty, Z = tz }, false, {}, true) end)
                        it.snaps = (it.snaps or 0) + 1
                    else
                        if dh > 1 then
                            pcall(function() a:AddMovementInput({ X = dx / dh, Y = dy / dh, Z = 0.0 }, math.min(1.0, dh / S.INPUT_FULL), true) end)
                        end
                        if d > S.PULL then
                            local f = S.LERP
                            pcall(function() a:K2_SetActorLocation({ X = l.X + dx * f, Y = l.Y + dy * f, Z = l.Z + dz * f }, false, {}, true) end)
                        end
                    end
                end
                pcall(G.setYaw, a, e.yaw)
                if it.seenSeq ~= S.rxSeq then
                    it.seenSeq = S.rxSeq
                    S.syncAnim(it, e, age)
                    S.syncHp(it, e)
                end
            end
        end
    end
end

-- 每帧（主循环）：没东西要管时立刻返回
function S.step(p1, tn)
    if not next(S.items) and S.casts[1] == nil then return end
    if S.off(tn) then
        S.releaseAll("net/summon_sync_off.txt")
        return
    end
    while S.casts[1] and tn - S.casts[1].at > S.SCAN_TO do table.remove(S.casts, 1) end
    if S.casts[1] and (ST.ticks or 0) % S.SCAN_EVERY == 0 then S.scanMine(p1, tn) end
    if not next(S.items) then return end
    if not (S.rsmv and S.rx) or tn - S.rxAt > S.RX_TIMEOUT then
        for _, it in pairs(S.items) do
            if it.st == "linked" then S.release(it, string.format("%.1f 秒没收到对方的召唤物位置", tn - S.rxAt)) end
        end
        if (ST.ticks or 0) % S.PRUNE_EVERY == 0 then
            for path, it in pairs(S.items) do if not valid(it.actor) then S.items[path] = nil end end
        end
        return
    end
    S.pair(tn)
    S.drive(tn)
end

return S
end
