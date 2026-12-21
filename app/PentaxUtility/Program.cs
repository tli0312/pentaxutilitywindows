// Entry point. The app is built without XAML files, so it starts WinUI here.

using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace PentaxUtility;

public static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) => WriteCrash(e.ExceptionObject?.ToString());
        try
        {
            WinRT.ComWrappersSupport.InitializeComWrappers();
            Application.Start(p =>
            {
                var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
                SynchronizationContext.SetSynchronizationContext(context);
                new App();
            });
        }
        catch (Exception e)
        {
            WriteCrash(e.ToString());
            throw;
        }
    }

    /// Notes a crash in %LOCALAPPDATA%\PentaxUtility\Logs\crash.txt, beside
    /// the engine's logs, for when the window can't show anything.
    public static void WriteCrash(string? text)
    {
        try
        {
            var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PentaxUtility", "Logs");
            Directory.CreateDirectory(folder);
            File.AppendAllText(Path.Combine(folder, "crash.txt"), $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} PentaxUtility {App.Version}\n{text}\n\n");
        }
        catch { }
    }
}
