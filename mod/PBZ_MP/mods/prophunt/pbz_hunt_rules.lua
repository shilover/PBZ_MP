-- pbz_hunt_rules.lua —— 躲猫猫的规则和数值（docs/PROPHUNT.md；要调数值改这里）。只算数，不碰游戏
-- 同一个种子每台算出来都一样：物件摆在哪、谁先变什么、每个人的铃错开几秒
return function()
local R = {
    HIDE_SEC = 30, SEEK_SEC = 240, RES_SEC = 8, OVER_SEC = 10,
    HITS = 2,                   -- 砍中几次算抓到
    REVEAL_SEC = 6.0, IMMUNE_SEC = 5.0,     -- 第一次被砍中：提示挂多久、多久内不会再被砍中
    CAUGHT_LOCK = 3.0,          -- 刚被抓、换边后几秒不能出招
    STAM = 5, STAM_SEC = 20.0, EMPTY_LOCK = 8.0,       -- 体力几格、几秒回一格、扣空后几秒不能出招
    WRONG_SEC = 10.0,           -- 砍错一次，搜寻时间少几秒（12-25 用户：只扣体力，等体力回满就能一直砍）
    CHANGES = 2,                -- 搜寻开始后还能换几次外形
    EAR = 1500.0,               -- 躲的人发出的响声，多近的搜寻者听得到
    SCAN_CD = 20.0, SCAN_R = 1500.0,                   -- 搜魂（每个人都听得到）
    REACH = 200.0, CLOSE = 50.0, ARC = 60.0, HIGH = 220.0, SWING = 0.6,       -- 砍：离物件边缘多远、贴身不看方向、左右各几度、高低差、出招后几秒内算
    OVERLAP = 60.0,             -- 躲的人和假物件叠在一起：算砍中人
    SHAKE_V = 200.0,            -- 比这快（厘米/秒）就晃、扬尘；慢走不晃
    SLOW_V = 130.0,             -- 按住慢走时的速度
    LAST_SEC = 10.0,            -- 只剩一个人：每几秒提示一次方向
    DUO_SEC = 60.0,             -- 场上总共就两个人（一躲一搜）：最后这么多秒才开始提示，不然从开搜就一直在报位置
    P_LIVE_SEC = 15, P_LIVE = 1, P_SURVIVE = 5, P_LAST = 3, P_CATCH = 4,
    DECOYS = 120, COVERS = 12, RADIUS = 2200.0, GAP = 45.0,
    LIMIT = 3300.0,             -- 离场地中心多远要拉回来
    -- 隐身（docs/PROPHUNT.md §12）
    VEIL_COVERS = 36,           -- 场上几件摆设：碰到会晃
    VEIL_V = 35.0,              -- 比这慢 = 没动，完全看不见；再快到 SHAKE_V 是淡影，只有近处看得见；更快全场看得见
    VEIL_NEAR = 600.0,          -- 慢走时多近看得见
    -- 淡影多浓 = P.alpha（5%，12-25 用户定）乘几倍：越近越浓，露得越厉害越浓
    VEIL_FAR = 1500.0, VEIL_X = { far = 1.0, near = 3.0, scan = 4.0, friend = 4.0 },
    VEIL_KEEP = 0.4,            -- 停下后淡影再留几秒
    VEIL_GLOW = 1.5,            -- 被搜魂扫到，淡影露几秒
    VEIL_SHOW = 2.0,            -- 被砍中，现形几秒
    VEIL_STAM_SEC = 5.0,        -- 挥空也扣体力，所以回得快
    VEIL_BUMP = 35.0, VEIL_SWAY = 0.7,      -- 离摆设边缘多近算碰到、晃几秒
}
local B = "/Game/PBZContent/Environments/Props/"
-- r = 半径（厘米，量过的长宽取大的一半）、h = 高。前 FORMS 种能变，后面的只当遮挡（砍不碎、不扣体力）
R.KINDS = {
    { mesh = B .. "Pot/Mesh/SM_StoneJar_001", r = 45, h = 62, name = { "石坛", "STONE JAR" } },
    { mesh = B .. "Barrel/Mesh/SM_Barrel_001", r = 32, h = 95, name = { "木桶", "BARREL" } },
    { mesh = B .. "Pot/Mesh/SM_PBR_Box_001", r = 46, h = 70, name = { "木箱", "CRATE" } },
    { mesh = B .. "Pot/Mesh/SM_PBR_Box_002", r = 26, h = 52, name = { "方箱", "SMALL CRATE" } },
    { mesh = B .. "Pot/Mesh/SM_TuJiao_Box_001", r = 53, h = 83, name = { "大箱", "LARGE CRATE" } },
    { mesh = B .. "Chair/Mesh/SM_PBR_Chair_001", r = 40, h = 136, name = { "椅子", "CHAIR" } },
    { mesh = B .. "Lantern/Mesh/SM_Prop_Lantern_001", r = 19, h = 72, name = { "灯笼", "LANTERN" } },
    { mesh = B .. "Table/Mesh/SM_PBR_Table_001", r = 61, h = 96, name = { "桌子", "TABLE" } },
}
R.FORMS = 7
R.COVER = 8

-- 随机数：同一个种子同一串（线性同余，都在 2^31 内，不会溢出）
function R.rng(seed)
    local s = (math.floor(tonumber(seed) or 0) * 7919 + 104729) % 2147483647
    if s <= 0 then s = 1 end
    return function(n)      -- n：1..n 的整数；不给 = [0, 1)
        s = s * 48271 % 2147483647
        if n then return s % n + 1 end
        return s / 2147483647
    end
end

-- 单声音量按距离（12-25 用户定）：贴身 500%，15 米 100%，中间按直线变；更远还是 100%
function R.loud(d) return 1.0 + 4.0 * math.max(0.0, 1.0 - d / R.EAR) end
-- 开场几个搜寻者：房主选了几个就几个（至少留一个人躲），没选（0）按人数
function R.seekers(n, want)
    if n <= 1 then return 0 end
    if (want or 0) > 0 then return math.min(want, n - 1) end
    if n <= 5 then return 1 elseif n <= 9 then return 2 end
    return 3
end
-- 轮数（12-25 用户定）：一轮 = 每人都当过一次开场搜寻者。没选（0）：两个人 2 轮，三个人以上 1 轮
function R.laps(n, want) return (want or 0) > 0 and want or (n <= 2 and 2 or 1) end
-- 还要打几局每人才都当满 laps 次；除不尽时一轮的最后一局少派几个
function R.roundsLeft(men, laps, want)
    local n, sum = 0, 0
    for _ in pairs(men) do n = n + 1 end
    if n < 2 then return 0 end
    local k = R.seekers(n, want)
    for lap = 1, laps do
        local c = 0
        for _, m in pairs(men) do if (m.seekN or 0) < lap then c = c + 1 end end
        sum = sum + math.ceil(c / k)
    end
    return sum
end
-- 抽搜寻者：只从当过次数最少的人里抽，随机。men = { [编号] = { seekN = 几次 } }，返回 { [编号] = true }
function R.pickSeekers(men, seed, want)
    local rnd, list = R.rng(seed), {}
    local ids = {}
    for pid in pairs(men) do ids[#ids + 1] = pid end
    table.sort(ids)
    for _, pid in ipairs(ids) do list[#list + 1] = { pid = pid, n = men[pid].seekN or 0, k = rnd() } end
    table.sort(list, function(a, b) if a.n ~= b.n then return a.n < b.n end; if a.k ~= b.k then return a.k < b.k end; return a.pid < b.pid end)
    local t = {}
    for i = 1, R.seekers(#list, want) do if list[i].n == list[1].n then t[list[i].pid] = true end end
    return t
end
-- 单局分边：sides = { [编号] = "s" / "h" } 是房主指定的，没指定的随机。指定了搜寻者就只用这几个，不再另抽。两边都至少一人
function R.split(men, sides, seed, want)
    local s, h, free, t = {}, {}, {}, {}
    local ids = {}
    for pid in pairs(men) do ids[#ids + 1] = pid end
    table.sort(ids)
    for _, pid in ipairs(ids) do local to = sides[pid] == "s" and s or sides[pid] == "h" and h or free; to[#to + 1] = pid end
    local rnd = R.rng(seed)
    if #s == 0 then
        local from = #free > 0 and free or h
        for _ = 1, math.min(#free > 0 and R.seekers(#ids, want) or 1, #from) do s[#s + 1] = table.remove(from, rnd(#from)) end
    elseif #s == #ids then table.remove(s, rnd(#s)) end
    for _, pid in ipairs(s) do t[pid] = true end
    return t
end
-- 单局输赢按个人（12-25 用户：被抓会换边，按阵营算没意义）：没被抓到的赢；全被抓到 = 开场搜寻者赢；中途被抓的，之后亲手抓到一个人（got）就算赢，不然算输
function R.caught(m) return m.role == "s" and (m.hits or 0) >= R.HITS end
function R.wins(m, won)
    if m.role == "h" then return won == "h" end
    if R.caught(m) then return (m.got or 0) > 0 end
    return won == "s"
end
function R.forms(kind) return kind ~= "prop" and kind ~= nil and #R.LOOKS or R.FORMS end      -- 能变几种
function R.firstForm(seed, pid, kind) return R.rng(seed + pid * 131)(R.forms(kind)) end
R.KIND_LIST = { "prop", "crowd", "veil" }      -- 变道具 / 混入人群 / 隐身
function R.kindOf(s) for _, k in ipairs(R.KIND_LIST) do if k == s then return k end end; return "prop" end
function R.covers(kind) return kind == "crowd" and R.CROWD_COVERS or kind == "veil" and R.VEIL_COVERS or nil end
-- 隐身：走这么快露多少。0 看不见 / 1 近处看得见 / 2 全场看得见
-- 淡影乘几倍（0 = 看不见）：慢走，6 米处刚看得见、4 米内是一倍，再近到 3 倍的一半；跑动，15 米外一倍，贴身 3 倍
function R.veilX(level, dist)
    if level < 1 then return 0 end
    local X = R.VEIL_X
    local near = X.far + (X.near - X.far) * math.max(0, 1 - dist / R.VEIL_FAR)
    if level > 1 then return near end
    if dist >= R.VEIL_NEAR then return 0 end
    return math.min(1, (R.VEIL_NEAR - dist) / 200.0) * (X.far + (near - X.far) * 0.5)
end
function R.veilLevel(v) return v > R.SHAKE_V and 2 or v > R.VEIL_V and 1 or 0 end
function R.fakes(kind) if kind == "veil" then return 0 end; return kind == "crowd" and R.CROWD or R.DECOYS + R.COVERS end      -- 假的编号到几

-- 物件摆在哪：{ { id, kind, x, y, yaw, cover }, … }（x / y 是离场地中心的偏移，厘米）。摆不下就少摆
-- covers = 几件、都只当遮挡（混入人群用）；不给 = 遮挡加能变的假物件
function R.layout(seed, covers)
    local rnd, t = R.rng(seed), {}
    local function put(kind, cover)
        local r = R.KINDS[kind].r
        for _ = 1, 40 do
            local d, a = R.RADIUS * math.sqrt(rnd()), rnd() * 2 * math.pi
            local x, y, ok = d * math.cos(a), d * math.sin(a), true
            for _, o in ipairs(t) do
                local gap = r + R.KINDS[o.kind].r + R.GAP
                if (o.x - x) ^ 2 + (o.y - y) ^ 2 < gap * gap then ok = false; break end
            end
            if ok then t[#t + 1] = { id = #t + 1, kind = kind, x = x, y = y, yaw = rnd(360) - 1, cover = cover or nil }; return true end
        end
        return false
    end
    if covers then
        local kinds = { R.COVER, 5, R.COVER, 2, 3 }
        for i = 1, covers do put(kinds[(i - 1) % #kinds + 1], true) end
        return t
    end
    for _ = 1, R.COVERS do put(R.COVER, true) end
    for i = 1, R.DECOYS do put((i - 1) % R.FORMS + 1) end
    return t
end

-- 离 (x, y) 最近的空地：半径 r 的人站得下、不碰任何物件。坐标都是离场地中心的偏移
function R.freeSpot(list, x, y, r)
    local function free(px, py)
        for _, o in ipairs(list) do
            local gap = R.KINDS[o.kind].r + r
            if (o.x - px) ^ 2 + (o.y - py) ^ 2 < gap * gap then return false end
        end
        return true
    end
    if free(x, y) then return x, y end
    for d = 30, 600, 30 do
        for k = 0, 11 do
            local a = k * math.pi / 6
            local px, py = x + d * math.cos(a), y + d * math.sin(a)
            if free(px, py) then return px, py end
        end
    end
    return x, y
end

-- 搜寻阶段的铃（从搜寻开始算的秒数）：前一半每 30 秒，之后每 20 秒，最后 60 秒每 10 秒
function R.bells(sec)
    local t, at = {}, 0
    while true do
        local left = sec - at
        at = at + (left <= 60 and 10 or at >= sec / 2 and 20 or 30)
        if at >= sec then break end
        t[#t + 1] = at
    end
    return t
end
function R.bellShift(seed, pid) return R.rng(seed + pid * 977)() * 3.0 end      -- 每人错开 0–3 秒

-- 砍中了什么：me = { x, y, z, yaw }，list = { { key, x, y, z, r, hider } }；没有 = nil。z 都是脚底
function R.strike(me, list)
    local best, bd
    for _, o in ipairs(list) do
        local dx, dy = o.x - me.x, o.y - me.y
        local d = math.sqrt(dx * dx + dy * dy) - o.r
        if d <= R.REACH and math.abs((o.z or me.z) - me.z) <= R.HIGH then
            local off = math.abs((math.deg(math.atan(dy, dx)) - me.yaw + 180) % 360 - 180)
            if (off <= R.ARC or d <= R.CLOSE) then
                local v = math.max(0, d) + off * 0.8      -- 又近又正的优先
                if not bd or v < bd then best, bd = o, v end
            end
        end
    end
    if best and not best.hider then      -- 砍到假的，可有人正叠在它上面 = 砍中人
        for _, o in ipairs(list) do
            if o.hider and (o.x - best.x) ^ 2 + (o.y - best.y) ^ 2 <= R.OVERLAP ^ 2 then return o end
        end
    end
    return best
end

-- 方向：从 (x, y)、镜头朝 yaw 看 (tx, ty)，返回 1–8（前、右前、右、右后、后、左后、左、左前）
function R.side(x, y, yaw, tx, ty)
    local a = (math.deg(math.atan(ty - y, tx - x)) - yaw) % 360
    return math.floor((a + 22.5) / 45) % 8 + 1
end
R.SIDES = { { "前方", "AHEAD" }, { "右前方", "FRONT RIGHT" }, { "右侧", "RIGHT" }, { "右后方", "BACK RIGHT" }, { "后方", "BEHIND" }, { "左后方", "BACK LEFT" }, { "左侧", "LEFT" }, { "左前方", "FRONT LEFT" } }

-- 碎了哪些 ↔ 十六进制串（每 4 个编号一位）
function R.packSet(set, n)
    local t = {}
    for i = 1, n, 4 do
        local v = 0
        for k = 0, 3 do if set[i + k] then v = v + 2 ^ k end end
        t[#t + 1] = string.format("%x", math.floor(v))
    end
    return (table.concat(t):gsub("0+$", ""))
end
function R.unpackSet(s)
    local set = {}
    for i = 1, #s do
        local v = tonumber(s:sub(i, i), 16) or 0
        for k = 0, 3 do if math.floor(v / 2 ^ k) % 2 == 1 then set[(i - 1) * 4 + k + 1] = true end end
    end
    return set
end
-- 名次：分高的在前；同分按编号
function R.ranking(men)
    local t = {}
    for pid, m in pairs(men) do t[#t + 1] = { pid = pid, score = m.score or 0, role = m.role } end
    table.sort(t, function(a, b) if a.score ~= b.score then return a.score > b.score end; return a.pid < b.pid end)
    for i, x in ipairs(t) do x.rank = i > 1 and t[i - 1].score == x.score and t[i - 1].rank or i end
    return t
end
return R
end
