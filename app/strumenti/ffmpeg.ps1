# Mette accanto a studio.exe FFmpeg, che adatta i video allo schermo della TV
# (versione di gyan.dev, licenza GPL v3).
param([Parameter(Mandatory)] [string] $Cartella)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$versione = '9.0.2'
$impronta = '60f467265b1e312373dbcd92200c2618a74850f98d3d078e94296bb3fa2047ba'
$nome = "ffmpeg-$versione-essentials_build"

$temp = Join-Path ([IO.Path]::GetTempPath()) "studio-ffmpeg-$PID"
New-Item -ItemType Directory $temp | Out-Null
try {
  $archivio = "$temp\ffmpeg.zip"
  Invoke-WebRequest "https://github.com/GyanD/codexffmpeg/releases/download/$versione/$nome.zip" -OutFile $archivio -UseBasicParsing
  $trovata = (Get-FileHash $archivio -Algorithm SHA256).Hash
  if ($trovata -ne $impronta) { throw "ffmpeg: impronta inattesa $trovata" }
  & "$env:SystemRoot\System32\tar.exe" -xf $archivio -C $temp "$nome/bin/ffmpeg.exe" "$nome/LICENSE" "$nome/README.txt"
  if ($LASTEXITCODE) { throw 'ffmpeg: archivio illeggibile' }
  Copy-Item "$temp\$nome\bin\ffmpeg.exe" "$Cartella\studio-ffmpeg.exe" -Force
  Copy-Item "$temp\$nome\LICENSE" "$Cartella\studio-ffmpeg-LICENZA.txt" -Force
  # Dice dove si trovano i sorgenti, come chiede la licenza.
  Copy-Item "$temp\$nome\README.txt" "$Cartella\studio-ffmpeg-LEGGIMI.txt" -Force
} finally {
  Remove-Item $temp -Recurse -Force
}
