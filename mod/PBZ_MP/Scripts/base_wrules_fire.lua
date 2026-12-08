-- base_wrules_fire.lua —— 从 base_wrules.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local NET, MATCH, NET_DIR, G, valid, sameObj, getP1, now = P__.NET, P__.MATCH, P__.NET_DIR, P__.G, P__.valid, P__.sameObj, P__.getP1, P__.now
local setAttr, cutMontage, out, attrOf, montageOf = P__.setAttr, P__.cutMontage, P__.out, P__.attrOf, P__.montageOf
-- 12-08 §521 2a / 2c：对象身份（地址 + 全名）和 pcall(FindAllOf) 走适配层同一份（G.ident / G.findAll）；
-- 测试的假 G 没有这两个时照旧自己拼 / 自己扫（key 只在本文件里 BDSEG.orig 用，两处同一种写法就行）
local function findAll(cls)
    if G and G.findAll then return G.findAll(cls) end
    if type(FindAllOf) ~= "function" then return {} end
    local ok, list = pcall(FindAllOf, cls)
    return ok and type(list) == "table" and list or {}
end
local function objKey(o)
    if G and G.ident then
        local id = G.ident(o)
        if id then return id end
    end
    return o:GetFullName() .. "|" .. tostring(o:GetAddress())
end
-- ============================================================ §242/§245/§246 火流星 L1+R2（GA_Hun_HuoLiuXing_DB_C）
-- 资产名字表（11-11 离线，names.py）：
--   GA_Hun_HuoLiuXing_DB 自己引用 NS_HuoLiuXing_Cyclone / NS_HuoLiuXing_Blade_Charged_001 /
--   NS_HuoLiuXing_SafeZone_001_Warning（Niagara）+ BD_Hun_HuoLiuXing_DB_Loop_* / _Final / _GroundFire_01（后续火焰子弹）；
--   GE_ShachiWeapon_HuoLiuXing_Evolution 给 CharacterState.WeaponUpgrade.HuoLiuXing.Evolution（进化后才有地面火）。
-- §242 补的是猜的 NS_HuoLiuXing_Cyclone（包里不存在，真实资产叫 NS_HuoLiuXing_Cyclone_201），日志每次"找不到特效"。
-- §245 改成补 SafeZone_001_Warning + FirePillarBig_001_Main，但用户 11-11 实测形状不对、而且一直不消失（循环特效没寿命）。
-- §246 做两件事：
--   1. 只读对比探针（默认开，前 N 次）：玩家 / 替身放 DB 后 0–4 秒按时间点扫世界，记新出现的 Niagara / 子弹 / 后处理，
--      以及双方放招时身上的 HuoLiuXing 标签 / 升级 GE。关键字 `§246 火流星对比`。不每帧扫，只在下面 TIMES 的时间点扫。
--   2. §246.1 起补的是正确的地火场地 SafeZone_002_Main，默认开；补出来的每个特效都有寿命（到时 Deactivate + DestroyComponent），
--      回合重置 / 对局结束 / 换世界时清掉。net/huoliuxing_fx_off.txt 仍然最高优先（存在 = 什么都不补）。
-- 日志：补特效前 20 条（§245），对比探针单独一个额度（§246，前 N 次、每次最多 MAX_ITEMS 个对象）。
HLFX = { NAME = "GA_Hun_HuoLiuXing_DB_C", LOGS = 20, logs = 0, pend = {}, FWD = 200.0, Z = 20.0,
         LIFE = 4.0, MAX_ACTIVE = 8,
         FX = {
             -- §246.1 用户 11-11 指出 _tools/gasgraph 火流星关系报告：判定 BD_Hun_HuoLiuXing_DB_GroundFire_01（地火）挂的特效是
             -- NS_HuoLiuXing_SafeZone_002_Main = 原版那片"中间空一个圆、圆边燃烧"的场地。§245 的 SafeZone_001_Warning / FirePillarBig 是错的，删掉。
             -- 中心在施法者（替身）脚下；出现时刻 / 寿命先按估计值，探针（§246 我放的那几次）量出原版数后再改
             { key = "SafeZone_002_Main", at = 0.60, life = 6.0,
               path = "/PBZVFXPack/VFX/BattleFX/HuoLiuXing/NS_HuoLiuXing_SafeZone_002_Main.NS_HuoLiuXing_SafeZone_002_Main" },
         },
         PROBE = {
             MAX = 3, LOGS = 480, logs = 0, MAX_ITEMS = 30,
             TIMES = { 0.0, 0.15, 0.35, 0.60, 1.00, 2.00, 4.00 },
             pend = {}, n = { me = 0, pup = 0 },
             TAGS = { "CharacterState.WeaponUpgrade.HuoLiuXing.Evolution", "CharacterState.WeaponUpgrade.HuoLiuXing" },
             KEY = { "HuoLiuXing", "FirePillar", "SafeZone", "GroundFire", "Post_001" },
         } }
HLFX.OFF = (NET_DIR or "net") .. "/huoliuxing_fx_off.txt"
HLFX.ON = (NET_DIR or "net") .. "/huoliuxing_fx_on.txt"
HLFX.PROBE.OFF = (NET_DIR or "net") .. "/huoliuxing_probe_off.txt"
function HLFX.fileOn(path)
    local f = io.open(path, "r")
    if f then f:close(); return true end
    return false
end
function HLFX.off()
    return HLFX.fileOn(HLFX.OFF)
end
-- §246.2 用户 11-11 22:3x 实测：假对手 --wge 报上 GE_ShachiWeapon_HuoLiuXing_DB / _Evolution 等升级后，替身放 DB 游戏自己就画出地火场地
-- （"效果看起来对了"）。根因是替身缺对方的影之武装升级，真人联机走 §118 wge= 同步会带上。补特效用不着了：默认关，
-- 建 net/huoliuxing_fx_on.txt 才补（对方客户端太旧、不发 wge= 时的兜底）
function HLFX.fxOn()
    return HLFX.fileOn(HLFX.ON) and not HLFX.off()
end
function HLFX.probeOff()
    return HLFX.fileOn(HLFX.PROBE.OFF)
end
function HLFX.log(...)
    if HLFX.logs < HLFX.LOGS then HLFX.logs = HLFX.logs + 1; out(...) end
end
function HLFX.plog(...)
    local P = HLFX.PROBE
    if P.logs < P.LOGS then P.logs = P.logs + 1; out(...) end
end
function HLFX.counts(list)
    local c = { Niagara = 0, Bullet = 0, PostProcess = 0 }
    for _, it in ipairs(list or {}) do
        if it.kind then c[it.kind] = (c[it.kind] or 0) + 1 end
    end
    return c
end
function HLFX.countsText(list)
    local c = HLFX.counts(list)
    return string.format("Niagara %d / 子弹 %d / 后处理 %d", c.Niagara, c.Bullet, c.PostProcess)
end
function HLFX.locOf(a)
    if not valid(a) then return nil end
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    return ok and l or nil
end
function HLFX.rel(loc, base)
    if not (loc and base) then return "?" end
    return string.format("(%.0f,%.0f,%.0f)", (loc.X or 0) - (base.X or 0), (loc.Y or 0) - (base.Y or 0), (loc.Z or 0) - (base.Z or 0))
end
function HLFX.tagsOf(a)
    if not (G.tagsMatching and valid(a)) then return "读不到" end
    local ok, hit = pcall(G.tagsMatching, a, HLFX.PROBE.TAGS)
    if not ok then return "读不到" end
    return (hit and #hit > 0) and table.concat(hit, ",") or "无"
end
function HLFX.geOf(a)
    if not (G.geCounts and valid(a)) then return "读不到" end
    local ok, cnt = pcall(G.geCounts, a)
    if not (ok and cnt) then return "读不到" end
    local list = {}
    for k, n in pairs(cnt) do
        if type(k) == "string" and k:find("HuoLiuXing", 1, true) then list[#list + 1] = k .. "×" .. n end
    end
    table.sort(list)
    return #list > 0 and table.concat(list, " ") or "无"
end
-- 跟火流星有关的对象（用于"放招时就已经在场上"的场地特效：基线里也有，但必须列出来）
function HLFX.isRelevant(it)
    local s = tostring(it.cls or "") .. " " .. tostring(it.asset or "") .. " " .. tostring(it.owner or "")
    for _, k in ipairs(HLFX.PROBE.KEY) do
        if s:find(k, 1, true) then return true end
    end
    return false
end
function HLFX.itemText(it, q)
    local s = string.format("%s 类=%s", tostring(it.kind or "?"), tostring(it.cls or "?"))
    if it.asset then s = s .. " 资产=" .. tostring(it.asset) end
    s = s .. " Owner=" .. tostring(it.owner or "?")
    s = s .. " 相对施法者" .. HLFX.rel(it.loc, q.loc)
    if it.scale then s = s .. " 缩放=" .. tostring(it.scale) end
    if it.radius then s = s .. string.format(" 半径=%.0f", it.radius) end
    if it.active ~= nil then s = s .. " 激活=" .. tostring(it.active) end
    if it.status ~= nil then s = s .. " 子弹状态=" .. tostring(it.status) end
    return s
end
-- 探针：放招时刻已经在了的相关对象也记（标"放招时已在"），其余只记新出现的
function HLFX.probeAt(q, t, tn)
    local P = HLFX.PROBE
    local list = (G.worldFx and G.worldFx()) or {}
    for _, it in ipairs(list) do
        if it.id then
            local known = q.base[it.id]
            local s = q.seen[it.id]
            if not s and (not known or HLFX.isRelevant(it)) then
                if q.noteCount < P.MAX_ITEMS then
                    q.seen[it.id] = { first = t, last = t, it = it }
                    q.order[#q.order + 1] = it.id
                    q.noteCount = q.noteCount + 1
                    HLFX.plog("§246 火流星对比：%s #%d %s%.3fs %s", q.label, q.n,
                        known and "放招时已在 " or "新 ", t, HLFX.itemText(it, q))
                elseif not q.trunc then
                    q.trunc = true
                    HLFX.plog("§246 火流星对比：%s #%d 新对象超过 %d 个，后面的不逐条列（看汇总）", q.label, q.n, P.MAX_ITEMS)
                end
            elseif s then
                s.last = t
                s.it = it
            end
        end
    end
    if t == 0.0 then
        HLFX.plog("§246 火流星对比：%s #%d 0.000s 基线 %s；标签 %s；HuoLiuXing GE %s",
            q.label, q.n, HLFX.countsText(list), HLFX.tagsOf(q.actor), HLFX.geOf(q.actor))
    elseif t == P.TIMES[#P.TIMES] then
        HLFX.plog("§246 火流星对比：%s #%d %.2fs 结束：本刻 %s；新增 %d 个；标签 %s；HuoLiuXing GE %s",
            q.label, q.n, t, HLFX.countsText(list), #q.order, HLFX.tagsOf(q.actor), HLFX.geOf(q.actor))
        for _, id in ipairs(q.order) do
            local s = q.seen[id]
            if s then
                local life = s.last - s.first
                local live = s.last >= t - 0.001
                HLFX.plog("§246 火流星对比：  %s 首次 %.2fs 最后 %.2fs 存活 %s%.2fs  %s",
                    q.label, s.first, s.last, live and "≥" or "", life, HLFX.itemText(s.it, q))
            end
        end
    end
end
function HLFX.probeStep(tn)
    local P = HLFX.PROBE
    if #P.pend == 0 then return end
    local keep = {}
    for _, q in ipairs(P.pend) do
        if not valid(q.actor) then
            HLFX.plog("§246 火流星对比：%s #%d 施法者失效，停止记录", q.label, q.n)
        else
            local t = tn - q.t0
            while q.next <= #P.TIMES and t >= P.TIMES[q.next] do
                HLFX.probeAt(q, P.TIMES[q.next], tn)
                q.next = q.next + 1
            end
            if q.next <= #P.TIMES then keep[#keep + 1] = q end
        end
    end
    P.pend = keep
end
-- 替身身上有没有某一类 HuoLiuXing 的 Niagara（key 是资产短名里的关键字）
function HLFX.has(pup, key)
    local list = (LO.fxOn and LO.fxOn(pup)) or {}
    for _, n in ipairs(list) do
        local s = tostring(n)
        if s:find("HuoLiuXing", 1, true) and s:find(key, 1, true) then return s end
    end
    return nil
end
-- 场地中心：你在放招那一刻站的地面；读不到用替身前方 FWD 厘米
function HLFX.place(pup)
    -- §246.1 地火场地以施法者为中心（GroundFire 子弹 BP_PBZ_OverlapBulletData，跟着施法者生成）
    local ok, l = pcall(function() return pup:K2_GetActorLocation() end)
    if not (ok and l) then return nil, "读不到位置" end
    return { X = l.X, Y = l.Y, Z = l.Z - 90.0 + HLFX.Z }, "替身脚下"
end
-- §246 角色放招事件（只在 cast 时调；不每帧轮询世界）：探针 + 可选补特效
function HLFX.cast(side, actor, use, tn)
    if use ~= HLFX.NAME or not valid(actor) then return end
    if not (MATCH and NET.fighting()) then return end     -- 11-17 新版房间交手中也补火流星特效
    local P = HLFX.PROBE
    if P and not HLFX.probeOff() and (P.n[side] or 0) < P.MAX then
        local dup = nil
        for _, q in ipairs(P.pend) do
            if q.side == side and sameObj(q.actor, actor) and tn - q.t0 < 1.0 then dup = q; break end
        end
        if not dup then
            P.n[side] = (P.n[side] or 0) + 1
            local all = (G.worldFx and G.worldFx()) or {}
            local base = {}
            for _, it in ipairs(all) do if it.id then base[it.id] = true end end
            local q = { side = side, label = side == "me" and "我" or "替身", actor = actor, t0 = tn,
                        n = P.n[side], base = base, seen = {}, order = {}, noteCount = 0, next = 1,
                        loc = HLFX.locOf(actor), tags0 = HLFX.tagsOf(actor), ge0 = HLFX.geOf(actor) }
            P.pend[#P.pend + 1] = q
            HLFX.plog("§246 火流星对比：%s 放 %s（对局 #%s 第 %s 回合，这一边第 %d/%d 次，0–4 秒）；起手 %s；现在 %s；标签 %s；HuoLiuXing GE %s",
                q.label, use, tostring(MATCH.id or "?"), tostring(MATCH.round or "?"), q.n, P.MAX,
                q.loc and string.format("(%.0f,%.0f,%.0f)", q.loc.X or 0, q.loc.Y or 0, q.loc.Z or 0) or "读不到",
                HLFX.countsText(all), q.tags0, q.ge0)
        end
    end
    if HLFX.fxOn() then HLFX.note(actor, use, tn) end
end
-- 补地火场地特效（§246.2 起默认关，net/huoliuxing_fx_on.txt 才补）
function HLFX.note(pup, use, tn)
    if use ~= HLFX.NAME or not HLFX.fxOn() or not valid(pup) then return end
    for _, q in ipairs(HLFX.pend) do
        -- 同一次放招的"补放 / 重放"会再 note 一次（19:26:26 日志两行）：1 秒内同一个替身只排一次
        if sameObj(q.pup, pup) and tn - q.t0 < 1.0 then return end
    end
    local at, where = HLFX.place(pup)
    if not at then return end
    HLFX.pend[#HLFX.pend + 1] = { pup = pup, t0 = tn, at = at, where = where, done = {}, spawned = {} }
end
function HLFX.fxStep(tn)
    if #HLFX.pend == 0 then return end
    local keep = {}
    local active = 0
    for _, q2 in ipairs(HLFX.pend) do active = active + #(q2.spawned or {}) end
    for _, q in ipairs(HLFX.pend) do
        if not valid(q.pup) then
            active = math.max(0, active - #(q.spawned or {}))
        else
            local left = 0
            for _, fx in ipairs(HLFX.FX) do
                local t = tn - q.t0
                if t < fx.at then
                    left = left + 1
                elseif not q.done[fx.key] then
                    local have = HLFX.has(q.pup, fx.key)
                    if have then
                        q.done[fx.key] = true
                        HLFX.log("§245 火流星场地特效：替身身上已经有 %s，不补（%.2f 秒）", have, t)
                    elseif active >= HLFX.MAX_ACTIVE then
                        q.done[fx.key] = true
                        HLFX.log("§245 火流星场地特效：%s 不补（同时最多 %d 个）", fx.key, HLFX.MAX_ACTIVE)
                    else
                        local c, err = nil, "没有 G.spawnFxAt"
                        if G.spawnFxAt then c, err = G.spawnFxAt(q.pup, fx.path, q.at, 1.0, true) end
                        if c then
                            q.done[fx.key] = true
                            active = active + 1
                            q.spawned[#q.spawned + 1] = { c = c, born = tn, at = t, life = fx.life or HLFX.LIFE }
                            HLFX.log("§245 火流星场地特效：补 %s 在%s（%.2f 秒，寿命 %.1f 秒）", fx.key, q.where, t, fx.life or HLFX.LIFE)
                        else
                            HLFX.log("§245 火流星场地特效：%s 没补成（%s）", fx.key, tostring(err))
                        end
                    end
                end
            end
            -- §246 寿命到点：Deactivate + DestroyComponent（SpawnSystemAtLocation 也传了 bAutoDestroy=true）
            local killed, alive = 0, {}
            for _, s in ipairs(q.spawned or {}) do
                if not valid(s.c) then
                    active = math.max(0, active - 1)       -- 已经没了
                elseif tn >= s.born + s.life then
                    if G.destroyComps then pcall(G.destroyComps, { s.c }) end
                    killed = killed + 1
                    active = math.max(0, active - 1)
                else
                    alive[#alive + 1] = s
                end
            end
            q.spawned = alive
            if killed > 0 then
                HLFX.log("§245 火流星场地特效：到时收掉 %d 个（放招后 %.2f 秒）", killed, tn - q.t0)
            end
            if left > 0 or #q.spawned > 0 then keep[#keep + 1] = q end
        end
    end
    HLFX.pend = keep
end
-- 清掉补出来的特效（回合重置用 clearFx：不动探针次数；对局结束 / 换世界用 clear）
function HLFX.clearFx(why, safe)
    local n = 0
    if not safe then
        for _, q in ipairs(HLFX.pend) do
            local cs = {}
            for _, s in ipairs(q.spawned or {}) do if valid(s.c) then cs[#cs + 1] = s.c end end
            if #cs > 0 and G.destroyComps then pcall(G.destroyComps, cs); n = n + #cs end
        end
    end
    HLFX.pend = {}
    HLFX.PROBE.pend = {}
    if n > 0 then HLFX.log("§245/§246 火流星：清掉补出来的特效 %d 个（%s）", n, why or "-") end
    return n
end
function HLFX.clear(why, safe)
    local n = HLFX.clearFx(why, safe)
    HLFX.PROBE.n = { me = 0, pup = 0 }
    HLFX.PROBE.logs = 0          -- 新一场 / 回自由活动：探针日志额度也重新算（上一场的已经写进 mp_probe.log）
    if why then HLFX.plog("§246 火流星对比：计数清零（%s）", why) end
    return n
end
function HLFX.step(tn)
    HLFX.probeStep(tn)
    HLFX.fxStep(tn)
end

-- 11.21: use fresh damage payload identity, never the ordinal of a landed hit.
-- 11.22 用户定（狮头拿出冲击波）：挨打方干不干净看"这一下打中之前"——上一帧结束时记的（cleanPrev / cleanAiPrev），
-- 同一帧这一下自己挂上的积累不算。只在交手中 + 武器平衡开着（SEG1121.active）时每帧读一次，读不到按不干净。
SEG1121 = { hp = nil, seen = nil, seenAi = nil, aiOn = false, cleanPrev = false, cleanAiPrev = false }
function SEG1121.active() return NET.fighting() and BAL.active() end
-- 11.23 我打本地 AI：对局外的木桩 / 自由陪练也算（整招系数 TOUCH.scale 那里本来就照乘，分段不乘会让泥头车力荡这种分段很小的一下满额；
-- 用户截图：木桩上 HorseCart_Charge 一招 6382）。对局里仍只算交手阶段（倒计时 / 结算不算，和 TOUCH.counts 一致）
function SEG1121.activeAi()
    if not BAL.active() then return false end
    if NET.fighting() then return true end
    return MATCH.role == nil and not (BASEHOOK and BASEHOOK.inMp and BASEHOOK.inMp())   -- 对局外（多人房没开打不算）
end
-- 12-06 拆开：fix() 在交手外每帧都调，以前整个 reset 连"我打本地 AI"那一侧（seenAi / aiOn / cleanAiPrev…）也清 →
-- minePrime 每帧以为刚打开、每帧调一次 G.hitSources（本地 AI 连着、对局外 120–150 ms/秒）。那一侧由 minePrime 按 activeAi 自己管
function SEG1121.resetFix()
    SEG1121.hp, SEG1121.seen = nil, nil
    SEG1121.cleanPrev, SEG1121.accPrev, SEG1121.dirtyWhy = false, nil, nil
    if SEG1121.startDone then SEG1121.startDone.fix = nil end   -- "mine" 不清：对局外木桩时这里每帧都会调
end
function SEG1121.reset()        -- 换世界：两侧都清
    SEG1121.resetFix()
    SEG1121.seenAi, SEG1121.aiOn, SEG1121.cleanAiPrev = nil, false, false
    SEG1121.accAiPrev, SEG1121.dirtyAiWhy = nil, nil
end
function SEG1121.tag(actor, name)
    if not G.tagsMatching then return nil end
    local ok, tags = pcall(G.tagsMatching, actor, { name }, true)
    if not ok or type(tags) ~= "table" then return nil end
    return #tags > 0
end
-- §492 12-01 用户："伤害倍率本来就是同时对双方生效的，分段为啥不直接改"。分段表里是子弹名的那些，交手中直接改子弹数据
-- （PBZ_DamageBulletDataBase.DamageData：伤害类型 → 倍率；单开实测 09:00：乱莺全部子弹物理 / 元素倍率 ×0.5 后下一下起
-- AA -59.1 → -29.6、AAA -87.6 → -43.8，打中时现读），游戏扣血时扣的就是分段后的，不再"先扣满、下一帧加回"
-- （§490 黑魔伤吼叫空血再回血、血量不够时加不回来），也不用猜哪一下、挨打方干不干净、同帧混判定。
-- 只乘扣血的 6 种（物理 / 元素 / 混沌 / 火 / 毒 / 真伤），杀气 / 韧性 / 积累 / 充能不动。交手开始时改、交手结束 / 换世界 / 断开改回
-- （改的是内存里的资产，不进存档，重启游戏也恢复）。两边同一张平衡表（规则指纹），对你和对方是同一个倍率。
-- 不走这里的：醉剑 / 混沌形态（同一颗子弹按攻击方状态不同倍率）、绝影分身（按出手者）—— 照旧 SEG1121 事后改。
-- 中途才加载的子弹（第一次放某把影武）在放招时补（BDSEG.scan，2 秒最多一次）。关掉：net/bdseg_off.txt
BDSEG = { on = false, orig = {}, applied = {}, scanAt = -100, SCAN_GAP = 2.0, logN = 0,
          OFF_FILE = (NET_DIR or "net") .. "/bdseg_off.txt",
          CLASSES = { "PBZ_SweepTraceBulletData", "PBZ_ParticleBulletData", "PBZ_ProjectileBulletData", "PBZ_OverlapBulletData" },
          HP_TAGS = { ["Damage.Attack.Target.PhysicalDamage"] = true, ["Damage.Attack.Target.ElementDamage"] = true,
                      ["Damage.Attack.Target.ChaosDamage"] = true, ["Damage.Attack.Target.FireDamage"] = true,
                      ["Damage.Attack.Target.ToxinDamage"] = true, ["Damage.Attack.Target.TrueDamage"] = true } }
function BDSEG.off()
    local f = io.open(BDSEG.OFF_FILE, "r")
    if f then f:close(); return true end
    return false
end
-- 这一颗子弹在交手中已经按分段改过了（SEG1121 事后改要跳过它，免得乘两次）
function BDSEG.has(bd) return BDSEG.on and BDSEG.applied[bd] ~= nil end
function BDSEG.scale(o, f)
    local key = objKey(o)
    local orig = BDSEG.orig[key]
    if not orig then orig = {}; BDSEG.orig[key] = orig end
    local n = 0
    o.DamageData:ForEach(function(k, v)
        local t = k:get().TagName:ToString()
        if BDSEG.HP_TAGS[t] then
            if orig[t] == nil then orig[t] = v:get() end
            v:set(orig[t] * f)
            n = n + 1
        end
    end)
    return n
end
-- §493 按名字规则直接改的（不在分段表里、但系数只看子弹名的）：
--   黑魔伤魔剑额外剑气 ×HQX.MULT（§371：剑气全是 BD_Hun_HeiMoShang_Enhanced_* / Wave_*_Enhanced_* 专属子弹，本体刀不用；
--   以前事后按载荷认，刀和剑气同一帧到就认不出、不改）。net/hqx_off.txt 关掉 §371 时这里也不改
BDSEG.RULES = {
    function(nm)
        if not (HQX and not HQX.off and type(HQX.MULT) == "number") or nm:find("Spawner", 1, true) then return nil end
        if nm:find("HeiMoShang_Enhanced_", 1, true) or nm:find("^BD_Hun_HeiMoShang_Wave_[%w_]*_Enhanced") then return HQX.MULT end
    end,
}
function BDSEG.ruleFactor(nm)
    for _, r in ipairs(BDSEG.RULES) do
        local ok, f = pcall(r, nm)
        if ok and type(f) == "number" and f ~= 1 then return f end
    end
end
function BDSEG.candidates(pick)
    local result = G.bulletDataCandidates and G.bulletDataCandidates(BDSEG.CLASSES, pick)
    if result then return result, true end
    result = {}
    for _, c in ipairs(BDSEG.CLASSES) do
        for _, obj in ipairs(findAll(c)) do
            local okName, name = pcall(function() return obj:GetFName():ToString() end)
            local match = okName and type(name) == "string" and pick(name)
            if match then result[#result + 1] = { obj = obj, name = name, match = match } end
        end
    end
    return result
end
function BDSEG.scan(tn, why)
    if not BDSEG.on or (tn and tn - BDSEG.scanAt < BDSEG.SCAN_GAP) then return 0 end
    BDSEG.scanAt = tn or BDSEG.scanAt
    local want = {}
    local cloneAtk = CLONEATK and CLONEATK.factor()
    for k, f in pairs(BAL.SEGMENTS or {}) do
        if type(f) == "number" and f ~= 1 and not BDSEG.applied[k]
            and not (cloneAtk and k:find("_Summon", 1, true)) then want[k] = f end   -- §495 分身专属子弹靠分身攻击力乘
    end
    if type(FindAllOf) ~= "function" then return 0 end
    local pt = NET.pt and os.clock()
    local candidates, batched = BDSEG.candidates(function(nm)
        return not BDSEG.applied[nm] and (want[nm] or BDSEG.ruleFactor(nm))
    end)
    if pt then pt = NET.pt(batched and "·子弹分段·批查" or "·子弹分段·逐类查", pt) end
    local got, writes = {}, 0
    for _, entry in ipairs(candidates) do
        local nm, f = entry.name, entry.match
        if not BDSEG.applied[nm] then
            local okw, n = pcall(BDSEG.scale, entry.obj, f)
            if okw and n > 0 then
                BDSEG.applied[nm], writes = f, writes + n
                got[#got + 1] = string.format("%s×%g", nm, f)
            end
        end
    end
    if pt then NET.pt("·子弹分段·写入", pt) end
    if #got > 0 and BDSEG.logN < 40 then
        BDSEG.logN = BDSEG.logN + 1
        out("§492 子弹分段（%s）：改了 %d 颗子弹 %d 项扣血倍率：%s", why or "补", #got, writes, table.concat(got, "，"))
    end
    return #got
end
-- §496 按名字把某颗子弹的扣血倍率设成 原值 × f（原值记在 BDSEG.orig，交手结束一起改回）；返回改了几项
function BDSEG.setFactor(nm, f)
    if not BDSEG.on or type(FindAllOf) ~= "function" then return 0 end
    BDSEG.byName = BDSEG.byName or {}
    local list = BDSEG.byName[nm]
    if not list then
        list = {}
        for _, entry in ipairs(BDSEG.candidates(function(name) return name == nm end)) do
            list[#list + 1] = entry.obj
        end
        if #list == 0 then return 0 end                                     -- 还没加载：下一发再找
        BDSEG.byName[nm] = list
    end
    local w = 0
    for _, o in ipairs(list) do
        local okw, n = pcall(BDSEG.scale, o, f)
        if okw then w = w + n end
    end
    if w > 0 then BDSEG.applied[nm] = f end
    return w
end
function BDSEG.restore(why)
    BDSEG.byName = nil
    if GDMG then GDMG.tuneF = 1.0 end                                       -- §496 子弹改回原值了，校准从头来
    local had = next(BDSEG.orig) ~= nil
    local n, bad = 0, 0
    -- 回合间资产可能卸载。只用本次查到的对象，避免访问上一回合的 Lua 包装对象。
    if had and type(FindAllOf) == "function" then
        for _, class in ipairs(BDSEG.CLASSES) do
            for _, o in ipairs(findAll(class)) do
                pcall(function()
                    if not o:IsValid() then return end
                    local key = objKey(o)
                    local orig = BDSEG.orig[key]
                    if not orig then return end
                    o.DamageData:ForEach(function(k, v)
                        local base = orig[k:get().TagName:ToString()]
                        if base ~= nil then v:set(base); n = n + 1 end
                    end)
                    BDSEG.orig[key] = nil
                end)
            end
        end
    end
    for _, orig in pairs(BDSEG.orig) do
        for _ in pairs(orig) do bad = bad + 1 end
    end
    pcall(BDSEG.yqxRestore, why)
    BDSEG.on, BDSEG.orig, BDSEG.applied, BDSEG.scanAt = false, {}, {}, -100
    if had then out("§492 子弹分段改回（%s）：%d 项%s", why or "交手结束", n, bad > 0 and string.format("，%d 项未恢复", bad) or "") end
end
-- §494 妖锯妖气爆发 ×YQX.MULT（§361）也改数据：爆发倍率在挨打方身上的 GA_YaoJu_MonsterErosion_BP_C（每次侵蚀新建实例，按类默认值拷）的
-- DefaultExplodeAttackData（物理 2.0）和 ExplodeAttackDataByPlayerTag[].AttackData（升级 3.0 / 2.66 / 2.33）。
-- 12-01 09:4x 单开实测（我拿妖锯打本地 AI）：改类默认值 + 现有实例 ×0.5 后爆发报数 452 / 679 → 226 / 339（正好一半），普通刀 29–119 不变；
-- 同时发现旧的事后 ×5% 在本地 AI 方向认错（把爆发前那一刀当成爆发、真爆发全额照报），改数据后不靠标签认。
-- 类在第一次被侵蚀前没加载（StaticFindObject 找不到），交手中每 2 秒找一次，找到就改类默认值 + 现有实例；结束时把类默认值和
-- 那时所有实例都写回原值（交手中新建的实例拷的是改过的类默认值）。net/yqx_off.txt 不改（照旧事后 ×5%）
BDSEG.YQX_CDO = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/YuuBlade/UpgradeData/GA_YaoJu_MonsterErosion_BP.Default__GA_YaoJu_MonsterErosion_BP_C"
BDSEG.YQX_CLS = "GA_YaoJu_MonsterErosion_BP_C"
BDSEG.yqxAt = -100
-- 对一个能力对象的两类表逐项 fn(表标识, 标签, 值对象)
function BDSEG.yqxEach(o, fn)
    o.DefaultExplodeAttackData:ForEach(function(k, v) fn("D", k:get().TagName:ToString(), v) end)
    o.ExplodeAttackDataByPlayerTag:ForEach(function(j, s)
        s:get().AttackData:ForEach(function(k, v) fn("O" .. tostring(j), k:get().TagName:ToString(), v) end)
    end)
end
function BDSEG.yqxTry(tn)
    if BDSEG.yqx or not BDSEG.on or (tn and tn - BDSEG.yqxAt < BDSEG.SCAN_GAP) then return false end
    BDSEG.yqxAt = tn or BDSEG.yqxAt
    if not (YQX and type(YQX.MULT) == "number" and YQX.MULT ~= 1) or type(StaticFindObject) ~= "function" then return false end
    if BDSEG.yqxOff == nil then
        local f = io.open((NET_DIR or "net") .. "/yqx_off.txt", "r")
        BDSEG.yqxOff = f ~= nil
        if f then f:close() end
    end
    if BDSEG.yqxOff then return false end
    -- §498 类没加载时 StaticFindObject 落空每次 ~31 ms（交手中每 2 秒一次 = 一直小顿）：先看有没有实例（FindAllOf ≈ 0.6 ms），
    -- 第一次被侵蚀时实例一定在；见过一次就记住类已加载，之后直接找
    if not BDSEG.yqxLoaded then
        if #findAll(BDSEG.YQX_CLS) == 0 then return false end
        BDSEG.yqxLoaded = true
    end
    local ok, cdo = pcall(StaticFindObject, BDSEG.YQX_CDO)
    if not (ok and cdo and cdo:IsValid()) then return false end
    local cdoAddress = cdo:GetAddress()
    local orig, f, n = {}, YQX.MULT, 0
    local okc = pcall(BDSEG.yqxEach, cdo, function(id, tag, v)
        if BDSEG.HP_TAGS[tag] then orig[id .. "|" .. tag] = v:get() end
    end)
    if not okc or next(orig) == nil then return false end
    local function apply(o)
        BDSEG.yqxEach(o, function(id, tag, v)
            local base = orig[id .. "|" .. tag]
            if base then v:set(base * f); n = n + 1 end
        end)
    end
    pcall(apply, cdo)
    local insts = 0
    for _, o in ipairs(findAll(BDSEG.YQX_CLS)) do
        if pcall(apply, o) then insts = insts + 1 end
    end
    BDSEG.yqx, BDSEG.yqxOrig, BDSEG.yqxCdoAddress = true, orig, cdoAddress
    out("§494 妖锯妖气爆发数据 ×%g（交手中）：类默认值 + %d 个现有实例，共 %d 项", f, insts, n)
    return true
end
function BDSEG.yqxRestore(why)
    if not BDSEG.yqx then BDSEG.yqxOff = nil; return end
    local orig, n = BDSEG.yqxOrig or {}, 0
    local function back(o)
        BDSEG.yqxEach(o, function(id, tag, v)
            local base = orig[id .. "|" .. tag]
            if base then v:set(base); n = n + 1 end
        end)
    end
    pcall(function()
        local cdo = StaticFindObject(BDSEG.YQX_CDO)
        if cdo and cdo:IsValid() and cdo:GetAddress() == BDSEG.yqxCdoAddress then back(cdo) end
    end)
    for _, o in ipairs(findAll(BDSEG.YQX_CLS)) do pcall(back, o) end
    BDSEG.yqx, BDSEG.yqxOrig, BDSEG.yqxCdoAddress, BDSEG.yqxOff, BDSEG.yqxAt = false, nil, nil, nil, -100
    out("§494 妖锯妖气爆发数据改回（%s）：%d 项", why or "交手结束", n)
end
-- 每帧（onTick 最前面）：交手开始 → 改；不在交手 → 改回
-- 开关文件只在交手开始那一下读一次（不每帧读盘）
function BDSEG.tick(tn)
    local act = SEG1121.active()
    if act and BDSEG.on and not BDSEG.yqx then BDSEG.yqxTry(tn) end       -- §494 类第一次被侵蚀才加载：2 秒试一次
    if not act and STATEF then STATEF.appliedAt = nil end
    if act and not BDSEG.on and not BDSEG.skip then
        if BDSEG.off() then BDSEG.skip = true; out("§492 子弹分段关着（bdseg_off.txt），照旧事后改"); return end
        BDSEG.on, BDSEG.logN = true, 0
        BDSEG.scan(nil, "交手开始")
        BDSEG.scanAt = tn or BDSEG.scanAt
        BDSEG.yqxTry(tn)
    elseif not act then
        BDSEG.skip = nil
        if BDSEG.on then BDSEG.restore("交手结束") end
    end
    if CLONEATK then CLONEATK.tick(tn) end                                 -- §495 绝影分身攻击力（不在交手时只清记录）
end
-- §495 12-01 用户"醉剑和分身也按改攻击力的方式改"：
-- ① 醉剑 / 混沌火形态的分段按攻击方状态（同一颗子弹微醺 / 醉酒 / 火形态时系数不同），子弹数据只有一份改不了 →
--    替身放这几招时按它身上的状态标签算系数，LO.rescale 只乘进 Attack（LO.hpScale，杀气伤害不变）。规则和 sourceFactor 的事后版一一对应：
--    普通 A 连段：微醺 → TipsyLight；A_Snap：微醺或醉酒 → TipsyLight；B_Snap / 普通 B 冲刺追击：醉酒 → DrunkHeavy、微醺 → TipsyHeavy；
--    混沌 B_Dash / B_DashDraw / B_Draw：火形态 → ChaosFireHeavy。只在交手中（BDSEG.on），挨打方事后改对替身打的这几种跳过
-- ② 绝影分身（BP_Monster_Hun_Summon_Double_C，分身普通招和本体同一颗子弹）：分身是单独的角色 → 交手中每 0.5 秒找一次，
--    新出来的把它自己的 Attack ×JueYingClone（0.25），游戏改回去就再写；分身专属 _Summon 子弹不再在 BDSEG 里乘（免得 ×0.0625），
--    JueYingClone / _Summon 的事后改跳过。所有分身都乘（本地 AI 时我的分身打 AI 也一样，报数不再事后 ×0.25）
local TIPSY, DRUNK, FIRE = "CharacterState.AbilityState.HuaQianXiao.PreZui", "CharacterState.AbilityState.HuaQianXiao.ZuiJian",
    "CharacterState.AbilityState.ChaosBlade.Fire"
STATEF = { RULES = {}, logN = 0,
           CHAOS_BD = { B_Hun_Chaos_B_Dash_01 = true, B_Hun_Chaos_B_Dash_02 = true, B_Hun_Chaos_B_01 = true, B_Hun_Chaos_B_FireBall_BurstLocation = true } }
for _, n in ipairs({ "A", "AA", "AAA", "AAAA", "AAAAA" }) do STATEF.RULES["GA_Hun_ChiZheCanJian_Normal_" .. n .. "_C"] = "tipsyLight" end
STATEF.RULES.GA_Hun_ChiZheCanJian_A_Snap_C = "snapLight"
STATEF.RULES.GA_Hun_ChiZheCanJian_B_Snap_C = "heavy"
STATEF.RULES.GA_Hun_ChiZheCanJian_Normal_B_DashChild_C = "heavy"
STATEF.RULES.GA_Hun_Chaos_B_Dash_C, STATEF.RULES.GA_Hun_Chaos_B_DashDraw_C, STATEF.RULES.GA_Hun_Chaos_B_Draw_C = "fire", "fire", "fire"
-- 返回 系数, 说明；不在交手 / 不是这几招 / 状态读不到 → nil（读不到时事后改照旧兜底）
function STATEF.factor(pup, tn)
    if not BDSEG.on then return nil end
    local name, at = BAL.last, BAL.lastAt
    local kind = name and STATEF.RULES[name]
    if not kind or not at or tn < at or tn - at > (BAL.holdOf and BAL.holdOf(name) or BAL.HOLD or 2.5) then return nil end
    local S, key = BAL.SEGMENTS or {}, nil
    if kind == "fire" then
        local fire = SEG1121.tag(pup, FIRE)
        if fire == nil then return nil end
        key = fire and "ChaosFireHeavy" or nil
    else
        local drunk = SEG1121.tag(pup, DRUNK)
        if drunk == nil then return nil end
        local tipsy = not drunk and SEG1121.tag(pup, TIPSY)
        if tipsy == nil then return nil end
        if kind == "tipsyLight" then key = tipsy and "TipsyLight" or nil
        elseif kind == "snapLight" then key = (tipsy or drunk) and "TipsyLight" or nil
        else key = drunk and "DrunkHeavy" or (tipsy and "TipsyHeavy" or nil) end
    end
    STATEF.appliedAt = at                                                  -- 这一招按攻击力走了（不在状态里也算：×1 就是对的）
    local f = key and S[key]
    if not f or f == 1 then return nil end
    if STATEF.logN < 60 and STATEF.loggedAt ~= at then                    -- 每招记一次（LO.rescale 每帧都调）
        STATEF.logN, STATEF.loggedAt = STATEF.logN + 1, at
        out("§495 %s 放的时候身上 %s：只乘扣血 ×%g（杀气不动）", name, key, f)
    end
    return f, string.format("§495 %s ×%g", key, f)
end
CLONEATK = { CLS = "BP_Monster_Hun_Summon_Double_C", seen = {}, at = -100, GAP = 0.5, on = false, logN = 0 }
-- 12-01 11:00 单开实测否掉：我放绝影打本地 AI，分身 Attack 302 → 75.5 写成功，但分身每下伤害反而变成约 3 倍（中位 20 → 63）
-- = 游戏算分身伤害不用分身自己的 Attack（多半用召唤者的），这条路不通。CLONEATK.OFF = true：分身照旧 _Summon 子弹走 BDSEG、普通招事后 ×0.25
CLONEATK.OFF = true
function CLONEATK.factor()
    if CLONEATK.OFF then return nil end
    local f = BAL.SEGMENTS and BAL.SEGMENTS.JueYingClone
    return type(f) == "number" and f ~= 1 and f or nil
end
function CLONEATK.tick(tn)
    local f = BDSEG.on and CLONEATK.factor()
    CLONEATK.on = f and true or false
    if not f then
        if next(CLONEATK.seen) then CLONEATK.seen = {} end
        return
    end
    if tn and tn - CLONEATK.at < CLONEATK.GAP then return end
    CLONEATK.at = tn or CLONEATK.at
    if type(FindAllOf) ~= "function" then return end
    local alive = {}
    for _, o in ipairs(findAll(CLONEATK.CLS)) do
        local okv, valid = pcall(function() return o:IsValid() end)
        if okv and valid then
            local k = o:GetFullName()
            alive[k] = true
            local e, cur = CLONEATK.seen[k], attrOf(o, "Attack")
            if type(cur) == "number" then
                if not e or math.abs(cur - e.want) > math.max(0.5, e.want * 0.01) then
                    local again = e ~= nil
                    e = { base = cur, want = cur * f }
                    CLONEATK.seen[k] = e
                    local okw = setAttr(o, "Attack", e.want)
                    if CLONEATK.logN < 40 then
                        CLONEATK.logN = CLONEATK.logN + 1
                        out("§495 绝影分身%s：Attack %.4g → %.4g（×%g）%s", again and "攻击力被改回、再写" or "出现", cur, e.want, f, okw and "" or " !! 写失败")
                    end
                end
            end
        end
    end
    for k in pairs(CLONEATK.seen) do if not alive[k] then CLONEATK.seen[k] = nil end end
end
function CLONEATK.covers(bd)
    return CLONEATK.on and (bd == "JueYingClone" or (type(bd) == "string" and bd:find("_Summon", 1, true) ~= nil))
end
function SEG1121.sourceFactor(bd, attacker, name)
    if BDSEG.has(bd) then return 1 end                                    -- §492 子弹本身已经乘过
    if CLONEATK.covers(bd) then return 1 end                              -- §495 分身攻击力已经乘过
    if SEG1121.victim and BDSEG.on and STATEF.appliedAt ~= nil and STATEF.appliedAt == BAL.lastAt and type(bd) == "string"
        and (bd:find("ChiZheCanJian", 1, true) or STATEF.CHAOS_BD[bd]) then return 1 end   -- §495 替身这招已按状态乘过攻击力
    if type(bd) == "string" and bd:match("^B_GA_UnnamedBow_Dash_") and name ~= "GA_UnnamedBow_Dash_C" then
        return 1
    end
    local f = BAL.SEGMENTS[bd]
    if f then return f end
    if type(bd) ~= "string" then return 1 end
    if bd:find("ChiZheCanJian", 1, true) then
        local drunk = SEG1121.tag(attacker, "CharacterState.AbilityState.HuaQianXiao.ZuiJian")
        if drunk == nil then return 1 end
        local tipsy = not drunk and SEG1121.tag(attacker, "CharacterState.AbilityState.HuaQianXiao.PreZui")
        if tipsy == nil then return 1 end
        if (tipsy and bd:match("^BulletData_Hun_ChiZheCanJian_Normal_A+_%d+$"))
            or ((tipsy or drunk) and bd == "BulletData_Hun_ChiZheCanJian_Drunk_A_Snap_01") then
            return BAL.SEGMENTS.TipsyLight or 1
        end
        local sharedHeavy = bd:match("^BulletData_Hun_ChiZheCanJian_Drunk_B_Snap_%d+$")
            or (name == "GA_Hun_ChiZheCanJian_Normal_B_DashChild_C" and bd == "BulletData_Hun_ChiZheCanJian_Normal_B_01")
        if sharedHeavy then
            if drunk then return BAL.SEGMENTS.DrunkHeavy or 1 end
            if tipsy then return BAL.SEGMENTS.TipsyHeavy or 1 end
        end
    end
    local shared = name == "GA_Hun_Chaos_B_Dash_C" or name == "GA_Hun_Chaos_B_DashDraw_C" or name == "GA_Hun_Chaos_B_Draw_C"
    if shared and (bd == "B_Hun_Chaos_B_Dash_01" or bd == "B_Hun_Chaos_B_Dash_02"
        or bd == "B_Hun_Chaos_B_01" or bd == "B_Hun_Chaos_B_FireBall_BurstLocation")
        and SEG1121.tag(attacker, "CharacterState.AbilityState.ChaosBlade.Fire") then
        return BAL.SEGMENTS.ChaosFireHeavy or 1
    end
    return 1
end
-- Whole-frame HP deltas cannot separate a DOT tick from direct damage.
-- Unknown status reads fail closed, as does any active (ticking) abnormal status.
-- 11.23 在线狮头偏高（用户报"狮头 / 独眼弓 / 血滴子在线打真人比本地 AI 高"）：多人房 15:19:21 / 17:09:02 狮头喷火的拿出冲击波一下 -535
-- （木桩上同一下 -108），分段 B_LionHead_Start ×0.1667 没乘。原因：以前"任何积累 > 0 = 不干净"，可积累（感电 / 雷 / 血爆 / 水…）
-- 交手中不会自己消，挨过一下就整场 > 0（同一天对局结束清状态：感电 1819、雷 1199、血爆 1150、水 791 → 0），真人挨打方一场下来
-- 分段几乎全不乘；本地 AI 的替身积累跟着 AI 回报压回 0（§160.5），一直干净，所以只有在线偏高。
-- 改成只挡会在同一帧掉血的：正在生效的异常（INF.levels：点燃 / 中毒 / 感电 / 流血 / 混沌 / 冻住，会跳伤）、跳伤标签、
-- 冰冻积累（冰缓按积累跳伤，§206）。别的积累本身不掉血（HANDOVER §160.5：雷 / 血爆攒满是瞬发，水不挂状态），
-- 只要这一帧没有被清零（= 这一下刚好攒满瞬发 / 挂上状态，SEG1121.burst）就不挡。读不到仍按不干净。
SEG1121.TICK_TAGS = { "CharacterState.StatusInfliction.Frost.HasAccumulation", "CharacterState.StatusInfliction.IgniteTickDamage",
                      "CharacterState.StatusInfliction.BleedTickDamage", "CharacterState.StatusInfliction.GreenFire" }
SEG1121.TICK_ACC = { Frost_Accumulation = true }
SEG1121.ACC_DROP = 0.5
-- 返回 干净, 积累表（干净时，给下一帧 burst 比）, 不干净的原因
function SEG1121.cleanVictim(victim)
    if not (G.tagsMatching and INF and INF.levels and INF.TYPES) then return false, nil, "读不到异常状态" end
    local ok, tags = pcall(G.tagsMatching, victim, SEG1121.TICK_TAGS, true)
    if not (ok and type(tags) == "table") then return false, nil, "读不到跳伤标签" end
    if #tags > 0 then return false, nil, "身上有 " .. tostring(tags[1]) end
    local okLv, levels = pcall(INF.levels, victim)
    if not (okLv and type(levels) == "table") then return false, nil, "读不到异常状态" end
    for k, v in pairs(levels) do
        if type(v) ~= "number" or v > 0 then return false, nil, "正在生效的异常 " .. tostring(k) end
    end
    local acc = {}
    for _, ty in ipairs(INF.TYPES) do
        if ty.acc then
            local okAcc, a = pcall(attrOf, victim, ty.acc)
            if not (okAcc and type(a) == "number") then return false, nil, "读不到 " .. ty.acc end
            if SEG1121.TICK_ACC[ty.acc] and a ~= 0 then return false, nil, string.format("%s %.0f（会跳伤）", ty.acc, a) end
            acc[ty.acc] = a
        end
    end
    return true, acc
end
-- 这一帧有没有积累被清零 / 掉了一截（这一下刚好攒满：瞬发伤害或挂上状态，和这一下同一帧）。before = 上一帧结束时记的积累表
function SEG1121.burst(victim, before)
    if type(before) ~= "table" then return true, "上一帧没记积累" end
    for key, b in pairs(before) do
        local ok, a = pcall(attrOf, victim, key)
        if not (ok and type(a) == "number") then return true, "读不到 " .. key end
        if a < b - SEG1121.ACC_DROP then return true, string.format("%s %.0f→%.0f（这一帧攒满瞬发 / 挂上状态）", key, b, a) end
    end
    return false
end
-- 11.23 同一帧混了几个判定、但每个判定的资产伤害倍率已知时，按资产倍率加权折算（泥头车：冲撞每 0.3 秒一下，
-- 处决键最后一击 TurnAttack 打中那一帧常常同时有冲撞判定；以前整帧不改，木桩上最后一击满额）。
-- 资产 PhysicalDamage：Weapon_NiTouChe 的 GA_HorseCart_Charge 默认对象（docs/SHADOW_1120_MAPPING_EVIDENCE.md）
SEG1121.WEIGHT = { BD_NiTouChe_Overlap = 0.274, BD_NiTouChe_OverlapUpgrade = 0.3288, BD_NiTouChe_Overlap_TurnAttack = 6.576 }
function SEG1121.classify(src, attacker, name)
    local factor
    if not src or not src.pay or #src.pay == 0 then return nil end
    local mixed, wsum, fsum = false, 0, 0
    for _, bd in ipairs(src.pay) do
        local f = SEG1121.sourceFactor(bd, attacker, name)
        local w = SEG1121.WEIGHT[bd]
        if w and wsum >= 0 then wsum, fsum = wsum + w, fsum + w * f else wsum = -1 end
        -- A frame containing differently scaled sources cannot be apportioned exactly (unless every source has a known weight).
        if factor and factor ~= f then mixed = true end
        factor = f
    end
    if mixed then
        if not (wsum > 0) then return nil end
        factor = fsum / wsum
    end
    return factor ~= 1 and factor or nil
end
-- §454 11.25 用户："拿出狮头的瞬间冲击波伤害在对方被燃烧的情况下伤害会变得非常高"。11-25 14:08:38 实机：对方混沌 / 燃烧中，
-- 这一帧两个伤害载荷（池化对象）的来源都被同帧的跳伤 GE 盖掉（"?DamageSource_GameplayEffect"），读不到 B_LionHead_Start → 不乘 → -535 满额
-- （14:07:29 干净时同一下 -530 ×0.1667 → -88）。就算读到了，挨打方"不干净"也不乘。
-- 改：拿出冲击波是一下大伤害、跳伤一下只有几点，挨打方不干净也照乘（误差 = 同帧跳伤的几点）；载荷全被跳伤盖掉时，
-- 这招放出后 START.win 秒内第一下原始 ≥ START.min 的认成拿出冲击波（每招一次）
SEG1121.START = { GA_LionHead_C = { seg = "B_LionHead_Start", keys = { B_LionHead_Start = true, B_LionHead_Start_Chaos = true }, win = 1.2, min = 40 } }
SEG1121.startDone = {}
-- 11.26 贪狼派生额外攻击（用户"第一段预期 260-270、第二段 350-360"）：两段 BulletData_TanLang_ExtraAttack_01 / _02 原版同倍率 1.25、
-- 现版每下约 450（11-24 / 11-25 实机 445–453），按分段拆成 265 / 355。这招先放的鬼火 BulletData_TanLang_GhostFire 会挂混沌，
-- 挨打方几乎总是"不干净"、分段从来乘不上（11-25 15:49:00 _02 -444 满额）。和 §454 拿出冲击波一样：这两段一下几百、混沌跳伤一下几点，
-- 这一帧读到的判定名全是这两段时挨打方不干净也照乘（误差 = 同帧跳伤的几点）
SEG1121.DIRTY_OK = { BulletData_TanLang_ExtraAttack_01 = true, BulletData_TanLang_ExtraAttack_02 = true }
-- 11.26 双开实测（17:46:38 远端#6）：第一段载荷读到 _01、×0.5889 → -255；第二段那一帧载荷被鬼火盖成 BulletData_TanLang_GhostFire，
-- classify 认不出 → -492 满额。改：这招放出后 ORDER.win 秒内，原始 ≥ min 的大伤害按顺序认——载荷里有段名就按段名，
-- 只有鬼火 / "?" 就按这一招里第几下（第 1 下 = _01，第 2 下 = _02）。返回 系数, 段名；不是返回 nil
SEG1121.ORDER = { GA_TanLang_ExtraAttack_C = { keys = { "BulletData_TanLang_ExtraAttack_01", "BulletData_TanLang_ExtraAttack_02" },
                                               filler = { BulletData_TanLang_GhostFire = true }, min = 150, win = 3.0,
                                               -- 17:55 双开：第二段原始在 432 / 492 之间变（混沌加成有时有、有时没有），固定系数压到 312–355。
                                               -- 同一招第一段乘过时，第二段 = 第一段乘后 × ratio（355 / 265），不跟加成走；第一段没中才用 segments 里的 _02
                                               ratio = { [2] = 355 / 265 } } }
SEG1121.orderSt = {}
function SEG1121.orderHit(src, name, castAt, tn, raw, slot)
    local o = name and SEG1121.ORDER[name]
    if not o or not castAt or tn < castAt or tn - castAt > o.win or raw < o.min then return nil end
    if BDSEG.has(o.keys[1]) then return nil end                          -- §492 子弹本身已经乘过
    local st = SEG1121.orderSt[slot]
    if not st or st.castAt ~= castAt then st = { castAt = castAt, n = 0 }; SEG1121.orderSt[slot] = st end
    local idx
    for _, bd in ipairs(src and src.pay or {}) do
        for i, k in ipairs(o.keys) do if bd == k then idx = i end end
        if not idx and not o.filler[bd] and not tostring(bd):find("^%?") then return nil end   -- 混了别的判定，不猜
    end
    idx = idx or (st.n + 1)
    if idx > #o.keys then return nil end
    st.n = math.max(st.n, idx)
    local key = o.keys[idx]
    local f = BAL.SEGMENTS and BAL.SEGMENTS[key]
    if not f or f == 1 then return nil end
    local r = o.ratio and o.ratio[idx]
    if r and st.out1 and raw > 0 then f = st.out1 * r / raw end
    if idx == 1 then st.out1 = raw * f end
    return f, key
end
function SEG1121.dirtyOk(src)
    local pay = src and src.pay
    if not pay or #pay == 0 then return false end
    for _, bd in ipairs(pay) do if not SEG1121.DIRTY_OK[bd] then return false end end
    return true
end
-- 这一帧是不是这招的拿出冲击波：返回 系数, 认法（"pay" 读到判定名 / "guess" 按时间 + 大小认）；不是返回 nil
function SEG1121.startHit(src, name, castAt, tn, raw, slot)
    local s = name and SEG1121.START[name]
    if not s or not castAt or tn < castAt or tn - castAt > s.win then return nil end
    if BDSEG.has(s.seg) then return nil end                              -- §492 子弹本身已经乘过
    if SEG1121.startDone[slot] == castAt then return nil end
    local f = BAL.SEGMENTS and BAL.SEGMENTS[s.seg]
    if not f or f == 1 then return nil end
    local named, hit = false, false
    for _, bd in ipairs(src and src.pay or {}) do
        if s.keys[bd] then hit = true
        elseif not tostring(bd):find("^%?") then named = true end
    end
    local how
    if hit and not named then how = "pay"
    elseif not hit and not named and raw >= s.min then how = "guess"      -- 载荷全是 "?"（被跳伤盖掉）或读不到
    else return nil end
    SEG1121.startDone[slot] = castAt
    return f, how
end
-- §490 12-01 用户："放黑魔伤大招，第一下爆气把对方炸空血，过一会又加回来，有时加不回来"。原因：分段（11.30 BD_Hun_HeiMoShang_C_Start ×0.15）
-- 在挨打方是"游戏先按原值扣血、模组下一帧把差额加回去"（fixFrame）。原值 908（§479 之前攻击被重算时 2934 / 3086 = 一下满血，mp_probe(48) 17:24:28 / 17:24:47），
-- 中间那一帧的血量会发给对方（对方替身血条先空再回来），血量不够原值时角色已经被游戏判倒下、加不回来。
-- 改：这招放出后 win 秒内、吼叫打中之前，替身攻击力先乘这个分段（LO 每帧算系数时调 preFactor），游戏扣的就是乘过的；
-- 吼叫打中那一帧 preHit 认出来、不再乘第二次，之后攻击力回到整招系数
-- §491 12-01 用户"狮头先改"：狮头拿出冲击波（×0.083，日志里原值最大 3208）同一个问题；放出那一下就是冲击波（和 START 同一个 1.2 秒窗口）
SEG1121.PRE = {
    GA_Hun_HeiMoShang_C1_C = { seg = "BD_Hun_HeiMoShang_C_Start", keys = { BD_Hun_HeiMoShang_C_Start = true }, win = 1.6, min = 20 },
    GA_LionHead_C = { seg = "B_LionHead_Start", keys = { B_LionHead_Start = true, B_LionHead_Start_Chaos = true }, win = 1.2, min = 20 },
}
function SEG1121.preFactor(tn)
    local name, at = BAL.last, BAL.lastAt
    local p = name and SEG1121.PRE[name]
    if not p or not at or tn < at or tn - at > p.win then return nil end
    if SEG1121.preDone == at or not SEG1121.active() then return nil end
    if BDSEG.has(p.seg) then return nil end                              -- §492 子弹本身已经乘过：不用再压攻击力（没找到这颗子弹时照旧压）
    local f = BAL.SEGMENTS and BAL.SEGMENTS[p.seg]
    if not f or f == 1 then return nil end
    if SEG1121.preOn ~= at then
        SEG1121.preOn = at
        out("§490 %s：第一下打中前替身攻击力先乘 %s ×%g（%.1f 秒内）", name, p.seg, f, p.win)
    end
    return f, string.format("§490 %s 出手前 ×%g", p.seg, f)
end
function SEG1121.preHit(src, name, tn, raw)
    local p = name and SEG1121.PRE[name]
    local at = SEG1121.preOn
    if not p or not at or at ~= BAL.lastAt or SEG1121.preDone == at or tn - at > p.win + 0.5 then return false end
    local hit, other = false, false
    for _, bd in ipairs(src and src.pay or {}) do
        if p.keys[bd] then hit = true elseif not tostring(bd):find("^%?") then other = true end
    end
    if not hit and (other or raw < p.min) then return false end   -- 别的判定 / 跳伤几点：不是这一下
    SEG1121.preDone = at
    if SEG1121.START[name] then SEG1121.startDone.fix = at end    -- §491 狮头：冲击波算认过了，startHit 别再按"猜"乘一次
    return true
end
function SEG1121.startLog(who, name, how, raw, f, src)
    SEG1121.startN = (SEG1121.startN or 0) + 1
    if SEG1121.startN > 40 then return end
    out("§454 %s %s 拿出冲击波（%s）：-%.0f ×%g → -%.0f；判定 %s", who, name,
        how == "pay" and "读到判定名，挨打方不干净也乘" or "载荷被跳伤盖掉，按放招后时间 + 大小认",
        raw, f, raw * f, (src and src.pay and #src.pay > 0) and table.concat(src.pay, "，") or "读不到")
end
-- 11.22 影武实机：放影武期间掉血了、分段却没改的，记下这一帧的判定名和原因（核对分段键名用；最多 SEG1121.WHY_MAX 行）
SEG1121.whyN, SEG1121.WHY_MAX = 0, 60
function SEG1121.why(src, attacker, f, tn, dirty)
    local last = BAL.last
    local clone = false                                                     -- §438 分身打的也记（核对分身判定 / 出手者）
    for _, bd in ipairs(src and src.pay or {}) do if bd == "JueYingClone" or tostring(bd):find("_Summon", 1, true) then clone = true end end
    if not clone and not (last and tn - BAL.lastAt < BAL.holdOf(last) and LO.isEdgeAttack(last)) then return end
    if SEG1121.whyN >= SEG1121.WHY_MAX then return end
    SEG1121.whyN = SEG1121.whyN + 1
    local pay = src and src.pay or {}
    local parts, scaled = {}, false
    for _, bd in ipairs(pay) do
        local x = SEG1121.sourceFactor(bd, attacker, last)
        if x ~= 1 then scaled = true end
        parts[#parts + 1] = string.format("%s×%g", tostring(bd), x)
    end
    local reason = #pay == 0 and "这一帧读不到新判定" or (f and ("挨打方这一下之前不干净（" .. tostring(dirty or "读不到") .. "），不改"))
        or (scaled and "同一帧混了不同倍率") or "不在分段表"
    out("11.22 分段没改（%s，第 %d 次）：%s 判定 %s", reason, SEG1121.whyN, last, #parts > 0 and table.concat(parts, "，") or "-")
end
-- 仅对已由载荷确认的巨斧攻击记结算现场，复用掉血时已有的载荷扫描。
function SEG1121.axeImpact(src, p1, pup, dmg)
    if not (src and src.pay) or (SEG1121.axeNotes or 0) >= 16 then return end
    local parts, seen
    for _, bd in ipairs(src.pay) do
        if bd:match("^BD_Hun_BrutalAxe_Release_") then
            if not parts then parts, seen = {}, {} end
            if not seen[bd] then
                seen[bd] = true
                local f = BDSEG.on and BDSEG.applied[bd] or nil
                parts[#parts + 1] = bd .. "×" .. (f and tostring(f) or "未改资产")
            end
        end
    end
    if not parts then return end
    SEG1121.axeNotes = (SEG1121.axeNotes or 0) + 1

    local taken = G.takenLast and G.takenLast(p1, 0.4)
    local mp = BASEHOOK and BASEHOOK.mp
    local inMp = mp and mp.inMp and mp.inMp()
    local owner = taken and seen[taken.bd] and valid(taken.owner) and taken.owner or nil
    if not owner and not inMp then owner = pup end
    local slot = LO.slotShachi()
    local own = LO.heldConfig(p1, slot)
    local replay = valid(owner) and LO.heldConfig(owner, slot) or nil
    local worn = STD.eq and STD.eq.s
    out("巨凶斧结算：扣血 %.1f；房间 %s%%；出手者 Attack %s，ShachiAttack %s；判定 %s；影武 挨打方/出手者 %s/%s（本机装备表巨凶斧 %s）；本机承伤 物理/元素 %s/%s",
        dmg, tostring(NET.dmgNow()),
        tostring(valid(owner) and attrOf(owner, "Attack") or "?"), tostring(valid(owner) and attrOf(owner, "ShachiAttack") or "?"),
        table.concat(parts, "，"), LO.short(own), LO.short(replay),
        worn and tostring(worn.brutalaxe == true) or "?",
        tostring(attrOf(p1, "TakenReductionMultiplier_Physical")), tostring(attrOf(p1, "TakenReductionMultiplier_Elemental")))
end

function SEG1121.fix(p1, pup, tn)
    if not SEG1121.active() then
        -- 11.23 "分段没改"日志每段交手各记 WHY_MAX 行（以前整场共用 60 行，在线 14:31 就记满，后面狮头那几下看不到原因）
        if SEG1121.fixOn then SEG1121.whyN = 0 end
        SEG1121.fixOn = false
        SEG1121.resetFix(); return nil
    end
    SEG1121.fixOn = true
    local cleanBefore = SEG1121.cleanPrev == true
    local r = SEG1121.fixFrame(p1, pup, tn, cleanBefore, SEG1121.accPrev, SEG1121.dirtyWhy)
    local c, acc, why = SEG1121.cleanVictim(p1)               -- 给下一帧用：这一帧结束时干不干净 + 积累
    SEG1121.cleanPrev, SEG1121.accPrev, SEG1121.dirtyWhy = c == true, acc, why
    return r
end
function SEG1121.fixFrame(p1, pup, tn, cleanBefore, accBefore, dirty)
    local hp = attrOf(p1, "Health")
    if type(hp) ~= "number" then return nil end
    local previous = SEG1121.hp
    SEG1121.hp = hp
    if previous == nil then
        SEG1121.seen = (G.hitSources(p1, pup, nil, true) or {}).seen
        return nil
    end
    if hp >= previous - 0.5 then return nil end
    local src = G.hitSources(p1, pup, SEG1121.seen, true)
    SEG1121.seen = src and src.seen
    pcall(SEG1121.axeImpact, src, p1, pup, previous - hp)
    local name = BAL.last and tn - BAL.lastAt < BAL.HOLD and BAL.last or nil
    if SEG1121.preHit(src, name, tn, previous - hp) then                       -- §490 出手前已乘过
        out("§490 %s 第一下：-%.0f（出手前已乘分段），照扣不再改", name, previous - hp)
        return nil
    end
    SEG1121.victim = true                                                 -- §495 挨打方这边：替身打的状态招已按攻击力乘过
    local okc, f = pcall(SEG1121.classify, src, pup, name)
    SEG1121.victim = false
    if not okc then f = nil end
    local sf, how = SEG1121.startHit(src, name, BAL.lastAt, tn, previous - hp, "fix")
    if sf then
        f, cleanBefore = sf, true
        SEG1121.startLog("对方", name, how, previous - hp, sf, src)
    elseif f and cleanBefore then
        local b, bwhy = SEG1121.burst(p1, accBefore)
        if b then cleanBefore, dirty = false, bwhy end
    end
    if f and not cleanBefore and SEG1121.dirtyOk(src) then cleanBefore = true end   -- 11.26 贪狼派生两段
    local of, okey = SEG1121.orderHit(src, name, BAL.lastAt, tn, previous - hp, "fix")
    if of then
        f, cleanBefore = of, true
        out("11.26 贪狼派生按顺序认：-%.0f → %s ×%g", previous - hp, okey, of)
    end
    if not f or not cleanBefore then pcall(SEG1121.why, src, pup, f, tn, dirty); return nil end
    local target = math.max(0, previous - (previous - hp) * f)
    if not setAttr(p1, "Health", target) then return nil end
    SEG1121.hp = target
    out("11.21 分段伤害：-%.3f ×%g → -%.3f", previous - hp, f, previous - target)
    return target
end
-- 每帧末尾调（main：本地 AI 时 watchHp 之后）：记底 + 记替身这一帧结束时干不干净，给下一帧的 mine 用
-- 12-06 开销：这一段每帧查替身标签 / 异常 / 积累，本地 AI 连着、对局外没出招时 130–150 ms/秒（"每帧·压受击"的大头，
-- 分项计时 ·压·分段记底）。结果只在"我打中它的前一帧"用得上 → 我 PRIME_WIN 秒内出过招才每帧查，没出招时每 PRIME_IDLE_EVERY 帧查一次
SEG1121.PRIME_WIN, SEG1121.PRIME_IDLE_EVERY = 6.0, 6
function SEG1121.minePrime(p1, pup, tn)
    local on = NET.rai and SEG1121.activeAi() or false
    if on and not SEG1121.aiOn then SEG1121.seenAi = (G.hitSources(pup, p1, nil, true) or {}).seen end
    if not on then SEG1121.seenAi = nil end
    local flipped = on ~= SEG1121.aiOn
    SEG1121.aiOn = on
    if on and tn and not flipped and not (NET.myAtkAt and tn - NET.myAtkAt <= SEG1121.PRIME_WIN) then
        SEG1121.primeSkip = (SEG1121.primeSkip or 0) + 1
        if SEG1121.primeSkip < SEG1121.PRIME_IDLE_EVERY then return end
    end
    SEG1121.primeSkip = 0
    local c, acc, why = false, nil, nil
    if on then c, acc, why = SEG1121.cleanVictim(pup) end
    SEG1121.cleanAiPrev, SEG1121.accAiPrev, SEG1121.dirtyAiWhy = c == true, acc, why
end
function SEG1121.mine(p1, pup, tn, d, name, id)
    if not (d and d > 0 and SEG1121.activeAi()) then return d end
    local src = G.hitSources(pup, p1, SEG1121.seenAi, true)
    SEG1121.seenAi = src and src.seen
    local f = SEG1121.classify(src, p1, name)
    local castAt = (id ~= nil and id == NET.myAtkId) and NET.myAtkAt or nil
    local sf, how = SEG1121.startHit(src, name, castAt, tn, d, "mine")
    if sf then SEG1121.startLog("我（打本地 AI）", name, how, d, sf, src); return d * sf end
    local dirty = SEG1121.dirtyAiWhy
    if f and SEG1121.cleanAiPrev == true then
        local b, bwhy = SEG1121.burst(pup, SEG1121.accAiPrev)
        if not b then return d * f end
        dirty = bwhy
    end
    local of, okey = SEG1121.orderHit(src, name, castAt, tn, d, "mine")
    if of then out("11.26 贪狼派生按顺序认（我打本地 AI）：-%.0f → %s ×%g", d, okey, of); return d * of end
    if f and SEG1121.dirtyOk(src) then return d * f end                         -- 11.26 贪狼派生两段
    local cart = SEG1121.cartTurn(name, id, d, src)
    if cart then return d * cart end
    pcall(SEG1121.whyMine, src, p1, f, name, d, dirty)
    return d
end
-- 11.23 泥头车处决键最后一击（力荡 BD_NiTouChe_Overlap_TurnAttack）：马车撞人的伤害读不到判定名（实机 12:18:58 起
-- "这一帧读不到新判定"，载荷名单空），按判定名的分段挑不出来。改按大小认：同一招里这一下的原始伤害 ≥ 已出现过最小一下的
-- CART_RATIO 倍 = 最后一击。实测原始：刚撞上 800、冲撞每下 1200（一帧两下 2400）、力荡 8002 / 12003（10–15 倍）。
-- 这一招的第一下就是力荡（还没见过小的）认不出，按整招系数。只管我打本地 AI（PvP 里替身放不出力荡，HANDOVER §143）
-- CART_FLOOR：比它小的（燃烧 / 混沌跳伤记到马车招号上，几到几十）不算"最小一下"，免得把每下 1200 的冲撞也当成最后一击（balance1121 会话提醒）
-- 11.23 13:19:22 实机：一招开头那下撞击不一定经过这里，这一招第一下经过这里的就是最后一击（-12003），没参照认不出 →
-- "最小一下"跨招记（SEG1121.cartRef）；一次参照都没有时原始 ≥ CART_ABS 直接认（冲撞一帧最多约 2400，最后一击 8000–12000）
SEG1121.CART_NAME, SEG1121.CART_RATIO, SEG1121.CART_KEY, SEG1121.CART_FLOOR = "GA_HorseCart_Charge_C", 5, "BD_NiTouChe_Overlap_TurnAttack", 200
SEG1121.CART_ABS = 4000
function SEG1121.cartTurn(name, id, d, src)
    if name ~= SEG1121.CART_NAME or id == nil then return nil end
    -- 11.23 用户实测（13:10:25 / 13:11:00）：读得到一些判定名的帧也有（木桩刚被撞飞、身上不干净，classify 那条不乘），
    -- 以前这里"名单不空就不管"→ 最后一击 2881 满额。改成不看名单，只看大小
    if d < SEG1121.CART_FLOOR then return nil end
    local c = SEG1121.cart
    if not c or c.id ~= id then c = { id = id }; SEG1121.cart = c end
    local base = c.min or SEG1121.cartRef
    local big = (base and d >= base * SEG1121.CART_RATIO) or (not base and d >= SEG1121.CART_ABS)
    if not big then
        c.min = math.min(c.min or d, d)
        SEG1121.cartRef = math.min(SEG1121.cartRef or d, d)
        return nil
    end
    c.min = c.min or base
    local f = BAL.SEGMENTS and BAL.SEGMENTS[SEG1121.CART_KEY]
    if not f or f == 1 then return nil end
    if (SEG1121.cartN or 0) < 30 then
        SEG1121.cartN = (SEG1121.cartN or 0) + 1
        local pay = src and src.pay or {}
        out("11.23 泥头车最后一击：我的第 #%s 招这一下 -%.0f（参照最小一下 -%.0f 的 %.1f 倍）→ ×%g；判定 %s", tostring(id), d, c.min or 0, d / (c.min or d), f,
            #pay > 0 and table.concat(pay, "，") or "读不到")
    end
    return f
end
-- 11.23 我打本地 AI（木桩）：放影武掉了血、分段没改的，记下原因（泥头车最后一击在木桩上没削到，那台机器的日志要能看出为什么）
function SEG1121.whyMine(src, attacker, f, name, d, dirty)
    if not name or d < 5 then return end
    local edge = name:find("^GA_HorseCart") or (LO and LO.isEdgeAttack and LO.isEdgeAttack(name))   -- 马车不在影武路径下
    if SEG1121.whyN >= SEG1121.WHY_MAX then return end
    local pay = src and src.pay or {}
    local parts, scaled = {}, false
    for _, bd in ipairs(pay) do
        local x = SEG1121.sourceFactor(bd, attacker, name)
        if x ~= 1 then scaled = true end
        parts[#parts + 1] = string.format("%s×%g", tostring(bd), x)
    end
    if (#pay > 0 and not scaled) or (#pay == 0 and not edge) then return end   -- 本来就不在分段表 / 不是影武，不记
    SEG1121.whyN = SEG1121.whyN + 1         -- 和挨打方那条共用 WHY_MAX（见上）；泥头车另有 cartN
    local reason = #pay == 0 and "这一帧读不到新判定" or (f and ("木桩这一下之前不干净（" .. tostring(dirty or "读不到") .. "），不改"))
        or "同一帧混了不同倍率"
    out("11.23 木桩分段没改（%s，第 %d 次）：我的 %s 这一下 -%.0f 判定 %s", reason, SEG1121.whyN, name, d,
        #parts > 0 and table.concat(parts, "，") or "-")
end


-- ============================================================ §200 闪避冷却 / 闪避扣杀气（武器平衡的一部分：平衡表 cooldown.ShunYingDodge、cost.Dodge / SnakeDodge）
-- 用户（11-10）先要了"瞬影结束后 10 秒 cd、普通闪避一套结束后 5 秒 cd"（§200–§200.9），后来改成（§200.10）：
--   "能给普通的闪避增加杀气消耗么 但是不给他冷却限制了"——普通闪避（AdvancedDash / Continuous_02 / 03，灵蛇剑架势闪避 StanceDash）
--   不再冷却，改成每段扣杀气（cost.Dodge / cost.SnakeDodge，默认 50；§200.14 用户 11-10 定，§200.12 是 100，原来 20）；杀气不够照样闪、扣到 0 为止（扣到 0 本身不会破防，§200.10.2）；
--   瞬影（天赋瞬身 GA_Hun_SpecialDash_*）的 10 秒冷却只挡瞬影自己，不再挡普通闪避，普通闪避也不挡瞬影；瞬影自己的杀气消耗是游戏的，不变。
-- 只在对局交手中、武器平衡开着时管。技能判据见 HANDOVER §200.1：
--   瞬影 = GA_Hun_SpecialDash_*；普通闪避 = GA_Hun_AdvancedDash_<武器>（第 1 段）→ _Continuous_02_* → _Continuous_03_*，灵蛇剑 GA_Hun_StanceDash_*；
--   不管：完美闪避反击 *PerfectDodge*、冲刺攻击 *_A_Dash / *_DashDraw、破防后撤 BreakEscape、DeflectEscape、醉态自动闪避 DodgeAuto、影之武装的 Escape / Dash。
-- ① 普通闪避扣杀气（出手方本机，netSend 看到我新出现的闪避技能那一刻）：每段一次；PRESS 秒内又出现的闪避技能（连段中间游戏转接的
--    AdvancedDash_<武器> 和紧接着换上的 Continuous 同一下）算同一段、不重复扣。走游戏的改属性函数（G.attrModSet），不直接写。
-- ② 瞬影冷却（出手方）：瞬影结束后 ShunYingDodge 秒内再放 → K2_CancelAbility 只取消这一个、不发给对方、dg= 不发、瞬影扣的杀气写回；
--    屏幕提示"瞬影冷却中 还剩 X 秒"（拦了之后 HINT 秒）。
-- ③ 挨打方（替身侧，AIR.fire）：只按对方的瞬影事件算对方的瞬影冷却（起点按开始时刻，偏宽松，留 TOL），还剩 > TOL 秒时替身不放、dg= 不照播；
--    普通闪避不挡（不冷却了）。替身闪不闪不影响伤害：我打替身中没中由对方那边判（回报）。
-- ④ §200.13 瞬影冷却改成"激活前挡住"：冷却期间把天赋瞬身的 GE（GE_Talent_EnableSkipJump，给 CharacterState.Talent.EnableGhostStep）
--    从我身上摘掉，瞬影的基类 BP_SpecialDash_Base 在 K2_CanActivateAbility 里要这个标签（资产字节码：HasMatchingGameplayTag(EnableGhostStep)
--    不满足就跳走），没有它就放不出来；冷却到了 / 不在交手里 / 清零时挂回去（身上已经有了就不重复挂）。天赋 GE 是运行时的，
--    存档只记天赋树（AbilityNode_*），不进存档（同 §144 标准数值挂 / 摘天赋）。普通闪避（AdvancedDash / StanceDash）不看这个标签。
--    摘不掉 / 摘了还放出来 → ② 的事后取消照旧兜底。net/sylock_off.txt 存在 = 不摘（出问题时不用重新部署）
-- 每回合倒计时开始、对局结束、换对手 / 对方重启、换世界清零；不在交手里 DCD.frame 自己清
DCD = { TOL = 0.3, HINT = 1.5, PRESS = 0.15, LOGS = 80, logs = 0, CLOGS = 40, clogs = 0,
        DEF = { ShunYingDodge = 10 },
        TAL = "EnableSkipJump", LOCK_OFF = NET_DIR .. "/sylock_off.txt", lk = nil,
        me = { sy = {}, exp = 0, lastAt = -100 }, op = { sy = {} }, hintTill = 0, muteTill = 0, opMuteTill = 0, debit = 0,
        n = { me = 0, op = 0, cost = 0, short = 0, lock = 0, leak = 0 } }
function DCD.log(...)
    if DCD.logs < DCD.LOGS then DCD.logs = DCD.logs + 1; out(...) end
end
-- 哪种闪避：普通 "dg"（含灵蛇剑架势闪避）/ 瞬影 "sy" / 不管 nil
function DCD.kind(n)
    if not n then return nil end
    if n:find("^GA_Hun_SpecialDash_") then return "sy" end
    if n:find("^GA_Hun_AdvancedDash_") or n:find("^GA_Hun_StanceDash_") then return "dg" end
    return nil
end
-- 这一招按平衡表哪个键（瞬影 = cooldown.ShunYingDodge；普通 / 灵蛇剑 = cost.Dodge / cost.SnakeDodge）
function DCD.keyOf(n)
    if n:find("^GA_Hun_SpecialDash_") then return "ShunYingDodge" end
    if n:find("^GA_Hun_StanceDash_") then return "SnakeDodge" end
    return "Dodge"
end
function DCD.on() return (MATCH.role ~= nil or (BASEHOOK.inMp())) and NET.fighting() end
function DCD.syOn() return BAL.on and NET.flagNow("sycd") end     -- §216 房间设置"瞬影冷却"（以前看武器平衡）
function DCD.dgOn() return BAL.on and NET.flagNow("dgc") end      -- §216 房间设置"闪避扣杀气"（以前看武器平衡）
function DCD.secKey(key)    -- 瞬影冷却秒数：不在交手里 / 房间设置"瞬影冷却"关着（§216）= 0；表里没写 = 默认 10
    if not DCD.on() or not DCD.syOn() then return 0 end
    local v = BAL.COOLDOWN[key]
    if v == nil then v = DCD.DEF[key] end
    return v or 0
end
function DCD.costOf(n)      -- 普通闪避这一段扣多少杀气：不在交手里 / 房间设置"闪避扣杀气"关着（§216）/ 不是普通闪避 = 0
    if DCD.kind(n) ~= "dg" or not DCD.on() or not DCD.dgOn() then return 0 end
    return BAL.cost(DCD.keyOf(n))
end
function DCD.reset(why)
    DCD.unlock(getP1(), why)
    local had = DCD.me.exp > 0 or DCD.me.sy.on or DCD.op.sy.at
    DCD.me, DCD.op = { sy = {}, exp = 0, lastAt = -100 }, { sy = {} }
    DCD.hintTill, DCD.muteTill, DCD.opMuteTill, DCD.debit = 0, 0, 0, 0
    if MCD then MCD.reset(why) end      -- §426 招式冷却跟着清零
    if had then DCD.log("瞬影冷却清零（%s）", why or "-") end
end
-- 本机瞬影冷却还剩几秒（没在冷却 = nil）
function DCD.left(tn)
    local l = (DCD.me.exp or 0) - tn
    if l > 0 then return l end
    return nil
end
-- 写我的杀气：只走游戏的改属性函数（AttributeUtils.ModifyCharacterAttributeValue，§113.1），不直接写；失败返回 false, 原因
function DCD.setSh(p1, v)
    if not G.attrModSet then return false, "没有 attrModSet" end
    local okC, r1, r2 = pcall(G.attrModSet, p1, "Shachi", v)
    if not okC then return false, tostring(r1) end
    return r1, r2
end
-- ④ 冷却开始：摘掉天赋瞬身的 GE（瞬影激活前就被游戏挡住）。身上本来没有 / 读不到 / 有关闭文件 → 不摘，只靠事后取消
function DCD.lock(p1, sec)
    if DCD.lk or not valid(p1) then return end
    local f = io.open(DCD.LOCK_OFF, "r")
    if f then f:close(); DCD.log("§200.13 瞬影冷却：有 net/sylock_off.txt，不摘天赋，只靠事后取消"); return end
    local have = G.geSet(p1)
    local short = "GE_Talent_" .. DCD.TAL
    if not (have and have[short]) then
        DCD.log("§200.13 瞬影冷却：身上%s %s，不摘，只靠事后取消", have and "没有" or "读不到效果、不知道有没有", short)
        return
    end
    local path = STD.talentPath(DCD.TAL)
    local std = false        -- 是标准数值临时补的天赋（STD.added 里有）：还原时要是标准数值已经摘了，就别再挂回去
    for _, x in ipairs(STD.added or {}) do if x == path then std = true end end
    local ok = LO.removeGE(p1, path)
    local still = ok and (G.geSet(p1) or {})[short]
    DCD.n.lock = DCD.n.lock + 1
    if ok and not still then DCD.lk = { at = now(), std = std, p = p1 } end
    DCD.log("§200.13 瞬影冷却 %g 秒：摘掉天赋 %s %s（第 %d 次）", sec, short,
        (ok and not still) and "成功，冷却里瞬影放不出来" or (ok and "调用成功但还在身上，只靠事后取消" or "失败，只靠事后取消"), DCD.n.lock)
end
-- 冷却到了 / 清零：挂回去（身上已经有了就不挂；标准数值补的、标准数值已经还原了就不挂）
function DCD.unlock(p1, why)
    local lk = DCD.lk
    if not lk then return end
    if not valid(p1) then p1 = lk.p end
    if not valid(p1) then return end           -- 角色没了（换世界中）：留着，下次再挂
    DCD.lk = nil
    local short = "GE_Talent_" .. DCD.TAL
    local have = G.geSet(p1)
    if not have then DCD.lk = lk; return end      -- 读不到身上的效果（角色还没好）：留着，下次再挂
    if have[short] then DCD.log("§200.13 瞬影冷却结束（%s）：天赋 %s 已经在身上，不用挂", why, short); return end
    if lk.std and not STD.added then DCD.log("§200.13 瞬影冷却结束（%s）：%s 是标准数值临时补的、已还原，不挂", why, short); return end
    local ok = LO.applyGE(p1, STD.talentPath(DCD.TAL), "§200.13 挂回天赋 " .. short)
    if not ok then out("!! §200.13 瞬影冷却结束（%s）：天赋 %s 没挂回去", why, short) end
    DCD.log("§200.13 瞬影冷却结束（%s）：天赋 %s %s", why, short, ok and "已挂回" or "!! 没挂回")
end
-- ① 普通闪避扣杀气（每段一次；PRESS 秒内的算同一段）
function DCD.charge(p1, n, tn)
    local cost = DCD.costOf(n)
    if cost <= 0 then return end
    if tn - DCD.me.lastAt <= DCD.PRESS then return end     -- 连段转接：同一下
    DCD.me.lastAt = tn
    local sh = attrOf(p1, "Shachi")
    if not sh then return end
    local new = math.max(0, sh - cost)
    DCD.n.cost = DCD.n.cost + 1
    local short = sh < cost
    if short then DCD.n.short = DCD.n.short + 1 end
    local ok, msg = true, nil
    if new < sh then ok, msg = DCD.setSh(p1, new) end
    if ok then DCD.debit = DCD.debit + (sh - new) end
    if DCD.clogs < DCD.CLOGS or not ok then
        DCD.clogs = DCD.clogs + 1
        out("§200.10 闪避扣杀气：%s −%g（杀气 %.0f→%.0f%s%s，第 %d 段）", n, cost, sh, ok and new or sh,
            short and "，杀气不足照样闪、扣到 0" or "", ok and "" or ("，!! 没扣成：" .. tostring(msg)), DCD.n.cost)
    end
end
-- netSend 看到我新出现的技能时调：普通闪避扣杀气、照发（返回 false）；瞬影冷却中拦了返回 true（调用方不发这招）
function DCD.check(p1, n, act, tn)
    local k = DCD.kind(n)
    if not k or not DCD.on() then return false end
    if k == "dg" then if DCD.dgOn() then DCD.charge(p1, n, tn) end; return false end
    if not DCD.syOn() then return false end
    local s = DCD.me.sy
    s.blocked = s.blocked or {}
    local why
    if not s.on then
        local l = DCD.left(tn)
        if l then why = string.format("冷却还剩 %.1f 秒", l)
        else s.on, s.last, s.sec = true, tn, DCD.secKey("ShunYingDodge") end
    end
    if not why then DCD.muteTill = 0; return false end
    -- 拦：只取消这一个技能；动作要是已经换成闪避就停掉；瞬影扣的杀气写回；dg= 不发
    s.blocked[n] = true
    if DCD.lk then      -- §200.13 摘了天赋还放出来了：摘天赋这条路没挡住（日志留证据，事后取消兜底）
        DCD.n.leak = DCD.n.leak + 1
        local has = (G.geSet(p1) or {})["GE_Talent_" .. DCD.TAL]
        DCD.log("!! §200.13 摘了天赋瞬影还是放出来了（天赋%s；第 %d 次）→ 事后取消兜底", has and "又回到身上了" or "确实不在身上", DCD.n.leak)
    end
    local gone = G.cancelAbilities(p1, function(x) return x == n end)
    local m = montageOf(p1)
    local cut = DGE.isDodge(m) and cutMontage(p1)
    local back = ""
    local sh = attrOf(p1, "Shachi")
    if sh and NET.prevSh and sh < NET.prevSh - 0.01 then
        local ok = DCD.setSh(p1, NET.prevSh)
        back = string.format("，杀气 %.0f→%.0f %s", sh, NET.prevSh, ok and "写回" or "没写回成")
    end
    DCD.muteTill = tn + 0.4
    DCD.hintTill = tn + DCD.HINT
    DCD.n.me = DCD.n.me + 1
    DCD.log("§200 瞬影冷却：%s %s → %s%s%s（第 %d 次）", n, why,
        #gone > 0 and ("已取消 " .. table.concat(gone, ",")) or "没取消到实例", cut and "，动作已停" or "", back, DCD.n.me)
    return true
end
-- 每次发包：我的瞬影停没停（停了开始冷却）；不在交手里清零
function DCD.frame(p1, act, tn)
    if not DCD.on() then
        if DCD.me.exp > 0 or DCD.me.sy.on or DCD.op.sy.at or DCD.lk then DCD.reset("不在交手里") end
        return
    end
    if DCD.lk and not DCD.left(tn) then DCD.unlock(p1, "冷却到了") end
    local s = DCD.me.sy
    local any = false
    for x in pairs(act or {}) do
        if DCD.kind(x) == "sy" and not (s.blocked and s.blocked[x]) then any = true end
    end
    if s.blocked then for x in pairs(s.blocked) do if not (act or {})[x] then s.blocked[x] = nil end end end
    if any then
        s.on, s.last = true, tn
    elseif s.on then
        s.on, s.endAt = false, tn
        local sec = s.sec or 0
        if sec > 0 then
            DCD.me.exp = math.max(DCD.me.exp or 0, tn + sec)
            DCD.log("瞬影：停了，冷却 %g 秒（只挡瞬影，普通闪避照常）", sec)
            DCD.lock(p1, sec)
        end
    end
end
-- 发 dg= 前问：刚拦掉一下瞬影（它的动作可能闪了一帧）不发
function DCD.muted(tn) return tn < DCD.muteTill end
-- 屏幕提示（对局 HUD，交手中）：拦了之后 HINT 秒内显示瞬影冷却还剩几秒。普通闪避不提示（不冷却了；杀气不足也照样闪，不提示）
function DCD.hintRows(tn)
    local mr = MCD and MCD.hintRows(tn)          -- §426 招式冷却的提示也走这里
    if mr and tn >= DCD.hintTill then return mr end
    if tn >= DCD.hintTill then return nil end
    local l = DCD.left(tn)
    if not l then return nil end
    local c = math.ceil(l)
    return { { string.format("瞬影冷却中 还剩 %d 秒", c), string.format("FLASH STEP COOLDOWN %ds", c) } }
end
-- ③ 替身：对方发来的瞬影在对方冷却里（按收到的事件算）就不放，返回 true；普通闪避不挡
function DCD.puppet(e, tn)
    if DCD.kind(e.name) ~= "sy" or not DCD.on() or not DCD.syOn() then return false end
    local y = DCD.op.sy
    local why
    if y.at and (y.sec or 0) > 0 and tn < y.at + y.sec - DCD.TOL then
        why = string.format("冷却还剩约 %.1f 秒（按上一次瞬影开始算）", y.at + y.sec - tn)
    else
        y.at, y.sec = tn, DCD.secKey("ShunYingDodge")
    end
    if not why then return false end
    DCD.opMuteTill = tn + 0.6
    DCD.n.op = DCD.n.op + 1
    DCD.log("§200 对方瞬影冷却中：远端#%s %s %s → 替身不放（第 %d 次）", tostring(e.id), e.name, why, DCD.n.op)
    return true
end
-- dg= 照播前问：刚挡掉对方一下瞬影就不照播
function DCD.opMuted(tn) return tn < DCD.opMuteTill end

end
