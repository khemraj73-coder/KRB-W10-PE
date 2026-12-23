@echo off
rem KRB-W10-PE command line. Usage: krb help
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0krb.ps1" %*
