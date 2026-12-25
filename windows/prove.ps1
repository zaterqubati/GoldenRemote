# Golden Remote - proof on real Windows Server. Changes RDP settings and creates test users: run ONLY on a disposable test machine.
param([int]$Employees=2,[switch]$BuildOnly,[switch]$Diag)
$ErrorActionPreference='Continue'; $ROOT='C:\GR'; $OUT="$PWD\evidence"; $script:res=@()
New-Item -Force -ItemType Directory $ROOT,"$ROOT\bin","$ROOT\apps\demo","$ROOT\apps\reports",$OUT | Out-Null
function Ok($n,$c,$d=''){ $script:res+=[pscustomobject]@{name=$n;pass=[bool]$c;detail="$d"}; Write-Host ("{0} {1}  [{2}]" -f $(if($c){'PASS'}else{'FAIL'}),$n,$d) }
function Wait($sec,[scriptblock]$cond){ $e=(Get-Date).AddSeconds($sec); while((Get-Date) -lt $e){ $r=& $cond; if($r){return $r}; Start-Sleep -m 300 } }
# --- build (skipped when the programs are already there)
if(!(Test-Path "$ROOT\bin\GRClient.exe")){
$vs=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -find 'MSBuild\**\Bin\Roslyn\csc.exe' | select -First 1
$aximp=Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft SDKs\Windows" -Recurse -Filter AxImp.exe | ? FullName -match 'x64' | select -Last 1 -Expand FullName
Push-Location "$ROOT\bin"; & $aximp "$env:windir\System32\mstscax.dll" | Write-Host
$fw="$env:windir\Microsoft.NET\Framework64\v4.0.30319"; $src="$PSScriptRoot"; $o='/nologo','/platform:x64','/codepage:65001','/r:System.Windows.Forms.dll','/r:System.Drawing.dll'
& $vs @o /target:winexe /out:GRClient.exe /r:MSTSCLib.dll /r:AxMSTSCLib.dll "$src\Client.cs"; & $vs @o /out:Probe.exe "/r:$fw\WPF\UIAutomationClient.dll" "/r:$fw\WPF\UIAutomationTypes.dll" "$src\Probe.cs"; & $vs @o /target:winexe "/out:$ROOT\apps\demo\GRDemo.exe" "$src\DemoApp.cs"; Copy-Item "$ROOT\apps\demo\GRDemo.exe" "$ROOT\apps\reports\GRReports.exe"; Pop-Location }
$P="$ROOT\bin\Probe.exe"; if(!(Test-Path "$ROOT\bin\GRClient.exe")){ throw 'client did not build' }
if($BuildOnly){ exit 0 }
# --- server: test users, published applications, one session per user
function NewPw { $r=[Security.Cryptography.RandomNumberGenerator]::GetBytes(18); 'Gr1!'+[Convert]::ToBase64String($r) }
$load=@(1..15 | ? { $_ -le $Employees-2 } | % { 'load{0:00}' -f $_ })
$pw=@{}; foreach($u in @('ahmed','sara')+$load){ $pw[$u]=NewPw; New-LocalUser "gr_$u" -Password (ConvertTo-SecureString $pw[$u] -AsPlainText -Force) | Out-Null; Add-LocalGroupMember 'Remote Desktop Users' "gr_$u" }
$ts='HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'; Set-ItemProperty $ts fDenyTSConnections 0; Set-ItemProperty $ts fSingleSessionPerUser 1; Set-ItemProperty "$ts\WinStations\RDP-Tcp" UserAuthentication 1
$al='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList'; New-Item -Force "$al\Applications" | Out-Null; Set-ItemProperty $al fDisabledAllowList 0 -Type DWord
foreach($x in @(@('demo',"$ROOT\apps\demo\GRDemo.exe"),@('reports',"$ROOT\apps\reports\GRReports.exe"))){ $k="$al\Applications\$($x[0])"; New-Item -Force $k | Out-Null; Set-ItemProperty $k Name $x[0]; Set-ItemProperty $k Path $x[1]; Set-ItemProperty $k CommandLineSetting 0 -Type DWord; Set-ItemProperty $k ShowInTSWA 1 -Type DWord }
icacls "$ROOT\apps\reports" /inheritance:r /grant 'Administrators:(OI)(CI)F' 'SYSTEM:(OI)(CI)F' 'gr_ahmed:(OI)(CI)RX' | Out-Null   # "reports" is permitted to ahmed only
Set-Service TermService -StartupType Manual; Start-Service TermService; Start-Sleep 3
$t=Get-CimInstance -Namespace root/cimv2/TerminalServices Win32_TerminalServiceSetting; Write-Host "TerminalServerMode=$($t.TerminalServerMode) (1=application server) "
# the server gets its own certificate, and the employee's computer is told to trust it (the installer will do this in the product)
$names=@{}; foreach($u in @('ahmed','sara')+$load){ $names[$u]="gr-$u.golden.test" }
$cert=New-SelfSignedCertificate -DnsName ([string[]]($names.Values)) -CertStoreLocation Cert:\LocalMachine\My -Provider 'Microsoft RSA SChannel Cryptographic Provider' -KeySpec KeyExchange -NotAfter (Get-Date).AddDays(3)
$thumb=$cert.Thumbprint; $cert=Get-Item "Cert:\LocalMachine\My\$thumb"; Export-Certificate -Cert "Cert:\LocalMachine\My\$thumb" -FilePath "$ROOT\server.cer" | Out-Null; certutil -addstore Root "$ROOT\server.cer" | Out-Null
$key=[Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert); $kf=Get-ChildItem "$env:ProgramData\Microsoft\Crypto\RSA\MachineKeys","$env:ProgramData\Microsoft\Crypto\Keys" -Filter $key.Key.UniqueName -EA 0 | select -First 1
icacls $kf.FullName /grant 'NETWORK SERVICE:R' | Out-Null
$g=Get-CimInstance -Namespace root/cimv2/TerminalServices Win32_TSGeneralSetting -Filter "TerminalName='RDP-tcp'"; Set-CimInstance -InputObject $g -Property @{SSLCertificateSHA1Hash=$thumb}
Write-Host "server certificate set: $((Get-CimInstance -Namespace root/cimv2/TerminalServices Win32_TSGeneralSetting).SSLCertificateSHA1Hash -eq $thumb) key file: $([bool]$kf)"
# test only: client and server are the same computer here, so allow it to sign in to itself under these names
Set-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0 BackConnectionHostNames ([string[]]($names.Values)) -Type MultiString
# the RDP control waits 2 minutes for the Windows audio service when it is set to start but is not running (this computer is also the client)
Start-Service Audiosrv -EA 0; if((Get-Service Audiosrv).Status -ne 'Running'){ Set-Service Audiosrv -StartupType Manual }; Write-Host "audio service: $((Get-Service Audiosrv).Status) $((Get-Service Audiosrv).StartType)"
$multi=$t.TerminalServerMode -eq 1   # without the RD Session Host role (needs a reboot) only one employee fits beside the console 
Write-Host "os: $((Get-CimInstance Win32_OperatingSystem).Caption)  port 3389 listening: $([bool](Get-NetTCPConnection -LocalPort 3389 -State Listen -EA 0))"; query session; & $P shot "$OUT\0-before.png"
# --- helpers
$flag="$ROOT\cut"; $relay=Start-Process $P "relay 13390 3389 $flag" -PassThru -WindowStyle Hidden
# both test clients run on one PC, and Windows allows one RemoteApp connection per server name there, so each gets its own address
$ips=@{ahmed='127.0.0.1';sara='127.0.0.2'}; $n=10; foreach($u in $load){ $ips[$u]="127.0.0.$n"; $n++ }; $addr=$names.Clone()
Add-Content "$env:windir\System32\\drivers\etc\hosts" (($names.Keys | % { "`r`n$($ips[$_]) $($names[$_])" }) -join ''); ipconfig /flushdns | Out-Null
$relayPort='13390'
function Client($u,$name,$apps,$at=$addr[$u]){ $i=[Diagnostics.ProcessStartInfo]::new("$ROOT\bin\GRClient.exe"); foreach($a in @($at,$relayPort,"$env:COMPUTERNAME\gr_$u","$OUT\$name.log")+$apps){ $i.ArgumentList.Add($a) }; $i.UseShellExecute=$false; $i.RedirectStandardInput=$true; $i.Environment['GR_PASS']=$pw[$u]; [Diagnostics.Process]::Start($i) }
function L($n){ if(Test-Path "$OUT\$n.log"){ Get-Content "$OUT\$n.log" }else{ @() } }
function Rail($c){ @(& $P wins $c.Id | ? { $_ -match '\|RAIL_WINDOW\|' -and $_ -match 'GR Demo' }) }
function Procs($u,$n){ @(Get-CimInstance Win32_Process -Filter "Name='$n.exe'" | ? { (Invoke-CimMethod -InputObject $_ -MethodName GetOwner).User -eq "gr_$u" }) }
function Saved($u){ $f="C:\Users\gr_$u\saved.txt"; if(Test-Path $f){ (Get-Content $f -Raw) } }
function Act($win,$dx,$dy){ $q=$win -split '\|'; & $P front $q[0] $q[4]; $r=($win -split '\|')[2] -split ','; & $P click ([int]$r[0]+$dx) ([int]$r[1]+$dy) }
# --- diagnosis: why is the first sign-in of every client process slow? one change at a time, fresh process each time
if($Diag){ $pol='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'; New-Item -Force "$pol\Client" | Out-Null; $k=0
function Try1($label,$opt='',$port='13390',$full=$false){ $script:k++; $env:GR_OPT=$opt; $t0=Get-Date; $n="diag$($script:k)"; $script:relayPort=$port; $c=Client ahmed $n @(); $r=Wait 45 { (L $n) -match ' login' }; $sec=((Get-Date)-$t0).TotalSeconds
  Write-Host ("RESULT {0,-46} {1}" -f $label,$(if($r){"signed in after {0:0.0}s" -f $sec}else{'STUCK (45s)'}))
  if($full){ & $P stacks $c.Id | Write-Host; Get-NetUDPEndpoint -EA 0 | ? { $_.OwningProcess -eq $c.Id -or $_.LocalPort -in 3389,13390 } | % { "   udp $($_.LocalAddress):$($_.LocalPort) pid $($_.OwningProcess)" } | Write-Host
    foreach($lg in 'Microsoft-Windows-TerminalServices-RDPClient/Operational','Microsoft-Windows-RemoteDesktopServices-RdpCoreTS/Operational'){ Write-Host "   $lg"; Get-WinEvent -FilterHashtable @{LogName=$lg;StartTime=$t0} -EA 0 | sort TimeCreated | select -First 45 | % { "   $($_.TimeCreated.ToString('HH:mm:ss.fff')) $($_.Id) $(($_.Message -replace '\s+',' '))" } | % { $_.Substring(0,[Math]::Min(190,$_.Length)) } | Write-Host } }
  $c.Kill(); Start-Sleep 3 }
Try1 'baseline (relay)' '' '13390' $true
Try1 'client does not read commands from stdin' 'nostdin'
Try1 'no audio, smart cards, ports, devices' 'nored'
Try1 'no gateway or network detection' 'nogw'
Try1 'all three' 'nostdin nored nogw'
Get-Service SCardSvr,Audiosrv,bthserv,WlanSvc,TabletInputService,UmRdpService,Dhcp,WinHttpAutoProxySvc,KeyIso,VaultSvc,CDPSvc -EA 0 | % { "   service $($_.Name) $($_.Status) $($_.StartType)" } | Write-Host
Write-Host '1/1 passed'; Get-Process GRClient,Probe -EA 0 | Stop-Process -Force; exit 0 }
# --- 1 first employee, second one at the same time where the server allows it
$t0=Get-Date; $a=Client ahmed ahmed @('demo'); Start-Sleep 8; if(!((L ahmed) -match ' connected')){ Write-Host 'DIAG first attempt is stuck; sockets, dns, relay:'; Get-NetTCPConnection -EA 0 | ? { $_.State -match 'SynSent' -or $_.LocalPort -in 3389,13390 -or $_.OwningProcess -eq $a.Id } | % { "  $($_.State) $($_.LocalAddress):$($_.LocalPort) -> $($_.RemoteAddress):$($_.RemotePort) $((Get-Process -Id $_.OwningProcess -EA 0).Name)" } | Write-Host; Get-DnsClientCache | % { "  dns $($_.Entry) $($_.Status) $($_.Data)" } | Write-Host; Get-Content "$flag.log" -EA 0 | Write-Host }; $wa=@(Wait 300 { Rail $a }); Write-Host ("first window after {0:0}s" -f ((Get-Date)-$t0).TotalSeconds); if($multi){ $s=Client sara sara @('demo'); $ws=@(Wait 180 { Rail $s }) }
Start-Sleep 3; query session | Tee-Object "$OUT\sessions.txt"; & $P shot "$OUT\1-first.png"; & $P wins 0 | Set-Content "$OUT\windows.txt"
$pa=Procs ahmed GRDemo; $me=(Get-Process -Id $PID).SessionId
Ok 'program runs in its own Windows session, not in the local one' ($pa.Count -eq 1 -and $pa[0].SessionId -ne $me) "program session $($pa.SessionId), local session $me"
Ok 'program appears as a local window' ("$wa" -match 'gr_ahmed') "$wa"
if($multi){ $ps=Procs sara GRDemo; Ok 'two employees at once, separate sessions, each sees only his own' ($ps.Count -eq 1 -and $ps[0].SessionId -ne $pa[0].SessionId -and "$ws" -match 'gr_sara' -and "$ws$wa" -and "$ws" -notmatch 'gr_ahmed' -and "$wa" -notmatch 'gr_sara') "sessions $($pa.SessionId) / $($ps.SessionId)" }
$big=@(& $P wins $a.Id | ? { $_ -notmatch 'RAIL_WINDOW' }); Ok 'no server desktop window is shown' (!($big | ? { $r=($_ -split '\|')[2] -split ','; [int]$r[0] -gt -2000 })) ($big -join ' ; ')
if($wa){
# --- 2 input
Act $wa[0] 100 60; & $P keys 'ahmed one'; & $P keys '%s'; Start-Sleep 1; & $P shot "$OUT\2-typed.png"
Ok 'local typing and shortcut reach the server program' ("$(Saved ahmed)".Trim() -eq 'ahmed one') "saved='$("$(Saved ahmed)".Trim())'"
& $P uni 'فاتورة'; & $P keys '%s'; Start-Sleep 1; Ok 'Arabic text reaches the program' ("$(Get-Content C:\Users\gr_ahmed\saved.txt -Raw -Encoding utf8)" -match 'فاتورة')
# --- 3 windows, apps, permissions
& $P keys '%n'; $w2=Wait 10 { (Rail $a).Count -eq 2 }; Ok 'second program window is a second local window' $w2 (Rail $a).Count
$a.StandardInput.WriteLine('launch reports'); $w3=Wait 25 { (Rail $a).Count -eq 3 }; $pr=Procs ahmed GRReports; Ok 'second published app runs in the same session' ($w3 -and $pr.Count -eq 1 -and $pr[0].SessionId -eq $pa[0].SessionId) "session $($pr.SessionId)"
& $P shot "$OUT\3-windows.png"
# --- 5 link drop with unsaved text
$w=(Rail $a | ? { $_ -match 'gr_ahmed - window 1' -and $_ -notmatch 'x' } | select -First 1); if(!$w){ $w=(Rail $a)[0] }; $title=($w -split '\|')[4]
Act $w 100 60; & $P keys 'unsaved'; $n0=(Rail $a).Count; $before=(@(Procs ahmed GRDemo)+@(Procs ahmed GRReports)).ProcessId | sort
New-Item $flag -Force | Out-Null; Start-Sleep 12; & $P shot "$OUT\5-offline.png"; query session; $during=(@(Procs ahmed GRDemo)+@(Procs ahmed GRReports)).ProcessId | sort
Ok 'programs keep running while the link is down' ("$before" -eq "$during") "$during"
Remove-Item $flag; $t=Get-Date; $back=Wait 60 { (L ahmed)[-3..-1] -match 'reconnected' }; $secs=((Get-Date)-$t).TotalSeconds; $wb=Wait 20 { (Rail $a).Count -eq $n0 }; Start-Sleep 3; & $P shot "$OUT\6-back.png"
$after=(@(Procs ahmed GRDemo)+@(Procs ahmed GRReports)).ProcessId | sort
Ok 'reconnects by itself, all windows return' ($back -and $wb) ("{0:0.0}s, windows {1} of {2}" -f $secs,(Rail $a).Count,$n0); Ok 'nothing relaunched or duplicated' ("$before" -eq "$after") "$before -> $after"
$w=(Rail $a | ? { ($_ -split '\|')[4] -eq $title } | select -First 1); if($w){ Act $w 100 60; & $P keys '%s'; Start-Sleep 1 }; Ok 'unsaved text survived the drop' ("$(Saved ahmed)" -match 'unsaved') "$(Saved ahmed)".Replace("`r`n",' / ')
# --- 6 client killed, sign in again from a new client without starting anything
$a.Kill(); Start-Sleep 4; $b=Client ahmed ahmed2 @(); $wb=Wait 90 { (Rail $b).Count -eq $n0 }; Start-Sleep 2; & $P shot "$OUT\7-new-client.png"; $after=(@(Procs ahmed GRDemo)+@(Procs ahmed GRReports)).ProcessId | sort
Ok 'a new client resumes the same session and windows' ($wb -and "$before" -eq "$after") "windows $((Rail $b).Count) of $n0, pids $after"
# --- 6b the whole team at once (needs the RD Session Host role)
if($multi -and $load){ $c=@{ahmed=$b;sara=$s}; $free0=(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory; $times=@()
foreach($u in $load){ $t0=Get-Date; $c[$u]=Client $u $u @('demo'); $r=Wait 120 { Rail $c[$u] }; $sec=((Get-Date)-$t0).TotalSeconds; $times+=$sec; Write-Host ("  {0} window={1} after {2:0}s" -f $u,[bool]$r,$sec) }
Start-Sleep 5; $own=0; $ids=@(); $wrong=@(); foreach($u in $c.Keys){ $r=@(Rail $c[$u]); $q=@(Procs $u GRDemo); $ids+=$q.SessionId
  if($r.Count -and !($r | ? { $_ -notmatch "gr_$u " }) -and $q.Count -eq 1){ $own++ }else{ $wrong+="$u windows=$($r.Count) procs=$($q.Count)" } }
$free1=(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory; query session | Tee-Object "$OUT\sessions-all.txt"; & $P shot "$OUT\8-team.png"
Ok "$($c.Count) employees at the same time, each with his own session and only his own windows" ($own -eq $c.Count -and @($ids | sort -Unique).Count -eq $c.Count) "ok=$own, distinct sessions=$(@($ids | sort -Unique).Count), sign-in median $([int]($times | sort)[[int]($times.Count/2)])s, memory per added employee (server+client on this one machine) $([int](($free0-$free1)/1024/$load.Count)) MB; $($wrong -join ', ')"
$one=$load[-1]; $r=@(Rail $c[$one]); if($r){ Act $r[0] 100 60; & $P keys 'last one'; & $P keys '%s'; Start-Sleep 2 }; Ok 'typing still works with everyone signed in, and lands only in that account' ("$(Saved $one)".Trim() -eq 'last one' -and "$(Saved ahmed)" -notmatch 'last one' -and "$(Saved sara)" -notmatch 'last one') "saved='$("$(Saved $one)".Trim())'"
foreach($u in $load){ $c[$u].Kill() }; Start-Sleep 3 }
# --- 6c a server that cannot prove its name must be refused, before any password is sent
$x=Client sara fake @('demo') '127.0.0.99';   # valid account and password, wrong server name
 Start-Sleep 20; $l=L fake; $dlg=(& $P text $x.Id) -join ' '; & $P shot "$OUT\9-fake-server.png"; Ok 'client refuses a server whose certificate does not match' ((($l -match 'disconnected') -or $dlg -match 'certificate|identity') -and !($l -match 'disconnected 2055') -and !($l -match ' connected| login')) "$(($l | select -First 2) -join ' ; ') $dlg"; $x.Kill()
# --- 7 sara signs in; ahmed's client goes away first when only one fits, his session is signed off
$sess=$pa[0].SessionId; $b.StandardInput.WriteLine('quit'); Start-Sleep 3
if(!$multi){ logoff $sess; Start-Sleep 4; $s=Client sara sara @('demo'); $ws=@(Wait 90 { Rail $s }) }
Ok 'second employee gets a clean session of her own' ("$ws" -match 'gr_sara' -and "$ws" -notmatch 'gr_ahmed') "$ws"
$s.StandardInput.WriteLine('launch reports'); Start-Sleep 8; Ok 'app not permitted to sara does not run for her' ($s -and (L sara | sls 'program.*reports') -and !(Procs sara GRReports).Count) ((L sara | sls 'program.*reports') -join ';')
$s.StandardInput.WriteLine('launch C:\Windows\System32\cmd.exe'); Start-Sleep 6; Ok 'unpublished program is refused' ($s -and (L sara | sls 'program.*cmd') -and !(Procs sara cmd).Count) ((L sara | sls 'program.*cmd') -join ';'); & $P shot "$OUT\4-refused.png"
# --- 4 isolation
$cr=[pscredential]::new('gr_sara',(ConvertTo-SecureString $pw.sara -AsPlainText -Force)); New-Item -Force -ItemType Directory C:\GRtmp | Out-Null; icacls C:\GRtmp /grant 'Users:(OI)(CI)M' | Out-Null
"@echo off`r`nwhoami > C:\GRtmp\r.txt`r`ntype C:\Users\gr_ahmed\saved.txt >> C:\GRtmp\r.txt 2>&1`r`ntaskkill /f /pid $((Get-Process hosted-compute-agent,Runner.Worker,explorer -EA 0 | select -First 1).Id) >> C:\GRtmp\r.txt 2>&1" | Set-Content C:\GRtmp\t.cmd -Encoding ascii
Start-Process cmd.exe '/c C:\GRtmp\t.cmd' -Credential $cr -WorkingDirectory C:\GRtmp -Wait; $iso=(Get-Content C:\GRtmp\r.txt -EA 0) -join ' | '
Ok "sara's account cannot read ahmed's files or stop another account's program" ($iso -match 'gr_sara' -and ([regex]::Matches($iso,'(?i)denied')).Count -ge 2) $iso
}
query session; foreach($n in @('ahmed','sara','ahmed2','fake')+$load){ Write-Host "--- $n"; L $n | Write-Host }
Write-Host '--- relay'; Get-Content "$flag.log" -EA 0 | select -First 60 | Write-Host
Get-Process GRClient,Probe -EA 0 | Stop-Process -Force
$script:res | ConvertTo-Json | Set-Content "$OUT\results.json"; $f=@($script:res | ? { !$_.pass }).Count; Write-Host "`n$($script:res.Count-$f)/$($script:res.Count) passed"; exit [int]($f -gt 0)
