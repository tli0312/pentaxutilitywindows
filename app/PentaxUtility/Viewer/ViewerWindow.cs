// The viewer window, as the Mac's Viewer/ViewerWindowController.swift and
// ImageCanvasView.swift: shows each new photo in the save folder as soon as it
// has finished copying, full screen on any display if you like. The engine's
// "viewer" part watches the folder and prepares each picture; this window
// draws it, turned by the picture's EXIF orientation.

using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using PentaxUtility.Core;
using PentaxUtility.Ui;
using Windows.Foundation;
using Windows.System;

namespace PentaxUtility.Pages;

/// Opens and closes the one viewer window and hands it the engine's state.
public static class ViewerWindow
{
    private static ViewerWin? _window;
    private static JsonElement? _last;

    public static void Open()
    {
        if (_window == null)
        {
            _window = new ViewerWin(_last);
            _window.Closed += (_, _) => { _window = null; };
        }
        _window.ShowAndActivate();
    }

    public static void CloseIfOpen() => _window?.Close();

    public static void OnState(JsonElement s)
    {
        _last = s.Clone();
        _window?.Apply(_last.Value);
    }
}

/// Takes keys for the viewer: a control so it can hold the keyboard focus.
internal sealed class ViewerSurface : UserControl
{
    public ViewerSurface()
    {
        IsTabStop = true;
        UseSystemFocusVisuals = false;
        FocusVisualPrimaryThickness = new Thickness(0);
        FocusVisualSecondaryThickness = new Thickness(0);
    }

    public void SetCursor(InputSystemCursorShape? shape) => ProtectedCursor = shape is InputSystemCursorShape s ? InputSystemCursor.Create(s) : null;
}

internal sealed class ViewerWin : Window
{
    private enum Zoom { Fit, Actual }

    private readonly ViewerSurface _surface = new();
    private readonly Grid _root = new() { Background = new SolidColorBrush(Colors.Black) };
    private readonly Canvas _canvas = new() { Background = new SolidColorBrush(Colors.Black) };
    private readonly Image _image = new() { Stretch = Stretch.Fill };
    private readonly RotateTransform _rotate = new();
    private readonly ScaleTransform _mirror = new();
    private readonly TextBlock _message = new()
    {
        FontSize = 20, Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 184, 184, 184)), TextAlignment = TextAlignment.Center,
        TextWrapping = TextWrapping.Wrap, MaxWidth = 640, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        Margin = new Thickness(24), IsHitTestVisible = false,
    };
    private readonly Border _infoBox = new()
    {
        Background = new SolidColorBrush(Windows.UI.Color.FromArgb(158, 0, 0, 0)), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 6, 12, 6),
        Margin = new Thickness(16), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Opacity = 0, IsHitTestVisible = false,
    };
    private readonly TextBlock _info = new() { Foreground = new SolidColorBrush(Colors.White), FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.Medium, TextTrimming = TextTrimming.CharacterEllipsis, TextWrapping = TextWrapping.NoWrap };
    private readonly MenuFlyout _menu = new();

    private JsonElement? _state;
    private Zoom _zoom = Zoom.Fit;
    private Point _offset;
    private Point? _dragFrom;
    private string _shownKey = "", _shownPath = "";
    private bool _shownFull;
    private int _decodedFor;
    private int _rotation;
    private bool _mirrored;
    private double _width, _height, _fullWidth, _fullHeight;
    private bool _hasImage, _shownBefore, _pinInfo, _keepAwake = true, _awakeSet;
    private int _infoGeneration;
    private int _lastMaxPixel;
    private ulong _displayId;
    private (DisplayArea area, bool fullScreen)? _pendingMove;

    public ViewerWin(JsonElement? state)
    {
        Title = "Viewer";
        var icon = System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "PentaxUtility.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        AppWindow.TitleBar.BackgroundColor = Colors.Black;
        AppWindow.TitleBar.ForegroundColor = Colors.White;
        AppWindow.TitleBar.InactiveBackgroundColor = Colors.Black;
        AppWindow.TitleBar.ButtonBackgroundColor = Colors.Black;
        AppWindow.TitleBar.ButtonForegroundColor = Colors.White;
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = Colors.Black;

        var turns = new TransformGroup();
        turns.Children.Add(_rotate);
        turns.Children.Add(_mirror);
        _image.RenderTransform = turns;
        _image.RenderTransformOrigin = new Point(0.5, 0.5);
        _image.Visibility = Visibility.Collapsed;
        _canvas.Children.Add(_image);
        _infoBox.Child = _info;
        _root.Children.Add(_canvas);
        _root.Children.Add(_message);
        _root.Children.Add(_infoBox);
        _root.ContextFlyout = _menu;
        _menu.Opening += (_, _) => BuildMenu();
        _surface.Content = _root;
        Content = _surface;

        _canvas.SizeChanged += (_, _) => Layout();
        _surface.KeyDown += OnKey;
        _canvas.PointerPressed += OnPressed;
        _canvas.PointerMoved += OnMoved;
        _canvas.PointerReleased += (_, e) => { _dragFrom = null; _canvas.ReleasePointerCapture(e.Pointer); SetCursor(InputSystemCursorShape.Arrow); };
        _canvas.PointerWheelChanged += OnWheel;
        _canvas.DoubleTapped += (_, e) => { ToggleZoom(e.GetPosition(_canvas)); e.Handled = true; };
        Activated += (_, e) => { if (e.WindowActivationState != WindowActivationState.Deactivated) _surface.Focus(FocusState.Programmatic); };
        AppWindow.Changed += OnAppWindowChanged;
        Closed += (_, _) =>
        {
            CoreHub.Shared.Send("viewer", "close");
            SetAwake(false);
            ShowCursorAgain();
        };

        if (state is JsonElement s) Apply(s);
    }

    // MARK: Opening and displays

    public void ShowAndActivate()
    {
        var first = !_shownBefore;
        if (first)
        {
            _shownBefore = true;
            MoveTo(InitialDisplay());
        }
        Activate();
        CoreHub.Shared.Send("viewer", "open");
        UpdateMaxPixel(force: true);
        SetAwake(true);
        if (first && _state is JsonElement s && s.Bool("startInFullScreen") && !IsFullScreen)
            DispatcherQueue.TryEnqueue(() => SetFullScreen(true));
    }

    private bool IsFullScreen => AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;

    private static DisplayArea InitialDisplay()
    {
        var all = DisplayArea.FindAll();
        if (ulong.TryParse(LocalPrefs.Get("viewer.display"), out var id))
            for (var i = 0; i < all.Count; i++)
                if (all[i].DisplayId.Value == id) return all[i];
        return DisplayArea.Primary;
    }

    private void MoveTo(DisplayArea area)
    {
        var work = area.WorkArea;
        int w = (int)Math.Round(work.Width * 0.75), h = (int)Math.Round(work.Height * 0.75);
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(work.X + (work.Width - w) / 2, work.Y + (work.Height - h) / 2, w, h));
    }

    private void SetFullScreen(bool on)
    {
        if (on == IsFullScreen) return;
        AppWindow.SetPresenter(on ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Overlapped);
        if (on) HideCursorUntilMoved();
        else ShowCursorAgain();
        if (!on && _pendingMove is var (area, full))
        {
            _pendingMove = null;
            DispatcherQueue.TryEnqueue(() => ShowOn(area, full));
        }
    }

    private void ShowOn(DisplayArea area, bool fullScreen)
    {
        var current = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest);
        var same = current.DisplayId.Value == area.DisplayId.Value;
        if (IsFullScreen)
        {
            if (same) { if (!fullScreen) SetFullScreen(false); }
            else { _pendingMove = (area, fullScreen); SetFullScreen(false); }
            return;
        }
        if (!same) MoveTo(area);
        if (fullScreen) SetFullScreen(true);
    }

    private void OnAppWindowChanged(AppWindow sender, AppWindowChangedEventArgs args)
    {
        if (args.DidPositionChange || args.DidSizeChange || args.DidPresenterChange)
        {
            var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest);
            if (area.DisplayId.Value != _displayId)
            {
                _displayId = area.DisplayId.Value;
                LocalPrefs.Set("viewer.display", _displayId.ToString());
            }
            UpdateMaxPixel(force: false);
        }
    }

    /// The longer side of the screen in pixels, the size pictures are prepared at.
    private void UpdateMaxPixel(bool force)
    {
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest);
        var max = Math.Min(8192, Math.Max(area.OuterBounds.Width, area.OuterBounds.Height));
        if (max <= 0 || (!force && max == _lastMaxPixel)) return;
        var changed = _lastMaxPixel != 0 && max != _lastMaxPixel;
        _lastMaxPixel = max;
        CoreHub.Shared.Send("viewer", "setMaxPixel", new { value = max });
        if (changed && _hasImage) CoreHub.Shared.Send("viewer", "reload");
    }

    // MARK: Keeping the display awake

    [DllImport("kernel32.dll")]
    private static extern uint SetThreadExecutionState(uint flags);
    private const uint EsContinuous = 0x80000000, EsDisplayRequired = 0x00000002;

    private void SetAwake(bool open)
    {
        var want = open && _keepAwake;
        if (want == _awakeSet) return;
        _awakeSet = want;
        SetThreadExecutionState(want ? EsContinuous | EsDisplayRequired : EsContinuous);
    }

    // MARK: State from the engine

    public void Apply(JsonElement s)
    {
        var flash = s.Bool("flashInfo");
        _state = s;
        _pinInfo = s.Bool("pinInfo");
        var keepAwake = s.Bool("keepDisplayAwake");
        if (keepAwake != _keepAwake) { _keepAwake = keepAwake; SetAwake(_shownBefore); }

        var image = s.Get("image");
        if (image is JsonElement img && img.ValueKind == JsonValueKind.Object) ShowImage(img);
        else if (s.Int("index") == null || s.Str("message") != null) ClearImage();

        var index = s.Int("index");
        int count = s.Int("count") ?? 0;
        if (index is int i)
        {
            var name = s.Str("name") ?? "";
            Title = $"{name} — {i + 1} of {count}";
            var info = $"{name}     {i + 1} of {count}";
            if (s.Date("arrival") is DateTime arrival) info += $"     {arrival.ToLocalTime():T}";
            if (_zoom == Zoom.Actual) info += "     100%";
            if (s.Bool("isOlder")) info += "     Older photo · End shows the newest";
            _info.Text = info;
            SetMessage(s.Str("message"));
        }
        else
        {
            Title = $"Viewer — {s.Str("folder")}";
            _info.Text = "";
            SetMessage(s.Str("placeholder"));
        }
        UpdateInfo(flash);
        if (flash && IsFullScreen) HideCursorUntilMoved();
    }

    private void SetMessage(string? text)
    {
        _message.Text = text ?? "";
        _message.Visibility = string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;
    }

    private void ShowImage(JsonElement img)
    {
        var key = img.Str("key") ?? "";
        var path = img.Str("path") ?? "";
        var full = img.Bool("isFull");
        _rotation = ((img.Int("rotation") ?? 0) % 4 + 4) % 4;
        _mirrored = img.Bool("mirror");
        _width = img.Num("width") ?? 0;
        _height = img.Num("height") ?? 0;
        _fullWidth = img.Num("fullWidth") ?? _width;
        _fullHeight = img.Num("fullHeight") ?? _height;
        if (key != _shownKey) { _zoomKeyChanged(); }
        var decode = DecodeSize();
        if (path != _shownPath || full != _shownFull || decode != _decodedFor || key != _shownKey)
        {
            _shownKey = key;
            _shownPath = path;
            _shownFull = full;
            _decodedFor = decode;
            Load(path, decode);
        }
        _hasImage = true;
        _image.Visibility = Visibility.Visible;
        _rotate.Angle = _rotation * 90;
        _mirror.ScaleX = _mirrored ? -1 : 1;
        Layout();
    }

    // A new photo keeps the zoom, as on the Mac, but starts centred.
    private void _zoomKeyChanged() => _offset = new Point(0, 0);

    /// Pictures that the window opens itself (JPEG, PNG, TIFF) are decoded at
    /// screen size to save memory, and at full size at 100%.
    private int DecodeSize()
    {
        if (_zoom == Zoom.Actual) return 0;
        var longer = Math.Max(_width, _height);
        return _lastMaxPixel > 0 && longer > _lastMaxPixel ? _lastMaxPixel : 0;
    }

    private void Load(string path, int decode)
    {
        if (!File.Exists(path)) return;
        var bitmap = new BitmapImage { CreateOptions = BitmapCreateOptions.IgnoreImageCache };
        if (decode > 0)
        {
            // Decode sizes are before the picture is turned.
            var unturnedWide = _rotation % 2 == 1 ? _height >= _width : _width >= _height;
            if (unturnedWide) bitmap.DecodePixelWidth = decode; else bitmap.DecodePixelHeight = decode;
        }
        bitmap.ImageFailed += (_, _) => { if (_shownPath == path) CoreHub.Shared.Send("viewer", "reload"); };
        try { bitmap.UriSource = new Uri(path); } catch { return; }
        _image.Source = bitmap;
    }

    private void ClearImage()
    {
        _hasImage = false;
        _shownKey = _shownPath = "";
        _image.Source = null;
        _image.Visibility = Visibility.Collapsed;
    }

    // MARK: Drawing

    private double RasterScale => _root.XamlRoot?.RasterizationScale ?? 1;

    /// Lays the picture out: fitted to the window, or one photo pixel per screen pixel.
    private void Layout()
    {
        if (!_hasImage || _fullWidth <= 0 || _fullHeight <= 0) return;
        double bw = _canvas.ActualWidth, bh = _canvas.ActualHeight;
        if (bw <= 0 || bh <= 0) return;
        double shownW, shownH;
        if (_zoom == Zoom.Fit)
        {
            var scale = Math.Min(bw / _fullWidth, bh / _fullHeight);
            shownW = _fullWidth * scale;
            shownH = _fullHeight * scale;
            _offset = new Point(0, 0);
        }
        else
        {
            shownW = _fullWidth / RasterScale;
            shownH = _fullHeight / RasterScale;
            ClampOffset(shownW, shownH, bw, bh);
        }
        double cx = bw / 2 + _offset.X, cy = bh / 2 + _offset.Y;
        // The element is laid out before turning: a quarter turn swaps its sides.
        double ew = _rotation % 2 == 1 ? shownH : shownW, eh = _rotation % 2 == 1 ? shownW : shownH;
        _image.Width = ew;
        _image.Height = eh;
        Canvas.SetLeft(_image, Math.Round(cx - ew / 2));
        Canvas.SetTop(_image, Math.Round(cy - eh / 2));
    }

    private void ClampOffset(double w, double h, double bw, double bh)
    {
        double maxX = Math.Max(0, (w - bw) / 2), maxY = Math.Max(0, (h - bh) / 2);
        _offset = new Point(Math.Clamp(_offset.X, -maxX, maxX), Math.Clamp(_offset.Y, -maxY, maxY));
    }

    private void SetZoom(Zoom mode, Point? at = null)
    {
        if (mode == _zoom) return;
        if (mode == Zoom.Actual && _hasImage && _fullWidth > 0)
        {
            double bw = _canvas.ActualWidth, bh = _canvas.ActualHeight;
            var scale = Math.Min(bw / _fullWidth, bh / _fullHeight);
            double fw = _fullWidth * scale, fh = _fullHeight * scale;
            double fx = (bw - fw) / 2, fy = (bh - fh) / 2;
            if (at is Point p && p.X >= fx && p.X <= fx + fw && p.Y >= fy && p.Y <= fy + fh)
            {
                // Keep the clicked spot under the pointer.
                double u = (p.X - fx) / fw, v = (p.Y - fy) / fh;
                double aw = _fullWidth / RasterScale, ah = _fullHeight / RasterScale;
                _offset = new Point(p.X - u * aw + aw / 2 - bw / 2, p.Y - v * ah + ah / 2 - bh / 2);
            }
            else _offset = new Point(0, 0);
        }
        _zoom = mode;
        CoreHub.Shared.Send("viewer", "setZoomActual", new { value = mode == Zoom.Actual });
        var decode = DecodeSize();
        if (decode != _decodedFor && _shownPath != "") { _decodedFor = decode; Load(_shownPath, decode); }
        Layout();
        if (_state is JsonElement s) Apply(s);
    }

    private void ToggleZoom(Point? at) => SetZoom(_zoom == Zoom.Fit ? Zoom.Actual : Zoom.Fit, at);

    // MARK: Info bar

    private void UpdateInfo(bool flash)
    {
        if (_pinInfo) { SetInfoVisible(true, false); return; }
        if (!flash) { if (_info.Text == "") SetInfoVisible(false, false); return; }
        var generation = ++_infoGeneration;
        SetInfoVisible(true, false);
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(2.5);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => { if (generation == _infoGeneration && !_pinInfo) SetInfoVisible(false, true); };
        timer.Start();
    }

    private void SetInfoVisible(bool visible, bool animated)
    {
        var target = visible && _info.Text != "" ? 1.0 : 0.0;
        if (!animated) { _infoBox.Opacity = target; return; }
        var fade = new DoubleAnimation { To = target, Duration = TimeSpan.FromSeconds(target > 0 ? 0.15 : 0.5), EnableDependentAnimation = true };
        Storyboard.SetTarget(fade, _infoBox);
        Storyboard.SetTargetProperty(fade, "Opacity");
        var board = new Storyboard();
        board.Children.Add(fade);
        board.Begin();
    }

    // MARK: Pointer and keys

    private void SetCursor(InputSystemCursorShape shape) =>
        _surface.SetCursor(shape == InputSystemCursorShape.Arrow ? null : shape);

    [DllImport("user32.dll")]
    private static extern int ShowCursor(bool show);

    /// As NSCursor.setHiddenUntilMouseMoves: full screen hides the pointer
    /// until the mouse moves.
    private void HideCursorUntilMoved()
    {
        if (_cursorHidden) return;
        _cursorHidden = true;
        ShowCursor(false);
    }

    private void ShowCursorAgain()
    {
        if (!_cursorHidden) return;
        _cursorHidden = false;
        ShowCursor(true);
    }

    private bool _cursorHidden;

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        _surface.Focus(FocusState.Pointer);
        var point = e.GetCurrentPoint(_canvas);
        if (!point.Properties.IsLeftButtonPressed) return;
        _dragFrom = point.Position;
        _canvas.CapturePointer(e.Pointer);
    }

    private void OnMoved(object sender, PointerRoutedEventArgs e)
    {
        ShowCursorAgain();
        if (_zoom != Zoom.Actual || _dragFrom is not Point from) return;
        var p = e.GetCurrentPoint(_canvas).Position;
        _offset = new Point(_offset.X + p.X - from.X, _offset.Y + p.Y - from.Y);
        _dragFrom = p;
        SetCursor(InputSystemCursorShape.SizeAll);
        Layout();
    }

    private void OnWheel(object sender, PointerRoutedEventArgs e)
    {
        var point = e.GetCurrentPoint(_canvas);
        var ctrl = (e.KeyModifiers & VirtualKeyModifiers.Control) != 0;
        var delta = point.Properties.MouseWheelDelta;
        if (ctrl)
        {
            // Ctrl+wheel and the touchpad's pinch zoom in and out.
            if (delta > 0 && _zoom == Zoom.Fit) SetZoom(Zoom.Actual, point.Position);
            else if (delta < 0 && _zoom == Zoom.Actual) SetZoom(Zoom.Fit);
            e.Handled = true;
            return;
        }
        if (_zoom != Zoom.Actual) return;
        if (point.Properties.IsHorizontalMouseWheel) _offset = new Point(_offset.X - delta, _offset.Y);
        else _offset = new Point(_offset.X, _offset.Y + delta);
        Layout();
        e.Handled = true;
    }

    private void OnKey(object sender, KeyRoutedEventArgs e)
    {
        var ctrl = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
        var alt = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Menu).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
        if (ctrl || alt) return;
        switch (e.Key)
        {
            case VirtualKey.Left: Go("previous"); break;
            case VirtualKey.Right: Go("next"); break;
            case VirtualKey.Home: Go("first"); break;
            case VirtualKey.End: case VirtualKey.L: Go("newest"); break;
            case VirtualKey.Escape: Escape(); break;
            case VirtualKey.Space: case VirtualKey.Z: ToggleZoom(null); break;
            case VirtualKey.F: case VirtualKey.F11: SetFullScreen(!IsFullScreen); break;
            case VirtualKey.I: TogglePinInfo(); break;
            default: return;
        }
        e.Handled = true;
    }

    private static void Go(string action) => CoreHub.Shared.Send("viewer", action);

    private void Escape()
    {
        if (IsFullScreen) SetFullScreen(false);
        else if (_zoom == Zoom.Actual) SetZoom(Zoom.Fit);
    }

    private void TogglePinInfo()
    {
        _pinInfo = !_pinInfo;
        CoreHub.Shared.Send("viewer", "setPinInfo", new { value = _pinInfo });
        SetInfoVisible(_pinInfo, !_pinInfo);
    }

    // MARK: Menu

    private void BuildMenu()
    {
        _menu.Items.Clear();
        var s = _state;
        int count = s?.Int("count") ?? 0;
        int? index = s?.Int("index");
        var current = s?.Str("currentPath");
        _menu.Items.Add(Item("Previous Photo", () => Go("previous"), count > 0 && (index ?? count) > 0));
        _menu.Items.Add(Item("Next Photo", () => Go("next"), index is int i && i + 1 < count));
        _menu.Items.Add(Item("First Photo", () => Go("first"), count > 0));
        _menu.Items.Add(Item("Newest Photo", () => Go("newest"), count > 0));
        _menu.Items.Add(new MenuFlyoutSeparator());
        _menu.Items.Add(Toggle("Actual Size (100%)", _zoom == Zoom.Actual, () => SetZoom(Zoom.Actual), current != null));
        _menu.Items.Add(Toggle("Fit to Window", _zoom == Zoom.Fit, () => SetZoom(Zoom.Fit), current != null));
        _menu.Items.Add(Toggle("Always Show Info Bar", _pinInfo, TogglePinInfo));
        _menu.Items.Add(Item(IsFullScreen ? "Exit Full Screen" : "Enter Full Screen", () => SetFullScreen(!IsFullScreen)));
        var displays = new MenuFlyoutSubItem { Text = "Show on Display" };
        var all = DisplayArea.FindAll();
        var here = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).DisplayId.Value;
        for (var n = 0; n < all.Count; n++)
        {
            var area = all[n];
            var label = $"{n + 1}. Display {n + 1} ({area.OuterBounds.Width} × {area.OuterBounds.Height})";
            displays.Items.Add(Toggle(label, area.DisplayId.Value == here, () =>
            {
                LocalPrefs.Set("viewer.display", area.DisplayId.Value.ToString());
                ShowOn(area, IsFullScreen);
            }));
        }
        _menu.Items.Add(displays);
        _menu.Items.Add(new MenuFlyoutSeparator());
        _menu.Items.Add(Item("Choose Save Folder…", SessionInfo.ChooseFolder));
        _menu.Items.Add(Item("Show Folder in File Explorer", () => Shell.Open(s?.Str("folder"))));
        _menu.Items.Add(Item("Show Photo in File Explorer", () => Shell.Reveal(current), current != null));
        _menu.Items.Add(new MenuFlyoutSeparator());
        var options = new MenuFlyoutSubItem { Text = "Options" };
        options.Items.Add(Toggle("Jump to Each New Photo", s?.Bool("followNewShots") ?? true, () => Set("setFollowNewShots", !(s?.Bool("followNewShots") ?? true))));
        options.Items.Add(Toggle("Open in Full Screen", s?.Bool("startInFullScreen") ?? false, () => Set("setStartInFullScreen", !(s?.Bool("startInFullScreen") ?? false))));
        options.Items.Add(Toggle("Keep Display Awake", _keepAwake, () => Set("setKeepDisplayAwake", !_keepAwake)));
        options.Items.Add(new MenuFlyoutSeparator());
        options.Items.Add(Header("On Opening"));
        var start = s?.Str("startMode") ?? "newest";
        options.Items.Add(Toggle("Show the Newest Photo", start == "newest", () => CoreHub.Shared.Send("viewer", "setStartMode", new { value = "newest" })));
        options.Items.Add(Toggle("Wait for the Next Photo", start == "waitForNext", () => CoreHub.Shared.Send("viewer", "setStartMode", new { value = "waitForNext" })));
        options.Items.Add(new MenuFlyoutSeparator());
        options.Items.Add(Header("RAW+JPEG Pairs"));
        var pair = s?.Str("pairPreference") ?? "jpeg";
        options.Items.Add(Toggle("Show the JPEG (faster)", pair == "jpeg", () => CoreHub.Shared.Send("viewer", "setPairPreference", new { value = "jpeg" })));
        options.Items.Add(Toggle("Show the RAW", pair == "raw", () => CoreHub.Shared.Send("viewer", "setPairPreference", new { value = "raw" })));
        _menu.Items.Add(options);
    }

    private static void Set(string action, bool value) => CoreHub.Shared.Send("viewer", action, new { value });

    private static MenuFlyoutItem Item(string text, Action action, bool enabled = true)
    {
        var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled };
        item.Click += (_, _) => action();
        return item;
    }

    private static ToggleMenuFlyoutItem Toggle(string text, bool on, Action action, bool enabled = true)
    {
        var item = new ToggleMenuFlyoutItem { Text = text, IsChecked = on, IsEnabled = enabled };
        item.Click += (_, _) => action();
        return item;
    }

    private static MenuFlyoutItem Header(string text) => new() { Text = text, IsEnabled = false, FontSize = 12 };
}
