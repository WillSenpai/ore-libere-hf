# Compila il core Rust per Android e lo mette dove Gradle lo cerca.
# Serve: rustup target add armv7-linux-androideabi aarch64-linux-android
#        cargo install cargo-ndk --locked
$ErrorActionPreference = 'Stop'
if (-not $env:ANDROID_NDK_HOME) {
    $env:ANDROID_NDK_HOME = Get-ChildItem "$env:LOCALAPPDATA\Android\Sdk\ndk" -Directory |
        Sort-Object { [version]$_.Name } | Select-Object -Last 1 -ExpandProperty FullName
}
$uscita = Join-Path $PSScriptRoot '..\android\app\src\main\jniLibs'
Push-Location (Join-Path $PSScriptRoot '..\..\core')
try {
    cargo ndk -t armeabi-v7a -t arm64-v8a -P 24 -o $uscita build --release --locked --lib --features torrent
    if ($LASTEXITCODE) { throw 'Il core non si compila.' }
} finally { Pop-Location }
