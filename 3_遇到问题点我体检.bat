@echo off
title [第3步] UnipusAI-Helper 一键体检排错工具
cd /d "%~dp0"

set "PY_EXE="
if exist "%~dp0runtime\python\python.exe" set "PY_EXE=%~dp0runtime\python\python.exe"
if not defined PY_EXE if exist "%~dp0.venv\Scripts\python.exe" set "PY_EXE=%~dp0.venv\Scripts\python.exe"

if not defined PY_EXE (
    echo.
    echo [体检结果] 你还没有完成第 1 步环境安装！
    echo 请先双击【1_点我一键安装环境.bat】等待安装成功后再试。
    echo.
    pause
    exit /b 1
)

echo.
echo 正在给软件做全面体检（不会显示你的密码和密钥），请稍候...
echo.
"%PY_EXE%" "%~dp0easy_setup\launcher.py" doctor
echo.
echo 体检结束！你也可以把文件夹里生成的【体检报告_可截图发给朋友.txt】直接发给朋友求助。
echo.
pause