-- base_uiprobe.lua —— 从 main.lua 原样搬出来的一段：界面探针 / 自动出招 / 读动画 / 替身生成收起钩子（拆分大文件，docs/SPLIT_FILES.md）。
-- 开头的 local 和结尾的 return 是生成的接线：用到的外面的局部变量从参数表 P__ 取，段外要用的名字从结尾 return 回去。
return function(P__)
local ROOT, NET_DIR, ST, NET, MATCH, abilitiesOf, out, G = P__.ROOT, P__.NET_DIR, P__.ST, P__.NET, P__.MATCH, P__.abilitiesOf, P__.out, P__.G
local full, pathOf, valid, try, rawProp, shortName, short, sameObj = P__.full, P__.pathOf, P__.valid, P__.try, P__.rawProp, P__.shortName, P__.short, P__.sameObj
local eachArr, getP1PC, getP1, puppet, now, attrOf, hpOf, setAttr = P__.eachArr, P__.getP1PC, P__.getP1, P__.puppet, P__.now, P__.attrOf, P__.hpOf, P__.setAttr
local ascOf, factionComp, factionName, anyToStr, setYaw, facePlayer, placeInFront, fileReadKV = P__.ascOf, P__.factionComp, P__.factionName, P__.anyToStr, P__.setYaw, P__.facePlayer, P__.placeInFront, P__.fileReadKV
local isAttackAbility, PROBE, uiWord = P__.isAttackAbility, P__.PROBE, P__.uiWord
MATCH.uiProbe = function(tag)
    out("========== 界面探针（%s）==========", tag)
    -- v0.11.6：UI 管理器的 PushCachedWidgetToLayer 不带"哪个玩家"参数，推测推给 GetCommonLocalPlayer()。
    -- 每个时间点都读它，和玩家1 自己的 LocalPlayer 对比
    local mgr = FindFirstOf("PBZUIManagerSubsystem")
    local okC, clp = pcall(function() return mgr:GetCommonLocalPlayer() end)
    local mine = rawProp(getP1PC(), "Player")
    out("[关键] UI 管理器 GetCommonLocalPlayer = %s；玩家1 的 LocalPlayer = %s；%s",
        (okC and valid(clp)) and short(pathOf(clp)) or ("<无效> " .. tostring(clp)), short(pathOf(mine)),
        (okC and valid(clp) and sameObj(clp, mine)) and "一致" or "★ 不一致")
    local gi = valid(mgr) and select(2, pcall(function() return mgr:GetOuter() end)) or nil
    local lps = valid(gi) and rawProp(gi, "LocalPlayers") or nil
    local names = {}
    eachArr(lps, function(_, lp) names[#names + 1] = valid(lp) and short(pathOf(lp)) or "<无效>" end)
    out("[关键] GameInstance.LocalPlayers（%d）：%s", #names, table.concat(names, "，"))
    local okL, lays = pcall(function() return FindAllOf("PrimaryGameLayout") end)
    local n = 0
    if okL and lays then
        for _, w in pairs(lays) do
            if valid(w) then
                n = n + 1
                local function call(fn)
                    local ok, r = pcall(function() return w[fn](w) end)
                    return ok and anyToStr(r) or "?"
                end
                out("[根布局 %d] %s", n, full(w))
                local function objOf(fn)
                    local ok, r = pcall(function() return w[fn](w) end)
                    return (ok and valid(r)) and short(pathOf(r)) or "-"
                end
                out("    IsInViewport=%s Visibility=%s OwningPlayer=%s OwningLocalPlayer=%s", call("IsInViewport"),
                    call("GetVisibility"), objOf("GetOwningPlayer"), objOf("GetOwningLocalPlayer"))
                PROBE.walkClass(w, uiWord, 30, 0, "[根布局 " .. n .. "]")
            end
        end
    end
    out("[根布局] 共 %d 个", n)
    for _, cn in ipairs({ "GameUIPolicy", "GameUIManagerSubsystem" }) do
        local okP, ps = pcall(function() return FindAllOf(cn) end)
        local m = 0
        if okP and ps then
            for _, o in pairs(ps) do
                if valid(o) then
                    m = m + 1
                    out("[%s %d] %s", cn, m, full(o))
                    PROBE.walkClass(o, nil, 30, 0, "[" .. cn .. "]")
                end
            end
        end
        out("[%s] 共 %d 个", cn, m)
    end
    -- v0.12.6：CommonUI 输入过滤（异步推界面会 SuspendInputForPlayer，推完才 Resume；推送被打断就一直挂着）
    do
        local mineLP = rawProp(getP1PC(), "Player")
        local okS, subs = pcall(function() return FindAllOf("CommonInputSubsystem") end)
        local cis
        for _, x in pairs((okS and subs) or {}) do
            local okO, o = pcall(function() return x:GetOuter() end)
            if valid(x) and okO and sameObj(o, mineLP) then cis = x end
        end
        if valid(cis) then
            local parts = {}
            for t, nm in pairs({ [0] = "键鼠", [1] = "手柄", [2] = "触屏" }) do
                local okF, f = pcall(function() return cis:GetInputTypeFilter(t) end)
                parts[#parts + 1] = string.format("%s 过滤=%s", nm, okF and tostring(f) or "?")
            end
            local okT, cur = pcall(function() return cis:GetCurrentInputType() end)
            out("[输入过滤] 玩家1 CommonInputSubsystem：%s；当前输入类型 %s", table.concat(parts, "，"), okT and tostring(cur) or "?")
        else
            out("[输入过滤] 没找到玩家1 的 CommonInputSubsystem")
        end
        local okA, acts = pcall(function() return FindAllOf("AsyncAction_PushContentToLayerForPlayer") end)
        local na = 0
        for _, a in pairs((okA and acts) or {}) do if valid(a) then na = na + 1 end end
        out("[输入过滤] 未完成 / 存活的异步推界面任务 %d 个", na)
    end
    -- v0.12.4：系统菜单控件是否被全局缓存、归属谁（假设：替身初始化时 Init Push Widget 把缓存的菜单控件归属改成了它）
    do
        local mine = getP1PC()
        for _, cn in ipairs({ "W_Systembase_C", "CommonActivatableWidget" }) do
            local okA, ws = pcall(function() return FindAllOf(cn) end)
            local n, lines = 0, {}
            if okA and ws then
                for _, w in pairs(ws) do
                    if valid(w) then
                        n = n + 1
                        local okO, o = pcall(function() return w:GetOwningPlayer() end)
                        local own = (okO and valid(o)) and (sameObj(o, mine) and "玩家1" or short(pathOf(o))) or "<无>"
                        local okV, inv = pcall(function() return w:IsInViewport() end)
                        if cn == "W_Systembase_C" or own ~= "玩家1" then
                            lines[#lines + 1] = string.format("%s[归属 %s，在视口 %s]", shortName(full(w)) or "?", own,
                                okV and tostring(inv) or "?")
                        end
                    end
                end
            end
            out("[菜单控件] %s 共 %d 个；%s：%s", cn, n, cn == "W_Systembase_C" and "全部" or "归属不是玩家1 的",
                table.concat(lines, " "))
        end
    end
    -- v0.12.1：BP_Player_Base 名字表里菜单逻辑引用 CanOpenSystemUI / CanOpenMapUI / CanOpen / IsOpen / PushSystemUI。
    -- v0.12.0 实测：恢复输入焦点后 Esc 能触发角色的菜单事件，但之后不调 PushContentToLayer_ForPlayer → 被某个条件拦下
    do
        local p1 = getP1()
        for _, fnName in ipairs({ "CanOpenSystemUI", "CanOpenMapUI", "CanOpen", "IsOpen", "PushSystemUI", "BeforePushSystemV1" }) do
            local okF, fs = pcall(function() return FindObjects(6, "Function", fnName, 0, 0, false) end)
            local where = {}
            if okF and type(fs) == "table" then
                for _, f in pairs(fs) do if valid(f) then where[#where + 1] = full(f) .. " (" .. PROBE.sigStr(PROBE.signature(f)) .. ")" end end
            end
            local okP, pv = pcall(function() return rawProp(p1, fnName) end)
            out("[菜单条件] %s：函数 %d 个 %s；角色上同名属性 = %s", fnName, #where, table.concat(where, " | "),
                okP and anyToStr(pv) or "?")
            -- 只有返回值、没有参数的就调一次（查询类）
            for _, f in pairs((okF and type(fs) == "table") and fs or {}) do
                local sig = valid(f) and PROBE.signature(f) or {}
                if #sig == 1 and sig[1].ret then
                    local owner = full(f):match("^%S+%s+(.-):[^:]+$") or ""
                    local target
                    if owner:find("BP_Player_Base", 1, true) or owner:find("Renewal", 1, true) then target = p1 end
                    if not target then
                        local okO, o = pcall(function() return FindFirstOf(owner:match("%.([%w_]+)$") or "") end)
                        target = okO and valid(o) and o or nil
                    end
                    if target then
                        local okC, r = pcall(function() return target[fnName](target) end)
                        out("    调用 %s.%s() = %s", short(pathOf(target)), fnName, okC and anyToStr(r) or ("失败 " .. tostring(r)))
                    end
                end
            end
        end
    end
    -- v0.11.9：① 玩家1 的 Enhanced Input 子系统上挂了哪些映射上下文（对所有已加载的 IMC 调 HasMappingContext）
    local mine2 = rawProp(getP1PC(), "Player")
    local sub
    local okS, subs = pcall(function() return FindAllOf("EnhancedInputLocalPlayerSubsystem") end)
    if okS and subs then
        for _, x in pairs(subs) do
            local okO, o = pcall(function() return x:GetOuter() end)
            if valid(x) and okO and sameObj(o, mine2) then sub = x end
        end
    end
    local okI, imcs = pcall(function() return FindAllOf("InputMappingContext") end)
    local on, off = {}, {}
    if valid(sub) and okI and imcs then
        for _, c in pairs(imcs) do
            if valid(c) then
                local nm = shortName(full(c)) or "?"
                local okH, has = pcall(function() return sub:HasMappingContext(c, {}) end)
                if okH and has == true then on[#on + 1] = nm else off[#off + 1] = nm .. (okH and "" or "(调用失败)") end
            end
        end
    end
    table.sort(on); table.sort(off)
    out("[映射] 玩家1 子系统 %s；已挂 %d 个：%s", valid(sub) and "找到" or "没找到", #on, table.concat(on, " "))
    out("[映射] 已加载但没挂 %d 个：%s", #off, table.concat(off, " "))
    -- ② 第一次时给角色蓝图里和菜单有关的输入事件挂钩子
    if not MATCH.menuEvtHooked then
        MATCH.menuEvtHooked = true
        local names = {}
        local okC, cls = pcall(function() return getP1():GetClass() end)
        local c = okC and cls or nil
        for _ = 1, 8 do
            if not valid(c) then break end
            local cpath = pathOf(c)
            pcall(function()
                c:ForEachFunction(function(f)
                    local n = "?"
                    pcall(function() n = f:GetFName():ToString() end)
                    if n:find("InpActEvt") and (n:find("Menu") or n:find("System") or n:find("Push") or n:find("Option")) then
                        names[#names + 1] = cpath .. ":" .. n
                    end
                end)
            end)
            local okP, sup = pcall(function() return c:GetSuperStruct() end)
            c = okP and sup or nil
        end
        -- v0.12.3 挂的"菜单流程"钩子（带 post 回调读蓝图函数参数）在 PushSystemUI 触发时直接崩（02:12:14），已删
        out("[菜单事件] 找到 %d 个：%s", #names, table.concat(names, " "))
        for _, path in ipairs(names) do
            local short2 = path:match(":(.+)$")
            local okR, errR = pcall(function()
                RegisterHook(path, function(ctx)
                    local who = "?"
                    pcall(function() who = short(pathOf(ctx:get())) end)
                    out("【菜单事件】%s 触发（角色 %s）", short2, who)
                end)
            end)
            out("  挂钩子 %s：%s", short2, okR and "成功" or ("失败 " .. tostring(errR)))
        end
    end
    -- v0.11.5：只在第一次（创建之前）列函数：找"注册玩家 / 设菜单归属"一类的入口。
    -- v0.11.4 实测：自己的根布局全程在视口、归属不变；第二玩家的根布局移除后也离开了视口 → 问题不在根布局
    if tag == "CreatePlayer 之前" then
        local FN_KW = { "Player", "Owner", "Owning", "Menu", "Pause", "Input", "Register", "Layout", "Root", "Push",
                        "Open", "Esc", "Back", "Controller", "Primary", "Focus", "Show" }
        local function fnWord(nm)
            for _, k in ipairs(FN_KW) do if nm:find(k) then return true end end
            return false
        end
        local pc = getP1PC()
        local okLP, lp = pcall(function() return pc:GetLocalPlayer() end)
        local targets = {
            { "UI 管理器", FindFirstOf("PBZUIManagerSubsystem") },
            { "UI 策略", FindFirstOf("PBZUIPolicy_C") },
            { "玩家控制器", pc },
            { "本地玩家", okLP and lp or nil },
        }
        for _, t in ipairs(targets) do
            if valid(t[2]) then
                out("[函数表 %s] %s", t[1], full(t[2]))
                PROBE.walkClass(t[2], fnWord, 40, 120, "[" .. t[1] .. "]")
            else
                out("[函数表 %s] 没找到", t[1])
            end
        end
    end
    out("========== 界面探针结束 ==========")
end

-- F2 实验（v0.11.0）：不用 CreatePlayer（会让游戏多一个本地玩家，菜单打不开），
-- 直接 SpawnActor 一个和玩家同类的角色代表对手，看它有没有技能、能不能出招伤人、菜单还能不能开。
-- 每按一次进一步：1 生成并检查  2 改敌对并出一招  3 销毁
local function npcExperiment()
    local p1 = getP1()
    if not valid(p1) then out("!! 没有玩家1"); return end
    MATCH.npcStep = (MATCH.npcStep or 0) % 3 + 1
    local st = MATCH.npcStep
    local npc = MATCH.npc
    if st == 1 and valid(npc) then
        -- v0.11.0 实测：销毁（K2_DestroyActor）玩家类角色直接崩。不再销毁，第 3 步只藏起来，这里拿出来复用
        local loc = try("npc loc", function() return p1:K2_GetActorLocation() end)
        local rot = try("npc rot", function() return p1:K2_GetActorRotation() end)
        if loc and rot then
            local r = math.rad(rot.Yaw)
            pcall(function() npc:K2_SetActorLocation({ X = loc.X + math.cos(r) * 300.0, Y = loc.Y + math.sin(r) * 300.0,
                Z = loc.Z + 50.0 }, false, {}, true) end)
        end
        pcall(function() npc:SetActorHiddenInGame(false) end)
        pcall(function() npc:SetActorEnableCollision(true) end)
        local cm = rawProp(npc, "CharacterMovement")
        if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end      -- MOVE_Walking
        out("== 实验 1/3：复用已生成的实验角色 %s，移到你前方 ==", short(pathOf(npc)))
        return
    end
    if st == 1 then
        local okC, cls = pcall(function() return p1:GetClass() end)
        local world = try("npc world", function() return p1:GetWorld() end)
        local loc = try("npc loc", function() return p1:K2_GetActorLocation() end)
        local rot = try("npc rot", function() return p1:K2_GetActorRotation() end)
        if not (okC and valid(cls) and valid(world) and loc and rot) then out("!! 实验：取类 / 世界 / 位置失败"); return end
        local r = math.rad(rot.Yaw)
        local pos = { X = loc.X + math.cos(r) * 300.0, Y = loc.Y + math.sin(r) * 300.0, Z = loc.Z + 50.0 }
        out("== 实验 1/3：SpawnActor(%s) 在你前方 300 ==", short(pathOf(cls)))
        out("  [步骤] SpawnActor")
        npc = try("spawn npc", function()
            return world:SpawnActor(cls, pos, { Pitch = 0.0, Yaw = rot.Yaw + 180.0, Roll = 0.0 })
        end)
        MATCH.npc = npc
        if not valid(npc) then out("!! 生成失败"); MATCH.npcStep = 0; return end
        out("  生成：%s；生成后控制器 %s", full(npc), full(rawProp(npc, "Controller")))
        out("  [步骤] SpawnDefaultController()")
        local okD, errD = pcall(function() npc:SpawnDefaultController() end)
        out("  SpawnDefaultController %s；现在控制器 %s", okD and "调用成功" or ("失败 " .. tostring(errD)),
            full(rawProp(npc, "Controller")))
        -- v0.11.0 实测：SpawnDefaultController 后仍没有控制器（玩家类的 AIControllerClass 大概是空的）。手动生成 AIController 再 Possess
        if not valid(rawProp(npc, "Controller")) then
            local aic = StaticFindObject("/Script/AIModule.AIController")
            out("  [步骤] SpawnActor(AIController)（类 %s）", tostring(valid(aic)))
            local ctl = valid(aic) and try("spawn aic", function()
                return world:SpawnActor(aic, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end) or nil
            out("  [步骤] Possess（控制器 %s）", full(ctl))
            local okP, errP = pcall(function() ctl:Possess(npc) end)
            out("  Possess %s；现在控制器 %s", okP and "调用成功" or ("失败 " .. tostring(errP)), full(rawProp(npc, "Controller")))
        end
        -- v0.11.0 实测：血量 0/0（属性没初始化）。抄玩家的属性，再用回满效果走一次通知
        for _, n in ipairs({ "Level", "Health_Max", "Health", "Attack", "Shachi_Max", "Shachi", "ShachiAttack", "Infliction_Max" }) do
            local v = attrOf(p1, n)
            if v then setAttr(npc, n, v) end
        end
        out("  抄属性后：血量 %s/%s 攻击 %s 杀气 %s/%s", tostring(hpOf(npc)), tostring(attrOf(npc, "Health_Max")),
            tostring(attrOf(npc, "Attack")), tostring(attrOf(npc, "Shachi")), tostring(attrOf(npc, "Shachi_Max")))
        local abs = abilitiesOf(npc) or {}
        local names = {}
        for i, a in ipairs(abs) do if i <= 12 then names[#names + 1] = a.name end end
        out("  ASC=%s 血量=%s/%s 阵营=%s 技能 %d 个：%s", tostring(valid(ascOf(npc))), tostring(hpOf(npc)),
            tostring(attrOf(npc, "Health_Max")), factionName(npc), #abs, table.concat(names, " "))
        out("  请看：1) 现在能不能打开菜单  2) 镜头还在你身上吗  3) 它站着还是倒着 / 有没有拿武器")
    elseif st == 2 then
        if not valid(npc) then out("!! 实验角色不在了"); MATCH.npcStep = 0; return end
        local fc = factionComp(npc)
        local okF = valid(fc) and pcall(function() fc:SetFaction({ TagName = FName("Faction.Enemy") }) end)
        out("== 实验 2/3：改敌对（%s，阵营 %s），朝你出一招 ==", okF and "成功" or "失败", factionName(npc))
        facePlayer(npc)
        local asc, used = ascOf(npc), nil
        for _, a in ipairs(abilitiesOf(npc) or {}) do
            if not used and a.name:match("^GA_Hun_%w+_A_C$") then
                local ok, r = pcall(function() return asc:TryActivateAbilityByClass(a.cls, true) end)
                out("  [步骤] TryActivateAbilityByClass(%s) -> %s", a.name, ok and tostring(r) or ("失败 " .. tostring(r)))
                if ok and r then used = a.name end
            end
        end
        if not used then out("  没有能激活的普攻（GA_Hun_*_A_C）") end
        out("  请看：它有没有挥刀？站在它面前会不会掉血？")
    else
        -- v0.11.0 实测：K2_DestroyActor 玩家类角色直接崩（01:18:32）。改成原地藏起来：隐藏 + 关碰撞 + 停掉移动
        -- （不能往地下挪：关了碰撞会一直掉到 KillZ，被引擎自动销毁 = 同样会崩）
        out("== 实验 3/3：原地藏起实验角色（不销毁，销毁会崩）==")
        if valid(npc) then
            local cm = rawProp(npc, "CharacterMovement")
            if valid(cm) then pcall(function() cm:DisableMovement() end) end
            pcall(function() npc:SetActorHiddenInGame(true) end)
            pcall(function() npc:SetActorEnableCollision(false) end)
        end
    end
end

-- v0.13.2 斩马刀对比实验（F2）：用户反馈 PvP 里杀气重击的耗血 / 吸血不显示（打怪正常）；v0.10.13 日志里放 ZhanMa_B/BB/DB
-- 时玩家血量完全不变。怀疑常驻的陪练锁血 GE_LockHealth。按 F2：第 1 次在"不锁血"下放一次 GA_Hun_ZhanMa_B_C，
-- 第 2 次在"锁血"下放一次；各自 2 秒后记血量变化
local function zhanmaTest()
    local p1 = getP1()
    if not valid(p1) then return end
    -- v0.13.3：空挥不耗血也不吸血（v0.13.2 实测 3085.5 → 3085.5，锁不锁血都一样）→ 只在命中时生效。
    -- 改测"砍中替身"：没联网时造替身放面前、设敌对（暂停阵营同步）、转身朝它放杀气重击
    if not valid(puppet()) and MATCH.autoCreate then MATCH.autoCreate() end
    local pup = puppet()
    if not valid(pup) then out("!! 实验：替身没造出来"); return end
    MATCH.zmHold = true
    placeInFront(pup, 180.0)
    local fc = factionComp(pup)
    pcall(function() fc:SetFaction({ TagName = FName("Faction.Enemy") }) end)
    local a = try("zm loc", function() return p1:K2_GetActorLocation() end)
    local b = try("zm pup", function() return pup:K2_GetActorLocation() end)
    if a and b then setYaw(p1, math.deg(math.atan(b.Y - a.Y, b.X - a.X))) end
    MATCH.zmStep = (MATCH.zmStep or 0) % 2 + 1
    local name = MATCH.zmStep == 1 and "GA_Hun_ZhanMa_B_C" or "GA_Hun_ZhanMa_A_C"
    local cls
    for _, x in ipairs(abilitiesOf(p1) or {}) do if x.name == name then cls = x.cls end end
    if not cls then out("!! 实验：玩家身上没有 %s（先换上斩马刀）", name); return end
    -- v0.13.4：满血时吸血看不出来（v0.13.3 实测命中替身 -1577，玩家仍 3085.5 = 上限），先把玩家血量压到一半
    local hm = attrOf(p1, "Health_Max")
    if hm then setAttr(p1, "Health", hm * 0.5) end
    local hp0, php0 = hpOf(p1), hpOf(pup)
    local ok, r = pcall(function() return ascOf(p1):TryActivateAbilityByClass(cls, true) end)
    out("== 斩马刀命中实验 %d/2：%s -> %s；之前 玩家血量 %.1f，替身血量 %.1f，替身阵营 %s ==", MATCH.zmStep, name,
        ok and tostring(r) or ("失败 " .. tostring(r)), hp0 or -1, php0 or -1, factionName(pup))
    MATCH.zmCheck = { at = now() + 3.0, hp0 = hp0, php0 = php0, name = name }
end

local function zhanmaCheck()
    local c = MATCH.zmCheck
    if not c or now() < c.at then return end
    MATCH.zmCheck = nil
    local hp1 = hpOf(getP1())
    local php1 = hpOf(puppet())
    out("== 斩马刀命中实验结果（%s）：玩家血量 %.1f → %.1f（%+.1f）；替身血量 %.1f → %.1f（%+.1f）==", c.name,
        c.hp0 or -1, hp1 or -1, (hp1 or 0) - (c.hp0 or 0), c.php0 or -1, php1 or -1, (php1 or 0) - (c.php0 or 0))
end

-- §154 测试用"自动出招"：真人对真人测伤害时，由外部工具让本机角色贴近对手、面向它、放指定招 N 次（双开时两份各自执行，
-- 不用电脑控制走位）。只在模组目录有 autohit.on 时才开（加载时看一次）；开着时每秒读一次 <net>/autohit.txt：
--   id=任意（换了才算新任务）  move=技能名（如 GA_Hun_WoodenSword_A_C）  n=次数  gap=间隔秒  close=1 先瞬移到对手面前 dist 远
local AUTOHIT = { on = false, id = nil, job = nil, readAt = -100, hold = nil, holdAt = -100,
                  -- §196 临时配装（equip=）不能被游戏存档写进去（11-09 实测：AutoSave0/1 的 MainWeapons 成了 [None, ZiMingJian]）
                  pushed = false, IDLE_POP = 15, CHECK_EVERY = 2.0, checkAt = -100, busyAt = -100, lastEquip = nil,
                  hooks = {}, SAVE_FNS = { TrySave = true, ForceSave = true, SaveAdvancedSaveGameNow = true } }
function AUTOHIT.xyz(v)
    local x, y, z = tostring(v or ""):match("^%s*(-?[%d.]+)%s*,%s*(-?[%d.]+)%s*,%s*(-?[%d.]+)")
    return x and { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } or nil
end
do local f = io.open(ROOT .. "/autohit.on", "r"); if f then f:close(); AUTOHIT.on = true end end
AUTOHIT.LEDGER = NET_DIR .. "/autohit_pushed.txt"

-- §196 equip= / sequip= 用的是游戏的临时整套配装（PushEquippedWeapons）。它只是把当前配装换掉、另存一份快照等 Pop——
-- 换着的时候游戏自动存档（敲钟传送 / 过图 / 定时）会把换上的配装当成真配装写进存档（11-09 实测：autohit 换了 ZiMingJian 后
-- 一场打完没 pop，23:05 传送到主机身边时自动存档，AutoSave0/1 写成 MainWeapons=[None, ZiMingJian]、ShaqiWeapons[1]=None）。
-- 所以以前"不碰存档"的说法是错的。现在：
--   · 能挂就挂：换着的时候在 PBZSaveLoadSubsystem 的 TrySave / ForceSave / SaveAdvancedSaveGameNow 上挂前置钩子，存档前先 Pop；
--     存完 3 秒后任务还在跑就再 Push 回去。UE4SS 只拦经过 ProcessEvent 的调用，游戏 C++ 里直调的拦不到（没实测过拦不拦得到）
--   · 挂不挂得到都兜底：回合结束（离开交手）、换地图、我们自己发起的游戏传送（G.travelTo 先存档）之前、
--     没有任务空闲 IDLE_POP 秒，一律 Pop；push 期间每 CHECK_EVERY 秒查一次
--   · 自动 Pop 后再来的任务没写 equip= 也没写 pop=1：按上次的 equip 自动重新换上（测试工具照旧"换一次、连测几招"）
--   · 游戏退出拦不到：push 时写账本 net/autohit_pushed.txt（原配装），pop 删；下次进游戏账本还在 → 游戏还有快照就 Pop，
--     没有了就在日志里写明原配装，请手动换回
--   · 测完照旧写 pop=1（立刻换回、也不再自动重新换上）
function AUTOHIT.push(m, sq, why)
    local okP, errP = G.loadoutPush(m, sq, 0, 0)
    out("== 自动出招：配装换成 主 %s / 影 %s（%s）：%s ==", table.concat(m, ","), tostring(sq[1]), why, okP and "成功" or tostring(errP))
    if not okP then return false end
    AUTOHIT.pushed, AUTOHIT.lastEquip, AUTOHIT.pushMap = true, { m = m, sq = sq }, ST.mapLoadAt
    AUTOHIT.wasFight = NET.fighting()
    local o = AUTOHIT.orig or {}
    local f = io.open(AUTOHIT.LEDGER, "w")
    if f then f:write("m=", table.concat(o.m or {}, ","), "\ns=", table.concat(o.s or {}, ","), "\n"); f:close() end
    AUTOHIT.hookSave()
    return true
end
-- keep = true：记住这套，之后没写 equip= 的任务自动重新换上；false（pop=1 / 换下一套）：忘掉
function AUTOHIT.pop(why, keep)
    if not AUTOHIT.pushed then return false end
    local okP, errP = G.loadoutPop()
    AUTOHIT.pushed = false
    if not keep then AUTOHIT.lastEquip = nil end
    os.remove(AUTOHIT.LEDGER)
    out("== 自动出招：换回原配装（%s）%s ==", why, okP and "成功" or tostring(errP))
    AUTOHIT.unhookSave()
    return okP
end
-- 存档前置钩子：只 Pop、记一笔；日志、删账本、撤钩子、再 Push 都回到主循环里做（钩子里越轻越好，也不在钩子里撤钩子）
function AUTOHIT.preSave(fn)
    if not AUTOHIT.pushed then return end
    pcall(function()
        local okP = G.loadoutPop()
        AUTOHIT.pushed = false
        AUTOHIT.hookNote = { fn = fn, ok = okP }
    end)
end
-- 只在换着配装时挂（平时正常玩的存档不过我们的钩子），Pop 后撤（G.hookSaveFns / G.unhookAll 在 pbz_game.lua）
function AUTOHIT.hookSave()
    if next(AUTOHIT.hooks) then return end
    local hooks, got = G.hookSaveFns(AUTOHIT.SAVE_FNS, AUTOHIT.preSave)
    if not hooks then out("自动出招：没挂存档钩子（%s），只靠兜底 Pop", tostring(got)); return end
    AUTOHIT.hooks = hooks
    out("自动出招：换着配装期间挂存档钩子 %d 个：%s", #got, table.concat(got, " "))
end
function AUTOHIT.unhookSave()
    if not next(AUTOHIT.hooks) then return end
    local n = G.unhookAll(AUTOHIT.hooks)
    AUTOHIT.hooks = {}
    out("自动出招：撤了存档钩子 %d 个", n)
end
-- 我们自己发起的游戏传送（切图 / 同图远距离，G.travelTo）会先自动存档：调之前先 Pop
if AUTOHIT.on and G.travelTo then
    AUTOHIT.travel0 = G.travelTo
    G.travelTo = function(...)
        if AUTOHIT.pushed then AUTOHIT.pop("游戏传送前，它会先自动存档", true) end
        return AUTOHIT.travel0(...)
    end
end
-- 每帧调：存档钩子 Pop 过的补日志 / 再换上；换着配装期间每 CHECK_EVERY 秒查：离开交手、换了地图、空闲太久 → Pop
function AUTOHIT.guard(tn)
    local hn = AUTOHIT.hookNote
    if hn then
        AUTOHIT.hookNote = nil
        out("== 自动出招：游戏存档（%s）前换回了原配装：%s ==", hn.fn, hn.ok and "成功" or "失败")
        os.remove(AUTOHIT.LEDGER)
        if AUTOHIT.job and AUTOHIT.lastEquip then AUTOHIT.repushAt = tn + 3.0 else AUTOHIT.unhookSave() end
    end
    if AUTOHIT.repushAt and tn >= AUTOHIT.repushAt then
        AUTOHIT.repushAt = nil
        if AUTOHIT.job and AUTOHIT.lastEquip and not AUTOHIT.pushed then
            AUTOHIT.push(AUTOHIT.lastEquip.m, AUTOHIT.lastEquip.sq, "存档完了换回测试配装")
            AUTOHIT.job.at = math.max(AUTOHIT.job.at, tn + 2.5)
        else AUTOHIT.unhookSave() end
    end
    if AUTOHIT.job or AUTOHIT.anim then AUTOHIT.busyAt = tn end
    if not AUTOHIT.pushed or tn - AUTOHIT.checkAt < AUTOHIT.CHECK_EVERY then return end
    AUTOHIT.checkAt = tn
    local fight = NET.fighting()
    if AUTOHIT.wasFight and not fight then
        AUTOHIT.pop("回合 / 对局结束", true)
        if AUTOHIT.job then out("== 自动出招 %s 停了（回合结束）==", tostring(AUTOHIT.id)); AUTOHIT.job = nil end
    elseif AUTOHIT.pushMap ~= ST.mapLoadAt then
        AUTOHIT.pop("换了地图", true)
    elseif tn - AUTOHIT.busyAt >= AUTOHIT.IDLE_POP and not AUTOHIT.keep then
        AUTOHIT.pop(string.format("没有任务 %d 秒", AUTOHIT.IDLE_POP), true)
    elseif G.loadoutSnapshot() == false then
        AUTOHIT.pushed = false
        os.remove(AUTOHIT.LEDGER)
        AUTOHIT.unhookSave()
        out("== 自动出招：游戏已经没有临时配装快照（读档 / 剧情 / 别处 Pop 了），不再 Pop ==")
    end
    if AUTOHIT.pushed and fight then AUTOHIT.wasFight = true end
end
-- 进游戏后（有玩家角色）第一次调：上次没换回就退出了（游戏退出拦不到）
function AUTOHIT.cleanup()
    if AUTOHIT.cleaned then return end
    AUTOHIT.cleaned = true
    local kv = fileReadKV(AUTOHIT.LEDGER)
    if not kv then return end
    os.remove(AUTOHIT.LEDGER)
    if G.loadoutSnapshot() then
        local okP = G.loadoutPop()
        out("== 自动出招：上次的临时配装还在，换回原配装 %s ==", okP and "成功" or "失败")
    else
        out("!! 自动出招：上次的临时配装没换回就退出了，可能已经被存档写进去；原配装 主 %s / 影 %s，配装不对请在游戏里手动换回",
            kv.m or "?", kv.s or "?")
    end
end
-- §165.6 读动画：长度（GetPlayLength / SequenceLength）、段落（CompositeSections）、通知（Notifies：类名、时刻、时长）。每帧 8 个
function AUTOHIT.animStep()
    local A = AUTOHIT.anim
    for _ = 1, 8 do
        A.i = A.i + 1
        local path = A.list[A.i]
        if not path then
            local fh = io.open(NET_DIR .. "/anim_dump.txt", "w")
            if fh then fh:write(table.concat(A.lines, "\n"), "\n"); fh:close() end
            out("== 自动出招：动画数据写完 %d 行 ==", #A.lines); AUTOHIT.anim = nil; return
        end
        local mt = LO.loadObject(path)
        if not valid(mt) then A.lines[#A.lines + 1] = path .. "\t?"
        else
            local len
            pcall(function() len = mt:GetPlayLength() end)
            if type(len) ~= "number" then len = tonumber(G.rawProp(mt, "SequenceLength")) end
            local secs, nts = {}, {}
            local cs = G.rawProp(mt, "CompositeSections")
            if cs then pcall(G.eachArr, cs, function(_, e)
                secs[#secs + 1] = string.format("%s@%.3f", G.fnameStr(G.rawProp(e, "SectionName")) or "?", tonumber(G.rawProp(e, "LinkValue")) or -1)
            end) end
            local ns = G.rawProp(mt, "Notifies")
            if ns then pcall(G.eachArr, ns, function(_, e)
                local st, nf, cls = G.rawProp(e, "NotifyStateClass"), G.rawProp(e, "Notify"), "?"
                if valid(st) then cls = G.shortName(G.full(st)) elseif valid(nf) then cls = G.shortName(G.full(nf)) end
                nts[#nts + 1] = string.format("%s@%.3f+%.3f", cls, tonumber(G.rawProp(e, "LinkValue")) or -1, tonumber(G.rawProp(e, "Duration")) or 0)
            end) end
            A.lines[#A.lines + 1] = string.format("%s\t%s\t%s\t%s", path, len and string.format("%.3f", len) or "?", table.concat(secs, " "), table.concat(nts, " "))
        end
    end
end

local function autoHitStep()
    if not AUTOHIT.on then return end
    local tn = now()
    AUTOHIT.cleanup()           -- §196 上次没换回就退出了
    AUTOHIT.guard(tn)           -- §196 换着配装期间：存档前 / 回合结束 / 换图 / 空闲 → 换回
    if tn - AUTOHIT.readAt >= 1.0 then
        AUTOHIT.readAt = tn
        local kv = fileReadKV(NET_DIR .. "/autohit.txt")
        if kv and kv.id and kv.id ~= AUTOHIT.id then
            AUTOHIT.id = kv.id
            AUTOHIT.job = { move = kv.move or "", n = tonumber(kv.n) or 3, gap = tonumber(kv.gap) or 2.0,
                            close = kv.close == "1", dist = tonumber(kv.dist) or 180.0, i = 0, at = tn,
                            all = kv.all, list = nil, home = AUTOHIT.xyz(kv.home) }
            -- §165.6 animdump=1：读 <net>/anim_list.txt（一行一个动画路径），逐个 LoadAsset，记长度 / 段落 / 通知到 <net>/anim_dump.txt
            if kv.animdump == "1" then
                local list, fh = {}, io.open(NET_DIR .. "/anim_list.txt", "r")
                if fh then for l in fh:lines() do l = l:gsub("%s+$", ""); if l ~= "" then list[#list + 1] = l end end; fh:close() end
                AUTOHIT.anim = { list = list, i = 0, lines = {} }
                out("== 自动出招：读动画数据 %d 个 ==", #list)
            end
            -- §165.1 采数据防跑偏：hold=x,y,z 挨打方离这点太远 / 掉下去就拉回；hold=0 关掉
            if kv.hold then AUTOHIT.hold = AUTOHIT.xyz(kv.hold); out("== 自动出招：定点 %s ==", kv.hold) end
            -- §165 采数据：equip=主武器 ID / sequip=影武 ID 先用游戏的临时整套配装换上（Push）；测完写 pop=1 换回原来的。
            -- §196 换着的时候游戏存档会把它写进存档（以前注释写"不碰存档"是错的）：存档前 / 回合结束 / 换图 / 传送前 / 空闲都会自动 Pop，见上面
            -- §314 keep=1：临时配装空闲也不自动换回（手动按键测试用，比如多人房里自己召紫冥剑火枪——没有 1v1 替身，任务马上停）；
            -- 存档前 / 换地图 / 对局结束照样换回
            AUTOHIT.keep = kv.keep == "1"
            if kv.pop == "1" then
                if AUTOHIT.pushed then AUTOHIT.pop("pop=1", false) end
                AUTOHIT.lastEquip, AUTOHIT.repushAt = nil, nil
            end
            if (kv.equip or "") ~= "" or (kv.sequip or "") ~= "" then
                if AUTOHIT.pushed then AUTOHIT.pop("换下一套", false) end
                local mains, shaqis = G.loadoutLists()      -- 先 Pop 再读：读到的是真配装（账本记它）
                mains, shaqis = mains or {}, shaqis or {}
                AUTOHIT.orig = { m = mains, s = shaqis }
                local m = { mains[1] }                  -- §165.4 equip=A,B 两把（测切刀斩要能真切刀）
                if (kv.equip or "") ~= "" then m = {}; for w in kv.equip:gmatch("[^,%s]+") do m[#m + 1] = w end end
                local sq = (kv.sequip or "") ~= "" and { kv.sequip } or { shaqis[1] }
                AUTOHIT.push(m, sq, "equip=")
                AUTOHIT.job.at = tn + (tonumber(kv.settle) or 2.5)
            elseif kv.pop ~= "1" and AUTOHIT.lastEquip and not AUTOHIT.pushed then
                AUTOHIT.push(AUTOHIT.lastEquip.m, AUTOHIT.lastEquip.sq, "接着用上次的 equip=")
                AUTOHIT.job.at = tn + (tonumber(kv.settle) or 2.5)
            end
            out("== 自动出招 %s：%s × %d，间隔 %.1f 秒%s ==", kv.id, AUTOHIT.job.move, AUTOHIT.job.n, AUTOHIT.job.gap,
                AUTOHIT.job.close and "，先贴到对手面前" or "")
        end
    end
    if AUTOHIT.anim then AUTOHIT.animStep() end
    if AUTOHIT.hold and tn - AUTOHIT.holdAt >= 0.5 then
        AUTOHIT.holdAt = tn
        local p0, h = getP1(), AUTOHIT.hold
        local c = valid(p0) and try("ah hold", function() return p0:K2_GetActorLocation() end)
        if c and (math.sqrt((c.X - h.X) ^ 2 + (c.Y - h.Y) ^ 2) > 250 or c.Z < h.Z - 300) then
            pcall(function() p0:K2_SetActorLocation(h, false, {}, true) end)
            out("== 自动出招：离定点太远，拉回 (%.0f, %.0f, %.0f) ==", c.X, c.Y, c.Z)
        end
    end
    local j = AUTOHIT.job
    if not j or tn < j.at then return end
    local p1, pup = getP1(), puppet()
    if not valid(p1) or not valid(pup) then out("!! 自动出招：没有玩家或对手，停"); AUTOHIT.job = nil; return end
    if j.home then pcall(function() p1:K2_SetActorLocation(j.home, false, {}, true) end) end
    local a = j.home or try("ah loc", function() return p1:K2_GetActorLocation() end)
    local b = try("ah pup", function() return pup:K2_GetActorLocation() end)
    if not a or not b then return end
    local dx, dy = a.X - b.X, a.Y - b.Y
    local d = math.sqrt(dx * dx + dy * dy)
    if j.close and d > j.dist + 60 then
        local k = d > 1 and j.dist / d or 0
        local to = { X = b.X + dx * k, Y = b.Y + dy * k, Z = b.Z }
        pcall(function() p1:K2_SetActorLocation(to, false, {}, true) end)
        a, d = to, j.dist
    end
    setYaw(p1, math.deg(math.atan(b.Y - a.Y, b.X - a.X)))
    -- §165 all=main / edge：列出手上武器（或影武）的全部攻击招，每招放 n 次
    if j.all and not j.list then
        j.list = {}
        for _, x in ipairs(abilitiesOf(p1) or {}) do
            if isAttackAbility(x.name) and (LO.isEdgeAttack(x.name) == (j.all == "edge")) then j.list[#j.list + 1] = x.name end
        end
        table.sort(j.list)
        out("== 自动出招：%s 共 %d 招：%s ==", j.all, #j.list, table.concat(j.list, ","))
        if #j.list == 0 then AUTOHIT.job = nil; out("== 自动出招 %s 完成 ==", AUTOHIT.id); return end
        j.total = #j.list * j.n
    end
    if j.list then j.move = j.list[math.floor(j.i / j.n) + 1] end
    -- §165 采数据：每招前把杀气 / 暗源 / 精纯杀气补满（重招、影武、大招要资源，不然放不出）
    do     -- 单招（move=）补测也补，以前只在 all= 时补，大招没精纯杀气放不出
        for _, k in ipairs({ "Shachi", "SpiritShadow", "UltimateChargeCount" }) do
            local mx = attrOf(p1, k .. "_Max")
            if mx and (attrOf(p1, k) or mx) < mx then setAttr(p1, k, mx) end
        end
    end
    local cls
    for _, x in ipairs(abilitiesOf(p1) or {}) do if x.name == j.move then cls = x.cls end end
    local ok, r = false, "玩家身上没有这个技能"
    if cls then ok, r = pcall(function() return ascOf(p1):TryActivateAbilityByClass(cls, true) end) end
    j.i = j.i + 1
    out("== 自动出招 %d/%d：%s -> %s（离对手 %.0f）==", j.i, j.total or j.n, j.move, tostring(r), d)
    if j.i >= (j.total or j.n) then out("== 自动出招 %s 完成 ==", AUTOHIT.id); AUTOHIT.job = nil else j.at = tn + j.gap end
end

return npcExperiment, zhanmaTest, zhanmaCheck, AUTOHIT, autoHitStep
end
