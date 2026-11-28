@echo off
chcp 65001 >nul
setlocal
rem 一键导出 Windows 可执行文件：单文件 exe（pck 内嵌），导出目标就是 export_presets.cfg 里的
rem export_path。双击即可；旧 exe 会被挪成「TacticalStrike_上一个版本.exe」，导出失败则原文件不动。

set "GODOT=D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
set "PRESET=Windows Desktop"
set "OUT=C:\Users\Laptop\Desktop\TacticalStrike\TacticalStrike.exe"

set "PROJ=%~dp0"
if "%PROJ:~-1%"=="\" set "PROJ=%PROJ:~0,-1%"
for %%I in ("%OUT%") do set "OUTDIR=%%~dpI"
for %%I in ("%OUT%") do set "OUTNAME=%%~nxI"
set "OLD=%OUTDIR%TacticalStrike_上一个版本.exe"
set "TMP=%OUTDIR%TacticalStrike_export_tmp.exe"
set "RC=0"

if not exist "%GODOT%" (
    echo [错误] 找不到 Godot: %GODOT%
    echo 请改这个 bat 开头的 GODOT 变量。
    set "RC=1"
    goto end
)

tasklist /fi "IMAGENAME eq %OUTNAME%" 2>nul | find /i "%OUTNAME%" >nul
if not errorlevel 1 (
    echo [错误] 游戏正在运行，先关掉 %OUTNAME% 再导出。
    set "RC=1"
    goto end
)

if not exist "%OUTDIR%" mkdir "%OUTDIR%"
if exist "%TMP%" del /f /q "%TMP%"

echo [1/3] 导出中：%PRESET%
"%GODOT%" --headless --path "%PROJ%" --export-release "%PRESET%" "%TMP%"
if errorlevel 1 goto fail
if not exist "%TMP%" goto fail
for %%A in ("%TMP%") do set "SIZE=%%~zA"
if "%SIZE%"=="0" goto fail

echo [2/3] 导出成功，替换旧文件
if exist "%OUT%" (
    if exist "%OLD%" del /f /q "%OLD%"
    move /y "%OUT%" "%OLD%" >nul
)
move /y "%TMP%" "%OUT%" >nul
if errorlevel 1 goto fail

echo [3/3] 完成
echo   文件：%OUT%
echo   大小：%SIZE% 字节
echo   旧版：%OLD%
echo.
echo 提示：导出的是当前工作树，包含未提交的改动。
goto end

:fail
echo.
echo [错误] 导出失败，旧 exe 未改动。
if exist "%TMP%" del /f /q "%TMP%"
set "RC=1"

:end
if /i "%EXPORT_NO_PAUSE%"=="1" exit /b %RC%
pause
exit /b %RC%