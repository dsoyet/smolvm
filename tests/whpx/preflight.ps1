#Requires -Version 7.0
# Read-only inventory. Never open the live machine database or probe an agent.
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Windows is required.' }

if (-not ('WhpxInventory' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WhpxInventory {
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GetSystemCpuSetInformation(byte[] buffer, uint length,
        out uint bytes, IntPtr process, uint flags);
    [DllImport("WinHvPlatform.dll")]
    public static extern int WHvGetCapability(uint code, out int present, uint length, out uint bytes);
}
'@
}

function Get-CpuTopology {
    # SYSTEM_CPU_SET_INFORMATION is a variable-length array. Keep both the
    # physical core and logical processor so SMT siblings are counted once.
    [uint32]$size = 0
    $null = [WhpxInventory]::GetSystemCpuSetInformation($null, 0, [ref]$size, [IntPtr]::Zero, 0)
    $buffer = [byte[]]::new($size)
    if (-not [WhpxInventory]::GetSystemCpuSetInformation($buffer, $size, [ref]$size, [IntPtr]::Zero, 0)) {
        throw [ComponentModel.Win32Exception]::new([Runtime.InteropServices.Marshal]::GetLastWin32Error())
    }
    $logical = for ($i = 0; $i -lt $size; $i += $length) {
        $length = [BitConverter]::ToUInt32($buffer, $i)
        if ($length -lt 20 -or $i + $length -gt $size) { throw 'Invalid CPU set record.' }
        if ([BitConverter]::ToUInt32($buffer, $i + 4) -eq 0) {
            [pscustomobject]@{
                group = [BitConverter]::ToUInt16($buffer, $i + 12)
                logical = $buffer[$i + 14]
                core = $buffer[$i + 15]
                efficiencyClass = $buffer[$i + 18]
            }
        }
    }
    $classes = @($logical | Group-Object efficiencyClass | Sort-Object { [int]$_.Name })
    foreach ($class in $classes) {
        [pscustomobject]@{
            efficiencyClass = [int]$class.Name
            type = if ($classes.Count -eq 2) { if ($class -eq $classes[0]) { 'E' } else { 'P' } }
            cores = ($class.Group | Group-Object group, core).Count
            logicalProcessors = @($class.Group | ForEach-Object { "$($_.group)/$($_.logical)" })
        }
    }
}

function Get-InstalledSmolvm {
    $command = Get-Command smolvm.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { return }
    $exe = $command.Source
    $shim = [IO.Path]::ChangeExtension($exe, '.shim')
    if ((Test-Path -LiteralPath $shim) -and (Get-Content -LiteralPath $shim -Raw) -match '(?m)^path = "([^"]+)"') {
        $exe = $Matches[1]
    }
    $folder = Split-Path -Parent $exe
    $manifest = Join-Path $folder 'scoop-manifest.json'
    $state = if ($env:SMOLVM_DATA_DIR) { $env:SMOLVM_DATA_DIR } else { $env:LOCALAPPDATA }
    $machines = Join-Path $state 'smolvm/vms'
    [pscustomobject]@{
        path = $exe
        version = if (Test-Path -LiteralPath $manifest) {
            (Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json).version
        } else { (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion }
        state = $state
        machineDirectories = @(Get-ChildItem -LiteralPath $machines -Directory -ErrorAction SilentlyContinue |
            Where-Object Name -Match '^[0-9a-f]{16}$' | Select-Object -ExpandProperty Name)
        files = @(foreach ($file in 'smolvm.exe', 'krun.dll', 'libkrunfw.dll', 'agent-rootfs.tar.gz') {
            $path = Join-Path $folder $file
            if (Test-Path -LiteralPath $path) { Get-FileHash -LiteralPath $path | Select-Object Path, Hash }
        })
    }
}

$os = Get-CimInstance Win32_OperatingSystem
$build = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$computer = Get-CimInstance Win32_ComputerSystem
$feature = Get-CimInstance Win32_OptionalFeature -Filter "Name='HypervisorPlatform'"
$whp = [ordered]@{ installState = $feature.InstallState; hypervisorPresent = $computer.HypervisorPresent }
try {
    # WHvCapabilityCodeHypervisorPresent. A running hypervisor alone does
    # not tell us whether WHP is available to this user.
    [int]$present = 0
    [uint32]$written = 0
    $hr = [WhpxInventory]::WHvGetCapability(0, [ref]$present, 4, [ref]$written)
    $whp.hresult = '0x{0:X8}' -f $hr
    if ($hr -eq 0 -and $written -eq 4) { $whp.whpHypervisorPresent = [bool]$present }
} catch { $whp.error = $_.Exception.Message }
$memory = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
$vmProcesses = Get-CimInstance Win32_Process | Where-Object Name -Match '^(smolvm|smol-vmm|vmwp|qemu-system-.*|VirtualBoxVM|vmware-vmx|winq)\.exe$|^vmmem'
$hyperV = try {
    @(Get-CimInstance -Namespace root/virtualization/v2 -ClassName Msvm_ComputerSystem -Filter 'EnabledState=2' |
        Where-Object Name -NE $computer.Name | Select-Object Name, ElementName, EnabledState)
} catch { @{ unavailable = $_.Exception.Message } }

[ordered]@{
    utc = [DateTime]::UtcNow.ToString('o')
    computer = $computer.Name
    windows = @{ name = $os.Caption; version = $os.Version; release = $build.DisplayVersion; build = $os.BuildNumber; ubr = $build.UBR }
    whp = $whp
    cpu = @(Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, NumberOfLogicalProcessors)
    topology = @(Get-CpuTopology)
    memory = @{
        installedBytes = (Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum
        physicalBytes = $computer.TotalPhysicalMemory
        availableBytes = $memory.AvailableBytes
        committedBytes = $memory.CommittedBytes
        commitLimit = $memory.CommitLimit
        automaticPagefile = $computer.AutomaticManagedPagefile
        pagefileSettingsMiB = @(Get-CimInstance Win32_PageFileSetting | Select-Object Name, InitialSize, MaximumSize)
        pagefileUsageMiB = @(Get-CimInstance Win32_PageFileUsage | Select-Object Name, AllocatedBaseSize, CurrentUsage, PeakUsage)
    }
    drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Select-Object DeviceID, FileSystem, Size, FreeSpace)
    powerScheme = (powercfg.exe /getactivescheme | Out-String).Trim()
    smolvm = Get-InstalledSmolvm
    hyperV = $hyperV
    vmProcesses = @(foreach ($p in $vmProcesses) {
        # Never retain command lines, which may contain credentials.
        [pscustomobject]@{
            pid = $p.ProcessId
            name = $p.Name
            path = $p.ExecutablePath
            created = $p.CreationDate
            smolvmBoot = $p.CommandLine -match '\s_boot-vm(-owned)?\s'
            modules = @(if ($p.Name -in 'smolvm.exe','smol-vmm.exe') {
                (Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue).Modules |
                    Where-Object ModuleName -In 'krun.dll', 'libkrunfw.dll' | Select-Object -ExpandProperty FileName
            })
        }
    })
} | ConvertTo-Json -Depth 8
