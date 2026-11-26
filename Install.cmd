@echo off
rem Installs Claude Account Switcher for the current user. No admin rights needed.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0Install.ps1"
