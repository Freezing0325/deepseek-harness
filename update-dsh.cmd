@echo off
rem One-command dsh updater. Double-click, or run from an EXTERNAL terminal:
rem   update-dsh.cmd
rem   update-dsh.cmd -Check
rem   update-dsh.cmd -Channel next
rem   update-dsh.cmd -AllowIncompatiblePlugins
setlocal
cd /d "%~dp0"
set "PSEXE=powershell"
where pwsh >nul 2>nul && set "PSEXE=pwsh"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0local\update-dsh.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo.
  echo Update failed ^(exit code %RC%^). See the messages above and "%USERPROFILE%\.dsh\update-last.log".
  if not defined DSH_NO_PAUSE pause
)
exit /b %RC%
