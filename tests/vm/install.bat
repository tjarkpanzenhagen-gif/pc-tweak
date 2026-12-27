@echo off
rem Runs once at the end of the unattended Windows setup, as administrator.
powershell -NoProfile -ExecutionPolicy Bypass -File C:\OEM\harness.ps1
