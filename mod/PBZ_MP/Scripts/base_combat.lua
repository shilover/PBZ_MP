-- base_combat.lua —— 从 main.lua 原样搬出来的一段：§161 精防硬直 / §423 / §173.7 / §302 拙壁盾 / §448 琵琶（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local NET_DIR, ST, NET, MATCH, REP, out, G, pathOf = P__.NET_DIR, P__.ST, P__.NET, P__.MATCH, P__.REP, P__.out, P__.G, P__.pathOf
local valid, try, rawProp, sameObj, getP1, puppet, now, attrOf = P__.valid, P__.try, P__.rawProp, P__.sameObj, P__.getP1, P__.puppet, P__.now, P__.attrOf
local hpOf, setAttr, montageOf, montageByName, playOn, activeAbilities, yawOf, RECM = P__.hpOf, P__.setAttr, P__.montageOf, P__.montageByName, P__.playOn, P__.activeAbilities, P__.yawOf, P__.RECM
local isAttackAbility, playNamed, staggerNameFor, openJudge = P__.isAttackAbility, P__.playNamed, P__.staggerNameFor, P__.openJudge
-- ============================================================ §161 连续 3 次被精防的硬直锁住出招
-- 以前硬直只是给我 PlayAnimMontage 一段 C_Failed，不挂标签、不拦技能：硬直中按攻击，攻击技能的动作直接把它顶掉（用户 2026-11-08）。
-- 现在：硬直开始后 untilT 之前（= 硬直动作时长，读不到用 DEF，最多 MAX 秒），我身上新出现的攻击技能（isAttackAbility，
--   含影之武装 / 完美闪避反击）→ 立刻 K2_CancelAbility、不发给对方，硬直动作被顶掉的话重播并跳回原来播到的位置。
--   被打中（当前是受击动作）就不重播，受击优先；离开交手阶段不拦。闪避 / 格挡不拦（原版被弹开能不能闪还没核对）
-- §228 事后取消有三个毛病（内测反馈 11-11，HANDOVER §228）：招放出来时游戏已经扣了杀气、取消后不退；按了只出一下起手、手感像"第二下取消第一下"；
--   放出来到被取消之间那一小段招是生效的（紫冥剑 L1+三角 布局被打会自动闪避），硬直里能插闪避。用户定（11-11）：
--   ① 硬直期间直接关输入（不能攻击、不能移动、闪避格挡也不行），硬直动作照播；到时间开回来并清掉按着的键。上面的事后取消留着兜底
--      （关输入失败、或者关之前已经按下的），兜底拦到了会记"!! 关着输入还是出招了"。
--   ② 硬直秒数 / 连续精防几次触发 跟着数值表下发（co= 的 StaggerSec / StaggerHits，主机或大厅服务器定，§158）；
--   ③ 房间设置"精防硬直"（stg）：普通房间默认关（关 = 连续精防也不吃硬直，双方都不播）；武林盟主默认开（NET.RK_DEF，服务器 rkrules 可写 0 关）。
--   关输入用 SetInputMode_UIOnlyEx(pc, nil)：引擎 GameViewportClient 不收输入（和鼠标面板不 focusable 时同一个调用，实测角色不动）；
--   面板 / 输入框开着时本来就是 UIOnly，不碰，开回来时也按面板的状态来（STG.restoreInput 在 inputMode 定义后挂上）
STG = { DEF = 1.0, untilT = nil, at = 0, dur = nil, name = nil, n = 0, LOGS = 20, locked = false, leak = 0,
        SEC_DEF = 1.0, SEC_MIN = 0.2, SEC_MAX = 10, HITS_DEF = 3, HITS_MAX = 20 }
function STG.on() return NET.flagNow("stg") end                 -- §228 房间设置"精防硬直"
-- §422.1 秒数改成房间设置 stgm（近战）/ stgr（远程），1–5 秒、默认 1：对局中按开局定下的，对局外按房间设置（客机 = 主机的）
function STG.resSec(k)
    local v = MATCH and MATCH.res and MATCH.res[k]
    if not NET.resValid(k, v) then v = NET.resOf(k) end
    v = tonumber(v) or STG.SEC_DEF
    if v <= 0 then v = STG.SEC_DEF end
    return math.max(STG.SEC_MIN, math.min(STG.SEC_MAX, v))
end
function STG.sec() return STG.resSec("stgm") end          -- 近战招触发（以前是数值表 co= 的 StaggerSec，§422.1 起不用）
-- §422 用户 11-23「精防三次对方硬直，能区分出来对方是近战还是远程招式么 远程的话改为硬直3秒」：
--   触发硬直的那一招（第 N 次被精防的那招）是远程 / 召唤招 → 锁房间设置 stgr 秒，否则 stgm 秒（§422.1：都是 1–5 秒、默认 1；第一版是数值表、远程默认 3）。
--   名单 = data/move_table.csv「攻击方式」为远程 / 召唤的招 + tools/balance/rough_tune.py 的 SUMMON_RANGED（§190，平衡表按远程算的同一套），
--   比较时去掉末尾 _C。两边各按同一招名算：攻击方看自己这招（NET.evName[编号]），防守方看对方这招（判定窗口的 j.name）
STG.RANGED = {}
for _, n in ipairs({
    "GA_CaoOuSiXian_Normal_01", "GA_DuYan_Bow_Laser", "GA_DuYan_Bow_Normal", "GA_HuangJinHuoChong_Dash", "GA_HuangJinHuoChong_DeflectCounter",
    "GA_HuangJinHuoChong_Normal_02", "GA_HuangJinHuoChong_Normal_04", "GA_Hun_AdvancedDash_Double_Jade", "GA_Hun_BronzeSword_BA",
    "GA_Hun_BronzeSword_B_Hold", "GA_Hun_BronzeSword_C", "GA_Hun_BronzeSword_SWT", "GA_Hun_Chaos_AAABB_Fire", "GA_Hun_Chaos_AAAB_Fire",
    "GA_Hun_Chaos_AABB_Fire", "GA_Hun_Chaos_AAB_Fire", "GA_Hun_Chaos_ABB_Fire", "GA_Hun_Chaos_AB_Fire", "GA_Hun_Chaos_BBB_Fire",
    "GA_Hun_Chaos_BB_Fire", "GA_Hun_Chaos_B_DashDraw", "GA_Hun_Chaos_B_Dash", "GA_Hun_Chaos_B_Draw", "GA_Hun_Chaos_B_Fire", "GA_Hun_Chaos_C",
    "GA_Hun_Double_JueYing_C_Air", "GA_Hun_Double_JueYing_C", "GA_Hun_FengLeiJian_FengLeiState_SpecailAttack_02", "GA_Hun_GuiTouBlade_B_Hold",
    "GA_Hun_HeiMoShang_AAAAAB", "GA_Hun_HeiMoShang_AAABB", "GA_Hun_HeiMoShang_AAAB", "GA_Hun_HeiMoShang_AABB", "GA_Hun_HeiMoShang_AAB",
    "GA_Hun_HeiMoShang_ABB", "GA_Hun_HeiMoShang_AB", "GA_Hun_HeiMoShang_BBB", "GA_Hun_HeiMoShang_BB", "GA_Hun_HeiMoShang_B",
    "GA_Hun_HeiMoShang_B_DashDraw", "GA_Hun_HeiMoShang_B_Dash", "GA_Hun_HeiMoShang_B_Draw", "GA_Hun_HeiMoShang_C1", "GA_Hun_Horizontal_BladeWave",
    "GA_Hun_Horizontal_C", "GA_Hun_Jade_AAABB", "GA_Hun_Jade_AAAB", "GA_Hun_Jade_AABB", "GA_Hun_Jade_AAB", "GA_Hun_Jade_A_Snap", "GA_Hun_Jade_BBBB",
    "GA_Hun_Jade_B_Dash", "GA_Hun_Jade_B_Snap", "GA_Hun_Jade_C_Range", "GA_Hun_Jade_DB", "GA_Hun_Jade_SWT", "GA_Hun_LuanYing_AAAB",
    "GA_Hun_LuanYing_AAB", "GA_Hun_LuanYing_AB", "GA_Hun_LuanYing_BBB", "GA_Hun_LuanYing_BB", "GA_Hun_LuanYing_B", "GA_Hun_LuanYing_CA",
    "GA_Hun_LuanYing_P2_AAB", "GA_Hun_LuanYing_P2_AB", "GA_Hun_LuanYing_P2_BBB", "GA_Hun_LuanYing_P2_BB", "GA_Hun_LuanYing_P2_B",
    "GA_Hun_LuanYing_P2_CA", "GA_Hun_LuanYing_SWT_P1", "GA_Hun_LuanYing_SWT_P2", "GA_Hun_Lute_AAA", "GA_Hun_Lute_AA", "GA_Hun_Lute_A",
    "GA_Hun_Lute_SKill", "GA_Hun_ShuangYue_DB", "GA_Hun_SnakeDual_DA", "GA_Hun_SnakeDual_DB", "GA_Hun_SnakeDual_PerfectDodge",
    "GA_Hun_ZiMingJian_New_CCC", "GA_Hun_ZiMingJian_New_CC", "GA_Hun_ZiMingJian_New_DB", "GA_JianKeZhaoJiLing_Normal_01",
    "GA_KuYeSiZhuChuan_Normal_01", "GA_LionHead_DoubleFireBall", "GA_LionHead_FireBall", "GA_Lute_Dash", "GA_MiaoShouFeiDao_DB",
    "GA_MiaoShouFeiDao_Normal_01", "GA_MiaoShouFeiDao_Normal_02", "GA_MiaoShouFeiDao_Normal_03", "GA_TanLang_ExtraAttack", "GA_TanLang_Normal",
    "GA_TanLang_SpeicalAttack", "GA_TigerCannon", "GA_TigerCannon_Dash", "GA_TigerCannon_Ultimate", "GA_UnnamedBow", "GA_UnnamedBow_Dash",
    "GA_UnnamedBow_DeflectCounter", "GA_YouLongCha_Dash", "GA_YouLongCha_Normal", "GA_YouLongHead_WaterCannon",
}) do STG.RANGED[n] = true end
function STG.isRanged(name)
    if type(name) ~= "string" or name == "" then return false end
    return STG.RANGED[(name:gsub("_C$", ""))] == true
end
function STG.secRanged() return STG.resSec("stgr") end    -- §422.1 远程招触发：房间设置 stgr
function STG.secFor(name) return STG.isRanged(name) and STG.secRanged() or STG.sec() end
function STG.need()         -- 连续精防几次触发：数值表 co= 的 StaggerHits（没写 = 3），1–20 的整数
    local v = math.floor(tonumber(BAL.cost("StaggerHits")) or STG.HITS_DEF)
    if v < 1 then v = STG.HITS_DEF end
    return math.min(STG.HITS_MAX, v)
end
function STG.active(tn) return STG.untilT ~= nil and tn < STG.untilT and NET.fighting() end
-- 第 N 次精防触发时调（代替 staggerOn）：播硬直、关输入、记锁到什么时候；返回日志里的一句
function STG.start(p1, weaponId, tn, sec, atkName)   -- §422 sec = 这次锁几秒（按触发那招近战 / 远程算），nil = STG.sec()
    if STG.active(tn) then          -- §230.2 已经在硬直里：不重播、不重新计时（以前连着触发能锁 7–8 秒）
        return string.format("已经在硬直里（还剩 %.2f 秒），不重新计时", STG.untilT - tn)
    end
    local name = staggerNameFor(weaponId)
    local asset = montageByName(name)
    local dur = asset and valid(p1) and playOn(p1, asset)
    sec = sec or STG.sec()
    STG.name, STG.at, STG.dur = dur and name or nil, tn, dur or nil
    STG.untilT = tn + sec              -- §228 播不出动作也照样锁（锁的是输入，不靠动作）
    local how
    if STG.uiBusy and STG.uiBusy() then
        how = "面板 / 输入框开着，输入本来就不进游戏，不另外关"
    else
        local ok, err = G.gameInputBlock(true)
        STG.locked = ok and true or false
        how = ok and "已关输入" or ("!! 关输入失败（" .. tostring(err) .. "），只靠事后取消")
    end
    return string.format("硬直 %s（武器 %s，触发招 %s%s）%s，%.2f 秒内%s", name, tostring(weaponId), tostring(atkName),
        STG.isRanged(atkName) and "，远程" or "",
        dur and string.format("已播（动作 %.2f 秒）", dur) or "动作没播出来", sec, how)
end
-- §228 到时间 / 离开交手 / 换世界后：开回输入（失败就下一帧再试），清掉按着的键
function STG.unlock(p1, why)
    STG.untilT = nil
    if not STG.locked then return end
    local ok, err
    if STG.restoreInput then ok, err = pcall(STG.restoreInput) else ok, err = G.gameInputBlock(false) end
    if not ok then
        STG.failN = (STG.failN or 0) + 1
        if STG.failN <= 3 then out("!! 硬直结束（%s）开回输入失败：%s，下一帧再试", why, tostring(err)) end
        return
    end
    STG.locked, STG.failN = false, nil
    local fl = valid(p1) and G.flushInput(p1) or "没有角色，没清"
    out("硬直结束（%s）：输入已开回；%s；%s", why, tostring(fl), tostring(G.inputFlushMsg and G.inputFlushMsg() or "-"))     -- §276 清按着的键
end
-- §228 每帧（onTick，玩家角色可用时）：锁着输入但已经不在硬直里 → 开回
function STG.frame(p1, tn)
    if not STG.locked then
        if STG.untilT and not STG.active(tn) then STG.untilT = nil end
        return
    end
    if STG.active(tn) then return end
    STG.unlock(p1, NET.fighting() and "到时间" or "离开交手")
end
-- 换世界：只记下"要开回"，不碰游戏对象（M4.forgetWorld 的规矩）；下一次 STG.frame 开回
function STG.forget() STG.untilT = nil end
-- netSend 看到我新出现的技能时调：拦了返回 true（调用方不发这招）
function STG.check(p1, name, tn)
    if not (STG.active(tn) and isAttackAbility(name)) then return false end
    if SHIELD.is(name) then return false end                 -- §302 举盾不取消
    if STG.locked then
        STG.leak = STG.leak + 1
        if STG.leak <= 5 then out("!! 关着输入还是出招了：%s（第 %d 次；多半是关输入之前已经按下的），照旧取消", name, STG.leak) end
    end
    local gone = G.cancelAbilities(p1, SHIELD.cancelable)
    local m = montageOf(p1)
    local back = ""
    if m ~= STG.name and not LO.isHitMontage(m) and STG.name and (not STG.dur or tn - STG.at < STG.dur) then
        local asset = montageByName(STG.name)
        local ok = asset and playOn(p1, asset)
        if ok then G.montageSetPos(p1, tn - STG.at) end
        back = ok and string.format("，硬直从 %.2f 秒处重播", tn - STG.at) or "，硬直重播失败"
    end
    STG.n = STG.n + 1
    if STG.n <= STG.LOGS or STG.n % 20 == 0 then
        out("硬直中出招：%s → %s%s（第 %d 次）", name, #gone > 0 and ("已取消 " .. table.concat(gone, ",")) or "没取消到实例",
            back, STG.n)
    end
    return true
end

-- ============================================================ §423 精防掉对面杀气（房间设置 pdsh，默认关）
-- 每台电脑只改自己身上的：我的招被对方精防（applyRemoteResult 收到 parry）→ 扣我的；对手是本地 AI 时 AI 杀气按替身（§353），我精防它 → 扣替身的。
-- 同一招（攻击编号）只扣一次（多段招每段都可能回报精防）。杀气不够扣到 0。走游戏改属性函数（DCD.setSh = AttributeUtils，§113.1），
-- 扣我自己的计进 DCD.debit，免得"切武器保持杀气"把这一下当成跳变
PDSH = { LOGS = 30, logs = 0, n = 0, done = {}, DEF = 100, CAP = 1000 }
function PDSH.on() return NET.flagNow("pdsh") and NET.fighting() end
function PDSH.amt()        -- §423.1 房间设置档位：对局中按开局定下的，对局外按房间设置（客机 = 主机的）
    local v = MATCH.res and MATCH.res.pdshv
    if not NET.resValid("pdshv", v) then v = NET.resOf("pdshv") end
    v = tonumber(v) or PDSH.DEF
    return math.floor(math.max(0, math.min(PDSH.CAP, v)))
end
function PDSH.drain(actor, side, atkId, mine)
    if not PDSH.on() or not valid(actor) then return end
    local key = side .. ":" .. tostring(atkId)
    if atkId ~= nil and PDSH.done[key] then return end
    local cost = PDSH.amt()
    if cost <= 0 then return end
    local sh = attrOf(actor, "Shachi")
    if not sh then return end
    if atkId ~= nil then
        PDSH.n = PDSH.n + 1
        if PDSH.n % 200 == 0 then PDSH.done = {} end     -- 别越攒越多
        PDSH.done[key] = true
    end
    local new = math.max(0, sh - cost)
    local ok, msg = true, nil
    if new < sh then ok, msg = DCD.setSh(actor, new) end
    if ok and mine then DCD.debit = (DCD.debit or 0) + (sh - new) end
    if PDSH.logs < PDSH.LOGS or not ok then
        PDSH.logs = PDSH.logs + 1
        out("§423 精防掉杀气：%s #%s → %s杀气 %.0f → %.0f（扣 %d）%s", mine and "我的招被精防" or "我精防了本地 AI", tostring(atkId),
            mine and "我" or "替身", sh, ok and new or sh, cost, ok and "" or ("，!! 没写进去：" .. tostring(msg)))
    end
end

-- ============================================================ §173.7 倒计时只能移动、不能出招
-- 找过游戏自带的"禁攻击"（HANDOVER §173.7）：玩家攻击技能都继承 BP_ActionAbilityBase（技能标签 Ability.Action），但没有哪个 GE 用
-- BlockAbilityTagsGameplayEffectComponent（3068 个 GE_ 全扫过），ASC.BlockAbilitiesWithTags 不是蓝图函数、Lua 调不到；对话的
-- GE_StartDialogue 只给 CharacterState.NarrativeDialogue，攻击技能的资产里没有引用它。所以走 §161 那条已实测的路：
-- 倒计时里我身上新出现的攻击技能（isAttackAbility，含影之武装、大招、完美闪避反击）→ 立刻 K2_CancelAbility、不发给对方。
-- 不拦：移动 / 跳跃 / 闪避冲刺（Dash 类、Dodge）/ 架势格挡 / 喝药 / 切武器。状态一离开 cd 就不拦，没有要撤的东西（掉线 / 中止也一样）。
-- 大招 / 影之武装放出来的那一下可能已经扣了精纯杀气 / 暗源：倒计时开始记下，拦掉后少了就写回去
CDL = { n = 0, pn = 0, LOGS = 20, res = nil }
function CDL.active()
    if MATCH.role ~= nil and MATCH.state == "cd" then return true end
    -- §307 D4：新版 1v1 对决里我是选手、对决状态是 cd 时同样禁出招
    local sm = BASEHOOK.mp
    if sm and sm.duelInfo then
        local d = sm.duelInfo()
        if d and d.fighter and d.state == "cd" then return true end
    end
    if sm and sm.cdActive and sm.cdActive() then return true end     -- 11-17 单局淘汰 / 积分赛倒计时
    return false
end
function CDL.snap(p1)
    CDL.res = { UltimateChargeCount = attrOf(p1, "UltimateChargeCount"), UltimateCharge = attrOf(p1, "UltimateCharge"),
                SpiritShadow = attrOf(p1, "SpiritShadow") }
end
-- §173.12 读秒里按下的攻击被游戏缓冲住、开打一瞬间放出来（11-09 实测：12:27:44–47 读秒里按的重击，开打后 12:27:48 放出）。
-- 用户："开打时清掉"。① 开打那一刻 G.flushInput（输入组件 HoldingInputs 清空 + 试几个清缓冲函数；FlushPressedKeys 不是 UFUNCTION 调不到，§173.14）；
-- ② 兜底：读秒里看到过按着的输入（每帧读 HoldingInputs 记下）→ 开打后 POST_SEC 秒内激活的攻击照读秒那样拦；
--    开打那一刻还按着的键（多半是蓄力重击）一直按到松手前（最多 HOLD_MAX 秒）激活的攻击也拦。开打后新按的照常放
CDL.POST_SEC, CDL.HOLD_MAX = 0.3, 2.0
CDL.seen, CDL.stale, CDL.fightAt = {}, nil, nil
-- 读秒里每帧：记下按着的输入
function CDL.sample(p1)
    local h = G.holdingInputs(p1)
    for k in pairs(h or {}) do CDL.seen[k] = true end
end
-- 开打那一刻（RT.fightStart）：记下还按着的、清输入
function CDL.onFight(p1, tn)
    CDL.fightAt = tn
    local h = G.holdingInputs(p1)
    CDL.stale = nil
    for k in pairs(h or {}) do CDL.stale = CDL.stale or {}; CDL.stale[k] = true end
    local any = next(CDL.seen) ~= nil
    out("开打清输入：读秒里按过 %s；开打时还按着 %s；%s", any and "有" or "没有", CDL.stale and "有" or "没有", G.flushInput(p1))
    if not any then CDL.fightAt = nil end           -- 读秒里没按过东西，开打后不用拦
    CDL.seen = {}
end
-- 开打后这一刻还算"读秒里按的"吗
function CDL.postActive(p1, tn)
    local fighting = NET.fighting and NET.fighting() or (MATCH.state == "fight")
    if not (CDL.fightAt and fighting) then return false end
    local dt = tn - CDL.fightAt
    if dt < 0 or dt > CDL.HOLD_MAX then CDL.fightAt, CDL.stale = nil, nil; return false end
    if dt <= CDL.POST_SEC then return true end
    if CDL.stale then
        local h = G.holdingInputs(p1) or {}
        for k in pairs(CDL.stale) do if h[k] then return true end end
        CDL.stale = nil                              -- 全松开了：之后新按的照常放
    end
    return false
end
-- netSend 看到我新出现的技能时调：拦了返回 true（调用方不发这招）
function CDL.check(p1, name, tn)
    if not ((CDL.active() or CDL.postActive(p1, tn)) and isAttackAbility(name)) then return false end
    if SHIELD.is(name) then return false end                 -- §302 举盾不取消（取消会跳过收盾，盾和挡伤留在身上）
    local gone = G.cancelAbilities(p1, SHIELD.cancelable)
    local back = {}
    for a, v in pairs(CDL.res or {}) do
        local c = attrOf(p1, a)
        if v and c and c < v - 0.01 then NET.resWrite(p1, a, v); back[#back + 1] = string.format("%s %.1f→%.1f", a, c, v) end
    end
    CDL.n = CDL.n + 1
    if CDL.n <= CDL.LOGS or CDL.n % 20 == 0 then
        out("%s：%s → %s%s（第 %d 次）", CDL.active() and "倒计时不能出招" or "读秒里按的攻击开打后不放", name, #gone > 0 and ("已取消 " .. table.concat(gone, ",")) or "没取消到实例",
            #back > 0 and ("，资源写回 " .. table.concat(back, "，")) or "", CDL.n)
    end
    return true
end
-- 替身：倒计时里对方发来的攻击（对方是旧版 / 本地 AI 时会有）不放，回报落空
function CDL.puppet(e, tn)
    if not (CDL.active() and isAttackAbility(e.name)) then return false end
    CDL.pn = CDL.pn + 1
    if CDL.pn <= CDL.LOGS then out("倒计时里对方出招 远端#%d %s：替身不放（第 %d 次）", e.id, e.name, CDL.pn) end
    return true
end

-- ============================================================ §302 拙壁盾"带过一次，盾和挡伤效果一直在"（内测反馈 11-14）
-- 拙壁盾举盾 GA_ZhuoBiDun 是按住类：举起时给自己挂 GE_ZhuoBiDun_Blocker（CharacterState.AbilityState.ZhuoBiDun.FromBlocker 标签，
-- 被动 GA_ZhuoBiDun_Passive 看这个标签挡伤）和 GE_InZhuoBiDunLocomotion（举盾走路），松手播收盾动作再收掉。
-- isAttackAbility 把它算影之武装攻击招，读秒禁攻（CDL，§173.7 / §173.12）和精防硬直兜底（STG，§161 / §228）会直接 K2_CancelAbility，
-- 跳过收盾 → 怀疑这就是盾和挡伤留在身上、换了影之武装也不走的来源（游戏里没复现过）。修法：
--   ① 举盾不取消（不在这两处拦、别的招触发取消时也不连带它；举盾本身是防守，读秒里举着不伤人，对方替身读秒里本来也不放）
--   ② 兜底清理：本机 / 替身换下拙壁盾、每回合倒计时开始时，身上没在举盾却还挂着这几个 GE → 摘掉（RemoveActiveGameplayEffectBySourceEffect），记日志
SHIELD = { ABIL = { GA_ZhuoBiDun_C = true }, n = 0, LOGS = 30,
           GE = { "/PBZCombatAsset/ActorData/Players/Hun/Abilities/ShachiAbility/ZhuoBiDun/GE/GE_ZhuoBiDun_Blocker.GE_ZhuoBiDun_Blocker_C",
                  "/PBZCombatAsset/ActorData/Players/Hun/Abilities/ShachiAbility/ZhuoBiDun/GE/GE_InZhuoBiDunLocomotion.GE_InZhuoBiDunLocomotion_C",
                  "/PBZCombatAsset/ActorData/Players/Hun/Abilities/ShachiAbility/ZhuoBiDun/GE/GE_ZhuoBiDun_BlockFire.GE_ZhuoBiDun_BlockFire_C" } }
function SHIELD.is(n) return SHIELD.ABIL[n] == true end
function SHIELD.cancelable(n) return isAttackAbility(n) and not SHIELD.is(n) end     -- CDL / STG 取消时用：举盾不连带
function SHIELD.isCfg(path) return type(path) == "string" and path:find("ZhuoBiDun", 1, true) ~= nil end
-- 没在举盾却还挂着盾的 GE → 摘掉。只在事件上调（换下拙壁盾、回合倒计时），不轮询
function SHIELD.sweep(actor, why)
    if not valid(actor) then return end
    local okA, act = pcall(activeAbilities, actor)
    if okA and type(act) == "table" then
        for n in pairs(act) do if SHIELD.is(n) then return end end      -- 正举着：让它自己收
    end
    local have = G.geSet(actor)
    if not have then return end
    local gone = {}
    for _, path in ipairs(SHIELD.GE) do
        local short = path:match("/([%w_]+)%.[^/]*$")
        if have[short] and LO.removeGE(actor, path, nil) then gone[#gone + 1] = short end
    end
    if #gone == 0 then return end
    SHIELD.n = SHIELD.n + 1
    if SHIELD.n <= SHIELD.LOGS then
        out("§302 拙壁盾残留（%s，%s）：没在举盾却还挂着 %s → 已摘（第 %d 次）", why, pathOf(actor) == pathOf(getP1()) and "我" or "替身",
            table.concat(gone, " "), SHIELD.n)
    end
end
-- 本机换影之武装：发 wge= 时顺手看手上那件（LO.encodeWge 调），从拙壁盾换走就清一次
function SHIELD.watchMine(p1)
    local held = LO.heldConfig(p1, LO.slotShachi())
    if held == nil then return end
    if SHIELD.isCfg(SHIELD.mine) and not SHIELD.isCfg(held) then SHIELD.sweep(p1, "我换下拙壁盾") end
    SHIELD.mine = held
end

-- §477 拙壁盾自己盾反的诊断（11-30 用户转 IGNIZ："主机自己举盾盾反偶尔没有红色反伤特效"）。
-- 同一局两边日志对照（IGNIZ 19:51–20:02 自己盾反 10 次、我 19:55–19:57 5 次）：挡下次数 / 杀气消耗差不多，
-- 差别是 IGNIZ 挡的全是双刃、举盾中一滴血不掉；我挡的是蛇剑 / 紫冥剑 / 火铳、每下掉一点血。说明书"防御时吸收的伤害越高，
-- 冲击的威力便越强"，红色反伤波（BD_ZhuoBiDun_CounterAttack_Wave）大概看盾吸收了多少（GE_ZhuoBiDun_BlockFire 等），
-- 日志里没有这些，所以定不了是原版这样还是模组吞了吸收。只读诊断，不改行为：
--   举盾（Entry）开始记；举盾中每挨一下（杀气掉 ≥ 10 / 掉血）记谁打的、掉多少，拙壁盾相关效果（名字带 ZhuoBiDun）有变化就写；
--   盾反（SpecialAttack）那一刻写一行汇总 + 身上拙壁盾效果（份数 + 改的属性），0.6 秒后再看一次（效果被反击用掉没有）。
-- 只在 watchActor 看到"玩家1"动作 / 血量 / 杀气变化时调（事件，不轮询）；每局最多 SHDIAG.LOGS 行
SHDIAG = { ENTRY = "Hun_ShaChi_ZhuoBiDun_Entry_Montage", CTR = "Hun_ZhuoBi_SpecialAttack_01_A_Montage",
           EXIT = "Hun_ShaChi_ZhuoBiDun_Exit_Montage", LOGS = 120, n = 0, s = nil, after = nil, seq = 0 }
function SHDIAG.log(fmt, ...)
    SHDIAG.n = SHDIAG.n + 1
    if SHDIAG.n <= SHDIAG.LOGS then out(fmt, ...) end
end
-- 身上名字带 ZhuoBiDun 的效果："短名×份数"拼成一串，外加 key（比较有没有变化用）
function SHDIAG.ges(actor)
    local ok, cnt = pcall(G.geCounts, actor)
    if not ok or type(cnt) ~= "table" then return "（读不到）", "?" end
    local list = {}
    for n, c in pairs(cnt) do
        if n:find("ZhuoBiDun", 1, true) then list[#list + 1] = c > 1 and (n .. "×" .. c) or n end
    end
    table.sort(list)
    local s = #list > 0 and table.concat(list, " ") or "无"
    return s, s
end
-- 拙壁盾效果改了哪些属性（BlockFire 之类有没有带数值）
function SHDIAG.mods(actor)
    if not G.geMods then return "" end
    local ok, rows = pcall(G.geMods, actor, function(n) return n:find("ZhuoBiDun", 1, true) ~= nil end)
    if not ok or type(rows) ~= "table" or #rows == 0 then return "" end
    local parts = {}
    for _, r in ipairs(rows) do
        local m = {}
        for _, x in ipairs(r.mods or {}) do m[#m + 1] = string.format("%s op%s %s", tostring(x.a), tostring(x.op), tostring(x.v)) end
        if #m > 0 then parts[#parts + 1] = r.n .. "[" .. table.concat(m, "; ") .. "]" end
    end
    return #parts > 0 and ("；改属性 " .. table.concat(parts, " ")) or ""
end
function SHDIAG.who()
    local a = ST.lastPupAction
    if a and now() - a.at <= 3 then return a.name end
    return "?"
end
function SHDIAG.onMontage(actor, m, prev)
    local tn = now()
    if m == SHDIAG.ENTRY then
        SHDIAG.seq = SHDIAG.seq + 1
        local g, key = SHDIAG.ges(actor)
        SHDIAG.s = { t0 = tn, id = SHDIAG.seq, hits = 0, sq = 0, hp = 0, by = {}, gkey = key,
                     sq0 = attrOf(actor, "Shachi"), hp0 = hpOf(actor) }
        SHDIAG.log("§477 拙壁盾 #%d 举盾：杀气 %.0f；身上拙壁盾效果 %s", SHDIAG.seq, tonumber(SHDIAG.s.sq0) or -1, g)
    elseif m == SHDIAG.CTR and SHDIAG.s then
        local s = SHDIAG.s
        local by = {}
        for n, c in pairs(s.by) do by[#by + 1] = n .. "×" .. c end
        table.sort(by)
        local g = SHDIAG.ges(actor)
        SHDIAG.log("§477 拙壁盾 #%d 盾反（举了 %.1f 秒）：挡下 %d 下、杀气 -%.0f、掉血 -%.1f；打盾的招 %s；盾反时身上拙壁盾效果 %s%s",
            s.id, tn - s.t0, s.hits, s.sq, s.hp, #by > 0 and table.concat(by, " ") or "无", g, SHDIAG.mods(actor))
        SHDIAG.after = { t = tn + 0.6, id = s.id, actor = actor }
        SHDIAG.s = nil
    elseif SHDIAG.s and (m == SHDIAG.EXIT or (m ~= "" and not m:find("ZhuoBi", 1, true))) then
        local s = SHDIAG.s
        SHDIAG.log("§477 拙壁盾 #%d 没盾反就收了（%s，举了 %.1f 秒，挡下 %d 下、杀气 -%.0f、掉血 -%.1f）",
            s.id, m, tn - s.t0, s.hits, s.sq, s.hp)
        SHDIAG.s = nil
    end
end
-- 举盾中挨打：杀气 / 血量变化（watchActor 记日志那一刻调，d < 0）
function SHDIAG.onStat(actor, what, d)
    local s = SHDIAG.s
    if not s or d >= 0 then return end
    if what == "sq" then s.sq = s.sq - d; s.hits = s.hits + 1 else s.hp = s.hp - d end
    local w = SHDIAG.who()
    if what == "sq" then s.by[w] = (s.by[w] or 0) + 1 end
    local g, key = SHDIAG.ges(actor)
    if key ~= s.gkey then
        s.gkey = key
        SHDIAG.log("§477 拙壁盾 #%d 第 %d 下（%s，%s %.1f）后拙壁盾效果变成 %s%s", s.id, s.hits, w,
            what == "sq" and "杀气" or "血", d, g, SHDIAG.mods(actor))
    end
end
-- 盾反后 0.6 秒再看一次效果（watchActor 每次都调，只在有待办时做事）
function SHDIAG.step(actor)
    local a = SHDIAG.after
    if not a or now() < a.t then return end
    SHDIAG.after = nil
    SHDIAG.log("§477 拙壁盾 #%d 盾反后 0.6 秒：身上拙壁盾效果 %s", a.id, (SHDIAG.ges(actor)))
end

-- ------------------------------------------------------------ 11-23 举盾在对方视角撑不住（用户"对面的拿盾牌没能在本地正常显示"）
-- 日志 15:20:07 / 15:20:31 / 15:21:08：替身放出 GA_ZhuoBiDun_C，0.71 秒就播收盾 Exit、1.5–2.2 秒技能结束（盾跟着收），
-- 对方实际举了 15 / 34 秒。原因同 §140：替身没有输入组件，技能里 IsHolding 一开始就是 false。§407 兜底每 1.2 秒重播举盾动作，
-- 画面是"举一下放一下"、手里没盾，9 秒后什么都不补。
-- 做法（只补画面，不碰技能逻辑 / 判定 / 伤害）：替身一进收盾动作，就拉回收盾第一帧暂停——技能要等收盾播完才结束，
-- 盾和技能就一直留着；对方松手（rel=）/ 放了下一招 / 超过 HOLD_MAX 秒 → 继续播收盾，技能照常收掉。
-- 暂停的动作被闪避 / 受击打断、技能已经没了 → 只补姿势：重播举盾，举到位停住（盾不一定在手上，日志里写清楚）
SHIELD.HOLD_MAX, SHIELD.ENTRY_HOLD, SHIELD.RETRY, SHIELD.HLOGS = 45.0, 0.35, 1.0, 40
SHIELD.ENTRY = "Hun_ShaChi_ZhuoBiDun_Entry_Montage"
SHIELD.hold, SHIELD.hn, SHIELD.lastId = {}, 0, {}
function SHIELD.key(pup) local ok, p = pcall(pathOf, pup); return ok and p or tostring(pup) end
function SHIELD.hlog(fmt, ...)
    SHIELD.hn = SHIELD.hn + 1
    if SHIELD.hn <= SHIELD.HLOGS then out(fmt, ...) end
end
function SHIELD.isExit(m) return type(m) == "string" and m:find("ZhuoBiDun_Exit", 1, true) ~= nil end
function SHIELD.isEntry(m) return type(m) == "string" and m:find("ZhuoBiDun_Entry", 1, true) ~= nil end
function SHIELD.fighting() return (NET and NET.fighting and NET.fighting()) and true or false end
-- 替身放出对方的举盾（CHG.onFire 调）
function SHIELD.onFire(pup, e, tn)
    if not (e and e.id and SHIELD.is(e.name)) then return end
    SHIELD.hold[e.id] = { id = e.id, name = e.name, at = tn, pup = pup, entryN = 0, fight = SHIELD.fighting() }
    if SLIDE455 then SLIDE455.missKey = nil end      -- 12-09 对方用上拙壁盾了：下次开打重新找悬浮盾子弹数据
    SHIELD.hold[e.id - 300] = nil
    SHIELD.lastId[SHIELD.key(pup)] = e.id     -- 盾反 / 盾推 / 盾冲的判定窗口记在这一招上（多人房按替身分开）
    local f = CHG and CHG.fired and CHG.fired[e.id]
    if f then f.spin = nil end          -- 不走 §407 续转（它每 1.2 秒重播举盾，会和这里的暂停打架）
end
-- 对方不再举着的原因；还举着返回 nil
function SHIELD.stopWhy(h, tn)
    local secs = CHG and CHG.rel and CHG.rel[h.id]
    if secs and tn >= h.at + secs then return string.format("对方松手（按了 %.2f 秒）", secs) end
    local nf = CHG and CHG.movedOn and CHG.movedOn(h.pup, h.id, h)
    if nf then return string.format("对方放了下一招 远端#%d %s", nf.id, nf.name) end
    if tn - h.at >= SHIELD.HOLD_MAX then return string.format("举了超过 %.0f 秒", SHIELD.HOLD_MAX) end
    local fz = SHIELD.fighting()
    if fz ~= h.fight then return fz and "回合开打" or "交手结束" end      -- 回合切换不把举盾带过去
    return nil
end
-- 多人房每个对手一份 CHG（PEER.run 里驱动），这里只看当前这个替身的记录（CHG.rel / movedOn 是它那份）
function SHIELD.holdStep(tn)
    local cur = puppet()
    for id, h in pairs(SHIELD.hold) do
        if valid(h.pup) and cur ~= nil and not sameObj(h.pup, cur) then
            -- 别的对手的举盾：等驱动它那一份时再看
        elseif valid(h.pup) then
            local ok, err = pcall(SHIELD.holdOne, h, tn)
            if not ok then SHIELD.hold[id] = nil; SHIELD.hlog("举盾保持出错（远端#%d）：%s", id, tostring(err)) end
        else
            SHIELD.hold[id] = nil
        end
    end
end
function SHIELD.holdOne(h, tn)
    local pup = h.pup
    local _, _, m, pos = LAT.activeMontage(pup)
    m = m or ""
    local stop = SHIELD.stopWhy(h, tn)
    if stop then
        SHIELD.hold[h.id] = nil
        -- §439 替身按着的影武键松开（rel= 到点时 pupStep 已经松过，这里只管下一招 / 超时 / 回合切换；没按着的什么都不做）
        if INP and INP.done then INP.done(h.id, stop) end
        local resumed = false
        if h.paused and m == h.pausedM then resumed = G.montagePause(pup, false) and true or false end
        SHIELD.hlog("举盾保持：远端#%d %s，替身停了 %.2f 秒%s", h.id, stop, (h.pausedSum or 0) + (h.paused and (tn - h.pausedAt) or 0),
            h.paused and (m == h.pausedM and (resumed and "，继续播 " .. m or "，继续播失败") or ("，暂停的动作已换成 " .. (m ~= "" and m or "（没动作）"))) or "")
        return
    end
    if h.paused then
        if m ~= h.pausedM then           -- 被闪避 / 受击 / 别的动作打断
            h.paused = false
            h.pausedSum = (h.pausedSum or 0) + (tn - h.pausedAt)
            SHIELD.hlog("举盾保持：远端#%d 停住的 %s 被 %s 打断（放出后 %.2f 秒）", h.id, h.pausedM, m ~= "" and m or "（没动作）", tn - h.at)
        end
        return
    end
    if SHIELD.isExit(m) then
        -- 替身自己松手了：拉回收盾第一帧停住
        local okP = G.montageSetPos(pup, 0)
        local ok = G.montagePause(pup, true)
        local alive = LO.activeInstance and LO.activeInstance(pup, h.name) and true or false
        if ok then h.paused, h.pausedM, h.pausedAt = true, m, tn end
        SHIELD.hlog("举盾保持：远端#%d 替身进了收盾（放出后 %.2f 秒，位置 %.2f）→ 拉回第一帧%s、暂停%s；技能%s", h.id, tn - h.at,
            pos or -1, okP and "成功" or "失败", ok and "成功" or "失败", alive and "还在（盾留着）" or "已经没了")
        return
    end
    if SHIELD.isEntry(m) and h.entryAt then
        -- 只补姿势：重播的举盾动作举到位就停住
        if tn - h.entryAt >= SHIELD.ENTRY_HOLD then
            h.entryAt = nil
            local ok = G.montagePause(pup, true)
            if ok then h.paused, h.pausedM, h.pausedAt = true, m, tn end
            SHIELD.hlog("举盾保持：远端#%d 替身技能已经没了 → 重播举盾停在 %.2f（暂停%s，第 %d 次；盾可能不在手上）", h.id, pos or -1,
                ok and "成功" or "失败", h.entryN)
        end
        return
    end
    if m == "" and tn - h.at > 0.5 and tn >= (h.retryAt or 0) then
        h.retryAt = tn + SHIELD.RETRY
        -- 11-26 §458 §439 起替身按着影武键、举盾技能一直在：举到位后游戏用举盾走路姿势（GE_InZhuoBiDunLocomotion）撑着，
        -- 本来就没有蒙太奇。以前这里把"没动作"当成技能没了，重播举盾停在 0.37 → 盖掉游戏自己的举盾姿势、盾不在手上
        -- （18:39:15 / 18:40:02 / 18:40:37 三次，蓄力探针同时段技能都还在）。技能还在就不补
        if LO.activeInstance and LO.activeInstance(pup, h.name) then
            if not h.liveLogged then
                h.liveLogged = true
                SHIELD.hlog("举盾保持：远端#%d 举到位没有动作、技能还在（游戏自己的举盾姿势）→ 不补", h.id)
            end
            return
        end
        if playNamed(pup, SHIELD.ENTRY) then h.entryAt, h.entryN = tn, h.entryN + 1 end
    end
end

-- ------------------------------------------------------------ 11-23 盾反 / 盾推 / 盾冲（举盾技能里面按键出的招）
-- 这三招都是 GA_ZhuoBiDun 自己的时间线（运行时导出 PBZ_GasDump/actions_byclass.jsonl）：
--   CounterAttack(_02) 播 Hun_ZhuoBi_SpecialAttack_01_A_Montage + 判定 BD_ZhuoBiDun_CounterAttack_KnockBack（_02 = 双重反击升级，数值一样）
--   Push_F 播 Hun_ShaChi_ZhuoBiDun_Skill_01_Montage + BD_ZhuoBiDun_Push_Body_Small、BD_ZhuoBiDun_KnockBack
--   Rush_F 播 Hun_ShaChi_ZhuoBiDun_Skill_02_Montage + BD_ZhuoBiDun_Rush_Body_Small ×5、BD_ZhuoBiDun_Rush_Finish
-- 不是新技能、也不是闪避 / 受击动作，以前对方那边根本不发。现在：
--   发：举盾中动作换成这三个之一 → 走 sub=（§111 技能内动作同一个字段）
--   收：替身照播动作 + 按下面的时间用替身的举盾技能生成判定（§229.5 红光直接播同一套 G.laserEmitterSpawn），
--       每个判定开一个判定窗口（记在对方举盾那一招的编号上），伤害系数按拙壁盾（BAL.onFire）。
--   判定时间是按时间线的前摇估的（资产里没有开始时间），实测看"盾反判定"日志再调
SHIELD.BD = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/ShachiWeapon/ZhuoBiDun/"
function SHIELD.bd(n) return SHIELD.BD .. n .. "." .. n end
SHIELD.SUB = {
    Hun_ZhuoBi_SpecialAttack_01_A_Montage = { what = "盾反", bul = { { 0.30, "BD_ZhuoBiDun_CounterAttack_KnockBack" } } },
    Hun_ShaChi_ZhuoBiDun_Skill_01_Montage = { what = "盾推", bul = { { 0.18, "BD_ZhuoBiDun_Push_Body_Small" }, { 0.30, "BD_ZhuoBiDun_KnockBack" } } },
    Hun_ShaChi_ZhuoBiDun_Skill_02_Montage = { what = "盾冲", bul = { { 0.18, "BD_ZhuoBiDun_Rush_Body_Small" }, { 0.52, "BD_ZhuoBiDun_Rush_Body_Small" },
        { 0.86, "BD_ZhuoBiDun_Rush_Body_Small" }, { 1.20, "BD_ZhuoBiDun_Rush_Body_Small" }, { 1.54, "BD_ZhuoBiDun_Rush_Body_Small" },
        { 1.90, "BD_ZhuoBiDun_Rush_Finish" } } },
}
SHIELD.FWD, SHIELD.GAP, SHIELD.AIM_Z, SHIELD.SLOGS = 100.0, 40.0, 80.0, 40
SHIELD.pend, SHIELD.sn, SHIELD.subN = {}, 0, 0
function SHIELD.isSub(m) return type(m) == "string" and SHIELD.SUB[m] ~= nil end
function SHIELD.slog(fmt, ...)
    SHIELD.sn = SHIELD.sn + 1
    if SHIELD.sn <= SHIELD.SLOGS then out(fmt, ...) end
end
-- 发送方：netSend 看到我的动作换成新的一个时调；是这三招之一返回 true（调用方发 sub=）
function SHIELD.mineSub(hm, prev)
    return hm ~= prev and SHIELD.isSub(hm)
end
-- 11-24 盾反判定时间：资产 GA_ZhuoBiDun CounterAttack 的 LGAAction_DurationBulletWithDeflect PreHitPointDuration = 0.3（和 SUB 表一致），
-- 但那是从对方播动作算起；这边收到 sub= 时已经晚了一个包龄（日志"包龄中位 67–116 ms"），以前再从收到起等满 0.30 秒。
-- 现在判定提前包龄（最多 AGE_MAX），动作也往后跳同样的秒数，判定和对方屏幕上的出手对齐。没有时间戳（旧版对方）= 不补
SHIELD.AGE_MAX, SHIELD.AGE_MIN_LEAD = 0.20, 0.03
-- 收：对方 sub= 是这三招之一（NET.recvOne 调）。age = 这一包的包龄（秒，没有 = nil）
-- （SHIELD.onContact 在下面"每帧"那段前；它返回 true 时 PRED.onContact 返回 false，由 suppressLocalReact 照旧掐掉本机受击）
function SHIELD.onSub(p1, pup, sm, tn, age)
    local sc = SHIELD.SUB[sm]
    if not (sc and valid(pup)) then return end
    SHIELD.subN = SHIELD.subN + 1
    SHIELD.subAt[SHIELD.key(pup)] = tn          -- §455 对方真的出了盾反 / 盾推 / 盾冲：这段时间替身身上的同名动作是真的
    local id = SHIELD.lastId[SHIELD.key(pup)] or 0
    -- §474 11-29 客机每次盾反吃约 380（-112 ×2 + _02 -42 + 反伤波 -113）：§439 起替身举盾按着影武键、举盾技能一直在，
    --   松键后替身自己就做一套盾反（它本机挡过我的真刀），我们再生成一个 KnockBack = 双份。
    --   替身按着键、技能还在 → 先松键让替身自己来；NAT_WAIT 秒内没进盾反动作（替身本机没挡过东西）才退回生成判定
    local held = INP and INP.heldT and INP.heldT()[id]
    if sc.what == "盾反" and held and held.ok and LO.activeInstance and LO.activeInstance(pup, "GA_ZhuoBiDun_C") then
        pcall(INP.done, id, "盾反同步")
        SHIELD.nat[#SHIELD.nat + 1] = { t = tn + SHIELD.NAT_WAIT, pup = pup, sm = sm, age = age, t0 = tn, id = id, p1 = p1 }
        SHIELD.slog("盾反同步：远端#%d 替身按着键 → 松键让替身自己盾反（%.1f 秒内没动作再补判定）", id, SHIELD.NAT_WAIT)
        return
    end
    SHIELD.playSub(p1, pup, sm, tn, age, id, sc)
end
SHIELD.nat, SHIELD.NAT_WAIT = {}, 0.5
-- §474 每帧：松键后替身自己进了盾反动作 → 不再生成；到点还没有 → 照原来的路（播动作 + 排判定，包龄按已经过去的算）
function SHIELD.natStep(tn)
    local keep = {}
    for _, q in ipairs(SHIELD.nat) do
        local cur = valid(q.pup) and select(3, LAT.activeMontage(q.pup)) or nil
        if cur == q.sm then
            SHIELD.slog("盾反同步：远端#%d 替身松键 %.2f 秒后自己盾反了 → 不再生成判定（游戏自己出判定，只算一份）", q.id, tn - q.t0)
        elseif tn < q.t and valid(q.pup) then keep[#keep + 1] = q
        elseif valid(q.pup) then
            SHIELD.slog("盾反同步：远端#%d 替身松键 %.1f 秒没自己盾反（动作 %s）→ 补判定", q.id, tn - q.t0, tostring(cur))
            local sc = SHIELD.SUB[q.sm]
            if sc then pcall(SHIELD.playSub, q.p1, q.pup, q.sm, tn, 0, q.id, sc) end
        end
    end
    SHIELD.nat = keep
end
function SHIELD.playSub(p1, pup, sm, tn, age, id, sc)
    montageByName(sm, true)
    pcall(G.facePlayer, pup)
    local okP = playNamed(pup, sm)
    local lag = (type(age) == "number" and age > 0) and math.min(age, SHIELD.AGE_MAX) or 0
    if okP and lag > 0 then pcall(LAT.setPos, pup, lag) end
    local f = CHG and CHG.fired and CHG.fired[id]
    if f and f.mon then f.mon[sm] = true end
    -- 读秒里不出伤害：只播动作（多人房 / 观战照常生成，和替身放别的招一样；判定窗口 openJudge 自己看 PEER.on）
    local why = (CDL and CDL.active and CDL.active()) and "读秒里不出伤害" or nil
    if not why and BAL and BAL.onFire and BAL.onFire("GA_ZhuoBiDun_C", tn) and LO.rescale then LO.rescale(pup, tn, true) end
    if not why then
        for i, b in ipairs(sc.bul) do
            local d = math.max(SHIELD.AGE_MIN_LEAD, b[1] - lag)
            SHIELD.pend[#SHIELD.pend + 1] = { t = tn + d, bd = b[2], pup = pup, id = id, n = i, total = #sc.bul, what = sc.what, t0 = tn }
        end
    end
    SHIELD.slog("盾反同步：对方%s %s → 替身%s；%s（记在远端#%d 上；包龄 %s，判定提前 %.2f 秒）", sc.what, sm, okP and "已播" or "播放失败",
        why or string.format("排了 %d 个判定", #sc.bul), id, type(age) == "number" and string.format("%.0f ms", age * 1000) or "不知道", lag)
end
-- 到点生成判定
function SHIELD.subStep(tn)
    if #SHIELD.pend == 0 then return end
    local keep, p1 = {}, getP1()
    for _, q in ipairs(SHIELD.pend) do
        if tn < q.t then keep[#keep + 1] = q
        elseif valid(q.pup) then
            local ok, err = pcall(SHIELD.spawnOne, p1, q, tn)
            if not ok then SHIELD.slog("  盾反判定 %s 出错：%s", q.bd, tostring(err)) end
        end
    end
    SHIELD.pend = keep
end
function SHIELD.spawnOne(p1, q, tn)
    local bd = G.findOrLoad and G.findOrLoad(SHIELD.bd(q.bd)) or nil
    local okL, l = pcall(function() return q.pup:K2_GetActorLocation() end)
    local okP, pl = false, nil
    if valid(p1) then okP, pl = pcall(function() return p1:K2_GetActorLocation() end) end
    local src, srcWay = nil, "没有技能对象"
    if DIAG and DIAG.PDX then src, srcWay = DIAG.PDX.src(q.pup, "GA_ZhuoBiDun_C") end
    local at, yaw, pitch, dist = nil, yawOf(q.pup) or 0.0, 0.0, nil
    if okL and l then
        if okP and pl then
            local dx, dy = pl.X - l.X, pl.Y - l.Y
            dist = math.sqrt(dx * dx + dy * dy)
            local adv = math.min(SHIELD.FWD, math.max(0.0, dist - SHIELD.GAP))
            local ux, uy = (dist > 1e-3) and dx / dist or math.cos(math.rad(yaw)), (dist > 1e-3) and dy / dist or math.sin(math.rad(yaw))
            at = { X = l.X + ux * adv, Y = l.Y + uy * adv, Z = pl.Z + SHIELD.AIM_Z }
            yaw = math.deg(math.atan(uy, ux))
        else
            local r = math.rad(yaw)
            at = { X = l.X + math.cos(r) * SHIELD.FWD, Y = l.Y + math.sin(r) * SHIELD.FWD, Z = l.Z + SHIELD.AIM_Z }
        end
    end
    local em, how
    if bd and at then
        local okS, a, b2 = pcall(G.laserEmitterSpawn, src, q.pup, at, { Pitch = pitch, Yaw = yaw, Roll = 0.0 }, bd)
        if okS then em, how = a, b2 else how = "出错 " .. tostring(a) end
    else
        how = bd and "读不到替身位置" or "找不到判定数据"
    end
    if em and q.id > 0 then openJudge(p1, q.id, tn, "GA_ZhuoBiDun_C") end
    SHIELD.slog("  盾反判定 %s（%s 第 %d/%d 个，+%.2f 秒）：%s（%s；来源 %s；距离 %s）", q.bd, q.what, q.n, q.total, tn - q.t0,
        em and "生成了" or "没生成", tostring(how), tostring(srcWay), dist and string.format("%.0f", dist) or "?")
end
-- 11-24 我的刀在本机碰到举着盾的替身（PRED.onContact 最先问）：对方那边是盾挡住（本机 14:08:06–09 替身停在收盾帧时，
-- 我的木剑连击被预测成"对方没在格挡 → 留着本机受击"，替身一直播 Hit_*、举盾被打断、技能没了；对方本机同一段是盾挡掉、
-- 杀气 -33 / -30 …，4 秒后盾反）。对方举着盾时不留本机受击（这里返回 true → PRED.onContact 返回 false → 照旧掐掉），并让举盾保持马上重摆举盾姿势
-- （不等 RETRY）。对方真被打断时 hr= 会照常让替身播受击，不受影响
SHIELD.cn = 0
function SHIELD.holdingFor(pup)
    for _, h in pairs(SHIELD.hold) do
        if valid(h.pup) and sameObj(h.pup, pup) then return h end
    end
    return nil
end
function SHIELD.onContact(pup, tn)
    if not next(SHIELD.hold) then return false end
    local h = SHIELD.holdingFor(pup)
    if not h or SHIELD.stopWhy(h, tn) then return false end
    h.retryAt = 0
    SHIELD.cn = SHIELD.cn + 1
    if SHIELD.cn <= 20 or SHIELD.cn % 25 == 0 then
        SHIELD.hlog("举盾保持：远端#%d 我的刀在本机碰到举盾的替身 → 不留本机受击，按盾挡住处理（第 %d 次）", h.id, SHIELD.cn)
    end
    return true
end

-- §455 11.25 用户："通常防御情况下触发反击时判定会延迟的非常厉害……盾牌可以反击的瞬间多了一次伤害判定"。
-- 11-25 收方日志 14:35：对方 14:35:04 举盾、按了 9.86 秒、14:35:14 松手才盾反（sub= 到了，-314）；可我这边 14:35:06 / 19 / 30 / 59
-- 替身挡住我的木剑后自己就盾反了（判定 BD_ZhuoBiDun_CounterAttack_KnockBack -314 + 双重反击 _02 -42，前面没有任何"盾反同步"）。
-- 举盾技能 GA_ZhuoBiDun 格挡后看影武键还按没按着（IsHolding / OnRelease），替身没按着 = 格挡完马上"松手反击"。
-- 盾反由对方决定（他松手才有）：替身举盾期间，替身播着盾反动作、对方 GUARD_WIN 秒内没发过盾反 sub= → 这一帧我掉的血补回来。
-- 判法只看替身动作 + 我掉血，不读载荷（便宜）；本地 AI（NET.rai）不管（AI 不发 sub=）。net/shield_guard_off.txt 关
SHIELD.subAt, SHIELD.CTR_M, SHIELD.GUARD_WIN, SHIELD.GUARD_SEEN, SHIELD.GUARD_MIN = {}, { Hun_ZhuoBi_SpecialAttack_01_A_Montage = true }, 1.5, 1.2, 5.0
SHIELD.gn, SHIELD.GUARD_OFF = 0, (NET_DIR or "net") .. "/shield_guard_off.txt"
function SHIELD.guardOff()
    if SHIELD.guardOffC ~= nil then return SHIELD.guardOffC end
    local f = io.open(SHIELD.GUARD_OFF, "r")
    SHIELD.guardOffC = f ~= nil
    if f then f:close() end
    return SHIELD.guardOffC
end
function SHIELD.guard(p1, pup, tn)
    local hp = attrOf(p1, "Health")
    local prev = SHIELD.ghp
    SHIELD.ghp = hp
    if NET.rai or not (next(SHIELD.hold) or (SHIELD.fakeAt and tn - SHIELD.fakeAt <= SHIELD.GUARD_SEEN)) then return end
    if not valid(pup) or SHIELD.guardOff() then return end
    local key = SHIELD.key(pup)
    local sub = SHIELD.subAt[key]
    local legit = sub and tn - sub <= SHIELD.GUARD_WIN
    local okM, _, _, m = pcall(LAT.activeMontage, pup)
    if okM and SHIELD.CTR_M[m] and not legit then
        if not SHIELD.fakeAt or tn - SHIELD.fakeAt > SHIELD.GUARD_SEEN then
            SHIELD.gn = SHIELD.gn + 1
            if SHIELD.gn <= 30 then out("§455 替身自己盾反了（%s，对方没发盾反）：这一下的伤害不算", m) end
        end
        SHIELD.fakeAt = tn
    end
    if legit or not (SHIELD.fakeAt and tn - SHIELD.fakeAt <= SHIELD.GUARD_SEEN) then return end
    if type(hp) ~= "number" or type(prev) ~= "number" or hp >= prev - SHIELD.GUARD_MIN then return end
    if setAttr(p1, "Health", prev) then
        SHIELD.ghp = prev
        SHIELD.gn = SHIELD.gn + 1
        if SHIELD.gn <= 30 then out("§455 替身自己的盾反打中我 -%.0f → 补回（对方最近一次盾反 %s）", prev - hp,
            sub and string.format("%.1f 秒前", tn - sub) or "没有") end
    end
end

-- §455 11.25 用户：悬浮盾在线第二下没伤害 = 第一下把人击飞、第二下打在倒地无敌上；"请把【悬浮盾】第一击恢复到原版的效果
-- （第一段判定踉跄，第二段判定才会击飞对手）"。资产：BD_ZhuoBiDun_Slide_Small.HitStrength = Hitreact.Strength.Income.Launchback.Light
-- （打怪有韧性兜着是踉跄，打玩家直接击飞：11-25 14:27:32 第一下我播 AM_Hun_Unarmed_LaunchStart_B → LaunchEnd → Getup），
-- _Final = Launchback.Heavy。做法：交手中把 _Small 的受击强度临时改成 WANT（站着后退的踉跄档），离开交手改回原值（资产在内存里，
-- 重启游戏也会恢复）。挨打方那台的资产决定挨打反应，所以两边都要是新版。改不上（这版 UE4SS 写不了结构体字段）日志会写；
-- net/slide_stagger_off.txt 关
SLIDE455 = { PATH = SHIELD.bd("BD_ZhuoBiDun_Slide_Small"), WANT = "Hitreact.Strength.Income.Normal.Knockback.Middle",
             on = false, OFF = (NET_DIR or "net") .. "/slide_stagger_off.txt" }
function SLIDE455.tagOf(bd)
    local ok, s = pcall(function() return bd.HitStrength.TagName:ToString() end)
    return ok and type(s) == "string" and s or nil
end
function SLIDE455.setTag(bd, name)
    pcall(function() bd.HitStrength.TagName = FName(name) end)
    if SLIDE455.tagOf(bd) == name then return true, "改字段" end
    pcall(function() bd.HitStrength = { TagName = FName(name) } end)
    if SLIDE455.tagOf(bd) == name then return true, "整个结构体" end
    return false, "读回是 " .. tostring(SLIDE455.tagOf(bd))
end
-- 12-09 用户实测：每回合开打都找一次悬浮盾的子弹数据，没人带拙壁盾时它没加载，"找 → 读 → 再找"白跑 60–90 ms（开打那一帧 98 ms）。
-- 现在：两边装着的影之武装都读得到、都没有拙壁盾 → 不找；读不到（本地 AI / 旧版对方没发 edg=）照旧找，但同一场找不到只找一次
function SLIDE455.anyone()
    local mine = WBAN and WBAN.eq and WBAN.eq.s
    local theirs = WBAN and WBAN.rl and WBAN.rl.edgeban
    if type(mine) ~= "table" or type(theirs) ~= "table" then return nil end
    for _, l in ipairs({ mine, theirs }) do
        for _, id in ipairs(l) do if tostring(id):lower() == "zhuobidun" then return true end end
    end
    return false
end
function SLIDE455.sync(want)
    want = want and true or false
    if want == SLIDE455.on then return end
    SLIDE455.on = want
    if want then
        local f = io.open(SLIDE455.OFF, "r")
        if f then f:close(); return end
        local who = SLIDE455.anyone()
        if who == false then return end
        -- 找不到记下"世界 + 我装着的影之武装"：不换世界、不换装、对方没用过拙壁盾（SHIELD 收到举盾会清掉）就不再找；
        -- 本地 AI 不发 edg=（who = nil），以前按局号记、每局第一回合还要白找一次
        local mine = WBAN and WBAN.eq and WBAN.eq.s
        local mk = tostring(WORLD and WORLD.gen or "-") .. "|" .. (type(mine) == "table" and table.concat(mine, ",") or "?")
        if who == nil and SLIDE455.missKey == mk then return end      -- 确知有人带拙壁盾时照样找
        local bd = G.findOrLoad and G.findOrLoad(SLIDE455.PATH) or nil
        if not valid(bd) then
            SLIDE455.missKey = mk
            out("§455 悬浮盾第一下改踉跄：找不到 %s（这一场不再找）", SLIDE455.PATH)
            return
        end
        local orig = SLIDE455.tagOf(bd)
        if orig == nil then out("§455 悬浮盾第一下改踉跄：读不到受击强度"); return end
        if orig == SLIDE455.WANT then return end
        local ok, how = SLIDE455.setTag(bd, SLIDE455.WANT)
        if ok then SLIDE455.bd, SLIDE455.orig = bd, orig end
        out("§455 悬浮盾第一下（交手中）受击强度 %s → %s：%s（%s）", orig, SLIDE455.WANT, ok and "改上了" or "没改上", how)
    else
        local bd, orig = SLIDE455.bd, SLIDE455.orig
        SLIDE455.bd, SLIDE455.orig = nil, nil
        if orig and valid(bd) then
            local ok, how = SLIDE455.setTag(bd, orig)
            out("§455 悬浮盾第一下受击强度改回 %s：%s（%s）", orig, ok and "成功" or "失败", how)
        end
    end
end

-- 每帧（CHG.step 调）：举盾保持 + 盾反判定。都空的时候什么都不做
function SHIELD.step(tn)
    if next(SHIELD.hold) then SHIELD.holdStep(tn) end
    if #SHIELD.pend > 0 then SHIELD.subStep(tn) end
    if #SHIELD.nat > 0 then SHIELD.natStep(tn) end        -- §474
end

-- ------------------------------------------------------------ §434 泥头车【力荡四方】（处决键最后一击）在线同步
-- 11-24 两边日志（房主 IGNIZ 开车打客机）：力荡在发送方是马车技能 GA_HorseCart_Charge 里按处决键（IA_Execution 增强输入事件）
-- 出的一招：动作 AM_DriveHorseCart（升级 EnableTurnAttack）+ 判定 BulletData_TurnAttack = BD_NiTouChe_Overlap_TurnAttack，
-- 打木桩那一下 -703（普通冲撞 -469，13:41:11–12）。替身没有玩家控制器，增强输入事件根本收不到，等松手任务在
-- 1.86 秒（CanRelease）自己就下车了（收方 14:01:29 / 37 / 57 三次都是 GetOn → 1.86 秒 JumpOff，没有 DriveHorseCart），
-- 以前也不发 sub= → 收方从来没出过力荡的判定。现在：
--   发：马车里动作换成 AM_DriveHorseCart → sub=（§111 同一个字段；旧版收方不认识，忽略）
--   收：用替身的马车技能实例（没了退技能默认对象）在替身身上生成 BD_NiTouChe_Overlap_TurnAttack（同盾反 G.laserEmitterSpawn），
--       伤害记在这一招马车上（还在累加就走追加命中，不然开判定窗口）；对方下车的 rel= 晚到 KEEP 秒内先不取消替身技能
--   判定位置 / 范围是估的（原版挂在车上），实测看日志"力荡同步"
CART = { GA = "GA_HorseCart_Charge_C", MON = "AM_DriveHorseCart", KEEP = 1.2, LOGS = 30, n = 0,
         BD = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/NiTouChe/BD_NiTouChe_Overlap_TurnAttack.BD_NiTouChe_Overlap_TurnAttack" }
function CART.log(fmt, ...)
    CART.n = CART.n + 1
    if CART.n <= CART.LOGS then out(fmt, ...) end
end
function CART.isSub(m) return m == CART.MON end
CART.CART_MON, CART.CART_KEY = "ShaChi_HorseCart_Armed_Skill01_Montage", "HorseCart"
function CART.spinCart(pup, id)
    local mt = montageByName(CART.CART_MON, true)
    if not mt then CART.log("力荡同步：远端#%d 车的动作 %s 不在内存里（没播）", id, CART.CART_MON); return end
    local comp, how = nil, "没有 G.vehicleMesh"
    if G.vehicleMesh then comp, how = G.vehicleMesh(pup, CART.CART_KEY) end
    if not comp then CART.log("力荡同步：远端#%d 找不到替身的车（%s）", id, tostring(how)); return end
    local len, why = G.playOnMesh(comp, mt)
    CART.log("力荡同步：远端#%d 车播 %s → %s（车：%s）", id, CART.CART_MON,
        len and string.format("成功 %.2f 秒", len) or ("没成 " .. tostring(why)), tostring(how))
    return len
end

-- §442 力荡判定收不掉（11-25 用户"对方放完马车后身上有残留攻击判定，我靠近就被打死了，无论是否在对决里"）：
-- 收方日志 15:59:58 / 16:00:12（结算倒计时里）/ 16:03:18 / 16:04:28 / 16:05:44 都是 -1920.4，马车早结束、对方也没回报，
-- 就是 §434 在替身位置生成的 BD_NiTouChe_Overlap_TurnAttack 一直留在原地（原版判定挂在车上随车收掉，我们生成的没人收）。
-- 现在记下来：车的转圈动作时长（读不到按 1.5 秒，夹在 0.8–3 秒），到点 / 对方下车替身收技能 / 回合清场时销毁
CART.live, CART.LIFE, CART.dn = {}, 1.5, 0
function CART.lifeOf(len)
    if type(len) ~= "number" or len <= 0 then return CART.LIFE end
    return math.max(0.8, math.min(3.0, len))
end
function CART.kill(why, tn)
    for i = #CART.live, 1, -1 do
        local x = CART.live[i]
        local ok = G.destroyActor(x.e)
        CART.dn = CART.dn + 1
        if CART.dn <= 30 then
            out("力荡判定收掉：远端#%d（%s，生成后 %.2f 秒）：%s", x.id, why, (tn or now()) - x.t, ok and "成功" or "已经没了")
        end
        table.remove(CART.live, i)
    end
end
function CART.step(tn)
    for i = #CART.live, 1, -1 do
        local x = CART.live[i]
        if tn - x.t >= x.life then
            local ok = G.destroyActor(x.e)
            CART.dn = CART.dn + 1
            if CART.dn <= 30 then out("力荡判定收掉：远端#%d（到点 %.2f 秒）：%s", x.id, x.life, ok and "成功" or "已经没了") end
            table.remove(CART.live, i)
        end
    end
end
-- §460 马车一趟命中封顶（11-26 用户"马车差点秒杀对方，伤害不对"→"封顶吧"）：19:14:47–50 对方一趟车在我这边撞了 7 下
-- （每下 -374，累计 -2621，满血 3086），19:24:58–19:25:00 我一趟车在对方那边撞了 5 下（-2632）。原版开阔地一次冲撞约 3 下；
-- 多出来的是我被撞飞后车还在推（替身的车比对方晚收约 1 秒、又一路瞬移跟网络位置），每落地一次再撞一下。
-- 挨打方这边：同一个远端招号的马车最多认 RAM 下冲撞 + TURN 下力荡（力荡 = §434 生成的力荡判定还在场时的那一下，
-- 认了就把它收掉，免得打两次）；超出的把血补回去、这一下记 0。按招号记（中途换了判定窗口也接着数），30 秒没动的清掉
CARTCAP = { RAM = 3, TURN = 1, KEEP = 30.0, s = {}, n = 0 }
function CARTCAP.log(fmt, ...)
    CARTCAP.n = CARTCAP.n + 1
    if CARTCAP.n <= 40 then out(fmt, ...) end
end
function CARTCAP.state(id, tn)
    for k, v in pairs(CARTCAP.s) do if tn - v.at > CARTCAP.KEEP then CARTCAP.s[k] = nil end end
    local c = CARTCAP.s[id]
    if not c then c = { ram = 0, turn = 0 }; CARTCAP.s[id] = c end
    c.at = tn
    return c
end
-- 返回 nil = 照常算；返回 0 = 超出封顶，血已补回
function CARTCAP.fix(p1, id, name, step, hpBefore, tn)
    if name ~= CART.GA or id == nil or not hpBefore or not step or step <= 0.5 then return nil end
    local c = CARTCAP.state(id, tn)
    if c.turn < CARTCAP.TURN then
        for i, x in ipairs(CART.live) do
            if x.id == id then
                c.turn = c.turn + 1
                local ok = G.destroyActor(x.e)
                table.remove(CART.live, i)
                CARTCAP.log("§460 马车：远端#%d 这一下 -%.0f 算力荡（第 %d 下），力荡判定收掉：%s", id, step, c.turn, ok and "成功" or "已经没了")
                return nil
            end
        end
    end
    if c.ram < CARTCAP.RAM then c.ram = c.ram + 1; return nil end
    if not setAttr(p1, "Health", hpBefore) then return nil end
    c.over = (c.over or 0) + 1
    CARTCAP.log("§460 马车：远端#%d 已撞 %d 下 + 力荡 %d 下，这一下 -%.0f 超出封顶 → 补回（这趟第 %d 次）", id, c.ram, c.turn, step, c.over)
    return 0
end
-- 回合清场时清记录
function CARTCAP.reset() CARTCAP.s = {} end

-- 发送方：动作刚换成 AM_DriveHorseCart（只有马车里会播）
function CART.mineSub(hm, prev) return hm ~= prev and hm == CART.MON end
-- 收：对方 sub=AM_DriveHorseCart
function CART.onSub(p1, pup, sm, tn)
    if not valid(pup) then return end
    local id, f
    for fid, ff in pairs(CHG and CHG.fired or {}) do
        if ff.name == CART.GA and (not id or fid > id) then id, f = fid, ff end
    end
    if not id then CART.log("力荡同步：对方 %s，但这边没有在开的马车（没生成判定）", sm); return end
    f.turnAt = tn                         -- CHG.vehicleOff 等 KEEP 秒再取消替身技能（判定的来源技能还要用）
    if f.mon then f.mon[sm] = true end
    -- §437 替身照播力荡动作（以前只生成判定，替身没动作）；读秒里也播，只是不出伤害
    montageByName(sm, true)
    local okM = playNamed(pup, sm)
    if not okM then CART.log("力荡同步：远端#%d 替身播 %s 没成", id, sm) end
    -- §441 力荡四方的转圈是车自己的动作 ShaChi_HorseCart_Armed_Skill01_Montage（骨架 HorseCart_Skeleton，马车技能引用），
    -- AM_DriveHorseCart 只是人的驾车姿势（替身本来就在播）→ 11-25 收方 8 次判定都生成了、对方看着没转。给替身的车也播一遍
    local spinLen = CART.spinCart(pup, id)
    if CDL and CDL.active and CDL.active() then CART.log("力荡同步：远端#%d 读秒里不出伤害", id); return end
    if BAL and BAL.onFire and BAL.onFire(CART.GA, tn) and LO.rescale then LO.rescale(pup, tn, true) end
    local bd = G.findOrLoad and G.findOrLoad(CART.BD) or nil
    local src, srcWay = nil, "没有技能对象"
    if DIAG and DIAG.PDX then src, srcWay = DIAG.PDX.src(pup, CART.GA) end
    local okL, l = pcall(function() return pup:K2_GetActorLocation() end)
    local em, how
    if bd and okL and l then
        local okS, a, b2 = pcall(G.laserEmitterSpawn, src, pup, { X = l.X, Y = l.Y, Z = l.Z }, { Pitch = 0.0, Yaw = yawOf(pup) or 0.0, Roll = 0.0 }, bd)
        if okS then em, how = a, b2 else how = "出错 " .. tostring(a) end
    else
        how = bd and "读不到替身位置" or "找不到判定数据"
    end
    local add = NET.lastHit and NET.lastHit.r and NET.lastHit.r.atk == id
    if em and not add then openJudge(p1, id, tn, CART.GA) end
    if em then CART.live[#CART.live + 1] = { e = em, id = id, t = tn, life = CART.lifeOf(spinLen) } end   -- §442 到点收掉
    local dist
    if valid(p1) and okL and l then
        local okP, pl = pcall(function() return p1:K2_GetActorLocation() end)
        if okP and pl then dist = math.sqrt((pl.X - l.X) ^ 2 + (pl.Y - l.Y) ^ 2) end
    end
    CART.log("力荡同步：远端#%d 对方 %s → %s（%s；来源 %s；离我 %s 厘米；%s）", id, sm, em and "生成了力荡判定" or "没生成",
        tostring(how), tostring(srcWay), dist and string.format("%.0f", dist) or "?", add and "接着这一招追加" or "开判定窗口")
end

-- ------------------------------------------------------------ §430 幻术琵琶【破阵曲】（GA_Hun_Lute_SKill）在线同步
-- 11.23 用户反馈："幻术琵琶全部攻击在线模式下会有极高的延迟判定和不同步的问题，【破阵曲】尤其明显"。
-- 资产（_tools/gasgraph/按住松手招_全表.csv）：GA_Hun_Lute_SKill 是 OnRelease 型（等松手任务），三段动作
--   Start（按下）→ Loop（按住：循环里隔一阵打一发 BD_Hun_Lute_Skill_Red_01(_E)，同时持续扣杀气）→ End（松手：BulletData_Hun_Lute_SKill_01–04 那一轮）。
--   技能放出来后一段时间内（11-24 实测 12 秒）再按影武键 = 同一个技能里再来一轮 Start → End，不是新技能、没有新的 ev=。
-- 11-24 14:15–14:16 两边日志（本机客机发，IGNIZ 房主收）：发送方每轮都是点按（Start → End，没进 Loop），一个技能里点 2–5 轮；
--   收方替身没有输入组件、等松手任务永远等不到 → 自己 Start → Loop 一直循环到技能超时（远端#241：Loop 6 秒，多打两发 Red 各 -71，
--   杀气每 0.4 秒 -52；这两发已经出了判定窗口，没人知道）；后面几轮点按根本没发过去（只有第一轮的 ev=）。
--   §407 续转在对方松手时只在"自己补过 Loop"的情况下补收招，替身自己进的 Loop 不管。
-- 现在：
--   发：破阵曲三段任何一段开始 → sub=<次数>:<动作名>-<这一招的招式号>（§111 同一个字段；旧版收方不认识这个名字，忽略）
--   收：照对方的段播。第一轮的 Start 替身放技能时自己会播，不重播；第二轮起每个 Start 照播并开一个判定窗口（记在这一招的编号上），
--       End 来时这一招没有开着的窗口也开一个。替身自己进了 Loop、对方并不在 Loop（最近一段是 End，或者第一轮对方已经松手 rel=）
--       → 马上播 End。§407 续转不再管这一招（CHG.SPIN_SKIP）。对方旧版（不发段）只靠 rel= 停自循环。
--   §440 11-25 15:37 对决：对方按 6.30 秒松手，替身一直循环到 14 秒后倒计时才收、多打 8 发各 -214 把我打死。两个原因：
--     ① 发送方 Start / End 的招式号是 0（Start 时这一招还没发 ev=，End 时"我"那条已松手收掉）→ 收方把 0 当真编号、找不到招 → End 不播；
--     ② 对方 Loop 段到了（r.seg = "Loop"），rel= 到时 LUTE.step 只认"最近一段是 Start / 没段"才停 → 不停。
--     现在：发送方 Loop / End 没号时用最近一次的号；收方 Loop / End 的 0 号当没带号（取替身最近那次破阵曲），Start 的 0 号照旧不猜；
--     第一轮 rel= 到点不管最近一段是 Start 还是 Loop 都收；播了 End 1.5 秒后替身又回到 Loop → 直接取消这一招
--   日志关键字"§430 破阵曲"
LUTE = { GA = "GA_Hun_Lute_SKill_C",
         START = "Hun_ShaChi_Lute_Skill_01_Start_Montage", LOOP = "Hun_ShaChi_Lute_Skill_01_Loop_Montage",
         ENDM = "Hun_ShaChi_Lute_Skill_01_End_Montage", MAX_AGE = 15.0, LOGS = 80, n = 0 }
LUTE.SEG = { [LUTE.START] = "Start", [LUTE.LOOP] = "Loop", [LUTE.ENDM] = "End" }
function LUTE.log(fmt, ...)
    LUTE.n = LUTE.n + 1
    if LUTE.n <= LUTE.LOGS then out(fmt, ...) end
end
-- §407 续转别管破阵曲（base_charge 载入后调一次；替身驱动时也补一次，多人房按对手各一份 CHG）
function LUTE.skipSpin()
    if CHG and CHG.SPIN_SKIP and not CHG.SPIN_SKIP[LUTE.GA] then CHG.SPIN_SKIP[LUTE.GA] = true end
end
-- sub= 里的名字："<动作名>" 或 "<动作名>-<招式号>"。返回 段名, 动作名, 招式号（不是破阵曲的段 → nil）
function LUTE.parse(sm)
    if type(sm) ~= "string" then return nil end
    local mon, rid = sm:match("^([%w_]+)%-(%d+)$")
    mon = mon or sm
    local seg = LUTE.SEG[mon]
    if not seg then return nil end
    return seg, mon, tonumber(rid)
end
function LUTE.isSub(sm) return LUTE.parse(sm) ~= nil end
-- 发送方：我这一招的招式号（CHG.list 里"我"的那条；大招压着还没发时没有 → 0）
function LUTE.myId()
    local best, at = nil, nil
    for _, w in ipairs((CHG and CHG.list) or {}) do
        if w.who == "我" and w.name == LUTE.GA and w.id and (not at or w.at > at) then best, at = w.id, w.at end
    end
    return best or 0
end
-- 发送方：netSend 看到我的动作换成新的一个时调；是破阵曲的段 → 返回要发的 sub 名字（调用方发 sub=），否则 nil
function LUTE.mineSub(hm, prev)
    if hm == prev or not LUTE.SEG[hm or ""] then return nil end
    local id = LUTE.myId()
    if id ~= 0 then LUTE.lastId, LUTE.lastAt = id, now()
    elseif hm ~= LUTE.START and LUTE.lastId and now() - LUTE.lastAt <= LUTE.MAX_AGE then id = LUTE.lastId end   -- §440 ①
    LUTE.log("§430 破阵曲：我 %s（#%d）→ 发给对方", LUTE.SEG[hm], id)
    return hm .. "-" .. id
end
-- 收方每一招的记录（放在 CHG 上：观战 / 多人房按对手各一份）
function LUTE.rec(id)
    CHG.luteR = CHG.luteR or {}
    local r = CHG.luteR[id]
    if not r then r = { starts = 0, round = 1 }; CHG.luteR[id] = r end
    return r
end
function LUTE.judgeOpen(id)
    for _, j in ipairs(NET.judges or {}) do if j.id == id then return true end end
    return false
end
-- 收：对方 sub= 是破阵曲的一段（NET.recvOne 调）
function LUTE.onSub(p1, pup, sm, tn)
    LUTE.skipSpin()
    local seg, mon, rid = LUTE.parse(sm)
    if not (seg and valid(pup)) then return end
    if rid == 0 then                          -- §440 ① 发送方当时没号：Start 不猜（可能是新的一招），Loop / End 取最近那次
        if seg == "Start" then
            LUTE.log("§430 破阵曲：对方 Start 没带招式号 → 放的时候自己会播")
            return
        end
        rid = nil
    end
    local f = rid and CHG.fired and CHG.fired[rid]
    if not rid then          -- 没带招式号：取替身最近放的那一次破阵曲
        for id, x in pairs(CHG.fired or {}) do if x.name == LUTE.GA and (not rid or id > rid) then rid, f = id, x end end
    end
    if not f or f.name ~= LUTE.GA then
        -- 第一轮的 Start 可能比替身放这一招还早到：替身放技能自己会播，不用管；别的段等不到这一招就算了
        LUTE.log("§430 破阵曲：对方 %s（远端#%s），替身还没放这一招 → %s", seg, tostring(rid), seg == "Start" and "放的时候自己会播" or "不播")
        if seg == "Start" and rid then LUTE.rec(rid).starts = 1 end
        return
    end
    if tn - f.at > LUTE.MAX_AGE then
        LUTE.log("§430 破阵曲：对方 %s（远端#%d），这一招放出 %.1f 秒了 → 不播", seg, rid, tn - f.at)
        return
    end
    local r = LUTE.rec(rid)
    local cur = montageOf(pup) or ""
    local play, why = true, nil
    if seg == "Start" then
        r.starts = r.starts + 1
        if r.starts == 1 then play, why = false, "第一轮，替身放技能时自己播"
        else r.round = r.round + 1 end
    elseif seg == "Loop" and cur == LUTE.LOOP then play, why = false, "替身已经在循环"
    elseif seg == "End" and cur == LUTE.ENDM and r.selfEnd == r.round then play, why = false, "替身刚收过招"
    end
    r.seg, r.segAt = seg, tn
    local okP
    if play then
        montageByName(mon, true)
        pcall(G.facePlayer, pup)
        okP = playNamed(pup, mon)
        if f.mon then f.mon[mon] = true end
        if mon == LUTE.ENDM then f.luteEnd = true end      -- §479 模组自己播的收招
        -- §479 只播收招动作出不了松手那一轮（11-30 #270：End 后一发 SKill_01–04 都没有，反而又打了 2 发循环弹）。
        --   技能自己按 CanRelease 走松手（#272 留着 true 就直接松手），对方收招时给替身这次的技能写 true，让它自己出松手那一轮
        if seg == "End" and G.LO and G.LO.instSet then
            local okS, nW, why = pcall(G.LO.instSet, pup, LUTE.GA, { CanRelease = true })
            LUTE.log("§479 破阵曲：远端#%d 对方收招 → 替身技能置可松手（%s）", rid, okS and tostring(why) or ("出错 " .. tostring(nW)))
        end
        if okP and seg == "End" then
            -- §465（用户 11-29 破阵曲延迟 / 不同步）：对方收招 = 替身也算收过招（§440"收招后又回到循环 → 取消"也管这条路），
            -- End 这一轮仍按影武系数算（以前松手后几下从 -93 掉成 -55）
            r.selfEnd, r.selfAt = r.round, tn
            if ST then ST.pupEdgeAt = tn end
        end
    end
    -- 判定窗口：第二轮起的 Start；End 时这一招没有开着的窗口（按住久了第一轮的窗口早过了）
    local opened = false
    if p1 and ((seg == "Start" and r.starts > 1) or (seg == "End" and not LUTE.judgeOpen(rid))) then
        openJudge(p1, rid, tn, LUTE.GA)
        opened = true
    end
    LUTE.log("§430 破阵曲：对方第 %d 轮 %s（远端#%d，放出 %.2f 秒）→ 替身%s%s（替身原来 %s）", r.round, seg, rid, tn - f.at,
        play and (okP and "已播" or "播放失败") or ("不播：" .. tostring(why)), opened and "，开判定窗口" or "", cur ~= "" and cur or "没动作")
end
-- 每帧（替身驱动里调）：替身自己进了 Loop、对方不在 Loop → 收招
function LUTE.step(pup, tn)
    if not (CHG and CHG.fired and next(CHG.fired)) then return end
    LUTE.skipSpin()
    local cur
    for id, f in pairs(CHG.fired) do
        if f.name == LUTE.GA and tn - f.at <= LUTE.MAX_AGE then
            cur = cur or (valid(pup) and montageOf(pup)) or ""
            LUTE.endFirst(pup, id, f, cur, tn)          -- §449 替身一放就进收招 → 收完重放
            local r = LUTE.rec(id)
            -- §471 硬上限：对方松手（rel=）后过了收招时长 + 0.5 秒替身还挂着这一招 → 取消，不依赖收没收到 End
            -- （11-29 20:14 远端#516：对方按 8 秒松手、替身"播收招失败"后一直挂着 25 秒，又打出 7 下 -214）
            local rs = CHG.rel and CHG.rel[id]
            if rs and not r.cancelled and tn > f.at + rs + LUTE.END_TAIL + 0.5 then
                r.cancelled, r.tailCut = true, true
                local okC, gone = pcall(G.cancelAbilities, pup, function(n) return n == LUTE.GA end)
                if okC and gone and gone ~= 0 then
                    LUTE.log("§471 破阵曲：远端#%d 对方按 %.2f 秒松手，过了 %.1f 秒替身还在放 → 取消这一招（%s）", id, rs, tn - f.at - rs, tostring(gone))
                end
            end
            -- §465 对方收招超过 2.5 秒（End 本身约 2.2 秒）替身这一招还挂着 → 取消，松手后别再出几秒判定
            if r.seg == "End" and r.segAt and tn - r.segAt > LUTE.END_TAIL and not r.tailCut and not r.cancelled then
                r.tailCut, r.cancelled = true, true
                local okC, gone = pcall(G.cancelAbilities, pup, function(n) return n == LUTE.GA end)
                if okC and gone and gone ~= 0 then
                    LUTE.log("§465 破阵曲：远端#%d 对方收招 %.1f 秒了替身还在放 → 取消这一招（%s）", id, tn - r.segAt, tostring(gone))
                end
            end
            -- §479 以前这里 return 掉整个函数：MAX_AGE 内有两次破阵曲时，后面那次可能整帧都检查不到 → 只跳过这一招
            if cur ~= LUTE.LOOP then goto nextLute end
            if r.selfEnd == r.round and r.selfAt and tn - r.selfAt > 1.5 and not r.cancelled then    -- §440 播了 End 又回到循环
                r.cancelled = true
                local okC, gone = pcall(G.cancelAbilities, pup, function(n) return n == LUTE.GA end)
                LUTE.log("§430 破阵曲：远端#%d 播了收招 %.1f 秒后替身又回到循环 → 取消这一招（%s）", id, tn - r.selfAt,
                    okC and tostring(gone) or ("出错 " .. tostring(gone)))
                goto nextLute
            end
            local secs = CHG.rel and CHG.rel[id]
            local stop
            if r.seg == "End" then stop = "对方这一轮已经收招"
            elseif r.round == 1 and secs and tn >= f.at + secs then      -- §440 ② 最近一段是 Loop 也算
                stop = string.format("对方按了 %.2f 秒就松手（替身自己进了循环）", secs)
            end
            if stop and r.selfEnd ~= r.round then
                r.selfEnd, r.selfAt = r.round, tn
                montageByName(LUTE.ENDM, true)          -- §471 收招动作没加载时第一次播会失败（11-29 20:14:22）
                local ok = playNamed(pup, LUTE.ENDM)
                if f.mon then f.mon[LUTE.ENDM] = true end
                f.luteEnd = true                        -- §479
                LUTE.log("§430 破阵曲：远端#%d 第 %d 轮 %s → 替身停循环、播收招 %s（放出 %.2f 秒）", id, r.round, stop,
                    ok and "成功" or "失败", tn - f.at)
            end
        end
        ::nextLute::
    end
end

-- §449 破阵曲少打（11-25 15:38:06 远端#211 / 15:41:20 远端#350）：对方按住 8.03 秒，替身 GA_Hun_Lute_SKill_C 一放出来
--   动作就是 Hun_ShaChi_Lute_Skill_01_End_Montage（蓄力探针 #10 / #14："0.00 …End… 2.17 -GA"），2.2 秒就自己收完、Loop 一发没打。
--   两次的上一次破阵曲都是没走收招就被掐掉的：#204 被 §364 倒计时取消（15:37:45）、#348 被"对方被打断：替身停招"切掉（15:41:18）；
--   走完收招的那几次（#211 之后的 #348、11-23 / 11-24 全部）下一次都是正常的 Start → Loop。§440"播了 End 又回到循环 → 取消"
--   同样是没走收招就掐掉。推断技能（每个角色一个实例）里松手类的状态没清，下一次放直接走收招；实例变量放之前读一次记日志（LUTE.preFire）。
-- 做法：替身放出 EF_WIN 秒内自己进了收招（不是我们播的、对方这一招也没发 End）→ 记下；等这次收完（技能没了），对方还没松手
--   （没 rel=、最近一段不是 End）就重放一次这一招（走完收招后再放是正常的），每招最多一次；EF_WAIT 秒还没收完就算了。
--   日志关键字"§449 破阵曲"
LUTE.EF_WIN, LUTE.EF_WAIT, LUTE.EF_POLL = 0.5, 4.0, 0.1
LUTE.END_TAIL = 2.5
-- §465（用户 11-29 破阵曲"延迟判定"）：以前等这次收招播完（约 2.2 秒）再重放、重放后还要再播 0.8 秒 Start，
--   第一发循环判定晚 3 秒多。改成认出来当场取消（每招只试一次），下一拍（0.1 秒）技能没了就重放；
--   重放时对方已经在循环 → 直接播循环段，跳过 Start。取消没成（技能还在）照旧等收完
LUTE.VARS = { "AlreadyRelease", "CanRelease", "BulletDuration" }
LUTE.preN = 0
-- 放之前（AIR.fire）：只读，实例变量记日志（前 12 次）
function LUTE.preFire(p1, pup, e, tn)
    if e.name ~= LUTE.GA then return end
    LUTE.p1 = p1                                  -- 重放时开判定窗口用
    -- §479 11-30 17:52:50 远端#272：上一次（#270）被 §465 取消、没走完收招，放之前读到 CanRelease=true →
    --   替身一放出来就是收招、当场打出松手那一轮（-77 / -154，对方才刚按下），之后 7 秒循环一发没有 = 伤害提前、画面不同步。
    --   放之前把松手类状态写回 false（技能实例每个角色一个，放过后一直在）
    if G.LO and G.LO.instSet then
        local okS, nW, why = pcall(G.LO.instSet, pup, LUTE.GA, { CanRelease = false, AlreadyRelease = false })
        if okS and nW and nW > 0 or not okS then
            LUTE.log("§479 破阵曲：远端#%d 放之前替身的技能还留着松手状态 → 复位（%s）", e.id or -1, okS and tostring(why) or ("出错 " .. tostring(nW)))
        end
    end
    if LUTE.preN >= 12 then return end
    LUTE.preN = LUTE.preN + 1
    local s = (G.LO and G.LO.instVars) and G.LO.instVars(pup, LUTE.GA, LUTE.VARS) or "（没有读实例的函数）"
    LUTE.log("§449 破阵曲：远端#%d 放之前替身的技能实例：%s；替身动作 %s", e.id or -1, tostring(s), tostring(montageOf(pup) or "无"))
end
function LUTE.endFirst(pup, id, f, cur, tn)
    local r = LUTE.rec(id)
    if r.ef == nil then
        if tn - f.at > LUTE.EF_WIN then r.ef = false; return end
        -- §479 以前看 f.mon[ENDM]，但 CHG.step 同一帧先把替身自己播的动作也记进 f.mon → 这条永远不成立（11-30 #272 没触发）；
        --   改看"模组自己播过收招"的标记 f.luteEnd
        if cur == LUTE.ENDM and not f.luteEnd and r.seg ~= "End" and not r.selfEnd then
            r.ef = { at = tn, nextT = tn + LUTE.EF_POLL }
            local okC, gone = pcall(G.cancelAbilities, pup, function(n) return n == LUTE.GA end)     -- §465 当场取消，不等收完
            LUTE.log("§449 破阵曲：远端#%d 替身放出 %.2f 秒就自己进了收招（对方最近一段 %s、%s）→ 当场取消（%s），对方还按着就重放", id,
                tn - f.at, tostring(r.seg or "没收到"), (CHG.rel and CHG.rel[id]) and "已松手" or "没松手",
                okC and tostring(gone) or ("出错 " .. tostring(gone)))
        end
        return
    end
    if not r.ef or r.ef.done or tn < r.ef.nextT then return end
    r.ef.nextT = tn + LUTE.EF_POLL
    local why
    if r.seg == "End" then why = "对方这一轮已经收招"
    elseif CHG.rel and CHG.rel[id] then why = string.format("对方按了 %.2f 秒已经松手", CHG.rel[id])
    elseif tn - r.ef.at > LUTE.EF_WAIT then why = "等了太久还没收完"
    elseif tn - f.at > LUTE.MAX_AGE then why = "这一招太久了" end
    if not why then
        local okA, act = pcall(G.activeAbilities, pup)
        if okA and type(act) == "table" and act[LUTE.GA] then return end      -- 还在收招
        if not okA then why = "读不到替身技能" end
    end
    r.ef.done = true
    if why then
        LUTE.log("§449 破阵曲：远端#%d %s → 不重放", id, why)
        return
    end
    local okF, ok = pcall(RECM.activateOnPuppet, pup, LUTE.GA, NET.sub or {}, "§449 重放 远端#" .. id)
    r.refiredAt = tn
    if okF and ok and LUTE.p1 and not LUTE.judgeOpen(id) then openJudge(LUTE.p1, id, tn, LUTE.GA) end   -- 重放的 Loop 照常判定
    if okF and ok and r.seg == "Loop" then          -- §465 对方已经在循环：跳过 Start 直接播循环段
        montageByName(LUTE.LOOP, true)
        local okL = playNamed(pup, LUTE.LOOP)
        if f.mon then f.mon[LUTE.LOOP] = true end
        LUTE.log("§465 破阵曲：远端#%d 重放后对方已在循环 → 直接播循环段 %s", id, okL and "成功" or "失败")
    end
    LUTE.log("§449 破阵曲：远端#%d 替身的收招走完了（放出 %.2f 秒）、对方还按着 → 重放这一招 %s", id, tn - f.at,
        (okF and ok) and "成功" or ("失败 " .. tostring(ok)))
end

-- ============================================================ §448 幻术琵琶【移商换羽 / 转轴拨弦】（GA_Lute_Dash）诊断（只读）
-- 资产：每个方向一对音刃——蓝 BD_GA_Hun_Lute_Dash_<F/B/L/R>_01(_E)（只有真杀气 5.28 / 5.81、扣血 0）+ 红 BD_Hun_Lute_Dash_<…>_Red_01(_E)
--   （元素 + 真伤 6.6 / 7.26）。在线：蓝的每次都中（受击 + 杀气 -160～-215），红的时有时无——
--   挨打方 11-24 14:46 #1043 红中 -268，#1045 / #1047（隔 3 / 5 秒）只有蓝；发送方 14:49 #603 / 14:52 #632 回报 -206，
--   紧跟着的 #605 / #634 / #635 / #636 都只扣杀气（§431 起记中招 -0）。像是一串里只有第一下出红，原因没查清（替身没出红 /
--   本来就有内置间隔 / 红的被别的挡掉都有可能）。这里两边各记一次：发送方我放这招（动作 Hun_ShaChi_Lute_Dash_*）、
--   挨打方替身放出来以后 AT 秒各扫一次子弹（FindAllOf，一招 3 次），看红 / 蓝音刃到底生成了没有。日志关键字"§448 移商换羽"
LDASH = { GA = "GA_Lute_Dash_C", AT = { 0.35, 0.7, 1.1 }, LOGS = 60, n = 0, pend = nil }
function LDASH.isMon(m) return type(m) == "string" and m:find("^Hun_ShaChi_Lute_Dash") ~= nil end
function LDASH.start(who, actor, tn, tag)
    if LDASH.n >= LDASH.LOGS or not valid(actor) then return end
    LDASH.pend = { who = who, actor = actor, at = tn, k = 1, tag = tag }
end
function LDASH.step(tn)
    local p = LDASH.pend
    if not p or tn - p.at < LDASH.AT[p.k] then return end
    if p.k >= #LDASH.AT then LDASH.pend = nil else p.k = p.k + 1 end
    if not valid(p.actor) then LDASH.pend = nil; return end
    LDASH.n = LDASH.n + 1
    local s = G.bulletScan and G.bulletScan(function(o) if sameObj(o, p.actor) then return p.who end end) or "（没有扫子弹的函数）"
    local mine = {}
    for item in tostring(s):gmatch("%S+") do if item:find(p.who .. ":", 1, true) == 1 then mine[#mine + 1] = item end end
    out("§448 移商换羽 %s %s +%.2f 秒：%s 的子弹 %s", p.who, tostring(p.tag), tn - p.at, p.who, #mine > 0 and table.concat(mine, " ") or "没有")
end

-- §479 移商换羽的红色音刃（用户 11-30"闪避后触影武没有伤害判定"）：蓝音刃扣血倍率 0、只扣杀气，伤害全在红音刃
--   BD_Hun_Lute_Dash_<F/B/L/R>_Red_01(_E)。11-30 房主本机前两次闪避都出了红的（Energy_Red_Evolution），我这边替身三次只有蓝的——
--   出不出红看攻击方身上的状态（资产里红 / 蓝各带 WeaponUpgrade.Lute.RedBullet / BlueBullet，条件没查清），替身没有。
--   发：我放这招后 SCAN 秒内扫一次自己名下在飞的子弹，有红的 → ldr=<次数>:<子弹数据名>；
--   收：替身这次没出红的 → 用替身的 GA_Lute_Dash_C 实例按同一份子弹数据补一发（照 §446 火铳补子弹）
LDR = { GA = "GA_Lute_Dash_C", DIR = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/ShaChiWeapon/Lute/",
        SCAN = { 0.25, 0.5, 0.8 }, FRESH = 2.0, outN = 0, inN = nil, n = 0, LOGS = 40 }
function LDR.log(fmt, ...) LDR.n = LDR.n + 1; if LDR.n <= LDR.LOGS then out(fmt, ...) end end
function LDR.reds(actor)          -- actor 名下在飞的红音刃：{ 数据名 = true }
    local r, any = {}, false
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and rawProp(b, "BulletStatus") == 2 and sameObj(rawProp(b, "BulletOwnerAvatar"), actor) then
            local d = SHOT.dataName(b) or ""
            if d:find("^BD_Hun_Lute_Dash_%u_Red_01") then r[d] = true; any = true end
        end
    end
    return any and r or nil
end
-- 发送方：每帧（netSend）
function LDR.mine(p1, hm, prev, tn)
    if hm ~= prev and LDASH.isMon(hm) then LDR.chk = { at = tn, k = 1 } end
    local c = LDR.chk
    if not c or tn - c.at < LDR.SCAN[c.k] then return end
    local reds = LDR.reds(p1)
    if reds then
        local bd = next(reds)
        LDR.outN, LDR.outBd, LDR.outAt, LDR.chk = LDR.outN + 1, bd, tn, nil
        LDR.log("§479 移商换羽：我这次出了红音刃 %s（+%.2f 秒）→ 发给对方 ldr=%d", bd, tn - c.at, LDR.outN)
    elseif c.k >= #LDR.SCAN then LDR.chk = nil
    else c.k = c.k + 1 end
end
function LDR.wire(tn)
    if LDR.outN == 0 or tn - (LDR.outAt or -100) > LDR.FRESH then return "" end
    return string.format("ldr=%d:%s\n", LDR.outN, LDR.outBd)
end
-- 收：对方状态包
function LDR.recv(v, tn)
    local n, bd = (v or ""):match("^(%d+):(BD_Hun_Lute_Dash_%u_Red_01[_E]*)$")
    n = tonumber(n)
    if not n then return end
    if n == LDR.inN then return end          -- 同一次（发送方 FRESH 秒内每包都带）；只在出红后 FRESH 秒内发，第一次收到也是新的
    LDR.inN = n
    LDR.pend = { bd = bd, at = tn }
end
-- 收：替身驱动里每帧
function LDR.step(pup, tn)
    local p = LDR.pend
    if not p then return end
    LDR.pend = nil
    if not valid(pup) or REP.on then return end
    if LDR.reds(pup) then LDR.log("§479 移商换羽：对方出了红音刃 %s，替身自己也出了 → 不补", p.bd); return end
    local inst = (G.LO and G.LO.anyInstance) and G.LO.anyInstance(pup, LDR.GA) or nil
    if not inst then LDR.log("§479 移商换羽：对方出了红音刃 %s，替身没有 %s 的实例 → 补不了", p.bd, LDR.GA); return end
    local bd, how = SHOT.bd({ dir = LDR.DIR, tiers = { One = p.bd } }, "One")
    if not bd then LDR.log("§479 移商换羽：子弹数据 %s", tostring(how)); return end
    local loc = try("ldr loc", function() return pup:K2_GetActorLocation() end)
    if not loc then return end
    local rot = SHOT.aim(loc, tn)
    local tc = LO.targetingComp and LO.targetingComp(pup)      -- 音刃按锁定目标找人：同火铳补子弹
    if tc then ZMX.tcLock(tc); if not NET.rlk then ZMX.tcUnlockAt = math.max(ZMX.tcUnlockAt or 0, tn + 3.0) end end
    local e, info = G.laserEmitterSpawn(inst, pup, loc, rot, bd)
    LDR.log("§479 移商换羽：对方出了红音刃、替身没出 → 补一发 %s：%s（%s）", p.bd, e and G.emitterInfo(e) or "没生成", tostring(info))
end

-- §479.1 偃月刀大招提前收招 = 松开后再按一次大招键（11-30 双开实测：按住 1.2 / 3 秒松开都等到自然 5 秒；
--   点一下、1.5 秒后再点一下 → 1.77 秒进 End）。资产 GA_Hun_YanYueDao_C：OnTick 里 IsHolding(IA_CombatArt) + FirstRelease → ToEnd。
--   §479 只同步了按下 / 松手（rel=），第二次按下替身看不到 → 对方只看到自然收招（−1095 照样落，但晚 5–6 秒）。
--   发：我放这招后 EARLY 秒内就进了 End（自然收招约 6 秒）= 我又按了一次 → yye=<次数>（FRESH 秒内每包都带）；
--   收：替身这招还在放 → 替身输入组件再按住 IA_CombatArt / _Hold HOLD 秒，技能自己的 OnTick 看到"松开后又按"走收招
YYE = { GA = "GA_Hun_YanYueDao_C_C", ENDM = "Hun_YanYueDao_Skill_03_End_Montage", EARLY = 4.5, FRESH = 2.0, HOLD = 0.3,
        KEYS = { "/PBZInput/InputActions/IA_CombatArt_Hold.IA_CombatArt_Hold", "/PBZInput/InputActions/IA_CombatArt.IA_CombatArt" },
        outN = 0, inN = nil, n = 0, LOGS = 30 }
function YYE.log(fmt, ...) YYE.n = YYE.n + 1; if YYE.n <= YYE.LOGS then out(fmt, ...) end end
-- 发送方：每帧（netSend）
function YYE.mine(act, hm, prev, tn)
    if not act[YYE.GA] then YYE.startAt = nil; return end
    YYE.startAt = YYE.startAt or tn
    if hm ~= prev and hm == YYE.ENDM then
        local el = tn - YYE.startAt
        if el < YYE.EARLY then
            YYE.outN, YYE.outAt = YYE.outN + 1, tn
            YYE.log("§479.1 偃月刀大招：我放出 %.2f 秒就收招（又按了一次大招键）→ 发给对方 yye=%d", el, YYE.outN)
        end
    end
end
function YYE.wire(tn)
    if YYE.outN == 0 or tn - (YYE.outAt or -100) > YYE.FRESH then return "" end
    return string.format("yye=%d\n", YYE.outN)
end
-- 收：对方状态包
function YYE.recv(v, tn)
    local n = tonumber(v)
    if not n or n == YYE.inN then return end
    YYE.inN = n
    YYE.pend = { at = tn }
end
-- 收：替身驱动里每帧（按下 → HOLD 秒后松开）
function YYE.step(pup, tn)
    local r = YYE.rel
    if r and tn >= r.at then
        YYE.rel = nil
        for _, k in ipairs(YYE.KEYS) do pcall(G.inputHold, r.comp, k, false) end
        YYE.log("§479.1 偃月刀大招：替身松开大招键（动作 %s）", valid(pup) and montageOf(pup) or "?")
    end
    local p = YYE.pend
    if not p then return end
    YYE.pend = nil
    if not valid(pup) or REP.on then return end
    local live = LO.activeInstance and LO.activeInstance(pup, YYE.GA)
    if not live then YYE.log("§479.1 偃月刀大招：对方提前收招，替身这招已经不在了 → 不按"); return end
    if not G.inputEnsure or not G.inputHold then return end
    local comp = G.inputEnsure(pup)
    if not comp then YYE.log("§479.1 偃月刀大招：对方提前收招，替身没有输入组件 → 按不了"); return end
    local parts = {}
    for _, k in ipairs(YYE.KEYS) do
        local okH, res, isH = pcall(G.inputHold, comp, k, true, G.worldTime and G.worldTime(pup) or 0.0)
        parts[#parts + 1] = string.format("%s %s→%s", k:match("([%w_]+)$"), okH and tostring(res) or "出错", tostring(isH))
    end
    YYE.rel = { comp = comp, at = tn + YYE.HOLD }
    YYE.log("§479.1 偃月刀大招：对方提前收招 → 替身再按一次大招键（%s；动作 %s）", table.concat(parts, "，"), montageOf(pup))
end

end
