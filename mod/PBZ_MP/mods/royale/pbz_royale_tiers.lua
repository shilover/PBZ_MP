-- 自动生成：tools/gen_royale_tiers.py。别手改；游戏大版本 / 再战数据 / 用户单子更新后重跑。格式见 docs/ROYALE_TIERS.md §5。
-- TIERS[1..3]：maps = 关卡名，map_ids = 地图 MapID（Xuesesenlin = 血色森林，没有自己的 MapID），level = 原版区域等级区间（DT_AIAreaLevel）
--   mobs / elites：图鉴 DT_CodexEnemyDataTable 的非 Boss 怪，按所属地图 + 单区域格子定档；lv = 所在地图（区域）的最低区域等级
--   elites = 美术在 /HuaShira/Characters/EliteMonster/ 下的；去掉了和 Boss 共用蓝图的
--   bosses = 非守关、非龙柱；finals：kind = dragon（场地有 BP_FlowInteractActor_DragonPillar / 流程 BPF_LongZhu_N）、
--            gate（原版多阶段遭遇的入口 Boss：再战数据 encounters.phase_ids ≥ 2）
--   mats = 本档升级材料（DT_WeaponData / DT_ShaqiWeaponData 升级数组：1→10 / 10→20 / 20→满）
-- TIER_POOL：用户 12-01 单子第二章按地图列的东西（不累加），存档 ID；BOSS_DROP：Boss → 自己的兵器 / 影武（kill / story）
-- PHASES：多阶段 Boss，phases[1] = 我们生成的那个；same_actor = false：每个阶段是不同的蓝图类（§4）
return {
  NAMES = { [1] = { "入阵者", "WAYFARER" }, [2] = { "破局者", "PATHBREAKER" }, [3] = { "逆天者", "HELLWALKER" }, [4] = { "六十六天", "66 DAYS" } },
  TIERS = {
    [1] = {
      maps = { "PBZ_Xigu_WP", "PBZ_Fujizhilin_WP", "PBZ_Zhengdaodaying_WP" },
      map_ids = { "XiGu", "FuJiZhiLin", "LuJiaCun" },
      level = { 1, 9 },
      mobs = {
        { name = "羽弓客", path = "/PBZCombatAsset/ActorData/Mobs/007_ArrowMan_Bow/BP_Monster_ArrowMan_Bow.BP_Monster_ArrowMan_Bow_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "爆弹客", path = "/PBZCombatAsset/ActorData/Mobs/010_BombMan/BP_Monster_BombMan.BP_Monster_BombMan_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_Hoe.BP_Monster_FemaleThug_Hoe_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "纵火疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_Molotov.BP_Monster_FemaleThug_Molotov_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "双镐疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_TwinHoe.BP_Monster_FemaleThug_TwinHoe_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "鬼差", path = "/PBZCombatAsset/ActorData/Mobs/037_GuiChai/Blueprints/BP_Monster_GuiChai_Black_TwinBlade.BP_Monster_GuiChai_Black_TwinBlade_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "无面剑客", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_Normal_White.BP_Monster_HuaShan_Normal_White_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "活铜人·拳", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoTongRen_BP/BP_Monster_HuoTongRen_Fist.BP_Monster_HuoTongRen_Fist_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "大盾暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_BigShield.BP_Monster_MaleThug_BigShield_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "黄袍暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Club_Yellow.BP_Monster_MaleThug_Club_Yellow_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "荆棘暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Club_Yellow_Shield.BP_Monster_MaleThug_Club_Yellow_Shield_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "长枪暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Spear_Blue.BP_Monster_MaleThug_Spear_Blue_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Sword_Blue.BP_Monster_MaleThug_Sword_Blue_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "刀盾暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Sword_Blue_Shield.BP_Monster_MaleThug_Sword_Blue_Shield_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "投掷暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Throw_Rock_Blue.BP_Monster_MaleThug_Throw_Rock_Blue_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "双斧暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_TwinAxe.BP_Monster_MaleThug_TwinAxe_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "无面枪兵", path = "/PBZCombatAsset/ActorData/Mobs/036_SpearMan/BP_Monster_SpearMan_Spear_White.BP_Monster_SpearMan_Spear_White_C", map = "XiGu", lv = 1 },  -- 图鉴 OwnMapID
        { name = "水行弟子", path = "/PBZCombatAsset/ActorData/Mobs/052_BaiheDisciple/BP_Monster_BaiheDisciple_Knife.BP_Monster_BaiheDisciple_Knife_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "山贼高手", path = "/PBZCombatAsset/ActorData/Mobs/041_Bandit/BP_Monster_Bandit_Sword.BP_Monster_Bandit_Sword_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "狂焰山贼", path = "/PBZCombatAsset/ActorData/Mobs/041_Bandit/BP_Monster_Bandit_Sword_Fire.BP_Monster_Bandit_Sword_Fire_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "马匪", path = "/PBZCombatAsset/ActorData/Mobs/041_Bandit/BP_Monster_Bandit_Sword_Rider.BP_Monster_Bandit_Sword_Rider_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "山贼", path = "/PBZCombatAsset/ActorData/Mobs/041_Bandit/BP_Monster_Bandit_Sword_ShieldBroken.BP_Monster_Bandit_Sword_ShieldBroken_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "狂犬", path = "/PBZCombatAsset/ActorData/Mobs/005_ModDog/BP_Monster_Dog.BP_Monster_Dog_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "白山女徒", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_EMeiCi.BP_Monster_EMei_EMeiCi_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "飞贼", path = "/PBZCombatAsset/ActorData/Mobs/FeiZei/BP_Monster_FeiZei_Normal.BP_Monster_FeiZei_Normal_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "火蒺藜飞贼", path = "/PBZCombatAsset/ActorData/Mobs/FeiZei/BP_Monster_FeiZei_ZongHuoZei.BP_Monster_FeiZei_ZongHuoZei_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "飞刀疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_Dart.BP_Monster_FemaleThug_Dart_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "腐坏疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_Fuhuai.BP_Monster_FemaleThug_Fuhuai_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "活金人·拳", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoJinRen_BP/BP_Monster_HuoJinRen_Fist.BP_Monster_HuoJinRen_Fist_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "活金人·刀", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoJinRen_BP/BP_Monster_HuoJinRen_JiuHuanDao.BP_Monster_HuoJinRen_JiuHuanDao_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "活金人·棍", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoJinRen_BP/BP_Monster_HuoJinRen_TongGun.BP_Monster_HuoJinRen_TongGun_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "乌鸦", path = "/PBZCombatAsset/ActorData/Mobs/017_IllnessCrow/BP_Monster_IllnessCrow_Claw.BP_Monster_IllnessCrow_Claw_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "腐坏暴徒", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Axe_Corrupted.BP_Monster_MaleThug_Axe_Corrupted_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "腐坏纵火狂", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Throw_Molotov_Corrupted.BP_Monster_MaleThug_Throw_Molotov_Corrupted_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "“机灵鬼”", path = "/PBZCombatAsset/ActorData/Mobs/023_Vessel_Child/BP_Monster_Vessel_Child.BP_Monster_Vessel_Child_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID
        { name = "剑盾人偶", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_Sword.BP_Monster_FemaleDoll_Sword_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "阴体人偶", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_Weaponless.BP_Monster_FemaleDoll_Weaponless_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "阳体人偶：下半身", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_Half_Down.BP_Monster_MaleDoll_Half_Down_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "阳体人偶：上半身", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_Half_Up.BP_Monster_MaleDoll_Half_Up_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "枪盾人偶", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_QiangDun.BP_Monster_MaleDoll_QiangDun_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "阳体人偶", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_Weaponless.BP_Monster_MaleDoll_Weaponless_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "“和事佬”", path = "/PBZCombatAsset/ActorData/Mobs/022_Vessel_Elder/BP_Monster_Vessel_Elder.BP_Monster_Vessel_Elder_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "“村中长老”", path = "/PBZCombatAsset/ActorData/Mobs/022_Vessel_Elder/BP_Monster_Vessel_Elder_Poison.BP_Monster_Vessel_Elder_Poison_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "“大娘亲”", path = "/PBZCombatAsset/ActorData/Mobs/024_Vessel_Giant/BP_Monster_Vessel_Giant.BP_Monster_Vessel_Giant_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "“憨哥哥”", path = "/PBZCombatAsset/ActorData/Mobs/021_Vessel_Man/BP_Monster_Vessel_Man.BP_Monster_Vessel_Man_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "“癫秀才”", path = "/PBZCombatAsset/ActorData/Mobs/019_Vessel_Vagrant/BP_Monster_Vessel_Vagrant.BP_Monster_Vessel_Vagrant_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
        { name = "“村花姐”", path = "/PBZCombatAsset/ActorData/Mobs/020_Vessel_Woman/BP_Monster_Vessel_Woman.BP_Monster_Vessel_Woman_C", map = "LuJiaCun", lv = 7 },  -- 图鉴 OwnMapID
      },
      elites = {
        { name = "驯犬客", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_DogTamer.BP_Monster_DogTamer_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID；美术目录 EliteMonster/Dogtamer（目录名 = 类名）
        { name = "人屠子", path = "/PBZCombatAsset/ActorData/Mobs/066_RenTuZi/BP_Monster_RenTuZi.BP_Monster_RenTuZi_C", map = "FuJiZhiLin", lv = 4 },  -- 图鉴 OwnMapID；美术目录 EliteMonster/RenTuZi
      },
      bosses = {
        { id = "BP_Monster_AHua_GuiTouDao", name = "新娘阿花", path = "/PBZCombatAsset/ActorData/Mobs/042_AHua/BP_Monster_AHua_GuiTouDao.BP_Monster_AHua_GuiTouDao_C", map = "XiGu", world = "PBZ_Xigu_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_MobMan_Elite_Sword", name = "痴狂暴徒：残钢", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_MobMan_Elite_Sword.BP_Monster_MobMan_Elite_Sword_C", map = "XiGu", world = "PBZ_Xigu_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_PengMeng_Axe", name = "斧老大：彭猛", path = "/PBZCombatAsset/ActorData/Mobs/044_PengMeng/BP_Monster_PengMeng_Axe.BP_Monster_PengMeng_Axe_C", map = "XiGu", world = "PBZ_Xigu_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_HuaQianXIao", name = "剑痴：花千笑", path = "/PBZCombatAsset/ActorData/Mobs/HuaQianXiao/BP_Monster_HuaQianXIao.BP_Monster_HuaQianXIao_C", map = "FuJiZhiLin", world = "PBZ_Fujizhilin_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_JingYe", name = "亡命徒：荆野", path = "/PBZCombatAsset/ActorData/Mobs/045_JingYe/BP_Monster_JingYe.BP_Monster_JingYe_C", map = "FuJiZhiLin", world = "PBZ_Fujizhilin_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_LuanShi", name = "拳痴：铁狂", path = "/PBZCombatAsset/ActorData/Mobs/Luanshi/BP_Monster_LuanShi.BP_Monster_LuanShi_C", map = "FuJiZhiLin", world = "PBZ_Fujizhilin_WP" },  -- 单区域格子 FujizhilinC
        { id = "BP_Monster_BiYuan", name = "天玄派：毕远掌门残躯", path = "/PBZCombatAsset/ActorData/Mobs/072_CanQu_BiYuan/BP_Monster_BiYuan.BP_Monster_BiYuan_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_CanQu_BiHai", name = "苦叶寺：碧海大师残躯", path = "/PBZCombatAsset/ActorData/Mobs/CanQu_BiHai/BP_Monster_CanQu_BiHai.BP_Monster_CanQu_BiHai_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_Danghui", name = "操偶师：荡秽", path = "/PBZCombatAsset/ActorData/Mobs/DangHui/BP_Monster_Danghui.BP_Monster_Danghui_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_FemaleVessel_YuZan", name = "三号·乐师偶：“玉瓒”", path = "/PBZCombatAsset/ActorData/Mobs/068_YuZan/BP_Monster_FemaleVessel_YuZan.BP_Monster_FemaleVessel_YuZan_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_QiShu_Huo", name = "灭法之法：炎茹", path = "/PBZCombatAsset/ActorData/Mobs/QiShu/BP_Monster_QiShu_Huo.BP_Monster_QiShu_Huo_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 单区域格子 LujiacunB
        { id = "BP_Monster_TieGui", name = "少主护卫：铁鬼", path = "/PBZCombatAsset/ActorData/Mobs/Luanshi/BP_Monster_TieGui.BP_Monster_TieGui_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_Yuu", name = "少主护卫：玉妖", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_Yuu.BP_Monster_Yuu_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_Zhuobi", name = "守门人拙壁", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_Zhuobi.BP_Monster_Zhuobi_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
      },
      finals = {
        { id = "BP_Monster_MoTian_LongZhu_01", name = "金面具黑衣人", path = "/PBZCombatAsset/ActorData/Mobs/067_MoTian/BP_Monster_MoTian_LongZhu_01.BP_Monster_MoTian_LongZhu_01_C", map = "XiGu", world = "PBZ_Xigu_WP", kind = "dragon" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_MoTian_LongZhu_03", name = "金面具黑衣人 · 第二试炼", path = "/PBZCombatAsset/ActorData/Mobs/067_MoTian/BP_Monster_MoTian_LongZhu_03.BP_Monster_MoTian_LongZhu_03_C", map = "FuJiZhiLin", world = "PBZ_Fujizhilin_WP", kind = "dragon" },  -- 场地入口最近的钟（DT_BellData）
        { id = "BP_Monster_HookMan", name = "追命：第一阶段", path = "/PBZCombatAsset/ActorData/Mobs/048_HookMan/BP_Monster_HookMan.BP_Monster_HookMan_C", map = "XiGu", world = "PBZ_Xigu_WP", kind = "gate" },  -- 场地入口最近的钟（DT_BellData）
        { id = "BP_Monster_YuCong_FirstTime", name = "三张脸的诡异魔偶", path = "/PBZCombatAsset/ActorData/Mobs/YuCong/BP_Monster_YuCong_FirstTime.BP_Monster_YuCong_FirstTime_C", map = "XiGu", world = "PBZ_Xigu_WP", kind = "gate" },  -- 用户 12-01 定：前期三面魔偶当入阵者通关 Boss（从 BOSS_SKIP 单独放出来）；12-01 实测能打死（单独生成、用户手打两次）；单区域格子 XiguA
        { id = "BP_Monster_ChiLian", name = "双蛇夫人：白赤练", path = "/PBZCombatAsset/ActorData/Mobs/063_ChiLian_P1/BP_Monster_ChiLian.BP_Monster_ChiLian_C", map = "FuJiZhiLin", world = "PBZ_Fujizhilin_WP", kind = "gate" },  -- 单区域格子 FujizhilinC
        { id = "BP_Monster_MuXiaoKui", name = "“组织”少主：沐小葵", path = "/PBZCombatAsset/ActorData/Mobs/062_MuXiaoKui/BP_Monster_MuXiaoKui.BP_Monster_MuXiaoKui_C", map = "LuJiaCun", world = "PBZ_Zhengdaodaying_WP", kind = "gate" },  -- 图鉴 OwnMapID
      },
      mats = { "Weapon_Material_01", "Weapon_Material_04", "Weapon_Material_07", "Weapon_Material_10", "Weapon_Material_13", "Weapon_Material_16", "Weapon_Material_19", "Weapon_Material_22", "Weapon_Material_25" },
    },
    [2] = {
      maps = { "PBZ_Pangzhen_WP", "PBZ_Houjie_WP" },
      map_ids = { "PangZhen", "HouJie" },
      level = { 10, 15 },
      mobs = {
        { name = "哈哈哈", path = "/PBZCombatAsset/ActorData/Mobs/DaTouWaWa/BP_Monster_DaTouWaWa_HaHaHa_Sword.BP_Monster_DaTouWaWa_HaHaHa_Sword_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "嘿嘿嘿", path = "/PBZCombatAsset/ActorData/Mobs/DaTouWaWa/BP_Monster_DaTouWaWa_HeiHeiHei_LingGu.BP_Monster_DaTouWaWa_HeiHeiHei_LingGu_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "哼哼哼", path = "/PBZCombatAsset/ActorData/Mobs/DaTouWaWa/BP_Monster_DaTouWaWa_HengHengHeng_FengChe.BP_Monster_DaTouWaWa_HengHengHeng_FengChe_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "白山女探", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_Crossbow.BP_Monster_EMei_Crossbow_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "白山双刺护法", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_ShuangCi.BP_Monster_EMei_ShuangCi_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "歌女人偶", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_GeNv.BP_Monster_FemaleDoll_GeNv_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "琴女人偶", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_QinNv.BP_Monster_FemaleDoll_QinNv_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "巨刃疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_BigKnife.BP_Monster_FemaleThug_BigKnife_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "鬼差火枪手", path = "/PBZCombatAsset/ActorData/Mobs/037_GuiChai/Blueprints/BP_Monster_GuiChai_Black_Gun.BP_Monster_GuiChai_Black_Gun_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "白衣鬼差", path = "/PBZCombatAsset/ActorData/Mobs/039_GuiChai_White/BP_Monster_GuiChai_White.BP_Monster_GuiChai_White_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "无面剑客队长", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_Normal_Blue.BP_Monster_HuaShan_Normal_Blue_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "失心医者", path = "/PBZCombatAsset/ActorData/Mobs/058_MadDoctor/BP_Monster_MadDoctor.BP_Monster_MadDoctor_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "无面枪兵队长", path = "/PBZCombatAsset/ActorData/Mobs/036_SpearMan/BP_Monster_SpearMan_Spear_Blue.BP_Monster_SpearMan_Spear_Blue_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "无面枪骑兵", path = "/PBZCombatAsset/ActorData/Mobs/036_SpearMan/BP_Monster_SpearMan_Spear_Blue_Rider.BP_Monster_SpearMan_Spear_Blue_Rider_C", map = "PangZhen", lv = 10 },  -- 图鉴 OwnMapID
        { name = "火弓客", path = "/PBZCombatAsset/ActorData/Mobs/007_ArrowMan_Bow/BP_Monster_ArrowMan_FireBow.BP_Monster_ArrowMan_FireBow_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
        { name = "吼吼吼", path = "/PBZCombatAsset/ActorData/Mobs/DaTouWaWa/BP_Monster_DaTouWaWa_HouHouHou.BP_Monster_DaTouWaWa_HouHouHou_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
        { name = "白山剑护法", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_Sword_DouLi.BP_Monster_EMei_Sword_DouLi_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
        { name = "野火鬼差", path = "/PBZCombatAsset/ActorData/Mobs/037_GuiChai/Blueprints/BP_Monster_GuiChai_Red_TwinBlade.BP_Monster_GuiChai_Red_TwinBlade_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
        { name = "血剑客", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_Normal_Red.BP_Monster_HuaShan_Normal_Red_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
        { name = "紫衣双剑客", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_TwinSword.BP_Monster_HuaShan_TwinSword_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
        { name = "紫衣刀卫", path = "/PBZCombatAsset/ActorData/Mobs/036_SpearMan/BP_Monster_SpearMan_Purple.BP_Monster_SpearMan_Purple_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID
      },
      elites = {
        { name = "雷铳鬼差", path = "/PBZCombatAsset/ActorData/Mobs/HuWei/BP_Monster_HuWei.BP_Monster_HuWei_C", map = "HouJie", lv = 13 },  -- 图鉴 OwnMapID；美术目录 EliteMonster/HuWei
      },
      bosses = {
        { id = "BP_Monster_GuiChai_Yellow_MoDao", name = "鬼差高手：斩骑", path = "/PBZCombatAsset/ActorData/Mobs/060_GuiChai_Yellow/BP_Monster_GuiChai_Yellow_MoDao.BP_Monster_GuiChai_Yellow_MoDao_C", map = "PangZhen", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_GuiChai_Yellow_ShuangGou", name = "鬼差高手：勾魂", path = "/PBZCombatAsset/ActorData/Mobs/060_GuiChai_Yellow/BP_Monster_GuiChai_Yellow_ShuangGou.BP_Monster_GuiChai_Yellow_ShuangGou_C", map = "PangZhen", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_HuoDaoDuiZhang", name = "火刀：祝原", path = "/PBZCombatAsset/ActorData/Mobs/008_GreatBladeMan/BP_Monster_HuoDaoDuiZhang.BP_Monster_HuoDaoDuiZhang_C", map = "PangZhen", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_GuWanYue", name = "女妖骨婉约", path = "/PBZCombatAsset/ActorData/Mobs/061_GuWanYue/BP_Monster_GuWanYue.BP_Monster_GuWanYue_C", map = "HouJie", world = "PBZ_Houjie_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_Maddoctor_Elite", name = "神医：谢秋冬", path = "/PBZCombatAsset/ActorData/Mobs/058_MadDoctor/BP_Monster_Maddoctor_Elite.BP_Monster_Maddoctor_Elite_C", map = "HouJie", world = "PBZ_Houjie_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_QiShu_Lei", name = "灭法之法：雷婷", path = "/PBZCombatAsset/ActorData/Mobs/QiShu/BP_Monster_QiShu_Lei.BP_Monster_QiShu_Lei_C", map = "HouJie", world = "PBZ_Houjie_WP" },  -- 单区域格子 HoujieC
        { id = "BP_Monster_WuXuan", name = "堕落将军：武轩", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_WuXuan.BP_Monster_WuXuan_C", map = "HouJie", world = "PBZ_Houjie_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YouLong_SecondBrother", name = "水行帮主：游龙", path = "/PBZCombatAsset/ActorData/Mobs/056_YouLong/BP_Monster_YouLong_SecondBrother.BP_Monster_YouLong_SecondBrother_C", map = "HouJie", world = "PBZ_Houjie_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_DuYanBoss", name = "独眼弓客", path = "/PBZCombatAsset/ActorData/Mobs/059_DuYan/BP_Monster_DuYanBoss.BP_Monster_DuYanBoss_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_FengXueDaoKe", name = "风雪刀客", path = "/PBZCombatAsset/ActorData/Mobs/FengXueDaoKe/BP_Monster_FengXueDaoKe.BP_Monster_FengXueDaoKe_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 场地入口最近的钟（DT_BellData）
        { id = "BP_Monster_HuaShan_RedTroop_BigBro", name = "悲痛欲绝的阿瑾", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_RedTroop_BigBro.BP_Monster_HuaShan_RedTroop_BigBro_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_QiShu_Du", name = "灭法之法：蛊鹤", path = "/PBZCombatAsset/ActorData/Mobs/QiShu/BP_Monster_QiShu_Du.BP_Monster_QiShu_Du_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YanQianSui", name = "琴女烟千岁", path = "/PBZCombatAsset/ActorData/Mobs/073_YanQianSui/BP_Monster_YanQianSui.BP_Monster_YanQianSui_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YouLong_Harpoon", name = "发狂的水行帮主：游龙", path = "/PBZCombatAsset/ActorData/Mobs/056_YouLong/BP_Monster_YouLong_Harpoon.BP_Monster_YouLong_Harpoon_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
      },
      finals = {
        { id = "BP_Monster_GuiChai_Red", name = "鬼差队长：火流星", path = "/PBZCombatAsset/ActorData/Mobs/069_GuiChai_Red/BP_Monster_GuiChai_Red.BP_Monster_GuiChai_Red_C", map = "PangZhen", world = "PBZ_Pangzhen_WP", kind = "gate" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_ChangHong_Spear", name = "“雷枪”：长鸿", path = "/PBZCombatAsset/ActorData/Mobs/049_ChangHong/BP_Monster_ChangHong_Spear.BP_Monster_ChangHong_Spear_C", map = "HouJie", world = "PBZ_Houjie_WP", kind = "gate" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_LionDancer", name = "被面具控制的舞狮尊主：烈焰", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_LionDancer.BP_Monster_LionDancer_C", map = "HouJie", world = "PBZ_Houjie_WP", kind = "gate" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_HuaShan_Blue", name = "七星剑阵：大师兄", path = "/PBZCombatAsset/ActorData/Mobs/035_HuaShan/BP_Monster_HuaShan_Blue.BP_Monster_HuaShan_Blue_C", map = "ZhengDaoDaYing", world = "PBZ_Zhengdaodaying_WP", kind = "gate", companions = { { id = "BP_Monster_EMei_Sword_JianZhen", name = "红衣女剑客（剑阵）", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_Sword_JianZhen.BP_Monster_EMei_Sword_JianZhen_C" } } },  -- 图鉴 OwnMapID；同伴 BP_Monster_EMei_Sword_JianZhen（原版七星剑阵遭遇的 12 个刷怪器之一（BP_AISpawner_C_UAID_E89C25A7516AEC7302_1405639150）；图鉴里是红衣女剑客 EMei_Sword_Top 的别名类）
        { id = "BP_Monster_MBoss", name = "昆仑叛教者：荒行子", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_MBoss.BP_Monster_MBoss_C", map = "DengDingShanDao", world = "PBZ_DengDingShanDao_WP", kind = "gate" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_Scavenger", name = "活人偶清道夫", path = "/PBZCombatAsset/ActorData/Mobs/043_Scavenger/BP_Monster_Scavenger.BP_Monster_Scavenger_C", map = "XiGu", world = "PBZ_Xigu_WP", kind = "gate" },  -- 用户 12-01 定：活人偶清道夫（西谷红房子地下的独立副本，刷怪点 Scavenger_Seq101）当破局者通关 Boss —— 红房子 = 破局难度；图鉴 OwnMapID
      },
      mats = { "Weapon_Material_02", "Weapon_Material_05", "Weapon_Material_08", "Weapon_Material_11", "Weapon_Material_14", "Weapon_Material_17", "Weapon_Material_20", "Weapon_Material_23", "Weapon_Material_26" },
    },
    [3] = {
      maps = { "PBZ_Pangzhen_WP", "PBZ_Zhengdaodaying_WP", "PBZ_DengDingShanDao_WP", "PBZ_Ximeng_WP", "PBZ_Huanshuyiji2_WP", "PBZ_Fujizhilin_WP", "PBZ_Duanhun_WP" },
      map_ids = { "MeiGuHu", "ZhengDaoDaYing", "DengDingShanDao", "XiMeng", "MeiGu_YiJi", "Xuesesenlin", "DuanHunShan", "DuanHunYa" },
      level = { 18, 25 },
      mobs = {
        { name = "水行潜者", path = "/PBZCombatAsset/ActorData/Mobs/038_AquaKiller/BP_Monster_AquaKiller_YuCha.BP_Monster_AquaKiller_YuCha_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "长刀水行潜者", path = "/PBZCombatAsset/ActorData/Mobs/038_AquaKiller/BP_Monster_AquaKiller_ZhaoDao.BP_Monster_AquaKiller_ZhaoDao_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "水行钓者", path = "/PBZCombatAsset/ActorData/Mobs/052_BaiheDisciple/BP_Monster_BaiheDisciple_FishRod.BP_Monster_BaiheDisciple_FishRod_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "水行投者", path = "/PBZCombatAsset/ActorData/Mobs/052_BaiheDisciple/BP_Monster_BaiheDisciple_FishingNet.BP_Monster_BaiheDisciple_FishingNet_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "水行弟子", path = "/PBZCombatAsset/ActorData/Mobs/052_BaiheDisciple/BP_Monster_BaiheDisciple_Knife.BP_Monster_BaiheDisciple_Knife_C", map = "MeiGuHu", lv = 18 },  -- 格子区域行 Meiguhu
        { name = "毒爆客", path = "/PBZCombatAsset/ActorData/Mobs/010_BombMan/BP_Monster_BombMan_Poison.BP_Monster_BombMan_Poison_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "溺水贼", path = "/PBZCombatAsset/ActorData/Mobs/FeiZei/BP_Monster_FeiZei_NiShuiZei.BP_Monster_FeiZei_NiShuiZei_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "冰雪歌女", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_GeNv_Ice.BP_Monster_FemaleDoll_GeNv_Ice_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "冰雪琴女", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_QinNv_Ice.BP_Monster_FemaleDoll_QinNv_Ice_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "活铁人·拳", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoTieRen_BP/BP_Monster_HuoTieRen_Fist.BP_Monster_HuoTieRen_Fist_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "活铁人·棍", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoTieRen_BP/BP_Monster_HuoTieRen_TongGun.BP_Monster_HuoTieRen_TongGun_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "活铁人·刀", path = "/PBZCombatAsset/ActorData/Mobs/HuoTongRen/HuoTieRen_BP/BP_Monster_HuoTieRen_jiuHuanDao.BP_Monster_HuoTieRen_jiuHuanDao_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "大司乐", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_YuGu.BP_Monster_MaleDoll_YuGu_C", map = "MeiGuHu", lv = 18 },  -- 图鉴 OwnMapID
        { name = "戎装疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_RongZhuang.BP_Monster_FemaleThug_RongZhuang_C", map = "ZhengDaoDaYing", lv = 19 },  -- 图鉴 OwnMapID
        { name = "白山女徒", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_EMeiCi.BP_Monster_EMei_EMeiCi_C", map = "ZhengDaoDaYing", lv = 20 },  -- 格子区域行 ZhengdaodayingB
        { name = "白山双刺护法", path = "/PBZCombatAsset/ActorData/Mobs/034_EMei/BP_Monster_EMei_ShuangCi.BP_Monster_EMei_ShuangCi_C", map = "ZhengDaoDaYing", lv = 20 },  -- 格子区域行 ZhengdaodayingB
        { name = "猎人", path = "/PBZCombatAsset/ActorData/Mobs/001_ArrowMan/BP_Monster_ArrowMan_Sword.BP_Monster_ArrowMan_Sword_C", map = "DengDingShanDao", lv = 22 },  -- 图鉴 OwnMapID
        { name = "金面", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_GoldMaskMan.BP_Monster_GoldMaskMan_C", map = "DengDingShanDao", lv = 22 },  -- 图鉴 OwnMapID
        { name = "铁面", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_IronMaskMan.BP_Monster_IronMaskMan_C", map = "DengDingShanDao", lv = 22 },  -- 图鉴 OwnMapID
        { name = "幽怨女娃：呜呜呜", path = "/PBZCombatAsset/ActorData/Mobs/DaTouWaWa/BP_Monster_DaTouWaWa_WuWuWu_Special.BP_Monster_DaTouWaWa_WuWuWu_Special_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "黄金刺杀偶", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_Golden.BP_Monster_FemaleDoll_Golden_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "漂浮之头", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_Head.BP_Monster_FemaleDoll_Head_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "铁齿伞偶", path = "/PBZCombatAsset/ActorData/Mobs/FemaleDoll/BP_Monster_FemaleDoll_TieChiSan.BP_Monster_FemaleDoll_TieChiSan_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "合金炮偶", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_Cannon.BP_Monster_MaleDoll_Cannon_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "鬼枪盾偶", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_GuiQiangDun.BP_Monster_MaleDoll_GuiQiangDun_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "画戟战偶", path = "/PBZCombatAsset/ActorData/Mobs/MaleDoll/BP_Monster_MaleDoll_Ice.BP_Monster_MaleDoll_Ice_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID
        { name = "冰爆客", path = "/PBZCombatAsset/ActorData/Mobs/010_BombMan/BP_Monster_BombMan_Ice.BP_Monster_BombMan_Ice_C", map = "MeiGu_YiJi", lv = 23 },  -- 格子区域行 Huanshushiyiji
        { name = "雪隐潜者", path = "/PBZCombatAsset/ActorData/Mobs/038_AquaKiller/BP_Monster_SnowKiller_Sickle.BP_Monster_SnowKiller_Sickle_C", map = "MeiGu_YiJi", lv = 23 },  -- 格子区域行 Huanshushiyiji
        { name = "哇哇哇", path = "/PBZCombatAsset/ActorData/Mobs/DaTouWaWa/BP_Monster_DaTouWaWa_WaWaWa_Ice.BP_Monster_DaTouWaWa_WaWaWa_Ice_C", map = "Xuesesenlin", lv = 24 },  -- 格子区域行 Xuesesenlin
        { name = "巨刃疯妇", path = "/PBZCombatAsset/ActorData/Mobs/025_FemaleThug/BP_Monster_FemaleThug_BigKnife.BP_Monster_FemaleThug_BigKnife_C", map = "Xuesesenlin", lv = 24 },  -- 格子区域行 Xuesesenlin
        { name = "腐坏纵火狂", path = "/PBZCombatAsset/ActorData/Mobs/003_MaleThug/BP_Monster_MaleThug_Throw_Molotov_Corrupted.BP_Monster_MaleThug_Throw_Molotov_Corrupted_C", map = "Xuesesenlin", lv = 24 },  -- 格子区域行 Xuesesenlin
      },
      elites = {
        { name = "重弩客", path = "/PBZCombatAsset/ActorData/Mobs/009_HeavyCrossBowManNew/BP_Monster_CrossBow.BP_Monster_CrossBow_C", map = "ZhengDaoDaYing", lv = 19 },  -- 图鉴 OwnMapID；美术目录 EliteMonster/CrossbowMan（蓝图目录名对照）
        { name = "影魅杀手", path = "/PBZCombatAsset/ActorData/Mobs/YingMei/BP_Monster_YingMei_Cyan.BP_Monster_YingMei_Cyan_C", map = "XiMeng", lv = 22 },  -- 图鉴 OwnMapID；美术目录 EliteMonster/YingMei
        { name = "冰封人屠", path = "/PBZCombatAsset/ActorData/Mobs/066_RenTuZi/BP_Monster_RenTuZi_Ice.BP_Monster_RenTuZi_Ice_C", map = "MeiGu_YiJi", lv = 23 },  -- 格子区域行 Huanshushiyiji；美术目录 EliteMonster/RenTuZi
      },
      bosses = {
        { id = "BP_Monster_GuiChai_Cyan_ShuangYue", name = "鬼差高手：断肠", path = "/PBZCombatAsset/ActorData/Mobs/070_GuiChai_Cyan/BP_Monster_GuiChai_Cyan_ShuangYue.BP_Monster_GuiChai_Cyan_ShuangYue_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_WanJun_JinGua", name = "巨锤客：万钧", path = "/PBZCombatAsset/ActorData/Mobs/057_WanJun/BP_Monster_WanJun_JinGua.BP_Monster_WanJun_JinGua_C", map = "ZhengDaoDaYing", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_WuLengShuang", name = "软剑：乌冷霜", path = "/PBZCombatAsset/ActorData/Mobs/074_WuLengShuang/BP_Monster_WuLengShuang.BP_Monster_WuLengShuang_C", map = "ZhengDaoDaYing", world = "PBZ_Zhengdaodaying_WP" },  -- 单区域格子 ZhengdaodayingB
        { id = "BP_Monster_XiaoXue", name = "吞噬尸体的小雪", path = "/PBZCombatAsset/ActorData/Mobs/027_XiaoXue/BP_Monster_XiaoXue.BP_Monster_XiaoXue_C", map = "ZhengDaoDaYing", world = "PBZ_Zhengdaodaying_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YuBi", name = "廿一号·剑偶：“玉璧”", path = "/PBZCombatAsset/ActorData/Mobs/YuBi/BP_Monster_YuBi.BP_Monster_YuBi_C", map = "ZhengDaoDaYing", world = "PBZ_Zhengdaodaying_WP" },  -- 单区域格子 ZhengdaodayingB
        { id = "BP_Monster_GreatBladeMan", name = "横刀：毕峰", path = "/PBZCombatAsset/ActorData/Mobs/008_GreatBladeMan/BP_Monster_GreatBladeMan.BP_Monster_GreatBladeMan_C", map = "DengDingShanDao", world = "PBZ_DengDingShanDao_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_JadeMaskMan", name = "玉面郎君", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_JadeMaskMan.BP_Monster_JadeMaskMan_C", map = "DengDingShanDao", world = "PBZ_DengDingShanDao_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_MobMan_Elite", name = "癫狂暴徒：铁杀", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_MobMan_Elite.BP_Monster_MobMan_Elite_C", map = "DengDingShanDao", world = "PBZ_DengDingShanDao_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YanYan_Club", name = "疯婆子奎艳艳", path = "/PBZCombatAsset/ActorData/Mobs/028_YanYan/BP_Monster_YanYan_Club.BP_Monster_YanYan_Club_C", map = "DengDingShanDao", world = "PBZ_DengDingShanDao_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_FemaleVessel_YuDing", name = "十二号·偃月刀偶：“玉鼎”", path = "/PBZCombatAsset/ActorData/Mobs/YuDing_00/BP_Monster_FemaleVessel_YuDing.BP_Monster_FemaleVessel_YuDing_C", map = "XiMeng", world = "PBZ_Ximeng_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YingMei_RedShadowBoneBlade", name = "赤影骨刃：囚锋", path = "/PBZCombatAsset/ActorData/Mobs/YingMei/BP_Monster_YingMei_RedShadowBoneBlade.BP_Monster_YingMei_RedShadowBoneBlade_C", map = "XiMeng", world = "PBZ_Ximeng_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_QiShu_Bing", name = "灭法之法：寒岁", path = "/PBZCombatAsset/ActorData/Mobs/QiShu/BP_Monster_QiShu_Bing.BP_Monster_QiShu_Bing_C", map = "MeiGu_YiJi", world = "PBZ_Pangzhen_WP" },  -- 单区域格子 Huanshushiyiji
        { id = "BP_Monster_LengTu", name = "梦差：冷荼", path = "/PBZCombatAsset/ActorData/Mobs/077_LengTu/BP_Monster_LengTu.BP_Monster_LengTu_C", map = "DuanHunYa", world = "PBZ_Duanhun_WP" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_PowerMan", name = "力者和锯者", path = "/Game/RenewalContent/Actors/Mobs/Normal/BP_Monster_PowerMan.BP_Monster_PowerMan_C", map = "DuanHunYa", world = "PBZ_Duanhun_WP" },  -- 图鉴 OwnMapID
      },
      finals = {
        { id = "BP_Monster_MoTian_LongZhu_04", name = "金面具黑衣人 · 第四试炼", path = "/PBZCombatAsset/ActorData/Mobs/067_MoTian/BP_Monster_MoTian_LongZhu_04.BP_Monster_MoTian_LongZhu_04_C", map = "MeiGuHu", world = "PBZ_Pangzhen_WP", kind = "dragon" },  -- 场地入口最近的钟（DT_BellData）
        { id = "BP_Monster_MoTian_LongZhu_02", name = "金面具黑衣人 · 第三试炼", path = "/PBZCombatAsset/ActorData/Mobs/067_MoTian/BP_Monster_MoTian_LongZhu_02.BP_Monster_MoTian_LongZhu_02_C", map = "XiMeng", world = "PBZ_Ximeng_WP", kind = "dragon" },  -- 场地入口最近的钟（DT_BellData）
        { id = "BP_Monster_MoTian", name = "暗魔天堡之主：魔渊", path = "/PBZCombatAsset/ActorData/Mobs/067_MoTian/BP_Monster_MoTian.BP_Monster_MoTian_C", map = "MeiGu_YiJi", world = "PBZ_Huanshuyiji2_WP", kind = "dragon" },  -- 场地入口最近的钟（DT_BellData）
        { id = "BP_Monster_LeiDang", name = "“虎炮”：雷当", path = "/PBZCombatAsset/ActorData/Mobs/047_LeiDang/BP_Monster_LeiDang.BP_Monster_LeiDang_C", map = "XiMeng", world = "PBZ_Ximeng_WP", kind = "gate" },  -- 图鉴 OwnMapID
        { id = "BP_Monster_YuCong_P1", name = "卅四号·混沌魔偶：“玉琮”", path = "/PBZCombatAsset/ActorData/Mobs/YuCong/BP_Monster_YuCong_P1.BP_Monster_YuCong_P1_C", map = "Xuesesenlin", world = "PBZ_Fujizhilin_WP", kind = "gate" },  -- 用户 12-01 定玉琮算后期（血色森林回访）：再战数据遭遇顺序在风雪刀客之后、力者之前，所在格子有 Xuesesenlin（24 级）区域行；图鉴 / 场地是伏击之林
        { id = "BP_Monster_MengHua", name = "救苦救难梦华圣母娘娘", path = "/PBZCombatAsset/ActorData/Mobs/078_MengHua/BP_Monster_MengHua.BP_Monster_MengHua_C", map = "DuanHunYa", world = "PBZ_Duanhun_WP", kind = "gate" },  -- 用户 12-01 定：梦华与力者互换 —— 救苦救难梦华圣母娘娘当逆天者通关 Boss；图鉴 OwnMapID
      },
      mats = { "Weapon_Material_03", "Weapon_Material_06", "Weapon_Material_09", "Weapon_Material_12", "Weapon_Material_15", "Weapon_Material_18", "Weapon_Material_21", "Weapon_Material_24", "Weapon_Material_27" },
    },
  },
  TIER_POOL = {
    [1] = {
      weapon = { "Tang", "Double", "Long" },  -- 黑伤、黑伤双刃、长形黑伤
      shachi = { "UnnamedBow", "MiaoShouFeiDao" },  -- 羽弓、妙手飞刀
      med = { "RongQi", "NingFengDan", "Hulu", "Medicine_AdditionalRecover", "KuYe", "FeiJiu", "GuiShen", "JinJiHeJi" },  -- 容器维护液体、凝锋丹、药葫芦、济生神药、苦叶露、沸酒酿、归神汤、禁忌合剂
      acc = { "AC_HeavyAttackCost", "AC_BreakAttack", "AC_PerfectFrame", "AC_HealthResistance", "AC_Deflect", "AC_Drink", "AC_Attack", "AC_ResistNonBreak", "AC_ActHit", "AC_Stance", "AC_Rider", "AC_BreakShield", "AC_ResistIce", "AC_Chaos", "AC_Stealth", "AC_HeavyAttackShachi", "AC_Tang", "AC_BreakDrink", "AC_ResistPoison", "AC_Shachi", "AC_Double", "AC_Long", "AC_Health", "AC_SpiritShadow", "AC_PoisonRegen", "AC_SummonDuration", "AC_BreakRegen", "AC_BreakRecover", "AC_Control", "AC_ResistRanged" },  -- 正气凌然、追杀令、浑源经脉仪、古甲残片、神机指环、香薰药盒、筋力绑带、坚岩护腕、影动猎杀仪、机簧护心镜、斩骑符、破盾符、防冰符、混沌狂戒、屏息绑带、独孤绝印、妙手在握、静心小葫芦、食物防腐罐、弦音护符、妙手连环、妙手千钧、珍玩妖织、暗源小笼、活木符、人偶木心、慈母护符、沉香念珠、细线球、避箭护符
    },
    [2] = {
      weapon = { "DualHook" },  -- 别离残钩
      shachi = { "LionHead", "HuangJinHuoChong" },  -- 烈焰狮头、黄金火铳
      med = { "Medicine_Duration", "Medicine_Recover", "Medicine_ResistanceElement" },  -- 慈花甘露、不尽水、青蛇药剂
      acc = { "AC_ShachiRegen", "AC_UltimateBreak", "AC_Combo", "AC_AnimMovement", "AC_ShachiWeapon", "AC_ResistFire", "AC_DrinkCost", "AC_RangedWeapon", "AC_ResistThunder", "AC_ResistBleed", "AC_Ignite", "AC_Bleed" },  -- 杀气头巾、绝技护符、碧血云天、舞扇、暗源方块、辟火符、深宅药罐、无相神镜、避雷符、凝血符、瑞狮火球、雪与血
    },
    [3] = {
      weapon = { "ZiMingJian" },  -- 紫冥剑
      shachi = { "NiTouche", "MoJian", "XuKongHuaShan" },  -- 泥头车、墨血无痕、虚空华扇
      med = { "Medicine_ShachiAttack", "Medicine_UltimateCharge", "Medicine_Ghost", "Medicine_Element", "Medicine_Attack", "Medicine_Interrupt" },  -- 杀气溶血催化剂、长生饮、幻体灵药、法事药酒、悲鸣药、幽冥鬼药
      acc = { "AC_Loot", "AC_TimerEndure", "AC_Execution", "AC_Ranged", "AC_Poison", "AC_ShachiCool", "AC_ElementRegen", "AC_Frost", "AC_ExecutionSwitchCool", "AC_Elemental", "AC_MagicWeapon", "AC_Electrified", "AC_LowHealth", "AC_ShachiAttack", "AC_BigHit", "AC_MartialWeapon", "AC_SwitchEndure", "AC_Counter", "AC_UltimateCharge", "AC_LowShachi", "AC_PowerWeapon", "AC_HeavyAttackDamage", "AC_EvadePhantom", "AC_RandomDrink" },  -- 聚宝盆、百战魔躯、万杀巧锁、神射之眼、猛毒袋、胭脂盒、灭法拂尘丝、灭法冰棱、刽子手头巾、羽扇残羽、百相傩面、月雷华灯、绝地求生令、白山密令、绝望护符、粗糙煌心、神奇刀鞘、反击护腕、无名大师的扳指、同心双鱼佩、力士神像、残破容器、影魅面具、开光玉佩
    },
  },
  BOSS_DROP = {
    ["BP_Monster_AHua_GuiTouDao"] = { kind = "weapon", id = "GuiTouBlade", how = "kill" },  -- 新娘阿花 → 红妆鬼斩；流程 BPF_XinNiang_Death
    ["BP_Monster_BiYuan"] = { kind = "weapon", id = "RenOuQingTongJian", how = "story" },  -- 天玄派：毕远掌门残躯 → 天玄青铜剑；用户单子第三章（道教掌门）
    ["BP_Monster_CanQu_BiHai"] = { kind = "shachi", id = "KuYeSiZhuChuan", how = "story" },  -- 苦叶寺：碧海大师残躯 → 苦叶寺珠串；用户单子第三章（佛教掌门）；资产 BPF_ZhangMenBenTi 印证
    ["BP_Monster_ChangHong_Spear"] = { kind = "shachi", id = "ThunderSpear", how = "kill" },  -- “雷枪”：长鸿 → 雷霆枪；流程 BPF_ChangHongDeath
    ["BP_Monster_ChiLian"] = { kind = "weapon", id = "SnakeDual", how = "story" },  -- 双蛇夫人：白赤练 → 白蟒赤练；用户单子第三章（弄蛇 Boss）
    ["BP_Monster_Danghui"] = { kind = "shachi", id = "CaoOuSiXian", how = "kill" },  -- 操偶师：荡秽 → 操偶铃铛；流程 BPF_DangHuiDeath
    ["BP_Monster_DuYanBoss"] = { kind = "shachi", id = "DuYanGong", how = "kill" },  -- 独眼弓客 → 独眼弓；流程 BPF_DuYanGongKe_Death
    ["BP_Monster_FemaleVessel_YuDing"] = { kind = "weapon", id = "RenOuYanYueDao", how = "kill" },  -- 十二号·偃月刀偶：“玉鼎” → 偃月刀；流程 BPF_XiPiaoGuaiWu_Death
    ["BP_Monster_FemaleVessel_YuZan"] = { kind = "shachi", id = "CuiXinPiPa", how = "kill" },  -- 三号·乐师偶：“玉瓒” → 催心琵琶；流程 BPF_YuZanDeath
    ["BP_Monster_FengXueDaoKe"] = { kind = "weapon", id = "BaiYing", how = "kill" },  -- 风雪刀客 → 白影；流程 BPF_FengXueDaoKe_Death
    ["BP_Monster_GreatBladeMan"] = { kind = "weapon", id = "HorizontalBlade", how = "story" },  -- 横刀：毕峰 → 荡寇凶刃；用户单子第三章（横刀客）；资产 BPF_Fogdoor_HengDaoKe 印证
    ["BP_Monster_GuiChai_Cyan_ShuangYue"] = { kind = "weapon", id = "TianShaShuangYue", how = "kill" },  -- 鬼差高手：断肠 → 天煞双钺；用户单子第三章补充：原版怪组清完掉落（60CF848A6689B9D402_1667506968）；组里只有断肠
    ["BP_Monster_GuiChai_Red"] = { kind = "shachi", id = "HuoLiuXing", how = "kill" },  -- 鬼差队长：火流星 → 火流星；流程 BPF_HongYiGuiChai_Death
    ["BP_Monster_GuiChai_Yellow_MoDao"] = { kind = "weapon", id = "PoJun", how = "kill" },  -- 鬼差高手：斩骑 → 破军；用户单子第三章补充：原版怪组清完掉落（BCFCE7078B5A81B202_2035342337）；组里 = 斩骑 + 2 个无面枪骑兵（SpearMan_Spear_Blue_Rider）；没有水鬼渔叉手
    ["BP_Monster_HookMan"] = { kind = "shachi", id = "ShachiHook", how = "kill" },  -- 追命：第一阶段 → 追命锁镰；流程 BPF_ZhuiMingDeath
    ["BP_Monster_HuaQianXIao"] = { kind = "weapon", id = "ChiZheCanJian", how = "kill" },  -- 剑痴：花千笑 → 痴者残剑；流程 BPF_JianChiDeath
    ["BP_Monster_HuaShan_Blue"] = { kind = "shachi", id = "JianKeZhaoJiLing", how = "kill" },  -- 七星剑阵：大师兄 → 剑客召集令；流程 BPF_JianZhenDeath
    ["BP_Monster_JadeMaskMan"] = { kind = "weapon", id = "JadeDualChakram", how = "kill" },  -- 玉面郎君 → 玉双环；流程 BPF_YuMianDeath
    ["BP_Monster_JingYe"] = { kind = "weapon", id = "ZhanMaBlade", how = "kill" },  -- 亡命徒：荆野 → 亡命斩马刀；用户单子第三章补充：原版怪组清完掉落（E89C25A75434F16202_1670209279）；组里只有荆野
    ["BP_Monster_LeiDang"] = { kind = "shachi", id = "TigerCannon", how = "kill" },  -- “虎炮”：雷当 → 虎炮；流程 BPF_LeiDangOrYuer_Dead
    ["BP_Monster_LuanShi"] = { kind = "shachi", id = "TieGongZhuQuanTao", how = "kill" },  -- 拳痴：铁狂 → 铁拳套；流程 BPF_QuanChiDeath
    ["BP_Monster_MBoss"] = { kind = "shachi", id = "XueDiZi", how = "kill" },  -- 昆仑叛教者：荒行子 → 血滴子；流程 BPF_HuangXingZiDeath_2
    ["BP_Monster_MengHua"] = { kind = "weapon", id = "FangHuaXieShan", how = "kill" },  -- 救苦救难梦华圣母娘娘 → 圣母邪扇；流程 BPF_MengHua_Death
    ["BP_Monster_MobMan_Elite_Sword"] = { kind = "weapon", id = "IronBlade", how = "kill" },  -- 痴狂暴徒：残钢 → 残钢刃；流程 BPF_CanGangDeath
    ["BP_Monster_MuXiaoKui"] = { kind = "weapon", id = "LuanYing", how = "kill" },  -- “组织”少主：沐小葵 → 乱莺剑；流程 BPF_MuXiaoKuiDeath
    ["BP_Monster_PengMeng_Axe"] = { kind = "shachi", id = "BrutalAxe", how = "kill" },  -- 斧老大：彭猛 → 巨凶斧；流程 BPF_FuLaoDaDeath
    ["BP_Monster_PowerMan"] = { kind = "weapon", id = "Jigsaw", how = "story" },  -- 力者和锯者 → 断肢锯；用户单子第三章（力者）；资产 BPF_Seq113_LiZheRuZhan 印证
    ["BP_Monster_WanJun_JinGua"] = { kind = "shachi", id = "JinGua", how = "kill" },  -- 巨锤客：万钧 → 长柄金瓜；流程 BPF_WanJunKeDeath
    ["BP_Monster_WuLengShuang"] = { kind = "weapon", id = "SlitheringSword", how = "kill" },  -- 软剑：乌冷霜 → 灵蛇软剑；流程 BPF_WuLengShuangDeath
    ["BP_Monster_WuXuan"] = { kind = "shachi", id = "TanLang", how = "kill" },  -- 堕落将军：武轩 → 贪狼；流程 BPF_DuoLuoJiangJun_Death
    ["BP_Monster_YouLong_Harpoon"] = { kind = "shachi", id = "YouLongCha", how = "kill" },  -- 发狂的水行帮主：游龙 → 游龙叉；流程 BPF_YouLong_Death
    ["BP_Monster_YouLong_SecondBrother"] = { kind = "shachi", id = "YouLongTou", how = "kill" },  -- 水行帮主：游龙 → 游龙头；流程 BPF_YouLong_No2_Death
    ["BP_Monster_YuBi"] = { kind = "weapon", id = "BaiShanShuangJian", how = "kill" },  -- 廿一号·剑偶：“玉璧” → 白山风雷剑；流程 BPF_JianOuQiangOu_Death
    ["BP_Monster_YuCong_P1"] = { kind = "weapon", id = "CiGuHunDun", how = "kill" },  -- 卅四号·混沌魔偶：“玉琮” → 刺骨混沌；流程 BPF_SanTouMoOuDeath
    ["BP_Monster_Yuu"] = { kind = "weapon", id = "YuuBlade", how = "kill" },  -- 少主护卫：玉妖 → 妖锯；遭遇 BP_Monster_MuXiaoKui 的流程 BPF_MuXiaoKuiDeath；兵器 ID 带同伴类名（推测）
    ["BP_Monster_Zhuobi"] = { kind = "shachi", id = "ZhuoBiDun", how = "kill" },  -- 守门人拙壁 → 拙壁盾；流程 BPF_ZhuoBiDead
  },
  -- ELITE_DROP：精英必掉（类名 → 东西），这只怪在本档精英名单里；东西同时留在随机库
  ELITE_DROP = {
  },
  PHASES = {
    ["BP_Monster_ChangHong_Spear"] = { phases = { "BP_Monster_ChangHong_Spear", "BP_Monster_ChangHong_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_ChiLian"] = { phases = { "BP_Monster_ChiLian", "BP_Monster_ChiLian_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_GuiChai_Red"] = { phases = { "BP_Monster_GuiChai_Red", "BP_Monster_GuiChai_Red_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_HookMan"] = { phases = { "BP_Monster_HookMan", "BP_Monster_HookMan_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_HuaShan_Blue"] = { phases = { "BP_Monster_HuaShan_Blue", "BP_Monster_HuaShan_JianOu" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_LeiDang"] = { phases = { "BP_Monster_LeiDang", "BP_Monster_LeiDang_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_LionDancer"] = { phases = { "BP_Monster_LionDancer", "BP_Monster_LionDancer_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_MBoss"] = { phases = { "BP_Monster_MBoss", "BP_Monster_MBossVariants" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_MuXiaoKui"] = { phases = { "BP_Monster_MuXiaoKui", "BP_Monster_MuXiaoKui_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类；同遭遇同伴：BP_Monster_Yuu、BP_Monster_TieGui" },
    ["BP_Monster_PowerMan"] = { phases = { "BP_Monster_PowerMan", "BP_Monster_PowerMan_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_YuCong_P1"] = { phases = { "BP_Monster_YuCong_P1", "BP_Monster_YuCong_WuLi", "BP_Monster_YuCong_Bing", "BP_Monster_YuCong_HunDun" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类" },
    ["BP_Monster_ZuoShang_Ending"] = { phases = { "BP_Monster_ZuoShang_Ending", "BP_Monster_ZuoShang_P2" }, same_actor = false, note = "各阶段是不同的类；原版第二阶段由关卡里的刷怪器 / 怪组脚本在上一阶段死后刷，第一阶段蓝图不引用后面的类；我们不单独刷这个 Boss（BOSS_SKIP / 地图外）" },
  },
}
