# Golden Remote - tests the finished product: installer, admin API, and the real client window worked like an employee does. Disposable test machine only.
param([int]$Employees=2,[string]$Setup="$PSScriptRoot\..\GoldenRemote-Setup")
$ErrorActionPreference='Continue'; $ROOT='C:\GR'; $PROBE="$ROOT\bin\Probe.exe"; $OUT="$PWD\evidence"; New-Item -Force -ItemType Directory $OUT | Out-Null; $script:res=@(); $NAME='golden.test'; [Console]::OutputEncoding=[Text.Encoding]::UTF8
function Ok($n,$c,$d=''){ $script:res+=[pscustomobject]@{name=$n;pass=[bool]$c;detail="$d"}; Write-Host ("{0} {1}  [{2}]" -f $(if($c){'PASS'}else{'FAIL'}),$n,$d); Tell "$(if($c){'PASS'}else{'FAIL'}) $n" }
function Tell($m){ if($env:GR_PROGRESS){ & curl.exe -s -m 5 --data-binary $m $env:GR_PROGRESS } }   # live progress to the machine that runs the test VM
function Wait($sec,[scriptblock]$cond){ $e=(Get-Date).AddSeconds($sec); while((Get-Date) -lt $e){ $r=& $cond; if($r){return $r}; Start-Sleep -m 300 } }
$load=@(1..15 | ? { $_ -le $Employees-2 } | % { 'load{0:00}' -f $_ }); $all=@('ahmed','sara')+$load; $pw=@{}
foreach($u in $all){ $pw[$u]='Gr1'+[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(8)).ToLower(); New-LocalUser "gr_$u" -Password (ConvertTo-SecureString $pw[$u] -AsPlainText -Force) | Out-Null; Add-LocalGroupMember 'Remote Desktop Users' "gr_$u" }
# test only: this one computer is both server and client
Add-Content "$env:windir\System32\drivers\etc\hosts" "`r`n127.0.0.1 $NAME"; ipconfig /flushdns | Out-Null; Set-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0 BackConnectionHostNames ([string[]]@($NAME)) -Type MultiString
Set-Service TermService -StartupType Manual
# --- install with the PowerShell that every Windows has
powershell -NoProfile -ExecutionPolicy Bypass -File "$Setup\install-server.ps1" -HostName $NAME *>&1 | Tee-Object "$OUT\install.txt" | Write-Host
$DATA="$env:ProgramData\GoldenRemote"; $CDIR="$env:ProgramFiles\Golden Remote\client"
powershell -NoProfile -ExecutionPolicy Bypass -File "$CDIR\install-client.ps1" *>&1 | Write-Host; Start-Service Audiosrv -EA 0; if((Get-Service Audiosrv).Status -ne 'Running'){ Set-Service Audiosrv -StartupType Manual }
$EXE="$env:ProgramFiles\Golden Remote Client\GoldenRemote.exe"; Ok 'installers finish; service runs by itself' ((Get-ScheduledTask 'Golden Remote Server').State -eq 'Running' -and (Test-Path $EXE)) (Get-ScheduledTask 'Golden Remote Server').State
$pub=(Get-Acl $DATA).Access.IdentityReference.Value -join ','; Ok 'server data is closed to employees' ($pub -notmatch 'Users|Everyone') $pub
# --- admin
$web=$null; $URL="https://${NAME}:8443"; $code=(Get-Content "$DATA\setup-code.txt").Trim(); $apw='Admin-'+[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(8))
function Adm($path,$body){ $h=@{'X-Golden'='1'}; if($null -eq $body){ Invoke-RestMethod "$URL/admin/api/$path" -WebSession $web -Headers $h -NoProxy }else{ Invoke-RestMethod "$URL/admin/api/$path" -Method Post -WebSession $web -Headers $h -NoProxy -ContentType 'application/json; charset=utf-8' -Body ($body | ConvertTo-Json -Depth 5) } }
$r=Invoke-WebRequest "$URL/admin/api/login" -Method Post -SessionVariable web -Headers @{'X-Golden'='1'} -NoProxy -ContentType application/json -Body (@{code=$code;password=$apw} | ConvertTo-Json); Ok 'admin panel opens with a trusted certificate' ($r.StatusCode -eq 200)
$null=Adm 'app' @{name='Onyx Pro (تجربة)';path="$env:ProgramFiles\Windows NT\Accessories\wordpad.exe";args='';maxPerUser=1;enabled=$true}; $null=Adm 'app' @{name='التقارير';path="$env:windir\System32\notepad.exe";args='';docs=$true;maxPerUser=2;enabled=$true}
$ids=(Adm 'state').apps.id; $null=Adm 'user' @{name='gr_ahmed';display='أحمد سالم';enabled=$true;apps=$ids;new=$true}; $null=Adm 'user' @{name='gr_sara';display='سارة علي';enabled=$true;apps=@($ids[0]);new=$true}; foreach($u in $load){ $null=Adm 'user' @{name="gr_$u";display=$u;enabled=$true;apps=@($ids[0]);new=$true} }
$flag="$ROOT\cut"; $relay=Start-Process $PROBE "relay 13390 3389 $flag" -PassThru -WindowStyle Hidden; $null=Adm 'settings' @{company='شركة التجربة';rdpHost=$NAME;rdpPort=13390}   # sessions go through a link that the test can cut
$t=Get-CimInstance -Namespace root/cimv2/TerminalServices Win32_TerminalServiceSetting; $multi=$t.TerminalServerMode -eq 1; Write-Host "TerminalServerMode=$($t.TerminalServerMode)  $((Get-CimInstance Win32_OperatingSystem).Caption)"
# --- helpers
function UI($c){ @(& $PROBE uia list $c.Id) }
function SignIn($u,$word=$pw[$u]){ $c=Start-Process $EXE -PassThru; $null=Wait 30 { (UI $c) -match 'Edit\|كلمة المرور' }; $null=& $PROBE uia set $c.Id 'الحساب' "gr_$u"; $null=& $PROBE uia set $c.Id 'كلمة المرور' $word; $null=& $PROBE uia press $c.Id 'دخول'; $c }
function Rail($c,$t='WordPad|Notepad'){ @(& $PROBE wins $c.Id | ? { $_ -match '\|RAIL_WINDOW\|' -and $_ -match $t }) }
function Procs($u,$n){ @(Get-CimInstance Win32_Process -Filter "Name='$n.exe'" | ? { (Invoke-CimMethod -InputObject $_ -MethodName GetOwner).User -eq "gr_$u" }) }
function Front($c,$t){ $q=@(Rail $c $t)[0] -split '\|'; & $PROBE front $q[0] $q[4]; $r=$q[2] -split ','; & $PROBE click ([int]$r[0]+[int]([int]$r[2]/2)) ([int]$r[1]+[int]([int]$r[3]*0.7)) }
# --- 1 sign in and open
$bad=SignIn ahmed 'wrong-password'; $m=Wait 20 { (UI $bad) -match 'غير صحيحة' }; Ok 'wrong password is explained in the client' $m "$m"; & $PROBE shot "$OUT\1-wrong.png"; $bad.Kill()
$a=SignIn ahmed; $b=Wait 30 { $x=(UI $a) -match 'Button\|فتح '; if($x){,$x} }; Ok 'client shows the permitted programs only' (@($b).Count -eq 2) "$b"; & $PROBE front $a.Id 'Golden Remote'; & $PROBE shot "$OUT\2-icons.png"
$t0=Get-Date; $null=& $PROBE uia press $a.Id 'Onyx Pro'; $w=Wait 150 { Rail $a 'WordPad' }; $sec=((Get-Date)-$t0).TotalSeconds; Start-Sleep 3; & $PROBE shot "$OUT\3-word.png"; & $PROBE wins $a.Id | Set-Content "$OUT\windows.txt"; UI $a | Set-Content "$OUT\client.txt"
$pr=@(Procs ahmed wordpad); Ok 'icon opens the document program on the server; only its window appears here' ($w -and $pr.Count -eq 1 -and $pr[0].SessionId -ne (Get-Process -Id $PID).SessionId) ("{0:0.0}s, session {1}: {2}" -f $sec,$pr.SessionId,"$w")
if($w){
Ok 'no server desktop is shown' (!(& $PROBE wins $a.Id | ? { $_ -notmatch 'RAIL_WINDOW' -and $_ -notmatch 'Golden Remote' } | ? { [int](($_ -split '\|')[2] -split ',')[0] -gt -2000 }))
Ok 'panel shows it as open' ((Adm 'state').running.user -contains 'gr_ahmed')
$null=& $PROBE uia press $a.Id 'Onyx Pro'; $m=Wait 12 { (UI $a) -match 'البرنامج مفتوح' }; Ok 'second click respects the limit of one copy' ($m -and @(Procs ahmed wordpad).Count -eq 1) "$m"
# --- 2 write, save through the Save dialog
Front $a 'WordPad'; & $PROBE uni 'فاتورة رقم 1001 test'; & $PROBE keys '^s'; $dl=Wait 20 { @(& $PROBE wins $a.Id | ? { $_ -match 'Save As' }) }; & $PROBE shot "$OUT\4-save-dialog.png"; & $PROBE uni 'golden1.rtf'; Start-Sleep 1; & $PROBE keys '{ENTER}'; $f=Wait 15 { Get-ChildItem 'C:\Users\gr_ahmed' -Recurse -Filter golden1.rtf -EA 0 | select -First 1 }
Ok 'employee writes and saves a document on the server' ($dl -and $f) "$($f.FullName) $($f.Length) bytes"; $txt=if($f){ Get-Content $f.FullName -Raw }; Ok 'Arabic text is in the saved document' ($txt -match "test" -and $txt -match "\\'[c-f][0-9a-f]") ($(if($txt){ $txt.Substring([Math]::Max(0,$txt.Length-90)).Replace("`r`n",' ') }))
$null=& $PROBE uia press $a.Id 'التقارير'; $w2=Wait 40 { Rail $a 'Notepad' }; $n=@(Procs ahmed notepad); Ok 'second program opens in the same session' ($w2 -and $n.Count -eq 1 -and $n[0].SessionId -eq $pr[0].SessionId) "session $($n.SessionId)"
Front $a 'Notepad'; & $PROBE uni 'unsaved work'; & $PROBE shot "$OUT\5-two-programs.png"
# --- 3 link drop
$before=(@(Procs ahmed wordpad)+@(Procs ahmed notepad)).ProcessId | sort; New-Item $flag -Force | Out-Null; $m=Wait 25 { (UI $a) -match 'انقطع الاتصال' }; & $PROBE shot "$OUT\6-offline.png"; Ok 'client tells the employee that the link dropped' $m "$m"; Start-Sleep 5; Remove-Item $flag; $t0=Get-Date
$m=Wait 90 { ((UI $a) -match '\|متصل\|') -and @(Rail $a).Count -eq 2 }; $sec=((Get-Date)-$t0).TotalSeconds; $after=(@(Procs ahmed wordpad)+@(Procs ahmed notepad)).ProcessId | sort; Ok 'link returns: same programs, same windows, nothing opened twice' ($m -and @($before).Count -eq 2 -and "$before" -eq "$after") ("{0:0.0}s, {1} -> {2}" -f $sec,"$before","$after"); & $PROBE shot "$OUT\7-back.png"
# --- 4 client dies, employee signs in again
$a.Kill(); Start-Sleep 3; $a=SignIn ahmed; $m=Wait 90 { @(Rail $a).Count -eq 2 }; $after=(@(Procs ahmed wordpad)+@(Procs ahmed notepad)).ProcessId | sort; Start-Sleep 2; & $PROBE shot "$OUT\8-signed-in-again.png"; Ok 'signing in again brings the open programs back without a click' ($m -and @($before).Count -eq 2 -and "$before" -eq "$after") "windows $(@(Rail $a).Count), $after"
Front $a 'Notepad'; & $PROBE keys '^s'; $null=Wait 15 { @(& $PROBE wins $a.Id | ? { $_ -match 'Save As' }) }; Start-Sleep 2; & $PROBE shot "$OUT\8b-save.png"; & $PROBE uni 'golden2.txt'; Start-Sleep 1; & $PROBE keys '{ENTER}'; $f=Wait 15 { Get-ChildItem 'C:\Users\gr_ahmed' -Recurse -Filter golden2.txt -EA 0 | select -First 1 }; Ok 'unsaved work survived both interruptions' ($f -and (Get-Content $f.FullName -Raw) -match 'unsaved work') $f.FullName
# --- 5 restart of the service, permission change, admin close
Get-Process golden-server | Stop-Process -Force; Start-Sleep 2; Start-ScheduledTask 'Golden Remote Server'; Start-Sleep 5; $web=$null; $r=Invoke-WebRequest "$URL/admin/api/login" -Method Post -SessionVariable web -Headers @{'X-Golden'='1'} -NoProxy -ContentType application/json -Body (@{password=$apw} | ConvertTo-Json)
$m=Wait 20 { @((Adm 'state').running).Count -eq 2 }; Ok 'service restart closes nothing and the list comes back' ($m -and @(Rail $a).Count -eq 2) @((Adm 'state').running).Count
$x=(Adm 'state').running | ? app -eq $ids[1]; $null=Adm 'close' @{id=$x.id}; $m=Wait 20 { !@(Procs ahmed notepad).Count }; Ok 'admin closes one program, the other stays' ($m -and @(Procs ahmed wordpad).Count -eq 1)
}
# --- 6 more employees
if($multi){ $c=@{ahmed=$a}; foreach($u in @('sara')+$load){ $t0=Get-Date; $c[$u]=SignIn $u; $null=Wait 30 { (UI $c[$u]) -match 'فتح ' }; $null=& $PROBE uia press $c[$u].Id 'Onyx Pro'; $w=Wait 90 { Rail $c[$u] 'WordPad' }; $line="  {0} window={1} {2:0}s" -f $u,[bool]$w,((Get-Date)-$t0).TotalSeconds; Write-Host $line; Tell $line }
  $good=0; $ss=@(); $wrong=@(); foreach($u in $c.Keys){ $q=@(Procs $u wordpad); $ss+=$q.SessionId; if(@(Rail $c[$u] 'WordPad').Count -eq 1 -and $q.Count -eq 1){ $good++ }else{ $wrong+=$u } }; & $PROBE shot "$OUT\9-team.png"; query session | Set-Content "$OUT\sessions-all.txt"
  Ok "$($c.Count) employees use the finished client at the same time" ($good -eq $c.Count -and @($ss | sort -Unique).Count -eq $c.Count) "ok=$good, sessions=$(@($ss | sort -Unique).Count) $wrong"; $s=$c.sara }
else { $sid=(Procs ahmed wordpad).SessionId; $a.Kill(); Start-Sleep 2; if($sid){ logoff $sid }; Start-Sleep 4; $s=SignIn sara; $null=Wait 30 { (UI $s) -match 'فتح ' } }
$b=@((UI $s) -match 'Button\|فتح '); Ok 'sara sees only her own program' ($b.Count -eq 1 -and "$b" -match 'Onyx') "$b"
Get-Content "$DATA\server.log" | select -Last 15 | Write-Host; Get-Content "$DATA\events.jsonl" | Set-Content "$OUT\events.jsonl"; $leak=$false; foreach($v in $pw.Values){ if((Get-ChildItem $DATA -File | sls -SimpleMatch $v -Quiet) -contains $true){ $leak=$true } }; Ok 'no password is written on the server' (!$leak)
Get-Process GoldenRemote,Probe -EA 0 | Stop-Process -Force; $script:res | ConvertTo-Json | Set-Content "$OUT\results.json"; $f=@($script:res | ? { !$_.pass }).Count; Write-Host "`n$($script:res.Count-$f)/$($script:res.Count) passed"; exit [int]($f -gt 0)
