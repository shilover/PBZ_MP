-- base_judge.lua —— 从 main.lua 原样搬出来的一段：饰品等级 / 对局难度 / 数值表接线 + M3 判定结果回传（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ROOT, NET_DIR, REC_DIR, ST, NET, MATCH, finishDeflect, out = P__.ROOT, P__.NET_DIR, P__.REC_DIR, P__.ST, P__.NET, P__.MATCH, P__.finishDeflect, P__.out
local G, full, valid, rawProp, shortName, sameObj, getP1, puppet = P__.G, P__.full, P__.valid, P__.rawProp, P__.shortName, P__.sameObj, P__.getP1, P__.puppet
local now, attrOf, hpOf, setAttr, montageOf, montageByName, playOn, activeAbilities = P__.now, P__.attrOf, P__.hpOf, P__.setAttr, P__.montageOf, P__.montageByName, P__.playOn, P__.activeAbilities
local montages, cutMontage, fileWrite, fileReadKV, weaponOfAbility = P__.montages, P__.cutMontage, P__.fileWrite, P__.fileReadKV, P__.weaponOfAbility
-- §144 方案 A+（11-08 02:1x–02:2x 新档实测）：不用强制配装，直接把自己装着的两把武器 / 两件影之武装的配置换成铸魂配置
-- （LO.setSlot，替身换装同一个调用；背包、存档都不动，切武器后保留），再照二周目扫描的标准答案挂 30 级升级效果
-- （pbz_stdgear.lua，tools/gen_stdgear.py 生成）。黑伤实测：铸魂配置后黑魔伤的招一个不缺、补 6 个效果后和标准答案一致。
-- 伤害倍率不在这里（还是替身乘 STD.levelScale）。都是运行时的，崩溃 / 重进游戏后游戏按背包重建，不留东西
do
    local okG, T = pcall(require, "pbz_stdgear")
    if not (okG and type(T) == "table") then okG, T = pcall(function() return dofile((((FORNET or {}).GAME_DIR or (ROOT .. "/Scripts")) .. "/pbz_stdgear.lua")) end) end
    if okG and type(T) == "table" and T.MAIN and T.SHACHI then
        STD.GEAR = T
        local n, s = 0, 0
        for _ in pairs(T.MAIN) do n = n + 1 end
        for _ in pairs(T.SHACHI) do s = s + 1 end
        out("标准数值装备表 pbz_stdgear.lua：主武器 %d、影之武装 %d、常驻效果 %d", n, s, #(T.COMMON or {}))
    else
        out("!! 标准数值：装备表 pbz_stdgear.lua 读不到（%s），只统一属性 / 天赋 / 伤害", tostring(T))
    end
end
function STD.geShort(path) return path:match("/([%w_]+)%.[^/]*$") or path end
-- 开局：装着的两把 / 两件换铸魂配置（一场只做一次；STD.gearOff 还原），再按手上那把挂 30 级效果（STD.gearSync）
function STD.gearOn(p1)
    if STD.gearMine or not STD.GEAR then return end
    STD.gearSlots, STD.gearMine, STD.gearKey, STD.gearFix = {}, {}, nil, 0
    local mains, shaqis = G.loadoutLists()
    if not mains then out("!! 标准数值（装备）：读不到当前配装，不换配置") end
    local function slots(ids, tbl, slot, label)
        for i, id in ipairs(ids or {}) do
            local g = tbl[id]
            if not g then
                out("标准数值（装备）：%s %s 不在装备表里，不补", label, id)
            elseif g.base then
                -- 存档里已经铸魂的：游戏给的本来就是铸魂配置，不换（不然结束时"换回原配置"会把炽刃换成长形黑伤）；读不到当没铸魂
                if G.weaponSnapped(id, slot == LO.slot()) then
                    out("标准数值（装备）：%s第 %d 格 %s 存档里已铸魂，不换配置", label, i, id)
                else
                    local ok, err = LO.setSlot(p1, slot, i - 1, g.cfg)
                    out("标准数值（装备）：%s第 %d 格 %s 换成铸魂配置 %s：%s", label, i, id, LO.short(g.cfg), ok and "成功" or ("失败 " .. tostring(err)))
                    if ok then
                        STD.gearSlots[#STD.gearSlots + 1] = { slot = slot, idx = i - 1, base = g.base, cfg = g.cfg, id = id, label = label }
                    end
                end
            end
        end
    end
    slots(mains, STD.GEAR.MAIN, LO.slot(), "主武器")
    slots(shaqis, STD.GEAR.SHACHI, LO.slotShachi(), "影之武装")
    STD.gearSync(p1)
end
-- 30 级效果跟着手上那把武器 / 那件影之武装走（11-08 02:48 二周目实测：满级存档里没拿在手上的炽刃 / 贪狼的升级效果也不在身上，
-- 游戏是切到哪把挂哪把的）：要的 = 常驻 + 手上主武器的 + 手上影武的；我们挂过、现在不要的摘掉，身上已有的（游戏自己按存档挂的）不挂。
-- 只动我们自己挂的；挂 / 摘效果不新建武器对象。手上那把没变就什么都不做（对局中 STD.tick 每 0.3 秒调）
function STD.gearSync(p1)
    if not (STD.gearMine and STD.GEAR) then return end
    local mid = STD.idOf(LO.heldConfig(p1))
    local sid = STD.idOf(LO.heldConfig(p1, LO.slotShachi()))
    local key = tostring(mid) .. "|" .. tostring(sid)
        .. (SHADOWPASSIVES and SHADOWPASSIVES.blocked(SHADOWPASSIVES.paths[1]) and "|shadow" or "")
    if key == STD.gearKey then return end
    local have = G.geSet(p1)
    if not have then return end                   -- 读不到身上的效果：下次再试
    STD.gearKey = key
    local want, order = {}, {}
    local function addGE(list)
        for _, e in ipairs(list or {}) do
            if not (SHADOWPASSIVES and SHADOWPASSIVES.blocked(e[1])) then
                if not want[e[1]] then order[#order + 1] = e[1] end
                if not want[e[1]] or want[e[1]] < e[2] then want[e[1]] = e[2] end
            end
        end
    end
    addGE(STD.GEAR.COMMON)
    addGE(mid and STD.GEAR.MAIN[mid] and STD.GEAR.MAIN[mid].ge)
    addGE(sid and STD.GEAR.SHACHI[sid] and STD.GEAR.SHACHI[sid].ge)
    STD.noteReal(have, mid, sid)
    local nDel, nAdd, skip = 0, 0, 0
    for path in pairs(STD.gearMine) do
        if not want[path] then
            local allowed = not (SHADOWPASSIVES and SHADOWPASSIVES.blocked(path)) or SHADOWPASSIVES.allowRemove(p1, path)
            if allowed and LO.removeGE(p1, path, "标准数值：摘掉 30 级效果 " .. STD.geShort(path)) then
                STD.gearMine[path] = nil
                nDel = nDel + 1
            else STD.gearKey = nil end
        end
    end
    for _, path in ipairs(order) do
        if not STD.gearMine[path] then
            local short = STD.geShort(path)
            if have[short] then
                skip = skip + 1
            elseif LO.applyGE(p1, path, "标准数值：挂 30 级效果 " .. short, want[path]) then
                STD.gearMine[path] = true
                nAdd = nAdd + 1
            else STD.gearKey = nil
            end
        end
    end
    if STD.gearKey or nAdd + nDel > 0 then
        out("标准数值（装备）：手上 %s / 影武 %s：挂 30 级效果 %d 个、摘 %d 个，本来就有 %d 个", tostring(mid), tostring(sid), nAdd, nDel, skip)
    end
end
-- 12-13 邪扇奇术标记只剩 2 格 / 紫冥剑放不出布局：我们挂的 30 级效果和游戏按存档给手上那把的是同一个 GE，
-- 摘的时候用 RemoveActiveGameplayEffectBySourceEffect（按类全摘，UE4SS 传句柄结构体崩过），连游戏自己那份一起摘掉 →
-- 对局结束还拿着这把时 GE_XieShan_AdditionalElement（第 3 格标记）/ GE_ZiMingJian_CanBuJu（布局）没了，切一次武器游戏才补回。
-- 切到这把的那一刻我们常比游戏先挂（mp_probe (3) 11:49:04、12-09 14:09:47），所以只看"挂没挂过"分不出来。
-- 这里记：手上这把（没被我们换成铸魂配置的）身上已经有、又不是我们挂的 = 存档本来就给（本次启动内不变，按武器 + 效果记）
STD.realHas = STD.realHas or {}
function STD.wantList(mid, sid)
    local out_ = {}
    local function add(id, list)
        for _, e in ipairs(list or {}) do out_[#out_ + 1] = { id = id, path = e[1] } end
    end
    add("*", STD.GEAR.COMMON)
    add(mid, mid and STD.GEAR.MAIN[mid] and STD.GEAR.MAIN[mid].ge)
    add(sid, sid and STD.GEAR.SHACHI[sid] and STD.GEAR.SHACHI[sid].ge)
    return out_
end
function STD.swappedId(id)
    for _, s in ipairs(STD.gearSlots or {}) do if s.id == id then return true end end
    return false
end
function STD.noteReal(have, mid, sid)
    if not (have and STD.GEAR) then return end
    for _, w in ipairs(STD.wantList(mid, sid)) do
        local owner = w.id == "*" and mid or w.id
        if owner and not STD.swappedId(owner) and have[STD.geShort(w.path)]
            and not (STD.gearMine and STD.gearMine[w.path]) then
            local k = tostring(owner) .. "|" .. w.path
            if not STD.realHas[k] then
                STD.realHas[k] = true
                out("标准数值（装备）：%s 存档本来就给 %s（对局结束不摘）", tostring(owner), STD.geShort(w.path))
            end
        end
    end
end
-- 对局结束时还拿在手上、存档本来就给的：不摘（摘了会连游戏那份一起摘掉）
function STD.keepAtEnd(p1, path)
    local mid = STD.idOf(LO.heldConfig(p1))
    local sid = STD.idOf(LO.heldConfig(p1, LO.slotShachi()))
    for _, w in ipairs(STD.wantList(mid, sid)) do
        if w.path == path then
            local owner = w.id == "*" and mid or w.id
            if owner and STD.realHas[tostring(owner) .. "|" .. path] then return true end
        end
    end
    return false
end
-- 对局中（STD.tick 每 2 秒）：手上那格的配置被游戏换回原配置了就再换一次（11-08 实测切武器不会换回，这里是保险）
function STD.gearCheck(p1)
    if not STD.gearSlots or STD.gearFix >= STD.GEAR_FIX_MAX then return end
    for _, s in ipairs(STD.gearSlots) do
        if LO.curIndex(p1, s.slot) == s.idx and LO.heldConfig(p1, s.slot) == s.base then
            STD.gearFix = STD.gearFix + 1
            local ok, err = LO.setSlot(p1, s.slot, s.idx, s.cfg)
            out("!! 标准数值（装备）：%s %s 被换回原配置，重新换成铸魂配置 %s（第 %d 次%s）", s.label, s.id, ok and "成功" or ("失败 " .. tostring(err)),
                STD.gearFix, STD.gearFix >= STD.GEAR_FIX_MAX and "，本场不再换" or "")
        end
    end
end
-- 结束：摘掉挂上的效果、换回原配置
function STD.gearOff(p1)
    if not STD.gearMine then return end
    local slots, mine = STD.gearSlots or {}, STD.gearMine
    STD.gearSlots, STD.gearMine, STD.gearKey = nil, nil, nil   -- 角色没了（切图）也不留状态：游戏按背包重建，不用还原；下面的调用自己 pcall
    local n, kept = 0, {}
    for path in pairs(mine) do
        local okK, keep = pcall(STD.keepAtEnd, p1, path)
        if okK and keep then
            kept[#kept + 1] = STD.geShort(path)
        else
            LO.removeGE(p1, path, "标准数值：摘掉 30 级效果 " .. STD.geShort(path)); n = n + 1
        end
    end
    if #kept > 0 then out("标准数值（装备）：手上这把存档本来就给的不摘（摘了游戏那份也没了）：%s", table.concat(kept, ",")) end
    local bad = 0
    for i = #slots, 1, -1 do
        local s = slots[i]
        local ok, err = LO.setSlot(p1, s.slot, s.idx, s.base)
        if not ok then bad = bad + 1; out("!! 标准数值（装备）：%s %s 换回原配置失败 %s", s.label, s.id, tostring(err)) end
    end
    out("标准数值（装备）：摘掉 30 级效果 %d 个，换回原配置 %d 格%s", n, #slots, bad > 0 and ("（失败 " .. bad .. " 格）") or "")
end
-- ============================================================ §170 / §170.1 饰品等级（房间设置 acc=）（→ base_acc.lua）
ACC = BASEPARTS.load("acc", { ST = ST, NET = NET, MATCH = MATCH, G = G,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end, attrOf = function(...) return attrOf(...) end })

-- ============================================================ §266 对局难度 + 整场对局否决存档 / §158 数值表下发 / §110 固定规则（→ base_dif.lua）
-- 全局表（最外层 local 已经很多，不再加）；DIF / CFG 在模块里也保持全局，只把主块局部变量经 ctx 传进去
DIFM = BASEPARTS.load("dif", { NET = NET, MATCH = MATCH, NET_DIR = NET_DIR, G = G,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end, fileReadKV = function(...) return fileReadKV(...) end })

-- §408 base_dif 已加载：盟主默认值（唯一真源 NET.RK_RULES → NET.RK_DEF）现在填进本文件前面占位的两处。
-- 房间设置默认（NET.SV_DEF，所有联机方式）和禁用饰品默认名单（NET.ACCBAN_DEF / NET.ACCBAN_RK）都从同一份派生。
NET.ACCBAN_DEF = NET.RK_DEF.accban or "BreakRegen,HealthResistance,MagicWeapon,SwitchEndure"
NET.ACCBAN_RK = NET.ACCBAN_DEF
NET.accBanCfg = NET.ACCBAN_DEF
NET.SV_DEF.dm = NET.RK_DEF.dm
NET.SV_DEF.bo, NET.SV_DEF.ab = NET.RK_DEF.bo, NET.RK_DEF.ab
for _, k in ipairs(NET.FLAG_KEYS) do if NET.RK_DEF[k] ~= nil then NET.SV_DEF.flag[k] = NET.RK_DEF[k] end end
for _, k in ipairs(NET.RES_KEYS) do if NET.RK_DEF[k] ~= nil then NET.SV_DEF.res[k] = NET.RK_DEF[k] end end
NET.defFill()

-- ============================================================ M3：判定结果回传
-- 防守方判定（交接文档 §2 方案 C）：对方每出一招，本机开一个 JUDGE_WIN 秒的窗口看结果：
--   血量下降 → hit（附伤害）；出现 *Deflect* 动画且没掉血 → deflect；都没有 → miss
-- 结果 res=<结果号>:<对方招式号>:<hit|deflect|miss>:<伤害> 随状态包重复发 RES_KEEP 秒，对方按结果号去重。
-- 攻击方收到 deflect → 自己吃一个被弹开的硬直；收到 hit/miss 只记录。替身血量以对方回报的 hp 为准
local JUDGE_WIN, RES_KEEP = 1.2, 1.5
local RES_NAME = { hit = "中招", deflect = "格挡", parry = "精防", block = "普通防御", miss = "落空" }

-- v0.23.4 改成"排除法"：以前只认 A / B / DA / DB / Draw_ / SWT… 开头的（v0.17.11 的白名单），pbz_abilities.lua 里很多武器的招
-- 根本不是这种名字——赤者残剑 Normal_A…、双蛇 RA…、紫冥剑 New_A…、乱影 P2_…、偃月刀 SpecialSkill、白影 SpeicalAssault、
-- 霜月 PB / PBB、双刃武器技 JueYing_C——替身用它们砍中你时不开判定窗口，伤害算不上。漏判 = 伤害丢了；
-- 多判只是多开一个判定窗口、到时记"落空"，所以宁可多判：除了明确不是攻击的，都算
local NOT_ATTACK_FAM = { AdvancedDash = 1, SpecialDash = 1, StanceDash = 1, SEx = 1, SEd = 1, AEx = 1, AEd = 1,
                         BEx = 1, BEd = 1, BDEx = 1, BDEd = 1 }   -- 冲刺类、处决 / 被处决（对局里处决都禁用了）
local NOT_ATTACK_PART = { "Passive", "Stance", "Buff", "Drink", "Jump", "Sprint", "Run", "Walk", "ChangeArmed",
                          "BreakEscape", "Execution", "UnArmed", "ToZui", "OutZui", "Summon", "Clone", "Reborn",
                          "Deflect", "Dodge", "Switch", "Tutorial", "_UI", "GEd", "GEx", "_Base" }
local function isAttackAbility(n)
    if ATK_EXTRA[n] then return true end             -- §249 报告 §2.4 的 5 招漏判（表在 LO.isEdgeAttack 上面）
    if LO.isEdgeAttack(n) then return true end      -- v0.17.4：影之武装（GA_<武装>_*，路径在 ShachiAbility/ 下）
    if CHG.VEHICLE.names[n] then return true end    -- §143 泥头车撞人
    -- §182.1 / §182.2 L1+B 特殊技（影杀 YingSha、瞬杀 ShunSha、裂斩 LieZhan，GA_GlobalActionAbilit*_<名>_C_C / _CB_C，_Base 是基类）：
    -- 名字不是 GA_Hun_ 开头，以前不算攻击 → 读秒拦不住、判定窗口不开、武器平衡不管（11-09 实测瞬杀一下 3857 满血）
    -- §183：这就是所有武器的 L1+圈（游戏文本 [Stance]+[Execution]）——单手 / 双手 / 双持分别共用瞬杀 / 裂斩 / 影杀，没有别的武器专属招
    if n:find("^GA_GlobalActionAbilit%a*_") and not n:find("_Base", 1, true) then return true end
    local fam, rest = n:match("^GA_Hun_(%w+)_(.+)_C$")
    if not fam then return false end
    if NOT_ATTACK_FAM[fam] then return false end
    -- 名字里带这些的一定是攻击，哪怕也带下面的排除词：完美闪避反击 PerfectDodge、切刀斩 SWT（含 SwitchForm*_SWT）、反击 Counter
    if rest:find("PerfectDodge", 1, true) or rest:find("SWT", 1, true) or rest:find("Counter", 1, true) then return true end
    -- §185 L1+三角 特殊技里名字带排除词（Switch / Buff）但真出刀的：混沌切形态斩 SwitchForm*、白影刀背敲击 BuffAtk、乱莺鸣剑 / 残钢血刃 *Buff
    -- （以前不算攻击：读秒拦不住、判定窗口不开、武器平衡不管）。凝气于刃 Tang_Buff / Double_Buff 不打人，照旧不算
    if rest:find("^SwitchForm") or rest == "BuffAtk" or ((fam == "LuanYing" or fam == "Iron") and rest:find("Buff$")) then return true end
    local whole = fam .. "_" .. rest      -- 族名也查：喝药是 GA_Hun_Drink_Continuous_C
    for _, k in ipairs(NOT_ATTACK_PART) do
        if whole:find(k, 1, true) then return false end
    end
    return true
end

-- 被格挡时攻击方的硬直。
-- v0.9.0 实测：按 Deflected/Parried/Rebound/Bounce/Recoil/Blocked 搜内存里的 989 个动画，0 个命中；
-- 兜底用的重受击（Hit_Heavy）用户反馈"硬直太大"。改用轻受击，并把名字带 Failed/Stagger/Repel/Clash 的列进日志，
-- 下一轮从里面找真正的"被弹开"（已知有 AM_Hun_Attack_Failed、*_HD_AttackerFailed 这类）
local RECOIL_ANIMS = { "Hun_TangBlade_Hit_Light_F_R_Montage", "Hun_TangBlade_Hit_VeryLight_F_R_Montage",
                       "Hun_LongBlade_Hit_Middle_F_R_Montage" }
-- 防守方格挡成功的动作（v0.6 起玩家格挡时日志里出现的就是这两个）
local DEFLECT_ANIMS = { "Hun_DangKouXiongRen_Deflect_C_Montage", "Hun_DangKouXiongRen_Deflect_D_Montage" }
local RECOIL_HINTS = { "Failed", "Stagger", "Repel", "Clash", "Deflected", "Parried", "Rebound", "Recoil" }

local function firstExisting(list)
    for _, n in ipairs(list) do if montageByName(n) then return n end end
    return nil
end

local function recoilName()
    if NET.stagger ~= nil then return NET.stagger or nil end
    montageByName("")
    local cands = {}
    for n in pairs(montages() or {}) do
        if n:find("Hun") then
            for _, k in ipairs(RECOIL_HINTS) do
                if n:find(k) then cands[#cands + 1] = n; break end
            end
        end
    end
    table.sort(cands)
    out("可能的'被弹开'动作 %d 个（供下一轮挑选）: %s", #cands, table.concat(cands, ", ", 1, math.min(#cands, 60)))
    NET.stagger = firstExisting(RECOIL_ANIMS) or false
    out("被格挡时播: %s", tostring(NET.stagger))
    return NET.stagger or nil
end

local function playNamed(actor, name, preferExact)
    local asset = name and montageByName(name, nil, preferExact)
    local ok = (asset and valid(actor) and playOn(actor, asset)) and true or false
    -- 模组自己给替身播的动作，记下来，免得被下面的"掐掉本机反应"误杀
    if ok and sameObj(actor, ST.secondPawn) then ST.pupOwnName, ST.pupOwnFrames = name, 120 end
    return ok
end

-- v0.23.1 替身正在重放对方的攻击招式时返回招式名，否则 nil
local function puppetAttacking(pup)
    if not valid(pup) then return nil end
    for n in pairs(activeAbilities(pup) or {}) do
        if isAttackAbility(n) then return n end
    end
    return nil
end

-- ---- 联网时替身的反应只听对方判定（v0.9.9）
-- 用户反馈"几乎看不到它的精防和防御动作"。日志（20:34:18–21）：我的刀在本机先砍中替身 → 游戏立刻让它播
-- Hun_LongBlade_Hit_* / BreakEscape，对方判定约 0.6 秒后才到，格挡动作一闪就被下一刀的受击盖掉。
-- 不改阵营（改成友方会让锁定失效），而是：本机游戏给替身播的受击 / 破防动作同一帧掐掉，架势保持满值；
-- 对方判定到了再由模组播格挡或受击
local SUPPRESS_PATTERNS = { "_Hit_", "Break", "MoTian_Dodge" }

local function suppressLocalReact()
    if not NET.driving then return end
    local pup = ST.secondPawn
    if not valid(pup) then return end
    if (ST.pupOwnFrames or 0) > 0 then ST.pupOwnFrames = ST.pupOwnFrames - 1 end
    if not PEER.on then
        TOUCH.watchHp(pup, now())                       -- §107（§223 观战替身不回报）
        local tk = os.clock()
        TOUCH.keepShachi(pup)                           -- §357 木桩不在本机破防
        NET.pt("·压·补杀气", tk)
    end
    local tm = os.clock()
    -- 12-02 卡顿：动画实例按替身记下（失效了再取，换皮肤会换），动作名只在当前蒙太奇换了对象时才读（每帧省两次引擎调用 + 一次 GetFullName）
    local an = ST.pupAnim
    if not (an and rawequal(ST.pupAnimFor, pup) and valid(an)) then
        local m = rawProp(pup, "Mesh")
        if not valid(m) then return end
        local okA
        okA, an = pcall(function() return m:GetAnimInstance() end)
        if not (okA and valid(an)) then ST.pupAnim = nil; return end
        ST.pupAnim, ST.pupAnimFor, ST.pupMtAddr = an, pup, nil
    end
    local okM, mt = pcall(function() return an:GetCurrentActiveMontage() end)
    if not (okM and valid(mt)) then ST.pupMtAddr = nil; NET.pt("·压·读动作", tm); return end
    local okD, addr = pcall(function() return mt:GetAddress() end)
    local name
    if okD and addr and addr == ST.pupMtAddr then name = ST.pupMtName
    else
        name = shortName(full(mt)) or ""
        ST.pupMtAddr, ST.pupMtName = okD and addr or nil, name
    end
    NET.pt("·压·读动作", tm)
    if name == ST.pupOwnName and (ST.pupOwnFrames or 0) > 0 then
        if not PEER.on then TOUCH.hitFresh(an, mt, name, now()) end      -- §366 记下它在播，认领期过了接着播也不算新碰到
        return
    end
    -- 禁用对替身的暗杀（用户确认 SEx/SEd 是暗杀）：真人对手不存在"没察觉"。替身没有 AI，游戏把它当未警觉目标，
    -- 两次被暗杀时血量 80% / 满血、架势满、处决血量线 0（21:01:23、18:41:54），血量约 1 秒后被直接写 0。
    -- 替身一开始播 *_SEd_*（被暗杀），同一帧把它和玩家的 *_SEx_*（暗杀）一起停掉
    if name:find("_SEd_", 1, true) then
        pcall(function() an:Montage_Stop(0.0, mt) end)
        local stoppedMe = "（玩家没有在播暗杀动作）"
        local p1 = getP1()
        local pm = valid(p1) and rawProp(p1, "Mesh") or nil
        local okP, pan = pcall(function() return pm:GetAnimInstance() end)
        if okP and valid(pan) then
            local okPM, pmt = pcall(function() return pan:GetCurrentActiveMontage() end)
            local pname = (okPM and valid(pmt)) and (shortName(full(pmt)) or "") or ""
            if pname:find("_SEx_", 1, true) then
                pcall(function() pan:Montage_Stop(0.2, pmt) end)
                stoppedMe = "玩家暗杀 " .. pname .. " 已中断"
            end
        end
        NET.assassBlocked = (NET.assassBlocked or 0) + 1
        NET.reequipIn = 120     -- 约 4 秒后（被暗杀技能结束）重新装武器：GA_Hun_SEd_M_02 里的 GAA_DropWeapon_C 会让替身掉武器
        out("◆ 拦下对替身的暗杀 #%d：替身 %s 已中断，%s（替身血量 %s）", NET.assassBlocked, name, stoppedMe,
            tostring((hpOf(pup))))
        return
    end
    for _, k in ipairs(SUPPRESS_PATTERNS) do
        if name:find(k, 1, true) then
            if k ~= "_Hit_" and not PEER.on then TOUCH.markBreak(name, now()) end       -- §356 破防 / 挣脱也是碰到了
            -- §353 本地 AI 交手中杀气按替身自己的：杀气打空是这边游戏判的破防，照播（真人那边是对方游戏判、发 brk=）
            if k ~= "_Hit_" and AISYNC and AISYNC.ownShachi() then AISYNC.noteBreak(name); return end
            -- §104 受击 = 我的刀在本机碰到替身：按对手历史先播格挡 / 留着受击（破防类照旧一律掐掉，只听对方的 brk=）
            -- §366 同一个受击动作接着播的那些帧不是新碰到：以前每帧都 TOUCH.mark，留着的受击（PRED 只认 40 帧）播到一半我放了下一招，
            -- 下一招马上被记成碰到 → 本地 AI 判中招、0.5 秒等不到 td= 按 400 扣，后来真打中的数比 400 小又被吃掉
            -- （天煞双钺 L1+重击连放：第二下斧子还没飞到就 -400，用户 11-17）
            if k == "_Hit_" and not PEER.on then
                if not TOUCH.hitFresh(an, mt, name, now()) then return end
                TOUCH.mark(now(), nil, true)      -- §107 碰到了（AI 对战据此回报）；§388 新受击动作 = 最近一招
            end
            -- §299 多人：本机游戏给某个替身播了受击 = 我的招碰到了它（只认我自己最近 3 秒出过攻击招的时候；
            -- 替身血量是按对方的包写的，掉血不能当"我打的"，所以不看血量）
            if k == "_Hit_" and PEER.on and NET.myAtkAt and now() - NET.myAtkAt <= 3.0
               and BASEHOOK and BASEHOOK.emit then BASEHOOK.emit("base.puppetContact", pup, now()) end
            if k == "_Hit_" and not PEER.on and PRED.onContact(pup, an, mt, name, now()) then return end      -- §223 观战不预测，挨打只听包里的
            -- §527 新版房间：是我的刀碰到的（我刚出过攻击招）照样预测，对账用对方的 dfr= / hr=（PRED.peerTruth）
            if k == "_Hit_" and PEER.on and PRED.peerContactOk(now()) and PRED.onContact(pup, an, mt, name, now()) then return end
            pcall(function() an:Montage_Stop(0.0, mt) end)
            NET.suppressed = (NET.suppressed or 0) + 1
            if NET.suppressed <= 5 or NET.suppressed % 20 == 0 then
                out("掐掉替身的本机反应 #%d：%s", NET.suppressed, name)
            end
            return
        end
    end
end


-- 被格挡时的反应（攻击方本人 + 防守方屏幕上的替身都用同一个）。
-- v0.9.2 用户反馈："收招感觉不是很对，有小硬直么？" → 做成可选：F5 在自己身上逐个预览候选，最后预览的那个生效，存盘
local RETRACT = "收招"
local STAGGER_FILE = REC_DIR .. "/stagger_choice.txt"
local STAGGER_PREFERRED = {
    "Hun_TangBlade_Hit_VeryLight_F_R_Montage", "Hun_TangBlade_Hit_VeryLight_F_L_Montage",
    "Hun_LongBlade_Hit_VeryLight_F_R_Montage", "Hun_LongBlade_Hit_VeryLight_F_L_Montage",
    "Hun_TangBlade_Hit_Light_F_R_Montage", "Hun_TangBlade_Hit_Light_F_L_Montage",
    "Hun_LongBlade_Hit_Light_F_R_Montage", "Hun_LongBlade_Hit_Light_F_L_Montage",
    "AM_Hun_Long_HD_AttackerFailed", "AM_Hun_Tang_HD_AttackerFailed", "AM_Hun_Double_HD_AttackerFailed",
    "AM_Hun_Long_C_Failed", "AM_Hun_Tang_C_Failed", "AM_Hun_Attack_Failed",
}

local function staggerChoices()
    if NET.stChoices then return NET.stChoices end
    montageByName("")
    local list, seen = { RETRACT }, { [RETRACT] = true }
    for _, n in ipairs(STAGGER_PREFERRED) do
        if montageByName(n) and not seen[n] then list[#list + 1] = n; seen[n] = true end
    end
    -- 内存里其他 Hun 的极轻 / 轻受击也补进来
    local extra = {}
    for n in pairs(montages() or {}) do
        if n:find("^Hun_") and (n:find("Hit_VeryLight") or n:find("Hit_Light")) and n:find("_F_") and not seen[n] then
            extra[#extra + 1] = n
        end
    end
    table.sort(extra)
    for _, n in ipairs(extra) do list[#list + 1] = n end
    NET.stChoices = list
    return list
end

local function staggerChoice()
    if NET.stChoice then return NET.stChoice end
    local f = io.open(STAGGER_FILE, "r")
    local v = f and f:read("*l") or nil
    if f then f:close() end
    NET.stChoice = (v and v ~= "") and v or RETRACT
    return NET.stChoice
end

-- 被弹开硬直按武器自动选（用户 2026-11-03 20:25 定）：AM_Hun_<动画大类>_C_Failed，认不出的用通用 AM_Hun_Attack_Failed。
-- 动画大类证据：拿斩马刀放 GA_Hun_ZhanMa_C_C 时游戏自己播的是 AM_Hun_Double_C_Failed（5 次）；
-- 炽刃（存档 ID Long）的技能族就叫 GA_Hun_Long_*；黑伤（Tang）按命名推断
-- 静态表（用户 20:35 指正）：Long = 长兵器（斩马刀、长形黑伤/炽刃），Tang = 唐刀类（黑伤），Double = 各种双刀。
-- 斩马刀放 C 招失败时游戏播的是 AM_Hun_Double_C_Failed（5 次），那是个例外，不代表斩马刀属于 Double；
-- 它的冲刺 / 架势（AM_Hun_Long_Dash_F ×10、AM_Hun_Long_Stance* ×15）和受击（Hun_LongBlade_Hit_*）都是 Long。
-- （v0.9.5 的运行时学习已去掉，见 watchActor 里的说明）；表里没有的武器用通用 AM_Hun_Attack_Failed
-- 2026-11-03 20:45 从游戏数据读出：每把武器的配置资产 Weapon_Hun_<X>.uasset 里有 Weapon.Type.Global.<Single|Two|Dual>Handed
-- 标签（单手 = 唐刀 Tang，双手 = 长兵 Long，双持 = 双刀 Double）。存档 ID → 配置资产按名字对应，见 HANDOVER §19.12
local WEAPON_ANIM_CLASS = {
    -- SingleHanded → Tang
    Tang = "Tang", WoodenSwordHun = "Tang", ZiMingJian = "Tang", SlitheringSword = "Tang", IronBlade = "Tang",
    CiGuHunDun = "Tang", ChiZheCanJian = "Tang", RenOuQingTongJian = "Tang", LuanYing = "Tang",
    -- TwoHanded → Long
    Long = "Long", ZhanMaBlade = "Long", GuiTouBlade = "Long", HorizontalBlade = "Long", Jigsaw = "Long",
    PoJun = "Long", RenOuYanYueDao = "Long", BaiYing = "Long",
    -- DualHanded → Double
    Double = "Double", DualHook = "Double", YuuBlade = "Double", SnakeDual = "Double", JadeDualChakram = "Double",
    TianShaShuangYue = "Double", FangHuaXieShan = "Double", BaiShanShuangJian = "Double",
}
local GENERIC_FAILED = "AM_Hun_Attack_Failed"

local function staggerNameFor(weaponId)
    local cls = weaponId and WEAPON_ANIM_CLASS[weaponId]
    local name = cls and ("AM_Hun_" .. cls .. "_C_Failed") or nil
    if name and montageByName(name) then return name end
    return GENERIC_FAILED
end

-- 对方判定"中招"时由模组给替身播受击（按替身武器的大类选，左右交替）
local function hitNameFor(weaponId, side)
    local cls = weaponId and WEAPON_ANIM_CLASS[weaponId] or "Tang"
    for _, prefix in ipairs({ cls == "Long" and "LongBlade" or "TangBlade", "TangBlade", "LongBlade" }) do
        local n = "Hun_" .. prefix .. "_Hit_Middle_F_" .. side .. "_Montage"
        if montageByName(n) then return n end
    end
    return nil
end

-- §456 本地 AI / 木桩的格挡动作按替身武器大类挑（用户 11-26"AI 木桩的格挡过程没有动作"）。
-- 以前一律播荡寇凶刃的两个精防动作（DEFLECT_ANIMS），这两个动作只有存档里用过荡寇才在内存里，
-- 没加载时 montageByName 拿不到 → "替身格挡 …（失败）"，木桩挡住了却什么都不播。
-- 现在：精防 = <大类>_PD_L1 / PD_R1，普防 = 唐刀 DefenceNormal_A–D / 长兵、双持 DF_L / DF_R（资产在
-- /PBZCombatAsset/ActorData/Players/Hun/Montage/<TangBlade|LongBlade|DoubleBlade>/Deflect/，gasgraph 列出来的）；
-- 内存里没有就按路径加载一次（LO.loadObject，记下来不重复加载）；都不行再退回原来那两个。真人对战不走这里（照旧）
DEFANIM = { n = 0, cache = {}, logs = 0, ROOT = "/PBZCombatAsset/ActorData/Players/Hun/Montage/",
    SETS = {
        Tang = { parry = { "TangBlade/Deflect/New/AM_Hun_Tang_PD_L1", "TangBlade/Deflect/New/AM_Hun_Tang_PD_R1" },
                 block = { "TangBlade/Deflect/New1/Hun_Tang_DefenceNormal_A_Montage", "TangBlade/Deflect/New1/Hun_Tang_DefenceNormal_B_Montage",
                           "TangBlade/Deflect/New1/Hun_Tang_DefenceNormal_C_Montage", "TangBlade/Deflect/New1/Hun_Tang_DefenceNormal_D_Montage" } },
        Long = { parry = { "LongBlade/Deflect/New/AM_Hun_Long_PD_L1", "LongBlade/Deflect/New/AM_Hun_Long_PD_R1" },
                 block = { "LongBlade/Deflect/New/AM_Hun_Long_DF_L", "LongBlade/Deflect/New/AM_Hun_Long_DF_R" } },
        Double = { parry = { "DoubleBlade/Deflect/New/AM_Hun_Double_PD_L1", "DoubleBlade/Deflect/New/AM_Hun_Double_PD_R1" },
                   block = { "DoubleBlade/Deflect/New/AM_Hun_Double_DF_L", "DoubleBlade/Deflect/New/AM_Hun_Double_DF_R" } } } }
function DEFANIM.list(weaponId, kind)
    local set = DEFANIM.SETS[weaponId and WEAPON_ANIM_CLASS[weaponId] or "Tang"] or DEFANIM.SETS.Tang
    return set[kind == "parry" and "parry" or "block"]
end
function DEFANIM.asset(rel)
    local short = rel:match("([^/]+)$")
    local a = montageByName(short)
    if a then return a, short end
    if DEFANIM.cache[rel] == nil then
        DEFANIM.cache[rel] = (LO and LO.loadObject and LO.loadObject(DEFANIM.ROOT .. rel .. "." .. short)) or false
        if DEFANIM.logs < 12 then DEFANIM.logs = DEFANIM.logs + 1; out("§456 格挡动作 %s：内存里没有，按路径加载%s", short, DEFANIM.cache[rel] and "成功" or "失败") end
    end
    return DEFANIM.cache[rel] or nil, short
end
-- §456.1 替身武器 ID：ST.pupWeapon 只在"Add Weapon And SwitchTo"那条路写；对方报了 wc=（SetSlotWeapon 只换替身武器组件，
-- 本地 AI / 木桩都走这条）时它是 nil → 以前一律退成唐刀（11-26 双开：木桩拿双刃 Double 却播 Hun_Tang_DefenceNormal_*）。
-- 退一步用对方包里的武器 ID（NET.rwId）
function DEFANIM.weapon()
    return ST.pupWeapon or NET.rwId
end
-- 给替身播一下格挡动作；返回 是否播了, 动作名
function DEFANIM.play(pup, kind, wid)
    local list = DEFANIM.list(wid or DEFANIM.weapon(), kind)
    DEFANIM.n = DEFANIM.n + 1
    local a, short = DEFANIM.asset(list[(DEFANIM.n - 1) % #list + 1])
    if a and valid(pup) and playOn(pup, a) then
        if sameObj(pup, ST.secondPawn) then ST.pupOwnName, ST.pupOwnFrames = short, 120 end     -- 同 playNamed：别被"掐掉本机反应"误杀
        return true, short
    end
    NET.defIdx = (NET.defIdx or 0) % #DEFLECT_ANIMS + 1
    return playNamed(pup, DEFLECT_ANIMS[NET.defIdx]), DEFLECT_ANIMS[NET.defIdx]
end

-- 让 actor（拿着 weaponId）做"被弹开"的硬直；返回一句描述
local function staggerOn(actor, weaponId)
    local name = staggerNameFor(weaponId)
    return "硬直 " .. name .. "（武器 " .. tostring(weaponId) .. "）" .. (playNamed(actor, name) and "已播" or "失败")
end

-- 连续精防计数。两边按同一串判定结果各自数，所以攻击方本人和防守方屏幕上的替身在同一刀上触发。
-- 被砍中 / 普通防御 / 落空 / 距上次精防超过 STREAK_RESET 秒 → 清零；数到 3 → 触发并清零
-- §228 数到几次跟着数值表（STG.need()，co= 的 StaggerHits，默认 3）；房间设置"精防硬直"关着时数到了也不触发（清零、返回 false）
-- §230.2 用户 11-11 实测（100% 精防的 AI）："我在硬直中却被激活新的硬直""结果导致我最多7-8秒不能动"：
--   多段招每一段都回报一次精防（日志 01:32:35–37 同两招 #878 / #879 来回回报十几次），在硬直里接着数满 3 次又触发、锁重新计时，连了 7 次。
--   ① 同一招（攻击编号 atkId）在这一串里只数一次；② 触发后硬直这段时间（STG.sec() 秒）收到的判定结果都不数（是硬直前出的招的后续段），
--   结束后从 0 重新数。两边各自按同一串结果数，所以攻击方本人和防守方屏幕上的替身仍然在同一刀上触发
local STREAK_RESET = 6.0

-- §432 铁拳套【拳挡四方】GA_TieKuangQuanTao_GuardPoint（用户 11-24"经常会被破招，这是格挡技能，理论上不应当被破招"）：
-- 11-24 IGNIZ 日志 14:06:55–14:07:27：拳挡四方挡住（GpBlock / GpBlock2 → 精防 / 普防，游戏张力会话也记 PerfectDeflect / NormalBlock），
-- 但攻击方要连续 3 次精防才吃硬直（bumpStreak），攻击方本机屏幕写"你继续攻击，替身在出招 GA_TieKuangQuanTao_GuardPoint_C"，
-- 下一刀 0.4–1.2 秒后落在拳套的反击动作（Hun_QuanTao_Deflect_A / D）或还在 GpBlock 上 → 挨打方本机照原生掉血、反击被打断（"破招"）。
-- 原版里拳挡四方挡住后接反击拳（BulletData_TieKuangQuanTao_Counter_01），对手不会接着打。
-- 改：挡住时挨打方正在拳挡四方 → 不数连续精防，攻击方直接吃一次精防硬直（时长同房间设置，STG.secFor），两边按同一条规则：
--   挨打方：格挡动作是拳挡四方的 GpBlock / 反击动作；攻击方：替身（= 挨打方）在播这些动作或拳挡四方技能还挂着
GPD = { GA = "GA_TieKuangQuanTao_GuardPoint_C", logN = 0, LOGS = 30,
        MONS = { RTGHun_Quan_GpAttack_GpBlock = true, RTGHun_Quan_GpAttack_GpBlock2 = true,
                 Hun_QuanTao_Deflect_A_Montage = true, Hun_QuanTao_Deflect_D_Montage = true,
                 Hun_QuanTao_Perfect_Deflect_Attack_03_Montage = true } }
function GPD.isMon(m) return type(m) == "string" and GPD.MONS[m] == true end
-- actor 现在是不是在拳挡四方里（动作或技能）
function GPD.on(actor, m)
    if GPD.isMon(m) then return true end
    if not valid(actor) then return false end
    if GPD.isMon(montageOf(actor)) then return true end
    local ok, acts = pcall(activeAbilities, actor)
    return ok and type(acts) == "table" and acts[GPD.GA] ~= nil
end
function GPD.log(fmt, ...)
    GPD.logN = GPD.logN + 1
    if GPD.logN <= GPD.LOGS then out(fmt, ...) end
end

local function bumpStreak(side, kind, tn, atkId, atkName, gp)   -- §422 atkName = 这一招的技能名（远程招触发时锁得久）；§432 gp = 挨打方在拳挡四方里
    NET.streak = NET.streak or {}
    local s = NET.streak[side] or { n = 0, at = -100, ids = {}, lockUntil = nil }
    NET.streak[side] = s
    s.ids = s.ids or {}
    if s.lockUntil then
        if tn < s.lockUntil then return false, 0 end      -- §230.2 硬直中：不数
        s.lockUntil = nil
    end
    if gp and (kind == "parry" or kind == "block") then   -- §432 拳挡四方挡住：攻击方直接吃硬直，不数连续
        s.n, s.ids, s.at = 0, {}, tn
        if STG.on() then local sec = STG.secFor(atkName); s.lockUntil = tn + sec; return true, 1, sec end
        return false, 0
    end
    if kind == "parry" and atkId ~= nil and s.ids[atkId] and tn - s.at <= STREAK_RESET then return false, s.n end   -- §230.2 同一招的后续段
    if kind ~= "parry" or tn - s.at > STREAK_RESET then s.n, s.ids = 0, {} end
    if kind ~= "parry" then return false, 0 end
    s.n, s.at = s.n + 1, tn
    if atkId ~= nil then s.ids[atkId] = true end
    local need = STG.need()
    if s.n >= need then
        local n = s.n
        s.n, s.ids = 0, {}
        if STG.on() then local sec = STG.secFor(atkName); s.lockUntil = tn + sec; return true, need, sec end
        return false, n
    end
    return false, s.n
end

-- F5：在自己身上预览下一个候选，并把它设为当前选择
local function previewNextStagger()
    local p1 = getP1()
    if not valid(p1) then out("!! 没有玩家1"); return end
    local list = staggerChoices()
    local cur = staggerChoice()
    local idx = 1
    for i, n in ipairs(list) do if n == cur then idx = i end end
    idx = idx % #list + 1
    local pick = list[idx]
    NET.stChoice = pick
    fileWrite(STAGGER_FILE, pick .. "\n")
    if pick == RETRACT then
        out("被格挡反应 [%d/%d] = 收招（中断当前动作，无受击动作）", idx, #list)
    else
        local asset = montageByName(pick)
        local dur = asset and playOn(p1, asset)
        out("被格挡反应 [%d/%d] = %s（时长 %s 秒）—— 仅预览；实战已改为按武器自动选 AM_Hun_<类>_C_Failed",
            idx, #list, pick, dur and string.format("%.2f", dur) or "?")
    end
end

local function addResult(kind, attackId, value, tn)
    if PEER.on then return end          -- §223 观战替身不判定、不回报
    NET.resId = NET.resId + 1
    NET.results[#NET.results + 1] = { id = NET.resId, atk = attackId, kind = kind, v = value or 0, at = tn }
    NET.judged[kind] = (NET.judged[kind] or 0) + 1
    out("判定 远端#%d → %s%s%s", attackId, RES_NAME[kind] or kind,
        (value or 0) > 0 and string.format(" -%.0f", value) or "", (value or 0) > 0 and NET.pupAtkNote() or "")
    -- §347 中招 / 落空也把"我精防对方"这一串清零：攻击方收到结果时（applyRemoteResult 的 bumpStreak("atk")）每种结果都会数，
    -- 防守方以前只在精防 / 普防时数，中间夹一下中招两边就数岔了（防守方屏幕上替身吃硬直、对方本人没吃）
    if kind == "hit" or kind == "miss" then bumpStreak("def", kind, tn, attackId) end
    if kind == "parry" and PDSH and AISYNC and AISYNC.ownShachi and AISYNC.ownShachi() then PDSH.drain(puppet(), "def", attackId, false) end   -- §423 我精防本地 AI：扣替身的（AI 杀气按替身）
    return NET.results[#NET.results]
end

local function openJudge(p1, attackId, tn, name)
    if PEER.on then                     -- §223 观战替身不判定（p1 是另一个替身）；§533 新版房间替身打的是我 → 排队，netJudge 在真 NET 上开
        if MJ and sameObj(p1, getP1()) then MJ.open(attackId, tn, name) end
        return
    end
    if #NET.judges == 0 then NET.judgeHp = hpOf(p1) end
    NET.judges[#NET.judges + 1] = { id = attackId, at = tn, def = false, name = name }
end

-- 精防 / 普通防御的区分（用户 2026-11-03 20:30 定）：
--   格挡后 DEF_OBSERVE 秒内杀气**没有被消耗** → 精防；被消耗了（单次采样下降 ≥ BLOCK_DROP）→ 普通防御。
--   杀气平时只会自然回复（每 0.1 秒约 +10），所以出现下降就是防御消耗。
--   不用"精防回杀气"（实测 +60~+70 的跳涨）判断：那是天赋 GA_Talent_PerfectDeflectRecoveryShachi，不一定会点
local BLOCK_DROP, DEF_OBSERVE = 15, 0.4

finishDeflect = function(p1, tn)
    local pd = NET.pendDef
    NET.pendDef = nil
    if not pd then return end
    -- §425 游戏放的是普通防御动作（DefenceNormal）→ 直接定普通防御：这组动作只在游戏判普防时放，比看杀气准
    --   （杀气在 0.4 秒里没掉的普防以前会被判成精防）；其余格挡动作照旧看杀气
    local gk = BLK.gameKind(pd, tn)     -- §425.7 先按游戏自己记的结果；读不到再按动作 / 杀气
    if gk == "none" then                -- §425.9 游戏没判成格挡：窗口还回去
        NET.judges[#NET.judges + 1] = pd.j
        return
    end
    -- 读不到游戏结果时的兜底（§425.10）：11-23 唐刀实测游戏判精防的 16 次也全是 DefenceNormal 动作，"普通防御动作 = 普防"不成立；
    --   精防那下常有 +60 的跳涨（精防回杀气），先认它；再按普通防御动作 / 杀气降没降
    local kind = gk or ((pd.jump >= BLK.PARRY_JUMP and "parry") or ((pd.normal or pd.drop <= -BLOCK_DROP) and "block" or "parry"))
    -- §533 兜底里武器精防动作（AM_Hun_<武器>_PD_*）= 精防；新版房间（张力会话多半读不到）照 §530.2 保守：只有它或杀气跳涨才算精防，其余普防
    if not gk and BLK.isPD and BLK.isPD(pd.m) then kind = "parry"
    elseif not gk and pd.j.pid then kind = pd.jump >= BLK.PARRY_JUMP and "parry" or "block" end
    local gp = GPD.isMon(pd.m) or GPD.on(p1)      -- §432 我在拳挡四方里挡住的
    if pd.j.pid and MJ then                       -- §533 新版房间：经 mres= 回报，出手者自己数连续精防 / 吃硬直（他的动作随状态包过来，这里不给替身播）
        pd.j.gp = gp
        MJ.result(kind, pd.j, 0, tn, string.format("（%s动作 %s，杀气最大单步 %+.0f / 下降 %+.0f）", gk and "游戏记的结果；" or "", tostring(pd.m), pd.jump, pd.drop))
        return
    end
    addResult(kind, pd.j.id, 0, tn)
    local fire, n, sec = bumpStreak("def", kind, tn, pd.j.id, pd.j.name, gp)     -- §230.2 带攻击编号；§422 带招名
    if gp then GPD.log("§432 拳挡四方挡住 远端#%d %s（%s，动作 %s）→ %s", pd.j.id, tostring(pd.j.name), RES_NAME[kind] or kind,
        tostring(pd.m), fire and "对方直接吃精防硬直（不数连续）" or "精防硬直没开 / 对方还在硬直里") end
    out("  分类依据：%s动作 %s%s，杀气最大单步 %+.0f / 最大单步下降 %+.0f → %s%s", gk and "游戏记的结果（§425.7）；" or "", pd.m, (not gk and pd.normal and pd.jump < BLK.PARRY_JUMP) and "（普通防御动作）" or "",
        pd.jump, pd.drop, RES_NAME[kind], kind == "parry" and string.format("（连续第 %d 次）", n) or "")
    if fire then
        -- 我连续精防对方 3 次：我屏幕上的替身吃硬直。对方机器上它的真身收到同样 3 个 parry 后自己吃
        out("  替身被连续精防 %d 次（%s，对方锁 %.1f 秒）→ %s", n, tostring(pd.j.name), sec or 0, staggerOn(puppet(), ST.pupWeapon))
    end
end

-- §87 全部可格挡（docs/PVP_RULES_DESIGN.md §2）。
-- 第 0 步探针（只记日志）：我正在格挡（动作名带 Deflect / Stance，或架势技能 *Stance* 挂着）却被对方这招掉了血 → 记下这招、
--   我的动作 / 杀气、我身上"不能格挡"标签，最多 BLK.MAX 条；挡住了的也记前 BLK.OK_MAX 条当对照。
--   2026-11-05 实测（§87）：抓到的那条是灵蛇软剑 Potential（资产标 UltraStrong），杀气没耗尽、我身上没有 CanNotDeflect →
--   挡不住靠的是招的力度等级，在游戏里改不到 → 方案 B 软格挡。
--   15:32 那次崩溃之后降风险：每帧只记"最后一次在格挡的时刻"（不调游戏）；查标签只在中招那一刻、最多 MAX 次；不再数 GE
-- 方案 B 软格挡（房间设置"全部可格挡"开着、交手中）：格挡中（或刚松开 GRACE 秒内）被打掉血，杀气没耗尽、不在破防中 →
--   把血补回去、按防御回报（攻击方那边替身播格挡动作）、我播格挡动作；同一招后面几段掉的血也补。
--   精防 / 普防按时机分（用户 2026-11-05：游戏里精防的判断窗口是 0.4 秒）：挨打时距"开始格挡"不到 PARRY_WIN 秒 → 精防，
--   杀气也写回挨打前（原生精防不扣杀气，被打穿时游戏已经扣了）；更早就按住了 → 普防，杀气是游戏自己扣的，照算。
--   精防同样计入连续精防（3 次对方吃硬直）。"开始格挡"= 从不在格挡变成在格挡的那一帧（BLK.watch，发包时每帧看一次，不调游戏）。
--   杀气耗尽 / 破防中（破防挣脱挂着或刚开始 BRK_HOLD 秒内）照常中招（破防保留）。处决 / 抓取不开判定窗口，不管
-- §90.1 实测修（2026-11-05 17:03–17:04 日志）：
--   ① 双钩 A / 灵蛇 A / 醉剑 A / Double B 被误判"格挡中掉血"：挨打前一帧玩家在播 AM_Hun_Long_StanceExit（松开格挡），
--     以前"动作名带 Stance"就算在格挡。现在 StanceExit 不算；受击动作那一帧不改判断（保留上一次看到的）；
--     软格挡要求"最后一次看到时在格挡"（BLK.on），GRACE 只防读数过期，不再给"刚松开"放宽。
--     妖锯 A–AAAAA 一连串照样软格挡是对的：每轮妖锯 A 给我挂 GA_YaoJu_MonsterErosion_BP_C、C（Buff）之后，
--     一直按着的架势（动作空、架势技能挂着 7 秒）也挡不住——这是妖锯本身的机制
--   ② 画面上只看到受击：原生格挡动作是架势技能自己播的（不出"-技能 Stance"）；被打穿时受击已经把架势结束了，
--     我们播的格挡动作马上被按着格挡重进的 StanceEnter 盖掉，同一招后几段的受击动作也没盖。
--     现在受击动作一出现就停掉换成格挡动作（BLK.frame，每帧、只在"可能软格挡"时读一次玩家动作）：
--     软格挡后 COVER 秒内（后几段）、以及判定窗口开着 + 在格挡 + 设置开着时抢先（不等掉血那一跳）。
--     只碰受击动作：StanceEnter / 架势本身一律不碰，不打断真的架势。不用 ChangeHitState（§41：只改状态不改画面）
-- 全局表（主代码块 local 已满 200 个）
BLK = { MAX = 20, OK_MAX = 10, GRACE = 0.3, BRK_HOLD = 1.5, PARRY_WIN = 0.4, n = 0, ok = 0, soft = 0, anim = 0,
        at = -100, start = -100, on = false, why = "",
        COVER = 1.0, coverUntil = -100, swapAt = -100, SWAP_GAP = 0.1, swaps = 0, preSwaps = 0,
        ME_TAGS = { "CharacterState.AIState.CanNotDeflect", "CharacterState.AbilityState.YuuBlade.ExplodeCannotDeflect" },
        -- 资产扫描（docs/PVP_RULES_DESIGN.md §2.1）：技能资产的名字表里带 Deflect.Strength.UltraStrong 的 7 招
        ULTRA = { GA_Hun_ChiZheCanJian_Tipsy_BBB_C = 1, GA_Hun_DualHook_AAAA_C = 1, GA_Hun_DualHook_DB_C = 1,
                  GA_Hun_DualHook_PerfectDodge_HeavyAttack_C = 1, GA_Hun_SlitheringSword_DA_C = 1,
                  GA_Hun_SlitheringSword_EvalutionCombo_New_C = 1, GA_Hun_SlitheringSword_Potential_C = 1 } }

-- §347 "格挡被破"动作（AM_Hun_Deflect_Break_L：我的攻击 / 格挡被对方的防反、UltraStrong 招打破）。名字带 Deflect，
-- 以前被当成"刚切到格挡动作"：判定窗口被拿去按杀气分精防 / 普防，后面防反那一刀掉的血没窗口认领、整段没算（11-16 别离残钩 DB）
function BLK.isBreak(m)
    return m ~= nil and (m:find("Deflect_Break", 1, true) or m:find("DeflectBreak", 1, true)) ~= nil
end

-- §425 刚挨了一下、游戏放的"格挡住"动作（不含格挡被破，那个单独走 §347）：
--   Deflect = 精防 / 防反类；DefenceNormal = 唐刀 / 青铜剑 / 蛇剑等架势里普通防御挨的那一下（Hun_Tang_DefenceNormal_A–D_Montage、AM_Hun_SlitheringSword_DefenceNormal_*）；
--   GpBlock = 铁矿拳套 Guard Point 挡住（RTGHun_Quan_GpAttack_GpBlock / 2）。以前只认 Deflect，普通防御挡住全记落空（外部补丁报的，11-22 日志核实）。
--   不收：AM_Hun_*_DF_/DB_/DH_（举着架势前后左右走）、Special_Defence（鬼柴 / 别离残钩的特殊攻击）、整个 GuardPoint 技能（是攻击）。
-- §533 各武器的精防动作 AM_Hun_<武器>_PD_L1 / PD_R1（§456 资产；12-09 14:46 双刃精防放的是 AM_Hun_Double_PD_L1）以前不认 →
--   旧版 1v1 / 本地 AI 这种精防一直开不了格挡判定、到期记落空。AM_Hun_PD_*（完美闪避攻击，中间没有武器名）不收
function BLK.isPD(m) return m ~= nil and m:find("^AM_Hun_%a+_PD_[LR]") ~= nil end
function BLK.isReact(m)
    if not m or BLK.isBreak(m) then return false end
    return (m:find("Deflect", 1, true) or m:find("DefenceNormal", 1, true) or m:find("GpBlock", 1, true) or m:find("^AM_Hun_%a+_PD_[LR]")) ~= nil
end

-- §526 新版房间（多人房 / 对决）里对方的格挡动作（用户 12-09："对方的格挡动作没出来"）。
--   旧版 1v1 靠判定结果（res=）给替身播格挡；多人替身不收判定结果、也不预测（PEER.on 直接返回），
--   替身没有输入、架势撑不住，我这边游戏也不会替它挡 → 对方真挡住了，替身什么都不播。
--   做法同 hr=：发送方游戏给自己放了格挡反应动作（换成新的一个）时次数 +1，发 dfr=<次数>:<动作名>；
--   收方只在多人替身上照播（旧版 1v1 照旧走判定结果那条，不重复播）。旧版对方不发 dfr=，什么都不变。
--   动作名单按资产（/PBZCombatAsset/ActorData/Players/Hun/Montage/<武器>/Deflect/，12-09 从 utoc 列的 55 个）：
--   DF_ / DB_ / DH_ / DLP（架势里挨的那一下；12-09 全部日志统计 DF / DB / DH 同一秒杀气下降的比例和 DLP 一样 50–70%，
--   不是上面 §425 注释说的"举着架势走路"——BLK.isReact 没跟着改，判定那边另说）、<武器>_PD_L/R（精防）、
--   DefenceNormal / Deflect / GpBlock（同 BLK.isReact）。不收 AM_Hun_PD_*（完美闪避攻击）、Deflect_Break（§347）。
DFR = { LOG_MAX = 40, logs = 0, cache = {} }
function DFR.isMon(m)
    if not m or m == "" then return false end
    if BLK.isReact(m) then return true end
    return (m:find("^AM_Hun_%a+_D[FBH]_") or m:find("^AM_Hun_%a+_DLP%d") or m:find("^AM_Hun_%a+_PD_[LR]")) ~= nil
end
-- 动作名 → 资产相对路径（本机没加载过这把武器的动作时按路径加载一次）
function DFR.rel(m)
    if m:find("^Hun_Tang_DefenceNormal") then return "TangBlade/Deflect/New1/" .. m end
    if m:find("^Hun_DangKouXiongRen_Deflect") then return "LongBlade/Deflect/New_02/" .. m end
    if m:find("^RTGHun_Quan_GpAttack_GpBlock") then return "ShaqiAbility/TieKuangQuanTao/" .. m end
    local cls = m:match("^AM_Hun_(%a+)_")
    local dir = ({ Tang = "TangBlade/Deflect/New/", Long = "LongBlade/Deflect/New/", Double = "DoubleBlade/Deflect/New/",
                   SlitheringSword = "SlitheringSword/Deflect/", SnakeDual = "SnakeDual/Deflect/" })[cls or ""]
    return dir and (dir .. m) or nil
end
-- 发送方：每帧（netSend 里；hm = 我这一帧的动作，prev = 上一帧的）
function DFR.mine(hm, prev)
    if hm ~= prev and DFR.isMon(hm) then NET.dfrN, NET.dfrT = (NET.dfrN or 0) + 1, hm end
end
function DFR.wire()
    return NET.dfrN and string.format("dfr=%d:%s\n", NET.dfrN, NET.dfrT) or ""
end
local function dfrLog(fmt, ...)
    DFR.logs = DFR.logs + 1
    if DFR.logs <= DFR.LOG_MAX or DFR.logs % 20 == 0 then
        out("§526 " .. string.format(fmt, ...) .. string.format("（第 %d 次）", DFR.logs))
    end
end
-- 收方：每收一包（repOn = 在放录像，base_sync 的 REP.on）。第一次收到只记次数（同 hr=）
function DFR.onPkt(t, tn, repOn)
    local n, m = (t.dfr or ""):match("^(%d+):([%w_%.]+)$")
    n = tonumber(n)
    if not n then return end
    local fresh = NET.dfrIn ~= nil and n > NET.dfrIn
    NET.dfrIn = n
    if not (fresh and PEER.on and not repOn and DFR.isMon(m)) then return end
    local pup = puppet()
    if not valid(pup) then return end
    -- §104 优先级：对方受击（hr=，同一包先处理过）或替身还在放招时不播（格挡动作会盖掉出招，招却还挂着）
    if NET.lastHrAt and tn - NET.lastHrAt < 0.2 then dfrLog("对方格挡动作 %s：替身刚播受击，不播", m); return end
    local pr = PRED and PRED.peerTruth and PRED.peerTruth("deflect", tn) or {}     -- §527 先和碰到时的预测对账
    if pr.skip then dfrLog("对方格挡动作 %s：替身已经预播了格挡 %s（预测对了），不重播", m, tostring(pr.m)); return end
    local busy = puppetAttacking(pup)
    if busy then dfrLog("对方格挡动作 %s：替身在出招 %s，不播", m, busy); return end
    local ok, how = playNamed(pup, m), "已播"
    if not ok then
        -- §526.1 12-09 13:5x 双开：按路径加载成功后以前还是 playNamed 查"名字 → 动作"表，表是早先建的、没有刚加载的这个 →
        -- 荡寇凶刃 Deflect_C / D 23 次全报"加载不到"（表碰巧被别处重建时才播得出）。改成和 DEFANIM.play 一样直接拿加载到的对象播
        local rel = DFR.rel(m)
        local a = rel and DEFANIM.asset(rel)
        ok = (a and valid(pup) and playOn(pup, a)) and true or false
        if ok and sameObj(pup, ST.secondPawn) then ST.pupOwnName, ST.pupOwnFrames = m, 120 end     -- 同 playNamed：别被"掐掉本机反应"误杀
        how = ok and "已播（按路径加载）" or ("播放失败（" .. (rel and "加载不到" or "不认识的武器") .. "）")
    end
    if ok and pr.seek and PRED.seek then how = how .. PRED.seek(pup, pr.seek) end
    dfrLog("对方格挡动作 %s → 替身 %s", m, how)
end

-- §530 新版房间（多人房 / 对决）攻击方靠"判定结果"才生效的几样（用户 12-09："斩马刀吸血和大招吸血没生效"→"类似的一并修"）。
--   旧版 1v1 / 本地 AI：挨打方判定后回报 res=，攻击方在 applyRemoteResult 里做 ① 斩马刀吸血补偿（LO.zmHeal）② 连续精防 3 次硬直
--   （bumpStreak / STG）③ 精防掉对面杀气（§423 PDSH）④ 拳挡四方挡住直接硬直（§432）。新版房间多人替身不判定、不回报（PEER.on 直接返回），
--   12-09 FFFD 那局日志里这四样一次都没出现（"连续精防 3 次硬直"横幅写着开）。
--   做法同 §526：挨打方自己记"谁的哪一招 → 什么结果"，状态包带 mres=<最后序号>|<序号>:<出手者编号>:<种类>:<数值>:<出手者的招式号>;…（最近 MAX 条），
--   出手者只收写给自己的、序号比收过的新的，照旧版同一套规则做（收包在 PEER.run 里，先排队，下一个发包帧在外面处理）。
--   种类：zl 斩马刀吸血招打掉的血（数值 = 伤害）/ pa 精防 / bl 普防（数值 1 = 挨打方在拳挡四方里）/ ht 中招（只用来把"连续精防"清零）。
--   吸血按 §499 OnTaken 记录：出手者 + 子弹名（BD_Hun_ZhanMa_ 轻击一路 / 闪身 SA / 切刀斩 SWT / 大招 C / 空中 / 完美闪避），持续伤害不算。
--   格挡：我刚切到格挡反应动作（BLK.isReact，§347 被破不算）→ 观察 OBS 秒，同 finishDeflect 的兜底：中间掉血 ≥ BLK.PEND_HIT 按中招；
--   杀气单步跳涨 ≥ BLK.PARRY_JUMP → 精防；其余都算普防（§530.2：读不到游戏张力会话，宁可少判精防）。
--   出手者 = 离我最近、MRES.ATK_WIN 秒内放过招的替身（多人模块 MP.attackerNear）。两边都要新版；旧版对方不发 mres=，什么都不变
MRES = { MAX = 12, KEEP = 4.0, missQ = {}, hitBy = {}, MISS_HOLD = 0.5, MISS_LEAD = 0.6, LOG_MAX = 80, logs = 0, seq = 0, ev = {}, inbox = {}, OBS = 0.4, ATK_WIN = 1.5, lastKind = {} }
local function mresLog(fmt, ...)
    MRES.logs = MRES.logs + 1
    if MRES.logs <= MRES.LOG_MAX or MRES.logs % 20 == 0 then out("§530 " .. string.format(fmt, ...)) end
end
local function mpObj() return BASEHOOK and BASEHOOK.mp or nil end
function MRES.active()
    local mp = mpObj()
    return mp ~= nil and type(mp.inMp) == "function" and mp.inMp() == true
end
-- 斩马刀会吸血的子弹（资产 BD_Hun_ZhanMa_*：A / AA_01 / AAA_02 / AAAA_01 / A_Dash_01 / A_Draw_01 / A_Snap_01 / A_DashDraw_01 …、
-- SA_02 / SWT_01 / C_01…C_06；AB / AAB / AAAB / B / BB / DB（杀气重击一路）、BloodBullet 不算）
function MRES.isZlBullet(bd)
    local r = type(bd) == "string" and bd:match("^BD_Hun_ZhanMa_(.+)$")
    if not r then return false end
    if r:find("^A+_") or r:find("^A+$") then return true end
    for _, p in ipairs({ "^SA_", "^SWT", "^C_", "^C$", "^Air_A", "^PerfectDodge", "^PD_" }) do
        if r:find(p) then return true end
    end
    return false
end
local function push(pid, kind, v, atk, note)
    if not pid or pid <= 0 then return end
    local mp = mpObj()
    if mp and mp.myPid and mp.myPid() == pid then return end
    MRES.seq = MRES.seq + 1
    MRES.ev[#MRES.ev + 1] = { seq = MRES.seq, pid = pid, kind = kind, v = v or 0, atk = atk or 0, at = os.clock() }
    while #MRES.ev > MRES.MAX do table.remove(MRES.ev, 1) end
    if mp and mp.rankHit and kind ~= "zl" and kind ~= "ht" then mp.rankHit(pid, atk, kind == "ms" and "m" or "d", 0) end      -- 12-24 盟主房的招式统计
    if kind ~= "ms" then MRES.lastKind[pid] = kind end     -- §535 落空不改"上一条"（连续精防清零只看中招）
    if kind ~= "ht" then mresLog("挨打方记下：%s 号的招 #%s → %s%s%s", tostring(pid), tostring(atk or "?"),
        ({ zl = "斩马刀吸血招中招", pa = "被我精防", bl = "被我普防", ms = "落空" })[kind] or kind,
        (kind == "zl") and string.format(" -%.0f", v) or (v == 1 and "（拳挡四方）" or ""), note or "") end
end
-- 发送方：每个发包帧（不在 PEER 里）。hm / prev = 我这一帧 / 上一帧的动作
function MRES.mine(p1, hm, prev, tn)
    if not MRES.active() or not valid(p1) then MRES.pend, MRES.tkT = nil, nil; return end
    local mp = mpObj()
    local hp, sh = hpOf(p1), attrOf(p1, "Shachi")
    -- ① 吸血：OnTaken 记录里新来的、出手者是替身、子弹是斩马刀吸血招
    if G.takenSince and mp.hitSourcePid then
        local t0 = MRES.tkT or os.clock()
        local okT, hits = pcall(G.takenSince, p1, t0, MRES.tkHp)
        if okT and type(hits) == "table" then
            for _, h in ipairs(hits) do
                if h.t and h.t > t0 then t0 = h.t end
                local d = tonumber(h.dmg) or 0
                if d > 0.5 and h.kind == "hit" and h.owner then
                    local okP, pid = pcall(mp.hitSourcePid, h.owner)
                    pid = okP and tonumber(pid) or nil
                    if pid then
                        MRES.hitBy[pid] = os.clock()      -- §535 这个人刚打中过我（压住判成落空的那一下）
                        local atk = mp.peerLastEv and mp.peerLastEv(pid)
                        if mp.rankHit then mp.rankHit(pid, atk, "h", d) end
                        if MRES.isZlBullet(h.bd) then push(pid, "zl", d, atk, "（" .. tostring(h.bd) .. "）")
                        elseif MRES.lastKind[pid] == "pa" then push(pid, "ht", d, atk) end     -- 夹一下中招，对方的"连续精防"清零
                    end
                end
            end
        end
        MRES.tkT, MRES.tkHp = t0, hp
    end
    -- ② 格挡：观察中
    local pd = MRES.pend
    if pd then
        if hp and pd.hp0 and hp < pd.hp0 - BLK.PEND_HIT then
            mresLog("格挡动作 %s 之后 %.2f 秒内掉血 -%.0f → 不算防住", pd.m, tn - pd.at, pd.hp0 - hp)
            MRES.pend = nil
        elseif BLK.isBreak(hm) then
            mresLog("格挡动作 %s 之后被破防 %s → 不算防住", pd.m, hm)
            MRES.pend = nil
        else
            if sh and pd.lastSh then
                if sh - pd.lastSh >= BLK.PARRY_JUMP then pd.jump = true end
                if sh < pd.sh0 - 15 then pd.drop = true end
            end
            pd.lastSh = sh or pd.lastSh
            if tn - pd.at >= MRES.OBS then
                -- §530.2 只有杀气跳涨才算精防，其余都算普防。12-09 14:47 FFFD 举荡寇凶刃架势挡我双刃连段，16 下 Deflect_C / D 杀气都没动，
                -- 按旧版兜底（都没有 → 精防）全判成精防，回报修通后攻击方每 3 下就吃一次硬直。旧版先看游戏张力会话（§425.7），新版房间读不到，宁可少判精防
                local kind = (pd.jump or (BLK.isPD and BLK.isPD(pd.m))) and "pa" or "bl"     -- §533 武器精防动作也算精防
                push(pd.pid, kind, pd.gp and 1 or 0, pd.atk, string.format("（%s；杀气 %s%s）", pd.m,
                    pd.jump and "跳涨" or (pd.drop and "掉了" or "没变"), pd.normal and "，普通防御动作" or ""))
                MRES.pend = nil
            end
        end
    end
    if hm ~= prev and BLK.isReact(hm) and not MRES.pend and MJ and MJ.owns(tn) then
        mresLog("格挡动作 %s：判定窗口在管（§533），不粗判", hm)
    elseif hm ~= prev and BLK.isReact(hm) and not MRES.pend then
        local pid, atk, name = nil, nil, nil
        if mp.attackerNear then
            local okA, a, b, c = pcall(mp.attackerNear, p1, tn, MRES.ATK_WIN)
            if okA then pid, atk, name = a, b, c end
        end
        if pid then
            MRES.pend = { at = tn, m = hm, pid = pid, atk = atk, name = name, hp0 = hp, sh0 = sh or 0, lastSh = sh,
                          normal = BLK.isNormal(hm), gp = GPD.on(p1) and true or false }
        else
            mresLog("格挡动作 %s：附近没有刚出过招的替身，不记", hm)
        end
    end
    -- §535 判成落空的：再等 MISS_HOLD 秒，期间（或判定前 MISS_LEAD 秒起）这个人打中过我 = 判定窗口漏了（飞行物晚到等），不报
    if #MRES.missQ > 0 then
        local keepQ, c0 = {}, os.clock()
        for _, q in ipairs(MRES.missQ) do
            local hb = MRES.hitBy[q.pid]
            if hb and hb >= q.at - MRES.MISS_LEAD then
                mresLog("%s 号的招 #%s 判成落空，但 %.2f 秒前后它打中过我 → 不报落空", tostring(q.pid), tostring(q.atk), hb - q.at)
            elseif c0 - q.at >= MRES.MISS_HOLD then push(q.pid, "ms", 0, q.atk)
            else keepQ[#keepQ + 1] = q end
        end
        MRES.missQ = keepQ
    end
    -- 过期的不再发
    local c = os.clock()
    while MRES.ev[1] and c - MRES.ev[1].at > MRES.KEEP do table.remove(MRES.ev, 1) end
end
function MRES.wire()
    if #MRES.ev == 0 then return "" end
    local parts = {}
    for _, e in ipairs(MRES.ev) do
        parts[#parts + 1] = string.format("%d:%d:%s:%.1f:%d", e.seq, e.pid, e.kind, e.v, e.atk)
    end
    return string.format("mres=%d|%s\n", MRES.seq, table.concat(parts, ";"))
end
-- 收方：每收一包（在 PEER.run 里，NET = 这个替身那份）。
-- §530.1 第一包里的也收：mres= 只在有事件时才出现、每条最多留 KEEP 秒，以前"第一包只记序号"会把开局第一批吸血 / 精防整批吞掉
function MRES.onPkt(t, tn, repOn)
    local last, body = (t.mres or ""):match("^(%d+)|(.*)$")
    last = tonumber(last)
    if not last then return end
    local seen = NET.mresIn or 0
    NET.mresIn = math.max(seen, last)
    if not PEER.on or repOn then return end
    local mp = mpObj()
    local me = mp and mp.myPid and mp.myPid()
    for seq, pid, kind, v, atk in body:gmatch("(%d+):(%d+):(%a+):([%d%.]+):(%d+)") do
        seq, pid = tonumber(seq), tonumber(pid)
        if seq > seen and pid == me and kind == "ms" then
            if PRED and PRED.peerMiss then PRED.peerMiss(tonumber(atk), tn) end     -- §535 在这个替身那份 PRED 里收掉预测的受击
        elseif seq > seen and pid == me then
            MRES.inbox[#MRES.inbox + 1] = { kind = kind, v = tonumber(v) or 0, atk = tonumber(atk), from = PEER.cur and PEER.cur.tag, tn = tn }
        end
    end
end
-- 攻击方：发包帧里（不在 PEER 里）按旧版同一套规则做
function MRES.apply(p1, tn)
    if #MRES.inbox == 0 then return end
    local box = MRES.inbox
    MRES.inbox = {}
    if not valid(p1) then return end
    for _, r in ipairs(box) do
        local atk = (r.atk and r.atk > 0) and r.atk or nil
        local atkName = atk and NET.evName and NET.evName[atk] or nil
        if r.kind == "zl" then
            if LO.zmHealApply then LO.zmHealApply(p1, (atkName or "斩马刀") .. "（对方回报）", r.v) end
        elseif r.kind == "ht" then
            bumpStreak("atk", "hit", tn, atk, atkName)
        elseif r.kind == "pa" or r.kind == "bl" then
            local kind = r.kind == "pa" and "parry" or "block"
            if kind == "parry" and PDSH then PDSH.drain(p1, "atk", atk, true) end           -- §423
            local fire, n, sec = bumpStreak("atk", kind, tn, atk, atkName, r.v == 1)       -- §230.2 / §432
            local me = fire and STG.start(p1, (atkName or NET.lastMyAtk) and weaponOfAbility(atkName or NET.lastMyAtk), tn, sec, atkName) or "继续攻击"
            mresLog("我的招 #%s %s 被 %s 号%s%s → 你%s", tostring(atk or "?"), tostring(atkName or "?"), tostring(r.from or "?"),
                RES_NAME[kind] or kind, r.v == 1 and "（拳挡四方）" or (kind == "parry" and string.format("（连续第 %d 次）", n or 0) or ""), me)
        end
    end
end

-- §533 新版房间挨打方也开判定窗口（§223 / §287 起 PEER.on 时 openJudge 直接返回，新版房间 netJudge 从没判过：
--   §197 一招上限 / §242 召唤物 / §460 马车 / §87 全部可格挡 / §381 跳伤 / 格挡中挨刀兜底全没生效）。
--   替身（PEER.run 里）对我（PEER.cur.tgt 是我）放攻击招 → MJ.open 排队，记出手者编号（替身 tag "<编号>号"）、替身、对方的攻击 / 等级 / 武器；
--   netJudge（不在 PEER 里，真 NET）开头 MJ.drain 放进 NET.judges，照旧版判。判出的结果不进 res=（新版攻击方不收），
--   MJ.result 交给 §530 push 发 mres=（精防 pa / 普防 bl，拳挡四方 v=1；中招 / 落空只在上一条是 pa 时发 ht 清连续精防）。
--   有新版窗口时 MRES.mine 不再按格挡动作粗判（MJ.owns），同一下不报两次
MJ = { q = {}, n = 0, LOG_MAX = 40 }
function MJ.open(id, tn, name)
    local c = PEER.cur
    local pid = c and tonumber(tostring(c.tag or ""):match("^(%d+)"))
    if not (pid and MRES.active()) then return end
    MJ.q[#MJ.q + 1] = { id = id, at = tn, def = false, name = name, pid = pid, pup = puppet(), ratt = NET.ratt, rlvW = NET.rlvW, rwc = NET.rwc }
end
function MJ.drain(p1, tn)
    if #MJ.q == 0 then return end
    local q = MJ.q
    MJ.q = {}
    for _, j in ipairs(q) do
        if tn - j.at <= JUDGE_WIN then
            if #NET.judges == 0 then NET.judgeHp = hpOf(p1) end
            NET.judges[#NET.judges + 1] = j
        end
    end
end
-- §560 换世界：没判完的窗口全扔掉（里面的 pup 是旧世界的替身，再碰就崩）。只清 Lua 状态，不碰游戏对象（main.lua 加载钩子里调）
function MJ.forget()
    MJ.q, NET.judges = {}, {}
    NET.pendDef, NET.lastHit, NET.judgeHp, NET.judgeMontage = nil, nil, nil, nil
end
-- 窗口里的规则按出手者那份攻击 / 等级 / 武器算（CAP.scale 读 NET.ratt / rlvW / rwc，真 NET 上是旧版对手的）。返回还原函数
function MJ.enter(j)
    if not (j and j.pid) then return nil end
    local a, l, w = NET.ratt, NET.rlvW, NET.rwc
    NET.ratt, NET.rlvW, NET.rwc = j.ratt, j.rlvW, j.rwc
    return function() NET.ratt, NET.rlvW, NET.rwc = a, l, w end
end
-- 掉血那一帧：开着几个不同出手者的窗口时，按 OnTaken 记录最近一下的出手者挑（没读到 = 照旧取最近开的）
function MJ.pick(p1)
    local top = NET.judges[#NET.judges]
    if not (top and top.pid) then return nil end
    local mp, other = mpObj(), false
    for _, j in ipairs(NET.judges) do if j.pid ~= top.pid then other = true end end
    if not (other and mp and mp.hitSourcePid and G.takenSince) then return nil end
    local ok, hits = pcall(G.takenSince, p1, os.clock() - 0.5)
    local h = ok and type(hits) == "table" and hits[#hits]
    local okP, pid = pcall(mp.hitSourcePid, h and h.owner)
    pid = okP and tonumber(pid)
    for i = #NET.judges, 1, -1 do
        if pid and NET.judges[i].pid == pid then return table.remove(NET.judges, i) end
    end
    return nil
end
function MJ.result(kind, j, v, tn, note)
    NET.judged[kind] = (NET.judged[kind] or 0) + 1
    MJ.n = MJ.n + 1
    if MJ.n <= MJ.LOG_MAX or MJ.n % 20 == 0 then
        out("§533 判定 %d号 远端#%d %s → %s%s（新版房间，经 mres= 回报）%s", j.pid, j.id, tostring(j.name), RES_NAME[kind] or kind,
            (v or 0) > 0 and string.format(" -%.0f", v) or "", note or "")
    end
    if kind == "parry" or kind == "block" then
        push(j.pid, kind == "parry" and "pa" or "bl", j.gp and 1 or 0, j.id, "（§533 判定窗口）")
        MJ.defAt = tn
    elseif MRES.lastKind[j.pid] == "pa" then push(j.pid, "ht", v or 0, j.id) end
    if kind == "miss" then MRES.missQ[#MRES.missQ + 1] = { pid = j.pid, atk = j.id, at = os.clock() } end     -- §535 落空也回报（先压一会儿）
    return { atk = j.id, kind = kind, v = v or 0, at = tn, pid = j.pid }
end
-- MRES.mine 用：判定窗口在管格挡（开着新版窗口 / 正在观察新版那一下 / 刚判过）→ 不粗判
function MJ.owns(tn)
    if NET.pendDef and NET.pendDef.j and NET.pendDef.j.pid then return true end
    for _, j in ipairs(NET.judges or {}) do if j.pid then return true end end
    return MJ.defAt ~= nil and tn - MJ.defAt >= 0 and tn - MJ.defAt < 0.6
end

-- §425.5 / §425.7 精防 / 普防按游戏自己记的结果判（只读）：张力系统给"boss"开的会话里有 RecentEvents（OutcomeTag + 游戏时间），
--   精防记 Defense.PerfectDeflect（含 .PowerAttack）、普防记 Defense.NormalBlock。11-23 本地 AI 对照 18 次：杀气判精防 13 次游戏只认 3 次。
--   取"这次格挡动作出现前 TEN_PAD 秒到现在"里时间最早的一条 Defense.* 事件：精防 → parry、普防 → block；
--   没会话 / 窗口里没有 / 是破防等别的结果 → 返回 nil，照旧按杀气判。每次启动前 BLK.TEN_MAX 次写对照日志；net/tension_off.txt 整个关掉
BLK.TEN_MAX, BLK.tenN, BLK.TEN_PAD = 200, 0, 0.3
BLK.PARRY_JUMP = 50     -- §425.10 兜底：杀气单步涨这么多算精防（精防回杀气天赋 +60）
-- 只认格挡类事件（§425.9：NoResponseHit / Grabbed 是挨了别的招，19:13 有 4 次排在真格挡前面被当成"最早一条"）
BLK.TEN_GUARD = { PerfectDeflect = true, NormalBlock = true, GuardBreak = true, HitWhileBlocking = true }
function BLK.tenOff()
    if BLK.tenOffV == nil then
        local f = io.open(ROOT .. "/net/tension_off.txt", "r")
        BLK.tenOffV = f ~= nil
        if f then f:close() end
    end
    return BLK.tenOffV
end
function BLK.gameKind(pd, tn)
    if not G.tensionLast or BLK.tenOff() then return nil end
    local ok, r, why = pcall(G.tensionLast, pd.j.pup or puppet(), 6)     -- §533 新版房间按出手的那个替身
    local note
    local kind
    if not ok then note = "出错 " .. tostring(r)
    elseif not r then note = "替身" .. tostring(why)
    else
        local now = tonumber(r.now) or 0
        if BLK.tenUsed and now < (BLK.tenNow or 0) - 1 then BLK.tenUsed = nil end     -- 换图 / 新会话：游戏时间往回走
        BLK.tenNow = now
        local from = now - (tn - pd.at) - BLK.TEN_PAD
        -- 每条事件只给一次判定用（11-23 19:06:27：两招 0.2 秒内先后被挡，第二次又拿到第一次用过的普防）
        local first
        for _, e in ipairs(r.ev) do
            if e.t >= from and (not BLK.tenUsed or e.t > BLK.tenUsed + 0.001) and BLK.TEN_GUARD[e.tag:match("^Defense%.(%a+)") or ""]
                and (not first or e.t < first.t) then first = e end
        end
        if first then
            BLK.tenUsed = first.t
            if first.tag:find("^Defense%.PerfectDeflect") then kind = "parry"
            elseif first.tag == "Defense.NormalBlock" then kind = "block" end
        end
        local l = {}
        for _, e in ipairs(r.ev) do l[#l + 1] = string.format("%s@%.1f", e.tag, e.t) end
        -- §425.9 有会话、窗口里一条格挡事件都没有 = 游戏没判成格挡（19:11–19:13 六次都是对方打空 Hidden.Whiffed、荡寇按键自己放的格挡动作）
        --   → 不算防住，窗口还回去照常等（打中按中招、到期记落空）；以前按杀气全判成了精防
        if not first then kind = "none" end
        note = string.format("游戏最近 %s（现在 %.1f，从 %.1f 起算）→ %s", table.concat(l, "，"), tonumber(r.now) or -1, from,
            first and (first.tag .. (kind and "" or "（不是精防 / 普防，按杀气）")) or "窗口里没有格挡事件：游戏没判成格挡，不算防住")
    end
    if BLK.tenN < BLK.TEN_MAX then
        BLK.tenN = BLK.tenN + 1
        out("§425.7 游戏判定 #%d 远端#%d：%s", BLK.tenN, pd.j.id, note)
    end
    return kind
end
-- 替身接上输入组件 + 技能输入组件的控制器（和 §140 输入实验同样三步）。11-23 两次都是输入实验接上之后替身才有张力会话，
-- 改成每回合倒计时就接。返回说明（日志用）
function BLK.tenAttach(pup)
    if BLK.tenOff() or not valid(pup) then return nil end
    local parts = {}
    if G.inputEnsure then
        local okE, comp, how = pcall(G.inputEnsure, pup)
        parts[#parts + 1] = "输入组件 " .. (okE and tostring(how) or ("出错 " .. tostring(comp)))
    end
    local aic = rawProp(pup, "Ability Input Component")
    if valid(aic) and not valid(rawProp(aic, "Controller")) then
        local ctl = rawProp(pup, "Controller")
        local okC = valid(ctl) and pcall(function() aic.Controller = ctl end)
        parts[#parts + 1] = "技能输入组件控制器 " .. (okC and "接上" or "没接上")
    end
    return table.concat(parts, "；")
end

-- §425 游戏判了普通防御才放的动作（精防放的是 Deflect 类）
function BLK.isNormal(m)
    return m ~= nil and m:find("DefenceNormal", 1, true) ~= nil
end

-- 我现在算不算在格挡：返回依据（nil = 不在）。m = 我这一帧的动作名，act = 我挂着的招式技能（NET.prevAbs）
-- StanceExit = 松开格挡（收架势），不算（§90.1：松开那一下被打中以前被当成格挡中）；格挡被破（§347）也不算
function BLK.guarding(m, act)
    if m and m:find("StanceExit", 1, true) then return nil end
    if BLK.isBreak(m) then return nil end
    if m and (m:find("Deflect", 1, true) or m:find("Stance", 1, true) or BLK.isReact(m)) then return "动作 " .. m end
    for n in pairs(act or {}) do
        if n:find("Stance", 1, true) or n:find("Deflect", 1, true) then return "技能 " .. n end
    end
    return nil
end

-- 每帧（netSend 发包时、netJudge 有判定窗口时）：记"开始格挡"和"最后一次在格挡"的时刻。只看已经读到的动作名 / 技能表，不调游戏
-- 受击动作那一帧不改判断：挨打这一帧架势技能已经被结束了，要看的是挨打之前在不在格挡（格挡被破 §347 同理：
-- 之前按着格挡的照旧算在格挡、软格挡照常；之前在出招的不会因为这个动作名带 Deflect 被当成在格挡）
function BLK.watch(m, act, tn)
    if LO.isHitMontage(m) or BLK.isBreak(m) then return end
    local why = BLK.guarding(m, act)
    if why then
        if not BLK.on then BLK.start = tn end
        BLK.on, BLK.at, BLK.why = true, tn, why
    else
        BLK.on = false
    end
end
function BLK.track(m, tn) BLK.watch(m, NET.prevAbs, tn) end

function BLK.list(t) return (t and #t > 0) and table.concat(t, " ") or "无" end
function BLK.ultra(name) return BLK.ULTRA[name or ""] and "（资产标 UltraStrong）" or "" end

-- Corrected, uncompensated loss only; native attack-grade evidence stays in the controller.
function BLK.guardLoss(p1, j, dmg, tn, m, shNow)
    if not CTRREC or not LO.isHitMontage(m) then return end
    local guarding = BLK.on == true and tn >= BLK.at and tn - BLK.at <= BLK.GRACE
    local breaking = not (type(shNow) == "number" and shNow > 0) or j.brk ~= nil
        or BLK.isBreak(m) or BLK.ULTRA[j.name or ""] ~= nil or BLK.isCounter(j)
        or tn - (NET.brkAt or -100) < BLK.BRK_HOLD
        or (NET.prevAbs and NET.prevAbs.GA_Hun_BreakEscape_C == true)
    CTRREC.onDamage(p1, tn, dmg, guarding, breaking == true)
end
-- netJudge 判出掉血时调（先于软格挡）。mPrev = 上一帧我的动作
function BLK.onHit(p1, j, dmg, tn, mPrev, m, shPrev, shNow)
    if BLK.n >= BLK.MAX or tn - BLK.at > BLK.GRACE then return end
    BLK.n = BLK.n + 1
    out("格挡探针 #%d/%d：格挡中掉血 远端#%d %s%s -%.0f", BLK.n, BLK.MAX, j.id, j.name or "?", BLK.ultra(j.name), dmg)
    out("  我：格挡依据 %s（%.2f 秒前），动作 %s → %s，杀气 %s → %s，破防挣脱 %s；身上标签 %s；替身动作 %s", BLK.why, tn - BLK.at,
        tostring(mPrev), tostring(m), tostring(shPrev), tostring(shNow),
        (NET.prevAbs and NET.prevAbs["GA_Hun_BreakEscape_C"]) and "挂着" or "没有",
        BLK.list(G.tagsMatching(p1, BLK.ME_TAGS)), montageOf(puppet()))
    if BLK.n == BLK.MAX then out("格挡探针记满 %d 条，不再记", BLK.MAX) end
end

-- 对照：挡住了（切到格挡动作、没掉血）的招。不调游戏
function BLK.onBlock(j, m)
    if BLK.ok >= BLK.OK_MAX then return end
    BLK.ok = BLK.ok + 1
    out("格挡探针（挡住，对照）%d/%d：远端#%d %s%s，我的动作 %s", BLK.ok, BLK.OK_MAX, j.id, j.name or "?", BLK.ultra(j.name), m)
end

-- 软格挡能不能用：返回 是否, 原因
function BLK.softOk(tn, shNow)
    if not (MATCH.ab and NET.fighting()) then return false, "没开" end
    if not BLK.on or tn - BLK.at > BLK.GRACE then return false, "没在格挡" end
    if (NET.prevAbs and NET.prevAbs["GA_Hun_BreakEscape_C"]) or tn - (NET.brkAt or -100) < BLK.BRK_HOLD then return false, "破防中" end
    if not shNow or shNow <= 0 then return false, "杀气耗尽" end
    return true, nil
end

-- 受击动作 → 立刻停掉、换成格挡动作（C / D 轮流）。返回 播的动作名, 是否成功；SWAP_GAP 秒内只换一次（防止每帧来回）
function BLK.swap(p1, m, tn)
    if tn - BLK.swapAt < BLK.SWAP_GAP then return nil, false end
    BLK.swapAt = tn
    cutMontage(p1)
    BLK.anim = BLK.anim % #DEFLECT_ANIMS + 1
    BLK.swaps = BLK.swaps + 1
    local name = DEFLECT_ANIMS[BLK.anim]
    local ok = playNamed(p1, name)
    -- 自己换上的格挡动作不能被 netJudge 当成"原生挡住了下一招"（它只认动作名刚变成 Deflect 的那一帧）
    if ok then NET.judgeMontage = name end
    return name, ok
end

-- 软格挡时盖受击：m 是受击动作才换；不是（已经被换过，或架势已经重进）就不碰。返回日志用的说明
function BLK.cover(p1, m, tn)
    BLK.coverUntil = tn + BLK.COVER
    if BLK.isReact(m) then return "已经是格挡动作 " .. m end      -- §425 普通防御 / GpBlock 也算
    if not (LO.isHitMontage(m) or BLK.isBreak(m)) then return "画面上没在受击（" .. ((m and m ~= "") and m or "架势") .. "），不播" end
    local a, ok = BLK.swap(p1, m, tn)
    if not a then return "刚换过" end
    return string.format("受击 %s → 播 %s %s", m, a, ok and "已播" or "失败")
end

-- 每帧（LoopInGameThreadAfterFrames）：可能软格挡时读一次玩家动作，是受击就换成格挡动作。
-- 条件同软格挡（设置开着、交手中、在格挡、没破防、杀气够），再加：判定窗口开着（抢先，不等 netJudge 看到掉血），
-- 或软格挡后 COVER 秒内（同一招后几段）。条件不满足时一个游戏函数都不调
function BLK.frame()
    if not (MATCH.ab and NET.fighting()) then return end
    local tn = now()
    local after = tn < BLK.coverUntil
    if not after and #NET.judges == 0 then return end
    if not BLK.on or tn - BLK.at > BLK.GRACE then return end
    if (NET.prevAbs and NET.prevAbs["GA_Hun_BreakEscape_C"]) or tn - (NET.brkAt or -100) < BLK.BRK_HOLD then return end
    if (NET.prevSh or 0) <= 0 then return end
    local p1 = getP1()
    if not valid(p1) then return end
    local m = montageOf(p1)
    if not (LO.isHitMontage(m) or BLK.isBreak(m)) then return end     -- §347 格挡被破的动作也盖（按着格挡时才会走到这）
    local sh = attrOf(p1, "Shachi")
    if not sh or sh <= 0 then return end        -- 这一下把杀气打空了 = 破防，不盖
    local a, ok = BLK.swap(p1, m, tn)
    if not a then return end
    if not after then BLK.preSwaps = BLK.preSwaps + 1 end
    if BLK.swaps <= 30 or BLK.swaps % 20 == 0 then
        out("全部可格挡：%s盖受击 %s → %s %s（第 %d 次）", after and "后续一段 " or "抢先 ", m, a, ok and "已播" or "失败", BLK.swaps)
    end
end

-- 掉血那一帧：能软格挡就补血、按时机记精防 / 普防，返回结果；不能返回 nil（照常中招）。shPrev = 上一帧（挨打前）的杀气，
-- m = 这一帧我的动作（nil 时自己读）
function BLK.soften(p1, j, dmg, tn, shNow, shPrev, m)
    local ok, why = BLK.softOk(tn, shNow)
    if not ok then
        if why == "破防中" or why == "杀气耗尽" then
            out("全部可格挡：远端#%d %s 格挡中掉血 -%.0f，但%s → 照常中招（破防保留）", j.id, j.name or "?", dmg, why)
        end
        return nil
    end
    local since = tn - BLK.start
    local kind = since <= BLK.PARRY_WIN + 1e-6 and "parry" or "block"
    setAttr(p1, "Health", NET.judgeHp)
    local shTxt = string.format("杀气 %.0f 照算", shNow)
    if kind == "parry" and shPrev and shPrev > shNow then
        setAttr(p1, "Shachi", shPrev)
        shTxt = string.format("杀气 %.0f → %.0f 补回", shNow, shPrev)
    end
    BLK.soft = BLK.soft + 1
    local cv = BLK.cover(p1, m or montageOf(p1), tn)
    local r = (j.pid and MJ and MJ.result(kind, j, 0, tn, "（§87 软格挡）")) or addResult(kind, j.id, 0, tn)
    local fire, n, sec = false, 0, nil
    if not j.pid then fire, n, sec = bumpStreak("def", kind, tn, j.id, j.name) end     -- §230.2 带攻击编号；§422 带招名（§533 新版房间出手者自己数）
    out("全部可格挡：远端#%d %s%s 格挡中掉血 -%.0f → 软%s（开始格挡 %.2f 秒后挨打%s，补回血，%s），%s（第 %d 次）",
        j.id, j.name or "?", BLK.ultra(j.name), dmg, kind == "parry" and "精防" or "格挡（普防）", since,
        kind == "parry" and string.format("，连续第 %d 次精防", n) or "",
        shTxt, cv, BLK.soft)
    if fire then out("  替身被连续精防 %d 次（%s，对方锁 %.1f 秒）→ %s", n, tostring(j.name), sec or 0, staggerOn(puppet(), ST.pupWeapon)) end
    return r
end

-- §347 防反 / 完美反击诊断（只记日志，不改伤害）：11-16 别离残钩 DB 防反实际掉血比手算公式高 ×1.56、我破防时 ×2.34，来源没查清。
-- 每一段记：第几段、这一段实际掉血、这招累计、按平衡表算的一招预测（CAP.expected / §339 CAP.allExpected，口径同"§339 试算"）、
-- 累计 / 预测倍数、我在不在破防中、替身当时的攻击力。武器平衡没开 / 表里没这招时预测写"没有"
BLK.BRK_KEEP, BLK.PEND_HIT, BLK.ctrN = 1.2, 20, 0
function BLK.counterDiag(id, name, seg, step, total, brkM, tn)
    BLK.ctrN = BLK.ctrN + 1
    local exp, why
    if CAP.expected then exp, why = CAP.expected(name) end
    if not exp and CAP.allExpected then exp, why = CAP.allExpected(name) end
    local pup = puppet()
    local pa = valid(pup) and attrOf(pup, "Attack")
    out("§347 防反诊断 #%d：远端#%d %s 第 %d 段 实际 -%.0f（这招累计 -%.0f）；按公式一招预测 %s；累计 / 预测 %s；%s；我破防中 %s；替身 Attack %s",
        BLK.ctrN, id, name or "?", seg, step, total,
        exp and string.format("-%.0f（%s）", exp, why or "") or "没有（武器平衡没开或表里没这招）",
        (exp and exp > 0) and string.format("×%.2f", total / exp) or "?",
        brkM and ("先出现格挡被破 " .. brkM) or "没出现格挡被破",
        tn - (NET.brkAt or -100) < BLK.BRK_HOLD and "是" or "否",
        type(pa) == "number" and string.format("%.1f", pa) or "?")
end
-- 这一招算不算防反类（要记诊断）：先出现了格挡被破，或招名带 Counter（DeflectCounter / PerfectCounter 之类）
function BLK.isCounter(j) return j.brk ~= nil or (j.name ~= nil and j.name:find("Counter", 1, true) ~= nil) end

local function netJudge(p1, tn)
    if CTRREC then CTRREC.observe(p1, tn) end -- Copy incoming-frame scalars before consumed frames disappear.
    -- §434 结果按"最后一次变动"起算留 RES_KEEP 秒（r.upd = 追加命中那一刻）。以前按第一下起算：后面的段晚于第一下
    -- 1.5 秒（实际 1.0–1.2 秒后就赶不上最后几个包）累加进 r.v 也发不出去，攻击方看不到。11-24 墨血无痕：AAA 第一下 -24、
    -- AAA_02 -125、AAA_03 -273（+1.1 秒），对方只收到前两下；AA 远端#315 本机累计 -69、对方只收到 -16
    do
        local rs, n, len = NET.results, 0, #NET.results
        for i = 1, len do
            local r = rs[i]
            if tn - (r.upd or r.at) <= RES_KEEP then
                n = n + 1
                if n ~= i then rs[n] = r end
            end
        end
        for i = len, n + 1, -1 do rs[i] = nil end
    end
    if MJ then MJ.drain(p1, tn) end                   -- §533 新版房间替身对我出的招：在真 NET 上开窗口
    local shNow = attrOf(p1, "Shachi")
    local shPrev = NET.prevSh
    NET.prevSh = shNow
    CAP.flush(NET.lastHit and NET.lastHit.r)          -- §199.9 被吃过跳伤的招结束了 → 记合计
    YQX.fix(p1, tn)                                   -- §361 妖锯妖气爆发只留 5%（在早返回之前：爆发不一定落在招式窗口里）
    HQX.fix(p1, puppet(), tn)                         -- §371 黑魔伤魔剑额外剑气只留 75%（同上，剑气飞过来可能在招式窗口外）
    if SHIELD and SHIELD.guard then SHIELD.guard(p1, puppet(), tn) end   -- §455 替身自己的盾反不算（在分段 / 判定之前补回）
    if SLIDE455 and SLIDE455.sync then SLIDE455.sync(NET.fighting()) end  -- §455 悬浮盾第一下交手中按踉跄
    if SEG1121 then SEG1121.fix(p1, puppet(), tn) end
    if #NET.judges == 0 and not NET.pendDef and not NET.lastHit
        and not (NET.fighting() and ST.summonArmAt and tn - ST.summonArmAt <= SUMD.FIELD_HOLD) then return end
    local hp = hpOf(p1)
    local m = montageOf(p1)
    -- §155 回过血（回合开始补满 / 喝药）→ 上一招的多段累加到此为止；倒地动作里掉的血（摔死 / 锁血钳住）不算任何一招打的
    if hp and NET.judgeHp and hp > NET.judgeHp + 0.5 then NET.lastHit = nil end
    if m:find("_Dead", 1, true) then
        NET.judgeHp = hp; NET.lastHit = nil
        -- §560 倒地期间队友 / 对手照常出招，窗口照开。以前这里直接返回、从不清到期的，攒到站起来（可能已经换了世界、替身没了）
        -- 才一起判，读旧替身的动作就崩（12-26 16:02）。到期的直接扔，不读替身
        local live = {}
        for _, j in ipairs(NET.judges) do if tn - j.at <= JUDGE_WIN then live[#live + 1] = j end end
        NET.judges = live
        return
    end
    local newDeflect = (BLK.isReact(m) or BLK.isBreak(m)) and m ~= NET.judgeMontage   -- 只认"刚切到格挡动画"那一帧（§425 普通防御 / GpBlock 也算；按住架势不算）
    local mPrev = NET.judgeMontage
    NET.judgeMontage = m
    if #NET.judges > 0 then BLK.track(m, tn) end      -- §87 记最后一次在格挡的时刻
    -- §347 刚切到格挡动作、还在观察杀气分精防 / 普防（pendDef）时本机掉了血 → 这招不算防住：窗口还回去，下面按中招走
    -- （门槛 BLK.PEND_HIT 点，免得冰缓 / 点燃这类每跳几点的持续伤害把真防住的招翻成中招）
    if #NET.judges == 0 and not NET.lastHit and NET.pendDef and hp and NET.judgeHp and hp < NET.judgeHp - BLK.PEND_HIT then
        local pd = NET.pendDef
        NET.pendDef = nil
        out("§347 远端#%d 格挡动作 %s 之后 %.2f 秒内掉血 -%.0f → 不算防住，按中招", pd.j.id, tostring(pd.m), tn - pd.at, NET.judgeHp - hp)
        NET.judges[#NET.judges + 1] = pd.j
    end
    -- 掉血 / 格挡都记给最近开的那个窗口（连招时前一刀的窗口继续等）。中招立即回报；格挡先观察 DEF_OBSERVE 秒分类
    -- §381 窗口开着时掉血，但身上挂着持续伤害、没出受击动作：先等 DTICK.WAIT 秒看是不是刀（hold）；是跳伤（tick）就不占这一招的窗口
    local dtick = (#NET.judges > 0 and not newDeflect and hp and NET.judgeHp and hp < NET.judgeHp - 0.5)
        and DTICK and DTICK.defCheck(p1, m, NET.judges[#NET.judges], NET.judgeHp - hp, tn) or nil
    if dtick == nil and DTICK then DTICK.hold = nil end
    local open = #NET.judges > 0 and dtick ~= "tick"
    if dtick == "hold" then
        -- 这一帧不判，NET.judgeHp 也不动（下面），下一帧带着这次掉的血接着看
    elseif open and hp and NET.judgeHp and hp < NET.judgeHp - 0.5 then
        local j = (MJ and MJ.pick(p1)) or table.remove(NET.judges)     -- §533 几个出手者的窗口同时开着：按这一下是谁打的挑
        BLK.onHit(p1, j, NET.judgeHp - hp, tn, mPrev, m, shPrev, shNow)
        local soft = BLK.soften(p1, j, NET.judgeHp - hp, tn, shNow, shPrev, m)   -- §87 全部可格挡：格挡中掉血 → 补血、按时机判精防 / 普防
        if soft then
            NET.lastHit = { r = soft, at = tn, soft = true }
            hp = NET.judgeHp
            LAT.learnFrom(j.id, "格挡", tn)
        else
            local undo = MJ and MJ.enter(j)               -- §533 新版房间：规则按出手者的攻击 / 等级 / 武器
            local gun = GDMG.fix(p1, j.id, j.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §212 对方火枪这一下只扣每发的数
            if gun then hp = NET.judgeHp - gun end
            local zdb = not gun and ZDB.fix(p1, j.id, j.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §370 紫冥剑布局分件倍数
            if zdb then hp = NET.judgeHp - zdb end
            local torn = not gun and not zdb and TORN.fix(p1, j.id, j.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §383 刺骨混沌火焰龙卷 ×1.2
            if torn then hp = NET.judgeHp - torn end
            local sum = not gun and not zdb and not torn and SUMD.fix(p1, j.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §242 对方召唤物每下 1 点
            if sum then hp = NET.judgeHp - sum end
            local cc = not gun and not zdb and not torn and not sum and CARTCAP and CARTCAP.fix(p1, j.id, j.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §460 马车封顶
            if cc then hp = NET.judgeHp - cc; sum = cc end
            local hcap = not gun and not sum and CAP.hitFix(p1, j.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §340 单下受伤上限
            if hcap then hp = NET.judgeHp - hcap end
            local capped = not gun and not sum and CAP.fix(p1, j.name, NET.judgeHp - hp, NET.judgeHp - hp, NET.judgeHp, tn)   -- §197 一招总伤害上限
            if capped then hp = NET.judgeHp - capped end
            if undo then undo() end
            BLK.guardLoss(p1, j, NET.judgeHp - hp, tn, m, shNow)
            NET.lastHit = { r = (j.pid and MJ and MJ.result("hit", j, NET.judgeHp - hp, tn)) or addResult("hit", j.id, NET.judgeHp - hp, tn),
                            at = tn, name = j.name, mj = j.pid and j or nil }
            if capped then NET.lastHit.r.capped, NET.lastHit.r.capName = true, j.name end   -- §199.9 后面的段 / 跳伤按 1 倍门槛
            LAT.learnFrom(j.id, "中招", tn)       -- v0.27.0 追帧：从实际中招学前摇
            if j.brk then
                out("  §347 远端#%d 格挡被破（%s，%.2f 秒前）之后掉血 → 中招，不算精防 / 普防", j.id, tostring(j.brkM), tn - j.brk)
            end
            if BLK.isCounter(j) then           -- §347 防反诊断（只记日志）
                local v = NET.lastHit.r and NET.lastHit.r.v or (NET.judgeHp - hp)
                NET.lastHit.ctr, NET.lastHit.seg, NET.lastHit.brkM = true, 1, j.brkM
                BLK.counterDiag(j.id, j.name, 1, v, v, j.brkM, tn)
            end
        end
    elseif not open and NET.lastHit and NET.lastHit.soft and hp and NET.judgeHp and hp < NET.judgeHp - 0.5 then
        -- §87 软格挡的那一招后面几段：同样补回去
        out("全部可格挡：远端#%d 后续一段 -%.0f → 补回，%s", NET.lastHit.r.atk, NET.judgeHp - hp, BLK.cover(p1, m, tn))
        setAttr(p1, "Health", NET.judgeHp)
        hp = NET.judgeHp
        NET.lastHit.at = tn
    elseif not open and NET.lastHit and hp and NET.judgeHp and hp < NET.judgeHp - 0.5 then
        -- v0.17.3：多段招式（例：绝影 AA 两段相隔约 0.4 秒）的后几段。中招已经立即回报过（攻击方要马上播受击），
        -- 这里把后面的掉血累加进同一条结果；结果还在重发期内，对方会看到数值变大
        local r = NET.lastHit.r
        local undo = MJ and MJ.enter(NET.lastHit.mj)      -- §533
        local gun = GDMG.fix(p1, r.atk, NET.lastHit.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §212
        if gun then hp = NET.judgeHp - gun end
        local zdb = not gun and ZDB.fix(p1, r.atk, NET.lastHit.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §370
        if zdb then hp = NET.judgeHp - zdb end
        local torn = not gun and not zdb and TORN.fix(p1, r.atk, NET.lastHit.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §383
        if torn then hp = NET.judgeHp - torn end
        local sum = not gun and not zdb and not torn and SUMD.fix(p1, NET.lastHit.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §242
        if sum then hp = NET.judgeHp - sum end
        local cc = not gun and not zdb and not torn and not sum and CARTCAP and CARTCAP.fix(p1, r.atk, NET.lastHit.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §460 马车封顶
        if cc then hp = NET.judgeHp - cc; sum = cc end
        local hcap = not gun and not sum and CAP.hitFix(p1, NET.lastHit.name, NET.judgeHp - hp, NET.judgeHp, tn)   -- §340
        if hcap then hp = NET.judgeHp - hcap end
        local capped = not gun and not sum and CAP.fix(p1, NET.lastHit.name, NET.judgeHp - hp, r.v + (NET.judgeHp - hp), NET.judgeHp, tn, r)   -- §197
        if capped then hp = NET.judgeHp - capped end
        if undo then undo() end
        BLK.guardLoss(p1, { name = NET.lastHit.name, brk = NET.lastHit.brkM }, NET.judgeHp - hp, tn, m, shNow)
        r.v = r.v + (NET.judgeHp - hp)
        r.upd = tn                                     -- §434 追加了就重新留 RES_KEEP 秒（见 netJudge 开头）
        local inRes = false                            -- 已经过期删掉的放回去（下一段晚于 RES_KEEP 才来）
        for _, x in ipairs(NET.results) do if x == r then inRes = true; break end end
        if not inRes and r.id then NET.results[#NET.results + 1] = r end
        if not (capped and capped < 0.5) and not (cc and cc < 0.5) then          -- §199.9 / §460 封顶吃掉的 CARTCAP 自己记 整跳吃掉的不再记"追加 -0"，合计见 CAP.flush
            out("判定 远端#%d → 中招 追加 -%.0f（这招累计 -%.0f）%s", r.atk, NET.judgeHp - hp, r.v, NET.pupAtkNote())
        end
        if NET.lastHit.ctr then                       -- §347 防反诊断：后面几段
            NET.lastHit.seg = NET.lastHit.seg + 1
            BLK.counterDiag(r.atk, NET.lastHit.name, NET.lastHit.seg, NET.judgeHp - hp, r.v, NET.lastHit.brkM, tn)
        end
        NET.lastHit.at = tn        -- v0.27.1 从最后一段算起：炽刃大招十几段、拖 1.8 秒，从第一段算会把后面的段漏掉
    elseif not open and not NET.lastHit and hp and NET.judgeHp and hp < NET.judgeHp - 0.5 then
        -- §242 召唤物自己打、游戏没开招式窗口：召唤动作后 20 秒内、替身认出来的召唤物还在 → 这一下只扣 1 点。
        -- 没有招式号可以回报（不是玩家出的招），只把血改回去；对方 HUD 按 hp= 同步看到。
        local sum = SUMD.fixField(p1, NET.judgeHp - hp, NET.judgeHp, tn)
        if sum then hp = NET.judgeHp - sum end
    elseif #NET.judges > 0 and newDeflect and BLK.isBreak(m) then
        -- §347 格挡被破（AM_Hun_Deflect_Break_L）：不是防住，不交给下面按杀气分精防 / 普防。窗口留着（最少再等 BLK.BRK_KEEP 秒），
        -- 防反那一刀掉血时走上面的中招（照常带攻击力 / 系数、计中招、上限照管）；一直没掉血到期记中招 -0。都不计连续精防
        local j = NET.judges[#NET.judges]
        if not j.brk then
            j.brk, j.brkM, j.brkUntil = tn, m, tn + BLK.BRK_KEEP
            out("§347 格挡被破：远端#%d %s%s，我的动作 %s → 不算防住，等掉血按中招（%.1f 秒内没掉血也记中招 -0），不计连续精防",
                j.id, j.name or "?", BLK.ultra(j.name), m, BLK.BRK_KEEP)
        end
    elseif #NET.judges > 0 and newDeflect then
        if NET.pendDef then finishDeflect(p1, tn) end
        local j = table.remove(NET.judges)
        LAT.learnFrom(j.id, "格挡", tn)       -- v0.27.0 追帧：从实际格挡学前摇
        BLK.onBlock(j, m)                     -- §87 格挡探针（对照）
        -- 基准用上一帧的杀气：日志里跳涨常和格挡动作出现在同一帧，用本帧当基准会把跳涨吃掉
        NET.pendDef = { j = j, at = tn, m = m, lastSh = shPrev or shNow or 0, jump = 0, drop = 0, normal = BLK.isNormal(m) }
    end
    -- §431 只扣杀气、不扣血的命中（幻术琵琶【移商换羽】GA_Lute_Dash 的蓝弹 BD_GA_Hun_Lute_Dash_*_01(_E)：资产里扣血倍率 0、
    -- 扣杀气 5.28 / 5.81；红弹才扣血）。11-24 14:52 IGNIZ 那边 #634 / #635 / #636 都是受击动作 + 杀气 -159～-165、血不动，
    -- 到期全判成落空 → 发送方看到"判定丢失"、替身预播的受击被收掉。窗口开着、这一帧没掉血、杀气一下掉了 30 以上
    -- 且我在播受击动作 → 记在最近开的那个窗口上；到期还没掉过血就记中招 -0（不是落空）
    if open and not newDeflect and dtick == nil and hp and NET.judgeHp and hp >= NET.judgeHp - 0.5 and shNow and shPrev
        and shPrev - shNow >= 30 and (LO.isHitMontage(m) or LO.isHitMontage(mPrev or "")) then
        local j = NET.judges[#NET.judges]
        if j and not j.shHit then
            j.shHit = { at = tn, d = shPrev - shNow, m = m }
            out("§431 远端#%d %s 打中我只扣了杀气 -%.0f（受击 %s，血没掉）→ 记着，到期没掉血就算中招 -0", j.id, j.name or "?", shPrev - shNow, m)
        end
    end
    local pd = NET.pendDef
    if pd then
        local sh = shNow or pd.lastSh
        local d = sh - pd.lastSh
        if d > pd.jump then pd.jump = d end
        if d < pd.drop then pd.drop = d end
        pd.lastSh = sh
        if BLK.isNormal(m) then pd.normal = true end    -- §425 观察期里换成普通防御动作也算
        if tn - pd.at >= DEF_OBSERVE then finishDeflect(p1, tn) end
    end
    if dtick ~= "hold" then NET.judgeHp = hp end      -- §381 押着的那一下留到下一帧
    if NET.lastHit and tn - NET.lastHit.at > JUDGE_WIN and not FJ.holdHit(NET.lastHit, tn) and not (CHG.holdHit and CHG.holdHit(NET.lastHit, tn)) then NET.lastHit = nil end   -- §370 飞剑还在路上接着累加；蓄力招替身还在放也接着累加
    local keep, pupM = {}, nil
    for _, j in ipairs(NET.judges) do
        if tn - j.at > JUDGE_WIN and not (j.brkUntil and tn <= j.brkUntil) then      -- §347 格挡被破后至少再等 BRK_KEEP 秒
            -- v0.27.1 替身还在播这一招的动作（大招蓄力）→ 接着等，最多 LAT.JUDGE_MAX 秒
            pupM = pupM or select(3, LAT.activeMontage(puppet())) or ""
            local jm = j.pup and (valid(j.pup) and select(3, LAT.activeMontage(j.pup)) or "") or pupM      -- §533 新版房间看出手的那个替身
            if LAT.stillPlaying(j.id, tn - j.at, jm) or CHG.keepJudge(j, tn, jm) or FJ.keepJudge(j, tn) then keep[#keep + 1] = j   -- §92 蓄力招等松手；§370 紫冥剑飞剑还在路上
            elseif j.brk then
                out("§347 远端#%d 格挡被破（%s）后 %.2f 秒没掉血 → 记中招 -0（不算精防 / 普防）", j.id, tostring(j.brkM), tn - j.brk)
                local _ = (j.pid and MJ and MJ.result("hit", j, 0, tn)) or addResult("hit", j.id, 0, tn)
            elseif j.shHit then
                out("§431 远端#%d %s 只扣了杀气 -%.0f、没掉血 → 记中招 -0（不算落空）", j.id, j.name or "?", j.shHit.d)
                local _ = (j.pid and MJ and MJ.result("hit", j, 0, tn)) or addResult("hit", j.id, 0, tn)
            else local _ = (j.pid and MJ and MJ.result("miss", j, 0, tn)) or addResult("miss", j.id, 0, tn) end
        else keep[#keep + 1] = j end
    end
    NET.judges = keep
end

local function applyRemoteResult(p1, r)
    if PEER.on then return end          -- §223 观战替身不收判定结果（p1 是另一个替身）
    local kind = r.kind == "deflect" and "parry" or r.kind     -- v0.9.x 的 deflect 当精防
    local tn = now()
    if kind == "parry" and PDSH then PDSH.drain(p1, "atk", r.atk, true) end     -- §423 我的招被精防：扣我自己的杀气
    if r.atk then
        NET.resKind = NET.resKind or {}
        NET.resKind[r.atk], NET.resKind[r.atk - 300] = kind, nil
        NET.resAtkTime = NET.resAtkTime or {}
        NET.resAtkTime[r.atk], NET.resAtkTime[r.atk - 300] = tn, nil
    end
    local myAtkName = r.atk and NET.evName and NET.evName[r.atk] or NET.lastMyAtk    -- §422 被判定的是我哪一招（远程招硬直更久）
    -- §432 对方在拳挡四方里挡住我：我直接吃精防硬直（对方那边 finishDeflect 按同一条规则让替身吃）
    local gp = (kind == "parry" or kind == "block") and not NET.rai and GPD.on(puppet()) or false
    local fire, n, stgSec = bumpStreak("atk", kind, tn, r.atk, myAtkName, gp)     -- §230.2 带攻击编号（同一招的后续段不再数）
    if gp then GPD.log("§432 我的第 #%d 招被对方拳挡四方挡住（%s，替身动作 %s）→ %s", r.atk or -1, RES_NAME[kind] or kind,
        tostring(montageOf(puppet())), fire and "我直接吃精防硬直（不数连续）" or "精防硬直没开 / 我还在硬直里") end
    -- §104 先和接触时的预测对账：pr.skip = 预测对了、替身已经在播（不重播）；pr.seek = 纠正时从第几秒播起（追帧）
    local pr = PRED.onResult(r, kind, tn)
    if kind == "parry" or kind == "block" then
        -- 我屏幕上代表对方的替身播格挡动作；只有连续第 3 次精防我才吃硬直，其余可以继续打
        -- §230.1 硬直动作按被精防的那一招的武器选（ST.p1Weapon 只认 5 个武器族，拿玉双环时还停在黑伤、播了单刀的 C_Failed）；认不出 = 通用 AM_Hun_Attack_Failed
        local me = fire and STG.start(p1, NET.lastMyAtk and weaponOfAbility(NET.lastMyAtk), tn, stgSec, myAtkName) or "继续攻击"     -- §161 / §228 硬直期间关输入
        local pupTxt
        if pr.skip then
            pupTxt = "替身已经预播了格挡 " .. tostring(pr.m) .. "（预测对了）"
        else
            -- §104 优先级：对方已经出了下一招（替身在出招）/ 受击 / 破防时不播格挡——格挡动作会盖掉出招动作，招却还挂着
            local busy = PRED.busy(puppet(), tn)
            if busy then
                pupTxt = "替身" .. busy .. "，不播格挡"
            elseif NET.rai then                                  -- §456 本地 AI / 木桩：按替身武器播精防 / 普防动作
                local okPup, an = DEFANIM.play(puppet(), kind)
                pupTxt = string.format("替身格挡 %s（%s%s）", tostring(an), okPup and "已播" or "失败",
                    okPup and PRED.seek(puppet(), pr.seek) or "")
            else
                NET.defIdx = (NET.defIdx or 0) % #DEFLECT_ANIMS + 1
                local okPup = playNamed(puppet(), DEFLECT_ANIMS[NET.defIdx])
                pupTxt = string.format("替身格挡 %s（%s%s）", DEFLECT_ANIMS[NET.defIdx], okPup and "已播" or "失败",
                    okPup and PRED.seek(puppet(), pr.seek) or "")
            end
        end
        if kind == "block" and TRAINCTX and TRAINCTX.blockChi then
            local okB, msgB = pcall(TRAINCTX.blockChi, puppet(), tn)       -- §456 木桩普防扣杀气（游戏自己没扣时）
            if msgB then pupTxt = pupTxt .. "；" .. (okB and msgB or ("木桩扣杀气出错 " .. tostring(msgB))) end
        end
        out("◆ 你的第 #%d 招被对方%s%s → 你%s，%s", r.atk, RES_NAME[kind],
            kind == "parry" and string.format("（连续第 %d 次）", n) or "", me, pupTxt)
    elseif r.kind == "hit" and NET.lastHrAt and tn - NET.lastHrAt < 0.6 then
        -- v0.17.11：对方的受击状态（hr=）已经同步到替身，用它，不再播固定的中等受击
        out("◆ 你的第 #%d 招命中对方 -%.0f → 替身受击按对方状态 %s", r.atk, r.v, tostring(NET.lastHrTag))
    elseif r.kind == "hit" then
        -- v0.23.1 攻击优先（用户 2026-11-04）：替身正在出招时不播受击。受击动画盖住出招动画，招式本身却没停，
        -- 22:44:16 替身"在受击里"一刀砍中玩家。对方真被打断的话，对方游戏会发 hr=，在那里停招（见下面 hr 段）
        local busy = puppetAttacking(puppet())
        if busy then
            out("◆ 你的第 #%d 招命中对方 -%.0f → 替身正在出招 %s，不播受击（攻击优先）", r.atk, r.v, busy)
        elseif NET.rdummy and AISYNC and AISYNC.inBreak and AISYNC.inBreak(puppet()) then
            out("◆ 你的第 #%d 招命中木桩 -%.0f → 木桩格挡被破、在播破防动作，不播受击", r.atk, r.v)     -- 别拿受击盖掉破防
        elseif pr.skip then
            out("◆ 你的第 #%d 招命中对方 -%.0f → 替身已经在播本机受击 %s（预测对了）", r.atk, r.v, tostring(pr.m))
        elseif NET.rai and LO.isKnockMontage(montageOf(puppet())) then
            out("◆ 你的第 #%d 招命中本地 AI -%.0f → AI 正在播本机游戏的击飞 / 倒地 / 破防（%s），照原版，不播普通受击", r.atk, r.v, montageOf(puppet()))
        else
            NET.hitSide = NET.hitSide == "R" and "L" or "R"
            local hn = hitNameFor(ST.pupWeapon, NET.hitSide)
            local okH = playNamed(puppet(), hn)
            out("◆ 你的第 #%d 招命中对方 -%.0f → 替身受击 %s（%s%s）", r.atk, r.v, tostring(hn),
                okH and "已播" or "失败", okH and PRED.seek(puppet(), pr.seek) or "")
        end
        LO.zmHeal(p1, r.atk, r.v)
    else
        out("◆ 你的第 #%d 招落空%s%s", r.atk, pr.note or "", TOUCH.missNote(r.atk))     -- §357 落空时离替身多远；§385 真人 1v1 也记、带招名 / 最近那一刻
    end
    NET.applied[r.kind] = (NET.applied[r.kind] or 0) + 1
end

return JUDGE_WIN, RES_NAME, isAttackAbility, DEFLECT_ANIMS, firstExisting, playNamed, puppetAttacking, suppressLocalReact, staggerNameFor, addResult, openJudge, netJudge, applyRemoteResult, finishDeflect
end
