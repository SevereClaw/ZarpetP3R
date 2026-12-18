// ZarpetP3R.exe - launcher for utils\zapret-gui.ps1
// Runs elevated (see app.manifest) and starts the WPF GUI in a hidden PowerShell.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("ZarpetP3R")]
[assembly: AssemblyProduct("ZarpetP3R")]
[assembly: AssemblyDescription("zapret-discord-youtube control panel")]

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dir, @"utils\zapret-gui.ps1");

        if (!File.Exists(Path.Combine(dir, @"bin\winws2.exe")) || !File.Exists(script))
        {
            MessageBox.Show(
                "Не найдены файлы zapret (bin\\winws2.exe или utils\\zapret-gui.ps1).\n\n" +
                "Распакуйте архив целиком и запускайте ZarpetP3R.exe из распакованной папки.",
                "ZarpetP3R", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                                 @"WindowsPowerShell\v1.0\powershell.exe");
        if (!File.Exists(ps)) ps = "powershell.exe";

        string extra = "";
        foreach (string a in args)
            extra += " \"" + a.Replace("\"", "") + "\"";

        var psi = new ProcessStartInfo(ps,
            "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + script + "\"" + extra);
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WorkingDirectory = dir;

        try
        {
            Process.Start(psi);
        }
        catch (Exception ex)
        {
            MessageBox.Show("Не удалось запустить PowerShell:\n" + ex.Message, "ZarpetP3R",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        return 0;
    }
}
