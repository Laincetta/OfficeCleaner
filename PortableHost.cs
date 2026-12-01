using System;
using System.Drawing;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("OfficeCleaner")]
[assembly: AssemblyDescription("OfficeCleaner portable cleanup and disk diagnostics")]
[assembly: AssemblyProduct("OfficeCleaner")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

public static class OfficeCleanerHost
{
    public static string ReadAsset(string name)
    {
        var stream = typeof(OfficeCleanerHost).Assembly.GetManifestResourceStream(name);
        if (stream == null) throw new FileNotFoundException("Нет встроенного ресурса: " + name);
        using (var reader = new StreamReader(stream)) return reader.ReadToEnd();
    }

    public static Icon ReadIcon()
    {
        return Icon.ExtractAssociatedIcon(typeof(OfficeCleanerHost).Assembly.Location);
    }

    [STAThread]
    public static int Main()
    {
        try
        {
            Run();
            return 0;
        }
        catch (Exception error)
        {
            MessageBox.Show("Не удалось запустить «Офисную чистку».\r\n\r\n" + error.GetBaseException().Message,
                "Офисная чистка", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static void Run()
    {
        Environment.SetEnvironmentVariable("PSModulePath",
            Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\Modules"));
        using (var runspace = RunspaceFactory.CreateRunspace(InitialSessionState.CreateDefault2()))
        using (var shell = PowerShell.Create())
        {
            runspace.ApartmentState = System.Threading.ApartmentState.STA;
            runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
            runspace.Open();
            shell.Runspace = runspace;
            shell.AddScript(ReadAsset("OfficeCleaner.ps1")).Invoke();
            if (shell.HadErrors) throw new InvalidOperationException(shell.Streams.Error[0].ToString());
        }
    }
}
