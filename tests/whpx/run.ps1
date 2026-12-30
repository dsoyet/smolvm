#Requires -Version 7.4
# Run in a fresh pwsh -NoProfile process. Each invocation owns one new state tree.
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][ValidateSet('idle','single','cpu','memory','disk','files','network','agent','mixed','lifecycle')][string]$Mode,
    [ValidateRange(1,16)][int]$Cpus = 4,
    [ValidateRange(512,8192)][int]$Memory = 2048,
    [ValidateRange(1,86400)][int]$Seconds = 600,
    [ValidateRange(1,1000)][int]$Cycles = 100,
    [switch]$WhpStats,
    [switch]$DumpOnFailure
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/observe.ps1"
$Bundle = (Resolve-Path -LiteralPath $Bundle).Path
$exe = Join-Path $Bundle smolvm.exe
if (!(Test-Path $exe) -or ![IO.Path]::IsPathFullyQualified($Root) -or $Root -notmatch '^[A-Za-z]:\\[\w\\.-]+$') {
    throw 'Use an extracted bundle and a short absolute local run path without spaces'
}
$Root = [IO.Path]::GetFullPath($Root)
$disk = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Root))
function Assert-Headroom($sample, $extra = 0) {
    if ($disk.AvailableFreeSpace -lt 16GB -or $sample.availableBytes -lt (8GB+$extra) -or
        ($sample.commitLimit - $sample.committedBytes) -lt (8GB+$extra)) { throw 'Host resource guard' }
}
Assert-Headroom (Get-HostSample -Vmm (Get-Process -Id $PID)) ($Memory * 1MB)
New-Item -ItemType Directory -Path $Root | Out-Null
$probe = "$Root\probe"
New-Item -ItemType Directory -Path $probe | Out-Null
[IO.File]::WriteAllText("$probe\load.sh", [IO.File]::ReadAllText("$PSScriptRoot\guest\load.sh").Replace([string][char]13,''))
Get-ChildItem Env:SMOLVM_* | Remove-Item
$env:RUST_LOG = 'off,krun_vmm::windows::vstate=error'
$env:DOCKER_CONFIG = "$Root\docker"
$env:SMOLVM_USAGE_DIR = "$Root\usage"
$env:SMOLVM_DATA_DIR = "$Root\s"
$env:SMOLVM_LIB_DIR = $Bundle
$env:SMOLVM_AGENT_ROOTFS_TAR = "$Bundle\agent-rootfs.tar.gz"
if ($WhpStats -or $DumpOnFailure) {
    $env:RUST_LOG += ',krun_whp=error,krun_devices::legacy::ioapic_whp=error'
}
if ($WhpStats) { $env:SMOLVM_WHP_STATS = $Root }
$name = 'lab' + [guid]::NewGuid().ToString('N').Substring(0,8)
$since = Get-Date
$network = $Mode -in 'network','mixed'
$config = @('--cpus',$Cpus,'--mem',$Memory,'--storage',2,'--overlay',1,'-v',"${probe}:/probe")
if ($network) {
    Add-Type -Path "$PSScriptRoot\EchoLoad.cs"
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
    $config += @('-p',"${port}:8080")
}
$hashes = @{}
foreach ($file in 'smolvm.exe','krun.dll','libkrunfw.dll','agent-rootfs.tar.gz') {
    $hashes[$file] = (Get-FileHash "$Bundle\$file").Hash
}
$summary = [ordered]@{
    start = $since; name = $name; mode = $Mode; seconds = $Seconds; config = $config
    stats = $WhpStats.IsPresent; bundle = $Bundle; hashes = $hashes
    status = 'FAIL'; cycles = 0; stalls = 0; cause = 'Unknown'
}
function Write-Record($file, $value) {
    $value | ConvertTo-Json -Compress -Depth 8 | Add-Content -LiteralPath "$Root\$file.jsonl"
}
function Start-Cli($label, [string[]]$arguments) {
    $p = Start-Process $exe -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput "$Root\$label.out" -RedirectStandardError "$Root\$label.err"
    $null = $p.Handle
    $p
}
function Invoke-Machine($verb, [string[]]$options = @()) {
    $p = Start-Cli $verb (@('machine',$verb,'--name',$name) + $options)
    try {
        if (!$p.WaitForExit(180000)) { throw "$verb timed out" }
        if ($p.ExitCode) { throw "$verb failed ($($p.ExitCode)) $(Get-Content "$Root\$verb.err" -Raw)" }
        (Get-Content "$Root\$verb.out" -Raw)?.Trim()
    } finally { $p.Dispose() }
}
function Start-Lab {
    Invoke-Machine start | Out-Null
    $idFile = Get-Content -LiteralPath "$vmDir\agent.pid"
    $v = Get-Process -Id $idFile[0]
    $null = $v.Handle
    if ($v.StartTime.ToFileTimeUtc() -ne [long]$idFile[1]) { throw 'PID reuse' }
    $modules = @($v.Modules | Where-Object ModuleName -in 'krun.dll','libkrunfw.dll' | ForEach-Object FileName)
    if ($modules.Count -ne 2) { throw 'Missing VMM modules' }
    foreach ($path in @($v.Path) + $modules) {
        if ((Get-FileHash -LiteralPath $path).Hash -ne $hashes[[IO.Path]::GetFileName($path)]) { throw "Unexpected module $path" }
    }
    Write-Record boots @{ pid=$v.Id; created=$idFile[1]; modules=$modules; exe=$v.Path; utc=[datetime]::UtcNow }
    $v
}
function Stop-Lab {
    if ($vmm.HasExited) { throw 'F01: VMM exited before stop' }
    $requested = [datetime]::UtcNow
    Invoke-Machine stop | Out-Null
    if (!$vmm.WaitForExit(10000)) { throw 'VMM still running after stop' }
    Write-Record stops @{ pid=$vmm.Id; requested=$requested; exitCode=$vmm.ExitCode; exited=$vmm.ExitTime }
    $vmm.Dispose()
}
function Read-Probe($file) {
    # Allow atomic replacement while reading a live VirtIO-FS mount.
    try {
        $stream = [IO.File]::Open("$probe\$file",'Open','Read','ReadWrite, Delete')
        $reader = [IO.StreamReader]::new($stream)
        try { $reader.ReadToEnd().Trim() } finally { $reader.Dispose() }
    } catch [IO.IOException] { return $null }
}
function Measure-Load {
    $load = Start-Cli load @('machine','exec','--name',$name,'--','sh','/probe/load.sh',$Mode,$Cpus,$Memory)
    $pending = @{}
    $times = [Collections.Generic.List[double]]::new()
    $keys = switch ($Mode) {
        single { 'cpu1' }
        cpu { 1..$Cpus | ForEach-Object { "cpu$_" } }
        mixed { 'disk';'memory';'tcp';1..$Cpus | ForEach-Object { "cpu$_" } }
        network { 'tcp' }
        default { $Mode }
    }
    $previous = @{}
    $changed = @{}
    $gaps = @{}
    $failures = 0
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $due = 0
    $channels = if ($Mode -eq 'agent') { 4 } else { 1 }
    try {
        do {
            $now = $clock.Elapsed.TotalSeconds
            $sample = Get-HostSample -Vmm $vmm
            $tick = Read-Probe tick
            $values = @{tick=$tick}
            foreach ($line in ((Read-Probe progress) -split '\n')) {
                if ($line -match '^(\w+)=(\d+)$') { $values[$Matches[1]] = [long]$Matches[2] }
            }
            if ($network -and !$echo -and $values.Count -gt 1) { $echo = [EchoLoad]::new($port) }
            if ($echo) {
                $values.tcp = $echo.Bytes
                if ($echo.Completion.IsFaulted) { throw $echo.Completion.Exception }
            }
            $record = @{elapsed=$now; hostSample=$sample; progress=$values}
            if ($WhpStats) {
                # The VMM overwrites counters in place. A partial read is
                # missing evidence, never a zero exit rate.
                $record.exits = @{}
                for ($cpu=0; $cpu -lt $Cpus; $cpu++) {
                    $path = "$Root\whp-$($vmm.Id)-vcpu$cpu.txt"
                    $line = Get-Content -LiteralPath $path -TotalCount 1 -ErrorAction SilentlyContinue
                    if ($line -match "^vcpu $cpu total (\d+)$" -and [long]$Matches[1] % 500 -eq 0) {
                        $record.exits[$cpu.ToString()] = [long]$Matches[1]
                    }
                }
            }
            if ($network -and $due % 5 -eq 0) {
                $tcp = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties()
                $record.timeWait = @($tcp.GetActiveTcpConnections() | Where-Object {
                    $_.RemoteEndPoint.Port -eq $port -and $_.State -eq 'TimeWait'
                }).Count
            }
            if ($due % 5 -eq 0) { $record.guest = Read-Probe guest }
            Write-Record samples $record
            if ($record.timeWait -ge 4096) { throw 'Host ephemeral port guard' }
            if ($sample.exited) { throw "F01: VMM exited $($sample.exitHex)" }
            if ($load.HasExited) { throw "Workload CLI exited $($load.ExitCode)" }
            Assert-Headroom $sample
            $stuck = @()
            foreach ($key in @('tick') + $keys) {
                $gap = $now - $changed[$key]
                $gaps[$key] = [Math]::Max([double]$gaps[$key],$gap)
                if ($values[$key] -and [double]$values[$key] -gt [double]$previous[$key]) {
                    $changed[$key] = $now
                    $previous[$key] = $values[$key]
                }
                if ($gap -ge 10) { $stuck += $key }
            }
            if ($stuck.Count) {
                $summary.stalls++
                throw "No progress for at least 10 seconds on $($stuck -join ', ')"
            }
            if ($now -ge $Seconds) { break }
            for ($slot=0; $slot -lt $channels; $slot++) {
                $command = if ($slot -eq 3) { @('sh','/probe/load.sh','output') } else { @('echo','alive') }
                $pending[$slot] = Start-Cli "agent$slot" (@('machine','exec','--name',$name,'--') + $command)
            }
            $ok = $true
            foreach ($slot in @($pending.Keys)) {
                $p = $pending[$slot]
                if (!$p.WaitForExit([Math]::Max(0,4000-[int]((Get-Date)-$p.StartTime).TotalMilliseconds))) {
                    $p.Kill()
                    $p.WaitForExit()
                }
                $ms = ($p.ExitTime - $p.StartTime).TotalMilliseconds
                $valid = $p.ExitCode -eq 0 -and $(if ($slot -eq 3) {
                    (Get-Item "$Root\agent$slot.out").Length -eq 262144 -and
                    (Get-Item "$Root\agent$slot.err").Length -eq 262144
                } else { (Get-Content "$Root\agent$slot.out" -Raw)?.Trim() -eq 'alive' })
                Write-Record requests @{elapsed=$now; slot=$slot; ms=$ms; ok=$valid; exit=$p.ExitCode}
                if ($valid) { $times.Add($ms) } else { $ok=$false; $summary.stalls++ }
                $p.Dispose()
                $pending.Remove($slot)
            }
            $failures = if ($ok) { 0 } else { $failures+1 }
            if ($failures -ge 3) { throw 'Three consecutive agent request failures' }
            $due = [Math]::Max($due + 1,[Math]::Ceiling($clock.Elapsed.TotalSeconds))
            Start-Sleep -Milliseconds ([Math]::Max(0,[int](1000*($due-$clock.Elapsed.TotalSeconds))))
        } while ($true)
        if ($summary.stalls -or !$times.Count) { throw 'Failed probe(s)' }
        foreach ($key in @('tick') + $keys) { if (!$previous[$key]) { throw "Missing $key" } }
    } catch {
        $loadFailed = $true
        throw
    } finally {
        $summary.elapsed = $clock.Elapsed.TotalSeconds
        $summary.progress = $previous
        $summary.maxGapSeconds = $gaps
        $summary.responses = $times.Count
        $times.Sort()
        if ($times.Count) {
            foreach ($q in 50,95,99) { $summary["p${q}Ms"] = $times[[Math]::Ceiling($times.Count*$q/100)-1] }
        }
        if ($echo) {
            try { $echo.Dispose() } catch {
                if (!$loadFailed) { throw }
                $summary.echoStopError = $_.Exception.Message
            }
        }
    }
}
try {
    Invoke-Machine create $config | Out-Null
    $vmDir = Invoke-Machine data-dir
    if (!(Split-Path $vmDir -Parent).Equals("$Root\s\smolvm\vms",[StringComparison]::OrdinalIgnoreCase)) { throw 'State isolation failed' }
    $vmm = Start-Lab
    $agent = @(Get-ChildItem "$Root\s\smolvm\rootfs" -Recurse -File -Filter smolvm-agent)
    if ($agent.Count -ne 1) { throw 'Expected one agent' }
    $hashes.agent = (Get-FileHash $agent[0].FullName).Hash
    $summary.kernel = Invoke-Machine exec @('--','uname','-a')
    if ($DumpOnFailure) {
        Invoke-Machine exec @('--','sh','/probe/load.sh','symbols') | Out-Null
    }
    Invoke-Machine exec @('--','dd','if=/dev/urandom','of=/workspace/check','bs=1M','count=4','conv=fsync') | Out-Null
    $expected = Invoke-Machine exec @('--','sha256sum','/workspace/check')
    if ($expected -notmatch '^[0-9a-f]{64} ') { throw 'Invalid initial digest' }
    if ($Mode -ne 'lifecycle') { Measure-Load; $Cycles=1 }
    for ($i=0; $i -lt $Cycles; $i++) {
        Assert-Headroom (Get-HostSample -Vmm $vmm)
        Stop-Lab
        $vmm = $null
        $vmm = Start-Lab
        if ((Invoke-Machine exec @('--','sha256sum','/workspace/check')) -ne $expected) { throw 'F10: persistence mismatch' }
        $summary.cycles++
    }
    Stop-Lab
    $vmm = $null
    Invoke-Machine delete @('-f') | Out-Null
    $summary.status = 'PASS'
    $summary.cause = 'User Requested Stop'
} catch {
    $summary.failureTime = [datetime]::UtcNow
    $summary.error = $_.Exception.Message
    $summary.location = $_.ScriptStackTrace
    if ($vmm) {
        if ($DumpOnFailure -and !$vmm.HasExited) {
            try { Save-LabStacks $vmm "$Root\vmm.dmp" } catch { $summary.dumpError = $_.Exception.Message }
        }
        # The case has already failed. Keep observing for delayed kernel messages.
        $post = if ($DumpOnFailure -and !$vmm.HasExited -and $summary.stalls) { 30 } else { 3 }
        1..$post | ForEach-Object {
            Write-Record failure @{hostSample=(Get-HostSample -Vmm $vmm);tick=(Read-Probe tick);progress=(Read-Probe progress);guest=(Read-Probe guest)}
            if ($WhpStats) {
                $index = $_
                Get-ChildItem -LiteralPath $Root -Filter "whp-$($vmm.Id)-vcpu*.txt" |
                    ForEach-Object { Copy-Item $_.FullName "$Root\failure-$index-$($_.Name)" -ErrorAction Continue }
            }
            Start-Sleep 1
        }
        if ($DumpOnFailure -and !$vmm.HasExited -and $summary.stalls) {
            try {
                . "$PSScriptRoot/capture.ps1"
                Save-LabRegisters -Vmm $vmm -Directory $Root -VmDir $vmDir
            } catch { $summary.captureError = $_.Exception.Message }
        }
    }
    if ($vmDir -and (Test-Path -LiteralPath $vmDir)) { Copy-Item "$vmDir\*.log" $Root -ErrorAction SilentlyContinue }
    if ($vmm -and $vmm.HasExited) {
        $summary.exitCode = $vmm.ExitCode
        $summary.cause = 'Unexpected Process Exit'
        $startup = Get-Content "$Root\agent-startup-error.log" -Raw -ErrorAction SilentlyContinue
        $console = Get-Content "$Root\agent-console.log" -Raw -ErrorAction SilentlyContinue
        if ($startup -match 'WHP vCPU \d+ (fatal exit|run error|WHvRunVirtualProcessor failed)') {
            $summary.cause = 'WHPX Fatal Error'
            if ($startup -match 'VirtualAlloc\(MEM_COMMIT\) failed.*os error 1455\)') {
                $summary.cause = 'Host Resource Exhaustion'
            }
        } elseif ($console -match 'Kernel panic - not syncing:') {
            $summary.cause = 'Guest Kernel Panic'
        } elseif (('0x{0:X8}' -f $vmm.ExitCode) -in '0xC0000005','0xC0000409','0xC000001D') {
            $summary.cause = 'VMM Crash'
        }
    } elseif ($vmm) {
        # Capture the fault first. Preserve disks, even when graceful stop fails.
        try { Stop-Lab } catch { $summary.stopError = $_.Exception.Message }
    }
    Save-HostEvents -Since $since -Directory $Root
    throw
} finally {
    $summary.end = Get-Date
    $summary | ConvertTo-Json -Depth 6 | Set-Content "$Root\result.json"
    Get-Content "$Root\result.json" -Raw
}
