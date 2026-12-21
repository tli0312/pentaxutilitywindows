// Camera Info, as the Mac's Tools/CameraInfo/CameraInfoTool.swift: model,
// firmware, battery and memory cards from the camera, its clock, the current
// settings, and the shutter count and temperature from a photo. The serial
// number is never shown.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class CameraInfoPage : ToolPage
{
    private readonly ScrollViewer _view;
    private readonly Button _readAgain = U.IconButton("\uE72C", () => SessionInfo.Send("readCameraInfo"), label: "Read Again");
    private readonly CameraHeader _header;
    private readonly ProblemBanner _problem = new();
    private readonly ContentControl _camera = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly StackPanel _clock = U.V(8);
    private readonly ContentControl _clockFacts = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly TextBlock _clockProblem = U.Text("", 14);
    private readonly TextBlock _clockSet = U.Caption();
    private readonly Button _setClock = U.Button("Set to PC Time", () => SessionInfo.Send("setClock"), tip: "Sets the camera's date and time to the PC's, to the second");
    private readonly ProgressRing _setting = U.Spinner();
    private readonly CheckBox _setOnConnect;
    private readonly StackPanel _settings = U.V(8);
    private readonly ContentControl _settingsFacts = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly Button _showNewest = U.Button("Show Newest", () => Send("photoInfo", "showNewest"));
    private readonly ContentControl _photo = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly DispatcherTimer _tick = new() { Interval = TimeSpan.FromSeconds(1) };
    private double? _offset;
    private TextBlock? _cameraTime, _pcTime;
    private string _cameraKey = "", _settingsKey = "", _photoKey = "";
    private bool _hadCamera;

    public override string[] Parts => new[] { "photoInfo" };

    public CameraInfoPage()
    {
        _header = new CameraHeader(_readAgain);
        _clockProblem.Foreground = U.Orange;
        _setOnConnect = U.Check("Set it each time a camera connects", false, v => SessionInfo.Set(new { setClockOnConnect = v }));
        var readClock = U.Button("Read Clock", () => SessionInfo.Send("readClock"));
        _clock.Children.Add(U.Heading("Clock"));
        _clock.Children.Add(_clockFacts);
        _clock.Children.Add(_clockProblem);
        _clock.Children.Add(_clockSet);
        _clock.Children.Add(U.H(12, _setClock, _setting, readClock, _setOnConnect));
        _clock.Children.Add(U.Caption($"The camera gets the PC's local time ({TimeZoneInfo.Local.Id}). Its own time zone, daylight saving and World Time settings stay as they are, so set those on the camera if they differ from the PC's. The camera keeps whole seconds, so it can show up to a second apart."));
        _settings.Children.Add(U.Heading("Current settings"));
        _settings.Children.Add(_settingsFacts);

        var drop = new Border
        {
            Padding = new Thickness(10), CornerRadius = new CornerRadius(8), BorderBrush = U.CardStroke, BorderThickness = new Thickness(1),
            MinHeight = 60, Child = _photo, AllowDrop = true, Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        Drops.Accept(drop, Shell.PhotoTypes, paths => Send("photoInfo", "load", new { path = paths[0] }));
        var photo = U.V(8,
            U.Spread(U.Heading("From a photo"), U.H(8, _showNewest, U.Button("Choose Photo…", ChoosePhoto))),
            drop,
            U.Caption("Shows the newest photo in the save folder. Drop any Pentax JPEG, PEF or DNG here to read it instead. The shutter count is the number of mechanical shutter releases the camera wrote into the photo. It doesn't count live view or video, and a service can reset it."));

        var cameraSection = U.V(8, U.Heading("Camera"), _camera);
        _view = U.Scroll(U.V(18, _header, _problem, cameraSection, _clock, _settings, photo));
        _tick.Tick += (_, _) => UpdateClockTimes();
    }

    public override UIElement View => _view;

    public override void Shown()
    {
        if (SessionInfo.HasCamera) SessionInfo.Send("readCameraInfo");
        Send("photoInfo", "refresh");
        _tick.Start();
    }

    public override void Hidden() => _tick.Stop();

    private async void ChoosePhoto()
    {
        var files = await Shell.PickFiles(Shell.PhotoTypes, false);
        if (files.Count > 0) Send("photoInfo", "load", new { path = files[0] });
    }

    public override void Update(string part, JsonElement s)
    {
        if (part == "photoInfo") { UpdatePhoto(s); return; }
        if (part != "session") return;
        _header.Update(s);
        _problem.Update(s);
        var hasCamera = s.Get("camera") != null;
        if (hasCamera && !_hadCamera) SessionInfo.Send("readCameraInfo");
        _hadCamera = hasCamera;
        _readAgain.Show(hasCamera);
        _readAgain.IsEnabled = !s.Bool("readingCameraInfo");
        UpdateCamera(s, hasCamera);
        _clock.Show(hasCamera);
        UpdateClock(s);
        var showSettings = s.Bool("isTethered") && s.Get("conditions") != null;
        _settings.Show(showSettings);
        if (showSettings) UpdateSettings(s);
    }

    private void UpdateCamera(JsonElement s, bool hasCamera)
    {
        var info = s.Get("cameraInfo");
        var key = hasCamera ? (info?.GetRawText() ?? "reading") + s.Bool("canShoot") : "none";
        if (key == _cameraKey) return;
        _cameraKey = key;
        if (!hasCamera)
        {
            _camera.Content = U.Text("Connect a camera by USB to read it here. The photo section below works without a camera.", secondary: true);
            return;
        }
        if (info is not JsonElement i)
        {
            _camera.Content = U.H(8, U.Spinner(), U.Text("Reading the camera…", secondary: true));
            return;
        }
        var model = i.Str("model");
        var rows = new List<(string, UIElement)>
        {
            U.Row("Model", string.IsNullOrEmpty(model) ? s.Get("camera").Str("displayName") ?? "–" : model),
            U.Row("Firmware", string.IsNullOrEmpty(i.Str("firmware")) ? "–" : i.Str("firmware")),
            U.Row("Control mode", i.Bool("vendorMode") ? "Pentax control mode is on"
                : s.Bool("canShoot") ? "Basic mode: shooting and download only" : "Basic mode: reading only, as this camera has no capture command over USB"),
            U.Row("Support", i.Str("knownModel") is string known
                ? (i.Bool("knownModelTested") ? $"{known}: tested with this app's camera code" : $"{known}: listed, not tested with this app yet")
                : "Not in PentaxUtility's camera list, so camera control isn't available"),
            U.Row("Battery", Battery(i)),
            ("Memory cards", U.V(2, i.Arr("cardLines").Select(l => (UIElement)U.Text(l.GetString() ?? "", select: true)).ToArray())),
            U.Row("Over USB", $"{i.Int("operationCount")} commands and {i.Int("propertyCount")} settings listed"
                + (string.IsNullOrEmpty(i.Str("vendorExtension")) ? "" : $" · {i.Str("vendorExtension")}")),
        };
        var read = i.Date("readAt")?.ToString("T") ?? "";
        var check = U.Button("Run Camera Check", () => SessionInfo.Send("cameraCheck"), tip: "Save a full report of what the camera supports to the log folder");
        _camera.Content = U.V(8, U.Facts(rows),
            U.Spread(U.Caption($"Read {read}. Battery levels from the camera haven't been checked against its own display yet."), check));
    }

    private static string Battery(JsonElement i)
    {
        if (i.Long("batteryCurrent") is not long current) return "Not reported by the camera";
        if (i.Int("batteryPercent") is int percent)
            return $"{percent}% (the camera reports {current} on a scale of {i.Long("batteryMinimum")} to {i.Long("batteryMaximum")})";
        return $"The camera reports {current}";
    }

    private void UpdateClock(JsonElement s)
    {
        var clock = s.Get("clock");
        _setting.Show(s.Bool("settingClock"));
        _setClock.IsEnabled = !s.Bool("settingClock") && !(clock?.Get("writable") is JsonElement w && w.ValueKind == JsonValueKind.False);
        _setOnConnect.SetQuietly(s.Get("settings").Bool("setClockOnConnect"));
        if (clock is not JsonElement c)
        {
            _offset = null;
            _clockFacts.Content = U.Text("Reading the camera's clock…", secondary: true);
            _clockProblem.Show(false);
            _clockSet.Show(false);
            return;
        }
        _offset = c.Num("offset");
        if (_offset != null)
        {
            _cameraTime = U.Text("", mono: true);
            _pcTime = U.Text("", mono: true);
            _clockFacts.Content = U.Facts(new List<(string, UIElement)>
            {
                ("Camera", _cameraTime), ("PC", _pcTime), ("Difference", U.Text(Difference(_offset.Value), mono: true)),
            });
            UpdateClockTimes();
        }
        else _clockFacts.Content = null;
        var problem = c.Str("problem");
        _clockProblem.Show(problem != null);
        _clockProblem.Text = problem ?? "";
        _clockSet.Show(problem == null && c.Bool("justSet"));
        _clockSet.Text = $"Set to the PC's time {c.Date("readAt")?.ToString("T")}.";
    }

    private void UpdateClockTimes()
    {
        if (_offset is not double offset || _cameraTime == null || _pcTime == null) return;
        var now = DateTime.Now;
        _cameraTime.Text = now.AddSeconds(offset).ToString("G");
        _pcTime.Text = now.ToString("G");
    }

    public static string Difference(double offset)
    {
        var seconds = (int)Math.Round(offset);
        if (Math.Abs(seconds) <= 1) return "In step with the PC";
        var size = Math.Abs(seconds);
        string parts = size < 60 ? $"{size} s"
            : size < 3600 ? $"{size / 60} min {size % 60} s"
            : size < 86_400 ? $"{size / 3600} h {size % 3600 / 60} min"
            : $"{size / 86_400} days {size % 86_400 / 3600} h";
        return $"Camera is {parts} {(seconds > 0 ? "ahead of" : "behind")} the PC";
    }

    private void UpdateSettings(JsonElement s)
    {
        var key = s.Get("controls")?.GetRawText() + s.Get("conditions")?.GetRawText();
        if (key == _settingsKey) return;
        _settingsKey = key;
        var rows = s.Arr("controls").Select(c => U.Row(c.Str("title") ?? "", c.Str("currentLabel"))).ToList();
        if (s.Get("conditions") is JsonElement c)
        {
            rows.Add(U.Row("Focus", c.Int("afMode") == 0 ? "Manual (MF)" : "Autofocus"));
            if (c.Int("writingFormat") is int f)
                rows.Add(U.Row("File format", f is >= 0 and <= 2 ? new[] { "JPEG", "RAW", "RAW+JPEG" }[f] : $"Code {f}"));
            rows.Add(U.Row("Drive", c.Bool("isContinuousDrive") ? "Continuous" : "Single frame or timer"));
        }
        _settingsFacts.Content = U.Facts(rows);
    }

    private void UpdatePhoto(JsonElement p)
    {
        _showNewest.Show(p.Bool("pinned"));
        var key = p.GetRawText();
        if (key == _photoKey) return;
        _photoKey = key;
        if (p.Bool("loading"))
        {
            _photo.Content = U.H(8, U.Spinner(), U.Text("Reading…", secondary: true));
            return;
        }
        if (p.Str("file") is not string file)
        {
            _photo.Content = U.Text(p.Str("message") ?? "No photo yet.", secondary: true);
            return;
        }
        var rows = new List<(string, UIElement)> { U.Row("File", file), U.Row("Camera", p.Str("camera")) };
        if (p.Str("taken") is string taken) rows.Add(U.Row("Taken", taken));
        if (p.Str("lens") is string lens) rows.Add(U.Row("Lens", lens));
        if (p.Str("size") is string size) rows.Add(U.Row("Size", size));
        if (p.Long("shutterCount") is long count)
            rows.Add(("Shutter count", U.Text(count.ToString("N0"), 18, bold: true, select: true)));
        else
            rows.Add(U.Row("Shutter count", p.Bool("hasMakerNotes") ? "Not recorded in this photo." : "This photo has no Pentax maker notes."));
        if (p.Int("temperature") is int t) rows.Add(U.Row("Camera temperature", $"{t} °C"));
        _photo.Content = U.Facts(rows);
    }
}
