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
    if ($Before.Route -ne 'tun' -or $Before.ExistingHostRoute -or !$Before.NextHopOnLink -or !$Before.VerifiedHttps -or !$Before.AdapterId -or !$Before.NextHop -or
        !($Before.NextHop -as [ipaddress]) -or ([ipaddress]$Before.NextHop).AddressFamily -ne 'InterNetwork' -or
        $Before.NextHop -eq '0.0.0.0') { return }
    $gap=($Second.At-$First.At).TotalSeconds

    if ($gap -lt 35 -or $gap -gt 660 -or $Before.At -gt $First.At) { return }
    foreach ($x in @($First,$Second)) {
        if ($x.VerifiedHttps -or ($First.NetworkIdentity -ne $Second.NetworkIdentity) -or ($Before.NetworkIdentity -and $Before.NetworkIdentity -ne $x.NetworkIdentity) -or !$x.ClashRunning -or !$x.TunConfirmedOn -or !$x.AdapterUp -or
            $x.AdapterId -ne $Before.AdapterId -or $x.AdapterIndex -ne $Before.AdapterIndex -or
            $x.NextHop -ne $Before.NextHop -or !$x.NextHopOnLink -or
            $x.Route -ne 'other' -or $x.ProxyHttp -ne 401 -or $x.ExistingHostRoute) { return }
    }
    if (!(Is-FakeIPv4 $Second.FakeIp) -or $Second.FakeIp -ne $First.FakeIp -or
        $Second.FakeIp -ne $Before.FakeIp -or $Second.FakeIp -eq $Before.NextHop) { return }
    [pscustomobject]@{ DestinationPrefix="$($Second.FakeIp)/32"; InterfaceIndex=[int]$Second.AdapterIndex
        NextHop=$Before.NextHop; PolicyStore='ActiveStore'; ValidLifetime=[timespan]::FromMinutes(15)
        PreferredLifetime=[timespan]::FromMinutes(15) }
}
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
    if($Plan.DestinationPrefix -cne "$ip/32" -or $Plan.PolicyStore -ne 'ActiveStore' -or $Plan.ValidLifetime.TotalSeconds -lt 1 -or $Plan.ValidLifetime.TotalSeconds -gt 900){throw 'Invalid or stale route plan'}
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
    $r=New-NetRoute -DestinationPrefix $Plan.DestinationPrefix -InterfaceIndex $Plan.InterfaceIndex -NextHop $Plan.NextHop -PolicyStore ActiveStore -RouteMetric (Get-Random -Minimum 1000 -Maximum 30000) -ValidLifetime $Plan.ValidLifetime -PreferredLifetime $Plan.ValidLifetime -ErrorAction Stop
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
function Test-CtgRuntimeTun {
    $pipes=@([IO.Directory]::GetFiles('\\.\pipe\','verge-mihomo-production-*'))
    if($pipes.Count -ne 1){throw 'runtime-pipe-ambiguous'}
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',[IO.Path]::GetFileName($pipes[0]),[IO.Pipes.PipeDirection]::InOut,[IO.Pipes.PipeOptions]::Asynchronous)
    try {
        $pipe.Connect(1000)
        $req=[Text.Encoding]::ASCII.GetBytes("GET /configs HTTP/1.0`r`nHost: localhost`r`nConnection: close`r`n`r`n")
        $pipe.Write($req,0,$req.Length)
        $reader=[IO.StreamReader]::new($pipe)
        $read=$reader.ReadToEndAsync()
        if(!$read.Wait(1800)){throw 'runtime-config-timeout'}
        $parts=$read.Result -split "\r\n\r\n",2
        if($parts.Count -ne 2 -or $parts[0] -notmatch '^HTTP/1\.[01] 200 '){throw 'runtime-config-unavailable'}
        $config=$parts[1] | ConvertFrom-Json
        if($config.tun.enable -isnot [bool]){throw 'runtime-tun-unknown'}
        return $config.tun.enable
    }finally{$pipe.Dispose()}
}
function Test-ClashOn {
    (Test-TunOn) -and (Test-CtgRuntimeTun) -and [bool](Get-Process -Name clash-verge -ErrorAction SilentlyContinue) -and [bool](Get-Process -Name verge-mihomo,mihomo -ErrorAction SilentlyContinue)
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
function Get-CtgOwned($receipt,$cur) {
    if(!$receipt -or $receipt.NetworkIdentity -ne $cur.NetworkIdentity -or $receipt.AdapterId -ne $cur.AdapterId -or $receipt.InterfaceIndex -ne $cur.AdapterIndex -or
       $receipt.Prefix -ne "$($cur.FakeIp)/32" -or $receipt.NextHop -ne $cur.NextHop){return}
    $rows=@(Get-CtgActiveExact $receipt.Prefix)
    if($rows.Count -ne 1){return}
    $r=$rows[0]
    $remaining=$r.ValidLifetime.TotalSeconds
    if($receipt.PolicyStore -ne 'ActiveStore' -or $remaining -le 0 -or $remaining -gt 902 -or $r.InterfaceIndex -ne $receipt.InterfaceIndex -or
       $r.NextHop -ne $receipt.NextHop -or $r.InstanceID -cne $receipt.InstanceID -or
       $r.RouteMetric -ne $receipt.Metric -or $r.CompartmentId -ne $receipt.CompartmentId){return}
    $expected=([datetime]$receipt.Expires).ToUniversalTime()
    if([math]::Abs(($expected-[datetime]::UtcNow).TotalSeconds-$remaining) -le 3){$r}
}
function Update-CtgReceipt($s,$r,$cur) {
    $now=[datetime]::UtcNow
    $s.Owned=[pscustomobject]@{Prefix=$r.DestinationPrefix; InterfaceIndex=$r.InterfaceIndex; AdapterId=$cur.AdapterId
        NextHop=$r.NextHop; InstanceID=$r.InstanceID; Metric=$r.RouteMetric; CompartmentId=$r.CompartmentId
        NetworkIdentity=$cur.NetworkIdentity; Written=$now.ToString('o'); Expires=$now.AddSeconds($r.ValidLifetime.TotalSeconds).ToString('o'); Verified=$false; PolicyStore='ActiveStore'}
    Save-CtgState $statePath $s
}
function Test-CtgPrefix($prefix,$ip) {
    $net,$len=$prefix.Split('/')
    $a=([ipaddress]$net).GetAddressBytes()
    $b=([ipaddress]$ip).GetAddressBytes()
    for($i=0;$i -lt [int]$len;$i++){
        $j=$i -shr 3
        if((($a[$j] -bxor $b[$j]) -band (128 -shr ($i % 8))) -ne 0){return $false}
    }
    return $true
}
function Test-CtgNativeCandidate($cur,$owned) {
    $rows=@(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore | Where-Object {
        $_.CompartmentId -eq $owned.CompartmentId -and $_.InstanceID -ne $owned.InstanceID -and (Test-CtgPrefix $_.DestinationPrefix $cur.FakeIp)
    } | Select-Object *,@{n='Length';e={[int]$_.DestinationPrefix.Split('/')[1]}},@{n='Cost';e={[long]$_.InterfaceMetric+[long]$_.RouteMetric}} |
        Sort-Object @{e='Length';Descending=$true},Cost)
    if(!$rows.Count){return $false}
    $top=@($rows | Where-Object {$_.Length -eq $rows[0].Length -and $_.Cost -eq $rows[0].Cost})
    return ($top.Count -eq 1 -and $top[0].InterfaceIndex -eq $cur.AdapterIndex -and $top[0].NextHop -eq $cur.NextHop)
}
function Get-CtgTaskStatus {
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $svc=New-Object -ComObject Schedule.Service
    $svc.Connect()
    try{$task=$svc.GetFolder('\').GetTask("Clash TUN Guard-$sid")}
    catch{if($_.Exception.HResult -in -2147024894,-2147024893){return 'task-missing'};return 'task-query-denied-or-unknown'}
    return Get-CtgTaskEnabledState $task
}
function Get-CtgTaskEnabledState($task){
    if(!$task){return 'task-missing'}
    if(!$task.Enabled){return 'task-disabled'}
    return 'task-enabled'
}
function Get-CtgNetworkIdentity {
    $profiles=@(Get-NetConnectionProfile -ErrorAction Stop | Sort-Object InterfaceIndex | ForEach-Object {
        '{0}/{1}/{2}' -f $_.InterfaceIndex,$_.InstanceID,$_.Name
    })
    if(!$profiles.Count){throw 'network-profile-unknown'}
    $core=@(Get-Process -Name verge-mihomo,mihomo -ErrorAction SilentlyContinue)
    if($core.Count -ne 1){throw 'core-identity-ambiguous'}
    $boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks
    $data="$boot/$($core[0].Id)/$($profiles -join '|')"
    $sha=[Security.Cryptography.SHA256]::Create()
    try{[Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($data)))}finally{$sha.Dispose()}
}
function Get-CtgFreshMapping($tun) {
    # Send an A query directly to each IPv4 DNS server configured on the TUN.
    $servers=@((Get-DnsClientServerAddress -InterfaceIndex $tun.InterfaceIndex -AddressFamily IPv4).ServerAddresses)
    if(!$servers.Count){throw 'tun-dns-unavailable'}
    $ip=Get-CtgTargetAddress
    foreach($server in $servers){
        $answer=@(Resolve-DnsName $script:CtgTarget -Type A -Server $server -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop |
            Where-Object Type -eq 'A' | Select-Object -ExpandProperty IPAddress -Unique)
        if($answer.Count -ne 1 -or $answer[0] -ne $ip){throw 'live-fakeip-mapping-mismatch'}
    }
    $ip
}
function Test-CtgLive($cur) {
    if((Get-CtgNetworkIdentity) -ne $cur.NetworkIdentity -or !(Test-ClashOn) -or (Get-CtgFreshMapping (Get-CtgMihomo)) -ne $cur.FakeIp -or (Test-CtgProxy) -ne 401){return $false}
    $a=Get-CtgMihomo
    $hop=Get-CtgBestRoute $cur.NextHop
    return (([guid]$a.InterfaceGuid) -eq [guid]$cur.AdapterId -and $a.InterfaceIndex -eq $cur.AdapterIndex -and
        $hop.InterfaceIndex -eq $cur.AdapterIndex -and $hop.NextHop -eq '0.0.0.0')
}
function New-CtgRepair($s,$cur,$plan) {
    if($s.Attempts.Count -ge 2){return 'create-hourly-limit'}
    if(!(Test-CtgLive $cur) -or (Test-CtgHealthy $cur.FakeIp)){return 'live-evidence-changed'}
    Assert-CtgPlanCurrent $plan $cur.AdapterId
    $s.Attempts+=@([datetime]::UtcNow.ToString('o'))
    Save-CtgState $statePath $s
    $r=Add-CtgTrialRoute $plan $cur.AdapterId
    Update-CtgReceipt $s $r $cur
    if(Test-CtgTrialRoute $plan $cur.AdapterId){
        $s.Owned.Verified=$true
        return 'guard-created-https-401'
    }
    $mine=Get-CtgOwned $s.Owned $cur
    if($mine){Remove-CtgTrialRoute $mine}
    return 'guard-create-https-failed'
}
function Invoke-CtgCycle($s,$current,[switch]$Apply) {
    $c=$current
    $s.Attempts=@($s.Attempts | Where-Object {$_ -and ([datetime]$_).ToUniversalTime() -gt $c.At.AddHours(-1)})
    if(!$c.TunConfirmedOn -or !$c.ClashRunning){$s.Before=$null;$s.First=$null;return 'tun-off-or-core-stopped'}
    if($c.ProxyHttp -ne 401){$s.First=$null;return 'proxy-https-failed'}
    if($c.Route -eq 'tun'){
        $s.First=$null
        if(!$c.VerifiedHttps){return 'tun-route-https-failed'}
        if(!$c.ExistingHostRoute){
            if($c.NextHopOnLink){$s.Before=$c}
            $s.Owned=$null
            return 'native-route-https-401'
        }
        $mine=Get-CtgOwned $s.Owned $c
        if(!$mine){return 'external-or-unconfirmed-host-route'}
        if(!$s.Owned.Verified){return 'unverified-receipt-await-expiry'}
        if(!$Apply -or !$c.NextHopOnLink){return 'guard-route-https-401-no-write'}
        $p=[pscustomobject]@{DestinationPrefix=$mine.DestinationPrefix;InterfaceIndex=$c.AdapterIndex;NextHop=$c.NextHop;PolicyStore='ActiveStore';ValidLifetime=[timespan]::FromMinutes(15)}
        if(!(Test-CtgLive $c) -or !(Test-CtgTrialRoute $p $c.AdapterId)){return 'guard-recheck-failed'}
        if(Test-CtgNativeCandidate $c $mine){
            $mine=Get-CtgOwned $s.Owned $c
            if(!$mine){return 'ownership-changed'}
            Remove-CtgTrialRoute $mine
            $s.Owned=$null
            $best=Get-CtgBestRoute $c.FakeIp
            if($best.InterfaceIndex -eq $c.AdapterIndex){
                if(Test-CtgHealthy $c.FakeIp){return 'native-restored-https-401'}
                return 'tun-route-https-failed'
            }
            return New-CtgRepair $s $c $p
        }
        if($mine.ValidLifetime.TotalMinutes -gt 10){return 'guard-route-https-401'}
        if($s.LastRenew -and $c.At -lt ([datetime]$s.LastRenew).ToUniversalTime().AddMinutes(5)){return 'renew-cooldown'}
        $s.LastRenew=$c.At.ToString('o')
        Save-CtgState $statePath $s
        $mine=Get-CtgOwned $s.Owned $c
        if(!$mine){return 'ownership-changed'}
        Set-NetRoute -InputObject $mine -ValidLifetime $p.ValidLifetime -PreferredLifetime $p.ValidLifetime -Confirm:$false
        $rows=@(Get-CtgActiveExact $p.DestinationPrefix)
        if($rows.Count -ne 1 -or $rows[0].InstanceID -ne $mine.InstanceID -or $rows[0].RouteMetric -ne $mine.RouteMetric -or
           [math]::Abs($rows[0].ValidLifetime.TotalSeconds-900) -gt 3){return 'renew-write-unconfirmed'}
        Update-CtgReceipt $s $rows[0] $c
        $s.Owned.Verified=Test-CtgTrialRoute $p $c.AdapterId
        if($s.Owned.Verified){return 'guard-renewed-https-401'}
        return 'renew-https-failed'
    }
    if($c.ExistingHostRoute){$s.First=$null;return 'external-or-unconfirmed-host-route'}
    if(!$c.NextHopOnLink -or !$s.Before){$s.First=$null;return 'missing-baseline-or-onlink-hop'}
    if($c.VerifiedHttps){$s.First=$null;return 'other-route-https-working'}
    if(!$s.First){$s.First=$c;return 'first-sample-no-write'}
    $first=Convert-CtgStamp $s.First
    if(($c.At-$first.At).TotalSeconds -in 0..34){return 'samples-too-close-no-write'}
    $s.First=$c
    $b=Convert-CtgStamp $s.Before
    $plan=Get-RepairPlan $b $first $c $s.Attempts.Count
    if(!$plan){
        if($s.Attempts.Count -ge 2){return 'create-hourly-limit'}
        if(($c.At-$first.At).TotalSeconds -gt 660){return 'first-sample-expired'}
        if($b.FakeIp -ne $c.FakeIp -or $first.FakeIp -ne $c.FakeIp){return 'fakeip-mapping-changed'}
        return 'identity-or-baseline-rejected'
    }
    if(!$Apply){return 'repair-plan-ready-preview-no-write'}
    New-CtgRepair $s $c $plan
}
$statePath=Join-Path $PSScriptRoot 'repair-shadow-state.clixml.json'
if($Mode -eq 'Preview'){Get-CtgTaskStatus}
if($Mode -eq 'SelfTest'){. (Join-Path $PSScriptRoot 'SelfTest.ps1');return}
$m=[Threading.Mutex]::new($false,'Local\ClashTunGuardRepairCandidate')
$lock=$false
try {
    try{$lock=$m.WaitOne(0)}catch [Threading.AbandonedMutexException]{$lock=$true}
    if(!$lock){'busy-no-write';return}
    $s=[pscustomobject]@{Before=$null;First=$null;Attempts=@()}
    if(Test-Path -LiteralPath $statePath){$s=Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json}
    foreach($field in 'Owned','LastRenew'){if(!$s.PSObject.Properties[$field]){$s | Add-Member NoteProperty $field $null}}
    if(!(Test-ClashOn)){
        $s.First=$null;$s.Before=$null;if($Mode -eq 'Repair'){Save-CtgState $statePath $s};'tun-off-no-write';return
    }
    $a=Get-CtgMihomo
    $ip=Get-CtgFreshMapping $a
    $r=Get-CtgBestRoute $ip
    $healthy=$r.InterfaceIndex -eq $a.InterfaceIndex
    $b=Convert-CtgStamp $s.Before
    $nh=if($healthy){$r.NextHop}elseif($b){$b.NextHop}else{$null}
    $onLink=$false
    if($nh -and $nh -ne '0.0.0.0'){$hop=Get-CtgBestRoute $nh;$onLink=$hop.InterfaceIndex -eq $a.InterfaceIndex -and $hop.NextHop -eq '0.0.0.0'}
    $cur=[pscustomobject]@{At=[datetime]::UtcNow;AdapterId=[string]$a.InterfaceGuid;AdapterIndex=[int]$a.InterfaceIndex;NextHop=$nh
        NetworkIdentity=(Get-CtgNetworkIdentity);FakeIp=$ip;VerifiedHttps=(Test-CtgHealthy $ip);ExistingHostRoute=[bool]@(Get-CtgActiveExact "$ip/32").Count
        NextHopOnLink=$onLink;Route=$(if($healthy){'tun'}else{'other'});ClashRunning=$true;TunConfirmedOn=$true;AdapterUp=$true
        ProxyHttp=(Test-CtgProxy)}
    $result=Invoke-CtgCycle $s $cur -Apply:($Mode -eq 'Repair')
    if($Mode -eq 'Repair'){Save-CtgState $statePath $s}
    $result
}finally{if($lock){$m.ReleaseMutex()};$m.Dispose()}
