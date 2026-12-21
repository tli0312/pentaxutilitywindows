// Live View, as the Mac's Tools/LiveView/LiveViewTool.swift: the camera's
// live view with a grid, histogram and focus peaking, focus steps, and the
// full-resolution focus check shot.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using PentaxUtility.Core;
using PentaxUtility.Ui;
using Windows.System;

namespace PentaxUtility.Pages;

public sealed class LiveViewPage : ToolPage
{
    private readonly Grid _view = new() { Padding = new Thickness(18), RowSpacing = 10 };
    private readonly TextBlock _fps = U.Text("", 13, secondary: true);
    private readonly Button _stop = U.Button("Stop Live View", () => SessionInfo.Send("liveView", new { on = false }));
    private readonly Button _start = U.Button("Start Live View", () => SessionInfo.Send("liveView", new { on = true }), accent: true);
    private readonly CameraHeader _header;
    private readonly ProblemBanner _problem = new();
    private readonly NeedsControlMode _needs = new("Live view");
    private readonly Grid _tethered = new() { RowSpacing = 10 };
    private readonly RadioButtons _grid = new() { MaxColumns = 3 };
    private readonly CheckBox _peaking;
    private readonly ComboBox _peakingLevel = new() { ItemsSource = new[] { "Low", "Medium", "High" } };
    private readonly CheckBox _histogram;
    private readonly StackPanel _peakingRow;
    private readonly FittedPicture _picture = new() { MinHeight = 300 };
    private readonly Image _peakingImage = new() { Stretch = Stretch.Fill };
    private readonly StackPanel _placeholder = U.V(10);
    private readonly TextBlock _placeholderText = U.Text("", 14);
    private readonly ProgressRing _placeholderRing = new() { IsActive = true, Width = 28, Height = 28 };
    private readonly Button _placeholderButton;
    private readonly StackPanel _side = U.V(10);
    private readonly StackPanel _histogramPanel = U.V(6);
    private readonly ContentControl _histogramChart = new();
    private readonly TextBlock _clipping = U.Caption();
    private readonly StackPanel _peakingPanel = U.V(6);
    private readonly TextBlock _sharpness = U.Text("–", 13);
    private readonly Grid _focusCheck = new() { RowSpacing = 8 };
    private readonly TextBlock _focusCheckTitle = U.Text("", 13);
    private readonly RadioButtons _zoom = new() { MaxColumns = 2, ItemsSource = new[] { "100%", "200%" } };
    private readonly ScrollViewer _focusScroll = new()
    {
        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalScrollMode = ScrollMode.Enabled, ZoomMode = ZoomMode.Disabled, Background = new SolidColorBrush(Microsoft.UI.Colors.Black),
    };
    private readonly Image _focusImage = new() { Stretch = Stretch.Fill };
    private readonly CheckBox _reverse;
    private readonly Button _focusCheckButton;
    private readonly Button _takePhoto;
    private readonly ControlsRow _controls = new(_ => true);
    private string _grid0 = "thirds";
    private bool _updating;
    private double _px = 0.5, _py = 0.5;
    private int _frameW = 720, _frameH = 480;
    private bool _active;
    private string? _focusImagePath;
    private int _focusW, _focusH;

    public override string[] Parts => new[] { "liveView" };

    public LiveViewPage()
    {
        _header = new CameraHeader(U.H(10, _fps, _stop, _start));
        _grid.Header = null;
        _grid.ItemsSource = new[] { "None", "Thirds", "Fine" };
        _grid.SelectionChanged += (_, _) =>
        {
            if (_updating || _grid.SelectedIndex < 0) return;
            SessionInfo.Set(new { liveViewGrid = new[] { "off", "thirds", "fine" }[_grid.SelectedIndex] });
        };
        _peaking = U.Check("Focus peaking", false, v => SessionInfo.Set(new { liveViewPeaking = v }));
        _peakingLevel.SelectionChanged += (_, _) => { if (!_updating && _peakingLevel.SelectedIndex >= 0) SessionInfo.Set(new { liveViewPeakingLevel = _peakingLevel.SelectedIndex }); };
        _peakingRow = U.H(6, U.Text("Sensitivity", 13), _peakingLevel);
        _histogram = U.Check("Histogram", true, v => SessionInfo.Set(new { liveViewHistogram = v }));
        var options = U.H(14, U.Text("Grid", 13), _grid, _peaking, _peakingRow, _histogram);

        // The picture, its peaking overlay, the grid and the focus point.
        var frameGrid = (Grid)_picture.Children[0];
        frameGrid.Children.Insert(1, _peakingImage);
        _picture.Clicked += (x, y) => Send("liveView", "focusPoint", new { x, y });
        _picture.Laid += DrawOverlay;
        _placeholderButton = new Button { Content = "Start Live View" };
        _placeholder.HorizontalAlignment = HorizontalAlignment.Center;
        _placeholder.VerticalAlignment = VerticalAlignment.Center;
        _placeholderText.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);
        _placeholderText.HorizontalAlignment = HorizontalAlignment.Center;
        _placeholderRing.HorizontalAlignment = HorizontalAlignment.Center;
        _placeholderButton.HorizontalAlignment = HorizontalAlignment.Center;
        _placeholder.Children.Add(_placeholderRing);
        _placeholder.Children.Add(_placeholderText);
        _placeholder.Children.Add(_placeholderButton);
        _picture.Children.Add(_placeholder);

        // The side panel.
        _histogramPanel.Children.Add(U.Heading("Histogram"));
        _histogramPanel.Children.Add(_histogramChart);
        _histogramPanel.Children.Add(_clipping);
        var histNote = U.Caption("From the live view frame, which the camera has already processed, so it is a guide to the JPEG rather than the RAW file.");
        _histogramPanel.Children.Add(histNote);
        _histogramChart.Content = new Border { Width = 220, Height = 110, CornerRadius = new CornerRadius(4), Background = U.SubtleFill };
        _peakingPanel.Children.Add(U.Heading("Peaking"));
        _peakingPanel.Children.Add(_sharpness);
        _peakingPanel.Children.Add(U.Caption("Red marks the sharpest edges. The share of the frame marked rises as focus gets closer, for the same scene."));
        _side.Width = 220;
        _side.Children.Add(_histogramPanel);
        _side.Children.Add(_peakingPanel);

        // The focus check shot.
        _focusScroll.Content = _focusImage;
        _zoom.SelectionChanged += (_, _) =>
        {
            if (_updating || _zoom.SelectedIndex < 0) return;
            SessionInfo.Set(new { focusCheckZoom = _zoom.SelectedIndex + 1 });
        };
        var back = U.Button("Back to Live View", () => SessionInfo.Send("dismissFocusCheck"));
        back.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.Escape });
        _focusCheck.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _focusCheck.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _focusCheck.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var fcTop = U.Spread(U.H(10, _focusCheckTitle, _zoom), back);
        _focusCheck.Children.Add(fcTop);
        Grid.SetRow(_focusScroll, 1);
        _focusCheck.Children.Add(_focusScroll);
        var fcNote = U.Caption("One photo pixel per screen point at 100%. The shot isn't in your save folder and is deleted when you take the next one or quit; it stays on the memory card.");
        Grid.SetRow(fcNote, 2);
        _focusCheck.Children.Add(fcNote);

        var pictureRow = new Grid { ColumnSpacing = 12 };
        pictureRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        pictureRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        pictureRow.Children.Add(_picture);
        pictureRow.Children.Add(_focusCheck);
        Grid.SetColumn(_side, 1);
        pictureRow.Children.Add(_side);

        // Focus and shooting.
        var focusRow = U.H(6, U.Heading("Focus"),
            FocusButton("◀◀◀", -5, VirtualKey.Left, VirtualKeyModifiers.Shift, "Nearer, large step (Shift+←)"),
            FocusButton("◀◀", -2, VirtualKey.Left, VirtualKeyModifiers.Menu, "Nearer (Alt+←)"),
            FocusButton("◀", -1, VirtualKey.Left, VirtualKeyModifiers.None, "Nearer, small step (←)"),
            AfButton(),
            FocusButton("▶", 1, VirtualKey.Right, VirtualKeyModifiers.None, "Farther, small step (→)"),
            FocusButton("▶▶", 2, VirtualKey.Right, VirtualKeyModifiers.Menu, "Farther (Alt+→)"),
            FocusButton("▶▶▶", 5, VirtualKey.Right, VirtualKeyModifiers.Shift, "Farther, large step (Shift+→)"));
        _reverse = U.Check("Reverse", false, v => SessionInfo.Set(new { reverseFocus = v }), "Swap near and far, if a body turns the other way");
        focusRow.Children.Add(_reverse);
        _focusCheckButton = U.IconButton("\uE71E", () => SessionInfo.Send("focusCheck"),
            "Take a full-resolution photo without autofocus and show it at 100% around the focus point (F). It isn't saved to your folder.", "Focus Check");
        _focusCheckButton.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.F });
        _takePhoto = U.Button("Take Photo", () => SessionInfo.Send("takePhoto"), accent: true, tip: "Take a photo and save it to the save folder (Space)");
        _takePhoto.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.Space });
        var focusBar = U.Spread(focusRow, U.H(8, _focusCheckButton, _takePhoto));
        var exposureBar = U.Spread(_controls, U.Caption("Click the picture to choose where the focus check looks."));

        _tethered.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _tethered.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _tethered.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _tethered.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _tethered.Children.Add(options);
        Grid.SetRow(pictureRow, 1);
        _tethered.Children.Add(pictureRow);
        Grid.SetRow(focusBar, 2);
        _tethered.Children.Add(focusBar);
        Grid.SetRow(exposureBar, 3);
        _tethered.Children.Add(exposureBar);

        _view.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _view.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _view.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _view.Children.Add(_header);
        Grid.SetRow(_problem, 1);
        _view.Children.Add(_problem);
        Grid.SetRow(_tethered, 2);
        _view.Children.Add(_tethered);
        Grid.SetRow(_needs, 2);
        _view.Children.Add(_needs);

        CoreHub.Shared.LiveViewFrame += OnFrame;
    }

    public override UIElement View => _view;

    private static Button FocusButton(string title, int steps, VirtualKey key, VirtualKeyModifiers modifiers, string tip)
    {
        var b = U.Button(title, () => SessionInfo.Send("focus", new { steps }), tip: tip);
        b.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = key, Modifiers = modifiers });
        return b;
    }

    private static Button AfButton()
    {
        var b = U.Button("AF", () => SessionInfo.Send("autofocus"), tip: "Autofocus without taking a photo (A)");
        b.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.A });
        return b;
    }

    // Live view keeps the mirror up and uses the battery, so it stops when
    // you leave this tool.
    public override void Hidden()
    {
        if (SessionInfo.LiveViewActive) SessionInfo.Send("liveView", new { on = false });
    }

    private bool _decoding;
    private async void OnFrame(byte[] jpeg, double fps)
    {
        if (!_active || _decoding) return;
        _decoding = true;
        var image = await U.BitmapFromBytes(jpeg);
        _decoding = false;
        if (image == null) return;
        _picture.Image.Source = image;
        if (image.PixelWidth > 0 && (image.PixelWidth != _frameW || image.PixelHeight != _frameH))
        {
            _frameW = image.PixelWidth;
            _frameH = image.PixelHeight;
            _picture.SetAspect((double)_frameW / Math.Max(1, _frameH));
        }
        _fps.Text = $"{fps:0} fps";
        _placeholder.Visibility = Visibility.Collapsed;
    }

    private void DrawOverlay()
    {
        var c = _picture.Overlay;
        c.Children.Clear();
        double w = c.Width, h = c.Height;
        if (double.IsNaN(w) || w <= 0) return;
        Draw.Grid(c, _grid0, w, h);
        Draw.FocusPoint(c, _px * w, _py * h);
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _needs.Update(s);
            var tethered = s.Bool("isTethered");
            _tethered.Show(tethered);
            _needs.Show(!tethered);
            _active = s.Bool("liveViewActive");
            _stop.Show(tethered && _active);
            _fps.Show(tethered && _active);
            _start.Show(tethered && !_active);
            var settings = s.Get("settings");
            _grid0 = settings.Str("liveViewGrid") ?? "thirds";
            _grid.SelectedIndex = _grid0 == "off" ? 0 : _grid0 == "fine" ? 2 : 1;
            var peaking = settings.Bool("liveViewPeaking");
            _peaking.SetQuietly(peaking);
            _peakingLevel.SelectedIndex = settings.Int("liveViewPeakingLevel") ?? 1;
            _peakingRow.Show(peaking);
            var histogram = settings.Bool("liveViewHistogram");
            _histogram.SetQuietly(histogram);
            _histogramPanel.Show(histogram);
            _peakingPanel.Show(peaking);
            _side.Show(histogram || peaking);
            _peakingImage.Show(peaking);
            _reverse.SetQuietly(settings.Bool("reverseFocus"));
            var capture = s.Get("capture").Str("state") ?? "idle";
            var waiting = capture != "idle";
            _focusCheckButton.IsEnabled = !waiting;
            _takePhoto.IsEnabled = !waiting && s.Bool("canShoot");
            ToolTipService.SetToolTip(_takePhoto, s.Bool("canShoot") ? "Take a photo and save it to the save folder (Space)" : "This camera can't take photos from the PC");
            _controls.Update(s);
            var zoom = settings.Int("focusCheckZoom") ?? 1;
            _zoom.SelectedIndex = zoom == 2 ? 1 : 0;
            UpdateFocusCheck(s.Get("focusCheck"), zoom);
            DrawOverlay();
        }
        else if (part == "liveView")
        {
            _px = s.Num("focusPointX") ?? 0.5;
            _py = s.Num("focusPointY") ?? 0.5;
            if (s.Get("histogram") is JsonElement h)
            {
                _histogramChart.Content = Draw.Histogram(h);
                _clipping.Text = $"Bright clipped {(h.Num("clippedHighlights") ?? 0) * 100:0.0}% · dark {(h.Num("clippedShadows") ?? 0) * 100:0.0}%";
            }
            _sharpness.Text = s.Num("sharpness") is double sharp ? $"{sharp * 100:0.00}% of the frame marked" : "–";
            if (s.Str("peakingPNG") is string png) SetPeaking(png); else _peakingImage.Source = null;
            if (!_active) _fps.Text = "";
            DrawOverlay();
        }
        _updating = false;
    }

    private async void SetPeaking(string png)
    {
        _peakingImage.Source = await U.BitmapFromBytes(Convert.FromBase64String(png));
    }

    private void UpdateFocusCheck(JsonElement? fc, int zoom)
    {
        var state = fc.Str("state") ?? "idle";
        var showingCheck = state == "ready";
        _focusCheck.Show(showingCheck);
        _picture.Show(!showingCheck);
        _placeholderButton.Show(false);
        _placeholderRing.Show(true);
        switch (state)
        {
            case "waiting":
                ShowPlaceholder("Taking the focus check shot…", true);
                break;
            case "loading":
                ShowPlaceholder($"Opening {fc.Str("name")}…", true);
                break;
            case "failed":
                ShowPlaceholder(fc.Str("message") ?? "The focus check shot failed.", false);
                _placeholderButton.Content = "Back to Live View";
                _placeholderButton.Show(true);
                _placeholderButtonAction = () => SessionInfo.Send("dismissFocusCheck");
                break;
            case "ready":
                var path = fc.Str("imagePath");
                _focusW = fc.Int("width") ?? 0;
                _focusH = fc.Int("height") ?? 0;
                _focusCheckTitle.Text = $"Focus check: {fc.Str("name")}, {_focusW} × {_focusH}";
                if (path != _focusImagePath)
                {
                    _focusImagePath = path;
                    _focusImage.Source = U.Bitmap(path);
                }
                _focusImage.Width = _focusW * zoom;
                _focusImage.Height = _focusH * zoom;
                // Scroll so the focus point is in the middle, as the Mac's crop is.
                _focusScroll.UpdateLayout();
                var x = Math.Max(0, _px * _focusW * zoom - _focusScroll.ViewportWidth / 2);
                var y = Math.Max(0, _py * _focusH * zoom - _focusScroll.ViewportHeight / 2);
                _focusScroll.ChangeView(x, y, null, true);
                break;
            default:
                if (_active)
                {
                    if (_picture.Image.Source == null) ShowPlaceholder("Waiting for the first frame…", true);
                    else _placeholder.Visibility = Visibility.Collapsed;
                }
                else
                {
                    _picture.Image.Source = null;
                    ShowPlaceholder("Live view is off.", false);
                    _placeholderButton.Content = "Start Live View";
                    _placeholderButton.Show(true);
                    _placeholderButtonAction = () => SessionInfo.Send("liveView", new { on = true });
                }
                break;
        }
    }

    private Action? _placeholderButtonAction;
    private bool _wired;

    private void ShowPlaceholder(string text, bool spinning)
    {
        if (!_wired)
        {
            _placeholderButton.Click += (_, _) => _placeholderButtonAction?.Invoke();
            _wired = true;
        }
        _placeholder.Visibility = Visibility.Visible;
        _placeholderText.Text = text;
        _placeholderRing.Show(spinning);
    }
}
