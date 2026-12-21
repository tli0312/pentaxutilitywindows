// Star Focus Meter, as the Mac's Tools/StarFocus/StarFocusTool.swift.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;
using PentaxUtility.Ui;
using Windows.Foundation;
using Windows.System;

namespace PentaxUtility.Pages;

public sealed class StarFocusPage : ToolPage
{
    private readonly Grid _view = new() { Padding = new Thickness(18), RowSpacing = 10 };
    private readonly CameraHeader _header;
    private readonly Button _stopLive = U.Button("Stop Live View", () => SessionInfo.Send("liveView", new { on = false }));
    private readonly Button _startLive = U.Button("Start Live View", () => SessionInfo.Send("liveView", new { on = true }));
    private readonly ProblemBanner _problem = new();
    private readonly RadioButtons _source = new() { MaxColumns = 2, ItemsSource = new[] { "Live view", "Test shots" } };
    private readonly FittedPicture _picture = new() { MinHeight = 340 };
    private readonly TextBlock _placeholder = U.Text("", 14);
    private readonly ProgressRing _placeholderRing = new() { IsActive = true, Width = 20, Height = 20 };
    private readonly StackPanel _placeholderPanel;
    private readonly TextBlock _position = U.Text("Position 0", 13, mono: true);
    private readonly TextBlock _hfr = U.Text("–", 40, bold: true);
    private readonly TextBlock _hfrUnit = U.Caption("Smaller is sharper.");
    private readonly TextBlock _stars = U.Caption();
    private readonly TextBlock _best = U.Text("", 13, mono: true);
    private readonly TextBlock _message = U.Text("", 13);
    private readonly Button _resweep;
    private readonly RadioButtons _graphBy = new() { MaxColumns = 2, ItemsSource = new[] { "Time", "Focus position" }, SelectedIndex = 0 };
    private readonly LineChart _chart = new(180) { YLabel = "Star size, px", YFromZero = true };
    private readonly Button _take;
    private readonly Button _stopShots = U.Button("Stop", () => Send("starFocus", "stop"));
    private readonly ProgressRing _shooting = U.Spinner();
    private readonly CheckBox _repeat;
    private readonly Image _boxImage = new() { MaxHeight = 160, Stretch = Stretch.Uniform };
    private readonly NumberBox _shots = Number(5, 21, 1);
    private readonly NumberBox _step = Number(1, 20, 1);
    private readonly NumberBox _settle = Number(0, 5, 0.5);
    private readonly Button _find;
    private readonly Button _stopSweep = U.Button("Stop", () => Send("starFocus", "stop"));
    private readonly TextBlock _sweepProgress = U.Caption();
    private readonly List<Button> _focusButtons = new();
    private JsonElement? _state;
    private bool _live, _tethered, _updating;
    private int _frameW = 720, _frameH = 480;
    private Point? _dragStart, _dragNow;
    private string? _previewPath, _boxPath;

    public override string[] Parts => new[] { "starFocus" };

    private static NumberBox Number(double min, double max, double step) => new()
    {
        Minimum = min, Maximum = max, SmallChange = step, LargeChange = step, Width = 110,
        SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline,
    };

    public StarFocusPage()
    {
        _header = new CameraHeader(U.H(8, _stopLive, _startLive));
        _source.SelectionChanged += (_, _) =>
        {
            if (_updating || _source.SelectedIndex < 0) return;
            Send("starFocus", "setSource", new { value = _source.SelectedIndex == 0 ? "liveView" : "testShots" });
        };
        var pictureBar = U.Spread(_source, U.H(10, U.Caption("Drag on the picture to draw the box."), U.Button("Whole Frame", () => Send("starFocus", "wholeFrame"))));
        _placeholder.Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(191, 255, 255, 255));
        _placeholder.TextAlignment = TextAlignment.Center;
        _placeholderPanel = U.V(10, _placeholderRing, _placeholder);
        _placeholderPanel.HorizontalAlignment = HorizontalAlignment.Center;
        _placeholderPanel.VerticalAlignment = VerticalAlignment.Center;
        _placeholderPanel.Padding = new Thickness(30);
        _placeholderRing.HorizontalAlignment = HorizontalAlignment.Center;
        _picture.Children.Add(_placeholderPanel);
        _picture.Laid += DrawOverlay;
        var overlay = _picture.Overlay;
        overlay.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        overlay.PointerPressed += (_, e) => { _dragStart = Fraction(e.GetCurrentPoint(overlay).Position); _dragNow = null; overlay.CapturePointer(e.Pointer); };
        overlay.PointerMoved += (_, e) => { if (_dragStart != null) { _dragNow = Fraction(e.GetCurrentPoint(overlay).Position); DrawOverlay(); } };
        overlay.PointerReleased += (_, e) =>
        {
            if (_dragStart is Point a && _dragNow is Point b && (Math.Abs(a.X - b.X) > 0.005 || Math.Abs(a.Y - b.Y) > 0.005))
                Send("starFocus", "setBox", new { x0 = a.X, y0 = a.Y, x1 = b.X, y1 = b.Y });
            _dragStart = null;
            _dragNow = null;
            overlay.ReleasePointerCaptures();
            DrawOverlay();
        };

        var focusBar = U.H(6, U.Heading("Focus"));
        foreach (var (title, steps, key, mods, tip) in new[]
        {
            ("◀◀◀", -5, VirtualKey.Left, VirtualKeyModifiers.Shift, "Nearer, large step (Shift+←)"),
            ("◀◀", -2, VirtualKey.Left, VirtualKeyModifiers.Menu, "Nearer (Alt+←)"),
            ("◀", -1, VirtualKey.Left, VirtualKeyModifiers.None, "Nearer, one step (←)"),
            ("▶", 1, VirtualKey.Right, VirtualKeyModifiers.None, "Farther, one step (→)"),
            ("▶▶", 2, VirtualKey.Right, VirtualKeyModifiers.Menu, "Farther (Alt+→)"),
            ("▶▶▶", 5, VirtualKey.Right, VirtualKeyModifiers.Shift, "Farther, large step (Shift+→)"),
        })
        {
            var b = U.Button(title, () => Send("starFocus", "move", new { steps }), tip: tip + ". Needs an autofocus lens; with a manual lens, turn the ring and watch the number.");
            b.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = key, Modifiers = mods });
            _focusButtons.Add(b);
            focusBar.Children.Add(b);
        }
        focusBar.Children.Add(_position);
        focusBar.Children.Add(U.Button("Set to 0", () => Send("starFocus", "zero"), tip: "Calls where focus is now position 0 and clears the readings."));

        var left = new Grid { RowSpacing = 8 };
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.Children.Add(pictureBar);
        Grid.SetRow(_picture, 1);
        left.Children.Add(_picture);
        Grid.SetRow(focusBar, 2);
        left.Children.Add(focusBar);

        _message.Foreground = U.Orange;
        _resweep = U.Button("Sweep Again Here", () => { Send("starFocus", "setSource", new { value = "testShots" }); Send("starFocus", "sweep"); });
        var reading = U.V(6, U.Heading("Star size"), U.H(14, _hfr, U.V(2, _hfrUnit, _stars)), _best, _message, _resweep);
        _graphBy.SelectionChanged += (_, _) => UpdateChart();
        var graph = U.V(6, U.Spread(_graphBy, U.Button("Clear", () => Send("starFocus", "clear"))), _chart);
        _take = U.Button("Take Test Shot", () => { Send("starFocus", "setSource", new { value = "testShots" }); Send("starFocus", "shoot"); }, accent: true);
        _take.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.Enter, Modifiers = VirtualKeyModifiers.Control });
        _repeat = U.Check("Repeat", false, v => Send("starFocus", "setRepeat", new { value = v }),
            "Keeps taking test shots one after another until you press Stop, so you can turn the ring between them.");
        ToolTipService.SetToolTip(_boxImage, "The box from the last test shot, at full size.");
        var shots = U.V(8, U.Heading("Test shots"),
            U.Caption("Full resolution, so faint stars count too and the number is steadier than in live view. Set the exposure on the camera, a few seconds at a high ISO is usually enough."),
            U.H(10, _stopShots, _shooting, _take, _repeat), _boxImage);
        _shots.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_shots.Value)) Send("starFocus", "setSweepShots", new { value = (int)_shots.Value }); };
        _step.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_step.Value)) Send("starFocus", "setStepSize", new { value = (int)_step.Value }); };
        _settle.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_settle.Value)) Send("starFocus", "setSettle", new { value = _settle.Value }); };
        _find = U.Button("Find Best Focus", () => { Send("starFocus", "setSource", new { value = "testShots" }); Send("starFocus", "sweep"); }, accent: true);
        var sweep = U.V(8, U.Heading("Find best focus"),
            U.Caption("With an autofocus lens, the camera steps focus through a range centred on where it is now, takes a test shot at each step, and moves to where the stars were smallest. Focus roughly first, on a bright star in live view."),
            U.Facts(new List<(string, UIElement)> { ("Shots", _shots), ("Steps between shots", _step), ("Settle after moving, s", _settle) }),
            U.H(10, _stopSweep, _sweepProgress, _find));
        var notes = U.V(6, U.Heading("Good to know"),
            U.Caption("The number compares focus from one reading to the next; it depends on the lens, exposure and seeing, so it isn't an absolute measure. Live view is only 720 × 480 and shows bright stars only. Test shots are measured from the JPEG when the camera saves one, which is much faster; very bright stars can clip there (orange circles) and are left out when enough others are measured. Wind and poor seeing make the number jump, so look at the trend, not one reading."));
        var right = new ScrollViewer { Width = 340, Content = U.V(16, reading, graph, shots, sweep, notes), Padding = new Thickness(0, 0, 6, 0) };

        var body = new Grid { ColumnSpacing = 14 };
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.Children.Add(left);
        Grid.SetColumn(right, 1);
        body.Children.Add(right);

        _view.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _view.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _view.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _view.Children.Add(_header);
        Grid.SetRow(_problem, 1);
        _view.Children.Add(_problem);
        Grid.SetRow(body, 2);
        _view.Children.Add(body);

        CoreHub.Shared.LiveViewFrame += OnFrame;
    }

    public override UIElement View => _view;
    private bool _visible;

    public override void Shown()
    {
        _visible = true;
        Send("starFocus", "visible", new { value = true });
    }

    public override void Hidden()
    {
        _visible = false;
        Send("starFocus", "visible", new { value = false });
        if (SessionInfo.LiveViewActive && (_state.Str("phase") ?? "idle") == "idle") SessionInfo.Send("liveView", new { on = false });
    }

    private Point Fraction(Point p)
    {
        double w = _picture.Overlay.Width, h = _picture.Overlay.Height;
        if (double.IsNaN(w) || w <= 0 || h <= 0) return new Point(0, 0);
        return new Point(Math.Clamp(p.X / w, 0, 1), Math.Clamp(p.Y / h, 0, 1));
    }

    private bool _decoding;
    private async void OnFrame(byte[] jpeg, double fps)
    {
        if (!_visible || !_live || _decoding || _state.Str("source") != "liveView") return;
        _decoding = true;
        var image = await U.BitmapFromBytes(jpeg);
        _decoding = false;
        if (image == null) return;
        _picture.Image.Source = image;
        _placeholderPanel.Visibility = Visibility.Collapsed;
        if (image.PixelWidth != _frameW || image.PixelHeight != _frameH)
        {
            _frameW = image.PixelWidth;
            _frameH = image.PixelHeight;
            _picture.SetAspect((double)_frameW / Math.Max(1, _frameH));
        }
    }

    private void DrawOverlay()
    {
        var c = _picture.Overlay;
        c.Children.Clear();
        double w = c.Width, h = c.Height;
        if (double.IsNaN(w) || w <= 0 || _state is not JsonElement s) return;
        var box = s.Arr("box").Select(v => v.GetDouble()).ToArray();
        bool drawing = _dragStart != null && _dragNow != null;
        double bx, by, bw, bh;
        if (drawing)
        {
            Point a = _dragStart!.Value, b = _dragNow!.Value;
            bx = Math.Min(a.X, b.X); by = Math.Min(a.Y, b.Y); bw = Math.Abs(a.X - b.X); bh = Math.Abs(a.Y - b.Y);
        }
        else if (box.Length == 4) { bx = box[0]; by = box[1]; bw = box[2]; bh = box[3]; }
        else return;
        var rect = new Rectangle { Width = bw * w, Height = bh * h, Stroke = new SolidColorBrush(Microsoft.UI.Colors.Yellow), StrokeThickness = 1.5 };
        if (drawing) rect.StrokeDashArray = new DoubleCollection { 5, 4 };
        Canvas.SetLeft(rect, bx * w);
        Canvas.SetTop(rect, by * h);
        c.Children.Add(rect);
        if (drawing || s.Get("measured") is not JsonElement m) return;
        double mw = m.Num("width") ?? 0, mh = m.Num("height") ?? 0;
        var mbox = m.Arr("box").Select(v => v.GetDouble()).ToArray();
        if (mw <= 0 || mh <= 0 || mbox.Length != 4) return;
        double scale = mbox[2] * w / mw;
        foreach (var star in m.Arr("stars"))
        {
            double fx = mbox[0] + ((star.Num("x") ?? 0) + 0.5) / mw * mbox[2];
            double fy = mbox[1] + ((star.Num("y") ?? 0) + 0.5) / mh * mbox[3];
            double r = Math.Max(4, (star.Num("hfr") ?? 1) * 2 * scale);
            var e = new Ellipse { Width = 2 * r, Height = 2 * r, Stroke = star.Bool("saturated") ? U.Orange : U.Green, StrokeThickness = 1 };
            Canvas.SetLeft(e, fx * w - r);
            Canvas.SetTop(e, fy * h - r);
            c.Children.Add(e);
        }
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _tethered = s.Bool("isTethered");
            _live = s.Bool("liveViewActive");
            var busy = (_state.Str("phase") ?? "idle") != "idle";
            _stopLive.Show(_tethered && _live);
            _startLive.Show(_tethered && !_live);
            _startLive.IsEnabled = !busy;
        }
        else if (part == "starFocus")
        {
            _state = s;
            var phase = s.Str("phase") ?? "idle";
            var busy = phase != "idle";
            _source.SelectedIndex = s.Str("source") == "testShots" ? 1 : 0;
            _source.IsEnabled = !busy;
            _position.Text = $"Position {s.Int("position")}";
            foreach (var b in _focusButtons) b.IsEnabled = !busy;
            var readings = s.Arr("readings").ToList();
            if (readings.Count > 0)
            {
                var last = readings[^1];
                _hfr.Text = $"{last.Num("hfr") ?? 0:0.00}";
                _hfrUnit.Text = "pixels, half-flux radius";
                var n = last.Int("stars") ?? 0;
                _stars.Text = $"{n} star{(n == 1 ? "" : "s")} measured";
            }
            else { _hfr.Text = "–"; _hfrUnit.Text = "Smaller is sharper."; _stars.Text = ""; }
            var best = s.Get("bestReading");
            _best.Show(best != null);
            if (best is JsonElement b2) _best.Text = $"Smallest so far: {b2.Num("hfr") ?? 0:0.00}, at position {b2.Int("position")}";
            _message.Show(s.Str("message") != null);
            _message.Text = s.Str("message") ?? "";
            _resweep.Show(s.Bool("offerResweep") && !busy);
            _resweep.IsEnabled = _tethered;
            _take.Show(phase != "shooting");
            _take.IsEnabled = _tethered && !busy;
            _stopShots.Show(phase == "shooting");
            _shooting.Show(phase == "shooting");
            _repeat.SetQuietly(s.Bool("repeatShots"));
            _shots.Value = s.Num("sweepShots") ?? 9;
            _step.Value = s.Num("stepSize") ?? 2;
            _settle.Value = s.Num("settle") ?? 1;
            _find.Show(phase != "sweeping");
            _find.IsEnabled = _tethered && !busy;
            _stopSweep.Show(phase == "sweeping");
            _sweepProgress.Show(phase == "sweeping");
            _sweepProgress.Text = $"Shot {s.Int("sweepShot")} of {s.Int("sweepOf")}";
            var boxPath = s.Str("shotBoxPath");
            if (boxPath != _boxPath) { _boxPath = boxPath; _boxImage.Source = U.Bitmap(boxPath); }
            _boxImage.Show(boxPath != null);
            UpdatePicture(s, busy);
            UpdateChart();
            DrawOverlay();
        }
        _updating = false;
    }

    private void UpdatePicture(JsonElement s, bool busy)
    {
        var useLive = s.Str("source") == "liveView" && _live;
        var preview = s.Str("shotPreviewPath");
        if (!useLive)
        {
            if (preview != _previewPath)
            {
                _previewPath = preview;
                var bitmap = U.Bitmap(preview);
                _picture.Image.Source = bitmap;
                if (bitmap != null)
                    bitmap.ImageOpened += (_, _) => _picture.SetAspect((double)bitmap.PixelWidth / Math.Max(1, bitmap.PixelHeight));
            }
            if (preview == null) _picture.Image.Source = null;
        }
        else if (_picture.Image.Source != null && _previewPath != null && preview == _previewPath && !_framesShown)
        {
            _picture.Image.Source = null;
        }
        var hasImage = _picture.Image.Source != null;
        _placeholderPanel.Show(!hasImage || (!useLive && preview == null));
        var measuring = s.Bool("measuring");
        _placeholderRing.Show(measuring || busy);
        _placeholder.Text = measuring || busy ? (busy ? "Waiting for the test shot…" : "Measuring…")
            : s.Str("source") == "liveView"
                ? (_tethered ? "Start live view, point at a bright star and draw a box around it." : "Put the camera in Pentax control mode to use live view.")
                : (_tethered ? "Take a test shot. Its stars are measured at full resolution." : "Put the camera in Pentax control mode to take test shots.");
    }

    private bool _framesShown => _live && _state.Str("source") == "liveView";

    private void UpdateChart()
    {
        if (_state is not JsonElement s) return;
        var byPosition = _graphBy.SelectedIndex == 1;
        var readings = s.Arr("readings").TakeLast(200).ToList();
        var points = readings.Select(r => (x: byPosition ? r.Num("position") ?? 0 : r.Num("id") ?? 0, y: r.Num("hfr") ?? 0)).ToList();
        _chart.XLabel = byPosition ? "Focus position" : "Reading";
        _chart.MarkX = byPosition ? s.Get("best").Num("position") : null;
        _chart.Set(new List<LineChart.Series> { new() { Name = "Star size", Points = points, Line = !byPosition } });
    }
}
