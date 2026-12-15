@echo off
rem 用法: run_check.bat <场景名> <日志名>
cd /d "%~dp0.."
"D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe" --headless --path . res://dev/%1.tscn > dev\%2.log 2>&1
echo EXIT=%ERRORLEVEL% >> dev\%2.log
