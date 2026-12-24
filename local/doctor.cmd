@echo off
rem Local health check. Double-click or run from a terminal:
rem   local\doctor.cmd            full check
rem   local\doctor.cmd -Quick     skip the A9 spec test
setlocal
cd /d "%~dp0.."
set "PSEXE=powershell"
where pwsh >nul 2>nul && set "PSEXE=pwsh"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0doctor.ps1" %*
set "RC=%ERRORLEVEL%"
if not defined DSH_NO_PAUSE pause
exit /b %RC%
