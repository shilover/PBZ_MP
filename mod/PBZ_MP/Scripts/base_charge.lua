-- base_charge.lua —— 从 main.lua 搬出来的 §92 蓄力招松手同步（docs/MAIN_SLIM.md）。原来在 main.lua 的 "-- ===… §92 蓄力招松手同步" 那段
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
local NET, NET_DIR, RECM, JUDGE_WIN, playNamed, G = ctx.NET, ctx.NET_DIR, ctx.RECM, ctx.JUDGE_WIN, ctx.playNamed, ctx.G
local full, pathOf, valid, try, rawProp, shortName, sameObj = G.full, G.pathOf, G.valid, G.try, G.rawProp, G.shortName, G.sameObj
local getP1PC, now, tagsOf, setYaw, cutMontage = G.getP1PC, G.now, G.tagsOf, G.setYaw, G.cutMontage
-- main.lua 主循环那段会把 out / activeAbilities / montageOf 换成计时包装（PROF.wrap），这几个由 ctx 传"调用时再取"的包装，
-- 和搬出来之前一样走计时（docs/MAIN_SLIM.md 规矩 3）
local out, activeAbilities, montageOf = ctx.out, ctx.activeAbilities, ctx.montageOf
-- ============================================================ §92 蓄力招松手同步
-- 协议以前只发"开始"（ev=编号:技能名）。按住蓄力、松手出招的招读的是游戏自己的输入系统（SGameInputComponent：
-- IsHolding / GetHoldTime / HoldingInputs；技能任务 OnRelease / OnEarlyRelease / OnSuccessHold），替身是 AIController，
-- 身上没有这个组件（18:29 实测：实例只挂在玩家1、玩家1的控制器、武器上）。实测替身三种表现（HANDOVER §92.3）：
--   一直等松手：长兵 / 残钢 BCharge、鬼头 B_Hold_Start、灵蛇 DA——蓄力动作播完（2–3.6 秒）也不出招，按住 0.3 / 2.0 秒一模一样
--   自己马上松手：炽刃大招 C_C 0.87 秒切 _Release、风雷剑 B_Hold 1.56 秒切 _End，按多久都一样
--   本来就在动作里出伤害：斩马刀 DB（1.38 秒打中）
-- 做法：
--   发：我放的蓄力招，松手那一刻 rel=<招式号>:<按了几秒>（和 ev= 一样重发 REL_KEEP 秒）。松手 = 开始时按着的输入
--       （玩家输入组件的 HoldingInputs）都松开了；读不到输入时退回：换到 *Release* / *_End* 动作，或这招的技能结束
--   收：替身照对方按的秒数（从替身放出这招算起）松手。"一直等松手"那几招（WAIT）替身还在这招的蓄力动作上 → 停掉动作
--       （对方松手后出的那一刀是另一个技能，会作为下一个 ev= 到，照常放）；别的蓄力招不碰
--   判定窗口：蓄力招等到松手后 JUDGE_WIN 秒（对方是新版、还没收到 rel= 时一直等，最多 JUDGE_MAX 秒）；
--       替身还在播为这一招开过的任何动作（蓄力 / _Release / _End）也接着等。灵蛇 Potential 的伤害本来就在 2.3–2.9 秒（LATE）
--   追帧：蓄力招不追（跳前摇会把蓄力段跳乱）
-- 完整输入诊断会反射类型并全场扫描，仅在启动时发现 net/charge_input_probe.txt 时启用。
local inputProbeFile = NET_DIR and io.open(NET_DIR .. "/charge_input_probe.txt", "r")
local inputProbeEnabled = inputProbeFile ~= nil
if inputProbeFile then inputProbeFile:close() end

-- 每条结束时记一行简要蓄力探针，最多 LOGS 条。
CHG = { DUR = 5.0, QUIET = 0.6, AB_EVERY = 0.1, LOGS = 40, SPEC_LOGS = 8, EV_MAX = 40, n = 0, specN = 0, probed = false, inputDiag = inputProbeEnabled, list = {},
        REL_KEEP = 2.0, JUDGE_MAX = 8.0, NO_REL_WAIT = 6.0, HOLD_DIAG = 30, SELF_MAX = 6.0, compDiag = 0,
        out = {},          -- 我发的松手：{ id, secs, at }
        rel = {},          -- 对方的松手：远端招式号 → 秒数
        fired = {},        -- 替身放出对方蓄力招：远端招式号 → { at, name, mon = { 动作名 = true }, first = 第一个动作, done }
        peerRel = false,   -- 对方发过 rel=（新版）
        holdDiag = 0, relN = 0, cutN = 0,
        NOT_TRIGGER = { "Move", "Look", "Camera", "Mouse", "Sprint", "Run", "Walk", "Lock", "Target" },
        -- 资产里用 IsHolding / OnRelease / Ability Input Component / Input System 的技能（类名 = 资产名 + _C）
        HOLD = { GA_Hun_SlitheringSword_DA_C = 1, GA_Hun_PoJun_DB_C = 1, GA_Hun_BronzeSword_B_Hold_C = 1,
                 GA_Hun_Horizontal_BladeWave_C = 1, GA_Hun_YanYueDao_SpecialSkill_C = 1, GA_Hun_Long_BCharge_C = 1,
                 GA_Hun_YanYueDao_C_C = 1,      -- §479 偃月刀大招：资产 4 处 IsHolding（按住松手招_全表），以前不算 → 不发 rel=、提前松手对方不跟
                 GA_Hun_ChiRen_C_C = 1, GA_Hun_GuiTouBlade_B_Hold_Start_C = 1, GA_Hun_GuiTouBlade_B_Hold_C = 1,
                 GA_Hun_ZiMingJian_New_DB_C = 1, GA_Hun_Iron_BCharge_C = 1, GA_Hun_FengLeiJian_B_Hold_C = 1,
                 GA_Hun_ZhanMa_DB_C = 1, GA_Hun_XieShan_DB_C = 1, GA_ThunderSpear_Normal_01_C = 1, GA_ThunderSpear_Normal_02_C = 1,
                 GA_ThunderSpear_Normal_03_C = 1, GA_TanLang_Normal_C = 1, GA_TigerCannon_C = 1, GA_DuYan_Bow_Laser_C = 1,
                 GA_DuYan_Bow_Normal_C = 1, GA_BrutalAxe_Normal_C = 1, GA_Hun_Lute_SKill_C = 1, GA_JianKeZhaoJiLing_Normal_01_C = 1,
                 GA_ZhuoBiDun_C = 1, GA_JinGua_Air_C = 1, GA_JinGua_RoAttack_C = 1, GA_JinGua_Normal_C = 1,
                 GA_Hun_HuoLiuXing_AAAA_C = 1, GA_YouLongHead_Water_C = 1, GA_XueSeLingDang_Normal_01_C = 1,
                 GA_YouLongCha_Normal_C = 1, GA_HuangJinHuoChong_Normal_02_C = 1, GA_HuangJinHuoChong_Normal_04_C = 1,
                 GA_UnnamedBow_C = 1, GA_KuYeSiZhuChuan_Normal_01_C = 1, GA_CaoOuSiXian_Normal_01_C = 1, GA_LionHead_C = 1 },
        PAT = { "Charge", "Hold" }, SKIP = { "Passive", "HoldDeflect" },  -- 名字带 Charge / Hold 的（铁矿拳套 Charge_A 继承 ChargeBase、邪扇 DB_*FullCharge…）
        -- 18:29 实测替身自己永远不松手的（蓄力动作播完也不出招）：对方松手时替身停掉蓄力动作
        WAIT = { GA_Hun_Long_BCharge_C = 1, GA_Hun_Iron_BCharge_C = 1, GA_Hun_GuiTouBlade_B_Hold_Start_C = 1,
                 GA_Hun_SlitheringSword_DA_C = 1 },
        -- 不是蓄力招、伤害来得晚（子弹）：判定窗口至少开这么久。灵蛇 Potential 17:04:08 在 2.3 / 2.6 / 2.9 秒扣血
        LATE = { GA_Hun_SlitheringSword_Potential_C = 3.3 },
        PROBE = { GA_Hun_SlitheringSword_Potential_C = 1 } }     -- 探针对照（不是蓄力招，只记时间线）

-- §92.7 替身放不出 / 放出来马上没了的招：对方能放 = 对方有这把武器的升级（GE 给的 CharacterState.WeaponUpgrade.* 标签），
-- 替身没有。资产扫描（技能名字表里的升级标签 ↔ UpgradeData 里给这个标签的 GE）：
--   UPG：放不出时给替身上对应的升级 GE 再放一次（每个替身每个 GE 一次）。18:30 / 18:48 青铜剑 B_Hold 两次返回 false，
--        §87.2 妖锯 FastHeavyAttack、双钩 PerfectDodge_HeavyAttack 返回 false，都是这一类
--   PRE：放之前先给（灵蛇 Potential 是升级被动 GA_SlitheringSword_Passive 攒"潜能"后放的；替身只有光秃秃的 Potential，
--        一放就结束，18:31:11 / 18:48:49 动作 0.02 秒就没了）。放的时候记一下被动上的潜能值（前 POT_LOGS 次）
function CHG.ge(dir, name, sub)       -- 升级 GE 的类路径（主代码块 local 已满，挂在 CHG 上）；sub 默认 UpgradeData（§159 双月 / 破军是 WeaponUpgrade）
    return "/PBZCombatAsset/ActorData/Players/Hun/Weapon/" .. dir .. "/" .. (sub or "UpgradeData") .. "/" .. name .. "." .. name .. "_C"
end
CHG.UPG = {
    GA_Hun_BronzeSword_B_Hold_C = { CHG.ge("BronzeSword", "GE_Weapon_BronzeSword_BHold") },
    GA_Hun_BronzeSword_BA_C = { CHG.ge("BronzeSword", "GE_Weapon_BronzeSword_Nsp") },
    GA_Hun_BronzeSword_Stance_C = { CHG.ge("BronzeSword", "GE_Weapon_BronzeSword_DfB") },
    GA_Hun_Chaos_B_Hold_Fire_C = { CHG.ge("ChaosBlade", "GE_Weapon_ChaosBlade_Lv25") },
    GA_Hun_Chaos_B_Hold_Ice_C = { CHG.ge("ChaosBlade", "GE_Weapon_ChaosBlade_Lv15") },
    GA_Hun_Chaos_B_Hold_Physics_C = { CHG.ge("ChaosBlade", "GE_Weapon_ChaosBlade_Lv5") },
    GA_Hun_YuuBlade_FastHeavyAttack_C = { CHG.ge("YuuBlade", "GE_YaoJu_Upgrade_FastHeavyAttack") },
    GA_Hun_DualHook_PerfectDodge_HeavyAttack_C = { CHG.ge("DualHook", "GE_DualHook_Evolution") },
    GA_Hun_DualHook_PerfectDodge_GEx_C = { CHG.ge("DualHook", "GE_DualHook_Evolution") },
    -- §239 拙壁盾滑步冲刺升级与偃月刀强化闪避反击升级
    GA_ZhuoBiDun_Slide_C = { "/PBZCombatAsset/ActorData/Players/Hun/ShaqiWeapon/ZhuoBiDun/UpgradeData/GE_ShachiWeapon_ZhuoBiDun_Slide.GE_ShachiWeapon_ZhuoBiDun_Slide_C" },
    GA_Hun_YanYueDao_B_Snap_Reinforced_C = { "/PBZCombatAsset/ActorData/Players/Hun/Weapon/YanYueDao/Filed/GE_YanYueDao_SpeicalSkill_CanReinforced.GE_YanYueDao_SpeicalSkill_CanReinforced_C" },
    -- §159 进阶冲刺：双月的要 CharacterState.WeaponUpgrade.ShuangYue.CanSwiftDash（升级 GE 在 WeaponUpgrade/，不在 UpgradeData/）；
    -- 玉双环的名字表里有 Jade.EnableDA（DefaultDash / GhostDash 两个升级都给，取 DefaultDash）
    GA_Hun_AdvancedDash_ShuangYue_C = { CHG.ge("ShuangYue", "GE_ShuangYue_ChargeSpeed_CanSwiftDash", "WeaponUpgrade") },
    -- §229 11-11 01:41 实测：只补 DefaultDash 后替身身上还是没有 Jade.EnableDA；玩家放得出时身上有 EnableDA + Afterimage，
    -- 挂着 DefaultDash / GhostDash / Afterimage 三个。三个都补
    GA_Hun_AdvancedDash_Double_Jade_C = { CHG.ge("JadeDualChakram", "GE_Jade_Upgrade_DefaultDash"),
                                          CHG.ge("JadeDualChakram", "GE_Jade_Upgrade_GhostDash"),
                                          CHG.ge("JadeDualChakram", "GE_Jade_Upgrade_Afterimage") },
}
CHG.DASH_CD = "/PBZCombatAsset/Prototypes/GameplayEffects/GE_DashCooldown.GE_DashCooldown_C"     -- §159
CHG.PRE = {
    GA_Hun_SlitheringSword_Potential_C = { CHG.ge("SlitheringSword", "GE_SlitheringSword_GrantPotential"),
                                           CHG.ge("SlitheringSword", "GE_SlitheringSword_EnablePotentialEnergy") },
    -- §243 铁矿 BChargeAttack：资产名字表里bullet 分 Lv1/Lv2/Lv3，按 CharacterState.AbilityState.Iron.Buff.Lv1/2/3 选；
    -- 这些标签由 Weapon/Iron/UpgradeData/GE_Weapon_Iron_GiveChargeBuff 给。替身没有这个升级时动作照播、子弹不出来
    -- （18:24:51 / 18:25:01 实测：返回 true、Hun_CanGangRen_Skill_02_End_Montage 播了、判定落空）。
    GA_Hun_Iron_BChargeAttack_C = { CHG.ge("Iron", "GE_Weapon_Iron_GiveChargeBuff") },
    -- §243 长兵 BCharge 松手后的 Long_BBB_New 要 CharacterState.AbilityState.Long.CanBBB；武器升级 GE_Weapon_Long_BBB 是入口
    GA_Hun_Long_BBB_New_C = { CHG.ge("Long", "GE_Weapon_Long_BBB") },
}
-- §243 蓄力松手后该放哪一招（资产名字表：BCharge 松手时 ForceActivateExternalActionAbilityByTag/ByClass）：
--   Iron_BCharge：Ability.Action.Hun.Heavy.Iron.BJump → 全包只有 Iron_BChargeAttack 带这个标签
--   Long_BCharge：Ability.Action.Hun.Heavy.Long.BBB → Long_BBB_New（Hun_LongBlade_BBB_Montage / B_Hun_Long_BBB_New_*）
-- 以前只 cutMontage 停蓄力动作，松手那一刀没放出来（18:25:14 / 18:25:26 实测）。
CHG.REL = {
    GA_Hun_Iron_BCharge_C = { name = "GA_Hun_Iron_BChargeAttack_C" },
    GA_Hun_Long_BCharge_C = { name = "GA_Hun_Long_BBB_New_C" },
}
CHG.applied, CHG.POT_LOGS, CHG.potN = {}, 10, 0

-- 给替身上 list 里的升级 GE（同一个替身同一个 GE 只上一次）。返回这次有没有新上的
function CHG.upgrade(pup, name, list)
    local any = false
    for _, ge in ipairs(list or {}) do
        local key = pathOf(pup) .. "|" .. ge
        if not CHG.applied[key] then
            local ok = LO.applyGE(pup, ge, "替身补武器升级 " .. ge:match("([%w_]+)_C$") .. "（" .. name .. "）")
            if ok then CHG.applied[key] = true; any = true end     -- §242 失败不记，下次还试
        end
    end
    return any
end

-- 替身放 Potential 前后：升级被动在不在、潜能多少（诊断）
function CHG.potDiag(pup, when)
    if CHG.potN >= CHG.POT_LOGS then return end
    CHG.potN = CHG.potN + 1
    local v, from = G.abilityField(pup, "GA_SlitheringSword_Passive_C", "SlitheringSword_PotentialEnergy")
    out("灵蛇潜能 %s：被动 GA_SlitheringSword_Passive %s，SlitheringSword_PotentialEnergy = %s", when, from, tostring(v))
end

function CHG.isHold(n)
    if CHG.HOLD[n] then return true end
    for _, s in ipairs(CHG.SKIP) do if n:find(s, 1, true) then return false end end
    for _, p in ipairs(CHG.PAT) do if n:find(p, 1, true) then return true end end
    return false
end

-- 要不要记：蓄力招，或探针对照
function CHG.watched(n) return CHG.isHold(n) or CHG.PROBE[n] ~= nil end

function CHG.reset()
    if INP and INP.heldT then for id in pairs(INP.heldT()) do INP.release(id, "重置") end end
    CHG.out, CHG.rel, CHG.fired, CHG.peerRel = {}, {}, {}, false
    CHG.guardAft = nil                     -- §593
    CHG.stgOut, CHG.stg = {}, {}           -- §420.1
    CHG.lastFire = nil
end

-- 开始记一条。who = "我" / "替身"；id = 招式号（我的 = 发出去的编号，大招压着还没发时是 nil，发的时候 CHG.onEmit 补；替身的 = 远端编号）
function CHG.watch(actor, who, name, tn, id)
    local keep = {}
    for _, w in ipairs(CHG.list) do        -- 同一个人放了下一招：上一条到此为止（我的那条要是还没松手，按现在算松手）
        if w.who == who then
            if who == "我" then CHG.release(w, tn, "放了下一招") end
            CHG.finish(w, tn, "放了下一招 " .. name)
        else keep[#keep + 1] = w end
    end
    if not CHG.isHold(name) and CHG.n >= CHG.LOGS then CHG.list = keep; return end   -- 对照招只为日志记
    local w = { actor = actor, who = who, name = name, id = id, at = tn, last = tn, abAt = -100, ev = {} }
    if CHG.n < CHG.LOGS then
        CHG.n = CHG.n + 1
        w.k = CHG.n
        if CHG.inputDiag and CHG.specN < CHG.SPEC_LOGS then
            CHG.specN = CHG.specN + 1
            w.spec0, w.specAt = G.specInput(actor, name), tn + 0.4      -- 0.4 秒后再看一次（多半还按着）
        end
    end
    if CHG.inputDiag and CHG.isHold(name) and CHG.compDiag < 6 then
        CHG.compDiag = CHG.compDiag + 1
        out("蓄力探针 输入组件（%s %s）：%s", who, name, G.inputCompInfo(actor))
    end
    if who == "我" and CHG.isHold(name) then
        w.hold = true
        local h, why = G.holdingInputs(actor)
        w.h0 = CHG.trigger(h)                              -- 开始时按着的（去掉移动 / 视角）；空 / 读不到 → 退回看动作 / 技能
        CHG.diag(h, why, "开始 " .. name)
        if CHG.STAGE[name] then
            w.stg = CHG.STAGE[name]
            if id then CHG.stgPush(id, 0, nil, tn) end      -- §420.1 先告诉对方"这招我会报档位"（大招压着的在 onEmit 补）
        end
    end
    keep[#keep + 1] = w
    CHG.list = keep
end

-- 出这招的那几个键：开始时按着的输入里去掉移动 / 视角类的（一边跑一边蓄力时移动键一直按着）。没有剩下的 → nil
function CHG.trigger(h)
    if not h then return nil end
    local t = nil
    for k in pairs(h) do
        local skip = false
        for _, p in ipairs(CHG.NOT_TRIGGER) do if k:find(p, 1, true) then skip = true end end
        if not skip then t = t or {}; t[k] = true end
    end
    return t
end

function CHG.diag(h, why, what)
    local key = what:match("(%S+)$") or what
    CHG.diagBy = CHG.diagBy or {}
    if CHG.holdDiag >= CHG.HOLD_DIAG or (CHG.diagBy[key] or 0) >= 6 then return end      -- 每招开始 / 松开各 3 次
    CHG.holdDiag, CHG.diagBy[key] = CHG.holdDiag + 1, (CHG.diagBy[key] or 0) + 1
    local names = {}
    for k in pairs(h or {}) do names[#names + 1] = k end
    table.sort(names)
    out("蓄力松手：%s 时按着的输入 %s", what, h and (#names > 0 and table.concat(names, ",") or "（空）") or ("读不到：" .. tostring(why)))
end

-- 大招压着、过几帧才发（ULT.flushHeld）：发出去时把招式号补给还没号的那条
function CHG.onEmit(n, id)
    for _, w in ipairs(CHG.list) do
        if w.who == "我" and w.name == n and not w.id then
            w.id = id
            if w.relAt then CHG.out[#CHG.out + 1] = { id = id, secs = w.relAt - w.at, at = w.relAt } end    -- 发之前已经松手
            if w.stg then                                      -- §420.1
                CHG.stgPush(id, 0, nil, now())
                if w.stgN then CHG.stgPush(id, w.stgN, w.stgC, now()) end
            end
        end
    end
end

-- 我这边松手：记下，状态包带 rel=（招式号还没有的——大招没发出去——不发）
function CHG.release(w, tn, why)
    if not w.hold or w.relAt then return end
    w.relAt, w.relWhy = tn, why
    CHG.note(w, tn, "松手（" .. why .. "）")
    if w.id then CHG.out[#CHG.out + 1] = { id = w.id, secs = tn - w.at, at = tn } end
end

-- §409.2 发送方：我按着蓄力时放了下一招（攻击 / 闪避 / 跳 / 切刀，别的武器族）→ 这一刻就算松手。
-- 以前只有"蓄力 / 探针"类的招会走 CHG.watch 的"放了下一招"；闪避（AdvancedDash）不在里面，只能等按键读数 / 技能列表，
-- 11-22 收方日志里闪避取消的钢形态蓄力重被报成"按了 13.10 秒""20.64 秒"（替身技能 0.8 秒就结束了）
function CHG.onMyFire(n, tn, attack)
    if not CHG.endsHold(n, attack) then return 0 end
    local k = 0
    for _, w in ipairs(CHG.list) do
        if w.who == "我" and w.hold and not w.relAt and w.name ~= n and not CHG.VEHICLE.names[w.name]
            and not CHG.sameFamily(w.name, n) then
            CHG.release(w, tn, "放了下一招 " .. n)
            k = k + 1
        end
    end
    return k
end

-- 状态包字段（没有就空串）
function CHG.wire(tn)
    while #CHG.out > 0 and tn - CHG.out[1].at > CHG.REL_KEEP do table.remove(CHG.out, 1) end
    local r1 = ""
    if #CHG.out > 0 then
        local s = {}
        for _, r in ipairs(CHG.out) do s[#s + 1] = string.format("%d:%.2f", r.id, r.secs) end
        r1 = "rel=" .. table.concat(s, ",") .. "\n"
    end
    return r1 .. CHG.stgWire(tn)
end

-- 收包：rel=<远端招式号>:<秒>,...（旧版没有这个字段 → 什么都不做）
function CHG.onPacket(t, tn)
    if t.chs then CHG.stgPacket(t.chs, tn) end      -- §420.1
    if not t.rel then return end
    CHG.peerRel = true
    for id, secs in t.rel:gmatch("(%d+):([%d%.]+)") do
        id, secs = tonumber(id), tonumber(secs)
        if CHG.rel[id] == nil then
            CHG.rel[id] = secs
            CHG.rel[id - 300] = nil
            CHG.relN = CHG.relN + 1
            local f = CHG.fired[id]
            if CHG.relN <= 30 then
                out("蓄力松手：远端#%d %s 对方按了 %.2f 秒%s", id, f and f.name or "?", secs,
                    f and string.format("（替身放出 %.2f 秒，%s）", tn - f.at, CHG.WAIT[f.name] and "到点停蓄力" or "替身自己出招") or "（替身没放这招）")
            end
        end
    end
end

-- 替身放出对方的蓄力招（AIR.fire 放成功时）
function CHG.onFire(pup, e, tn)
    CHG.fired[e.id] = { at = tn, name = e.name, mon = {} }
    if not (CHG.SPIN_SKIP and CHG.SPIN_SKIP[e.name]) then CHG.fired[e.id].spin = {} end   -- §407/§409 按住持续类：记状态，pupStep 里补中段动作
    CHG.fired[e.id - 300] = nil
    if SHIELD and SHIELD.onFire then SHIELD.onFire(pup, e, tn) end   -- 11-23 举盾：替身停在收盾第一帧等对方松手（不走 §407 续转）
    if HJHC then HJHC.onFire(pup, e, tn) end                        -- §446 火铳连射第二发：替身没出子弹就补
end

-- §92.8 "自己马上松手"的蓄力招（18:47–18:50 实测替身 0.85–0.94 / 1.56–1.58 秒就出招，对方按 0.3 秒、2.0 秒都一样）：
-- 替身的蓄力动作播到 at 秒（自己出招之前）就暂停，对方松手的秒数到了（或换了动作 / SELF_MAX 秒）再继续。
-- 只对发 rel= 的新版对方（旧版永远等不到松手）。只管出招时机：蓄力等级（炽刃 ChargeCount C1–C3、风雷剑 End_Success / End_Fail）
-- 是技能里按 IsHolding 算的，替身没有输入组件，暂停改变不了，还是最低一级（HANDOVER §92.8）
-- §139.5 独眼弓 R2：替身的技能拉弓 1.7 秒自己射（10:08 蓄力探针 Charge → 1.70 Shoot_Normal，那时 2 根箭），
-- 拉弓到 1.55 秒停住等对方松手（BOWN 先播瞄准动作、松手再放的做法替身手里没弓，已关）
CHG.SELF = { GA_Hun_ChiRen_C_C = { mon = "Hun_ZhiRen_Unique_Skill_01_Montage", at = 0.75 },
             GA_Hun_FengLeiJian_B_Hold_C = { mon = "Hun_BaiShanDual_Hold_B_02_Montage", at = 1.45 },
             GA_DuYan_Bow_Normal_C = { mon = "AM_Hun_UnnamedBow_Charge", at = 1.55 } }
CHG.selfN = 0

function CHG.selfLog(fmt, ...)
    CHG.selfN = CHG.selfN + 1
    if CHG.selfN <= 40 then out(fmt, ...) end
end

function CHG.selfStep(pup, id, f, tn)
    local sc = CHG.SELF[f.name]
    if not sc or f.selfOff or not CHG.peerRel or not valid(pup) then return end
    if f.shot then return end                               -- §427 对方会发每一发（独眼弓）：§377 管停住和出箭
    local secs = CHG.rel[id]
    local due = secs and tn >= f.at + secs
    local _, _, m, pos = LAT.activeMontage(pup)
    if f.paused then
        if due or m ~= sc.mon or tn - f.at > CHG.SELF_MAX then
            if f.name == BOWN.NAME then BOWN.aimNow(pup, tn) end     -- §139.5 R2：松手射之前转到对方的镜头朝向
            local ok = G.montagePause(pup, false)
            f.paused, f.selfOff = false, true
            CHG.selfLog("蓄力等松手：远端#%d %s 替身停了 %.2f 秒，%s → 继续 %s", id, f.name, tn - f.pausedAt,
                due and string.format("对方按了 %.2f 秒", secs) or (m ~= sc.mon and ("动作换成 " .. tostring(m) .. "（暂停没拦住？）") or "等太久"),
                ok and "成功" or "失败")
        end
    elseif m == sc.mon and pos and pos >= sc.at then
        if due then f.selfOff = true; return end            -- 对方早松手了：不停
        local ok = G.montagePause(pup, true)
        if ok then f.paused, f.pausedAt = true, tn else f.selfOff = true end
        CHG.selfLog("蓄力等松手：远端#%d %s 替身蓄力动作到 %.2f 秒 → 暂停 %s（对方%s）", id, f.name, pos, ok and "成功" or "失败",
            secs and string.format("按了 %.2f 秒", secs) or "还没松手")
    elseif m and m ~= sc.mon and f.first then
        f.selfOff = true                                    -- 已经自己出招了（对方松手早于 at 秒）
    end
end

-- §420.1 巨凶斧蓄力档位（11-23 用户"巨凶斧的蓄力同步有问题，而且蓄力后应该不止 1 段攻击"）。
-- 资产（GA_BrutalAxe_Normal 名字表 / 导出）：技能变量 Current Charge / Released；函数 Can Gain Charge / Gain Charge / Is Holding /
--   To Release；技能自己的时间线（LGATimeline Main / SprintCharge，不跟动作走——蓄力动作里没有任何通知）在固定时刻发
--   GameplayEvent.Ability.Action.BrutalAxe.GainCharge，到时 Can Gain Charge 问输入组件 IsHolding：按着就涨一档，没按着就 To Release。
--   出手 Release1–3 = ShaChi_BrutalAxe_Release_01–03_Montage（01 一刀；02 两刀 + 冲击波；03 三刀 + 两道冲击波，子弹在技能里）；
--   GA_BrutalAxe_Sprint 是它的子类（只多 Sprinting 标签），疾行 Sprint_Combo_01（一刀）/ Sprint_Release_03（蓄满，刀 + 冲击波）。
-- 替身没有输入组件：1.40 秒第一次 GainCharge 就当"没按着"→ 永远一档（11-23 15:15 日志 5 次 Release_01；疾行 16:00 / 17:20 也是一下就出）。
-- 第一版（82f8fae7）暂停蓄力动作等档位：拦不住技能自己的时间线；17:21:18 实测还被发送方 0.20 秒的假松手提前放了（下面 ① 修）。
-- 现在：
--   发：放这招先发 chs=<号>:0；动作换成出手动作 → 读 Current Charge，发 chs=<号>:<档>:<值>，同时算松手（rel=）。
--       ① 这两招的松手只认出手动作：开始那一帧按住的往往只有点按键 IA_ShachiAbility（长按键 _Hold 还没触发），
--          它一松就被当成松手 → 17:21 对方报"按了 0.20 秒"，实际 2.97 秒蓄满三档
--   收：替身放之前按住影武键（INP.KEYS，同 72bae753 贪狼 / 金瓜旋转：给替身建输入组件、IsHolding 读回 true）→ 技能自己照常涨档；
--       收到对方档位 → 写 Current Charge、松开键、调技能的 To Release 当场出手（调不动就等下一次 GainCharge 自己出）；
--       对方旧版（没 chs=）/ 等太久 → 照 rel= / 超时松开
-- 没进游戏验证（日志关键字 §420.1）：IsHolding 能不能让替身涨档、To Release 调不调得动
CHG.AXE_HOLD = { "/PBZInput/InputActions/IA_ShachiAbility_Hold.IA_ShachiAbility_Hold", "/PBZInput/InputActions/IA_ShachiAbility.IA_ShachiAbility" }
CHG.AXE_REL = { ShaChi_BrutalAxe_Release_01_Montage = 1, ShaChi_BrutalAxe_Release_02_Montage = 2, ShaChi_BrutalAxe_Release_03_Montage = 3,
                  ShaChi_BrutalAxe_Sprint_Combo_01_Montage = 1, ShaChi_BrutalAxe_Sprint_Release_03_Montage = 2 }
CHG.AXE = { rel = CHG.AXE_REL, var = "Current Charge", fn = "To Release", wait = 6.0, hold = CHG.AXE_HOLD,
              probe = { "Current Charge", "Released", "No Input Counter" } }
CHG.STAGE = { GA_BrutalAxe_Normal_C = CHG.AXE, GA_BrutalAxe_Sprint_C = CHG.AXE }
CHG.HOLD.GA_BrutalAxe_Sprint_C = 1
CHG.stgOut, CHG.stg, CHG.stgN, CHG.STG_LOGS = {}, {}, 0, 40

function CHG.stgLog(fmt, ...)
    CHG.stgN = CHG.stgN + 1
    if CHG.stgN <= CHG.STG_LOGS then out(fmt, ...) end
end

-- 技能实例上几个变量（诊断）
function CHG.stgProbe(actor, name, sc)
    local inst = LO and LO.activeInstance and LO.activeInstance(actor, name)
    if not inst then return "（没有技能实例）" end
    local t = {}
    for _, k in ipairs(sc.probe) do
        local ok, v = pcall(function() return inst[k] end)
        t[#t + 1] = k .. "=" .. (ok and tostring(v) or "读不到")
    end
    return table.concat(t, " ")
end

-- 发：记一条（同一号同一档只留一条）
function CHG.stgPush(id, n, c, tn)
    for _, r in ipairs(CHG.stgOut) do if r.id == id and r.n == n then return end end
    CHG.stgOut[#CHG.stgOut + 1] = { id = id, n = n, c = c, at = tn or now() }
end

function CHG.stgWire(tn)
    while #CHG.stgOut > 0 and tn - CHG.stgOut[1].at > CHG.REL_KEEP do table.remove(CHG.stgOut, 1) end
    if #CHG.stgOut == 0 then return "" end
    local s = {}
    for _, r in ipairs(CHG.stgOut) do
        s[#s + 1] = r.n == 0 and string.format("%d:0", r.id)
            or string.format("%d:%d:%s", r.id, r.n, type(r.c) == "number" and string.format("%.3f", r.c) or "-")
    end
    return "chs=" .. table.concat(s, ",") .. "\n"
end

-- 发：我的动作换成了出手动作 → 报档位，同时算松手
function CHG.stgMine(w, m, tn)
    local n = w.stg.rel[m]
    if not n then return end
    w.stgN = n
    local inst = LO and LO.activeInstance and LO.activeInstance(w.actor, w.name)
    local okV, v = false, nil
    if inst then okV, v = pcall(function() return inst[w.stg.var] end) end
    w.stgC = (okV and type(v) == "number") and v or nil
    if w.id then CHG.stgPush(w.id, w.stgN, w.stgC, tn) end
    CHG.release(w, tn, "出手 " .. m)
    CHG.stgLog("§420.1 我 %s%s 出手 %s → 第 %d 档，按了 %.2f 秒（%s；%s）", w.name, w.id and ("（本机#" .. w.id .. "）") or "（还没发）", m, w.stgN,
        tn - w.at, w.stgC and string.format("%s = %.3f", w.stg.var, w.stgC) or ("读不到 " .. w.stg.var), CHG.stgProbe(w.actor, w.name, w.stg))
end

-- 收：chs=<号>:0,<号>:<档>:<值>
function CHG.stgPacket(str, tn)
    for id, rest in str:gmatch("(%d+):([^,]+)") do
        id = tonumber(id)
        local n, c = rest:match("^(%d+):?(.*)$")
        n = tonumber(n)
        if id and n then
            local cur = CHG.stg[id]
            if n == 0 then
                if not cur then CHG.stg[id] = { n = 0 } end
            elseif not (cur and cur.n > 0) then
                CHG.stg[id] = { n = n, c = tonumber(c), at = tn }
                local f = CHG.fired[id]
                CHG.stgLog("§420.1 对方 远端#%d %s 出手第 %d 档（%s）%s", id, f and f.name or "?", n,
                    tonumber(c) and string.format("Current Charge = %s", c) or "对方读不到档位变量",
                    f and string.format("，替身放出 %.2f 秒", tn - f.at) or "，替身没放这招")
            end
        end
    end
end

-- 收：把对方的档位写进替身的技能实例，再调 To Release。返回说明
function CHG.stgApply(pup, f, sc, s)
    local inst = LO and LO.activeInstance and LO.activeInstance(pup, f.name)
    if not inst then return "替身没有技能实例" end
    local parts = {}
    if type(s.c) == "number" then
        local okW = pcall(function() inst[sc.var] = s.c end)
        local okR, back = pcall(function() return inst[sc.var] end)
        local good = okW and okR and type(back) == "number" and math.abs(back - s.c) < 0.01
        parts[#parts + 1] = string.format("写 %s = %.3f %s（读回 %s）", sc.var, s.c, good and "成功" or "失败", okR and tostring(back) or "读不到")
    else
        parts[#parts + 1] = "对方没报变量值、不写"
    end
    local okF, err = pcall(function() local fn = inst[sc.fn]; fn(inst) end)
    parts[#parts + 1] = string.format("调 %s %s", sc.fn, okF and "成功" or ("失败：" .. tostring(err)))
    return table.concat(parts, "，")
end

function CHG.stageStep(pup, id, f, tn)
    local sc = CHG.STAGE[f.name]
    if not sc or f.stgOff or not valid(pup) then return end
    local s = CHG.stg[id]
    local held = INP and INP.heldT and INP.heldT()[id] ~= nil
    if s and s.n > 0 then
        f.stgOff = true
        local _, _, m = LAT.activeMontage(pup)
        local out1 = sc.rel[m] and ("替身已经自己出手了（" .. m .. "），不改") or CHG.stgApply(pup, f, sc, s)
        if held then INP.release(id, string.format("对方出手第 %d 档", s.n)) end
        CHG.stgLog("§420.1 远端#%d %s 对方第 %d 档到（替身放出 %.2f 秒，按住 %s）→ %s；%s", id, f.name, s.n, tn - f.at,
            held and "中" or "没按上", out1, CHG.stgProbe(pup, f.name, sc))
        return
    end
    if tn - f.at > sc.wait then
        f.stgOff = true
        if held then INP.release(id, "等档位太久") end
        CHG.stgLog("§420.1 远端#%d %s 等 %.1f 秒没收到档位（%s）→ 松开", id, f.name, sc.wait, s and "对方说会报" or "对方旧版没 chs=")
    end
end

-- §139 独眼弓激光（GA_DuYan_Bow_Laser_C，L1 + R2 / 先按住右键再按 Ctrl）：光束每段 2 秒（CostBulletInstanceDuration），
-- 技能变量 CostBulletRemainTime 倒数到 0 时看还按没按着，按着就再耗一段接着照。替身没有输入，第一段照完（约 2.6 秒）就收——
-- 2026-11-07 01:41 实测：替身和我的技能变量一模一样（0.7 秒时 LaserRiseCurrentDuration 0.69 / 0.72、RemainTime 1.31 / 1.28），
-- 只是我按了 3.8 秒、替身照 2 秒；每发只吃到一段伤害。（之前试过补播光束动作 / 调 SpawnLoopLaserNS：不加伤害；光柱后来按 §139.1 补回来）
-- 做法：对方还按着时，替身激光技能的 CostBulletRemainTime 低于 LOW 就写回 FILL，倒数到不了 0；对方松手到点写 0，让它照常收
-- 01:47 实测：续 RemainTime 读回都对，替身技能还是 2.6 秒收——另一个计时是 LaserRiseCurrentDuration（光束升起，LaserRiseDuration
-- = 2.0）：我自己按 3.8 秒时它涨到 3.8，替身到 2 秒左右没按着就收。所以它也往回拨（超过 RISE_HI 写回 RISE_TO）。
-- 替身身上的动作：对方进光束时照播 AM_Hun_UnnamedBow_Loop（sub=，同 §111 紫冥剑召唤的技能内动作），松手那一箭照播 Shoot_Normal
-- 04:30 实验 3 之后：续计时 / 造输入状态都走不通（§140），改成替身每照完一段、对方还按着就再放一次：每段前面有约 0.7 秒拉弓，
-- 伤害一段一段的。剩下不到 RECAST_MIN 秒不再续；一发最多续 RECAST_MAX 次
-- §143 泥头车（马车）：替身没有按键，GA_HorseCart_Charge_C 永远等不到松手——15:12 实测替身一直挂着这个技能、悬在半空
-- （AM_DriveHorseCart 播完车没了人还在驾车状态），之后的招全部返回 false，对方看着就是"飞天、出招看不见、打不到"。
-- 对方松手到点（rel=）就把替身的这个技能 K2_CancelAbility、放回走路；旧版对方没有 rel=：放出 MAX 秒还挂着也取消。
-- 撞人：这招不在 pbz_abilities 表里、名字又带 Charge_C，以前不算攻击招 → 撞到你不开判定窗口，伤害不算（isAttackAbility 认它）
-- §276.9（移植 0.33 分支 §269.11）11-13 观战"人和车没同步"：真人驾车 10 秒多（松了键车照样跑），以前发送方按蓄力招算——松键就发 rel=、
-- 按满 JUDGE_MAX 8 秒也发，接收方 8 秒没等到也自己取消 → 替身提早下车，人（跟着网络位置）和车分开。现在马车发送方只在下车时发 rel=
-- （§276.10：播到下车动作 AM_JumpOffHorseCart，或技能真结束），接收方兜底放宽到 MAX 秒（旧版对方松键就发的 rel= 照旧会让替身提早下车）
CHG.VEHICLE = { names = { GA_HorseCart_Charge_C = 1 }, MAX = 30.0, logN = 0, OFF = "AM_JumpOffHorseCart" }

function CHG.vehicleOff(pup, id, f, tn, why)
    if f.vehOff then return end
    if f.turnAt and CART and tn - f.turnAt < CART.KEEP then return end   -- §434 力荡判定刚生成，来源技能先留着（每帧会再来）
    f.vehOff = true
    local gone = G.cancelAbilities(pup, function(n) return n == f.name end)
    local landed = #gone > 0 and G.hover(pup, false)
    -- §459 11-26 用户"看对方放完马车后，马车消失了人还在播驾驶动作"：§437 力荡时模组自己给替身播的 AM_DriveHorseCart
    -- 不归马车技能管，取消技能车没了、这个动作照播（19:12:39 / 19:13:00 / 19:13:06 / 19:13:27 取消后替身再没换过动作）。
    -- 取消后替身还在上车 / 驾车动作就播下车动作（和发送方一样），播不了就直接收掉
    local am = G.activeMontage or (LAT and LAT.activeMontage)
    local mon = am and select(3, am(pup))
    local stopped
    if type(mon) == "string" and mon:find("HorseCart", 1, true) and not mon:find("JumpOff", 1, true) then
        if playNamed(pup, CHG.VEHICLE.OFF) then stopped = "播下车 " .. CHG.VEHICLE.OFF
        else stopped = (G.retract and G.retract(pup)) and ("收掉 " .. mon) or ("收不掉 " .. mon) end
    end
    if CHG.VEHICLE.logN < 30 then
        CHG.VEHICLE.logN = CHG.VEHICLE.logN + 1
        out("马车：远端#%d %s 放出 %.2f 秒，%s → 替身取消技能 %s%s%s", id, f.name, tn - f.at, why,
            #gone > 0 and table.concat(gone, ",") or "（已经没在放）", landed and "，放回走路" or "",
            stopped and ("，替身动作 " .. stopped) or "")
    end
end

CHG.LASER = { name = "GA_DuYan_Bow_Laser_C", var = "CostBulletRemainTime", LOW = 0.6, FILL = 1.0, EVERY = 0.1, max = 15.0, logN = 0,
              RECAST_MIN = 1.2, RECAST_MAX = 8, BEAM_AT = 0.6, beamLogN = 0,
              rise = "LaserRiseCurrentDuration", RISE_HI = 1.6, RISE_TO = 1.2,
              loop = "AM_Hun_UnnamedBow_Loop", shoot = "AM_Hun_UnnamedBow_Shoot_Normal" }

-- 发：我这一帧的动作 m（上一帧 prev）要不要当激光的技能内动作发：进光束、光束后松手那一箭
function CHG.isLaserSub(m, prev)
    return m == CHG.LASER.loop or (m == CHG.LASER.shoot and prev == CHG.LASER.loop)
end

-- 收：sub= 里的动作是不是激光的
function CHG.isLaserIn(m)
    return m == CHG.LASER.loop or m == CHG.LASER.shoot
end

-- §140 输入状态同步第 1 步：只读探针（玩家进光束时、替身放激光 0.3 秒时各记一次，最多 PROBE_MAX 次；函数表只在头一次）
CHG.LASER.probeN, CHG.LASER.PROBE_MAX = 0, 14
function CHG.holdProbe(actor, who)
    if CHG.LASER.probeN >= CHG.LASER.PROBE_MAX then return end
    CHG.LASER.probeN = CHG.LASER.probeN + 1
    for _, l in ipairs(G.holdTaskProbe(actor, who, CHG.LASER.probeN <= 2) or {}) do out("输入探针：%s", l) end
end

-- §140 第 2 步实验：替身放名单里的招之前给它"按着"对应的键（G.inputEnsure / inputHold），对方松手到点松开。
-- 关掉：net/inp_off.txt。实验开着时激光不再续计时（看替身自己会不会照到松手）
-- 04:30 实验 3：组件、技能变量、Controller、按住都接上了，替身的等松手任务还是不建（多半要玩家控制器），实验先关（KEYS 空）
-- 11-23 贪狼按住转圈（用户"蓄力的过程只有开头和结束砸下来，过程中的旋转只有动作没有武器没有判定"）：
-- 替身这招放出 0.61 秒技能自己就进 End（技能在检查点问 GetSGameInputComponent(角色):IsHolding，替身没组件 = 没按着），
-- 之后 §407 补的 Loop 只是动作，技能已在收尾（武器收、旋转判定不生成）。§140 实验 1 实测过：新建的组件
-- GetSGameInputComponent 返回的"就是新建的"、IsHolding 读回 true——激光不行是因为它走的是另一种等松手任务，
-- 贪狼 / 金瓜旋转是直接问 IsHolding（资产里都有 IsHolding + GetSGameInputComponent，没有等松手任务）。
-- 资产看不出问的是重击键还是影武键，两个都按住。对方松手 / 放了下一招 / 技能结束 / 记录过期时松开
local INP_HOLD2 = { "/PBZInput/InputActions/IA_ShachiAbility_Hold.IA_ShachiAbility_Hold", "/PBZInput/InputActions/IA_AttackH_Press.IA_AttackH_Press" }
-- 金瓜按住连击 / 空中下砸（用户 11.23 在线仍"视为不按住"）：资产里同样问 GetSGameInputComponent:IsHolding，导入的键是
-- 影武键 IA_ShachiAbility_Hold / IA_ShachiAbility。按住连击另有一个增强输入事件绑定（只有玩家控制器会触发，替身收不到），
-- 能补的只有 IsHolding 这一路；空中只有 IsHolding
local INP_SHACHI = { "/PBZInput/InputActions/IA_ShachiAbility_Hold.IA_ShachiAbility_Hold", "/PBZInput/InputActions/IA_ShachiAbility.IA_ShachiAbility" }
-- §479 偃月刀大招（用户 11-30"提前释放无效，在线只会等到自然释放最后一击"）：大招 GA 资产导入的键是 IA_CombatArt
--   （黑魔伤 C1 / 混沌 / 邪扇 / 妖刀的大招同一个），日志里按住时读到 IA_CombatArt_Hold；两个都按住，对方松手（rel=）到点松开 →
--   技能自己按 IsHolding 走收招、出次元斩
local INP_ULT = { "/PBZInput/InputActions/IA_CombatArt_Hold.IA_CombatArt_Hold", "/PBZInput/InputActions/IA_CombatArt.IA_CombatArt" }
INP = { KEYS = { GA_TanLang_Normal_C = INP_HOLD2, GA_JinGua_RoAttack_C = INP_HOLD2,
                 GA_Hun_YanYueDao_C_C = INP_ULT,
                 GA_JinGua_Normal_C = INP_SHACHI, GA_JinGua_Air_C = INP_SHACHI,
                 GA_BrutalAxe_Normal_C = CHG.AXE_HOLD, GA_BrutalAxe_Sprint_C = CHG.AXE_HOLD,      -- §420.1 巨斧：按住才涨档
                 -- §424 黄金火铳站立第二发（用户 11.23"第二发子弹没伤害"；17:21 IGNIZ 打我 4 轮：Normal_02 每轮 −251.5，
                 -- Normal_04 一次都没中）。第一发资产里有 GAA_ShachiBulletInstant（放出来就出子弹）；第二发没有，
                 -- 靠 Is Holding / Released / Min Duration Reached 那套（GetSGameInputComponent:IsHolding）→ 替身没输入 = 没出子弹。
                 -- 资产里没导入具体的键，按金瓜那组影武键按住；对方松手 / 下一招 / 技能结束时松开
                 GA_HuangJinHuoChong_Normal_04_C = INP_SHACHI,
                 -- §432 铁拳套三段蓄力（用户 11-24"3 段蓄力攻击或者精准释放似乎都是无效的，在线只默认了瞬发"）：Charge_A / AA / AAA 继承
                 -- GA_TieKuangQuanTao_ChargeBase，资产里只有 IsHolding（按住松手招_全表），子弹按档位选 Lv0 / Lv1 / Lv2。
                 -- 11-24 挨打方日志 14:05:25–14:05:40 替身 9 拳全是 *_Lv0（对方 #377 按了 0.75 秒也是 Lv0）= 替身没输入、永远当瞬发。
                 -- 发送方按住的是影武键（"开始 GA_TieKuangQuanTao_Charge_A_C 时按着的输入 IA_ShachiAbility_Hold"），按金瓜那组；
                 -- 对方松手（rel= 到点，pupStep）/ 下一招 / 技能结束时松开 → 档位和"精准释放"按对方按住的秒数由游戏自己算
                 GA_TieKuangQuanTao_Charge_A_C = INP_SHACHI, GA_TieKuangQuanTao_Charge_AA_C = INP_SHACHI,
                 GA_TieKuangQuanTao_Charge_AAA_C = INP_SHACHI,
                 -- §434 游龙头高压水柱（11-24 两边日志：发送方 Start 按住 5.66 秒、13:42 打木桩每 0.5 秒 -70；收方替身
                 -- 远端#310 放出 1.01 秒就进 End、一下没碰到）。资产 GA_YouLongHead_Water 是等松手任务（Release Task / Can Release
                 -- Task，OnRelease / OnAlreadyRelease，导入的键 IA_ShachiAbility_Hold）：放出约 1 秒（CanRelease）才建任务、建的时候
                 -- 没按着就 OnAlreadyRelease 收招，水柱 B_YouLongHead_Loop 那一段根本没出。替身先按住影武键让任务看到"按着"；
                 -- 松开后任务不一定收得到（删键不发松手事件）→ INP.AFTER 兜底收招
                 GA_YouLongHead_Water_C = INP_SHACHI,
                 -- §464（用户 11-29 游龙叉蓄力提前判定）：投掷是等松手任务，替身没按着 0.68–0.78 秒就自己扔（对方按 1.1 秒也一样），
                 -- 档位也永远是 Normal。按住影武键，对方 rel= 到点再松，出手时间 / 档位由游戏按按住时长算
                 GA_YouLongCha_Normal_C = INP_SHACHI,
                 -- §437 泥头车（用户 11-24"替身没放出来"）：GA_HorseCart_Charge 也是等松手任务（OnRelease / OnAlreadyRelease，
                 -- 导入 IA_ShachiAbility_Hold），替身没按着 → 约 1.86 秒自己下车（收方 14:01:29 / 37 / 57），之后对方的力荡
                 -- 落在已经下车的替身上。按住影武键一直到对方下车的 rel=（§276.10 发送方只在下车时发）/ 技能结束
                 GA_HorseCart_Charge_C = INP_SHACHI,
                 -- §439 拙壁盾举盾（11-25 收方日志 14:35–14:47：对方按 3.4–9.9 秒，替身盾只撑 1.6–4 秒——拉回收盾第一帧暂停
                 -- 约 1 秒后技能照样结束、盾收掉，之后只剩补的举盾姿势）。发送方举盾时按着的是影武键（"开始 GA_ZhuoBiDun_C 时
                 -- 按着的输入 IA_ShachiAbility_Hold"）。替身按住影武键让技能自己一直举着；松开：对方 rel= 到点（pupStep）/
                 -- 下一招 / HOLD_MAX / 回合切换（SHIELD.holdOne 收尾）。拉回暂停留着当兜底（按住不生效时）
                 -- §455 只按影武长按键（发送方举盾时 HoldingInputs 只有 IA_ShachiAbility_Hold）；以前连 IA_ShachiAbility 一起按，
                 -- 和对方实际按着的不一样。举盾技能格挡后看这个键松没松决定要不要盾反（替身没按着 = 格挡完马上自己盾反）
                 GA_ZhuoBiDun_C = { "/PBZInput/InputActions/IA_ShachiAbility_Hold.IA_ShachiAbility_Hold" } },
        -- §432 这些招只在对方发 rel=（新版）时才按住：等不到松手会一直按到记录过期，替身每拳都打满档
        -- §439 举盾同理：旧版对方等不到松手会举满 45 秒
        NEED_REL = { GA_TieKuangQuanTao_Charge_A_C = true, GA_TieKuangQuanTao_Charge_AA_C = true, GA_TieKuangQuanTao_Charge_AAA_C = true,
                     GA_ZhuoBiDun_C = true, GA_YouLongCha_Normal_C = true },   -- §464 旧版对方没有 rel=：不按，照旧马上扔
        -- 激光实验时：GA_DuYan_Bow_Laser_C = "/PBZInput/InputActions/IA_ShachiAbility_Hold.IA_ShachiAbility_Hold"
        OFF_FILE = (NET_DIR or "net") .. "/inp_off.txt", logN = 0,
        -- §434 至少按住这么久（秒）才松：对方点按（rel= 0.06–0.09 秒，和出招同一包到）时替身按下马上又松开。
        -- 11-24 14:03 火铳第二发 Normal_04 四次全落空（远端#362：按住 IsHolding true → 同一帧"对方按了 0.09 秒"松开），
        -- 11-23 22:32 双开按到技能结束那次是中的。对方放下一招 / 技能结束 / 重置照常马上松
        MIN_HOLD = { GA_HuangJinHuoChong_Normal_04_C = 1.0 },
        -- §434 松开后 grace 秒技能还在、也没进收招动作 → 取消技能、补播收招（删键不一定让等松手任务收到松手）
        AFTER = { GA_YouLongHead_Water_C = { grace = 0.4, endm = "Hun_ShaChi_YouLongTou_Skill_01_End_Montage" },
                  -- §472 游龙叉只诊断不取消（取消会丢掉这一发）：松开 0.5 秒还停在举叉动作 = 等松手任务没收到松手，客机看不到投掷
                  GA_YouLongCha_Normal_C = { grace = 0.5, diag = true, stuck = "Hun_ShaChi_YouLongCha_Attack_Montage" } },
        after = {} }
-- §434 计时（测试桩里 G.now 可能没有）
function INP.now() return (now and now()) or os.clock() end
-- 按住的记录放在 CHG 上（CHG 在观战 / 多人房按对手各一份，PEER.GLOB；远端编号各对手各自从 1 数，放全局会串）
function INP.heldT() CHG.inpHeld = CHG.inpHeld or {}; return CHG.inpHeld end

function INP.log(fmt, ...)
    INP.logN = INP.logN + 1
    if INP.logN <= 200 then out(fmt, ...) end      -- §432 60 → 200：11-24 那局 14:03 就用完，后面贪狼 / 金瓜按没按上看不到
end

function INP.off()
    local f = io.open(INP.OFF_FILE, "r")
    if f then f:close(); return true end
    return false
end

-- 放之前：名单里的招 → 替身按住这招的键。返回 是否按上了
-- §534 格挡架势（用户 12-09"大多情况下对方防御这边还是看不到"）：对方按住格挡时举着架势，替身放 GA_Hun_*_Stance_C 却撑不住——
--   15:00 那局 21 次架势 9 次放不出、放出来的没人按着格挡键马上结束，替身站着不动，只在挨刀时闪一下格挡动作。
--   资产里这些架势的 CurrentInput 都是 IA_Deflect（偃月刀 YanYueDao_Stance 不是格挡、不算）→ 替身放之前按住 IA_Deflect，
--   架势自己一直举着；对方 gd=0（不在格挡了）/ 替身架势没了 / 按住超过 GUARD_MAX 秒时松开（INP.guardStep）。
--   只对会发 gd= 的对方（NET.rgd ~= nil）：旧版对方不发，等不到松手会一直举着
-- §593 12-29：格挡键不在 /PBZInput 里（12-26 本地双人从 IMC_Deflect 读出来、游戏里按过）。以前路径写错，§534 一次都没按上，
--   而且按 / 松各白找一遍，每次卡 40–55 ms（对手一举格挡就顿一下）
INP.GUARD = { "/PBZDeflectSystem/Input/IA_Deflect.IA_Deflect" }
INP.GUARD_MAX, INP.GUARD_CHK, INP.GUARD_GONE = 60.0, 0.3, 0.6
INP.GUARD_DROP = 0.15     -- §593 对方松开格挡、键也松了，这么久后替身架势还在 → 取消。12-29 双开：删键后替身一次都没自己放下（5 次全靠这里），原来 0.8 会晚一秒才放
function INP.isGuardStance(name)
    return type(name) == "string" and name:match("^GA_Hun_[%w_]+_Stance_C$") ~= nil and name ~= "GA_Hun_YanYueDao_Stance_C"
end
function INP.press(pup, name, id)
    local ia = INP.KEYS[name]
    local guard = false
    if not ia and INP.isGuardStance(name) and NET and NET.rgd ~= nil then ia, guard = INP.GUARD, true end
    if not ia or not G.inputEnsure or INP.off() then return false end
    if INP.NEED_REL and INP.NEED_REL[name] and not CHG.peerRel then return false end   -- §432
    local comp, how = G.inputEnsure(pup)
    if how ~= "已有" then INP.log("输入实验：替身输入组件 %s", tostring(how)) end
    if not comp then return false end
    local list = type(ia) == "table" and ia or { ia }
    local any = false
    for _, one in ipairs(list) do
        local r, isH = G.inputHold(comp, one, true, G.worldTime(pup) or 0.0)     -- 值 = 按下时的世界时间（同玩家）
        INP.log("输入实验：远端#%d %s 放之前替身按住 %s：%s，IsHolding → %s", id, name, one:match("([%w_]+)$"), r, tostring(isH))
        any = any or isH == true
    end
    INP.heldT()[id] = { comp = comp, ia = list, name = name, ok = any, pup = pup, at = INP.now(), guard = guard or nil,
                        minUntil = INP.MIN_HOLD[name] and (INP.now() + INP.MIN_HOLD[name]) or nil }
    return any
end

-- §534 按着格挡的那些：对方松开格挡 / 替身架势没了 / 太久 → 松开。每帧（INP.tick）调，隔 GUARD_CHK 秒看一次
function INP.guardStep(t)
    for id, h in pairs(INP.heldT()) do
        if h.guard and (t >= (h.chkAt or 0) or (NET and NET.rgd == false)) then      -- §593 对方一松开当帧就松，别的 0.3 秒看一次
            h.chkAt = t + INP.GUARD_CHK
            local why
            if NET and NET.rgd == false then why = "对方松开格挡"
            elseif t - h.at >= INP.GUARD_MAX then why = "按住超过上限"
            elseif t - h.at >= INP.GUARD_GONE and LO and LO.activeInstance and not LO.activeInstance(h.pup, h.name) then why = "替身架势没了" end
            if why == "对方松开格挡" then CHG.guardAft = { name = h.name, pup = h.pup, at = t + INP.GUARD_DROP } end   -- CHG 按对手各一份
            if why then INP.release(id, why) end
        end
    end
end

-- §593 松开后兜底：对方已经不在格挡、也没再举，替身架势却没放下 → 取消这个架势技能
function INP.guardDrop(t)
    local a = CHG.guardAft
    if not a or t < a.at then return end
    CHG.guardAft = nil
    if not (NET and NET.rgd == false) then return end
    for _, h in pairs(INP.heldT()) do if h.guard then return end end      -- 又举起来了
    if not (valid(a.pup) and LO and LO.activeInstance and LO.activeInstance(a.pup, a.name)) then return end
    local gone = {}
    if G and G.cancelAbilities then
        local okC, r = pcall(G.cancelAbilities, a.pup, function(n) return n == a.name end)
        if okC and type(r) == "table" then gone = r end
    end
    INP.log("§593 %s 对方松开格挡 %.2f 秒后替身还举着 → 取消 %s", a.name, INP.GUARD_DROP, #gone > 0 and table.concat(gone, ",") or "（没取消掉）")
end

-- 对方松手到点 → 替身松开
function INP.release(id, why)
    local h = INP.heldT()[id]
    if not h then return end
    INP.heldT()[id] = nil
    local af = INP.AFTER[h.name]
    if af and h.pup and why ~= "技能结束" and why ~= "没放出来" and why ~= "重置" then
        INP.after[id] = { name = h.name, pup = h.pup, at = INP.now() + af.grace, endm = af.endm, why = why }
    end
    for _, one in ipairs(type(h.ia) == "table" and h.ia or { h.ia }) do
        -- §432 连招（铁拳套 A→AA→AAA、金瓜按住连击）下一招放之前已经按上同一个键：上一招到点松手别把下一招的也松了
        local other = INP.otherHolder(id, h.comp, one)
        if other then
            INP.log("输入实验：远端#%d 到点（%s）但远端#%d 还按着 %s → 不松", id, why, other, one:match("([%w_]+)$"))
        else
            local r, isH = G.inputHold(h.comp, one, false)
            INP.log("输入实验：远端#%d 替身松开 %s（%s）：%s，IsHolding → %s", id, one:match("([%w_]+)$"), why, r, tostring(isH))
        end
    end
end

-- 别的远端招还按着同一个替身输入组件上的同一个键 → 返回那个招号
function INP.otherHolder(id, comp, one)
    for oid, o in pairs(INP.heldT()) do
        if oid ~= id and (o.comp == comp or (sameObj and sameObj(o.comp, comp))) then
            for _, k in ipairs(type(o.ia) == "table" and o.ia or { o.ia }) do
                if k == one then return oid end
            end
        end
    end
    return nil
end

-- 按住期结束的几个地方都叫这个（没按着的招什么都不做）。soft = 对方松手到点（MIN_HOLD 没到就先记着，INP.tick 到点再松）
function INP.done(id, why, soft)
    local h = INP.heldT()[id]
    if not h then return end
    if soft and h.minUntil and INP.now() < h.minUntil then
        if not h.defer then INP.log("输入实验：远端#%d %s %s，至少按住 %.1f 秒 → 到点再松", id, h.name, why, INP.MIN_HOLD[h.name] or 0) end
        h.defer = why
        return
    end
    INP.release(id, why)
end

-- 每帧（CHG.pupStep 开头）：MIN_HOLD 到点的松开；AFTER 松开后技能还挂着的收掉。都空时不读
function INP.tick(tn)
    local t = INP.now()
    for id, h in pairs(INP.heldT()) do
        if h.defer and h.minUntil and t >= h.minUntil then INP.release(id, h.defer .. "（按满最短时间）") end
    end
    INP.guardStep(t)      -- §534
    INP.guardDrop(t)      -- §593
    if not next(INP.after) then return end
    for id, a in pairs(INP.after) do
        if t >= a.at then
            INP.after[id] = nil
            local pup = a.pup
            local live = valid(pup) and LO and LO.activeInstance and LO.activeInstance(pup, a.name)
            local m = live and montageOf(pup) or ""
            local af = INP.AFTER[a.name]
            if af and af.diag then
                if live and m == af.stuck then
                    INP.log("§472 输入实验：远端#%d %s 替身松开 %.1f 秒后还在举（%s）→ 等松手任务没收到松手，这一发没扔出去", id, a.name, af.grace, m)
                end
            elseif live and m ~= a.endm then
                local gone = {}
                if G and G.cancelAbilities then
                    local okC, r = pcall(G.cancelAbilities, pup, function(n) return n == a.name end)
                    if okC and type(r) == "table" then gone = r end
                end
                local okE = a.endm and CHG.spinPlay(pup, a.endm)
                INP.log("输入实验：远端#%d %s 替身松开 %.1f 秒后技能还在（动作 %s）→ 取消技能 %s，补播收招 %s", id, a.name,
                    INP.AFTER[a.name] and INP.AFTER[a.name].grace or 0, m ~= "" and m or "无", #gone > 0 and table.concat(gone, ",") or "（没取消掉）",
                    okE and "成功" or "失败")
            elseif live then
                INP.log("输入实验：远端#%d %s 替身松开后自己进了收招（%s）", id, a.name, m)
            end
        end
    end
end

function CHG.laserLog(fmt, ...)
    CHG.LASER.logN = CHG.LASER.logN + 1
    if CHG.LASER.logN <= 40 then out(fmt, ...) end
end

-- 这一招最多等多久（判定窗口 / 记录保留）
function CHG.maxAge(name)
    if CHG.VEHICLE and CHG.VEHICLE.names[name] then return CHG.VEHICLE.MAX end      -- §437 马车骑 10 秒以上：记录（和按住的键）留到 MAX，不在 8 秒 + 2 过期松键
    if SHOT and SHOT.FAM[name] then return math.max(CHG.JUDGE_MAX, SHOT.FAM[name].endMax or SHOT.END_MAX) end   -- §377 一招里好几发：等到对方收招
    return name == CHG.LASER.name and CHG.LASER.max or CHG.JUDGE_MAX
end

-- 替身还在播光束动作（Loop 自己不停）就收掉
function CHG.laserStopLoop(pup)
    if valid(pup) and montageOf(pup) == CHG.LASER.loop then return cutMontage(pup) end
    return nil
end

-- 每帧（隔 EVERY 秒读一次）：替身放的激光，对方还按着就续，松手到点收
function CHG.laserStep(pup, id, f, tn)
    local L = CHG.LASER
    if f.name ~= L.name or f.laserDone or tn < (f.laserAt or 0) then return end
    f.laserAt = tn + L.EVERY
    for oid, of in pairs(CHG.fired) do if oid > id and of.name == f.name then f.laserDone = true; return end end  -- 已经放了下一发
    local inst = valid(pup) and LO.activeInstance(pup, L.name)
    local secs = CHG.rel[id]
    -- 对方那边已经射出光束后那一箭（松手或暗源用完都会）也算到点：暗源先用完、键还按着时 rel= 会晚到
    local over = (secs and tn >= f.at + secs) or f.shotAt ~= nil or tn - f.at > L.max
    if inst then
        f.seen = true
        if over then                       -- 对方松手到点：本段照完前收掉
            local ok = pcall(function() inst[L.var] = 0.0 end)
            f.laserDone = true
            CHG.laserStopLoop(pup)
            CHG.laserLog("独眼弓激光：远端#%d 对方%s → 替身光束收（%s 写 0 %s，%.2f 秒，续放 %d 次）", id,
                secs and string.format("按了 %.2f 秒", secs) or "按太久", L.var, ok and "成功" or "失败", tn - f.at, f.recastN or 0)
        elseif not CHG.laserBeamAlive(f) and tn - (f.waitAt or f.at) >= L.BEAM_AT then
            CHG.laserBeamOn(pup, id, f, inst)      -- §139.1 这一段拉弓完了：补上弓射出的光柱
        end
        return
    end
    -- 技能没了：对方还按着、剩下的够再照一段 → 再放一次（§140 实验 3 结论：替身走不了"按着"那条路，只能一段一段续）
    local left = secs and (f.at + secs - tn) or (L.max - (tn - f.at))
    if f.seen and not over and left >= L.RECAST_MIN and (f.recastN or 0) < L.RECAST_MAX then
        f.recastN = (f.recastN or 0) + 1
        local okR = RECM.activateOnPuppet(pup, f.name, NET.sub, "远端#" .. id .. " 激光续放")
        CHG.laserLog("独眼弓激光：远端#%d 替身照完一段（%.2f 秒），对方还按着（%s）→ 续放第 %d 次 %s", id, tn - f.at,
            secs and string.format("一共按 %.2f 秒，还剩 %.2f", secs, left) or "还没松手", f.recastN, okR and "成功" or "失败")
        if okR then f.seen, f.waitAt = false, tn; return end
    end
    if over then CHG.laserStopLoop(pup) end
    if f.seen or tn - (f.waitAt or f.at) > 1.0 then        -- 刚放出来时技能可能还没挂上，等 1 秒
        f.laserDone = true
        if f.recastN then CHG.laserLog("独眼弓激光：远端#%d 替身激光结束（%.2f 秒，续放 %d 次）", id, tn - f.at, f.recastN) end
    end
end

-- §139.1 激光柱：真人的激光 = 弓射出的一道持续光柱 + 两只眼睛按节奏打；替身只有眼睛（伤害也是眼睛打的）。
-- 每段拉弓完让替身的激光技能自己调 SpawnLoopLaserNS 生成光柱（01:40 试过：调用成功、光柱一直挂着不收——技能在光柱自己的
-- RemoveLaserNS 之前就结束了），所以光柱归这一发管：每帧对准你（锁定点），对方松手 / 下一发 / 结束时模组自己收掉。
-- 段与段之间光柱还在就接着用，不重复生成
CHG.LASER.beams = {}

function CHG.laserBeamAlive(f)
    for _, c in ipairs(f.beam or {}) do if valid(c) then return true end end
    return false
end

-- 光柱对准的点：你的锁定点（别人锁你时镜头 / 子弹对着的点），没有就你身上往上 50
function CHG.laserAimAt()
    local p1 = PEER.tgt()
    if not valid(p1) then return nil end
    local comp = rawProp(p1, "LockViewTarget")
    local a = valid(comp) and try("laser aim", function() return comp:K2_GetComponentLocation() end)
    if a then return a end
    local l = try("laser aim", function() return p1:K2_GetActorLocation() end)
    return l and { X = l.X, Y = l.Y, Z = l.Z + 50 } or nil
end

function CHG.laserBeamOn(pup, id, f, inst)
    local L = CHG.LASER
    local comps, info = G.laserBeamSpawn(inst)
    L.beamLogN = L.beamLogN + 1
    local names = {}
    for _, c in ipairs(comps or {}) do names[#names + 1] = shortName(full(c)) end
    if not comps or #comps == 0 then
        f.beam = {}
        if L.beamLogN <= 20 then out("独眼弓激光：远端#%d 替身光柱生成失败（%s）", id, comps and "没找到组件" or tostring(info)) end
        return
    end
    f.beam = comps
    L.beams[id] = f
    local n = BOWAIM.aimBeam(pup, comps)
    if L.beamLogN <= 20 then
        out("独眼弓激光：远端#%d 替身光柱 %s（%s），转向 %d/%d", id, table.concat(names, ","), tostring(info), n, #comps)
    end
    CHG.laserEmitOn(pup, id, f, inst)        -- §139.7 光柱的伤害
end

-- §139.7 光柱的伤害：替身技能的子弹数据 CreateBullet 生成伤害发射器（见 G.laserEmitterSpawn），每帧跟着光柱挪 / 转，
-- 收光柱时一起收。关掉：net/emit_off.txt
CHG.LASER.EMIT_OFF = (NET_DIR or "net") .. "/emit_off.txt"
CHG.LASER.emitLogN = 0

function CHG.laserEmitLog(fmt, ...)
    CHG.LASER.emitLogN = CHG.LASER.emitLogN + 1
    if CHG.LASER.emitLogN <= 40 then out(fmt, ...) end
end

-- 光柱现在的位置和朝向（第一根光柱组件；朝向 = 对方镜头 / 对准你）
function CHG.laserBeamPose(pup, f)
    local c = f.beam and f.beam[1]
    local at = c and valid(c) and try("beam loc", function() return c:K2_GetComponentLocation() end)
    local r = not NET.rlk and BOWAIM.peer(now())
    if not r and at then
        local me = CHG.laserAimAt()
        if me then
            local dx, dy, dz = me.X - at.X, me.Y - at.Y, me.Z - at.Z
            r = { Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))), Yaw = math.deg(math.atan(dy, dx)) }
        end
    end
    return at, r or { Pitch = 0, Yaw = 0 }
end

function CHG.laserEmitOn(pup, id, f, inst)
    local fh = io.open(CHG.LASER.EMIT_OFF, "r")
    if fh then fh:close(); return end
    local at, r = CHG.laserBeamPose(pup, f)
    local e, how = G.laserEmitterSpawn(inst, pup, at, r)
    f.emitter = e
    CHG.laserEmitLog("独眼弓激光：远端#%d 替身光柱伤害发射器 %s（%s）", id, e and G.emitterInfo(e) or "没生成", tostring(how))
    CHG.laserEyesOn(pup, id, f, inst)        -- §139.8
end

-- §139.8 眼睛：激光技能资产引用子弹数据 BD_DuYan_Bow_Eye 和武器升级标签 CharacterState.WeaponUpgrade.DuYanBow.LaserEyes
-- （用户：光柱出来后召唤两只眼睛按节奏打）。替身照发射器的办法用它生成（CreateBullet + Initialize + Start），收光柱时一起收。
-- 日志记你和替身有没有这个标签（11:30 都读不到，先不按它开关）
CHG.LASER.EYE_BD = "/PBZCombatAsset/ActorData/Players/Hun/BulletData/DuYanBow/BD_DuYan_Bow_Eye.BD_DuYan_Bow_Eye"
CHG.LASER.EYE_TAG = "CharacterState.WeaponUpgrade.DuYanBow.LaserEyes"
CHG.LASER.EYES = 2

function CHG.hasTag(actor, tag)
    if not valid(actor) then return false end
    for _, t in ipairs(tagsOf(actor) or {}) do if t == tag then return true end end
    return false
end

-- 12:03 实测：2 只生成在同一点，叠成一只；约 2 秒就结束（状态 3）而光柱还在照 → 一左一右（替身右手方向 ±EYE_SIDE、往上 EYE_UP）生成，
-- 都没了而光柱还在就再生成（CHG.laserBeamStep）。返回 最后一次的说明
-- 12:1x 用户：往上 110 时眼睛约 4 米高、比原版高太多（眼睛自己还往上飘）→ 往下 60（替身位置是胶囊中心，约在腰）
CHG.LASER.EYE_SIDE, CHG.LASER.EYE_UP = 90.0, -60.0

function CHG.laserEyesSpawn(pup, f, inst, bd)
    local L = CHG.LASER
    local loc = try("pup loc", function() return pup:K2_GetActorLocation() end)
    if not loc then return "读不到替身位置" end
    local _, r = CHG.laserBeamPose(pup, f)
    local y = math.rad(r.Yaw or 0)
    local rx, ry = -math.sin(y), math.cos(y)
    local how
    for i = 1, L.EYES do
        local side = (i == 1) and 1 or -1
        local at = { X = loc.X + rx * L.EYE_SIDE * side, Y = loc.Y + ry * L.EYE_SIDE * side, Z = loc.Z + L.EYE_UP }
        local e, h = G.laserEmitterSpawn(inst, pup, at, r, bd)
        if e then f.eyes[#f.eyes + 1] = e end
        how = h
    end
    f.eyeBD = bd
    return how
end

-- 眼睛都没了（无效或状态不是 2）
function CHG.laserEyesGone(f)
    for _, e in ipairs(f.eyes or {}) do
        if valid(e) and rawProp(e, "BulletStatus") == 2 then return false end
    end
    return true
end

-- §139.9 对方的光柱有没有眼睛（点没点 LaserEyes 升级）：对方进光柱 1 秒后数自己名下的眼睛子弹，状态包 eye=1 / 0（还没数过 "-"）。
-- 替身：eye=0 不生成、已经生成的收掉；eye=1 / 没有这个字段（旧版 / 还没数过）照生成
BOWEYE = { CLS = "BP_DuYanBow_Bullet_Eye_C", AFTER = 1.0 }

-- 发
function BOWEYE.wire(p1, tn)
    if NET.hrPrev == CHG.LASER.loop then
        BOWEYE.loopAt = BOWEYE.loopAt or tn
        if not BOWEYE.checked and tn - BOWEYE.loopAt >= BOWEYE.AFTER and valid(p1) then
            BOWEYE.checked = true
            local was = NET.myEyes
            NET.myEyes = G.countBullets(BOWEYE.CLS, p1) > 0
            if was ~= NET.myEyes then out("独眼弓：我的光柱%s眼睛（发 eye=%s）", NET.myEyes and "有" or "没有", NET.myEyes and "1" or "0") end
        end
    else
        BOWEYE.loopAt, BOWEYE.checked = nil, false
    end
    if NET.myEyes == nil then return "-" end
    return NET.myEyes and "1" or "0"
end

-- 收
function BOWEYE.recv(v)
    if v == "1" then NET.reye = true elseif v == "0" then NET.reye = false else NET.reye = nil end
end

function CHG.laserEyesOn(pup, id, f, inst)
    local L = CHG.LASER
    if NET.reye == false then
        CHG.laserEmitLog("独眼弓激光：远端#%d 对方的光柱没有眼睛（eye=0）→ 替身不生成", id)
        return
    end
    local hasP, hasMe = CHG.hasTag(pup, L.EYE_TAG), CHG.hasTag(PEER.tgt(), L.EYE_TAG)
    -- 11:30 实测：你和替身都读不到这个标签，可你自己放激光时有眼睛 → 标签读法 / 开关不对，先不看标签、每次都生成

    local bd = LO.geClass(L.EYE_BD)
    if not bd then CHG.laserEmitLog("独眼弓激光：远端#%d 眼睛子弹数据加载不了", id); return end
    -- 11:4x 用户：只出来 1 只（真人 2 只）、朝天上射（同 §119 火枪：替身瞄准组件没锁目标）→ 生成 2 只；
    -- 眼睛在的时候替身瞄准组件锁你（对方没锁你时光柱收了就撤，同火枪）
    local tn = now()
    ZMX.p1Lock(false, "独眼弓眼睛"); ZMX.p1LockUntil = tn + L.max
    local tc = LO.targetingComp(pup)
    if tc then ZMX.tcLock(tc); if not NET.rlk then ZMX.tcUnlockAt = tn + L.max end end
    f.eyes, f.eyesAt = {}, tn
    local how = CHG.laserEyesSpawn(pup, f, inst, bd)
    CHG.laserEmitLog("独眼弓激光：远端#%d 替身眼睛 %d/%d 只（%s；瞄准组件%s；你%s眼睛升级）", id, #f.eyes, L.EYES, tostring(how),
        tc and "锁你" or "没有", hasMe and "有" or "没有")
end

function CHG.laserEmitOff(id, f, why)
    if f.eyes and not NET.rlk then ZMX.p1LockUntil, ZMX.tcUnlockAt = 0, now() end   -- §139.8 眼睛收了：撤掉锁你
    for _, e in ipairs(f.eyes or {}) do G.destroyActor(e) end      -- §139.8
    f.eyes = nil
    if not f.emitter then return end
    local info = G.emitterInfo(f.emitter)
    local ok = G.destroyActor(f.emitter)
    f.emitter = nil
    CHG.laserEmitLog("独眼弓激光：远端#%d 收伤害发射器（%s）%s：收之前 %s", id, why, ok and "成功" or "失败", info)
end

function CHG.laserBeamOff(id, f, why)
    local L = CHG.LASER
    local n = G.destroyComps(f.beam)
    CHG.laserEmitOff(id, f, why)             -- §139.7
    f.beam, L.beams[id] = nil, nil
    L.beamLogN = L.beamLogN + 1
    if L.beamLogN <= 20 then out("独眼弓激光：远端#%d 替身光柱收（%s，收了 %d 个）", id, why, n) end
end

-- 每帧：光柱对准你；这一发收了 / 记录没了 / 替身没了就收光柱
function CHG.laserBeamStep(pup)
    local L = CHG.LASER
    for id, f in pairs(L.beams) do
        if CHG.fired[id] ~= f then CHG.laserBeamOff(id, f, "记录没了")
        elseif f.laserDone or not valid(pup) then CHG.laserBeamOff(id, f, f.laserDone and "这一发收了" or "替身没了")
        else
            BOWAIM.aimBeam(pup, f.beam)
            -- §139.9 对方说他的光柱没有眼睛：收掉
            if f.eyes and NET.reye == false then
                for _, e in ipairs(f.eyes) do G.destroyActor(e) end
                f.eyes = nil
                CHG.laserEmitLog("独眼弓激光：远端#%d 对方的光柱没有眼睛（eye=0）→ 收掉替身的眼睛", id)
            end
            -- §139.8 眼睛都没了、光柱还在 → 再生成一对（真人按着时一直有眼睛）
            if f.eyes and f.eyeBD and now() - (f.eyesAt or 0) > 0.5 and CHG.laserEyesGone(f) then
                local inst = LO.activeInstance(pup, CHG.LASER.name)
                if inst then
                    for _, e in ipairs(f.eyes) do G.destroyActor(e) end
                    f.eyes, f.eyesAt = {}, now()
                    f.eyesN = (f.eyesN or 1) + 1
                    local how = CHG.laserEyesSpawn(pup, f, inst, f.eyeBD)
                    if f.eyesN <= 3 then CHG.laserEmitLog("独眼弓激光：远端#%d 眼睛没了、光柱还在 → 第 %d 对 %d 只（%s）", id, f.eyesN, #f.eyes, tostring(how)) end
                end
            end
            if f.emitter then                 -- §139.7 发射器跟着光柱（位置 + 朝向）
                local at, r = CHG.laserBeamPose(pup, f)
                local okM = G.moveEmitter(f.emitter, at, r)
                if not okM and not f.emitMoveErr then f.emitMoveErr = true; CHG.laserEmitLog("独眼弓激光：远端#%d 发射器跟着光柱挪失败", id) end
            end
        end
    end
end

-- §139.3 独眼弓的瞄准：09:16 实测真人的光柱朝向 = 镜头朝向（俯仰 / 左右都跟，P5 Y44 → P14 Y22 → P6 Y108…；角色左右也跟镜头）。
-- 所以放独眼弓（我的动作带 UnnamedBow）时状态包带 aim=<俯仰>:<左右>（镜头），对方替身的光柱照这个朝向转、
-- 替身控制器也转过去（R2 那一箭 / 眼睛按控制器朝向瞄）。没收到 aim=（旧版 / 没在放）就照旧对准你
BOWAIM = { KEEP = 0.5 }

function BOWAIM.norm(a) a = a % 360; if a > 180 then a = a - 360 end; return a end

-- 发
function BOWAIM.wire()
    if not (type(NET.hrPrev) == "string" and NET.hrPrev:find("UnnamedBow", 1, true)) then return "-" end
    local pc = getP1PC()
    if not valid(pc) then return "-" end
    local ok, r = pcall(function() return pc:GetControlRotation() end)
    if not (ok and r) then return "-" end
    return string.format("%.1f:%.1f", BOWAIM.norm(r.Pitch), BOWAIM.norm(r.Yaw))
end

-- 收
function BOWAIM.recv(v, tn)
    local p, y = tostring(v or ""):match("^(%-?[%d.]+):(%-?[%d.]+)$")
    if p then NET.raim, NET.raimAt = { Pitch = tonumber(p), Yaw = tonumber(y) }, tn end
end

-- 对方的瞄准（KEEP 秒内收到过的）
function BOWAIM.peer(tn)
    if NET.raim and tn - (NET.raimAt or -99) <= BOWAIM.KEEP then return NET.raim end
    return nil
end

-- 光柱按对方镜头朝向转（替身控制器也转过去）；对方锁定着你（lk=1，真人的光柱对着锁定目标）或没收到 aim= 就对准你
function BOWAIM.aimBeam(pup, comps)
    local r = not NET.rlk and BOWAIM.peer(now())
    if r then
        if valid(pup) then G.setControlRot(pup, r) end
        local n = G.rotateComps(comps, r)
        -- 10:0x 用户：光柱连续了但不跟着扫。看写进去的朝向读回来对不对（对 = 特效本身不认组件朝向）
        BOWAIM.diagN = (BOWAIM.diagN or 0) + 1
        if BOWAIM.diagN % 30 == 1 and BOWAIM.diagN < 600 then
            out("独眼弓瞄准：光柱写 (P%.0f Y%.0f) %d 个，读回 %s；替身朝向 %s", r.Pitch, r.Yaw, n,
                G.compRotStr(comps[1]), G.compRotStr(pup))
        end
        return n
    end
    return G.aimComps(comps, CHG.laserAimAt())
end

-- §139.3 独眼弓 R2（GA_DuYan_Bow_Normal_C）：按住是瞄准（Combat Aiming=true、走路速度 300，09:16 探针），松手才射。
-- 替身没有输入，一放就射。改成：对方按住期间替身只播瞄准动作，收到对方松手（rel=）再放这招，放之前控制器转到对方的镜头朝向
BOWN = { NAME = "GA_DuYan_Bow_Normal_C", AIM_MON = "AM_Hun_UnnamedBow_Charge", MAX = 6.0, wait = {}, logN = 0, ON = false,
         REL_FN = "OnRelease_613C82514C82F322FA98A9B9A7C5EC90", REL_TRY = false }
-- 10:0x 用户：R2 按得越久箭越多（1 → 3 根），替身每次只射 1 根。技能变量里没有档位（09:16 探针），多半是松手事件
-- OnRelease_<guid>(TimeHeld) 按按住时长定几根；替身走的是 OnAlreadyRelease。实验：替身放出来后马上调 OnRelease(对方按的秒数)
-- 09:55 实测：调用成功，但一根箭都没了（不调时 1 根、能打中）→ 先关掉（REL_TRY），箭数另查

function BOWN.log(fmt, ...)
    BOWN.logN = BOWN.logN + 1
    if BOWN.logN <= 40 then out(fmt, ...) end
end

-- AIR.fire 一开头问：这一发要不要先等松手（要等就记下、播瞄准动作，返回 true）
-- fire = AIR.fire（AIR 在后面才定义，这里拿不到）
function BOWN.defer(pup, e, tn, fire)
    if not BOWN.ON or e.name ~= BOWN.NAME or e.bownGo or not CHG.peerRel or CHG.rel[e.id] then return false end
    BOWN.wait[e.id] = { e = e, at = tn, fire = fire }
    local ok = playNamed(pup, BOWN.AIM_MON)
    BOWN.log("独眼弓 R2：远端#%d 对方按住瞄准 → 替身先播瞄准动作 %s，等松手再射", e.id, ok and "成功" or "失败")
    return true
end

-- §139.5 替身转到对方的镜头朝向（对方锁定着你就不转，锁定会对准你）
function BOWN.aimNow(pup, tn)
    local r = not NET.rlk and BOWAIM.peer(tn)
    if r and valid(pup) then G.setControlRot(pup, r); setYaw(pup, r.Yaw) end
    BOWN.log("独眼弓 R2：替身松手射，瞄 %s", r and string.format("P%.0f Y%.0f", r.Pitch, r.Yaw) or (NET.rlk and "对方锁定着你" or "没收到 aim="))
end

function BOWN.step(p1, pup, tn)
    for id, w in pairs(BOWN.wait) do
        local secs = CHG.rel[id]
        if secs or tn - w.at > BOWN.MAX or not valid(pup) then
            BOWN.wait[id] = nil
            if valid(pup) then
                if montageOf(pup) == BOWN.AIM_MON then cutMontage(pup) end
                local r = not NET.rlk and BOWAIM.peer(tn)
                if r then G.setControlRot(pup, r); setYaw(pup, r.Yaw) end
                w.e.bownGo = true
                local ok = w.fire(p1, pup, w.e, tn)
                local rel = "没调"
                if ok and secs and BOWN.REL_TRY then
                    local inst = LO.activeInstance(pup, BOWN.NAME)
                    if inst then
                        local okR, errR = LO.callArgs(inst, BOWN.REL_FN, secs)
                        rel = okR and string.format("调 OnRelease(%.2f) 成功", secs) or ("调 OnRelease 失败 " .. tostring(errR):sub(-80))
                    else rel = "技能已经没在放" end
                end
                BOWN.log("独眼弓 R2：远端#%d %s → 替身射 %s（瞄 %s；%s）", id,
                    secs and string.format("对方按了 %.2f 秒", secs) or "等太久", ok and "成功" or "失败",
                    r and string.format("P%.0f Y%.0f", r.Pitch, r.Yaw) or (NET.rlk and "对方锁定着你" or "没收到 aim="), rel)
            end
        end
    end
end

-- §243 对方松手到点：D 类"一直等松手"的招以前只停蓄力动作，松手后的那一刀没放。
-- 资产名字表里 Iron/Long BCharge 的 K2_ActivateAbility 用 ForceActivateExternalActionAbilityByTag 放另一个技能，
-- 替身没有输入组件 / OnRelease 任务，永远走不到；这里替它做：取消蓄力技能 → 补前置 GE → 激活释放招。
-- 只在一开始那招的蓄力动作上做（已经换成下一刀就不动，避免和对方真发来的释放招重复）。
function CHG.releaseTo(pup, id, f, tn, secs)
    local m = montageOf(pup)
    local onFirst = (not f.first) or m == f.first
    local rel = CHG.REL[f.name]
    if onFirst then
        local stopped = cutMontage(pup)
        CHG.cutN = CHG.cutN + 1
        if CHG.cutN <= 30 then
            out("蓄力松手：远端#%d %s 替身按 %.2f 秒松手（晚 %.2f 秒）→ 停掉蓄力动作 %s", id, f.name, secs,
                tn - f.at - secs, tostring(stopped))
        end
    end
    if not rel or not onFirst or f.relFired then return end
    f.relFired = true
    local gone = {}
    if G and G.cancelAbilities then
        local okC, r = pcall(G.cancelAbilities, pup, function(n) return n == f.name end)
        if okC and type(r) == "table" then gone = r end
    end
    local pre = rel.pre or (CHG.PRE and CHG.PRE[rel.name])
    if pre and CHG.upgrade then pcall(CHG.upgrade, pup, rel.name, pre) end
    local ok = false
    if RECM and RECM.activateOnPuppet then
        local okP, r = pcall(RECM.activateOnPuppet, pup, rel.name, (NET and NET.sub) or {}, "蓄力松手 远端#" .. id)
        ok = okP and r == true
    end
    CHG.relN2 = (CHG.relN2 or 0) + 1
    if CHG.relN2 <= 30 then
        out("  §243 蓄力松手：远端#%d %s → 取消蓄力技能 %s，放释放招 %s %s", id, f.name,
            #gone > 0 and table.concat(gone, ",") or "（已经没在放）", rel.name, ok and "成功" or "失败")
    end
    if not ok and PRETRY then PRETRY.push(pup, rel.name, (NET and NET.sub) or {}, "蓄力松手 远端#" .. id, 0.15, "释放招等标签") end
end

-- ↓ 这一段搬到 base_charge_hold.lua（拆分大文件，docs/SPLIT_FILES.md）
PART("base_charge_hold", {
    ctx = ctx, NET = NET, NET_DIR = NET_DIR, JUDGE_WIN = JUDGE_WIN,
    playNamed = playNamed, G = G, full = full, valid = valid,
    try = try, rawProp = rawProp, shortName = shortName, sameObj = sameObj,
    getP1PC = getP1PC, setYaw = setYaw, cutMontage = cutMontage, out = out,
    activeAbilities = activeAbilities, montageOf = montageOf,
})
return {
    SHOT = SHOT,
    HJHC = HJHC,
    CHG = CHG,
    INP = INP,
    BOWEYE = BOWEYE,
    BOWAIM = BOWAIM,
    BOWN = BOWN,
    BOWP = BOWP,
}
end
