using System;
using System.Drawing;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("OfficeCleaner")]
[assembly: AssemblyDescription("Аудит-Консалтинг · FMT")]
[assembly: AssemblyProduct("OfficeCleaner")]
[assembly: AssemblyCompany("Аудит-Консалтинг")]
[assembly: AssemblyCopyright("FMT")]
[assembly: AssemblyVersion("1.1.2.0")]
[assembly: AssemblyFileVersion("1.1.2.0")]

public static class OfficeCleanerHost
{
    public static bool IsSelfTest { get; private set; }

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
    public static int Main(string[] args)
    {
        if (args.Length > 1 || (args.Length == 1 && !String.Equals(args[0], "--self-test", StringComparison.Ordinal)))
            return 2;
        IsSelfTest = args.Length == 1;
        try
        {
            if (IsSelfTest)
                Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException);
            return Run();
        }
        catch (Exception error)
        {
            if (!IsSelfTest)
                MessageBox.Show("Не удалось запустить OfficeCleaner. Обратитесь в ИТ-отдел.\r\n\r\n" + error.GetBaseException().Message,
                    "Аудит-Консалтинг · FMT", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static int Run()
    {
        Environment.SetEnvironmentVariable("PSModulePath",
            Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\Modules"));
        using (var runspace = RunspaceFactory.CreateRunspace(InitialSessionState.CreateDefault2()))
        using (var shell = PowerShell.Create())
        {
            runspace.ApartmentState = System.Threading.ApartmentState.STA;
            runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
            runspace.Open();
            var languageMode = runspace.SessionStateProxy.LanguageMode;
            if (languageMode != PSLanguageMode.FullLanguage)
            {
                if (!IsSelfTest)
                    MessageBox.Show("Политика Windows ограничивает работу PowerShell. OfficeCleaner не может запуститься в этом режиме.\r\n\r\n" +
                        "Сообщите ИТ-отделу режим PowerShell (" + languageMode + ") и код ошибки 3.",
                        "Аудит-Консалтинг · FMT", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 3;
            }
            shell.Runspace = runspace;
            var output = shell.AddScript(ReadAsset("OfficeCleaner.ps1")).Invoke();
            if (shell.HadErrors) throw new InvalidOperationException(shell.Streams.Error[0].ToString());
            // A script that exited early or skipped its checks must never count as a pass.
            if (IsSelfTest && (output.Count == 0 || output[output.Count - 1] == null ||
                !String.Equals(output[output.Count - 1].BaseObject as string, "OfficeCleaner.SelfTest.Passed", StringComparison.Ordinal)))
                return 1;
            return 0;
        }
    }
}
