-- base_consent.lua —— 12-22 用户："现在的协议是不是太多太复杂了""所有的功能协议都统一成一个"。
-- 第一次用到任何要同意的功能时只问这一页，点一次"全部同意并继续"= 装着的每一项都同意（逐项完整条款在这页点开看，系统设置里「联机协议…」打开的也是这页）。
-- 记录照旧一项一条（net\rules.txt 的 consent_<键>=<版本>，联机程序按它查），所以联机程序 / 插件不用改；同意不会打开任何开关。
-- 换了大厅服务器：只剩一句确认（按服务器绑定的几项一起改绑）。第三方扩展包自己登记的项（ext_ 开头，这页没写到）仍各问各的。
-- 改了 ONE 的意思要把对应那一项的 ver +1，才会重新问。
return function(P__)
local out, T, UI, NETUI, LANG, PREF, now = P__.out, P__.T, P__.UI, P__.NETUI, P__.LANG, P__.PREF, P__.now
local COL = P__.COL or {}
local CONSENT = UI.CONSENT

-- 每条一行（面板自己折行）。needs = 装了登记这个键的模块才显示。tools/gen_privacy.py 也读这张表
CONSENT.ONE = {
    zh = { "同房玩家和观众会收到你的昵称、位置、出招、血量、外观、快捷语和随机安装号；局域网方式会广播昵称、房间名和地图。",
           "直连时对方能看到你的 IP（多人房里所有人、附近的玩家），可以在系统设置里隐藏。",
           "大厅服务器会收到你的昵称、安装号哈希、房间信息和 IP，开「附近」时还有你在游戏地图里的大概位置。模组无法验证它由谁运营、是否安全，连接前请确认它可信；因连接第三方服务器造成的风险和损失由你自行承担，模组作者不负责。",
           "武林盟主和排行榜会上传战绩、积分、常用武器和本地生成的排位身份，公开显示昵称；盟主房里的人能看到你的积分。",
           "里武林用单独存档；挑战 / 六十六天倒下会掉装备，可能被捡走。",
           "直连不通时会改走桥接，对方能看到你的桥接平台账号；打开好友显示会读取好友列表，好友能看到你在开房。",
           "约战会把你的昵称、附言和约定时间公开显示在大厅服务器的约战页和网页上，约定时间过后 2 小时删除。",
           "附近、UPnP（自动端口映射）、好友显示默认关闭，要自己打开。" },
    en = { "Your room gets your name, position, moves, health, outfit, phrases and an install id; LAN mode broadcasts name, room and map.",
           "Direct connections show your IP to everyone in the room, or to nearby players in Nearby; you can hide it in system settings.",
           "The lobby server gets your name, install id hash, room info and IP, plus your rough in-game position while Nearby is on. The mod cannot verify who runs it: make sure you trust it. You use third-party servers at your own risk; the mod author is not liable.",
           "Ranked / leaderboards upload results, rating, weapons and a local ranked id, and show your name; ranked rooms show your rating.",
           "Hidden Wulin uses a separate save; falling in Challenge / 66 Days drops your gear, and others may take it.",
           "If direct fails the bridge is used and shows your bridge account; showing friends reads your list and shows them you host.",
           "Challenges show your name, note and time on the lobby server's board and web page; deleted 2 hours after the set time.",
           "Nearby, UPnP (port mapping), friend display: off by default." },
    needs = { [4] = "ranked", [5] = "royale", [6] = "bridge_match", [7] = "challenge" },
}
-- 折行：面板一屏放得下的正文约 16 行（每行 W 个半角）；面板自带的折行遇逗号就断，太费行
CONSENT.ONE_W = { zh = 64, en = 68 }
function CONSENT.oneWrap(s, w)
    local lines, cur, n, sp = {}, "", 0, nil      -- sp：cur 里最后一个空格的位置（英文按词断）
    for _, c in utf8.codes(s) do
        local ch = utf8.char(c)
        local cw = c < 128 and 1 or 2
        local stick = ch == "，" or ch == "。" or ch == "、" or ch == "；" or ch == "）" or ch == "」"     -- 不放到行首
        if n + cw > w and not stick then
            local rest = ""
            if c < 128 and ch ~= " " and sp then cur, rest = cur:sub(1, sp - 1), cur:sub(sp + 1) end
            lines[#lines + 1], cur, sp = cur, rest, nil
            n = 0
            for _, x in utf8.codes(cur) do n = n + (x < 128 and 1 or 2) end
        end
        if not (ch == " " and cur == "") then
            cur, n = cur .. ch, n + cw
            if ch == " " then sp = #cur end
        end
    end
    if cur ~= "" then lines[#lines + 1] = cur end
    return table.concat(lines, "\n")
end
-- 12-22 用户：UPnP 那条"像是 mod 会去开启路由器的设置"→ 说清楚（意思没变，ver 不升）。tools/gen_privacy.py 也读这两行
CONSENT.TEXT.cfg_fetch = nil     -- 12-22 不用服务器下发的数值表（CFG.SERVER_TABLE = false）：不列这一项；恢复下发时删掉这行（gen_privacy.py 也读）
CONSENT.TEXT.upnp.zh = { "只有你在系统设置里打开 UPnP 后才会用到：开房时向路由器申请一条临时的端口映射（UDP，联机程序的端口），方便别人连进来，关掉时撤销。模组不会打开路由器的 UPnP 功能，也不改路由器的其他设置；路由器没开 UPnP 就申请不到。" }
CONSENT.TEXT.upnp.en = { "Used only after you turn UPnP on in system settings: when you host, the mod asks your router for a temporary port mapping (UDP, the lobby program's port) so others can connect, and removes it when turned off. The mod does not enable UPnP on your router or change any other router setting; if your router has UPnP off, the request simply fails." }
CONSENT.PRIVACY_HEAD.zh[2] = "第一次用到联机功能时（局域网也一样），游戏里会用一页统一协议问你一次，同意后下面各项一起生效；换了大厅服务器会再确认一次。同意记在你电脑上的 net\\rules.txt，文案改了会再问。"
CONSENT.PRIVACY_HEAD.en[2] = "The first time you use any online feature (LAN included), one combined agreement is shown in-game; agreeing covers every item below. Changing the lobby server asks for one more confirmation. Your answer is stored in net\\rules.txt on your PC and asked again if the text changes."

local FULL = "consentfull"
local function mine(k) return CONSENT.TEXT[k] ~= nil and k:sub(1, 4) ~= "ext_" end
CONSENT.unified = mine      -- 插件页不再列这些项（fornet_ext EXT.pageKeys）
local function verOk(k) return tonumber(PREF.get("consent_" .. k) or "") == CONSENT.TEXT[k].ver end
function CONSENT.allKeys()
    local r = {}
    for k in pairs(CONSENT.TEXT) do if mine(k) then r[#r + 1] = k end end
    table.sort(r)
    return r
end

-- 12-22 用户："为什么只拦了大厅的这两个按钮"：协议是一份，就一起算——任何一项没同意 / 条款有更新，服务器大厅 / 武林盟主 / 局域网的入口全都先问
function CONSENT.stale()
    for _, k in ipairs(CONSENT.allKeys()) do if not verOk(k) then return k end end
    return nil
end
-- 只差换了服务器（文案都同意过）= "server"；没同意过 = "all"
local ask0, items0 = CONSENT.ask, CONSENT.items
function CONSENT.ask(key, fn)
    if CONSENT.has(key) then fn(); return true end
    if not mine(key) then return ask0(key, fn) end
    local kind = (CONSENT.PER_SERVER[key] and verOk(key)) and "server" or "all"
    if kind == "server" and CONSENT.serverAddr() == "" then     -- 条款同意过、还没填服务器：先不问，填好服务器后再确认那一句
        fn()
        return false
    end
    CONSENT.pending = { key = key, fn = fn, kind = kind, back = (NETUI.page ~= CONSENT.PAGE and NETUI.page ~= FULL) and NETUI.page or "main" }
    NETUI.page, NETUI.sel = CONSENT.PAGE, 1
    return false
end

local function agree(pd)
    for _, k in ipairs(CONSENT.allKeys()) do
        if pd.kind == "all" or (CONSENT.PER_SERVER[k] and verOk(k)) then CONSENT.grant(k) end
    end
    CONSENT.pending = nil
    NETUI.page, NETUI.sel = pd.back or "main", 1
    out("统一协议：同意%s", pd.kind == "server" and "换服务器 " .. CONSENT.serverAddr() or "全部")
    if pd.fn then pd.fn() end
end

local function oneRows(items)
    for i, l in ipairs(LANG.zh and CONSENT.ONE.zh or CONSENT.ONE.en) do
        local need = CONSENT.ONE.needs[i]
        if not need or CONSENT.TEXT[need] then items[#items + 1] = { label = CONSENT.oneWrap("· " .. l, LANG.zh and CONSENT.ONE_W.zh or CONSENT.ONE_W.en) } end
    end
end
function CONSENT.items(lb, items, page)
    local pd = CONSENT.pending
    if not pd or not pd.kind then return items0(lb, items, page) end
    if pd.kind == "server" then
        items[#items + 1] = { label = T("换了大厅服务器：", "NEW LOBBY SERVER: ") .. CONSENT.serverAddr(), col = COL.orange }
        items[#items + 1] = { label = CONSENT.oneWrap(T("你的昵称、房间信息和 IP 会发给这台服务器。模组无法验证它是否安全，请确认你信得过它，风险由你自行承担。", "Your name, room info and IP will be sent to this server. The mod cannot verify it; make sure you trust it. You connect at your own risk."), LANG.zh and CONSENT.ONE_W.zh or CONSENT.ONE_W.en) }
    else
        items[#items + 1] = { label = PREF.get("consent_play") and T("协议已更新，请重新阅读：", "THE TERMS HAVE CHANGED, PLEASE READ AGAIN:")
                                              or T("使用联机功能前，请阅读以下内容（仅提示一次）：", "PLEASE READ BEFORE USING ONLINE FEATURES (ASKED ONCE):"), col = COL.orange }
        oneRows(items)
    end
    items[#items + 1] = { label = pd.kind == "all" and T("全部同意并继续", "AGREE TO ALL AND CONTINUE") or T("同意并继续", "AGREE AND CONTINUE"), col = COL.green, act = function() agree(pd) end }
    items[#items + 1] = { label = T("取消", "CANCEL"),
                          act = function() CONSENT.pending = nil; NETUI.page, NETUI.sel = pd.back or "main", 1; out("统一协议：取消") end }
    if pd.kind == "all" then items[#items + 1] = { label = T("查看完整条款…", "READ THE FULL TERMS..."), act = function() NETUI.page, NETUI.sel = FULL, 1 end } end
end

-- 12-22 用户："设置里的隐私说明，是不是可以改成统一协议界面"：系统设置里打开的也是这一页，多标一行现在的状态，能同意也能撤回。
-- 原来隐私说明页独有的几段（总说明 / 本机留存 / 声明）放进完整条款页
local VIEW, NOTE = "agree", "consentnote"
function CONSENT.openView()
    CONSENT.pending, NETUI.revokeAt = nil, nil
    NETUI.page, NETUI.sel = VIEW, 1
end
UI.page(VIEW, function(lb, tn, items)
    local ok = CONSENT.stale() == nil
    items[#items + 1] = { label = ok and T("你已同意以下全部内容：", "YOU HAVE AGREED TO ALL OF THIS:")
                                  or PREF.get("consent_play") and T("协议已更新，尚未重新同意：", "THE TERMS HAVE CHANGED, NOT AGREED YET:")
                                  or T("尚未同意：", "NOT AGREED YET:"), col = ok and COL.green or COL.orange }
    oneRows(items)
    if ok then
        local sure = NETUI.revokeAt and now() - NETUI.revokeAt < 5
        items[#items + 1] = { label = sure and T("再次点击撤回（将断开当前房间）", "CLICK AGAIN TO WITHDRAW (LEAVES THE ROOM)") or T("撤回全部同意…", "WITHDRAW ALL CONSENT..."),
                              col = sure and COL.orange or nil, act = function()
            if not (NETUI.revokeAt and now() - NETUI.revokeAt < 5) then NETUI.revokeAt = now(); return end
            NETUI.revokeAt = nil
            CONSENT.revokeAll()
            out("统一协议：在系统设置里撤回全部")
        end }
    else
        items[#items + 1] = { label = T("全部同意", "AGREE TO ALL"), col = COL.green, act = function() agree({ kind = "all", back = VIEW }) end }
    end
    items[#items + 1] = { label = T("查看完整条款…", "READ THE FULL TERMS..."), act = function() NETUI.page, NETUI.sel = FULL, 1 end }
    items[#items + 1] = { label = T("返回", "BACK"), act = function() NETUI.revokeAt = nil; NETUI.page, NETUI.sel = "settings", 1 end }
end, { "联机 · 联机协议", "ONLINE · AGREEMENT" })

local NOTES = {
    { "总说明", "OVERVIEW", function(z) return z and CONSENT.PRIVACY_HEAD.zh or CONSENT.PRIVACY_HEAD.en end },
    { "本机留存", "DATA KEPT ON THIS PC", function(z) local t = z and CONSENT.PRIVACY_TAIL.zh or CONSENT.PRIVACY_TAIL.en; return { table.unpack(t, 1, #t - 1) } end },
    { "声明", "NOTICE", function(z) local t = z and CONSENT.PRIVACY_TAIL.zh or CONSENT.PRIVACY_TAIL.en; return { t[#t] } end },
}
UI.page(NOTE, function(lb, tn, items)
    local n = NOTES[NETUI.noteIdx or 1]
    items[#items + 1] = { label = "■ " .. T(n[1], n[2]), col = COL.label }
    for _, l in ipairs(n[3](LANG.zh)) do CONSENT.wrap(items, l) end
    items[#items + 1] = { label = T("返回", "BACK"), act = function() NETUI.page, NETUI.sel = FULL, 1 end }
end, { "联机 · 完整条款", "ONLINE · FULL TERMS" })

UI.page(FULL, function(lb, tn, items)
    CONSENT.titleRows(items, CONSENT.allKeys())
    for i, n in ipairs(NOTES) do
        items[#items + 1] = { label = "  · " .. T(n[1], n[2]) .. "…", act = function() NETUI.noteIdx = i; NETUI.page, NETUI.sel = NOTE, 1 end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), act = function() NETUI.page, NETUI.sel = CONSENT.pending and CONSENT.PAGE or VIEW, 1 end }
end, { "联机 · 完整条款", "ONLINE · FULL TERMS" })
end
