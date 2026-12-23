@echo off
title KRB-W10-PE
echo Starting the KRB-W10-PE installer. Please wait...
wpeinit
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SystemDrive%\krb\installer\Start-KrbInstaller.ps1"
if "%errorlevel%"=="0" goto end
echo.
echo The KRB installer stopped with code %errorlevel%. Starting standard Windows Setup...
if exist "%SystemDrive%\setup.exe" "%SystemDrive%\setup.exe"
:end
