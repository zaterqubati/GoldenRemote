# Golden Remote - server installer. Run in PowerShell as administrator on Windows Server 2016 or newer:
#   .\install-server.ps1 -HostName golden.company.com [-InstallRole]
# -HostName is the exact name (or address) that employees will connect to. Run again to update; settings and permissions are kept.
param([Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9.\-]{1,253}$')][string]$HostName,[int]$Port=8443,[switch]$InstallRole)
$ErrorActionPreference='Stop'
function Step($m){ Write-Host "- $m" }
if(-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){ throw 'Run this in PowerShell as administrator.' }
$app="$env:ProgramFiles\Golden Remote"; $data="$env:ProgramData\GoldenRemote"; $task='Golden Remote Server'; $restart=$false
foreach($f in 'golden-server.exe','golden-launcher.exe'){ if(!(Test-Path "$PSScriptRoot\$f")){ throw "$f is missing next to this script." } }

# 1. several employees at once need the RD Session Host role
if((Get-CimInstance Win32_OperatingSystem).ProductType -ne 1){
  if((Get-WindowsFeature RDS-RD-Server).InstallState -ne 'Installed'){
    if($InstallRole){ Step 'installing the RD Session Host role'; $r=Install-WindowsFeature RDS-RD-Server; if(!$r.Success){ throw 'The RD Session Host role was not installed.' }; $restart=$true }
    else { Write-Warning 'The RD Session Host role is not installed: only 2 sessions are possible. Run again with -InstallRole (needs a restart, and RDS CALs after 120 days).' } } }

# 2. files. Data is readable by administrators and the system only
Step 'copying files'
if(Get-ScheduledTask -TaskName $task -EA SilentlyContinue){ Stop-ScheduledTask -TaskName $task; Get-Process golden-server -EA SilentlyContinue | Stop-Process -Force; Start-Sleep 1 }
New-Item -Force -ItemType Directory $app,$data | Out-Null
icacls $data /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
Copy-Item "$PSScriptRoot\golden-server.exe" $app -Force
if(Test-Path "$app\golden-launcher.exe"){ Get-ChildItem "$app\golden-launcher.old*" | Remove-Item -EA SilentlyContinue; Rename-Item "$app\golden-launcher.exe" "golden-launcher.old$(Get-Random)" }  # may be in use by open programs
Copy-Item "$PSScriptRoot\golden-launcher.exe" $app -Force

# 3. one certificate for the sign-in service and for Windows sessions
Step 'server certificate'
if((Test-Path "$data\server.crt") -and ([Security.Cryptography.X509Certificates.X509Certificate2]::new("$data\server.crt")).Subject -ne "CN=$HostName"){ $t=Get-Date -Format yyyyMMddHHmmss; Rename-Item "$data\server.crt" "server.crt.$t"; Rename-Item "$data\server.key" "server.key.$t"; Write-Warning 'The server name changed: install the new client package on the employees'' computers.' }
$p=Start-Process "$app\golden-server.exe" "-data `"$data`" -host $HostName -init" -Wait -PassThru -WindowStyle Hidden; if($p.ExitCode){ throw 'golden-server could not create its data.' }
$cer=[Security.Cryptography.X509Certificates.X509Certificate2]::new("$data\server.crt")
if(!(Test-Path "Cert:\LocalMachine\My\$($cer.Thumbprint)")){
  $x=[guid]::NewGuid().ToString('N'); $o=certutil -f -p "$x,$x" -mergepfx "$data\server.crt" "$data\server.pfx" 2>&1; if(!(Test-Path "$data\server.pfx")){ throw "certificate: $o" }
  Import-PfxCertificate "$data\server.pfx" Cert:\LocalMachine\My -Password (ConvertTo-SecureString $x -AsPlainText -Force) | Out-Null; Remove-Item "$data\server.pfx" -Force }
$c=Get-Item "Cert:\LocalMachine\My\$($cer.Thumbprint)"; $k=[Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($c)
$n=if($k -is [Security.Cryptography.RSACng]){ $k.Key.UniqueName }else{ $k.CspKeyContainerInfo.UniqueKeyContainerName }
$f=Get-ChildItem "$env:ProgramData\Microsoft\Crypto\Keys","$env:ProgramData\Microsoft\Crypto\RSA\MachineKeys" -Filter $n -EA SilentlyContinue | select -First 1; if(!$f){ throw 'The private key file was not found.' }
icacls $f.FullName /grant '*S-1-5-20:R' | Out-Null   # the Remote Desktop service runs as Network Service

# 4. Windows remote sessions: strict sign-in, one session per employee, and golden-launcher as the only published program
Step 'Windows remote sessions'
$ts='HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'; Set-ItemProperty $ts fDenyTSConnections 0; Set-ItemProperty $ts fSingleSessionPerUser 1; Set-ItemProperty "$ts\WinStations\RDP-Tcp" UserAuthentication 1; Set-ItemProperty "$ts\WinStations\RDP-Tcp" SecurityLayer 2
$al='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList'; if(!(Test-Path "$al\Applications\golden")){ New-Item -Force "$al\Applications\golden" | Out-Null }
Set-ItemProperty $al fDisabledAllowList 0 -Type DWord; $g="$al\Applications\golden"; Set-ItemProperty $g Name 'Golden Remote'; Set-ItemProperty $g Path "$app\golden-launcher.exe"; Set-ItemProperty $g CommandLineSetting 1 -Type DWord; Set-ItemProperty $g ShowInTSWA 0 -Type DWord
Set-Service TermService -StartupType Automatic; if((Get-Service TermService).Status -ne 'Running'){ Start-Service TermService }
$w=Get-CimInstance -Namespace root/cimv2/TerminalServices Win32_TSGeneralSetting -Filter "TerminalName='RDP-tcp'"; Set-CimInstance -InputObject $w -Property @{SSLCertificateSHA1Hash=$cer.Thumbprint}

# 5. firewall and automatic start
Step 'firewall and automatic start'
Get-NetFirewallRule -Name 'GoldenRemote-*' -EA SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -Name GoldenRemote-Web -DisplayName 'Golden Remote' -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow | Out-Null
$rdp=(Get-ItemProperty "$ts\WinStations\RDP-Tcp").PortNumber; New-NetFirewallRule -Name GoldenRemote-Sessions -DisplayName 'Golden Remote sessions' -Direction Inbound -Protocol TCP -LocalPort $rdp -Action Allow | Out-Null
$a=New-ScheduledTaskAction -Execute "$app\golden-server.exe" -Argument "-data `"$data`" -host $HostName -listen :$Port -log `"$data\server.log`"" -WorkingDirectory $app
$s=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -Force -TaskName $task -Action $a -Trigger (New-ScheduledTaskTrigger -AtStartup) -Settings $s -Principal (New-ScheduledTaskPrincipal -UserId S-1-5-18 -RunLevel Highest) | Out-Null
Start-ScheduledTask -TaskName $task
$up=$false; foreach($i in 1..40){ Start-Sleep -Milliseconds 500; $t=New-Object Net.Sockets.TcpClient; try{ $t.Connect('127.0.0.1',$Port); $up=$true }catch{}finally{ $t.Close() }; if($up){ break } }; if(!$up){ throw "The service did not start. See $data\server.log" }

# 6. package for the employees' computers: it already knows this server and its certificate
if(Test-Path "$PSScriptRoot\client"){ Step 'client package'; New-Item -Force -ItemType Directory "$app\client" | Out-Null; Copy-Item "$PSScriptRoot\client\*" "$app\client" -Recurse -Force; Copy-Item "$data\server.crt" "$app\client\server.cer" -Force; Set-Content "$app\client\server.txt" $(if($Port -eq 8443){ $HostName }else{ "${HostName}:$Port" }) -Encoding ascii }
Write-Host "`nGolden Remote is running."; Write-Host "Admin panel (local network only): https://${HostName}:$Port/admin/"
if(Test-Path "$data\setup-code.txt"){ Write-Host "First admin sign-in code: see $data\setup-code.txt" }
Write-Host "Client package for employees: $app\client"; if($restart){ Write-Warning 'Restart the server now to finish the RD Session Host role.' }
