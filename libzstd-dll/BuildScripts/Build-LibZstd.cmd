@echo off
rem Runs Build-LibZstd.ps1 without changing the PowerShell execution policy. Same parameters.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build-LibZstd.ps1" %*

pause

exit /b %ERRORLEVEL%
