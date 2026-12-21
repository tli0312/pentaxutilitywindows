// Sensor Dust Check, as the Mac's Tools/DustCheck/DustCheckTool.swift.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class DustCheckPage : ToolPage
{
    private static readonly SolidColorBrush Teal = U.Rgb(48, 176, 199);
    private readonly ScrollViewer _view;
    private readonly CameraHeader _header = new();
    private readonly ProblemBanner _problem = new();
    private readonly StackPanel _tethered = U.V(6);
    private readonly TextBlock _notTethered = U.Text("", secondary: true);
    private readonly ControlsRow _controls = new(k => k is "aperture" or "exposureComp" or "iso", 100);
    private readonly StackPanel _waiting = U.H(8);
    private readonly Button _take;
    private readonly RadioButtons _sensitivity = new() { MaxColumns = 3, ItemsSource = new[] { "Low", "Medium", "High" } };
    private readonly TextBlock _dropText = U.Text("", secondary: true);
    private readonly ProgressRing _measuring = U.Spinner();
    private readonly TextBlock _message = U.Text("");
    private readonly StackPanel _result = U.V(10);
    private readonly StackPanel _history = U.V(4);
    private bool _showEnhanced, _fromFront;
    private bool _updating;
    private string _resultKey = "", _historyKey = "";
    private JsonElement? _last;

    public override string[] Parts => new[] { "dustCheck" };

    public DustCheckPage()
    {
        _message.Foreground = U.Orange;
        _take = U.IconButton("\uE722", () => Send("dustCheck", "takeTestShot"), label: "Take Test Shot");
        _take.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = Windows.System.VirtualKey.Enter, Modifiers = Windows.System.VirtualKeyModifiers.Control });
        _waiting.Children.Add(U.Spinner());
        _waiting.Children.Add(U.Text("Waiting for the camera…", secondary: true));
        _waiting.Children.Add(U.Button("Cancel", () => Send("dustCheck", "cancel")));
        _tethered.Children.Add(U.Spread(_controls, U.H(8, _waiting, _take)));
        _tethered.Children.Add(U.Caption("The test shot stays out of your save folder and is deleted when you take the next one. It's taken without autofocus."));
        var shot = U.V(8, U.Heading("Take a test shot"),
            U.V(3, U.Callout("1. Set the aperture to f/16, or f/22 to see more. A lens at 50 mm or longer shows dust most clearly."),
                U.Callout("2. Switch the lens to manual focus and turn it so the subject is a blur: closest distance for a sky, infinity for a nearby wall."),
                U.Callout("3. Fill the frame with a clear sky or a plain white wall, holding the camera level."),
                U.Callout("4. Add about +1 EV so the frame is bright but not white. Shoot RAW or RAW+JPEG.")),
            _tethered, _notTethered);
        _sensitivity.SelectionChanged += (_, _) => { if (!_updating && _sensitivity.SelectedIndex >= 0) Send("dustCheck", "setSensitivity", new { value = _sensitivity.SelectedIndex }); };
        var file = U.V(8,
            U.Spread(U.Heading("Or read a test shot"), U.H(10, _sensitivity, U.Button("Choose…", Choose))),
            Common.DropArea(U.H(8, _measuring, _dropText), Shell.PhotoTypes, p => Send("dustCheck", "measure", new { path = p[0] })),
            _message);
        var history = U.V(6,
            U.Spread(U.Heading("History"), new HyperlinkButton
            {
                Content = "Show in File Explorer",
                Command = new RelayCommand(() =>
                {
                    var folder = CoreHub.Shared.State("dustCheck").Str("historyFolder");
                    if (folder != null) { Directory.CreateDirectory(folder); Shell.Reveal(folder); }
                }),
            }),
            _history);
        _view = U.Scroll(U.V(18, _header, _problem,
            U.Callout("Dust on the sensor casts small soft shadows that show in sky and plain backgrounds, more so at small apertures. A check after a day of lens changes tells you whether the sensor needs cleaning, and the history shows which spots are new."),
            shot, file, _result, history,
            U.Caption("To clean: run Dust Removal in the camera's setup menu, which shakes the sensor, then check again. For spots that stay, use a blower with the camera facing down, then a sensor swab if needed. Turn on \"As seen looking into the camera\" to see where to aim.")));
    }

    public override UIElement View => _view;

    private async void Choose()
    {
        var files = await Shell.PickFiles(Shell.PhotoTypes, false);
        if (files.Count > 0) Send("dustCheck", "measure", new { path = files[0] });
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            var tethered = s.Bool("isTethered");
            _tethered.Show(tethered);
            _notTethered.Show(!tethered);
            _notTethered.Text = s.Get("camera") == null
                ? "Connect a camera in Pentax control mode to take a test shot from here, or read one you took yourself below."
                : "Taking a test shot from here needs Pentax control mode. You can still read one you took yourself below.";
            _controls.Update(s);
        }
        else if (part == "dustCheck")
        {
            _last = s;
            var phase = s.Str("phase");
            _waiting.Show(phase == "waiting");
            _take.Show(phase != "waiting");
            _take.IsEnabled = phase != "measuring";
            _sensitivity.SelectedIndex = s.Int("sensitivity") ?? 1;
            _measuring.Show(phase == "measuring");
            _dropText.Text = phase == "measuring" ? $"Measuring {s.Str("measuringName")}…" : "Drop a PEF, DNG or JPEG of a plain sky or wall here.";
            _message.Show(s.Str("message") != null);
            _message.Text = s.Str("message") ?? "";
            UpdateResult(s, false);
            var hKey = s.Get("history")?.GetRawText() ?? "";
            if (hKey != _historyKey)
            {
                _historyKey = hKey;
                Common.History(_history, s.Arr("history"), "Checks you run are kept here, on this PC, so you can see when new dust arrives.",
                    "dustCheck", r => r.Str("camera") ?? "",
                    r => (r.Str("summary") ?? "") + (r.Bool("measuredBeforeLinear") ? "  ·  before 0.9.5" : r.Bool("measuredBeforeLinearDepths") ? "  ·  before 0.9.7" : ""));
            }
        }
        _updating = false;
    }

    private static string Place(double x, double y, double width, double height)
    {
        int column = Math.Clamp((int)(x * 3 / Math.Max(1, width)), 0, 2);
        int row = Math.Clamp((int)(y * 3 / Math.Max(1, height)), 0, 2);
        var vertical = new[] { "top", "middle", "bottom" }[row];
        var horizontal = new[] { "left", "centre", "right" }[column];
        if (row == 1 && column == 1) return "centre";
        if (row == 1) return $"middle {horizontal}";
        if (column == 1) return $"{vertical} centre";
        return $"{vertical} {horizontal}";
    }

    private void UpdateResult(JsonElement s, bool force)
    {
        var latest = s.Get("latest");
        var key = (latest?.GetRawText() ?? "") + s.Get("comparison")?.GetRawText() + s.Bool("latestSaved")
            + string.Join("|", s.Arr("warnings").Select(w => w.GetString())) + _showEnhanced + _fromFront + (s.Str("enhancedPNG")?.Length ?? 0);
        if (!force && key == _resultKey) return;
        _resultKey = key;
        _result.Children.Clear();
        if (latest is not JsonElement l) return;
        var record = l.Get("record")!.Value;
        double width = record.Num("width") ?? 1, height = record.Num("height") ?? 1;
        _result.Children.Add(U.Heading("Result"));
        foreach (var w in s.Arr("warnings")) _result.Children.Add(Common.Warning(w.GetString() ?? ""));
        if (!s.Bool("latestSaved"))
            _result.Children.Add(U.Callout("This result wasn't kept in the history, so it won't be compared with later checks."));
        else
        {
            var (text, color) = record.Str("verdict") switch
            {
                "clean" => ("Looks clean: nothing here would show in a normal photo.", U.Green),
                "light" => ("A few spots: a blower before your next sky or plain-background shoot would help.", U.Orange),
                _ => ("Worth cleaning: spots this dark show in sky even at middle apertures.", U.Red),
            };
            _result.Children.Add(U.H(8, U.Dot(color, 10), U.Text(text, 13, bold: true)));
        }
        var aperture = record.Str("aperture");
        var takenAt = string.Join(", ", new[] { aperture, record.Str("exposure"), record.Int("iso") is int iso ? $"ISO {iso}" : null }.Where(x => x != null));
        var rows = new List<(string, UIElement)>
        {
            ("Dust spots", U.Text($"{record.Int("count")}{(record.Bool("truncated") ? "+" : "")}", 20, bold: true)),
            ("By darkness", U.V(2,
                U.Text($"{record.Int("dark")} dark (25 % and more): show in sky even at f/5.6 to f/8"),
                U.Text($"{record.Int("noticeable")} noticeable (15 to 25 %): show in sky from about f/11"),
                U.Text($"{record.Int("faint")} faint (under 15 %): show only in smooth sky at f/16 and smaller"))),
            U.Row("Photo", record.Str("photoName")),
            U.Row("Camera", record.Str("camera")),
            U.Row("Taken at", takenAt.Length == 0 ? "Not recorded" : takenAt),
            U.Row("Counted from", $"{l.Num("threshold") ?? 0:0.0} % darker ({l.Str("sensitivity")} sensitivity)"),
        };
        var comparison = s.Get("comparison");
        if (comparison is JsonElement c)
        {
            var newCount = c.Arr("new").Count();
            var newText = U.Text($"{newCount} new");
            if (newCount > 0) newText.Foreground = U.Red;
            var since = U.V(2, newText, U.Text($"{c.Arr("still").Count()} still there"), U.Text($"{c.Arr("gone").Count()} gone"));
            if (c.Str("previousAperture") is string before && aperture != null && before != aperture)
                since.Children.Add(U.Caption($"The last check was at {before} and this one at {aperture}, so faint spots may differ."));
            rows.Add(($"Since {Common.ShortWhen(c.Date("previousDate"))}", since));
        }
        var spots = l.Arr("spots").ToList();
        var darkest = U.V(2, U.Text("Darkest", 13, bold: true));
        if (spots.Count == 0) darkest.Children.Add(U.Text("None", secondary: true));
        foreach (var sp in spots.Take(10))
            darkest.Children.Add(U.Text($"{Place(sp.Num("x") ?? 0, sp.Num("y") ?? 0, width, height)}: {sp.Num("depth") ?? 0:0.0} %", 13, mono: true, select: true));
        darkest.Children.Add(U.Caption("Places are in the photo, not on the sensor."));
        var top = new Grid { ColumnSpacing = 24 };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.Children.Add(U.Facts(rows));
        Grid.SetColumn(darkest, 1);
        top.Children.Add(darkest);
        _result.Children.Add(top);
        if (comparison == null && s.Bool("earlierMeasuredDifferently"))
            _result.Children.Add(U.Callout("Earlier checks were measured differently, before 0.9.7, so their spot depths differ and this check isn't compared with them. Your next check will be."));

        var enhanced = s.Str("enhancedPNG");
        var raised = U.Check("Raised contrast", _showEnhanced, v => { _showEnhanced = v; if (_last is JsonElement x) UpdateResult(x, true); },
            "Shows the photo with the shading taken out and the contrast raised, so the dust stands out. Only for a photo just measured.");
        raised.IsEnabled = enhanced != null;
        var front = U.Check("As seen looking into the camera", _fromFront, v => { _fromFront = v; if (_last is JsonElement x) UpdateResult(x, true); },
            "The lens turns the picture upside down, so looking at the sensor from the front, a spot near the top of the photo sits near the bottom of the sensor. Left and right stay the same.");
        _result.Children.Add(U.H(16, raised, front));

        var map = new DustMap();
        var newSet = comparison?.Arr("new").Select(p => (p.Num("x"), p.Num("y"))).ToHashSet() ?? new();
        var marks = new List<DustMap.Mark>();
        if (comparison is JsonElement cg)
            foreach (var g in cg.Arr("gone")) marks.Add(new DustMap.Mark(g.Num("x") ?? 0, g.Num("y") ?? 0, g.Num("radius") ?? 0, U.Gray, true));
        foreach (var sp in spots)
        {
            Brush color = comparison != null
                ? (newSet.Contains((sp.Num("x"), sp.Num("y"))) ? U.Red : U.Orange)
                : (sp.Int("grade") switch { 2 => U.Red, 1 => U.Orange, _ => Teal });
            marks.Add(new DustMap.Mark(sp.Num("x") ?? 0, sp.Num("y") ?? 0, sp.Num("radius") ?? 0, color, false));
        }
        map.Set(width, height, marks, _showEnhanced ? enhanced : null, _fromFront);
        _result.Children.Add(map);
        _result.Children.Add(comparison != null
            ? Common.Legend((U.Red, "New since the last check"), (U.Orange, "Still there"), (U.Gray, "Gone"))
            : Common.Legend((U.Red, "Dark"), (U.Orange, "Noticeable"), (Teal, "Faint")));
    }
}

/// The frame drawn small with a ring round each dust spot, as the Mac's DustMap.
public sealed class DustMap : Grid
{
    public sealed record Mark(double X, double Y, double Radius, Brush Color, bool Gone);
    private readonly Canvas _canvas = new();
    private double _w = 3, _h = 2;
    private List<Mark> _marks = new();
    private string? _png;
    private bool _flip;

    public DustMap()
    {
        MaxWidth = 760;
        HorizontalAlignment = HorizontalAlignment.Left;
        Children.Add(new Border { CornerRadius = new CornerRadius(6), Child = _canvas });
        SizeChanged += (_, _) => Redraw();
    }

    public void Set(double width, double height, List<Mark> marks, string? png, bool flip)
    {
        _w = Math.Max(1, width);
        _h = Math.Max(1, height);
        _marks = marks;
        _png = png;
        _flip = flip;
        InvalidateMeasure();
        Redraw();
    }

    protected override Windows.Foundation.Size MeasureOverride(Windows.Foundation.Size available)
    {
        var w = Sizing.Width(available.Width, MaxWidth);
        var size = new Windows.Foundation.Size(w, w * _h / _w);
        base.MeasureOverride(size);
        return size;
    }

    private async void Redraw()
    {
        double w = ActualWidth;
        if (w <= 0) return;
        double h = w * _h / _w;
        _canvas.Width = w;
        _canvas.Height = h;
        _canvas.Children.Clear();
        _canvas.Background = U.Rgb(209, 209, 209);
        _canvas.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _canvas.RenderTransform = new ScaleTransform { ScaleY = _flip ? -1 : 1 };
        if (_png != null)
        {
            var bitmap = await U.BitmapFromBytes(Convert.FromBase64String(_png));
            if (bitmap != null)
            {
                var img = new Image { Source = bitmap, Width = w, Height = h, Stretch = Stretch.Fill };
                _canvas.Children.Insert(0, img);
            }
        }
        foreach (var m in _marks)
        {
            double cx = (m.X + 0.5) / _w * w, cy = (m.Y + 0.5) / _h * h;
            double r = Math.Max(4, m.Radius / _w * w + 3);
            var e = new Ellipse { Width = r * 2, Height = r * 2, Stroke = m.Color, StrokeThickness = m.Gone ? 1.5 : 2 };
            if (m.Gone) e.StrokeDashArray = new DoubleCollection { 3, 2 };
            Canvas.SetLeft(e, cx - r);
            Canvas.SetTop(e, cy - r);
            _canvas.Children.Add(e);
        }
    }
}
