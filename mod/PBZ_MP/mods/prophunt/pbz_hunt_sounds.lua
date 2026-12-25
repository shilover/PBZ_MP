-- pbz_hunt_sounds.lua —— 躲猫猫的声音试听页（docs/PROPHUNT.md §11）。只在 mp.txt 同目录有 prophunt_test_on.txt、里面写了 sound 时才有
-- 点一个 = 放一遍并选用；选的写进 prophunt_snd.txt，下次启动照用。选定后把路径抄进 pbz_hunt_props.lua 的 P.SND
return function(d)
local G, P, T, out, H = d.G, d.P, d.T, d.out, d.H
local E = "/Game/Wwise/Events/"
local UI, HU, MO = E .. "UI/UI_Int/", E .. "SFX/Combat/Special/Hero_Special/Hun/Common/ShiQiWuQi/", E .. "SFX/Combat/Special/Monster_Special/"
local X = { slot = 1, page = 1, PER = 9,
    SLOTS = { { "bell", "躲藏者的响声", "HIDER NOISE" }, { "halt", "路人停步的铃", "TOWNSFOLK STOP" }, { "scan", "搜魂", "SCAN" } },
    NS = { 1, 2, 3, 6, 10, 16 }, VOLS = { 100, 200, 400, 800, 1600, 25, 50 },
    LIST = {
        { "摇铃（现在的响声）", MO .. "XunQuanKe/SFX_Combat_Special_XunQuanKe_YaoLing_Pan" },
        { "摇铃 二", MO .. "XunQuanKe/SFX_Combat_Special_XunQuanKe_YaoLing_NoPan" },
        { "摇铃 蓄力", MO .. "XunQuanKe/SFX_Combat_Special_XunQuanKe_YaoLing_XuLi" },
        { "摇铃 砸地", MO .. "XunQuanKe/SFX_Combat_Special_XunQuanKe_YaoLing_ZaDi" },
        { "祠堂铃（现在的停步铃）", E .. "Amb/Points/XiMeng/SFX_AMB_Point_XiMeng_CiTang_Bell_OneShot" },
        { "舞狮铃 短", E .. "SFX/Move/Monster/LionDancer/SFX_Move_LionDancer_BellsShort" },
        { "舞狮铃 中", E .. "SFX/Move/Monster/LionDancer/SFX_Move_LionDancer_BellsMid" },
        { "舞狮铃 长", E .. "SFX/Move/Monster/LionDancer/SFX_Move_LionDancer_BellsLong" },
        { "舞狮眼铃 小", E .. "SFX/Move/Monster/LionDancer/SFX_Move_LionDancer_EyeBells_Small" },
        { "舞狮眼铃 大", E .. "SFX/Move/Monster/LionDancer/SFX_Move_LionDancer_EyeBells_Big" },
        { "召集令 铃", HU .. "JianKeZhaoJiLing/SFX_Combat_Hun_ShaQi_JianKeZhaoJiLing_Cast" },
        { "敲钟", E .. "UI/UI_Plot/SFX_UI_Plot_RingBell" },
        { "敲钟 再次", E .. "UI/UI_Plot/SFX_UI_Plot_RingBell_Second" },
        { "敲钟 显现", E .. "UI/UI_Plot/SFX_UI_Plot_RingBell_Appear" },
        { "敲钟 杀气塔", E .. "UI/UI_Plot/SFX_UI_Plot_RingBell_ShaQiTa" },
        { "地图选钟", UI .. "UI_Map/SFX_UI_Int_Map_Select_Bell" },
        { "地图选钟 确认（现在的搜魂）", UI .. "UI_Map/SFX_UI_Int_Map_Select_Bell_Confirm" },
        { "鬼嚎", E .. "SFX/Combat/VO/Monster_Vo/Ghost/SFX_Combat_VO_Ghost_Howl_L_02" },
        { "鬼影 低鸣", E .. "SFX/Combat/Whoosh/Monster_Whoosh/Ghost/SFX_Combat_WHOOSH_Dark_L_02" },
        { "鬼影 聚气", E .. "SFX/Combat/Whoosh/Monster_Whoosh/Ghost/SFX_Combat_WHOOSH_Accumulate_M_02" },
        { "低语", E .. "Amb/Line/Human/SFX_AMB_Point_Horror_Whisper_OneShot" },
        { "紫光摄魂", MO .. "YuDing/YuDing/SFX_Combat_Special_YuDing_VFX_ZiGuang_Soul" },
        { "影魅摄魂", MO .. "YingMei/YingMei/SFX_Combat_Special_YingMei_Blade_Phantom_Soul" },
        { "蛇语", MO .. "BaiChiLian/SFX_Combat_BaiChiLian_BigSnake_Whisper" },
        { "蓄力 一段", E .. "SFX/Combat/VFX/Hero_VFX/Bell/SFX_Combat_VFX_Hero_EnergyStorage_Once" },
        { "蓄力 三段", E .. "SFX/Combat/VFX/Hero_VFX/Bell/SFX_Combat_VFX_Hero_EnergyStorage_Third" },
        { "红光警示", E .. "SFX/Combat/VFX/Monster_VFX/Bell/SFX_Combat_VFX_Monster_YuDi_Red" },
        { "蓝光警示", E .. "SFX/Combat/VFX/Monster_VFX/Bell/SFX_Combat_VFX_Monster_YuDi_Blue" },
        { "紫光警示", E .. "SFX/Combat/VFX/Monster_VFX/Bell/SFX_Combat_VFX_Monster_ZiGuang" },
        { "琵琶 重击", MO .. "XianZhe/SFX_Combat_Special_XianZhe_PiPa_Heavy_Attack" },
        { "琵琶 蓄力", MO .. "XianZhe/SFX_Combat_Special_XianZhe_PiPa_Attack_Charge" },
        { "铸魂 进入", UI .. "UI_LevelUp/SFX_UI_Int_LevelUp_ZhuHun_Enter" },
        { "铸魂 完成", UI .. "UI_LevelUp/SFX_UI_Int_LevelUp_ZhuHun_Success" },
        { "天赋 点亮", UI .. "UI_LevelUp/SFX_UI_Int_LevelUp_Talent_Success" },
        { "传送 进入", UI .. "UI_Map/SFX_UI_Int_Map_Enter_Teleport" },
        { "杀气 击破", UI .. "Battle/SFX_UI_Int_Battle_Boss_ShaQi_Break" },
        { "杀气 充满", UI .. "Battle/SFX_UI_Int_Battle_ShaQi_FillUp" },
        { "拾取 法器", UI .. "SFX_UI_Int_PickUp_ItemShow_Magic" },
    } }
function X.on() return (H.test() or ""):find("sound", 1, true) ~= nil end
local function save()
    local f = X.FILE and io.open(X.FILE, "w")
    if not f then out("!! 躲猫猫：试听的选择没存下来"); return end
    for _, s in ipairs(X.SLOTS) do local v = P.SND[s[1]]; f:write(string.format("%s=%s|%d|%d\n", s[1], v[1], v[2], v[3])) end
    f:close()
end
function X.load()
    X.FILE = H.TEST_FILE and H.TEST_FILE:gsub("prophunt_test_on%.txt$", "prophunt_snd.txt") or nil
    local f = X.on() and X.FILE and io.open(X.FILE, "r")
    if not f then return end
    for line in f:lines() do
        local slot, path, n, vol = line:match("^(%a+)=(/Game/Wwise/Events/[%w_/]+)|(%d+)|(%d+)%s*$")
        if slot and P.SND[slot] then P.SND[slot] = { path, math.max(1, math.min(16, tonumber(n))), math.min(1600, tonumber(vol)) } end
    end
    f:close()
end
function X.play(slot)      -- 按贴身以外的原样放（不按距离加）
    local a = G.getP1()
    if not G.valid(a) then return end
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    if not ok then return end
    local v = P.SND[slot]
    out("躲猫猫试听：%s = %s（音量 %d%%，叠 %d）", slot, v[1], v[3], v[2])
    P.sound(slot, l.X, l.Y, l.Z)
end
local function nxt(list, v) for i, x in ipairs(list) do if x == v then return list[i % #list + 1] end end; return list[1] end
function X.items(items)
    local s = X.SLOTS[X.slot]
    local v = P.SND[s[1]]
    local function row(label, act) items[#items + 1] = { label = label, act = act } end
    row(string.format(T("用于：< %s >", "FOR: < %s >"), T(s[2], s[3])), function() X.slot = X.slot % #X.SLOTS + 1 end)
    local bad = G.soundVolBad and G.soundVolBad()
    row(bad and T("单声音量：此接口不可用", "SINGLE VOLUME: NOT AVAILABLE") or string.format(T("单声音量：< %d%% >", "SINGLE VOLUME: < %d%% >"), v[3]),
        not bad and function() v[3] = nxt(X.VOLS, v[3]); save(); X.play(s[1]) end or nil)
    row(string.format(T("叠放：< %d 声 >", "LAYERS: < %d >"), v[2]), function() v[2] = nxt(X.NS, v[2]); save(); X.play(s[1]) end)
    local pages = math.ceil(#X.LIST / X.PER)
    for i = (X.page - 1) * X.PER + 1, math.min(#X.LIST, X.page * X.PER) do
        local o = X.LIST[i]
        row((v[1] == o[2] and "● " or "") .. o[1], function()
            v[1], v.bad = o[2], nil
            save()
            X.play(s[1])
        end)
    end
    row(string.format(T("下一页（%d / %d）", "NEXT PAGE (%d / %d)"), X.page, pages), function() X.page = X.page % pages + 1 end)
end
X.load()
return X
end
