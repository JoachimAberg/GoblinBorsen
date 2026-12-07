@echo off
rem Bygger dist\GoblinBorsen-<version>.zip.  "build.bat -Install" installerar aven i ..\GoblinBorsen.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" %*
if "%~1"=="" pause
