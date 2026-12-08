-- base_wrules.lua —— 从 main.lua 搬出来的 武器平衡规则（§184 / §212 火枪、§242 召唤、§242/§245/§246 火流星、§200 闪避、§200.11 切武器保持杀气，docs/MAIN_SLIM.md）。原来在 main.lua 的 "-- ===… §184 紫冥剑火枪冷却" 和 "-- ===… §200 闪避冷却" 两段
-- 拆分大文件（docs/SPLIT_FILES.md）：整段原样搬出去的同目录子文件。原位置写 local a, b = PART("子文件名", { 用到的局部变量 })，
-- 子文件形如 return function(P__) … return 段外要用的名字 end，返回值原样交回来。先按本文件所在目录载入，再试 mod 宿主给的 M.require（玩法 mod 用 M.require 载入时），最后 require；载不进来直接报错。
local PART_MOD = ...     -- 玩法 mod 的文件经宿主 M.require 载入时，这里是 M（它的 require 按 mod 自己的目录找）
local PART_DIR = (function()
    local info = debug and debug.getinfo and debug.getinfo(1, "S")
    local s = info and info.source or ""
    return s:sub(1, 1) == "@" and s:sub(2):match("^(.*)[/\\]") or nil
end)()
local function PART(name, P)
    local ok, mk = false, nil
    if PART_DIR then ok, mk = pcall(dofile, PART_DIR .. "/" .. name .. ".lua") end
    if not (ok and type(mk) == "function") and type(PART_MOD) == "table" and type(PART_MOD.require) == "function" then
        local okM, mkM = pcall(PART_MOD.require, name)
        if okM and type(mkM) == "function" then ok, mk = okM, mkM else mk = tostring(mk) .. " / " .. tostring(mkM) end
    end
    if not (ok and type(mk) == "function") then
        local ok2, mk2 = pcall(require, name)
        if ok2 and type(mk2) == "function" then ok, mk = ok2, mk2 elseif not ok then mk = tostring(mk) .. " / " .. tostring(mk2) end
    end
    if not (ok and type(mk) == "function") then error("少了 " .. name .. ".lua 或载入失败：" .. tostring(mk)) end
    return mk(P)
end
return function(ctx)
local ST, NET, MATCH, NET_DIR, G = ctx.ST, ctx.NET, ctx.MATCH, ctx.NET_DIR, ctx.G
local valid, rawProp, short, sameObj = G.valid, G.rawProp, G.short, G.sameObj
local getP1, puppet, now, setAttr, cutMontage = G.getP1, G.puppet, G.now, G.setAttr, G.cutMontage
-- main.lua 主循环那段会把 out / attrOf / montageOf 换成计时包装（PROF.wrap），这几个由 ctx 传"调用时再取"的包装，
-- 和搬出来之前一样走计时（docs/MAIN_SLIM.md 规矩 3）
local out, attrOf, montageOf = ctx.out, ctx.attrOf, ctx.montageOf

-- ============================================================ §184 紫冥剑火枪冷却（武器平衡的一部分：平衡表 cooldown.ZiMingJian_HuoQiang，默认 15 秒）
-- 11-09 实测（伤害 50%）：对方连放紫冥剑 DB 召唤火枪 32 次，一次 1–2 秒连射 9–16 发、每发 64–284，最多一次累计 2135。
-- 用户定的规则：火枪召出来 → 在场期间不能再召 → 火枪收掉那一刻起再等 15 秒才能再召。只管火枪，金瓜锤 / 铁伞不管。
-- 用户 11-09 改："不用做配置，这属于武器平衡里的" → 不是房间设置：只在武器平衡开着（BAL.active()）时生效，秒数在 pbz_balance.lua 的
-- cooldown 行，跟着数值表下发（§158 CFG 的 cd=；旧版主机 / 服务器发的表没有 cd= = 15 秒）
-- 两边各记一份："op" = 对方（替身召的那把，挨打方为准）、"me" = 本机玩家。s = { t0 = 召唤成功, endAt = 收掉的时刻, seen, why, nextScan }
-- ① 火枪什么时候算"收掉"：每 SCAN 秒数一次召唤者名下名字带 FlyingGun 的子弹 / 召唤物（G.summonCount：BulletActorBase 状态 2
--    + BP_ZiMingJian_FlyingGun_C 没隐藏），见过之后数到 0 = 收掉；一直没数到（类名不对 / 读不到）或在场超过 CAP 秒 = 按 t0 + CAP 算收掉。
--    CAP 3 秒：日志里一次召唤连射 1–2 秒，召唤后约 0.3 秒开枪；§119 的"火枪打完撤锁定"也是 3 秒（19:18 实测命中在 1 秒内）
-- ② 挨打方（替身侧，ZMX.onSub）：对方的 sub=Summon_Gun_* 来时在挡（在场 / 冷却）→ 不调 TrySummonHuoQiang、也不照播动作，记日志；
--    调成了才开始计（对方 DB 没了 / 调失败只照播动作的，替身那边没有枪，不计）
-- ③ 出手方（本机，GCD.frame / GCD.mine）：挡着时每次驱动把我身上紫冥剑 DB 实例的 HasSummoned_HuoQiang 写成 true —— 技能自己的
--    TrySummonHuoQiang 看到"召过了"就不召（§119.1 第二轮：替身的这个变量一开始是 true，调 TrySummonHuoQiang 不出枪、动作不换）；
--    挡完了把我写的改回 false。万一还是召出来了（拦不住），这个 Gun 动作不发给对方（sub= 不加），对方是旧版也不会召。
--    屏幕提示（对局 HUD）：我在 DB 里时显示"火枪还在场" / "火枪冷却中 还剩 X 秒"
-- 只在对局里、武器平衡开着时管；每回合倒计时开始、对局结束、换对手（新连接 / 序号回退）、换世界都清
GCD = { KEY = "ZiMingJian_HuoQiang", CAP = 3.0, SCAN = 0.25, SEEN_FROM = 0.3, SAME = 1.5, PAT = "FlyingGun", EXTRA = { "BP_ZiMingJian_FlyingGun_C" },
        LOGS = 60, logs = 0, side = { me = {}, op = {} }, hintTill = 0, wrote = nil, probed = {} }
function GCD.log(...)
    if GCD.logs < GCD.LOGS then GCD.logs = GCD.logs + 1; out(...) end
end
function GCD.sec()            -- 冷却秒数：不在对局里 / 房间设置"紫冥剑火枪冷却"关着（§216）= 0（不管）；平衡表 cooldown 里没写 = 0
    if (MATCH.role == nil and not BASEHOOK.inMp()) or not BAL.on then return 0 end     -- §426 用户 11-24：火枪冷却回到武器平衡里（不再看房间设置 gcd）
    return BAL.COOLDOWN[GCD.KEY] or 0
end
function GCD.reset(why)
    local had = GCD.side.me.t0 or GCD.side.op.t0
    GCD.side = { me = {}, op = {} }
    GCD.hintTill, GCD.wrote = 0, nil
    GDMG.reset()                     -- §212
    ZDB.reset()                      -- §370
    TORN.reset()                     -- §383
    SUMD.reset()                     -- §242
    if had then GCD.log("火枪冷却清零（%s）", why or "-") end
end
function GCD.onSummon(who, tn)
    GCD.side[who] = { t0 = tn, nextScan = tn + GCD.SEEN_FROM }
    GCD.log("火枪冷却：%s召出火枪（在场期间不能再召，收掉后再等 %g 秒）", who == "me" and "我" or "对方", GCD.sec())
end
-- 返回 "field"（还在场）/ "cd", 剩余秒数 / nil（能召）
function GCD.status(who, tn)
    local sec = GCD.sec()
    local s = GCD.side[who]
    if sec <= 0 or not s.t0 then return nil end
    if not s.endAt then return "field" end
    local left = s.endAt + sec - tn
    if left > 0 then return "cd", left end
    return nil
end
-- 挨打方：对方的火枪该不该挡。挡 → 日志用的说法；不挡 → nil
function GCD.blockOp(tn)
    local st, left = GCD.status("op", tn)
    if not st then return nil end
    local why = st == "field" and "火枪还在场，替身不召" or string.format("火枪冷却中，替身不召（还剩 %.1f 秒）", left)
    GCD.log("§184 %s", why)
    return why
end
-- 看一边的火枪收没收掉（owner = 召唤者：对方的是替身，我的是我）
function GCD.step(who, owner, tn)
    local s = GCD.side[who]
    if not s.t0 or s.endAt then return end
    if tn >= s.t0 + GCD.CAP then
        s.endAt, s.why = s.t0 + GCD.CAP, s.seen and ("在场满 " .. GCD.CAP .. " 秒（上限）") or ("没数到火枪对象，按上限 " .. GCD.CAP .. " 秒")
    elseif tn >= s.nextScan then
        s.nextScan = tn + GCD.SCAN
        local n, info = G.summonCount(owner, GCD.PAT, GCD.EXTRA)
        if n > 0 and not GCD.probed[who] then
            GCD.probed[who] = true
            GCD.log("火枪冷却：%s的火枪对象 %s（召唤后 %.2f 秒）", who == "me" and "我" or "对方", info, tn - s.t0)
        end
        if n > 0 then s.seen = true
        elseif s.seen then s.endAt, s.why = tn, "火枪对象没了" end
    end
    if s.endAt then
        GCD.log("火枪冷却：%s的火枪收掉（%s，在场 %.2f 秒），%g 秒后能再召", who == "me" and "我" or "对方", s.why, s.endAt - s.t0, GCD.sec())
    end
end
-- 出手方：本机的召唤动作要不要发给对方（false = 不发）。火枪以外的照发
function GCD.mine(hm, tn)
    GDMG.onSub("me", hm, tn)                -- §212 我的锤 / 伞 / 布局反击：这段时间我的火枪命中不按每发算
    if not hm:find("Summon_Gun_", 1, true) then return true end
    local s = GCD.side.me
    if GCD.sec() <= 0 then                  -- §212 冷却整个关着也记我的火枪在场（每发伤害要用），不挡、不提示
        if (MATCH.role ~= nil or (BASEHOOK and BASEHOOK.inMp and BASEHOOK.inMp())) and not (s.t0 and not s.endAt) then GCD.onSummon("me", tn); GDMG.onGun("me", nil, tn) end
        return true
    end
    local st, left = GCD.status("me", tn)
    if not st then GCD.onSummon("me", tn); GDMG.onGun("me", nil, tn); return true end
    if st == "field" and tn - s.t0 < GCD.SAME then return false end     -- 同一次召唤的后半段动作（Gun_03 → Gun_02），不算再召
    GCD.hintTill = tn + 2.0
    GCD.log("!! 火枪冷却：本机%s还是召出了火枪 %s（没拦住），不发给对方", st == "field" and "火枪还在场时" or string.format("冷却还剩 %.1f 秒时", left), hm)
    return false
end
-- 每次发包驱动调（hm = 我当前的动作）：两边的收掉检测 + 本机挡着、在 DB 里时写 HasSummoned_HuoQiang = true
function GCD.frame(p1, hm, tn)
    -- §314 实测（11-15 01:08）：多人房里 MATCH.role 一直是 nil（那是旧 1v1 的），以前这里每帧"清零（不在对局里）"→ 多人房火枪冷却从来没拦过
    -- （GCD.sec 认 inMp，召出时记了、下一帧就清）。多人房的对手替身走 PEER（观战式重放），对方那一侧本来就不挡，只靠出手方这一侧拦
    if MATCH.role == nil and not BASEHOOK.inMp() then
        if GCD.side.me.t0 or GCD.side.op.t0 then GCD.reset("不在对局里") end
        return
    end
    GCD.step("me", p1, tn)
    local pup = puppet()
    GCD.step("op", pup, tn)
    GDMG.frame(p1, pup, hm, tn)     -- §212 锤 / 伞在不在场
    -- 只在我正播紫冥剑 DB 的动作（Hun_ZiMing_Summon_*，布局里都是）时找技能实例：找一次要扫全部技能
    local inDb = (hm or ""):find("Hun_ZiMing_Summon_", 1, true) ~= nil
    local inst = (GCD.side.me.t0 or GCD.wrote) and inDb and LO.activeInstance(p1, ZMX.CLS) or nil
    local st = GCD.status("me", tn)
    if st and inst then
        if rawProp(inst, ZMX.FLAG.Gun) ~= true then
            local ok = pcall(function() inst[ZMX.FLAG.Gun] = true end)
            if not GCD.wrote then GCD.log("火枪冷却：我在紫冥剑 DB 里，%s写成 true（拦召唤）%s", ZMX.FLAG.Gun, ok and "" or " 失败") end
        end
        GCD.wrote = inst
        GCD.hintTill = math.max(GCD.hintTill, tn + 0.3)
    elseif GCD.wrote then
        if not st and inst then pcall(function() inst[ZMX.FLAG.Gun] = false end); GCD.log("火枪冷却：冷却完了，%s改回 false", ZMX.FLAG.Gun) end
        if not (st and inst) then GCD.wrote = nil end
    end
end
-- 对局 HUD 的提示行（文字由 matchRows 套 T()）：nil 或 { 中文, 英文 }
function GCD.hint(tn)
    if tn >= GCD.hintTill then return nil end
    local st, left = GCD.status("me", tn)
    if st == "field" then return { "火枪还在场", "GUNS STILL OUT" } end
    if st == "cd" then
        local n = math.ceil(left)
        return { string.format("火枪冷却中 还剩 %d 秒", n), string.format("GUN COOLDOWN %ds", n) }
    end
    return nil
end

-- ============================================================ §212 紫冥剑火枪每发伤害（武器平衡的一部分：平衡表 sdmg.ZiMingJian_HuoQiang，默认每发 1 点）
-- 用户 11-10："紫冥剑 DB 召出的火枪伤害降到每发 1 点左右，只压火枪，金瓜锤 / 铁伞不变"。三件都是同一招 GA_Hun_ZiMingJian_New_DB_C 召的（§119），
-- 共用系数 0.2（§193 / §177 summon 15 秒），改系数压不了单独一件 → 按"这一下是不是火枪打的"单独改这一下。
-- 伤害在哪台机器算：火枪是替身 / 本人的 DB 技能召的子弹，打谁在谁的本机结算（§184.3）——
--   真人联机：对方替身的枪打我 → 我这边改（GDMG.fix）；我的枪打对方 → 对方机器上替身侧改（对方要是新版，旧版照原伤害）；
--   本地 AI / 假对手：我的枪打在本机替身上、按 td= 回报（TOUCH.mark）→ 这一下按每发的数报（GDMG.mine）。
-- 认不认得出（资产名字表，11-10 离线查，HANDOVER §212.1）：挨打方的掉血里没有"谁打的"，三件的子弹数据都是 PhysicalDamage + ElementDamage，
-- 按伤害类型分不开（不像 §206 冰缓）；能分的是**场上有什么**：火枪本体 BP_ZiMingJian_FlyingGun_C / _HasDisapearSound_C（GCD 在场检测），
-- 锤 BP_ZiMingJian_FlyingHammer(_Enhanced)_C、伞 BP_ZiMingJian_TieSan_C + 飞镖 BP_ZiMIngJian_DBC_Dart_C，都是子弹（BulletOwnerAvatar = 召唤者）。
-- 认作火枪 = ① 这一下记在 DB 那一招上，而且就是召出这把火枪的那次 DB（招式号对得上）② 这把火枪在场（GCD.side，收掉后再宽 LINGER 秒接住
-- 最后几发）③ 同一方的锤 / 伞 / 布局闪避反击这段时间不在场（OTHER：收到召唤动作 / 看到闪避反击动作起算，场上数到它们的对象就跟着，
-- 对象没了再等 OTHER_LINGER 秒；一直没数到按 OTHER_CAP 秒）。三条不全满足就不动——宁可这一下火枪照原伤害，也不碰锤 / 伞。
-- 只在对局交手中 + 武器平衡开 + sdmg 这一项 > 0。挨打方改血先走游戏的改属性函数（G.attrModSet，§113.1），不行再直接写；不调 HUD 回调。
-- 一帧里掉的血算一发（日志里火枪每发各占一帧：mp_probe.log 07:44:03 四发 -65.7）。
GDMG = { KEY = "ZiMingJian_HuoQiang", LINGER = 0.5, OTHER_LINGER = 1.0, OTHER_CAP = 8.0, SCAN = 0.25, SEEN_FROM = 0.3,
         OTHER_PAT = { "FlyingHammer", "TieSan", "Dart" }, OTHER_MON = { "PerfectDodge", "ZuoShang_Dodge" },
         db = {}, other = { me = {}, op = {} }, n = { me = 0, op = 0 }, skip = 0, LOGS = 60, logs = 0, way = nil }
function GDMG.log(...)
    if GDMG.logs < GDMG.LOGS then GDMG.logs = GDMG.logs + 1; out(...) end
end
function GDMG.reset()
    GDMG.db, GDMG.other = {}, { me = {}, op = {} }
end
-- 每发多少点；nil = 不管（不在交手 / 武器平衡关 / 表里写 0）
function GDMG.per()
    if not NET.fighting() or not BAL.active() then return nil end
    local v = BAL.sdmg(GDMG.KEY)
    if not v or v <= 0 then return nil end
    return v
end
-- 火枪召出来了（GCD.onSummon 之后调）：记这把枪是哪一次 DB 召的（招式号）。对方的：ZMX.cur 没了就找最近一次 DB 的判定记录
function GDMG.onGun(who, id, tn)
    if not id and who == "me" then id = PRED.myAttackId() end
    if not id and who == "op" then
        for k, f in pairs(CHG.fired or {}) do if f.name == ZMX.CLS and (not id or k > id) then id = k end end
    end
    GDMG.db[who] = id
end
-- 同一方的紫冥剑召唤动作（sub=）：锤 / 伞（以及别的召唤动作，如布局反击 PerfectDodge）可能在场。火枪 / 起手 / Loop / 收招不算
function GDMG.onSub(who, sm, tn)
    if not sm or not sm:find("Hun_ZiMing_Summon_", 1, true) then return end
    for _, k in ipairs({ "_Gun_", "_Start", "_Loop", "_End" }) do if sm:find(k, 1, true) then return end end
    GDMG.noteOther(who, sm, tn)
end
function GDMG.noteOther(who, why, tn)
    ZDB.start(who, why, tn)          -- §370 锤 / 铁伞 / 漏了的召唤动作：开始看布局分件
    if not GDMG.other[who].t0 then
        GDMG.log("§212 火枪每发伤害：%s %s → 锤 / 伞 / 反击可能在场，这段时间%s火枪的命中不改", who == "me" and "我" or "对方", why, who == "me" and "我" or "对方")
    end
    GDMG.other[who] = { t0 = tn, why = why, seen = false, nextScan = tn + GDMG.SEEN_FROM }
end
function GDMG.inField(who, tn)
    local s = GCD.side[who]
    return s ~= nil and s.t0 ~= nil and (not s.endAt or tn - s.endAt <= GDMG.LINGER)
end
function GDMG.busy(who) return GDMG.other[who].t0 ~= nil end
-- 这一下（记在 id / name 这一招上）是不是 who 那一方的火枪打的
function GDMG.isGun(who, id, name, tn)
    return name == ZMX.CLS and id ~= nil and GDMG.db[who] == id and GDMG.inField(who, tn) and not GDMG.busy(who)
end
-- 每次发包驱动（GCD.frame 里）：锤 / 伞那段还在不在。火枪在场时动作是布局闪避 / 反击也算（反击的子弹看不出是谁的）
function GDMG.frame(p1, pup, hm, tn)
    GDMG.step("me", p1, hm, tn)
    GDMG.step("op", pup, nil, tn)
    ZDB.step("me", p1, tn)          -- §370 布局分件：锤 / 幻化锤 / 铁伞在不在场
    ZDB.step("op", pup, tn)
    TORN.step("me", p1, tn)         -- §383 刺骨混沌火焰龙卷在不在场
    TORN.step("op", pup, tn)
end
function GDMG.step(who, owner, m, tn)
    if GDMG.inField(who, tn) then
        if who == "op" and valid(owner) then m = montageOf(owner) end
        for _, k in ipairs(GDMG.OTHER_MON) do
            if m and m:find(k, 1, true) then
                if not GDMG.busy(who) then GDMG.noteOther(who, m, tn) end
                GDMG.other[who].seen, GDMG.other[who].lastSeen = true, tn
                break
            end
        end
    end
    local o = GDMG.other[who]
    if not o.t0 then return end
    if tn >= o.nextScan then
        o.nextScan = tn + GDMG.SCAN
        local n = valid(owner) and G.summonCount(owner, GDMG.OTHER_PAT) or 0
        if n > 0 then o.seen, o.lastSeen = true, tn end
    end
    local gone = (o.seen and tn - (o.lastSeen or o.t0) > GDMG.OTHER_LINGER) or (not o.seen and tn - o.t0 > GDMG.OTHER_CAP)
    if gone then
        GDMG.log("§212 火枪每发伤害：%s的锤 / 伞 / 反击（%s）%s，火枪的命中照常按每发算", who == "me" and "我" or "对方", o.why or "-",
            o.seen and "收掉了" or ("一直没数到，按上限 " .. GDMG.OTHER_CAP .. " 秒"))
        GDMG.other[who] = {}
    end
end
-- 挨打方改血：先走游戏的改属性函数，不行再直接写；第一次（换路时）记一行走的哪条路
function GDMG.setHp(p1, hp)
    local ok, msg = false, "没有 attrModSet"
    if G.attrModSet then
        local okC, r1, r2 = pcall(G.attrModSet, p1, "Health", hp)
        if okC then ok, msg = r1, r2 else msg = tostring(r1) end
    end
    if not ok and not setAttr(p1, "Health", hp) then return false end
    local way = ok and "改属性函数" or "直接写"
    if GDMG.way ~= way then GDMG.way = way; out("§212 火枪每发伤害：改血走%s（%s）", way, tostring(msg)) end
    return true
end
-- 挨打方（netJudge 掉血那一帧调；step = 这一帧掉的，hpBefore = 这一帧之前的血）：认作对方火枪打的 → 这一下只扣每发的数，
-- 返回改后这一帧该掉的；不管 → nil
-- §496 12-01 用户"火枪也改成直接改子弹"：火枪有专属子弹 B_ZiMingJian_FlyingGun_Bullet。目标是"每发 sdmg 点"（不是倍率），
-- 每发原值随伤害倍率 / 攻击力 / 房间差很多（历史日志 2–489），定不了固定倍率 → 交手中边打边校准：每认出一发火枪（挨打方 GDMG.fix /
-- 我打本地 AI GDMG.mine），按"目标 ÷ 这一发实际扣的"调子弹扣血倍率（BDSEG 同一套改 / 改回），下一发就接近目标；剩下的小误差照旧事后改。
-- 这样火枪一发再也不会先扣几百、再改回 1 点
GDMG.GUN_BD = "B_ZiMingJian_FlyingGun_Bullet"
GDMG.tuneF, GDMG.tuneN = 1.0, 0
function GDMG.tune(step, v, who)
    if not (BDSEG and BDSEG.on and step and step > 0 and v and v > 0) then return end
    local f = math.max(1e-4, math.min(1.0, GDMG.tuneF * v / step))
    if math.abs(f - GDMG.tuneF) < GDMG.tuneF * 0.05 then return end           -- 差不到 5% 不动
    local n = BDSEG.setFactor(GDMG.GUN_BD, f)
    if n > 0 then
        GDMG.tuneN = GDMG.tuneN + 1
        GDMG.log("§496 火枪子弹校准（%s）：这一发扣 %.1f、目标 %g → 子弹扣血倍率 ×%.4g → ×%.4g（%d 项，第 %d 次）",
            who == "me" and "我的火枪打 AI" or "对方火枪打我", step, v, GDMG.tuneF, f, n, GDMG.tuneN)
        GDMG.tuneF = f
    end
end
function GDMG.fix(p1, id, name, step, hpBefore, tn)
    local v = GDMG.per()
    if v and step and step > 0 and GDMG.isGun("op", id, name, tn) then GDMG.tune(step, v, "op") end   -- §496
    if not v or not hpBefore or hpBefore <= 0 or not step or step <= v + 1e-3 then return nil end
    if not GDMG.isGun("op", id, name, tn) then
        if name == ZMX.CLS and GDMG.inField("op", tn) and GDMG.busy("op") then
            GDMG.skip = GDMG.skip + 1
            GDMG.log("§212 火枪每发伤害：对方火枪在场时中招 -%.0f，但锤 / 伞 / 反击也可能在场（%s）→ 不改（第 %d 次）", step, GDMG.other.op.why or "-", GDMG.skip)
        end
        return nil
    end
    if not GDMG.setHp(p1, hpBefore - v) then return nil end
    GDMG.n.op = GDMG.n.op + 1
    GDMG.log("§212 火枪每发伤害：对方火枪打中我 -%.0f → 改成 -%g（远端#%d，第 %d 发；数值表 sdmg.%s）", step, v, id, GDMG.n.op, GDMG.KEY)
    return v
end
-- 本地 AI（TOUCH.mark 记 td= 时调；d = 替身本机这一帧掉的血）：认作我的火枪打的 → 返回这一下该报的数；不管 → nil
function GDMG.mine(id, d, tn)
    local v = GDMG.per()
    if not v or not d or d <= 0 then return nil end
    if not GDMG.isGun("me", id, NET.evName and NET.evName[id], tn) then return nil end
    GDMG.tune(d, v, "me")                                                    -- §496
    GDMG.n.me = GDMG.n.me + 1
    GDMG.log("§212 火枪每发伤害：我的火枪打中替身（本机掉 %.0f）→ 回报按 %g（#%d，第 %d 发）", d, v, id, GDMG.n.me)
    return v
end

-- ============================================================ §370 紫冥剑布局（DB）分件倍数（第五轮平衡，HANDOVER §370）
-- 用户 11-17 第五轮："布局大锤、布局铁壁攻击 +25%"、"强化后的幻化大锤产生的后续火焰特殊攻击 −25%"。锤 / 铁伞 / 火焰都算在
-- GA_Hun_ZiMingJian_New_DB_C 这一招上（系数表定值，§193），表里分不开 → 和 §212 火枪一样按"场上有什么"认这一下是哪件打的，再乘倍数。
-- 资产（_tools/gasgraph 判定字段.jsonl，11-17 离线查）：
--   大锤 B_ZiMingJian_DBB_01 → BP_ZiMingJian_FlyingHammer（Blunt.IronBall，受击强度 Knockback.Heavy）
--   幻化大锤 B_ZiMingJian_DBB_01_Enhanced → BP_ZiMingJian_FlyingHammer_Enhanced（同上），子子弹 B_ZiMingJian_DBB_Flame
--     （标签 Damage.Feature.ElementalConvert.GroundTick、受击强度 None = 地上的火，一跳一跳掉血、不播受击）
--   爆炸 B_ZiMingJian_DBB_03 / 04（Magic.Explosion，受击 Middle）：不确定是哪件生的，按锤算
--   铁壁 = 铁伞 B_ZiMingJian_DBC_01 → BP_ZiMingJian_TieSan（召唤动作 Summon_TieChi，技能函数 TrySummonTieSan）+ 飞镖 B_ZiMingJian_DBC_Dart
--   火枪 DBA_01–03 / DBA_Enhanced_01–05 → FlyingGun_Bullet：走 §212 GDMG（每发固定点数），这里不管
-- 认法（同 GDMG，宁可不改也不乱改）：① 这一下记在 DB 那一招上 ② 同一方的锤 / 幻化锤 / 铁伞对象在场（召唤动作起 SCAN 秒数一次
--   召唤者名下的子弹，没了再宽 LINGER 秒；一直数不到按 CAP 秒放弃）③ 火枪不在场（两样一起在场分不开 → 不改）。
--   幻化锤见过之后 FLAME_HOLD 秒内、挨打的这一下**没有新受击动作**（受击动作位置 < REACT_POS 秒才算新的）→ 算火焰 ×0.75；
--   其余（有新受击）→ 锤 / 铁伞 ×1.25（两件倍数一样，不用再分）。
-- 两边：挨打方（真人联机，对方替身的锤打我）改这一帧掉的血（GDMG.setHp）；本地 AI（我的锤打替身）td= 按倍数报。
-- 只在交手中 + 武器平衡开；net/zdb_off.txt 存在 = 不改（只记日志）。倍数写在这里没进数值表：sd= 不认新键（旧客户端会整张表不收）
ZDB = { MULT = { hammer = 1.25, wall = 1.25, flame = 0.75 }, NAME = { hammer = "大锤", wall = "铁壁（铁伞）", flame = "幻化大锤火焰" },
        PAT = { "FlyingHammer", "TieSan", "DBC_Dart" }, SCAN = 0.25, SEEN_FROM = 0.2, LINGER = 1.0, CAP = 10.0, FLAME_HOLD = 6.0,
        REACT_POS = 0.3, side = { me = {}, op = {} }, n = { me = 0, op = 0 }, LOGS = 80, logs = 0 }
ZDB.OFF_FILE = (NET_DIR or "net") .. "/zdb_off.txt"
function ZDB.log(...)
    if ZDB.logs < ZDB.LOGS then ZDB.logs = ZDB.logs + 1; out(...) end
end
function ZDB.reset() ZDB.side = { me = {}, op = {} } end
function ZDB.off()
    local f = io.open(ZDB.OFF_FILE, "r")
    if f then f:close(); return true end
    return false
end
function ZDB.who(who) return who == "me" and "我" or "对方" end
-- 召唤动作 / 漏了召唤动作（GDMG.noteOther 一并调）：开始（或续上）看这一方的锤 / 铁伞
function ZDB.start(who, why, tn)
    local s = ZDB.side[who]
    if not s.t0 then
        ZDB.side[who] = { t0 = tn, why = why, seen = {}, nextScan = tn + ZDB.SEEN_FROM, capAt = tn + ZDB.CAP }
        return
    end
    s.capAt, s.why = tn + ZDB.CAP, why
end
-- 召唤者名下的锤 / 幻化锤 / 铁伞 / 飞镖各几个（G.summonCount 的分类串 "类×个数 ..."）
function ZDB.classify(info)
    local c = { hammer = 0, enh = 0, wall = 0 }
    for cls, k in tostring(info or ""):gmatch("(%S+)×(%d+)") do
        k = tonumber(k) or 0
        if cls:find("FlyingHammer_Enhanced", 1, true) then c.enh = c.enh + k
        elseif cls:find("FlyingHammer", 1, true) then c.hammer = c.hammer + k
        elseif cls:find("TieSan", 1, true) or cls:find("Dart", 1, true) then c.wall = c.wall + k end
    end
    return c
end
-- 每次发包驱动（GDMG.frame 里）：数一遍，见过的记时间；幻化锤见过 → 之后 FLAME_HOLD 秒火焰可能在烧
function ZDB.step(who, owner, tn)
    local s = ZDB.side[who]
    if not s.t0 then return end
    if tn >= s.nextScan then
        s.nextScan = tn + ZDB.SCAN
        local n, info = 0, nil
        if valid(owner) then n, info = G.summonCount(owner, ZDB.PAT) end
        if n > 0 then
            local c = ZDB.classify(info)
            for k, v in pairs(c) do
                if v > 0 then
                    if not s.seen[k] then
                        ZDB.log("§370 布局分件：%s的%s在场（%s，召唤动作后 %.2f 秒）", ZDB.who(who), k == "enh" and "幻化大锤" or ZDB.NAME[k], tostring(info), tn - s.t0)
                    end
                    s.seen[k] = tn
                end
            end
            if c.enh > 0 then s.flameUntil = tn + ZDB.FLAME_HOLD end
        end
    end
    local last
    for _, t in pairs(s.seen) do if not last or t > last then last = t end end
    local flame = s.flameUntil and tn <= s.flameUntil
    if (last and tn - last > ZDB.LINGER and not flame) or (not last and tn > s.capAt) then
        ZDB.log("§370 布局分件：%s的锤 / 铁伞（%s）%s", ZDB.who(who), s.why or "-", last and "收掉了" or ("一直没数到，按上限 " .. ZDB.CAP .. " 秒放弃"))
        ZDB.side[who] = {}
    end
end
-- 挨打的那个（victim）这一帧有没有新受击动作：受击 / 击退动作、而且刚开始播（位置 < REACT_POS 秒）
function ZDB.react(victim)
    if not (G.activeMontage and valid(victim)) then return false, "-" end
    local _, _, name, pos = G.activeMontage(victim)
    name = name or ""
    local hit = name:find("_Hit_", 1, true) ~= nil or name:find("Knockback", 1, true) ~= nil
    return hit and (pos == nil or pos < ZDB.REACT_POS), name ~= "" and string.format("%s@%.2f", name, pos or -1) or "没动作"
end
-- 这一下是哪件：返回 "hammer" / "wall" / "flame" / nil（不改），第二个返回值是日志用的受击动作
function ZDB.kind(who, victim, tn)
    local s = ZDB.side[who]
    if not s.t0 then return nil end
    if GDMG.inField(who, tn) then return nil, "火枪也在场" end
    local function live(k) return s.seen[k] ~= nil and tn - s.seen[k] <= ZDB.LINGER end
    local react, rm = ZDB.react(victim)
    if not react and s.flameUntil and tn <= s.flameUntil then return "flame", rm end
    if live("hammer") or live("enh") then return "hammer", rm end
    if live("wall") then return "wall", rm end
    return nil, rm
end
function ZDB.per() return NET.fighting() and BAL.active() end
-- 挨打方（netJudge 掉血那一帧，在 GDMG.fix 之后）：认作对方布局的锤 / 铁伞 / 火焰 → 改这一帧掉的血，返回改后的；不管 → nil
function ZDB.fix(p1, id, name, step, hpBefore, tn)
    if name ~= ZMX.CLS or not step or step <= 0.5 or not hpBefore or hpBefore <= 0 or not ZDB.per() then return nil end
    local k, rm = ZDB.kind("op", p1, tn)
    if not k then return nil end
    if hpBefore - step <= 0 then return nil end                 -- 本来就打死了：不动（直接写 0 血不走游戏的死亡流程）
    local v = step * ZDB.MULT[k]
    if hpBefore - v < 1 then v = hpBefore - 1 end              -- 乘了倍数会打死的：留 1 血（同上）
    if math.abs(v - step) < 0.5 then return nil end
    if ZDB.off() then
        ZDB.log("§370 布局分件：对方%s打中我 -%.0f（有 net/zdb_off.txt，不改）", ZDB.NAME[k], step)
        return nil
    end
    if not GDMG.setHp(p1, hpBefore - v) then return nil end
    ZDB.n.op = ZDB.n.op + 1
    ZDB.log("§370 布局分件：对方%s打中我 -%.0f → ×%g = -%.0f（远端#%s，我的动作 %s，第 %d 下）", ZDB.NAME[k], step, ZDB.MULT[k], v, tostring(id), rm or "-", ZDB.n.op)
    return v
end
-- 本地 AI（TOUCH.calc，GDMG.mine 之后）：add = 这一下本来要报的；认作我布局的锤 / 铁伞 / 火焰 → 返回乘过倍数的；不管 → nil
function ZDB.mine(id, add, tn)
    if not add or add <= 0 or not (NET.evName and NET.evName[id] == ZMX.CLS) or not ZDB.per() then return nil end
    local k, rm = ZDB.kind("me", puppet(), tn)
    if not k or ZDB.off() then return nil end
    ZDB.n.me = ZDB.n.me + 1
    ZDB.log("§370 布局分件：我的%s打中替身 %.0f → ×%g = %.0f（#%d，替身动作 %s，第 %d 下）", ZDB.NAME[k], add, ZDB.MULT[k], add * ZDB.MULT[k], id, rm or "-", ZDB.n.me)
    return add * ZDB.MULT[k]
end

-- ============================================================ §383 刺骨混沌火蓄力：火焰龙卷触发后的伤害再 ×1.2（第六轮平衡，HANDOVER §383）
-- 用户 11-17 第六轮："火模式_重攻击蓄力伤害 +10%（成功触发火焰龙卷以后的伤害全部 +20%）"。+10% 已进系数表（§379，整招 ×1.1）；
-- 龙卷的伤害也记在 GA_Hun_Chaos_B_Hold_Fire_C 这一招上，表里一招一个数分不开 → 照 §370 ZDB"按场上有什么认"，龙卷那部分再 ×1.2。
-- 资产（_tools/gasgraph chaos.json / 判定字段.jsonl，11-17 离线查）：
--   这一刀 B_Hun_Chaos_B_01_Fire_Hold（扫掠判定 SweepTrace，物理 1.0 + 元素 1.0，受击强度 Knockback.Heavy）
--   龙卷 B_Hun_Chaos_B_03_Fire_Hold → BP_ChaosBlade_ChaosTornadoSuck（投射物，锁定目标、落地、5 秒，混沌 3.0 + 元素 3.0，受击 Middle）
--     开始时和每 0.2 秒生子子弹 B_Hun_Chaos_B_02_Fire_Hold → BP_ChaosBlade_ChaosTornado（重叠判定、跟着龙卷、每 0.5 秒一跳、混沌 0.35、受击 Light）
--     + 吸人的 B_Hun_Chaos_B_04_Fire_Hold_RootmotionSource（0 伤害）
--   日志（E:\Download\mp_probe (30).log 10:46:08–10:46:15，我打本地 AI）：同一招 #1216 先 −243（替身 Hit_Knockback）= 那一刀，之后 −71、
--   每 0.5 秒左右 −35 = 龙卷；本机 11-16 10:20:02 对方火蓄力那一刀打中我 −430、之后没有龙卷（没触发）→ 龙卷是"那一刀打中 + 条件满足"才生
-- 认法（宁可不改也不乱改）：① 这一下记在火蓄力这一招上 ② 同一方名下的龙卷（G.summonCount 名字带 ChaosTornado）在**更早的一次扫描**里
--   已经见过、最近 LINGER 秒内还在（龙卷是那一刀打中才生的：那一刀掉血那一帧龙卷最多刚出现，按"同一帧才见到"排除）
--   ③ 挨打的这一下不是新的击退受击（那一刀是 Knockback.Heavy，龙卷是 Middle / Light；双保险，防止龙卷比那一刀先生）。
-- 开始数：放火蓄力（我：ULT.emit；对方：替身放这招 AIR.fire）；没见到前每 SCAN 秒扫一次、见到后 SCAN_LIVE 秒；CAP 秒没见到放弃。
-- 两边：挨打方（真人联机，对方替身的龙卷打我）改这一帧掉的血（GDMG.setHp）；本地 AI（我的龙卷打替身）td= 按倍数报。
-- 只在交手中 + 武器平衡开；net/torn_off.txt 存在 = 不改（只记日志）。倍数写在这里没进数值表（同 §370：sd= 不认新键）。
-- 旧版客户端没有这段：对旧版来说龙卷照原样（只有表里的 ×1.1）
TORN = { CLS = "GA_Hun_Chaos_B_Hold_Fire_C", MULT = 1.2, PAT = { "ChaosTornado" }, SCAN = 0.1, SCAN_LIVE = 0.25, LINGER = 0.6,
         CAP = 5.0, REACT_POS = 0.3, side = { me = {}, op = {} }, n = { me = 0, op = 0 }, LOGS = 80, logs = 0 }
TORN.OFF_FILE = (NET_DIR or "net") .. "/torn_off.txt"
function TORN.log(...)
    if TORN.logs < TORN.LOGS then TORN.logs = TORN.logs + 1; out(...) end
end
function TORN.reset() TORN.side = { me = {}, op = {} } end
function TORN.off()
    local f = io.open(TORN.OFF_FILE, "r")
    if f then f:close(); return true end
    return false
end
function TORN.who(who) return who == "me" and "我" or "对方" end
-- 放火蓄力：开始（或续上）数这一方的龙卷。上一个龙卷还在场就接着认（它后面的跳伤会记在新这一招上，照样是龙卷）
function TORN.start(who, tn)
    local s = TORN.side[who]
    if not s.t0 then
        TORN.side[who] = { t0 = tn, nextScan = tn, capAt = tn + TORN.CAP }
        return
    end
    s.t0, s.capAt, s.nextScan = tn, tn + TORN.CAP, math.min(s.nextScan or tn, tn)
end
-- 每次发包驱动（GDMG.frame 里）：数一遍龙卷，记第一次见到 / 最近见到的时刻
function TORN.step(who, owner, tn)
    local s = TORN.side[who]
    if not s.t0 then return end
    if tn >= s.nextScan then
        s.nextScan = tn + (s.seenAt and TORN.SCAN_LIVE or TORN.SCAN)
        local n, info = 0, nil
        if valid(owner) then n, info = G.summonCount(owner, TORN.PAT) end
        if n > 0 then
            if not s.seenAt then
                s.seenAt = tn
                TORN.log("§383 火焰龙卷：%s的龙卷在场（%s，放火蓄力后 %.2f 秒）", TORN.who(who), tostring(info), tn - s.t0)
            end
            s.last = tn
        end
    end
    if s.last and tn - s.last > TORN.LINGER then
        TORN.log("§383 火焰龙卷：%s的龙卷收掉了（在场 %.1f 秒）", TORN.who(who), s.last - s.seenAt)
        if tn < s.capAt then s.seenAt, s.last = nil, nil else TORN.side[who] = {} end     -- 又放了一次火蓄力：接着等新的
    elseif not s.last and tn > s.capAt then
        TORN.log("§383 火焰龙卷：%s放了火蓄力，%g 秒内没见到龙卷（没触发，或类名对不上）", TORN.who(who), TORN.CAP)
        TORN.side[who] = {}
    end
end
-- 挨打的那个（victim）这一帧是不是新的击退受击（那一刀 Knockback.Heavy）
function TORN.slash(victim)
    if not (G.activeMontage and valid(victim)) then return false, "-" end
    local _, _, name, pos = G.activeMontage(victim)
    name = name or ""
    local kb = name:find("Knockback", 1, true) ~= nil
    return kb and (pos == nil or pos < TORN.REACT_POS), name ~= "" and string.format("%s@%.2f", name, pos or -1) or "没动作"
end
-- 这一下算不算龙卷：返回 true / false, 日志用的说法
function TORN.kind(who, victim, tn)
    local s = TORN.side[who]
    if not (s.seenAt and s.last) or tn - s.last > TORN.LINGER then return false, "龙卷不在场" end
    local slash, rm = TORN.slash(victim)
    if s.seenAt >= tn then return false, "龙卷这一帧才出现，算那一刀（" .. rm .. "）" end
    if slash then return false, "新的击退受击，算那一刀（" .. rm .. "）" end
    return true, rm
end
function TORN.per() return NET.fighting() and BAL.active() end
-- 挨打方（netJudge 掉血那一帧，在 ZDB.fix 之后）：认作对方的龙卷 → 改这一帧掉的血，返回改后的；不管 → nil
function TORN.fix(p1, id, name, step, hpBefore, tn)
    if name ~= TORN.CLS or not step or step <= 0.5 or not hpBefore or hpBefore <= 0 or not TORN.per() then return nil end
    local ok, rm = TORN.kind("op", p1, tn)
    if not ok then
        if TORN.side.op.seenAt then TORN.log("§383 火焰龙卷：对方火蓄力打中我 -%.0f，不乘（%s，远端#%s）", step, rm, tostring(id)) end
        return nil
    end
    if hpBefore - step <= 0 then return nil end                 -- 本来就打死了：不动（同 §370）
    local v = step * TORN.MULT
    if hpBefore - v < 1 then v = hpBefore - 1 end              -- 乘了会打死的：留 1 血
    if math.abs(v - step) < 0.5 then return nil end
    if TORN.off() then
        TORN.log("§383 火焰龙卷：对方龙卷打中我 -%.0f（有 net/torn_off.txt，不改）", step)
        return nil
    end
    if not GDMG.setHp(p1, hpBefore - v) then return nil end
    TORN.n.op = TORN.n.op + 1
    TORN.log("§383 火焰龙卷：对方龙卷打中我 -%.0f → ×%g = -%.0f（远端#%s，我的动作 %s，第 %d 下）", step, TORN.MULT, v, tostring(id), rm or "-", TORN.n.op)
    return v
end
-- 本地 AI（TOUCH.calc，ZDB.mine 之后）：add = 这一下本来要报的；认作我的龙卷 → 返回乘过倍数的；不管 → nil
function TORN.mine(id, add, tn)
    if not add or add <= 0 or not (NET.evName and NET.evName[id] == TORN.CLS) or not TORN.per() then return nil end
    local ok, rm = TORN.kind("me", puppet(), tn)
    if not ok then
        if TORN.side.me.seenAt then TORN.log("§383 火焰龙卷：我的火蓄力打中替身 %.0f，不乘（%s，#%d）", add, rm, id) end
        return nil
    end
    if TORN.off() then return nil end
    TORN.n.me = TORN.n.me + 1
    TORN.log("§383 火焰龙卷：我的龙卷打中替身 %.0f → ×%g = %.0f（#%d，替身动作 %s，第 %d 下）", add, TORN.MULT, add * TORN.MULT, id, rm or "-", TORN.n.me)
    return add * TORN.MULT
end

-- ============================================================ §242 召唤类影之武装：召唤物打中一下只扣 1 点（用户 11-11 定）
-- 剑客召集令 GA_JianKeZhaoJiLing_*、草偶丝线 GA_CaoOuSiXian_*、枯叶丝竹串 GA_KuYeSiZhuChuan_*、虚空化山 GA_XuKongHuaShan_*
-- 召出来的 NPC / 召唤物打人，每下只算 1 点。做法照 §212 火枪（GDMG）：
--   伤害在挨打方本机算（对方替身召的东西打在我身上），认得出这一下是这几件召出来的 → 把这一下的掉血改成 1；
--   本地 AI / 假对手这边是我的召唤物打替身，td= 这一下也按 1 报；两边规则一致。
-- 认法：① 这一下记在这件影之武装的召唤招上（判定窗口一直在，召唤后 8 秒内的命中都记给它）；
--       ② 没有判定窗口的掉血（召唤物自己打，游戏不开招式窗口）：召唤动作后 FIELD_HOLD 秒内、替身近处有认出来的召唤物 → 也算。
-- 只在交手中 + 武器平衡开 + sdmg 这一项 > 0 时生效（和 GDMG 一样）。数值表 sd= 里可以按件覆盖，没写按 1 点。
-- 全局表（主代码块 local 已满）
SUMD = { KEY = "Summon", FIELD_HOLD = 20.0, LOGS = 40, logs = 0, n = { me = 0, op = 0 }, field = nil, fieldName = nil }
SUMD.OFF = (NET_DIR or "net") .. "/summon_dmg_off.txt"
SUMD.FAM = {
    { pat = "^GA_JianKeZhaoJiLing_", key = "ShachiWeapon_JianKeZhaoJiLing", name = "剑客召集令" },
    { pat = "^GA_CaoOuSiXian_", key = "ShachiWeapon_CaoOuSiXian", name = "草偶丝线" },
    { pat = "^GA_KuYeSiZhuChuan_", key = "ShachiWeapon_KuYeSiZhuChuan", name = "枯叶丝竹串" },
    { pat = "^GA_XuKongHuaShan_", key = "ShachiWeapon_XuKongHuaShan", name = "虚空化山" },
}
-- net/summon_dmg_off.txt 存在 = 不改召唤物伤害（照原版）；只影响这一项，召唤物阵营 / 认出来那套还在
function SUMD.off()
    local f = io.open(SUMD.OFF, "r")
    if f then f:close(); return true end
    return false
end
function SUMD.log(...)
    if SUMD.logs < SUMD.LOGS then SUMD.logs = SUMD.logs + 1; out(...) end
end
function SUMD.reset()
    SUMD.n, SUMD.field, SUMD.fieldName = { me = 0, op = 0 }, nil, nil
end
-- 这一招是不是这几件的召唤招（被动不算：被动不会打人）
function SUMD.on(name)
    if not name or name:find("Passive", 1, true) then return nil end
    for _, f in ipairs(SUMD.FAM) do
        if name:match(f.pat) then return f end
    end
    return nil
end
function SUMD.per(name)
    if not NET.fighting() or not BAL.active() or SUMD.off() then return nil end
    local f = SUMD.on(name)
    local v = f and BAL.sdmg(f.key) or BAL.sdmg(SUMD.KEY)
    if v == nil then v = BAL.sdmg(SUMD.KEY) end
    if not v or v <= 0 then return nil end
    return v
end
-- 替身刚放了这几件的召唤：这次召唤的东西还在不在（SUMMON.mine 里有它认出来的召唤物；认不出来也算，按召唤动作后 8 秒）
function SUMD.near(tn)
    local at = ST.summonArmAt
    if not (at and tn >= at and tn - at <= SUMD.FIELD_HOLD) then return false end
    local f = SUMD.on(ST.summonName or "")
    if not f then return false end
    for p, a in pairs(SUMMON.mine or {}) do
        if valid(a) then SUMD.field, SUMD.fieldName = a, f.name; return true, f end
    end
    -- 召唤物没认出来（阵营 / 主人读不到）：召唤动作刚放完的 8 秒内也按它算（那时候判定窗口通常还开着）。
    -- 超过 8 秒还没有认出来的召唤物，就不动（免得把摔伤 / 别的伤害当成召唤物）。
    if tn - at <= 8.0 then SUMD.field, SUMD.fieldName = nil, f.name; return true, f end
    return false
end
-- 挨打方（netJudge 掉血那一帧调）：认作对方这几件的召唤物打的 → 这一下只扣每件的数；不管 → nil
function SUMD.fix(p1, name, step, hpBefore, tn)
    local v = SUMD.per(name)
    if not v or not hpBefore or hpBefore <= 0 or not step or step <= v + 1e-3 then return nil end
    if not SUMD.on(name) then return nil end
    if not GDMG.setHp(p1, hpBefore - v) then return nil end
    SUMD.n.op = SUMD.n.op + 1
    SUMD.log("§242 召唤物每下伤害：对方 %s 的召唤物打中我 -%.0f → 改成 -%g（第 %d 次；数值表 sdmg.%s）",
        SUMD.on(name).name, step, v, SUMD.n.op, SUMD.on(name).key)
    return v
end
-- 挨打方、没有判定窗口的掉血（召唤物自己打）：认得出是召唤物 → 只扣每件的数
function SUMD.fixField(p1, step, hpBefore, tn)
    if not hpBefore or hpBefore <= 0 or not step or step <= 0 then return nil end
    local ok, f = SUMD.near(tn)
    if not ok then return nil end
    local v = SUMD.per(ST.summonName) or 1
    if step <= v + 1e-3 then return nil end
    if not GDMG.setHp(p1, hpBefore - v) then return nil end
    SUMD.n.op = SUMD.n.op + 1
    SUMD.log("§242 召唤物每下伤害：%s打中我 -%.0f（没有招式窗口）→ 改成 -%g（召唤后 %.1f 秒，第 %d 次）",
        f.name, step, v, tn - (ST.summonArmAt or tn), SUMD.n.op)
    return v
end
-- 本地 AI（TOUCH.mark 记 td= 时调；d = 替身本机这一帧掉的血）：认作我的召唤物打的 → 返回这一下该报的数；不管 → nil
function SUMD.mine(id, d, tn)
    local name = NET.evName and NET.evName[id]
    local v = SUMD.per(name)
    if not v or not d or d <= 0 or not SUMD.on(name) then return nil end
    SUMD.n.me = SUMD.n.me + 1
    SUMD.log("§242 召唤物每下伤害：我的 %s 打中替身（本机掉 %.0f）→ 回报按 %g（#%d，第 %d 次）",
        SUMD.on(name).name, d, v, id, SUMD.n.me)
    return v
end

-- ↓ 这一段搬到 base_wrules_fire.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("base_wrules_fire", {
    NET = NET, MATCH = MATCH, NET_DIR = NET_DIR, G = G,
    valid = valid, sameObj = sameObj, getP1 = getP1, now = now,
    setAttr = setAttr, cutMontage = cutMontage, out = out, attrOf = attrOf,
    montageOf = montageOf,
})
-- ↓ 这一段搬到 base_wrules_misc.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("base_wrules_misc", {
    ST = ST, NET = NET, MATCH = MATCH, G = G,
    valid = valid, rawProp = rawProp, getP1 = getP1, puppet = puppet,
    now = now, cutMontage = cutMontage, out = out, attrOf = attrOf,
    montageOf = montageOf,
})
return {
    SEG1121 = SEG1121,
    GCD = GCD,
    GDMG = GDMG,
    SUMD = SUMD,
    HLFX = HLFX,
    DCD = DCD,
    SWK = SWK,
    ZMC = ZMC,
    UICH = UICH,
}
end
