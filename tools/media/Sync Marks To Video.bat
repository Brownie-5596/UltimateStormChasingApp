@echo off
rem Drag the app's mark export AND the video clips (or their folder) onto this file together.
call "%~dp0_run.bat" marksync --pick --open %*
