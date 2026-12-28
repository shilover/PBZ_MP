-- PBZ_MP —— 影之刃零 联机 PvP 原型（版本号见下方 VERSION）
-- 路线：防守方判定。对手在本机用一个"独立角色"代表（SpawnActor 玩家同类 + AIController；v0.13.0 起不再 CreatePlayer，
--       因为多一个本地玩家会让游戏菜单永久打不开）。对手出招 = 在它身上激活同名技能，打没打中、弹没弹开交给游戏原生战斗系统。
-- 网络：UE4SS 的 Lua 没有 socket，读写模组目录 net/ 下的文本文件，由同目录的联机窗口 PBZLobby.exe（或测试用 sidecar.py）收发 UDP。
-- 开发在源码仓库里做，游戏目录里只放部署后的文件
--
-- 正式流程：双方打开模组目录里的"PBZLobby.exe"，一方点"创建房间"，另一方填 IP（或双击局域网房间）点"加入"。
--   连上后对手自动出现，客机自动传送到主机身边；两边都按 F1 准备 → 倒计时 → 先赢 2 回合。
--
-- 键位（单独按 F 键，不带 Ctrl —— Ctrl 在游戏里是影之武装攻击）。v0.17.1 起避开 Phantom Pact（F3 / F4 / F5，
-- 它用 IsInputKeyDown 读，带不带修饰键都算）、UE4SS 控制台 F10、Steam 截图 F12；F9 会被 UHSMFF 的 Ctrl+F9 顺带触发，只放无害的状态：
--   F1  准备 / 取消准备；对局中 3 秒内连按两次 = 弃权
--   F2  把你现在站的位置和朝向存成 PvP 场地中心（主机的为准；两人在中心两侧各 5 米，面对面）
--   F9  状态（调试）
--   F12 手动造对手角色（测试用；正式流程连上会自动出现）。v0.17.8：F11 是游戏自带的全屏切换，不能用（§36）
--   F6  藏起对手角色、回到单人（对局中会先中止）
--   F7  开始 / 停止录制自己的动作（给幽灵对手用）
--   F8  让对手角色回放最近一次录制（单机对练）
--   Home 游戏内联机面板（v0.18.0 net-ui）：选连接方式（Steam 好友 / 局域网 / 服务器大厅 / Steam 大厅；v0.20.2–v0.20.3 虚拟局域网并进局域网、广域网并进服务器大厅）、建房、加入、断开。
--        面板开着时 PgUp/PgDn 选、End 确定（选中连接方式时 End = 换下一种）。联机窗口没开会自动以后台模式启动（docs/NETWORK_UI.md）

local UEHelpers = require("UEHelpers")

local VERSION = "0.36.08"
local TAG = "[PBZ_MP] "
-- v0.14.0：所有文件都放在模组自己的目录（…/Mods/PBZ_MP/），不再写死本机的游戏路径，别人的电脑上也能用。
-- 从本脚本的路径推出模组目录（脚本在 PBZ_MP/Scripts/main.lua）；拿不到时退回 UE4SS 的工作目录（游戏 exe 所在的 platform/steam）下的相对路径
local ROOT_TRIED = {}
local function modRoot()
    local cands = {}
    local function add(d)
        if d and d ~= "" then cands[#cands + 1] = (d:gsub("\\", "/"):gsub("/+$", "")) end
    end
    -- 0) F6：fornet 宿主（Scripts\main.lua）装本文件（games\pbz\main.lua）时给的模组目录
    if type(FORNET) == "table" then add(FORNET.ROOT) end
    -- 1) UE4SS 把本模组 Scripts 目录的绝对路径放进了 package.path
    for entry in tostring(package.path or ""):gmatch("[^;]+") do
        local d = entry:gsub("\\", "/"):match("^(.*[/]PBZ_MP)/[Ss]cripts/")
        add(d)
    end
    -- 2) 本脚本自己的路径
    local ok, info = pcall(debug.getinfo, 1, "S")
    local src = ok and info and info.source or ""
    add((src:gsub("^@", ""):gsub("\\", "/"):match("^(.*)/[Ss]cripts/[^/]+$")))
    -- 3) 相对路径（工作目录不一定是游戏 exe 所在目录，所以要逐个验证）
    add("ue4ss/Mods/PBZ_MP"); add("Mods/PBZ_MP"); add("platform/steam/ue4ss/Mods/PBZ_MP")
    for _, d in ipairs(cands) do
        local f = io.open(d .. "/Scripts/main.lua", "r")
        ROOT_TRIED[#ROOT_TRIED + 1] = d .. (f and " ✓" or " ✗")
        if f then f:close(); return d end
    end
    return cands[1] or "ue4ss/Mods/PBZ_MP"
end
local ROOT = modRoot()
if type(FORNET) ~= "table" then FORNET = { ROOT = ROOT, GAME_DIR = ROOT .. "/Scripts", SCRIPTS = ROOT .. "/Scripts", standalone = true } end     -- F6：老布局 / 测试里没有宿主
local LOG = "mp_probe.log"          -- §219 文件名；实际写 logs/<日期>/<这个名字>（LOGBUF.path）
local NET_DIR = ROOT .. "/net"
local REC_DIR = ROOT .. "/rec"
local F_LOCAL = NET_DIR .. "/state_local.txt"
local F_REMOTE = NET_DIR .. "/state_remote.txt"
-- §147 双开（-allowmultipleinstances）两份游戏共用这个文件夹，日志以前交错写进同一个 mp_probe.log 分不清。
-- 第一份每 5 秒在 net/log_owner.txt 写"编号 时间"（看门狗里写）；启动时发现别人的、15 秒内写过 → 我是第二份，日志写 mp_probe_2.log
INST = { FILE = NET_DIR .. "/log_owner.txt", STALE = 15, BEAT = 5, slot = 1, at = -100,
         id = tostring(os.time()) .. "-" .. tostring({}):gsub("^table: ", "") }
function INST.claim()
    local f = io.open(INST.FILE, "r")
    local line = f and f:read("*l")
    if f then f:close() end
    local oid, ot = (line or ""):match("^(%S+) (%d+)$")
    if oid and oid ~= INST.id and os.time() - tonumber(ot) < INST.STALE then INST.slot = 2 end
    INST.beat()
    return INST.slot
end
function INST.beat()
    if INST.slot ~= 1 or os.time() - INST.at < INST.BEAT then return end
    INST.at = os.time()
    local f = io.open(INST.FILE, "w")
    if f then f:write(INST.id, " ", tostring(INST.at), "\n"); f:close() end
end
-- §151 双开第二份另用一个 net 目录（net2）：联机程序 DLL 按自己所在目录找 net、还有单实例锁，两份游戏抢同一个联机程序
-- （11-08 09:27 实测：先开的那份面板"联机程序没响应"）。第二份改走 PBZLobby.exe --dir net2，管道名 / lobby.txt / 设置都分开
-- §153 第二份也用 DLL：DLL 拿不到"第一份"锁就自己用 net2（锁 / 管道名带 pid，§152）；DLL 不行才退回 exe --dir net2
if INST.claim() == 2 then
    LOG = "mp_probe_2.log"
    NET_DIR = ROOT .. "/net2"
    F_LOCAL, F_REMOTE = NET_DIR .. "/state_local.txt", NET_DIR .. "/state_remote.txt"
    pcall(os.execute, string.format('mkdir "%s" 2>nul', NET_DIR:gsub("/", "\\")))
end

local PLACE_DIST = 300.0     -- 替身归位：你正前方多远
local REPLAY_DIST = 500.0    -- 回放起点：你正前方多远（录制时的"正前方"会朝向你）
local MAX_SPEED = 900.0
local CATCHUP_SPEED, SNAP_DIST = 1400.0, 900.0    -- 落后 200 以上时的追赶速度上限；超过 SNAP_DIST 才直接瞬移
local LAG_DIST, LAG_SEC = 300.0, 2.0               -- 落后 LAG_DIST 以上持续 LAG_SEC 秒（追不上 / 被卡住）也瞬移
-- v0.23.2 出招中不瞬移：替身开始重放对方的攻击后 ATK_HOLD 秒内，只有离得超过 SNAP_ATK 才瞬移，也不按"追不上"瞬移；
-- 这一招打完还远，再照常校正。2026-11-04 23:05–23:19 实测 38 次瞬移里 20 次在替身刚出招时（出招前冲 + 网络位置没跟上），
-- 出招中途被拉回去最难看，攻击判定的位置也跟着被拉走
local ATK_HOLD, SNAP_ATK = 1.8, 2000.0

local ST = {
    p1pc = nil, secondPC = nil, secondPawn = nil, testMonster = nil,
    ticks = 0, stableTicks = 0, lastTickAt = 0, driverGen = 0,
    setCache = {}, ascCache = {},
    tagFn = nil,              -- 能用的取标签方式，nil=没试过，false=都不行
    watch = { p1 = {}, pup = {}, mon = {} },
    hpTrace = 0, hpTraceSeen = nil,
    lastPupAction = nil,      -- { name, at }
    atkList = nil, atkIdx = 0,
    abList = nil, abIdx = 0,
    brakeSaved = nil,
    mapLoads = 0,             -- v0.27.12 加载过几次地图（加载钩子数），界面控件记下自己是哪一次建的（§93）
}

local NET = { seq = 0, lastSeq = -1, lastRecvAt = -100, pos = nil, vel = nil, yaw = 0.0,
              evId = 0, events = {}, prevAbs = nil,           -- 发送：本机技能事件
              lastEvIn = 0, sub = {}, wTried = nil,            -- 接收：已处理到的事件编号
              rx = 0, evIn = 0, evLost = 0, driving = false,
              judges = {}, judgeHp = nil, resId = 0, results = {}, judged = {},   -- M3 防守方判定
              lastResIn = 0, applied = {}, stagger = nil, remoteHp = nil,        -- M3 攻击方收结果
              resSeen = {}, RES_OOO = 64 }                     -- §370 收过的结果号（晚到的照收，比最大的小 RES_OOO 以上当旧包）
-- M4 对局（v0.10.0）。role = nil / "host"（按 F4 发起的一方，说了算）/ "client"（跟随对方的 mt）。
-- me / op = 我 / 对方的回合分；dead = 我在第几回合倒下（0 = 本回合没倒）；wire = 随状态包发出去的字段
local MATCH = { role = nil, state = "idle", round = 0, me = 0, op = 0, t0 = 0, arena = nil, center = nil,
                dead = 0, win = "-", id = 0, lock = nil, hold = {}, pupFell = 0,
                wire = { mt = "", arena = "", dead = 0, rdy = 0, quit = 0, asp = "" }, ready = false }
local REC = { on = false, frames = nil, t0 = 0, ox = 0, oy = 0, oz = 0, oyaw = 0 }
local REP = { on = false, frames = nil, t0 = 0, i = 1, ax = 0, ay = 0, az = 0, ayaw = 0, lastM = "" }
local abilitiesOf   -- 前置声明：回放要用，定义在下面 M0 段
local finishDeflect     -- 前置声明：精防/普通防御分类，定义在 M3 段

-- L3（docs/FORNET_LAYERS.md）：基础联机包发给往上加的 mod 的事件（观战等自己订阅，基础联机包不按名字调它们）+ 对局占用锁。
-- 有 4net 的 mod 机制就走它的事件总线（mod 用 M.on 订阅）；老布局 / 测试（没有 FORNET.emit）走这里的小总线。全局：主块 local 满 200 个
-- 事件：base.feedSrc(t, tn) 带来源的包（主机转发的观战两路）/ base.tick(tn) / base.session(was, kv, wasRelay) / base.mapLoad() /
--       base.matchOver(won, role) / base.roomRows(items, T, lb, cmd, flash) 房间里的面板行 / base.roomCat.spec(sub, T, notHost, flash, lb, cmd) /
--       问一圈 base.navKey(what)（面板关着时 PgUp / PgDn，谁接了谁用）
BASEHOOK = { bus = {}, warned = {} }
-- 多人房的查询口（L5 收尾 11-14）：管多人房的玩法 mod 经 pvp.setMp(对象) 登记到 BASEHOOK.mp；
-- 基础联机包只问这里（"在不在多人房"、多人房设置、对决…），不认具体是哪个 mod。没登记 = 一律按不在多人房
BASEHOOK.mp = nil
function BASEHOOK.setMp(o) BASEHOOK.mp = o end
-- 多人房当前玩法给的挂接点（pbz_multi.lua 的 MP.modeHook；扩展玩法 ext.hooks）。没有 = nil，照老路走
function BASEHOOK.modeHook(key, any)
    local m = BASEHOOK.mp
    if not (m and m.modeHook) then return nil end
    local ok, h = pcall(m.modeHook, key, any)
    return ok and h or nil
end
function BASEHOOK.inMp()
    local p = BASEHOOK.mp
    return (p and p.inMp and p.inMp()) and true or false
end
function BASEHOOK.on(ev, fn)
    if FORNET and FORNET.emit then return FORNET.on(ev, fn) end
    local l = BASEHOOK.bus[ev] or {}
    BASEHOOK.bus[ev] = l
    l[#l + 1] = fn
    return true
end
function BASEHOOK.emit(ev, ...)
    if FORNET and FORNET.emit then return FORNET.emit(ev, ...) end
    local l = BASEHOOK.bus[ev]
    if not l then return 0 end
    for _, fn in ipairs(l) do pcall(fn, ...) end
    return #l
end
function BASEHOOK.ask(ev, ...)
    if FORNET and FORNET.ask then return FORNET.ask(ev, ...) end
    for _, fn in ipairs(BASEHOOK.bus[ev] or {}) do
        local ok, v = pcall(fn, ...)
        if ok and v then return v end
    end
    return nil
end
function BASEHOOK.me() return FORNET_BASE and FORNET_BASE.name or "base" end
-- 对局被别的玩法占着（观战 / 以后的独立玩法驱动替身、藏角色）：返回占用者的名字，没有返回 false。
-- 基础联机包据此不挪角色、不解锁血、不显示对手血条、不换替身……（以前这些地方写死看 ST.spec.on）
function BASEHOOK.otherScene()
    local S = FORNET and FORNET.modsys
    if S and S.holder then
        local h = S.holder("match")
        if h == "multi" then return false end     -- 多人 / 对决对局是真人在打，不是"角色藏着、冻着"的场景（落地检查、防虚空照旧）
        return (h ~= nil and h ~= BASEHOOK.me()) and h or false
    end
    return (ST.spec and ST.spec.on) and "spec" or false      -- 没有 mod 机制（老布局 / 测试）：只有观战会这样
end
function BASEHOOK.title(h)
    local S = FORNET and FORNET.modsys
    local m = S and S.byName and S.byName[h]
    local t = m and m.manifest and m.manifest.title
    if t and t ~= "" then return t end
    return h == "spec" and "观战" or tostring(h)
end
-- 1v1 开局占"对局"：空着 / 自己占着 → 占上；被往基础联机包上加的 mod（needs=base）占着 → 照旧开（以前它们之间靠各自的判断，
-- 比如观战在 MATCH.role 时不开），不占；被独立玩法占着 → 不开局，返回 false + 谁
function BASEHOOK.take()
    local S = FORNET and FORNET.modsys
    if not (S and S.acquire) then return true end
    local me = BASEHOOK.me()
    local ok, who = S.acquire(me, "match")
    if ok then return true end
    local m = S.byName and S.byName[who]
    for _, d in ipairs(m and m.needs or {}) do
        if d.name == me then
            if not BASEHOOK.warned[who] then     -- out 是后面才定义的主块 local，这里看不到，用全局 FNLOG
                BASEHOOK.warned[who] = true
                if FNLOG and FNLOG.out then FNLOG.out("对局占用：%s 占着（它是往基础联机包上加的），1v1 照旧开局", who) end
            end
            return true
        end
    end
    return false, who
end
function BASEHOOK.give()
    local S = FORNET and FORNET.modsys
    if S and S.release then S.release(BASEHOOK.me(), "match") end
end

-- ============================================================ 基础设施

-- §84 日志攒着写：以前每行都 打开 / 追加 / 关闭 一次 mp_probe.log（对局里每秒几行到几十行）。攒到 MAX 行或 SEC 秒写一次
-- （驱动每次也看一眼，没新日志时不会一直攒着）；带 "!!" 的（出错）马上写。游戏崩了最多丢最后 SEC 秒的普通日志。
-- 全局（主代码块的 local 已满 200 个）
-- §89 每行日志以前还 print 一份，UE4SS 再一行一行写进 ue4ss/UE4SS.log（对局里每秒十几行，剩下最频繁的写盘）。
-- 现在只有出错（"!!"）和少数关键行（"==" 开头、管道、版本）进 UE4SS 控制台 / UE4SS.log；全部日志照旧在 mp_probe.log。
-- 要看全部：PRINT_ALL = true
-- F4a（docs/FORNET_SPLIT.md）：LOGBUF / out 原样搬到 fornet_log.lua；这里只装模块、取别名，行为一字不差。全局：主块 local 已满 200 个
FNLOG = (function()
    local ok, mk = pcall(require, "fornet_log")
    if ok and FORNET and FORNET.adopt then mk = FORNET.adopt("fornet_log", mk) end     -- F6：实例登记到宿主（FORNET.mods）
    if not ok then ok, mk = pcall(dofile, ROOT .. "/Scripts/fornet_log.lua") end
    if not (ok and type(mk) == "function") then error("fornet_log.lua 加载失败：" .. tostring(mk)) end
    return mk({ ROOT = ROOT, LOG = LOG, TAG = TAG, keyPrints = { "PBZ_MP v" } })     -- 版本行也进 UE4SS 控制台（§89）
end)()
LOGBUF = FNLOG.LOGBUF
local out = FNLOG.out
if INST.slot == 2 then out("双开：另一份游戏在跑（net/log_owner.txt 15 秒内写过），这份的日志写 logs/<日期>/mp_probe_2.log（§147 / §219）") end

-- main.lua 瘦身（docs/MAIN_SLIM.md）：从这里搬出去的段落在同目录 base_<名>.lua，形如 return function(ctx) … return 导出表 end。
-- 原位置写 X = BASEPARTS.load("<名>", { 要用到的 main.lua 东西 })。载不进来直接报错（基础联机包整个不加载，比缺一块悄悄跑强）。
-- 全局表（最外层 local 已经很多，不再加）
BASEPARTS = { loaded = {} }
function BASEPARTS.load(name, ctx)
    local file = "base_" .. name
    local ok, mk = pcall(require, file)
    if not ok then
        local dir = (FORNET_BASE and FORNET_BASE.dir) or (ROOT .. "/Scripts")
        ok, mk = pcall(dofile, dir .. "/" .. file .. ".lua")
    end
    if not (ok and type(mk) == "function") then error("基础联机包少了 " .. file .. ".lua 或载入失败：" .. tostring(mk)) end
    local api = mk(ctx or {}) or {}
    BASEPARTS.loaded[name] = api
    return api
end
-- 拆分大文件（docs/SPLIT_FILES.md）：整段原样搬出去的文件 base_<名>.lua 形如 return function(P__) … return 段外要用的名字 end。
-- 原位置写 local a, b = BASEPARTS.part("base_<名>", { 用到的外面的局部变量 })；返回值原样（多个）交回来。载不进来直接报错。
function BASEPARTS.file(file)
    local ok, r = pcall(require, file)
    if ok then return r end
    return dofile(((FORNET_BASE and FORNET_BASE.dir) or (ROOT .. "/Scripts")) .. "/" .. file .. ".lua")
end
function BASEPARTS.part(file, P)
    local ok, mk = pcall(require, file)
    if not ok then
        local dir = (FORNET_BASE and FORNET_BASE.dir) or (ROOT .. "/Scripts")
        ok, mk = pcall(dofile, dir .. "/" .. file .. ".lua")
    end
    if not (ok and type(mk) == "function") then error("基础联机包少了 " .. file .. ".lua 或载入失败：" .. tostring(mk)) end
    return mk(P)
end


-- F4c-2：桥接 DLL（例如 Steam 扩展包里那一个）由扩展包 ext\<名>\init.lua 经 API.native.load 载进游戏进程；基底不再直接加载任何具体服务的 DLL
-- ============================================================ 游戏适配层（v0.23.0，HANDOVER §59）
-- 直接调游戏的代码在同目录的 pbz_game.lua。和 pbz_abilities 一样靠 UE4SS 放进 package.path 的 Scripts 目录 require；
-- 万一 require 不到，按上面从 package.path 推出的 ROOT 直接加载（不写死路径）
local G
do
    -- L2（docs/FORNET_LAYERS.md）：适配层 games\pbz\adapter.lua 提供服务 game = { new = pbz_game 的构造函数 }；没有（老布局 / 测试）照旧 require
    local svc = FORNET and FORNET.use and FORNET.use("game")
    local ok, mk = true, type(svc) == "table" and svc.new or nil
    if type(mk) ~= "function" then ok, mk = pcall(require, "pbz_game") end
    if not (ok and type(mk) == "function") then
        out("!! require pbz_game 失败（%s），改从 %s 加载", tostring(mk), (((FORNET or {}).GAME_DIR or (ROOT .. "/Scripts")) .. "/pbz_game.lua"))
        mk = dofile((((FORNET or {}).GAME_DIR or (ROOT .. "/Scripts")) .. "/pbz_game.lua"))
    end
    G = mk({ out = out, ST = ST, NET = NET, MATCH = MATCH, PLACE_DIST = PLACE_DIST, NET_DIR = NET_DIR,
             profNote = function(key, ms)
                 if PROF and PROF.on and ms > 0 then
                     PROF.acc[key] = (PROF.acc[key] or 0) + ms
                     PROF.note(key, ms)
                 end
             end,
             logFlush = LOGBUF.flush })     -- §386 钩子回调里"进入 / 读参数"要立刻落盘（mp_probe.log 是攒着写的）
end
-- 下面这些名字和搬家前一样，调用处不用改
local full, pathOf, valid, try, rawProp, shortName, short, sameObj = G.full, G.pathOf, G.valid, G.try, G.rawProp, G.shortName, G.short, G.sameObj
local fnameStr, eachArr, getP1PC, getP1, puppet, gstat, now, attrSetOf = G.fnameStr, G.eachArr, G.getP1PC, G.getP1, G.puppet, G.gstat, G.now, G.attrSetOf
local attrOf, hpOf, setAttr, ascOf, factionComp, factionValue, factionName, anyToStr = G.attrOf, G.hpOf, G.setAttr, G.ascOf, G.factionComp, G.factionValue, G.factionName, G.anyToStr
local montageOf, montageByName, playOn, tagsOf, activeAbilities, setYaw, facePlayer, placeInFront = G.montageOf, G.montageByName, G.playOn, G.tagsOf, G.activeAbilities, G.setYaw, G.facePlayer, G.placeInFront
local setBraking, equipWeapon, mapName, stateComp, tagReport, noStealthByGE, removePuppet, createPuppet = G.setBraking, G.equipWeapon, G.mapName, G.stateComp, G.tagReport, G.noStealthByGE, G.removePuppet, G.createPuppet
local findMonster, NO_STEALTH_TAGS, montages, cutMontage = G.findMonster, G.NO_STEALTH_TAGS, G.montages, G.cutMontage
local lockingTarget, setLockTarget, yawOf = G.lockingTarget, G.setLockTarget, G.yawOf
abilitiesOf = G.abilitiesOf
-- 12-08 §520 各玩法共用的机制（HERE 同一帧只读一次 / 留住资源什么时候放，LOD 替身分档 + 按帧率自动开关）在 base_share.lua
BASEPARTS.part("base_share", { out = out, ST = ST, G = G, getP1 = getP1, valid = valid })
mapName = HERE.mapName       -- §520 1b 地图名同一帧只读一次（下面各段拿到的都是这个）
-- 12-08 §521 包 2：世界代号 / 动过什么的登记 / 共享扫描 / 地图块数、报错去重限频、每帧循环、玩法分项计时（WORLD / ERRLOG / LOOP，base_world.lua）
BASEPARTS.part("base_world", { out = out, ST = ST, G = G, now = function(...) return now(...) end })
-- 12-08 §521 2e / 2f：观战镜头（平滑跟一个人 / 建镜头 / 切视角 / 自由视角）、观战时藏起自己 / 等脚下地面（CAM / SELFHIDE，base_cam.lua）
BASEPARTS.part("base_cam", { out = out, ST = ST, G = G, LO = G.LO, getP1 = getP1, valid = valid, now = function(...) return now(...) end })
-- 12-08 §522 包 3：替身池 / Boss 血条认领 / 头顶条 / 低血补满 / 连按两次 / 跟到房主 / 名单（PUPPOOL / BARCLAIM / OHTAG / ROOMKEEP / PRESS2 / FOLLOWHOST / ROSTER，base_room.lua）
BASEPARTS.part("base_room", { out = out, G = G, valid = valid, now = function(...) return now(...) end })
-- 12-24 名字屏蔽词（WORDS，base_words.lua）：别人起的名字显示前过一遍
BASEPARTS.part("base_words", { out = out, data = function() return BASEPARTS.file("base_words_data") end })
-- 12-08 §523 包 4：剩余时间 m:ss / 角度折算、脱困"恢复操作"（TOOLS / CTRLFIX，base_tools.lua）
BASEPARTS.part("base_tools", { G = G, getP1 = function(...) return getP1(...) end, valid = valid })

-- ↓ 文件 / 管道 / 身份 / 观察器 / 悬空 / 替身移动 / 武器与配装同步 / 受击动作 / 录制入口 搬到 base_puppet.lua（拆分大文件，docs/SPLIT_FILES.md）
local FN, fileWrite, fileReadKV, watchActor, hpTraceStep, drivePuppet, pupAction, weaponOfAbility, RECM = BASEPARTS.part("base_puppet", {
    ROOT = ROOT, NET_DIR = NET_DIR, REC_DIR = REC_DIR, F_LOCAL = F_LOCAL,
    REPLAY_DIST = REPLAY_DIST, MAX_SPEED = MAX_SPEED, CATCHUP_SPEED = CATCHUP_SPEED, SNAP_DIST = SNAP_DIST,
    LAG_DIST = LAG_DIST, LAG_SEC = LAG_SEC, ATK_HOLD = ATK_HOLD, SNAP_ATK = SNAP_ATK,
    ST = ST, NET = NET, MATCH = MATCH, REC = REC,
    REP = REP, out = function(...) return out(...) end, G = G, pathOf = pathOf,
    valid = valid, try = try, rawProp = rawProp, short = short,
    getP1 = function(...) return getP1(...) end, puppet = puppet, now = function(...) return now(...) end, attrSetOf = attrSetOf,
    attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr, montageOf = function(...) return montageOf(...) end,
    activeAbilities = function(...) return activeAbilities(...) end, setYaw = setYaw, mapName = mapName,
})
-- ↓ 网络（收发包、状态包） 搬到 base_net.lua（拆分大文件，docs/SPLIT_FILES.md）
local EV_KEEP = BASEPARTS.part("base_net", {
    NET_DIR = NET_DIR, NET = NET, MATCH = MATCH, out = function(...) return out(...) end,
    G = G, full = full, pathOf = pathOf, valid = valid,
    rawProp = rawProp, shortName = shortName, eachArr = eachArr, getP1 = function(...) return getP1(...) end,
    puppet = puppet, attrOf = function(...) return attrOf(...) end, setAttr = setAttr, ascOf = ascOf,
    tagsOf = tagsOf, fileWrite = function(...) return fileWrite(...) end, fileReadKV = function(...) return fileReadKV(...) end,
})
-- ↓ 饰品等级 / 对局难度 / 数值表接线 + M3 判定结果回传 搬到 base_judge.lua（拆分大文件，docs/SPLIT_FILES.md）
local JUDGE_WIN, RES_NAME, isAttackAbility, DEFLECT_ANIMS, firstExisting, playNamed, puppetAttacking, suppressLocalReact, staggerNameFor, addResult, openJudge, netJudge, applyRemoteResult, SB__finishDeflect = BASEPARTS.part("base_judge", {
    ROOT = ROOT, NET_DIR = NET_DIR, REC_DIR = REC_DIR, ST = ST,
    NET = NET, MATCH = MATCH, finishDeflect = finishDeflect, out = function(...) return out(...) end,
    G = G, full = full, valid = valid, rawProp = rawProp,
    shortName = shortName, sameObj = sameObj, getP1 = function(...) return getP1(...) end, puppet = puppet,
    now = function(...) return now(...) end, attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr,
    montageOf = function(...) return montageOf(...) end, montageByName = montageByName, playOn = playOn, activeAbilities = function(...) return activeAbilities(...) end,
    montages = montages, cutMontage = cutMontage, fileWrite = function(...) return fileWrite(...) end, fileReadKV = function(...) return fileReadKV(...) end,
    weaponOfAbility = weaponOfAbility,
})
finishDeflect = SB__finishDeflect
-- ↓ §104 替身反应预测 / 追帧纠正 + §105.3 + §396 红蓝光反击链诊断 搬到 base_predict.lua（拆分大文件，docs/SPLIT_FILES.md）
BASEPARTS.part("base_predict", {
    NET_DIR = NET_DIR, ST = ST, NET = NET, MATCH = MATCH,
    REP = REP, out = function(...) return out(...) end, G = G, pathOf = pathOf,
    valid = valid, rawProp = rawProp, getP1 = function(...) return getP1(...) end, puppet = puppet,
    now = function(...) return now(...) end, attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr,
    montageOf = function(...) return montageOf(...) end, cutMontage = cutMontage, yawOf = yawOf, RES_NAME = RES_NAME,
    isAttackAbility = isAttackAbility, DEFLECT_ANIMS = DEFLECT_ANIMS, playNamed = playNamed, puppetAttacking = puppetAttacking,
})
-- ↓ §161 精防硬直 / §423 / §173.7 / §302 拙壁盾 / §448 琵琶 搬到 base_combat.lua（拆分大文件，docs/SPLIT_FILES.md）
BASEPARTS.part("base_combat", {
    NET_DIR = NET_DIR, ST = ST, NET = NET, MATCH = MATCH,
    REP = REP, out = function(...) return out(...) end, G = G, pathOf = pathOf,
    valid = valid, try = try, rawProp = rawProp, sameObj = sameObj,
    getP1 = function(...) return getP1(...) end, puppet = puppet, now = function(...) return now(...) end, attrOf = function(...) return attrOf(...) end,
    hpOf = function(...) return hpOf(...) end, setAttr = setAttr, montageOf = function(...) return montageOf(...) end, montageByName = montageByName,
    playOn = playOn, activeAbilities = function(...) return activeAbilities(...) end, yawOf = yawOf, RECM = RECM,
    isAttackAbility = isAttackAbility, playNamed = playNamed, staggerNameFor = staggerNameFor, openJudge = openJudge,
})
-- ↓ §108 血瓶 / 延迟 / §100 / 大招资源诊断 / 蓄力 / 空中 / 武器平衡规则 / 发包收包 搬到 base_sync.lua（拆分大文件，docs/SPLIT_FILES.md）
local AIR, netSend, netRecv, PUPPET_NO_LOCAL_DAMAGE = BASEPARTS.part("base_sync", {
    VERSION = VERSION, ROOT = ROOT, NET_DIR = NET_DIR, REC_DIR = REC_DIR,
    F_LOCAL = F_LOCAL, F_REMOTE = F_REMOTE, ST = ST, NET = NET,
    MATCH = MATCH, REP = REP, out = function(...) return out(...) end, G = G,
    full = full, pathOf = pathOf, valid = valid, try = try,
    rawProp = rawProp, sameObj = sameObj, getP1 = function(...) return getP1(...) end, puppet = puppet,
    now = function(...) return now(...) end, attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr,
    montageOf = function(...) return montageOf(...) end, montageByName = montageByName, activeAbilities = function(...) return activeAbilities(...) end, equipWeapon = equipWeapon,
    mapName = mapName, cutMontage = cutMontage, lockingTarget = lockingTarget, FN = FN,
    fileWrite = function(...) return fileWrite(...) end, fileReadKV = function(...) return fileReadKV(...) end, RECM = RECM, EV_KEEP = EV_KEEP,
    JUDGE_WIN = JUDGE_WIN, RES_NAME = RES_NAME, isAttackAbility = isAttackAbility, playNamed = playNamed,
    puppetAttacking = puppetAttacking, addResult = addResult, openJudge = openJudge, applyRemoteResult = applyRemoteResult,
})
-- ↓ M0 状态 / dump / 实验 + 替身不能被暗杀 搬到 base_m0.lua（拆分大文件，docs/SPLIT_FILES.md）
local protectPuppet, fixPuppetLockPoint, REL, netStep, PROBE, startNoStealthLoop = BASEPARTS.part("base_m0", {
    VERSION = VERSION, ATK_HOLD = ATK_HOLD, ST = ST, NET = NET,
    REP = REP, out = function(...) return out(...) end, G = G, pathOf = pathOf,
    valid = valid, try = try, rawProp = rawProp, getP1 = function(...) return getP1(...) end,
    puppet = puppet, now = function(...) return now(...) end, attrSetOf = attrSetOf, attrOf = function(...) return attrOf(...) end,
    hpOf = function(...) return hpOf(...) end, setAttr = setAttr, ascOf = ascOf, factionName = function(...) return factionName(...) end,
    montageOf = function(...) return montageOf(...) end, setBraking = setBraking, stateComp = stateComp, tagReport = tagReport,
    noStealthByGE = noStealthByGE, NO_STEALTH_TAGS = NO_STEALTH_TAGS, setLockTarget = setLockTarget, yawOf = yawOf,
    drivePuppet = function(...) return drivePuppet(...) end, netJudge = function(...) return netJudge(...) end, AIR = AIR, netSend = function(...) return netSend(...) end,
    netRecv = function(...) return netRecv(...) end, PUPPET_NO_LOCAL_DAMAGE = PUPPET_NO_LOCAL_DAMAGE,
})
-- ============================================================ M4：对局流程（v0.10.0）
-- 主机（按 F4 的一方）说了算：倒计时 → 交手 → 回合结束 → …… 先赢 MATCH.toWin 回合者胜（v0.26.3 起按局数设置，开局时定下）。
-- 每台机器只管自己倒没倒：对局期间自己挂 GE_LockHealth（血量最低 0.01，不会真死、不回篝火），
-- 血量 ≤ DEAD_HP 就算本回合倒下，发 dead=<回合>。主机据此判回合胜负，用
--   mt=<状态>:<回合>:<主机分>:<客机分>:<本回合赢家 h|c|d|->:<局号>   arena=<中心 x:y:z:yaw>
-- 广播，客机跟随。双方出生点在中心两侧各 SPAWN_D，面对面。
-- 处决对局里双方都禁用：替身挂 GE_LockHealth（v0.9.25 起），自己对局期间也挂（同一个 GE 带 CanNotBeExecuted）。
-- 处决是双人配对动画，两边位置 / 时机都要对齐，单机无法验证同步，留到有第二台机器再做
-- 包在一个函数里：主块的 local 已经接近 Lua 的 200 个上限（v0.10.0 加进来直接超了）
local M4 = (function()
local CD_SEC, REND_SEC, END_SEC, FIGHT_SHOW = FMATCH.TIMES.CD, FMATCH.TIMES.REND, FMATCH.TIMES.END, FMATCH.TIMES.FIGHT_SHOW     -- F4a：定义在 fornet_match.lua
-- ↓ M4 对局流程 + §291 共用规则生命周期 + §210 规则指纹 搬到 base_match.lua（拆分大文件，docs/SPLIT_FILES.md）
local SPAWN_D, DEAD_HP, LOST_SEC, ARENA_FILE, savedByBreakRegen, refill, lockSelf, unlockSelf, fallDown, holdStep, refillPotions, SAFE, safePlace, setArena, LANG, langPoll, T, textActor, COL_LABEL, COL_WHITE, COL_GRAY, COL_GREEN, COL_RED, COL_ORANGE, HUD, HUD_PX, HUD_ROWS, HUD_Y, hudLog, showHud, umgColor, umgRoot, umgSet, placeText, placeTextFrame, FRIEND, syncFaction, PP, QUIT_SEC, matchRows, TOAST_SEC, TOAST_OF, wireUpdate, enter, startMatchNow, SESSION_FILE, sessionRole = BASEPARTS.part("base_match", {
    ROOT = ROOT, NET_DIR = NET_DIR, REC_DIR = REC_DIR, ST = ST,
    NET = NET, MATCH = MATCH, abilitiesOf = abilitiesOf, out = function(...) return out(...) end,
    G = G, pathOf = pathOf, valid = valid, try = try,
    rawProp = rawProp, short = short, sameObj = sameObj, fnameStr = fnameStr,
    getP1PC = getP1PC, getP1 = function(...) return getP1(...) end, puppet = puppet, now = function(...) return now(...) end,
    attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, factionComp = factionComp, factionName = function(...) return factionName(...) end,
    montageByName = montageByName, playOn = playOn, setYaw = setYaw, mapName = mapName,
    montages = montages, setLockTarget = setLockTarget, FN = FN, fileReadKV = function(...) return fileReadKV(...) end,
    firstExisting = firstExisting, REL = REL, CD_SEC = CD_SEC, FIGHT_SHOW = FIGHT_SHOW,
})
-- ↓ §238 开战点 / 传送 / 界面三态 搬到 base_arena.lua（拆分大文件，docs/SPLIT_FILES.md）
local MAPGO, MAPGO_ARM_SEC, matchStart, followHost, lobbyStep, UI, NETUI, NETUI_QUICK, netModeName, clipText, lobbyAlive, netuiRead, netuiCmd, netuiEnsure, GUI, editCommit, editEnd, editStart, inputMode, joinItem, netuiFlash, netuiTargets, perPage, roomOpen, roomPages = BASEPARTS.part("base_arena", {
    VERSION = VERSION, ROOT = ROOT, NET_DIR = NET_DIR, ST = ST,
    NET = NET, MATCH = MATCH, out = function(...) return out(...) end, G = G,
    full = full, valid = valid, try = try, rawProp = rawProp,
    getP1PC = getP1PC, getP1 = function(...) return getP1(...) end, puppet = puppet, now = function(...) return now(...) end,
    hpOf = function(...) return hpOf(...) end, setYaw = setYaw, mapName = mapName, FN = FN,
    fileWrite = function(...) return fileWrite(...) end, fileReadKV = function(...) return fileReadKV(...) end, REL = REL, PROBE = PROBE,
    SPAWN_D = SPAWN_D, LOST_SEC = LOST_SEC, ARENA_FILE = ARENA_FILE, SAFE = SAFE,
    safePlace = safePlace, setArena = setArena, LANG = LANG, T = T,
    textActor = textActor, COL_LABEL = COL_LABEL, COL_WHITE = COL_WHITE, COL_GRAY = COL_GRAY,
    COL_GREEN = COL_GREEN, COL_RED = COL_RED, COL_ORANGE = COL_ORANGE, HUD = HUD,
    HUD_ROWS = HUD_ROWS, HUD_Y = HUD_Y, umgColor = umgColor, umgRoot = umgRoot,
    FRIEND = FRIEND, PP = PP, QUIT_SEC = QUIT_SEC, TOAST_SEC = TOAST_SEC,
    wireUpdate = wireUpdate, enter = enter, startMatchNow = startMatchNow, SESSION_FILE = SESSION_FILE,
    sessionRole = sessionRole,
})
-- ↓ §114 AI 装备页 + 排位 / 房间设置等面板页 搬到 base_aiload.lua（拆分大文件，docs/SPLIT_FILES.md）
local netuiStatus, netuiRows, BG_DOWN, BG_HOVER, BG_NONE, BG_OFF, BG_ROW, BG_SEL, guiBg, guiClicked, guiLabel, guiRoot, guiVis, netuiSetOpen = BASEPARTS.part("base_aiload", {
    ST = ST, NET = NET, MATCH = MATCH, out = function(...) return out(...) end,
    getP1 = function(...) return getP1(...) end, now = function(...) return now(...) end, FN = FN, fileWrite = function(...) return fileWrite(...) end,
    LANG = LANG, T = T, COL_LABEL = COL_LABEL, COL_GREEN = COL_GREEN, G = G,
    COL_ORANGE = COL_ORANGE, sessionRole = sessionRole, MAPGO = MAPGO, UI = UI,
    NETUI = NETUI, NETUI_QUICK = NETUI_QUICK, netModeName = netModeName, clipText = clipText,
    netuiCmd = netuiCmd, GUI = GUI, editStart = editStart, joinItem = joinItem,
    netuiFlash = netuiFlash, netuiTargets = netuiTargets, perPage = perPage, roomOpen = roomOpen,
    roomPages = roomPages,
})
UI.onLobby = WORDS and WORDS.lobby      -- 12-24 屏蔽词：联机程序给的对手名 / 房间名 / 最近 / 好友 / 黑名单，读进来就换
-- ↓ §112 快捷语 / 面板拖动条 / §85 AI 开房等真人 / 探针 搬到 base_chatui.lua（拆分大文件，docs/SPLIT_FILES.md）
local netuiKey, matchStep, saveArena, medProbe, shareProbe, swapTest, respawnRecover, medProbe2, uiWord = BASEPARTS.part("base_chatui", {
    VERSION = VERSION, NET_DIR = NET_DIR, ST = ST, NET = NET,
    MATCH = MATCH, out = function(...) return out(...) end, G = G, full = full,
    pathOf = pathOf, valid = valid, try = try, rawProp = rawProp,
    shortName = shortName, short = short, sameObj = sameObj, eachArr = eachArr,
    getP1PC = getP1PC, getP1 = function(...) return getP1(...) end, puppet = puppet, gstat = gstat,
    now = function(...) return now(...) end, attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr,
    activeAbilities = function(...) return activeAbilities(...) end, equipWeapon = equipWeapon, mapName = mapName, fileWrite = function(...) return fileWrite(...) end,
    fileReadKV = function(...) return fileReadKV(...) end, REL = REL, PROBE = PROBE, DEAD_HP = DEAD_HP,
    LOST_SEC = LOST_SEC, ARENA_FILE = ARENA_FILE, savedByBreakRegen = savedByBreakRegen, refill = refill,
    lockSelf = lockSelf, unlockSelf = unlockSelf, fallDown = fallDown, holdStep = holdStep,
    langPoll = langPoll, T = T, textActor = textActor, COL_LABEL = COL_LABEL,
    COL_WHITE = COL_WHITE, COL_GRAY = COL_GRAY, COL_GREEN = COL_GREEN, COL_RED = COL_RED,
    COL_ORANGE = COL_ORANGE, HUD = HUD, HUD_PX = HUD_PX, hudLog = hudLog,
    showHud = showHud, umgRoot = umgRoot, umgSet = umgSet, placeText = placeText,
    syncFaction = syncFaction, PP = PP, matchRows = matchRows, TOAST_SEC = TOAST_SEC,
    TOAST_OF = TOAST_OF, wireUpdate = wireUpdate, enter = enter, startMatchNow = startMatchNow,
    sessionRole = sessionRole, MAPGO = MAPGO, MAPGO_ARM_SEC = MAPGO_ARM_SEC, followHost = followHost,
    lobbyStep = lobbyStep, UI = UI, NETUI = NETUI, clipText = clipText,
    lobbyAlive = lobbyAlive, netuiRead = netuiRead, netuiCmd = netuiCmd, netuiEnsure = netuiEnsure,
    GUI = GUI, editCommit = editCommit, editEnd = editEnd, inputMode = inputMode,
    netuiFlash = netuiFlash, netuiTargets = netuiTargets, perPage = perPage, roomPages = roomPages,
    netuiStatus = netuiStatus, netuiRows = netuiRows, BG_DOWN = BG_DOWN, BG_HOVER = BG_HOVER,
    BG_NONE = BG_NONE, BG_OFF = BG_OFF, BG_ROW = BG_ROW, BG_SEL = BG_SEL,
    guiBg = guiBg, guiClicked = guiClicked, guiLabel = guiLabel, guiRoot = guiRoot,
    guiVis = guiVis, netuiSetOpen = netuiSetOpen,
})
-- 12-22 填大厅服务器窗口 + 武林盟主标签常驻（全局 SRV，base_server.lua）；包住 CONSENT.gate / NETUI.modes，要在 base_online 之前
BASEPARTS.part("base_server", { out = function(...) return out(...) end, T = T, UI = UI, NETUI = NETUI, netuiCmd = netuiCmd, netuiFlash = netuiFlash,
    now = function(...) return now(...) end, COL = { orange = COL_ORANGE, green = COL_GREEN } })
-- 12-22 所有功能合成一份协议（base_consent.lua）；要在 base_server 之后（用它记的"没填服务器时点的同意"）
BASEPARTS.part("base_consent", { out = function(...) return out(...) end, T = T, UI = UI, NETUI = NETUI, LANG = LANG, PREF = FN.PREF,
    now = function(...) return now(...) end, COL = { orange = COL_ORANGE, green = COL_GREEN, label = COL_LABEL } })
-- 12-21 在线模式（标题栏开关；没在房间里时显示附近也开着的玩家，全局 ONLINE，base_online.lua）
BASEPARTS.part("base_online", { out = function(...) return out(...) end, G = G, valid = valid, now = function(...) return now(...) end,
    getP1 = function(...) return getP1(...) end, T = T, UI = UI, NETUI = NETUI, netuiCmd = netuiCmd, netuiFlash = netuiFlash, MATCH = MATCH, MAPGO = MAPGO,
    COL = { orange = COL_ORANGE, label = COL_LABEL, green = COL_GREEN, gray = COL_GRAY, white = COL_WHITE } })
-- 0.36 图形界面（全局 GUISKIN，base_gui.lua；画布工具 fornet_ui_kit.lua）。载不进来只记日志，照旧用原来的鼠标面板
do
    local okK, mkK = pcall(BASEPARTS.file, "fornet_ui_kit")
    local okS, errS = false, mkK
    if okK then okS, errS = pcall(function()
        local out_ = function(...) return out(...) end
        UI.skin = BASEPARTS.part("base_gui", { out = out_, T = T, LANG = LANG, UI = UI, NETUI = NETUI, GUI = GUI, HUD = HUD, G = G, now = function() return now() end, valid = valid,
            VERSION = VERSION, NET = NET, WBAN = WBAN, ACC = ACC, AIL = AIL, PREF = FN.PREF, MATCH = MATCH, netuiCmd = netuiCmd, netuiFlash = netuiFlash,
            kit = mkK({ out = out_, now = function() return os.clock() end, valid = valid }), icons = BASEPARTS.file("base_guiicons"),
            places = function() return MAPGO.PLACES end,
            f1 = function() matchStart() end,      -- 武林盟主 / 旧版 1v1 房间页的「准备」= 按 F1
            inFight = function()
                local mp = BASEHOOK.mp
                if mp and mp.inMp and mp.inMp() then return mp.panelSmall and mp.panelSmall() or false end
                -- 旧版 1v1 / 武林盟主 / 本地 AI：按过 F1、在对局里、或正在看别人打
                if MATCH.role ~= nil or (ST.spec and ST.spec.on) then return true end
                return MATCH.ready and "ready" or false
            end })
    end) end
    if not okS then UI.skin = nil; out("!! 图形界面载不进来：%s，用原来的鼠标面板", tostring(errS)) end
end
-- 12-24 手柄（全局 PAD，base_gamepad.lua；docs/GAMEPAD.md）。载不进来只记日志，键鼠照旧
do
    local okP, errP = pcall(BASEPARTS.part, "base_gamepad", { out = function(...) return out(...) end, T = T, G = G, UI = UI, NETUI = NETUI, GUI = GUI, valid = valid, getP1PC = getP1PC,
        MATCH = MATCH, NET_DIR = NET_DIR, key = netuiKey, f1 = function() matchStart() end, saveArena = saveArena, chat = function() CHAT.open(true) end,
        uiNext = function() UIM.next("手柄") end, uiName = function() return UIM.name() end,
        inFight = function() return GUISKIN and GUISKIN.inFight and GUISKIN.inFight() or false end })
    if not okP then UI.pad = nil; PAD = nil; out("!! 手柄模块载不进来：%s", tostring(errP)) end
end
-- ↓ 界面探针 / 自动出招 / 读动画 / 替身生成收起钩子 搬到 base_uiprobe.lua（拆分大文件，docs/SPLIT_FILES.md）
local npcExperiment, zhanmaTest, zhanmaCheck, AUTOHIT, autoHitStep = BASEPARTS.part("base_uiprobe", {
    ROOT = ROOT, NET_DIR = NET_DIR, ST = ST, NET = NET,
    MATCH = MATCH, abilitiesOf = abilitiesOf, out = function(...) return out(...) end, G = G,
    full = full, pathOf = pathOf, valid = valid, try = try,
    rawProp = rawProp, shortName = shortName, short = short, sameObj = sameObj,
    eachArr = eachArr, getP1PC = getP1PC, getP1 = function(...) return getP1(...) end, puppet = puppet,
    now = function(...) return now(...) end, attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr,
    ascOf = ascOf, factionComp = factionComp, factionName = function(...) return factionName(...) end, anyToStr = anyToStr,
    setYaw = setYaw, facePlayer = facePlayer, placeInFront = placeInFront, fileReadKV = function(...) return fileReadKV(...) end,
    isAttackAbility = isAttackAbility, PROBE = PROBE, uiWord = uiWord,
})
return { step = matchStep, start = matchStart, saveArena = saveArena, place = placeTextFrame, medProbe = medProbe,
         zhanmaTest = zhanmaTest, zhanmaCheck = zhanmaCheck, autoHitStep = autoHitStep, autohit = AUTOHIT,
         npcExperiment = npcExperiment, uiProbe = function(tag) MATCH.uiProbe(tag) end,
         respawnRecover = respawnRecover, medProbe2 = medProbe2, shareProbe = shareProbe, swapTest = swapTest,
         refillPotions = function() refillPotions("F2 手动") end, netui = netuiKey,
         -- v0.24.0 对手血条（OPPBAR，在这个函数外面）要用：Phantom Pact 连着没、对方昵称
         ppOn = function() return PP.on end, T = T,
         -- 2026-11-05 切图冻结（驱动段，在这个函数外面）要用：MAPGO 是这里的局部表，导出同一张表
         mapgo = MAPGO,
         -- §141 观战代码（pbz_spec.lua，在这个函数外面）要用：给联机程序发命令、面板闪一行字（2026-11-07 19:03 实测：
         -- 以前在外面直接写 netuiCmd / netuiFlash 拿到的是 nil，观战断开 / 排队换人 / 准备超时的命令都没发出去）
         cmd = netuiCmd, flash = netuiFlash, panelOpen = function() return NETUI.open end,
         -- §149.1 读档换世界时清掉落地保护记着的旧角色（SAFE 是这里的局部表，M4.forgetWorld 在外面看不到）
         forgetSafe = function() SAFE.guard = nil end,
         -- §141.14 退出观战时把玩家安全放到主机站过的地面旁边（safePlace 是这里的局部函数）
         safePlace = safePlace,
         -- 多人混战 ②d（pbz_multi.lua）：倒下判定（含慈母护符那种"致命一刀同时破防回血"）、倒地动作停在最后一帧
         mpDead = function(p1, hp, tn) return not (TRAINING and TRAINING.infinite("hp")) and (hp <= DEAD_HP or savedByBreakRegen(p1, hp, tn)) end, fallDown = fallDown,
         peerName = function() local lb = netuiRead(now()) or {}; return (lb.peername or "") ~= "" and lb.peername or nil end }
end)()
-- ↓ 对手血条 + §406 破军冲锋减伤 搬到 base_oppbar.lua（拆分大文件，docs/SPLIT_FILES.md）
local keepPuppetAlive, OPPBAR = BASEPARTS.part("base_oppbar", {
    NET_DIR = NET_DIR, REC_DIR = REC_DIR, PLACE_DIST = PLACE_DIST, ST = ST,
    NET = NET, MATCH = MATCH, abilitiesOf = abilitiesOf, out = function(...) return out(...) end,
    G = G, pathOf = pathOf, valid = valid, try = try,
    rawProp = rawProp, short = short, sameObj = sameObj, getP1 = function(...) return getP1(...) end,
    puppet = puppet, attrOf = function(...) return attrOf(...) end, hpOf = function(...) return hpOf(...) end, setAttr = setAttr,
    ascOf = ascOf, factionComp = factionComp, factionValue = factionValue, factionName = function(...) return factionName(...) end,
    montageByName = montageByName, playOn = playOn, tagsOf = tagsOf, facePlayer = facePlayer,
    placeInFront = placeInFront, stateComp = stateComp, removePuppet = removePuppet, createPuppet = createPuppet,
    findMonster = findMonster, montages = montages, pupAction = pupAction, RECM = RECM,
    PROBE = PROBE, M4 = M4,
})
-- ============================================================ 主循环

local function onTick()
    ST.ticks = ST.ticks + 1
    -- Reuse the game clock for this tick. Each lookup crosses the Lua/UE boundary.
    local tn = now()
    FMATCH.guard(CFG, "err", "数值表刷新", CFG.refresh, tn)     -- §158 / §196 联机程序从大厅服务器拿到新数值表了没有（对局外、5 秒看一次文件头）
    if BDSEG then FMATCH.guard(BDSEG, "err", "子弹分段", BDSEG.tick, tn) end   -- §492 交手开始改分段子弹、结束改回（玩家不可用时也要能改回，所以放最前面）
    local p1 = getP1()
    if p1 and not STD.cleaned and ST.stableTicks > 30 then STD.cleanup() end     -- §144 上次没还原的强制配装
    -- 标准数值的每 2 秒重写平时跟着替身那条路（LO.rescale）走；多人房身边没有替身时（庞镇一个人打怪）那条路不跑，
    -- 攻击停在开打时写的值（11-24 实测局内强化升到 12 级攻击还是 51）。这里兜底：半秒没跑过就补一次（STD.tick 自己判对局中 / 节流）
    if p1 and STD.saved and (STD.enforceFrame or tn - (STD.tickTn or -1e9) > 0.5) then STD.tick(tn) end
    if not p1 then
        if ST.stableTicks > 0 then out("玩家角色不可用（读档/切图？），暂停") end
        if DAMAGEPARTS then DAMAGEPARTS.reset() end
        ST.stableTicks = 0
        REC.on = false
        RECM.stopReplay("玩家不可用")
        ST.setCache, ST.ascCache = {}, {}
        return
    end
    ST.stableTicks = ST.stableTicks + 1
    if HERE then HERE.keepTick() end          -- §520 1a 换世界时记下要放的留住资源，这里放
    FMATCH.guard(STG, "err", "硬直开回输入", STG.frame, p1, tn)   -- §228 硬直关输入：到时间 / 离开交手开回
    FMATCH.guard(ACC, "dgErr", "饰品诊断", ACC.diag, p1, tn)    -- §170.3 饰品份数诊断
    FMATCH.guard(ACC, "duErr", "饰品去重", ACC.dedupe, p1, tn)  -- §170.4 替身出来后我身上的饰品多一份 → 去掉
    if ST.stableTicks < 90 then return end
    if ST.secondPC ~= nil and not valid(ST.secondPC) then
        out("替身控制器失效（切图？），清掉")
        ST.secondPC, ST.secondPawn, ST.abList = nil, nil, nil
    end

    RECM.recordStep()
    RECM.replayStep()
    if ONLINE then FMATCH.guard(ONLINE, "err", "在线模式", ONLINE.tick, p1, tn) end     -- 12-21 在线模式（没开 / 在房间里时立刻返回）
    if SHADOWPASSIVES then FMATCH.guard(SHADOWPASSIVES, 'err', 'shadow passives', SHADOWPASSIVES.step, p1, tn) end
    if DAMAGEPARTS then FMATCH.guard(DAMAGEPARTS, 'err', 'damage part probe', DAMAGEPARTS.step, p1, tn) end
    netStep()
    -- 12-08 替身 Buff 栏清理到点了也排一帧一项（SPREAD），轮不到就下次驱动再做
    if not (G.LO.buffNext and tn >= G.LO.buffNext) or SPREAD.ok("替身 Buff 栏") then
        FMATCH.guard(G.LO, "buffHudErr", "替身 Buff HUD", G.LO.buffHudStep, p1, tn)
    end
    FMATCH.guard(OPPBAR, "err", "对手血条", OPPBAR.step, tn)
    if ST.uiProbeAt and ST.ticks >= ST.uiProbeAt then
        local tag = ST.uiProbeTag
        ST.uiProbeAt = nil
        local okU, errU = pcall(M4.uiProbe, tag)
        if not okU then out("!! 界面探针 -> %s", tostring(errU)) end
    end
    -- v0.10.9：v0.10.8 按 F2 时 UE4SS 报 "Ref was not function"，探针没跑；改成读档后约 10 秒自动跑一次
    if false and ST.stableTicks == 300 and not ST.medProbed then     -- v0.10.10：探针已跑过，关掉
        ST.medProbed = true
        local okP, errP = pcall(M4.medProbe2)
        if not okP then out("!! 药瓶探针2 -> %s", tostring(errP)) end
    end
    if PAD then FMATCH.guard(PAD, "err", "手柄", PAD.step) end     -- 12-24 面板关着时只读一两个键
    M4.step(p1, tn)
    M4.zhanmaCheck()
    FMATCH.guard(ST, "ahErr", "自动出招", M4.autoHitStep)     -- §154 测试用自动出招（没有 autohit.on 时直接返回）
    FMATCH.guard(SUMMON, "err", "替身召唤物", SUMMON.step, p1, puppet(), tn)
    if SMSYNC then FMATCH.guard(SMSYNC, "err", "召唤物同步", SMSYNC.step, p1, tn) end     -- §469 我的召唤物按对方那边播（没有要管的立刻返回）
    pcall(CHFX.step, tn)                        -- §242 混沌形态校验（补被门槛撤掉的 Buff / 特效）
    pcall(HLFX.step, tn)                        -- §242 火流星 DB 大特效补播
    pcall(PRETRY.step, tn)                      -- §242 等前摇（投剑 / 起跳 / 冲刺）再补放一次
    if ST.ticks % 10 == 0 and (UIM.mode == 1 or UIM.gameHidden) then pcall(UIM.tick) end     -- §314 界面三态：只在 1 档 / 还藏着时
    FMATCH.guard(CHAT, "err", "聊天", CHAT.step, tn)     -- §112 聊天

    if ST.ticks % 3 == 0 then
        local monPrev = ST.watch.p1.montage
        watchActor("玩家1", p1, ST.watch.p1)
        FMATCH.guard(PJ, "err", "§406 破军冲锋减伤", PJ.step, p1, tn)   -- 冲锋期间按 co= PoJunDR 改自己的承伤倍率
        -- 玩家1 当前武器 = 最近一次新激活的、能认出武器族的技能
        local abs = ST.watch.p1.abs
        if abs then
            local monNew = ST.watch.p1.montage ~= monPrev and ST.watch.p1.montage or nil
            for n in pairs(abs) do
                if not (ST.p1AbsPrev and ST.p1AbsPrev[n]) then
                    if monNew and isAttackAbility(n) then ANIM.learn(n, monNew) end    -- §100 同一次看到新招 + 新动作
                    if ZMC and n:find(ZMC.PAT) then FMATCH.guard(ZMC, "err", "§372 斩马刀自伤", ZMC.onAbility, n, tn) end   -- §372 事件触发补改 / 写回 / 单机重绑
                    local wid = weaponOfAbility(n)
                    if wid and wid ~= ST.p1Weapon then
                        ST.p1Weapon = wid
                        out("玩家1 当前武器 -> %s（依据 %s）", wid, n)
                        -- §500.1 交手中换到斩马刀：技能格这时才有斩马刀重击，按这一局伤害倍率补改（开局时手上不是斩马刀就没改到）
                        if ZMC and ZMC.scaleNow and wid == "ZhanMaBlade" then
                            local sc = ZMC.scaleNow()
                            if sc < 1 then FMATCH.guard(ZMC, "err", "§500.1 斩马刀自伤", ZMC.restore, p1, "交手中换到斩马刀", nil, sc) end
                        end
                    end
                end
            end
            ST.p1AbsPrev = abs
        end
        local pup = puppet()
        -- §82.4 替身 / 对照怪只为写诊断日志：每 9 次驱动看一次（玩家1 还是每 3 次，当前武器靠它）
        if pup and ST.ticks % 9 == 0 then watchActor("替身", pup, ST.watch.pup) end
        if ST.ticks % 9 == 0 and valid(ST.testMonster) then watchActor("对照怪", ST.testMonster, ST.watch.mon) end
    end
    -- §489.2 每帧纠正（原版血条脚本按旧占比写的那一帧马上盖回，不再一闪一闪）；手上不是斩马刀时第一步就返回
    if UICH and UICH.band then FMATCH.guard(UICH, "bandErr", "§489 自己血条虚血", UICH.band, tn) end
    if ST.ticks % 30 == 0 then
        hpTraceStep()
        keepPuppetAlive()
        if REP.on and REP.lastErr then out("回放跟随误差 %.0f", REP.lastErr) end
    end
end

-- 旧版用 ExecuteWithDelay 链，回调跑在异步线程上，在那里碰 UObject 容易崩；
-- 这个 UE4SS 构建有 LoopInGameThreadWithDelay，直接在游戏线程循环
-- ---- 切图冻结（2026-11-05 09:07 实测崩溃，HANDOVER §72.2）
-- 传送 = 游戏先存档再加载新关卡，旧世界的对象在加载中被销毁。崩溃线程栈上有 UE4SS 的 Lua 调用：加载画面期间游戏线程仍会跑我们的
-- 定时循环（09:07:33 看门狗还重启了驱动），去碰替身 / 血条 / 输入这些旧对象 → 访问违例。所以传送前：藏替身、丢旧引用；
-- 之后所有循环（驱动、每帧输入、去暗杀、看门狗重启）什么都不做，直到新地图加载完（UE4SS 的 LoadMap 钩子，没有就等 25 秒）
-- 再过 3 秒、找到新的玩家1 且地图变了并稳定 1 秒，才恢复
M4.mapgo.LOADED_WAIT, M4.mapgo.NOHOOK_WAIT, M4.mapgo.OK_TICKS = 3, 25, 30
function M4.mapgo.freeze(target, from, pos)
    if HLFX then pcall(HLFX.clearFx, "切图") end   -- §246 走游戏传送 / 切图前先把补出来的火流星特效收掉（那时对象还有效）
    if valid(puppet()) and MATCH.autoRemove then MATCH.autoRemove() end
    MATCH.autoPup = nil
    ST.feed, ST.feedLeft = nil, 0
    ST.npcStore, ST.npcCtl, ST.p1pc, ST.testMonster = nil, nil, nil, nil   -- 旧世界的，新地图用不上
    OPPBAR.actor, OPPBAR.bar, OPPBAR.last, OPPBAR.nameAt = nil, nil, {}, nil
    ST.travel = { at = os.time(), target = target, from = from, loadedAt = nil, ok = 0, same = target == from, pos = pos }
    out("== 切图冻结：替身已藏起，加载完之前模组不碰游戏对象 ==")
end

-- §149 2026-11-08 08:51:34 崩溃：菜单里读档换了世界（不走上面的冻结），蓄力探针 CHG.list 里还留着上一个世界的替身
-- （对方 08:49:45 掉线时那一招没记完，CHG.step 只在驱动替身时跑），重新连上后 CHG.step → montageSection(w.actor) 读已销毁
-- 角色的 Mesh → UE4SS 里访问违例。加载钩子来了就把所有"跨帧记着的角色"丢掉；只清 Lua 状态，不碰任何游戏对象。
-- 旧世界的对象别指望 valid() 兜住：UE4SS 的 IsValid 也要先读对象自己的内存（序号），对象已释放时读到的是别的数据
function M4.forgetWorld()
    if ONLINE then pcall(ONLINE.forgetWorld) end     -- 12-21 在线替身随旧世界没了，只扔引用
    ST.secondPC, ST.secondPawn, ST.abList, ST.abIdx, ST.pupWeapon, ST.bareTest = nil, nil, nil, 0, nil, nil
    ST.watch.pup = {}
    ST.npcStore, ST.npcCtl, ST.p1pc, ST.testMonster = nil, nil, nil, nil
    MATCH.autoPup, MATCH.hold = nil, {}
    OPPBAR.actor, OPPBAR.bar, OPPBAR.last, OPPBAR.nameAt = nil, nil, {}, nil
    CHG.list, CHG.fired, CHG.LASER.beams, BOWN.wait = {}, {}, {}, {}
    LAT.pend, LAT.verify, ANIM.pend, ZMX.cur = nil, nil, nil, nil
    GCD.reset("换世界")          -- §184 只清 Lua 状态（记着的技能实例是旧世界的）
    DCD.reset("换世界")          -- §200
    STG.forget()                 -- §228 锁着的输入下一次 STG.frame 开回
    if CTRREC then CTRREC.reset() end -- Drop observations only; never touch old-world objects.
    if CTRD then CTRD.forget() end
    if SEG1121 then SEG1121.reset() end
    if BDSEG and BDSEG.on then pcall(BDSEG.restore, "换世界") end   -- §492 改的是资产（不是世界里的对象），换世界不会自己恢复
    ARN.forget()                 -- §238 标记跟着旧世界没了；锁着的输入下一个事件开回
    if HLFX then pcall(HLFX.clear, "换世界", true) end   -- §246 换世界：只丢 Lua 引用，不碰旧世界对象（同 ARN.forget 的规矩）
    M4.forgetSafe()
    HOV.list, ULT.pend, SUMMON.mine, SUMMON.fc, SUMMON.fail = {}, {}, {}, {}, {}
    SUMMON.st = {}              -- §194.1
    SUMMON.arm = {}             -- §469
    if SMSYNC then pcall(SMSYNC.forget) end      -- §469 只丢引用，不碰旧世界的召唤物
    if HERE then HERE.releaseKept("换世界", true) end     -- §520 1a 留住的资源：这里只记下，下一次驱动有玩家角色时再放
end

-- 驱动每次调：true = 冻结中（这次什么都不做）
function M4.mapgo.frozen()
    local tr = ST.travel
    if not tr then return false end
    local tc = os.time()
    if tc - tr.at > M4.mapgo.TIMEOUT then
        ST.travel = nil
        out("!! 切图冻结 %d 秒还没加载完，解除", tc - tr.at)
        return false
    end
    if tr.same then return M4.mapgo.frozenSame(tr, tc) end      -- §168.1 同地图走游戏传送
    local since = tr.loadedAt or (tc - tr.at >= M4.mapgo.NOHOOK_WAIT and tr.at + M4.mapgo.NOHOOK_WAIT - M4.mapgo.LOADED_WAIT) or nil
    if not since or tc - since < M4.mapgo.LOADED_WAIT then return true end
    if ST.ticks % 15 ~= 0 then ST.ticks = ST.ticks + 1; return true end     -- 加载后每 0.5 秒看一次
    ST.ticks = ST.ticks + 1
    ST.p1pc = nil
    local p1 = getP1()
    local m = valid(p1) and mapName(p1) or nil
    tr.ok = (m and m ~= tr.from) and tr.ok + 1 or 0
    if tr.ok < M4.mapgo.OK_TICKS / 15 then return true end
    ST.travel = nil
    ST.stableTicks = 0
    out("== 切图冻结解除：新地图 %s（用时 %d 秒）==", tostring(m), tc - tr.at)
    return false
end

-- §168.1 同地图走游戏传送的解冻：地图名不会变，没法按"换了地图"判断。游戏不一定重新加载整个世界——
-- 加载钩子来了：照切图等 LOADED_WAIT 秒；没来：至少等 SAME_MIN 秒（别在可能的世界切换中途碰对象）。
-- 然后玩家1 在落点 SAME_NEAR 以内、而且不在往下掉，连着 OK_TICKS → 解冻（之后 MAPGO.step 当作到达，放到主机身边 + 防掉落）
M4.mapgo.SAME_MIN, M4.mapgo.SAME_NEAR = 3, 5000.0
function M4.mapgo.frozenSame(tr, tc)
    local since = tr.loadedAt and tr.loadedAt + M4.mapgo.LOADED_WAIT or tr.at + M4.mapgo.SAME_MIN
    if tc < since then return true end
    if ST.ticks % 15 ~= 0 then ST.ticks = ST.ticks + 1; return true end
    ST.ticks = ST.ticks + 1
    ST.p1pc = nil
    local p1 = getP1()
    local loc = valid(p1) and try("same tp loc", function() return p1:K2_GetActorLocation() end) or nil
    local near = loc and tr.pos and math.sqrt((loc.X - tr.pos.X) ^ 2 + (loc.Y - tr.pos.Y) ^ 2) <= M4.mapgo.SAME_NEAR
        and math.abs(loc.Z - (tr.pos.Z or loc.Z)) <= M4.mapgo.SAME_NEAR     -- 12-22 联机大厅在悲泣溪谷正上方 2 万米：只看水平会没传就算到了
    local st = near and G.airOf(p1) or nil
    tr.ok = (near and st and not st.falling) and tr.ok + 1 or 0
    if tr.ok < M4.mapgo.OK_TICKS / 15 then return true end
    ST.travel = nil
    ST.stableTicks = 0
    local pd = M4.mapgo.pending
    if pd and pd.same then pd.done = true end      -- §168.2 现在才算到达（MAPGO.step）
    out("== 同地图传送冻结解除（用时 %d 秒，%s）==", tc - tr.at, tr.loadedAt and "游戏重新加载了世界" or "没重新加载世界")
    return false
end

ST.SPLIT = true               -- §82.4 驱动拆两帧：这一帧收包 / 替身 / 对局，下一帧发包（netStep / NET.sendStep）
ST.TICK_SEC = 1 / 30          -- 驱动目标频率（很多地方按"30 次 = 1 秒"写的：ST.ticks % 30）
local function startDriver()
    ST.driverGen = ST.driverGen + 1
    local gen = ST.driverGen
    local function tick()
        if ST.driverGen ~= gen then return end
        ST.lastTickAt = os.time()
        if LOGBUF and #LOGBUF.lines > 0 and os.clock() - LOGBUF.at >= LOGBUF.SEC then LOGBUF.flush() end    -- §84 攒着的日志
        if M4.mapgo.frozen() then
            if ST.keyQueue and #ST.keyQueue > 0 then
                out("切图中，丢掉 %d 个按键", #ST.keyQueue)
                ST.keyQueue = {}
            end
            return
        end
        while ST.keyQueue and #ST.keyQueue > 0 do
            local job = table.remove(ST.keyQueue, 1)
            local drop = ST.keyDropWhy(job)
            if drop then
                out("丢掉按键 %s（%s）", tostring(job.name), drop)
            else
                -- 只追踪 F1，原生崩溃可能来不及执行定时刷盘。
                if job.f1 then
                    out("[崩溃追踪] F1 处理开始")
                    LOGBUF.flush()
                end
                local okK, errK = pcall(job.fn)
                if job.f1 then
                    out("[崩溃追踪] F1 处理返回（%s）", okK and "成功" or "Lua 异常")
                    LOGBUF.flush()
                end
                if not okK then out("!! %s -> %s", job.name, tostring(errK)) end
            end
        end
        local ok, err = pcall(onTick)
        if not ok then out("!! tick -> %s", tostring(err)) end
        -- 实际频率（2026-11-05：录到的状态包只有 7.8 帧 / 秒）：每 10 秒记一次，每次加载记 3 次
        local r = ST.rate
        if not r then r = { at = os.clock(), n = 0, seq = NET.seq, logs = 0 }; ST.rate = r end
        r.n = r.n + 1
        local el = os.clock() - r.at
        if el >= 10 then
            if r.logs < 3 then
                r.logs = r.logs + 1
                out("驱动 %.1f 次 / 秒，发状态包 %.1f 个 / 秒", r.n / el, (NET.seq - r.seq) / el)
            end
            r.at, r.n, r.seq = os.clock(), 0, NET.seq
        end
    end
    -- F6 第二步：调度机制在 fornet 宿主（fornet_host.lua FORNET.loop.paced，和下面老路一字不差地搬过去）；没有宿主（老布局 / 测试）走下面老路
    if FORNET and FORNET.loop and FORNET.loop.paced then
        local mode = FORNET.loop.paced(ST.TICK_SEC, tick, function() return ST.driverGen == gen end, function()
            if NET.sendDue then          -- §82.4 上一次驱动剩下的发包：空帧里做；没有空帧（帧率 ≤ 30）就在这次驱动前补上
                local okS, errS = pcall(NET.sendStep)
                if not okS then out("!! 发包 -> %s", tostring(errS)) end
            end
        end)
        if mode == "frame" then out("driver gen=%d（游戏线程，每帧检查，约 %d 次 / 秒；宿主调度）", gen, math.floor(1 / ST.TICK_SEC + 0.5))
        elseif mode == "delay" then out("driver gen=%d（游戏线程；宿主调度）", gen)
        elseif mode == "async" then out("driver gen=%d（异步线程，兜底；宿主调度）", gen)
        else out("!! 没有可用的定时器") end
        return
    end
    -- 2026-11-05：以前用 LoopInGameThreadWithDelay(33)，只能在帧边界上触发、每次从触发时重新计时，实测只有约 15.6 次 / 秒
    -- （再每 2 次发一包 = 对面只收到 7.8 帧 / 秒，回放录像"掉帧"）。改成每帧检查、按时钟累加到点就跑：平均 min(帧率, 30) 次 / 秒
    if type(LoopInGameThreadAfterFrames) == "function" then
        local due = 0.0
        LoopInGameThreadAfterFrames(1, function()
            if ST.driverGen ~= gen then return true end      -- 看门狗重启了：旧的循环自己停
            local c = os.clock()
            if NET.sendDue then          -- §82.4 上一次驱动剩下的发包：空帧里做；没有空帧（帧率 ≤ 30）就在这次驱动前补上
                local okS, errS = pcall(NET.sendStep)
                if not okS then out("!! 发包 -> %s", tostring(errS)) end
                if c < due then return end
            end
            if c < due then return end
            due = (c - due > 0.1) and (c + ST.TICK_SEC) or (due + ST.TICK_SEC)   -- 落后太多（卡顿 / 加载）就不补
            tick()
        end)
        out("driver gen=%d（游戏线程，每帧检查，约 %d 次 / 秒）", gen, math.floor(1 / ST.TICK_SEC + 0.5))
        return
    end
    if type(LoopInGameThreadWithDelay) == "function" then
        LoopInGameThreadWithDelay(33, tick)
        out("driver gen=%d（游戏线程）", gen)
        return
    end
    if type(ExecuteWithDelay) ~= "function" then out("!! 没有可用的定时器"); return end
    local function chain()
        if ST.driverGen ~= gen then return end
        tick()
        pcall(function() ExecuteWithDelay(33, chain) end)
    end
    pcall(function() ExecuteWithDelay(1000, chain) end)
    out("driver gen=%d（异步线程，兜底）", gen)
end

-- 每帧给替身喂一次摇杆输入（方向由 drivePuppet 更新）。只做这一件事，保持轻量
local function startFeedLoop()
    if type(LoopInGameThreadAfterFrames) ~= "function" then
        out("!! 没有 LoopInGameThreadAfterFrames，替身跑步会抖")
        return
    end
    local frameLoop = (FORNET and FORNET.loop and FORNET.loop.frame) or function(fn) LoopInGameThreadAfterFrames(1, fn) end     -- F6：经宿主
    frameLoop(function()
        if ST.travel then return end    -- 切图冻结中（M4.mapgo.freeze）
        if (ST.feedLeft or 0) > 0 and ST.feed then
            ST.feedLeft = ST.feedLeft - 1
            local f = ST.feed
            if valid(f.pup) then pcall(function() f.pup:AddMovementInput(f.dir, f.scale, true) end) end
        end
        pcall(suppressLocalReact)   -- 也要每帧做：受击动作哪怕只播几帧也看得见
        pcall(BLK.frame)            -- §90.1 软格挡时玩家的受击动作换成格挡动作（只在可能软格挡时读动作）
        pcall(fixPuppetLockPoint)   -- 锁定点跟着替身走
        pcall(NPM.frame)            -- §128.1 全程跟网络位置：每帧把替身放过去
        if HMISS.open > 0 then pcall(HMISS.step) end      -- §385 对方的招有没有碰到我（只在有窗口开着时）
        pcall(M4.place)             -- 对局文字挂不上镜头时，每帧摆位
    end)
    ST.feedLoop = true
    out("每帧输入循环已启动")
end

local function startWatchdog()
    if type(LoopAsync) ~= "function" then return end
    local asyncLoop = (FORNET and FORNET.loop and FORNET.loop.async) or LoopAsync     -- F6：经宿主
    asyncLoop(2000, function()
        INST.beat()                    -- §147 双开：告诉第二份"我还在"
        local last = ST.lastTickAt or 0
        -- 切图加载时游戏线程本来就停着，这时重启驱动只会在加载中多跑一个循环（09:07:33 重启后 1 秒就崩了）
        if ST.travel then return false end
        -- 11-29：玩法 mod 自己发起的游戏传送（庞镇开局敲钟）也会卡 20–30 秒加载，PBZ_TRAVEL_UNTIL = 预计加载完的 os.time()
        if (tonumber(rawget(_G, "PBZ_TRAVEL_UNTIL")) or 0) > os.time() then return false end
        if last > 0 and (os.time() - last) > 6 then
            -- §88 诊断（2026-11-05 15:32 游戏线程卡了 35 秒、没留下原因）：卡的时候是不是在等联机程序经管道回话
            out("!! 驱动停摆 %d 秒，重启%s", os.time() - last,
                (PIPE and PIPE.waiting) and ("（游戏线程卡在管道：" .. tostring(PIPE.waiting) .. "）") or "（不在管道读写里）")
            startDriver()
        end
        return false
    end)
end

-- v0.6 实测：游戏把 Ctrl 绑成了影之武装（铁矿拳套）攻击，每按一次 Ctrl+Fx 你都会出一拳，
-- 还顺手打伤了替身和对照怪。v0.6.1 起改成不带修饰键的 F 键（F9 留给 UHSMFF 的 Ctrl+F9，F10 是 UE4SS 控制台）
-- v0.12.2：按键回调不再经 ExecuteInGameThread（v0.10.8、v0.12.1 两次 UE4SS 报 "Ref was not function"，那次按键整个丢了），
-- 只往队列里放一条，由游戏线程上的驱动循环（33ms 一次，见 startDriver）取出来执行
ST.keyQueue = {}
-- 12-02 用户"加载期间收到的 F1 直接丢掉，避免误按"：02:13 复活传送加载时两次 F1 隔 4 秒，游戏卡住一帧 55 秒，
-- 加载完同一帧一起处理 → 被当成"3 秒内按两次"弃权。F1 按下那一刻记时间（os.clock），处理时：
--   · 在队列里等了 KEY_STALE 秒以上 = 按下时游戏线程卡着（加载 / 换世界）→ 丢
--   · 玩法 mod 发起的游戏传送还在加载（PBZ_TRAVEL_UNTIL，庞镇开局 / 复活传送）→ 丢
-- 别的键照旧（同图传送冻结时整队丢的老逻辑在 startDriver 里）
ST.KEY_STALE = 1.5
function ST.keyDropWhy(job)
    if not job.f1 then return nil end
    if job.at then
        local wait = os.clock() - job.at
        if wait > ST.KEY_STALE then return string.format("按下时游戏卡着（多半在加载），在队列里等了 %.1f 秒", wait) end
    end
    if (tonumber(rawget(_G, "PBZ_TRAVEL_UNTIL")) or 0) > os.time() then return "游戏传送加载中" end
    return nil
end
-- quiet = true：不写"按键"日志（联机面板的方向键 / 回车平时玩游戏也会按，面板关着时什么都不做，不刷日志）
local function bind(key, fn, name, quiet)
    if type(fn) ~= "function" then out("!! 键 %s（%s）绑定的不是函数：%s", tostring(key), name, type(fn)) end
    if key == nil then out("!! 这个 UE4SS 没有键（%s），跳过", name); return end
    if FORNET and FORNET.modsys then FORNET.modsys.claimKey(FORNET.GAME or "pbz", key, name) end   -- L1 键位仲裁：先占上，玩法 mod 来抢会被拒
    local isF1 = Key ~= nil and key == Key.F1
    RegisterKeyBind(key, function()
        if not quiet then out("按键 %s（%s）", tostring(key), name) end
        ST.keyQueue[#ST.keyQueue + 1] = { fn = fn, name = name, f1 = isF1, at = os.clock() }
    end)
end

NET.barLoad()        -- v0.25.0 对手血条档位（房间设置）
NET.boLoad()         -- v0.26.3 局数（房间设置）
NET.dmLoad()         -- §86 伤害倍率（房间设置，net/rules.txt 的 dm=）
NET.flagLoad()       -- §105.3 / §106.5 红蓝光反击 ctr=、武器平衡 bal=（房间设置）
NET.abLoad()         -- §87 全部可格挡（房间设置）
NET.resLoad()        -- §113 开局精纯杀气 ult0=、暗源 sp0=（房间设置）
NET.accBanLoad()     -- §176 禁用饰品 accban=
WBAN.load()          -- §180 禁用武器 wpnban= / 影之武装 edgeban=
out("v%s loaded，模组目录 %s（候选：%s；package.path=%s）", VERSION, ROOT, table.concat(ROOT_TRIED, " | "), tostring(package.path))

-- v0.11.7 菜单排查：给可能参与"按 Esc 开菜单"的函数挂钩子，被调用就记一行。
-- v0.11.6 实测：UI 管理器的 GetCommonLocalPlayer 全程都是玩家1，LocalPlayers 移除后恢复 1 个 → 推送目标没问题
local MENU_HOOKS = {
    "/Script/ProjectPBZ.PBZUIManagerSubsystem:PushCachedWidgetToLayer",
    "/Script/CommonGame.CommonUIExtensions:PushContentToLayer_ForPlayer",
    "/Script/CommonGame.CommonUIExtensions:PushStreamedContentToLayer_ForPlayer",
    "/Script/CommonUI.CommonActivatableWidgetContainerBase:BP_AddWidget",
    "/Script/Engine.PlayerController:Pause",
    "/Script/Engine.GameplayStatics:SetGamePaused",
}
-- 2026-11-05：这些是 v0.11.7 菜单排查留下的、早就不用了；09:07:34 切图崩溃那一秒 PushContentToLayer_ForPlayer 钩子刚触发过，关掉
ST.menuHooks = false        -- 不能再加顶层 local（main.lua 已到 200 个上限）
-- 切图冻结（M4.mapgo.freeze）靠它知道新地图加载完了：回调只记时间，不碰任何游戏对象
for _, nm in ipairs({ "RegisterLoadMapPostHook", "RegisterInitGameStatePostHook" }) do
    local fn = _G[nm]
    if type(fn) == "function" then
        local okH, errH = pcall(fn, function()
            if ST.travel and not ST.travel.loadedAt then ST.travel.loadedAt = os.time() end
            -- v0.27.12 一次加载两个钩子都会来：2 秒内只算一次（§93）
            local c = os.clock()
            if not ST.mapLoadAt or c - ST.mapLoadAt > 2 then ST.mapLoads = ST.mapLoads + 1 end
            ST.mapLoadAt = c
            if WORLD then WORLD.bump("换图") end      -- 12-08 §521 2b 世界代号 +1（玩法的 onMapLoad 在下面 emit 里，先 +1 它们拿到的就是新世界的）
            if G and G.noteWorldLoad then pcall(G.noteWorldLoad) end      -- 12-02：换世界后 15 秒内不挂武器升级效果（见 pbz_game LO.applyGE）
            if MJ and MJ.forget then pcall(MJ.forget) end      -- §560 没判完的判定窗口里留着旧世界的替身
            BASEHOOK.emit("base.mapLoad")      -- L3：观战 mod 订阅（§141 旧世界的替身 / 镜头作废，只清 Lua 状态）
            M4.forgetWorld()       -- §149 菜单读档也换世界，不只是我们自己切图
        end)
        out("挂加载钩子 %s：%s", nm, okH and "成功" or ("失败 " .. tostring(errH)))
        if okH then M4.mapgo.loadHook = nm end
    end
end
if not M4.mapgo.loadHook then out("没有加载钩子：切图冻结改成等 %d 秒", M4.mapgo.NOHOOK_WAIT) end
if ST.menuHooks and type(RegisterHook) == "function" then
    for _, path in ipairs(MENU_HOOKS) do
        local name = path:match(":(.+)$")
        local ok, err = pcall(function()
            RegisterHook(path, function(ctx)
                local who = "?"
                pcall(function() who = short(pathOf(ctx:get())) end)
                out("【钩子】%s 被调用（对象 %s，当前本地玩家数 %s）", name, who,
                    tostring(ST.secondPC and valid(ST.secondPC) and 2 or 1))
            end)
        end)
        out("挂钩子 %s：%s", name, ok and "成功" or ("失败 " .. tostring(err)))
    end
end
-- ---- 耗时统计（2026-11-05 用户："联机时帧率从 60 掉到 30 左右"）：模组在游戏线程上每秒花多少毫秒、花在哪一步
-- 调用处一行不改：把要量的函数在这里换成"计时 + 原函数"（local 函数重新赋值后，所有引用它的闭包都跟着变；表里的函数换字段）。
-- os.clock 在 Windows 上是 QueryPerformanceCounter 的墙钟（不是 CPU 时间），够量毫秒以下的耗时。
-- 每帧数一次帧、记最长一帧；联机（远端数据 1 秒内新鲜）时每 REPORT_SEC 秒写一行"[耗时]"，没联机每 IDLE_SEC 秒。
-- 分项有嵌套："文件" / "日志" 算在调用它们的那一步里；"替身·*" "收包" "发包" 等算在"网络+替身"里；"网络+替身" 等算在"驱动合计"里
-- 全局（不是 local）：主代码块的 local 已满 200 个
-- F3c-2（docs/FORNET_SPLIT.md）：PROF 本体（计时 / wrap / 每帧统计 / 尖峰 / 报告）在 fornet_core.lua；这里给它游戏这边的三样 + 要包的函数
PROF = FN.PROF
if WORLDX then WORLDX.profAttach(PROF) end     -- 12-08 §521 2d 玩法主循环的分项计时 PROF.scope（base_world.lua）
-- 12-02："多人联机"（多人房 / 对决 / 观战替身，自己一个循环）以前没算进"模组占游戏线程"，多人日志里那个总数一直少一半
PROF.setTop({ "驱动合计", "驱动·发包帧", "每帧·压受击", "每帧·锁定点", "每帧·摆文字", "多人联机", "扩展玩法独立帧" })
PROF.online = function() return NET.pos and NET.lastRecvAt and (now() - NET.lastRecvAt < 1.0) end
-- 12-06 多人房 / 里武林走替身那套，NET.lastRecvAt 不更新，以前一直写"未联机"。只改标签（写行的频率仍按上面的 online）
PROF.label = function(online)
    if online then return "联机中" end
    if BASEHOOK.inMp() then return "房间中" end
    return "未联机"
end
PROF.frozen = function() return ST.travel end
PROF.tag = TAG
-- 用同一批游戏帧计算 1% low（最慢 1% 帧的平均帧时间取倒数）。
do
    local profileFrame = PROF.frame
    local frameTimes = {}
    local previousSend, sentCount, longGaps, maxGap = nil, 0, 0, 0
    function NET.noteSendGap(at)
        if previousSend then
            local gap = (at - previousSend) * 1000
            if gap > 50 then longGaps = longGaps + 1 end
            if gap > maxGap then maxGap = gap end
        end
        previousSend, sentCount = at, sentCount + 1
    end
    function PROF.frame()
        local started, previous = PROF.at, PROF.last
        profileFrame()
        -- 12-08 §520 1e 帧率计数放基础包：有玩法登记了"远处玩家简化显示"、又在多人房里才数（以前多人自己的每帧循环里数）
        if LOD and LOD.far.get and BASEHOOK.inMp() then LOD.farTick(os.clock()) end
        if not started or not PROF.at then
            frameTimes = {}
            previousSend, sentCount, longGaps, maxGap = nil, 0, 0, 0
            return
        end
        frameTimes[#frameTimes + 1] = (PROF.last - previous) * 1000
        if PROF.at == started then return end
        local n = #frameTimes
        local slowCount = math.max(1, math.ceil(n * 0.01))
        table.sort(frameTimes, function(a, b) return a > b end)
        local slowSum = 0
        for i = 1, slowCount do slowSum = slowSum + frameTimes[i] end
        if slowSum > 0 then
            out("[耗时] 帧时间样本 %d（%.1f 秒）：1%% low %.1f FPS，最慢 %d 帧平均 %.2f ms",
                n, PROF.at - started, 1000 * slowCount / slowSum, slowCount, slowSum / slowCount)
        end
        if sentCount > 0 then
            out("[耗时] 状态包写入 %.1f 个/秒（%d 个），包间隔超过 50 ms %d 次，最长 %.1f ms",
                sentCount / (PROF.at - started), sentCount, longGaps, maxGap)
        end
        frameTimes = {}
        previousSend, sentCount, longGaps, maxGap = nil, 0, 0, 0
    end
end
out = PROF.wrap("日志", out)
fileWrite, fileReadKV = PROF.wrap("文件·写", fileWrite), PROF.wrap("文件·读", fileReadKV)     -- §82.7 读写分开记（读刚被联机程序替换的文件要等杀毒扫描）
if PARTSYNC and PARTSYNC["base_puppet"] then PARTSYNC["base_puppet"]("fileWrite", fileWrite) end
onTick = PROF.wrap("驱动合计", onTick)
getP1 = PROF.wrap("·驱·取玩家", getP1)
now = PROF.wrap("·驱·游戏时钟", now)
STG.frame = PROF.wrap("·驱·硬直输入", STG.frame)
G.LO.buffHudStep = PROF.wrap("·驱·替身 Buff HUD", G.LO.buffHudStep)     -- 12-06：实现在适配层的 G.LO（以前包到 base_loadout 的 LO 上，这段耗时全算进"驱动合计"、看不出来）
NET.sendStep = PROF.wrap("驱动·发包帧", NET.sendStep)
PIPE.send, PIPE.recv = PROF.wrap("·管道发", PIPE.send), PROF.wrap("·管道收", PIPE.recv)     -- §83
RECM.recordStep, RECM.replayStep, netStep = PROF.wrap("录制", RECM.recordStep), PROF.wrap("回放", RECM.replayStep), PROF.wrap("网络+替身", netStep)
netRecv, netJudge, netSend = PROF.wrap("收包", netRecv), PROF.wrap("判定", netJudge), PROF.wrap("发包", netSend)
drivePuppet, protectPuppet = PROF.wrap("替身·移动", drivePuppet), PROF.wrap("替身·保护", protectPuppet)
if PARTSYNC and PARTSYNC["base_puppet"] then PARTSYNC["base_puppet"]("drivePuppet", drivePuppet) end
if PARTSYNC and PARTSYNC["base_m0"] then PARTSYNC["base_m0"]("protectPuppet", protectPuppet) end
watchActor, hpTraceStep, keepPuppetAlive = PROF.wrap("观察角色", watchActor), PROF.wrap("血量跟踪", hpTraceStep), PROF.wrap("替身保活", keepPuppetAlive)
ST.rawReact, ST.rawLock = suppressLocalReact, fixPuppetLockPoint      -- 12-02：多人 / 观战每帧那次用没包计时的（算在"多人联机"里，不重复算）
suppressLocalReact, fixPuppetLockPoint = PROF.wrap("每帧·压受击", suppressLocalReact), PROF.wrap("每帧·锁定点", fixPuppetLockPoint)
REL.poll, OPPBAR.step = PROF.wrap("可靠事件", REL.poll), PROF.wrap("对手血条", OPPBAR.step)
AIR.step, LAT.step = PROF.wrap("替身·空中", AIR.step), PROF.wrap("替身·追帧", LAT.step)
LO.apply, LO.guard, LO.dress, LO.syncPas = PROF.wrap("替身·属性", LO.apply), PROF.wrap("替身·武器守护", LO.guard), PROF.wrap("替身·换装", LO.dress), PROF.wrap("替身·被动", LO.syncPas)
SUMMON.step = PROF.wrap("替身·召唤物", SUMMON.step)
-- §194.2 召唤物段的分项：扫描（FindAllOf 阵营组件）/ 设阵营 / 读阵营（所有调 factionName 的地方都算）
G.factionActors, SUMMON.set = PROF.wrap("·召唤物扫描", G.factionActors), PROF.wrap("·召唤物设阵营", SUMMON.set)
factionName = PROF.wrap("·读阵营", factionName)
-- §205 onTick 里以前没分项的几段（"单帧尖峰只有驱动合计"查不出是谁）
ACC.diag, ACC.dedupe, ACC.snap, ACC.orphans = PROF.wrap("饰品诊断", ACC.diag), PROF.wrap("饰品去重", ACC.dedupe), PROF.wrap("·饰品扫描", ACC.snap), PROF.wrap("·饰品孤儿", ACC.orphans)
CFG.refresh, CHAT.step, M4.autoHitStep, STD.cleanup = PROF.wrap("数值表刷新", CFG.refresh), PROF.wrap("聊天", CHAT.step), PROF.wrap("自动出招", M4.autoHitStep), PROF.wrap("标准数值清理", STD.cleanup)
M4.step, M4.place, M4.zhanmaCheck = PROF.wrap("对局", M4.step), PROF.wrap("每帧·摆文字", M4.place), PROF.wrap("斩马检查", M4.zhanmaCheck)
-- §82.1 底层调用（名字带"·"开头，被上面各步嵌套）
activeAbilities, montageOf = PROF.wrap("·技能列表", activeAbilities), PROF.wrap("·当前动作", montageOf)
hpOf, attrOf = PROF.wrap("·读属性", hpOf), PROF.wrap("·读属性", attrOf)
-- 12-09 只读诊断：读属性 / 技能列表是谁在调、同一帧里同一个角色同一项读了几遍。net/callprof_on.txt 存在才开（加载时看一次），
-- 每 30 秒写一行"[调用方]"。调用方 = 直接调的那一行 < 再上一层（转手的一行函数是尾调用，不占栈）
do
    local fh = io.open(NET_DIR .. "/callprof_on.txt", "r")
    if fh and debug and debug.getinfo then
        fh:close()
        CALLPROF = { sites = {}, at = os.clock(), fno = -1, seen = {}, SEC = 30 }
        function CALLPROF.site()
            local parts = {}
            for lv = 4, 9 do
                local i = debug.getinfo(lv, "Sl")
                if not i then break end
                local src = (i.short_src or "?"):match("([%w_%.%-]+%.lua)") or "?"
                if src ~= "fornet_core.lua" then
                    parts[#parts + 1] = src .. ":" .. tostring(i.currentline)
                    if #parts >= 2 then break end
                end
            end
            return table.concat(parts, " < ")
        end
        function CALLPROF.addr(o)
            local ok, a = pcall(function() return o:GetAddress() end)
            return ok and tostring(a) or tostring(o)
        end
        function CALLPROF.report()
            local c = os.clock()
            local el = c - CALLPROF.at
            if el < CALLPROF.SEC then return end
            local rows = {}
            for k, r in pairs(CALLPROF.sites) do rows[#rows + 1] = { k, r } end
            table.sort(rows, function(a, b) return a[2].ms > b[2].ms end)
            local ps = {}
            for i = 1, math.min(18, #rows) do
                local k, r = rows[i][1], rows[i][2]
                ps[#ps + 1] = string.format("%s：%.0f 次/秒 %.1f ms/秒 同帧重复 %d%%", k, r.n / el, r.ms / el, math.floor(100 * r.dup / math.max(1, r.n)))
            end
            out("[调用方] %.0f 秒：%s", el, table.concat(ps, "；"))
            CALLPROF.sites, CALLPROF.at = {}, c
        end
        function CALLPROF.wrap(kind, fn, keyOf)
            return function(...)
                local s = kind .. " " .. CALLPROF.site()
                local P = PROF
                local f = P and P.fno or 0
                if CALLPROF.fno ~= f then CALLPROF.fno, CALLPROF.seen = f, {} end
                local key = kind .. "|" .. keyOf(...)
                local dup = CALLPROF.seen[key]
                CALLPROF.seen[key] = true
                local t = os.clock()
                local r1, r2, r3 = fn(...)
                local r = CALLPROF.sites[s] or { n = 0, ms = 0, dup = 0 }
                r.n, r.ms = r.n + 1, r.ms + (os.clock() - t) * 1000
                if dup then r.dup = r.dup + 1 end
                CALLPROF.sites[s] = r
                CALLPROF.report()
                return r1, r2, r3
            end
        end
        attrOf = CALLPROF.wrap("读属性", attrOf, function(a, n) return CALLPROF.addr(a) .. "|" .. tostring(n) end)
        hpOf = CALLPROF.wrap("读血", hpOf, function(a) return CALLPROF.addr(a) .. "|Health" end)
        activeAbilities = CALLPROF.wrap("技能列表", activeAbilities, function(a, w) return CALLPROF.addr(a) .. "|" .. tostring(w) end)
        out("调用方统计已打开（net/callprof_on.txt）：读属性 / 读血 / 技能列表每 %d 秒写一行", CALLPROF.SEC)
    elseif fh then fh:close() end
end
G.wireVitals = PROF.wrap("·状态包血量杀气", G.wireVitals)
-- 基础驱动内的战斗维护分项，和驱动合计重叠；慢帧可直接看到是哪段造成。
if BDSEG then BDSEG.tick = PROF.wrap("·驱·子弹分段维护", BDSEG.tick) end
STD.tick = PROF.wrap("·驱·标准数值维护", STD.tick)
if SHADOWPASSIVES then SHADOWPASSIVES.step = PROF.wrap("·驱·影武被动维护", SHADOWPASSIVES.step) end
if DAMAGEPARTS then DAMAGEPARTS.step = PROF.wrap("·驱·伤害探针", DAMAGEPARTS.step) end
if SMSYNC then SMSYNC.step = PROF.wrap("·驱·召唤物同步", SMSYNC.step) end
CHFX.step = PROF.wrap("·驱·混沌形态", CHFX.step)
HLFX.step = PROF.wrap("·驱·火流星特效", HLFX.step)
PRETRY.step = PROF.wrap("·驱·补出招", PRETRY.step)
PJ.step = PROF.wrap("·驱·冲锋减伤", PJ.step)
if UICH then UICH.band = PROF.wrap("·驱·自己的虚血条", UICH.band) end
if ZMC then
end
G.bossBarOf = PROF.wrap("·找血条", G.bossBarOf)
LO.encode, LO.encodePas, LO.heldConfig = PROF.wrap("·编码属性", LO.encode), PROF.wrap("·编码被动", LO.encodePas), PROF.wrap("·武器配置", LO.heldConfig)
PROF.start()

startDriver()
startWatchdog()
startFeedLoop()
-- F6 第二步：游戏适件接口表（docs/FORNET_ADAPTER.md 第 4 节）。放在这里是因为这些函数在这之后的块里看不见（主块 local 的作用域）
if FORNET then
    FORNET.adapter = {
        name = "pbz", version = VERSION,
        tick = onTick,                    -- 每拍（宿主 FORNET.loop.paced → startDriver 的 tick → onTick）
        makePacket = netSend,             -- (p1, tn) 生成并发出我的状态包
        applyPacket = netRecv,            -- (p1, tn) 收对方的包、驱动替身
        spawnPuppet = createPuppet,       -- () 生成替身
        removePuppet = removePuppet,      -- () 收起替身
        matchDeps = function() return { step = FMATCH.stepDeps, follow = FMATCH.followDeps } end,     -- 对局判定钩子（倒下 / 关输入 / 归位 …）
        onMapChange = function(...) return M4.mapgo.freeze(...) end,     -- 切图：先冻结、藏替身、丢旧引用（MAPGO 是 M4 闭包里的 local，这里经 M4.mapgo 拿）
    }
    -- L1（docs/FORNET_LAYERS.md）：玩法 mod 的日志进 mp_probe.log、按键回调进同一个游戏线程队列
    if FORNET.modsys then
        FORNET.modsys.bindAdapter({ out = out, enqueue = function(fn, name) ST.keyQueue[#ST.keyQueue + 1] = { fn = fn, name = name } end })
    end
    -- L2 / L3：基础联机包对其他玩法 mod 提供的服务（快路线：先给现成的表，瘦身时再收窄）
    if FORNET.provide then
        local prov = FORNET_BASE and FORNET_BASE.provide or function(n, t) return FORNET.provide(n, t) end
        prov("ui", {          -- 面板：往首页 / 系统设置加行、往"已装的玩法"页自己那一栏加说明；文案 / 命令 / 提示经 EXTCTX
            addRows = function(pageId, fn, owner) return BASEUI.addRows(owner or "?", pageId, fn) end,
            addModRows = function(owner, fn) return BASEUI.addModRows(owner, fn) end,
            addPage = function(d, owner) return BASEUI.addPage(owner or "?", d) end,      -- 整页：{ id, title, titleEn, build(items, T, lb, page) }，返回页 id
            addConsent = function(d, owner) return BASEUI.addConsent(owner or "?", d) end,  -- 11-14：玩法 mod 自己的同意项（manifest 也写 consent=@<键>）
            addRoomTag = function(m, zh, en) return BASEUI.addRoomTag(m, zh, en) end,       -- 往多人房加玩法的 mod：房间列表里的玩法标签 [xx]
            go = function(pageId) return BASEUI.go(pageId) end,                            -- 翻到某页（加在首页 / 系统设置的行用它进自己的页）
            open = function(pageId, why) return BASEUI.open(pageId, why) end,              -- 12-27 直接弹出某页 / 收掉它 / 现在开着哪页（nil = 面板关着）
            close = function(pageId, why) return BASEUI.close(pageId, why) end,
            shown = function() return BASEUI.shown() end,
            hide = function(why) return BASEUI.hide(why) end,                              -- 收掉面板，不管在哪页
            ask = function(...) return BASEUI.ask(...) end,                                -- 弹输入框：ask(kind, 提示, 预填, 灰字, fn)
            host = function(mode, preset, size) return BASEUI.host(mode, preset, size) end,      -- 按这个玩法开房
            T = function(zh, en) local X = EXTCTX; return (X and X.T) and X.T(zh, en) or zh end,
            cmd = function(c, extra) local X = EXTCTX; if X and X.netuiCmd then return X.netuiCmd(c, extra) end end,
            flash = function(s) local X = EXTCTX; if X and X.netuiFlash then return X.netuiFlash(s) end end,
        })
        prov("match", FMATCH)          -- 对局框架实例（回合状态机 / 规则指纹 / 时限）
        prov("pvp", { ST = ST, MATCH = MATCH, NET = NET, G = G, LO = LO, activate = RECM.activateOnPuppet, out = out, version = VERSION,
                      hook = BASEHOOK,                                                         -- L3 基础联机包发出的事件（名字见 BASEHOOK 定义处）
                      driverCtx = function() return BASEX.driverCtx() end,                    -- 观战这类"自己驱动替身"的 mod 用
                      multiCtx = function() return BASEX.multiCtx() end,                      -- L5：多人 mod 构造用的上下文
                      rankedCtx = function() return BASEX.rankedCtx and BASEX.rankedCtx() end,   -- 排位客户端要的面板 / 对局表
                      panelOpen = function() return M4.panelOpen() end,
                      multi = function() return BASEHOOK.mp end, setMp = BASEHOOK.setMp })
    end
end
startNoStealthLoop()
pcall(M4.netui, "autostart")   -- v0.18.5：一加载就在后台拉起联机程序，不用等打开面板

-- v0.17.1：键位避开 Phantom Pact 的 F3 / F4 / F5（见文件开头）。旧键位：F3 造替身、F1 状态、F2 探针、F4 准备、F5 存场地
-- 11-29 F12（造替身，早期排查用）也腾给庞镇 mod（传送特效换循环时间段）；要用时临时改回来
-- bind(Key.F12, createPuppet, "造替身")      -- v0.17.8：F11 是游戏的全屏切换，改 F12（Steam 会顺带截图）
bind(Key.F9, PROBE.status, "状态")
-- v0.9.21 实测：方案 A 三个标签 CanActivateNewState 全 false（不是状态机状态），已排除。
-- F4 按下后方案 B 一行日志都没有、也无报错（用户看到角色播了受击动画）—— 改用确定可用的 F2
-- v0.10.8：F2 = 药瓶探针 2（只读）。Respawn Recover Attributes 实测不补药瓶
-- v0.13.5：F2 不绑定。斩马刀实验（会把玩家血量压到一半）只在排查时临时绑：bind(Key.F2, M4.zhanmaTest, "斩马刀对比实验")
-- v0.15.1：F2 = 共享数据探针（只读）。结果：两人的武器组件 / UI 逻辑组件各是各的实例
-- v0.15.2 换装实验（13:22 Claude 自测，结论见 HANDOVER §28）会改玩家的装备槽，只在排查时临时绑：
--   bind(Key.F2, M4.swapTest, "换装实验")
-- v0.16.0 排查用（会改玩家装备，只在排查时临时绑）：bind(Key.F2, LO.debugSwap, "排查：模拟玩家换武器")
-- v0.17.1：F2 让给存场地，探针不再常驻；排查时临时绑一个空键：bind(Key.<键>, M4.shareProbe, "共享数据探针")
-- 多人混战 ②d：多人房间里 F1 = 主机开始 / 结束多人对局（pbz_multi.lua）；不在多人房间照旧是 1v1 的准备 / 弃权
bind(Key.F1, function() if not BASEHOOK.ask("base.f1") then M4.start() end end, "准备 / 弃权")     -- L5：多人房里多人 mod 接走
-- v0.10.2：被格挡硬直早已按武器自动选，F5 改成存场地
bind(Key.F2, M4.saveArena, "存 PvP 场地")
-- 11-29 用户："F6 到 F12 其实没人用" → F7（录制）腾给庞镇 mod 的雾门实验；要用时临时改回来
-- bind(Key.F7, RECM.toggleRecord, "录制")
-- 11-29 F8（回放）也腾给庞镇 mod（传送点换特效）；要用时临时改回来
-- bind(Key.F8, RECM.startReplay, "回放")
-- v0.11.2：F6 = 移除替身、回到单人。用户确认（2026-11-04）：F3 造第二玩家后游戏菜单打不开，F3 之前正常；
-- 独立角色（F2 实验）菜单正常但打不出伤害、浮在半空，用户决定继续用 2P，需要一个回到单人的办法
-- v0.17.6 debuff 排查（HANDOVER §36），排查时临时绑一个空键：bind(Key.<键>, LO.debuffTest, "排查：debuff 图标")
-- v0.17.7 斩马刀吸血实测（HANDOVER §37），排查时临时绑一个空键：bind(Key.<键>, LO.zmProbe, "排查：斩马刀吸血实测")
-- 11-29 用户："F6 到 F12 那些功能其实没人用" → F6（移除替身，早期排查用）不再绑，腾给庞镇 mod 记边界点；要用时临时改回来
-- bind(Key.F6, function() RECM.stopReplay("手动停止"); if MATCH.role then M4.start() end; if valid(puppet()) then removePuppet() end end, "移除替身")
-- net-ui 游戏内联机面板（docs/NETWORK_UI.md §2.4）。F1–F12 都被占了（F3/F4/F5 Phantom Pact、F10 控制台、F11 全屏），
-- Insert 被 BPModLoaderMod 占，Ctrl+小键盘 5–9 / Ctrl+H 被 UE4SS Keybinds 占 → Home。
-- 面板开着时：PgUp/PgDn 选择，End 确定（选中"连接方式"那行按 End = 换下一种）；面板关着时这些键什么都不做。
-- v0.18.4：去掉方向键和回车——17:09 实测面板开着按 ↑↓ 角色会转身（yaw 159.7 → −20.3），方向键是游戏的移动键；
-- 回车没测过，同样可能被游戏用。PgUp / PgDn / End 实测不影响角色（HANDOVER §42）
bind(Key.HOME, function() M4.netui("toggle") end, "联机面板")
bind(Key.P, function() M4.netui("ptoggle") end, "联机面板 P")
-- §112 / §250.4 快捷语：Delete（输入框里按 Delete 是删字，CHAT.open 自己跳过）
bind(Key.DEL, function() CHAT.open(false) end, "快捷语")
bind(Key.INS, function() UIM.next("Insert") end, "界面三态")       -- §314 3 全显示 → 2 只留游戏界面 → 1 全藏
-- ↓ §223.8 / §229 / §456 木桩 / §223 观战替身 搬到 base_peer.lua（拆分大文件，docs/SPLIT_FILES.md）
BASEPARTS.part("base_peer", {
    VERSION = VERSION, ROOT = ROOT, NET_DIR = NET_DIR, REC_DIR = REC_DIR,
    ST = ST, NET = NET, MATCH = MATCH, out = out,
    G = G, pathOf = pathOf, valid = valid, try = try,
    getP1PC = getP1PC, getP1 = getP1, puppet = puppet, now = now,
    attrOf = attrOf, hpOf = hpOf, setAttr = setAttr, montageOf = montageOf,
    setYaw = setYaw, setBraking = setBraking, mapName = mapName, fileWrite = fileWrite,
    fileReadKV = fileReadKV, RECM = RECM, isAttackAbility = isAttackAbility, playNamed = playNamed,
    suppressLocalReact = suppressLocalReact, AIR = AIR, fixPuppetLockPoint = fixPuppetLockPoint, REL = REL,
    M4 = M4, bind = bind,
})