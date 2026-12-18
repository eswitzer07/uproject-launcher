# ue.ps1 - command line for the shared Unreal project launcher. Normally run through ue.cmd.
#   ue list | ue add <root or .uproject> [-Name n] [-DryRun] | ue remove <name>
#   ue <name> <command> [args] [-DryRun]      ue gui [name]      ue install      ue help
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'UProjectLauncher.psm1') -Force -DisableNameChecking

function Show-Usage {
    $lines = @(
        'Unreal project launcher',
        '',
        '  ue list                                  registered projects',
        '  ue add <root folder | .uproject>         register a project, write Project.ini, always create missing _Knowledge/_Builds/_Traces + Launch.bat',
        '         [-Name <n>] [-DryRun]',
        '  ue remove <name>                         unregister only, deletes nothing',
        '  ue gui [name]                            open the launcher window',
        '  ue install                               (optional) record this folder in HKCU so Launch.bat stubs find it',
        '  ue t3 [-DryRun]                          launch T3 Code (vp run start:desktop in T3Code next to the launcher)',
        '',
        'Info (top of the window)',
        '  ue <name> info                           engine version, project, targets, IoStore, editor / client / server build',
        '  ue <name> validate                       check the folder layout, Project.ini, targets, Steam settings',
        '',
        'Editor',
        '  ue <name> rebuild                        clean + build the editor target (-NoHotReloadFromIDE -WaitMutex)',
        '  ue <name> editor                         open the editor',
        '  ue <name> play [map]                     run -game uncooked',
        '',
        'Client',
        '  ue <name> package [Development|Shipping] package game: client -> _Builds\Windows, plus server -> _Builds\WindowsServer',
        '                                           when the project has a *Server target (client only otherwise)  (-Clean -SkipEditorBuild -Force)',
        '  ue <name> run [-Trace] [-Server]         run the packaged client; -Trace records an Insights trace -> _Traces',
        '  ue <name> play [map] -Trace              uncooked run with an Insights trace',
        '',
        'Steam',
        '  ue <name> steam [-Server -Preview -Yes -Desc "..." -SetLive <branch>]   upload with steamcmd',
        '',
        'Every command accepts -DryRun (prints what it would run, runs nothing).',
        'Other -args are passed to the engine / game, e.g.  ue MyGame play /Game/Maps/Foo -fullscreen -log'
    )
    $lines | ForEach-Object { Write-Host $_ }
}

$argv = @($args)
$rc = 0
try {
    if ($argv.Count -eq 0 -or $argv[0] -match '^(-{0,2}help|-\?|/\?)$') { Show-Usage; exit 0 }
    $first = [string]$argv[0]
    $rest = @(); if ($argv.Count -gt 1) { $rest = @($argv[1..($argv.Count - 1)]) }
    switch -regex ($first) {
        '^list$' {
            $p = @(Get-UEProjects)
            Write-Host "[UE] Registry: $(Get-UERegistryFile)"
            if ($p.Count -eq 0) { Write-Host '[UE] No projects registered. Add one with: ue add <root folder or .uproject>' }
            foreach ($i in $p) { Write-Host ("  {0,-16} {1}{2}" -f $i.Name, $i.Root, $(if (-not $i.Exists) { '   (MISSING)' } else { '' })) }
            break
        }
        '^add$' {
            $path = ''; $name = ''; $dry = $false
            for ($i = 0; $i -lt $rest.Count; $i++) {
                $a = [string]$rest[$i]
                if ($a -match '^-{1,2}name$') { $name = [string]$rest[$i + 1]; $i++ }
                elseif ($a -match '^-{1,2}dryrun$') { $dry = $true }
                elseif (-not $path) { $path = $a }
                else { throw "Unexpected argument: $a" }
            }
            $rc = Add-UEProject -Path $path -Name $name -DryRun:$dry
            break
        }
        '^remove$' { if ($rest.Count -lt 1) { throw 'Usage: ue remove <name>' }; $rc = Remove-UEProject ([string]$rest[0]); break }
        '^gui$' {
            $g = Join-Path $PSScriptRoot 'LauncherGui.ps1'
            $ga = "-NoProfile -STA -ExecutionPolicy Bypass -File `"$g`""
            if ($rest.Count -gt 0) { $ga += " -Project `"$($rest[0])`"" }
            Start-Process -FilePath 'powershell.exe' -ArgumentList $ga -WindowStyle Hidden | Out-Null
            break
        }
        '^install$' { $rc = Install-UProjectLauncher; break }
        '^(t3|t3code)$' { $rc = Open-T3Code -DryRun:([bool]($rest | Where-Object { $_ -match '^-{1,2}dryrun$' })); break }
        default {
            if ($rest.Count -lt 1) { throw "Usage: ue $first <command>. Commands: $((@((Get-UECommands).Keys)) -join ', ')" }
            $cmdArgs = @(); if ($rest.Count -gt 1) { $cmdArgs = @($rest[1..($rest.Count - 1)]) }
            $rc = Invoke-UECommand -Name $first -Command ([string]$rest[0]) -ArgList $cmdArgs
        }
    }
} catch {
    Write-Host "[UE] ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
if ($rc -is [array]) { $rc = $rc[-1] }
if ($null -eq $rc) { $rc = 0 }
exit ([int]$rc)