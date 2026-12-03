$ErrorActionPreference='Stop'
$log=Join-Path $PSScriptRoot 'repair.log'
try {
  $result=& (Join-Path $PSScriptRoot 'ClashTunGuard.ps1') -Mode Repair
  $code=0
}catch{$reason=$_.Exception.Message;if($reason -notmatch '^[a-z][a-z0-9-]{2,70}$'){$reason='probe-or-write-error'};$result="unknown-$reason";$code=1}
if((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 65536){[IO.File]::Copy($log,"$log.1",$true);[IO.File]::WriteAllText($log,'')}
[IO.File]::AppendAllText($log,("{0} {1}" -f (Get-Date).ToString('o'),($result -join ' '))+[Environment]::NewLine)
exit $code
