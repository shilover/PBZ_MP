-- base_server.lua —— 12-22 "填大厅服务器"窗口（用户：武林盟主默认显示、创建房间时再问协议；协议过了再查有没有填服务器，没填就弹窗口，
-- 给一键使用默认服务器；服务器大厅开房、附近、排行榜这些要用服务器的功能都接同一个窗口）。
-- 顺序（12-22 用户改定）：标签页上什么都不问；点创建房间 / 房间列表 / 按房间号加入 → 没填服务器先翻到本页 → 填好后问协议 → 都过了才做刚才那件事
-- （创建房间 = 显示选玩法那页）。没同意就退回，下次点再问。
-- 全局 SRV；只有本页开着时才等联机程序回话，不轮询。
return function(P__)
local out, T, UI, NETUI, netuiCmd, netuiFlash, now = P__.out, P__.T, P__.UI, P__.NETUI, P__.netuiCmd, P__.netuiFlash, P__.now
local COL = P__.COL or {}
local CONSENT = UI.CONSENT

SRV = {
    DEFAULT = "pbzol.duckdns.org",     -- 一键使用的测试专用服务器（12-22 用户定的叫法；UDP 27020，端口省略）
    PAGE = "srvset",
    RANK_WAIT = 10.0,      -- 秒：武林盟主开房前等服务器登记好排位账号，最多这么久（到点照发，联机程序会说原因）
    pend = nil,            -- { fn, back, why, ranked = 等排位账号登记, setAt = 点了填的时刻, till }
}
local function lobby() return NETUI.lobby or {} end
function SRV.addr() return ((lobby().srv or ""):gsub("%s+", "")) end
function SRV.missing() return NETUI.lobby ~= nil and SRV.addr() == "" end

-- 填了服务器 → 直接做，返回 true；没填 → 翻到本页，填好后做。why = { zh, en } 用来干什么
function SRV.need(fn, why)
    if not SRV.missing() then fn(); return true end
    SRV.open(fn, why)
    return false
end
function SRV.open(fn, why, ranked)
    SRV.pend = { fn = fn, why = why, ranked = ranked, back = (NETUI.page ~= SRV.PAGE and NETUI.page ~= CONSENT.PAGE) and NETUI.page or "main" }
    NETUI.page, NETUI.sel = SRV.PAGE, 1
    out("填服务器窗口：%s", why and why[1] or "")
end
function SRV.close()
    local p = SRV.pend
    SRV.pend = nil
    NETUI.page, NETUI.sel = p and p.back or "main", 1
end

-- ---------------------------------------------------------------- 命令闸门
local NEED = { host = true, mphost = true, join = true, mpjoin = true, spectate = true }
local WHY = { host = { "创建房间", "HOST A ROOM" }, mphost = { "创建房间", "HOST A ROOM" }, join = { "加入房间", "JOIN A ROOM" },
              mpjoin = { "加入房间", "JOIN A ROOM" }, spectate = { "观战", "SPECTATE" }, airoom = { "同时开放房间", "HOST A ROOM DURING THE AI FIGHT" },
              airoommode = { "同时开放房间", "HOST A ROOM DURING THE AI FIGHT" }, cfgfetch = { "获取服务器数值表", "GET THE SERVER TABLE" } }
-- 这条命令要不要服务器：返回 要不要, 是不是武林盟主
local function rkOf(extra) return ("\n" .. (extra or "")):find("\nrk=1", 1, true) ~= nil end      -- 12-24 新版盟主房（服务器大厅里的多人房，带 rk=1）
function SRV.wants(cmd, extra, lb)
    extra = extra or ""
    if NEED[cmd] and rkOf(extra) then return true, true end
    if cmd == "cfgfetch" then return true, false end
    if cmd == "airoom" then
        return extra:find("on=1", 1, true) ~= nil and NETUI.viaServer(lb.airoommode or "lan"), false
    elseif cmd == "airoommode" then
        return lb.airoom == "1" and NETUI.viaServer(extra:match("mode=(%w+)") or ""), false
    end
    if not NEED[cmd] or not NETUI.viaServer(lb.mode or "") then return false end
    if extra:find("bridge=1", 1, true) then return false end
    local target = extra:match("target=([^\n]*)")
    if target and target:find("[%.:]") then return false end     -- IP / 桥接直连，不经服务器
    return true, lb.mode == "ranked"
end
local gate0 = CONSENT.gate
function CONSENT.gate(cmd, extra, replay)
    local lb = lobby()
    if NEED[cmd] and lb.mode == "ranked" then     -- 问协议 / 填服务器途中联机程序换掉了连接方式：不开，免得开成普通房
        local go = replay
        replay = function()
            if lobby().mode ~= "ranked" then
                netuiFlash(T("此服务器未开启武林盟主", "THIS SERVER HAS NO RANKED MODE"))
                out("!! 武林盟主：等确认时连接方式变成了 %s，这次不开房", tostring(lobby().mode))
                return
            end
            go()
        end
    end
    local rk = NEED[cmd] and rkOf(extra)
    if rk and lb.mode ~= "server" then netuiFlash(T("武林盟主仅限「服务器大厅」方式", "RANKED ROOMS NEED THE LOBBY SERVER CONNECTION")); return false end
    local want, ranked = SRV.wants(cmd, extra, lb)
    if want and SRV.missing() then SRV.open(replay, WHY[cmd]); return false end
    local old = (want or NEED[cmd] and lb.mode == "lan") and CONSENT.stale and CONSENT.stale()      -- 协议是一份：有一项没同意 / 有更新就问
    if old then return CONSENT.ask(old, replay) end
    if rk and not CONSENT.has("ranked") then return CONSENT.ask("ranked", replay) end
    if not gate0(cmd, extra, replay) then return false end
    if not want then return true end
    if ranked and not SRV.go and (lb.rkme or "") == "" then     -- 刚同意 / 刚换服务器：排位账号还没登记，等一下再开
        SRV.open(replay, WHY[cmd], true)
        SRV.pend.setAt, SRV.pend.rk = now(), rk
        return false
    end
    return true
end

-- 主页三个入口（创建房间 / 加入房间 / 房间列表）点下去先走这里：服务器 → 协议 →（排位登记），都过了才做 fn，不发命令。
-- 局域网不用填服务器，协议一样问（12-22 用户：三种方式统一规则）；真发命令时 CONSENT.gate 还会兜底查一次
function NETUI.ready(cmd, extra, fn)
    if CONSENT.gate(cmd, extra, function() NETUI.ready(cmd, extra, fn) end) then fn() end
end

-- ---------------------------------------------------------------- 12-25 用户：没设置服务器、这间房的成绩能计入排行（局域网 / 桥接）→ 房间页底部一个按钮
-- （先做过创建房间时弹窗，用户嫌烦换成按钮）。能不能计入排行由玩法说（多人模块 MP.ranks → 玩法钩子 ranks）；
-- 排位模块没启用、仅本地模式时填了也交不上，不出。填好后还要对这台服务器同意排位条款，不然成绩一样交不上
function SRV.upItem(lb)
    if not SRV.missing() or lb.safe == "1" or not ("," .. (lb.extp or "") .. ","):find(",ranked,", 1, true) then return nil end
    local mp = BASEHOOK and BASEHOOK.mp
    if not (mp and mp.ranks and mp.ranks() == true) then return nil end
    return { id = "srvup", label = T("输入大厅服务器参与排行", "SET A LOBBY SERVER TO BE RANKED"), act = function()
        SRV.open(function()
            CONSENT.ask("ranked", function() netuiFlash(T("已设置，本局起参与排行", "SET: YOUR RESULTS NOW COUNT")) end)
        end, { "参与排行", "BEING RANKED" })
    end }
end

-- 房间列表自己问协议（不走 CONSENT.gate）：没填服务器时按服务器绑定的那条永远记不上，会一直重复问（12-22 进游戏查出）
-- → 没填就先弹本页，填好再开列表（协议那时按填的那台问）
local openRooms0 = NETUI.openRooms
function NETUI.openRooms(...)
    if SRV.missing() and NETUI.viaServer(lobby().mode or "") then SRV.open(function() NETUI.openRooms() end, { "房间列表", "ROOM LIST" }); return end
    local mode = lobby().mode or ""
    local old = (mode == "lan" or NETUI.viaServer(mode)) and CONSENT.stale and CONSENT.stale()
    if old then return CONSENT.ask(old, NETUI.openRooms) end
    return openRooms0(...)
end

-- ---------------------------------------------------------------- 武林盟主标签：装了就一直列（没填服务器 / 还没问到服务器支持时联机程序不报）
NETUI.modesRaw = NETUI.modes
function NETUI.modes()
    local l, lb = NETUI.modesRaw(), lobby()
    if NETUI.rankNew and NETUI.rankNew(lb) then      -- 12-24 盟主不再是单独的连接方式
        local r = {}
        for _, m in ipairs(l) do if m ~= "ranked" then r[#r + 1] = m end end
        return r
    end
    if lb.safe == "1" or not ("," .. (lb.extp or "") .. ","):find(",ranked,", 1, true) or not (UI.MODE_HOST_LABEL or {}).ranked then return l end
    local r = {}
    for _, m in ipairs(l) do if m == "ranked" then return l end end
    for _, m in ipairs(l) do r[#r + 1] = m; if m == "server" then r[#r + 1] = "ranked" end end
    return r
end

-- ---------------------------------------------------------------- 页
local function set(addr)
    SRV.pend.setAt = now()
    netuiCmd("server", "server=" .. addr .. "\n")
end
function SRV.step(tn)
    local p, lb = SRV.pend, lobby()
    if not p then return end
    if SRV.missing() then
        if p.setAt and tn - p.setAt > 6.0 then p.setAt = nil end     -- 地址认不出（联机程序那边状态行写原因）：按钮放回来
        return
    end
    if p.ranked then
        p.till = p.till or tn + SRV.RANK_WAIT
        if p.rk then
            if NETUI.rankUse then NETUI.rankUse(lb) end
            local why = (lb.rksup == "0" or lb.mode ~= "server") and T("此服务器未开启武林盟主", "THIS SERVER HAS NO RANKED MODE")
                        or lb.rkold == "1" and string.format(T("武林盟主需 v%s 或更高版本，请先更新", "RANKED NEEDS v%s OR NEWER - PLEASE UPDATE"), lb.rkminver or "?")
            if why then SRV.close(); netuiFlash(why); return end
        elseif lb.mode ~= "ranked" then     -- 联机程序发现这台服务器没开排位，自己换回了服务器大厅
            SRV.close()
            netuiFlash(T("此服务器未开启武林盟主", "THIS SERVER HAS NO RANKED MODE"))
            return
        end
        if (lb.rkme or "") == "" and tn < p.till then return end
    end
    SRV.close()
    SRV.go = p.ranked      -- 刚等过登记：这一次不再等
    local ok, err = pcall(p.fn)
    SRV.go = nil
    if not ok then out("!! 填服务器窗口：%s", tostring(err)) end
end
function SRV.items(lb, tn, items)
    local p = SRV.pend
    if not p then NETUI.page = "main"; return false end
    SRV.step(tn)
    if NETUI.page ~= SRV.PAGE then return false end
    local why = p.why and T(p.why[1], p.why[2])
    if not SRV.missing() or p.setAt then
        items[#items + 1] = { label = T("大厅服务器：", "LOBBY SERVER: ") .. (SRV.addr() ~= "" and SRV.addr() or "…") }
        items[#items + 1] = { label = p.ranked and T("正在登记排位账号，完成后自动继续…", "REGISTERING YOUR RANKED ACCOUNT, PLEASE WAIT...")
                                      or T("正在保存服务器，完成后自动继续…", "SAVING THE SERVER, PLEASE WAIT..."), col = COL.orange }
        items[#items + 1] = { label = T("取消", "CANCEL"), act = SRV.close }
        return
    end
    items[#items + 1] = { label = why and string.format(T("「%s」需先设置大厅服务器", "\"%s\" NEEDS A LOBBY SERVER"), why) or T("需先设置大厅服务器", "A LOBBY SERVER IS NEEDED"), col = COL.orange }
    items[#items + 1] = { label = T("使用测试专用服务器（", "USE THE TEST SERVER (") .. SRV.DEFAULT .. T("）", ")"), col = COL.green, act = function() set(SRV.DEFAULT) end }
    items[#items + 1] = { label = T("自定义服务器地址…", "ENTER ANOTHER SERVER..."),
                          act = function() UI.editStart("server", T("大厅服务器 域名或 IP[:端口]", "LOBBY SERVER HOST[:PORT]"), "", "1.2.3.4:27020") end }
    items[#items + 1] = { label = T("取消", "CANCEL"), act = SRV.close }
end
UI.page(SRV.PAGE, SRV.items, { "联机 · 设置大厅服务器", "ONLINE · LOBBY SERVER" })

UI.needServer = SRV.need      -- 玩法 mod（排位的排行榜等）用
end
