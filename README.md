# UProject Launcher

A shared launcher for Unreal Engine projects on Windows: a command line (`ue.cmd`) and a window (`Launcher.bat` / `UProjectLauncher.exe`).

Put the launcher folder anywhere, for example next to your project folders. It is self-contained: every path is worked out
from this folder or from each project's own root. Nothing has to be copied into a project.

Projects are **only** added by hand. The launcher never scans for projects and never moves, renames or deletes
anything in a project.

## Features

- Register any number of Unreal projects and switch between them in one window.
- Build / rebuild the editor target, open the editor, play uncooked (optionally with an Insights trace).
- Package the game with BuildCookRun (client, plus dedicated server when the project has a `*Server` target).
- Run the packaged client or server.
- Upload builds to Steam with steamcmd.
- Engine lookup for launcher installs, source builds and custom locations.
- Layout validation for each project, with warnings only.
- Live log with colored errors and warnings, dry run for every command, one command at a time per project.
- A `Launch.bat` stub per project that opens the launcher on that project.

## Requirements

- Windows 10 or 11 with Windows PowerShell 5.1 (built in).
- Unreal Engine (Epic launcher install or source build).
- Optional: the Steamworks SDK `steamcmd` for Steam uploads.
- Optional: the C# compiler that ships with Windows (.NET Framework 4), only if you want to rebuild `UProjectLauncher.exe`.

## Installation

```bat
git clone https://github.com/eswitzer07/uproject-launcher.git
```

Or download the ZIP from GitHub and extract it. Put the folder wherever you keep your Unreal projects, e.g.
`D:\UnrealProjects\uproject-launcher` next to `D:\UnrealProjects\MyGame`.

Then either:

- double-click `UProjectLauncher.exe` (or `Launcher.bat`) to open the window, or
- put the folder on your `PATH` and use `ue` from any terminal.

Optional: run `ue install` once to record the launcher folder in `HKCU\Software\UProjectLauncher`, so the
per-project `Launch.bat` stubs can find it even if you move things around.

## Files

| File | What it is |
|---|---|
| `UProjectLauncher.psm1` | all the logic (registry, Project.ini, engine lookup, every command) |
| `ue.ps1` / `ue.cmd` | command line |
| `LauncherGui.ps1` / `Launcher.bat` | WPF window, no compile needed |
| `UProjectLauncher.exe` | small wrapper that opens the window with its own icon and no console flash |
| `Launcher.ico` | the launcher icon |
| `src\` | C# source, manifest and build script for `UProjectLauncher.exe` |
| `projects.example.json` | example project registry |
| `projects.json` | the registered projects, created on the first Add (local user data, not committed). Roots next to the launcher are stored as `..\MyGame`, others as absolute paths |

## Configuration

There is no global config file. Each project gets a `Project.ini` in its root folder when you add it (see below).

Environment variables:

| Variable | Purpose |
|---|---|
| `UPROJECT_LAUNCHER_DIR` | launcher folder, used by the per-project `Launch.bat` stubs |
| `UPROJECT_LAUNCHER_REGISTRY` | use a different `projects.json` (e.g. for testing) |
| `UE_<maj>_<min>_ROOT` | engine root for a given engine version, e.g. `UE_5_8_ROOT` |
| `STEAM_USERNAME` / `STEAM_PASSWORD` | Steam account for uploads (never stored in files) |

## Standard project layout

```
<Root>\                     e.g. D:\UnrealProjects\MyGameRoot
  <Project>\                the Unreal project: <Project>.uproject, Content, Source, Config, ...
  _Knowledge\                reference material
  _Builds\                  Windows\ (client), WindowsServer\ (server), _steam\ (generated VDFs and steamcmd logs)
  _Traces\                  Unreal Insights traces
  Project.ini               written by Add Project
  Launch.bat                stub that opens the launcher on this project (always created by Add)
```

A flat project (the .uproject directly in the root) works too.

## Adding a project

`ue add <root folder | .uproject>` or the window's **Add folder...** / **Add .uproject...** buttons:
1. finds the project subfolder (or uses the .uproject you picked),
2. writes `Project.ini` with the detected values, unless one already exists. Steam ids are copied from a legacy
   `SteamConfig.ini` if there is one,
3. always creates any missing `_Knowledge\`, `_Builds\`, `_Traces\` (no opt-out),
4. registers it and always writes `Launch.bat` if it is missing,
5. prints a layout check. Problems are **warnings only**, nothing is moved or renamed:
   - the .uproject sits directly in the root instead of `<Root>\<Project>\`
   - reference material in a differently named folder (`_ProjectKnowledge`, `design`, `Docs`, ...)
   - project folder name differs from the .uproject name, missing folders, no Project.ini
   - errors: the engine cannot be found, a password-like key in a config file, a non-numeric Steam id

Adding a folder is never ambiguous. When you pick a .uproject, its folder is taken as the project subfolder if the
folder above it looks like a root (has Project.ini, _Knowledge, _Builds or _Traces), otherwise the launcher assumes the
standard layout and says so. For a flat project, add the folder.

`ue remove <name>` / **Remove** only unregisters. `ue <name> validate` / **Validate** re-runs the layout check.

## Project.ini

```ini
[Project]
Name=MyGame                   ; name used by "ue <name> ..." and in the window
ProjectDir=MyGame             ; folder under the root holding the .uproject ("." = the root itself, non-standard)
Uproject=MyGame.uproject
EngineAssociation=            ; blank = the .uproject's EngineAssociation (e.g. 5.8 or a {GUID})
EnginePath=                   ; engine root (folder containing Engine\); overrides everything
EditorTarget=MyGameEditor
ClientTarget=MyGame
ServerTarget=                 ; blank = first *Server.Target.cs under Source, if any
DefaultMap=                   ; map for "play" when none is given
ClientConfig=Development      ; default config for "package"
UseIoStore=0                  ; 1 = pass -iostore to BuildCookRun (detected from DefaultGame.ini bUseIoStore)
NoEngineChanges=0             ; 1 = editor builds fail instead of touching any existing engine file
; optional: EditorConfig ServerConfig CookCultures PlayResX PlayResY PlayLog TraceChannels
;           ExtraUBTArgs ExtraUATArgs ExtraServerUATArgs ExtraEditorArgs ExtraGameArgs

[Steam]
AppId=                        ; blank = no uploads
DepotId=                      ; Windows client depot
ServerDepotId=                ; for "steam -Server"
Branch=                       ; set live after upload; blank = upload only
Description=                  ; blank = "<Name> build <date>"
ContentDir=Windows            ; folder under _Builds uploaded as the client depot
SteamCmdPath=                 ; blank = <launcher>\Steamworks_SDK\tools\ContentBuilder\builder\steamcmd.exe, then <launcher>\steamcmd\, then PATH
Account=                      ; Steam account name (not secret); blank = STEAM_USERNAME env var
```

Never put a password, token or Steam Guard code in Project.ini or SteamConfig.ini; the launcher refuses to run if it
finds one. Credentials come from steamcmd's login cache (run `steamcmd +login <account>` once) or the
`STEAM_PASSWORD` environment variable, and are never printed. The account name is shown abbreviated. A legacy
`<Root>\SteamConfig.ini` (flat `AppId=`, `DepotId=`, `SteamUser=`...) is still read for any [Steam] value left blank.

### Engine lookup

`EnginePath`, else the association (`EngineAssociation` or the .uproject) through: env `UE_<maj>_<min>_ROOT`, registry
`HKCU\Software\Epic Games\Unreal Engine\Builds` (source builds), `HKLM\SOFTWARE\EpicGames\Unreal Engine\<ver>`
(launcher), `<any parent folder>\_UnrealEngine\UE_<ver>`, then the Epic launcher install list. `info` shows which matched.

## Command line

Put the launcher folder on PATH, or call `ue.cmd` by its full path.

```
ue list
ue add <root | .uproject> [-Name n] [-DryRun]
ue remove <name>
ue gui [name]
ue install                               record the launcher folder in HKCU (optional)
ue t3 [-DryRun]                          optional: launch T3 Code (see Optional integrations)

# Info
ue <name> info                           engine version, project, targets, IoStore, editor / client / server build
ue <name> validate                       layout, Project.ini, targets, Steam settings

# Editor
ue <name> rebuild [-Clean [-Force]]      build the editor target (Build.bat)
                                         -Clean = Rebuild.bat; refused if the project has binary-only plugins
ue <name> editor                         open the editor
ue <name> play [map] [-Trace]            -game uncooked, e.g. ue MyGame play /Game/Maps/Foo -fullscreen

# Client
ue <name> package [Development|Shipping] package game: editor build, then BuildCookRun client -> _Builds\Windows;
                                         with a *Server target also the dedicated server -> _Builds\WindowsServer
                                         (no server target: client only)  (-Clean -SkipEditorBuild -Force)
ue <name> run [-Trace] [-Server]         run the packaged client; -Trace records an Insights trace
                                         -> _Traces\<Project>_<yyyyMMdd_HHmmss>.utrace (old name: ue <name> trace)

# Steam
ue <name> steam [-Server -Preview -Yes -Desc "..." -SetLive <branch>]
```

- **Every command accepts `-DryRun`**: it prints the exact command lines and runs nothing.
- Other `-args` go to the engine / game.
- Editor builds always run `Build.bat <Target> Win64 Development -Project=... -WaitMutex -NoHotReloadFromIDE`.
  `-NoHotReloadFromIDE` lets a build run while another project's editor is open on the same engine; `-WaitMutex`
  queues behind another UBT run. With an installed engine only the project's own modules compile; add
  `-NoEngineChanges` (or `NoEngineChanges=1`) to make UBT fail rather than touch any engine file. The project's own
  editor must be closed (it holds the DLL); `package` refuses while it is open unless `-Force`.
- `steam` asks you to type `YES` before a real upload (`-Yes` skips; `-Preview` only checks).

## Window

`Launcher.bat` (or `Launcher.bat -Project MyGame`, or `ue gui MyGame`).

Three panels: projects on the left, the selected project in the middle, its files on the right (drag the divider to resize).

**Left panel (side menu):** the registered projects list (right-click a project, or Shift+F10 / the Menu key, for **Show in Explorer**, which opens its root folder, plus **Move up**, **Move down** and **Sort A to Z**; you can also drag a project to a new spot or use Alt+Up / Alt+Down. The order is saved in `projects.json`, so it survives restarts and `ue list` matches it), **Add folder... / Add .uproject... / Remove** under it,
and **Open T3 Code** (optional integration, see below). Add always creates any missing _Knowledge, _Builds,
_Traces and Launch.bat.

**Right panel (Files):** the selected project's root folder as a tree, like a source-control depot view. Folders load only when you expand them (at most 3000 entries per folder; the rest are behind Show in Explorer). Double-click or Enter opens a file in its default Windows app. Right-click a file or folder for **Open**, **Show in Explorer** (opens the containing folder with it selected) and **Copy path**; the menu is a list in `LauncherGui.ps1`, so more items are easy to add. The tree switches with the selected project, and files or folders created, deleted or renamed on disk show up within about a second in folders that are already open.

**Middle panel**, top to bottom, for the selected project:

1. **Info**: name and .uproject, engine (UE version and path), and **Editor build**, **Client build**, **Server build**
   (time and size each). **Advanced** (collapsed; click it to expand) adds the targets (editor / client / server),
   IoStore on or off, and the layout summary. **Refresh** updates it; **Validate** writes the full layout check to
   the log. `ue info` on the command line still prints everything.
   The editor build comes from the project's `Binaries\Win64\<EditorTarget>.target` (the receipt UBT rewrites at the
   end of every editor build or rebuild); its size is the project and plugin `UnrealEditor-*.dll` files. Editor
   builds never go to `_Builds`. It says *missing* when there is no receipt.
2. **Editor**: **Rebuild editor**, **Open editor**, **Play uncooked** (+ optional **Map**).
3. **Client**: **Package game** (+ **Development / Shipping**), **Run client** (+ **with Insights trace**
   checkbox, same as `ue run -Trace`).
4. **Steam**: **Upload to Steam**.
5. **Dry run** checkbox, then the live log (**Clear log**, **Stop**).
- One command at a time per project; different projects can run side by side, each with its own log. **Stop** ends
  the running command and everything it started.
- A real Steam upload opens in its own console window so steamcmd can ask for a password or Steam Guard code.

## Launch.bat stub

Always created by Add when missing (an existing one is left as is). It finds the launcher through `UPROJECT_LAUNCHER_DIR`, then the registry
value `HKCU\Software\UProjectLauncher\Dir` (written by `ue install`, optional), then the relative path from the project,
then the absolute path recorded when it was created.

## Optional integrations

These are not included in this repository. The launcher works without them.

- **Steam uploads:** put `steamcmd` where `SteamCmdPath` in Project.ini points, or in `Steamworks_SDK\tools\ContentBuilder\builder\` or `steamcmd\` inside the launcher folder, or on PATH.
- **T3 Code:** `ue t3` and the **Open T3 Code** button start the T3 Code desktop app from a `T3Code` source checkout placed next to the launcher (`vp run start:desktop` in that folder, in a minimized console). Without that folder they just report that it was not found.

## Testing

`set UPROJECT_LAUNCHER_REGISTRY=<path>\projects.json` points the launcher at a different registry (used for testing).
`LauncherGui.ps1 -TestLoad` builds the window without showing it and prints a summary.

## Window, icon and UProjectLauncher.exe

- Double-click `UProjectLauncher.exe` (or `Launcher.bat`, which just starts it). Pin it or make a desktop shortcut to it.
- `UProjectLauncher.exe` is a ~40 KB wrapper built from `src\UProjectLauncher.cs`. It starts `LauncherGui.ps1` from its own folder in a hidden PowerShell with no console flash, passes any arguments through (e.g. `UProjectLauncher.exe -Project MyGame`), and exits.
- The icon is `Launcher.ico`. It is compiled into the exe, so Explorer, shortcuts and pins show it, and the window loads it at startup for the title bar and taskbar.
- The window sets its own taskbar ID (`UProjectLauncher`), so it is not grouped under PowerShell. Title: **UProject Launcher**.
- To change the icon, replace `Launcher.ico` and run `src\BuildExe.cmd`. It uses the C# compiler that ships with Windows (.NET Framework 4), so nothing needs installing.

## Log colors

The window's log pane and the `ue` console output color error lines red and warning lines amber (Unreal `Error:`/`Warning:`, UAT `ERROR:`/`WARNING:`, MSVC `error C####:`/`warning C####:`, `[Error]`, `Result: Failed`, and validate's ERROR/WARN). One rule (`Get-UELineLevel` in `UProjectLauncher.psm1`) drives both.

## Pinning to the taskbar

Start `UProjectLauncher.exe`, then right-click the running **UProject Launcher** button and choose **Pin to taskbar**. The window publishes its own taskbar ID (`UProjectLauncher`) plus relaunch info that points at `UProjectLauncher.exe` and its icon, so the pin uses the launcher icon and starts the exe, and later launches stack on that same pin. If you pinned an older PowerShell launcher window, unpin it first. On start the window also keeps a Start Menu shortcut, `UProject Launcher.lnk` (target `UProjectLauncher.exe`, same app ID), up to date; Windows uses it to tie the window to the exe and its icon, and you can pin it from Start too. Delete it any time; it is recreated on the next launch. The exe has version info and its own manifest (`src\UProjectLauncher.manifest`).

## License

MIT. See [LICENSE](LICENSE).
