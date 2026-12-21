using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;
using PentaxUtility.Core;

namespace PentaxUtility;

/// The app. With no XAML files, nothing generates the type information that
/// WinUI's control styles need, so the app hands out WinUI's own.
public sealed class App : Application, IXamlMetadataProvider
{
    private readonly XamlControlsXamlMetaDataProvider _types = new();

    public IXamlType GetXamlType(Type type) => _types.GetXamlType(type);
    public IXamlType GetXamlType(string fullName) => _types.GetXamlType(fullName);
    public XmlnsDefinition[] GetXmlnsDefinitions() => _types.GetXmlnsDefinitions();

    public static MainWindow? Main { get; private set; }
    public static string Version =>
        typeof(App).Assembly.GetName().Version is Version v ? $"{v.Major}.{v.Minor}.{v.Build}" : "1.0";

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        UnhandledException += (_, e) =>
        {
            Program.WriteCrash(e.Exception?.ToString() ?? e.Message);
            try { CoreHub.Shared.Send("session", "record", new { line = "App error: " + e.Message }); } catch { }
            e.Handled = true;
        };
        try
        {
            Program.Mark("launched");
            Resources.MergedDictionaries.Add(new XamlControlsResources());
            Program.Mark("control styles loaded");
            var window = new MainWindow();
            Main = window;
            Program.Mark("window made");
            CoreHub.Shared.Start(window.DispatcherQueue, Version);
            Program.Mark("engine started");
            window.Activate();
            window.Started();
            Program.Mark("window shown");
        }
        catch (Exception e)
        {
            Program.WriteCrash(e.ToString());
            throw;
        }
    }
}
