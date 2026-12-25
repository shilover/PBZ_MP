-- base_chatui.lua —— 从 main.lua 原样搬出来的一段：§112 快捷语 / 面板拖动条 / §85 AI 开房等真人 / 探针（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local VERSION, NET_DIR, ST, NET, MATCH, out, G, full = P__.VERSION, P__.NET_DIR, P__.ST, P__.NET, P__.MATCH, P__.out, P__.G, P__.full
local pathOf, valid, try, rawProp, shortName, short, sameObj, eachArr = P__.pathOf, P__.valid, P__.try, P__.rawProp, P__.shortName, P__.short, P__.sameObj, P__.eachArr
local getP1PC, getP1, puppet, gstat, now, attrOf, hpOf, setAttr = P__.getP1PC, P__.getP1, P__.puppet, P__.gstat, P__.now, P__.attrOf, P__.hpOf, P__.setAttr
local activeAbilities, equipWeapon, mapName, fileWrite, fileReadKV, REL, PROBE, DEAD_HP = P__.activeAbilities, P__.equipWeapon, P__.mapName, P__.fileWrite, P__.fileReadKV, P__.REL, P__.PROBE, P__.DEAD_HP
local LOST_SEC, ARENA_FILE, savedByBreakRegen, refill, lockSelf, unlockSelf, fallDown, holdStep = P__.LOST_SEC, P__.ARENA_FILE, P__.savedByBreakRegen, P__.refill, P__.lockSelf, P__.unlockSelf, P__.fallDown, P__.holdStep
local langPoll, T, textActor, COL_LABEL, COL_WHITE, COL_GRAY, COL_GREEN, COL_RED = P__.langPoll, P__.T, P__.textActor, P__.COL_LABEL, P__.COL_WHITE, P__.COL_GRAY, P__.COL_GREEN, P__.COL_RED
local COL_ORANGE, HUD, HUD_PX, hudLog, showHud, umgRoot, umgSet, placeText = P__.COL_ORANGE, P__.HUD, P__.HUD_PX, P__.hudLog, P__.showHud, P__.umgRoot, P__.umgSet, P__.placeText
local syncFaction, PP, matchRows, TOAST_SEC, TOAST_OF, wireUpdate, enter, startMatchNow = P__.syncFaction, P__.PP, P__.matchRows, P__.TOAST_SEC, P__.TOAST_OF, P__.wireUpdate, P__.enter, P__.startMatchNow
local sessionRole, MAPGO, MAPGO_ARM_SEC, followHost, lobbyStep, UI, NETUI, clipText = P__.sessionRole, P__.MAPGO, P__.MAPGO_ARM_SEC, P__.followHost, P__.lobbyStep, P__.UI, P__.NETUI, P__.clipText
local lobbyAlive, netuiRead, netuiCmd, netuiEnsure, GUI, editCommit, editEnd, inputMode = P__.lobbyAlive, P__.netuiRead, P__.netuiCmd, P__.netuiEnsure, P__.GUI, P__.editCommit, P__.editEnd, P__.inputMode
local netuiFlash, netuiTargets, perPage, roomPages, netuiStatus, netuiRows, BG_DOWN, BG_HOVER = P__.netuiFlash, P__.netuiTargets, P__.perPage, P__.roomPages, P__.netuiStatus, P__.netuiRows, P__.BG_DOWN, P__.BG_HOVER
local BG_NONE, BG_OFF, BG_ROW, BG_SEL, guiBg, guiClicked, guiLabel, guiRoot = P__.BG_NONE, P__.BG_OFF, P__.BG_ROW, P__.BG_SEL, P__.guiBg, P__.guiClicked, P__.guiLabel, P__.guiRoot
local guiVis, netuiSetOpen = P__.guiVis, P__.netuiSetOpen
-- ---- §112 房内聊天 → §250.4 快捷语（TASK_0.34 §2.5，用户 2026-11-12 定："聊天只保留固定短语，去掉自由文本输入 / 粘贴"）。
-- 协议：只传短语编号 REL.send("chatq", "<id>")，不传文本；收方按自己的表渲染，编号不在表里就丢。旧版发来的 "chat" 自由文本只计数不显示。
-- 限流：发 / 收各自每 2 秒 1 条、每分钟 10 条，超了丢。可静音（系统设置 / 快捷语页"不看对手的快捷语"，存 rules.txt qmute=）；
-- 拉黑的对手（lobby.txt op1 已拉黑）发来的不显示。不落盘、日志只记编号不记文字。
-- 发：Delete 键（Insert 被 BPModLoaderMod 占，F 键全满）或面板"快捷语…"→ 面板翻到快捷语页，点一句就发。
-- 显示：屏幕左下角最近 CHAT.LINES 条，每条 CHAT.SHOW_SEC 秒后藏起来；面板开着时一直显示最近几条。
-- 字挂在屏幕文字那层（HUD.w）上：游戏暂停时跟着藏，换地图后 HUD 重建、这里跟着重建。
-- 全局表（主代码块的 local 已满 200 个）
CHAT = { log = {}, HIST = 30, LINES = 6, SHOW_SEC = 15, MAX_BYTES = 150, X = 0.015, Y = 0.80, SIZE = 0.55,
         RATE_GAP = 2.0, RATE_MIN = 10,          -- 每 2 秒 1 条、每 60 秒 10 条（发、收各算）
         sentAt = {}, recvAt = {}, mute = nil, textWarned = nil,
         COL_ME = { R = 150, G = 205, B = 255, A = 255 }, COL_SYS = { R = 255, G = 140, B = 40, A = 255 } }

-- 固定短语表（中性；这是模组作者提供的内容，别放嘲讽 / 地域 / 人身 / 广告）。编号就是下标，两边同一版才对得上；
-- 加新句只能往后追加，不能改旧句的位置
CHAT.PHRASES = {
    { "你好，请多指教", "HI, GOOD LUCK" }, { "打得好", "WELL PLAYED" }, { "GG", "GG" },
    { "再来一局？", "REMATCH?" }, { "等我一下", "WAIT A SEC" }, { "准备好了", "READY" },
    { "我这边网有点卡", "LAGGING ON MY SIDE" }, { "抱歉", "SORRY" }, { "谢谢", "THANKS" },
    { "好险", "CLOSE ONE" }, { "可惜", "SO CLOSE" },
}
function CHAT.phrase(id) local p = CHAT.PHRASES[id]; return p and T(p[1], p[2]) or nil end

-- 一行文字：去掉控制字符和首尾空白；超过 MAX_BYTES 字节按 UTF-8 字边界截断（中文一个字 3 字节）。只给系统提示 / 昵称用
function CHAT.clean(s)
    s = tostring(s or ""):gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #s <= CHAT.MAX_BYTES then return s end
    local n = CHAT.MAX_BYTES
    while n > 0 do
        local b = s:byte(n + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end     -- 下一个字节不是续字节：在这里切是完整的字
        n = n - 1
    end
    return s:sub(1, n)
end

-- kind = me / peer / sys；id 有就只记编号（文字不进日志）
function CHAT.add(who, text, kind, id)
    CHAT.log[#CHAT.log + 1] = { who = who, text = text, kind = kind, at = os.time() }
    while #CHAT.log > CHAT.HIST do table.remove(CHAT.log, 1) end
    if id then out("【快捷语】%s#%d", who and (who .. " ") or "", id) else out("【聊天】%s", text) end
end

-- 能发：联机程序活着、连上了真人（本地 AI 不算）
function CHAT.can(lb)
    return lb and lobbyAlive(lb) and lb.connected == "1" and lb.mode ~= "ai"
end

-- 限流：list 里记最近的时间，返回 true = 这一条放行（并记下来）
function CHAT.allow(list, tn)
    local keep = {}
    for _, t in ipairs(list) do if tn - t < 60 then keep[#keep + 1] = t end end
    if #keep > 0 and tn - keep[#keep] < CHAT.RATE_GAP then return false, keep end
    if #keep >= CHAT.RATE_MIN then return false, keep end
    keep[#keep + 1] = tn
    return true, keep
end

-- 静音开关：存 rules.txt 的 qmute=（只动自己的键）
CHAT.RULES_FILE = NET_DIR .. "/rules.txt"
function CHAT.muted()
    if CHAT.mute == nil then
        local t = fileReadKV(CHAT.RULES_FILE)
        CHAT.mute = (t and t.qmute == "1") or false
    end
    return CHAT.mute
end
function CHAT.setMute(on)
    CHAT.mute = on and true or false
    PREF.set("qmute", on and 1 or 0)
end

-- 发第 id 句（面板点 / 以后的键位都走这里）
function CHAT.sendPhrase(id)
    id = tonumber(id)
    local text = id and id == math.floor(id) and CHAT.phrase(id)
    if not text then return false end
    if not CHAT.can(netuiRead(now())) then
        CHAT.add(nil, T("未连接对手，发送失败", "NOT CONNECTED, NOT SENT"), "sys")
        return false
    end
    local ok, keep = CHAT.allow(CHAT.sentAt, now())
    CHAT.sentAt = keep
    if not ok then CHAT.add(nil, T("发送过于频繁，请稍候", "TOO FAST, SLOW DOWN"), "sys"); return false end
    -- §309（11-14 实测）：多人房（全互连）的联机程序只转发 chat 事件（房主广播成 chatn "谁|内容"），chatq 编号到房主那里就丢了
    -- → 多人房里快捷语谁都收不到。多人房发短语原文：收的那边 CHAT.recvn 只认和短语表完全一样的，自由文本照样不显示
    local sm = BASEHOOK.mp
    if sm and sm.inMp and sm.inMp() then REL.send("chat", text); CHAT.echo = { text = text, at = now() } else REL.send("chatq", tostring(id)) end
    CHAT.add(T("我", "ME"), text, "me", id)
    return true
end

-- 面板"快捷语"页（NETUI.page = "phrases"）；按 Delete 也翻到这页
function CHAT.phraseItems(lb, items, page)
    if not CHAT.can(lb) then NETUI.page = "main"; return false end
    for i = 1, #CHAT.PHRASES do
        items[#items + 1] = { id = "ph", label = i .. ". " .. CHAT.phrase(i), act = function() CHAT.sendPhrase(i); CHAT.close("点了一句") end }
    end
    items[#items + 1] = { id = "mute", label = T("屏蔽对手快捷语：", "HIDE OPPONENT'S PHRASES: ") .. (CHAT.muted() and T("开", "ON") or T("关", "OFF")),
                          act = function() CHAT.setMute(not CHAT.muted()) end }
    items[#items + 1] = { label = T("（仅可发送固定短语）", "(FIXED PHRASES ONLY, NO TYPING)") }
    items[#items + 1] = { id = "back", label = T("返回", "BACK"), act = page("main") }
    return true
end

-- 对方发来的编号（REL.on.chatq）：不在表里 / 静音 / 对手已拉黑 / 太频繁 → 丢
function CHAT.recvQ(rest)
    local id = tonumber((tostring(rest or ""):match("^%s*(%d+)%s*$")))
    local text = id and CHAT.phrase(id)
    if not text then out("快捷语：收到不认识的编号 %s，忽略", tostring(rest):sub(1, 20)); return end
    if CHAT.muted() then return end
    local lb = netuiRead(now()) or {}
    if (lb.op1 or ""):sub(1, 2) == "1|" then return end      -- §174 当前对手在我的黑名单里
    local ok, keep = CHAT.allow(CHAT.recvAt, now())
    CHAT.recvAt = keep
    if not ok then return end
    local who = (lb.peername or "") ~= "" and lb.peername or T("对方", "PEER")
    CHAT.add(clipText(who, 16), text, "peer", id)
end

-- 旧版客户端发来的自由文本（REL.on.chat）：不显示、不记内容，每个对手只提示一次
function CHAT.recvText(rest)
    if CHAT.textWarned == CHAT.peer then return end
    CHAT.textWarned = CHAT.peer
    CHAT.add(nil, T("对方模组版本过低，无法显示聊天", "PEER RUNS AN OLD VERSION; TYPED CHAT IS NO LONGER SHOWN"), "sys")
end

-- Delete 键 / 面板按钮：打开快捷语窗口（CHAT.open）；点一句就关
-- mesh 多人房 / 解说房的聊天（REL.on.chatn）：谁|内容。0.34 规矩：不显示自由文本——内容必须和某条快捷语原文一致才显示，否则按旧版文本处理
function CHAT.recvn(rest)
    if not rest or rest == "" then return end
    local who, text = rest:match("^([^|]+)|(.*)$")
    if not who then who, text = "", rest end
    who = WORDS and WORDS.mask(who) or who
    local s = CHAT.clean(text)
    if s == "" then return end
    -- 12-22 双开：房主自己发的会被联机程序广播回来，左下角多一遍、还占掉 2 秒限流，对方紧接着发的那句就丢了
    local e = CHAT.echo
    if e and e.text == s and now() - e.at < 5 and who == (WORDS and WORDS.mask((netuiRead(now()) or {}).name or "") or (netuiRead(now()) or {}).name or "") then CHAT.echo = nil; return end
    -- 联机程序还不知道昵称时写"玩家2"：换成状态包里带来的昵称
    local gid = tonumber(who:match("^玩家(%d+)$"))
    local mp = BASEHOOK.mp
    if gid and mp and mp.members then
        for _, m in ipairs(mp.members()) do if m.pid == gid and m.name and m.name ~= "" and not m.isMe then who = m.name end end
    end
    local id
    for i, p in ipairs(CHAT.PHRASES) do if p[1] == s or p[2] == s then id, s = i, CHAT.phrase(i); break end end      -- 12-24 两边语言不一样也认，按自己的语言显示
    if not id then return CHAT.recvText(rest) end
    if CHAT.muted() then return end
    -- 11-17 排查补齐：房间聊天也按黑名单滤（1v1 那条看 op1；房里看发言人的名字在不在黑名单 blN 里）
    if who ~= "" then
        local lb = netuiRead(now()) or {}
        local base = who:gsub("（%d+号）$", "")
        for i = 1, tonumber(lb.bln) or 0 do
            local nick = (lb["bl" .. i] or ""):match("^[^|]*|[^|]*|(.*)$")
            if nick and nick ~= "" and (nick == who or nick == base) then return end
        end
    end
    CHAT.recvBy = CHAT.recvBy or {}      -- 每个人各算各的限流：房里两个人前后脚发，后一句不该丢
    local ok, keep = CHAT.allow(CHAT.recvBy[who] or {}, now())
    CHAT.recvBy[who] = keep
    if not ok then return end
    CHAT.add(clipText(who ~= "" and who or T("对方", "PEER"), 16), s, "peer", id)
end

function CHAT.open(fromPanel)
    if NETUI.edit then return end            -- 在输入框里按 Delete 是删字
    -- 12-22 用户"有时候点了会关闭界面，有时候不会关闭"：不管从哪里开、发没发出去，点一句就关掉回到游戏（没发出去的原因写在左下角）；
    -- 短语窗口开着时再按 Delete = 关
    if NETUI.open and not fromPanel and (NETUI.page == "phrases" or (ONLINE and NETUI.page == ONLINE.PAGE_SAY)) then CHAT.close("Delete"); return end
    local okP, paused = pcall(function() return G.menuOpen() end)     -- 11-26 游戏菜单真开着（UUU 相机 mod 的暂停不算）
    if okP and paused == true then return end
    if not CHAT.can(netuiRead(now())) then
        -- 12-21 没连上对方但开着「附近」：翻到大厅快捷短语
        if ONLINE and ONLINE.canSay and ONLINE.canSay() then
            if not NETUI.open then netuiSetOpen(true, "附近短语") end
            ONLINE.openSay()
            return
        end
        CHAT.add(nil, T("未连接对手，无法发送快捷语", "NOT CONNECTED, NO QUICK PHRASES"), "sys")
        return
    end
    if not NETUI.open then netuiSetOpen(true, "快捷语") end
    NETUI.page, NETUI.sel = "phrases", 1      -- 当场翻页，不先闪一下首页
end

function CHAT.close(why)
    netuiSetOpen(false, "快捷语" .. tostring(why or ""))
end

function CHAT.piece(cv)
    local tb = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), HUD.w.WidgetTree)
    local sl = cv:AddChildToCanvas(tb)
    sl:SetAnchors({ Minimum = { X = CHAT.X, Y = CHAT.Y }, Maximum = { X = CHAT.X, Y = CHAT.Y } })
    sl:SetAlignment({ X = 0.0, Y = 1.0 })
    sl:SetAutoSize(true)
    tb:SetVisibility(1)
    return { tb = tb, sl = sl }
end

-- 每帧（驱动循环，M4.step 之后）
function CHAT.step(tn)
    -- §116 连接断了 / 换了对手就清掉上一场的聊天（16:4x 实测：断开后打开面板，左下角还显示上一场假对手的招呼，看着像还在房间里）。
    -- 联机程序暂时没回话（lobbyAlive 假）时不动，免得聊到一半被清
    local lb = netuiRead(tn)
    if lobbyAlive(lb) then
        local key = lb.connected == "1" and (lb.peer or "?") or nil
        if key ~= CHAT.peer then
            if CHAT.peer and #CHAT.log > 0 then out("聊天：%s，清掉上一场的 %d 条", key and "换了对手" or "连接断了", #CHAT.log); CHAT.log = {} end
            CHAT.peer = key
        end
    end
    if HUD.failed then return end
    local all = NETUI.open
    local t, show = os.time(), {}
    for i = math.max(1, #CHAT.log - CHAT.LINES + 1), #CHAT.log do
        local m = CHAT.log[i]
        if all or (t - m.at < CHAT.SHOW_SEC and not UIM.hideMod()) then show[#show + 1] = m end     -- §314 1 / 2 档只在面板开着时显示
    end
    if #show == 0 then
        if CHAT.w ~= HUD.w or not CHAT.p then return end
        if HUD.gen ~= ST.mapLoads or not valid(HUD.w) then return end     -- §93 旧地图的控件不碰
        for _, p in ipairs(CHAT.p) do umgSet(p, nil) end
        return
    end
    local cv = umgRoot()
    if not cv then return end
    -- 12-21：屏幕文字那层在游戏暂停时整层藏起来，原来只有画对局 / 房间文字（showHud）时才放回来；
    -- 不在房间里（附近模式的快捷短语）没人画别的字，暂停过一次就一直藏着、要开面板才看得到 → 这里按暂停状态自己放回
    local okP, paused = pcall(function() return gstat():IsGamePaused(getP1PC()) end)
    local hideNow = okP and paused == true
    if HUD.hidden ~= hideNow then
        HUD.hidden = hideNow
        pcall(function() HUD.w:SetVisibility(hideNow and 1 or 3) end)
    end
    if CHAT.w ~= HUD.w then CHAT.w, CHAT.p = HUD.w, {} end
    local lineH = HUD_PX * CHAT.SIZE * 1.3
    for i = 1, CHAT.LINES do
        local m = show[i]
        if m and not CHAT.p[i] then CHAT.p[i] = CHAT.piece(cv) end
        local p = CHAT.p[i]
        if p then
            local s = m and ((m.who and (m.who .. "：") or "") .. m.text) or nil
            local col = m and (m.kind == "me" and CHAT.COL_ME or m.kind == "sys" and CHAT.COL_SYS or COL_WHITE) or COL_WHITE
            umgSet(p, s, col, CHAT.SIZE, -(#show - i) * lineH)
        end
    end
end

local GUI_TAB = UI.GUI_TAB     -- F4b：标签文字在 fornet_ui（注册进来的方式经 UI.addMode 加）

-- v0.26.4 用户 2026-11-05："开着 mod 的 UI，切出游戏再回来鼠标就丢了，要按 Home 关了再开"。
-- 切回窗口时游戏把输入模式改回只给游戏（指针藏起、被视口抓住），面板不知道。面板开着（不在输入）时每轮查：
-- ① 鼠标指针被关了；② 面板（和里面的按钮）丢了焦点超过 0.3 秒 → 重新放鼠标。焦点一直拿不到（GUI.focusable 但从没见过有焦点）
-- 时 ② 每 3 秒最多重放一次，免得一直抢鼠标点不了按钮。输入框自己的丢焦点由 editTick 管
GUI.mouseTick = function()      -- 表字段不占 local（M4 里 local 也快满了）
    if not (NETUI.open and GUI.on) or NETUI.edit then return end
    if PAD and PAD.active() then return end        -- 手柄：焦点本来就该在游戏窗口上
    if not GUI.fresh() then return end              -- v0.27.12 旧地图的面板：等 guiRoot 重建（§93）
    local pc = GUI.pc
    if valid(pc) then
        local okS, shown = pcall(function() return pc.bShowMouseCursor end)
        if okS and shown == false then out("鼠标面板：鼠标指针被关了，重新放出"); inputMode(false); return end
    end
    if not GUI.focusable then return end
    local okF, focus = pcall(function() return GUI.w:HasAnyUserFocus() or GUI.w:HasFocusedDescendants() end)
    if not okF then return end
    local t = now()
    if focus then GUI.lostAt, GUI.focusSeen = nil, true; return end
    if not GUI.lostAt then GUI.lostAt = t; return end
    if t - GUI.lostAt > (GUI.focusSeen and 0.3 or 3.0) then
        out("鼠标面板：焦点被抢走（切出窗口回来？），重新放出鼠标")
        GUI.focusSeen = false
        inputMode(false)            -- 里面清 GUI.lostAt
    end
end

-- §456 鼠标面板的拖动条（用户 11-26"点击切换太麻烦，改成鼠标拖动条"）：面板项带 slider = { drag = fn(比例), commit = fn(比例) }。
-- 按住那一行左右拖：整行宽度 = 最小值 … 最大值，拖的时候 drag 改显示，松手 commit。
-- 鼠标位置用 WidgetLayoutLibrary:GetMousePositionOnViewport（Slate 单位，PBZ_MC 实测鼠标坐标能读到；按钮的
-- GetCachedGeometry 读出来全是 0、不能用）；面板水平居中、宽 GUI.sizeW → 行的左右边按视口宽算。读不到就返回 nil（只剩 ± 按钮）
SLIDER = { off = false }
function SLIDER.frac()
    if SLIDER.off then return nil end
    local ok, r = pcall(function()
        local wll = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        if not valid(wll) then error("找不到 WidgetLayoutLibrary") end
        local pc = getP1PC()
        local m = wll:GetMousePositionOnViewport(pc)
        local size, scale = wll:GetViewportSize(pc), wll:GetViewportScale(pc)
        if not (m and size and type(scale) == "number" and scale > 0) then error("读不到视口") end
        local vw, w = size.X / scale, GUI.sizeW or UI.GUI_W or 640
        local left = (vw - w) / 2
        if not SLIDER.logged then
            SLIDER.logged = true
            out("§456 拖动条：鼠标 %.0f，视口宽 %.0f（缩放 %.2f），面板 %.0f–%.0f", m.X, vw, scale, left, left + w)
        end
        return math.max(0, math.min(1, (m.X - left) / w))
    end)
    if not ok then SLIDER.off = true; out("!! §456 拖动条读不到鼠标位置（%s），只能用加减按钮", tostring(r)); return nil end
    return r
end

-- 每 33ms 一次：按 NETUI.view 摆内容、查点击。点了东西就执行并结束这一轮（内容下一轮按新状态重摆）
local function guiTick(v)
    if UI.guiTickBegin then UI.guiTickBegin() end     -- 11-14 快速点击：这一拍有没有左键钩子记到的按下
    local okP, paused = pcall(function() return G.menuOpen() end)     -- 11-26 游戏菜单真开着（UUU 相机 mod 的暂停不算）
    local vis = (okP and paused == true) and 1 or 4     -- 游戏菜单打开时藏起来（同屏幕文字）
    if GUI.shownVis ~= vis then
        -- v0.26.4 游戏暂停（菜单 / 切出窗口）回来时游戏会把输入模式改回去：重新放鼠标
        if vis == 4 and GUI.shownVis == 1 and NETUI.open then inputMode(NETUI.edit and true or false); GUI.lostAt = nil end
        GUI.shownVis = vis; GUI.w:SetVisibility(vis)
    end
    if vis == 1 then return end
    if not v.edit then GUI.mouseTick() end
    if GUI.skin then UI.skin.tick(v); NETUI.items = v.items or NETUI.items; return end     -- 0.36 图形界面（base_gui.lua）
    -- 12-06 用户"在子玩法的房间菜单上也要标一下现在是什么子玩法"：在多人房里时标题后面带上这间房的玩法
    local ttl = v.title or ""
    local mp = BASEHOOK.mp
    if mp and mp.roomModeTitle then
        local okM, mt = pcall(mp.roomModeTitle, T)
        if okM and type(mt) == "string" and mt ~= "" and not ttl:find(mt, 1, true) then
            ttl = ttl .. "  【" .. mt .. "】"
        end
    end
    guiLabel(GUI.title, ttl, COL_LABEL)
    -- 12-06 右下角写模组打包的版本号
    if GUI.ver then guiLabel(GUI.ver, "PBZ_MP v" .. VERSION, COL_GRAY) end
    -- 12-21 中英切换左边的在线模式开关（独立于房间 / 玩法；开着又没在房间里时显示附近也开着的玩家）
    if GUI.online and ONLINE then
        guiVis(GUI.online, 0)
        local okL, lbl, on = pcall(ONLINE.label, netuiRead(now()) or {})
        guiLabel(GUI.online, okL and lbl or "", (okL and on) and COL_GREEN or COL_WHITE)
        guiBg(GUI.online, GUI.online.hov and BG_HOVER or BG_ROW)
        if guiClicked(GUI.online) then
            out("联机面板：点在线模式按钮，进在线模式页")
            pcall(ONLINE.openPage)
            return
        end
    end
    -- 12-17 用户截图"关闭的左边，增加一个中英切换按钮"：显示要切到的语言，点了 = 系统设置 → 界面与语言 的语言切换
    if GUI.lang then
        guiVis(GUI.lang, 0)
        guiLabel(GUI.lang, T("English", "中文"), COL_WHITE)
        guiBg(GUI.lang, GUI.lang.hov and BG_HOVER or BG_ROW)
        if guiClicked(GUI.lang) then
            out("联机面板：点中英切换（现在 %s）", T("中文", "英文"))
            netuiCmd("lang", "lang=" .. T("en", "zh") .. "\n")
            return
        end
    end
    guiLabel(GUI.close, T("关闭", "CLOSE"), COL_WHITE)
    guiBg(GUI.close, GUI.close.hov and BG_HOVER or BG_ROW)
    if guiClicked(GUI.close) then netuiSetOpen(false, "点关闭"); return end
    if v.edit then
        guiLabel(GUI.status, v.prompt or "", COL_WHITE)
        guiVis(GUI.tabBox, 1)
        guiVis(GUI.navBox, 1)
        for _, r in ipairs(GUI.rows) do guiVis(r, 1) end
        guiVis(GUI.editBox, 0)
        guiLabel(GUI.ok, T("确定", "OK"), COL_WHITE)
        guiLabel(GUI.cancel, T("取消", "CANCEL"), COL_WHITE)
        guiBg(GUI.ok, GUI.ok.hov and BG_DOWN or BG_SEL)
        guiBg(GUI.cancel, GUI.cancel.hov and BG_HOVER or BG_ROW)
        guiLabel(GUI.hint, T("回车 确定   Esc 取消   Ctrl+V 粘贴", "ENTER OK   ESC CANCEL   CTRL+V PASTE"), COL_LABEL)
        if guiClicked(GUI.ok) then editCommit(); return end
        if guiClicked(GUI.cancel) then editEnd("点取消"); return end
        return
    end
    guiVis(GUI.editBox, 1)
    guiLabel(GUI.status, v.status or "", v.col or COL_GRAY)
    -- 11-15 房间列表页面板加宽（名字长的房间看得全），别的页回到原来的宽度；只在变了时设
    local wantW = v.rooms and UI.GUI_W_ROOMS or UI.GUI_W
    if GUI.size and wantW and GUI.sizeW ~= wantW then
        GUI.sizeW = wantW
        pcall(function() GUI.size:SetMinDesiredWidth(wantW) end)
    end
    -- §141.14 "只观战"开着：点没满的房间也是观战，主机不认观战的不加入（联机程序判断）
    guiLabel(GUI.hint, v.rooms and v.noq and T("已选「仅观战」：点击房间进入观战   Esc / Home 关闭",
                                               "WATCH-ONLY IS ON: CLICK A ROOM TO WATCH IT   ESC / HOME CLOSES")
                               or v.rooms and T("点击房间加入；列表每 2 秒刷新   Esc / Home 关闭",
                                     "CLICK A ROOM TO JOIN; REFRESHES EVERY 2 S   ESC / HOME CLOSES")
                               or v.hint and T(v.hint[1], v.hint[2])     -- 注册页自己的提示（head 的 extra.hint；排位的排行榜 / 统计 / 规则页）
                               or v.priv and T("末页可撤回全部同意   Esc / Home 关闭",
                                               "PAGE THROUGH; THE LAST PAGE CAN WITHDRAW ALL CONSENT   ESC / HOME CLOSES")
                               or T("鼠标点选，或 PgUp/PgDn 选择、End 确定   Esc / Home 关闭",
                                    "CLICK TO CHOOSE; OR PGUP/PGDN + END   ESC / HOME CLOSES"), COL_LABEL)
    local items = v.items or {}
    -- 12-11 标题栏按钮（nav = "head"，任何页都行；没有就藏）：房间列表页里武林挂「排行榜」
    if GUI.head then
        local hi, hit
        for i, it in ipairs(items) do if it.nav == "head" then hi, hit = i, it end end
        guiVis(GUI.head, hit and 0 or 1)
        if hit then
            guiLabel(GUI.head, hit.label or "", hit.act and COL_WHITE or COL_GRAY)
            guiBg(GUI.head, (GUI.head.down and BG_DOWN) or (GUI.head.hov and BG_HOVER) or BG_ROW)
            if hit.act and guiClicked(GUI.head) then out("联机面板：点击「%s」", tostring(hit.label)); hit.act(); return end
        end
    end
    -- 房间列表页 / §110 排行榜页 / 统计页：上一页 / 下一页 / 返回 放进底下的翻页栏，不占行；没有的那个按钮变灰、点不了
    local paged = v.rooms or v.priv or v.paged     -- 注册页经 head 的 extra.paged 说明自己有翻页栏
    guiVis(GUI.navBox, paged and 4 or 1)
    if paged then
        local nav = {}
        for i, it in ipairs(items) do if it.nav then nav[it.nav] = { it = it, i = i } end end
        guiLabel(GUI.pageNo, string.format(T("第 %d / %d 页", "PAGE %d / %d"), v.roomPage or 1, v.pages or 1), COL_WHITE)
        -- 11-18 房间列表：进入方式做成翻页栏里的小按钮（上场 / 只观战）
        if GUI.enterMode then
            guiVis(GUI.enterMode, v.rooms and 0 or 1)
            if v.rooms then
                local w = NETUI.roomWatch == true
                guiLabel(GUI.enterMode, w and T("进入方式：仅观战", "ENTER: SPECTATE") or T("进入方式：参战", "ENTER: PLAY"), COL_WHITE)
                guiBg(GUI.enterMode, GUI.enterMode.hov and BG_HOVER or BG_ROW)
                if guiClicked(GUI.enterMode) then
                    NETUI.roomWatch = not w
                    netuiCmd("specq", "on=" .. (w and "1" or "0") .. "\n")     -- 12-21：on=1 = 上场、on=0 = 只观战（以前写反了）
                    netuiFlash(w and T("进入方式：参战", "ENTER AS: PLAY") or T("进入方式：仅观战", "ENTER AS: SPECTATE"))
                    return
                end
            end
        end
        for _, k in ipairs({ "prev", "next", "filter", "quick", "back" }) do
            local p, n = GUI[k], nav[k]
            if p then
                local it = n and n.it
                local live = it and it.act     -- §91.1 等回话时翻页栏也点不了（以前照样能点，调到空的 act 会崩）
                local text = k == "prev" and T("上一页", "PREV") or k == "next" and T("下一页", "NEXT") or k == "back" and T("返回", "BACK") or (it and it.label or "")
                local opt = k == "filter" or k == "quick"      -- 没有这一行时整个藏掉（别的按钮没有时变灰占位）
                guiVis(p, (live or (opt and it)) and 0 or (opt and 1 or 3))
                guiLabel(p, text, live and COL_WHITE or COL_GRAY)
                if live then
                    local clicked = guiClicked(p)
                    if p.entered then NETUI.sel = n.i; NETUI.selTarget = nil end
                    guiBg(p, (p.down and BG_DOWN) or (n.i == NETUI.sel and BG_SEL) or (p.hov and BG_HOVER) or BG_ROW)
                    if clicked then out("联机面板：点击「%s」", it.label); it.act(); return end
                else
                    guiBg(p, it and BG_OFF or BG_NONE)
                end
            end
        end
    end
    -- 连接方式那一行画成一排标签页；§110 统计页的种类行（it.tabs）借同一排标签页画（两者不在同一页）
    local modeAt, tabsAt
    for i, it in ipairs(items) do if it.mode then modeAt = i elseif it.tabs then tabsAt = i end end
    guiVis(GUI.tabBox, (modeAt or tabsAt) and 4 or 1)
    if tabsAt and not modeAt then
        local kt = items[tabsAt].tabs
        for i, t in ipairs(GUI.tabs) do
            local k = kt[i]
            if not k then guiVis(t, 1)
            else
                guiVis(t, 0)
                guiLabel(t, k.label, k.cur and COL_WHITE or COL_GRAY)
                guiBg(t, (k.cur and BG_SEL) or (v.busy and BG_OFF) or (t.down and BG_DOWN) or (t.hov and BG_HOVER) or BG_ROW)
                if guiClicked(t) and not k.cur and not v.busy then
                    out("联机面板：点统计种类「%s」", k.label)
                    k.act()
                    return
                end
            end
        end
    end
    if modeAt then
        local onFriends = NETUI.page == "bfriends"
        for _, t in ipairs(GUI.tabs) do
            local fr = t.mode == "friends"     -- 11-15 好友标签：不是连接方式，点了换到好友页（NETUI.pickTab）
            if fr and not NETUI.friendsTab(NETUI.lobby) or not fr and not NETUI.hasMode(t.mode) then guiVis(t, 1)     -- §98 联机程序没有这种方式：标签藏起；好友标签要桥在
            else
                guiVis(t, 0)
                local cur = fr and onFriends or not fr and not onFriends and t.mode == v.mode
                guiLabel(t, fr and NETUI.friendsName() or UI.svc(T(GUI_TAB[t.mode][1], GUI_TAB[t.mode][2])), cur and COL_WHITE or COL_GRAY)
                guiBg(t, (cur and BG_SEL) or (v.busy and BG_OFF) or (t.down and BG_DOWN) or (t.hov and BG_HOVER) or BG_ROW)
                if guiClicked(t) and not cur and not v.busy then
                    out("联机面板：点连接方式「%s」", t.mode)
                    NETUI.sel = fr and 1 or modeAt
                    NETUI.pickTab(t.mode)
                    return
                end
            end
        end
    end
    -- 11-16 项目比面板行多（房间设置页展开"战斗规则"后超过 17 行，后面几项直接看不到）：滚动窗口。
    -- 顶 / 底各留一行写"上面 / 下面还有 N 项"，点了翻一屏；键盘 / 鼠标选中的项一直在窗口里；刚展开一类时尽量整类露出来
    local nRows, nItems = #GUI.rows, #items
    local off, body = 0, nRows
    if not paged and not modeAt and not tabsAt and nItems > nRows then
        body = nRows - 2
        if GUI.scrollPage ~= NETUI.page then GUI.scrollPage, GUI.scrollOff, GUI.scrollSel = NETUI.page, 0, nil end
        off = GUI.scrollOff or 0
        local function show(k) if k then if k <= off then off = k - 1 elseif k > off + body then off = k - body end end end
        if NETUI.roomShowTo then show(NETUI.roomShowTo); NETUI.roomShowTo = nil; GUI.scrollSel = nil end
        if GUI.scrollSel ~= NETUI.sel then show(NETUI.sel); GUI.scrollSel = NETUI.sel end     -- 只在选中项变了时拉（不然点"下面还有"翻过去又被拉回）
        off = math.max(0, math.min(off, nItems - body))
        GUI.scrollOff = off
    else
        GUI.scrollPage, GUI.scrollOff, GUI.scrollSel = nil, 0, nil
    end
    for ri, r in ipairs(GUI.rows) do
        local scrolled = body < nRows
        local i = scrolled and (off + ri - 1) or ri
        local it = items[i]
        -- 11-19 用户："分割线要居中"：分隔行在按钮里居中，普通行仍靠左（只改对齐，不动坐标）
        local wantJ = (it and it.sep) and 2 or 1
        if r.s and r.just ~= wantJ then r.just = wantJ; pcall(function() r.s:SetHorizontalAlignment(wantJ) end) end
        if scrolled and (ri == 1 or ri == nRows) then
            local up = ri == 1
            local more = up and off or (nItems - off - body)
            if more <= 0 then guiVis(r, 1)
            else
                guiVis(r, 0)
                guiLabel(r, up and string.format(T("▲ 上方还有 %d 项（点击上翻）", "▲ %d MORE ABOVE (CLICK TO SCROLL UP)"), more)
                               or string.format(T("▼ 下方还有 %d 项（点击下翻）", "▼ %d MORE BELOW (CLICK TO SCROLL DOWN)"), more), COL_LABEL)
                guiBg(r, (r.down and BG_DOWN) or (r.hov and BG_HOVER) or BG_ROW)
                if guiClicked(r) then
                    GUI.scrollOff = up and math.max(0, off - body) or math.min(nItems - body, off + body)
                    return
                end
            end
        elseif not it or it.mode or it.nav or it.tabs then
            guiVis(r, 1)
        else
            guiVis(r, it.act and 0 or 3)
            if it.act then
                guiLabel(r, it.label, UI.netuiItemCol(it) or COL_WHITE)     -- 11-18 结束 / 退出类按钮红字（其余照旧白）
                local clicked = guiClicked(r)
                if r.entered then NETUI.sel = i; NETUI.selTarget = nil end    -- 鼠标移上去 = 选中（键盘接着从这里走）
                guiBg(r, (r.down and BG_DOWN) or (i == NETUI.sel and BG_SEL) or (r.hov and BG_HOVER) or BG_ROW)
                if it.slider then                                              -- §456 拖动条：按住拖改显示、松手生效
                    local f = (r.down or clicked) and SLIDER.frac() or nil
                    if f and r.down and it.slider.drag then it.slider.drag(f) end
                    if clicked then
                        NETUI.sel = i
                        if f and it.slider.commit then out("联机面板：拖动条「%s」松手（%.2f）", it.label, f); it.slider.commit(f) end
                        return
                    end
                end
                if clicked then
                    out("联机面板：点击「%s」", it.label)
                    NETUI.sel = i
                    it.act()
                    return
                end
            else
                guiLabel(r, it.label, it.col or COL_GRAY)     -- §110 说明行可以带颜色（排行榜的盟主行、错误提示）
                guiBg(r, it.off and BG_OFF or BG_NONE)
            end
        end
    end
end

-- 面板开着时每 33ms：鼠标面板画出来了返回 true（屏幕文字那边就不画面板了）
local function guiShow()
    if GUI.failed or HUD.failed or not NETUI.view then return false end
    if not guiRoot() then return false end
    local ok, err = pcall(guiTick, NETUI.view)
    if not ok and GUI.skin then      -- 0.36 图形界面出错：这次运行改用老面板，下一拍重建
        UI.skin.bad = true
        out("!! 图形界面出错：%s，改用老面板", tostring(err))
        if NETUI.edit then editEnd("图形界面出错") end
        GUI.rebuild = true
        return true
    end
    if not ok then
        GUI.failed, GUI.on = true, false
        out("!! 鼠标面板出错：%s，改用文字面板", tostring(err))
        pcall(function() GUI.w:RemoveFromParent() end)
        if NETUI.box and NETUI.box.gui then editEnd("鼠标面板出错"); NETUI.box = nil end
        inputMode(false)
        return false
    end
    return true
end

-- 两处调用（对局外 / 对局中）：面板的屏幕文字；鼠标面板画出来了就只留空表（屏幕文字收起面板）
local function netuiPanel(tn)
    local rows = netuiRows(tn)
    if guiShow() then return {} end
    return rows
end

-- 按键入口（M4.netui）：toggle / up / down / left / right / ok / enter / esc；autostart = 模组加载时调一次
local function netuiKey(what)
    local tn = now()
    if what == "autostart" then netuiEnsure("模组加载", tn); return end
    if (what == "toggle" or what == "ptoggle") and not NETUI.edit and NETUI.TIP then NETUI.TIP.kb = true end      -- 自己会开了：不用再提示
    if what == "toggle" then netuiSetOpen(not NETUI.open, "Home"); return end
    -- 用户 2026-11-08：P 也开 / 关面板；输入框里 P 是要打的字母，跳过
    if what == "ptoggle" then if not NETUI.edit then netuiSetOpen(not NETUI.open, "P") end; return end
    -- 回车 / Esc 只给输入框用（不在输入时什么都不做：回车、Esc 是游戏自己的键）
    if NETUI.edit then
        if what == "enter" then editCommit() elseif what == "esc" then editEnd("Esc") end
        return
    end
    -- §141 观战中、面板关着：PgDn / PgUp 换下一个 / 上一个视角（用户 2026-11-07："有些人没小键盘"）。L3：问一圈，谁接了谁用
    if not NETUI.open and BASEHOOK.ask("base.navKey", what) then return end
    if not NETUI.open then return end
    -- 鼠标面板开着时游戏收不到 Esc（UIOnly），Esc 关面板；文字面板时 Esc 是游戏的菜单键，不管
    if what == "esc" then if GUI.on then netuiSetOpen(false, "Esc") end; return end
    NETUI.roomsFresh = nil        -- 自己动过光标：不再自动跳到第一个房间
    NETUI.selTarget = nil         -- 自己动了光标：下一帧按新位置重新记（不然刷新时会被拉回原来那个房间）
    local it = NETUI.items[NETUI.sel]
    local skin = GUI.skin and UI.skin or nil
    if skin then
        if skin.key(what) then return end           -- 房间列表这类自己管选中的页
    elseif (what == "up" or what == "down") and NETUI.page == "rooms" and it and it.room then
        -- 房间列表页：在本页第一个房间再往上 = 上一页（顶部无筛选行时），最后一个房间再往下 = 下一页（选中第一个房间）
        local firstRoom, lastRoom = 0, 0
        for i, x in ipairs(NETUI.items) do
            if x.room then if firstRoom == 0 then firstRoom = i end; lastRoom = i end
        end
        local _, allRooms = netuiTargets(NETUI.lobby)
        local rooms = (NETUI.filterRooms and NETUI.filterRooms(allRooms)) or allRooms
        if what == "down" and NETUI.sel == lastRoom and (NETUI.roomPage or 1) < roomPages(rooms) then
            NETUI.roomPage, NETUI.sel = NETUI.roomPage + 1, firstRoom
            return
        elseif what == "up" and NETUI.sel == firstRoom and (NETUI.roomPage or 1) > 1 then
            NETUI.roomPage, NETUI.sel = NETUI.roomPage - 1, firstRoom + perPage() - 1     -- 上一页是满页：选它最后一个房间（顶上有筛选行时序号顺移）
            return
        end
    end
    if what == "up" or what == "down" then
        local d, n = what == "up" and -1 or 1, #NETUI.items
        for _ = 1, n do                     -- 跳过说明行
            NETUI.sel = (NETUI.sel - 1 + d) % math.max(n, 1) + 1
            local x = NETUI.items[NETUI.sel]
            if x and x.act and (not skin or skin.visible(x)) then break end
        end
    elseif (what == "left" or what == "right") and it and it.mode then
        NETUI.step(what == "left" and -1 or 1)
    elseif what == "ok" and it and it.act and (not skin or skin.visible(it)) then
        out("联机面板：确定「%s」", it.label)
        it.act()
    end
end

-- 面板关着、对手也没连上时：当主机在等 / 客机在连，给一行小提示（不然看不出联机程序在干什么）
local function netuiIdleRows(tn)
    local lb = netuiRead(tn)
    if not lobbyAlive(lb) or (lb.role or "none") == "none" or lb.connected == "1" then return nil end
    local st, col = netuiStatus(lb, tn)
    return { { c = st, col = col, size = 0.7, side = true }, { c = PAD and PAD.using and PAD.using() and T("[L3+R3] 联机轮盘", "[L3+R3] ONLINE WHEEL") or T("[Home] 联机面板", "[HOME] ONLINE PANEL"), col = COL_LABEL, size = 0.55, side = true } }     -- §310 常驻状态放右侧
end

-- 12-25 怎么打开联机面板：每次启动游戏，键鼠、手柄各提示一次（手里拿哪个就提示哪个），右侧显示几秒。
-- 已经自己打开过的不提示；别的提示在时让开。主菜单 / 加载时 now() 是日历时间，不算进了游戏
NETUI.TIP = { WAIT = 6.0, SEC = 10.0, ASK = 2.0, WORLD = 1e8 }
function NETUI.tipRows(tn)
    local P = NETUI.TIP
    if P.kb and (P.pad or not PAD or PAD.off) and not P.till then return nil end
    if tn > P.WORLD or not P.from or tn < P.from then      -- 主菜单，或换了世界（时钟倒退）：重新等；正显示着就下个世界再出一次
        if P.till then P[P.which], P.till = nil, nil end
        P.askAt = nil
        P.from = tn <= P.WORLD and tn or nil
        if not P.from then return nil end
    end
    if P.till and tn < P.till then
        return { { c = P.which == "pad" and T("按住 L3+R3 呼出联机轮盘", "HOLD L3+R3: ONLINE WHEEL") or T("按 Home 或 P 打开联机面板", "HOME OR P: ONLINE PANEL"),
                   col = COL_WHITE, size = 0.8, side = true } }
    end
    P.till = nil
    if tn - P.from < P.WAIT or (P.askAt and tn < P.askAt) then return nil end
    P.askAt = tn + P.ASK
    local which = PAD and PAD.using and PAD.using() and "pad" or "kb"
    if P[which] then return nil end
    P[which], P.which, P.till = true, which, tn + P.SEC
    return NETUI.tipRows(tn)
end

-- 对局外的提示：先放一次性提示（弃权 / 掉线），再是地图不一致，再是准备面板（用户定：两行，NOT READY 红、READY 绿）
local function idleRows(tn)
    local extra = FMATCH.rowsOf("idle", tn)     -- 规则来源 / 扩展的一次性提示（排位结算：一般在"胜利 / 败北"画面那几秒里到，回到自由活动时显示）
    if #extra > 0 then MATCH.toast = { rows = extra, till = tn + 6.0 } end
    if MATCH.toast then
        if tn < MATCH.toast.till then return MATCH.toast.rows end
        MATCH.toast = nil
    end
    -- §141 观战者：主机在别的地图时显示"前往主机所在地图"的提示
    if sessionRole() == "spec" and NET.since() < 1.0 and NET.rmap and NET.rmap ~= "" and NET.rmap ~= mapName(getP1()) then return MAPGO.rows(tn) end     -- §276.12
    if now() - NET.lastRecvAt >= 1.0 then return nil end
    if PP.on then return PP.rows() end     -- 只在我们的对手连着时提示（只玩 Phantom Pact 的人不受打扰）
    if NET.rmap and NET.rmap ~= "" and NET.rmap ~= mapName(getP1()) then return MAPGO.rows(tn) end   -- v0.24.1 切图提示（MAPGO 段）；§276.12 空 = 不知道
    if MAPGO.far and sessionRole() == "client" and not MATCH.role then         -- §156 同地图离得远
        local d = MAPGO.dist(getP1())
        local sub = (MAPGO.farArmAt and os.time() - MAPGO.farArmAt <= MAPGO_ARM_SEC)
            and T("再按 F1 确认", "PRESS F1 AGAIN TO CONFIRM") or T("按 F1 传送至房主身边", "F1: TELEPORT TO THE HOST")
        return { { c = string.format(T("距房主 %s 米", "%s M FROM THE HOST"), d and string.format("%.0f", d) or "?"), col = COL_ORANGE, size = 1.3 },
                 { c = sub, col = COL_LABEL } }
    end
    local function readyOf(b) return b and T("已准备", "READY") or T("未准备", "NOT READY"), b and COL_GREEN or COL_RED end
    local s1, c1 = readyOf(MATCH.ready)
    local s2, c2 = readyOf((NET.rrdy or 0) == 1)
    -- v0.14.2：标签右对齐到中线，长标签会把整行推出屏幕左边（用户截图）→ 标签只留 YOU / OPPONENT，操作提示单独一行居中
    -- v0.15.0：场地以主机为准，所以 F5 提示只给主机看
    local hint = (sessionRole() == "host" or NET.actHost()) and T("F1 准备      F2 设为场地", "F1: READY      F2: SET ARENA HERE")
                                          or T("按 F1 准备", "PRESS F1 TO READY")
    if MATCH.ready then hint = T("F1 取消准备", "PRESS F1 AGAIN TO UNREADY") end      -- 12-22 已经准备了还写"按 F1 准备"
    -- §310 准备状态是常驻信息：放右侧
    local rows = { { l = T("我方：", "YOU:"), v = s1, col = c1, side = true }, { l = T("对方：", "OPPONENT:"), v = s2, col = c2, side = true },
                   { c = hint, col = COL_LABEL, size = 0.75, side = true } }
    -- v0.25.0 版本不一致只提示、不拦（用户定）：写出对方当前版本（av= 是 v0.22.0 起才有的，没有 = 更旧）
    if NET.rav and NET.rav ~= VERSION then
        local them = NET.rav ~= "" and ("v" .. NET.rav) or T("v0.21 或更低", "v0.21 OR OLDER")
        rows[#rows + 1] = { c = string.format(T("版本不一致：我方 v%s，对方 %s", "VERSION MISMATCH: YOU v%s, OPPONENT %s"), VERSION, them),
                            col = COL_ORANGE, size = 0.6, side = true }
    end
    for _, r in ipairs(DSTAT and DSTAT.hudRows(tn) or {}) do rows[#rows + 1] = r end     -- §342 木桩 DPS（对局外也打得了）
    return rows
end

-- §85 AI 对战时开着的房间有真人进来（netRecv 看到对手的包不再带 ai=1，aiSwap = "real"）/ 真人离开后联机程序重开了 AI
-- （包里又有 ai=1 且带 aiback=，aiSwap = "ai"）：结束当前那局（对局外也弹提示），藏起旧对手的替身——lobbyStep 马上按新对手的
-- 装备 / 昵称重新生成；准备状态清掉，重新按 F1
local function aiSwapStep(p1, tn)
    local kind = NET.aiSwap
    if not kind then return end
    NET.aiSwap = nil
    local why = kind == "real" and "真人玩家加入" or "真人玩家离开"
    if kind == "real" and NET.swapAsClient then out("== 你加入了 %s 的房间，AI 对战已关闭 ==", tostring(NET.swapName or "对方"))
    elseif kind == "real" then out("== %s 加入了你的房间，AI 对战已关闭 ==", tostring(NET.swapName or "真人玩家"))
    else out("== %s 已离开房间，AI 对战已重新开始 ==", tostring(NET.swapName or "对方")) end
    if MATCH.role then
        enter(p1, "idle", tn, why)
    else
        MATCH.ready = false
        MATCH.uiSync("对手断开")                     -- §260
        MATCH.toast = { rows = TOAST_OF[why](), till = tn + TOAST_SEC }
    end
    if MATCH.autoPup and valid(puppet()) and MATCH.autoRemove then
        MATCH.autoRemove()
        MATCH.autoPup, MATCH.joined = nil, nil
    end
end

local function matchStep(p1, tn)
    if not NETUI.open and UI.skin then UI.skin.big = nil end      -- 0.36：面板关着就忘掉"这次开出来的是大界面"（base_gui.lua SK.tick）
    langPoll(tn)
    NETUI.watchPipe(tn)
    PP.poll()
    holdStep(tn)
    aiSwapStep(p1, tn)
    if TRAINCTX and TRAINCTX.restartAt then
        if not (NET.rdummy and NET.rtrainHpRegen == false and TRAINING.allowed()) then
            TRAINCTX.restartAt = nil
        elseif not MATCH.role and tn >= TRAINCTX.restartAt and tn - NET.lastRecvAt < 1 then
            TRAINCTX.restartAt = nil
            startMatchNow()
        end
    end
    -- 12-08 用户"转正时立即收尾 AI 局"：AI 对战时开的新版等人房间有人进来，会话已经换成新版房间（inMp），
    -- 手上还是和 AI 的 1v1 局 → 当场收尾（以前要等 AI 的包断 LOST_SEC 秒按"对方掉线"收，这几秒房间和 AI 局叠在一起）
    if MATCH.role and NET.rai and BASEHOOK.mp and BASEHOOK.mp.inMp and BASEHOOK.mp.inMp() then
        out("AI 对战的等人房间转正：AI 那局立即收尾（%s 第 %s 回合）", tostring(MATCH.state), tostring(MATCH.round))
        NET.swapName, NET.swapAsClient = nil, nil
        enter(p1, "idle", tn, "真人玩家加入")
        NET.rai = nil
    end
    local lost = tn - NET.lastRecvAt
    lobbyStep(p1, tn, lost)
    if MATCH.role == "client" then
        FMATCH.clientStep(p1, tn, lost, FMATCH.stepDeps)      -- F4a：状态机在 fornet_match.lua（掉线 / 跟随主机）
    elseif MATCH.role == "host" then
        if sessionRole() == "client" and not NET.actHost() and lost < 1.0 then
            enter(p1, "idle", tn, "主机回来打了")     -- §276 代主机开的局：主机回来（包里没 rly=h 了）就结束，听主机的
        else
            FMATCH.hostStep(p1, tn, lost, FMATCH.stepDeps)    -- F4a：cd → fight → rend → cd / end → idle，比分、时间到
        end
    elseif lost < 1.0 and not PP.on and sessionRole() ~= "host" then
        -- 只跟随新鲜的包：掉线后 NET.rmt 还留着对方最后一包，不判新鲜会"加入→掉线→再加入"来回跳（离线测试抓到）
        -- §276.11（移植 0.33 分支 §269.14）主机不跟随：以前客机的 mt= 永远是空的，主机跟了也没事；§276.2 起第一位会代主机开局、发 mt=，
        -- 0.33 11-13 双开实测主机交手中"回来打"，真主机同一秒把第一位的局当成"对方发起了对局"跟进去（清状态、改回合资源），再"主机结束了对局"退出。
        -- 解说模式（§236）的真主机也是 host、在观战，本来就不该跟进对局；第一位（matchhost=1）自己开局，也不跟第二位
        followHost(p1, tn)
    end

    if not MATCH.role then
        -- v0.10.1 实测：对局结束、锁血解除后幽灵继续追打，23:24:40 把玩家真打死（血量 23.5 → 0），之后一直没复活
        -- v0.17.10（2026-11-04 16:41 实测）：锁血 GE_LockHealth 在身上时 Esc 菜单打不开（Phantom Pact eval 只去掉锁血、
        -- 替身留着 → 菜单马上能开）。现在替身只在对局中敌对（syncFaction），对局外打不到人，对局外的陪练锁血关掉（LO.IDLE_LOCK）
        if LO.IDLE_LOCK and lost < 1.0 and valid(puppet()) and (hpOf(p1) or 0) > 0 then
            if (not MATCH.lock or MATCH.lockFor ~= pathOf(p1)) and tn >= (MATCH.lockRetryAt or 0) then
                out("对手已连接：进入陪练保护（锁血，不会真死）")
                if not lockSelf(p1) then MATCH.lockRetryAt = tn + 10.0 end
            end
            local hp = hpOf(p1)
            if MATCH.lock and hp and hp <= DEAD_HP then
                out("陪练中被打倒（血量 %.2f），补满", hp)
                refill(p1)
            end
        elseif MATCH.lock and (not LO.IDLE_LOCK or lost > LOST_SEC or not valid(puppet())) and not BASEHOOK.otherScene()
               and not (BASEHOOK.mp and (BASEHOOK.mp.on or BASEHOOK.mp.netp.on)) then   -- §141 观战时留着自己的锁血；混战原型 / 多人联机同样
            unlockSelf(p1, not LO.IDLE_LOCK and "对局外不锁血" or (valid(puppet()) and "对手断开" or "替身已移除"))
        end
    end

    if not MATCH.role then
        -- net-ui：联机面板开着时盖过准备提示（面板内容不写【提示】日志，操作另有日志）
        local panel = NETUI.open and netuiPanel(tn) or nil
        local rows = panel or NET.mpHudRows(tn) or idleRows(tn) or netuiIdleRows(tn) or NETUI.tipRows(tn)
        if rows and not valid(MATCH.text) then textActor(p1) end
        local tx = panel and MATCH.lastIdleTx or hudLog(rows)
        if tx ~= MATCH.lastIdleTx then
            if MATCH.lastIdleTx == nil then MATCH.lastIdleTxKey = nil end
            MATCH.lastIdleTx = tx
            -- 12-06 多人房 / 里武林的提示走这里（"剩余 28:51"每秒变）：比较时把 分:秒 换掉，只有别的字变了才记
            local key = tx and tx:gsub("%d+:%d%d", "#") or nil
            if key ~= MATCH.lastIdleTxKey then
                MATCH.lastIdleTxKey = key
                if tx then out("【提示】%s", tx) end
            end
        end
        showHud(UIM.rows(rows, panel))      -- §314 界面三态：1 / 2 档只留面板（提示照样记日志）
        placeText()
        -- 11-17 排查补齐：新版房间（多人 / 对决）交手中也把子弹时间放慢的全局时间强制回 1.0（同下面旧版 1v1 那段）
        if NET.fighting() and ST.ticks % 5 == 0 then
            local okD, d = pcall(function() return gstat():GetGlobalTimeDilation(p1) end)
            if okD and type(d) == "number" and math.abs(d - 1.0) > 0.01 then
                pcall(function() gstat():SetGlobalTimeDilation(p1, 1.0) end)
                MATCH.dilFix = (MATCH.dilFix or 0) + 1
                if MATCH.dilFix <= 5 then out("房间交手中全局时间被放慢到 %.2f（子弹时间？），已恢复 1.0 #%d", d, MATCH.dilFix) end
            end
        end
    end

    if MATCH.role then
        if MATCH.state == "cd" and ST.ticks % 3 == 0 then refill(p1) end
        if MATCH.state == "fight" then
            local hp = hpOf(p1)
            -- §165 测试用：net 目录里有 nodeath.on 就不让自己倒下（血低于一半回满），采招式数据时一回合打到底
            if NET.noDeath == nil then local f = io.open(NET_DIR .. "/nodeath.on", "r"); NET.noDeath = f ~= nil; if f then f:close() end end
            if NET.noDeath and hp then
                local mx = attrOf(p1, "Health_Max")
                if mx and hp < mx * 0.5 then
                    setAttr(p1, "Health", mx)
                    -- 判定按"回过血"截断多段累加（§155）；测试补的血不算，不然多段招后几段都记不进回报（§165.5）
                    if NET.judgeHp then NET.judgeHp = mx end
                    out("测试不死：血量 %.0f → %.0f（nodeath.on）", hp, mx)
                    hp, MATCH.fightHp = mx, mx
                end
            end
            RT.track(hp)          -- §173 本回合受到的伤害（时间到时比）
            local regen = hp and hp > DEAD_HP and MATCH.fightHp and hp ~= MATCH.fightHp and savedByBreakRegen(p1, hp, tn)
            if hp and (hp <= DEAD_HP or regen) and MATCH.dead ~= MATCH.round and not (TRAINING and TRAINING.infinite("hp")) then
                MATCH.dead = MATCH.round
                if regen then
                    out("◆ 我在第 %d 回合倒下（血量 %.2f -> %.2f：致命一刀同时破防，慈母护符补回的血不算）",
                        MATCH.round, MATCH.fightHp, hp)
                else
                    out("◆ 我在第 %d 回合倒下（血量 %.2f，被锁血钳住，没有真死）", MATCH.round, hp)
                end
                fallDown(p1, "我")
            end
            MATCH.fightHp = hp
            -- 完美闪避的子弹时间会放慢全局时间，两边时钟就对不上了：对局中强制 1.0
            if ST.ticks % 5 == 0 then
                local okD, d = pcall(function() return gstat():GetGlobalTimeDilation(p1) end)
                if okD and type(d) == "number" and math.abs(d - 1.0) > 0.01 then
                    pcall(function() gstat():SetGlobalTimeDilation(p1, 1.0) end)
                    MATCH.dilFix = (MATCH.dilFix or 0) + 1
                    if MATCH.dilFix <= 5 then out("全局时间被放慢到 %.2f（子弹时间？），已恢复 1.0 #%d", d, MATCH.dilFix) end
                end
            end
        end
        if NET.rdead == MATCH.round and MATCH.round > 0 and MATCH.pupFell ~= MATCH.round
            and (MATCH.state == "fight" or MATCH.state == "rend") then
            MATCH.pupFell = MATCH.round
            out("◆ 对方在第 %d 回合倒下", MATCH.round)
            fallDown(puppet(), "对方")
        end
        -- v0.10.0 进倒计时同一秒崩过一次；v0.10.1 的 F2 测试里文字的每一步都成功（5 次），那次崩溃原因未定。
        -- 文字变化照样写日志，崩了能对上
        local panel = NETUI.open and netuiPanel(tn) or nil
        local rows = panel or PP.warnRows() or matchRows(tn)
        if rows and not valid(MATCH.text) then textActor(p1) end
        local tx = panel and MATCH.lastTx or hudLog(rows)
        if tx ~= MATCH.lastTx then
            if MATCH.lastTx == nil then MATCH.lastTxKey = nil end      -- idleReset 清过：照常记第一行
            MATCH.lastTx = tx
            -- 12-06 里武林"剩余 28:51"这种每秒都变：比较时把 分:秒 换掉，只有别的字变了才记（里武林一局每秒一行 → 几行）
            local key = tx and tx:gsub("%d+:%d%d", "#") or nil
            if key ~= MATCH.lastTxKey then
                MATCH.lastTxKey = key
                if tx then out("【提示】%s", tx) end
            end
        end
        showHud(UIM.rows(rows, panel))      -- §314
        placeText()
    end
    syncFaction(false)
    wireUpdate()
end

-- F4a：状态机（matchStep 的主机 / 客机分支）在 fornet_match.lua；这里只给游戏那边的回调（建一次，不每帧造闭包）
FMATCH.stepDeps = {
    enter = function(p1, st, tn, why) enter(p1, st, tn, why) end,
    peerDead = function() return NET.rdead == MATCH.round end,
    timeUp = function(tn)
        if NET.rdummy then return nil end                        -- §342 木桩不按时限判负（中途从别的难度换成木桩时）
        local tw = RT.check(tn)       -- §173 时间到：受伤多的判负
        if tw then REL.send("rtime", string.format("%d %d %.0f %.0f", MATCH.id, MATCH.round, RT.info.h, RT.info.c)) end
        return tw
    end,
    matchOver = function(won) BASEHOOK.emit("base.matchOver", won, sessionRole()) end,     -- L3：观战 mod 订阅（§141.7 打完换人；§276 代主机开的不管排队）
    lostWhy = function() return REL.ended[MATCH.id] and REL.endWhy() or "对方掉线" end,
    follow = function(p1, tn) return followHost(p1, tn) end }

-- F5：把你现在站的位置和朝向存成 PvP 场地中心。之后发起对局都用它：主机在中心后方 SPAWN_D、客机在前方 SPAWN_D，面对面
local function saveArena()
    local p1 = getP1()
    if not valid(p1) then out("!! 没有玩家1"); return end
    local loc = try("sa loc", function() return p1:K2_GetActorLocation() end)
    local rot = try("sa rot", function() return p1:K2_GetActorRotation() end)
    if not (loc and rot) then return end
    local m = mapName(p1)
    -- §238 先找两个开战点：放不下就不存（射线用不了时照以前存，只是没有点位）
    local sp, why = ARN.check(p1, loc.X, loc.Y, loc.Z, rot.Yaw)
    if not sp and not (why and why.noTrace) then
        out("!! 场地没存：放不下两个开战点（%s），换个开阔平整的地方再按 F2", tostring(why and why[1]))
        MATCH.toast = { rows = { { c = T("此处无法设为场地", "CAN'T USE THIS SPOT"), col = COL_RED, size = 1.4 },
                                 { c = T(why and why[1] or "", why and why[2] or ""), col = COL_ORANGE, size = 0.8 },
                                 { c = T("请移步开阔平坦处，再按 F2", "FIND A FLAT OPEN SPOT AND PRESS F2 AGAIN"), col = COL_GRAY, size = 0.75 } },
                        till = now() + 4.0 }
        return
    end
    fileWrite(ARENA_FILE, string.format("map=%s\nx=%.1f\ny=%.1f\nz=%.1f\nyaw=%.1f\nsp=%s\n", m, loc.X, loc.Y, loc.Z, rot.Yaw, ARN.encode(sp)))
    ARN.saved, ARN.mine = nil, true                          -- 重读、马上标出来
    ARN.refresh(p1, "F2 存场地")
    out("== 场地已保存：地图 %s，中心 (%.0f, %.0f, %.0f)，朝向 %.0f。%s ==", m, loc.X, loc.Y, loc.Z, rot.Yaw,
        sp and string.format("开战点：主机（蓝）在你身后 %.0f 米、客机（橙）在你前方 %.0f 米，都检查过不卡墙", sp.d / 100.0, sp.d / 100.0)
            or ("射线用不了，没有检查开战点（" .. tostring(why and why[1]) .. "），按以前两侧各 5 米"))
    -- v0.15.0（用户："按 F5 选择场地要不要也在这里写一份"）：屏幕上确认一下
    if not MATCH.role then
        local sub = sp and (sp.d < ARN.STEPS[1] and string.format(T("场地狭小，开战距离缩短至 %.0f 米", "SPACE IS TIGHT: %.0f M APART"), sp.d * 2 / 100.0)
                or T("蓝光为房主开战点，橙光为挑战者开战点", "BLUE = HOST SPOT, ORANGE = GUEST SPOT"))
            or T("对局时双方于此处两侧就位", "BOTH PLAYERS SPAWN HERE")
        MATCH.toast = { rows = { { c = T("场地已保存", "ARENA SAVED"), col = COL_GREEN, size = 1.4 },
                                 { c = sub, col = COL_LABEL, size = 0.75 } },
                        till = now() + 3.0 }
    end
end

-- F2：药瓶探针（只读）。用户想要"每局开始药瓶补满"。药的次数不在属性集里（属性只有 UltimateCharge 之类）；
-- 存档里有 PotionCount=3、MedicineInfos.<药>.CurrentTime/MaxTime。找运行时存它们的组件 / 字段 / 补满函数
local MED_KW = { "Medicine", "Potion", "Hulu", "Gourd", "Heal", "Recover", "Refill", "Restore", "Bonfire", "Rest", "Drug" }
local function medWord(n)
    for _, k in ipairs(MED_KW) do if n:find(k) then return true end end
    return false
end

local function medProbe()
    out("========== 药瓶探针（只读）==========")
    local p1, pc = getP1(), getP1PC()
    if not valid(p1) then out("!! 没有玩家1"); return end
    PROBE.walkClass(p1, medWord, 40, 60, "[角色]")
    local okS, ps = pcall(function() return pc.PlayerState end)
    for _, e in ipairs({ { "控制器", pc }, { "PlayerState", okS and ps or nil } }) do
        if valid(e[2]) then PROBE.walkClass(e[2], medWord, 40, 60, "[" .. e[1] .. "]") end
    end
    -- 角色身上的全部组件：名字或类名带关键词的整个展开，其余只列名字
    local cls = StaticFindObject("/Script/Engine.ActorComponent")
    local okG, comps = pcall(function() return p1:K2_GetComponentsByClass(cls) end)
    out("[组件] K2_GetComponentsByClass %s", okG and "成功" or ("失败 " .. tostring(comps)))
    local names = {}
    if okG and comps then
        eachArr(comps, function(_, c)
            if valid(c) then
                local n = full(c)
                names[#names + 1] = shortName(n) or n
                if medWord(n) then PROBE.walkClass(c, nil, 60, 80, "[组件 " .. (shortName(n) or "?") .. "]") end
            end
        end)
    end
    out("[组件] 共 %d 个：%s", #names, table.concat(names, ", "))
    out("========== 药瓶探针结束 ==========")
end

-- F2：共享数据探针（只读，v0.15.1）。v0.15.0 实测（12:45:19）：玩家换武器，替身的武器被动同时没了；
-- 给替身装斩马刀，玩家身上也挂上了 GA_ZhanMa_Passive_C；用户反馈给对方上 debuff 自己也显示图标。
-- 替身 = 玩家同类角色，怀疑两者的武器 / 饰品 / buff 数据指向同一个对象。这里把两人（角色、全部组件、
-- 控制器、PlayerState）上所有对象引用读出来对比，报告：同一个组件实例、指向同一个运行时对象、互相指向对方
local SHARE_KW = { "Weapon", "Equip", "Accessor", "Buff", "Effect", "Inventory", "Talent", "Phantom", "Item",
                   "Status", "Medicine", "Skill", "Save", "Hud", "HUD", "UI" }
local function shareWord(n)
    for _, k in ipairs(SHARE_KW) do if n:find(k) then return true end end
    return false
end

-- 对象上所有 Object / Array<Object> 属性 → { [属性名] = { 完整名, ... } }。其余类型（Map/Set/Weak/结构体…）不读
local function objRefs(obj)
    local refs, n = {}, 0
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    for _ = 1, 12 do
        if not valid(c) then break end
        local cname = shortName(full(c)) or "?"
        if cname == "Object" then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local pn = "?"
                pcall(function() pn = p:GetFName():ToString() end)
                local t = PROBE.propType(p)
                local list = {}
                if t:match("^Object<") then
                    local v = rawProp(obj, pn)
                    if valid(v) then list[1] = full(v) end
                elseif t == "Array" then
                    local arr = rawProp(obj, pn)
                    if type(arr) == "userdata" and not valid(arr) then
                        eachArr(arr, function(i, e)
                            if i <= 50 and type(e) == "userdata" and valid(e) then list[#list + 1] = full(e) end
                        end)
                    end
                end
                if #list > 0 then refs[cname .. "." .. pn] = list; n = n + 1 end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return refs, n
end

-- 一个角色的"来源对象"：角色本身、全部组件、控制器、PlayerState。key 用对象名（两人的组件同名可对齐）
local function shareSources(actor)
    local src, order = {}, {}
    local function add(key, o)
        if valid(o) and not src[key] then src[key] = o; order[#order + 1] = key end
    end
    add("<角色>", actor)
    local cls = StaticFindObject("/Script/Engine.ActorComponent")
    local okG, comps = pcall(function() return actor:K2_GetComponentsByClass(cls) end)
    if okG and comps then
        eachArr(comps, function(_, c)
            if valid(c) then add(shortName(full(c)) or full(c), c) end
        end)
    end
    local okP, ctl = pcall(function() return actor:GetController() end)
    add("<控制器>", okP and ctl or nil)
    add("<PlayerState>", rawProp(actor, "PlayerState"))
    return src, order
end

-- 运行时对象（关卡里 / 临时包 / GameInstance 下）才算"共享出问题"；资产（/Game/…、/PBZCombatAsset/… 的蓝图类、数据表、GE 类）本来就共用
local function runtimeObj(fullName)
    return (fullName:find("PersistentLevel", 1, true) or fullName:find("/Engine/Transient", 1, true)
        or fullName:find("GameInstance", 1, true)) ~= nil
end

local function shareProbe()
    out("========== 共享数据探针（只读）==========")
    local p1, pup = getP1(), puppet()
    if not valid(p1) then out("!! 没有玩家1"); return end
    if not valid(pup) then out("!! 没有替身：先按 F12 造替身（或进对局）再按探针键（默认不绑，见文件末尾）"); return end
    local p1Path, pupPath = pathOf(p1), pathOf(pup)
    out("玩家1 %s", full(p1))
    out("替身  %s", full(pup))
    local s1, o1 = shareSources(p1)
    local s2, o2 = shareSources(pup)
    out("[来源] 玩家1 %d 个：%s", #o1, table.concat(o1, ", "))
    out("[来源] 替身  %d 个：%s", #o2, table.concat(o2, ", "))

    local r1, r2 = {}, {}
    local nAsset, nBad = 0, 0
    -- 1) 同名来源是不是同一个实例；替身的来源是不是挂在玩家1下面（或反过来）
    for _, k in ipairs(o2) do
        local a, b = s1[k], s2[k]
        if a and sameObj(a, b) then nBad = nBad + 1; out("!! 同一个实例 [%s]：%s", k, full(b)) end
        local bp = pathOf(b)
        if k ~= "<角色>" and bp:sub(1, #p1Path + 1) == p1Path .. "." then
            nBad = nBad + 1; out("!! 替身的 [%s] 挂在玩家1下面：%s", k, full(b))
        end
    end
    for _, k in ipairs(o1) do
        local ap = pathOf(s1[k])
        if k ~= "<角色>" and ap:sub(1, #pupPath + 1) == pupPath .. "." then
            nBad = nBad + 1; out("!! 玩家1的 [%s] 挂在替身下面：%s", k, full(s1[k]))
        end
    end
    for _, k in ipairs(o1) do r1[k] = objRefs(s1[k]) end
    for _, k in ipairs(o2) do r2[k] = objRefs(s2[k]) end

    -- 2) 每个引用：互相指向对方 / 两人指向同一个运行时对象
    local function scan(refs, selfName, otherPath, otherName)
        for k, props in pairs(refs) do
            for pn, list in pairs(props) do
                for _, f in ipairs(list) do
                    local fp = f:match("^%S+ (.+)$") or f
                    if fp == otherPath or fp:sub(1, #otherPath + 1) == otherPath .. "." then
                        nBad = nBad + 1
                        out("!! %s 的 [%s] %s → 指向%s的 %s", selfName, k, pn, otherName, short(fp))
                    end
                end
            end
        end
    end
    scan(r2, "替身", p1Path, "玩家1")
    scan(r1, "玩家1", pupPath, "替身")
    for k, props in pairs(r2) do
        local other = r1[k]
        for pn, list in pairs(props) do
            local mine = other and other[pn]
            if mine then
                local set = {}
                for _, f in ipairs(mine) do set[f] = true end
                for _, f in ipairs(list) do
                    if set[f] then
                        if runtimeObj(f) then
                            nBad = nBad + 1
                            out("!! 共用运行时对象 [%s] %s = %s", k, pn, f)
                        else
                            nAsset = nAsset + 1
                        end
                    end
                end
            end
        end
    end

    -- 3) 和武器 / 饰品 / buff / 背包 / 界面相关的来源，两人的引用全列出来（人工对比用）
    for _, pair in ipairs({ { "玩家1", o1, r1 }, { "替身", o2, r2 } }) do
        for _, k in ipairs(pair[2]) do
            if k == "<角色>" or shareWord(k) then
                for pn, list in pairs(pair[3][k] or {}) do
                    if shareWord(pn) or shareWord(k) then
                        local s = {}
                        for i, f in ipairs(list) do if i <= 8 then s[#s + 1] = short(f) end end
                        out("  [%s %s] %s = %s%s", pair[1], k, pn, table.concat(s, " | "), #list > 8 and (" …共 " .. #list) or "")
                    end
                end
            end
        end
    end
    out("共享数据探针结果：可疑 %d 处，两人共用资产 %d 处（资产共用是正常的）", nBad, nAsset)
    out("========== 共享数据探针结束 ==========")
end

-- F2 第二版（v0.15.2）：换装互相影响实验。v0.15.1 探针：两人各有自己的 Character Weapons Component /
-- BP_UIGameplayLogicComponent 实例（不是同一个对象），所以共享在更深处。这里每按一次 F2 走一步：
--   1 快照 → 给替身装斩马刀；2 快照（看玩家1变没变）→ 给玩家1装双刃；3 快照（看替身变没变）→ 玩家1装回原武器
-- 快照 = 两人武器组件的简单字段 + 无参 Get/Is 函数结果 + 正在生效的技能（被动）
local SWAP = { step = 0 }

local function snapObj(obj)
    local s = {}
    local okC, c = pcall(function() return obj:GetClass() end)
    c = okC and c or nil
    for _ = 1, 6 do
        if not valid(c) then break end
        local cname = shortName(full(c)) or "?"
        if cname == "ActorComponent" or cname == "Object" then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local n = "?"
                pcall(function() n = p:GetFName():ToString() end)
                local base = PROBE.propType(p):match("^(%w+)")
                if ({ Int = 1, Float = 1, Double = 1, Bool = 1, Byte = 1, Enum = 1, Name = 1, Str = 1, Object = 1 })[base] then
                    s["." .. n] = PROBE.fnameOrStr(rawProp(obj, n))
                elseif base == "Array" then
                    local items = {}
                    eachArr(rawProp(obj, n), function(i, e) if i <= 20 then items[#items + 1] = PROBE.fnameOrStr(e) end end)
                    s["." .. n] = "[" .. table.concat(items, ", ") .. "]"
                end
            end)
        end)
        pcall(function()
            c:ForEachFunction(function(f)
                local n = "?"
                pcall(function() n = f:GetFName():ToString() end)
                local sig = PROBE.signature(f)
                if #sig == 1 and sig[1].ret and (n:sub(1, 3) == "Get" or n:sub(1, 2) == "Is") then
                    local ok, r = pcall(function() return obj[n](obj) end)
                    if ok then s[n .. "()"] = PROBE.fnameOrStr(r) end
                end
            end)
        end)
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        c = okS and sup or nil
    end
    return s
end

local function swapSnap(tag)
    local snap = {}
    for _, e in ipairs({ { "玩家1", getP1() }, { "替身", puppet() } }) do
        local who, a = e[1], e[2]
        local t = {}
        if valid(a) then
            local wc = rawProp(a, "Character Weapons Component")
            if valid(wc) then for k, v in pairs(snapObj(wc)) do t["武器组件" .. k] = v end end
            local abs = activeAbilities(a) or {}
            local names = {}
            for n in pairs(abs) do names[#names + 1] = n end
            table.sort(names)
            t["生效技能"] = table.concat(names, " ")
        end
        snap[who] = t
    end
    out("[换装实验] 快照 %s：玩家1 %d 项，替身 %d 项", tag,
        (function() local n = 0 for _ in pairs(snap["玩家1"]) do n = n + 1 end return n end)(),
        (function() local n = 0 for _ in pairs(snap["替身"]) do n = n + 1 end return n end)())
    return snap
end

local function swapDiff(a, b, label)
    local n = 0
    for _, who in ipairs({ "玩家1", "替身" }) do
        local x, y = a[who] or {}, b[who] or {}
        local keys = {}
        for k in pairs(x) do keys[k] = true end
        for k in pairs(y) do keys[k] = true end
        local sorted = {}
        for k in pairs(keys) do sorted[#sorted + 1] = k end
        table.sort(sorted)
        for _, k in ipairs(sorted) do
            if x[k] ~= y[k] then
                n = n + 1
                out("  [%s] %s %s：%s  →  %s", label, who, k, tostring(x[k]), tostring(y[k]))
            end
        end
    end
    out("  [%s] 共 %d 处变化", label, n)
end

local function swapTest()
    local p1, pup = getP1(), puppet()
    if not (valid(p1) and valid(pup)) then out("!! 换装实验需要玩家1和替身（先按 F12）"); return end
    SWAP.step = SWAP.step + 1
    if SWAP.step == 1 then
        out("========== 换装实验 1/3（玩家1 当前武器 %s）==========", tostring(ST.p1Weapon))
        SWAP.orig = ST.p1Weapon or "Long"
        SWAP.s0 = swapSnap("初始")
        for k, v in pairs(SWAP.s0["玩家1"]) do if k:find("^武器组件") then out("  初始 玩家1 %s = %s", k, v) end end
        for k, v in pairs(SWAP.s0["替身"]) do if k:find("^武器组件") then out("  初始 替身 %s = %s", k, v) end end
        ST.pupWeapon = nil
        equipWeapon(pup, "ZhanMaBlade", "换装实验：只给替身装")
        out("下一步：等 2 秒再按 F2")
    elseif SWAP.step == 2 then
        out("========== 换装实验 2/3 ==========")
        SWAP.s1 = swapSnap("替身装斩马刀后")
        swapDiff(SWAP.s0, SWAP.s1, "替身换装的影响")
        local ok, err = pcall(function() return p1["Add Weapon And SwitchTo"](p1, FName("Double"), true, true) end)
        out("给玩家1装 Double：%s", ok and "调用成功" or ("失败 " .. tostring(err)))
        out("下一步：等 2 秒再按 F2")
    else
        out("========== 换装实验 3/3 ==========")
        local s2 = swapSnap("玩家1装双刃后")
        swapDiff(SWAP.s1, s2, "玩家1换装的影响")
        local ok, err = pcall(function() return p1["Add Weapon And SwitchTo"](p1, FName(SWAP.orig), true, true) end)
        out("玩家1装回 %s：%s", SWAP.orig, ok and "调用成功" or ("失败 " .. tostring(err)))
        out("========== 换装实验结束 ==========")
        SWAP.step = 0
    end
end

-- F2 实验（v0.10.7）：v0.10.6 探针在角色上找到无参函数 BP_RenewalPlayer_C:"Respawn Recover Attributes"()，
-- 没找到存药瓶次数的字段（存档里是 MedicineInfos.<药>.CurrentTime = 剩余次数，用户实测 FeiJiu 5→4 喝了一瓶）。
-- 存档点休息 / 复活时游戏会补满药瓶，这个函数很可能就是那一步。前后打印血量 / 杀气，药瓶数量请用户看屏幕
local function respawnRecover()
    local p1 = getP1()
    if not valid(p1) then out("!! 没有玩家1"); return end
    local hp0, sh0 = hpOf(p1), attrOf(p1, "Shachi")
    out("== 实验：Respawn Recover Attributes() ==（之前 血量 %s 杀气 %s）", tostring(hp0), tostring(sh0))
    out("  [步骤] 调用")
    local ok, err = pcall(function() p1["Respawn Recover Attributes"](p1) end)
    out("  调用%s；之后 血量 %s 杀气 %s。请看屏幕上的药瓶数量有没有回满", ok and "成功" or ("失败 " .. tostring(err)),
        tostring(hpOf(p1)), tostring(attrOf(p1, "Shachi")))
end

-- F2（v0.10.8，只读）：v0.10.7 实测 Respawn Recover Attributes 不补药瓶。PBZ.exe 字符串里有
-- ClearMedicineUseTime / RecoveryMedicineDefinitely / GetCurrentMedicineNum / GM_InfiniteMedicine 等，
-- 按函数名找到它们，打印所属类和参数；再找这些类的活实例，读带药字段（只调无参 Get/Is）
local MED_FNS = { "ClearMedicineUseTime", "RecoveryMedicineDefinitely", "GetCurrentMedicineNum", "GM_InfiniteMedicine",
                  "GM_GiveMedicine", "InitMedicines", "IncreaseMedicine", "RegenPotion", "AddMedicineAmount",
                  "UseMedicine", "GetAllMedicines" }

local function findFunctions(name)
    local res = {}
    if type(FindObjects) == "function" then
        local ok, r = pcall(function() return FindObjects(8, "Function", name, 0, 0, false) end)
        if ok and type(r) == "table" then
            for _, f in pairs(r) do if valid(f) then res[#res + 1] = f end end
            return res, "FindObjects"
        end
    end
    return res, "FindObjects 不可用"
end

local function medProbe2()
    out("========== 药瓶探针 2（只读）==========")
    local owners = {}
    for _, n in ipairs(MED_FNS) do
        local fs, how = findFunctions(n)
        out("[函数] %s：%d 个（%s）", n, #fs, how)
        for _, f in ipairs(fs) do
            local fn = full(f)
            out("    %s (%s)", fn, PROBE.sigStr(PROBE.signature(f)))
            local cls = fn:match("^%S+%s+(.-):[^:]+$")
            if cls then owners[cls] = true end
        end
    end
    for cls in pairs(owners) do
        local short = cls:match("%.([%w_]+)$") or cls
        local okA, all = pcall(function() return FindAllOf(short) end)
        local n = 0
        if okA and all then
            for _, o in pairs(all) do
                if valid(o) then
                    n = n + 1
                    if n <= 2 then
                        out("[实例] %s", full(o))
                        PROBE.walkClass(o, medWord, 60, 0, "[" .. short .. "]")
                        PROBE.walkClass(o, function(x) return x:find("Medicine") ~= nil and (x:sub(1, 3) == "Get" or x:sub(1, 2) == "Is") end,
                            0, 40, "[" .. short .. " Get]")
                    end
                end
            end
        end
        out("[类] %s：活实例 %d 个", cls, n)
    end
    out("========== 药瓶探针 2 结束 ==========")
end

-- 菜单排查（v0.11.4，只读）：游戏用 CommonUI + GameUIPolicy（PBZ.exe 里有 GameUIPolicy / PrimaryGameLayout /
-- ELocalMultiplayerInteractionMode / IsPrimaryPlayer）。每个本地玩家一个根布局，由"本地多人交互模式"决定谁收输入。
-- v0.11.3 实测：只调 CreatePlayer 菜单就坏，移除后也不恢复。对比创建前后各根布局和策略的状态
local UI_KW = { "Dormant", "Layer", "Policy", "Primary", "Multiplayer", "Root", "Owning", "Player", "Active", "Input" }
local function uiWord(n)
    for _, k in ipairs(UI_KW) do if n:find(k) then return true end end
    return false
end

return netuiKey, matchStep, saveArena, medProbe, shareProbe, swapTest, respawnRecover, medProbe2, uiWord
end
