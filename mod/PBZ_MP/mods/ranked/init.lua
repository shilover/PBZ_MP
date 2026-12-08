-- mods\ranked\init.lua —— 武林盟主（排位）mod：往基础联机包的 1v1 上加的玩法（docs/FORNET_LAYERS.md；以前是 ext\ranked 扩展包，11-13 改成 mod）。
-- L3 订阅版：自己载同目录的 client.lua，用基础联机包的服务 pvp.rankedCtx 给的面板 / 对局表构造；client.lua 自己往面板加连接方式 / 页、挂对局事件。
-- 基础联机包不再按名字载排位。联机程序插件 lobby_ranked.dll（和服务器之间的排位协议）由联机程序扫 mods\ranked\ 载入，发包照样查同意键 ranked。
local M = ...
local P = M.use("pvp")
if not (P and P.rankedCtx) then error("基础联机包没有提供 pvp.rankedCtx（版本对不上？）") end
local ctx = P.rankedCtx()
if not ctx then error("基础联机包还没准备好排位要的面板表") end
local chunk, err = loadfile(M.dir .. "/" .. (M.manifest.client or "client.lua"))
if not chunk then error("client.lua 载入失败：" .. tostring(err)) end
local mk = chunk()
if type(mk) ~= "function" then error("client.lua 没有返回构造函数") end
RANKED = mk(ctx)      -- 全局名照旧（基础联机包的测试 / 排查用）
M.provide("ranked", RANKED)

local NOTE = {
    zh = { "排行榜里的昵称 / 积分要改名或删除：联系你所用那台服务器的管理员。", "排位身份是本机的一串随机密钥；换电脑在排位账号页导出 / 导入。" },
    en = { "To rename or delete your leaderboard entry, contact the admin of the server you use.", "Your ranked id is a random key on this PC; export / import it on the ranked account page." },
}
local ui = M.use("ui")
if ui and ui.addModRows then
    ui.addModRows(M.name, function(items, T)
        for i = 1, #NOTE.zh do items[#items + 1] = { label = "    " .. T(NOTE.zh[i], NOTE.en[i]) } end
    end)
end
M.log("排位 mod：client.lua 已载入（自己注册连接方式 / 页），联机程序插件 lobby_ranked.dll 由联机程序载入")
