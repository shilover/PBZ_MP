@echo off
rem Build the challenge board plugin lobby_challenge.dll (NativeAOT, same setup as exts\ranked\lobby\build_ranked.bat) into out\ and copy it to mod\PBZ_MP\mods\challenge\.
rem Comments here stay ASCII: cmd parses rem lines before chcp takes effect and chokes on some UTF-8 sequences.
chcp 65001 >nul
pushd "%~dp0"
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;C:\Program Files (x86)\Microsoft Visual Studio\Installer;%PATH%"
if not exist "%PBZ_DOTNET%" set "PBZ_DOTNET=dotnet"
"%PBZ_DOTNET%" publish LobbyChallenge.csproj -c Release -nologo -v q -o out -p:IntermediateOutputPath=obj\ -p:OutputPath=bin\ || goto fail
del /q out\*.pdb 2>nul
if not exist "..\..\..\mod\PBZ_MP\mods\challenge" mkdir "..\..\..\mod\PBZ_MP\mods\challenge"
copy /y out\lobby_challenge.dll "..\..\..\mod\PBZ_MP\mods\challenge\lobby_challenge.dll" >nul || goto fail
popd
echo BUILD CHALLENGE OK
exit /b 0
:fail
popd
echo BUILD CHALLENGE FAILED
exit /b 1
