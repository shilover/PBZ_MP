-- pbz_tower_maps.lua —— 登楼的自定义关卡：本地存的关卡、线上列表 / 下载 / 上传、逐层编辑（docs/TOWER.md §9）
-- 本地存在 net\tower_maps.txt，一行一个（\t 分隔）：own / dl、线上编号、上传时的内容指纹、名字、作者、内容（R.encode 那一行）
--   own = 我自己编的（可以有好几个，但服务器上一人只能有一个）；dl = 下载来的，下载完就是自己的一份，作者再改也不变
-- 内容和服务器之间经 net\tower_dl.txt / tower_up.txt 交接（插件 exts/ranked/lobby/Levels.cs）
--
-- MP_ = require("pbz_tower_maps")({ R, TW, dir, out, now, T, rk = function → 排位客户端, ui, nameOf(怪记录) })
return function(o)
local R, TW, T, now, out = o.R, o.TW, o.T, o.now, o.out
local M = { MAX = 40, OWN_MAX = 10, list = {}, tab = "net", sort = "new", sel = nil, page = 1, WAIT = 9.0 }
local FILE, UP, DL = o.dir .. "tower_maps.txt", o.dir .. "tower_up.txt", o.dir .. "tower_dl.txt"
local function rk() local r = o.rk and o.rk(); return r and r.levelState and r or nil end
local function clean(s, n)      -- 名字：去掉分隔用的字符，最多 n 个字
    s = tostring(s or ""):gsub("[|~\t\r\n]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local ok, at = pcall(utf8.offset, s, n + 1)
    return ok and at and s:sub(1, at - 1) or s
end
M.clean = clean
local function shown(s) return WORDS and WORDS.mask(s) or s end      -- 屏蔽词（基础包 base_words.lua）：别人的关卡名 / 作者名
local function flash(zh, en) M.note = { s = T(zh, en), at = now() }; out("登楼关卡：%s", zh) end

-- ---------------------------------------------------------------- 本地存盘（改完 2 秒才写一次，离开编辑页马上写）
function M.load()
    M.list = {}
    local f = io.open(FILE, "r")
    if not f then return end
    for line in f:lines() do
        local kind, id, up, name, author, data = line:gsub("\r$", ""):match("^(%a+)\t(%x*)\t(%x*)\t([^\t]*)\t([^\t]*)\t([^\t]+)$")
        local level = kind and R.decode(data, true)
        if level then M.list[#M.list + 1] = { own = kind == "own", id = id, up = up, name = kind == "own" and name or shown(name), author = shown(author), level = level, data = data, rev = R.hash(data) }
        else out("!! 登楼关卡：本地有一行读不出来，跳过") end
    end
    f:close()
end
function M.save()
    M.dirty = nil
    local t = {}
    for i, m in ipairs(M.list) do t[i] = table.concat({ m.own and "own" or "dl", m.id or "", m.up or "", m.name, m.author or "", m.data }, "\t") end
    local f, err = io.open(FILE, "w")
    if not f then out("!! 登楼关卡：存不了 %s", tostring(err)); return false end
    f:write(table.concat(t, "\n"), #t > 0 and "\n" or ""); f:close()
    return true
end
local function touch(m)      -- 编辑过
    m.data = R.encode(m.level)
    m.rev = R.hash(m.data)
    m.armed = nil
    M.dirty = now()
end
function M.step()
    if M.dirty and now() - M.dirty >= 2.0 then M.save() end
    local r = rk()
    if not r or M.seen and not (M.asking or M.getting or M.putting) then return end      -- 没在等什么就不看
    for _, k in ipairs({ "asking", "getting", "putting" }) do      -- 联机程序自己会报"没回应"；连它都没动静就别一直等
        if M[k] and now() - M[k].at > 40 then M[k] = nil; if k == "asking" then M.failed = true else flash("没有回应，再试一次", "No reply, try again") end end
    end
    local st = r.levelState()
    if M.seen == nil then M.seen = { got = st.got and st.got.seq or 0, put = st.put and st.put.seq or 0, err = st.err } end      -- 上次留下的回话不算
    if st.got and st.got.seq ~= M.seen.got then M.seen.got = st.got.seq; M.onGot(st.got) end
    if st.put and st.put.seq ~= M.seen.put then M.seen.put = st.put.seq; M.onPut(st.put) end
    if st.err ~= M.seen.err then M.seen.err = st.err; if M.asking then M.asking, M.failed = nil, true end end
    if st.list and M.asking and st.list.seq ~= M.asking.seq then
        M.net, M.asking, M.failed = st.list, nil, nil
        M.page = st.list.page
    end
end

-- ---------------------------------------------------------------- 线上
function M.refresh(page, sort)
    local r = rk()
    if not r then return false end
    M.page, M.sort = math.max(1, page or M.page), sort or M.sort
    local st = r.levelState()
    M.failed = nil
    if not r.levelList(M.page, M.sort) then M.asking = nil; return false end
    M.asking = { at = now(), seq = st.list and st.list.seq or 0 }
    M.askedAt = now()
    return true
end
function M.localOf(id, rev) for _, m in ipairs(M.list) do if not m.own and m.id == id and (rev == nil or m.rev == rev) then return m end end end
function M.download(row)
    local r = rk()
    if M.getting or not r then return end
    if #M.list >= M.MAX then flash("本地关卡满了，先删几个", "Too many local levels, delete some first"); return end
    if r.levelGet(row.id) then M.getting = { id = row.id, at = now() } end
end
function M.onGot(g)
    local want = M.getting
    M.getting = nil
    if not want or want.id ~= g.id then return end
    if g.how == "none" then flash("这个关卡已经被作者撤下了", "The author took this level down"); M.refresh(); return end
    if g.how ~= "ok" then flash("没下载下来，服务器没回应", "Download failed: no reply from the server"); return end
    local f = io.open(DL, "r")
    local head, data = f and f:read("l"), f and f:read("l")
    if f then f:close() end
    local id, rev, name, author = tostring(head):gsub("\r$", ""):match("^(%x+)\t(%x+)\t([^\t]*)\t([^\t]*)$")
    data = tostring(data):gsub("\r$", "")
    if id ~= g.id or rev ~= g.rev or R.hash(data) ~= rev then flash("下载的内容对不上，再试一次", "The download is damaged, try again"); return end
    local level, why = R.decode(data)
    if not level then flash("这个关卡你的版本玩不了：" .. why[2] .. "，请更新模组", "Your version can't play this level: " .. why[3]); return end
    if not M.localOf(id, rev) then table.insert(M.list, 1, { own = false, id = id, up = rev, name = shown(clean(name, R.C_NAME)), author = shown(clean(author, 24)), level = level, data = data, rev = rev }) end
    M.save()
    flash("下载好了，已经在你的本地关卡里", "Downloaded to your local levels")
end
function M.upload(m)
    local r = rk()
    if M.putting or not r then return end
    local ok, why = R.check(m.level)
    if not ok then flash((why[1] > 0 and "第 " .. why[1] .. " 层" or "") .. why[2], (why[1] > 0 and "Floor " .. why[1] .. " " or "") .. why[3]); return end
    if #m.data > R.C_BYTES then flash("关卡太大了，减少几种怪", "The level is too big, use fewer kinds of enemies"); return end
    -- 服务器上已经有我另一个关卡 / 旧内容：说清楚会清掉什么，点第二次才传
    local other
    for _, x in ipairs(M.list) do if x.own and x ~= m and x.up and x.up ~= "" then other = x end end
    if (other or m.up and m.up ~= "" and m.up ~= m.rev) and not (m.armed and now() - m.armed < 8) then
        m.armed = now()
        if other then flash("线上现在是你的「" .. other.name .. "」，会被这个换掉；再点一次上传", "This replaces your online level; click Upload again")
        else flash("内容改过：下载人数和最高进度会清零；再点一次上传", "Changed level: downloads and best run will reset; click Upload again") end
        return
    end
    m.armed = nil
    local f, err = io.open(UP, "w")
    if not f then flash("写不了文件：" .. tostring(err), "Can't write the file"); return end
    f:write(m.name, "\n", m.data, "\n"); f:close()
    M.save()
    if r.levelPut(m.rev) then M.putting = { m = m, rev = m.rev, at = now() } end
end
function M.takeDown(m)
    local r = rk()
    if M.putting or not r then return end
    if not (m.downAt and now() - m.downAt < 5) then m.downAt = now(); flash("再点一次就从服务器撤下", "Click again to take it down"); return end
    m.downAt = nil
    if r.levelDel() then M.putting = { m = m, rev = "-", at = now() } end
end
function M.onPut(p)
    local w = M.putting
    M.putting = nil
    if not w then return end
    if p.how == "ok" or p.how == "same" then
        for _, x in ipairs(M.list) do if x.own then x.up = "" end end      -- 一人一个：别的都不再是线上那份
        w.m.id, w.m.up = p.id, w.rev
        M.save()
        flash(p.how == "ok" and "上传好了，别人现在能下载" or "内容没变，只更新了名字", p.how == "ok" and "Uploaded, others can download it now" or "Same content, only the name was updated")
    elseif p.how == "del" then w.m.up = ""; M.save(); flash("已经从服务器撤下", "Taken down")
    elseif p.how == "full" then flash("服务器的关卡满了", "The server is full")
    elseif p.how == "bad" then flash("服务器没收：格式不对，请更新模组", "Rejected by the server, please update the mod")
    else flash("没传上去，服务器没回应（可能是旧版）", "Upload failed: no reply (old server?)") end
    M.refresh(1, "new")
end

-- ---------------------------------------------------------------- 本地
function M.create()
    local n = 0
    for _, m in ipairs(M.list) do if m.own then n = n + 1 end end
    if n >= M.OWN_MAX or #M.list >= M.MAX then flash("本地关卡满了，先删几个", "Too many local levels, delete some first"); return end
    local m = { own = true, id = "", up = "", name = T("我的关卡", "My level") .. (n > 0 and " " .. (n + 1) or ""), author = "", level = { floors = { { lv = 1, list = {} } } } }
    touch(m)
    table.insert(M.list, 1, m)
    M.save()
    M.pickLocal = m
    M.edit(m)
end
function M.delete(m)
    if not (m.delAt and now() - m.delAt < 5) then m.delAt = now(); flash(m.own and "再点一次删除（线上的不受影响）" or "再点一次删除", "Click again to delete"); return end
    for i, x in ipairs(M.list) do if x == m then table.remove(M.list, i); break end end
    if TW.cfg.map and TW.cfg.map.ref == m then TW.cfg.map = nil end
    M.pickLocal = nil
    M.save()
end
function M.rename(m)
    o.ui.ask("level", T("给关卡起个名字，最多 16 个字", "Name your level, up to 16 characters"), "", m.name, function(s)
        s = clean(s, R.C_NAME)
        if s ~= "" then m.name = s; M.dirty = now(); out("登楼关卡：改名「%s」", s) end
    end)
end
-- 拿这个关卡去打：在房间里（房主、没开打）就换上，不在房间就开一间
function M.play(m, team)
    local ok, why = R.check(m.level)
    if not ok then flash((why[1] > 0 and "第 " .. why[1] .. " 层" or "") .. why[2], (why[1] > 0 and "Floor " .. why[1] .. " " or "") .. why[3]); return end
    -- 只有和线上那份一模一样才带编号（最高进度记在线上那份上）
    local map = { name = m.name, author = m.own and T("我", "me") or m.author, id = m.up == m.rev and m.id or "", rev = m.rev, data = m.data, ref = m }
    local function set() if team then TW.setTeam(team) end; TW.setVariant("custom", map) end
    if o.inRoom() then set(); o.ui.go("main"); return end
    if M.dirty then M.save() end
    o.ui.host("tower", set, 2)
end

-- ---------------------------------------------------------------- 编辑
function M.edit(m) M.ed = m and { m = m, f = 1, kind = "mob", tier = 0 } or nil; if not m and M.dirty then M.save() end end
local E = {}
M.E = E
function E.fl() return M.ed.m.level.floors[M.ed.f] end
function E.addFloor(copy)
    local fs, cur = M.ed.m.level.floors, E.fl()
    if #fs >= R.C_FLOORS then flash("最多 " .. R.C_FLOORS .. " 层", "At most " .. R.C_FLOORS .. " floors"); return end
    local n = { lv = math.min(R.C_LEVEL, cur.lv + 1), pl = cur.pl, list = {} }      -- 指定了角色等级的，新的一层接着用
    if copy then n.hp = cur.hp; for i, x in ipairs(cur.list) do n.list[i] = { x[1], x[2] } end end
    table.insert(fs, M.ed.f + 1, n)
    M.ed.f = M.ed.f + 1
    M.ed.show = true
    touch(M.ed.m)
end
function E.delFloor()
    local fs = M.ed.m.level.floors
    if #fs <= 1 then return end
    table.remove(fs, M.ed.f)
    M.ed.f = math.min(M.ed.f, #fs)
    touch(M.ed.m)
end
function E.move(d)
    local fs, a, b = M.ed.m.level.floors, M.ed.f, M.ed.f + d
    if b < 1 or b > #fs then return end
    fs[a], fs[b] = fs[b], fs[a]
    M.ed.f = b
    M.ed.show = true
    touch(M.ed.m)
end
function E.level(d) local fl = E.fl(); fl.lv = R.clampInt(fl.lv + d, 1, R.C_LEVEL); touch(M.ed.m) end
function E.rest() local fl = E.fl(); fl.rest = not fl.rest; touch(M.ed.m) end
local function own(l)      -- 以前做的关卡三选一是自动给的：第一次动新设置的时候先按现在的样子写下来，再改
    if l.auto then local t = R.picksOf(l); for f, x in ipairs(l.floors) do x.pick = t[f] or nil end; l.auto = nil end
end
function E.char(d)      -- 角色等级；d = nil：自动（跟怪物等级）
    local l, fl, f = M.ed.m.level, E.fl(), M.ed.f
    own(l)
    if not d then fl.pl = nil; touch(M.ed.m); return end
    local P = R.custom("", l)
    local low, n = f > 1 and math.min(R.C_CHAR, P.eq(f - 1)) or 1, math.min(R.C_CHAR, P.eq(f)) + d
    if n < low and f > 1 and d < 0 then flash(string.format("前面的层角色已经到 %d 级，不会变弱", low), string.format("Already Lv %d on an earlier floor, it never drops", low)) end
    fl.pl = R.clampInt(n, low, R.C_CHAR)
    touch(M.ed.m)
end
function E.bossHp(d)      -- 这层每只 Boss 的血量百分比；d = nil：自动（按几只 Boss 折）
    local fl = E.fl()
    own(M.ed.m.level)
    fl.hp = d and R.clampInt(R.floorBossHp(fl) + d, R.C_BOSSHP[1], R.C_BOSSHP[2]) or nil
    touch(M.ed.m)
end
function E.pick()      -- 打完给不给三选一
    local l, fl = M.ed.m.level, E.fl()
    own(l)
    fl.pick = not fl.pick or nil
    touch(M.ed.m)
end
function E.count(key, d)      -- 加减一只；超了上限就不加
    local fl, C = E.fl(), R.catalog().byKey
    local at
    for i, x in ipairs(fl.list) do if x[1] == key then at = i end end
    if d > 0 then
        local n, boss = R.floorSum(fl), 0
        for _, x in ipairs(fl.list) do if C[x[1]] and C[x[1]].kind == "boss" then boss = boss + x[2] end end
        if n >= R.C_MOBS then flash("一层最多 " .. R.C_MOBS .. " 只", "At most " .. R.C_MOBS .. " enemies per floor"); return end
        if C[key].kind == "boss" and boss >= R.C_BOSSES then flash("一层最多 " .. R.C_BOSSES .. " 只 Boss", "At most " .. R.C_BOSSES .. " bosses per floor"); return end
        if at then fl.list[at][2] = fl.list[at][2] + 1 else fl.list[#fl.list + 1] = { key, 1 } end
    elseif at then
        fl.list[at][2] = fl.list[at][2] - 1
        if fl.list[at][2] < 1 then table.remove(fl.list, at) end
    end
    touch(M.ed.m)
end

-- ---------------------------------------------------------------- 画（图形界面 1600 × 900；U = base_gui.lua 的 SK.kit）
local function mmss(s) return string.format("%d:%02d", math.floor(s / 60), s % 60) end
local function ename(e) if e.en then return T(e.name, e.en) end return o.nameOf and o.nameOf(e.rec, e.name) or e.name end
local function scrollBy(U, id, x, y, w, h, total, vis)
    local K = U.K
    local first = math.max(0, math.min(U.scroll[id] or 0, total - vis))
    if K.over(x, y, w, h) and K.wheel ~= 0 then first = math.max(0, math.min(first + (K.wheel > 0 and 2 or -2), total - vis)); K.wheel = 0 end
    U.scroll[id] = first
    if total > vis then
        local th = math.max(30, h * vis / total)
        K.rect(x + w - 5, y + (h - th) * first / (total - vis), 4, th, U.COL.LINE)
    end
    return first
end
local function row(U, x, y, w, h, on)
    local hov, click = U.K.hit(x, y, w, h)
    if on then U.K.rect(x, y, w, h, U.COL.SEL); U.K.rect(x, y, 3, h, U.COL.LINE) elseif hov then U.K.rect(x, y, w, h, U.COL.HOVER) end
    return click
end
local function noteLine(U)
    if M.note and now() - M.note.at < 6 and now() >= M.note.at then U.text(U.K.cut(M.note.s, 19, 690), 676, 804, 696, 19, U.COL.GOLD, 2) end
end
local function summary(level)
    local boss, top, n = 0, 0, 0
    for _, fl in ipairs(level.floors) do local c, b = R.floorSum(fl); n = n + c; if b then boss = boss + 1 end; top = math.max(top, fl.lv) end
    return string.format(T("%d 层，%d 层有 Boss，共 %d 只，最高 %d 级", "%d floors, %d with a boss, %d enemies, up to Lv %d"), #level.floors, boss, n, top)
end
local function lines(U, s, x, y, w, size, c, max)
    for _, l in ipairs(U.K.wrap(s, size, w, max or 3)) do U.text(l, x, y, w + 10, size, c); y = y + size * 1.5 end
    return y
end
local function stateOf(m)
    if not m.own then return T("下载的", "Downloaded"), "MUTE" end
    if (m.up or "") == "" then return T("没上传", "Not uploaded"), "MUTE" end
    if m.up == m.rev then return T("已上传", "Online"), "GREEN" end
    return T("改过，还没重新上传", "Changed since upload"), "GOLD"
end
local function playButtons(U, m, y)
    if o.inRoom() then
        U.button(1064, y, 456, 58, T("这间房就玩这个", "Use it in this room"), { kind = "main", off = not o.canSet(), act = function() M.play(m) end })
    else
        U.button(1064, y, 222, 58, T("单人开打", "Play solo"), { kind = "main", act = function() M.play(m, 1) end })
        U.button(1298, y, 222, 58, T("双人开房", "Host duo"), { kind = "main", act = function() M.play(m, 2) end })
    end
end

function M.drawNet(U)
    local K, C, r = U.K, U.COL, rk()
    local ready, why
    if r and r.chalReady then ready, why = r.chalReady() end
    U.box(60, 160, 960, 610)
    U.box(1044, 160, 496, 610)
    local function middle(s, act, label)
        lines(U, s, 200, 400, 680, 22, C.MUTE, 3)
        if act then U.button(420, 500, 240, 52, label, { size = 20, act = act }) end
    end
    if not ready then
        if why == "server" and r.askServer then return middle(T("还没填大厅服务器，关卡存在大厅服务器上", "No lobby server set; levels live on the lobby server"), function() r.askServer(function() M.refresh(1); M.open("net") end) end, T("去填", "Set it")) end
        if why == "consent" and r.consentAsk then return middle(T("看别人的关卡要先同意这台服务器的排位条款", "Accept this server's ranked terms to browse levels"), function() r.consentAsk(function() M.refresh(1); M.open("net") end) end, T("看条款", "Review")) end
        return middle(T("要启用「武林盟主（排位）」才能看线上关卡：设置 → 玩法", "Enable the Ranked mod to browse levels: Settings → Game modes"))
    end
    if not M.net and not M.asking and not M.failed then M.refresh(1) end
    if M.failed then return middle(T("服务器没回应。可能是旧版服务器，还没有自定义关卡", "No reply. This server may be too old for custom levels"), function() M.refresh(1) end, T("重试", "Retry")) end
    if not M.net then return middle(T("正在获取关卡列表…", "Loading levels...")) end
    local rows = M.net.rows
    if #rows == 0 then return middle(T("还没有人上传关卡。去「本地关卡」编一个，做第一个", "Nobody has uploaded a level yet. Build one in Local levels")) end
    local cur = rows[1]
    for _, x in ipairs(rows) do if x.id == M.sel then cur = x end end
    for i, x in ipairs(rows) do
        local y = 166 + (i - 1) * 74
        if row(U, 66, y, 948, 70, x == cur) then M.sel = x.id end
        U.text(K.cut(x.name, 23, 420), 86, y + 22, 430, 23, C.PAPER)
        U.text(K.cut(string.format(T("%s · %d 层 · 最高 %d 级", "%s · %d floors · up to Lv %d"), x.author, x.floors, x.level), 17, 420), 86, y + 50, 430, 17, C.MUTE)
        U.text(string.format(T("%d 人下载", "%d downloads"), x.downloads), 520, y + 36, 130, 18, C.PAPER)
        U.text(x.best > 0 and string.format(T("第 %d / %d 层", "Floor %d / %d"), x.best, x.floors) or T("还没人打过", "No runs yet"), 670, y + 22, 330, 18, x.best >= x.floors and C.GOLD or x.best > 0 and C.PAPER or C.MUTE, 2)
        if x.best > 0 then U.text(K.cut(x.bestName, 17, 330), 670, y + 50, 330, 17, C.MUTE, 2) end
    end
    U.button(60, 782, 120, 44, T("上一页", "Prev"), { size = 20, off = M.net.page <= 1, act = function() M.refresh(M.net.page - 1) end })
    U.text(string.format("%d / %d", M.net.page, M.net.pages), 186, 804, 90, 20, C.PAPER, 1)
    U.button(282, 782, 120, 44, T("下一页", "Next"), { size = 20, off = M.net.page >= M.net.pages, act = function() M.refresh(M.net.page + 1) end })
    U.text(string.format(T("共 %d 个关卡", "%d levels"), M.net.total), 424, 804, 240, 18, C.MUTE)
    -- 右边：选中的
    local y = lines(U, cur.name, 1064, 196, 450, 28, C.PAPER, 2) + 6
    U.text(K.cut(T("作者：", "By ") .. cur.author, 19, 450), 1064, y, 450, 19, C.MUTE); y = y + 36
    U.text(string.format(T("%d 层，最高 %d 级", "%d floors, up to Lv %d"), cur.floors, cur.level), 1064, y, 450, 20, C.PAPER); y = y + 34
    U.text(string.format(T("%d 人下载过", "Downloaded by %d players"), cur.downloads), 1064, y, 450, 20, C.PAPER); y = y + 48
    U.text(T("最高进度", "Best run"), 1064, y, 450, 18, C.MUTE); y = y + 30
    if cur.best > 0 then
        y = lines(U, cur.bestName, 1064, y, 450, 23, C.GOLD, 2)
        U.text((cur.best >= cur.floors and T("打通", "Cleared") or string.format(T("第 %d 层", "Floor %d"), cur.best)) .. "  ·  " .. mmss(cur.bestSec), 1064, y + 2, 450, 20, C.PAPER)
    else U.text(T("还没人打过，你可以做第一个", "Nobody yet. Be the first"), 1064, y, 450, 20, C.PAPER) end
    local mine, have, old = cur.id == M.net.mine, M.localOf(cur.id, cur.rev), M.localOf(cur.id)
    if mine then lines(U, T("这是你上传的，在「本地关卡」里改", "This is yours. Edit it in Local levels"), 1064, 712, 450, 18, C.MUTE, 2)
    elseif have then
        U.text(T("已经下载，在你的本地关卡里", "Downloaded, in your local levels"), 1064, 670, 450, 18, C.GREEN)
        playButtons(U, have, 696)
    else
        if old then lines(U, T("作者改过了，你手上是旧的那份，照样能玩", "The author changed it. Your older copy still works"), 1064, 640, 450, 18, C.MUTE, 2) end
        U.button(1064, 696, 456, 58, M.getting and T("正在下载…", "Downloading...") or old and T("下载新的这份", "Download the new version") or T("下载", "Download"),
            { kind = "main", off = M.getting ~= nil, act = function() M.download(cur) end })
    end
end

function M.drawLocal(U)
    local K, C = U.K, U.COL
    U.box(60, 160, 960, 610)
    U.box(1044, 160, 496, 610)
    U.button(60, 782, 240, 44, T("新建关卡", "New level"), { size = 20, icon = "add", act = M.create })
    if #M.list == 0 then
        lines(U, T("这里放你自己编的和下载来的关卡，现在还是空的", "Levels you build or download show up here. Nothing yet"), 200, 430, 680, 22, C.MUTE, 2)
        return
    end
    local cur = M.list[1]
    for _, m in ipairs(M.list) do if m == M.pickLocal then cur = m end end
    local first = scrollBy(U, "tw_local", 60, 166, 956, 592, #M.list, 8)
    for i = 1, math.min(8, #M.list - first) do
        local m = M.list[first + i]
        local y = 166 + (i - 1) * 74
        if row(U, 66, y, 940, 70, m == cur) then M.pickLocal = m end
        U.text(K.cut(m.name, 23, 520), 86, y + 22, 530, 23, C.PAPER)
        U.text(K.cut((m.own and T("我编的", "Mine") or T("作者：", "By ") .. (m.author or "")) .. " · " .. string.format(T("%d 层", "%d floors"), #m.level.floors), 17, 520), 86, y + 50, 530, 17, C.MUTE)
        local s, c = stateOf(m)
        U.text(s, 690, y + 36, 300, 18, C[c], 2)
    end
    local y = lines(U, cur.name, 1064, 196, 450, 28, C.PAPER, 2) + 6
    local s, c = stateOf(cur)
    U.text(K.cut((cur.own and T("我编的", "Mine") or T("作者：", "By ") .. (cur.author or "")) .. "  ·  " .. s, 19, 450), 1064, y, 450, 19, C[c]); y = y + 38
    y = lines(U, summary(cur.level), 1064, y, 450, 19, C.PAPER, 3) + 10
    local r = rk()
    local canNet = r and r.chalReady and r.chalReady()
    if cur.own then
        U.button(1064, 440, 222, 52, T("编辑", "Edit"), { size = 21, act = function() M.edit(cur) end })
        U.button(1298, 440, 222, 52, T("改名", "Rename"), { size = 21, act = function() M.rename(cur) end })
        U.button(1064, 504, 222, 52, M.putting and T("正在传…", "Working...") or T("上传", "Upload"), { size = 21, off = M.putting ~= nil or not canNet, act = function() M.upload(cur) end })
        U.button(1298, 504, 222, 52, T("从线上撤下", "Take down"), { size = 21, off = M.putting ~= nil or not canNet or (cur.up or "") == "", act = function() M.takeDown(cur) end })
        lines(U, canNet and T("一个人在线上只能有一个关卡。内容改过再传算新关卡，下载人数和最高进度会清零", "One online level each. Uploading a changed level resets its downloads and best run")
            or T("上传要先填大厅服务器、同意排位条款", "Set a lobby server and accept the ranked terms to upload"), 1064, 586, 450, 16, C.MUTE, 3)
    else lines(U, T("下载来的关卡就是你自己的一份，作者以后再改、撤下，都不影响它", "This copy is yours: later changes by the author don't affect it"), 1064, 586, 450, 16, C.MUTE, 3) end
    U.button(1064, 640, 456, 42, T("删除", "Delete"), { size = 18, kind = "bad", act = function() M.delete(cur) end })
    playButtons(U, cur, 696)
end

local KINDS = { { "mob", "小怪", "Mobs" }, { "elite", "精英", "Elites" }, { "boss", "Boss", "Bosses" } }
local TIERS = { { 0, "全部", "All" }, { 1, "组1", "Group 1" }, { 2, "组2", "Group 2" }, { 3, "组3", "Group 3" } }      -- 不用游戏的难度名，免得以为是难度（12-23 用户）
function M.drawEdit(U)
    local K, C, ed = U.K, U.COL, M.ed
    local m, fs, cat = ed.m, ed.m.level.floors, R.catalog()
    ed.f = math.min(ed.f, #fs)
    local fl, picks = fs[ed.f], R.picksOf(m.level)
    U.heading(m.name, 60, 128, summary(m.level))
    -- 楼层
    U.box(60, 160, 330, 610)
    local VIS = 11
    if ed.show then ed.show = nil; local a = U.scroll.tw_fl or 0; if ed.f <= a then U.scroll.tw_fl = ed.f - 1 elseif ed.f > a + VIS then U.scroll.tw_fl = ed.f - VIS end end
    local first = scrollBy(U, "tw_fl", 60, 166, 326, 598, #fs, VIS)
    for i = 1, math.min(VIS, #fs - first) do
        local f = first + i
        local x, y = fs[f], 166 + (i - 1) * 54
        if row(U, 66, y, 312, 50, f == ed.f) then ed.f = f; U.scroll.tw_en = 0 end
        local n, boss = R.floorSum(x)
        U.text(string.format(T("第 %d 层", "Floor %d"), f), 84, y + 25, 110, 20, C.PAPER)
        U.text(string.format("Lv %d", x.lv), 190, y + 25, 70, 17, C.MUTE)
        U.text(n < 1 and T("空的", "Empty") or (boss and "Boss " or "") .. string.format(T("%d 只", "%d"), n), 226, y + 25, 98, 17, n < 1 and C.RED or boss and C.GOLD or C.PAPER, 2)
        if x.rest or picks[f] then U.text((x.rest and T("休", "R") or "") .. (picks[f] and T("选", "U") or ""), 328, y + 25, 48, 17, C.GREEN, 1) end
    end
    -- 这一层
    U.box(408, 160, 520, 610)
    U.text(string.format(T("第 %d 层", "Floor %d"), ed.f), 428, 188, 200, 24, C.GOLD)
    U.button(640, 168, 84, 40, T("上移", "Up"), { size = 17, off = ed.f <= 1, act = function() E.move(-1) end })
    U.button(730, 168, 84, 40, T("下移", "Down"), { size = 17, off = ed.f >= #fs, act = function() E.move(1) end })
    U.button(820, 168, 90, 40, T("删这层", "Delete"), { size = 17, kind = "bad", off = #fs <= 1, act = E.delFloor })
    U.text(T("怪物等级", "Level"), 428, 242, 120, 19, C.PAPER)
    for i, d in ipairs({ -10, -1, 1, 10 }) do
        local x = i <= 2 and 540 + (i - 1) * 66 or 540 + 132 + 74 + (i - 3) * 66
        U.button(x, 222, 60, 40, (d > 0 and "+" or "") .. d, { size = 18, act = function() E.level(d) end })
    end
    U.text(tostring(fl.lv), 672, 242, 68, 24, C.GOLD, 1)
    -- 玩家能力（按几级算）：兵器、属性、铸魂、饰品件数都按它；默认自动
    U.text(T("玩家能力", "Player"), 428, 292, 84, 19, C.PAPER)
    U.chip(514, 273, T("自动", "Auto"), fl.pl == nil, { size = 17, act = function() E.char(nil) end })
    for i, d in ipairs({ -10, -1, 1, 10 }) do
        U.button(({ 598, 660, 782, 844 })[i], 272, 58, 40, (d > 0 and "+" or "") .. d, { size = 18, act = function() E.char(d) end })
    end
    local ch = math.min(R.C_CHAR, R.custom("", m.level).eq(ed.f))
    U.text(ch >= R.C_CHAR and T("满", "MAX") or tostring(ch), 718, 292, 64, 24, fl.pl and C.GOLD or C.MUTE, 1)
    local rest = (fl.rest and "√ " or "") .. T("打完休息（可换装）", "Rest after (change gear)")
    U.chip(428, 322, rest, fl.rest == true, { act = E.rest })
    U.chip(428 + K.tw(rest, 19) + 34 + 12, 322, (picks[ed.f] and "√ " or "") .. T("打完给三选一", "Upgrade after"), picks[ed.f] == true, { act = E.pick })
    local n = R.floorSum(fl)
    U.text(string.format(T("这层的怪（%d / %d）", "Enemies (%d / %d)"), n, R.C_MOBS), 428, 388, 180, 19, C.PAPER)
    if R.bossSum(fl) > 0 then
        U.text(T("Boss 血量", "Boss HP"), 610, 388, 88, 17, C.PAPER)
        U.chip(700, 369, T("自动", "Auto"), fl.hp == nil, { size = 16, act = function() E.bossHp(nil) end })
        U.button(774, 369, 36, 38, "-", { size = 20, act = function() E.bossHp(-10) end })
        U.text(R.floorBossHp(fl) .. "%", 810, 388, 62, 19, fl.hp and C.GOLD or C.MUTE, 1)
        U.button(872, 369, 36, 38, "+", { size = 20, act = function() E.bossHp(10) end })
    end
    local vis = 6
    local top = scrollBy(U, "tw_en", 408, 410, 516, 346, #fl.list, vis)
    if #fl.list == 0 then lines(U, T("还没放怪。在右边点名字加进来，点几次加几只", "Empty. Click names on the right, once per enemy"), 428, 440, 470, 19, C.MUTE, 2) end
    for i = 1, math.min(vis, #fl.list - top) do
        local x = fl.list[top + i]
        local e = cat.byKey[x[1]]
        local y = 410 + (i - 1) * 57
        U.text(K.cut(e and ename(e) or x[1], 20, 270), 428, y + 26, 280, 20, e and (e.kind == "boss" and C.GOLD or C.PAPER) or C.RED)
        U.button(716, y + 6, 46, 40, "-", { size = 22, act = function() E.count(x[1], -1) end })
        U.text(tostring(x[2]), 764, y + 26, 52, 21, C.PAPER, 1)
        U.button(818, y + 6, 46, 40, "+", { size = 22, off = not e, act = function() E.count(x[1], 1) end })
    end
    -- 能放的怪
    U.box(946, 160, 594, 610)
    local x = 962
    for _, k in ipairs(KINDS) do x = x + 8 + U.chip(x, 172, T(k[2], k[3]), ed.kind == k[1], { size = 18, act = function() ed.kind = k[1]; U.scroll.tw_cat = 0 end }) end
    x = 962
    for _, k in ipairs(TIERS) do x = x + 8 + U.chip(x, 220, T(k[2], k[3]), ed.tier == k[1], { size = 17, act = function() ed.tier = k[1]; U.scroll.tw_cat = 0 end }) end
    local list = {}
    for _, e in ipairs(cat) do if e.kind == ed.kind and (ed.tier == 0 or e.tier == ed.tier) then list[#list + 1] = e end end
    local rowsVis = 11
    local cols = 2
    local a = scrollBy(U, "tw_cat", 946, 270, 590, 490, math.ceil(#list / cols), rowsVis)
    for i = 1, rowsVis * cols do
        local e = list[a * cols + i]
        if e then
            local cx, cy = 958 + ((i - 1) % cols) * 288, 270 + math.floor((i - 1) / cols) * 44
            if row(U, cx, cy, 282, 41, false) then U.act(function() E.count(e.key, 1) end, "加怪 " .. e.key) end
            U.text(K.cut(ename(e), 18, 262), cx + 12, cy + 21, 268, 18, e.kind == "boss" and C.GOLD or C.PAPER)
        end
    end
    U.button(60, 782, 160, 44, T("加一层", "Add floor"), { size = 19, icon = "add", act = function() E.addFloor(false) end })
    U.button(230, 782, 160, 44, T("复制这层", "Copy floor"), { size = 19, act = function() E.addFloor(true) end })
    U.button(408, 782, 160, 44, T("改名", "Rename"), { size = 19, act = function() M.rename(m) end })
    U.button(1380, 782, 160, 44, T("编好了", "Done"), { size = 20, kind = "main", act = function() M.edit(nil) end })
    noteLine(U)
end
function M.draw(U)
    if M.ed then return M.drawEdit(U) end
    local x = 60
    x = x + 10 + U.chip(x, 108, T("线上关卡", "Online"), M.tab == "net", { act = function() M.tab = "net"; if now() - (M.askedAt or -1e9) > 20 then M.refresh(1) end end })
    x = x + 10 + U.chip(x, 108, string.format(T("本地关卡（%d）", "Local levels (%d)"), #M.list), M.tab == "local", { act = function() M.tab = "local" end })
    if M.tab == "net" then
        x = 760
        for _, s in ipairs({ { "new", "最新", "Newest" }, { "hot", "下载最多", "Most downloaded" } }) do
            x = x + 10 + U.chip(x, 108, T(s[2], s[3]), M.sort == s[1], { size = 17, act = function() M.refresh(1, s[1]) end })
        end
        U.chip(x, 108, T("刷新", "Refresh"), false, { size = 17, act = function() M.refresh() end })
        M.drawNet(U)
    else M.drawLocal(U) end
    U.button(1380, 782, 160, 44, T("返回", "Back"), { size = 20, act = function() o.ui.go("main") end })
    noteLine(U)
end
function M.open(tab) if tab then M.tab = tab end; if M.tab == "net" and now() - (M.askedAt or -1e9) > 20 then M.refresh(1) end; o.ui.go(M.pageId) end
return M
end
