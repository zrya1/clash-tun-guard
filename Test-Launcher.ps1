# Exercise the same WSH -> Run-Quiet -> Repair chain in a disposable directory.
# Replace the native observation boundary in the fixture before it can touch a workstation.
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('ctg-test-'+[guid]::NewGuid())
[IO.Directory]::CreateDirectory($root) | Out-Null
foreach($name in 'ClashTunGuard.vbs','Run-Quiet.ps1'){Copy-Item (Join-Path $PSScriptRoot $name) $root}
$fixture=@"
function Get-CtgTaskStatus { 'task-missing' }
function Test-ClashOn { return `$false }
function Get-CtgMihomo { throw 'unexpected-adapter-access' }
function New-NetRoute { throw 'unexpected-route-write' }
function Set-NetRoute { throw 'unexpected-route-write' }
function Remove-NetRoute { throw 'unexpected-route-write' }
"@
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ClashTunGuard.ps1'))
$marker='$statePath=Join-Path'
if($source.IndexOf($marker) -ne $source.LastIndexOf($marker) -or !$source.Contains($marker)){throw 'Fixture boundary changed'}
[IO.File]::WriteAllText((Join-Path $root 'ClashTunGuard.ps1'),$source.Replace($marker,$fixture+[Environment]::NewLine+$marker))
$launcher=Join-Path $root 'ClashTunGuard.vbs'
$runner=Start-Process "$env:SystemRoot\System32\wscript.exe" -ArgumentList ('//B //Nologo "'+$launcher+'"') -WindowStyle Hidden -Wait -PassThru
if($runner.ExitCode -ne 0 -or (Get-Content (Join-Path $root 'repair.log') -Tail 1) -notmatch ' tun-off-no-write$'){throw 'Quiet entry point failed'}
'PASS quiet VBS -> Windows PowerShell -> Repair -> isolated state and log'
foreach($file in 'repair.log','repair-shadow-state.clixml.json','ClashTunGuard.ps1','Run-Quiet.ps1','ClashTunGuard.vbs'){
    Remove-Item -LiteralPath (Join-Path $root $file) -ErrorAction Stop
}
[IO.Directory]::Delete($root)
