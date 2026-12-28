-- base_room.lua —— 12-08 §522（docs/SHARED_BASE_1208.md 包 3）：替身 / 房间辅助，多人 / 观战 / 对决各写一份的合成一份，放基础包（全局表，主代码块的 local 已满）：
--   PUPPOOL   —— 3a 替身池（生成 / 复用、藏起、阵营；引擎那几步在适配层 G.pupSpawn …）+ 3h 记"最后一次生成替身的时刻"（饰品去重时间窗，任何玩法生成都算）
--   BARCLAIM  —— 3c Boss 血条认领：注册（2 秒一次）、两条认领到同一个控件时谁让、第二条等第一条认领好再注册
--   MOBBAR    —— 12-26 §558 怪物替身的 Boss 血条（别人那台跑真怪、这台只有停了 AI 的替身时用）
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

-- ---------------------------------------------------------------- §558 怪物替身的 Boss 血条
-- 游戏的 HUD 只在 Boss 进战斗时（GameplayEvent.InCombat.BossCombat）自己注册血条；替身停了 AI、从不进战斗 → 这台一直没有血条。
-- 这里替它注册。§558.1（12-26 实测）给替身注册出来的血条 Character 是空的（和 1v1 替身那条一样）：不能只认"绑着这只怪"的，
-- 名字、杀气也不会自己来 → 认空的那条，血量 / 名字 / 杀气都由这里写。几只一起上时一次只等一条，免得认串。
-- h = 调用方给这只怪的一张空表（换一只怪就换一张）；frac = 0–1；label = 日志里的名字；name = 血条上写的名字（不给 = label）
MOBBAR = { CHECK = 1.0, WAIT = 0.3, RETRY = 2.0, TRIES = 5, SH_SEC = 0.2, held = setmetatable({}, { __mode = "k" }), lent = {}, turn = nil, turnEnd = -1e9 }
local rawBarOf, rawSweep, rawHide = G.bossBarOf, G.bossBarSweep, G.bossBarHide
local function heldBars(t)
    for h, bar in pairs(MOBBAR.held) do if h.bar and valid(bar) then t[#t + 1] = bar end end
    return t
end
-- 对手 / 观战那几处也认空血条、还会把没人认领的空血条收起来：把怪的血条从他们那边除开；他们认走的空血条也记下，怪这边不碰
local function withHeld(list)
    local t = {}
    if type(list) == "table" and not valid(list) then for _, x in pairs(list) do t[#t + 1] = x end elseif list ~= nil then t[1] = list end
    return heldBars(t)
end
if rawBarOf then
    G.bossBarOf = function(actor, blank, skip)
        if not blank then return rawBarOf(actor, blank, skip) end
        if next(MOBBAR.held) then skip = withHeld(skip) end
        local bar = rawBarOf(actor, blank, skip)
        if bar then MOBBAR.lent[tostring(G.pathOf(bar))] = { bar = bar, a = actor } end
        return bar
    end
end
if rawSweep then
    G.bossBarSweep = function(hud, keep)
        if next(MOBBAR.held) then keep = withHeld(keep) end
        return rawSweep(hud, keep)
    end
end
if rawHide then
    G.bossBarHide = function(actor, hud)
        for k, x in pairs(MOBBAR.lent) do if not valid(x.a) or G.sameObj(x.a, actor) then MOBBAR.lent[k] = nil end end
        return rawHide(actor, hud)
    end
end
local function letGo(h)
    h.bar = nil
    MOBBAR.held[h] = nil
end
-- 自己刚注册的那条（空的）。last = 最后一次了，别人记着的也不让了（可能是早就不用的）
local function blankBar(a, last)
    local skip = heldBars({})
    if not last then for _, x in pairs(MOBBAR.lent) do if valid(x.bar) and valid(x.a) then skip[#skip + 1] = x.bar end end end
    return rawBarOf(a, true, skip)
end
-- ex（12-27）= 主人那边报来的 { shield = 0–1 或 nil（没盾）, shachi = 0–1 }；没有 ex（对方是旧版）= 杀气用这台替身自己的、不管盾
function MOBBAR.step(h, a, tn, frac, label, name, ex)
    if tn >= (h.checkAt or -1e9) then
        h.checkAt = tn + MOBBAR.CHECK
        local hud = G.hudLayout()
        if not hud then return false end
        if h.hud and not G.sameObj(hud, h.hud) then      -- 换了 HUD：旧的撤掉，在新的上重来
            G.bossBarHide(a, h.hud)
            letGo(h)
            h.hud, h.tryAt, h.tries = nil, nil, 0
        end
        h.tries = h.tries or 0
        if h.bar then
            local c = G.bossBarChar(h.bar)
            if c and not G.sameObj(c, a) then letGo(h); h.tryAt = nil      -- 后来绑上了别的怪：自己那条还在，重新找
            elseif h.tries < MOBBAR.TRIES and not G.bossBarListed(h.bar) then letGo(h); h.tryAt, h.lost = nil, true
            else h.own, h.hp, h.sh, h.named, h.shield = c ~= nil, nil, nil, nil, nil end      -- 每秒整个重写一次：控件初始化晚了会把写过的盖掉
        end
        if not h.bar then
            local b = not h.lost and rawBarOf(a) or nil      -- 游戏自己注册过的也直接用
            local bound = b ~= nil
            if not b and MOBBAR.turn == h and not h.lost then b = blankBar(a, h.tries >= MOBBAR.TRIES) end
            if b then
                h.bar, h.own, h.hud, h.hp, h.sh, h.shAt, h.named, h.shield, h.shUp = b, bound, hud, nil, nil, nil, nil, nil, nil
                MOBBAR.held[h] = b
                if MOBBAR.turn == h then MOBBAR.turn = nil end
                out("怪物替身血条：%s 有了（注册 %d 次%s）", label, h.tries, bound and "" or "，没绑怪，由模组写")
            elseif h.tries < MOBBAR.TRIES then
                h.checkAt = tn + MOBBAR.WAIT
                if tn >= (h.tryAt or -1e9) and (MOBBAR.turn == nil or MOBBAR.turn == h or tn >= MOBBAR.turnEnd) then
                    MOBBAR.turn, MOBBAR.turnEnd = h, tn + MOBBAR.RETRY + MOBBAR.WAIT * 2
                    h.tryAt, h.tries, h.lost = tn + MOBBAR.RETRY, h.tries + 1, nil
                    G.bossBarHide(a, hud)
                    local ok, err = G.bossBarShow(a)
                    h.hud = hud
                    if not ok then out("!! 怪物替身血条：%s 注册失败：%s", label, tostring(err)) end
                end
            elseif not h.gaveUp then
                h.gaveUp = true
                if MOBBAR.turn == h then MOBBAR.turn = nil end
                out("!! 怪物替身血条：%s 注册了 %d 次都找不到控件", label, h.tries)
                for _, l in ipairs(G.bossBarDiag(a)) do out("  %s", l) end
            end
        end
    end
    if not h.bar then return false end
    local v
    if not h.hp or math.abs(frac - h.hp) > 0.0005 then h.hp = frac; v = { hp = frac } end
    if not h.own then
        if not h.named then h.named = true; v = v or {}; v.name = name or label end
        if ex and ex.shachi then
            if not h.sh or math.abs(ex.shachi - h.sh) > 0.004 then h.sh = ex.shachi; v = v or {}; v.sh = ex.shachi end
        elseif tn >= (h.shAt or -1e9) then
            h.shAt = tn + MOBBAR.SH_SEC
            local sc, sm = tonumber((G.attrOf(a, "Shachi"))), tonumber((G.attrOf(a, "Shachi_Max")))
            local p = sc and sm and sm > 0 and math.max(0, math.min(1, sc / sm)) or nil
            if p and (not h.sh or math.abs(p - h.sh) > 0.005) then h.sh = p; v = v or {}; v.sh = p end
        end
    end
    if ex then      -- 盾：盖住杀气的那条蓝条
        local s = ex.shield or false
        if s and (not h.shield or math.abs(s - h.shield) > 0.004) or not s and h.shUp then
            v = v or {}
            v.shield, v.shieldNew = s, not h.shUp
            h.shUp = s ~= false
            if s and not h.shLogged then h.shLogged = true; out("怪物替身血条：%s 开盾了，蓝条 %.0f%%", label, s * 100) end
        end
        h.shield = s
    end
    if v then G.bossBarSet(h.bar, v) end
    return true
end
-- 怪死了 / 收掉之前调；a 不在了给 nil（只放掉认领，控件由游戏收）
function MOBBAR.off(h, a)
    if not h then return end
    if h.hud and a then G.bossBarHide(a, h.hud) end
    if MOBBAR.turn == h then MOBBAR.turn = nil end
    letGo(h)
end

-- ---------------------------------------------------------------- 3c 队友替身打怪的倍率
-- 12-27 双开实测：替身是 AI 控制的，游戏按"怪打怪"算它的伤害 = 玩家的（怪现在的最大血量 ÷ 它 1 级的最大血量）倍，几十到上百倍。
-- 血由模组还原看不出来，杀气没还原 → 队友打两下 Boss 就破防，整场站着挨打、从不格挡。
-- 这种算法不看出手者的攻击力（写成几十分之一照样扣那么多），只认"造成伤害"的系数 → 替身是玩家方（打不到我）时把这几项除掉这个倍数，
-- 实测每下和我自己打的一样。敌对的替身（六十六天）同一个数也用来打我：除掉的同时把攻击力乘回来，打我不变（打怪不看攻击力）。
-- 攻击力是放招那一刻拍下的、系数是砍中时才读：倍数变大马上换（中途那刀只会偏轻），变小 / 不用了要等他 IDLE 秒没出招（不然那刀大几十倍；召唤的剑客、留在场上的飞行物都带着放招时的攻击力，所以等 30 秒，多压一会儿打我还是不变）。每类伤害只能压一个总系数，再压分项（利器 / 火…）就除了两遍。
-- src = 玩法给的函数：返回替身正在打的怪该除多少（没有怪 = nil）
MOBDIV = { src = nil, SEC = 0.5, IDLE = 30.0, box = {}, KEYS = { DealtReductionMultiplier_Physical = true, DealtReductionMultiplier_Elemental = true,
    DealtReductionMultiplier_ElementalAccumulation = true, DealtReductionMultiplier_ImpactShachi = true,
    DealtReductionMultiplier_DefenceShachi = true, DealtReductionMultiplier_ReflectShachi = true } }
-- 真实伤害没有系数可压（12-27 实测：琵琶一下 126 变成满血 850）→ 带真实伤害的招攻击力不乘回来：只有琵琶、远程影武处决，拙壁盾只有杀气那份是
-- 返回 扣血要不要照原样, 扣杀气要不要照原样
function MOBDIV.raw(name)
    if not name then return false, false end
    if name:find("Lute", 1, true) or name:find("Execution", 1, true) then return true, true end
    return false, name:find("ZhuoBiDun", 1, true) ~= nil
end
function MOBDIV.rawKey(name) local a, b = MOBDIV.raw(name); return (a and 2 or 0) + (b and 1 or 0) end
-- 返回 除多少, 攻击力乘多少（只有敌对的替身才 > 1）
function MOBDIV.of(pup, key)
    if not MOBDIV.src then return 1, 1 end
    local t, b = os.clock(), MOBDIV.box[key]
    if b and t - b.at < MOBDIV.SEC then return b.v, b.up end
    if not b then
        local n = 0
        for _ in pairs(MOBDIV.box) do n = n + 1 end
        if n > 32 then MOBDIV.box = {} end
    end
    local ok, v = pcall(MOBDIV.src, pup)
    v = math.max(0.05, ok and tonumber(v) or 1)      -- 小于 1 = 怪的血被调低了（难度），替身打出来反而偏轻，同样补回去
    local up = 1
    if G.factionName(pup) ~= "Faction.Player" then
        if not (BAL and BAL.active and BAL.active()) then return 1, 1 end      -- 不知道他在放哪招，分不出真实伤害 → 照旧
        local st = PEER and PEER.ST
        if b and b.up > v and st and st.pupAtkAt and now() - st.pupAtkAt < MOBDIV.IDLE then v = b.up end
        up = v
    end
    MOBDIV.box[key] = { at = t, v = v, up = up }
    return v, up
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
