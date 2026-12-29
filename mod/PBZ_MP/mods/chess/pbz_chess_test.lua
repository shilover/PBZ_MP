-- pbz_chess_test.lua —— 自走棋进游戏验证（net/chess_test_on.txt 在才有；步骤和通过标准见 docs/AUTOCHESS.md）
-- 面板「自走棋验证」点一下跑一步，或往 net/chess_cmd.txt 写一行：step 1 / step 2 / … / pairs / stop / aggro none|stuck|death。结果写日志「自走棋验证」
return function(o)
local R, ST, C, TT, G, T, out, clock = o.R, o.ST, o.C, o.TT, o.G, o.T, o.out, o.clock
local X = { hits = {}, base = {} }
local J                 -- 这一步：{ step, list = { { a, b, … } }, i, res = {} }
local function u(id, star) return { id = id, star = star or 1 } end
local function team(list, star)      -- 按职业摆：射手后排，其他前排
    local t = {}
    for _, id in ipairs(list) do
        for _, c in ipairs(R.UNIT[id].job == "she" and R.REAR or R.FRONT) do if not t[c] then t[c] = u(id, star); break end end
    end
    return t
end
local ALL = {}
for i, v in ipairs(R.LIST) do ALL[i] = v.id end
local function slice(from, n, step) local t = {}; for i = 0, n - 1 do t[#t + 1] = ALL[(from + i * step) % #ALL + 1] end return t end
function X.plan(step)
    local l = {}
    local function add(a, b, tag, sa, sb) l[#l + 1] = { a = team(a, sa), b = team(b, sb), tag = tag } end
    if step == 1 then      -- 不指定目标、不推，看会不会自己打
        add({ "thug" }, { "sword" }, "1v1"); add({ "shield" }, { "spear" }, "1v1"); add({ "doll" }, { "river" }, "1v1")
    elseif step == 2 then      -- 同一种棋子互打（12-28 实测刀客比暴徒强太多，混着比看不出星级）：先两场 1 星对 1 星量每一招的原伤害，再 2 星对 1 星、换边，共 10 场
        add({ "thug" }, { "thug" }, "base"); add({ "sword" }, { "sword" }, "base")
        for i = 1, 10 do
            local odd = i % 2 == 1
            local u = i % 4 < 2 and "thug" or "sword"
            add({ u }, { u }, odd and "a2" or "b2", odd and 2 or 1, odd and 1 or 2)
        end
    elseif step == 3 then for i = 1, 5 do add(slice(i, 3, 2), slice(i + 1, 3, 2), "3v3") end
    elseif step == 4 then for i = 1, 10 do add(slice(i * 2, 4, 1), slice(i * 2 + 4, 4, 1), "4v4") end
    elseif step == 5 then for i = 1, 3 do add(slice(i, 6, 2), slice(i + 1, 6, 2), "6v6") end
    elseif step == 6 then for _, id in ipairs(ALL) do add({ id }, { id }, id) end      -- 每只自己打自己：刷不刷得出、打不打得死、绝技放没放出来
    elseif step == 7 then      -- 量强弱：每只打四只老棋子，特点和 BODY 都关着，25 秒看谁剩得多（tools/chess/balance.py 7 算 RAW）
        for _, a in ipairs(X.ANCHOR) do for _, id in ipairs(ALL) do if not X.OLD[id] and not R.LAZY[id] and (not X.redo or math.abs(math.log(R.RAW[id] or 1.0)) > 0.4) then add({ id }, { a }, id .. "/" .. a) end end end
    elseif step == 8 then      -- 有毛病的几只各打一只普通的
        for _, id in ipairs({ "dashi", "dog" }) do for _, v in ipairs({ "captain", "doctor", id == "dashi" and "xiaokui" or "ice" }) do add({ id }, { v }, id .. "/" .. v) end end
    elseif step == 9 then for i = 1, 2 do add({ "thug", "sword", "spear" }, { "thug", "sword", "spear" }, "fx" .. i) end      -- 看消散特效：站着不动，六只各放一种
    elseif step == "pairs" then for i = 1, #ALL do for k = i + 1, #ALL do add({ ALL[i] }, { ALL[k] }, ALL[i] .. "/" .. ALL[k]) end end end      -- 两两对打，给平衡系数用
    return l
end
local FXD = "/PBZVFXPack/VFX/BattleFX/"
X.FX = { FXD .. "Common/NS_DeathDissolve_001.NS_DeathDissolve_001", FXD .. "Common/NS_CommonFade.NS_CommonFade", FXD .. "FeiZei/NS_FeiZei_Disappear_101.NS_FeiZei_Disappear_101",
    FXD .. "MaskAssassin_Iron/NS_MaskAssassin_Iron_Disappear_001.NS_MaskAssassin_Iron_Disappear_001", FXD .. "MoYuan/NS_MoYuan_Fade_002.NS_MoYuan_Fade_002", FXD .. "Dogtamer/NS_DogTamer_Disappear_001.NS_DogTamer_Disappear_001" }
X.ANCHOR, X.OLD = { "sword", "spear", "captain", "netter" }, {}
for id in ("thug shield dart sword spear doll captain umbrella river twin cannon netter"):gmatch("%a+") do X.OLD[id] = true end      -- 12-29 两两量过的 12 只
local function bare(on)      -- 只比身板
    ST.K.off = on
    if on then for id, v in pairs(R.UNIT) do v.bal = R.RAW[id] or 1.0 end else R.setBal() end
end
local function say(a, b) if o.notice then pcall(o.notice, a, b or "", 4.0) end end
function X.start(step)
    if C.state() then say(T("请先退出自走棋", "QUIT AUTO CHESS FIRST")); return false end
    if J then X.stop("换一步") end
    if not TT.ready() then X.want = step; return TT.enter({ name = T("自走棋验证", "AUTO CHESS TEST"), onLoaded = function() X.go = true end }) end
    local ok, why = ST.open()
    if not ok then out("!! 自走棋验证：开不了：%s", tostring(why)); return false end
    J = { step = step, list = X.plan(step), i = 0, res = {}, frames = 0, aggro = ST.AGGRO, push = ST.PUSH }
    if step == 1 then ST.AGGRO, ST.PUSH = X.mode or "none", (X.mode or "none") ~= "none" end      -- 没用 aggro 命令指定过 = 完全放手
    TT.quiet = true
    if step == 7 or step == "pairs" then bare(true) end
    local seen, ids = {}, {}
    for _, b in ipairs(J.list) do for _, s in ipairs({ "a", "b" }) do for _, v in pairs(b[s]) do if not seen[v.id] then seen[v.id] = true; ids[#ids + 1] = v.id end end end end
    local me = J
    ST.preload(R.needs(ids), function() if J == me then X.next() end end)
    if o.loop then o.loop("自走棋验证", function() return J == me end, function() me.frames = me.frames + 1 end, { travel = "skip" }) end
    out("自走棋验证：第 %s 步，%d 场，指定目标 %s、推 %s", tostring(step), #J.list, ST.AGGRO, tostring(ST.PUSH))
    return true
end
function X.next()
    J.i = J.i + 1
    local b = J.list[J.i]
    if not b then X.report(); return end
    J.bout, J.at, J.f0, J.near = b, clock(), nil, nil
    J.last = {}
    ST.deploy({ a = b.a, b = b.b })
end
-- 每一下伤害：按「谁的哪一招打谁」分开记
local function collect()
    if not G.takenSince then return end
    for _, m in ipairs(ST.pieces()) do
        local l = J.last[m]
        if not l then l = { t = clock(), hp = m.hpMax }; J.last[m] = l end
        if m.state == "fight" then
            for _, h in ipairs(G.takenSince(m.a, l.t, l.hp)) do
                l.t, l.hp = h.t, h.hp or l.hp
                if h.dmg and h.dmg > 0.5 then
                    l.n, l.sum, l.at = (l.n or 0) + 1, (l.sum or 0) + h.dmg, h.t
                    local k, tag = m.u.id, J.bout.tag      -- 只按挨打的是谁分：载荷里的子弹是运行时对象，名字每下都不同，认不出招
                    local s = tag == "base" and "base" or (tag == "a2") == (m.side == "b") and "from2" or "to2"      -- from2 = 2 星打 1 星，to2 = 1 星打 2 星
                    if tag == "base" or tag == "a2" or tag == "b2" then
                        X.hits[k] = X.hits[k] or {}
                        X.hits[k][s] = X.hits[k][s] or {}
                        table.insert(X.hits[k][s], h.dmg)
                    end
                end
            end
        end
        local p1 = G.getP1()
        local ok, d = false, nil
        if m.state ~= "dead" and ST.mine(m) then ok, d = pcall(function() local a, b = m.a:K2_GetActorLocation(), p1:K2_GetActorLocation(); return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) end) end
        if ok and d and (not J.near or d < J.near) then J.near = d end
    end
end
function X.median(t) if not t or #t == 0 then return nil end t = { table.unpack(t) }; table.sort(t); return t[(#t + 1) // 2] end
-- 2 星那些伤害是原伤害的几倍：招名认不出来，就看有多少下除以倍数后正好是量到过的原伤害（差 2% 以内）。
-- 只在 ×1（没生效）和 ×k（应有的）里选，七成以上对得上才算；返回 倍数或 nil, 对上几下, 共几下
function X.scale(hits, kind, k)
    local best, at, n = nil, 0, 0
    for _, c in ipairs({ k, 1.0 }) do
        local hit = 0
        n = 0
        for _, u in pairs(hits) do
            for _, v in ipairs(u[kind] or {}) do
                n = n + 1
                for _, b in ipairs(u.base or {}) do if math.abs(v / (b * c) - 1) < 0.02 then hit = hit + 1; break end end
            end
        end
        if n > 0 and hit >= n * 0.7 and hit > at then best, at = c, hit end
    end
    return best, at, n
end
local function done(win, s)
    local dt = math.max(0.1, s.sec)
    local r = { win = win, sec = s.sec, tag = J.bout.tag, stuck = s.stat.stuck, gone = s.stat.gone, out = s.stat.out, bad = s.stat.coefBad, rewrote = s.stat.rewrote, fps = J.f0 and (J.frames - J.f0) / dt or 0 }
    J.res[#J.res + 1] = r
    out("自走棋验证：第 %s 步 %d / %d（%s）%s，%.1f 秒，%d 对 %d，发呆 %d、凭空没了 %d、出界 %d、系数没写成 %d / 被改回 %d，%.0f 帧，离玩家最近 %.0f 米",
        tostring(J.step), J.i, #J.list, r.tag, win, r.sec, s.a.alive, s.b.alive, r.stuck, r.gone, r.out, r.bad, r.rewrote, r.fps, (J.near or 0) / 100)
    -- 没分出胜负时要分清是打不动还是没接上：剩多少血、挨了几下、最后一下在多久前、两只离多远
    local ps, txt = ST.pieces(), {}
    for _, m in ipairs(ps) do
        local l = J.last[m] or {}
        txt[#txt + 1] = string.format("%s%d(%s) 剩 %.0f/%.0f，挨 %d 下共 %.0f，最后一下 %s", m.u.id, m.u.star or 1, m.side, m.state == "dead" and 0 or (m.hp or 1.0) * (m.hpMax or 0), m.hpMax or 0, l.n or 0, l.sum or 0, l.at and string.format("%.0f 秒前", clock() - l.at) or "没有")
    end
    if #ps == 2 and win == "timeout" and ST.mine(ps[1]) and ST.mine(ps[2]) then
        local ok, d = pcall(function() local a, b = ps[1].a:K2_GetActorLocation(), ps[2].a:K2_GetActorLocation(); return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2) end)
        if ok then txt[#txt + 1] = string.format("相距 %.1f 米", d / 100) end
    end
    out("自走棋验证：    %s", table.concat(txt, "；"))
    ST.clear("验证一场结束")
    J.gapTill, J.bout = clock() + 1.5, nil
end
-- 通过没有：返回 true / false / nil（只记数）, 说明
function X.judge(step, res, hits)
    local n, clean, stuck, fps = #res, 0, 0, 0
    for _, r in ipairs(res) do
        if r.win ~= "timeout" and r.gone == 0 then clean = clean + 1 end
        if r.stuck > 0 then stuck = stuck + 1 end
        fps = fps + r.fps / math.max(1, n)
    end
    local s = string.format("%d / %d 场正常分胜负，%d 场有发呆，平均 %.0f 帧", clean, n, stuck, fps)
    if step == 1 then return clean == n and n >= 3, s end
    if step == 2 then
        local win, m = 0, 0
        for _, r in ipairs(res) do if r.tag ~= "base" then m = m + 1; if r.win == r.tag:sub(1, 1) then win = win + 1 end end end
        local d, da, dn = X.scale(hits, "from2", R.STAR[2])
        local t, ta, tn = X.scale(hits, "to2", 1 / R.STAR[2])
        local ok = d == R.STAR[2] and t == 1 / R.STAR[2]
        local function f(v, a, n, w) return string.format("%s（应 ×%.2f），%d / %d 下对得上", v and string.format("×%.2f", v) or "没量到", w, a, n) end
        return ok and win >= math.ceil(m * 0.8), s .. string.format("；2 星赢 %d / %d；造成 %s；承受 %s", win, m, f(d, da, dn, R.STAR[2]), f(t, ta, tn, 1 / R.STAR[2]))
    end
    if step == 3 then return clean >= 4, s end
    if step == 4 then return clean >= 9 and stuck <= 3 and fps >= 45, s end
    return nil, s
end
function X.report()
    local ok, s = X.judge(J.step, J.res, X.hits)
    out("自走棋验证：第 %s 步%s：%s", tostring(J.step), ok == nil and "结束" or ok and "通过" or "没过", s)
    if (J.step == 6 or J.step == 8) then
        local bad = {}
        for i, r in ipairs(J.res) do if r.win == "timeout" or r.gone > 0 or r.stuck > 0 then bad[#bad + 1] = r.tag .. "(" .. r.win .. ")" end end
        out("自走棋验证：  不正常的 %d 只：%s", #bad, table.concat(bad, " "))
        for _, v in ipairs(R.LIST) do
            local s = ST.casts[v.id]
            if v.sk and v.sk.ga then out("自走棋验证：  %s 的招 %s：放出 %d、没放出 %d", v.id, v.sk.ga:match("([%w_]+)$"), s and s.ok or 0, s and s.no or 0) end
        end
    end
    if J.step == 2 then
        local function list(t) local r = {}; for _, v in ipairs(t or {}) do r[#r + 1] = string.format("%.1f", v) end; return table.concat(r, " ") end
        for k, h in pairs(X.hits) do out("自走棋验证：  %s 挨的每一下  原：%s；被 2 星打：%s；自己 2 星时：%s", k, list(h.base), list(h.from2), list(h.to2)) end
    end
    say(ok == nil and T("验证结束", "TEST DONE") or ok and T("验证通过", "TEST PASSED") or T("验证未通过", "TEST FAILED"), s)
    X.last = { step = J.step, ok = ok, text = s }
    X.stop("这一步做完")
end
function X.stop(why, world)
    X.want, X.go = nil, nil
    if not J then return end
    ST.AGGRO, ST.PUSH = J.aggro, J.push
    bare(false)
    J, TT.quiet = nil, nil
    if world == false then ST.forget(why) else ST.close(why) end
end
function X.onMapPre() if J then X.stop("换图", false) end end
function X.command(line)
    local a, b = line:match("^%s*(%S+)%s*(%S*)")
    if a == "step" then X.hits = tonumber(b) == 2 and {} or X.hits; return X.start(tonumber(b))
    elseif a == "redo" then X.redo = true; return X.start(7)      -- 只重量上次偏得多的
    elseif a == "pairs" then return X.start("pairs")
    elseif a == "stop" then X.stop("命令"); return true
    elseif a == "aggro" and (b == "none" or b == "stuck" or b == "death") then
        ST.AGGRO, X.mode = b, b
        if J then J.aggro = b end
        return true
    elseif a == "play" then X.auto = b == "auto"; return C.play()      -- play = 开一局自己点；play auto = 自动买棋跑完一局
    elseif a == "auto" then X.auto = b ~= "off"; return true
    elseif a == "trio" then      -- trio = 开一场单人三阵对决自己点；trio auto = 自动打完；trio watch = 不开场，只替我点（联机两边各写一次）；trio off
        if b == "show" then return X.duelShow() end      -- trio show = 把此刻两边的阵容、探查、换组写进日志
        X.duel = (b == "auto" or b == "watch") and {} or nil
        if b == "watch" or b == "off" then return true end
        return C.play("trio")
    elseif a == "giveup" then local n = C.net; if n and n.giveUp then n.giveUp("验证命令") end return n ~= nil      -- 联机弃权（面板上的「弃权」）
    elseif a == "jit" then X.jitter(tonumber(b) or 10); return true      -- 量抖动：jit 秒数；来回挪、来回转、换动作的次数，按棋子写日志
    elseif a == "f1" then return o.hook ~= nil and o.hook.ask("base.f1") ~= nil      -- 双开时真的 F1 两份都收到，用这个只按一边
    elseif a == "leave" then X.stop("命令"); return TT.leave() end
    return false
end
-- 量抖动：每帧记位置 / 朝向 / 动作。来回 = 相邻两帧往相反方向挪（各超过 1.5 厘米）；转 = 朝向来回（各超过 2 度）
function X.jitter(sec)
    local all, t0, n = { t = clock() }, clock(), 0
    local function yawd(a, b) return (a - b + 540.0) % 360.0 - 180.0 end
    X.jit = all
    local function note(m, q, l, what, d0, d1)      -- 头几次来回的细节：两帧各挪多少、跟随方式、移动模式、和对面差多高多远
        q.ev = q.ev or {}
        if #q.ev >= 14 then return end
        local fol, mm = m.h and m.h.fol, nil
        pcall(function() mm = m.a.CharacterMovement.MovementMode end)
        q.ev[#q.ev + 1] = string.format("%.2f%s %.1f/%.1f %s 模式%s 差高%.0f 差远%.0f", clock() - t0, what, d0, d1, fol and tostring(fol.mode) or "-", tostring(mm), fol and fol.z - l.Z or 0, fol and math.sqrt((fol.x - l.X) ^ 2 + (fol.y - l.Y) ^ 2) or 0)
    end
    o.loop("自走棋量抖动", function() return X.jit == all end, function()
        n = n + 1
        for _, m in ipairs(ST.pieces()) do
            if m.id and m.state ~= "dead" and ST.mine(m) then
                local ok, e = pcall(function()
                    local q = all[m.id] or { u = m.u.id .. m.side, back = 0, zb = 0, turn = 0, acts = 0, far = 0, stop = 0, go = 0, w0 = 0, a = 0, p = 0, err = 0, list = {}, tr = {} }
                    all[m.id] = q
                    local l, r = m.a:K2_GetActorLocation(), m.a:K2_GetActorRotation()
                    local mon = m.a:GetCurrentMontage()
                    local name = mon and mon:IsValid() and mon:GetFName():ToString() or "-"
                    if q.x then
                        local dx, dy, dz, dw = l.X - q.x, l.Y - q.y, l.Z - q.z, yawd(r.Yaw, q.w)
                        if q.dx and math.sqrt(dx * dx + dy * dy) > 1.5 and math.sqrt(q.dx ^ 2 + q.dy ^ 2) > 1.5 and dx * q.dx + dy * q.dy < 0 then q.back = q.back + 1; note(m, q, l, "平", math.sqrt(q.dx ^ 2 + q.dy ^ 2), math.sqrt(dx * dx + dy * dy)) end
                        if q.dz and dz * q.dz < 0 and math.abs(dz) > 1.0 and math.abs(q.dz) > 1.0 then q.zb = q.zb + 1; note(m, q, l, "高", q.dz, dz) end
                        if q.dw and dw * q.dw < 0 and math.abs(dw) > 2.0 and math.abs(q.dw) > 2.0 then q.turn = q.turn + 1 end
                        local d, fol = math.sqrt(dx * dx + dy * dy), m.h and m.h.fol
                        q.far = math.max(q.far, d)
                        if d > 1.5 then q.go = q.go + 1; if q.d0 and q.d0 < 0.3 then q.stop = q.stop + 1 end end      -- 走走停停
                        q.d0 = d
                        if name == "-" and d > 1.0 then      -- 走着：朝哪走（相对脸的方向）、动画按什么选前后左右
                            local ang = yawd(math.deg(math.atan(dy, dx)), r.Yaw)
                            local k = math.abs(ang) < 45 and "前" or math.abs(ang) > 135 and "后" or "侧"
                            q.walk = q.walk or {}
                            local c = q.walk[k] or { n = 0 }
                            q.walk[k] = c
                            c.n = c.n + 1
                            if c.n == 12 then
                                -- 12-29：空对象先看 IsValid 再读，直接 GetFName 会让游戏崩（14:19 两份都崩过）
                                local function ok1(x) return x ~= nil and type(x) == "userdata" and x:IsValid() end
                                local cm = m.a.CharacterMovement
                                local mesh = m.a.Mesh
                                local an = ok1(mesh) and mesh:GetAnimInstance() or nil
                                local ct = m.a.Controller
                                c.s = string.format("%.0f度 脸 %.0f 控制 %s 随移动转 %s 随控制转 %s 限速 %.0f 横移 %s 方向 %s", ang, r.Yaw, ok1(ct) and string.format("%.0f", ct:GetControlRotation().Yaw) or "无",
                                    tostring(cm.bOrientRotationToMovement), tostring(cm.bUseControllerDesiredRotation), cm.MaxWalkSpeed, ok1(an) and tostring(an.Strafe) or "?", ok1(an) and tostring(an.VelocityDirectionStrafe) or "?")
                            end
                        end
                        if n > 90 and #q.tr < 70 and (d > 0.3 or #q.tr > 0) then q.tr[#q.tr + 1] = string.format("%d:%.1f", math.floor((clock() - all.t) * 1000 + 0.5), d) end
                        if fol and fol.mode then local k = fol.mode == "walk" and "w0" or fol.mode:sub(1, 1); q[k] = (q[k] or 0) + 1; q.err = q.err + math.sqrt((fol.x - l.X) ^ 2 + (fol.y - l.Y) ^ 2) end
                        q.dx, q.dy, q.dz, q.dw = dx, dy, dz, dw
                    end
                    if name ~= q.name then q.acts = q.acts + 1; q.name = name; if #q.list < 40 then q.list[#q.list + 1] = string.format("%.2f:%s", clock() - t0, (name:gsub("_Montage", ""))) end end
                    q.x, q.y, q.z, q.w = l.X, l.Y, l.Z, r.Yaw
                end)
                if not ok and not all.err then all.err = true; out("!! 量抖动：%s", tostring(e)) end
            end
        end
        all.t = clock()
        if clock() - t0 >= sec then
            X.jit = nil
            local ids = {}
            for id in pairs(all) do if type(id) == "number" then ids[#ids + 1] = id end end
            table.sort(ids)
            for _, id in ipairs(ids) do
                local q = all[id]
                out("量抖动 #%d %s：%d 帧，来回 %d、上下 %d、转 %d、换动作 %d、单帧最远 %.0f、在动 %d 帧、停了又动 %d；走 %d 招 %d 摆 %d 平均差 %.0f；%s", id, q.u, n, q.back, q.zb, q.turn, q.acts, q.far, q.go, q.stop, q.w0 or 0, q.a, q.p, q.err / math.max(1, n), table.concat(q.list, " "))
                out("量抖动逐帧 #%d %s（毫秒:厘米）：%s", id, q.u, table.concat(q.tr, " "))
                for k, c in pairs(q.walk or {}) do out("量走路 #%d %s：%s %d 帧；%s", id, q.u, k, c.n, tostring(c.s)) end
                if q.ev then out("量抖动细节 #%d %s：%s", id, q.u, table.concat(q.ev, "；")) end
            end
        end
    end, { travel = "skip" })
end
-- 自动买棋：先买手里已有的（凑 2 星），再补满能上场的数，剩下的钱买经验；上场交给开战时的自动补位
function X.autoBuy()
    local s = C.state()
    if not (X.auto and s and s.phase == "prep") or X.autoRound == s.round .. "/" .. s.serial then return end
    if s.till - clock() > R.PREP - 3 then return end      -- 留 3 秒给人看
    X.autoRound = s.round .. "/" .. s.serial
    local P = s.P
    local function own(id) for _, w in ipairs({ "bench", "board" }) do for _, u in pairs(P[w]) do if u.id == id and u.star < 2 then return true end end end end
    for pass = 1, 2 do
        for i = 1, 5 do
            local id = P.shop[i]
            if id and P.gold >= R.UNIT[id].cost and (own(id) or pass == 2 and R.count(P.bench) + R.count(P.board) < R.pop(P.xp) + 2) then R.buy(P, i) end
        end
    end
    if R.count(P.bench) + R.count(P.board) > R.pop(P.xp) then R.buyXp(P) end
    out("自走棋验证：自动买完，金币剩 %d，场上 %d、备战 %d、人口 %d", P.gold, R.count(P.board), R.count(P.bench), R.pop(P.xp))
    C.ready()
end
-- 三阵对决自动打：每个阶段停几秒（好截图），布阵 → 放两个技能、换一步、猜一组 → 继续
function X.duelStep()
    local A, s = X.duel, C.state()
    if not A or not (s and s.trio) then return end
    local D, SC, Q = o.D, o.D.SC, o.D.Q
    local key = s.round .. s.phase .. tostring(s.g)
    if A.key ~= key then
        if A.fr then out("三阵验证：%s 用了 %.1f 秒，%.0f 帧/秒", A.key, clock() - A.at, (X.frames - A.fr) / math.max(0.1, clock() - A.at)) end
        A.key, A.at, A.fr, A.n = key, clock(), X.frames, 0
    end
    if clock() - A.at < 4.0 + 2.0 * A.n then return end
    if s.phase == "plan" and D.planning(s) then
        if A.n == 0 then D.auto(s) else D.ready(s) end
    elseif s.phase == "scout" and not s.me.done then
        if A.n < 2 then
            for _, sk in ipairs(s.me.sk) do
                if D.canCast(s, sk) then local arg = SC.randomArg(sk, math.random, s.foe.roster); out("三阵验证：放 %s %s", sk.name, tostring((D.cast(s, sk.id, arg)))); break end
            end
        elseif A.n == 2 then
            local done
            for _, v in ipairs(Q.each(s.me.army)) do for g = 1, 3 do      -- 找一只能挪到别组空格的
                local k = not done and D.shifted(s) == 0 and g ~= v.g and Q.seat(s.me.army[g], v.u.id)
                if k then done = D.edit(s, Q.move(s.me.army, v.g, v.k, g, k)) end
            end end
            out("三阵验证：换组 %s，用了 %d / %d 只", tostring(done), D.shifted(s), D.shift(s.me))
            D.guess(s, 1 + s.round % 3)
        else D.ready(s) end
    elseif s.phase == "result" then if A.n > 0 then D.ready(s) end
    else return end
    A.n = A.n + 1
end
function X.duelShow()
    local s, D, Q = C.state(), o.D, o.D.Q
    if not (s and s.trio) then return false end
    local function army(a) local t = {}; for _, v in ipairs(a and Q.each(a) or {}) do t[#t + 1] = string.format("%d.%d%s%d", v.g, v.k, v.u.id, v.u.star) end return table.concat(t, " ") end
    for n, p in pairs({ ["己"] = s.me, ["对"] = s.foe }) do
        local q, t = p == s.me and s.foe or s.me, {}
        for _, v in ipairs(p.notes or {}) do t[#t + 1] = string.format("%s=%s%s", v.sk.name, tostring(v.key), q.lock and v.key and D.lied(q, v) and "(假)" or "") end
        out("三阵验证：第 %d 局 %s %s方 %s：锁 %s | 现 %s | 换 %s | 探 %s", s.round, s.phase, n, p.role, army(p.lock), army(p.army), p.lock and Q.shifted(p.lock, p.army) or "-", table.concat(t, "、"))
    end
    return true
end
function X.step()
    X.autoBuy()
    X.duelStep()
    local f = io.open(o.dir .. "/chess_cmd.txt", "r")
    if f then
        local l = f:read("l"); f:close(); os.remove(o.dir .. "/chess_cmd.txt")
        if l then out("自走棋验证：命令 %s → %s", l, tostring(X.command(l))) end
    end
end
X.frames = 0
if o.loop then o.loop("三阵验证数帧", function() return true end, function() X.frames = X.frames + 1 end, { travel = "skip" }) end
function X.tick()      -- 每 0.25 秒
    if X.go then X.go = nil; local s = X.want; X.want = nil; if s then X.start(s) end end
    if not J then return end
    if not (TT.ready() and ST.same()) then X.stop("角色或存档换了", false); return end
    ST.view()
    if not X.hooked and G.takenInstall then X.hooked = G.takenInstall(o.dir) == true end      -- 平时只有进多人房才挂；没挂上 5 秒试一次
    ST.step()
    if not J then return end
    if J.gapTill then if clock() >= J.gapTill then J.gapTill = nil; X.next() end return end
    if not J.bout then return end
    local p, s = ST.phase(), ST.status()
    if not s then return end
    if p == "wait" then ST.start(); return end
    if p == "deploy" then if clock() - J.at > C.DEPLOY_MAX then done("timeout", s) end return end
    if J.step == 9 and p == "fight" then
        if not J.fx then
            J.fx = clock()
            for i, m in ipairs(ST.pieces()) do
                pcall(function() ST.engine().aiOff(m.a); G.cutMontage(m.a) end)
                local f = X.FX[i]
                local ok, r, how = pcall(G.LO.spawnFx, m.a, f)
                out("自走棋验证：特效 %d %s（%s）%s", i, f:match("([%w_]+)$"), m.side .. m.u.id, tostring(ok and r) .. " " .. tostring(how))
            end
        elseif clock() - J.fx > 6.0 then J.fx = nil; done("draw", s) end
        return
    end
    if p == "fight" and not J.f0 then J.f0 = J.frames end
    collect()
    if s.a.alive == 0 or s.b.alive == 0 then done(s.a.alive == s.b.alive and "draw" or s.a.alive > 0 and "a" or "b", s)
    elseif s.sec >= (J.step == 7 and 25.0 or R.FIGHT) then done("timeout", s) end
end
function X.items(items, T_)
    local function row(l, act) items[#items + 1] = { label = l, act = act } end
    if J then row(string.format(T_("第 %s 步 %d / %d", "STEP %s  %d / %d"), tostring(J.step), J.i, #J.list)); row(T_("停止", "STOP"), function() X.stop("面板") end); return end
    if X.last then row(X.last.text) end
    for i, n in ipairs({ { "1 对 1", "1V1" }, { "2 星系数", "2-STAR SCALING" }, { "3 对 3", "3V3" }, { "4 对 4", "4V4" }, { "6 对 6", "6V6" }, { "逐只", "EACH PIECE" } }) do row(i .. " " .. T_(n[1], n[2]), function() X.command("step " .. i) end) end
    row(T_("两两对打", "ALL PAIRS"), function() X.start("pairs") end)
    row(T_("返回自己的存档", "RETURN TO YOUR SAVE"), function() X.stop("面板"); TT.leave() end)
end
function X.running() return J ~= nil end
return X
end
