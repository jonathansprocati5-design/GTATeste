@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "GAME=%~1"
if not defined GAME if defined VICTORY_GAME_DIR set "GAME=%VICTORY_GAME_DIR%"
if not defined GAME if exist "%~dp0..\game\game_scarlett_master.exe" set "GAME=%~dp0..\game\game_scarlett_master.exe"
if not defined GAME (
  echo Usage: Play-Xeon-RTX5060.cmd "D:\Path\To\game_scarlett_master.exe" [extra PowerShell args] 1>&2
  echo Or set VICTORY_GAME_DIR to your dump folder containing game_scarlett_master.exe. 1>&2
  exit /b 2
)
shift
set "SCRIPT=%~dp0scripts\play-xeon-rtx5060.ps1"
if not exist "%SCRIPT%" set "SCRIPT=%~dp0play-xeon-rtx5060.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -Exe "%GAME%" %1 %2 %3 %4 %5 %6 %7 %8 %9
exit /b %errorlevel%
