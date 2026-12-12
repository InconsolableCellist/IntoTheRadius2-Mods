param([string]$GameArgs = "", [int]$TimeoutSec = 240, [string]$Tag = "run")
$exe = "C:\dev\itr2-mod\game\IntoTheRadius2\Binaries\Win64\IntoTheRadius2-Win64-Shipping.exe"
$p = Start-Process -FilePath $exe -ArgumentList $GameArgs -PassThru -WorkingDirectory (Split-Path $exe)
"PID $($p.Id) started $(Get-Date -Format o) args: $GameArgs"
if (-not $p.WaitForExit($TimeoutSec * 1000)) {
  "TIMEOUT after $TimeoutSec s, stopping PID $($p.Id)"
  Stop-Process -Id $p.Id -Force
  $p.WaitForExit(15000) | Out-Null
}
"EXIT code=$($p.ExitCode) at $(Get-Date -Format o)"
