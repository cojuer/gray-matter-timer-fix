@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Patch-GrayMatterInventory.ps1" %*
set "patchExitCode=%ERRORLEVEL%"
echo.
pause
exit /b %patchExitCode%
