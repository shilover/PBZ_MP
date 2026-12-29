-- base_aiload.lua —— 从 main.lua 原样搬出来的一段：§114 AI 装备页 + 排位 / 房间设置等面板页（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ST, NET, MATCH, out, getP1, now, FN, fileWrite = P__.ST, P__.NET, P__.MATCH, P__.out, P__.getP1, P__.now, P__.FN, P__.fileWrite
local LANG, T, COL_LABEL, COL_GREEN, COL_ORANGE, sessionRole, MAPGO, UI = P__.LANG, P__.T, P__.COL_LABEL, P__.COL_GREEN, P__.COL_ORANGE, P__.sessionRole, P__.MAPGO, P__.UI
local NETUI, NETUI_QUICK, netModeName, clipText, netuiCmd, GUI, editStart, joinItem = P__.NETUI, P__.NETUI_QUICK, P__.netModeName, P__.clipText, P__.netuiCmd, P__.GUI, P__.editStart, P__.joinItem
local netuiFlash, netuiTargets, perPage, roomOpen, roomPages = P__.netuiFlash, P__.netuiTargets, P__.perPage, P__.roomOpen, P__.roomPages
local G = P__.G
-- ---- §114 AI 装备页（NETUI.page = "aiload"）和选择页（"aipick"）。设置存在联机程序（netcfg.txt 的 aiw= / aie= / aio= / aimed= / aiacc=），
-- 面板只发 cmd=aiload、按 lobby.txt 回报的值标出当前选的是哪个；AI 自己在 lobby/LocalAi.cs 里按这些值出招 / 发包。
-- AIL 是全局（主代码块 local 满 200 个，同 LAT）。名字来自游戏文本（_tools/catalog），路径来自游戏资源目录（utoc）。
AIL = { HUN = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/", EDGE = "/PBZCombatAsset/ActorData/Players/Hun/ShaqiWeapon/", PER_PAGE = 12 }
-- 武器：{ 招式族（GA_Hun_<族>_*）, 资源（目录/文件）, 中文, 英文 }。族和资源名不一定一样（如 斩马刀 = ZhanMa / ZhanMaBlade/Weapon_Hun_ZhanMaBlade）
AIL.WEAPONS = {     -- 12-06（用户"全部武器补全，包括木制黑伤"）：补木制黑伤、痴者残剑（醉剑）、玉双环（淬炼）；配置路径按原版武器表 WeaponConfig / 淬炼 WeaponConfig
    { "Double", "Double/Weapon_Hun_JueYing", "黑伤双刃（绝影）", "SANGUINE TWIN (JUEYING)" },
    { "Double", "Double/Weapon_Hun_Double", "黑伤双刃", "SANGUINE TWIN" },
    { "Tang", "Tang/Weapon_Hun_Tang", "黑伤", "SANGUINE" },
    { "HeiMoShang", "HeiMoShang/Weapon_Hun_HeiMoShang", "黑魔伤", "INFERNAL ROUGE" },
    { "Long", "Long/Weapon_Hun_Long", "长形黑伤", "SANGUINE REACH" },
    { "ChiRen", "Long/Weapon_Hun_ChiRen", "炽刃", "BLAZING EDGE" },
    { "Iron", "Iron/Weapon_Hun_Iron", "残钢刃", "JAGGED STEEL" },
    { "GuiTouBlade", "GuiTouBlade/Weapon_Hun_GuiTouBlade", "红妆鬼斩", "SCARLET WRAITHBLADE" },
    { "ChiZheCanJian", "ChiZheCanJian/Weapon_Hun_ChiZheCanJian", "痴者残剑", "THE FANATIC'S BROKEN BLADE" },
    { "ChiZheCanJian", "ChiZheCanJian/Weapon_Hun_ChiZheZuiJian", "痴者残剑（醉剑）", "THE FANATIC'S BROKEN BLADE (DRUNKEN)" },
    { "ZhanMa", "ZhanMaBlade/Weapon_Hun_ZhanMaBlade", "亡命斩马刀", "OUTLAW WARBLADE" },
    { "SnakeDual", "SnakeDual/Weapon_Hun_SnakeDual", "白蟒赤练", "WHITE SERPENT & CRIMSON VIPER" },
    { "BronzeSword", "BronzeSword/Weapon_Hun_TianXuanQingTongJian", "天玄青铜剑", "TIANXUAN BRONZE SWORD" },
    { "DualHook", "DualHook/Weapon_Hun_DualHook", "别离残钩", "PARTING HOOKS" },
    { "ShuangYue", "ShuangYue/Weapon_Hun_ShuangYue", "天煞双钺", "SUNDERING DUAL AXES" },
    { "PoJun", "PoJun/Weapon_Hun_PoJun", "破军", "ARMYBREAKER" },
    { "SlitheringSword", "SlitheringSword/Weapon_Hun_SlitheringSword", "灵蛇软剑", "SOFT SNAKE SWORD" },
    { "FengLeiJian", "BaiShanFengLeiJian/Weapon_Hun_BaiShanFengLeiJian", "白山风雷剑", "BAISHAN STORMSWORDS" },
    { "Horizontal", "Horizontal/Weapon_Hun_Horizontal", "荡寇凶刃", "JUGGERNAUT" },
    { "Jade", "JadeDualChakram/Weapon_Hun_JadeDual", "玉双环", "SEAMLESS DEATH" },
    { "Jade", "JadeDualChakram/Weapon_Hun_JadeDual_Evaluation", "玉双环（淬炼）", "SEAMLESS DEATH (TEMPERED)" },
    { "YuuBlade", "YuuBlade/Weapon_Hun_YuuBlade", "妖锯", "FIEND SAWS" },
    { "Jigsaw", "JigSaw/Weapon_Hun_Jigsaw", "断肢锯", "BONESAW" },
    { "YanYueDao", "YanYueDao/Weapon_Hun_YanYueDao", "偃月刀", "CRESCENT BLADE" },
    { "Chaos", "ChaosBlade/Weapon_Hun_CiGuHunDunJian", "刺骨混沌", "FREEZING CHAOS" },
    { "BaiYing", "BaiYing/Weapon_Hun_BaiYing", "白影", "WHITESHADOW" },
    { "XieShan", "XieShan/Weapon_Hun_XieShan", "圣母邪扇", "THE LADY'S FAN" },
    { "ZiMingJian", "ZiMingJian/Weapon_Hun_ZiMingJian", "紫冥剑", "AUREATE" },
    { "LuanYing", "LuanYing/Weapon_Hun_LuanYing_Evolution", "乱莺剑", "WILD ORIOLE SWORD" },
    { "WoodenSword", "WoodenSword/Weapon_Hun_WoodenSword", "木制黑伤", "WOODEN SANGUINE" },
}
-- 影之武装：{ 资源（目录/文件）, 中文, 英文 }（目录名 = 技能所在的 ShachiAbility/<目录>，AI 按它列招）
AIL.EDGES = {
    { "BrutalAxe/Weapon_BrutalAxe", "巨凶斧", "DREAD AXE" }, { "UnnamedBow/Weapon_UnnamedBow", "羽弓", "FEATHER BOW" },
    { "ShachiHook/Weapon_ShachiHook", "追命锁镰", "HUNTER'S CHAIN SICKLE" }, { "MiaoShouFeiDao/Weapon_MiaoShouFeiDao", "妙手飞刀", "FLYING DAGGER" },
    { "TieKuangQuanTao/Weapon_TieKuangQuanTao", "铁拳套", "IRON GAUNTLETS" }, { "ZhuoBiDun/Weapon_ZhuoBiDun", "拙壁盾", "BASTION" },
    { "KuYeSiZhuChuan/Weapon_KuYeSiZhuChuan", "苦叶寺珠串", "KUYE TEMPLE PRAYER BEADS" }, { "CaoOuSiXian/Weapon_CaoOuSiXian", "操偶铃铛", "PUPPETEER'S BELL" },
    { "Lute/Weapon_Lute", "催心琵琶", "HEARTREND PIPA" }, { "HuoLiuXing/Weapon_HuoLiuXing", "火流星", "BLAZE" },
    { "LionHead/Weapon_LionHead", "烈焰狮头", "FLAMING MANE" }, { "XuKongHuaShan/Weapon_XuKongHuaShan", "虚空华扇", "INANIS' RADIANT FAN" },
    { "JinGua/Weapon_JinGua", "长柄金瓜", "BASHPOLE" }, { "JianKeZhaoJiLing/Weapon_JianKeZhaoJiLing", "剑客召集令", "SWORDSMAN'S SUMMON" },
    { "DuYanBow/Weapon_DuYan_Bow", "独眼弓", "ONE-EYED BOW" }, { "YouLongCha/Weapon_YouLongCha", "游龙叉", "LOONG TRIDENT" },
    { "YouLongHead/Weapon_YouLongHead", "游龙头", "YOU LOONG'S DELUGE" }, { "HuangJinHuoChong/Weapon_HuangJinHuoChong", "黄金火铳", "GOLDBLAZE" },
    { "MoJian/Weapon_Mojian", "墨血无痕", "INK CUT" }, { "TanLang/Weapon_TanLang", "贪狼", "WOLFJAW" },
    { "XueDiZi/Weapon_XueDiZi", "血滴子", "FLYING GUILLOTINE" }, { "ThunderSpear/Weapon_ThunderSpear", "雷霆枪", "THUNDER SPEAR" },
    { "TigerCannon/Weapon_TigerCannon", "虎炮", "TIGER CANNON" }, { "NiTouChe/Weapon_NiTouChe", "泥头车", "WAR WAGON" },
}
-- 皮肤：{ 外观表行名, 中文, 英文 }（§109.1）
AIL.OUTFITS = {
    { "Hun_OutFit_Default", "黑伤（逃亡）", "SANGUINE (FUGITIVE)" }, { "Hun_OutFit_Climax", "黑伤", "SANGUINE" },
    { "Hun_OutFit_MoTian", "传承", "LEGACY" }, { "Hun_OutFit_YaYu", "武林传说", "WULIN LEGEND" },
    { "Hun_OutFit_FengXue", "风雪", "SNOWSTORM" }, { "Hun_OutFit_ZhuiMing", "追命", "ZHUIMING" },
    { "Hun_OutFit_GuYou", "故友", "OLD FRIEND" }, { "Hun_OutFit_JiGuanMoQu", "机械魔躯", "MECHANICAL BODY" },
}
-- 饰品：{ 值, 中文, 英文 }。11-26 AI 木桩 V2（用户"可携带饰品补全"）：正式能拿到的 66 件全列（名字同 ACC.NAME / catalog）。
-- 值：挂技能的（29 件）= 精炼满级那一档的技能类名（以前那 20 件的值没变，旧的 netcfg aiacc= 照认）；
-- 纯加属性的（37 件）= 满级那一档的效果短名 GE_Accessory_<名>_LvN，替身同步时按效果挂上（LO.syncPas）。
-- 注意：替身的攻击侧属性每 2 秒按 att= 重写（AI 照抄你的），所以加攻击那部分会被盖掉；防御 / 抗性 / 血量等照常生效。
-- 喝药类（香薰药盒等）AI 的喝药是联机程序模拟的，挂上了也触发不了；慈母护符（§60 曾让真人替身死不掉）AI 血量由联机程序管
AIL.ACCS = {
    { "GA_Accessory_ActHit_Lv2_C", "影动猎杀仪", "HUNTER'S INSIGHT" },
    { "GA_Accessory_AnimMovement_Lv2_C", "舞扇", "DANCE FAN" },
    { "GE_Accessory_Attack_Lv2", "筋力绑带", "BATTLE WRAPS" },
    { "GA_Accessory_BigHit_Lv2_C", "绝望护符", "TALISMAN OF DESPAIR" },
    { "BP_GA_Accessory_Bleed_Lv2_C", "雪与血", "SNOW AND BLOOD" },
    { "GA_Accessory_BreakAttack_Lv2_C", "追杀令", "TOKEN OF PURSUIT" },
    { "GA_Accessory_BreakDrink_Lv2_C", "静心小葫芦", "CALMING GOURD" },
    { "GE_Accessory_BreakRecover_Lv2", "沉香念珠", "AGARWOOD PRAYER BEADS" },
    { "GA_Accessory_BreakRegen_Lv2_C", "慈母护符", "MOTHER'S TALISMAN" },
    { "GE_Accessory_BreakShield_Lv2", "破盾符", "SHIELDBREAKER TALISMAN" },
    { "GA_Accessory_Chaos_Lv3_C", "混沌狂戒", "CHAOS RING" },
    { "BP_GA_Accessory_Combo_Passive_Lv3_C", "碧血云天", "CRIMSON RESOLVE" },
    { "GE_Accessory_Control_Lv2", "细线球", "FINE THREAD" },
    { "GA_Accessory_Counter_Lv2_C", "反击护腕", "COUNTERSTRIKE BRACERS" },
    { "GE_Accessory_Deflect_Lv2", "神机指环", "SHENJI'S RING" },
    { "GE_Accessory_Double_Lv2", "妙手连环", "QUICK HAND PAIR" },
    { "GA_Accessory_Drink_Lv2_C", "香薰药盒", "MEDICINE CASE" },
    { "GA_Accessory_DrinkCost_Lv2_C", "深宅药罐", "MANOR MEDICINE POT" },
    { "BP_GA_Accessory_Electrified_Passive_C", "月雷华灯", "THUNDERMOON LANTERN" },
    { "GA_Accessory_ElementRegen_Lv3_C", "灭法拂尘丝", "ACOLYTE WHISK" },
    { "GE_Accessory_Elemental_Lv2", "羽扇残羽", "FEATHER FAN PLUME" },
    { "BP_GA_Accessory_EvadePhantom_Passive_Lv2_C", "影魅面具", "WRAITH MASK" },
    { "GA_Accessory_Execution_Lv2_C", "万杀巧锁", "DEATHLOCK" },
    { "GA_Accessory_ExecutionSwitchCool_Lv2_C", "刽子手头巾", "EXECUTIONER'S HEADSCARF" },
    { "GE_Accessory_Frost_Lv2", "灭法冰棱", "ACOLYTE ICICLE" },
    { "GE_Accessory_Health_Lv2", "珍玩妖织", "JEWEL'S KNOT" },
    { "GE_Accessory_HealthResistance_Lv3", "古甲残片", "ANCIENT ARMOR FRAGMENT" },
    { "GE_Accessory_HeavyAttackCost_Lv2", "正气凌然", "LINGRAN'S PENDANT" },
    { "GE_Accessory_HeavyAttackDamage_Lv2", "残破容器", "BROKEN VESSEL" },
    { "GE_Accessory_HeavyAttackShachi_Lv2", "独孤绝印", "SEAL OF DUGU" },
    { "BP_GA_Accessory_Ignite_Passive_C", "瑞狮火球", "AUSPICIOUS LION FIREBALL" },
    { "GE_Accessory_Long_Lv2", "妙手千钧", "QUICK HAND MIGHT" },
    { "GE_Accessory_Loot_Lv2", "聚宝盆", "TREASURE BASIN" },
    { "GE_Accessory_LowHealth_Lv2", "绝地求生令", "DESPERATE STAND" },
    { "GE_Accessory_LowShachi_Lv2", "同心双鱼佩", "TWIN FISH PENDANT" },
    { "GE_Accessory_MagicWeapon_Lv3", "百相傩面", "NUO MASK" },
    { "BP_GA_Accessory_MartialWeapon_FreeShachi_Passive_Lv3_C", "粗糙煌心", "CRUDE RADIANT HEART" },
    { "GE_Accessory_PerfectFrame_Lv3", "浑源经脉仪", "REFLEX DEVICE" },
    { "GA_Accessory_Poison_Lv2_C", "猛毒袋", "VENOM POUCH" },
    { "GE_Accessory_PoisonRegen_Lv2", "活木符", "LIVINGWOOD TALISMAN" },
    { "GE_Accessory_PowerWeapon_Lv3", "力士神像", "GUARDIAN IDOL" },
    { "GA_Accessory_RandomDrink_Lv3_C", "开光玉佩", "BLESSED JADE PENDANT" },
    { "GA_Accessory_Ranged_Lv2_C", "神射之眼", "SHARPSHOOTER'S EYE" },
    { "BP_GA_Accessory_RangedWeapon_Passive_C", "无相神镜", "FORMLESS DIVINE MIRROR" },
    { "GE_Accessory_ResistBleed_Lv2", "凝血符", "CONGEAL TALISMAN" },
    { "GE_Accessory_ResistFire_Lv2", "辟火符", "FLAMEWARD" },
    { "GE_Accessory_ResistIce_Lv2", "防冰符", "FROSTWARD" },
    { "GE_Accessory_ResistNonBreak_Lv2", "坚岩护腕", "BOULDERGUARD" },
    { "GE_Accessory_ResistPoison_Lv2", "食物防腐罐", "PRESERVATION JAR" },
    { "GA_Accessory_ResistRanged_Lv2_C", "避箭护符", "ARROWWARD" },
    { "GE_Accessory_ResistThunder_Lv2", "避雷符", "THUNDERWARD" },
    { "GA_Accessory_Rider_Lv2_C", "斩骑符", "CAVALRYBANE" },
    { "GE_Accessory_Shachi_Lv2", "弦音护符", "RESONANCE TALISMAN" },
    { "GE_Accessory_ShachiAttack_Lv2", "白山密令", "BAISHAN WRIT" },
    { "GE_Accessory_ShachiCool_Lv2", "胭脂盒", "ROUGE BOX" },
    { "GE_Accessory_ShachiRegen_Lv2", "杀气头巾", "SHA-CHI HEADSCARF" },
    { "GA_Accessory_ShachiWeapon_Lv3_C", "暗源方块", "REMNANT SPARK CUBE" },
    { "GE_Accessory_SpiritShadow_Lv3", "暗源小笼", "REMNANT SPARK CAGE" },
    { "GE_Accessory_Stance_Lv3", "机簧护心镜", "BRASS CHEST GUARD" },
    { "GE_Accessory_Stealth_Lv2", "屏息绑带", "SILENT WRAP" },
    { "GE_Accessory_SummonDuration_Lv2", "人偶木心", "A PUPPET'S WOODEN HEART" },
    { "GA_Accessory_SwitchEndure_Passive_C", "神奇刀鞘", "MIRACULOUS SCABBARD" },
    { "GE_Accessory_Tang_Lv2", "妙手在握", "QUICK HAND PENDANT" },
    { "GA_Accessory_TimerEndure_Lv2_C", "百战魔躯", "BATTLEFORGED" },
    { "GA_Accessory_UltimateBreak_Lv2_C", "绝技护符", "ULTIMATE TALISMAN" },
    { "GE_Accessory_UltimateCharge_Lv3", "无名大师的扳指", "NAMELESS THUMB RING" },
}
AIL.ACC_SLOTS, AIL.MAX_MED = 4, 10

function AIL.wPath(w) return AIL.HUN .. w[2] .. "." .. w[2]:match("[^/]+$") end      -- lobby.txt 的 aiw=（族在 aiwf=）
function AIL.eWire(e) return AIL.EDGE .. e[1] .. "." .. e[1]:match("[^/]+$") end
function AIL.accList(lb)       -- 当前自选的饰品（nil = 照抄你的）
    local v = lb.aiacc or "-"
    if v == "-" then return nil end
    local l = {}
    for a in v:gmatch("[^,]+") do l[#l + 1] = a end
    return l
end
-- 按回报的值找名字；找不到（表里没有 / 联机程序是旧版）显示原值
function AIL.nameOf(kind, lb, v)
    if kind == "w" then
        for _, w in ipairs(AIL.WEAPONS) do if AIL.wPath(w) == v then return T(w[3], w[4]) end end
        return v ~= "" and (v:match("([^/.]+)$") or v) or "?"
    end
    local list = kind == "e" and AIL.EDGES or kind == "o" and AIL.OUTFITS or AIL.ACCS
    for _, x in ipairs(list) do
        if (kind == "e" and AIL.eWire(x) or x[1]) == v then return T(x[2], x[3]) end
    end
    return v
end
-- 选择页的选项：{ 值, 显示名 }
function AIL.options(kind)
    local o = {}
    if kind == "w" then
        for _, w in ipairs(AIL.WEAPONS) do o[#o + 1] = { AIL.wPath(w), T(w[3], w[4]) } end
    elseif kind == "e" then
        o[1] = { "", T("与你相同", "SAME AS YOURS") }
        for _, e in ipairs(AIL.EDGES) do o[#o + 1] = { AIL.eWire(e), T(e[2], e[3]) } end
    elseif kind == "o" then
        o[1] = { "", T("与你相同", "SAME AS YOURS") }
        for _, x in ipairs(AIL.OUTFITS) do o[#o + 1] = { x[1], T(x[2], x[3]) } end
    else
        o[1] = { "", T("（空）", "(EMPTY)") }
        for _, x in ipairs(AIL.ACCS) do o[#o + 1] = { x[1], T(x[2], x[3]) } end
    end
    return o
end
function AIL.current(kind, lb)
    if kind == "w" then return lb.aiw or "" elseif kind == "e" then return lb.aie or "" elseif kind == "o" then return lb.aio or "" end
    local l = AIL.accList(lb) or {}
    return l[tonumber(kind:sub(2)) or 1] or ""
end
function AIL.choose(kind, lb, v)
    if kind == "w" then
        for _, w in ipairs(AIL.WEAPONS) do
            if AIL.wPath(w) == v then netuiCmd("aiload", "w=" .. w[1] .. "|" .. v .. "\n") end     -- cmd.txt 里是 <族>|<路径>
        end
    elseif kind == "e" then netuiCmd("aiload", "e=" .. v .. "\n")
    elseif kind == "o" then netuiCmd("aiload", "o=" .. v .. "\n")
    else
        local l, slot = AIL.accList(lb) or {}, tonumber(kind:sub(2)) or 1
        local out_ = {}
        for i = 1, AIL.ACC_SLOTS do
            local a = (i == slot) and v or (l[i] or "")
            if a ~= "" then
                local dup = false
                for _, b in ipairs(out_) do if b == a then dup = true end end
                if not dup then out_[#out_ + 1] = a end
            end
        end
        netuiCmd("aiload", "acc=" .. table.concat(out_, ",") .. "\n")
    end
end

function NETUI.aiLoadItems(lb, items, toPage)
    local function toPick(kind) return function() NETUI.aiPick, NETUI.aiPickPage = kind, nil; NETUI.page = "aipick"; NETUI.sel = 1 end end
    items[#items + 1] = { label = T("武器：", "WEAPON: ") .. AIL.nameOf("w", lb, lb.aiw or ""), act = toPick("w") }
    items[#items + 1] = { label = T("影之武装：", "PHANTOM EDGE: ") .. ((lb.aie or "") == "" and T("与你相同", "SAME AS YOURS") or AIL.nameOf("e", lb, lb.aie)), act = toPick("e") }
    items[#items + 1] = { label = T("皮肤：", "OUTFIT: ") .. ((lb.aio or "") == "" and T("与你相同", "SAME AS YOURS") or AIL.nameOf("o", lb, lb.aio)), act = toPick("o") }
    local med = tonumber(lb.aimed) or 0
    items[#items + 1] = { label = T("用药：", "POTIONS: ") .. (med == 0 and T("禁用", "NONE") or string.format(T("每回合 %d 次", "%d PER ROUND"), med)),
                          act = function() netuiCmd("aiload", "med=" .. ((med + 1) % (AIL.MAX_MED + 1)) .. "\n") end }
    local acc = AIL.accList(lb)
    items[#items + 1] = { label = T("饰品：", "ACCESSORIES: ") .. (acc and T("自选", "CUSTOM") or T("与你相同", "SAME AS YOURS")),
                          act = function() netuiCmd("aiload", "acc=" .. (acc and "-" or "") .. "\n") end }
    if acc then
        for i = 1, AIL.ACC_SLOTS do
            local a = acc[i]
            items[#items + 1] = { label = string.format(T("  饰品 %d：", "  SLOT %d: "), i) .. (a and AIL.nameOf("a", lb, a) or T("（空）", "(EMPTY)")), act = toPick("a" .. i) }
        end
    end
    items[#items + 1] = { label = T("（下一招生效；生命低于四成时用药）",
                                    "(APPLIES MID-FIGHT; DRINKS UNDER 40% HP; NOT WHEN POTIONS ARE OFF)") }
    items[#items + 1] = { label = T("返回", "BACK"), act = toPage("training") }     -- 11-26 V2：AI 装备从"AI 训练设置"进
end

function NETUI.aiPickItems(lb, items, toPage)
    local kind = NETUI.aiPick or "w"
    local opts, cur = AIL.options(kind), AIL.current(kind, lb)
    local pages = math.max(1, math.ceil(#opts / AIL.PER_PAGE))
    if not NETUI.aiPickPage then         -- 第一次打开：翻到当前选的那一页
        NETUI.aiPickPage = 1
        for i, o in ipairs(opts) do if o[1] == cur then NETUI.aiPickPage = math.ceil(i / AIL.PER_PAGE) end end
    end
    NETUI.aiPickPage = math.min(math.max(NETUI.aiPickPage, 1), pages)
    local from = (NETUI.aiPickPage - 1) * AIL.PER_PAGE
    for i = from + 1, math.min(from + AIL.PER_PAGE, #opts) do
        local o = opts[i]
        items[#items + 1] = { icon = AIL.iconOf and AIL.iconOf(kind, o[1]) or nil, pick = true, on = o[1] == cur, name = o[2], label = (o[1] == cur and "● " or "   ") .. o[2],
                              act = function() AIL.choose(kind, lb, o[1]); NETUI.page = "aiload"; NETUI.sel = 1 end }
    end
    if pages > 1 then
        items[#items + 1] = { label = string.format(T("下一页（%d / %d）", "NEXT PAGE (%d / %d)"), NETUI.aiPickPage, pages),
                              act = function() NETUI.aiPickPage = NETUI.aiPickPage % pages + 1; NETUI.sel = 1 end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), act = toPage("aiload") }
end

-- §171 房间设置的一项（用户 11-09"标准数值 / 武器平衡 / 饰品在最上，其他分类折叠，严格跟随挪到系统设置"）。
-- k = bar / bo / dm / ab / NET.FLAG_KEYS / NET.RES_KEYS 里的键；s.lbl(值) = 显示，s.cli() = 客机看到的（主机定的），
-- s.cfg() = 自己设的，s.click() = 换下一档，s.rk(规则) = 武林盟主服务器定的（noRk = 排位也按主机定）
local function roomSpec(k)
    local function onOff(on) return on and T("开", "ON") or T("关", "OFF") end
    if k == "bar" then      -- v0.25.0 对手血条档位（HANDOVER §73）
        local BARN = { [2] = T("生命 + 杀气", "HEALTH + SHACHI"), [1] = T("仅生命", "HEALTH ONLY"), [0] = T("不显示", "HIDDEN") }
        return { lbl = function(m) return T("对手血条：", "OPPONENT BAR: ") .. BARN[m] end, noRk = true,
                 cli = NET.barMode, cfg = function() return NET.barCfg end, who = T("对手血条由房主设定", "THE HOST DECIDES THE OPPONENT BAR"),
                 tail = T("（由房主设定，双方一致）", " (HOST SETS IT FOR BOTH)"),
                 click = function()
                     local m = (NET.barCfg + 2) % 3     -- 2 → 1 → 0 → 2
                     NET.barSet(m)
                     out("联机面板：对手血条设为 %d（%s）", m, BARN[m])
                 end }
    elseif k == "bo" then   -- v0.26.3 局数：3 → 5 → 7 → 9 → 3
        return { lbl = function(n) return string.format(T("局数：%d 局 %d 胜", "MATCH: BEST OF %d"), n, NET.toWin(n)) end,
                 cli = NET.bestOf, cfg = function() return NET.boCfg end, rk = function(r) return r.bo end,
                 who = T("局数由房主设定", "THE HOST DECIDES THE MATCH LENGTH"),
                 click = function()
                     local n = NET.boNext(NET.boCfg)
                     NET.boSet(n)
                     out("联机面板：局数设为 %d 局（先赢 %d 回合）", n, NET.toWin(n))
                 end }
    elseif k == "dm" then   -- §86 伤害倍率：10 → 20 → 30 → 40 → 50 → 75 → 100 → 150 → 200 → 300 → 10
        return { lbl = function(n) return string.format(T("伤害倍率：%d%%", "DAMAGE: %d%%"), n) end,
                 cli = NET.dmgPct, cfg = function() return NET.dmCfg end, rk = function(r) return r.dm end,
                 who = T("伤害倍率由房主设定", "THE HOST DECIDES THE DAMAGE"),
                 click = function()
                     local n = NET.dmNext(NET.dmCfg)
                     NET.dmSet(n)
                     out("联机面板：伤害倍率设为 %d%%", n)
                 end }
    elseif k == "ab" then   -- §87 全部可格挡
        return { lbl = function(on) return T("全部可格挡：", "ALL MOVES BLOCKABLE: ") .. onOff(on) end,
                 cli = NET.allBlock, cfg = function() return NET.abCfg == 1 end, rk = function(r) return r.ab == 1 end,
                 who = T("全部可格挡由房主设定", "THE HOST DECIDES THIS RULE"),
                 click = function()
                     local n = 1 - NET.abCfg
                     NET.abSet(n)
                     out("联机面板：全部可格挡设为%s", n == 1 and "开" or "关")
                 end }
    elseif NET.FLAG_NAME[k] then    -- §105.3 红蓝光反击 / §106.5 武器平衡 / §108 血瓶 / §128.2 严格跟随 / §144 标准数值
        if NET.FLAG_LOCKED[k] then return nil end      -- §144.1 锁住的不显示
        local nm = NET.FLAG_NAME[k]
        return { lbl = function(on) return T(nm[1] .. "：", nm[2] .. ": ") .. onOff(on) end,
                 cli = function() return NET.flag(k) end, cfg = function() return NET.flagCfg[k] == 1 end,
                 rk = function(r) if NET.FLAG_RKFIX[k] then return NET.FLAG_RKFIX[k] == 1 end return r[k] == 1 end,   -- §181 cs 武林盟主固定开
                 who = T(nm[1] .. "由房主设定", "THE HOST DECIDES THIS RULE"),
                 click = function()
                     local n = 1 - NET.flagCfg[k]
                     NET.flagSet(k, n)
                     out("联机面板：%s设为%s", nm[1], n == 1 and "开" or "关")
                 end }
    elseif NET.RES_NAME[k] then     -- §113 开局精纯杀气 / 暗源、§113.2 每场 / 每局、§113.4 获取倍率、§170.1 饰品：点一下下一档
        local nm = NET.RES_NAME[k]
        return { lbl = function(n) local tx = NET.resText(k, n); return T(nm[1] .. "：", nm[2] .. ": ") .. T(tx[1], tx[2]) end,
                 cli = function() return NET.resOf(k) end, cfg = function() return NET.resCfg[k] end,
                 rk = function(r) if r[k] ~= nil then return r[k] end return NET.RES_DEF[k] end,
                 who = T(nm[1] .. "由房主设定", "THE HOST DECIDES THIS RULE"),
                 click = function()
                     local n = NET.resNext(k, NET.resCfg[k])
                     NET.resSet(k, n)
                     out("联机面板：%s设为 %s", nm[1], NET.resText(k, n)[1])
                 end }
    elseif k == "accban" then       -- §176 禁用饰品：点进勾选页（客机 / 武林盟主也能进去看，只是改不了）
        local function banPage() NETUI.page, NETUI.sel = "accban", 1 end
        return { lbl = function(v) return T("禁用饰品：", "BANNED ACCESSORIES: ") .. clipText(T(ACC.banText(v, 1), ACC.banText(v, 2)), 18) .. " >" end,
                 cli = NET.accBanOf, cfg = function() return NET.accBanCfg end, rk = function(r) return (r and r.accban and NET.accBanNorm(r.accban)) or NET.accBanDefNow() end,
                 who = T("禁用饰品由房主设定", "THE HOST DECIDES THIS RULE"), click = banPage, view = banPage }
    elseif WBAN.LIST[k] then        -- §180 禁用武器 / 影之武装：同禁用饰品，点进勾选页
        local kn = WBAN.KIND_NAME[k]
        local function banPage() NETUI.page, NETUI.sel = k, 1 end
        return { lbl = function(v) return T("禁用" .. kn[1] .. "：", "BANNED " .. kn[2] .. "S: ") .. clipText(T(WBAN.text(k, v, 1), WBAN.text(k, v, 2)), 18) .. " >" end,
                 cli = function() return WBAN.of(k) end, cfg = function() return WBAN.cfg[k] end, rk = function(r) return r and r[k] and WBAN.norm(k, r[k]) or WBAN.DEF end,     -- 定死规则（排位）：服务器发了就按它，没发 = 不禁
                 who = T("禁用" .. kn[1] .. "由房主设定", "THE HOST DECIDES THIS RULE"), click = banPage, view = banPage }
    end
end
-- 一行：武林盟主 = 服务器定的（点了只提示）；客机只看主机定的；主机 / 没联机点一下换下一档。没有这项 / 排位规则还没到 = nil
function NETUI.roomItem(k, lb)
    local s = roomSpec(k)
    if not s then return nil end
    local it
    local lk = FMATCH.lockedBy()
    if lk and not s.noRk then     -- §110 定死规则的来源（排位）在生效：按它的值显示、不能改
        local rk = lk.rules()
        if not rk then return nil end
        it = { label = s.lbl(s.rk(rk)),
               act = s.view or function() netuiFlash(T(lk.fixedMsg[1], lk.fixedMsg[2]), COL_ORANGE) end }
    elseif NET.roomRules() and (lb.role == "client" or (MATCH.session and MATCH.session.matchhost == "1")) then
        it = { label = s.lbl(s.cli()) .. T("（解说设定）", " (CASTER)"),
               act = s.view or function() netuiFlash(T("规则由解说（房主）设定，不可更改", "RULES DECIDED BY CASTER (HOST)"), COL_ORANGE) end }
    elseif lb.role == "client" then
        it = { label = s.lbl(s.cli()) .. T("（房主设定）", " (HOST'S SETTING)"), act = s.view or function() netuiFlash(s.who) end }
    else
        it = { label = s.lbl(s.cfg()) .. (s.tail or T("（房主设定，下一局生效）", " (HOST, NEXT MATCH)")), act = s.click }
    end
    -- §463 和默认（盟主规则 = 默认；对手血条没进盟主规则，默认"血量 + 杀气"）不同 → 金色。定死规则生效时就是默认，不标
    if not lk then
        local okv, v = pcall(lb.role == "client" and s.cli or s.cfg)
        local okd, d = true, 2
        if s.rk then okd, d = pcall(s.rk, NET.RK_DEF) end
        if okv and okd and v ~= nil and d ~= nil and tostring(v) ~= tostring(d) then it.changed = true end
    end
    return it
end
-- §171 房间设置页：全部按类折叠（一次只展开一类，展开最多的一类也不超出面板行数）。
-- 11-18 用户"顶部这些（标准数值 / 武器平衡 / 饰品 / 生效饰品数量 / 禁用饰品 / 禁用武器 / 禁用影之武装）
-- 合并成一个叫'对局平衡设置'的分类里"：原来置顶的 7 项收进第一个折叠类
-- npos（严格跟随）11-23 起不在任何页显示（固定开）；没归类的新键自动进"其他"
NETUI.ROOM_TOP = {}
NETUI.ROOM_CATS = {
    -- 11-18 用户"房间设置里的几局几胜 / 对局时间移到旧版 1v1 分类里"：bo / tl 挪去最后一类；
    -- 对决的这两项在"玩法设置"页里改（同一个 NET.boCfg / NET.resCfg.tl，两边都是入口）
    { id = "balance", zh = "对局平衡设置", en = "MATCH BALANCE", keys = { "std", "bal", "acc", "accn", "accban", "wpnban", "edgeban" } },   -- §176 / §180
    { id = "match", zh = "对局", en = "MATCH", keys = { "dm", "bar" } },
    { id = "combat", zh = "战斗规则", en = "COMBAT", keys = { "dif", "ab", "ctr", "med", "dgc", "swk", "sycd", "stg", "stgm", "stgr", "pdsh", "pdshv" } },     -- §216 / §228 / §266 对局难度
    { id = "res", zh = "开局资源", en = "STARTING RESOURCES", keys = { "ult0", "ultx", "sp0", "resm" } },
    { id = "spec", zh = "1v1 对决", en = "1V1 DUEL", spec = true, keys = { "bo", "tl" } },   -- 11-18 局数 / 时限（12-25 改名：新版 1v1 对决用的就是这份，写成"旧版"会以为不生效）+ 观战排队（旧版房间才显示）
}
NETUI.ROOM_ELSEWHERE = { npos = true }
-- §176 禁用饰品勾选页（NETUI.page = "accban"）：66 件按 STD.ACCESSORIES 顺序，每页 NETUI.ACCBAN_PER 件。
-- 主机 / 没联机点一下勾上 / 去掉（存 rules.txt，下一局生效）；客机看主机的、武林盟主看固定默认名单，点了只提示
NETUI.ACCBAN_PER, NETUI.accBanPage = 10, 1      -- 标题 + 10 件 + 翻页 / 默认 / 返回 = 14 行（文字面板放得下）
function NETUI.accBanItems(lb, items, toPage)
    local lk = FMATCH.lockedBy()
    local ranked, client = lk ~= nil, lb.role == "client"     -- ranked = 定死规则的来源在生效（排位）
    local ro = ranked or client
    local cur = ACC.banSet(ro and NET.accBanOf() or NET.accBanCfg)
    local ids = STD.ACCESSORIES
    local pages = math.ceil(#ids / NETUI.ACCBAN_PER)
    NETUI.accBanPage = math.max(1, math.min(NETUI.accBanPage or 1, pages))
    local n = 0
    for _ in pairs(cur) do n = n + 1 end
    items[#items + 1] = { label = string.format(T("禁用饰品（勾选后在对局中失效；已禁用 %d 件）", "BANNED ACCESSORIES (CHECKED = NO EFFECT IN MATCHES; %d)"), n)
                                  .. (ranked and T(lk.fixedTag[1], lk.fixedTag[2]) or client and T("：房主设定", ": HOST'S SETTING") or T("：下一局生效", ": NEXT MATCH")),
                          col = COL_LABEL }
    local from = (NETUI.accBanPage - 1) * NETUI.ACCBAN_PER
    for i = from + 1, math.min(from + NETUI.ACCBAN_PER, #ids) do
        local id = ids[i]
        local nm = ACC.NAME[id] or { id, id }
        items[#items + 1] = { icon = { "accessory", id }, on = cur[id] and true or false, name = T(nm[1], nm[2]), label = (cur[id] and "[x] " or "[  ] ") .. T(nm[1], nm[2]),
                              act = function()
                                  if ranked then netuiFlash(T(lk.fixedMsg[1], lk.fixedMsg[2]), COL_ORANGE); return end
                                  if client then netuiFlash(T("禁用饰品由房主设定", "THE HOST DECIDES THIS RULE")); return end
                                  local l = {}
                                  for x in pairs(cur) do if x ~= id then l[#l + 1] = x end end
                                  if not cur[id] then l[#l + 1] = id end
                                  NET.accBanSet(table.concat(l, ","))
                                  out("联机面板：禁用饰品设为 %s", ACC.banText(NET.accBanCfg))
                              end }
    end
    items[#items + 1] = { label = string.format(T("下一页（%d / %d）", "NEXT PAGE (%d / %d)"), NETUI.accBanPage, pages),
                          act = function() NETUI.accBanPage = NETUI.accBanPage % pages + 1 end }
    if not ro then
        items[#items + 1] = { label = T("恢复默认（", "DEFAULT (") .. T(ACC.banText(NET.accBanDefNow(), 1), ACC.banText(NET.accBanDefNow(), 2)) .. T("）", ")"),
                              act = function() NET.accBanCfg = NET.accBanDefNow(); NET.rulesUnset("accban"); if NET.flagCfg then NET.flagCfg.accban = nil end; out("联机面板：禁用饰品恢复默认") end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), act = toPage("room") }
end
-- §180 禁用武器 / 影之武装勾选页（NETUI.page = "wpnban" / "edgeban"）：同 §176 禁用饰品那页，按 WBAN.LIST 顺序、每页 NETUI.ACCBAN_PER 件。
-- 默认 = 盟主规则的名单（WBAN.defNow）。勾上 = 装着它不能准备 / 开局（不换装）
NETUI.wbanPage = {}
function NETUI.wbanItems(kind, lb, items, toPage)
    local lk = FMATCH.lockedBy()
    local ranked, client = lk ~= nil, lb.role == "client"     -- ranked = 定死规则的来源在生效（排位）
    local ro = ranked or client
    local kn = WBAN.KIND_NAME[kind]
    local cur = {}
    for x in (ro and WBAN.of(kind) or WBAN.cfg[kind]):gmatch("[%w_]+") do cur[x] = true end
    local ids = WBAN.IDS[kind]
    local pages = math.ceil(#ids / NETUI.ACCBAN_PER)
    local pg = math.max(1, math.min(NETUI.wbanPage[kind] or 1, pages))
    NETUI.wbanPage[kind] = pg
    local n = 0
    for _ in pairs(cur) do n = n + 1 end
    items[#items + 1] = { label = string.format(T("禁用" .. kn[1] .. "（勾选后携带者无法开局；已禁用 %d 件）", "BANNED " .. kn[2] .. "S (CHECKED = CAN'T START WITH IT; %d)"), n)
                                  .. (ranked and T(lk.fixedTag[1], lk.fixedTag[2]) or client and T("：房主设定", ": HOST'S SETTING") or T("：下一局生效", ": NEXT MATCH")),
                          col = COL_LABEL }
    for i = (pg - 1) * NETUI.ACCBAN_PER + 1, math.min(pg * NETUI.ACCBAN_PER, #ids) do
        local id = ids[i]
        local nm = WBAN.NAME[kind .. ":" .. id] or { id, id }
        items[#items + 1] = { icon = { kind == "wpnban" and "weapon" or "phantom", id }, on = cur[id] and true or false, name = T(nm[1], nm[2]), label = (cur[id] and "[x] " or "[  ] ") .. T(nm[1], nm[2]),
                              act = function()
                                  if ranked then netuiFlash(T(lk.fixedMsg[1], lk.fixedMsg[2]), COL_ORANGE); return end
                                  if client then netuiFlash(T("禁用" .. kn[1] .. "由房主设定", "THE HOST DECIDES THIS RULE")); return end
                                  local l = {}
                                  for x in pairs(cur) do if x ~= id then l[#l + 1] = x end end
                                  if not cur[id] then l[#l + 1] = id end
                                  WBAN.set(kind, table.concat(l, ","))
                                  out("联机面板：禁用%s设为 %s", kn[1], WBAN.text(kind, WBAN.cfg[kind], 1))
                              end }
    end
    items[#items + 1] = { label = string.format(T("下一页（%d / %d）", "NEXT PAGE (%d / %d)"), pg, pages),
                          act = function() NETUI.wbanPage[kind] = (NETUI.wbanPage[kind] or 1) % pages + 1 end }
    if not ro then
        local def = WBAN.defNow(kind)
        items[#items + 1] = { label = T("恢复默认（", "DEFAULT (") .. clipText(T(WBAN.text(kind, def, 1), WBAN.text(kind, def, 2)), 36) .. T("）", ")"),
                              act = function() WBAN.cfg[kind] = def; NET.rulesUnset(kind); out("联机面板：禁用%s恢复默认（%s）", kn[1], WBAN.text(kind, def, 1)) end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), act = toPage("room") }
end
-- 11-16 用户"一键改成武林盟主模式的设置，直接加在任何房间设置中"：房间设置页"返回"上面一行，点两下（3 秒内）把本机房间设置整套写成盟主规则。
-- §408 NET.RK_PRESET 就是 NET.RK_RULES（base_dif.lua，唯一真源；= 排位服务端 RULES）；串里没写的键按 NET.RK_DEF。
-- 只写本机 rules.txt（和逐项点一样，下一局生效）；客机 / 定死规则生效时不显示
NET.RK_PRESET = NET.RK_RULES
function NET.rkPresetApply(lb)
    local src = NET.RK_PRESET
    local r = NET.rkParse(src)
    if not r then return false end
    if NET.boValid(r.bo) then NET.boSet(r.bo) end
    if NET.dmOk(r.dm) then NET.dmSet(r.dm) end
    if r.ab == 0 or r.ab == 1 then NET.abSet(r.ab) end
    for _, k in ipairs(NET.FLAG_KEYS) do
        if (r[k] == 0 or r[k] == 1) and not NET.FLAG_LOCKED[k] then NET.flagSet(k, r[k]) end
    end
    for _, k in ipairs(NET.RES_KEYS) do
        if r[k] ~= nil and NET.resValid(k, r[k]) then NET.resSet(k, r[k]) end
    end
    NET.accBanSet(r.accban or NET.accBanDefNow())
    WBAN.set("wpnban", r.wpnban or WBAN.DEF)
    WBAN.set("edgeban", r.edgeban or WBAN.DEF)
    out("联机面板：一键套用武林盟主规则：%s", src)
    return true
end
-- 0.34 最终方案 4：数值表不再自动下发，玩家点一下才向大厅服务器要（先二次确认）；显示本地缓存的哈希 / 时间和上次结果。
-- 11-18 用户"获取最新数值表的功能，移到一键套用盟主规则下面"：从系统设置 → 对局 挪到房间设置页底部（"一键套用武林盟主规则…"和"返回"之间）。
local function cfgFetchItems(lb, items)
    if not (CFG and CFG.SERVER_TABLE) then return end      -- 11-22 这个版本不用服务器下发的数值表：不显示获取按钮
    local ch, cat = (lb.cfgh or "") ~= "" and lb.cfgh or nil, tonumber(lb.cfgat) or 0
    items[#items + 1] = { label = T("服务器数值表：", "SERVER TABLE: ")
                              .. (ch and (ch .. (cat > 0 and ("  " .. os.date("%m-%d %H:%M", cat)) or "")) or T("无（使用模组内置数值）", "NONE (BUILT-IN)"))
                              .. T("  → 点击获取", "  → CLICK TO FETCH"),
                          act = function() CONSENT.ask("cfg_fetch", function() netuiCmd("cfgfetch") end) end }
    if (lb.cfgst or "") ~= "" then items[#items + 1] = { label = clipText(lb.cfgst, 44) } end
end
-- 11-18 用户"现在的房间设置里有些选项是旧版 1v1 专用的，重新整理一版分类"：联机省流三种玩法都用，单独"联机"分类。
-- 以前它在 pbz_spec 的"观战 / 排队"里，观战 mod 没装 / 旧版 1v1 之外容易被当成观战专用；现在由 base 自己写。
local function netRows(lb, items)
    local notHost = lb.role == "client" or lb.role == "spec"
    local val = notHost and lb.dzhost or lb.dz
    local state
    if lb.role == "spec" then
        state = (lb.dzact == "1") and T("开（省流传输中）", "ON (RECEIVING SAVED PACKETS)") or T("完整传输中", "RECEIVING FULL PACKETS")
    elseif val == "-1" then
        state = T("未知（房主版本过低，或尚未收到房主数据）", "UNKNOWN (OLD HOST OR NOT YET HEARD)")
    else
        state = (val ~= "0" and T("开", "ON") or T("关", "OFF"))
                .. (lb.role and lb.role ~= "" and lb.role ~= "none" and (lb.dzact == "1" and T("（当前：省流传输）", " (NOW: ON)") or T("（当前：完整传输）", " (NOW: FULL)")) or "")
    end
    local dzOn = val ~= "0"
    items[#items + 1] = { label = T("联机省流：", "SAVE BANDWIDTH: ") .. state
                                  .. (notHost and T("（房主设定）", " (HOST'S SETTING)") or T("（房主设定）", " (HOST)")),
                          act = function()
                              if notHost then netuiFlash(T("联机省流由房主设定", "THE HOST DECIDES THIS")); return end
                              netuiCmd("dz", "on=" .. (dzOn and "0" or "1") .. "\n")
                              out("联机面板：联机省流设为 %s", dzOn and "关" or "开")
                          end }
end
local function roomPageItems(lb, items)
    local lk = FMATCH.lockedBy()
    local ranked = lk ~= nil     -- 定死规则的来源（排位）在生效
    -- 11-18：新版房间 = 玩法设置里另有局数 / 时限（多人房还有命数 / 时限），
    -- 房间设置 → 旧版 1v1 这两项不显示（它们在玩法设置页里改，存的是同一份）
    local function inNewModeRoom()
        local sm = BASEHOOK.mp
        if sm and sm.isDuel and sm.isDuel() then return true end
        if sm and sm.inMp and sm.inMp() then return true end
        local ses = MATCH.session
        return ses ~= nil and (ses.mp == "1" or ses.duel == "1")
    end
    if ranked then
        if lk.headerItems then lk.headerItems(lb, items) end     -- 来源自己写顶上的说明（排位：固定规则 / 最低版本 / 正在获取）
    elseif NET.roomRules() then
        items[#items + 1] = { label = T("规则由解说（房主）设定：", "RULES DECIDED BY CASTER (HOST):"), col = COL_LABEL }
    end
    local used = {}
    for k in pairs(NETUI.ROOM_ELSEWHERE) do used[k] = true end
    local cats = {}
    for _, c in ipairs(NETUI.ROOM_CATS) do
        cats[#cats + 1] = c
        for _, k in ipairs(c.keys or {}) do used[k] = true end
    end
    local rest = {}
    for _, k in ipairs(NET.FLAG_KEYS) do if not used[k] then rest[#rest + 1] = k end end
    for _, k in ipairs(NET.RES_KEYS) do if not used[k] then rest[#rest + 1] = k end end
    if #rest > 0 then cats[#cats + 1] = { id = "other", zh = "其他", en = "OTHER", keys = rest } end
    for _, c in ipairs(cats) do
        local sub = {}
        if c.spec then      -- 旧版 1v1：局数 / 时限 + 排队规矩（排位房间只显示固定规则，不显示排队）
            if ranked or not inNewModeRoom() then      -- 12-25 盟主房里也列，和其余固定规则一起看
                for _, k in ipairs(c.keys or {}) do
                    local it = NETUI.roomItem(k, lb)
                    if it then sub[#sub + 1] = it end
                end
            end
            if not ranked then BASEHOOK.emit("base.roomCat.spec", sub, T, lb.role == "client" or lb.role == "spec", netuiFlash, lb, netuiCmd) end     -- L3：观战 mod 订阅
        else
            for _, k in ipairs(c.keys or {}) do
                local it = NETUI.roomItem(k, lb)
                if it then sub[#sub + 1] = it end
            end
        end
        if #sub > 0 then
            local open = NETUI.roomOpen == c.id
            local nch = 0
            for _, it in ipairs(sub) do if it.changed then nch = nch + 1 end end      -- §463 这一类里改过几项
            items[#items + 1] = { label = (open and "[-] " or "[+] ") .. T(c.zh, c.en) .. string.format(T("（%d 项）", " (%d)"), #sub)
                                          .. (nch > 0 and string.format(T(" · 已更改 %d 项", " · %d CHANGED"), nch) or ""),
                                  changed = nch > 0 or nil,
                                  act = function() NETUI.roomOpen = (NETUI.roomOpen ~= c.id) and c.id or nil; NETUI.roomFocus = c.id end }
            -- 展开 / 收起后光标跟着这一类的标题（上面一类收起时标题会往上挪）
            local focused = NETUI.roomFocus == c.id
            if focused then NETUI.sel, NETUI.roomFocus = #items, nil end
            if open then
                for _, it in ipairs(sub) do
                    it.label = "      " .. it.label
                    items[#items + 1] = it
                end
                if focused then NETUI.roomShowTo = #items end     -- 11-16 鼠标面板滚动：刚展开的这一类尽量整类露出来
            end
        end
    end
    if not ranked and lb.role ~= "client" and not (NET.roomRules() and MATCH.session and MATCH.session.matchhost == "1") then
        local armed = NETUI.rkPresetAt and (now() - NETUI.rkPresetAt) < 3
        items[#items + 1] = { label = armed and T(">> 再次点击：全部套用盟主规则 <<", ">> CLICK AGAIN TO SET EVERYTHING BELOW TO RANKED RULES <<")
                                            or T("一键套用武林盟主规则…", "APPLY RANKED (WULIN MENGZHU) RULES…"),
                              act = function()
                                  if not armed then NETUI.rkPresetAt = now(); return end
                                  NETUI.rkPresetAt = nil
                                  if NET.rkPresetApply(lb) then
                                      netuiFlash(T("已套用武林盟主规则（下一局生效）", "RANKED RULES APPLIED (NEXT MATCH)"))
                                  end
                              end }
    end
    -- 11-18：获取服务器数值表挪到这里（客机 / 排位也显示：本机换表随时可用，不影响主机下发的那份）
    cfgFetchItems(lb, items)
end

-- §463（用户 11-29）：改过、和默认不同的设置字变金色（item.changed，fornet_ui itemCol）；盟主规则 = 房间设置的默认值。
-- 网络页里有默认值的几项：UPnP 关、隐藏 IP 关、对局走桥接 = 直连优先（1）、仅本地模式 关
function NETUI.netChanged(lb)
    local br = tonumber(lb.bridgeroom or "1") or 1
    return lb.upnpon == "1" or lb.hideip == "1" or lb.safe == "1" or (NETUI.hasBridge() and br ~= 1)
end
-- 房间设置（通用对局规则）里有没有改过的（和盟主规则不同）
function NETUI.roomChanged(lb)
    for _, c in ipairs(NETUI.ROOM_CATS) do
        for _, k in ipairs(c.keys or {}) do
            local ok, it = pcall(NETUI.roomItem, k, lb)
            if ok and it and it.changed then return true end
        end
    end
    return false
end
-- "将全部设置恢复到默认值"（系统设置页底部，3 秒内点两下）：
-- 房间设置 → 盟主规则（内置那份，同"一键套用"）+ 对手血条"血量 + 杀气"；AI 训练设置 → 每项第一档；
-- 界面显示 → 全部显示；UPnP / 隐藏 IP / 仅本地模式 → 关；对局走桥接 → 直连优先（只在本来就同意过桥接时改回 1，关着不打开）。
-- 昵称 / 端口 / 大厅服务器 / 联机密码 / 语言 是你填的，不动
function NETUI.resetAll(lb)
    if lb.role ~= "client" then
        NET.rkPresetApply({})
        if NET.barCfg ~= 2 then NET.barSet(2) end
    end
    if TRAINUI and TRAINUI.resetAll then pcall(TRAINUI.resetAll, lb) end
    if UIM.mode ~= 3 then UIM.set(3, "恢复默认") end
    if lb.upnpon == "1" then netuiCmd("upnp", "on=0\n") end
    if lb.hideip == "1" then netuiCmd("hideip", "on=0\n") end
    if lb.safe == "1" then netuiCmd("safemode", "on=0\n") end
    local br = tonumber(lb.bridgeroom or "1") or 1
    if br == 2 then netuiCmd("bridgeroom", "mode=1\n") end
    out("§463 联机面板：全部设置恢复到默认值")
end
function NETUI.resetAllItem(lb, items)
    local armed = NETUI.resetAllAt and (now() - NETUI.resetAllAt) < 3
    items[#items + 1] = { label = armed and T(">> 再次点击：全部设置恢复默认 <<", ">> CLICK AGAIN TO RESET EVERYTHING <<")
                                        or T("全部恢复默认设置…", "RESET ALL SETTINGS TO DEFAULT..."),
                          col = armed and COL_ORANGE or nil,
                          act = function()
                              if not armed then NETUI.resetAllAt = now(); return end
                              NETUI.resetAllAt = nil
                              NETUI.resetAll(lb)
                              netuiFlash(T("已恢复默认（昵称 / 端口 / 服务器 / 密码 / 语言除外）", "RESET DONE (NAME / PORT / SERVER / PASSWORD / LANGUAGE KEPT)"))
                          end }
end
-- 12-06 用户"房间列表内增加常驻快捷入口"：
--   · 有这类房间就优先加入（能进的里挑没在打的、人多的），没有就按预设规则直接开房
--   · 每个入口显示这个模式现在在玩几个人（= 房间列表里这类房间的人数加起来，AI 不算）
--   · 一个开关按钮开 / 关快捷入口（本机偏好 quick_entry，默认开）；快捷入口不算房间、不进房间数和翻页
-- 入口清单来自多人模块（BASEHOOK.mp.quickEntries：里武林 合作 / 对抗 无限时 + 1v1 对决）；只在能开新版房间的方式（局域网 / 服务器大厅 / 桥接）显示
function NETUI.quickOn()
    if NETUI.quickOnV == nil then NETUI.quickOnV = not (PREF and PREF.get and PREF.get("quick_entry") == "0") end
    return NETUI.quickOnV
end
function NETUI.setQuickOn(on)
    NETUI.quickOnV = on == true
    if PREF and PREF.set then PREF.set("quick_entry", on and "1" or "0") end
end
-- 一类房间：在玩人数、最合适加入的那间（没有能进的 = nil）
function NETUI.quickPick(entry, allRooms)
    local players, best, bestScore = 0, nil, nil
    for _, r in ipairs(allRooms or {}) do
        local okm, hit = pcall(entry.match, r.tg)
        if okm and hit then
            players = players + (tonumber(r.tg and r.tg.n) or 1)
            local okO, open = true, true
            if entry.open then okO, open = pcall(entry.open, r.tg) end      -- 12-24 还有没有上场的位置（登楼双人房已经两个人了 = 进去只能观战）
            if okO and open and roomOpen(r) and r.kind ~= "nohost" then
                local live = r.tg and (r.tg.st == "fight" or r.tg.st == "cd")
                local score = (live and 0 or 1000) + (tonumber(r.tg and r.tg.n) or 1)
                if not bestScore or score > bestScore then best, bestScore = r, score end
            end
        end
    end
    return players, best
end
-- 12-25 用户："入口跟 1v1 对决合并，统一叫武林盟主 / 1v1，放在第一位，子项目里是武林盟主、1v1 对决，跟其他模式的挑战 / 六十六天一样"。
-- 开房的玩法清单统一从这里取：withRank = 现在能开盟主房（服务器大厅、装了排位玩法）→ 1v1 对决那项带两个子类。子类带 host = 自己开房（不走 mp.hostSub）
function NETUI.duelSub(set)      -- 上次选的子类（本机偏好）；没选过 = 武林盟主
    if set and set ~= NETUI.duelSubV then NETUI.duelSubV = set; if PREF and PREF.set then PREF.set("duel_sub", set) end end
    if not NETUI.duelSubV then NETUI.duelSubV = PREF and PREF.get and PREF.get("duel_sub") == "duel" and "duel" or "ranked" end
    return NETUI.duelSubV
end
-- 12-28 用户"躲猫猫、舞狮对决、横版过关合并进一个入口，淘汰赛与积分赛也合并"：几个玩法共用一个开房入口，和里武林的挑战 / 六十六天一样在二级菜单里选。
-- 只合并入口：玩法、房间标签、联机数据都不变。子类带 mode = 它真正的玩法；入口的 key 不是玩法名，要玩法名用 NETUI.subMode
-- tabs = 不进二级界面，几种打法直接排在卡片下面选（12-29 用户：自走棋和三阵对决是同一个玩法的两个模式，像里武林的挑战 / 六十六天那样分）
NETUI.GROUPS = { { key = "chess", tabs = true, zh = "自走棋", en = "AUTO CHESS", modes = { "chess", "trio" },
                   subs = { chess = { "经典", "CLASSIC", "10 回合 · 招募升星 · 1–4 人", "10 ROUNDS · RECRUIT AND UPGRADE · 1–4 PLAYERS" }, trio = { "三阵对决", "TRIPLE CLASH", "3 或 5 局 · 侦察后调整 · 双人", "BEST OF 3 OR 5 · SCOUT AND ADJUST · 2 PLAYERS" } } },
                 { key = "fun", zh = "江湖百戏", en = "MINI GAMES", modes = { "prophunt", "lion" } },      -- 横版过关用户后来又拿出来单独一张，排里武林后面
                 { key = "brawl", zh = "群雄混战", en = "BRAWL", modes = { "elim", "score" } } }
function NETUI.subMode(m, sub) return sub and sub.mode or m.key end
function NETUI.holds(m, mode)      -- 这个入口是不是 / 含不含这个玩法
    if m.key == mode then return true end
    for _, s in ipairs((m.group or m.tabs) and m.subs or {}) do if s.mode == mode then return true end end
    return false
end
local function grouped(mp)
    local of, made, list = {}, {}, {}
    for _, g in ipairs(NETUI.GROUPS) do for _, k in ipairs(g.modes) do of[k] = g end end
    for _, m in ipairs(mp.hostModes(T)) do
        local g = of[m.key]
        if not g then list[#list + 1] = m
        else
            local e = made[g]
            if not e then e = { key = g.key, title = T(g.zh, g.en), group = not g.tabs, tabs = g.tabs, subs = {} }; made[g] = e; list[#list + 1] = e end
            local n = g.subs and g.subs[m.key]
            e.subs[#e.subs + 1] = { key = m.key, mode = m.key, title = n and T(n[1], n[2]) or m.title, sub = n and T(n[3], n[4]) or nil, size = m.key == "trio" and 2 or nil, last = mp.cfg ~= nil and mp.cfg.mode == m.key }
        end
    end
    return list
end
function NETUI.hostModes(mp, withRank)
    local list = grouped(mp)
    if not withRank then return list end
    for _, m in ipairs(list) do
        if m.key == "duel" then
            local cur = NETUI.duelSub()
            m.base, m.title = m.title, T("武林盟主 / 1v1", "RANKED / 1V1")
            m.subs = { { key = "ranked", title = T("武林盟主", "RANKED"), sub = T("排位积分 · 规则固定", "RATED · FIXED RULES"), last = cur == "ranked",
                         host = function() NETUI.duelSub("ranked"); NETUI.rankHost() end },
                       { key = "duel", title = m.base, sub = T("不计积分 · 规则可调", "UNRATED · CUSTOM RULES"), last = cur == "duel", preset = function() NETUI.duelSub("duel") end } }
        end
    end
    return list
end
-- 12-29 用户：房间页标题处的玩法菜单按「1v1 · 对决」「1v1 · 武林盟主」「登楼 · 挑战」这样列。每行补 zone / name 两段，name = nil 只写玩法名。
-- 盟主房是服务器开房时就定的，没法在房间里改：换进 / 换出都要关掉这间重开（reopen，base_gui 做）
function NETUI.modeMenu(mp, lb)
    local mm = mp and mp.modeMenu and mp.modeMenu(T, true)
    if not mm then return nil end
    local of, l = {}, {}
    for _, g in ipairs(NETUI.GROUPS) do if g.tabs then for _, k in ipairs(g.modes) do of[k] = g end end end
    for _, e in ipairs(mm.list) do
        local g = of[e.key]
        local n = g and g.subs and g.subs[e.key]
        e.zone = e.title
        if n then e.zone, e.name = T(g.zh, g.en), T(n[1], n[2])
        elseif e.key == "duel" then e.zone, e.name = "1v1", T("对决", "DUEL") end
        e.reopen = mm.ranked
        l[#l + 1] = e
        if e.key == "duel" and (mm.ranked or lb.mode == "server" and NETUI.canRank(lb)) then
            l[#l + 1] = { key = "ranked", zone = "1v1", name = T("武林盟主", "RANKED"), on = mm.ranked, reopen = true }
        end
    end
    mm.list = l
    for _, e in ipairs(l) do if e.on then mm.cur = e end end
    return mm
end
function NETUI.canRank(lb) return NETUI.rankNew ~= nil and NETUI.rankNew(lb) and NETUI.hasRanked(lb) end
function NETUI.quickItems(lb, mode, allRooms, items, force)     -- force：图形界面自己有位置放，不看"显示 / 隐藏"开关
    local mpq = BASEHOOK.mp and BASEHOOK.mp.quickEntries
    if not mpq or (lb.role or "none") ~= "none" then return end
    if not (mode == "lan" or mode == "server" or mode == "bridge") then return end
    local on = NETUI.quickOn()
    -- 12-06 用户截图"开关不要占房间列表的空间"：鼠标面板里画进底下"进入方式 / 筛选"那一排（nav = "quick"）
    items[#items + 1] = { label = T("快捷入口：< ", "QUICK PLAY: < ") .. (on and T("显示", "SHOWN") or T("隐藏", "HIDDEN")) .. " >",
                          nav = "quick",
                          act = function()
                              NETUI.setQuickOn(not on)
                              out("联机面板：快捷入口 %s", on and "隐藏" or "显示")
                          end }
    if not on and not force then return end
    local okL, list = pcall(mpq, T)
    if not okL or type(list) ~= "table" then
        if not okL then out("!! 快捷入口：取清单出错 %s", tostring(list)) end
        return
    end
    if mode == "server" and NETUI.canRank(lb) then      -- 12-25 盟主也有快捷入口，排在 1v1 对决前面。已经有两人的房进去要候场，不算能进
        local at = #list + 1
        for i, e in ipairs(list) do if e.key == "duel" then at = i end end
        if at <= #list then
            table.insert(list, at, { mode = "duel", key = "ranked", title = T("武林盟主", "RANKED"), match = function(tg) return tg ~= nil and tg.m == "ranked" end,
                                     open = function(tg) return (tonumber(tg.n) or 1) < 2 end, hostAct = NETUI.rankHost })
        end
    end
    for _, e in ipairs(list) do
        local players, best = NETUI.quickPick(e, allRooms)
        local sub = (e.sub and e.sub ~= "") and string.format(T("（%s）", " (%s)"), tostring(e.sub)) or ""      -- 12-11 没说明就不带括号
        local label = string.format(T("快捷 · %s%s · 游戏中 %d 人  %s", "QUICK · %s%s · %d PLAYING  %s"),
            tostring(e.title), sub, players,
            best and T("[加入]", "[JOIN]") or T("[创建]", "[HOST]"))
        items[#items + 1] = { label = label, col = COL_GREEN, quick = e.key, qmode = e.mode, title = e.title, sub = e.sub, players = players, canJoin = best ~= nil, note = e.note,
            act = function()
                local _, pick = NETUI.quickPick(e, (select(2, netuiTargets(NETUI.lobby or lb))))      -- 点的那一刻按最新列表再挑一次
                if pick then
                    local keepW = NETUI.roomWatch
                    NETUI.roomWatch = false      -- 快捷入口一律上场（列表"进入方式"是只观战时也一样）
                    local it = joinItem(pick, true)
                    NETUI.roomWatch = keepW
                    out("联机面板：快捷入口 %s → 加入 %s（%s）", tostring(e.key), tostring(pick.target), tostring(pick.label))
                    if it and it.act then it.act() end
                    return
                end
                if e.hostAct then out("联机面板：快捷入口 %s → 没有能进的房间，开房", tostring(e.key)); e.hostAct(); return end
                local n = e.host and e.host()
                if not n then netuiFlash(T("此玩法未安装或未启用", "THIS MODE IS NOT INSTALLED"), COL_ORANGE); return end
                out("联机面板：快捷入口 %s → 没有能进的房间，按预设开房（%d 人）", tostring(e.key), n)
                NETUI.page = "main"
                netuiCmd("mphost", "n=" .. tostring(n) .. "\n")
            end }
    end
end

-- 面板里可选的行：{ label, act = function() } ；没有 act 的是说明行。NETUI.page = main / rooms / settings（系统设置）/ room（房间设置）/ thanks
-- F3b-5：调度骨架在 fornet_ui.lua（U.netuiItems：没响应提示、page / settingsBtns、按名字找注册页）；这里只剩默认内容：
-- 主页 / 房间列表 / 系统设置 / 房间设置（都是影之刃零这份模组的具体项），由核心在没有注册页接手时调
NETUI.ready = NETUI.ready or function(_, _, fn) return fn() end     -- 主页三个入口的服务器 / 协议检查，真的在 base_server.lua
local function netuiDefaultItems(lb, tn, items, page, mode, settingsBtns)
    -- 11-18 用户"旧版的 2 个选项并入一个子项":旧版 1v1 的开房 / 加入收进这一页
    if NETUI.page == "classic" then
        items[#items + 1] = { id = "chost", label = T("创建旧版房间（1v1）", "HOST A CLASSIC 1V1 ROOM"), act = function() netuiCmd("host") end }
        local prompt, hint
        if NETUI.viaServer(mode) then
            prompt, hint = T("房间号，或 IP:端口 / [IPv6]:端口", "ROOM CODE, OR IP:PORT / [IPV6]:PORT"), "ABC234"
        elseif mode == "bridge" then
            prompt, hint = T("输入房主的" .. NETUI.bridgeSvc() .. " ID", "ENTER THE HOST'S " .. NETUI.bridgeSvc():upper() .. " ID"), ""
        else
            prompt, hint = T("房主地址（IPv6 写 [地址]:端口）", "HOST ADDRESS (IPV6: [ADDR]:PORT)"), "192.168.1.8"
        end
        items[#items + 1] = { label = T("加入旧版房间…", "JOIN A CLASSIC ROOM..."), act = function() NETUI.ready("join", "", function() editStart("join", prompt, "", hint) end) end }
        items[#items + 1] = { label = T("返回", "BACK"), act = page("main") }
        return items
    end
    -- 12-02 开房前选玩法：点哪个 = 把房间玩法设成它（存进 mp.txt，下次也默认它）再开房
    if NETUI.page == "hostmode" then
        local mp = BASEHOOK.mp
        if (lb.role or "none") ~= "none" or not (mp and mp.hostModes and mp.setMode) then
            NETUI.page = "main"; return UI.netuiItems(lb, tn)
        end
        items[#items + 1] = { label = T("选择玩法（进入房间后房主仍可更改）：", "CHOOSE A MODE (THE HOST CAN CHANGE IT LATER):"), col = COL_LABEL }
        local cur = mp.cfg and mp.cfg.mode
        for _, m in ipairs(NETUI.hostModes(mp, mode == "server" and NETUI.canRank(lb))) do
            items[#items + 1] = { label = m.title .. (NETUI.holds(m, cur) and T("（上次）", " (LAST)") or ""),
                                  act = function()
                                      if m.subs and mp.hostSub then      -- 12-21 有二级菜单（里武林：挑战 / 六十六天 / 收集）先选它
                                          NETUI.hostSubMode = m.key; NETUI.page = "hostsub"; return
                                      end
                                      mp.setMode(m.key)
                                      NETUI.page = "main"
                                      out("联机面板：开房选玩法 %s", m.key)
                                      netuiCmd("mphost", "n=" .. tostring((mp.cfg and mp.cfg.size) or 4) .. "\n")
                                  end }
        end
        items[#items + 1] = { label = T("返回", "BACK"), act = page("main") }
        return items
    end
    -- 12-21 开房二级菜单：玩法自己给的几项（里武林 = 挑战 / 六十六天 / 收集），点了按它预设再开房；返回回选玩法
    if NETUI.page == "hostsub" then
        local mp = BASEHOOK.mp
        local net, mode = mode, NETUI.hostSubMode
        local entry
        if (lb.role or "none") == "none" and mp and mp.hostModes and mp.hostSub then
            for _, m in ipairs(NETUI.hostModes(mp, net == "server" and NETUI.canRank(lb))) do if m.key == mode then entry = m end end
        end
        if not (entry and entry.subs) then NETUI.page = "hostmode"; return UI.netuiItems(lb, tn) end
        items[#items + 1] = { label = entry.title .. T("：选择模式（进入房间后房主仍可更改）", ": CHOOSE (THE HOST CAN CHANGE IT LATER)"), col = COL_LABEL }
        for _, e in ipairs(entry.subs) do
            items[#items + 1] = { label = tostring(e.title) .. (e.sub and ("（" .. tostring(e.sub) .. "）") or "")
                                          .. (e.last and T("（上次）", " (LAST)") or ""),
                                  act = function()
                                      if e.host then e.host(); return end
                                      local n = mp.hostSub(NETUI.subMode(entry, e), e)
                                      if not n then return end
                                      NETUI.page = "main"
                                      out("联机面板：开房选玩法 %s / %s", tostring(mode), tostring(e.key))
                                      netuiCmd("mphost", "n=" .. tostring(n) .. "\n")
                                  end }
        end
        items[#items + 1] = { label = T("返回", "BACK"), act = page("hostmode") }
        return items
    end
    -- 房间设置页（用户 2026-11-06"单独出个页面放房间设置"）：主机 / 没联机时点了换值，客机只看主机定的；都是下一局生效。
    -- §110 武林盟主：规则是固定值，只显示、点了不改。§171 入口挪到各页"系统设置…"上面，返回回主页
    if NETUI.page == "room" then
        local fx = BASEHOOK.mp and BASEHOOK.mp.fixedRuleTitle and BASEHOOK.mp.fixedRuleTitle()
        if fx then items[#items + 1] = { label = string.format(T("（当前房间为%s，规则固定，以下设置不生效）", "(%s USES FIXED RULES; THE SETTINGS BELOW DO NOT APPLY)"), T(fx[1], fx[2])), col = COL_ORANGE } end
        roomPageItems(lb, items)
        items[#items + 1] = { label = T("返回", "BACK"), act = page("main") }
        return items
    end
    -- 11-15 用户："设置界面也多到返回按钮按不到了，要不要做个分类"：系统设置首页只留昵称 + 分类入口 + 扩展 / 玩法 / 协议 / 感谢 / 拉黑，
    -- 网络与连接（settings:net）、对局（settings:match）、界面与语言（settings:ui）各一页，返回回系统设置
    if NETUI.page == "settings" then
        items[#items + 1] = { label = T("昵称：", "NAME: ") .. clipText(lb.name or "?", 20),
                              act = function() editStart("name", T("输入新昵称（留空则不更改）", "NEW NAME (EMPTY = KEEP)"), "", lb.name or "") end }
        items[#items + 1] = { id = "s_net", label = T("网络与连接…", "NETWORK..."), act = page("settings:net"), changed = NETUI.netChanged(lb) or nil }
        items[#items + 1] = { id = "s_ui", label = T("界面与语言…", "DISPLAY & LANGUAGE..."), act = page("settings:ui"), changed = UIM.mode ~= 3 or nil }
        if ST.ext then ST.ext.rows("settings", items, lb) end                               -- X1 扩展包加在系统设置的行
        BASEUI.rowsOf("settings", items, lb)                                                -- L3 玩法 mod 加在系统设置的行
        items[#items + 1] = { id = "s_ext", label = T("已加载的扩展…", "EXTENSIONS..."), act = page("ext") }   -- X1 docs/EXTENSIONS.md §7.3
        if BASEUI.hasMods() then items[#items + 1] = { id = "s_mods", label = T("已装的玩法…", "GAME MODES..."), act = page("mods") } end   -- L3 docs/FORNET_LAYERS.md 第 3 节
        items[#items + 1] = { id = "s_agree", label = T("联机协议…", "ONLINE AGREEMENT..."), act = function() CONSENT.openView() end }     -- 12-22 原"隐私说明"并进统一协议（base_consent.lua）
        items[#items + 1] = { id = "s_thanks", label = T("感谢名单…", "THANKS..."), act = page("thanks") }
        OPP.entry(lb, items, page)      -- §174 拉黑：只放在系统设置、感谢名单下面（用户 11-11"不要放在首页"）
        NETUI.resetAllItem(lb, items)   -- §463 将全部设置恢复到默认值（点两下）
        items[#items + 1] = { label = T("返回", "BACK"), act = page("main") }
        return items
    end
    if NETUI.page == "settings:net" then
        local on = lb.upnpon == "1"
        items[#items + 1] = { label = T("端口：", "PORT: ") .. (lb.cfgport or "?") .. T("（IP 直连用）", " (DIRECT IP)"),
                              act = function() editStart("port", T("新端口 1–65535（留空则不更改）", "NEW PORT 1-65535 (EMPTY = KEEP)"), "", lb.cfgport or "27015") end }
        items[#items + 1] = { label = T("UPnP 自动转发端口：", "UPNP PORT FORWARDING: ") .. (on and T("开", "ON") or T("关", "OFF")),
                              changed = on or nil,
                              act = function()
                                  local function upnpGo() netuiCmd("upnp", "on=" .. (on and "0" or "1") .. "\n") end
                                  if on then upnpGo() else CONSENT.ask("upnp", upnpGo) end      -- 0.34：开之前确认（改路由器）
                              end }
        -- 服务器大厅用的服务器地址（域名或 IP[:端口]，默认端口 27020）
        local srv = (lb.srv or "") ~= "" and lb.srv or T("未设置", "NOT SET")
        items[#items + 1] = { label = T("大厅服务器：", "LOBBY SERVER: ") .. clipText(srv, 24),
                              act = function() editStart("server", T("大厅服务器 域名或 IP[:端口]（留空则不更改）", "LOBBY SERVER HOST[:PORT] (EMPTY = KEEP)"), "",
                                                         (lb.srv or "") ~= "" and lb.srv or "1.2.3.4:27020") end }
        -- §102 的"直连不通时用服务器中转"0.34 去掉了（TASK_0.34 最终方案 3：对局不经服务器中转；替代是房间设置"对局走 Steam"）
        -- v0.22.0 联机密码（可选，两边填同一个；空 = 不签名）。面板只显示设没设，密码本身不回传给游戏
        items[#items + 1] = { label = T("联机密码：", "PASSWORD: ") .. (lb.secret == "1" and T("已设置", "SET") or T("未设置", "NONE")),
                              act = function() editStart("secret", T("联机密码，双方须一致（留空则不更改，输入 - 清除）", "PASSWORD, SAME ON BOTH SIDES (EMPTY = KEEP, - = CLEAR)"), "",
                                                         T("对方须填写相同密码", "BOTH SIDES USE THE SAME ONE")) end }
        -- §294 多人房隐藏我的 IP（§306 用户 11-14 要求从首页挪到系统设置；只对服务器大厅的多人房有用，局域网里大家本来同一个网）
        local hideip = lb.hideip == "1"
        items[#items + 1] = { label = T("隐藏我的 IP（仅服务器大厅）：", "HIDE MY IP (LOBBY ROOMS): ") .. (hideip and T("开", "ON") or T("关", "OFF")),
                              changed = hideip or nil,
                              act = function()
                                  netuiCmd("hideip", "on=" .. (hideip and "0" or "1") .. "\n")
                                  netuiFlash(T("下次创建或加入房间时生效", "TAKES EFFECT IN THE NEXT ROOM"))
                              end }
        -- 11-18 用户"对局走桥接 / 联机省流 / 对手位置严格跟随 是不是应该放网络里"：挪到网络与连接页。
        -- 这三项都是"开房时才算数"的联机设置（省流 / 桥接存 netcfg，严格跟随是房间规则 npos），客机跟主机
        items[#items + 1] = { label = T("房间连接：", "HOSTING NETWORK:"), col = COL_LABEL }
        netRows(lb, items)
        if NETUI.hasBridge() then
            local m = tonumber(lb.bridgeroom or "1") or 1
            if m < 0 or m > 2 then m = 1 end
            local names = { [0] = { "关闭", "OFF" }, [1] = { "直连优先，受阻或延迟过高时转桥接", "DIRECT FIRST, BRIDGE IF IT FAILS OR IS MUCH SLOWER" }, [2] = { "始终桥接", "ALWAYS BRIDGE" } }
            items[#items + 1] = { label = T("对局走桥接：< ", "PLAY OVER BRIDGE: < ") .. T(names[m][1], names[m][2]) .. " >",
                                  changed = m ~= 1 or nil,
                                  act = function()
                                      local nx = (m + 1) % 3
                                      local function go() netuiCmd("bridgeroom", "mode=" .. nx .. "\n") end
                                      if nx == 0 then go() else CONSENT.ask("bridge_match", go) end
                                  end }
            if not lb.role or lb.role == "none" or lb.role == "" then
                items[#items + 1] = { label = T("  以房主设定为准；桥接需双方启用并同意", "  Guests follow the host; the bridge needs both sides"), col = COL_LABEL }
            end
        end
        -- 11-23 对手位置严格跟随（npos）从面板拿掉、固定开（NET.FLAG_FIXED）
        -- 12-02 远处玩家简化显示（多人模块 MP.LOD 的"只同步位置 / 藏起来"两档）：本机设置，自动（按帧率）→ 开 → 关
        -- 12-08 §520 1e 改读基础包的 LOD（base_share.lua）：有玩法登记了这项设置（多人 / 里武林）才显示；不再反过来问多人模块
        local fmp = (LOD and LOD.far and LOD.far.get) and LOD or nil
        if fmp and fmp.farMode and fmp.setFarMode then
            local fm = fmp.farMode()
            local names = { auto = { "自动（依帧率）", "AUTO (BY FPS)" }, on = { "开", "ON" }, off = { "关", "OFF" } }
            local lbl = T("远处玩家简化显示：< ", "SIMPLIFY FAR PLAYERS: < ") .. T(names[fm][1], names[fm][2]) .. " >"
            local fps = fm == "auto" and fmp.fpsNow and fmp.fpsNow()
            if fps then
                lbl = lbl .. string.format(T("（当前%s · %.0f 帧）", " (NOW %s, %.0f FPS)"),
                                           fmp.farSimpleOn() and T("开", "ON") or T("关", "OFF"), fps)
            end
            items[#items + 1] = { label = lbl, changed = fm ~= "auto" or nil,
                                  act = function() fmp.setFarMode((fm == "auto" and "on") or (fm == "on" and "off") or "auto") end }
            items[#items + 1] = { label = T("  40 米外仅同步位置，100 米外隐藏；仅作用于本机", "  Position-only beyond 40 m, hidden beyond 100 m; this PC only"), col = COL_LABEL }
        end
        -- §125 桥接连接自检（单机能跑，约 12 秒）：看游戏有没有把外部服务的连接回调送到，结果写进 net\bridge_conn.log（F4c-2：只在装了桥接扩展包时显示）
        if NETUI.hasBridge() then
            local svc = NETUI.bridgeSvc()
            items[#items + 1] = { label = T(svc .. "连接自检（约 12 秒）", svc:upper() .. " SELF-TEST (~12 S, SEE NET\\BRIDGE_CONN.LOG)"),
                                  act = function() netuiCmd("bridgetest") end }
        end
        -- 0.34 §2.4：安全模式 L0（本地硬开关，只留局域网 / 本地 AI、不连大厅服务器、不碰 Steam）；隐私说明页（和 PRIVACY.md 同一份文字）
        local safe = lb.safe == "1"
        items[#items + 1] = { label = T("仅本地模式（仅限局域网 / 本地 AI）：", "LOCAL-ONLY MODE (LAN / LOCAL AI): ") .. (safe and T("开", "ON") or T("关", "OFF")),
                              changed = safe or nil,
                              act = function() netuiCmd("safemode", "on=" .. (safe and "0" or "1") .. "\n") end }
        items[#items + 1] = { label = T("返回", "BACK"), act = page("settings") }
        return items
    end
    if NETUI.page == "settings:ui" then
        items[#items + 1] = { label = T("界面显示：", "ON-SCREEN UI: ") .. UIM.name() .. T("（Insert 切换）", " (INSERT)"),
                              changed = UIM.mode ~= 3 or nil,
                              act = function() UIM.next("面板") end }      -- §314 界面三态
        items[#items + 1] = { label = T("语言：中文", "LANGUAGE: ENGLISH"),
                              act = function() netuiCmd("lang", "lang=" .. (LANG.zh and "en" or "zh") .. "\n") end }
        -- §122 游戏里的 fornet_lobby.dll 没有窗口（lobby.txt win=0），只有退回 exe 时才有这个按钮；旧版联机程序不写 win，照旧显示
        if lb.win ~= "0" then
            items[#items + 1] = { label = T("打开桌面联机窗口", "OPEN THE DESKTOP WINDOW"), act = function() netuiCmd("show") end }
        end
        items[#items + 1] = { label = T("返回", "BACK"), act = page("settings") }
        return items
    end
    -- §75 本地 AI 对战：联机程序在本机跑一个 AI 对手当客机（lobby/LocalAi.cs），面板只有开始 / 结束和难度（0 简单 / 1 普通 / 2 困难）
    local aiLv = tonumber(lb.ailevel) or 1
    local dstatBtn = { id = "dstat", label = T("招式伤害统计…", "DAMAGE PER MOVE..."), act = page("dstat") }      -- §342
    -- 11-26 AI 木桩 V2：AI 难度（改叫"AI 行为状态"）/ §354 跟随 / §114 装备 / 特殊资源 都挪进"AI 训练设置"（原"木桩训练设置"，base_training_ui.lua），
    -- 首页只留一个入口，括号里写当前的行为状态
    local trainBtn = { id = "train", label = T("AI训练设置…（", "AI TRAINING SETTINGS... (")
                           .. TRAINUI.levelLabel(aiLv)
                           .. T("）", ")"), act = page("training") }
    -- §85 AI 对战时同时开房等真人（开关）+ 开房方式（开关开着才显示；按一下换下一种，跳过 ai）；
    -- 有人进来联机程序就停掉 AI、改成和他联机（lobby.txt 的 mode 跟着变成房间的方式）
    local roomOn, roomMode = lb.airoom == "1", lb.airoommode or "lan"
    local function aiRoomItems()
        items[#items + 1] = { label = T("同时开放房间：", "ALSO HOST A ROOM: ") .. (roomOn and T("开", "ON") or T("关", "OFF")),
                              act = function() netuiCmd("airoom", "on=" .. (roomOn and "0" or "1") .. "\n") end }
        if not roomOn then return end
        items[#items + 1] = { label = T("开房方式：", "ROOM VIA: ") .. "< " .. netModeName(roomMode) .. " >",
                              act = function()
                                  -- 跳过 ai 和不能当 AI 等人房间的方式（§110 只剩 AI 自己；11-19 起武林盟主也能当等人的房间）。
                                  -- 12-25 盟主房接上了新版房间：装了排位玩法就排在服务器大厅后面，不等服务器回话（开不了联机程序会写原因、就绪后自动开）
                                  local i, ms = 1, {}
                                  local addRk = NETUI.canRank(lb)
                                  for _, m in ipairs((NETUI.modesRaw or NETUI.modes)()) do
                                      if m ~= "ranked" or not addRk then ms[#ms + 1] = m end
                                      if m == "server" and addRk then ms[#ms + 1] = "ranked" end
                                  end
                                  for k, m in ipairs(ms) do if m == roomMode then i = k end end
                                  local nx = ms[i % #ms + 1]
                                  for _ = 1, #ms do
                                      if not UI.MODE_NO_AIROOM[nx] then break end      -- 12-24 新版盟主还没接"AI 对战时等人"
                                      i = i % #ms + 1
                                      nx = ms[i % #ms + 1]
                                  end
                                  netuiCmd("airoommode", "mode=" .. nx .. "\n")
                              end }
        if roomMode == "ranked" then     -- 11-19：排位房间（排位确实激活时才轮得到它，见 mods\ranked\client.lua 的注册）。
                                         -- 文案按半角 56 格以内（论坛 / 1080p 全屏都放得下；写长会把整个面板撑出屏幕，见 §398）
            items[#items + 1] = { label = T("（排位房：练习期间等待挑战者，加入后转为排位对局）",
                                            "(RANKED ROOM: WAITS DURING THE AI FIGHT, RATED)") }
        end
    end
    if mode == "ai" and NETUI.page == "rooms" then NETUI.page = "main" end
    if mode == "ai" and (lb.role or "none") == "none" then
        items[#items + 1] = { label = T("连接方式：", "VIA: ") .. "< " .. netModeName(mode) .. " >", mode = true,
                              act = function() NETUI.step(1) end }
        items[#items + 1] = { id = "aistart", label = T("开始 AI 对战", "START AI BATTLE"), act = function() netuiCmd("host") end }
        items[#items + 1] = trainBtn
        items[#items + 1] = dstatBtn
        aiRoomItems()
        if aiLv == 3 then
            -- 两条都控制在半角 56 格以内：一条写太长会把整个文字面板撑出屏幕（§398）
            items[#items + 1] = { label = T("（木桩的出招、防御与资源可在训练设置中调整）",
                                            "(DUMMY: CONFIGURABLE MOVES, DEFENSE AND RESOURCES)") }
            items[#items + 1] = { label = T("（默认不带饰品；伤害按整招计算）",
                                            "(NO ACCESSORIES; DAMAGE COUNTS THE WHOLE MOVE)") }
        end
        -- 12-08 非排位的等人房间是新版 1v1 对决房：有人进来才切进房间，之前别人看不到你和 AI 打（≤ 半角 56 格，§398）
        items[#items + 1] = { label = roomOn and (roomMode ~= "ranked" and T("（对决房：有玩家加入时结束 AI 对战，转入真人对决）", "(DUEL ROOM: A PLAYER WHO JOINS REPLACES THE AI)")
                                                  or T("（有玩家加入时结束 AI 对战，转为真人对决）", "(A PLAYER WHO JOINS REPLACES THE AI)"))
                                         or T("（AI 属性与你相同，装备见「AI训练设置」；F1 开战）", "(COPIES YOUR STATS; GEAR IN AI TRAINING; F1 TO FIGHT)") }
        settingsBtns()
        return items
    end
    if lb.mode == "ai" and (lb.role or "none") ~= "none" then
        items[#items + 1] = { id = "aistop", label = T("结束 AI 对战", "END AI BATTLE"), act = function() netuiCmd("stop") end }
        items[#items + 1] = trainBtn
        items[#items + 1] = dstatBtn
        aiRoomItems()
        if lb.aiwait == "1" then
            items[#items + 1] = { label = NETUI.viaServer(roomMode) and T("复制房间号（邀请好友）", "COPY MY ROOM CODE") or T("复制房间地址（邀请好友）", "COPY MY ADDRESS"),
                                  act = function() netuiCmd("copy"); netuiFlash(T("已复制到剪贴板", "COPIED TO THE CLIPBOARD")) end }
        end
        settingsBtns()
        return items
    end
    local copy = { id = "copy", label = NETUI.viaServer(mode) and T("复制房间号（邀请好友）", "COPY MY ROOM CODE") or T("复制我的地址（邀请好友）", "COPY MY ADDRESS"),
                   act = function() netuiCmd("copy"); netuiFlash(T("已复制到剪贴板", "COPIED TO THE CLIPBOARD")) end }
    local quick, allRooms = netuiTargets(lb)
    local rooms = (NETUI.filterRooms and NETUI.filterRooms(allRooms)) or allRooms
    if NETUI.page == "rooms" then
        if (lb.role or "none") ~= "none" then NETUI.page = "main"; return UI.netuiItems(lb, tn) end   -- 联机了就回主页
        local curF = NETUI.roomFilter and NETUI.roomFilter() or "all"
        if mode == "server" or curF ~= "all" or (NETUI.hasMpRooms and NETUI.hasMpRooms(allRooms)) then
            local fNames = {
                all = T("全部", "ALL"),
                ["1v1"] = "1v1",
                multi = T("多人", "MULTI"),
                open = T("可加入", "JOINABLE")
            }
            local fName = fNames[curF] or T("全部", "ALL")
            items[#items + 1] = {
                label = T("筛选：< ", "FILTER: < ") .. fName .. " >",
                nav = "filter",
                act = function()
                    local nextF = { all = "1v1", ["1v1"] = "multi", multi = "open", open = "all" }
                    local cur = curF
                    if not nextF[cur] then cur = "all" end
                    if NETUI.setRoomFilter then NETUI.setRoomFilter(nextF[cur]) end
                    NETUI.roomPage = 1
                end
            }
        end
        -- 11-18 用户"像筛选那样加一个独立的 2 态按钮（观战 / 上场）"：进列表方式，点一下切换；点房间按当前方式走
        if mode ~= "ai" and mode ~= "ranked" and not (GUI and GUI.on) then
            local w = (NETUI.roomWatch == true)
            items[#items + 1] = { label = T("进入方式：< ", "ENTER AS: < ") .. (w and T("仅观战", "SPECTATE") or T("参战", "PLAY")) .. " >",
                                  act = function()
                                      local nw = not w
                                      NETUI.roomWatch = nw
                                      netuiCmd("specq", "on=" .. (nw and "0" or "1") .. "\n")     -- 12-21：联机程序 on=1 = 排队上场、on=0 = 只观战（以前写反了）
                                      netuiFlash(nw and T("进入方式：仅观战", "ENTER AS: SPECTATE") or T("进入方式：参战", "ENTER AS: PLAY"))
                                  end }
        end
        NETUI.quickItems(lb, mode, allRooms, items)      -- 12-06 常驻快捷入口（不算房间、不进房间数 / 翻页）
        do      -- 12-11 标题栏按钮（玩法给的，里武林 = 排行榜）：鼠标面板画在关闭左边；文字面板就是普通一行
            local hb = BASEHOOK.mp and BASEHOOK.mp.headButton
            local okh, b = pcall(function() return hb and hb(T) end)
            if okh and type(b) == "table" and b.label then items[#items + 1] = { label = b.label, nav = "head", act = b.act } end
        end
        local pages = roomPages(rooms)
        NETUI.roomPage = math.min(math.max(NETUI.roomPage or 1, 1), pages)
        local from = (NETUI.roomPage - 1) * perPage()
        for i = from + 1, math.min(from + perPage(), #rooms) do
            local it = joinItem(rooms[i], true)
            it.room = true
            items[#items + 1] = it
        end
        if #rooms == 0 then items[#items + 1] = { label = NETUI.noRooms(lb, mode, tn) } end
        if NETUI.roomPage < pages then
            items[#items + 1] = { label = T("下一页", "NEXT PAGE"), nav = "next", act = function() NETUI.roomPage = NETUI.roomPage + 1; NETUI.sel = 1 end }
        end
        if NETUI.roomPage > 1 then
            items[#items + 1] = { label = T("上一页", "PREVIOUS PAGE"), nav = "prev", act = function() NETUI.roomPage = NETUI.roomPage - 1; NETUI.sel = 1 end }
        end
        items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = page("main") }
        return items
    end
    if (lb.role or "none") == "none" then
        -- 11-15 用户定的首页顺序（服务器大厅 / 武林盟主 / 局域网一样，这种方式没有的行跳过）：
        -- 房间列表 → 创建多人房间 → 加入多人房间 → 创建房间（旧版）→ 加入房间（旧版）→ 最近一起玩过的人 → 输入房间号加入 → 输入 IPv4 / IPv6 加入（11-15 新版挪到旧版上面）
        -- → 方式自己的行（排位：排行榜等）→ 房间设置 → 系统设置。§281 桥接好友不在首页了，是单独一个标签（NETUI.TABS 的 friends）
        items[#items + 1] = { label = T("连接方式：", "VIA: ") .. "< " .. netModeName(mode) .. " >", mode = true,
                              act = function() NETUI.step(1) end }
        -- v0.20.1：房间列表一律单独一页（用户："房间列表需要一个新的界面，不然显示不全服务器可能有的房间"）。
        -- 没有房间时也能进（列表页里显示"没有房间"，房间来了自动出现）
        local open = 0
        for _, r in ipairs(allRooms) do if roomOpen(r) then open = open + 1 end end
        items[#items + 1] = { id = "rooms", label = #allRooms == 0 and (T("房间列表", "ROOM LIST") .. " " .. NETUI.noRooms(lb, mode, tn) .. "…")
                                     or string.format(T("房间列表（%d 个，可加入 %d）…", "ROOM LIST (%d, %d OPEN)..."), #allRooms, open),
                              act = function()      -- 11-18：按当前"进入方式"显示（2 态按钮在列表页里切换）
                                  -- 12-21 用户"进入方式默认是观战？改成加入"：每次打开列表都从"上场"开始
                                  NETUI.roomWatch = false
                                  if lb.specnoq == "1" then netuiCmd("specq", "on=1\n") end
                                  NETUI.openRooms()
                              end }
        local steam = mode == "bridge"     -- F4c-2：桥接方式（输入对方在外部服务里的 ID）
        local isSrv = mode == "server"
        -- 11-18 用户："旧版入口从大厅和局域网里隐藏，功能留着"：这两种方式不再显示旧版 1v1 入口 / 新版推荐分隔线
        local showClassic = not (mode == "lan" or isSrv)
        -- 11-19 用户："只装基础包时开房开不出来"：没装 / 没启用多人模块（BASEHOOK.mp 是它登记进来的）时，
        -- 下面的几个按钮以前照样发 mphost / mpjoin，可 mp 那条同意是多人模块登记的 → 面板翻到"文案缺失"的同意页、
        -- 联机程序也回"要先同意 mp"，房开不出来。这种时候改成开 / 加入旧版 1v1 房间（走 play 那条同意，基础包自己有）。
        local mpOn = BASEHOOK.mp ~= nil
        if mode == "lan" or isSrv or steam then      -- 多人混战 ②（docs/MULTI.md）：局域网与服务器大厅与桥接
            local mpn = BASEHOOK.mp and BASEHOOK.mp.cfg and BASEHOOK.mp.cfg.size or 4
            -- §306 用户 11-14："房间人数能不能在房间里设置而不是在主面板"：首页只留开房按钮（按上次存的人数开），
            -- 人数在房间里房主的多人面板改（pbz_multi.lua MP.panel → 联机程序 mpsize）；隐藏 IP 挪到系统设置
            -- 11-17 用户：新版两行上下各加一排分隔线强调，旧版直接在标题上写"即将下线"、去掉单独的提示行
            if not mpOn then
                -- 没多人模块：直接给旧版 1v1 的开 / 加入（和「旧版 1v1…」子页同一套；那块子页这时也不另显示）
                local cp, ch
                if isSrv then cp, ch = T("房间号，或 IP:端口 / [IPv6]:端口", "ROOM CODE, OR IP:PORT / [IPV6]:PORT"), "ABC234"
                elseif steam then cp, ch = T("输入房主的" .. NETUI.bridgeSvc() .. " ID", "ENTER THE HOST'S " .. NETUI.bridgeSvc():upper() .. " ID"), ""
                else cp, ch = T("房主地址（IPv6 写 [地址]:端口）", "HOST ADDRESS (IPV6: [ADDR]:PORT)"), "192.168.1.8" end
                items[#items + 1] = { id = "host", label = T("创建房间（旧版 1v1）", "HOST A ROOM (CLASSIC 1V1)"),
                                      act = function() netuiCmd("host") end }
                items[#items + 1] = { id = "join", label = T("加入房间…（旧版 1v1）", "JOIN A ROOM... (CLASSIC 1V1)"),
                                      act = function() NETUI.ready("join", "", function() editStart("join", cp, "", ch) end) end }
                items[#items + 1] = { label = T("（未安装多人模块，仅可创建 / 加入旧版 1v1 房间）",
                                                "(NO MULTIPLAYER MODULE: CLASSIC 1V1 ROOMS ONLY)"), col = COL_ORANGE }
            else
                if showClassic then
                    items[#items + 1] = { label = T("---------------- 新版房间（推荐） ----------------", "---------------- NEW ROOMS (RECOMMENDED) ----------------"), col = COL_GREEN, sep = true }
                else
                    items[#items + 1] = { label = "--------------------------------------------------", col = COL_GREEN, sep = true }     -- 11-19 只留线、不写字
                end
                -- 11-17 用户：按钮不再写人数 / "进房后可改"
                local hostMpLabel = steam and T("创建房间（桥接）", "HOST A ROOM (BRIDGE)") or T("创建房间", "HOST A ROOM")
                -- 12-02 用户：点创建房间先选玩法，选完才开房；多人模块旧没有 hostModes 时照旧直接开
                local pick = BASEHOOK.mp and BASEHOOK.mp.hostModes and BASEHOOK.mp.setMode
                items[#items + 1] = { id = "host", label = pick and (hostMpLabel .. "…") or hostMpLabel,
                                      -- 12-22 用户：先填服务器、再同意协议，都过了才显示选玩法
                                      act = pick and function()
                                          NETUI.ready("mphost", "n=" .. mpn .. "\n", page("hostmode"))
                                      end or function() netuiCmd("mphost", "n=" .. mpn .. "\n") end }
                -- 加入多人房间（联机程序 mpjoin：服务器大厅认房间号或 IP，局域网认地址，桥接认 ID）
                local mpPrompt = isSrv and T("房间号，或 IP:端口 / [IPv6]:端口", "ROOM CODE, OR IP:PORT / [IPV6]:PORT")
                              or steam and T("输入房主的" .. NETUI.bridgeSvc() .. " ID", "ENTER THE HOST'S " .. NETUI.bridgeSvc():upper() .. " ID")
                              or T("房主地址（IPv6 写 [地址]:端口）", "HOST ADDRESS (IPV6: [ADDR]:PORT)")
                items[#items + 1] = { id = "join", label = T("加入房间…", "JOIN A ROOM..."),
                                      act = function()
                                          NETUI.ready("mpjoin", "", function() editStart("mpjoin", mpPrompt, "", isSrv and "ABC234" or steam and "" or "192.168.1.8") end)
                                      end }
            end
            items[#items + 1] = { label = "--------------------------------------------------", col = COL_GREEN, sep = true }
        end
        -- 11-15 用户："新版的创建和加入放在旧版的上面"。11-18 用户："旧版的 2 个选项并入一个子项里"：
        -- 旧版创建 / 加入收进"旧版 1v1（即将下线）…"一页；排位（hl）保持自己的开房按钮 + 加入（房号）
        local hl = UI.MODE_HOST_LABEL[mode]     -- 注册进来的方式（排位）自己的开房按钮文字
        if hl then
            items[#items + 1] = { id = "host", label = T(hl[1], hl[2]), act = function() netuiCmd("host") end }
            items[#items + 1] = { id = "join", label = T("加入房间…（房号）", "JOIN A ROOM... (CODE)"),
                                  act = function()
                                      NETUI.ready("join", "", function() editStart("join", T("输入房间号（6 位）", "ENTER THE ROOM CODE"), "", "ABC234") end)
                                  end }
        elseif showClassic and mpOn then      -- 没多人模块时上面已经给了旧版开 / 加入，不再重复一个子页入口
            items[#items + 1] = { id = "classic", label = T("旧版 1v1（即将下线）…", "CLASSIC 1V1 (RETIRING)..."), act = page("classic") }
        end
        for i = 1, math.min(#quick, NETUI_QUICK) do items[#items + 1] = joinItem(quick[i]) end
        items[#items + 1] = { id = "recent", label = T("最近同行的玩家…", "RECENTLY PLAYED WITH..."), act = page("recent") }     -- 0.34 §3.1（§281 起只有联机记录）
        -- 11-18 用户："房间号和 IP 加入也不会因此少功能，去掉"：服务器大厅不再单列两个快捷入口，旧版加入里都能填
        -- v0.20.1：没建房时一律不显示"复制地址 / 房间号"（用户："我没创建房间，复制功能应该是不能用的"）。
        -- v0.19.1 只对服务器大厅这样做，其他方式当时觉得建房前就有地址可复制
        local mr = UI.MODE_ROWS[mode]     -- 注册进来的方式自己的行（排位：排行榜 / 统计 / 规则说明 / 规则没到）
        if mr then mr(lb, items, page, false) end
        if isSrv and mpOn and NETUI.hasRanked and NETUI.hasRanked(lb) and NETUI.rankNew(lb) then      -- 12-24 盟主：排行榜 / 统计 / 规则 / 开房收在一页（图形面板在卡片上）
            items[#items + 1] = { id = "rankmenu", label = T("武林盟主（排位）…", "RANKED..."), act = page("rankmenu") }
        end
    else
        local SEP = "----------------------------------------"     -- 11-18 用户：房间里按组分隔
        BASEHOOK.emit("base.roomHead", items, T, lb)      -- 房间：我是 X 号 / 对局主机（显示在第一条分隔线上面）
        local grp = {}
        if MAPGO.check() == "ok" then     -- v0.24.1 客机、地图不同、主机地图在地图表里
            grp[#grp + 1] = { label = T("前往房主所在地图（自动存档）", "GO TO THE HOST'S MAP (AUTO-SAVES)"),
                              act = function() MAPGO.go(getP1(), true) end }
        end
        if MAPGO.far and sessionRole() == "client" and not MATCH.role then     -- §156
            grp[#grp + 1] = { label = T("传送至房主身边", "TELEPORT TO THE HOST"), act = function() MAPGO.toHost(getP1(), true) end }
        end
        if CHAT.can(lb) then       -- §112 / §250.4：只有快捷语，没有自由文本
            grp[#grp + 1] = { id = "chat", label = T("快捷语…（Delete）", "QUICK PHRASES... (DELETE)"), act = function() CHAT.open(true) end }
        end
        BASEHOOK.emit("base.roomRows", grp, T, lb, netuiCmd, netuiFlash)      -- L3：往上加的 mod 在房间里加行（观战：换下一位 / 我下去观战 / 排第几）
        BASEHOOK.emit("base.mpRows", grp, T)              -- L5：多人 mod 订阅（命数 / 时限 / 开始）
        if #grp > 0 then
            for _, it in ipairs(grp) do items[#items + 1] = it end
        end
        local cp = {}
        if lb.role == "host" then cp[#cp + 1] = copy end      -- 客机复制自己的地址没用
        if lb.role == "host" and (lb.myv6 or "") ~= "" then     -- §280 本机有公网 IPv6：不在同一个网络的朋友可以"输入 IP 直连"填它
            cp[#cp + 1] = { id = "copy6", label = T("复制 IPv6 地址（直连用）", "COPY IPV6 (DIRECT JOIN)"),
                            act = function() netuiCmd("copy", "v6=1\n"); netuiFlash(T("已复制到剪贴板", "COPIED TO THE CLIPBOARD")) end }
        end
        -- 11-15 复制我的 IPv4 地址（服务器大厅房主；"输入 IPv4 / IPv6 加入"用）。公网 IPv4 只有 UPnP 成功时才知道（联机程序 lobby.txt myv4=）。
        -- 11-18 用户："UPnP 失败提示不要常驻，点复制 IPv4 失败时再弹"：面板不再列 UPnP 状态行，只在这里按需提示。
        if lb.role == "host" and lb.mode == "server" then
            local v4 = lb.myv4 or ""
            cp[#cp + 1] = { id = "copy4", label = v4 ~= "" and T("复制 IPv4 地址（直连用）", "COPY IPV4 (DIRECT JOIN)")
                                              or T("复制 IPv4 地址（需 UPnP）", "COPY IPV4 (NEEDS UPNP)"),
                            act = function()
                                if v4 == "" then
                                    if lb.upnpon ~= "1" then
                                        netuiFlash(T("UPnP 未开启，请前往 系统设置 → 网络与连接 开启", "UPNP IS OFF: TURN IT ON IN SETTINGS → NETWORK"), COL_ORANGE)
                                    else
                                        local why = (lb.upnp or "")
                                        if why == "" then why = T("路由器未开启 UPnP，或网络发现已关闭", "ROUTER UPNP IS OFF") end
                                        netuiFlash(T("UPnP 失败：", "UPNP FAILED: ") .. why .. T("；请在路由器中将 UDP 27015 转发至本机", "; FORWARD UDP 27015 IN YOUR ROUTER"), COL_ORANGE)
                                    end
                                    return
                                end
                                netuiCmd("copy", "v4=1\n")
                                if lb.myv4np == "1" then
                                    netuiFlash(T("已复制；此地址可能并非公网 IP（多层路由 / 运营商 NAT）", "COPIED; THIS MAY NOT BE A PUBLIC IP (DOUBLE NAT)"), COL_ORANGE)
                                else netuiFlash(T("已复制到剪贴板", "COPIED TO THE CLIPBOARD")) end
                            end }
        end
        if #cp > 0 then
            if #grp > 0 then items[#items + 1] = { label = SEP, col = COL_GREEN, sep = true } end
            for _, it in ipairs(cp) do items[#items + 1] = it end
        end
        local wp = BASEHOOK.mp and BASEHOOK.mp.waitPlay and BASEHOOK.mp.waitPlay(T)      -- 12-28 等人时玩的单人玩法（横版过关 / 自走棋 / 登楼 / 里武林），开局自动退出来
        for i, w in ipairs(wp or {}) do items[#items + 1] = { id = "waitplay" .. (i > 1 and i or ""), label = w.label, short = w.short, on = w.on, act = w.act } end
        local up = SRV and SRV.upItem and SRV.upItem(lb)      -- 12-25 没设置服务器：成绩交不上
        if up then items[#items + 1] = up end
        items[#items + 1] = { id = "stop", label = T("断开", "DISCONNECT"), act = function() netuiCmd("stop") end }
        UI.modeRowsInRoom(lb, items, page)     -- 房间里也能看注册方式自己的行（排位：排行榜 / 统计 / 规则说明；靠 rk=1 认出排位房间）
    end
    if ST.ext then ST.ext.rows("main", items, lb) end                                      -- X1 扩展包加在首页的行
    BASEUI.rowsOf("main", items, lb)                                                       -- L3 玩法 mod 加在首页的行
    BASEHOOK.emit("base.playBtns", items, T)     -- 11-15 玩法设置…（多人 mod）放在房间设置… / 系统设置…上面，三个并排
    settingsBtns()
    return items
end
UI.defaultItems = netuiDefaultItems
-- F3b-5：影之刃零的面板页按名字注册回核心（内容还在上面各段里）；排位四页在排位扩展包 ext/ranked/client.lua 里注册（F4b；11-13 搬进扩展包）
UI.page("training", function(lb, tn, items, page) if lb.mode ~= "ai" then return false end; TRAINUI.items(lb, items, page) end, { "联机 · AI 训练设置", "ONLINE · AI TRAINING" })     -- 11-26 V2：所有难度都能进
UI.page("training:actions", function(lb, tn, items, page) if lb.mode ~= "ai" or tonumber(lb.ailevel) ~= 3 then return false end; TRAINUI.actions(lb, items, page) end, { "木桩 · 重复出招", "DUMMY · REPEATED MOVES" })
-- §456 防御闪避 / 血量杀气两页并进"木桩训练"那一页；重复间隔单独一页（拖动条）
UI.page("training:interval", function(lb, tn, items, page) if lb.mode ~= "ai" or tonumber(lb.ailevel) ~= 3 then return false end; TRAINUI.interval(lb, items, page) end, { "木桩 · 重复出招间隔", "DUMMY · REPEAT INTERVAL" })
-- §475 按键时长 / 连段按键间隔（拖动条，和重复出招间隔同一套）
UI.page("training:hold", function(lb, tn, items, page) if lb.mode ~= "ai" or tonumber(lb.ailevel) ~= 3 then return false end; TRAINUI.hold(lb, items, page) end, { "木桩 · 按键时长", "DUMMY · PRESS DURATION" })
UI.page("training:gap", function(lb, tn, items, page) if lb.mode ~= "ai" or tonumber(lb.ailevel) ~= 3 then return false end; TRAINUI.gap(lb, items, page) end, { "木桩 · 按键间隔", "DUMMY · KEY INTERVAL" })
UI.page("training:resources", function(lb, tn, items, page)
    if lb.mode ~= "ai" or (BASEHOOK.mp and BASEHOOK.mp.inMp and BASEHOOK.mp.inMp()) then return false end
    if TRAINING then TRAINING.items(lb, items, page, netuiFlash) end
end, { "本地AI · 特殊资源", "LOCAL AI · RESOURCES" })
UI.page("aiload", function(lb, tn, items, page) NETUI.aiLoadItems(lb, items, page) end, { "联机 · AI 装备", "ONLINE · AI LOADOUT" })     -- §114 AI 装备
UI.page("aipick", function(lb, tn, items, page) NETUI.aiPickItems(lb, items, page) end, { "联机 · AI 装备 · 选择", "ONLINE · AI LOADOUT · PICK" })
UI.page("dstat", function(lb, tn, items, page) if not DSTAT then return false end; DSTAT.items(lb, items, page, netuiFlash) end, { "联机 · 招式伤害统计", "ONLINE · DAMAGE PER MOVE" })     -- §342
UI.page("accban", function(lb, tn, items, page) NETUI.accBanItems(lb, items, page) end)     -- §176 禁用饰品
for k in pairs(WBAN.LIST) do UI.page(k, function(lb, tn, items, page) NETUI.wbanItems(k, lb, items, page) end) end     -- §180 禁用武器 / 影之武装
UI.page("phrases", function(lb, tn, items, page) if not CHAT.phraseItems(lb, items, page) then return false end end, { "联机 · 快捷语", "ONLINE · QUICK PHRASES" })     -- §150 快捷短语
UI.page("thanks", function(lb, tn, items, page)     -- v0.27.21 感谢名单（设置里的一页）：参与测试并反馈了 bug 的玩家
        items[#items + 1] = { label = T("特别感谢：", "SPECIAL THANKS:") }     -- 11-29 用户：伊格尼斯还是单独放在特别感谢
        items[#items + 1] = { label = "  " .. T("伊格尼斯 —— 一直以来对数值平衡做出的贡献", "伊格尼斯 - for the ongoing contributions to damage balance") }
        items[#items + 1] = { label = T("参与测试并反馈了 bug 的玩家（B 站/QQ，以首字拼音排序）：", "PLAYERS WHO TESTED AND REPORTED BUGS (BILIBILI/QQ, BY PINYIN):") }     -- 11-27 用户：一个列表、按首字拼音排序（同音看第二个字，"、"没拼音放最后）
        for _, n in ipairs({ "成步堂芦苇", T("Decision of Fate 与其小伙伴", "Decision of Fate and friends"), "肥格fager、苏苏、风魔唯以及其工作室的小伙伴们", "FFFD", "化境", "絡訸", "谦逊的刘恒宇",
                             "一一清梦以及他的小伙伴们", "亦如黎明中的花朵_", "、（你没看错）" }) do items[#items + 1] = { label = "  " .. n } end
        items[#items + 1] = { label = T("返回", "BACK"), act = page("settings") }
end, { "联机 · 感谢名单", "ONLINE · THANKS" })
-- ---- L3（docs/FORNET_LAYERS.md）：基础联机包给其他玩法 mod 的面板接口（服务 ui）+ "已装的玩法"页。全局：主块 local 满 200 个
BASEUI = { rows = { main = {}, settings = {} }, modRows = {}, want = {}, tops = {} }
function BASEUI.addRows(owner, pageId, fn)
    local l = BASEUI.rows[pageId]
    if not (l and type(fn) == "function") then return false end
    l[#l + 1] = { owner = owner, fn = fn }
    return true
end
function BASEUI.addModRows(owner, fn) if type(fn) ~= "function" then return false end; BASEUI.modRows[owner] = fn; return true end
function BASEUI.rowsOf(pageId, items, lb)
    for _, r in ipairs(BASEUI.rows[pageId] or {}) do
        local ok, err = pcall(r.fn, items, T, lb)
        if not ok and r.err ~= err then r.err = err; out("!! 玩法 mod %s 的面板行出错：%s", tostring(r.owner), tostring(err)) end
    end
end
function BASEUI.hasMods() local S = FORNET and FORNET.modsys; return S and S.list and #S.list > 0 or false end
-- L3 服务 ui.addPage：mod 自己的一整页（页 id = mod:<名>:<id>），底下自动加"返回"；"已装的玩法"页本 mod 那一栏列出它的页
BASEUI.pages = {}
-- 11-14：玩法 mod 自己的同意项（多人 mp、观战 spec）。这里看得见面板段的 UI（main.lua 末尾的服务表看不见）
function BASEUI.addConsent(owner, d) return UI.addConsent(d, owner) end
function BASEUI.addRoomTag(m, zh, en) if UI.addRoomTag then return UI.addRoomTag(m, zh, en) end end     -- 玩法 mod 往多人房加的玩法：房间列表标签
function BASEUI.lmbDown() if UI.lmbDown then UI.lmbDown() end end     -- 11-14 快速点击：文件末尾的左键钩子经这里（末尾看不见 UI）
function BASEUI.addPage(owner, d)
    if type(d) ~= "table" or type(d.build) ~= "function" then return nil end
    local id = "mod:" .. tostring(owner) .. ":" .. tostring(d.id or (#(BASEUI.pages[owner] or {}) + 1))
    UI.page(id, function(lb, tn, items, page)
        local ok, err = pcall(d.build, items, T, lb, page)
        if not ok then out("!! 玩法 mod %s 的页 %s 出错：%s", tostring(owner), id, tostring(err)) end
        items[#items + 1] = { label = T("返回", "BACK"), act = type(d.back) == "function" and d.back or page(d.back or ("modinfo:" .. tostring(owner))) }      -- d.back = 页名，或自己决定回哪的函数
    end, { "联机 · " .. tostring(d.title or owner), "ONLINE · " .. tostring(d.titleEn or d.title or owner) })
    local l = BASEUI.pages[owner] or {}
    BASEUI.pages[owner] = l
    if UI.pages and UI.pages[id] then UI.pages[id].draw, UI.pages[id].tab, UI.pages[id].card = d.draw, d.tab, d.card end      -- 12-27 card(kit, v)：自己一张小窗，不分大小界面、不铺底（对局中也能弹）；12-23 图形界面里自己画的页（draw(kit, v, lb)）；tab = 算哪个顶栏标签
    if d.top and UI.pages and UI.pages[id] then      -- 12-25 图形界面顶栏多一个标签：top = { 中, 英 }，dot() = 要不要红点
        UI.pages[id].tab = id
        BASEUI.tops[#BASEUI.tops + 1] = { id = id, zh = d.top[1], en = d.top[2], dot = d.dot }
    end
    -- 11-15 用户："我的队伍设置为什么在（已装的玩法）这里，而不是在联机菜单里"：房间里的页（room = true，或返回首页的）不列进玩法详情页
    l[#l + 1] = { id = id, title = d.title, titleEn = d.titleEn, room = d.room == true or d.back == "main" }
    return id
end
function BASEUI.go(pageId)
    local X = EXTCTX
    if not (X and X.NETUI) then return false end
    X.NETUI.page, X.NETUI.sel = pageId, 1
    return true
end
-- 12-27 玩法 mod 自己把某页弹出来 / 收掉（登楼三选一）。正在打字、游戏菜单开着时不弹，返回 false，过会儿再试
function BASEUI.open(pageId, why)
    if NETUI.edit or not (UI.pages and UI.pages[pageId]) then return false end
    if not NETUI.open then
        local okM, menu = pcall(function() return G.menuOpen() end)
        if okM and menu == true then return false end
        UI.netuiSetOpen(true, why or "玩法打开")
    end
    NETUI.page, NETUI.sel = pageId, 1
    return true
end
function BASEUI.close(pageId, why)      -- 只收自己那页
    if not NETUI.open or NETUI.page ~= pageId or NETUI.edit then return false end
    UI.netuiSetOpen(false, why or "玩法收起")
    return true
end
function BASEUI.hide(why) if NETUI.open and not NETUI.edit then UI.netuiSetOpen(false, why or "玩法收起") end end
function BASEUI.shown() return NETUI.open and NETUI.page or nil end      -- 面板开着时是哪一页
-- 12-23 玩法 mod 要玩家输入一段文字（给关卡起名）：fn(输入的字)；取消 / 空着不调
function BASEUI.ask(kind, prompt, init, hint, fn)
    if not UI.editStart then return false end
    UI.editStart(kind or "mod", prompt or "", init or "", hint or "")
    if not NETUI.edit then return false end
    NETUI.edit.fn = fn
    return true
end
-- 12-23 玩法 mod 从自己的页开房：先过服务器 / 协议检查，再切玩法、跑 preset、开 size 人的房
function BASEUI.host(mode, preset, size)
    local mp = BASEHOOK.mp
    if not (mp and mp.setMode) then return false end
    NETUI.ready("mphost", "n=" .. tostring(size or 4) .. "\n", function()
        if not mp.setMode(mode) then return end
        if type(preset) == "function" then
            local ok, err = pcall(preset)
            if not ok then out("!! 玩法 mod 开房：预设出错 %s", tostring(err)); return end
        end
        out("联机面板：从玩法页开房 %s（%s 人）", tostring(mode), tostring(size or mp.cfg.size))
        NETUI.page, NETUI.sel = "main", 1
        if size and mp.sizeFor then mp.sizeFor(size) end      -- 房间页、报给别人的人数也按这个
        netuiCmd("mphost", "n=" .. tostring(size or mp.cfg.size) .. "\n")
    end)
    return true
end
-- 启用开关看 on.txt：第一次显示时读一次、点了按点的记，不每次刷新都开文件
function BASEUI.wanted(S, name)
    if BASEUI.want[name] == nil then
        local f = io.open(S.onFile(name) or "", "r")
        BASEUI.want[name] = f ~= nil
        if f then f:close() end
    end
    return BASEUI.want[name]
end
-- 11-15 用户："这种多个平级的确认会导致界面放不下，要么多一层"、"同意协议和启用应该是一个意思"：
-- "已装的玩法"页每个玩法只占一行，点进 modinfo:<名> 详情页（状态 / 它自己的页 / 启用停用）。
-- 12-22 用户"插件以及联机玩法里的协议可以去掉，只保留是否加载"：条款都在统一协议页（base_consent.lua），这里不列、开关也不动同意记录；
-- 新启用的玩法带来没同意过的项时，下次经服务器联机会再弹一次统一协议
function BASEUI.modState(S, m)
    -- 状态说的是"这次游戏里加载了没有"；点了开关还没重启时不能写成"已停用 / 已启用"（用户 11-19：
    -- "设置启用后这里应该显示未加载，而不是已停用"）。状态和按钮都按同一份 want 算，免得上面写停用、下面按钮也是停用。
    local on = m.state == "on"
    local st = on and T("已加载", "LOADED") or m.state == "off" and T("已停用", "DISABLED") or T("未加载", "NOT LOADED")
    local pend = false
    if m.name ~= "base" then
        local want = BASEUI.wanted(S, m.name)
        pend = want ~= on
        if pend then
            st = want and T("未加载（重启游戏后加载）", "NOT LOADED (LOADS AFTER RESTART)")
                      or T("已加载（重启游戏后停用）", "LOADED (DISABLES AFTER RESTART)")
        end
    end
    return st, pend
end
function BASEUI.modOf(S, name)
    for _, x in ipairs(S and S.status() or {}) do if x.name == name then return x end end
    return nil
end
UI.page("mods", function(lb, tn, items, page)
    local S = FORNET and FORNET.modsys
    local X = EXTCTX or {}
    local C = X.COL or {}
    items[#items + 1] = { label = T("已装的玩法：点击查看说明与开关（更改后重启生效）", "GAME MODES: OPEN ONE FOR INFO / ON-OFF (RESTART TO APPLY)"), col = C.label }
    for _, m in ipairs(S and S.status() or {}) do
        local st, pend = BASEUI.modState(S, m)
        local title = T(m.title or m.name, m.titleEn or m.title or m.name)
        items[#items + 1] = { label = string.format("%s（%s）v%s  %s…", title, m.name, tostring(m.version), st),
                              col = pend and C.orange or m.state == "on" and C.green or C.label, act = page("modinfo:" .. m.name) }
    end
    for _, k in ipairs(S and S.keyTable() or {}) do
        for _, c in ipairs(k.conflicts or {}) do
            items[#items + 1] = { label = string.format(T("键位冲突：%s 请求 %s，已被 %s 占用", "KEY CONFLICT: %s WANTS %s, OWNED BY %s"), tostring(c.owner), k.id, tostring(k.owner)), col = C.orange }
        end
    end
    items[#items + 1] = { label = T("返回", "BACK"), act = page("settings") }
end, { "联机 · 已装的玩法", "ONLINE · GAME MODES" })
UI.pagePrefixReg("modinfo:", function(lb, tn, items, page)
    local S = FORNET and FORNET.modsys
    local X = EXTCTX or {}
    local C = X.COL or {}
    local m = BASEUI.modOf(S, ((X.NETUI and X.NETUI.page) or ""):match("^modinfo:(.+)$"))
    if not m then items[#items + 1] = { label = T("返回", "BACK"), act = page("mods") }; return end
    local st, pend = BASEUI.modState(S, m)
    local on = m.state == "on"
    local want = m.name ~= "base" and BASEUI.wanted(S, m.name) or on
    items[#items + 1] = { label = string.format("■ %s  v%s  %s", T(m.title or m.name, m.titleEn or m.title or m.name), tostring(m.version), st),
                          col = pend and C.orange or on and C.green or C.label }
    if pend then
        items[#items + 1] = { label = "  " .. (want and T("重启游戏后加载", "RESTART THE GAME TO LOAD IT")
                                                    or T("重启游戏后生效", "RESTART THE GAME TO APPLY")), col = C.orange }
    end
    if m.why and m.state ~= "off" then items[#items + 1] = { label = "  " .. tostring(m.why), col = C.orange } end
    for _, pg in ipairs(BASEUI.pages[m.name] or {}) do
        if not pg.room then items[#items + 1] = { label = T(tostring(pg.title or pg.id), tostring(pg.titleEn or pg.title or pg.id)) .. "…", act = page(pg.id) } end
    end
    local fn = BASEUI.modRows[m.name]
    if fn then
        local ok, err = pcall(fn, items, T, lb)
        if not ok then out("!! 玩法 mod %s 的说明行出错：%s", m.name, tostring(err)) end
    end
    if m.name ~= "base" then     -- 基础联机包停了，这个面板也就没了；真要停就删它目录里的 on.txt
        -- 点了还没重启（on.txt 和这次加载状态对不上）时按钮写清是"取消这次启用"，不要写"停用"让人以为在关一个已启用的
        local lbl = want and (on and T("停用（重启生效）", "DISABLE (RESTART)") or T("取消启用", "CANCEL ENABLE")) or T("启用（重启生效）", "ENABLE (RESTART)")
        items[#items + 1] = { label = lbl,
                              act = function()
                                  local f = S.onFile(m.name)
                                  if want then os.remove(f) else fileWrite(f, "") end
                                  BASEUI.want[m.name] = not want
                                  out("玩法 mod %s：%s（重启游戏生效）", m.name, want and "停用" or "启用")
                                  if X.netuiFlash then X.netuiFlash(T("重启游戏生效", "TAKES EFFECT AFTER A RESTART")) end
                              end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), act = page("mods") }
end, { "联机 · 玩法", "ONLINE · GAME MODE" }, function(lb, tn)
    local m = BASEUI.modOf(FORNET and FORNET.modsys, ((EXTCTX and EXTCTX.NETUI and EXTCTX.NETUI.page) or ""):match("^modinfo:(.+)$"))
    return m and (T("联机 · 玩法 · ", "ONLINE · MODE · ") .. T(m.title or m.name, m.titleEn or m.title or m.name)) or T("联机 · 玩法", "ONLINE · GAME MODE")
end)
UI.pagePrefixReg("ext", function(lb, tn, items, page)     -- X1 扩展包（fornet_ext.lua）的页：ext / ext:<名>
    if not ST.ext then return false end
    lb._page = NETUI.page; ST.ext.pageItems(lb, items, page)
end, nil, function() return ST.ext and ST.ext.pageTitle(NETUI.page) or nil end)
UI.pollHooks[#UI.pollHooks + 1] = function(lb) if ST.ext then ST.ext.poll(lb) end end

-- ---- 0.34 本地偏好 PREF：存 net/rules.txt 的任意键（只动自己的键，别的行原样留着；和 NET.dmSet 同一套写法）（→ fornet_core.lua，F3）
PREF = FN.PREF

-- ---- 0.34 "最近"页（TASK_0.34 最终方案 2 / §3.1）：最近一起玩过的人（联机程序本地 history.txt，不上传）+ 开了设置时正在开房的 Steam 好友。
-- F3b-3（docs/FORNET_SPLIT.md）：整段搬到 fornet_ui.lua；RECENT 在这里仍是全局（CONSENT 段 / 隐私说明用）
RECENT = UI.RECENT

-- ---- 0.34 二次确认 CONSENT（TASK_0.34 总原则：任何改模组行为 / 任何数据传输都要玩家同意一次；原来的例外"下线标志"X3 删了）。
-- F3b-4（docs/FORNET_SPLIT.md）：CONSENT 框架 / 文案表 / EXTCTX / OPP 整段搬到 fornet_ui.lua；三个名字在这里仍是全局（文件末尾 ST.ext、隐私说明、pbz_ext 在用）
CONSENT, EXTCTX, OPP = UI.CONSENT, UI.EXTCTX, UI.OPP

-- F3b-5（docs/FORNET_SPLIT.md）：netuiStatus / netuiRows / netuiItems 骨架 / NETUI.step / setMode 搬到 fornet_ui.lua；这里取别名
local netuiStatus, netuiRows = UI.netuiStatus, UI.netuiRows

-- F3b-2（docs/FORNET_SPLIT.md）：鼠标面板 GUI 整段搬到 fornet_ui.lua；这里只取别名
local BG_DOWN, BG_HOVER, BG_NONE, BG_OFF, BG_ROW, BG_SEL = UI.BG_DOWN, UI.BG_HOVER, UI.BG_NONE, UI.BG_OFF, UI.BG_ROW, UI.BG_SEL
local guiBg, guiClicked, guiLabel, guiRoot, guiVis, netuiSetOpen = UI.guiBg, UI.guiClicked, UI.guiLabel, UI.guiRoot, UI.guiVis, UI.netuiSetOpen

return netuiStatus, netuiRows, BG_DOWN, BG_HOVER, BG_NONE, BG_OFF, BG_ROW, BG_SEL, guiBg, guiClicked, guiLabel, guiRoot, guiVis, netuiSetOpen
end
