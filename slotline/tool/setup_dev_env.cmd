@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup_dev_env.ps1" %*
exit /b %ERRORLEVEL%
