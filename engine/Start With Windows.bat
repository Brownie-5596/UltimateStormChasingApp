@echo off
rem Makes the engine start quietly every time you log in to Windows (a small file in your Startup folder).
rem No administrator rights needed. Run "Don't Start With Windows.bat" to undo.
setlocal
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "TARGET=%STARTUP%\Storm chase engine.bat"
(
  echo @echo off
  echo cd /d "%~dp0"
  echo start "" ".venv\Scripts\pythonw.exe" -m stormengine run --no-page
) > "%TARGET%"
if errorlevel 1 (
  echo Couldn't write to your Startup folder.
  pause
  exit /b 1
)
echo Done. The engine will start by itself (icon by the clock) each time you log in.
echo If you move this folder, run this file again.
pause
