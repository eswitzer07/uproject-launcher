// UProjectLauncher.exe - tiny Windows wrapper so the launcher has its own icon and no console flash.
// Starts LauncherGui.ps1 (next to this exe) in a hidden PowerShell and exits. Arguments are passed through,
// e.g. UProjectLauncher.exe -Project MyGame. Rebuild with src\BuildExe.cmd (uses the csc.exe that ships with Windows).
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("UProject Launcher")]
[assembly: AssemblyProduct("UProject Launcher")]
[assembly: AssemblyDescription("UProject Launcher")]
[assembly: AssemblyCompany("UProject Launcher")]
[assembly: AssemblyCopyright("")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

static class Program {
    [STAThread]
    static int Main(string[] args) {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string gui = Path.Combine(dir, "LauncherGui.ps1");
        if (!File.Exists(gui)) {
            MessageBox.Show("LauncherGui.ps1 was not found next to UProjectLauncher.exe:\n" + dir, "UProject Launcher", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        StringBuilder sb = new StringBuilder("-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + gui + "\"");
        foreach (string a in args) sb.Append(" \"").Append(a.Replace("\"", "\\\"")).Append("\"");
        ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", sb.ToString());
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WorkingDirectory = dir;
        Process.Start(psi);
        return 0;
    }
}