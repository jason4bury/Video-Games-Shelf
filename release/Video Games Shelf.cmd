@echo off
rem Video Games Shelf - double-click to start it.
rem Each time, this makes (or refreshes) the Video Games Shelf shortcut in this folder and in the Start menu,
rem then starts Video Games Shelf from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Video Games Shelf without a console window.
rem The execution-policy bypass applies to Video Games Shelf's own run only; no Windows settings are changed.
rem If Video Games Shelf doesn't open, run   "Video Games Shelf.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Video-Games-Shelf.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-VideoGamesShelfShortcut.ps1" -Launch
if errorlevel 1 pause
