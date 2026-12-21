// AF Fine-Tune Helper, as the Mac's Tools/AFFineTune/AFFineTuneTool.swift.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class FineTunePage : ToolPage
{
    private const double PatchFraction = 0.1;
    private readonly ScrollViewer _view;
    private readonly CameraHeader _header = new();
    private readonly ProblemBanner _problem = new();
    private readonly NeedsControlMode _needs = new("AF Fine-Tune Helper") { Height = 230 };
    private readonly ComboBox _preset = new() { Width = 260, Header = "Values" };
    private readonly NumberBox _perValue = new() { Minimum = 1, Maximum = 5, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, Width = 110, Header = "Shots each" };
    private readonly CheckBox _defocus;
    private readonly Button _start;
    private readonly Grid _step = new();
    private readonly TextBlock _message = U.Text("");
    private readonly Button _discard = U.Button("Discard Stuck Photo", () => SessionInfo.Send("discardStuckPhoto"),
        tip: "Lets the camera drop the photo it couldn't send, so it can take the next one. The photo stays on the memory card.");
    private readonly StackPanel _results = U.V(18);
    private readonly LineChart _chart = new(220) { XLabel = "AF Fine Adjustment", YLabel = "Sharpness, % of the best shot", MaxWidth = 760, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly StackPanel _measuring = U.H(6);
    private readonly FittedPicture _shot = new() { MaxWidth = 760, MaxHeight = 460, Height = 400, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly TextBlock _noShot = U.Text("The latest shot shows here once it arrives.", secondary: true);
    private readonly TextBlock _shotNote = U.Caption("The latest shot. Click to measure a different spot; every shot is measured again there. Put the square on detail at the focus point.");
    private JsonElement? _state;
    private bool _tethered, _updating;
    private string? _previewPath;
    private string _stepKey = "";
    private List<string> _presets = new();

    public override string[] Parts => new[] { "fineTune" };

    public FineTunePage()
    {
        _message.Foreground = U.Orange;
        _preset.SelectionChanged += (_, _) => { if (!_updating && _preset.SelectedIndex >= 0 && _preset.SelectedIndex < _presets.Count) Send("fineTune", "setPreset", new { value = _presets[_preset.SelectedIndex] }); };
        _perValue.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_perValue.Value)) Send("fineTune", "setShotsPerValue", new { value = (int)_perValue.Value }); };
        _defocus = U.Check("Turn focus away first", true, v => Send("fineTune", "setDefocusFirst", new { value = v }),
            "Moves the focus a few steps away before each shot, so the camera focuses from scratch every time.");
        _start = U.Button("Start Series", () => Send("fineTune", "start"));
        var setup = U.V(8, U.Heading("Set up"),
            U.V(3, U.Callout("1. Put the camera on a tripod, facing a flat target with fine detail, such as a focus chart or printed text, at the distance you usually shoot."),
                U.Callout("2. Open the lens to its widest aperture, set AF-S with the centre focus point, and point it at the target."),
                U.Callout("3. In the camera's menu, find AF Fine Adjustment and choose whether it applies to all lenses or only this one."),
                U.Callout("The helper uses the viewfinder's autofocus, which is what fine adjustment changes, so it turns live view off for each shot.")),
            U.Spread(U.H(16, _preset, _perValue, _defocus), _start));
        _measuring.Children.Add(U.Spinner());
        _measuring.Children.Add(U.Caption("Measuring…"));
        var sharpness = U.V(8, U.H(8, U.Heading("Sharpness"), _measuring), _chart,
            U.Caption("Each dot is one shot, measured in the square shown on the photo below. The line joins each value's average. Shots of the same value can differ a little, which is why it takes more than one."));
        _shot.Clicked += (x, y) => Send("fineTune", "setMeasurePoint", new { x, y });
        _shot.Laid += DrawPatch;
        var measure = U.V(8, U.Heading("Where it measures"), _shot, _shotNote, _noShot);
        _results.Children.Add(sharpness);
        _results.Children.Add(measure);
        _view = U.Scroll(U.V(18, _header, _problem, _needs, setup, _step, _message, _discard, _results));
    }

    public override UIElement View => _view;

    private static string Label(int v) => U.Signed(v);

    private Border Panel(UIElement content) => new()
    {
        Child = content, Padding = new Thickness(12), CornerRadius = new CornerRadius(8),
        Background = new SolidColorBrush(Windows.UI.Color.FromArgb(20, 10, 132, 255)),
    };

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _needs.Update(s);
            _tethered = s.Bool("isTethered");
            _needs.Show(!_tethered);
            _discard.Show(s.Bool("stuckPhoto"));
            if (_state is JsonElement st) UpdateStep(st, true);
        }
        else if (part == "fineTune")
        {
            _state = s;
            var presets = s.Arr("presets").Select(p => p.GetString() ?? "").ToList();
            if (!presets.SequenceEqual(_presets))
            {
                _presets = presets;
                _preset.ItemsSource = s.Arr("presetTitles").Select(p => p.GetString()).ToList();
            }
            _preset.SelectedIndex = _presets.IndexOf(s.Str("preset") ?? "wide");
            _perValue.Value = s.Num("shotsPerValue") ?? 3;
            _defocus.SetQuietly(s.Bool("defocusFirst"));
            var phase = s.Str("phase") ?? "idle";
            _start.Content = phase == "idle" ? "Start Series" : "New Series";
            _start.IsEnabled = phase != "shooting";
            _message.Show(s.Str("message") != null);
            _message.Text = s.Str("message") ?? "";
            UpdateStep(s, false);
            var shots = s.Arr("shots").ToList();
            _results.Show(shots.Count > 0);
            _measuring.Show((s.Int("measuring") ?? 0) > 0);
            UpdateChart(s, shots);
            var path = s.Str("previewPath");
            if (path != _previewPath)
            {
                _previewPath = path;
                var bitmap = U.Bitmap(path);
                _shot.Image.Source = bitmap;
                if (bitmap != null) bitmap.ImageOpened += (_, _) => { _shot.SetAspect((double)bitmap.PixelWidth / Math.Max(1, bitmap.PixelHeight)); DrawPatch(); };
            }
            _shot.Show(path != null);
            _shotNote.Show(path != null);
            _noShot.Show(path == null);
            DrawPatch();
        }
        _updating = false;
    }

    private void UpdateStep(JsonElement s, bool force)
    {
        var phase = s.Str("phase") ?? "idle";
        var value = s.Int("phaseValue") ?? 0;
        var values = s.Arr("values").Select(v => v.GetInt32()).ToList();
        var perValue = s.Int("shotsPerValue") ?? 3;
        var shots = s.Arr("shots").ToList();
        var key = $"{phase}|{value}|{string.Join(",", values)}|{perValue}|{shots.Count}|{s.Int("bestValue")}|{s.Num("bestPeak")}|{_tethered}";
        if (!force && key == _stepKey) return;
        _stepKey = key;
        _step.Children.Clear();
        switch (phase)
        {
            case "ready":
            {
                var index = values.IndexOf(value) + 1;
                var progress = U.Caption($"Value {index} of {values.Count}: {string.Join("  ", values.Select(Label))}");
                var title = U.Text($"Set AF Fine Adjustment to {Label(value)} on the camera, then press Shoot.", 17, bold: true);
                var shoot = U.IconButton("\uE722", () => Send("fineTune", "shoot"), label: $"Shoot {perValue} at {Label(value)}");
                shoot.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
                shoot.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = Windows.System.VirtualKey.Enter, Modifiers = Windows.System.VirtualKeyModifiers.Control });
                shoot.IsEnabled = _tethered;
                var finish = new HyperlinkButton { Content = "Finish Now", Opacity = shots.Count == 0 ? 0 : 1 };
                finish.Click += (_, _) => Send("fineTune", "finishNow");
                _step.Children.Add(Panel(U.V(8, progress, title, U.Spread(shoot, finish))));
                break;
            }
            case "shooting":
            {
                var count = shots.Count(x => x.Int("value") == value);
                _step.Children.Add(Panel(U.Spread(U.H(10, U.Spinner(), U.Text($"Shooting at {Label(value)}: shot {Math.Min(perValue, count + 1)} of {perValue}")),
                    U.Button("Stop", () => Send("fineTune", "stop")))));
                break;
            }
            case "finished":
            {
                if (s.Int("bestValue") is int best)
                {
                    var peak = s.Num("bestPeak") ?? best;
                    var text = $"Set AF Fine Adjustment to {Label(best)} on the camera to keep it.";
                    if (Math.Abs(peak - best) >= 0.25) text += $" The curve peaks near {peak:+0.0;-0.0;0.0}, so a refined series one step apart can settle it.";
                    if (s.Bool("bestIsAtEdge")) text += " The sharpest value is at the end of this series, so the best one may lie further out. Refine around it to check.";
                    _step.Children.Add(Panel(U.V(8, U.Text($"Sharpest at {Label(best)}", 17, bold: true), U.Text(text, secondary: true),
                        U.H(8, U.Button($"Refine Around {Label(best)}", () => Send("fineTune", "refine"), accent: true), U.Button("New Series", () => Send("fineTune", "start"))))));
                }
                else _step.Children.Add(Panel(U.Text("No shot could be measured. Check the photos and try again.")));
                break;
            }
        }
    }

    private void UpdateChart(JsonElement s, List<JsonElement> shots)
    {
        var top = Math.Max(s.Num("topScore") ?? 0, 0.000001);
        var dots = shots.Where(x => x.Num("score") != null).Select(x => (x: (double)(x.Int("value") ?? 0), y: (x.Num("score") ?? 0) / top * 100)).ToList();
        var averages = s.Arr("valueRows").Where(r => r.Num("mean") != null).Select(r => (x: (double)(r.Int("value") ?? 0), y: (r.Num("mean") ?? 0) / top * 100)).ToList();
        var values = s.Arr("values").Select(v => (double)v.GetInt32()).ToList();
        var frame = new List<(double x, double y)>();
        if (values.Count > 0) { frame.Add((values.Min() - 1, 0)); frame.Add((values.Max() + 1, 105)); }
        _chart.MarkX = s.Str("phase") == "finished" ? s.Num("bestPeak") : null;
        _chart.XFormat = v => v.ToString("+0;-0;0");
        _chart.YFormat = v => v.ToString("0");
        _chart.YFromZero = true;
        _chart.Set(new List<LineChart.Series>
        {
            new() { Name = "frame", Points = frame, Dots = false, Line = false },
            new() { Name = "Average", Points = averages, Brush = U.Accent, Dots = false },
            new() { Name = "Shots", Points = dots, Brush = U.Secondary, Line = false },
        });
    }

    private void DrawPatch()
    {
        var c = _shot.Overlay;
        c.Children.Clear();
        double w = c.Width, h = c.Height;
        if (double.IsNaN(w) || w <= 0 || _state is not JsonElement s) return;
        double px = s.Num("measureX") ?? 0.5, py = s.Num("measureY") ?? 0.5;
        // As PhotoPixels.patch: a square a tenth of the longer edge.
        var side = Math.Max(w, h) * PatchFraction;
        double fw = Math.Min(1, side / w), fh = Math.Min(1, side / h);
        double x = Math.Min(Math.Max(0, px - fw / 2), 1 - fw), y = Math.Min(Math.Max(0, py - fh / 2), 1 - fh);
        var rect = new Rectangle { Width = fw * w, Height = fh * h, Stroke = U.Green, StrokeThickness = 2 };
        Canvas.SetLeft(rect, x * w);
        Canvas.SetTop(rect, y * h);
        c.Children.Add(rect);
    }
}
