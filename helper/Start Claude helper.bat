@echo off
rem Starts the card stand's local Claude helper. Keep the window open while testing.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0claude-helper.ps1"
if errorlevel 1 pause
