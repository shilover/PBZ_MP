-- base_wrules_misc.lua —— 从 base_wrules.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ST, NET, MATCH, G, valid, rawProp, getP1, puppet = P__.ST, P__.NET, P__.MATCH, P__.G, P__.valid, P__.rawProp, P__.getP1, P__.puppet
local now, cutMontage, out, attrOf, montageOf = P__.now, P__.cutMontage, P__.out, P__.attrOf, P__.montageOf
-- ============================================================ §426 招式冷却（武器平衡的一部分：平衡表 cooldown 行里 GA_ 开头的键 = 那一招的冷却秒数）
-- 用户（11-24）：对手双刃"第四段 BBBB → 闪避取消 → 再 BBBB"循环（14:27 那局 18 秒 24 次、打中 98 下，被连到死），
-- "这招也像紫冥的火枪一样加个cd"——定 5 秒、跟武器平衡走（不加房间设置）。
-- 规则：放出来那一刻起算 N 秒，冷却里再放：
--   出手方（本机，netSend 看到我新出现的这招）→ K2_CancelAbility 只取消这一个、动作停掉、这招扣的杀气写回、不发给对方，屏幕提示；
--   挨打方（替身，AIR.fire）→ 按收到的事件算对方的冷却（留 TOL），还剩 > TOL 秒就不放（对方是旧版也挡得住）。
-- 只在对局交手中、武器平衡开着时管（DCD.on()）；清零跟着 DCD.reset（每回合倒计时 / 对局结束 / 换对手 / 换世界）。
-- 多人房的对手替身走 PEER（观战式重放），对方那一侧不挡，只靠出手方这一侧拦（同 §184 火枪）。
MCD = { TOL = 0.3, HINT = 1.5, LOGS = 60, logs = 0, me = {}, op = {}, hintTill = 0, hintName = nil, n = { me = 0, op = 0 } }
function MCD.log(...)
    if MCD.logs < MCD.LOGS then MCD.logs = MCD.logs + 1; out(...) end
end
-- §435 冷却组（用户 11-24："绝影 轻重重 / 轻轻轻重重（用户说的"轻轻重重重"，资产里没有 AABBB）/ 重重重重 最后一下重击触发的追踪攻击
-- 冷却 1 秒、这几招统一"；追踪 = 判定 BD_GA_Hun_Double_JueYing_Shadow_Slash_v3，只在这几招里，挡不了单独一下 → 用户定挡整招）。
-- 组里任一招放出就整组进冷却；平衡表 cooldown 行写组名（JueYingTrack = 1），组名不是 GA_ 开头。原来 BBBB 单独 5 秒撤掉（用户定）。
MCD.GROUP = { GA_Hun_Double_ABB_C = "JueYingTrack", GA_Hun_Double_AAABB_C = "JueYingTrack", GA_Hun_Double_BBBB_C = "JueYingTrack" }
function MCD.key(n) return MCD.GROUP[n] or n end      -- 计时 / 查表用的键：组里的招用组名
function MCD.sec(n)         -- 这一招冷却几秒：不是表里的招 / 不在交手里 / 武器平衡关着 = 0
    if type(n) ~= "string" or n:sub(1, 3) ~= "GA_" then return 0 end
    local v = BAL.COOLDOWN and (BAL.COOLDOWN[n] or (MCD.GROUP[n] and BAL.COOLDOWN[MCD.GROUP[n]]))
    if not v or v <= 0 or not BAL.on or not DCD.on() then return 0 end
    return v
end
function MCD.reset(why)
    local had = next(MCD.me) or next(MCD.op)
    MCD.me, MCD.op, MCD.hintTill, MCD.hintName = {}, {}, 0, nil
    if had then MCD.log("§426 招式冷却清零（%s）", why or "-") end
end
-- 招名 → 动作里找的那一截（GA_Hun_Double_BBBB_C → Double_BBBB）
function MCD.core(n) return (n:gsub("^GA_Hun_", ""):gsub("^GA_", ""):gsub("_C$", "")) end
-- 出手方：netSend 看到我新出现的技能时调；冷却里拦了返回 true（调用方不发这招）
function MCD.check(p1, n, tn)
    local sec = MCD.sec(n)
    if sec <= 0 then return false end
    local exp = MCD.me[MCD.key(n)]
    if not exp or tn >= exp then
        MCD.me[MCD.key(n)] = tn + sec
        MCD.log("§426 招式冷却：我放了 %s，%g 秒内不能再放", n, sec)
        return false
    end
    local gone = G.cancelAbilities(p1, function(x) return x == n end)
    local m = montageOf(p1) or ""
    local cut = m:find(MCD.core(n), 1, true) and cutMontage(p1)
    local back = ""
    local sh = attrOf(p1, "Shachi")
    if sh and NET.prevSh and sh < NET.prevSh - 0.01 then
        local ok = DCD.setSh(p1, NET.prevSh)
        back = string.format("，杀气 %.0f→%.0f %s", sh, NET.prevSh, ok and "写回" or "没写回成")
    end
    MCD.hintTill, MCD.hintName = tn + MCD.HINT, n
    MCD.n.me = MCD.n.me + 1
    MCD.log("§426 招式冷却：%s 还剩 %.1f 秒 → %s%s%s，不发给对方（第 %d 次）", n, exp - tn,
        #gone > 0 and ("已取消 " .. table.concat(gone, ",")) or "没取消到实例", cut and "，动作已停" or "", back, MCD.n.me)
    return true
end
-- 挨打方：对方发来的这招在对方冷却里就不放，返回 true
function MCD.puppet(e, tn)
    local n = e and e.name
    local sec = MCD.sec(n)
    if sec <= 0 then return false end
    local exp = MCD.op[MCD.key(n)]
    if exp and tn < exp - MCD.TOL then
        MCD.n.op = MCD.n.op + 1
        MCD.log("§426 对方招式冷却中：远端#%s %s 还剩约 %.1f 秒 → 替身不放（第 %d 次）", tostring(e.id), n, exp - tn, MCD.n.op)
        return true
    end
    MCD.op[MCD.key(n)] = tn + sec
    return false
end
-- 屏幕提示（对局 HUD）：拦了之后 HINT 秒内显示还剩几秒
function MCD.hintRows(tn)
    if tn >= MCD.hintTill or not MCD.hintName then return nil end
    local l = (MCD.me[MCD.key(MCD.hintName)] or 0) - tn
    if l <= 0 then return nil end
    local c = math.ceil(l)
    local nm = MCD.core(MCD.hintName)
    return { { string.format("%s 冷却中 还剩 %d 秒", nm, c), string.format("%s COOLDOWN %ds", nm, c) } }
end

-- ============================================================ §200.11 切武器保持杀气（武器平衡的一部分：平衡表 cost.SwitchKeepShachi）
-- 用户（11-10）："原版的切换武器就回满杀气这一条，能改成切换武器继承当前杀气状态么"。
-- 原版机制（HANDOVER §200.11.1）：游戏通用规则，不是天赋 / 武器效果——Game.locres Tutorial_Weapon_3"更换武器可以回满全部杀气"、
--   UI_Tutorial_04"切换武器会恢复一定的杀气，但有一小段的冷却时间"；日志里切刀斩（GA_Hun_*_SWT*，切武器触发的那招）同一秒杀气跳到上限（Shachi_Max），
--   不是每把武器各存一份（跳到的总是上限，不是那把武器上次的值）。
-- 做法：每次发包读杀气时（SWK.frame），看到杀气跳到上限、并且同时（PEND 秒内）有切武器的证据（新出现的切刀斩技能 / 武器组当前序号变了），
--   就把杀气写回切之前的值（上一次发包时的值，减去这期间闪避扣掉的），走游戏的改属性函数。一次切武器只写回一次。
-- 写回后发包的 sh= 就是写回后的值，对方的 Boss 血条跟着对。只在房间设置"切武器保持杀气"开着（11-16 起，以前看武器平衡）、对局交手中；SwitchKeepShachi = 0 关掉
-- §337 "跳到上限"放宽到差 NEAR 点以内（11-15 玩家日志 22:07:38：破防挣脱后切到妖锯，杀气 250 → 796，上限 800，
--   同一帧被扣掉了几点，以前要求差 1 点以内 → 没认出来、没写回，杀气一直是满的）。误判靠"PEND 秒内有切武器证据"挡住
SWK = { PEND = 0.35, NEAR = 40, IDX_EVERY = 8, LOGS = 40, logs = 0, k = 0, last = nil, idx = nil, swtAt = -100, pend = nil, n = 0 }
function SWK.on() return DCD.on() and BAL.on and NET.flagNow("swk") and BAL.cost("SwitchKeepShachi") ~= 0 end     -- 11-16 房间设置"切武器保持杀气"（以前看武器平衡）
-- 切武器触发的切刀斩（Ability.Action.Hun.Weapon.Switch.*）：GA_Hun_<武器>_SWT*；不算：混沌切形态斩 SwitchForm*（不切武器，自带回杀气升级）、教学 / UI 版
function SWK.isSwitch(n)
    return n:find("^GA_Hun_") ~= nil and n:find("_SWT", 1, true) ~= nil and not n:find("SwitchForm", 1, true)
        and not n:find("SWT_UI", 1, true) and not n:find("Tutorial", 1, true)
end
-- netSend 新出现的技能里调：记下切武器的时刻
function SWK.note(n, tn) if SWK.isSwitch(n) then SWK.swtAt = tn end end
function SWK.reset() SWK.last, SWK.idx, SWK.swtAt, SWK.pend = nil, nil, -100, nil end
-- 每次发包（读完杀气后）调：返回这一包要发的杀气（写回了就是写回后的）
function SWK.frame(p1, tn, sh, shm)
    local debit = DCD.debit or 0
    DCD.debit = 0
    if not SWK.on() or not sh then SWK.reset(); return sh end
    SWK.k = SWK.k + 1
    local idxNow
    if SWK.idx == nil or SWK.pend or SWK.k % SWK.IDX_EVERY == 0 then idxNow = LO.curIndex(p1) end
    if SWK.pend then SWK.pend.want = math.max(0, SWK.pend.want - debit) end
    if SWK.last and shm and sh + debit >= shm - SWK.NEAR and sh + debit > SWK.last + 1 then     -- 这一包里闪避先扣过的也算回去；§337 差 NEAR 以内算到上限
        SWK.pend = { at = tn, want = math.max(0, SWK.last - debit), from = SWK.last }    -- 跳到上限：等切武器的证据
        if not idxNow then idxNow = LO.curIndex(p1) end
    end
    local p = SWK.pend
    if p then
        local why = (tn - SWK.swtAt <= SWK.PEND and "切刀斩") or (idxNow and SWK.idx and idxNow ~= SWK.idx and "武器序号变了") or nil
        if why then
            SWK.pend, SWK.swtAt = nil, -100
            SWK.n = SWK.n + 1
            local ok, msg = DCD.setSh(p1, p.want)
            if ok then sh = p.want end
            if SWK.logs < SWK.LOGS or not ok then
                SWK.logs = SWK.logs + 1
                out("§200.11 切武器保持杀气（%s）：杀气 %.0f → 上限 %.0f → %s %.0f（第 %d 次）", why, p.from, shm or -1,
                    ok and "写回" or ("!! 没写回成（" .. tostring(msg) .. "）"), p.want, SWK.n)
            end
        elseif tn - p.at > SWK.PEND then
            SWK.pend = nil      -- 跳到上限但没有切武器（破防回满 / 喝药 …）：不管
        end
    end
    if idxNow then SWK.idx = idxNow end
    SWK.last = sh
    return sh
end

-- ============================================================ §372 斩马刀重击自伤（交手中不扣自己血）+ 充能显示重绑
-- 游戏怎么做的（资产 + 游戏界面脚本，11-17 查，HANDOVER §372）：
--   · 重击一路（B / BB / AB / AAB / AAAB / B_Dash / Air_B …）的父类蓝图 GA_Hun_ZhanMa_HeavyAttack_Base：角色挂上
--     CharacterState.AbilityState.ZhanMa.DrawBlood 时，算 Health_Max × HealthCostPercent（蓝图变量，B 0.1 / BB 0.15 / AB 0.2 /
--     AAB 0.225 / AAAB 0.25 …），> 0 就给自己发游戏事件 GameplayEvent.Ability.ZhanMa.HeavyAttackVirtualDamage；
--   · 武器被动 GA_ZhanMa_Passive（原生 GA_ZhanMa_PassiveBase）收到后记进"虚血"充能对象 VirtualDamages（UIChargeObject，
--     TableRow = ZhanMa_VirtualDamage），血量不动；VirtualDamageDealtDelay 12 秒后一次性结算成真掉血（挨打 / 轻击吸血会提前结算 / 回补）。
--   v0.34.3 玩家日志 11:56:14–19 AB + B + BB + B → 11:56:31 "★ 血量 3086.0 -> 1388.7 (-1697.3)" = (0.2+0.1+0.15+0.1) × 3086，
--   最后一次重击后正好 12 秒。打替身吸不到血（游戏规则：对人偶无效，§37），虚血一点回补不了，全额结算 → 能直接打输。
-- 旧版把重击虚血比例写成 0、结算延迟拉到 1 小时。发现旧值时恢复原版。
ZMC = { PAT = "^GA_Hun_ZhanMa_", PROP = "HealthCostPercent", LOGS = 40, logs = 0, checked = {},
        DELAY_PROP = "VirtualDamageDealtDelay", LEGACY_DELAY = 3600, DEF_DELAY = 12,
        -- 游戏数据（_tools/gasgraph/招式技能字段.jsonl，build 26266538）：读到的默认对象已经是 0（上次没写回 / 重载了模组）时按这个写回
        DEF = { GA_Hun_ZhanMa_HeavyAttack_Base_C = 0.05, GA_Hun_ZhanMa_B_C = 0.1, GA_Hun_ZhanMa_BB_C = 0.15, GA_Hun_ZhanMa_AB_C = 0.2,
                GA_Hun_ZhanMa_AAB_C = 0.225, GA_Hun_ZhanMa_AAAB_C = 0.25, GA_Hun_ZhanMa_B_Dash_C = 0.1, GA_Hun_ZhanMa_B_DashDraw_C = 0.1,
                GA_Hun_ZhanMa_B_Draw_C = 0.1, GA_Hun_ZhanMa_B_Snap_C = 0.1, GA_Hun_ZhanMa_Air_B_C = 0.1, GA_Hun_ZhanMa_Air_B_Draw_C = 0.1 } }
function ZMC.log(...)
    if ZMC.logs < ZMC.LOGS then ZMC.logs = ZMC.logs + 1; out(...) end
end
-- §485 这一局的伤害倍率（0..1）：自伤和每秒回虚血都跟着它（用户 12-01："不然进攻的风险会随伤害倍率增加而增加"）
function ZMC.dm()
    local ok, pct = pcall(function() return NET.dmgNow and NET.dmgNow() or 100 end)
    pct = (ok and tonumber(pct)) or 100
    if pct <= 0 then pct = 100 end
    return pct / 100
end
-- §483 读到的当前值 → 原值：比游戏数据小（= 我们缩过：× COST_SCALE × 伤害倍率，上次没写回 / 重载了模组）或 <= 0 按游戏数据
function ZMC.origOf(n, cur)
    local def = ZMC.DEF[n]
    if type(cur) == "number" and cur > 0 then
        if def and cur < def - 1e-6 then return def end
        return cur
    end
    return def
end
-- §483 / §485 交手中要写的值：原值 × COST_SCALE × 这一局的伤害倍率（没原值的写 0）
function ZMC.target(n)
    local o = ZMC.orig[n] or ZMC.DEF[n]
    return o and o * ZMC.COST_SCALE * ZMC.dm() or 0
end
function ZMC.inMatch()
    return MATCH.role ~= nil or (BASEHOOK ~= nil and BASEHOOK.inMp ~= nil and BASEHOOK.inMp()) == true
end
-- 一个对象（默认对象 / 实例）的 HealthCostPercent 写成 v：返回 改了几个, 失败几个（本来就是 v 的不算）
function ZMC.setOn(o, v, cur)
    if cur == nil then cur = rawProp(o, ZMC.PROP) end
    if type(cur) ~= "number" then return 0, 0 end
    if math.abs(cur - v) < 1e-6 then return 0, 0 end
    local ok = pcall(function() o[ZMC.PROP] = v end)
    local now2 = rawProp(o, ZMC.PROP)
    if ok and type(now2) == "number" and math.abs(now2 - v) < 1e-6 then return 1, 0 end
    return 0, 1
end
function ZMC.shortName(n) return (n:gsub("^GA_Hun_ZhanMa_", ""):gsub("_C$", "")) end
local function instList(n)
    local ok, list = pcall(function() return LO.liveInsts and LO.liveInsts(n) or {} end)
    return ok and type(list) == "table" and list or {}
end
-- §500.1 12-06 用户定：交手中重击自伤 = 原值 × 100% × 这一局伤害倍率（吸血补偿按伤害算，伤害已经乘过倍率；自伤也跟着乘）。
-- 0.35.06 合并时 §485 的"交手中缩小"被换成只写回原值，交手里一直是原版满额（12-06 本地 AI：B 一下结算 -308.6 = 满血 10%）。
-- scale = nil / 1 → 写回游戏数据（对局外）；< 1 → 写 原值 × scale。只动技能格里的默认对象 / 实例（+ 刚放出的那个类）。
-- 返回 改了几处, 失败几处
function ZMC.restore(p1, why, name, scale)
    if not valid(p1) then p1 = getP1() end
    scale = tonumber(scale) or 1
    -- §529 开打那一帧约 100 ms 几乎全在这里（12-09 真人对决：两边都没拿斩马刀）：读一遍技能格（~161 个取类名）、
    --   FindAllOf("GA_ZhanMa_Passive_C")（扫全局对象表）、StaticFindObject 被动默认对象（类没加载 ~31 ms，§498），每回合倒计时 + 开打各一次。
    --   手上 / 影武都不是斩马刀（手上的还没读到 = 不知道，照旧走全程）、之前也没缩过（ZMC.scaled / ZMC.touched 都空）、
    --   不是"放了某个斩马刀招"那条 → 没有要改 / 要写回的，整段跳过。
    --   交手中换到斩马刀（main.lua，那时手上就是了）、对局结束写回（缩过就有 scaled）照旧走全程。
    local wc = NET and NET.wcStr
    if not name and wc ~= nil and not ZMC.scaled and next(ZMC.touched) == nil then
        local wcs = NET and NET.wcsStr
        local zm = tostring(wc):find("ZhanMa", 1, true) or (wcs and tostring(wcs):find("ZhanMa", 1, true))
        if not zm then
            ZMC.skipN = (ZMC.skipN or 0) + 1
            if ZMC.skipN <= 3 then out("§529 斩马刀自伤（%s）：手上不是斩马刀、之前也没改过，整段跳过（第 %d 次）", tostring(why), ZMC.skipN) end
            return 0, 0
        end
    end
    local changed, failed = 0, 0
    local function put(name, obj)
        local def = ZMC.DEF[name]
        if not (def and valid(obj)) then return end
        local cur = rawProp(obj, ZMC.PROP)
        if type(cur) ~= "number" then return end
        local ch, bad = ZMC.setOn(obj, def * scale, cur)
        changed, failed = changed + ch, failed + bad
        if scale < 1 then ZMC.touched[obj] = name else ZMC.touched[obj] = nil end
    end
    local specs = (not name or scale >= 1) and valid(p1) and LO.costSpecs and LO.costSpecs(p1, ZMC.PAT, ZMC.PROP) or {}
    for _, spec in ipairs(specs) do
        put(spec.name, spec.cdo)
        for _, inst in ipairs(spec.insts) do put(spec.name, inst) end
    end
    if name then
        local ok, cdo = pcall(function() return LO.cdoByName and LO.cdoByName(name) end)
        if ok then put(name, cdo) end
        for _, inst in ipairs(instList(name)) do put(name, inst) end
    end
    -- 斩马刀的重击招平时不在技能格里（放的时候才临时给，12-06 实测技能格 161 个里只有 SustainedBlood），技能格扫不到 →
    -- 手上是斩马刀（NET.wcStr 带 ZhanMa）时按类名改默认对象，之后放出来的实例从默认对象复制就是缩过的。
    -- 找不到的类（没加载）这一场不再找（StaticFindObject 找不到一次 ~31 ms，§498），放出来时 onAbility 再补
    if scale < 1 and not name then
        local wc = NET and NET.wcStr
        local zm = wc and tostring(wc):find("ZhanMa", 1, true) ~= nil
        local found, miss, skip = 0, 0, 0
        if zm then
            for n in pairs(ZMC.DEF) do
                if ZMC.cdoMiss[n] then skip = skip + 1 else
                    local ok, cdo = pcall(function() return LO.cdoByName and LO.cdoByName(n) end)
                    if ok and valid(cdo) then found = found + 1; put(n, cdo) else miss = miss + 1; ZMC.cdoMiss[n] = true end
                end
            end
        end
        if ZMC.diagN < 6 then
            ZMC.diagN = ZMC.diagN + 1
            out("§500.1 斩马刀自伤（%s）：手上 %s，%s；按类名找到默认对象 %d 个、找不到 %d、之前没找到跳过 %d；这次改 %d 处",
                tostring(why), tostring(wc and tostring(wc):match("([^/|]+)$") or wc), zm and "是斩马刀" or "不是斩马刀，不改默认对象",
                found, miss, skip, changed)
        end
    end
    if scale >= 1 then      -- 交手中补改过、已经不在技能格里的实例也写回（弱表，按改的时候的类名）
        local left = {}
        for obj, n in pairs(ZMC.touched) do left[#left + 1] = { obj, n } end
        for _, e in ipairs(left) do put(e[2], e[1]) end
    end
    ZMC.scaled = scale < 1 or nil
    local function restoreDelay(obj)
        if not valid(obj) or rawProp(obj, ZMC.DELAY_PROP) ~= ZMC.LEGACY_DELAY then return end
        pcall(function() obj[ZMC.DELAY_PROP] = ZMC.DEF_DELAY end)
        if rawProp(obj, ZMC.DELAY_PROP) == ZMC.DEF_DELAY then changed = changed + 1 else failed = failed + 1 end
    end
    -- §529 老版本（§484）写进被动的 3600 秒延迟：现在没有代码再写它，只可能是同一次启动里跑过老代码留下的 → 每次启动只查一次
    if not name and not ZMC.delayDone then
        ZMC.delayDone = true
        for _, inst in ipairs(instList("GA_ZhanMa_Passive_C")) do restoreDelay(inst) end
        local ok, cdo = pcall(function() return LO.cdoByName and LO.cdoByName("GA_ZhanMa_Passive_C") end)
        if ok then restoreDelay(cdo) end
    end
    if changed > 0 or failed > 0 then
        if scale < 1 then
            ZMC.log("§500.1 斩马刀重击自伤按原值 × 伤害倍率 %.0f%%（%s）：%d 处成功，%d 处失败", scale * 100, tostring(why), changed, failed)
        else
            ZMC.log("§372 斩马刀重击自伤写回原值（%s）：%d 处成功，%d 处失败", tostring(why), changed, failed)
        end
    end
    return changed, failed
end
ZMC.touched = setmetatable({}, { __mode = "k" })
ZMC.cdoMiss = {}
ZMC.diagN = 0
-- 交手中要用的倍率（对局外 1）
function ZMC.scaleNow()
    if not ZMC.inMatch() then return 1 end
    return ZMC.dm()
end

function ZMC.onAbility(n, tn)
    if not ZMC.DEF[n] then return end
    local sc = ZMC.scaleNow()
    if sc < 1 then
        -- 交手中放出的重击：这个类的默认对象 / 实例补改（开局后才给的技能、新实例）；已是目标值的不动
        ZMC.restore(nil, "交手中放斩马刀重击 " .. ZMC.shortName(n), n, sc)
    elseif ZMC.scaled or not ZMC.checked[n] then
        -- 对局外：上次缩过没写回（没走 rulesEnd）/ 载入后第一次放 → 写回原值
        ZMC.restore(nil, ZMC.scaled and "对局外还缩着" or "首次放斩马刀重击", n)
    end
    ZMC.checked[n] = true
    if not ZMC.inMatch() and UICH.want(tn) then
        UICH.rebind(nil, "单机放斩马刀重击 " .. ZMC.shortName(n), tn)
    end
end

-- ② 显示：重击后的虚血在界面上是充能对象 ZhanMa_VirtualDamage 驱动的（buff 栏 DT_BuffStatus 行 T_BuffUI_33 的图标 + 量条，
--    血条脚本 playerhpbar.js 的"虚损带"）。界面脚本订阅的是整个世界共用的 UIChargeSubsystem，值变化走充能对象上的**单播**委托：
--    · 替身是玩家同类角色（SpawnActor 玩家的类），身上有自己的 GA_Player_BuffTracker（ga_player_bufftracker.js），一生成就把子系统里
--      已注册的充能对象（包括玩家自己的）全过一遍、Bind 值委托 → 玩家自己 buff 栏的绑定被顶掉；替身那份后来清掉条目
--      （它被动重激活 / 同一行的对象注销）以后闭包不再干活但还绑着 → 玩家的虚血图标 / 量条不再更新，直到读档 / 回标题整套重建
--    · 血条脚本只接管"第一个注册的 ZhanMa_VirtualDamage"、注销时不核对是不是自己接管的那个，替身有斩马刀时也会抢
--    做法：把**我的**充能对象在子系统上注销再注册一次 → 订阅它的脚本先清掉旧绑定 / 条目，再按"注册"重新 Bind，最后绑上的是活的。
--    时机：对局结束（rulesEnd 最后）；单机放斩马刀重击时（出现过替身 / 打过对局，最少隔 GAP 秒；重击先激活、虚血后到，赶得上）
UICH = { GAP = 20.0, at = -100, LOGS = 40, logs = 0, matched = false, VD = "ZhanMa_VirtualDamage" }
function UICH.log(...)
    if UICH.logs < UICH.LOGS then UICH.logs = UICH.logs + 1; out(...) end
end
function UICH.want(tn)
    if tn - UICH.at < UICH.GAP then return false end
    return UICH.matched or valid(puppet()) or valid(ST.npcStore)
end
-- 我身上的虚血占比（0..1）；读不到 nil（日志用）。§489.1 走我自己的斩马刀被动，不再遍历子系统列表
function UICH.vd(p1)
    return UICH.myVd(p1)
end
-- §484 我身上的虚血量（血量点数 = 占比 × 当前血量，同血条脚本）；读不到 nil
function UICH.vdAmt(p1)
    local pct = UICH.myVd(p1)
    if not pct then return nil end
    local hp = attrOf(p1, "Health")
    return hp and pct * hp or nil
end
-- §489.1 我的虚血充能对象：只经**我手上这把斩马刀的被动**拿（GA_ZhanMa_Passive 实例的 VirtualDamages），每次现取、不缓存，
-- 手上不是斩马刀就不碰。以前（§489）缓存对象 + 每 3 秒遍历整个 UIChargeSubsystem:GetChargeObjects()：换武器 / 临时配装后
-- 旧被动的充能对象还挂在子系统列表里，没人引用、被 GC 释放后列表里是野指针，读它直接崩（12-01 07:50:35 / 07:54:19 两次
-- UE4SS 内访问违例；用户"虚血莫名其妙就满了，然后我用大招就崩了"= 读到已释放对象的垃圾占比）。
-- 被动实例：FindAllOf 按类找活着的实例（引擎对象表里只有活着的对象，和充能子系统的裸数组不同），挑技能化身是我的那个。
-- 手上武器（wcStr）一变就重找；同一把武器最多 2 秒重找一次（临时配装换回同一把时被动会换新实例，旧的被标成垃圾 valid() 认得出）。
-- （LO.activeInstance 不行：斩马刀被动的技能格 ActiveCount 是 0，12-01 实测拿不到）
function UICH.myPassive(p1, tn)
    local key = tostring(NET and NET.wcStr)
    local c = UICH.pas
    if c and c.key == key and tn - c.at < (UICH.PAS_TTL or 2.0) and c.inst and valid(c.inst) then return c.inst end
    -- §489.3 从我技能组件**现在的**技能格里取（LO.activeInstance 不看 ActiveCount）：换配装留下的旧被动实例外层也都是我
    -- （08:2x 实测场上 9 个、外层全是我的角色），按外层挑会挑到死的那个、带子不画；旧实例也别对它调
    -- GetAvatarActorFromActorInfo（§489.2：ActorInfo 是野指针，08:14:38 离开战斗崩）。技能格是技能组件自己持有的，读它安全
    local found, hint
    if LO.activeInstance then
        local previous = c and c.key == key and c.hint or {}
        found, hint = LO.activeInstance(p1, "GA_ZhanMa_Passive_C", true, previous)
    end
    UICH.pas = { key = key, at = tn, inst = found, hint = hint }
    return found
end
function UICH.myVdObj(p1)
    if not valid(p1) then return nil end
    local wc = NET and NET.wcStr
    if not (wc and tostring(wc):find("ZhanMa", 1, true)) then UICH.pas = nil; return nil end
    local inst = UICH.myPassive(p1, now())
    local o = valid(inst) and rawProp(inst, "VirtualDamages")
    return valid(o) and o or nil
end
-- → 占比（虚血 / 当前血量，同 playerhpbar.js 的 vdRatio）；手上不是斩马刀 / 读不到 nil
function UICH.myVd(p1)
    local o = UICH.myVdObj(p1)
    if not o then return nil end
    local ok, pct = pcall(function() return o:GetPercentage() end)
    pct = ok and tonumber(pct) or nil
    if pct and (pct < 0 or pct > 1.5) then return nil end      -- 读到离谱的数当读不到
    return pct
end
-- §489 自己血条上的虚损带由模组画（原版血条那份值委托会被 buff 栏 / 替身的 buff 栏顶掉，带子停在旧值上：
-- 用户 12-01"无论是否在 pvp 中我都看不到虚血"；本地 AI 实测虚血 0 了血条还一直一截暗红）。主循环每 6 帧调；
-- 顺带记 UICH.vdNow（虚血量）给状态包 vd= 用。归零立刻清一次，持续为零一秒校验一次；有虚血仍逐帧更新。
function UICH.band(tn)
    if UICH.BAND_OFF then return end
    local p1 = getP1()
    if not valid(p1) then return end
    local pct = UICH.myVd(p1)
    local have = pct ~= nil
    if not have then
        UICH.vdNow, UICH.zeroAt = nil, nil
        if not UICH.bandOn then return end
        pct = 0
    elseif pct == 0 then
        UICH.vdNow = 0
        local at = UICH.zeroAt
        if at and tn >= at and tn - at < 1.0 then return end
        UICH.zeroAt = tn
    else
        UICH.zeroAt = nil
    end
    local hp, hm = attrOf(p1, "Health"), attrOf(p1, "Health_Max")
    if not (hp and hm and hm > 0) then UICH.vdNow = nil; return end
    UICH.vdNow = have and pct * hp or nil
    if not G.hpBarVirtual then return end
    local ok, wrote, err = pcall(G.hpBarVirtual, hp / hm, pct, tn, p1)
    UICH.bandOn = have
    if (not ok or err) and (UICH.bandLogs or 0) < 5 then
        UICH.bandLogs = (UICH.bandLogs or 0) + 1
        out("!! §489 自己血条画虚血失败：%s", tostring(ok and err or wrote))
    elseif ok and wrote and pct > 0 and (UICH.bandLogs or 0) < 10 then
        UICH.bandLogs = (UICH.bandLogs or 0) + 1
        out("§489 自己血条画虚血：%.0f（血 %.0f / %.0f）", pct * hp, hp, hm)
    end
end
-- §489 状态包 vd=<我身上的虚血量>：对方把它画在我的 Boss 血条上。身上没有斩马刀虚血对象不发
function UICH.vdWire()
    if not UICH.vdNow then return "" end
    return string.format("vd=%.0f\n", UICH.vdNow)
end
function UICH.desc(c)
    return string.format("%s %s", c.row, c.pct and string.format("%.0f%%", c.pct * 100) or "?")
end
-- 返回重新注册成功的个数；找不到子系统 nil
function UICH.rebind(p1, why, tn)
    if not valid(p1) then p1 = getP1() end
    if not valid(p1) then return nil end
    UICH.at = tn or now()
    -- §489.1 不再遍历 GetChargeObjects()（列表里可能有已释放的旧充能对象，读了会崩）：只重绑我手上斩马刀被动的虚血对象
    local o = UICH.myVdObj(p1)
    if not o then UICH.log("§372 充能重绑（%s）：手上不是斩马刀 / 没有虚血对象，跳过", tostring(why)); return 0 end
    local sub = LO.chargeSub and LO.chargeSub(p1)
    if not valid(sub) then UICH.log("§372 充能重绑（%s）：没找到 UIChargeSubsystem", tostring(why)); return nil end
    local okU, okR = LO.chargeReReg(sub, o)
    UICH.log("§372 充能重绑（%s）：我的虚血对象重新注册%s", tostring(why), (okU and okR) and "成功" or "!! 失败")
    return (okU and okR) and 1 or 0
end

end
