@echo off
rem Drag the photos (or their folder) AND the .gpx track onto this file together.
call "%~dp0_run.bat" geotag --pick --open %*
