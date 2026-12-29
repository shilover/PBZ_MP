# PBZ_MP — 影之刃零联机 mod

[English](README.md)

非官方、玩家自制的《影之刃零》联机 mod。别人会带着自己的武器、影之武装、外观和招式出现在你的世界里。多数玩法一个人也能玩。

它同时是 **[4net](https://github.com/shilover/fornet) 的示例**：一个已经有玩家在用的游戏 mod，是怎么搭在 4net 上的。

**下载：**[Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/591) · [GitHub 发布页](https://github.com/shilover/PBZ_MP/releases)

**目前是测试版。**大多是在一台电脑上开两份游戏测的，请先备份存档。

## 玩法

| 玩法 | 人数 | 内容 |
|---|---|---|
| 1v1 对决 | 2 人，其他人观战或轮流上场 | 分回合、有时限，双方准备后开打 |
| 武林盟主 | 2 人 | 规则固定的 1v1 排位，有积分和排行榜 |
| 群雄混战 | 最多 12 人 | 单局淘汰或积分赛，各自为战或分队 |
| 里武林 | 1–12 人 | 在庞镇对付随机出现的小怪、精英和 Boss，打怪掉装备。挑战是单人 / 双人 PvE，六十六天是 PvPvE |
| 登楼 | 1–2 人 | 在倒计时里往上打：挑战 51 层，Boss Rush 30 层，也能自己做关卡 |
| 横版过关 | 1–2 人 | 原版地图加侧面镜头，14 个大关和一个隐藏擂台 |
| 自走棋 | 1–4 人 | 经典有 48 只棋子，三阵对决是双人。棋子都是原版的怪和 Boss |
| 躲猫猫 | 2–12 人 | 变成道具、混进路人，或者隐身 |
| 舞狮对决 | 2–4 人 | 站在木桩上互喷火球 |

另外还有本地 AI 陪练和木桩、观战、约战、附近（不进房间也能看到同一张地图里的玩家）、排行榜和手柄操作。

## 安装和开始

1. 把[影之刃零用的 UE4SS](https://www.nexusmods.com/phantombladezero/mods/5)（1.0.4 或更新）解压到 `<游戏目录>\platform\steam\`。
2. 把发布包里的 `PBZ_MP` 文件夹拷进 `<游戏目录>\platform\steam\ue4ss\Mods\`。
3. 读档，按 **Home**，选连接方式和玩法，准备好了按 **F1**。

同一房间的人（包括观战的）要用同一个版本。按键、升级和常见问题见 [安装说明.txt](安装说明.txt)。

## 大厅服务器

局域网不需要服务器。隔着网络一起玩，大家要用同一台大厅服务器。默认不填，面板可以一键填入测试服务器 `pbzol.duckdns.org`，它随时可能维护或重置。

也可以自己架一台，要 Node.js 18 以上：

```bash
node server/pbz-lobby-server.mjs --port 27020
```

防火墙放行 UDP 27020，参数见 [server/README.zh.md](server/README.zh.md)。想要排位、排行榜和关卡分享，把 `exts/ranked/server` 里的文件拷到 `pbz-lobby-server.mjs` 旁边，启动时加 `--ranked <数据文件>`。附近要加 `--online`。约战是 mod 自带的，连测试服务器就能用；它的服务端没有公开，所以自己架的服务器上用不了。

## 隐私

第一次联机时会有一页说明，写清楚发什么、发给谁，同意之前 mod 不会往外发任何东西。玩家之间直接连接，所以能看到对方的 IP。全文见 [PRIVACY.md](PRIVACY.md)。

## 从源码编译

```bat
git clone --recursive https://github.com/shilover/PBZ_MP.git
rem 已经克隆过：git submodule update --init
deploy.bat          rem 编译各个 DLL（要 .NET 8 SDK + MSVC 生成工具）并装进游戏；游戏目录写在 game_dir.txt 第一行
```

这一版不带 Steam 相关插件。

## 这个 mod 怎么用 4net

| 4net 的层 | 在本仓库 | 内容 |
|---|---|---|
| 4net 本体 | `fornet/`（子模块） | 宿主、网络层、联机程序、大厅服务端。部署成 `Scripts\main.lua` + `fornet_lobby.dll` |
| 适配层 | `mod/PBZ_MP/games/pbz/` + `Scripts/pbz_game.lua` 等 | 调游戏对象：生成替身、放招、读写血量 / 属性、关输入、传送 |
| 玩法 mod | `mod/PBZ_MP/mods/base`、`spec`、`multi`、`royale`、`tower`、`prophunt`、`lion`、`side`、`chess`、`ranked`、`challenge` | 基础玩法（面板、1v1、本地 AI、房间设置）、观战、多人、里武林（随机 PvPvE）、登楼（51 层，单人 / 双人）、躲猫猫、舞狮对决、横版过关（原版地图做成横版关卡，单人 / 双人）、自走棋（经典 1–4 人、三阵对决双人）、约战（只有客户端，插件源码在 `exts/challenge/lobby`）、武林盟主排位客户端（插件源码在 `exts/ranked/lobby`，排位服务端在 `exts/ranked/server`）。源文件在 `Scripts/`，`deploy.bat` 按 mod 拷到各自目录 |
| 联机程序用的游戏数据 | `mod/PBZ_MP/games/pbz/manifest.txt` | 游戏名、进程名、开局备份存档、版本号、**线上协议名**、本地 AI 插件名。运行时读：`fornet_lobby.dll` 对所有游戏都是同一个文件 |
| 本地 AI 插件 | `mod/PBZ_MP/lobby/` | `LocalAi*.cs` 编成 `games/pbz/pbz_localai.dll`（`build_localai.bat`），经 4net 的本地 AI 插件接口载入 |
| 大厅服务端 | `server/` | 由 `tools/gen_pbz_server.py` 从 `fornet/server` 生成，只换了协议名那一行 |

协议名：这个 mod 在换到 4net 之前就有玩家了，所以它在 `games/pbz/manifest.txt` 和服务端里把 4net 的中性名（`4N|` …）设回自己原来的（`PBZS|` …），
新旧版本、已经在跑的服务器照常互通。新游戏用 4net 的默认值就行，见 4net 的使用说明。

## 许可证

GPL-3.0（`LICENSE`）；`server/` 是 AGPL-3.0（`server/LICENSE`），改过的服务端给别人用，要向玩家提供改过的源码。

本项目免费、非商业，不含游戏资源，不修改付费内容，不绕过任何保护机制，与 S-GAME、《影之刃零》官方和 Valve 无关。开发商或权利人提出要求时，作者会配合修改或下架。
