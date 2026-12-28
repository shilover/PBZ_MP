-- pbz_royale_dev.lua —— 从 pbz_royale.lua 原样搬出来的一段：记坐标 / 开发预览（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ctx, mp, BOX__, out, T, now, G, getP1 = P__.ctx, P__.mp, P__.BOX__, P__.out, P__.T, P__.now, P__.G, P__.getP1
local valid, DATA, TIER, ROY, RUN_SEC, CHALLENGE_SEC, FINAL_SEC, myPid = P__.valid, P__.DATA, P__.TIER, P__.ROY, P__.RUN_SEC, P__.CHALLENGE_SEC, P__.FINAL_SEC, P__.myPid
local myMap, rule, fmt, findAll, heavyOk, idOk, KIT, rel = P__.myMap, P__.rule, P__.fmt, P__.findAll, P__.heavyOk, P__.idOk, P__.KIT, P__.rel
local hostPid, haveTiers, playing, livingParticipant, participantIds, memberIds, spawnerId, MOB = P__.hostPid, P__.haveTiers, P__.playing, P__.livingParticipant, P__.participantIds, P__.memberIds, P__.spawnerId, P__.MOB
local portalFx, PORTAL, portalDropFx, FX_BOUND, BOUND, FOGW = P__.portalFx, P__.PORTAL, P__.portalDropFx, P__.FX_BOUND, P__.BOUND, P__.FOGW
-- ---------------------------------------------------------------- 记坐标（11-29 用户：两个快捷键分别记，用于额外生成小怪 / Boss 的点）
-- 按一下记一行到 net\royale_points.txt（追加，按键才写，不轮询）；格式能直接抄进 pbz_royale_data.lua。
-- 不管在不在对局都能记；kind = "mob"（小怪）/ "boss"（Boss）。键在 init.lua 绑。
ROY.POINTS_FILE = (ctx and ctx.royalePointsPath) or (ctx and ctx.mpFile and (ctx.mpFile:gsub("mp%.txt$", "royale_points.txt"))) or nil
ROY.pointCount = { mob = 0, boss = 0, tp = 0, wall = 0, fog = 0 }
local POINT_TITLE = { mob = { "小怪点", "mob point" }, boss = { "Boss 点", "Boss point" }, tp = { "传送点", "portal point" }, wall = { "边界点", "boundary point" }, fog = { "雾门点", "fog door point" } }
function ROY.markPoint(kind)
    if not POINT_TITLE[kind] then return false end
    local title = T(POINT_TITLE[kind][1], POINT_TITLE[kind][2])
    local p1 = getP1()
    local loc, rot
    if p1 and valid(p1) then
        pcall(function() loc = p1:K2_GetActorLocation() end)
        pcall(function() rot = p1:K2_GetActorRotation() end)
    end
    local x, y, z = loc and tonumber(loc.X), loc and tonumber(loc.Y), loc and tonumber(loc.Z)
    if not (x and y and z) then
        out("!! 庞镇生存（记坐标）：读不到角色位置，%s没记", title)
        if ctx.notice then ctx.notice(T("没记上", "Not recorded"), T("读不到角色位置", "can't read player position"), 2.0) end
        return false
    end
    local yaw = rot and tonumber(rot.Yaw) or 0
    local map = myMap() or "?"
    ROY.pointCount[kind] = ROY.pointCount[kind] + 1
    local n = ROY.pointCount[kind]
    local tag = "#" .. n
    if kind == "tp" or kind == "fog" then      -- 传送点 / 雾墙按两下一对：单数 = A 端、双数 = B 端
        tag = string.format("#%d%s", math.ceil(n / 2), n % 2 == 1 and "A" or "B")
        title = title .. (n % 2 == 1 and T("（A 端）", " (end A)") or T("（B 端）", " (end B)"))
    end
    local line = string.format('{ kind = "%s", map = "%s", x = %.1f, y = %.1f, z = %.1f, yaw = %.1f },  -- %s %s',
        kind, tostring(map), x, y, z, yaw, os.date("%Y-%m-%d %H:%M:%S"), tag)
    if kind == "tp" then
        local pt = string.format("{ x = %.1f, y = %.1f, z = %.1f, yaw = %.1f }", x, y, z, yaw)
        if n % 2 == 1 then ROY.tpPending = pt
        elseif ROY.tpPending then      -- 一对齐了：多写一行能直接抄进 ROY.PORTALS 的
            line = line .. "\n" .. string.format('-- 传送点第 %d 对：{ name = "传送点 %d", a = %s, b = %s },', n // 2, n // 2, ROY.tpPending, pt)
            ROY.tpPending = nil
        end
    elseif kind == "fog" then
        local pt = string.format("{ x = %.1f, y = %.1f, z = %.1f }", x, y, z)
        if n % 2 == 1 then ROY.fogPending = pt
        elseif ROY.fogPending then      -- 一对齐了：多写一行能直接抄进 ROY.FOG_WALLS 的
            line = line .. "\n" .. string.format('-- 雾墙第 %d 段：{ a = %s, b = %s },', n // 2, ROY.fogPending, pt)
            ROY.fogPending = nil
        end
    elseif kind == "wall" then      -- 边界：攒着顶点，够 3 个起每下多写一行整圈（最后一行就是完整的 ROY.BOUNDARY）
        ROY.wallPending = ROY.wallPending or {}
        ROY.wallPending[#ROY.wallPending + 1] = string.format("{ x = %.1f, y = %.1f, z = %.1f }", x, y, z)
        if #ROY.wallPending >= 3 then
            line = line .. "\n" .. string.format("-- 边界（%d 个点）：ROY.BOUNDARY = { %s }", #ROY.wallPending, table.concat(ROY.wallPending, ", "))
        end
    end
    local wrote = ROY.writePoints(line)
    out("庞镇生存（记坐标）：%s %s %s%s", title, tag, line, wrote and "" or "（文件写不进，只在日志里）")
    if ctx.notice then
        ctx.notice(string.format("%s %s", title, tag),
            string.format("%.0f, %.0f, %.0f  %s", x, y, z, wrote and T("已写进 royale_points.txt", "saved to royale_points.txt") or T("只记在日志", "log only")), 2.5)
    end
    if ROY.DEVVIS then ROY.DEVVIS.addRec(kind, { x = x, y = y, z = z }) end
    return true, line, { x = x, y = y, z = z, yaw = yaw, map = map, n = n }
end
function ROY.writePoints(line)
    local wrote = false
    if ROY.POINTS_FILE then
        local okF, f = pcall(io.open, ROY.POINTS_FILE, "a")
        if okF and f then
            wrote = pcall(function() f:write(line, "\n") end)
            pcall(function() f:close() end)
        end
    end
    return wrote
end

-- ---------------------------------------------------------------- 开发预览（11-29 用户："F5 和 F6 设置后看不到特效、走过去也不会传送"）
-- 以前 F5 / F6 只记坐标，要抄进表、而且只在庞镇对局里生效。现在按下去当场生效（任何地图、不在对局也行）：
--   F5 两下一对 → 加进 ROY.PORTALS（带地图名），马上能踩
--   F6 按顺序记顶点（每点一根光柱、不拉人）；回到第一个点 3 米内再按 F6 = 闭合，边界开始拉人；
--      边界生效时再按 F6 = 撤掉这条边界、开始记新的（被圈住时按一下就放出来）
--   F7 两下一段 → 当场在 A、B 之间生成雾墙
-- 不在对局时靠一个 0.1 秒的小循环跑传送 / 边界检查：第一次按 F5–F7 才启动（init.lua 给 ROY.devLoop），平时不跑。
-- 都只在这次启动内有效、换图清掉；要长期用就把 royale_points.txt 里那几行抄进表。
-- ★ 开发工具总开关（11-29 用户："F3 到 F7 的摆放功能以及刷怪点特效，增加一个代码开关，我需要的时候跟你说你再打开"）：
--   false = 不绑 F3–F8 / F12、不开开发循环、不立刷怪点光柱；表里已有的传送门 / 边界 / 雾墙照常在对局里生效。
ROY.DEV_TOOLS = false      -- 12-02 用户"关掉开发模式"（11-29 开过）
local DEV = { tpA = nil, wall = {}, fogA = nil, map = nil, fogWalls = {}, fogSegs = {} }
ROY.FOG_UNDO_R = 100.0
ROY.DEV = DEV
ROY.DEV_CLOSE_R = 300.0
local function devBeam(pt, fxPath)
    local p1 = getP1()
    if not (G.spawnFxAt and p1 and valid(p1)) then return nil end
    local okF, c = pcall(G.spawnFxAt, p1, fxPath, { X = pt.x, Y = pt.y, Z = pt.z }, 1.0)
    return okF and c or nil
end
local function devDrop(c) if c and G.destroyComps then pcall(G.destroyComps, { c }) end end
local function devStart() if ROY.devLoop then pcall(ROY.devLoop) end end
function ROY.devMark(kind)
    devStart()
    if kind == "wall" then
        local first = DEV.wall[1]
        local p1 = getP1()
        local l
        if p1 and valid(p1) then pcall(function() l = p1:K2_GetActorLocation() end) end
        if #ROY.BOUNDARY >= 3 and ROY.BOUNDARY.dev and #DEV.wall == 0 then      -- 边界生效中：撤掉
            BOUND.clear("撤掉")
            ROY.BOUNDARY = {}
            out("庞镇生存（边界）：撤掉当场记的边界，开始记新的")
            if ctx.notice then ctx.notice(T("边界已撤掉", "Boundary removed"), T("再按 F6 开始记新边界", "press F6 again to record a new one"), 2.5) end
            return true
        end
        if first and #DEV.wall >= 3 and l and (l.X - first.x) ^ 2 + (l.Y - first.y) ^ 2 <= ROY.DEV_CLOSE_R ^ 2 then      -- 闭合
            local poly = { dev = true, map = myMap() }
            local parts = {}
            for i, p in ipairs(DEV.wall) do
                poly[i] = { x = p.x, y = p.y, z = p.z }
                parts[i] = string.format("{ x = %.1f, y = %.1f, z = %.1f }", p.x, p.y, p.z)
                devDrop(p.fx)
            end
            BOUND.clear("换新边界")
            ROY.BOUNDARY, DEV.wall, ROY.wallPending = poly, {}, nil
            ROY.writePoints(string.format("-- 边界闭合（%d 个点）：ROY.BOUNDARY = { %s }", #poly, table.concat(parts, ", ")))
            out("庞镇生存（边界）：闭合，%d 个点，开始生效（地图 %s）", #poly, tostring(poly.map))
            if ctx.notice then ctx.notice(T("边界已闭合", "Boundary closed"), string.format(T("%d 个点，开始生效；再按 F6 撤掉", "%d points, active; F6 again to remove"), #poly), 3.0) end
            return true
        end
        local ok, _, pt = ROY.markPoint("wall")
        if not ok then return false end
        pt.fx = devBeam(pt, FX_BOUND)
        DEV.wall[#DEV.wall + 1] = pt
        if #DEV.wall >= 3 and ctx.notice then ctx.notice(string.format(T("边界点 #%d", "Boundary point #%d"), #DEV.wall), T("回到第一个点再按 F6 闭合", "go back to the first point and press F6 to close"), 2.5) end
        return true
    end
    local ok, _, pt = ROY.markPoint(kind)
    if not ok then return false end
    if kind == "tp" then
        if not DEV.tpA then
            pt.fx = devBeam(pt, (portalFx()))
            DEV.tpA = pt
        else
            local a = DEV.tpA
            devDrop(a.fx)
            DEV.tpA = nil
            -- 11-29 用户："最后的传送点我放错位置了，取消掉"：原地连按两下 F5（离不到 ROY.FOG_UNDO_R）= 撤销最后一对（只撤 F5 当场加的）
            if (pt.x - a.x) ^ 2 + (pt.y - a.y) ^ 2 < ROY.FOG_UNDO_R ^ 2 then
                local i = #ROY.PORTALS
                local p = ROY.PORTALS[i]
                if p and p.dev then
                    for _, k in ipairs({ i .. "a", i .. "b" }) do
                        local f = PORTAL.fx[k]
                        if f then
                            portalDropFx(f.comps)
                            if f.tag and G.nameTagRemove then pcall(G.nameTagRemove, f.tag) end
                            PORTAL.fx[k] = nil
                        end
                    end
                    ROY.PORTALS[i] = nil
                    ROY.portalEndsDirty()
                    PORTAL.cool[i] = nil
                    if PORTAL.hold and PORTAL.hold.pair == i then PORTAL.hold = nil end
                    ROY.writePoints("-- 上一对传送点作废（原地连按两下 F5 = 撤销最后一对）")
                end
                out("庞镇生存（传送点）：原地连按两下，%s", (p and p.dev) and ("撤销第 " .. i .. " 对") or "没有可撤销的")
                if ctx.notice then ctx.notice(T("传送点", "Portal"), (p and p.dev) and T("撤销了最后一对", "last pair removed") or T("没有可撤销的传送点", "nothing to undo"), 2.0) end
                return true
            end
            ROY.PORTALS[#ROY.PORTALS + 1] = { dev = true, name = string.format(T("传送点 %d", "Portal %d"), pt.n // 2), map = pt.map,
                a = { x = a.x, y = a.y, z = a.z, yaw = a.yaw }, b = { x = pt.x, y = pt.y, z = pt.z, yaw = pt.yaw } }
            ROY.portalEndsDirty()
            PORTAL.hold = { key = #ROY.PORTALS .. "b", x = pt.x, y = pt.y, pair = #ROY.PORTALS }      -- 人正站在 B 端：先别传回 A
            out("庞镇生存（传送点）：第 %d 对当场生效（地图 %s）", #ROY.PORTALS, tostring(pt.map))
        end
    elseif kind == "fog" then
        if not DEV.fogA then
            pt.fx = devBeam(pt, FX_BOUND)
            DEV.fogA = pt
        else
            local a = DEV.fogA
            devDrop(a.fx)
            DEV.fogA = nil
            -- 11-29 用户："最后创建空气墙我放错了，帮我取消一下"（那次原地按了两下，生成了长 0 的墙）：
            -- 两下离不到 ROY.FOG_UNDO_R = 原地连按两下 = 撤销上一段雾墙，不生成新的
            if (pt.x - a.x) ^ 2 + (pt.y - a.y) ^ 2 < ROY.FOG_UNDO_R ^ 2 then
                local last = table.remove(DEV.fogSegs)
                ROY.writePoints("-- 上一行雾墙作废（原地连按两下 F7 = 撤销上一段）")
                if last then FOGW.destroy(last) end
                out("庞镇生存（雾墙）：原地连按两下，撤销上一段%s", last and string.format("（拆 %d 块）", #last) or "（没有可撤销的）")
                if ctx.notice then ctx.notice(T("雾墙", "Fog wall"), last and T("撤销了上一段", "last wall removed") or T("没有可撤销的雾墙", "nothing to undo"), 2.0) end
                return true
            end
            local list = FOGW.spawn(a, pt, "F7 第 " .. (pt.n // 2) .. " 段")
            for _, actor in ipairs(list) do DEV.fogWalls[#DEV.fogWalls + 1] = actor end
            if #list > 0 then DEV.fogSegs[#DEV.fogSegs + 1] = list end
            if ctx.notice then ctx.notice(T("雾墙", "Fog wall"), #list > 0 and string.format(T("生成了 %d 块，去撞一下", "%d pieces spawned, walk into it"), #list) or T("生成失败，看日志", "spawn failed, see log"), 2.5) end
        end
    end
    return true
end
function ROY.nextPortalFx()      -- F8：传送点换下一种特效（已有的光柱当场换掉）
    ROY.PORTAL_FX_IDX = ROY.PORTAL_FX_IDX % #ROY.PORTAL_FX + 1
    local hold = PORTAL.hold
    PORTAL.clear("换特效")
    PORTAL.hold = hold
    if DEV.tpA then devDrop(DEV.tpA.fx); DEV.tpA.fx = devBeam(DEV.tpA, (portalFx())) end
    local path, label = portalFx()
    out("庞镇生存（传送点）：特效换成 %d / %d「%s」%s", ROY.PORTAL_FX_IDX, #ROY.PORTAL_FX, label, path)
    if ctx.notice then ctx.notice(string.format(T("传送点特效 %d / %d", "Portal FX %d / %d"), ROY.PORTAL_FX_IDX, #ROY.PORTAL_FX), label, 2.5) end
    return ROY.PORTAL_FX_IDX
end
-- ---------------------------------------------------------------- 开发用刷怪点可视化（11-29 用户："庞镇所有的刷怪点，小怪给一个颜色特效，
-- boss 给一个颜色的特效，同时 F3 和 F4 记录的点也给一个相同特效，我用来部署怪物参考用"）
-- 小怪 = 地图里的 AISpawner（不是 Boss 的）+ F3 记的点 → 绿光柱；Boss = 庞镇 Boss 场地 DATA.ARENAS + Boss 刷怪器 + F4 记的点 → 紫光柱。
-- F3 / F4 的点含 royale_points.txt 里以前记过的（按当前地图，每换一次图读一次文件）。
-- 只立玩家周围 DEVVIS_R 内、最近的 DEVVIS_MAX 根，每 2 秒按位置增减；刷怪器列表每 10 秒找一次。
-- 和 F3–F8 / F12 一起受 ROY.DEV_TOOLS 管（init.lua 按它决定绑不绑键、开不开开发循环）。
local FX_DEV_MOB = "/Game/PBZContent/VFX/SceneFX/Common/NS_GreenLightBeam_301.NS_GreenLightBeam_301"
local FX_DEV_BOSS = "/Game/PBZContent/VFX/SceneFX/Common/NS_PurpleLightBeam_301.NS_PurpleLightBeam_301"
ROY.DEVVIS_R, ROY.DEVVIS_MAX, ROY.DEVVIS_EVERY, ROY.DEVVIS_SCAN = 30000.0, 150, 2.0, 10.0
local DEVVIS = { fx = {}, at = -1e9, scanAt = -1e9, spawners = {}, rec = {}, map = nil }
-- 读档换世界前：开发光柱 / 墙 / 雾墙的引用都扔掉（随旧世界没了，不去碰）
function ROY.devDropRefs()
    DEVVIS.fx, DEVVIS.map, DEVVIS.spawners = {}, nil, {}
    DEV.tpA, DEV.fogA, DEV.wall, DEV.fogWalls, DEV.fogSegs, DEV.map = nil, nil, {}, {}, {}, nil
end
ROY.DEVVIS = DEVVIS
function DEVVIS.loadRec(map)      -- royale_points.txt 里这张图的 F3 / F4 点
    DEVVIS.rec = {}
    if not ROY.POINTS_FILE then return end
    local okF, f = pcall(io.open, ROY.POINTS_FILE, "r")
    if not (okF and f) then return end
    for line in f:lines() do
        local kind, m, x, y, z = line:match('^{ kind = "(%a+)", map = "([^"]*)", x = ([%-%d%.]+), y = ([%-%d%.]+), z = ([%-%d%.]+)')
        if (kind == "mob" or kind == "boss") and m == map then
            DEVVIS.rec[#DEVVIS.rec + 1] = { kind = kind, x = tonumber(x), y = tonumber(y), z = tonumber(z) }
        end
    end
    pcall(function() f:close() end)
end
function DEVVIS.addRec(kind, pt)      -- markPoint 记了 F3 / F4：马上加一根
    if not ROY.DEV_TOOLS or (kind ~= "mob" and kind ~= "boss") then return end
    DEVVIS.rec[#DEVVIS.rec + 1] = { kind = kind, x = pt.x, y = pt.y, z = pt.z }
    DEVVIS.at = -1e9
end
function DEVVIS.clear(why)
    if why then for _, c in pairs(DEVVIS.fx) do devDrop(c) end end
    DEVVIS.fx = {}
end
function DEVVIS.step(tn)
    if ROY.loading() then return end
    if tn < (DEVVIS.at or 0) - 1.0 then DEVVIS.at = -1e9 end      -- 11-30：主菜单时 now() 是日历时间，进游戏后时钟倒退，光柱一直不刷
    if not ROY.DEV_TOOLS or tn - DEVVIS.at < ROY.DEVVIS_EVERY then return end
    DEVVIS.at = tn
    local p1 = getP1()
    if not (p1 and valid(p1)) then return end
    local l
    pcall(function() l = p1:K2_GetActorLocation() end)
    if not l then return end
    local map = myMap()
    if map ~= DEVVIS.map then
        DEVVIS.clear(nil)
        DEVVIS.map, DEVVIS.scanAt = map, -1e9
        DEVVIS.loadRec(map)
    end
    if tn - DEVVIS.scanAt >= ROY.DEVVIS_SCAN then
        DEVVIS.scanAt = tn
        local list = {}
        for _, s in ipairs(findAll("AISpawner")) do
            if valid(s) then
                local at
                pcall(function() at = s:K2_GetActorLocation() end)
                if at then
                    local id = spawnerId(s)
                    list[#list + 1] = { key = "s:" .. (id or string.format("%.0f,%.0f,%.0f", at.X, at.Y, at.Z)), x = at.X, y = at.Y, z = at.Z,
                                        kind = (id and ROY.isBossSpawner and ROY.isBossSpawner(id)) and "boss" or "mob" }
                end
            end
        end
        DEVVIS.spawners = list
    end
    local pts = {}
    for _, s in ipairs(DEVVIS.spawners) do pts[#pts + 1] = s end
    if map == DATA.WORLD then
        for _, a in ipairs(DATA.ARENAS or {}) do pts[#pts + 1] = { key = "a:" .. tostring(a.key), x = a.x, y = a.y, z = a.z, kind = "boss" } end
    end
    for _, r in ipairs(DEVVIS.rec) do pts[#pts + 1] = { key = string.format("r:%s:%.0f,%.0f,%.0f", r.kind, r.x, r.y, r.z), x = r.x, y = r.y, z = r.z, kind = r.kind } end
    local near = {}
    for _, q in ipairs(pts) do
        local d = (q.x - l.X) ^ 2 + (q.y - l.Y) ^ 2
        if d <= ROY.DEVVIS_R ^ 2 then q.d = d; near[#near + 1] = q end
    end
    table.sort(near, function(a, b) return a.d < b.d end)
    local want = {}
    for i = 1, math.min(#near, ROY.DEVVIS_MAX) do want[near[i].key] = near[i] end
    for k, c in pairs(DEVVIS.fx) do
        if not want[k] then devDrop(c); DEVVIS.fx[k] = nil end
    end
    local added = 0
    for k, q in pairs(want) do
        if not DEVVIS.fx[k] then
            local c = devBeam(q, q.kind == "boss" and FX_DEV_BOSS or FX_DEV_MOB)
            if c then DEVVIS.fx[k] = c; added = added + 1 end
        end
    end
    if added > 0 and not DEVVIS.logged then
        DEVVIS.logged = true
        out("庞镇生存（刷怪点可视化）：地图 %s，刷怪器 %d 个、记过的点 %d 个，%.0f 米内立了 %d 根", tostring(map), #DEVVIS.spawners, #DEVVIS.rec, ROY.DEVVIS_R / 100, added)
    end
end
function ROY.devStep(tn)
    tn = tn or now()
    if ROY.loading() then return end
    DEVVIS.step(tn)
    if ROY.active() then return end      -- 庞镇对局里由对局 tick 管
    local map = myMap()
    if map ~= DEV.map then      -- 换图：光柱 / 墙随旧世界没了
        if DEV.map ~= nil then
            PORTAL.clear(nil); BOUND.clear(nil)
            DEV.tpA, DEV.fogA, DEV.wall, DEV.fogWalls, DEV.fogSegs = nil, nil, {}, {}, {}
        end
        DEV.map = map
    end
    PORTAL.step(tn)
    BOUND.step(tn)
end

ROY._test = {
    fmt = fmt, spawnFor = ROY.spawnFor,
    RUN_SEC = RUN_SEC, CHALLENGE_SEC = CHALLENGE_SEC, FINAL_SEC = FINAL_SEC,
}
-- ---------------------------------------------------------------- 共享小怪 / 精英（pbz_royale_mobsync.lua，docs/ROYALE_MOBSYNC.md）
-- 11-29 用户：小怪和 Boss 都同步、一只怪只能被杀一次；11-30 起没有固定总数 / 补波：每个刷新点一只（按这局种子定种类），有人走近才生成，
-- 精英刷在 Boss 点位；精英掉饰品 / 影武概率高、也可能掉主武器，击杀回暗源。ROY.MOB_SYNC = false 退回旧的 MOB.step
ROY.MOB_SYNC = true
-- false = 小怪 / 精英一只都不刷（Boss 照旧）。11-30 关过（看自带怪清没清干净），12-01 用户"打开并热拷"改回 true
ROY.SPAWN_MOBS = true
ROY.ELITE_SPIRIT = 1      -- 击杀精英回几点暗源（SpiritShadow，游戏上限 6；11-29 用户定 +1）
-- 刷新点：普通 = F3 点 + 镇上的普通刷怪器；精英 = F4 点 + 镇上的 Boss 刷怪器（GAME_SPAWNERS 的 town 由 gen_royale_points.py 按最近的钟标）
function ROY.mobPools()
    if ROY.mobPoolCache then return ROY.mobPoolCache end
    local P = ROY.POINTS or {}
    local normal, elite = {}, {}
    for _, q in ipairs(P.MOB_POINTS or {}) do normal[#normal + 1] = q end
    for _, q in ipairs(P.BOSS_POINTS or {}) do elite[#elite + 1] = q end
    for _, q in ipairs(P.GAME_SPAWNERS or {}) do
        if q.town and math.abs(q.z or 0) < 1e6 then
            if q.boss then elite[#elite + 1] = q else normal[#normal + 1] = q end
        end
    end
    -- 有边界（ROY.BOUNDARY）就只用界内的点
    local poly = ROY.BOUNDARY
    if type(poly) == "table" and #poly >= 3 then
        local function inside(list)
            local t = {}
            for _, q in ipairs(list) do if BOUND.contains(q.x, q.y, poly) then t[#t + 1] = q end end
            return t
        end
        normal, elite = inside(normal), inside(elite)
    end
    ROY.mobPoolCache = { normal = normal, elite = elite }
    out("庞镇生存（怪物）：刷新点 普通 %d 个、精英 %d 个", #normal, #elite)
    return ROY.mobPoolCache
end
-- 房主确认我杀了一只（只来一次）：计数、局内背包掉落；精英回暗源
function ROY.onMobKill(info)
    if info.boss then      -- 共享 Boss：我打出最后一下（主人判的）→ 局内掉落；湮灭 Boss → 离开战场
        if ROY.onBossLoot then pcall(ROY.onBossLoot, info.id, myPid(), info.rec or {}, info.stage) end
        return true      -- 11-30：关底 Boss 也不离场（分数在 onBossLoot 里报）
    end
    ROY.kills = ROY.kills + 1
    ROY.myKills = ROY.myKills or { b = 0, e = 0, m = 0 }
    if info.elite then ROY.myKills.e = ROY.myKills.e + 1 else ROY.myKills.m = ROY.myKills.m + 1 end      -- 12-11 挑战排行榜
    local lootSum
    if KIT and KIT.live then
        local _, _, sum = KIT.mobDrop(0, info.elite and "elite" or "normal", info.rec)      -- rec：一到三档精英查 ELITE_DROP
        lootSum = sum
    end
    if not info.elite then return true end      -- 精英每只必回暗源（11-30 用户：改回必掉，不进随机）
    pcall(ROY.eliteScore, info.id, info.revive)      -- 12-01 用户：精英 +1 分（开宝箱不给）；12-03 复活后的同一只再算一次
    -- 12-17 用户"精英怪击杀屏幕上只显示了加分"：掉落提示和加分提示同一帧，后一条盖掉前一条 → 合成一条：
    -- 标题"击杀精英 · +1 分"，下面写掉了什么（+ 暗源），停 2.5 秒
    ROY.eliteSpirit("击杀精英 " .. tostring(info.name),
        string.format(T("击杀精英 · +%d 分", "ELITE DOWN · +%d PTS"), ROY.SCORE_ELITE),
        lootSum and (" · " .. lootSum) or "", lootSum and 2.5 or nil)
    return true
end
-- 精英那份暗源（击杀精英 / 开宝箱都给）；title = 屏幕提示的标题
function ROY.eliteSpirit(why, title, extra, sec)
    local got = ROY.spiritAdd(ROY.ELITE_SPIRIT, why)
    if ctx.notice and ((got and got > 0) or extra) then
        local sub = (got and got > 0 and string.format(T("暗源 +%d", "REMNANT SPARK +%d"), got) or "") .. (extra or "")
        ctx.notice(title or T("暗源", "REMNANT SPARK"), (sub:gsub("^ · ", "")), sec or 1.5)
    end
    return got
end
-- 暗源 +n（不超过上限）；返回加了几点，读不到 / 没改成 nil
function ROY.spiritAdd(n, why)
    local p1 = getP1()
    if not (p1 and valid(p1) and G.attrOf) then return nil end
    local cur, mx = G.attrOf(p1, "SpiritShadow"), G.attrOf(p1, "SpiritShadow_Max")
    if not (cur and mx) then
        out("!! 庞镇生存（暗源）：%s，暗源读不到（%s / %s）", tostring(why), tostring(cur), tostring(mx))
        return nil
    end
    local want = math.min(mx, cur + (n or 1))
    if want <= cur then
        out("庞镇生存（暗源）：%s，暗源已满 %.0f", tostring(why), cur)
        return 0
    end
    -- 改玩家属性一律走游戏的改属性函数（G.attrModSet = AttributeUtils.ModifyCharacterAttributeValue），不直接写、不调 HUD 回调
    local ok, r1, r2 = false, nil, "没有 attrModSet"
    if G.attrModSet then ok, r1, r2 = pcall(G.attrModSet, p1, "SpiritShadow", want) end
    out("庞镇生存（暗源）：%s，暗源 %.0f → %.0f（上限 %.0f）：%s", tostring(why), cur, want, mx,
        (ok and r1) and "成功" or ("!! 没改成 " .. tostring(ok and r2 or r1)))
    return (ok and r1) and math.floor(want - cur + 0.5) or nil
end
-- 天赋（GE_Talent_*，和标准数值同一套）：身上有哪些 / 挂上 / 摘掉。新号模式 Boss 掉落"随机激活一个天赋"用，只在这局生效
ROY.TALENT_DIR = "/PBZCombatAsset/Prototypes/GameplayEffects/Talent/"
function ROY.talentHave()
    local p1 = getP1()
    if not (p1 and valid(p1) and G.geSet) then return nil end
    local set = G.geSet(p1)
    if not set then return nil end
    local have = {}
    for k in pairs(set) do
        local n = type(k) == "string" and k:match("^GE_Talent_([%w_]+)$")
        if n then have[n] = true end
    end
    return have
end
function ROY.talentSet(n, on)
    local p1 = getP1()
    local LO = G.LO
    if not (p1 and valid(p1) and LO and idOk(n)) then return false end
    local path = ROY.TALENT_DIR .. "GE_Talent_" .. n .. ".GE_Talent_" .. n .. "_C"
    if on then return LO.applyGE(p1, path, "庞镇生存（天赋）：挂上 " .. n) == true end
    return LO.removeGE(p1, path, "庞镇生存（天赋）：摘掉 " .. n) == true
end
-- ---------------------------------------------------------------- 复活保护（12-22 用户：复活后 30 秒内怪不发现我；30 秒到 / 我出手就取消；屏幕写倒计时）
-- 用游戏自己的 AI.Hatred.CanNotBeHatred（GE_AmbushTags 给的，一直有效直到撤掉）：带着它的角色怪不涨警觉、不进仇恨表。
-- 12-22 游戏里试过：小怪看见不管、挨打也不还手。Boss 的目标是模组指定的，选目标时另外跳过（engine B.focus、mobsync focus 问 ROY.veiled）。
-- 出手 = 基础包记的"我最近一个攻击技能"换了一个（ctx.myAtkInfo，冲刺 / 闪避 / 喝药不算），或我打中了怪（暗杀不算攻击技能，靠这个）。
-- 多人：怪由离得近的那台当主人，那台看到的我是替身 → 发 ry|rp|<剩余秒>|<第几次>，各台给我的替身也挂上 / 撤掉（旧版不认、忽略）。
-- 秒数只算游戏在走的时间（同复活无敌：一帧最多算 RGUARD_DT_MAX 秒，加载中不算）。只防怪，玩家照样能打我。
ROY.VEIL_SEC = 30.0
ROY.VEIL_GE = "/SGameAI/StateTree/ActionStateTree/GE_AmbushTags.GE_AmbushTags_C"
ROY.VEIL_TAG = "AI.Hatred.CanNotBeHatred"
ROY.VEIL_RESEND = 5.0
ROY.VEIL_HIT_GRACE = 3.0      -- 刚复活这几秒打中怪不算出手：可能是倒下前留下的燃烧 / 中毒还在跳
ROY.veilPeers = {}            -- 别人的保护：pid → { till, addr }
local function veilAddr(a)
    local ok, v = pcall(function() return a:GetAddress() end)
    return ok and v or nil
end
local function veilSet(a, on, who)
    local LO = G and G.LO
    if not (a and valid(a) and LO and LO.applyGE and LO.removeGE) then return false end
    if on then return LO.applyGE(a, ROY.VEIL_GE, "里武林（复活保护）：" .. who .. "挂上") == true end
    return LO.removeGE(a, ROY.VEIL_GE, "里武林（复活保护）：" .. who .. "撤掉") ~= false
end
local function veilSend(v, sec)
    v.sentAt = now()
    rel(string.format("ry|rp|%d|%d", math.max(0, math.ceil(sec)), ROY.veilN or 0))
end
function ROY.veilLeft()
    local v = ROY.veil
    return v and math.max(0, ROY.VEIL_SEC - v.live) or nil
end
-- 这个玩家正受复活保护（怪 / Boss 选目标时跳过他）
function ROY.veiled(pid)
    pid = tonumber(pid)
    if pid == myPid() then return ROY.veil ~= nil end
    local o = ROY.veilPeers[pid]
    return o ~= nil and now() < o.till
end
function ROY.veilBegin(tn)
    if ROY.veil then ROY.veilEnd("又一次复活") end
    ROY.veilN = (ROY.veilN or 0) + 1
    ROY.veil = { at = tn, last = tn, live = 0.0, atk = ctx.myAtkInfo and (ctx.myAtkInfo()) or nil }
    veilSend(ROY.veil, ROY.VEIL_SEC)
    out("里武林（复活保护）：开始，%.0f 秒内怪不会发现我，出手就取消", ROY.VEIL_SEC)
end
function ROY.veilEnd(why)
    local v = ROY.veil
    if not v then return end
    ROY.veil = nil
    local p1 = getP1()
    if v.on and p1 and valid(p1) and veilAddr(p1) == v.addr then veilSet(p1, false, "我") end
    veilSend(v, 0)
    out("里武林（复活保护）：结束（%s），护了 %.1f 秒", tostring(why), v.live)
end
-- 我打中了怪（怪物同步 onMyHit）
function ROY.veilHit()
    local v = ROY.veil
    if v and now() - v.at >= ROY.VEIL_HIT_GRACE then ROY.veilEnd("我打中了怪") end
end
-- 别人的保护开始 / 续报 / 结束（0 秒）
function ROY.onVeil(from, data)
    local sec = tonumber(tostring(data):match("^(%d+)|%d+$"))
    if not sec then return end
    sec = math.min(sec, ROY.VEIL_SEC)
    local o = ROY.veilPeers[from]
    if sec <= 0 then
        if o then o.till = -1e9 end      -- 替身身上的下一拍撤
        return
    end
    if not o then o = {}; ROY.veilPeers[from] = o end
    o.till = now() + sec + 1.0
end
function ROY.veilStep(tn)
    local fight = rule().st == "fight"
    local v = ROY.veil
    if v then
        local id, _, nm
        if ctx.myAtkInfo then id, _, nm = ctx.myAtkInfo() end
        if not fight or not playing() or ROY.isOut then ROY.veilEnd("对局不在交手 / 出局")
        elseif ROY.dead then ROY.veilEnd("又倒下了")
        elseif id ~= v.atk then ROY.veilEnd("我出手 " .. tostring(nm or id))
        else
            if not ROY.gameLoading() then v.live = v.live + math.max(0, math.min(tn - v.last, ROY.RGUARD_DT_MAX)) end
            v.last = tn
            if v.live >= ROY.VEIL_SEC then ROY.veilEnd("时间到")
            else
                local p1 = getP1()
                if p1 and valid(p1) then
                    local addr = veilAddr(p1)
                    if addr ~= v.addr then v.addr, v.on, v.retryAt = addr, nil, nil end      -- 换世界换了角色：重挂
                    if not v.on and tn >= (v.retryAt or -1e9) then
                        v.retryAt = tn + 1.0
                        v.on = veilSet(p1, true, "我")
                        if v.on and G.tagsMatching then
                            local okT, t = pcall(G.tagsMatching, p1, { ROY.VEIL_TAG })
                            if not (okT and type(t) == "table" and #t > 0) then out("!! 里武林（复活保护）：挂了但身上没有 %s，怪照样会发现", ROY.VEIL_TAG) end
                        end
                    end
                end
                if tn - (v.sentAt or tn) >= ROY.VEIL_RESEND then veilSend(v, ROY.VEIL_SEC - v.live) end
            end
        end
    end
    for pid, o in pairs(ROY.veilPeers) do
        local a = mp.actorOf and mp.actorOf(pid)
        a = a and valid(a) and a or nil
        local addr = a and veilAddr(a) or nil
        if addr ~= o.addr then o.addr, o.on, o.retryAt = addr, nil, nil end      -- 替身收了 / 重新生成
        if not fight or tn >= o.till then
            if o.on and a then veilSet(a, false, pid .. " 号的替身") end
            ROY.veilPeers[pid] = nil
        elseif a and not o.on and tn >= (o.retryAt or -1e9) then
            o.retryAt = tn + 1.0
            o.on = veilSet(a, true, pid .. " 号的替身")
        end
    end
end
-- 12-25 怪物的位置包（多人模块的 poseWire / poseRecv 挂接点）：mbv=1 我会收，mb= 我当主人的怪
ROY.posePeer = {}
function ROY.poseWire()
    local m = BOX__.services and BOX__.services.mobs
    local line = m and m.poseWire and m.poseWire()
    return line and ("mbv=1\nmb=" .. line .. "\n") or "mbv=1\n"
end
function ROY.poseRecv(from, pkt, tn)
    ROY.posePeer[from] = now()
    local m = BOX__.services and BOX__.services.mobs
    if pkt.mb and m and m.poseRecv then m.poseRecv(from, pkt.mb) end
end
function ROY.poseAll()
    local me, tn = myPid(), now()
    for _, q in ipairs(memberIds()) do if q ~= me and tn - (ROY.posePeer[q] or -1e9) > 10 then return false end end
    return true
end
function ROY.makeMobSync(engine)
    local okM, mk = pcall(require, "pbz_royale_mobsync")
    if not okM or type(mk) ~= "function" then out("!! 庞镇生存：怪物同步模块读不到（%s）", tostring(mk)); return nil end
    return mk({
        pid = myPid, hostPid = hostPid, participant = livingParticipant, participants = participantIds,
        position = mp.position, now = now, log = out, rand = math.random,
        backoff = G and G.backoff,      -- 12-08 §523 退避重试（失败后等 2、4、8… 秒；老基础包没有 = nil，怪物同步用自己的）
        ident = G and G.ident,      -- 12-08 §521 2a 对象身份（只用 FName 那种比法；老基础包没有 = nil，怪物同步用自己的）
        -- 12-02 观战看得到怪：房里有没活着上场的人（出局 / 只看），主人照发怪物状态（每秒算一次）
        watchers = function()
            local tn = now()
            if ROY.watchersAt and tn - ROY.watchersAt < 1.0 then return ROY.watchersHave end
            ROY.watchersAt, ROY.watchersHave = tn, false
            local me = myPid()
            for _, p in ipairs(memberIds()) do
                if p ~= me and not livingParticipant(p) then ROY.watchersHave = true; break end
            end
            return ROY.watchersHave
        end,
        actorOf = function(pid) local okA, a = pcall(mp.actorOf or function() end, pid); return okA and a and valid(a) and a or nil end,
        pidOf = function(a) local okP, p = pcall(mp.pidOf or function() end, a); return okP and p or nil end,
        send = function(op, data) return rel("ry|" .. op .. "|" .. data) end,
        -- 12-25 位置包：哪一局 / 房里的人是不是都会收 / 这一帧是不是发包帧
        poseKey = function() return tostring(rule().mid or 0) end,
        poseAll = function() return ROY.poseAll() end,
        isSendFrame = mp.isSendFrame,
        -- 12-01 四档难度：名单按这局难度现取（六十六天 = 逆天者），种子带难度，一到三档用原版怪物等级（level）不乘 mult
        mobs = function() return ROY.mobList() end, points = function() return ROY.mobPools() end,
        bosses = function() return ROY.bossList() end, bossEngine = engine.boss,
        spawnHome = G.LO and G.LO.spawnHome or nil,      -- 12-24 给模组刷的 Boss 补刷怪点（老基础包没有 = 不补）
        bossMarks = G.LO and G.LO.bossMarks or nil,      -- 12-27 大招要找的落点标记
        tier = haveTiers() and function() return ROY.tier() end or nil,
        spotR = function() return ROY.spotM() end,      -- 12-03 小怪密度（米，各台一样；0 = 不限制）
        spawnChance = function() return ROY.chanceP() end,      -- 12-03 每个点刷几成（%，各台一样）
        level = function(sec) return ROY.mobLevel(sec) end,
        bossLevel = function(stage) return ROY.bossStageLevel(stage) end,
        bossHpMul = function() return ROY.bossHpMul and ROY.bossHpMul() or nil end,      -- 12-23 挑战的 Boss 等级血量倍数；nil = 照旧
        ease = function() return ROY.easeMul and ROY.easeMul() or nil end,      -- 12-24 挑战难度：小怪 / 精英的血乘多少（Boss 的已经算在 bossHpMul 里）；nil = 不动
        bossLv1 = TIER and TIER.bossLv1 or nil,      -- 12-23 个别 Boss 压 1 级攻击底数（竹林左殇）
        onBossLoad = function(rec, ms) ROY.noteBossLoad(rec, ms) end,      -- 12-03 记 Boss 读一次多久（最慢的先读）
        spreadOk = function(name) return heavyOk(name) end,      -- 12-03 定时活儿一帧一项（和门 / 钟 / 自带怪扫描共用名额）
        note = function(k, ms) if mp and mp.profNote then mp.profNote(k, ms) end end,      -- 12-03 慢帧统计子项
        engine = engine, mult = function(sec) return MOB.mult(sec) end,
        attrOf = function(a, k) return G.attrOf and G.attrOf(a, k) or nil end,
        setAttr = function(a, k, v) if G.setAttr then return G.setAttr(a, k, v) end end,
        hitPid = function(a)      -- 返回 打的人, 子弹短名, 来源路径（后两个给 pveComp）, 出手的怪（模组刷的怪打的 = 怪的地址）
            if not G.hitOwnerOf then return nil end
            local okH, owner, src, bd = pcall(G.hitOwnerOf, a)
            if not okH then return nil end
            local who = owner and mp.pidOf and mp.pidOf(owner) or nil
            local npc
            if owner and not who and BOX__.services and BOX__.services.mobs and BOX__.services.mobs.owns then      -- 12-01 怪打怪不算玩家打的
                local okA, addr = pcall(function() return owner:GetAddress() end)
                if okA and addr and BOX__.services.mobs.owns(addr) then npc = addr end
            end
            return who, bd, src, npc
        end,
        pveComp = function(bd, src) return ROY.pveComp(bd, src) end,
        mobFight = function() return ROY.mobFight() end,
        oneFaction = function() return TIER ~= nil and (TIER.like66 and TIER.like66(ROY.tier()) or ROY.tier() == TIER.SIXTYSIX) end,      -- 12-01 六十六天 / 12-11 挑战：怪全同阵营
        onMyHit = function(ms) ROY.veilHit(); return ROY.yqxMobFix(now(), ms and ms.owns) end,
        veiled = function(pid) return ROY.veiled(pid) end,      -- 12-22 复活保护：选目标跳过
        isDead = function(a) local okD, d = pcall(function() return a:IsDead() end); return okD and d == true end,
        addrOf = function(a) local okA, v = pcall(function() return a:GetAddress() end); return okA and v or nil end,
        locOf = function(a) local okL, v = pcall(function() return a:K2_GetActorLocation() end); return okL and v or nil end,
        myLoc = function()
            local p1 = getP1()
            if not (p1 and valid(p1)) then return nil end
            local okL, v = pcall(function() return p1:K2_GetActorLocation() end)
            return okL and v or nil
        end,
        dispName = function(n) return ROY.dispName and ROY.dispName(n) or n end,
        onKill = function(info) return ROY.onMobKill(info) end,
        onBossDown = function(info) if ROY.CORPSE and ROY.CORPSE.bossDown then ROY.CORPSE.bossDown(info) end end,      -- 12-23 挑战：兵器 +1 / +2
    })
end
-- §492 打怪补回（12-01 用户选方案 B）：§492 交手中直接改子弹数据的扣血倍率（BDSEG），改的是本机共用的资产——对手替身打我用它，
-- 我自己打怪也用它，于是庞镇里我用黑魔伤淬炼招 / 绝影分身 / 紫冥剑火枪等打怪也被削。玩家之间照旧用改过的子弹；
-- 我打中怪时按这颗子弹当前被乘的系数 f，把这一下按 1/f 补回原版（怪的扣血走共享血量，多扣不会误判死亡）。
-- 返回补回倍数（1 = 不补）。读不到子弹名的不补，只记来源方便以后认；§494 妖锯爆发改的是技能数据，另由 ROY.yqxMobFix 处理。
ROY.PVE_COMP_MAX = 1000
ROY.pveUnknown = {}
function ROY.pveComp(bd, src)
    local B = rawget(_G, "BDSEG")
    if not (type(B) == "table" and B.on and type(B.applied) == "table") then return 1 end
    if type(bd) == "string" then
        local f = B.applied[bd]
        if type(f) == "number" and f > 0 and math.abs(f - 1) > 1e-6 then return math.min(ROY.PVE_COMP_MAX, 1 / f) end
        return 1
    end
    if B.yqx then
        local k = tostring(src or "?")
        if not ROY.pveUnknown[k] and (ROY.pveUnknownN or 0) < 10 then
            ROY.pveUnknown[k], ROY.pveUnknownN = true, (ROY.pveUnknownN or 0) + 1
            out("庞镇生存（打怪补回）：这一下读不到子弹名（来源 %s）", k)
        end
    end
    return 1
end
-- §494 妖锯爆发打怪（12-01 用户"补上"）：爆发倍率在挨打方身上的 GA_YaoJu_MonsterErosion_BP_C 实例里（每次侵蚀新建，从改过的类默认值拷），
-- 交手中 §494 整类 ×0.05 → 怪身上的那份也被削。我打中本机的怪时（mobsync onMyHit，最多 YQX_FIX_GAP 秒一次）把外层是本机怪的实例
-- 写回 §494 记下的原值（BDSEG.yqxOrig）；玩家 / 替身身上的不碰。交手结束 §494 本来就把全部实例写回原值，不冲突。
-- 外层按 GetOuter() 认（技能实例的外层 = 挂它的角色；万一是组件再往上一层），不调 GetAvatarActorFromActorInfo（§489.2 旧实例野指针会崩）。
-- isMob(地址) = 怪物同步的 MS.owns。返回这次写回了几个实例。
ROY.YQX_FIX_GAP = 0.5
ROY.yqxFixAt, ROY.yqxFixN = -100, 0
function ROY.yqxMobFix(tn, isMob)
    local B = rawget(_G, "BDSEG")
    if not (type(B) == "table" and B.yqx and type(B.yqxOrig) == "table" and type(B.yqxEach) == "function"
            and type(isMob) == "function" and type(FindAllOf) == "function") then return 0 end
    if tn and tn - ROY.yqxFixAt < ROY.YQX_FIX_GAP then return 0 end
    ROY.yqxFixAt = tn or ROY.yqxFixAt
    local okl, list = pcall(FindAllOf, B.YQX_CLS)
    if not (okl and type(list) == "table") then return 0 end
    local function addr(o) local okA, v = pcall(function() return o:GetAddress() end); return okA and v or nil end
    local function onMob(o)
        local ok1, outer = pcall(function() return o:GetOuter() end)
        if not (ok1 and outer and valid(outer)) then return false end
        if isMob(addr(outer)) then return true end
        local ok2, up = pcall(function() return outer:GetOuter() end)
        return ok2 and up ~= nil and valid(up) and isMob(addr(up)) or false
    end
    local orig, fixed, items = B.yqxOrig, 0, 0
    for _, o in ipairs(list) do
        if valid(o) and onMob(o) then
            local n, changed = 0, false
            local okE = pcall(B.yqxEach, o, function(id, tag, v)
                local base = orig[id .. "|" .. tag]
                if base then
                    if math.abs((v:get() or 0) - base) > 1e-6 then v:set(base); changed = true end
                    n = n + 1
                end
            end)
            if okE and changed then fixed, items = fixed + 1, items + n end
        end
    end
    if fixed > 0 then
        ROY.yqxFixN = ROY.yqxFixN + fixed
        if ROY.yqxFixN <= 30 then
            out("庞镇生存（打怪补回）：妖锯爆发——怪身上 %d 个侵蚀实例写回原版（%d 项，累计 %d 个）", fixed, items, ROY.yqxFixN)
        end
    end
    return fixed
end
-- 共享 Boss 分布式（11-29 用户："要改，不然房主离开了游戏就不能进行下去了"）：
-- 房主照旧排时间 / 场地（bossSchedule → requestBossAtSpawner → services.boss.request），只是 request 变成发一条 M_BOSS；
-- 之后谁先走近谁当主人。state(owner, stage) 按阶段查（全房间每个阶段只有一个 Boss，owner 参数不用）
ROY.BOSS_DIST = true
function ROY.bossAdapter(ms)
    local A = {}
    function A.reset() return true end
    function A.request(stage, _, rec, at) return ms.addBoss(stage, rec, at) ~= nil end
    -- stage 可以是 "challenge1#2"（第 2 个同伴，标记用）。dead = 整组都倒了（主 Boss + 同伴）；selfDead = 这一只倒了
    function A.state(_, stage)
        local base, k = tostring(stage):match("^(.-)#(%d)$")
        local main = ms.bossDef(base or stage)
        if not main then return nil end
        local d = main
        if k then
            d = ms.defs[ms.compId(main.id, tonumber(k))]
            if not d then return nil end
        end
        local rec = ROY.bossList()[main.boss] or {}
        if k then rec = (rec.companions or {})[tonumber(k)] or {} end
        local l = ms.locals[d.id]
        local groupDead = ms.groupDead(main)
        return { id = d.id, owner = d.owner, stage = stage, recId = rec.id, name = rec.name, hp = d.frac, maxHp = ms.FRAC,
                 hasHandle = not groupDead, handleActive = l ~= nil, dead = (k ~= nil and d.dead == true) or (k == nil and groupDead), selfDead = d.dead == true,
                 queued = false, x = d.x, y = d.y, z = d.z, killer = main.killer, mobOwner = d.owner, companions = #ms.members(main) }
    end
    function A.step() return true end
    function A.errors() return {} end
    function A.onMessage() return false end      -- 旧的 B_* 消息不再用
    function A.onMapLoad() return true end
    function A.stop() return true end
    function A.stats() return { pending = 0, abilityStreams = 0 } end
    function A.byActor(a)
        local okA, addr = pcall(function() return a:GetAddress() end)
        return okA and ms.byAddr(addr) or nil
    end
    return A
end
-- 每帧：各台按种子算出这局的怪（交手开始算时间；11-30 起不再由房主排名单），本机在庞镇主图交手、没出局时生成身边的怪
function ROY.mobSyncStep(tn)
    local ms = ROY.MOB_SYNC and BOX__.services and BOX__.services.mobs
    if not ms then return end
    -- 关刷怪（ROY.SPAWN_MOBS = false）= 小怪 / 精英数量是 0，Boss 照常
    if not ROY.SPAWN_MOBS and not ROY.mobsZeroed then
        ROY.mobsZeroed = { dens = ms.DENSITY }
        ms.DENSITY = { normal = 0, elite = 0 }
    elseif ROY.SPAWN_MOBS and ROY.mobsZeroed then
        ms.DENSITY, ROY.mobsZeroed = ROY.mobsZeroed.dens, nil
    end
    local fight = rule().st == "fight"
    if fight then ROY.fightSeenAt = ROY.fightSeenAt or tn end
    local materialize = fight and playing() and not ROY.isOut and ROY.on == true and myMap() == DATA.WORLD and ROY.settled(tn)
    -- 12-01：Boss 预载不用等计时开始（出生点那 10 秒、复活定住那几秒就能读）：到过出生点、在庞镇主图、换图后稳了就给位置
    local here
    if fight and ROY.arrived and not ROY.isOut and myMap() == DATA.WORLD and ROY.settled(tn) and not ROY.loading() then
        local _, l = ROY.here()
        here = l
    end
    -- 12-02 用户"观战，看不到游戏中玩家身边的怪"：出局 / 只看的人在庞镇主图观战时，按镜头位置摆怪物替身（不认领、不当主人）
    local watch
    if fight and not materialize and myMap() == DATA.WORLD      -- 不看 ROY.on：观众没到过出生点，ROY.on 一直是 false（12-02 双开实测） and ROY.settled(tn) and not ROY.loading()
        and mp.specViewLoc then
        local okV, v = pcall(mp.specViewLoc)
        if okV and v then watch = v end
    end
    ms.step(tn, {
        elapsed = ROY.fightSeenAt and (tn - ROY.fightSeenAt) or nil,
        materialize = materialize,
        here = here,
        watch = watch,
    })
    ROY.reviveStep(tn, ms)      -- 12-03 无限局每 30 分钟小怪复活
    ROY.fallStep(tn)
end

end
