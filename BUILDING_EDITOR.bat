@echo off
set "GODOT=D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
set "PROJ=%~dp0"
if "%PROJ:~-1%"=="\" set "PROJ=%PROJ:~0,-1%"
if not exist "%GODOT%" (
    echo Godot not found: %GODOT%
    pause
    exit /b 1
)
start "" "%GODOT%" --path "%PROJ%" res://dev/building_editor.tscn
