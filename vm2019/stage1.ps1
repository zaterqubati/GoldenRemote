# first logon: copy the test, install the official RD Session Host role, reboot into stage 2
$H='http://10.0.2.2:8000'; function Say($m){ & curl.exe -s -m 10 --data-binary "$m" "$H/log" }
Say "stage1 on $((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)"
New-Item -Force -ItemType Directory C:\GR,C:\pwsh | Out-Null; Copy-Item "$PSScriptRoot\GR\*" C:\GR -Recurse -Force; Get-ChildItem C:\GR -Recurse -File | % { $_.IsReadOnly=$false }
Expand-Archive "$PSScriptRoot\pwsh.zip" C:\pwsh -Force
New-Item -Force HKLM:\SYSTEM\CurrentControlSet\Control\Network\NewNetworkWindowOff | Out-Null
New-Item -Force HKLM:\SOFTWARE\Microsoft\ServerManager | Out-Null; Set-ItemProperty HKLM:\SOFTWARE\Microsoft\ServerManager DoNotOpenServerManagerAtLogon 1 -Type DWord
Get-ScheduledTask -TaskName ServerManager -EA 0 | Disable-ScheduledTask | Out-Null; powercfg /change monitor-timeout-ac 0
$f=Install-WindowsFeature RDS-RD-Server; Say "RDS role success=$($f.Success) restart=$($f.RestartNeeded)"
Set-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce GRStage2 'cmd /c start /min C:\GR\stage2.cmd'
Say 'rebooting'; shutdown /r /t 3
