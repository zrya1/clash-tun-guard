$ErrorActionPreference='Stop'
$log=Join-Path $PSScriptRoot 'repair.log'
try {
  $result=& (Join-Path $PSScriptRoot 'ClashTunGuard.ps1') -Mode Repair
  $code=0
}catch{$result='error-no-confirmed-repair';$code=1}
if((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 65536){[IO.File]::Copy($log,"$log.1",$true);[IO.File]::WriteAllText($log,'')}
[IO.File]::AppendAllText($log,("{0} {1}" -f (Get-Date).ToString('o'),($result -join ' '))+[Environment]::NewLine)
exit $code
