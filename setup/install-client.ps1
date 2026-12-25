# Golden Remote - installs the client on an employee's computer. Run as administrator from the package made by the server installer.
$ErrorActionPreference='Stop'
if(-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){ throw 'Run this as administrator.' }
$to="$env:ProgramFiles\Golden Remote Client"; New-Item -Force -ItemType Directory $to | Out-Null
Get-ChildItem $PSScriptRoot -File | ? { $_.Extension -in '.exe','.dll','.txt' } | Copy-Item -Destination $to -Force
Import-Certificate "$PSScriptRoot\server.cer" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null   # lets this computer recognise the real server
$s=Get-Service Audiosrv -EA SilentlyContinue; if($s -and $s.StartType -eq 'Automatic' -and $s.Status -ne 'Running'){ Start-Service Audiosrv -EA SilentlyContinue }   # a stopped audio service delays the first connection by 2 minutes
$l=(New-Object -ComObject WScript.Shell).CreateShortcut("$env:PUBLIC\Desktop\Golden Remote.lnk"); $l.TargetPath="$to\GoldenRemote.exe"; $l.WorkingDirectory=$to; $l.Save()
Write-Host 'Golden Remote is ready. Open it from the desktop.'
