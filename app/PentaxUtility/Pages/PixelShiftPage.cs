// Pixel Shift, as the Mac's Tools/PixelShift/PixelShiftTool.swift: merges
// Pentax Pixel Shift photos into one full-colour 16-bit TIFF.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using PentaxUtility.Core;
using PentaxUtility.Ui;
using Windows.System;

namespace PentaxUtility.Pages;

public sealed class PixelShiftPage : ToolPage
{
    private readonly Grid _view = new() { RowSpacing = 10 };
    private readonly Button _shoot;
    private readonly CameraHeader _header;
    private readonly ProblemBanner _problem = new();
    private readonly CheckBox _showMotion;
    private readonly StackPanel _working = U.H(8);
    private readonly TextBlock _workingText = U.Callout();
    private readonly FittedPicture _picture = new();
    private readonly Grid _pictureBox = new() { MinHeight = 360, CornerRadius = new CornerRadius(6), Background = new SolidColorBrush(Windows.UI.Color.FromArgb(217, 0, 0, 0)) };
    private readonly TextBlock _placeholder = new() { Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(178, 255, 255, 255)), TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, Margin = new Thickness(30), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel _sourceRow = U.H(8);
    private readonly TextBlock _sourceName = U.Text("", 13);
    private readonly TextBlock _outputName = U.Text("", 13, secondary: true);
    private readonly Button _reveal;
    private readonly TextBlock _details = U.Caption();
    private readonly TextBlock _message = U.Callout();
    private readonly RadioButtons _motion = new() { MaxColumns = 4, ItemsSource = new[] { "Off", "Low", "Normal", "High" } };
    private readonly Slider _exposure = new() { Minimum = -2, Maximum = 3, StepFrequency = 0.1, Width = 220 };
    private readonly TextBlock _exposureText = U.Text("", 12, secondary: true, wrap: false);
    private readonly Button _resetExposure;
    private readonly CheckBox _autoMerge;
    private readonly Button _mergeAgain, _mergeFolder, _cancelBatch;
    private readonly ProgressBar _batch = new();
    private readonly TextBlock _changed = U.Caption("The settings changed since this picture was saved. Merge Again to save it with them.");
    private static readonly string[] Motions = { "off", "low", "normal", "high" };
    private string? _previewPath, _lastOutput;
    private bool _updating, _tethered, _hasPreview;
    private DispatcherTimer? _exposureTimer;

    public override string[] Parts => new[] { "pixelShift" };

    public PixelShiftPage()
    {
        _shoot = U.Button("Shoot", () =>
        {
            if (SessionInfo.LiveViewActive) SessionInfo.Send("liveView", new { on = false });
            SessionInfo.Send("takePhoto");
        }, accent: true, tip: "Takes a photo. With Pixel Shift Resolution on in the camera and Merge each new shot on here, the merged TIFF follows.");
        _shoot.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.Enter, Modifiers = VirtualKeyModifiers.Control });
        _header = new CameraHeader(_shoot);

        // Picture bar, picture and footer
        _showMotion = U.Check("Show movement", false, v => Send("pixelShift", "setShowMotion", new { value = v }),
            "Tints red the places filled from a single frame because something moved");
        _working.Children.Add(U.Spinner());
        _working.Children.Add(_workingText);
        _workingText.MaxLines = 1;
        var bar = U.Spread(_showMotion, _working);
        _pictureBox.Children.Add(_picture);
        _pictureBox.Children.Add(_placeholder);
        Drops.Accept(_pictureBox, Shell.RawTypes, paths => Send("pixelShift", "merge", new { paths }));
        _reveal = U.Button("Show in File Explorer", () => Shell.Reveal(_lastOutput));
        _reveal.FontSize = 12;
        _sourceRow.Children.Add(_sourceName);
        _sourceRow.Children.Add(_outputName);
        _sourceRow.Children.Add(_reveal);
        _message.Foreground = U.Orange;
        var left = new Grid { RowSpacing = 8 };
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.Children.Add(bar);
        Grid.SetRow(_pictureBox, 1);
        left.Children.Add(_pictureBox);
        var footer = U.V(4, _sourceRow, _details, _message);
        Grid.SetRow(footer, 2);
        left.Children.Add(footer);

        // Motion correction
        _motion.SelectionChanged += (_, _) => { if (!_updating && _motion.SelectedIndex >= 0) Send("pixelShift", "setMotion", new { value = Motions[_motion.SelectedIndex] }); };
        var motion = U.V(8, U.Heading("Motion correction"), _motion,
            U.Caption("Where something moved between the four frames, such as leaves or water, the picture is filled from the first frame alone, so it shows no colour fringes there. High catches smaller movement; Off merges everything, for a still subject on a tripod."));

        // Exposure: the preview follows the slider, sent a moment after it stops.
        _resetExposure = U.Button("Reset", () => { _exposure.Value = 0; });
        _resetExposure.FontSize = 12;
        _exposure.ValueChanged += (_, _) =>
        {
            _exposureText.Text = $"{_exposure.Value:+0.0;-0.0;+0.0} EV";
            _resetExposure.IsEnabled = Math.Abs(_exposure.Value) > 0.001;
            if (_updating) return;
            _exposureTimer ??= NewExposureTimer();
            _exposureTimer.Stop();
            _exposureTimer.Start();
        };
        var exposure = U.V(6, U.Spread(U.Heading("Exposure"), _resetExposure), U.H(8, _exposure, _exposureText),
            U.Caption("The TIFF keeps the camera's white balance and colour with no tone curve, so it can look flatter and darker than the camera's JPEG. The preview follows the slider; Merge Again saves with it."));

        // Saving
        _autoMerge = U.Check("Merge each new shot", true, v => Send("pixelShift", "setAutoMerge", new { value = v }));
        _mergeAgain = U.Button("Merge Again", () => Send("pixelShift", "mergeAgain"));
        _mergeFolder = U.Button("Merge Folder…", ChooseFolder);
        _cancelBatch = U.Button("Stop", () => Send("pixelShift", "cancelBatch"));
        _changed.Foreground = U.Accent;
        var saving = U.V(8, U.Heading("Saving"), _autoMerge,
            U.H(8, _mergeAgain, U.Button("Merge File…", ChooseFiles), _mergeFolder, _cancelBatch),
            _batch, _changed,
            U.Caption("Merged pictures are saved as 16-bit TIFF files in a Pixel Shift folder beside each RAW file, named like IMGP1234-pixelshift.tif. A K-1 picture is about 200 MB. Merging a file again replaces its TIFF."));

        var tips = new Expander
        {
            Header = "Shooting tips", IsExpanded = true, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Content = U.V(4,
                U.Caption("• Turn on Pixel Shift Resolution in the camera's shooting menu, and shoot RAW (PEF or DNG)."),
                U.Caption("• Use a sturdy tripod and the self-timer or the Shoot button here. The camera takes four frames, so anything that moves will need motion correction."),
                U.Caption("• The merged TIFF has no demosaicing: each pixel has its own red, green and blue, so fine detail and colour are cleaner than in a single shot.")),
        };

        var side = new ScrollViewer { Content = U.V(16, motion, exposure, saving, tips), Padding = new Thickness(0, 0, 6, 0), Width = 310 };
        var body = new Grid { ColumnSpacing = 14 };
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.Children.Add(left);
        Grid.SetColumn(side, 1);
        body.Children.Add(side);

        _view.Padding = new Thickness(18);
        _view.MinWidth = 760;
        _view.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _view.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _view.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _view.Children.Add(_header);
        Grid.SetRow(_problem, 1);
        _view.Children.Add(_problem);
        Grid.SetRow(body, 2);
        _view.Children.Add(body);
        UpdatePlaceholder();
    }

    public override UIElement View => _view;

    private DispatcherTimer NewExposureTimer()
    {
        var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(150) };
        t.Tick += (_, _) => { t.Stop(); Send("pixelShift", "setExposure", new { value = Math.Round(_exposure.Value, 1) }); };
        return t;
    }

    // As the Mac view's onAppear and onDisappear: the engine only merges new
    // shots into the preview while the tool is on screen.
    public override void Shown() => Send("pixelShift", "visible", new { value = true });
    public override void Hidden() => Send("pixelShift", "visible", new { value = false });

    private async void ChooseFiles()
    {
        var paths = await Shell.PickFiles(Shell.RawTypes, true);
        if (paths.Count > 0) Send("pixelShift", "merge", new { paths });
    }

    private async void ChooseFolder()
    {
        var path = await Shell.PickFolder();
        if (path != null) Send("pixelShift", "mergeFolder", new { path });
    }

    private void UpdatePlaceholder()
    {
        _placeholder.Text = _tethered
            ? "Turn on Pixel Shift Resolution in the camera and shoot, or drop a Pixel Shift PEF or DNG file here."
            : "Drop a Pixel Shift PEF or DNG file here, or connect the camera to merge each shot as it is taken.";
        _placeholder.Show(!_hasPreview);
        _picture.Show(_hasPreview);
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _tethered = s.Bool("isTethered");
            _shoot.Show(_tethered);
            UpdatePlaceholder();
        }
        else if (part == "pixelShift")
        {
            var path = s.Str("previewPath");
            if (path != _previewPath)
            {
                _previewPath = path;
                var bitmap = U.Bitmap(path);
                _picture.Image.Source = bitmap;
                if (bitmap != null) bitmap.ImageOpened += (_, _) => _picture.SetAspect((double)bitmap.PixelWidth / Math.Max(1, bitmap.PixelHeight));
            }
            _hasPreview = path != null;
            UpdatePlaceholder();
            _showMotion.SetQuietly(s.Bool("showMotion"));
            _showMotion.IsEnabled = _hasPreview && !s.Bool("savedWithoutMotion");
            var working = s.Str("working");
            int total = s.Int("batchTotal") ?? 0, done = s.Int("batchDone") ?? 0;
            _working.Show(working != null);
            if (working != null) _workingText.Text = total > 0 ? $"Merging {done + 1} of {total}: {working}" : $"Merging {working}…";
            var source = s.Str("lastSource");
            _lastOutput = s.Str("lastOutput");
            _sourceRow.Show(source != null);
            _sourceName.Text = source != null ? System.IO.Path.GetFileName(source) : "";
            _outputName.Text = _lastOutput != null ? "→ " + System.IO.Path.GetFileName(_lastOutput) : "";
            _outputName.Show(_lastOutput != null);
            _reveal.Show(_lastOutput != null);
            _details.Text = s.Str("details") ?? "";
            _details.Show(s.Str("details") != null);
            _message.Text = s.Str("message") ?? "";
            _message.Show(s.Str("message") != null);
            _motion.SelectedIndex = Math.Max(0, Array.IndexOf(Motions, s.Str("motion") ?? "normal"));
            if (_exposureTimer?.IsEnabled != true) _exposure.Value = s.Num("exposure") ?? 0;
            _exposureText.Text = $"{_exposure.Value:+0.0;-0.0;+0.0} EV";
            _resetExposure.IsEnabled = Math.Abs(_exposure.Value) > 0.001;
            _autoMerge.SetQuietly(s.Bool("autoMerge"));
            _mergeAgain.IsEnabled = source != null && !s.Bool("busy");
            _mergeFolder.IsEnabled = total == 0;
            _cancelBatch.Show(total > 0);
            _batch.Show(total > 0);
            _batch.Maximum = Math.Max(1, total);
            _batch.Value = done;
            _changed.Show(s.Bool("settingsChanged"));
        }
        _updating = false;
    }
}
