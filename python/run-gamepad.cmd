@echo off
setlocal
cd /d "%~dp0"
set "UV_PROJECT_ENVIRONMENT=.venv-win"
uv run --frozen python -B gamepad.py --dup %*
if errorlevel 1 pause