<#
.SYNOPSIS
Show or switch the four managed BepInEx DLLs in an SPT 5.0 installation.
.DESCRIPTION
Close Tarkov before switching or restoring. The first switch saves the original
DLLs in <SPTPath>.BepInExBackup. Later switches keep that backup. The native
bootstrap, .NET runtime, dependencies, interop, plugins and config stay in place.
.PARAMETER Status
Show the installed version and backup location. This is the default.
.PARAMETER Revision
HEAD or a commit hash from ../References/SPT/BepInXDX. Requires a complete
matching build in bin/Unity.IL2CPP or the local NuGet package cache.
.PARAMETER Restore
Verify and reinstall the four original DLLs.
.PARAMETER SPTPath
Defaults to SPTPath in ../SPT.5.0.local.props.
.EXAMPLE
./Set-InstalledBepInEx.ps1 -Revision HEAD -WhatIf
.EXAMPLE
./Set-InstalledBepInEx.ps1 -Revision HEAD
.EXAMPLE
./Set-InstalledBepInEx.ps1 -Restore
#>
#Requires -Version 7.6
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName='Status')]
param(
    [Parameter(ParameterSetName='Status')][switch]$Status,
    [Parameter(ParameterSetName='Install', Mandatory)]
    [ValidatePattern('^(HEAD|[a-f0-9]{7,40})$')][string]$Revision,
    [Parameter(ParameterSetName='Restore', Mandatory)][switch]$Restore,
    [string]$SPTPath
)

$ErrorActionPreference = 'Stop'
if (!$SPTPath) {
    $props = [xml](Get-Content -Raw -LiteralPath "$PSScriptRoot/../SPT.5.0.local.props")
    $SPTPath = $props.Project.PropertyGroup.SPTPath
}
$root = [IO.Path]::TrimEndingDirectorySeparator((Get-Item -LiteralPath $SPTPath).FullName)
$core = "$root/BepInEx/core"
$backup = "$root.BepInExBackup"
$frameworks = [ordered]@{
    'BepInEx.Core'           = 'netstandard2.0'
    'BepInEx.Preloader.Core' = 'netstandard2.0'
    'BepInEx.Unity.Common'   = 'netstandard2.0'
    'BepInEx.Unity.IL2CPP'   = 'net10.0'
}
if (![IO.File]::Exists("$root/GameAssembly.dll") -or ![IO.Directory]::Exists($core)) {
    throw 'Specify the SPT 5.0 installation with -SPTPath.'
}

function Get-BepInExBuild([string]$Directory, [string]$PackageVersion) {
    $version = $null
    $files = @{}
    foreach ($name in $frameworks.Keys) {
        $path = if ($PackageVersion) {
            "$Directory/$($name.ToLowerInvariant())/$PackageVersion/lib/$($frameworks[$name])/$name.dll"
        } else { "$Directory/$name.dll" }
        if (![IO.File]::Exists($path)) { return }
        try {
            if ([Reflection.AssemblyName]::GetAssemblyName($path).Name -cne $name) { return }
        } catch [BadImageFormatException], [IO.FileLoadException] { return }
        $file = (Get-Item -LiteralPath $path).FullName
        $files[$name] = $file
        if ($file.Length -ge 260 -and !$file.StartsWith('\\?\')) {
            $file = if ($file.StartsWith('\\')) { '\\?\UNC\' + $file.Substring(2) } else { '\\?\' + $file }
        }
        $value = [Diagnostics.FileVersionInfo]::GetVersionInfo($file).ProductVersion
        if (!$value -or ($version -and $version -cne $value)) { return }
        $version = $value
    }
    return [pscustomobject]@{ Version = $version; Files = $files }
}

function Resolve-BepInExRevision([string]$Revision) {
    $repo = "$PSScriptRoot/../References/SPT/BepInXDX"
    $commit = git -C $repo rev-parse --verify --quiet "$Revision^{commit}"
    if ($LASTEXITCODE -or !$commit) { throw "Unknown local BepInXDX revision $Revision." }
    $build = Get-BepInExBuild "$repo/bin/Unity.IL2CPP"
    if ($build -and $build.Version.EndsWith("+$commit")) { return $build }

    $cache = $env:NUGET_PACKAGES ?? "$HOME/.nuget/packages"
    foreach ($package in Get-ChildItem -LiteralPath "$cache/bepinex.unity.il2cpp" -Directory -ErrorAction SilentlyContinue) {
        $build = Get-BepInExBuild $cache $package.Name
        if ($build -and $build.Version.EndsWith("+$commit")) { return $build }
    }
    throw "No complete BepInEx build for $commit. Run ./build.ps1 --target=Compile in BepInXDX at that revision."
}

function Assert-GameClosed {
    if (Get-Process -Name EscapeFromTarkov -ErrorAction SilentlyContinue) { throw 'Close Tarkov before switching BepInEx.' }
}

function Assert-Unlinked([string]$Path) {
    $entry = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing to switch a linked path: $Path" }
}

function Get-BuildHashes($Build) {
    $hashes = @{}
    foreach ($name in $frameworks.Keys) {
        $hashes[$name] = (Get-FileHash -LiteralPath $Build.Files[$name]).Hash
    }
    return $hashes
}

function Assert-Build([string]$Directory, [string]$Version, [hashtable]$Hashes) {
    $build = Get-BepInExBuild $Directory
    if (!$build -or $build.Version -cne $Version) { throw "Incomplete or mixed BepInEx build in $Directory." }
    $actual = Get-BuildHashes $build
    foreach ($name in $frameworks.Keys) {
        if ($actual[$name] -cne $Hashes[$name]) { throw "BepInEx verification failed for $name.dll." }
    }
}

function Copy-Build($Build, [string]$Directory, [hashtable]$Hashes) {
    $null = [IO.Directory]::CreateDirectory($Directory)
    foreach ($name in $frameworks.Keys) {
        [IO.File]::Copy($Build.Files[$name], "$Directory/$name.dll")
    }
    Assert-Build $Directory $Build.Version $Hashes
}

$current = Get-BepInExBuild $core
$hasBackup = Test-Path -LiteralPath $backup
if ($hasBackup) { $original = Get-BepInExBuild "$backup/core" }
if (!$Revision -and !$Restore) {
    [pscustomobject]@{
        Installation = $root
        Installed = $current.Version ?? 'Missing or mixed DLLs'
        Original = if ($hasBackup) { $original.Version ?? 'Missing or mixed DLLs' } else { 'No backup yet' }
        BackupPath = $backup
    }
    return
}

Assert-GameClosed
foreach ($path in $root,"$root/BepInEx",$core,$backup,"$backup/core","$backup/backup.json") { Assert-Unlinked $path }
foreach ($name in $frameworks.Keys) {
    Assert-Unlinked "$core/$name.dll"
    Assert-Unlinked "$backup/core/$name.dll"
}
if ($Restore -and !$hasBackup) { throw "No original backup at $backup." }
if (!$current -and !$Restore) { throw 'Cannot switch an incomplete or mixed BepInEx installation.' }
$game = (Get-FileHash -LiteralPath "$root/GameAssembly.dll").Hash
if ($hasBackup) {
    $saved = Get-Content -Raw -LiteralPath "$backup/backup.json" | ConvertFrom-Json -AsHashtable
    if ($saved.game -cne $game) { throw 'The BepInEx backup belongs to another game build.' }
    Assert-Build "$backup/core" $saved.version $saved.files
}

if ($Restore) {
    $target = $original
    $hashes = $saved.files
    $operation = "Restore original BepInEx $($target.Version)"
} else {
    $target = Resolve-BepInExRevision $Revision
    $hashes = Get-BuildHashes $target
    $operation = "Install BepInEx $($target.Version) with original backup at $backup"
}
if ($current) {
    $before = Get-BuildHashes $current
    if (!($frameworks.Keys | Where-Object { $before[$_] -cne $hashes[$_] })) {
        Write-Host "Already installed: $($current.Version)"
        return
    }
}
if (!$PSCmdlet.ShouldProcess($root, $operation)) { return }

$work = "$root.BepInExSwitch-$([guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $work
$cleanup = $true
try {
    Copy-Build $target "$work/new" $hashes
    $null = [IO.Directory]::CreateDirectory("$work/old")
    if (!$hasBackup) {
        Copy-Build $current "$work/original/core" $before
        @{ game=$game; version=$current.Version; files=$before } | ConvertTo-Json |
            Set-Content -LiteralPath "$work/original/backup.json"
        [IO.Directory]::Move("$work/original", $backup)
    }
    Assert-GameClosed
    # Each replacement saves the previous file. A stopped pipeline also runs finally.
    $cleanup = $false
    try {
        foreach ($name in $frameworks.Keys) {
            $file = "$name.dll"
            if ([IO.File]::Exists("$core/$file")) {
                [IO.File]::Replace("$work/new/$file", "$core/$file", "$work/old/$file")
            } else {
                [IO.File]::Move("$work/new/$file", "$core/$file")
            }
        }
        Assert-Build $core $target.Version $hashes
        $cleanup = $true
    } finally {
        if (!$cleanup) {
            foreach ($name in $frameworks.Keys) {
                $file = "$name.dll"
                if ([IO.File]::Exists("$work/old/$file")) {
                    [IO.File]::Move("$work/old/$file", "$core/$file", $true)
                } elseif (![IO.File]::Exists("$work/new/$file")) {
                    [IO.File]::Move("$core/$file", "$work/new/$file")
                }
            }
            $cleanup = $true
        }
    }
    Write-Host "Installed BepInEx $($target.Version)"
} finally {
    $resolved = (Get-Item -LiteralPath $work -Force).FullName
    if ($cleanup -and $resolved -ceq $work -and [IO.Path]::GetDirectoryName($resolved) -ceq [IO.Path]::GetDirectoryName($root)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    } else { Write-Warning "Recovery files left at $work" }
}
