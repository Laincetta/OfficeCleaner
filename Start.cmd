@echo off
setlocal
set "OFFICE_CLEANER_SCRIPT=%~dp0OfficeCleaner.ps1"
powershell.exe -NoProfile -STA -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:OFFICE_CLEANER_SCRIPT)))"
if errorlevel 1 pause
