#Requires -Version 7.4
# Run in a fresh pwsh process. Needs sqlite3 with JSON support. No guest boots.
param([Parameter(Mandatory)][string]$Bundle, [Parameter(Mandatory)][string]$Root)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false # exec failures are the observations
$exe = (Resolve-Path -LiteralPath (Join-Path $Bundle 'smolvm.exe')).Path
$sqlite = (Get-Command sqlite3.exe -CommandType Application -ErrorAction Stop).Source
$Root = [IO.Path]::GetFullPath($Root)
New-Item -ItemType Directory -Path $Root | Out-Null
Get-ChildItem Env:SMOLVM_* | Remove-Item
$env:SMOLVM_DATA_DIR = "$Root\s"
$env:SMOLVM_AGENT_ROOTFS = "$Root\unused"
$env:SMOLVM_USAGE_DIR = "$Root\usage"
$env:DOCKER_CONFIG = "$Root\docker"
$name = 'mock' + [guid]::NewGuid().ToString('N').Substring(0,8)
& $exe machine create --name $name --cpus 1 --mem 512 | Out-Null
if ($LASTEXITCODE) { throw 'Could not create the isolated record' }
$dir = & $exe machine data-dir --name $name
$db = "$Root\s\smolvm\server\smolvm.db"
if ($LASTEXITCODE -or !$dir.StartsWith("$Root\s\smolvm\vms\") -or !(Test-Path -LiteralPath $db)) {
    throw 'Refusing to change state outside the new fixture'
}

# Stand in for an identified VMM while deliberately providing no agent.sock.
$mock = Start-Process pwsh.exe -ArgumentList '-NoProfile','-Command','Start-Sleep 60' -PassThru -WindowStyle Hidden
try {
    $null = $mock.Handle
    $start = $mock.StartTime.ToFileTimeUtc()
    $sql = "UPDATE vms SET data = CAST(json_set(CAST(data AS TEXT), '$.state', 'running',
        '$.pid', $($mock.Id), '$.pid_start_time', $start) AS BLOB) WHERE name='$name';"
    & $sqlite -batch $db $sql
    if ($LASTEXITCODE) { throw 'Could not install the test process identity' }
    Set-Content -LiteralPath "$dir\agent.pid" -Value "$($mock.Id)`n$start" -Encoding ascii
    # Cover both the first failure and a subsequent failure with Unreachable persisted.
    $checks = foreach ($attempt in 1,2) {
        $json = (& $exe --error-format json machine exec --name $name -- echo ping 2>&1 | Out-String)
        $rc = $LASTEXITCODE
        $errorInfo = ($json | ConvertFrom-Json).error
        $row = & $sqlite -batch $db "SELECT CAST(data AS TEXT) FROM vms WHERE name='$name';" | ConvertFrom-Json
        $ok = !$mock.HasExited -and $row.pid -eq $mock.Id -and $row.pid_start_time -eq $start -and
            $row.state -eq 'unreachable' -and $rc -eq 1 -and $errorInfo.code -eq 'SMOLVM_ERROR' -and
            $errorInfo.message -match 'unreachable' -and $errorInfo.message -notmatch 'not running|machine start'
        @{ attempt=$attempt; passed=$ok; pid=$row.pid; alive=!$mock.HasExited; state=$row.state; exitCode=$rc; error=$errorInfo }
    }
} finally {
    if (!$mock.HasExited) { $mock.Kill() }
    $mock.WaitForExit()
    $mock.Dispose()
}
# After the process is gone the original start hint must still be available.
$json = (& $exe --error-format json machine exec --name $name -- echo ping 2>&1 | Out-String)
$stopped = ($json | ConvertFrom-Json).error
$ok = $LASTEXITCODE -eq 1 -and $stopped.code -eq 'SMOLVM_ERROR' -and
    $stopped.message -match "machine start --name $name" -and $checks.passed -notcontains $false
@{ exe=(Get-FileHash -LiteralPath $exe).Hash; checks=$checks; stopped=$stopped; status=if ($ok) { 'PASS' } else { 'FAIL' } } |
    ConvertTo-Json -Depth 5 | Tee-Object -FilePath "$Root\result.json"
if (!$ok) { throw 'Agent loss and process exit must have distinct diagnostics' }
