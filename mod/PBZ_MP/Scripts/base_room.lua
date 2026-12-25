-- base_room.lua —— 12-08 §522（docs/SHARED_BASE_1208.md 包 3）：替身 / 房间辅助，多人 / 观战 / 对决各写一份的合成一份，放基础包（全局表，主代码块的 local 已满）：
--   PUPPOOL   —— 3a 替身池（生成 / 复用、藏起、阵营；引擎那几步在适配层 G.pupSpawn …）+ 3h 记"最后一次生成替身的时刻"（饰品去重时间窗，任何玩法生成都算）
--   BARCLAIM  —— 3c Boss 血条认领：注册（2 秒一次）、两条认领到同一个控件时谁让、第二条等第一条认领好再注册
--   OHTAG     —— 3d 头顶名字 / 血条：建（建不起来隔几秒再试）、只在数变了（或隔一阵强制）时写、每帧投到头顶
--   ROOMKEEP  —— 3e 替身低血补满、"多久没包算藏 / 算走了"（阈值各调用方传自己的）
--   PRESS2 / FOLLOWHOST —— 3f "连按两次 F1"、跟到房主那里（在哪、离远没有、隔几秒提醒一次）
--   ROSTER    —— 3g 房间名单串（联机程序给的 mpl = "1:名字,2:名字"）解析、取昵称、AI 加 [AI]
-- 玩法经 BASEX.multiCtx / driverCtx 的 pool / barClaim / ohTag / roomKeep / press2 / followHost / roster 拿；老基础包没有 = 玩法退回自己的。
-- 规矩：只搬家 / 合并，数值和时机各调用方照旧传自己的。
return function(P__)
local out, G, valid, now = P__.out, P__.G, P__.valid, P__.now

-- ---------------------------------------------------------------- 3a / 3h 替身池
-- store = 调用方自己的表（多人 MP.store / 观战 SP.store），key 也是调用方自己的（各玩法各自的 key 空间，互不相碰）
PUPPOOL = { spawnAt = nil, ACC_WIN = 5.0 }
-- 生成 / 复用一个替身（opt 同 G.pupSpawn：what = 日志说法，place = 摆不上就先不用）。生成到了就记一下时刻（3h）
function PUPPOOL.spawn(store, key, pos, opt)
    if not G.pupSpawn then return nil end
    local pup, ctl, placed = G.pupSpawn(store, key, pos, opt)
    if valid(pup) then PUPPOOL.spawnAt = now() end
    return pup, ctl, placed
end
function PUPPOOL.hide(pup) if G.pupHide then G.pupHide(pup) end end
function PUPPOOL.faction(pup, want) return G.pupFaction and G.pupFaction(pup, want) or false end
function PUPPOOL.relation(a, b) return G.pupRelation and G.pupRelation(a, b) or "?" end
-- 3h 饰品去重（base_acc ACC.dedupe，§170.4：替身生成那一刻游戏会给你的饰品效果多挂一份）只在"刚生成过替身"的 win 秒里做。
-- 以前只有多人自己记（NETP.spawnAt，MP.accSkip），基础包反过来问多人；现在基础包自己记最后一次生成（任何玩法、观战也算），
-- 多人那份（老多人 mod 还在记）也看，取晚的那个。只在多人联机开着（不是混战原型）时才跳过，同原来。返回 true = 这一秒不用去重
function PUPPOOL.accSkip(tn, win)
    local m = BASEHOOK and BASEHOOK.mp
    local np = m and m.netp
    if not (np and np.on and not m.on) then return false end
    local at = math.max(PUPPOOL.spawnAt or -100, tonumber(np.spawnAt) or -100)
    return tn - at > (win or tonumber(m.ACC_WIN) or PUPPOOL.ACC_WIN)
end

-- ---------------------------------------------------------------- 3c Boss 血条认领
BARCLAIM = { WAIT_FIRST = 6.0 }
-- 还没注册：到点（2 秒一次）给替身注册一条 Boss 血条（G.bossBarShow）。返回 true = 这一拍是"注册"那一步（调用方这拍到此为止）；
-- 已注册 = false。hud = 也记下注册时在屏幕上的 HUD（多人：换图后旧 HUD 判断用）。label = 日志开头（"混战原型" / "观战原型"）
function BARCLAIM.register(s, tn, label, hud)
    if s.barReg then return false end
    if tn < (s.barTryAt or 0) then return true end
    s.barTryAt = tn + 2.0
    local ok, err = G.bossBarShow(s.pup)
    s.barReg = ok
    if hud then s.barHud = ok and G.hudLayout and G.hudLayout() or nil end
    out("%s %s 血条：RegisterBossHPBar %s", label, s.tag, ok and "成功" or tostring(err))
    return true
end
-- §450 几条 Boss 血条认领到同一个控件：控件绑的是谁（Character）谁留着；看不出来就后面那位放掉（清认领、下一拍重找，注册不撤）
function BARCLAIM.dedupe(bosses)
    for i = 1, #bosses do
        for j = i + 1, #bosses do
            local a, b = bosses[i], bosses[j]
            if valid(a.bar) and valid(b.bar) and G.sameObj(a.bar, b.bar) then
                local c = G.bossBarChar and G.bossBarChar(a.bar)
                local lose = (c and G.sameObj(c, b.pup)) and a or b
                out("§450 %s 和 %s 认领到同一条血条 %s（绑的 %s），%s 放掉重找", a.tag, b.tag, G.short(G.pathOf(a.bar)),
                    c and G.short(G.pathOf(c)) or "看不出", lose.tag)
                lose.bar, lose.barMiss, lose.barKey = nil, 0, nil
            end
        end
    end
end
-- §450 先给第一位注册、认领到了再给第二位注册（同一拍注册两条，先认领的人会拿到对方那条还没绑角色的）；
-- 第一位 wait 秒（不给 = WAIT_FIRST）还没认领到就不等了。已经注册过的照常认领 / 刷新
function BARCLAIM.gate(bosses, i, tn, wait)
    local first = bosses[1]
    if i == 1 or #bosses < 2 or not first then return true end
    if valid(first.bar) then first.barWaitAt = nil; return true end
    local b = bosses[i]
    if b.barReg then return true end
    first.barWaitAt = first.barWaitAt or tn
    return tn - first.barWaitAt >= (wait or BARCLAIM.WAIT_FIRST)
end

-- ---------------------------------------------------------------- 3d 头顶名字 / 血条
OHTAG = { UP = 120.0 }
-- 建头顶界面（还没有 / opt.checkW 时界面控件也失效了）：建不起来别每帧重试（opt.every 秒一次，opt.tryKey = 记时刻的字段名），
-- opt.gate() = 一帧一个名额（轮不到不记时间）；opt.withBar = 带血条；opt.made(tag) = 建好了（写日志）。返回 tag 或 nil
function OHTAG.ensure(s, pc, tn, opt)
    local tag = s.nameTag
    if tag and (not opt.checkW or valid(tag.w)) then return tag end
    local key = opt.tryKey or "tagTryAt"
    if tn < (s[key] or 0) then return tag end
    if opt.gate and not opt.gate() then return tag end
    s[key] = tn + (opt.every or 5.0)
    s.nameTag = G.nameTagNew(pc, opt.withBar)
    if s.nameTag and opt.made then opt.made(s.nameTag) end
    return s.nameTag
end
-- 只在显示的东西变了（key 不同）或隔 force 秒（不给 = 0.5）强制时写：fn(变了没有, 强制没有)。返回 写了没有
function OHTAG.write(s, tn, key, fn, force)
    local f = tn - (s.ohAt or -100) >= (force or 0.5)
    if key == s.ohKey and not f then return false end
    local changed = key ~= s.ohKey
    s.ohKey, s.ohAt = key, tn
    fn(changed, f)
    return true
end
-- 名字：同一个界面上字没变就不写（G.nameTagSet 自己也比，这里省一次调用）
function OHTAG.name(tag, text)
    if not tag or tag.ohName == text then return end
    tag.ohName = text
    G.nameTagSet(tag, text)
end
-- 投到头顶：l = 替身位置（nil / hide = 藏），up = 往上多少（不给 = UP）
function OHTAG.place(tag, pc, l, up, hide)
    G.nameTagPlace(tag, pc, (l and not hide) and { X = l.X, Y = l.Y, Z = l.Z + (up or OHTAG.UP) } or nil)
end

-- ---------------------------------------------------------------- 3e 低血补满 / 在线超时
ROOMKEEP = {}
-- 替身血量低于上限 × hpK 就补满（直接写 Health），shK 给了杀气低于上限 × shK 也补满。返回 补了血没有
function ROOMKEEP.refillLow(a, hpK, shK)
    local did = false
    local hp, mx = G.attrOf(a, "Health"), G.attrOf(a, "Health_Max")
    if hp and mx and hp < mx * hpK then G.setAttr(a, "Health", mx); did = true end
    if shK then
        local sm, sc = G.attrOf(a, "Shachi_Max"), G.attrOf(a, "Shachi")
        if sm and sc and sc < sm * shK then G.setAttr(a, "Shachi", sm) end
    end
    return did
end
-- 多久没包：超过 drop 秒 = "drop"（收掉），超过 idle 秒 = "idle"（藏起来），不然 "live"。drop 不给 = 不算走
function ROOMKEEP.online(lastAt, tn, idle, drop)
    local age = tn - (lastAt or 0)
    if drop and age > drop then return "drop" end
    if idle and age > idle then return "idle" end
    return "live"
end

-- ---------------------------------------------------------------- 3f 连按两次 / 跟到房主那里
PRESS2 = {}
-- st 里记"上一次按的是哪种、什么时候"（字段名默认 kind / at，可以换成调用方原来的）：sec 秒内同一种第二次 = true（清掉记录），
-- 不然记下这一次 = false。多人 f1Arm（MP.armKind / armAt，3 秒）、对决 f1ArmCheck（DUEL.f1Arm，3 秒）都是这个
function PRESS2.hit(st, kind, tn, sec, kk, ak)
    kk, ak = kk or "kind", ak or "at"
    if st[kk] == kind and st[ak] and tn - st[ak] <= sec then st[kk], st[ak] = nil, nil; return true end
    st[kk], st[ak] = kind, tn
    return false
end
-- 只记时刻的那种（基础包 MAPGO.armAt / farArmAt，5 秒）
function PRESS2.field(t, key, tn, sec)
    if t[key] and tn - t[key] <= sec then t[key] = nil; return true end
    t[key] = tn
    return false
end
FOLLOWHOST = {}
-- 房主在哪、我要不要过去：o = { hmap, hpos = 房主的地图 / 位置, mine = 我的地图, loc = function() 我的位置,
--   sameHold = function() 同一张图时玩法说先别管（多人：开着观战镜头）}。返回 { cross = 别的图, map, pos, dist = 同图时离多少米 } 或 nil
-- "什么时候根本不传"（对局中上场的人、房主自己、切图中……）各玩法自己先判断，再调这里
function FOLLOWHOST.target(o)
    if not (o.hmap and o.hpos and o.mine) then return nil end
    if o.hmap ~= o.mine then return { cross = true, map = o.hmap, pos = o.hpos } end
    if o.sameHold and o.sameHold() then return nil end
    local l = o.loc and o.loc()
    if not l then return nil end
    return { cross = false, map = o.hmap, pos = o.hpos, dist = math.sqrt((l.X - o.hpos.X) ^ 2 + (l.Y - o.hpos.Y) ^ 2) / 100.0 }
end
-- 传过去的落点只能用对方站稳过的地方（跳着 / 下落 / 被击飞时发来的坐标在半空，落在虚空上方或墙里会生不出角色，还写进自动存档）。
-- 每收到一包调一次，st = 上次返回的；st.pos = 最近一次连续站在地上 STAND_SEC 秒以上时的位置（没有 = 还不能传）
FOLLOWHOST.STAND_SEC, FOLLOWHOST.STAND_JUMP = 0.3, 500.0
function FOLLOWHOST.stand(st, pos, air, map, tn)
    if not st or st.map ~= map or tn < (st.at or tn) then st = { map = map } end      -- 换图 / 换世界时钟归零：重新认
    local l = st.last
    if l and (l.X - pos.X) ^ 2 + (l.Y - pos.Y) ^ 2 + (l.Z - pos.Z) ^ 2 > FOLLOWHOST.STAND_JUMP ^ 2 then st.pos, st.since = nil, nil end      -- 一下挪了 5 米：传送 / 换了人
    st.last, st.at = { X = pos.X, Y = pos.Y, Z = pos.Z }, tn
    if air then st.since = nil
    else
        st.since = st.since or tn
        if tn - st.since >= FOLLOWHOST.STAND_SEC then st.pos = { X = pos.X, Y = pos.Y, Z = pos.Z, yaw = pos.yaw } end
    end
    return st
end
-- 离远 = 别的图 / 同图超过 near 米。返回 离远没有, tt
function FOLLOWHOST.far(tt, near)
    if not tt then return false, nil end
    return (tt.cross or tt.dist > near) == true, tt
end
-- 离远期间隔 every 秒提醒一次（st[key] 记上次提醒的时刻，默认 nagAt）。返回 这次要不要提醒
function FOLLOWHOST.nag(st, tn, every, key)
    key = key or "nagAt"
    if st[key] and tn - st[key] <= every then return false end
    st[key] = tn
    return true
end

-- ---------------------------------------------------------------- 3g 名单
ROSTER = {}
-- 名单串里的 pid（按出现顺序，空名字也算）
function ROSTER.pids(mpl)
    local list = {}
    for idStr in (mpl or ""):gmatch("(%d+):") do list[#list + 1] = tonumber(idStr) end
    return list
end
-- pid 在名单串里的昵称（第一个不空的；没有 = nil）
function ROSTER.nick(mpl, pid)
    for idStr, n in (mpl or ""):gmatch("(%d+):([^,]*)") do
        if tonumber(idStr) == pid and n ~= "" then return WORDS and WORDS.mask(n) or n end
    end
    return nil
end
-- AI 的名字前面加 [AI]（已经有就不加；空名字 = "[AI]"）
function ROSTER.ai(nm, isAi)
    if type(nm) ~= "string" then nm = "" end
    if isAi and nm:sub(1, 4) ~= "[AI]" then return nm == "" and "[AI]" or ("[AI] " .. nm) end
    return nm
end
-- 12-08 §523：房里除了我没别人（rows = 名单行 { pid = … }，同 mp.roster()；里武林 12-06 一个人时不发周期消息用它）。
-- 基础包自己的可靠消息（REL）没接这个：REL 是逐条等确认 / 补发，房里没人时哪些能跳过要逐条核对，不是明显安全（HANDOVER §523）
function ROSTER.alone(rows, me)
    for _, row in ipairs(rows or {}) do
        local pid = tonumber(row.pid)
        if pid and pid ~= me then return false end
    end
    return true
end
end
