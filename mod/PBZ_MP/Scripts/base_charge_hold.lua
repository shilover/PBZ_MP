-- base_charge_hold.lua —— 从 base_charge.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, NET, NET_DIR, JUDGE_WIN, playNamed, G, full, valid = P__.ctx, P__.NET, P__.NET_DIR, P__.JUDGE_WIN, P__.playNamed, P__.G, P__.full, P__.valid
local try, rawProp, shortName, sameObj, getP1PC, setYaw, cutMontage, out = P__.try, P__.rawProp, P__.shortName, P__.sameObj, P__.getP1PC, P__.setYaw, P__.cutMontage, P__.out
local activeAbilities, montageOf = P__.activeAbilities, P__.montageOf
-- ============================================================ §407 / §409 按住持续类：对方屏幕上看不到后续动作
-- 11-19 伊格尼斯："在线 PVP 用特殊攻击（防御+重攻击）只显示前 3 次攻击旋转的动作，后续按住不在对方屏幕上显示动作，但实际生效"。
-- 收方日志（mp_probe (34).log）证实：08:21:17 对方按下特殊攻击，替身放出来 → 1 秒后动作就从
--   Hun_YanYueDao_Skill_01_A_Montage 跳到 Hun_YanYueDao_Skill_01_End_Montage，整段 8.03 秒里 Loop 一次都没出现；
-- 自己放同一招（07:59:24–29）是 A → Loop → End，由 IsHolding 决定停多久。替身是 AIController、没有输入组件（§92 / §140 实验 3），
-- 所以只播开招段就自己收招，后面只剩"平移"。
-- 做法：收方自己把中间那段补上——只播动作，不动技能本身（判定窗口 / 伤害 / 杀气都不碰）。
--   ① 有循环段（Loop）的招：替身动作进了收招 / 空了 / 开招段停太久 → playNamed(Loop)；松手到点补一次 End。
--   ② 没有循环段、中段是几个动作轮着放的（偃月刀大招 = Start → Dodge_L / Dodge_R → End）→ 按 seq 顺序轮播。
--   ③ 表里没有的按住招：只在整段动作真的空了时重播一次开招段（兜底，别乱插）。
--   ④ 显式表没有、但开招段名字能推出 _Loop_Montage 且资产真的在（推导一次、缓存）→ 按 ① 处理。
-- 名字来源：偃月刀两条来自玩家日志；其余带 Start / Loop / End(Stop) 三段的来自资产表
--   `_tools/gasgraph/按住松手招_全表.csv`（GA_JinGua_RoAttack / GA_Hun_Lute_SKill / GA_TanLang_Normal / GA_Hun_ShachiHook_HookMove）。
CHG.SPIN_MAX = 9.0          -- 对方按住的上限（游戏自己 8.02 秒就"按太久"）
CHG.SPIN_A = 1.2            -- 开招段最多停留这么久还没换动作，就当游戏没换、补下一段
CHG.SPIN_TRY = 0.2          -- 补动作 / 补收招的最小间隔
CHG.SPIN_SEQ_GAP = 0.9      -- seq 模式每个动作轮播多久
CHG.SPIN = {
    -- a = 开招段，loop = 按住循环段，endm = 收招段（三段都是独立蒙太奇资产）
    GA_Hun_YanYueDao_SpecialSkill_C = { a = "Hun_YanYueDao_Skill_01_A_Montage",
                                        loop = "Hun_YanYueDao_Skill_01_Loop_Montage",
                                        endm = "Hun_YanYueDao_Skill_01_End_Montage" },
    -- 大招没有循环段：中段是左右闪身突进两个动作交替（自己放：08:00:42 Start → :44 Dodge_L → :44 Dodge_R → :45 End）
    GA_Hun_YanYueDao_C_C = { a = "Hun_YanYueDao_Skill_03_Start_Montage", after = 2.2,
                             seq = { "Hun_YanYueDao_Skill_03_Dodge_L_Montage", "Hun_YanYueDao_Skill_03_Dodge_R_Montage" },
                             endm = "Hun_YanYueDao_Skill_03_End_Montage" },
    -- 资产表里带 Start / Loop / End(Stop) 三段的按住招
    GA_JinGua_RoAttack = { a = "Hun_ShaChi_JinGua_Skill_06_Start_Montage",
                           loop = "Hun_ShaChi_JinGua_Skill_06_Loop_Montage",
                           endm = "Hun_ShaChi_JinGua_Skill_06_Stop_Montage" },
    GA_Hun_Lute_SKill = { a = "Hun_ShaChi_Lute_Skill_01_Start_Montage",
                          loop = "Hun_ShaChi_Lute_Skill_01_Loop_Montage",
                          endm = "Hun_ShaChi_Lute_Skill_01_End_Montage" },
    GA_TanLang_Normal = { a = "Hun_LangYa_Skill_01_Start_Montage",
                          loop = "Hun_LangYa_Skill_01_Loop_Montage",
                          endm = "Hun_LangYa_Skill_01_End_Montage" },
    GA_Hun_ShachiHook_HookMove = { a = "ShaChi_Hook_Skill_02_Start_Montage",
                                   loop = "ShaChi_Hook_Skill_02_Loop_Montage",
                                   endm = "ShaChi_Hook_Skill_02_End_Montage" },
}
-- 这些按住招已经有画面同步，不要抢：紫冥剑召唤（§111 sub= 播召唤循环）、独眼弓激光（§139 一段一段续放）
-- §420.2 巨凶斧蓄力是"蓄 → 一次出手"，不是按住持续：11-23 替身 Release_01 播完、对方松手还没到（§420 之前多人房里要等 7 秒），
-- 兜底把蓄力动作重播一两遍 = 劈完又摆回蓄力姿势。档位 / 出手交给 §420.1
CHG.SPIN_SKIP = { GA_Hun_ZiMingJian_New_DB_C = true, GA_DuYan_Bow_Laser_C = true, GA_BrutalAxe_Normal_C = true }
-- 替身这招的技能自己结束了就不再补播（11-23 贪狼按住转圈：替身技能 3.83–3.90 秒自己结束、狼牙武器跟着收掉，
-- 续转还按对方按住的 6–9.5 秒接着补循环段 → 对方屏幕上只剩角色空手在转。15:13:50 / 15:13:52 两次补播都在技能结束之后）。
-- 只对"技能结束就藏影之武装"的招开（资产里引用 UE_DoHide，按住松手招_全表 38 招里扫出 12 个，加上表里的钩爪 HookMove）：
-- 偃月刀 / 混沌钢形态这类主武器招没有，替身没输入就提前结束技能的正是靠续转补画面，不能一刀切。
-- 11-23 用户"长柄金瓜也看一下"：11-20 / 11-22 日志里金瓜按住连击 / 空中 / 旋转在替身技能结束后还在兜底重播开招段。
CHG.SPIN_STOP_ON_END = {
    GA_TanLang_Normal_C = true,
    GA_JinGua_Normal_C = true, GA_JinGua_Air_C = true, GA_JinGua_RoAttack_C = true,
    GA_HuangJinHuoChong_Normal_02_C = true, GA_HuangJinHuoChong_Normal_04_C = true,
    GA_Hun_Lute_SKill_C = true, GA_Hun_ShachiHook_HookMove_C = true, GA_YouLongHead_Water_C = true, GA_ZhuoBiDun_C = true,
    GA_YouLongCha_Normal_C = true,     -- §464 投掷一次就完，技能结束后别重播 Attack 开招段
    GA_ThunderSpear_Normal_01_C = true, GA_ThunderSpear_Normal_02_C = true, GA_ThunderSpear_Normal_03_C = true,
}
CHG.SPIN_ENDCHK = 0.25      -- 查技能还在不在的间隔（要遍历技能表，别每帧）
CHG.SPIN_DERIVED = {}
CHG.spinN, CHG.SPIN_LOGS = 0, 30
function CHG.spinLog(fmt, ...)
    CHG.spinN = CHG.spinN + 1
    if CHG.spinN <= CHG.SPIN_LOGS then out(fmt, ...) end
end
-- 开招段名字 → { loop, endm }（推导一次缓存；循环段资产不在内存里就当不认识，返回 nil）
function CHG.spinDerive(a)
    if not a or a == "" then return nil end
    local c = CHG.SPIN_DERIVED[a]
    if c ~= nil then return (c ~= false) and c or nil end
    local function rep(s, from, to) return (s:gsub(from, to)) end
    local loop = rep(rep(rep(a, "_Start_ForBlocker_Montage$", "_Loop_Montage"), "_Start_Montage$", "_Loop_Montage"), "_A_Montage$", "_Loop_Montage")
    local endm = rep(rep(rep(a, "_Start_ForBlocker_Montage$", "_End_Montage"), "_Start_Montage$", "_End_Montage"), "_A_Montage$", "_End_Montage")
    if loop == a or not (G and G.montageByName and G.montageByName(loop, true)) then
        CHG.SPIN_DERIVED[a] = false
        return nil
    end
    c = { a = a, loop = loop, endm = (endm ~= a) and endm or nil }
    CHG.SPIN_DERIVED[a] = c
    return c
end
-- 受击 / 格挡 / 破防这些动作盖在上面时不抢（那是真的在挨打 / 防御）
function CHG.spinBusy(m)
    return m ~= "" and (m:find("_Hit_", 1, true) or m:find("Deflect", 1, true) or m:find("MoTian_Dodge", 1, true)
        or m:find("BreakEscape", 1, true) or m:find("Break_", 1, true))
end
-- 播一个动作。循环段可能还没被加载过（替身从没播到过它）→ 让 montage 表重扫一次再试
function CHG.spinPlay(pup, name)
    if not name or name == "" then return false end
    local ok, r = pcall(playNamed, pup, name)
    if ok and r then return true end
    if G and G.montageByName then pcall(G.montageByName, name, true) end
    local ok2, r2 = pcall(playNamed, pup, name)
    return (ok2 and r2) and true or false
end
-- §409.1 对方已经放了下一招（攻击 / 闪避 / 跳 / 切刀），这一招的按住期就结束了，不再补播任何段。
-- 11-22 实战日志：对方混沌钢形态蓄力重（GA_Hun_Chaos_B_Hold_Physics_C，不在 SPIN 表，走兜底）0.79 秒就闪避取消，
-- 替身技能也在 0.79 秒结束；但对方回报的松手是"按了 13.10 秒"，兜底照样每 1.2 秒重播开招段（13:03:04 第 1 次），
-- 13:03:05 我掉 -696 / 杀气 -272（同一局正常命中的这招 177–180，且那时对方伤害放大更高）。
-- 对方出了下一招时这边还在重播带攻击判定的蓄力动作 = 对方屏幕上不存在的攻击。只看"之后有没有放别的招"，不按伤害封顶。
CHG.lastFire = nil
function CHG.endsHold(name, attack)
    if attack then return true end
    if type(name) ~= "string" then return false end
    return (name:find("Dash", 1, true) or name:find("Dodge", 1, true) or name:find("_Jump", 1, true)
        or name:find("_SWT", 1, true)) and true or false
end
-- 远端每个出招事件（AIR.fire 一进来就记；同一招重放 / 等前摇是同一个编号，不算下一招）
function CHG.onAnyFire(pup, e, tn, attack)
    if not (e and e.id and e.name and tn) or not CHG.endsHold(e.name, attack) then return end
    CHG.lastFire = { id = e.id, name = e.name, at = tn, pup = pup }
end
-- 同一把武器的子技能（按住期间游戏自己激活的同族 GA）不算"下一招"：只认别的武器族 / 通用闪避
function CHG.family(n)
    return type(n) == "string" and n:match("^GA_Hun_([^_]+)_") or nil
end
function CHG.sameFamily(a, b)
    local fa, fb = CHG.family(a), CHG.family(b)
    return fa ~= nil and fa == fb
end
function CHG.movedOn(pup, id, f)
    local lf = CHG.lastFire
    if not (lf and f and f.at and lf.id ~= id and lf.at > f.at) then return nil end
    if CHG.sameFamily(lf.name, f.name) then return nil end
    if lf.pup ~= nil and pup ~= nil and lf.pup ~= pup and not (sameObj and sameObj(lf.pup, pup)) then return nil end
    return lf
end

-- 每帧：替身放的这一招还在按住期，就保证一直有动作
function CHG.spinStep(pup, id, f, tn)
    local s = f.spin
    if not s or not valid(pup) or s.done then return end
    if f.shot and SHOT.FAM[f.name] and SHOT.FAM[f.name].noSpin then return end   -- §427 独眼弓按对方每一发出箭，不重播拉弓
    local nextFire = CHG.movedOn(pup, id, f)
    if nextFire then
        s.done = true
        INP.done(id, "对方放了下一招")
        CHG.spinLog("§409.1 续转停：远端#%d %s 对方已放下一招 远端#%d %s（放出后 %.2f 秒）→ 不再补播", id, f.name,
            nextFire.id, nextFire.name, nextFire.at - f.at)
        return
    end
    local m = montageOf(pup)
    -- 开招段：放出来之后第一次读到的动作（只在这招真的在跑时认，免得拿到上一招的收尾动作）
    if not s.a then
        if m == "" or (LO and LO.activeInstance and not LO.activeInstance(pup, f.name)) then return end
        s.a = m
    end
    if CHG.SPIN_STOP_ON_END[f.name] and LO and LO.activeInstance and tn >= (s.endChkAt or 0) then
        s.endChkAt = tn + CHG.SPIN_ENDCHK
        if not LO.activeInstance(pup, f.name) then
            s.done = true
            INP.done(id, "技能结束")
            CHG.spinLog("§407 续转停：远端#%d %s 替身技能自己结束了（放出后 %.2f 秒，补了 %d 次）→ 不再补播（武器已收）",
                id, f.name, tn - f.at, s.n or 0)
            return
        end
    end
    -- 表里写的是资产名（不带 _C），出招名带 _C：以前一直对不上、全走推导；金瓜旋转推导出的收招 _End_Montage
    -- 不存在（真的是 _Stop_Montage），游戏自己播 Stop 时认不出来，要等 2.5 秒动作空了才补循环段
    -- 11-23 双开：替身按住键生效（IsHolding 读回 true）时游戏自己进 Loop，别再补（金瓜旋转 22:28:20 把开招段当收招多补了一次）
    local h = INP and INP.heldT and INP.heldT()[id]
    if h and h.ok then return end
    local sp = CHG.SPIN[f.name] or CHG.SPIN[(f.name:gsub("_C$", ""))] or CHG.spinDerive(s.a)
    local secs = CHG.rel[id]
    local over = (secs and tn >= f.at + secs) or (tn - f.at >= CHG.SPIN_MAX)
    if over then
        s.done = true
        INP.done(id, secs and "对方松手" or "按住超过上限", secs ~= nil)
        if sp and sp.endm and (s.loop or s.seqI) then
            -- 松手：替身那边早就进过收招了，这里再补一次让它收得干净（技能本身不用管）
            CHG.spinPlay(pup, sp.endm)
            CHG.spinLog("§407 续转：远端#%d %s %s → 补播收招 %s（按了 %.2f 秒，补了 %d 次）", id, f.name,
                secs and "对方松手" or string.format("按住超过 %.0f 秒", CHG.SPIN_MAX), sp.endm, secs or (tn - f.at), s.n or 0)
        end
        return
    end
    if CHG.spinBusy(m) then return end                    -- 真在挨打：不抢
    if f.name == "GA_YouLongCha_Normal_C" then return end  -- §464 游龙叉：动作空了也不补开招段（以前 #490 一直重播到 11 秒）
    if not sp then
        -- 不认识的按住招：只有动作真的空了才补一下开招段（别的都不碰）
        if m == "" and tn - f.at > 0.8 and tn >= (s.fbAt or 0) then
            s.fbAt = tn + 1.2
            local okA = CHG.spinPlay(pup, s.a)
            if okA then s.n = (s.n or 0) + 1 end
            CHG.spinLog("§407 续转：远端#%d %s 没动作了（没有循环段可补）→ %s开招段 %s（第 %d 次）", id, f.name,
                okA and "重播" or "也没播成", s.a, s.n or 0)
        end
        return
    end
    if sp.seq then
        -- 没有循环段：中段几个动作按顺序轮播（等开招段放完 after 秒再开始）
        if m == sp.a and (tn - f.at) < (sp.after or CHG.SPIN_A) then return end
        if tn < (s.seqAt or 0) then return end
        local i = ((s.seqI or 0) % #sp.seq) + 1
        local name = sp.seq[i]
        if CHG.spinPlay(pup, name) then
            s.seqI, s.seqAt, s.n = i, tn + CHG.SPIN_SEQ_GAP, (s.n or 0) + 1
            CHG.spinLog("§407 续转：远端#%d %s 替身%s → 补播中段 %s（+%.2f 秒，第 %d 次）", id, f.name,
                (m == sp.a) and "还在开招段" or ((m == "" and "没动作了") or ("进了收招（" .. m .. "）")), name, tn - f.at, s.n)
        end
        return
    end
    if s.loop and m == sp.loop then return end            -- 已经在转
    -- 该补 Loop 的时机：游戏自己进了收招、动作空了、或开招段停太久没换
    local need = (m == sp.endm) or (m == "") or (m == sp.a and (tn - f.at) > CHG.SPIN_A)
    if not need or tn < (s.tryAt or 0) then return end
    s.tryAt = tn + CHG.SPIN_TRY
    if CHG.spinPlay(pup, sp.loop) then
        s.loop, s.n = true, (s.n or 0) + 1
        CHG.spinLog("§407 续转：远端#%d %s 替身%s → 补播循环 %s（+%.2f 秒，第 %d 次）", id, f.name,
            (m == "" and "没动作了") or ("进了收招（" .. m .. "）"), sp.loop, tn - f.at, s.n)
    elseif tn >= (s.fbAt or 0) then
        -- 循环段加载不到：退回每秒重播一次开招段，至少别是"站着平移"
        s.fbAt = tn + 1.0
        local okA = CHG.spinPlay(pup, sp.a)
        CHG.spinLog("§407 续转：远端#%d %s 循环段播不了 → %s开招段 %s（第 %d 次）", id, f.name,
            okA and "重播" or "也没播成", sp.a, (s.fbN or 0) + 1)
        if okA then s.fbN = (s.fbN or 0) + 1 end
    end
end

-- 每帧：替身按对方的秒数松手；"一直等松手"的招还在蓄力动作上就停掉
function CHG.pupStep(pup, tn)
    for id, f in pairs(CHG.fired) do
        CHG.selfStep(pup, id, f, tn)
        CHG.stageStep(pup, id, f, tn)       -- §420.1
        CHG.laserStep(pup, id, f, tn)       -- §139
        CHG.spinStep(pup, id, f, tn)        -- §407
        if f.shot then SHOT.pupStep(pup, id, f, tn) end   -- §377
        if f.hj then HJHC.step(pup, id, f, tn) end        -- §446
        local secs = CHG.rel[id]
        if CHG.VEHICLE.names[f.name] and valid(pup) then
            if secs and tn >= f.at + secs then CHG.vehicleOff(pup, id, f, tn, string.format("对方按了 %.2f 秒", secs))
            elseif not secs and tn - f.at > CHG.VEHICLE.MAX then CHG.vehicleOff(pup, id, f, tn, "没等到松手") end
        end
        if not f.done and secs and tn >= f.at + secs then
            f.done = true
            INP.done(id, string.format("对方按了 %.2f 秒", secs), true)
            if CHG.WAIT[f.name] and valid(pup) then CHG.releaseTo(pup, id, f, tn, secs) end
        elseif f.at and tn - f.at > (((SHIELD and SHIELD.is and SHIELD.is(f.name)) and (SHIELD.HOLD_MAX or CHG.maxAge(f.name)))     -- §439 举盾按住的键留到 HOLD_MAX
                                     or (LUTE and f.name == LUTE.GA and math.max(CHG.maxAge(f.name), LUTE.MAX_AGE or 0))   -- §471 破阵曲记录留到 LUTE.MAX_AGE（以前 10 秒就删，§465 / §440 的收尾取消跑不到）
                                     or (f.spin and math.max(CHG.maxAge(f.name), CHG.SPIN_MAX) or CHG.maxAge(f.name))) + 2 then
            INP.done(id, "记录过期")
            CHG.fired[id] = nil end        -- §407 按住旋转类的记录留到 SPIN_MAX（判定窗口仍按 maxAge，不改）
    end
end

-- 中招之后的"同一招后续段接着累加"（NET.lastHit）过了 JUDGE_WIN 还要不要留着（11-23 双开实测：金瓜按住连击前三下各 -129 都记上，
-- 第四段下砸 -414 和地波 -129 在第三下后约 2 秒才落，lastHit 已过期 → 血照扣、没记到这一招、也没回报对方）。
-- 蓄力 / 按住类招、替身这招的技能还在放、没超过 maxAge、对方松手后不超过 HOLD_HIT_TAIL 秒 → 留着。查技能每 0.2 秒一次
CHG.HOLD_HIT_TAIL = 2.5
function CHG.holdHit(lh, tn)
    local id = lh and lh.r and lh.r.atk
    local f = id and CHG.fired[id]
    if not (f and f.name and CHG.isHold(f.name)) then return false end
    local age = tn - f.at
    if age > CHG.maxAge(f.name) then return false end
    local secs = CHG.rel[id]
    if secs and age > secs + CHG.HOLD_HIT_TAIL then return false end
    if lh.liveAt and tn - lh.liveAt < 0.2 then return lh.live end
    local pup = G.puppet and G.puppet()
    local live = (valid(pup) and LO and LO.activeInstance and LO.activeInstance(pup, f.name)) and true or false
    lh.liveAt, lh.live = tn, live
    if live and not lh.liveLogged then
        lh.liveLogged = true
        out("  远端#%d %s 中招后过了 %.1f 秒：替身这招还在放（蓄力 / 按住），后续段接着记到这一招", id, f.name, tn - lh.at)
    end
    return live
end

-- 判定窗口过了 JUDGE_WIN 时（netJudge）：这一招还要不要等。j = { id, at, name }，pupM = 替身现在的动作
function CHG.keepJudge(j, tn, pupM)
    local age = tn - j.at
    local late = j.name and CHG.LATE[j.name]
    if late and age < late then return true end
    if not (j.name and CHG.isHold(j.name)) or age > CHG.maxAge(j.name) then return false end
    local f = CHG.fired[j.id]
    if f and f.shot and not f.shot.done then return true end          -- §377 对方还在一发一发地射
    if f and pupM and pupM ~= "" and f.mon[pupM] then return true end     -- 替身还在播这一招的动作（蓄力 / 出招）
    local secs = CHG.rel[j.id]
    if secs then return age < secs + JUDGE_WIN end
    if j.name == CHG.LASER.name then return CHG.peerRel end               -- §139 激光对方按多久照多久（maxAge 封顶）
    return CHG.peerRel and age < CHG.NO_REL_WAIT                          -- 新版对方：还没松手，接着等
end

function CHG.note(w, tn, s)
    if #w.ev < CHG.EV_MAX then w.ev[#w.ev + 1] = string.format("%.2f %s", tn - w.at, s) end
end

function CHG.spec(s)
    if not s then return "（找不到这一格）" end
    return string.format("InputID %s 按下 %s 激活 %s", tostring(s.id), tostring(s.pressed), tostring(s.active))
end

function CHG.finish(w, tn, why)
    if not w.k then return end
    out("蓄力探针 #%d %s %s%s：%s；输入 %s → 0.4 秒后 %s；结束 %.2f 秒（%s）", w.k, w.who, w.name,
        w.id and string.format("（%s#%d）", w.who == "替身" and "远端" or "本机", w.id) or "",
        #w.ev > 0 and table.concat(w.ev, "，") or "（没变化）",
        w.spec0 ~= nil and CHG.spec(w.spec0) or "（没查）", w.spec1 ~= nil and CHG.spec(w.spec1) or "（没查）", tn - w.at, why)
end

-- §139.2 只读探针（独眼弓两招）：你和替身放独眼弓激光 / R2 普通招时，每 0.5 秒记一次技能变量、子弹和光柱朝向、你的镜头朝向，
-- 查：光柱伤害从哪来、单发激光的眼睛、光柱朝向怎么定、R2 蓄力的档位存在哪。最多 BOWP.MAX 行，函数表每招只在头一次
BOWP = { NAMES = { "GA_DuYan_Bow_Laser_C", "GA_DuYan_Bow_Normal_C" }, EVERY = 0.5, MAX = 160, n = 0, at = 0, fn = {},
         PROPS = { "Bullet", "Laser", "Lazer", "Charge", "Hold", "Time", "Level", "Damage", "Eye", "Summon", "Aim", "Niagara", "Cost", "Rise", "Count", "Stage" },
         OBJS = { "BulletInstance", "BulletData", "LaserNS", "LazerNSSystem" }, since = {} }

function BOWP.rot(o)
    local ok, r = pcall(function() return o:K2_GetComponentRotation() end)
    if not (ok and r) then ok, r = pcall(function() return o:K2_GetActorRotation() end) end
    return ok and r and string.format("(P%.0f Y%.0f)", r.Pitch, r.Yaw) or "?"
end

function BOWP.str(v) return type(v) == "table" and table.concat(v, " ") or tostring(v) end

function BOWP.one(actor, who, tn)
    for _, name in ipairs(BOWP.NAMES) do
        local inst = valid(actor) and LO.activeInstance(actor, name)
        local key = who .. name
        if not inst then BOWP.since[key] = nil
        else
            BOWP.since[key] = BOWP.since[key] or tn
            BOWP.n = BOWP.n + 1
            if not BOWP.fn[name] then
                BOWP.fn[name] = true
                out("独眼弓探针：%s 技能函数 %s", name, BOWP.str(LO.funcsLike(inst, ".")))
            end
            local objs = {}
            for _, k in ipairs(BOWP.OBJS) do
                local v = rawProp(inst, k)
                if v ~= nil then objs[#objs + 1] = k .. "=" .. (valid(v) and (shortName(full(v)) .. BOWP.rot(v)) or "空") end
            end
            local cam = ""
            if who == "我" then
                local okR, r = pcall(function() return getP1PC():GetControlRotation() end)
                cam = okR and r and string.format("，镜头 (P%.0f Y%.0f)", r.Pitch, r.Yaw) or ""
            end
            out("独眼弓探针：%s %s %.1f 秒：%s；%s；角色朝向 %s%s", who, name, tn - BOWP.since[key],
                BOWP.str(LO.propsLike(inst, name == "GA_DuYan_Bow_Normal_C" and { "" } or BOWP.PROPS)), table.concat(objs, " "), BOWP.rot(actor), cam)
        end
    end
end

-- 光柱伤害发射器（我自己按住时的 BulletInstance = BP_PBZ_ProjectileEmitter_C）的类链、函数、全部变量：看怎么给替身也生成一个
function BOWP.dumpEmitter(bi)
    BOWP.biDone = true
    local chain, c = {}, nil
    local okC, cls = pcall(function() return bi:GetClass() end)
    c = okC and cls or nil
    for _ = 1, 8 do
        if not valid(c) then break end
        chain[#chain + 1] = full(c)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    out("独眼弓探针：发射器 %s 类链 %s", full(bi), table.concat(chain, " < "))
    out("独眼弓探针：发射器函数 %s", BOWP.str(LO.funcsLike(bi, ".")))
    out("独眼弓探针：发射器变量 %s", BOWP.str(LO.propsLike(bi, { "" })))
    for _, k in ipairs({ "Owner", "Instigator", "BulletData", "Data", "OwnerAbility", "Ability", "Target", "AttachParent" }) do
        local v = rawProp(bi, k)
        if v ~= nil then out("独眼弓探针：发射器 %s = %s", k, valid(v) and full(v) or tostring(v)) end
    end
end

-- 10:08 实测：160 行全被替身的激光用完，轮到你自己按住时已经不记了 → 读发射器不受行数限制，替身最多 PUP_MAX 行
BOWP.PUP_MAX, BOWP.pupN = 20, 0

function BOWP.emitterCheck(p1)
    local inst = valid(p1) and LO.activeInstance(p1, "GA_DuYan_Bow_Laser_C")
    local bi = inst and rawProp(inst, "BulletInstance")
    if valid(bi) then BOWP.dumpEmitter(bi) end
end

function BOWP.step(p1, pup, tn)
    if (BOWP.n >= BOWP.MAX and BOWP.biDone and BOWP.subDone and (BOWP.scanN or 0) >= 60) or tn < BOWP.at then return end
    -- 只在有独眼弓的招时读：我这边看 netSend 已经记下的当前动作（不另读），替身看在记的远端招
    local mine = type(NET.hrPrev) == "string" and NET.hrPrev:find("UnnamedBow", 1, true) ~= nil
    local his = false
    for _, f in pairs(CHG.fired) do if f.name and f.name:find("GA_DuYan_Bow", 1, true) then his = true end end
    if not (mine or his or next(BOWP.since)) then return end
    BOWP.at = tn + BOWP.EVERY
    -- 探针出错不能拖垮这一帧后面的驱动（09:01 concat 报错每 0.5 秒打断一次 tick）
    local ok, err = pcall(function()
        if not BOWP.biDone and mine then BOWP.emitterCheck(p1) end
        if not BOWP.subDone and his then      -- §139.6 子弹数据（BD_GA_DuYanBow_Laser_Emitter）的全部函数和参数类型（只记一次）
            local inst = valid(pup) and LO.activeInstance(pup, "GA_DuYan_Bow_Laser_C")
            local bd = inst and rawProp(inst, "BulletData")
            if valid(bd) then
                BOWP.subDone = true
                for _, l in ipairs(G.bulletSubsysProbe(bd) or {}) do out("独眼弓探针：%s", l) end
                -- §139.7 10:46：CreateBullet 生成的发射器所有者空、状态 0 → 看子弹接口 BulletInterface 有哪些函数（初始化 / 开始）
                for _, l in ipairs(G.bulletSubsysProbe(G.findObj("/Script/SGameCombatSystem.BulletInterface"), true) or {}) do out("独眼弓探针：接口 %s", l) end
                for _, l in ipairs(G.bulletSubsysProbe(G.findObj("/Script/SGameCombatSystem.BulletActorBase"), true) or {}) do out("独眼弓探针：基类 %s", l) end
            end
        end
        -- §139.7 11:00 替身的发射器 Initialize + Start 后状态 2、所有者对，还是不打人，位置每发都一样 → 对比两边场上的子弹
        if (BOWP.scanN or 0) < 60 then
            BOWP.scanN = (BOWP.scanN or 0) + 1
            local function who(o)
                if valid(o) and sameObj(o, p1) then return "我" end
                if valid(o) and valid(pup) and sameObj(o, pup) then return "替身" end
                return nil
            end
            local li = valid(p1) and LO.activeInstance(p1, "GA_DuYan_Bow_Laser_C")
            local bi = li and rawProp(li, "BulletInstance")
            local myLoc = valid(p1) and try("p1 loc", function() return p1:K2_GetActorLocation() end)
            out("独眼弓子弹：%s%s", G.bulletScan(who), valid(bi) and string.format("；我的发射器 %s，我在 (%.0f, %.0f, %.0f)",
                G.bulletWhere(bi), myLoc and myLoc.X or 0, myLoc and myLoc.Y or 0, myLoc and myLoc.Z or 0) or "")
        end
        if BOWP.n < BOWP.MAX then
            BOWP.one(p1, "我", tn)
            if BOWP.pupN < BOWP.PUP_MAX then
                local n0 = BOWP.n
                BOWP.one(pup, "替身", tn)
                BOWP.pupN = BOWP.pupN + (BOWP.n - n0)
            end
        end
    end)
    if not ok then BOWP.n = BOWP.n + 10; out("独眼弓探针出错：%s", tostring(err)) end
end

-- 每帧调（netStep 驱动替身之后）。没有在记的条目、没有等着松手的替身招时什么都不读
function CHG.step(p1, pup, tn)
    BOWP.step(p1, pup, tn)                 -- §139.2 只读探针
    if next(BOWN.wait) then BOWN.step(p1, pup, tn) end   -- §139.3 R2 等对方松手再射
    if next(INP.heldT()) or next(INP.after) or CHG.guardAft then INP.tick(tn) end   -- §434 最短按住到点松开 / 松开后兜底收招
    if next(CHG.fired) then CHG.pupStep(pup, tn) end
    if CART and CART.live and #CART.live > 0 then CART.step(tn) end   -- §442 力荡判定到点收掉
    if SHIELD and SHIELD.step then SHIELD.step(tn) end     -- 11-23 举盾保持 + 盾反 / 盾推 / 盾冲的判定（都空时直接返回）
    if next(CHG.LASER.beams) then CHG.laserBeamStep(pup) end    -- §139.1 激光柱对准你 / 到点收
    if #CHG.list == 0 then return end
    if CHG.inputDiag and not CHG.probed and valid(pup) then
        CHG.probed = true
        local pt = os.clock()
        for _, l in ipairs(G.inputProbe(p1, pup) or {}) do out("蓄力探针 输入系统：%s", l) end
        if NET.pt then NET.pt("·蓄力·输入诊断", pt) end
    end
    local keep = {}
    for _, w in ipairs(CHG.list) do
        if CHG.stepOne(w, tn) then keep[#keep + 1] = w end
    end
    CHG.list = keep
end

-- §420 多人房 / 对决：每个对手一份 CHG（PEER.GLOB），CHG.step 只在 PEER.run 里驱动替身时跑、跑的是对手那份；
-- "我"放的蓄力招记在主状态（netSend 在 PEER 外面）里，以前没人检查 → 松手只能等"放了下一招"（§409.2）才补发，
-- 11-23 巨凶斧对方每次都报"按了 7 秒"。netSend 末尾、主状态没在驱动替身时（多人房 / 旧版 1v1 远端数据断了）调这个，
-- 只看"我"的条目；旧版 1v1 驱动替身时仍由 CHG.step 一起看，不重复
function CHG.mineStep(tn)
    if #CHG.list == 0 then return end
    local keep = {}
    for _, w in ipairs(CHG.list) do
        if w.who ~= "我" or CHG.stepOne(w, tn) then keep[#keep + 1] = w end
    end
    CHG.list = keep
end

-- 发送方"按太久"算松手的上限（秒）。11-24 拙壁盾（用户"没有将玩家释放的盾牌视为按住"）：举盾以前也按 JUDGE_MAX 8 秒截断——
-- 本机 14:20:06 举盾、14:20:24 才盾反（举了约 18 秒），对方日志却是"对方松手（按了 8.04 秒）"，替身 8 秒就收盾；
-- 同一场另两次 11 / 16 秒也都报成 8.01 / 8.02 秒。举盾跟收方的举盾保持（SHIELD.HOLD_MAX）一样等到 45 秒
function CHG.holdCap(name, veh)
    if veh then return CHG.VEHICLE.MAX end
    if SHIELD and SHIELD.is and SHIELD.is(name) then return SHIELD.HOLD_MAX or CHG.JUDGE_MAX end
    return CHG.JUDGE_MAX
end

-- 一条记录走一帧；返回 true = 留着
function CHG.stepOne(w, tn)
    do
        local m, sec, pos = G.montageSection(w.actor)
        local key = m and (m .. "|" .. sec) or ""
        if key ~= w.key then
            CHG.note(w, tn, m and string.format("%s[%s]@%.2f", m, sec, pos or -1) or "（没动作）")
            -- §92.8 不管读没读到输入，换到 Release / _End 动作都算松手：18:49:49 炽刃大招 2.18 秒切 _Release，
            -- 输入里还有别的键按着，拖到 5.06 秒技能结束才算。11-23 拙壁盾收盾叫 _Exit，也算松手（对方以前要等下一招才知道我放下了盾）
            if w.who == "我" and w.hold and w.key and m and not CHG.VEHICLE.names[w.name]
                and (m:find("Release", 1, true) or m:find("_End", 1, true) or (SHIELD and SHIELD.isExit and SHIELD.isExit(m))) then
                CHG.release(w, tn, "换到 " .. m)
            end
            -- §276.10（移植 0.33 分支 §269.15）马车：播到下车动作（AM_JumpOffHorseCart）就是松手。11-13 实测只认"技能结束"太晚：技能清单（NET.prevAbs）
            -- 观战 / 对局外不更新，下车后 93 秒才判出来，观战替身多驾 3 秒车（等自己的驾车动作播完）。持续型招的结束看发送方自己的状态变化
            if w.who == "我" and w.hold and m and CHG.VEHICLE.names[w.name] and m:find("JumpOff", 1, true) then
                CHG.release(w, tn, "下车 " .. m)
            end
            if w.who == "我" and w.stg and m and not w.stgN then CHG.stgMine(w, m, tn) end    -- §420.1 我出手是哪一档
            w.key = key
        end
        if m then w.last = tn end
        if w.who == "替身" and m and w.id then          -- 为这一招播过的动作：判定窗口认它们
            local f = CHG.fired[w.id]
            if f then f.mon[m] = true; f.first = f.first or m end
        end
        local abs
        if w.who == "我" then abs = NET.prevAbs          -- netSend 这一帧刚读过（只有招式）
        elseif tn - w.abAt >= CHG.AB_EVERY then w.abAt, abs = tn, activeAbilities(w.actor, NET.wantAb) end
        if abs then
            if w.abs then
                for n in pairs(abs) do if not w.abs[n] then CHG.note(w, tn, "+" .. n) end end
                for n in pairs(w.abs) do if not abs[n] then CHG.note(w, tn, "-" .. n) end end
            end
            w.abs = abs
            if abs[w.name] then w.last = tn end
        end
        local veh = CHG.VEHICLE.names[w.name]      -- §276.9 马车：不认松键 / 8 秒截断，只认下车
        if w.who == "我" and w.hold and not w.relAt then
            if w.h0 and not veh and not w.stg then    -- §420.1 巨斧只认出手动作（开始时只按着点按键，一松就被当成松手）
                local h, why = G.holdingInputs(w.actor)
                local still = false
                for k in pairs(w.h0) do if h and h[k] then still = true end end
                if not still then
                    CHG.diag(h, why, "松开 " .. w.name)
                    CHG.release(w, tn, h and "松开按键" or ("输入读不到了：" .. tostring(why)))
                end
            end
            if not w.relAt and abs and not abs[w.name] then CHG.release(w, tn, "技能结束") end
        end
        if w.specAt and tn >= w.specAt then w.specAt, w.spec1 = nil, G.specInput(w.actor, w.name) end
        if tn - w.at >= CHG.DUR and not (w.hold and not w.relAt) then CHG.finish(w, tn, "到时间")
        elseif tn - w.at >= CHG.holdCap(w.name, veh) then CHG.release(w, tn, "按太久"); CHG.finish(w, tn, "到时间")
        elseif tn - w.last >= CHG.QUIET then CHG.release(w, tn, "没动作"); CHG.finish(w, tn, "没动作、技能也结束了")
        else return true end
    end
    return false
end

-- ============================================================ §377 一个技能里点按出好几发的影之武装（羽弓 / 虎炮）
-- 11-17 玩家：羽弓点 Ctrl 连射三箭（扣 3 点暗源），对面看到的是一发蓄满、只吃一箭伤害；虎炮蓄不蓄力对面都是蓄满那一炮。
-- 日志：发送方一次 GA_UnnamedBow_C 里 Charge → Shoot_Normal 三回；替身 Charge → 2.96 秒 Shoot_Max 一发就收。
-- 原因：出哪一档、出几发是技能里按"现在按没按着"定的，替身没有输入组件（§140 造输入走不通），永远当一直按着 → 蓄满一发。
-- 做法（同 §276.10 马车：看发送方自己的状态变化，不靠按键 / 秒数）：
--   发：我播到这几招的出手动作 → 等最多 WAIT 秒看我名下新出现的子弹是哪一档（子弹数据 / 类名带 Normal / Max / Great / Perfect），
--       发 sub=<次数>:<出手动作>-<档位>；离开这把武器的动作 → 发 sub=<次数>:SHOTEND-<键>。状态包带 shs=1 表示我会发这些
--   收（对方 shs=1）：替身照常放这招（攻击力系数、判定窗口照旧），蓄力动作播到 pauseAt 秒暂停（不让它自己蓄满出手）；
--       每收到一发，用这招技能实例在替身身上生成那一档的子弹（同 §139.7 激光发射器：CreateBullet + Initialize + Start）；
--       收到 SHOTEND / 等太久 → 取消替身的这招、停掉蓄力动作。对方旧版（没有 shs=）照旧
SHOT = {
    FAM = {
        -- §429 羽弓也开 killNative（11.23 用户"羽弓蓄力攻击无效，会视为瞬发"）：本机 11-24 14:13 替身停在 0.5 秒仍自己射一支 Normal
        -- （"暂停没拦住"，对面看到瞬发、#460 还多扣一次），技能随之结束，对方满蓄的第二发 Max 到了"已经不在放了"被跳过。
        -- 三档子弹 B_UnnamedBow_Normal / Max / Perfect 都直接是一支箭（BP_UnnamedBow_*），不再生成别的子弹
        GA_UnnamedBow_C = { key = "UnnamedBow", charge = "AM_Hun_UnnamedBow_Charge", pauseAt = 0.5,
            killNative = true, nativeCls = "BP_UnnamedBow_",
            dir = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/ShachiWeapon/",
            shots = { AM_Hun_UnnamedBow_Shoot_Normal = "Normal", AM_Hun_UnnamedBow_Shoot_Max = "Max" },
            tiers = { Normal = "B_UnnamedBow_Normal", Max = "B_UnnamedBow_Max", Perfect = "B_UnnamedBow_Perfect" } },
        -- §428 11-24 虎炮"蓄力提前出判定 / 偶尔多一发满蓄"：暂停蓄力动作拦不住技能自己的计时，替身约 3 秒自己补一发 Perfect
        -- （11-22 21:36 起每招都有"替身动作换成 AM_Hun_TigerCannon_Launch_Perfect（暂停没拦住）"）→ 用 §427 killNative 收掉它自己的炮弹。
        -- adopt：按对方出手生成后 ADOPT 秒内新出现的炮弹算我们的（生成的若是发射器、再出炮弹，不被当成替身自己的收掉）
        GA_TigerCannon_C = { key = "TigerCannon", charge = "AM_Hun_TigerCannon_Prepare", pauseAt = 0.8,
            killNative = true, nativeCls = "TigerCannon_Bullet", adopt = 0.3, killWin = 1.5,
            dir = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/ShachiWeapon/TigerCannon/",
            shots = { AM_Hun_TigerCannon_Launch_NormalGreat = "Normal", AM_Hun_TigerCannon_Launch_Perfect = "Perfect" },
            tiers = { Normal = "B_TigerCannon_Normal", Great = "B_TigerCannon_Great", Perfect = "B_TigerCannon_Perfect" },
            -- §467（用户 11-29 虎炮蓄满那发对方看不到判定）：三档炮弹都从炮口挂点（ShachiWeapon / Bullet）出、TargetBasedOrOwner。
            --   替身 ~1.16 秒自己打一发后就放下炮，对方 3–4 秒蓄满时我们按 Perfect 生成，炮口朝下 → 读回 P-65、砸进替身脚下（11-26 6/6 落空）；
            --   唯一打中那次替身正在播 Launch_Perfect（P-7）。→ 生成前先让替身播这一档的出手动作，POSE_DELAY 秒后（炮端平了）再生成
            pose = { Normal = "AM_Hun_TigerCannon_Launch_NormalGreat", Great = "AM_Hun_TigerCannon_Launch_NormalGreat",
                     Perfect = "AM_Hun_TigerCannon_Launch_Perfect" }, poseDelay = 0.12 },
    },
    TIER_ORDER = { "Perfect", "Great", "Max", "Normal", "Triple", "Double", "Single" },   -- 名字里找档位的顺序（NormalGreat 先认 Great）
    DATA_KEYS = { "BulletData", "Data", "CurrentBulletData", "BulletDataAsset" },
    WAIT = 0.25, END_GAP = 0.2, END_MAX = 12.0, UP = 60.0, FWD = 40.0, RESTART_BACK = 0.1, KILL_WIN = 0.6,
    byMon = {}, bdCache = {}, logN = 0, LOG_MAX = 160, probed = {},
    send = { known = {} },
}
SHOT.FAM.GA_TigerCannon_QuickCharge_C = {
    key = "TigerCannon", aliasOf = "GA_TigerCannon_C",
    charge = "Hun_ShaChi_DonCanon_SpecialAttack_02_Montage_01", pauseAt = 0.1,
    dir = SHOT.FAM.GA_TigerCannon_C.dir,
    shots = SHOT.FAM.GA_TigerCannon_C.shots,
    tiers = SHOT.FAM.GA_TigerCannon_C.tiers,
}
-- §427 普通独眼弓 R2（GA_DuYan_Bow_Normal_C）。11-24 用户"普通独眼弓的蓄力射击的问题"：
--   ① 一次按住射好几箭（拉满自己射、接着再拉），对面只有第一箭掉血：独眼弓借用羽弓的出手动作名，发送方按羽弓发 sub=，
--     收方找不到替身在放羽弓 → "§377 …跳过"；替身那一招只射它自己那 1 箭（11-22 起就这样）。
--   ② 替身一拉弓就射（0.63 秒，不等对方松手）：11-23 起 INP（72bae753）给替身建了输入组件，技能的等松手任务读到"没按着"
--     就马上射；以前没组件时替身 2.96 秒才射，CHG.SELF 在 1.55 秒停得住。资产：技能走 OnRelease / OnAlreadyRelease
--     （不是 IsHolding），子弹数据 BD_GA_DuYan_Bow_Normal_P1_01 / P2_01+P2_02 / P3_01（BP_PBZ_ProjectileBulletData，
--     直接是箭 BP_DuYanBow_Arrow），按住越久箭越多。
--   做法：和羽弓同一套 §377，但动作名和羽弓共用，所以 ① 发送方按"我身上挂着哪个技能"挑家族；② 档位用独眼弓自己的名字
--   （Single / Double / Triple，按子弹数据名里的 _P1_ / _P2_ / _P3_ 认，一档可以是好几支箭）；③ 只有发 shs=2 的新版
--   对方才走这条（旧版发的是羽弓档位，收方照旧让替身自己射）；④ 替身蓄力动作 0.3 秒停住，仍漏出它自己的箭就当场收掉
SHOT.FAM.GA_DuYan_Bow_Normal_C = {
    key = "DuYan_Bow", charge = "AM_Hun_UnnamedBow_Charge", pauseAt = 0.3, shareMon = true, needVer = 2,
    noSpin = true, killNative = true, nativeCls = "DuYanBow_Arrow", endMax = 30.0,
    dir = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/DuYanBow/",
    shots = { AM_Hun_UnnamedBow_Shoot_Normal = "Single" },
    tiers = { Single = { "BD_GA_DuYan_Bow_Normal_P1_01" },
              Double = { "BD_GA_DuYan_Bow_Normal_P2_01", "BD_GA_DuYan_Bow_Normal_P2_02" },
              Triple = { "BD_GA_DuYan_Bow_Normal_P3_01" } },
    match = { Single = "_P1_", Double = "_P2_", Triple = "_P3_" },
}
SHOT.byTier = {}       -- §427 档位名 → 家族（只放独眼弓这种和别人共用动作名的）
for name, fam in pairs(SHOT.FAM) do
    fam.name = name
    if fam.shareMon then
        for t in pairs(fam.tiers) do SHOT.byTier[t] = name end
    elseif not fam.aliasOf then
        for m in pairs(fam.shots) do SHOT.byMon[m] = name end
    end
end

-- §427 这个出手 / 蓄力动作现在算哪一家：共用动作名的家族，技能挂在我身上才算（读不到技能表 → 按原来的）
function SHOT.famForMon(mon, isCharge)
    local abs = NET.prevAbs
    if type(abs) == "table" then
        for n, fam in pairs(SHOT.FAM) do
            if fam.shareMon and abs[n] and ((isCharge and fam.charge == mon) or (not isCharge and fam.shots[mon])) then return n end
        end
    end
    if isCharge then
        for n, fam in pairs(SHOT.FAM) do
            if fam.charge == mon and not fam.shareMon then return n end
        end
        return nil
    end
    return SHOT.byMon[mon]
end

function SHOT.log(fmt, ...)
    SHOT.logN = SHOT.logN + 1
    if SHOT.logN <= SHOT.LOG_MAX then out(fmt, ...) end
end

-- 名字里的档位（按 TIER_ORDER，fam.tiers 里有的才算）
function SHOT.tierIn(fam, s)
    if not s then return nil end
    for _, t in ipairs(SHOT.TIER_ORDER) do
        if fam.tiers[t] and s:find((fam.match and fam.match[t]) or t, 1, true) then return t end
    end
    return nil
end

-- 子弹的数据名（几个可能的变量名挨个试）
function SHOT.dataName(b)
    for _, k in ipairs(SHOT.DATA_KEYS) do
        local v = rawProp(b, k)
        if v ~= nil and valid(v) then return shortName(full(v)), k end
    end
    return nil
end

-- 我名下在跑的、这一招放出来的子弹：{ key = 全名, cls = 类名, data = 数据名 }
function SHOT.myBullets(p1, fam)
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    local r = {}
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and rawProp(b, "BulletStatus") == 2 and sameObj(rawProp(b, "BulletOwnerAvatar"), p1) then
            local src = rawProp(b, "BulletSourceAbility")
            local sn = valid(src) and shortName(full(src)) or ""
            if sn == "" or sn:find(fam.key, 1, true) then
                r[#r + 1] = { key = full(b), cls = shortName(full(b)), data = SHOT.dataName(b), src = sn }
            end
        end
    end
    return r
end

-- 发：这一发定下档位 → 发出去
function SHOT.emit(p1, s, tn)
    local fam = SHOT.FAM[s.fam]
    local tier, from = nil, "动作默认"
    for _, b in ipairs(SHOT.myBullets(p1, fam)) do
        if not SHOT.send.known[b.key] then
            SHOT.send.known[b.key] = true
            local t = SHOT.tierIn(fam, b.data) or SHOT.tierIn(fam, b.cls)
            if t and not tier then tier, from = t, string.format("子弹 %s / %s", tostring(b.cls), tostring(b.data)) end
        end
    end
    if not tier and tn - s.at < SHOT.WAIT then return false end      -- 子弹还没出来：下一帧再看
    tier = tier or fam.shots[s.mon]
    NET.subN, NET.subT = (NET.subN or 0) + 1, s.mon .. "-" .. tier
    SHOT.send.lastAt = tn
    SHOT.log("§377 我 %s 出手 %s → 发 %s 档（%s，%.2f 秒后）", s.fam, s.mon, tier, from, tn - s.at)
    return true
end

-- §424 这把武器的招还挂在我身上吗（NET.prevAbs = 这一帧 netSend 读的我的技能；读不到返回 nil = 不知道）
function SHOT.famOn(active)
    local abs = NET.prevAbs
    if type(abs) ~= "table" then return nil end
    local key = SHOT.FAM[active] and SHOT.FAM[active].key
    for n in pairs(abs) do
        local fam = SHOT.FAM[n]
        if fam and fam.key == key then return true end
    end
    return false
end

-- §424 同一个出手动作从头又播了一遍（移动中连射：Shoot_Normal 接 Shoot_Normal，动作名没变）→ 算新的一发
function SHOT.restarted(p1, hm)
    local S = SHOT.send
    if not (hm and SHOT.byMon[hm]) then S.shotPos = nil; return false end
    local _, _, m, pos = LAT.activeMontage(p1)
    if m ~= hm or type(pos) ~= "number" then return false end
    local again = S.shotPos ~= nil and pos + SHOT.RESTART_BACK < S.shotPos
    S.shotPos = pos
    return again
end

-- 发：每帧（netSend 里，hm = 我现在的动作，prev = 上一帧的）
function SHOT.mine(p1, hm, prev, tn)
    local S = SHOT.send
    if S.pend and SHOT.emit(p1, S.pend, tn) then S.pend = nil end
    local again = hm == prev and SHOT.restarted(p1, hm)
    if hm ~= prev then S.shotPos = nil; SHOT.restarted(p1, hm) end
    if (hm ~= prev or again) and hm then
        local name = SHOT.famForMon(hm, false)               -- §427 独眼弓和羽弓同名动作：按挂着的技能挑
        local cn = SHOT.famForMon(hm, true)
        if cn and S.active ~= cn then
            S.active, S.known = cn, {}
            for _, b in ipairs(SHOT.myBullets(p1, SHOT.FAM[cn])) do S.known[b.key] = true end   -- 起手时已经在场的不算
        end
        -- 虎炮快速蓄力（aliasOf）自己的蓄力动作照旧认
        for n, fam in pairs(SHOT.FAM) do
            if fam.aliasOf and hm == fam.charge and S.active ~= n then
                S.active, S.known = n, {}
                for _, b in ipairs(SHOT.myBullets(p1, fam)) do S.known[b.key] = true end
            end
        end
        if name then
            S.active = S.active or name
            -- §427 共用动作名的家族（独眼弓）：蓄力那一帧可能还没读到技能、先记成了羽弓，出手时改正，收招才发对的 key
            if SHOT.FAM[name].shareMon and S.active ~= name then S.active = name end
            if S.pend then SHOT.emit(p1, S.pend, tn + SHOT.WAIT); S.pend = nil end    -- 上一发还没定：按动作默认先发
            S.pend = { mon = hm, fam = name, at = tn }
            if SHOT.emit(p1, S.pend, tn) then S.pend = nil end
        end
    end
    -- 离开这把武器的动作：发结束（和上一发隔开 END_GAP，不然同一个包里 sub= 只剩最后一个）
    -- §424 技能还挂着就不算收招（用户 11.23"羽弓移动姿态第二箭和第三箭没伤害"：移动中拉弓是动画层、不播 Charge 蒙太奇，
    -- 两箭之间动作是空的 → 以前第一箭后就发 SHOTEND，对面把替身这招收了，后两箭到了"替身没在放这招，跳过"）。
    -- 读不到技能表时照旧按动作判；独眼弓借用同名出手动作，它放的时候羽弓技能不在 → 照旧马上收
    if S.active and not S.pend and hm ~= SHOT.FAM[S.active].charge
        and not (type(hm) == "string" and hm:find(SHOT.FAM[S.active].key, 1, true))
        and not (hm and SHOT.FAM[S.active].shots[hm])                    -- §427 独眼弓的出手动作名里没有它自己的 key
        and SHOT.famOn(S.active) ~= true
        and tn - (S.lastAt or -99) >= SHOT.END_GAP then
        NET.subN, NET.subT = (NET.subN or 0) + 1, "SHOTEND-" .. SHOT.FAM[S.active].key
        S.lastAt = tn
        SHOT.log("§377 我 %s 收招（动作 %s）→ 发 SHOTEND", S.active, tostring(hm))
        S.active = nil
    end
end

-- §427 dyb=1：另外会发普通独眼弓的每一发（独眼弓档位名）。shs= 不能改成 2：旧版收方只认 shs=1，会把羽弓 / 虎炮也关掉
function SHOT.wire() return "shs=1\ndyb=1\n" end
function SHOT.recv(v, dyb)
    NET.rshs = (v == "1")
    NET.rshsV = (v == "1") and ((dyb == "1") and 2 or 1) or 0
    -- §472 带 dyb=1 的发送方（§427 起）一定会发 rel=：每包都认一次，不用等第一次松手。
    -- 以前 CHG.reset（每回合重新收包算新连接）把 peerRel 清成 false，回合第一招游龙叉替身不按键、0.7 秒自己扔（11-29 #519 / #573 / #575）
    if dyb == "1" and CHG then CHG.peerRel = true end
end

-- 收：sub= 里是不是这类（出手 / 结束）
function SHOT.isWire(sm)
    if not sm then return false end
    if sm:find("SHOTEND-", 1, true) == 1 then return true end
    local mon = sm:match("^(.-)%-%a+$")
    return mon ~= nil and SHOT.byMon[mon] ~= nil
end

-- 收：替身放出这一招（AIR.fire 放成功时）
function SHOT.onFire(pup, e, tn)
    local fam = SHOT.FAM[e.name]
    local f = CHG.fired[e.id]
    if not (fam and f) then return end
    if fam.aliasOf and ctx.quickShotCertified ~= true then
        -- Native replay blocks late shared-montage packets from reusing an older manual shot.
        f.nativeShot = true
        return
    end
    if not NET.rshs then return end
    if fam.needVer and (NET.rshsV or 0) < fam.needVer then return end      -- §427 对方旧版不发独眼弓的每一发：替身照旧自己射
    f.shot = { at = tn, n = 0, mine = {} }
    if fam.killNative then f.shot.inst = LO.activeInstance(pup, e.name) end  -- §427 技能自己收了也用这个实例生成箭
    SHOT.log("§377 替身放 远端#%d %s：对方会发每一发（shs=1）→ 蓄力动作到 %.2f 秒停住，按对方出手生成子弹", e.id, e.name, fam.pauseAt)
end

-- 这一招最近一次放出、还没收的那条
function SHOT.latest(name)
    local id, f = nil, nil
    local wanted = name and SHOT.FAM[name]
    for i, x in pairs(CHG.fired) do
        local fam = SHOT.FAM[x.name]
        if ((x.shot and not x.shot.done) or x.nativeShot)
            and (not name or (wanted and fam and fam.key == wanted.key))
            and (not id or i > id) then id, f = i, x end
    end
    return id, f
end

-- 子弹数据：先按数据资产找（B_x.B_x），再找蓝图类的默认对象（B_x.Default__B_x_C）。找到哪种记一次
function SHOT.bd(fam, tier, b)
    b = b or fam.tiers[tier]
    if not b then return nil, "没有这一档" end
    if type(b) == "table" then b = b[1] end
    local c = SHOT.bdCache[b]
    if c and valid(c.o) then return c.o, c.how end
    local p = fam.dir .. b
    local tries = { { p .. "." .. b, "数据资产" }, { p .. "." .. "Default__" .. b .. "_C", "类默认对象" } }
    for _, t in ipairs(tries) do
        local o = G.findOrLoad(t[1])
        if valid(o) then
            SHOT.bdCache[b] = { o = o, how = t[2] }
            SHOT.log("§377 子弹数据 %s：%s（%s）", b, t[2], full(o))
            return o, t[2]
        end
    end
    if type(LoadAsset) == "function" then pcall(LoadAsset, p) end       -- 类默认对象要类先加载
    local o = G.findOrLoad(p .. ".Default__" .. b .. "_C")
    if valid(o) then SHOT.bdCache[b] = { o = o, how = "加载类后的默认对象" }; return o, "加载类后的默认对象" end
    return nil, "找不到 " .. p
end

-- 出手的朝向：对方锁着你 / 没收到镜头朝向 → 对准你；否则对方镜头朝向（羽弓发 aim=）
function SHOT.aim(at, tn)
    local r = not NET.rlk and BOWAIM.peer(tn)
    if r then return { Pitch = r.Pitch, Yaw = r.Yaw }, "对方镜头" end
    local me = CHG.laserAimAt()
    if me and at then
        local dx, dy, dz = me.X - at.X, me.Y - at.Y, me.Z - at.Z
        return { Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))), Yaw = math.deg(math.atan(dy, dx)) }, "对准你"
    end
    return { Pitch = 0, Yaw = 0 }, "没有目标"
end

-- 收：对方出手一发 / 收招。返回 是否处理了
function SHOT.onSub(pup, sm, tn, posed)
    local endKey = sm:match("^SHOTEND%-(.+)$")
    if endKey then
        for id, f in pairs(CHG.fired) do
            local fam = SHOT.FAM[f.name]
            if fam and fam.key == endKey and f.shot and not f.shot.done then SHOT.finish(pup, id, f, tn, "对方收招") end
        end
        return true
    end
    local mon, tier = sm:match("^(.-)%-(%a+)$")
    local name = SHOT.byMon[mon]
    if not name then return false end
    local tf = SHOT.byTier[tier]                     -- §427 独眼弓的档位名 → 独眼弓（出手动作名和羽弓一样）
    if tf and SHOT.FAM[tf].shots[mon] then name = tf end
    local id, f = SHOT.latest(name)
    if not f then SHOT.log("§377 对方出手 %s %s 档：替身没在放这招（没放出来 / 对方是旧版放法），跳过", mon, tier); return true end
    if f.nativeShot then return true end
    name = f.name
    local fam = SHOT.FAM[name]
    if not valid(pup) then return true end
    local inst = LO.activeInstance(pup, name)
    if not inst and f.shot and f.shot.inst and valid(f.shot.inst) then inst = f.shot.inst end   -- §427 替身的技能自己收了：用放出时的实例
    if not inst then SHOT.log("§377 对方出手 %s 档：远端#%d 替身的 %s 已经不在放了", tier, id, name); return true end
    if not SHOT.probed[name] then                 -- 第一次：技能里和子弹有关的变量（查子弹数据放在哪）
        SHOT.probed[name] = true
        SHOT.log("§377 探针 %s 技能变量（Bullet）：%s", name, tostring(LO.propsLike(inst, { "Bullet" })))
    end
    local list = fam.tiers[tier]
    list = type(list) == "table" and list or { list }
    local bds = {}
    for _, b in ipairs(list) do
        local bd, how = SHOT.bd(fam, tier, b)
        if not bd then SHOT.log("§377 对方出手 %s 档：子弹数据%s", tier, tostring(how)); return true end
        bds[#bds + 1] = bd
    end
    local loc = try("shot loc", function() return pup:K2_GetActorLocation() end)
    if not loc then SHOT.log("§377 对方出手 %s 档：读不到替身位置", tier); return true end
    local pose = not posed and fam.pose and fam.pose[tier]
    if pose and montageOf(pup) ~= pose then          -- §467 先摆出手动作，几帧后再生成
        local r0 = SHOT.aim(loc, tn)
        G.setControlRot(pup, r0); setYaw(pup, r0.Yaw)
        if G.montageByName then G.montageByName(pose, true) end
        local okP = playNamed(pup, pose)
        f.shot.poseUntil = tn + 0.6
        f.shot.defer = { sm = sm, at = tn + (fam.poseDelay or 0.1) }
        SHOT.log("§467 远端#%d 对方出手 %s 档：替身先播出手动作 %s（%s），%.2f 秒后生成", id, tier, pose, okP and "成功" or "失败", fam.poseDelay or 0.1)
        if okP then return true end
        f.shot.defer = nil                           -- 播不出就照旧马上生成
    end
    local rot0, aimHow = SHOT.aim(loc, tn)
    local y = math.rad(rot0.Yaw or 0)
    local at = { X = loc.X + math.cos(y) * SHOT.FWD, Y = loc.Y + math.sin(y) * SHOT.FWD, Z = loc.Z + SHOT.UP }
    local rot = SHOT.aim(at, tn)
    G.setControlRot(pup, rot); setYaw(pup, rot.Yaw)
    local tc = LO.targetingComp(pup)                 -- 子弹按锁定目标找人（BP_BulletTargetSelector_LockTarget）：同火枪 / 眼睛
    if tc then ZMX.tcLock(tc); if not NET.rlk then ZMX.tcUnlockAt = math.max(ZMX.tcUnlockAt or 0, tn + 3.0) end end
    f.shot.n = f.shot.n + 1
    for k, bd in ipairs(bds) do                      -- §427 独眼弓一档可以是好几支箭（P2 = 两支）
        local e, info = G.laserEmitterSpawn(inst, pup, at, rot, bd)
        if e and f.shot.mine then f.shot.mine[full(e)] = true end
        if fam.adopt then f.shot.adoptUntil = tn + fam.adopt end      -- §428 之后一小段新出的炮弹也算我们的
        SHOT.log("§377 对方出手 %s %s 档 → 远端#%d 替身第 %d 发%s：%s（%s；瞄 %s P%.0f Y%.0f）", mon, tier, id, f.shot.n,
            #bds > 1 and string.format("（第 %d / %d 支）", k, #bds) or "",
            e and G.emitterInfo(e) or "没生成", tostring(info), aimHow, rot.Pitch or 0, rot.Yaw or 0)
    end
    return true
end

-- §427 替身自己射出来的箭（不是按对方出手生成的）：当场收掉，免得多一箭 / 早一箭。返回 收掉几支
function SHOT.killNative(pup, id, f, tn)
    local fam, s = SHOT.FAM[f.name], f.shot
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    local n = 0
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and rawProp(b, "BulletStatus") == 2 and sameObj(rawProp(b, "BulletOwnerAvatar"), pup) then
            local key = full(b)
            if not s.mine[key] and not s.killed[key] and key:find(fam.nativeCls, 1, true) then
                -- §444 替身自己出手的窗口里（killUntil）不认领：11-25 不蓄力那一发对方 ~1.15 秒就出手，正好和替身自己
                -- 补的 Launch_NormalGreat 同一刻，认领窗口把替身那颗也记成"我们的" → 两颗炮弹两次爆炸（619 / 761，蓄满只有 560）。
                -- 我们生成的那颗已经在 s.mine 里，爆炸是 OverlapBullet（类名不带 TigerCannon_Bullet），都不会被误收
                if s.adoptUntil and tn <= s.adoptUntil and not (s.killUntil and tn <= s.killUntil) then   -- §428 刚按对方出手生成过：这颗算我们的
                    s.mine[key] = true
                    SHOT.log("§428 远端#%d %s 生成后新出现的 %s 记成对方出手那一发（不收）", id, f.name, key:match("^(%S+)") or key)
                else
                    s.killed[key] = true
                    if pcall(function() b:Deactivate(0.0) end) then n = n + 1 end
                end
            end
        end
    end
    if n > 0 then
        s.killN = (s.killN or 0) + n
        SHOT.log("§427 远端#%d %s 替身自己射了 %d 支箭（不是对方出手）→ 收掉（这一招共收 %d 支）", id, f.name, n, s.killN)
    end
    return n
end

-- 收：每帧（CHG.pupStep 里）：蓄力动作到点停住；替身自己出手了记一笔；等太久就收
function SHOT.pupStep(pup, id, f, tn)
    local s = f.shot
    if not s or s.done then return end
    local fam = SHOT.FAM[f.name]
    if not valid(pup) then s.done = true; return end
    if tn - s.at > (fam.endMax or SHOT.END_MAX) then SHOT.finish(pup, id, f, tn, "等太久没收到收招"); return end
    if fam.noSpin then                               -- §427 没等到收招、对方已经放了下一招 → 也收
        local nf = CHG.movedOn(pup, id, f)
        if nf then SHOT.finish(pup, id, f, tn, string.format("对方已放下一招 远端#%d %s", nf.id, tostring(nf.name))); return end
    end
    if s.defer and tn >= s.defer.at then             -- §467 出手动作摆好了 → 按对方那一档生成
        local d = s.defer
        s.defer = nil
        SHOT.onSub(pup, d.sm, tn, true)
    end
    local _, _, m, pos = LAT.activeMontage(pup)
    if fam.killNative then
        -- §467 快速蓄力（二重咆哮，替身自己放、nativeShot）在这一招之后放了：它的炮弹别当成这一招替身自己射的收掉
        --   （11-26 #194 等"共收 2 支"，快速蓄力只剩火地跳伤）
        local q = SHOT.quickAfter(id, f)
        if q then
            if not s.quickSeen then s.quickSeen = true; SHOT.log("§467 远端#%d %s 之后对方放了快速蓄力 远端#%d → 不再收炮弹", id, f.name, q) end
            s.killUntil, s.adoptUntil, s.poseUntil = nil, nil, nil
        end
        -- 替身动作换成出手动作 = 它自己射了：之后 KILL_WIN 秒里每帧找它自己的箭收掉（只在这段时间扫，不常驻）
        -- §467 我们自己播的出手动作（poseUntil）不算替身自己射：不开 killUntil（不然生成后认领不了），但照样扫、收替身漏出来的
        if not q and m ~= s.lastM and fam.shots[m or ""] and not (s.poseUntil and tn <= s.poseUntil) then s.killUntil = tn + (fam.killWin or SHOT.KILL_WIN) end   -- §444 虎炮 1.5 秒（11-25 #624 0.6 秒没扫到）
        if (s.killUntil and tn <= s.killUntil) or (s.adoptUntil and tn <= s.adoptUntil) or (s.poseUntil and tn <= s.poseUntil) then   -- §428 认领窗口里也扫
            s.killed = s.killed or {}; SHOT.killNative(pup, id, f, tn)
        end
    end
    if not s.paused then
        if m == fam.charge and pos and pos >= fam.pauseAt then
            local ok = G.montagePause(pup, true)
            s.paused = ok
            SHOT.log("§377 远端#%d %s 替身蓄力动作到 %.2f 秒 → 暂停 %s", id, f.name, pos, ok and "成功" or "失败")
        end
    elseif m ~= s.lastM and m ~= fam.charge then
        SHOT.log("§377 远端#%d %s 替身动作换成 %s%s", id, f.name, tostring(m),
            SHOT.byMon[m or ""] and "（替身自己出手了：暂停没拦住）" or "")
    end
    s.lastM = m
end

-- §467 这一招之后有没有同一家族、替身自己放的快速蓄力（nativeShot）；有 = 返回它的号
function SHOT.quickAfter(id, f)
    local key = SHOT.FAM[f.name] and SHOT.FAM[f.name].key
    for i, x in pairs(CHG.fired or {}) do
        local fam = SHOT.FAM[x.name]
        if i > id and x.nativeShot and fam and fam.key == key and x.at and f.at and x.at >= f.at then return i end
    end
    return nil
end

-- 收：收掉替身的这一招（先取消技能再停动作，免得恢复动作后它自己蓄满出手）
function SHOT.finish(pup, id, f, tn, why)
    local s = f.shot
    if not s or s.done then return end
    s.done = true
    local gone = valid(pup) and G.cancelAbilities(pup, function(n) return n == f.name end) or {}
    local m = valid(pup) and montageOf(pup)
    local cut = (m == SHOT.FAM[f.name].charge) and cutMontage(pup) or nil
    SHOT.log("§377 远端#%d %s %s：替身共 %d 发，取消技能 %s%s", id, f.name, why, s.n,
        #gone > 0 and table.concat(gone, ",") or "（已经没在放）", cut ~= nil and ("，停蓄力动作 " .. tostring(cut)) or "")
end

-- ============================================================ §446 黄金火铳连射第二发（Normal_02 → Normal_04）收方没伤害
-- 11-25 用户"原地连射、移动连射后的第二次连射都没有伤害"。"连射"= 点一下 GA_HuangJinHuoChong_Normal_02（第一发，
-- 子弹 BD_..._Normal_02_01），在它的接招窗口（放出约 0.95 秒）再点 → GA_HuangJinHuoChong_Normal_04（第二发，子弹
-- BD_..._Normal_02，时间线从 0.8 秒起跳、1.54 秒出子弹 = 放出后约 0.74 秒）。11-22–11-25 收方日志逐条对过：
--   单独放的 Normal_04（autohit，前面没有 Normal_02）6/6 中（11-22 21:41 三次那时还没有 §424 按住键，照样中）；
--   接在 Normal_02 后面的 Normal_04 14/14 没中（7 次"落空"，7 次观战没判定行），对方按 0.06–3.49 秒、§424 替身按住
--   IsHolding=true、§434 按满 1 秒都一样 → 和按没按住无关，只和"前面刚放过 Normal_02"有关（替身身上具体哪一步把
--   这发子弹弄没了还没查实，见 HANDOVER §446 的两个候选）。
-- 做法（同 §377 / §427：按对方出手由模组自己生成子弹）：接在 Normal_02 后面放出的 Normal_04，到 DUE 秒还没看到替身
-- 自己的火铳子弹（BP_Bullet_GuiChai_Black_Bullet_Common，所有者 = 替身）、这一招也还没判中 → 用这招技能实例生成
-- 一颗 BD_GA_HuangJinHuoChong_Normal_02（瞄你，瞄准组件锁你）。单独放的不碰（原生就中）。关掉：net/hjhc_off.txt
HJHC = { NAME = "GA_HuangJinHuoChong_Normal_04_C", PREV = "GA_HuangJinHuoChong_Normal_02_C",
         CHAIN = 2.0, SCAN_FROM = 0.45, DUE = 1.0, NB_WAIT = 0.5, CLS = "GuiChai_Black_Bullet",
         DIR = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/ShachiWeapon/HuangJinHuoChong/",
         BDN = "BD_GA_HuangJinHuoChong_Normal_02",
         OFF_FILE = (NET_DIR or "net") .. "/hjhc_off.txt", logN = 0, LOG_MAX = 80 }

function HJHC.log(fmt, ...)
    HJHC.logN = HJHC.logN + 1
    if HJHC.logN <= HJHC.LOG_MAX then out(fmt, ...) end
end

function HJHC.off()
    local f = io.open(HJHC.OFF_FILE, "r")
    if f then f:close(); return true end
    return false
end

-- 诊断：替身瞄准组件锁没锁着
function HJHC.lockState(pup)
    local tc = valid(pup) and LO and LO.targetingComp and LO.targetingComp(pup)
    if not tc then return "没有瞄准组件" end
    local ok, r = pcall(function() return tc:HasLockTarget() end)
    return ok and tostring(r) or "读不到"
end

-- 放之前（AIR.fire，INP.press 前）：记 Normal_02 的放出时刻；Normal_04 记下替身那时的状态（诊断）
function HJHC.before(pup, e, tn)
    if e.name == HJHC.PREV then CHG.hjLast02 = tn; return end
    if e.name ~= HJHC.NAME then return end
    local chained = CHG.hjLast02 ~= nil and tn - CHG.hjLast02 <= HJHC.CHAIN
    CHG.hjPend = { id = e.id, chained = chained }
    HJHC.log("§446 远端#%d %s 放之前：%s；替身 Normal_02 技能%s，动作 %s，瞄准组件锁定 %s", e.id, e.name,
        chained and string.format("接在 Normal_02 后面（%.2f 秒）", tn - CHG.hjLast02) or "单独放",
        (valid(pup) and LO.activeInstance(pup, HJHC.PREV)) and "还挂着" or "没了", tostring(montageOf(pup)), HJHC.lockState(pup))
end

-- 放成功（CHG.onFire 里，CHG.fired[id] 刚建）
function HJHC.onFire(pup, e, tn)
    if e.name ~= HJHC.NAME then return end
    local p = CHG.hjPend
    CHG.hjPend = nil
    if not (p and p.id == e.id and p.chained) or HJHC.off() then return end
    local f = CHG.fired[e.id]
    if not f then return end
    f.hj = { at = tn, inst = LO.activeInstance(pup, e.name), old = HJHC.bulletKeys(pup) }
end

-- 放出那一刻替身名下已经有的火铳子弹（第一发 Normal_02 留下的），之后不算"这一发自己出了子弹"
function HJHC.bulletKeys(pup)
    local keys = {}
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and sameObj(rawProp(b, "BulletOwnerAvatar"), pup) and full(b):find(HJHC.CLS, 1, true) then keys[full(b)] = true end
    end
    return keys
end

-- 替身自己的火铳子弹（这一招放出之后才出现的、还在飞的：BulletStatus = 2）
-- 11-25 双开：只看"名下有火铳子弹"时，第一发 Normal_02 留下的（状态 3 = 已结束）被当成第二发 → "不补" → 落空
function HJHC.nativeBullet(pup, old)
    local ok, l = pcall(function() return FindAllOf("BulletActorBase") end)
    for _, b in ipairs(ok and l or {}) do
        if valid(b) and rawProp(b, "BulletStatus") == 2 and sameObj(rawProp(b, "BulletOwnerAvatar"), pup)
            and full(b):find(HJHC.CLS, 1, true) and not (old and old[full(b)]) then return b end
    end
    return nil
end

HJHC.HIT_WAIT = 2.2     -- §473 我在重受击里时最多等到放出这么多秒再补
-- 每帧（CHG.pupStep）：SCAN_FROM–DUE 秒里看替身有没有自己出子弹；DUE 秒还没有、也没判中 → 补一颗
function HJHC.step(pup, id, f, tn)
    local h = f.hj
    if not h or h.done or not valid(pup) then return end
    local age = tn - h.at
    if age < HJHC.SCAN_FROM then return end
    local lh = NET.lastHit
    if lh and lh.r and lh.r.atk == id then
        h.done = true
        HJHC.log("§446 远端#%d %s 已经判中（替身自己的子弹打到了）→ 不补", id, f.name)
        return
    end
    -- §466（用户 11-29"原地射击第二发连射没有伤害判定"）：11-25 / 11-26 接在 Normal_02 后的 Normal_04 9 次全是"替身自己出了子弹 → 不补"，
    --   7 次落空——子弹出了但没打中（我还在第一发的重受击 Hit_Heavy 里；推断锁定点"角色位置 +40"不跟身体）。
    --   改成盯着这颗原生子弹：没了 / 飞了 NB_WAIT 秒还没判中、我也不在无敌 → 补一颗（每招一次）。日志写我当时的动作 / 高差
    local b = h.nb or HJHC.nativeBullet(pup, h.old)
    if b then
        if not h.nb then
            h.nb, h.nbAt = b, tn
            HJHC.log("§446 远端#%d %s 放出 %.2f 秒替身自己出了子弹 %s（状态 %s）→ 盯着看中没中", id, f.name, age,
                full(b):match("^(%S+)") or full(b), tostring(rawProp(b, "BulletStatus")))
        end
        local live = valid(b) and rawProp(b, "BulletStatus") == 2
        if live and tn - h.nbAt < HJHC.NB_WAIT then return end
        if tn - h.nbAt < 0.15 then return end
        local p1 = PEER and PEER.tgt and PEER.tgt()
        local pm = valid(p1) and montageOf(p1) or "?"
        local inv = (valid(p1) and G.tagsMatching and TOUCH) and G.tagsMatching(p1, TOUCH.INV_TAGS) or nil
        if type(inv) == "table" and next(inv) then
            h.done = true
            HJHC.log("§466 远端#%d 原生子弹没中，我在无敌（%s，动作 %s）→ 不补", id, table.concat(inv, ","), pm)
            return
        end
        -- §473 11-29 19:53–19:57 四次：原生子弹 / 0.9 秒补的那颗都落在我第一发的重受击 Hit_Heavy_*_F_D 里，一颗都不算伤害（约 0.15 秒就没了 = 碰到了被拒）；
        --   唯一中的是 1.27 秒补的那颗。我还在受击动作里就先不补，等离开受击或放出满 HIT_WAIT 秒再补
        if pm:find("_Hit_", 1, true) and age < HJHC.HIT_WAIT then
            if not h.hitWait then
                h.hitWait = tn
                HJHC.log("§473 远端#%d 原生子弹没中，我还在受击（%s）→ 等我离开受击再补（最多到放出 %.1f 秒）", id, pm, HJHC.HIT_WAIT)
            end
            return
        end
        local dz = "?"
        if valid(p1) then
            local a = try("hjhc dz", function() return pup:K2_GetActorLocation() end)
            local c = try("hjhc dz2", function() return p1:K2_GetActorLocation() end)
            if a and c then dz = string.format("%.0f", c.Z - a.Z) end
        end
        HJHC.log("§466 远端#%d 原生子弹%s没判中（我的动作 %s，高差 %s）→ 补一颗", id, live and "飞了一阵" or "没了", pm, dz)
    elseif age < HJHC.DUE then return end
    h.done = true
    local inst = LO.activeInstance(pup, f.name)
    if not inst and h.inst and valid(h.inst) then inst = h.inst end
    if not inst then HJHC.log("§446 远端#%d %s 放出 %.2f 秒没子弹，替身这招技能也没了 → 补不了", id, f.name, age); return end
    local fam = { dir = HJHC.DIR, tiers = { One = HJHC.BDN } }
    local bd, how = SHOT.bd(fam, "One")
    if not bd then HJHC.log("§446 远端#%d 补子弹：子弹数据%s", id, tostring(how)); return end
    local loc = try("hjhc loc", function() return pup:K2_GetActorLocation() end)
    if not loc then return end
    local rot0 = SHOT.aim(loc, tn)
    local y = math.rad(rot0.Yaw or 0)
    local at = { X = loc.X + math.cos(y) * SHOT.FWD, Y = loc.Y + math.sin(y) * SHOT.FWD, Z = loc.Z + SHOT.UP }
    local rot = SHOT.aim(at, tn)
    G.setControlRot(pup, rot); setYaw(pup, rot.Yaw)
    local lock0 = HJHC.lockState(pup)
    local tc = LO.targetingComp(pup)                 -- 子弹按锁定目标找人（BP_BulletTargetSelector_LockTarget）
    if tc then ZMX.tcLock(tc); if not NET.rlk then ZMX.tcUnlockAt = math.max(ZMX.tcUnlockAt or 0, tn + 3.0) end end
    local e, info = G.laserEmitterSpawn(inst, pup, at, rot, bd)
    HJHC.log("§446 远端#%d %s 接在 Normal_02 后面、放出 %.2f 秒替身没出子弹 → 补一颗 %s：%s（%s；锁定 %s → %s；P%.0f Y%.0f）",
        id, f.name, age, HJHC.BDN, e and G.emitterInfo(e) or "没生成", tostring(info), lock0, HJHC.lockState(pup),
        rot.Pitch or 0, rot.Yaw or 0)
end

end
