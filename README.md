# PBZ_MP — online-play mod for Phantom Blade Zero (a 4net example)

[中文](README.zh.md)

An unofficial online-play mod for Phantom Blade Zero (Steam, UE4SS): 1v1, spectating, multiplayer (elimination / points / duel), Hidden Wulin (random PvPvE), Tower, Prop Hunt, Lion Duel, side-scrolling stages, Auto Chess, ranked client, local AI practice.
It is also an **example for [4net](https://github.com/shilover/fornet)**: how a mod that real players already use is built on 4net.

> This repository restarted on 2026-11-16 (old history removed). This edition has no Steam plugin. The ranked mode is included: client mod, lobby plugin source (`exts/ranked/lobby`) and ranked server (`exts/ranked/server`: copy `pbz-ranked.mjs` next to `server/pbz-lobby-server.mjs` and start the lobby server with `--ranked <data file>`).
> Not affiliated with S-GAME or Phantom Blade Zero.

## Install

See [INSTALL.txt](INSTALL.txt) (中文：[安装说明.txt](安装说明.txt)). Ready-made packages are on the releases page; no need to build.

## Test server

The mod comes with no lobby server filled in. For testing you can use `pbzol.duckdns.org`: in the panel (Home), System settings →
Network... → Lobby server. It is a test server and may be down or reset at any time; you can also run your own (`server/`).

## Build from source

```bat
git clone --recursive https://github.com/shilover/PBZ_MP.git
rem already cloned: git submodule update --init
deploy.bat          rem builds the lobby helper (.NET 8 SDK + MSVC build tools) and installs into the game; game folder on line 1 of game_dir.txt
```

## How this mod uses 4net

| 4net layer | In this repository | What it is |
|---|---|---|
| 4net itself | `fornet/` (submodule) | Host, network layer, lobby helper, lobby server. Deployed as `Scripts\main.lua` + `fornet_lobby.dll` |
| Adapter | `mod/PBZ_MP/games/pbz/` + `Scripts/pbz_game.lua` etc. | Touches game objects: spawn puppets, play moves, read / write health and attributes, block input, teleport |
| Play mods | `mod/PBZ_MP/mods/base`, `spec`, `multi`, `royale`, `tower`, `prophunt`, `lion`, `side`, `chess`, `ranked`, `challenge` | Base play (panel, 1v1, local AI, room settings), spectating, multiplayer, Hidden Wulin (random PvPvE), Tower (51 floors, solo / co-op), Prop Hunt, Lion Duel (fireballs on the poles), Side-Scroller (the original maps as side-scrolling stages, solo / co-op), Auto Chess (classic for 1–4 players, and the two-player Triple Clash), challenge board (client only, plugin source in `exts/challenge/lobby`), ranked client (plugin source in `exts/ranked/lobby`, ranked server in `exts/ranked/server`). Sources live in `Scripts/`; `deploy.bat` copies each into its mod folder |
| The game's data for the lobby helper | `mod/PBZ_MP/games/pbz/manifest.txt` | Game name, process name, save backup before a match, version, **wire names**, local-AI plugin name. Read at run time: `fornet_lobby.dll` is the same file for every game |
| Local AI plugin | `mod/PBZ_MP/lobby/` | `LocalAi*.cs` built into `games/pbz/pbz_localai.dll` (`build_localai.bat`), loaded through 4net's local-AI plugin interface |
| Lobby server | `server/` | Generated from `fornet/server` by `tools/gen_pbz_server.py`; only the wire-names line differs |

Wire names: this mod had players before it moved to 4net, so `games/pbz/manifest.txt` and the server set 4net's neutral names (`4N|` …) back to the
mod's original ones (`PBZS|` …), and old and new versions and running servers keep working together. A new game keeps 4net's defaults
(see 4net's usage guide).

## License

GPL-3.0 (`LICENSE`); `server/` is AGPL-3.0 (`server/LICENSE`).
