// Lens Test, as the Mac's Tools/LensTest/LensTestTool.swift: shoots a printed
// slanted-edge chart at each aperture and measures sharpness and falloff.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class LensTestPage : ToolPage
{
    private readonly ScrollViewer _view;
    private readonly CameraHeader _header = new();
    private readonly ProblemBanner _problem = new();
    private readonly TextBlock _notTethered = U.Callout("With the camera in Pentax control mode, the tool sets each aperture and shoots. Without it, drop your own shots below.");
    private readonly TextBlock _noAperture = U.Callout("The camera doesn't offer aperture changes now. Set the lens to its A position, or use a lens with electronic aperture control. You can still drop shots below.");
    private readonly StackPanel _series = U.V(8);
    private readonly VariableSizedWrapGrid _apertures = new() { Orientation = Orientation.Horizontal, ItemWidth = 68, ItemHeight = 34, MaxWidth = 640, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly ComboBox _focus = new() { Header = "Autofocus", ItemsSource = new[] { "First shot", "Every shot", "Off" }, MinWidth = 140 };
    private readonly Button _suggest;
    private readonly Button _start;
    private readonly Button _stop;
    private readonly StackPanel _progress = U.H(8);
    private readonly TextBlock _progressText = U.Text("", secondary: true);
    private readonly TextBlock _seriesNote = U.Caption();
    private readonly ProgressRing _measuringRing = U.Spinner();
    private readonly TextBlock _dropText = U.Text("Drop chart shots here (PEF, DNG or JPEG) to measure them.", secondary: true);
    private readonly TextBlock _message = U.Callout();
    private readonly StackPanel _results = U.V(12);
    private readonly RadioButtons _showing = new() { MaxColumns = 2, ItemsSource = new[] { "Sharpness", "Light falloff" }, SelectedIndex = 0 };
    private readonly Button _showShots;
    private readonly Grid _table = new() { ColumnSpacing = 18, RowSpacing = 4 };
    private readonly LineChart _chart = new(240) { MaxWidth = 700, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly StackPanel _legend = U.H(14);
    private readonly FittedPicture _map = new() { MaxWidth = 700, MaxHeight = 470, Height = 420, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly TextBlock _explain = U.Caption();
    private static readonly string[] FocusValues = { "firstShot", "everyShot", "off" };
    private static readonly (string key, string title, Brush brush)[] Rings =
    {
        ("centre", "Centre", U.Blue), ("middle", "Middle", U.Green), ("corner", "Corners", U.Orange),
    };
    private JsonElement? _state;
    private bool _tethered, _updating, _suggested;
    private string? _previewPath, _folder;
    private string _apertureKey = "";

    public override string[] Parts => new[] { "lensTest" };

    public LensTestPage()
    {
        _message.Foreground = U.Orange;
        var intro = U.V(6,
            U.Callout("Print the chart, mount it flat, and fill the frame with it, square to the camera on a tripod, at ISO 100 to 400. For light falloff, light the chart evenly, or shoot an evenly lit white wall. The numbers compare your own lenses and apertures under the same setup; they aren't lab figures."),
            U.H(0, U.Button("Save Chart PDF…", SaveChart)));
        _suggest = U.Button("Wide Open and Full Stops", () => Send("lensTest", "suggest"));
        _suggest.FontSize = 12;
        ToolTipService.SetToolTip(_focus, "First shot: focus once wide open and keep it. Every shot: refocus at each aperture.");
        _focus.SelectionChanged += (_, _) =>
        {
            if (!_updating && _focus.SelectedIndex >= 0) Send("lensTest", "setFocus", new { value = FocusValues[_focus.SelectedIndex] });
        };
        _start = U.Button("Start Series", () => Send("lensTest", "start"), accent: true);
        _start.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = Windows.System.VirtualKey.Enter, Modifiers = Windows.System.VirtualKeyModifiers.Control });
        _stop = U.Button("Stop After This Shot", () => Send("lensTest", "stop"));
        _progress.Children.Add(U.Spinner());
        _progress.Children.Add(_progressText);
        _series.Children.Add(_apertures);
        var focusRow = U.H(12, _suggest, _focus);
        focusRow.VerticalAlignment = VerticalAlignment.Bottom;
        _series.Children.Add(focusRow);
        _series.Children.Add(U.H(10, _start, _stop, _progress));
        _series.Children.Add(_seriesNote);
        var seriesSection = U.V(8, U.Heading("Shoot each aperture"), _notTethered, _noAperture, _series);

        _measuringRing.Visibility = Visibility.Collapsed;
        var dropRow = U.Spread(U.H(8, _measuringRing, _dropText), U.Button("Choose…", Choose));
        var files = U.V(8, Common.DropArea(dropRow, Shell.PhotoTypes, p => Send("lensTest", "measure", new { paths = p })), _message);

        _showing.SelectionChanged += (_, _) => { if (_state is JsonElement s) ShowResults(s); };
        _showShots = U.Button("Show Shots", () => Shell.Reveal(_folder));
        var resultHeader = U.Spread(U.H(12, U.Heading("Results"), _showing),
            U.H(8, _showShots, U.Button("Save CSV…", SaveCsv), U.Button("Clear", () => Send("lensTest", "clear"))));
        foreach (var r in Rings) _legend.Children.Add(U.H(6, U.Dot(r.brush, 9), U.Caption(r.title)));
        _map.Laid += DrawZones;
        _results.Children.Add(resultHeader);
        _results.Children.Add(_table);
        _results.Children.Add(U.V(4, _chart, _legend));
        _results.Children.Add(_map);
        _results.Children.Add(_explain);
        _results.Visibility = Visibility.Collapsed;

        _view = U.Scroll(U.V(18, _header, _problem, intro, seriesSection, files, _results));
    }

    public override UIElement View => _view;

    private bool Sharpness => _showing.SelectedIndex != 1;

    private async void SaveChart()
    {
        var path = await Shell.SaveFile("Lens Test Chart.pdf", "PDF", ".pdf");
        if (path != null) Send("lensTest", "saveChart", new { path });
    }

    private async void SaveCsv()
    {
        var path = await Shell.SaveFile("Lens Test.csv", "CSV", ".csv");
        if (path != null) Send("lensTest", "exportCSV", new { path });
    }

    private async void Choose()
    {
        var paths = await Shell.PickFiles(Shell.PhotoTypes, true);
        if (paths.Count > 0) Send("lensTest", "measure", new { paths });
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _tethered = s.Bool("isTethered");
            if (_state is JsonElement st) UpdateSeries(st);
        }
        else if (part == "lensTest")
        {
            _state = s;
            UpdateSeries(s);
            var name = s.Str("measuringName");
            _measuringRing.Show(name != null);
            if (name != null)
            {
                var waiting = s.Int("waitingToMeasure") ?? 0;
                _dropText.Text = waiting > 0 ? $"Measuring {name}… {waiting} more waiting." : $"Measuring {name}…";
            }
            else _dropText.Text = "Drop chart shots here (PEF, DNG or JPEG) to measure them.";
            _message.Text = s.Str("message") ?? "";
            _message.Show(s.Str("message") != null);
            _folder = s.Str("folder");
            _showShots.Show(_folder != null);
            var path = s.Str("previewPath");
            if (path != _previewPath)
            {
                _previewPath = path;
                var bitmap = U.Bitmap(path);
                _map.Image.Source = bitmap;
                if (bitmap != null) bitmap.ImageOpened += (_, _) => { _map.SetAspect((double)bitmap.PixelWidth / Math.Max(1, bitmap.PixelHeight)); DrawZones(); };
                else _map.SetAspect(1.5);
            }
            ShowResults(s);
        }
        _updating = false;
    }

    private void UpdateSeries(JsonElement s)
    {
        var apertures = s.Arr("apertures").ToList();
        var changeable = apertures.Count > 1;
        _notTethered.Show(!_tethered);
        _noAperture.Show(_tethered && !changeable);
        _series.Show(_tethered && changeable);
        // As the Mac view's onAppear: pick wide open and full stops when nothing is chosen.
        if (_tethered && changeable && !_suggested && !apertures.Any(a => a.Bool("selected")))
        {
            _suggested = true;
            Send("lensTest", "suggest");
        }
        var shooting = s.Str("phase") == "shooting";
        var key = string.Join(",", apertures.Select(a => $"{a.Long("value")}:{a.Str("label")}:{a.Bool("selected")}")) + shooting;
        if (key != _apertureKey)
        {
            _apertureKey = key;
            _apertures.Children.Clear();
            foreach (var a in apertures)
            {
                var value = a.Long("value") ?? 0;
                var toggle = new ToggleButton { Content = a.Str("label") ?? "", IsChecked = a.Bool("selected"), FontSize = 12, Padding = new Thickness(8, 3, 8, 4), IsEnabled = !shooting };
                toggle.Click += (_, _) => Send("lensTest", "toggleAperture", new { value });
                _apertures.Children.Add(toggle);
            }
        }
        var focus = Array.IndexOf(FocusValues, s.Str("focus") ?? "firstShot");
        if (_focus.SelectedIndex != focus) _focus.SelectedIndex = focus;
        _focus.IsEnabled = !shooting;
        _suggest.IsEnabled = !shooting;
        _start.Show(!shooting);
        _start.IsEnabled = apertures.Any(a => a.Bool("selected"));
        _stop.Show(shooting);
        _progress.Show(shooting);
        if (shooting) _progressText.Text = $"Shot {s.Int("shot")} of {s.Int("of")} at {s.Str("aperture")}…";
        var note = "The shots are saved in Lens Tests in the save folder, and the aperture goes back to where it was at the end. Turn Pixel Shift off on the camera first.";
        if (s.Bool("manualExposure"))
            note += " The camera is in M, so the shutter speed follows each aperture to keep the exposure the same, and goes back at the end too.";
        _seriesNote.Text = note;
    }

    private string Value(JsonElement r, string ring)
    {
        if (Sharpness) return r.Num(ring) is double v ? v.ToString("0") : "–";
        if (ring == "centre") return "0.0 EV";
        var f = r.Num(ring == "middle" ? "middleFalloff" : "cornerFalloff");
        return f is double e ? e.ToString("+0.0;-0.0;+0.0") + " EV" : "–";
    }

    private double? Point(JsonElement r, string ring)
    {
        if (Sharpness) return r.Num(ring);
        if (ring == "centre") return 0;
        return r.Num(ring == "middle" ? "middleFalloff" : "cornerFalloff");
    }

    private void ShowResults(JsonElement s)
    {
        var results = s.Arr("results").ToList();
        _results.Show(results.Count > 0);
        if (results.Count == 0) return;

        // Table
        _table.Children.Clear();
        _table.RowDefinitions.Clear();
        _table.ColumnDefinitions.Clear();
        for (var c = 0; c < 6; c++)
            _table.ColumnDefinitions.Add(new ColumnDefinition { Width = c == 5 ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
        void Cell(UIElement e, int row, int col) { Grid.SetRow((FrameworkElement)e, row); Grid.SetColumn((FrameworkElement)e, col); _table.Children.Add(e); }
        _table.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var heads = new[] { "Shot", "Centre", "Middle", "Corners", "Lens", "Note" };
        for (var c = 0; c < heads.Length; c++) Cell(U.Text(heads[c], 13, secondary: true), 0, c);
        var row = 1;
        foreach (var r in results)
        {
            _table.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var id = r.Str("id");
            var link = new HyperlinkButton { Content = r.Str("label") ?? "", Padding = new Thickness(0), FontSize = 13 };
            ToolTipService.SetToolTip(link, r.Str("name"));
            link.Click += (_, _) => Send("lensTest", "show", new { id });
            Cell(link, row, 0);
            Cell(Num(Value(r, "centre")), row, 1);
            Cell(Num(Value(r, "middle")), row, 2);
            Cell(Num(Value(r, "corner")), row, 3);
            var lensParts = new List<string>();
            if (r.Str("lens") is string lens) lensParts.Add(lens);
            if (r.Num("focalLength") is double fl) lensParts.Add($"{fl:0} mm");
            var lensText = U.Text(string.Join(", ", lensParts), 13, secondary: true, wrap: false);
            lensText.TextTrimming = TextTrimming.CharacterEllipsis;
            lensText.MaxWidth = 220;
            Cell(lensText, row, 4);
            var note = U.Text(r.Str("note") ?? "", 13);
            note.Foreground = U.Orange;
            note.MaxLines = 2;
            if (r.Str("note") is string n) ToolTipService.SetToolTip(note, n);
            Cell(note, row, 5);
            row++;
        }

        // Chart: one point per shot along x, labelled by the shot.
        var labels = new List<string>();
        var seen = new Dictionary<string, int>();
        foreach (var r in results)
        {
            var name = r.Str("label") ?? "";
            seen[name] = seen.GetValueOrDefault(name) + 1;
            labels.Add(seen[name] > 1 ? $"{name} ({seen[name]})" : name);
        }
        var series = new List<LineChart.Series>();
        foreach (var ring in Rings)
        {
            var pts = new List<(double x, double y)>();
            for (var i = 0; i < results.Count; i++)
                if (Point(results[i], ring.key) is double v) pts.Add((i, v));
            series.Add(new LineChart.Series { Name = ring.title, Brush = ring.brush, Points = pts });
        }
        _chart.XFormat = v => { var i = (int)Math.Round(v); return i >= 0 && i < labels.Count ? labels[i] : ""; };
        _chart.YFormat = v => Sharpness ? v.ToString("0") : v.ToString("+0.0;-0.0;0.0");
        _chart.YLabel = Sharpness ? "lp/ph" : "EV";
        _chart.YFromZero = false;
        _chart.Set(series);

        _map.Show(s.Str("shownID") != null);
        DrawZones();
        _explain.Text = Sharpness
            ? "Sharpness is MTF50 in line pairs per picture height (lp/ph): higher is sharper. Each place averages an edge running up and down and one running across. RAW files are read with sharpening and noise reduction off."
            : "Light falloff is how many stops darker the middle and the corners are than the centre. It's read from the white paper, so it only means something when the chart is lit evenly. LibRaw doesn't apply lens corrections, so RAW files show the lens's own falloff.";
    }

    private static TextBlock Num(string text)
    {
        var t = U.Text(text, 13, wrap: false);
        Microsoft.UI.Xaml.Documents.Typography.SetNumeralAlignment(t, Microsoft.UI.Xaml.FontNumeralAlignment.Tabular);
        return t;
    }

    private void DrawZones()
    {
        var c = _map.Overlay;
        c.Children.Clear();
        double w = c.Width, h = c.Height;
        if (double.IsNaN(w) || w <= 0 || _state is not JsonElement s) return;
        var id = s.Str("shownID");
        var shown = s.Arr("results").FirstOrDefault(r => r.Str("id") == id);
        if (shown.ValueKind != JsonValueKind.Object) return;
        var zones = shown.Arr("zones").ToList();
        var centre = zones.FirstOrDefault(z => z.Str("zone") == "centre");
        double? centreBrightness = centre.ValueKind == JsonValueKind.Object ? centre.Num("brightness") : null;
        foreach (var z in zones)
        {
            var rect = z.Arr("rect").Select(v => v.GetDouble()).ToArray();
            if (rect.Length < 4) continue;
            var sharp = z.Num("sharpness");
            var box = new Rectangle { Width = rect[2] * w, Height = rect[3] * h, Stroke = sharp == null ? U.Red : U.Yellow, StrokeThickness = 1.5 };
            Canvas.SetLeft(box, rect[0] * w);
            Canvas.SetTop(box, rect[1] * h);
            c.Children.Add(box);
            string text;
            if (Sharpness) text = sharp is double v ? v.ToString("0") : "–";
            else text = Falloff(centreBrightness, z.Num("brightness")) is double e ? e.ToString("+0.0;-0.0;+0.0") : "–";
            var label = new Border
            {
                Background = new SolidColorBrush(Windows.UI.Color.FromArgb(153, 0, 0, 0)), Padding = new Thickness(3, 1, 3, 1),
                Child = new TextBlock { Text = text, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) },
            };
            label.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
            Canvas.SetLeft(label, (rect[0] + rect[2] / 2) * w - label.DesiredSize.Width / 2);
            Canvas.SetTop(label, (rect[1] + rect[3] / 2) * h - label.DesiredSize.Height / 2);
            c.Children.Add(label);
        }
        ToolTipService.SetToolTip(_map, $"{shown.Str("name")}: each box is where it measured. Red means no clean edge was found there, most often because the shot is too dark or the chart doesn't fill that place.");
    }

    /// As LensZone.falloff: stops darker than the centre.
    private static double? Falloff(double? centre, double? value)
    {
        if (centre is not double c || value is not double v || c <= 0 || v <= 0) return null;
        return Math.Log2(v / c);
    }
}
