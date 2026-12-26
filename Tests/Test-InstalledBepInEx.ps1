#Requires -Version 7.6
# Use an installed SPT build and a different, compiled BepInXDX HEAD.
# Only the disposable installation is modified. Run with Tarkov closed.
param([string]$SPTPath)

$ErrorActionPreference = 'Stop'
$switcher = "$PSScriptRoot/../Set-InstalledBepInEx.ps1"
$status = & $switcher -SPTPath $SPTPath
$source = if ($status.Original -eq 'No backup yet') { "$($status.Installation)/BepInEx" } else { $status.BackupPath }
$repo = "$PSScriptRoot/../../References/SPT/BepInXDX"
$revision = git -C $repo rev-parse --verify HEAD
if ($LASTEXITCODE) { throw 'Missing BepInXDX checkout.' }
$names = 'BepInEx.Core.dll','BepInEx.Preloader.Core.dll','BepInEx.Unity.Common.dll','BepInEx.Unity.IL2CPP.dll'
$temp = [IO.Directory]::CreateTempSubdirectory('BepInExTest-').FullName
$root = Join-Path $temp 'Test instance'
$core = "$root/BepInEx/core"
$backup = "$root.BepInExBackup"

function Assert-Equal($Actual, $Expected) {
    if ($Actual -cne $Expected) { throw "Expected '$Expected', got '$Actual'." }
}

function Assert-Failure([scriptblock]$Action, [string]$Message) {
    try { & $Action }
    catch {
        if ($_.Exception.Message -notlike $Message) { throw }
        return
    }
    throw "Expected failure matching '$Message'."
}

function Assert-Files([string]$Expected) {
    foreach ($name in $names) {
        Assert-Equal (Get-FileHash -LiteralPath "$core/$name").Hash (Get-FileHash -LiteralPath "$Expected/$name").Hash
    }
    Assert-Equal (Get-Content -LiteralPath "$core/Il2CppInterop.Runtime.dll") 'keep interop'
    Assert-Equal (Get-Content -LiteralPath "$root/BepInEx/config/BepInEx.cfg") 'keep config'
    Assert-Equal (Get-Content -LiteralPath "$root/BepInEx/interop/Assembly-CSharp.dll") 'keep wrappers'
    Assert-Equal @(Get-ChildItem -LiteralPath $temp -Filter '*.BepInExSwitch-*').Count 0
}

try {
    $null = New-Item -ItemType Directory -Path $core,"$root/BepInEx/interop","$root/BepInEx/config"
    Set-Content -LiteralPath "$root/GameAssembly.dll" -Value 'game'
    Set-Content -LiteralPath "$core/Il2CppInterop.Runtime.dll" -Value 'keep interop'
    Set-Content -LiteralPath "$root/BepInEx/config/BepInEx.cfg" -Value 'keep config'
    Set-Content -LiteralPath "$root/BepInEx/interop/Assembly-CSharp.dll" -Value 'keep wrappers'
    $install = { & $switcher -SPTPath $root -Revision HEAD }
    $restore = { & $switcher -SPTPath $root -Restore }
    Assert-Failure $restore '*No original backup*'
    Assert-Failure $install '*incomplete or mixed*'
    foreach ($name in $names) { Copy-Item -LiteralPath "$source/core/$name" -Destination $core }
    $initial = (& $switcher -SPTPath $root -Status).Installed
    if ($initial -like "*+$revision") { throw 'Test requires an original build different from HEAD.' }
    Assert-Failure { & $switcher -SPTPath $root -Revision 0000000000000000000000000000000000000000 } '*Unknown local*'
    & $switcher -SPTPath $root -Revision $revision.Substring(0,7) -WhatIf
    Assert-Equal (Test-Path -LiteralPath $backup) $false
    Assert-Files "$source/core"

    & $install
    $installed = & $switcher -SPTPath $root
    Assert-Equal ($installed.Installed -like "*+$revision") $true
    Assert-Equal $installed.Original $initial
    Assert-Equal @(Get-ChildItem -LiteralPath "$backup/core" -Force).Count 4
    $manifest = (Get-FileHash -LiteralPath "$backup/backup.json").Hash
    & $install
    & $switcher -SPTPath $root -Restore -WhatIf
    Assert-Files "$repo/bin/Unity.IL2CPP"

    Set-Content -LiteralPath "$root/GameAssembly.dll" -Value 'different game'
    Assert-Failure $restore '*another game build*'
    Set-Content -LiteralPath "$root/GameAssembly.dll" -Value 'game'
    $saved = "$backup/core/$($names[0])"
    Add-Content -LiteralPath $saved -Value 'tampered'
    Assert-Failure $restore '*verification failed*'
    Copy-Item -LiteralPath "$source/core/$($names[0])" -Destination $saved -Force
    Assert-Files "$repo/bin/Unity.IL2CPP"

    # Fail the last replacement after the first three have completed.
    $lock = [IO.File]::OpenRead("$core/$($names[-1])")
    try { Assert-Failure $restore '*Replace*' } finally { $lock.Dispose() }
    Assert-Files "$repo/bin/Unity.IL2CPP"
    & $restore
    Assert-Files "$source/core"
    & $install
    Assert-Equal (Get-FileHash -LiteralPath "$backup/backup.json").Hash $manifest
    Move-Item -LiteralPath "$core/$($names[1])" -Destination "$temp/missing.dll"
    Assert-Equal (& $switcher -SPTPath $root).Installed 'Missing or mixed DLLs'
    & $restore
    & $restore
    Assert-Files "$source/core"
    Write-Host 'Installed BepInEx tests passed.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $temp).Path
    if ($resolved -ceq $temp -and [IO.Path]::GetDirectoryName($resolved) -ceq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
        [IO.Path]::GetFileName($resolved) -clike 'BepInExTest-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
