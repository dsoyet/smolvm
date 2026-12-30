#Requires -Version 7.4
# Failure-only. A successful SAVE leaves this disposable VM paused. Keep the
# entire capture local: the memory image contains the contents of guest RAM.

function Read-LabRegisters([string]$Path) {
    # VmCheckpoint::serialize -> VcpuState::serialize -> WhpVcpuState::to_bytes.
    # Windows VM state is a reference clock and PIT. Register IDs are WHV_REGISTER_NAME.
    $names = @{
        4='rsp'; 5='rbp'; 16='rip'; 17='rflags'; 29='cr2'; 30='cr3'; 32='cr8'; 8201='lstar'
        (-2147483648)='pendingInterruption'; (-2147483647)='interruptState'
        (-2147483646)='pendingEvent'; (-2147483644)='deliverabilityNotifications'
    }
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt32() -ne 16) { throw 'Unexpected Windows VM section' }
        $reader.BaseStream.Position += 16
        $count = $reader.ReadUInt32()
        if (!$count -or $count -gt 255) { throw 'Invalid vCPU count' }
        for ($i = 0; $i -lt $count; $i++) {
            $size = $reader.ReadUInt32()
            $end = $reader.BaseStream.Position + $size
            $registers = $reader.ReadUInt32()
            if ($end -gt $reader.BaseStream.Length -or $registers -gt 512 -or (12 + $registers * 20) -gt $size) {
                throw 'Truncated or invalid vCPU state'
            }
            $row = [ordered]@{ vcpu=$i }
            for ($j = 0; $j -lt $registers; $j++) {
                $id = $reader.ReadInt32()
                $lo = $reader.ReadUInt64()
                $hi = $reader.ReadUInt64()
                if ($names.ContainsKey($id)) { $row[$names[$id]] = '0x{0:X16}' -f $lo }
                if ($id -eq 17) { $row.interruptsEnabled = [bool]($lo -band 0x200) }
                if ($id -eq 19) { $row.csSelector = '0x{0:X4}' -f (($hi -shr 32) -band 0xffff) }
            }
            if (!$row.rip) { throw "Missing RIP for vCPU $i" }
            $reader.BaseStream.Position = $end
            [pscustomobject]$row
        }
    } finally { $reader.Dispose() }
}

function Invoke-LabControl([Diagnostics.Process]$Vmm, [uint16]$Port, [string]$Command, [int]$TimeoutMs) {
    # Verify the loopback listener and then the exact established connection,
    # so a stale control.sock cannot send a command to another process.
    $filter = "LocalAddress='127.0.0.1' AND LocalPort=$Port AND OwningProcess=$($Vmm.Id)"
    $query = @{ Namespace='root/StandardCimv2'; ClassName='MSFT_NetTCPConnection'; OperationTimeoutSec=2; ErrorAction='Stop' }
    if ($Vmm.HasExited -or !(Get-CimInstance @query -Filter "$filter AND State=2")) {
        throw 'VMM does not own the control listener'
    }
    $client = [Net.Sockets.TcpClient]::new()
    $limit = [Threading.CancellationTokenSource]::new($TimeoutMs)
    try {
        $null = $client.ConnectAsync([Net.IPAddress]::Loopback, $Port, $limit.Token).AsTask().GetAwaiter().GetResult()
        $peer = $client.Client.LocalEndPoint.Port
        if (!(Get-CimInstance @query -Filter "$filter AND State=5 AND RemotePort=$peer") -or $Vmm.HasExited) {
            throw 'Unverified VMM control connection'
        }
        $stream = $client.GetStream()
        $bytes = [Text.Encoding]::UTF8.GetBytes("$Command`n")
        $null = $stream.WriteAsync($bytes, 0, $bytes.Length, $limit.Token).GetAwaiter().GetResult()
        $reply = [IO.StreamReader]::new($stream)
        try {
            $reply.ReadLineAsync($limit.Token).AsTask().GetAwaiter().GetResult()
        } finally { $reply.Dispose() }
    } finally {
        $client.Dispose()
        $limit.Dispose()
    }
}

function Save-LabRegisters {
    param([Parameter(Mandatory)][Diagnostics.Process]$Vmm,
          [Parameter(Mandatory)][string]$Directory,
          [Parameter(Mandatory)][string]$VmDir)
    $report = [ordered]@{ utc=[datetime]::UtcNow; pid=$Vmm.Id; captured=$false; registersDecoded=$false }
    try {
        $Directory = [IO.Path]::GetFullPath($Directory)
        $boot = Get-Content -LiteralPath "$Directory\boots.jsonl" -Tail 1 -ErrorAction Stop | ConvertFrom-Json
        $identity = Get-Content -LiteralPath "$VmDir\agent.pid" -ErrorAction Stop
        if ((Split-Path ([IO.Path]::GetFullPath($VmDir)) -Parent) -ne "$Directory\s\smolvm\vms" -or
            $Vmm.HasExited -or $Vmm.Path -ne $boot.exe -or $Vmm.Id -ne $boot.pid -or
            $Vmm.StartTime.ToFileTimeUtc() -ne [long]$boot.created -or
            $Vmm.Id -ne [int]$identity[0] -or [long]$boot.created -ne [long]$identity[1]) {
            throw 'VMM identity does not match this run'
        }
        $port = [uint16](Get-Content -LiteralPath "$VmDir\control.sock" -Raw -ErrorAction Stop)
        if (!$port) { throw 'Invalid control port' }
        $report.status = Invoke-LabControl $Vmm $port STATUS 3000
        if ($report.status -ne 'OK running') { throw 'VMM control did not confirm running state' }
        $config = Get-Content -LiteralPath "$VmDir\agent.config.json" -Raw -ErrorAction Stop | ConvertFrom-Json
        $disk = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Directory))
        # Windows writes reserved pages too. Account for the 512 MiB root
        # DAX window and capture metadata in addition to the 16 GiB reserve.
        if (!$config.resources.memory_mib -or $disk.AvailableFreeSpace -lt (16GB + 1GB + $config.resources.memory_mib * 1MB)) {
            throw 'Insufficient disk headroom for local RAM capture'
        }
        $target = "$Directory\capture"
        $report.save = Invoke-LabControl $Vmm $port "SAVE $target" 30000
        if ($report.save -notlike 'OK saved *' -or !(Test-Path -LiteralPath "$target\manifest.bin")) {
            throw 'VMM did not publish a complete capture'
        }
        $report.captured = $true
        $report.vcpus = @(Read-LabRegisters "$target\checkpoint.bin")
        $report.registersDecoded = $true
    } catch {
        $report.error = $_.Exception.Message
    } finally {
        $report.end = [datetime]::UtcNow
        $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$Directory\capture.json"
    }
}
