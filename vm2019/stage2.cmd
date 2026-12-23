@echo off
cd /d C:\GR
timeout /t 45 /nobreak >nul
curl.exe -s --data-binary "stage2" http://10.0.2.2:8000/log
C:\pwsh\pwsh.exe -NoProfile -ExecutionPolicy Bypass -File C:\GR\src\prove.ps1 -Employees 15 > C:\GR\output.txt 2>&1
for %%f in (C:\GR\evidence\*.* C:\GR\output.txt) do curl.exe -s -T "%%f" "http://10.0.2.2:8000/%%~nxf"
curl.exe -s --data-binary "finished" http://10.0.2.2:8000/log
shutdown /s /t 5
