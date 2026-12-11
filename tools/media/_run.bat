@echo off
rem Runs one chase media tool and waits so you can read the result.
rem Used by the other .bat files; you don't need to open this one.
setlocal
set "HERE=%~dp0"
if not exist "%HERE%.venv\Scripts\python.exe" (
  echo Setup hasn't been run yet. Double-click setup.bat first.
  pause
  exit /b 1
)
set "PYTHONPATH=%HERE:~0,-1%"
"%HERE%.venv\Scripts\python.exe" -m chasemedia %*
set "CODE=%errorlevel%"
echo.
pause
exit /b %CODE%
