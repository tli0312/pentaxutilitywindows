// Hot Pixel Check, as the Mac's Tools/HotPixels/HotPixelTool.swift.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class HotPixelPage : ToolPage
{
    private const int MaximumCount = 5000;
    private readonly ScrollViewer _view;
    private readonly CameraHeader _header = new();
    private readonly ProblemBanner _problem = new();
    private readonly StackPanel _tethered = U.V(6);
    private readonly TextBlock _notTethered = U.Text("", secondary: true);
    private readonly ControlsRow _controls = new(k => k is "shutter" or "iso");
    private readonly StackPanel _waiting = U.H(8);
    private readonly Button _take;
    private readonly RadioButtons _sensitivity = new() { MaxColumns = 3, ItemsSource = new[] { "Low", "Medium", "High" } };
    private readonly TextBlock _dropText = U.Text("Drop a PEF, DNG or JPEG dark frame here.", secondary: true);
    private readonly ProgressRing _measuring = U.Spinner();
    private readonly TextBlock _message = U.Text("");
    private readonly StackPanel _result = U.V(10);
    private readonly StackPanel _history = U.V(4);
    private bool _updating;
    private string _resultKey = "", _historyKey = "";

    public override string[] Parts => new[] { "hotPixels" };

    public HotPixelPage()
    {
        _message.Foreground = U.Orange;
        _take = U.IconButton("\uE722", () => Send("hotPixels", "takeDarkFrame"), label: "Take Dark Frame");
        _take.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = Windows.System.VirtualKey.Enter, Modifiers = Windows.System.VirtualKeyModifiers.Control });
        _waiting.Children.Add(U.Spinner());
        _waiting.Children.Add(U.Text("Waiting for the camera…", secondary: true));
        _waiting.Children.Add(U.Button("Cancel", () => Send("hotPixels", "cancel")));
        _tethered.Children.Add(U.Spread(_controls, U.H(8, _waiting, _take)));
        _tethered.Children.Add(U.Caption("The dark frame stays out of your save folder and is deleted when you take the next one."));
        var dark = U.V(8, U.Heading("Take a dark frame"),
            U.V(3, U.Callout("1. Put the lens cap on, or the body cap, and cover the viewfinder."),
                U.Callout("2. In the camera, turn off Long Exposure NR and High-ISO NR, and shoot RAW or RAW+JPEG."),
                U.Callout("3. Choose the shutter speed and ISO you use for long exposures. 30 s at ISO 1600 is a good start.")),
            _tethered, _notTethered);

        ToolTipService.SetToolTip(_sensitivity, "High also counts pixels that are only a little brighter than the rest.");
        _sensitivity.SelectionChanged += (_, _) => { if (!_updating && _sensitivity.SelectedIndex >= 0) Send("hotPixels", "setSensitivity", new { value = _sensitivity.SelectedIndex }); };
        var dropRow = U.H(8, _measuring, _dropText);
        var file = U.V(8,
            U.Spread(U.Heading("Or read a dark frame"), U.H(10, _sensitivity, U.Button("Choose…", Choose))),
            Common.DropArea(dropRow, Shell.PhotoTypes, p => Send("hotPixels", "measure", new { path = p[0] })),
            _message);

        var history = U.V(6,
            U.Spread(U.Heading("History"), new HyperlinkButton
            {
                Content = "Show in File Explorer",
                Command = new RelayCommand(() =>
                {
                    var folder = CoreHub.Shared.State("hotPixels").Str("historyFolder");
                    if (folder != null) { Directory.CreateDirectory(folder); Shell.Reveal(folder); }
                }),
            }),
            _history);

        _view = U.Scroll(U.V(18, _header, _problem,
            U.Callout("A hot pixel is a sensor pixel that glows on its own, so it shows as a bright coloured dot in long exposures and night shots. A check now gives you a record to compare with later: after a Pixel Mapping, after a hot summer of long exposures, or when you're looking at a used body. Heat matters, so compare checks taken at a similar camera temperature."),
            dark, file, _result, history,
            U.Caption("Every sensor has a few hot pixels, and long exposures and heat bring out more. Pentax bodies can map them out: Pixel Mapping in the camera's setup menu. Run a check before and after to see what it changed.")));
    }

    public override UIElement View => _view;

    private async void Choose()
    {
        var files = await Shell.PickFiles(Shell.PhotoTypes, false);
        if (files.Count > 0) Send("hotPixels", "measure", new { path = files[0] });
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
                ? "Connect a camera in Pentax control mode to take a dark frame from here, or read one you took yourself below."
                : "Taking a dark frame from here needs Pentax control mode. You can still read one you took yourself below.";
            _controls.Update(s);
        }
        else if (part == "hotPixels")
        {
            var phase = s.Str("phase");
            _waiting.Show(phase == "waiting");
            _take.Show(phase != "waiting");
            _take.IsEnabled = phase != "measuring";
            _sensitivity.SelectedIndex = s.Int("sensitivity") ?? 1;
            _measuring.Show(phase == "measuring");
            _dropText.Text = phase == "measuring" ? $"Measuring {s.Str("measuringName")}…" : "Drop a PEF, DNG or JPEG dark frame here.";
            _message.Show(s.Str("message") != null);
            _message.Text = s.Str("message") ?? "";
            UpdateResult(s);
            var hKey = s.Get("history")?.GetRawText() ?? "";
            if (hKey != _historyKey)
            {
                _historyKey = hKey;
                Common.History(_history, s.Arr("history"), "Checks you run are kept here, on this PC, so you can see how the sensor changes.",
                    "hotPixels", r => r.Str("camera") ?? "", r => r.Str("summary") ?? "");
            }
        }
        _updating = false;
    }

    private void UpdateResult(JsonElement s)
    {
        var latest = s.Get("latest");
        var key = (latest?.GetRawText() ?? "") + s.Get("comparison")?.GetRawText() + s.Bool("litWarning");
        if (key == _resultKey) return;
        _resultKey = key;
        _result.Children.Clear();
        if (latest is not JsonElement l) return;
        var record = l.Get("record")!.Value;
        var pixels = l.Arr("pixels").Select(p => (x: p.Int("x") ?? 0, y: p.Int("y") ?? 0, level: p.Int("level") ?? 0)).ToList();
        var truncated = record.Bool("truncated");
        var threshold = l.Int("threshold") ?? 0;
        _result.Children.Add(U.Heading("Result"));
        if (s.Bool("litWarning"))
            _result.Children.Add(Common.Warning("This photo is too bright to be a dark frame, so it wasn't saved to the history. Check that the cap is on and the viewfinder is covered."));
        if (truncated)
            _result.Children.Add(Common.Warning($"The count stopped at {MaximumCount}. Try Low sensitivity, or check that the photo is a dark frame."));

        int bright = pixels.Count(p => p.level >= 200), middle = pixels.Count(p => p.level is >= 100 and < 200), faint = pixels.Count(p => p.level < 100);
        var bands = U.V(2, U.Text($"{bright} very bright (200 and up)"));
        if (threshold < 200) bands.Children.Add(U.Text($"{middle} bright ({Math.Max(100, threshold)} to 199)"));
        if (threshold < 100) bands.Children.Add(U.Text($"{faint} faint ({threshold} to 99)"));
        bands.Children.Add(U.Caption("The very bright ones are the dots you'd see in a photo. Faint ones usually stay hidden in the noise."));
        var takenAt = string.Join(", ", new[] { record.Str("exposure"), record.Int("iso") is int iso ? $"ISO {iso}" : null }.Where(x => x != null));
        var rows = new List<(string, UIElement)>
        {
            ("Hot pixels", U.Text($"{pixels.Count}{(truncated ? "+" : "")}", 20, bold: true)),
            U.Row("Photo", record.Str("photoName")),
            U.Row("Camera", record.Str("camera")),
            U.Row("Taken at", takenAt.Length == 0 ? "Not recorded" : takenAt),
        };
        if (record.Int("temperature") is int t) rows.Add(U.Row("Camera temperature", $"{t} °C"));
        rows.Add(("By brightness", bands));
        rows.Add(U.Row("Size", $"{record.Int("width")} × {record.Int("height")}"));
        rows.Add(U.Row("Counted from", $"level {threshold} of 255 ({l.Str("sensitivity")} sensitivity, background {l.Num("backgroundMean") ?? 0:0.0})"));
        var comparison = s.Get("comparison");
        HashSet<(int, int)> newSet = new();
        if (comparison is JsonElement c)
        {
            var newOnes = c.Arr("new").ToList();
            newSet = newOnes.Select(p => (p.Int("x") ?? 0, p.Int("y") ?? 0)).ToHashSet();
            var newText = U.Text($"{newOnes.Count} new");
            if (newOnes.Count > 0) newText.Foreground = U.Red;
            rows.Add(($"Since {Common.ShortWhen(c.Date("previousDate"))}", U.V(2, newText,
                U.Text($"{c.Arr("still").Count()} still there"), U.Text($"{c.Arr("gone").Count()} gone"))));
        }
        var top = pixels.OrderByDescending(p => p.level).Take(10).ToList();
        var brightest = U.V(2, U.Text("Brightest", 13, bold: true));
        if (top.Count == 0) brightest.Children.Add(U.Text("None", secondary: true));
        foreach (var p in top) brightest.Children.Add(U.Text($"x {p.x}, y {p.y}: {p.level}", 13, mono: true, select: true));
        var facts = U.Facts(rows);
        var top2 = new Grid { ColumnSpacing = 24 };
        top2.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top2.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top2.Children.Add(facts);
        Grid.SetColumn(brightest, 1);
        top2.Children.Add(brightest);
        _result.Children.Add(top2);

        var map = new SpotMap();
        var spots = new List<SpotMap.Spot>();
        if (comparison is JsonElement cg)
            foreach (var p in cg.Arr("gone")) spots.Add(new SpotMap.Spot(p.Num("x") ?? 0, p.Num("y") ?? 0, 3, U.Gray, true));
        foreach (var p in pixels)
        {
            var color = comparison == null ? U.Yellow : newSet.Contains((p.x, p.y)) ? U.Red : U.Orange;
            spots.Add(new SpotMap.Spot(p.x, p.y, 1.5 + p.level / 80.0, color));
        }
        map.Set(record.Num("width") ?? 1, record.Num("height") ?? 1, spots);
        _result.Children.Add(map);
        _result.Children.Add(comparison != null
            ? Common.Legend((U.Red, "New since the last check"), (U.Orange, "Still there"), (U.Gray, "Gone"))
            : U.Caption("Each circle is one hot pixel, bigger when brighter. Take another check later to see which ones are new."));
    }
}

public sealed class RelayCommand : System.Windows.Input.ICommand
{
    private readonly Action _action;
    public RelayCommand(Action action) => _action = action;
    public event EventHandler? CanExecuteChanged { add { } remove { } }
    public bool CanExecute(object? parameter) => true;
    public void Execute(object? parameter) => _action();
}
