@echo off
rem Double-click me. Installs or updates everything Operation Long Haul needs.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
