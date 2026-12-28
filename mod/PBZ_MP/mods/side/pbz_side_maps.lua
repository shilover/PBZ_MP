-- pbz_side_maps.lua —— 横版：按原版地图做的大关卡（tools/side/gen.py 生成，改 zones.py / names.json 后重跑，别手改）
-- 写法和 pbz_side_levels.lua 一样；场景 s1、s2a / s2b = 第几步、岔路两边，d1… = 小岔路
return function(LEVELS)
local function W(c, mobs, boss, more)
    local d = { lo = math.max(0.0, c - 950.0), hi = c + 950.0, go = c - 450.0, mobs = {} }
    for i, m in ipairs(mobs or {}) do d.mobs[i] = { c + m[1], m[2], m[3], m[4] } end
    if boss then d.boss = { c + boss[1], boss[2], boss[3], boss[4] } end
    if more then d.more = {}; for i, b in ipairs(more) do d.more[i] = { c + b[1], b[2], b[3], b[4] } end end
    return d
end
LEVELS.fuji = { first = "s1", steps = 5, lvl = 11, name = "血色森林", en = "CRIMSON FOREST", level = "PBZ_Fujizhilin_WP", pitch = 16.0, next = { "zheng", "town" }, scenes = {
    s1 = { lane = "fuji_s1", near = 0.2, name = "雪丘", en = "SNOW DUNES", next = { "s2a", "s2b" }, waves = {
        W(1300.0, { { 250.0, 60.0, "Dog" }, { 500.0, -60.0, "MaleThug_Axe_Corrupted" } }),
        W(4774.3, { { 300.0, 0.0, "DaTouWaWa_WaWaWa_Ice", "E" }, { 600.0, 90.0, "Dog" }, { 600.0, -90.0, "MaleThug_Axe_Corrupted" } }),
    } },
    s2a = { lane = "fuji_s2a", near = 0.2, name = "冰瀑潭", en = "FROZEN FALLS", tag = "冰瀑潭 · 拳痴：铁狂", tagEn = "FROZEN FALLS: STONE HAND IRON FEVER", next = { "s3" }, doors = { { s = 1300.0, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "RenTuZi_Ice", "E" }, { 600.0, 90.0, "FeiZei_Normal" }, { 600.0, -90.0, "Dog" } }),
        W(4490.0, {}, { 550.0, 0.0, "LuanShi" }),
    } },
    s2b = { lane = "fuji_s2b", near = 0.2, name = "镜林", en = "MIRROR FOREST", tag = "镜林 · 剑痴：花千笑", tagEn = "MIRROR FOREST: HUA QIANXIAO, THE SWORD FANATIC", next = { "s3" }, doors = { { s = 3513.1, side = 1, to = "d3" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "Bandit_Sword_Fire" }, { 500.0, -60.0, "MaleThug_Axe_Corrupted" }, { 700.0, 0.0, "Bandit_Sword_Fire" } }),
        W(3513.1, { { 300.0, 0.0, "RenTuZi", "E" }, { 600.0, 90.0, "Bandit_Sword_Fire" }, { 600.0, -90.0, "MaleThug_Axe_Corrupted" } }),
        W(5726.2, {}, { 550.0, 0.0, "HuaQianXIao" }),
    } },
    s3 = { lane = "fuji_s3", name = "亡命徒陷阱", en = "DESPERADO TRAP", next = { "s4a", "s4b" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Axe_Corrupted" }, { 500.0, -60.0, "Dog" } }),
        W(3145.0, { { 300.0, 0.0, "DaTouWaWa_WaWaWa_Ice", "E" }, { 600.0, 90.0, "MaleThug_Axe_Corrupted" }, { 600.0, -90.0, "Dog" } }),
        W(4990.0, {}, { 550.0, 0.0, "JingYe" }),
    } },
    s4a = { lane = "fuji_s4a", near = 0.2, name = "雪原", en = "SNOWFIELD", tag = "雪原 · 双蛇夫人：白赤练", tagEn = "SNOWFIELD: BAI CHILIAN, LADY OF THE TWIN SERP", next = { "s5" }, waves = {
        W(1300.0, { { 250.0, 60.0, "HuoJinRen_TongGun" }, { 500.0, -60.0, "MaleThug_Axe_Corrupted" } }),
        W(3394.1, { { 300.0, 0.0, "RenTuZi_Ice", "E" }, { 600.0, 90.0, "HuoJinRen_TongGun" } }),
        W(5488.1, {}, { 550.0, 0.0, "ChiLian" }),
    } },
    s4b = { lane = "fuji_s4b", name = "冰河林", en = "ICEBOUND WOODS", tag = "冰河林 · 金面具黑衣人 · 第二试炼", tagEn = "ICEBOUND WOODS: THE GOLD-MASKED ONE · SECOND TRIAL", next = { "s5" }, doors = { { s = 1300.0, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "RenTuZi", "E" }, { 600.0, 90.0, "Bandit_Sword_ShieldBroken" } }),
        W(4735.9, {}, { 550.0, 0.0, "MoTian_LongZhu_03" }),
    } },
    s5 = { lane = "fuji_s5", near = 0.2, name = "丝线巨树", en = "THREADBOUND TREE", waves = {
        W(1300.0, { { 250.0, 60.0, "Dog" }, { 500.0, -60.0, "MaleThug_Axe_Corrupted" } }),
        W(3144.7, { { 300.0, 0.0, "DaTouWaWa_WaWaWa_Ice", "E" }, { 600.0, 90.0, "Dog" }, { 600.0, -90.0, "MaleThug_Axe_Corrupted" } }),
        W(4989.4, {}, { 550.0, 0.0, "YuCong_P1" }),
    } },
    d1 = { lane = "fuji_d1", near = 0.2, side = true, name = "积雪洞口", en = "SNOWED-IN CAVE", chest = { 2830.4, 60.0 }, waves = {
        W(1462.7, { { 250.0, 60.0, "FeiZei_Normal" }, { 500.0, -60.0, "Dog" }, { 750.0, 0.0, "BombMan_Ice" } }),
    } },
    d2 = { lane = "fuji_d2", near = 0.2, side = true, name = "林间冰面", en = "FOREST ICE", chest = { 2580.1, 60.0 }, waves = {
        W(1350.0, { { 250.0, 60.0, "Bandit_Sword_Fire" }, { 500.0, -60.0, "MaleThug_Axe_Corrupted" }, { 750.0, 0.0, "MaleThug_Throw_Molotov_Corrupted" } }),
    } },
    d3 = { lane = "fuji_d3", near = 0.2, side = true, name = "镜冰湖", en = "MIRROR ICE LAKE", chest = { 3829.8, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Axe_Corrupted" }, { 500.0, -60.0, "Dog" }, { 700.0, 40.0, "Dog" } }),
        W(2949.8, { { 250.0, 60.0, "MaleThug_Axe_Corrupted" }, { 500.0, -60.0, "MaleThug_Axe_Corrupted" }, { 750.0, 0.0, "FeiZei_ZongHuoZei" }, { -900.0, 0.0, "MaleThug_Axe_Corrupted" } }),
    } },
} }
LEVELS.lujia = { first = "s1", steps = 5, lvl = 11, name = "陆家村", en = "VILLAGE OF LU", level = "PBZ_Zhengdaodaying_WP", pitch = 16.0, next = { "meigu", "yiji" }, scenes = {
    s1 = { lane = "lujia_s1", name = "机关巨怪残骸", en = "WRECK OF THE GOLEM", next = { "s2a", "s2b" }, doors = { { s = 3274.5, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "FemaleDoll_Sword" } }),
        W(3274.5, { { 300.0, 0.0, "MaleDoll_QiangDun", "E" }, { 600.0, 90.0, "MaleDoll_Weaponless" } }),
    } },
    s2a = { lane = "lujia_s2a", name = "残偶弃置坑底", en = "PIT OF BROKEN PUPPETS", tag = "残偶弃置坑底 · 守门人拙壁", tagEn = "PIT OF BROKEN PUPPETS: ZHUO BI, THE GATEKEEPER", next = { "s3" }, waves = {
        W(1300.0, { { 250.0, 60.0, "Vessel_Vagrant" }, { 500.0, -60.0, "BaiheDisciple_Knife" }, { 700.0, 0.0, "Vessel_Vagrant" } }),
        W(3645.0, { { 300.0, 0.0, "Vessel_Giant", "E" }, { 600.0, 90.0, "Vessel_Vagrant" }, { 600.0, -90.0, "BaiheDisciple_Knife" } }),
        W(5990.0, {}, { 550.0, 0.0, "Zhuobi" }),
    } },
    s2b = { lane = "lujia_s2b", near = 0.2, name = "暮色花田", en = "DUSK MEADOW", tag = "暮色花田 · 三号·乐师偶：玉瓒", tagEn = "DUSK MEADOW: YUZAN, NO. 3 MUSICIAN PUPPET", next = { "s3" }, waves = {
        W(1300.0, { { 250.0, 60.0, "FemaleDoll_Sword" }, { 500.0, -60.0, "Vessel_Vagrant" } }),
        W(3269.8, { { 300.0, 0.0, "MaleDoll_QiangDun", "E" }, { 600.0, 90.0, "FemaleDoll_Sword" }, { 600.0, -90.0, "Vessel_Vagrant" } }),
        W(5239.7, {}, { 550.0, 0.0, "FemaleVessel_YuZan" }),
    } },
    s3 = { lane = "lujia_s3", near = 0.2, name = "落日芦滩", en = "SUNSET REEDS", next = { "s4a", "s4b" }, doors = { { s = 3446.4, side = 1, to = "d3" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "Vessel_Man" }, { 500.0, -60.0, "Vessel_Woman" } }),
        W(3446.4, { { 250.0, 60.0, "Vessel_Man" }, { 500.0, -60.0, "Vessel_Man" }, { 750.0, 0.0, "Vessel_Elder" } }),
        W(5592.8, { { 300.0, 0.0, "Vessel_Giant", "E" }, { 600.0, 90.0, "Vessel_Man" }, { 600.0, -90.0, "Vessel_Woman" } }),
        W(7739.2, {}, { 550.0, 0.0, "CanQu_BiHai" }),
    } },
    s4a = { lane = "lujia_s4a", name = "弃棺浅溪", en = "COFFIN CREEK", tag = "弃棺浅溪 · 天玄派：毕远掌门残躯", tagEn = "COFFIN CREEK: MASTER BI YUAN OF THE TIANXUAN SEC", next = { "s5" }, doors = { { s = 1300.0, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "MaleDoll_QiangDun", "E" }, { 600.0, 90.0, "Vessel_Woman" } }),
        W(4239.6, {}, { 550.0, 0.0, "BiYuan" }),
    } },
    s4b = { lane = "lujia_s4b", near = 0.2, name = "芦花水塘", en = "REED POND", tag = "芦花水塘 · 操偶师：荡秽", tagEn = "REED POND: DUSK, THE PUPPETEER", next = { "s5" }, waves = {
        W(1300.0, { { 300.0, 0.0, "Vessel_Giant", "E" }, { 600.0, 90.0, "BaiheDisciple_Knife" }, { 600.0, -90.0, "Vessel_Man" } }),
        W(4740.1, {}, { 550.0, 0.0, "Danghui" }),
    } },
    s5 = { lane = "lujia_s5", near = 0.2, name = "夕照浅滩", en = "GOLDEN SHALLOWS", waves = {
        W(1300.0, { { 250.0, 60.0, "FeiZei_Normal" }, { 500.0, -60.0, "MaleDoll_Weaponless" } }),
        W(3144.7, { { 300.0, 0.0, "MaleDoll_QiangDun", "E" }, { 600.0, 90.0, "FeiZei_Normal" } }),
        W(4989.5, {}, { 550.0, 0.0, "MuXiaoKui" }),
    } },
    d1 = { lane = "lujia_d1", near = 0.2, side = true, name = "枯荷栈桥", en = "WITHERED LOTUS PIER", chest = { 2826.1, 60.0 }, waves = {
        W(1460.7, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "FemaleDoll_Sword" }, { 750.0, 0.0, "Vessel_Elder" } }),
    } },
    d2 = { lane = "lujia_d2", near = 0.2, side = true, name = "飞贼密道口", en = "THIEVES' PASSAGE", chest = { 3079.4, 60.0 }, waves = {
        W(1574.7, { { 250.0, 60.0, "Vessel_Vagrant" }, { 500.0, -60.0, "BaiheDisciple_Knife" }, { 700.0, 40.0, "BaiheDisciple_Knife" } }),
    } },
    d3 = { lane = "lujia_d3", side = true, name = "暗礁湾", en = "DARK REEF COVE", chest = { 4330.4, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "FemaleDoll_Sword" }, { 500.0, -60.0, "Vessel_Vagrant" }, { 750.0, 0.0, "Vessel_Elder" } }),
        W(3450.4, { { 250.0, 60.0, "FemaleDoll_Sword" }, { 500.0, -60.0, "FemaleDoll_Sword" }, { 750.0, 0.0, "Vessel_Elder" } }),
    } },
} }
LEVELS.zheng = { first = "s1", steps = 6, lvl = 13, name = "正道大营", en = "MANDATE ENCAMPMENT", level = "PBZ_Zhengdaodaying_WP", pitch = 16.0, next = { "houjie", "ximeng" }, scenes = {
    s1 = { lane = "zheng_s1", name = "三高塔", en = "THREE TOWERS", next = { "s2a", "s2b" }, waves = {
        W(1300.0, { { 250.0, 60.0, "HuaShan_Normal_White" }, { 500.0, -60.0, "SpearMan_Spear_White" } }),
        W(4274.8, { { 300.0, 0.0, "FemaleThug_BigKnife", "E" }, { 600.0, 90.0, "HuaShan_Normal_White" }, { 600.0, -90.0, "SpearMan_Spear_White" } }),
    } },
    s2a = { lane = "zheng_s2a", name = "夕阳小径", en = "SUNSET TRAIL", tag = "夕阳小径 · 巨锤客：万钧", tagEn = "SUNSET TRAIL: WAN JUN, THE COPPERMAUL", next = { "s3a", "s3b" }, waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleThug_RongZhuang", "E" }, { 600.0, 90.0, "SpearMan_Spear_White" }, { 600.0, -90.0, "MaleThug_Spear_Blue" } }),
        W(2989.2, {}, { 550.0, 0.0, "WanJun_JinGua" }),
    } },
    s2b = { lane = "zheng_s2b", near = 0.2, name = "树影水面", en = "SHADED WATERS", tag = "树影水面 · 软剑：乌冷霜", tagEn = "SHADED WATERS: WU LENGSHUANG, THE SOFT SWORD", next = { "s3a", "s3b" }, waves = {
        W(1300.0, { { 300.0, 0.0, "HuaShan_TwinSword", "E" }, { 600.0, 90.0, "HuaShan_Normal_Blue" }, { 600.0, -90.0, "HuaShan_Normal_White" } }),
        W(3240.2, {}, { 550.0, 0.0, "WuLengShuang" }),
    } },
    s3a = { lane = "zheng_s3a", near = 0.2, name = "墓塘", en = "GRAVE POND", tag = "墓塘 · 吞噬尸体的小雪", tagEn = "GRAVE POND: CORPSE-EATING XUE", next = { "s4a", "s4b" }, waves = {
        W(1300.0, { { 250.0, 60.0, "EMei_EMeiCi" }, { 500.0, -60.0, "MaleThug_Spear_Blue" }, { 700.0, 0.0, "EMei_EMeiCi" } }),
        W(3196.0, { { 250.0, 60.0, "EMei_EMeiCi" }, { 500.0, -60.0, "EMei_EMeiCi" }, { 700.0, 40.0, "MaleThug_Spear_Blue" } }),
        W(5092.0, { { 300.0, 0.0, "FemaleThug_BigKnife", "E" }, { 600.0, 90.0, "EMei_EMeiCi" }, { 600.0, -90.0, "MaleThug_Spear_Blue" } }),
        W(6987.9, {}, { 550.0, 0.0, "XiaoXue" }),
    } },
    s3b = { lane = "zheng_s3b", name = "箭靶场", en = "ARCHERY RANGE", tag = "箭靶场 · 灭法之法：炎茹", tagEn = "ARCHERY RANGE: ACOLYTE YANRU", next = { "s4a", "s4b" }, waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleThug_RongZhuang", "E" }, { 600.0, 90.0, "MaleThug_Spear_Blue" }, { 600.0, -90.0, "MaleThug_Sword_Blue" } }),
        W(4489.5, {}, { 550.0, 0.0, "QiShu_Huo" }),
    } },
    s4a = { lane = "zheng_s4a", near = 0.2, name = "箭塔之下", en = "BELOW THE ARROW TOWER", tag = "箭塔之下 · 少主护卫：铁鬼", tagEn = "BELOW THE ARROW TOWER: IRON FIEND, YOUNG MISTRESS'S GUARD", next = { "s5" }, waves = {
        W(1300.0, { { 300.0, 0.0, "HuaShan_TwinSword", "E" }, { 600.0, 90.0, "SpearMan_Spear_Blue" }, { 600.0, -90.0, "HuaShan_Normal_Blue" } }),
        W(4240.5, {}, { 550.0, 0.0, "TieGui" }),
    } },
    s4b = { lane = "zheng_s4b", near = 0.2, name = "白根水面", en = "WHITE ROOT WATERS", tag = "白根水面 · 少主护卫：玉妖", tagEn = "WHITE ROOT WATERS: JADE DANCER, YOUNG MISTRESS'S GUAR", next = { "s5" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Sword_Blue" }, { 500.0, -60.0, "SpearMan_Spear_Blue" }, { 700.0, 0.0, "MaleThug_Sword_Blue" } }),
        W(3394.2, { { 300.0, 0.0, "FemaleThug_BigKnife", "E" }, { 600.0, 90.0, "MaleThug_Sword_Blue" }, { 600.0, -90.0, "SpearMan_Spear_Blue" } }),
        W(5488.5, {}, { 550.0, 0.0, "Yuu" }),
    } },
    s5 = { lane = "zheng_s5", near = 0.2, name = "校场血树", en = "BLOOD TREE GROUNDS", next = { "s6" }, doors = { { s = 1300.0, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleThug_RongZhuang", "E" }, { 600.0, 90.0, "HuaShan_Normal_White" }, { 600.0, -90.0, "SpearMan_Spear_White" } }),
        W(4740.5, {}, { 550.0, 0.0, "YuBi" }),
    } },
    s6 = { lane = "zheng_s6", name = "焚塔之前", en = "THE BURNING TOWER", waves = {
        W(1300.0, { { 300.0, 0.0, "HuaShan_TwinSword", "E" }, { 600.0, 90.0, "SpearMan_Spear_White" }, { 600.0, -90.0, "MaleThug_Spear_Blue" } }),
        W(3489.5, {}, { 550.0, 0.0, "HuaShan_Blue" }),
    } },
    d1 = { lane = "zheng_d1", near = 0.2, side = true, name = "战场残旗", en = "FALLEN BANNERS", chest = { 3078.2, 60.0 }, waves = {
        W(1574.2, { { 250.0, 60.0, "HuaShan_Normal_Blue" }, { 500.0, -60.0, "HuaShan_Normal_White" }, { 750.0, 0.0, "ArrowMan_Bow" } }),
    } },
} }
LEVELS.meigu = { first = "s1", steps = 5, lvl = 13, name = "梅谷湖", en = "MEIGU LAKE", level = "PBZ_Pangzhen_WP", pitch = 16.0, next = { "wharf", "deng" }, scenes = {
    s1 = { lane = "meigu_s1", near = 0.2, name = "碎冰湖", en = "SHATTERED ICE LAKE", next = { "s2a", "s2b" }, doors = { { s = 3162.1, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "AquaKiller_ZhaoDao" }, { 500.0, -60.0, "HuoTieRen_Fist" } }),
        W(3162.1, { { 250.0, 60.0, "AquaKiller_ZhaoDao" }, { 500.0, -60.0, "AquaKiller_ZhaoDao" }, { 750.0, 0.0, "GuiChai_Black_Gun" }, { -900.0, 0.0, "AquaKiller_ZhaoDao" } }),
        W(5024.2, { { 300.0, 0.0, "GuiChai_White", "E" }, { 600.0, 90.0, "AquaKiller_ZhaoDao" } }),
    } },
    s2a = { lane = "meigu_s2a", near = 0.2, name = "杀气塔熔炉", en = "SHAQI TOWER FURNACE", tag = "杀气塔熔炉 · 琴女烟千岁", tagEn = "SHAQI TOWER FURNACE: YAN QIANSUI, THE ZITHER MAIDEN", next = { "s3" }, waves = {
        W(1300.0, { { 300.0, 0.0, "BaiheDisciple_FishingNet", "E" }, { 600.0, 90.0, "GuiChai_Black_TwinBlade" }, { 600.0, -90.0, "AquaKiller_ZhaoDao" } }),
        W(4488.6, {}, { 550.0, 0.0, "YanQianSui" }),
    } },
    s2b = { lane = "meigu_s2b", near = 0.2, name = "繁花浅滩", en = "FLOWERING SHALLOWS", tag = "繁花浅滩 · 悲痛欲绝的阿瑾", tagEn = "FLOWERING SHALLOWS: GRIEF-STRICKEN JIN", next = { "s3" }, doors = { { s = 3613.2, side = 1, to = "d3" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "FeiZei_NiShuiZei" }, { 500.0, -60.0, "HuoTieRen_Fist" }, { 700.0, 0.0, "FeiZei_NiShuiZei" } }),
        W(3613.2, { { 250.0, 60.0, "FeiZei_NiShuiZei" }, { 500.0, -60.0, "FeiZei_NiShuiZei" }, { 700.0, 40.0, "HuoTieRen_Fist" } }),
        W(5926.3, { { 300.0, 0.0, "GuiChai_White", "E" }, { 600.0, 90.0, "FeiZei_NiShuiZei" }, { 600.0, -90.0, "HuoTieRen_Fist" } }),
        W(8239.5, {}, { 550.0, 0.0, "HuaShan_RedTroop_BigBro" }),
    } },
    s3 = { lane = "meigu_s3", near = 0.2, name = "龙柱石滩", en = "DRAGON PILLAR SHORE", next = { "s4a", "s4b" }, doors = { { s = 1300.0, side = 1, to = "h1", secret = "ximeng" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "BaiheDisciple_FishingNet", "E" }, { 600.0, 90.0, "HuoTieRen_Fist" }, { 600.0, -90.0, "AquaKiller_ZhaoDao" } }),
        W(3990.1, {}, { 550.0, 0.0, "DuYanBoss" }),
    } },
    s4a = { lane = "meigu_s4a", near = 0.2, name = "榕树沙洲", en = "BANYAN SANDBAR", tag = "榕树沙洲 · 灭法之法：蛊鹤", tagEn = "BANYAN SANDBAR: ACOLYTE GUHE", next = { "s5" }, waves = {
        W(1300.0, { { 300.0, 0.0, "GuiChai_White", "E" }, { 600.0, 90.0, "AquaKiller_YuCha" }, { 600.0, -90.0, "HuoTieRen_Fist" } }),
        W(4489.1, {}, { 550.0, 0.0, "QiShu_Du" }),
    } },
    s4b = { lane = "meigu_s4b", name = "水行帮废寨", en = "RIVER GANG RUINS", tag = "水行帮废寨 · 发狂的水行帮主：游龙", tagEn = "RIVER GANG RUINS: YOU LOONG, THE FRENZIED BLACKWATER", next = { "s5" }, doors = { { s = 3443.8, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "BaiheDisciple_Knife" }, { 500.0, -60.0, "AquaKiller_ZhaoDao" }, { 700.0, 0.0, "BaiheDisciple_Knife" } }),
        W(3443.8, { { 250.0, 60.0, "BaiheDisciple_Knife" }, { 500.0, -60.0, "BaiheDisciple_Knife" }, { 700.0, 40.0, "AquaKiller_ZhaoDao" } }),
        W(5587.7, { { 300.0, 0.0, "BaiheDisciple_FishingNet", "E" }, { 600.0, 90.0, "BaiheDisciple_Knife" }, { 600.0, -90.0, "AquaKiller_ZhaoDao" } }),
        W(7731.5, {}, { 550.0, 0.0, "YouLong_Harpoon" }),
    } },
    s5 = { lane = "meigu_s5", near = 0.2, name = "雪岸沉船", en = "SNOWBOUND WRECK", waves = {
        W(1300.0, { { 300.0, 0.0, "GuiChai_White", "E" }, { 600.0, 90.0, "AquaKiller_ZhaoDao" }, { 600.0, -90.0, "HuoTieRen_Fist" } }),
        W(4489.5, {}, { 550.0, 0.0, "FengXueDaoKe" }),
    } },
    d1 = { lane = "meigu_d1", near = 0.2, side = true, name = "雪埋渔村", en = "SNOWBURIED VILLAGE", chest = { 4079.4, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "GuiChai_Black_TwinBlade" }, { 500.0, -60.0, "AquaKiller_ZhaoDao" }, { 750.0, 0.0, "BombMan_Poison" } }),
        W(3199.4, { { 250.0, 60.0, "GuiChai_Black_TwinBlade" }, { 500.0, -60.0, "GuiChai_Black_TwinBlade" }, { 750.0, 0.0, "BombMan_Poison" } }),
    } },
    d2 = { lane = "meigu_d2", near = 0.2, side = true, name = "血水船坞", en = "BLOODSTAINED DOCK", chest = { 3080.4, 60.0 }, waves = {
        W(1575.2, { { 250.0, 60.0, "FeiZei_NiShuiZei" }, { 500.0, -60.0, "HuoTieRen_Fist" }, { 750.0, 0.0, "BaiheDisciple_FishRod" } }),
    } },
    d3 = { lane = "meigu_d3", near = 0.2, side = true, name = "睡莲浅湾", en = "WATER LILY COVE", chest = { 4079.3, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "HuoTieRen_Fist" }, { 500.0, -60.0, "AquaKiller_ZhaoDao" }, { 700.0, 40.0, "AquaKiller_ZhaoDao" } }),
        W(3199.3, { { 250.0, 60.0, "HuoTieRen_Fist" }, { 500.0, -60.0, "HuoTieRen_Fist" }, { 750.0, 0.0, "GuiChai_Black_Gun" }, { -900.0, 0.0, "HuoTieRen_Fist" } }),
    } },
    h1 = { lane = "meigu_h1", secret = "ximeng", name = "倾屋泥滩", en = "MUDDY RUINS", next = { "h2" }, waves = {
        W(1300.0, { { 250.0, 60.0, "GuiChai_Black_TwinBlade" }, { 500.0, -60.0, "AquaKiller_ZhaoDao" } }),
        W(2521.8, { { 300.0, 0.0, "BaiheDisciple_FishingNet", "E" }, { 600.0, 90.0, "GuiChai_Black_TwinBlade" } }),
    } },
    h2 = { lane = "meigu_h2", near = 0.2, secret = "ximeng", name = "断桅雪坳", en = "BROKEN MAST HOLLOW", waves = {
        W(5988.8, {}, { 550.0, 0.0, "YuCong_WuLi", 0.60 }, { { 475.0, -125.0, "YuCong_Bing", 0.60 }, { 625.0, 125.0, "YuCong_HunDun", 0.60 } }),
    } },
} }
LEVELS.yiji = { first = "s1", steps = 3, lvl = 13, name = "幻术遗迹", en = "ILLUSION RUINS", level = "PBZ_Huanshuyiji2_WP", pitch = 16.0, next = { "wharf", "deng" }, scenes = {
    s1 = { lane = "yiji_s1", near = 0.2, name = "雪脊冰原", en = "SNOW RIDGE", next = { "s2a", "s2b" }, doors = { { s = 3162.6, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Club_Yellow" }, { 500.0, -60.0, "MaleDoll_Ice" } }),
        W(3162.6, { { 250.0, 60.0, "MaleThug_Club_Yellow" }, { 500.0, -60.0, "MaleThug_Club_Yellow" }, { 750.0, 0.0, "FemaleDoll_QinNv_Ice" } }),
        W(5025.2, { { 300.0, 0.0, "RenTuZi_Ice", "E" }, { 600.0, 90.0, "MaleThug_Club_Yellow" }, { 600.0, -90.0, "MaleDoll_Ice" } }),
    } },
    s2a = { lane = "yiji_s2a", near = 0.2, name = "蓝冰崖", en = "BLUE ICE CLIFF", tag = "蓝冰崖 · 灭法之法：寒岁", tagEn = "BLUE ICE CLIFF: ACOLYTE HANSUI", next = { "s3" }, doors = { { s = 3113.2, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_YuGu" }, { 500.0, -60.0, "MaleThug_TwinAxe" }, { 700.0, 0.0, "MaleDoll_YuGu" } }),
        W(3113.2, { { 250.0, 60.0, "MaleDoll_YuGu" }, { 500.0, -60.0, "MaleDoll_YuGu" }, { 700.0, 40.0, "MaleThug_TwinAxe" } }),
        W(4926.4, { { 300.0, 0.0, "SnowKiller_Sickle", "E" }, { 600.0, 90.0, "MaleDoll_YuGu" }, { 600.0, -90.0, "MaleThug_TwinAxe" } }),
        W(6739.6, {}, { 550.0, 0.0, "QiShu_Bing" }),
    } },
    s2b = { lane = "yiji_s2b", near = 0.2, name = "冻湖栈桥", en = "FROZEN PIER", next = { "s3" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_TwinAxe" }, { 500.0, -60.0, "MaleDoll_YuGu" } }),
        W(3375.2, { { 250.0, 60.0, "MaleThug_TwinAxe" }, { 500.0, -60.0, "MaleThug_TwinAxe" }, { 750.0, 0.0, "FemaleDoll_GeNv_Ice" }, { -900.0, 0.0, "MaleThug_TwinAxe" } }),
        W(5450.4, { { 250.0, 60.0, "MaleThug_TwinAxe" }, { 500.0, -60.0, "MaleDoll_YuGu" }, { 750.0, 0.0, "FemaleDoll_GeNv_Ice" } }),
        W(7525.6, { { 300.0, 0.0, "DaTouWaWa_WaWaWa_Ice", "E" }, { 600.0, 90.0, "MaleThug_TwinAxe" }, { 600.0, -90.0, "MaleDoll_YuGu" } }),
    } },
    s3 = { lane = "yiji_s3", near = 0.2, name = "极光冰洞", en = "AURORA CAVERN", waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Ice" }, { 500.0, -60.0, "MaleThug_Club_Yellow" } }),
        W(3527.9, { { 250.0, 60.0, "MaleDoll_Ice" }, { 500.0, -60.0, "MaleDoll_Ice" }, { 750.0, 0.0, "FemaleDoll_QinNv_Ice" } }),
        W(5755.9, { { 300.0, 0.0, "RenTuZi_Ice", "E" }, { 600.0, 90.0, "MaleDoll_Ice" }, { 600.0, -90.0, "MaleThug_Club_Yellow" } }),
        W(7983.8, {}, { 550.0, 0.0, "MoTian" }),
    } },
    d1 = { lane = "yiji_d1", near = 0.2, side = true, name = "极光湖心", en = "AURORA LAKE", chest = { 8080.0, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Club_Yellow" }, { 500.0, -60.0, "MaleDoll_Ice" }, { 750.0, 0.0, "BombMan_Ice" } }),
        W(3266.7, { { 250.0, 60.0, "MaleThug_Club_Yellow" }, { 500.0, -60.0, "MaleThug_Club_Yellow" }, { 700.0, 40.0, "MaleDoll_Ice" } }),
        W(5233.3, { { 250.0, 60.0, "MaleThug_Club_Yellow" }, { 500.0, -60.0, "MaleDoll_Ice" }, { 750.0, 0.0, "BombMan_Ice" }, { -900.0, 0.0, "MaleThug_Club_Yellow" } }),
        W(7200.0, { { 250.0, 60.0, "MaleThug_Club_Yellow" }, { 500.0, -60.0, "MaleThug_Club_Yellow" }, { 750.0, 0.0, "BombMan_Ice" } }),
    } },
    d2 = { lane = "yiji_d2", near = 0.2, side = true, name = "积雪石滩", en = "SNOWY BOULDERS", chest = { 8329.6, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_YuGu" }, { 500.0, -60.0, "MaleThug_TwinAxe" }, { 700.0, 40.0, "MaleThug_TwinAxe" } }),
        W(3349.9, { { 250.0, 60.0, "MaleDoll_YuGu" }, { 500.0, -60.0, "MaleDoll_YuGu" }, { 750.0, 0.0, "FemaleDoll_GeNv_Ice" }, { -900.0, 0.0, "MaleDoll_YuGu" } }),
        W(5399.8, { { 250.0, 60.0, "MaleDoll_YuGu" }, { 500.0, -60.0, "MaleThug_TwinAxe" }, { 750.0, 0.0, "FemaleDoll_GeNv_Ice" } }),
        W(7449.6, { { 250.0, 60.0, "MaleDoll_YuGu" }, { 500.0, -60.0, "MaleDoll_YuGu" }, { 700.0, 40.0, "MaleThug_TwinAxe" } }),
    } },
} }
LEVELS.houjie = { first = "s1", steps = 6, lvl = 14, name = "后街", en = "BACKSTREETS", level = "PBZ_Houjie_WP", pitch = 16.0, next = { "zhulin" }, scenes = {
    s1 = { lane = "houjie_s1", name = "银杏空院", en = "GINKGO YARD", next = { "s2a", "s2b" }, doors = { { s = 3025.3, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "BaiheDisciple_Knife" }, { 500.0, -60.0, "HuaShan_Normal_White" } }),
        W(3025.3, { { 300.0, 0.0, "HuaShan_Normal_Blue", "E" }, { 600.0, 90.0, "BaiheDisciple_Knife" } }),
    } },
    s2a = { lane = "houjie_s2a", near = 0.2, name = "戏声水塘", en = "OPERA POND", tag = "戏声水塘 · 神医：谢秋冬", tagEn = "OPERA POND: XIE QIUDONG, THE DIVINE HEALER", next = { "s3" }, waves = {
        W(1300.0, { { 300.0, 0.0, "DaTouWaWa_HouHouHou", "E" }, { 600.0, 90.0, "GuiChai_Black_TwinBlade" } }),
        W(3739.7, {}, { 550.0, 0.0, "Maddoctor_Elite" }),
    } },
    s2b = { lane = "houjie_s2b", near = 0.2, name = "木寨院", en = "TIMBER YARD", tag = "木寨院 · 女妖骨婉约", tagEn = "TIMBER YARD: GU WANYUE, THE WAILING WRAITH", next = { "s3" }, doors = { { s = 1300.0, side = 1, to = "d3" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "GuiChai_White", "E" }, { 600.0, 90.0, "DaTouWaWa_HaHaHa_Sword" }, { 600.0, -90.0, "EMei_EMeiCi" } }),
        W(3239.7, {}, { 550.0, 0.0, "GuWanYue" }),
    } },
    s3 = { lane = "houjie_s3", name = "封印荒庙", en = "SEALED SHRINE", next = { "s4a", "s4b" }, waves = {
        W(1300.0, { { 250.0, 60.0, "EMei_EMeiCi" }, { 500.0, -60.0, "MaleDoll_Half_Up" } }),
        W(3645.0, { { 300.0, 0.0, "HuaShan_Normal_Blue", "E" }, { 600.0, 90.0, "EMei_EMeiCi" } }),
        W(5990.0, {}, { 550.0, 0.0, "WuXuan" }),
    } },
    s4a = { lane = "houjie_s4a", near = 0.2, name = "纸钱街", en = "PAPER MONEY LANE", tag = "纸钱街 · 水行帮主：游龙", tagEn = "PAPER MONEY LANE: YOU LOONG, LEADER OF THE BLACKWATE", next = { "s5" }, waves = {
        W(1300.0, { { 300.0, 0.0, "DaTouWaWa_HouHouHou", "E" }, { 600.0, 90.0, "HuaShan_Normal_White" } }),
        W(4490.2, {}, { 550.0, 0.0, "YouLong_SecondBrother" }),
    } },
    s4b = { lane = "houjie_s4b", near = 0.2, name = "草棚酒坊", en = "THATCHED BREWERY", tag = "草棚酒坊 · 灭法之法：雷婷", tagEn = "THATCHED BREWERY: ACOLYTE LEITING", next = { "s5" }, waves = {
        W(1300.0, { { 300.0, 0.0, "GuiChai_White", "E" }, { 600.0, 90.0, "EMei_Sword_DouLi" }, { 600.0, -90.0, "MaleDoll_Half_Up" } }),
        W(4738.2, {}, { 550.0, 0.0, "QiShu_Lei" }),
    } },
    s5 = { lane = "houjie_s5", near = 0.2, name = "舞狮馆门前", en = "LION DANCE HALL", next = { "s6" }, doors = { { s = 1300.0, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "HuaShan_Normal_Blue", "E" }, { 600.0, 90.0, "MaleDoll_Half_Up" }, { 600.0, -90.0, "GuiChai_Black_TwinBlade" } }),
        W(3489.9, {}, { 550.0, 0.0, "LionDancer" }),
    } },
    s6 = { lane = "houjie_s6", near = 0.2, name = "焦林火场", en = "BURNING GROVE", waves = {
        W(1300.0, { { 300.0, 0.0, "DaTouWaWa_HouHouHou", "E" }, { 600.0, 90.0, "BaiheDisciple_Knife" } }),
        W(4739.6, {}, { 550.0, 0.0, "ChangHong_Spear" }),
    } },
    d1 = { lane = "houjie_d1", near = 0.2, side = true, name = "血石坪", en = "BLOODSTAINED COURT", chest = { 2829.7, 60.0 }, waves = {
        W(1462.4, { { 250.0, 60.0, "GuiChai_Black_TwinBlade" }, { 500.0, -60.0, "BaiheDisciple_Knife" }, { 700.0, 40.0, "BaiheDisciple_Knife" } }),
    } },
    d2 = { lane = "houjie_d2", near = 0.2, side = true, name = "破船溪", en = "WRECKED BOAT CREEK", chest = { 3075.4, 60.0 }, waves = {
        W(1572.9, { { 250.0, 60.0, "DaTouWaWa_HaHaHa_Sword" }, { 500.0, -60.0, "EMei_EMeiCi" }, { 750.0, 0.0, "MadDoctor" } }),
    } },
    d3 = { lane = "houjie_d3", near = 0.2, side = true, name = "石墙后山", en = "BEHIND THE STONE WALL", chest = { 2579.4, 60.0 }, waves = {
        W(1349.7, { { 250.0, 60.0, "EMei_EMeiCi" }, { 500.0, -60.0, "MaleDoll_Half_Up" }, { 750.0, 0.0, "ArrowMan_FireBow" } }),
    } },
} }
LEVELS.ximeng = { first = "s1", steps = 4, lvl = 14, name = "戏梦山庄", en = "MIRAGE ESTATE", level = "PBZ_Ximeng_WP", pitch = 16.0, next = { "zhulin" }, scenes = {
    s1 = { lane = "ximeng_s1", name = "放灯湖", en = "LANTERN LAKE", next = { "s2a", "s2b" }, doors = { { s = 3458.5, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "FemaleDoll_Head" }, { 500.0, -60.0, "MaleDoll_Half_Up" } }),
        W(3458.5, { { 250.0, 60.0, "FemaleDoll_Head" }, { 500.0, -60.0, "FemaleDoll_Head" }, { 750.0, 0.0, "MaleDoll_Cannon" }, { -900.0, 0.0, "FemaleDoll_Head" } }),
        W(5616.9, { { 250.0, 60.0, "FemaleDoll_Head" }, { 500.0, -60.0, "MaleDoll_Half_Up" }, { 750.0, 0.0, "MaleDoll_Cannon" } }),
        W(7775.4, { { 300.0, 0.0, "FemaleDoll_Golden", "E" }, { 600.0, 90.0, "FemaleDoll_Head" }, { 600.0, -90.0, "MaleDoll_Half_Up" } }),
    } },
    s2a = { lane = "ximeng_s2a", name = "演武场", en = "DRILL GROUND", tag = "演武场 · 十二号·偃月刀偶：玉鼎", tagEn = "DRILL GROUND: YUDING, NO.12, CRESCENT BLADE PUPP", next = { "s3" }, waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleDoll_TieChiSan", "E" }, { 600.0, 90.0, "FemaleDoll_Sword" }, { 600.0, -90.0, "FemaleDoll_Head" } }),
        W(2740.2, {}, { 550.0, 0.0, "FemaleVessel_YuDing" }),
    } },
    s2b = { lane = "ximeng_s2b", name = "月门庭院", en = "MOON GATE COURT", tag = "月门庭院 · 赤影骨刃：囚锋", tagEn = "MOON GATE COURT: QIU FENG, THE CRIMSON BONEBLADE", next = { "s3" }, doors = { { s = 1300.0, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "YingMei_Cyan", "E" }, { 600.0, 90.0, "MaleDoll_Weaponless" } }),
        W(4240.3, {}, { 550.0, 0.0, "YingMei_RedShadowBoneBlade" }),
    } },
    s3 = { lane = "ximeng_s3", near = 0.2, name = "红墙大院", en = "RED WALL COURT", next = { "s4" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Half_Up" }, { 500.0, -60.0, "FemaleDoll_Head" } }),
        W(3112.9, { { 250.0, 60.0, "MaleDoll_Half_Up" }, { 500.0, -60.0, "MaleDoll_Half_Up" }, { 750.0, 0.0, "MaleDoll_Cannon" }, { -900.0, 0.0, "MaleDoll_Half_Up" } }),
        W(4925.7, { { 300.0, 0.0, "MaleDoll_GuiQiangDun", "E" }, { 600.0, 90.0, "MaleDoll_Half_Up" } }),
        W(6738.6, {}, { 550.0, 0.0, "MoTian_LongZhu_02" }),
    } },
    s4 = { lane = "ximeng_s4", near = 0.2, name = "火祭台", en = "FIRE ALTAR", waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleDoll_Golden", "E" }, { 600.0, 90.0, "FemaleDoll_Weaponless" }, { 600.0, -90.0, "MaleDoll_Half_Up" } }),
        W(3239.8, {}, { 550.0, 0.0, "LeiDang" }),
    } },
    d1 = { lane = "ximeng_d1", near = 0.2, side = true, name = "水上戏台", en = "WATER STAGE", chest = { 2579.7, 60.0 }, waves = {
        W(1349.9, { { 250.0, 60.0, "MaleDoll_Half_Down" }, { 500.0, -60.0, "FemaleDoll_Head" }, { 750.0, 0.0, "MaleDoll_Cannon" } }),
    } },
    d2 = { lane = "ximeng_d2", near = 0.2, side = true, name = "红毯祭场", en = "RED CARPET RITE", chest = { 3080.1, 60.0 }, waves = {
        W(1575.1, { { 250.0, 60.0, "FemaleDoll_Head" }, { 500.0, -60.0, "MaleDoll_Half_Up" }, { 700.0, 40.0, "MaleDoll_Half_Up" } }),
    } },
} }
LEVELS.deng = { first = "s1", steps = 5, lvl = 14, name = "枷笼山", en = "MOUNTAIN OF IMPRISONMENT", level = "PBZ_DengDingShanDao_WP", pitch = 16.0, next = { "duanya" }, scenes = {
    s1 = { lane = "deng_s1", near = 0.2, name = "山脚木屋", en = "FOOTHILL CABIN", next = { "s2a", "s2b" }, doors = { { s = 3124.1, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Sword_Blue_Shield" }, { 500.0, -60.0, "MaleThug_Sword_Blue" } }),
        W(3124.1, { { 250.0, 60.0, "MaleThug_Sword_Blue_Shield" }, { 500.0, -60.0, "MaleThug_Sword_Blue_Shield" }, { 750.0, 0.0, "ArrowMan_FireBow" } }),
        W(4948.3, { { 250.0, 60.0, "MaleThug_Sword_Blue_Shield" }, { 500.0, -60.0, "MaleThug_Sword_Blue" }, { 700.0, 40.0, "MaleThug_Sword_Blue" } }),
        W(6772.4, { { 300.0, 0.0, "DogTamer", "E" }, { 600.0, 90.0, "MaleThug_Sword_Blue_Shield" }, { 600.0, -90.0, "MaleThug_Sword_Blue" } }),
    } },
    s2a = { lane = "deng_s2a", name = "废矿栈道", en = "ABANDONED MINE", tag = "废矿栈道 · 疯婆子奎艳艳", tagEn = "ABANDONED MINE: KUI YANYAN, THE DERANGED", next = { "s3" }, doors = { { s = 1300.0, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleThug_BigKnife", "E" }, { 600.0, 90.0, "Dog" } }),
        W(4739.3, {}, { 550.0, 0.0, "YanYan_Club" }),
    } },
    s2b = { lane = "deng_s2b", name = "苔石坡", en = "MOSSY SLOPE", tag = "苔石坡 · 癫狂暴徒：铁杀", tagEn = "MOSSY SLOPE: IRON BUTCHER, THE FRENZIED BRUTE", next = { "s3" }, waves = {
        W(1300.0, { { 300.0, 0.0, "FemaleThug_RongZhuang", "E" }, { 600.0, 90.0, "GoldMaskMan" }, { 600.0, -90.0, "MaleThug_Sword_Blue" } }),
        W(4488.9, {}, { 550.0, 0.0, "MobMan_Elite" }),
    } },
    s3 = { lane = "deng_s3", name = "巨树之根", en = "ROOTS OF THE GIANT TREE", next = { "s4a", "s4b" }, waves = {
        W(1300.0, { { 300.0, 0.0, "IronMaskMan", "E" }, { 600.0, 90.0, "ArrowMan_Sword" }, { 600.0, -90.0, "GoldMaskMan" } }),
        W(3739.6, {}, { 550.0, 0.0, "GreatBladeMan" }),
    } },
    s4a = { lane = "deng_s4a", name = "石砌大院", en = "STONE COURTYARD", tag = "石砌大院 · 玉面郎君", tagEn = "STONE COURTYARD: JADE-FACE", next = { "s5" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_TwinAxe" }, { 500.0, -60.0, "MaleThug_Sword_Blue" }, { 700.0, 0.0, "MaleThug_TwinAxe" } }),
        W(3270.3, { { 300.0, 0.0, "DogTamer", "E" }, { 600.0, 90.0, "MaleThug_TwinAxe" }, { 600.0, -90.0, "MaleThug_Sword_Blue" } }),
        W(5240.6, {}, { 550.0, 0.0, "JadeMaskMan" }),
    } },
    s4b = { lane = "deng_s4b", name = "绳梯崖下", en = "BELOW THE ROPE LADDER", next = { "s5" }, doors = { { s = 3774.4, side = 1, to = "d3" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Sword_Blue" }, { 500.0, -60.0, "GoldMaskMan" } }),
        W(3774.4, { { 300.0, 0.0, "FemaleThug_BigKnife", "E" }, { 600.0, 90.0, "MaleThug_Sword_Blue" }, { 600.0, -90.0, "GoldMaskMan" } }),
    } },
    s5 = { lane = "deng_s5", near = 0.2, name = "红幕擂台", en = "CRIMSON CURTAIN ARENA", waves = {
        W(1300.0, { { 250.0, 60.0, "MaleThug_Sword_Blue_Shield" }, { 500.0, -60.0, "MaleThug_Sword_Blue" } }),
        W(3696.7, { { 250.0, 60.0, "MaleThug_Sword_Blue_Shield" }, { 500.0, -60.0, "MaleThug_Sword_Blue_Shield" }, { 750.0, 0.0, "CrossBow" } }),
        W(6093.5, { { 300.0, 0.0, "FemaleThug_RongZhuang", "E" }, { 600.0, 90.0, "MaleThug_Sword_Blue_Shield" }, { 600.0, -90.0, "MaleThug_Sword_Blue" } }),
        W(8490.2, {}, { 550.0, 0.0, "MBoss" }),
    } },
    d1 = { lane = "deng_d1", near = 0.2, side = true, name = "坍塌工棚", en = "COLLAPSED WORKSHOP", chest = { 3830.2, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "Dog" }, { 500.0, -60.0, "GoldMaskMan" }, { 750.0, 0.0, "ArrowMan_Bow" } }),
        W(2950.2, { { 250.0, 60.0, "Dog" }, { 500.0, -60.0, "Dog" }, { 700.0, 40.0, "GoldMaskMan" } }),
    } },
    d2 = { lane = "deng_d2", side = true, name = "铁索灯龛", en = "CHAINS AND LANTERNS", chest = { 3580.7, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "GoldMaskMan" }, { 500.0, -60.0, "MaleThug_Sword_Blue" }, { 700.0, 40.0, "MaleThug_Sword_Blue" } }),
        W(2700.7, { { 250.0, 60.0, "GoldMaskMan" }, { 500.0, -60.0, "GoldMaskMan" }, { 750.0, 0.0, "ArrowMan_FireBow" }, { -900.0, 0.0, "GoldMaskMan" } }),
    } },
    d3 = { lane = "deng_d3", side = true, name = "雾中凉亭", en = "PAVILION IN THE MIST", chest = { 2579.7, 60.0 }, waves = {
        W(1349.8, { { 250.0, 60.0, "ArrowMan_Sword" }, { 500.0, -60.0, "GoldMaskMan" }, { 750.0, 0.0, "BombMan" } }),
    } },
} }
LEVELS.duanya = { first = "s1", steps = 3, lvl = 16, name = "断魂崖", en = "SOULREND CLIFF", level = "PBZ_Duanhun_WP", pitch = 16.0, next = { "shan" }, scenes = {
    s1 = { lane = "duanya_s1", near = 0.2, name = "银白之路", en = "THE SILVER PATH", next = { "s2a", "s2b" }, doors = { { s = 3287.2, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "FemaleDoll_Weaponless" }, { 500.0, -60.0, "MaleDoll_QiangDun" } }),
        W(3287.2, { { 250.0, 60.0, "FemaleDoll_Weaponless" }, { 500.0, -60.0, "FemaleDoll_Weaponless" }, { 700.0, 40.0, "MaleDoll_QiangDun" } }),
        W(5274.4, { { 300.0, 0.0, "FemaleDoll_TieChiSan", "E" }, { 600.0, 90.0, "FemaleDoll_Weaponless" }, { 600.0, -90.0, "MaleDoll_QiangDun" } }),
    } },
    s2a = { lane = "duanya_s2a", near = 0.2, name = "最后的正道营地", en = "LAST MANDATE CAMP", next = { "s3" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "FemaleDoll_Sword" } }),
        W(3025.3, { { 300.0, 0.0, "YingMei_Cyan", "E" }, { 600.0, 90.0, "MaleDoll_Weaponless" }, { 600.0, -90.0, "FemaleDoll_Sword" } }),
    } },
    s2b = { lane = "duanya_s2b", near = 0.2, name = "黄沙荒原", en = "GOLDEN WASTES", next = { "s3" }, doors = { { s = 3274.3, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "FemaleDoll_Sword" }, { 500.0, -60.0, "MaleDoll_Weaponless" } }),
        W(3274.3, { { 300.0, 0.0, "FemaleDoll_TieChiSan", "E" }, { 600.0, 90.0, "FemaleDoll_Sword" } }),
    } },
    s3 = { lane = "duanya_s3", near = 0.2, name = "巨物盘踞处", en = "LAIR OF THE COLOSSUS", waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_QiangDun" }, { 500.0, -60.0, "FemaleDoll_Weaponless" }, { 700.0, 0.0, "MaleDoll_QiangDun" } }),
        W(3863.2, { { 250.0, 60.0, "MaleDoll_QiangDun" }, { 500.0, -60.0, "MaleDoll_QiangDun" }, { 700.0, 40.0, "FemaleDoll_Weaponless" } }),
        W(6426.4, { { 300.0, 0.0, "YingMei_Cyan", "E" }, { 600.0, 90.0, "MaleDoll_QiangDun" }, { 600.0, -90.0, "FemaleDoll_Weaponless" } }),
        W(8989.6, {}, { 550.0, 0.0, "PowerMan" }),
    } },
    d1 = { lane = "duanya_d1", near = 0.2, side = true, name = "晚照崖壁", en = "TWILIGHT CLIFF", chest = { 2829.3, 60.0 }, waves = {
        W(1462.2, { { 250.0, 60.0, "FemaleDoll_Weaponless" }, { 500.0, -60.0, "MaleDoll_QiangDun" }, { 700.0, 40.0, "MaleDoll_QiangDun" } }),
    } },
    d2 = { lane = "duanya_d2", near = 0.2, side = true, name = "流沙丘", en = "SHIFTING DUNES", chest = { 2830.5, 60.0 }, waves = {
        W(1462.7, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "FemaleDoll_Sword" }, { 750.0, 0.0, "MaleDoll_Cannon" } }),
    } },
} }
LEVELS.zhulin = { first = "s1", steps = 3, lvl = 16, name = "竹林古屋", en = "BAMBOO LODGE", level = "PBZ_WP_ZhuLinGuWu", raw = true, pitch = 16.0, next = { "shan" }, scenes = {
    s1 = { lane = "zhulin_s1", near = 0.2, name = "荷塘", en = "LOTUS POND", next = { "s2a", "s2b" }, doors = { { s = 3525.2, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "HuaShan_Normal_Blue" }, { 500.0, -60.0, "YingMei_Cyan" } }),
        W(3525.2, { { 300.0, 0.0, "HuaShan_TwinSword", "E" }, { 600.0, 90.0, "HuaShan_Normal_Blue" }, { 600.0, -90.0, "YingMei_Cyan" } }),
    } },
    s2a = { lane = "zhulin_s2a", name = "竹桥渡口", en = "BAMBOO CROSSING", next = { "s3" }, doors = { { s = 3536.5, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "EMei_Sword_DouLi" }, { 500.0, -60.0, "ArrowMan_Sword" } }),
        W(3536.5, { { 250.0, 60.0, "EMei_Sword_DouLi" }, { 500.0, -60.0, "EMei_Sword_DouLi" }, { 750.0, 0.0, "ArrowMan_Bow" }, { -900.0, 0.0, "EMei_Sword_DouLi" } }),
        W(5773.0, { { 300.0, 0.0, "SpearMan_Purple", "E" }, { 600.0, 90.0, "EMei_Sword_DouLi" } }),
    } },
    s2b = { lane = "zhulin_s2b", near = 0.2, name = "荷花深处", en = "DEEP IN THE LOTUS", next = { "s3" }, waves = {
        W(1300.0, { { 250.0, 60.0, "ArrowMan_Sword" }, { 500.0, -60.0, "EMei_Sword_DouLi" } }),
        W(3661.8, { { 250.0, 60.0, "ArrowMan_Sword" }, { 500.0, -60.0, "ArrowMan_Sword" }, { 750.0, 0.0, "EMei_Crossbow" } }),
        W(6023.6, { { 300.0, 0.0, "IronMaskMan", "E" }, { 600.0, 90.0, "ArrowMan_Sword" }, { 600.0, -90.0, "EMei_Sword_DouLi" } }),
    } },
    s3 = { lane = "zhulin_s3", name = "竹屋小院", en = "BAMBOO LODGE YARD", waves = {
        W(1300.0, { { 300.0, 0.0, "HuaShan_TwinSword", "E" }, { 600.0, 90.0, "YingMei_Cyan" } }),
        W(2739.6, {}, { 550.0, 0.0, "ZuoShang" }),
    } },
    d1 = { lane = "zhulin_d1", side = true, name = "月下竹径", en = "MOONLIT BAMBOO", chest = { 3328.6, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "HuaShan_Normal_Blue" }, { 500.0, -60.0, "YingMei_Cyan" }, { 700.0, 40.0, "YingMei_Cyan" } }),
        W(2448.6, { { 250.0, 60.0, "HuaShan_Normal_Blue" }, { 500.0, -60.0, "HuaShan_Normal_Blue" }, { 750.0, 0.0, "EMei_Crossbow" }, { -900.0, 0.0, "HuaShan_Normal_Blue" } }),
    } },
    d2 = { lane = "zhulin_d2", near = 0.2, side = true, name = "芦滩", en = "REED BANK", chest = { 2829.7, 60.0 }, waves = {
        W(1462.4, { { 250.0, 60.0, "EMei_Sword_DouLi" }, { 500.0, -60.0, "ArrowMan_Sword" }, { 750.0, 0.0, "ArrowMan_Bow" } }),
    } },
} }
LEVELS.shan = { first = "s1", steps = 4, lvl = 18, name = "断魂山", en = "MOUNT SOULREND", level = "PBZ_Duanhun_WP", pitch = 16.0, next = { "sky" }, scenes = {
    s1 = { lane = "shan_s1", near = 0.2, name = "雪崖", en = "SNOW CLIFF", next = { "s2" }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Half_Up" }, { 500.0, -60.0, "FemaleDoll_Sword" } }),
        W(3662.7, { { 250.0, 60.0, "MaleDoll_Half_Up" }, { 500.0, -60.0, "MaleDoll_Half_Up" }, { 700.0, 40.0, "FemaleDoll_Sword" } }),
        W(6025.4, { { 300.0, 0.0, "FemaleDoll_Golden", "E" }, { 600.0, 90.0, "MaleDoll_Half_Up" }, { 600.0, -90.0, "FemaleDoll_Sword" } }),
    } },
    s2 = { lane = "shan_s2", near = 0.2, name = "夜雪坡", en = "NIGHT SNOWFIELD", next = { "s3" }, doors = { { s = 3196.4, side = 1, to = "d1" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "YingMei_Cyan" } }),
        W(3196.4, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "MaleDoll_Weaponless" }, { 750.0, 0.0, "MaleDoll_Cannon" }, { -900.0, 0.0, "MaleDoll_Weaponless" } }),
        W(5092.9, { { 300.0, 0.0, "MaleDoll_GuiQiangDun", "E" }, { 600.0, 90.0, "MaleDoll_Weaponless" } }),
        W(6989.3, {}, { 550.0, 0.0, "MengHua" }),
    } },
    s3 = { lane = "shan_s3", near = 0.2, name = "断魂绝顶", en = "SUMMIT OF MOUNT SOULREND", next = { "s4" }, doors = { { s = 3196.7, side = -1, to = "d2" } }, waves = {
        W(1300.0, { { 250.0, 60.0, "YingMei_Cyan" }, { 500.0, -60.0, "MaleDoll_Weaponless" } }),
        W(3196.7, { { 250.0, 60.0, "YingMei_Cyan" }, { 500.0, -60.0, "YingMei_Cyan" }, { 750.0, 0.0, "MaleDoll_Cannon" } }),
        W(5093.4, { { 300.0, 0.0, "YingMei_Cyan", "E" }, { 600.0, 90.0, "YingMei_Cyan" }, { 600.0, -90.0, "MaleDoll_Weaponless" } }),
        W(6990.2, {}, { 550.0, 0.0, "ZuoShang_Ending" }),
    } },
    s4 = { lane = "shan_s4", near = 0.2, name = "幽冥灯湖", en = "LANTERNS OF THE UNDERWORLD", waves = {
        W(1300.0, { { 250.0, 60.0, "FemaleDoll_Sword" }, { 500.0, -60.0, "MaleDoll_Half_Up" }, { 700.0, 0.0, "FemaleDoll_Sword" } }),
        W(3279.8, { { 250.0, 60.0, "FemaleDoll_Sword" }, { 500.0, -60.0, "FemaleDoll_Sword" }, { 700.0, 40.0, "MaleDoll_Half_Up" } }),
        W(5259.5, { { 300.0, 0.0, "FemaleDoll_Golden", "E" }, { 600.0, 90.0, "FemaleDoll_Sword" }, { 600.0, -90.0, "MaleDoll_Half_Up" } }),
        W(7239.3, {}, { 550.0, 0.0, "ZuoShang_P2" }),
    } },
    d1 = { lane = "shan_d1", near = 0.2, side = true, name = "死水枯林", en = "DROWNED FOREST", chest = { 2569.8, 60.0 }, waves = {
        W(1345.4, { { 250.0, 60.0, "MaleDoll_Half_Up" }, { 500.0, -60.0, "FemaleDoll_Sword" }, { 700.0, 40.0, "FemaleDoll_Sword" } }),
    } },
    d2 = { lane = "shan_d2", near = 0.2, side = true, name = "刀锋山脊", en = "BLADE RIDGE", chest = { 3580.0, 60.0 }, waves = {
        W(1300.0, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "YingMei_Cyan" }, { 750.0, 0.0, "MaleDoll_Cannon" } }),
        W(2700.0, { { 250.0, 60.0, "MaleDoll_Weaponless" }, { 500.0, -60.0, "MaleDoll_Weaponless" }, { 750.0, 0.0, "MaleDoll_Cannon" } }),
    } },
} }
end
