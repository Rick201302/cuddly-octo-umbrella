@echo off
chcp 936 >nul
setlocal EnableExtensions
rem ==========================================================================
rem  一键导出 Windows 可执行文件（单文件 exe，pck 内嵌）
rem  双击即可，全程不用按任何键：
rem    - 成功后 3 秒自动关窗口
rem    - 失败时把 Godot 输出写进「导出日志.txt」并自动打开
rem    - 游戏在运行时，倒计时 8 秒后自动结束进程继续（按 N 取消）
rem  旧 exe 会改名成「TacticalStrike_上一个版本.exe」，失败则原文件不动。
rem ==========================================================================

set "GODOT=D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
set "PRESET=Windows Desktop"
set "OUT=C:\Users\Laptop\Desktop\TacticalStrike\TacticalStrike.exe"

set "PROJ=%~dp0"
if "%PROJ:~-1%"=="\" set "PROJ=%PROJ:~0,-1%"
for %%I in ("%OUT%") do set "OUTDIR=%%~dpI"
for %%I in ("%OUT%") do set "OUTNAME=%%~nxI"
set "OLD=%OUTDIR%TacticalStrike_上一个版本.exe"
set "TMP=%OUTDIR%TacticalStrike_export_tmp.exe"
set "LOG=%OUTDIR%导出日志.txt"
set "RC=0"
rem 系统命令优先走 System32，避免 PATH 里其它同名工具抢先
set "PATH=%SystemRoot%\System32;%SystemRoot%;%PATH%"

if not exist "%GODOT%" goto no_godot
if not exist "%OUTDIR%" mkdir "%OUTDIR%" >nul 2>&1

rem ---- 游戏在运行就先结束它 ----
tasklist /fi "IMAGENAME eq %OUTNAME%" /nh 2>nul | find /i "%OUTNAME%" >nul
if errorlevel 1 goto not_running
echo 游戏正在运行，8 秒后自动结束它并继续导出。
echo 想先自己存盘请按 N 取消。
choice /c CN /n /t 8 /d C /m "继续导出"
if errorlevel 2 goto cancelled
taskkill /f /im "%OUTNAME%" >nul 2>&1
ping -n 2 127.0.0.1 >nul

:not_running
rem ---- 清掉以前失败留下的半截临时文件 ----
if exist "%TMP%" del /f /q "%TMP%" >nul 2>&1
for %%F in ("%OUTDIR%TacticalStrike_export_tmp*.tmp") do if exist "%%F" del /f /q "%%F" >nul 2>&1

echo [1/3] 正在导出: %PRESET%
echo       工程: %PROJ%
"%GODOT%" --headless --path "%PROJ%" --export-release "%PRESET%" "%TMP%" >"%LOG%" 2>&1
if errorlevel 1 goto fail
if not exist "%TMP%" goto fail
for %%A in ("%TMP%") do set "SIZE=%%~zA"
if "%SIZE%"=="0" goto fail

echo [2/3] 导出成功，替换旧文件
if not exist "%OUT%" goto replace
if exist "%OLD%" del /f /q "%OLD%" >nul 2>&1
move /y "%OUT%" "%OLD%" >nul
if errorlevel 1 goto fail

:replace
move /y "%TMP%" "%OUT%" >nul
if errorlevel 1 goto fail

echo [3/3] 完成
echo       文件: %OUT%
echo       大小: %SIZE% 字节
echo       旧版: %OLD%
echo.
echo 3 秒后自动关闭。
ping -n 4 127.0.0.1 >nul
goto end

:cancelled
echo 已取消，没有改动任何文件。
goto end

:no_godot
echo [错误] 找不到 Godot: %GODOT%
>"%LOG%" echo 找不到 Godot: %GODOT%
>>"%LOG%" echo 请修改 EXPORT.bat 开头的 GODOT 变量。
set "RC=1"
goto fail

:fail
echo.
echo [错误] 导出失败，旧 exe 未被改动。
if exist "%TMP%" del /f /q "%TMP%" >nul 2>&1
set "RC=1"
if exist "%LOG%" echo 详细原因见: %LOG%
if exist "%LOG%" start "" notepad "%LOG%"

:end
if /i "%EXPORT_NO_PAUSE%"=="1" exit /b %RC%
exit /b %RC%
