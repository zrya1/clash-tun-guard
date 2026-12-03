#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param([switch]$Rollback,[switch]$RefreshCandidate)
$ErrorActionPreference='Stop'
$root=Join-Path $env:ProgramFiles 'ClashTunGuard'
$backup=Join-Path $root 'backup-before-v03'
$files=@('ClashTunGuard.ps1','ClashTunGuard.vbs','Run-Quiet.ps1','SelfTest.ps1')
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$name="Clash TUN Guard-$sid"
$svc=New-Object -ComObject Schedule.Service
$svc.Connect()
$t=$svc.GetFolder('\').GetTask($name)
$arguments='//B //Nologo "'+(Join-Path $root 'ClashTunGuard.vbs')+'"'
if(!$t.Enabled -or $t.Definition.Actions.Count -ne 1 -or $t.Definition.Actions.Item(1).Arguments -ne $arguments -or
    $t.Definition.Actions.Item(1).Path -ine "$env:SystemRoot\System32\wscript.exe" -or $t.Definition.Principal.RunLevel -ne 1){throw 'Unexpected task definition'}
$ps="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
& $ps -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'ClashTunGuard.ps1') -Mode SelfTest
if($LASTEXITCODE){throw 'Candidate self-test failed'}
if($RefreshCandidate){
    if($Rollback -or !(Test-Path (Join-Path $backup 'complete'))){throw 'Expected a backed-up candidate installation'}
    $backup=Join-Path $root ('backup-candidate-'+[datetime]::UtcNow.ToString('yyyyMMddHHmmss'))
}
if(!$Rollback -and (Test-Path $backup)){throw 'Prior backup exists; inspect before upgrading'}
if($Rollback -and !(Test-Path (Join-Path $backup 'complete'))){throw 'No verified backup'}
$originalXml=$t.Xml
$t.Enabled=$false
try{
    if($t.GetInstances(0).Count){throw 'Task is running; retry after completion'}
    if(!$Rollback){
        New-Item -ItemType Directory -Path $backup | Out-Null
        [IO.File]::WriteAllText((Join-Path $backup 'task.xml'),$originalXml)
        foreach($f in @($files+'repair-shadow-state.clixml.json'+'repair-shadow-state.clixml.json.prev'+'repair.log')){
            $src=Join-Path $root $f
            if(Test-Path -LiteralPath $src){
                Copy-Item -LiteralPath $src -Destination $backup
                if((Get-FileHash $src).Hash -ne (Get-FileHash (Join-Path $backup $f)).Hash){throw 'Backup verification failed'}
            }
        }
        [IO.File]::WriteAllText((Join-Path $backup 'complete'),'ok')
        foreach($f in $files){Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $root -Force}
        foreach($f in $files){if((Get-FileHash (Join-Path $root $f)).Hash -ne (Get-FileHash (Join-Path $PSScriptRoot $f)).Hash){throw 'Installed hash mismatch'}}
    }else{
        foreach($f in $files){$old=Join-Path $backup $f;if(Test-Path $old){Copy-Item -LiteralPath $old -Destination $root -Force}}
    }
}catch{
    if(!$Rollback -and (Test-Path (Join-Path $backup 'complete'))){
        foreach($f in $files){$old=Join-Path $backup $f;if(Test-Path $old){Copy-Item -LiteralPath $old -Destination $root -Force}}
    }
    throw
}finally{$t.Enabled=$true}
if($Rollback){'Prior scripts restored. Current state retained.';return}
& $ps -NoProfile -NonInteractive -File (Join-Path $root 'ClashTunGuard.ps1') -Mode Preview
exit $LASTEXITCODE
