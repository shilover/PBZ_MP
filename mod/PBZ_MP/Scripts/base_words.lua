-- base_words.lua —— 别的玩家自己起的名字：政治敏感的地区 / 人名、侮辱性词汇换成 *（12-24 用户）。全局 WORDS
-- 经过大厅服务器的（房间列表、排行榜、自定义关卡）服务器已经换过，词库在服务器上改；这里自带一份固定的，挡局域网 / 直连时玩家之间直接传的昵称。
-- 算法和 exts/ranked/server/pbz-words.mjs 一样，改要一起改；词表 base_words_data.lua 只有哈希（tools/gen_words.py 生成）
-- 只在显示的地方换：原名还要拿去比对"是不是同一个人"、拉黑、交成绩。
return function(P)
local out = P.out or function() end
WORDS = { set = {}, lens = {}, cache = {}, n = 0 }
local LEET = { ["0"] = "o", ["1"] = "i", ["3"] = "e", ["4"] = "a", ["5"] = "s", ["7"] = "t", ["@"] = "a", ["$"] = "s", ["!"] = "i" }
local function hash(s)
    local h = 2166136261
    for i = 1, #s do h = ((h ~ s:byte(i)) * 16777619) & 0xFFFFFFFF end
    return string.format("%08x", h)
end
function WORDS.load(text)
    WORDS.set, WORDS.lens, WORDS.cache = {}, {}, {}
    local seen, n = {}, 0
    for k in tostring(text or ""):gmatch("%S+") do
        local kind, len = k:match("^([sw])(%d+):%x+$")
        if kind then
            WORDS.set[k] = true; n = n + 1
            len = math.tointeger(tonumber(len))
            if kind == "s" and not seen[len] then seen[len] = true; WORDS.lens[#WORDS.lens + 1] = len end
        end
    end
    return n
end
local function norm(n, leet)
    if n >= 0xFF01 and n <= 0xFF5E then n = n - 0xFEE0 end
    if n >= 65 and n <= 90 then n = n + 32 end
    if n < 0x80 then
        local x = string.char(n)
        if leet and LEET[x] then return LEET[x] end
        return x:find("^[a-z0-9]$") and x or nil
    end
    if n == 0xB7 or n >= 0x2000 and n <= 0x2BFF or n >= 0x3000 and n <= 0x303F or n >= 0xFE00 and n <= 0xFE0F then return nil end
    return utf8.char(n)
end
local function letter(x) return x:find("^[a-z]$") ~= nil end
local function work(s)
    local cs = {}
    for _, c in utf8.codes(s) do cs[#cs + 1] = c end
    local hit, any = {}, false
    for pass = 1, 2 do
        local leet, ch, at = pass == 2, {}, {}
        for i, c in ipairs(cs) do local x = norm(c, leet); if x then ch[#ch + 1], at[#at + 1] = x, i end end
        local function mark(a, b) for i = at[a], at[b] do hit[i] = true end; any = true end
        for _, n in ipairs(WORDS.lens) do
            for i = 1, #ch - n + 1 do
                if WORDS.set["s" .. n .. ":" .. hash(table.concat(ch, "", i, i + n - 1))] then mark(i, i + n - 1) end
            end
        end
        local function word(a, b)
            local n = b - a + 1
            if n >= (leet and 3 or 2) and WORDS.set["w" .. n .. ":" .. hash(table.concat(ch, "", a, b))] then mark(a, b) end
        end
        local a, all = 1, #ch > 0
        while a <= #ch do
            if not letter(ch[a]) then all = false; a = a + 1
            else
                local b = a
                while b < #ch and letter(ch[b + 1]) and at[b + 1] == at[b] + 1 do b = b + 1 end
                word(a, b)
                a = b + 1
            end
        end
        if all then word(1, #ch) end
    end
    if not any then return s end
    local t = {}
    for i, c in ipairs(cs) do t[i] = hit[i] and "*" or utf8.char(c) end
    return table.concat(t)
end
function WORDS.mask(s)
    if type(s) ~= "string" or s == "" then return s end
    local r = WORDS.cache[s]
    if r then return r end
    local ok, v = pcall(work, s)      -- 不是合法的 UTF-8：原样
    r = ok and v or s
    if WORDS.n >= 1000 then WORDS.cache, WORDS.n = {}, 0 end
    WORDS.cache[s], WORDS.n = r, WORDS.n + 1
    return r
end
-- 联机程序的状态（lobby.txt）里带别人名字的几项，只换名字那一段（房间号 / 地址 / 标识不能碰）。面板读到新的一份时调
function WORDS.lobby(lb)
    if type(lb) ~= "table" then return end
    local m = WORDS.mask
    if lb.peername then lb.peername = m(lb.peername) end
    if lb.err then lb.err = m(lb.err) end
    local function each(key, count, pat)      -- pat 分成 前 / 名字 / 后 三段
        for i = 1, math.min(tonumber(lb[count]) or 0, 60) do
            local v = lb[key .. i]
            local a, nm, z = (v or ""):match(pat)
            if a and a ~= "recent|" and a ~= "clip|" then lb[key .. i] = a .. m(nm) .. (z or "") end      -- 最近连接 / 剪贴板那两种是地址
        end
    end
    each("t", "n", "^(%w+|)([^|]*)(|.*)$")
    each("h", "hn", "^([^|]*|[^|]*|[^|]*|)([^|]*)(|.*)$")
    each("f", "fn", "^([^|]*|)([^|]*)(|.*)$")
    each("op", "opn", "^([^|]*|[^|]*|[^|]*|)(.*)$")
    each("bl", "bln", "^([^|]*|[^|]*|)(.*)$")
end
local okD, data = pcall(P.data)
out("名字屏蔽词：%d 条", okD and WORDS.load(data) or 0)
end
