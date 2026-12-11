@echo off
rem Drag videos or sound recordings onto this file. Or double-click it to choose.
call "%~dp0_run.bat" audio --pick --open %*
