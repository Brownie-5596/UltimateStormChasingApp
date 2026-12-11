@echo off
rem One-time setup for the chase media tools. Safe to run again any time.
setlocal
cd /d "%~dp0"
echo.
echo === Chase media tools: setup ===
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
echo Installing Python packages ...
".venv\Scripts\python.exe" -m pip install --upgrade pip >nul
".venv\Scripts\python.exe" -m pip install -r requirements.txt
if errorlevel 1 goto :failed

if not exist settings.toml (
  copy settings.example.toml settings.toml >nul
  echo Made settings.toml. Edit it to set camera clock offsets and your time zone.
)

echo.
echo Checking for ffmpeg and exiftool ...
".venv\Scripts\python.exe" -m chasemedia check
if not errorlevel 1 goto :done

where winget >nul 2>nul
if errorlevel 1 goto :manual
echo.
choice /m "Install the missing programs (ffmpeg, exiftool) with winget now"
if errorlevel 2 goto :manual
where ffmpeg >nul 2>nul || winget install -e --id Gyan.FFmpeg --accept-source-agreements --accept-package-agreements
where exiftool >nul 2>nul || winget install -e --id OliverBetz.ExifTool --accept-source-agreements --accept-package-agreements
echo.
echo Done installing. CLOSE this window, then double-click setup.bat once more to check everything.
pause
exit /b 0

:manual
echo.
echo See README.md, "Step 3", for how to install ffmpeg and exiftool by hand.
pause
exit /b 1

:done
echo.
echo Setup finished. Drag videos or photos onto the .bat files in this folder.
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
