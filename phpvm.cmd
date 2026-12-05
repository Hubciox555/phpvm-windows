@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0phpvm-core.ps1" %*
exit /b %ERRORLEVEL%
