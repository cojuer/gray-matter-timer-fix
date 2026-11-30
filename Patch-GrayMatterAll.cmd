@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Patch-GrayMatter.ps1" -Timer -Inventory -Journal %*
set "patchExitCode=%ERRORLEVEL%"
echo.
pause
exit /b %patchExitCode%
