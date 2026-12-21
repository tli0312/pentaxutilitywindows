// Camera Health Log, as the Mac's Tools/HealthLog/HealthLogTool.swift.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PentaxUtility.Core;
using PentaxUtility.Ui;

namespace PentaxUtility.Pages;

public sealed class HealthLogPage : ToolPage
{
    private readonly ScrollViewer _view;
    private readonly CameraHeader _header = new();
    private readonly ProblemBanner _problem = new();
    private readonly TextBlock _empty = U.Text("Nothing yet. Connect a camera and take a photo, read Camera Info, or add a photo below.", secondary: true);
    private readonly ComboBox _bodies = new() { MinWidth = 260, MaxWidth = 520 };
    private readonly StackPanel _bodySection = U.V(6);
    private readonly StackPanel _summary = U.V(8);
    private readonly Button _readCamera;
    private readonly ProgressRing _reading = U.Spinner();
    private readonly Button _export;
    private readonly Button _exportAll;
    private readonly ProgressRing _readingPhoto = U.Spinner();
    private readonly TextBlock _dropText = U.Text("", secondary: true);
    private readonly TextBlock _message = U.Text("");
    private readonly StackPanel _history = U.V(4);
    private readonly TextBlock _historyNote = U.Caption();
    private List<string> _bodyKeys = new();
    private bool _updating;
    private string _key = "";
    private JsonElement? _state;

    public override string[] Parts => new[] { "healthLog" };

    public HealthLogPage()
    {
        _message.Foreground = U.Orange;
        _bodies.SelectionChanged += (_, _) =>
        {
            if (_updating || _bodies.SelectedIndex < 0 || _bodies.SelectedIndex >= _bodyKeys.Count) return;
            Send("healthLog", "select", new { key = _bodyKeys[_bodies.SelectedIndex] });
        };
        _readCamera = U.IconButton("\uE72C", () => Send("healthLog", "readCamera"), "Reads the firmware and battery level from the connected camera", "Read Camera Now");
        _export = U.Button("Export CSV…", () => Export(false), tip: "Saves this camera's history as a CSV file");
        _exportAll = U.Button("Export All Cameras…", () => Export(true));
        var add = U.V(8,
            U.Spread(U.H(12, _readCamera, _reading, U.Button("Add a Photo…", AddPhoto, tip: "Reads the shutter count and temperature from a photo")),
                U.H(12, _export, _exportAll)),
            Common.DropArea(U.H(8, _readingPhoto, _dropText), Shell.PhotoTypes, paths =>
            {
                foreach (var p in paths) Send("healthLog", "addPhoto", new { path = p });
            }),
            _message);
        var history = U.V(6, U.Spread(U.Heading("History"), _historyNote), _history);
        _view = U.Scroll(U.V(18, _header, _problem,
            U.Callout("A running history of each camera body, built as you use the app: the firmware when it connects, the battery level when Camera Info is read, the shutter count and temperature from the first photo of each session, and the results of Hot Pixel and Dust checks."),
            _empty, _bodies, _bodySection, _summary, add, history,
            U.Caption("Kept on this PC only, one history per camera body. Two bodies of the same model are told apart by a code made from the serial number with a key that stays on this PC; the serial number itself isn't saved. The shutter count is the one the camera writes into each photo; it doesn't count live view and may be reset by a service.")));
    }

    public override UIElement View => _view;

    private async void AddPhoto()
    {
        foreach (var f in await Shell.PickFiles(Shell.PhotoTypes, true)) Send("healthLog", "addPhoto", new { path = f });
    }

    private async void Export(bool all)
    {
        var name = all ? "All cameras" : _state.Str("name") ?? "Camera";
        var path = await Shell.SaveFile($"{name} health log", "CSV", ".csv");
        if (path == null) return;
        Send("healthLog", "export", all ? new { path, key = (string?)null } : new { path, key = _state.Str("selectedKey") });
    }

    public override void Update(string part, JsonElement s)
    {
        _updating = true;
        if (part == "session")
        {
            _header.Update(s);
            _problem.Update(s);
            _readCamera.IsEnabled = s.Get("camera") != null && !s.Bool("readingCameraInfo");
            _reading.Show(s.Bool("readingCameraInfo"));
        }
        else if (part == "healthLog")
        {
            _state = s;
            var bodies = s.Arr("bodies").ToList();
            _empty.Show(bodies.Count == 0);
            _summary.Show(bodies.Count > 0);
            _bodySection.Show(bodies.Count > 0);
            _bodies.Show(bodies.Count > 1);
            var keys = bodies.Select(b => b.Str("key") ?? "").ToList();
            if (!keys.SequenceEqual(_bodyKeys) || bodies.Count != _bodies.Items.Count)
            {
                _bodyKeys = keys;
                _bodies.ItemsSource = bodies.Select(b => b.Str("name") ?? "").ToList();
            }
            var selected = s.Str("selectedKey") ?? "";
            _bodies.SelectedIndex = _bodyKeys.IndexOf(selected);
            var key = s.GetRawText();
            if (key != _key)
            {
                _key = key;
                UpdateBody(s, bodies.FirstOrDefault(b => b.Str("key") == selected));
                UpdateSummary(s);
                UpdateHistory(s);
            }
            var rows = s.Arr("rows").Count();
            _export.IsEnabled = rows > 0;
            _exportAll.IsEnabled = bodies.Count >= 2;
            var reading = s.Str("readingPhoto");
            _readingPhoto.Show(reading != null);
            _dropText.Text = reading != null ? $"Reading {reading}…" : "Drop a PEF, DNG or JPEG here to add its shutter count and temperature.";
            _message.Show(s.Str("message") != null);
            _message.Text = s.Str("message") ?? "";
        }
        _updating = false;
    }

    private void UpdateBody(JsonElement s, JsonElement body)
    {
        _bodySection.Children.Clear();
        if (body.ValueKind != JsonValueKind.Object || body.Str("bodyID") is not string id) return;
        var idText = U.Text($"Body {id}", 12, secondary: true, mono: true);
        ToolTipService.SetToolTip(idText, "Made from the camera's serial number with a key kept on this PC. The serial number isn't saved.");
        var rename = new HyperlinkButton { Content = body.Str("nickname") == null ? "Name This Camera…" : "Rename…" };
        rename.Click += (_, _) => Rename(id, body.Str("nickname") ?? "");
        _bodySection.Children.Add(U.H(10, idText, rename));
        if (s.Get("olderHistory") is JsonElement older)
        {
            var choices = older.Arr("bodies").ToList();
            var box = new ComboBox { Header = "History from before 0.9.6 belongs to", MaxWidth = 420, ItemsSource = choices.Select(c => c.Str("name")).ToList() };
            box.SelectedIndex = choices.FindIndex(c => c.Str("bodyID") == older.Str("owner"));
            box.SelectionChanged += (_, _) =>
            {
                if (_updating || box.SelectedIndex < 0) return;
                Send("healthLog", "setOlderHistoryOwner", new { id = choices[box.SelectedIndex].Str("bodyID") });
            };
            _bodySection.Children.Add(box);
            _bodySection.Children.Add(U.Caption("Earlier versions kept one history per model, so those readings can't tell your bodies apart. They go with the body you pick here."));
        }
    }

    private async void Rename(string id, string current)
    {
        var box = new TextBox { Text = current, PlaceholderText = "Like Main K-1" };
        var dialog = new ContentDialog
        {
            Title = "Name this camera",
            Content = U.V(8, U.Text("The name shows in the Health Log, Hot Pixel Check and Sensor Dust Check. Leave it empty to go back to the model name.", 13), box),
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = _view.XamlRoot,
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary) Send("healthLog", "rename", new { id, name = box.Text });
    }

    private void UpdateSummary(JsonElement s)
    {
        _summary.Children.Clear();
        _summary.Children.Add(U.Heading(s.Str("name") ?? "Camera"));
        var g = new Grid { ColumnSpacing = 16, RowSpacing = 8 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        int r = 0;
        foreach (var row in s.Arr("summary"))
        {
            g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var title = U.Text(row.Str("title") ?? "", secondary: true);
            var value = row.Str("value") is string v ? U.Text(v, bold: true) : U.Text("—", secondary: true);
            var note = U.Callout(row.Str("note") ?? "");
            var cells = new FrameworkElement[] { title, value, note };
            for (int c = 0; c < 3; c++) { Grid.SetRow(cells[c], r); Grid.SetColumn(cells[c], c); g.Children.Add(cells[c]); }
            r++;
        }
        _summary.Children.Add(g);
    }

    private void UpdateHistory(JsonElement s)
    {
        _history.Children.Clear();
        var rows = s.Arr("rows").ToList();
        _historyNote.Show(rows.Count > 200);
        _historyNote.Text = $"Newest 200 of {rows.Count} shown; the CSV has them all.";
        if (rows.Count == 0) { _history.Children.Add(U.Text("Readings are added here as they come in.", secondary: true)); return; }
        foreach (var e in Enumerable.Reverse(rows).Take(200))
        {
            var g = new Grid { ColumnSpacing = 10 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(170) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(120) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var id = e.Str("id");
            UIElement end = e.Bool("deletable")
                ? U.Borderless("\uE74D", () => Send("healthLog", "delete", new { id }), "Delete this row from the health log")
                : U.Caption($"Kept in {e.Str("sourceTitle")}");
            var cells = new UIElement[]
            {
                U.Text(Common.When(e.Date("date")), 13, wrap: false), U.Text(e.Str("sourceTitle") ?? "", 13, wrap: false),
                U.Text(e.Str("line") ?? "", 13, wrap: false), U.Text(e.Str("detail") ?? "", 13, secondary: true, wrap: false), end,
            };
            for (int i = 0; i < cells.Length; i++)
            {
                Grid.SetColumn((FrameworkElement)cells[i], i);
                ((FrameworkElement)cells[i]).VerticalAlignment = VerticalAlignment.Center;
                g.Children.Add(cells[i]);
            }
            _history.Children.Add(g);
        }
    }
}
