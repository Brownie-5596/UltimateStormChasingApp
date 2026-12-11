@echo off
set "TARGET=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Storm chase engine.bat"
if exist "%TARGET%" del "%TARGET%"
echo Done. The engine won't start by itself any more.
pause
