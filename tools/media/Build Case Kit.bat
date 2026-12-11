@echo off
rem Drag the chase export (folder or .gpx) onto this file.
call "%~dp0_run.bat" casekit --pick --open %*
