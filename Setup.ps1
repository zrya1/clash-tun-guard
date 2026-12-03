#requires -Version 5.1
#requires -RunAsAdministrator
param([ValidateSet('Install','Uninstall')][string]$Mode='Install')
$ErrorActionPreference='Stop'
$root=Join-Path $env:ProgramFiles 'ClashTunGuard'
$launcher=Join-Path $root 'ClashTunGuard.vbs'
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$name="Clash TUN Guard-$sid"
$s=New-Object -ComObject Schedule.Service;$s.Connect();$f=$s.GetFolder('\')
$t=$null
try{$t=$f.GetTask($name)}catch{if($_.Exception.HResult -notin -2147024894,-2147024893){throw}}
if($Mode -eq 'Uninstall'){
 if($t){
  if($t.Definition.Actions.Count -ne 1 -or $t.Definition.Actions.Item(1).Arguments -ne ('//B //Nologo "'+$launcher+'"')){throw 'Not the portable repair task; no changes.'}
  $f.DeleteTask($name,0)
 }
 'Scheduled repair removed. Installed files and logs retained.'
 return
}
if($t -or (Test-Path -LiteralPath $root)){throw 'An existing installation was found. It was not overwritten.'}
$files=@('ClashTunGuard.ps1','Run-Quiet.ps1','ClashTunGuard.vbs','SelfTest.ps1')
foreach($name0 in $files){if(!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $name0) -PathType Leaf)){throw "Missing $name0"}}
New-Item -ItemType Directory -Path $root|Out-Null
foreach($name0 in $files){Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name0) -Destination $root}
$ps="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$main=Join-Path $root 'ClashTunGuard.ps1'
& $ps -NoProfile -NonInteractive -File $main -Mode SelfTest
if($LASTEXITCODE -ne 0){throw 'Self test failed; no task was added.'}
$preview=@(& $ps -NoProfile -NonInteractive -File $main -Mode Preview)
if($LASTEXITCODE -ne 0 -or 'native-route-https-401' -notin $preview){throw 'Healthy baseline not confirmed; no task was added.'}
$d=$s.NewTask(0)
$d.RegistrationInfo.Description='Clash TUN Guard. Restores only the configured Codex Fake-IP host route when confirmed lost.'
$d.Principal.UserId=$sid;$d.Principal.LogonType=3;$d.Principal.RunLevel=1
$d.Settings.MultipleInstances=2;$d.Settings.DisallowStartIfOnBatteries=$false;$d.Settings.StopIfGoingOnBatteries=$false
$d.Settings.ExecutionTimeLimit='PT1M';$d.Settings.StartWhenAvailable=$true
$tr=$d.Triggers.Create(1);$tr.StartBoundary=(Get-Date).AddMinutes(1).ToString('yyyy-MM-ddTHH:mm:ss');$tr.Repetition.Interval='PT3M'
$lt=$d.Triggers.Create(9);$lt.UserId=$sid;$lt.Delay='PT30S'
$wt=$d.Triggers.Create(0);$wt.Delay='PT30S'
$wt.Subscription='<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name=''Microsoft-Windows-Power-Troubleshooter''] and EventID=1]]</Select></Query></QueryList>'
$a=$d.Actions.Create(0);$a.Path="$env:SystemRoot\System32\wscript.exe";$a.Arguments='//B //Nologo "'+$launcher+'"';$a.WorkingDirectory=$root
$new=$null
try{
 $new=$f.RegisterTaskDefinition($name,$d,2,$sid,$null,3,$null)
 $new.Run($null)|Out-Null
 $log=Join-Path $root 'repair.log'
 for($i=0;$i -lt 40 -and !(Test-Path -LiteralPath $log);$i++){Start-Sleep -Milliseconds 500}
 if(!$f.GetTask($name).Enabled -or (Get-Content -LiteralPath $log -Tail 1) -notmatch 'native-route-https-401$'){throw 'First scheduled run did not verify.'}
 'Installed: trayless, every three minutes. Real fault recovery has not been reproduced.'
}catch{if($new){$f.DeleteTask($name,0)};throw}
