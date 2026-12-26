#Requires -Version 7.6
# Uses the local Il2CppInterop checkout and cached 1.6.26 / 1.6.30 packages.
# All writes are confined to a disposable installation. Run with Tarkov closed.
$ErrorActionPreference = 'Stop'
$switcher = (Get-Item -LiteralPath "$PSScriptRoot/../Set-InstalledInterop.ps1").FullName
$cache = $env:NUGET_PACKAGES ?? "$HOME/.nuget/packages"
$temp = [IO.Directory]::CreateTempSubdirectory('InteropTest-').FullName
$root = Join-Path $temp 'Test instance'
$bep = "$root/BepInEx"
$backup = "$root.InteropBackup"
$cfg = "$bep/config/BepInEx.cfg"
$zip = "$bep/unity-libs/1.6.26.zip"
$runtime = 'core/Il2CppInterop.Runtime.dll'
$wrapper = 'interop/UnityEngine.dll'
$revision = 'c7ec9bc'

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

function Assert-Switched {
    Assert-Equal ((& $switcher -SPTPath $root).Installed -like "1.6.30+$revision*") $true
    Assert-Equal (Get-Content -LiteralPath "$bep/$wrapper") 'regenerated'
    Assert-Equal (Get-Content -LiteralPath "$bep/unity-libs/UnityEngine.dll") 'regenerated'
    Assert-Equal @(Get-ChildItem -LiteralPath $temp -Filter '*.InteropSwitch-*').Count 0
}

function Stop-PartialRestore {
    # Pause the actual script after core is replaced, then cancel its pipeline.
    $signal = [Threading.ManualResetEventSlim]::new($false)
    $ps = [powershell]::Create()
    try {
        $null = $ps.AddScript({
            param($switcher, $root, $signal)
            $swap = Set-PSBreakpoint -Command Install-InteropFolder -Action {
                if ($swap.HitCount -eq 2) { $signal.Set(); Start-Sleep -Seconds 30 }
            }
            & $switcher -SPTPath $root -Restore
        }).AddArgument($switcher).AddArgument($root).AddArgument($signal)
        $null = $ps.BeginInvoke()
        if (!$signal.Wait(15000)) { throw "Restore did not reach the swap. $($ps.Streams.Error)" }
        Assert-Equal ((& $switcher -SPTPath $root).Installed -like '1.6.26+*') $true
        $ps.Stop()
        Assert-Equal $ps.InvocationStateInfo.State.ToString() 'Stopped'
    } finally {
        $ps.Dispose()
        $signal.Dispose()
    }
}

try {
    $null = New-Item -ItemType Directory -Path "$bep/core","$bep/interop","$bep/unity-libs","$bep/config"
    Set-Content -LiteralPath "$root/GameAssembly.dll","$bep/core/BepInEx.Unity.IL2CPP.dll" -Value 'fixture'
    foreach ($name in 'Common','Generator','HarmonySupport','Runtime') {
        $source = "$cache/il2cppinterop.$name/1.6.26/lib/net[1s]*/Il2CppInterop.$name.dll"
        Copy-Item -Path $source -Destination "$bep/core"
    }
    $initial = (& $switcher -SPTPath $root).Installed
    Assert-Equal ($initial -like '1.6.26+*') $true
    # Use a known file version to exercise the {VERSION} substitution without a game install.
    Copy-Item -LiteralPath "$bep/core/Il2CppInterop.Common.dll" -Destination "$root/UnityPlayer.dll"
    Set-Content -LiteralPath "$bep/$wrapper","$bep/unity-libs/UnityEngine.dll" -Value 'original'
    $settings = @(
        '[IL2CPP]', 'UpdateInteropAssemblies = true', 'IL2CPPInteropAssembliesPath = {BepInEx}',
        'UnityBaseLibrariesSource = {VERSION}.zip'
    )
    Set-Content -LiteralPath $cfg -Value $settings
    $preview = { & $switcher -SPTPath $root -Revision $revision -WhatIf }
    Assert-Failure $preview '*incomplete installation*'
    Set-Content -LiteralPath "$bep/interop/Assembly-CSharp.dll" -Value 'original'
    Assert-Failure $preview '*Missing local Unity libraries ZIP*1.6.26.zip'
    Compress-Archive -LiteralPath "$bep/unity-libs/UnityEngine.dll" -DestinationPath $zip
    Add-Content -LiteralPath $cfg -Value 'UpdateInteropAssemblies = false','[Other]','UpdateInteropAssemblies = true'
    Assert-Failure $preview '*automatic interop generation*'
    Set-Content -LiteralPath $cfg -Value ($settings + 'IL2CPPInteropAssembliesPath = custom')
    Assert-Failure $preview '*automatic interop generation*'
    Set-Content -LiteralPath $cfg -Value ($settings + '[Other]' + 'UpdateInteropAssemblies = false')
    & $preview
    Assert-Equal (Test-Path -LiteralPath $backup) $false
    Assert-Equal (& $switcher -SPTPath $root).Installed $initial

    & $switcher -SPTPath $root -Revision $revision
    Assert-Equal @(Get-ChildItem -LiteralPath "$backup/core" -Force).Count 4
    Assert-Equal (Test-Path -LiteralPath "$backup/core/BepInEx.Unity.IL2CPP.dll") $false
    $manifest = (Get-FileHash -LiteralPath "$backup/backup.json").Hash
    Set-Content -LiteralPath "$bep/$wrapper","$bep/unity-libs/UnityEngine.dll" -Value 'regenerated'
    Set-Content -LiteralPath "$bep/core/unrelated.dll" -Value 'preserve'
    & $switcher -SPTPath $root -Revision $revision
    Assert-Equal (Get-FileHash -LiteralPath "$backup/backup.json").Hash $manifest
    Assert-Switched
    $restore = { & $switcher -SPTPath $root -Restore }
    Copy-Item -LiteralPath "$backup/$runtime" -Destination "$temp/saved.dll"
    Set-Content -LiteralPath "$backup/$runtime" -Value 'corrupt'
    Assert-Equal (& $switcher -SPTPath $root).Original 'Missing or mixed DLLs'
    Assert-Failure $restore '*backup is incomplete*'
    Copy-Item -LiteralPath "$backup/core/Il2CppInterop.Common.dll" -Destination "$backup/$runtime" -Force
    Assert-Equal (& $switcher -SPTPath $root).Original 'Missing or mixed DLLs'
    Copy-Item -LiteralPath "$temp/saved.dll" -Destination "$backup/$runtime" -Force
    foreach ($file in $wrapper,'unity-libs/1.6.26.zip') {
        Move-Item -LiteralPath "$backup/$file" -Destination "$temp/missing"
        Assert-Failure $restore '*file list differs*'
        Move-Item -LiteralPath "$temp/missing" -Destination "$backup/$file"
    }
    Set-Content -LiteralPath "$backup/$wrapper" -Value 'modified'
    Assert-Failure $restore '*verification failed*'
    Set-Content -LiteralPath "$backup/$wrapper" -Value 'original'
    Assert-Switched

    $lock = [IO.File]::OpenRead($zip)
    try { Assert-Failure $restore '*Move*' } finally { $lock.Dispose() }
    Assert-Switched
    Stop-PartialRestore
    Assert-Switched
    & $restore
    Assert-Equal (& $switcher -SPTPath $root).Installed $initial
    Assert-Equal (Get-Content -LiteralPath "$bep/$wrapper") 'original'
    Assert-Equal (Get-Content -LiteralPath "$bep/unity-libs/UnityEngine.dll") 'original'
    Assert-Equal (Get-Content -LiteralPath "$bep/core/unrelated.dll") 'preserve'
    Write-Host 'Installed interop tests passed.'
} finally {
    $resolved = (Resolve-Path -LiteralPath $temp).Path
    if ($resolved -ceq $temp -and [IO.Path]::GetDirectoryName($resolved) -ceq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -and
        [IO.Path]::GetFileName($resolved) -clike 'InteropTest-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
