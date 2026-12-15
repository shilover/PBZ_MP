-- base_predict.lua —— 从 main.lua 原样搬出来的一段：§104 替身反应预测 / 追帧纠正 + §105.3 + §396 红蓝光反击链诊断（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local NET_DIR, ST, NET, MATCH, REP, out, G, pathOf = P__.NET_DIR, P__.ST, P__.NET, P__.MATCH, P__.REP, P__.out, P__.G, P__.pathOf
local valid, rawProp, getP1, puppet, now, attrOf, hpOf, setAttr = P__.valid, P__.rawProp, P__.getP1, P__.puppet, P__.now, P__.attrOf, P__.hpOf, P__.setAttr
local montageOf, cutMontage, yawOf, RES_NAME, isAttackAbility, DEFLECT_ANIMS, playNamed, puppetAttacking = P__.montageOf, P__.cutMontage, P__.yawOf, P__.RES_NAME, P__.isAttackAbility, P__.DEFLECT_ANIMS, P__.playNamed, P__.puppetAttacking
-- ============================================================ §104 替身反应预测 / 追帧纠正
-- 用户 2026-11-06："某个玩家经常会成功格挡，那下次攻击时要不要先播放他的格挡，等对面消息回来了再看要不要掐断当前动作追帧到实际动作"。
-- 以前：我的刀在本机碰到替身 → 本机游戏给替身播的受击同一帧掐掉（v0.9.9 suppressLocalReact），替身什么都不播，
--   等对方判定回来（一个往返 + 判定，通常 0.2–0.7 秒）才播格挡 / 受击，画面上刀穿过去、过一会儿才有反应。
-- 现在：碰到的那一帧就按这个对手的历史猜结果——
--   猜格挡（P ≥ DEF_TH）→ 掐掉本机受击、立刻播格挡动作；
--   猜中招（P ≤ HIT_TH）→ 本机游戏的受击留着（时机是准的）；
--   拿不准 → 和以前一样掐掉、等结果。
--   结果回来：猜对了不重播；猜错了停掉预播的、从"碰到之后过了多久"那一秒播起实际的动作（追帧，最多 SEEK_MAX）；落空则收掉预播的。
-- P = 这个对手"被我砍到时防住"的比例，分两桶：碰到时他在不在格挡（gd= 字段，旧版对方没有 → 看最近有没有收到架势招）。
--   每桶带先验（格挡中 3:1 偏防住，不在格挡 0.5:2.5 偏中招），每次观察先乘 DECAY 再加 1，所以跟着这个人最近的习惯走。
--   换对手 / 对方重启时清零（和 LAT.reset 同时）。
-- 替身动作优先级（评估见 HANDOVER §104.1），高的在播时低的不播：
--   倒地 > 破防（brk=）> 受击（hr=，对方真被打断）> 出招（ev=，攻击优先）> 判定结果（格挡 / 受击）> 预测 > 本机游戏的反应（掐掉）
-- 全局表：主代码块的 local 已满 200 个
PRED = { on = true, LOCAL_HIT = true, DEF_TH = 0.6, HIT_TH = 0.35, DECAY = 0.9, WAIT = 1.6,
         SEEK_MAX = 0.25, SEEK_MIN = 0.03, KEEP_FRAMES = 40, HR_HOLD = 0.5, BRK_HOLD = 1.5, STANCE_HOLD = 1.5, LOGS = 40, logs = 0,
         SKILL_MIN_S = 3, SKILL_MISS_TH = 0.5, SKILL_AI_MIN_S = 3, SKILL_AI_MISS_TH = 0.85, SKILL_PRIOR_HIT = 1,
         skillsH = {}, skillsAI = {},
         PRIOR = { g = { 3.0, 1.0 }, n = { 0.5, 2.5 } },     -- { 防住, 中招 } 的初始计数：g = 格挡中，n = 没在格挡
         b = nil, pend = nil, pends = {},
         st = { contact = 0, busy = 0, prior = 0, preDef = 0, preHit = 0, preMiss = 0, wait = 0, right = 0, wrong = 0, fix = 0, undo = 0, nores = 0 } }

function PRED.reset()
    PRED.b = { g = { PRED.PRIOR.g[1], PRED.PRIOR.g[2] }, n = { PRED.PRIOR.n[1], PRED.PRIOR.n[2] } }
    PRED.pend = nil
    PRED.pends = {}
    PRED.skillsH = {}
    PRED.skillsAI = {}
    if NET then
        NET.resKind = {}
        NET.resAtkTime = {}
        NET.rDodgeAt = nil
    end
end

-- §236 在线学习：按我出的招（技能名）分桶的落空率（真人 / AI 分开学）
function PRED.getSkillStats(skill, isAi)
    if not skill or skill == "" then return 0, 0 end
    local tbl = isAi and PRED.skillsAI or PRED.skillsH
    if not tbl then return 0, 0 end
    local s = tbl[skill]
    if not s then return 0, 0 end
    local tot = s.hit + s.miss
    return s.n or 0, (tot > 0 and (s.miss / tot) or 0)
end

function PRED.learnSkill(skill, isMiss, isAi)
    if not skill or skill == "" then return end
    local tbl = isAi and PRED.skillsAI or PRED.skillsH
    if not tbl then return end
    local s = tbl[skill]
    if not s then
        s = { hit = PRED.SKILL_PRIOR_HIT or 1, miss = 0, n = 0 }
        tbl[skill] = s
    end
    s.n = s.n + 1
    if isMiss then
        s.miss = s.miss + 1
    else
        s.hit = s.hit + 1
    end
end

-- 对方这一刻在不在格挡：状态包 gd=（§104 起发）；旧版对方 → 最近 STANCE_HOLD 秒内收到过架势招、之后没出过攻击招
function PRED.guarding(tn, rn)
    rn = rn or NET
    if rn.rgd ~= nil then return rn.rgd end
    return rn.rStanceAt ~= nil and tn - rn.rStanceAt < PRED.STANCE_HOLD
end

-- 防住的概率（纯函数）
function PRED.prob(g)
    if not PRED.b then PRED.reset() end
    local c = PRED.b[g and "g" or "n"]
    return c[1] / (c[1] + c[2])
end

function PRED.learn(g, isDef)
    if not PRED.b then PRED.reset() end
    local c = PRED.b[g and "g" or "n"]
    c[1], c[2] = c[1] * PRED.DECAY + (isDef and 1 or 0), c[2] * PRED.DECAY + (isDef and 0 or 1)
end

-- 优先级仲裁：替身现在有更高优先级的动作在播 → 返回原因（不该再播格挡 / 受击 / 预测），否则 nil
-- §456 预播 / 先到的格挡：本地 AI 按替身武器挑（DEFANIM），真人对战照旧荡寇那两个
function PRED.playDef(pup, kind, rn, wid)
    if rn and rn ~= NET then return DEFANIM.play(pup, kind, wid) end     -- §527 新版房间：按这个替身的武器挑（荡寇那两个多半没加载）
    if NET.rai then return DEFANIM.play(pup, kind) end
    NET.defIdx = (NET.defIdx or 0) % #DEFLECT_ANIMS + 1
    local a = DEFLECT_ANIMS[NET.defIdx]
    return playNamed(pup, a), a
end

-- 12-06 木桩（按住格挡）在我这边破防了：破防动作是本机游戏播的（不走对方的 brk=，NET.rbrkAt 没记），
-- 以前破防后挨的刀被预测成"格挡"、预播格挡动作盖掉破防踉跄。窗口 = 联机程序 BreakStun（这段它也按中招回报）
PRED.DUMMY_BRK = 1.5
function PRED.dummyBroken(tn)
    if not NET.rdummy then return false end
    local n = TOUCH and TOUCH.brkName
    if not (n and n:find("Break", 1, true) and not n:find("BreakEscape", 1, true)) then return false end
    return TOUCH.brkSeen ~= nil and tn - TOUCH.brkSeen < PRED.DUMMY_BRK
end

function PRED.busy(pup, tn, rn)
    rn = rn or NET
    if REP.on then return "在回放" end
    if rn.remoteHp and rn.remoteHp <= 0 then return "已倒地" end
    if rn.rbrkAt and tn - rn.rbrkAt < PRED.BRK_HOLD then return "在破防" end
    if rn == NET and PRED.dummyBroken(tn) then return "在破防（木桩）" end
    if rn.lastHrAt and tn - rn.lastHrAt < PRED.HR_HOLD then return "在受击（对方真被打断）" end
    local atk = puppetAttacking(pup)
    if atk then return "在出招 " .. atk end
    return nil
end

-- 我最近一招的招式号（判定结果按它对账）：从最新的往回找 5 个，找第一个攻击招
function PRED.myAttackId()
    local id = NET.evId or 0
    for k = id, math.max(1, id - 4), -1 do
        local n = NET.evName and NET.evName[k]
        if n and isAttackAbility(n) then return k end
    end
    return id
end

-- §107 我的刀在本机真的碰到替身（用户 2026-11-06"跟 AI 对战，对着空气出招 AI 都在掉血"）：
-- 本地 AI 没有游戏，以前对我的每一招都按难度随机回报中招 / 格挡，不管碰没碰到。现在本机看到碰到就记下这招的招式号，
-- 状态包 tc=<招式号,...> 发出去（TOUCH.KEEP 秒），AI 只回报碰到过的招，没碰到的报落空。真人对手不看 tc=（它自己的游戏判定）。
-- 碰到 = 本机游戏给替身播受击动作（suppressLocalReact 的 _Hit_），或替身本机血量掉了（刀落在出招 / 霸体中的替身上不一定播受击）
-- §115 本机真实伤害（用户 2026-11-06"天煞双钺的大招打不掉伤害"：AI 每招固定扣 400、一招只算一次，多段大招也就 400）：
-- 替身本机掉的血按招式号累加，乘上对方给我的替身乘的系数（伤害倍率 × 武器平衡 / 影之武装，同 LO.rescale），
-- 状态包 td=<招式号:累计伤害,...> 发出去；AI 按它扣血、后几段报"追加命中"。没有 td= 的旧模组 AI 照旧按 400。真人对手不看 td=
TOUCH = { ids = {}, dmg = {}, KEEP = 2.0, n = 0, SUM_WIN = 20.0, ATK_LIVE = 3.0, sumLogs = 0,
          -- §388 紫冥剑收尾招的飞剑：飞剑是收尾招放完 0.3–2 秒才打到，掉血时我可能已经接了下一招；
          -- 以前 TOUCH.srcId 一律记在"最近一招"上，飞剑伤害记到下一招头上、收尾招被判落空（§370.2 07:02:16 #995 ABB → #996 B_C -225）。
          -- 现在收尾招放出来就记下它，掉血时飞剑还在场（BP_Hun_ZiMingJian_FlyingSword_Shoot）→ 记回发射它的那一招。
          SWORD = { ["GA_Hun_ZiMingJian_New_ABB_C"] = true, ["GA_Hun_ZiMingJian_New_BBB_C"] = true,
                    ["GA_Hun_ZiMingJian_New_AAAAA_C"] = true, ["GA_Hun_ZiMingJian_New_AABB_C"] = true,
                    ["GA_Hun_ZiMingJian_New_AAABB_C"] = true },
          SWORD_WIN = 3.0, sword = nil, swordAt = nil, swordN = 0, swordLogs = 0, swordMissFor = nil, swordMissLogs = 0,
          -- §388 落空行带招名：NET.evName 只留 300 个号，落空往往 1.5 秒后才回来，那时名字已经清了（旧日志里落空行只有编号）
          names = {}, nameAt = {}, NAME_WIN = 60.0 }
-- §350 我的召唤物（绝影分身 / 召唤类影之武装）打替身：掉血以前记在 PRED.myAttackId()（最近 5 个事件里最后一个攻击招）上——
-- 放分身前那一刀（11-16 15:27 是切刀斩 #133，早已报完落空、在 AI 那边过期），分身那一招 GA_Hun_Double_JueYing_Clone_C 不算攻击招，
-- 本地 AI 也不登记 → 分身打木桩 47 秒一点血没扣。现在：SUM_WIN 秒内放过召唤、而且召唤比最后那个攻击招新（或那一招已经放出去 ATK_LIVE 秒），
-- 这一下记在召唤那一招上（本地 AI 那边 LocalAi.IsSummonCast 登记它、等最多 8 秒碰到、之后 20 秒内接着记）
-- §378 红妆鬼斩的石蒜花（内测反馈 11-17"大招的巨大石蒜花爆炸后没伤害，其他形式的石蒜花有"，打本地 AI）：
-- 花是留场子弹（BP_Hun_GuiTouBlade_Flower_Big / Small），由武器被动 GA_Hun_GuiTouBlade_Passive 引爆；带"手动引爆"升级
-- （GE_Weapon_GuiTouBlade_CanManualExplode）时花不自己炸，要按键引爆，往往是放完招好几秒以后（本机日志 11-16 / 11-17 三次大招，
-- 花放了 5–9 秒到对局结束都还在场上）。引爆那一下替身掉的血以前记在 PRED.myAttackId() 上：早已结算完的那招，
-- 或中间冲刺这类非攻击招 → 本地 AI 那边那招的结果 3 秒没动静就丢了 / 根本不登记 → 整次爆炸没伤害。
-- 连招撒的花多半被下一刀打中时引爆（记在那一刀上），所以"其他形式的有伤害"。
-- 现在：FLOWER_WIN 秒内出过红妆鬼斩的攻击招、而最近没有新出的攻击招（ATK_LIVE 秒内）→ 记在那一招上；
-- 本地 AI 那边 LocalAi.IsLingerCast 让这些招的结果多留 SummonKeep 秒、判了落空后碰到改判中招；
-- 这一招的累计伤害（td=）也多留（TOUCH.wire），不然过期后重新从 0 记、比 AI 那边记的累计小，AI 不补扣
-- §380.1 累计多留不只红妆鬼斩：荡寇凶刃大招第二下（击退）到最后一下（挑飞）隔约 3 秒，中间替身一直在播同一个击退受击，
-- §366（0.34.4 起）接着播的帧不再算碰到 → 2 秒（KEEP）没动静这招的累计就清了，最后一下重新从 0 记（−135 < 已记的 −234），
-- 本地 AI 那边 Math.Max 不补扣 → "大招最后一击没伤害"（玩家 v0.34.6 日志 16:03:46 #1832：−117 / −117，16:03:51 挑飞、杀气 −242，0 追加；
-- 0.34.3 同一招 3 秒的空当里受击帧还在刷碰到，累计没清，最后一下照算）。现在任何招过期时累计都先留 LINGER 秒（= LocalAi.SummonKeep，
-- AI 那边结果最长也只留这么久），同一招号再碰到就接着记；过了 LINGER 才丢、才 AIF.flush（上限记账也接着算）
TOUCH.FLOWER_WIN, TOUCH.flowerLogs, TOUCH.lingerDmg = 20.0, 0, {}
TOUCH.LINGER, TOUCH.lingerAt, TOUCH.lingerLogs = 20.0, {}, 0
function TOUCH.isFlowerCast(n)
    return n ~= nil and n:find("^GA_Hun_GuiTouBlade_") ~= nil
end
-- §388 飞剑还在不在场（只在掉血那一帧问；0.1 秒内复用同一结果）。只认主人是我、状态 2 的 FlyingSword_Shoot
function TOUCH.swordLive(tn)
    if PEER.on or not NET.rai then return false end
    if TOUCH.swordAt and tn - TOUCH.swordAt < 0.1 then return (TOUCH.swordN or 0) > 0 end
    local p1 = getP1 and getP1()
    if not valid(p1) then return false end
    local n = 0
    -- ① 精确类名（LO.bulletsOf 会退回 GetOwner，主人读不到 BulletOwnerAvatar 也认）
    if LO and LO.bulletsOf then
        for _, cls in ipairs({ "BP_Hun_ZIMingJian_FlyingSword_Shoot_C", "BP_ZiMingJian_FlyingSword_Shoot_C" }) do
            local ok, list = pcall(LO.bulletsOf, p1, cls)
            for _, e in ipairs(ok and list or {}) do
                local st = rawProp(e.actor, "BulletStatus")
                if (st == 2 or st == 3) and rawProp(e.actor, "bHidden") ~= true then n = n + 1 end
            end
        end
    end
    -- ② 退回按名字扫 BulletActorBase（类名对不上时）
    if n == 0 and G and G.summonCount then
        local ok, c = pcall(G.summonCount, p1, "FlyingSword_Shoot")
        n = ok and (tonumber(c) or 0) or 0
    end
    TOUCH.swordAt, TOUCH.swordN = tn, n
    return n > 0
end
-- fromHit = true：本机游戏给替身播了新受击动作（真的碰到了，记最近一招）；false / nil：只有掉血（可能是飞剑晚到）
function TOUCH.srcId(tn, fromHit)
    local id = PRED.myAttackId()
    local a = TOUCH.lastAtk
    local fresh = a ~= nil and a.id == id and tn - a.at <= TOUCH.ATK_LIVE
    local s = TOUCH.sum
    -- §350.1 只有"召唤之后我又出了一刀、那一刀放出去不到 ATK_LIVE 秒"才记在那一刀上，其余一律记在召唤上。
    -- 以前看 PRED.myAttackId()：最近 5 个事件里没有攻击招时它退回最新的事件号（架势 / 武器技 Buff 这类非攻击招），
    -- 比召唤新 → 掉血记在架势上，本地 AI 不登记架势、召唤又一直没碰到 → 8 秒后判落空（11-17 内测：绝影放完分身游戏自动再进架势，
    -- 第一次分身有伤害、之后"打着打着没伤害了"，日志里第 2–4 次分身全是"§357 补记成碰到"却没有一条命中）
    if s and tn - s.at < TOUCH.SUM_WIN and not (fresh and a.id > s.id) then
        if TOUCH.sumLogs < 10 and TOUCH.sumLast ~= s.id then
            TOUCH.sumLogs, TOUCH.sumLast = TOUCH.sumLogs + 1, s.id
            out("§350 替身挨的这一下记在我的召唤 #%d %s 上（放出 %.1f 秒；最近的攻击招 #%d）", s.id, s.name, tn - s.at, id)
        end
        return s.id
    end
    local f = TOUCH.flower                               -- §378
    if not fresh and f and tn - f.at < TOUCH.FLOWER_WIN then
        if f.id ~= id and TOUCH.flowerLogs < 30 then
            TOUCH.flowerLogs = TOUCH.flowerLogs + 1
            out("§378 替身挨的这一下（石蒜花引爆等留场伤害）记在我的红妆鬼斩 #%d %s 上（放出 %.1f 秒；最近的事件 #%d 不是新出的攻击招）",
                f.id, f.name, tn - f.at, id)
        end
        return f.id
    end
    -- §388 收尾招的飞剑晚到：最近一招已经换了、新的招还没碰到替身 → 这一下是飞剑，记回发射它的收尾招。
    -- 只认掉血（fromHit=false）；新受击动作（fromHit=true）永远记最近一招，免得把下一刀的受击抢走
    local sw = TOUCH.sword
    if NET.rai and not fromHit and sw and sw.id ~= id and tn - sw.at < TOUCH.SWORD_WIN and not TOUCH.ids[id] then
        if TOUCH.swordLive(tn) then
            if TOUCH.swordLogs < 20 then
                TOUCH.swordLogs = TOUCH.swordLogs + 1
                out("§388 紫冥剑飞剑晚到：这一下记在发射它的第 #%d 招 %s 上（不记在最近的 #%d；放出 %.1f 秒）",
                    sw.id, sw.name, id, tn - sw.at)
            end
            return sw.id
        elseif TOUCH.swordMissFor ~= sw.id and TOUCH.swordMissLogs < 10 then
            TOUCH.swordMissFor, TOUCH.swordMissLogs = sw.id, TOUCH.swordMissLogs + 1
            out("§388 紫冥剑飞剑没数到（收尾招 #%d %s 放出 %.1f 秒；掉血先记最近一招 #%d；FlyingSword_Shoot 可能已停用 / 主人不是自己）",
                sw.id, sw.name, tn - sw.at, id)
        end
    end
    return id
end
function TOUCH.mark(tn, d, fromHit)
    local id = TOUCH.srcId(tn, fromHit)
    if id <= 0 then return end
    if d == nil then                                     -- §381 真碰到（受击 / 破防）：押着的那一下就是这一招的刀
        d = DTICK and DTICK.aiContact(id, tn)
    elseif DTICK and DTICK.aiHold(id, d, tn) then                  -- §381 替身挂着持续伤害、这招还没碰到：先押着，可能只是跳伤
        return
    end
    TOUCH.add(id, tn, d)
end
function TOUCH.add(id, tn, d)
    if not TOUCH.ids[id] then TOUCH.n = TOUCH.n + 1 end
    TOUCH.ids[id] = tn
    if TOUCH.dmg[id] == nil and TOUCH.lingerDmg[id] then           -- §378 / §380.1 接着这招之前的累计记
        if TOUCH.lingerLogs < 30 and TOUCH.lingerAt[id] then
            TOUCH.lingerLogs = TOUCH.lingerLogs + 1
            out("§380.1 我第 #%d 招 %s 隔 %.1f 秒又碰到替身：累计接着 -%.0f 记（不从 0 记，本地 AI 才会补扣）",
                id, tostring((TOUCH.names and TOUCH.names[id]) or (NET.evName and NET.evName[id])), tn - TOUCH.lingerAt[id], TOUCH.lingerDmg[id])
        end
        TOUCH.dmg[id], TOUCH.lingerDmg[id], TOUCH.lingerAt[id] = TOUCH.lingerDmg[id], nil, nil
    end
    if d and d > 0 and TOUCH.counts() then
        local fair = NET.rai and AIF                     -- §217 本地 AI：按挨打方同一套（等级系数 / CAP / 持续伤害钉住）
        local yq
        if NET.rai then                                  -- §371 本地 AI：我的妖锯爆发 / 魔剑剑气打替身，和挨打方同一套认法
            local pup, p1 = puppet(), getP1()
            d, yq = YQX.mine(pup, tn, d)
            d = HQX.mine(p1, pup, tn, d)
            if SEG1121 then d = SEG1121.mine(p1, pup, tn, d, NET.evName[id], id) end
        end
        local add = TOUCH.calc(id, d, tn)
        -- 爆发标签可能下一帧才到：§384 这一下先不进 td=（本地 AI 按累计取最大值，先报全额再扣扣不回来），YQX.minePend 定了再记
        if yq == "pend" then YQX.minePendSet(tn, id, add) else TOUCH.addDmg(id, add) end
    end
end
-- ==== §381 持续伤害的跳伤不算新一招"碰到 / 中招"（内测 11-17"炽刃焰波 / 炽杀命中前对方先僵直"）
-- 炽刃每招都点燃，点燃每 0.3 秒左右跳一下（本机日志里 2–13 点），跳伤不出受击动作。两边以前都把"判定窗口开着 / 刚出的招"期间
-- 掉的血一律算这一招碰到：
--   本地 AI（我打 AI）：替身掉血 → TOUCH.mark 记在最新出的招（PRED.myAttackId）上 → tc= / td= 报给 AI → AI 回报命中 →
--     applyRemoteResult 给替身播受击。焰波 / 炽杀起手慢，刀还没到替身先"僵直"。mp_probe (30)：炽杀 42 次里 30 次第一下"命中"
--     只有 1–13（10:18:15 #492 起手同一秒 -5 → "替身受击…已播"，真正的刀 -146 在第二秒）。
--   挨打方（真人对战 / AI 打我）：netJudge 判定窗口开着时掉 0.5 以上就判这一招中招、回报给对方 → 对方屏幕上的替身先播受击。
--     mp_probe (5) 20:08:51：对方炽杀 远端#733 的事件一到，我身上点燃跳的 -2.8 就判了"中招 -3"。
-- 现在：身上挂着持续伤害（点燃 / 流血 / 中毒 / 混沌，看本机游戏的异常标签）、不在出招（霸体不出受击）、不在格挡、
-- 这一下没出受击 / 破防动作时，先押 WAIT 秒：这段时间里出了受击 / 破防 = 刀到了，照常算这一招；没出 = 跳伤：
--   本地 AI：记在持续伤害的来源招（AIF.src，没有就最近真碰到过的那招）上，跟以前没出新招时的跳伤一样走"追加命中"；
--   挨打方：不占这一招的判定窗口，按没开窗口时的跳伤处理（记进上一招 NET.lastHit 的追加，没有就不回报）
-- 一下掉很多的（本地 AI 替身本机原始掉血超过 AI_MAX、挨打方超过 DEF_MAX）不会是跳伤（炽刃点燃本机原始每跳约 100，挨打方 2–13），不押
DTICK = { WAIT = 0.15, SRC_MAX = 12.0, AI_MAX = 600, DEF_MAX = 200, KINDS = { "ignite", "bleed", "poison", "chaos" }, LOG_MAX = 40, logs = 0,
          ai = 0, def = 0, contact = {}, pend = nil, hold = nil }
function DTICK.say(fmt, ...)
    if DTICK.logs >= DTICK.LOG_MAX then return end
    DTICK.logs = DTICK.logs + 1
    out(fmt, ...)
end
-- 这个角色在本机游戏里挂着哪种持续伤害（nil = 没有）。只在掉血那一帧问
function DTICK.dotOn(actor)
    if not (actor and INF and INF.levels) then return nil end
    local ok, lv = pcall(INF.levels, actor)
    if not (ok and type(lv) == "table") then return nil end
    for _, k in ipairs(DTICK.KINDS) do
        if (lv[k] or 0) > 0 then return k end
    end
    return nil
end
-- 本地 AI，TOUCH.mark 掉血时调：true = 这一下先押着（不算 id 碰到）
function DTICK.aiHold(id, d, tn)
    if not (NET and NET.rai) or (PEER and PEER.on) then return false end
    if DTICK.contact[id] or TOUCH.ids[id] or (TOUCH.lingerDmg and TOUCH.lingerDmg[id]) then return false end   -- 这招已经碰到过（受击 / 掉血记过）：后面的掉血照旧记它
    local p = DTICK.pend
    -- §468 大于 AI_MAX 的一下不会是跳伤：先把押着的跳伤结掉，这一下照常记在这招上
    -- （狮头双重火球：替身已在燃烧、爆炸只出 Launch 不出 _Hit_，以前并进押着的跳伤、记成点燃那招 ×1.08/0.39）
    if p and p.id == id and d <= DTICK.AI_MAX then p.d = p.d + d; return true end
    if p then DTICK.aiFlush(tn) end
    if d > DTICK.AI_MAX then return false end
    local a = TOUCH.lastAtk                              -- 只管我刚出的攻击招（召唤物 §350 / 石蒜花 §378 那几条路不动）
    if not (a and a.id == id) then return false end
    local pup = puppet and puppet()
    if not pup or (puppetAttacking and puppetAttacking(pup)) then return false end        -- 替身在出招（霸体）：刀落上去也不出受击，分不出来，照旧
    local kind = DTICK.dotOn(pup)
    if not kind then return false end
    DTICK.pend = { id = id, d = d, at = tn, kind = kind }
    return true
end
-- 本地 AI，TOUCH.mark 真碰到时调：返回押着的那一下（就是这一招的刀）
function DTICK.aiContact(id, tn)
    DTICK.contact[id] = tn
    for k, t in pairs(DTICK.contact) do
        if tn - t > DTICK.SRC_MAX then DTICK.contact[k] = nil end
    end
    local p = DTICK.pend
    if p and p.id == id then
        DTICK.pend = nil
        return p.d
    end
    return nil
end
-- 每帧（TOUCH.watchHp 开头）：押满 WAIT 秒还没碰到 → 跳伤
function DTICK.aiStep(tn)
    local p = DTICK.pend
    if p and tn - p.at >= DTICK.WAIT then DTICK.aiFlush(tn) end
end
function DTICK.aiFlush(tn)
    local p = DTICK.pend
    DTICK.pend = nil
    if not p then return end
    local s = AIF and AIF.src and AIF.src[p.kind]
    local to, how = nil, nil
    if s and s.id and s.id ~= p.id then to, how = s.id, "持续伤害的来源招"
    elseif s and s.id == p.id then
        -- 11.23 实机（火流星磷火龙卷外圈）：木桩只站在外圈、龙卷本体没碰到，被外圈地火点燃，来源就是这一招自己 →
        -- 以前这里只认"别的招"，跳伤全"找不到来源招，不报"，外圈燃烧等于没生效。这一招点燃了替身就算它碰到了
        to, how = p.id, "这一招自己点燃的持续伤害"
    else
        local at = -1
        for id, t in pairs(DTICK.contact) do
            if id ~= p.id and t > at and tn - t <= DTICK.SRC_MAX then to, at = id, t end
        end
        how = to and "最近真碰到替身的招" or nil
    end
    DTICK.ai = DTICK.ai + 1
    DTICK.say("§381 替身掉血 %.0f 是持续伤害跳的（替身%s中，我第 #%d 招 %.2f 秒内没碰到 / 没出受击）→ %s（第 %d 次）",
        p.d, DOT.NAME[p.kind] or p.kind, p.id, tn - p.at,
        to == p.id and string.format("记在#%d 上（%s）", to, how)
            or to and string.format("记在%s #%d 上，不算 #%d 碰到", how, to, p.id) or "找不到来源招，不报", DTICK.ai)
    if to then TOUCH.add(to, tn, p.d) end
end
-- 挨打方，netJudge 判定窗口开着时掉血调（j = 最近开的窗口，m = 我这一帧的动作）：
-- "hold" = 再等等看出不出受击动作（这一帧不判、ST 基准血量不动）；"tick" = 是跳伤，不判这一招；nil = 照常判
function DTICK.defCheck(p1, m, j, drop, tn)
    if (PEER and PEER.on) or not j or drop > DTICK.DEF_MAX then DTICK.hold = nil; return nil end
    if LO.isHitMontage(m) or BLK.isBreak(m) then DTICK.hold = nil; return nil end      -- 出了受击 / 破防 = 刀到了
    if (BLK.on and tn - BLK.at <= BLK.GRACE) or BLK.guarding(m, NET.prevAbs) then      -- 在格挡：软格挡 / 盖受击照旧
        DTICK.hold = nil; return nil
    end
    for n in pairs(NET.prevAbs or {}) do                  -- 我在出招（霸体可能不出受击）：分不出来，照旧
        if isAttackAbility(n) then DTICK.hold = nil; return nil end
    end
    local h = DTICK.hold
    if not h or h.j ~= j.id then
        local kind = DTICK.dotOn(p1)
        if not kind then DTICK.hold = nil; return nil end
        h = { j = j.id, at = tn, kind = kind }
        DTICK.hold = h
    end
    if tn - h.at < DTICK.WAIT then return "hold" end
    DTICK.hold = nil
    DTICK.def = DTICK.def + 1
    DTICK.say("§381 远端#%d %s 判定窗口开着时掉血 -%.0f 是持续伤害跳的（我%s中，%.2f 秒没出受击动作，动作 %s）→ 不判这一招中招，%s（第 %d 次）",
        j.id, j.name or "?", drop, DOT.NAME[h.kind] or h.kind, tn - h.at, (m and m ~= "") and m or "无",
        NET.lastHit and NET.lastHit.r and string.format("算进上一招 远端#%d 的追加", NET.lastHit.r.atk) or "不回报", DTICK.def)
    return "tick"
end
-- §389 受击动作镜像（hr=）里的同一种跳伤：对方被点燃 / 流血跳一下，游戏也会给他播一个很轻的受击，
-- 他那边就发 hr=；我们照着播，看起来就是"我的刀还没到，对方先僵直"（第六轮"炽刃焰波 / 炽杀命中前对方先僵直"）。
-- §381 只管"掉血被算成中招"（res= / td=），这一条走的是 hr=，以前没管。
-- 判据（四条一起，宁可漏掐也不误掐真刀）：① 动作是 Hit_VeryLight / Hit_Light；② 同一包 hp= 只掉一点点
-- （> 0 且 ≤ HR_MAX，跳伤在日志里是 1–13，真刀 10% 房间也在百以上）；③ 对方自己的 inf= 有持续伤害；
-- ④ 同一包 res= 里没有新的"中招"结果（真刀会带一条；跳伤不会）。④ 是最后一道保险。
DTICK.HR_MAX, DTICK.HR_LOGS, DTICK.hrN = 40, 20, 0
function DTICK.hrSkip(t, tag, tn)
    if not tag then return false end
    if not (tag:find("Hit_VeryLight", 1, true) or tag:find("Hit_Light", 1, true)) then return false end
    local hp = tonumber(t and t.hp)
    local drop = (hp and NET.remoteHp and NET.remoteHp > 0 and hp >= 0) and (NET.remoteHp - hp) or nil
    if not (drop and drop > 0 and drop <= DTICK.HR_MAX) then return false end
    local dot
    for id, _, lv in (t.inf or ""):gmatch("(%a+):(%d+):(%d+)") do
        if tonumber(lv) > 0 then
            for _, k in ipairs(DTICK.KINDS) do if id == k then dot = k; break end end
        end
        if dot then break end
    end
    if not dot then return false end
    for id, _, kind in (t.res or ""):gmatch("(%d+):(%d+):(%a+)") do
        if kind == "hit" and not (NET.resSeen and NET.resSeen[tonumber(id)]) then return false end
    end
    DTICK.hrN = DTICK.hrN + 1
    if DTICK.hrN <= DTICK.HR_LOGS then
        out("§389 对方受击 %s 是%s跳伤带的（这一下只掉 %.0f，没有新的中招结果）→ 先不播（第 %d 次）",
            tag, (DOT.NAME[dot] or dot), drop, DTICK.hrN)
    end
    return true
end
-- §384 这一招的累计 td= 加一笔（YQX.minePend 晚记的那一下也走这里；§380.1 过期后留着的累计接着记）
function TOUCH.addDmg(id, add)
    if TOUCH.dmg[id] == nil and TOUCH.lingerDmg[id] then TOUCH.dmg[id], TOUCH.lingerDmg[id], TOUCH.lingerAt[id] = TOUCH.lingerDmg[id], nil, nil end
    TOUCH.dmg[id] = (TOUCH.dmg[id] or 0) + add
end
-- §356 本机游戏给替身播破防 / 破防挣脱（Break / MoTian_Dodge）= 我的刀碰到了它，只是没播 _Hit_、也不掉血。
-- 以前只掐掉、不记 tc=，本地 AI 一律回报落空（11-16 内测 0.34.0：偃月刀 A 连 12 刀只算 2 刀，同一段"掐掉替身的本机反应"涨了 11 次）。
-- 只认我 BRK_WIN 秒内出过攻击招；同一个动作每帧都会看到，隔 BRK_GAP 秒没看到破防动作 / 换了动作才算新的一次
TOUCH.BRK_WIN, TOUCH.BRK_GAP, TOUCH.brkLogs = 1.5, 0.3, 0
function TOUCH.markBreak(name, tn)
    local fresh = name ~= TOUCH.brkName or tn - (TOUCH.brkSeen or -100) > TOUCH.BRK_GAP
    TOUCH.brkName, TOUCH.brkSeen = name, tn
    if not fresh then return false end
    if not (NET.myAtkAt and tn - NET.myAtkAt <= TOUCH.BRK_WIN) then return false end
    TOUCH.mark(tn, nil, true)          -- §388 破防 / 挣脱是新受击，记最近一招（不抢成飞剑）
    if NET.rdummy and AISYNC and AISYNC.noteBreakId and name:find("Break", 1, true) then AISYNC.noteBreakId(TOUCH.srcId(tn, true), tn) end   -- 木桩普通格挡：这一招打破防了（tbrk=）
    if TOUCH.brkLogs < 30 then
        TOUCH.brkLogs = TOUCH.brkLogs + 1
        out("§356 替身在我这边破防 / 挣脱（%s）→ 算我第 #%d 招碰到了（本地 AI 据此回报）", name, TOUCH.srcId(tn, true))
    end
    return true
end
-- §366 替身这一帧在播的受击是不是"新的一下"：换了动作 / 位置往回跳（同一个受击重播）/ 隔 RX_GAP 秒没看到受击才算。
-- 接着播的帧返回 false；那时我已经换了下一招的，记一行日志（以前这里会把下一招记成碰到）
TOUCH.RX_GAP, TOUCH.rxLogs = 0.25, 0
function TOUCH.hitFresh(an, mt, name, tn)
    local okP, pos = pcall(function() return an:Montage_GetPosition(mt) end)
    pos = (okP and type(pos) == "number") and pos or nil
    local r = TOUCH.rx
    local fresh = not r or r.name ~= name or tn - r.seen > TOUCH.RX_GAP or (pos ~= nil and r.pos ~= nil and pos < r.pos - 0.02)
    if fresh then
        TOUCH.rx = { name = name, pos = pos, seen = tn, atk = PRED.myAttackId() }
        return true
    end
    r.pos, r.seen = pos or r.pos, tn
    local id = PRED.myAttackId()
    if id ~= r.atk and r.loggedFor ~= id and TOUCH.rxLogs < 20 then
        r.loggedFor, TOUCH.rxLogs = id, TOUCH.rxLogs + 1
        out("§366 替身还在播上一下的受击 %s（%.2f 秒），不算我第 #%d 招碰到", name, pos or -1, id)
    end
    return false
end
function TOUCH.calc(id, d, tn, isAi, prevDmg, inFight, capKey)
    if not d or d <= 0 then return 0 end
    local add = d * TOUCH.scale(id)
    local aiFlag = isAi; if aiFlag == nil then aiFlag = NET.rai end
    local fair = aiFlag and AIF
    if fair then add = AIF.level(id, add) end
    local gun = GDMG.mine(id, d, tn)                 -- §212 我的火枪打本地 AI：这一下按每发的数报
    if gun and gun < add then add = gun end
    if not gun then add = ZDB.mine(id, add, tn) or add end   -- §370 紫冥剑布局：我的锤 / 铁伞 / 幻化大锤火焰打本地 AI 按分件倍数
    if not gun then add = TORN.mine(id, add, tn) or add end  -- §383 刺骨混沌：我的火焰龙卷打本地 AI ×1.2
    local sum = SUMD.mine(id, d, tn)                 -- §242 我的召唤物打本地 AI：这一下也按每下 1 点报
    if sum and sum < add then add = sum end
    if fair and (prevDmg ~= nil or inFight ~= nil or capKey ~= nil) then
        AIF.mpCtx = { prev = prevDmg, fight = inFight, key = capKey }
    end
    if fair then add = AIF.cap(id, add, tn); AIF.hitId, AIF.hitAt = id, tn end
    return add
end
-- §116.1 替身本机掉的血什么时候算伤害：对方已经倒下（回报 hp=0）不算；对局里只有交手阶段算（倒计时 / 回合结算 / 结束画面不算）；
-- 对局外的自由陪练照算。2026-11-06 17:13 实测：天煞双钺大招第一段就打死 AI、第 3 回合结束，后面 4 段还在报"追加命中"，
-- 替身本机被一路打到 1 血（AI 那边死了不扣，但大招拖进下一回合开打就会算进下一回合）
function TOUCH.counts()
    if NET.remoteHp and NET.remoteHp <= 0 then return false end
    if MATCH.role and MATCH.state ~= "fight" then return false end
    return true
end
-- 我这一招打到对方该乘的系数 = 对方放我的替身时乘的（NET.atkScale × BAL.moveScale，没开武器平衡按影之武装）
function TOUCH.scale(id)
    local n = NET.evName and NET.evName[id]
    if not n then return NET.atkScale(false) end
    if BAL.active() then return NET.atkScale(false) * (BAL.moveScale((NET.evBal and NET.evBal[id]) or n, NET.evWc and NET.evWc[id])) end   -- §186.3；§371 按我放这招时手上的武器
    return NET.atkScale(LO.isEdgeAttack(n))
end
function TOUCH.wire(tn)
    local out_ = {}
    for id, at in pairs(TOUCH.ids) do
        if tn - at < TOUCH.KEEP then out_[#out_ + 1] = tostring(id)
        else
            -- §378 / §380.1 这招还可能接着碰到（石蒜花晚炸、大招最后一下隔 3 秒）：累计先留着，AIF.flush 等真丢的时候再做
            if TOUCH.dmg[id] then TOUCH.lingerDmg[id], TOUCH.lingerAt[id] = TOUCH.dmg[id], at
            elseif AIF then AIF.flush(id) end            -- §217
            TOUCH.ids[id], TOUCH.dmg[id] = nil, nil
        end
    end
    for id, at in pairs(TOUCH.lingerAt) do               -- §380.1 过了 LINGER 才丢（遍历时置 nil 是允许的）
        if tn - at >= TOUCH.LINGER then
            if AIF then AIF.flush(id, TOUCH.lingerDmg[id]) end
            TOUCH.lingerDmg[id], TOUCH.lingerAt[id] = nil, nil
        end
    end
    table.sort(out_, function(a, b) return tonumber(a) < tonumber(b) end)
    return table.concat(out_, ",")
end
function TOUCH.wireDmg()      -- 在 TOUCH.wire 之后调（过期的已经清掉）
    local out_ = {}
    for id, d in pairs(TOUCH.dmg) do out_[#out_ + 1] = string.format("%d:%.0f", id, d) end
    table.sort(out_, function(a, b) return tonumber(a:match("^%d+")) < tonumber(b:match("^%d+")) end)
    return table.concat(out_, ",")
end
-- 每帧（suppressLocalReact 开头）：替身本机血量比上一帧低 = 碰到（§115 掉多少记多少）。按对方回报校正血量时同步 ST.pupHpSeen，不算碰到
function TOUCH.watchHp(pup, tn)
    local t0 = os.clock()      -- 12-06 每帧·压受击 分项计时（只计时）
    if DTICK then DTICK.aiStep(tn) end                   -- §381 押着的那一下到时间还没碰到 → 算跳伤
    t0 = NET.pt("·压·跳伤押着", t0)
    local h = hpOf(pup)
    if h and ST.pupHpSeen and h < ST.pupHpSeen - 0.5 then TOUCH.mark(tn, ST.pupHpSeen - h) end
    ST.pupHpSeen = h
    t0 = NET.pt("·压·读血记碰到", t0)
    TOUCH.headStep(pup, tn, h)
    t0 = NET.pt("·压·headStep", t0)
    if AIF then AIF.step(pup, tn) end                    -- §217 本地 AI：替身身上的持续伤害钉住来源招
    t0 = NET.pt("·压·持续伤害钉住", t0)
    if NET.rai then YQX.minePend(pup, tn) end            -- §371 爆发标签晚一帧到
    t0 = NET.pt("·压·妖锯爆发", t0)
    if NET.rai then HQX.minePrime(getP1(), pup) end      -- §371 我的魔剑刚挂上记底
    t0 = NET.pt("·压·魔剑记底", t0)
    if NET.rai and SEG1121 then SEG1121.minePrime(getP1(), pup, tn) end
    NET.pt("·压·分段记底", t0)
end
-- §357 驱动那边改替身血量之前先调：上次 watchHp 之后掉的血先记成碰到，再改。
-- watchHp 在每帧循环里，按对方回报校正（recvOne）/ §301 写满（NET.drive）在驱动里（约 30 次 / 秒）；驱动先跑的那一帧，
-- 刀落下掉的血被直接写回去、ST.pupHpSeen 也跟着改了，watchHp 永远看不到 → 没播 _Hit_ 的那刀（霸体 / 同名受击还在播）报落空
function TOUCH.harvest(pup, tn, c)
    if PEER.on then return end
    c = c or hpOf(pup)
    if c and ST.pupHpSeen and c < ST.pupHpSeen - 0.5 then
        TOUCH.mark(tn, ST.pupHpSeen - c)
        TOUCH.harvested = (TOUCH.harvested or 0) + 1
        if TOUCH.harvested <= 20 or TOUCH.harvested % 50 == 0 then
            out("§357 替身掉血 %.0f 在驱动改血量前补记成碰到（第 %d 次）", ST.pupHpSeen - c, TOUCH.harvested)
        end
    end
    if c then ST.pupHpSeen = c end
end
-- §357 木桩 / 交手外的本地 AI：替身杀气每帧补（以前驱动每 10 拍 ≈ 0.33 秒补一次；偃月刀一刀扣 885 / 897，
-- 两刀之间没补上就在本机破防 → 挣脱带无敌帧，后面几刀穿过去报落空）。真人对战 / §353 交手中按游戏自己的都不管
TOUCH.SH_KEEP = 0.6
function TOUCH.keepShachi(pup)
    if not (NET.rai and ST.pupShMax) or PEER.on then return end
    if AISYNC and AISYNC.ownShachi() then return end
    local cur = attrOf(pup, "Shachi")
    if cur and cur < ST.pupShMax * TOUCH.SH_KEEP then setAttr(pup, "Shachi", ST.pupShMax) end
end
-- §357 落空诊断：本地 AI 对手时，每拍记下我最近这招期间和替身的最近距离；AI 报落空时写进日志（找剩下的落空是不是够不着）
-- §385 内测反馈 11-17"重攻击很多都丢判定，是完全碰不到碰撞体那种，不是打到没伤害"：玩家日志 (24)–(30) 落空行只有招式号和距离，
--   对不回是哪一招、最近那一刻替身在干什么。现在：① 落空行带招名；② 够得着的距离（SNAP_REACH 米）内每近 SNAP_STEP 米拍一次
--   "最近那一刻"：替身动作、替身无敌 / 不可选中标签、替身碰撞开没开、我这招还挂没挂着、这招期间替身瞬移校正几次；
--   ③ 真人 1v1 也量（对方游戏判的落空，这里记我这边看到的距离，和对方那边 §385 HMISS 行对照）。只读，不改判定
TOUCH.dmin, TOUCH.DIST_WIN, TOUCH.SNAP_REACH, TOUCH.SNAP_STEP = {}, 3.0, 4.0, 0.25
TOUCH.INV_TAGS = { "CharacterState.Stand.Invulnerable", "CharacterState.Unselectable", "CharacterState.Dead" }
function TOUCH.distStep(p1, pup, tn)
    if PEER.on then return end
    local id, at = NET.myAtkId, NET.myAtkAt
    if not (id and at and tn - at < TOUCH.DIST_WIN) then return end
    local okA, a = pcall(function() return pup:K2_GetActorLocation() end)
    local okB, b = true, HERE and HERE.loc(p1)      -- §520 1b 同一帧只读一次
    if not b then okB, b = pcall(function() return p1:K2_GetActorLocation() end) end
    if not (okA and okB and a and b) then return end
    local d = math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) / 100
    local e = TOUCH.dmin[id]
    if not e then
        e = { d = d, at = tn, d0 = d, t0 = at, sn0 = ST.snaps or 0 }
        TOUCH.dmin[id] = e
        for k, v in pairs(TOUCH.dmin) do if tn - v.at > 30 then TOUCH.dmin[k] = nil end end
    elseif d < e.d then e.d = d end
    e.at = tn
    if d <= TOUCH.SNAP_REACH and (not e.snapD or d < e.snapD - TOUCH.SNAP_STEP) then      -- §385 最近那一刻
        e.snapD = d
        e.snap = TOUCH.snapshot(pup, id, tn - at, p1, a, b)
    end
end
-- §385 一次快照（只在变近时拍，一招最多十几次）：返回一段说明文字
-- §388 多记我朝哪：A_Dash 穿过木桩后下一招打空，日志里只有距离、看不出是不是目标在身后
function TOUCH.snapshot(pup, id, dt, p1, a, b)
    local m = montageOf(pup)
    local inv = G and G.tagsMatching and G.tagsMatching(pup, TOUCH.INV_TAGS) or nil
    local okC, col = pcall(function() return pup:GetActorEnableCollision() end)
    local n = (TOUCH.names and TOUCH.names[id]) or (NET.evName and NET.evName[id])
    local live = n and NET.prevAbs and (NET.prevAbs[n] and "还挂着" or "已收") or "?"
    local ang = ""
    if p1 and a and b then
        local okY, yaw = pcall(function() return yawOf and yawOf(p1) end)
        if okY and type(yaw) == "number" then
            local off = math.abs((math.deg(math.atan(b.Y - a.Y, b.X - a.X)) - yaw + 180.0) % 360.0 - 180.0)
            ang = string.format("、我朝向偏 %.0f°", off)
        end
    end
    return string.format("出招后 %.1f 秒%s，替身动作 %s%s%s，我这招%s", dt, ang, (m and m ~= "") and tostring(m) or "无",
        (inv and #inv > 0) and ("，替身标签 " .. table.concat(inv, "/")) or "",
        (okC and col == false) and "，替身碰撞关" or "", live)
end
function TOUCH.missNote(id)
    local e = TOUCH.dmin[id]
    if not e then return "" end
    local pup = puppet()
    local m = pup and montageOf(pup) or nil
    local n = (TOUCH.names and TOUCH.names[id]) or (NET.evName and NET.evName[id])
    local sn = (ST.snaps or 0) - (e.sn0 or ST.snaps or 0)
    return string.format("（诊断：%s出招时离替身 %.1f 米，这招期间最近 %.1f 米%s%s，替身动作 %s）", n and (n .. "，") or "", e.d0, e.d,
        e.snap and ("（最近时 " .. e.snap .. "）") or "", sn > 0 and string.format("，期间替身瞬移校正 %d 次", sn) or "",
        (m and m ~= "") and tostring(m) or "无")
end

-- §385 挨打方：对方的攻击招在我这边（替身身上）放出来后，到他下一招 / WIN 秒都没碰到我 → 记一行。
-- 真人对战是挨打方本机判定（旧版 1v1 的判定窗口、对决 / 多人房游戏自己扣血），攻击方看到"刀穿过去"时，
-- 要对照这边：替身那时离我多远、朝不朝我、在播什么，我在干什么（闪避无敌 / 破防挣脱）。
-- 开窗口 = AIR.fire 放成功的攻击招（事件）；之后每帧（只在有窗口开着时、GAP 秒一次）量距离、看我掉没掉血 / 播没播受击。
-- 碰到 = 我掉血，或者我的动作换成受击 / 格挡 / 破防类（ME_HIT）。只读，不改判定。本地 AI 的招（NET.rai）不记
HMISS = { open = 0, list = {}, WIN = 3.0, REACH = 4.0, STEP = 0.25, GAP = 0.03, LOG_DIST = 6.0,
          n = 0, miss = 0, near = 0, logs = 0, LOG_MAX = 80,
          ME_HIT = { "_Hit_", "Deflect", "MoTian_", "Break", "Knock", "Launch", "Dead" } }
function HMISS.onFire(pup, e, tn, tag)
    local key = tag or "1v1"
    local old = HMISS.list[key]
    if old then HMISS.close(key, old, tn, "他出了下一招") end
    if HMISS.open <= 0 then HMISS.hp, HMISS.m = nil, nil end      -- 没窗口时不跟血量：第一拍重新记底
    HMISS.list[key] = { id = e.id, name = e.name, pup = pup, at = tn, tag = tag }
    HMISS.open, HMISS.n = HMISS.open + 1, HMISS.n + 1
end
function HMISS.meHit(m)
    if LO.notHit(m) then return false end         -- §428 我自己虎炮出手不算被碰到
    for _, k in ipairs(HMISS.ME_HIT) do if m:find(k, 1, true) then return true end end
    return false
end
function HMISS.step()
    if HMISS.open <= 0 then return end
    local tn = now()
    if HMISS.lastStep and tn - HMISS.lastStep < HMISS.GAP then return end
    HMISS.lastStep = tn
    local p1 = getP1()
    if not valid(p1) then return end
    local okB, b = true, HERE and HERE.loc(p1)      -- §520 1b 同一帧只读一次
    if not b then okB, b = pcall(function() return p1:K2_GetActorLocation() end) end
    if not (okB and b) then return end
    local hp, mm = hpOf(p1), montageOf(p1) or ""
    local hitNow = HMISS.meHit(mm)
    local best, bestD = nil, math.huge
    for key, w in pairs(HMISS.list) do
        local okA, a = false, nil
        if valid(w.pup) then okA, a = pcall(function() return w.pup:K2_GetActorLocation() end) end
        if not (okA and a) then
            HMISS.list[key], HMISS.open = nil, HMISS.open - 1          -- 替身没了（收起 / 换人）：不算
        else
            local d = math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) / 100
            if not w.d0 then w.d0, w.dmin = d, d end
            if d < w.dmin then w.dmin = d end
            if d <= HMISS.REACH and (not w.snapD or d < w.snapD - HMISS.STEP) then
                w.snapD = d
                w.snap = HMISS.snapshot(p1, w.pup, a, b, tn - w.at, mm)
            end
            if d < bestD then best, bestD = w, d end
        end
    end
    -- 掉血 / 换成新的受击类动作 → 算离我最近的那个替身的招碰到了我（对决只有一个对手）
    local seen = HMISS.hp ~= nil
    if best and seen and ((hp and hp < HMISS.hp - 0.5) or (hitNow and mm ~= HMISS.m)) then best.touched = true end
    HMISS.hp, HMISS.m = hp or HMISS.hp, mm
    for key, w in pairs(HMISS.list) do
        if tn - w.at > HMISS.WIN then HMISS.close(key, w, tn, "超时") end
    end
end
-- 一次快照：替身动作、替身朝向偏离"朝我"多少度、我的动作 / 无敌标签
function HMISS.snapshot(p1, pup, a, b, dt, mm)
    local pm = montageOf(pup)
    local yaw = yawOf and yawOf(pup)
    local off = yaw and math.abs((math.deg(math.atan(b.Y - a.Y, b.X - a.X)) - yaw + 180.0) % 360.0 - 180.0) or nil
    local inv = G and G.tagsMatching and G.tagsMatching(p1, TOUCH.INV_TAGS) or nil
    return string.format("放出后 %.1f 秒：替身动作 %s%s；我动作 %s%s", dt, (pm and pm ~= "") and tostring(pm) or "无",
        off and string.format("、朝向偏 %.0f°", off) or "", mm ~= "" and mm or "无",
        (inv and #inv > 0) and ("、我身上 " .. table.concat(inv, "/")) or "")
end
function HMISS.close(key, w, tn, why)
    HMISS.list[key], HMISS.open = nil, HMISS.open - 1
    if w.touched or not w.d0 then return end
    HMISS.miss = HMISS.miss + 1
    if w.dmin <= 2.5 then HMISS.near = HMISS.near + 1 end
    if w.dmin > HMISS.LOG_DIST then return end                    -- 远处空挥（射击 / 离得远）只计数
    HMISS.logs = HMISS.logs + 1
    if HMISS.logs > HMISS.LOG_MAX and HMISS.logs % 20 ~= 0 then return end
    out("§385 对方%s远端#%d %s 在我这边没碰到我（%s，放出 %.1f 秒）：放出时离我 %.1f 米，最近 %.1f 米%s（累计：放出 %d 招，没碰到 %d，其中最近 2.5 米内 %d）",
        w.tag and (w.tag .. " ") or "", w.id, w.name, why, tn - w.at, w.d0, w.dmin,
        w.snap and ("；最近时 " .. w.snap) or "", HMISS.n, HMISS.miss, HMISS.near)
end
-- §207 本地 AI：L1+圈（瞬杀 / 裂斩 / 影杀）打 AI 只剩约一半（用户 11-10"跟 ai 打，L1+圈 几乎没伤害了"）。
-- 原因：td= 按"替身本机掉的血 × 系数"算，替身本机血量 = AI 回报的血量；L1+圈 原版一刀 7000–8000（系数 0.14 / 0.15 就是按这个定的），
-- 远大于替身剩的血，本机掉血被替身血量截住（锁血停在 0.01）→ 回报 = 替身剩血 × 系数。mp_probe.log 11-10：09:04:39 #313 替身 3858 → -270
-- = 3857 × 0.07（伤害 50% × 瞬杀 0.14）；09:01:54 #194 替身 3588 → -251；09:04:49 #322 替身 2834 → -198。真人联机不走这条（对方游戏里替身先乘系数再打）。
-- 修法：对手是本地 AI / 假对手（ai=1）、我刚放了 L1+圈 的 BIG_SEC 秒内，替身本机血量和上限临时多加 HEAD（掉血不再被截住），
-- 按对方回报校正血量时也带上这份（TOUCH.localHp），窗口过了 / 不在交手 / AI 倒下就撤回。真人对手（ai≠1）一律不加
TOUCH.HEAD, TOUCH.BIG_SEC, TOUCH.headNow = 20000, 4.0, 0
TOUCH.BIG = { ShunSha = true, LieZhan = true, YingSha = true }
function TOUCH.isBig(n)
    local k = n and n:match("^GA_GlobalActionAbilit%a*_(%a+)_")
    return k ~= nil and TOUCH.BIG[k] == true
end
function TOUCH.noteFire(n, tn)      -- ULT.emit 发出招事件时调
    if NET.evId then                                 -- §388 名字多留 60 秒：落空回来时 NET.evName 常常已经清掉
        TOUCH.names[NET.evId], TOUCH.nameAt[NET.evId] = n, tn
        for k, t in pairs(TOUCH.nameAt) do
            if tn - t > TOUCH.NAME_WIN then TOUCH.names[k], TOUCH.nameAt[k] = nil, nil end
        end
    end
    if n and TOUCH.SWORD[n] then TOUCH.sword = { id = NET.evId, at = tn, name = n } end     -- §388 紫冥剑收尾招的飞剑
    if TOUCH.isBig(n) then TOUCH.bigAt = tn end
    if SUMMON and SUMMON.armName and SUMMON.armName(n) then TOUCH.sum = { id = NET.evId, at = tn, name = n }      -- §350
    elseif isAttackAbility(n) then
        TOUCH.lastAtk = { id = NET.evId, at = tn }
        if TOUCH.isFlowerCast(n) then                    -- §378（上一招留着的累计不用清：§380.1 起按 LINGER 过期）
            TOUCH.flower = { id = NET.evId, at = tn, name = n }
        end
    end
    if AIF and isAttackAbility(n) then AIF.noteFire(n, NET.evId, tn) end      -- §217
end
-- 现在替身本机该多加多少血（0 = 不加）
function TOUCH.head(tn)
    if PEER.on then return 0 end
    -- §342 木桩：一直留余量（不只 L1+圈 之后 4 秒）。大招 / 绝影大招等一下比替身血量上限（约 3085）还大的，本机掉血也不被截住，
    -- td= 报的是完整伤害（用户 11-16"剩 10 血、100 伤害的招按 100 算"）
    if not (NET.rai and NET.driving and (NET.rdummy or (TOUCH.bigAt and tn - TOUCH.bigAt < TOUCH.BIG_SEC))) then return 0 end
    if not (NET.remoteHp and NET.remoteHp > 0 and NET.remoteHpm and NET.remoteHpm > 0) then return 0 end
    if not TOUCH.counts() then return 0 end
    return TOUCH.HEAD
end
function TOUCH.localHp(v) return v + (PEER.on and 0 or (TOUCH.headNow or 0)) end      -- 对方回报的血量 → 替身本机该写的（上限用这个）
-- §301 本地 AI"血越少越难打"（内测反馈 11-14）：§207 只管 L1+圈，普通招一样被截——替身本机血量 = AI 剩血，一刀原版比剩血大时
-- 本机只掉"剩血那么多"，回报 = 剩血 × 系数；系数 < 1 时每刀只砍掉剩血的固定一截，越打越少、打不到 0（最后靠退回 400 才死）。
-- mp_probe.log 11-13 01:24:45–47（伤害 50%、武器平衡关，系数 0.5）：402 → 200 → 100 → 50，01:25:19–22：210 → 104 → 52 → 26 → 14。
-- 修法：本地 AI / 假对手（ai=1）交手中，替身本机当前血量一直写满（= AI 血量上限 + §207 临时那份），每刀量到的就是原版掉血；
-- 上限不动（按最大血量算的效果不变大）。AI 真实血量照旧只看回报（NET.remoteHp，对手血条也是它）。不在交手 / AI 倒下 / 真人对手照旧
function TOUCH.fullOn()
    if PEER.on then return false end
    if not (NET.rai and NET.driving) then return false end
    if not (NET.remoteHp and NET.remoteHp > 0 and NET.remoteHpm and NET.remoteHpm > 0) then return false end
    return TOUCH.counts()
end
function TOUCH.localCur(rhp)        -- 对方回报的血量 → 替身本机"当前血量"该写的
    if TOUCH.fullOn() then return TOUCH.localHp(NET.remoteHpm) end
    return TOUCH.localHp(rhp)
end
-- watchHp 量完这一帧之后调：要加 / 撤的时候改替身血量和上限，并同步 ST.pupHpSeen（改血不算碰到）
function TOUCH.headStep(pup, tn, h)
    if not h then return end
    local want = TOUCH.head(tn)
    if want == 0 and TOUCH.headNow == 0 then return end                        -- 平时（真人对手 / 没放 L1+圈）到这里就走，不多读
    local key = pathOf(pup)
    if TOUCH.headFor ~= key then TOUCH.headFor, TOUCH.headNow = key, 0 end      -- 换了替身：新替身没加过
    if want == TOUCH.headNow then return end
    local hm, hp = NET.remoteHpm or attrOf(pup, "Health_Max") or h, NET.remoteHp or h
    if want > 0 then
        setAttr(pup, "Health_Max", hm + want)
        setAttr(pup, "Health", h + want)
    else
        if TOUCH.fullOn() then hp = hm end            -- §301 本地 AI 交手中替身本机保持满血
        setAttr(pup, "Health", hp > 0 and hp or 1)
        setAttr(pup, "Health_Max", hm)
        setAttr(pup, "Health", hp > 0 and hp or 1)    -- 先降上限会被钳到上限，再写一次
    end
    TOUCH.headNow = want
    ST.pupHpSeen = hpOf(pup)
    TOUCH.headLogs = (TOUCH.headLogs or 0) + 1
    if TOUCH.headLogs <= 20 then
        out("§207 本地 AI：替身本机血量%s（现在 %s）", want > 0 and string.format(NET.rdummy and "+%d 余量（§342 木桩，一下伤害再大也不被血量截住）" or "临时 +%d，L1+圈 掉血不被剩血截住", want) or "撤回临时加的那份",
            ST.pupHpSeen and string.format("%.0f", ST.pupHpSeen) or "?")
    end
end

function PRED.log(fmt, ...)
    PRED.logs = PRED.logs + 1
    if PRED.logs <= PRED.LOGS or PRED.logs % 25 == 0 then out(fmt, ...) end
end

-- suppressLocalReact 看到本机游戏给替身播受击（= 我的刀在本机碰到替身）时调。
-- 返回 true = 已处理（播了预测的格挡，或留着本机受击，或猜落空掐掉），调用方不再掐；false = 照旧掐掉
function PRED.onContact(pup, an, mt, name, tn)
    if not PRED.on then return false end
    local rn, wid = PRED.rnet()     -- §527 对方那份状态（新版房间每帧那次 NET 没换）
    local st = PRED.st
    st.contact = st.contact + 1
    -- 11-24 对方举着拙壁盾：对方那边是盾挡住，不预测受击；返回 false = 调用方照旧掐掉本机受击（SHIELD.onContact 已让替身重摆举盾）
    if SHIELD and SHIELD.onContact and SHIELD.onContact(pup, tn) then
        st.shield = (st.shield or 0) + 1
        return false
    end
    -- 12-06 木桩破防后挨刀：照原版受击（和玩家破防后一样吃受击），不掐、不预播格挡
    if rn == NET and PRED.dummyBroken(tn) then
        ST.pupOwnName, ST.pupOwnFrames = name, PRED.KEEP_FRAMES
        st.preHit = st.preHit + 1
        PRED.log("预测：木桩在破防（%s）→ 留着本机受击 %s", tostring(TOUCH.brkName), name)
        return true
    end
    local busy = PRED.busy(pup, tn, rn)
    if busy then st.busy = st.busy + 1; return false end
    local g = PRED.guarding(tn, rn)
    local p = PRED.prob(g)
    local atk = PRED.myAttackId()
    local skill = (NET and NET.evName and NET.evName[atk]) or (NET and NET.lastMyAtk)
    local isAi = (rn.rai == true)

    -- §236 检查远端是否已先行回报本招结果（先到则直接按实际结果处理，回测准确率 100%）
    local rk = rn.resKind and rn.resKind[atk]
    local rkAt = rn.resAtkTime and rn.resAtkTime[atk]
    local hasPrior = (rk ~= nil and rkAt ~= nil and tn - rkAt < PRED.WAIT)

    local kind, reason
    if hasPrior then
        if rk == "miss" then
            kind, reason = "miss", string.format("对方先前已回报落空(Δ=%.2fs)", tn - rkAt)
        elseif rk == "parry" or rk == "block" then
            kind, reason = "deflect", string.format("对方先前已回报%s(Δ=%.2fs)", RES_NAME[rk] or rk, tn - rkAt)
        else
            kind, reason = "hit", string.format("对方先前已回报命中(Δ=%.2fs)", tn - rkAt)
        end
    elseif p >= PRED.DEF_TH then
        kind, reason = "deflect", string.format("对方%s格挡、历史防住 %.0f%%", g and "在" or "没在", p * 100)
    else
        -- 在线学习器：按我出的招（技能名）分桶的落空率（样本够且落空率高于阈值才猜落空）
        local obs, mRate = PRED.getSkillStats(skill, isAi)
        local reqObs = isAi and (PRED.SKILL_AI_MIN_S or 3) or (PRED.SKILL_MIN_S or 3)
        local reqTh = isAi and (PRED.SKILL_AI_MISS_TH or 0.85) or (PRED.SKILL_MISS_TH or 0.5)
        if obs >= reqObs and mRate >= reqTh then
            kind, reason = "miss", string.format("招式 %s 历史落空率高(%.0f%%, N=%d)", skill or "未知", mRate * 100, obs)
        elseif p <= PRED.HIT_TH and PRED.LOCAL_HIT then
            kind, reason = "hit", string.format("对方%s格挡、历史防住 %.0f%%", g and "在" or "没在", p * 100)
        else
            kind, reason = "wait", string.format("拿不准(%.0f%%)", p * 100)
        end
    end

    local featStr = string.format("先到=%s, 招式=%s, 对方格挡=%s(%.0f%%), 动作=%s, 远端闪避=%s",
        hasPrior and (RES_NAME[rk] or rk) or "无", skill or "未知",
        g and "1" or "0", p * 100, name,
        (rn.rDodgeAt and tn - rn.rDodgeAt < 1.0) and string.format("%.2fs前", tn - rn.rDodgeAt) or "无")
    PRED.log("预测特征：我第 #%d 招 | 猜=%s | %s", atk, kind == "deflect" and "格挡" or (kind == "hit" and "命中" or (kind == "miss" and "落空" or "等待")), featStr)

    local pRec = { kind = kind, at = tn, g = g, p = p, atk = atk, m = name, feat = featStr, skill = skill, prior = hasPrior, isAi = isAi }
    PRED.pend = pRec
    PRED.pends = PRED.pends or {}
    PRED.pends[atk] = pRec

    if hasPrior then
        st.prior = (st.prior or 0) + 1
        if rk == "miss" then
            pcall(function() an:Montage_Stop(0.0, mt) end)
            pRec.m = nil
            st.preMiss = (st.preMiss or 0) + 1
            PRED.log("预测：我第 #%d 招碰到替身，%s → 掐掉本机受击 %s", atk, reason, name)
            return true
        elseif rk == "parry" or rk == "block" then
            pcall(function() an:Montage_Stop(0.0, mt) end)
            local ok, a = PRED.playDef(pup, rk, rn, wid)        -- §456 本地 AI 按武器挑格挡动作
            pRec.m = ok and a or nil
            st.preDef = st.preDef + 1
            PRED.log("预测：我第 #%d 招碰到替身，%s → 播格挡 %s（%s）", atk, reason, a, ok and "已播" or "失败")
            return true
        else
            ST.pupOwnName, ST.pupOwnFrames = name, PRED.KEEP_FRAMES
            st.preHit = st.preHit + 1
            PRED.log("预测：我第 #%d 招碰到替身，%s → 留着本机受击 %s", atk, reason, name)
            return true
        end
    end

    if kind == "deflect" then
        pcall(function() an:Montage_Stop(0.0, mt) end)
        local ok, a = PRED.playDef(pup, (rn.rdummy and rn.rtrainGuard == "perfect") and "parry" or "block", rn, wid)     -- §456
        pRec.m = ok and a or nil
        st.preDef = st.preDef + 1
        PRED.log("预测：我第 #%d 招碰到替身，%s → 先播格挡 %s（%s）", atk, reason, a, ok and "已播" or "失败")
        return true
    elseif kind == "hit" then
        ST.pupOwnName, ST.pupOwnFrames = name, PRED.KEEP_FRAMES     -- 本机游戏的受击留着（suppressLocalReact 认模组自己播的）
        st.preHit = st.preHit + 1
        PRED.log("预测：我第 #%d 招碰到替身，%s → 留着本机受击 %s", atk, reason, name)
        return true
    elseif kind == "miss" then
        pcall(function() an:Montage_Stop(0.0, mt) end)
        pRec.m = nil
        st.preMiss = (st.preMiss or 0) + 1
        PRED.log("预测：我第 #%d 招碰到替身，%s → 猜落空，掐掉本机受击 %s", atk, reason, name)
        return true
    end
    st.wait = st.wait + 1
    return false
end

-- 纠正时追帧：从"碰到之后过了多久"那一秒播起（≥ SEEK_MIN 才跳，最多 SEEK_MAX）。返回日志用的说明
function PRED.seek(pup, s)
    if not (s and s >= PRED.SEEK_MIN) then return "" end
    local ok = LAT.setPos(pup, math.min(s, PRED.SEEK_MAX))
    return ok and string.format("，追帧 %.2f 秒", math.min(s, PRED.SEEK_MAX)) or "，追帧失败"
end

-- applyRemoteResult 开头调：对账 + 学习。返回 { skip = 预测对了不用重播, seek = 纠正时追帧秒数, m = 正在播的预测动作, note = 落空时的说明 }
function PRED.onResult(r, kind, tn)
    local res = {}
    local isDef = kind == "parry" or kind == "block"

    -- 清理超时的待决预测
    if PRED.pends then
        for k, v in pairs(PRED.pends) do
            if tn - v.at > PRED.WAIT then
                PRED.pends[k] = nil
                if PRED.pend == v then PRED.pend = nil end
                if not v.prior then PRED.st.nores = PRED.st.nores + 1 end
            end
        end
    elseif PRED.pend and tn - PRED.pend.at > PRED.WAIT then
        if not PRED.pend.prior then PRED.st.nores = PRED.st.nores + 1 end
        PRED.pend = nil
    end

    local p = (PRED.pends and PRED.pends[r.atk]) or (PRED.pend and PRED.pend.atk == r.atk and PRED.pend) or nil
    if p and r.atk ~= p.atk then
        -- 不是碰到的那一招：更早的招只学不动画面；更新的招（本机没碰到）当没有预测
        if r.atk < p.atk then
            if kind ~= "miss" then PRED.learn(PRED.guarding(tn), isDef) end
            if not p.prior then
                PRED.learnSkill(p.skill or (NET and NET.evName and NET.evName[r.atk]), kind == "miss", p.isAi)
            end
            return res
        end
        p = nil
    end
    if kind ~= "miss" then PRED.learn(p and p.g or PRED.guarding(tn), isDef) end
    if not p then return res end

    if PRED.pends then PRED.pends[r.atk] = nil end
    if PRED.pend == p then PRED.pend = nil end

    if p.prior then
        -- 结果已在接触前处理过，无需重复对账、重复计猜对、重复学习或追帧
        return res
    end

    -- 只有真正预测过（非先到结果）的接触，才在线学习招式落空率
    PRED.learnSkill(p.skill or (NET and NET.evName and NET.evName[r.atk]), kind == "miss", p.isAi)

    local pup = puppet()
    local still = p.m ~= nil and valid(pup) and montageOf(pup) == p.m     -- 预播的动作还在播（没被出招 / 受击换掉）
    local want = isDef and "deflect" or (kind == "hit" and "hit" or "miss")
    local st = PRED.st
    if p.kind == want then
        -- 猜对了：已经播过（哪怕已经播完）就不再重播，晚到的重播只会多一次动作
        st.right = st.right + 1
        res.skip, res.m = p.m ~= nil, p.m
        return res
    end
    if p.kind ~= "wait" then st.wrong = st.wrong + 1 end
    if want == "miss" then
        -- 预播了格挡 / 留着受击，结果是落空：收掉（淡出，不是硬切）
        if still and p.kind ~= "wait" then
            G.retract(pup)
            st.undo = st.undo + 1
            res.note = "（替身预播的 " .. p.m .. " 收掉）"
        end
        return res
    end
    -- 猜错（或没猜/猜落空但实际命中/防御）：停掉预播的，实际动作从碰到之后过了多久那一秒播起
    if still and p.kind ~= "wait" then cutMontage(pup) end
    if p.kind ~= "wait" then st.fix = st.fix + 1 end
    res.seek = tn - p.at
    if p.kind ~= "wait" then
        local guessedName = p.kind == "deflect" and "格挡" or (p.kind == "hit" and "中招" or "落空")
        PRED.log("预测错了：我第 #%d 招 猜%s、实际%s（防住概率 %.0f%%）→ %s", r.atk,
            guessedName, RES_NAME[kind] or kind, (p.p or 0) * 100,
            p.kind == "miss" and "改播实际动作" or ("停掉 " .. tostring(still and p.m or "（已经换掉了）") .. "，改播实际动作"))
    end
    return res
end

-- ============================================================ §527 新版房间（多人房 / 对决）也预测（用户 12-09："预测功能要加回来，这是核心功能之一"）
-- §223 起多人替身一律不预测（观战时替身挨的是另一个替身的刀，不是我的）。现在：多人替身被本机游戏播了受击、
--   而我 PEER_ATK_WIN 秒内出过攻击招 = 我的刀碰到它 → 照 §104 预测（猜格挡先播格挡、猜中招留着本机受击、拿不准掐掉等）。
--   观众自己不出招，不会触发。新版房间没有判定结果（res=），对账改用对方状态包里的：
--   dfr=（§526 对方真格挡了）= 防住；hr=（对方真受击）= 中招。最早一条没对账的预测就是这次的（同 §104：猜对不重播、猜错停掉改播实际动作并追帧）。
--   没有落空回报：WAIT 秒内两样都没来就过期（不学、不动画面，和 §104 没结果一样）。
--   注意多人替身"每帧那次"（PEER.frame，light）只换了 NETK_FRAME：对方的字段（rgd / rbrkAt / lastHrAt …）要从 PEER.cur.m.NET 读；
--   收包那次（full）NET 就是对方那份。PRED 本身每个替身一份（PEER.GLOB）。
PRED.PEER, PRED.PEER_ATK_WIN = true, 1.0
-- 返回 对方那份状态表, 替身武器（DEFANIM 挑动作用）
function PRED.rnet()
    if PEER.on and PEER.cur and PEER.cur.m and PEER.cur.m.NET then
        local rn = PEER.cur.m.NET
        return rn, (PEER.cur.st and PEER.cur.st.pupWeapon) or rn.rwId
    end
    return NET, nil
end
-- suppressLocalReact（多人替身）：这次本机受击算不算我的刀碰到的
function PRED.peerContactOk(tn)
    return PRED.on and PRED.PEER and NET.myAtkAt ~= nil and tn - NET.myAtkAt <= PRED.PEER_ATK_WIN
end
-- 收包时（full run）：对方真格挡了（kind = "deflect"，DFR.onPkt）/ 真受击了（"hit"，hr= 那段）。返回 { skip, seek, m }
function PRED.peerTruth(kind, tn)
    local res = {}
    local isDef = kind == "deflect"
    local p
    for k, v in pairs(PRED.pends or {}) do
        if tn - v.at > PRED.WAIT then
            PRED.pends[k] = nil
            if PRED.pend == v then PRED.pend = nil end
            if not v.prior then PRED.st.nores = PRED.st.nores + 1 end
        elseif not p or v.at < p.at then p = v end
    end
    if not p then PRED.learn(PRED.guarding(tn), isDef); return res end
    PRED.pends[p.atk] = nil
    if PRED.pend == p then PRED.pend = nil end
    PRED.learn(p.g, isDef)
    if p.prior then return res end
    local pup = puppet()
    local still = p.m ~= nil and valid(pup) and montageOf(pup) == p.m
    local st = PRED.st
    if p.kind == kind then
        st.right = st.right + 1
        res.skip, res.m = p.m ~= nil, p.m
        PRED.log("§527 预测对了：我第 #%d 招 猜%s（%.2f 秒后对方确认）", p.atk, isDef and "格挡" or "中招", tn - p.at)
        return res
    end
    if p.kind == "wait" or p.kind == "miss" then res.seek = tn - p.at; return res end
    st.wrong, st.fix = st.wrong + 1, st.fix + 1
    if still then cutMontage(pup) end
    res.seek = tn - p.at
    PRED.log("§527 预测错了：我第 #%d 招 猜%s、实际%s（防住概率 %.0f%%）→ 停掉 %s，改播实际动作", p.atk,
        p.kind == "deflect" and "格挡" or "中招", isDef and "格挡" or "中招", (p.p or 0) * 100, tostring(still and p.m or "（已经换掉了）"))
    return res
end

-- §535 新版房间对方回报"落空"（mres= 的 ms，12-13 IGNIZ"自己这显示命中了，对方没踉跄也没伤害"）：
--   以前没有落空回报，我的刀碰到本机替身就留着的受击动作（猜中招）永远不收。现在和旧版 1v1 收到 res= 落空一样：
--   预播的动作还在播就淡出收掉（G.retract），记猜错、按招式学落空率（以后同一招落空多就不再先播受击）。
--   对方判落空要等判定窗口（JUDGE_WIN）关上，回报到这里一般是碰到后 1–2 秒：轻受击多半已经播完，重受击 / 击飞能收掉。
PRED.PEER_MISS_MAX = 3.5
function PRED.peerMiss(atk, tn)
    if not (PRED.on and PRED.PEER and atk) then return end
    local p = PRED.pends and PRED.pends[atk]
    if not p then return end
    PRED.pends[atk] = nil
    if PRED.pend == p then PRED.pend = nil end
    if p.prior or tn - p.at > PRED.PEER_MISS_MAX then return end
    PRED.learnSkill(p.skill or (NET and NET.evName and NET.evName[atk]), true, p.isAi)
    local st = PRED.st
    if p.kind == "miss" then st.right = st.right + 1; return end
    if p.kind == "wait" then return end
    st.wrong = st.wrong + 1
    local pup = puppet()
    local still = p.m ~= nil and valid(pup) and montageOf(pup) == p.m
    if still then G.retract(pup); st.undo = st.undo + 1 end
    PRED.log("§535 预测错了：我第 #%d 招 猜%s、对方回报落空（%.2f 秒后）→ %s", atk, p.kind == "deflect" and "格挡" or "中招",
        tn - p.at, still and ("收掉替身预播的 " .. tostring(p.m)) or "预播的动作已经播完 / 换掉了，只记下")
end

-- ============================================================ §105.3 房间设置"红蓝光反击：关"时不出完美闪避反击
-- 机制见 HANDOVER §105：没有哪个 GameplayTag 打开它（红 / 蓝是攻击方子弹动作里的 C++ 开关，PBZDeflectSystem），本机常驻被动
--   BP_PerfectDodgePassive 收到闪避帧后按标签 Ability.Action.Hun.PerfectDodge 激活反击；"精防后再按闪避"、木剑升级两条路也出同一类。
--   Lua 改不了子弹 / C++ 判定、传 GameplayTagContainer 会崩（§19.20），所以设置为关时在本机拦反击技能本身：
--   交手中我身上新出现 *PerfectDodge* 技能 → 立刻 K2_CancelAbility，也不发给对方。闪避本身（Dash、GE_PerfectDash 无敌）不受影响。
-- 设置为开（默认）= 原版，什么都不做。影之武装的 *DeflectCounter 不拦。
-- §249.1 用户 11-11 定：蓝光精防反击也一起拦（attack_alert.csv 里 blue + deflect=True 的玩家武器招）：
--   GA_Hun_Long_CounterB_C、GA_Hun_Horizontal_CounterAttack_01_C / _02_C（核查报告 docs/AUDIT_moves_1111.md §3.3）
NOCTR = { on = true, n = 0, LOGS = 20,
          BLUE = { GA_Hun_Long_CounterB_C = true, GA_Hun_Horizontal_CounterAttack_01_C = true, GA_Hun_Horizontal_CounterAttack_02_C = true } }
function NOCTR.is(name) return name:match("^GA_Hun_.*PerfectDodge") ~= nil or NOCTR.BLUE[name] == true end
function NOCTR.active() return NOCTR.on and NET.fighting() and not NET.flagNow("ctr") end
-- netSend 看到我新出现的技能时调：拦了返回 true（调用方不发这招）
function NOCTR.check(p1, name, tn)
    if not (NOCTR.active() and NOCTR.is(name)) then return false end
    local gone = G.cancelAbilities(p1, NOCTR.is)
    NOCTR.n = NOCTR.n + 1
    if NOCTR.n <= NOCTR.LOGS or NOCTR.n % 20 == 0 then
        out("红蓝光反击已关：%s → %s（第 %d 次）", name, #gone > 0 and ("已取消 " .. table.concat(gone, ",")) or "没取消到实例",
            NOCTR.n)
    end
    return true
end

-- ============================================================ §396 红蓝光反击链诊断（只记日志，不改判定 / 不拦技能）
-- 用户 11-19："红蓝光反击，对面闪避我的红光大招时，会触发完美红光反击，这个完美红光反击还可以被我完美红光闪避反击，
--   之后就无法防御了，要加这个的日志"（例：黑魔伤开大招之后的攻击被红光完美闪避反击）。
-- 抓的是一条链：
--   A 我的攻击被对方完美闪避 → 对方红光反击（替身真放出来，或放不出时 PDX 直接播）
--   B 我完美闪避对方的红光反击 → 我的红光反击技能出现
--   C 之后 12 秒里我能不能进架势：架势进出、破防、Stance.Forbid / HoldingStanceKey 标签、杀气、按住的输入、
--     STG 关输入、当前动作 / 技能。重点两行：Stance.Forbid 挂着、按着格挡键却没进架势。
-- 只读：每帧只用 netSend 已经读到的动作 / 技能表；标签 / 按住输入 / 杀气每秒采样一次（一次链最多 12 次）。
-- 查 net/redlight_off.txt 不影响这段（PDX 关了也照样记 A / B）。
CTRD = { ON = true, MAX_CHAIN = 12, MAX_LINES = 400, WATCH = 12.0, SAMPLE = 1.0, MON = 1.0, SPLOG = 60, spLogs = 0,
         TAGS = { "CharacterState.AbilityState.Stance.Forbid", "CharacterState.AbilityState.Stance.HoldingStanceKey",
                  "CharacterState.AIState.CanNotDeflect", "CharacterState.AbilityState.YuuBlade.ExplodeCannotDeflect",
                  "CharacterState.Stun" },
         n = 0, lines = 0, cur = nil, lastPup = nil }

function CTRD.on()
    if not (CTRD.ON and NET.fighting()) then return false end
    if CTRD.offC == nil then CTRD.offC = io.open((NET_DIR or "net") .. "/ctrdiag_off.txt", "r") ~= nil end   -- 想关：放这个文件
    return not CTRD.offC
end                                                             -- 只在交手阶段记（倒计时 / 结算 / 对局外不记）
function CTRD.log(...)
    if CTRD.lines >= CTRD.MAX_LINES then return end
    CTRD.lines = CTRD.lines + 1
    out(...)
    if CTRD.lines == CTRD.MAX_LINES then out("§396 红反链日志记满 %d 行，这一节不再记", CTRD.MAX_LINES) end
end
-- 完美红光反击 / 蓝光精防反击的技能名（对方放出来、我放出来都算）
function CTRD.isCounter(n)
    return n ~= nil and (n:find("PerfectDodge", 1, true) ~= nil or n:find("DeflectCounter", 1, true) ~= nil)
end
function CTRD.skills(act)
    local t = {}
    for n in pairs(act or {}) do
        if n:find("Stance", 1, true) or n:find("Deflect", 1, true) or n:find("PerfectDodge", 1, true)
            or n:find("BreakEscape", 1, true) or n:find("SWT", 1, true) or n:find("SwitchForm", 1, true)
            or n:find("Execution", 1, true) or n:find("HeiMoShang", 1, true) then
            t[#t + 1] = n
            if #t >= 5 then break end
        end
    end
    return #t > 0 and table.concat(t, ",") or "无"
end
-- 我最近一招（被对面完美闪避的那一招）：招式号 → 名字（名字留 300 个，落空晚回来也有）
function CTRD.myAtk(tn)
    local id = NET.myAtkId
    local nm = (id and NET.evName and NET.evName[id]) or NET.lastMyAtk
    if nm then return string.format("%s（%.2f 秒前）", nm, tn - (NET.myAtkAt or tn)) end
    return "读不到"
end
-- 开一条链 / 接在当前链上（A → B 3 秒内算同一条）；超过上限不再记
function CTRD.open(kind, name, tn)
    local c = CTRD.cur
    if not (c and tn - c.t0 <= 3.0 and tn <= (c.untilT or 0) + 0.1) then
        CTRD.n = CTRD.n + 1
        if CTRD.n > CTRD.MAX_CHAIN then
            if not CTRD.capped then CTRD.capped = true; CTRD.log("§396 红反链记满 %d 条，后面不再记", CTRD.MAX_CHAIN) end
            return nil
        end
        c = { id = CTRD.n, t0 = tn, untilT = tn + CTRD.WATCH, guardN = 0, breakN = 0 }
        CTRD.cur = c
    end
    c.lastKind, c.lastAt = kind, tn
    return c
end
-- 替身放出来的远端技能（base_replay 的 activateOnPuppet → main.lua pupAction）
function CTRD.onPuppet(name, how, tn)
    if not CTRD.on() then return end
    if isAttackAbility(name) then CTRD.lastPup = { name = name, at = tn } end     -- 对方最近一招（我闪避的是它）
    if CTRD.isSpecial(name) then
        CTRD.splog("§396 特殊攻击（对方）：%s；%s；我最近一招 %s", name, tostring(how), CTRD.myAtk(tn))
    end
    if not CTRD.isCounter(name) then return end
    local c = CTRD.open("A", name, tn)
    if not c then return end
    CTRD.log("§396 红反链#%d A 对方红光反击（替身放）：%s；%s；我最近一招 %s", c.id, name, tostring(how), CTRD.myAtk(tn))
end
-- 对方红光反击是模组直接播的（PDX：替身放不出时）；base_diag 的 PDX.start 里调
function CTRD.onPdx(use, tn)
    if not CTRD.on() then return end
    local c = CTRD.open("A", use, tn)
    if not c then return end
    c.pdx = true
    CTRD.log("§396 红反链#%d A 对方红光反击是模组直接播的（PDX）：%s；我最近一招 %s", c.id, tostring(use), CTRD.myAtk(tn))
end
-- 我身上新出现红光反击技能（netSend 技能差里调）
function CTRD.onMine(name, tn)
    if not CTRD.on() then return end
    if CTRD.isSpecial(name) then
        CTRD.sp = { name = name, at = tn, segs = 0 }
        CTRD.splog("§396 特殊攻击（我）：%s 出现（按住续段看后面「第 N 段」，4 秒还没结束会再记一行）", name)
    end
    if not CTRD.isCounter(name) then return end
    local c = CTRD.open("B", name, tn)
    if not c then return end
    c.untilT, c.skill, c.skillEnded, c.sampleAt = tn + CTRD.WATCH, name, false, tn
    local r = CTRD.lastPup
    local prev = (r and tn - r.at <= 3.0) and string.format("%s（%.2f 秒前）", r.name, tn - r.at) or "没有（3 秒内没看到对方出招）"
    CTRD.log("§396 红反链#%d B 我的红光反击出现：%s；对方上一招 %s；ctr=%s；开始观察防御 %.0f 秒",
        c.id, name, prev, NOCTR.active() and "关（这招会被拦）" or "开", CTRD.WATCH)
end
-- 每秒采样：标签 / 按住输入 / 杀气 / 动作 / 技能 / 输入锁
function CTRD.sample(c, p1, m, act, tn)
    local tags = G.tagsMatching(p1, CTRD.TAGS) or {}
    local set = {}
    for _, t in ipairs(tags) do set[t] = true end
    local h = G.holdingInputs(p1)
    local hn = {}
    for k in pairs(h or {}) do hn[#hn + 1] = k end
    table.sort(hn)
    local sh = attrOf(p1, "Shachi")
    CTRD.log("§396 红反链#%d +%.1fs 动作=%s 架势=%s 杀气=%s 按住=%s 标签=%s 输入锁=%s 技能=%s",
        c.id, tn - c.t0, (m and m ~= "") and m or "（空）", c.guard and "在" or "不在",
        sh and string.format("%.0f", sh) or "?", #hn > 0 and table.concat(hn, "+") or "无",
        #tags > 0 and table.concat(tags, ",") or "无", STG.active(tn) and "关着" or "开", CTRD.skills(act))
    if set["CharacterState.AbilityState.Stance.Forbid"] and not c.forbid then
        c.forbid = true
        CTRD.log("§396 红反链#%d !! Stance.Forbid（架势被禁）挂着：动作 %s，杀气 %s",
            c.id, (m and m ~= "") and m or "（空）", tostring(sh))
    end
    if set["CharacterState.AbilityState.Stance.HoldingStanceKey"] and not c.guard then
        c.holdBad = (c.holdBad or 0) + 1
        if c.holdBad == 1 or c.holdBad % 3 == 0 then
            CTRD.log("§396 红反链#%d !! 按着格挡键（HoldingStanceKey）但没进架势：动作 %s，标签 %s",
                c.id, (m and m ~= "") and m or "（空）", #tags > 0 and table.concat(tags, ",") or "无")
        end
    end
    c.lastTags = tags
end
-- 特殊攻击（防御+重攻击，DB / SpecialSkill / GuardPoint）：按住会续段，同一个技能一直挂着时 netSend 的技能差看不到"新一招"，
--   模组只发一次，对方替身只播一次动作（11-19 伊格尼斯："只显示前 3 次攻击旋转的动作，后续按住不给对方显示动作，但实际生效"）。
--   这里只记：我这边的技能出现 / 每换一段动作 / 结束（几段、多少秒）/ 挂了 4 秒还没结束；对方收到的是什么。
function CTRD.isSpecial(n)
    return n ~= nil and (n:find("_DB_C", 1, true) or n:find("_DB_", 1, true) or n:find("SpecialSkill", 1, true)
        or n:find("GuardPoint", 1, true) or n:find("Special_Defence", 1, true))
end
function CTRD.splog(...)
    if CTRD.spLogs >= CTRD.SPLOG then return end
    CTRD.spLogs = CTRD.spLogs + 1
    CTRD.log(...)
end
function CTRD.forget()
    CTRD.monAt, CTRD.monForbid, CTRD.forbidAt, CTRD.holdBad, CTRD.monReadBad = nil, nil, nil, nil, nil
    CTRD.detailActor, CTRD.detailLast, CTRD.detailAt = nil, nil, nil
end
-- Bounded full snapshots only after sustained guard intent, never per normal frame.
function CTRD.detail(p1, m, tn)
    if not CTRD.holdBad or tn - CTRD.holdBad < 2 or (CTRD.detailN or 0) >= 12
        or CTRD.lines >= CTRD.MAX_LINES or tn - (CTRD.detailAt or -100) < 5 then return end
    local okH, held = pcall(G.holdingInputs, p1, true)
    if okH and type(held) == "table" and not held.IA_ChangeArmed then return end
    CTRD.detailAt, CTRD.detailN = tn, (CTRD.detailN or 0) + 1
    local okA, all = pcall(G.activeAbilities, p1)
    local function sortedKeys(t, ok)
        if not ok or type(t) ~= "table" then return "unreadable" end
        local a = {}
        for n in pairs(t) do a[#a + 1] = n end
        table.sort(a)
        return #a > 0 and table.concat(a, ",") or "none"
    end
    CTRD.log("counter guard snapshot: observed=%.1fs montage=%s hp=%s shachi=%s inputLocked=%s held=%s fullAbilities=%s",
        tn - CTRD.holdBad, tostring(m), tostring(attrOf(p1, "Health")), tostring(attrOf(p1, "Shachi")),
        tostring(STG.active(tn)), sortedKeys(held, okH), sortedKeys(all, okA))
end
-- 常驻防御监视（交手中每秒一次，不依赖红反链）：11-19 伊格尼斯"只有黑魔伤会永久无法防御"——
--   gasgraph 显示黑魔伤 SWT / 混沌切形态 / 处决等引用 Stance.Forbid，但不能据此判断谁授予了标签。
--   这里只记观察到的出现 / 解除和格挡意图；异常持续时补全量活动技能快照，不把松键当成恢复。
function CTRD.monFrame(p1, m, act, tn)
    if not CTRD.on() then return end
    if CTRD.monAt and tn < CTRD.monAt then CTRD.forget() end
    if tn - (CTRD.monAt or -100) < CTRD.MON then return end
    CTRD.monAt = tn
    local tags = G.tagsMatching(p1, CTRD.TAGS, true)
    if type(tags) ~= "table" then
        if not CTRD.monReadBad then CTRD.log("counter guard monitor: tags unreadable, no state transition inferred") end
        CTRD.monReadBad, CTRD.holdBad = true, nil
        return
    end
    CTRD.monReadBad = nil
    local set = {}
    for _, t in ipairs(tags) do set[t] = true end
    local forbid = set["CharacterState.AbilityState.Stance.Forbid"] == true
    local hold = set["CharacterState.AbilityState.Stance.HoldingStanceKey"] == true
    local guard = BLK.guarding(m, act) ~= nil
    if forbid ~= (CTRD.monForbid or false) then
        CTRD.monForbid = forbid
        if forbid then CTRD.forbidAt = tn end
        CTRD.log("§396 防御监视：Stance.Forbid %s%s 动作=%s 技能=%s 杀气=%s 按住格挡=%s 标签=%s",
            forbid and "出现" or "解除",
            (not forbid and CTRD.forbidAt) and string.format("（挂了 %.1f 秒）", tn - CTRD.forbidAt) or "",
            (m and m ~= "") and m or "（空）", CTRD.skills(act), tostring(attrOf(p1, "Shachi")),
            hold and "是" or "否", #tags > 0 and table.concat(tags, ",") or "无")
    end
    local sameActor = CTRD.detailActor == p1 or (G.sameObj and CTRD.detailActor and G.sameObj(CTRD.detailActor, p1))
    if not sameActor or (CTRD.detailLast and (tn < CTRD.detailLast or tn - CTRD.detailLast > 2.5)) then CTRD.holdBad = nil end
    CTRD.detailActor, CTRD.detailLast = p1, tn
    if hold and not guard then
        if not CTRD.holdBad then
            CTRD.holdBad = tn
            CTRD.log("§396 防御监视 !! 按着格挡键但没进架势：动作=%s 技能=%s 标签=%s 杀气=%s",
                (m and m ~= "") and m or "（空）", CTRD.skills(act),
                #tags > 0 and table.concat(tags, ",") or "无", tostring(attrOf(p1, "Shachi")))
        end
        CTRD.detail(p1, m, tn)
    elseif CTRD.holdBad then
        if guard then
            CTRD.log("§396 防御监视：架势回来了（按着格挡 %.1f 秒没进）", tn - CTRD.holdBad)
        else
            CTRD.log("counter guard monitor: guard intent ended after %.1fs; recovery not observed", tn - CTRD.holdBad)
        end
        CTRD.holdBad = nil
    end
end
-- 每帧（netSend 读完动作 / 技能表之后）：架势进出、破防、红光反击技能结束、采样、到点收尾
function CTRD.frame(p1, m, act, tn)
    local sp = CTRD.sp
    if sp then
        if m ~= sp.mont and m ~= "" then
            sp.mont = m
            sp.segs = sp.segs + 1
            CTRD.splog("§396 特殊攻击（我）：%s 第 %d 段动作 %s（+%.1f 秒）", sp.name, sp.segs, m, tn - sp.at)
        end
        if not (act and act[sp.name]) then
            CTRD.splog("§396 特殊攻击（我）：%s 结束（%.1f 秒，%d 段动作）", sp.name, tn - sp.at, sp.segs)
            CTRD.sp = nil
        elseif tn - sp.at > 4.0 and not sp.longLogged then
            sp.longLogged = true
            CTRD.splog("§396 特殊攻击（我）：%s 已经挂了 %.1f 秒还在（第 %d 段动作）——按住续段 / 技能没结束；对方只收到第一次",
                sp.name, tn - sp.at, sp.segs)
        end
    end
    local c = CTRD.cur
    if not c then return end
    if tn > (c.untilT or 0) then
        if not c.done then
            c.done = true
            CTRD.log("§396 红反链#%d 观察结束（%.1f 秒）：进架势 %d 次；破防 %s；架势被禁 %s；按着格挡没进架势 %s；最后动作 %s；最后标签 %s",
                c.id, tn - c.t0, c.guardN or 0, (c.breakN or 0) > 0 and tostring(c.breakN) or "没有",
                c.forbid and "有" or "没有", (c.holdBad or 0) > 0 and (c.holdBad .. " 次采样") or "没有",
                (m and m ~= "") and m or "（空）", (c.lastTags and #c.lastTags > 0) and table.concat(c.lastTags, ",") or "无")
        end
        return
    end
    if c.skill and not c.skillEnded and not (act and act[c.skill]) then
        c.skillEnded = true
        CTRD.log("§396 红反链#%d 我的红光反击 %s 结束（%.2f 秒），动作 %s",
            c.id, c.skill, tn - c.t0, (m and m ~= "") and m or "（空）")
    end
    local brk = act and act["GA_Hun_BreakEscape_C"]
    if brk and not c.breakOn then
        c.breakOn, c.breakN = true, (c.breakN or 0) + 1
        CTRD.log("§396 红反链#%d 破防（GA_Hun_BreakEscape_C），动作 %s，杀气 %s",
            c.id, (m and m ~= "") and m or "（空）", tostring(attrOf(p1, "Shachi")))
    elseif not brk then
        c.breakOn = false
    end
    local g = BLK.guarding(m, act)
    if (g ~= nil) ~= (c.guard or false) then
        c.guard = g ~= nil
        if g then c.guardN = (c.guardN or 0) + 1 end
        CTRD.log("§396 红反链#%d 架势%s", c.id, g and ("进入（" .. g .. "）") or ("离开（动作 " .. tostring(m) .. "）"))
    end
    if tn - (c.sampleAt or -100) >= CTRD.SAMPLE then
        c.sampleAt = tn
        CTRD.sample(c, p1, m, act, tn)
    end
end

end
