# Crea, una volta sola, la firma dell'app: sta fuori dal repository.
# Va conservata: con un'altra firma gli aggiornamenti non si installano.
$ErrorActionPreference = 'Stop'
$cartella = Join-Path $env:USERPROFILE '.studio-tv'
$file = Join-Path $cartella 'firma.jks'
if (Test-Path $file) { 'La firma esiste gia.'; exit 0 }
$keytool = (Get-Command keytool -ErrorAction SilentlyContinue).Source
if (-not $keytool) { $keytool = Get-ChildItem "$env:ProgramFiles\Java\*\bin\keytool.exe" | Select-Object -Last 1 -ExpandProperty FullName }
New-Item -ItemType Directory -Force $cartella | Out-Null
$byte = New-Object byte[] 24
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($byte)
$env:STUDIO_FIRMA = -join ($byte | ForEach-Object { $_.ToString('x2') })
& $keytool -genkeypair -keystore $file -alias studio -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Studio TV' -storepass:env STUDIO_FIRMA -keypass:env STUDIO_FIRMA
if ($LASTEXITCODE) { throw 'Firma non creata.' }
[IO.File]::WriteAllText((Join-Path $cartella 'firma.properties'), "password=$env:STUDIO_FIRMA`n")
'Firma creata.'
