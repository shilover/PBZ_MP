-- base_puppet.lua —— 从 main.lua 原样搬出来的一段：文件 / 管道 / 身份 / 观察器 / 悬空 / 替身移动 / 武器与配装同步 / 受击动作 / 录制入口（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ROOT, NET_DIR, REC_DIR, F_LOCAL, REPLAY_DIST, MAX_SPEED, CATCHUP_SPEED, SNAP_DIST = P__.ROOT, P__.NET_DIR, P__.REC_DIR, P__.F_LOCAL, P__.REPLAY_DIST, P__.MAX_SPEED, P__.CATCHUP_SPEED, P__.SNAP_DIST
local LAG_DIST, LAG_SEC, ATK_HOLD, SNAP_ATK, ST, NET, MATCH, REC = P__.LAG_DIST, P__.LAG_SEC, P__.ATK_HOLD, P__.SNAP_ATK, P__.ST, P__.NET, P__.MATCH, P__.REC
local REP, out, G, pathOf, valid, try, rawProp, short = P__.REP, P__.out, P__.G, P__.pathOf, P__.valid, P__.try, P__.rawProp, P__.short
local getP1, puppet, now, attrSetOf, attrOf, hpOf, setAttr, montageOf = P__.getP1, P__.puppet, P__.now, P__.attrSetOf, P__.attrOf, P__.hpOf, P__.setAttr, P__.montageOf
local activeAbilities, setYaw, mapName = P__.activeAbilities, P__.setYaw, P__.mapName
-- ============================================================ 文件（→ fornet_core.lua，F3）
-- F3（docs/EXTENSIONS.md §10.4）：文件读写 / 命名管道 / 中英文 / PREF 搬到 fornet_core.lua（UE4SS 网络核的第一块）。
-- 这里只装模块、取别名；行为和搬之前一字不差。包一层函数：主代码块的 local 已满 200 个
local FN = (function()
    local ok, mk = pcall(require, "fornet_core")
    if ok and FORNET and FORNET.adopt then mk = FORNET.adopt("fornet_core", mk) end     -- F6：实例登记到宿主（FORNET.mods）
    if not ok then ok, mk = pcall(dofile, ROOT .. "/Scripts/fornet_core.lua") end
    if not (ok and type(mk) == "function") then error("fornet_core.lua 加载失败：" .. tostring(mk)) end
    return mk({ out = out, NET_DIR = NET_DIR, F_LOCAL = F_LOCAL, valid = valid, short = short, pathOf = pathOf,
                zhFont = "/Game/PBZContent/UI/Fonts/ChineseBlackFont.ChineseBlackFont" })     -- 中文字体是影之刃零的，由适配层给
end)()
local fileWrite, fileReadKV = FN.fileWrite, FN.fileReadKV

-- ============================================================ §83 命名管道：游戏 ↔ 联机程序的状态包走内存（→ fornet_core.lua，F3）
-- 全局（主代码块的 local 已满 200 个）；实现在 fornet_core.lua
PIPE = FN.PIPE

-- ============================================================ 身份：谁是玩家1、谁是替身
-- 身份、属性集 / ASC / 阵营 / 动画、标签：v0.23.0 起在 pbz_game.lua（游戏适配层），上面已取成同名的本地名

-- ============================================================ 观察器：动画 / 血量 / 标签的变化

local function pupNote()
    local a = ST.lastPupAction
    if not a then return "" end
    local dt = now() - a.at
    if dt < 0 or dt > 4 then return "" end
    return string.format("  ← 替身 %.1fs 前: %s", dt, a.name)
end

local function watchActor(label, actor, w)
    if not valid(actor) then
        if w.path then out("[%s] 角色失效", label) end
        w.path, w.hp, w.montage, w.shachi, w.abs = nil, nil, nil, nil, nil
        return
    end
    local p = pathOf(actor)
    if w.path ~= p then
        if w.path then out("[%s] 换人了: %s -> %s", label, short(w.path), short(p)) end
        w.path, w.hp, w.montage, w.shachi, w.abs = p, nil, nil, nil, nil
    end

    local m = montageOf(actor)
    if w.montage ~= nil and m ~= w.montage and m ~= "" then
        out("[%s] 动作 %s", label, m)
        if m:find("^AnimMontage_%d") and G.montageSources then      -- 12-02 诊断：临时动作原本是哪段动画
            pcall(function()
                local _, mt = G.activeMontage(actor)
                local src, why = G.montageSources(mt)
                out("[%s] 临时动作诊断：%s ← %s（时长 %s 秒）", label, m,
                    src and (#src.parts > 0 and table.concat(src.parts, " + ") or "没有片段") or ("读不到：" .. tostring(why)),
                    src and src.len and string.format("%.2f", src.len) or "?")
            end)
        end
        if label == "玩家1" and SHDIAG then pcall(SHDIAG.onMontage, actor, m, w.montage) end     -- §477
        -- v0.9.5 曾在这里"从冲刺/闪避/架势动作学武器类别"，实测不可靠：同一把斩马刀冲刺播 AM_Hun_Long_Dash_F、
        -- 闪避播 AM_Hun_Tang_Dodge_R、C 招失败播 AM_Hun_Double_C_Failed，游戏内部动画是混用的。已去掉，只用静态表
    end
    w.montage = m

    if label == "玩家1" and SHDIAG and SHDIAG.after then pcall(SHDIAG.step, actor) end      -- §477
    local c = hpOf(actor)
    if c ~= nil then
        if w.hp ~= nil and c ~= w.hp then
            out("[%s] ★ 血量 %.1f -> %.1f (%+.1f)%s", label, w.hp, c, c - w.hp,
                label ~= "替身" and pupNote() or "")
            if label == "玩家1" and SHDIAG and SHDIAG.s then pcall(SHDIAG.onStat, actor, "hp", c - w.hp) end   -- §477
        end
        w.hp = c
    end

    -- 杀气（Shachi）= 架势条，弹反/破防会动它
    local sh = attrOf(actor, "Shachi")
    if sh ~= nil then
        -- §89 只记跳变（弹反 / 破防 / 被打空，≥ 10）：架势条每次 -2 的自然回落以前占了日志的一大半（5 分钟 1400 行）
        if w.shachi ~= nil and math.abs(sh - w.shachi) >= 10.0 then
            out("[%s] 杀气 %.0f -> %.0f (%+.0f)", label, w.shachi, sh, sh - w.shachi)
            if label == "玩家1" and SHDIAG and SHDIAG.s then pcall(SHDIAG.onStat, actor, "sq", sh - w.shachi) end  -- §477
        end
        w.shachi = sh
    end

    -- 2026-11-05 [耗时]（HANDOVER §82.1）：读技能列表要遍历角色全部技能，是驱动里最贵的一步。
    -- 玩家1：发包这一帧已经读过（NET.prevAbs）就直接用；其他角色（替身 / 对照怪，只为写诊断日志）每 15 次驱动读一次
    local act
    if label == "玩家1" and NET.prevAbsTick and NET.prevAbsTick >= ST.ticks - 1 then act = NET.prevAbs   -- §82.4 发包在下一帧：上一次的也算
    -- §82.6 第五局：替身 / 对照怪每次读全部技能 ~10 ms 一个尖峰，只为写"+技能"日志 → 不读了；玩家1 没有发包数据时只看招式
    elseif label == "玩家1" then act = activeAbilities(actor, NET.wantAb) end
    if act then
        if w.abs then
            local add, del = {}, {}
            for t in pairs(act) do if not w.abs[t] then add[#add + 1] = t end end
            for t in pairs(w.abs) do if not act[t] then del[#del + 1] = t end end
            if #add > 0 then out("[%s] +技能 %s", label, table.concat(add, " ")) end
            if #del > 0 then out("[%s] -技能 %s", label, table.concat(del, " ")) end
            if label == "玩家1" and DIAG and DIAG.JDIAG then        -- §223.8 鬼魅闪身诊断：玩家自己放出来时记下标签 / 技能来源
                for _, t in ipairs(add) do if t == DIAG.JDIAG.NAME then pcall(DIAG.JDIAG.me, actor) end end
            end
            if label == "玩家1" and DIAG and DIAG.XACT then pcall(DIAG.XACT.onMine, add) end      -- §229 我出攻击时看替身收没收到闪避帧
        end
        w.abs = act
    end
end

local function hpTraceStep()
    if ST.hpTrace <= 0 then return end
    ST.hpTrace = ST.hpTrace - 1
    local p1, pup = getP1(), puppet()
    local c1, b1 = hpOf(p1)
    local c2, b2 = hpOf(pup)
    local s1 = attrSetOf(p1)
    local line = string.format("玩家1=%s/%s 替身=%s/%s | 玩家1 属性集=%s",
        tostring(c1), tostring(b1), tostring(c2), tostring(b2), short(pathOf(s1)))
    out("血量追踪[%d] %s", 10 - ST.hpTrace, line)
    local sig = tostring(c1) .. "|" .. tostring(c2) .. "|" .. pathOf(s1)
    if ST.hpTraceSeen == nil then
        ST.hpTraceSeen = sig
    elseif ST.hpTraceSeen ~= sig then
        ST.hpTraceSeen = "CHANGED"
    end
    if ST.hpTrace == 0 then
        if ST.hpTraceSeen == "CHANGED" then
            out("✗ 10 秒内读数或对象变过（如果期间你挨打/攻击过，这是正常的，请站着不动重测）")
        else
            out("✓ 10 秒读数完全不变，血量探针可信")
        end
        ST.hpTraceSeen = nil
    end
end

-- ============================================================ §99 悬空等地形加载

-- 2026-11-05 20:33 内测：两人在同一张大地图（PBZ_Xigu_WP）的不同区域，客机连上后被放到主机身边（22009 外）、
-- 替身也被瞬移到主机那边——那片地形在客机这台电脑上还没加载出来，客机"往下掉了 1537"，替身看不见了
-- （掉出世界被引擎藏起来，重新连一次走"替身复用"才重新显示）。
-- 做法：跳得远（> FAR）或者替身在对方站在地上时往下掉了 DROP 以上 → 放回落点、悬空（G.hover，不受重力）；
-- 每 TRY 秒放回走路试一次，再往下掉就再悬空；落地站住 OK 秒算地形到了；最多 MAX 秒。
-- pos 可以是坐标，也可以是返回坐标的函数（替身跟着对方现在的网络位置）
-- 全局（主代码块的 local 已满 200 个）
-- §168 线上反馈"传送太容易掉虚空"：以前悬空 TRY 秒就放下来试，MAX 秒后不管了直接放手 → 落点下面真没地（两边存档进度不同、
-- 主机脚下在你这边是空的 / 悬崖边）就一直掉。现在放下来之前先探地（G.floorBelow 往下 DEPTH 打射线）：
--   下面没地 → 接着悬空；hold 时给了 alts（旁边的备选点）就看备选点有没有地，有就换过去；
--   MAX 秒还没地、给了 back（传送前站稳的地方）→ 放回 back 再等一轮；back 也没地才按以前放手。
--   探地用不了（nil）或者 GROUND 发现探地对脚下站着的地也说没有（noFloor）→ 按以前的做法
HOV = { list = {}, FAR = 5000.0, DROP = 300.0, TRY = 1.0, OK = 1.5, MAX = 30.0, DEPTH = 1000.0, logs = 0, n = 0, unhid = 0 }

-- 探地：true / false / nil（不知道）。noFloor = 探地不可信，一律当不知道
function HOV.floor(actor, p, depth)
    if HOV.noFloor or not (G.floorBelow and p) then return nil end
    return G.floorBelow(actor, p, depth or HOV.DEPTH)
end

function HOV.posOf(e)
    if type(e.pos) == "function" then return e.pos() end
    return e.pos
end

function HOV.has(actor)
    return valid(actor) and HOV.list[pathOf(actor)] ~= nil
end

function HOV.log(fmt, ...)
    HOV.logs = HOV.logs + 1
    if HOV.logs <= 40 then out(fmt, ...) end
end

-- 放到 pos（抬高 20）并悬空。opt（§168，可不给）：back = 等不到地时放回的点；alts = 落点没地时换过去的备选点
function HOV.hold(actor, pos, why, tn, opt)
    if not valid(actor) then return end
    local key = pathOf(actor)
    local e = HOV.list[key]
    if not e then
        e = { actor = actor, pos = pos, why = why, since = tn, tries = 0, back = opt and opt.back, alts = opt and opt.alts }
        HOV.list[key] = e
        HOV.n = HOV.n + 1
    end
    local p = HOV.posOf(e)
    if p then pcall(function() actor:K2_SetActorLocation({ X = p.X, Y = p.Y, Z = p.Z + 20.0 }, false, {}, true) end) end
    G.hover(actor, true)
    e.flying, e.next, e.okAt = true, tn + HOV.TRY, nil
    HOV.log("%s：先悬空等地形加载（第 %d 次放回）", why, e.tries + 1)
end

-- 每次驱动调
function HOV.step(tn)
    for key, e in pairs(HOV.list) do
        if not valid(e.actor) then
            HOV.list[key] = nil
        elseif tn - e.since > HOV.MAX and e.back then
            -- §168 落点等了 MAX 秒还没站住：放回传送前站稳的地方（那里一定有地），再等一轮
            local b = e.back
            e.pos, e.back, e.alts, e.since, e.tries = b, nil, nil, tn, 0
            HOV.log("!! %s：%.0f 秒了落点下面还是没地（那里在你的世界里可能是虚空），放回传送前站的地方 (%.0f, %.0f, %.0f)",
                e.why, HOV.MAX, b.X, b.Y, b.Z)
            e.why = e.why .. "（放回原处）"
            HOV.hold(e.actor, b, e.why, tn)
        elseif tn - e.since > HOV.MAX then
            HOV.list[key] = nil
            G.hover(e.actor, false)
            HOV.log("!! %s：%.0f 秒了地形还是没站住，不再悬空（放回 %d 次）", e.why, HOV.MAX, e.tries)
        elseif e.flying then
            if tn >= e.next then
                -- §168 下面没地就先别放下来；有备选点有地就换过去
                local p = HOV.posOf(e)
                local fl = HOV.floor(e.actor, p)
                if fl == false and e.alts then
                    for _, a in ipairs(e.alts) do
                        if HOV.floor(e.actor, a) == true then
                            e.pos, fl = a, true
                            pcall(function() e.actor:K2_SetActorLocation({ X = a.X, Y = a.Y, Z = a.Z + 20.0 }, false, {}, true) end)
                            HOV.log("%s：落点下面没地，换到旁边有地的点 (%.0f, %.0f, %.0f)", e.why, a.X, a.Y, a.Z)
                            break
                        end
                    end
                end
                if fl == false then
                    e.next = tn + HOV.TRY
                    if not e.saidNoFloor then
                        e.saidNoFloor = true
                        HOV.log("%s：落点下面还没有地，接着悬空", e.why)
                    end
                else
                    G.hover(e.actor, false)
                    e.flying, e.okAt = false, tn + HOV.OK
                end
            end
        else
            local loc = try("hov loc", function() return e.actor:K2_GetActorLocation() end)
            local p = HOV.posOf(e)
            if loc and p and loc.Z < p.Z - HOV.DROP then
                e.tries = e.tries + 1
                HOV.hold(e.actor, p, e.why, tn)
            elseif e.okAt and tn >= e.okAt then
                HOV.list[key] = nil
                HOV.log("%s：站住了（用时 %.1f 秒，放回 %d 次）", e.why, tn - e.since, e.tries)
            end
        end
    end
end

-- §168 本机角色最近一次站稳的地方（在地上走、不在悬空、连着 STAND 秒）：传送后落点没地 / 掉下去时放回这里。
-- 换地图就作废（GROUND.get 按地图名取）。站稳时每 CHECK 秒顺便探一次脚下：探地说"没地"= 探地不可信（射线打不到这游戏的地面），
-- HOV.noFloor 关掉所有探地判断，按以前只看高度
GROUND = { last = nil, map = nil, since = nil, STAND = 1.0, CHECK = 5.0, checkAt = 0.0, ok = 0 }

function GROUND.step(p1, tn)
    if tn < (GROUND.nextAt or 0) then return end
    GROUND.nextAt = tn + 0.25
    if not valid(p1) or HOV.has(p1) or BASEHOOK.otherScene() then GROUND.since = nil; return end
    local st = G.airOf(p1)
    if not st or st.falling or (st.mode and st.mode ~= 1 and st.mode ~= 2) then GROUND.since = nil; return end
    local loc = HERE and HERE.loc(p1) or try("ground loc", function() return p1:K2_GetActorLocation() end)     -- §520 1b
    if not loc then return end
    if not GROUND.since then GROUND.since = tn; return end
    if tn - GROUND.since < GROUND.STAND then return end
    GROUND.last, GROUND.map = { X = loc.X, Y = loc.Y, Z = loc.Z }, mapName(p1)
    if not HOV.noFloor and tn >= GROUND.checkAt then
        GROUND.checkAt = tn + GROUND.CHECK
        local fl = HOV.floor(p1, loc, 400.0)
        if fl == false then
            HOV.noFloor = true
            out("!! 地面探测对脚下站着的地也说没地，不可信，传送防虚空退回只看高度（%.0f, %.0f, %.0f）", loc.X, loc.Y, loc.Z)
        elseif fl == true and GROUND.ok == 0 then
            GROUND.ok = 1
            out("地面探测可用（脚下有地）")
        end
    end
end

function GROUND.get(map)
    if GROUND.last and GROUND.map == map then return { X = GROUND.last.X, Y = GROUND.last.Y, Z = GROUND.last.Z } end
    return nil
end

-- 悬空时跟着的"对方网络位置"。§223 观战替身（PEER.run 里）：记住是哪个替身，之后 HOV.step 在外面读也读它自己那份
function HOV.netPos()
    if PEER.on and PEER.cur then
        local st = PEER.cur
        return function() return (PEER.cur == st and NET.pos) or (st.m.NET and st.m.NET.pos) end
    end
    return function() return NET.pos end
end

-- 替身：每次驱动后看一眼。对方在地上（不在空中）、替身却比对方的网络位置低 DROP 以上还在往下掉 → 悬空跟着对方；
-- 被引擎藏起来了（掉出世界）→ 重新显示
function HOV.watchPuppet(pup, tn, remoteAir)
    if ST.ticks % 15 == 0 and G.unhide(pup) then
        HOV.unhid = HOV.unhid + 1
        if HOV.unhid <= 10 then out("!! 替身被引擎藏起来了（掉出世界？），重新显示（第 %d 次）", HOV.unhid) end
    end
    if remoteAir or not NET.pos or HOV.has(pup) then return end
    if ST.ticks % 3 ~= 0 then return end     -- 12-02 拆开计时：读移动组件每拍做太贵，三拍看一次（掉下去要先掉 DROP 才算，晚两拍不影响）
    local st = G.airOf(pup)
    if not (st and st.falling) then return end
    local loc = try("hov pup", function() return pup:K2_GetActorLocation() end)
    if loc and loc.Z < NET.pos.Z - HOV.DROP then
        HOV.hold(pup, HOV.netPos(), "替身往下掉（对方站在地上，这里地形没加载？）", tn)
    end
end

-- ============================================================ 替身移动

-- §128 替身出招冲过头（用户 2026-11-06 22:2x："对方在我本地瞬间移动好几次，他本地一直在原地附近"）。
-- 日志：对方乱影 P2_B / BB / BBB、白影 B 系（前冲大），lk=0（对方没硬锁你，替身没有目标）。对方那边前冲会被他的目标挡住 /
-- 动作扭曲到目标跟前，替身这边没目标就按动画整段冲出去；出招 ATK_HOLD 秒内又不纠正位置，招完再按 1400 追回 → 来回"闪现"。
-- 做法：出招中替身离网络位置超过 LEAD、而且还在往远处走（速度背离网络位置）→ 动画根运动位移倍数置 0（动作照播、人不再冲）；
-- 招结束或回到 LEAD 一半以内恢复 1。对方真冲远了，网络位置跟着走，差距不涨，不会触发
RMS = { LEAD = 200.0, cur = 1.0, n = 0, logs = 0, LOG_MAX = 20 }
RMS.set = G.rootMotionScale

-- 返回这一帧要的倍数（纯计算，测试用）。away = 替身速度背离网络位置
function RMS.want(cur, attacking, dist, away)
    if not attacking then return 1.0 end
    if cur >= 1.0 then return (dist > RMS.LEAD and away) and 0.0 or 1.0 end
    return dist < RMS.LEAD * 0.5 and 1.0 or 0.0
end

function RMS.step(pup, attacking, dist, dx, dy, cmv)
    local away = false
    if attacking and dist > RMS.LEAD and valid(cmv) then
        pcall(function() local v = cmv.Velocity; away = v.X * dx + v.Y * dy < 0 end)
    end
    if RMS.pup ~= pathOf(pup) then RMS.pup, RMS.cur = pathOf(pup), 1.0 end   -- 换了替身：新的一个是 1
    local w = RMS.want(RMS.cur, attacking, dist, away)
    if w == RMS.cur then return end
    local ok = RMS.set(pup, w)
    RMS.cur = w
    if w == 0.0 then RMS.n = RMS.n + 1 end
    if RMS.logs < RMS.LOG_MAX then
        RMS.logs = RMS.logs + 1
        out(w == 0.0 and "替身出招冲过头：离网络位置 %.0f 还在往外走，停住前冲（第 %d 次，%s）"
            or "替身前冲恢复：离网络位置 %.0f（第 %d 次，%s）", dist, RMS.n, ok and "成功" or "失败")
    end
end

-- §128.1 "全程跟网络位置"模式（用户 2026-11-06："做。带开关"；急停急转时的小拉回可以接受，"就跟回滚一个道理"）。
-- 替身任何时候都关掉动画位移（根运动倍数 0，动作照播），位置只跟对方发来的坐标：驱动（约 30 次 / 秒）算目标 =
-- 对方位置 + 速度 × 包龄（急转时不外推），每帧再按速度接着往前推、把替身平滑拉过去（每秒补 K 倍误差），差 SNAP 以上
-- 直接放（对方真瞬移）；高度交给重力 / 起跳，差 Z_SNAP 以上且对方不在空中才摆。跑步动画照旧靠 drivePuppet 设的速度 + 摇杆。
-- §128.2 开关改成房间设置 npos（主机定、客机跟，NET.flagNow；默认开 = 这个模式）。net/follow.txt 留作测试用的强制覆盖：
-- 写 anim / net 就不管房间设置；没有文件 = 按房间设置。文件每 2 秒读一次
NPM = { K = 14.0, SNAP = 600.0, Z_SNAP = 300.0, EXTRA_MAX = 0.25, STALE = 0.5, mode = "net", readAt = -1, logs = 0 }
NPM.FILE = NET_DIR .. "/follow.txt"
-- §436 高度（11-24 庞镇观战：对方站在房顶上，替身一半在屋顶下面）。以前高度全交给替身自己的移动组件，只有差 Z_SNAP（3 米）
-- 以上才摆：XY 每帧是"不扫碰撞"直接放的，对方跳上 1–3 米的房顶时替身 XY 进了屋子、高度还在街上，移动组件迈不上去
-- （台阶上限几十厘米）→ 一直卡在屋顶里，差不到 3 米永远不纠正。现在：对方不在空中、替身也不在空中，高度差 Z_FIX 以上
-- 连着 Z_FIX_SEC 秒 → 摆到包里的高度（同类角色，胶囊一样高，站平地时两边高度一致；走坡 / 台阶的包延迟差不到这么多）。
-- 对方在做场景互动动作（trv= 还在播，NET.rtrv）→ 替身先悬空（不受重力），高度每帧和 XY 一样平滑跟包，播完放回走路
NPM.Z_FIX, NPM.Z_FIX_SEC, NPM.TRV_HOLD, NPM.zLogs, NPM.Z_LOG_MAX = 90.0, 0.3, 0.5, 0, 20
-- §436.2 我在观战（多人房出局 / 只看 = 多人 mod 的 specView.on；旧观战 mod = ST.spec.on）。11-24 双开：包龄 100–180 毫秒，
-- 按包龄外推（最多 EXTRA_MAX 0.25 秒）时对方一停，替身按停之前的速度多跑 1–2 米再拉回来，观战镜头跟着前后晃
NPM.WATCH_EXTRA = 0.06
function NPM.watching()
    local mp = BASEHOOK.mp
    local v = type(mp) == "table" and mp.specView or nil
    return (type(v) == "table" and v.on == true) or (ST.spec ~= nil and ST.spec.on == true) or false
end

-- 每帧的高度（纯计算，测试用）。cur / pz = 替身现在的高度 / 包里的高度；rair = 对方在空中；trav = 对方在做场景动作；
-- pupFalling = 替身自己在不在空中（只在要摆的时候才问，函数）；offAt = 上次开始差得多的时刻。
-- 返回 新高度, 是否直接放, 新的 offAt, 原因（nil / "trav" / "snap" / "fix"）
function NPM.stepZ(cur, pz, dt, tn, rair, trav, offAt, pupFalling)
    if not pz then return cur, false, nil, nil end
    local dz = pz - cur
    if trav then
        if math.abs(dz) > NPM.Z_SNAP then return pz, true, nil, "snap" end
        return cur + dz * math.min(1.0, NPM.K * math.max(dt, 0)), false, nil, "trav"
    end
    if rair == true then return cur, false, nil, nil end
    if math.abs(dz) > NPM.Z_SNAP then return pz + 20.0, true, nil, "snap" end
    if math.abs(dz) <= NPM.Z_FIX then return cur, false, nil, nil end
    offAt = offAt or tn
    if tn - offAt < NPM.Z_FIX_SEC then return cur, false, offAt, nil end
    if pupFalling and pupFalling() then return cur, false, nil, nil end      -- 替身自己正落下来（起跳的弧）：交给重力
    return pz + 5.0, true, nil, "fix"
end

function NPM.parse(text)
    local w = (tostring(text or "")):match("^%s*(%a+)")
    return (w == "anim" or w == "net") and w or nil
end

function NPM.readMode(tn)
    if PEER.on then NPM.mode = "net"; return "net" end      -- §223.2 观战替身：一律严格跟随（观战看的是两人的真实位置，用户 11-09 确认）
    if tn >= NPM.readAt then
        NPM.readAt = tn + 2.0
        NPM.override = nil
        local f = io.open(NPM.FILE, "r")
        if f then NPM.override = NPM.parse(f:read("*l")); f:close() end
    end
    -- §226 本地 AI：它的位置是联机程序编的（站你前方 4 米、出招不挪），全程跟网络位置 = 冲刺 / 位移招原地打空气
    -- （内测 11-11："AI 打我的时候原地卡住自己，位移招式过不来"）。对 AI 一律动画带位移（§128 冲过头 2 米停住照旧）
    local m = (TRAINCTX and TRAINCTX.stay()) and "anim"     -- §456 木桩：除了第 1 回合倒计时归位那一下，都站在原地
        or NPM.override or ((NET.flagNow("npos") and not NET.rai) and "net" or "anim")
    if m ~= NPM.mode or not NPM.told then
        NPM.told = true
        out("替身跟随方式：%s（%s）", m == "net" and "全程跟网络位置（动画不带位移）" or "动画带位移（冲过头 2 米停住）",
            NPM.override and "net/follow.txt 强制" or (NET.rai and "对手是本地 AI" or "房间设置"))
        if NPM.mode == "net" and m == "anim" and valid(RMS.pupObj) then RMS.set(RMS.pupObj, 1.0); RMS.cur = 1.0 end
    end
    NPM.mode = m
    return m
end

function NPM.on() return NPM.mode == "net" end

-- 驱动时记下这一包算出的目标（位置、速度、时刻），每帧从它往前推
function NPM.setTarget(pup, pos, vel, tn, noExtra, rair, trav)
    NPM.pup, NPM.pos, NPM.vel, NPM.at, NPM.noExtra, NPM.rair, NPM.trav = pup, pos, vel, tn, noExtra, rair, trav == true
end

-- 12-27 位置算哪一刻的：包龄最多按 EXTRA_MAX 算（再大也只外推这么多）；停不停跟只看真正多久没收到包，包龄测歪了照样跟
function NPM.stamp(tn, age)
    return tn - math.max(math.min(age or 0, NPM.EXTRA_MAX), tn - (NET.lastRecvAt or tn))
end
-- 每帧：这一刻该在的 XY（纯计算，测试用）
-- 12-13 两边日志：冲刺 / 下砸那一下（妖锯切刀斩、白影空中 A…）包里速度几十米每秒，× 包龄（最多 0.25 秒）一下推出去 10 米上下，
-- 超过 drivePuppet 的瞬移门槛就直接摆过去，招一停又缩回来 = 看着像替身瞬移。往前推只按跑步上下的速度（EXTRA_VMAX）推，
-- 真实位移交给每帧平滑跟包（NPM.frame）
NPM.EXTRA_VMAX = 1200.0
function NPM.aim(tn)
    local p, v = NPM.pos, NPM.vel or {}
    if NPM.noExtra then return { X = p.X, Y = p.Y } end
    local a = math.min(math.max(tn - NPM.at, 0), NPM.extraMax or NPM.EXTRA_MAX)
    local vx, vy = v.X or 0, v.Y or 0
    local sp = math.sqrt(vx * vx + vy * vy)
    local vmax = NPM.EXTRA_VMAX or 1200.0
    if sp > vmax then vx, vy = vx / sp * vmax, vy / sp * vmax end
    return { X = p.X + vx * a, Y = p.Y + vy * a }
end

-- 每帧：从 cur 往 aim 走一步（纯计算）。返回 新 XY, 是否直接放
function NPM.stepXY(cur, aim, dt)
    local dx, dy = aim.X - cur.X, aim.Y - cur.Y
    if dx * dx + dy * dy > NPM.SNAP * NPM.SNAP then return { X = aim.X, Y = aim.Y }, true end
    local k = math.min(1.0, NPM.K * math.max(dt, 0))
    return { X = cur.X + dx * k, Y = cur.Y + dy * k }, false
end

function NPM.frame()
    if not NPM.on() or not NPM.pos or REP.on then return end
    local pup, tn = NPM.pup, now()
    if not valid(pup) or tn - NPM.at > NPM.STALE then return end
    local dt = NPM.lastFrame and (tn - NPM.lastFrame) or 0.016
    NPM.lastFrame = tn
    local cur = try("pup loc", function() return pup:K2_GetActorLocation() end)
    if not cur then return end
    -- 12-27 双开：游戏每次出招都把"动画位移倍数"写回 1，只在驱动里关一次没用
    if RMS.cur == 0.0 and (tonumber(rawProp(pup, "AnimRootMotionTranslationScale")) or 0) ~= 0 then pcall(function() pup.AnimRootMotionTranslationScale = 0.0 end) end
    local xy, snap = NPM.stepXY(cur, NPM.aim(tn), dt)
    if snap and PHEAL.young(pup) and (xy.X - cur.X) ^ 2 + (xy.Y - cur.Y) ^ 2 > HOV.FAR ^ 2 then return end   -- §162 刚造的先别扔远处
    -- §436 场景动作期间悬空（高度跟包），播完放回走路（悬空等地形加载的 HOV 自己管，不动它）
    -- （NPM 每个替身一份（PEER.GLOB），travFly 记的就是这个替身自己）
    local trav = NPM.trav == true and not HOV.has(pup)
    if trav and not NPM.travFly then
        NPM.travFly = true
        G.hover(pup, true)
    elseif not trav and NPM.travFly then
        NPM.travFly = nil
        if not HOV.has(pup) then G.hover(pup, false) end
    end
    local xySnap = snap
    local z, zSnap, why
    z, zSnap, NPM.zOffAt, why = NPM.stepZ(cur.Z, NPM.pos.Z, dt, tn, NPM.rair, trav, NPM.zOffAt, function()
        local st = G.airOf(pup)
        return st ~= nil and st.falling == true
    end)
    if zSnap then snap = true end
    if why == "fix" and NPM.zLogs < NPM.Z_LOG_MAX then
        NPM.zLogs = NPM.zLogs + 1
        out("%s替身高度和对方差 %.0f 超过 %.1f 秒，摆到包里的高度（第 %d 次）：%.0f → %.0f（被卡在屋顶 / 台阶下？）；动作 %s",
            PEER.on and PEER.cur and ("观战 " .. tostring(PEER.cur.tag) .. " ") or "", NPM.pos.Z - cur.Z, NPM.Z_FIX_SEC, NPM.zLogs,
            cur.Z, z, montageOf(pup))
    end
    -- 12-02 卡顿实测（9 个假玩家围着打 6.7 帧）：每帧摆一次角色 ≈ 130 µs 起（胶囊 / 网格 / 武器一起挪），每个替身每帧都摆。
    -- 位置差不到 1 厘米、也不用瞬移时不摆（站着不动的替身每帧省一次）
    if snap or (xy.X - cur.X) ^ 2 + (xy.Y - cur.Y) ^ 2 + (z - cur.Z) ^ 2 >= 1.0 then
        pcall(function() pup:K2_SetActorLocation({ X = xy.X, Y = xy.Y, Z = z }, false, {}, snap) end)
        NPM.placed = { X = xy.X, Y = xy.Y, Z = z }
    else
        NPM.placed = { X = cur.X, Y = cur.Y, Z = cur.Z }
    end
    if (xySnap or why == "snap") and NPM.logs < 20 then
        NPM.logs = NPM.logs + 1
        -- §223 记全（11-10 观战一次偏差 60 米，当时日志看不出是包里的位置跳了还是外推推飞了）
        local v = NPM.vel or {}
        out("%s替身跟网络位置：差太远直接放过去（第 %d 次）：偏差 %.0f；(%.0f, %.0f, %.0f) → (%.0f, %.0f, %.0f)；包 (%.0f, %.0f) 速度 (%.0f, %.0f) 包龄 %.2f 秒%s；动作 %s",
            PEER.on and ("观战 " .. PEER.cur.tag .. " ") or "", NPM.logs,
            math.sqrt((xy.X - cur.X) ^ 2 + (xy.Y - cur.Y) ^ 2), cur.X, cur.Y, cur.Z, xy.X, xy.Y, z, NPM.pos.X, NPM.pos.Y,
            v.X or 0, v.Y or 0, tn - NPM.at, NPM.noExtra and "（不外推）" or "", montageOf(pup))
    end
end

-- 速度匹配跟随：v = 目标速度 + 3 × 位置误差（交接文档 §3.8）
-- 12-02 卡顿：朝向没变（差不到 0.5°）、0.5 秒内摆过就不再摆（K2_SetActorRotation 和替身控制器的 SetControlRotation 每拍都做，
-- 转一次角色也要挪整套组件）
local function setYawIfChanged(pup, yaw)
    local tn = now()
    if yaw and ST.yawSet and math.abs((yaw - ST.yawSet + 180) % 360 - 180) < 0.5 and tn - (ST.yawSetAt or -1e9) < 0.5 then return end
    ST.yawSet, ST.yawSetAt = yaw, tn
    setYaw(pup, yaw)
end
local function drivePuppet(pup, pos, vel, yaw)
    local cur = try("pup loc", function() return pup:K2_GetActorLocation() end)
    if not cur then return end
    if TRAINCTX and TRAINCTX.stay() and not (PEER and PEER.on) then     -- §456 木桩只在第 1 回合倒计时归位
        ST.feedLeft, ST.lagSince = 0, nil
        if RMS.pup ~= pathOf(pup) or RMS.cur ~= 1.0 then
            RMS.pup, RMS.cur = pathOf(pup), 1.0
            RMS.set(pup, 1.0)
        end
        setYaw(pup, yaw)
        return 0
    end
    local dx, dy = pos.X - cur.X, pos.Y - cur.Y
    local dist = math.sqrt(dx * dx + dy * dy)
    -- v0.15.0 实测：只把速度写成 1400 没用，移动组件按 MaxWalkSpeed 截断，替身一直落后 7~8 米、刀全打空。
    -- 每个替身第一次驱动时把最大跑速 / 加速度提上去
    local cmv = rawProp(pup, "CharacterMovement")
    if valid(cmv) and ST.speedFor ~= pathOf(pup) then
        ST.speedFor = pathOf(pup)
        local mws, macc = rawProp(cmv, "MaxWalkSpeed"), rawProp(cmv, "MaxAcceleration")
        pcall(function() cmv.MaxWalkSpeed = math.max(tonumber(mws) or 0, CATCHUP_SPEED) end)
        pcall(function() cmv.MaxAcceleration = math.max(tonumber(macc) or 0, 6000.0) end)
        -- 12-27 玩家的网格是 AlwaysTickPose(1)：不在镜头里就不更新骨骼，武器判定停在原地 → 替身在镜头外的刀大半砍不中
        -- （双开、镜头背对着：15 刀中 5；改成 2 = 播动作时照样更新骨骼，和怪一样：11 刀中 8）
        local okB = pcall(function() pup.Mesh.VisibilityBasedAnimTickOption = 2 end)
        if not okB then out("!! 替身在镜头外也更新骨骼：没设上") end
        out("替身移动上限：MaxWalkSpeed %s -> %s，MaxAcceleration %s -> %s", tostring(mws), tostring(rawProp(cmv, "MaxWalkSpeed")),
            tostring(macc), tostring(rawProp(cmv, "MaxAcceleration")))
    end
    -- 落后超过 LAG_DIST 持续 LAG_SEC 秒（被地形卡住、追不上）也直接摆过去
    local attacking = ST.pupAtkAt and now() - ST.pupAtkAt < ATK_HOLD
    RMS.pupObj = pup
    if NPM.on() then                                -- §128.1 全程跟网络位置：动画不带位移，位置由 NPM.frame 每帧放
        if RMS.pup ~= pathOf(pup) or RMS.cur ~= 0.0 then
            RMS.pup, RMS.cur = pathOf(pup), 0.0
            local ok, how = RMS.set(pup, 0.0)      -- §167.9 以前不看返回值，观战那边发现会失败：记一次
            if RMS.logs < RMS.LOG_MAX then RMS.logs = RMS.logs + 1; out("替身全程跟网络位置：根运动关 %s（%s）", ok and "成功" or "失败", tostring(how)) end
        end
        attacking = false                           -- 不再有"出招中不纠正"
    else
        RMS.step(pup, attacking, dist, dx, dy, cmv)     -- §128 出招冲过头就停住前冲
    end
    if dist > LAG_DIST and not attacking then ST.lagSince = ST.lagSince or now() else ST.lagSince = nil end
    local stuck = ST.lagSince and now() - ST.lagSince > LAG_SEC
    -- v0.15.0 用户反馈"旁路过一段时间瞬移一次"：旧版误差超过 400 就直接摆过去。误差主要来自替身自己出招的前冲（根运动）
    -- 和被你砍中时的击退，400 很容易超。改成 900 才瞬移（并记日志），200 以上用更高的追赶速度慢慢追回去
    if attacking and dist > SNAP_DIST and dist <= SNAP_ATK then
        ST.heldSnaps = (ST.heldSnaps or 0) + 1
        if not ST.holdLogAt or now() - ST.holdLogAt > 2.0 then
            ST.holdLogAt = now()
            out("替身出招中，离网络位置 %.0f，先不瞬移（出招后 %.1f 秒内 > %.0f 才瞬移；第 %d 次）", dist, ATK_HOLD, SNAP_ATK, ST.heldSnaps)
        end
    elseif dist > HOV.FAR and PHEAL.young(pup) then
        return dist     -- §162 刚造的替身先在你身边待 WARM 秒，再瞬移到远处
    elseif dist > (attacking and SNAP_ATK or SNAP_DIST) or stuck then
        ST.lagSince = nil
        pcall(function() pup:K2_SetActorLocation({ X = pos.X, Y = pos.Y, Z = pos.Z + 20.0 }, false, {}, true) end)
        setYaw(pup, yaw)
        -- §99 跳到远处：那片地形可能还没加载，先悬空跟着对方的网络位置
        ST.yawSet = yaw; ST.yawSetAt = now()
        if dist > HOV.FAR then HOV.hold(pup, HOV.netPos(), "替身瞬移到远处", now()) end
        ST.snaps = (ST.snaps or 0) + 1
        if not ST.snapLogAt or now() - ST.snapLogAt > 2.0 then
            ST.snapLogAt = now()
            local np, nv = NPM.pos or {}, NPM.vel or {}
            out("替身瞬移校正 #%d：本机位置离网络位置 %.0f（%s）；替身 (%.0f, %.0f) → 目标 (%.0f, %.0f)；包 (%.0f, %.0f) 速度 %.0f 包龄 %.2f 秒；动作 %s",
                ST.snaps, dist,
                stuck and string.format("落后 > %.0f 已 %.0f 秒", LAG_DIST, LAG_SEC)
                or string.format(attacking and "出招中 > %.0f" or "> %.0f", attacking and SNAP_ATK or SNAP_DIST),
                cur.X, cur.Y, pos.X, pos.Y, np.X or 0, np.Y or 0, math.sqrt((nv.X or 0) ^ 2 + (nv.Y or 0) ^ 2),
                NPM.at and (now() - NPM.at) or -1, tostring(montageOf(pup)))
        end
        return dist
    end
    local vx = (vel and vel.X or 0.0) + dx * 3.0
    local vy = (vel and vel.Y or 0.0) + dy * 3.0
    local sp = math.sqrt(vx * vx + vy * vy)
    local cap = dist > 200.0 and CATCHUP_SPEED or MAX_SPEED
    if sp > cap then vx, vy = vx / sp * cap, vy / sp * cap end
    if dist < 12.0 and math.abs(vel and vel.X or 0) + math.abs(vel and vel.Y or 0) < 30.0 then
        vx, vy = 0.0, 0.0
    end
    local cm = rawProp(pup, "CharacterMovement")
    if valid(cm) then
        local vz = 0.0
        pcall(function() vz = cm.Velocity.Z end)
        pcall(function() cm.Velocity = { X = vx, Y = vy, Z = vz } end)
    end

    -- 喂"摇杆"：让移动组件产生加速度，动画蓝图才会播跑步（只写 Velocity 会平移）。
    -- 位置仍由上面的 Velocity 精确控制；输入大小按目标速度 / 跑步速度(JogSpeed=600) 折算
    local sp2 = math.sqrt(vx * vx + vy * vy)
    if sp2 > 30.0 then
        if valid(ST.secondPC) and ST.inputOpenFor ~= pathOf(pup) then
            ST.inputOpenFor = pathOf(pup)
            pcall(function() ST.secondPC:ResetIgnoreMoveInput() end)   -- 旧版本造的替身是关着的
        end
        -- v0.8.2 实测：只在这里（33ms 一次）喂输入，替身跑步"像连点前进一样抖"——
        -- 移动组件每帧都会消耗并清空输入，游戏 60+ 帧时大部分帧没有输入。
        -- 改成把方向交给每帧循环 feedInputEveryFrame 持续喂，这里只更新方向和力度
        ST.feed = { pup = pup, dir = { X = vx / sp2, Y = vy / sp2, Z = 0.0 }, scale = math.min(1.0, sp2 / 600.0) }
        ST.feedLeft = 12      -- 主循环停更 12 帧（约 0.2 秒）后自动松开摇杆
    else
        ST.feedLeft = 0
    end
    if valid(cm) and ST.ticks % 150 == 0 and sp2 > 30.0 then     -- §89 每 1 秒 → 每 5 秒（诊断行）
        local ax, ay, cvx, cvy = 0, 0, 0, 0
        pcall(function() local a = cm:GetCurrentAcceleration(); ax, ay = a.X, a.Y end)
        pcall(function() cvx, cvy = cm.Velocity.X, cm.Velocity.Y end)
        out("替身驱动 | 目标速度 %.0f 实际速度 %.0f 加速度 %.0f 输入 %.2f 每帧喂输入=%s",
            sp2, math.sqrt(cvx * cvx + cvy * cvy), math.sqrt(ax * ax + ay * ay), math.min(1.0, sp2 / 600.0),
            tostring(ST.feedLoop == true))
    end
    setYawIfChanged(pup, yaw)
    return dist
end

local function pupAction(name, how)
    local tn = now()
    ST.lastPupAction = { name = name, at = tn }
    -- §530 这个替身最近放的招（远端招式号）：新版房间挨打方回报 mres= 时写"是对方哪一招"（多人模块 MP.attackerNear / peerLastEv 读）
    if PEER.on and PEER.cur then
        PEER.cur.lastEv = { id = tonumber(tostring(how):match("远端#(%d+)")), name = name, at = tn }
    end
    if CTRD then CTRD.onPuppet(name, how, tn) end        -- §396 红反链：对方红光反击（替身放出来的）
    if SUMMON.armName and SUMMON.armName(name) then
        ST.summonArmAt, ST.summonName = now(), name                     -- §94 / §242 接下来几秒找它的召唤物
        ST.summonArmId = tonumber(tostring(how):match("^远端#(%d+)")) or ST.summonArmId    -- §469 对方这招的招式号（召唤物同步配对用）
    end
    out("替身出招 [%s] %s", how, name)
end

-- ============================================================ 武器同步
-- v0.6.5 探针：当前武器存在 CharacterWeaponsComponent.RuntimeWeaponData（Map，读它有崩溃风险），
-- 两次 F2（斩马刀 / 炽刃）之间可读字段完全没变。所以从技能名推断武器：
--   GA_Hun_<族>_*、GA_<族>_* 里的"族" → 存档/数据表里的武器 ID（catalog.json）
-- 换装用 BP_RenewalPlayer_C:"Add Weapon And SwitchTo"(WeaponID:Name, IsNormalWeapon:Bool, SetArmed:Bool, Index:Int)
local WEAPON_OF_FAMILY = {
    ZhanMa = "ZhanMaBlade",   -- 斩马刀
    ChiRen = "Long",          -- 长形黑伤，淬炼后显示炽刃，ID 不变
    HeiMoShang = "Tang",      -- v0.16.0：黑伤淬炼后显示黑魔伤（12:32 日志 GA_Hun_HeiMoShang_A_C），ID 不变
    Tang = "Tang",            -- §155 没淬炼的黑伤是 GA_Hun_Tang_*（11-08 新档：认不出"玩家1 当前武器"，状态包 w= 一直空）
    Double = "Double",        -- v0.16.0：绝影（双刃），12:45 日志 GA_Hun_Double_AA_C / GA_Hun_Double_SWT_C
}
-- 不收 "Long"：GA_Hun_Long_Stance_C（格挡架势）拿斩马刀时也会用，不代表武器

-- 录制/观察到的技能 → 武器 ID。只认三类：普攻连段 GA_Hun_<族>_A.../B...、
-- 切武器 GA_Hun_<族>_SWT_C（实测切到哪把就激活哪把的 SWT）、武器被动 GA_Hun_<族>_Passive_C
local function weaponOfAbility(abilityName)
    local fam, rest = abilityName:match("^GA_Hun_(%w+)_(.+)_C$")
    if not fam or not WEAPON_OF_FAMILY[fam] then return nil end
    if rest:match("^[AB]") or rest == "SWT" or rest == "Passive" then return WEAPON_OF_FAMILY[fam] end
    return nil
end

-- ============================================================ 配装同步 + 替身换装 + 天赋 / 饰品被动同步（→ base_loadout.lua）
LO = BASEPARTS.load("loadout", { ST = ST, NET = NET, MATCH = MATCH, ROOT = ROOT, NET_DIR = NET_DIR, G = G,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end, activeAbilities = function(...) return activeAbilities(...) end, attrOf = function(...) return attrOf(...) end })

-- ============================================================ 斩马刀吸血补偿（v0.17.7）
-- 亡命斩马刀的吸血"对人偶、金身、幻体无效"，打替身不回血（§21.7）。16:00 单机打怪实测（HANDOVER §37）：
-- 轻击一路（切刀斩 SWT、A / AA / AAA / AAAA）命中回血合计 453.7 / 伤害 10734.3 ≈ 4.2%（分两跳，约 4:1，隔 0.5 秒）；
-- 杀气重击一路（B、AB）不回血。所以对方回报"我的斩马刀轻击命中 X"时，模组给自己回 ZM_HEAL × X
-- §231.1 用户 11-11 定：PvP 里改成伤害的 10%（原按打怪实测 4.2%）
LO.ZM_HEAL = 0.10
LO.ZM_REAL = 0.15       -- §483 斩马刀被动 LightAttackLifeStealToRealHealthMultiplier：回血事件数值 × 这个 = 真血量
-- v0.17.11：名单改按游戏数据：带 Ability.Property.Weapon.ZhanMa.Lifesteal.LightAttack 标签的 13 个技能（IoStore 扫出来的，
-- 和 16:00 实测一致；比旧规则多了 SA 闪身夺血 / PerfectDodge 完美闪避反击 / Air_A_Draw）
LO.ZM_LIFESTEAL = {}
for _, s in ipairs({ "A", "AA", "AAA", "AAAA", "A_Dash", "A_DashDraw", "A_Draw", "A_Snap", "Air_A", "Air_A_Draw",
                     "PerfectDodge", "SA", "SWT",
                     -- §481 用户 11-30 定：大招 C（狂乱连斩，原版"命中压制吸血"，子弹带 Bullet.Tag.Ability.ZhanMa.Lifesteal.CA）也按同一倍率补；
                     -- 抓住后游戏放的后续技能 C_GEd（活人）/ C_GEd_NonMeat（人偶，BD_Hun_ZhanMa_C_01 的 BP_BulletEvent_Grab）一起算
                     "C", "C_GEd", "C_GEd_NonMeat" }) do LO.ZM_LIFESTEAL["GA_Hun_ZhanMa_" .. s .. "_C"] = true end
function LO.isZmLight(n)
    return LO.ZM_LIFESTEAL[n] == true
end

-- ============================================================ 受击动作同步（v0.17.11 → v0.18.3 改法）
-- 以前对方判"中招"时替身固定播中等受击（hitNameFor 左右交替），击倒 / 击飞 / 重击都看不出来。
-- v0.17.11 试过 HitreactComponent:ChangeHitState（Phantom Pact 的做法）：17:21 实测只改了状态、不播动作，
-- 替身还一直停在 Normal.Heavy，出招被挡（17:13 那轮大量 返回=false）；PlayHitreactToAvatar 用玩家当攻击来源直接把游戏弄崩了
-- （17:23:27 dump）。现在照破防同步的做法：挨打方把自己**正在播的受击动作名**发过来，攻击方用 playNamed 在替身上播同一个
-- 11.24 悬浮盾：本地 AI 被我的招真正击飞 / 打倒（本机游戏给替身播的）时，判定回来不再拿普通受击盖掉，照原版倒地起身。
-- 以前盖成 Hit_Middle 后 AI 一直站着，悬浮盾第二下（Final）就能再中；真人被击飞起身时会闪掉这一下，在线只中一下（11.23 双开实测）
-- 11.24 木桩复测（d98ca703）：木桩在挡，第一下是破防 AM_Hun_Break_H_F → 破防挣脱 MoTian_Dodge_B_BanBen2（§356 同一组），
-- 也被盖成 Hit_Middle、站着吃了 Final。破防 / 破防挣脱同样是本机游戏自己的反应，一并不盖
-- §428 11-24 名字带受击关键字、其实是出招的动作：虎炮出手 AM_Hun_TigerCannon_Launch_*（游龙头水炮同名）、万钧 AM_Hun_WanJun_Hit_Montage。
-- 以前发送方出手就发 hr=，收方"对方被打断：替身停招"→ 虎炮不蓄力那一炮偶尔没判定（11-24 14:37:31 远端#968 落空）
-- §470 11-29 血滴子勾中后的后续 Hun_ShaChi_XueDiZi_Skill_01_A1/B/C_Hit_Montage、妖锯 AAAA_Hit / SB_Hit 也是出招：
-- 以前发送方发 hr=、收方"对方被打断"停替身的招，AAA 第三下 8/15 次一个判定都不出
LO.NOT_HIT = { "Cannon_Launch", "WanJun_Hit_Montage", "Hun_ShaChi_XueDiZi_", "JigSsaw_AAAA_Hit", "Jigsaw_SB_Hit" }
function LO.notHit(m)
    for _, k in ipairs(LO.NOT_HIT) do if m:find(k, 1, true) then return true end end
    return false
end

function LO.isKnockMontage(m)
    if not m or m == "" or LO.notHit(m) then return false end
    for _, k in ipairs({ "Launch", "Lying", "GetUp", "Getup", "Knock", "Break", "MoTian_Dodge" }) do
        if m:find(k, 1, true) then return true end
    end
    return false
end

function LO.isHitMontage(m)
    if not m or m == "" or LO.notHit(m) then return false end
    for _, k in ipairs({ "_Hit_", "Knock", "Launch", "Lying", "GetUp", "Getup", "Hitreact" }) do   -- §143 马车撞飞后起身是 AM_Hun_Unarmed_Getup_F
        if m:find(k, 1, true) then return true end
    end
    return false
end

-- §111 技能里面按键换的动作：紫冥剑按住重击召唤（GA_Hun_ZiMingJian_New_DB_C）按住时每按一下召唤一件武器，
-- Summon_Loop → Summon_JinGua_03 / Summon_Gun_03 / Summon_TieChi_04 … → Summon_End 都在同一个技能里，没有新的 ev=；
-- 替身没人按键，只播 Start 就收招。起手 Start 是替身放技能自己播的，不发
function LO.isSubMontage(m)
    return m ~= nil and m:find("Hun_ZiMing_Summon_", 1, true) == 1 and not m:find("_Start", 1, true)
end

-- §103 喝药动作：AM_Hun_Medicine_LongBlade / _TangBlade / _DoubleBlade……（按手上武器不同，2026-11-05 日志里见过这三个）
-- §265 还有翻滚中喝药 AM_Hun_Tang_Roll_B_Medicine（11-12 玩家日志 18:31:01：武林盟主禁用血瓶，这个没拦住，一口 +1078）。
-- 游戏包里玩家的喝药动作一共 7 个：AM_Hun_Medicine_{Common,DoubleBlade,LongBlade,SnakeDual,TangBlade,Unarmed} + AM_Hun_Tang_Roll_B_Medicine，
-- 所以改成 AM_Hun_ 开头、名字里带 Medicine 都算
function LO.isMedMontage(m)
    return m ~= nil and m:find("AM_Hun_", 1, true) == 1 and m:find("Medicine", 8, true) ~= nil
end

-- §436 场景互动动作（爬墙 / 翻越 / 爬梯 / 贴墙跑 / 跨栏…）。11-24 庞镇观战：对方爬墙，替身只跟着位置挪、没有动作 ——
-- 状态包只发受击 / 喝药 / 闪避 / 技能内动作，这类动作从没发过。资产（utoc 索引）：Hun/Animation/Interface/Wall_Run/UpRunning
-- Hun_Wall_Run_Up_{Low,Middle,High}_{Run,Idle}Start(_Mantle)_Montage、Traversal/Mantle/Hun_Traversal_Mantle_Stand_Lfoot_Montage、
-- SpecialMove/ClimbLadder AM_Hun_Climb_*（+ AM_Hun_Trigger_Ladder）、WallRun Hun_Unarmed_WallRun_*、SideRunning Hun_Unarmed_LedgeRun*、
-- CrossObstacle Hun_CrossOver_*、DownSliding Hun_Unarmed_SlowFall_*、CloudStep、RopeSwing、AdvancedSpecialMove M_Neutral_Traversal_*
-- （同一目录里的 Hun_TangBlade_Att_N_D02 是攻击、Hun_GASP_Run_Stop 是普通急停，名字不带下面的词，不会算进来）
LO.TRV_KEYS = { "Wall_Run", "WallRun", "Traversal", "AM_Hun_Climb", "Trigger_Ladder", "LedgeRun", "CrossOver", "CloudStep",
                "SlowFall", "RopeSwing", "Mantle" }
-- §436.1 11-24 17:51 双开复测：爬墙在观战那边还是不对。日志：房主 17:51:52 播 Hun_Wall_Run_Up_Middle_RunStart_Montage、
-- 17:51:53 才看到技能 GA_SpecialMove_UpRunning_C；收方 :52 照播了动作，:53 又把这个技能当招式让替身放 →"给技能：找不到类"、
-- 返回=false（放招前那套停招 / 换动作把刚播的爬墙动作打断）。资产：GA_SpecialMove_UpRunning(_Base / _Young) 自己播
-- Hun_Wall_Run_Up_{Low,Middle,Height}_RunStart / Hun_CrossOver_02（Run_Low / Run_Middle / Run_Height 三档），整段爬墙就是这个动作。
-- 所以：GA_SpecialMove_* 不当招式发（替身放不出，也不该放）；这类技能挂着时播的动作一律算场景动作（名单外的也发）
-- 12-27 双开：戴着狮头站在木桩上（GA_StandingOnPole）也走这条——不当招式放，替身悬空贴着对方，不然在桩边滑下去、被桩子挡在外面。处决小狮子（GA_Hun_BEx_HouHouHou）也是：替身真放会在这台又立一组桩，还悬在半空
function LO.isSpecialMove(n) return type(n) == "string" and (n:find("GA_SpecialMove_", 1, true) ~= nil or n:find("GA_StandingOnPole", 1, true) ~= nil or n:find("GA_Hun_BEx_HouHouHou", 1, true) ~= nil) end
function LO.specialMoveOn(act)
    if type(act) ~= "table" then return false end
    for n in pairs(act) do if LO.isSpecialMove(n) then return true end end
    return false
end
function LO.isTraversalMontage(m)
    if type(m) ~= "string" or m == "" or m == "-" then return false end
    for _, k in ipairs(LO.TRV_KEYS) do if m:find(k, 1, true) then return true end end
    return false
end

function LO.zmHeal(p1, atkId, dmg)
    if PEER.on then return end          -- §223 观战：吸血是对战双方自己的事
    local n = NET.evName and NET.evName[atkId]
    if not (n and dmg and dmg > 0 and LO.isZmLight(n)) then return end
    LO.zmHealApply(p1, n, dmg)
end
-- §530 真正回血那半（旧版 1v1 / 本地 AI 从上面进；新版房间对方回报 mres= zl 从 MRES.apply 进，名字 n 只用来写日志）
function LO.zmHealApply(p1, n, dmg)
    if not (dmg and dmg > 0) then return end
    local hp, hm = hpOf(p1), attrOf(p1, "Health_Max")
    if not (hp and hm and hp > 0) then return end
    -- §483 先走游戏自己的回血事件（原版吸血血珠飞到身上时发的那个）：被动有虚血先补虚血、没有补真血量，血条自己刷新。
    -- 真血量那份 = 数值 × LightAttackLifeStealToRealHealthMultiplier（0.15，12-01 实测 100→+15 / 200→+30），
    -- 所以发 伤害 × ZM_HEAL ÷ 0.15，没虚血时真血量照旧回伤害的 ZM_HEAL；满血也发（可能有虚血要补）。发不出去退回下面直接加血
    local mag = dmg * LO.ZM_HEAL / LO.ZM_REAL
    if LO.regenEvent and mag > 0.5 then
        local okE, sent, err = pcall(LO.regenEvent, p1, mag)
        if okE and sent then
            if LO.zmWay ~= "事件" then LO.zmWay = "事件"; out("斩马刀吸血补偿：走游戏回血事件 GameplayEvent.Ability.ZhanMa.RegenHealth（先补虚血）") end
            out("  斩马刀吸血补偿（%s 命中 -%.0f）：回血事件 %.0f（没虚血时真血量 +%.1f）", n, dmg, mag, mag * LO.ZM_REAL)
            return
        end
        LO.zmEvtErr = (LO.zmEvtErr or 0) + 1
        if LO.zmEvtErr <= 3 then out("!! 斩马刀吸血补偿：回血事件发不出去（%s），退回直接加血", tostring(okE and err or sent)) end
    end
    local heal = math.min(dmg * LO.ZM_HEAL, hm - hp)
    if heal <= 0.5 then return end
    -- §231 直接写 Health 血条不刷新（用户 11-11）：先走游戏的改属性函数（GE_MA_Health_1_Override，§212 实测可用，ASC 广播 → HUD 刷新），
    -- 不行再直接写；换路时记一行
    local ok, msg = false, "没有 attrModSet"
    if G.attrModSet then
        local okC, r1, r2 = pcall(G.attrModSet, p1, "Health", hp + heal)
        if okC then ok, msg = r1, r2 else msg = tostring(r1) end
    end
    if not ok then setAttr(p1, "Health", hp + heal) end
    local way = ok and "改属性函数" or "直接写"
    if LO.zmWay ~= way then LO.zmWay = way; out("斩马刀吸血补偿：改血走%s（%s）", way, tostring(msg)) end
    out("  斩马刀吸血补偿（%s 命中 -%.0f）：+%.1f", n, dmg, heal)
end

-- ============================================================ debuff 图标排查（v0.17.6，排查用，绑 F12）
-- 用户反馈：给对方上 debuff，自己界面上也显示图标，效果似乎没落到自己身上。猜测：替身是玩家同类角色，
-- 自己也带一个 BP_UIGameplayLogicComponent（§28），它把替身身上的状态推到了唯一的 HUD 上。
-- 每按一次走一步：1 给替身上中毒  2 停用替身的 UI 逻辑组件  3 给替身上点燃（对照）
LO.DEBUFF = { "/PBZCombatAsset/Prototypes/GameplayEffects/Inflictions/GE_Poison_Phase1.GE_Poison_Phase1_C",
              "/PBZCombatAsset/Prototypes/GameplayEffects/Inflictions/GE_Ignite.GE_Ignite_C" }

function LO.debuffTest()
    local pup = ST.secondPawn
    if not valid(pup) then out("!! 先按 F12 造替身（或连上对手）"); return end
    LO.dbStep = (LO.dbStep or 0) % 3 + 1
    if LO.dbStep == 1 then
        out("== debuff 排查 1/3：给替身上中毒 ==")
        LO.applyGE(pup, LO.DEBUFF[1], "替身中毒")
    elseif LO.dbStep == 2 then
        local c = LO.uiCompOf(pup)
        out("== debuff 排查 2/3：停用替身的 UI 逻辑组件（%s）==", c and pathOf(c) or "没找到")
        if c then
            local okD = pcall(function() c:Deactivate() end)
            local okT = pcall(function() c:SetComponentTickEnabled(false) end)
            out("  Deactivate %s，关 Tick %s", okD and "成功" or "失败", okT and "成功" or "失败")
        end
    else
        out("== debuff 排查 3/3：给替身上点燃（对照）==")
        LO.applyGE(pup, LO.DEBUFF[2], "替身点燃")
    end
end

-- ============================================================ M1：录制 / 回放
local RECM = BASEPARTS.load("replay", {
    ST = ST, NET = NET, MATCH = MATCH, REC = REC, REP = REP, LO = LO, G = G,
    NET_DIR = NET_DIR, REC_DIR = REC_DIR, REPLAY_DIST = REPLAY_DIST,
    pupAction = pupAction, weaponOfAbility = weaponOfAbility,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end,
    fileWrite = function(...) return fileWrite(...) end,
    drivePuppet = function(...) return drivePuppet(...) end,
    activeAbilities = function(...) return activeAbilities(...) end,
    montageOf = function(...) return montageOf(...) end,
    attrOf = function(...) return attrOf(...) end,
})

-- ============================================================ §242 等前摇再补放一次
-- 有些招要在"前置动作 / 空中状态"出现之后才放得出（蛇双 R 要短剑先投出去 = Thrown 标签、空中招要真的离地、
-- 冲刺版切刀斩要冲刺技能还在放）。以前是"先放前置，紧接着 fire 目标招"，同一帧前置还没生效 → 还是 false。
-- 这里把目标招排到 0.15–0.25 秒后再走一次 activateOnPuppet（前置动作已经生效）。每次最多排一次：
-- 重试时 how 带"等前摇"，各个前置分支看到它就不再排。全局表（主代码块 local 已满）
-- §245：可带 opt = { cond = 函数, tries = 次数, gap = 秒 }。cond 不看真就不 fire，隔 gap 秒再等一次（最多 tries 次），
-- 用来看"投出去的短剑 Thrown 标签到没到 / 空中 CanAirSnap 到没到 / Snap 的距离够没够"，比固定 0.2 秒可靠。
PRETRY = { q = {}, DELAY = 0.18, LOGS = 30, logs = 0, MAX = 8 }
PRETRY.OFF = (NET_DIR or "net") .. "/pretry_off.txt"
function PRETRY.off()
    local f = io.open(PRETRY.OFF, "r")
    if f then f:close(); return true end
    return false
end
function PRETRY.push(pup, n, sub, how, delay, why, opt)
    if PRETRY.off() then return false end
    if #PRETRY.q >= PRETRY.MAX then table.remove(PRETRY.q, 1) end
    opt = opt or {}
    PRETRY.q[#PRETRY.q + 1] = { pup = pup, n = n, sub = sub, how = how, at = now() + (delay or PRETRY.DELAY),
        why = why or "-", cond = opt.cond, left = math.max(1, tonumber(opt.tries) or 1),
        gap = tonumber(opt.gap) or tonumber(delay) or PRETRY.DELAY }
    return true
end
function PRETRY.waiting(r)
    if not r.cond then return false end
    local ok, yes = pcall(r.cond)
    return ok and yes == true
end
function PRETRY.step(tn)
    if #PRETRY.q == 0 then return end
    local keep = {}
    for _, r in ipairs(PRETRY.q) do
        if tn < r.at then keep[#keep + 1] = r
        elseif valid(r.pup) then
            if r.cond and not PRETRY.waiting(r) and r.left > 1 then
                -- §245 前置条件还没到（Thrown / 空中 / 距离）：不 fire，再等一次
                r.left, r.at = r.left - 1, tn + r.gap
                keep[#keep + 1] = r
                if PRETRY.logs < PRETRY.LOGS then
                    PRETRY.logs = PRETRY.logs + 1
                    out("  §245 等前摇 %s（%s）：条件还没到，再等 %.2f 秒（还剩 %d 次）", r.n, r.why, r.gap, r.left)
                end
            else
                local ok = RECM.activateOnPuppet(r.pup, r.n, r.sub, (r.how or "") .. " 等前摇")
                if PRETRY.logs < PRETRY.LOGS then
                    PRETRY.logs = PRETRY.logs + 1
                    out("  §242 等前摇再放 %s（%s）：%s", r.n, r.why, ok and "放出来了" or "还是放不出")
                end
            end
        end
    end
    PRETRY.q = keep
end

-- 主脚本之后会把下面这些换成计时包装（PROF.wrap），换完同步过来，段里自己调用时也走包装（和搬出来之前一样）
PARTSYNC = PARTSYNC or {}; PARTSYNC["base_puppet"] = function(k, v) if k == "fileWrite" then fileWrite = v elseif k == "drivePuppet" then drivePuppet = v end end
return FN, fileWrite, fileReadKV, watchActor, hpTraceStep, drivePuppet, pupAction, weaponOfAbility, RECM
end
