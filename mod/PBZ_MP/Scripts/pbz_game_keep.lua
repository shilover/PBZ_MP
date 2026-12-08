-- pbz_game_keep.lua —— 12-08 §520 1a：类 / 资源对象防回收 + 带缓存的加载（从里武林 pbz_royale_engine2.lua 的 keepClass 挪到适配层，所有玩法共用）。
-- 接线同别的拆分段：return function(P__) … end，pbz_game.lua 在别的段之前载入；函数挂在 LO 上（G.LO），pbz_game_export 再导出成 G.keepObj 等。
--
-- 为什么：游戏没有 AddToRootSet，Lua 引用也挡不住垃圾回收。读过的资源（替身武器配置、技能 / 效果类、格挡 / 回放用的蒙太奇）
-- 最后一个用它的东西没了就被回收，下次又同步读一遍（日志里替身武器配置开局 881 ms、换影武 72 ms；里武林小怪蓝图 12-05 读了 125 次、66 次是"缓存失效"）。
-- 做法（12-06 里武林 PBZ_AgentCtl 实测过）：建一个放进 root set 的 ObjectLibrary（标志 0xC0 = RF_MarkAsRootSet | RF_Transient），
-- 把读过的对象塞进它的 Objects 数组，被引用着就不回收；放掉 = 清空数组，照常给垃圾回收。只留类 / 资源，不留实例。
-- 每个"标签"一个库（基础包 base，里武林 royale …），各放各的；有上限（满了就不再加，日志写一次），别无限涨。
return function(P__)
local out, LO, valid, now = P__.out, P__.LO, P__.valid, P__.now

local KEEP = { ON = true, CAP = 300, libs = {}, n = { hit = 0, stale = 0, miss = 0 } }
LO.KEEP = KEEP
-- 各标签的上限（没写的用 KEEP.CAP）：里武林以前没上限（一局结束才放），给大一点照旧
KEEP.CAPS = { royale = 2000 }

local function libOf(tag)
    tag = tag or "base"
    local L = KEEP.libs[tag]
    if not L then
        L = { tag = tag, set = {}, n = 0, lib = nil, fail = nil, full = false, cache = {} }
        KEEP.libs[tag] = L
    end
    return L
end
local function library(L)
    if valid(L.lib) then return L.lib end
    local sfo, sco, fname = StaticFindObject, StaticConstructObject, FName
    if not (sfo and sco and fname) then L.fail = "没有 StaticConstructObject"; return nil end
    local name = "PBZMP_Keep_" .. L.tag
    local found
    pcall(function() found = sfo("/Engine/Transient." .. name) end)      -- 重载模组时上次建的还在（root set）
    if valid(found) then L.lib = found; return found end
    local ok, lib = pcall(function() return sco(sfo("/Script/Engine.ObjectLibrary"), sfo("/Engine/Transient"), fname(name), 0xC0) end)
    if ok and valid(lib) then L.lib = lib; return lib end
    L.fail = tostring(lib)
    return nil
end

-- 留住一个对象（同一个 key 只留一次）。key 默认用全名；返回 true = 这次放进去了
function LO.keepObj(obj, tag, key)
    if not KEEP.ON or not valid(obj) then return false end
    local L = libOf(tag)
    if not key then pcall(function() key = obj:GetFullName() end) end
    key = key or tostring(obj)
    if L.set[key] then return false end
    local cap = KEEP.CAPS[L.tag] or KEEP.CAP
    if L.n >= cap then
        if not L.full then L.full = true; out("留住资源（%s）：已满 %d 个，之后读的不再留（下次放掉后重新开始）", L.tag, cap) end
        return false
    end
    local lib = library(L)
    if not lib then
        if L.fail then out("!! 留住资源（%s）：建不出 ObjectLibrary（%s），退回旧做法（不留）", L.tag, L.fail); L.fail = nil end
        return false
    end
    local ok, err = pcall(function() local a = lib.Objects; a[#a + 1] = obj end)
    if ok then L.set[key] = true; L.n = L.n + 1; return true end
    out("!! 留住资源（%s）：放不进去：%s", L.tag, tostring(err))
    return false
end

-- 放掉一个标签留住的全部（清空数组，照常给垃圾回收）。tag = nil → 全部标签。返回放掉几个
function LO.releaseKept(tag, why)
    local total = 0
    for t, L in pairs(KEEP.libs) do
        if tag == nil or t == tag then
            if L.n > 0 and valid(L.lib) then pcall(function() L.lib.Objects:Empty() end) end
            if L.n > 0 and why then out("留住资源（%s）：%s，放掉 %d 个", t, why, L.n) end
            total = total + L.n
            L.set, L.n, L.full, L.cache = {}, 0, false, {}
        end
    end
    return total
end

function LO.keptCount(tag)
    if tag then local L = KEEP.libs[tag]; return L and L.n or 0 end
    local n = 0
    for _, L in pairs(KEEP.libs) do n = n + L.n end
    return n
end

-- 带缓存的读：先看这个标签记着的对象还在不在（命中），记过但没了（失效）/ 没记过（未命中）就调 loader(key) 读，
-- 读到了记下并留住。timing 表（可选）写 timing.cache = "命中" / "失效" / "未命中"（同里武林 loadMobClass）
function LO.loadKept(key, loader, tag, timing)
    local L = libOf(tag)
    local o = L.cache[key]
    if valid(o) then
        KEEP.n.hit = KEEP.n.hit + 1
        if timing then timing.cache = "命中" end
        return o
    end
    if o ~= nil then KEEP.n.stale = KEEP.n.stale + 1 else KEEP.n.miss = KEEP.n.miss + 1 end
    if timing then timing.cache = o ~= nil and "失效" or "未命中" end
    L.cache[key] = nil
    o = loader(key)
    if valid(o) then
        L.cache[key] = o
        LO.keepObj(o, tag, key)
        return o
    end
    return nil
end
-- 只查缓存（不读）：记着、还有效就返回
function LO.keptGet(key, tag)
    local L = KEEP.libs[tag or "base"]
    local o = L and L.cache[key]
    if valid(o) then KEEP.n.hit = KEEP.n.hit + 1; return o end
    return nil
end
-- 读到一个对象后记进缓存并留住（调用方自己读的时候用）
function LO.keepPut(key, obj, tag)
    if not valid(obj) then return end
    libOf(tag).cache[key] = obj
    LO.keepObj(obj, tag, key)
end
function LO.keepStats()
    return KEEP.n.hit, KEEP.n.stale, KEEP.n.miss, LO.keptCount()
end
end
