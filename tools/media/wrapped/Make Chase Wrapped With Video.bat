@echo off
rem Drag the chase export (.json), your photos and up to two of your own videos onto this file.
setlocal
set "HERE=%~dp0"
set "PY=%HERE%..\.venv\Scripts\python.exe"
if not exist "%PY%" (
  echo Setup hasn't been run yet. Go up one folder, to "media", and double-click setup.bat first.
  pause
  exit /b 1
)
"%PY%" -c "import pillow_heif" 2>nul
if errorlevel 1 (
  echo Getting ready for iPhone photos, one time only...
  "%PY%" -m pip install -q -r "%HERE%requirements.txt"
  if errorlevel 1 echo That didn't work, so iPhone HEIC photos will be skipped this time.
)
set "PYTHONPATH=%HERE%.."
"%PY%" -m wrapped --video --pick --open %*
set "CODE=%errorlevel%"
echo.
pause
exit /b %CODE%
