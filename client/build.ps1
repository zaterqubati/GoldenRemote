# builds GoldenRemote.exe on a Windows machine with Visual Studio build tools
$ErrorActionPreference='Stop'; New-Item -Force -ItemType Directory "$PSScriptRoot\out" | Out-Null; Push-Location "$PSScriptRoot\out"
$csc=& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -find 'MSBuild\**\Bin\Roslyn\csc.exe' | select -First 1
$ax=Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft SDKs\Windows" -Recurse -Filter AxImp.exe | ? FullName -match 'x64' | select -Last 1 -Expand FullName
& $ax "$env:windir\System32\mstscax.dll"; & $csc /nologo /target:winexe /platform:x64 /codepage:65001 /out:GoldenRemote.exe /r:MSTSCLib.dll /r:AxMSTSCLib.dll /r:System.Web.Extensions.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.ServiceProcess.dll "$PSScriptRoot\GoldenRemote.cs"
if($LASTEXITCODE){ throw 'client did not build' }; Pop-Location
