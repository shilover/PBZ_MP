-- pbz_royale_tier.lua —— 庞镇生存四档难度的纯逻辑（docs/ROYALE_TIERS.md §1–§3）
--
-- 12-01 用户单子：入阵者 / 破局者 / 逆天者 = 原版一周目三段地图（刷那几张图的原版小怪 / Boss，变强靠原版怪物等级，
-- Boss 只掉自己的兵器，宝箱 / 精英从本档随机库掉，材料只掉本档）；六十六天 = 现在的模组加强和掉落，但怪 / Boss 用逆天者的名单。
-- 数据表 pbz_royale_tiers.lua 由 tools/gen_royale_tiers.py 生成（格式见 docs/ROYALE_TIERS.md §5）；这里只读、不猜。
--
-- R = require("pbz_royale_tier")(TD)，TD = 数据表（nil = 读不到：四档都只剩名字，名单为空）
--   R.N / R.DEFAULT / R.valid(n) / R.name(n, en)
--   R.native(n)      一到三档 = true（新掉落规则）；六十六天 false（旧掉落；等级见 R.level）
--   R.listTier(n)    名单用哪一档（六十六天 = 逆天者）
--   R.mobs(n)        小怪 + 精英合成一张表（tier 1 = 普通、tier 3 = 精英，pbz_royale_mobsync.lua 的 recPool 按 tier 分）
--   R.bosses(n)      挑战 Boss + 湮灭 Boss 合成一张表（M_BOSS 线上发的是这张表的下标，各台同一档 → 同一张表）
--   R.challengePool(n) / R.finalPool(n)
--   R.level(n, sec)  这一刻的原版怪物等级（R.LEVELS[n] 起，每 R.LEVEL_STEP_SEC 秒 +1，到顶为止）；没数据 nil
--   R.levelRange(n) → lo, hi；R.levelMaxSec(n) → 到顶要几秒
--   R.bossDrop(n, id) → { kind = "weapon" | "shachi" | "accessory" | "medicine", id = 存档 ID } / nil（没兵器的查 R.BOSS_EXTRA）
--   R.eliteDrop(n, id) → ELITE_DROP[精英 id]（某只精英必掉的一件；kind 可以是 weapon / shachi / accessory / medicine / prop）/ nil
--   R.pool(n) → TIER_POOL[n]（weapon / shachi / med / acc）/ nil；R.mats(n) → 本档材料 ID 列表 / nil
return function(TD)
TD = type(TD) == "table" and TD or {}
-- 12-11 用户"里武林新增一个挑战模式"：第 5 档 挑战（CHALLENGE）= 不限时（无限局那套：30 分钟小怪复活一次）、
-- 等级 1→50（3 分钟 1 级）、全部 Boss 进随机库（同六十六天）、小怪也用三档合起来的；每次进都是全新角色、不保存（pbz_royale_save.lua S.CHALLENGE 单独的槽）
-- 12-11 后来用户"排行榜挑战分单人 / 双人"：第 6 档 = 挑战·双人（玩法和第 5 档一样，只是限 2 人上场、分数 / 击杀两人共享、上双人榜）
-- 12-21 用户"难度排序 1 挑战 2 六十六天 3 收集（入阵 = 收集1 / 破局 = 收集2 / 逆天 = 收集3）""默认改成六十六天"：
--   面板 / 开房菜单按三个大类显示（R.CATS），收集 1–3 是收集下面的子类；档号 1–6 不变（下发 / 房间标签 / 存档都按档号，新旧版本对得上）
local R = { N = 6, DEFAULT = 4, HELL = 3, SIXTYSIX = 4, CHALLENGE = 5, CHALLENGE2 = 6 }
R.CATS = { "chal", "d66", "col" }
function R.cat(n) n = tonumber(n); return (n == 5 or n == 6) and "chal" or n == 4 and "d66" or "col" end
function R.catName(c, en)
    if c == "chal" then return en and "CHALLENGE (PvE)" or "挑战（PvE）" end      -- 12-21 用户"挑战增加 pve、六十六天增加 pvpve"
    if c == "d66" then return en and "66 DAYS (PvPvE)" or "六十六天（PvPvE）" end
    return en and "COLLECT" or "收集"
end
-- 收集子类的名字。12-22 用户：改叫 进度1 / 进度2 / 进度3，不再用游戏难度的称呼（入阵者 / 破局者 / 逆天者只留在注释和生成表里）
function R.colName(n, en)
    n = tonumber(n) or 1
    return string.format(en and "PROGRESS %d" or "进度%d", n)
end
local FALLBACK = { { "入阵者", "WAYFARER" }, { "破局者", "PATHBREAKER" }, { "逆天者", "HELLWALKER" }, { "六十六天", "66 DAYS" },
                   { "挑战·单人", "CHALLENGE SOLO" }, { "挑战·双人", "CHALLENGE DUO" } }
R.data = TD

-- 12-24 用户：里武林挑战、登楼的挑战和 Boss Rush 各有四档难度，只改怪物的血；正常 = 原来的样子，其余三档不上榜。登楼也用这张表
R.EASE = { { 100, "正常", "NORMAL" }, { 75, "简单", "EASY" }, { 50, "极易", "VERY EASY" }, { 25, "Baby", "BABY" } }
function R.easeOk(i) i = tonumber(i); return i and R.EASE[i] and i or 1 end
function R.easeName(i, en) return R.EASE[R.easeOk(i)][en and 3 or 2] end
function R.easeText(i, T)      -- "简单 · 怪物血量 75% · 不上榜"
    local e = R.EASE[R.easeOk(i)]
    if e[1] == 100 then return T(e[2] .. " · 计入排行", e[3] .. " · RANKED") end
    return string.format(T("%s · 怪物生命 %d%% · 不计入排行", "%s · ENEMY HP %d%% · NOT RANKED"), T(e[2], e[3]), e[1])
end
function R.valid(n) n = tonumber(n); return n ~= nil and n % 1 == 0 and n >= 1 and n <= R.N end
function R.name(n, en)
    if R.native(n) then return R.colName(n, en) end
    local row = (TD.NAMES or {})[tonumber(n) or 0] or FALLBACK[tonumber(n) or 0]
    if type(row) ~= "table" then return "?" end
    return tostring(en and (row[2] or row[1]) or row[1])
end
function R.native(n) n = tonumber(n); return n ~= nil and n >= 1 and n <= 3 end
function R.isChallenge(n) n = tonumber(n); return n == R.CHALLENGE or n == R.CHALLENGE2 end
-- 挑战几个人一队（单人 1 / 双人 2）；不是挑战 = nil
function R.chalTeam(n) n = tonumber(n); return (n == R.CHALLENGE and 1) or (n == R.CHALLENGE2 and 2) or nil end
-- 全部 Boss 进随机库的档：六十六天（R.BOSS_ALL66）和挑战
function R.allBosses(n) n = tonumber(n); return (n == R.SIXTYSIX and R.BOSS_ALL66) or R.isChallenge(n) end
-- 和六十六天一样的玩法规则（怪全同阵营、怪物互殴强制关）；掉落 12-15 起按房主选的掉落方式（ROY.lootRandom）
function R.like66(n) n = tonumber(n); return n == R.SIXTYSIX or R.isChallenge(n) end
-- 12-21 用户"六十六天只保留复活次数 / 人数 / 存档，其他都用挑战模式的，固定对抗"：六十六天照挑战的
--   小怪名单（三档合起来、第一批只用前两档）/ 等级 1→50 / 无限时长 / 默认密度 / 固定掉落 / 榕树之心 10% · 50%；
--   复活（不限次数、倒下清分）、人数（房主定）、存档（庞镇存档）、不上排行榜照旧；模式固定对抗（挑战固定合作）
function R.chalRules(n) n = tonumber(n); return n == R.SIXTYSIX or R.isChallenge(n) end
function R.listTier(n)
    n = tonumber(n)
    if n == R.SIXTYSIX or R.isChallenge(n) then return R.HELL end
    return R.valid(n) and n or nil
end
local function tierRow(n)
    local k = R.listTier(n)
    return k and (TD.TIERS or {})[k] or nil
end

local function shortCls(path)
    if type(path) ~= "string" then return nil end
    local s = path:match("%.([%w_]+)$") or path:match("([%w_]+)$")
    return s and (s:gsub("_C$", "")) or nil
end
-- 名单缓存（数据表只读，按档算一次）
local mobCache, bossCache = {}, {}
-- 12-23 用户"一起去掉"：机灵鬼（BP_Monster_Vessel_Child）原版只由大娘亲召出来（GA_SummonPassive_Vessel_Giant），
-- 一出生就挂 GE_Vessel_Child_LockHealth，单独刷出来打不死（游戏里连砍十几刀一滴血不掉）。大娘亲自己召的不受影响。
-- 刷怪按名单下标抽，同一个房间两边都要新版，不然同一只怪两边种类不一样
R.MOB_REMOVE = { BP_Monster_Vessel_Child = true }
function R.mobs(n)
    local all = R.chalRules(n)      -- 12-11 挑战 / 12-21 六十六天：一到三档的小怪 / 精英合起来（按蓝图路径去重）
    local k = all and "all" or R.listTier(n)
    if not k then return {} end
    if mobCache[k] then return mobCache[k] end
    local rows, out, seen = {}, {}, {}
    if all then for t = 1, R.HELL do rows[#rows + 1] = (TD.TIERS or {})[t] or {} end
    else rows[1] = tierRow(k) or {} end
    for _, field in ipairs({ "mobs", "elites" }) do
        for ri, row in ipairs(rows) do
            for _, m in ipairs(row[field] or {}) do
                if type(m) == "table" and type(m.path) == "string" and not seen[m.path] and not R.MOB_REMOVE[m.id or shortCls(m.path)] then
                    seen[m.path] = true
                    out[#out + 1] = { tier = field == "elites" and 3 or 1, id = m.id or shortCls(m.path), name = m.name or shortCls(m.path),
                                      path = m.path, map = m.map, lv = m.lv, src = all and ri or nil }      -- 12-21：挑战记来自哪一档（第一批只用前两档）
                end
            end
        end
    end
    mobCache[k] = out
    return out
end
-- Boss 记录补成引擎 / 旧代码要的样子：cls（按类找）、spawner（这局去重用，没有原出生点就用 id）
R.COMPANION_MAX = 3
-- 随从（12-27 用户：小雪出场带着一批怪，"也算成小雪boss内的东西一起出来"）。原版由她的 GA_SummonPassive_XiaoXue 召 7 种疯妇各一只
-- （…_ForXiaoXue 那几份和她共用一条血，模组里没见她召出来过），这里用同样 7 种的普通版本，跟她一起刷。
-- 记录的 escort = 全部（登楼用，pbz_tower_rules.lua addEscort）；里武林一个 Boss 只有 COMPANION_MAX 个同伴位置，带前 3 种。前面的更能打
R.ESCORT = { BP_Monster_XiaoXue = { "BigKnife", "RongZhuang", "TwinHoe", "Dart", "Fuhuai", "Hoe", "Molotov" } }
R.ESCORT_PRE = "BP_Monster_FemaleThug_"
-- 大师兄（12-28 用户：一阶段还有一批小怪和他配合）：原版七星剑阵一阶段 = 他 + 6 个 HuaShan_White（二阶段是绝望剑意 + 红衣女剑客）。
-- 轮流主攻走游戏自己的 MetaAI（AI 控制器那层），不靠关卡刷怪点。这种不在小怪名单里，写全
R.ESCORT.BP_Monster_HuaShan_Blue = { n = 6, id = "BP_Monster_HuaShan_White", name = "七星弟子",
    path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_White.BP_Monster_HuaShan_White_C", map = "ZhengDaoDaYing" }
local function escortOf(id)
    local e = R.ESCORT[id]
    if not e then return nil end
    local by, o = {}, {}
    if e.path then      -- 同一种来几只
        for i = 1, e.n do o[i] = { id = e.id, cls = e.id, name = e.name, path = e.path, map = e.map } end
        return o
    end
    for t = 1, R.HELL do
        local row = (TD.TIERS or {})[t] or {}
        for _, f in ipairs({ "mobs", "elites" }) do for _, m in ipairs(row[f] or {}) do local c = shortCls(m.path); if c and not by[c] then by[c] = m end end end
    end
    for _, k in ipairs(e) do
        local m = by[R.ESCORT_PRE .. k]
        if m then o[#o + 1] = { id = R.ESCORT_PRE .. k, cls = R.ESCORT_PRE .. k, name = m.name, path = m.path, map = m.map } end
    end
    return #o > 0 and o or nil
end
local bossRec
function bossRec(b, final)
    if type(b) ~= "table" or type(b.path) ~= "string" then return nil end
    local cls = shortCls(b.path)
    local id = b.id or cls
    -- done_hp（可选，0–1）：血量比例到这里就算打完（可能打不死的剧情 Boss，§4.2 / §5；pbz_royale_mobsync.lua MS.doneFrac）
    local dh = tonumber(b.done_hp)
    if not (dh and dh > 0 and dh < 1) then dh = nil end
    -- companions（可选）：同场地一起生成的同伴（双 Boss，比如大师兄 + 红衣女剑士）；最多 COMPANION_MAX 个，各自可带 done_hp
    local comps
    if type(b.companions) == "table" then
        for _, c in ipairs(b.companions) do
            local r = bossRec(c, false)
            if r and #(comps or {}) < R.COMPANION_MAX then r.companion = true; r.companions = nil; comps = comps or {}; comps[#comps + 1] = r end
        end
    end
    local esc = escortOf(id)
    for _, c in ipairs(esc or {}) do
        if #(comps or {}) < R.COMPANION_MAX then
            local r = bossRec(c, false)
            r.companion, r.escort = true, true
            comps = comps or {}; comps[#comps + 1] = r
        end
    end
    return { escort = esc, id = id, name = b.name or id, path = b.path, cls = b.cls or cls, spawner = b.spawner or id, map = b.map, world = b.world,
             kind = b.kind, final = final or nil, done_hp = dh, companions = comps }
end
-- 12-10 用户"66 天难度的 Boss 库改成全 Boss"：六十六天 = 一到三档的普通 Boss 合起来 + 湮灭 Boss 合起来（按 id 去重）；
-- 小怪 / 精英照旧用逆天者的。名单下标会通过 M_BOSS 发出去，所以六十六天房间两边都要新版
-- 12-21 用户"紫冥剑应该是左殇掉的"：生成表里没有左殇（竹林古屋不在庞镇、结局形态在 BOSS_SKIP），手加进逆天者湮灭 Boss。
-- 用竹林古屋那场的形态（BP_Monster_ZuoShang），不是结局形态；没在庞镇实测过能不能正常生成 / 打死。
-- 名单下标经 M_BOSS 发出去，逆天者 / 六十六天 / 挑战房两边都要新版。
R.EXTRA_FINALS = {
    [3] = {
        { id = "BP_Monster_ZuoShang", name = "“组织”冥主：左殇", path = "/PBZCombatAsset/ActorData/Mobs/054_ZuoShang/BP_Monster_ZuoShang.BP_Monster_ZuoShang_C",
          map = "ZhuLinGuWu", world = "PBZ_WP_ZhuLinGuWu", kind = "gate" },
    },
}
-- 个别 Boss 的 1 级攻击底数，里武林和登楼共用（12-23 用户：竹林左殇降到和另外两个左殇一样）。原版他攻击 300 / 杀气攻击 150，别的 Boss 都在 130 以内
R.BOSS_LV1 = { BP_Monster_ZuoShang = { Attack = 120, ShachiAttack = 120 } }      -- 游戏里读到另外两个就是 120 / 120
function R.bossLv1(id, k, v) local t = R.BOSS_LV1[id]; return t and t[k] and math.min(v, t[k]) or v end
R.BOSS_ALL66 = true
-- 12-21 用户"可"：冷荼（BP_Monster_LengTu）是断魂崖剧情车轮战——技能只在刷怪器 InitTags 里解锁、AI 要出场传送技能加"开始战斗"标签才动，
-- 之后 4 个阶段召别的 Boss、召唤物活着时本体无敌；模组直接生成只会发呆，生成时还把游戏弄崩过一次（12-21 19:24）。从所有名单拿掉，
-- 它原来配的幽冥鬼药改成湮灭 Boss 掉（pbz_royale_kit.lua K.FINAL_OWN_EXTRA）。名单下标经 M_BOSS 发出去，两边都要新版
R.BOSS_REMOVE = { BP_Monster_LengTu = true }
-- 12-22 用户：结局的 2 只左殇当隐藏 Boss（挑战 / 六十六天通用）：杀死 3 只湮灭 Boss 后刷一阶段，一阶段打死后原地刷二阶段，
-- 二阶段打死给 200 分 + 100 万意识尘埃 + 10 把武器 + 10 把影武 + 10 个铸魂材料（ROY.hiddenStep / KIT.hiddenDrop）
R.HIDDEN = {
    { id = "BP_Monster_ZuoShang_Ending", name = "“组织”冥主：左殇（隐藏 · 一阶段）",
      path = "/PBZCombatAsset/ActorData/Mobs/054_ZuoShang/BP_Monster_ZuoShang_Ending.BP_Monster_ZuoShang_Ending_C",
      cls = "BP_Monster_ZuoShang_Ending", map = "ZhuLinGuWu", world = "PBZ_WP_ZhuLinGuWu", kind = "gate" },
    { id = "BP_Monster_ZuoShang_P2", name = "“组织”冥主：左殇（隐藏 · 二阶段）",
      path = "/PBZCombatAsset/ActorData/Mobs/076_ZuoShang_P2/BP_Monster_ZuoShang_P2.BP_Monster_ZuoShang_P2_C",
      cls = "BP_Monster_ZuoShang_P2", map = "ZhuLinGuWu", world = "PBZ_WP_ZhuLinGuWu", kind = "gate" },
}
-- 12-27 用户"把 2 阶段 boss 都放入守底""荒行子提到逆天里""（登楼和里武林）都改"：湮灭（守底）Boss 只留原版有二阶段的，没有二阶段的 7 只改当途中 Boss。
-- 魔渊例外，留在逆天者湮灭：用户"虽然是单阶段，但是难度不比双阶段 boss 低"（1 级血 12000，守底里最高）
-- { 归哪一档, 是不是湮灭 }。生成表 pbz_royale_tiers.lua 不动，在这里改；掉落按 Boss 认，跟着走。竹林左殇（紫冥剑只有他掉）仍是逆天者湮灭
-- 名单下标经 M_BOSS 发出去，里武林两边都要新版
R.BOSS_MOVE = {
    BP_Monster_MoTian_LongZhu_01 = { 1, false }, BP_Monster_MoTian_LongZhu_03 = { 1, false }, BP_Monster_YuCong_FirstTime = { 1, false },
    BP_Monster_Scavenger = { 2, false },
    BP_Monster_MoTian_LongZhu_04 = { 3, false }, BP_Monster_MoTian_LongZhu_02 = { 3, false }, BP_Monster_MengHua = { 3, false },
    BP_Monster_PowerMan = { 3, true }, BP_Monster_MBoss = { 3, true },
    -- 12-27 用户"用断肠换"：风雪刀客游戏里读到 1 级血 12000（12-01 按表上的 8000 挪到破局者，挪错了），和断肠（9000）对换，都还是途中 Boss
    BP_Monster_FengXueDaoKe = { 3, false }, BP_Monster_GuiChai_Cyan_ShuangYue = { 2, false },
}
-- 原版的二阶段：每个阶段都是单独的蓝图，一阶段死了要自己刷（docs/ROYALE_TIERS.md §4.1）。几条 = 几只一起上（玉琮，用户：后面三只是一个阶段的三 Boss）
-- 登楼的守底层用（pbz_tower_rules.lua addGuard）；里武林只刷一阶段。名字取自游戏文本 BossName_*
R.PHASE2 = {
    BP_Monster_HookMan = { { id = "BP_Monster_HookMan_P2", name = "追命：六绝凶镰", en = "The Hunt, Sixfold Scythe", path = "/PBZCombatAsset/ActorData/Mobs/051_HookMan_P2/BP_Monster_HookMan_P2.BP_Monster_HookMan_P2_C", cls = "BP_Monster_HookMan_P2" } },
    BP_Monster_ChiLian = { { id = "BP_Monster_ChiLian_P2", name = "白赤练：献祭之蛇", en = "Bai Chilian, the Sacrificial Serpent", path = "/PBZCombatAsset/ActorData/Mobs/065_ChiLian_P2/BP_Monster_ChiLian_P2.BP_Monster_ChiLian_P2_C", cls = "BP_Monster_ChiLian_P2" } },
    BP_Monster_MuXiaoKui = { { id = "BP_Monster_MuXiaoKui_P2", name = "“组织”少主：沐小葵（二阶段）", en = "Mu Xiaokui, Young Mistress of the Order (Phase 2)", path = "/PBZCombatAsset/ActorData/Mobs/064_MuXiaoKui_P2/BP_Monster_MuXiaoKui_P2.BP_Monster_MuXiaoKui_P2_C", cls = "BP_Monster_MuXiaoKui_P2" } },
    BP_Monster_GuiChai_Red = { { id = "BP_Monster_GuiChai_Red_P2", name = "火流星：磷火意识", en = "Blaze, Phosphor Consciousness", path = "/PBZCombatAsset/ActorData/Mobs/075_GuiChai_Red_P2/BP_Monster_GuiChai_Red_P2.BP_Monster_GuiChai_Red_P2_C", cls = "BP_Monster_GuiChai_Red_P2" } },
    BP_Monster_ChangHong_Spear = { { id = "BP_Monster_ChangHong_P2", name = "长鸿：雷电枪骑", en = "Chang Hong, the Thunder Lancer", path = "/PBZCombatAsset/ActorData/Mobs/053_ChangHong_P2/BP_Monster_ChangHong_P2.BP_Monster_ChangHong_P2_C", cls = "BP_Monster_ChangHong_P2" } },
    BP_Monster_LionDancer = { { id = "BP_Monster_LionDancer_P2", name = "舞狮尊主的最后一舞", en = "The Lion Dance Grandmaster's Final Dance", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_LionDancer_P2.BP_Monster_LionDancer_P2_C", cls = "BP_Monster_LionDancer_P2",
        -- 跳桩（12-27 用户：经典，要复现）：木桩是他自己立的，但要关卡里有这个"舞狮区域"才知道立在哪；玩家处决小狮子抢下狮头，戴着才能上桩
        stage = "/Game/PBZContent/Blueprint/TriggerVolume/BP_LionDance_Area.BP_LionDance_Area_C", stageScale = 9,      -- 原大小 10 米见方；要盖住整个场地还有余：人和桩出了这个范围，游戏就收走上桩的能力（12-27 用户实测上不去）
        perch = "CharacterState.AbilityState.LionDancer.OnPole",
        head = "CharacterState.HasTempWeapon.HouHouHouHead", feet = "GA_LionDancer_P2_PolePassive_C",      -- 玩家戴着抢来的狮头
        kids = "DaTouWaWa_HouHouHou", kidsHp = 0.5,      -- 他召的小狮子：跟着这层的等级，血再乘多少
        -- 抢来的狮头是临时武器，没有等级：伤害倍率跟着这层的兵器等级乘上去，再乘 gearX（12-27 用户上手试的：只跟等级要 20 口才破防、×2 还嫌少、×3 刚好）
        gearX = 3,
        gear = "/PBZCombatAsset/ActorData/Players/Hun/Weapon/Temp_HouHouHouHead/Weapon_Hun_Temp_HouHouHouHead.Weapon_Hun_Temp_HouHouHouHead" } },
    BP_Monster_HuaShan_Blue = { { id = "BP_Monster_HuaShan_JianOu", name = "大师兄的绝望剑意", en = "Chief Disciple, Sword of Despair", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_JianOu.BP_Monster_HuaShan_JianOu_C", cls = "BP_Monster_HuaShan_JianOu" } },
    BP_Monster_MBoss = { { id = "BP_Monster_MBossVariants", name = "荒行子：撕裂锯轮", en = "Huangxing, the Whirling Executioner", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_MBossVariants.BP_Monster_MBossVariants_C", cls = "BP_Monster_MBossVariants" } },
    BP_Monster_LeiDang = { { id = "BP_Monster_LeiDang_P2", name = "雷当：独臂虎", en = "Lei Dang, One-Armed Tiger", path = "/PBZCombatAsset/ActorData/Mobs/050_LeiDang_P2/BP_Monster_LeiDang_P2.BP_Monster_LeiDang_P2_C", cls = "BP_Monster_LeiDang_P2" } },
    BP_Monster_PowerMan = { { id = "BP_Monster_PowerMan_P2", name = "力者：石破天惊之态", en = "The Crusher, Earthshattering Form", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_PowerMan_P2.BP_Monster_PowerMan_P2_C", cls = "BP_Monster_PowerMan_P2" } },
    BP_Monster_YuCong_P1 = { { id = "BP_Monster_YuCong_WuLi", name = "“玉琮”：钢刃", en = "Steel Yucong", path = "/PBZCombatAsset/ActorData/Mobs/YuCong/BP_Monster_YuCong_WuLi.BP_Monster_YuCong_WuLi_C", cls = "BP_Monster_YuCong_WuLi" },
        { id = "BP_Monster_YuCong_Bing", name = "“玉琮”：寒冰", en = "Frost Yucong", path = "/PBZCombatAsset/ActorData/Mobs/YuCong/BP_Monster_YuCong_Bing.BP_Monster_YuCong_Bing_C", cls = "BP_Monster_YuCong_Bing" },
        { id = "BP_Monster_YuCong_HunDun", name = "“玉琮”：混沌", en = "Chaos Yucong", path = "/PBZCombatAsset/ActorData/Mobs/YuCong/BP_Monster_YuCong_HunDun.BP_Monster_YuCong_HunDun_C", cls = "BP_Monster_YuCong_HunDun" } },
}
local function rowOf(t, field)      -- 第 t 档的 bosses / finals，BOSS_MOVE 改过的；原来的在前、挪进来的在后
    local out, late = {}, {}
    for k = 1, R.HELL do
        local row = (TD.TIERS or {})[k] or {}
        for _, f in ipairs({ "bosses", "finals" }) do
            for _, b in ipairs(row[f] or {}) do
                local mv = R.BOSS_MOVE[b.id]
                local tk, tf = mv and mv[1] or k, f
                if mv then tf = mv[2] and "finals" or "bosses" end
                if tk == t and tf == field then local l = (k == t and f == field) and out or late; l[#l + 1] = b end
            end
        end
    end
    for _, b in ipairs(late) do out[#out + 1] = b end
    return out
end
function R.bosses(n)
    local all = R.allBosses(n)
    local k = all and "all" or R.listTier(n)
    if not k then return {} end
    if bossCache[k] then return bossCache[k] end
    local tiers = {}
    if all then for t = 1, R.HELL do tiers[#tiers + 1] = t end else tiers[1] = k end
    local out, seen = {}, {}
    for _, field in ipairs({ "bosses", "finals" }) do
        for _, t in ipairs(tiers) do
            local list = rowOf(t, field)
            if field == "finals" then for _, b in ipairs(R.EXTRA_FINALS[t] or {}) do list[#list + 1] = b end end
            for _, b in ipairs(list) do
                local r = not R.BOSS_REMOVE[b.id] and bossRec(b, field == "finals") or nil
                if r and not seen[r.id] then seen[r.id] = true; out[#out + 1] = r end
            end
        end
    end
    -- 12-22 隐藏 Boss（结局左殇一 / 二阶段）：接在每张名单最后（下标经 M_BOSS 发，各台同一档同一张表；前面的下标不变），
    -- 不进挑战 / 湮灭 Boss 池，只由 ROY.hiddenStep 按规则排
    for _, h in ipairs(all and R.HIDDEN or {}) do      -- 只有三档合起来的名单（六十六天 / 挑战）带
        local r = {}
        for kk, v in pairs(h) do r[kk] = v end
        r.hidden, r.final = true, false
        out[#out + 1] = r
    end
    bossCache[k] = out
    return out
end
function R.challengePool(n) local o = {}; for _, b in ipairs(R.bosses(n)) do if not b.final and not b.hidden then o[#o + 1] = b end end; return o end
function R.finalPool(n) local o = {}; for _, b in ipairs(R.bosses(n)) do if b.final and not b.hidden then o[#o + 1] = b end end; return o end

-- 12-03 用户定：等级区间不再用生成表里的原版区域等级（那份 level 留着当参考），固定为
-- 入阵者 1→8、破局者 9→16、逆天者 17→24、六十六天 25→50；3 分钟涨 1 级（和对局时长无关）
R.LEVELS = { { 1, 8 }, { 9, 16 }, { 17, 24 }, { 1, 50 }, { 1, 50 }, { 1, 50 } }      -- 12-21 六十六天改成同挑战 1 → 50
--      -- 第 5 / 6 档 = 挑战单人 / 双人（12-11）：1 → 50
R.LEVEL66 = R.LEVELS[4]
R.LEVEL_STEP_SEC = 180
function R.levelRange(n)
    n = tonumber(n)
    if n ~= R.SIXTYSIX and not R.isChallenge(n) and not (R.native(n) and tierRow(n)) then return nil end      -- 一到三档没数据表 = nil（照旧走模组加强）
    local lv = R.LEVELS[n]
    if not lv then return nil end
    return lv[1], lv[2]
end
function R.levelMaxSec(n)
    local lo, hi = R.levelRange(n)
    return lo and (hi - lo) * R.LEVEL_STEP_SEC or nil
end
function R.level(n, sec)
    local lo, hi = R.levelRange(n)
    if not lo then return nil end
    local step = math.floor(math.max(0, tonumber(sec) or 0) / R.LEVEL_STEP_SEC + 1e-9)
    return math.min(hi, lo + step)
end
-- 12-10 用户"不掉兵器的 Boss 也给它们配点东西，看起来有关联性的"：原版没有兵器掉落的 Boss 手配一件饰品 / 药。
-- 生成表 BOSS_DROP 查不到才用这张（pbz_royale_tiers.lua 是生成的，别往那里写）；不受本档随机库限制，已经有了照样换本档材料
R.BOSS_EXTRA = {
    -- 入阵者
    BP_Monster_QiShu_Huo = { kind = "accessory", id = "AC_ResistFire" },             -- 灭法之法：炎茹 → 辟火符
    BP_Monster_TieGui = { kind = "accessory", id = "AC_ResistNonBreak" },             -- 少主护卫：铁鬼 → 坚岩护腕
    BP_Monster_MoTian_LongZhu_01 = { kind = "accessory", id = "AC_PerfectFrame" },    -- 金面具黑衣人 → 浑源经脉仪
    BP_Monster_MoTian_LongZhu_03 = { kind = "accessory", id = "AC_Counter" },         -- 金面具黑衣人 · 第二试炼 → 反击护腕
    BP_Monster_YuCong_FirstTime = { kind = "accessory", id = "AC_HeavyAttackDamage" },-- 三张脸的诡异魔偶 → 残破容器
    -- 破局者
    BP_Monster_GuiChai_Yellow_ShuangGou = { kind = "accessory", id = "AC_BreakAttack" }, -- 鬼差高手：勾魂 → 追杀令
    BP_Monster_HuoDaoDuiZhang = { kind = "medicine", id = "Medicine_ShachiAttack" },  -- 火刀：祝原 → 杀气溶血催化剂
    BP_Monster_GuWanYue = { kind = "accessory", id = "AC_ShachiCool" },               -- 女妖骨婉约 → 胭脂盒
    BP_Monster_Maddoctor_Elite = { kind = "medicine", id = "Medicine_AdditionalRecover" }, -- 神医：谢秋冬 → 济生神药
    BP_Monster_QiShu_Lei = { kind = "accessory", id = "AC_ResistThunder" },           -- 灭法之法：雷婷 → 避雷符
    BP_Monster_HuaShan_RedTroop_BigBro = { kind = "medicine", id = "Medicine_Attack" }, -- 悲痛欲绝的阿瑾 → 悲鸣药
    BP_Monster_QiShu_Du = { kind = "accessory", id = "AC_Poison" },                   -- 灭法之法：蛊鹤 → 猛毒袋
    BP_Monster_YanQianSui = { kind = "accessory", id = "AC_Shachi" },                 -- 琴女烟千岁 → 弦音护符
    BP_Monster_LionDancer = { kind = "accessory", id = "AC_Ignite" },                 -- 舞狮尊主：烈焰 → 瑞狮火球
    BP_Monster_EMei_Sword_JianZhen = { kind = "accessory", id = "AC_AnimMovement" },  -- 红衣女剑客（剑阵同伴）→ 舞扇
    BP_Monster_Scavenger = { kind = "medicine", id = "RongQi" },                      -- 活人偶清道夫 → 容器维护液体
    -- 逆天者
    BP_Monster_XiaoXue = { kind = "accessory", id = "AC_ResistPoison" },              -- 吞噬尸体的小雪 → 食物防腐罐
    BP_Monster_MobMan_Elite = { kind = "accessory", id = "AC_Attack" },               -- 癫狂暴徒：铁杀 → 筋力绑带
    BP_Monster_YanYan_Club = { kind = "accessory", id = "AC_RandomDrink" },           -- 疯婆子奎艳艳 → 开光玉佩
    BP_Monster_YingMei_RedShadowBoneBlade = { kind = "accessory", id = "AC_Bleed" },  -- 赤影骨刃：囚锋 → 雪与血
    BP_Monster_QiShu_Bing = { kind = "accessory", id = "AC_ResistIce" },              -- 灭法之法：寒岁 → 防冰符
    BP_Monster_MoTian_LongZhu_02 = { kind = "accessory", id = "AC_TimerEndure" },     -- 金面具黑衣人 · 第三试炼 → 百战魔躯
    BP_Monster_MoTian_LongZhu_04 = { kind = "accessory", id = "AC_UltimateCharge" },  -- 金面具黑衣人 · 第四试炼 → 无名大师的扳指
    BP_Monster_MoTian = { kind = "accessory", id = "AC_ShachiWeapon" },               -- 暗魔天堡之主：魔渊 → 暗源方块
}
-- 12-21 用户：兵器归还给原版的 Boss（生成表里没有的手补，先于生成表 BOSS_DROP）
R.BOSS_DROP_FIX = {
    BP_Monster_GuiChai_Yellow_ShuangGou = { kind = "weapon", id = "DualHook", how = "kill" },  -- 鬼差高手：勾魂 → 别离残钩（原版勾魂那组怪清完掉）
    BP_Monster_ZuoShang = { kind = "weapon", id = "ZiMingJian", how = "story" },           -- “组织”冥主：左殇 → 紫冥剑（原版打完左殇给）
}
-- 挪给 Boss 的兵器不再从精英 / 宝箱随机库掉（12-21 用户"现在拿掉"：紫冥剑也拿掉，只有左殇掉）
R.POOL_REMOVE = { DualHook = true, ZiMingJian = true }
function R.bossDrop(n, id)
    if not R.native(n) or id == nil then return nil end
    local f = R.BOSS_DROP_FIX[id]
    if f then return { kind = f.kind, id = f.id, how = f.how } end
    local d = (TD.BOSS_DROP or {})[id]
    if type(d) == "table" and (d.kind == "weapon" or d.kind == "shachi") and type(d.id) == "string" then
        return { kind = d.kind, id = d.id, how = d.how }
    end
    local x = R.BOSS_EXTRA[id]
    if x then return { kind = x.kind, id = x.id, how = "extra" } end
    return nil
end
-- 12-01 数据会话补的表：一到三档精英死了先给这一件（再照常从 TIER_POOL 抽）；六十六天不用
-- 数据表的 kind 用 TIER_POOL 的类别名（acc / med）；局内背包认 accessory / medicine
local DROP_KIND = { weapon = "weapon", shachi = "shachi", accessory = "accessory", acc = "accessory", medicine = "medicine", med = "medicine", prop = "prop" }
function R.eliteDrop(n, id)
    if not R.native(n) or id == nil then return nil end
    local d = (TD.ELITE_DROP or {})[id]
    local kind = type(d) == "table" and DROP_KIND[d.kind]
    if not kind or type(d.id) ~= "string" then return nil end
    return { kind = kind, id = d.id, n = tonumber(d.n) or 1 }
end
local poolCache = {}
function R.pool(n)
    if not R.native(n) then return nil end
    n = tonumber(n)
    if poolCache[n] then return poolCache[n] end
    local src = (TD.TIER_POOL or {})[n]
    if not src then return nil end
    local out = {}
    for kind, ids in pairs(src) do
        local l = {}
        for _, id in ipairs(ids) do if not R.POOL_REMOVE[id] then l[#l + 1] = id end end
        out[kind] = l
    end
    poolCache[n] = out
    return out
end
function R.mats(n)
    if not R.native(n) then return nil end
    local row = (TD.TIERS or {})[tonumber(n)]
    return row and row.mats or nil
end
-- 一行摘要（日志 / 面板）
function R.summary(n)
    local k = R.listTier(n)
    if not k then return "?" end
    local lo, hi = R.levelRange(n)
    return string.format("%s：小怪 %d / Boss %d / 湮灭 Boss %d，原版等级 %s–%s（3 分钟 1 级）%s", R.name(n), #R.mobs(n), #R.challengePool(n), #R.finalPool(n),
        tostring(lo), tostring(hi), R.native(n) and "" or "（三档小怪 + 全部 Boss）")
end
return R
end
