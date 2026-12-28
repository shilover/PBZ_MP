@echo off
rem Build the challenge board plugin lobby_challenge.dll (plain C, MSVC) into out\ and copy it to mod\PBZ_MP\mods\challenge\.
rem Needs VS Build Tools with the Windows SDK (found with vswhere, or VSBUILDTOOLS = its folder).
rem Until 0.36.08 this was C# / NativeAOT; almost all of that DLL was the .NET runtime and BitDefender-based engines flagged it.
rem /Brepro: the same source gives the same bytes. Comments here stay ASCII.
setlocal
pushd "%~dp0"
if not exist out mkdir out
if not exist obj mkdir obj
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;C:\Program Files (x86)\Microsoft Visual Studio\Installer;%PATH%"
set "VSBT=%VSBUILDTOOLS%"
if "%VSBT%"=="" for /f "usebackq delims=" %%I in (`vswhere.exe -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2^>nul`) do set "VSBT=%%I"
if not exist "%VSBT%\VC\Auxiliary\Build\vcvars64.bat" (echo vcvars64.bat not found, set VSBUILDTOOLS to the VS Build Tools folder & goto fail)
call "%VSBT%\VC\Auxiliary\Build\vcvars64.bat" >nul 2>&1
where cl >nul 2>&1 || (echo MSVC cl.exe not available after vcvars64.bat & goto fail)
del /q out\lobby_challenge.dll 2>nul
rc /nologo /fo obj\lobby_challenge.res lobby_challenge.rc || goto fail
cl /nologo /c /O2 /MT /W4 /utf-8 /GS /guard:cf /Brepro challenge_plugin.c /Foobj\challenge_plugin.obj || goto fail
link /nologo /DLL /Brepro /OUT:out\lobby_challenge.dll /IMPLIB:obj\lobby_challenge.lib obj\challenge_plugin.obj obj\lobby_challenge.res bcrypt.lib /DYNAMICBASE /NXCOMPAT /HIGHENTROPYVA /GUARD:CF /OPT:REF /OPT:ICF || goto fail
if not exist "..\..\..\mod\PBZ_MP\mods\challenge" mkdir "..\..\..\mod\PBZ_MP\mods\challenge"
copy /y out\lobby_challenge.dll "..\..\..\mod\PBZ_MP\mods\challenge\lobby_challenge.dll" >nul || goto fail
popd
echo BUILD CHALLENGE OK
exit /b 0
:fail
popd
echo BUILD CHALLENGE FAILED
exit /b 1
