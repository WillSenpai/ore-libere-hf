# Prova dal vero di una modalita': avvia l'app, la muove, la mette a schermo
# intero, la chiude e controlla pixel e metriche.
param(
  [Parameter(Mandatory)] [string] $App,
  [Parameter(Mandatory)] [string] $Video,
  [Parameter(Mandatory)] [ValidateSet('texture', 'nativo')] [string] $Motore,
  [string] $Uscita = 'prove'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public struct RECT { public int L, T, R, B; }
public struct POINT { public int X, Y; }
public static class W {
  public delegate bool Cb(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(Cb c, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int a, bool r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public static IntPtr Trova(uint pid, string titolo) {
    IntPtr t = IntPtr.Zero;
    EnumWindows((h, l) => {
      uint p; GetWindowThreadProcessId(h, out p);
      var s = new StringBuilder(256); GetWindowText(h, s, 256);
      if (p == pid && s.ToString() == titolo) t = h;
      return true;
    }, IntPtr.Zero);
    return t;
  }
  public static string Area(IntPtr h) {
    RECT r; GetClientRect(h, out r);
    var p = new POINT(); ClientToScreen(h, ref p);
    return p.X + "," + p.Y + "," + r.R + "," + r.B;
  }
}
'@
[void][W]::SetProcessDPIAware()
New-Item -ItemType Directory -Force $Uscita | Out-Null
$Uscita = (Resolve-Path $Uscita).Path
$script:falliti = 0

function Esito([bool] $ok, [string] $testo) {
  if ($ok) { Write-Host "::notice title=$Motore::OK $testo" }
  else { $script:falliti++; Write-Host "::error title=$Motore::FALLITO $testo" }
}

function Foto([string] $nome) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $img = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($img)
  $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $g.Dispose()
  $img.Save("$Uscita\$Motore-$nome.png")
  # Miniatura nel log, leggibile anche senza scaricare gli artefatti.
  $mini = New-Object System.Drawing.Bitmap $img, 640, ([int](640 * $img.Height / $img.Width))
  $mem = New-Object System.IO.MemoryStream
  $mini.Save($mem, [System.Drawing.Imaging.ImageFormat]::Jpeg)
  Write-Host "MINIATURA $Motore-$nome $([Convert]::ToBase64String($mem.ToArray()))"
  $mini.Dispose()
  $img
}

# Il video di prova e' interamente verde: ogni altro colore e' di Flutter.
function Verdi($img, [string] $area, [double] $x0, [double] $y0, [double] $x1, [double] $y1) {
  $a = $area.Split(',') | ForEach-Object { [int]$_ }
  $si = 0; $tot = 0
  for ($i = 0; $i -lt 20; $i++) {
    for ($j = 0; $j -lt 20; $j++) {
      $x = [int]($a[0] + $a[2] * ($x0 + ($x1 - $x0) * $i / 20))
      $y = [int]($a[1] + $a[3] * ($y0 + ($y1 - $y0) * $j / 20))
      if ($x -lt 0 -or $y -lt 0 -or $x -ge $img.Width -or $y -ge $img.Height) { continue }
      $c = $img.GetPixel($x, $y); $tot++
      if ($c.G -gt 180 -and $c.R -lt 60 -and $c.B -lt 60) { $si++ }
    }
  }
  if ($tot) { $si / $tot } else { 0 }
}

# Conta i pixel quasi bianchi del testo nel pannello delle metriche.
function Testo($img, [string] $area) {
  $a = $area.Split(',') | ForEach-Object { [int]$_ }
  $n = 0
  for ($y = $a[1] + 20; $y -lt $a[1] + 160; $y += 3) {
    for ($x = $a[0] + 28; $x -lt $a[0] + 230; $x++) {
      if ($x -ge $img.Width -or $y -ge $img.Height) { continue }
      $c = $img.GetPixel($x, $y)
      if ([Math]::Min($c.R, [Math]::Min($c.G, $c.B)) -gt 170) { $n++ }
    }
  }
  $n
}

function Controlla([string] $momento) {
  $img = Foto $momento
  $area = [W]::Area($script:principale)
  $centro = Verdi $img $area 0.55 0.35 0.9 0.6
  $testo = Testo $img $area
  Esito ($centro -gt 0.95) "$momento`: video visibile (verde $([math]::Round($centro,2)))"
  Esito ($testo -gt 50) "$momento`: testo Flutter visibile ($testo pixel)"
  if ($Motore -eq 'nativo') {
    $o = [W]::Area($script:overlay)
    Esito ($o -eq $area) "$momento`: overlay allineato ($area / $o)"
  }
  $img.Dispose()
}

$rapporto = "$Uscita\$Motore.json"
# Le macchine di prova non hanno GPU: gpu-next va autorizzato a usare WARP.
$extra = if ($Motore -eq 'nativo') { '--mpv=gpu-context=d3d11', '--mpv=d3d11-warp=yes' } else { @() }
$p = Start-Process $App -PassThru -ArgumentList (@(
  "--motore=$Motore", "`"--rapporto=$rapporto`"", '--dopo=10', '--mpv=ao=null',
  "`"--mpv=log-file=$Uscita\$Motore-mpv.log`"", "`"$Video`""
) + $extra) -RedirectStandardError "$Uscita\$Motore.log"
$null = $p.Handle
Start-Sleep 13
try {
  $script:principale = [W]::Trova($p.Id, 'Studio')
  $script:overlay = [W]::Trova($p.Id, 'Studio overlay')
  Esito (-not $p.HasExited -and $script:principale -ne [IntPtr]::Zero) 'app avviata'
  # Il pannello delle metriche serve a verificare il testo sopra al video.
  [void][W]::SetForegroundWindow($script:principale)
  Start-Sleep 1
  [System.Windows.Forms.SendKeys]::SendWait('i')
  Start-Sleep 2
  Controlla 'avvio'

  [void][W]::MoveWindow($script:principale, 120, 60, 800, 560, $true)
  Start-Sleep 2
  Controlla 'spostata'

  # Il focus sulla finestra principale deve passare a Flutter.
  [void][W]::SetForegroundWindow($script:principale)
  Start-Sleep 1
  if ($Motore -eq 'nativo') {
    Esito ([W]::GetForegroundWindow() -eq $script:overlay) 'focus passato all''overlay'
  }
  $prima = [W]::Area($script:principale)
  [System.Windows.Forms.SendKeys]::SendWait('f')
  Start-Sleep 2
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $area = [W]::Area($script:principale)
  Esito ($area -eq "0,0,$($b.Width),$($b.Height)") "schermo intero ($area)"
  Controlla 'intero'
  [System.Windows.Forms.SendKeys]::SendWait('f')
  Start-Sleep 2
  $area = [W]::Area($script:principale)
  Esito ($area -eq $prima) "finestra ripristinata ($prima / $area)"
  Controlla 'ripristino'

  $m = Get-Content $rapporto -Raw | ConvertFrom-Json
  $atteso = if ($Motore -eq 'nativo') { 'gpu-next' } else { 'libmpv' }
  Esito ($m.'current-vo' -eq $atteso) ("vo {0}, contesto {1}, {2}, hwdec {3}, scartati {4}, hint {5}, raster p95 {6} ms" -f
    $m.'current-vo', $m.'current-gpu-context', $m.'mpv-version', $m.'hwdec-current',
    $m.'frame-drop-count', $m.'target-colorspace-hint', $m.'flutter-raster-p95-ms')

  [System.Windows.Forms.SendKeys]::SendWait('%{F4}')
  $chiusa = $p.WaitForExit(8000)
  Esito $chiusa 'Alt+F4 chiude l''app'
  if ($chiusa) { Esito ($p.ExitCode -eq 0) "codice di uscita $($p.ExitCode)" }
} finally {
  if (-not $p.HasExited) { $p.Kill() }
  Select-String -Path "$Uscita\$Motore-mpv.log" -Pattern 'vo/|cplayer|\]\[e\]|\]\[w\]' -ErrorAction SilentlyContinue |
    Select-Object -First 80 | ForEach-Object { "MPV $($_.Line)" }
  Get-Content $rapporto -ErrorAction SilentlyContinue
  Get-Content "$Uscita\$Motore.log" -Tail 20 -ErrorAction SilentlyContinue
}
if ($script:falliti) { exit 1 }
