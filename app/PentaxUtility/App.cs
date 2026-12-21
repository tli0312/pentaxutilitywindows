using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PentaxUtility.Core;

namespace PentaxUtility;

public sealed class App : Application
{
    public static MainWindow? Main { get; private set; }
    public static string Version =>
        typeof(App).Assembly.GetName().Version is Version v ? $"{v.Major}.{v.Minor}.{v.Build}" : "1.0";

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Resources.MergedDictionaries.Add(new XamlControlsResources());
        UnhandledException += (_, e) =>
        {
            CoreHub.Shared.Send("session", "record", new { line = "App error: " + e.Message });
            Program.WriteCrash(e.Exception?.ToString() ?? e.Message);
            e.Handled = true;
        };
        var window = new MainWindow();
        Main = window;
        CoreHub.Shared.Start(window.DispatcherQueue, Version);
        window.Activate();
        window.Started();
    }
}
