@echo off
cd /d "%~dp0.."
"D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe" --headless --path . res://dev/smoke.tscn > dev\career_smoke_base.log 2>&1
echo EXIT=%ERRORLEVEL% >> dev\career_smoke_base.log
