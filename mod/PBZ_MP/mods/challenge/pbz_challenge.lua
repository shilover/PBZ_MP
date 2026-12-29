-- pbz_challenge.lua —— 约战页（init.lua 构造）。回话格式见 tools/challenge/pbz-challenge-udp.mjs，经插件写进 lobby 状态的 x.challenge.<list|mine|act><行号>。
-- 什么时候发包：页开着时 12 秒一次；页关着时只有自己有未结束的战帖才查（20 秒一次，看有没有人应战 / 房主公布房间号）；绑定了网页的，没战帖也 60 秒查一次、开着房时 20 秒（网页上刚发的帖也要能自动填房间号）。从没用过约战的人一个包都不发。
return function(o)
local T, out, now, NETUI = o.T, o.out, o.now, o.NETUI
local M = {
    OPEN_EVERY = 12.0, BACK_EVERY = 20.0, LINK_EVERY = 60.0, WAIT = 6.0,      -- 秒
    FILL_BEFORE = 1800,      -- 秒：离约定时间这么近，开的房才自动填进战帖
    f = "all", pg = 1, list = nil, mine = {}, q = {}, rid = os.time() % 1000000, dot = false, skew = 0,
}
-- 能发的玩法，和后端 MODES 同一套编号。room = 房间里的玩法名，sub = 开房二级菜单的键，opt = 有的包不带，没装 / 没启用就不列
M.MODES = {
    { "duel", "1v1 对决", "1v1 Duel", "pvp", 2, 12, 2, room = "duel" }, { "ranked", "武林盟主", "Ranked", "pvp", 2, 2, 2, room = "duel" },
    { "elim", "单局淘汰", "Elimination", "pvp", 2, 12, 4, room = "elim" }, { "score", "积分赛", "Score Attack", "pvp", 2, 12, 4, room = "score" },
    { "hunt", "躲猫猫", "Hide and Seek", "pvp", 2, 12, 4, room = "prophunt" }, { "lion", "舞狮对决", "Lion Duel", "pvp", 2, 4, 2, room = "lion" },
    { "chess", "自走棋", "Auto Chess", "pvp", 2, 4, 4, room = "chess", opt = true }, { "trio", "三阵对决", "Triple Clash", "pvp", 2, 2, 2, room = "trio", opt = true },
    { "royale66", "六十六天", "Wulin 66 Days", "pve", 2, 12, 4, room = "royale", sub = "d66" }, { "royalechal", "里武林挑战", "Wulin Challenge", "pve", 2, 2, 2, room = "royale", sub = "chal" },
    { "royale", "里武林收集", "Wulin Collect", "pve", 2, 12, 4, room = "royale", sub = "col" }, { "tower", "登楼", "Tower", "pve", 2, 2, 2, room = "tower", sub = "chal" },
    { "bossrush", "Boss Rush", "Boss Rush", "pve", 2, 2, 2, room = "tower", sub = "rush" }, { "side", "横版过关", "Side-Scroller", "pve", 2, 2, 2, room = "side" },
}
local BYID = {}
for _, m in ipairs(M.MODES) do BYID[m[1]] = m end

local function split(s, sep)
    local t = {}
    for x in (s .. sep):gmatch("(.-)" .. sep) do t[#t + 1] = x end
    return t
end
local function enc(s) return (tostring(s):gsub("[^%w%-_%.]", function(c) return string.format("%%%02X", c:byte()) end)) end
local function flash(s) M.note = { s = s, at = now() } end
local function host(s) return ((s or ""):lower():gsub("%s+", ""):gsub(":%d+$", "")) end
local function notice(a, b)      -- 屏幕中间提示一句；已准备 / 对局中不弹
    local mp = o.mp()
    if o.MATCH and not (mp and mp.panelSmall and mp.panelSmall()) then o.MATCH.toast = { rows = { { c = a, col = o.COL.ORANGE, size = 1.3 }, b and { c = b, col = o.COL.LABEL } or nil }, till = now() + 5.0 } end
end

-- ---------------------------------------------------------------- 收发
function M.why()      -- 现在为什么用不了；nil = 能用
    local lb = o.lobby()
    if (lb.srv or "") == "" then return "srv" end
    if not ("," .. (lb.extp or "") .. ","):find(",challenge,", 1, true) then return "dll" end
    for _, k in ipairs({ "server", "challenge" }) do if not o.UI.consentHas(k) then return "consent", k end end
    return nil
end
function M.send(req, op, args, cb)
    local lb = o.lobby()
    if M.why() or o.idle(lb) then return false end
    M.rid = M.rid + 1
    local a = {}
    for k, v in pairs(args or {}) do a[#a + 1] = k .. "=" .. enc(v) end
    table.sort(a)
    M.q[req] = { rid = tostring(M.rid), at = now(), cb = cb }
    o.cmd("ext", string.format("plugin=challenge\nreq=%s\nrid=%d\naddr=%s\ndir=%s\nop=%s\nargs=%s\n", req, M.rid, lb.srv, o.dir, op, table.concat(a, ";")))
    return true
end
local function post(s)
    local c = split(s, "~")
    if c[1] ~= "p" or #c < 18 then return nil end
    local p = { pid = c[2], mode = c[3], zh = c[4], en = c[5], kind = c[6], at = (tonumber(c[7]) or 0) // 1000, instant = c[8] == "1", need = tonumber(c[9]) or 2,
                own = c[10]:find("o", 1, true) ~= nil, joined = c[10]:find("j", 1, true) ~= nil, ready = c[10]:find("r", 1, true) ~= nil,
                live = c[11], cur = tonumber(c[12]), max = tonumber(c[13]), room = c[14], server = c[15], nick = o.mask(c[16]), note = o.mask(c[17]), joins = {} }
    for id, n in c[18]:gmatch("([^:,]*):([^,]*)") do p.joins[#p.joins + 1] = { jid = id, nick = o.mask(n) } end
    p.free = math.max(0, p.need - 1 - #p.joins)
    return p
end
local function poll()
    if not next(M.q) then return end
    local lb, open = o.lobby(), {}
    for req in pairs(M.q) do open[#open + 1] = req end      -- 回调里会发新请求（改 M.q），不能边遍历边改
    for _, req in ipairs(open) do
        local q = M.q[req]
        local h = split(lb["x.challenge." .. req .. "0"] or "", "~")
        if h[1] == q.rid then
            M.q[req] = nil
            if h[3] == "h" then
                M.down = nil
                local r = { ok = h[4] == "ok", err = T(h[5], h[6]), pg = tonumber(h[8]) or 1, pgs = tonumber(h[9]) or 1, total = tonumber(h[10]) or 0, pid = h[11], links = tonumber(h[12]), posts = {} }
                if tonumber(h[7]) then M.skew = tonumber(h[7]) // 1000 - os.time() end
                for i = 1, tonumber(h[2]) or 0 do r.posts[#r.posts + 1] = post(lb["x.challenge." .. req .. i] or "") end
                q.cb(r)
            else
                M.down = h[3]
                q.cb({ ok = false, err = T("服务器无响应", "The server did not answer"), posts = {} })
            end
        elseif now() - q.at > M.WAIT then
            M.q[req] = nil
            M.down = "fail"
            q.cb({ ok = false, err = T("服务器无响应", "The server did not answer"), posts = {} })
        end
    end
end

-- ---------------------------------------------------------------- 数据
function M.time() return os.time() + M.skew end
local function byPid(l, pid) for _, p in ipairs(l or {}) do if p.pid == pid then return p end end end
-- 自己的战帖有变化：有人应战、房主公布了房间号、约战没了。对局中不打扰，只留红点
local function changed(old, new)
    local a, b
    for _, p in ipairs(new) do
        local was = byPid(old, p.pid)
        if was and p.own and #p.joins > #was.joins then a, b = string.format(T("%s 应战", "%s accepted your challenge"), p.joins[#p.joins].nick), p.free == 0 and T("人数已满，可以开战", "Everyone is in") or nil
        elseif was and p.joined and p.room ~= "" and p.room ~= was.room then a, b = T("房主已公布房间号", "The host shared the room code"), T("Home → 约战 → 加入房间", "Home → Board → Join room") end
    end
    for _, w in ipairs(old) do
        if w.joined and not byPid(new, w.pid) and w.pid ~= M.left and M.time() < w.at + 7000 then a, b = T("约战已取消或已退出", "Challenge cancelled or left"), w.nick .. " · " .. T(w.zh, w.en) end
    end
    if not a then return end
    out("约战：%s", a)
    M.dot = true
    notice(a, b)
end
function M.askMine()
    M.mineAt = now()
    local lk = (M.links or 0) > 0 or M.links == nil and o.pref("ch_link") == "1"      -- 绑定了网页才带昵称（网页拿去预填）
    return M.send("mine", "mine", lk and { nick = o.lobby().name or "" } or nil, function(r)
        if not r.ok then return end
        if M.mineOk and r.links == M.links then changed(M.mine, r.posts) end      -- 刚绑定 / 解绑时整份都变了，不提示
        M.links = r.links
        local ln = (r.links or 0) > 0 and "1" or "0"
        if (o.pref("ch_link") or "0") ~= ln then o.pref("ch_link", ln) end
        M.mine, M.mineOk, M.left = r.posts, true, nil
        local has = #r.posts > 0 and "1" or "0"
        if o.pref("ch_has") ~= has then o.pref("ch_has", has) end
    end)
end
function M.refresh(pg)
    M.listAt = now()
    if M.f == "mine" then return end      -- 「我的」不从列表来（askMine）
    M.pg = pg or M.pg
    return M.send("list", "list", { f = M.f, pg = M.pg }, function(r) if r.ok then M.list, M.pg = r, r.pg elseif r.err ~= "" and not M.down then flash(r.err) end end)
end
-- 写操作：成功后用回话里那张更新本地，再重拉一遍
function M.act(op, args, done, okText)
    if M.q.act then return end
    local sent = M.send("act", op, args, function(r)
        if not r.ok then flash(r.err); M.refresh(); M.askMine(); return end
        if okText then flash(okText) end
        if op == "quit" then M.left = args.pid end
        out("约战：%s %s", op, tostring(r.pid))
        if done then done(r.posts[1], r.pid) end
        M.refresh(); M.askMine()
    end)
    if not sent then flash(T("暂时无法发送，请稍后再试", "Cannot send right now, try again later")) end
end

-- ---------------------------------------------------------------- 房间
-- 我现在开着的服务器大厅房间：房间号, 玩法
local function myRoom(lb)
    if lb.mode ~= "server" or lb.role ~= "host" or lb.mp ~= "1" or not (lb.room or ""):match("^%w%w%w%w%w%w$") then return nil end
    local mp = o.mp()
    return lb.room, mp and mp.roomMode and mp.roomMode() or nil
end
function M.inRoom() local lb = o.lobby(); return (lb.role or "none") ~= "none" end
-- 这张战帖的房间号还没填 / 那间已经关了，而我开着房 → 可以填的房间号。不比玩法（用户 12-25：没必要区分，按时间来）
function M.canFill(p, lb)
    local room = myRoom(lb)
    local stale = p.room == "" or p.live == "closed" or p.live == "none"
    return room and p.own and stale and p.room ~= room and room or nil
end
-- 该自动填的那张：快到约定时间的，有几张就取最近的
-- 一间房只自动填一张：从战帖里点「创建房间」开的填那一张（不管约在几点），自己开的填时间最早的；过点半小时以上的排最后（上一场的旧帖别抢下一场的房间号）。别的帖要用同一间，在帖里点按钮
local function held(room) for _, p in ipairs(M.mine) do if p.room == room then return true end end end
function M.toFill(lb)
    local best, room
    local mine = myRoom(lb)
    local function rank(p) return (M.time() - p.at > 1800 and 1e12 or 0) + p.at end
    if not mine or held(mine) then return nil end
    local h = M.hosting
    if h and now() - h.at < 120 then
        local p = byPid(M.mine, h.pid)
        if p and M.canFill(p, lb) then return p, mine end
    end
    for _, p in ipairs(M.mine) do
        local r = M.canFill(p, lb)
        if r and (p.instant or p.at - M.time() < M.FILL_BEFORE) then
            room = r
            if not best or rank(p) < rank(best) then best = p end
        end
    end
    return best, room
end
local function autoFill(lb)
    local p, room = M.toFill(lb)
    if not p or M.q.act then return end
    local k = p.pid .. room
    if M.filled == k and now() - (M.filledAt or -1e9) < 15 then return end
    M.filled, M.filledAt = k, now()
    M.act("room", { pid = p.pid, room = room }, function() M.hosting = nil; notice(T("房间号已填入战帖", "Room code added to your challenge"), #p.joins > 0 and T("应战者已可加入", "Players can join now") or nil) end)
end
function M.hostFor(p)
    local m, mp = BYID[p.mode], o.mp()
    if not mp then return end
    if not m then flash(T("当前版本没有该玩法，请更新模组", "Update the mod to host this mode")); return end
    if o.lobby().mode ~= "server" then o.cmd("mode", "mode=server\n") end
    if p.mode == "ranked" then
        if NETUI.rankHost then M.hosting = { pid = p.pid, at = now() }; NETUI.rankHost() else flash(T("武林盟主未启用", "Ranked is not enabled")) end
        return
    end
    local preset
    for _, x in ipairs(mp.hostModes and mp.hostModes(T) or {}) do
        if x.key == m.room then
            if not m.sub then preset = function() end end
            for _, s in ipairs(x.subs or {}) do if s.key == m.sub then preset = s.preset end end
        end
    end
    if not preset then flash(T("该玩法未启用", "That mode is not enabled")); return end
    out("约战：为战帖 %s 创建房间（%s，%d 人）", p.pid, p.mode, p.need)
    M.hosting = { pid = p.pid, at = now() }
    o.ui.host(m.room, preset, p.need)
end
function M.sameServer(p) return p.server == "" or host(p.server) == host(o.lobby().srv) end
function M.enter(p)
    local lb = o.lobby()
    out("约战：按战帖加入房间 %s", p.room)
    if (lb.role or "none") ~= "none" then o.cmd("stop") end
    if lb.mode ~= "server" then o.cmd("mode", "mode=server\n") end
    o.cmd("mpjoin", "target=" .. p.room .. "\nplay=1\n")
    o.ui.go("main")
end

-- ---------------------------------------------------------------- 定时
function M.step()
    poll()
    local open, lk = now() - (M.drawnAt or -1e9) < 1.0, o.pref("ch_link") == "1"
    local idle = not (#M.mine > 0) and not (o.pref("ch_has") == "1" and not M.mineOk)
    if not open and idle and not lk then return end
    if M.why() then return end
    if open and not M.q.list and now() - (M.listAt or -1e9) > M.OPEN_EVERY then M.refresh() end
    if not M.q.mine and now() - (M.mineAt or -1e9) > (open and M.OPEN_EVERY or idle and not myRoom(o.lobby()) and M.LINK_EVERY or M.BACK_EVERY) then M.askMine() end
    if #M.mine > 0 then autoFill(o.lobby()) end
end

-- ---------------------------------------------------------------- 画
local function hm(t) return os.date("%H:%M", t) end
local function day(t)
    local d = os.date("*t", t)
    local function noon(x) return os.time({ year = x.year, month = x.month, day = x.day, hour = 12 }) end
    local k = math.floor((noon(d) - noon(os.date("*t", os.time()))) / 86400 + 0.5)
    if k == 0 then return T("今天", "Today") elseif k == 1 then return T("明天", "Tomorrow") elseif k == -1 then return T("昨天", "Yesterday") end
    return T(string.format("%d月%d日", d.month, d.day), os.date("%b ", t) .. d.day)
end
local function when(p) return p.instant and T("即刻", "Now") or day(p.at) .. " " .. hm(p.at) end
local function left(p)
    local m = math.ceil((p.at - M.time()) / 60)
    if p.instant then return -m < 1 and T("刚刚发布", "just posted") or -m < 60 and string.format(T("%d 分钟前发布", "posted %d min ago"), -m) or T("1 小时前发布", "posted 1 h ago") end
    if m <= 0 then return T("已到时间", "time is up") end
    if m < 60 then return string.format(T("%d 分钟后", "in %d min"), m) end
    if m < 1440 then return string.format(T("%d 小时后", "in %d h"), m // 60) end
    return string.format(T("%d 天后", "in %d d"), m // 1440)
end
local function crowd(p) return p.max and string.format(" · %d/%d", p.cur or 0, p.max) or "" end
local function state(p, C)
    if p.live == "fight" then return T("交手中", "Fighting") .. crowd(p), C.GOLD end
    if p.live == "closed" then return T("房间已关闭", "Room closed"), C.MUTE end
    if p.live == "none" then return T("房间未查到", "Room not found"), C.MUTE end
    if p.ready then return T("房间已开放", "Room open") .. crowd(p), C.GREEN end
    if p.free == 0 then return T("人数已满", "Full"), C.MUTE end
    return T("等待应战", "Open"), C.PAPER
end
local TINT = { pvp = { 0.72, 0.27, 0.17, 1 }, pve = { 0.22, 0.46, 0.50, 1 } }

local function form(U)
    local C, f = U.COL, M.form
    local m = BYID[f.mode]
    U.heading(T("发布战帖", "Post a challenge"), 1064, 194)
    U.text(T("人数", "Players"), 1064, 256, 110, 20, C.MUTE)
    local fixed = m[5] == m[6]
    U.button(1180, 234, 48, 44, "-", { size = 22, off = fixed or f.need <= m[5], act = function() f.need = f.need - 1 end })
    U.text(tostring(f.need), 1228, 256, 70, 24, C.GOLD, 1)
    U.button(1298, 234, 48, 44, "+", { size = 22, off = fixed or f.need >= m[6], act = function() f.need = f.need + 1 end })
    U.text(T("时间", "Time"), 1064, 322, 110, 20, C.MUTE)
    U.text(f.at and day(f.at) .. " " .. hm(f.at) or T("即刻", "Now"), 1180, 322, 330, 24, C.GOLD)
    local function shift(d)
        return function()
            local lo = (M.time() // 1800 + 1) * 1800
            local t = f.at and f.at + d or lo + 1800
            f.at = math.min(math.max(t, lo), M.time() + 14 * 86400 - 60)
        end
    end
    U.button(1064, 352, 84, 44, T("即刻", "Now"), { size = 18, off = not f.at, act = function() f.at = nil end })
    for i, x in ipairs({ { -1800, T("-30 分", "-30 m") }, { 1800, T("+30 分", "+30 m") }, { -86400, T("-1 天", "-1 d") }, { 86400, T("+1 天", "+1 d") } }) do
        U.button(1064 + i * 92, 352, 84, 44, x[2], { size = 17, off = x[1] < 0 and not f.at, act = shift(x[1]) })
    end
    U.text(T("附言", "Note"), 1064, 432, 110, 20, C.MUTE)
    U.button(1180, 410, 200, 44, f.note == "" and T("添加附言", "Add a note") or T("修改附言", "Edit the note"), { size = 18, act = function()
        o.ui.ask("mod", T("附言（公开，最多 60 字；中文请粘贴）", "NOTE (PUBLIC, UP TO 60 CHARACTERS)"), f.note, "", function(s)
            local n, cut = 0, #s
            for p in utf8.codes(s) do n = n + 1; if n == 61 then cut = p - 1; break end end
            f.note = s:sub(1, cut)
        end)
    end })
    if f.note ~= "" then U.button(1390, 410, 120, 44, T("清除", "Clear"), { size = 18, act = function() f.note = "" end }) end
    for i, l in ipairs(U.K.wrap(f.note, 18, 450, 3)) do U.text(l, 1064, 474 + (i - 1) * 27, 456, 18, C.PAPER) end
    local lb = o.lobby()
    local room = myRoom(lb)
    if room and (held(room) or f.at and f.at - M.time() >= M.FILL_BEFORE) then room = nil end      -- 和自动填同一套规矩
    U.text(U.K.cut(room and string.format(T("附上当前房间 %s", "With your room %s"), room) or T("创建房间后，房间号自动填入", "The room code is added when you host"), 18, 450), 1064, 580, 456, 18, room and C.GREEN or C.MUTE)
    U.text(U.K.cut(string.format(T("昵称：%s", "Name: %s"), lb.name or ""), 18, 450), 1064, 612, 456, 18, C.MUTE)
    U.button(1064, 680, 150, 58, T("取消", "Cancel"), { size = 20, act = function() M.form = nil end })
    U.button(1226, 680, 294, 58, M.q.act and T("发布中…", "Posting...") or T("发布", "Post"), { kind = "main", off = M.q.act ~= nil, act = function()
        local a = { mode = f.mode, need = f.need, nick = lb.name or "", note = f.note, room = room or "" }
        if f.at then a.at = string.format("%d", f.at * 1000) end
        M.act("create", a, function(_, pid) M.form, M.sel, M.f = nil, pid, "mine" end, T("战帖已发布", "Challenge posted"))
    end })
end
local function confirm(key, label) return M.sure == key and now() - M.sureAt < 4 and T("再点一次确认", "Click again") or label end
local function twice(key, fn)
    return function() if M.sure == key and now() - M.sureAt < 4 then M.sure = nil; fn() else M.sure, M.sureAt = key, now() end end
end
local function detail(U, p)
    local C, K = U.COL, U.K
    local inside = p.own or p.joined
    U.heading(T(p.zh, p.en), 1064, 194)
    U.text(when(p), 1064, 236, 300, 26, C.GOLD)
    U.text(left(p), 1330, 238, 190, 18, C.MUTE, 2)
    local y = 280
    for _, l in ipairs(K.wrap(p.note, 19, 450, 3)) do U.text(l, 1064, y, 456, 19, C.PAPER); y = y + 28 end
    y = y + 8
    U.text(string.format(T("参战 %d / %d", "Players %d / %d"), #p.joins + 1, p.need), 1064, y, 300, 18, C.MUTE); y = y + 32
    -- 房主 + 应战者：两列，最多 12 人
    for i = 0, #p.joins do
        local j = p.joins[i]
        local x = 1064 + (i % 2) * 230
        local kick = p.own and j and j.jid ~= ""
        U.text(K.cut(j and j.nick or p.nick .. T("（房主）", " (host)"), 18, kick and 136 or 214), x, y, kick and 144 or 220, 18, j and C.PAPER or C.GOLD)
        if kick then U.button(x + 148, y - 15, 66, 30, M.sure == j.jid and now() - M.sureAt < 4 and T("确认", "Sure?") or T("婉拒", "Decline"), { size = 14, act = twice(j.jid, function() M.act("kick", { pid = p.pid, jid = j.jid }) end) }) end
        if i % 2 == 1 or i == #p.joins then y = y + 32 end
    end
    local s, c = state(p, C)
    if inside and p.room ~= "" then
        U.text(p.room, 1064, 590, 200, 28, C.GOLD); U.text(s, 1270, 592, 250, 18, c, 2)
        if not M.sameServer(p) then U.text(K.cut(T("大厅服务器：", "Lobby server: ") .. p.server, 17, 450), 1064, 626, 456, 17, C.RED) end
    else U.text(p.joined and T("等待房主公布房间号", "Waiting for the room code") or s, 1064, 592, 456, 20, p.joined and C.MUTE or c) end
    -- 主按钮
    local busy, lb = M.q.act ~= nil, o.lobby()
    local inRoom = M.inRoom()
    if not inside then
        if p.free > 0 then U.button(1064, 650, 456, 58, busy and T("应战中…", "Accepting...") or T("应战", "Accept"), { kind = "main", off = busy, act = function() M.act("join", { pid = p.pid, nick = lb.name or "" }, nil, T("已应战", "Accepted")) end }) end
    elseif p.joined and p.room ~= "" then
        local here = inRoom and lb.room == p.room
        U.button(1064, 650, 456, 58, here and T("已在此房间", "You are in this room") or T("加入房间", "Join room"), { kind = "main", off = here or not M.sameServer(p), act = function() M.enter(p) end })
    elseif p.own then
        local room = M.canFill(p, lb)
        if room then U.button(1064, 650, 456, 58, string.format(T("填入当前房间 %s", "Use my room %s"), room), { kind = "main", off = busy, act = function() M.act("room", { pid = p.pid, room = room }) end })
        elseif not inRoom and (p.room == "" or p.live == "closed" or p.live == "none") then U.button(1064, 650, 456, 58, T("创建房间", "Host the room"), { kind = "main", act = function() M.hostFor(p) end }) end
    end
    if p.own then U.button(1064, 718, 456, 40, confirm(p.pid, T("收回战帖", "Withdraw")), { size = 17, kind = "bad", off = busy, act = twice(p.pid, function() M.act("close", { pid = p.pid }, function() M.sel = nil end, T("战帖已收回", "Challenge withdrawn")) end) })
    elseif p.joined then U.button(1064, 718, 456, 40, confirm(p.pid, T("退出约战", "Leave")), { size = 17, off = busy, act = twice(p.pid, function() M.act("quit", { pid = p.pid }, nil, T("已退出", "You left")) end) }) end
end

-- 绑定网页：网页上「我的 → 绑定游戏」给一个码，在这里填；之后两边的战帖算同一个人的
local function linkPane(U)
    local C, K, n, busy = U.COL, U.K, M.links or 0, M.q.act ~= nil
    U.heading(T("绑定网页", "Link the web page"), 1064, 194)
    U.text(n > 0 and string.format(T("已绑定 %d 个浏览器", "%d browser(s) linked"), n) or T("尚未绑定", "Not linked"), 1064, 246, 456, 20, n > 0 and C.GREEN or C.MUTE)
    local y = 300
    for _, s in ipairs({ T("在约战网页打开「我的」，点「绑定游戏」，把显示的码填到这里。", "On the challenge web page open Mine, click Link game, and enter the code here."),
                         T("绑定后，两边发布和应战的战帖都归你管理；网页上发的战帖也会自动填房间号。", "Once linked, both sides manage the same challenges, and room codes fill in for web posts too."),
                         T("只填你自己网页上的码。", "Only enter a code from your own page.") }) do
        for _, l in ipairs(K.wrap(s, 18, 450, 4)) do U.text(l, 1064, y, 456, 18, C.PAPER); y = y + 28 end
        y = y + 12
    end
    U.button(1064, 580, 456, 58, busy and T("绑定中…", "Linking...") or T("填写绑定码", "Enter the code"), { kind = "main", off = busy, act = function()
        o.ui.ask("mod", T("绑定码（6 位，不分大小写）", "LINK CODE (6 CHARACTERS)"), "", "", function(s)
            if s:gsub("%s", "") == "" then return end
            M.act("bind", { code = s, nick = o.lobby().name or "" }, function() M.mineOk, M.linking, M.f = false, nil, "mine" end, T("已绑定网页", "Web page linked"))
        end)
    end })
    if n > 0 then U.button(1064, 650, 456, 44, confirm("unlink", T("解除全部绑定", "Unlink all")), { size = 18, kind = "bad", off = busy, act = twice("unlink", function() M.act("unlink", nil, function() M.mineOk = false end, T("已解除绑定", "Unlinked")) end) }) end
    U.button(1064, 706, 456, 44, T("返回", "Back"), { size = 18, act = function() M.linking = nil end })
end

function M.openForm()
    M.linking = nil
    local mp = o.mp()
    local _, mode = myRoom(o.lobby())
    local id = M.lastMode or "duel"
    for _, m in ipairs(M.MODES) do if mode and m.room == mode then id = m[1]; break end end
    local has, modes = {}, {}
    for _, x in ipairs(mp and mp.hostModes and mp.hostModes(T) or {}) do has[x.key] = true end
    for _, m in ipairs(M.MODES) do if not m.opt or has[m.room] then modes[#modes + 1] = m end end
    M.form = { mode = id, need = BYID[id][7], note = "", modes = modes }
    if mode and mp and mp.cfg and tonumber(mp.cfg.size) then M.form.need = math.min(math.max(tonumber(mp.cfg.size), BYID[id][5]), BYID[id][6]) end
end
local function blocked(U, why, key)      -- 用不了：一句话 + 能做的事
    local C = U.COL
    U.box(60, 160, 1480, 610)
    local s, b, act
    if why == "srv" then s, b, act = T("约战需要大厅服务器", "Challenges need a lobby server"), T("设置大厅服务器", "Set a lobby server"), function() o.needServer(function() o.ui.go(M.pageId) end) end
    elseif why == "consent" then s, b, act = T("使用约战前，请阅读并同意条款", "Please read and accept the terms first"), T("查看条款", "Read the terms"), function() o.UI.consentAsk(key, function() M.listAt, M.mineAt = nil, nil; o.ui.go(M.pageId) end) end
    elseif why == "dll" then s = T("约战组件未载入，请重启游戏", "The challenge component is not loaded, restart the game")
    else s, b, act = T("此服务器未开放约战，或暂时无响应", "This server has no challenge board, or it is not answering"), T("重试", "Retry"), function() M.down = nil; M.refresh(); M.askMine() end end
    U.text(s, 60, 430, 1480, 23, C.MUTE, 1)
    if b then U.button(670, 474, 260, 56, b, { size = 21, kind = "main", act = act }) end
end
function M.draw(U)
    local K, C = U.K, U.COL
    M.drawnAt, M.dot = now(), false
    local why, key = M.why()
    if why then return blocked(U, why, key) end
    if M.down and not M.list and not M.q.list then return blocked(U, M.down) end
    local x = 60
    for _, t in ipairs({ { "all", T("全部", "All") }, { "pvp", T("对战", "PvP") }, { "pve", T("闯关", "PvE") }, { "mine", string.format(T("我的（%d）", "Mine (%d)"), #M.mine) } }) do
        x = x + 10 + U.chip(x, 108, t[2], M.f == t[1], { act = function()
            M.f, M.sel, M.form, M.linking = t[1], nil, nil, nil
            if t[1] ~= "mine" then M.list = nil; M.refresh(1) end
        end })
    end
    x = x + 34 + U.chip(x + 24, 108, T("刷新", "Refresh"), false, { size = 17, act = function() M.refresh(); M.askMine() end })
    U.chip(x, 108, (M.links or 0) > 0 and T("已绑定网页", "Web linked") or T("绑定网页", "Link web"), M.linking, { size = 17, act = function() M.linking, M.form = not M.linking or nil, nil end })
    U.box(60, 160, 960, 610)
    U.box(1044, 160, 496, 610)
    if M.form then      -- 选玩法占左边
        U.text(T("选择玩法", "Pick a mode"), 86, 194, 300, 22, C.PAPER)
        for i, m in ipairs(M.form.modes) do
            local bx, by = 86 + ((i - 1) % 3) * 306, 226 + ((i - 1) // 3) * 86
            local on = M.form.mode == m[1]
            K.rect(bx, by, 5, 70, TINT[m[4]])
            U.button(bx + 5, by, 285, 70, T(m[2], m[3]), { size = 21, kind = on and "main" or nil, act = function() M.lastMode, M.form.mode, M.form.need = m[1], m[1], m[7] end })
        end
        form(U)
    else
        local l = M.f == "mine" and M.mine or M.list and M.list.posts or nil
        if not l then U.text(T("读取中…", "Loading..."), 60, 440, 960, 21, C.MUTE, 1)
        elseif #l == 0 then
            U.text(M.f == "mine" and T("尚未发布或应战", "Nothing posted or accepted yet") or T("暂无战帖", "No challenges yet"), 60, 440, 960, 21, C.MUTE, 1)
        end
        local cur = byPid(l, M.sel) or l and l[1]
        for i, p in ipairs(l or {}) do
            if i > 7 then break end
            local y = 170 + (i - 1) * 84
            local hov, click = K.hit(66, y, 948, 78)
            if p == cur then K.rect(66, y, 948, 78, C.SEL) elseif hov then K.rect(66, y, 948, 78, C.HOVER) end
            K.rect(66, y, 5, 78, TINT[p.kind] or TINT.pvp)
            U.text(p.instant and T("即刻", "Now") or hm(p.at), 88, y + 25, 130, 25, C.PAPER)
            U.text(p.instant and left(p) or day(p.at), 88, y + 55, 150, 16, C.MUTE)
            U.text(K.cut(T(p.zh, p.en), 21, 330), 244, y + 25, 340, 21, C.PAPER)
            U.text(K.cut(p.note, 16, 330), 244, y + 55, 340, 16, C.MUTE)
            U.text(K.cut(p.nick, 19, 190), 600, y + 25, 200, 19, p.own and C.GOLD or C.PAPER)
            U.text(string.format(T("%d / %d 人", "%d / %d"), #p.joins + 1, p.need), 600, y + 55, 200, 16, C.MUTE)
            local s, c = state(p, C)
            U.text(K.cut(s, 18, 190), 810, y + 25, 190, 18, c, 2)
            if p.own or p.joined then U.text(p.own and T("我发布的", "Mine") or T("已应战", "Accepted"), 810, y + 55, 190, 16, C.GREEN, 2) end
            if click then U.act(function() M.sel, M.linking = p.pid, nil end, "战帖 " .. p.pid) end
        end
        if M.linking then linkPane(U) elseif cur then detail(U, cur) else U.text(T("选择一张战帖", "Pick a challenge"), 1044, 440, 496, 19, C.MUTE, 1) end
    end
    U.button(60, 782, 240, 44, T("发布战帖", "Post a challenge"), { size = 20, icon = "add", kind = not M.form and "main" or nil, off = M.form ~= nil, act = M.openForm })
    if M.f ~= "mine" and not M.form and M.list and M.list.pgs > 1 then
        U.button(320, 782, 110, 44, T("上一页", "Prev"), { size = 19, off = M.pg <= 1, act = function() M.sel = nil; M.refresh(M.pg - 1) end })
        U.text(string.format("%d / %d", M.pg, M.list.pgs), 434, 804, 90, 19, C.PAPER, 1)
        U.button(528, 782, 110, 44, T("下一页", "Next"), { size = 19, off = M.pg >= M.list.pgs, act = function() M.sel = nil; M.refresh(M.pg + 1) end })
    end
    if M.note and now() - M.note.at < 6 then U.text(K.cut(M.note.s, 19, 860), 660, 804, 876, 19, C.GOLD, 2) end
end
return M
end
