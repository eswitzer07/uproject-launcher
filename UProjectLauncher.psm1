# UProjectLauncher.psm1 - core of the shared Unreal project launcher.
#
# Lives in <anything>\_Launcher, next to ue.cmd (CLI) and Launcher.bat (GUI). Every path is derived from this file's
# location or from the project's own root. Projects are only ever added by hand (ue add / the GUI Add button).
# Nothing here moves, renames or deletes project files.
#
# Never runs anything by itself: commands are started by the user. Every command supports -DryRun.

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$script:LauncherDir = $PSScriptRoot

# ============================================================ helpers
function Say([string]$m)  { Write-Host "[UE] $m" }
# Classifies one log line as 'error', 'warning' or '' (Unreal / UBT / UAT / MSVC / launcher formats).
$script:ReError = '(?i)(\b(fatal\s+)?error\b\s*((C|LNK|MSB|CS)\d{4})?\s*:|\[error\]|^\s*error\b|Result:\s*Failed|BUILD FAILED|AutomationTool exiting with ExitCode=[1-9]|\b[1-9]\d* error\(s\))'
$script:ReWarn  = '(?i)(\bwarning\b\s*((C|LNK|MSB|CS)\d{4})?\s*:|\[warning\]|^\s*warn(ing)?\b|\b[1-9]\d* warning\(s\))'
function Get-UELineLevel([string]$Line) {
    if (-not $Line) { return '' }
    if ($Line -match $script:ReError) { return 'error' }
    if ($Line -match $script:ReWarn) { return 'warning' }
    return ''
}
# Writes a line to the console, red for errors and yellow for warnings (plain text when output is redirected).
function Write-UELine([string]$Line) {
    switch (Get-UELineLevel $Line) {
        'error'   { Write-Host $Line -ForegroundColor Red }
        'warning' { Write-Host $Line -ForegroundColor Yellow }
        default   { Write-Host $Line }
    }
}
function Warn([string]$m) { Write-Host "[UE] WARNING: $m" -ForegroundColor Yellow }
function Fail([string]$m) { throw (New-Object System.Exception $m) }
function Q([string]$s)    { return '"' + $s + '"' }
function IsOn([string]$v) { return ($v -match '^(1|true|yes|on)$') }
function Norm([string]$p) { return ([IO.Path]::GetFullPath($p)).TrimEnd('\') }

function Read-IniFile([string]$path) {
    # Returns @{ '' = @{..}; 'Section' = @{..} } or $null when the file does not exist. Keys are case-insensitive.
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $r = @{ '' = @{} }
    $sec = ''
    foreach ($line in (Get-Content -LiteralPath $path)) {
        $l = $line.Trim()
        if ($l -eq '' -or $l.StartsWith(';') -or $l.StartsWith('#')) { continue }
        if ($l -match '^\[(.+)\]$') { $sec = $Matches[1].Trim(); if (-not $r.ContainsKey($sec)) { $r[$sec] = @{} }; continue }
        $eq = $l.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $l.Substring(0, $eq).Trim()
        $v = $l.Substring($eq + 1).Trim()
        if ($v.Length -ge 2 -and $v.StartsWith('"') -and $v.EndsWith('"')) { $v = $v.Substring(1, $v.Length - 2) }
        $r[$sec][$k] = $v
    }
    return $r
}
function Write-TextFile([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, ($text -replace "`r?`n", "`r`n"), (New-Object Text.UTF8Encoding($false)))
}

# ============================================================ registry (projects.json, only what the user added)
function Get-UERegistryFile {
    if ($env:UPROJECT_LAUNCHER_REGISTRY) { return $env:UPROJECT_LAUNCHER_REGISTRY }
    return (Join-Path $script:LauncherDir 'projects.json')
}
function Get-RegistryBase { return (Split-Path -Parent (Norm (Get-UERegistryFile))) }
function ConvertTo-StoredRoot([string]$root) {
    # Relative to the launcher when the project root sits next to it (same parent folder), otherwise absolute.
    $root = Norm $root
    $base = Get-RegistryBase
    if ((Split-Path -Parent $root) -eq (Split-Path -Parent $base)) { return ('..\' + (Split-Path -Leaf $root)) }
    return $root
}
function ConvertFrom-StoredRoot([string]$s) {
    if ([IO.Path]::IsPathRooted($s)) { return (Norm $s) }
    return (Norm (Join-Path (Get-RegistryBase) $s))
}
function Read-Registry {
    $f = Get-UERegistryFile
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    $raw = Get-Content -LiteralPath $f -Raw
    if (-not $raw -or -not $raw.Trim()) { return @() }
    $j = $raw | ConvertFrom-Json
    return @($j.projects | Where-Object { $_ -and $_.name })
}
function Write-Registry($items) {
    $arr = @()
    foreach ($i in @($items)) { if ($i) { $arr += [ordered]@{ name = [string]$i.name; root = [string]$i.root } } }
    $obj = [ordered]@{ projects = $arr }
    $json = ConvertTo-Json -InputObject $obj -Depth 5
    if ($arr.Count -eq 0) { $json = "{`r`n    `"projects`":  [`r`n`r`n                 ]`r`n}" }
    $f = Get-UERegistryFile
    $d = Split-Path -Parent (Norm $f)
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    Write-TextFile $f $json
}
function Get-UEProjects {
    $out = @()
    foreach ($i in (Read-Registry)) {
        $root = ConvertFrom-StoredRoot ([string]$i.root)
        $out += [pscustomobject]@{ Name = [string]$i.name; Root = $root; Stored = [string]$i.root; Exists = (Test-Path -LiteralPath $root) }
    }
    return $out
}

# ============================================================ project detection
function Get-UprojectAssoc([string]$file) {
    # Regex, not ConvertFrom-Json: Unreal tolerates trailing commas in .uproject files, strict parsers do not.
    $m = [regex]::Match((Get-Content -LiteralPath $file -Raw), '"EngineAssociation"\s*:\s*"([^"]*)"')
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
}
function Find-Uproject([string]$root, [hashtable]$P, [string]$file = '') {
    if ($file) { return [pscustomobject]@{ File = (Norm $file); Dir = (Split-Path -Parent (Norm $file)); Flat = ((Split-Path -Parent (Norm $file)) -eq (Norm $root)) } }
    $found = @()
    if ($P -and $P['ProjectDir']) {
        $d = if ([IO.Path]::IsPathRooted($P['ProjectDir'])) { $P['ProjectDir'] } else { Join-Path $root $P['ProjectDir'] }
        $d = Norm $d
        if (-not (Test-Path -LiteralPath $d)) { Fail "Project.ini ProjectDir does not exist: $d" }
        if ($P['Uproject']) {
            $f = Join-Path $d $P['Uproject']
            if (-not (Test-Path -LiteralPath $f)) { Fail "Project.ini Uproject not found: $f" }
            $found = @(Get-Item -LiteralPath $f)
        } else { $found = @(Get-ChildItem -LiteralPath $d -Filter '*.uproject' -File) }
    } else {
        foreach ($sub in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^[_.]' })) {
            $found += @(Get-ChildItem -LiteralPath $sub.FullName -Filter '*.uproject' -File -ErrorAction SilentlyContinue)
        }
        if ($found.Count -eq 0) { $found = @(Get-ChildItem -LiteralPath $root -Filter '*.uproject' -File -ErrorAction SilentlyContinue) }
    }
    if ($found.Count -eq 0) { Fail "No .uproject found in $root or its subfolders." }
    if ($found.Count -gt 1) { Fail ("More than one .uproject found: " + (($found | ForEach-Object { $_.FullName }) -join ', ') + ". Add the .uproject file itself, or set ProjectDir/Uproject in Project.ini.") }
    $f = $found[0].FullName
    return [pscustomobject]@{ File = $f; Dir = (Split-Path -Parent $f); Flat = ((Split-Path -Parent $f) -eq (Norm $root)) }
}
function Resolve-AddPath([string]$path) {
    if (-not $path) { Fail 'Give a project root folder or a .uproject file.' }
    if (-not (Test-Path -LiteralPath $path)) { Fail "Path not found: $path" }
    $full = Norm $path
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        if ($full -notmatch '\.uproject$') { Fail "Not a .uproject file: $full" }
        $udir = Split-Path -Parent $full
        $parent = Split-Path -Parent $udir
        # Adding a folder is never ambiguous. For a .uproject we decide whether its folder is the root (flat) or the
        # project subfolder of a standard root. When nothing tells us, assume the standard layout and say so.
        $note = ''
        $rootMarks = @('Project.ini', '_Knowledge', '_Builds', '_Traces')
        if (Test-Path -LiteralPath (Join-Path $udir 'Project.ini')) { $flat = $true }
        elseif ($parent -and @($rootMarks | Where-Object { Test-Path -LiteralPath (Join-Path $parent $_) }).Count -gt 0) { $flat = $false }
        elseif ((-not $parent) -or ($parent -eq (Split-Path -Parent $script:LauncherDir)) -or (Test-Path -LiteralPath (Join-Path $parent '_Launcher'))) { $flat = $true }
        else { $flat = $false; $note = "Assumed the standard layout, root = $parent. If the .uproject folder is itself the root, add that folder instead." }
        $root = if ($flat) { $udir } else { $parent }
        return [pscustomobject]@{ Root = $root; File = $full; Note = $note }
    }
    return [pscustomobject]@{ Root = $full; File = ''; Note = '' }
}

# ============================================================ context
function New-UEContext([string]$root, [string]$uprojectFile = '') {
    $root = Norm $root
    if (-not (Test-Path -LiteralPath $root)) { Fail "Project root does not exist: $root" }
    $iniPath = Join-Path $root 'Project.ini'
    $ini = Read-IniFile $iniPath
    $P = @{}; $S = @{}
    if ($ini) { if ($ini.ContainsKey('Project')) { $P = $ini['Project'] }; if ($ini.ContainsKey('Steam')) { $S = $ini['Steam'] } }
    $u = Find-Uproject $root $P $uprojectFile
    $base = [IO.Path]::GetFileNameWithoutExtension($u.File)
    $assoc = if ($P['EngineAssociation']) { $P['EngineAssociation'] } else { Get-UprojectAssoc $u.File }
    $server = [string]$P['ServerTarget']
    if (-not $server) {
        $src = Join-Path $u.Dir 'Source'
        if (Test-Path -LiteralPath $src) {
            $st = @(Get-ChildItem -LiteralPath $src -Filter '*Server.Target.cs' -File -ErrorAction SilentlyContinue)
            if ($st.Count -gt 0) { $server = $st[0].Name -replace '\.Target\.cs$', '' }
        }
    }
    $client = [string]$P['ClientTarget']; if (-not $client) { $client = [string]$P['GameTarget'] }; if (-not $client) { $client = $base }
    $editor = [string]$P['EditorTarget']; if (-not $editor) { $editor = "${base}Editor" }
    $name = [string]$P['Name']; if (-not $name) { $name = $base }
    return [pscustomobject]@{
        Root = $root; IniPath = $iniPath; HasIni = [bool]$ini; P = $P; S = $S
        Name = $name; Base = $base; File = $u.File; Dir = $u.Dir; Flat = $u.Flat; Assoc = $assoc
        EditorTarget = $editor; ClientTarget = $client; ServerTarget = $server
        BuildsDir = (Join-Path $root '_Builds'); TracesDir = (Join-Path $root '_Traces')
        Engine = $null; EngineHow = ''; IsInstalledEngine = $false; EditorExe = ''; EditorCmd = ''
    }
}
function Get-UEContext([string]$NameOrRoot) {
    $reg = @(Get-UEProjects | Where-Object { $_.Name -eq $NameOrRoot })
    if ($reg.Count -gt 0) {
        if (-not $reg[0].Exists) { Fail "Project '$NameOrRoot' is registered at $($reg[0].Root), but that folder no longer exists. Remove it with: ue remove $NameOrRoot" }
        return (New-UEContext $reg[0].Root)
    }
    Fail "No registered project named '$NameOrRoot'. Run 'ue list', or add it with 'ue add <root folder or .uproject>'."
}
function Cfg($ctx, [string]$n, [string]$d = '') { if ($ctx.P.ContainsKey($n) -and $ctx.P[$n] -ne '') { return [string]$ctx.P[$n] } return $d }

# ============================================================ engine
function Test-Engine([string]$d) { return ($d -and (Test-Path -LiteralPath (Join-Path $d 'Engine\Build\BatchFiles\Build.bat'))) }
function Get-EngineVersion([string]$d) {
    $v = Join-Path $d 'Engine\Build\Build.version'
    if (Test-Path -LiteralPath $v) { try { $j = Get-Content -LiteralPath $v -Raw | ConvertFrom-Json; return "$($j.MajorVersion).$($j.MinorVersion)" } catch { } }
    return ''
}
function Find-Engine($ctx) {
    $tried = New-Object System.Collections.Generic.List[string]
    $p = Cfg $ctx 'EnginePath'
    if ($p) {
        $d = if ([IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $ctx.Root $p }
        if (Test-Engine $d) { return @((Norm $d), 'Project.ini EnginePath') }
        Fail "Project.ini EnginePath is not an engine folder (no Engine\Build\BatchFiles\Build.bat): $d"
    }
    $ver = $ctx.Assoc
    if (-not $ver) { Fail 'No EngineAssociation in the .uproject or Project.ini. Set EnginePath in Project.ini.' }
    $buildsKey = 'HKCU:\Software\Epic Games\Unreal Engine\Builds'
    $builds = @()
    if (Test-Path $buildsKey) { $builds = @((Get-ItemProperty $buildsKey).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' }) }
    if ($ver -match '^\{.*\}$') {
        foreach ($b in $builds) { if ($b.Name -eq $ver) { $d = Norm ([string]$b.Value); if (Test-Engine $d) { return @($d, "registry HKCU Builds $ver") } } }
        Fail "EngineAssociation $ver is not registered under $buildsKey. Set EnginePath in Project.ini."
    }
    if ($ver -match '^(\d+)\.(\d+)$') {
        $envName = "UE_$($Matches[1])_$($Matches[2])_ROOT"
        $ev = [Environment]::GetEnvironmentVariable($envName)
        if ($ev -and (Test-Engine $ev)) { return @((Norm $ev), "environment variable $envName") }
        $tried.Add("env $envName")
        foreach ($b in $builds) { $d = Norm ([string]$b.Value); if ((Test-Engine $d) -and ((Get-EngineVersion $d) -eq $ver)) { return @($d, 'registry HKCU Builds (version match)') } }
        $tried.Add('registry HKCU Builds')
        foreach ($rk in @("HKLM:\SOFTWARE\EpicGames\Unreal Engine\$ver", "HKLM:\SOFTWARE\WOW6432Node\EpicGames\Unreal Engine\$ver")) {
            if (Test-Path $rk) { $d = [string](Get-ItemProperty $rk).InstalledDirectory; if (Test-Engine $d) { return @((Norm $d), "registry $rk") } }
        }
        $tried.Add("registry HKLM Unreal Engine\$ver")
        $up = $ctx.Root
        while ($true) {
            $up = Split-Path -Parent $up
            if (-not $up) { break }
            foreach ($n in @('_UnrealEngine', 'UnrealEngine', 'Engines', '')) {
                $d = if ($n) { Join-Path $up "$n\UE_$ver" } else { Join-Path $up "UE_$ver" }
                if (Test-Engine $d) { return @((Norm $d), 'next to the project tree') }
            }
        }
        $tried.Add("UE_$ver under _UnrealEngine / UnrealEngine / Engines in a parent folder")
        $li = Join-Path $env:ProgramData 'Epic\UnrealEngineLauncher\LauncherInstalled.dat'
        if (Test-Path -LiteralPath $li) {
            try { foreach ($e in (Get-Content -LiteralPath $li -Raw | ConvertFrom-Json).InstallationList) { if ($e.AppName -eq "UE_$ver" -and (Test-Engine $e.InstallLocation)) { return @((Norm $e.InstallLocation), 'Epic launcher install list') } } } catch { }
        }
        $pf = Join-Path $env:ProgramFiles "Epic Games\UE_$ver"
        if (Test-Engine $pf) { return @($pf, 'Program Files\Epic Games') }
        $tried.Add('Epic launcher installs')
    }
    Fail ("Could not find Unreal Engine '$ver'. Tried: " + ($tried -join '; ') + ". Set EnginePath in Project.ini.")
}
function Resolve-UEEngine($ctx) {
    if ($ctx.Engine) { return }
    $r = Find-Engine $ctx
    $ctx.Engine = $r[0]; $ctx.EngineHow = $r[1]
    $ctx.EditorExe = Join-Path $ctx.Engine 'Engine\Binaries\Win64\UnrealEditor.exe'
    $ctx.EditorCmd = Join-Path $ctx.Engine 'Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
    $ctx.IsInstalledEngine = Test-Path -LiteralPath (Join-Path $ctx.Engine 'Engine\Build\InstalledBuild.txt')
}

# ============================================================ processes
function Invoke-Tool($o, [string]$Exe, [string]$ArgString, [switch]$Launch, [string]$Display = '') {
    $shown = if ($Display) { $Display } else { $ArgString }
    Write-Host ''
    Write-Host ('> ' + (Q $Exe) + ' ' + $shown)
    if ($o.DryRun) { Write-Host '[DryRun] not executed.'; return 0 }
    if ($Launch) {
        if ($ArgString) { Start-Process -FilePath $Exe -ArgumentList $ArgString | Out-Null } else { Start-Process -FilePath $Exe | Out-Null }
        Say 'Launched.'
        return 0
    }
    # Run through cmd so .bat files work, merge stderr, and stream every line (the GUI log pane reads this).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $psi.Arguments = '/d /s /c "' + (Q $Exe) + ' ' + $ArgString + ' 2>&1"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    while ($null -ne ($line = $proc.StandardOutput.ReadLine())) { Write-UELine $line }
    $proc.WaitForExit()
    return [int]$proc.ExitCode
}
function Get-EngineEditors([string]$engine) {
    # Names of the projects open in UnrealEditor.exe processes that run from this engine.
    $out = @()
    try { $procs = @(Get-CimInstance Win32_Process -Filter "Name='UnrealEditor.exe'" -ErrorAction Stop) } catch { $procs = @() }
    foreach ($e in $procs) {
        if (-not $e.ExecutablePath -or -not $e.ExecutablePath.StartsWith($engine, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $m = [regex]::Match([string]$e.CommandLine, '([^"\\/]+)\.uproject', 'IgnoreCase')
        $out += [pscustomobject]@{ Project = $(if ($m.Success) { $m.Groups[1].Value } else { '(no project)' }); CommandLine = [string]$e.CommandLine }
    }
    return $out
}
function Show-EditorStatus($ctx) {
    $mine = 0; $others = @()
    foreach ($e in (Get-EngineEditors $ctx.Engine)) {
        if ($e.CommandLine.IndexOf($ctx.File, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $e.Project -eq $ctx.Base) { $mine++ } else { $others += $e.Project }
    }
    if ($others.Count -gt 0) { Say ("Other editors open on this engine: " + ($others -join ', ') + ". Building with -NoHotReloadFromIDE so they do not block the compile.") }
    return $mine
}

# ============================================================ options
function New-UEOptions([string[]]$ArgList) {
    # Flags: -DryRun -Shipping -Development -Clean -NoEngineChanges -AllowEngineChanges -SkipEditorBuild -Force -Yes
    #        -Preview -Server -Uncooked -Trace.  Values: -Config -Map -Desc -SetLive -Target -Name
    # Bare words are kept in Bare; anything else is passed through to the engine / game.
    $valueOpts = @('desc', 'setlive', 'map', 'config', 'target', 'name')
    $flagOpts = @('dryrun', 'shipping', 'development', 'clean', 'noenginechanges', 'allowenginechanges', 'skipeditorbuild', 'trace',
                  'force', 'yes', 'preview', 'server', 'uncooked')
    $o = [pscustomobject]@{ Flags = @{}; Values = @{}; Bare = (New-Object System.Collections.Generic.List[string]); Pass = (New-Object System.Collections.Generic.List[string]); DryRun = $false }
    $argv = @($ArgList | Where-Object { $null -ne $_ })
    $i = 0
    while ($i -lt $argv.Count) {
        $a = [string]$argv[$i]
        if ($a -match '^-{1,2}([A-Za-z]+)$') {
            $n = $Matches[1].ToLower()
            if ($flagOpts -contains $n) { $o.Flags[$n] = $true; $i++; continue }
            if (($valueOpts -contains $n) -and (($i + 1) -lt $argv.Count)) { $o.Values[$n] = [string]$argv[$i + 1]; $i += 2; continue }
        } elseif ($a -match '^-{1,2}([A-Za-z]+)[=:](.*)$') {
            $n = $Matches[1].ToLower(); $v = $Matches[2]
            if ($valueOpts -contains $n) { $o.Values[$n] = $v; $i++; continue }
        }
        if ($a -notmatch '^-') { $o.Bare.Add($a) } else { $o.Pass.Add($a) }
        $i++
    }
    $o.DryRun = $o.Flags.ContainsKey('dryrun')
    return $o
}
function Has($o, [string]$n) { return $o.Flags.ContainsKey($n.ToLower()) }
function Val($o, [string]$n, [string]$d = '') { if ($o.Values.ContainsKey($n.ToLower())) { return [string]$o.Values[$n.ToLower()] } return $d }
function PassString($o) {
    $parts = @()
    foreach ($p in $o.Pass) { if ($p -match '\s' -and $p -notmatch '^".*"$') { $parts += (Q $p) } else { $parts += $p } }
    return ($parts -join ' ')
}
function Extra($ctx, [string]$key) { $x = Cfg $ctx $key ''; if ($x) { return ' ' + $x } return '' }
function EngineGuard($ctx, $o) { if ((Has $o 'noenginechanges') -or ((IsOn (Cfg $ctx 'NoEngineChanges' '0')) -and -not (Has $o 'allowenginechanges'))) { return ' -NoEngineChanges' } return '' }
function Header($ctx, $o, [string]$what) {
    Say $what
    Say "Project: $($ctx.File)"
    Say "Engine:  $($ctx.Engine)  [$($ctx.EngineHow)]"
    if ($o.DryRun) { Say 'DRY RUN: nothing will be executed.' }
}

# ============================================================ layout checks
function Test-UELayout($ctx) {
    $r = New-Object System.Collections.Generic.List[object]
    function Add-Check($lvl, $msg) { $r.Add([pscustomobject]@{ Level = $lvl; Message = $msg }) }
    if ($ctx.HasIni) { Add-Check 'OK' "Project.ini: $($ctx.IniPath)" } else { Add-Check 'WARN' "No Project.ini at the root ($($ctx.IniPath)). Defaults are used; Add Project writes one." }
    if ($ctx.Flat) {
        Add-Check 'WARN' "The .uproject sits directly in the root ($($ctx.File)). Standard: <Root>\$($ctx.Base)\$($ctx.Base).uproject. _Knowledge, _Builds and _Traces then share the folder with Content/Source. Nothing was moved."
    } else {
        $leaf = Split-Path -Leaf $ctx.Dir
        if ($leaf -ne $ctx.Base) { Add-Check 'WARN' "Project folder '$leaf' does not match the .uproject name '$($ctx.Base)'. Standard: <Root>\$($ctx.Base)\$($ctx.Base).uproject." }
        else { Add-Check 'OK' "Project folder: $($ctx.Dir)" }
    }
    $kn = Join-Path $ctx.Root '_Knowledge'
    if (Test-Path -LiteralPath $kn) { Add-Check 'OK' '_Knowledge folder present.' } else { Add-Check 'WARN' 'No _Knowledge folder at the root.' }
    foreach ($d in @(Get-ChildItem -LiteralPath $ctx.Root -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -ne '_Knowledge' -and $d.Name -match '(?i)knowledge|^design$|^docs?$|^reference') { Add-Check 'WARN' "Reference material looks like it is in '$($d.Name)\' rather than '_Knowledge\'. Not renamed." }
    }
    foreach ($f in @('_Builds', '_Traces')) { if (Test-Path -LiteralPath (Join-Path $ctx.Root $f)) { Add-Check 'OK' "$f folder present." } else { Add-Check 'WARN' "No $f folder at the root." } }
    $src = Join-Path $ctx.Dir 'Source'
    if (Test-Path -LiteralPath $src) {
        if (-not (Test-Path -LiteralPath (Join-Path $src "$($ctx.EditorTarget).Target.cs"))) { Add-Check 'WARN' "Editor target file $($ctx.EditorTarget).Target.cs not found under Source. Set EditorTarget in Project.ini." }
    } else { Add-Check 'INFO' 'No Source folder (Blueprint-only project): rebuild/build are not needed.' }
    if ($ctx.ServerTarget) { Add-Check 'OK' "Server target: $($ctx.ServerTarget)" } else { Add-Check 'INFO' 'No server target (no *Server.Target.cs): the server command is unavailable.' }
    $legacy = Join-Path $ctx.Root 'SteamConfig.ini'
    if (Test-Path -LiteralPath $legacy) { Add-Check 'INFO' 'Legacy SteamConfig.ini found: used as fallback for any [Steam] value Project.ini leaves blank.' }
    try {
        $s = Get-SteamSettings $ctx
        if ($s.AppId) {
            if ($s.AppId -notmatch '^\d+$') { Add-Check 'ERROR' "Steam AppId is not numeric: $($s.AppId)" }
            elseif (-not ($s.DepotId -match '^\d+$')) { Add-Check 'WARN' 'Steam AppId set but DepotId missing or not numeric.' }
            else { Add-Check 'OK' "Steam app $($s.AppId), depot $($s.DepotId)" }
        } else { Add-Check 'INFO' 'No Steam AppId: the steam command is unavailable.' }
    } catch { Add-Check 'ERROR' $_.Exception.Message }
    try { Resolve-UEEngine $ctx; Add-Check 'OK' "Engine: $($ctx.Engine) [$($ctx.EngineHow)], version $(Get-EngineVersion $ctx.Engine)" } catch { Add-Check 'ERROR' $_.Exception.Message }
    return $r.ToArray()
}
function Show-Checks($checks) {
    foreach ($c in $checks) { Write-UELine ("  {0,-5} {1}" -f $c.Level, $c.Message) }
    $w = @($checks | Where-Object { $_.Level -eq 'WARN' }).Count
    $e = @($checks | Where-Object { $_.Level -eq 'ERROR' }).Count
    Say "$e error(s), $w warning(s)."
    return $e
}

# ============================================================ add / remove
function New-ProjectIniText($ctx, [string]$name) {
    $rel = if ($ctx.Flat) { '.' } else { $ctx.Dir.Substring($ctx.Root.Length).TrimStart('\') }
    $io = '0'
    $dg = Join-Path $ctx.Dir 'Config\DefaultGame.ini'
    if ((Test-Path -LiteralPath $dg) -and (Select-String -LiteralPath $dg -Pattern '^\s*bUseIoStore\s*=\s*True' -Quiet)) { $io = '1' }
    $legacy = Read-IniFile (Join-Path $ctx.Root 'SteamConfig.ini')
    $L = @{}; if ($legacy) { $L = $legacy[''] }
    $lines = @(
        '; Project.ini - read by the shared Unreal project launcher (_Launcher\README.md). One per project root.',
        '; Paths are relative to this folder. NEVER put a password, token or Steam Guard code in here.',
        '',
        '[Project]',
        "Name=$name",
        '; Folder under this root that holds the .uproject ("." = the root itself, which is non-standard)',
        "ProjectDir=$rel",
        "Uproject=$(Split-Path -Leaf $ctx.File)",
        "; Blank = use the .uproject's EngineAssociation (detected: $($ctx.Assoc)). EnginePath overrides everything.",
        'EngineAssociation=',
        'EnginePath=',
        "EditorTarget=$($ctx.EditorTarget)",
        "ClientTarget=$($ctx.ClientTarget)",
        "ServerTarget=$($ctx.ServerTarget)",
        '; Map for "play" when none is given, e.g. /Game/Maps/L_Test. Blank = project default.',
        'DefaultMap=',
        'ClientConfig=Development',
        '; 1 = pass -iostore to BuildCookRun',
        "UseIoStore=$io",
        '; 1 = editor builds fail instead of modifying any existing engine file (project modules only)',
        'NoEngineChanges=0',
        '; Optional: EditorConfig ServerConfig CookCultures PlayResX PlayResY PlayLog TraceChannels',
        ';           ExtraUBTArgs ExtraUATArgs ExtraServerUATArgs ExtraEditorArgs ExtraGameArgs',
        '',
        '[Steam]',
        '; Blank AppId = no Steam uploads. Credentials come from steamcmd''s login cache or STEAM_PASSWORD, never this file.',
        "AppId=$($L['AppId'])",
        "DepotId=$($L['DepotId'])",
        "ServerDepotId=$($L['ServerDepotId'])",
        '; Branch to set live after upload (blank = upload only)',
        "Branch=$($L['Branch'])",
        "Description=$($L['Description'])",
        '; Folder under _Builds uploaded as the client depot (default Windows)',
        'ContentDir=Windows',
        "SteamCmdPath=$($L['SteamCmdPath'])",
        '; Steam account name with upload rights (not secret). Blank = STEAM_USERNAME environment variable.',
        "Account=$($L['SteamUser'])"
    )
    return ($lines -join "`r`n") + "`r`n"
}
function New-LaunchStub([string]$root, [string]$name, [bool]$dry) {
    $stub = Join-Path $root 'Launch.bat'
    if (Test-Path -LiteralPath $stub) { Say "Launch.bat already exists, left as is: $stub"; return }
    $launcher = Norm $script:LauncherDir
    $rel = if ((Split-Path -Parent (Norm $root)) -eq (Split-Path -Parent $launcher)) { '..\' + (Split-Path -Leaf $launcher) } else { $launcher }
    $lines = @(
        '@echo off',
        'rem Opens the shared Unreal project launcher on this project. Created by the launcher (Add Project).',
        'setlocal',
        'set "UEL="',
        'if defined UPROJECT_LAUNCHER_DIR if exist "%UPROJECT_LAUNCHER_DIR%\Launcher.bat" set "UEL=%UPROJECT_LAUNCHER_DIR%"',
        'if not defined UEL for /f "skip=2 tokens=2*" %%A in (''reg query "HKCU\Software\UProjectLauncher" /v Dir 2^>nul'') do set "UEL=%%B"',
        'if defined UEL if not exist "%UEL%\Launcher.bat" set "UEL="',
        $(if ($rel.StartsWith('..\')) { "if not defined UEL if exist `"%~dp0$rel\Launcher.bat`" set `"UEL=%~dp0$rel`"" } else { 'rem (launcher is not next to this project; using its absolute path)' }),
        "if not defined UEL if exist `"$launcher\Launcher.bat`" set `"UEL=$launcher`"",
        'if not defined UEL (',
        '  echo Could not find the Unreal project launcher. Set UPROJECT_LAUNCHER_DIR or run "ue install" in the launcher folder.',
        '  pause',
        '  exit /b 1',
        ')',
        "call `"%UEL%\Launcher.bat`" -Project `"$name`""
    )
    Say "Create $stub"
    if (-not $dry) { [IO.File]::WriteAllText($stub, (($lines -join "`r`n") + "`r`n"), (New-Object Text.ASCIIEncoding)) }
}
function Add-UEProject([string]$Path, [string]$Name = '', [switch]$DryRun) {
    $r = Resolve-AddPath $Path
    $root = Norm $r.Root
    $existing = @(Get-UEProjects)
    foreach ($e in $existing) { if ($e.Root -eq $root) { Fail "$root is already registered as '$($e.Name)'." } }
    $ctx = New-UEContext $root $r.File
    if (-not $Name) { $Name = $ctx.Name }
    if ($Name -match '[\\/:*?"<>|]' -or $Name -match '^-') { Fail "Invalid project name '$Name'." }
    if (@($existing | Where-Object { $_.Name -eq $Name }).Count -gt 0) { Fail "A project named '$Name' is already registered. Pick another with -Name." }
    if (@('list', 'add', 'remove', 'help', 'gui', 'install') -contains $Name.ToLower()) { Fail "'$Name' is a reserved word. Pick another with -Name." }
    Say "Add project '$Name'"
    Say "Root:     $root"
    Say "Uproject: $($ctx.File)"
    if ($r.Note) { Say $r.Note }
    if ($DryRun) { Say 'DRY RUN: nothing will be written.' }
    if ($ctx.HasIni) { Say 'Project.ini already exists, left as is.' }
    else {
        $text = New-ProjectIniText $ctx $Name
        Say "Write $($ctx.IniPath):"
        ($text -split "`r`n") | Where-Object { $_ -ne '' -and -not $_.StartsWith(';') } | ForEach-Object { Write-Host "    $_" }
        if (-not $DryRun) { Write-TextFile $ctx.IniPath $text }
    }
    foreach ($f in @('_Knowledge', '_Builds', '_Traces')) {
        $p = Join-Path $root $f
        if (-not (Test-Path -LiteralPath $p)) {
            Say "Create $p"; if (-not $DryRun) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
        }
    }
    $stored = ConvertTo-StoredRoot $root
    if (-not $DryRun) {
        $items = @($existing | ForEach-Object { [pscustomobject]@{ name = $_.Name; root = $_.Stored } })
        $items += [pscustomobject]@{ name = $Name; root = $stored }
        Write-Registry $items
    }
    Say "Register '$Name' -> $stored  (in $(Get-UERegistryFile))"
    New-LaunchStub $root $Name ([bool]$DryRun)
    $ctx2 = if ($DryRun) { $ctx } else { New-UEContext $root $r.File }
    Say 'Layout check (nothing is ever moved or renamed):'
    [void](Show-Checks (Test-UELayout $ctx2))
    return 0
}
function Set-UEProjectOrder([string[]]$Names) {
    # Rewrites projects.json in the given order (the list order in the launcher). Names not given keep their relative order at the end.
    $items = @(Read-Registry)
    $out = @()
    foreach ($n in $Names) { $m = $items | Where-Object { $_.name -eq $n } | Select-Object -First 1; if ($m -and -not ($out -contains $m)) { $out += $m } }
    foreach ($i in $items) { if (-not ($out -contains $i)) { $out += $i } }
    Write-Registry $out
}
function Remove-UEProject([string]$Name) {
    $existing = @(Get-UEProjects)
    $hit = @($existing | Where-Object { $_.Name -eq $Name })
    if ($hit.Count -eq 0) { Fail "No registered project named '$Name'." }
    $items = @($existing | Where-Object { $_.Name -ne $Name } | ForEach-Object { [pscustomobject]@{ name = $_.Name; root = $_.Stored } })
    Write-Registry $items
    Say "Unregistered '$Name' ($($hit[0].Root)). Nothing was deleted: Project.ini, folders and any Launch.bat stay."
    return 0
}

# ============================================================ commands
function Cmd-Info($ctx, $o) {
    Resolve-UEEngine $ctx
    Header $ctx $o 'Info'
    Say "Root:          $($ctx.Root)"
    Say "Name:          $($ctx.Name)   EngineAssociation '$($ctx.Assoc)'"
    Say "Project dir:   $($ctx.Dir)$(if ($ctx.Flat) { '   (NON-STANDARD: .uproject in the root)' })"
    Say "Engine:        version $(Get-EngineVersion $ctx.Engine), installed build: $($ctx.IsInstalledEngine)"
    Say "Targets:       editor $($ctx.EditorTarget), client $($ctx.ClientTarget), server $(if ($ctx.ServerTarget) { $ctx.ServerTarget } else { '(none)' })"
    Say "Builds:        $($ctx.BuildsDir)"
    Say "Traces:        $($ctx.TracesDir)"
    Say "Project.ini:   $(if ($ctx.HasIni) { $ctx.IniPath } else { '(none, defaults)' })"
    Say "IoStore:       $(if (IsOn (Cfg $ctx 'UseIoStore' '0')) { 'on' } else { 'off' })"
    Say "Editor build:  $(Get-EditorBuildSummary $ctx)"
    Say "Client build:  $(Get-BuildSummary (Join-Path $ctx.BuildsDir 'Windows') $ctx.ClientTarget)"
    if ($ctx.ServerTarget) { Say "Server build:  $(Get-BuildSummary (Join-Path $ctx.BuildsDir 'WindowsServer') $ctx.ServerTarget)" }
    return 0
}
function Cmd-Validate($ctx, $o) {
    Say "Validate $($ctx.Name)  ($($ctx.Root))"
    $e = Show-Checks (Test-UELayout $ctx)
    if ($e -gt 0) { return 1 }
    return 0
}
function Cmd-BuildEditor($ctx, $o, [bool]$Rebuild) {
    Resolve-UEEngine $ctx
    Header $ctx $o $(if ($Rebuild) { 'Clean rebuild editor (Rebuild.bat: deletes and rebuilds the target binaries)' } else { 'Build editor (Build.bat)' })
    if ($Rebuild) {
        # Rebuild.bat cleans every module of the target, including binary-only plugins (bUsePrecompiled, no .cpp).
        # Their DLLs cannot be rebuilt from source, so a clean deletes them for good. Refuse unless -Force.
        $pd = Join-Path (Split-Path -Parent $ctx.File) 'Plugins'
        $bin = @()
        if (Test-Path -LiteralPath $pd) {
            $bin = @(Get-ChildItem -LiteralPath $pd -Recurse -File -Filter *.uplugin -ErrorAction SilentlyContinue | Where-Object {
                $src = Join-Path $_.DirectoryName 'Source'
                (Test-Path -LiteralPath $src) -and -not (Get-ChildItem -LiteralPath $src -Recurse -File -Filter *.cpp -ErrorAction SilentlyContinue | Select-Object -First 1)
            } | ForEach-Object { $_.BaseName })
        }
        if ($bin.Count -gt 0) {
            Warn ("Binary-only plugins (no source, their DLLs would be deleted and not rebuilt): " + ($bin -join ', '))
            if (-not (Has $o 'force')) { Fail 'Clean rebuild refused. Run rebuild without -Clean (incremental Build.bat), or add -Force after backing up those plugins'' Binaries.' }
        }
    }
    $mine = Show-EditorStatus $ctx
    if ($mine -gt 0) { Warn "This project's own editor is open. It holds the module DLL, so linking can fail. Close it or use Live Coding (Ctrl+Alt+F11)." }
    $cfg = Val $o 'config' (Cfg $ctx 'EditorConfig' 'Development')
    $target = Val $o 'target' $ctx.EditorTarget
    $bat = Join-Path $ctx.Engine $(if ($Rebuild) { 'Engine\Build\BatchFiles\Rebuild.bat' } else { 'Engine\Build\BatchFiles\Build.bat' })
    $a = "$target Win64 $cfg -Project=$(Q $ctx.File) -WaitMutex -NoHotReloadFromIDE" + (EngineGuard $ctx $o) + (Extra $ctx 'ExtraUBTArgs')
    $ps = PassString $o; if ($ps) { $a += " $ps" }
    return (Invoke-Tool $o $bat $a)
}
function Cmd-OpenEditor($ctx, $o) {
    Resolve-UEEngine $ctx
    Header $ctx $o 'Open editor'
    $a = Q $ctx.File
    $ps = PassString $o; if ($ps) { $a += " $ps" }
    return (Invoke-Tool $o $ctx.EditorExe $a -Launch)
}
function Cmd-Play($ctx, $o, [string]$extraArgs = '') {
    Resolve-UEEngine $ctx
    Header $ctx $o 'Play uncooked (editor binary in -game mode, straight from Content)'
    $map = Val $o 'map'
    if (-not $map -and $o.Bare.Count -gt 0) { $map = $o.Bare[0] }
    if (-not $map) { $map = Cfg $ctx 'DefaultMap' }
    $a = Q $ctx.File
    if ($map) { $a += " $map" }
    $a += ' -game'
    $pl = @($o.Pass | ForEach-Object { $_.ToLower() })
    if (-not (($pl -contains '-fullscreen') -or ($pl -contains '-windowed'))) { $a += " -windowed -ResX=$(Cfg $ctx 'PlayResX' '1920') -ResY=$(Cfg $ctx 'PlayResY' '1080')" }
    if (IsOn (Cfg $ctx 'PlayLog' '0')) { $a += ' -log' }
    $a += (Extra $ctx 'ExtraEditorArgs') + $extraArgs
    $ps = PassString $o; if ($ps) { $a += " $ps" }
    return (Invoke-Tool $o $ctx.EditorExe $a -Launch)
}
function Pick-Config($ctx, $o, [string]$key) {
    if (Has $o 'shipping') { return 'Shipping' }
    if (Has $o 'development') { return 'Development' }
    $c = Val $o 'config'
    if ($c) { return $c }
    foreach ($b in $o.Bare) { if ($b -match '^(Development|Shipping|DebugGame|Test)$') { return (Get-Culture).TextInfo.ToTitleCase($b.ToLower()) -replace 'Debuggame', 'DebugGame' } }
    return (Cfg $ctx $key 'Development')
}
function Get-UatCommon($ctx, $o) {
    $a = "-project=$(Q $ctx.File) -noP4 -utf8output -platform=Win64 -nocompileeditor"
    if ($ctx.IsInstalledEngine) { $a += " -installed -unrealexe=$(Q $ctx.EditorCmd)" }
    $ddc = if (Has $o 'clean') { 'Cold' } else { 'Warm' }
    $a += " -build -cook -CookCultures=$(Cfg $ctx 'CookCultures' 'en') -unversionedcookedcontent"
    $a += " -additionalcookeroptions=$(Q "-nomcp -DDC=$ddc")"
    $a += ' -zenstore -pak'
    if (IsOn (Cfg $ctx 'UseIoStore' '0')) { $a += ' -iostore' }
    $a += ' -compressed -stage -manifests'
    $a += " -archive -archivedirectory=$(Q $ctx.BuildsDir)"
    return $a
}
function Build-EditorStep($ctx, $o) {
    if (Has $o 'skipeditorbuild') { Say 'Editor build skipped (-SkipEditorBuild).'; return 0 }
    Say "Step 1 of 2: build $($ctx.EditorTarget) Win64 Development"
    $bat = Join-Path $ctx.Engine 'Engine\Build\BatchFiles\Build.bat'
    $a = "$($ctx.EditorTarget) Win64 Development -Project=$(Q $ctx.File) -WaitMutex -NoHotReloadFromIDE" + (EngineGuard $ctx $o) + (Extra $ctx 'ExtraUBTArgs')
    return (Invoke-Tool $o $bat $a)
}
function Cmd-Client($ctx, $o) {
    Resolve-UEEngine $ctx
    $cfg = Pick-Config $ctx $o 'ClientConfig'
    Header $ctx $o "Build client: Win64 $cfg -> $($ctx.BuildsDir)\Windows"
    if ((Show-EditorStatus $ctx) -gt 0 -and -not (Has $o 'force')) { Fail "This project's own editor is open. Close it so its binaries can be rebuilt (or add -Force)." }
    if (Has $o 'clean') { Say 'Clean: cook-only DDC starts cold (slow).' }
    $rc = Build-EditorStep $ctx $o
    if ($rc -ne 0) { Fail "Editor build failed (exit $rc)." }
    Say 'Step 2 of 2: build, cook, stage, package'
    $uat = Join-Path $ctx.Engine 'Engine\Build\BatchFiles\RunUAT.bat'
    $a = 'BuildCookRun ' + (Get-UatCommon $ctx $o) + " -clientconfig=$cfg" + (Extra $ctx 'ExtraUATArgs')
    $ps = PassString $o; if ($ps) { $a += " $ps" }
    $rc = Invoke-Tool $o $uat $a
    if ($rc -ne 0) { Fail "BuildCookRun failed (exit $rc). See %APPDATA%\Unreal Engine\AutomationTool\Logs." }
    if (-not $o.DryRun) { Say "Done: $(Get-BuildSummary (Join-Path $ctx.BuildsDir 'Windows') $ctx.ClientTarget)" }
    return 0
}
function Cmd-Server($ctx, $o, [bool]$NoEditorStep = $false) {
    if (-not $ctx.ServerTarget) { Fail "No server target (no *Server.Target.cs under $($ctx.Dir)\Source and no ServerTarget in Project.ini). This project has no dedicated server." }
    Resolve-UEEngine $ctx
    $cfg = Pick-Config $ctx $o 'ServerConfig'
    Header $ctx $o "Build server: $($ctx.ServerTarget) Win64 $cfg -> $($ctx.BuildsDir)\WindowsServer"
    if ($ctx.IsInstalledEngine) { Warn 'Installed (launcher / promoted) engine: dedicated servers normally need a source-built engine.' }
    if ((Show-EditorStatus $ctx) -gt 0 -and -not (Has $o 'force')) { Fail "This project's own editor is open. Close it first (or add -Force)." }
    $rc = if ($NoEditorStep) { Say 'Editor already built for the client step.'; 0 } else { Build-EditorStep $ctx $o }
    if ($rc -ne 0) { Fail "Editor build failed (exit $rc)." }
    $uat = Join-Path $ctx.Engine 'Engine\Build\BatchFiles\RunUAT.bat'
    $a = 'BuildCookRun ' + (Get-UatCommon $ctx $o) + " -server -noclient -serverplatform=Win64 -serverconfig=$cfg" + (Extra $ctx 'ExtraServerUATArgs')
    $ps = PassString $o; if ($ps) { $a += " $ps" }
    $rc = Invoke-Tool $o $uat $a
    if ($rc -ne 0) { Fail "BuildCookRun (server) failed (exit $rc)." }
    return 0
}
# Package game: the client always; the dedicated server too when the project has a server target.
function Cmd-Package($ctx, $o) {
    if ($ctx.ServerTarget) { Say "Package game: client ($($ctx.ClientTarget)), then server ($($ctx.ServerTarget))." }
    else { Say "Package game: client only ($($ctx.ClientTarget)); this project has no server target." }
    $rc = Cmd-Client $ctx $o
    if ($rc -ne 0 -or -not $ctx.ServerTarget) { return $rc }
    return (Cmd-Server $ctx $o $true)
}
function Find-PackagedExe([string]$dir, [string]$name) {
    $c = Join-Path $dir "$name.exe"
    if (Test-Path -LiteralPath $c) { return $c }
    if (Test-Path -LiteralPath $dir) {
        $x = @(Get-ChildItem -LiteralPath $dir -Filter '*.exe' -File | Where-Object { $_.Name -notmatch 'CrashReport|CEFSub|Setup|Prereq' })
        if ($x.Count -gt 0) { return $x[0].FullName }
    }
    return $c
}
function Get-BuildSummary([string]$dir, [string]$name) {
    if (-not (Test-Path -LiteralPath $dir)) { return 'none' }
    $exe = Find-PackagedExe $dir $name
    if (-not (Test-Path -LiteralPath $exe)) { return "none (no $name.exe in $dir)" }
    $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue)
    $mb = [math]::Round((($files | Measure-Object Length -Sum).Sum) / 1MB, 0)
    return ("{0}  {1:yyyy-MM-dd HH:mm}  {2} MB" -f (Split-Path -Leaf $exe), (Get-Item -LiteralPath $exe).LastWriteTime, $mb)
}
function Get-EditorBuildSummary($ctx) {
    # Editor builds never go to _Builds: UBT writes them to the project's Binaries\Win64 and rewrites <EditorTarget>.target
    # (the build receipt) at the end of every successful editor build or rebuild, so its time is the last editor build.
    # Size = the project's and its plugins' editor DLLs (UnrealEditor-*.dll).
    $bin = Join-Path $ctx.Dir 'Binaries\Win64'
    $receipt = Join-Path $bin ($ctx.EditorTarget + '.target')
    if (-not (Test-Path -LiteralPath $receipt)) { return "missing (no $($ctx.EditorTarget).target in $bin; rebuild the editor)" }
    $dlls = @(Get-ChildItem -Path (Join-Path $bin 'UnrealEditor-*.dll'), (Join-Path $ctx.Dir 'Plugins\*\Binaries\Win64\UnrealEditor-*.dll'),
        (Join-Path $ctx.Dir 'Plugins\*\*\Binaries\Win64\UnrealEditor-*.dll') -File -ErrorAction SilentlyContinue)
    $mb = [math]::Round((($dlls | Measure-Object Length -Sum).Sum) / 1MB, 0)
    return ("{0}  {1:yyyy-MM-dd HH:mm}  {2} MB in {3} editor DLLs" -f (Split-Path -Leaf $receipt), (Get-Item -LiteralPath $receipt).LastWriteTime, $mb, $dlls.Count)
}
function Get-T3CodeDir { return (Join-Path $script:LauncherDir 'T3Code') }
function Open-T3Code([switch]$DryRun) {
    # Launches the T3 Code desktop app from its repo next to the launcher (T3Code\). T3 Code is a Node/Electron
    # monorepo, so it starts the way its launcher script did: `vp run start:desktop` in the repo root
    # (Vite+ env from %APPDATA%\vite-plus\env.ps1 when present). That runs the already-built apps\desktop\dist-electron;
    # it does not rebuild. The console stays minimized while the app runs and stays open with the error if it fails.
    $d = Get-T3CodeDir
    if (-not (Test-Path -LiteralPath (Join-Path $d 'package.json'))) { Fail "T3 Code repo not found: $d (no package.json)" }
    if (-not (Test-Path -LiteralPath (Join-Path $d 'apps\desktop\dist-electron\main.cjs'))) { Say "Warning: apps\desktop\dist-electron\main.cjs is missing; T3 Code needs a desktop build (vp run build:desktop) first." }
    $script = @(
        "`$host.UI.RawUI.WindowTitle = 'T3 Code (console)'",
        "`$vpEnv = Join-Path `$env:APPDATA 'vite-plus\env.ps1'",
        "if (Test-Path -LiteralPath `$vpEnv) { . `$vpEnv }",
        "`$env:TUNNEL_TRANSPORT_PROTOCOL = 'http2'",
        "vp run start:desktop",
        "if (`$LASTEXITCODE) { Write-Host ''; Write-Host ('T3 Code exited with code ' + `$LASTEXITCODE + '. See the output above.') -ForegroundColor Red; Read-Host 'Press Enter to close' }"
    ) -join "`n"
    Say "Launch T3 Code: vp run start:desktop  in $d  (minimized console)"
    if ($DryRun) { Say '[DryRun] not launched.'; return 0 }
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    Start-Process -FilePath 'powershell.exe' -WorkingDirectory $d -WindowStyle Minimized -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc" | Out-Null
    return 0
}function Cmd-Run($ctx, $o) {
    if (Has $o 'trace') { return (Cmd-Trace $ctx $o) }
    $isServer = Has $o 'server'
    $dir = Join-Path $ctx.BuildsDir $(if ($isServer) { 'WindowsServer' } else { 'Windows' })
    $name = if ($isServer) { $(if ($ctx.ServerTarget) { $ctx.ServerTarget } else { $ctx.Base + 'Server' }) } else { $ctx.ClientTarget }
    Resolve-UEEngine $ctx
    Header $ctx $o $(if ($isServer) { 'Run packaged dedicated server' } else { 'Run packaged client' })
    $exe = Find-PackagedExe $dir $name
    if (-not (Test-Path -LiteralPath $exe)) { Fail "Packaged build not found: $exe. Build it first ($(if ($isServer) { 'server' } else { 'client' }))." }
    $a = if ($isServer) { '-log' } else { (Extra $ctx 'ExtraGameArgs').Trim() }
    $ps = PassString $o; if ($ps) { $a = ($a + " $ps").Trim() }
    return (Invoke-Tool $o $exe $a -Launch)
}
function Cmd-Trace($ctx, $o) {
    $channels = Cfg $ctx 'TraceChannels' 'cpu,gpu,frame,bookmark,log,rhi,rendercommands,loadtime,file,counters,task,slate,niagara,animation'
    $traceFile = Join-Path $ctx.TracesDir ($ctx.Base + '_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.utrace')
    $traceArgs = "-tracefile=$(Q $traceFile) -trace=$channels"
    Say "Trace file: $traceFile  (quit the game normally so the trace finishes writing)"
    if ((-not $o.DryRun) -and (-not (Test-Path -LiteralPath $ctx.TracesDir))) { New-Item -ItemType Directory -Force -Path $ctx.TracesDir | Out-Null }
    if (Has $o 'uncooked') { return (Cmd-Play $ctx $o " $traceArgs") }
    Resolve-UEEngine $ctx
    Header $ctx $o 'Trace (packaged client + Unreal Insights)'
    $exe = Find-PackagedExe (Join-Path $ctx.BuildsDir 'Windows') $ctx.ClientTarget
    if (-not (Test-Path -LiteralPath $exe)) { Fail "Packaged build not found: $exe. Build the client first, or use trace -Uncooked." }
    $a = $traceArgs + (Extra $ctx 'ExtraGameArgs')
    $ps = PassString $o; if ($ps) { $a += " $ps" }
    return (Invoke-Tool $o $exe $a -Launch)
}

# ============================================================ Steam
function Get-SteamSettings($ctx) {
    $S = @{}
    foreach ($k in $ctx.S.Keys) { $S[$k] = $ctx.S[$k] }
    $legacyPath = Join-Path $ctx.Root 'SteamConfig.ini'
    $legacy = Read-IniFile $legacyPath
    $L = @{}; if ($legacy) { $L = $legacy[''] }
    foreach ($src in @(@{ Name = 'Project.ini [Steam]'; H = $S }, @{ Name = 'SteamConfig.ini'; H = $L })) {
        foreach ($k in $src.H.Keys) { if ($k -match '(?i)pass|secret|token|guard') { Fail "$($src.Name) contains a '$k' entry. Credentials must never be stored in files. Remove it." } }
    }
    $map = @{ Account = 'SteamUser' }
    foreach ($k in @('AppId', 'DepotId', 'ServerDepotId', 'Branch', 'Description', 'ContentDir', 'SteamCmdPath', 'Account', 'Preview', 'Exclude')) {
        if (-not $S[$k]) { $lk = if ($map.ContainsKey($k)) { $map[$k] } else { $k }; if ($L[$lk]) { $S[$k] = $L[$lk] } }
    }
    return [pscustomobject]@{
        AppId = [string]$S['AppId']; DepotId = [string]$S['DepotId']; ServerDepotId = [string]$S['ServerDepotId']
        Branch = [string]$S['Branch']; Description = [string]$S['Description']; ContentDir = [string]$S['ContentDir']
        SteamCmdPath = [string]$S['SteamCmdPath']; Account = [string]$S['Account']; Preview = [string]$S['Preview']; Exclude = [string]$S['Exclude']
    }
}
function Find-SteamCmd($ctx, $s) {
    $cands = @()
    if ($s.SteamCmdPath) { $cands += $(if ([IO.Path]::IsPathRooted($s.SteamCmdPath)) { $s.SteamCmdPath } else { Join-Path $ctx.Root $s.SteamCmdPath }) }
    $cands += (Join-Path $script:LauncherDir 'Steamworks_SDK\tools\ContentBuilder\builder\steamcmd.exe')
    $cands += (Join-Path $script:LauncherDir 'steamcmd\steamcmd.exe')
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    $g = Get-Command steamcmd.exe -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    Fail ('steamcmd.exe not found. Tried: ' + ($cands -join '; ') + ' and PATH. Set SteamCmdPath in Project.ini [Steam].')
}
function Cmd-Steam($ctx, $o) {
    $s = Get-SteamSettings $ctx
    $isServer = Has $o 'server'
    $app = $s.AppId
    $depot = if ($isServer) { $s.ServerDepotId } else { $s.DepotId }
    if ($app -notmatch '^\d+$') { Fail 'Steam AppId is missing or not numeric (Project.ini [Steam]).' }
    if ($depot -notmatch '^\d+$') { Fail ("Steam " + $(if ($isServer) { 'ServerDepotId' } else { 'DepotId' }) + ' is missing or not numeric (Project.ini [Steam]).') }
    $contentName = if ($isServer) { 'WindowsServer' } elseif ($s.ContentDir) { $s.ContentDir } else { 'Windows' }
    $content = Join-Path $ctx.BuildsDir $contentName
    Resolve-UEEngine $ctx
    Header $ctx $o "Upload to Steam: app $app depot $depot <- $content"
    $user = $s.Account
    if (-not $user) { $user = $env:STEAM_USERNAME }
    if (-not $user) {
        $legacyCmd = Join-Path $script:LauncherDir 'Steamworks_SDK\steam\config.cmd'
        if (Test-Path -LiteralPath $legacyCmd) { foreach ($l in (Get-Content -LiteralPath $legacyCmd)) { if ($l -match '^\s*(?:set\s+)?"?STEAM_USERNAME=(.*?)"?\s*$') { $user = $Matches[1].Trim() } } }
    }
    if (-not $user -or $user -match '^YOUR_') { Fail 'No Steam account. Set Account in Project.ini [Steam] or the STEAM_USERNAME environment variable.' }
    $userShown = $user.Substring(0, [Math]::Min(2, $user.Length)) + '***'
    $steamcmd = Find-SteamCmd $ctx $s
    if (-not (Test-Path -LiteralPath $content)) { Fail "Content folder not found: $content. Build first." }
    $files = @(Get-ChildItem -LiteralPath $content -Recurse -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { Fail "Content folder is empty: $content" }
    $mb = [math]::Round((($files | Measure-Object Length -Sum).Sum) / 1MB, 1)
    $desc = Val $o 'desc' $s.Description
    if (-not $desc) { $desc = $ctx.Name + ' build ' + (Get-Date -Format 'yyyy-MM-dd HH:mm') }
    $branch = Val $o 'setlive' $s.Branch
    $preview = if ((Has $o 'preview') -or (IsOn $s.Preview)) { '1' } else { '0' }
    $scriptsDir = Join-Path $ctx.BuildsDir '_steam\scripts'
    $outDir = Join-Path $ctx.BuildsDir '_steam\output'
    $depotVdf = Join-Path $scriptsDir "depot_build_$depot.vdf"
    $appVdf = Join-Path $scriptsDir "app_build_$app.vdf"
    $excl = @('*.pdb', '*.debug', '.DS_Store', 'Thumbs.db', 'desktop.ini')
    if ($s.Exclude) { $excl += @($s.Exclude.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $dv = @('"DepotBuild"', '{', "`t`"DepotID`" `"$depot`"", "`t`"FileMapping`"", "`t{", "`t`t`"LocalPath`" `"*`"", "`t`t`"DepotPath`" `".`"", "`t`t`"Recursive`" `"1`"", "`t}")
    foreach ($e in $excl) { $dv += "`t`"FileExclusion`" `"$e`"" }
    $dv += '}'
    $av = @('"AppBuild"', '{', "`t`"AppID`" `"$app`"", "`t`"Desc`" `"$($desc -replace '"', "'")`"", "`t`"Preview`" `"$preview`"",
            "`t`"ContentRoot`" `"$($content -replace '\\', '/')`"", "`t`"BuildOutput`" `"$($outDir -replace '\\', '/')`"", "`t`"Verbose`" `"0`"")
    if ($branch) { $av += "`t`"SetLive`" `"$branch`"" }
    $av += @("`t`"Depots`"", "`t{", "`t`t`"$depot`" `"$(Split-Path -Leaf $depotVdf)`"", "`t}", '}')
    $hasPw = [bool]$env:STEAM_PASSWORD
    Say "Content:  $content ($($files.Count) files, $mb MB)"
    Say "Account:  $userShown   password: $(if ($hasPw) { 'STEAM_PASSWORD env var (never shown)' } else { 'steamcmd login cache (or it prompts)' })"
    Say "SetLive:  $(if ($branch) { $branch } else { '(none, build is not set live)' })   Preview: $preview   Desc: $desc"
    Say "steamcmd: $steamcmd"
    Write-Host '--- app build vdf ---'; $av | ForEach-Object { Write-Host $_ }
    Write-Host '--- depot build vdf ---'; $dv | ForEach-Object { Write-Host $_ }
    $shown = "+login $userShown" + $(if ($hasPw) { ' ********' } else { '' }) + " +run_app_build $(Q $appVdf) +quit"
    if ($o.DryRun) { Write-Host ''; Write-Host ('> ' + (Q $steamcmd) + ' ' + $shown); Write-Host '[DryRun] VDF files not written, steamcmd not executed.'; return 0 }
    if ($preview -eq '0' -and -not (Has $o 'yes')) {
        $ans = Read-Host "This UPLOADS $mb MB to Steam app $app depot $depot. Type YES to continue"
        if ($ans -cne 'YES') { Say 'Cancelled.'; return 1 }
    }
    New-Item -ItemType Directory -Force -Path $scriptsDir, $outDir | Out-Null
    Set-Content -LiteralPath $depotVdf -Value $dv -Encoding ASCII
    Set-Content -LiteralPath $appVdf -Value $av -Encoding ASCII
    $real = "+login $user" + $(if ($hasPw) { ' ' + (Q $env:STEAM_PASSWORD) } else { '' }) + " +run_app_build $(Q $appVdf) +quit"
    Write-Host ''; Write-Host ('> ' + (Q $steamcmd) + ' ' + $shown)
    # Not through Invoke-Tool: steamcmd may need the console for a password or Steam Guard prompt.
    $p = Start-Process -FilePath $steamcmd -ArgumentList $real -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) { Fail "steamcmd exited with code $($p.ExitCode). Logs: $outDir" }
    Say 'Upload finished.'
    return 0
}

# ============================================================ dispatcher + status for the GUI
$script:CommandMap = [ordered]@{
    rebuild = 'Rebuild editor'; editor = 'Open editor'; play = 'Play uncooked'
    package = 'Package game'; run = 'Run client'; steam = 'Upload to Steam'
    info = 'Info'; validate = 'Validate'
}
function Get-UECommands { return $script:CommandMap }
function Invoke-UECommand([string]$Name, [string]$Command, [string[]]$ArgList = @()) {
    $ctx = Get-UEContext $Name
    $o = New-UEOptions $ArgList
    $c = $Command.ToLower()
    $alias = @{ rebuildeditor = 'rebuild'; openeditor = 'editor'; playuncooked = 'play'; packagegame = 'package'; game = 'package'; playclient = 'run'; uploadsteam = 'steam' }
    if ($alias.ContainsKey($c)) { $c = $alias[$c] }
    if ($c -ne 'play' -and $c -ne 'package') { foreach ($b in $o.Bare) { $o.Pass.Add($b) }; $o.Bare.Clear() }
    switch ($c) {
        'rebuild'  { return (Cmd-BuildEditor $ctx $o (Has $o 'clean')) }   # Build.bat like the old batch script; -Clean = Rebuild.bat

        'editor'   { return (Cmd-OpenEditor $ctx $o) }
        'play'     { if (Has $o 'trace') { $o.Flags['uncooked'] = $true; return (Cmd-Trace $ctx $o) }; return (Cmd-Play $ctx $o) }
        'package'  { return (Cmd-Package $ctx $o) }
        'run'      { return (Cmd-Run $ctx $o) }
        'trace'    { return (Cmd-Trace $ctx $o) }   # old name, same as run -Trace
        'steam'    { return (Cmd-Steam $ctx $o) }
        'info'     { return (Cmd-Info $ctx $o) }
        'validate' { return (Cmd-Validate $ctx $o) }
    }
    Fail ("Unknown command '$Command'. Commands: " + ((@($script:CommandMap.Keys)) -join ', '))
}
function Get-UEStatus([string]$Name) {
    $st = [ordered]@{ Name = $Name; Root = ''; Uproject = ''; Project = ''; Engine = ''; EngineVersion = ''; EngineError = ''; Targets = ''; IoStore = ''; EditorBuild = ''; Client = ''; Server = ''; Warnings = 0; Errors = 0; Checks = @() }
    try { $ctx = Get-UEContext $Name } catch { $st.EngineError = $_.Exception.Message; return [pscustomobject]$st }
    $st.Root = $ctx.Root; $st.Uproject = $ctx.File; $st.Project = $ctx.Base
    $st.Targets = "editor $($ctx.EditorTarget), client $($ctx.ClientTarget), server $(if ($ctx.ServerTarget) { $ctx.ServerTarget } else { '(none)' })"
    $st.IoStore = $(if (IsOn (Cfg $ctx 'UseIoStore' '0')) { 'on (packages with -iostore)' } else { 'off' })
    $st.EditorBuild = Get-EditorBuildSummary $ctx
    $checks = @(Test-UELayout $ctx)
    $st.Checks = $checks
    $st.Warnings = @($checks | Where-Object { $_.Level -eq 'WARN' }).Count
    $st.Errors = @($checks | Where-Object { $_.Level -eq 'ERROR' }).Count
    if ($ctx.Engine) {
        $st.EngineVersion = Get-EngineVersion $ctx.Engine
        $st.Engine = "UE $($st.EngineVersion)  $($ctx.Engine)  ($($ctx.EngineHow))"
    } else { $st.EngineError = 'Engine not found (see Validate).' }
    $st.Client = Get-BuildSummary (Join-Path $ctx.BuildsDir 'Windows') $ctx.ClientTarget
    $st.Server = if ($ctx.ServerTarget) { Get-BuildSummary (Join-Path $ctx.BuildsDir 'WindowsServer') $ctx.ServerTarget } else { 'no server target' }
    return [pscustomobject]$st
}
function Install-UProjectLauncher {
    # Optional: records the launcher folder in HKCU so per-project Launch.bat stubs can find it after a move.
    $k = 'HKCU:\Software\UProjectLauncher'
    if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
    Set-ItemProperty -Path $k -Name Dir -Value (Norm $script:LauncherDir)
    Say "Recorded launcher folder in $k : $(Norm $script:LauncherDir)"
    return 0
}

Export-ModuleMember -Function Get-UELineLevel, Write-UELine, Get-UERegistryFile, Get-UEProjects, Add-UEProject, Remove-UEProject, Set-UEProjectOrder, Get-UEContext, Invoke-UECommand, Get-UEStatus, Get-UECommands, Open-T3Code, Get-T3CodeDir, Test-UELayout, Show-Checks, Install-UProjectLauncher, Resolve-AddPath, New-UEContext