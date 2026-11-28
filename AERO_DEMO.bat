@echo off
chcp 65001 >nul
rem 真实气动演示：addons/aircraft 插件驱动的物理直升机（WASD 周期变距 / 空格 总距 / QE 尾桨）
set GODOT=D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe
if not exist "%GODOT%" (
  echo 找不到 Godot：%GODOT%
  pause
  exit /b 1
)
start "" "%GODOT%" --path "%~dp0." res://dev/aero_demo.tscn
