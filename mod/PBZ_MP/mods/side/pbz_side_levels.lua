-- pbz_side_levels.lua —— 横版的关卡：场景怎么连、每一波在哪、刷什么（docs/SIDE_SCROLL.md）
-- 场景 = { id, name, en, lane = 路名（pbz_side_lanes.lua；没有 = 测试场地那条直带子）, waves, next = 下一个场景（两个 = 岔路：第一个走里侧、第二个走外侧）}
-- 一波 = { lo, hi = 左右边界, go = 走到哪触发（没写 = 一进来就刷）, mobs = { { 沿路多远, 往里多远, 种类 }, … }, boss = { 沿路, 往里, 种类 } }，都是厘米
-- 小岔路：doors = { { s = 沿路多远, side = 1 往里 / -1 往外, to = 场景 } }；那个场景写 side = true，打完从右边出来回原处。chest = { 沿路, 往里 }
-- 小怪第 4 项 "E" = 精英（血更厚、掉固定的东西）。掉什么在 pbz_side_loot.lua：关卡.场景.elite / chest / boss
-- near = 镜头到路这段距离，前几成里的东西不画（默认 0.6；大了画面底边会露出地面的切口）。pitch = 镜头俯角（不写用整关的）。deep = 进场时地面低于路多少算桥面还没加载（默认 130，这两处平时只差二十来厘米）
-- lvl = 这一大关普通难度的怪物等级；next（大关卡之间）= 过关后开放哪几关（断魂山 → 云顶擂台要凑够英雄帖，gate = 要几张）
-- 暗路：doors 里那条写 secret = 大关，场景里也写 secret = 大关（不写 side）：进去就不回来，打完直接去那一关；boss 第 4 项 = 血乘几倍，more = 一起上的其他 Boss
-- letter = { 沿路, 1 往里 / -1 往外 }：藏英雄帖的地方（文件末尾排的）
-- 种类 = 蓝图名去掉 BP_Monster_，没写 = 从小怪名单里轮着来
return function(MAPS)
local function W(c, mobs, boss, more)      -- 以 c 为中心的一波：左右各 9.5 米，走到中心前 4.5 米触发
    local d = { lo = c - 950.0, hi = c + 950.0, go = c - 450.0, mobs = {} }
    for i, m in ipairs(mobs or {}) do d.mobs[i] = { c + m[1], m[2], m[3], m[4] } end
    if boss then d.boss = { c + boss[1], boss[2], boss[3], boss[4] } end
    if more then d.more = {}; for i, b in ipairs(more) do d.more[i] = { c + b[1], b[2], b[3], b[4] } end end
    return d
end
local SWORD, SPEAR, CLUB, SHIELD, AXES, ROCK = "MaleThug_Sword_Blue", "MaleThug_Spear_Blue", "MaleThug_Club_Yellow", "MaleThug_Sword_Blue_Shield", "MaleThug_TwinAxe", "MaleThug_Throw_Rock_Blue"
local HOE, HOES, BOW, MASK, LANCE, GHOST, BRONZE, BIG = "FemaleThug_Hoe", "FemaleThug_TwinHoe", "ArrowMan_Bow", "HuaShan_Normal_White", "SpearMan_Spear_White", "GuiChai_Black_TwinBlade", "HuoTongRen_Fist", "MaleThug_BigShield"
local BLADE, HAMMER, DRUM, SONG, DOLL, WHITE = "GuiChai_Black_TwinBlade", "DaTouWaWa_HaHaHa_Sword", "DaTouWaWa_HeiHeiHei_LingGu", "FemaleDoll_GeNv", "MaleDoll_Weaponless", "GuiChai_White"
local CAPTAIN, PIKE, TWIN, PURPLE, THIEF, SHIELDOLL = "HuaShan_Normal_Blue", "SpearMan_Spear_Blue", "HuaShan_TwinSword", "SpearMan_Purple", "FeiZei_Normal", "MaleDoll_QiangDun"
local WATER, FORK, LONG, ROD, NET, DROWN, GOLD, STAFF = "BaiheDisciple_Knife", "AquaKiller_YuCha", "AquaKiller_ZhaoDao", "BaiheDisciple_FishRod", "BaiheDisciple_FishingNet", "FeiZei_NiShuiZei", "HuoJinRen_Fist", "HuoJinRen_TongGun"
local GUNNER, REAPER = "HuWei", "YingMei_Cyan"
local function DUEL(boss) return { { lo = 100.0, hi = 3650.0, go = 700.0, mobs = {}, boss = { 2300.0, 0.0, boss } } } end      -- 擂台：整段只有一个 Boss
local FIRE, BUTCHER, TAMER = "FemaleThug_Molotov", "RenTuZi", "DogTamer"

local LEVELS = {
    ORDER = { "xigu", "fuji", "lujia", "zheng", "meigu", "town", "yiji", "houjie", "wharf", "ximeng", "deng", "zhulin", "duanya", "shan", "sky" },      -- 大关卡的顺序（第一个一直开着，后面的过了前一关才开）
    -- 手感测试：西谷上空那块场地
    arena = { arena = true, first = "arena", name = "横版过关", en = "SIDE-SCROLLER", hint = "清掉敌人，向右前进", hintEn = "Clear the way and head right", scenes = {
        arena = { name = "测试场地", en = "TEST ARENA", start = -1700.0, waves = {
            { lo = -1900.0, hi = -500.0, mobs = { { -900.0, 0.0 }, { -720.0, 110.0 }, { -640.0, -110.0 } } },
            { lo = -1050.0, hi = 700.0, go = -300.0, mobs = { { 250.0, 90.0 }, { 450.0, -90.0 }, { -950.0, 80.0 }, { -950.0, -100.0 } } },      -- 前后夹击：看会不会朝错边
            { lo = 200.0, hi = 1900.0, go = 850.0, boss = { 1550.0, 0.0 } },
        } },
    } },
    -- 第一大关：主线第一张地图。主路五个场景、两次岔路；每个场景还有一条小岔路（推着往里 / 往外走进去，宝箱在里面，出来回原处）
    --   溪口 → 营地 / 乱石滩 → 崖道（残钢）→ 荒冢（新娘阿花）/ 溪湾（彭猛）→ 红绫滩（追命）
    xigu = { first = "mouth", steps = 5, lvl = 10, name = "悲泣溪谷", en = "WEEPING CREEK VALLEY", level = "PBZ_Xigu_WP", pitch = 16.0, next = { "fuji", "lujia" }, scenes = {
        mouth = { lane = "mouth", name = "溪口", en = "VALLEY MOUTH", next = { "camp", "rocks" }, doors = { { s = 2700.0, side = 1, to = "fire" } }, waves = {
            W(1300.0, { { 250.0, 0.0, SWORD }, { 450.0, 110.0, SWORD }, { 600.0, -110.0, SPEAR } }),
            W(2700.0, { { 300.0, 90.0, CLUB }, { 500.0, -90.0, CLUB }, { 650.0, 0.0, SPEAR } }),
            W(4100.0, { { 350.0, 100.0, SWORD }, { 550.0, -60.0, BUTCHER, "E" }, { -900.0, 60.0, SWORD }, { -900.0, -90.0, SPEAR } }),
        } },
        fire = { lane = "fire", side = true, name = "林间篝火", en = "CAMPFIRE", chest = { 2850.0, 60.0 }, waves = {
            W(1500.0, { { 200.0, 60.0, CLUB }, { 450.0, -60.0, ROCK }, { 700.0, 60.0, BOW } }),
        } },
        camp = { lane = "camp", name = "暴徒营地", en = "THUG CAMP", tag = "营地 · 近战成群", tagEn = "CAMP: MELEE", next = { "ledge" }, chest = { 2300.0, 150.0 }, doors = { { s = 1200.0, side = -1, to = "creek" } }, waves = {
            W(1000.0, { { 250.0, 0.0, SHIELD }, { 450.0, 110.0, AXES }, { 600.0, -110.0, SHIELD } }),
            W(1770.0, { { 250.0, 90.0, AXES }, { 450.0, -90.0, AXES }, { 700.0, 0.0, BIG, "E" }, { -900.0, 60.0, SHIELD }, { -900.0, -90.0, CLUB } }),
        } },
        creek = { lane = "creek", side = true, name = "林荫小溪", en = "SHADED CREEK", chest = { 2650.0, 60.0 }, waves = {
            W(1500.0, { { 150.0, 80.0, SHIELD }, { 400.0, -80.0, AXES }, { 650.0, 0.0, FIRE } }),
        } },
        rocks = { lane = "rocks", name = "乱石滩", en = "ROCKY SHORE", tag = "乱石滩 · 人少但快", tagEn = "SHORE: FEW BUT FAST", next = { "ledge" }, doors = { { s = 1750.0, side = 1, to = "wagon" } }, waves = {
            W(1100.0, { { 250.0, 60.0, HOE }, { 500.0, -60.0, HOE }, { 700.0, 0.0, HOES } }),
            W(2500.0, { { 250.0, 90.0, HOES }, { 500.0, -90.0, HOES, "E" }, { -900.0, 0.0, HOE }, { 750.0, 0.0, HOE } }),
        } },
        wagon = { lane = "wagon", side = true, name = "废弃车队", en = "LOST CARAVAN", chest = { 2150.0, 60.0 }, waves = {
            W(1300.0, { { 150.0, 60.0, HOE }, { 400.0, -60.0, FIRE }, { 650.0, 40.0, HOES } }),
        } },
        ledge = { lane = "ledge", deep = 45.0, name = "崖道", en = "CLIFF PATH", next = { "graves", "bend" }, doors = { { s = 2500.0, side = 1, to = "tree" } }, waves = {
            W(1300.0, { { 300.0, 60.0, MASK }, { 500.0, -60.0, MASK }, { 850.0, 40.0, BOW } }),
            W(2500.0, { { 300.0, 0.0, MASK, "E" }, { -900.0, 60.0, MASK }, { 600.0, 90.0, LANCE }, { 850.0, -60.0, BOW } }),
            W(3750.0, {}, { 600.0, 0.0, "MobMan_Elite_Sword" }),
        } },
        tree = { lane = "tree", side = true, name = "古树栈道", en = "OLD TREE WALK", chest = { 6500.0, 0.0 }, waves = {
            W(1300.0, { { 250.0, 0.0, HOE }, { 500.0, 60.0, BOW } }),
            W(3300.0, { { 250.0, 60.0, MASK }, { 500.0, -60.0, MASK }, { -850.0, 0.0, HOES } }),
            W(5300.0, { { 300.0, 0.0, TAMER, "E" }, { 600.0, 60.0, LANCE } }),
        } },
        graves = { lane = "graves", name = "荒冢", en = "OLD GRAVES", tag = "荒冢 · 新娘阿花", tagEn = "GRAVES: THE BRIDE", next = { "silk" }, doors = { { s = 2900.0, side = 1, to = "nets" } }, waves = {
            W(1300.0, { { 250.0, 60.0, GHOST }, { 500.0, -60.0, GHOST }, { 700.0, 0.0, LANCE } }),
            W(2900.0, { { 300.0, 90.0, LANCE }, { 500.0, -90.0, LANCE }, { -900.0, 0.0, GHOST }, { 700.0, 0.0, GHOST } }),
            W(4300.0, { { 300.0, 60.0, GHOST, "E" }, { 550.0, -60.0, LANCE }, { -900.0, 60.0, LANCE } }),
            W(5700.0, {}, { 600.0, 0.0, "AHua_GuiTouDao" }),
        } },
        nets = { lane = "nets", side = true, name = "红网营地", en = "RED NET CAMP", chest = { 2300.0, 60.0 }, waves = {
            W(1350.0, { { 200.0, 60.0, GHOST }, { 450.0, -60.0, GHOST }, { 700.0, 0.0, LANCE } }),
        } },
        bend = { lane = "bend", name = "溪湾", en = "RIVER BEND", tag = "溪湾 · 斧老大彭猛", tagEn = "RIVER: AXE CHIEF", next = { "silk" }, doors = { { s = 3300.0, side = 1, to = "falls" } }, waves = {
            W(1300.0, { { 250.0, 0.0, BRONZE }, { 550.0, 100.0, CLUB }, { 550.0, -100.0, CLUB } }),
            W(3300.0, { { 300.0, 60.0, BIG }, { 600.0, -60.0, BRONZE }, { -900.0, 0.0, AXES }, { 700.0, 90.0, AXES } }),
            W(5600.0, { { 300.0, 80.0, SHIELD }, { 500.0, -80.0, SHIELD }, { 800.0, 0.0, BOW }, { -900.0, 0.0, CLUB } }),
            W(7800.0, { { 300.0, 0.0, BRONZE, "E" }, { 600.0, 90.0, AXES }, { 600.0, -90.0, AXES } }),
            W(10000.0, {}, { 600.0, 0.0, "PengMeng_Axe" }),
        } },
        falls = { lane = "falls", side = true, name = "瀑布洞口", en = "WATERFALL", chest = { 2100.0, 0.0 }, waves = {
            W(1250.0, { { 200.0, 60.0, BRONZE }, { 500.0, -60.0, CLUB }, { 700.0, 40.0, ROCK } }),
        } },
        silk = { lane = "silk", name = "红绫滩", en = "RED SILK SHORE", doors = { { s = 1200.0, side = 1, to = "cove" } }, waves = {
            W(1200.0, { { 250.0, 60.0, GHOST }, { 500.0, -60.0, GHOST }, { 700.0, 0.0, MASK, "E" }, { -900.0, 0.0, MASK } }),
            W(3200.0, {}, { 550.0, 0.0, "HookMan" }),
        } },
        cove = { lane = "cove", side = true, name = "溪畔树下", en = "UNDER THE TREE", chest = { 4300.0, 60.0 }, waves = {
            W(1300.0, { { 250.0, 60.0, MASK }, { 500.0, -60.0, MASK } }),
            W(3000.0, { { 250.0, 60.0, LANCE }, { 500.0, -60.0, LANCE }, { 750.0, 0.0, BOW } }),
        } },
    } },
    -- 第二大关（过了溪谷二选一，都能回头再打）：庞镇长街
    --   牌坊街 → 市集酒肆（勾魂）/ 长墙巷（斩骑）→ 石狮院（断肠）→ 镇东广场（火流星）
    town = { first = "arch", steps = 4, lvl = 13, name = "庞镇长街", en = "PANGZHEN STREETS", level = "PBZ_Pangzhen_WP", pitch = 16.0, next = { "houjie", "ximeng" }, scenes = {
        arch = { lane = "arch", name = "牌坊街", en = "ARCHWAY STREET", next = { "market", "wall" }, doors = { { s = 3400.0, side = 1, to = "garden" } }, waves = {
            W(1400.0, { { 250.0, 60.0, BLADE }, { 500.0, -60.0, BLADE }, { 700.0, 0.0, THIEF } }),
            W(3400.0, { { 300.0, 90.0, HAMMER }, { 550.0, -90.0, DRUM }, { -900.0, 0.0, BLADE }, { 750.0, 0.0, THIEF } }),
            W(5300.0, { { 300.0, 60.0, WHITE }, { 550.0, -60.0, WHITE }, { -900.0, 60.0, THIEF } }),
            W(7300.0, { { 300.0, 0.0, GUNNER, "E" }, { 550.0, 100.0, BLADE }, { 550.0, -100.0, BLADE } }),
        } },
        garden = { lane = "garden", side = true, name = "池边园林", en = "POND GARDEN", chest = { 3000.0, 60.0 }, waves = {
            W(1700.0, { { 200.0, 60.0, SONG }, { 450.0, -60.0, DOLL }, { 700.0, 40.0, DOLL } }),
        } },
        market = { lane = "market", name = "市集酒肆", en = "MARKET TAVERN", tag = "市集 · 鬼差勾魂", tagEn = "MARKET: TWIN HOOKS", next = { "lions" }, doors = { { s = 1300.0, side = 1, to = "oldtree" } }, waves = {
            W(1300.0, { { 250.0, 60.0, HAMMER }, { 500.0, -60.0, HAMMER }, { 700.0, 0.0, DRUM } }),
            W(3300.0, { { 300.0, 0.0, TWIN, "E" }, { 600.0, 90.0, CAPTAIN }, { -900.0, 0.0, HAMMER } }),
            W(5300.0, {}, { 550.0, 0.0, "GuiChai_Yellow_ShuangGou" }),
        } },
        oldtree = { lane = "oldtree", side = true, name = "老树台", en = "OLD TREE COURT", chest = { 4250.0, 60.0 }, waves = {
            W(1300.0, { { 250.0, 60.0, SONG }, { 500.0, -60.0, SONG } }),
            W(3000.0, { { 250.0, 0.0, SHIELDOLL }, { 550.0, 60.0, DOLL }, { 750.0, -60.0, DOLL } }),
        } },
        wall = { lane = "wall", name = "长墙巷", en = "LONG WALL LANE", tag = "长墙巷 · 鬼差斩骑", tagEn = "LANE: HORSE CLEAVER", next = { "lions" }, doors = { { s = 1300.0, side = 1, to = "joiner" } }, waves = {
            W(1300.0, { { 250.0, 60.0, PIKE }, { 500.0, -60.0, PIKE }, { 700.0, 0.0, CAPTAIN } }),
            W(3500.0, { { 300.0, 0.0, PURPLE, "E" }, { 600.0, 90.0, PIKE }, { -900.0, 0.0, CAPTAIN } }),
            W(5700.0, {}, { 550.0, 0.0, "GuiChai_Yellow_MoDao" }),
        } },
        joiner = { lane = "joiner", near = 0.78, side = true, name = "木匠院", en = "JOINER'S YARD", chest = { 3750.0, 60.0 }, waves = {
            W(1300.0, { { 250.0, 60.0, DOLL }, { 500.0, -60.0, DOLL } }),
            W(2600.0, { { 250.0, 0.0, SHIELDOLL }, { 550.0, 60.0, SHIELDOLL }, { 750.0, -60.0, SONG } }),
        } },
        lions = { lane = "lions", name = "石狮院", en = "STONE LION COURT", next = { "square" }, doors = { { s = 1200.0, side = 1, to = "h1", secret = "wharf" } }, waves = {
            W(1200.0, { { 250.0, 60.0, WHITE }, { 500.0, -60.0, BLADE, "E" }, { 700.0, 0.0, WHITE } }),
            W(3100.0, {}, { 550.0, 0.0, "GuiChai_Cyan_ShuangYue" }),
        } },
        square = { lane = "square", name = "镇东广场", en = "EAST SQUARE", waves = {
            W(1300.0, { { 250.0, 60.0, BLADE }, { 500.0, -60.0, WHITE }, { 700.0, 0.0, "GuiChai_Black_Gun" } }),
            W(3300.0, { { 300.0, 0.0, "GuiChai_Red_TwinBlade", "E" }, { 600.0, 90.0, BLADE }, { -900.0, 0.0, WHITE } }),
            W(5500.0, {}, { 550.0, 0.0, "GuiChai_Red" }),
        } },
        -- 暗路：石狮院推着往里走进去 → 水岸码头
        h1 = { lane = "town_h1", secret = "wharf", name = "血迹后巷", en = "BLOODSTAINED ALLEY", next = { "h2" }, waves = {
            W(1300.0, { { 250.0, 60.0, CAPTAIN }, { 500.0, -60.0, CAPTAIN }, { 700.0, 0.0, "EMei_EMeiCi" } }),
            W(2900.0, { { 300.0, 0.0, TWIN, "E" }, { 600.0, 90.0, "EMei_EMeiCi" }, { 600.0, -90.0, CAPTAIN } }),
        } },
        h2 = { lane = "town_h2", near = 0.75, secret = "wharf", name = "临水旧栈", en = "OLD WATERSIDE DOCK", waves = {
            W(3300.0, {}, { 550.0, 0.0, "EMei_Sword_Top", 1.4 }),
        } },
    } },
    --   石桥水岸 → 码头栈桥（游龙）/ 石阶巷（火刀祝原）→ 货栈街 → 旧仓院（金面具黑衣人）
    wharf = { first = "bridge", steps = 4, lvl = 14, name = "水岸码头", en = "WATERFRONT", level = "PBZ_Pangzhen_WP", pitch = 16.0, next = { "duanya" }, scenes = {
        bridge = { lane = "bridge", name = "石桥水岸", en = "BRIDGE BANK", next = { "pier", "steps" }, doors = { { s = 3500.0, side = -1, to = "cliff" } }, waves = {
            W(1400.0, { { 250.0, 60.0, WATER }, { 500.0, -60.0, WATER }, { 700.0, 0.0, WATER } }),
            W(3500.0, { { 300.0, 90.0, FORK }, { 550.0, -90.0, WATER }, { -900.0, 0.0, WATER }, { 750.0, 0.0, ROD } }),
            W(6000.0, { { 300.0, 0.0, LONG, "E" }, { 550.0, 100.0, FORK }, { 550.0, -100.0, FORK } }),
        } },
        cliff = { lane = "cliff", side = true, name = "崖下小院", en = "CLIFFSIDE YARD", chest = { 3750.0, 60.0 }, waves = {
            W(1300.0, { { 250.0, 60.0, DROWN }, { 500.0, -60.0, DROWN } }),
            W(2600.0, { { 250.0, 60.0, GOLD }, { 550.0, -60.0, STAFF } }),
        } },
        pier = { lane = "pier", near = 0.65, pitch = 24.0, deep = 45.0, name = "码头栈桥", en = "THE PIER", tag = "栈桥 · 水行帮主", tagEn = "PIER: RIVER GANG", next = { "store" }, waves = {
            W(1200.0, { { 250.0, 60.0, WATER }, { 500.0, -60.0, NET, "E" }, { 700.0, 0.0, ROD } }),
            { lo = 3150.0, hi = 6200.0, go = 3700.0, mobs = {}, boss = { 4850.0, 0.0, "YouLong_Harpoon" } },      -- 右拐以后的整条平地，一直到木楼墙根
        } },
        steps = { lane = "steps", near = 0.78, name = "石阶巷", en = "STONE STEPS", tag = "石阶巷 · 火刀祝原", tagEn = "STEPS: FIRE BLADE", next = { "store" }, waves = {
            W(1300.0, { { 250.0, 60.0, DROWN }, { 500.0, -60.0, DROWN }, { 700.0, 0.0, THIEF } }),
            W(3000.0, { { 300.0, 0.0, STAFF, "E" }, { 600.0, 90.0, GOLD }, { -900.0, 0.0, DROWN } }),
            W(4800.0, {}, { 550.0, 0.0, "HuoDaoDuiZhang" }),
        } },
        store = { lane = "store", near = 0.78, name = "货栈街", en = "WAREHOUSE ROW", chest = { 4800.0, 150.0 }, next = { "depot" }, waves = {
            W(1200.0, { { 250.0, 60.0, GOLD }, { 500.0, -60.0, STAFF }, { 700.0, 0.0, GOLD } }),
            W(2700.0, { { 300.0, 0.0, "HuoJinRen_JiuHuanDao", "E" }, { 600.0, 90.0, STAFF }, { -900.0, 0.0, WATER } }),
            W(4200.0, { { 300.0, 60.0, GOLD }, { 550.0, -60.0, GOLD }, { -900.0, 0.0, STAFF }, { 700.0, 0.0, ROD } }),
        } },
        depot = { lane = "depot", name = "旧仓院", en = "OLD DEPOT", chest = { 4600.0, 150.0 }, waves = {
            W(1300.0, { { 250.0, 60.0, FORK }, { 500.0, -60.0, LONG }, { 700.0, 0.0, FORK } }),
            W(2700.0, { { 300.0, 0.0, REAPER, "E" }, { 600.0, 90.0, FORK }, { -900.0, 0.0, LONG } }),
            W(4000.0, {}, { 500.0, 0.0, "MoTian_LongZhu_04" }),
        } },
    } },
    -- 通关后的加场：西谷上空的圆场地，原版就在这儿的三个 Boss
    sky = { first = "gate", gate = 4, steps = 3, lvl = 18, name = "云顶擂台", en = "SKY ARENA", level = "PBZ_Xigu_WP", pitch = 14.0, scenes = {
        gate = { lane = "sky1", name = "金面具黑衣人", en = "GOLDEN MASK", next = { "west" }, waves = DUEL("MoTian_LongZhu_01") },
        east = { lane = "sky1", name = "诡异魔偶", en = "THREE-FACED PUPPET", waves = DUEL("YuCong_FirstTime") },
        west = { lane = "sky2", name = "活人偶清道夫", en = "THE SCAVENGER", next = { "east" }, waves = DUEL("Scavenger") },
    } },
}
if MAPS then MAPS(LEVELS) end      -- 按原版地图做的十一个大关（生成的）
-- 路线图上每一关画在哪：第几列、第几行（中间 = 0）
LEVELS.POS = { xigu = { 1, 0 }, fuji = { 2, -2 }, lujia = { 2, 2 }, zheng = { 3, -3 }, town = { 3, -1 }, meigu = { 3, 1 }, yiji = { 3, 3 },
    houjie = { 4, -3 }, ximeng = { 4, -1 }, wharf = { 4, 1 }, deng = { 4, 3 }, zhulin = { 5, -2 }, duanya = { 5, 2 }, shan = { 6, 0 }, sky = { 7, 0 } }
-- 英雄帖：断魂山之前每关一张，放在一定会经过的场景里（有暗路的要在岔进去之前），{ 场景, 路的几成处, 里 1 / 外 -1 }；离小岔路口太近就挪开
LEVELS.LETTERS = { xigu = { "ledge", 0.62, -1 }, fuji = { "s3", 0.55, 1 }, lujia = { "s1", 0.45, 1 }, zheng = { "s5", 0.7, -1 }, town = { "arch", 0.62, 1 }, meigu = { "s1", 0.4, -1 },
    yiji = { "s1", 0.55, 1 }, houjie = { "s3", 0.5, -1 }, ximeng = { "s1", 0.35, 1 }, wharf = { "store", 0.45, -1 }, deng = { "s3", 0.5, 1 }, zhulin = { "s1", 0.4, -1 }, duanya = { "s1", 0.6, 1 } }
function LEVELS.placeLetters(LANES)
    for id, v in pairs(LEVELS.LETTERS) do
        local sc = LEVELS[id].scenes[v[1]]
        local n = 0
        for i, p in ipairs(LANES[sc.lane]) do local q = LANES[sc.lane][i - 1]; if q then n = n + math.sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2) end end
        local s = n * v[2]
        for _, d in ipairs(sc.doors or {}) do if d.side == v[3] and math.abs(d.s - s) < 700.0 then s = d.s + (s < d.s and -700.0 or 700.0) end end
        if sc.chest and math.abs(sc.chest[1] - s) < 500.0 then s = sc.chest[1] - 500.0 end
        sc.letter = { math.max(400.0, math.min(n - 500.0, s)), v[3] }
    end
end
for id, lv in pairs(LEVELS) do
    if type(lv) == "table" and lv.scenes then
        lv.id, lv.list = id, {}
        for sid, sc in pairs(lv.scenes) do sc.id = sid; if not sc.side and not sc.secret then lv.list[#lv.list + 1] = sid end end
        local at = {}      -- 主路场景按离起点几步排（收集一览用）
        local function walk(sid, n) if at[sid] and at[sid] <= n then return end at[sid] = n; for _, x in ipairs(lv.scenes[sid].next or {}) do walk(x, n + 1) end end
        walk(lv.first, 1)
        table.sort(lv.list, function(p, q) if (at[p] or 99) ~= (at[q] or 99) then return (at[p] or 99) < (at[q] or 99) end return p < q end)
        for _, sc in pairs(lv.scenes) do if sc.secret then lv.secret = sc.secret end end
    end
end
return LEVELS
end
