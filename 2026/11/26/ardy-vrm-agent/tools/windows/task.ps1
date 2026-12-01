# Runs build.cmd or run.cmd as an interactive scheduled task (on the
# desktop session) and, for a build, waits for the "build=" line.
#   powershell -NoProfile -ExecutionPolicy Bypass -File task.ps1 build
#   powershell -NoProfile -ExecutionPolicy Bypass -File task.ps1 run
#   powershell -NoProfile -ExecutionPolicy Bypass -File task.ps1 stop
param([string]$What = 'build')
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Continue'
$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$logs = Join-Path $root 'logs'
New-Item -ItemType Directory -Force $logs | Out-Null
$name = "ardy-$What"
if ($What -eq 'stop') {
  Get-Process ardy_vrm_agent -ErrorAction SilentlyContinue | Stop-Process -Force
  schtasks /delete /tn ardy-run /f 2>$null | Out-Null
  'stopped'
  exit 0
}
$cmd = Join-Path $PSScriptRoot "$What.cmd"
if ($What -eq 'build') { Remove-Item (Join-Path $logs 'build.log') -ErrorAction SilentlyContinue }
schtasks /create /tn $name /tr "`"$cmd`"" /sc once /st 23:59 /it /f | Out-Null
schtasks /run /tn $name | Out-Null
if ($What -ne 'build') { "started $name"; exit 0 }
$log = Join-Path $logs 'build.log'
$deadline = (Get-Date).AddMinutes(25)
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 5
  if ((Test-Path $log) -and (Select-String -Path $log -Pattern '^build=' -Quiet)) { break }
}
schtasks /delete /tn $name /f | Out-Null
if (Test-Path $log) { Get-Content $log -Tail 25 } else { 'no build.log' }
