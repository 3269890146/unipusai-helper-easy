@echo off
title [第1步] UnipusAI-Helper 一键安装环境
cd /d "%~dp0"
echo.
echo ================================================================
echo   UnipusAI-Helper 桌面版（v3.9.23）—— 傻瓜一键环境安装器
echo ================================================================
echo   提示：安装过程大概需要 3~8 分钟，请保持联网、不要关闭窗口。
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0easy_setup\install_env.ps1"
if errorlevel 1 (
    echo.
    echo [安装未完成] 请仔细看上面的红色提示；修复后重新双击本文件即可继续。
    echo.
    pause
    exit /b 1
)

echo.
pause