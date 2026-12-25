@echo off
cd /d C:\GR
set GR_PROGRESS=http://10.0.2.2:8000/log
timeout /t 90 /nobreak >nul
curl.exe -s --data-binary "stage2" http://10.0.2.2:8000/log
C:\pwsh\pwsh.exe -NoProfile -ExecutionPolicy Bypass -File C:\GR\src\prove.ps1 -Employees 15 > C:\GR\output.txt 2>&1
curl.exe -s --data-binary "test ended, sending evidence" http://10.0.2.2:8000/log
for %%f in (C:\GR\evidence\*.* C:\GR\output.txt) do curl.exe -s -T "%%f" "http://10.0.2.2:8000/%%~nxf"
curl.exe -s --data-binary "finished" http://10.0.2.2:8000/log
shutdown /s /t 5
