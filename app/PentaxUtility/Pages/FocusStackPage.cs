// Focus Stacking, as the Mac's Tools/FocusStack/FocusStackTool.swift: shoots a
// series with the focus moved a set number of steps between shots.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using PentaxUtility.Core;
using PentaxUtility.Ui;
using Windows.System;

namespace PentaxUtility.Pages;

public sealed class FocusStackPage : ToolPage
{
    private readonly Grid _view = new() { RowSpacing = 12 };
    private readonly Button _liveButton;
    private readonly CameraHeader _header;
    private readonly ProblemBanner _problem = new();
    private readonly NeedsControlMode _needs = new("Focus Stacking");
    private readonly Grid _tethered = new() { ColumnSpacing = 14 };
    private readonly FittedPicture _picture = new();
    private readonly Grid _pictureBox = new() { MinHeight = 320, CornerRadius = new CornerRadius(6), Background = new SolidColorBrush(Windows.UI.Color.FromArgb(217, 0, 0, 0)) };
    private readonly TextBlock _placeholder = new() { Text = "Start live view to find the near and far ends of the subject.", Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(178, 255, 255, 255)), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(30), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel _shooting = U.V(10);
    private readonly ProgressBar _shootingBar = new() { Width = 260, Maximum = 1 };
    private readonly TextBlock _shootingText = new() { Foreground = new SolidColorBrush(Microsoft.UI.Colors.White), HorizontalAlignment = HorizontalAlignment.Center };
    private readonly StackPanel _focusBar = U.V(4);
    private readonly TextBlock _moved = U.Callout();
    private readonly List<Button> _nudges = new();
    private readonly TextBlock _gapNote = U.Caption();
    private readonly Button _markStart, _markEnd, _cancelMark;
    private readonly StackPanel _range = U.V(8);
    private readonly StackPanel _series = U.V(8);
    private readonly NumberBox _steps = new() { Header = "Steps between shots", Minimum = 2, Maximum = 60, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, Width = 180, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly NumberBox _shots = new() { Header = "Shots", Minimum = 2, Maximum = 300, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, Width = 180, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly RadioButtons _direction = new() { Header = "Direction", MaxColumns = 2, ItemsSource = new[] { "Farther", "Nearer" } };
    private readonly Slider _settle = new() { Minimum = 0, Maximum = 5, StepFrequency = 0.5, SnapsTo = Microsoft.UI.Xaml.Controls.Primitives.SliderSnapsTo.StepValues, Width = 170 };
    private readonly TextBlock _settleText = U.Text("", 13, wrap: false);
    private readonly TextBlock _span = U.Caption();
    private readonly Button _start, _stop;
    private readonly TextBlock _message = U.Callout();
    private readonly StackPanel _result = U.V(8);
    private readonly TextBlock _resultText = U.Text("", 13);
    private readonly Button _returnFocus, _openRaw, _openJpeg, _chooseAnother, _chooseApp;
    private bool _active, _updating, _isShooting, _marking, _liveOn;
    private int _frameW, _frameH;
    private static readonly string[] Directions = { "farther", "nearer" };

    public override string[] Parts => new[] { "focusStack" };

    public FocusStackPage()
    {
        _liveButton = U.Button("Start Live View", () => SessionInfo.Send("liveView", new { on = !_liveOn }));
        _header = new CameraHeader(_liveButton);

        // Picture
        _shooting.HorizontalAlignment = HorizontalAlignment.Center;
        _shooting.VerticalAlignment = VerticalAlignment.Center;
        _shooting.Children.Add(_shootingBar);
        _shooting.Children.Add(_shootingText);
        _pictureBox.Children.Add(_picture);
        _pictureBox.Children.Add(_placeholder);
        _pictureBox.Children.Add(_shooting);

        // Focus bar
        var gaps = U.H(6, U.Heading("Gaps"),
            GapButton("◀◀◀", -5, VirtualKey.Left, VirtualKeyModifiers.Shift, "Nearer by five gaps between shots (Shift+Left)"),
            GapButton("◀", -1, VirtualKey.Left, VirtualKeyModifiers.None, "Nearer by one gap between shots (Left)"),
            GapButton("▶", 1, VirtualKey.Right, VirtualKeyModifiers.None, "Farther by one gap between shots (Right)"),
            GapButton("▶▶▶", 5, VirtualKey.Right, VirtualKeyModifiers.Shift, "Farther by five gaps between shots (Shift+Right)"));
        _focusBar.Children.Add(U.Spread(gaps, _moved));
        var fine = U.H(6, U.Heading("Fine"),
            NudgeButton("◀", -1, VirtualKey.Left, VirtualKeyModifiers.Menu, "Nearer by a small move, to set the start (Alt+Left)"),
            NudgeButton("▶", 1, VirtualKey.Right, VirtualKeyModifiers.Menu, "Farther by a small move, to set the start (Alt+Right)"),
            _gapNote);
        _gapNote.VerticalAlignment = VerticalAlignment.Center;
        _focusBar.Children.Add(fine);
        var left = U.V(8, _pictureBox, _focusBar);

        // 1. Range
        _markStart = U.Button("Mark Start", () => Send("focusStack", "markStart"));
        _markEnd = U.Button("Mark End", () => Send("focusStack", "markEnd"), accent: true);
        _cancelMark = U.Button("Cancel", () => Send("focusStack", "cancelMarking"));
        _range.Children.Add(U.Heading("1. Find the range"));
        _range.Children.Add(U.Caption("Focus on the nearest part of the subject and press Mark Start. Then move to the farthest part with the gap buttons and press Mark End. Each press moves exactly as far as the series moves between shots, so watch live view: if one gap barely changes the focus, raise Steps between shots before you mark. The series runs back from the end."));
        _range.Children.Add(U.H(8, _markStart, _markEnd, _cancelMark));
        _range.Children.Add(U.Caption("Or skip this: focus on one end, and set the shots and direction yourself."));

        // 2. Series
        ToolTipService.SetToolTip(_steps, "Fewer steps means more overlap between shots. Close up or at wide apertures, use fewer.");
        _steps.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_steps.Value)) Send("focusStack", "setStepSize", new { value = (int)_steps.Value }); };
        _shots.ValueChanged += (_, _) => { if (!_updating && !double.IsNaN(_shots.Value)) Send("focusStack", "setShotCount", new { value = (int)_shots.Value }); };
        _direction.SelectionChanged += (_, _) => { if (!_updating && _direction.SelectedIndex >= 0) Send("focusStack", "setDirection", new { value = Directions[_direction.SelectedIndex] }); };
        _settle.ValueChanged += (_, _) =>
        {
            _settleText.Text = $"{_settle.Value:0.0} s";
            if (!_updating) Send("focusStack", "setSettle", new { value = _settle.Value });
        };
        var settleRow = U.H(8, U.Text("Settle", 13), _settle, _settleText);
        settleRow.VerticalAlignment = VerticalAlignment.Center;
        ToolTipService.SetToolTip(settleRow, "Waits after each focus move before the shot, so the camera stops shaking.");
        _start = U.Button("Start Series", () => Send("focusStack", "start"), accent: true);
        _start.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.Enter, Modifiers = VirtualKeyModifiers.Control });
        _stop = U.Button("Stop After This Shot", () => Send("focusStack", "stop"));
        _message.Foreground = U.Orange;
        _series.Children.Add(U.Heading("2. Shoot the series"));
        _series.Children.Add(_steps);
        _series.Children.Add(_shots);
        _series.Children.Add(_direction);
        _series.Children.Add(settleRow);
        _series.Children.Add(_span);
        _series.Children.Add(U.H(8, _start, _stop));
        _series.Children.Add(_message);

        // 3. Merge
        _returnFocus = U.Button("Return Focus", () => Send("focusStack", "returnToStart"), tip: "Moves focus back to where the series started");
        _openRaw = U.Button("Open RAW", () => Send("focusStack", "openRaw"));
        _openJpeg = U.Button("Open JPEG", () => Send("focusStack", "openJpeg"));
        _chooseAnother = U.Button("Choose Another App…", ChooseApp);
        _chooseAnother.FontSize = 12;
        _chooseApp = U.Button("Choose Stacking App…", ChooseApp);
        _result.Children.Add(U.Heading("3. Merge"));
        _result.Children.Add(_resultText);
        _result.Children.Add(U.H(8, U.Button("Show in File Explorer", () => Shell.Reveal(_folder)), _returnFocus));
        _result.Children.Add(U.H(8, _openRaw, _openJpeg));
        _result.Children.Add(_chooseAnother);
        _result.Children.Add(_chooseApp);

        var tips = U.V(4, U.Text("Tips", 13, bold: true),
            U.Caption("• Use an autofocus lens set to AF; the camera moves the focus itself. Manual focus lenses and macro rails can't be driven."),
            U.Caption("• Set exposure in manual mode so every shot matches, and use a tripod."),
            U.Caption("• A focus step's size depends on the lens and the distance, and small moves can move the lens less than their share. Check one gap with ◀ ▶ in live view before you start."),
            U.Caption("• Before the first shot the lens moves one gap back and forward again, to take up the play in its focus drive."),
            U.Caption("• Merging is done in another app, such as Helicon Focus, Zerene Stacker or Affinity Photo."));

        var side = new ScrollViewer { Content = U.V(16, _range, _series, _result, tips), Padding = new Thickness(0, 0, 6, 0), Width = 320 };
        _tethered.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _tethered.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _tethered.Children.Add(left);
        Grid.SetColumn(side, 1);
        _tethered.Children.Add(side);

        _view.Padding = new Thickness(18);
        _view.MinWidth = 760;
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

    private string? _folder;

    public override UIElement View => _view;

    private Button GapButton(string title, int gaps, VirtualKey key, VirtualKeyModifiers modifiers, string tip)
    {
        var b = U.Button(title, () => Send("focusStack", "moveGaps", new { gaps }), tip: tip);
        b.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = key, Modifiers = modifiers });
        return b;
    }

    private Button NudgeButton(string title, int steps, VirtualKey key, VirtualKeyModifiers modifiers, string tip)
    {
        var b = U.Button(title, () => Send("focusStack", "nudge", new { steps }), tip: tip);
        b.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = key, Modifiers = modifiers });
        _nudges.Add(b);
        return b;
    }

    private async void ChooseApp()
    {
        var path = await Shell.PickApp();
        if (path != null) Send("focusStack", "setStackApp", new { path });
    }

    public override void Shown() => _active = true;

    public override void Hidden()
    {
        _active = false;
        // As the Mac view's onDisappear: live view stops when you leave, unless a series is running.
        if (SessionInfo.LiveViewActive && !_isShooting) SessionInfo.Send("liveView", new { on = false });
    }

    private bool _decoding;
    private async void OnFrame(byte[] jpeg, double fps)
    {
        if (!_active || _decoding || !_liveOn) return;
        _decoding = true;
        var image = await U.BitmapFromBytes(jpeg);
        _decoding = false;
        if (image == null || !_liveOn) return;
        _picture.Image.Source = image;
        if (image.PixelWidth > 0 && (image.PixelWidth != _frameW || image.PixelHeight != _frameH))
        {
            _frameW = image.PixelWidth;
            _frameH = image.PixelHeight;
            _picture.SetAspect((double)_frameW / Math.Max(1, _frameH));
        }
        UpdatePicture();
    }

    private JsonElement? _state;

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
            _liveOn = s.Bool("liveViewActive");
            _liveButton.Show(tethered);
            _liveButton.Content = _liveOn ? "Stop Live View" : "Start Live View";
            _liveButton.IsEnabled = _liveOn || !_isShooting;
            if (!_liveOn) _picture.Image.Source = null;
            UpdatePicture();
        }
        else if (part == "focusStack")
        {
            _state = s;
            _isShooting = s.Str("phase") == "shooting";
            var marked = s.Int("markedOffset");
            _marking = marked != null;
            _liveButton.IsEnabled = _liveOn || !_isShooting;
            _moved.Text = marked is int m ? $"Moved {(m > 0 ? "+" : "")}{m} gaps" : "";
            var stepSize = s.Int("stepSize") ?? 12;
            var shotCount = s.Int("shotCount") ?? 10;
            _gapNote.Text = $"One gap is {stepSize} focus steps, the move between two shots.";
            _focusBar.IsHitTestVisible = !_isShooting;
            _focusBar.Opacity = _isShooting ? 0.5 : 1;
            foreach (var b in _nudges) b.IsEnabled = !_isShooting && !_marking;
            _markStart.Show(!_marking);
            _markEnd.Show(_marking);
            _cancelMark.Show(_marking);
            _markStart.IsEnabled = _markEnd.IsEnabled = _cancelMark.IsEnabled = !_isShooting;
            _steps.Value = stepSize;
            _shots.Value = shotCount;
            _direction.SelectedIndex = Math.Max(0, Array.IndexOf(Directions, s.Str("direction") ?? "farther"));
            _settle.Value = s.Num("settle") ?? 1;
            _settleText.Text = $"{_settle.Value:0.0} s";
            _span.Text = $"Covers {s.Int("span")} focus steps in {shotCount - 1} gaps. The ◀ ▶ gap buttons show one gap in live view.";
            var seriesEnabled = !(_marking && !_isShooting);
            foreach (var child in _series.Children.OfType<Control>()) child.IsEnabled = seriesEnabled;
            _settle.IsEnabled = seriesEnabled;
            _start.Show(!_isShooting);
            _stop.Show(_isShooting);
            _start.IsEnabled = _stop.IsEnabled = seriesEnabled;
            _message.Text = s.Str("message") ?? "";
            _message.Show(s.Str("message") != null);

            _folder = s.Str("folder");
            var files = s.Arr("files").Count();
            _result.Show(_folder != null && files > 0);
            if (_folder != null)
                _resultText.Text = $"{s.Int("shotsTaken")} shots in Focus Stacks\\{System.IO.Path.GetFileName(_folder.TrimEnd('\\', '/'))}";
            _returnFocus.IsEnabled = !_isShooting;
            var app = s.Str("stackAppName");
            var hasApp = s.Str("stackApp") != null;
            _openRaw.Content = $"Open RAW in {app}";
            _openJpeg.Content = $"Open JPEG in {app}";
            _openRaw.Show(hasApp && (s.Int("rawCount") ?? 0) > 0);
            _openJpeg.Show(hasApp && (s.Int("jpegCount") ?? 0) > 0);
            _openRaw.IsEnabled = _openJpeg.IsEnabled = !_isShooting;
            _chooseAnother.Show(hasApp);
            _chooseApp.Show(!hasApp);
            UpdatePicture();
        }
        _updating = false;
    }

    private void UpdatePicture()
    {
        var hasFrame = _liveOn && _picture.Image.Source != null;
        _picture.Show(hasFrame);
        var shooting = !hasFrame && _state is JsonElement s && s.Str("phase") == "shooting";
        _shooting.Show(shooting);
        _placeholder.Show(!hasFrame && !shooting);
        if (shooting && _state is JsonElement st)
        {
            int shot = st.Int("shot") ?? 1, of = Math.Max(1, st.Int("of") ?? 1);
            _shootingBar.Value = (double)(shot - 1) / of;
            _shootingText.Text = $"Shot {shot} of {of}";
        }
    }
}
