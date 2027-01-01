@echo off
setlocal
cd /d "%~dp0"
".venv\Scripts\python.exe" -B gamepad.py --dup %*
if errorlevel 1 pause
