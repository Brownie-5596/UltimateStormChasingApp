@echo off
rem Runs one engine command and waits so you can read the result.
rem Used by the other .bat files; you don't need to open this one.
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  echo Setup hasn't been run yet. Double-click setup.bat first.
  pause
  exit /b 1
)
".venv\Scripts\python.exe" -m stormengine %*
set "CODE=%errorlevel%"
echo.
pause
exit /b %CODE%
