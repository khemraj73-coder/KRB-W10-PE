@echo off
rem Started from Explorer menus and shortcuts. Usage: KrbLaunch.cmd ControlCenter
if /i "%~1"=="ControlCenter" start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0ControlCenter.ps1"
