# Run the release exe on the interactive desktop (call from an interactive scheduled
# task), and capture the app window with PrintWindow at each "VPLAB SHOT" log line.
param([string]$Dir)
$ErrorActionPreference = 'Continue'
$log = Join-Path $Dir 'log.txt'
$shots = Join-Path $Dir 'shots'
Remove-Item $log -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $shots | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  public static IntPtr Find(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
      var sb = new StringBuilder(256); GetClassName(h, sb, 256);
      if (p == pid && sb.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW") { found = h; return false; }
      return true; }, IntPtr.Zero);
    return found;
  }
}
'@
[W]::SetThreadDpiAwarenessContext([IntPtr](-4)) | Out-Null
$env:VPLAB_LOG = $log
$exe = Join-Path $Dir 'app\build\windows\x64\runner\Release\video_player_lab.exe'
$p = Start-Process -FilePath $exe -PassThru
$seen = 0
for ($i = 0; $i -lt 400; $i++) {
  Start-Sleep -Milliseconds 500
  if (-not (Test-Path $log)) { continue }
  $lines = @(Get-Content $log | Where-Object { $_ -like 'VPLAB SHOT *' })
  while ($seen -lt $lines.Count) {
    $name = ($lines[$seen] -split ' ')[-1]
    $seen++
    Start-Sleep -Milliseconds 500
    $h = [W]::Find([uint32]$p.Id)
    if ($h -eq [IntPtr]::Zero) { continue }
    [W]::ShowWindow($h, 9) | Out-Null   # SW_RESTORE: Flutter windows can start hidden or minimized
    Start-Sleep -Milliseconds 300
    $r = New-Object W+RECT
    [W]::GetWindowRect($h, [ref]$r) | Out-Null
    $bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $dc = $g.GetHdc()
    [W]::PrintWindow($h, $dc, 2) | Out-Null
    $g.ReleaseHdc($dc); $g.Dispose()
    $bmp.Save((Join-Path $shots "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
  }
  if (Select-String -Path $log -Pattern 'VPLAB DONE' -Quiet) { break }
  if ($p.HasExited) { Add-Content $log 'VPLAB app exited'; break }
}
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Add-Content $log 'VPLAB RUNNER_END'
