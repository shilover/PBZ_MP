-- base_tools.lua —— 12-08 §523（docs/SHARED_BASE_1208.md 包 4）：几样各玩法各写一份的小工具，放基础包（全局表，主代码块的 local 已满）：
--   TOOLS    —— 剩余时间 m:ss（对决 / 多人 / 基础包倒计时各写一份）、角度折算到 [-180, 180)（对决 normYaw）
--   CTRLFIX  —— 脱困"恢复操作"（里武林 12-01 ROY.fixControl 的通用那几步）：输入模式回 GameOnly + 清按键、移动 / 视角输入不再忽略、
--               移动模式 None 改回走路、人被藏了放出来。对决 / 多人房以后的面板入口也能直接调（面板入口这次没加）
-- 玩法经 BASEX.multiCtx 的 tools / fixControl 拿（里武林经 mpBase 的 fixControl）；老基础包没有 = 玩法退回自己的。
-- 规矩：只搬家，行为一字不改。
return function(P__)
local G, getP1, valid = P__.G, P__.getP1, P__.valid

TOOLS = {}
-- §307 D7：HUD 剩余时间用 m:ss（负数 / 读不到 = 0:00，小数舍掉）
function TOOLS.mmss(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end
-- 角度折算到 [-180, 180)（读不到 = 0）；注意 base_charge BOWAIM.norm 是 (-180, 180]，180 那一点不一样，没合
function TOOLS.normYaw(yaw)
    yaw = tonumber(yaw) or 0.0
    return (yaw + 180.0) % 360.0 - 180.0
end

CTRLFIX = {}
-- 恢复操作：把可能卡住的操作都恢复一遍（都是重复做没副作用的），返回做了哪些（中文短语列表，调用方写日志）。
-- 什么时候能用（交手中、活着、没被冻住…）是调用方自己判断；opt.mid(done) = 调用方自己的步骤，插在"输入模式"之后
-- （里武林清多人模块残留的关输入记号，同原来的顺序）
function CTRLFIX.restore(opt)
    local done = {}
    if G.gameInputBlock then
        local okI, r, err = pcall(G.gameInputBlock, false)
        done[#done + 1] = (okI and r) and "输入模式" or ("!! 输入模式 " .. tostring(okI and err or r))
    end
    if opt and opt.mid then opt.mid(done) end
    local pc = G.getP1PC and G.getP1PC() or nil
    if pc and valid(pc) then
        pcall(function() pc:ResetIgnoreMoveInput() end)
        pcall(function() pc:ResetIgnoreLookInput() end)
        done[#done + 1] = "移动 / 视角输入"
    end
    local p1 = getP1()
    if p1 and valid(p1) then
        local mode
        pcall(function() mode = p1.CharacterMovement.MovementMode end)
        if tonumber(mode) == 0 then
            pcall(function() p1.CharacterMovement:SetMovementMode(1, 0) end)
            done[#done + 1] = "移动模式 None → 走路"
        end
        local hidden
        pcall(function() hidden = p1.bHidden end)
        if hidden == true then
            pcall(function() p1:SetActorHiddenInGame(false) end)
            done[#done + 1] = "角色被藏 → 显示"
        end
    end
    return done
end
end
