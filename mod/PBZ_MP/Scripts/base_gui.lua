-- base_gui.lua —— 0.36 图形界面（水墨风）：联机面板的新外观。画图 / 点击的底层在 fornet/lua/fornet_ui_kit.lua，这里是影之刃零的皮肤和各页排版。
-- 只管"怎么画"：要做的事一律还是原来的面板行（NETUI.view.items，act 照旧）或原来就有的函数；联机、规则、对局逻辑都不在这里。
--   · 专门排版的页：对战（选玩法）/ 找房间 / 本房间 / 通用规则 / 禁用图标页 / 练功 / 江湖 / 设置
--   · 其余所有页（扩展、玩法 mod 自己加的页也算）：按面板行自动画成"名称 + 当前值"的列表，不用为新界面改任何东西
-- 图全部引用游戏自带资源，一张没载入好就先不画；建不起来 / 出错 = 退回原来的鼠标面板（fornet_ui.lua guiBuild），再不行是文字面板。
-- 全局 GUISKIN。
return function(P__)
local out, T, LANG, UI, NETUI, GUI, G = P__.out, P__.T, P__.LANG, P__.UI, P__.NETUI, P__.GUI, P__.G
local now, valid, VERSION, NET, WBAN, ACC, AIL, PREF = P__.now, P__.valid, P__.VERSION, P__.NET, P__.WBAN, P__.ACC, P__.AIL, P__.PREF
local netuiCmd, netuiFlash = P__.netuiCmd, P__.netuiFlash
local MATCH = P__.MATCH
local K = P__.kit
local ICONS = P__.icons or {}

local SK = { scroll = {}, sub = {}, gcard = {}, filter = "all", openOnly = false, modal = { consent = true, srvset = true } }
GUISKIN = SK
SK.K = K

-- ---------------------------------------------------------------- 颜色（写 sRGB，交给引擎的是线性值）
local function C(hex, a)
    local function ch(i) local v = tonumber(hex:sub(i, i + 1), 16) / 255; return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
    return { ch(1), ch(3), ch(5), a or 1.0 }
end
local INK, PAPER, MUTE, DIM = C("141210"), C("ddd8cc"), C("9a9488"), C("6d685f")
local GOLD, LINE, RED, GREEN = C("ecca84"), C("c09450"), C("dd7a6d"), C("8fd0a5")
local BOX, HAIR, HOVER, SEL = C("0c0b0b", 0.72), C("ffffff", 0.10), C("ffffff", 0.07), C("d8b46a", 0.15)
SK.COL = { INK = INK, PAPER = PAPER, MUTE = MUTE, GOLD = GOLD, RED = RED, GREEN = GREEN }
local function fromRow(c)       -- 面板行自己带的颜色（0–255）→ 我们这套里最接近的
    if not c then return nil end
    if c.R > 200 and c.G > 200 and c.B > 200 then return PAPER end
    if c.R > 200 and c.G >= 120 then return GOLD end
    if c.R > 200 then return RED end
    if c.G > 180 and c.R < 200 then return GREEN end
    return MUTE
end

-- ---------------------------------------------------------------- 图
local U = "/Game/PBZContent/UI/"
local CH = U .. "UINew/System/Character/Texture/"
local ART = U .. "Menu/BonusCollection/Art/T_Deluxe"
local PIC = {
    brush = CH .. "T_SecondTab_SelectedBar", paper = CH .. "T_SelectedBG_Common", frame = CH .. "T_UI_Frame", btn = CH .. "T_ButtonDefault",
    duel = CH .. "T_UI_Weapon_All_Selected", royale = U .. "Hud/Art/ItemIconSource/T_Icon_Oddity", ranked = U .. "Hud/Art/ItemIconSource/T_Icon_Story",
    elim = CH .. "T_SecondTab_TuJian", score = CH .. "T_SecondTab_Quest_All", other = CH .. "T_SecondTab_Quest_Puzzle", classic = CH .. "T_UI_Weapon_Danshou_Selected",
    tower = CH .. "T_SecondTab_Quest_Collection", prophunt = CH .. "T_SecondTab_Quest_Puzzle", side = U .. "InGame/Map/Texture/T_Map_Portal", lion = U .. "Hud/Art/ico_Lionhead_small", fun = U .. "Hud/Art/ico_Lionhead_small", brawl = CH .. "T_SecondTab_TuJian",
    dummy = CH .. "T_SecondTab_QiMen", chess = CH .. "T_SecondTab_QiMen", trio = CH .. "T_SecondTab__ShaQiWuqi_All", ai = CH .. "T_SecondTab__Wuqi_All", gear = CH .. "T_UI_Settings_Selected",
    balance = CH .. "T_SecondTab__Wuqi_Shuangchi", match = CH .. "T_UI_Weapon_All_Selected", combat = CH .. "T_SecondTab__ShaQiWuqi_Pohuai",
    res = CH .. "T_SecondTab_Medicine_All", spec = CH .. "T_SecondTab_Quest_Story", rules = U .. "Settings/Texture/T_SecondTab_Settings_YouXi",
    weapon = CH .. "T_SecondTab__Wuqi_All", phantom = CH .. "T_SecondTab__ShaQiWuqi_All", accessory = CH .. "T_SecondTab__Accessory_All", medicine = CH .. "T_SecondTab_Medicine_Huifuyao",
    person = CH .. "T_UI_Hat_Selected", hun = U .. "InGame/Map/Texture/T_BigMap_Hun", portal = U .. "InGame/Map/Texture/T_Map_Portal", lock = CH .. "T_UI_Locked",
    scroll = CH .. "T_SecondTab_Duwu_ShuJi", news = CH .. "T_SecondTab_Quest_News", display = U .. "Settings/Texture/T_SecondTab_Settings_XianShi",
    add = CH .. "T_Slot_add", back = U .. "Settings/Texture/T_SettingArrow_White", hook = U .. "Settings/Texture/T_Hook", cross = CH .. "T_Selected_X",
}
local CARD = {       -- 玩法卡：图 + 取图的哪一段（0–1）
    duel = { "65", 0.45 }, royale = { "19", 0.4 }, ranked = { "25", 0.5 }, elim = { "42", 0.5 }, score = { "13", 0.45 }, tower = { "31", 0.45 }, prophunt = { "08", 0.5 }, side = { "54", 0.45 }, lion = { "40", 0.45 }, fun = { "40", 0.45 }, brawl = { "42", 0.5 }, chess = { "64", 0.5 }, board = { "64", 0.5 }, trio = { "13", 0.45 }, classic = { "54", 0.5 },
    dummy = { "02", 0.5 }, ai = { "53", 0.45 },
}
local MAPPIC = {     -- 关卡名（小写）→ 地点图
    pbz_dengdingshandao_wp = "JiaLongShan", pbz_duanhun_wp = "DuanHun", pbz_fujizhilin_wp = "XueSeSenLin", pbz_xigu_wp = "XiGu", pbz_pangzhen_wp = "PangZhen",
    pbz_houjie_wp = "HouJie", pbz_ximeng_wp = "XiMengShanZhuang", pbz_huanshuyiji2_wp = "MeiGuHu", pbz_zhengdaodaying_wp = "ZhengDaoDaYing",
}
local function mapPic(map) local m = map and MAPPIC[map:lower()]; return U .. "InGame/SaveLoad/BellTexture/T_Map_" .. (m or "XiGu") end
local function gearPic(kind, id)
    local t = ICONS[kind]
    local p = t and (t[id] or (SK.low and SK.low[kind] and SK.low[kind][tostring(id):lower()]))
    return p and (U .. p) or nil
end
do      -- 存档编号大小写不统一（AGENTS.md 第三节）
    SK.low = {}
    for kind, t in pairs(ICONS) do SK.low[kind] = {}; for id, p in pairs(t) do SK.low[kind][id:lower()] = p end end
end
SK.gearPic = gearPic
do      -- AI 装备页的选项值（资源路径）→ 图标
    local map
    function AIL.iconOf(kind, v)
        if not map then
            map = { w = {}, e = {}, a = {} }
            for _, w in ipairs(AIL.WEAPONS or {}) do map.w[AIL.wPath(w)] = SK.iconByName("w", w[3]) end
            for _, e in ipairs(AIL.EDGES or {}) do map.e[AIL.eWire(e)] = SK.iconByName("e", e[2]) end
            for _, x in ipairs(AIL.ACCS or {}) do map.a[x[1]] = SK.iconByName("a", x[2]) end
        end
        local m = map[kind:sub(1, 1)]
        return m and m[v] or nil
    end
end
function SK.iconByName(kind, zh)       -- AI 装备页只有中文名：按禁用名单 / 饰品表的同名项找图标
    if not SK.names then
        SK.names = { w = {}, e = {}, a = {} }
        for _, k in ipairs({ { "wpnban", "w" }, { "edgeban", "e" } }) do
            for _, id in ipairs(WBAN.IDS[k[1]] or {}) do
                local nm = WBAN.NAME[k[1] .. ":" .. id]
                for part in tostring(nm and nm[1] or ""):gmatch("[^/]+") do SK.names[k[2]][part] = id end
            end
        end
        for id, nm in pairs(ACC.NAME) do SK.names.a[nm[1]] = id end
    end
    local set = SK.names[kind]
    if not set or not zh then return nil end
    local id = set[zh] or set[(zh:gsub("（.*）", ""))]
    return id and { kind == "w" and "weapon" or kind == "e" and "phantom" or "accessory", id } or nil
end

-- ---------------------------------------------------------------- 小零件
local todo                      -- 这一拍点中的动作：全部画完再执行
local function doit(fn, why) if fn then todo = { fn, why } end end
local function img(name, x, y, w, h, tint) return K.img(PIC[name] or name, x, y, w, h, tint and { tint = tint } or nil) end
local function text(s, x, y, w, size, c, align) K.text(s, x, y, w, size, c or PAPER, align) end
local function box(x, y, w, h) K.rect(x, y, w, h, BOX); K.frame(x, y, w, h, HAIR) end
-- 按钮：返回是否点了。o = { icon, kind = "main" 金 / "bad" 红 / nil, sub 后面的小字, key 按键提示, off 点不了, it 对应的面板行 }
local function button(x, y, w, h, label, o)
    o = o or {}
    local hov, click = false, false
    if not o.off then hov, click = K.hit(x, y, w, h) end
    local kb = SK.isSel(o.it)
    local c = o.off and DIM or o.kind == "main" and GOLD or o.kind == "bad" and RED or PAPER
    K.img(PIC.btn, x, y, w, h, { box = 0.12, tint = C(hov and "ffffff" or "b8b4ac", o.off and 0.4 or 0.95) })
    K.frame(x, y, w, h, (hov or kb or o.kind == "main") and LINE or HAIR, (hov or kb) and 2 or 1)
    local size = o.size or math.min(26, math.floor(h * 0.42))
    local tw, iw, kw = K.tw(label, size), 0, 0
    if o.icon then iw = size * 1.35 + 12 end
    if o.key then kw = 12 + #o.key * 9 + 12 end
    local sub = o.sub
    local sw = sub and (K.tw(sub, size * 0.72) + 14) or 0
    if tw + iw + kw + sw > w - 24 and sub then sub, sw = nil, 0 end
    if tw + iw + kw > w - 24 then size = math.max(13, size * (w - 24) / (tw + iw + kw)); tw = K.tw(label, size); if o.icon then iw = size * 1.35 + 12 end end
    local cx = o.left and x + 18 or x + (w - tw - iw - kw - sw) / 2
    local cy = y + h / 2
    if o.icon then local s = size * 1.35; img(o.icon, cx, cy - s / 2, s, s, c); cx = cx + iw end
    if o.key then K.rect(cx, cy - 13, kw - 12, 26, PAPER); K.text(o.key, cx, cy, kw - 12, 16, INK, 1); cx = cx + kw end
    text(label, cx, cy, tw + 30, size, c)
    if sub then text(sub, cx + tw + 14, cy + 2, sw + 30, size * 0.72, MUTE) end
    if o.it then SK.drawn[o.it] = true; if hov then SK.point(o.it) end end
    if click and not o.off and o.act then doit(o.act, label) end
    return click
end
SK.button = button
local function chip(x, y, label, on, o)
    o = o or {}
    local size = o.size or 19
    local w = K.tw(label, size) + 34 + (o.icon and 30 or 0)
    local hov, click = K.hit(x, y, w, 38)
    if on then K.rect(x, y, w, 38, SEL) elseif hov then K.rect(x, y, w, 38, HOVER) end
    K.frame(x, y, w, 38, (on or hov) and LINE or HAIR)
    local tx = x + 17
    if o.icon then img(o.icon, x + 12, y + 6, 26, 26, on and GOLD or PAPER); tx = tx + 28 end
    text(label, tx, y + 19, w, size, on and GOLD or o.col or (hov and PAPER or MUTE))
    if click and o.act then doit(o.act, label) end
    return w, click
end
local function dots(x, y, n, max)
    if max > 8 then text(string.format("%d / %d", n, max), x, y, 120, 19, GOLD); return end
    for i = 1, max do
        K.rect(x + (i - 1) * 17, y - 6, 12, 12, i <= n and LINE or C("ffffff", 0.16))
    end
end
local function heading(s, x, y, sub)
    s = SK.nice(s)
    text(s, x, y, 700, 26, PAPER)
    if sub then text(sub, x + K.tw(s, 26) + 18, y + 3, 900, 18, MUTE) end
end

-- ---------------------------------------------------------------- 面板行 → 名称 / 值
local ONSET = { ["开"] = true, ["ON"] = true }
local OFFSET = { ["关"] = true, ["OFF"] = true }
-- 旧面板的英文是全大写：这里换成正常大小写（缩写保留；带小写字母的 = 不是面板文案，不动）
local KEEP = {}
for w in ("AI IP IPV4 IPV6 UPNP UDP LAN HP ID PVE PVPVE PVP VPN DPS LV F1 F2 1V1 2V2 ESC END HOME INSERT PGUP PGDN PBZ_MP SKIP"):gmatch("%S+") do KEEP[w] = w end
KEEP.IPV4, KEEP.IPV6, KEEP.UPNP, KEEP.PVE, KEEP.PVPVE, KEEP.PVP, KEEP.LV, KEEP["1V1"], KEEP["2V2"] = "IPv4", "IPv6", "UPnP", "PvE", "PvPvE", "PvP", "Lv", "1v1", "2v2"
KEEP.STEAM, KEEP.TAILSCALE, KEEP.ZEROTIER, KEEP.PANGZHEN, KEEP.WULIN, KEEP.I, KEEP.SKIP = "Steam", "Tailscale", "ZeroTier", "Pangzhen", "Wulin", "I", nil
local niceCache = {}
local function nice(s)
    if LANG.zh or #s < 2 or s:find("%l") or not s:find("%u%u") then return s end
    local r = niceCache[s]
    if r then return r end
    r = s:gsub("[%w_]+", function(w) return KEEP[w] or (w:find("^%d") and w or w:lower()) end)
    r = r:gsub("^(%W*)(%l)", function(a, b) return a .. b:upper() end):gsub("([%.!%?] +)(%l)", function(a, b) return a .. b:upper() end)
    niceCache[s] = r
    return r
end
SK.nice = nice
local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function flat(s) return (s:gsub("\n", LANG.zh and "" or " ")) end      -- 旧面板自己插的换行（协议正文）拿掉，按新的宽度重折
-- 只认整行就是「返回」的：12-28 横版的「返回我的存档」也以返回开头，手柄 B 点到它，一局就没了
local function isBack(it) return it.nav == "back" or (it.label or ""):match("^%s*返回%s*$") ~= nil or (it.label or ""):match("^%s*BACK%s*$") ~= nil end
local function backOf(v)      -- 这一页的返回：最后那个（addPage 自动加的在最底下）。屏幕上的按钮和手柄 B 用同一个
    local bk
    for _, it in ipairs(v.items or {}) do if isBack(it) and it.act then bk = it end end
    return bk
end
SK.NOISE = { "（房主设定，下一局生效）", " (HOST, NEXT MATCH)" }
function SK.parse(it)
    local s = trim(flat(it.label or ""))
    for _, x in ipairs(SK.NOISE) do      -- 每一行都重复的说明：页头已经写了
        local a, b = s:find(x, 1, true)
        if a then s = trim(s:sub(1, a - 1) .. s:sub(b + 1)) end
    end
    local r = { more = false }
    if s:sub(1, 1) == "[" then       -- 多选的行："[√] 名字" / "[  ] 名字" → 画成勾选框
        local y, n = s:match("^%[√%]%s*(.*)$"), s:match("^%[%s+%]%s*(.*)$")
        if y or n then r.check, s = y ~= nil, y or n end
    end
    local a, v, rest = s:match("^(.-)%s*<%s*(.-)%s*>%s*(.*)$")
    if a and a ~= "" then r.name, r.value, r.tail = a, v, rest
    else
        local n, v2 = s:match("^(.-)：%s*(.+)$")
        if not n then n, v2 = s:match("^([^:]-[^:%d]):%s+(.+)$") end
        if n and it.id ~= "forfeit" and #n < 90 and (not n:find("（", 1, true) or n:sub(-3) == "）") then r.name, r.value = n, v2 else r.name = s end
    end
    r.name = r.name:gsub("：%s*$", ""):gsub(":%s*$", "")
    for _, k in ipairs({ "name", "value" }) do
        if r[k] and (r[k]:match("…$") or r[k]:match("%.%.%.$")) then r[k] = r[k]:gsub("…$", ""):gsub("%.%.%.$", ""); r.more = true end
    end
    if r.value and r.value:sub(-1) == ">" then r.value, r.more = trim(r.value:sub(1, -2)), true end
    if r.value and r.value:find("…（", 1, true) then r.more = true end
    if r.value then
        local v1 = r.value:match("^(开)（") or r.value:match("^(关)（") or r.value:match("^(开) ") or r.value:match("^(关) ") or r.value:match("^(ON) ") or r.value:match("^(OFF) ") or r.value
        if ONSET[v1] then r.toggle = true elseif OFFSET[v1] then r.toggle = false end
        if r.toggle ~= nil and v1 ~= r.value then r.tail = (r.value:sub(#v1 + 1)):gsub("^（", ""):gsub("）$", "") end
    end
    if r.tail then r.tail = trim(r.tail):gsub("^（(.*)）$", "%1"):gsub("^%((.*)%)$", "%1"); if r.tail == "" then r.tail = nil end end
    local own = r.name == "NAME" or r.name == "昵称"
    r.name = nice(r.name)
    if r.value and not own then r.value = nice(r.value) end
    if r.tail then r.tail = nice(r.tail) end
    return r
end
local function noteText(it)
    local s = trim(flat(it.label or ""))
    return nice((s:gsub("^（(.*)）$", "%1"):gsub("^%((.*)%)$", "%1")))
end
local function toggleSwitch(x, y, on)
    K.rect(x, y - 13, 56, 26, on and C("6f8f63", 0.9) or C("ffffff", 0.12))
    K.rect(on and x + 32 or x + 3, y - 10, 21, 20, on and PAPER or MUTE)
end

-- 键盘选中（PgUp / PgDn / End）：只有用过键盘才画选中框；鼠标一动就收起
function SK.isSel(it) return it ~= nil and SK.kb and SK.items and SK.items[NETUI.sel] == it end
function SK.point(it)
    if SK.kb or not SK.items then return end
    for i, x in ipairs(SK.items) do if x == it then NETUI.sel, NETUI.selTarget = i, nil; return end end
end
function SK.visible(it) return not (GUI.skin and SK.drawn) or SK.drawn[it] == true end     -- 没画出来的行键盘不能选中 / 确定（base_chatui netuiKey 问）
-- 键盘：返回 true = 这一下我处理掉了（房间列表：上下换选中的房间，End 进房）
function SK.key(what)
    if what ~= "up" and what ~= "down" and what ~= "ok" then return false end
    SK.kb, SK.kbx, SK.kby, SK.kbMove = true, K.mx, K.my, true
    local l = SK.roomList
    if not l or #l == 0 then return false end
    local at = 1
    for i, e in ipairs(l) do if e.t.target == SK.room then at = i end end
    if what == "ok" then
        local a = SK.joinAct(l[at])
        if a then a() end
    else
        at = math.max(1, math.min(#l, at + (what == "up" and -1 or 1)))
        SK.room = l[at].t.target
        local f = SK.scroll.rooms or 0
        if at <= f then SK.scroll.rooms = at - 1 elseif at > f + 9 then SK.scroll.rooms = at - 9 end
    end
    return true
end

-- 手柄方向焦点开着、没被鼠标接管（K.nav，fornet_ui_kit.lua；谁开的见 base_gamepad.lua）
function SK.navOn() return K.nav ~= nil and K.nav.on and not K.nav.mouse or false end

-- 列表：items 里的行画进 (x, y, w, h)，放不下能滚。o.skip(it) 跳过；返回画了几行
local ROW, GAP = 52, 6
local function cellOf(it, w)
    if it.sep then return { it = it, h = 16, kind = "sep" } end
    if not it.act and not it.off and not (it.label or ""):find("[^%s]%s*<%s*.-%s*>") then
        local s = noteText(it)
        if s == "" then return { it = it, h = 8, kind = "sep0" } end
        local lines = K.wrap(s, 19, w - 32)      -- 比文字框窄一点：小窗口里字号取整会比估的宽约 5%，不留余量行尾会被切掉
        return { it = it, h = #lines * 27 + 8, kind = "note", lines = lines }
    end
    return { it = it, h = ROW + GAP, kind = "row" }
end
local function drawRow(c, x, y, w)
    local it = c.it
    if c.kind == "sep" then K.rect(x, y + 7, w, 1, HAIR); return end
    if c.kind == "sep0" then return end
    if c.kind == "note" then
        local col = fromRow(it.col) or MUTE
        for i, l in ipairs(c.lines) do text(l, x + 10, y + 4 + (i - 0.5) * 27, w - 10, 19, col) end
        return
    end
    SK.drawn[it] = true
    local r = SK.parse(it)
    local hov, click = false, false
    if it.act then hov, click = K.hit(x, y, w, ROW, it.slider and it.slider.commit and true or nil) end
    if hov then SK.point(it) end
    K.rect(x, y, w, ROW, C("100f0e", 0.66))
    if hov then K.rect(x, y, w, ROW, HOVER) end
    if SK.isSel(it) then K.frame(x, y, w, ROW, LINE, 2) elseif it.on then K.frame(x, y, w, ROW, LINE) end
    local col = not it.act and DIM or fromRow(it.col) or (it.changed and GOLD) or (UI.netuiItemCol and UI.netuiItemCol(it) and fromRow(UI.netuiItemCol(it))) or PAPER
    local cy, right = y + ROW / 2, x + w - 18
    if it.slider then
        local f = K.held and K.over(x, y - 6, w, ROW + 12) and K.mx and math.max(0, math.min(1, (K.mx - x - 20) / (w - 40))) or nil
        if f then SK.dragF, SK.dragIt = f, it.slider; if it.slider.drag then it.slider.drag(f) end
        elseif SK.dragF and SK.dragOn and it.slider.commit then local v = SK.dragF; SK.dragF = nil; doit(function() it.slider.commit(v) end, "拖动条") end
        SK.dragOn = f ~= nil
        local full = 0
        for _ in (it.label or ""):gmatch("■") do full = full + 1 end
        if hov and K.nav and K.nav.nudge ~= 0 then      -- 手柄左右：一次一格
            local v, sl = math.max(0, math.min(1, (full + K.nav.nudge) / 20)), it.slider
            K.nav.nudge = 0
            doit(function() if sl.drag then sl.drag(v) end; sl.commit(v) end, "拖动条")
        end
        local p = f or SK.dragF or full / 20
        K.rect(x + 20, cy - 3, w - 40, 6, C("ffffff", 0.16)); K.rect(x + 20, cy - 3, (w - 40) * p, 6, LINE)
        K.rect(x + 20 + (w - 40) * p - 7, cy - 15, 14, 30, PAPER)
        return
    end
    if it.icon then
        local p = gearPic(it.icon[1], it.icon[2])
        if p then K.img(p, x + 10, y + 4, ROW - 8, ROW - 8) end
    end
    local nx = x + (it.icon and ROW + 14 or 20)
    if r.check ~= nil then
        K.rect(nx, cy - 13, 26, 26, C("ffffff", 0.06)); K.frame(nx, cy - 13, 26, 26, r.check and LINE or MUTE, 2)
        if r.check then K.img(PIC.hook, nx + 2, cy - 11, 22, 22, { tint = GOLD }) end
        nx = nx + 40
    end
    if r.toggle ~= nil then toggleSwitch(right - 56, cy, r.toggle); right = right - 72
    elseif r.value then
        local vw = math.min(K.tw(r.value, 21) + 8, w * 0.6)
        local arrow = it.act and 26 or 0
        if arrow > 0 then K.img(PIC.back, right - 18, cy - 11, 22, 22, { tint = hov and GOLD or MUTE }) end
        text(K.cut(r.value, 21, vw), right - arrow - vw - 24, cy, vw + 24, 21, it.changed and GOLD or PAPER, 2)      -- 右对齐往左多留 24：% 这类宽字符估窄了会裁掉开头（"100%" 显示成 "00%"）
        right = right - arrow - vw - 14
    elseif r.more then K.img(PIC.back, right - 18, cy - 11, 22, 22, { tint = hov and GOLD or MUTE }); right = right - 30 end
    local name, ns = r.name, 21
    if K.tw(name, 21) > right - nx then ns = 17 end
    text(K.cut(name, ns, right - nx), nx, cy, right - nx, ns, col)
    if r.tail then
        local tx = nx + K.tw(name, ns) + 16
        if right - tx > 80 then text(K.cut(r.tail, 17, right - tx), tx, cy + 1, right - tx, 17, MUTE) end
    end
    if click then doit(it.act, it.label) end
end
function SK.list(id, items, x, y, w, h, o)
    o = o or {}
    local cells, total = {}, 0
    for _, it in ipairs(items) do
        if not (it.mode or it.tabs or it.nav == "prev" or it.nav == "next" or isBack(it) or (o.skip and o.skip(it))) then
            local c = cellOf(it, w - 16)
            cells[#cells + 1] = c
            total = total + c.h
        end
    end
    local first = SK.scroll[id] or 1
    local maxFirst = 1
    if total > h then
        local sum = 0
        for i = #cells, 1, -1 do sum = sum + cells[i].h; if sum > h then maxFirst = i + 1; break end end
        if K.over(x, y, w, h) and K.wheel ~= 0 and K.layer >= K.modal then local n = SK.navOn() and 1 or 2; first = first + (K.wheel > 0 and n or -n); K.wheel = 0 end      -- 手柄一次一行，不跳过
        if SK.kbMove and SK.items == items then      -- 键盘选到窗口外：跟过去
            for i, c in ipairs(cells) do
                if c.it == items[NETUI.sel] then
                    if i < first then first = i end
                    local s = 0
                    for j = i, 1, -1 do s = s + cells[j].h; if s > h then if first <= j then first = j + 1 end; break end end
                end
            end
        end
    end
    first = math.max(1, math.min(first, maxFirst))
    SK.scroll[id] = first
    if maxFirst > 1 and K.area then K.area(x, y, w, h, first > 1, first < maxFirst) end
    local cy, n = y, 0
    for i = first, #cells do
        local c = cells[i]
        if cy + c.h - GAP > y + h then break end
        drawRow(c, x, cy, w - 16)
        cy, n = cy + c.h, n + 1
    end
    if maxFirst > 1 then
        local th = math.max(40, h * n / #cells)
        local ty = y + (h - th) * (first - 1) / (maxFirst - 1)
        K.rect(x + w - 6, y, 4, h, C("ffffff", 0.08)); K.rect(x + w - 7, ty, 6, th, LINE)
        if K.held and K.layer >= K.modal and K.over(x + w - 16, y, 22, h) then
            SK.scroll[id] = math.floor(1 + (maxFirst - 1) * math.max(0, math.min(1, (K.my - y - th / 2) / math.max(1, h - th))) + 0.5)
        end
    end
    return cy - y
end
-- 图标格：items 里带 icon / pick 的行
function SK.grid(id, items, x, y, w, h, cell)
    cell = cell or 132
    local cols = math.floor((w - 12) / (cell + 10))
    local list = {}
    for _, it in ipairs(items) do if (it.icon or it.pick) and it.act then list[#list + 1] = it end end
    local rows, vis = math.ceil(#list / cols), math.floor((h + 10) / (cell + 10))
    local first = SK.scroll[id] or 0
    if K.over(x, y, w, h) and K.wheel ~= 0 then first = first + (K.wheel > 0 and 1 or -1); K.wheel = 0 end
    if SK.kbMove and SK.items == items then
        for i, it in ipairs(list) do
            if it == items[NETUI.sel] then local r = math.floor((i - 1) / cols); if r < first then first = r elseif r >= first + vis then first = r - vis + 1 end end
        end
    end
    first = math.max(0, math.min(first, rows - vis))
    SK.scroll[id] = first
    if rows > vis and K.area then K.area(x, y, w, h, first > 0, first < rows - vis) end
    for i, it in ipairs(list) do
        SK.drawn[it] = true
        local r = math.floor((i - 1) / cols) - first
        if r >= 0 and r < vis then
            local cx, cy = x + ((i - 1) % cols) * (cell + 10), y + r * (cell + 10)
            local hov, click = K.hit(cx, cy, cell, cell)
            if hov then SK.point(it) end
            local ban = it.on and not it.pick
            K.rect(cx, cy, cell, cell, C("100f0e", 0.8))
            if hov then K.rect(cx, cy, cell, cell, HOVER) end
            local p = it.icon and gearPic(it.icon[1], it.icon[2])
            local s = cell - 38
            if p then K.img(p, cx + 19, cy + 6, s, s, { tint = ban and C("ffffff", 0.35) or nil }) end
            if ban then
                K.rect(cx, cy, cell, cell, C("7a1d14", 0.28))
                K.img(PIC.cross, cx + cell / 2 - 26, cy + 6 + s / 2 - 26, 52, 52, { tint = RED })
            end
            K.frame(cx, cy, cell, cell, ban and RED or (it.on or hov or SK.isSel(it)) and LINE or HAIR, (it.on or SK.isSel(it)) and 2 or 1)
            local nm = it.name or it.label
            local fs = 17
            if p then      -- 名字放不下：先缩小一号，再不行折成两行
                local s1, tc = nice(nm), ban and RED or it.on and GOLD or PAPER
                if K.tw(s1, fs) > cell - 6 then fs = 15 end
                local ls = K.tw(s1, fs) <= cell - 6 and { s1 } or K.wrap(s1, fs, cell - 10, 2)
                for j, l in ipairs(ls) do text(l, cx + 3, cy + cell - 17 - (#ls - j) * 18, cell - 6, fs, tc, 1) end
            else for j, l in ipairs(K.wrap(nm, fs, cell - 14, 3)) do text(l, cx + 7, cy + cell / 2 + (j - 1.5) * 22, cell - 14, fs, it.on and GOLD or PAPER, 1) end end
            if click then doit(it.act, nm) end
        end
    end
    if rows > vis then
        local th = h * vis / rows
        K.rect(x + w - 6, y, 4, h, C("ffffff", 0.08)); K.rect(x + w - 7, y + (h - th) * first / (rows - vis), 6, th, LINE)
    end
end

-- ---------------------------------------------------------------- 换连接方式（异步：等联机程序换好再接着做）
local function modeOf(lb) return UI.netuiMode and UI.netuiMode(lb, now()) or lb.mode end
local function hasMode(m) for _, x in ipairs(NETUI.modes()) do if x == m then return true end end; return false end
local function switch(m, fn)
    local lb = NETUI.lobby or {}
    if lb.mode == m then if fn then fn() end; return end
    if NETUI.busy then return end
    if (lb.role or "none") ~= "none" then netuiFlash(T("请先离开当前房间或结束练功", "LEAVE THE ROOM / END TRAINING FIRST")); return end
    SK.after = { mode = m, fn = fn, at = now(), till = os.time() + 8 }
    NETUI.setMode(m)
end
local function afterStep(lb)
    local a = SK.after
    if not a then return end
    if lb.mode == a.mode and not NETUI.busy then SK.after = nil; if a.fn then doit(a.fn, "换好连接方式") end
    elseif not NETUI.busy and now() - a.at > 1.5 then       -- 联机程序回了话却没换 = 不让换（原因在状态行）：马上放开，不挡着别的玩法
        SK.after, NETUI.want = nil, nil
        if a.mode == "ranked" then SK.card = nil end
        out("图形界面：换到 %s 没成，留在 %s", a.mode, tostring(lb.mode))
    elseif os.time() > a.till then SK.after = nil; netuiFlash(T("连接方式切换失败", "COULD NOT SWITCH")) end
end
local function netMode() return SK.net or (hasMode("server") and "server" or "lan") end
-- 12-24 新版盟主：就是服务器大厅里的一种房间，不换连接方式（NETUI.rankNew 在排位 mod 里；rankclassic=1 时走下面那套旧的）
local function rkNew(lb) return NETUI.rankNew ~= nil and NETUI.rankNew(lb or NETUI.lobby or {}) end
-- 「全部」里的武林盟主房（12-22 用户）：先换到盟主方式（没同意过条款就先问），等账号登记好、房间还在，再替玩家加入
local JOIN_WAIT = 8
function SK.joinRanked(t)
    if SK.join then return end
    SK.join = { target = t.target }
    switch("ranked", function() SK.card = "ranked"; SK.room = t.target; NETUI.openRooms() end)
    if not SK.after and modeOf(NETUI.lobby or {}) ~= "ranked" then SK.join = nil end      -- 现在换不了（在房间里 / 上一条命令还没回话）
end
function SK.joinAct(e)
    if e.k == "ranked" and not rkNew() and modeOf(NETUI.lobby or {}) ~= "ranked" then return UI.roomOpen(e.t) and function() SK.joinRanked(e.t) end or nil end
    return UI.joinItem(e.t, true).act
end
local function joinStep(lb)
    local j = SK.join
    if not j then return end
    local c = os.clock()
    if j.seen and c - j.seen > 2 then SK.join = nil; return end      -- 中途关了面板：不在背后偷偷进房
    j.seen = c
    if SK.after then return end
    if lb.mode ~= "ranked" or (lb.role or "none") ~= "none" or NETUI.page == "main" then SK.join = nil; return end      -- 没换成 / 已经在房间里 / 自己走开了
    if NETUI.page ~= "rooms" or NETUI.busy then j.at = nil; return end      -- 还在看条款：不计时
    j.at = j.at or now()
    local key = CONSENT.MODE_KEY and CONSENT.MODE_KEY.ranked
    if now() - j.at < 0.3 then return end      -- 先让 openRooms 跑（要问条款的话这时已经翻到条款页）
    if key and not CONSENT.has(key) then SK.join = nil; return end
    local t
    for _, x in ipairs((select(2, UI.netuiTargets(lb)))) do if x.target == j.target then t = x end end
    local late = now() - j.at > JOIN_WAIT
    if t and not UI.roomOpen(t) then SK.join = nil; netuiFlash(T("房间已满", "THAT ROOM JUST FILLED UP")); return end
    if t and ((lb.rkme or "") ~= "" or late) then       -- 有积分 = 账号登记好了；一直没有也试一次，进不去时联机程序会说原因
        SK.join, NETUI.roomWatch = nil, false
        if lb.specnoq == "1" then netuiCmd("specq", "on=1\n") end
        local a = UI.joinItem(t, true).act
        if a then doit(a, "加入盟主房") end
    elseif late then SK.join = nil; netuiFlash(T("房间已关闭", "THAT ROOM IS GONE")) end
end

local function goPage(p) return function() NETUI.page, NETUI.sel = p, 1 end end
local function byId(items, id) for _, it in ipairs(items or {}) do if it.id == id then return it end end end
-- 另一页的行（不翻过去，只借内容）。那页自己要跳走时（返回 false / 改了 NETUI.page）算没有
local function borrow(page, lb)
    local r = UI.pages[page]
    if not r then return nil end
    local keepP, keepS, tmp = NETUI.page, NETUI.sel, {}
    NETUI.page = page
    local ok, res = pcall(r.items, lb, now(), tmp, function(p) return goPage(p) end, modeOf(lb))
    local moved = NETUI.page ~= page
    NETUI.page, NETUI.sel = keepP, keepS
    if not ok then
        if SK.borrowErr ~= page then SK.borrowErr = page; out("!! 图形界面：借用 %s 页出错 %s", page, tostring(res)) end
        return nil
    end
    if res == false or moved then return nil end
    return tmp
end

-- ---------------------------------------------------------------- 顶栏 / 底栏
local TABOF = { rooms = "list", hostmode = "play", hostsub = "play", classic = "conf", training = "train", aiload = "train", aipick = "train", dstat = "train",
                bfriends = "folk", recent = "folk", opp = "conf", oppact = "conf", blist = "conf", room = "rule", accban = "rule", wpnban = "rule", edgeban = "rule",
                online = "folk", online_inv = "folk", online_say = "folk" }
local function tabOf(page, lb, inRoom)
    if page == "main" then return (lb.mode == "ai") and "train" or "play" end
    local own = UI.pages[page] and UI.pages[page].tab
    local t = own or TABOF[page]
    if t == "rule" then return "play" end
    if t then return t end
    if page:sub(1, 9) == "training:" then return "train" end
    if page:sub(1, 4) == "rank" then return "play" end
    if page:sub(1, 4) == "mod:" and inRoom then return "play" end
    if page:sub(1, 7) == "phrases" then return "play" end
    return "conf"
end
local function header(v, lb, inRoom, ai)
    text(T("联机", "Online"), 60, 52, 160, 32, PAPER)
    local cur = tabOf(NETUI.page, lb, inRoom)
    local tabs = { { "play", inRoom and T("本房间", "Room") or T("对战", "Play") } }
    if not inRoom then tabs[#tabs + 1] = { "list", T("找房间", "Rooms") } end
    if not inRoom then tabs[#tabs + 1] = { "train", T("练功", "Training") } end
    tabs[#tabs + 1] = { "folk", T("江湖", "Players") }
    for _, t in ipairs(BASEUI and BASEUI.tops or {}) do tabs[#tabs + 1] = { t.id, T(t.zh, t.en), dot = t.dot } end      -- 12-25 玩法 mod 自己的顶栏标签（约战）
    tabs[#tabs + 1] = { "conf", T("设置", "Settings") }
    local tw = 158
    local x = (K.W - #tabs * tw) / 2
    for _, t in ipairs(tabs) do
        local on = t[1] == cur
        local hov, click = K.hit(x, 24, tw - 8, 56)
        if on then K.img(PIC.brush, x + 2, 12, tw - 12, 80) end
        text(t[2], x, 52, tw - 8, 25, on and INK or hov and PAPER or MUTE, 1)
        if t[1] == "folk" and ONLINE and ONLINE.invites and #ONLINE.invites > 0 then K.rect(x + tw - 42, 32, 10, 10, RED) end      -- 有人邀请你
        if t.dot and t.dot() then K.rect(x + tw - 42, 32, 10, 10, RED) end
        local act = function()
                if t[1] == "play" then
                    SK.group = nil
                    if lb.mode == "ai" then switch(netMode(), goPage("main")) else goPage("main")() end
                elseif t[1] == "list" then
                    local go = function() NETUI.roomWatch = false; if (NETUI.lobby or {}).specnoq == "1" then netuiCmd("specq", "on=1\n") end; NETUI.openRooms() end
                    if lb.mode == "ai" then switch(netMode(), go) else go() end
                elseif t[1] == "train" then switch("ai", goPage("main"))
                elseif t[1] == "folk" then goPage("bfriends")(); SK.folk = true; NETUI.page = "recent"
                elseif t[1] ~= "conf" then goPage(t[1])()
                else goPage("settings")() end
        end
        if click and not v.busy then doit(act, t[2]) end
        SK.tabs[#SK.tabs + 1] = { act = act, name = t[2], on = on }
        x = x + tw
    end
    -- 右上：连接方式 + 关闭
    local names = { server = T("服务器大厅", "Lobby server"), lan = T("局域网", "LAN"), ranked = T("武林盟主", "Ranked"), ai = T("本机练功", "Offline"), bridge = T("桥接", "Bridge") }
    local m = lb.mode or "?"
    local okc = UI.lobbyAlive(lb) and not (lb.srverr and lb.srverr ~= "" and lb.connected ~= "1")
    local hov, click = K.hit(1290, 24, 190, 56)
    K.rect(1300, 47, 10, 10, okc and GREEN or RED)
    text(names[m] or m, 1320, 52, 150, 21, hov and GOLD or PAPER)
    if not inRoom and m ~= "ai" then K.img(PIC.back, 1462, 44, 16, 16, { tint = MUTE }) end
    if click and not inRoom and m ~= "ai" then SK.pop = "net" elseif click then netuiFlash(T("离开房间后方可切换连接方式", "LEAVE THE ROOM TO SWITCH")) end
    local h2, c2 = K.hit(1492, 26, 52, 52)
    K.img(PIC.cross, 1498, 32, 40, 40, { tint = h2 and GOLD or MUTE })
    if c2 then doit(function() UI.netuiSetOpen(false, "点关闭") end, "关闭") end
end
local function footer(v)
    K.rect(60, 846, 1480, 1, HAIR)
    local st = nice(v.status or "")
    text(K.cut(st, 19, 820), 60, 868, 860, 19, fromRow(v.col) or MUTE)
    text(SK.navOn() and T("十字键选择  A 确定  B 返回  LT/RT 切换页签", "D-pad move   A OK   B Back   LT/RT Tabs") or T("左键选择  滚轮翻页  Esc 关闭", "Click   Wheel to scroll   Esc to close"), 960, 868, 380, 16, DIM, 2)
    local hov, click = K.hit(1360, 852, 70, 32)
    text(T("English", "中文"), 1360, 868, 70, 17, hov and GOLD or MUTE, 1)
    if click then doit(function() netuiCmd("lang", "lang=" .. T("en", "zh") .. "\n") end, "换语言") end
    text("v" .. VERSION, 1440, 868, 100, 16, DIM, 2)
end
-- 屏幕中间的提示（不能开局的原因、有人进房……）平时画在游戏画面上，全屏面板会把它盖住：面板开着时在顶上再画一条
-- 联机程序拒绝了什么（端口填了 27016、服务器地址不对……，它给 10 秒的 err=）也画在这里：以前只有左下角一行小字，还被截断
local function toast(lb)
    local err = lb and lb.err or ""
    if err ~= "" then
        local ls = K.wrap(err, 21, 900, 3)
        local w = 0
        for _, l in ipairs(ls) do w = math.max(w, K.tw(l, 21)) end
        w = math.max(420, w + 80)
        local x, h = 800 - w / 2, 28 + #ls * 30
        K.rect(x, 92, w, h, C("141110", 0.98)); K.frame(x, 92, w, h, RED)
        for i, l in ipairs(ls) do text(l, x, 121 + (i - 1) * 30, w, 21, RED, 1) end
        return
    end
    local ts = MATCH and MATCH.toast
    local t = ts and ts.rows
    if not (t and t[1] and tonumber(ts.till) and now() < ts.till) then return end
    local a, b = t[1].c, t[2] and t[2].c
    if type(a) ~= "string" or a == "" then return end
    if type(b) ~= "string" or b == "" then b = nil end
    a, b = K.cut(a, 24, 1040), b and K.cut(b, 18, 1040)
    local w = math.max(420, math.max(K.tw(a, 24), b and K.tw(b, 18) or 0) + 80)
    local x, h = 800 - w / 2, b and 84 or 56
    K.rect(x, 92, w, h, C("141110", 0.98)); K.frame(x, 92, w, h, LINE)
    text(a, x, 120, w, 24, GOLD, 1)
    if b then text(b, x, 152, w, 18, PAPER, 1) end
end
local function backBtn(v, x, y)
    local bk = backOf(v)
    if not bk then return end
    button(x, y, T(130, 130), 44, T("返回", "Back"), { it = bk, act = bk.act, size = 20 })
end
-- 页自己的翻页（排行榜、统计、协议）
local function pager(v, x, y)
    local p, n
    for _, it in ipairs(v.items) do if it.nav == "prev" then p = it elseif it.nav == "next" then n = it end end
    if not (p or n) and (v.pages or 1) <= 1 then return end
    button(x, y, 120, 44, T("上一页", "Prev"), { it = p, act = p and p.act, off = not (p and p.act), size = 20 })
    text(string.format("%d / %d", v.roomPage or 1, v.pages or 1), x + 126, y + 22, 90, 20, PAPER, 1)
    button(x + 222, y, 120, 44, T("下一页", "Next"), { it = n, act = n and n.act, off = not (n and n.act), size = 20 })
end

-- ---------------------------------------------------------------- 对战
local DESC = {
    duel = { "双人对决，余者观战候场", "Two fight, the rest watch and queue" }, duelrk = { "排位争夺盟主，或自由对决", "Climb the ranks or duel for fun" }, royale = { "深入庞镇，猎杀 Boss，夺取兵器", "Explore Pangzhen, hunt bosses, take gear" },
    prophunt = { "化为物件藏身，被抓则转为搜寻者", "Hide as a prop; get caught and you join the seekers" },
    lion = { "戴狮头立于木桩互喷火球，先落桩者败", "Lion heads, fireballs and poles: first one off loses" },
    tower = { "逐层登楼：挑战、Boss Rush 与玩家自制关卡", "Climb floor by floor: challenge, boss rush, player-made levels" },
    side = { "横版闯关，单人或双人合作，沿路线图选关", "Side-scrolling, solo or co-op; pick your route on the map" },
    trio = { "双人布阵对决：前阵、中锋、后卫依次交战，侦察后调整", "Two players, three groups each: scout your rival, adjust, then fight" },
    chess = { "购买棋子、排布阵形，1–4 人，空位由电脑补上", "Buy pieces and set your line-up. 1-4 players, computers fill the gaps" },
    ranked = { "1v1 排位积分，规则固定", "Rated 1v1 matches, fixed rules" }, elim = { "多人混战，命数耗尽即出局", "Free-for-all, out when lives run out" },
    score = { "限时较量击败数", "Most defeats before time runs out" },
}
local function cardsOf()
    local mp = BASEHOOK.mp
    local list = {}
    local m = modeOf(NETUI.lobby or {})     -- 局域网里没有武林盟主（要大厅服务器记分，12-22 用户）
    local net = m == "ranked" or m ~= "lan" and netMode() ~= "lan"
    if mp and mp.hostModes then for _, m in ipairs(NETUI.hostModes(mp, net and rkNew() and NETUI.hasRanked())) do
        if m.base then m.base = SK.nice(m.base) end
        m.title = SK.nice(m.title)
        for _, x in ipairs(m.subs or {}) do x.title, x.sub = SK.nice(x.title), x.sub and SK.nice(x.sub) end
        list[#list + 1] = m
    end end
    if net and not rkNew() and hasMode("ranked") then      -- rankclassic=1：旧的那种单独一张卡；新版盟主是 1v1 那张卡的子类（12-25）
        local at = math.min(3, #list + 1)      -- 跟在里武林后面（没装里武林 = 第 3 个）
        for i, m in ipairs(list) do if m.key == "royale" then at = i + 1 end end
        table.insert(list, at, { key = "ranked", title = T("武林盟主", "Ranked") })
    end
    return list
end
local function counts(rooms)
    local r = {}
    for _, t in ipairs(rooms) do
        local k = t.tg and (t.tg.k == "mp" or t.tg.k == "srv") and (t.tg.m or "elim") or "old"
        r[k] = r[k] or { 0, 0 }
        r[k][1], r[k][2] = r[k][1] + 1, r[k][2] + (tonumber(t.tg and t.tg.n) or 1)
    end
    return r
end
local function hostAs(m, sub)
    local mp = BASEHOOK.mp
    local n0 = (mp.cfg and mp.cfg.size) or 4
    NETUI.ready("mphost", "n=" .. n0 .. "\n", function()
        local n
        if sub and mp.hostSub then n = mp.hostSub(NETUI.subMode(m, sub), sub) else mp.setMode(m.key); n = (mp.cfg and mp.cfg.size) or 4 end
        if not n then return end
        out("图形界面：开房 %s%s", m.key, sub and ("/" .. tostring(sub.key)) or "")
        NETUI.page = "main"
        netuiCmd("mphost", "n=" .. tostring(n) .. "\n")
    end)
end
-- 房间里换进 / 换出武林盟主：先走完条款和排位登记，再关掉这间，等联机程序说已经离开了才开新的
local function reopen(e)
    local function go(fn)
        SK.reopen = { fn = fn, till = os.time() + 8 }
        netuiCmd("stop")
    end
    if e.key == "ranked" then
        NETUI.ready("mphost", NETUI.RANK_HOST, function()
            if NETUI.duelSub then NETUI.duelSub("ranked") end
            NETUI.page = "main"
            go(NETUI.rankHost)
        end)
    else
        if e.key == "duel" and NETUI.duelSub then NETUI.duelSub("duel") end
        go(function() hostAs({ key = e.key }, e.sub) end)
    end
end
local function reopenStep(lb)
    local r = SK.reopen
    if not r then return end
    if os.time() > r.till then SK.reopen = nil; netuiFlash(T("房间切换失败，请重新创建", "COULD NOT SWITCH - HOST AGAIN"))
    elseif (lb.role or "none") == "none" and not NETUI.busy then SK.reopen = nil; doit(r.fn, "重新开房") end
end
local USED = { rooms = true, host = true, join = true, rules = true, settings = true, recent = true, classic = true, rankmenu = true }
local function drawCard(x, y, w, h, key, title, desc, on, corner)
    local hov, click = K.hit(x, y, w, h)
    local c = CARD[key] or CARD.classic
    K.rect(x, y, w, h, C("0d0c0c", 0.9))
    K.img(ART .. c[1], x, y, w, h, { uv = K.cover(1, 1, w, h, c[2], 0.35), tint = on and C("ffffff") or hov and C("cfcfcf") or C("8c8c8c") })
    K.rect(x, y + h - 132, w, 132, C("080707", 0.80))
    K.rect(x, y + h - 172, w, 40, C("080707", 0.38))
    img(PIC[key] and key or "other", x + 16, y + h - 124, 46, 46, on and GOLD or PAPER)
    title = nice(title)
    local fs = K.tw(title, 29) > w - 92 and 22 or 29
    if K.tw(title, fs) > w - 84 then      -- 卡多了没选中的很窄，「武林盟主 / 1v1」一行放不下：折成两行，不截断
        for i, l in ipairs(K.wrap(title, 20, w - 84, 2)) do text(l, x + 72, y + h - 112 + (i - 1) * 24, w - 76, 20, on and GOLD or PAPER) end
    else text(title, x + 72, y + h - 100, w - 76, fs, on and GOLD or PAPER) end
    for i, l in ipairs(K.wrap(desc, 17, w - 34, 2)) do text(l, x + 18, y + h - 58 + (i - 1) * 24, w - 24, 17, C("c3beb2")) end
    if corner then K.rect(x + w - K.tw(corner, 16) - 24, y + 10, K.tw(corner, 16) + 14, 28, C("080707", 0.7)); text(corner, x, y + 24, w - 17, 16, GREEN, 2) end
    K.frame(x, y, w, h, on and LINE or hov and C("ffffff", 0.4) or HAIR, on and 3 or 1)
    return click
end
-- 12-28 用户"还是做一个完整的二级菜单界面，不作为子入口"：点「江湖百戏」「群雄混战」进整页，里面的玩法各一张大卡，选好再开房。
-- 还是 main 页（按钮用的都是主页那几行），只多记一个 SK.group = 正在看哪个入口；返回 / 手柄 B / 点「对战」页签回到上一层
local function groupOf(cards)
    for _, m in ipairs(cards) do if m.group and m.key == SK.group then return m end end
    SK.group = nil
end
local function play(v, lb)
    local cards = cardsOf()
    local mode = modeOf(lb)
    if #cards == 0 then      -- 没装多人模块：旧版 1v1，按面板行来
        heading(T("对战", "Play"), 60, 128)
        SK.list("main", v.items, 60, 160, 900, 660)
        return
    end
    local mp = BASEHOOK.mp
    if mode ~= "ranked" and SK.card == "ranked" and not SK.after and not rkNew(lb) then SK.card = nil end
    if mode == "ranked" and not SK.after then SK.card = "ranked" end
    if SK.card == "ranked" and not rkNew(lb) then SK.group = nil end
    local cur = SK.card or (mp and mp.cfg and mp.cfg.mode)
    local grp = groupOf(cards)
    if grp then
        cards, cur = {}, SK.gcard[grp.key] or (mp and mp.cfg and mp.cfg.mode)
        for i, s in ipairs(grp.subs) do cards[i] = { key = s.mode, title = s.title } end
    end
    if cur == "ranked" and rkNew(lb) then cur = "duel" end
    local sel = cards[1]
    for _, m in ipairs(cards) do if NETUI.holds(m, cur) then sel = m end end
    local _, rooms, away = UI.netuiTargets(lb)
    local cnt = mode ~= "ranked" and counts(rooms) or {}
    heading(grp and grp.title or T("选择玩法", "Choose a mode"), 60, 128)
    if grp then button(1410, 104, 130, 40, T("返回", "Back"), { act = function() SK.group = nil end, size = 20 }) end
    local gap = 16
    local big = #cards > 6 and 330 or 430      -- 七张卡：选中的收窄，没选中的才放得下四个字
    local w = (1480 - gap * (#cards - 1) - big) / math.max(1, #cards - 1)
    if #cards > 1 and w >= big then      -- 只有两三张：平分，选中的那张宽一点
        local all = 1480 - gap * (#cards - 1)
        big = math.floor(all / #cards * 1.15)
        w = (all - big) / (#cards - 1)
    end
    local x = 60
    for _, m in ipairs(cards) do
        local on = m == sel
        local cw = on and (#cards == 1 and 1480 or big) or w
        local d = DESC[m.base and "duelrk" or m.key]
        local n = cnt[m.key]
        if m.group or m.tabs then      -- 几个玩法共用的入口（12-28）：小字列出里面有什么，房间数合计
            local ts = {}
            if m.tabs then n = nil end
            for i, s in ipairs(m.subs) do
                ts[i] = s.title
                local c = cnt[s.mode]
                if c then n = { (n and n[1] or 0) + c[1], (n and n[2] or 0) + c[2] } end
            end
            if m.group then d = { table.concat(ts, " · "), table.concat(ts, " · ") } end
        end
        if m.base and cnt.ranked then local a, b = cnt.ranked, n or { 0, 0 }; n = { a[1] + b[1], a[2] + b[2] } end
        local rn = m.key == "ranked" and not rkNew(lb) and (mode == "ranked" and #rooms or #(away or {})) or 0
        local corner = m.key == "ranked" and (mode == "ranked" or rn > 0) and string.format(T("%d 间房", "Rooms %d"), rn)
                       or n and string.format(T("%d 间房 · %d 人", "Rooms %d · Players %d"), n[1], n[2]) or nil
        if corner and n and K.tw(corner, 16) > cw - 24 then corner = string.format(T("%d 间房", "Rooms %d"), n[1]) end
        if drawCard(x, 154, cw, 440, m.key, m.title, d and T(d[1], d[2]) or "", on, corner) and (not on or m.group) then
            doit(function()
                if grp then SK.gcard[grp.key] = m.key; return end
                if m.group then SK.group = m.key end
                SK.card = m.key
                if m.key == "ranked" then switch("ranked"); return end
                if SK.after and SK.after.mode == "ranked" and not NETUI.busy then SK.after, NETUI.want = nil, nil end      -- 还在等盟主：改主意了
                if modeOf(NETUI.lobby or {}) == "ranked" then switch(netMode()) end
            end, m.title)
        end
        x = x + cw + gap
    end
    -- 选中的玩法：子类 + 操作
    local y1, y2 = 616, 676
    if v.busy or SK.after then text(T("正在切换…", "Switching..."), 60, y1 + 20, 600, 21, GOLD); return end
    local sub, cx = nil, 60      -- 子类（里武林：挑战 / 六十六天 / 收集；登楼；1v1：武林盟主 / 1v1 对决）
    if sel.subs and not sel.group then
        for _, s in ipairs(sel.subs) do
            if (SK.sub[sel.key] == nil and s.last) or SK.sub[sel.key] == s.key then sub = s end
        end
        sub = sub or sel.subs[1]
        for _, s in ipairs(sel.subs) do
            cx = cx + 12 + chip(cx, y1, s.title, s == sub, { act = function()
                SK.sub[sel.key] = s.key
                if sel.base then
                    NETUI.duelSub(s.key)
                    if s.key == "ranked" and modeOf(NETUI.lobby or {}) ~= "server" then switch("server") end
                end
            end })
        end
    end
    local rank = sel.key == "ranked" or sel.base and sub.key == "ranked"
    if rank then
        -- 我的积分（12-22 用户）：数据是大厅服务器给的（rkme=），以前只在排行榜页和打完那一下的提示里有
        local nx, ny = sel.base and cx + 14 or 60, y1 + 19
        local new = rkNew(lb)
        local on = mode == "ranked" or new and lb.rkv == "1"      -- 联机程序在写积分这些
        if new then NETUI.rankUse(lb) end
        local me = on and NETUI.rankMe and NETUI.rankMe(lb) or nil
        if me then
            local s = string.format(T("我的积分 %d", "My rating %d"), me.score)
            text(s, nx, ny, 400, 27, GOLD)
            nx = nx + K.tw(s, 27) + 28
            local d = (me.title ~= "" and (me.title .. " · ") or "")
                      .. (me.rank > 0 and string.format(T("第 %d 名 · %d 胜 %d 负", "#%d · %dW %dL"), me.rank, me.w, me.l) or T("暂无排名", "Unranked"))
                      .. ((me.season or "") ~= "" and (" · " .. T("赛季 ", "Season ") .. me.season) or "")
            text(d, nx, ny, 620, 19, PAPER)
            nx = nx + K.tw(d, 19) + 36
        end
        local note, nc
        if new and (lb.srv or "") ~= "" and lb.rksup == "0" then note, nc = T("此服务器未开启武林盟主", "This server has no ranked mode"), RED
        elseif on and (lb.rkerr or "") ~= "" then note, nc = lb.rkerr, RED
        elseif me and (lb.rknote or "") ~= "" then note, nc = lb.rknote, GREEN
        elseif (new or mode == "ranked") and not me and (lb.srv or "") ~= "" then
            local key = CONSENT.MODE_KEY and CONSENT.MODE_KEY.ranked
            note, nc = key and not CONSENT.has(key) and T("同意排位条款后显示积分", "Accept the ranked terms to see your rating") or T("正在获取积分…", "Loading your rating..."), MUTE
        end
        for _, it in ipairs(v.items) do
            if not note and not it.act and not it.sep and not it.mode then note, nc = noteText(it), fromRow(it.col) or MUTE end
        end
        if note then text(K.cut(note, 19, 1540 - nx), nx, ny, 1540 - nx, 19, nc, me and 2 or nil) end      -- 有积分时靠右，不和赛季挤在一起
        local h, r, j = byId(v.items, "host"), byId(v.items, "rooms"), byId(v.items, "join")
        local ha, ra = h and h.act, r and r.act
        if new then
            ha = function() if modeOf(NETUI.lobby or {}) == "server" then NETUI.rankHost() else switch("server", NETUI.rankHost) end end
            ra = r and r.act and function() SK.filter = "ranked"; r.act() end
        end
        local xx, quick = 60, {}
        if new then NETUI.quickItems(lb, mode, rooms, quick, true) end
        for _, q in ipairs(quick) do
            if q.quick == "ranked" then
                button(xx, y2, 250, 64, T("快速开始", "Quick start"), { kind = "main", act = q.act, sub = q.canJoin and T("有可加入的房间", "Join") or T("创建新房间", "Host") })
                xx = xx + 266
            end
        end
        if h or new then button(xx, y2, 270, 64, T("创建排位房", "Host ranked"), { icon = "ranked", kind = xx == 60 and "main" or nil, act = ha, it = h, off = not ha }); xx = xx + 286 end
        if r then button(xx, y2, 230, 64, T("找房间", "Find a room"), { icon = "portal", act = ra, it = r, off = not ra }); xx = xx + 246 end
        if j then button(xx, y2, 230, 64, T("输入房间号", "Enter a code"), { icon = "scroll", act = j.act, it = j, off = not j.act }) end
    else
        local quick, tmp = {}, {}
        NETUI.quickItems(lb, mode, rooms, tmp, true)
        for _, q in ipairs(tmp) do if q.quick and q.qmode == (sel.tabs and NETUI.subMode(sel, sub) or sel.key) then quick[#quick + 1] = q end end
        if sub then
            if sub.sub then text(K.cut(sub.sub, 18, 1520 - cx), cx + 10, y1 + 19, 1530 - cx, 18, MUTE) end
        elseif not sel.group then text(T("沿用上次设置，进入房间后仍可更改", "Hosts with your last settings; you can change them inside"), 60, y1 + 19, 900, 18, MUTE) end
        local xx = 60
        local first = true
        for _, q in ipairs(quick) do      -- 快速开始放第一位（12-22 用户）：有合适的房就进，没有就按预设开
            local keep = true
            if sel.base then keep = q.quick == sub.key
            elseif sub and q.quick:find("chal", 1, true) then keep = sub.key == "chal"
            elseif sub and q.quick:find("rush", 1, true) then keep = sub.key == "rush"
            elseif sub and q.quick:find("66", 1, true) then keep = sub.key == "d66" end
            if sub and sub.key == "col" and q.quick ~= sel.key then keep = false end
            if keep then
                local ttl = #quick > 1 and q.quick:find("solo", 1, true) and T("快速 · 单人", "Quick · Solo") or q.quick:find("duo", 1, true) and T("快速 · 双人", "Quick · Duo") or T("快速开始", "Quick start")
                button(xx, y2, 250, 64, ttl, { kind = first and "main" or nil, act = q.act, sub = q.note or q.canJoin and T("有可加入的房间", "Join") or T("创建新房间", "Host") })
                xx, first = xx + 266, false
            end
        end
        if sub and sub.page then      -- 这一类有自己的页（登楼自定义：关卡列表），开房从那里开
            button(xx, y2, 270, 64, sub.pageTitle or T("打开", "Open"), { icon = sel.key, kind = "main", act = sub.page })
            xx, first = xx + 286, false
        end
        if sel.group then button(xx, y2, 270, 64, T("选择玩法", "Choose a mode"), { icon = sel.key, kind = "main", act = function() SK.group = sel.key end })
        else button(xx, y2, 270, 64, T("创建房间", "Host a room"), { icon = sel.key, kind = first and "main" or nil, act = function() hostAs(sel, sub) end }) end
        xx = xx + 286
        local r, j = byId(v.items, "rooms"), byId(v.items, "join")
        if r then button(xx, y2, 200, 64, T("找房间", "Rooms"), { icon = "portal", act = function() SK.filter = grp and grp.key or sel.key; r.act() end, it = r, off = not r.act }); xx = xx + 216 end
        if j then button(xx, y2, 220, 64, mode == "server" and T("输入房间号", "Enter a code") or T("输入地址", "Enter address"), { icon = "scroll", act = j.act, it = j, off = not j.act }) end
    end
    -- 剩下的入口：剪贴板 / 最近的地址、排行榜、扩展加的行
    local xx, y3 = 60, 764
    local rl = byId(v.items, "rules")
    local useless = rank
    if not useless and mp and mp.modeFixed then      -- 12-28 用户：里武林 / 登楼 / 躲猫猫这些自己定死规则的，通用规则用不到，不列；一组玩法要全都用不到才不列
        if sel.group then useless = #(sel.subs or {}) > 0; for _, s in ipairs(sel.subs or {}) do if not mp.modeFixed(s.mode) then useless = false end end
        else useless = mp.modeFixed(NETUI.subMode(sel, sub)) end
    end
    if rl and useless then SK.drawn[rl] = true      -- 盟主规则固定，通用规则不生效，不列（看「规则说明」）
    elseif rl then xx = xx + 12 + chip(xx, y3, T("通用对局规则", "Match rules"), false, { icon = "rules", col = rl.changed and GOLD or nil, act = rl.act }); SK.drawn[rl] = true end
    if (sel.key == "royale" or sel.key == "tower") and mp and mp.headButton then
        local okh, hb = pcall(mp.headButton, T, sel.key)
        if okh and hb and hb.act then xx = xx + 12 + chip(xx, y3, nice(hb.label), false, { icon = "ranked", act = hb.act }) end
    end
    local more = v.items
    if rank and rkNew(lb) and RANKED and RANKED.mainRows then      -- 排行榜 / 统计 / 规则说明只在盟主卡上
        more = {}
        RANKED.mainRows(lb, more, goPage, false)
        for _, it in ipairs(v.items) do more[#more + 1] = it end
    end
    for _, it in ipairs(more) do
        if it.act and not USED[it.id or ""] and not it.mode and not it.nav and not isBack(it) then
            local lbl = SK.parse(it)
            local s = K.cut(lbl.name .. (lbl.value and ("：" .. lbl.value) or ""), 19, 330)
            if xx + K.tw(s, 19) + 40 > 1540 then break end
            xx = xx + 12 + chip(xx, y3, s, SK.isSel(it), { act = it.act }); SK.drawn[it] = true
        end
    end
end

-- ---------------------------------------------------------------- 找房间
local function modeName(k, cards)
    for _, m in ipairs(cards) do
        if m.key == k then return m.base or m.title end
        for _, s in ipairs((m.group or m.tabs) and m.subs or {}) do if s.mode == k then return s.title end end
    end
    local rt = UI.ROOM_TAG and UI.ROOM_TAG[k]
    return rt and T(rt[1], rt[2]) or k == "old" and T("旧版 1v1", "Classic 1v1") or T("其他玩法", "Other")
end
function SK.roomInfo(t)
    if t.info and t.info.src == t.raw then return t.info end
    local raw = t.raw or t.label or ""
    local name, map, rest = raw:match("^(.-)%s+地图 (%S+)(.*)$")
    if not name then name, map, rest = raw:match("^(.-)%s+map (%S+)(.*)$") end
    local r = { src = raw, name = trim(name or raw), map = map, rest = trim((rest or ""):gsub("已满", ""):gsub("full", "")) }
    local P = P__.places and P__.places()
    local reg = map and P and P.regions and P.regions[map:lower()]
    r.place = reg and T(reg[1], reg[2]) or map or ""
    t.info = r
    return r
end
local function waitOf(t)      -- 12-28 房主挂着下一个玩法、自己先单人玩着：「房主登楼中」
    local N = t.tg and t.tg.w and BASEHOOK.mp and BASEHOOK.mp.NEXT
    return N and N.waitText and N.waitText(t.tg.w, T) or nil
end
local function rooms(v, lb)
    local cards = cardsOf()
    local mode = modeOf(lb)
    local _, all, away = UI.netuiTargets(lb)
    if mode ~= "ranked" and hasMode("ranked") then       -- 盟主房接在普通房后面；满的一起沉底
        local open, shut = {}, {}
        for _, from in ipairs({ all, away or {} }) do for _, t in ipairs(from) do local to = UI.roomOpen(t) and open or shut; to[#to + 1] = t end end
        for _, t in ipairs(shut) do open[#open + 1] = t end
        all = open
    end
    local x = 60
    -- 武林盟主的房只有切到那种方式联机程序才去要（和普通房分两份列表）：也放一个筛选，点了换方式再开列表。
    -- 以前这里没有入口，在"找房间"里怎么筛都看不到别人开的排位房（12-22 用户）
    local inGroup = {}
    local fl, onKey = { { "all", T("全部", "All") } }, mode == "ranked" and "ranked" or SK.filter
    for _, m in ipairs(cards) do
        if m.base then fl[#fl + 1] = { "ranked", m.subs[1].title } end      -- 找房间照旧分开筛：排位和不计分的不是一回事
        fl[#fl + 1] = { m.key, m.base or m.title }
        if (m.group or m.tabs) and m.key == SK.filter then for _, s in ipairs(m.subs) do inGroup[s.mode] = true end end      -- 按入口筛，每间房照旧写具体玩法
    end
    local ow = K.tw(T("仅看可加入", "Joinable only"), 19) + 34
    local full, fs = 60, 19
    for _, f in ipairs(fl) do full = full + K.tw(f[2], 19) + 74 end
    local icons = full < 1020 - ow                 -- 放不下（英文）：先去图标，还不够再缩字
    if not icons then full = full - 30 * #fl; if full >= 1020 - ow then fs = 16 end end
    for _, f in ipairs(fl) do
        x = x + 10 + chip(x, 108, f[2], onKey == f[1], { size = fs, icon = icons and f[1] ~= "all" and PIC[f[1]] and f[1] or nil, act = function()
            if f[1] == "ranked" and not rkNew() then
                if mode ~= "ranked" then switch("ranked", function() SK.card = "ranked"; NETUI.openRooms() end) end
            else
                SK.filter = f[1]
                if mode == "ranked" then SK.card = nil; switch(netMode(), function() NETUI.openRooms() end) end
            end
        end })
    end
    for _, it in ipairs(v.items) do
        if it.nav == "head" and it.act then
            local hw = K.tw(nice(it.label), 19) + 34 + 30
            if x + hw + 20 + ow < 1020 then chip(1020 - ow - 12 - hw, 108, nice(it.label), false, { icon = "ranked", act = it.act }) end
            break
        end
    end
    chip(1020 - ow, 108, T("仅看可加入", "Joinable only"), SK.openOnly, { act = function() SK.openOnly = not SK.openOnly end })
    local list = {}
    for _, t in ipairs(all) do
        local k = t.tg and (t.tg.k == "mp" or t.tg.k == "srv") and (t.tg.m or "elim") or "old"
        if mode == "ranked" or t.tg and t.tg.rk == "1" then k = "ranked" end
        if (mode == "ranked" or SK.filter == "all" or SK.filter == k or inGroup[k]) and (not SK.openOnly or UI.roomOpen(t)) then list[#list + 1] = { t = t, k = k } end
    end
    box(60, 160, 960, 660)
    local cur
    for _, e in ipairs(list) do if e.t.target == SK.room then cur = e end end
    cur = cur or list[1]
    SK.room, SK.roomList = cur and cur.t.target, list
    local H, vis = 72, 9
    local first = math.max(0, math.min(SK.scroll.rooms or 0, #list - vis))
    if K.over(60, 160, 960, 660) and K.wheel ~= 0 then first = math.max(0, math.min(first + (K.wheel > 0 and 1 or -1), #list - vis)); K.wheel = 0 end
    SK.scroll.rooms = first
    if #list > vis and K.area then K.area(60, 160, 960, 660, first > 0, first < #list - vis) end
    if #list == 0 then
        img("portal", 490, 380, 100, 100, DIM)
        text(#all > 0 and T("没有符合筛选的房间", "No rooms match the filter") or noteText({ label = NETUI.noRooms(lb, mode, now()) }), 60, 520, 960, 22, MUTE, 1)
        if #all > 0 then
            button(400, 556, 280, 48, string.format(T("查看全部 %d 间", "Show all %d"), #all), { size = 20, act = function() SK.filter, SK.openOnly = "all", false end })
        end
    end
    for i = 1, math.min(vis, #list - first) do
        local e = list[first + i]
        local t, y = e.t, 166 + (i - 1) * H
        local r = SK.roomInfo(t)
        local on = e == cur
        local hov, click = K.hit(66, y, 948, H - 4)
        if on then K.rect(66, y, 948, H - 4, SEL); K.rect(66, y, 3, H - 4, LINE) elseif hov then K.rect(66, y, 948, H - 4, HOVER) end
        img(PIC[e.k] and e.k or e.k == "old" and "classic" or "other", 82, y + 11, 46, 46, on and GOLD or PAPER)
        text(K.cut(r.name, 22, 480), 146, y + 22, 490, 22, PAPER)
        text(K.cut(modeName(e.k, cards) .. (r.place ~= "" and (" · " .. r.place) or ""), 17, 480), 146, y + 49, 490, 17, MUTE)
        local n, mx = tonumber(t.tg and t.tg.n), tonumber(t.tg and t.tg.max)
        if n and mx then dots(650, y + 34, n, mx) end
        local live = t.tg and (t.tg.st == "fight" or t.tg.st == "cd")
        local st, sc
        if t.kind == "nohost" then st, sc = T("未创建房间", "Not hosting"), DIM
        elseif t.kind == "watch" or t.kind == "watchf" then st, sc = T("已满，可观战", "Full, can watch"), MUTE
        elseif not UI.roomOpen(t) then st, sc = (live and t.kind ~= "full" and not (n and mx and n >= mx)) and T("对局中", "In match") or T("已满", "Full"), RED
        elseif live then st, sc = T("对局中，可加入", "In match, open"), GOLD
        else st, sc = T("可加入", "Open"), GREEN end
        local wt = waitOf(t)
        text(st, 800, y + (wt and 22 or 34), 200, 19, sc, 2)
        if wt then text(K.cut(wt, 16, 200), 800, y + 48, 200, 16, GOLD, 2) end
        if click then
            if on and SK.roomAt and os.clock() - SK.roomAt < 0.5 then local a = SK.joinAct(e); if a then doit(a, "双击进房") end end
            SK.room, SK.roomAt = t.target, os.clock()
            if SK.join and SK.join.target ~= t.target then SK.join = nil end
        end
    end
    if #list > vis then local th = 648 * vis / #list; K.rect(1014, 166 + (648 - th) * first / (#list - vis), 4, th, LINE) end
    -- 右边：选中的房间
    box(1044, 108, 496, 712)
    if cur then
        local t, r = cur.t, SK.roomInfo(cur.t)
        K.img(mapPic(r.map), 1045, 109, 494, 250, { uv = K.cover(560, 284, 494, 250) })
        K.rect(1045, 309, 494, 50, C("080707", 0.6))
        text(r.place ~= "" and r.place or "?", 1064, 334, 460, 22, PAPER)
        for i, l in ipairs(K.wrap(r.name, 27, 450, 2)) do text(l, 1064, 392 + (i - 1) * 34, 460, 27, PAPER) end
        img(PIC[cur.k] and cur.k or "other", 1064, 452, 34, 34, GOLD)
        text(modeName(cur.k, cards), 1108, 470, 300, 21, GOLD)
        local d = DESC[cur.k]
        if d then text(T(d[1], d[2]), 1064, 510, 460, 18, MUTE) end
        local n, mx = tonumber(t.tg and t.tg.n), tonumber(t.tg and t.tg.max)
        local y = 548
        local function line(a, b) if b and b ~= "" then text(a, 1064, y, 150, 18, MUTE); text(K.cut(b, 19, 310), 1210, y, 310, 19, PAPER); y = y + 32 end end
        if n and mx then line(T("人数", "Players"), n .. " / " .. mx .. ((tonumber(t.tg.ai) or 0) > 0 and ("  + AI " .. t.tg.ai) or "")) end
        if t.tg and t.tg.m ~= "duel" and (t.tg.tm == "1" or t.tg.tm == "3") then line(T("分队", "Teams"), t.tg.tm == "3" and T("三队", "Three") or T("两队", "Two")) end
        line(T("房间号", "Code"), r.rest)
        line(T("当前", "Now"), waitOf(t))
        local open = UI.roomOpen(t)
        local rkd = cur.k == "ranked" and not rkNew(lb)
        local canWatch = not rkd and (t.kind == "watch" or t.kind == "watchf" or open)
        button(1064, 736, 222, 64, SK.join and T("正在进入…", "Joining...") or T("参战", "Join"), { kind = "main", off = not open or v.busy or SK.join ~= nil, act = function()
            if rkd and mode ~= "ranked" then SK.joinRanked(t); return end
            NETUI.roomWatch = false; if (NETUI.lobby or {}).specnoq == "1" then netuiCmd("specq", "on=1\n") end; UI.joinItem(t, true).act() end })
        button(1298, 736, 222, 64, T("仅观战", "Watch"), { off = not canWatch or v.busy, act = function()
            NETUI.roomWatch = true
            netuiCmd("specq", "on=0\n")
            local it = UI.joinItem(t, true)
            if it.act then it.act() end
        end })
        if open and mode ~= "lan" then text(T("进入房间后自动传送至房主所在地图", "You are taken to the host's map automatically"), 1064, 712, 460, 16, DIM) end
    end
end

-- ---------------------------------------------------------------- 本房间
local RUSED = { copy = true, copy4 = true, copy6 = true, stop = true, rules = true, settings = true, members = true, ready = true, mode = true, watch = true, chat = true, tp = true, forfeit = true, srvup = true, modepick = true, waitplay = true, waitplay2 = true, waitplay3 = true, waitplay4 = true, waitplay5 = true,
                roomhead = true }      -- 12-28 用户「这句话没用」：我是几号、几个人、打到哪了、房主是谁，席位卡上都有；旧文字面板照旧写
local RULECHIPS = { { "bal", "balance" }, { "dm", "combat" }, { "accn", "accessory" }, { "med", "medicine" }, { "wpnban", "weapon" }, { "edgeban", "phantom" }, { "accban", "accessory" } }
function SK.myWeapon() local w = WBAN and WBAN.mine and WBAN.mine(); return w and w[1] or nil end      -- 我手上的主武器（和状态包 wpn= 同一份，自带缓存）
local function seat(x, y, w, h, m)
    K.rect(x, y, w, h, C("0f0e0e", 0.85))
    img("hun", x + w / 2 - 42, y + 16, 84, 84, m.watch and DIM or PAPER)
    local nm = m.me and T("你", "You") or K.cut(m.ai and tostring(m.name):gsub("^%[AI%]%s*", "") or m.name, 20, w - 14)
    text(nm, x + 5, y + 122, w - 10, 20, m.me and GOLD or PAPER, 1)
    local tag = m.host and T("房主", "Host") or m.ai and "AI" or nil
    if m.team then tag = (tag and (tag .. " · ") or "") .. string.format(T("%d 队", "Team %d"), m.team) end
    if m.w then tag = (tag and (tag .. " · ") or "") .. string.format(T("%d 胜 %d 负", "%dW %dL"), m.w, m.l or 0) end
    if tag then text(tag, x + 5, y + 148, w - 10, 16, MUTE, 1) end
    if m.note then text(K.cut(m.note, 18, w - 20), x + 5, y + 176, w - 10, 18, GOLD, 1) end
    local id = m.wpn and tostring(m.wpn):match("[%w_]+") or m.me and SK.myWeapon and SK.myWeapon() or nil
    local p = id and gearPic("weapon", id)
    if p then K.img(p, x + w - 46, y + 6, 40, 40) end
    local s, c
    if m.watch then s, c = T("观战", "Watching"), DIM
    elseif m.ready == true then s, c = T("已准备", "Ready"), GREEN
    elseif m.ready == false then s, c = T("未准备", "Not ready"), RED
    elseif m.fighter then s, c = T("在场", "Fighting"), GOLD
    elseif not m.here then s, c = T("位于其他地图", "Elsewhere"), MUTE
    else s, c = T("在房间里", "In the room"), MUTE end
    if m.ver then s, c = "v" .. m.ver .. T(" 版本不同", " differs"), GOLD end
    K.rect(x, y + h - 34, w, 34, C("ffffff", 0.05))
    text(s, x + 4, y + h - 17, w - 8, 17, c, 1)
    K.frame(x, y, w, h, m.me and LINE or HAIR)
end
-- 两个人的房间（武林盟主 / 旧版 1v1）不走多人模块，成员从对局状态里拼：我 + 对手（12-22 用户"怎么显示第二个人"）
function SK.duo(lb)
    local on = lb.connected == "1"
    local rk = lb.rk == "1" and NETUI.rankMe and NETUI.rankMe(lb) or nil
    local me = { me = true, name = lb.name or "", host = lb.role == "host", here = true, watch = lb.role == "spec", ready = nil }
    if on and not me.watch then me.ready = MATCH.ready == true end
    if rk then
        me.note = (rk.title ~= "" and rk.title .. "  " or "") .. string.format(T("%d 分", "%d pts"), rk.score) .. (rk.rank > 0 and string.format(T("  第 %d 名", "  #%d"), rk.rank) or "")
        me.w, me.l = rk.w, rk.l
    end
    if not on then return { me } end
    local wl = WBAN.rl and WBAN.rl.wpnban
    local op = { name = (lb.peername or "") ~= "" and lb.peername or T("对手", "Opponent"), host = not me.host, here = true, wpn = wl and wl[1] or nil }
    if not me.watch then op.ready = (NET.rrdy or 0) == 1 end
    if NET.rav and NET.rav ~= "" and NET.rav ~= VERSION then op.ver = NET.rav end
    return me.host and { me, op } or { op, me }
end
local function room(v, lb)
    local mp = BASEHOOK.mp
    local items = v.items
    local ms = mp and mp.guiMembers and mp.guiMembers()
    local duo = not ms and SK.duo(lb) or nil
    local title = duo and (lb.rk == "1" and T("武林盟主", "Ranked") or T("旧版 1v1", "Classic 1v1")) or mp.roomModeTitle and mp.roomModeTitle(T) or T("房间", "Room")
    local sub = lb.role == "host" and T("你是房主", "You are the host") or (lb.peername or "") ~= "" and lb.peername or ""
    local tk = ms and mp.teamCount and mp.viewTeams and mp.roomMode and mp.roomMode() ~= "duel" and mp.teamCount(mp.viewTeams()) or 0
    if tk > 0 then sub = (sub ~= "" and sub .. "  ·  " or "") .. (tk == 3 and T("三队", "Three teams") or T("两队", "Two teams")) end
    -- 12-29 用户「大玩法的切换放到标题这里，点一下出个菜单选」：房主没在打的时候标题就是玩法菜单
    local wn = ms and mp.NEXT and mp.NEXT.guiNote and mp.NEXT.guiNote(T, nice)
    if wn then sub = (sub ~= "" and sub .. "  ·  " or "") .. wn.playing end
    local mm = ms and NETUI.modeMenu(mp, lb)
    if mm then
        local s = mm.cur and SK.modeName(mm.cur) or nice(mm.title)
        local w = K.tw(s, 26) + 62
        local hov, click = K.hit(52, 104, w, 46)
        local open = SK.pop == "mode"
        K.rect(52, 104, w, 46, hov and HOVER or C("0f0e0e", 0.85))
        K.frame(52, 104, w, 46, (hov or open) and LINE or HAIR)
        text(s, 66, 128, w, 26, hov and GOLD or PAPER)
        local ax, c = 52 + w - 24, hov and GOLD or MUTE
        for i = 0, 6 do K.rect(ax - 7 + i, 124 + i, 14 - i * 2, 1.4, c) end      -- 向下的小三角
        if sub ~= "" then text(sub, 52 + w + 16, 131, 900, 18, MUTE) end
        if click then SK.pop = "mode" end
    else heading(title, 60, 128, sub) end
    -- 席位
    if ms then
        local max = math.max(#ms, tonumber(lb.role == "host" and mp.cfg and mp.cfg.size or lb.role ~= "host" and mp.hostSize) or 0)
        max = math.min(max, 12)
        local cols = max > 5 and 6 or 5
        local w, h, gap = (cols == 6) and 160 or 194, max > 6 and 212 or 236, 12
        local two = max > cols
        for i = 1, max do
            local cx, cy = 60 + ((i - 1) % cols) * (w + gap), 156 + math.floor((i - 1) / cols) * (h + gap)
            if ms[i] then seat(cx, cy, w, h, ms[i])
            else K.rect(cx, cy, w, h, C("0f0e0e", 0.4)); K.frame(cx, cy, w, h, HAIR); img("add", cx + w / 2 - 30, cy + h / 2 - 44, 60, 60, DIM); text(T("空位", "Open"), cx, cy + h / 2 + 34, w, 17, DIM, 1) end
        end
        SK.seatY = 156 + (two and 2 or 1) * (h + gap)
        local mb = byId(items, "members")
        if mb and mb.act then
            local r = SK.parse(mb)
            button(60 + cols * (w + gap) - gap - 230, 106, 230, 40, (r.name:find("选队", 1, true) or r.name:find("TEAMS", 1, true)) and T("选队 / 成员管理", "Teams / members") or T("成员管理", "Members"), { size = 18, act = mb.act, it = mb })
        end
    else
        local w, h = 450, 236
        for i = 1, 2 do
            local cx = 60 + (i - 1) * (w + 120)
            if duo[i] then seat(cx, 156, w, h, duo[i])
            else
                K.rect(cx, 156, w, h, C("0f0e0e", 0.4)); K.frame(cx, 156, w, h, HAIR); img("add", cx + w / 2 - 30, 220, 60, 60, DIM)
                text(T("等待对手加入", "Waiting for an opponent"), cx, 306, w, 20, MUTE, 1)
            end
        end
        text("VS", 510, 274, 120, 40, duo[2] and GOLD or DIM, 1)
        SK.seatY = 156 + h + 12
        -- 连接中 / 上一局结果 / 错误这些说明行：放在席位下面
        for _, it in ipairs(items) do
            if not it.act and not it.sep and not it.mode and not RUSED[it.id or ""] and SK.seatY < 470 then
                local s = trim(noteText(it))
                if s ~= "" then text(K.cut(s, 18, 1010), 60, SK.seatY + 12, 1020, 18, fromRow(it.col) or MUTE); SK.seatY = SK.seatY + 28 end
            end
        end
    end
    -- 规则
    local y = SK.seatY + 24
    if y < 640 then
        local md, rl = byId(items, "mode"), byId(items, "rules")
        local fx = mp and mp.fixedRuleTitle and mp.fixedRuleTitle() or NET.locked and NET.locked()      -- 规则固定（玩法定死的 / 武林盟主）：通用规则改了也没用，不列
        if md and md.act or not fx then heading(T("本局规则", "Rules"), 60, y, not fx and T("金色为已更改项", "Gold = changed from default") or nil) end
        y = y + 26
        local x = 60
        if md and md.act then x = x + 10 + chip(x, y, T("玩法设置", "Mode settings"), true, { act = md.act }); SK.drawn[md] = true end
        if rl and fx then SK.drawn[rl] = true
        elseif rl and rl.act then x = x + 10 + chip(x, y, T("通用规则", "Match rules"), true, { act = rl.act }); SK.drawn[rl] = true end
        if not fx then
            if not SK.chipAt or now() - SK.chipAt > 0.5 or now() < SK.chipAt or SK.chipZh ~= LANG.zh then
                SK.chipAt, SK.chipZh, SK.chips = now(), LANG.zh, {}
                for _, k in ipairs(RULECHIPS) do
                    local ok, it = pcall(NETUI.roomItem, k[1], lb)
                    if ok and it then local r = SK.parse({ label = it.label, act = function() end }); local val = trim(((r.value or ""):gsub("（.*$", ""):gsub("%(.*$", ""):gsub("%s*>%s*$", ""))); SK.chips[#SK.chips + 1] = { k[1], k[2], r.name .. "  " .. val, it.changed } end
                end
            end
            for _, c in ipairs(SK.chips) do
                local s = K.cut(c[3], 18, 250)
                local cw = K.tw(s, 18) + 64
                if x + cw > 1090 then x, y = 60, y + 46 end
                if y > 690 then break end
                x = x + 10 + chip(x, y, s, false, { icon = c[2], size = 18, col = c[4] and GOLD or PAPER, act = function()
                    NETUI.page, NETUI.sel = (c[1] == "wpnban" or c[1] == "edgeban" or c[1] == "accban") and c[1] or "room", 1
                end })
            end
        end
    end
    -- 右栏：房间号 / 复制 / 其余
    box(1110, 108, 430, 640)
    local yy = 136
    local code = (lb.room or "") ~= "" and lb.room or nil
    text(code and T("房间号", "Room code") or T("房间地址", "Address"), 1132, yy, 200, 18, MUTE)
    local addr = code or (lb.mphostaddr or "") ~= "" and lb.mphostaddr or lb.role == "host" and lb.myaddr or lb.peer or ""
    text(K.cut(addr, code and 42 or 22, 390), 1132, yy + 42, 390, code and 42 or 22, GOLD)
    yy = yy + 82
    local cp = byId(items, "copy")
    if cp then
        button(1132, yy, 386, 50, T("复制邀请", "Copy for a friend"), { icon = "scroll", act = cp.act, it = cp, size = 20 })
        yy = yy + 58
        local n = 0
        for _, id in ipairs({ "copy4", "copy6" }) do
            local it = byId(items, id)
            if it then button(1132 + n * 197, yy, 189, 40, id == "copy4" and T("复制 IPv4", "Copy IPv4") or T("复制 IPv6", "Copy IPv6"), { act = it.act, it = it, size = 17 }); n = n + 1 end
        end
        if n > 0 then yy = yy + 48 end
    end
    if lb.connected == "1" and lb.role ~= "host" and UI.pingMs then
        local ms_ = UI.pingMs()
        if ms_ and ms_ >= 0 then text(T("延迟", "Ping"), 1132, yy + 16, 100, 18, MUTE); text(string.format("%d ms", ms_), 1132, yy + 16, 386, 20, ms_ < 80 and GREEN or ms_ < 160 and GOLD or RED, 2); yy = yy + 40 end
    end
    if ONLINE and ONLINE.PAGE_INV and ms then      -- 盟主 / 旧版 1v1 的房不能邀请
        button(1132, yy, 386, 46, T("邀请附近玩家", "Invite people nearby"), { icon = "person", size = 19, act = function() ONLINE.openPage(); NETUI.page, NETUI.sel = ONLINE.PAGE_INV, 1 end })
        yy = yy + 56
    end
    local wps = {}      -- 等人时玩：一行最多三个
    for i = 1, 6 do wps[i] = byId(items, "waitplay" .. (i > 1 and i or "")) end
    if #wps > 0 then
        local wt = T("等人时玩", "Play while waiting")
        text(wt, 1132, yy + 10, 386, 18, MUTE)
        local tip = lb.role == "host" and T("房间保留，其他玩家仍可加入", "Room stays open to others") or T("不会退出当前房间", "You stay in this room")
        text(tip, 1132, yy + 11, 386, T(16, 15), PAPER, 2)      -- 12-29 用户：说明去玩这些房间还在
        yy = yy + 28
        local cols = #wps == 4 and 2 or math.min(#wps, 3)
        local bw = (386 - (cols - 1) * 8) / cols
        for i, p in ipairs(wps) do
            local x = 1132 + ((i - 1) % cols) * (bw + 8)
            if i > 1 and (i - 1) % cols == 0 then yy = yy + 52 end
            button(x, yy, bw, 46, nice(p.short or p.label), { act = p.act, it = p, size = T(18, 16) })
            if p.on then K.frame(x, yy, bw, 46, GOLD, 2) end
        end
        yy = yy + 56
    end
    local rest = {}
    for _, it in ipairs(items) do
        local id = it.id or ""
        if id == "watch" or id == "tp" or id == "chat" or (not RUSED[id] and (ms or it.act) and not it.sep and not it.mode) then rest[#rest + 1] = it end
    end
    SK.list("roomrest", rest, 1126, yy + 4, 402, 736 - yy)
    -- 底：准备 / 离开
    local rd, st, ff = byId(items, "ready"), byId(items, "stop"), byId(items, "forfeit")
    if rd and rd.act then
        local r = trim(flat(rd.label)):gsub("（.*$", ""):gsub("%(.*$", "")
        local mine = mp and mp.RDY and mp.RDY.isMine and mp.RDY.isMine()
        if wn and not mine then r = wn.start end
        button(60, 758, 330, 72, r, { kind = "main", key = "F1", act = rd.act, it = rd, size = 28 })
        local k, a, b
        if wn then text(wn.note, 412, 794, 640, 19, MUTE)
        elseif mp and mp.RDY and mp.RDY.progress then k, a, b = mp.RDY.progress() end
        local short = k == "s" and mp.teamShortText and mp.teamShortText(T)      -- 分三队、人不够
        text(short or k == "s" and string.format(T("已准备 %d / %d，全员准备后开局", "%d / %d ready; starts when everyone is"), a, b) or "", 412, 794, 640, 19, MUTE)
    elseif ff and ff.act then button(60, 758, 330, 72, T("弃权", "Give up"), { kind = "bad", key = "F1 x2", act = ff.act, it = ff, size = 26 })
    elseif duo and duo[2] and lb.role ~= "spec" and P__.f1 then
        local rdy = MATCH.ready == true
        button(60, 758, 330, 72, rdy and T("取消准备", "Cancel ready") or T("准备", "Ready"), { kind = "main", key = "F1", act = P__.f1, size = 28 })
        text(rdy and (NET.rrdy or 0) ~= 1 and T("等待对手准备", "Waiting for your opponent") or T("双方准备后开局", "Starts when both are ready"), 412, 794, 640, 19, MUTE)
    elseif duo then text(T("等待对手加入 · 可将房间号发给好友", "Waiting for an opponent. Share the code or wait for someone from the list"), 60, 794, 1000, 20, MUTE)
    else text(T("等待开局", "Waiting to start"), 60, 794, 900, 20, MUTE) end
    local up = byId(items, "srvup")
    if up then button(800, 764, 474, 60, SK.parse(up).name, { act = up.act, it = up, size = 20 }) end
    if st then button(1290, 764, 250, 60, T("离开房间", "Leave the room"), { kind = "bad", act = st.act, it = st, off = not st.act }) end
end

-- ---------------------------------------------------------------- 通用规则
local CATPIC = { "balance", "match", "combat", "res", "spec", "other" }
local BANTAB = { { "wpnban", "weapon", "武器", "Weapons" }, { "edgeban", "phantom", "影之武装", "Phantom edges" }, { "accban", "accessory", "饰品", "Accessories" } }
local function sideNav(list, x, y, w)
    for _, n in ipairs(list) do
        local hov, click = K.hit(x, y, w, 52)
        if n.on then K.img(PIC.brush, x - 30, y - 14, w + 60, 80) elseif hov then K.rect(x, y, w, 52, HOVER) end
        if n.icon then img(n.icon, x + 16, y + 11, 30, 30, n.on and INK or n.changed and GOLD or hov and PAPER or MUTE) end
        text(K.cut(n.label, 22, w - 64), x + 58, y + 26, w - 60, 22, n.on and INK or n.changed and GOLD or hov and PAPER or MUTE)
        if n.it then SK.drawn[n.it] = true; if SK.isSel(n.it) then K.frame(x, y, w, 52, LINE, 2) end end
        if click and not n.on then doit(n.act, n.label) end
        y = y + 58
    end
    return y
end
local function rulesPage(v, lb)
    local notes, nav, rows, tail, cur = {}, {}, {}, {}, nil
    for _, it in ipairs(v.items) do
        local s = it.label or ""
        local open, nm = s:match("^%[([%+%-])%]%s*(.*)$")
        if open then
            cur = open == "-"
            local name = nm:gsub("（.*", ""):gsub(" %(.*", "")
            nav[#nav + 1] = { label = nice(name), on = cur, act = it.act, it = it, changed = it.changed, icon = CATPIC[#nav + 1] or "other" }
        elseif cur and s:match("^      ") then rows[#rows + 1] = it
        elseif #nav == 0 then notes[#notes + 1] = it
        elseif not isBack(it) then tail[#tail + 1] = it end
    end
    local any = false
    for _, n in ipairs(nav) do if n.on then any = true end end
    if not any and nav[1] and nav[1].act and SK.ruleOpen ~= v.items then doit(nav[1].act, "展开第一类") end      -- 新界面总有一类是展开的
    heading(T("通用对局规则", "Match rules"), 60, 128, T("下一局生效；金色为已更改项", "Applies from the next match; gold = changed"))
    local y = sideNav(nav, 60, 168, 270)
    y = y + 16
    for _, it in ipairs(tail) do
        if it.act and y < 720 then button(60, y, 270, 46, SK.parse(it).name, { act = it.act, it = it, size = 18 }); y = y + 54 end
    end
    backBtn(v, 60, 776)
    box(360, 160, 1180, 660)
    local yy = 176
    if #notes > 0 then yy = yy + SK.list("rulenotes", notes, 380, yy, 1140, 90) end
    SK.list("rulerows", rows, 380, yy, 1140, 804 - yy)
end
local function banPage(v)
    local page = NETUI.page
    heading(T("禁用装备", "Banned gear"), 60, 128, T("点击图标切换；划去者禁用", "Click to toggle; crossed-out gear is not allowed"))
    local nav = {}
    for _, b in ipairs(BANTAB) do nav[#nav + 1] = { label = T(b[3], b[4]), icon = b[2], on = b[1] == page, act = goPage(b[1]) } end
    local y = sideNav(nav, 60, 168, 270)
    local n, foot = 0, {}
    for _, it in ipairs(v.items) do
        if it.icon and it.on then n = n + 1 end
        local s = it.label or ""
        if not it.icon and it.act and not isBack(it) and not s:match("^下一页") and not s:match("^NEXT PAGE") then foot[#foot + 1] = it end
    end
    text(string.format(T("已禁用 %d 件", "%d banned"), n), 76, y + 30, 260, 22, GOLD)
    if v.items[1] and not v.items[1].act then for i, l in ipairs(K.wrap(noteText(v.items[1]), 17, 252, 4)) do text(l, 76, y + 62 + i * 24, 270, 17, MUTE) end end
    for i, it in ipairs(foot) do button(60, y + 200 + (i - 1) * 56, 270, 46, T("恢复默认", "Reset"), { act = it.act, it = it, size = 19 }) end
    backBtn(v, 60, 776)
    box(360, 160, 1180, 660)
    SK.grid("ban" .. page, v.items, 376, 174, 1152, 634, 132)
end

-- ---------------------------------------------------------------- 练功
local function train(v, lb)
    local lv = tonumber(lb.ailevel) or 1
    local running = lb.mode == "ai" and (lb.role or "none") ~= "none"
    local dummy = lv == 3
    heading(T("选择对手", "Opponent"), 60, 128, running and T("正在练功", "Training now") or nil)
    local function level(n) return function() netuiCmd("ailevel", "level=" .. n .. "\n") end end
    if drawCard(60, 154, 260, 330, "dummy", T("木桩", "Dummy"), T("静立不动，测试伤害", "Never hits back; measures damage"), dummy) and not dummy then doit(level(3), "木桩") end
    if drawCard(336, 154, 260, 330, "ai", T("AI 陪练", "AI rival"), T("以与你相同的属性应战", "Fights back with your own stats"), not dummy) and dummy then doit(level(SK.aiLv or 1), "AI 陪练") end
    if not dummy then
        SK.aiLv = lv
        text(T("难度", "Level"), 60, 520, 80, 20, MUTE)
        local x = 130
        for i, n in ipairs({ 0, 1, 2, 4, 5 }) do
            local _, c = chip(x, 501, tostring(i), n == lv, { act = level(n) })
            x = x + 62
        end
    else text(T("行为、生命与装备在右侧调整", "Set its behavior, health and gear on the right"), 60, 520, 540, 18, MUTE) end
    local st = byId(v.items, "aistart") or byId(v.items, "aistop")
    if st then button(60, 560, 536, 70, running and T("结束练功", "End training") or T("开始练功", "Start training"), { kind = running and "bad" or "main", icon = not running and "ai" or nil, act = st.act, it = st, off = not st.act, size = 27 }) end
    local ds = byId(v.items, "dstat")
    if ds then button(60, 644, 536, 50, T("招式伤害统计", "Damage per move"), { icon = "news", act = ds.act, it = ds, off = not ds.act, size = 20 }) end
    if running then text(T("按 F1 开战", "Press F1 to fight"), 60, 724, 536, 20, GOLD, 1) end
    box(620, 108, 920, 712)
    local list = borrow("training", lb) or {}
    local rows, more = {}, { train = true, dstat = true, aistart = true, aistop = true, rules = true, settings = true }
    for i, it in ipairs(list) do if i > 1 then rows[#rows + 1] = it end end      -- 第 1 行 = 行为状态，左边的卡片就是
    rows[#rows + 1] = { label = "", sep = true }
    for _, it in ipairs(v.items) do if not more[it.id or ""] and not it.mode and it.act then rows[#rows + 1] = it end end
    local rl = byId(v.items, "rules")
    if rl then rows[#rows + 1] = rl end
    SK.items = rows
    SK.list("train", rows, 640, 124, 884, 682)
end

-- ---------------------------------------------------------------- 江湖
local function folk(v, lb)
    local cols = {}
    if ONLINE and ONLINE.PAGE then
        if ONLINE.ensurePage then pcall(ONLINE.ensurePage) end
        cols[#cols + 1] = { T("附近", "Nearby"), "hun", borrow(ONLINE.PAGE, lb), T("地图上邻近的玩家", "Players near you on the game map") }
    end
    if NETUI.hasBridge() then cols[#cols + 1] = { T("好友", "Friends"), "person", borrow("bfriends", lb), T("可直接加入好友的房间", "Join friends who are hosting") } end
    cols[#cols + 1] = { T("最近同行", "Recent"), "scroll", borrow("recent", lb), T("最近联机的玩家", "People you played with") }
    local w = (1480 - (#cols - 1) * 18) / #cols
    for i, c in ipairs(cols) do
        local x = 60 + (i - 1) * (w + 18)
        box(x, 108, w, 712)
        img(c[2], x + 18, 124, 42, 42, GOLD)
        text(c[1], x + 72, 138, w - 80, 24, PAPER)
        text(K.cut(c[4], 16, w - 84), x + 72, 163, w - 80, 16, MUTE)
        local y = 190
        local near = c[2] == "hun"
        -- 收到的邀请：单独一张卡，加入 / 拒绝就在上面
        for n, inv in ipairs(near and ONLINE.invites or {}) do
            if n > 3 then break end
            K.rect(x + 14, y, w - 28, 112, C("d8b46a", 0.10)); K.frame(x + 14, y, w - 28, 112, LINE)
            text(K.cut(string.format(T("%s 邀请你同行", "%s invites you"), inv.name), 21, w - 60), x + 30, y + 24, w - 60, 21, GOLD)
            local left = math.max(0, math.floor((ONLINE.INV_KEEP or 0) - (now() - (inv.at or 0))))
            text(string.format(T("房间 %s", "Room %s"), inv.room), x + 30, y + 80, 170, 18, PAPER)
            text(string.format(T("剩 %d:%02d", "%d:%02d left"), math.floor(left / 60), left % 60), x + 30, y + 52, 170, 16, MUTE)
            button(x + w - 262, y + 56, 124, 44, T("加入", "Join"), { kind = "main", size = 20, act = function() ONLINE.accept(inv) end })
            button(x + w - 128, y + 56, 100, 44, T("拒绝", "Decline"), { size = 18, act = function() ONLINE.dropInvite(inv) end })
            y = y + 124
        end
        local used = SK.list("folk" .. i, c[3] or { { label = T("（离开房间后可查看）", "(AVAILABLE OUTSIDE A ROOM)") } }, x + 14, y, w - 24, 806 - y,
            { skip = function(it) return it.id == "inv" or it.id == "invno" or (it.label or ""):find("^桥接好友请前往") or (it.label or ""):find("^BRIDGE FRIENDS HAVE") end })
        -- 附近有谁，直接列名字
        if near and ONLINE.on and ONLINE.nearList then
            y = y + used + 14
            for _, g in ipairs(ONLINE.nearList()) do
                if y > 780 then break end
                img("hun", x + 28, y, 30, 30, MUTE)
                text(K.cut((g.nm or "") ~= "" and g.nm or "#" .. tostring(g.id), 19, w - 220), x + 70, y + 15, w - 220, 19, PAPER)
                text((g.inRoom and T("房间中  ", "In a room  ") or "") .. (g.dist and string.format(T("%d 米", "%d m"), math.floor(g.dist / 100)) or ""), x + w - 190, y + 15, 160, 17, MUTE, 2)
                y = y + 38
            end
        end
    end
end

-- ---------------------------------------------------------------- 设置
local NAVID = { s_net = true, s_ui = true, s_ext = true, s_mods = true, s_agree = true, s_thanks = true }
local function conf(v, lb)
    local page = NETUI.page
    local function under(p) return page == p or page:sub(1, #p + 1) == p .. ":" end
    local nav = {
        { label = T("常用", "General"), icon = "person", on = page == "settings", act = goPage("settings") },
        { label = T("网络", "Network"), icon = "portal", on = page == "settings:net", act = goPage("settings:net"), changed = NETUI.netChanged and NETUI.netChanged(lb) },
        { label = T("界面与语言", "Display"), icon = "display", on = page == "settings:ui", act = goPage("settings:ui") },
        { label = T("玩法", "Game modes"), icon = "duel", on = page == "mods" or page:sub(1, 8) == "modinfo:" or page:sub(1, 4) == "mod:" or page == "classic", act = goPage("mods") },
        { label = T("扩展", "Extensions"), icon = "other", on = under("ext"), act = goPage("ext") },
        { label = T("联机协议", "Terms"), icon = "scroll", on = page == "agree" or page == "consentfull" or page == "consentnote" or page == "ctext" or page == "privacy", act = function() CONSENT.openView() end },
        { label = T("黑名单", "Blocked"), icon = "lock", on = page == "opp" or page == "oppact" or page == "blist", act = goPage("opp") },
        { label = T("感谢名单", "Thanks"), icon = "hook", on = page == "thanks", act = goPage("thanks") },
    }
    sideNav(nav, 60, 116, 270)
    box(360, 108, 1180, 712)
    local rows = v.items
    if page == "settings" then
        SK.list("settings", rows, 380, 124, 1140, 684, { skip = function(it)
            return NAVID[it.id or ""] or (it.label or ""):match("^拉黑") ~= nil or (it.label or ""):match("^BLOCK") ~= nil
        end })
        return
    end
    local extra
    if page == "mods" and NETUI.lobby and (NETUI.lobby.role or "none") == "none" and BASEHOOK.mp then
        extra = { label = T("旧版 1v1 房间（即将下线）…", "CLASSIC 1V1 ROOMS (RETIRING)..."), act = goPage("classic") }
    end
    if extra then local t = {}; for i, x in ipairs(rows) do t[i] = x end; t[#t + 1] = extra; rows = t; SK.items = rows end
    local top = page:find(":", 1, true) or page == "oppact" or page == "blist" or page == "classic" or page == "consentfull" or page == "consentnote" or page == "ctext" or page == "privacy"
    local hasPager = v.paged or v.priv
    SK.list("conf" .. page, rows, 380, 124, 1140, (top or hasPager) and 630 or 684)
    if top and page ~= "settings:net" and page ~= "settings:ui" then backBtn(v, 380, 766) end
    if hasPager then pager(v, 1178, 766) end
end

-- ---------------------------------------------------------------- 其余的页 / 弹窗 / 输入框
local function pageTitle(v) return nice(((v.title or ""):gsub("^联机 · ", ""):gsub("^ONLINE · ", ""))) end
local function generic(v)
    heading(pageTitle(v), 250, 128)
    local tabs
    for _, it in ipairs(v.items) do if it.tabs then tabs = it end end
    local y = 160
    if tabs then
        local x, all = 250, 0
        for _, k in ipairs(tabs.tabs) do all = all + K.tw(k.label, 19) + 44 end
        local size = all > 1110 and 17 or nil      -- 12-24 标签多了（排行榜）放不下一排就用小一号的字
        if size then      -- 12-29 十个榜：小一号还比框宽，整排居中往两边伸
            all = 0
            for _, k in ipairs(tabs.tabs) do all = all + K.tw(k.label, size) + 44 end
            if all > 1100 then x = math.max(50, (K.W - all) / 2 - 5) end
        end
        for _, k in ipairs(tabs.tabs) do x = x + 10 + chip(x, y, k.label, k.cur, { size = size, act = not k.cur and k.act or nil }) end
        y = y + 52
    end
    local grid = false
    for _, it in ipairs(v.items) do if it.icon or it.pick then grid = true end end
    box(250, y, 1100, 756 - y)
    if grid then SK.grid("g" .. NETUI.page, v.items, 268, y + 14, 1070, 728 - y, 140)
    else SK.list("g" .. NETUI.page, v.items, 268, y + 14, 1066, 728 - y, { skip = function(it) return it.nav == "head" end }) end
    backBtn(v, 250, 772)
    if v.paged or v.priv then pager(v, 1008, 772) end
end
-- 玩法 mod 自己画的页（ui.addPage 的 draw）：给它这套控件；画崩了退回按行列表
SK.kit = { K = K, C = C, COL = { INK = INK, PAPER = PAPER, MUTE = MUTE, DIM = DIM, GOLD = GOLD, LINE = LINE, RED = RED, GREEN = GREEN, HAIR = HAIR, HOVER = HOVER, SEL = SEL },
           text = text, img = img, box = box, button = button, chip = chip, heading = heading, act = doit, scroll = SK.scroll, T = T }
local function ownPage(p, v, lb)
    if p.bad then return generic(v) end
    local ok, err = pcall(p.draw, SK.kit, v, lb)
    if not ok then p.bad = true; out("!! 图形界面：%s 页自己画出错，改用列表：%s", tostring(NETUI.page), tostring(err)) end
end
local function modalCard(w, h, title)
    K.rect(-400, 0, 2400, 900, C("050505", 0.62))
    local x, y = (K.W - w) / 2, (K.H - h) / 2
    K.rect(x, y, w, h, C("0d0c0b", 0.97))
    K.img(PIC.frame, x, y, w, h, { box = 0.25, tint = C("8a8478", 0.8) })
    text(title, x, y + 46, w, 27, GOLD, 1)
    return x, y
end
local function dialog(v)      -- 协议 / 填服务器
    local notes, btns = {}, {}
    for _, it in ipairs(v.items) do if it.act then btns[#btns + 1] = it elseif not it.sep then notes[#notes + 1] = it end end
    local w, h = 1040, 640
    if #notes <= 3 then      -- 短的按正文折行后的实际高度来（以前按行数估，长句折行就露不全、要滚动）
        local nh = 0
        for _, it in ipairs(notes) do nh = nh + cellOf(it, w - 96).h end
        h = math.min(760, 120 + nh + #btns * 62)
    end
    local x, y = modalCard(w, h, pageTitle(v))
    local bh = #btns * 62
    if #btns >= 2 and #notes > 3 then bh = 74 end
    SK.list("dialog" .. NETUI.page, notes, x + 40, y + 84, w - 80, h - 110 - bh)
    if #btns >= 2 and #notes > 3 then
        local bw = (w - 104 - (#btns - 1) * 12) / #btns
        for i, it in ipairs(btns) do button(x + 52 + (i - 1) * (bw + 12), y + h - 100, bw, 58, SK.parse(it).name, { kind = i == 1 and "main" or nil, act = it.act, it = it, size = 21 }) end
    else
        for i, it in ipairs(btns) do button(x + 60, y + h - 26 - (#btns - i + 1) * 62, w - 120, 52, SK.parse(it).name, { kind = i == 1 and "main" or nil, act = it.act, it = it, size = 21 }) end
    end
end
-- 12-25 用户：第一次打开面板先弹「连接方式」让玩家选。选过 / 关掉都记 rules.txt 的 net_picked=1，以后不再弹；
-- 联机程序默认是局域网，当前不是局域网 = 以前换过，直接记下、不弹。只有一种方式可选（仅本地模式）时先不弹也不记。
local function firstPick(v, lb, inRoom)
    if SK.picked == nil then SK.picked = not (PREF and PREF.get and PREF.set) or PREF.get("net_picked") == "1" end
    if SK.picked then return end
    local why
    if SK.first and SK.pop ~= "net" then why = "选过了" elseif lb.mode ~= "lan" and lb.mode then why = "以前换过连接方式" end
    if why then
        SK.first, SK.picked = nil, true
        PREF.set("net_picked", "1")
        out("图形界面：首次选择连接方式 = %s（%s）", tostring(SK.after and SK.after.mode or lb.mode), why)
        return
    end
    if SK.first or SK.pop or SK.after or inRoom or v.busy or NETUI.busy then return end
    local n = 0
    for _, m in ipairs(NETUI.modes()) do if m == "server" or m == "lan" or m == "bridge" then n = n + 1 end end
    if n >= 2 then SK.first, SK.pop = true, "net" end
end
local function popup(lb)
    if SK.pop ~= "net" then return end
    local first = SK.first      -- 首次：不标当前项（默认值不是玩家选的），多一行说明
    K.layer = 1
    local info = {
        server = { T("服务器大厅", "Lobby server"), T("经大厅服务器查找房间，创建后生成房间号", "Find rooms through the lobby server; rooms get a code"), "portal" },
        lan = { T("局域网", "LAN"), T("同一网络，或 Tailscale / ZeroTier，不经服务器", "Same network, or Tailscale / ZeroTier; no server"), "hun" },
        bridge = { T("桥接", "Bridge"), T("通过对方的桥接编号连接", "Connect by the other player's bridge ID"), "person" },
    }
    local l = {}
    for _, m in ipairs(NETUI.modes()) do if info[m] then l[#l + 1] = m end end
    local w, h = 720, 190 + #l * 92 + (first and 30 or 0)
    local x, y = modalCard(w, h, first and T("选择连接方式", "Choose how to connect") or T("连接方式", "How to connect"))
    for i, m in ipairs(l) do
        local yy = y + 84 + (i - 1) * 92
        local cur = lb.mode == m
        local on = cur and not first
        local hov, click = K.hit(x + 40, yy, w - 80, 82)
        K.rect(x + 40, yy, w - 80, 82, on and SEL or hov and HOVER or C("ffffff", 0.03))
        K.frame(x + 40, yy, w - 80, 82, (on or hov) and LINE or HAIR)
        img(info[m][3], x + 58, yy + 16, 50, 50, on and GOLD or PAPER)
        text(info[m][1], x + 126, yy + 28, 400, 23, on and GOLD or PAPER)
        text(K.cut(info[m][2], 17, w - 220), x + 126, yy + 57, w - 220, 17, MUTE)
        if click then SK.pop = nil; if not cur then doit(function() SK.net = m; switch(m) end, info[m][1]) end end
    end
    if first then text(T("可随时在右上角更改", "You can change this any time at the top right"), x, y + h - 98, w, 17, MUTE, 1) end
    if button(x + w / 2 - 80, y + h - 76, 160, 46, T("关闭", "Close"), { size = 20 }) then SK.pop = nil end
    if K.press and not K.over(x, y, w, h) then SK.pop = nil end
    K.layer = 0
end
-- 房间页标题处的玩法菜单：一列，点哪个换哪个；点外面 / 手柄 B 收起
function SK.modeName(e) return nice(e.zone) .. (e.name and " · " .. nice(e.name) or "") end
local function modeList(page, inRoom)
    if SK.pop ~= "mode" then SK.modeArm = nil; return end
    local mp = BASEHOOK.mp
    local mm = page == "main" and inRoom and NETUI.modeMenu(mp, NETUI.lobby or {})
    if not mm then SK.pop = nil; return end
    local guests = false      -- 房里还有别人：要关掉重开的那几行点两次
    for _, m in ipairs(mp.guiMembers and mp.guiMembers() or {}) do if not m.me and not m.ai then guests = true end end
    if SK.modeArm and os.clock() - SK.modeArm.at > 3 then SK.modeArm = nil end
    K.layer = 1
    K.rect(-400, 0, 2400, 900, C("050505", 0.45))
    local x, y, w, rh = 52, 156, 340, math.min(50, math.floor(680 / math.max(1, #mm.list)))
    for _, m in ipairs(mm.list) do w = math.max(w, K.tw(SK.modeName(m), 22) + 130) end
    local h = #mm.list * rh + 16
    K.rect(x, y, w, h, C("0d0c0b", 0.98)); K.frame(x, y, w, h, LINE)
    for i, m in ipairs(mm.list) do
        local yy = y + 8 + (i - 1) * rh
        local hov, click = K.hit(x + 8, yy, w - 16, rh - 2)
        if m.on then K.rect(x + 8, yy, w - 16, rh - 2, SEL) elseif hov then K.rect(x + 8, yy, w - 16, rh - 2, HOVER) end
        local c = (m.on or hov) and GOLD or PAPER
        local id = m.key .. (m.sub and "/" .. tostring(m.sub.key) or "")
        local armed = SK.modeArm and SK.modeArm.id == id
        img(PIC[m.key] and m.key or "other", x + 20, yy + (rh - 32) / 2, 30, 30, c)
        text(armed and T("房间将重开，再次点击", "Reopens the room: click again") or K.cut(SK.modeName(m), 22, w - 120), x + 64, yy + rh / 2 - 1, w - 70, armed and 20 or 22, armed and GOLD or c)
        if m.on then img("hook", x + w - 46, yy + (rh - 24) / 2, 22, 22, GOLD) end
        if click and m.reopen and not m.on and guests and not armed then SK.modeArm = { id = id, at = os.clock() }
        elseif click then
            SK.pop = nil
            if not m.on then doit(m.reopen and function() reopen(m) end or m.act, "玩法 " .. SK.modeName(m)) end
        end
    end
    if K.press and not K.over(x, y, w, h) then SK.pop = nil end
    K.layer = 0
end
local EBH = 54
local function editBox(show)
    local eb = GUI.eb
    if not SK.ebSlot then return end
    if show == SK.ebOn then return end
    SK.ebOn = show
    if not show and valid(eb) then eb:SetVisibility(1) end
end
local function editing(v)
    K.layer = 1; K.modal = 1
    local e = NETUI.edit or {}
    local TT = { mpjoin = T("加入房间", "Join a room"), join = T("加入房间", "Join a room"), name = T("更改昵称", "Your name"), port = T("端口", "Port"), server = T("大厅服务器", "Lobby server"), level = T("关卡名称", "Level name"), secret = T("联机密码", "Password") }
    local x, y = modalCard(860, 320, TT[e.kind or ""] or T("输入", "Enter"))
    for i, l in ipairs(K.wrap(nice(v.prompt or ""), 21, 780, 2)) do text(l, x + 40, y + 88 + (i - 1) * 28, 790, 21, PAPER) end
    editBox(true)
    if button(x + 430 - 210, y + 234, 200, 54, T("确定", "OK"), { kind = "main" }) then doit(function() UI.editCommit() end, "确定") end
    if button(x + 430 + 10, y + 234, 200, 54, T("取消", "Cancel"), {}) then doit(function() UI.editEnd("点取消") end, "取消") end
    text(SK.navOn() and T("暂不支持手柄输入文字，请使用键盘；A 确定，B 取消", "No on-screen keyboard yet: type on a keyboard, A to confirm, B to cancel") or e.kind == "secret" and T("回车确定，Esc 取消", "Enter to confirm, Esc to cancel") or T("回车确定，Esc 取消，Ctrl+V 粘贴", "Enter to confirm, Esc to cancel, Ctrl+V to paste"), 60, 868, 700, 17, MUTE)
end

-- 快捷短语：右侧小窗口，不铺满屏幕（12-22 用户"有必要给全屏么"），不盖左下角聊天
local function sayCard(v)
    local list, mute, note = {}, nil, nil
    for _, it in ipairs(v.items) do
        if it.id == "ph" then list[#list + 1] = it elseif it.id == "mute" then mute = it
        elseif not it.act and not it.sep and not note then note = it end
    end
    local rows = math.ceil(#list / 2)
    local x, w, bw, rh = 1060, 500, 226, 46      -- 右边和对局中小界面对齐（12-22 用户：放右边别放左边）
    local h = 70 + rows * rh + (mute and 48 or 0) + 34
    local y = 545 - h
    K.rect(x, y, w, h, C("0a0909", 0.9)); K.frame(x, y, w, h, HAIR)
    text(T("快捷短语", "Quick phrases"), x + 20, y + 32, 300, 24, GOLD)
    local h2, c2 = K.hit(x + w - 52, y + 8, 44, 44)
    K.img(PIC.cross, x + w - 46, y + 14, 32, 32, { tint = h2 and GOLD or MUTE })
    if c2 then doit(function() UI.netuiSetOpen(false, "点关闭") end, "关闭") end
    for i, it in ipairs(list) do      -- 左边一列 1–6，右边一列接着
        local c, r = math.floor((i - 1) / rows), (i - 1) % rows
        button(x + 18 + c * (bw + 12), y + 62 + r * rh, bw, rh - 6, (flat(it.label):gsub("^%d+%. ", "")), { act = it.act, it = it, size = 18 })
    end
    local yy = y + 66 + rows * rh
    if mute then button(x + 18, yy, w - 36, 38, flat(mute.label), { act = mute.act, it = mute, size = 17 }); yy = yy + 48 end
    if note then text(K.cut(trim(flat(note.label)), 15, w - 40), x + 20, yy + 10, w - 40, 15, MUTE) end
end

-- 对局中：右侧窄条，不挡画面
local function strip(v, lb, ready)
    local x, w = 1090, 470
    K.rect(x - 20, 90, w + 30, 740, C("0a0909", 0.86))
    K.frame(x - 20, 90, w + 30, 740, HAIR)
    local mpw = BASEHOOK.mp
    local wr = NETUI.page == "main" and mpw and mpw.waitingRoom and mpw.waitingRoom(T) or nil      -- 房里还没别人：写明在等哪种房间
    local head = ready and T("已准备", "Ready") or T("对局中", "In match")
    if wr then head = (ready and head .. " · " or "") .. string.format(T("%s房间等待中", "%s room: waiting"), nice(wr)) end
    text(K.cut(NETUI.page == "main" and head or pageTitle(v), 25, 360), x, 124, 380, 25, GOLD)
    local h2, c2 = K.hit(x + w - 50, 100, 48, 48)
    K.img(PIC.cross, x + w - 44, 106, 36, 36, { tint = h2 and GOLD or MUTE })
    if c2 then doit(function() UI.netuiSetOpen(false, "点关闭") end, "关闭") end
    text(K.cut(v.status or "", 17, w - 20), x, 158, w, 17, fromRow(v.col) or MUTE)
    local grid = false
    for _, it in ipairs(v.items) do if it.icon then grid = true end end
    if grid then SK.grid("s" .. NETUI.page, v.items, x, 184, w, 570, 104)
    else SK.list("s" .. NETUI.page, v.items, x, 184, w, 570, NETUI.page == "main" and { skip = function(it) return it.id == "ready" or it.id == "forfeit" end } or nil) end
    if NETUI.page ~= "main" then backBtn(v, x, 772)
    else      -- 最下面固定一个按钮，所有玩法一样（12-22 用户）：准备了在等 = 取消准备；在打 = 认输 / 弃权 / 房主取消这一场（和 F1 同一个动作，要点两次）
        local mp = BASEHOOK.mp
        local inMp = mp and mp.inMp and mp.inMp()
        local f1 = inMp and mp.f1 or P__.f1
        local row
        for _, it in ipairs(v.items) do if it.id == "ready" or it.id == "forfeit" then row = it end end
        if ready then
            local act = row and row.act or not inMp and f1 or nil
            if act then button(x, 768, 260, 50, T("取消准备", "Cancel ready"), { kind = "main", key = "F1", act = act, it = row, size = 22 }) end
        else
            local kind
            if inMp then kind = mp.quitKind and mp.quitKind() elseif MATCH and MATCH.role and lb.role ~= "spec" then kind = "surrender" end
            if kind and f1 then
                local armed = SK.quitAt and os.clock() - SK.quitAt < 3
                              or MATCH and MATCH.quitArm and now() - MATCH.quitArm < (P__.QUIT_SEC or 3)      -- 先按了一下 F1 的也算
                local name = kind == "surrender" and T("认输", "Surrender") or kind == "forfeit" and T("弃权", "Give up") or T("取消本场", "Cancel match")
                button(x, 768, 260, 50, armed and T("再次点击确认", "Click again") or name, { kind = "bad", key = "F1 x2", it = row, size = 22, act = function()
                    SK.quitAt = not armed and os.clock() or nil
                    f1()
                end })
            end
        end
    end
    if v.paged or v.priv then pager(v, x + 126, 772) end
    -- 屏幕中间的提示（"再按一次 F1 取消这一局"这类）面板开着时不画，写在窄条上方
    local ts = MATCH and MATCH.toast
    local t = ts and ts.rows
    local a, b = t and t[1] and t[1].c, t and t[2] and t[2].c
    if type(a) == "string" and a ~= "" and tonumber(ts.till) and now() < ts.till then
        local two = type(b) == "string" and b ~= ""
        K.rect(x - 20, two and 14 or 34, w + 30, two and 70 or 50, C("0d0c0b", 0.95)); K.frame(x - 20, two and 14 or 34, w + 30, two and 70 or 50, LINE)
        text(K.cut(a, 20, w), x - 5, two and 36 or 59, w, 20, GOLD, 1)
        if two then text(K.cut(b, 16, w), x - 5, 64, w, 16, PAPER, 1) end
    end
end
SK.inFight = P__.inFight or function() return false end

-- ---------------------------------------------------------------- 手柄（base_gamepad.lua）
-- 轮盘：一个圆，中间一个圆按钮（A），外圈上下左右四瓣各一件事。按键由 PAD 读，这里只画（鼠标也能点）
-- 图全是游戏自带的：水墨底、毛笔圈、刻印图标。还没载入 / 没有那张图时只剩圆和字，照样能用
local WHL = { x = 800, y = 590, R = 226, ri = 88, rc = 78,      -- 外圈半径 / 花瓣内沿 / 中间按钮半径
              ink = U .. "Material/Texture/InkPoint_1", brush = U .. "InGame/Bell/T_Loading", glow = U .. "AbilityWidget/Texture/T_AbilityNodeHoverGlow",
              UP = "ranked", RIGHT = CH .. "T_UI_Reading_Selected", DOWN = "royale", bell = U .. "InGame/Map/Texture/T_Bell_W", arena = "hun" }
local function wheelCard()
    local l = PAD.labels()
    local cx, cy, R, ri, rc = WHL.x, WHL.y, WHL.R, WHL.ri, WHL.rc
    local act = { UP = l.UP and PAD.ACT.UP, LEFT = l.LEFT and PAD.ACT.LEFT, RIGHT = l.RIGHT and PAD.ACT.RIGHT, DOWN = l.DOWN and PAD.ACT.DOWN,
                  A = not l.aOff and (l.hold and PAD.doQuit or PAD.doA) or nil }
    -- 鼠标在哪一瓣：先看离圆心多远，再看偏哪边；两瓣之间那条线附近算谁的都行
    local hov, click = K.hit(cx - R, cy - R, R * 2, R * 2)
    local on
    if hov then
        local dx, dy = K.mx - cx, K.my - cy
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= rc then on = "A"
        elseif d >= ri and d <= R then on = math.abs(dx) > math.abs(dy) and (dx > 0 and "RIGHT" or "LEFT") or (dy > 0 and "DOWN" or "UP") end
        if on and not act[on] then on = nil end
    end
    -- 底：一团墨（墨迹不在贴图正中，按量出来的位置对齐圆心），上面压两道细圈
    local ink = img(WHL.ink, cx - 0.483 * 760, cy - 0.492 * 760, 760, 760, C("ffffff", 0.8))
    K.disc(cx, cy, R, C("0a0909", ink and 0.45 or 0.8), C("c09450", 0.85), 2)
    K.disc(cx, cy, R - 8, C("0a0909", 0.25), C("c09450", 0.28), 1)
    local q = math.sqrt(0.5)
    for _, s in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
        local function cut(a, b, c) K.line(cx + s[1] * a * q, cy + s[2] * a * q, cx + s[1] * b * q, cy + s[2] * b * q, 1.5, c) end
        cut(ri + 20, R - 10, C("c09450", 0.3)); cut(ri + 42, R - 32, C("c09450", 0.5))      -- 两头淡、中间亮
        K.disc(cx + s[1] * R * q, cy + s[2] * R * q, 3.5, LINE)
    end
    -- 一瓣：图标靠外、字靠里（左右两瓣图标在上），方向箭头压在外圈上。(dx, dy) = 朝哪边
    local function petal(k, dx, dy, w, pic)
        local label = l[k]
        if not label then return end
        local lit, sz = on == k, 58
        local c = lit and GOLD or PAPER
        local ls = K.wrap(label, 20, w, 2)
        local h = sz + 6 + #ls * 24
        local x, top = cx + dx * 162, cy + dy * 158 - h / 2
        local iy, ty = top, top + sz + 6 + 12
        if dy > 0 then iy, ty = top + #ls * 24 + 6, top + 12 end
        if lit then img(WHL.glow, x - 85, iy + sz / 2 - 85, 170, 170, C("d8b46a", 0.45)) end
        img(pic, x - sz / 2, iy, sz, sz, lit and GOLD or C("ddd8cc", 0.92))
        for i, s in ipairs(ls) do text(s, x - w / 2, ty + (i - 1) * 24, w, 20, c, 1) end
        local ax, ay = cx + dx * R, cy + dy * R
        K.disc(ax, ay, 14, C("15110d"), lit and GOLD or LINE, 2)
        local tx, ty2 = ax + dx * 5, ay + dy * 5
        for _, s in ipairs({ 1, -1 }) do K.line(tx, ty2, tx - dx * 9 + dy * 8 * s, ty2 - dy * 9 + dx * 8 * s, 2.5, lit and GOLD or PAPER) end
    end
    petal("UP", 0, -1, 200, WHL.UP)
    petal("DOWN", 0, 1, 200, WHL.DOWN)
    petal("LEFT", -1, 0, 112, BASEHOOK.ask("pad.left", false) and WHL.bell or WHL.arena)
    petal("RIGHT", 1, 0, 112, WHL.RIGHT)
    -- 中间：毛笔圈里一个圆按钮；按住时红色从圆心往外长满
    if on == "A" then img(WHL.glow, cx - 165, cy - 165, 330, 330, C("d8b46a", 0.4)) end
    local ring = act.A and (l.hold and RED or on == "A" and GOLD or C("d8b06a")) or C("8a8478", 0.7)
    local pen = img(WHL.brush, cx - 98, cy - 98, 196, 196, ring)
    K.disc(cx, cy, rc, C("15110d", 0.97), not pen and ring or nil, 3)
    if l.prog and l.prog > 0 then K.disc(cx, cy, math.max(8, (rc - 2) * l.prog), C("a02a1c", 0.9)) end
    K.disc(cx, cy - 32, 17, act.A and GOLD or DIM)
    K.text("A", cx - 17, cy - 32, 34, 20, INK, 1)
    local main, sub = l.A:match("^(.-)%s*（(.-)）$")
    if not main then main, sub = l.A:match("^(.-)%s*%((.-)%)$") end
    local ls = sub and { main, sub } or K.wrap(l.A, 20, 128, 2)
    for i, s in ipairs(ls) do
        local small = sub and i == 2
        text(s, cx - 66, cy + (#ls == 1 and 14 or 8) + (i - 1) * 25, 132, small and 16 or 20, not act.A and MUTE or (l.prog or 0) > 0 and PAPER or l.hold and RED or GOLD, 1)
    end
    if click and on then doit(act[on], l[on]) end
    K.disc(cx - 26, cy + R + 34, 12, C("15110d"), LINE, 2)
    K.text("B", cx - 38, cy + R + 34, 24, 15, PAPER, 1)
    text(T("收起", "Close"), cx - 8, cy + R + 34, 100, 17, PAPER)
end
-- 面板里除了方向 / A 以外的键。放在这一拍画完之后：页签 / 返回 / 翻页用的就是刚画出来的那些
local function padKey(k, v, lb, page, inRoom, fight)
    local function row(f) for _, it in ipairs(v.items or {}) do if f(it) and it.act then return it.act end end end
    if k == "B" then
        if v.edit then return doit(function() UI.editEnd("手柄 B") end, "取消") end
        if SK.pop then SK.pop = nil; return end
        -- 首页 / 短语窗口 = 关面板；有返回行的按返回；协议页没有返回行时不替玩家选，也是关；别的页回首页
        local pg = UI.pages and UI.pages[page]
        local say = page == "phrases" or ONLINE and page == ONLINE.PAGE_SAY or pg and pg.card and not pg.bad
        local back = page ~= "main" and not say and backOf(v)
        if back then return doit(back.act, "返回") end
        if page == "main" and SK.group and not inRoom and lb.mode ~= "ai" then SK.group = nil; return end      -- 二级界面：回上一层
        if page == "main" or say or SK.modal[page] then return doit(function() UI.netuiSetOpen(false, "手柄 B") end, "关闭") end
        return doit(goPage("main"), "回首页")
    end
    if v.edit or SK.pop or SK.modal[page] then return end
    if k == "LT" or k == "RT" then
        if v.busy or #SK.tabs == 0 then return end
        local at = 1
        for i, t in ipairs(SK.tabs) do if t.on then at = i end end
        local t = SK.tabs[(at - 1 + (k == "RT" and 1 or -1)) % #SK.tabs + 1]
        if not t.on then doit(t.act, t.name) end
    elseif k == "LB" or k == "RB" then
        local want = k == "LB" and "prev" or "next"
        local act = row(function(it) return it.nav == want end)
        if act then doit(act, want) end
    elseif k == "X" then      -- 准备 / 取消准备；正在打的时候不管（认输只能在轮盘里按住）
        if (inRoom or lb.mode == "ai") and (not fight or fight == "ready") and PAD and not PAD.quitKind() then doit(PAD.doA, "手柄 准备") end
    end
end
-- 选中的方块描一圈（悬停本来就会亮，但有的块悬停只变一点颜色）
local function navRing()
    local c = SK.navOn() and K.nav.cur
    if c then K.frame(c.x - 3, c.y - 3, c.w + 6, c.h + 6, GOLD, 3) end
end

-- ---------------------------------------------------------------- 宿主接口（fornet_ui.lua 的 guiBuild / base_chatui.lua 的 guiTick 调）
-- 屏幕上的对局文字（倒计时、比分、准备……）用和界面一样的字体
if P__.HUD then P__.HUD.fontPath = U .. "Fonts/ZH_FZKaiTi_Font.ZH_FZKaiTi_Font" end
-- 12-26 用户"只有新的"：去掉"面板样式"开关（旧面板里没有切回来的入口）；以前存下的 gui_style=0 不再看。旧面板只剩出错时的退路，重启再用图形面板
function SK.want() return not SK.bad end
function SK.build(pc)
    if not SK.want() then return nil end
    K.FONT = U .. "Fonts/ZH_FZKaiTi_Font"
    local w = K.build(pc)
    K.backdrop(nil)
    local S = K.S
    local eb = StaticConstructObject(StaticFindObject("/Script/UMG.EditableTextBox"), w.WidgetTree)
    UI.ebStyle(eb)
    SK.ebSlot = S.cv:AddChildToCanvas(eb)
    SK.ebSlot:SetPosition({ X = 410, Y = 290 + 156 }); SK.ebSlot:SetSize({ X = 780, Y = EBH }); SK.ebSlot:SetZOrder(99999)
    UI.ebColor(eb)
    eb:SetVisibility(1)
    GUI.eb, SK.ebOn, SK.after, SK.pop, SK.first = eb, false, nil, nil, nil
    -- 一页放得下的，不用旧面板的分页
    NETUI.ACCBAN_PER, AIL.PER_PAGE, NETUI.aiPickPage = 200, 200, nil
    return w
end
function SK.drop() K.drop(); SK.ebSlot = nil; NETUI.ACCBAN_PER, AIL.PER_PAGE = SK.per1 or NETUI.ACCBAN_PER, SK.per2 or AIL.PER_PAGE end
SK.per1, SK.per2 = NETUI.ACCBAN_PER, AIL.PER_PAGE
function SK.lmb() K.hookN = K.hookN + 1 end
function SK.tick(v)
    local lb = NETUI.lobby or {}
    todo = nil
    SK.drawn, SK.items, SK.roomList, SK.tabs = {}, v.items or {}, nil, {}
    v.items = SK.items
    local pk = SK.pad
    SK.pad = nil
    if K.navReset then      -- 换页 / 开关弹窗：选中框回到新内容最上面
        local key = tostring(NETUI.page) .. (v.edit and "|e" or "") .. (SK.pop and "|p" or "") .. (SK.group and "|" .. SK.group or "")
        if key ~= SK.navPage then SK.navPage = key; K.navReset() end
    end
    K.begin(); K.input()
    if SK.kb and K.mx and SK.kbx and (math.abs(K.mx - SK.kbx) > 6 or math.abs(K.my - SK.kby) > 6) then SK.kb = false end
    K.layer, K.modal = 0, (SK.pop or v.edit) and 1 or 0
    if lb.mode == "server" or lb.mode == "lan" or lb.mode == "bridge" then SK.net = lb.mode elseif lb.mode == "ranked" then SK.net = "server" end
    local page = NETUI.page or "main"
    local inRoom = (lb.role or "none") ~= "none" and lb.mode ~= "ai"
    local fight = not v.edit and SK.inFight()
    if page == "main" and not fight and not v.edit and UI.lobbyAlive(lb) then
        firstPick(v, lb, inRoom)
        if SK.pop then K.modal = 1 end
    end
    if fight and SK.pop then SK.pop, SK.first, K.modal = nil, nil, 0 end      -- 大界面的弹层在小界面里不画，留着会挡住点击
    if PAD and page == PAD.PAGE and not v.edit then      -- 手柄轮盘：不铺底、不分大小界面
        SK.big = nil
        editBox(false); K.backdrop(nil); wheelCard(); toast(lb)
        v.items = SK.items
        SK.kbMove = false
        K.finish()
        local td = todo
        if td then
            out("手柄轮盘：点「%s」", tostring(td[2]))
            local ok, err = pcall(td[1])
            if not ok then out("!! 手柄轮盘：%s", tostring(err)) end
        end
        return
    end
    local say = not v.edit and (page == "phrases" or (ONLINE and page == ONLINE.PAGE_SAY))
    local own = not v.edit and UI.pages and UI.pages[page]      -- 12-27 玩法 mod 自己的小窗（addPage 的 card）
    own = own and own.card and not own.bad and own or nil
    if say or own then      -- 短语窗口自己一个样，不分大小界面
        SK.big = nil
        editBox(false); K.backdrop(nil)
        if say then sayCard(v)
        else
            local okC, errC = pcall(own.card, SK.kit, v)
            if not okC then own.bad = true; out("!! 图形界面：%s 小窗出错，改用列表：%s", tostring(page), tostring(errC)) end
        end
        v.items = SK.items
        SK.kbMove = false
        if pk then padKey(pk, v, lb, page, inRoom, fight) end
        navRing()
        K.finish()
        local td = todo
        if td then
            out("联机面板：点击「%s」", trim(flat(tostring(td[2] or ""))))
            local ok, err = pcall(td[1])
            if not ok then out("!! 图形界面：点「%s」出错 %s", tostring(td[2]), tostring(err)) end
        end
        return
    end
    if fight and SK.big then      -- 12-22 用户：大界面开着时准备好 / 开打 = 直接关掉，再按 Home 才出小界面
        SK.big, SK.kbMove = nil, false
        K.finish()
        UI.netuiSetOpen(false, fight == "ready" and "准备好了" or "开打了")
        return
    end
    if not fight and not v.edit then SK.big = true end
    if not v.edit then editBox(false) end
    K.backdrop(not fight and C("0a0909", 0.88) or nil)
    if fight then strip(v, lb, fight == "ready")
    elseif v.edit then editing(v)
    elseif not UI.lobbyAlive(lb) then      -- 联机程序没起来：只有状态和重试
        text(T("联机", "Online"), 60, 52, 160, 32, PAPER)
        generic(v); footer(v)
        local h2, c2 = K.hit(1492, 26, 52, 52)
        K.img(PIC.cross, 1498, 32, 40, 40, { tint = h2 and GOLD or MUTE })
        if c2 then doit(function() UI.netuiSetOpen(false, "点关闭") end, "关闭") end
    else
        if SK.modal[page] then dialog(v); footer(v)
        else
            header(v, lb, inRoom, lb.mode == "ai")
            if page == "main" then
                if lb.mode == "ai" then train(v, lb) elseif inRoom then room(v, lb) else play(v, lb) end
            elseif page == "rooms" then rooms(v, lb)
            elseif page == "room" then rulesPage(v, lb)
            elseif page == "accban" or page == "wpnban" or page == "edgeban" then banPage(v)
            elseif page == "recent" or page == "bfriends" or page == (ONLINE and ONLINE.PAGE) then folk(v, lb)
            elseif UI.pages[page] and UI.pages[page].draw then ownPage(UI.pages[page], v, lb)
            elseif tabOf(page, lb, inRoom) == "conf" then conf(v, lb)
            else generic(v) end
            footer(v)
            popup(lb)
            modeList(page, inRoom)
        end
        toast(lb)
    end
    v.items = SK.items
    afterStep(lb)
    joinStep(lb)
    reopenStep(lb)
    SK.kbMove = false
    if pk then padKey(pk, v, lb, page, inRoom, fight) end
    navRing()
    K.finish()
    local td = todo
    if td then
        out("联机面板：点击「%s」", trim(flat(tostring(td[2] or ""))))
        local ok, err = pcall(td[1])
        if not ok then out("!! 图形界面：点「%s」出错 %s", tostring(td[2]), tostring(err)) end
    end
end
return SK
end
