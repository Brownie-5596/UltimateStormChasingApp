@echo off
rem One-time setup for the storm chase engine. Safe to run again any time (it also updates packages).
setlocal
cd /d "%~dp0"
echo.
echo === Storm chase engine: setup ===
echo.

set "PY="
where py >nul 2>nul
if not errorlevel 1 set "PY=py -3"
if not defined PY (
  where python >nul 2>nul
  if not errorlevel 1 set "PY=python"
)
if not defined PY goto :nopython

%PY% -c "import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)"
if errorlevel 1 goto :oldpython

if not exist ".venv\Scripts\python.exe" (
  echo Making a private Python environment in .venv ...
  %PY% -m venv .venv
  if errorlevel 1 goto :failed
)
echo Installing Python packages (a few minutes the first time) ...
".venv\Scripts\python.exe" -m pip install --upgrade pip >nul
".venv\Scripts\python.exe" -m pip install -r requirements.txt
if errorlevel 1 goto :failed

echo.
echo Installing the backup browser (used only if Google Chrome isn't installed) ...
".venv\Scripts\python.exe" -m playwright install chromium
if errorlevel 1 echo (That didn't work. It's fine if Google Chrome is installed.)

echo.
".venv\Scripts\python.exe" -m stormengine init
if errorlevel 1 goto :failed

echo.
echo Checking settings and connections ...
".venv\Scripts\python.exe" -m stormengine check

echo.
".venv\Scripts\python.exe" -m stormengine phone-setup
echo.
echo Setup finished. Next: README.md, "Step 4" (log in to X and Facebook).
pause
exit /b 0

:nopython
echo Python is not installed.
echo Install it by opening a Command Prompt and typing:   winget install -e --id Python.Python.3.12
echo (or download it from python.org and tick "Add python.exe to PATH").
echo Then close this window and double-click setup.bat again.
pause
exit /b 1

:oldpython
echo Your Python is older than 3.11. Install a newer one:   winget install -e --id Python.Python.3.12
pause
exit /b 1

:failed
echo.
echo Setup failed. Scroll up for the error.
pause
exit /b 1
