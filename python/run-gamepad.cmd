@echo off
setlocal
cd /d "%~dp0"
".venv\Scripts\python.exe" -B gamepad.py %*
if errorlevel 1 pause
