-- pbz_game_share.lua —— 12-08 §521（docs/SHARED_BASE_1208.md 包 2）：几份重复的引擎小工具合成一份，放适配层（G.* / G.LO.*）。
-- 接线同 pbz_game_keep.lua：return function(P__) … end，pbz_game.lua 最后载入；函数挂在 LO 上，pbz_game_export 再转一手导出成 G.ident 等。
--   2a 对象身份（地址 + 全名）：里武林 E.ident / 宝箱 identOf / 小怪 fnameOf / 宝箱 addrOf 各写一份，现在都用 LO.ident / LO.stillSame
--   2c 扫描：pcall(FindAllOf) 各处手写一遍 → LO.findAll；世界已加载的地图块数（里武林 ROY.levelCount）→ LO.levelCount
--   2e 建观战镜头 / 切视角 / 自由视角（观战 / 多人观战各写一份）→ LO.camCreate / camView / camFree
--   2f 观战 / 倒计时挂的游戏无敌效果路径（四份一样的字符串）→ LO.INV_GE
return function(P__)
local out, LO, valid, try = P__.out, P__.LO, P__.valid, P__.try
local E = P__.E      -- 12-21 E.world（老接线没传 = nil，照旧走 UEHelpers）

-- 剧情演出用的游戏无敌（CharacterState.Stand.Invulnerable.Debug）：倒计时（§173）、旧版观战（§223.2）、多人观战（§461）、里武林复活都挂它
LO.INV_GE = "/Game/PBZContent/Blueprint/FlowGraph/GameplayEffect/GE_FlowInvulnerable.GE_FlowInvulnerable_C"

-- ---------------------------------------------------------------- 2a 对象身份
-- 12-01 换关卡崩溃那批规避：世界分区卸掉远处格子 / 换世界后，Lua 手里的旧指针那块内存可能被别的对象占了，valid() 照样 true。
-- 记下"身份"，之后核对；对不上 = 不是原来那个，不碰。三种比法（各调用方原来是哪种就照旧哪种）：
--   nil / "full"  地址 + 全名（"%x|全名"，里武林 E.ident / 宝箱 identOf / 基础包分段子弹的 key 原来就是这种）
--   "addr"        只比内存地址（宝箱 sameActor：同一格子重新流式加载出来的新 actor 地址不同）
--   "fname"       只比 FName（小怪 fnameOf：12-03 门占了怪那块内存，名字变了）
-- 【适配】UObject:GetAddress / GetFullName / GetFName；读不到地址（地址比法、全名比法）或名字 = nil
function LO.ident(o, how)
    if o == nil then return nil end
    if how == "fname" then
        local ok, n = pcall(function() return o:GetFName():ToString() end)
        return ok and type(n) == "string" and n or nil
    end
    local addr
    pcall(function() addr = o:GetAddress() end)
    if how == "addr" then return addr end
    if not addr then return nil end
    local full
    pcall(function() full = o:GetFullName() end)
    return string.format("%x|%s", addr, tostring(full))
end
-- 记下的身份和现在对得上？没记（id == nil）= 当作一样。返回 一样不一样, 现在的身份
-- strict（默认 true）：对象已经无效 = 不一样；"fname" 比法照小怪原来的写法：读不到现在的名字也当作一样
-- 【适配】只读对象身份，不改对象
function LO.stillSame(o, id, how)
    if id == nil then return true, nil end
    if how == "fname" then
        local n = LO.ident(o, "fname")
        if n and n ~= id then return false, n end
        return true, n
    end
    if not valid(o) then return false, "无效" end
    local nowId = LO.ident(o, how)
    return nowId == id, nowId
end
-- 两个 Lua 包装是不是同一个对象（UE4SS 每次 FindAllOf 给新的包装，不能用 ~= 比）：先 rawequal，再比内存地址
-- 【适配】UObject:GetAddress
function LO.sameAddr(x, y)
    if rawequal(x, y) then return true end
    local ax, ay = LO.ident(x, "addr"), LO.ident(y, "addr")
    return ax ~= nil and ax == ay
end

-- ---------------------------------------------------------------- 2c 扫描
-- 【适配】FindAllOf(类名)：出错 / 没找到 = 空表（以前各处 pcall(FindAllOf, cls) 后 ok and list or {}）
function LO.findAll(cls)
    if type(FindAllOf) ~= "function" then return {} end
    local ok, list = pcall(FindAllOf, cls)
    return ok and type(list) == "table" and list or {}
end
-- 世界里已经加载的地图块数（UWorld.Levels，读一个数很便宜）：门 / 宝箱 / 钟 / 自带怪随走动流式加载，块数变了才值得全图重扫。
-- 读不到（没有 UEHelpers / 读失败）= nil，调用方照原来的定时扫
-- 【适配】actor:GetWorld().Levels:GetArrayNum()；没给 actor 才退回 UEHelpers.GetWorld()
-- 12-21 实测：UEHelpers.GetWorld() 每次都 FindAllOf("PlayerController")，一次约 3 ms（里武林每秒读一次 = 2.9 ms/秒）；
-- 调用方传自己角色（同一帧已经读过）就只读一个指针
function LO.levelCount(actor)
    local n
    if actor ~= nil then
        pcall(function() local w = actor:GetWorld(); if valid(w) then n = w.Levels:GetArrayNum() end end)
        if n ~= nil then return tonumber(n) end
    end
    if E and E.world then
        pcall(function() local w = E.world(); if valid(w) then n = w.Levels:GetArrayNum() end end)
        return tonumber(n)
    end
    local okU, UEH = pcall(require, "UEHelpers")
    if not okU or type(UEH) ~= "table" or type(UEH.GetWorld) ~= "function" then return nil end
    pcall(function() local w = UEH.GetWorld(); if valid(w) then n = w.Levels:GetArrayNum() end end)
    return tonumber(n)
end

-- ---------------------------------------------------------------- 2e 观战镜头
-- 建一个 CameraActor（找不到类 / 世界 = nil）。pos / rot 不给就放在 p1 身上、朝向 0
-- 【适配】StaticFindObject(/Script/Engine.CameraActor) + World:SpawnActor
function LO.camCreate(p1, pos, rot, what)
    local cls = StaticFindObject and StaticFindObject("/Script/Engine.CameraActor")
    local world = try and try((what or "cam") .. " world", function() return p1:GetWorld() end)
    if not (valid(cls) and valid(world)) then return nil end
    if not pos then
        local ok, l = pcall(function() return p1:K2_GetActorLocation() end)
        pos = ok and l and { X = l.X, Y = l.Y, Z = l.Z } or { X = 0, Y = 0, Z = 0 }
    end
    rot = rot or { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    return try((what or "cam") .. " spawn", function() return world:SpawnActor(cls, pos, rot) end)
end
-- 视角切到 target（镜头或角色），blend 秒；返回 成没成功, 出错信息
-- 【适配】PlayerController:SetViewTargetWithBlend
function LO.camView(pc, target, blend)
    if not (valid(pc) and valid(target)) then return false, "无效" end
    return pcall(function() pc:SetViewTargetWithBlend(target, blend or 0.0, 0, 0.0, false) end)
end
-- 进 / 出自由视角：进的时候把控制器朝向对齐镜头当前朝向、恢复视角输入（鼠标转的是控制器朝向），出的时候再忽略视角输入
-- 【适配】CameraActor:K2_GetActorRotation / PC:SetControlRotation / ResetIgnoreLookInput / SetIgnoreLookInput
function LO.camFree(pc, cam, on)
    if not valid(pc) then return end
    if on then
        local ok, r = pcall(function() return cam:K2_GetActorRotation() end)
        if ok and r then pcall(function() pc:SetControlRotation({ Pitch = r.Pitch, Yaw = r.Yaw, Roll = 0.0 }) end) end
        pcall(function() pc:ResetIgnoreLookInput() end)
    else
        pcall(function() pc:SetIgnoreLookInput(true) end)
    end
end
end
