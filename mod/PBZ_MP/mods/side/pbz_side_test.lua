-- pbz_side_test.lua —— 横版的开发测试入口：net/side_test_on.txt 在才有（启动时看一次）。
-- 每秒读一次 net/side_cmd.txt，内容变了就执行一次，一行一条：enter / start / stop / restart / fix on|off / dist <厘米> / width <半宽厘米> /
-- turn / boss <蓝图名> / play <关卡> / scene <场景> / pick up|down（bot 走哪条岔路）/ doors on|off（进不进小岔路）/ stay on|off（过关后停不停）/ kill <秒>（怪活过几秒就放倒，0 = 关）/ hurt（自己倒下一次） / level <等级> / bot on|off / leave / run（跑一遍 net/side_run.lua，改了不用重启游戏）。结果看日志。
-- bot：自己走向最近的怪、近了按轻攻击；没怪就往右走（按键走输入子系统，和真人按键同一条路）
return function(o)
local SD, TT, C, G, out, dir, clock = o.SD, o.TT, o.CAM, o.G, o.out, o.dir, o.clock or os.clock
local X = { REACH = 260.0, last = "", bot = false }
local IA = "/PBZInput/InputActions/IA_AttackL_Press.IA_AttackL_Press"
local function read()
    local f = io.open(dir .. "/side_cmd.txt", "r")
    if not f then return nil end
    local s = f:read("*a") or ""
    f:close()
    return s
end
local CMD = {
    enter = function() return TT.enter() end, start = function() return SD.start() end, stop = function() SD.stop("测试命令"); return true end,
    restart = function() return SD.restart() end, fix = function(a) SD.fix = a ~= "off"; return SD.fix end,
    dist = function(a) C.DIST = tonumber(a) or C.DIST; return C.DIST end, width = function(a) SD.half = tonumber(a) or SD.half; return SD.half end,
    turn = function() SD.turnLane(); return SD.laneYaw end, boss = function(a) SD.bossId = a; return a end,
    level = function(a) TT.level = tonumber(a) or TT.level; return TT.level end, bot = function(a) X.bot = a == "on"; return X.bot end,
    leave = function() return TT.leave() end, play = function(a) return SD.play(a ~= "" and a or "xigu") end, scene = function(a) return SD.jump(a) end,
    pick = function(a) X.pick = a; return a end, kill = function(a) X.killSec = tonumber(a) or 0; return X.killSec end,
    doors = function(a) X.doors = a ~= "off"; return X.doors end, stay = function(a) X.stay = a ~= "off"; return X.stay end,
    letters = function(a) X.letters = a == "on"; return X.letters end, secret = function(a) X.secret = a == "on"; return X.secret end,      -- bot 捡不捡英雄帖 / 进不进暗路
    page = function(a) return o.UIS.open(a == "list" and SD.MAP.listPage or o.mapPage, "测试") end, sel = function(a) SD.MAP.sel = a; return a end, shut = function() return o.UIS.hide("测试") end,
    level2 = function(a) return SD.CO.setLevel(a) end, f1 = function() return SD.CO.onF1() end,
    open = function(a) SD.P.D.open[a] = true; return a end, let = function(a) local t = SD.P.D.tour; t.letters = {}; for i, k in ipairs({ "xigu", "fuji", "town", "houjie", "zhulin" }) do if i <= tonumber(a) then t.letters[k] = true end end return a end,
    hurt = function() return G.attrModSet(G.getP1(), "Health", 1) end,
    run = function()
        local f = io.open(dir .. "/side_run.lua", "r")
        if not f then return false, "没有 side_run.lua" end
        local src = f:read("*a"); f:close()
        local fn, e = load(src, "@side_run", "t", setmetatable({ X = X, SD = SD, TT = TT, C = C, G = G, out = out, dir = dir }, { __index = _G }))
        if not fn then return false, e end
        return fn()
    end,
}
function X.step()
    local s = read()
    if not s or s == X.last then return end
    X.last = s
    for line in s:gmatch("[^\r\n]+") do
        local c, a = line:match("^(%a+)%s*(%S*)")
        local fn = c and CMD[c]
        if fn then
            local ok, r, why = pcall(fn, a)
            out("%s横版测试命令：%s → %s%s", ok and "" or "!! ", line, tostring(r), why and ("，" .. tostring(why)) or "")
        end
    end
end
local function press()
    if not G.valid(X.act) then X.act = StaticFindObject(IA) end
    if not G.valid(X.sub) then
        local lp = G.getP1PC().Player
        for _, s in pairs(FindAllOf("EnhancedInputLocalPlayerSubsystem") or {}) do
            if G.valid(s) and G.valid(lp) and s:GetOuter():GetAddress() == lp:GetAddress() then X.sub = s end
        end
    end
    if G.valid(X.sub) and G.valid(X.act) then X.sub:InjectInputVectorForAction(X.act, { X = 1.0, Y = 0.0, Z = 0.0 }, {}, {}) end
end
function X.botFrame(p1, l, mobs, S)
    if X.killSec and X.killSec > 0 then
        for _, m in ipairs(SD.net and (SD.net.host() and SD.net.live() or {}) or TT.live) do if m.leveled and clock() - math.max(m.at, m.felled or 0) > (m.felled and 4.0 or X.killSec) and G.valid(m.a) then m.felled = clock(); G.attrModSet(m.a, "Health", 1) end end
    end
    if not X.bot then return end
    local L = S.L
    local best, bd
    for _, m in ipairs(mobs) do local d = (m.X - l.X) ^ 2 + (m.Y - l.Y) ^ 2; if not bd or d < bd then best, bd = m, d end end
    local dx, dy
    if best then dx, dy = best.X - l.X, best.Y - l.Y
    elseif SD.net and SD.net.left() == 0 or not SD.net and #TT.live + #TT.queue == 0 then
        local s, t = C.toLane(L, l)
        local to, deep = s + 300.0, ((S.exit and #S.sc.next > 1) or (S.done and S.world and #S.world > 1)) and (X.pick == "down" and -120.0 or 120.0) or 0.0
        if deep ~= 0.0 and (t < 0) ~= (deep < 0) or math.abs(deep) - math.abs(t) > 60.0 then to = math.min(to, L.len - SD.EXIT - 60.0) end      -- 选岔路：先挪到那一侧再往外走
        if S.done and X.stay ~= false then return end      -- 过关后停住（stay off = 接着走去下一大关）
        local c = S.chest
        if c and not c.open and s > c.s - 400.0 then to, deep = c.s, c.t      -- 开宝箱
        elseif X.letters and S.sc.letter and not S.done and not ((SD.net and SD.net.tour or SD.P.D.tour).letters[S.lv.id]) and s > S.sc.letter[1] - 500.0 then      -- 找英雄帖
            local q = S.sc.letter
            to, deep = q[1], q[2] * (math.abs(s - q[1]) < 60.0 and 600.0 or 150.0)
        elseif X.doors ~= false and not S.done then
            for i, d in ipairs(S.sc.doors or {}) do
                if (not d.secret or X.secret) and not S.used[S.sc.id .. "." .. i] and s > d.s - 500.0 then to, deep = d.s, d.side * (math.abs(s - d.s) < 60.0 and 600.0 or 150.0) end      -- 进小岔路
            end
        end
        local x, y = C.toWorld(L, to, deep)
        dx, dy = x - l.X, y - l.Y
    else return end
    local d = math.max(1.0, math.sqrt(dx * dx + dy * dy))
    p1:AddMovementInput({ X = dx / d, Y = dy / d, Z = 0.0 }, 1.0, false)
    if best and d < X.REACH and clock() % 0.5 < 0.08 then press() end
end
return X
end
