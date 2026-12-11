@echo off
rem Command-line use:  chasemedia.bat flashes "D:\Chase\clip.mp4"
rem Run  chasemedia.bat --help  for the list of tools.
setlocal
set "HERE=%~dp0"
if not exist "%HERE%.venv\Scripts\python.exe" (
  echo Setup hasn't been run yet. Double-click setup.bat first.
  exit /b 1
)
set "PYTHONPATH=%HERE:~0,-1%"
"%HERE%.venv\Scripts\python.exe" -m chasemedia %*
