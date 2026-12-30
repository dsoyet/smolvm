#Requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Root,
    [ValidateRange(2,4)][int]$Machines = 2
)
$ErrorActionPreference = 'Stop'
$Bundle = (Resolve-Path -LiteralPath $Bundle).Path
$Root = [IO.Path]::GetFullPath($Root)
New-Item -ItemType Directory -Path $Root | Out-Null
& "$PSScriptRoot\preflight.ps1" | Set-Content "$Root\host.json"
$binary = foreach ($file in 'smolvm.exe','krun.dll','libkrunfw.dll','agent-rootfs.tar.gz') {
    Get-FileHash "$Bundle\$file"
}
function Assert-Result($dir) {
    $result = Get-Content "$dir\result.json" -Raw | ConvertFrom-Json
    foreach ($item in $binary) {
        $key = Split-Path $item.Path -Leaf
        if ($result.hashes.$key -ne $item.Hash) { throw "Binary changed: $key" }
    }
    if ($result.status -ne 'PASS') { throw "Failed: $dir" }
}
function Invoke-Case($label,$mode,$duration=600,$cpus=4,$mib=2048) {
    $dir = "$Root\$label"
    pwsh -NoProfile -File "$PSScriptRoot\run.ps1" -Bundle $Bundle -Root $dir -Mode $mode -Seconds $duration -Cpus $cpus -Memory $mib
    if ($LASTEXITCODE) { throw "Failed: $dir" }
    Assert-Result $dir
}
pwsh -NoProfile -File "$PSScriptRoot\unreachable.ps1" -Bundle $Bundle -Root "$Root\mock"
if ($LASTEXITCODE) { throw 'Live process regression' }
Invoke-Case life lifecycle
Invoke-Case single single 600 1 512
foreach ($mode in 'idle','cpu','memory','disk','files','network','agent') { Invoke-Case $mode $mode }
foreach ($i in 1..3) { Invoke-Case "mix$i" mixed 3600 }
# Workers run independently. Check every result before continuing.
$dirs = @(1..$Machines | ForEach-Object { "$Root\multi$_" })
$dirs | ForEach-Object -Parallel {
    pwsh -NoProfile -File "$using:PSScriptRoot\run.ps1" -Bundle $using:Bundle -Root $_ -Mode mixed -Seconds 3600
} -ThrottleLimit $Machines
foreach ($dir in $dirs) { Assert-Result $dir }
Invoke-Case soak idle 14400
