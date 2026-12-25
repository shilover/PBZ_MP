-- mods\challenge\init.lua —— 约战：面板里看战帖、应战、发战帖，和约战网页是同一块板（tools/challenge/README.md）。
--   pbz_challenge.lua      数据、自动填房间号、提示、页面
--   lobby_challenge.dll    联机程序插件，只管和大厅服务器收发（exts/challenge/lobby）
-- 大厅没开这个功能 = 页面写一句「此服务器未开放约战」，别的不受影响。
local M = ...
-- 同意项：manifest 里 consent=@server,@challenge，两项都同意了插件才发得出包（@server 按大厅地址绑定，换服务器会重新确认）。tools/gen_privacy.py 也读这张表
local CHALLENGE_TEXT = {
    challenge = { ver = 3,
        zh = { "发布战帖或应战时，会把你的昵称、玩法、时间、人数、附言和一串随机约战身份发给大厅服务器；昵称和附言会公开显示在游戏内约战页和这台服务器的约战网页上。",
               "房间号只给这张战帖的房主和应战者看。约定时间过后 2 小时，整张战帖从服务器删除。",
               "打开约战页会向大厅服务器读取战帖；你有未结束的战帖时，会在后台每隔约 20 秒查询一次。",
               "在游戏里填写约战网页给出的绑定码后，服务器会记下你的游戏和那个浏览器是同一个人，两边都能管理这些战帖，并在后台每隔约 1 分钟查询一次；你的联机昵称会同步过去，用来在网页上预填。绑定关系保留到你在任意一边解除为止。" },
        en = { "Posting or accepting a challenge sends your name, the mode, time, player count, note and a random challenge id to the lobby server; name and note are shown publicly on the in-game challenge page and on that server's challenge web page.",
               "Room codes are shown only to the host and the players who accepted. A challenge is deleted from the server 2 hours after its set time.",
               "Opening the challenge page reads challenges from the lobby server; while you have an open challenge it is checked in the background about every 20 seconds.",
               "If you enter a link code from the challenge web page, the server records that your game and that browser are the same person: both can manage these challenges, and they are checked in the background about once a minute. Your online name is sent along to prefill the forms on the web page. The link is kept until you remove it on either side." } },
}
local CHALLENGE_PRIVACY_TITLE = { challenge = { "约战", "Challenge board" } }

local UIS, P = M.use("ui"), M.use("pvp")
if not (UIS and UIS.addPage and UIS.addConsent and UIS.host and UIS.ask) then error("基础联机包没有提供 ui 服务（版本对不上？）") end
local c = P and P.rankedCtx and P.rankedCtx()
if not c then error("基础联机包还没准备好面板表") end
UIS.addConsent({ key = "challenge", title = CHALLENGE_PRIVACY_TITLE.challenge, text = CHALLENGE_TEXT.challenge }, M.name)

local CH = M.require("pbz_challenge")({
    T = c.T, out = c.out, now = c.now, cmd = c.netuiCmd, flash = c.netuiFlash, ui = UIS, UI = c.UI, NETUI = c.NETUI, MATCH = c.MATCH, COL = c.COL,
    dir = tostring(c.NET_DIR or ""),
    lobby = function() return c.UI.netuiRead(c.now()) or {} end,
    pref = function(k, v) if not PREF then return nil end if v ~= nil then PREF.set(k, v) end return PREF.get(k) end,
    mp = function() return P.multi and P.multi() end,
    mask = function(s) return WORDS and WORDS.mask(s) or s end,
    needServer = function(fn) if SRV and SRV.missing and SRV.missing() then SRV.open(fn, { "约战", "THE CHALLENGE BOARD" }); return true end return false end,
    -- 加载中 / 仅本地模式不发
    idle = function(lb) return lb.safe == "1" or (tonumber(rawget(_G, "PBZ_TRAVEL_UNTIL")) or 0) > os.time() end,
})
CH.pageId = UIS.addPage({ id = "board", title = "约战", titleEn = "CHALLENGES", back = "main", top = { "约战", "Board" }, dot = function() return CH.dot end,
    draw = function(U) CH.draw(U) end,
    build = function(items, T) items[#items + 1] = { label = T("此页需使用图形面板：系统设置 → 界面与语言 → 面板样式", "THIS PAGE NEEDS THE GRAPHIC PANEL: SETTINGS → DISPLAY") } end }, M.name)
M.provide("challenge", CH)

local loop, failed = (M.fornet and M.fornet.loop) or (FORNET and FORNET.loop), 0
if loop and loop.paced then
    loop.paced(0.3, function()
        local ok, err = pcall(CH.step)
        if ok then failed = 0 else failed = failed + 1; if failed <= 5 then M.log("!! 约战：%s", tostring(err)) end end
    end, function() return true end)
else M.log("!! 约战：没有 loop.paced，页面不会更新") end
M.log("约战已接上")
