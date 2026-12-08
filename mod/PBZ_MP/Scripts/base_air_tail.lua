-- base_air_tail.lua —— 从 base_air.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ST, NET, MATCH, G, LO, NET_DIR, pathOf, valid = P__.ST, P__.NET, P__.MATCH, P__.G, P__.LO, P__.NET_DIR, P__.pathOf, P__.valid
local rawProp, short, sameObj, getP1, puppet, now, out, montageOf = P__.rawProp, P__.short, P__.sameObj, P__.getP1, P__.puppet, P__.now, P__.out, P__.montageOf
-- §255 刺骨混沌形态改走游戏自己的切形态招（11-12 第五、六轮复测 §248 探针）：
--   GE_Chaos_FireBuff 的 OngoingTagRequirements 要 CharacterState.AbilityState.ChaosBlade.Fire、RemovalTagRequirements 是
--   "没有 Fire 就撤" → 模组直接挂 GE 时 Fire 标签还没有，挂上立刻被撤（"成功"但 0 份），火 B 链 0/3。
--   Fire 标签是切形态招自己给的；GA_Hun_Chaos_SwitchFormFire 的 ActivationRequiredTags = .Ice、SwitchFormIce 要 .Normal（物理形态）、
--   SwitchFormPhysic 要 .Fire（资产逐招展开 2851–2885 + 探针读 CDO）。替身默认在 .Normal。
-- 现在：这一招要的形态（切形态招 = 它要的前一个形态）不在 → 按 Normal → Ice → Fire → Normal 放下一步的真切形态招，
--   排 PRETRY 等那个形态的标签出现再放原招（每步记 "§255切形态"，最多 3 步）；切不动就退回 §242 挂 GE 的老路。
--   net/chaos_real_off.txt 存在时整个不走（退回老路）。
CHR = { NEXT = { Normal = "Ice", Ice = "Fire", Fire = "Normal" },
        GA = { Ice = "GA_Hun_Chaos_SwitchFormIce_C", Fire = "GA_Hun_Chaos_SwitchFormFire_C", Normal = "GA_Hun_Chaos_SwitchFormPhysic_C" },
        PRE = { Fire = "Ice", Ice = "Normal", Normal = "Fire" },
        MAXSTEP = 3, MAXBUSY = 4, LOGS = 40, logs = 0 }
CHR.OFF = (NET_DIR or "net") .. "/chaos_real_off.txt"
function CHR.off()
    local f = io.open(CHR.OFF, "r")
    if f then f:close(); return true end
    return false
end
function CHR.log(...)
    if CHR.logs < CHR.LOGS then CHR.logs = CHR.logs + 1; out(...) end
end
-- §255.1 中间步不出伤害：为了让替身到对的形态而放的寒冰 / 混沌切形态斩，对方屏幕上没有这两招（11-16 12:27 日志：
-- 对方只出一招钢刃，替身先后放了 Skill_04 / Skill_05 / Skill_06）。放中间步前把替身攻击缩放置 0（LO.rescale 认 CHR.muted），
-- 原招真放之前恢复（base_replay 在 CHR.lead 返回"不用切了"时调 CHR.unmute）；最多 MUTE_MAX 秒自己到期。
CHR.MUTE_MAX = 3.0
CHR.muteUntil = nil
function CHR.muted(tn)
    return CHR.muteUntil ~= nil and type(tn) == "number" and tn < CHR.muteUntil
end
function CHR.mute(pup)
    CHR.muteUntil = now() + CHR.MUTE_MAX
    if LO and LO.rescale and valid(pup) then pcall(LO.rescale, pup, now()) end
end
function CHR.unmute(pup)
    if CHR.muteUntil == nil then return false end
    CHR.muteUntil = nil
    if LO and LO.rescale and valid(pup) then pcall(LO.rescale, pup, now()) end
    return true
end
function CHR.tag(f) return "CharacterState.AbilityState.ChaosBlade." .. f end
-- 替身现在的形态："Fire" / "Ice" / "Normal" / "none"；读不到标签返回 nil。切到一半两个都在时按新的算（Fire > Ice > Normal）
function CHR.cur(pup)
    if not G.tagsMatching then return nil end
    local ok, t = pcall(G.tagsMatching, pup, { CHR.tag("Fire"), CHR.tag("Ice"), CHR.tag("Normal") })
    if not ok or type(t) ~= "table" then return nil end
    local has = {}
    for _, x in ipairs(t) do has[tostring(x):match("(%a+)$") or ""] = true end
    return (has.Fire and "Fire") or (has.Ice and "Ice") or (has.Normal and "Normal") or "none"
end
-- 这一招要替身先在哪个形态：切形态招（不含 _SWT 版）= 它要的前一个形态；形态招 *_Fire_C / *_Ice_C / *_Physics_C = 那个形态
-- §345 切刀斩版（SwitchForm*_SWT，从别的武器切回刺骨时出的那刀）要的是**自己这个形态**（资产 ActivationRequiredTags，11-16 bp_decode：
--   Physic_SWT 要 .Normal、Fire_SWT 要 .Fire、Ice_SWT 要 .Ice），和不带 SWT 的切形态招（要前一个形态）不一样。
--   以前这里不管 SWT → 替身停在上一次的形态（11-16 是 Fire），对方切回来出 Physic_SWT，替身 5/5 放不出、只播画面没伤害
function CHR.need(use)
    local swt = use:match("^GA_Hun_Chaos_SwitchForm(%a+)_SWT_C$")
    if swt then return (swt == "Physic") and "Normal" or swt end
    local sw = use:match("^GA_Hun_Chaos_SwitchForm(%a+)_C$")
    if sw then return CHR.PRE[(sw == "Physic") and "Normal" or sw] end
    local f = use:match("^GA_Hun_Chaos_.+_(Fire)_C$") or use:match("^GA_Hun_Chaos_.+_(Ice)_C$") or use:match("^GA_Hun_Chaos_.+_(Physics)_C$")
    if f == "Physics" then return "Normal" end
    return f
end
function CHR.count(how, key)
    local _, c = tostring(how or ""):gsub(key, "")
    return c
end
-- §475（用户 11-30"AI 用刺骨混沌时特攻没有正确切形态"）：本地 AI / 木桩的"防御+重攻击"联机程序固定发 GA_Hun_Chaos_SwitchFormFire_C
--   （LocalAi.TrainingSpecial），重攻击 / 连段固定发 *_Physics_C。游戏里同一个按键按当前形态放不同的招：特攻 = 切到下一个形态
--   （物理 Normal → 寒冰 Ice → 混沌火 Fire → 物理，SwitchFormIce 要 Normal、Fire 要 Ice、Physic 要 Fire），重攻击放当前形态那一版。
--   以前替身拿到 SwitchFormFire：在物理形态时 CHR.lead 先静音放一步 SwitchFormIce 再放 Fire，下一次在 Fire 形态又要绕
--   Fire → Normal → Ice 两步静音再放 Fire（停在 Fire，每次特攻都"切到火"、中间两步没伤害），之后的 B 招又被 *_Physics_C 拉回物理。
--   现在：对方是本地 AI（NET.rai）时，切形态招（不含 _SWT 切刀斩版）按替身现在的形态换成"下一个形态"那一招，
--   形态招（*_Physics_C / *_Fire_C / *_Ice_C）换成现在形态那一版。真人对战照旧（对方屏幕上放的就是那一招）。
CHR.AI_SWITCH = { Normal = "GA_Hun_Chaos_SwitchFormIce_C", Ice = "GA_Hun_Chaos_SwitchFormFire_C", Fire = "GA_Hun_Chaos_SwitchFormPhysic_C" }
CHR.AI_SUFFIX = { Normal = "Physics", Ice = "Ice", Fire = "Fire" }
CHR.aiLogs = 0
function CHR.aiPick(pup, n)
    if type(n) ~= "string" or not n:find("^GA_Hun_Chaos_") or n:find("_SWT", 1, true) then return n end
    local isSwitch = n:find("^GA_Hun_Chaos_SwitchForm%a+_C$") ~= nil
    local stem = not isSwitch and (n:match("^(GA_Hun_Chaos_.+)_Physics_C$") or n:match("^(GA_Hun_Chaos_.+)_Fire_C$") or n:match("^(GA_Hun_Chaos_.+)_Ice_C$"))
    if not isSwitch and not stem then return n end
    if LO.chaosOff() or CHR.off() then return n end
    local cur = CHR.cur(pup)
    if cur == nil then return n end              -- 读不到标签：照联机程序发的放
    if cur == "none" then cur = "Normal" end      -- 替身默认物理形态（还没挂过形态标签）
    local alt = isSwitch and CHR.AI_SWITCH[cur] or (stem .. "_" .. CHR.AI_SUFFIX[cur] .. "_C")
    if alt ~= n and CHR.aiLogs < 20 then
        CHR.aiLogs = CHR.aiLogs + 1
        out("  §475 木桩刺骨混沌：替身现在 %s 形态，%s → %s（游戏里这一下按当前形态放的招）", cur, n, alt)
    end
    return alt
end
-- 返回 true = 已放下一步切形态招并排了 PRETRY（调用方直接返回"等前摇"）；false = 不用切 / 切不动（走老路）
function CHR.lead(pup, use, how, map, fire, n, sub)
    local need = CHR.need(use)
    if not need then return false end
    local cur = CHR.cur(pup)
    if cur == nil or cur == need then return false end
    if cur == "none" then
        CHR.log("  §255 混沌 %s 要 %s 形态，替身身上一个形态标签都没有 → 走老路挂 GE", use, need)
        return false
    end
    local steps = CHR.count(how, "§255切形态步")
    if steps >= CHR.MAXSTEP then
        CHR.log("  §255 混沌 %s：切了 %d 步还没到 %s（现在 %s）→ 走老路挂 GE", use, steps, need, cur)
        return false
    end
    local nxt = CHR.NEXT[cur]
    local ga = nxt and CHR.GA[nxt]
    if not ga or ga == use then return false end
    if not map[ga] then LO.give(pup, ga, map, true) end
    CHR.mute(pup)
    local ok = fire(ga)
    if not ok then
        -- 上一步的切形态动作还没放完时下一步可能被挡：隔 0.2 秒再试（最多 MAXBUSY 次），不算一步
        local busy = CHR.count(how, "§255切形态忙")
        if steps > 0 and busy < CHR.MAXBUSY then
            local q = PRETRY.push(pup, n, sub, (how or "") .. " §255切形态忙", 0.2, "混沌等上一步切形态放完")
            if q then
                CHR.log("  §255 混沌 %s：切 %s 形态的 %s 这会儿放不出（现在 %s，第 %d 次）→ 0.2 秒后再试", use, nxt, ga, cur, busy + 1)
                return true
            end
        end
        CHR.log("  §255 混沌 %s：要 %s 形态，切 %s 的 %s 放不出（现在 %s，替身有这招=%s）→ 走老路挂 GE",
            use, need, nxt, ga, cur, tostring(map[ga] ~= nil))
        return false
    end
    local q = PRETRY.push(pup, n, sub, (how or "") .. " §255切形态步", 0.35, "混沌先切" .. nxt .. "形态",
        { cond = function() return CHR.cur(pup) == nxt end, tries = 12, gap = 0.15 })
    CHR.log("  §255 混沌 %s 要 %s 形态（现在 %s）：先放真切形态招 %s（第 %d 步），等 %s 标签出现再放", use, need, cur, ga, steps + 1, nxt)
    return q and true or false
end

-- §255 替身补拔刀攻击天赋（GE_Talent_EnableDrawAttack → CharacterState.Talent.EnableDrawAttack；冲刺切刀斩要它）。每个替身一次
function LO.drawTalent(pup)
    if not (STD and STD.talentPath) then return false end
    local pp = pathOf(pup)
    if LO.drawTalFor == pp then return true end
    if G.tagsMatching then
        local ok, t = pcall(G.tagsMatching, pup, { "CharacterState.Talent.EnableDrawAttack" })
        if ok and type(t) == "table" and #t > 0 then LO.drawTalFor = pp; return true end
    end
    local ok = LO.applyGE(pup, STD.talentPath("EnableDrawAttack"), "§255 替身补拔刀攻击天赋（冲刺切刀斩要）")
    if ok then LO.drawTalFor = pp end
    return ok
end

-- §348 反过来的两招：切刀斩基类 BP_SwitchAttack_Base 要 CharacterState.Talent.EnableDrawAttack，但破军 SWT_02 / 紫冥剑 SWT
-- 把 Required 清空、改成 ActivationBlockedTags = EnableDrawAttack（资产 CDO，11-16 离线扫全部 GA 只有这两个）——
-- 没点拔刀攻击天赋的人切过去放的是这两招。替身身上有这个天赋（标准数值统一给 / §255 补的 / 生成时带的）就永远放不出
-- （11-16 假对手"§248 出招门槛 GA_Hun_PoJun_SWT_02_C：ActivationBlockedTags=CharacterState.Talent.EnableDrawAttack"）。
-- 对方发来这两招 = 对方没这个天赋 → 放之前先摘掉替身的天赋 GE，放完马上挂回（门槛只在激活那一刻查）
LO.DRAWBLK = { GA_Hun_PoJun_SWT_02_C = true, GA_Hun_ZiMingJian_New_SWT_C = true }
LO.drawDropN = 0
function LO.hasDrawTalent(pup)
    if not G.tagsMatching then return nil end
    local ok, t = pcall(G.tagsMatching, pup, { "CharacterState.Talent.EnableDrawAttack" })
    if not ok or type(t) ~= "table" then return nil end
    return #t > 0
end
-- 返回 true = 摘过（放完要调 LO.drawTalentBack 挂回）
function LO.drawTalentOff(pup, use)
    if not (LO.DRAWBLK[use] and STD and STD.talentPath) then return false end
    if LO.hasDrawTalent(pup) ~= true then return false end
    LO.removeGE(pup, STD.talentPath("EnableDrawAttack"))
    local still = LO.hasDrawTalent(pup)
    LO.drawTalFor = nil
    LO.drawDropN = LO.drawDropN + 1
    if LO.drawDropN <= 10 then
        out("  §348 %s 被拔刀攻击天赋挡着（对方没点这个天赋）：先摘替身的 GE_Talent_EnableDrawAttack%s（第 %d 次）", use,
            still and "——摘完标签还在（不是这个 GE 给的），照样试" or "，放完挂回", LO.drawDropN)
    end
    return true
end
function LO.drawTalentBack(pup)
    if not (STD and STD.talentPath) then return end
    LO.applyGE(pup, STD.talentPath("EnableDrawAttack"))
    LO.drawTalFor = pathOf(pup)
end

-- §242 混沌形态校验：换形态 / 放形态招之后隔 0.35 / 1.2 / 3 秒看一次 Buff、特效、形态标签还在不在，掉了就补。
-- 为什么：GE_Chaos_FrostEffect 自己有 TargetTagRequirements（要 CharacterState.AbilityState.ChaosBlade.Ice），
-- 和 FrostBuff 同一帧挂时 Ice 标签可能还没生效 → 返回"挂上成功"但下一帧被 GE 门槛撤掉，用户看不到冰特效。
-- 只补不撤；net/chaos_form_off.txt 存在时不动。日志前 20 条。
CHFX = { Q = {}, AT = { 0.35, 1.2, 3.0 }, TRIES = 3, LOGS = 20, logs = 0 }
function CHFX.log(...)
    if CHFX.logs < CHFX.LOGS then CHFX.logs = CHFX.logs + 1; out(...) end
end
function CHFX.note(pup, form)
    if not valid(pup) or not form then return end
    for _, q in ipairs(CHFX.Q) do
        if sameObj(q.pup, pup) then q.form, q.i, q.next = form, 1, now() + CHFX.AT[1]; return end
    end
    CHFX.Q[#CHFX.Q + 1] = { pup = pup, form = form, i = 1, next = now() + CHFX.AT[1] }
end
function CHFX.step(tn)
    if #CHFX.Q == 0 then return end
    local keep = {}
    for _, q in ipairs(CHFX.Q) do
        if not valid(q.pup) or LO.chaosOff() then
            -- 替身没了 / 开关关了就丢
        elseif tn < q.next then
            keep[#keep + 1] = q
        else
            local cnt = (G.geCounts and G.geCounts(q.pup)) or {}
            local buff, eff = LO.CHAOS_FORM[q.form], LO.CHAOS_EFFECT[q.form]
            local bn = buff and buff:match("([%w_]+)$")
            local en = eff and eff:match("([%w_]+)$")
            -- §345 漏改（11-22 日志"GE_Chaos_PhysicsBuff 1 份 / 标签不在 → 补 … 补了 3 次还是缺"）：物理形态标签叫 Normal
            local tags = G.tagsMatching and G.tagsMatching(q.pup, { "CharacterState.AbilityState.ChaosBlade." .. (q.form == "Physics" and "Normal" or q.form) })
            local tagOn = tags and #tags > 0
            local miss = {}
            -- §245 以形态标签为准（WeaponBuff 形态 GE 可能挂在武器 ASC 上，geCounts 看不见，但标签在）；
            -- 标签读不到才退回数份数。标签不在 = 形态真的掉了，走 LO.chaosForm（它会先补前置形态再挂、并清掉 wgeOn 的旧记录）。
            local need = (tags and not tagOn) or ((not tags) and bn and (cnt[bn] or 0) == 0)
            if bn and need then miss[#miss + 1] = bn end
            if en and (cnt[en] or 0) == 0 then miss[#miss + 1] = en end
            local tagTxt = tags and (tagOn and "标签在" or "标签不在") or "标签读不到"
            local upid = LO.CHAOS_UPG and LO.CHAOS_UPG[q.form]
            local un = upid and upid:match("([%w_]+)$")
            if upid and (cnt[un] or 0) == 0 then miss[#miss + 1] = un end
            if #miss > 0 then
                CHFX.log("§242 混沌形态校验 %s：%s %d 份 / %s %d 份 / %s → 补 %s（第 %d 次）", q.form,
                    bn or "-", cnt[bn] or 0, en or "-", cnt[en] or 0, tagTxt, table.concat(miss, "、"), q.i)
                if LO.wgeOn then LO.wgeOn[buff] = nil end
                if LO.chaosForm(q.pup, q.form, true) then
                    LO.wgeOn = LO.wgeOn or {}
                    LO.wgeOn[buff] = true
                end
            elseif q.i == 1 then
                CHFX.log("§242 混沌形态校验 %s：%s 1 份 / %s 1 份 / %s（都在）", q.form, bn or "-", en or "-", tagTxt)
            end
            if #miss == 0 or q.i >= CHFX.TRIES then
                if #miss > 0 then CHFX.log("!! §242 混沌形态校验 %s：补了 %d 次还是缺 %s（形态效果被游戏撤掉？）", q.form, q.i, table.concat(miss, "、")) end
            else
                q.i = q.i + 1
                q.next = tn + (CHFX.AT[q.i] or 3.0)
                keep[#keep + 1] = q
            end
        end
    end
    CHFX.Q = keep
end

-- §249 状态对比（只读，报告 §3.1 / §3.2 的下一步）：每场第 1 回合开打后 3 秒，比较我和替身身上
-- CharacterState.AbilityState.* / CharacterState.WeaponUpgrade.* 的标签，只列"我有、替身没有"的，前 3 次。
-- 不改同步逻辑；目的：先看 wge= 丢掉的到底是哪些标签，再决定要不要做 wtag=。
-- GetOwnedGameplayTags 实测拿不到（§14），所以用 G.geTags 从生效 GE 的 GrantedTags 里取；loose tag 看不到。
-- 事件触发：只在 enter("fight") 第 1 回合排一次（TAGD.schedule），到点由主循环调 TAGD.step，没有周期轮询。
TAGD = { MAX = 3, WAIT = 3.0, LOGS = 3, n = 0, due = nil, at = nil, id = nil, MAX_LOG = 40,
         ROOTS = { "CharacterState.AbilityState.", "CharacterState.WeaponUpgrade." } }
function TAGD.want(t)
    for _, r in ipairs(TAGD.ROOTS) do
        if t:sub(1, #r) == r then return true end
    end
    return false
end
function TAGD.schedule(tn)
    if TAGD.n >= TAGD.MAX then return end
    if MATCH.state ~= "fight" or MATCH.round ~= 1 or TAGD.due then return end
    TAGD.due, TAGD.at, TAGD.id = tn + TAGD.WAIT, tn, MATCH.id
end
function TAGD.step(tn)
    if not TAGD.due then return end
    if MATCH.state ~= "fight" then TAGD.due = nil; return end      -- 3 秒内回合结束 / 退出：作废
    if tn < TAGD.due then return end
    TAGD.due = nil
    TAGD.n = TAGD.n + 1
    local p1, pup = getP1(), puppet()
    if not (G.geTags and valid(p1) and valid(pup)) then
        out("§249 状态对比 #%d/%d：读不到（%s）", TAGD.n, TAGD.MAX, not G.geTags and "没有 G.geTags" or "玩家 / 替身无效")
        return
    end
    local okA, mine, srcA = pcall(G.geTags, p1)
    local okB, theirs = pcall(G.geTags, pup)
    if not (okA and type(mine) == "table" and okB and type(theirs) == "table") then
        out("§249 状态对比 #%d/%d：读不到标签（你 %s / 替身 %s）", TAGD.n, TAGD.MAX,
            okA and "读到" or tostring(mine), okB and "读到" or tostring(theirs))
        return
    end
    local setB, nm, nt = {}, 0, 0
    for _, t in ipairs(theirs) do
        if TAGD.want(t) then nt = nt + 1; setB[t] = true end
    end
    local diff = {}
    for _, t in ipairs(mine) do
        if TAGD.want(t) then
            nm = nm + 1
            if not setB[t] then diff[#diff + 1] = t end
        end
    end
    table.sort(diff)
    out("§249 状态对比 #%d/%d（对局#%s 第 1 回合开打后 %.1f 秒）：你有 %d 个状态标签 / 替身 %d 个；只列你有、替身没有的 %d 个",
        TAGD.n, TAGD.MAX, tostring(MATCH.id or "?"), tn - (TAGD.at or tn), nm, nt, #diff)
    for i = 1, math.min(#diff, TAGD.MAX_LOG) do
        local t = diff[i]
        out("  - %s（GE：%s）", t, (type(srcA) == "table" and srcA[t]) or "?")
    end
    if #diff > TAGD.MAX_LOG then out("  … 还有 %d 个（只列前 %d 个）", #diff - TAGD.MAX_LOG, TAGD.MAX_LOG) end
    if #diff == 0 then out("  （没有差）") end
end

function LO.snapLock(pup)
    local tc = LO.targetingComp(pup)
    local t = tc and ZMX.lockStruct(tc)
    if not t then return false end
    local ok, _, has = LO.tcSetLock(tc, t)
    if not NET.rlk then ZMX.tcUnlockAt = math.max(ZMX.tcUnlockAt or 0, now() + 1.5) end
    ST.snapLockN = (ST.snapLockN or 0) + 1
    if ST.snapLockN <= 5 then out("  Snap 前替身瞄准组件锁你：%s，HasLockTarget=%s（第 %d 次）", ok and "调用成功" or "失败", tostring(has), ST.snapLockN) end
    return ok and has == true
end

-- §192 紫冥剑飞剑对面只出不飞（HANDOVER §192）。资产（游戏包名字表，11-09 离线查）：DB（GA_Hun_ZiMingJian_New_DB）生成子弹
-- B_Hun_ZiMingJian_FlyingSword_Aim_Fast → BP_Hun_ZIMingJian_FlyingSword_Aim，挂在肩膀槽 ZiMingJian.HoldingFlyingSword.Slot1–7，
-- 用 WaitGameplayEventToActor 在主人身上等 ZiMingJian.FeiJian.FireInstantly，收到才 Fire 射出去（有 Fired? 标记）；
-- 发这个事件的只有五个收尾招 ABB / BBB / AAAAA / AABB / AAABB（技能里的 GAA_GameplayEvent 动作）。
-- 替身上飞剑生成了（DB 放得出），收尾招替身也放了，但剑没飞：事件没发到 / 没等到（推测，见 §192），Lua 发不了这个事件
-- （SendGameplayEventToActor 的 Payload 带 GameplayTagContainer，传了会崩，§19.20）。
-- 做法：替身放这五招时记下肩上有几把剑；WAIT 秒后还没 Fired? 的，调剑自己的 Fire 补射（游戏自己射过的不动）。
-- 日志写清"自己飞了几把 / 补射几把"，实测一次就知道原因在哪。net/fj_off.txt 存在 = 只记不补射
FJ = { FIN = { GA_Hun_ZiMingJian_New_ABB_C = true, GA_Hun_ZiMingJian_New_BBB_C = true, GA_Hun_ZiMingJian_New_AAAAA_C = true,
               GA_Hun_ZiMingJian_New_AABB_C = true, GA_Hun_ZiMingJian_New_AAABB_C = true },
       CLS = "BP_Hun_ZIMingJian_FlyingSword_Aim_C", FIRED = "Fired?", FIRE = "Fire", WAIT = 1.2, LOGS = 40, logs = 0,
       FLY = 1.5, win = nil, holdLogs = 0 }
FJ.OFF_FILE = NET_DIR .. "/fj_off.txt"

-- §370 飞剑打到我的时候，收尾招的判定窗口常常已经关了（用户 11-17"B 攻击产生的所有飞剑经常丢失判定"）：
-- 收尾招开窗口后 JUDGE_WIN 1.2 秒没掉血判落空、中过的多段累加也只等最后一段后 1.2 秒；飞剑却是收尾招放出 WAIT 1.2 秒后才补射
-- （游戏自己射也要在收尾招中途），再飞 0.3–1 秒才到（B_Hun_ZiMingJian_FlyingSword_Shoot：初速 500、追踪、第一段最多 1 秒）。
-- 窗口一关，飞剑掉的血不记在任何一招上（攻击方收不到"命中"，替身不播受击、招式统计里没有）。
-- 现在：收尾招放出时替身肩上有剑 → 记一个"飞剑在路上"的窗口（放招后 WAIT + FLY 秒），这段时间这一招的判定窗口 / 多段累加不过期
function FJ.live(id, tn)
    local w = FJ.win
    return w ~= nil and id == w.id and tn <= w.untilT
end
function FJ.holdLog(id, tn, what)
    local w = FJ.win
    if w.logged or FJ.holdLogs >= 30 then return end
    w.logged, FJ.holdLogs = true, FJ.holdLogs + 1
    out("§370 紫冥剑飞剑：远端#%d %s 放出 %.1f 秒，飞剑还在路上 → %s接着等到 %.1f 秒", id, w.name, tn - w.at, what, w.untilT - w.at)
end
-- netJudge：判定窗口到期时问一下（true = 接着等）
function FJ.keepJudge(j, tn)
    if not (j and FJ.live(j.id, tn)) then return false end
    FJ.holdLog(j.id, tn, "判定窗口")
    return true
end
-- netJudge：上一下中招的多段累加到期时问一下（true = 接着累加）
function FJ.holdHit(lh, tn)
    local id = lh and lh.r and lh.r.atk
    if not (id and FJ.live(id, tn)) then return false end
    FJ.holdLog(id, tn, "多段累加")
    return true
end

function FJ.log(...)
    if FJ.logs < FJ.LOGS then FJ.logs = FJ.logs + 1; out(...) end
end
function FJ.off()
    local f = io.open(FJ.OFF_FILE, "r")
    if f then f:close(); return true end
    return false
end

function FJ.onFire(pup, e, tn)
    if not FJ.FIN[e.name] then return end
    local s = LO.bulletsOf(pup, FJ.CLS, FJ.FIRED)
    FJ.pend = { id = e.id, name = e.name, at = tn, n = #s }
    if #s > 0 then FJ.win = { id = e.id, name = e.name, at = tn, untilT = tn + FJ.WAIT + FJ.FLY } end   -- §370
    FJ.log("紫冥剑飞剑：远端#%d %s，替身肩上 %d 把", e.id, e.name, #s)
    if #s > 0 and not FJ.probed then
        FJ.probed = true
        FJ.log("  紫冥剑飞剑：剑上带 Fire 的函数 %s", table.concat(LO.funcsLike(s[1].actor, "Fire"), " "))
    end
end

function FJ.step(pup, tn)
    local p = FJ.pend
    if not p or tn - p.at < FJ.WAIT then return end
    FJ.pend = nil
    local s = LO.bulletsOf(pup, FJ.CLS, FJ.FIRED)
    local left = {}
    for _, b in ipairs(s) do if b.fired == false then left[#left + 1] = b.actor end end
    if #left == 0 then
        FJ.log("  紫冥剑飞剑：远端#%d %.1f 秒后肩上还剩 %d 把，没有待射的（放招时 %d 把）", p.id, FJ.WAIT, #s, p.n)
        return
    end
    if FJ.off() then
        FJ.log("  紫冥剑飞剑：远端#%d %d 把没射（有 net/fj_off.txt，不补射）", p.id, #left)
        return
    end
    local ok, err = 0, nil
    for _, a in ipairs(left) do
        local okF, e = LO.callNoArg(a, FJ.FIRE)
        if okF then ok = ok + 1 else err = e end
    end
    FJ.log("  紫冥剑飞剑：远端#%d %s %.1f 秒后 %d 把没射，补调 Fire：成功 %d%s", p.id, p.name, FJ.WAIT, #left, ok,
        err and ("，失败 " .. tostring(err)) or "")
end

function ZMX.step(pup, tn)
    FJ.step(pup, tn)                     -- §179
    if tn < ZMX.p1LockUntil or NET.rlk then ZMX.p1Lock(true, "每帧放到胸口") end     -- §132 对方锁你时一直放（替身瞄准组件锁的是它）
    if ZMX.tcUnlockAt and tn >= ZMX.tcUnlockAt then          -- 火枪锁的你：对方其实没锁你 → 撤掉，免得替身别的招也追着你
        ZMX.tcUnlockAt = nil
        local tcU = not NET.rlk and LO.targetingComp(pup)
        if tcU then LO.tcStop(tcU); ZMX.log("  紫冥剑：火枪打完，对方没锁定你，撤掉替身瞄准组件的锁定") end
    end
    local c = ZMX.cur
    if not c then return end
    local el = tn - c.at
    if el < ZMX.PAUSE_AT and not c.paused then return end
    local alive = LO.activeInstance(pup, ZMX.CLS) ~= nil
    local m = montageOf(pup)
    if c.watch and tn >= c.watch.at then
        ZMX.log("  紫冥剑实验：调 %s 后 %.2f 秒替身动作 %s，技能还在=%s", c.watch.fn, tn - c.watch.t0, m ~= "" and m or "（没动作）", tostring(alive))
        local inst = alive and LO.activeInstance(pup, ZMX.CLS)
        if inst then ZMX.log("  紫冥剑实验：调完后技能变量 %s", LO.propsLike(inst, ZMX.STATE)) end
        if c.paused and m:find("Summon_Start", 1, true) then       -- 停着调没反应：继续播，看技能自己往下走成什么
            G.montagePause(pup, false); c.paused = false
            ZMX.log("  紫冥剑实验：动作没换，起手继续播")
        end
        c.watch = nil
    end
    if not ZMX.NO_PAUSE and not c.paused and not c.summoned then
        if m:find("Summon_Start", 1, true) and alive then
            local ok = G.montagePause(pup, true)
            c.paused = ok
            ZMX.log("紫冥剑实验：远端#%d 放出 %.2f 秒，停住起手 %s：%s", c.id, el, m, ok and "成功" or "失败")
            local inst = LO.activeInstance(pup, ZMX.CLS)
            if inst then ZMX.log("  紫冥剑实验：停住时技能变量 %s", LO.propsLike(inst, ZMX.STATE)) end
            if not ok then ZMX.finish(pup, "停不住", tn) end
        else
            ZMX.finish(pup, string.format("没来得及停：动作 %s，技能还在=%s", m ~= "" and m or "（没动作）", tostring(alive)), tn)
        end
        return
    end
    if tn >= c.nextLog then
        c.nextLog = tn + 0.5
        ZMX.log("  紫冥剑实验：停着 %.1f 秒，动作 %s，技能还在=%s", el, m ~= "" and m or "（没动作）", tostring(alive))
    end
    if not alive then ZMX.finish(pup, "技能自己没了", tn)
    elseif el > ZMX.HOLD_MAX then ZMX.finish(pup, "等满 " .. ZMX.HOLD_MAX .. " 秒", tn) end
end

-- 收到对方的召唤动作：Gun / JinGua / TieChi → 调替身 DB 实例的 TrySummon*。返回 true, 日志用的说法 = 调用方不再照播动作
function ZMX.onSub(pup, sm, tn)
    local kind = sm:match("Summon_(%a+)_%d")
    local fn = kind and ZMX.FN[kind]
    if not fn and ZMX.SKIP_LOOP and ZMX.cur and sm:find("_Loop", 1, true) then return true, "实验中不照播（让技能自己走）" end
    if not PEER.on then GDMG.onSub("op", sm, tn) end      -- §212 对方的锤 / 伞 / 反击：这段时间火枪的命中不按每发算（§223 观战不记伤害）
    -- §184 火枪冷却（挨打方为准）：对方上一把火枪还在场 / 收掉后没过冷却 → 替身不召、也不照播动作（第三个返回值 = 跳过）。
    -- §223 观战不挡：规则对战双方那边已经执行过，发来的就是真召出来的（GCD 也不是每个观战替身一份）
    if kind == "Gun" and not PEER.on then
        local why = GCD.blockOp(tn)
        if why then return true, why, true end
    end
    if not fn or ZMX.off() then return false end
    local inst = LO.activeInstance(pup, ZMX.CLS)
    if not inst then
        ZMX.log("紫冥剑实验：对方召唤 %s，替身的 DB 已经没了，照播动作", sm)
        return false
    end
    local c = ZMX.cur
    ZMX.log("  紫冥剑实验：调之前技能变量 %s（替身动作 %s）", LO.propsLike(inst, ZMX.STATE), montageOf(pup))
    if kind == "Gun" then ZMX.p1Lock(false, "召唤火枪时"); ZMX.p1LockUntil = tn + 3.0 end
    local tc, tcKey = LO.targetingComp(pup)
    if not ZMX.tcProbed then
        ZMX.tcProbed = true
        out("紫冥剑实验：替身瞄准组件 %s；带 Lock 的函数：%s；属性：%s", tc and (tcKey .. " " .. short(pathOf(tc))) or "没有",
            tc and table.concat(LO.funcsLike(tc, "Lock"), " ") or "-", tc and LO.propsLike(tc, { "Lock", "Target" }) or "-")
        if tc then out("紫冥剑实验：SetLockTarget 参数 %s；GetLockTarget 参数 %s", LO.paramTypes(tc, "SetLockTarget"), LO.paramTypes(tc, "GetLockTarget")) end
    end
    -- 2026-11-07 真人对战火枪还是打头顶：对方没硬锁你（lk=0）时以前不锁 → 替身火枪没目标平射。对方那边不锁也有软锁定，
    -- 1v1 场上敌人只有你，他的火枪照样瞄你 → 召唤火枪时不管 lk 都锁你，3 秒后对方还是没锁你就撤掉
    if tc and (NET.rlk or kind == "Gun") then
        ZMX.tcLock(tc)
        if not NET.rlk then ZMX.tcUnlockAt = tn + 3.0 end
    end
    local flag = ZMX.FLAG[kind]
    local okF = pcall(function() inst[flag] = false end)
    ZMX.log("  紫冥剑实验：%s 写成 false %s，读回 %s", flag, okF and "成功" or "失败", tostring(rawProp(inst, flag)))
    local ok, err = LO.callNoArg(inst, fn)
    if ok then
        ST.pupAtkAt = tn                 -- 召唤也算出招：对方锁定你时接下来 ATK_HOLD 秒对准你
        if BAL.active() then BAL.noteSummon(ZMX.CLS, tn) end   -- §177 锤枪伞打你时按 DB 的系数算
        if kind == "Gun" and not PEER.on then GCD.onSummon("op", tn); GDMG.onGun("op", c and c.id, tn) end   -- §184 替身召出火枪：开始看它什么时候收掉；§212 记是哪次 DB
    end
    ZMX.log("紫冥剑实验：对方召唤 %s → 替身 DB 调 %s：%s", sm, fn, ok and "调用成功" or ("失败 " .. tostring(err)))
    if c then
        c.watch, c.summoned = { at = tn + 0.3, t0 = tn, fn = fn }, true
        c.at = tn - ZMX.PAUSE_AT       -- 再给一段 HOLD_MAX，对方可能接着召唤下一件
    end
    return ok, ok and "已调技能召唤" or nil
end

end
