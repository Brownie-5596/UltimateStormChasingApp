@echo off
rem Drag videos (or a folder of videos) onto this file. Or double-click it to choose.
call "%~dp0_run.bat" flashes --pick --open %*
