# LauncherGui.ps1 - WPF window for the shared Unreal project launcher. Start it with Launcher.bat (or "ue gui").
#   Launcher.bat -Project <name>   opens with that project selected.
# Commands run as child processes of ue.ps1, so the window stays responsive and output streams into the log pane.
param(
    [string]$Project = '',
    [switch]$TestLoad,          # build the window and wire everything, print a summary, never show it
    [int]$AutoCloseMs = 0,      # show the window, then close it after this many ms (smoke test)
    [string]$SelfTestCommand = ''  # with -AutoCloseMs: run this command (always -DryRun) on the selected project and print the log
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
Import-Module (Join-Path $PSScriptRoot 'UProjectLauncher.psm1') -Force -DisableNameChecking
# Own taskbar identity, so Windows shows the launcher's icon instead of grouping it under PowerShell.
# The window also carries relaunch properties, so "Pin to taskbar" on the running window pins UProjectLauncher.exe
# (launcher icon) rather than powershell.exe.
$script:AppId = 'UProjectLauncher'
$taskbarCs = @"
using System;
using System.Runtime.InteropServices;
namespace UProjectLauncherNative {
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPropertyStore {
        [PreserveSig] int GetCount(out uint c);
        [PreserveSig] int GetAt(uint i, out PropertyKey k);
        [PreserveSig] int GetValue(ref PropertyKey k, [Out] PropVariant v);
        [PreserveSig] int SetValue(ref PropertyKey k, [In] PropVariant v);
        [PreserveSig] int Commit();
    }
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    public struct PropertyKey { public Guid fmtid; public uint pid; public PropertyKey(Guid g, uint p) { fmtid = g; pid = p; } }
    [StructLayout(LayoutKind.Explicit)]
    public class PropVariant : IDisposable {
        [FieldOffset(0)] ushort vt;
        [FieldOffset(8)] IntPtr p;
        [FieldOffset(16)] IntPtr pad;
        public PropVariant(string s) { vt = 31; p = Marshal.StringToCoTaskMemUni(s); }
        public void Dispose() { PropVariantClear(this); }
        [DllImport("ole32.dll")] static extern int PropVariantClear([In, Out] PropVariant pv);
    }
    public static class Shell {
        [DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
        [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, [Out, MarshalAs(UnmanagedType.Interface)] out IPropertyStore ps);
        static readonly Guid AppUserModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        public static void SetWindowAppInfo(IntPtr hwnd, string id, string relaunchCmd, string displayName, string icon) {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore ps;
            Marshal.ThrowExceptionForHR(SHGetPropertyStoreForWindow(hwnd, ref iid, out ps));
            try {
                Set(ps, 5, id);
                if (!string.IsNullOrEmpty(relaunchCmd)) { Set(ps, 2, relaunchCmd); Set(ps, 4, displayName); Set(ps, 3, icon); }
                ps.Commit();
            } finally { Marshal.ReleaseComObject(ps); }
        }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bindCtx, int flags, ref Guid riid, [Out, MarshalAs(UnmanagedType.Interface)] out IPropertyStore ps);
        // Stamps the AppUserModelID on a .lnk so Windows ties the running window (same ID) to that shortcut and its icon.
        public static void SetLinkAppId(string lnk, string id) {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore ps;
            Marshal.ThrowExceptionForHR(SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref iid, out ps));
            try { Set(ps, 5, id); Marshal.ThrowExceptionForHR(ps.Commit()); } finally { Marshal.ReleaseComObject(ps); }
        }
        static void Set(IPropertyStore ps, uint pid, string v) {
            PropertyKey k = new PropertyKey(AppUserModel, pid);
            using (PropVariant pv = new PropVariant(v)) { Marshal.ThrowExceptionForHR(ps.SetValue(ref k, pv)); }
        }
    }
}
"@
try {
    Add-Type -TypeDefinition $taskbarCs
    [void][UProjectLauncherNative.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { }
$script:UePs1 = Join-Path $PSScriptRoot 'ue.ps1'

$xamlText = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="UProject Launcher" Width="1600" Height="900" MinWidth="1240" MinHeight="640"
        WindowStartupLocation="CenterScreen" Background="#F4F5F7" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="MinWidth" Value="118"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#666"/>
      <Setter Property="Margin" Value="0,2,10,2"/>
    </Style>
    <Style x:Key="Value" TargetType="TextBlock">
      <Setter Property="Margin" Value="0,2,0,2"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>
  <Grid Margin="14">
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="260"/>
      <ColumnDefinition Width="14"/>
      <ColumnDefinition Width="*" MinWidth="640"/>
      <ColumnDefinition Width="12"/>
      <ColumnDefinition Width="400" MinWidth="220"/>
    </Grid.ColumnDefinitions>

    <!-- Left: projects -->
    <DockPanel Grid.Column="0">
      <TextBlock DockPanel.Dock="Top" Text="Projects" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,8"/>
      <StackPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
        <WrapPanel>
          <Button Name="btnAddFolder" Content="Add folder..." MinWidth="0"/>
          <Button Name="btnAddFile" Content="Add .uproject..." MinWidth="0"/>
          <Button Name="btnRemove" Content="Remove" MinWidth="0"/>
        </WrapPanel>
        <TextBlock Text="Add creates Project.ini, _Knowledge, _Builds, _Traces and Launch.bat in the project root if missing. Remove only unregisters; nothing is deleted, moved or renamed." Foreground="#777" FontSize="11" TextWrapping="Wrap"/>
        <Button Name="btnT3" Content="Open T3 Code" HorizontalAlignment="Left" Margin="0,12,0,0" ToolTip="Launches T3 Code (vp run start:desktop in the T3Code folder next to the launcher)"/>
      </StackPanel>
      <ListBox Name="lstProjects" BorderBrush="#D0D3D9" FontSize="14" Padding="2"/>
    </DockPanel>

    <!-- Right: info, command rows, log -->
    <Grid Grid.Column="2">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
    </Grid.RowDefinitions>
    <!-- Info: the selected project at a glance (Targets / IoStore / Layout under Advanced) -->
    <Border Grid.Row="0" Background="White" BorderBrush="#D0D3D9" BorderThickness="1" Padding="12,8" Margin="0,0,0,10">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="100"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <StackPanel Grid.Row="0" Grid.ColumnSpan="2" Margin="0,0,0,6">
          <TextBlock Name="txtName" Text="No project selected" FontSize="20" FontWeight="SemiBold"/>
          <TextBlock Name="txtRoot" Foreground="#666" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
        <TextBlock Grid.Row="1" Style="{StaticResource Label}" Text="Engine"/>
        <TextBlock Grid.Row="2" Style="{StaticResource Label}" Text="Editor build"/>
        <TextBlock Grid.Row="3" Style="{StaticResource Label}" Text="Client build"/>
        <TextBlock Grid.Row="4" Style="{StaticResource Label}" Text="Server build"/>
        <TextBlock Grid.Row="1" Grid.Column="1" Name="txtEngine" Style="{StaticResource Value}"/>
        <TextBlock Grid.Row="2" Grid.Column="1" Name="txtEditorBuild" Style="{StaticResource Value}"/>
        <TextBlock Grid.Row="3" Grid.Column="1" Name="txtClient" Style="{StaticResource Value}"/>
        <TextBlock Grid.Row="4" Grid.Column="1" Name="txtServer" Style="{StaticResource Value}"/>
        <Expander Grid.Row="5" Grid.ColumnSpan="2" Name="expAdvanced" Header="Advanced" IsExpanded="False" Margin="0,6,0,0" Foreground="#444">
          <Grid Margin="0,4,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="100"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock Grid.Row="0" Style="{StaticResource Label}" Text="Targets"/>
            <TextBlock Grid.Row="1" Style="{StaticResource Label}" Text="IoStore"/>
            <TextBlock Grid.Row="2" Style="{StaticResource Label}" Text="Layout"/>
            <TextBlock Grid.Row="0" Grid.Column="1" Name="txtTargets" Style="{StaticResource Value}"/>
            <TextBlock Grid.Row="1" Grid.Column="1" Name="txtIoStore" Style="{StaticResource Value}"/>
            <TextBlock Grid.Row="2" Grid.Column="1" Name="txtLayout" Style="{StaticResource Value}"/>
          </Grid>
        </Expander>
        <StackPanel Grid.Row="0" Grid.Column="2" Grid.RowSpan="4" Margin="8,0,0,0">
          <Button Name="btnRefresh" Content="Refresh" MinWidth="90" Margin="0,0,0,6"/>
          <Button Name="btnValidate" Tag="validate" Content="Validate" MinWidth="90" Margin="0" ToolTip="Full layout check in the log"/>
        </StackPanel>
      </Grid>
    </Border>
    <!-- Editor layer -->
    <Grid Grid.Row="1">
      <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <TextBlock Text="Editor" FontWeight="SemiBold" Margin="0,6,10,0"/>
      <WrapPanel Grid.Column="1" Name="pnlEditor">
        <Button Tag="rebuild" Content="Rebuild editor"/>
        <Button Tag="editor" Content="Open editor"/>
        <Button Tag="play" Content="Play uncooked"/>
        <TextBlock Text="Map" VerticalAlignment="Center" Margin="8,0,6,8"/>
        <TextBox Name="txtMap" Width="260" Margin="0,0,0,8" VerticalContentAlignment="Center" ToolTip="Optional map for Play uncooked, e.g. /Game/Maps/L_Test"/>
      </WrapPanel>
    </Grid>

    <!-- Client layer -->
    <Grid Grid.Row="2">
      <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <TextBlock Text="Client" FontWeight="SemiBold" Margin="0,6,10,0"/>
      <WrapPanel Grid.Column="1" Name="pnlClient">
        <Button Tag="package" Content="Package game" ToolTip="Builds the client, plus the dedicated server when the project has a server target"/>
        <ComboBox Name="cmbConfig" Width="110" SelectedIndex="0" Margin="0,0,24,8" VerticalContentAlignment="Center" ToolTip="Config for Package game">
          <ComboBoxItem Content="Development"/>
          <ComboBoxItem Content="Shipping"/>
        </ComboBox>
        <Button Tag="run" Content="Run client"/>
        <CheckBox Name="chkTrace" Content="with Insights trace" VerticalAlignment="Center" Margin="0,0,0,8" ToolTip="Records an Unreal Insights trace to _Traces (ue run -Trace)"/>
      </WrapPanel>
    </Grid>

    <!-- Steam -->
    <Grid Grid.Row="3">
      <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <TextBlock Text="Steam" FontWeight="SemiBold" Margin="0,6,10,0"/>
      <WrapPanel Grid.Column="1" Name="pnlSteam">
        <Button Tag="steam" Content="Upload to Steam"/>
      </WrapPanel>
    </Grid>

    <!-- Dry run -->
    <CheckBox Grid.Row="4" Name="chkDry" Content="Dry run (print commands only)" Margin="0,4,0,8"/>

    <!-- Log -->
    <DockPanel Grid.Row="5">
      <DockPanel DockPanel.Dock="Top" Margin="0,0,0,6">
        <Button Name="btnStop" DockPanel.Dock="Right" Content="Stop" MinWidth="70" Margin="8,0,0,0" IsEnabled="False"/>
        <Button Name="btnClear" DockPanel.Dock="Right" Content="Clear log" MinWidth="80" Margin="8,0,0,0"/>
        <TextBlock Name="txtRun" Text="Log" FontWeight="SemiBold" VerticalAlignment="Center"/>
      </DockPanel>
      <RichTextBox Name="txtLog" IsReadOnly="True" FontFamily="Consolas" FontSize="12" Background="#1E1E1E" Foreground="#DADADA"
               BorderThickness="0" Padding="8" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto">
        <FlowDocument PageWidth="6000" PagePadding="0"><Paragraph Margin="0"/></FlowDocument>
      </RichTextBox>
    </DockPanel>
    </Grid>

    <!-- Far right: project files (drag the splitter to resize) -->
    <GridSplitter Grid.Column="3" Width="6" HorizontalAlignment="Center" VerticalAlignment="Stretch" Background="#E1E3E8" ResizeBehavior="PreviousAndNext" ToolTip="Drag to resize the file panel"/>
    <DockPanel Grid.Column="4">
      <TextBlock DockPanel.Dock="Top" Text="Files" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,2"/>
      <TextBlock DockPanel.Dock="Top" Name="txtFilesRoot" Foreground="#666" FontSize="11" TextTrimming="CharacterEllipsis" Margin="0,0,0,6"/>
      <TreeView Name="treeFiles" BorderBrush="#D0D3D9" Background="White" Padding="2" VirtualizingStackPanel.IsVirtualizing="True" VirtualizingStackPanel.VirtualizationMode="Recycling"/>
    </DockPanel>
  </Grid>
</Window>
"@

function Show-Error([string]$m) { if ($TestLoad -or $AutoCloseMs) { Write-Host "GUI ERROR: $m" } else { [void][System.Windows.MessageBox]::Show($m, 'UProject Launcher', 'OK', 'Error') } }

try {
    $win = [Windows.Markup.XamlReader]::Parse($xamlText)
$iconPath = Join-Path $PSScriptRoot 'Launcher.ico'
if (Test-Path -LiteralPath $iconPath) { try { $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$iconPath) } catch { } }
$script:TaskbarInfo = 'not set'
try {
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $win).EnsureHandle()
    $exe = Join-Path $PSScriptRoot 'UProjectLauncher.exe'
    if (Test-Path -LiteralPath $exe) {
        # Start Menu shortcut carrying the same app ID: Windows maps the window to it, so pins use UProjectLauncher.exe + its icon.
        $lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'UProject Launcher.lnk'
        $wsh = New-Object -ComObject WScript.Shell
        if (-not (Test-Path -LiteralPath $lnk) -or $wsh.CreateShortcut($lnk).TargetPath -ne $exe) {
            $s = $wsh.CreateShortcut($lnk); $s.TargetPath = $exe; $s.WorkingDirectory = $PSScriptRoot; $s.IconLocation = "$exe,0"; $s.Description = 'UProject Launcher'; $s.Save()
            [UProjectLauncherNative.Shell]::SetLinkAppId($lnk, $script:AppId)
        }
        [UProjectLauncherNative.Shell]::SetWindowAppInfo($hwnd, $script:AppId, ('"' + $exe + '"'), 'UProject Launcher', ($exe + ',0')); $script:TaskbarInfo = "id $($script:AppId), relaunch $exe" }
    else { [UProjectLauncherNative.Shell]::SetWindowAppInfo($hwnd, $script:AppId, '', '', ''); $script:TaskbarInfo = "id $($script:AppId) (no UProjectLauncher.exe, no relaunch info)" }
} catch { $script:TaskbarInfo = 'failed: ' + $_.Exception.Message }
} catch { Show-Error "XAML failed to load: $($_.Exception.Message)"; exit 1 }

$ui = @{}
foreach ($n in @('lstProjects', 'treeFiles', 'txtFilesRoot', 'btnAddFolder', 'btnAddFile', 'btnRemove', 'btnT3', 'txtName', 'txtRoot', 'txtEngine', 'txtTargets', 'txtIoStore',
                 'txtEditorBuild', 'txtClient', 'txtServer', 'txtLayout', 'btnRefresh', 'btnValidate', 'chkDry', 'cmbConfig', 'txtMap',
                 'pnlEditor', 'pnlClient', 'pnlSteam', 'chkTrace', 'btnStop', 'btnClear', 'txtRun', 'txtLog')) {
    $ui[$n] = $win.FindName($n)
    if ($null -eq $ui[$n]) { Show-Error "Control $n missing from the XAML."; exit 1 }
}
# Project command buttons (each Tag is a ue command), in window order: Validate, then the Editor / Client / Steam rows.
$script:CmdButtons = @($ui.btnValidate) + @(foreach ($pn in @('pnlEditor', 'pnlClient', 'pnlSteam')) { $ui[$pn].Children | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Tag } })
$script:Logs = @{}
$script:Runs = @{}
# Log pane: one Run per line, errors red and warnings amber (classification shared with the CLI, see Get-UELineLevel).
$script:LogPara = $ui.txtLog.Document.Blocks.FirstBlock
$script:BrError = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(0xFF, 0x5F, 0x5F))
$script:BrWarn  = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(0xFF, 0xC1, 0x07))
function Write-LogLine([string]$text) {
    $run = New-Object Windows.Documents.Run $text
    switch (Get-UELineLevel $text) { 'error' { $run.Foreground = $script:BrError } 'warning' { $run.Foreground = $script:BrWarn } }
    $script:LogPara.Inlines.Add($run)
    $script:LogPara.Inlines.Add((New-Object Windows.Documents.LineBreak))
}
function Clear-LogView { $script:LogPara.Inlines.Clear() }

function Get-Sel { $s = $ui.lstProjects.SelectedItem; if ($s) { return [string]$s } return '' }
function Test-Running([string]$name) { return ($name -and $script:Runs.ContainsKey($name) -and -not $script:Runs[$name].Done) }
function Add-Log([string]$name, [string]$text) {
    if (-not $name) { $name = '(launcher)' }
    if (-not $script:Logs.ContainsKey($name)) { $script:Logs[$name] = New-Object System.Text.StringBuilder }
    [void]$script:Logs[$name].AppendLine($text)
    if ($name -eq (Get-Sel)) { Write-LogLine $text; $ui.txtLog.ScrollToEnd() }
}
function Update-Buttons {
    $name = Get-Sel
    $busy = Test-Running $name
    foreach ($b in $script:CmdButtons) { $b.IsEnabled = ([bool]$name -and -not $busy) }
    $ui.btnStop.IsEnabled = $busy
    $ui.btnRemove.IsEnabled = ([bool]$name -and -not $busy)
    $ui.btnRefresh.IsEnabled = [bool]$name
    $ui.txtRun.Text = if ($busy) { "Running: $($script:Runs[$name].Label)" } else { 'Log' }
}
function Set-BuildLine($tb, [string]$s) {
    # "Name  yyyy-MM-dd HH:mm  N MB[ in K editor DLLs]" -> bold name | Nov 27, 11:53 AM | 80 MB (gray extras);
    # anything else (missing / none / no server target) -> a colored state word plus gray detail.
    $tb.Inlines.Clear()
    $sep = { $r = New-Object System.Windows.Documents.Run('   |   '); $r.Foreground = '#BBB'; $r }
    $m = [regex]::Match($s, '^(\S+)\s{2}(\d{4}-\d\d-\d\d \d\d:\d\d)\s{2}(\d+) MB(.*)$')
    if ($m.Success) {
        $n = New-Object System.Windows.Documents.Run($m.Groups[1].Value); $n.FontWeight = 'SemiBold'; $tb.Inlines.Add($n)
        $tb.Inlines.Add((& $sep))
        $dt = [datetime]::ParseExact($m.Groups[2].Value, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $tb.Inlines.Add((New-Object System.Windows.Documents.Run($dt.ToString('MMM d, yyyy  h:mm tt', [Globalization.CultureInfo]::InvariantCulture))))
        $tb.Inlines.Add((& $sep))
        $mb = [double]$m.Groups[3].Value
        $tb.Inlines.Add((New-Object System.Windows.Documents.Run($(if ($mb -ge 1024) { '{0:0.0} GB' -f ($mb / 1024) } else { "$mb MB" }))))
        $extra = $m.Groups[4].Value.Trim()
        if ($extra) { $x = New-Object System.Windows.Documents.Run("   ($extra)"); $x.Foreground = '#888'; $tb.Inlines.Add($x) }
        return
    }
    $m = [regex]::Match($s, '^(\w+)\s*(?:\((.*)\))?$')
    $word = $(if ($m.Success) { $m.Groups[1].Value } else { $s }); $detail = $(if ($m.Success) { $m.Groups[2].Value } else { '' })
    if ($s -like 'no server target*') { $word = 'No server target'; $detail = '' }
    $w = New-Object System.Windows.Documents.Run(($word.Substring(0,1).ToUpper() + $word.Substring(1)))
    $w.FontWeight = 'SemiBold'; $w.Foreground = $(if ($word -match '^(missing|none)$') { '#B35C00' } else { '#888' }); $tb.Inlines.Add($w)
    if ($detail) { $d = New-Object System.Windows.Documents.Run("   $detail"); $d.Foreground = '#888'; $tb.Inlines.Add($d) }
}

function Update-Status {
    $name = Get-Sel
    foreach ($t in @('txtEngine', 'txtTargets', 'txtIoStore', 'txtEditorBuild', 'txtClient', 'txtServer', 'txtLayout')) { $ui[$t].Text = '' }
    if (-not $name) { $ui.txtName.Text = 'No project selected'; $ui.txtRoot.Text = 'Add a project with the buttons on the left.'; return }
    $ui.txtName.Text = $name
    try {
        $st = Get-UEStatus $name
        $ui.txtRoot.Text = $(if ($st.Uproject) { $st.Uproject } else { $st.Root })
        $ui.txtEngine.Text = $(if ($st.Engine) { $st.Engine } else { $st.EngineError })
        $ui.txtTargets.Text = $st.Targets
        $ui.txtIoStore.Text = $st.IoStore
        Set-BuildLine $ui.txtEditorBuild $st.EditorBuild
        Set-BuildLine $ui.txtClient $st.Client
        Set-BuildLine $ui.txtServer $st.Server
        $ui.txtLayout.Text = $(if ($st.Errors -or $st.Warnings) { "$($st.Errors) error(s), $($st.Warnings) warning(s). Click Validate for details." } else { 'Standard layout, no warnings.' })
    } catch { $ui.txtEngine.Text = $_.Exception.Message }
}
function Show-Selected {
    $name = Get-Sel
    Clear-LogView
    if ($name -and $script:Logs.ContainsKey($name)) {
        $lines = $script:Logs[$name].ToString() -split "`r?`n"
        $count = $lines.Count; if ($count -and $lines[$count - 1] -eq '') { $count-- }
        for ($k = 0; $k -lt $count; $k++) { Write-LogLine $lines[$k] }
    }
    $ui.txtLog.ScrollToEnd()
    Update-Status
    Update-Buttons
    Set-FileTree $name
}
function Update-List([string]$select = '') {
    $ui.lstProjects.Items.Clear()
    foreach ($p in @(Get-UEProjects)) { [void]$ui.lstProjects.Items.Add($p.Name) }
    if ($select -and $ui.lstProjects.Items.Contains($select)) { $ui.lstProjects.SelectedItem = $select }
    elseif ($ui.lstProjects.Items.Count -gt 0 -and -not $ui.lstProjects.SelectedItem) { $ui.lstProjects.SelectedIndex = 0 }
    Show-Selected
}
function Invoke-Captured([scriptblock]$sb) {
    # Runs a module call in-process and returns its Write-Host lines (information stream).
    $lines = @()
    foreach ($r in (& $sb 6>&1)) { if ($r -is [System.Management.Automation.InformationRecord]) { $lines += [string]$r.MessageData } }
    return $lines
}
function Add-ProjectFromPath([string]$path) {
    $before = @(Get-UEProjects | ForEach-Object { $_.Name })
    try {
        $lines = Invoke-Captured { Add-UEProject -Path $path }
    } catch { Show-Error $_.Exception.Message; return }
    $new = @(Get-UEProjects | ForEach-Object { $_.Name } | Where-Object { $before -notcontains $_ })
    $name = if ($new.Count) { $new[0] } else { '' }
    foreach ($l in $lines) { Add-Log $name $l }
    Update-List $name
}
function Start-UECommand([string]$cmd) {
    $name = Get-Sel
    if (-not $name -or (Test-Running $name)) { return }
    $dry = [bool]$ui.chkDry.IsChecked
    $cliArgs = @((Q2 $name), $cmd)
    if ($cmd -eq 'play' -and $ui.txtMap.Text.Trim()) { $cliArgs += (Q2 $ui.txtMap.Text.Trim()) }
    if ($cmd -eq 'package') { $cliArgs += [string]$ui.cmbConfig.SelectedItem.Content }
    if ($cmd -eq 'run' -and $ui.chkTrace.IsChecked) { $cliArgs += '-Trace' }
    if ($dry) { $cliArgs += '-DryRun' }
    if ($cmd -eq 'steam' -and -not $dry) {
        $ok = [System.Windows.MessageBox]::Show("Upload $name to Steam?`n`nThis opens a console window. steamcmd may ask for your password or a Steam Guard code there, and you confirm the upload by typing YES.", 'Upload to Steam', 'OKCancel', 'Warning')
        if ($ok -ne 'OK') { return }
        Start-Process -FilePath 'powershell.exe' -ArgumentList ("-NoProfile -ExecutionPolicy Bypass -NoExit -File " + (Q2 $script:UePs1) + ' ' + ($cliArgs -join ' ')) | Out-Null
        Add-Log $name "=== $(Get-Date -Format HH:mm:ss) steam upload opened in its own console window"
        return
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (Q2 $script:UePs1) + ' ' + ($cliArgs -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $label = "ue " + ($cliArgs -join ' ')
    Add-Log $name ''
    Add-Log $name "=== $(Get-Date -Format HH:mm:ss)  $label"
    try { $p = [System.Diagnostics.Process]::Start($psi) } catch { Add-Log $name "Could not start: $($_.Exception.Message)"; return }
    $p.StandardInput.Close()
    $script:Runs[$name] = @{ Proc = $p; Out = $p.StandardOutput.ReadLineAsync(); Err = $p.StandardError.ReadLineAsync(); Label = $label; Done = $false; Start = Get-Date }
    Update-Buttons
}
function Q2([string]$s) { return '"' + $s + '"' }
function Step-Runs {
    foreach ($name in @($script:Runs.Keys)) {
        $r = $script:Runs[$name]
        if ($r.Done) { continue }
        $n = 0
        while ($r.Out -and $r.Out.IsCompleted -and $n -lt 400) { $l = $r.Out.Result; if ($null -eq $l) { $r.Out = $null } else { Add-Log $name $l; $r.Out = $r.Proc.StandardOutput.ReadLineAsync() }; $n++ }
        while ($r.Err -and $r.Err.IsCompleted -and $n -lt 800) { $l = $r.Err.Result; if ($null -eq $l) { $r.Err = $null } else { Add-Log $name $l; $r.Err = $r.Proc.StandardError.ReadLineAsync() }; $n++ }
        if (-not $r.Out -and -not $r.Err) {
            $r.Proc.WaitForExit()
            $secs = [math]::Round(((Get-Date) - $r.Start).TotalSeconds, 1)
            Add-Log $name "=== finished, exit code $($r.Proc.ExitCode) ($secs s)"
            $r.Done = $true
            if ($name -eq (Get-Sel)) { Update-Buttons; Update-Status }
        }
    }
}

# ---- file panel: the selected project's root folder, loaded one folder at a time when expanded.
# A FileSystemWatcher (create / delete / rename only) marks changed folders; a timer re-lists the ones already loaded.
$watchCs = @"
using System; using System.IO; using System.Linq; using System.Collections.Concurrent;
namespace UProjectLauncherNative {
    public class DirWatch : IDisposable {
        readonly FileSystemWatcher w; readonly string root;
        readonly ConcurrentDictionary<string, byte> dirty = new ConcurrentDictionary<string, byte>(StringComparer.OrdinalIgnoreCase);
        public DirWatch(string path) {
            root = path.TrimEnd('\\');
            w = new FileSystemWatcher(path); w.IncludeSubdirectories = true; w.InternalBufferSize = 65536;
            w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName;
            w.Created += (s, e) => Mark(e.FullPath); w.Deleted += (s, e) => Mark(e.FullPath);
            w.Renamed += (s, e) => { Mark(e.FullPath); Mark(e.OldFullPath); };
            w.Error += (s, e) => dirty[root] = 0;
            w.EnableRaisingEvents = true;
        }
        void Mark(string p) { string d = Path.GetDirectoryName(p); if (d != null) dirty[d.TrimEnd('\\')] = 0; }
        public string[] Take() { var k = dirty.Keys.ToArray(); byte b; foreach (var x in k) dirty.TryRemove(x, out b); return k; }
        public void Dispose() { w.EnableRaisingEvents = false; w.Dispose(); }
    }
}
"@
try { Add-Type -TypeDefinition $watchCs } catch { }
$script:FileWatch = $null; $script:TreeRoot = ''; $script:MaxPerFolder = 3000
$script:FolderBrush = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0xD8, 0xA0, 0x1E))
$script:FileBrush = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x80, 0x86, 0x90))

function New-FsNode([string]$path, [string]$name, [bool]$isDir) {
    $it = New-Object System.Windows.Controls.TreeViewItem
    $it.Tag = @{ Path = $path; Dir = $isDir }
    $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
    $g = New-Object System.Windows.Controls.TextBlock; $g.FontFamily = 'Segoe MDL2 Assets'; $g.Margin = '0,0,6,0'; $g.VerticalAlignment = 'Center'
    if ($isDir) { $g.Text = [string][char]0xE8B7; $g.Foreground = $script:FolderBrush } else { $g.Text = [string][char]0xE8A5; $g.Foreground = $script:FileBrush }
    $n = New-Object System.Windows.Controls.TextBlock; $n.Text = $name
    [void]$sp.Children.Add($g); [void]$sp.Children.Add($n); $it.Header = $sp
    if ($isDir) { [void]$it.Items.Add('loading') }   # placeholder: real children load on first expand
    return $it
}
function Get-FsEntries([string]$path) {
    # Folders first, then files, by name. Unreadable folders just come back empty.
    $di = New-Object System.IO.DirectoryInfo $path
    $out = New-Object System.Collections.Generic.List[object]
    try { foreach ($d in ($di.GetDirectories() | Sort-Object Name)) { $out.Add(@{ Path = $d.FullName; Name = $d.Name; Dir = $true }) } } catch { }
    try { foreach ($f in ($di.GetFiles() | Sort-Object Name)) { $out.Add(@{ Path = $f.FullName; Name = $f.Name; Dir = $false }) } } catch { }
    return , $out
}
function Sync-FsChildren($container, [string]$path) {
    # Re-lists one loaded folder, keeping existing child nodes (and their expanded state) where they still exist.
    $old = @{}
    foreach ($c in @($container.Items)) { if ($c -is [System.Windows.Controls.TreeViewItem]) { $old[$c.Tag.Path] = $c } }
    $entries = Get-FsEntries $path
    $container.Items.Clear()
    $i = 0
    foreach ($e in $entries) {
        if ($i -ge $script:MaxPerFolder) {
            $more = New-Object System.Windows.Controls.TreeViewItem; $more.Header = "... $($entries.Count - $i) more (use Show in Explorer)"; $more.Foreground = '#888'
            $more.Tag = @{ Path = $path; Dir = $true; More = $true }; [void]$container.Items.Add($more); break
        }
        $node = $old[$e.Path]
        if (-not $node -or $node.Tag.Dir -ne $e.Dir) { $node = New-FsNode $e.Path $e.Name $e.Dir }
        [void]$container.Items.Add($node); $i++
    }
}
function Test-FsLoaded($it) { return -not ($it.Items.Count -eq 1 -and $it.Items[0] -is [string]) }
function Find-FsNode($container, [string]$path) {
    foreach ($c in @($container.Items)) {
        if (-not ($c -is [System.Windows.Controls.TreeViewItem]) -or -not $c.Tag.Dir -or $c.Tag.More) { continue }
        if ($c.Tag.Path -eq $path) { return $c }
        if ($path.StartsWith($c.Tag.Path + '\', [StringComparison]::OrdinalIgnoreCase) -and (Test-FsLoaded $c)) { return (Find-FsNode $c $path) }
    }
    return $null
}
function Set-FileTree([string]$name) {
    $root = ''
    if ($name) { $p = @(Get-UEProjects) | Where-Object { $_.Name -eq $name } | Select-Object -First 1; if ($p -and (Test-Path -LiteralPath $p.Root)) { $root = $p.Root.TrimEnd('\') } }
    if ($root -and $root -eq $script:TreeRoot) { return }
    if ($script:FileWatch) { $script:FileWatch.Dispose(); $script:FileWatch = $null }
    $script:TreeRoot = $root
    $ui.treeFiles.Items.Clear()
    if (-not $root) { $ui.txtFilesRoot.Text = $(if ($name) { 'Project folder not found.' } else { 'No project selected.' }); return }
    $ui.txtFilesRoot.Text = $root
    Sync-FsChildren $ui.treeFiles $root
    try { $script:FileWatch = New-Object UProjectLauncherNative.DirWatch $root } catch { $ui.txtFilesRoot.Text = "$root  (live refresh off: $($_.Exception.Message))" }
}
function Step-FileWatch {
    if (-not $script:FileWatch) { return }
    foreach ($d in $script:FileWatch.Take()) {
        try {
            if ($d -eq $script:TreeRoot) { Sync-FsChildren $ui.treeFiles $d; continue }
            $node = Find-FsNode $ui.treeFiles $d
            if ($node -and (Test-FsLoaded $node)) { Sync-FsChildren $node $d }
        } catch { }
    }
}
function Get-FsItemFromEvent($e) {
    $d = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($d -and -not ($d -is [System.Windows.Controls.TreeViewItem])) {
        if ($d -is [System.Windows.Media.Visual] -or $d -is [System.Windows.Media.Media3D.Visual3D]) { $d = [System.Windows.Media.VisualTreeHelper]::GetParent($d) } else { $d = [System.Windows.LogicalTreeHelper]::GetParent($d) }
    }
    return $d
}
function Get-SelFs { $s = $ui.treeFiles.SelectedItem; if ($s -and $s.Tag -and -not $s.Tag.More) { return $s.Tag } return $null }
function Open-FsItem($tag) {
    if (-not (Test-Path -LiteralPath $tag.Path)) { Show-Error "Not found: $($tag.Path)"; return }
    if ($tag.Dir) { Start-Process explorer.exe -ArgumentList ('"' + $tag.Path + '"') } else { Start-Process -FilePath $tag.Path }   # default Windows app
}
function Show-FsInExplorer($tag) {
    if (-not (Test-Path -LiteralPath $tag.Path)) { Show-Error "Not found: $($tag.Path)"; return }
    Start-Process explorer.exe -ArgumentList ('/select,"' + $tag.Path + '"')   # opens the containing folder with it selected
}
# Right-click menu for files and folders. Add entries here: Header + Action (gets the item's Tag: Path, Dir).
$script:FileMenuItems = @(
    @{ Header = 'Open'; Action = { param($tag) Open-FsItem $tag } }
    @{ Header = 'Show in Explorer'; Action = { param($tag) Show-FsInExplorer $tag } }
    @{ Header = 'Copy path'; Action = { param($tag) [System.Windows.Clipboard]::SetText($tag.Path) } }
)
$script:FileMenu = New-Object System.Windows.Controls.ContextMenu
foreach ($mi in $script:FileMenuItems) {
    $item = New-Object System.Windows.Controls.MenuItem; $item.Header = $mi.Header; $item.Tag = $mi.Action
    $item.Add_Click({ param($sender, $e) $tag = Get-SelFs; if ($tag) { try { & $sender.Tag $tag } catch { Show-Error $_.Exception.Message } } })
    [void]$script:FileMenu.Items.Add($item)
}
$ui.treeFiles.ContextMenu = $script:FileMenu
$ui.treeFiles.AddHandler([System.Windows.Controls.TreeViewItem]::ExpandedEvent, [System.Windows.RoutedEventHandler]{ param($sender, $e)
    $it = $e.OriginalSource
    if ($it -is [System.Windows.Controls.TreeViewItem] -and $it.Tag.Dir -and -not (Test-FsLoaded $it)) { Sync-FsChildren $it $it.Tag.Path }
})
$ui.treeFiles.Add_PreviewMouseRightButtonDown({ param($sender, $e) $it = Get-FsItemFromEvent $e; if ($it) { $it.IsSelected = $true; [void]$it.Focus() } })
$ui.treeFiles.Add_ContextMenuOpening({ param($sender, $e) if (-not (Get-SelFs)) { $e.Handled = $true } })
$ui.treeFiles.Add_MouseDoubleClick({ param($sender, $e)
    $it = Get-FsItemFromEvent $e
    if ($it -and $it.Tag -and -not $it.Tag.Dir) { $e.Handled = $true; try { Open-FsItem $it.Tag } catch { Show-Error $_.Exception.Message } }
})
$ui.treeFiles.Add_KeyDown({ param($sender, $e)
    $tag = Get-SelFs
    if ($e.Key -eq 'Return' -and $tag -and -not $tag.Dir) { $e.Handled = $true; try { Open-FsItem $tag } catch { Show-Error $_.Exception.Message } }
})
$script:WatchTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:WatchTimer.Interval = [TimeSpan]::FromMilliseconds(800)
$script:WatchTimer.Add_Tick({ Step-FileWatch })
$win.Add_Closed({ $script:WatchTimer.Stop(); if ($script:FileWatch) { $script:FileWatch.Dispose(); $script:FileWatch = $null } })
# ---- project list right-click menu (also Shift+F10 / the Menu key, which WPF routes to ContextMenu).
# Add more entries to $script:ProjectMenuItems: Header + Action (gets the project name).
function Show-ProjectInExplorer([string]$name) {
    $p = @(Get-UEProjects) | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if (-not $p) { Show-Error "Project not found: $name"; return }
    if (-not (Test-Path -LiteralPath $p.Root)) { Show-Error "Folder not found: $($p.Root)"; return }
    Start-Process explorer.exe -ArgumentList ('"' + $p.Root + '"')
    Add-Log $name "Show in Explorer: $($p.Root)"
}
# Order: drag a project up or down in the list, Move up / Move down / Sort A to Z on the right-click menu, or Alt+Up / Alt+Down.
# The order is saved in projects.json (the registry), so it survives restarts and ue.ps1 lists projects the same way.
function Save-ProjectOrder([string]$select) {
    Set-UEProjectOrder -Names @($ui.lstProjects.Items | ForEach-Object { [string]$_ })
    Update-List $select
}
function Move-Project([string]$name, [int]$to) {
    $names = New-Object System.Collections.Generic.List[string]; foreach ($x in $ui.lstProjects.Items) { $names.Add([string]$x) }
    $from = $names.IndexOf($name); if ($from -lt 0) { return }
    $to = [math]::Max(0, [math]::Min($names.Count - 1, $to)); if ($to -eq $from) { return }
    $names.RemoveAt($from); $names.Insert($to, $name)
    Set-UEProjectOrder -Names $names.ToArray()
    Update-List $name
}
function Sort-ProjectsByName { $sel = Get-Sel; Set-UEProjectOrder -Names @($ui.lstProjects.Items | ForEach-Object { [string]$_ } | Sort-Object); Update-List $sel }
$script:ProjectMenuItems = @(
    @{ Header = 'Show in Explorer'; Action = { param($n) Show-ProjectInExplorer $n } }
    '-'
    @{ Header = 'Move up'; Gesture = 'Alt+Up'; Action = { param($n) Move-Project $n ($ui.lstProjects.SelectedIndex - 1) } }
    @{ Header = 'Move down'; Gesture = 'Alt+Down'; Action = { param($n) Move-Project $n ($ui.lstProjects.SelectedIndex + 1) } }
    @{ Header = 'Sort A to Z'; Action = { param($n) Sort-ProjectsByName } }
)
$script:ProjectMenu = New-Object System.Windows.Controls.ContextMenu
foreach ($mi in $script:ProjectMenuItems) {
    if ($mi -is [string]) { [void]$script:ProjectMenu.Items.Add((New-Object System.Windows.Controls.Separator)); continue }
    $item = New-Object System.Windows.Controls.MenuItem; $item.Header = $mi.Header; $item.Tag = $mi.Action
    if ($mi.Gesture) { $item.InputGestureText = $mi.Gesture }
    $item.Add_Click({ param($sender, $e) $n = Get-Sel; if ($n) { try { & $sender.Tag $n } catch { Show-Error $_.Exception.Message } } })
    [void]$script:ProjectMenu.Items.Add($item)
}
$ui.lstProjects.ContextMenu = $script:ProjectMenu
$ui.lstProjects.Add_PreviewKeyDown({ param($sender, $e)
    if ([System.Windows.Input.Keyboard]::Modifiers -ne 'Alt') { return }
    $k = $(if ($e.Key -eq 'System') { $e.SystemKey } else { $e.Key }); $n = Get-Sel; if (-not $n) { return }
    if ($k -eq 'Up') { $e.Handled = $true; Move-Project $n ($ui.lstProjects.SelectedIndex - 1) }
    elseif ($k -eq 'Down') { $e.Handled = $true; Move-Project $n ($ui.lstProjects.SelectedIndex + 1) }
})
# Drag and drop: press on a project, move a few pixels, drop it on another project (it takes that slot) or below the last one.
$ui.lstProjects.AllowDrop = $true
$script:DragStart = $null; $script:DragName = ''
function Get-ListItemFromSource($src) {
    $d = $src -as [System.Windows.DependencyObject]
    while ($d -and -not ($d -is [System.Windows.Controls.ListBoxItem])) { if ($d -is [System.Windows.Media.Visual]) { $d = [System.Windows.Media.VisualTreeHelper]::GetParent($d) } else { $d = [System.Windows.LogicalTreeHelper]::GetParent($d) } }
    return $d
}
$ui.lstProjects.Add_PreviewMouseLeftButtonDown({ param($sender, $e)
    $it = Get-ListItemFromSource $e.OriginalSource
    if ($it) { $script:DragStart = $e.GetPosition($ui.lstProjects); $script:DragName = [string]$it.Content } else { $script:DragStart = $null }
})
$ui.lstProjects.Add_PreviewMouseMove({ param($sender, $e)
    if (-not $script:DragStart -or $e.LeftButton -ne 'Pressed') { return }
    $pos = $e.GetPosition($ui.lstProjects)
    if ([math]::Abs($pos.Y - $script:DragStart.Y) -lt [System.Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
    $name = $script:DragName; $script:DragStart = $null
    if ($name -and -not (Test-Running $name)) { [void][System.Windows.DragDrop]::DoDragDrop($ui.lstProjects, "UProjectLauncherProject:$name", 'Move') }
})
$ui.lstProjects.Add_DragOver({ param($sender, $e)
    $s = [string]$e.Data.GetData([string]); $e.Effects = $(if ($s -like 'UProjectLauncherProject:*') { 'Move' } else { 'None' }); $e.Handled = $true
})
$ui.lstProjects.Add_Drop({ param($sender, $e)
    $s = [string]$e.Data.GetData([string]); if ($s -notlike 'UProjectLauncherProject:*') { return }
    $name = $s.Substring(18); $it = Get-ListItemFromSource $e.OriginalSource
    $to = $(if ($it) { $ui.lstProjects.Items.IndexOf([string]$it.Content) } else { $ui.lstProjects.Items.Count - 1 })
    try { Move-Project $name $to } catch { Show-Error $_.Exception.Message }
})
# Right-click selects the project under the mouse first; no menu on empty space or with nothing selected.
$ui.lstProjects.Add_PreviewMouseRightButtonDown({ param($sender, $e)
    $d = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($d -and -not ($d -is [System.Windows.Controls.ListBoxItem])) { $d = [System.Windows.Media.VisualTreeHelper]::GetParent($d) }
    if ($d) { $d.IsSelected = $true; [void]$d.Focus() }
})
$ui.lstProjects.Add_ContextMenuOpening({ param($sender, $e) if (-not (Get-Sel)) { $e.Handled = $true } })
# ---- wiring
$ui.lstProjects.Add_SelectionChanged({ Show-Selected })
$ui.btnRefresh.Add_Click({ Update-Status })
$ui.btnClear.Add_Click({ $n = Get-Sel; if ($n -and $script:Logs.ContainsKey($n)) { [void]$script:Logs[$n].Clear() }; Clear-LogView })
foreach ($b in $script:CmdButtons) { $b.Add_Click({ param($sender, $e) Start-UECommand ([string]$sender.Tag) }) }
$ui.btnT3.Add_Click({ try { foreach ($l in (Invoke-Captured { Open-T3Code })) { Add-Log (Get-Sel) $l } } catch { Show-Error $_.Exception.Message } })
$ui.btnAddFolder.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Pick the project ROOT folder (the one that contains the project subfolder, _Knowledge, _Builds ...)'
    if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { Add-ProjectFromPath $d.SelectedPath }
})
$ui.btnAddFile.Add_Click({
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Filter = 'Unreal project (*.uproject)|*.uproject'
    $d.Title = 'Pick the .uproject'
    if ($d.ShowDialog($win)) { Add-ProjectFromPath $d.FileName }
})
$ui.btnRemove.Add_Click({
    $n = Get-Sel; if (-not $n) { return }
    $ok = [System.Windows.MessageBox]::Show("Unregister '$n' from the launcher?`n`nNothing on disk is deleted. You can add it again any time.", 'Remove project', 'OKCancel', 'Question')
    if ($ok -ne 'OK') { return }
    try { [void](Invoke-Captured { Remove-UEProject $n }) } catch { Show-Error $_.Exception.Message }
    Update-List
})
$ui.btnStop.Add_Click({
    $n = Get-Sel; if (-not (Test-Running $n)) { return }
    $ok = [System.Windows.MessageBox]::Show("Stop '$($script:Runs[$n].Label)' and everything it started?", 'Stop', 'OKCancel', 'Warning')
    if ($ok -ne 'OK') { return }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\taskkill.exe') -ArgumentList "/PID $($script:Runs[$n].Proc.Id) /T /F" -WindowStyle Hidden -Wait
    Add-Log $n '=== stopped by user'
})
$win.Add_Closing({
    param($sender, $e)
    $busy = @($script:Runs.Keys | Where-Object { Test-Running $_ })
    if ($busy.Count -and -not $AutoCloseMs) {
        $ok = [System.Windows.MessageBox]::Show("Still running for: $($busy -join ', ').`nClose the launcher anyway? The commands keep running without a log.", 'Close', 'OKCancel', 'Warning')
        if ($ok -ne 'OK') { $e.Cancel = $true }
    }
})
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(120)
$timer.Add_Tick({ Step-Runs })

# ---- start
Update-List $Project
if ($Project -and (Get-Sel) -ne $Project) { Add-Log (Get-Sel) "[UE] '$Project' is not registered. Add it with the buttons on the left." }

if ($TestLoad) {
    Write-Host "XAML loaded, $($ui.Count) named controls found, $($script:CmdButtons.Count) command buttons: $((@($script:CmdButtons | ForEach-Object { $_.Content })) -join ' | ')"
    Write-Host "T3 Code folder: $(Get-T3CodeDir)  exists: $(Test-Path -LiteralPath (Get-T3CodeDir))"
    Write-Host "Projects listed: $(@($ui.lstProjects.Items) -join ', ')   selected: $(Get-Sel)"; Write-Host "Project menu: $(@($ui.lstProjects.ContextMenu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] } | ForEach-Object { $_.Header }) -join ' | ')   drag-drop: $($ui.lstProjects.AllowDrop)"
    foreach ($t in @('txtName', 'txtRoot', 'txtEngine', 'txtEditorBuild', 'txtClient', 'txtServer', 'txtTargets', 'txtIoStore', 'txtLayout', 'txtRun')) { $v = $ui[$t].Text; if (-not $v -and $ui[$t].Inlines.Count) { $v = ($ui[$t].Inlines | ForEach-Object { $_.Text }) -join '' }; Write-Host ("  {0,-14} {1}" -f $t, $v) }
    $top = @($ui.treeFiles.Items | ForEach-Object { $_.Tag.Path | Split-Path -Leaf }); Write-Host "Files: $($ui.txtFilesRoot.Text)  top level $($top.Count): $($top -join ', ')  live refresh: $([bool]$script:FileWatch)  menu: $(@($script:FileMenu.Items | ForEach-Object { $_.Header }) -join ' | ')"
    $f = Find-FsNode $ui.treeFiles (($script:TreeRoot) + '\Source'); if ($f) { $f.IsExpanded = $true; Sync-FsChildren $f $f.Tag.Path; Write-Host "  Source\ expanded: $($f.Items.Count) items" }
    Write-Host "Taskbar: $script:TaskbarInfo   icon: $([bool]$win.Icon)"
    Write-Host "Buttons enabled: $(@($script:CmdButtons | Where-Object { $_.IsEnabled }).Count)/$($script:CmdButtons.Count)"
    $before = $script:LogPara.Inlines.Count
    foreach ($s in @('plain line', 'Foo.cpp(749,10): error C2084: already has a body', 'LogTemp: Warning: something', 'ERROR: UAT failed')) { Write-LogLine $s }
    $runs = @($script:LogPara.Inlines | Select-Object -Skip $before | Where-Object { $_ -is [Windows.Documents.Run] })
    Write-Host "Log colors: $(@($runs | Where-Object { $_.Foreground -eq $script:BrError }).Count) red, $(@($runs | Where-Object { $_.Foreground -eq $script:BrWarn }).Count) amber, of $($runs.Count) test lines"
    exit 0
}
if ($AutoCloseMs -gt 0) {
    $closer = New-Object System.Windows.Threading.DispatcherTimer
    $closer.Interval = [TimeSpan]::FromMilliseconds($AutoCloseMs)
    $closer.Add_Tick({ $closer.Stop(); $win.Close() })
    $win.Add_ContentRendered({
        if ($SelfTestCommand) { $ui.chkDry.IsChecked = $true; Start-UECommand $SelfTestCommand }
        $closer.Start()
    })
}
$timer.Start(); $script:WatchTimer.Start()
[void]$win.ShowDialog()
$timer.Stop()
if ($AutoCloseMs -gt 0) {
    Write-Host 'Window shown and closed.'
    $n = Get-Sel
    if ($n -and $script:Logs.ContainsKey($n)) { Write-Host '--- log pane ---'; Write-Host $script:Logs[$n].ToString() }
}