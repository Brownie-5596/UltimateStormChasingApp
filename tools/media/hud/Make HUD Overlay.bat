@echo off
rem Drag the chase export (.json) and your video clips onto this file.
setlocal
set "HERE=%~dp0"
set "PY=%HERE%..\.venv\Scripts\python.exe"
if not exist "%PY%" (
  echo Setup hasn't been run yet. Go up one folder, to "media", and double-click setup.bat first.
  pause
  exit /b 1
)
set "PYTHONPATH=%HERE%.."
"%PY%" -m hud --pick --open %*
set "CODE=%errorlevel%"
echo.
pause
exit /b %CODE%
