-- base_online.lua —— 12-21 在线模式（联机面板标题栏、中英切换左边的按钮，和房间 / 玩法互不影响）。
-- 开着时每 0.2 秒把自己的昵称 / 地图 / 位置 / 朝向 / 速度 / 当前动作（每 2 秒再带一次皮肤 / 武器）交给联机程序（管道 ol_out.txt），
-- 大厅服务器只把同一张图、离得近、也开着的几位玩家互相介绍，状态 / 邀请 / 短语由联机程序和他们直接收发（打洞；12-21 晚用户定，
-- 服务器不转发数据）；打洞不通的看不到；开了"隐藏我的 IP"不直连，只能经桥接看到桥接好友（桥接这块还没做）。
-- 联机程序把附近直连通了的人交回来（ol_in.txt，协议见 fornet/lobby/ServerLobby.Online.cs）：
--   没在房间里：给每人一个在线替身（友方、不挡路、按包走路 + 播同名动作、换上对方的皮肤 / 武器、头顶挂名字），只显示、打不到、不改存档；
--   在房间里（1v1 / 多人房 / 对决 / 本地 AI 都算）：不显示替身，只每秒报一次（标"房间中"），好让附近的人能邀请你、你也能邀请他们。
-- 邀请：点标题栏按钮进"在线模式"页，附近的人可以多选，点"邀请进房间"：
--   没在房间里 → 换到服务器大厅、按玩法设置开一间多人房，房间号下来后发邀请；
--   已经在服务器大厅的多人房里（房主或成员）→ 直接用这间房的房间号发；别的房间（局域网 / 桥接 / 旧版 1v1 / 本地 AI）不能邀请，写明原因。
--   收到的邀请在同一页（屏幕中间也提示一次），点"加入"= 离开当前房间（如果在）→ 换到服务器大厅 → 按房间号加入；600 秒没理就过期。
-- 加载中 / 没填服务器 / 管道没连 / 仅本地模式 / 没同意 = 不发（告诉联机程序 on=0、替身收起），回来自动接上。开关存本机偏好 online=1。
-- 全局 ONLINE（主代码块的 local 已满）；base_chatui 画标题栏按钮，main.lua onTick 调 ONLINE.tick。
return function(P__)
local out, G, valid, now, getP1, T = P__.out, P__.G, P__.valid, P__.now, P__.getP1, P__.T
local UI, NETUI, netuiCmd, netuiFlash, MATCH = P__.UI, P__.NETUI, P__.netuiCmd, P__.netuiFlash, P__.MATCH
local MAPGO = P__.MAPGO
local COL = P__.COL or {}

ONLINE = {
    SEND_EVERY = 0.2,       -- 秒：交给联机程序的频率（联机程序 / 服务器那边也按 5 次 / 秒）
    ROOM_EVERY = 1.0,       -- 秒：在房间里只报这么勤（只为了能互相邀请）
    LOOK_EVERY = 10,        -- 每几包带一次皮肤 / 武器（服务器只留最新一包，接收方合并记住）
    POS_EVERY = 0.1,        -- 秒：替身追位置的频率（同多人房位置档）
    SNAP = 600.0,           -- 厘米：差这么远直接摆过去
    GONE_SEC = 3.0,         -- 秒：这么久没在回话里出现就收起 / 从列表拿掉
    MT_GAP = 0.2,           -- 秒：两次新动作查表至少隔多久（第一次查动作表会建缓存）
    MAX = 8,                -- 最多几个在线替身：由大厅服务器定（ol_in.txt 的 max=），没收到时按 8
    MAX_HARD = 32,          -- 服务器再怎么说也不超过这么多
    HOST_WAIT = 25.0,       -- 秒：为了邀请开房，等房间号最多这么久
    INV_KEEP = 600.0,       -- 秒：收到的邀请留多久（联机程序那边也是 600，用户 12-21 定）
    TAG_UP = 120.0,
    PAGE = "online",
    PAGE_INV = "online_inv",
    PAGE_SAY = "online_say",
    -- 12-21 大厅快捷短语（和对决里的 CHAT.PHRASES 分开，用户定：招呼 / 约开房这类）。只传编号，收方按自己的表显示；
    -- 只能往后加，不能改旧句的位置。附近开着、不在房间里才能发；服务器转给同图半径内的人，每人 2 秒一句
    PHRASES = {     -- 12-21 晚用户定：功能性优先（约玩什么模式 + 回应），不要语气词；还没发布，编号重排过
        { "来打 1v1 对决吗", "1V1 DUEL?" }, { "来打里武林·挑战吗", "HIDDEN WULIN: CHALLENGE?" },
        { "来打里武林·六十六天吗", "HIDDEN WULIN: 66 DAYS?" }, { "来打里武林·收集吗", "HIDDEN WULIN: COLLECT?" },
        { "来打单局淘汰吗", "ELIMINATION?" }, { "来打积分赛吗", "SCORE ATTACK?" },
        { "好", "OK" }, { "不了", "NO" }, { "换个模式吧", "ANOTHER MODE?" },
        { "我开房", "I'LL HOST" }, { "已邀请你，请查看面板", "INVITED YOU, CHECK THE PANEL" }, { "稍等", "WAIT A SEC" },
    },
    saySeen = {}, sayAt = {},
    -- 12-21 联机大厅 = 西谷上空三面魔偶那片独立场地（从圣母像裂隙进；空气墙 BP_FogDoor_C_UAID_60CF848099092CEE02 的位置）。
    -- 不在这里时页面多一个"前往联机大厅"，走游戏传送（MAPGO.goToPeer，同"前往房主所在地图"：会先自动存档、对局中不行）
    HUB = { level = "PBZ_Xigu_WP", X = 4253.0, Y = 289773.0, Z = 1999426.0, R = 6000.0, ZR = 5000.0,
        -- 落点只用实际传过、站住了的几处（12-22 ~ 12-24 日志）。以前是中心 ±3 米随机：12-24 随到 (4051, 290059)（栏杆 / 灯柱边），
        -- 游戏在那儿生不出角色，画面一片白；位置又写进了自动存档，之后每次"继续游戏"都进虚空。加新点要先在游戏里传过
        SPOTS = { { 4002, 289764 }, { 4033, 289494 }, { 4115, 289620 }, { 4125, 289738 }, { 4172, 289619 }, { 4183, 289879 }, { 4305, 289892 } } },
    -- 12-22 那片场地走不出去（用户："在这个地图里出不去了，需要一个传送出去的按钮"）：在大厅里那一行变成"传送出联机大厅"，回到来之前的位置
    -- （去的时候记在本机偏好 hub_back 里，重开游戏也在）。没记录（存档本来就停在大厅里）就去西谷第一口钟的传送落点（DT_BellData NLES_001）
    HUB_EXIT = { level = "PBZ_Xigu_WP", X = 4971.7, Y = 280453.5, Z = -32510.2, yaw = 90.8 },
    on = false,             -- 玩家开没开（本机偏好）
    active = false,         -- 这一刻在不在发
    show = false,           -- 这一刻显不显示替身（没在房间里）
    pause = "",             -- 不发 / 不显示的原因（面板提示）
    store = {},             -- PUPPOOL 的存放表（替身藏起来留着复用）
    ghosts = {},            -- 编号 → 在线替身 / 列表里的人
    sel = {},               -- 面板里选中的编号
    invites = {},           -- 收到的邀请（ol_in.txt i<k>=）
    seenInv = {},           -- 已经提示过的邀请（编号 + 房间）
    sentAt = -100, rev = -1, mtAt = -100, nSent = 0,
}

function ONLINE.init()
    ONLINE.on = PREF and PREF.get and PREF.get("online") == "1" or false
end

local function clean(s) return (tostring(s or ""):gsub("[;=\r\n\t|]", " ")) end
local function lobby(tn) return (UI and UI.netuiRead and UI.netuiRead(tn or now())) or {} end
local function flash(msg, col) if netuiFlash and msg then pcall(netuiFlash, msg, col) end end
local function notice(title, sub, sec)
    if MATCH then MATCH.toast = { rows = { { c = title, col = COL.orange, size = 1.3 }, sub and { c = sub, col = COL.label } or nil }, till = now() + (sec or 3.0) } end
end
local function cmd(c, body) if netuiCmd then netuiCmd(c, body or "") end end

-- 在不在房间里（只看已有的状态，不读游戏对象）
local function inRoom(lb)
    if (lb.role or "none") ~= "none" then return true end
    return BASEHOOK and BASEHOOK.inMp and BASEHOOK.inMp() or false
end

-- 为什么不能发（空 = 能发）
function ONLINE.blocked(lb)
    if not ONLINE.on then return "off" end
    if not (PIPE and PIPE.on) then return T("联机程序未连接", "helper not connected") end
    if CONSENT and CONSENT.has and not CONSENT.has("online") then return T("尚未同意条款", "not agreed yet") end
    if (lb.srv or "") == "" then return T("未设置大厅服务器", "no lobby server set") end
    if lb.safe == "1" then return T("仅本地模式", "local-only mode") end
    if (tonumber(rawget(_G, "PBZ_TRAVEL_UNTIL")) or 0) > os.time() then return T("加载中", "loading") end
    return ""
end

-- 开关：打开前先过"填了服务器"和同意
function ONLINE.toggle()
    if ONLINE.on then
        ONLINE.on = false
        if PREF and PREF.set then PREF.set("online", "0") end
        out("在线模式：关")
        return T("附近：关", "NEARBY: OFF")
    end
    if (lobby().srv or "") == "" then
        -- 12-22 用户：附近也给"填服务器 / 一键默认"窗口，填好接着打开
        if SRV and SRV.open then SRV.open(function() ONLINE.toggle() end, { "附近", "NEARBY" }); return nil end
        return T("请先在系统设置中设置大厅服务器", "SET A LOBBY SERVER IN SYSTEM SETTINGS FIRST")
    end
    local function turnOn()
        ONLINE.on = true
        if PREF and PREF.set then PREF.set("online", "1") end
        out("在线模式：开")
    end
    if CONSENT and CONSENT.ask then
        if not CONSENT.ask(CONSENT.stale and CONSENT.stale() or "online", turnOn) then return nil end     -- 翻到确认页，同意后开
    else turnOn() end
    return T("附近：开（未在房间时，显示同样开启的邻近玩家）", "NEARBY: ON (NEARBY PLAYERS SHOW WHEN YOU ARE NOT IN A ROOM)")
end

-- 标题栏按钮的文字（开 / 关 + 附近几人 / 暂停）；有没处理的邀请时带个数
function ONLINE.label(lb)
    local ninv = #ONLINE.invites
    local tail = ninv > 0 and string.format(T(" · 邀请 %d", " · %d INVITE"), ninv) or ""
    if not ONLINE.on then return T("附近：关", "NEARBY: OFF"), false end
    if ONLINE.active then
        local n = 0
        for _ in pairs(ONLINE.ghosts) do n = n + 1 end
        return (n > 0 and string.format(T("附近：%d 人", "NEARBY: %d"), n) or T("附近：开", "NEARBY: ON")) .. tail, true
    end
    return T("附近：暂停", "NEARBY: PAUSED") .. tail, true
end

-- 标题栏按钮点了：进"在线模式"页
function ONLINE.openPage()
    ONLINE.ensurePage()
    if NETUI then NETUI.page, NETUI.sel = ONLINE.PAGE, 1 end
end

-- ---------------------------------------------------------------- 邀请
-- 现在这间房能不能拿来邀请：返回 房间号 或 nil, 原因
function ONLINE.roomForInvite(lb)
    if (lb.role or "none") == "none" then return nil, "none" end
    if lb.mode ~= "server" then return nil, T("当前房间不在服务器大厅，无法邀请（请改用服务器大厅创建）", "THIS ROOM IS NOT ON THE LOBBY SERVER, SO NO INVITES") end
    if lb.mp ~= "1" then return nil, T("旧版 1v1 与本地 AI 房间无法邀请（请创建多人房间）", "OLD 1V1 / LOCAL AI ROOMS CANNOT INVITE") end
    if (lb.room or "") == "" then return nil, T("房间号生成中，请稍候", "NO ROOM NUMBER YET, TRY AGAIN SHORTLY") end
    return lb.room
end

local function selIds()
    local ids = {}
    for id in pairs(ONLINE.sel) do if ONLINE.ghosts[id] then ids[#ids + 1] = id end end
    table.sort(ids, function(a, b) return tonumber(a) < tonumber(b) end)
    return ids
end

local function sendInvite(room, ids, lb)
    cmd("olinv", string.format("room=%s\nname=%s\nids=%s\n", room, clean(lb.name), table.concat(ids, ",")))
    ONLINE.invWait = { n = #ids, at = now() }
    out("在线模式：邀请 %d 人进房间 %s", #ids, tostring(room))
    ONLINE.sel = {}
end

function ONLINE.inviteSelected()
    local ids = selIds()
    if #ids == 0 then return T("请先选择要邀请的玩家", "PICK PEOPLE IN THE LIST FIRST") end
    local lb = lobby()
    local room, why = ONLINE.roomForInvite(lb)
    if room then sendInvite(room, ids, lb); return string.format(T("已向 %d 名玩家发出邀请", "INVITED %d"), #ids) end
    if why ~= "none" then return why end
    -- 没在房间里：换到服务器大厅、开一间多人房，房间号下来再发（tick 里等）
    if lb.mode ~= "server" then cmd("mode", "mode=server\n") end
    local n = 4
    local mp = BASEHOOK and BASEHOOK.mp
    if mp and mp.cfg and tonumber(mp.cfg.size) then n = math.max(tonumber(mp.cfg.size), #ids + 1) end
    cmd("mphost", "n=" .. tostring(n) .. "\n")
    ONLINE.pendHost = { ids = ids, at = now() }
    out("在线模式：为了邀请 %d 人开房（%d 人房）", #ids, n)
    return T("正在创建房间，完成后自动发出邀请", "OPENING A ROOM; INVITES GO OUT WHEN IT IS READY")
end

function ONLINE.accept(inv)
    local lb = lobby()
    out("在线模式：接受 %s 的邀请（房间 %s）", tostring(inv.name), tostring(inv.room))
    if (lb.role or "none") ~= "none" then cmd("stop") end
    if lb.mode ~= "server" then cmd("mode", "mode=server\n") end
    cmd("mpjoin", "target=" .. inv.room .. "\nplay=1\n")     -- 按上场进（不管"进入方式：只观战"）
    ONLINE.dropInvite(inv)
    if NETUI then NETUI.page, NETUI.sel = "main", 1 end
end

function ONLINE.dropInvite(inv)
    for i, x in ipairs(ONLINE.invites) do
        if x.from == inv.from and x.room == inv.room then table.remove(ONLINE.invites, i); break end
    end
    ONLINE.dismissed = ONLINE.dismissed or {}
    ONLINE.dismissed[inv.from .. "|" .. inv.room] = true
end

-- ---------------------------------------------------------------- 联机大厅
-- 这个位置在不在联机大厅
function ONLINE.inHub(level, l)
    local h = ONLINE.HUB
    return level == h.level and math.abs(l.Z - h.Z) < h.ZR and ((l.X - h.X) ^ 2 + (l.Y - h.Y) ^ 2) < h.R * h.R
end

-- 在不在联机大厅（只在面板建行时算一次，不轮询）；读不到位置 = nil（前往 / 离开都不显示）
function ONLINE.atHub()
    local p1 = getP1()
    if not valid(p1) then return nil end
    local okL, l = pcall(function() return p1:K2_GetActorLocation() end)
    if not (okL and l) then return nil end
    local okW, w = pcall(function() return p1:GetWorld():GetFName():ToString() end)
    return ONLINE.inHub(okW and w or ONLINE.HUB.level, l)
end

-- 来大厅之前在哪：{ level, X, Y, Z, yaw }；人正悬空就用最近站稳的地方，读不到 / 不是游戏地图 = nil
function ONLINE.herePoint()
    local p1 = getP1()
    if not valid(p1) then return nil end
    local okW, w = pcall(function() return p1:GetWorld():GetFName():ToString() end)
    local okL, l = pcall(function() return p1:K2_GetActorLocation() end)
    if not (okW and w and okL and l) or (G.isStoryMap and not G.isStoryMap(w)) then return nil end
    local okR, r = pcall(function() return p1:K2_GetActorRotation().Yaw end)
    local g = GROUND and GROUND.get and GROUND.get(w)
    if g and math.abs(g.Z - l.Z) > 150.0 then l = g end
    return { level = w, X = l.X, Y = l.Y, Z = l.Z, yaw = okR and tonumber(r) or 0.0 }
end

function ONLINE.backPoint()
    local v = PREF and PREF.get and PREF.get("hub_back")
    local lv, x, y, z, yaw = tostring(v or ""):match("^([%w_]+),(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)$")
    if not lv then return nil end
    return { level = lv, X = tonumber(x), Y = tonumber(y), Z = tonumber(z), yaw = tonumber(yaw) }
end

-- 12-24 双开实测：在房间里点前往 / 离开都失败，"血量还锁着"（房间没开打时一直给自己锁血）→ 走之前让多人房先撤掉
local function unlockRoom()
    local mp = BASEHOOK and BASEHOOK.mp
    if mp and mp.unlockIdle then pcall(mp.unlockIdle, "传送前撤锁血（游戏会自动存档）") end
end
function ONLINE.goHub()
    if not (MAPGO and MAPGO.goToPeer) then return T("当前版本不支持传送", "TRAVEL NOT AVAILABLE") end
    local h = ONLINE.HUB
    local p1 = getP1()
    local okW, w = pcall(function() return p1:GetWorld():GetFName():ToString() end)
    local same = okW and w == h.level
    -- 几处落点随机挑一处，几个人同时去少叠在一起。goToPeer 会按 LAND_SIDE 往右挪，这里先往左挪回来（同 leaveHub）
    local s, yaw = h.SPOTS[math.random(#h.SPOTS)], math.random() * 360.0
    local r, side = math.rad(yaw + 90.0), MAPGO.LAND_SIDE or 150.0
    local pos = { X = s[1] - math.cos(r) * side, Y = s[2] - math.sin(r) * side, Z = h.Z }
    local from = ONLINE.atHub() == false and ONLINE.herePoint() or nil
    unlockRoom()
    local ok, why = MAPGO.goToPeer(h.level, pos, yaw, same)
    if ok and PREF and PREF.set then        -- 没读到来时的位置就清掉旧的，离开时走默认出口
        PREF.set("hub_back", from and string.format("%s,%.1f,%.1f,%.1f,%.1f", from.level, from.X, from.Y, from.Z, from.yaw) or "0")
    end
    out("在线模式：前往联机大厅 %s%s", ok and "（游戏传送中）" or "失败：", ok and "" or tostring(why))
    if ok then
        if NETUI then NETUI.page, NETUI.sel = "main", 1 end
        return T("正在前往联机大厅（自动存档）", "GOING TO THE ONLINE HALL (THE GAME SAVES FIRST)")
    end
    return T("无法前往联机大厅：", "CANNOT GO TO THE ONLINE HALL: ") .. tostring(why)
end

function ONLINE.leaveHub()
    if not (MAPGO and MAPGO.goToPeer) then return T("当前版本不支持传送", "TRAVEL NOT AVAILABLE") end
    local b = ONLINE.backPoint()
    local e = b or ONLINE.HUB_EXIT
    local p1 = getP1()
    local okW, w = pcall(function() return p1:GetWorld():GetFName():ToString() end)
    -- goToPeer 会按 LAND_SIDE 往右挪（现在是 0），这里先往左挪回来，正好落在原来站的地方
    local r, side = math.rad(e.yaw + 90.0), MAPGO.LAND_SIDE or 150.0
    local pos = { X = e.X - math.cos(r) * side, Y = e.Y - math.sin(r) * side, Z = e.Z }
    unlockRoom()
    local ok, why = MAPGO.goToPeer(e.level, pos, e.yaw, okW and w == e.level)
    out("在线模式：离开联机大厅，%s（%s %.0f, %.0f, %.0f）%s", b and "回到来之前的位置" or "没有记录，去默认出口", e.level, e.X, e.Y, e.Z,
        ok and "" or (" 失败：" .. tostring(why)))
    if ok then
        if NETUI then NETUI.page, NETUI.sel = "main", 1 end
        return b and T("正在返回原处（自动存档）", "GOING BACK TO WHERE YOU WERE (THE GAME SAVES FIRST)")
            or T("正在前往悲泣溪谷的铃铛（自动存档）", "GOING TO A BELL IN WEEPING CREEK VALLEY (THE GAME SAVES FIRST)")
    end
    return T("无法离开联机大厅：", "CANNOT LEAVE THE ONLINE HALL: ") .. tostring(why)
end

-- ---------------------------------------------------------------- 大厅快捷短语
function ONLINE.phrase(id) local p = ONLINE.PHRASES[id]; return p and T(p[1], p[2]) or nil end

-- 能不能发：附近开着、在发、不在房间里
function ONLINE.canSay()
    if not ONLINE.on then return false, T("「附近」未开启", "NEARBY IS OFF") end
    if not ONLINE.active then return false, (ONLINE.pause ~= "" and ONLINE.pause) or T("尚未连接大厅服务器", "NOT CONNECTED TO THE LOBBY SERVER") end
    if not ONLINE.show then return false, T("房间内请使用房间快捷语", "IN A ROOM: USE THE ROOM PHRASES") end
    return true
end

function ONLINE.say(id)
    local text = ONLINE.phrase(id)
    if not text then return false end
    local ok, why = ONLINE.canSay()
    local function sys(t) if CHAT and CHAT.add then CHAT.add(nil, t, "sys") else flash(t) end end      -- 点完窗口就关了，原因写左下角
    if not ok then sys(T("无法发送：", "CANNOT SEND: ") .. tostring(why)); return false end
    local fine, keep = true, nil
    if CHAT and CHAT.allow then fine, keep = CHAT.allow(ONLINE.sayAt, now()); ONLINE.sayAt = keep end
    if not fine then sys(T("发送过于频繁，请稍候", "TOO FAST, SLOW DOWN")); return false end
    local lb = lobby()
    cmd("olsay", string.format("ph=%d\nname=%s\n", id, clean(lb.name)))     -- ph=：id= 是命令自己的编号
    if CHAT and CHAT.add then CHAT.add(T("我（附近）", "ME (NEARBY)"), text, "me", id) end
    return true
end

-- Delete 键 / 面板"快捷语"在没连上对方时：附近能发就翻到这一页（base_chatui CHAT.open 调）
function ONLINE.openSay()
    if not ONLINE.canSay() then return false end
    ONLINE.ensurePage()
    if NETUI then NETUI.page, NETUI.sel = ONLINE.PAGE_SAY, 1 end
    return true
end

-- 收到的短语（ol_in.txt s<k>=<说话人编号>\t<短语编号>\t<昵称>\t<流水号>）
local function sayIn(line)
    local from, id, name, seq = line:match("^s%d+=(%d+)\t(%d+)\t([^\t]*)\t(%d+)$")
    if not from then return false end
    if ONLINE.saySeen[seq] then return true end
    ONLINE.saySeen[seq] = true
    local text = ONLINE.phrase(tonumber(id))
    if not text then return true end
    if CHAT and CHAT.muted and CHAT.muted() then return true end
    local who = (name ~= "" and (WORDS and WORDS.mask(name) or name)) or ("#" .. from)
    if CHAT and CHAT.add then CHAT.add((CHAT.clean and CHAT.clean(who) or who):sub(1, 48) .. T("（附近）", " (NEARBY)"), text, "peer", tonumber(id)) end
    return true
end
ONLINE.sayIn = sayIn

-- ---------------------------------------------------------------- 面板页
function ONLINE.ensurePage()
    if ONLINE.pageReg or not (UI and UI.page) then return end
    ONLINE.pageReg = true
    UI.page(ONLINE.PAGE, function(lb, tn, items, page)
        local okB, errB = pcall(ONLINE.buildPage, lb, tn, items, page)
        if not okB then out("!! 在线模式页出错：%s", tostring(errB)) end
        items[#items + 1] = { label = T("返回", "BACK"), act = page("main") }
    end, { "联机 · 附近", "ONLINE · NEARBY" })
    -- 12-21 邀请拆成二级页：附近的人（多选）+ 开房并邀请 / 邀请进我的房间
    UI.page(ONLINE.PAGE_INV, function(lb, tn, items, page)
        local okB, errB = pcall(ONLINE.buildInvPage, lb, tn, items, page)
        if not okB then out("!! 在线模式邀请页出错：%s", tostring(errB)) end
        items[#items + 1] = { label = T("返回", "BACK"), act = page(ONLINE.PAGE) }
    end, { "联机 · 邀请", "ONLINE · INVITE" })
    UI.page(ONLINE.PAGE_SAY, function(lb, tn, items, page)
        local ok, why = ONLINE.canSay()
        if not ok then items[#items + 1] = { label = T("暂时无法发送：", "CANNOT SEND NOW: ") .. tostring(why), col = COL.gray } end
        for i = 1, #ONLINE.PHRASES do
            items[#items + 1] = { id = "ph", label = i .. ". " .. ONLINE.phrase(i), col = ok and nil or COL.gray, act = function() ONLINE.say(i); if CHAT and CHAT.close then CHAT.close("点了一句") end end }
        end
        items[#items + 1] = { label = T("（邻近玩家可见；仅可发送固定短语）", "(SENT TO NEARBY PLAYERS; FIXED PHRASES ONLY)"), col = COL.gray }
        items[#items + 1] = { label = T("返回", "BACK"), act = page(ONLINE.PAGE), id = "back" }
    end, { "联机 · 附近短语", "ONLINE · NEARBY PHRASES" })
end

function ONLINE.buildPage(lb, tn, items, page)
    local on = ONLINE.on
    items[#items + 1] = { label = on and T("显示地图上的邻近玩家：开（点击关闭）", "SHOW PLAYERS NEAR YOU IN GAME: ON (CLICK TO TURN OFF)") or T("显示地图上的邻近玩家：关（点击开启）", "SHOW PLAYERS NEAR YOU IN GAME: OFF (CLICK TO TURN ON)"),
        col = on and COL.green or nil,
        act = function() local m = ONLINE.toggle(); if m then flash(m) end end }
    if on and ONLINE.pause ~= "" then
        items[#items + 1] = { label = T("（暂停：", "(PAUSED: ") .. ONLINE.pause .. T("）", ")"), col = COL.gray }
    elseif on and not ONLINE.show then
        items[#items + 1] = { label = T("（房间中：不显示邻近玩家，仍可收发邀请）", "(IN A ROOM: NOBODY SHOWN, INVITES STILL WORK)"), col = COL.gray }
    end
    -- 联机程序的状态：附近几人 / 几人连不上（打洞不通）/ 隐藏 IP 时只能桥接好友
    -- 只在有额外信息时显示（有人连不上 / 隐藏 IP / 服务器没回应等）；只是人数的话下面"邀请…（附近 N 人）"已经写了（用户 12-21）
    local st = lb.olst or ""
    local plain = st:match("^附近 %d+ 人$") or st:match("^%d+ nearby$") or st == "在线（附近没人）" or st == "Online (nobody nearby)"
    if on and ONLINE.pause == "" and st ~= "" and not plain then
        items[#items + 1] = { label = T("（", "(") .. st .. T("）", ")"), col = COL.gray }
    end
    -- 不在联机大厅：前往；在里面：离开（都会自动存档）
    local hub = ONLINE.atHub()
    if hub then
        items[#items + 1] = { label = T("离开联机大厅（自动存档）", "LEAVE THE ONLINE HALL (AUTOSAVES)"), col = COL.green,
            act = function() local m = ONLINE.leaveHub(); if m then flash(m) end end }
    elseif hub == false then
        items[#items + 1] = { label = T("前往联机大厅（自动存档）", "GO TO THE ONLINE HALL (AUTOSAVES)"), col = COL.green,
            act = function() local m = ONLINE.goHub(); if m then flash(m) end end }
    end
    if on then
        local near = ONLINE.nearList()
        local n, busy = #near, 0
        for _, g in ipairs(near) do if g.inRoom then busy = busy + 1 end end
        items[#items + 1] = { label = string.format(T("邀请…（附近 %d 人）", "INVITE... (%d NEARBY)"), n),
            act = function() if NETUI then NETUI.page, NETUI.sel = ONLINE.PAGE_INV, 1 end end }
        -- 12-24 用户"附近界面看到一个人，地图里没看到他"：在房间里的人（单人开的玩法也算）只列名字、不生成替身，写明白
        if busy > 0 and ONLINE.show then
            items[#items + 1] = { id = "busy", col = COL.gray, label = busy == n and string.format(T("（%d 人在房间中，地图上不可见）", "(%d IN A ROOM, NOT SHOWN ON THE MAP)"), busy)
                or string.format(T("（其中 %d 人在房间中，地图上不可见）", "(%d OF THEM IN A ROOM, NOT SHOWN ON THE MAP)"), busy) }
        end
        items[#items + 1] = { label = T("快捷短语…", "PHRASES..."),
            act = function() if NETUI then NETUI.page, NETUI.sel = ONLINE.PAGE_SAY, 1 end end }
    end
    -- 收到的邀请
    for _, inv in ipairs(ONLINE.invites) do
        local left = math.max(0, math.floor(ONLINE.INV_KEEP - (tn - inv.at)))
        items[#items + 1] = { id = "inv", label = string.format(T("%s 邀请你加入房间 %s（%d 秒）：加入", "%s INVITES YOU TO ROOM %s (%d S): JOIN"), inv.name, inv.room, left),
            col = COL.green, act = function() ONLINE.accept(inv) end }
        items[#items + 1] = { id = "invno", label = string.format(T("　　拒绝 %s 的邀请", "    DECLINE %s"), inv.name),
            act = function() ONLINE.dropInvite(inv); flash(T("已拒绝", "DECLINED")) end }
    end
    if ONLINE.pendHost then items[#items + 1] = { label = T("正在创建房间，完成后自动发出邀请…", "OPENING A ROOM..."), col = COL.gray } end
end

-- 邀请页：附近的人（按距离，点一下选中 / 取消）+ 开房并邀请 / 邀请进我的房间
function ONLINE.buildInvPage(lb, tn, items, page)
    if not ONLINE.on then
        items[#items + 1] = { label = T("「附近」未开启，请先在上一页开启", "NEARBY IS OFF; TURN IT ON ON THE PREVIOUS PAGE"), col = COL.gray }
        return
    end
    local list = ONLINE.nearList()
    if #list == 0 then
        items[#items + 1] = { label = T("周围没有同样开启「附近」的玩家", "NOBODY NEAR YOU IN GAME HAS NEARBY ON"), col = COL.gray }
    end
    for _, g in ipairs(list) do
        local picked = ONLINE.sel[g.id] == true
        local d = g.dist and string.format(T(" · %d 米", " · %d M"), math.floor(g.dist / 100)) or ""
        local st = g.inRoom and T(" · 房间中", " · IN A ROOM") or ""
        items[#items + 1] = { label = (picked and "[√] " or "[  ] ") .. ((g.nm ~= "" and g.nm) or ("#" .. g.id)) .. d .. st,
            col = picked and COL.green or nil,
            act = function() ONLINE.sel[g.id] = (not picked) or nil end }
    end
    local n = #selIds()
    local room, why = ONLINE.roomForInvite(lb)
    local lbl, can
    if room then
        lbl = n > 0 and string.format(T("邀请选中的 %d 人加入房间 %s", "INVITE %d TO MY ROOM %s"), n, room)
                    or string.format(T("邀请加入房间 %s（请先在上方选择，可多选）", "INVITE TO MY ROOM %s (PICK ABOVE; MULTIPLE OK)"), room)
        can = n > 0
    elseif why == "none" then
        lbl = n > 0 and string.format(T("创建房间并邀请选中的 %d 人", "OPEN A ROOM AND INVITE %d"), n)
                    or T("创建房间并邀请（请先在上方选择，可多选）", "OPEN A ROOM AND INVITE (PICK ABOVE; MULTIPLE OK)")
        can = n > 0
    else
        lbl, can = T("当前房间无法邀请：", "THIS ROOM CANNOT INVITE: ") .. tostring(why), false
    end
    items[#items + 1] = { label = lbl, col = can and COL.green or COL.gray,
        act = function() local m = ONLINE.inviteSelected(); if m then flash(m) end end }
    if ONLINE.pendHost then items[#items + 1] = { label = T("正在创建房间，完成后自动发出邀请…", "OPENING A ROOM..."), col = COL.gray } end
end

-- 列表：编号 / 名字 / 距离 / 在不在房间里，按距离排
function ONLINE.nearList()
    local p1 = getP1()
    local me = nil
    if valid(p1) then pcall(function() me = p1:K2_GetActorLocation() end) end
    local list = {}
    for id, g in pairs(ONLINE.ghosts) do
        if g.aim then
            g.dist = me and math.sqrt((g.aim.X - me.X) ^ 2 + (g.aim.Y - me.Y) ^ 2) or nil
            list[#list + 1] = g
        end
    end
    table.sort(list, function(a, b) return (a.dist or 1e12) < (b.dist or 1e12) end)
    return list
end

-- ---------------------------------------------------------------- 在线替身
local function ghostHide(g, why)
    if g.tag then G.nameTagRemove(g.tag); g.tag = nil end
    if valid(g.pup) then PUPPOOL.hide(g.pup); out("在线模式：收起 #%s %s（%s）", tostring(g.id), tostring(g.nm or ""), why) end
    g.pup, g.lookKey, g.mtNow = nil, nil, nil
end

function ONLINE.dropAll(why)
    for id, g in pairs(ONLINE.ghosts) do ghostHide(g, why); ONLINE.ghosts[id] = nil end
    ONLINE.sel = {}
end

local function hideAll(why) for _, g in pairs(ONLINE.ghosts) do ghostHide(g, why) end end

-- 换世界：旧替身随旧世界没了，引用一律扔掉（不碰对象）
function ONLINE.forgetWorld()
    for _, g in pairs(ONLINE.ghosts) do
        if g.tag then pcall(G.nameTagRemove, g.tag) end
        g.tag, g.pup, g.lookKey, g.mtNow = nil, nil, nil, nil
    end
    ONLINE.store = {}
end

local function parseBlob(b)
    local t = {}
    for k, v in tostring(b or ""):gmatch("([%w_]+)=([^;]*)") do t[k] = v end
    return t
end

-- 武器配置路径太长，发的时候 /Game/PBZContent/ 缩成 ~
local function packPath(p) return p and (p:gsub("^/Game/PBZContent/", "~")) or "" end
local function unpackPath(p) if not p or p == "" then return nil end return (p:gsub("^~", "/Game/PBZContent/")) end

local function ghostSpawn(g)
    local pos = { X = g.aim.X, Y = g.aim.Y, Z = g.aim.Z + 30.0 }
    local pup = PUPPOOL.spawn(ONLINE.store, "ol" .. g.id, pos, { what = "online" })
    if not valid(pup) then return false end
    g.pup = pup
    PUPPOOL.faction(pup, "Faction.Player")      -- 友方：打不到、锁不上
    -- 不挡路：胶囊对角色（Pawn 通道）忽略，脚下照样站得住
    pcall(function()
        local cap = pup.CapsuleComponent
        if valid(cap) then cap:SetCollisionResponseToChannel(2, 0) end
    end)
    g.cm = pup.CharacterMovement
    g.lookKey, g.mtNow, g.yawSet = nil, nil, nil
    if G.setYaw and g.aim.yaw then G.setYaw(pup, g.aim.yaw) end
    out("在线模式：生成 #%s %s", tostring(g.id), tostring(g.nm or ""))
    return true
end

-- 皮肤 / 武器：变了才换（同 1v1 替身的 §109 / 换装那套，只是不跟 NET 绑）；换完 3 秒补一次（替身蓝图可能按本机存档刷回去）
local function ghostDress(g, tn)
    local lk = g.look
    if not lk then return end
    local key = table.concat({ lk.of or "", lk.wc or "", lk.ws or "", lk.ar or "" }, "|")
    if key == g.lookKey and not (g.lookAgain and tn >= g.lookAgain) then return end
    local first = key ~= g.lookKey
    g.lookKey, g.lookAgain = key, first and (tn + 3.0) or nil
    local L = G.LO
    if not L then return end
    local o = L.decodeOutfitStr and L.decodeOutfitStr(lk.of) or nil
    if not o and lk.of then
        local a, b, c = tostring(lk.of):match("^([%w_%-]+):([%d%-]+):([01%-])$")
        if a then
            o = { outfit = (L.outfitOk and L.outfitOk(a)) and a or nil, skin = tonumber(b) }
            if c == "1" then o.hat = true elseif c == "0" then o.hat = false end
        end
    end
    if o and (o.outfit or o.skin) and L.applyOutfit then pcall(L.applyOutfit, g.pup, o.outfit, o.skin, o.hat) end
    local cwc = g.pup["Character Weapons Component"]
    if valid(cwc) and L.config then
        local function put(slot, path)
            path = unpackPath(path)
            if not path or (L.heldConfig and L.heldConfig(g.pup, slot, cwc) == path) then return end
            local cfg, why = L.config(path)
            if not cfg then
                if why == "pending" then g.lookAgain = tn + 0.5 end      -- 配置里的技能还没加载完：0.5 秒后再试
                return
            end
            local idx = 0
            pcall(function() idx = math.max(cwc:GetCurrentWeaponIndex(slot, false) or 0, 0) end)
            pcall(function() cwc:SetSlotWeapon(slot, idx, cfg) end)
        end
        if L.slot then put(L.slot(), lk.wc) end
        if L.slotShachi then put(L.slotShachi(), lk.ws) end
        if lk.ar == "1" or lk.ar == "0" then pcall(function() cwc:SetArmed(L.slot(), lk.ar == "1") end) end
    end
    if first then out("在线模式：#%s 换外观 %s / %s", tostring(g.id), tostring(lk.of), tostring(lk.wc)) end
end

local function ghostPos(g, tn)
    local a = g.aim
    if tn - (g.posAt or -1e9) < ONLINE.POS_EVERY then return end
    g.posAt = tn
    local ok, cur = pcall(function() return g.pup:K2_GetActorLocation() end)
    if not ok or not cur then return end
    local age = math.min(math.max(tn - a.at, 0), 0.5)
    local tx, ty = a.X + a.vx * age, a.Y + a.vy * age
    local dx, dy = tx - cur.X, ty - cur.Y
    local vx, vy
    if dx * dx + dy * dy > ONLINE.SNAP ^ 2 or math.abs(a.Z - cur.Z) > 300.0 then
        pcall(function() g.pup:K2_SetActorLocation({ X = tx, Y = ty, Z = a.Z + 20.0 }, false, {}, true) end)
        vx, vy = a.vx, a.vy
    else
        vx, vy = a.vx + dx * 2.0, a.vy + dy * 2.0
        local sp = math.sqrt(vx * vx + vy * vy)
        if sp > 1200.0 then vx, vy = vx / sp * 1200.0, vy / sp * 1200.0 end
    end
    if valid(g.cm) then pcall(function() local vz = g.cm.Velocity.Z; g.cm.Velocity = { X = vx, Y = vy, Z = vz } end) end
    local sp = math.sqrt(vx * vx + vy * vy)
    g.feed = sp > 30.0 and { dir = { X = vx / sp, Y = vy / sp, Z = 0.0 }, scale = math.min(1.0, sp / 600.0) } or nil
    if a.yaw and (not g.yawSet or math.abs((a.yaw - g.yawSet + 180) % 360 - 180) > 3.0) and G.setYaw then
        g.yawSet = a.yaw
        G.setYaw(g.pup, a.yaw)
    end
end

local function ghostMontage(g, tn)
    local mt = g.aim.mt or ""
    if mt == (g.mtNow or "") then return end
    if mt == "" then
        -- 对方没在放了：自己这边还在放就掐掉（不留着循环动作）
        g.mtEmptyAt = g.mtEmptyAt or tn
        if tn - g.mtEmptyAt > 0.3 then
            if G.cutMontage then pcall(G.cutMontage, g.pup) end
            g.mtNow = ""
        end
        return
    end
    g.mtEmptyAt = nil
    if tn - ONLINE.mtAt < ONLINE.MT_GAP then return end
    ONLINE.mtAt = tn
    g.mtNow = mt
    local asset = G.montageByName and G.montageByName(mt) or nil
    if asset and valid(asset) then pcall(G.playOn, g.pup, asset) end
end

local function placeTag(g, pc, hide)
    if not g.tag then
        g.tag = G.nameTagNew(pc, false)
        if not g.tag then return end
    end
    G.nameTagSet(g.tag, (g.nm ~= "" and g.nm) or ("#" .. tostring(g.id)))
    local ok, l = pcall(function() return g.pup:K2_GetActorLocation() end)
    G.nameTagPlace(g.tag, pc, (ok and l and not hide) and { X = l.X, Y = l.Y, Z = l.Z + ONLINE.TAG_UP } or nil)
end

-- 12-24 附近的人进出名单 / 进出房间各记一行（只在变化时）：查"名单里有、地图上没有"用
local function noteGhost(g, p1)
    if g.noted == g.inRoom then return end
    local first = g.noted == nil
    g.noted = g.inRoom
    local d = "?"
    pcall(function()
        local l = p1:K2_GetActorLocation()
        d = string.format("%.0f", math.sqrt((g.aim.X - l.X) ^ 2 + (g.aim.Y - l.Y) ^ 2) / 100)
    end)
    out("在线模式：附近%s #%s %s（%s 米，%s）", first and "多了" or "的", tostring(g.id), tostring(g.nm or ""), d,
        g.inRoom and "在房间里，不生成替身" or "不在房间里")
end

-- 联机程序回的附近玩家 / 邀请（ol_in.txt 变了才解析）
local function readIn(tn)
    local rev = PIPE.rev and PIPE.rev["ol_in.txt"] or 0
    if rev == ONLINE.rev then
        -- 联机程序只在内容变了才换 ol_in.txt：对方站着不动 / 在房间里（每秒报一次、内容不变）时这里收不到新的一份，
        -- 但他还在名单里。名单里的人照样算"刚见过"，不然 3 秒后被当成走了（替身一闪一闪、房间里的人从邀请列表消失）
        for id in pairs(ONLINE.listed or {}) do local g = ONLINE.ghosts[id]; if g then g.seen = tn end end
        return
    end
    ONLINE.rev = rev
    ONLINE.listed = {}
    local body = PIPE.blob and PIPE.blob["ol_in.txt"] or ""
    ONLINE.MAX = math.max(1, math.min(ONLINE.MAX_HARD, tonumber(("\n" .. body):match("\nmax=(%d+)")) or 8))
    local n, invs = 0, {}
    for line in body:gmatch("[^\n]+") do
        local id, b = line:match("^p%d+=(%d+)\t(.*)$")
        if id and n < ONLINE.MAX then
            n = n + 1
            local t = parseBlob(b)
            local x, y, z = tonumber(t.x), tonumber(t.y), tonumber(t.z)
            if x and y and z then
                local g = ONLINE.ghosts[id] or { id = id }
                ONLINE.ghosts[id] = g
                g.nm = WORDS and WORDS.mask(t.nm or "") or t.nm or ""
                g.seen = tn
                ONLINE.listed[id] = true
                g.inRoom = t.r == "1"
                g.aim = { X = x, Y = y, Z = z, vx = tonumber(t.vx) or 0, vy = tonumber(t.vy) or 0, yaw = tonumber(t.yw), mt = t.mt or "", at = tn }
                if t.of or t.wc or t.ws then     -- 外观每 2 秒才带一次：合并记住
                    g.look = g.look or {}
                    if t.of then g.look.of = t.of end
                    if t.wc then g.look.wc = t.wc end
                    if t.ws then g.look.ws = t.ws end
                    if t.ar then g.look.ar = t.ar end
                end
            end
        end
        if line:sub(1, 1) == "s" then sayIn(line) end
        local from, room, name, at = line:match("^i%d+=(%d+)\t([%w_%-]+)\t([^\t]*)\t(%d+)$")
        if from then invs[#invs + 1] = { from = from, room = room, name = (name ~= "" and (WORDS and WORDS.mask(name) or name)) or ("#" .. from), stamp = at } end
        local sent, seq = line:match("^inv=(%-?%d+)@(%d+)$")
        if sent and ONLINE.invWait and seq ~= ONLINE.invSeqSeen then
            ONLINE.invSeqSeen = seq
            local k = tonumber(sent) or 0
            flash(k > 0 and string.format(T("邀请已送达 %d 人，等待确认", "INVITE DELIVERED TO %d"), k)
                or T("邀请未送达（对方已远离或关闭「附近」）", "INVITE NOT DELIVERED (MOVED AWAY / NEARBY OFF)"))
            ONLINE.invWait = nil
        end
    end
    -- 收到的邀请：新的提示一次；拒绝过的不再列
    local keep = {}
    for _, inv in ipairs(invs) do
        local k = inv.from .. "|" .. inv.room
        if not (ONLINE.dismissed and ONLINE.dismissed[k]) then
            local old
            for _, x in ipairs(ONLINE.invites) do if x.from == inv.from and x.room == inv.room then old = x end end
            inv.at = old and old.at or tn
            keep[#keep + 1] = inv
            if not ONLINE.seenInv[k .. "|" .. inv.stamp] then
                ONLINE.seenInv[k .. "|" .. inv.stamp] = true
                out("在线模式：%s 邀请进房间 %s", inv.name, inv.room)
                notice(string.format(T("%s 邀请你加入房间", "%s INVITES YOU TO A ROOM"), inv.name),
                    (UI and UI.skin and UI.skin.want()) and T("Home → 江湖 → 加入（10 分钟内有效）", "HOME → PLAYERS → JOIN (WITHIN 10 MIN)") or T("Home → 标题栏「附近」→ 加入（10 分钟内有效）", "HOME → TITLE BAR NEARBY → JOIN (WITHIN 10 MIN)"), 5.0)
            end
        end
    end
    ONLINE.invites = keep
end

-- 本机这一包
local function myBlob(p1, lb, room)
    local ok, l = pcall(function() return p1:K2_GetActorLocation() end)
    if not ok or not l then return nil end
    local yaw = 0
    pcall(function() yaw = p1:K2_GetActorRotation().Yaw end)
    local vx, vy = 0, 0
    pcall(function() local v = p1:GetVelocity(); vx, vy = v.X, v.Y end)
    local area = G.mapName and G.mapName(p1) or nil
    if not area or area == "" then return nil end
    -- 联机大厅和悲泣溪谷是同一张图、水平只差几十米（高度差约 20 公里），服务器只看水平距离会把两边的人混在一起：大厅单独算一张图
    if ONLINE.inHub(area, l) then area = area .. "_hall" end
    local mt = room and "" or (G.montageOf and G.montageOf(p1) or "")
    local b = string.format("nm=%s;x=%d;y=%d;z=%d;yw=%d;vx=%d;vy=%d;mt=%s", clean(lb.name), math.floor(l.X), math.floor(l.Y), math.floor(l.Z),
        math.floor(yaw), math.floor(vx), math.floor(vy), clean(mt))
    if room then b = b .. ";r=1" end
    ONLINE.nSent = ONLINE.nSent + 1
    if not room and ONLINE.nSent % ONLINE.LOOK_EVERY == 1 then
        local L = G.LO
        if L then
            local of = L.encodeOutfit and L.encodeOutfit(p1) or nil
            if not of and L.outfitOf then
                local o = L.outfitOf(p1)
                if o then of = string.format("%s:%s:%s", (L.outfitOk and L.outfitOk(o.outfit)) and o.outfit or "-", o.skin and tostring(o.skin) or "-", o.hat == true and "1" or o.hat == false and "0" or "-") end
            end
            if of then b = b .. ";of=" .. clean(of) end
            local okW, wc = pcall(L.heldConfig, p1, L.slot and L.slot() or nil)
            if okW and wc then b = b .. ";wc=" .. clean(packPath(wc)) end
            local okS, ws = pcall(L.heldConfig, p1, L.slotShachi and L.slotShachi() or nil)
            if okS and ws then b = b .. ";ws=" .. clean(packPath(ws)) end
            local okA, ar = pcall(L.armed, p1)
            if okA and ar ~= nil then b = b .. ";ar=" .. (ar and "1" or "0") end
        end
    end
    return string.format("on=1\narea=%s\nx=%d\ny=%d\nb=%s\n", clean(area), math.floor(l.X / 100), math.floor(l.Y / 100), b)
end

-- 主循环每拍（世界稳了之后）
function ONLINE.tick(p1, tn)
    ONLINE.ensurePage()
    local lb = lobby(tn)
    local why = ONLINE.blocked(lb)
    local act = why == ""
    local room = act and inRoom(lb)
    local show = act and not room
    if act ~= ONLINE.active then
        ONLINE.active = act
        if not act then
            if PIPE and PIPE.on then PIPE.putUp("ol_out.txt", "on=0\n") end
            ONLINE.dropAll(why == "off" and "关掉了" or ("暂停：" .. why))
            ONLINE.invites, ONLINE.pendHost, ONLINE.saySeen = {}, nil, {}
            out("在线模式：暂停（%s）", why == "off" and "关" or why)
        else
            out("在线模式：开始")
        end
    end
    if show ~= ONLINE.show then
        ONLINE.show = show
        if act and not show then hideAll("进房间了"); out("在线模式：在房间里，只报位置供邀请") end
    end
    ONLINE.pause = act and "" or why
    if not act then return end
    -- 为了邀请开的房：房间号下来就发；等太久放弃
    local ph = ONLINE.pendHost
    if ph then
        local r = ONLINE.roomForInvite(lb)
        if r and lb.role == "host" then
            ONLINE.pendHost = nil
            sendInvite(r, ph.ids, lb)
            flash(string.format(T("房间 %s 已创建，已向 %d 人发出邀请", "ROOM %s READY, INVITED %d"), r, #ph.ids))
        elseif tn - ph.at > ONLINE.HOST_WAIT then
            ONLINE.pendHost = nil
            flash(T("房间创建失败，邀请未发出（详见联机面板提示）", "COULD NOT OPEN A ROOM, NO INVITES SENT"), COL.orange)
            out("在线模式：等房间号超时（%s / %s），邀请没发", tostring(lb.role), tostring(lb.room))
        end
    end
    if tn - ONLINE.sentAt >= (room and ONLINE.ROOM_EVERY or ONLINE.SEND_EVERY) then
        ONLINE.sentAt = tn
        local text = myBlob(p1, lb, room)
        if text then PIPE.putUp("ol_out.txt", text) end
        if PIPE.poll then PIPE.poll() end
    end
    readIn(tn)
    local pc = G.getP1PC and G.getP1PC() or nil
    local hide = UIM and UIM.hideMod and UIM.hideMod() or false
    local mp = next(ONLINE.ghosts) ~= nil and BASEHOOK and BASEHOOK.mp
    local solo = mp and mp.inSolo and mp.inSolo() or false      -- 12-29 我在打单人局：附近的人只留在名单里，不生成替身
    for id, g in pairs(ONLINE.ghosts) do
        noteGhost(g, p1)
        if tn - (g.seen or -100) > ONLINE.GONE_SEC then
            if not g.pup then out("在线模式：附近少了 #%s %s（走远 / 关了；没有替身）", tostring(id), tostring(g.nm or "")) end
            ghostHide(g, "走远 / 关了")
            ONLINE.ghosts[id] = nil
            ONLINE.sel[id] = nil
        elseif not show or g.inRoom or solo then
            if g.pup then ghostHide(g, not show and "我在房间里" or g.inRoom and "对方进房间了" or "我在打单人局") end
        else
            if not valid(g.pup) and tn >= (g.retryAt or 0) then
                g.retryAt = tn + 2.0
                if ghostSpawn(g) then g.spawnFail = nil
                else        -- 每 2 秒试一次：第 1 次和之后每 30 次记一行
                    g.spawnFail = (g.spawnFail or 0) + 1
                    if g.spawnFail % 30 == 1 then out("!! 在线模式：#%s %s 的替身没生成出来（第 %d 次，2 秒后再试）", tostring(id), tostring(g.nm or ""), g.spawnFail) end
                end
            end
            if valid(g.pup) then
                local okD, errD = pcall(function()
                    ghostPos(g, tn)
                    if g.feed then g.pup:AddMovementInput(g.feed.dir, g.feed.scale, true) end
                    ghostMontage(g, tn)
                    ghostDress(g, tn)
                    if valid(pc) then placeTag(g, pc, hide) end
                end)
                if not okD then
                    g.errN = (g.errN or 0) + 1
                    if g.errN <= 3 then out("!! 在线模式：驱动 #%s 出错：%s", tostring(id), tostring(errD)) end
                    if g.errN >= 30 then ghostHide(g, "连续出错"); ONLINE.ghosts[id] = nil end
                end
            end
        end
    end
    -- 过期的邀请
    for i = #ONLINE.invites, 1, -1 do
        if tn - ONLINE.invites[i].at > ONLINE.INV_KEEP then ONLINE.dropInvite(ONLINE.invites[i]) end     -- 记成处理过：联机程序那边晚一点删时不再列回来
    end
end

ONLINE.init()
return ONLINE
end
