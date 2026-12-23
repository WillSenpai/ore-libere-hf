# Mette accanto a studio.exe il client WireGuard (wireproxy, licenza ISC).
param([Parameter(Mandatory)] [string] $Cartella)
$ErrorActionPreference = 'Stop'
$versione = 'v1.1.3'
$impronta = 'bce041ea9fe0f8a3351301dcbe29cdf6a523bb25cf9c62f17ebb5699a8051d0f'
$base = 'https://github.com/pufferffish/wireproxy'

$temp = Join-Path ([IO.Path]::GetTempPath()) "studio-vpn-$PID"
New-Item -ItemType Directory $temp | Out-Null
try {
  $archivio = "$temp\wireproxy.tar.gz"
  Invoke-WebRequest "$base/releases/download/$versione/wireproxy_windows_amd64.tar.gz" -OutFile $archivio -UseBasicParsing
  $trovata = (Get-FileHash $archivio -Algorithm SHA256).Hash
  if ($trovata -ne $impronta) { throw "wireproxy: impronta inattesa $trovata" }
  & "$env:SystemRoot\System32\tar.exe" -xzf $archivio -C $temp
  if ($LASTEXITCODE) { throw 'wireproxy: archivio illeggibile' }
  Copy-Item "$temp\wireproxy.exe" "$Cartella\studio-vpn.exe" -Force
  Invoke-WebRequest "https://raw.githubusercontent.com/pufferffish/wireproxy/$versione/LICENSE" -OutFile "$Cartella\studio-vpn-LICENZA.txt" -UseBasicParsing
} finally {
  Remove-Item $temp -Recurse -Force
}
