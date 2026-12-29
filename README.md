# PBZ_MP — online play for Phantom Blade Zero

[中文](README.zh.md)

An unofficial, fan-made mod that lets you play Phantom Blade Zero with other people. They appear in your world with their own weapons, Phantom Edges, outfits and moves. Most modes can also be played alone.

It is also an **example for [4net](https://github.com/shilover/fornet)**: how a mod that real players already use is built on 4net.

**Download:** [Nexus Mods](https://www.nexusmods.com/phantombladezero/mods/591) · [GitHub releases](https://github.com/shilover/PBZ_MP/releases)

**Status: beta.** Most testing was done with two copies of the game on one PC. Please back up your save first.

## Modes

| Mode | Players | What it is |
|---|---|---|
| 1v1 Duel | 2, others watch or take turns | Rounds, a timer and a ready check |
| Ranked | 2 | Rated 1v1 with fixed rules and a leaderboard |
| Brawl | up to 12 | Elimination or Score Attack, free-for-all or teams |
| Hidden Wulin | 1–12 | Random enemies, elites, bosses and loot in Pangzhen. Challenge is PvE for one or two players, 66 Days is PvPvE |
| The Tower | 1–2 | Climb against a countdown: 51 floors, Boss Rush with 30, or custom levels |
| Side-Scroller | 1–2 | The game's own maps with a side camera: 14 stages plus a hidden arena |
| Auto Chess | 1–4 | Classic with 48 pieces, or Triple Clash for two. The pieces are the game's enemies and bosses |
| Hide and Seek | 2–12 | Prop hunt: turn into a prop, blend into a crowd, or go unseen |
| Lion Duel | 2–4 | Spit fireballs at each other from wooden posts |

It also has local AI sparring and a training dummy, spectating, a challenge board, Nearby (see players on the same map without a room), leaderboards and gamepad support.

## Install and play

1. Install [UE4SS for Phantom Blade Zero](https://www.nexusmods.com/phantombladezero/mods/5) (1.0.4 or newer) into `<game folder>\platform\steam\`.
2. Copy the `PBZ_MP` folder from the release zip into `<game folder>\platform\steam\ue4ss\Mods\`.
3. Load a save, press **Home**, choose how to connect and pick a mode. Press **F1** when you are ready.

Everyone in a room, spectators included, needs the same version. Controls, updating and troubleshooting are in [INSTALL.txt](INSTALL.txt).

## Lobby server

LAN rooms need no server. To play over the internet, everyone uses the same lobby server. None is filled in by default. The panel offers the test server `pbzol.duckdns.org`, which may be down or reset at any time.

You can also run your own with Node.js 18 or newer:

```bash
node server/pbz-lobby-server.mjs --port 27020
```

Allow UDP 27020 in the firewall. See [server/README.md](server/README.md) for the options. For ranked, leaderboards and level sharing, copy the files in `exts/ranked/server` next to `pbz-lobby-server.mjs` and add `--ranked <data file>`. Nearby needs `--online`. The challenge board is part of the mod and works on the test server. Its server is not public, so it is not available on servers you host yourself.

## Privacy

The first time you go online, one page lists what is sent and to whom, and the mod sends nothing online until you accept it. Players connect directly, so they can see each other's IP address. Full text: [PRIVACY.en.md](PRIVACY.en.md).

## Build from source

```bat
git clone --recursive https://github.com/shilover/PBZ_MP.git
rem already cloned: git submodule update --init
deploy.bat          rem builds the DLLs (.NET 8 SDK + MSVC build tools) and installs into the game; game folder on line 1 of game_dir.txt
```

This edition has no Steam plugin.

## How this mod uses 4net

| 4net layer | In this repository | What it is |
|---|---|---|
| 4net itself | `fornet/` (submodule) | Host, network layer, lobby helper, lobby server. Deployed as `Scripts\main.lua` + `fornet_lobby.dll` |
| Adapter | `mod/PBZ_MP/games/pbz/` + `Scripts/pbz_game.lua` etc. | Touches game objects: spawn puppets, play moves, read / write health and attributes, block input, teleport |
| Play mods | `mod/PBZ_MP/mods/base`, `spec`, `multi`, `royale`, `tower`, `prophunt`, `lion`, `side`, `chess`, `ranked`, `challenge` | Base play (panel, 1v1, local AI, room settings), spectating, multiplayer, Hidden Wulin (random PvPvE), Tower (51 floors, solo / co-op), Hide and Seek (prop hunt), Lion Duel (fireballs on the poles), Side-Scroller (the original maps as side-scrolling stages, solo / co-op), Auto Chess (classic for 1–4 players, and the two-player Triple Clash), challenge board (client only, plugin source in `exts/challenge/lobby`), ranked client (plugin source in `exts/ranked/lobby`, ranked server in `exts/ranked/server`). Sources live in `Scripts/`; `deploy.bat` copies each into its mod folder |
| The game's data for the lobby helper | `mod/PBZ_MP/games/pbz/manifest.txt` | Game name, process name, save backup before a match, version, **wire names**, local-AI plugin name. Read at run time: `fornet_lobby.dll` is the same file for every game |
| Local AI plugin | `mod/PBZ_MP/lobby/` | `LocalAi*.cs` built into `games/pbz/pbz_localai.dll` (`build_localai.bat`), loaded through 4net's local-AI plugin interface |
| Lobby server | `server/` | Generated from `fornet/server` by `tools/gen_pbz_server.py`; only the wire-names line differs |

Wire names: this mod had players before it moved to 4net, so `games/pbz/manifest.txt` and the server set 4net's neutral names (`4N|` …) back to the
mod's original ones (`PBZS|` …), and old and new versions and running servers keep working together. A new game keeps 4net's defaults
(see 4net's usage guide).

## License

GPL-3.0 (`LICENSE`); `server/` is AGPL-3.0 (`server/LICENSE`): if others use your modified server, you must offer them its source.

This is a free, non-commercial project. It contains no game assets, does not change paid content and does not bypass any protection. It is not affiliated with S-GAME, Phantom Blade Zero or Valve. If the developer or a rights holder asks, the author will change it or take it down.
