// Film Scanning, as the Mac's Tools/FilmScan/FilmScanTool.swift: live view
// shown as a positive for framing, and each shot turned into a 16-bit
// positive TIFF.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class FilmScanPage : ToolPage
{
    private readonly Grid _view = new() { Padding = new Thickness(18), RowSpacing = 10 };
    private readonly CameraHeader _header;
    private readonly Button _stopLive = U.Button("Stop Live View", () => SessionInfo.Send("liveView", new { on = false }));
    private readonly Button _startLive = U.Button("Start Live View", () => SessionInfo.Send("liveView", new { on = true }));
    private readonly Button _shoot;
    private readonly ProblemBanner _problem = new();
    private readonly RadioButtons _showing = new() { MaxColumns = 2, ItemsSource = new[] { "Live", "Last shot" }, SelectedIndex = 1 };
    private readonly StackPanel _working = U.H(6);
    private readonly TextBlock _workingText = U.Text("", 13, secondary: true, wrap: false);
    private readonly FittedPicture _picture = new() { MinHeight = 360 };
    private readonly TextBlock _placeholder = U.Text("", 14);
    private readonly TextBlock _liveNote = U.Caption("Live view is the camera's own small JPEG, balanced frame by frame. Use it to frame and focus; the saved positive is made from the RAW file.");
    private readonly TextBlock _pickNote = U.Text("Click the bare film edge: the clear orange strip between frames or beside the sprocket holes.", 13);
    private readonly StackPanel _sourceRow = U.H(8);
    private readonly TextBlock _message = U.Text("", 13);
    private readonly RadioButtons _kind = new() { MaxColumns = 2, ItemsSource = new[] { "Colour negative", "Black and white negative" } };
    private readonly Rectangle _swatch = new() { Width = 34, Height = 20, RadiusX = 4, RadiusY = 4, StrokeThickness = 1 };
    private readonly TextBlock _baseText = U.Text("", 13, secondary: true);
    private readonly Button _pickBase;
    private readonly Button _findAuto;
    private readonly CheckBox _lock;
    private readonly TextBlock _lockNote = U.Caption();
    private readonly Button _resetAdjust;
    private readonly Dictionary<string, (Slider slider, TextBlock value, StackPanel row)> _sliders = new();
    private readonly CheckBox _auto;
    private readonly Button _again;
    private readonly Button _folder;
    private readonly Button _stopBatch = U.Button("Stop", () => Send("filmScan", "cancelBatch"));
    private readonly ProgressBar _progress = new() { Minimum = 0 };
    private JsonElement? _state;
    private bool _live, _tethered, _updating, _showLive;
    private string? _previewPath;
    private readonly DispatcherTimer _adjustTimer = new() { Interval = TimeSpan.FromMilliseconds(60) };

    public override string[] Parts => new[] { "filmScan" };

    public FilmScanPage()
    {
        _shoot = U.Button("Shoot", () =>
        {
            if (SessionInfo.LiveViewActive) SessionInfo.Send("liveView", new { on = false });
            SessionInfo.Send("takePhoto");
        }, tip: "Takes the frame into the session folder. With Convert each new shot on, its positive follows.");
        _header = new CameraHeader(U.H(8, _stopLive, _startLive, _shoot));
        _showing.SelectionChanged += (_, _) => { if (!_updating) { _showLive = _showing.SelectedIndex == 0; ShowPicture(); } };
        _working.Children.Add(U.Spinner());
        _working.Children.Add(_workingText);
        var bar = U.Spread(U.H(10, _showing,
                U.Borderless("\uE7AD", () => Send("filmScan", "rotate"), "Turn a quarter turn clockwise"),
                U.Borderless("\uE8AB", () => Send("filmScan", "mirror"), "Flip left to right, for a negative shot from the emulsion side")),
            _working);
        _placeholder.Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(179, 255, 255, 255));
        _placeholder.TextAlignment = TextAlignment.Center;
        _placeholder.Margin = new Thickness(30);
        _placeholder.HorizontalAlignment = HorizontalAlignment.Center;
        _placeholder.VerticalAlignment = VerticalAlignment.Center;
        _picture.Children.Add(_placeholder);
        _picture.Clicked += (x, y) => { if (_state.Bool("pickingBase") && !_showLive) Send("filmScan", "pickBase", new { x, y }); };
        Drops.Accept(_picture, Shell.PhotoTypes, paths =>
        {
            Send("filmScan", "convert", new { paths });
            _showLive = false;
            _updating = true; _showing.SelectedIndex = 1; _updating = false;
        });
        _pickNote.Foreground = U.Accent;
        _message.Foreground = U.Orange;
        var footer = U.V(4, _liveNote, _pickNote, _sourceRow, _message);

        var left = new Grid { RowSpacing = 8 };
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.Children.Add(bar);
        Grid.SetRow(_picture, 1);
        left.Children.Add(_picture);
        Grid.SetRow(footer, 2);
        left.Children.Add(footer);

        _kind.SelectionChanged += (_, _) => { if (!_updating && _kind.SelectedIndex >= 0) Send("filmScan", "setKind", new { value = _kind.SelectedIndex == 0 ? "colour" : "blackAndWhite" }); };
        var film = U.V(8, U.Heading("Film"), _kind, U.Button("New Roll", () => Send("filmScan", "newRoll"), tip: "Forgets the picked base and locked colour"));
        _pickBase = U.Button("Pick Base…", () =>
        {
            if (_state.Bool("pickingBase")) Send("filmScan", "cancelPickingBase");
            else
            {
                Send("filmScan", "startPickingBase");
                _showLive = false;
                _updating = true; _showing.SelectedIndex = 1; _updating = false;
                ShowPicture();
            }
        });
        _findAuto = U.Button("Find Automatically", () => Send("filmScan", "forgetBase"));
        _lock = U.Check("Same colour for the whole roll", false, v => Send("filmScan", v ? "lockColour" : "unlockColour"));
        var baseSection = U.V(8, U.Heading("Film base"), U.H(8, _swatch, _baseText), U.H(8, _pickBase, _findAuto),
            U.Caption("Finding it works when some clear film edge is in the frame and no bare light shows. If the sprocket holes or light around the film are in the frame, pick the base by hand once per roll."),
            U.Divider(), _lock, _lockNote);
        _resetAdjust = U.Button("Reset", () => Send("filmScan", "resetAdjustments"));
        var adjust = U.V(6, U.Spread(U.Heading("Adjust"), _resetAdjust));
        foreach (var (key, title) in new[] { ("brightness", "Brightness"), ("contrast", "Contrast"), ("warmth", "Warmth"), ("tint", "Tint") })
        {
            var slider = new Slider { Minimum = -1, Maximum = 1, StepFrequency = 0.01, Width = 150 };
            var value = U.Text("+0.00", 12, secondary: true, mono: true);
            var row = U.H(8, U.Text(title, 13), slider, value);
            ((TextBlock)row.Children[0]).Width = 80;
            slider.ValueChanged += (_, _) =>
            {
                value.Text = slider.Value.ToString("+0.00;-0.00;+0.00");
                if (!_updating) { _adjustTimer.Stop(); _adjustTimer.Start(); }
            };
            _sliders[key] = (slider, value, row);
            adjust.Children.Add(row);
        }
        adjust.Children.Add(U.Caption("The preview follows the sliders. Convert Again saves the shot with them."));
        _adjustTimer.Tick += (_, _) =>
        {
            _adjustTimer.Stop();
            var json = JsonSerializer.Serialize(new
            {
                brightness = (float)_sliders["brightness"].slider.Value, contrast = (float)_sliders["contrast"].slider.Value,
                warmth = (float)_sliders["warmth"].slider.Value, tint = (float)_sliders["tint"].slider.Value,
            });
            Send("filmScan", "setAdjustments", new { json });
        };
        _auto = U.Check("Convert each new shot", true, v => Send("filmScan", "setAutoConvert", new { value = v }));
        _again = U.Button("Convert Again", () => Send("filmScan", "convertAgain"));
        _folder = U.Button("Convert Folder…", ChooseFolder);
        var output = U.V(8, U.Heading("Saving"), _auto, U.H(8, _again, _folder, _stopBatch), _progress,
            U.Caption("Positives are saved as 16-bit TIFF files in a Positives folder beside each scan, named like IMGP1234-positive.tif. A K-1 frame is about 200 MB. Converting a frame again replaces its TIFF."));
        var setup = new Expander
        {
            Header = "Setting up", IsExpanded = true, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = U.V(4,
                U.Caption("• An even light under the film: a light pad or a phone screen at full white, with the room dark."),
                U.Caption("• A holder that keeps the film flat and square to the lens. A macro lens at 1:1 fills the frame with 35 mm."),
                U.Caption("• Shoot RAW or RAW+JPEG at base ISO, f/5.6 to f/8, with the self-timer or tethered shutter."),
                U.Caption("• Expose so the clear film edge is bright but not clipped: check the histogram in Live View."),
                U.Caption("• Pick the base on the first frame of each roll, then lock the colour once a frame looks right.")),
        };
        var right = new ScrollViewer { Width = 310, Content = U.V(16, film, baseSection, adjust, output, setup), Padding = new Thickness(0, 0, 6, 0) };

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

        CoreHub.Shared.FilmScanLive += OnLive;
    }

    public override UIElement View => _view;

    public override void Shown() => Send("filmScan", "visible", new { value = true });

    public override void Hidden()
    {
        Send("filmScan", "visible", new { value = false });
        if (SessionInfo.LiveViewActive) SessionInfo.Send("liveView", new { on = false });
    }

    private async void ChooseFolder()
    {
        var folder = await Shell.PickFolder();
        if (folder != null) Send("filmScan", "convertFolder", new { path = folder });
    }

    private bool _decoding;
    private async void OnLive(byte[] jpeg)
    {
        if (!_showLive || !_live || _decoding) return;
        _decoding = true;
        var image = await U.BitmapFromBytes(jpeg);
        _decoding = false;
        if (image == null || !_showLive) return;
        _picture.Image.Source = image;
        _picture.SetAspect((double)image.PixelWidth / Math.Max(1, image.PixelHeight));
        _placeholder.Visibility = Visibility.Collapsed;
    }

    private void ShowPicture()
    {
        if (_showLive)
        {
            if (!_live) _picture.Image.Source = null;
            _placeholder.Show(!_live || _picture.Image.Source == null);
            _placeholder.Text = _tethered ? "Start live view to frame the negative." : "Connect the camera in Pentax control mode for live view, or drop a scan here.";
        }
        else
        {
            var path = _state.Str("previewPath");
            if (path != _previewPath || _picture.Image.Source == null)
            {
                _previewPath = path;
                var bitmap = U.Bitmap(path);
                _picture.Image.Source = bitmap;
                if (bitmap != null)
                    bitmap.ImageOpened += (_, _) => _picture.SetAspect((double)bitmap.PixelWidth / Math.Max(1, bitmap.PixelHeight));
            }
            _placeholder.Show(path == null);
            _placeholder.Text = "Shoot a frame, or drop a RAW or JPEG scan here, to see it as a positive.";
        }
        _liveNote.Show(_showLive && _live);
        var picking = _state.Bool("pickingBase");
        _pickNote.Show(!(_showLive && _live) && picking);
        _sourceRow.Show(!(_showLive && _live) && !picking && _state.Str("lastSource") != null);
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _tethered = s.Bool("isTethered");
            var wasLive = _live;
            _live = s.Bool("liveViewActive");
            if (_live != wasLive) { _showLive = _live; _showing.SelectedIndex = _live ? 0 : 1; }
            _stopLive.Show(_tethered && _live);
            _startLive.Show(_tethered && !_live);
            _shoot.Show(_tethered);
            ShowPicture();
        }
        else if (part == "filmScan")
        {
            var oldSource = _state.Str("lastSource");
            _state = s;
            if (s.Str("lastSource") != oldSource && !_live) { _showLive = false; _showing.SelectedIndex = 1; }
            var working = s.Str("working");
            _working.Show(s.Bool("waitingForRaw") || working != null);
            var total = s.Int("batchTotal") ?? 0;
            var done = s.Int("batchDone") ?? 0;
            _workingText.Text = s.Bool("waitingForRaw") ? "Waiting for the RAW file…"
                : total > 0 ? $"Converting {done + 1} of {total}: {working}" : $"Converting {working}…";
            _kind.SelectedIndex = s.Str("kind") == "blackAndWhite" ? 1 : 0;
            if (s.Get("shownBase") is JsonElement b)
            {
                double r = b.Num("r") ?? 0, g = b.Num("g") ?? 0, bl = b.Num("b") ?? 0, top = Math.Max(Math.Max(r, g), Math.Max(bl, 1e-6));
                byte Enc(double linear) { var v = Math.Clamp(linear / top, 0, 1); var e = v <= 0.0031308 ? 12.92 * v : 1.055 * Math.Pow(v, 1 / 2.4) - 0.055; return (byte)Math.Round(e * 255); }
                _swatch.Fill = U.Rgb(Enc(r), Enc(g), Enc(bl));
                _swatch.Stroke = U.CardStroke;
                _swatch.StrokeDashArray = null;
            }
            else
            {
                _swatch.Fill = null;
                _swatch.Stroke = U.Secondary;
                _swatch.StrokeDashArray = new DoubleCollection { 3, 3 };
            }
            var picked = s.Bool("baseIsPicked");
            _baseText.Text = picked ? "Picked by hand" : "Found in each frame";
            var picking = s.Bool("pickingBase");
            _pickBase.Content = picking ? "Cancel" : "Pick Base…";
            var hasPreview = s.Str("previewPath") != null;
            _pickBase.IsEnabled = hasPreview || picking;
            _findAuto.Show(picked);
            var locked = s.Bool("colourIsLocked");
            _lock.SetQuietly(locked);
            _lock.IsEnabled = locked || hasPreview;
            _lockNote.Text = locked
                ? "Every frame uses the colour of the frame you locked. Good for a roll shot in the same light."
                : "Each frame is balanced on its own. Turn this on with a well balanced frame showing to keep its colour.";
            var adj = s.Get("adjustments");
            bool allZero = true;
            foreach (var (key, (slider, value, row)) in _sliders)
            {
                var v = adj.Num(key) ?? 0;
                if (Math.Abs(v) > 1e-6) allZero = false;
                if (!_adjustTimer.IsEnabled && Math.Abs(slider.Value - v) > 1e-4) slider.Value = v;
                value.Text = slider.Value.ToString("+0.00;-0.00;+0.00");
            }
            var colour = s.Str("kind") != "blackAndWhite";
            _sliders["warmth"].row.Show(colour);
            _sliders["tint"].row.Show(colour);
            _resetAdjust.IsEnabled = !allZero;
            _auto.SetQuietly(s.Bool("autoConvert"));
            _again.IsEnabled = s.Str("lastSource") != null && !s.Bool("busy");
            _folder.IsEnabled = total == 0;
            _stopBatch.Show(total > 0);
            _progress.Show(total > 0);
            _progress.Maximum = Math.Max(1, total);
            _progress.Value = done;
            _sourceRow.Children.Clear();
            if (s.Str("lastSource") is string src)
            {
                _sourceRow.Children.Add(U.Text(System.IO.Path.GetFileName(src), 13));
                if (s.Str("lastOutput") is string output)
                {
                    _sourceRow.Children.Add(U.Text($"→ {System.IO.Path.GetFileName(output)}", 13, secondary: true));
                    _sourceRow.Children.Add(U.Button("Show in File Explorer", () => Shell.Reveal(output)));
                }
            }
            _message.Show(s.Str("message") != null);
            _message.Text = s.Str("message") ?? "";
            ShowPicture();
        }
        _updating = false;
    }
}
