# All adapter mutations and probes below use only in-memory fixtures.
function Check($actual,$expected){if($actual -ne $expected){throw "Expected $expected, got $actual"}; "PASS $expected"}
function Save-CtgState($path,$s) {}
$liveProbe=(Get-Item Function:Test-CtgLive).ScriptBlock
function Test-CtgLive($c){$true}
function Assert-CtgPlanCurrent($p,$guid){}
function Get-CtgActiveExact($prefix){if($script:row){$script:row}}
function Add-CtgTrialRoute($p,$guid){
    $script:row=[pscustomobject]@{DestinationPrefix=$p.DestinationPrefix; InterfaceIndex=$p.InterfaceIndex; NextHop=$p.NextHop
        RouteMetric=4120;InstanceID='fixture';CompartmentId=1;ValidLifetime=$p.ValidLifetime}
    $script:row
}
function Test-CtgTrialRoute($p,$id){$true}
function Set-NetRoute($InputObject,$ValidLifetime,$PreferredLifetime,$Confirm){$InputObject.ValidLifetime=$ValidLifetime}
function Remove-CtgTrialRoute($r){$script:row=$null}
$rankCandidate=(Get-Item Function:Test-CtgNativeCandidate).ScriptBlock
function Get-NetRoute($AddressFamily,$PolicyStore){$script:routes}
function Test-CtgNativeCandidate($c,$r){$script:native}
function Get-CtgBestRoute($ip){[pscustomobject]@{InterfaceIndex=42}}
function Test-CtgHealthy($ip){$script:native}
$script:row=$null
$script:native=$false
$n=[datetime]::UtcNow
$c=[pscustomobject]@{At=$n.AddHours(-4);AdapterId='11111111-1111-1111-1111-111111111111';AdapterIndex=42;NextHop='198.18.0.2';FakeIp='198.18.0.11';VerifiedHttps=$true;ExistingHostRoute=$false;NextHopOnLink=$true;Route='tun';ClashRunning=$true;TunConfirmedOn=$true;AdapterUp=$true;ProxyHttp=401}
$s=[pscustomobject]@{First=$null;Before=$null;Owned=$null;LastRenew=$null;Attempts=@()}
Check (Invoke-CtgCycle $s $c) 'native-route-https-401'
$f=$c.PSObject.Copy();$f.At=$n.AddMinutes(-3);$f.Route='other';$f.VerifiedHttps=$false
Check (Invoke-CtgCycle $s $f) 'first-sample-no-write'
$x=$f.PSObject.Copy();$x.At=$n
$other=$x.PSObject.Copy();$other.AdapterIndex=43
Check ([bool](Get-RepairPlan $c $f $other 0)) $false
Check (Invoke-CtgCycle $s $x -Apply) 'guard-created-https-401'
$g=$c.PSObject.Copy();$g.At=$n;$g.ExistingHostRoute=$true
Check (Invoke-CtgCycle $s $g -Apply) 'guard-route-https-401'
$script:row.ValidLifetime=[timespan]::FromMinutes(8);$s.Owned.Expires=$n.AddMinutes(8).ToString('o')
Check (Invoke-CtgCycle $s $g -Apply) 'guard-renewed-https-401'
$script:row.RouteMetric++
Check (Invoke-CtgCycle $s $g -Apply) 'external-or-unconfirmed-host-route'
$script:row.RouteMetric--
$script:native=$true
Check (Invoke-CtgCycle $s $g -Apply) 'native-restored-https-401'
Check ([bool]$script:row) $false
$g.VerifiedHttps=$false
Check (Invoke-CtgCycle $s $g -Apply) 'tun-route-https-failed'
$g.ProxyHttp=0
Check (Invoke-CtgCycle $s $g -Apply) 'proxy-https-failed'
$g.TunConfirmedOn=$false
Check (Invoke-CtgCycle $s $g -Apply) 'tun-off-or-core-stopped'
Check (Get-CtgTaskEnabledState $null) 'task-missing'

$owned=[pscustomobject]@{CompartmentId=1;InstanceID='own';DestinationPrefix='198.18.0.11/32';InterfaceIndex=42;NextHop=$c.NextHop;RouteMetric=1;InterfaceMetric=1}
$tun=$owned.PSObject.Copy();$tun.InstanceID='tun';$tun.DestinationPrefix='198.18.0.0/16'
$default=$tun.PSObject.Copy();$default.InstanceID='default';$default.DestinationPrefix='0.0.0.0/0';$default.InterfaceIndex=9
$script:routes=@($owned,$default)
Check (& $rankCandidate $c $owned) $false
$script:routes+=@($tun)
Check (& $rankCandidate $c $owned) $true
$tie=$tun.PSObject.Copy();$tie.InstanceID='tie';$tie.InterfaceIndex=9
$script:routes+=@($tie)
Check (& $rankCandidate $c $owned) $false
Check ([bool](Get-RepairPlan $c $f $x 2)) $false
function Get-CtgNetworkIdentity {'test-network'}
function Test-ClashOn {$true}
function Get-CtgMihomo {[pscustomobject]@{InterfaceGuid=('{'+$c.AdapterId+'}');InterfaceIndex=42}}
function Get-CtgFreshMapping($tun){$c.FakeIp}
function Test-CtgProxy {401}
function Get-CtgBestRoute($ip){[pscustomobject]@{InterfaceIndex=42;NextHop='0.0.0.0'}}
$c | Add-Member NoteProperty NetworkIdentity 'test-network'
Check (& $liveProbe $c) $true