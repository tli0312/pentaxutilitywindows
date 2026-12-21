// Pieces several tool screens use: a warning box, a drop area, a history
// list with Show and Delete, and a map of spots on the frame.

using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;

namespace PentaxUtility.Ui;

public static class Common
{
    public static Grid Warning(string text)
    {
        var g = new Grid { ColumnSpacing = 8 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var icon = new FontIcon { Glyph = "\uE7BA", Foreground = U.Orange, FontSize = 15, VerticalAlignment = VerticalAlignment.Top };
        g.Children.Add(icon);
        var t = U.Text(text, 13);
        Grid.SetColumn(t, 1);
        g.Children.Add(t);
        var outer = new Grid();
        outer.Children.Add(new Border { Padding = new Thickness(8), CornerRadius = new CornerRadius(8), Background = U.OrangeTint, Child = g });
        return outer;
    }

    /// A dashed box that takes dropped files and shows a line of text.
    public static Grid DropArea(UIElement content, IEnumerable<string>? types, Action<List<string>> dropped, bool folders = false)
    {
        var rect = new Rectangle
        {
            Stroke = U.Secondary, StrokeThickness = 1, StrokeDashArray = new DoubleCollection { 5, 4 }, RadiusX = 8, RadiusY = 8, Opacity = 0.5,
        };
        var g = new Grid { MinHeight = 44, Background = new SolidColorBrush(Colors.Transparent) };
        g.Children.Add(rect);
        if (content is FrameworkElement f) { f.Margin = new Thickness(10, 8, 10, 8); f.VerticalAlignment = VerticalAlignment.Center; }
        g.Children.Add(content);
        Drops.Accept(g, types, dropped, folders);
        return g;
    }

    public static string When(DateTime? date) => date?.ToString("MMM d, yyyy, h:mm tt") ?? "";

    public static string ShortWhen(DateTime? date) => date?.ToString("MMM d, yyyy 'at' h:mm tt") ?? "";

    /// Rows of saved checks with Show and a delete button.
    public static void History(StackPanel panel, IEnumerable<JsonElement> rows, string emptyText, string part,
        Func<JsonElement, string> camera, Func<JsonElement, string> summary)
    {
        panel.Children.Clear();
        var list = rows.ToList();
        if (list.Count == 0)
        {
            panel.Children.Add(U.Text(emptyText, secondary: true));
            return;
        }
        foreach (var r in list)
        {
            var id = r.Str("id");
            var g = new Grid { ColumnSpacing = 10 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(170) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(120) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var cells = new UIElement[]
            {
                U.Text(When(r.Date("date")), 13, wrap: false),
                U.Text(camera(r), 13, wrap: false),
                U.Text(summary(r), 13, secondary: true, wrap: false),
                U.H(2, U.Button("Show", () => CoreHub.Shared.Send(part, "show", new { id })),
                    U.Borderless("\uE74D", () => CoreHub.Shared.Send(part, "delete", new { id }), "Delete this check from the history")),
            };
            for (int i = 0; i < cells.Length; i++)
            {
                Grid.SetColumn((FrameworkElement)cells[i], i);
                ((FrameworkElement)cells[i]).VerticalAlignment = VerticalAlignment.Center;
                g.Children.Add(cells[i]);
            }
            panel.Children.Add(g);
        }
    }

    public static StackPanel Legend(params (Brush color, string text)[] items)
    {
        var row = U.H(14);
        foreach (var (color, text) in items) row.Children.Add(U.H(4, U.Dot(color, 8), U.Caption(text)));
        return row;
    }
}

/// The frame drawn small with a mark at each spot, kept at the frame's shape.
public sealed class SpotMap : Grid
{
    public sealed record Spot(double X, double Y, double Radius, Brush Fill, bool Hollow = false);
    private readonly Canvas _canvas = new();
    private double _w = 3, _h = 2;
    private List<Spot> _spots = new();

    public SpotMap(double maxWidth = 760)
    {
        MaxWidth = maxWidth;
        HorizontalAlignment = HorizontalAlignment.Left;
        _canvas.Background = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 20, 20, 20));
        Children.Add(new Border { CornerRadius = new CornerRadius(6), Child = _canvas });
        SizeChanged += (_, _) => Redraw();
    }

    public Image? Picture { get; set; }

    public void Set(double width, double height, List<Spot> spots)
    {
        _w = Math.Max(1, width);
        _h = Math.Max(1, height);
        _spots = spots;
        InvalidateMeasure();
        Redraw();
    }

    // The map's canvas has no size of its own, so the map takes the width it
    // is given (up to MaxWidth) and the frame's shape for its height.
    protected override Windows.Foundation.Size MeasureOverride(Windows.Foundation.Size available)
    {
        var w = Sizing.Width(available.Width, MaxWidth);
        var size = new Windows.Foundation.Size(w, w * _h / _w);
        base.MeasureOverride(size);
        return size;
    }

    private void Redraw()
    {
        double w = ActualWidth;
        if (w <= 0) return;
        double h = w * _h / _w;
        _canvas.Width = w;
        _canvas.Height = h;
        _canvas.Children.Clear();
        if (Picture != null)
        {
            Picture.Width = w;
            Picture.Height = h;
            Picture.Stretch = Stretch.Fill;
            _canvas.Children.Add(Picture);
        }
        foreach (var s in _spots)
        {
            double cx = (s.X + 0.5) / _w * w, cy = (s.Y + 0.5) / _h * h, r = s.Radius;
            var e = new Ellipse { Width = r * 2, Height = r * 2 };
            if (s.Hollow) { e.Stroke = s.Fill; e.StrokeThickness = 1; } else e.Fill = s.Fill;
            Canvas.SetLeft(e, cx - r);
            Canvas.SetTop(e, cy - r);
            _canvas.Children.Add(e);
        }
    }
}

/// Sizes for controls that draw on a canvas, which has no size of its own.
public static class Sizing
{
    /// The width given, up to the control's MaxWidth, or a fallback where
    /// the width given has no limit.
    public static double Width(double available, double maxWidth, double fallback = 600)
    {
        var w = double.IsInfinity(available) || double.IsNaN(available) ? fallback : available;
        if (!double.IsInfinity(maxWidth) && !double.IsNaN(maxWidth)) w = Math.Min(w, maxWidth);
        return Math.Max(0, w);
    }
}
