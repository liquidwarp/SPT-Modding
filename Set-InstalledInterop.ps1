<#
.SYNOPSIS
Switch the installed SPT 5.0 Il2CppInterop DLLs. With no arguments, show status.
.DESCRIPTION
Close Tarkov before switching or restoring. The first switch saves the four
Il2CppInterop DLLs, generated wrappers and Unity libraries in a sibling directory
named <SPTPath>.InteropBackup. Later switches keep that original backup.

After switching, launch SPT normally so BepInEx can regenerate the wrappers
before you rebuild mods. Restore brings back the original wrappers directly.
.PARAMETER Status
Show the installed and backed-up DLL versions and the backup location.
.PARAMETER Revision
HEAD or a commit hash from ../References/SPT/Il2CppInterop. The exact DLLs
must be available in that checkout's Release output or the NuGet package
cache ($env:NUGET_PACKAGES or $HOME/.nuget/packages).
.PARAMETER Restore
Verify and restore the original backup. Other files in BepInEx/core are preserved.
.PARAMETER SPTPath
SPT 5.0 installation directory. Defaults to SPTPath in ../SPT.5.0.local.props.
.EXAMPLE
./Set-InstalledInterop.ps1 -Revision c7ec9bc -WhatIf
.EXAMPLE
./Set-InstalledInterop.ps1 -Revision HEAD
.EXAMPLE
./Set-InstalledInterop.ps1 -Restore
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
$bep = Join-Path $root 'BepInEx'
$backup = "$root.InteropBackup"
$generatedFolders = 'interop','unity-libs'
$folders = @('core') + $generatedFolders
$frameworks = [ordered]@{
    'Il2CppInterop.Common'         = 'netstandard2.0'
    'Il2CppInterop.Generator'      = 'netstandard2.1'
    'Il2CppInterop.HarmonySupport' = 'net10.0'
    'Il2CppInterop.Runtime'        = 'net10.0'
}
if (!(Test-Path -LiteralPath "$bep/core/BepInEx.Unity.IL2CPP.dll") -or !(Test-Path -LiteralPath "$root/GameAssembly.dll")) {
    throw 'Specify the SPT 5.0 installation with -SPTPath.'
}

function Get-DllVersion([string]$Path, [string]$Name) {
    $dll = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if (!$dll -or $dll.PSIsContainer) { return }
    try {
        if ([Reflection.AssemblyName]::GetAssemblyName($dll.FullName).Name -cne $Name) { return }
    } catch [BadImageFormatException], [IO.FileLoadException] { return }

    # Windows version resources otherwise disappear on long staging paths.
    $file = $dll.FullName
    if ($file.Length -ge 260 -and !$file.StartsWith('\\?\')) {
        $file = if ($file.StartsWith('\\')) { '\\?\UNC\' + $file.Substring(2) } else { '\\?\' + $file }
    }
    return [Diagnostics.FileVersionInfo]::GetVersionInfo($file).ProductVersion
}

function Get-InteropVersion([string]$Directory) {
    $version = $null
    foreach ($name in $frameworks.Keys) {
        $value = Get-DllVersion "$Directory/core/$name.dll" $name
        if ([string]::IsNullOrWhiteSpace($value) -or ($version -and $version -cne $value)) {
            return $null
        }
        $version = $value
    }
    return $version
}

function Assert-GameClosed {
    if (Get-Process -Name EscapeFromTarkov -ErrorAction SilentlyContinue) { throw 'Close Tarkov before switching interop.' }
}

function Assert-GenerationConfig {
    # ConfigFile.Reload uses case-sensitive section/key names and the last assignment.
    $settings = [hashtable]::new([StringComparer]::Ordinal)
    $section = ''
    foreach ($line in [IO.File]::ReadLines("$bep/config/BepInEx.cfg")) {
        $line = $line.Trim()
        if ($line.StartsWith('#')) { continue }
        if ($line -match '^\[(.*)\]$') { $section = $Matches[1]; continue }
        if ($section -cne 'IL2CPP') { continue }
        $pair = $line.Split('=', 2)
        if ($pair.Length -eq 2) { $settings[$pair[0].Trim()] = $pair[1].Trim() }
    }
    if ($settings['UpdateInteropAssemblies'] -ne 'true' -or
        $settings['IL2CPPInteropAssembliesPath'] -cne '{BepInEx}') {
        throw 'Expected automatic interop generation in the default BepInEx folder.'
    }

    # BepInEx downloads HTTP(S) sources, but a local source must already be in unity-libs.
    $source = $settings['UnityBaseLibrariesSource']
    if (!$source -or $source -match '^https?://') { return }
    if ($source.Contains('{VERSION}')) {
        $player = (Get-Item -LiteralPath "$root/UnityPlayer.dll").VersionInfo
        $unity = ([version]$player.FileVersion).ToString(3)
        $source = $source.Replace('{VERSION}', $unity)
    }
    $zip = "$bep/unity-libs/$([IO.Path]::GetFileName($source))"
    if (![IO.File]::Exists($zip)) { throw "Missing local Unity libraries ZIP: $zip" }
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        if (!($archive.Entries.FullName -like '*.dll')) { throw "No Unity libraries in $zip." }
    } finally { $archive.Dispose() }
}

function Copy-InteropFiles([string]$Source, [string]$Destination) {
    $null = New-Item -ItemType Directory -Path "$Destination/core" -Force
    foreach ($name in $frameworks.Keys) {
        Copy-Item -LiteralPath "$Source/core/$name.dll" -Destination "$Destination/core" -Force
    }
    foreach ($folder in $generatedFolders) {
        Copy-Item -LiteralPath "$Source/$folder" -Destination $Destination -Recurse -Force
    }
}

function Get-InteropManifest([string]$Directory) {
    $manifest = @{}
    foreach ($name in $frameworks.Keys) {
        $manifest["core/$name.dll"] = (Get-FileHash -LiteralPath "$Directory/core/$name.dll").Hash
    }
    foreach ($folder in $generatedFolders) {
        foreach ($item in Get-ChildItem -LiteralPath "$Directory/$folder" -Recurse -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked entry in $folder." }
            if ($item.PSIsContainer) { continue }
            $key = [IO.Path]::GetRelativePath($Directory, $item.FullName).Replace('\','/')
            $manifest[$key] = (Get-FileHash -LiteralPath $item.FullName).Hash
        }
    }
    return $manifest
}

function Assert-InteropManifest([string]$Directory, [hashtable]$Expected) {
    $actual = Get-InteropManifest $Directory
    if ($actual.Count -ne $Expected.Count) { throw 'Interop file list differs from the backup manifest.' }
    foreach ($key in $actual.Keys) {
        if ($actual[$key] -cne $Expected[$key]) { throw "Interop backup verification failed for $key." }
    }
}

function Resolve-InteropRevision([string]$Revision, [string]$Installed) {
    $repo = "$PSScriptRoot/../References/SPT/Il2CppInterop"
    $commit = git -C $repo rev-parse --verify "$Revision^{commit}"
    if ($LASTEXITCODE) { throw "Unknown local Il2CppInterop revision $Revision." }
    $xml = git -C $repo show "${commit}:Directory.Build.props"
    if ($LASTEXITCODE) { throw 'Cannot determine the package version.' }
    $prefix = ([xml]($xml -join [Environment]::NewLine)).SelectSingleNode('//VersionPrefix').InnerText
    $version = "$prefix+$commit"
    if ($Installed -ceq $version) { return $null }

    $files = @{}
    $cache = $env:NUGET_PACKAGES ?? "$HOME/.nuget/packages"
    foreach ($name in $frameworks.Keys) {
        $tfm = $frameworks[$name]
        $paths = @(
            "$repo/bin/$name/$tfm/$name.dll"
            "$cache/$($name.ToLowerInvariant())/$prefix/lib/$tfm/$name.dll"
        )
        foreach ($path in $paths) {
            if ((Get-DllVersion $path $name) -ceq $version) {
                $files[$name] = $path
                break
            }
        }
        if (!$files[$name]) { throw "No local $name.dll ($tfm) for $version. Build or cache that exact revision first." }
    }
    return [pscustomobject]@{ Version = $version; Files = $files }
}

function Install-InteropFolder([string]$Folder) {
    if ([IO.Directory]::Exists("$bep/$Folder")) {
        [IO.Directory]::Move("$bep/$Folder", "$work/old/$Folder")
    }
    [IO.Directory]::Move("$work/new/$Folder", "$bep/$Folder")
}

$current = Get-InteropVersion $bep
$hasBackup = Test-Path -LiteralPath $backup
if (!$Revision -and !$Restore) {
    $invalid = 'Missing or mixed DLLs'
    [pscustomobject]@{
        Installation = $root
        Installed = $current ?? $invalid
        Original = if ($hasBackup) { (Get-InteropVersion $backup) ?? $invalid } else { 'No backup yet' }
        BackupPath = $backup
    }
    return
}

Assert-GameClosed
foreach ($path in @($bep,$backup) + @($folders | ForEach-Object { "$bep/$_"; "$backup/$_" })) {
    if ((Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Refusing to switch a linked folder: $path"
    }
}
if ($Restore -and !$hasBackup) { throw "No original backup at $backup." }
if (!$hasBackup -and (!$current -or
    ![IO.File]::Exists("$bep/interop/Assembly-CSharp.dll") -or ![IO.Directory]::Exists("$bep/unity-libs"))) {
    throw 'Cannot back up an incomplete installation.'
}
$game = (Get-FileHash -LiteralPath "$root/GameAssembly.dll").Hash
if ($hasBackup) {
    $saved = Get-Content -Raw -LiteralPath "$backup/backup.json" | ConvertFrom-Json -AsHashtable
    if ($saved.game -ne $game -or !$saved.version -or $saved.version -cne (Get-InteropVersion $backup) -or
        ![IO.File]::Exists("$backup/interop/Assembly-CSharp.dll") -or ![IO.Directory]::Exists("$backup/unity-libs")) {
        throw 'The backup is incomplete or belongs to another game build.'
    }
    Assert-InteropManifest $backup $saved.files
}

if ($Restore) {
    $version = $saved.version
    $operation = "Restore $version and the original wrappers and Unity libraries"
} else {
    $target = Resolve-InteropRevision $Revision $current
    if (!$target) { Write-Host "Already installed: $current"; return }
    Assert-GenerationConfig
    $version = $target.Version
    $operation = "Preserve the original installation in $backup and install $version"
}
if (!$hasBackup) { $original = Get-InteropManifest $bep }
if (!$PSCmdlet.ShouldProcess($root, $operation)) { return }

# Publish the original backup only once, after every copy has succeeded.
$work = "$root.InteropSwitch-$([guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $work
$cleanup = $true
try {
    if (!$hasBackup) {
        Copy-InteropFiles $bep "$work/original"
        Assert-InteropManifest "$work/original" $original
        @{ game=$game; version=$current; files=$original } | ConvertTo-Json | Set-Content -LiteralPath "$work/original/backup.json"
        [IO.Directory]::Move("$work/original", $backup)
    }

    # Stage beside the game. Keep unrelated core files even during a restore.
    $null = New-Item -ItemType Directory -Path "$work/new","$work/old"
    Copy-Item -LiteralPath "$bep/core" -Destination "$work/new" -Recurse -Force
    if ($Restore) {
        Copy-InteropFiles $backup "$work/new"
        Assert-InteropManifest "$work/new" $saved.files
        $replace = $folders
    } else {
        foreach ($file in $target.Files.Values) {
            Copy-Item -LiteralPath $file -Destination "$work/new/core" -Force
        }
        $replace = @('core')
    }
    if ((Get-InteropVersion "$work/new") -cne $version) { throw 'Staged DLL verification failed.' }

    Assert-GameClosed
    # Pipeline cancellation skips catch. Keep recovery files until commit or full rollback.
    $cleanup = $false
    try {
        foreach ($folder in $replace) { Install-InteropFolder $folder }
        $cleanup = $true
    } finally {
        if (!$cleanup) {
            foreach ($folder in $replace) {
                # A missing staged directory means its move completed, even if interrupted immediately after.
                if (![IO.Directory]::Exists("$work/new/$folder")) {
                    [IO.Directory]::Move("$bep/$folder", "$work/new/$folder")
                }
                if ([IO.Directory]::Exists("$work/old/$folder")) {
                    [IO.Directory]::Move("$work/old/$folder", "$bep/$folder")
                }
            }
            $cleanup = $true
        }
    }
    Write-Host "Installed $version"
    if (!$Restore) { Write-Host 'Launch SPT normally to regenerate the wrappers before rebuilding mods.' }
} finally {
    $resolved = (Get-Item -LiteralPath $work -Force).FullName
    if ($cleanup -and $resolved -eq $work -and [IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetDirectoryName($root)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    } else { Write-Warning "Recovery files left at $work" }
}
