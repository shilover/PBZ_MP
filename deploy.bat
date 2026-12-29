@echo off
rem Build the lobby program and install the mod into the game folder.
rem Keep this file ASCII only: cmd misreads UTF-8 batch files that contain
rem multi-byte characters (lines get cut and run as commands). Explanations
rem in Chinese live in docs/DEPLOY.md.
rem Game folder: env PBZ_GAME_DIR, else first line of game_dir.txt (local, not in git).
setlocal
cd /d "%~dp0"
if "%PBZ_GAME_DIR%"=="" if exist "game_dir.txt" set /p PBZ_GAME_DIR=<"game_dir.txt"
if "%PBZ_GAME_DIR%"=="" (
  echo ERROR: game folder unknown. Create game_dir.txt with the game folder on line 1, e.g. E:\SteamLibrary\steamapps\common\PBZ , or set PBZ_GAME_DIR
  exit /b 1
)
set "MODS=%PBZ_GAME_DIR%\platform\steam\ue4ss\Mods"
set "DST=%MODS%\PBZ_MP"
if not exist "%MODS%" (
  echo ERROR: UE4SS Mods folder not found: %MODS%
  exit /b 1
)

rem fornet\ is a git submodule (github.com/shilover/fornet). A fresh clone / new worktree has it empty.
if not exist "fornet\lobby\build.bat" (
  echo ERROR: fornet\ is empty. Run: git submodule update --init
  exit /b 1
)

rem 4net 0.5 red line (docs/FORNET_GENERIC_DLL.md): the lobby program is built from fornet\ exactly as it is, no game code compiled in.
rem PBZ's names / wire names / save paths come from games\pbz\manifest.txt at run time; the local AI is the plugin games\pbz\pbz_localai.dll.
set "FORNET_GAME_CS="
set "FORNET_EXE=PBZLobby"
if not defined FORNET_DOTNET if defined PBZ_DOTNET set "FORNET_DOTNET=%PBZ_DOTNET%"
call fornet\lobby\build.bat
if errorlevel 1 exit /b 1
call fornet\lobby\aot\build_aot.bat
if errorlevel 1 exit /b 1
call exts\ranked\lobby\build_ranked.bat
if errorlevel 1 exit /b 1
rem Challenge board plugin
if exist exts\challenge\lobby\build_challenge.bat call exts\challenge\lobby\build_challenge.bat
if errorlevel 1 exit /b 1
call mod\PBZ_MP\lobby\build_localai.bat
if errorlevel 1 exit /b 1
rem Tests / tools that run the lobby helper outside the game set FORNET_GAME_MANIFEST to mod\PBZ_MP\games\pbz\manifest.txt (red line: nothing of PBZ goes into fornet\)

if not exist "%DST%\Scripts" mkdir "%DST%\Scripts"
if not exist "%DST%\net" mkdir "%DST%\net"
if not exist "%DST%\rec" mkdir "%DST%\rec"
rem Layout (docs/FORNET_LAYERS.md): Scripts\ = 4net, games\pbz\ = adapter, mods\<name>\ = gameplay mods.
rem First install of a mod (no manifest yet) gets on.txt = enabled; later deploys never touch on.txt.
if not exist "%DST%\games\pbz" mkdir "%DST%\games\pbz"
for %%M in (base spec multi ranked royale tower prophunt lion side chess) do if not exist "%DST%\mods\%%M" mkdir "%DST%\mods\%%M"
for %%M in (base spec multi royale tower prophunt lion side chess ranked) do if not exist "%DST%\mods\%%M\manifest.txt" type nul > "%DST%\mods\%%M\on.txt"
rem Ranked used to be ext\ranked: keep its enabled state when migrating to mods\ranked.
if exist "%DST%\ext\ranked\on.txt" if not exist "%DST%\mods\ranked\manifest.txt" type nul > "%DST%\mods\ranked\on.txt"

rem 4net (no UI, no gameplay)
copy /y "fornet\lua\fornet_host.lua" "%DST%\Scripts\main.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_core.lua" "%DST%\Scripts\fornet_core.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_net.lua" "%DST%\Scripts\fornet_net.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_log.lua" "%DST%\Scripts\fornet_log.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_ext.lua" "%DST%\Scripts\fornet_ext.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_mods.lua" "%DST%\Scripts\fornet_mods.lua" >nul || goto :copyfail
for %%F in (fornet_ui fornet_hud fornet_match) do if exist "%DST%\Scripts\%%F.lua" del /f /q "%DST%\Scripts\%%F.lua" >nul 2>&1

rem Adapter: game access only
copy /y "mod\PBZ_MP\games\pbz\manifest.txt" "%DST%\games\pbz\manifest.txt" >nul || goto :copyfail
> "%DST%\games\games.txt" echo pbz
copy /y "mod\PBZ_MP\games\pbz\adapter.lua" "%DST%\games\pbz\adapter.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_game.lua" "%DST%\games\pbz\pbz_game.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_abilities.lua" "%DST%\games\pbz\pbz_abilities.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\games\pbz\pbz_localai.dll" "%DST%\games\pbz\pbz_localai.dll" >nul || goto :dllfail
copy /y "mod\PBZ_MP\Scripts\pbz_places.lua" "%DST%\games\pbz\pbz_places.lua" >nul || goto :copyfail
rem Split files (docs/SPLIT_FILES.md): parts moved out of a big script sit next to it as <script>_<part>.lua and deploy with it
for %%F in (mod\PBZ_MP\Scripts\pbz_game_*.lua) do copy /y "%%F" "%DST%\games\pbz\%%~nxF" >nul || goto :copyfail
for %%F in (main pbz_balance pbz_spec pbz_stdgear pbz_multi pbz_ranked) do if exist "%DST%\games\pbz\%%F.lua" del /f /q "%DST%\games\pbz\%%F.lua" >nul 2>&1

rem Base package: panel + 1v1 + match framework + local AI + room settings
copy /y "mod\PBZ_MP\mods\base\manifest.txt" "%DST%\mods\base\manifest.txt" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\base\init.lua" "%DST%\mods\base\init.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\main.lua" "%DST%\mods\base\main.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_ui.lua" "%DST%\mods\base\fornet_ui.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_hud.lua" "%DST%\mods\base\fornet_hud.lua" >nul || goto :copyfail
copy /y "fornet\lua\fornet_match.lua" "%DST%\mods\base\fornet_match.lua" >nul || goto :copyfail
for %%F in (fornet\lua\fornet_ui_*.lua) do copy /y "%%F" "%DST%\mods\base\%%~nxF" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_balance.lua" "%DST%\mods\base\pbz_balance.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_stdgear.lua" "%DST%\mods\base\pbz_stdgear.lua" >nul || goto :copyfail
rem main.lua slimming (docs/MAIN_SLIM.md): sections moved out of main.lua live in Scripts\base_*.lua and go to mods\base\
for %%F in (mod\PBZ_MP\Scripts\base_*.lua) do copy /y "%%F" "%DST%\mods\base\%%~nxF" >nul || goto :copyfail

rem Spectate / multiplayer mods
copy /y "mod\PBZ_MP\mods\spec\manifest.txt" "%DST%\mods\spec\manifest.txt" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\spec\init.lua" "%DST%\mods\spec\init.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_spec.lua" "%DST%\mods\spec\pbz_spec.lua" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\Scripts\pbz_spec_*.lua) do copy /y "%%F" "%DST%\mods\spec\%%~nxF" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\spec\PRIVACY.md" "%DST%\mods\spec\PRIVACY.md" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\spec\PRIVACY.en.md" "%DST%\mods\spec\PRIVACY.en.md" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\multi\manifest.txt" "%DST%\mods\multi\manifest.txt" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\multi\init.lua" "%DST%\mods\multi\init.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_multi.lua" "%DST%\mods\multi\pbz_multi.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\Scripts\pbz_duel.lua" "%DST%\mods\multi\pbz_duel.lua" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\Scripts\pbz_multi_*.lua) do copy /y "%%F" "%DST%\mods\multi\%%~nxF" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\Scripts\pbz_duel_*.lua) do copy /y "%%F" "%DST%\mods\multi\%%~nxF" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\multi\PRIVACY.md" "%DST%\mods\multi\PRIVACY.md" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\multi\PRIVACY.en.md" "%DST%\mods\multi\PRIVACY.en.md" >nul || goto :copyfail
rem Old-layout game scripts left in Scripts\ are removed
for %%F in (pbz_game pbz_abilities pbz_places pbz_balance pbz_spec pbz_stdgear pbz_multi pbz_duel pbz_royale pbz_royale_data pbz_royale_journal pbz_royale_engine pbz_royale_transfer pbz_royale_boss pbz_ranked pbz_ext) do if exist "%DST%\Scripts\%%F.lua" del /f /q "%DST%\Scripts\%%F.lua" >nul 2>&1
copy /y "mod\PBZ_MP\enabled.txt" "%DST%\enabled.txt" >nul || goto :copyfail
rem PBZLobby.exe is not deployed (test / debug only); remove an old copy
if exist "%DST%\PBZLobby.exe" del /f /q "%DST%\PBZLobby.exe" >nul 2>&1

copy /y "fornet\lobby\aot\out\dev\fornet_lobby.dll" "%DST%\fornet_lobby.dll" >nul || goto :dllfail
if exist "%DST%\pbz_lobby.dll" del /f /q "%DST%\pbz_lobby.dll" >nul 2>&1
if exist "%DST%\pbz_lobby.dll" echo WARN: old pbz_lobby.dll could not be deleted (game running?)

rem Hidden Wulin (mods\royale): enabled on first install like base / spec / multi; its consent text is still asked before opening / joining a room
copy /y "mod\PBZ_MP\mods\royale\manifest.txt" "%DST%\mods\royale\manifest.txt" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\init.lua" "%DST%\mods\royale\init.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale.lua" "%DST%\mods\royale\pbz_royale.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_data.lua" "%DST%\mods\royale\pbz_royale_data.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_journal.lua" "%DST%\mods\royale\pbz_royale_journal.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_engine.lua" "%DST%\mods\royale\pbz_royale_engine.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_transfer.lua" "%DST%\mods\royale\pbz_royale_transfer.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_boss.lua" "%DST%\mods\royale\pbz_royale_boss.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_kit.lua" "%DST%\mods\royale\pbz_royale_kit.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_chest.lua" "%DST%\mods\royale\pbz_royale_chest.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_points.lua" "%DST%\mods\royale\pbz_royale_points.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_teams.lua" "%DST%\mods\royale\pbz_royale_teams.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_mobsync.lua" "%DST%\mods\royale\pbz_royale_mobsync.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_story.lua" "%DST%\mods\royale\pbz_royale_story.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_save.lua" "%DST%\mods\royale\pbz_royale_save.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_tier.lua" "%DST%\mods\royale\pbz_royale_tier.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_tiers.lua" "%DST%\mods\royale\pbz_royale_tiers.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_names_en.lua" "%DST%\mods\royale\pbz_royale_names_en.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_corpse.lua" "%DST%\mods\royale\pbz_royale_corpse.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_setup.lua" "%DST%\mods\royale\pbz_royale_setup.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_diff.lua" "%DST%\mods\royale\pbz_royale_diff.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_native.lua" "%DST%\mods\royale\pbz_royale_native.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_clock.lua" "%DST%\mods\royale\pbz_royale_clock.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_endless.lua" "%DST%\mods\royale\pbz_royale_endless.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_dev.lua" "%DST%\mods\royale\pbz_royale_dev.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_engine2.lua" "%DST%\mods\royale\pbz_royale_engine2.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_follow.lua" "%DST%\mods\royale\pbz_royale_follow.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\pbz_royale_mobsync2.lua" "%DST%\mods\royale\pbz_royale_mobsync2.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\PRIVACY.md" "%DST%\mods\royale\PRIVACY.md" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\royale\PRIVACY.en.md" "%DST%\mods\royale\PRIVACY.en.md" >nul || goto :copyfail
rem Royale used to ride inside mods\multi (never released): remove stale copies
for %%F in (pbz_royale pbz_royale_data pbz_royale_journal pbz_royale_engine pbz_royale_transfer pbz_royale_boss) do if exist "%DST%\mods\multi\%%F.lua" del /f /q "%DST%\mods\multi\%%F.lua" >nul 2>&1

rem Tower (mods\tower): 51-floor climb, needs royale; no consent item of its own
copy /y "mod\PBZ_MP\mods\tower\manifest.txt" "%DST%\mods\tower\manifest.txt" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\mods\tower\*.lua) do copy /y "%%F" "%DST%\mods\tower\%%~nxF" >nul || goto :copyfail
rem Hide and seek (mods\prophunt): needs royale (temporary save); no consent item of its own
copy /y "mod\PBZ_MP\mods\prophunt\manifest.txt" "%DST%\mods\prophunt\manifest.txt" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\mods\prophunt\*.lua) do copy /y "%%F" "%DST%\mods\prophunt\%%~nxF" >nul || goto :copyfail
rem Lion duel (mods\lion): needs royale (temporary save); no consent item of its own
copy /y "mod\PBZ_MP\mods\lion\manifest.txt" "%DST%\mods\lion\manifest.txt" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\mods\lion\*.lua) do copy /y "%%F" "%DST%\mods\lion\%%~nxF" >nul || goto :copyfail


rem Auto chess (mods\chess): needs royale (temporary save) and tower (mob sync); no consent item of its own
copy /y "mod\PBZ_MP\mods\chess\manifest.txt" "%DST%\mods\chess\manifest.txt" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\mods\chess\*.lua) do copy /y "%%F" "%DST%\mods\chess\%%~nxF" >nul || goto :copyfail

rem Side-scroller (mods\side): needs royale (temporary save) and tower (mob sync); no consent item of its own
copy /y "mod\PBZ_MP\mods\side\manifest.txt" "%DST%\mods\side\manifest.txt" >nul || goto :copyfail
for %%F in (mod\PBZ_MP\mods\side\*.lua) do copy /y "%%F" "%DST%\mods\side\%%~nxF" >nul || goto :copyfail

rem Ranked mod (formerly ext\ranked)
copy /y "mod\PBZ_MP\mods\ranked\manifest.txt" "%DST%\mods\ranked\manifest.txt" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\ranked\init.lua" "%DST%\mods\ranked\init.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\ranked\client.lua" "%DST%\mods\ranked\client.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\ranked\PRIVACY.md" "%DST%\mods\ranked\PRIVACY.md" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\ranked\PRIVACY.en.md" "%DST%\mods\ranked\PRIVACY.en.md" >nul || goto :copyfail
copy /y "exts\ranked\lobby\out\lobby_ranked.dll" "%DST%\mods\ranked\lobby_ranked.dll" >nul || goto :dllfail
if exist "%DST%\ext\ranked" rmdir /s /q "%DST%\ext\ranked" >nul 2>&1
if exist "%DST%\ext\ranked" echo WARN: old ext\ranked could not be deleted (game running?); the ranked mod is refused while it exists

rem Challenge board (mods\challenge), only when this source tree has it
if not exist "mod\PBZ_MP\mods\challenge\manifest.txt" goto :nochallenge
if not exist "%DST%\mods\challenge" mkdir "%DST%\mods\challenge"
if not exist "%DST%\mods\challenge\manifest.txt" type nul > "%DST%\mods\challenge\on.txt"
copy /y "mod\PBZ_MP\mods\challenge\manifest.txt" "%DST%\mods\challenge\manifest.txt" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\challenge\init.lua" "%DST%\mods\challenge\init.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\challenge\pbz_challenge.lua" "%DST%\mods\challenge\pbz_challenge.lua" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\challenge\PRIVACY.md" "%DST%\mods\challenge\PRIVACY.md" >nul || goto :copyfail
copy /y "mod\PBZ_MP\mods\challenge\PRIVACY.en.md" "%DST%\mods\challenge\PRIVACY.en.md" >nul || goto :copyfail
copy /y "exts\challenge\lobby\out\lobby_challenge.dll" "%DST%\mods\challenge\lobby_challenge.dll" >nul || goto :dllfail
:nochallenge

rem PBZ_MP loads through enabled.txt (mods.txt is optional)
if not exist "%DST%\enabled.txt" findstr /b /c:"PBZ_MP : 1" "%MODS%\mods.txt" >nul 2>&1 || if not exist "%DST%\enabled.txt" echo WARN: neither enabled.txt nor "PBZ_MP : 1" in mods.txt, UE4SS may not load the mod
echo DEPLOY OK: %DST%
exit /b 0

:copyfail
echo ERROR: copying mod files failed
exit /b 2
:dllfail
exit /b 4
