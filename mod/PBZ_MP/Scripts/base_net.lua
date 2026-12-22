-- base_net.lua —— 从 main.lua 原样搬出来的一段：网络（收发包、状态包）（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local NET_DIR, NET, MATCH, out, G, full, pathOf, valid = P__.NET_DIR, P__.NET, P__.MATCH, P__.out, P__.G, P__.full, P__.pathOf, P__.valid
local rawProp, shortName, eachArr, getP1, puppet, attrOf, setAttr, ascOf = P__.rawProp, P__.shortName, P__.eachArr, P__.getP1, P__.puppet, P__.attrOf, P__.setAttr, P__.ascOf
local tagsOf, fileWrite, fileReadKV = P__.tagsOf, P__.fileWrite, P__.fileReadKV
-- ============================================================ 网络（文件邮箱 → sidecar.py → UDP）

-- 协议 v2（纯文本 key=value，一行一个；sidecar.py 原样转发）：
--   v=2 seq=<包序号> map=<地图> x y z yaw vx vy w=<武器ID> ev=<编号:技能名,...>
-- ev 带最近 EV_KEEP 秒内的全部技能事件，每个包都重复发 —— 丢一两个包也不会漏招；接收方按编号去重。
-- v0.6.2 的结论：伤害挂在技能上，所以同步的是"激活了哪个技能"，不是动画。
local EV_KEEP = 1.5

-- 房间设置的"我是客机"判定：除了联机程序写的 role=client，还要看 MATCH.role。
-- session.txt 每 0.5 秒才刷新一次、main.lua 的 lobbyStep 每 30 tick 才读一次，主机的第一个状态包经常比它早 1 帧到 1 秒；
-- followHost 又正好在这个窗口里开局、把 MATCH.dmPct / flags / res / toWin 定死一整场（§243 复测 95 回合全是客机自己的
-- 40% / 武器平衡 / 标准数值；11-11 15:34 / 18:23 / 19:07）。followHost 先设 MATCH.role 再取规则，所以这里的每个取规则
-- 的地方都认 MATCH.role == "client"，不再被 session.txt 的延迟坑；11-11 之前的普通情况（session 已经是 client）不变。
-- v0.25.0 对手血条显示档位（房间设置，HANDOVER §73）：2 = 血量 + 杀气，1 = 只显示血量，0 = 不显示。
-- 主机说了算：主机用自己的设置，客机按主机状态包里的 bar= 走（主机是旧版、没有 bar= → 2，同 v0.24）。
-- 生效档位不到 2 时两边都不发杀气（sh=-1），改模组的客机也拿不到；血量对局要用，照发
NET.BAR_FILE, NET.barCfg, NET.rbar = NET_DIR .. "/oppbar.txt", 2, nil
function NET.barLoad()
    local t = fileReadKV(NET.BAR_FILE)
    local m = t and tonumber(t.bar)
    if m == 0 or m == 1 or m == 2 then NET.barCfg = m end
end
function NET.barSet(m)
    NET.barCfg = m
    fileWrite(NET.BAR_FILE, "bar=" .. m .. "\n")
end
function NET.barMode()
    -- §295 多人房 / 对决：按对局主机的（NET.ruleClient：非多人房 = 原来的判断，多人房 = 不是对局主机）
    if NET.ruleClient and NET.ruleClient() then return NET.rbar or 2 end
    if not NET.ruleClient and (MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client") then return NET.rbar or 2 end
    return NET.barCfg
end
-- §276（移植 0.33 分支 §269.1）主机下场（§141.8）时两位选手都是客机，以前谁都不开局（两人准备了也不开战）。主机的联机程序转发时给第一位带 rly=h：
-- 第一位代主机开局 / 判回合 / 发 mt=（规矩照收到的包里主机的那份，NET.dmgPct 等客机读法不变），第二位照常跟随。主机回来打（包里没 rly=h 了）就不再代。
-- 解说模式（§236）不走这个：那边主机发 PBZROLE matchhost=1，sessionRole() 直接是 host
function NET.actHost() return (MATCH.session and MATCH.session.role) == "client" and NET.rrly == "h" end
-- v0.26.3 局数（房间设置）：3 / 5 / 7 / 9 局，先赢过半回合者胜。同血条档位：主机定，客机按主机状态包里的 bo= 走
-- （主机是旧版、没有 bo= → 3）。存在 net/bestof.txt（bo=N）
NET.BO_FILE, NET.boCfg, NET.rbo = NET_DIR .. "/bestof.txt", 3, nil
function NET.boValid(n) return n == 3 or n == 5 or n == 7 or n == 9 end   -- 不用 local：主块 local 快到 200 上限
function NET.boLoad()
    local t = fileReadKV(NET.BO_FILE)
    local n = t and tonumber(t.bo)
    if NET.boValid(n) then NET.boCfg = n end
end
function NET.boSet(n)
    NET.boCfg = n
    fileWrite(NET.BO_FILE, "bo=" .. n .. "\n")
end
function NET.boNext(n) return n >= 9 and 3 or n + 2 end     -- 3 → 5 → 7 → 9 → 3
function NET.bestOf()
    local rk = NET.fixedRules()                 -- §110 武林盟主 / 房间固定规则
    if rk then return rk.bo end
    if BASEHOOK.inMp() then
        if NET.ruleClient() then return NET.boValid(NET.rbo) and NET.rbo or 3 end
        return NET.boCfg
    end
    if MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then return NET.boValid(NET.rbo) and NET.rbo or 3 end
    return NET.boCfg
end
function NET.toWin(bo) return math.floor((bo or NET.bestOf()) / 2) + 1 end
-- §86 全局伤害倍率（房间设置，docs/PVP_RULES_DESIGN.md §1）：10 / 20 / 30 / 40 / 50 / 75 / 100 / 150 / 200 / 300%，默认 100（10–40 是 §209 加的）。
-- 伤害由挨打一方的游戏按"替身攻击属性 × 我的防御"算（§30 对 Attack 线性），所以倍率乘在本机替身的 Attack / ShachiAttack 上，
-- 两边各乘各的，对称。同局数：主机定，客机按主机状态包里的 dm= 走（旧版主机没有 dm= → 100）；对局中改设置下一局生效。
-- 存在 net/rules.txt 的 dm= 键；这个文件还放别的规则（ab= 等），读写只动 dm=，别的行原样留着
NET.RULES_FILE, NET.DM_STEPS, NET.dmCfg, NET.rdm = NET_DIR .. "/rules.txt", { 10, 20, 30, 40, 50, 75, 100, 150, 200, 300 }, 100, nil
function NET.dmValid(n)
    for _, v in ipairs(NET.DM_STEPS) do if n == v then return true end end
    return false
end
-- §213 收到 / 读到的倍率按范围认（和武林盟主 rkParse 的 dm 一样 10–1000），不按本机的档位表：
-- 主机加了新档位（如 §209 的 10–40），没升级的客机也照样按主机的数打，不会悄悄退回 100% 变成两边不对称。档位表只管面板上点着换
function NET.dmOk(n) return type(n) == "number" and n == math.floor(n) and n >= 10 and n <= 1000 end
function NET.dmLoad()
    local t = fileReadKV(NET.RULES_FILE)
    local n = t and tonumber(t.dm)
    if NET.dmOk(n) then NET.dmCfg = n end      -- §213 rules.txt 手写的非档位值（如 25）也认
end
function NET.dmSet(n)
    NET.dmCfg = n
    local lines, done, f = {}, false, io.open(NET.RULES_FILE, "r")
    if f then
        for line in (f:read("*a") or ""):gmatch("[^\r\n]+") do
            if line:match("^dm=") then
                if not done then lines[#lines + 1] = "dm=" .. n; done = true end
            else
                lines[#lines + 1] = line
            end
        end
        f:close()
    end
    if not done then lines[#lines + 1] = "dm=" .. n end
    fileWrite(NET.RULES_FILE, table.concat(lines, "\n") .. "\n")
end
function NET.dmNext(n)       -- 10 → 20 → 30 → 40 → 50 → 75 → 100 → 150 → 200 → 300 → 10
    for i, v in ipairs(NET.DM_STEPS) do if v == n then return NET.DM_STEPS[i % #NET.DM_STEPS + 1] end end
    return 100
end
function NET.ruleClient()
    local sm = BASEHOOK.mp
    if sm and sm.inMp and sm.inMp() then
        return not (sm.isHost and sm.isHost())
    end
    return MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client"
end
function NET.fighting()
    if MATCH.state == "fight" then return true end
    local sm = BASEHOOK.mp
    if sm and sm.fighting and sm.fighting() then return true end
    return false
end
function NET.dmgPct()        -- 房间设置：主机 / 没联机 = 自己的，客机 = 主机的
    local rk = NET.fixedRules()                 -- §110 武林盟主 / 房间固定规则
    if rk then return rk.dm end
    local sm = BASEHOOK.mp
    if sm and sm.inMp and sm.inMp() then
        if NET.ruleClient() then return NET.dmOk(NET.rdm) and NET.rdm or 100 end
        return NET.dmCfg
    end
    if MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then return NET.dmOk(NET.rdm) and NET.rdm or 100 end    -- §213 按范围认
    return NET.dmCfg
end
function NET.dmgNow()        -- 现在交手用的：对局中 = 开局时定下的 MATCH.dmPct，对局外 = 房间设置
    local sm = BASEHOOK.mp
    local inM = MATCH.state ~= "idle" or (sm and sm.inMatch and sm.inMatch())
    if inM and MATCH.dmPct then return MATCH.dmPct end
    return NET.dmgPct()
end
function NET.atkScale(edge)  -- 替身攻击力系数 = 伤害倍率 × 影之武装系数（v0.23.7）
    return NET.dmgNow() / 100 * (edge and LO.EDGE_SCALE or 1.0)
end
-- §147 中招日志带上替身当时的攻击力和系数（孤人 11-07 两边同一招差 4.5 倍，截图看不出是攻击力、系数还是防御）。
-- 对方发来的 Attack = 替身 Attack ÷ 系数；"我"那一项是挨打方自己的攻击力，只用来对照两个号的成长
function NET.pupAtkNote()
    local pup, p1 = puppet(), getP1()
    local a = valid(pup) and attrOf(pup, "Attack")
    local s = valid(pup) and attrOf(pup, "ShachiAttack")
    local m = valid(p1) and attrOf(p1, "Attack")
    local ra = NET.ratt and (NET.ratt:match("^Attack:([%-%d%.e+]+)") or NET.ratt:match(";Attack:([%-%d%.e+]+)"))   -- 别撞上 ShachiAttack
    -- §338 中招这一刻替身攻击力和模组上次写的对不上 = 游戏刚把它改了，这一下可能没压住：日志写明，并标记下一帧重写
    local w = LO.lastWant and LO.lastWant.Attack
    local bad = type(a) == "number" and w and math.abs(a - w) > math.max(0.5, w * 0.01)
    if bad then LO.dirty = LO.dirty or "中招时发现" end
    return string.format("（替身 Attack %s / ShachiAttack %s，系数 ×%.0f%%%s；对方发来 Attack %s；我 Attack %s%s）",
        type(a) == "number" and string.format("%.1f", a) or "?", type(s) == "number" and string.format("%.1f", s) or "?",
        (LO.atkScale or 1) * 100, (LO.scaleWhy and ("：" .. LO.scaleWhy) or "") .. (LO.lvNote and ("；" .. LO.lvNote) or ""),   -- §207.6
        tostring(ra or "?"),
        type(m) == "number" and string.format("%.1f", m) or "?",
        bad and string.format("；!! §338 替身攻击力和模组写的 %.1f 对不上，这一下可能没压住", w) or "")
end
-- §87 全部可格挡（房间设置，docs/PVP_RULES_DESIGN.md §2–§3）：0 关 / 1 开。同局数：主机定，客机按主机状态包里的 ab= 走
-- （主机是旧版、没有 ab= → 关）；开局时定下 MATCH.ab，对局中改设置下一局生效。
-- 存在 net/rules.txt 的 ab= 键：读写只认自己的键，别的键（伤害倍率 dm= 等）原样保留
NET.AB_FILE, NET.abCfg, NET.rab = NET_DIR .. "/rules.txt", 0, nil
function NET.abLoad()
    local t = fileReadKV(NET.AB_FILE)
    local n = t and tonumber(t.ab)
    if n == 0 or n == 1 then NET.abCfg = n end
end
function NET.abSet(n)
    NET.abCfg = n
    local t, keys, lines = fileReadKV(NET.AB_FILE) or {}, {}, {}
    t.ab = tostring(n)
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do lines[#lines + 1] = k .. "=" .. t[k] end
    fileWrite(NET.AB_FILE, table.concat(lines, "\n") .. "\n")
end
function NET.allBlock()
    local sm = BASEHOOK.mp
    local inM = sm and sm.inMatch and sm.inMatch()     -- 只在多人对局中读开局快照；1v1 照旧（1v1 用 MATCH.ab 的地方自己读快照）
    if inM and MATCH.ab ~= nil then return MATCH.ab == 1 or MATCH.ab == true end
    local rk = NET.fixedRules()                 -- §110 武林盟主 / 房间固定规则
    if rk then return rk.ab == 1 end
    if sm and sm.inMp and sm.inMp() then
        if NET.ruleClient() then return NET.rab == 1 end
        return NET.abCfg == 1
    end
    if MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then return NET.rab == 1 end
    return NET.abCfg == 1
end
-- §105.3 / §106.5 开关型房间设置（用户 2026-11-06"红蓝光的反击也做成可设置成关闭""武器平衡可设置开启"），和"全部可格挡"同一套：
--   主机定，客机按主机状态包里的同名键走（主机是旧版、没有这个键 → 默认值）；开局时定下 MATCH.flags，对局中改设置下一局生效；
--   存在 net/rules.txt 的同名键。ctr = 红蓝光反击（完美闪避反击，默认开 = 原版），bal = 武器平衡（默认关 = 原版伤害）
-- §108 med = 血瓶（喝药，默认开 = 原版；用户 2026-11-06"房间设置里可以做不能使用血瓶的功能么"）
-- §128.2 npos = 对手位置严格跟随（开 = §128.1 全程跟网络位置、动画不带位移，默认；关 = 动画带位移 + §128 冲过头停住）。
--   伤害在挨打方本机判、替身位置影响挨不挨打，所以两边要一致（用户 2026-11-06"改成房主设置吧"）；状态包键 npos=
-- §144 std = 标准数值（双方按基准存档的属性 / 天赋 / 30 级武器打，默认关；武林盟主按服务器的 std=，不发就是关，§169）
NET.FLAG_KEYS, NET.FLAG_DEF = { "ctr", "bal", "med", "npos", "std" }, { ctr = 1, bal = 0, med = 1, npos = 1, std = 0 }
NET.flagCfg, NET.rflag = { ctr = 1, bal = 0, med = 1, npos = 1, std = 0 }, {}
-- §144.1 锁住不让开的设置（用户 2026-11-07"完全平衡功能先锁定成不可打开"）：面板不显示、读到 1 也当关、发出去恒为 0
-- §157.2 用户 11-08 解锁标准数值（§157 双开 6 项全过）。机制留着，要再锁哪项就往表里加
NET.FLAG_LOCKED = {}
NET.FLAG_WIRE = { med = "medok" }      -- 状态包里的键名和 rules.txt 不同的（med= 被 §103 喝药动作占了）
NET.FLAG_NAME = { ctr = { "红蓝光反击", "RED/BLUE COUNTERS" }, bal = { "武器平衡", "WEAPON BALANCE" }, med = { "血瓶", "HEALING POTIONS" },
                 npos = { "对手位置严格跟随（关 = 动画带位移）", "STRICT OPPONENT POSITION (OFF = ANIMATION-DRIVEN)" },
                 std = { "标准数值（不计各自养成）", "STANDARD STATS (IGNORE PROGRESSION)" } }
-- §181 作弊数据采样 cs：0.34 整个删了（TASK_0.34 §2.2，HANDOVER §250.2）。旧版状态包里的 cs= 不认识的键照旧忽略。
NET.FLAG_RKFIX = {}     -- 武林盟主固定的房间设置（键 → 0/1）；0.34 起暂时没有，机制留着
-- §216 三个原来挂在"武器平衡"下面的限制拆成单独的房间设置（用户 11-10"火枪cd，回避减杀气，瞬影cd 都增加到设置里。普通房间默认关闭"）：
--   gcd = 紫冥剑火枪冷却（§184，秒数 cooldown.ZiMingJian_HuoQiang）、dgc = 闪避扣杀气（§200.10，cost.Dodge / SnakeDodge）、
--   sycd = 瞬影冷却（§200 / §200.13，cooldown.ShunYingDodge）。普通房间默认关；武林盟主默认开（NET.RK_DEF，服务器 rkrules 可以写 0 关）。
--   不再看武器平衡开关（数值还是取平衡表 / 下发的 cd= / co=）；火枪每发点数（§212）仍归武器平衡；切武器保持杀气（§200.11）11-16 也拆出去了（swk）
for _, k in ipairs({ "gcd", "dgc", "sycd" }) do
    NET.FLAG_KEYS[#NET.FLAG_KEYS + 1] = k
    NET.FLAG_DEF[k], NET.flagCfg[k] = 0, 0
end
NET.FLAG_NAME.gcd = { "紫冥剑火枪冷却", "ZIMINGJIAN GUN COOLDOWN" }   -- §426 11-24 起火枪冷却只看武器平衡：gcd 还收发（旧版兼容），不再生效、面板不显示
NET.FLAG_NAME.dgc = { "闪避扣杀气", "DODGE COSTS SHACHI" }
NET.FLAG_NAME.sycd = { "瞬影冷却", "FLASH STEP COOLDOWN" }
-- §228 stg = 精防硬直（§161：连续被精防 N 次后 X 秒内关输入、播硬直；N / X 跟数值表 co= 的 StaggerHits / StaggerSec 下发）。
--   用户 11-11"普通房间可以设置是否生效这个功能，默认关闭"；武林盟主默认开（NET.RK_DEF，和以前一直生效一样）
NET.FLAG_KEYS[#NET.FLAG_KEYS + 1] = "stg"
NET.FLAG_DEF.stg, NET.flagCfg.stg = 0, 0
NET.FLAG_NAME.stg = { "精防硬直（连续被精防后短时间不能操作）", "DEFLECT STAGGER (LOCKED AFTER REPEATED PERFECT DEFLECTS)" }
-- 11-16 swk = 切武器保持杀气（§200.11：切武器不回满杀气、保持切之前的值）。以前跟着"武器平衡"，用户"切换武器是否回复杀气是否有开关""加一下"，
--   照 §216 拆成单独的房间设置：普通房间默认关（= 原版切武器回满）；武林盟主默认开（NET.RK_DEF）。
--   对方旧版没发 swk= / 规则串里没有 swk= 时按它的 bal（旧版就是跟着武器平衡走），NET.FLAG_OLD / NET.rkParse
NET.FLAG_KEYS[#NET.FLAG_KEYS + 1] = "swk"
NET.FLAG_DEF.swk, NET.flagCfg.swk = 0, 0
NET.FLAG_NAME.swk = { "切武器保持杀气（关 = 原版切武器回满）", "KEEP SHACHI ON WEAPON SWITCH (OFF = REFILL AS VANILLA)" }
-- §423 pdsh = 精防掉对面杀气（用户 11-23"精防防住攻击都可以掉对面杀气 加一个房间设置，默认关，每次掉100杀气"）：
--   我的招被对方精防 → 我自己扣 pdshv 点杀气（§423.1 房间设置档位，见 RES 段 dif 后面）；对手是本地 AI（杀气按替身，§353）时我精防它 → 扣替身的。
--   普通房间默认关；武林盟主规则串没写 pdsh= 时也关（base_dif 的 RK_DEF 兜底 0）。PDSH 段在 STG 段后面
NET.FLAG_KEYS[#NET.FLAG_KEYS + 1] = "pdsh"
NET.FLAG_DEF.pdsh, NET.flagCfg.pdsh = 0, 0
NET.FLAG_NAME.pdsh = { "精防掉对面杀气", "PERFECT DEFLECT DRAINS SHACHI" }
NET.FLAG_OLD = { swk = "bal" }      -- 主机旧版没发这个键时借哪个键的值
-- 11-23 用户"拿掉"：对手位置严格跟随（npos）没有玩家该关的情况（关了两边替身位置不一致、判定不公平；本地 AI 已自动走
--   动画带位移，观战强制开），面板不再显示，本机设置固定开：rules.txt 里旧的 npos=0、换房主时接过来的旧版主机 npos=0 都不认。
--   状态包照旧发 npos=1；客机照旧按主机发来的走（旧版主机关着时两边仍一致）。测试要强制切换用 net/follow.txt（NPM 段）
NET.FLAG_FIXED = { npos = 1 }
function NET.flagFix()
    for k, v in pairs(NET.FLAG_FIXED) do NET.flagCfg[k] = v end
end
function NET.flagLoad()
    local t = fileReadKV(NET.AB_FILE) or {}
    for _, k in ipairs(NET.FLAG_KEYS) do
        local n = tonumber(t[k])
        if n == 0 or n == 1 then NET.flagCfg[k] = n end
        if NET.FLAG_LOCKED[k] then NET.flagCfg[k] = 0 end
    end
    NET.flagFix()
end
function NET.flagSet(k, n)
    NET.flagCfg[k] = n
    local t, keys, lines = fileReadKV(NET.AB_FILE) or {}, {}, {}
    t[k] = tostring(n)
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do lines[#lines + 1] = key .. "=" .. t[key] end
    fileWrite(NET.AB_FILE, table.concat(lines, "\n") .. "\n")
end
function NET.flag(k)         -- 房间设置：主机 / 没联机 = 自己的，客机 = 主机的
    if NET.FLAG_LOCKED[k] then return false end     -- §144.1 锁住的：谁设成开都当关（包括旧版主机发来的 std=1）
    if NET.FLAG_RKFIX[k] and NET.locked() then return NET.FLAG_RKFIX[k] == 1 end    -- §181 定死规则（排位）固定开的（规则还没到也一样）
    local rk = NET.fixedRules()                 -- §110 武林盟主 / 房间固定规则
    if rk and rk[k] ~= nil then return rk[k] == 1 end
    local sm = BASEHOOK.mp
    if sm and sm.inMp and sm.inMp() then
        if (PEER and PEER.on) or NET.ruleClient() then
            local rf = ((PEER and PEER.on) and PEER.hostNet() or NET).rflag
            local r = rf[k]
            if r == nil and NET.FLAG_OLD[k] then r = rf[NET.FLAG_OLD[k]] end
            if r == nil then r = NET.FLAG_DEF[k] end
            return r == 1
        end
        return NET.flagCfg[k] == 1
    end
    if (PEER and PEER.on) or MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then      -- §223.6 观战替身：按主机那一路的
        local rf = ((PEER and PEER.on) and PEER.hostNet() or NET).rflag
        local r = rf[k]
        if r == nil and NET.FLAG_OLD[k] then r = rf[NET.FLAG_OLD[k]] end
        if r == nil then r = NET.FLAG_DEF[k] end
        return r == 1
    end
    return NET.flagCfg[k] == 1
end
function NET.flagNow(k)      -- 现在交手用的：对局中 = 开局时定下的，对局外 = 房间设置
    local sm = BASEHOOK.mp
    local inM = MATCH.state ~= "idle" or (sm and sm.inMatch and sm.inMatch())
    if inM and MATCH.flags and MATCH.flags[k] ~= nil then return MATCH.flags[k] end
    return NET.flag(k)
end
function NET.flagsNow()      -- 开局时定下
    local f = {}
    for _, k in ipairs(NET.FLAG_KEYS) do f[k] = NET.flag(k) end
    return f
end
-- §113 回合开始的资源（用户 2026-11-06"精纯杀气每场战斗开始时改到 1 个，之后正常累计；影之武装的释放资源改为 3 个"
-- "默认是 1 和 3，武林盟主模式也是 1 3，其他模式在房间设置里可改"）：
--   ult0 = 精纯杀气 UltimateChargeCount（格数，游戏上限 3），sp0 = 暗源 SpiritShadow（影之武装耗它，游戏上限 6，铃铛处回复）。
--   每回合进倒计时和开打时把自己的写成这个数（UltimateCharge 正在攒的那格清 0），之后游戏自己照常攒 / 扣。
--   和开关型设置同一套：主机定、客机按主机状态包的同名键走（主机旧版没有 → 默认）、开局时定下 MATCH.res、存 net/rules.txt；
--   排位按 rkrules（服务器不发就是默认 1 / 3）
--   §113.2 resm = 什么时候给（用户"能加个设置可以选每场 / 每局回复么""默认是每一场回复而不是每局回复，盟主模式也是"）：
--   0 = 每场（默认）：一场对局只在第 1 回合开始时给，之后的回合接着用剩下的；1 = 每局：每个回合开始都重置成设定值
-- §113.4 ultx = 精纯杀气获取倍率（百分比，只能取 RES_STEPS 里的值；用户"精纯杀气的获取倍率能加房间设置改么"）：
--   对局中把自己的 UltimateChargeGainRateMultiplier（游戏的获取倍率属性，平时 1.0）设成 对局前的值 × ultx%，结束还原；每回合都写，不管每场 / 每局
NET.RES_KEYS, NET.RES_DEF, NET.RES_MAX = { "ult0", "ultx", "sp0", "resm", "acc", "accn" }, { ult0 = 0, ultx = 100, sp0 = 3, resm = 0, acc = 2, accn = 3 },
                                         { ult0 = 3, ultx = 300, sp0 = 6, resm = 1, acc = 3, accn = 6 }   -- §176 accn = 生效饰品数量（6 = 上限；11-19 10:5x 默认 3 = 只生效前 3 件）   -- §170.1 acc = 饰品等级（11-19 10:5x 默认 2 = 强化满）   -- §113.3 默认精纯杀气改 0
NET.RES_STEPS = { ultx = { 0, 25, 50, 75, 100, 150, 200, 300 } }
NET.RES_ATTR = { ult0 = "UltimateChargeCount", sp0 = "SpiritShadow" }
NET.RES_NAME = { ult0 = { "开局精纯杀气", "STARTING ULTIMATE CHARGES" }, ultx = { "精纯杀气获取", "ULTIMATE CHARGE GAIN" },
                 sp0 = { "开局暗源（影之武装）", "STARTING PHANTOM EDGE CHARGES" }, resm = { "开局资源", "STARTING RESOURCES" },
                 acc = { "饰品", "ACCESSORIES" }, accn = { "生效饰品数量", "ACTIVE ACCESSORIES" } }
-- 值显示成文字的（其余显示数字）：{ 中文, 英文 }，调用方自己套 T()（T 在后面才定义）
NET.RES_TEXT = { resm = { [0] = { "每场给一次", "ONCE PER MATCH" }, [1] = { "每局重置", "EVERY ROUND" } },
                 acc = { [0] = { "原样", "AS EQUIPPED" }, [1] = { "未强化", "UNREFINED" },
                         [2] = { "强化满", "FULLY REFINED" }, [3] = { "失效", "DISABLED" } },
                 accn = { [0] = { "0 件（全不生效）", "NONE" }, [6] = { "不限", "ALL" } } }     -- §176 其余显示"前 N 件"
for i = 1, 5 do NET.RES_TEXT.accn[i] = { "前 " .. i .. " 件", "FIRST " .. i } end
NET.resCfg, NET.rres = { ult0 = 0, ultx = 100, sp0 = 3, resm = 0, acc = 2, accn = 3 }, {}
function NET.resValid(k, n)
    if n == nil or n ~= math.floor(n) then return false end
    if NET.RES_STEPS[k] then
        for _, v in ipairs(NET.RES_STEPS[k]) do if v == n then return true end end
        return false
    end
    return n >= 0 and n <= NET.RES_MAX[k]
end
function NET.resNext(k, n)   -- 房间设置点一下：下一档（转一圈）
    local st = NET.RES_STEPS[k]
    if not st then return (n + 1) % (NET.RES_MAX[k] + 1) end
    for i, v in ipairs(st) do if v == n then return st[i % #st + 1] end end
    return NET.RES_DEF[k]
end
function NET.resText(k, n)   -- 返回 { 中文, 英文 }
    if NET.RES_FMT and NET.RES_FMT[k] then return NET.RES_FMT[k](n) end      -- §173 回合时限显示成秒
    if NET.RES_STEPS[k] then return { n .. "%", n .. "%" } end
    local t = NET.RES_TEXT[k] and NET.RES_TEXT[k][n]
    return t or { tostring(n), tostring(n) }
end
function NET.resLoad()
    local t = fileReadKV(NET.AB_FILE) or {}
    for _, k in ipairs(NET.RES_KEYS) do
        local n = tonumber(t[k])
        if NET.resValid(k, n) then NET.resCfg[k] = n end
    end
end
function NET.resSet(k, n)
    NET.resCfg[k] = n
    NET.flagSet(k, n)        -- 同一个 rules.txt 读改写；flagSet 顺手写进 flagCfg[k]，没人看那个键
    NET.flagCfg[k] = nil
end
function NET.resOf(k)        -- 房间设置：主机 / 没联机 = 自己的，客机 = 主机的
    local sm = BASEHOOK.mp
    local inM = sm and sm.inMatch and sm.inMatch()     -- 只在多人对局中读开局快照；1v1 照旧
    if inM and MATCH.res and MATCH.res[k] ~= nil then return MATCH.res[k] end
    local rk = NET.fixedRules()                 -- §110 武林盟主 / 房间固定规则
    if rk and rk[k] ~= nil then return rk[k] end
    if sm and sm.inMp and sm.inMp() then
        if (PEER and PEER.on) or NET.ruleClient() then
            local r = ((PEER and PEER.on) and PEER.hostNet() or NET).rres[k]
            if NET.resValid(k, r) then return r end
            return (NET.RES_MISSING and NET.RES_MISSING[k]) or NET.RES_DEF[k]
        end
        return NET.resCfg[k]
    end
    if (PEER and PEER.on) or MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then      -- §223.6 观战替身：按主机那一路的
        local r = ((PEER and PEER.on) and PEER.hostNet() or NET).rres[k]
        if NET.resValid(k, r) then return r end
        return (NET.RES_MISSING and NET.RES_MISSING[k]) or NET.RES_DEF[k]      -- §266 主机旧版没发这个键：按旧版行为（dif = 各用自己的）
    end
    return NET.resCfg[k]
end
function NET.resNow()        -- 开局时定下
    local r = {}
    for _, k in ipairs(NET.RES_KEYS) do r[k] = NET.resOf(k) end
    r.accban = NET.accBanOf()          -- §176 禁用的饰品（不是数字，单独存）
    for _, k in ipairs(WBAN.KINDS) do r[k] = WBAN.of(k) end   -- §180 禁用武器 / 影之武装（同上）
    return r
end
-- §173 回合时限 tl（秒，0 = 不限；默认 180，武林盟主服务器不发也是 180 —— NET.RK_DEF.tl）。挂在开局资源这一套上：
-- 房间设置面板（"对局"类）、rules.txt、状态包 tl=、客机按主机的、开局定下 MATCH.res.tl 都跟着走。到时判负见 RT 段
NET.RES_KEYS[#NET.RES_KEYS + 1] = "tl"
NET.RES_DEF.tl, NET.RES_MAX.tl, NET.resCfg.tl = 180, 300, 180
NET.RES_STEPS.tl = { 0, 60, 90, 120, 180, 240, 300 }
NET.RES_NAME.tl = { "回合时限（到时受伤多的判负）", "ROUND TIME LIMIT (MORE DAMAGE TAKEN LOSES)" }
NET.RES_FMT = { tl = function(n)
    if (n or 0) <= 0 then return { "不限时", "NONE" } end
    return { n .. " 秒", n .. "s" }
end }
-- §266 dif = 对局难度（用户 11-12"可以配置用哪个，默认入阵者，盟主逆天者，要用游戏里实际难度名字"）。
--   每台电脑按自己存档的难度判防守：精防窗口 入阵者 10 帧 / 破局者 8 / 逆天者 8 / 六十六天 6，破防时窗口 14 / 12 / 6 / 6，
--   入阵者破防僵直 2 秒（其余 3）（Phantom Pact 1.7 读游戏配置得的，我们没核对过）——两人难度不同就不公平。
--   做法见 DIF 段：不切游戏难度，只在内存里把本机当前难度的战斗配置改成目标难度的数值，对局结束改回。
--   0 = 各用自己的（旧版行为；主机旧版没发 dif= 时客机也按 0）；1–4 按游戏的 EDifficultMode（入阵者 / 破局者 / 逆天者 / 六十六天）。
--   和开局资源同一套：存 rules.txt、主机定、状态包 dif=、客机按主机的、开局定下 MATCH.res.dif；武林盟主 NET.RK_DEF.dif = 3（服务器 rkrules 可改）
NET.RES_KEYS[#NET.RES_KEYS + 1] = "dif"
NET.RES_DEF.dif, NET.RES_MAX.dif, NET.resCfg.dif = 1, 4, 1
NET.RES_NAME.dif = { "对局难度（精防窗口等按这个难度判）", "MATCH DIFFICULTY (DEFLECT WINDOWS ETC.)" }
NET.RES_TEXT.dif = { [0] = { "各用自己存档的", "EACH PLAYER'S OWN" }, [1] = { "入阵者", "WAYFARER" }, [2] = { "破局者", "PATHBREAKER" },
                     [3] = { "逆天者", "HELLWALKER" }, [4] = { "六十六天", "66 DAYS" } }
NET.RES_MISSING = { dif = 0 }
-- §423.1 pdshv = 精防掉对面杀气每次扣多少（用户 11-23"加一项，50 / 100 / 150 / 200 四档，默认 100"）。
--   和开局资源同一套：存 rules.txt、主机定、状态包 pdshv=、客机按主机的、开局定下 MATCH.res.pdshv；武林盟主没写 = 100（base_dif RK_DEF）。
--   只在"精防掉对面杀气"（pdsh）开着时有用
NET.RES_KEYS[#NET.RES_KEYS + 1] = "pdshv"
NET.RES_DEF.pdshv, NET.RES_MAX.pdshv, NET.resCfg.pdshv = 100, 200, 100
NET.RES_STEPS.pdshv = { 50, 100, 150, 200 }
NET.RES_NAME.pdshv = { "精防掉杀气数量（每次被精防扣多少）", "SHACHI LOST PER DEFLECT" }
NET.RES_FMT.pdshv = function(n) return { tostring(n) .. " 点", tostring(n) } end
-- §422.1 stgm / stgr = 精防硬直锁几秒：被精防的那招是近战 / 远程（用户 11-23"开启这个功能后，近战和远程都可以通过房间设置 1 到 5 秒的时间，默认都是 1 秒"）。
--   和开局资源同一套：存 rules.txt、主机定、状态包 stgm= / stgr=、客机按主机的、开局定下 MATCH.res；武林盟主没写 = 1（base_dif RK_DEF）。
--   只在"精防硬直"（stg）开着时有用；远程 / 近战怎么分见 STG.RANGED。数值表 co= 的 StaggerSec 不再用（只留房间设置这一个入口，StaggerHits 照旧）
for _, k in ipairs({ "stgm", "stgr" }) do
    NET.RES_KEYS[#NET.RES_KEYS + 1] = k
    NET.RES_DEF[k], NET.RES_MAX[k], NET.resCfg[k] = 1, 5, 1
    NET.RES_STEPS[k] = { 1, 2, 3, 4, 5 }
    NET.RES_FMT[k] = function(n) return { tostring(n) .. " 秒", tostring(n) .. "s" } end
end
NET.RES_NAME.stgm = { "精防硬直秒数（近战招）", "DEFLECT STAGGER (MELEE)" }
NET.RES_NAME.stgr = { "精防硬直秒数（远程招）", "DEFLECT STAGGER (RANGED)" }
NET.RES_MISSING.stgm, NET.RES_MISSING.stgr = 1, 1     -- 主机旧版没发：旧版默认就是 1 秒
-- §176 禁用饰品（房间设置 accban=，内测反馈"慈母护符太强"）：饰品 ID 去掉 AC_、逗号隔开（"-" = 一件都不禁），
-- 只认 STD.ACCESSORIES 里的 66 件、按那个顺序存。全模组默认（普通房间 / 服务器大厅房间 / 武林盟主一样）= 舞扇、慈母护符、古甲残片、百相傩面、神奇刀鞘（§259、11-19 用户"盟主模式的配置就是全 mod 的默认配置"）。
-- 和 RES 键同一套：存 rules.txt、主机定、客机按主机状态包 accban= 走（没收到 = 默认）、开局时定进 MATCH.res.accban
-- §408 默认名单从 NET.RK_RULES（base_dif.lua，唯一真源）的 accban= 来。base_dif 在下面 §266 那段才加载，
-- 这里先占位，加载完再填（见 §266 之后那段）；运行期只会读已经填好的值。
NET.ACCBAN_DEF, NET.ACCBAN_RK = nil, nil
NET.accBanCfg, NET.raccban = nil, nil
function NET.accBanNorm(s)
    local want = {}
    for x in (s or ""):gmatch("[%w_]+") do want["AC_" .. x:gsub("^AC_", "")] = true end
    local out_ = {}
    for _, id in ipairs(STD.ACCESSORIES) do if want[id] then out_[#out_ + 1] = id:sub(4) end end
    return #out_ > 0 and table.concat(out_, ",") or "-"
end
function NET.accBanLoad()
    local t = fileReadKV(NET.AB_FILE) or {}
    NET.accBanCfg = t.accban and NET.accBanNorm(t.accban) or NET.ACCBAN_DEF
end
function NET.accBanSet(s)
    NET.accBanCfg = NET.accBanNorm(s)
    NET.flagSet("accban", NET.accBanCfg)
    NET.flagCfg.accban = nil
end
-- §179.4 定死规则（排位）的禁用饰品由服务器规则串的 accban= 定（NET.rkParse 把名单类的键原串留在表里；"-" = 不禁）；服务器没发 = 默认名单
function NET.accBanOf()
    local sm = BASEHOOK.mp
    local inM = sm and sm.inMatch and sm.inMatch()     -- 只在多人对局中读开局快照；1v1 照旧
    if inM and MATCH.res and MATCH.res.accban ~= nil then return MATCH.res.accban end
    local on, lr = NET.locked()
    if on then return lr and lr.accban and NET.accBanNorm(lr.accban) or NET.accBanDefNow() end     -- 定死规则在生效（规则还没到 = 盟主默认名单）
    local rr = NET.fixedRules()
    if rr and rr.accban then return NET.accBanNorm(rr.accban) end
    if sm and sm.inMp and sm.inMp() then
        if (PEER and PEER.on) or NET.ruleClient() then
            local h = (PEER and PEER.on) and PEER.hostNet() or NET
            return h.raccban and NET.accBanNorm(h.raccban) or NET.ACCBAN_DEF
        end
        return NET.accBanCfg
    end
    if (PEER and PEER.on) or MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then      -- §223.6 观战替身：按主机那一路的
        local h = (PEER and PEER.on) and PEER.hostNet() or NET
        return h.raccban and NET.accBanNorm(h.raccban) or NET.ACCBAN_DEF
    end
    return NET.accBanCfg
end
-- 普通服务器大厅房间未手动改过的规则：默认按当前排位标准，不写盘；切回别的联机方式还原
-- §408 不再在这里抄一份值：dm / flag / res 全部从 NET.RK_RULES → NET.RK_DEF 派生（base_dif.lua 是唯一真源）。
-- base_dif 在本文件后面 §266 那段才加载，所以 NET.SV_DEF 也在加载完之后填（见那段末尾）；这里只先建表。
NET.SV_DEF = { dm = nil, flag = {}, res = {} }
NET.svOn, NET.svMode = false, nil
function NET.accBanDefNow()     -- §408 正常路径是加载完填好的 NET.ACCBAN_DEF；抽段测试 / 加载顺序异常时回落到 RK_DEF / 字面量
    return NET.ACCBAN_DEF or (NET.RK_DEF and NET.RK_DEF.accban) or "BreakRegen,HealthResistance,MagicWeapon,SwitchEndure"
end
function NET.rulesUnset(k)
    local f = NET.AB_FILE or NET.RULES_FILE
    if not f then return end
    local t, keys, lines = fileReadKV(f) or {}, {}, {}
    t[k] = nil
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do lines[#lines + 1] = key .. "=" .. t[key] end
    fileWrite(f, #lines > 0 and (table.concat(lines, "\n") .. "\n") or "")
end
function NET.svDefApply(on)
    NET.svOn = on == true
    if not (NET.RULES_FILE and NET.FLAG_KEYS and NET.RES_KEYS) then return end
    local t = fileReadKV(NET.RULES_FILE) or {}
    local dm = tonumber(t.dm)
    NET.dmCfg = (dm and NET.dmOk and NET.dmOk(dm)) and dm or (NET.svOn and NET.SV_DEF.dm or 100)
    for _, k in ipairs(NET.FLAG_KEYS) do
        local n = tonumber(t[k])
        if n == 0 or n == 1 then NET.flagCfg[k] = n
        else NET.flagCfg[k] = (NET.svOn and NET.SV_DEF.flag[k] ~= nil) and NET.SV_DEF.flag[k] or NET.FLAG_DEF[k] end
        if NET.FLAG_LOCKED and NET.FLAG_LOCKED[k] then NET.flagCfg[k] = 0 end
    end
    if NET.flagFix then NET.flagFix() end
    for _, k in ipairs(NET.RES_KEYS) do
        local n = tonumber(t[k])
        if n and NET.resValid and NET.resValid(k, n) then NET.resCfg[k] = n
        else NET.resCfg[k] = (NET.svOn and NET.SV_DEF.res[k] ~= nil) and NET.SV_DEF.res[k] or NET.RES_DEF[k] end
    end
    NET.accBanCfg = t.accban and NET.accBanNorm(t.accban) or NET.accBanDefNow()
end
-- ---- §180 禁用武器（房间设置 wpnban=）/ 禁用影之武装（edgeban=）。用户定的方案："装着禁用武器就不能开局，最安全"：
-- 不在对局中强制换装、不改装备、不写存档，装着禁用的就不让准备 / 开局。名单的存法照 §176 accban：存 rules.txt、主机定、
-- 客机按主机状态包 wpnban= / edgeban= 走（没收到 = 一件不禁）、开局定进 MATCH.res；武林盟主按服务器 rkrules 的 wpnban= / edgeban=（没发 = 不禁）。
-- 值 = 存档 ID 逗号隔开（"-" = 一件不禁，默认）；只认 WBAN.LIST 里的、按那个顺序存，比对不分大小写（存档 MoJian / 表 Mojian 这类，游戏目录 AGENTS.md 第三节）。
-- 武器 25 项 = catalog 里可获取的 27 把，但淬炼不换 ID（AGENTS.md 第二节）：炽刃 XieHuo = 长形黑伤 Long 淬炼、黑魔伤 HeiMoShang = 黑伤 Tang 淬炼，
-- 配装列表里永远是 Long / Tang，所以合成一项（禁"长形黑伤 / 炽刃"两种都禁，分不开）。影之武装 24 个（去掉 XueSeLingDang / BaWangLianQiu / MoShou 三条残留）。
-- 主机复核：各自把装着的（主手副手两格 + 影之武装两格）经状态包 wpn= / edg= 发出去，主机开局前（F1 准备 / startMatchNow，自动开局也走它）
-- 拿对方的和名单比，见 WBAN.gate（在 startMatchNow 前面，那里才看得到 REL / T / 颜色）
WBAN = { KINDS = { "wpnban", "edgeban" }, DEF = "-", cfg = { wpnban = "-", edgeban = "-" }, r = {}, rl = {},
         EQ_SEC = 2.0, eq = { at = -100 }, IDS = {}, LOW = {}, NAME = {},
         KIND_NAME = { wpnban = { "武器", "WEAPON" }, edgeban = { "影之武装", "PHANTOM EDGE" } },
         WIRE = { wpnban = "wpn", edgeban = "edg" } }       -- 名单键 → 状态包里"我装着的"那个键
-- 存档 ID 中文名 英文名（catalog.json，build 26266538；英文名里的空格写成 _）
WBAN.LIST = {
    wpnban = [[WoodenSwordHun 木制黑伤 WOODEN_SANGUINE|Tang 黑伤/黑魔伤 SANGUINE_/_INFERNAL_ROUGE|IronBlade 残钢刃 JAGGED_STEEL|LuanYing 乱莺剑 WILD_ORIOLE_SWORD|CiGuHunDun 刺骨混沌 FREEZING_CHAOS|RenOuQingTongJian 天玄青铜剑 TIANXUAN_BRONZE_SWORD|ChiZheCanJian 痴者残剑 THE_FANATIC'S_BROKEN_BLADE|SlitheringSword 灵蛇软剑 SOFT_SNAKE_SWORD|BaiShanShuangJian 白山风雷剑 BAISHAN_STORMSWORDS|ZiMingJian 紫冥剑 AUREATE|Long 长形黑伤/炽刃 SANGUINE_REACH_/_BLAZING_EDGE|ZhanMaBlade 亡命斩马刀 OUTLAW_WARBLADE|Jigsaw 断肢锯 BONESAW|BaiYing 白影 WHITESHADOW|GuiTouBlade 红妆鬼斩 SCARLET_WRAITHBLADE|PoJun 破军 ARMYBREAKER|HorizontalBlade 荡寇凶刃 JUGGERNAUT|RenOuYanYueDao 偃月刀 CRESCENT_BLADE|Double 黑伤双刃 SANGUINE_TWIN|YuuBlade 妖锯 FIEND_SAWS|TianShaShuangYue 天煞双钺 SUNDERING_DUAL_AXES|SnakeDual 白蟒赤练 WHITE_SERPENT_&_CRIMSON_VIPER|DualHook 别离残钩 PARTING_HOOKS|JadeDualChakram 玉双环 SEAMLESS_DEATH|FangHuaXieShan 圣母邪扇 THE_LADY'S_FAN]],
    edgeban = [[BrutalAxe 巨凶斧 DREAD_AXE|JinGua 长柄金瓜 BASHPOLE|ZhuoBiDun 拙壁盾 BASTION|TanLang 贪狼 WOLFJAW|TigerCannon 虎炮 TIGER_CANNON|HuangJinHuoChong 黄金火铳 GOLDBLAZE|UnnamedBow 羽弓 FEATHER_BOW|MiaoShouFeiDao 妙手飞刀 FLYING_DAGGER|YouLongTou 游龙头 YOU_LOONG'S_DELUGE|LionHead 烈焰狮头 FLAMING_MANE|KuYeSiZhuChuan 苦叶寺珠串 KUYE_TEMPLE_PRAYER_BEADS|ShachiHook 追命锁镰 HUNTER'S_CHAIN_SICKLE|YouLongCha 游龙叉 LOONG_TRIDENT|TieGongZhuQuanTao 铁拳套 IRON_GAUNTLETS|MoJian 墨血无痕 INK_CUT|ThunderSpear 雷霆枪 THUNDER_SPEAR|XueDiZi 血滴子 FLYING_GUILLOTINE|NiTouche 泥头车 WAR_WAGON|XuKongHuaShan 虚空华扇 INANIS'_RADIANT_FAN|CuiXinPiPa 催心琵琶 HEARTREND_PIPA|CaoOuSiXian 操偶铃铛 PUPPETEER'S_BELL|JianKeZhaoJiLing 剑客召集令 SWORDSMAN'S_SUMMON|DuYanGong 独眼弓 ONE-EYED_BOW|HuoLiuXing 火流星 BLAZE]],
}
for _, kind in ipairs(WBAN.KINDS) do
    WBAN.IDS[kind], WBAN.LOW[kind] = {}, {}
    for id, zh, en in WBAN.LIST[kind]:gmatch("(%w+) (%S+) ([^|]+)") do
        WBAN.IDS[kind][#WBAN.IDS[kind] + 1] = id
        WBAN.LOW[kind][id:lower()] = id
        WBAN.NAME[kind .. ":" .. id] = { zh, (en:gsub("_", " ")) }
    end
end
function WBAN.norm(kind, s)              -- 整理名单：不分大小写、不认识的丢掉、按 WBAN.LIST 顺序；空 = "-"
    local want = {}
    for x in (s or ""):gmatch("[%w_]+") do
        local id = WBAN.LOW[kind][x:lower()]
        if id then want[id] = true end
    end
    local o = {}
    for _, id in ipairs(WBAN.IDS[kind]) do if want[id] then o[#o + 1] = id end end
    return #o > 0 and table.concat(o, ",") or "-"
end
-- 12-22 房间设置的默认名单 = 盟主规则（NET.RK_DEF，和禁用饰品 / 其他房间设置同一份）。以前写死"无"，和面板判断"改没改过"用的对不上，没动过也标金色
-- WBAN.DEF（"-"）只用在"对方 / 服务器没发"= 不禁
function WBAN.defNow(kind)
    local d = NET.RK_DEF and NET.RK_DEF[kind]
    return d and WBAN.norm(kind, d) or WBAN.DEF
end
function WBAN.load()
    local t = fileReadKV(NET.AB_FILE) or {}
    for _, k in ipairs(WBAN.KINDS) do WBAN.cfg[k] = t[k] and WBAN.norm(k, t[k]) or WBAN.defNow(k) end
end
function WBAN.set(kind, s)
    WBAN.cfg[kind] = WBAN.norm(kind, s)
    NET.flagSet(kind, WBAN.cfg[kind])
    NET.flagCfg[kind] = nil
end
function WBAN.of(kind)                   -- 房间设置：定死规则（排位）= 服务器的（没发 = 不禁）；客机 = 主机的（没收到 = 不禁）；主机 / 没联机 = 自己的
    local sm = BASEHOOK.mp
    local inM = sm and sm.inMatch and sm.inMatch()     -- 只在多人对局中读开局快照；1v1 照旧
    if inM and MATCH.res and MATCH.res[kind] ~= nil then return MATCH.res[kind] end
    local on, lr = NET.locked()
    if on then return lr and lr[kind] and WBAN.norm(kind, lr[kind]) or WBAN.DEF end
    local rr = NET.fixedRules()
    if rr and rr[kind] then return WBAN.norm(kind, rr[kind]) end
    if sm and sm.inMp and sm.inMp() then
        if NET.ruleClient() then return WBAN.r[kind] and WBAN.norm(kind, WBAN.r[kind]) or WBAN.DEF end
        return WBAN.cfg[kind]
    end
    if MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client" then
        return WBAN.r[kind] and WBAN.norm(kind, WBAN.r[kind]) or WBAN.DEF
    end
    return WBAN.cfg[kind]
end
function WBAN.now(kind)                  -- 这一局的：对局中 = 开局时定下的
    return (MATCH.res and MATCH.res[kind]) or WBAN.of(kind)
end
function WBAN.anyBan()
    for _, k in ipairs(WBAN.KINDS) do if WBAN.of(k) ~= "-" then return true end end
    return false
end
function WBAN.text(kind, s, lang)        -- 名单 → "黑伤/黑魔伤、白影"（lang 1 = 中文、2 = 英文）
    local names = {}
    for x in WBAN.norm(kind, s):gmatch("[%w_]+") do names[#names + 1] = (WBAN.NAME[kind .. ":" .. x] or { x, x })[lang or 1] end
    if #names == 0 then return lang == 2 and "NONE" or "无" end
    return table.concat(names, lang == 2 and ", " or "、")
end
-- 我装着的主武器 / 影之武装（背包配装列表，两格都算；G.loadoutLists 就是 GetEquipmentNormalWeapons / GetShaqiWeapons）。
-- 每 EQ_SEC 秒最多读一次（状态包每帧要），force = 马上重读（按 F1 时）。读不到 = nil
function WBAN.mine(force)
    local tn = os.clock()
    if force or tn - WBAN.eq.at >= WBAN.EQ_SEC then
        local mains, shaqis = G.loadoutLists()
        WBAN.eq = { at = tn, w = mains, s = shaqis }
    end
    return WBAN.eq.w, WBAN.eq.s
end
function WBAN.listWire(l)               -- 列表 → 状态包的值："-" = 空，"?" = 读不到
    if not l then return "?" end
    return #l > 0 and table.concat(l, ",") or "-"
end
function WBAN.wire()                     -- 状态包：我装着的 wpn=<武器,武器> / edg=<影武,影武>
    local w, s = WBAN.mine()
    return "wpn=" .. WBAN.listWire(w) .. "\nedg=" .. WBAN.listWire(s) .. "\n"
end
function WBAN.parse(s)                   -- 对方的 wpn= / edg= → 列表；nil = 没这个字段（旧版），false = 对方读不到（"?"）
    if s == nil then return nil end
    if s == "?" then return false end
    local l = {}
    for x in s:gmatch("[%w_]+") do l[#l + 1] = x end
    return l
end
function WBAN.recv(t)                    -- 收状态包：主机的名单（我是客机时按它）+ 对方装着的
    for _, k in ipairs(WBAN.KINDS) do
        if t[k] ~= WBAN.r[k] then
            if (MATCH.role == "client" or (MATCH.session and MATCH.session.role) == "client") and t[k] then
                out("禁用%s：主机设为 %s（下一局生效）", WBAN.KIND_NAME[k][1], WBAN.text(k, t[k], 1))
            end
            WBAN.r[k] = t[k]
        end
    end
    WBAN.rl.wpnban, WBAN.rl.edgeban = WBAN.parse(t.wpn), WBAN.parse(t.edg)
end
function WBAN.hitsOf(kind, list, ban)    -- list 里禁用的（不分大小写）→ { 中文名们, 英文名们 }；没有 = nil
    local set = {}
    for x in WBAN.norm(kind, ban):gmatch("[%w_]+") do set[x:lower()] = x end
    local zh, en, seen = {}, {}, {}
    for _, id in ipairs(list or {}) do
        local hit = set[tostring(id):lower()]
        if hit and not seen[hit] then
            seen[hit] = true
            local nm = WBAN.NAME[kind .. ":" .. hit] or { hit, hit }
            zh[#zh + 1], en[#en + 1] = nm[1], nm[2]
        end
    end
    if #zh == 0 then return nil end
    return { table.concat(zh, "、"), table.concat(en, ", ") }
end
-- 我自己装着禁用的？返回 { 中文提示, 英文提示 }, 名单键, 名字（nil = 没问题）。名单空不读配装
function WBAN.selfCheck()
    if not WBAN.anyBan() then return nil end
    local w, s = WBAN.mine(true)
    local lists = { wpnban = w, edgeban = s }
    for _, k in ipairs(WBAN.KINDS) do
        local ban = WBAN.of(k)
        if ban ~= "-" then
            local kn = WBAN.KIND_NAME[k]
            if not lists[k] then
                return { "读不到你装着的" .. kn[1] .. "（房间禁用了" .. kn[1] .. "，不能准备）", "CAN'T READ YOUR " .. kn[2] .. "S (THIS ROOM BANS SOME) - CAN'T GET READY" }, k, nil
            end
            local h = WBAN.hitsOf(k, lists[k], ban)
            if h then
                return { "你装着禁用" .. kn[1] .. " " .. h[1] .. "，换掉再准备", "YOU HAVE A BANNED " .. kn[2] .. " EQUIPPED (" .. h[2] .. ") - SWAP IT OUT, THEN GET READY" }, k, h
            end
        end
    end
    return nil
end
-- 主机复核对方装着的（对方状态包 wpn= / edg=）。返回 { 中文, 英文 }（主机看的）, 原因 "hit" / "old"（没这个字段 = 旧版）/ "none"（对方读不到）, 名单键, 名字
-- 本地 AI / 假对手（ai=1）不查：它的配装是 AI 自己的（§114），不是真人
function WBAN.peerCheck(peer)
    if NET.rai then return nil end
    peer = peer or "对方"
    for _, k in ipairs(WBAN.KINDS) do
        local ban = WBAN.of(k)
        if ban ~= "-" then
            local kn, l = WBAN.KIND_NAME[k], WBAN.rl[k]
            if l == nil then
                return { "对方（" .. peer .. "）版本太旧、没上报" .. kn[1] .. "（房间禁用了" .. kn[1] .. "，不能开局；让对方更新模组）",
                         "THE OPPONENT (" .. peer .. ") IS ON AN OLD VERSION WITHOUT " .. kn[2] .. " INFO - CAN'T START WITH BANS" }, "old", k
            end
            if l == false then
                return { "没收到对方（" .. peer .. "）的" .. kn[1] .. "信息（对方读不到配装），不能开局",
                         "NO " .. kn[2] .. " INFO FROM THE OPPONENT (" .. peer .. ") - CAN'T START WITH BANS" }, "none", k
            end
            local h = WBAN.hitsOf(k, l, ban)
            if h then
                return { "对方（" .. peer .. "）装着禁用" .. kn[1] .. " " .. h[1] .. "，不能开局", "THE OPPONENT (" .. peer .. ") HAS A BANNED " .. kn[2] .. " (" .. h[2] .. ")" }, "hit", k, h
            end
        end
    end
    return nil
end
-- §307 D4：这一场"第几回合"（开局资源 resm=每场只给一次时按它判断）。
-- 对决用对决的回合数；多人（非对决）保持现状（每次复活 = 新回合，多人那边 rulesRespawn 已经在管）；其余照旧 MATCH.round。
function NET.duelRoundNow()
    local sm = BASEHOOK.mp
    if sm and sm.inMp and sm.inMp() then
        local d = sm.duelInfo and sm.duelInfo()
        if d then return tonumber(d.round) or 1 end
        return 1
    end
    return MATCH.round or 1
end
-- §307 D4：规则指纹 RFP.build 的 bo / tl 覆盖。对决 = 1v1 的局数 / 时限；多人（非对决）= bo=0、多人时限；
-- 不在多人房 = nil（照旧用 1v1 的 MATCH.toWin / MATCH.tl）。fornet_match.lua 的 ctx.rfpOverride 可选回调也认它。
function NET.duelRfpOverride()
    local sm = BASEHOOK.mp
    if not (sm and sm.inMp and sm.inMp()) then return nil end
    local d = sm.duelInfo and sm.duelInfo()
    if d then return { bo = tonumber(d.bo) or 3, tl = tonumber(d.tl) or 0 } end
    local c = (sm.cfg and sm.cfg()) or {}
    return { bo = 0, tl = tonumber(c.tl) or 300 }
end
-- 进倒计时 / 开打时调：把自己的精纯杀气 / 暗源写成这一局定下的数。第一次调时记下对局前的值，回自由活动时 resRestore 还回去
-- （PvP 不该吃掉单机里攒的大招和暗源）
function NET.resApply(p1, why)
    if not valid(p1) then return end
    -- 12-22 里武林：开局资源 / 获取倍率只会写到真实角色上（紧接着就存真实进度、换成庞镇角色），那边用不上，还可能把改过的值存进真实进度 → 不写
    if BASEHOOK.modeHook("noRes", true) then return end
    local r = MATCH.res or NET.resNow()
    NET.ultxApply(p1, r.ultx or 100)                                      -- §113.4 获取倍率每回合都写
    if (r.resm or 0) == 0 and NET.duelRoundNow() > 1 then return end     -- §113.2 每场：只有第 1 回合给（§307 对决按对决回合数）
    if not MATCH.resSaved then
        MATCH.resSaved = { UltimateChargeCount = attrOf(p1, "UltimateChargeCount"), UltimateCharge = attrOf(p1, "UltimateCharge"),
                           SpiritShadow = attrOf(p1, "SpiritShadow") }
    end
    local want = { UltimateChargeCount = r.ult0, UltimateCharge = 0, SpiritShadow = r.sp0 }
    local parts, prev = {}, {}
    for a, v in pairs(want) do
        local c = attrOf(p1, a)
        if c and math.abs(c - v) > 0.01 then
            if not NET.resWrite(p1, a, v) then prev[a] = c end
            parts[#parts + 1] = string.format("%s %.1f → %d", a, c, v)
        end
    end
    if #parts > 0 then out("回合资源（%s）：%s", why, table.concat(parts, "，")) end
    if next(prev) then NET.resUi(p1, prev) end
end
-- §113.1 写一个属性：先走游戏自己的改属性函数（AttributeUtils.ModifyCharacterAttributeValue，ASC 广播，HUD 自己刷新）；
-- 不行再直接写（setAttr），返回 false 让调用方补刷 HUD（只补得了暗源 / 在攒的那格，格数的回调直接调会崩，实测 4）。
-- 每个属性第一次记一行走的哪条路
NET.resWay = {}
function NET.resWrite(p1, a, v)
    local ok, msg = false, "没有 attrModSet"
    if G.attrModSet then
        local okC, r1, r2 = pcall(G.attrModSet, p1, a, v)
        if okC then ok, msg = r1, r2 else msg = tostring(r1) end
    end
    if not ok then setAttr(p1, a, v) end
    local way = ok and "改属性函数" or "直接写"
    if NET.resWay[a] ~= way then
        NET.resWay[a] = way
        out("回合资源：%s 走%s（%s）", a, way, tostring(msg))
    end
    return ok
end
-- 直接写属性 HUD 收不到通知（W_WeaponUI 听的是 ASC 的属性变化），写完按它自己的回调补一下（pbz_game.lua weaponUiRefresh）。
-- prev = 改之前的值（属性名 → 值），只刷直接写了的
function NET.resUi(p1, prev)
    local old, new = {}, {}
    local KEY = { UltimateChargeCount = "cnt", UltimateCharge = "chg", SpiritShadow = "sp" }
    for a, k in pairs(KEY) do
        if prev[a] ~= nil then old[k], new[k] = prev[a], attrOf(p1, a) end
    end
    local ok, lines = pcall(G.weaponUiRefresh, old, new)
    if not ok then out("!! 回合资源：刷新 HUD 出错 %s", tostring(lines)); return end
    if #lines > 0 then out("回合资源：刷新 HUD")
        for _, l in ipairs(lines) do out("%s", l) end
    end
end
-- §113.4 精纯杀气获取倍率：第一次（倍率不是 100% 时）记下对局前的 UltimateChargeGainRateMultiplier，写成 它 × pct%；
-- MATCH.ultxSaved = 对局前的值 / false（读不到，这一场不管了）/ nil（还没动过）
NET.ULTX_ATTR = "UltimateChargeGainRateMultiplier"
function NET.ultxApply(p1, pct)
    local a = NET.ULTX_ATTR
    if MATCH.ultxSaved == nil then
        if pct == 100 then return end
        local cur, base = attrOf(p1, a)
        MATCH.ultxSaved, MATCH.ultxBase = cur or false, base
        if not MATCH.ultxSaved then out("!! 精纯杀气获取倍率：读不到 %s，这一场不改", a); return end
    end
    if not MATCH.ultxSaved then return end
    local v, c = MATCH.ultxSaved * pct / 100, attrOf(p1, a)
    if c and math.abs(c - v) > 0.001 then
        NET.resWrite(p1, a, v)
        out("精纯杀气获取倍率 %d%%：%s %.3f → %.3f（读回 %s）", pct, a, c, v, tostring(attrOf(p1, a)))
    end
end
function NET.ultxRestore(p1)
    local v, vb = MATCH.ultxSaved, MATCH.ultxBase
    MATCH.ultxSaved, MATCH.ultxBase = nil, nil
    if not (v and valid(p1)) then return end
    local c = attrOf(p1, NET.ULTX_ATTR)
    if c and math.abs(c - v) > 0.001 then NET.resWrite(p1, NET.ULTX_ATTR, v) end
    local _, cb = attrOf(p1, NET.ULTX_ATTR)            -- §170.7 改属性函数连基础值一起改，基础值单独写回
    if vb and cb and math.abs(cb - vb) > 0.0001 then G.setAttrBase(p1, NET.ULTX_ATTR, vb) end
    out("精纯杀气获取倍率：还原成对局前的 %.3f", v)
end
function NET.resRestore(p1)
    NET.ultxRestore(p1)
    local s = MATCH.resSaved
    MATCH.resSaved = nil
    if not (s and valid(p1)) then return end
    local prev = {}
    for a, v in pairs(s) do
        local c = attrOf(p1, a)
        if c and math.abs(c - v) > 0.01 and not NET.resWrite(p1, a, v) then prev[a] = c end
    end
    if next(prev) then NET.resUi(p1, prev) end
    out("回合资源：还原对局前的精纯杀气 %s 格（在攒 %s）、暗源 %s", tostring(s.UltimateChargeCount), tostring(s.UltimateCharge), tostring(s.SpiritShadow))
end
-- §116.2 只读诊断：每场第 1 回合倒计时时比我和替身的全部属性（pbz_game.lua attrDiff），差的记日志"属性对比"。
-- 用户"不确定伤害数值对不对"：本地 AI 扣血按我打在本机替身上的伤害算，替身没抄防御类属性；名字像防御 / 承伤的标 ★
NET.DIFF_DEF = { "Vulnerab", "Resist", "Defen", "Reduc", "Armor", "Tough", "Taken", "Mitig", "Absorb", "Protect" }
-- 12-09 只读诊断，两边各读 227 个属性，开局那一帧 9–13 ms：平时不写，net/attrdiff_on.txt 存在才写（每场开局看一次文件）
NET.ATTRDIFF_ON = NET_DIR .. "/attrdiff_on.txt"
function NET.attrDiffLog(p1)
    local f = io.open(NET.ATTRDIFF_ON, "r")
    if not f then return end
    f:close()
    local pup = puppet()
    if not (G.attrDiff and valid(p1) and valid(pup)) then return end
    local ok, d, total = pcall(G.attrDiff, p1, pup)
    if not ok then out("!! 属性对比出错 %s", tostring(d)); return end
    if not d then out("属性对比：读不到属性集"); return end
    local nDef = 0
    for _, x in ipairs(d) do
        for _, k in ipairs(NET.DIFF_DEF) do if x[1]:find(k, 1, true) then x.def = true end end
        if x.def then nDef = nDef + 1 end
    end
    table.sort(d, function(a, b) if a.def ~= b.def then return a.def == true end return a[1] < b[1] end)
    out("属性对比（你 vs 替身，共 %d 个属性，不一样的 %d 个，其中像防御 / 承伤的 %d 个 ★；格式 当前值(基础值)）：", total or 0, #d, nDef)
    for _, x in ipairs(d) do
        out("  %s%s  你 %.3f(%.3f)  替身 %.3f(%.3f)", x.def and "★ " or "", x[1], x[2], x[4] or 0, x[3], x[5] or 0)
    end
end

-- §144 标准数值模式（房间设置"标准数值"，用户 2026-11-07"不计双方各自成长，都用同一套完整角色的数值""直接拿我存档的数据作为基准"
-- "需要调整平衡的时候再从这个基础上调整不同武器 / 招式的伤害"）。基准 = 用户 11-07 的存档（tools/stat_probe/README.md 两次实测）：
--   属性：血 3086（基础 850 + 三种记忆之花）、攻击 / 杀气攻击 200（+ 杀气核心）、杀气上限 800、状态积累上限 3630、
--         精纯杀气格数上限 3 / 暗源上限 6（天赋）
--   天赋：没开轮回的全满 = 下面 24 个 GE_Talent_* + 天赋树的加药次数 / 大招不清零（饰品槽那 4 个不给，配装用各自的）
--   武器 / 影之武装：全 30 级、轮回 0。等级是伤害倍率 AttackMultipliers = 1 + 0.1 ×（等级 − 1），30 级 3.9
-- 做法（用户选"替身乘系数"，不碰存档）：
--   · 自己：开局把上面的属性写成基准（走 §113 的改属性函数），缺的天赋 GE 临时挂上；结束还原、挂上的摘掉；
--     对局期间进游戏自带的"否决存档"（EnterSaveVeto），结束退出——临时改的东西不会被自动存档写进硬盘
--   · 替身：攻击 / 杀气攻击用基准 200（对方包里的 att= 别的项照用，饰品效果是各自的）；伤害在挨打方本机按本机存档里那把武器的
--     等级算（推测，待低等级存档实测），所以替身攻击力再乘 3.9 ÷ 本机那把的倍率，本机 30 级就是 ×1；天赋按基准补齐
--   · 只用自己存档里有的装备（规则 2）；饰品精炼等级暂不统一（"未强化"待做）
STD = {
    ATTR = { Health_Max = 3086, Infliction_Max = 3630, Attack = 200, ShachiAttack = 200, Shachi_Max = 800,
             UltimateChargeCount_Max = 3, SpiritShadow_Max = 6 },
    ORDER = { "Health_Max", "Infliction_Max", "Shachi_Max", "Attack", "ShachiAttack", "UltimateChargeCount_Max", "SpiritShadow_Max" },
    LEVEL = 30,
    TALENT_GE = { "DecreaseStanceShachiCost", "DecreaseSwitchWeaponCooldown", "DecreaseSwitchWeaponCooldown_2", "EnableDashDuringLightAttack",
                  "EnableDashEscapeWhenBroken", "EnableDashEscapeWhenBroken_GrantGA", "EnableDrawAttack", "EnableExecutionRecoverBullet",
                  "EnableExecutionRecoverHealthAndShachi", "EnableIntoSuperSprint", "EnableNotConsumeBullet", "EnableOffset",
                  "EnablePerfectDeflectRecoveryShachi", "EnableRecoveryMedicine", "EnableShachiAttachWhenNotEnoughShachi", "EnableSkipJump",
                  "EnableTenacity", "EnableUseMedicineWhenHit", "IncreaseShachiWeaponMaxCount", "IncreaseShachiWeaponMaxCount_2",
                  "IncreaseUltimateCharge", "IncreaseUltimateCharge_2", "ShachiWeaponExecution", "UltimateInvulnerable" },
    TALENT_DIR = "/PBZCombatAsset/Prototypes/GameplayEffects/Talent/",
    TREE_GE = { "GE_AddMedcineTime", "GE_NoClearUltimateChrage" },
    TREE_DIR = "/Game/PBZContent/Blueprint/Ability/GameplayEffects/AbilityTree/",
    TALENT_GA = { "GA_Talent_EnableIntoSuperSprint_C", "GA_Talent_EnableTenacity_C", "GA_Talent_PerfectDeflectRecoveryShachi_C" },
    -- 武器配置所在的文件夹 → 存档里的武器 ID（DT_WeaponData / DT_ShaqiWeaponData 引用的配置路径对存档的 25 / 24 个 ID）
    WEAPON = { Tang = "Tang", HeiMoShang = "Tang", Long = "Long", Double = "Double", WoodenSword = "WoodenSwordHun", Iron = "IronBlade",
               GuiTouBlade = "GuiTouBlade", ChiZheCanJian = "ChiZheCanJian", ZhanMaBlade = "ZhanMaBlade", SnakeDual = "SnakeDual",
               BronzeSword = "RenOuQingTongJian", YuuBlade = "YuuBlade", LuanYing = "LuanYing", PoJun = "PoJun", DualHook = "DualHook",
               ShuangYue = "TianShaShuangYue", SlitheringSword = "SlitheringSword", BaiShanFengLeiJian = "BaiShanShuangJian",
               Horizontal = "HorizontalBlade", JadeDualChakram = "JadeDualChakram", BaiYing = "BaiYing", YanYueDao = "RenOuYanYueDao",
               ChaosBlade = "CiGuHunDun", Jigsaw = "Jigsaw", XieShan = "FangHuaXieShan", ZiMingJian = "ZiMingJian" },
    SHACHI = { BrutalAxe = "BrutalAxe", CaoOuSiXian = "CaoOuSiXian", DuYanBow = "DuYanGong", HuangJinHuoChong = "HuangJinHuoChong",
               HuoLiuXing = "HuoLiuXing", JianKeZhaoJiLing = "JianKeZhaoJiLing", JinGua = "JinGua", KuYeSiZhuChuan = "KuYeSiZhuChuan",
               LionHead = "LionHead", Lute = "CuiXinPiPa", MiaoShouFeiDao = "MiaoShouFeiDao", Mojian = "MoJian", NiTouChe = "NiTouche",
               ShachiHook = "ShachiHook", TanLang = "TanLang", ThunderSpear = "ThunderSpear", TieKuangQuanTao = "TieGongZhuQuanTao",
               TigerCannon = "TigerCannon", UnnamedBow = "UnnamedBow", XuKongHuaShan = "XuKongHuaShan", XueDiZi = "XueDiZi",
               YouLongCha = "YouLongCha", YouLongHead = "YouLongTou", ZhuoBiDun = "ZhuoBiDun" },
    VETO_ID = "PBZ_MP_StandardStats",
    lv = {},            -- 本机等级缓存：(w|s):武器 ID → 等级 / false（每场开局清）
    saved = nil,        -- 对局前的属性（属性名 → 值）；nil = 这场还没开始改
    added = nil,        -- 这场给自己挂上的天赋 GE 路径
    pupAdded = {},      -- 替身路径 → 给它挂上的（替身换了自然重新补）
    veto = false,
    enforceAt = -100,
    forced = nil,       -- 我们正套着临时强制配装的武器 ID（nil = 没套）
    forceTried = nil,   -- 这把已经判断过（不用套 / 套不上），换武器前不再试
    cleaned = false,    -- 进游戏后清过残留没有
    -- 主武器临时强制配装的总开关。11-07 20:08 二周目实测：强制配装会把武器组第二把、影之武装、饰品**全部卸掉**（只剩那一把）→ main 上关着。
    -- exp/std-loadout（方案 B，20:27 实测通过）：套完用游戏的临时整套配装快照把两把武器 / 两件影武装回去、逐格装回饰品。
    -- 11-08 01:1x 实测：对局中切武器重新套会"切过去又被拉回来"、而且强制配装同时只能一把 → 改走方案 A+（STD.gearOn），这里关掉，代码留着
    USE_FORCE = false,
    gearSlots = nil,    -- 方案 A+ 换过配置的格子 { { slot, idx, base, cfg, id, label }, … }；nil = 这场还没换
    gearMine = nil,     -- 方案 A+ 我们正挂着的 30 级效果（类路径 → true）；nil = 这场还没开始
    gearKey = nil,      -- 上次按哪把武器 / 哪件影武挂的（"主|影"）
    gearFix = 0,        -- 对局中发现配置被换回去、重新换的次数（到 GEAR_FIX_MAX 不再换）
    GEAR_FIX_MAX = 6,
    pushed = false,     -- 套强制配装后 Push 过配装快照（还原时先 Pop）
    FORCE_EVERY = 0.3,  -- 对局中多久看一次手上的武器（换了就换套）
    forceAt = -100,
    -- 21:06 实测死循环（套 Tang、Push 后读到手上是 Double → 当成切武器 → 套 Double → 读到 Tang …每 0.5 秒一次，30 秒后崩溃）：
    SETTLE = 3.0,       -- 换套后这么多秒内不认"切武器"
    settleUntil = -100,
    seen = nil,         -- 防抖：上一次读到的"新"武器（连续两次读到同一把才算切了）
    GUARD_N = 4,        -- GUARD_SEC 秒内换套到 GUARD_N 次 → 本场停用强制配装
    GUARD_SEC = 20.0,
    forceTimes = {},
    disabled = false,   -- 本场停用了（STD.restore 清）
    -- 正式能拿到的 66 件饰品（catalog 去掉 7 件残留）：游戏没有"读装了哪些"的函数，逐个问 IsEquipAccessory
    ACCESSORIES = { "AC_ActHit", "AC_AnimMovement", "AC_Attack", "AC_BigHit", "AC_Bleed", "AC_BreakAttack", "AC_BreakDrink",
                    "AC_BreakRecover", "AC_BreakRegen", "AC_BreakShield", "AC_Chaos", "AC_Combo", "AC_Control", "AC_Counter", "AC_Deflect",
                    "AC_Double", "AC_Drink", "AC_DrinkCost", "AC_Electrified", "AC_ElementRegen", "AC_Elemental", "AC_EvadePhantom",
                    "AC_Execution", "AC_ExecutionSwitchCool", "AC_Frost", "AC_Health", "AC_HealthResistance", "AC_HeavyAttackCost",
                    "AC_HeavyAttackDamage", "AC_HeavyAttackShachi", "AC_Ignite", "AC_Long", "AC_Loot", "AC_LowHealth", "AC_LowShachi",
                    "AC_MagicWeapon", "AC_MartialWeapon", "AC_PerfectFrame", "AC_Poison", "AC_PoisonRegen", "AC_PowerWeapon",
                    "AC_RandomDrink", "AC_Ranged", "AC_RangedWeapon", "AC_ResistBleed", "AC_ResistFire", "AC_ResistIce",
                    "AC_ResistNonBreak", "AC_ResistPoison", "AC_ResistRanged", "AC_ResistThunder", "AC_Rider", "AC_Shachi",
                    "AC_ShachiAttack", "AC_ShachiCool", "AC_ShachiRegen", "AC_ShachiWeapon", "AC_SpiritShadow", "AC_Stance", "AC_Stealth",
                    "AC_SummonDuration", "AC_SwitchEndure", "AC_Tang", "AC_TimerEndure", "AC_UltimateBreak", "AC_UltimateCharge" },
}
STD.FORCE_FILE = NET_DIR .. "/std_forced.txt"   -- 账本：套着时写武器 ID，还原后删；进游戏时据此清残留（只清我们留下的）
function STD.mult(lv) return (lv and lv > 1) and (1 + 0.1 * (lv - 1)) or 1.0 end
function STD.active() return NET.flagNow("std") end
function STD.talentPath(n) return STD.TALENT_DIR .. "GE_Talent_" .. n .. ".GE_Talent_" .. n .. "_C" end
function STD.treePath(n) return STD.TREE_DIR .. n .. "." .. n .. "_C" end
-- 武器配置路径 → 存档 ID, 是不是影之武装。文件夹名不分大小写（游戏包里是 JigSaw / MoJian，表里是 Jigsaw / Mojian）
function STD.idOf(path)
    if not path then return nil end
    if not STD.lowerMap then
        STD.lowerMap = { w = {}, s = {} }
        for k, v in pairs(STD.WEAPON) do STD.lowerMap.w[k:lower()] = v end
        for k, v in pairs(STD.SHACHI) do STD.lowerMap.s[k:lower()] = v end
    end
    local f = path:match("/Hun/Weapon/([%w_]+)/")
    if f then return STD.WEAPON[f] or STD.lowerMap.w[f:lower()], false end
    f = path:match("/Hun/ShaqiWeapon/([%w_]+)/")
    if f then return STD.SHACHI[f] or STD.lowerMap.s[f:lower()], true end
    return nil
end
-- 本机存档里这把的等级（缓存）；读不到 = nil
function STD.localLevel(id, shachi)
    local k = (shachi and "s:" or "w:") .. id
    if STD.lv[k] == nil then
        local lv, err = G.weaponLevel(id, not shachi)
        STD.lv[k] = lv or false
        out("武器等级：本机%s %s 的等级 %s", shachi and "影之武装" or "武器", id, lv and tostring(lv) or ("读不到（" .. tostring(err) .. "）"))
    end
    return STD.lv[k] or nil
end
-- 本机存档里这把铸魂过没有（缓存）；读不到 = false
function STD.localSnapped(id, shachi)
    local k = (shachi and "S:" or "W:") .. id
    if STD.lv[k] == nil then STD.lv[k] = G.weaponSnapped(id, not shachi) == true end
    return STD.lv[k]
end
-- §148 替身打我时游戏乘的等级倍率（11-08 08:1x–08:27 假对手实测，固定攻击 100、标准数值 / 武器平衡关；HANDOVER §148）：
-- 替身那把**装在我的武器槽里** → 我存档里那把的 1 + 0.1 ×（等级 − 1），铸魂不影响（二周目装着的长形黑伤 30 级铸魂 −312 = 80 × 3.9）；
-- 没装 / 没有 → ×1（二周目没装的木剑 30 级、黑伤 30 级都是 ×1；新档把 3 级黑伤卸下后 −96 → −80）。
-- 以前"铸魂过 = ×1"是把"没装着"误认成了铸魂（§146.3 作废）
STD.EQUIP_SEC = 2.0
STD.eq = { at = -100 }
-- 我现在装着的主武器 / 影之武装（背包的装备列表，存档 ID；每 EQUIP_SEC 秒最多读一次）。读不到 = nil
function STD.equipped(id, shachi)
    local tn = os.clock()
    if tn - STD.eq.at >= STD.EQUIP_SEC then
        local mains, shaqis = G.loadoutLists()
        local function toSet(list)
            if not list then return nil end
            local s = {}
            for _, x in ipairs(list) do s[x:lower()] = true end
            return s
        end
        STD.eq = { at = tn, w = toSet(mains), s = toSet(shaqis) }
    end
    local s = shachi and STD.eq.s or STD.eq.w
    if not s then return nil end
    return s[id:lower()] == true
end
function STD.localMult(id, shachi)
    local lv = STD.localLevel(id, shachi)
    if not lv then return nil, "本机等级读不到" end
    if lv < 1 then return 1.0, "本机没有这把" end
    local eq = STD.equipped(id, shachi)
    if eq == false then return 1.0, string.format("本机 %d 级、没装着", lv) end
    return STD.mult(lv), string.format("本机 %d 级%s", lv, eq == nil and "（装备列表读不到，按装着算）" or "、装着")
end
-- 标准数值的基准 = 30 级装着（×3.9）
STD.TARGET_MULT = STD.mult(STD.LEVEL)
-- 替身这一招的等级系数：目标倍率 ÷ 本机倍率。返回 系数, 说明（认不出 / 读不到 → 1；普通房间对方没发等级 → 1, nil）
-- 目标：标准数值 = 30 级；§148 普通房间 = 对方那把的倍率（状态包 wlv=，对方手上那把一定装着）
function STD.levelScale(edge, pup, refreshShadow)
    local std = STD.active()
    local rlv = edge and NET.rlvS or NET.rlvW
    if not std and not rlv then return 1.0, nil end
    local path = edge and NET.rwcs or NET.rwc
    local id, shachi = STD.idOf(path)
    if not id then return 1.0, "认不出武器 " .. tostring(path) end
    local localId, label = id, id
    -- 巨凶斧档位可以回放成功，即便装槽失败。实测原生伤害仍按替身当前的影武结算。
    if edge and shachi and id == "BrutalAxe" and pup then
        local actualId, actualShachi = STD.idOf(LO.actualShachi(pup, refreshShadow))
        if actualShachi and actualId and actualId ~= id then
            localId, label = actualId, id .. "（替身槽 " .. actualId .. "）"
        end
    end
    local m, why = STD.localMult(localId, shachi)
    if not m then return 1.0, label .. " " .. why end
    if std and BASEHOOK.modeHook("peerLevel") then      -- 玩法自己的局内强化（庞镇）：按对方发来的等级，没发 = 1 级
        local lv = rlv or 1
        return STD.mult(lv) / m, string.format("%s 对方局内强化 %d 级 / %s", label, lv, why)
    end
    if std then return STD.TARGET_MULT / m, label .. " " .. why end
    return STD.mult(rlv) / m, string.format("%s 对方 %d 级 / %s", label, rlv, why)
end
-- §183 裂斩（L1+圈，双手武器共用 GA_GlobalActionAbility_LieZhan_*）出招时对方游戏把手上换成占位武器 Weapon_Hun_MoQie，
-- 不吃武器等级倍率（11-09 实测，伤害 50%：替身也换成 MoQie 时一下 1061 / 1071；包里还是 Long、本机没装着 ×3.9 时一下打满 3857）。
-- 裂斩期间按"总倍率 ×1"：游戏按本机存档给替身手上那把乘的倍率 m 除掉（MoQie / 认不出 → 1）。没开标准数值、对方也没发等级 → 和 levelScale 一样不管
function STD.flatScale(edge)
    local rlv = edge and NET.rlvS or NET.rlvW
    if not STD.active() and not rlv then return 1.0, nil end
    local id, shachi = STD.idOf(edge and NET.rwcs or NET.rwc)
    if not id then return 1.0, "裂斩按 ×1（手上是占位武器 / 认不出）" end
    local m = STD.localMult(id, shachi)
    if not m or m <= 0 then return 1.0, "裂斩按 ×1（" .. id .. " 本机等级读不到）" end
    return 1.0 / m, string.format("裂斩按 ×1（%s 本机倍率 %.2f 除掉）", id, m)
end
-- §148 发给对方：我手上武器 / 当前影之武装在我存档里的等级，wlv=<武器>:<影之武装>（认不出 / 读不到 = -）
-- 玩法的局内强化等级（庞镇；BASEHOOK.modeHook("gearLevel")）：nil = 没有
function STD.gearLevel()
    local h = BASEHOOK.modeHook("gearLevel")
    if type(h) ~= "function" then return nil end
    local ok, lv = pcall(h)
    lv = ok and tonumber(lv) or nil
    return lv and lv >= 1 and math.floor(lv) or nil
end
-- 局内强化：锁定的攻击 / 杀气攻击再乘 倍率(局内等级) ÷ 本机存档里手上那把的倍率（游戏打怪按存档等级乘，这里抵掉）
STD.GEAR_ATTR = { Attack = false, ShachiAttack = true }     -- 属性 → 按手上的影之武装（true）还是主武器算
function STD.gearScale(p1, a)
    local shachi = STD.GEAR_ATTR[a]
    if shachi == nil then return 1.0 end
    local lv = STD.gearLevel()
    if not lv then return 1.0 end
    local id = STD.idOf(LO.heldConfig(p1, shachi and LO.slotShachi() or nil))
    local m = id and STD.localMult(id, shachi) or 1.0
    return STD.mult(lv) / ((m and m > 0) and m or 1.0)
end
function STD.wireLv()
    local glv = STD.gearLevel()
    if glv then return glv .. ":" .. glv end      -- 局内强化：两样都按局内等级发
    local cached = STD.wireLvCache
    if cached and cached.lv == STD.lv and cached.wc == NET.wcStr and cached.wcs == NET.wcsStr then
        return cached.wire
    end
    local function one(path)
        local id, shachi = STD.idOf(path)
        local lv = id and STD.localLevel(id, shachi)
        return lv and tostring(lv) or "-"
    end
    local wire = one(NET.wcStr) .. ":" .. one(NET.wcsStr)
    STD.wireLvCache = { lv = STD.lv, wc = NET.wcStr, wcs = NET.wcsStr, wire = wire }
    return wire
end
-- 角色缺的基准天赋 GE 挂上，返回挂上的路径表
function STD.addTalents(actor, label)
    local have = G.geSet(actor)
    if not have then out("!! 标准数值：读不到%s身上的效果，天赋不补", label); return {} end
    local added = {}
    local function one(short, path)
        if not have[short] then
            LO.applyGE(actor, path, "标准数值：给" .. label .. "补天赋 " .. short)
            added[#added + 1] = path
        end
    end
    for _, n in ipairs(STD.TALENT_GE) do
        if not STD.blockOn(n) then one("GE_Talent_" .. n, STD.talentPath(n)) end      -- §232 屏蔽的天赋不补（数值表里写了也不补）
    end
    for _, n in ipairs(STD.TREE_GE) do one(n, STD.treePath(n)) end
    out("标准数值：%s天赋补了 %d 个（基准 %d 个）", label, #added, #STD.TALENT_GE + #STD.TREE_GE)
    return added
end
-- §232 标准数值屏蔽的天赋（用户 11-11："标准模式下，屏蔽绝处逢生天赋效果（参考瞬影的cd做法）"）
-- 绝处逢生 = UI_AbilityName_18"每场战斗，可免疫一次会使生命值降低至 10% 以下的攻击" = GE_Talent_EnableTenacity
--   （资产：GE 用 GrantAndActivateAbilities 给 GA_Talent_EnableTenacity、TargetTags 给 CharacterState.Talent.EnableTenacity；
--    GA 等 GameplayEvent.Damage.Pretake、读血量、HasMatchingGameplayTag(EnableTenacity / .CoolingDown)、播 SFX_Combat_Hun_Buff_Reborn；
--    "每场一次"靠 GE_Talent_EnableTenacity_Cooldown 给 .CoolingDown 标签）
-- 做法照 §200.13 瞬影冷却：标准数值对局期间把天赋 GE 从自己 / 替身身上摘掉（标签跟着没），GA 还挂着就 ClearAbility；
-- 回自由活动挂回去（天赋 GE 是运行时的，存档只记天赋树，不进存档）。对局中每 2 秒查一次，游戏又挂上就再摘。
-- 替身被动同步（LO.syncPas）在标准数值下也不给替身这个 GA。net/talblock_off.txt 存在 = 不屏蔽（出问题时不用重新部署）
STD.BLOCK_TAL = { EnableTenacity = { ga = "GA_Talent_EnableTenacity_C", tag = "CharacterState.Talent.EnableTenacity", zh = "绝处逢生" } }
STD.BLOCK_OFF = NET_DIR .. "/talblock_off.txt"
STD.blocked, STD.pupBlocked, STD.blockN = nil, {}, { off = 0, re = 0 }
function STD.blockOff()
    local f = io.open(STD.BLOCK_OFF, "r")
    if f then f:close(); return true end
    return false
end
function STD.blockOn(n) return STD.BLOCK_TAL[n] ~= nil and not STD.blockOff() end
-- 这个角色的技能格里类名是 ga 的格（ClearAbility 用的 Handle 表）
function STD.gaSpecs(actor, ga)
    local asc = ascOf(actor)
    local items = valid(asc) and rawProp(rawProp(asc, "ActivatableAbilities"), "Items")
    if not items then return asc, {} end
    local hs = {}
    eachArr(items, function(_, spec)
        local ab = rawProp(spec, "Ability")
        local okC, cls = false, nil
        if valid(ab) then okC, cls = pcall(function() return ab:GetClass() end) end      -- 空对象不调 GetClass（v0.27.7）
        if okC and ((G.LO and G.LO.classShort) and G.LO.classShort(cls) or shortName(full(cls))) == ga then hs[#hs + 1] = rawProp(rawProp(spec, "Handle"), "Handle") end
    end)
    return asc, hs
end
-- 摘掉屏蔽的天赋，返回摘掉的 GE 路径表（读不到身上的效果 = nil，下次再来）；quiet = 身上没有时不记日志（每 2 秒复查用）
function STD.blockTalents(actor, label, quiet)
    if not valid(actor) then return nil end
    if STD.blockOff() then
        if not quiet then out("§232 标准数值屏蔽天赋：有 net/talblock_off.txt，%s不屏蔽", label) end
        return {}
    end
    -- 12-09 对局中每 2 秒复查（quiet）：身上效果条数 / 技能格数和上次查完一样就不再把全部效果走一遍（自己 + 替身一次 ~30 ms）；
    -- 游戏又挂上绝处逢生 = 效果条数变了，照样会查到。每 STD.BLOCK_FULL 秒照旧整查一次兜底
    local key = quiet and pathOf(actor) or nil
    local sig = key and G.arrCounts and G.arrCounts(actor) or nil
    local k = key and STD.blockShape[key]
    if sig and k and k.sig == sig and os.clock() - k.at < STD.BLOCK_FULL then return {} end
    local have = G.geSet(actor)
    if not have then if not quiet then out("!! §232 标准数值屏蔽天赋：读不到%s身上的效果，下次再摘", label) end; return nil end
    local done = {}
    for n, info in pairs(STD.BLOCK_TAL) do
        local short, path = "GE_Talent_" .. n, STD.talentPath(n)
        if have[short] then
            local ok = LO.removeGE(actor, path, "§232 标准数值：摘掉" .. label .. "的天赋 " .. short .. "（" .. info.zh .. "）")
            local still = ok and (G.geSet(actor) or {})[short]
            if ok and not still then done[#done + 1] = path end
            -- GE 摘了 GA 一般跟着撤；还在就清掉（挂回 GE 时游戏会重新给并激活）
            local asc, hs = STD.gaSpecs(actor, info.ga)
            local cleared = 0
            for _, h in ipairs(hs) do
                if LO.clearAbility(asc, h) then cleared = cleared + 1 end
            end
            local tagLeft = false
            for _, t in ipairs(tagsOf(actor) or {}) do if t == info.tag then tagLeft = true end end
            STD.blockN.off = STD.blockN.off + 1
            out("§232 标准数值屏蔽%s %s：GE %s；GA 摘 GE 后还剩 %d 个、清掉 %d 个；标签 %s（第 %d 次）", label, info.zh,
                (ok and not still) and "已摘" or (ok and "!! 调用成功但还在身上" or "!! 摘失败"), #hs, cleared,
                tagLeft and "!! 还在" or "已没有", STD.blockN.off)
        elseif not quiet then
            out("§232 标准数值屏蔽%s %s：身上本来没有 %s", label, info.zh, short)
        end
    end
    if key then
        local now2 = G.arrCounts and G.arrCounts(actor) or nil      -- 按摘完的样子记
        STD.blockShape[key] = now2 and { sig = now2, at = os.clock() } or nil
    end
    return done
end
STD.blockShape, STD.BLOCK_FULL = {}, 30.0
-- 把摘掉的挂回去（身上已经有了就不挂）
function STD.unblockTalents(actor, list, label)
    if not (list and #list > 0 and valid(actor)) then return end
    local have = G.geSet(actor) or {}
    for _, path in ipairs(list) do
        local short = STD.geShort(path)
        if have[short] then out("§232 %s的天赋 %s 已经在身上，不用挂回", label, short)
        else LO.applyGE(actor, path, "§232 标准数值结束：给" .. label .. "挂回天赋 " .. short) end
    end
end
-- 自己 / 替身：第一次摘（STD.apply）和每 2 秒复查（STD.tick）都走这里
function STD.blockSelf(p1, quiet)
    local got = STD.blockTalents(p1, "自己", quiet)
    if not got then return end
    STD.blocked = STD.blocked or {}
    for _, path in ipairs(got) do
        local dup = false
        for _, x in ipairs(STD.blocked) do if x == path then dup = true end end
        if not dup then STD.blocked[#STD.blocked + 1] = path end
        if quiet then STD.blockN.re = STD.blockN.re + 1 end
    end
end
function STD.blockPup(pup, quiet)
    if not valid(pup) then return end
    local key = pathOf(pup)
    local got = STD.blockTalents(pup, "替身", quiet)
    if not got then return end
    local list = STD.pupBlocked[key] or {}
    for _, path in ipairs(got) do
        local dup = false
        for _, x in ipairs(list) do if x == path then dup = true end end
        if not dup then list[#list + 1] = path end
    end
    STD.pupBlocked[key] = list
end
-- 自己的属性写成基准（第一次碰到的属性记下对局前的值）；health = true 时顺手回满血（回合开始）
-- §170.5 饰品从标准数值里拿出来（用户 11-09"不如彻底把饰品从标准数值里提出来"）：锁的 7 个属性 = 基准 + 身上饰品给的
-- （加的先加、乘的后乘；读饰品效果自己的 Modifiers）。以前直接锁基准，加血 / 加攻击的饰品在标准数值里不起作用
function STD.accBonus(p1, effects)
    local add, mul, madd, parts = {}, {}, {}, {}
    effects = effects or G.geMods(p1, function(n) return n:find("_Accessory_", 1, true) ~= nil end) or {}
    for _, e in ipairs(effects) do
        if e.n:find("_Accessory_", 1, true) then
            for _, md in ipairs(e.mods) do
                if STD.ATTR[md.a] then
                    if md.op == 0 then add[md.a] = (add[md.a] or 0) + md.v
                    elseif md.op == 1 then madd[md.a] = (madd[md.a] or 0) + (md.v - 1)  -- MultiplyAdditive：几个 ×1.25 是加起来
                    elseif md.op == 4 then mul[md.a] = (mul[md.a] or 1) * md.v end     -- MultiplyCompound：连乘
                    parts[#parts + 1] = string.format("%s %s op%d %.3f", e.n, md.a, md.op, md.v)
                end
            end
        end
    end
    local sig = table.concat(parts, "，")
    if sig ~= STD.bonusSig then STD.bonusSig = sig; out("标准数值：饰品给锁定属性的加成：%s", sig ~= "" and sig or "（无）") end
    for a, v in pairs(madd) do mul[a] = (mul[a] or 1) * (1 + v) end
    return add, mul
end
-- §349 武器状态给锁定属性的加成（黑魔伤魔剑 / 妖锯狂暴 GE_Hun_*_Buff：Attack op1 1.2、ShachiAttack op4 0.33，ABUF.ATK_GE）。
-- 以前锁定属性只算饰品，魔剑 / 狂暴的 ×1.2 每 2 秒被写回基准（11-16 15:37:33 / 15:38:19 / 15:38:41"属性被改回去了，重写：Attack 240→200"）。
-- 本机（STD.writeAttrs）和替身（LO.apply）都用这个。同名效果只算一份（替身自己放出来一份、wge= 又挂一份时）。
-- 返回 加, 乘加（MultiplyAdditive 的 Σ(v-1)）, 连乘, 说明（空 = 没有）
function STD.stateMods(actor, effects)
    local add, madd, comp, parts, seen = {}, {}, {}, {}, {}
    effects = effects or G.geMods(actor, function(n) return ABUF.ATK_GE[n] ~= nil end) or {}
    for _, e in ipairs(effects) do
        if ABUF.ATK_GE[e.n] ~= nil and not seen[e.n] then
            seen[e.n] = true
            for _, md in ipairs(e.mods) do
                if STD.ATTR[md.a] then
                    if md.op == 0 then add[md.a] = (add[md.a] or 0) + md.v
                    elseif md.op == 1 then madd[md.a] = (madd[md.a] or 0) + (md.v - 1)
                    elseif md.op == 4 then comp[md.a] = (comp[md.a] or 1) * md.v end
                    parts[#parts + 1] = string.format("%s %s op%d %.3f", e.n:gsub("^GE_Hun_", ""), md.a, md.op, md.v)
                end
            end
        end
    end
    return add, madd, comp, table.concat(parts, "，")
end
-- §170.5 对局前的属性要在饰品换级（ACC.apply）之前记：倒计时里先调这个，writeAttrs 记 saved 时优先用它
function STD.capture(p1)
    if not (STD.active() and valid(p1)) or STD.pre then return end
    STD.pre, STD.preBase = {}, {}
    local read = G.attrReadBatch and G.attrReadBatch(p1)
    if not read then read = function(a) return attrOf(p1, a) end end
    for _, a in ipairs(STD.ORDER) do STD.pre[a], STD.preBase[a] = read(a) end
    local ok, add, mul = pcall(STD.accBonus, p1)
    STD.preAdd, STD.preMul = ok and add or {}, ok and mul or {}
end
-- §170.9 写锁定属性：基础值 = base、当前值 = cur。血 / 攻 / 杀气上限这些直接写——游戏的改属性函数（GE_MA_*_Override）对
-- 带饰品乘法加成的属性会算歪（11-09 08:19 实测 Health_Max 要 3857.5 写成 7616.25），还把加成写进基础值；
-- 两个格数上限照旧走改属性函数（HUD 要通知，§113），写完再把基础值单独摆正
STD.VIA_MOD = { UltimateChargeCount_Max = true, SpiritShadow_Max = true }
-- 11-09 08:28 实测：BaseValue 是"没吃永久道具"的底子（Health_Max 850、Attack 100），记忆之花 / 杀气核心 / 饰品都是效果叠上去的。
-- 所以只改当前值、基础值永远不动（改属性函数顺手改了的就摆回对局前的），游戏重算时自然回到玩家自己的值
function STD.put(p1, a, cur)
    local _, b0 = attrOf(p1, a)
    local keep = STD.savedBase and STD.savedBase[a] or b0
    if STD.VIA_MOD[a] then NET.resWrite(p1, a, cur) end
    local c, cb = attrOf(p1, a)
    if c and math.abs(c - cur) > 0.01 then G.setAttrCur(p1, a, cur) end
    if keep and cb and math.abs(cb - keep) > 0.001 then G.setAttrBase(p1, a, keep) end
end
function STD.writeAttrs(p1, health)
    local parts = {}
    -- 一次遍历本机效果，饰品和武器状态各按原规则汇总。
    local okE, effects = pcall(G.geMods, p1, function(n)
        return n:find("_Accessory_", 1, true) ~= nil or (ABUF and ABUF.ATK_GE[n] ~= nil)
    end)
    effects = okE and (effects or {}) or nil
    local okB, add, mul = pcall(STD.accBonus, p1, effects)
    if not okB then add, mul = {}, {} end
    local okS, sadd, smadd, scomp, ssig = pcall(STD.stateMods, p1, effects)       -- §349 魔剑 / 狂暴
    if not okS then sadd, smadd, scomp, ssig = {}, {}, {}, "" end
    if ssig ~= (STD.stateSig or "") then
        STD.stateSig = ssig
        STD.stateLogs = (STD.stateLogs or 0) + 1
        if STD.stateLogs <= 60 then out("§349 标准数值：武器状态给锁定属性的加成：%s", ssig ~= "" and ssig or "（无，按基准 + 饰品）") end
    end
    local read = G.attrReadBatch and G.attrReadBatch(p1)
    if not read then read = function(a) return attrOf(p1, a) end end
    for _, a in ipairs(STD.ORDER) do
        local want = (STD.ATTR[a] + (add[a] or 0) + (sadd[a] or 0)) * (mul[a] or 1) * (1 + (smadd[a] or 0)) * (scomp[a] or 1)
        local c, cb = read(a)
        if STD.GEAR_ATTR[a] ~= nil then want = want * STD.gearScale(p1, a) end      -- 玩法的局内强化（庞镇）
        if c then
            if STD.saved and STD.saved[a] == nil then
                STD.saved[a] = (STD.pre and STD.pre[a]) or c
                STD.savedBase = STD.savedBase or {}
                STD.savedBase[a] = (STD.preBase and STD.preBase[a]) or cb
                if not STD.preAdd then STD.preAdd, STD.preMul = add, mul end
            end
            if math.abs(c - want) > 0.01 then
                STD.put(p1, a, want)
                parts[#parts + 1] = string.format("%s %.0f→%.0f（读回 %s）", a, c, want, tostring(attrOf(p1, a)))
            end
        end
    end
    if health then
        local hm = attrOf(p1, "Health_Max")
        if hm and (attrOf(p1, "Health") or 0) < hm - 0.5 then NET.resWrite(p1, "Health", hm) end
    end
    return parts
end
-- 主武器临时 30 级 + 铸魂：走游戏自带的临时强制配装（HANDOVER §144 18:1x 实测：等级 / 铸魂 / 升级解锁的招和效果都由游戏处理，
-- Restore 干净还原；只认背包里有的；存档会写进去但带 ForcedLoadoutActive / OrigLevel 标记，读回后 Restore 照样能还原）。
-- 手上那把已经 30 级、铸魂过 → 不套（满级玩家什么都不变）；游戏自己正在强制配装（剧情）→ 不套、不碰
function STD.force(p1, tn)
    if not STD.USE_FORCE or STD.disabled then return end
    local id = STD.idOf(LO.heldConfig(p1))
    if tn and STD.verify then                          -- Push 后的确认（见上）
        local v = STD.verify
        if tn < v.at then return end
        if id == v.id then
            out("标准数值：确认手上是 %s（Push 主序号 %d）", id, v.mi)
            STD.verify = nil
        elseif not v.retried and #v.mains > 1 then
            local mi2 = (v.mi == 0) and 1 or 0
            out("!! 标准数值：Push(主序号 %d) 后手上是 %s（要的是 %s），改用序号 %d 再 Push", v.mi, id, v.id, mi2)
            G.loadoutPop()
            local okP = G.loadoutPush(v.mains, v.shaqis, mi2, v.si)
            STD.pushed = okP and G.loadoutSnapshot() == true
            v.mi, v.retried, v.at = mi2, true, tn + 0.6
            STD.settleUntil = tn + STD.SETTLE
        else
            STD.disabled, STD.verify = true, nil
            out("!! 标准数值：两个序号 Push 后手上都不是 %s（是 %s），本场停用强制配装", v.id, id)
            STD.unforce("Push 对不上")
        end
        return
    end
    if not id or id == STD.forced or id == STD.forceTried then STD.seen = nil; return end
    if tn then                                         -- 对局中（STD.tick 来的）：防抖 + 换套后静默
        if tn < STD.settleUntil then return end
        if STD.seen ~= id then STD.seen = id; return end    -- 第一次读到：等下一次还是它再换
        STD.seen = nil
        local recent = {}
        for _, t in ipairs(STD.forceTimes) do if tn - t < STD.GUARD_SEC then recent[#recent + 1] = t end end
        STD.forceTimes = recent
        if #recent >= STD.GUARD_N then
            STD.disabled = true
            out("!! 标准数值：%d 秒内换套 %d 次，本场停用强制配装（还原，伤害只靠替身乘系数）", STD.GUARD_SEC, #recent)
            STD.unforce("换套太频繁")
            return
        end
        STD.forceTimes[#STD.forceTimes + 1] = tn
    end
    local sid = STD.idOf(LO.heldConfig(p1, LO.slotShachi()))     -- 手上的影之武装（Push 时让它还是当前那件）
    if STD.forced then STD.unforce("换武器 → " .. id) end      -- 先回到原配装（Restore 后手上可能变回原来那把，id 已经记下）
    STD.forceTried = id
    local lv = G.weaponLevel(id, true)
    if not lv or lv < 1 then out("标准数值：手上的 %s 本机等级读不到 / 没有（%s），不套强制配装", id, tostring(lv)); return end
    local snapped = G.weaponSnapped(id, true)
    if lv >= STD.LEVEL and snapped ~= false then out("标准数值：手上的 %s 已是 %d 级、铸魂 %s，不用套", id, lv, tostring(snapped)); return end
    if G.forcedActive() then out("!! 标准数值：游戏自己正在强制配装中（剧情？），不套"); return end
    -- 原配装：主武器 / 影武列表就是游戏里的格子顺序；饰品按清单顺序装回 0.. 格
    local mains, shaqis = G.loadoutLists()
    if not (mains and #mains > 0) then out("!! 标准数值：读不到当前配装，不套强制配装（会卸掉配装）"); return end
    shaqis = shaqis or {}
    local accs = G.accEquipped(STD.ACCESSORIES) or {}
    local mi, si = 0, 0
    for i, w in ipairs(mains) do if w == id then mi = i - 1 end end
    for i, w in ipairs(shaqis) do if w == sid then si = i - 1 end end
    local ok, err = G.forcedApply(id, STD.LEVEL, true)
    local after = G.weaponLevel(id, true)
    if not (ok and after == STD.LEVEL) then
        out("!! 标准数值：%s 强制配装没生效（调用 %s %s，之后等级 %s）", id, tostring(ok), tostring(err or ""), tostring(after))
        return
    end
    STD.forced, STD.lv = id, {}       -- 本机等级变了：替身等级系数的缓存作废
    fileWrite(STD.FORCE_FILE, id .. "\n")
    local okP, errP = G.loadoutPush(mains, shaqis, mi, si)
    STD.pushed = okP and G.loadoutSnapshot() == true
    -- 0.6 秒后在 STD.tick 里确认手上是不是这把（游戏切武器要几帧；21:06 死循环就是 Push 后手上不是要的那把）
    STD.verify = { at = (STD.lastTn or 0) + 0.6, id = id, mains = mains, shaqis = shaqis, mi = mi, si = si, retried = false }
    STD.settleUntil = (STD.lastTn or 0) + STD.SETTLE
    local nAcc = 0
    for i, a in ipairs(accs) do if G.accAssemble(a, i - 1) then nAcc = nAcc + 1 end end
    STD.countLog("套上 " .. id)
    out("标准数值：%s 临时强制配装 %d → %d 级、铸魂（原铸魂 %s）；装回配装 主武器 [%s] 第 %d 把、影武 [%s] 第 %d 件 %s；饰品 %d / %d 件",
        id, lv, STD.LEVEL, tostring(snapped), table.concat(mains, ","), mi + 1, table.concat(shaqis, ","), si + 1,
        STD.pushed and "成功" or ("失败 " .. tostring(errP or "快照没开")), nAcc, #accs)
end
return EV_KEEP
end
