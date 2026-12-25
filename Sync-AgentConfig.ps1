<#
.SYNOPSIS
    Syncs shared AgentConfig (models.md, custom skills, and external skill repos
    like t3dotgg/tstack) into the local user's T3 Code and provider config directories.
.DESCRIPTION
    Run once on any machine (or from Launcher.bat).
    - Auto-initializes external skill repos (supports both Git submodules and standalone clones).
    - Pass -UpdateExternal to pull the latest upstream commits for external skill repos.
    - Uses Windows directory junctions (/J) for skill folders (works cross-drive without admin).
    - Uses symbolic links (when Developer Mode / elevation allows) or copies for top-level .md files.
    - Never touches machine-local ~/.t3/models.local.md.
#>
[CmdletBinding()]
param(
    [switch]$UpdateExternal
)

$ErrorActionPreference = 'Stop'
$ConfigRoot = Join-Path $PSScriptRoot 'AgentConfig'
$UserHome = $env:USERPROFILE
$T3Root = Join-Path $UserHome '.t3'

if (-not (Test-Path $ConfigRoot)) {
    throw "AgentConfig folder not found at $ConfigRoot"
}

$ExternalRepos = @(
    @{ Name = 'tstack'; Url = 'https://github.com/t3dotgg/tstack.git'; SkillsSubdir = 'skills' }
)

function Sync-File {
    param([string]$Source, [string]$Dest)
    $parent = Split-Path -Parent $Dest
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    if (Test-Path $Dest) { Remove-Item -Force $Dest }
    try {
        New-Item -ItemType SymbolicLink -Path $Dest -Target $Source -ErrorAction Stop | Out-Null
        Write-Host "[SYMLINK]  $Dest -> $Source"
    } catch {
        Copy-Item -Force -Path $Source -Destination $Dest
        Write-Host "[COPY]     $Dest <- $Source (enable Windows Developer Mode for live symlinks)"
    }
}

function Sync-SkillJunction {
    param([string]$SourceDir, [string]$DestDir)
    $parent = Split-Path -Parent $DestDir
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    if (Test-Path $DestDir) {
        $item = Get-Item -Force $DestDir
        if ($item.LinkType) {
            cmd /c rmdir "`"$DestDir`"" | Out-Null
        } else {
            Remove-Item -Recurse -Force $DestDir
        }
    }
    cmd /c mklink /J "`"$DestDir`"" "`"$SourceDir`"" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create junction: $DestDir -> $SourceDir"
    }
    Write-Host "[JUNCTION] $DestDir -> $SourceDir"
}

# 1. Sync top-level shared docs into ~/.t3/
foreach ($doc in @('models.md')) {
    $src = Join-Path $ConfigRoot $doc
    if (Test-Path $src) {
        Sync-File -Source $src -Dest (Join-Path $T3Root $doc)
    }
}

# 2. Ensure external skill repos (e.g. t3dotgg/tstack) are cloned / updated
$ExternalRoot = Join-Path $ConfigRoot 'external'
if (-not (Test-Path $ExternalRoot)) { New-Item -ItemType Directory -Force -Path $ExternalRoot | Out-Null }
if (Test-Path (Join-Path $PSScriptRoot '.gitmodules')) {
    git -C $PSScriptRoot submodule update --init --recursive | Out-Null
}
foreach ($repo in $ExternalRepos) {
    $repoDir = Join-Path $ExternalRoot $repo.Name
    if (-not (Test-Path $repoDir) -or -not (Get-ChildItem -Force $repoDir -ErrorAction SilentlyContinue)) {
        Write-Host "[CLONE]    $($repo.Url) -> $repoDir"
        git clone --depth 1 $repo.Url $repoDir | Out-Null
    } elseif ($UpdateExternal) {
        Write-Host "[PULL]     Updating $($repo.Name)..."
        git -C $repoDir pull --ff-only | Out-Null
    }
}

# 3. Discover all local provider skill roots that exist on this machine
$SkillRoots = [System.Collections.Generic.List[string]]::new()
foreach ($candidate in @(
    (Join-Path $UserHome '.agents\skills'),
    (Join-Path $UserHome '.claude\skills'),
    (Join-Path $UserHome '.codex\skills'),
    (Join-Path $UserHome '.gemini\config\skills')
)) {
    if (Test-Path (Split-Path -Parent $candidate)) {
        $SkillRoots.Add($candidate)
    }
}

$AgyProviders = Join-Path $T3Root 'userdata\providers\antigravity'
if (Test-Path $AgyProviders) {
    Get-ChildItem -Directory $AgyProviders | ForEach-Object {
        $SkillRoots.Add((Join-Path $_.FullName 'config\skills'))
    }
}

# 4. Collect all skill folders (external first, then your own AgentConfig/skills so yours win on any name collision)
$SkillSources = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()
foreach ($repo in $ExternalRepos) {
    $extSkills = Join-Path (Join-Path $ExternalRoot $repo.Name) $repo.SkillsSubdir
    if (Test-Path $extSkills) {
        Get-ChildItem -Directory $extSkills | ForEach-Object { $SkillSources.Add($_) }
    }
}
$OwnSkills = Join-Path $ConfigRoot 'skills'
if (Test-Path $OwnSkills) {
    Get-ChildItem -Directory $OwnSkills | ForEach-Object { $SkillSources.Add($_) }
}

foreach ($root in $SkillRoots) {
    foreach ($skill in $SkillSources) {
        Sync-SkillJunction -SourceDir $skill.FullName -DestDir (Join-Path $root $skill.Name)
    }
}

Write-Host "`nAgentConfig sync complete ($($SkillSources.Count) skills across $($SkillRoots.Count) provider roots)."
Write-Host "Local overrides (if any) stay private in $T3Root\models.local.md."
