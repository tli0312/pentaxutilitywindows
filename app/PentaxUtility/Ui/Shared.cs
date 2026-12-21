// The parts the tools share, as in the Mac's App/SharedViews.swift: the
// camera header, the problem banner, the "needs control mode" notice and the
// menus of exposure values.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using PentaxUtility.Core;

namespace PentaxUtility.Ui;

public static class SessionInfo
{
    public static JsonElement? State => CoreHub.Shared.State("session");
    public static string Mode => State.Str("mode") ?? "searching";
    public static bool IsTethered => State.Bool("isTethered");
    public static bool CanShoot => State.Bool("canShoot");
    public static bool HasCamera => State.Bool("hasCamera");
    public static bool LiveViewActive => State.Bool("liveViewActive");
    public static JsonElement? Settings => State.Get("settings");
    public static string Folder => Settings.Str("folderPath") ?? "";

    public static Brush StatusColor(string mode) => mode switch
    {
        "tethered" => U.Green,
        "basic" => U.Yellow,
        "connecting" => U.Orange,
        _ => U.Gray,
    };

    public static void Send(string action, object? args = null) => CoreHub.Shared.Send("session", action, args);

    /// Changes one or more settings.
    public static void Set(object values) => CoreHub.Shared.Send("session", "settings", values);

    public static async void ChooseFolder()
    {
        var folder = await Shell.PickFolder();
        if (folder != null) Set(new { folderPath = folder });
    }
}

/// The camera's name and connection state at the top of a tool.
public sealed class CameraHeader : Grid
{
    private readonly Microsoft.UI.Xaml.Shapes.Ellipse _dot = U.Dot(U.Gray);
    private readonly TextBlock _name = U.Title("No camera");
    private readonly TextBlock _status = U.Callout();

    public CameraHeader(UIElement? trailing = null)
    {
        ColumnSpacing = 10;
        ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _dot.VerticalAlignment = VerticalAlignment.Center;
        Children.Add(_dot);
        var text = U.V(2, _name, _status);
        _status.MaxLines = 3;
        SetColumn(text, 1);
        Children.Add(text);
        if (trailing is FrameworkElement t)
        {
            t.VerticalAlignment = VerticalAlignment.Center;
            SetColumn(t, 2);
            Children.Add(t);
        }
    }

    public string? ExtraStatus { get; set; }

    public void Update(JsonElement? s)
    {
        _dot.Fill = SessionInfo.StatusColor(s.Str("mode") ?? "searching");
        _name.Text = s.Get("camera").Str("displayName") ?? "No camera";
        _status.Text = ExtraStatus == null ? s.Str("statusText") ?? "" : ExtraStatus;
    }
}

/// The current problem, with a button to dismiss it.
public sealed class ProblemBanner : Grid
{
    private readonly TextBlock _text = U.Text("", 13, select: true);
    private readonly Button _discard;

    public ProblemBanner(bool offerDiscard = false)
    {
        var border = new Border { Padding = new Thickness(10), CornerRadius = new CornerRadius(8), Background = U.OrangeTint };
        Children.Add(border);
        _discard = U.Button("Discard Stuck Photo", () => SessionInfo.Send("discardStuckPhoto"));
        _discard.Collapse(!offerDiscard);
        _offerDiscard = offerDiscard;
        var icon = new FontIcon { Glyph = "\uE7BA", Foreground = U.Orange, FontSize = 16 };
        var close = U.Borderless("\uE711", () => SessionInfo.Send("dismissProblem"), "Dismiss");
        var g = new Grid { ColumnSpacing = 8 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.Children.Add(icon);
        Grid.SetColumn(_text, 1);
        g.Children.Add(_text);
        var right = U.H(6, _discard, close);
        Grid.SetColumn(right, 2);
        g.Children.Add(right);
        border.Child = g;
        Visibility = Visibility.Collapsed;
    }

    private readonly bool _offerDiscard;

    public void Update(JsonElement? s)
    {
        var problem = s.Str("problem");
        this.Show(problem != null);
        _text.Text = problem ?? "";
        _discard.Show(_offerDiscard && s.Bool("stuckPhoto"));
    }
}

/// Shown by a tool that needs Pentax control mode when it isn't active.
public sealed class NeedsControlMode : StackPanel
{
    private readonly string _what;
    private readonly TextBlock _title = U.Text("", 17, bold: true);
    private readonly TextBlock _detail = U.Callout();
    private readonly Button _reconnect = U.Button("Reconnect", () => SessionInfo.Send("reconnect"));

    public NeedsControlMode(string what)
    {
        _what = what;
        Spacing = 10;
        Padding = new Thickness(30);
        HorizontalAlignment = HorizontalAlignment.Center;
        VerticalAlignment = VerticalAlignment.Center;
        Children.Add(new FontIcon { Glyph = "\uE839", FontSize = 34, Foreground = U.Secondary });
        _title.HorizontalAlignment = HorizontalAlignment.Center;
        _detail.TextAlignment = TextAlignment.Center;
        _detail.MaxWidth = 440;
        Children.Add(_title);
        Children.Add(_detail);
        _reconnect.HorizontalAlignment = HorizontalAlignment.Center;
        Children.Add(_reconnect);
    }

    public void Update(JsonElement? s)
    {
        var mode = s.Str("mode") ?? "searching";
        _title.Text = mode switch
        {
            "searching" => "No camera connected",
            "connecting" => "Connecting…",
            "basic" => $"{_what} needs Pentax control mode",
            "stopped" => "Not connected",
            _ => _what,
        };
        _detail.Text = mode switch
        {
            "searching" => "Connect a K-1, K-1 Mark II, KP or K-3 Mark III by USB, with USB set to PTP (MTP) in the camera's menu.",
            "basic" => s.Get("camera").Str("modelName") == null
                ? "PentaxUtility can't control this camera over USB, so this tool isn't available with it. Camera Info can still read its battery, memory cards and clock, and the tools that take photo files work with its photos."
                : "The camera is connected in basic mode, which can shoot and download but not do this. Check that the camera shows its normal shooting screen, then choose Reconnect.",
            _ => "Choose Reconnect, or unplug the camera and plug it in again.",
        };
        _reconnect.Show(mode == "basic" || mode == "stopped");
    }
}

/// A menu of the values the camera says a setting accepts.
public sealed class ControlPicker : Grid
{
    private readonly ComboBox _box = new() { MinWidth = 110 };
    private readonly TextBlock _fixed = U.Text("", secondary: true);
    private long[] _values = Array.Empty<long>();
    private bool _updating;
    public int Code { get; private set; }

    public ControlPicker(double width = 160)
    {
        _box.Width = width;
        Children.Add(_box);
        Children.Add(_fixed);
        _box.SelectionChanged += (_, _) =>
        {
            if (_updating || _box.SelectedIndex < 0 || _box.SelectedIndex >= _values.Length) return;
            SessionInfo.Send("setControl", new { code = Code, value = _values[_box.SelectedIndex] });
        };
    }

    public void Update(JsonElement control)
    {
        Code = control.Int("code") ?? 0;
        var allowed = control.Arr("allowed").Select(v => v.GetInt64()).ToList();
        var labels = control.Arr("labels").Select(v => v.GetString() ?? "").ToList();
        var current = control.Long("current") ?? 0;
        var currentLabel = control.Str("currentLabel") ?? "";
        if (allowed.Count <= 1)
        {
            _box.Visibility = Visibility.Collapsed;
            _fixed.Visibility = Visibility.Visible;
            _fixed.Text = currentLabel;
            return;
        }
        _box.Visibility = Visibility.Visible;
        _fixed.Visibility = Visibility.Collapsed;
        var items = new List<string>();
        var values = new List<long>();
        if (!allowed.Contains(current)) { items.Add(currentLabel); values.Add(current); }
        for (int i = 0; i < allowed.Count; i++) { items.Add(i < labels.Count ? labels[i] : allowed[i].ToString()); values.Add(allowed[i]); }
        _updating = true;
        if (!values.SequenceEqual(_values))
        {
            _values = values.ToArray();
            _box.ItemsSource = items;
        }
        _box.SelectedIndex = Array.IndexOf(_values, current);
        _box.IsEnabled = control.Bool("changeable");
        _updating = false;
    }
}

/// A row of exposure menus for the controls a tool shows.
public sealed class ControlsRow : StackPanel
{
    private readonly Func<string, bool> _which;
    private readonly double _width;
    private readonly Dictionary<int, (StackPanel row, ControlPicker picker)> _pickers = new();

    public ControlsRow(Func<string, bool> which, double width = 110)
    {
        _which = which;
        _width = width;
        Orientation = Orientation.Horizontal;
        Spacing = 14;
    }

    public void Update(JsonElement? s)
    {
        var controls = s.Arr("controls").Where(c => _which(c.Str("kind") ?? "")).ToList();
        var codes = controls.Select(c => c.Int("code") ?? 0).ToList();
        if (!codes.SequenceEqual(_pickers.Keys))
        {
            Children.Clear();
            _pickers.Clear();
            foreach (var c in controls)
            {
                var picker = new ControlPicker(_width);
                var row = U.H(6, U.Text(c.Str("title") ?? ""), picker);
                _pickers[c.Int("code") ?? 0] = (row, picker);
                Children.Add(row);
            }
        }
        foreach (var c in controls) _pickers[c.Int("code") ?? 0].picker.Update(c);
    }
}
