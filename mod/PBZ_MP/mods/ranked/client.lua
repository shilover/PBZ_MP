-- ext/ranked/client.lua（原 pbz_ranked.lua）—— 武林盟主（排位）的客户端 Lua 部分（F4b；11-13 搬进排位扩展包，HANDOVER §273）。
-- 排位规则就是影之刃零的对局规则（武器 / 饰品禁用、伤害倍率…），要碰适件内部，所以不走第三方扩展包的沙箱：manifest 写 adapter=pbz / client=client.lua，
-- 只由影之刃零适件在这个包启用时加载（main.lua 的 RANKED 段）。包删了 / 停用 = 面板里没有任何排位的东西（方式、页、同意文案）。
-- 从 main.lua 原样搬出：规则来源（lobby.txt 的 rk= / rkrules=，§110）、排行榜 / 账号 / 规则说明 / 统计四页（§110 / §175）、
-- 客机复核 RKC（§179.3）、倒计时积分行 / 结算提示（§110 / §175）、"规则还没到"的提示、同意文案（0.34）。
-- 经 fornet 的钩子接回：UI.addMode（方式 / 标签 / 开房按钮 / 主页行 / 同意键）、FMATCH.addRules（规则来源，kind = "locked"）、
-- FMATCH.addRows（"cd" 积分行 / "idle" 结算提示）、FMATCH.addWire（rkd=）、FMATCH.on("mt")（客机复核）。
-- 没有这个文件 = 面板没有武林盟主方式（联机程序照常，排位服务端照常）。联机程序那半（Ranked.cs / RankedLink.cs）在 F4c 搬成插件。
-- 用法（main.lua）：RANKED = dofile("<模组>/ext/ranked/client.lua")({ out=, T=, NET=, MATCH=, RT=, UI=, NETUI=, FMATCH=, GUI=, netuiRead=, netuiCmd=, netuiFlash=, clipText=, lobbyAlive=, now=, VERSION=, WBAN=, ACC=, HUD_ROWS=, COL= })
return function(ctx)
local out, T, NET, MATCH, RT, UI, NETUI, FMATCH, GUI = ctx.out, ctx.T, ctx.NET, ctx.MATCH, ctx.RT, ctx.UI, ctx.NETUI, ctx.FMATCH, ctx.GUI
local netuiRead, netuiCmd, netuiFlash, clipText, lobbyAlive, now, VERSION = ctx.netuiRead, ctx.netuiCmd, ctx.netuiFlash, ctx.clipText, ctx.lobbyAlive, ctx.now, ctx.VERSION
local WBAN, ACC, HUD_ROWS = ctx.WBAN, ctx.ACC, ctx.HUD_ROWS
local COL_LABEL, COL_ORANGE, COL_RED, COL_GRAY, COL_GREEN, COL_WHITE = ctx.COL.LABEL, ctx.COL.ORANGE, ctx.COL.RED, ctx.COL.GRAY, ctx.COL.GREEN, ctx.COL.WHITE
local RK = {}
local function shown(s) return WORDS and WORDS.mask(s) or s end      -- 12-24 名字屏蔽词：服务器已经换过，这里管旧服务器
if FMATCH and FMATCH.RFP and FMATCH.RFP.NAME then FMATCH.RFP.NAME.rk = { "武林盟主", "RANKED" } end     -- 11-13：规则指纹里 rk 的名字由排位扩展包给（基底是"定死的规则"）

-- ---- 同意文案（0.34 二次确认；tools/gen_privacy.py 也从这张表生成隐私说明的这一节——格式别改）
local RANKED_TEXT = {
    ranked = { ver = 7,
        zh = { "武林盟主房间里的人（包括观众）能看到你的积分、名次和排位身份；",
               "武林盟主（排位）除服务器大厅那些外，还会上传胜负 / 积分 / 常用武器统计和排位身份（本地密钥的哈希，不是任何平台账号）；",
               "里武林挑战模式每局结束、六十六天每次倒下 / 弃权 / 离开房间时，上传这局的分数（六十六天是这局最高分）/ 击杀 Boss、精英、小怪数 / 用时 / 世界等级，进排行榜；登楼每局结束时上传层数 / 带的束缚 / 用时 / 击杀 / 倒下次数；", "登楼自定义关卡：你点「上传」时，把关卡名字、内容和你的昵称公开给所有人下载（可随时撤下）；下载、游玩时上传下载记录和打到第几层，最高的那位公开显示昵称；", "排行榜公开显示昵称（可匿名、可改、可删，见隐私说明）；",
               "排位规则随模组固定（所有人一样），服务器只管最低版本。" },
        en = { "Everyone in a ranked room, spectators included, sees your rating, rank and ranked id;",
               "Ranked mode also uploads wins / losses / rating / favourite weapons and your ranked id (a hash of a local key, not a platform account);",
               "after each Hidden Wulin challenge run, and on each death / forfeit / leaving the room in 66 Days, it uploads that run's score (66 Days: the run's best) / boss, elite and mob kills / time / world level for the boards; each Tower run uploads floors / vows / time / kills / times downed;", "Tower custom levels: when you click Upload, the level's name, content and your nickname become public for anyone to download (you can take it down any time); downloading and playing uploads the download and the floor reached, and the best player's nickname is shown publicly;", "the public leaderboards show your nickname (anonymise / rename / delete: see the privacy notice);",
               "ranked rules are fixed in the mod (same for everyone); the server only sets the minimum version." } },
}
local RANKED_PRIVACY_TITLE = { ranked = { "武林盟主（排位）", "Ranked" } }

-- ---- 规则来源：12-22 用户"排位规则也改成本地的，以后就算改了，从服务器限制版本号即可"→ 用模组自带的 NET.RK_RULES（base_dif.lua）。
-- 服务器照旧给旧版发 rkrules=；这边只拿它当"服务器收下我了、版本够"的信号（没收到 = 不能开局），内容不看。
-- 以后改 NET.RK_RULES 要跟着提高服务器 pbz-ranked.cfg 的 minver，并同步服务端 rules=（旧版还按那份）。
-- lobby.txt 的 rk=1（当前连接方式是武林盟主）时， NET.bestOf / dmgPct / allBlock / flag
-- 一律按它返回，主机、客机一样，不看本机 rules.txt / 主机状态包。
-- 串里缺的键按原版默认（NET.RK_DEF），坏值不认（NET.rkParse）
function RK.lobby() return netuiRead(now()) end
-- 12-23 双开实测：rkpid 只有"武林盟主"方式才有，双人榜都在服务器大厅打 → 一直是空的，一局记成两队。改读插件任何方式都给的 x.ranked.pid；没同意排位条款不给别人
function RK.myPid()
    local lb = RK.lobby() or {}
    if UI and UI.consentHas and not UI.consentHas("ranked") then return "" end
    local v = lb["x.ranked.pid"] or ""
    return v ~= "" and v or lb.rkpid or ""
end      -- 12-11 我的排位身份（里武林双人榜按两人身份记一队）     -- lobby.txt（面板那套节流读取）；测试可以换成假的
function RK.on()            -- 当前连接方式是武林盟主
    local lb = RK.lobby()
    return lb ~= nil and lb.rk == "1"
end
function NET.rkSource(lb) return NET.RK_RULES end     -- 测试会换成别的串
function RK.rules()         -- 规则表；不在排位 / 服务器还没收下 = nil
    local lb = RK.lobby()
    if not (lb and lb.rk == "1") or (lb.rkrules or "") == "" then return nil end
    return NET.rkParse(NET.rkSource(lb))
end
function RK.waiting() return RK.on() and RK.rules() == nil end
-- §179.4 禁用饰品：规则串的 accban=（"-" = 不禁）；没写 = 默认名单（规则说明页用；取值走 NET.accBanOf → NET.locked()）
function RK.accBan()
    local lb = RK.lobby()
    local v = lb and (NET.rkSource(lb) or ""):match("accban=([%w_,%-]+)")
    return v and NET.accBanNorm(v) or NET.ACCBAN_RK
end
-- §180 禁用武器 / 影之武装：规则串的 wpnban= / edgeban=，没写 = 不禁（规则说明页用；取值走 WBAN.of → NET.locked()）
function RK.wbanOf(kind)
    local lb = RK.lobby()
    local v = lb and (NET.rkSource(lb) or ""):match(kind .. "=([%w_,%-]+)")
    return v and WBAN.norm(kind, v) or WBAN.DEF
end
-- 排位服务器还没回应，主机不开局（打了也记不了分）：屏幕提示 / 日志
function RK.waitRows()
        local lb = RK.lobby() or {}
        if lb.rkold == "1" then      -- §188 版本低于服务器的最低版本：规则永远不会到，直接说要升级
            return { { c = string.format(T("排位需要 v%s 或更高版本", "RANKED REQUIRES v%s OR NEWER"), lb.rkminver or "?"),
                       col = COL_RED, size = 1.4 },
                     { c = string.format(T("当前版本 v%s", "CURRENT VERSION v%s"), VERSION), col = COL_GRAY } }
        end
        return { { c = T("连接排位服务器中", "CONNECTING TO RANKED"), col = COL_ORANGE, size = 1.4 },
                 { c = T("请稍候", "PLEASE WAIT"), col = COL_GRAY } }
end
function RK.waitLog(kind)
    return kind == "ready" and "武林盟主：排位服务器还没回应，不能准备开局" or "武林盟主：排位服务器还没回应，不能开局"
end
function RK.startLog(asClient)
    if asClient then return string.format("武林盟主：用模组自带的固定规则（%s），不看主机的房间设置", tostring(NET.rkCache.s)) end
    return string.format("武林盟主：用模组自带的固定规则（%s）", tostring(NET.rkCache.s))
end
-- 房间设置页顶上的说明（固定规则 / §188 最低版本 / 正在获取）
function RK.headerItems(lb, items)
        if RK.rules() then
            items[#items + 1] = { label = T("排位规则", "RANKED RULES"), col = COL_LABEL }
            if (lb.rkminver or "") ~= "" then      -- §188 服务器配了最低版本
                items[#items + 1] = { label = string.format(T("排位需要 v%s 或更高版本", "RANKED REQUIRES v%s OR NEWER"), lb.rkminver), col = COL_LABEL }
            end
        elseif lb.rkold == "1" then
            items[#items + 1] = { label = clipText(lb.rkerr or "", 40), col = COL_RED }
        else
            items[#items + 1] = { label = T("连接排位服务器中…", "CONNECTING TO RANKED..."), col = COL_ORANGE }
        end
end
FMATCH.addRules({ name = "ranked", kind = "locked", priority = 10, active = RK.on, rules = RK.rules, waiting = RK.waiting,
                  waitRows = RK.waitRows, waitLog = RK.waitLog, startLog = RK.startLog, headerItems = RK.headerItems,
                  label = { "武林盟主固定规则", "RANKED FIXED RULES" },
                  fixedTag = { "：武林盟主固定", ": RANKED, FIXED" },
                  fixedMsg = { "武林盟主规则固定，不可更改", "RANKED RULES ARE FIXED" },
                  fpNote = { "（本场可能不计分，请双方更新）", " (RANKED MAY NOT COUNT - BOTH UPDATE)" } })

-- §110 用户 2026-11-06"对局的过程看不到我的积分变化么"：倒计时里显示我的积分；打完联机程序收到服务器的结算（rkres=）后
-- 屏幕上提示一次。rkme=<分数>|<名次>|<胜>|<负>|<称号>|<赛季>；rkres=<序号>|<胜 1 / 负 0 / 作废 ->|<变化>|<分数>|<名次>|<ok / cap / void>
-- 称号是服务器发的中文串，英文界面在这里换
function RK.titleText(t) return t == "武林盟主" and T("武林盟主", "CHAMPION") or t or "" end
function RK.scoreRow()
    local lb = RK.lobby()
    if not (lb and lb.rk == "1") then return nil end
    local sc, rank, _, _, title = (lb.rkme or ""):match("^(%-?%d+)|(%d*)|(%d*)|(%d*)|([^|]*)")
    if not sc then return nil end
    local s = string.format(T("积分 %s", "RATING %s"), sc)
    if (tonumber(rank) or 0) > 0 and not (rank == "1" and title and title ~= "") then s = s .. string.format(T(" · 第 %s 名", " · #%s"), rank) end
    -- 12-24 有称号时不再写「积分」和「第 1 名」（盟主就是第一）：右侧窄栏里会折成三行
    if title and title ~= "" then s = "【" .. RK.titleText(title) .. "】" .. (s:gsub("^[^%d%-]+", "")) end
    return { c = s, col = COL_LABEL, size = 0.75 }
end
RK.resSeen = nil       -- 上次看到的 rkres=（第一次读到的只记下、不提示：那是之前打的）
function RK.resultRows()
    local lb = RK.lobby()
    local r = lb and lb.rkres or ""
    if RK.resSeen == nil then RK.resSeen = r; return nil end
    if r == RK.resSeen or r == "" then return nil end
    RK.resSeen = r
    local _, win, d, sc, rank, code = r:match("^(%d+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)")
    if not code then return nil end
    out("武林盟主结算：%s %s，现在 %s（第 %s 名）", code, d, sc, rank)
    local tail = (tonumber(rank) or 0) > 0 and string.format(T("%s 分 · 第 %s 名", "%s PTS · #%s"), sc, rank)
                 or string.format(T("%s 分", "%s PTS"), sc)
    if code == "void" then
        return { { c = T("本局作废", "MATCH VOID"), col = COL_ORANGE, size = 1.6 },
                 { c = T("双方战果不符", "RESULTS DID NOT MATCH"), col = COL_LABEL } }
    elseif code == "rules" or code == "oldmod" then     -- §210 规则指纹：不计分，写清楚不是封号
        return { { c = T("本局不计分", "NOT RATED"), col = COL_GRAY, size = 1.6 },
                 { c = code == "rules" and T("双方规则不一致", "RULES MISMATCH")
                       or T("模组版本不符 · 请双方更新", "MOD VERSION MISMATCH · PLEASE UPDATE"), col = COL_LABEL },
                 { c = tail, col = COL_LABEL, size = 0.75 } }
    elseif code == "link" then     -- 12-24 新版对决房：只有房主收不到选手，两位选手之间还通
        return { { c = T("本局不计分", "NOT RATED"), col = COL_GRAY, size = 1.6 },
                 { c = T("选手连接中断", "PLAYER CONNECTION LOST"), col = COL_LABEL },
                 { c = tail, col = COL_LABEL, size = 0.75 } }
    elseif code == "cap" then
        return { { c = T("本局不计分", "NOT RATED"), col = COL_GRAY, size = 1.6 },
                 { c = T("与此对手今日计分已满 3 场", "DAILY LIMIT OF 3 VS THIS OPPONENT"), col = COL_LABEL },
                 { c = tail, col = COL_LABEL, size = 0.75 } }
    end
    -- §179 不认识的 code（以后服务端加的）：分数没变 = 当不计分显示、带上 code；分数变了照常显示变化（原因行换成 code，不再按 ±16 猜）
    local known = code == "" or code == "ok"      -- 空 = 旧格式没有 code 段，当计分
    local delta = tonumber((tostring(d):gsub("^%+", "")))
    if not known and (delta or 0) == 0 then
        return { { c = T("本局不计分", "NOT RATED"), col = COL_GRAY, size = 1.6 },
                 { c = string.format(T("服务器：%s", "SERVER: %s"), code), col = COL_LABEL },
                 { c = tail, col = COL_LABEL, size = 0.75 } }
    end
    local rows = { { c = string.format(T("积分 %s", "RATING %s"), d), col = win == "1" and COL_GREEN or COL_RED, size = 1.8 } }
    local why = known and RK.why(win, d)
             or code == "dispute" and T("判定存疑 · 已记录", "RESULT DISPUTED · LOGGED")     -- §179.3
             or string.format(T("服务器：%s", "SERVER: %s"), code)
    if why then rows[#rows + 1] = { c = why, col = COL_LABEL, size = 0.75 } end
    rows[#rows + 1] = { c = tail, col = COL_LABEL }
    return rows
end
-- §175 结算提示里"为什么是这个数"（内测反馈"加分减分机制不明确"）。服务器（pbz-ranked.mjs）用 Elo、K = 32：
-- 变化 = round(32 ×（1 − 赢家的期望胜率）)，同分是 16，所以光看变化比 16 大还是小就知道赛前谁分高，不用服务器多发对手分数
RK.EVEN = 16
function RK.why(win, d)
    local n = tonumber((tostring(d or ""):gsub("^%+", "")))
    if not n or n == 0 or (win ~= "1" and win ~= "0") then return nil end
    n = math.abs(n)
    local even = RK.EVEN
    local s
    if n == even then s = T("势均力敌", "EVEN MATCH")
    elseif (win == "1") == (n > even) then s = T("对手积分更高", "HIGHER-RATED OPPONENT")
    else s = T("对手积分更低", "LOWER-RATED OPPONENT") end
    return s
end
FMATCH.addRows("cd", RK.scoreRow)          -- 倒计时：我的积分 / 名次
FMATCH.addRows("idle", RK.resultRows)      -- 回自由活动：上一局的结算

-- §179.3 武林盟主客机复核（方案 A1；用户 11-09"先只记争议不作废"）：对局流程全由主机定，改过的主机可以每回合都判自己赢。
-- 客机对照自己知道的事实：主机判我输的回合——倒下判的：我这回合真倒下过没有（MATCH.dead）；时间到判的：主机说我受的伤（rtime 的 c）
-- 比我自己记的（RT.taken）多出 RKC.TOL 以上；打完时主机的分比我看到它赢的回合多。对不上的次数经状态包 rkd=<对局>:<次数> 给联机程序，
-- 联机程序上报时 why 写 dsp:<次数>，服务器只记下来（积分照常）。rtime 是可靠事件、可能比 mt= 的 rend 晚到，所以 rend 后等 RKC.WAIT 秒再判
local RKC = { WAIT = 1.5, TOL = 50, TOL_PCT = 0.2, id = nil, n = 0, seenH = 0, pend = nil, done = {}, ended = false }
function RKC.reset(id) RKC.id, RKC.n, RKC.seenH, RKC.pend, RKC.done, RKC.ended = id, 0, 0, nil, {}, false end
function RKC.judge(rd, w)
    RKC.done[rd] = true
    if w ~= "h" then return end
    RKC.seenH = RKC.seenH + 1
    local bad, why
    if RT.info and RT.info.round == rd then
        local mine = RT.round == rd and RT.taken or nil
        local claim = RT.info.c or 0
        bad = mine and claim > mine + math.max(RKC.TOL, mine * RKC.TOL_PCT)
        why = string.format("时间到，主机说我受伤 %.0f、我记的 %s", claim, mine and string.format("%.0f", mine) or "?")
    else
        bad = MATCH.dead ~= rd
        why = "主机判我倒下，我这边没倒"
    end
    if bad then
        RKC.n = RKC.n + 1
        out("!! 武林盟主复核：第 %d 回合主机判我输，对不上（%s），记一次争议（共 %d）", rd, why, RKC.n)
    end
end
function RKC.follow(s, rd, hs, w, id, tn)
    if RKC.id ~= id then RKC.reset(id) end
    if s == "rend" and not RKC.done[rd] and not (RKC.pend and RKC.pend.rd == rd) then RKC.pend = { rd = rd, w = w, at = tn } end
    local p = RKC.pend
    if p and (tn - p.at >= RKC.WAIT or s ~= "rend" or rd ~= p.rd) then RKC.pend = nil; RKC.judge(p.rd, p.w) end
    if s == "end" and not RKC.ended then
        RKC.ended = true
        if hs > RKC.seenH then
            RKC.n = RKC.n + 1
            out("!! 武林盟主复核：主机报 %d 分，我只看到它赢了 %d 回合，记一次争议（共 %d）", hs, RKC.seenH, RKC.n)
        end
    end
end
function RKC.wire()
    if MATCH.role ~= "client" or RKC.id ~= MATCH.id or RKC.n == 0 then return "-" end
    return string.format("%d:%d", RKC.id, RKC.n)
end

-- 客机：跟随主机的 mt。返回 false 表示没有要跟随的对局
FMATCH.addWire(function() return "rkd=" .. RKC.wire() .. "\n" end)     -- §179.3 客机复核对不上的次数（联机程序上报时带上）
FMATCH.on("mt", function(st, rd, hs, w, id, tn) if RK.rules() and id == MATCH.id then RKC.follow(st, rd, hs, w, id, tn) end end)     -- §179.3

-- ---- 12-24 新入口（docs/RANKED_DUEL.md 4.1）：盟主房就是服务器大厅里的一间多人房（mphost 带 rk=1，里面跑新版 1v1 对决），不再单独换连接方式。
-- netcfg 手写 rankclassic=1 = 用以前那种单独方式的两人房（验收对照用），下面这些都让开
NETUI.RANK_HOST = "n=4\nrk=1\n"
function NETUI.rankNew(lb) return (lb or NETUI.lobby or {}).rankclassic ~= "1" end
function NETUI.hasRanked(lb)      -- 装了、启用了排位玩法（联机程序插件也在）
    lb = lb or NETUI.lobby or {}
    return lb.safe ~= "1" and ("," .. (lb.extp or "") .. ","):find(",ranked,", 1, true) ~= nil
end
-- 告诉联机程序"在用排位"：它才会去服务器登记账号，并把积分这些写进状态（rkv=1）。没同意条款 / 没填服务器 / 不在服务器大厅就不发
function NETUI.rankUse(lb)
    lb = lb or NETUI.lobby or {}
    if not NETUI.rankNew(lb) or lb.mode ~= "server" or lb.rkv == "1" or lb.rk == "1" or (lb.srv or "") == "" then return end
    if UI.consentHas and not UI.consentHas("ranked") then return end
    local t = now()
    if NETUI.rankUseAt and t >= NETUI.rankUseAt and t - NETUI.rankUseAt < 3 then return end
    NETUI.rankUseAt = t
    netuiCmd("rankuse")
end
function NETUI.rankHost()        -- 开一间盟主房：没填服务器 / 没同意条款 / 账号没登记好都由 NETUI.ready 那条路先处理
    NETUI.ready("mphost", NETUI.RANK_HOST, function() NETUI.page = "main"; netuiCmd("mphost", NETUI.RANK_HOST) end)
end
if UI.addRoomTag then UI.addRoomTag("ranked", "[武林盟主]", "[RANKED]") end

-- ---- §110 武林盟主：排行榜页（NETUI.page = "rank"）和排位账号页（"rankkey"）。数据全是联机程序写的 lobby.txt：
--   rkme=<分数>|<名次>|<胜>|<负>|<称号>|<赛季>（名次 0 = 还没打过计分局）、rktop=<赛季>|<页>|<总页数>、rkn=<本页行数>、
--   rkt1..rkt10=<名次>|<昵称>|<分数>|<胜>|<负>|<称号>、rknote=上一局结果一句话、rkerr=错误提示（这几行的 | 是字段分隔）。
-- 打开 / 翻页时发 cmd=ranktop page=N（不等回话：数据到了列表自己换上，5 秒内页码对不上显示"正在获取"）
NETUI.RANK_WAIT = 5.0
function NETUI.rankMe(lb)
    local sc, rk, w, l, title, season = (lb.rkme or ""):match("^(%-?%d+)|(%d+)|(%d+)|(%d+)|([^|]*)|([^|]*)$")
    if not sc then return nil end
    return { score = tonumber(sc), rank = tonumber(rk), w = tonumber(w), l = tonumber(l), title = RK.titleText(title), season = season }
end
-- 12-24 起不换赛季，新服务器发的赛季是空的 = 不显示；还没更新的服务器照旧带月份
function NETUI.seasonText(v) return (v or "") ~= "" and string.format(T("  赛季 %s", "  SEASON %s"), v) or "" end
function NETUI.rankTop(lb)       -- 赛季, 页, 总页数（还没有 = nil）
    local season, pg, pages = (lb.rktop or ""):match("^([^|]*)|(%d+)|(%d+)$")
    if not season then return nil end
    return season, tonumber(pg), math.max(1, tonumber(pages))
end
function NETUI.rankRows(lb)
    local rows = {}
    for i = 1, math.min(tonumber(lb.rkn) or 0, 10) do
        -- 昵称里万一带 |：昵称取中间贪心那段，后面四段从右往左认
        local rk, nick, sc, w, l, title = (lb["rkt" .. i] or ""):match("^(%d+)|(.*)|(%-?%d+)|(%d+)|(%d+)|([^|]*)$")
        if rk then
            -- 用户 2026-11-06"排行榜里能额外显示这个玩家使用率最高的武器么"：rkw<i> 和 rkt<i> 一一对应（空 = 还没有统计）
            rows[#rows + 1] = { rank = tonumber(rk), nick = shown(nick), score = tonumber(sc), w = tonumber(w), l = tonumber(l), title = title,
                                wpn = lb["rkw" .. i] or "" }
        end
    end
    return rows
end
function NETUI.rankLine(r)
    return (r.title ~= "" and ("【" .. RK.titleText(r.title) .. "】") or "") .. clipText(r.nick, 16)
        .. string.format(T("  %d 分  %d 胜 %d 负", "  %d PTS  %dW %dL"), r.score, r.w, r.l)
        .. ((r.wpn or "") ~= "" and ("  · " .. clipText(r.wpn, 8)) or "")
end
function NETUI.openRank(pg)
    pg = math.max(1, pg or 1)
    NETUI.page, NETUI.rankWant = "rank", { pg = pg, at = now() }
    netuiCmd("ranktop", "page=" .. pg .. "\n")
end
-- 我的排位信息一行（主页 / 排行榜页都用）
function NETUI.rankMeItem(lb)
    local me = NETUI.rankMe(lb)
    if not me then return { label = T("未连接排位服务器", "NOT CONNECTED TO RANKED"), col = COL_ORANGE } end
    local pos = me.rank > 0 and string.format(T("第 %d 名", "#%d"), me.rank) or T("暂无排名", "UNRANKED")
    return { label = (me.title ~= "" and ("【" .. me.title .. "】") or "")
                 .. string.format(T("我：%d 分  %s  %d 胜 %d 负", "ME: %d PTS  %s  %dW %dL"), me.score, pos, me.w, me.l) .. NETUI.seasonText(me.season)
                 -- §179.2 作废次数（lobby.txt 的 rkvoid，服务器 RME 第 10 段；0 / 旧服务端没有 = 不显示）。只显示、不扣分
                 .. ((tonumber(lb.rkvoid) or 0) > 0 and string.format(T("  作废 %d", "  VOID %d"), tonumber(lb.rkvoid)) or ""),
             col = me.title ~= "" and COL_LABEL or COL_WHITE }
end
-- 规则没到 / 上一局结果 / 错误：说明行（主页、排行榜页）
function NETUI.rankInfo(lb, items)
    if (lb.srv or "") ~= "" and (lb.rkrules or "") == "" and lb.rkold ~= "1" then     -- §188 版本太旧：下面 rkerr 那行说要升级，不说"正在获取"
        items[#items + 1] = { label = T("连接排位服务器中…", "CONNECTING TO RANKED..."), col = COL_ORANGE }
    end
    if (lb.rknote or "") ~= "" then items[#items + 1] = { label = clipText(lb.rknote, 40), col = COL_GREEN } end
    if (lb.rkerr or "") ~= "" then items[#items + 1] = { label = clipText(lb.rkerr, 40), col = COL_RED } end
end
-- §129 NETUI.upnpInfo（UPnP 结果）是基底功能，§278 搬回 fornet_ui.lua（以前在这里 → 排位包停用时房间面板每帧报 nil）
-- 排行榜页的行。文字面板（屏幕文字最多 HUD_ROWS 行）两个人挤一行，鼠标面板一人一行
function NETUI.rankItems(lb, tn, items, toPage)
    items[#items + 1] = NETUI.rankMeItem(lb)
    NETUI.rankInfo(lb, items)
    local want = NETUI.rankWant or { pg = 1, at = -100 }
    if tn < want.at then want.at = tn end
    local season, pg, pages = NETUI.rankTop(lb)
    local rows = season and NETUI.rankRows(lb) or {}
    local myRank = (NETUI.rankMe(lb) or {}).rank
    if not season or (pg ~= want.pg and tn - want.at < NETUI.RANK_WAIT) then
        items[#items + 1] = { label = T("加载中…", "LOADING...") }
    elseif #rows == 0 then
        items[#items + 1] = { label = T("虚位以待", "NO ENTRIES YET") }
    else
        local gui = GUI.on and not GUI.failed
        local i = 1
        while i <= #rows do
            local r, r2 = rows[i], (not gui) and rows[i + 1] or nil
            local line = string.format("%2d. ", r.rank) .. NETUI.rankLine(r)
            if r2 then line = line .. "    " .. string.format("%2d. ", r2.rank) .. NETUI.rankLine(r2) end
            local titled = r.title ~= "" or (r2 and r2.title ~= "")
            local mine = myRank and myRank > 0 and (r.rank == myRank or (r2 and r2.rank == myRank))
            items[#items + 1] = { label = line, col = titled and COL_LABEL or mine and COL_GREEN or COL_WHITE }
            i = i + (r2 and 2 or 1)
        end
    end
    pg, pages = pg or want.pg, pages or 1
    NETUI.rankShown = { season = season, pg = pg, pages = pages }
    items[#items + 1] = { label = T("排位账号", "RANKED ACCOUNT"), act = toPage("rankkey") }
    if pg < pages then
        items[#items + 1] = { label = T("下一页", "NEXT PAGE"), nav = "next", act = function() NETUI.openRank(pg + 1); NETUI.sel = 1 end }
    end
    if pg > 1 then
        items[#items + 1] = { label = T("上一页", "PREVIOUS PAGE"), nav = "prev", act = function() NETUI.openRank(pg - 1); NETUI.sel = 1 end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = toPage("main") }
end
-- 12-24 用户"先把武林盟主排行榜标签做了"：排行榜标签页里的武林盟主榜（榜号 NETUI.RANK_BOARD），任何联机方式下都能看。
-- 上面那页（NETUI.page = "rank"）是旧版盟主的，留着对照，入口已改到标签页
NETUI.RANK_BOARD = 8
function NETUI.openBoard(pg) NETUI.openChal(pg, NETUI.RANK_BOARD) end
-- 盟主方式下照旧读 rk*；别的方式下联机程序不写 rk*，改读插件直接给的 x.ranked.r*（~ 分隔），拼成同样的样子
function NETUI.rankView(lb)
    if lb.rk == "1" or lb.rkv == "1" then return lb end
    local function x(k) return (lb["x.ranked." .. k] or "") end
    local v = { rkme = x("rme"):gsub("~", "|"), rktop = x("rtop"):gsub("~", "|"), rkvoid = x("rvoid"), rkn = x("rtn"), old = x("rold") }
    for i = 1, 10 do
        local row, w = x("rt" .. i):match("^(.*)~([^~]*)$")
        if row then v["rkt" .. i], v["rkw" .. i] = row:gsub("~", "|"), w end
    end
    return v
end
function NETUI.boardItems(lb, tn, items, toPage)
    local want = NETUI.chalWant or { pg = 1, at = -100 }
    if tn < want.at then want.at = tn end
    local inRank, waiting = lb.rk == "1" or lb.rkv == "1", tn - want.at < NETUI.RANK_WAIT
    lb = NETUI.rankView(lb)
    if not inRank and (lb.old or "") ~= "" then
        items[#items + 1] = { label = string.format(T("排位需要 v%s 或更高版本", "RANKED REQUIRES v%s OR NEWER"), lb.old), col = COL_ORANGE }
    elseif not inRank and waiting and not NETUI.rankMe(lb) then
        items[#items + 1] = { label = T("加载中…", "LOADING...") }
    else items[#items + 1] = NETUI.rankMeItem(lb) end
    if inRank then NETUI.rankInfo(lb, items) end
    local season, pg, pages = NETUI.rankTop(lb)
    local rows = season and NETUI.rankRows(lb) or {}
    local myRank = (NETUI.rankMe(lb) or {}).rank
    if not season and not waiting then
        items[#items + 1] = { label = T("服务器无响应 · 点击重试", "NO RESPONSE · CLICK TO RETRY"), col = COL_ORANGE,
                              act = function() NETUI.openBoard(want.pg) end }
    elseif not season or (pg ~= want.pg and waiting) then
        items[#items + 1] = { label = T("加载中…", "LOADING...") }
    elseif #rows == 0 then
        items[#items + 1] = { label = T("虚位以待", "NO ENTRIES YET") }
    else
        local gui = GUI.on and not GUI.failed or GUISKIN and GUISKIN.want and GUISKIN.want()      -- 图形面板也一人一行
        local i = 1
        while i <= #rows do
            local r, r2 = rows[i], (not gui) and rows[i + 1] or nil
            local line = string.format("%2d. ", r.rank) .. NETUI.rankLine(r)
            if r2 then line = line .. "    " .. string.format("%2d. ", r2.rank) .. NETUI.rankLine(r2) end
            local titled = r.title ~= "" or (r2 and r2.title ~= "")
            local mine = myRank and myRank > 0 and (r.rank == myRank or (r2 and r2.rank == myRank))
            items[#items + 1] = { label = line, col = titled and COL_LABEL or mine and COL_GREEN or COL_WHITE }
            i = i + (r2 and 2 or 1)
        end
    end
    pg, pages = pg or want.pg, pages or 1
    NETUI.boardShown = { season = season, pg = pg, pages = pages }
    if inRank then items[#items + 1] = { label = T("排位账号", "RANKED ACCOUNT"), act = function() NETUI.keyBack = pg; toPage("rankkey")() end } end
    if pg < pages then
        items[#items + 1] = { label = T("下一页", "NEXT PAGE"), nav = "next", act = function() NETUI.openBoard(pg + 1); NETUI.sel = 1 end }
    end
    if pg > 1 then
        items[#items + 1] = { label = T("上一页", "PREVIOUS PAGE"), nav = "prev", act = function() NETUI.openBoard(pg - 1); NETUI.sel = 1 end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = toPage(NETUI.chalBack or "main") }
end
-- 排位账号页：本机随机密钥 = 排位身份（net/rank_key.txt，联机程序管）。导入会换成剪贴板里的账号，要 3 秒内点两次
function NETUI.rankKeyItems(lb, tn, items, toPage)
    items[#items + 1] = { label = T("排位身份为本机密钥，更换电脑时请导出 / 导入", "YOUR RANKED ID IS A RANDOM KEY ON THIS PC. EXPORT HERE, IMPORT ON THE NEW PC") }
    items[#items + 1] = { label = T("密钥即账号，切勿外泄", "THE KEY IS YOUR ACCOUNT - DON'T SHARE IT"), col = COL_ORANGE }
    items[#items + 1] = { label = T("导出密钥（复制到剪贴板）", "EXPORT KEY (COPY TO CLIPBOARD)"),
                          act = function()
                              netuiCmd("rankexport")
                              netuiFlash(T("排位密钥已复制到剪贴板", "RANKED KEY COPIED TO THE CLIPBOARD"))
                          end }
    local armed = NETUI.rkImportArm and tn - NETUI.rkImportArm <= 3 and tn >= NETUI.rkImportArm
    items[#items + 1] = { label = armed and T("再次点击：确认更换账号", "CLICK AGAIN TO SWITCH TO THE KEY IN THE CLIPBOARD")
                                      or T("从剪贴板导入密钥…", "IMPORT KEY FROM CLIPBOARD..."),
                          act = function()
                              local t = now()
                              if not (NETUI.rkImportArm and t - NETUI.rkImportArm <= 3 and t >= NETUI.rkImportArm) then
                                  NETUI.rkImportArm = t
                                  netuiFlash(T("将更换为剪贴板中的账号，3 秒内再次点击确认", "THIS SWITCHES ACCOUNTS - CLICK AGAIN WITHIN 3 S"), COL_ORANGE)
                                  return
                              end
                              NETUI.rkImportArm = nil
                              netuiCmd("rankimport")
                              netuiFlash(T("正在从剪贴板导入密钥", "IMPORTING THE KEY FROM THE CLIPBOARD"))
                          end }
    if (lb.rkerr or "") ~= "" then items[#items + 1] = { label = clipText(lb.rkerr, 40), col = COL_RED } end
    items[#items + 1] = { label = T("返回", "BACK"), act = function() local b = NETUI.keyBack; NETUI.keyBack = nil; if b then NETUI.openBoard(b) else NETUI.openRank((NETUI.rankShown or {}).pg or 1) end end }
end
-- §175 武林盟主规则说明页（NETUI.page = "rankrules"，用户：内测反馈"加分减分机制不明确"）。内容按服务端 pbz-ranked.mjs 写的
-- （Elo K=32 起始 1000、两边上报对上才记、同一对人每天前 3 场、满 5 场的第一名是盟主、积分一直累计不清零），服务端改了这里要跟着改；
-- 固定规则那页按 RK.rules() 现拼。每页最多 NETUI.RULES_LINES 行（文字面板还要放标题 / 状态 / 翻页 / 说明）
NETUI.RULES_LINES = 11
function NETUI.rulesPages(r)
    local function onOff(v) return v == 1 and { "开", "ON" } or { "关", "OFF" } end
    local fixed
    if r then
        local acc = ({ [0] = { "各自原样", "AS EQUIPPED" }, { "一律未强化", "ALL UNREFINED" }, { "一律强化满", "ALL FULLY REFINED" }, { "失效", "DISABLED" } })[r.acc]
                    or { "?", "?" }
        fixed = {
            { string.format("%d 局 %d 胜；伤害 %d%%", r.bo, r.bo // 2 + 1, r.dm), string.format("BEST OF %d; DAMAGE %d%%", r.bo, r.dm) },
            { "血瓶：" .. (r.med == 1 and "能用" or "禁用"), "HEALING POTIONS: " .. (r.med == 1 and "ALLOWED" or "BANNED") },
            { "标准数值：" .. onOff(r.std)[1] .. (r.std == 1 and "（属性统一，不看养成）" or ""),
              "STANDARD STATS: " .. onOff(r.std)[2] .. (r.std == 1 and " (SAME STATS FOR ALL)" or "") },
            { "饰品：" .. acc[1] .. ((r.accn or 6) < 6 and ("，只生效前 " .. r.accn .. " 件") or ""),
              "ACCESSORIES: " .. acc[2] .. ((r.accn or 6) < 6 and (", FIRST " .. r.accn .. " ONLY") or "") },
            { "禁用饰品：" .. ACC.banText(RK.accBan(), 1), "BANNED ACCESSORIES: " .. ACC.banText(RK.accBan(), 2) },   -- §176 / §179.4 服务器 accban=（没发 = 默认名单）
            { "武器平衡：" .. onOff(r.bal)[1] .. "；红蓝光反击：" .. onOff(r.ctr)[1], "WEAPON BALANCE: " .. onOff(r.bal)[2] .. "; COUNTERS: " .. onOff(r.ctr)[2] },
            { "全部可格挡：" .. onOff(r.ab)[1] .. "；对手位置严格跟随：" .. onOff(r.npos)[1], "ALL BLOCKABLE: " .. onOff(r.ab)[2] .. "; STRICT POSITION: " .. onOff(r.npos)[2] },
            { string.format("精纯杀气获取 %d%%，开局精纯杀气 %d", r.ultx, r.ult0), string.format("ULTIMATE GAIN %d%%, START WITH %d", r.ultx, r.ult0) },
            { string.format("开局暗源 %d，", r.sp0) .. (r.resm == 1 and "每局重置" or "每场只给一次"),
              string.format("START WITH %d EDGE CHARGES, ", r.sp0) .. (r.resm == 1 and "EVERY ROUND" or "ONCE PER MATCH") },
            { (r.tl or 0) > 0 and string.format("每局限时 %d 秒，到时受伤多的判负", r.tl) or "每局不限时",
              (r.tl or 0) > 0 and string.format("%d S PER ROUND; MORE DAMAGE TAKEN LOSES", r.tl) or "NO ROUND TIME LIMIT" },   -- §173
            { "个人房间设置在武林盟主中不生效", "YOUR OWN ROOM RULES DON'T APPLY HERE" },
        }
        for _, k in ipairs(WBAN.KINDS) do     -- §180 服务器 rkrules 发了 wpnban= / edgeban= 才有这行（没发 = 不禁）
            local b, kn = RK.wbanOf(k), WBAN.KIND_NAME[k]
            if b ~= "-" then table.insert(fixed, #fixed, { "禁用" .. kn[1] .. "：" .. WBAN.text(k, b, 1), "BANNED " .. kn[2] .. "S: " .. WBAN.text(k, b, 2) }) end
        end
    else
        fixed = { { "连接排位服务器中…", "CONNECTING TO RANKED..." } }
    end
    return {
        { title = { "积分规则", "HOW RATING CHANGES" }, lines = {
            { "初始 1000 分，每场三局两胜，按场计分", "NEW ACCOUNTS START AT 1000. RATED ONCE PER MATCH" },
            { "采用 Elo（K = 32），胜者所得即败者所失", "ELO, K = 32: THE WINNER GAINS WHAT THE LOSER LOSES" },
            { "增减幅度仅取决于赛前分差：", "THE AMOUNT DEPENDS ONLY ON THE RATING GAP:" },
            { "  同分：胜 +16 / 负 -16", "  EVEN: WIN +16 / LOSE -16" },
            { "  对手高 100：胜 +20 / 负 -12", "  OPPONENT 100 HIGHER: WIN +20 / LOSE -12" },
            { "  对手高 200：胜 +24 / 负 -8", "  OPPONENT 200 HIGHER: WIN +24 / LOSE -8" },
            { "  对手低 100：胜 +12 / 负 -20", "  OPPONENT 100 LOWER: WIN +12 / LOSE -20" },
            { "  对手低 200：胜 +8 / 负 -24", "  OPPONENT 200 LOWER: WIN +8 / LOSE -24" },
            { "  分差 400 以上：击败低分者约 +3", "  400+ APART: BEATING THE LOWER ONE IS ~+3" },
            { "2:0 与 2:1 同等计分，无连胜加成", "2-0 AND 2-1 COUNT THE SAME; NO STREAK BONUS" },
        } },
        { title = { "计分条件", "WHEN A MATCH COUNTS" }, lines = {
            { "双方分别上报胜负，一致方可计分", "BOTH SIDES REPORT; RATED ONLY IF THEY AGREE" },
            { "观战的房主离开：由选手接任，照常计分", "SPECTATING HOST LEAVES: A FIGHTER TAKES OVER, RATED" },
            { "仅房主与选手失联、双方选手仍连通：本场不计分", "HOST LOSES A FIGHTER, FIGHTERS STILL LINKED: UNRATED" },
            { "倒计时开始即视为开场，此后认输、退出、", "THE MATCH STARTS AT THE COUNTDOWN. AFTER THAT," },
            { "  断开联机均判负", "  SURRENDER / LEAVE / DISCONNECT = LOSS" },
            { "连接中断且双方均报胜利时，", "LINK LOST: BOTH REPORT A WIN; WHOEVER'S" },
            { "  信号先中断者（早 3 秒以上）判负；", "  HEARTBEAT STOPPED 3+ S EARLIER LOSES;" },
            { "  无法判定则依断线时比分，平分作废", "  ELSE THE SCORE AT THE DROP: LEADER WINS, TIE = VOID" },
            { "选手将复核房主判定，存在争议仅作记录，积分照常", "FIGHTERS CHECK THE HOST'S CALLS; DISPUTES ARE LOGGED" },
            { "对手退出游戏未上报：3 分钟后以你的上报为准", "OPPONENT NEVER REPORTS: YOURS COUNTS AFTER 3 MIN" },
            { "相同两名玩家每日（北京时间）仅前 3 场计分", "SAME TWO PLAYERS: 3 RATED MATCHES A DAY (BEIJING TIME)" },
        } },
        { title = { "排行榜和盟主", "BOARD AND CHAMPION" }, lines = {
            { "完成 1 场计分对局即可上榜：依积分排序，", "1 RATED MATCH PUTS YOU ON THE BOARD: BY RATING," },
            { "  同分依次比较胜场、负场", "  THEN MORE WINS, THEN FEWER LOSSES" },
            { "位列第一且满 5 场计分对局，即为武林盟主：", "#1 WITH 5+ RATED MATCHES IS THE CHAMPION:" },
            { "  名号前冠【武林盟主】，房间置顶", "  TITLE BEFORE THE NAME, ROOM LISTED FIRST" },
            { "第一名不足 5 场时盟主之位空缺，不顺延", "#1 UNDER 5 MATCHES: NO CHAMPION (NOT PASSED ON)" },
            { "积分与胜负持续累计，不作清零", "RATING AND RECORD KEEP ADDING UP; NO RESETS" },
            { "不计分或作废的对局不计胜负，亦不纳入统计", "UNRATED / VOID MATCHES DON'T COUNT ANYWHERE" },
            { "作废次数显示于\"我\"一栏，不扣分", "YOUR VOID COUNT IS SHOWN (NO PENALTY)" },
            { "账号为本机密钥，更换电脑请在排位账号页导出 / 导入", "YOUR ACCOUNT IS A LOCAL KEY: EXPORT / IMPORT IT" },
        } },
        { title = { "固定规则（全员一致）", "FIXED RULES (SAME FOR EVERYONE)" }, lines = fixed },
    }
end
function NETUI.rulesItems(lb, tn, items, toPage)
    local pages = NETUI.rulesPages(RK.rules() or NETUI.rankNew(lb) and NET.rkParse(NET.rkSource(lb)) or nil)      -- 规则随模组固定，没进房也能看
    local pg = math.min(math.max(1, NETUI.rulesPg or 1), #pages)
    local p = pages[pg]
    NETUI.rulesPg, NETUI.rulesShown = pg, { pg = pg, pages = #pages, title = p.title }
    for i = 1, math.min(#p.lines, NETUI.RULES_LINES) do
        local ln = p.lines[i]
        items[#items + 1] = { label = T(ln[1], ln[2]), col = COL_WHITE }
    end
    if pg < #pages then
        items[#items + 1] = { label = T("下一页", "NEXT PAGE"), nav = "next", act = function() NETUI.rulesPg = pg + 1; NETUI.sel = 1 end }
    end
    if pg > 1 then
        items[#items + 1] = { label = T("上一页", "PREVIOUS PAGE"), nav = "prev", act = function() NETUI.rulesPg = pg - 1; NETUI.sel = 1 end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = toPage("main") }
end
-- §110 武林盟主：武器与招式统计页（NETUI.page = "rankstat"）。数据是联机程序写的 lobby.txt（只在 rk=1 时有）：
--   rkstat=<种类>|<赛季>|<页>|<总页数>|<本赛季计入的人次>（种类 w 武器 / e 影之武装 / m 招式；还没拿到 = 空）、rksn=<本页行数>、
--   rks1..rks10：w / e = <名字>|<用了几人次>|<使用率%>|<胜率%>；m = <招式名>|<放出次数>|<命中率%>|<被格挡%>|<平均伤害>（| 是字段分隔）。
-- 打开 / 换种类 / 翻页时发 cmd=rankstat kind=<w|e|m> page=N（同排行榜页：不等回话，5 秒内种类 / 页对不上显示"正在获取统计"）
NETUI.STAT_KINDS = { "w", "e", "m" }
NETUI.STAT_NAME = { w = { "武器", "WEAPONS" }, e = { "影之武装", "PHANTOM EDGES" }, m = { "招式", "MOVES" } }
function NETUI.statTop(lb)       -- { kind, season, pg, pages, n }（还没有 = nil）
    local k, season, pg, pages, n = (lb.rkstat or ""):match("^([wem])|([^|]*)|(%d+)|(%d+)|(%d+)$")
    if not k then return nil end
    return { kind = k, season = season, pg = tonumber(pg), pages = math.max(1, tonumber(pages)), n = tonumber(n) }
end
function NETUI.statRows(lb, kind)
    local rows = {}
    for i = 1, math.min(tonumber(lb.rksn) or 0, 10) do
        local s = lb["rks" .. i] or ""
        -- 名字里万一带 |：名字取前面贪心那段，后面的数字段从右往左认
        if kind == "m" then
            local name, cnt, hit, blk, dmg = s:match("^(.*)|(%d+)|([^|]*)|([^|]*)|([^|]*)$")
            if name then rows[#rows + 1] = { name = name, cnt = tonumber(cnt), hit = tonumber(hit), blk = tonumber(blk), dmg = tonumber(dmg) } end
        else
            local name, cnt, use, win = s:match("^(.*)|(%d+)|([^|]*)|([^|]*)$")
            if name then rows[#rows + 1] = { name = name, cnt = tonumber(cnt), use = tonumber(use), win = tonumber(win) } end
        end
    end
    return rows
end
-- 百分比 / 均伤：整数不带小数，否则一位小数；没给 = "-"
function NETUI.statNum(v)
    if not v then return "-" end
    return v == math.floor(v) and string.format("%d", v) or string.format("%.1f", v)
end
-- 一条统计：{ label, col }。武器 / 影之武装按胜率上色（≥ 50 绿、< 50 红），招式白
function NETUI.statLine(r, kind)
    local f = NETUI.statNum
    if kind == "m" then
        return { label = clipText(r.name, 18) .. string.format(T("  放出 %d  命中 %s%%  被格挡 %s%%  均伤 %s", "  USED %d  HIT %s%%  BLOCKED %s%%  AVG DMG %s"),
                                                             r.cnt, f(r.hit), f(r.blk), f(r.dmg)), col = COL_WHITE }
    end
    return { label = clipText(r.name, 14) .. string.format(T("  使用率 %s%%  胜率 %s%%（%d 人次）", "  USE %s%%  WIN %s%% (%d)"), f(r.use), f(r.win), r.cnt),
             col = not r.win and COL_WHITE or r.win >= 50 and COL_GREEN or COL_RED }
end
function NETUI.openStat(kind, pg)
    kind = NETUI.STAT_NAME[kind or ""] and kind or (NETUI.statWant or {}).kind or "w"
    pg = math.max(1, pg or 1)
    NETUI.page, NETUI.statWant = "rankstat", { kind = kind, pg = pg, at = now() }
    NETUI.rankUse()
    netuiCmd("rankstat", "kind=" .. kind .. "\npage=" .. pg .. "\n")
end
-- 统计页的行。第一行是种类（鼠标面板画成一排标签页 it.tabs，文字面板 End 换下一种）；文字面板屏幕文字最多 HUD_ROWS 行：
-- 赛季 / 人次那句并进种类行，一页 10 条一条一行
function NETUI.statItems(lb, tn, items, toPage)
    local gui = GUI.on and not GUI.failed
    local want = NETUI.statWant or { kind = "w", pg = 1, at = -100 }
    if tn < want.at then want.at = tn end
    local top = NETUI.statTop(lb)
    local waiting = not top or ((top.kind ~= want.kind or top.pg ~= want.pg) and tn - want.at < NETUI.RANK_WAIT)
    local shown = not waiting and top or nil
    local kind = shown and shown.kind or want.kind
    local tabs, names = {}, {}
    for i, k in ipairs(NETUI.STAT_KINDS) do
        local nm = T(NETUI.STAT_NAME[k][1], NETUI.STAT_NAME[k][2])
        tabs[i] = { label = nm, cur = k == kind, act = function() NETUI.openStat(k, 1); NETUI.sel = 1 end }
        names[i] = k == kind and ("[" .. nm .. "]") or nm
    end
    local head = shown and ((shown.season ~= "" and string.format(T("赛季 %s · ", "SEASON %s · "), shown.season) or "") .. string.format(T("计入 %d 人次", "%d ENTRIES"), shown.n)) or nil
    local nextKind = NETUI.STAT_KINDS[({ w = 1, e = 2, m = 3 })[kind] % 3 + 1]
    items[#items + 1] = { label = T("种类：", "SHOW: ") .. table.concat(names, " ") .. ((not gui and head) and ("  · " .. head) or ""),
                          tabs = tabs, act = function() NETUI.openStat(nextKind, 1) end }
    if gui and head then items[#items + 1] = { label = head, col = COL_LABEL } end
    local lines = 0
    if not shown then
        items[#items + 1] = { label = T("加载中…", "LOADING...") }; lines = 1
    else
        local rows = NETUI.statRows(lb, kind)
        if #rows == 0 then items[#items + 1] = { label = T("暂无数据", "NO DATA") }; lines = 1 end
        for _, r in ipairs(rows) do items[#items + 1] = NETUI.statLine(r, kind); lines = lines + 1 end
    end
    local pg, pages = shown and shown.pg or want.pg, shown and shown.pages or 1
    NETUI.statShown = { kind = kind, season = shown and shown.season, pg = pg, pages = pages }
    -- rkerr：鼠标面板总显示；文字面板放得下才显示（种类行 + 数据 + 翻页 / 返回，满 10 条时省掉）
    local navN = 1 + (pg < pages and 1 or 0) + (pg > 1 and 1 or 0)
    if (lb.rkerr or "") ~= "" and (gui or 1 + lines + navN + 1 <= HUD_ROWS - 3) then
        items[#items + 1] = { label = clipText(lb.rkerr, 40), col = COL_RED }
    end
    if pg < pages then
        items[#items + 1] = { label = T("下一页", "NEXT PAGE"), nav = "next", act = function() NETUI.openStat(kind, pg + 1); NETUI.sel = 1 end }
    end
    if pg > 1 then
        items[#items + 1] = { label = T("上一页", "PREVIOUS PAGE"), nav = "prev", act = function() NETUI.openStat(kind, pg - 1); NETUI.sel = 1 end }
    end
    items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = toPage("main") }
end

-- 鼠标面板底下的提示（原 guiTick 里按 v.rank / v.stat / v.rules 挑的那几句；现在经 head 的 extra.hint 给）
RK.HINT = { rank = { "每页 10 人，依积分排序；每场结束后更新   Esc / Home 关闭", "10 PER PAGE, BY SCORE; UPDATED AFTER EACH MATCH   ESC / HOME CLOSES" },
            stat = { "仅统计计分对局，每场结束后更新   Esc / Home 关闭", "RATED MATCHES ONLY; UPDATED AFTER EACH MATCH   ESC / HOME CLOSES" },
            rules = { "Esc / Home 关闭", "ESC / HOME CLOSES" } }
-- 四页按名字注册回核心；换走了 ranked 方式（又没在排位房间里）就回主页
local function rankedGuard(lb, mode)
    if mode == "ranked" or lb.rk == "1" or NETUI.rankNew(lb) then return true end
    NETUI.page = "main"
    return false
end
local function rankHead(shown, zhName, enName, zhTitle, enTitle, flag)     -- §110 排行榜 / §175 规则 / 统计页：名字带赛季 / 小标题，页码走翻页栏
    return function(lb)
        local sh = NETUI[shown] or {}
        local name = sh.season and (T(zhName, enName) .. NETUI.seasonText(sh.season))
                  or sh.title and (T(zhName, enName) .. (T(sh.title[1], sh.title[2]))) or T(zhName, enName)
        local title = string.format(T(zhTitle, enTitle), sh.pg or 1, sh.pages or 1)
        local extra = lobbyAlive(lb) and { paged = true, hint = RK.HINT[flag], roomPage = sh.pg or 1, pages = sh.pages or 1 } or nil
        return name, title, extra
    end
end
UI.page("rank", function(lb, tn, items, page, mode) if not rankedGuard(lb, mode) then return false end NETUI.rankItems(lb, tn, items, page) end, nil,
        rankHead("rankShown", "武林盟主排行榜", "RANKED LEADERBOARD", "排行榜  第 %d/%d 页   [Home] 关闭", "LEADERBOARD  PAGE %d/%d   [HOME] CLOSE", "rank"))
UI.page("rankrules", function(lb, tn, items, page, mode) if not rankedGuard(lb, mode) then return false end NETUI.rulesItems(lb, tn, items, page) end, nil,     -- §175
        rankHead("rulesShown", "武林盟主规则 · ", "RANKED RULES · ", "规则说明  第 %d/%d 页   [Home] 关闭", "RULES  PAGE %d/%d   [HOME] CLOSE", "rules"))
UI.page("rankstat", function(lb, tn, items, page, mode) if not rankedGuard(lb, mode) then return false end NETUI.statItems(lb, tn, items, page) end, nil,
        rankHead("statShown", "武林盟主 · 武器与招式统计", "RANKED STATS", "统计  第 %d/%d 页   [Home] 关闭", "STATS  PAGE %d/%d   [HOME] CLOSE", "stat"))
UI.page("rankkey", function(lb, tn, items, page, mode) if not rankedGuard(lb, mode) then return false end NETUI.rankKeyItems(lb, tn, items, page) end, { "联机 · 排位账号", "ONLINE · RANKED ACCOUNT" })

-- ---- 12-11 里武林挑战排行榜（局外、所有人可看，用户"像武林盟主那样"）：战绩经排位插件交给排位服务器（RCHAL，签名 = 排位身份），
-- 每人留最好的一局；排序 分数 → 杀 Boss → 杀精英 → 杀小怪。数据在 lobby.txt 的 x.ranked.ctop / ctn / ct1..ct10（插件的普通回话键）：
--   ctop=<页>|<总页数>|<我的名次 0 = 没上榜>|<我的分>|<Boss>|<精英>|<小怪>；ct<i>=<名次>|<昵称>|<分>|<Boss>|<精英>|<小怪>|<秒>|<等级>|<局数>
-- 不要求当前连接方式是武林盟主：插件在（排位 mod 启用）、同意过武林盟主、填了大厅服务器就能交、能看
local function xr(lb, k) return lb["x.ranked." .. k] or "" end
-- 12-22 没填大厅服务器：先弹填服务器窗口（基础包 SRV），填好再打开那一页
local function needSrv(zh, en, fn) if UI.needServer then UI.needServer(fn, { zh, en }) else fn() end end
function RK.chalReady(lb)
    lb = lb or RK.lobby() or {}
    local ext = "," .. tostring(lb.extp or "") .. ","
    if ext:find(",ranked,", 1, true) == nil then return false end
    -- 12-22：排位同意绑的是另一台服务器、现在连的是这台 → 插件发包全被基底拒（net_conn.log "send 被拒：consent:@ranked"），
    -- 页面以前看不出来、一直"正在获取"。同意绑的不是当前服务器也算没准备好
    if (lb.srv or "") == "" then return false, "server" end      -- 12-22
    if UI and UI.consentHas and not UI.consentHas("ranked") then return false, "consent" end
    return true
end
-- t = { sc, b, e, m, sec, lv }；返回 发出去没有
function RK.chalSubmit(t)
    t = t or {}
    local function n(v) v = math.floor(tonumber(v) or 0); return v > 0 and v or 0 end
    local k = tonumber(t.k)      -- 上哪个榜：1 单人 / 2 双人 / 3 六十六天；12-23 登楼 4 挑战单人 / 5 挑战双人 / 6 Boss Rush 单人 / 7 双人（分 = 层数，精英 = 倒下次数，小怪 = 击杀）
    k = k and k >= 2 and k <= 10 and k ~= 8 and k % 1 == 0 and k or 1      -- 12-29 自走棋 9 单人 / 10 联机（分 = 积分，Boss = 胜场，精英 = 名次，小怪 = 剩余生命，等级 = 回合）
    local body = string.format("plugin=ranked\nreq=chal\nsc=%d\nb=%d\ne=%d\nm=%d\nsec=%d\nlv=%d\nk=%d\n", n(t.sc), n(t.b), n(t.e), n(t.m), n(t.sec), n(t.lv), k)
    if k == 3 then      -- 12-21 六十六天一局交好几次：带这局的编号（服务器按它数局数）
        local rid = tostring(t.rid or ""):match("^%x+$") or ""
        if rid ~= "" then body = body .. "rid=" .. rid:sub(1, 16) .. "\n" end
    end
    if k == 2 or k == 5 or k == 7 then      -- 12-11 一队一行：队友的排位身份和昵称
        local mate = tostring(t.mate or ""):match("^%x+$") or ""
        local raw = tostring(t.mateNick or ""):gsub("（%d+号）$", ""):gsub(" %(#%d+%)$", "")      -- 名单里的"（2号）"不进榜
        local mn = raw:gsub("[|~\t\r\n=]", " "):sub(1, 48)
        body = body .. "mate=" .. mate:sub(1, 16) .. "\nmaten=" .. mn .. "\n"
    end
    local bind = k >= 4 and k <= 7 and n(t.bind) or 0      -- 12-24 登楼的束缚编号；服务器不认的话插件不交（回 cbno）
    if bind > 0 then body = body .. "bind=" .. bind .. "\n" end
    if not RK.chalReady() then out("里武林挑战排行：排位插件没载入（武林盟主没启用？），战绩没交"); return false end
    netuiCmd("ext", body)
    if k >= 9 then out("自走棋排行：交战绩（%s榜）%d 分 / 胜 %d / 第 %d 名 / 剩余生命 %d / %d 回合", k == 10 and "联机" or "单人", n(t.sc), n(t.b), n(t.e), n(t.m), n(t.lv)); return true end
    if k >= 4 then out("登楼排行：交战绩（%s%s榜）%d 层 / Boss %d / 倒下 %d / 击杀 %d / %d 秒 / 束缚 %d", k >= 6 and "Boss Rush " or "挑战", k % 2 == 1 and "双人" or "单人", n(t.sc), n(t.b), n(t.e), n(t.m), n(t.sec), bind); return true end
    out("里武林挑战排行：交战绩（%s榜）分 %d / Boss %d / 精英 %d / 小怪 %d / %d 秒 / 等级 %d", k == 3 and "六十六天" or k == 2 and "双人" or "单人", n(t.sc), n(t.b), n(t.e), n(t.m), n(t.sec), n(t.lv))
    return true
end
RK.towerSubmit = RK.chalSubmit      -- 登楼（mods\tower）用这个名字认：有它 = 排位客户端认得登楼的榜
function RK.consentAsk(fn) if UI.consentAsk then UI.consentAsk("ranked", fn) end end
function RK.askServer(fn) needSrv("自定义关卡", "CUSTOM LEVELS", fn) end
RK.towerBind = true                 -- 12-24 认得登楼的束缚
RK.chessBoard = true               -- 12-29 认得自走棋的榜（9 / 10）
RK.towerRush = true                 -- 认得 Boss Rush 的榜（6 / 7）
-- ---- 12-23 登楼的自定义关卡：插件 Levels.cs 和服务器打交道，这里只发命令、拆回话（字段用 ~ 分开）。返回 发出去没有
local function level(req, body)
    if not RK.chalReady() then return false end
    netuiCmd("ext", "plugin=ranked\nreq=" .. req .. "\n" .. (body or ""))
    return true
end
local function hexOf(v) return tostring(v or ""):match("^%x+$") or "" end
function RK.levelList(page, sort) return level("vlist", string.format("page=%d\nsort=%s\n", math.max(1, page or 1), sort == "hot" and "hot" or "new")) end
function RK.levelGet(id) return level("vget", "lid=" .. hexOf(id) .. "\n") end
function RK.levelPut(rev) return level("vput", "rev=" .. hexOf(rev) .. "\n") end      -- 内容先写进 net\tower_up.txt
function RK.levelDel() return level("vdel") end
function RK.levelRec(t)
    local mn = tostring(t.mateNick or ""):gsub("（%d+号）$", ""):gsub(" %(#%d+%)$", ""):gsub("[|~\t\r\n=]", " "):sub(1, 48)
    return level("vrec", string.format("lid=%s\nrev=%s\nsc=%d\nsec=%d\n", hexOf(t.id), hexOf(t.rev), math.floor(t.sc or 0), math.floor(t.sec or 0))
        .. (t.duo and ("mate=" .. hexOf(t.mate):sub(1, 16) .. "\nmaten=" .. mn .. "\n") or ""))
end
local function split(s) local t = {}; for x in (s .. "~"):gmatch("([^~]*)~") do t[#t + 1] = x end; return t end
-- 现在收到的：list = { seq, page, pages, total, mine, sort, rows } / got = { seq, id, rev, how } / put = { seq, how, id, rev } / err = 列表一直没回的那次
function RK.levelState()
    local lb = RK.lobby() or {}
    local st = { err = tonumber(xr(lb, "vlerr")) or 0 }
    local h = split(xr(lb, "vl"))
    if #h >= 7 then
        local l = { seq = tonumber(h[1]) or 0, page = tonumber(h[2]) or 1, pages = tonumber(h[3]) or 1, total = tonumber(h[4]) or 0, mine = h[5], sort = h[6], rows = {} }
        for i = 1, math.min(8, tonumber(h[7]) or 0) do
            local c = split(xr(lb, "vl" .. i))
            if #c >= 12 then
                l.rows[#l.rows + 1] = { id = c[1], name = shown(c[2]), author = shown(c[3]), floors = tonumber(c[4]) or 0, downloads = tonumber(c[5]) or 0, best = tonumber(c[6]) or 0,
                                        bestSec = tonumber(c[7]) or 0, bestName = shown(c[8]), rev = c[9], at = tonumber(c[10]) or 0, level = tonumber(c[12]) or 0 }
            end
        end
        st.list = l
    end
    local g = split(xr(lb, "vg")); if #g >= 4 then st.got = { seq = tonumber(g[1]) or 0, id = g[2], rev = g[3], how = g[4] } end
    local p = split(xr(lb, "vp")); if #p >= 4 then st.put = { seq = tonumber(p[1]) or 0, how = p[2], id = p[3], rev = p[4] } end
    return st
end
function NETUI.chalTop(lb)
    -- 12-11 用户"排行榜没看见"：联机程序把插件回话写进状态时会把 | 换成 /（实测 x.ranked.ctop=1/1/0/////1），以前按 | 拆一直拆不出来。
    -- 这一行全是数字，两种分隔符都认
    local head = xr(lb, "ctop"):gsub("/", "|")
    local pg, pages, mr, msc, mb, me, mm = head:match("^(%d+)|(%d+)|(%d+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)")
    if not pg then return nil end
    local board = tonumber(head:match("^[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|(%d+)$")) or 1      -- 12-11 第 8 项 = 哪个榜（旧服务器不发 = 单人）
    local mbd, mpts = xr(lb, "ctbd"):match("^(%d+)[|/](%d+)$")
    return { pg = tonumber(pg), pages = math.max(1, tonumber(pages)), myRank = tonumber(mr) or 0, board = board, bd = tonumber(mbd), pts = tonumber(mpts),
             me = { sc = tonumber(msc), b = tonumber(mb), e = tonumber(me), m = tonumber(mm) } }
end
function NETUI.chalRows(lb)
    local rows, nine = {}, xr(lb, "ctbd") ~= ""
    for i = 1, math.min(tonumber(xr(lb, "ctn")) or 0, 10) do
        -- 名次在头、7 个数在尾，中间是昵称（昵称里可能有 /，所以按头尾拆）；分隔符 | 或 /（同 chalTop）
        local s, n7 = xr(lb, "ct" .. i), "[|/](%d+)[|/](%d+)[|/](%d+)[|/](%d+)[|/](%d+)[|/](%d+)[|/](%d+)"
        local rk, nick, sc, b, e, m, sec, lv, runs, bd, pts
        -- 12-24 登楼的榜多两列：束缚编号、折算分 × 100。昵称里可能有 / 和数字，分不清是 7 个还是 9 个数，看表头有没有 ctbd（认束缚的服务器才有）
        if nine then rk, nick, sc, b, e, m, sec, lv, runs, bd, pts = s:match("^(%d+)[|/](.*)" .. n7 .. "[|/](%d+)[|/](%d+)$")
        else rk, nick, sc, b, e, m, sec, lv, runs = s:match("^(%d+)[|/](.*)" .. n7 .. "$") end
        if rk then rows[#rows + 1] = { rank = tonumber(rk), nick = shown(nick), sc = tonumber(sc), b = tonumber(b), e = tonumber(e), m = tonumber(m),
                                        sec = tonumber(sec), lv = tonumber(lv), runs = tonumber(runs), bd = tonumber(bd), pts = tonumber(pts) } end
    end
    return rows
end
-- 一行：名次 昵称  分数 · Boss · 精英 · 小怪（用户 12-11 定的顺序）
local function mmss(s) s = math.max(0, math.floor(tonumber(s) or 0)); return string.format("%d:%02d", math.floor(s / 60), s % 60) end
-- 束缚编号 → "伤害 75%、饰品 2 件"：和 pbz_tower_rules.lua 的 R.BINDS 同一套编号；分数以服务器算的为准，这里只管写成字
local VOWS = { { 1, "伤", "DMG", { nil, "75", "50", "25" } }, { 4, "时", "TIME", { nil, "75", "50", "25" } }, { 16, "血", "HP", { nil, "75", "50", "25" } },
               { 64, "饰", "ACC", { nil, "4", "2", "0" } }, { 256, "禁药", "NO POTION", { nil, "" } } }
function RK.vowText(bd)
    bd = tonumber(bd) or 0
    if bd <= 0 then return "" end
    local t = {}
    for _, v in ipairs(VOWS) do
        local s = v[4][math.floor(bd / v[1]) % (v[1] == 256 and 2 or 4) + 1]
        if s then t[#t + 1] = T(v[2], v[3]) .. (s ~= "" and T("", " ") .. s or "") end
    end
    return table.concat(t, " ")
end
local function pts(n) return (string.format("%.2f", (tonumber(n) or 0) / 100):gsub("%.?0+$", "")) end
local function chessText(sc, wins, rank, hp) return string.format(T("%d 分  第 %d 名  胜 %d 场  剩余生命 %d", "%d PTS  PLACE %d  WINS %d  LIFE %d"), sc or 0, rank or 0, wins or 0, hp or 0) end
function NETUI.chalLine(r, board)
    if (board or 1) >= 9 then return string.format("%2d. ", r.rank) .. clipText(r.nick, 30) .. "  " .. chessText(r.sc, r.b, r.e, r.m) end
    if (board or 1) >= 4 then      -- 12-23 登楼：层数 → 用时
        if r.pts then      -- 12-24 折算分 → 层数 → 束缚 → 用时
            local v = RK.vowText(r.bd)
            return string.format("%2d. ", r.rank) .. clipText(r.nick, 30) .. string.format(T("  %s 分  %d 层  用时 %s", "  %s PTS  FLOOR %d  TIME %s"), pts(r.pts), r.sc, mmss(r.sec)) .. (v ~= "" and T("  束缚 ", "  VOWS ") .. v or "")
        end
        return string.format("%2d. ", r.rank) .. clipText(r.nick, 30)
            .. string.format(T("  %d 层  用时 %s  倒下 %d 次", "  FLOOR %d  TIME %s  DOWNED %d"), r.sc, mmss(r.sec), r.e)
    end
    return string.format("%2d. ", r.rank) .. clipText(r.nick, 30)
        .. string.format(T("  %d 分  Boss %d  精英 %d  小怪 %d", "  %d PTS  BOSS %d  ELITE %d  MOB %d"), r.sc, r.b, r.e, r.m)
end
-- 12-11 用户"排行榜也分为单人和双人两个"：board 1 = 单人榜、2 = 双人榜（记住上次看的）
function NETUI.openChal(pg, board)
    pg = math.max(1, pg or 1)
    board = tonumber(board) or (board == nil and NETUI.chalBoard) or 1
    if board < 1 or board > 10 or board % 1 ~= 0 then board = 1 end
    NETUI.chalBoard = board
    if board <= 3 then NETUI.chalWulin = board end      -- 里武林上次看的那个榜（「里武林排行榜」按钮用）
    NETUI.page, NETUI.chalWant = "rankchal", { pg = pg, at = now(), board = board }
    if board == NETUI.RANK_BOARD then
        if RK.chalReady() or RK.on() then netuiCmd("ext", "plugin=ranked\nreq=rtop\npage=" .. pg .. "\n") end
        return
    end
    if RK.chalReady() then netuiCmd("ext", "plugin=ranked\nreq=ctop\npage=" .. pg .. "\nboard=" .. board .. "\n") end
end
RK.openChal = NETUI.openChal
function RK.openChalFrom(back, board)
    if back == "here" then back = NETUI.page == "rooms" and "rooms" or "main" end      -- 12-22 用户：从哪页点开的就回哪页（这个按钮「对战」页和「找房间」页都有）
    -- 12-24 用户"里武林的排行榜打开是登楼的"：没指定榜 = 里武林的入口，只在里武林三个榜里记上次看的，不跟着登楼走
    NETUI.chalBack, NETUI.sel = back or "main", 1; NETUI.openChal(1, board or NETUI.chalWulin or 1)
end      -- 别的 mod（里武林）从自己的页进来，返回回去
function RK.openTowerFrom(back, team, variant) return RK.openChalFrom(back, (team == 2 and 5 or 4) + (variant == "rush" and 2 or 0)) end
-- 第 3 项 = 榜号（1–7 和服务器的 board 一致；8 = 武林盟主，走 RTOP）
NETUI.CHAL_TABS = { { "武林盟主", "RANKED", 8 }, { "里武林单人", "WULIN SOLO", 1 }, { "里武林双人", "WULIN DUO", 2 }, { "六十六天", "66 DAYS", 3 }, { "登楼单人", "TOWER SOLO", 4 },
                    { "登楼双人", "TOWER DUO", 5 }, { "Boss Rush 单人", "RUSH SOLO", 6 }, { "Boss Rush 双人", "RUSH DUO", 7 },
                    { "自走棋单人", "CHESS SOLO", 9 }, { "自走棋联机", "CHESS ONLINE", 10 } }
function NETUI.chalItems(lb, tn, items, toPage)
    local want = NETUI.chalWant or { pg = 1, at = -100 }
    if tn < want.at then want.at = tn end
    -- 战绩刚被服务器收下（cseq 变了）：重拿一次
    local seq = xr(lb, "cseq")
    if seq ~= "" and seq ~= NETUI.chalSeq then NETUI.chalSeq = seq; NETUI.openChal(want.pg, want.board); want = NETUI.chalWant end
    local board = want.board or 1
    -- 12-24 用户"不同排行榜可以做成标签页来切换么"：图形面板画成一排标签页（it.tabs）；旧面板只有 4 个标签位，放不下，照旧点这一行换下一个
    local tabs, at = {}, 1
    for i, n in ipairs(NETUI.CHAL_TABS) do
        if n[3] == board then at = i end
        tabs[i] = { label = T(n[1], n[2]), cur = n[3] == board, act = function() NETUI.sel = 1; NETUI.openChal(1, n[3]) end }
    end
    local skin = GUISKIN and GUISKIN.want and GUISKIN.want()
    items[#items + 1] = { label = string.format(T("榜单：< %s >", "BOARD: < %s >"), tabs[at].label), tabs = skin and tabs or nil, act = tabs[at % #tabs + 1].act }
    local ready, why = RK.chalReady(lb)
    if board == NETUI.RANK_BOARD and lb.rk == "1" then ready, why = true, nil end
    if why == "server" and UI.needServer then
        items[#items + 1] = { label = T("尚未设置大厅服务器（点击设置）", "NO LOBBY SERVER SET (CLICK TO SET / USE THE TEST SERVER)"), col = COL_ORANGE,
                              act = function() needSrv("排行榜", "LEADERBOARD", function() NETUI.openChal(want.pg, board) end) end }
    elseif why == "consent" then
        items[#items + 1] = { label = T("尚未同意此服务器的排位条款（点击查看并同意）", "RANKED TERMS NOT ACCEPTED FOR THIS SERVER (CLICK TO REVIEW)"), col = COL_ORANGE,
                              act = function() UI.consentAsk("ranked", function() NETUI.openChal(want.pg, board) end) end }
    elseif not ready then
        items[#items + 1] = { label = T("启用「武林盟主（排位）」并同意条款后，方可上传战绩与查看排行", "ENABLE THE RANKED MOD AND ACCEPT ITS TERMS TO USE THIS BOARD"), col = COL_ORANGE }
    end
    if board == NETUI.RANK_BOARD then
        if ready then return NETUI.boardItems(lb, tn, items, toPage) end
        items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = toPage(NETUI.chalBack or "main") }
        return
    end
    local top = NETUI.chalTop(lb)
    local old = board >= 4 and top and (top.board < 4 or board >= 6 and top.board < 6 or board >= 9 and top.board < 9) and top.board ~= board and tn - want.at > 1.5      -- 12-23 旧服务器不认登楼的榜，回的是挑战单人榜
    if top and top.board ~= board then top = nil end      -- 别的榜的旧回话不当这个榜显示
    if top and board >= 4 and board <= 7 and not old and xr(lb, "ctbd") == "" and xr(lb, "cbno") ~= "" then items[#items + 1] = { label = T("（服务器版本过低，不支持束缚，相关成绩未上传）", "(THIS SERVER IS TOO OLD FOR VOWS: RUNS WITH VOWS ARE NOT SUBMITTED)"), col = COL_ORANGE } end
    if old then items[#items + 1] = { label = board >= 9 and T("（服务器版本过低，不支持自走棋排行）", "(THIS SERVER IS TOO OLD FOR THE CHESS BOARD)") or T("（服务器版本过低，不支持登楼排行）", "(THIS SERVER IS TOO OLD FOR THE TOWER BOARD)"), col = COL_ORANGE } end
    if top and top.myRank > 0 and board >= 9 then
        items[#items + 1] = { label = string.format(T("我：第 %d 名  ", "ME: #%d  "), top.myRank) .. chessText(top.me.sc, top.me.b, top.me.e, top.me.m), col = COL_GREEN }
    elseif top and top.myRank > 0 and board >= 4 and top.pts then
        local v = RK.vowText(top.bd)
        items[#items + 1] = { label = string.format(T("我：第 %d 名  %s 分  %d 层", "ME: #%d  %s PTS  FLOOR %d"), top.myRank, pts(top.pts), top.me.sc or 0) .. (v ~= "" and T("  束缚 ", "  VOWS ") .. v or ""), col = COL_GREEN }
    elseif top and top.myRank > 0 and board >= 4 then
        items[#items + 1] = { label = string.format(T("我：第 %d 名  %d 层", "ME: #%d  FLOOR %d"), top.myRank, top.me.sc or 0), col = COL_GREEN }
    elseif top and top.myRank > 0 then
        items[#items + 1] = { label = string.format(T("我：第 %d 名  %d 分  Boss %d  精英 %d  小怪 %d", "ME: #%d  %d PTS  BOSS %d  ELITE %d  MOB %d"),
                                                    top.myRank, top.me.sc or 0, top.me.b or 0, top.me.e or 0, top.me.m or 0), col = COL_GREEN }
    elseif top then
        items[#items + 1] = { label = board >= 9 and T("我：暂无自走棋战绩", "ME: NO CHESS RUN YET") or board >= 4 and T("我：暂无登楼战绩", "ME: NO TOWER RUN YET") or T("我：暂无挑战战绩", "ME: NO CHALLENGE RUN YET") }
    end
    local rows = top and NETUI.chalRows(lb) or {}
    if not ready or old then
        -- 没准备好就不会有回话，不显示"正在获取"
    elseif (not top or top.pg ~= want.pg) and tn - want.at < NETUI.RANK_WAIT then
        items[#items + 1] = { label = T("加载中…", "LOADING...") }
    elseif not top then
        items[#items + 1] = { label = T("服务器无响应 · 点击重试", "NO RESPONSE · CLICK TO RETRY"), col = COL_ORANGE,
                              act = function() NETUI.openChal(want.pg, board) end }
    elseif #rows == 0 then
        items[#items + 1] = { label = T("虚位以待", "NO ENTRIES YET") }
    else
        for _, r in ipairs(rows) do items[#items + 1] = { label = NETUI.chalLine(r, board), col = r.rank == top.myRank and COL_GREEN or COL_WHITE } end
    end
    if (lb.rkerr or "") ~= "" then items[#items + 1] = { label = clipText(lb.rkerr, 40), col = COL_RED } end
    local pg, pages = top and top.pg or want.pg, top and top.pages or 1
    NETUI.chalShown = { pg = pg, pages = pages }
    if pg < pages then items[#items + 1] = { label = T("下一页", "NEXT PAGE"), nav = "next", act = function() NETUI.openChal(pg + 1, board); NETUI.sel = 1 end } end
    if pg > 1 then items[#items + 1] = { label = T("上一页", "PREVIOUS PAGE"), nav = "prev", act = function() NETUI.openChal(pg - 1, board); NETUI.sel = 1 end } end
    items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = toPage(NETUI.chalBack or "main") }
end
RK.HINT.chal = { "单人 / 双人 / 六十六天分榜，取个人最佳：分数 → Boss → 精英 → 小怪   Esc / Home 关闭", "SOLO / DUO / 66 DAYS BOARDS, BEST RUN PER PLAYER: SCORE, BOSSES, ELITES, MOBS   ESC / HOME CLOSES" }
RK.HINT.chess = { "单人 / 联机分榜，取个人最佳：积分 = 胜场 × 10 + 剩余生命 + 名次分   Esc / Home 关闭", "SOLO / ONLINE BOARDS, BEST RUN PER PLAYER: WINS × 10 + LIFE LEFT + PLACE BONUS   ESC / HOME CLOSES" }
RK.HINT.tower = { "挑战、Boss Rush 均分单人 / 双人，取个人最佳：先比折算分（层数 × 束缚倍率），再比用时   Esc / Home 关闭", "CHALLENGE AND BOSS RUSH, SOLO / DUO, BEST RUN PER PLAYER: SCORE (FLOORS × VOWS), THEN TIME   ESC / HOME CLOSES" }
UI.page("rankchal", function(lb, tn, items, page, mode) NETUI.chalItems(lb, tn, items, page) end, nil,
        (function()
            local wulin = rankHead("chalShown", "里武林挑战排行榜", "HIDDEN WULIN CHALLENGE BOARD", "挑战排行  第 %d/%d 页   [Home] 关闭", "CHALLENGE BOARD  PAGE %d/%d   [HOME] CLOSE", "chal")
            local tower = rankHead("chalShown", "登楼排行榜", "TOWER BOARD", "登楼排行  第 %d/%d 页   [Home] 关闭", "TOWER BOARD  PAGE %d/%d   [HOME] CLOSE", "tower")
            local chess = rankHead("chalShown", "自走棋排行榜", "AUTO CHESS BOARD", "自走棋排行  第 %d/%d 页   [Home] 关闭", "CHESS BOARD  PAGE %d/%d   [HOME] CLOSE", "chess")
            local rank = rankHead("boardShown", "武林盟主排行榜", "RANKED LEADERBOARD", "排行榜  第 %d/%d 页   [Home] 关闭", "LEADERBOARD  PAGE %d/%d   [HOME] CLOSE", "rank")
            return function(lb)
                local b = (NETUI.chalWant or {}).board or 1
                return (b == NETUI.RANK_BOARD and rank or b >= 9 and chess or b >= 4 and tower or wulin)(lb)
            end
        end)())

-- 主页上的行：排行榜 / 武器与招式统计 / 规则说明 + 规则没到 / 上一局结果 / 错误（没进房间和在排位房间里都有）
function RK.mainRows(lb, items, page, inRoom)
    items[#items + 1] = { label = T("排行榜…", "LEADERBOARD..."), act = function() needSrv("排行榜", "LEADERBOARD", function() NETUI.chalBack, NETUI.sel = "main", 1; NETUI.openBoard(1) end) end }
    items[#items + 1] = { label = T("武器与招式统计…", "WEAPON & MOVE STATS..."), act = function() needSrv("武器与招式统计", "STATS", function() NETUI.sel = 1; NETUI.openStat(nil, 1) end) end }
    items[#items + 1] = { label = T("规则说明", "RULES"),       -- §175
                          act = function() NETUI.sel, NETUI.rulesPg = 1, 1; page("rankrules")() end }
    NETUI.rankInfo(lb, items)
end
-- 文字面板：服务器大厅首页一行"武林盟主…"进来（图形面板有自己的卡片，不用这页）
UI.page("rankmenu", function(lb, tn, items, page, mode)
    if (lb.role or "none") ~= "none" or not NETUI.rankNew(lb) then NETUI.page = "main"; return false end
    NETUI.rankUse(lb)
    items[#items + 1] = NETUI.rankMeItem(lb)
    items[#items + 1] = { label = T("创建武林盟主房间", "HOST A RANKED ROOM"), act = NETUI.rankHost }
    RK.mainRows(lb, items, page, false)
    items[#items + 1] = { label = T("返回", "BACK"), nav = "back", act = page("main") }
end, { "联机 · 武林盟主", "ONLINE · RANKED" })
-- 方式注册：标签排在服务器大厅后面（§110）；底下走的就是服务器大厅那一套（房间列表 / 建房 / 房间号 / 线路，只是没有 IP 直连）；
-- 11-19 起也能当"AI 对练同时开房等真人"的房间方式（用户"ai 对练开房支持盟主模式开放等待"）：AI 对打时开一个排位房挂在排位房间列表里，
-- 真人进来联机程序把房间转正，照常按排位计分。这个选项只有在排位确实激活时才出现（排位包启用 = 联机程序 modes= 里有 ranked；
-- 大厅服务器开了 --ranked；排位账号已登记）——联机程序开房前会再查一遍，查不过只提示、AI 对战照常。
-- 同意键 ranked（绑定当时填的服务器地址，0.34）
UI.addMode({ key = "ranked", zh = "武林盟主", en = "RANKED", after = "server", viaServer = true,
             noRooms = { "（暂无武林盟主房间）", "(NO RANKED ROOMS)" },
             hostLabel = { "创建武林盟主房间（排位）", "CREATE A RANKED ROOM" },
             rows = RK.mainRows, inRoom = function(lb) return lb.rk == "1" end,     -- 排位房间里 lobby 的 mode 可能是 server，靠 rk=1 认
             consent = { key = "ranked", perServer = true, after = "server", title = RANKED_PRIVACY_TITLE.ranked, text = RANKED_TEXT.ranked,
                         owner = "ranked", mod = true } })     -- 11-13：同意项归排位扩展包，在它的插件页问 / 撤回，不进基底隐私说明

return RK
end
