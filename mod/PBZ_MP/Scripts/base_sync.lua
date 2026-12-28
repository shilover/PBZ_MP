-- base_sync.lua —— 从 main.lua 原样搬出来的一段：§108 血瓶 / 延迟 / §100 / 大招资源诊断 / 蓄力 / 空中 / 武器平衡规则 / 发包收包（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local VERSION, ROOT, NET_DIR, REC_DIR, F_LOCAL, F_REMOTE, ST, NET = P__.VERSION, P__.ROOT, P__.NET_DIR, P__.REC_DIR, P__.F_LOCAL, P__.F_REMOTE, P__.ST, P__.NET
local MATCH, REP, out, G, full, pathOf, valid, try = P__.MATCH, P__.REP, P__.out, P__.G, P__.full, P__.pathOf, P__.valid, P__.try
local rawProp, sameObj, getP1, puppet, now, attrOf, hpOf, setAttr = P__.rawProp, P__.sameObj, P__.getP1, P__.puppet, P__.now, P__.attrOf, P__.hpOf, P__.setAttr
local montageOf, montageByName, activeAbilities, equipWeapon, mapName, cutMontage, lockingTarget, FN = P__.montageOf, P__.montageByName, P__.activeAbilities, P__.equipWeapon, P__.mapName, P__.cutMontage, P__.lockingTarget, P__.FN
local fileWrite, fileReadKV, RECM, EV_KEEP, JUDGE_WIN, RES_NAME, isAttackAbility, playNamed = P__.fileWrite, P__.fileReadKV, P__.RECM, P__.EV_KEEP, P__.JUDGE_WIN, P__.RES_NAME, P__.isAttackAbility, P__.playNamed
local puppetAttacking, addResult, openJudge, applyRemoteResult = P__.puppetAttacking, P__.addResult, P__.openJudge, P__.applyRemoteResult
-- ============================================================ §108 房间设置"血瓶：关"时交手中不能喝药
-- 喝药 = 本机玩家开始播 AM_Hun_Medicine_*（§103 同一个判断）；喝药技能 GA_Medicine_* 不在发包看的技能里。回血是开始喝后
-- 约 1 秒内分几跳到（2026-11-05 22:44:50 日志：+15 / +46 交替），可能在我们看到动作前就到了一跳。所以关的时候：
--   ① 动作一出现就停掉、取消喝药技能（名字 ^GA_Medicine_ 且不是 Passive）；② HOLD 秒内血量只许降不许升（升了写回去）；
--   ③ 不发 med=（对方替身不播喝药）。代价：药瓶次数可能已经扣了；HOLD 秒内别的回血（斩马刀吸血补偿等）也被压住
NOMED = { HOLD = 6.0, untilT = nil, cap = nil, n = 0 }
function NOMED.active() return NET.fighting() and not NET.flagNow("med") end
function NOMED.isDrink(name) return name:match("^GA_Medicine_") ~= nil and not name:find("Passive", 1, true) end
-- netSend 看到我开始播喝药动作时调：拦了返回 true（调用方不发 med=）
function NOMED.block(p1, hm, tn)
    if not NOMED.active() then return false end
    local cut = cutMontage(p1)
    local gone = G.cancelAbilities(p1, NOMED.isDrink)
    -- §265 翻滚喝药是动作一出来同一帧就回一大口（+1078）：看到动作时血已经涨了。上一次发包时的血量（0.5 秒内）比现在低 → 压回那个数
    local h, back = hpOf(p1), nil
    if h and NOMED.prevHp and NOMED.prevT and tn - NOMED.prevT <= 0.5 and h > NOMED.prevHp + 0.5 then
        back = NOMED.prevHp
        setAttr(p1, "Health", back)
    end
    NOMED.untilT, NOMED.cap = tn + NOMED.HOLD, back or h
    NOMED.n = NOMED.n + 1
    out("血瓶已禁用：%s → 动作%s，%s，%d 秒内不回血（第 %d 次）%s", hm, cut and "已停" or "没停到",
        #gone > 0 and ("已取消 " .. table.concat(gone, ",")) or "没取消到喝药技能", NOMED.HOLD, NOMED.n,
        back and string.format("；看到动作前已经回了 %.0f，压回 %.0f", h - back, back) or "")
    return true
end
-- 每次发包：HOLD 秒内血量升了就写回上限（降了就跟着降）；§265 交手中最后记下这次（压过之后）的血量，给下一次 NOMED.block 用
function NOMED.frame(p1, tn)
    NOMED.capStep(p1, tn)
    if NET.fighting() then NOMED.prevHp, NOMED.prevT = hpOf(p1), tn else NOMED.prevHp, NOMED.prevT = nil, nil end
end
function NOMED.capStep(p1, tn)
    if not NOMED.untilT then return end
    if tn >= NOMED.untilT or not NET.fighting() then NOMED.untilT, NOMED.cap = nil, nil; return end
    local h = hpOf(p1)
    if not (h and NOMED.cap) then NOMED.cap = h; return end
    if h > NOMED.cap + 0.5 then
        setAttr(p1, "Health", NOMED.cap)
        out("血瓶已禁用：血量 %.0f → %.0f（压回）", h, NOMED.cap)
    else
        NOMED.cap = h
    end
end

-- 每 10 秒统计里的一行
function PRED.report()
    local s = PRED.st
    if s.contact == 0 then return end
    local b = PRED.b or { g = PRED.PRIOR.g, n = PRED.PRIOR.n }
    out("      预测：碰到 %d 次（替身忙 %d），先到结果 %d，先播格挡 %d / 留受击 %d / 猜落空 %d / 等结果 %d；猜对 %d 猜错 %d（纠正 %d，落空收掉 %d，没等到结果 %d）；"
        .. "防住率 格挡中 %.0f%% / 没格挡 %.0f%%", s.contact, s.busy, s.prior or 0, s.preDef, s.preHit, s.preMiss or 0, s.wait, s.right, s.wrong, s.fix, s.undo,
        s.nores, PRED.prob(true) * 100, PRED.prob(false) * 100)
end

-- ============================================================ v0.27.0 延迟：测量 / 外推 / 追帧（docs/LATENCY_DESIGN.md）
-- A 测量：状态包加 ts=<我的毫秒>、tse=<对方最近一包的 ts>:<我收到它之后又过了多少毫秒>，NTP 式四个时间戳算往返和时钟差。
--   在 Lua 层算，两边的驱动节拍和文件邮箱都算在里面；不依赖两台电脑的系统时钟。旧版对方不发 ts = 不知道包龄，B / C 都不做
-- B 外推：替身追 对方位置 + 速度 × 包龄（最多 EXTRA_MAX 秒）；出招 / 受击 / 急转时不外推
-- C 追帧：替身放出对方的攻击后，蒙太奇往后跳"这招晚到了多久"（最多 SKIP_MAX），但防守方看到的前摇不少于
--   max(WINDUP_FLOOR, 前摇 × WINDUP_KEEP)；不知道前摇的招不跳。
--   前摇（v0.27.0 第二版，§78.2）：实战里学——替身的招在我这边打中我 / 被我格挡的那一刻，它的蒙太奇播到第几秒，就是这招的前摇
--   （多段招、闪掉第一段会偏大，所以取最小值，攒够 LEARN_MIN 次才用），存进 rec\windup.txt 下次接着用。
--   手填的 LAT.WINDUP 优先；还没学够时再试读蒙太奇的通知（第一次实机全是空的，留着当诊断）
-- 全局（不是 local）：主代码块的 local 已满 200 个
-- F3c-3（docs/FORNET_SPLIT.md）：LAT 的 A 测量 / B 外推（ms / reset / wire / onPacket / age / rttMs / extrapolate，不认识游戏）在 fornet_net.lua；
-- C 追帧 / 前摇学习（蒙太奇、判定、招式）是影之刃零的，留在这里，往同一张表上补字段和函数
FNET = (function()     -- fornet 网络封装模块（全局：主块 local 已满）；REL 在它里面，可靠事件通道那段取别名
    local ok, mk = pcall(require, "fornet_net")
    if ok and FORNET and FORNET.adopt then mk = FORNET.adopt("fornet_net", mk) end     -- F6：实例登记到宿主（FORNET.mods）
    if not ok then ok, mk = pcall(dofile, ROOT .. "/Scripts/fornet_net.lua") end
    if not (ok and type(mk) == "function") then error("fornet_net.lua 加载失败：" .. tostring(mk)) end
    return mk({ out = out, NET_DIR = NET_DIR, fileWrite = fileWrite, fileReadKV = fileReadKV,
        profile = function(label, started) if NET.pt then NET.pt(label, started) end end })
end)()
LAT = FNET.LAT
-- 12-27 多人房每个替身各有一份延迟记录（PEER 换的是全局名字 LAT），fornet 那边的函数按这个取"现在这份"。以前一律写公共那份，
-- 替身自己那份停在它生成的那一刻 → 包龄越算越大 → NPM.frame 当包早就过期、整局不跟：替身一出招就滑走两三米
function LAT.cur() return LAT end
LAT.SKIP_MAX, LAT.SKIP_MIN, LAT.WINDUP_FLOOR, LAT.WINDUP_KEEP, LAT.SKIP_WAIT, LAT.NOTE_LOGS = 0.10, 0.03, 0.25, 0.6, 0.25, 10
LAT.LEARN_MIN, LAT.LEARN_LO, LAT.LEARN_HI, LAT.SAVE_EVERY, LAT.LEARN_LOGS = 2, 0.08, 2.0, 60, 60     -- §84 学到的前摇 10 → 60 秒落一次盘
-- 通知状态类名里带这些（不分大小写）算攻击判定窗口；带 BAD 里的不算
LAT.HINTS = { "attack", "damage", "hitbox", "hitcheck", "trace", "collision", "weaponhit", "hurt" }
LAT.BAD = { "react", "cancel", "input", "combo", "buffer", "sound", "fx", "camera" }
LAT.WINDUP = {}      -- 手填：蒙太奇短名 → 前摇秒数（优先于学到的）
LAT.learned = {}     -- 学到的：蒙太奇短名 → { min = 秒, n = 次数 }
LAT.byId = {}        -- 远端招式号 → 替身为它播的蒙太奇名（判定结果回来时对得上才学）
LAT.notified = {}    -- 蒙太奇短名 → 从通知读到的前摇；false = 读过没找到
LAT.loaded, LAT.dirty, LAT.savedAt, LAT.learnLogs = false, false, -100, 0
LAT.pend, LAT.notes = nil, 0
LAT.SKIP_VERIFY, LAT.verify, LAT.badSkip = 0.3, nil, {}     -- §536
LAT.activeMontage = G.activeMontage or function() return nil end
LAT.setPos = G.montageSetPos or function() return false end
LAT.notifies = G.montageNotifies or function() return nil end


-- 这一帧替身追的目标位置。返回 位置, 不外推的原因（外推了 = nil）
function LAT.target(tn)
    local pos = NET.pos
    if ST.pupAtkAt and tn - ST.pupAtkAt < LAT.EXTRA_ATK then return pos, "出招" end
    if NET.lastHrAt and tn - NET.lastHrAt < LAT.EXTRA_HIT then return pos, "受击" end
    if NET.turnAt and tn - NET.turnAt < LAT.EXTRA_TURN then return pos, "急转" end
    if NET.stopAt and tn - NET.stopAt < LAT.EXTRA_TURN then return pos, "急停" end     -- §436.2
    local age = LAT.age(LAT.peerTs, tn)
    if not age then return pos, "没有时间戳" end
    LAT.st.extra = LAT.st.extra + 1
    return LAT.extrapolate(pos, NET.vel, age), nil
end

-- 收到新速度：和上一包方向相反（夹角 > 90°，两次都在跑）= 急转，EXTRA_TURN 秒内不外推
function LAT.onVel(old, new, tn)
    if not (old and new) then return end
    local s1, s2 = math.sqrt(old.X ^ 2 + old.Y ^ 2), math.sqrt(new.X ^ 2 + new.Y ^ 2)
    if s1 > 100 and s2 > 100 and old.X * new.X + old.Y * new.Y < 0 then NET.turnAt = tn end
    -- §436.2 急停：速度一包里掉到原来的 STOP_RATIO 以下（松开摇杆 / 撞墙）= 对方停了，EXTRA_TURN 秒内不外推（不然按停之前的速度往前推，
    -- 替身冲出去再被拉回来）；停着的时候（新速度很小）也一直算
    if (s1 > 150 and s2 < s1 * LAT.STOP_RATIO) or (s2 < 30 and s1 >= 30) then NET.stopAt = tn end
end
LAT.STOP_RATIO = 0.4

-- C：这招最多能跳多少秒（纯函数）。age = 晚到的秒数，windup = 前摇秒数（不知道 = nil）。返回 秒数（0 = 不跳）, 原因
function LAT.skipFor(age, windup)
    if not age then return 0, "没有时间戳" end
    if not windup then return 0, "不知道前摇" end
    local keep = math.max(LAT.WINDUP_FLOOR, windup * LAT.WINDUP_KEEP)
    local s = math.min(age, LAT.SKIP_MAX, windup - keep)
    if s < LAT.SKIP_MIN then return 0, age < LAT.SKIP_MIN and "晚得不多" or "前摇太短" end
    return s, nil
end

-- 通知状态类名像不像攻击判定窗口
function LAT.isHitWindow(cls)
    local c = (cls or ""):lower()
    for _, b in ipairs(LAT.BAD) do if c:find(b, 1, true) then return false end end
    for _, h in ipairs(LAT.HINTS) do if c:find(h, 1, true) then return true end end
    return false
end

-- 替身正在播的蒙太奇的前摇（秒）：手填 > 学够了的 > 通知里读到的；都没有 = nil
function LAT.windupOf(pup, name)
    LAT.load()
    if LAT.WINDUP[name] then return LAT.WINDUP[name] end
    local l = LAT.learned[name]
    if l and l.n >= LAT.LEARN_MIN then return l.min end
    local w = LAT.notified[name]
    if w ~= nil then return w or nil end
    local list, _, diag = LAT.notifies(pup)
    w = false
    local parts = {}
    for _, n in ipairs(list or {}) do
        if n.state and w == false and n.t > 0.05 and LAT.isHitWindow(n.cls) then w = n.t end
        parts[#parts + 1] = string.format("%s%s@%.2f%s", n.state and "" or "·", n.cls, n.t, n.d > 0 and string.format("+%.2f", n.d) or "")
    end
    LAT.notified[name] = w
    if LAT.notes < LAT.NOTE_LOGS then
        LAT.notes = LAT.notes + 1
        out("追帧：%s 通知里的前摇 %s；通知 %s%s；学到 %s", name, w and string.format("%.2f 秒", w) or "没找到",
            list and (#parts > 0 and table.concat(parts, " ") or "（空）") or "（读不到 Notifies）",
            diag and string.format("（数组长度 %s，遍历 %s）", tostring(diag.num), diag.ok and "成功" or "失败") or "",
            l and string.format("%.2f 秒 × %d 次（不够 %d 次）", l.min, l.n, LAT.LEARN_MIN) or "还没有")
    end
    return w or nil
end

-- 学到的前摇存在 rec\windup.txt：一行一个"蒙太奇名 最小秒数 次数"
function LAT.file() return REC_DIR .. "/windup.txt" end

function LAT.load()
    if LAT.loaded then return end
    LAT.loaded = true
    local f = io.open(LAT.file(), "r")
    if not f then return end
    local n = 0
    for line in f:lines() do
        local name, mn, cnt = line:match("^([%w_]+)%s+([%d%.]+)%s+(%d+)")
        if name then LAT.learned[name] = { min = tonumber(mn), n = tonumber(cnt) }; n = n + 1 end
    end
    f:close()
    out("追帧：读入学过的前摇 %d 个（%s）", n, LAT.file())
end

-- tn = nil：不管隔了多久都存（每 10 秒的统计行调）
function LAT.save(tn)
    if not LAT.dirty or (tn and tn - LAT.savedAt < LAT.SAVE_EVERY) then return end
    tn = tn or LAT.savedAt + LAT.SAVE_EVERY
    local names, lines = {}, {}
    for k in pairs(LAT.learned) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do lines[#lines + 1] = string.format("%s %.3f %d", k, LAT.learned[k].min, LAT.learned[k].n) end
    if fileWrite(LAT.file(), table.concat(lines, "\n") .. "\n") then LAT.dirty, LAT.savedAt = false, tn end
end

-- 判定：远端第 id 招在我这边打中我 / 被我格挡了（netJudge 调）。替身还在播这招的蒙太奇 → 现在的位置就是一个前摇样本
function LAT.learnFrom(id, kind, tn)
    local want = LAT.byId[id]
    if not want then return end
    LAT.byId[id] = nil
    local _, _, name, pos = LAT.activeMontage(puppet())
    if name ~= want or not pos then return end
    if pos < LAT.LEARN_LO or pos > LAT.LEARN_HI then return end
    LAT.load()
    local l = LAT.learned[name] or { n = 0 }
    local was = l.min
    l.min, l.n = was and math.min(was, pos) or pos, l.n + 1
    LAT.learned[name], LAT.dirty = l, true
    if LAT.learnLogs < LAT.LEARN_LOGS then
        LAT.learnLogs = LAT.learnLogs + 1
        out("追帧：学前摇 %s（远端#%d %s）蒙太奇在 %.2f 秒 → 最小 %.2f 秒 × %d 次%s", name, id, kind, pos, l.min, l.n,
            l.n == LAT.LEARN_MIN and "，够了，以后追帧" or "")
    end
    LAT.save(tn)
end

-- 替身放出一招之后调（AIR.fire）。before = 放之前替身在播的蒙太奇名
function LAT.afterFire(pup, e, before, tn)
    if not isAttackAbility(e.name) or e.name:find("_Air", 1, true) then return end    -- 空中招有起跳时机，不跳
    local age = e.age and (e.age + (tn - (e.rcv or tn))) or nil
    LAT.verify = nil                         -- §536 新的一招放出来了，上一招不用再盯
    LAT.pend = { pup = pup, name = e.name, id = e.id, age = age, before = before, at = tn }
    LAT.step(tn)
end

-- 每帧：等替身真的开始播这招的蒙太奇了再跳（激活技能和开始播放可能差一帧）
-- §536：放招那一帧（还在 0.00）就改进度，0.18 秒后替身身上的动作没了（12-13 双开 3/3，关掉追帧 0/3）→
--   至少等到下一帧、进度真的往前走了（> 0）才跳；跳完盯 SKIP_VERIFY 秒，动作没了就记下这个蒙太奇以后不跳
function LAT.step(tn)
    LAT.verifyStep(tn)
    local p = LAT.pend
    if not p then return end
    local an, _, name, pos = LAT.activeMontage(p.pup)
    local started = an and pos and tn > p.at and pos > 0 and (name ~= p.before or pos < 0.15)
    if not started then
        if tn - p.at > LAT.SKIP_WAIT then LAT.pend = nil; LAT.noSkip("没等到蒙太奇") end
        return
    end
    LAT.pend = nil
    LAT.byId[p.id], LAT.byId[p.id - 200] = name, nil          -- 判定结果回来时学前摇用
    if name:find("C_Failed", 1, true) or name:find("Unique_Skill", 1, true) then     -- v0.27.1 大招资源诊断
        ULT.watch(p.pup, true, "替身 " .. p.name .. " → " .. name, tn)
    end
    if LAT.badSkip[name] then LAT.noSkip("跳过后动作会没（§536）"); return end
    local s, why = LAT.skipFor(p.age, LAT.windupOf(p.pup, name))
    if s <= 0 then LAT.noSkip(why); return end
    local ok = LAT.setPos(p.pup, pos + s)
    if not ok then LAT.noSkip("Montage_SetPosition 失败"); return end
    LAT.verify = { pup = p.pup, name = name, id = p.id, kind = p.name, at = tn }
    LAT.st.skip, LAT.st.skipMs = LAT.st.skip + 1, LAT.st.skipMs + s * 1000
    if LAT.st.skip <= 20 then
        out("追帧 远端#%d %s：晚了 %.0f ms，%s 从 %.2f 跳到 %.2f", p.id, p.name, (p.age or 0) * 1000, name, pos, pos + s)
    end
end

-- §536：跳完之后几帧还在不在播这个蒙太奇；身上没动作了 = 这次跳把动作弄没了，这个蒙太奇以后不跳（本次启动内）
function LAT.verifyStep(tn)
    local v = LAT.verify
    if not v then return end
    local an, _, name = LAT.activeMontage(v.pup)
    if an and name == v.name then
        if tn - v.at >= LAT.SKIP_VERIFY then LAT.verify = nil end
        return
    end
    LAT.verify = nil
    if an and name then return end          -- 换成了别的动作（下一招 / 受击）= 正常，不算跳坏
    LAT.badSkip[v.name] = true
    LAT.st.badSkip = (LAT.st.badSkip or 0) + 1
    out("!! §536 追帧 远端#%d %s：跳完 %.2f 秒替身动作变成 %s（该是 %s），这个蒙太奇以后不追帧", v.id or 0, tostring(v.kind),
        tn - v.at, tostring(name), v.name)
end

function LAT.noSkip(why)
    LAT.st.noSkip = LAT.st.noSkip + 1
    LAT.st.noWhy[why] = (LAT.st.noWhy[why] or 0) + 1
end

-- 每 10 秒一行统计
function LAT.report()
    if not LAT.peerTs then return end
    local ages = {}
    for _, a in ipairs(LAT.ages) do ages[#ages + 1] = a end
    table.sort(ages)
    local why = {}
    for k, v in pairs(LAT.st.noWhy) do why[#why + 1] = k .. " " .. v end
    table.sort(why)
    local nl, nok = 0, 0
    for _, l in pairs(LAT.learned) do nl = nl + 1; if l.n >= LAT.LEARN_MIN then nok = nok + 1 end end
    LAT.save(nil)
    out("延迟 | 往返 %s ms（最小 %s 最大 %s，%d 样本）时钟差 %s ms | 包龄中位 %s ms | 外推 %d 帧 | 追帧 %d 次 平均 %.0f ms，不追 %d 次%s | 学到前摇 %d 个（够用 %d）",
        tostring(LAT.rtt or "-"), tostring(LAT.rttMin or "-"), tostring(LAT.rttMax or "-"), #LAT.samples,
        LAT.off and string.format("%+.0f", LAT.off) or "-",
        #ages > 0 and string.format("%.0f", ages[math.floor((#ages + 1) / 2)] * 1000) or "-",
        LAT.st.extra, LAT.st.skip, LAT.st.skip > 0 and LAT.st.skipMs / LAT.st.skip or 0, LAT.st.noSkip,
        #why > 0 and ("（" .. table.concat(why, "，") .. "）") or "", nl, nok)
end

-- ============================================================ §100 替身放招成功却没换动作（v0.27.20）（→ base_fixplay.lua）
-- 全局表（最外层 local 已经很多，不再加）
FIXP = BASEPARTS.load("fixplay", {
    NET = NET, RECM = RECM, G = G,
    isAttackAbility = isAttackAbility, playNamed = playNamed,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end,
    activeAbilities = function(...) return activeAbilities(...) end,
})

-- ============================================================ v0.27.1 大招资源诊断（§78.6）
-- 大招（C_C，炽刃 Hun_ZhiRen_Unique_Skill_01）不耗杀气、耗另一种资源；替身用一次就 C_Failed，之后再也放不出。
-- 不知道那个资源叫什么，所以：我放大招 / 我播 C_Failed / 替身放大招或 C_Failed 时，记下全部属性，WAIT 秒后再记一次，
-- 日志写变化了的属性；替身的那条另外写"替身比你低"的属性（缺的资源多半在里面）。全局：主代码块 local 已满。最多 LOGS 条
ULT = { WAIT = 1.5, LOGS = 12, FULL = 2, n = 0, full = 0, pend = {} }
-- §479 同一个技能里能再出一次的影之武装（netSend 里看）：放过 shot（名字里含）之后动作又回到 again = 新的一下，当新的一招发
REFIRE = { GA_YouLongCha_Normal_C = { shot = "YouLongCha_Attack_Shoot", again = "Hun_ShaChi_YouLongCha_Attack_Montage" },
           GA_BrutalAxe_Normal_C = { shot = "BrutalAxe_Release_", again = "ShaChi_BrutalAxe_Charge_Montage" } }

function ULT.snap(actor)
    if not (G.attrAll and actor) then return nil end
    local ok, list, how = pcall(G.attrAll, actor)
    if not ok or not list then return nil end
    local t = {}
    for _, a in ipairs(list) do t[a.name] = a.cur end
    return t, list, how
end

function ULT.watch(actor, isPup, why, tn)
    if ULT.n >= ULT.LOGS then return end
    local s0, list, how = ULT.snap(actor)
    if not s0 then return end
    ULT.n = ULT.n + 1
    ULT.pend[#ULT.pend + 1] = { actor = actor, isPup = isPup, why = why, at = tn, s0 = s0, k = ULT.n }
    if ULT.full < ULT.FULL then
        ULT.full = ULT.full + 1
        local parts = {}
        for _, a in ipairs(list) do parts[#parts + 1] = string.format("%s=%s", a.name, tostring(a.cur)) end
        out("大招诊断 #%d %s：全部属性（%d 个，%s）%s", ULT.n, why, #list, tostring(how), table.concat(parts, " "))
    end
end

-- ---- v0.27.2 大招充能（§78.7）：大招耗 UltimateChargeCount（充能格数，上限 3；UltimateCharge 0–100 攒满一格）。
-- 没充能时按大招，游戏照样激活 C_C 技能、播 C_Failed——以前这也当一招发出去，假对手随机回"中招"，真人对战时对面的替身
-- 若有充能会真放出来。现在：发送方把大招压住，看到 C_Failed 就丢掉，放出来了（动作带 Unique，或压满 HOLD_TICKS 帧没失败）才发；
-- 接收方收到大招 = 对方一定放成功了，激活前把替身的充能补到至少 1 格（替身自己不攒充能，以前用一次就再也放不出）
-- §165.3 大招不全叫 _C_C：黑魔伤 C1、玉双轮 C_Range、乱影 CA / P2_CA（没充能时都播 *_C_Failed，2026-11-08 双开实测）；
-- 绝影空中大招 JueYing_C_Air：替身没充能时返回 true 但不变鸟、什么动作都没有（用户 20:29 实测）
-- §343 痴者残剑 C_ToZui（微醺 → 醉剑）/ C_Zui（醉剑 C）和 C_C 一样是 GA_Hun_Tang_C 的子类（资产 Super，11-16 离线核对；
--   GA_Hun_Tang_C 的子类一共 5 个，另 3 个 C_C 已被 _C_C$ 认出），替身没充能时 ToZui 播 AM_Hun_Tang_C_Failed、进不了醉剑
-- §348 大招的根是 BP_CombatArt_Base（CDO Ultimate Charge Cost = 1）。11-16 离线扫全部 1222 个 GA_Hun_*：它的子类 34 个，
--   只有紫冥剑 CC（BP_CC_Base）/ CCC（BP_CCC_Base）这里认不出 → 替身 0 格充能放出来没动作（"放成功 0.42 秒，替身动作还是 nil"）、
--   假对手和两开都 0 伤害。其余 32 个都已被下面的名字认出（清单见 HANDOVER §348）
ULT.PAT, ULT.HOLD_TICKS, ULT.held, ULT.dropped, ULT.topped =
    { "_C_C$", "_C_Air_C$", "^GA_Hun_HeiMoShang_C1_C$", "^GA_Hun_Jade_C_Range_C$", "^GA_Hun_LuanYing_P?2?_?CA_C$",
      "^GA_Hun_ChiZheCanJian_C_ToZui_C$", "^GA_Hun_ChiZheCanJian_C_Zui_C$", "^GA_Hun_ZiMingJian_New_CCC?_C$" }, 3, {}, 0, 0

function ULT.isUlt(n)
    for _, p in ipairs(ULT.PAT) do if n:find(p) then return true end end
    return false
end

-- 发一个出招事件（以前写在 netSend 里）
function ULT.emit(n, tn, ts)
    NET.evId = NET.evId + 1
    NET.events[#NET.events + 1] = { id = NET.evId, name = n, at = tn, ts = ts }
    NET.evName = NET.evName or {}                   -- v0.17.7 招式号 → 技能名（斩马刀吸血补偿要查）
    NET.evName[NET.evId], NET.evName[NET.evId - 300] = n, nil
    if isAttackAbility(n) then NET.myAtkAt = tn; NET.myAtkId = NET.evId end     -- §299 多人"谁打的"：我最近一次出攻击招的时间与招式编号
    BAL.noteStance(BAL.myStance, n, tn)             -- §186.3 我放的这招在架势里 → 回报按强化版的系数（和对方替身那边一样）
    NET.evBal = NET.evBal or {}
    NET.evBal[NET.evId], NET.evBal[NET.evId - 300] = BAL.resolve(n, BAL.myStance, tn), nil
    NET.evWc = NET.evWc or {}                       -- §371 我放这招时手上的武器（同一招按武器分开的系数，TOUCH.scale 回报用）
    NET.evWc[NET.evId], NET.evWc[NET.evId - 300] = NET.wcStr, nil
    if TOUCH then TOUCH.noteFire(n, tn) end         -- §207 本地 AI：L1+圈 窗口
    if n == TORN.CLS then TORN.start("me", tn) end  -- §383 我放火蓄力：开始数火焰龙卷
    if AISYNC then AISYNC.noteFire(NET.evId, n, tn) end   -- §352 本地 AI：这招放完前不判落空（act=）
    if SMSYNC then SMSYNC.onMyCast(NET.evId, n, tn) end   -- §469 我放召唤招：接下来几秒认我自己的召唤物（对方 smn= 来了当木偶播）
    CHG.onEmit(n, NET.evId)                         -- §92 压着的大招：松手记录要用发出去的招式号
end

function ULT.flushHeld(p1, hm, tn)
    if #ULT.held == 0 then return end
    local keep = {}
    for _, h in ipairs(ULT.held) do
        h.n = h.n + 1
        if hm:find("C_Failed", 1, true) then
            ULT.dropped = ULT.dropped + 1
            if ULT.dropped <= 10 then out("大招没放出来（%s，动作 %s，没充能）：不发给对方（第 %d 次）", h.name, hm, ULT.dropped) end
        elseif hm:find("Unique", 1, true) or h.n >= ULT.HOLD_TICKS then
            ULT.emit(h.name, tn, h.ts)                 -- ts 用按下那一帧的：追帧照算晚了多久
            ULT.watch(p1, false, "我放大招 " .. h.name, tn)
        else
            keep[#keep + 1] = h
        end
    end
    ULT.held = keep
end

-- §375 影之武装暗源不够：游戏照样激活这招（GA 挂 2–3 秒），只播 AM_Hun_ShachiWeapon_Failed_*。以前照发，
--   对方替身暗源一直补满（§113）就真放了出来、打掉血（v0.34.6 玩家日志：失败的虎炮照样 −783）。
--   和大招一样先压住：看到失败动作就不发；动作换成别的（放出来了）当帧就发，不加延迟；HOLD_TICKS 帧都没变也发。
--   m0 = 按下前一帧的动作：连按几次失败时动作名不变，没变的失败动作要等它换，换不了才算失败
ULT.edgeHeld, ULT.edgeDropped = {}, 0
function ULT.holdEdge(n, tn)
    ULT.edgeHeld[#ULT.edgeHeld + 1] = { name = n, ts = LAT.ms(tn), n = 0, m0 = NET.edgeM }
end
function ULT.flushEdge(p1, hm, tn)
    if #ULT.edgeHeld > 0 then
        local keep = {}
        for _, h in ipairs(ULT.edgeHeld) do
            h.n = h.n + 1
            local failed, changed = hm:find("ShachiWeapon_Failed", 1, true) ~= nil, hm ~= h.m0 and hm ~= ""
            if failed and (changed or h.n >= ULT.HOLD_TICKS) then
                ULT.edgeDropped = ULT.edgeDropped + 1
                if ULT.edgeDropped <= 20 then out("影之武装没放出来（%s，动作 %s，暗源不够）：不发给对方（第 %d 次）", h.name, hm, ULT.edgeDropped) end
            elseif (changed and not failed) or h.n >= ULT.HOLD_TICKS then
                ULT.emit(h.name, tn, h.ts)
            else
                keep[#keep + 1] = h
            end
        end
        ULT.edgeHeld = keep
    end
    NET.edgeM = hm
end

-- §165.7 补放只认对方发来过的大招：对方压住大招、确认没 C_Failed 才发（ULT.flushHeld），收到时记下招式号 → 招名；补放用掉就删
ULT.ok, ULT.okN = {}, 0
function ULT.mark(id, name)
    if id == nil then return end
    ULT.ok[id] = name
    ULT.okN = ULT.okN + 1
    if ULT.okN > 64 then ULT.ok, ULT.okN = { [id] = name }, 1 end     -- 只留最近的，防止越攒越多
end
function ULT.okFor(id, name)
    if id == nil or ULT.ok[id] ~= name then return false end
    ULT.ok[id] = nil
    return true
end

function ULT.topUp(pup)
    if TRAINCTX and TRAINCTX.ultCapped and TRAINCTX.ultCapped() then return end     -- §456 木桩精纯杀气定了个数：用完就没有
    local c = attrOf(pup, "UltimateChargeCount")
    if c == nil or c >= 1 then return end
    setAttr(pup, "UltimateChargeCount", 1)
    ULT.topped = ULT.topped + 1
    if ULT.topped <= 10 then out("替身大招充能 %.0f → 1 格（对方放成功了才会发来，第 %d 次）", c, ULT.topped) end
end

-- 每帧调；只有等着的诊断到时间了才读属性
function ULT.step(p1, tn)
    if #ULT.pend == 0 then return end
    local keep = {}
    for _, w in ipairs(ULT.pend) do
        if tn - w.at < ULT.WAIT then keep[#keep + 1] = w else
            local s1 = ULT.snap(w.actor) or {}
            local ch, low = {}, {}
            local names = {}
            for k in pairs(s1) do names[#names + 1] = k end
            table.sort(names)
            for _, k in ipairs(names) do
                local a, b = w.s0[k], s1[k]
                if a and b and math.abs(b - a) > 0.01 then ch[#ch + 1] = string.format("%s %.1f→%.1f", k, a, b) end
            end
            if w.isPup then
                local mine = ULT.snap(p1) or {}
                for _, k in ipairs(names) do
                    if mine[k] and s1[k] and mine[k] - s1[k] > 0.5 then low[#low + 1] = string.format("%s 替身 %.1f / 你 %.1f", k, s1[k], mine[k]) end
                end
            end
            out("大招诊断 #%d %s：%.1f 秒内变化 %s%s", w.k, w.why, ULT.WAIT, #ch > 0 and table.concat(ch, "，") or "（无）",
                w.isPup and ("；替身比你低：" .. (#low > 0 and table.concat(low, "，") or "（无）")) or "")
        end
    end
    ULT.pend = keep
end

-- ============================================================ §92 蓄力招松手同步
CHGM = BASEPARTS.load("charge", {
    NET = NET, NET_DIR = NET_DIR, RECM = RECM, JUDGE_WIN = JUDGE_WIN, playNamed = playNamed, G = G,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end,
    activeAbilities = function(...) return activeAbilities(...) end,
    montageOf = function(...) return montageOf(...) end,
})
LUTE.skipSpin()      -- §430 破阵曲按对方的段播，§407 续转不管

-- ============================================================ v0.24.2 空中同步（→ base_air.lua）
local AIR = BASEPARTS.load("air", {
    ST = ST, NET = NET, MATCH = MATCH, REP = REP, RECM = RECM, LO = LO, FN = FN, G = G,
    ROOT = ROOT, NET_DIR = NET_DIR,
    isAttackAbility = isAttackAbility, openJudge = openJudge, addResult = addResult, playNamed = playNamed,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end,
    hpOf = function(...) return hpOf(...) end,
    attrOf = function(...) return attrOf(...) end,
    montageOf = function(...) return montageOf(...) end,
})

CTRREC = BASEPARTS.load("guard_recovery", { G = G,
    out = function(...) return out(...) end,
    hpOf = function(...) return hpOf(...) end,
    attrOf = function(...) return attrOf(...) end,
    locked = function(tn) return STG.active(tn) or CDL.active() end })

-- ============================================================ 武器平衡规则（§184 / §212 火枪、§242 召唤、§242/§245/§246 火流星、§200 闪避、§200.11 切武器保持杀气 → base_wrules.lua）
-- 全局表（最外层 local 已经很多，不再加；GCD / GDMG / SUMD / HLFX / DCD / SWK 各自仍为全局）
WRULES = BASEPARTS.load("wrules", { ST = ST, NET = NET, MATCH = MATCH, NET_DIR = NET_DIR, G = G,
    -- 主循环那段会把这几个换成计时包装（PROF.wrap）：传"调用时再取"，和搬出来之前一样
    out = function(...) return out(...) end, attrOf = function(...) return attrOf(...) end, montageOf = function(...) return montageOf(...) end })

-- Reversible local and replay-actor passive rules; original equipment assets remain unchanged.
SHADOWPASSIVES = BASEPARTS.load('shadowpassives', {
    active = function() return NET.fighting() and BAL.active() end,
    actorKey = function(actor) return valid(actor) and full(actor) or nil end,
    mapToken = function() return ST.mapLoads end,
    equipped = function(actor) return valid(actor) and STD.idOf(LO.heldConfig(actor, LO.slotShachi())) or nil end,
    snapshot = function(actor, paths)
        local snap = G.snapshotEffects(actor, paths)
        if sameObj(actor, getP1()) and STD.gearMine then
            for path, e in pairs(snap.effects) do if STD.gearMine[path] then e.restore = false end end
        end
        if SHADOWPASSIVES and SHADOWPASSIVES.blocked(paths[1]) then
            if not SHADOWPASSIVES.snapshotKeys or SHADOWPASSIVES.snapshotMap ~= ST.mapLoads then
                SHADOWPASSIVES.snapshotKeys, SHADOWPASSIVES.snapshotLogs, SHADOWPASSIVES.snapshotMap = {}, 0, ST.mapLoads
            end
            for path, e in pairs(snap.effects) do
                local note = string.format('%s %s active=%s level=%s policy=%s safe=%s complete=%s', full(actor), STD.geShort(path),
                    tostring(e.active), tostring(e.level), tostring(e.removalPolicy), tostring(e.safeRemoval), tostring(snap.complete))
                if not SHADOWPASSIVES.snapshotKeys[note] and SHADOWPASSIVES.snapshotLogs < 40 then
                    SHADOWPASSIVES.snapshotKeys[note], SHADOWPASSIVES.snapshotLogs = true, SHADOWPASSIVES.snapshotLogs + 1
                    out('11.20 passive snapshot: %s', note)
                end
            end
        end
        return snap
    end,
    remove = function(actor, path) return LO.removeGE(actor, path, '11.20 disable passive') end,
    apply = function(actor, path, level)
        local ok, handle = LO.applyGE(actor, path, '11.20 restore passive', level)
        local value = rawProp(handle, 'Handle')
        return ok and type(value) == 'number' and value >= 0
    end,
    out = function(...) return out(...) end,
})
function SHADOWPASSIVES.forActor(actor)
    if sameObj(actor, getP1()) then return SHADOWPASSIVES end
    if not SHADOWPASSIVES.puppets or SHADOWPASSIVES.puppetMap ~= ST.mapLoads then
        SHADOWPASSIVES.puppetMap, SHADOWPASSIVES.puppets = ST.mapLoads, {}
    end
    local key = full(actor)
    local api = SHADOWPASSIVES.puppets[key]
    if not api then api = SHADOWPASSIVES.fork(); SHADOWPASSIVES.puppets[key] = api end
    return api
end
function SHADOWPASSIVES.puppetStep(actor, tn)
    if not valid(actor) then return end
    local api = SHADOWPASSIVES.forActor(actor)
    api.step(actor, tn)
end
function SHADOWPASSIVES.allowRemove(actor, path)
    local api = SHADOWPASSIVES.forActor(actor)
    if api.canRemove(actor, path) then return true end
    -- A successful journal removal may precede the old STD/wge bookkeeping cleanup.
    local snap = G.snapshotEffects(actor, {path})
    local e = snap.effects[path]
    return snap.complete and e and e.active == false
end

-- Local read-only part pilot; no connection to damage correction or CFG wire values.
DAMAGEPARTS = BASEPARTS.load('damageparts', { NET_DIR = NET_DIR, G = G,
    configDir = (FORNET_BASE and FORNET_BASE.dir) or (ROOT .. '/Scripts'),
    mapToken = function() return ST.mapLoads end,
    out = function(...) return out(...) end, hpOf = function(...) return hpOf(...) end,
    inScope = function()
        return NET.fighting() and BAL.active() and not PEER.on
            and not (BASEHOOK.inMp and BASEHOOK.inMp())
    end,
    sources = function()
        local j = NET.judges and NET.judges[#NET.judges]
        local incoming = (j and j.name) or (NET.lastHit and NET.lastHit.name) or BAL.last
        local id = PRED.myAttackId()
        return incoming, NET.evName and NET.evName[id], puppet()
    end })

-- §132 我锁没锁定对手（发 lk=）：GetLockingTarget 读不到时问瞄准组件；变了记一行（前 60 次），真人对战时好确认读对了
function NET.myLk(p1)
    local t, from = lockingTarget(p1)
    local v = t and 1 or 0
    if v ~= NET.myLkV then
        NET.myLkV = v
        NET.myLkLogs = (NET.myLkLogs or 0) + 1
        if NET.myLkLogs <= 60 then out("我%s锁定对手（%s）", v == 1 and "" or "取消", from or "两种都读不到锁定") end
    end
    return v
end

-- 12-08 配装采样的定时刷新（以前在发包帧里按 ST.ticks 取模做，几项撞在一起 27–48 ms，正好叠在发包那一帧）。
-- 现在驱动帧（netStep，发包前一帧）里到点的项按 SPREAD 名额做，一帧最多一项；轮不到就下一次驱动再问。间隔和以前一样
NET.SAMPLE = {
    { name = "配装·攻击属性", every = 1.0, run = function(p1) NET.attStr = LO.encode(p1) end },
    { name = "配装·手上武器", every = 0.5, run = function(p1)
        NET.wcStr = LO.heldConfig(p1) or NET.wcStr
        NET.wcsStr = LO.heldConfig(p1, LO.slotShachi()) or NET.wcsStr
    end },
    { name = "配装·天赋被动", every = 3.0, run = function(p1) NET.pasStr = LO.encodePas(p1) end },
    { name = "配装·武器效果", every = 3.0, run = function(p1) NET.wgeStr = LO.encodeWge(p1) end },
    { name = "配装·皮肤", every = 3.0, run = function(p1) NET.ofStr = LO.encodeOutfit(p1) or "" end },
}
function NET.sampleStep(p1, tn)
    if not NET.attStr then return end          -- 还没发过第一包：发包那里现读
    for _, it in ipairs(NET.SAMPLE) do
        if it.at and tn < it.at then it.at = nil end      -- 换世界后游戏时间从头算
        if tn - (it.at or -100) >= it.every and SPREAD.ok(it.name) then
            it.at = tn
            local pt = os.clock()
            it.run(p1)
            if NET.pt then NET.pt("·配装采样（驱动帧）", pt) end
        end
    end
end

local function netSend(p1, tn)
    if CDL.active() then CDL.sample(p1) end         -- §173.12 读秒里记下按着的输入
    local act = activeAbilities(p1, NET.wantAb) or {}
    local sendPt = os.clock()
    if NET.prevAbs then
        for n in pairs(act) do
            if not NET.prevAbs[n] then CTRD.onMine(n, tn) end      -- §396 红反链：我的红光反击出现
            if not NET.prevAbs[n] and HLFX and n == HLFX.NAME then pcall(HLFX.cast, "me", p1, n, tn) end  -- §246 火流星 DB：我放招（事件触发）
            if not NET.prevAbs[n] then SWK.note(n, tn); ABUF.onAbility(n, tn, true) end   -- §200.11 切武器（切刀斩）；§349 武器状态 / 放血计时
            if not NET.prevAbs[n] and SUMMON.armName and SUMMON.armName(n) then ST.p1SummonAt = tn end   -- §118 / §242 我放了召唤（认替身分身时用）
            if not NET.prevAbs[n] and isAttackAbility(n) then NET.lastMyAtk = n end   -- §230.1 最近一招攻击（硬直动作按它的武器选）
            if not NET.prevAbs[n] and RECM.replayable(n) and not LO.isSpecialMove(n)       -- §436.1 爬墙等走 trv= 发动作，不当招式发
                and not NOCTR.check(p1, n, tn)                                        -- §105.3 红蓝光反击关着时拦掉
                and not STG.check(p1, n, tn)                                          -- §161 硬直中出招拦掉
                and not CDL.check(p1, n, tn)                                          -- §173.7 倒计时里出招拦掉
                and not DCD.check(p1, n, act, tn)                                     -- §200 瞬影冷却中拦掉（普通闪避在这里扣杀气，§200.10）
                and not MCD.check(p1, n, tn) then                                     -- §426 招式冷却中拦掉（双刃第四段等）
                -- v0.27.2 大招先压住，看这一帧 / 下几帧的动作：C_Failed（没充能）就不发，放出来了才发（ULT.flushHeld）
                -- §375 影之武装同理：暗源不够播 ShachiWeapon_Failed 就不发（ULT.flushEdge）
                local held = ULT.isUlt(n) or LO.isEdgeAttack(n)
                if ULT.isUlt(n) then ULT.held[#ULT.held + 1] = { name = n, ts = LAT.ms(tn), n = 0 }
                elseif held then ULT.holdEdge(n, tn)
                else ULT.emit(n, tn, LAT.ms(tn)) end
                CHG.onMyFire(n, tn, isAttackAbility(n))     -- §409.2 我按着蓄力时放了下一招 = 松手
                if CHG.watched(n) then CHG.watch(p1, "我", n, tn, not held and NET.evId or nil) end   -- §92 松手检测 / 探针
            end
        end
    end
    -- v0.17.5 破防：本机游戏让我破防时（杀气被打空）会激活 GA_Hun_BreakEscape_C（破防挣脱）、播 MoTian_Dodge_*。
    -- 破防期间我本机不能防御 / 精防，这是游戏原生的；要做的只是让对方看见：发 brk=<次数>:<动作>
    local earlyMontage
    if act["GA_Hun_BreakEscape_C"] and not (NET.prevAbs and NET.prevAbs["GA_Hun_BreakEscape_C"]) then
        earlyMontage = montageOf(p1)
        local m = earlyMontage
        NET.brkN, NET.brkAt = (NET.brkN or 0) + 1, tn      -- §87 brkAt：破防期间软格挡不生效
        NET.brkM = (m:find("MoTian", 1, true) or m:find("Break", 1, true)) and m or "MoTian_Dodge_B_BanBen2_Montage"
        out("◆ 我破防了（第 %d 次，动作 %s）", NET.brkN, NET.brkM)
    end
    -- §479 游龙叉原地连扔：站着不动时连按，游戏在同一个 GA_YouLongCha_Normal_C 里重扔（11-30 本机 #19 一个技能扔了 10 叉），
    --   上面只在技能新出现时发招 → 对方只看到第一叉、后面几叉没动作没伤害。扔过一叉（Shoot）后动作又回到举叉 = 新的一叉，
    --   当新的一招发（照影之武装的压法：暗源不够播 Failed 就不发），松手记录也重新开一条（对方替身照旧按 rel= 到点松手）
    --   巨凶斧同理：18:26:44 房主 #426 砸完又在同一个技能里蓄力（Charge）再砸，第二砸没发 → 对方替身没动作、没掉血
    NET.refired = NET.refired or {}
    for ga, r in pairs(REFIRE) do
        if act[ga] and NET.prevAbs and NET.prevAbs[ga] then
            earlyMontage = earlyMontage or montageOf(p1)
            local ym = earlyMontage
            if ym:find(r.shot, 1, true) then NET.refired[ga] = true
            elseif ym == r.again and NET.refired[ga] then
                NET.refired[ga] = false
                NET.refireN = (NET.refireN or 0) + 1
                if NET.refireN <= 40 then out("§479 %s 同一个技能里又出一次（%s，第 %d 次）：当新的一招发给对方", ga, ym, NET.refireN) end
                ULT.holdEdge(ga, tn)
                if CHG.watched(ga) then CHG.watch(p1, "我", ga, tn, nil) end
            end
        else NET.refired[ga] = false end
    end
    DCD.frame(p1, act, tn)          -- §200 我的瞬影停没停（停了开始冷却）
    if NET.prevAbs then for n in pairs(NET.prevAbs) do if not act[n] then ABUF.onAbility(n, tn, false) end end end   -- §349 招收掉：状态多在这时已挂上
    NET.prevAbs, NET.prevAbsTick = act, ST.ticks       -- 同一次驱动里观察玩家1 直接用（§82.1）
    if not NET.driving then CHG.mineStep(tn) end       -- §420 多人房 / 对决：我的蓄力松手检测（CHG.step 只在驱动替身时跑、跑的是对手那份）
    -- v0.18.3 受击动作：我本机游戏给我播的受击动作（轻击小顿 / 重击 / 击倒 / 击飞……）换成新的一个时次数 +1，
    -- 发 hr=<次数>:<动作名>，对方让替身播同一个
    local hm = montageOf(p1)
    if DSTAT then DSTAT.frame(p1) end
    BLK.watch(hm, act, tn)          -- §87 记"开始格挡"的时刻（软格挡按它分精防 / 普防）
    CTRD.frame(p1, hm, act, tn)     -- §396 红反链：之后能不能进架势
    CTRD.monFrame(p1, hm, act, tn)  -- §396 防御监视：Stance.Forbid 出现 / 解除、按着格挡没进架势
    CTRREC.frame(p1, hm, act, tn)   -- Guard-release fallback; never cancel skills or reset the input stack.
    if hm ~= NET.hrPrev and LO.isHitMontage(hm) then
        NET.hrN, NET.hrT = (NET.hrN or 0) + 1, hm
    end
    -- §103 喝药：喝药技能 GA_Medicine_* 被 replayable 排除了（替身真激活会扣药 / 回血），对面以前只看到血条涨。
    -- 改成发动作：喝药动作换成新的一个时次数 +1，发 med=<次数>:<动作名>，对方替身只播这个动作
    if hm ~= NET.hrPrev and LO.isMedMontage(hm) and not NOMED.block(p1, hm, tn) then   -- §108 禁用血瓶时拦掉、不发
        NET.medN, NET.medT = (NET.medN or 0) + 1, hm
    end
    NOMED.frame(p1, tn)
    -- §436 场景互动动作（爬墙 / 翻越…）：换成新的一个时次数 +1，发 trv=<次数>:<动作名>:<现在还在不在播>，对方替身照播、
    -- 播的时候高度也跟着包走（不然替身贴着墙根、到顶才一下摆上去）
    NET.trvOn = LO.isTraversalMontage(hm) or (hm ~= "" and LO.specialMoveOn(act))     -- §436.1 爬墙技能挂着时播的也算
    -- （按"这一段场景动作里发过的那个"比，不按上一帧：技能比动作晚一两帧才读到时，名单外的动作也能补发）
    if NET.trvOn and hm ~= NET.trvCur then NET.trvN, NET.trvT = (NET.trvN or 0) + 1, hm end
    NET.trvCur = NET.trvOn and hm or nil
    -- §111 技能里面按键换的动作（紫冥剑召唤）：换成新的一个时次数 +1，发 sub=<次数>:<动作名>，对方替身照播
    if hm ~= NET.hrPrev and (LO.isSubMontage(hm) or CHG.isLaserSub(hm, NET.hrPrev)) and GCD.mine(hm, tn) then    -- §139 加独眼弓激光；§184 冷却里的火枪不发
        NET.subN, NET.subT = (NET.subN or 0) + 1, hm
    end
    DFR.mine(hm, NET.hrPrev)       -- §526 我的格挡反应动作 → dfr=（新版房间对方替身照播）
    if not PEER.on then            -- §530 新版房间：我挨的斩马刀吸血招 / 我精防普防了谁 → mres=；对方回报给我的在这里照旧版规则做
        pcall(MRES.mine, p1, hm, NET.hrPrev, tn)
        local okA, errA = pcall(MRES.apply, p1, tn)
        if not okA then out("!! §530 处理对方回报出错：%s", tostring(errA)) end
    end
    if SHIELD.mineSub(hm, NET.hrPrev) then NET.subN, NET.subT = (NET.subN or 0) + 1, hm end   -- 11-23 拙壁盾盾反 / 盾推 / 盾冲
    if CART.mineSub(hm, NET.hrPrev) then NET.subN, NET.subT = (NET.subN or 0) + 1, hm end     -- §434 泥头车力荡四方
    NET.luteSub = LUTE.mineSub(hm, NET.hrPrev)            -- §430 破阵曲每一段（带招式号）
    if NET.luteSub then NET.subN, NET.subT = (NET.subN or 0) + 1, NET.luteSub end
    SHOT.mine(p1, hm, NET.hrPrev, tn)   -- §377 羽弓 / 虎炮：每一发出手（带档位）和收招也走 sub=
    if hm ~= NET.hrPrev and LDASH.isMon(hm) then LDASH.start("我", p1, tn, hm) end   -- §448 移商换羽：我这边生成了哪些音刃
    if LDR.chk or (hm ~= NET.hrPrev and LDASH.isMon(hm)) then pcall(LDR.mine, p1, hm, NET.hrPrev, tn) end   -- §479 红音刃出没出
    if act[YYE.GA] or YYE.startAt then pcall(YYE.mine, act, hm, NET.hrPrev, tn) end                          -- §479.1 偃月刀大招提前收招
    GCD.frame(p1, hm, tn)           -- §184 火枪收没收掉（两边）+ 本机冷却里拦召唤 / 提示
    -- §118 闪避动作（往哪边翻）：换成新的一个时次数 +1，发 dg=<次数>:<动作名>，对方替身翻同一个方向
    if hm ~= NET.hrPrev and DGE.isDodge(hm) and not DCD.muted(tn) then     -- §200 刚拦掉的瞬影动作不发
        NET.dgN, NET.dgT = (NET.dgN or 0) + 1, hm
        NET.ddir = DDIR.mine(p1, hm)       -- §421 这次闪避身上的方向标签（对方替身放影武闪避招要用）
    end
    ZMX.fxProbe(p1, hm ~= NET.hrPrev and hm or nil, tn)     -- §119 以后查布局闪避的金光
    if hm ~= NET.hrPrev and hm:find("C_Failed", 1, true) then ULT.watch(p1, false, "我大招失败 " .. hm, tn) end   -- v0.27.1
    ULT.flushHeld(p1, hm, tn)          -- v0.27.2 压住的大招：放出来了才发
    ULT.flushEdge(p1, hm, tn)          -- §375 压住的影之武装：暗源不够（ShachiWeapon_Failed）不发
    NET.hrPrev = hm
    while #NET.events > 0 and tn - NET.events[1].at > EV_KEEP do table.remove(NET.events, 1) end
    sendPt = NET.pt("·发·本机战斗维护", sendPt)

    local loc = HERE and HERE.loc(p1) or try("net loc", function() return p1:K2_GetActorLocation() end)     -- §520 1b 同一帧只读一次
    local rot = try("net rot", function() return p1:K2_GetActorRotation() end)
    if not (loc and rot) then return end
    local vx, vy, air = G.wireMotion(p1)
    local evs = {}
    for _, e in ipairs(NET.events) do evs[#evs + 1] = e.id .. ":" .. e.name end
    local res = {}
    for _, r in ipairs(NET.results) do res[#res + 1] = string.format("%d:%d:%s:%.0f", r.id, r.atk, r.kind, r.v) end
    local hp, hpm, sh, shm = G.wireVitals(p1)
    sh = SWK.frame(p1, tn, sh, shm)                                    -- §200.11 切武器保持杀气（写回了就发写回后的）
    if NET.barMode() < 2 then sh, shm = nil, nil end                   -- v0.25.0 房间设置不显示杀气 → 不发
    sendPt = NET.pt("·发·位置速度与数值", sendPt)
    -- 配装采样：定时刷新 12-08 挪到驱动帧（NET.sampleStep，按 SPREAD 名额一项一项做），发包帧这里只在第一次（还没有）时现读；
    -- 换了武器后的武器效果（§163）和 §349 放 / 收招后几帧照旧在这里当场读（要及时）
    if not NET.attStr then NET.attStr = LO.encode(p1) end
    if not NET.wcStr then
        NET.wcStr = LO.heldConfig(p1) or NET.wcStr
        NET.wcsStr = LO.heldConfig(p1, LO.slotShachi()) or NET.wcsStr      -- v0.17.4 当前影之武装
    end
    if not NET.pasStr then NET.pasStr = LO.encodePas(p1) end
    -- §163 换了武器 / 影之武装（wc= / wcs= 变了）5 帧后也重算：影之武装的升级只在装着时挂在身上，换上马上放招时别等 3 秒
    if NET.wgeW ~= (NET.wcStr or "") .. "|" .. (NET.wcsStr or "") then
        NET.wgeW, NET.wgeAt = (NET.wcStr or "") .. "|" .. (NET.wcsStr or ""), ST.ticks + 5
    end
    if ABUF.wgeDue(ST.ticks) or not NET.wgeStr or (NET.wgeAt and ST.ticks >= NET.wgeAt) then    -- §118 武器效果（升级 / 形态 GE）；§349 这几把武器的招放 / 收后几帧也算
        NET.wgeStr, NET.wgeAt = LO.encodeWge(p1), nil
    end
    if NET.ofStr == nil then NET.ofStr = LO.encodeOutfit(p1) or "" end
    sendPt = NET.pt("·发·定期配装采样", sendPt)
    NET.seq = NET.seq + 1
    -- 每拍按原顺序采样；热路径的计时与状态包拼接分开。
    local dynamicPt = sendPt
    local map = mapName(p1)
    local x, y, z, yaw = loc.X, loc.Y, loc.Z, rot.Yaw
    local weaponId = ST.p1Weapon or STD.idOf(NET.wcStr) or ""
    local armed = LO.armed(p1) and 1 or 0
    local locked = NET.myLk(p1)
    local airWire = AIR.wire(air)
    dynamicPt = NET.pt("·发·地图武器与锁定", dynamicPt)
    local matchExtra = FMATCH.wireExtra()
    local cfgWire = CFG.wire()
    local ruleFingerprint = RFP.wire()
    local extensionWire = (ST.ext and ST.ext.wire() or "")
    local modWire = (FORNET and FORNET.modsys and FORNET.modsys.wire() or "")
    local weaponBan = WBAN.wire()
    local roundDamage = RT.wire()
    dynamicPt = NET.pt("·发·房间与扩展字段", dynamicPt)
    local infection = INF.mine(p1, tn)
    local damageBuff = ABUF.zmWire(tn)
    local virtualDamage = ((UICH and UICH.vdWire) and UICH.vdWire() or "")
    local touch = TOUCH.wire(tn)
    local touchDamage = TOUCH.wireDmg()
    local aiWire = (AISYNC and AISYNC.wire(tn) or "")
    local bowAim = BOWAIM.wire()
    local bowEye = BOWEYE.wire(p1, tn)
    local ldrWire = LDR.wire(tn)
    local yyeWire = YYE.wire(tn)
    local shotWire = SHOT.wire()
    local summonWire = (SMSYNC and SMSYNC.wire(p1, tn) or "")
    local weaponLevels = STD.wireLv()
    local latencyWire = LAT.wire(tn, NET.events)
    local chargeWire = CHG.wire(tn)
    local baseWire = (BASEHOOK.ask("base.wire", tn) or "")
    NET.pt("·发·战斗事件字段", dynamicPt)
    sendPt = NET.pt("·发·动态字段采样", sendPt)
    local packet = string.format(
        "v=2\nseq=%d\nmap=%s\nx=%.1f\ny=%.1f\nz=%.1f\nyaw=%.1f\nvx=%.1f\nvy=%.1f\nw=%s\nev=%s\nhp=%.1f\nhpm=%.1f\nres=%s\n"
        .. "mt=%s\narena=%s\ndead=%d\nrdy=%d\nquit=%d\natt=%s\nwc=%s\narm=%d\npas=%s\nwcs=%s\nbrk=%d:%s\nhr=%d:%s\nlk=%d\nsq=%.1f\nshm=%.1f\nasp=%s\n",     -- §276 杀气走 sq=（sh= 是 §174 身份字段，联机程序发包前会删）
        NET.seq, map, x, y, z, yaw, vx, vy, weaponId,     -- §155 没切过武器时按手上配置
        table.concat(evs, ","),
        hp or -1, hpm or -1, table.concat(res, ","), MATCH.wire.mt, MATCH.wire.arena, MATCH.wire.dead,
        MATCH.wire.rdy, MATCH.wire.quit, NET.attStr or "", NET.wcStr or "", armed, NET.pasStr or "", NET.wcsStr or "", NET.brkN or 0, NET.brkM or "-", NET.hrN or 0, NET.hrT or "-",
        locked,                    -- v0.23.3 lk=1：我锁定着对手（对方据此让替身出招时追着他）；§132 也问瞄准组件
        sh or -1, shm or -1, MATCH.wire.asp or "")         -- §238 开战点
        .. DFR.wire()            -- §526 dfr=<次数>:<格挡动作>
        .. MRES.wire()           -- §530 mres=<最后序号>|<序号>:<出手者>:<种类>:<数值>:<招式号>;…
        .. airWire               -- v0.24.2 air= / vz=：我在不在空中、竖直速度
        .. "bar=" .. NET.barCfg .. "\n"    -- v0.25.0 我的对手血条档位（只有主机的算数）
        .. matchExtra              -- 规则来源 / 扩展加的字段（排位：rkd= 客机复核对不上的次数，pbz_ranked.lua）
        .. "bo=" .. NET.boCfg .. "\n"      -- v0.26.3 我的局数设置（只有主机的算数）
        .. "dm=" .. NET.dmCfg .. "\n"      -- §86 我的伤害倍率设置（只有主机的算数）
        .. "ab=" .. NET.abCfg .. "\n"      -- §87 我的"全部可格挡"设置（只有主机的算数）
        .. "ctr=" .. NET.flagCfg.ctr .. "\n"   -- §105.3 我的"红蓝光反击"设置（只有主机的算数）
        .. "bal=" .. NET.flagCfg.bal .. "\n"   -- §106.5 我的"武器平衡"设置（只有主机的算数）
        .. "medok=" .. NET.flagCfg.med .. "\n"   -- §108 我的"血瓶"设置（只有主机的算数；med= 已经是喝药动作）
        .. "npos=" .. NET.flagCfg.npos .. "\n"  -- §128.2 我的"对手位置严格跟随"设置（只有主机的算数）
        .. "std=" .. NET.flagCfg.std .. "\n"    -- §144 我的"标准数值"设置（只有主机的算数）
        .. "gcd=" .. NET.flagCfg.gcd .. "\ndgc=" .. NET.flagCfg.dgc .. "\nsycd=" .. NET.flagCfg.sycd .. "\nstg=" .. NET.flagCfg.stg .. "\nswk=" .. NET.flagCfg.swk .. "\npdsh=" .. NET.flagCfg.pdsh .. "\n"   -- §216 / §228 精防硬直 我的火枪冷却 / 闪避扣杀气 / 瞬影冷却设置（只有主机的算数）
        .. "cfgh=" .. cfgWire .. "\n"       -- §158 我的数值表哈希（只有主机的算数；客机对不上就来要）
        .. "rfp=" .. ruleFingerprint .. "\n"       -- §210 这一场的规则指纹（对方比；联机程序排位时报给服务器）
        .. "ult0=" .. NET.resCfg.ult0 .. "\nsp0=" .. NET.resCfg.sp0 .. "\nresm=" .. NET.resCfg.resm .. "\n"   -- §113 我的开局精纯杀气 / 暗源 / 每场每局（只有主机的算数）
        .. "ultx=" .. NET.resCfg.ultx .. "\n"   -- §113.4 我的精纯杀气获取倍率 %（只有主机的算数）
        .. "acc=" .. NET.resCfg.acc .. "\n"     -- §170.1 我的饰品等级设置（只有主机的算数）
        .. extensionWire     -- X1 扩展包的 x.<包>.<键>= 段（基底不解释，对方没装就忽略）
        .. modWire   -- L1 玩法 mod 的 x.<mod>.<键>= 段（对方没装那个 mod 就不发）
        .. "accn=" .. NET.resCfg.accn .. "\naccban=" .. NET.accBanCfg .. "\n"   -- §176 我的生效饰品数量 / 禁用饰品（只有主机的算数）
        .. "wpnban=" .. WBAN.cfg.wpnban .. "\nedgeban=" .. WBAN.cfg.edgeban .. "\n"   -- §180 我的禁用武器 / 影之武装（只有主机的算数）
        .. weaponBan                                                        -- §180 我装着的 wpn=<武器,武器> / edg=<影武,影武>（主机开局前复核）
        .. "med=" .. (NET.medN or 0) .. ":" .. (NET.medT or "-") .. "\n"   -- §103 喝药动作（次数:动作名）
        .. "trv=" .. (NET.trvN or 0) .. ":" .. (NET.trvT or "-") .. ":" .. (NET.trvOn and 1 or 0) .. "\n"   -- §436 场景互动动作（次数:动作名:还在播）
        .. "sub=" .. (NET.subN or 0) .. ":" .. (NET.subT or "-") .. "\n"   -- §111 技能里面换的动作（紫冥剑召唤；次数:动作名）
        .. "dg=" .. (NET.dgN or 0) .. ":" .. (NET.dgT or "-") .. "\n"     -- §118 闪避动作（次数:动作名）
        .. "ddir=" .. (NET.ddir or "-") .. "\n"                           -- §421 那次闪避的方向标签 F/B/L/R/N
        .. "tl=" .. NET.resCfg.tl .. "\n"                                  -- §173 我的回合时限设置（只有主机的算数）
        .. "pdshv=" .. NET.resCfg.pdshv .. "\n"                            -- §423.1 我的精防掉杀气数量（只有主机的算数）
        .. "stgm=" .. NET.resCfg.stgm .. "\nstgr=" .. NET.resCfg.stgr .. "\n"   -- §422.1 我的精防硬直秒数 近战 / 远程（只有主机的算数）
        .. "dif=" .. NET.resCfg.dif .. "\n"                             -- §266 我的对局难度设置（只有主机的算数）
        .. "tk=" .. roundDamage .. "\n"                                      -- §173 这一回合交手后我受到的伤害（回合:累计），主机按它判时间到
        .. "inf=" .. infection .. "\n"                               -- §160 我身上的异常状态（类型:次数:段:积累,…），对方替身跟着
        .. "wge=" .. (NET.wgeStr or "") .. "\n"                                -- §118 我身上的武器效果 GE（替身也上）
        .. damageBuff                                                 -- §349 zmb=<伤害加成>:<杀气加成>：我的斩马刀损血增伤（有这件升级才发）
        .. virtualDamage                -- §489 vd=<我身上的斩马刀虚血量>（拿着斩马刀才发）
        .. "gd=" .. (BLK.on and 1 or 0) .. "\n"                            -- §104 我在不在格挡（对方据此预测替身的反应）
        .. "tc=" .. touch .. "\n"                                 -- §107 我哪几招在本机碰到了替身（本地 AI 据此回报）
        .. "td=" .. touchDamage .. "\n"                                -- §115 这几招在本机打出的伤害（已乘系数，本地 AI 按它扣血）
        .. aiWire                              -- §352 act= / pst=：我还在放的招、替身挨打 / 被控（只对本地 AI 发）
        .. "aim=" .. bowAim .. "\n"                                 -- §139.3 放独眼弓时我的镜头朝向（俯仰:左右）
        .. "eye=" .. bowEye .. "\n"                              -- §139.9 我的光柱有没有眼睛（1 / 0 / - 还没数过）
        .. ldrWire                                                    -- §479 ldr= 移商换羽这次出了红音刃
        .. yyeWire                                                    -- §479.1 yye= 偃月刀大招提前收招
        .. shotWire                                                     -- §377 shs=1：我会把羽弓 / 虎炮的每一发发出来
        .. summonWire                          -- §469 smv=1 / smn=：替身召出来的召唤物（我这边打我的那些）的位置 / 动作
        .. "wlv=" .. weaponLevels .. "\n"                                 -- §148 我手上武器 / 影之武装的等级（对方替身按它补等级倍率）
        .. (NET.ofStr ~= "" and ("of=" .. NET.ofStr .. "\n") or "")        -- §109 我的皮肤（行名:肤色:帽子）
        .. latencyWire        -- v0.27.0 ts= / tse= / evt=：测往返和包龄
        .. chargeWire                    -- §92 rel=<招式号>:<按了几秒>：蓄力招松手
        .. baseWire     -- L5：往上加的 mod 往状态包里加字段（多人：mpd= 我这回合倒没倒；主机另带 mpm= 对局状态 / 比分）
    sendPt = NET.pt("·发·Lua 拼串", sendPt)
    local written = fileWrite(F_LOCAL, packet)
    local sentAt = NET.pt("·发·状态写入", sendPt)
    if written and PROF and PROF.on then NET.noteSendGap(sentAt) end
end

-- §83 连着管道：这次驱动之前收到的每个包都按顺序过一遍（LAT.onPacket 每个包一次，包龄 / 往返照算）；
-- 没连：照旧读文件里最新的那一个
-- §性能（11-19 用户"动不动突然卡住"）：一帧最多处理 RX_MAX 个包，剩下的按原顺序排到下一帧。
-- 切图 / 卡顿后联机程序一次能给 48 个（GamePipe.MaxQueue），以前一帧全做完 → 单帧 200–1000 ms（日志 收包 344/580/993 ms），
-- 越卡下一帧越重。单包报错也只丢那一个，不再让整个收包循环中断。
NET.RX_MAX, NET.rxq, NET.rxErrN = 12, nil, 0
local function netRecv(p1, tn)
    local list = PIPE and PIPE.recv()
    if not list then list = { fileReadKV(F_REMOTE) } end
    local q = NET.rxq
    if q and #q > 0 then
        for i = 1, #q do list[#list + 1] = q[i] end
        NET.rxq = nil
    end
    local n, maxn = #list, NET.RX_MAX
    if n > maxn then
        local rest = {}
        for i = maxn + 1, n do rest[#rest + 1] = list[i] end
        while #rest > 120 do table.remove(rest, 1) end      -- 保险：真积压太多就丢最旧的（位置类包下一包会补上）
        NET.rxq = rest
        n = maxn
    end
    for i = 1, n do
        local t = list[i]
        local ok, err = pcall(function()
            if t.src and t.src:match("^%d+$") then
                -- 多人混战 ②b：多人房间的包（src = 玩家编号，主机 1）交给 pbz_multi.lua，每个编号一个替身
                BASEHOOK.emit("base.feedMp", t, tn)     -- L5：多人 mod 订阅
            elseif t.src then
                BASEHOOK.emit("base.feedSrc", t, tn)     -- L3：观战 mod 订阅
            else
                NET.recvOne(p1, tn, t)
            end
        end)
        if not ok then
            NET.rxErrN = (NET.rxErrN or 0) + 1
            if NET.rxErrN <= 20 then out("!! 收包 -> %s", tostring(err)) end
        end
    end
end

-- §295 多人 / 对决的屏幕文字：对决的比分行 + 规则指纹对不上的横幅（1v1 那条在 matchStep 的对局分支里）
function NET.mpHudRows(tn)
    local sm = BASEHOOK.mp
    if not sm then return nil end
    local rows = sm.hudRows and sm.hudRows(tn) or nil
    -- §310（11-14 实测）：计分板 / 剩余时间 / 对决排队这类常驻信息放屏幕右侧；要你马上做事的（center=true）和一次性提示留在中间
    -- 11-17 排查补齐：房间倒计时里我上场时，同旧版 1v1 显示"不是默认值的规则"（伤害倍率、全部可格挡、禁用血瓶、数值表、饰品、禁用名单、开局资源…）
    if rows and sm.inMatch and sm.inMatch() then
        local d = sm.duelInfo and sm.duelInfo()
        local inCd = (d and d.fighter and d.state == "cd") or (sm.cdActive and sm.cdActive())
        if inCd then
            for _, r in ipairs(NET.rulesRows(0.75, true, rows)) do rows[#rows + 1] = r end     -- 这里看不见下面的 T / COL_* / CFG，全在 NET.rulesRows 里拼
        end
    end
    for _, r in ipairs(rows or {}) do if not r.center then r.side = true end end
    local on = sm.rfpCtx and sm.inMp and sm.inMp() and sm.rfpCtx()
    local rr = on and RFP.rows() or nil
    -- §309（11-14 实测）：屏幕上只画 panel / mpHudRows / idleRows 三选一，一次性提示（MATCH.toast）只在 idleRows 里，
    -- 所以对决 / 多人对局有常驻行时所有提示都看不见（"再按一次 F1 认输"、"开战！"、"本回合胜 / 负"、"你倒下了"、
    -- 出生保护、"离战场太远"……）。有提示时放在常驻行上面一起画
    local toast = (rows or rr) and MATCH.toast and tn < (MATCH.toast.till or 0) and MATCH.toast.rows or nil
    -- §319（11-15 实测）"火枪还在场 / 火枪冷却中"、"瞬影冷却中"以前只挂在旧 1v1 的 matchRows，多人房 / 新版 1v1 拦住了也没字；
    -- 交手中有常驻行时放在中间（要你马上知道的）
    local cdr = nil
    if rows and NET.fighting() then
        local orange = { R = 255, G = 140, B = 40, A = 255 }
        local X = EXTCTX                                   -- 这里看不见面板段的 local T（main-lua 末尾块规矩），走 EXTCTX
        local tr = (X and X.T) or function(zh) return zh end
        local gh = GCD.hint(tn)
        if gh then cdr = { { c = tr(gh[1], gh[2]), col = orange, size = 0.8, nolog = true, center = true } } end
        for _, dh in ipairs(DCD.hintRows(tn) or {}) do
            cdr = cdr or {}
            cdr[#cdr + 1] = { c = tr(dh[1], dh[2]), col = orange, size = 0.8, nolog = true, center = true }
        end
    end
    if not rr and not toast and not cdr then return rows end
    local o = {}
    for _, r in ipairs(cdr or {}) do o[#o + 1] = r end
    for _, r in ipairs(toast or {}) do o[#o + 1] = r end
    for _, r in ipairs(rows or {}) do o[#o + 1] = r end
    for _, r in ipairs(rr or {}) do o[#o + 1] = r end
    return o
end

function NET.recvRules(t)
    if not t then return end
    -- v0.25.0 对方的血条档位（我是客机时按它走）、对方联机程序版本（av=，v0.22.0 起才有；空 = 更旧）
    local rb = tonumber(t.bar)
    if rb ~= NET.rbar then
        if NET.ruleClient() and rb then out("对手血条：主机设为 %d（2 血量+杀气 / 1 只显示血 / 0 不显示）", rb) end
        NET.rbar = rb
    end
    if not PEER.on then
        CFG.onPacket(t.cfgh, now())     -- §158 主机的数值表哈希：对不上就经可靠通道要一份
        RFP.onPacket(t.rfp, now())      -- §210 对方这一场的规则指纹：和我的比
    end
    local rbo = tonumber(t.bo)      -- v0.26.3 对方的局数设置（我是客机时按它走）
    if rbo ~= NET.rbo then
        if NET.ruleClient() and rbo then out("局数：主机设为 %d 局（先赢 %d 回合）", rbo, NET.toWin(rbo)) end
        NET.rbo = rbo
    end
    local rdm = tonumber(t.dm)      -- §86 对方的伤害倍率（我是客机时按它走）
    if rdm ~= NET.rdm then
        if NET.ruleClient() and rdm then out("伤害倍率：主机设为 %d%%（下一局生效）", rdm) end
        NET.rdm = rdm
    end
    local rab = tonumber(t.ab)      -- §87 对方的"全部可格挡"设置（我是客机时按它走）
    if rab ~= NET.rab then
        if NET.ruleClient() and rab then out("全部可格挡：主机设为%s", rab == 1 and "开" or "关") end
        NET.rab = rab
    end
    for _, k in ipairs(NET.FLAG_KEYS) do   -- §105.3 / §106.5 / §108 对方的开关型设置（我是客机时按它走）
        local r = tonumber(t[NET.FLAG_WIRE[k] or k])
        if r ~= NET.rflag[k] then
            if NET.ruleClient() and r then
                out("%s：主机设为%s（下一局生效）", NET.FLAG_NAME[k][1], r == 1 and "开" or "关")
            end
            NET.rflag[k] = r
        end
    end
    for _, k in ipairs(NET.RES_KEYS) do    -- §113 对方的开局精纯杀气 / 暗源（我是客机时按它走）
        local r = tonumber(t[k])
        if r ~= NET.rres[k] then
            if NET.ruleClient() and r then out("%s：主机设为 %s（下一局生效）", NET.RES_NAME[k][1], NET.resText(k, r)[1]) end
            NET.rres[k] = r
        end
    end
    if t.accban ~= NET.raccban then        -- §176 对方的禁用饰品（我是客机时按它走）
        if NET.ruleClient() and t.accban then out("禁用饰品：主机设为 %s（下一局生效）", ACC.banText(t.accban, 1)) end
        NET.raccban = t.accban
    end
    if PEER.on then return end
    WBAN.recv(t)                           -- §180 主机的禁用武器 / 影之武装名单 + 对方装着的 wpn= / edg=
    -- §453：对决房的规则串（pbz_duel feedRules，@duel@1:ru|…）和多人房房主的包也走这里，它们不带 av=；
    -- 以前把"没带"当"v0.21 及以前"，11-25 22:29:18 对 0.34.13 的房主误报版本不一致。没带 av= 就不判断
    -- （多人房每人的版本由 pbz_multi 按状态包的 av= 单独比）
    if t.av ~= nil and t.av ~= NET.rav then
        NET.rav = t.av
        if NET.rav ~= VERSION then out("!! 版本不一致：我 v%s，对方 v%s", VERSION, NET.rav ~= "" and NET.rav or "0.21 及以前") end
    end
end

-- §436 对方的场景互动动作 trv=<次数>:<动作名>:<还在播 1/0>（旧版没有这个字段 = 什么都不做）。
-- 新的一个 → 替身照播（第一次收到只记次数，同 med=）；还在播 → NET.rtrv：NPM.frame 这段时间高度也跟包走、替身不受重力，
-- AIR 不按"对方在空中"让替身起跳（爬墙那几秒对方的移动组件可能报在空中，替身起跳会画一道弧）
NET.TRV_LOG_MAX = 60
function NET.recvTrv(t, tn)
    local n, m, on = (t.trv or ""):match("^(%d+):([%w_%-]+):?([01]?)$")
    n = tonumber(n)
    if not n then NET.rtrv = false; return end
    if NET.trvIn and n > NET.trvIn and m ~= "-" and not REP.on then      -- §436.1 发送方已把关（爬墙技能挂着时名单外的动作也发）
        montageByName(m, true)          -- 表里没有就重扫一次（最多 2 秒一次）
        local ok = playNamed(puppet(), m)
        NET.trvLogs = (NET.trvLogs or 0) + 1
        if NET.trvLogs <= NET.TRV_LOG_MAX then
            out("  %s对方场景动作 %s%s → 替身 %s", PEER.on and PEER.cur and ("[" .. tostring(PEER.cur.tag) .. "] ") or "", m,
                n > NET.trvIn + 1 and string.format("（中间漏了 %d 个）", n - NET.trvIn - 1) or "",
                ok and "已播" or "播放失败（本机没有这个动作）")
        end
    end
    NET.trvIn = n
    NET.rtrv = on == "1"
    if NET.rtrv then
        NET.rtrvAt = tn
        AIR.rair = false
    end
end

-- 12-02 用户"拆开计时"：收一个包（~0.7 ms）/ 驱动一拍（~0.8 ms）内部分段记进 [耗时]（·收·* / ·驱·*，只计时，不改行为）。
-- 用法 pt = NET.pt(名字, pt)：把从 pt 到现在算给这一段，返回新的起点；PROF 没开时只读一次时钟
function NET.pt(k, t0)
    if PROF and PROF.on and t0 then
        local peer = PEER and PEER.cur
        local parts = peer and peer.profileParts
        if parts then parts[k] = (parts[k] or 0) + (os.clock() - t0) * 1000 end
        PROF.fin(k, t0)
    end
    return os.clock()
end

function NET.recvOne(p1, tn, t)
    if not (t and t.x and t.v == "2") then return end
    local pt = os.clock()
    local seq = tonumber(t.seq) or -1
    -- §85 对手从 AI 换成真人（AI 对战时开着的房间有人进来，联机程序把它转正了）：序号 / 事件号都是另一个人的，当新连接；
    -- 结束 AI 那局、换替身在 aiSwapStep。§85.5：昵称变了也算（tests\fake_remote.py 当真人时自己也带 ai=1，序号还和 AI 一样从 500000 起）
    local swap = not PEER.on and NET.rai and (t.ai ~= "1" or (t.nm or "") ~= (NET.rnm or ""))
    if swap then
        out("对手从 AI 换成真人（%s），按新连接处理", tostring(t.nm))
        NET.lastSeq, NET.aiSwap = -1, "real"
        NET.swapName = (t.nm and t.nm ~= "") and (WORDS and WORDS.mask(t.nm) or t.nm) or nil
        -- §116 我是客机 = 是我从 AI 对战里去加入了别人的房间（16:36 实测：点了大厅里 Q317 的房间，却提示"Q317 加入了你的房间"）
        NET.swapAsClient = MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client"
    elseif not PEER.on and not NET.rai and t.ai == "1" and (t.aiback or "") ~= "" then
        -- 真人离开后联机程序重开的 AI（包里 aiback= 离开的人的昵称）：提示"XXX 已离开房间，AI 对战已重新开始"
        out("真人对手 %s 离开，AI 对战重新开始", t.aiback)
        NET.lastSeq, NET.aiSwap, NET.swapName = -1, "ai", t.aiback
    end
    if seq == NET.lastSeq then return end
    if seq < NET.lastSeq then
        if seq > NET.lastSeq - 100 then return end   -- 乱序到达的旧包，丢掉
        out("远端序号回退 %d -> %d（对方重启了？），重置", NET.lastSeq, seq)
        NET.lastEvIn, NET.wTried, NET.lastResIn, NET.brkIn, NET.hrIn, NET.medIn, NET.subIn, NET.resAtk = 0, nil, 0, nil, nil, nil, nil, {}
        NET.resSeen = {}                              -- §370 收过的结果号跟着清
        LAT.reset(); CHG.reset(); PRED.reset(); DGE.nIn = nil; DDIR.nIn, DDIR.dir = nil, nil; INF.reset(); GCD.reset("对方重启"); DCD.reset("对方重启")     -- §184 / §200
        if not PEER.on and SMSYNC then pcall(SMSYNC.reset, "对方重启") end      -- §469
    end
    if NET.lastSeq == -1 or NET.lastRecvAt < tn - 5 then
        out("开始收到远端 v2 状态 seq=%d 地图=%s 武器=%s", seq, tostring(t.map), tostring(t.w))
        NET.rwcCur, NET.rwcOff = nil, nil       -- v0.26.1 新连接：另一把等对方切一次武器才知道
        LO.switchBad, LO.has = nil, nil         -- §195 切序号这条路每次连接重新试
        -- v0.18.2（17:13 实测）：换了个对手 / 对方重启后序号反而更大时，上面的"序号回退"不触发，招式号还停在上一个对手的 #14，
        -- 新对手的 #1–#14 全被当成"已处理"丢掉。断了 5 秒以上再收到就算新连接，各计数清零（旧事件早超过 EV_KEEP 了）
        NET.lastEvIn, NET.wTried, NET.lastResIn, NET.brkIn, NET.hrIn, NET.medIn, NET.subIn, NET.resAtk = 0, nil, 0, nil, nil, nil, nil, {}
        NET.resSeen = {}                              -- §370 收过的结果号跟着清
        LAT.reset(); CHG.reset(); PRED.reset(); DGE.nIn = nil; DDIR.nIn, DDIR.dir = nil, nil; INF.reset()      -- §104 换了对手：防住率从先验重新学
        if not PEER.on then                   -- §223 观战替身（PEER.run 里）不碰对局 / 判定的状态（LAT / PRED / INF 是它自己那份）
            GCD.reset("换对手 / 新连接")      -- §184 火枪冷却清零
            DCD.reset("换对手 / 新连接")      -- §200 闪避冷却清零
            RFP.reset()                       -- §210 上一个对手的规则指纹不算
            if SMSYNC then pcall(SMSYNC.reset, "新连接") end      -- §469 上一个对手的召唤物不再跟
        end
    end
    NET.ruleScope(true)     -- 12-02：这一趟收包里规则只问一次（base_dif NET.ruleScope）
    NET.lastSeq, NET.lastRecvAt, NET.rx = seq, tn, NET.rx + 1
    if FORNET and FORNET.modsys and not PEER.on then FORNET.modsys.onPacket(t) end   -- L1 玩法 mod 的 x.<mod>.<键>= 字段（值变了才通知）
    local pktAge = LAT.onPacket(t, tn)                                        -- v0.27.0 往返 / 时钟差 / 包龄
    pt = NET.pt("·收·序号延迟", pt)
    -- v0.27.0 evt=<招式号:对方出招时的 ts>：这招晚到了多久（没有 = 按这一包的包龄）
    local evt = {}
    for id, ts in (t.evt or ""):gmatch("(%d+):(%-?%d+)") do evt[tonumber(id)] = tonumber(ts) end
    local list = {}
    for id, name in (t.ev or ""):gmatch("(%d+):([%w_]+)") do
        local ets = evt[tonumber(id)]
        list[#list + 1] = { id = tonumber(id), name = name, rcv = tn, age = ets and LAT.age(ets, tn) or pktAge }
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    local oldPos = NET.pos
    NET.pos = { X = tonumber(t.x) or 0, Y = tonumber(t.y) or 0, Z = tonumber(t.z) or 0 }
    if FOLLOWHOST and FOLLOWHOST.stand then NET.pos.st = FOLLOWHOST.stand(oldPos and oldPos.st, NET.pos, t.air == "1", t.map, tn) end      -- 传到他那里的落点（MAPGO.landPos）
    NET.yaw = tonumber(t.yaw) or 0.0
    local vel = { X = tonumber(t.vx) or 0, Y = tonumber(t.vy) or 0 }
    LAT.onVel(NET.vel, vel, tn)                                                -- v0.27.0 急转 → 暂不外推
    NET.vel = vel
    NET.rmt, NET.rarena, NET.rdead = t.mt, t.arena, tonumber(t.dead) or 0     -- M4 对局字段，matchStep 处理
    if t.asp ~= NET.rasp then NET.rasp = t.asp; ARN.refresh(p1, "主机的开战点变了") end      -- §238 主机的开战点（旧版没有）
    if not PEER.on then RT.onPacket(t) end                                     -- §173 对方这一回合受到的伤害 tk=
    BOWAIM.recv(t.aim, tn)
    if t.ldr then LDR.recv(t.ldr, tn) end                                      -- §479 对方移商换羽出了红音刃
    if t.yye then YYE.recv(t.yye, tn) end                                      -- §479.1 对方偃月刀大招提前收招
    SHOT.recv(t.shs, t.dyb)                                                    -- §377 对方会不会发羽弓 / 虎炮的每一发（§427 dyb= 普通独眼弓）
    if not PEER.on and SMSYNC then SMSYNC.setPeer(t.smv); SMSYNC.recv(t.smn, tn) end      -- §469 旧版 1v1：对方会不会发 smn= / 我的召唤物在他那边的样子（对决在 pbz_multi 收）
    BOWEYE.recv(t.eye)                                                     -- §139.9 对方的光柱有没有眼睛                                                     -- §139.3 对方放独眼弓时的镜头朝向
    NET.rlk = t.lk == "1"                                                      -- v0.23.3 对方锁定着我（旧版没有这个字段 = 不追）
    if not PEER.on then
        NET.rai = t.ai == "1"                                                      -- v0.26.0 对方是 AI（本地 AI / 测试假对手）：回合倒计时才强制归位
        NET.rdummy = NET.rai and t.dummy == "1"                                    -- §342 对方是测伤木桩（本地 AI 难度"木桩"）
        NET.rtrainReturn = NET.rdummy and t.trainReturn == "1"                  -- §462；12-06 起联机程序默认开
        NET.rtrainHpRegen = NET.rdummy and t.trainHpRegen ~= "0"
        NET.rtrainChi = NET.rdummy and t.trainChi or nil
        local prevGuard = NET.rtrainGuard
        NET.rtrainGuard = NET.rdummy and t.trainGuard or nil                        -- §456 木桩自动格挡（预播格挡动作挑精防 / 普防）
        -- 12-06 木桩从"按住格挡"换成别的（完美招架 / 通常 / 换难度）：替身的架势技能没人松手会一直挂着 → 取消掉
        if prevGuard == "hold" and NET.rtrainGuard ~= "hold" then
            local pupG = puppet()
            local gone = valid(pupG) and G.cancelAbilities(pupG, function(n) return n:match("^GA_Hun_[%w_]+_Stance_C$") ~= nil end) or {}
            out("木桩格挡：按住格挡 → %s，松开替身架势（取消 %d 个：%s）", tostring(NET.rtrainGuard or "非木桩"), #gone, table.concat(gone, ","))
        end
        NET.rtrainUlt = NET.rdummy and t.trainUlt or nil                            -- §456 木桩精纯杀气：inf / 3 / 2 / 1
        NET.rtrainSp = NET.rdummy and t.trainSp or nil                              -- §456 木桩暗源：inf / 6 / 3 / 2 / 1
        NET.rtrainAiChi = NET.rai and t.trainAiChi == "1"
        NET.rtrainUnsupported = NET.rdummy and t.trainUnsupported or nil
    end
    NET.rrly = t.rly                                                           -- §276 主机下场时我是第一位（h）：代主机开局
    NET.rnm = t.nm                                                             -- §85.5 对方昵称（联机程序加的 nm=）：AI 换人看它变没变
    if t.gd == "1" then NET.rgd = true elseif t.gd == "0" then NET.rgd = false else NET.rgd = nil end   -- §104 对方在不在格挡（旧版 = nil）
    AIR.rair, AIR.rvz = AIR.parse(t)                                           -- v0.24.2 对方在不在空中（旧版 = nil）
    NET.rrdy, NET.rquit, NET.rmap = tonumber(t.rdy) or 0, tonumber(t.quit) or 0, t.map  -- v0.13.1 准备 / 退出 / 对方地图
    NET.ratt = t.att                                                                    -- v0.16.0 对方攻击侧属性
    pt = NET.pt("·收·解析字段", pt)
    -- v0.17.5 对方破防：替身只播破防动作（模组自己播，不会被"掐掉本机反应"掐掉），不让它真进破防状态 → 本机不会出处决提示。
    -- 第一次收到只记次数不播（刚连上 / 对方重启）
    local bn, bm = (t.brk or ""):match("^(%d+):([%w_]+)$")
    bn = tonumber(bn)
    if bn then
        if NET.brkIn and bn > NET.brkIn and bm ~= "-" then
            local pupB = puppet()
            local okB = valid(pupB) and not REP.on and playNamed(pupB, bm)
            NET.rbrkAt = tn       -- §104 破防动作优先级高于判定结果 / 预测
            out("◆ 对方破防（第 %d 次）→ 替身播 %s：%s", bn, bm, okB and "已播" or "失败")
        end
        NET.brkIn = bn
    end
    -- §103 对方喝药 → 替身只播喝药动作，不激活喝药技能（不扣药、不回血；血量照旧按 hp=）。第一次收到只记次数
    local mn, mm = (t.med or ""):match("^(%d+):([%w_%-]+)$")   -- 还没喝过 = "0:-"
    mn = tonumber(mn)
    if mn then
        if NET.medIn and mn > NET.medIn and LO.isMedMontage(mm) and not REP.on then
            local okM = playNamed(puppet(), mm)
            out("  对方喝药 %s → 替身 %s", mm, okM and "已播" or "播放失败（本机没有这个动作）")
        end
        NET.medIn = mn
    end
    NET.recvTrv(t, tn)          -- §436 对方的场景互动动作（爬墙 / 翻越…）：替身照播；还在播时不按"在空中"起跳
    pt = NET.pt("·收·破防喝药场景", pt)
    -- §111 对方技能里面换的动作（紫冥剑召唤武器）→ 替身照播（动作自己带召唤 / 伤害的通知）。第一次收到只记次数。
    -- 动作是替身放 DB 时才加载的，表里没有就重扫一次；播过的记进这一招的 f.mon，判定窗口接着等（CHG.keepJudge）
    local sn, sm = (t.sub or ""):match("^(%d+):([%w_%-]+)$")
    sn = tonumber(sn)
    if sn then
        local laser = CHG.isLaserIn(sm)                  -- §139 独眼弓激光的光束 / 松手那一箭
        if NET.subIn and sn > NET.subIn and SHOT.isWire(sm) and not REP.on then      -- §377 羽弓 / 虎炮的一发 / 收招
            local okW, errW = pcall(SHOT.onSub, puppet(), sm, tn)
            if not okW then out("§377 对方出手 %s 处理出错：%s", sm, tostring(errW)) end
        elseif NET.subIn and sn > NET.subIn and SHIELD.isSub(sm) and not REP.on then          -- 11-23 拙壁盾盾反 / 盾推 / 盾冲
            local okZ, errZ = pcall(SHIELD.onSub, p1, puppet(), sm, tn, pktAge)
            if not okZ then out("盾反同步出错：%s", tostring(errZ)) end
        elseif NET.subIn and sn > NET.subIn and CART.isSub(sm) and not REP.on then            -- §434 泥头车力荡四方
            local okC, errC = pcall(CART.onSub, p1, puppet(), sm, tn)
            if not okC then out("力荡同步出错：%s", tostring(errC)) end
        elseif NET.subIn and sn > NET.subIn and LUTE.isSub(sm) and not REP.on then            -- §430 破阵曲每一段
            local okL, errL = pcall(LUTE.onSub, p1, puppet(), sm, tn)
            if not okL then out("§430 破阵曲同步出错：%s", tostring(errL)) end
        elseif NET.subIn and sn > NET.subIn and (laser or LO.isSubMontage(sm)) and not REP.on then
            local pupS = puppet()
            montageByName(sm, true)
            local called, how, skip
            if not laser and sn > NET.subIn + 1 and not PEER.on then GDMG.noteOther("op", "中间漏了召唤动作", tn) end   -- §212 漏掉的可能是锤 / 伞
            if not laser then called, how, skip = ZMX.onSub(pupS, sm, tn) end   -- §119 让替身的技能自己召唤；调成了就不再照播动作（§184 火枪冷却 skip）
            local okS = called or playNamed(pupS, sm)
            if okS and not skip then
                local want, fid = laser and CHG.LASER.name or "GA_Hun_ZiMingJian_New_DB_C", nil
                for id, f in pairs(CHG.fired) do if f.name == want and (not fid or id > fid) then fid = id end end
                if fid then CHG.fired[fid].mon[sm] = true end
                if fid and laser and sm == CHG.LASER.shoot then CHG.fired[fid].shotAt = tn end   -- §139 对方光束照完（松手 / 暗源用完）
            end
            out("  对方技能内动作 %s%s → 替身 %s", sm, sn > NET.subIn + 1 and string.format("（中间漏了 %d 个）", sn - NET.subIn - 1) or "",
                called and how or okS and "已播" or "播放失败（本机没有这个动作）")
        end
        NET.subIn = sn
    end
    pt = NET.pt("·收·技能内动作", pt)
    -- v0.18.3 对方的受击动作 → 替身播同一个（模组自己播的不会被"掐掉本机反应"掐掉）。第一次收到只记次数
    local hn2, ht2 = (t.hr or ""):match("^(%d+):([%w_%.]+)$")
    hn2 = tonumber(hn2)
    if hn2 then
        -- §389 对方只是被点燃 / 流血跳了一下：hr= 不镜像（不播受击、也不记成"对方被打断"）。真刀同一包会带新的中招结果
        local tickHr = DTICK and DTICK.hrSkip and DTICK.hrSkip(t, ht2, tn)
        if NET.hrIn and hn2 > NET.hrIn and LO.isHitMontage(ht2) and not REP.on and not tickHr then
            -- v0.23.1 对方在自己的游戏里真被打出受击 = 他那一刀被打断了：替身正在重放的招式立刻停掉（不淡出），
            -- 不然受击动画盖在上面、伤害窗口还开着，照样砍中玩家
            local busy = puppetAttacking(puppet())
            if busy then
                out("  对方被打断：替身停招 %s（动作 %s）", busy, tostring(cutMontage(puppet())))
            end
            local okH = playNamed(puppet(), ht2)
            NET.lastHrAt, NET.lastHrTag = tn, ht2
            local seekTxt = ""
            if PEER.on and PRED.peerTruth then      -- §527 新版房间：和碰到时的预测对账（猜格挡错了从碰到后那一秒播起受击）
                local pr = PRED.peerTruth("hit", tn)
                if okH and pr.seek then seekTxt = PRED.seek(puppet(), pr.seek) end
            end
            out("  对方受击动作 %s → 替身 %s%s", ht2, okH and "已播" or "播放失败（本机没有这个动作）", seekTxt)
        end
        NET.hrIn = hn2
    end
    DFR.onPkt(t, tn, REP.on)       -- §526 对方的格挡反应动作（只多人替身播）
    MRES.onPkt(t, tn, REP.on)      -- §530 对方回报给我的结果（先排队，发包帧里做）
    pt = NET.pt("·收·受击动作", pt)
    NET.rwc = (t.wc and t.wc ~= "") and t.wc or nil                                     -- v0.17.0 对方手上的 WeaponConfig
    if t.w and t.w ~= "" then NET.rwId = t.w end      -- §456.1 对方武器 ID：走 SetSlotWeapon 那条路时 ST.pupWeapon 不写，DEFANIM 靠它挑大类
    if NET.rwcPin then                                  -- §165.4 切刀斩刚换上的那把，1.5 秒内不让旧的 wc= 换回去
        if NET.rwcPin.draw and NET.rwc == NET.rwcPin.cfg then
            NET.rwcPin = nil
        elseif now() < NET.rwcPin.t then
            NET.rwc = NET.rwcPin.cfg
        else
            NET.rwcPin = nil
        end
    end
    -- v0.26.1 对方武器组的另一把（§76）：真人在组里两把之间切，上一把拿过的不同武器就是另一格。LO.dressOff 给替身装上
    if NET.rwc and NET.rwc ~= NET.rwcCur then
        if NET.rwcCur then NET.rwcOff = NET.rwcCur end
        NET.rwcCur = NET.rwc
    end
    if t.arm == "1" then NET.rarm = true elseif t.arm == "0" then NET.rarm = false else NET.rarm = nil end
    NET.rwcs = (t.wcs and t.wcs ~= "") and t.wcs or nil -- v0.17.4 对方当前的影之武装
    local lvW, lvS = (t.wlv or ""):match("^([^:]*):(.*)$")  -- §148 对方那两把的等级；旧版本 / 本地 AI 没有 = nil，不补
    NET.rlvW, NET.rlvS = tonumber(lvW), tonumber(lvS)
    NET.rwge = t.wge                                    -- §118 对方的武器效果；旧版本 = nil，不动替身
    NET.rzmb = t.zmb                                    -- §349 对方的斩马刀损血增伤；旧版本 / 没这件升级 = nil
    NET.rvd = tonumber(t.vd)                            -- §489 对方身上的斩马刀虚血量；旧版本 / 没拿斩马刀 = nil
    NET.rpas = t.pas                                    -- v0.17.2 对方的天赋 / 饰品被动；没有这个字段（旧版本）= nil，不动替身
    NET.rof = LO.decodeOutfit(t.of)                     -- §109 对方的皮肤；没有这个字段（旧版本 / 本地 AI）= nil，不动替身
    pt = NET.pt("·收·配装字段", pt)

    -- 12-02 拆开计时：以前每个包都读一次本机地图（GetWorld + 全名），多人 / 观战（PEER.on）根本不用；现在只在要提示时、每秒最多读一次
    if not PEER.on and t.map and NET.mapWarned ~= t.map and tn - (NET.mapChkAt or -100) >= 1.0 then
        NET.mapChkAt = tn
        local myMap = mapName(p1)
        if t.map ~= myMap then
            NET.mapWarned = t.map
            out("!! 两边不在同一张地图：本机 %s / 远端 %s。坐标是绝对坐标，替身会出现在奇怪的位置", myMap, t.map)
        end
    end

    local pup = puppet()
    -- 每个"替身 × 武器"组合只试一次，失败也不刷屏。
    -- v0.8.0 实测：只按武器记的话，替身死后 F3 重建，新替身不会再换刀（19:24:30 重建后全程走"武器不匹配"兜底）
    local wKey = valid(pup) and (pathOf(pup) .. "|" .. (t.w or "")) or nil
    if t.w and t.w ~= "" and wKey ~= NET.wTried and valid(pup) then
        NET.wTried = wKey
        if NET.rwc then
            out("对方武器 %s（%s）：用 SetSlotWeapon 只换替身自己的武器组件", t.w, LO.short(NET.rwc))
        elseif not LO.EQUIP_REMOTE then
            out("对方武器 %s：不给替身换装（会连带改掉本机玩家的装备，见 HANDOVER §29），替身出招走武器不匹配兜底", t.w)
        elseif ST.pupWeapon ~= t.w then
            equipWeapon(pup, t.w, "远端武器")
        end
    end

    -- §223.7 武器效果（形态 / 升级）变了：放这个包里的招之前马上同步（以前只每 15 帧一次，刚切混沌形态就出招的第一招赶不上）
    if NET.rwge and NET.rwge ~= NET.wgeNow and valid(pup) and not REP.on then
        NET.wgeNow = NET.rwge
        local okW, errW = pcall(LO.syncWge, pup)
        if not okW and errW ~= LO.wgeErr then LO.wgeErr = errW; out("!! 替身武器效果同步出错：%s", tostring(errW)) end
    end
    pt = NET.pt("·收·换武器效果", pt)
    DDIR.onPacket(t, tn)           -- §421 对方最近一次闪避的方向（要在放这个包的招之前）
    -- 出招事件（evt / list 在 LAT.onPacket 后面已经解析好）
    for _, e in ipairs(list) do
        if e.id > NET.lastEvIn then
            if NET.lastEvIn > 0 and e.id > NET.lastEvIn + 1 then
                out("  !! 事件跳号 %d -> %d（中间 %d 个超过 %.1f 秒没送到，已丢）",
                    NET.lastEvIn, e.id, e.id - NET.lastEvIn - 1, EV_KEEP)
                NET.evLost = NET.evLost + (e.id - NET.lastEvIn - 1)
            end
            NET.lastEvIn = e.id
            NET.evIn = NET.evIn + 1
            -- §104 旧版对方没有 gd= 时的退路：收到架势招 = 开始格挡，收到攻击招 = 不在格挡了
            if e.name:find("_Stance", 1, true) then NET.rStanceAt = tn elseif isAttackAbility(e.name) then NET.rStanceAt = nil end
            if valid(pup) and not REP.on and not AIR.onEvent(p1, pup, e, tn) then   -- v0.24.2 空中招可能先排队
                AIR.fire(p1, pup, e, tn)
            end
        end
    end

    pt = NET.pt("·收·出招", pt)
    DGE.onPacket(t, tn)            -- §118 dg=：对方往哪边翻（出招事件已经在上面放了）
    INF.onPacket(t, tn)            -- §160 inf=：对方身上的异常状态
    CHG.onPacket(t, tn)            -- §92 rel=：对方的蓄力招松手了

    pt = NET.pt("·收·闪避异常蓄力", pt)
    -- 对方对"我的招式"的判定
    local rl = {}
    for id, atk, kind, v in (t.res or ""):gmatch("(%d+):(%d+):(%a+):([%d%.]+)") do
        rl[#rl + 1] = { id = tonumber(id), atk = tonumber(atk), kind = kind, v = tonumber(v) }
    end
    table.sort(rl, function(a, b) return a.id < b.id end)
    NET.resV = NET.resV or {}
    -- v0.23.1：一招只认一个结果号。对方每招只判一次（后几段走"追加命中"，同一个结果号），第二个不同的结果号 = 重复回报：
    -- 2026-11-04 22:42 实测 116 招里 47 招被报了两次（假对手 fake_remote.py 记"已回报"只记 1.5 秒），替身在你收刀后
    -- 又播一次受击、斩马刀吸血补偿也算两次
    NET.resAtk = NET.resAtk or {}
    -- §370 结果号不一定按到达顺序变大：本地 AI（LocalAi.cs）在登记我这招时就给结果号，碰到了 0.1 秒回报、没碰到要等 TouchWait / act= 放完
    -- 才判落空（§351 晚到的改判也沿用老结果号）。以前只收"比收过的都大"的结果号 → 先判完的后一招把前一招的结果整条吃掉：
    -- 玩家日志 mp_probe (24).log 07:02:12 / 07:02:13 紫冥剑 AB（#991 / #994）既没"命中"也没"落空"（AI 血量也没扣，判的是落空）。
    -- 现在按"收过哪些结果号"去重，晚到的照收；比最大的小 RES_OOO 以上的才当旧包
    NET.resSeen = NET.resSeen or {}
    local oldMax = NET.lastResIn
    for _, r in ipairs(rl) do
        if not NET.resSeen[r.id] and r.id > oldMax - NET.RES_OOO then
            NET.resSeen[r.id] = true
            if r.id < NET.lastResIn then
                NET.resLate = (NET.resLate or 0) + 1
                if NET.resLate <= 20 or NET.resLate % 50 == 0 then
                    out("§370 我第 #%d 招的结果 #%d（%s）比后面的招晚到（已收到 #%d），照收（第 %d 次；以前会被丢掉）",
                        r.atk, r.id, RES_NAME[r.kind] or r.kind, NET.lastResIn, NET.resLate)
                end
            end
            if r.id > NET.lastResIn then NET.lastResIn = r.id end
            local first = NET.resAtk[r.atk]
            if first and first ~= r.id then
                NET.resDup = (NET.resDup or 0) + 1
                out("  !! 我第 #%d 招又收到一个结果 #%d（%s，先前是 #%d），重复回报，忽略（第 %d 次）",
                    r.atk, r.id, RES_NAME[r.kind] or r.kind, first, NET.resDup)
            else
                NET.resAtk[r.atk], NET.resAtk[r.atk - 300] = r.id, nil
                NET.resV[r.id] = r.v
                applyRemoteResult(p1, r)
                if r.kind == "hit" and not PEER.on and DSTAT then DSTAT.hit(r.atk, r.v, tn) end     -- §342 招式伤害统计
            end
        elseif r.kind == "hit" and NET.resV[r.id] and r.v > NET.resV[r.id] + 0.5 then
            -- v0.17.3：同一招后几段的伤害由对方累加进同一条结果（见 netJudge）
            out("◆ 你的第 #%d 招追加命中 -%.0f（这招累计 -%.0f）", r.atk, r.v - NET.resV[r.id], r.v)
            LO.zmHeal(p1, r.atk, r.v - NET.resV[r.id])
            NET.resV[r.id] = r.v
            if not PEER.on and DSTAT then DSTAT.hit(r.atk, r.v, tn) end                                -- §342
        end
    end
    for k = math.max(1, oldMax - NET.RES_OOO), NET.lastResIn - NET.RES_OOO do NET.resV[k], NET.resSeen[k] = nil, nil end   -- §370 窗口外的清掉

    pt = NET.pt("·收·判定结果", pt)
    -- 替身血量以对方回报为准（本机砍替身掉的血只是预测，会被这里覆盖）
    local rhp, rhpm = tonumber(t.hp), tonumber(t.hpm)
    -- 12-02 拆开计时：对方血量 / 上限和上一包一样时，每 HP_EVERY 包才核对一次替身血量（本机掉的血驱动那边每拍照样补回）
    local hpSame = rhp ~= nil and rhp == NET.remoteHp and rhpm == NET.remoteHpm
    NET.hpChkN = hpSame and ((NET.hpChkN or 0) + 1) % 4 or 0
    if valid(pup) and rhp and rhp >= 0 and NET.hpChkN == 0 then
        TOUCH.harvest(pup, tn)                        -- §357 改血量 / 上限之前先把没看到的掉血记成碰到
        if rhpm and rhpm > 0 and math.abs((attrOf(pup, "Health_Max") or 0) - TOUCH.localHp(rhpm)) > 1 then setAttr(pup, "Health_Max", TOUCH.localHp(rhpm)) end   -- §207 本地 AI 临时加的那份带上
        local c = hpOf(pup)
        local full = TOUCH.fullOn()                   -- §301 本地 AI 交手中：替身本机写满，不写 AI 剩血
        local want = full and TOUCH.localHp(NET.remoteHpm) or TOUCH.localHp(rhp)
        if c and c > 0 and math.abs(c - want) > 1 then
            if rhp > 0 then setAttr(pup, "Health", want); ST.pupHpSeen = want end   -- §107 校正不算碰到
            if not full and NET.remoteHp ~= rhp then out("替身血量按对方回报校正 %.0f -> %.0f", c - (TOUCH.headNow or 0), rhp) end
        end
        if full and NET.remoteHp ~= rhp then out("替身血量按对方回报校正 %.0f -> %.0f（本地 AI：替身本机保持满血量，§301）", NET.remoteHp, rhp) end
        if rhp <= 0 and (NET.remoteHp or 1) > 0 then out("◆ 对方阵亡（回报 hp=0）") end
        NET.remoteHp = rhp
    end
    -- v0.24.0 对手血条（OPPBAR）用：最大血量、对方自己的杀气 / 杀气上限（旧版没有 sh= = 血条杀气不动）
    if rhpm and rhpm > 0 then NET.remoteHpm = rhpm end
    -- §276（移植 0.33 分支 §269.3）杀气改走 sq=：§174 的身份字段也叫 sh=（SteamID 哈希），联机程序发包前把游戏的 sh= 整行删掉、换成身份那行 →
    -- §174 起对方的杀气从来没到过（黄条一直是替身自己的、每 10 帧补满 = 一直满）。不读 t.sh：那是身份哈希，全数字时会被当成杀气
    NET.rsh, NET.rshm = tonumber(t.sq), tonumber(t.shm)
    NET.rsqp = t.sqp == "1"         -- §353 本地 AI：交手中替身杀气按游戏自己的（不补满），AI 跟着 psq= 走
    if not PEER.on and NET.rai and valid(pup) then
        local epoch = tonumber(t.trainChiEpoch)
        local refillChi = epoch and NET.trainChiEpoch and epoch ~= NET.trainChiEpoch
        if NET.rtrainAiChi or NET.rtrainChi == "locked" or (NET.rtrainChi == "refill" and refillChi) then
            local mx = attrOf(pup, "Shachi_Max")
            if mx then setAttr(pup, "Shachi", mx) end
        elseif NET.rtrainChi == "empty" and NET.fighting() then
            setAttr(pup, "Shachi", 0)
        end
        if TRAINCTX then TRAINCTX.emptyBreak(pup) end
        if TRAINCTX and TRAINCTX.packet then
            local okP, errP = pcall(TRAINCTX.packet, pup, tn)                     -- §456 杀气损耗后不恢复 / 精纯杀气、暗源数量
            if not okP and not TRAINCTX.packetErr then TRAINCTX.packetErr = true; out("!! §456 木桩资源出错：%s", tostring(errP)) end
        end
        NET.trainChiEpoch = epoch
    elseif not PEER.on then NET.trainChiEpoch = nil end
    -- §223.6 观战替身：判定结果在 applyRemoteResult / LO.zmHeal 里自己不做；下面的房间设置照记（记进这个替身自己那份，
    -- NET.flag / resOf / accBanOf 观战时按主机那一路记下的，两个替身都按主机的规则，同真实对局）；会对外要东西 / 改共用状态的跳过
    pt = NET.pt("·收·血量杀气", pt)
    NET.recvRules(t)
    pt = NET.pt("·收·房间规则", pt)
    NET.ruleScope(false)
end

local PUPPET_NO_LOCAL_DAMAGE = false
return AIR, netSend, netRecv, PUPPET_NO_LOCAL_DAMAGE
end
