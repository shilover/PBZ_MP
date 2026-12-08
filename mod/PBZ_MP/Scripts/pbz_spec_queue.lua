-- pbz_spec_queue.lua —— 从 pbz_spec.lua 原样搬出来的一段（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, out, MATCH, valid, now, getP1, getP1PC, SP = P__.ctx, P__.out, P__.MATCH, P__.valid, P__.now, P__.getP1, P__.getP1PC, P__.SP
local CAM_NAMES, FREE, freeMode, viewCam, sight, unhide, tubeHide, clipK = P__.CAM_NAMES, P__.FREE, P__.freeMode, P__.viewCam, P__.sight, P__.unhide, P__.tubeHide, P__.clipK
local placeCam, steer, turn, loadPkt, pktWorld, pktApply, pktStep, dressPkt = P__.placeCam, P__.steer, P__.turn, P__.loadPkt, P__.pktWorld, P__.pktApply, P__.pktStep, P__.dressPkt
-- ============================================================ §141.7 排队 / 打完换人（房间规矩由主机定，存 net\rules.txt）
-- rot：0 = 不换（默认），1 = 每打完一场客机位就换给队首，2 = 客机输了才换（主机是房主，不下场）
-- rotw：客机位连赢几场强制换（0 = 不限；只在 rot ≠ 0 时看）
-- 换人由联机程序做（cmd=rotate：对手下场排到队尾、队首上场）；对手掉线后的补位联机程序自己做，不用规矩
-- rdyto：轮到的对手多久不按准备算放弃（秒，0 = 不限）：主机自己准备好了、对方迟迟不准备、有人排队 → 换下一位
SP.Q = { cfg = { rot = 0, rotw = 0, rdyto = 0 }, streak = 0, ROT = { 0, 1, 2 }, ROTW = { 0, 2, 3, 5 }, RDYTO = { 0, 30, 60, 120 },
         ROT_NAME = { [0] = { "不换", "OFF" }, [1] = { "每场换", "EVERY MATCH" }, [2] = { "客机输了换", "WHEN THE GUEST LOSES" } } }

function SP.Q.load()
    local t = ctx.readKV and ctx.readKV(ctx.rulesFile) or nil
    for _, k in ipairs({ "rot", "rotw", "rdyto" }) do
        local n = t and tonumber(t[k])
        if n then SP.Q.cfg[k] = n end
    end
end

function SP.Q.set(k, n)
    SP.Q.cfg[k] = n
    local lines, done, f = {}, false, io.open(ctx.rulesFile, "r")
    if f then
        for line in (f:read("*a") or ""):gmatch("[^\r\n]+") do
            if line:match("^" .. k .. "=") then
                if not done then lines[#lines + 1] = k .. "=" .. n; done = true end
            else
                lines[#lines + 1] = line
            end
        end
        f:close()
    end
    if not done then lines[#lines + 1] = k .. "=" .. n end
    ctx.writeFile(ctx.rulesFile, table.concat(lines, "\n") .. "\n")
end

local function nextOf(list, v)
    for i, x in ipairs(list) do if x == v then return list[i % #list + 1] end end
    return list[1]
end

-- 房间设置页：排队几项（主机 / 没联机时点一下换下一档；客机 / 观战者只看）。
-- 观战人数上限存在联机程序里（netcfg.txt maxspec=，lobby.txt 报回来），改的时候发 cmd=maxspec
SP.Q.MAXSPEC = { 0, 2, 4, 6, 8, 12, 16 }     -- 旧 1v1 观战超过 8 按 8。§295 新版 1v1 也拿这一项当观众上限，11-15 起不用了：新版 1v1 的观众 = 房间人数 − 2
-- 11-18 用户"现在的房间设置里有些选项是旧版 1v1 专用的，重新整理一版分类"：下面这几项（我观战时 / 观战人数上限 /
-- 主机只观战 / 打完换人 / 不准备算放弃 / 连赢强制换）只对旧版 1v1 有意义。多人房 / 对决有自己的"只看不上场"
-- （房间面板 + 玩法设置），这里不再混显示；联机省流三种玩法都用，挪到 main.lua 的"联机"分类（不依赖观战 mod）。
local function classicOnly()
    local s = MATCH.session
    if not s then return true end
    if not s.role or s.role == "" or s.role == "none" then return true end     -- 不在房间里：按旧版 1v1 的默认设置显示
    return not (s.mp == "1" or s.duel == "1")
end
function SP.Q.items(items, T, notHost, flash, lb, cmd)
    if not classicOnly() then return end
    local c = SP.Q.cfg
    if lb and cmd then
        -- §141 我自己观战时：排队上场 / 只观战（个人设置，不是房间规矩，谁都能改）
        local noq = lb.specnoq == "1"
        items[#items + 1] = { label = T("我观战时：", "WHEN I WATCH: ") .. (noq and T("只观战，不排队上场", "WATCH ONLY") or T("排队等上场", "QUEUE TO PLAY")),
                              act = function() cmd("specq", "on=" .. (noq and "1" or "0") .. "\n") end }
        local m = tonumber(lb.maxspec) or 4
        items[#items + 1] = { label = T("观战 / 排队人数上限：", "SPECTATOR / QUEUE LIMIT: ") .. (m == 0 and T("不让观战", "NO SPECTATORS") or tostring(m))
                                      .. (m > 8 and T("（旧版 1v1 最多 8）", " (CLASSIC 1V1: MAX 8)") or "")
                                      .. (notHost and T("（主机设置）", " (HOST'S SETTING)") or T("（主机设置）", " (HOST)")),
                              act = function()
                                  if notHost then flash(T("观战人数由主机设置", "THE HOST DECIDES THIS")); return end
                                  local n = nextOf(SP.Q.MAXSPEC, m)
                                  cmd("maxspec", "n=" .. n .. "\n")
                                  out("联机面板：观战人数上限设为 %s", n == 0 and "不让观战" or tostring(n))
                              end }
        local hs = (lb.hostspec == "1")
        items[#items + 1] = { label = T("主机只观战（解说模式）：", "HOST SPECTATE ONLY (CASTER): ") .. (hs and T("开", "ON") or T("关", "OFF"))
                                      .. (notHost and T("（主机设置）", " (HOST'S SETTING)") or T("（主机设置）", " (HOST)")),
                              act = function()
                                  if notHost then flash(T("解说模式由主机设置", "THE HOST DECIDES THIS")); return end
                                  cmd("hostspec", "on=" .. (hs and "0" or "1") .. "\n")
                                  out("联机面板：主机只观战（解说模式）设为 %s", hs and "关" or "开")
                              end }
    end
    local rn = SP.Q.ROT_NAME[c.rot] or SP.Q.ROT_NAME[0]
    local function rotwText(n) return n == 0 and T("不限", "NO LIMIT") or string.format(T("%d 场", "%d"), n) end
    local tail = notHost and T("（主机设置）", " (HOST'S SETTING)") or T("（主机设置）", " (HOST)")
    items[#items + 1] = { label = T("观战排队，打完换人：", "QUEUE ROTATION: ") .. T(rn[1], rn[2]) .. tail,
                          act = function()
                              if notHost then flash(T("排队规矩由主机设置", "THE HOST DECIDES THIS RULE")); return end
                              local n = nextOf(SP.Q.ROT, c.rot)
                              SP.Q.set("rot", n)
                              out("联机面板：打完换人设为 %s", SP.Q.ROT_NAME[n][1])
                          end }
    items[#items + 1] = { label = T("轮到的人不准备多久算放弃：", "SKIP A GUEST WHO IS NOT READY AFTER: ")
                                  .. (c.rdyto == 0 and T("不限", "NEVER") or string.format(T("%d 秒", "%ds"), c.rdyto)) .. tail,
                          act = function()
                              if notHost then flash(T("排队规矩由主机设置", "THE HOST DECIDES THIS RULE")); return end
                              local n = nextOf(SP.Q.RDYTO, c.rdyto)
                              SP.Q.set("rdyto", n)
                              out("联机面板：不准备算放弃设为 %s", n == 0 and "不限" or (n .. " 秒"))
                          end }
    items[#items + 1] = { label = T("客机连赢几场强制换：", "GUEST WIN STREAK LIMIT: ") .. rotwText(c.rotw) .. tail,
                          act = function()
                              if notHost then flash(T("排队规矩由主机设置", "THE HOST DECIDES THIS RULE")); return end
                              local n = nextOf(SP.Q.ROTW, c.rotw)
                              SP.Q.set("rotw", n)
                              out("联机面板：客机连赢强制换设为 %s", n == 0 and "不限" or (n .. " 场"))
                          end }
end

-- 主机每次驱动调（main.lua lobbyStep）：对手不准备超时 → 换下一位。只在没开打、我已准备、对方连着、有人排队时计时
function SP.Q.tick(tn)
    local c, ses, NET = SP.Q.cfg, MATCH.session, ctx.NET
    local specs = tonumber(ses and ses.specs) or 0
    local fresh = NET and (tn - (NET.lastRecvAt or -100)) < 2.0
    local waiting = c.rdyto > 0 and (ses and ses.role) == "host" and specs > 0 and fresh and MATCH.state == "idle"
                    and not MATCH.role and MATCH.ready and (NET.rrdy or 0) == 0
    if not waiting then SP.Q.waitAt = nil; return end
    SP.Q.waitAt = SP.Q.waitAt or tn
    if tn - SP.Q.waitAt >= c.rdyto then
        SP.Q.waitAt = nil
        SP.Q.streak = 0
        out("排队：对手 %d 秒没准备，换下一位", c.rdyto)
        if ctx.netCmd then ctx.netCmd("rotate", "why=对手没准备\n") end
    end
end

-- §141.8 主机下场（两位对打、主机转发）时一场打完：按规矩让输的下（主机观战，不打，所以 SP.matchOver 不会被调）。
-- 输的 = 最后一回合倒下的（包里的 dead= 等于那一回合）；A = 第一位（h）、B = 第二位（c）。规矩不换（rot = 0）就不换
function SP.relayOver(sc)
    local ses = MATCH.session
    if not (ses and ses.relay == "1") then return end
    local c = SP.Q.cfg
    local a, b = SP.side[1], SP.side[2]
    local function lost(s) return s and s.last and tonumber(s.last.dead) == sc.rd end
    local la, lb = lost(a), lost(b)
    local who = (la and not lb) and "h" or (lb and not la) and "c" or nil
    out("排队（主机下场）：这场打完，%s", who == "h" and "第一位输" or who == "c" and "第二位输" or "分不出谁输（平局 / 没收到倒下）")
    if c.rot == 0 or not who or (tonumber(ses.specs) or 0) == 0 then return end
    -- 连赢：赢的那位连赢 rotw 场也下
    SP.Q.rstreak = SP.Q.rstreak or { h = 0, c = 0 }
    local win = who == "h" and "c" or "h"
    SP.Q.rstreak[win], SP.Q.rstreak[who] = SP.Q.rstreak[win] + 1, 0
    if c.rotw > 0 and SP.Q.rstreak[win] >= c.rotw then
        SP.Q.rstreak[win] = 0
        if ctx.netCmd then ctx.netCmd("rotate", "why=连赢 " .. c.rotw .. " 场\nwho=" .. win .. "\n") end
        return
    end
    if ctx.netCmd then ctx.netCmd("rotate", "why=输了下场\nwho=" .. who .. "\n") end
end

-- 联机面板（连着时）：房主"换下一位上场" / "我也下场" / "我回来打"、对手"我下去观战"
function SP.Q.panel(items, T, lb, cmd, flash)
    local ses = MATCH.session
    -- §306 T9：多人房里这几行是旧版 1v1 观战排队按钮（我下去观战 / 换下一位），多人用不上还会误导
    if ses and ses.mp == "1" then return end
    local specs = tonumber(ses and ses.specs) or 0
    if lb.role == "host" and ses and ses.relay == "1" then
        items[#items + 1] = { label = T("我回来打（第二位回去观战）", "I'M BACK (SECOND PLAYER WATCHES)"), act = function() cmd("hostup") end }
    elseif lb.role == "host" and specs > 0 and (lb.connected == "1") then
        items[#items + 1] = { label = T("我也下场（排队第一位上场，我观战）", "STEP DOWN (OPPONENT VS NEXT IN QUEUE)"),
                              act = function() cmd("hostdown"); flash(T("你下场观战了", "YOU ARE WATCHING NOW")) end }
    end
    if lb.role == "host" and specs > 0 then
        items[#items + 1] = { label = string.format(T("换下一位上场（排队 %d 人）", "NEXT IN QUEUE PLAYS (%d WAITING)"), specs),
                              act = function() SP.Q.streak = 0; cmd("rotate", "why=房主换人\n") end }
    elseif lb.role == "client" and lb.connected == "1" then     -- 还在"正在连接"时没有主机可下，不给这个按钮
        -- §141 自己下去 = 观战开关自动切成"只观战"，想再打自己切回"排队"（房主换人 / 补位不碰这个开关）
        items[#items + 1] = { label = T("我下去观战（想打再切回排队）", "STEP DOWN AND WATCH (SWITCH BACK TO QUEUE TO PLAY AGAIN)"),
                              act = function() cmd("tospec"); flash(T("下去观战了（只观战）", "YOU ARE WATCHING NOW (WATCH ONLY)")) end }
    elseif lb.role == "spec" then
        items[#items + 1] = { label = T("换视角：PgUp / PgDn（或小键盘 *）", "CAMERA: PGUP / PGDN WITH THE PANEL CLOSED (OR NUMPAD *)") }
        local qp = ses and tonumber(ses.qpos)
        local noq = lb.specnoq == "1"
        items[#items + 1] = { label = noq and T("只观战（不排队）", "WATCHING ONLY (NOT IN QUEUE)")
                                          or (qp and qp > 0) and string.format(T("观战中，排第 %d / %s", "WATCHING, #%d OF %s IN QUEUE"), qp, tostring(ses.qlen or "?"))
                                          or T("观战中", "WATCHING") }
    end
    -- §141 观战者自己选：排队上场 / 只观战（不在观战时也能先设好，记在联机程序里）
    if lb.role == "spec" then
        local noq = lb.specnoq == "1"
        items[#items + 1] = { label = T("观战时：", "WHEN WATCHING: ") .. (noq and T("只观战，不排队上场", "WATCH ONLY") or T("排队等上场", "QUEUE TO PLAY")),
                              act = function() cmd("specq", "on=" .. (noq and "1" or "0") .. "\n") end }
    end
end

-- 主机打完一场（M4 回到 idle 前调）：按规矩决定要不要让联机程序换人
function SP.matchOver(hostWon)
    local c, ses = SP.Q.cfg, MATCH.session
    local specs = tonumber(ses and ses.specs) or 0
    if hostWon then SP.Q.streak = 0 else SP.Q.streak = SP.Q.streak + 1 end
    if c.rot == 0 or specs == 0 then
        out("排队：这场打完（%s），规矩 %s、观战 %d 人，不换", hostWon and "主机赢" or "客机赢", SP.Q.ROT_NAME[c.rot][1], specs)
        return
    end
    local why = nil
    if c.rot == 1 then why = "每场换"
    elseif c.rot == 2 and hostWon then why = "客机输了"
    end
    if not why and c.rotw > 0 and SP.Q.streak >= c.rotw then why = string.format("客机连赢 %d 场", SP.Q.streak) end
    if not why then
        out("排队：这场打完（%s），按规矩不换（客机连赢 %d 场）", hostWon and "主机赢" or "客机赢", SP.Q.streak)
        return
    end
    SP.Q.streak = 0
    out("排队：这场打完，换人（%s）", why)
    if ctx.netCmd then ctx.netCmd("rotate", "why=" .. why .. "\n") end
end

-- 联机会话角色变了（main.lua lobbyStep 调）：观战者轮到上场 → 收起观战，按普通客机走；下场 → 收到转发包后自动开观战
function SP.onRole(old, new)
    SP.liveReset()
    -- 用户 2026-11-07："为啥不是走离开房间？"：面板"断开"（离开房间）后会话变成 none → 马上收起观战、把角色还回来（以前要等 8 秒没包）
    if old == "spec" and new ~= "spec" and new ~= "client" and SP.on then SP.stop("离开房间") end
    if old == "spec" and new == "client" then
        if SP.on then SP.stop("轮到你上场了") end
        out("排队：轮到你上场了")
        if ctx.flash then ctx.flash("轮到你上场了") end
    elseif old == "client" and new == "spec" then
        out("排队：你下场观战了")
        if ctx.flash then ctx.flash("你下场观战了") end
    end
end

SP._pkt = { load = loadPkt, apply = pktApply, step = pktStep, world = pktWorld }   -- 给 tests/test_spec_pkt.py 用
-- 多人混战 ②b（pbz_multi.lua）借用：按包放招 / 播动作 / 换装、严格跟随、走路动画、转身。s 只要有 pup / ctl / sub / cnt / tag
SP._live = { apply = pktApply, dress = dressPkt, steer = steer, turn = turn }     -- §251.2 跟随搬进 pbz_multi 本地
SP._cam = { place = placeCam }                       -- 给 tests/test_spec_cam.py 用

-- 11-17 用户："观战功能不对吧，原有的第三视角和自由视角，PgUp / PgDn 切换都没了"：多人房 / 新版对决的观战借这套镜头。
-- 镜头和两位选手由调用方给（多人房的 NETP 替身：只用 .pup / .idle），这里临时换上 SP.camActor / SP.side / SP.cam 跑一遍 placeCam。
-- 旧版 1v1 观战（SP.on）开着时不借，免得两边抢一个状态。
SP.extCam = { names = CAM_NAMES, FREE = FREE }
function SP.extCam.place(cam, a, b, mode)
    if SP.on then return false end
    local oc, oa, ob, om = SP.camActor, SP.side[1], SP.side[2], SP.cam
    SP.camActor, SP.side[1], SP.side[2], SP.cam = cam, a, b, mode
    local ok, err = pcall(placeCam)
    SP.camActor, SP.side[1], SP.side[2], SP.cam = oc, oa, ob, om
    if not ok and not SP.extErr then SP.extErr = true; out("!! 多人观战借镜头出错：%s", tostring(err)) end
    return ok
end
-- 进 / 出自由视角（鼠标转视角要恢复视角输入）；cam = 当前镜头，进自由视角时控制器朝向对齐它
function SP.extCam.free(cam, on)
    local pc = getP1PC()
    if not valid(pc) then return end
    local oc = SP.camActor
    SP.camActor = cam
    pcall(freeMode, pc, on)
    SP.camActor = oc
end
-- 12-02 多人房"跟一个人"镜头借这里的避挡（§167.3 / §167.5 同一套）：eye / look 由调用方算好（MP.specFollowCam），
-- 每 SIGHT_SEC 秒把镜头和被看的人之间能藏的物件 / 植被藏掉，藏不了的（地形、大建筑）就把镜头拉到碰撞点前面；
-- 拉近快（CLIP_IN_T）、放远慢（CLIP_OUT_T），和旧版观战一样。a = 被看的人（.pup），返回调整后的 eye
function SP.extCam.occlude(cam, eye, look, a)
    if SP.on or not (valid(cam) and eye and look) then return eye end
    local oc = SP.camActor
    SP.camActor = cam
    local tn = now()
    local dt = math.min(0.1, math.max(0.0, tn - (SP.occAt or tn))); SP.occAt = tn
    local ok, err = pcall(function()
        if tn - (SP.sightAt or 0) >= SP.SIGHT_SEC and (not SP.spreadOk or SP.spreadOk("多人观战·镜头避挡")) then      -- §520 1c
            SP.sightAt = tn
            local okT, errT = pcall(tubeHide, look, eye, a, nil, tn)
            if not okT and not SP.tubeErr then SP.tubeErr = true; out("!! 多人观战镜头管子出错：%s", tostring(errT)) end
            local seen, hp = sight(look, eye, a, nil, true, tn)
            SP.clipK = seen and 1.0 or clipK(look, eye, hp)
            unhide(tn, false)
        end
    end)
    SP.camActor = oc
    if not ok then
        if not SP.occErr then SP.occErr = true; out("!! 多人观战镜头避挡出错：%s", tostring(err)) end
        return eye
    end
    local cs = SP.clipS or SP.clipK
    SP.clipS = cs + (SP.clipK - cs) * (1 - math.exp(-dt / (SP.clipK < cs and SP.CLIP_IN_T or SP.CLIP_OUT_T)))
    if SP.clipS >= 0.999 then return eye end
    local k = SP.clipS
    return { X = look.X + (eye.X - look.X) * k, Y = look.Y + (eye.Y - look.Y) * k, Z = look.Z + (eye.Z - look.Z) * k }
end
-- 观战结束：藏掉的场景物件显示回来、平滑 / 转角状态清掉
function SP.extCam.reset()
    if SP.on then return end
    pcall(SP.unhideAll)
    SP.camOff, SP.camOffT, SP.clipK, SP.blockedAt, SP.turnedAt = 0.0, 0.0, 1.0, nil, nil
    SP.eyeS, SP.lookS, SP.clipS, SP.smAt, SP.turnAt, SP.occAt, SP.sightAt = nil, nil, nil, nil, nil, nil, nil
end

-- 小键盘 .：换动作来源（AI 对打 ↔ 录像包）；开着时立刻重开
SP.src = "ai"
function SP.nextSrc()
    SP.src = SP.src == "ai" and "pkt" or "ai"
    out("观战原型动作来源 → %s", SP.src == "pkt" and "录像包（rec\\spec_a.pkt / spec_b.pkt）" or "AI 对打")
    if SP.on then SP.stop("换动作来源"); SP.start() end
end

function SP.nextCam() SP.stepCam(1) end

-- 换视角：d = 1 下一个（PgDn / 小键盘 *）、-1 上一个（PgUp）。没在观战什么都不做
function SP.stepCam(d)
    if not SP.on then return end
    SP.cam = (SP.cam - 1 + d) % #CAM_NAMES + 1
    viewCam()
end

-- §223.2 观战时给自己挂的无敌：正常结束在 showSelf 撤；切图 / 玩家1 无效时没撤成，这里补（同锁血的"补解"）
function SP.uninv()
    if not SP.inv then return end
    local p1 = getP1()
    if valid(p1) and ctx.LO and ctx.LO.removeGE then
        ctx.LO.removeGE(p1, SP.INV_GE, "观战结束 撤自己无敌（补）")
        SP.inv = nil
    end
end

-- 切图：旧世界里的替身 / 镜头都没了，别再碰
function SP.onMapLoad()
    if SP.on then
        SP.on = false; SP.side = {}; out("观战原型：切图，结束")
        if SP.lock and SP.lock.release then SP.lock.release() end
    end
    SP.store, SP.camActor = {}, nil
end

-- L3（docs/FORNET_LAYERS.md）：观战自己挂到基础联机包发出的事件上（基础联机包不再按名字调观战）。
-- opts.on(ev, fn) / opts.ask(ev, fn)：登记事件处理（mod 机制下是 M.on，老布局 / 测试是基础联机包自带的小总线）
-- opts.bind(key, fn, label)：绑键；opts.activity = { acquire, release, owner }：对局占用锁（没有就不占）；opts.panelOpen / opts.multi：换镜头键要看的
function SP.attach(opts)
    local on, ask = opts.on, opts.ask or opts.on
    local A = opts.activity
    if A then
        SP.lock = {
            busy = function() local h = A.owner("match"); if h and h ~= opts.me then return h end end,
            acquire = function() local ok, who = A.acquire("match"); if not ok then out("!! 观战：占对局失败（%s 占着），照常观战", tostring(who)) end end,
            release = function() A.release("match") end,
        }
    end
    on("base.feedSrc", function(t, tn) SP.feed(t, tn) end)                       -- 主机转发来的两路包（src=h / src=c）
    on("base.tick", function(tn) SP.Q.tick(tn) end)                               -- §141.7 对手不准备超时 → 换下一位
    on("base.session", function(was, kv, wasRelay)                                -- 联机会话变了（每 30 拍读一次 session.txt）
        if kv and wasRelay == "1" and kv.relay ~= "1" and SP.on then SP.stop("主机回来打") end     -- §141.8
        if kv and kv.role ~= was then SP.onRole(was, kv.role) end               -- §141 / §141.7 上场 / 下场
    end)
    on("base.mapLoad", function() SP.onMapLoad() end)
    on("base.matchOver", function(won, role) if role ~= "client" then SP.matchOver(won) end end)     -- §141.7 打完换人；§276 代主机开的不管排队
    on("base.roomRows", function(items, T, lb, cmd, flash) SP.Q.panel(items, T, lb, cmd, flash) end)  -- 房间里：换下一位 / 我下去观战 / 排第几
    on("base.roomCat.spec", function(sub, T, notHost, flash, lb, cmd) SP.Q.items(sub, T, notHost, flash, lb, cmd) end)   -- 房间设置：排队规矩
    ask("base.navKey", function(what)                                             -- 观战中、面板关着：PgDn / PgUp 换视角
        if SP.on and (what == "up" or what == "down") then SP.stepCam(what == "down" and 1 or -1); return true end
    end)
    ask("base.rdyto", function() return SP.Q.cfg.rdyto end)                       -- 新版 1v1 对决借用的准备超时（§293）
    pcall(SP.Q.load)                                                              -- §141.7 排队规矩（net/rules.txt 的 rot= / rotw=）
    if opts.bind and Key then
        opts.bind(Key.MULTIPLY, function()
            if opts.panelOpen and opts.panelOpen() then return end
            local m = opts.multi and opts.multi()
            if m and m.nextView and m.nextView() then return end                   -- 多人混战 ②d：出局观战时换人看
            SP.nextCam()
        end, "观战 换镜头")
    end
end

end
