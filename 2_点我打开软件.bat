@echo off
title [第2步] UnipusAI-Helper 自动学习助手
cd /d "%~dp0"

echo %~dp0 | findstr /I /C:"\AppData\Local\Temp\" /C:"\Rar$" /C:"\Temp1_" >nul
if not errorlevel 1 (
    echo.
    echo [错误] 你还没有解压缩！请先把压缩包右键点“全部解压缩”到桌面或 D 盘，再打开新文件夹双击我。
    echo.
    pause
    exit /b 1
)

set "PY_EXE="
if exist "%~dp0runtime\python\python.exe" set "PY_EXE=%~dp0runtime\python\python.exe"
if not defined PY_EXE if exist "%~dp0.venv\Scripts\python.exe" set "PY_EXE=%~dp0.venv\Scripts\python.exe"

if not defined PY_EXE (
    echo.
    echo ================================================================
    echo   看起来这是你第一次使用，还没有安装运行环境哦！
    echo ================================================================
    echo   按任意键后，我将自动帮你运行【1_点我一键安装环境.bat】...
    echo.
    pause
    call "%~dp01_点我一键安装环境.bat"
    if exist "%~dp0runtime\python\python.exe" set "PY_EXE=%~dp0runtime\python\python.exe"
    if not defined PY_EXE if exist "%~dp0.venv\Scripts\python.exe" set "PY_EXE=%~dp0.venv\Scripts\python.exe"
    if not defined PY_EXE exit /b 1
)

echo.
echo 正在启动 UnipusAI-Helper 桌面版，请稍等几秒（首次打开界面会稍慢一点）...
echo 提示：软件运行期间请不要关闭这个小黑框，最小化放到一边即可。
echo.
"%PY_EXE%" "%~dp0easy_setup\launcher.py" main %*
if errorlevel 1 (
    echo.
    echo [提示] 软件异常退出了。如果看不懂上面的报错，请双击【3_遇到问题点我体检.bat】，把结果发给朋友帮忙看看。
    echo.
    pause
)