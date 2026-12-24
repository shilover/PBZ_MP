-- pbz_royale_teams.lua —— 庞镇生存的「合作 / 对抗」两种模式（2026-11-29 用户第 7 条：
--   "游戏分合作和对抗 2 种模式，对抗可以分组，合作就相当于都在一组里"）
--
-- 规则（11-29 用户拍板，docs/ROYALE_HANDOVER.md 末尾）：
--   · 房主在"玩法设置"里选，默认对抗；存本机 mp.txt.royale-mode（coop=0/1），开局（F1）那一刻定下这局用哪种。
--   · 对抗：沿用多人房的分队（各自为战 / 两队 / 三队 + 房间成员里改队）。同队互相打不到（多人模块按队定阵营）、
--     同队不缴获局内背包。分了队时只剩一队还有人在场 → 每台机器各自提示"X 队获胜"，剩下的人照样能继续打 Boss / 通关，
--     全员出局 / 通关才收场（和以前"最后一人继续"一致）。各自为战不判胜负（和以前一样）。
--   · 合作：所有人一队（多人模块 teamMode "all"：RULE.teams = 1、每人 teamOf = 1），互相打不到、没有 PvP 缴获。
--     被怪 / Boss 打倒不马上出局：倒地（多人模块 downHold，RULE.my = 1、关输入），BLEED_SEC 秒内有活着的队友
--     站到身边 REVIVE_R 厘米内累计 REVIVE_SEC 秒就救起（回 REVIVE_HP 的血）；没人救 / 队友都倒了或出局 → 出局观战。
--     救不救由倒地的人自己的机器判（自己位置 + 队友位置，都是多人模块已经同步的），不加新消息。
--   · 掉落照旧：谁打死 / 最后一击谁拿，不共享。
--
-- 同步：模式经多人模块现有的 mpx=（RULE.teams）/ mpt=（各人队号）给到客机；客机按"分队开着且所有参赛者都在 1 队"认出合作
-- （两队局开局时两队都必须有人，所以不会误认）。房主本机另有 RULE.teamAll。
--
-- 日志关键字：「庞镇（合作）」「庞镇（对抗）」「庞镇模式」。
return function(env)
local mp = env.mp or {}
local out = env.out or function() end
local T = env.T or function(zh) return zh end
local now = env.now or os.clock
local notice = env.notice or function() end
local IO = env.io or io

local TM = {
    coop = false,          -- 房主的设置（下一局用）；这局实际是什么看 TM.isCoop()
    REVIVE = true,         -- 合作倒地可救（false = 合作也是倒下直接出局）
    REVIVE_R = 300.0,      -- 救人距离（厘米，水平）
    REVIVE_DZ = 400.0,     -- 高度差上限
    REVIVE_SEC = 4.0,      -- 站在旁边累计几秒救起
    BLEED_SEC = 60.0,      -- 倒地多久没人救就出局
    REVIVE_HP = 0.5,       -- 救起回多少血（最大血量的比例）
    NO_RESCUER_GRACE = 3.0,-- 没有能救我的队友（都倒了 / 出局）多久后直接出局
    TEAMS_LIST = { 0, 1, 3 },     -- 多人模块 MP.TEAMS：0 各自为战 / 1 两队 / 3 三队
    down = nil,            -- 我倒地等救：{ at, last, prog, killer, noneSince }
    winMid = nil,          -- 这局已经提示过胜队（局号）
    seenMid = nil,         -- 这局开打提示过模式（局号）
}

local function rule() return mp.rule or {} end
local function myPid() return (mp.myPid and mp.myPid()) or 0 end
local function isHost() return mp.isHost and mp.isHost() == true end
local function nameOf(pid) return (mp.nameOf and mp.nameOf(pid)) or (tostring(pid) .. "号") end
local function outPids() return (env.outPids and env.outPids()) or {} end
local function participant(pid)
    if mp.isParticipant then return mp.isParticipant(pid) == true end
    return rule().parts and rule().parts[pid] == true
end
local function teamCount(t)
    t = tonumber(t)
    if t == 1 then return 2 elseif t == 3 then return 3 end
    return 0
end
local function partIds()
    local ids = {}
    for pid in pairs(rule().parts or {}) do ids[#ids + 1] = pid end
    table.sort(ids)
    return ids
end
local function present(pid)
    if pid == myPid() then return true end
    if not mp.roster then return true end
    for _, row in ipairs(mp.roster() or {}) do if tonumber(row.pid) == pid then return true end end
    return false
end
local function pstOf(pid)
    if pid == myPid() then return tonumber(rule().my) or 0 end
    return mp.pstOf and mp.pstOf(pid) or nil
end

-- ---------------------------------------------------------------- 设置（房主）
function TM.load()
    if not env.file then return end
    local okf, f = pcall(IO.open, env.file, "r")
    if not okf or not f then return end
    local text = f:read("*a") or ""
    f:close()
    local v = text:match("coop=(%d)")
    TM.coop = v == "1"
end
function TM.save()
    if not env.file then return false end
    local okf, f = pcall(IO.open, env.file, "w")
    if not okf or not f then out("!! 庞镇模式：存不了 %s", tostring(env.file)); return false end
    f:write("coop=" .. (TM.coop and "1" or "0") .. "\n")
    f:close()
    return true
end
function TM.setCoop(on)
    TM.coop = on == true
    TM.save()
    out("庞镇模式：房主设置改为%s", TM.coop and "合作" or "对抗")
    if env.onCoopSet then pcall(env.onCoopSet, TM.coop) end      -- 12-03：切到合作默认无限时长（pbz_royale ROY.onCoopSet）
end
-- 多人模块开局（房主 F1）时问：合作 = "all"（全员一队）；对抗 = nil（按房间的分队设置）
function TM.teamMode() return TM.coop and "all" or nil end

-- ---------------------------------------------------------------- 这局是什么模式（所有机器）
function TM.teamOf(pid)
    local r = rule()
    if teamCount(r.teams) == 0 or type(r.teamOf) ~= "table" then return nil end
    return tonumber(r.teamOf[pid])
end
function TM.isCoop()
    local r = rule()
    if r.mode ~= "royale" then return false end
    if r.teamAll == true then return true end
    if teamCount(r.teams) == 0 or type(r.teamOf) ~= "table" then return false end
    local any = false
    for pid in pairs(r.parts or {}) do
        local tm = tonumber(r.teamOf[pid])
        if tm ~= nil then
            if tm ~= 1 then return false end
            any = true
        end
    end
    return any
end
function TM.sameTeam(a, b)
    a, b = tonumber(a), tonumber(b)
    if not a or not b or a == b then return false end
    if TM.isCoop() then return true end
    local ta, tb = TM.teamOf(a), TM.teamOf(b)
    return ta ~= nil and ta == tb
end
function TM.describe()
    if TM.isCoop() then return T("合作（全员一队）", "CO-OP (ONE TEAM)") end
    local k = teamCount(rule().teams)
    if k == 3 then return T("对抗 · 三队", "VERSUS · 3 TEAMS")
    elseif k == 2 then return T("对抗 · 两队", "VERSUS · 2 TEAMS") end
    return T("对抗 · 各自为战", "VERSUS · FREE FOR ALL")
end

-- ---------------------------------------------------------------- 合作：倒地 / 救人
local function rescuers()
    local list, me = {}, myPid()
    local o = outPids()
    for _, pid in ipairs(partIds()) do
        if pid ~= me and participant(pid) and not o[pid] and TM.sameTeam(me, pid) and present(pid) then
            local st = pstOf(pid)
            if st ~= 1 and st ~= 2 then list[#list + 1] = pid end
        end
    end
    return list
end
TM.rescuers = rescuers
local function near(a, b)
    if not (a and b) then return false end
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return dx * dx + dy * dy <= TM.REVIVE_R * TM.REVIVE_R and math.abs(dz) <= TM.REVIVE_DZ
end
local function pos(pid) return mp.position and mp.position(pid) or nil end

-- 多人模块：我要出局了（命用完）。返回 true = 先倒地等救（多人模块保持 RULE.my = 1，之后由这里 reviveSelf / downOut）
function TM.downHold(killer)
    if not TM.REVIVE or not TM.isCoop() then return false end
    if env.isOut and env.isOut() then return false end
    if not (mp.reviveSelf and mp.downOut) then return false end
    local rs = rescuers()
    if #rs == 0 then
        out("庞镇（合作）：倒下了，没有能救的队友，直接出局")
        return false
    end
    local tn = now()
    TM.down = { at = tn, last = tn, prog = 0.0, killer = killer, noneSince = nil }
    notice(T("你倒下了", "YOU ARE DOWN"),
           string.format(T("%d 秒内队友站到身边 %d 秒可救起", "A TEAMMATE CAN REVIVE YOU WITHIN %d S (STAND CLOSE %d S)"),
                         math.floor(TM.BLEED_SEC), math.floor(TM.REVIVE_SEC)), 4.0)
    out("庞镇（合作）：我倒地等救（凶手 %s，能救的队友 %s）", tostring(killer), table.concat(rs, ","))
    return true
end

local function giveUp(why)
    local killer = TM.down and TM.down.killer
    TM.down = nil
    -- 11-30：庞镇倒下不出局（10 秒后随机铃铛复活）：没人救就交给庞镇的复活；没接这个口子的才照旧出局
    if env.bleedOut then
        out("庞镇（合作）：没人救（%s），走复活", why)
        return env.bleedOut(why, killer)
    end
    out("庞镇（合作）：倒地出局（%s）", why)
    if mp.downOut then mp.downOut(why) end
end

function TM.downStep(tn)
    local d = TM.down
    if not d then return end
    if (env.isOut and env.isOut()) or tonumber(rule().my) ~= 1 then
        TM.down = nil      -- 时间到出局 / 投降 / 别处已经站起来了
        return
    end
    local dt = math.max(0, math.min(1.0, tn - (d.last or tn)))
    d.last = tn
    if tn - d.at >= TM.BLEED_SEC then return giveUp(string.format("倒地 %d 秒没人救", math.floor(TM.BLEED_SEC))) end
    local rs = rescuers()
    if #rs == 0 then
        d.noneSince = d.noneSince or tn
        if tn - d.noneSince >= TM.NO_RESCUER_GRACE then return giveUp("队友都倒下 / 出局了") end
    else
        d.noneSince = nil
    end
    local me = pos(myPid())
    local by = nil
    for _, pid in ipairs(rs) do
        if near(me, pos(pid)) then by = pid; break end
    end
    if by then
        d.prog = d.prog + dt
        d.by = by
    else
        d.prog = math.max(0, d.prog - dt * 0.5)
    end
    if d.prog >= TM.REVIVE_SEC then
        TM.down = nil
        local ok = mp.reviveSelf and mp.reviveSelf(TM.REVIVE_HP, "队友救起")
        out("庞镇（合作）：被 %s 救起%s（倒地 %.1f 秒）", nameOf(by), ok and "" or "（!! 多人模块没接受）", tn - d.at)
        notice(T("被救起了", "REVIVED"), string.format(T("%s 把你救起", "%s REVIVED YOU"), nameOf(by)), 2.5)
    end
end

-- ---------------------------------------------------------------- 对抗分队：只剩一队提示获胜（不收场）
-- 一队"被淘汰" = 这队参赛者都出局了（通关离场不算被淘汰）或不在房间里
function TM.aliveTeams()
    local r = rule()
    local k = teamCount(r.teams)
    if k == 0 or TM.isCoop() then return nil end
    local o = outPids()
    local started, alive = {}, {}
    for _, pid in ipairs(partIds()) do
        local tm = TM.teamOf(pid) or 1
        started[tm] = true
        local why = o[pid]
        if why == "clear" or (not why and present(pid)) then alive[tm] = true end
    end
    local ns, list = 0, {}
    for _ in pairs(started) do ns = ns + 1 end
    for tm in pairs(alive) do list[#list + 1] = tm end
    table.sort(list)
    return list, ns
end
function TM.winStep(tn)
    local r = rule()
    if r.st ~= "fight" or TM.winMid == r.mid then return end
    local list, ns = TM.aliveTeams()
    if not list or ns < 2 or #list ~= 1 then return end
    TM.winMid = r.mid
    local win = list[1]
    local mine = TM.teamOf(myPid())
    -- 12-01 文案：获胜按时间到的分数定，这里只提示别的队都走了
    local sub = (participant(myPid()) and mine == win) and T("其他队都弃权 / 离开了；时间到按分数定获胜者", "OTHER TEAMS LEFT; TOP SCORE AT TIME-UP WINS")
                or T("时间到按分数定获胜者", "TOP SCORE AT TIME-UP WINS")
    notice(string.format(T("只剩 %d 队在场", "ONLY TEAM %d LEFT"), win), sub, 6.0)
    out("庞镇（对抗）：只剩 %d 队，宣布获胜（对局继续，全员出局 / 通关才收场）", win)
end

-- ---------------------------------------------------------------- 每步 / 界面
function TM.reset()
    TM.down, TM.winMid, TM.seenMid = nil, nil, nil
end
function TM.step(tn)
    local r = rule()
    if r.mode ~= "royale" then return end
    if r.st == "fight" and TM.seenMid ~= r.mid then
        TM.seenMid = r.mid
        local mine = TM.teamOf(myPid())
        out("庞镇模式：这局是%s%s", TM.describe(), (mine and not TM.isCoop()) and string.format("（我在 %d 队）", mine) or "")
    end
    TM.downStep(tn)
    TM.winStep(tn)
end

local COL_RED = { R = 255, G = 96, B = 96, A = 255 }
local COL_GREEN = { R = 110, G = 230, B = 140, A = 255 }
function TM.hudRows(tn)
    local rows = {}
    local d = TM.down
    if d then
        local left = math.max(0, TM.BLEED_SEC - (tn - d.at))
        local pct = math.floor(math.min(1, d.prog / TM.REVIVE_SEC) * 100)
        rows[#rows + 1] = { c = string.format(T("倒地 · 队友站到身边可救起 · 救起 %d%% · %d 秒后改为铃铛复活", "DOWN · TEAMMATE NEARBY REVIVES · %d%% · BELL RESPAWN IN %d S"), pct, math.ceil(left)),
                            col = COL_RED, size = 0.8, center = true, nolog = true }
        return rows
    end
    if not TM.isCoop() or (env.isOut and env.isOut()) or not participant(myPid()) or tonumber(rule().my) ~= 0 then return rows end
    local me = pos(myPid())
    local o = outPids()
    for _, pid in ipairs(partIds()) do
        if pid ~= myPid() and not o[pid] and pstOf(pid) == 1 then
            local p = pos(pid)
            local txt
            if me and p and near(me, p) then
                txt = string.format(T("正在救 %s，别走开", "REVIVING %s - STAY CLOSE"), nameOf(pid))
            elseif me and p then
                local m = math.sqrt((me.X - p.X) ^ 2 + (me.Y - p.Y) ^ 2) / 100.0
                txt = string.format(T("%s 倒地 · %d 米 · 站到身边救起", "%s IS DOWN · %d M · STAND CLOSE TO REVIVE"), nameOf(pid), math.floor(m + 0.5))
            else
                txt = string.format(T("%s 倒地 · 站到身边救起", "%s IS DOWN · STAND CLOSE TO REVIVE"), nameOf(pid))
            end
            rows[#rows + 1] = { c = txt, col = COL_GREEN, size = 0.75, center = true, nolog = true }
        end
    end
    return rows
end

-- 房主"玩法设置"页（pbz_multi 只给房主列扩展玩法的设置）：模式 / 对抗时的分队
function TM.panel(items, T_, idle)
    T_ = T_ or T
    local act = function(fn) return idle and fn or nil end
    items[#items + 1] = { label = string.format(T_("合作 / 对抗：< %s >", "CO-OP / VERSUS: < %s >"), TM.coop and T_("合作", "CO-OP") or T_("对抗", "VERSUS")),
                          act = act(function() TM.setCoop(not TM.coop) end) }
    if TM.coop then
        items[#items + 1] = { label = T_("合作：所有人一队，互相打不到", "CO-OP: EVERYONE ON ONE TEAM, NO FRIENDLY FIRE") }
        items[#items + 1] = { label = string.format(T_("倒地 %d 秒内队友站到身边 %d 秒救起，没人救就铃铛复活", "DOWNED: WITHIN %d S A TEAMMATE CLOSE FOR %d S REVIVES; ELSE BELL RESPAWN"),
                                                    math.floor(TM.BLEED_SEC), math.floor(TM.REVIVE_SEC)) }
        if not idle then return end
        return
    end
    local cfg = mp.cfg and mp.cfg() or {}
    local k = teamCount(cfg.teams)
    local name = (k == 3 and T_("三队", "THREE TEAMS")) or (k == 2 and T_("两队", "TWO TEAMS")) or T_("各自为战", "FREE FOR ALL")
    items[#items + 1] = { label = string.format(T_("分队：< %s >", "TEAMS: < %s >"), name),
                          act = act(function() if mp.stepCfg then mp.stepCfg("teams", TM.TEAMS_LIST) end end) }
    if k > 0 then
        items[#items + 1] = { label = T_("同队打不到；时间到按个人分数定获胜者", "NO FRIENDLY FIRE; TOP PERSONAL SCORE AT TIME-UP WINS") }
    end
end

TM.load()
return TM
end
