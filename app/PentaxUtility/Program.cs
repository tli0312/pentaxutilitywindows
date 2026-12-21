// Entry point. The app is built without XAML files, so it starts WinUI here.

using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace PentaxUtility;

public static class Program
{
    private static int _firstChance;

    [STAThread]
    public static void Main(string[] args)
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) => WriteCrash(e.ExceptionObject?.ToString());
        // The first few exceptions of each run go in startup.txt, so a crash
        // inside WinUI that skips the handlers still leaves its cause.
        AppDomain.CurrentDomain.FirstChanceException += (_, e) =>
        {
            if (_firstChance++ < 20) Mark("exception: " + e.Exception.GetType().Name + ": " + e.Exception.Message.Replace('\n', ' ') +
                " at " + new System.Diagnostics.StackTrace(1, false).ToString().Split('\n').Skip(0).Take(6).Aggregate("", (a, b) => a + " | " + b.Trim()));
        };
        Mark("started", fresh: true);
        try
        {
            WinRT.ComWrappersSupport.InitializeComWrappers();
            Application.Start(p =>
            {
                Mark("WinUI started");
                var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
                SynchronizationContext.SetSynchronizationContext(context);
                new App();
                Mark("app made");
            });
        }
        catch (Exception e)
        {
            WriteCrash(e.ToString());
            throw;
        }
    }

    private static string LogFolder =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PentaxUtility", "Logs");

    /// Notes how far start-up got, in startup.txt beside the logs, so a
    /// window that closes on start says where.
    public static void Mark(string step, bool fresh = false)
    {
        try
        {
            Directory.CreateDirectory(LogFolder);
            var line = $"{DateTime.Now:HH:mm:ss.fff} {step}\n";
            var file = Path.Combine(LogFolder, "startup.txt");
            if (fresh) File.WriteAllText(file, line); else File.AppendAllText(file, line);
        }
        catch { }
    }

    /// Notes a crash in %LOCALAPPDATA%\PentaxUtility\Logs\crash.txt, beside
    /// the engine's logs, for when the window can't show anything.
    public static void WriteCrash(string? text)
    {
        try
        {
            Directory.CreateDirectory(LogFolder);
            File.AppendAllText(Path.Combine(LogFolder, "crash.txt"), $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} PentaxUtility {App.Version}\n{text}\n\n");
        }
        catch { }
    }
}
