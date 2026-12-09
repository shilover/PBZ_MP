@echo off
rem 4net 0.5: build the local AI plugin pbz_localai.dll (NativeAOT) into out\ and copy it to mod\PBZ_MP\games\pbz\
rem (deploy.bat and packaging take it from there). docs/FORNET_GENERIC_DLL.md. ASCII only.
rem Needs .NET 8 SDK (PBZ_DOTNET / FORNET_DOTNET, as deploy.bat sets it, or dotnet on PATH) plus MSVC build tools for the NativeAOT link.
chcp 65001 >nul
pushd "%~dp0"
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;C:\Program Files (x86)\Microsoft Visual Studio\Installer;%PATH%"
if not defined PBZ_DOTNET if defined FORNET_DOTNET set "PBZ_DOTNET=%FORNET_DOTNET%"
if not defined PBZ_DOTNET set "PBZ_DOTNET=dotnet"
if not exist "%PBZ_DOTNET%" set "PBZ_DOTNET=dotnet"
set "VER=0.0.0"
for /f "tokens=1,* delims==" %%A in ('findstr /b "app_version=" "..\games\pbz\manifest.txt"') do set "VER=%%B"
"%PBZ_DOTNET%" publish PbzLocalAi.csproj -c Release -nologo -v q -o out -p:IntermediateOutputPath=obj\ -p:OutputPath=bin\ -p:Version=%VER% || goto fail
del /q out\*.pdb 2>nul
copy /y out\pbz_localai.dll "..\games\pbz\pbz_localai.dll" >nul || goto fail
popd
echo BUILD LOCALAI OK
exit /b 0
:fail
popd
echo BUILD LOCALAI FAILED
exit /b 1
