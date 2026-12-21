// Tether, as the Mac's Tools/Tether/TetherView.swift: the camera, the save
// folder, Take Photo with interval shooting, exposure settings, the photos
// saved this session and the log.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class TetherPage : ToolPage
{
    private readonly ScrollViewer _view;
    private readonly CameraHeader _header = new(U.Button("Open Viewer", ViewerWindow.Open));
    private readonly ProblemBanner _problem = new(offerDiscard: true);
    private readonly TextBlock _folder = U.Text("", 13, wrap: false);
    private readonly Button _take;
    private readonly CheckBox _autofocus;
    private readonly StackPanel _captureStatus = U.H(6);
    private readonly TextBlock _captureText = U.Text("", 13);
    private readonly StackPanel _interval;
    private readonly NumberBox _intervalSeconds = new() { Minimum = 2, Maximum = 3600, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, Width = 130 };
    private readonly NumberBox _intervalCount = new() { Minimum = 1, Maximum = 999, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, Width = 120 };
    private readonly Button _intervalButton;
    private readonly TextBlock _readout = U.Text("", 13, secondary: true, mono: true);
    private readonly StackPanel _exposure;
    private readonly TextBlock _readingSettings = U.Callout("Reading settings from the camera…");
    private readonly Grid _controls = new() { ColumnSpacing = 12, RowSpacing = 6 };
    private readonly Dictionary<int, ControlPicker> _pickers = new();
    private readonly StackPanel _photos = U.V(4);
    private readonly TextBlock _liveViewNote = U.Callout("Live view, focus steps and the focus check shot are in the Live View tool.");
    private readonly TextBox _log = new()
    {
        IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, Height = 170,
        FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"), FontSize = 11,
    };
    private readonly CheckBox _verbose;
    private bool _updating;

    public TetherPage()
    {
        _take = U.Button("Take Photo", () => SessionInfo.Send("takePhoto"), accent: true, tip: "Take a photo (Space)");
        _take.MinWidth = 170;
        _take.MinHeight = 34;
        _take.FontSize = 16;
        _take.KeyboardAccelerators.Add(new Microsoft.UI.Xaml.Input.KeyboardAccelerator { Key = Windows.System.VirtualKey.Space });
        _autofocus = U.Check("Autofocus first", true, v => SessionInfo.Set(new { autofocusOnCapture = v }));
        _captureStatus.Children.Add(U.Spinner());
        _captureStatus.Children.Add(_captureText);
        _intervalSeconds.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_intervalSeconds.Value)) SessionInfo.Set(new { intervalSeconds = (int)_intervalSeconds.Value }); };
        _intervalCount.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_intervalCount.Value)) SessionInfo.Set(new { intervalCount = (int)_intervalCount.Value }); };
        _intervalButton = U.Button("Start", () =>
        {
            if (SessionInfo.State.Int("intervalRemaining") != null) SessionInfo.Send("stopInterval");
            else SessionInfo.Send("startInterval");
        });
        _interval = U.H(10, U.Text("Interval", 13), U.Text("every", 13), _intervalSeconds, U.Text("s,", 13), _intervalCount,
            U.Text("photos", 13), _intervalButton);

        var refresh = U.Borderless("\uE72C", () => SessionInfo.Send("refreshControls"), "Read the settings from the camera again");
        _controls.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _controls.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _exposure = U.V(6, U.Spread(U.Heading("Exposure"), refresh), _readingSettings, _controls,
            U.Caption("Greyed-out settings are set by the camera's current mode dial position."));

        _verbose = U.Check("Detailed log", false, v => SessionInfo.Set(new { verboseLogging = v }));
        var logButtons = U.Spread(U.H(10, U.Button("Run Camera Check", () => SessionInfo.Send("cameraCheck")), _verbose),
            U.Button("Show Log Files", () => Shell.Reveal(SessionInfo.State.Str("logPath"))));
        var logBox = new Expander
        {
            Header = "Log", HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = U.V(6, _log, logButtons),
        };
        foreach (var line in CoreHub.Shared.Log.TakeLast(200)) AppendLog(line);
        CoreHub.Shared.LogLine += AppendLog;

        var folderRow = U.Spread(U.H(8, new FontIcon { Glyph = "\uE8B7", FontSize = 14 }, _folder),
            U.H(8, U.Button("Change…", SessionInfo.ChooseFolder), U.Button("Show", () => Shell.Reveal(SessionInfo.Folder))));
        var shoot = U.V(10, U.Spread(U.H(14, _take, _autofocus), _captureStatus), _interval, _readout);

        _view = U.Scroll(U.V(14, _header, _problem, folderRow, U.Divider(), shoot, _exposure,
            U.V(4, U.Heading("Saved this session"), _photos), _liveViewNote, logBox));
    }

    public override UIElement View => _view;

    private int _logLines;
    private void AppendLog(string line)
    {
        _log.Text += (_logLines == 0 ? "" : "\r") + line;
        _logLines++;
        if (_logLines > 400)
        {
            var lines = _log.Text.Split('\r');
            _log.Text = string.Join("\r", lines.Skip(lines.Length - 200));
            _logLines = 200;
        }
        _log.SelectionStart = _log.Text.Length;
    }

    public override void Update(string part, JsonElement s)
    {
        if (part != "session") return;
        _updating = true;
        _header.ExtraStatus = StatusLine(s);
        _header.Update(s);
        _problem.Update(s);
        var settings = s.Get("settings");
        _folder.Text = Shell.Native(settings.Str("folderPath") ?? "");
        ToolTipService.SetToolTip(_folder, _folder.Text);
        var tethered = s.Bool("isTethered");
        var capture = s.Get("capture");
        var state = capture.Str("state") ?? "idle";
        _take.IsEnabled = s.Bool("canShoot") && state != "downloading";
        _autofocus.Show(tethered);
        _autofocus.SetQuietly(settings.Bool("autofocusOnCapture"));
        _captureStatus.Show(state != "idle");
        if (state == "waiting") _captureText.Text = "Waiting for the camera…";
        else if (state == "downloading")
        {
            var name = capture.Str("name") ?? "";
            var received = capture.Num("received") ?? 0;
            _captureText.Text = received > 0 ? $"{name} · {U.Bytes(received)}" : $"Downloading {name}…";
        }
        _interval.Show(s.Bool("canShoot"));
        _intervalSeconds.Value = settings.Num("intervalSeconds") ?? 10;
        _intervalCount.Value = settings.Num("intervalCount") ?? 10;
        var remaining = s.Int("intervalRemaining");
        _intervalButton.Content = remaining is int r ? $"Stop ({r} left)" : "Start";
        var c = s.Get("conditions");
        _readout.Show(tethered && c != null);
        if (c != null) _readout.Text = Readout(c.Value);
        _exposure.Show(tethered);
        var controls = s.Arr("controls").ToList();
        _readingSettings.Show(controls.Count == 0);
        UpdateControls(controls);
        _liveViewNote.Show(tethered);
        _verbose.SetQuietly(settings.Bool("verboseLogging"));
        UpdatePhotos(s);
        _updating = false;
    }

    private static string StatusLine(JsonElement s)
    {
        var parts = new List<string> { s.Str("statusText") ?? "" };
        if (s.Str("mode") == "basic") parts.Add("Pentax control mode isn't active, so only shooting and download are available");
        var fw = s.Get("camera").Str("firmware");
        if (!string.IsNullOrEmpty(fw)) parts.Add($"firmware {fw}");
        return string.Join(" · ", parts);
    }

    public static string Readout(JsonElement c)
    {
        var parts = new List<string> { c.Str("exposureModeName") ?? "" };
        if (c.Str("apertureText") is string av) parts.Add(av);
        if (c.Str("exposureCompText") is string ev) parts.Add(ev);
        if ((c.Num("iso") ?? 0) > 0) parts.Add($"ISO {c.Int("iso")}");
        if (c.Int("writingFormat") is int format)
            parts.Add(format is >= 0 and <= 2 ? new[] { "JPEG", "RAW", "RAW+JPEG" }[format] : $"format {format}");
        if (c.Int("afMode") == 0) parts.Add("MF");
        return string.Join("  ·  ", parts);
    }

    private void UpdateControls(List<JsonElement> controls)
    {
        var codes = controls.Select(c => c.Int("code") ?? 0).ToList();
        if (!codes.SequenceEqual(_pickers.Keys))
        {
            _controls.Children.Clear();
            _controls.RowDefinitions.Clear();
            _pickers.Clear();
            int row = 0;
            foreach (var c in controls)
            {
                _controls.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                var label = U.Text(c.Str("title") ?? "");
                label.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetRow(label, row);
                var picker = new ControlPicker();
                Grid.SetRow(picker, row);
                Grid.SetColumn(picker, 1);
                _controls.Children.Add(label);
                _controls.Children.Add(picker);
                _pickers[c.Int("code") ?? 0] = picker;
                row++;
            }
        }
        foreach (var c in controls) _pickers[c.Int("code") ?? 0].Update(c);
    }

    private string _photosKey = "";
    private void UpdatePhotos(JsonElement s)
    {
        var photos = s.Arr("recentPhotos").Take(5).ToList();
        var key = string.Join("|", photos.Select(p => p.Str("name") + p.Str("detail")));
        if (key == _photosKey) return;
        _photosKey = key;
        _photos.Children.Clear();
        if (photos.Count == 0)
        {
            _photos.Children.Add(U.Callout("Nothing yet. Photos appear here and in the viewer as soon as they're saved."));
            return;
        }
        foreach (var p in photos)
        {
            var path = p.Str("path");
            var row = U.H(10, U.Text(p.Str("name") ?? "", 13, mono: true), U.Text(p.Str("detail") ?? "", 13, secondary: true));
            _photos.Children.Add(U.Spread(row, path == null ? null : U.Button("Show", () => Shell.Reveal(path))));
        }
    }
}
