#requires -Version 5.1
param([ValidateSet('Preview','SelfTest','Repair')][string]$Mode='Preview')
$ErrorActionPreference='Stop'
function Is-FakeIPv4([string]$Text) {
    if ($Text -notmatch '^198\.(18|19)\.(\d{1,3})\.(\d{1,3})$') { return $false }
    return ([int]$Matches[2] -le 255 -and [int]$Matches[3] -le 255)
}
function Get-RepairPlan($Before,$First,$Second,[int]$AttemptsLastHour) {
    if (!$Before -or !$First -or !$Second) { return }
    if ($AttemptsLastHour -lt 0 -or $AttemptsLastHour -ge 2) { return }
    if (!$Before.VerifiedHttps -or !$Before.AdapterId -or !$Before.NextHop -or
        !($Before.NextHop -as [ipaddress]) -or ([ipaddress]$Before.NextHop).AddressFamily -ne 'InterNetwork' -or
        $Before.NextHop -eq '0.0.0.0') { return }
    $gap=($Second.At-$First.At).TotalSeconds
    $age=($Second.At-$Before.At).TotalSeconds
    if ($gap -lt 35 -or $gap -gt 660 -or $Before.At -gt $First.At -or $age -gt 3600) { return }
    foreach ($x in @($First,$Second)) {
        if (!$x.ClashRunning -or !$x.TunConfirmedOn -or !$x.AdapterUp -or
            $x.AdapterId -ne $Before.AdapterId -or $x.AdapterIndex -ne $Before.AdapterIndex -or
            $x.NextHop -ne $Before.NextHop -or !$x.NextHopOnLink -or
            $x.Route -ne 'other' -or $x.ProxyHttp -ne 401 -or $x.ExistingHostRoute) { return }
    }
    if (!(Is-FakeIPv4 $Second.FakeIp) -or $Second.FakeIp -ne $First.FakeIp -or
        $Second.FakeIp -ne $Before.FakeIp -or $Second.FakeIp -eq $Before.NextHop) { return }
    [pscustomobject]@{ DestinationPrefix="$($Second.FakeIp)/32"; InterfaceIndex=[int]$Second.AdapterIndex
        NextHop=$Before.NextHop; PolicyStore='ActiveStore'; ValidLifetime=[timespan]::FromMinutes(5)
        PreferredLifetime=[timespan]::FromMinutes(5) }
}
function Invoke-RepairTrial($Plan,[scriptblock]$StillValid,[scriptblock]$Add,[scriptblock]$Verify,[scriptblock]$Undo) {
    if (!$Plan -or !(& $StillValid $Plan)) { return 'skipped' }
    $owned=$null
    try {
        $owned=& $Add $Plan
        if (!$owned) { return 'add-unconfirmed' }
        if (& $Verify $Plan) { return 'verified' }
    } catch {
        if (!$owned) { return 'add-unconfirmed' }
    }
    try { & $Undo $owned | Out-Null; return 'rolled-back' }
    catch { return 'rollback-unverified' }
}

#requires -Version 5.1
# Native adapter for the lab only. Importing this file never writes a route.
$script:CtgTarget = 'codex-cloud-backend.chatgpt.com'
function Get-CtgMihomo {
    $a=@(Get-NetAdapter -Name 'Mihomo' -ErrorAction Stop | Where-Object Status -eq 'Up')
    if($a.Count -ne 1){throw 'Mihomo is missing or ambiguous'}
    $a[0]
}
function Get-CtgBestRoute([string]$ip) {
    $r=@(Find-NetRoute -RemoteIPAddress $ip -ErrorAction Stop | Where-Object {$_.CimClass.CimClassName -eq 'MSFT_NetRoute'})
    if($r.Count -ne 1){throw 'Selected route ambiguous'}
    $r[0]
}
function Get-CtgTargetAddress {
    $ips=@([Net.Dns]::GetHostAddresses($script:CtgTarget) | Where-Object {$_.AddressFamily -eq 'InterNetwork'} | ForEach-Object IPAddressToString | Sort-Object -Unique)
    if($ips.Count -ne 1 -or $ips[0] -notmatch '^198\.(18|19)\.\d{1,3}\.\d{1,3}$'){throw 'No unique Fake-IP'}
    $ips[0]
}
function Get-CtgActiveExact([string]$Prefix) {
    @(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore -ErrorAction Stop | Where-Object DestinationPrefix -eq $Prefix)
}
function Assert-CtgPlanCurrent($Plan,[guid]$ExpectedInterface) {
    $ip=Get-CtgTargetAddress
    if($Plan.DestinationPrefix -cne "$ip/32" -or $Plan.PolicyStore -ne 'ActiveStore' -or $Plan.ValidLifetime.TotalSeconds -lt 1 -or $Plan.ValidLifetime.TotalSeconds -gt 300){throw 'Invalid or stale route plan'}
    $tun=Get-CtgMihomo
    if([guid]$tun.InterfaceGuid -ne $ExpectedInterface -or $tun.InterfaceIndex -ne $Plan.InterfaceIndex){throw 'TUN adapter changed'}
    if(@(Get-CtgActiveExact $Plan.DestinationPrefix).Count){throw 'Exact route already present'}
    if((Get-CtgBestRoute $ip).InterfaceIndex -eq $tun.InterfaceIndex){throw 'Normal routing has already recovered'}
    $hop=Get-CtgBestRoute $Plan.NextHop
    if($hop.InterfaceIndex -ne $tun.InterfaceIndex -or $hop.NextHop -ne '0.0.0.0' -or $Plan.NextHop -eq $ip){throw 'Next-hop is not on the expected TUN adapter'}
}
function Add-CtgTrialRoute($Plan,[guid]$ExpectedInterface) {
    Assert-CtgPlanCurrent $Plan $ExpectedInterface
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    if(!([Security.Principal.WindowsPrincipal]::new($id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))){throw 'Administrator required; no write'}
    $r=New-NetRoute -DestinationPrefix $Plan.DestinationPrefix -InterfaceIndex $Plan.InterfaceIndex -NextHop $Plan.NextHop -PolicyStore ActiveStore -ValidLifetime $Plan.ValidLifetime -PreferredLifetime $Plan.ValidLifetime -ErrorAction Stop
    if(!$r){throw 'Creation not verifiable'}
    $r
}
function Test-CtgTrialRoute($Plan,[guid]$ExpectedInterface) {
    $ip=Get-CtgTargetAddress
    if($Plan.DestinationPrefix -cne "$ip/32"){return $false}
    $tun=Get-CtgMihomo
    if([guid]$tun.InterfaceGuid -ne $ExpectedInterface){return $false}
    $best=Get-CtgBestRoute $ip
    if($best.InterfaceIndex -ne $Plan.InterfaceIndex -or $best.NextHop -ne $Plan.NextHop -or $best.DestinationPrefix -ne $Plan.DestinationPrefix){return $false}
    $out=& "$env:SystemRoot\System32\curl.exe" -q -4 --silent --noproxy '*' --resolve ("${script:CtgTarget}:443:$ip") --max-time 7 -o NUL -w '%{http_code}' "https://$script:CtgTarget/"
    ($LASTEXITCODE -eq 0 -and [string]$out -eq '401')
}
function Remove-CtgTrialRoute($Owned) {
    if(!$Owned -or $Owned.DestinationPrefix -notmatch '^198\.(18|19)\.\d{1,3}\.\d{1,3}/32$'){throw 'Refusing to remove a non-owned host route'}
    Remove-NetRoute -InputObject $Owned -Confirm:$false -ErrorAction Stop
    if(@(Get-CtgActiveExact $Owned.DestinationPrefix | Where-Object {$_.InterfaceIndex -eq $Owned.InterfaceIndex -and $_.NextHop -eq $Owned.NextHop}).Count){throw 'Rollback not verified'}
}


function Test-TunOn {
    $p=Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\verge.yaml'
    $v=@(Select-String -LiteralPath $p -Pattern '^enable_tun_mode:\s*(true|false)\s*$' -ErrorAction Stop)
    return ($v.Count -eq 1 -and $v[0].Matches[0].Groups[1].Value -eq 'true')
}
function Test-ClashOn {
    (Test-TunOn) -and [bool](Get-Process -Name clash-verge -ErrorAction SilentlyContinue) -and [bool](Get-Process -Name verge-mihomo,mihomo -ErrorAction SilentlyContinue)
}
function Test-CtgProxy {
    $code=& "$env:SystemRoot\System32\curl.exe" -q -4 --silent --noproxy example.invalid --proxy http://127.0.0.1:7897 --max-time 7 -o NUL -w '%{http_code}' "https://$script:CtgTarget/"
    if($LASTEXITCODE -eq 0 -and [string]$code -eq '401'){return 401};0
}
function Test-CtgHealthy($ip) {
    $addr='{0}:443:{1}' -f $script:CtgTarget,$ip
    $code=& "$env:SystemRoot\System32\curl.exe" -q -4 --silent --noproxy '*' --resolve $addr --max-time 7 -o NUL -w '%{http_code}' "https://$script:CtgTarget/"
    ($LASTEXITCODE -eq 0 -and [string]$code -eq '401')
}
function Convert-CtgStamp($row) {
    if(!$row){return}
    $row.At=([datetime]$row.At).ToUniversalTime()
    $row
}
function Save-CtgState($path,$s) {
    $tmp="$path.tmp"
    [IO.File]::WriteAllText($tmp,($s | ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
    if([IO.File]::Exists($path)){[IO.File]::Replace($tmp,$path,("$path.prev"))}else{[IO.File]::Move($tmp,$path)}
}
function Invoke-CtgCycle($s,$current,[switch]$Apply) {
    if($current.Route -eq 'tun') {
        $s.First=$null
        if($current.VerifiedHttps -and !$current.ExistingHostRoute -and $current.NextHopOnLink){$s.Before=$current}
        return 'healthy-no-write'
    }
    if($current.Route -ne 'other' -or $current.ProxyHttp -ne 401 -or !$current.NextHopOnLink){
        $s.First=$null
        return 'uncertain-no-write'
    }
    if(!$s.First){$s.First=$current;return 'first-sample-no-write'}
    $first=Convert-CtgStamp $s.First
    $gap=($current.At-$first.At).TotalSeconds
    if($gap -lt 35 -and $gap -ge 0){return 'samples-too-close-no-write'}
    $s.First=$current
    $b=Convert-CtgStamp $s.Before
    $s.Attempts=@($s.Attempts | Where-Object {$_ -and ([datetime]$_).ToUniversalTime() -gt $current.At.AddHours(-1)})
    $plan=Get-RepairPlan $b $first $current $s.Attempts.Count
    if(!$plan){return 'no-valid-plan-no-write'}
    if(!$Apply){return 'repair-plan-ready-preview-no-write'}
    $gid=[guid]$current.AdapterId
    $s.Attempts+=@($current.At.ToString('o'))
    Save-CtgState $statePath $s
    Invoke-RepairTrial $plan {
        param($p)
        try {
            if(!(Test-ClashOn) -or (Test-CtgProxy) -ne 401){return $false}
            Assert-CtgPlanCurrent $p $gid
            return $true
        }catch{return $false}
    } {param($p) Add-CtgTrialRoute $p $gid} {param($p) Test-CtgTrialRoute $p $gid} {param($r) Remove-CtgTrialRoute $r}
}
$statePath=Join-Path $PSScriptRoot 'repair-shadow-state.clixml.json'
if($Mode -eq 'SelfTest'){
    $n=[datetime]::UtcNow
    $b=[pscustomobject]@{At=$n.AddMinutes(-6);AdapterId='1ef8b9ab-38e9-42f8-a96e-04bb28a6cd20';AdapterIndex=42;NextHop='198.18.0.2';FakeIp='198.18.0.11';VerifiedHttps=$true;ExistingHostRoute=$false;NextHopOnLink=$true;Route='tun';ClashRunning=$true;TunConfirmedOn=$true;AdapterUp=$true;ProxyHttp=0}
    $f=$b.PSObject.Copy();$f.At=$n.AddMinutes(-3);$f.Route='other';$f.ProxyHttp=401;$f.VerifiedHttps=$false
    $x=$f.PSObject.Copy();$x.At=$n
    $s=[pscustomobject]@{Before=$null;First=$null;Attempts=@()}
    if((Invoke-CtgCycle $s $b) -ne 'healthy-no-write' -or (Invoke-CtgCycle $s $f) -ne 'first-sample-no-write' -or (Invoke-CtgCycle $s $x) -ne 'repair-plan-ready-preview-no-write'){throw 'Two-sample fixture failed'}
    $g=$x.PSObject.Copy();$g.At=$n.AddMinutes(3);$g.Route='tun';$g.ExistingHostRoute=$true
    if((Invoke-CtgCycle $s $g) -ne 'healthy-no-write' -or $s.First -or $s.Before.At -ne $b.At){throw 'Healthy fixture failed'}
    'PASS healthy baseline -> two separated failed samples -> narrow repair plan; no writes'
    'PASS recovered route clears confirmation, repaired route is not learned'
    return
}
$m=[Threading.Mutex]::new($false,'Local\ClashTunGuardRepairCandidate')
$lock=$false
try {
    try{$lock=$m.WaitOne(0)}catch [Threading.AbandonedMutexException]{$lock=$true}
    if(!$lock){'busy-no-write';return}
    $s=[pscustomobject]@{Before=$null;First=$null;Attempts=@()}
    if(Test-Path -LiteralPath $statePath){$s=Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json}
    if(!(Test-ClashOn)){
        $s.First=$null;$s.Before=$null;Save-CtgState $statePath $s;'tun-off-no-write';return
    }
    $a=Get-CtgMihomo
    $ip=Get-CtgTargetAddress
    $r=Get-CtgBestRoute $ip
    $healthy=$r.InterfaceIndex -eq $a.InterfaceIndex
    $b=Convert-CtgStamp $s.Before
    $nh=if($healthy){$r.NextHop}elseif($b){$b.NextHop}else{$null}
    $onLink=$false
    if($nh -and $nh -ne '0.0.0.0'){$hop=Get-CtgBestRoute $nh;$onLink=$hop.InterfaceIndex -eq $a.InterfaceIndex -and $hop.NextHop -eq '0.0.0.0'}
    $cur=[pscustomobject]@{At=[datetime]::UtcNow;AdapterId=[string]$a.InterfaceGuid;AdapterIndex=[int]$a.InterfaceIndex;NextHop=$nh
        FakeIp=$ip;VerifiedHttps=($healthy -and (Test-CtgHealthy $ip));ExistingHostRoute=[bool]@(Get-CtgActiveExact "$ip/32").Count
        NextHopOnLink=$onLink;Route=$(if($healthy){'tun'}else{'other'});ClashRunning=$true;TunConfirmedOn=$true;AdapterUp=$true
        ProxyHttp=$(if($healthy){0}else{Test-CtgProxy})}
    $result=Invoke-CtgCycle $s $cur -Apply:($Mode -eq 'Repair')
    Save-CtgState $statePath $s
    $result
}finally{if($lock){$m.ReleaseMutex()};$m.Dispose()}
