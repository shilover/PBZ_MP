-- pbz_game_pool.lua —— 12-08 §522（docs/SHARED_BASE_1208.md 包 3 的 3a）：替身池里和引擎打交道的那几步，放适配层（G.* / G.LO.*）。
-- 接线同 pbz_game_keep.lua / pbz_game_share.lua：return function(P__) … end，pbz_game.lua 最后载入；函数挂在 LO 上，
-- pbz_game_export 再转一手导出成 G.pupSpawn / pupHide / pupFaction / pupRelation。
--   以前多人混战原型（pbz_multi_core spawnOne / hideOne / setFaction / relation）和旧版观战（pbz_spec 同名四个）各写一份、
--   逐字一样（只差 try 的说法、多人多一个"摆不上就先不用"的回调）。存哪个替身用哪个 key 还是各玩法自己的表（MP.store / SP.store）。
return function(P__)
local LO, valid, try, rawProp, getP1 = P__.LO, P__.valid, P__.try, P__.rawProp, P__.getP1
local copyStats, cancelMoves, cutMontage, stashAway, factionComp = P__.copyStats, P__.cancelMoves, P__.cutMontage, P__.stashAway, P__.factionComp

-- 生成一个替身（或把 store[key] 里藏着的旧的拿出来复用：玩家类角色销毁会崩，v0.11.0）。
-- opt.what = 日志里 try 的说法前缀（"multi" / "spec"，同原来）；opt.place(pup, pos) = 生成后先试着摆好，摆不上返回 false
-- （多人 MP.initialPlace：这时返回 pup, ctl, false，不复制属性）。返回 pup, ctl, 摆好没有（没 place = true）；生成不了 = nil
-- 【适配】SpawnActor(玩家1 的类) + SpawnActor(AIController) + Possess、CharacterMovement 跑速上限
function LO.pupSpawn(store, key, pos, opt)
    opt = opt or {}
    local what = opt.what or "pup"
    local p1 = getP1()
    local st = store[key]
    local pup, ctl
    if st and valid(st.pup) then
        pup, ctl = st.pup, st.ctl
        pcall(function() pup:SetActorHiddenInGame(false) end)
        pcall(function() pup:SetActorEnableCollision(true) end)
        local cm = rawProp(pup, "CharacterMovement")
        if valid(cm) then pcall(function() cm:SetMovementMode(1, 0) end) end
        pcall(function() pup:K2_SetActorLocation(pos, false, {}, true) end)
    else
        local okC, cls = pcall(function() return p1:GetClass() end)
        local world = try(what .. " world", function() return p1:GetWorld() end)
        if not (okC and valid(cls) and valid(world)) then return nil end
        pup = try(what .. " spawn", function() return world:SpawnActor(cls, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end)
        if not valid(pup) then return nil end
        local aic = StaticFindObject("/Script/AIModule.AIController")
        ctl = valid(aic) and try(what .. " aic", function()
            return world:SpawnActor(aic, pos, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }) end) or nil
        if valid(ctl) then pcall(function() ctl:Possess(pup) end) end
        store[key] = { pup = pup, ctl = ctl }
    end
    if opt.place and not opt.place(pup, pos) then return pup, ctl, false end
    copyStats(p1, pup)
    -- 和 drivePuppet 一样把跑速上限提上去，不然追不上包里 / 录制里的位置
    local cm = rawProp(pup, "CharacterMovement")
    if valid(cm) then
        pcall(function() cm.MaxWalkSpeed = math.max(tonumber(rawProp(cm, "MaxWalkSpeed")) or 0, 1400.0) end)
        pcall(function() cm.MaxAcceleration = math.max(tonumber(rawProp(cm, "MaxAcceleration")) or 0, 6000.0) end)
    end
    if valid(ctl) then pcall(function() ctl:ResetIgnoreMoveInput() end) end
    return pup, ctl, true
end

-- 藏起来留着复用：收招、停移动、先挪出锁定范围（§226 / §320：只藏 + 关碰撞还能被锁定）、藏、关碰撞
-- 【适配】CharacterMovement:DisableMovement / SetActorHiddenInGame / SetActorEnableCollision
function LO.pupHide(pup)
    if not valid(pup) then return end
    cancelMoves(pup)
    cutMontage(pup)
    local cm = rawProp(pup, "CharacterMovement")
    if valid(cm) then pcall(function() cm:DisableMovement() end) end
    if stashAway then stashAway(pup) end
    pcall(function() pup:SetActorHiddenInGame(true) end)
    pcall(function() pup:SetActorEnableCollision(false) end)
end

-- 【适配】FactionComponent:SetFaction；返回成没成功
function LO.pupFaction(pup, want)
    local fc = factionComp(pup)
    return valid(fc) and pcall(function() fc:SetFaction({ TagName = FName(want) }) end)
end

-- 【适配】FactionComponent:GetFactionRelation（日志用）；读不到 = "?"
function LO.pupRelation(a, b)
    local ok, v = pcall(function() return factionComp(a):GetFactionRelation(b) end)
    return ok and tostring(v) or "?"
end
end
