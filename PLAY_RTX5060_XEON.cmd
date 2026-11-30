@echo off
rem Tuned GTA VI launcher for RTX 5060 8 GB + 32 GB RAM + Xeon E5-2680 v4 (14c/28t, PCIe 3.0 x8).
rem   PLAY_RTX5060_XEON.cmd          menu
rem   PLAY_RTX5060_XEON.cmd 1..4     start that mode directly
rem   PLAY_RTX5060_XEON.cmd check    only show paths and hardware readiness
setlocal
set "PS1=%~dp0scripts\play-rtx5060-xeon.ps1"
set "PSH=powershell"
where pwsh >nul 2>nul && set "PSH=pwsh"
if not exist "%PS1%" (
  echo Not found: %PS1%
  pause
  exit /b 1
)
if /i not "%~1"=="check" goto :menu
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Check
set "RC=%errorlevel%"
pause
exit /b %RC%
:menu
set "PICK=%~1"
if not "%PICK%"=="" goto :run

echo ================================================================
echo   GTA VI - Preset RTX 5060 8 GB + 32 GB RAM + Xeon E5-2680 v4
echo ================================================================
echo   1. Series X 1440p + DLSS Performance + Frame Gen 2x  (recommended)
echo   2. Series S 1080p + DLSS Quality     + Frame Gen 2x  (max FPS / lowest VRAM)
echo   3. Series S 1080p + DLSS Quality     + MFG 3x        (smoothness on 8 GB VRAM)
echo   4. Series X 1440p + DLSS Performance,  no Frame Gen  (lowest latency / max texture room)
echo   Q. Quit
echo.
choice /c 1234Q /n /m "Choose 1-4 or Q: "
if errorlevel 5 goto :end
if errorlevel 4 (set "PICK=4") else if errorlevel 3 (set "PICK=3") else if errorlevel 2 (set "PICK=2") else (set "PICK=1")

:run
echo.
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Mode %PICK%

:end
echo.
pause
