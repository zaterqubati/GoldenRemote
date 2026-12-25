# builds everything into .\GoldenRemote-Setup (needs Go and Visual Studio build tools)
$ErrorActionPreference='Stop'; $r=Split-Path $PSScriptRoot; $o="$r\GoldenRemote-Setup"; New-Item -Force -ItemType Directory "$o\client" | Out-Null
Push-Location "$r\server"; $env:CGO_ENABLED='0'; go build -trimpath -ldflags '-s -w' -o "$o\golden-server.exe" ./cmd/golden-server; if($LASTEXITCODE){ throw 'server' }
go build -trimpath -ldflags '-s -w -H windowsgui' -o "$o\golden-launcher.exe" ./cmd/golden-launcher; if($LASTEXITCODE){ throw 'launcher' }; Pop-Location
& "$r\client\build.ps1"; Copy-Item "$r\client\out\GoldenRemote.exe","$r\client\out\*.dll","$PSScriptRoot\install-client.*" "$o\client"; Copy-Item "$PSScriptRoot\install-server.ps1" $o; Get-ChildItem $o -Recurse -File | % { "{0,10} {1}" -f $_.Length,$_.FullName.Substring($o.Length+1) }
