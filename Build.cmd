@echo off
rem Builds dist\TUS Plugin Manager Setup.exe with Inno Setup 6 (winget install JRSoftware.InnoSetup).
setlocal
set "ISCC=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" set "ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" set "ISCC=%ProgramFiles%\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" (
    echo Inno Setup 6 was not found. Install it with: winget install JRSoftware.InnoSetup
    exit /b 1
)
"%ISCC%" /Q "%~dp0TusPluginManagerSetup.iss"
if errorlevel 1 exit /b 1
echo Built "%~dp0dist\TUS Plugin Manager Setup.exe"
