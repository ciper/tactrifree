@echo off
rem Uninstall TactriFree: starts TactriFree-Setup.ps1 -Uninstall in 64-bit PowerShell as Administrator (Windows asks for permission).
rem Every step is noted in %TEMP%\tactrifree-setup.log; the setup itself continues that log.
set "LOG=%TEMP%\tactrifree-setup.log"
>>"%LOG%" echo %date% %time% ==== Uninstall TactriFree.cmd started in "%~dp0"
if not exist "%~dp0TactriFree-Setup.ps1" goto nosetup
>>"%LOG%" echo %date% %time% TactriFree-Setup.ps1 found
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
>>"%LOG%" echo %date% %time% asking for administrator permission
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -Verb RunAs -FilePath '%PS%' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"%~dp0TactriFree-Setup.ps1\" -Uninstall'"
if errorlevel 1 goto noadmin
>>"%LOG%" echo %date% %time% administrator uninstall window started
exit /b 0

:nosetup
>>"%LOG%" echo %date% %time% TactriFree-Setup.ps1 NOT found next to "Uninstall TactriFree.cmd" - zip not extracted?
echo.
echo TactriFree-Setup.ps1 is not next to "Uninstall TactriFree.cmd".
echo Extract the whole zip first (right-click the zip, Extract All), or
echo uninstall from Settings, Apps, TactriFree.
echo.
pause
exit /b 1

:noadmin
>>"%LOG%" echo %date% %time% administrator permission declined or PowerShell could not start the uninstall
echo.
echo The uninstall could not start as Administrator (permission declined?).
echo Log: %LOG%
echo.
pause
exit /b 1
