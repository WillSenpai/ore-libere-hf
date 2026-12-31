# Compila il client WireGuard della TV e lo mette dove Gradle lo cerca. Serve
# Go; se manca se ne scarica uno in una cartella temporanea, senza installarlo.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$versione = '1.26.12'
$impronta = '9c7ccefaccc9865cc5493fb02f6eddc053d45acbc6e86f30ab6c400613d7fcf4'
$sorgente = Join-Path $PSScriptRoot '..\vpn'
$uscita = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\android\app\src\main')) 'jniLibs'

$go = (Get-Command go -ErrorAction SilentlyContinue).Source
if (-not $go) {
    $cartella = Join-Path ([IO.Path]::GetTempPath()) "studio-go-$versione"
    $go = "$cartella\go\bin\go.exe"
    if (-not (Test-Path $go)) {
        New-Item -ItemType Directory -Force $cartella | Out-Null
        $archivio = "$cartella\go.zip"
        Invoke-WebRequest "https://go.dev/dl/go$versione.windows-amd64.zip" -OutFile $archivio -UseBasicParsing
        $trovata = (Get-FileHash $archivio -Algorithm SHA256).Hash
        if ($trovata -ne $impronta) { throw "Go: impronta inattesa $trovata" }
        & "$env:SystemRoot\System32\tar.exe" -xf $archivio -C $cartella
        if ($LASTEXITCODE) { throw 'Go: archivio illeggibile' }
    }
    $env:GOROOT = "$cartella\go"
    $env:GOPATH = "$cartella\gopath"
}
$env:CGO_ENABLED = '0'
$env:GOOS = 'linux'
$env:GOARM = '7'
Push-Location $sorgente
try {
    foreach ($a in @(@('arm', 'armeabi-v7a'), @('arm64', 'arm64-v8a'))) {
        $env:GOARCH = $a[0]
        # go.sum fissa l'impronta di ogni dipendenza. Android vuole il nome di
        # una libreria anche per un programma.
        & $go build -mod=readonly -trimpath -buildvcs=false -ldflags '-s -w' -o "$uscita\$($a[1])\libstudio_vpn.so" .
        if ($LASTEXITCODE) { throw 'Il client della VPN non si compila.' }
    }
} finally { Pop-Location }
