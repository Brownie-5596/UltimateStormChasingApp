@echo off
rem Starts the engine with no window: only the icon by the clock. Right-click the icon to open the
rem status page or quit. "Stop Engine.bat" also stops it.
cd /d "%~dp0"
if not exist ".venv\Scripts\pythonw.exe" (
  echo Setup hasn't been run yet. Double-click setup.bat first.
  pause
  exit /b 1
)
start "" ".venv\Scripts\pythonw.exe" -m stormengine run --no-page
