-- pbz_royale_chest.lua —— 庞镇生存：对局里已经开过的宝箱临时变回"没开"，开出来给局内背包一件兵器（docs/ROYALE_CHEST.md）
--
-- 资产查证（usmap cdbc0b66c + BP_Chest / BP_Switch / BP_InterBase 资产，_tools\gasgraph，详见 docs/ROYALE_CHEST.md）：
--   · 宝箱 = /Game/PBZContent/Blueprint/Item/Device/BP_Chest（BP_Chest_C → BP_Switch_C → BP_InterBase_C → 原生 PBZSwitchBase）。
--   · "开过没有" = BP_Switch 的 bool 变量 CurSwitchState。BP_Chest 的 ChangeSwitchState（PBZSwitchBase 的可覆盖函数）把它写成
--     JSON 字段 "SwitchState"（OldJsonObjectWrapper → SetBoolField → NewJsonObjectWrapper），存进
--     PBZLevelActorManager.ActorSaveData（TMap<FName, JsonObjectWrapper{JsonString}>）；读档走 PBZSavableActorInterface 的
--     OnLoadedActorData / RefreshActorByData，ResetToDefaultState 是同一个接口里的"恢复默认状态"。
--     ⇒ 存档里的开箱记录 = 那张表里这个宝箱的 JSON，由 CurSwitchState 在序列化那一刻决定。
--   · 宝箱给的东西：Collect Items / Pickup Items 按变量 "Loot Item ID"（掉落表行）、"Get Dust"、LootLevel、GetWeapons / PickupMaps（TMap）、
--     Medicines / Accessories（TSet）、Pickups（数组）算，开的时候加进真背包。
--
-- 做法（不挂原生钩子；挂在 pbz_royale.lua 已有的 5 秒检查上）：
--   ① 对局中（局内背包 live）在庞镇主图上扫 BP_Chest_C：
--      · 开过的、离玩家 NEAR 以内：清空它给东西的变量（不进真背包）→ CurSwitchState = false → ResetToDefaultState()；
--      · 变回没开的那些被打开了（CurSwitchState 又变 true）→ KIT.chestDrop 给模组奖励（限时局每箱一次，无限局随小怪刷新重置）；
--      · 变回没开、没打开、走远到 FAR 以外 → 原样关回"开过"（CurSwitchState = true → RefreshActorByData）。
--        只在玩家附近改：宝箱所在的世界分区格子在改着的时候不会被卸载（卸载时游戏可能把"没开"写进 ActorSaveData）。
--      · 存档里本来没开过的宝箱：对局中关掉碰撞（打不开），结束开回 —— 不让对局里拿到真东西、不改开箱记录。
--      · 剧情宝箱（CheckIsStoryPickup 为真）不动。
--   ② 结束 / 取消 / 换局（ROY.onStop → worldRestore）：全部关回开过 / 开回碰撞，再核对 ActorSaveData 里这些宝箱的 JSON 和
--      第一次见到时一样，不一样就写回原样（日志写条数）。
--   ③ 对局中换了图、手上还有"变回没开"的宝箱（actor 已经没了）：记成待修，回到庞镇主图（对局中或结束后）再关回开过。
-- 整个对局都在 DIF 的否决存档里；结束时宝箱已经关回开过，之后的存档写的还是"开过"。
--
-- C = require("pbz_royale_chest")(o)，o 里：
--   findAll(cls), valid(obj), out, kit（局内背包 K）, fname(s)（FName）, playerLoc() → {X,Y,Z},
--   dust() → 意识尘埃（只用来写日志）, manager() → PBZLevelActorManager, world（关卡名，默认 PBZ_Pangzhen_WP）
return function(o)
local out = o.out or function() end
local valid = o.valid or function(x) return x ~= nil end
local findAll = o.findAll or function() return {} end
local fname = o.fname or function(s) return s end

local C = {
    CLASS = "BP_Chest_C",
    NEAR = 4000,        -- 40 米内的开过的宝箱变回没开
    FAR = 8000,         -- 变回没开、没打开的走远 80 米就关回开过
    WORLD = o.world or "PBZ_Pangzhen_WP",
    recs = {},          -- 名字 → { a, name, state = far / armed / done / locked / story, key, json, loot, col }
    pending = {},       -- 名字 → true：对局中换图时还"变回没开"的宝箱，回到主图再关回
    openedThisCycle = {}, -- 无限局按宝箱路径记录奖励，换图后仍保留
    lastDust = nil,
}
-- 清空给东西的变量：标量记原值（关回时放回），容器只清（宝箱关回"开过"后不会再用这些变量；换图重载会从关卡数据重建）
C.LOOT_SCALAR = { { "Loot Item ID", "name" }, { "Get Dust", 0 }, { "LootLevel", 0 } }
C.LOOT_EMPTY = { "GetWeapons", "PickupMaps", "PickupMap", "Medicines", "Accessories", "Pickups",
                 "ReallyGetWeapons", "ReallyMedicines", "ReallyAccessories" }

local function un(v) local ok, r = pcall(function() return v:get() end); if ok and r ~= nil then return r end; return v end
local function str(v)
    v = un(v)
    if type(v) == "string" then return v end
    if v == nil then return nil end
    local ok, s = pcall(function() return v:ToString() end)
    return ok and type(s) == "string" and s or nil
end
local function nameOf(a)
    local ok, s = pcall(function() return a:GetFName():ToString() end)
    return ok and type(s) == "string" and s or nil
end
-- 记录的键：全路径（11-24 实测：庞镇主图有两个宝箱 FName 一样（BP_Rubbish_C_UAID_…1121972988，一个在身边、一个 2163 米外），
-- 按名字记会每 5 秒在两个之间来回"重新流式加载"，身边那个被反复变回没开 / 关回）。读不到全路径才退回名字
local function keyOf(a)
    local ok, s = pcall(function() return a:GetFullName() end)
    if ok and type(s) == "string" then
        local path = s:match("^%S+%s+(.+)$")
        if path then return path end
    end
    return nameOf(a)
end
-- 同一个 actor？UE4SS 每次 FindAllOf 给新的 Lua 包装，不能用 ~= 比（以前每 5 秒都当成"重新加载"、反复变回没开）。
-- 比内存地址：同一格子重新流式加载出来的新 actor 地址不同，照样认得出来
local function addrOf(x)
    local ok, v = pcall(function() return x:GetAddress() end)
    return ok and v or nil
end
local function sameActor(x, y)
    if o.sameAddr then return o.sameAddr(x, y) end      -- 12-08 §521 2a 基础包适配层同一份（只比地址，照旧）
    if rawequal(x, y) then return true end
    local ax, ay = addrOf(x), addrOf(y)
    return ax ~= nil and ax == ay
end
local function inWorld(a)
    local ok, s = pcall(function() return a:GetFullName() end)
    if not ok or type(s) ~= "string" then return true end      -- 读不到全名：调用方已经只在主图上扫
    return s:find(C.WORLD, 1, true) ~= nil
end
local function opened(a)
    local ok, v = pcall(function() return a.CurSwitchState end)
    if not ok or type(v) ~= "boolean" then return nil end
    return v
end
local function setOpened(a, v)
    local ok, err = pcall(function() a.CurSwitchState = v end)
    return ok and opened(a) == v, not ok and tostring(err) or nil
end
local function locOf(a)
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    return ok and l or nil
end
local function dist(a, b)
    if not (a and b) then return 1e18 end
    return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
end

-- ---------------------------------------------------------------- 存档记录（PBZLevelActorManager.ActorSaveData）
local function saveMap()
    local m = o.manager and o.manager()
    if not valid(m) then return nil end
    local ok, map = pcall(function() return m.ActorSaveData end)
    return ok and map or nil
end
local function jsonOf(map, key)
    if not map then return nil end
    local ok, s = pcall(function()
        if not map:Contains(fname(key)) then return nil end
        return str(un(map:Find(fname(key))).JsonString)
    end)
    return ok and s or nil
end
local function touch(kind, detail) local t = rawget(_G, "PBZ_ROY_TOUCH"); if t and t.mark then pcall(t.mark, kind, detail) end end  -- 12-01 诊断，见 pbz_royale_engine E.touchReport
local function jsonWrite(map, key, s)
    local ok = pcall(function() un(map:Find(fname(key))).JsonString = s end)
    touch("ActorSaveData 改 JsonString" .. (ok and "" or "（失败）"), key)
    if ok and jsonOf(map, key) == s then return true end
    local okA = pcall(function() map:Add(fname(key), { JsonString = s }) end)
    touch("ActorSaveData:Add" .. (okA and "" or "（失败）"), key)
    return jsonOf(map, key) == s
end

-- ---------------------------------------------------------------- 外观（11-24 实测：只改 CurSwitchState / ResetToDefaultState，盖子还是开着的）
-- BP_Chest 组件 "Chest" = SkeletalMeshComponent（模板：AnimationCustomMode、AnimToPlay = Chest_Wood_Open），变量 "Anim Seq" = 开盖动画
-- （默认 Chest_Open）；BP 里开过的箱子靠 GetPlayLength + PBZBlueprintFunctionLibrary.SnapshotPoseAndDisableTick 定在开盖姿势、关掉 tick；
-- 打开时的盖子动画是交互关卡序列 LS_Interact_Chest 播的。
-- 11-24 15:3x 实测（PBZ_AgentCtl 读骨骼）：Chest_Open 是"开着"的待机动作，第 0 帧和最后一帧盖子都是开的
-- （Chest_Gold_Lid / SM_Chest_Metal_1_Lid 滚转 -60，箱体 90）；同目录 Chest_Close2Open 第 0 帧盖子和箱体平齐（关）。
-- ⇒ 关：Anim Seq 是 Chest_Open 时改用 Chest_Close2Open 第 0 帧；别的（木箱 Chest_Wood_Open 5.7 秒，没有单独的关→开动作）用 Anim Seq 第 0 帧。
--    开：Anim Seq 最后一帧（和游戏 SnapshotPoseAndDisableTick 前一样）。
C.MESH, C.ANIM = "Chest", "Anim Seq"
C.CLOSE_ANIM = { Chest_Open = "/HuaShira/SceneProp/Chest/Anim/Chest_Close2Open.Chest_Close2Open" }
local closeAnims = {}
local function closeAnimFor(anim)
    local nm = str(anim and anim:GetFName())
    local path = nm and C.CLOSE_ANIM[nm]
    if not path then return anim, nm end
    local obj = closeAnims[path]
    if not valid(obj) then
        obj = nil
        local find = o.findObject or (type(StaticFindObject) == "function" and StaticFindObject) or nil
        if find then pcall(function() obj = find(path) end) end
        if not valid(obj) and o.loadAsset then pcall(function() obj = o.loadAsset(path) end) end
        if not valid(obj) and type(LoadAsset) == "function" then pcall(function() obj = LoadAsset(path) end) end
        closeAnims[path] = valid(obj) and obj or nil
    end
    if valid(obj) then return obj, path:match("([^.]+)$") end
    return anim, (nm or "?") .. "（!! " .. path:match("([^.]+)$") .. " 读不到，用原动画第 0 帧）"
end
local function pose(a, open)
    local comp, anim
    pcall(function() comp = a[C.MESH] end)
    pcall(function() anim = a[C.ANIM] end)
    if not (valid(comp) and valid(anim)) then return false, "没有 Chest 网格 / Anim Seq" end
    local animName = str(anim:GetFName()) or "?"
    if not open then anim, animName = closeAnimFor(anim) end
    local len = 0
    pcall(function() len = tonumber(anim:GetPlayLength()) or 0 end)
    local steps, bad = { "SetComponentTickEnabled", "PlayAnimation", "SetPosition", "Stop" }, {}
    local calls = {
        function() comp:SetComponentTickEnabled(true) end,      -- 开过的箱子 tick 被 SnapshotPoseAndDisableTick 关了
        function() comp:PlayAnimation(anim, false) end,
        function() comp:SetPosition(open and len or 0.0, false) end,
        function() comp:Stop() end,
    }
    for i, f in ipairs(calls) do if not pcall(f) then bad[#bad + 1] = steps[i] end end
    if #bad > 0 then return false, "失败：" .. table.concat(bad, "/") end
    return true, string.format("盖子摆到 %s（%s %.2f 秒）", open and "开" or "关", tostring(animName), open and len or 0)
end
C.pose = pose

-- ---------------------------------------------------------------- 一个宝箱
local function neutralize(rec)
    local a, saved, bad = rec.a, rec.loot or {}, {}
    for _, row in ipairs(C.LOOT_SCALAR) do
        local k, zero = row[1], row[2]
        local okR, v = pcall(function() return a[k] end)
        if okR and v ~= nil then
            if saved[k] == nil then saved[k] = zero == "name" and (str(v) or "None") or v end
            local okW = pcall(function() a[k] = zero == "name" and fname("None") or zero end)
            if not okW then bad[#bad + 1] = k end
        end
    end
    for _, k in ipairs(C.LOOT_EMPTY) do
        local okR, c = pcall(function() return a[k] end)
        if okR and c ~= nil then
            local okE = pcall(function() c:Empty() end)
            if not okE then bad[#bad + 1] = k end
            touch("宝箱 " .. k .. ":Empty" .. (okE and "" or "（失败）"))
        end
    end
    rec.loot = saved
    return bad
end
local function arm(rec, why)
    local a = rec.a
    local bad = neutralize(rec)
    local ok, err = setOpened(a, false)
    local okR, errR = pcall(function() a:ResetToDefaultState() end)
    if opened(a) ~= false then ok = (setOpened(a, false)) end      -- 重置函数把状态又改回去了就再写一次
    local okP, msgP = pose(a, false)
    rec.state = ok and "armed" or "far"
    out("%s庞镇生存（宝箱）：%s 变回没开（%s）：%s；ResetToDefaultState %s；外观 %s；清空掉落变量%s", ok and "" or "!! ", rec.name, why,
        ok and "成功" or ("失败 " .. tostring(err)), okR and "调了" or ("!! " .. tostring(errR)), okP and msgP or ("!! " .. tostring(msgP)),
        #bad > 0 and ("，这些没清掉：" .. table.concat(bad, "/")) or " 全部成功")
    return ok
end
-- 12-01：记下宝箱的身份（地址 + 全名），结束时写回掉落变量 / 开关前核对——宝箱被世界分区卸掉后内存可能给了别的对象，
-- valid() 照样返回 true，往里写整数会写坏别人（换关卡崩溃的嫌疑之一）。对不上不碰、记日志
local function identOf(a)
    if o.ident then return o.ident(a) end      -- 12-08 §521 2a 基础包适配层同一份（地址 + 全名）
    local addr, full
    pcall(function() addr = a:GetAddress() end)
    pcall(function() full = a:GetFullName() end)
    if not addr then return nil end
    return string.format("%x|%s", addr, tostring(full))
end
C.identOf = identOf
local function stillSame(rec, what)
    if not valid(rec.a) then return false end
    if rec.id == nil then return true end
    local now = identOf(rec.a)
    if now == rec.id then return true end
    touch("旧指针跳过 宝箱")
    out("!! 庞镇诊断（旧指针）：宝箱 %s（%s）记的是 %s，现在是 %s，不碰", tostring(rec.name), tostring(what), tostring(rec.id), tostring(now))
    return false
end
local function closeBack(rec, why)
    local a = rec.a
    if not stillSame(rec, why) then return false end
    for k, v in pairs(rec.loot or {}) do
        pcall(function() a[k] = (k == "Loot Item ID") and fname(v) or v end)
    end
    local ok, err = setOpened(a, true)
    local okR = pcall(function() a:RefreshActorByData() end)
    local okP, msgP = pose(a, true)
    if ok then rec.state = "far" end
    out("%s庞镇生存（宝箱）：%s 关回开过（%s）：%s；RefreshActorByData %s；外观 %s", ok and "" or "!! ", rec.name, why,
        ok and "成功" or ("失败 " .. tostring(err)), okR and "调了" or "!! 没调成", okP and msgP or ("!! " .. tostring(msgP)))
    return ok
end
local function lock(rec)
    -- 11-30 用户"宝箱没办法交互"：庞镇改用专属存档后，没开过的宝箱照游戏原样能开（拿到的东西、开箱记录都只进庞镇存档）
    if not o.lockUnopened then rec.col = nil; return end
    local a, prev = rec.a, nil
    pcall(function() prev = a:GetActorEnableCollision() end)
    local ok = pcall(function() a:SetActorEnableCollision(false) end)
    rec.col = prev ~= false
    out("%s庞镇生存（宝箱）：%s 存档里本来没开过，对局中关掉碰撞（打不开）：%s", ok and "" or "!! ", rec.name, ok and "成功" or "失败")
end
local function unlock(rec)
    if rec.col == nil then return end
    if stillSame(rec, "开回碰撞") then pcall(function() rec.a:SetActorEnableCollision(rec.col ~= false) end) end
end

local function keyCandidates(a, nm)
    local t = { nm }
    local okP, path = pcall(function() return a:GetPathName() end)
    if okP and type(path) == "string" then t[#t + 1] = path end
    local okF, full = pcall(function() return a:GetFullName() end)
    if okF and type(full) == "string" then
        local rest = full:match("^%S+%s+(.+)$")
        if rest then t[#t + 1] = rest end
    end
    return t
end
-- 新见到的宝箱：剧情的不动；开过的先记着（走近再变回没开）；没开过的关碰撞
local function adopt(a, nm, map)
    local rec = { a = a, name = nm, id = identOf(a) }
    local isStory = false
    pcall(function() isStory = a:CheckIsStoryPickup() == true end)
    local op = opened(a)
    if isStory then rec.state = "story"
    elseif op == true then rec.state = "far"
    elseif op == false and not o.lockUnopened then
        -- 12-17 用户"开箱子没拿到新药"：挑战存档里写的"开过"运行时没生效，箱子是没开的原样 → 以前不接管、开出来是原版掉落。
        -- 现在和开过的一样：走近清掉原版掉落，打开给模组掉落（= 杀一只精英）
        rec.state = "far"
    elseif op == false then rec.state = "locked"; lock(rec)
    else rec.state = "story"; out("!! 庞镇生存（宝箱）：%s 读不到 CurSwitchState，不动它", nm) end
    -- 存档记录：键不知道是什么（11-24 实测按 actor 名一个都找不到）→ 依次试 actor 名 / 路径名 / 全名去掉类名，记下第一次见到时的 JSON，结束核对
    for _, k in ipairs(keyCandidates(a, nm)) do
        local js = jsonOf(map, k)
        if js then rec.key, rec.json, rec.keyWay = k, js, k == nm and "名字" or "路径"; break end
    end
    return rec
end

-- 每 5 秒（pbz_royale.lua worldStep，只在对局中、人在庞镇主图时调）
-- knownOnly = true（12-01）：不全图找，只看记下的宝箱（开了没 / 走近变回没开 / 走远关回）；新加载的由地图块数变了时的全扫补上
function C.scan(why, knownOnly)
    local K = o.kit
    if not (K and K.live) then return 0 end
    local infinite = o.infinite and o.infinite()
    local pl = o.playerLoc and o.playerLoc()
    local map = saveMap()
    local dustNow = o.dust and o.dust() or nil
    local n, newN, keyN = 0, 0, 0
    local list
    if knownOnly then
        list = {}
        for _, r in pairs(C.recs) do if r.a ~= nil and valid(r.a) then list[#list + 1] = r.a end end
    else
        list = findAll(C.CLASS) or {}
    end
    for _, a in ipairs(list) do
        if valid(a) and inWorld(a) then
            local nm, key = nameOf(a), keyOf(a)
            if nm and key then
                n = n + 1
                local rec = C.recs[key]
                if rec and not sameActor(rec.a, a) then      -- 同一个宝箱重新流式加载出来了（新 actor）
                    rec.a, rec.id = a, identOf(a)
                    if rec.state == "armed" then rec.state = "far" end      -- 下面按距离重新变回没开
                    if rec.state == "locked" then lock(rec) end
                end
                if not rec then
                    rec = adopt(a, nm, map)
                    if rec.state == "far" and infinite and C.openedThisCycle[key] then rec.state = "done" end
                    C.recs[key] = rec
                    newN = newN + 1
                    if rec.key then keyN = keyN + 1 end
                end
                local d = dist(locOf(a), pl)
                if rec.state == "far" and d <= C.NEAR then
                    arm(rec, string.format("离你 %.0f 米", d / 100))
                elseif rec.state == "armed" then
                    if opened(a) == true then
                        rec.state = "done"
                        if infinite then C.openedThisCycle[key] = true end
                        local dd = (dustNow and C.lastDust) and (dustNow - C.lastDust) or nil
                        out("庞镇生存（宝箱）：%s 被打开了（这 5 秒意识尘埃 %s，含小怪掉的；宝箱的掉落变量开之前已清空）", nm,
                            dd and string.format("%+d", dd) or "读不到")
                        if K.chestDrop then K.chestDrop(nm) end
                    elseif d >= C.FAR then
                        closeBack(rec, string.format("走远了 %.0f 米", d / 100))
                    end
                end
                if C.pending[key] and rec.state ~= "armed" then C.pending[key] = nil end
            end
        end
    end
    C.lastDust = dustNow
    if newN > 0 then
        out("庞镇生存（宝箱）：%s：这次新见到 %d 个（现在载入 %d 个），存档记录按名字 / 路径找到 %d 个%s", tostring(why), newN, n, keyN,
            map and "" or "（!! 读不到 PBZLevelActorManager.ActorSaveData）")
    end
    return n
end

-- 无限局随小怪刷新，等玩家走近再重置宝箱。
function C.refreshOpened()
    C.openedThisCycle = {}
    for _, rec in pairs(C.recs) do
        if rec.state == "done" then rec.state = "far" end
    end
end

-- 不在对局里、人在庞镇主图：把换图时没来得及关回的宝箱关回开过
function C.heal()
    if next(C.pending) == nil then return 0 end
    local n = 0
    for _, a in ipairs(findAll(C.CLASS) or {}) do
        local key = valid(a) and keyOf(a)
        if key and C.pending[key] then
            local rec = { a = a, name = nameOf(a) or key, state = "armed", id = identOf(a) }
            if opened(a) == true or closeBack(rec, "换图后补关") then C.pending[key] = nil; n = n + 1 end
        end
    end
    return n
end
function C.hasPending() return next(C.pending) ~= nil end

-- 对局中换图：actor 都没了。还"变回没开"的记成待修
function C.onMapLoad()
    local lost = {}
    for key, rec in pairs(C.recs) do
        if rec.state == "armed" then C.pending[key] = true; lost[#lost + 1] = rec.name end
    end
    if #lost > 0 then
        table.sort(lost)
        out("!! 庞镇生存（宝箱）：换图时还有 %d 个宝箱是变回没开的（%s），回到庞镇主图再关回开过", #lost, table.concat(lost, ","))
    end
    C.recs, C.lastDust = {}, nil
end

-- 结束 / 取消 / 换局：全部还原，再核对存档记录
function C.restore(why)
    local map = saveMap()
    local back, unl, fixed, badJ, lost = 0, 0, 0, 0, {}
    for key, rec in pairs(C.recs) do
        local nm = rec.name
        if rec.state == "armed" then
            if valid(rec.a) and stillSame(rec, why) then
                if closeBack(rec, why) then back = back + 1 end
            else C.pending[key] = true; lost[#lost + 1] = nm end
        elseif rec.state == "locked" then unlock(rec); unl = unl + 1 end
        if rec.key and rec.json and map then
            local cur = jsonOf(map, rec.key)
            if cur ~= rec.json then
                if jsonWrite(map, rec.key, rec.json) then fixed = fixed + 1
                else
                    badJ = badJ + 1
                    out("!! 庞镇生存（宝箱）：%s 的存档记录和开局时不一样，写不回去（现在 %s）", nm, tostring(cur))
                end
            end
        end
    end
    local any = next(C.recs) ~= nil
    C.recs, C.openedThisCycle, C.lastDust = {}, {}, nil
    if any or #lost > 0 then
        table.sort(lost)
        out("庞镇生存（宝箱）：还原（%s）：关回开过 %d 个、开回碰撞 %d 个；存档记录改过又写回 %d 条%s%s", tostring(why), back, unl, fixed,
            badJ > 0 and ("，!! 写不回 " .. badJ .. " 条") or "",
            #lost > 0 and ("；!! 已经卸载、回主图再关回：" .. table.concat(lost, ",")) or "")
    end
    return back
end

function C.counts()
    local t = { far = 0, armed = 0, done = 0, locked = 0, story = 0 }
    for _, rec in pairs(C.recs) do t[rec.state] = (t[rec.state] or 0) + 1 end
    return t
end
return C
end
