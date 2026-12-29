@echo off
chcp 65001 >nul
setlocal
title SlotLine Flutter Hot Reload
echo ==================================================
echo   SlotLine (轻刻) Flutter 极速保存自动热重载
echo   原生层未变动时自动跳过 Gradle/重装，数秒直连
echo   默认保持模拟器置顶（-NoPin 关闭 / -Rebuild 强制重装）
echo   单键: r=热重载  R=热重启  d=断开保留App  q=退出
echo ==================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0slotline\tool\dev.ps1" run %*
echo.
echo [提示] 热重载会话已结束（退出码: %ERRORLEVEL%）。
pause
endlocal
