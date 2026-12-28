# Installa Studio come farebbe un utente, lo avvia, prova un token sbagliato
# e lo disinstalla.
param([Parameter(Mandatory)] [string] $Installer)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type 'using System; using System.Runtime.InteropServices; public static class F { [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); }'

function Esito([bool] $ok, [string] $testo) {
  if ($ok) { Write-Host "::notice title=installer::OK $testo" }
  else { Write-Host "::error title=installer::FALLITO $testo"; $script:falliti = 1 }
}
function Foto([string] $nome) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $img = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($img)
  $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $mini = New-Object System.Drawing.Bitmap $img, 800, ([int](800 * $img.Height / $img.Width))
  $mem = New-Object System.IO.MemoryStream
  $mini.Save($mem, [System.Drawing.Imaging.ImageFormat]::Jpeg)
  Write-Host "MINIATURA installer-$nome $([Convert]::ToBase64String($mem.ToArray()))"
}

$script:falliti = 0
$cartella = "$env:LOCALAPPDATA\Programs\Studio"
$p = Start-Process (Resolve-Path $Installer) '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -PassThru -Wait
Esito ($p.ExitCode -eq 0 -and (Test-Path "$cartella\studio.exe")) "installazione, codice $($p.ExitCode)"
foreach ($f in 'studio_core.dll', 'libmpv-2.dll', 'vcruntime140.dll', 'msvcp140.dll', 'studio-vpn.exe', 'studio-ffmpeg.exe') {
  Esito (Test-Path "$cartella\$f") "presente $f"
}
Esito (Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Studio.lnk") 'voce nel menu Start'

$app = Start-Process "$cartella\studio.exe" -PassThru -RedirectStandardError studio.log
$null = $app.Handle
Start-Sleep 8
$app.Refresh()
Esito (-not $app.HasExited -and $app.MainWindowTitle -eq 'Studio') "avvio, finestra '$($app.MainWindowTitle)'"
Foto 'avvio'
[void][F]::SetForegroundWindow($app.MainWindowHandle)
Start-Sleep 1
[System.Windows.Forms.SendKeys]::SendWait('sbagliato{ENTER}')
Start-Sleep 6
Foto 'token'
$token = cmdkey /list | Select-String 'Studio'
Esito (-not $token) "un token rifiutato non viene conservato $token"
[System.Windows.Forms.SendKeys]::SendWait('%{F4}')
$chiusa = $app.WaitForExit(8000)
Esito ($chiusa -and $app.ExitCode -eq 0) 'chiusura'
if (-not $chiusa) { $app.Kill() }
Get-Content studio.log -Tail 20 -ErrorAction SilentlyContinue

$p = Start-Process "$cartella\unins000.exe" '/VERYSILENT /SUPPRESSMSGBOXES' -PassThru -Wait
Start-Sleep 3
Esito (-not (Test-Path "$cartella\studio.exe")) 'disinstallazione'
exit $script:falliti
