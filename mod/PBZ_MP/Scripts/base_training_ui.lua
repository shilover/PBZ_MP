-- Local AI training controls; values are acknowledged through lobby.txt.
-- §456（用户 11-26 木桩新功能单）：防御 / 闪避、血量 / 杀气、精纯杀气 / 暗源、自动归位并进木桩训练这一页；
-- 重复出招加影之武装 / 影之武装特攻 / 精纯杀气招式，改名"防御 + 重攻击"等；重复间隔 0.2–8 秒、拖动条调。
-- §475（用户 11-30）："重复间隔"改名"重复出招间隔"；新加"按键时长"（0.2–5 秒，每一下按多久再松，放在重复出招间隔上面），
-- 六个"按住"出招项撤掉；9 个轻重连段（新加 轻重重）各有"按键间隔"（0.2–1.5 秒，点连段那行在下面展开）。三个都是拖动条。
return function(ctx)
local function T(zh, en)
    local f = EXTCTX and EXTCTX.T
    return f and f(zh, en) or zh
end
local U = {}
local actions = {
    {"none", "不出招", "NONE"},
    {"light", "轻攻击", "LIGHT"},
    {"heavy", "重攻击", "HEAVY"},
    {"lh", "轻重", "LH"}, {"llh", "轻轻重", "LLH"},
    {"lllh", "轻轻轻重", "LLLH"}, {"llllh", "轻轻轻轻重", "LLLLH"},
    {"lhh", "轻重重", "LHH"},
    {"hl", "重轻", "HL"}, {"hll", "重轻轻", "HLL"},
    {"hlll", "重轻轻轻", "HLLL"}, {"hllll", "重轻轻轻轻", "HLLLL"},
    {"sprint_l", "冲刺后轻攻击", "SPRINT LIGHT"},
    {"sprint_lh", "冲刺后轻重", "SPRINT LH"},
    {"sprint_h", "冲刺后重攻击", "SPRINT HEAVY"},
    {"sprint_h_hold", "冲刺后重攻击蓄力", "SPRINT HOLD HEAVY"},
    {"sprint_hl", "冲刺后重轻", "SPRINT HL"},
    {"special", "防御+重攻击", "GUARD + HEAVY"},
    {"advanced", "防御+处决", "GUARD + EXECUTION"},
    {"chi", "炽杀", "CHI KILL"},
    {"jump", "跳跃", "JUMP"}, {"jump_l", "跳跃轻攻击", "JUMP LIGHT"},
    {"jump_h", "跳跃重攻击", "JUMP HEAVY"},
    {"edge", "使用影之武装", "PHANTOM EDGE"},
    {"edge_tap", "使用影之武装（连点）", "PHANTOM EDGE (MASH)"},
    {"edge_sp", "使用影之武装特攻", "EDGE SPECIAL"},
    {"edge_sp_tap", "使用影之武装特攻（连点）", "EDGE SPECIAL (MASH)"},
    {"ult", "使用精纯杀气招式", "ULTIMATE"},
    {"ult_tap", "使用精纯杀气招式（连点）", "ULTIMATE (MASH)"},
}
U.ACTIONS = actions
U.PER_PAGE = 12
U.INTERVAL_MIN, U.INTERVAL_MAX, U.INTERVAL_DEFAULT = 0.2, 8.0, 2.0
-- §475 9 个轻重连段各自的"按键间隔"键（联机程序 LocalAi.Loadout.GapKey 同一套名字）
U.GAP_KEYS = { lh = "trainGapLH", llh = "trainGapLLH", lllh = "trainGapLLLH", llllh = "trainGapLLLLH", lhh = "trainGapLHH",
               hl = "trainGapHL", hll = "trainGapHLL", hlll = "trainGapHLLL", hllll = "trainGapHLLLL" }
-- 拖动条三种：重复出招间隔 / 按键时长 / 按键间隔（默认值 = 联机程序 LocalAi.TrainingDefaults）。
-- 按键时长默认 0.2（最短，最接近以前"点一下"）；按键间隔默认 0.7（+ 0.2 按键时长 = 两下相隔 0.9 秒，和以前写死的一样）
U.SLIDERS = {
    trainInterval = { min = 0.2, max = 8.0, def = 2.0, zh = "重复出招间隔", en = "REPEAT INTERVAL", back = "training:actions",
                      steps = { -1, -0.1, 0.1, 1 } },
    trainHold = { min = 0.2, max = 5.0, def = 0.2, zh = "按键时长", en = "PRESS DURATION", back = "training:actions",
                  steps = { -1, -0.1, 0.1, 1 } },
    gap = { min = 0.2, max = 1.5, def = 0.7, zh = "按键间隔", en = "KEY INTERVAL", back = "training:actions",
            steps = { -0.5, -0.1, 0.1, 0.5 } },
}
function U.spec(key) return U.SLIDERS[key] or (key and key:find("^trainGap") and U.SLIDERS.gap) or nil end
local function send(k, v) ctx.command("aicfg", k .. "=" .. tostring(v) .. "\n") end
local function training() return ctx.training and ctx.training() end
local function clock() return (ctx.now and ctx.now()) or os.clock() end
-- 一行"名字：< 当前 >"，点一下换下一个
local function cycle(items, lb, key, zh, en, opts, default)
    local current, idx = lb[key] or default, 1
    for i, opt in ipairs(opts) do if opt[1] == current then idx = i; break end end
    items[#items + 1] = {label = T(zh, en) .. "< " .. T(opts[idx][2], opts[idx][3]) .. " >",
        changed = opts[idx][1] ~= opts[1][1] or nil,      -- §463 和默认（第一档）不同 → 金色
        act = function() send(key, opts[idx % #opts + 1][1]) end}
end
local function onOff(items, lb, key, zh, en, default)
    local on = lb[key] == nil and default or lb[key] == "1"
    items[#items + 1] = {label = T(zh, en) .. "< " .. (on and T("开", "ON") or T("关", "OFF")) .. " >",
        changed = on ~= default or nil,                   -- §463
        act = function() send(key, on and "0" or "1") end}
end

-- HP：脱战回血（trainHpRegen=1）/ 无限 HP（本地 AI 的无限 HP，和"AI 特殊资源设定"同一份）/ 损耗后不恢复（trainHpRegen=0：
-- 打空 = 正常判负；木桩里判负没有实际效果，只是像正常对局那样重新开局）
U.HP = { {"regen", "脱战回血", "REGEN OUT OF COMBAT"}, {"inf", "无限HP", "INFINITE HP"}, {"drain", "损耗后不恢复", "NO RECOVERY"} }
function U.hpMode(lb)
    local tr = training()
    if tr and tr.aiFlag and tr.aiFlag("hp") then return "inf" end
    return lb.trainHpRegen == "0" and "drain" or "regen"
end
function U.setHp(lb, mode)
    local tr = training()
    if mode == "inf" then
        return (tr and tr.setAiFlag and tr.setAiFlag("hp", true)) == true
    end
    if tr and tr.aiFlag and tr.aiFlag("hp") and tr.setAiFlag then tr.setAiFlag("hp", false) end
    send("trainHpRegen", mode == "drain" and "0" or "1")
    return true
end
-- 杀气：脱战回杀气（refill）/ 无限杀气（locked，原"无限且不减少"）/ 破防（empty）/ 损耗后不恢复（normal，原"通常"）
U.CHI = { {"refill", "脱战回杀气", "REGEN OUT OF COMBAT"}, {"locked", "无限杀气", "INFINITE CHI"},
          {"empty", "破防", "GUARD BREAK"}, {"normal", "损耗后不恢复", "NO RECOVERY"} }
U.GUARD = { {"none", "通常状态", "NORMAL"}, {"hold", "按住格挡", "HOLD GUARD"}, {"perfect", "完美招架", "PERFECT PARRY"} }
-- §462（用户 11-29）：严格按用户给的顺序，第一档 = 默认；"通常"撤掉，改成"清空"（0 个）
U.ULT = { {"0", "清空", "EMPTY"}, {"3", "3个", "3"}, {"2", "2个", "2"}, {"1", "1个", "1"}, {"inf", "无限", "INFINITE"} }
U.SP = { {"3", "3个", "3"}, {"2", "2个", "2"}, {"1", "1个", "1"}, {"6", "6个", "6"}, {"0", "清空", "EMPTY"}, {"inf", "无限", "INFINITE"} }
-- §462 默认值（= 每项第一档，和联机程序 LocalAi.TrainingDefaults 一致）；"全部恢复到默认值"按这张表发
-- 12-06（用户）：自动归位默认改"开"、连续执行默认改"关"（联机程序 LocalAi.TrainingDefaults 同步改）
U.DEFAULTS = { trainChi = "refill", trainGuard = "none", trainDodge = "0", trainUlt = "0", trainSp = "3", trainReturn = "1",
               trainHpRegen = "1", trainAction = "none", trainRepeat = "0", trainInterval = "2", trainHold = "0.2" }
U.DEFAULT_ORDER = { "trainAction", "trainRepeat", "trainInterval", "trainHold", "trainHpRegen", "trainChi", "trainGuard", "trainDodge", "trainUlt", "trainSp", "trainReturn" }
for _, a in ipairs(actions) do      -- §475 按键间隔：按出招项的顺序排在最后（旧联机程序不认这些键，忽略）
    local gk = U.GAP_KEYS[a[1]]
    if gk then U.DEFAULTS[gk] = "0.7"; U.DEFAULT_ORDER[#U.DEFAULT_ORDER + 1] = gk end
end
-- 这一项是不是改过（和默认不同）：面板按它把这行字变金色（§463）
function U.changed(lb, key)
    local d = U.DEFAULTS[key]
    if d == nil or lb[key] == nil then return false end
    if U.spec(key) then return math.abs((tonumber(lb[key]) or tonumber(d)) - tonumber(d)) > 0.05 end
    return tostring(lb[key]) ~= d
end
-- §475 "重复出招…"这一页里有没有改过的（入口行跟着标金）
function U.actionsChanged(lb)
    for _, k in ipairs(U.DEFAULT_ORDER) do
        if (k == "trainAction" or k == "trainRepeat" or U.spec(k)) and U.changed(lb, k) then return true end
    end
    return false
end
-- 12-06（用户）"将全部出招恢复到默认"：不出招、连续执行关、按键时长 0.2、重复出招间隔 2、各连段按键间隔 0.7
function U.resetActions(lb)
    U.drag, U.expanded = nil, nil
    local body = {}
    for _, k in ipairs(U.DEFAULT_ORDER) do
        if k == "trainAction" or k == "trainRepeat" or U.spec(k) then body[#body + 1] = k .. "=" .. U.DEFAULTS[k] end
    end
    ctx.command("aicfg", table.concat(body, "\n") .. "\n")
end
function U.resetAll(lb)
    local tr = training()
    if tr and tr.aiFlag and tr.aiFlag("hp") and tr.setAiFlag then tr.setAiFlag("hp", false) end
    local body = {}
    for _, k in ipairs(U.DEFAULT_ORDER) do body[#body + 1] = k .. "=" .. U.DEFAULTS[k] end
    ctx.command("aicfg", table.concat(body, "\n") .. "\n")
end
-- ailevel=3 保留给测试木桩，训练菜单按显示顺序轮换。
U.LEVELS = {
    {3, "测试木桩", "TRAINING DUMMY"},
    {0, "1级难度", "LEVEL 1"}, {1, "2级难度", "LEVEL 2"}, {2, "3级难度", "LEVEL 3"},
    {4, "4级难度", "LEVEL 4"}, {5, "5级难度", "LEVEL 5"},
}

function U.levelLabel(level)
    for _, item in ipairs(U.LEVELS) do
        if item[1] == level then return T(item[2], item[3]) end
    end
    return "?"
end

-- 11-26 AI 木桩 V2：这一页改名"AI 训练设置"，所有难度都能进；AI 行为状态 / 跟随 / 装备 从 AI 首页挪进来，
-- 木桩那几项（重复出招、HP、杀气、格挡、闪避、精纯杀气、暗源、自动归位）只在"测试木桩"时显示
function U.common(lb, items, page)
    local lv, idx = tonumber(lb.ailevel) or 1, 1
    for i, o in ipairs(U.LEVELS) do if o[1] == lv then idx = i end end
    items[#items + 1] = {label = T("AI行为状态：", "AI BEHAVIOR: ") .. "< " .. T(U.LEVELS[idx][2], U.LEVELS[idx][3]) .. " >",
        act = function() ctx.command("ailevel", "level=" .. U.LEVELS[idx % #U.LEVELS + 1][1] .. "\n") end}
    local fol = lb.aifol ~= "0"     -- §354（存在 AI 装备里：netcfg aifol=，命令 aiload fol=）
    items[#items + 1] = {label = T("AI跟随行动：", "AI FOLLOWS YOU: ") .. "< " .. (fol and T("开", "ON") or T("关", "OFF")) .. " >",
        act = function() ctx.command("aiload", "fol=" .. (fol and "0" or "1") .. "\n") end}
    items[#items + 1] = {label = T("AI装备设置…", "AI LOADOUT..."), act = page("aiload")}     -- §114
    if not fol then
        items[#items + 1] = {label = T("（不跟随：AI 原地不动、离多远都不瞬移过来）", "(NO FOLLOW: THE AI STAYS PUT, NEVER TELEPORTS)")}
    end
    return lv
end
function U.items(lb, items, page)
    if U.common(lb, items, page) ~= 3 then
        items[#items + 1] = {label = T("AI 特殊资源设定…", "AI RESOURCE OVERRIDES..."), act = page("training:resources")}
        items[#items + 1] = {label = T("返回", "BACK"), act = page("main")}
        return
    end
    items[#items + 1] = {label = T("重复出招…", "REPEATED MOVES..."), changed = U.actionsChanged(lb) or nil, act = page("training:actions")}
    local hp, idx = U.hpMode(lb), 1
    for i, o in ipairs(U.HP) do if o[1] == hp then idx = i end end
    items[#items + 1] = {label = T("AI对手HP状态：", "AI HP: ") .. "< " .. T(U.HP[idx][2], U.HP[idx][3]) .. " >", changed = idx ~= 1 or nil, act = function()
        -- 无限 HP 改不了（不是本地 AI 房主）时跳过这一档
        for k = 1, #U.HP do
            if U.setHp(lb, U.HP[(idx + k - 1) % #U.HP + 1][1]) then return end
        end
    end}
    cycle(items, lb, "trainChi", "AI对手杀气状态：", "AI CHI: ", U.CHI, "refill")
    cycle(items, lb, "trainGuard", "AI对手自动格挡状态切换：", "AI AUTO GUARD: ", U.GUARD, "none")
    onOff(items, lb, "trainDodge", "AI对手完美红光闪避：", "AI PERFECT RED DODGE: ", false)
    cycle(items, lb, "trainUlt", "AI对手精纯杀气状态：", "AI ULTIMATE CHARGES: ", U.ULT, "0")
    cycle(items, lb, "trainSp", "AI对手暗源状态：", "AI SPIRIT SHADOW: ", U.SP, "3")
    onOff(items, lb, "trainReturn", "AI对手自动归位：", "AI AUTO RETURN: ", true)
    items[#items + 1] = {label = T("AI对手的设定全部恢复到默认值", "RESET ALL AI DUMMY SETTINGS"), act = function() U.resetAll(lb) end}
    -- 说明行都控制在半角 56 格以内（§398）
    if lb.trainGuard == "hold" or lb.trainGuard == "perfect" then
        items[#items + 1] = {label = T("（红光 / L1 特殊技等不可防御的招挡不住）", "(UNBLOCKABLE MOVES STILL HIT)")}
    end
    if lb.trainReturn == "1" then
        items[#items + 1] = {label = T("（自动归位：准备后开局那一下归位一次）", "(RETURNS ONCE WHEN THE MATCH STARTS)")}
    end
    if hp == "drain" then
        items[#items + 1] = {label = T("（HP 打空 = 判负，木桩里只是重新开局）", "(EMPTY HP = LOSS; THE DUMMY JUST RESTARTS)")}
    end
    items[#items + 1] = {label = T("返回", "BACK"), act = page("main")}
end

local function pages() return math.ceil(#actions / U.PER_PAGE) end
local function fmt(sec) return string.format("%.1f", sec) end
-- 按拖动条的范围收值（一位小数）；key 不给 = 重复出招间隔
local function clampOf(key, v)
    local sp = U.spec(key or "trainInterval")
    v = tonumber(v) or sp.def
    v = math.max(sp.min, math.min(sp.max, v))
    return math.floor(v * 10 + 0.5) / 10
end
local function clampInterval(v) return clampOf("trainInterval", v) end
U.clampInterval, U.clamp = clampInterval, clampOf
-- 拖动中 / 刚松手（联机程序还没回报新值）显示的值；U.drag 记着是哪个键
function U.shown(lb, key)
    local d = U.drag
    if d and d.v and d.key == key then
        local cur = clampOf(key, lb[key])
        if (d.sent and (math.abs(cur - d.v) < 0.05 or clock() - d.sent > 3))
            or (not d.sent and clock() - (d.at or 0) > 0.5) then U.drag = nil         -- 拖到行外松手（没算点击）：0.5 秒后退回原值
        else return d.v end
    end
    return clampOf(key, lb[key])
end
function U.shownInterval(lb) return U.shown(lb, "trainInterval") end
function U.actions(lb, items, page)
    if ctx.status and ctx.status() == lb.trainAction then
        items[#items + 1] = {label = T("当前武器 / 影之武装不支持所选动作", "MOVE UNAVAILABLE FOR THIS WEAPON / EDGE")}
    end
    local n = pages()
    local pg = math.max(1, math.min(U.actionPage or 1, n))
    local first, last = (pg - 1) * U.PER_PAGE + 1, math.min(pg * U.PER_PAGE, #actions)
    local cur = lb.trainAction or "none"
    for i = first, last do
        local a = actions[i]
        local gk = U.GAP_KEYS[a[1]]
        items[#items + 1] = {label = (cur == a[1] and "[X] " or "[ ] ") .. T(a[2], a[3]) .. (gk and (U.expanded == a[1] and " ↓" or " …") or ""),
            changed = gk and U.changed(lb, gk) or nil,     -- §475 这个连段的按键间隔改过 → 收起时也看得出来
            act = function()
                -- §475 连段：点一下选中并在下面展开"按键间隔"；已经选中又展开着的再点一下收起
                if gk then
                    if cur == a[1] and U.expanded == a[1] then U.expanded = nil; return end
                    U.expanded = a[1]
                end
                if cur ~= a[1] then send("trainAction", a[1]) end
            end}
        if gk and U.expanded == a[1] then
            items[#items + 1] = {label = "    " .. T("按键间隔：", "KEY INTERVAL: ") .. fmt(U.shown(lb, gk)) .. T(" 秒（点这里拖动调整）", " S (CLICK TO ADJUST)"),
                changed = U.changed(lb, gk) or nil,
                act = function() U.gapKey = gk; return page("training:gap")() end}
        end
    end
    items[#items + 1] = {label = T("下一页", "NEXT PAGE") .. " (" .. pg .. "/" .. n .. ")", act = function() U.actionPage = pg % n + 1 end}
    onOff(items, lb, "trainRepeat", "连续执行：", "CONTINUOUS: ", false)
    items[#items + 1] = {label = T("按键时长：", "PRESS DURATION: ") .. fmt(U.shown(lb, "trainHold")) .. T(" 秒（点这里拖动调整）", " S (CLICK TO ADJUST)"),
        changed = U.changed(lb, "trainHold") or nil, act = page("training:hold")}
    items[#items + 1] = {label = T("重复出招间隔：", "REPEAT INTERVAL: ") .. fmt(U.shownInterval(lb)) .. T(" 秒（点这里拖动调整）", " S (CLICK TO ADJUST)"),
        changed = U.changed(lb, "trainInterval") or nil, act = page("training:interval")}
    items[#items + 1] = {label = T("将全部出招恢复到默认", "RESET ALL MOVE SETTINGS"), act = function() U.resetActions(lb) end}
    items[#items + 1] = {label = T("返回", "BACK"), act = page("training")}
end

-- 拖动条：[■■■■□□□□…] 按 最小–最大 的比例画；整行宽度对应 最小–最大，鼠标按住左右拖、松手生效
U.BAR_CELLS = 20
function U.bar(sec, key)
    local sp = U.spec(key or "trainInterval")
    local k = math.floor((sec - sp.min) / (sp.max - sp.min) * U.BAR_CELLS + 0.5)
    k = math.max(0, math.min(U.BAR_CELLS, k))
    return string.rep("■", k) .. string.rep("□", U.BAR_CELLS - k)
end
local function fromFrac(f, key)
    local sp = U.spec(key or "trainInterval")
    return clampOf(key or "trainInterval", sp.min + (sp.max - sp.min) * (tonumber(f) or 0))
end
U.fromFrac = fromFrac
local function commitKey(key, v)
    v = clampOf(key, v)
    U.drag = { key = key, v = v, sent = clock() }
    send(key, fmt(v))
end
U.commit = commitKey
function U.commitInterval(v) commitKey("trainInterval", v) end
local function sgn(d) return (d > 0 and "+" or "") .. (d == math.floor(d) and string.format("%d", d) or string.format("%.1f", d)) end
-- 一页拖动条（三种共用）：拖动条 + 说明 + 加减按钮 + 恢复默认 + 返回
function U.slider(lb, items, page, key)
    local sp = U.spec(key)
    local cur = U.shown(lb, key)
    items[#items + 1] = {label = T(sp.zh, sp.en) .. T("：", ": ") .. fmt(cur) .. T(" 秒", " S"), changed = U.changed(lb, key) or nil}
    items[#items + 1] = {label = U.bar(cur, key) .. "  " .. fmt(cur) .. T(" 秒", " S"), act = function() end,
        slider = {
            drag = function(f) U.drag = { key = key, v = fromFrac(f, key), at = clock() } end,
            commit = function(f) commitKey(key, fromFrac(f, key)) end }}
    items[#items + 1] = {label = T("（按住上面一行左右拖，松手生效；", "(DRAG THE BAR ABOVE; RELEASE TO APPLY; ")
        .. fmt(sp.min) .. "–" .. fmt(sp.max) .. T(" 秒）", " S)")}
    for _, d in ipairs(sp.steps) do
        items[#items + 1] = {label = sgn(d) .. T(" 秒", " S"), act = function() commitKey(key, cur + d) end}
    end
    local def = fmt(sp.def):gsub("%.0$", "")
    items[#items + 1] = {label = T("恢复默认 ", "RESET TO ") .. def .. T(" 秒", " S"), act = function() commitKey(key, sp.def) end}
    items[#items + 1] = {label = T("返回", "BACK"), act = page(sp.back)}
end
function U.interval(lb, items, page) return U.slider(lb, items, page, "trainInterval") end
function U.hold(lb, items, page)
    U.slider(lb, items, page, "trainHold")
    table.insert(items, #items, {label = T("（每一下按住多久再松；0.5 秒起轻 / 重 / 防御+重 / 精纯", "(HOW LONG EACH PRESS IS HELD; FROM 0.5 S LIGHT / HEAVY /")})
    table.insert(items, #items, {label = T("  杀气招式放按住版，等于以前的“按住”出招项）", " GUARD+HEAVY / ULTIMATE USE THEIR HOLD VERSION)")})
end
function U.gap(lb, items, page)
    local key = U.gapKey or "trainGapLH"
    local name
    for _, a in ipairs(actions) do if U.GAP_KEYS[a[1]] == key then name = a end end
    if name then items[#items + 1] = {label = T(name[2], name[3]) .. T("：松开上一下到按下一下", ": FROM RELEASE TO THE NEXT PRESS")} end
    U.slider(lb, items, page, key)
end
return U
end
