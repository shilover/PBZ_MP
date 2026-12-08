@echo off
rem F4c-3: build the ranked plugin lobby_ranked.dll (NativeAOT; docs/EXTENSIONS.md 4.3) into out\ and copy it to mod\PBZ_MP\mods\ranked\ (deploy.bat and packaging take it from there; L3 docs/FORNET_LAYERS.md: ranked is a game mode mod now).
rem Comments here stay ASCII: cmd parses rem lines before chcp takes effect and chokes on some UTF-8 sequences.
chcp 65001 >nul
pushd "%~dp0"
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;C:\Program Files (x86)\Microsoft Visual Studio\Installer;%PATH%"
if not exist "%PBZ_DOTNET%" set "PBZ_DOTNET=dotnet"
"%PBZ_DOTNET%" publish LobbyRanked.csproj -c Release -nologo -v q -o out -p:IntermediateOutputPath=obj\ -p:OutputPath=bin\ || goto fail
del /q out\*.pdb 2>nul
if not exist "..\..\..\mod\PBZ_MP\mods\ranked" mkdir "..\..\..\mod\PBZ_MP\mods\ranked"
copy /y out\lobby_ranked.dll "..\..\..\mod\PBZ_MP\mods\ranked\lobby_ranked.dll" >nul || goto fail
popd
echo BUILD RANKED OK
exit /b 0
:fail
popd
echo BUILD RANKED FAILED
exit /b 1
