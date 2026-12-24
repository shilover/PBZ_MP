-- base_hudfold.lua —— 靠右的屏幕文字不超过屏幕宽的 1/5（12-24 用户）；中间的一句话不超过一半，免得横穿屏幕、盖住右边那一列。
-- 字宽按用户 1920 宽的截图量的（单位 = 字号）：大写 0.61、小写 / 数字 0.5、空格 0.25、中文和 "·" 1.0。屏幕文字按 1920 宽的画布摆，1/5 = 384，减掉右边距 28。
return function(PX)
    local SIDE, LIST, MID, SHRINK, MIN = 1920 / 5 - 28, 1920 / 4 - 28, 960, 1.12, 0.6
    local MAX = SIDE      -- 正在排的这一行的上限
    local F = {}
    local function em(s)
        local w = 0
        for _, c in utf8.codes(s, true) do
            if c == 0x20 then w = w + 0.25
            elseif c == 0x57 or c == 0x4D then w = w + 0.8
            elseif c >= 0x41 and c <= 0x5A then w = w + 0.61
            elseif c == 0xB7 or c >= 0x2E80 then w = w + 1.0
            elseif c < 0x80 and string.char(c):find("[%.,:;'!|()/%-]") then w = w + 0.35
            else w = w + 0.5 end
        end
        return w
    end
    function F.width(s, size) return em(s) * PX * size * 4 / 3 end      -- 字号是 1/72 英寸，画布是 1/96
    local function split(s, sep)      -- 按分隔拆开，分隔本身扔掉
        local t, at = {}, 1
        while true do
            local a, b = s:find(sep, at)
            if not a then break end
            if a > at then t[#t + 1] = s:sub(at, a - 1) end
            at = b + 1
        end
        if at <= #s then t[#t + 1] = s:sub(at) end
        return t
    end
    local function pack(parts, glue, size, out, deeper)      -- 能放一行的尽量放一行
        local line
        local function flush() if line then out[#out + 1] = line; line = nil end end
        for _, p in ipairs(parts) do
            local joined = line and line .. glue .. p or p
            if F.width(joined, size) <= MAX then line = joined
            else
                flush()
                local w = F.width(p, size)
                if w <= MAX then line = p
                elseif w <= MAX * SHRINK or not deeper then out[#out + 1] = p      -- 超一点点 / 断不开：单独一行，缩小
                else deeper(p) end
            end
        end
        flush()
    end
    function F.lines(s, size)
        if F.width(s, size) <= MAX then return { s } end
        local out = {}
        local function words(x) pack(split(x, " +"), " ", size, out) end
        local function soft(x)      -- 逗号后面、括号前面断；标点留在行尾
            local y = x:gsub("，", "，\1"):gsub("、", "、\1"):gsub(", ", ",\1"):gsub("（", "\1（"):gsub(" %(", "\1(")
            pack(split(y, "\1"), "", size, out, words)
        end
        local function clause(x) pack(split((x:gsub("；", "；\1"):gsub("; ", ";\1")), "\1"), "", size, out, soft) end      -- 先按分号断
        local dots = {}
        for _, p in ipairs(split(s, " +· +")) do for _, q in ipairs(split(p, "   *")) do dots[#dots + 1] = q end end
        if #dots == 1 and F.width(s, size) <= MAX * SHRINK then return { s } end
        pack(dots, " · ", size, out, clause)
        return out
    end
    -- 右下角的玩家列表（12-24 用户："这个一人一行不能折叠吧"）：不换行、不缩字号，超过屏幕 1/4 才截短名字；"（你）"这类括号和后面的状态 / 分数留着
    function F.one(s, size)
        if F.width(s, size) <= MAX then return s, size end
        local head, tail = s:match("^(.-)( ?%([^()]*%)  .*)$")
        if not head then head, tail = s:match("^(.-)(（[^（）]*）  .*)$") end
        if not head then head, tail = s:match("^(.-)(  .*)$") end
        if not head then head, tail = s, "" end
        while #head > 0 and F.width(head .. "…" .. tail, size) > MAX do
            head = head:sub(1, (utf8.offset(head, -1) or 1) - 1)
        end
        return head .. "…" .. tail, size
    end
    local cache, n = {}, 0
    local function lines(s, size, max, single)
        MAX = max
        local k = (single and "1|" or "") .. max .. "|" .. size .. "|" .. s
        local r = cache[k]
        if not r then
            if n > 300 then cache, n = {}, 0 end
            r = {}
            if single then r[1] = { F.one(s, size) }
            else for i, l in ipairs(F.lines(s, size)) do
                r[i] = { l, math.max(MIN * size, size * math.min(1, MAX / math.max(1, F.width(l, size)))) }
            end end
            cache[k] = r; n = n + 1
        end
        return r
    end
    local function fold(rows)
        local out
        for i, r in ipairs(rows) do
            local L
            if r.side or r.corner or r.c then
                local s, size = r.c or ((r.l or "") .. " " .. (r.v or "")), r.size or 1.0
                L = lines(s, size, r.corner and LIST or r.side and SIDE or MID, r.corner)
                if #L == 1 and L[1][2] == size and L[1][1] == s then L = nil end
            end
            if L and not out then out = {}; for j = 1, i - 1 do out[j] = rows[j] end end
            if L then
                for _, l in ipairs(L) do
                    local c = {}
                    for k, v in pairs(r) do c[k] = v end
                    c.c, c.l, c.v, c.size = l[1], nil, nil, l[2]
                    out[#out + 1] = c
                end
            elseif out then out[#out + 1] = r end
        end
        return out or rows
    end
    return setmetatable(F, { __call = function(_, rows) return fold(rows) end })
end
