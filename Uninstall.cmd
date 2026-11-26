@echo off
rem Removes Claude Account Switcher. Asks before deleting saved accounts.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0Install.ps1" -Uninstall
