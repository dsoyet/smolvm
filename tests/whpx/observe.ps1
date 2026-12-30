#Requires -Version 7.0
# Dot-source once per runner. The caller pins the VMM's handle before sampling.
if (-not ('WhpxProcess' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WhpxProcess {
    [DllImport("dbghelp.dll", SetLastError=true)]
    public static extern bool MiniDumpWriteDump(IntPtr process, uint pid,
        Microsoft.Win32.SafeHandles.SafeFileHandle file, uint type,
        IntPtr exception, IntPtr streams, IntPtr callback);
    [DllImport("kernel32.dll")]
    static extern IntPtr OpenThread(uint access, bool inherit, uint tid);
    [DllImport("kernel32.dll")]
    static extern int GetThreadDescription(IntPtr thread, out IntPtr name);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr address);
    [DllImport("kernel32.dll")]
    public static extern bool GetProcessIoCounters(IntPtr process, [Out] ulong[] counters);
    [DllImport("psapi.dll")]
    public static extern bool GetProcessMemoryInfo(IntPtr process, [Out] uint[] counters, uint size);

    public static string ThreadName(uint id) {
        IntPtr thread = OpenThread(0x0800, false, id); // THREAD_QUERY_LIMITED_INFORMATION
        if (thread == IntPtr.Zero) return null;
        IntPtr name = IntPtr.Zero;
        try {
            return GetThreadDescription(thread, out name) >= 0 ? Marshal.PtrToStringUni(name) : null;
        } finally {
            if (name != IntPtr.Zero) LocalFree(name);
            CloseHandle(thread);
        }
    }
}
'@
}

function Save-LabStacks([Diagnostics.Process]$Vmm, [string]$File) {
    # Only the retained handle from Start-Lab. Include thread info, no full RAM.
    $stream = [IO.File]::Open($File, 'CreateNew', 'Write', 'None')
    try {
        if (![WhpxProcess]::MiniDumpWriteDump($Vmm.Handle, $Vmm.Id, $stream.SafeFileHandle,
                0x1000, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw [ComponentModel.Win32Exception]::new([Runtime.InteropServices.Marshal]::GetLastWin32Error())
        }
    } finally { $stream.Dispose() }
}

$script:whpxPrevious = @{}
$script:whpxCounters = @{
    availableBytes = [Diagnostics.PerformanceCounter]::new('Memory', 'Available Bytes')
    committedBytes = [Diagnostics.PerformanceCounter]::new('Memory', 'Committed Bytes')
    commitLimit = [Diagnostics.PerformanceCounter]::new('Memory', 'Commit Limit')
    cpuPercent = [Diagnostics.PerformanceCounter]::new('Processor', '% Processor Time', '_Total')
    pageFaultsPerSec = [Diagnostics.PerformanceCounter]::new('Memory', 'Page Faults/sec')
    diskReadBytesPerSec = [Diagnostics.PerformanceCounter]::new('PhysicalDisk', 'Disk Read Bytes/sec', '_Total')
    diskWriteBytesPerSec = [Diagnostics.PerformanceCounter]::new('PhysicalDisk', 'Disk Write Bytes/sec', '_Total')
    diskSecondsPerTransfer = [Diagnostics.PerformanceCounter]::new('PhysicalDisk', 'Avg. Disk sec/Transfer', '_Total')
}
$script:whpxFirstSample = $true

function Get-HostSample {
    param([Parameter(Mandatory)][Diagnostics.Process]$Vmm)

    $sample = [ordered]@{
        utc = [DateTime]::UtcNow.ToString('o')
        pid = $Vmm.Id
        exitCode = $null
        errors = @()
    }
    foreach ($key in $script:whpxCounters.Keys) {
        $counter = $script:whpxCounters[$key]
        try {
            if ($key -in 'availableBytes','committedBytes','commitLimit') {
                $sample[$key] = $counter.RawValue
            } else {
                $value = $counter.NextValue()
                # A rate has no meaning until the second measurement.
                $sample[$key] = if (-not $script:whpxFirstSample) { $value }
            }
        } catch {
            $sample[$key] = $null
            $sample.errors += "$key $($_.Exception.Message)"
        }
    }
    $script:whpxFirstSample = $false

    try {
        $Vmm.Refresh()
        if (-not $Vmm.HasExited) {
            $now = [Diagnostics.Stopwatch]::GetTimestamp()
            $identity = $Vmm.StartTime.ToFileTimeUtc()
            $previous = $script:whpxPrevious[$Vmm.Id]
            $same = $previous -and $previous.identity -eq $identity
            $cpu = $Vmm.TotalProcessorTime.TotalMilliseconds
            $sample.startFileTime = $identity
            $sample.processCpuMs = $cpu
            # 100% denotes one occupied logical processor for VMM and threads.
            $sample.processCpuPercent = if ($same) {
                $elapsed = ($now - $previous.ticks) * 1000.0 / [Diagnostics.Stopwatch]::Frequency
                [Math]::Round(($cpu - $previous.cpu) * 100.0 / $elapsed, 2)
            }
            $sample.handles = $Vmm.HandleCount
            $sample.workingSetBytes = $Vmm.WorkingSet64
            $sample.privateBytes = $Vmm.PrivateMemorySize64
            $io = [uint64[]]::new(6) # IO_COUNTERS
            if ([WhpxProcess]::GetProcessIoCounters($Vmm.Handle, $io)) {
                $sample.processReadBytes = $io[3]
                $sample.processWriteBytes = $io[4]
            }
            $memory = [uint32[]]::new(18) # 72-byte PROCESS_MEMORY_COUNTERS on x64
            if ([WhpxProcess]::GetProcessMemoryInfo($Vmm.Handle, $memory, 72)) {
                $sample.processPageFaults = $memory[1]
            }
            $current = @{}
            $sample.threadCount = $Vmm.Threads.Count
            $sample.threads = @(foreach ($thread in $Vmm.Threads) {
                try {
                    $tid = $thread.Id
                    $creation = $thread.StartTime.ToFileTimeUtc()
                    $ms = $thread.TotalProcessorTime.TotalMilliseconds
                    $last = if ($same) { $previous.threads[$tid] }
                    $reused = $last -and $last.creation -eq $creation
                    $name = if ($reused -and $last.name) { $last.name } else { [WhpxProcess]::ThreadName($tid) }
                    $current[$tid] = @{ creation = $creation; cpu = $ms; name = $name }
                    [pscustomobject]@{
                        id = $tid
                        name = $name
                        state = $thread.ThreadState.ToString()
                        wait = if ($thread.ThreadState -eq 'Wait') { $thread.WaitReason.ToString() }
                        cpuMs = $ms
                        kernelMs = $thread.PrivilegedProcessorTime.TotalMilliseconds
                        userMs = $thread.UserProcessorTime.TotalMilliseconds
                        cpuPercent = if ($reused) { [Math]::Round(($ms - $last.cpu) * 100.0 / $elapsed, 2) }
                    }
                } catch {
                    # A short-lived worker can exit between enumeration and sampling.
                    $sample.errors += "Thread $($thread.Id) $($_.Exception.Message)"
                }
            })
            $script:whpxPrevious[$Vmm.Id] = @{ identity = $identity; ticks = $now; cpu = $cpu; threads = $current }
        }
    } catch { $sample.errors += $_.Exception.Message }
    $sample.exited = $Vmm.HasExited
    if ($sample.exited) {
        $sample.exitCode = $Vmm.ExitCode
        $sample.exitHex = '0x{0:X8}' -f $Vmm.ExitCode
        $script:whpxPrevious.Remove($Vmm.Id)
    }
    [pscustomobject]$sample
}

function Save-HostEvents {
    param([Parameter(Mandatory)][datetime]$Since, [Parameter(Mandatory)][string]$Directory)

    $end = Get-Date
    $logs = @('Application','System') + @(Get-WinEvent -ListLog 'Microsoft-Windows-Hyper-V-*','Microsoft-Windows-WER*' -ErrorAction SilentlyContinue |
        Where-Object IsEnabled | Select-Object -ExpandProperty LogName)
    $events = foreach ($log in $logs) {
        try {
            $filter = @{ LogName = $log; StartTime = $Since; EndTime = $end }
            if ($log -in 'Application','System') { $filter.Level = @(1,2,3,4) }
            Get-WinEvent -FilterHashtable $filter -ErrorAction Stop | Where-Object {
                # Application includes informational Windows Error Reporting records.
                if ($log -in 'Application','System') {
                    $_.ProviderName -match 'Hyper-V|Resource-Exhaustion|^disk$|Ntfs|storport|WHEA' -or
                    $_.Message -match 'smolvm|krun(fw)?\.dll|WinHvPlatform|smol-vmm'
                } else { $true }
            } | Select-Object TimeCreated, LogName, ProviderName, Id, RecordId, Level, Message
        } catch {
            if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') {
                [pscustomobject]@{ LogName = $log; error = $_.Exception.Message }
            }
        }
    }
    [IO.Directory]::CreateDirectory($Directory) | Out-Null
    @{ since = $Since; until = $end; logs = $logs; events = @($events) } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $Directory 'events.json') -Encoding utf8
}
