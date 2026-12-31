# Mette accanto a studio.exe il motore dei torrent (motore_torrent), con le
# versioni e le impronte di requisiti.txt. Serve Python 3.12 oppure uv.
param([Parameter(Mandatory)] [string] $Cartella)
$ErrorActionPreference = 'Stop'
$sorgenti = (Resolve-Path "$PSScriptRoot\..\..\motore_torrent").Path
$Cartella = (Resolve-Path $Cartella).Path

$temp = Join-Path ([IO.Path]::GetTempPath()) "studio-torrent-$PID"
New-Item -ItemType Directory $temp | Out-Null
try {
  $py = "$temp\ambiente\Scripts\python.exe"
  if (Get-Command uv -ErrorAction SilentlyContinue) {
    uv venv -q --python 3.12 "$temp\ambiente"
    if ($LASTEXITCODE) { throw 'torrent: Python 3.12 non trovato' }
    uv pip install -q --python $py --require-hashes --only-binary :all: -r "$sorgenti\requisiti.txt"
  } else {
    python -m venv "$temp\ambiente"
    if ($LASTEXITCODE) { throw 'torrent: Python non trovato' }
    & $py -m pip install -q --disable-pip-version-check --require-hashes --only-binary :all: -r "$sorgenti\requisiti.txt"
  }
  if ($LASTEXITCODE) { throw 'torrent: componenti non installati' }
  & $py -m PyInstaller --log-level ERROR --noconfirm --onefile --console --name studio-torrent `
    --exclude-module tkinter --distpath "$temp\fatto" --workpath "$temp\lavoro" --specpath $temp `
    "$sorgenti\studio_torrent.py"
  if ($LASTEXITCODE) { throw 'torrent: creazione non riuscita' }
  # Le prove girano sull'eseguibile: una fuga dalla VPN non deve essere pubblicata.
  $env:STUDIO_TORRENT = "$temp\fatto\studio-torrent.exe"
  Push-Location $sorgenti
  try {
    # unittest scrive su stderr anche quando va tutto bene.
    $ErrorActionPreference = 'Continue'
    & $py -B -W ignore -m unittest prova_motore
    $esito = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = 'Stop'
    Pop-Location
    $env:STUDIO_TORRENT = $null
  }
  if ($esito) { throw 'torrent: prove non superate' }
  Copy-Item "$temp\fatto\studio-torrent.exe" "$Cartella\studio-torrent.exe" -Force
  Copy-Item "$sorgenti\LICENZE.txt" "$Cartella\studio-torrent-LICENZE.txt" -Force
} finally {
  Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
}
