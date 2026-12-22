// The main window: a menu bar, a sidebar of tools and the chosen tool beside
// it, as in the Mac's MainView. The camera connects as soon as the window
// opens, whichever tool is shown.

using System.Text.Json;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using PentaxUtility.Core;
using PentaxUtility.Pages;
using PentaxUtility.Ui;
using Windows.System;

namespace PentaxUtility;

public sealed class MainWindow : Window
{
    private readonly NavigationView _nav = new()
    {
        PaneDisplayMode = NavigationViewPaneDisplayMode.Left,
        IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed,
        IsSettingsVisible = false,
        IsPaneToggleButtonVisible = false,
        OpenPaneLength = 230,
    };
    private readonly ContentControl _content = new()
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch,
        VerticalContentAlignment = VerticalAlignment.Stretch,
    };
    private readonly Dictionary<Tool, ToolPage> _pages = new();
    private ToolPage? _shown;
    private Tool _selected = Tool.Tether;
    private readonly MenuFlyoutItem _takePhoto = new() { Text = "Take Photo" };
    private readonly MenuFlyoutItem _reconnect = new() { Text = "Reconnect" };
    private readonly MenuFlyoutItem _disconnect = new() { Text = "Disconnect" };
    private readonly MenuFlyoutItem _discard = new() { Text = "Discard Stuck Photo" };
    private bool _closing;

    public MainWindow()
    {
        Title = "PentaxUtility";
        // As large as the Mac window's tools need, within the screen.
        var work = Microsoft.UI.Windowing.DisplayArea.Primary.WorkArea;
        int w = Math.Min(1120, (int)(work.Width * 0.92)), h = Math.Min(860, (int)(work.Height * 0.92));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(work.X + (work.Width - w) / 2, work.Y + (work.Height - h) / 2, w, h));
        var icon = Path.Combine(AppContext.BaseDirectory, "Assets", "PentaxUtility.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        SystemBackdrop = new Microsoft.UI.Xaml.Media.MicaBackdrop();

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var menu = BuildMenu(root);
        root.Children.Add(menu);
        Grid.SetRow(_nav, 1);
        root.Children.Add(_nav);
        Content = root;

        foreach (var (group, tools) in ToolInfo.Groups)
        {
            _nav.MenuItems.Add(new NavigationViewItemHeader { Content = group });
            foreach (var tool in tools)
            {
                _nav.MenuItems.Add(new NavigationViewItem
                {
                    Content = ToolInfo.Title(tool),
                    Icon = new FontIcon { Glyph = ToolInfo.Glyph(tool) },
                    Tag = tool,
                });
            }
        }
        _nav.Content = _content;
        _nav.SelectionChanged += (_, e) =>
        {
            if (e.SelectedItem is NavigationViewItem item && item.Tag is Tool tool) Choose(tool);
        };

        CoreHub.Shared.StateChanged += OnState;
        AppWindow.Closing += OnClosing;
    }

    public void Started()
    {
        if (CoreHub.Shared.LoadError is string error)
        {
            _content.Content = U.Scroll(U.V(10, U.Title("PentaxUtility couldn't start"), U.Text(error, select: true),
                U.Callout("Reinstall PentaxUtility, or download it again from its GitHub Releases page.")));
            return;
        }
        var saved = LocalPrefs.Get("selectedTool");
        var tool = Enum.TryParse<Tool>(saved, out var t) ? t : Tool.Tether;
        foreach (var item in _nav.MenuItems.OfType<NavigationViewItem>())
            if (item.Tag is Tool x && x == tool) _nav.SelectedItem = item;
        Choose(tool);
        // For the build's own screen check: `--measure <part> <file>` has a
        // tool measure a photo at start, as if it had been dropped on it.
        var args = Environment.GetCommandLineArgs();
        var at = Array.IndexOf(args, "--measure");
        if (at >= 0 && at + 2 < args.Length)
            CoreHub.Shared.Send(args[at + 1], "measure", new { path = args[at + 2] });
        // `--scroll <points>` scrolls the tool down after a few seconds.
        var sc = Array.IndexOf(args, "--scroll");
        if (sc >= 0 && sc + 1 < args.Length && double.TryParse(args[sc + 1], out var offset))
        {
            var timer = DispatcherQueue.CreateTimer();
            timer.Interval = TimeSpan.FromSeconds(6);
            timer.IsRepeating = false;
            timer.Tick += (_, _) => { if (_shown?.View is ScrollViewer v) v.ChangeView(null, offset, null, true); };
            timer.Start();
        }
    }

    private void Choose(Tool tool)
    {
        if (_shown != null && tool == _selected) return;
        if (_shown != null) CoreHub.Shared.Send("session", "record", new { line = $"Showing tool: {ToolInfo.Title(tool)}" });
        _shown?.Hidden();
        _selected = tool;
        LocalPrefs.Set("selectedTool", tool.ToString());
        if (!_pages.TryGetValue(tool, out var page))
        {
            page = Make(tool);
            _pages[tool] = page;
        }
        _shown = page;
        _content.Content = page.View;
        page.Refresh();
        page.Shown();
    }

    private static ToolPage Make(Tool tool) => tool switch
    {
        Tool.Tether => new TetherPage(),
        Tool.LiveView => new LiveViewPage(),
        Tool.CameraInfo => new CameraInfoPage(),
        Tool.HotPixels => new HotPixelPage(),
        Tool.DustCheck => new DustCheckPage(),
        Tool.HealthLog => new HealthLogPage(),
        Tool.StarFocus => new StarFocusPage(),
        Tool.FilmScan => new FilmScanPage(),
        Tool.AFFineTune => new FineTunePage(),
        Tool.LensTest => new LensTestPage(),
        Tool.FocusStack => new FocusStackPage(),
        Tool.PixelShift => new PixelShiftPage(),
        _ => new TetherPage(),
    };

    private void OnState(string part, JsonElement state)
    {
        if (part == "session")
        {
            _takePhoto.IsEnabled = state.Bool("canShoot");
            _reconnect.IsEnabled = state.Bool("hasCamera");
            _disconnect.IsEnabled = state.Bool("hasCamera");
            _discard.IsEnabled = state.Bool("stuckPhoto");
        }
        if (_shown != null && (part == "session" || _shown.Parts.Contains(part))) _shown.Update(part, state);
        if (part == "viewer") ViewerWindow.OnState(state);
    }

    private MenuBar BuildMenu(Grid root)
    {
        var bar = new MenuBar();
        var file = new MenuBarItem { Title = "File" };
        file.Items.Add(Item("Choose Save Folder…", SessionInfo.ChooseFolder, VirtualKey.O, VirtualKeyModifiers.Control));
        file.Items.Add(new MenuFlyoutSeparator());
        file.Items.Add(Item("Exit", Close));
        bar.Items.Add(file);

        var camera = new MenuBarItem { Title = "Camera" };
        Wire(_takePhoto, () => SessionInfo.Send("takePhoto"), VirtualKey.Enter, VirtualKeyModifiers.Control);
        camera.Items.Add(_takePhoto);
        camera.Items.Add(new MenuFlyoutSeparator());
        Wire(_reconnect, () => SessionInfo.Send("reconnect"), VirtualKey.R, VirtualKeyModifiers.Control);
        camera.Items.Add(_reconnect);
        Wire(_disconnect, () => SessionInfo.Send("disconnect"));
        camera.Items.Add(_disconnect);
        camera.Items.Add(new MenuFlyoutSeparator());
        camera.Items.Add(Item("Run Camera Check", () => SessionInfo.Send("cameraCheck")));
        Wire(_discard, () => SessionInfo.Send("discardStuckPhoto"));
        camera.Items.Add(_discard);
        camera.Items.Add(new MenuFlyoutSeparator());
        camera.Items.Add(Item("Show Log Files", () => Shell.Reveal(SessionInfo.State.Str("logPath"))));
        bar.Items.Add(camera);

        var window = new MenuBarItem { Title = "Window" };
        window.Items.Add(Item("Open Viewer", ViewerWindow.Open, VirtualKey.T, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift));
        bar.Items.Add(window);

        var help = new MenuBarItem { Title = "Help" };
        help.Items.Add(Item("PentaxUtility on GitHub", () => Shell.Open("https://github.com/tli0312/pentaxutilitywindows")));
        help.Items.Add(Item("About PentaxUtility", ShowAbout));
        bar.Items.Add(help);
        return bar;
    }

    private static MenuFlyoutItem Item(string text, Action action, VirtualKey key = VirtualKey.None,
        VirtualKeyModifiers modifiers = VirtualKeyModifiers.None)
    {
        var item = new MenuFlyoutItem { Text = text };
        Wire(item, action, key, modifiers);
        return item;
    }

    private static void Wire(MenuFlyoutItem item, Action action, VirtualKey key = VirtualKey.None,
        VirtualKeyModifiers modifiers = VirtualKeyModifiers.None)
    {
        item.Click += (_, _) => action();
        if (key != VirtualKey.None)
            item.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = key, Modifiers = modifiers });
    }

    private async void ShowAbout()
    {
        var dialog = new ContentDialog
        {
            Title = "PentaxUtility",
            Content = U.V(6,
                U.Text($"Version {App.Version} for Windows"),
                U.Callout($"Engine {CoreHub.Shared.EngineVersion}"),
                U.Callout("Tools for Pentax K-1, K-1 Mark II, KP and K-3 Mark III bodies over USB. Free software under the GNU GPL version 3. RAW files are read with LibRaw. Credits and licences are in THIRD-PARTY.md in the app folder.")),
            CloseButtonText = "OK",
            XamlRoot = Content.XamlRoot,
        };
        await dialog.ShowAsync();
    }

    private async void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_closing) return;
        args.Cancel = true;
        _closing = true;
        ViewerWindow.CloseIfOpen();
        await Task.Run(() => CoreHub.Shared.Shutdown());
        Close();
    }
}
