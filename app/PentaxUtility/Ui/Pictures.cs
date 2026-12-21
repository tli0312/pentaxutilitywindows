// Drawing helpers shared by the tools: a live view frame with its grid,
// peaking and focus point, a histogram, and a simple line chart.

using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using PentaxUtility.Core;
using Windows.Foundation;

namespace PentaxUtility.Ui;

/// A picture kept at its own aspect ratio inside the space it gets, with
/// overlays drawn in the picture's own 0-to-1 coordinates.
public class FittedPicture : Grid
{
    public readonly Image Image = new() { Stretch = Stretch.Fill };
    public readonly Canvas Overlay = new();
    private readonly Grid _frame = new();
    private double _aspect = 1.5;
    public event Action<double, double>? Clicked;

    public FittedPicture()
    {
        Background = new SolidColorBrush(Colors.Black);
        CornerRadius = new CornerRadius(6);
        _frame.Children.Add(Image);
        _frame.Children.Add(Overlay);
        _frame.HorizontalAlignment = HorizontalAlignment.Center;
        _frame.VerticalAlignment = VerticalAlignment.Center;
        Children.Add(_frame);
        SizeChanged += (_, _) => Layout();
        _frame.PointerPressed += (_, e) =>
        {
            var p = e.GetCurrentPoint(_frame).Position;
            if (_frame.ActualWidth > 0 && _frame.ActualHeight > 0)
                Clicked?.Invoke(Math.Clamp(p.X / _frame.ActualWidth, 0, 1), Math.Clamp(p.Y / _frame.ActualHeight, 0, 1));
        };
    }

    public double FrameWidth => _frame.Width;
    public double FrameHeight => _frame.Height;

    public void SetAspect(double aspect)
    {
        if (aspect <= 0 || Math.Abs(aspect - _aspect) < 0.001) return;
        _aspect = aspect;
        InvalidateMeasure();
        Layout();
    }

    // The picture takes the width it is given (up to MaxWidth). Its height is
    // the Height set on it, the height given in a grid cell, or else the
    // picture's own shape, so it also shows in a stack of controls.
    protected override Size MeasureOverride(Size available)
    {
        var w = Sizing.Width(available.Width, MaxWidth);
        double h = !double.IsNaN(Height) ? Height
            : !double.IsInfinity(available.Height) ? available.Height
            : w / _aspect;
        if (!double.IsInfinity(MaxHeight)) h = Math.Min(h, MaxHeight);
        h = Math.Max(h, MinHeight);
        var size = new Size(w, h);
        base.MeasureOverride(size);
        return size;
    }

    public event Action? Laid;

    private void Layout()
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        double fw = w, fh = w / _aspect;
        if (fh > h) { fh = h; fw = h * _aspect; }
        _frame.Width = fw;
        _frame.Height = fh;
        Overlay.Width = fw;
        Overlay.Height = fh;
        Laid?.Invoke();
    }
}

public static class Draw
{
    public static void Grid(Canvas canvas, string kind, double w, double h)
    {
        int divisions = kind == "thirds" ? 3 : kind == "fine" ? 6 : 0;
        var brush = new SolidColorBrush(Windows.UI.Color.FromArgb(115, 255, 255, 255));
        for (int i = 1; i < divisions; i++)
        {
            double x = w * i / divisions, y = h * i / divisions;
            canvas.Children.Add(new Line { X1 = x, Y1 = 0, X2 = x, Y2 = h, Stroke = brush, StrokeThickness = 0.7 });
            canvas.Children.Add(new Line { X1 = 0, Y1 = y, X2 = w, Y2 = y, Stroke = brush, StrokeThickness = 0.7 });
        }
    }

    public static void FocusPoint(Canvas canvas, double x, double y)
    {
        var outer = new Rectangle { Width = 44, Height = 30, Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(153, 0, 0, 0)), StrokeThickness = 3 };
        var inner = new Rectangle { Width = 44, Height = 30, Stroke = new SolidColorBrush(Colors.Yellow), StrokeThickness = 1.5 };
        foreach (var r in new[] { outer, inner })
        {
            Canvas.SetLeft(r, x - 22);
            Canvas.SetTop(r, y - 15);
            canvas.Children.Add(r);
        }
    }

    /// Brightness as a filled shape, with red, green and blue as lines, as the Mac draws it.
    public static Canvas Histogram(JsonElement h, double width = 220, double height = 110)
    {
        var canvas = new Canvas { Width = width, Height = height, Background = new SolidColorBrush(Windows.UI.Color.FromArgb(191, 0, 0, 0)) };
        int[] Bins(string name) => h.Arr(name).Select(v => v.GetInt32()).ToArray();
        var luma = Bins("luma");
        if (luma.Length < 3) return canvas;
        double peak = Math.Max(1, luma.Skip(1).Take(luma.Length - 2).DefaultIfEmpty(1).Max());
        PointCollection Points(int[] bins, bool filled)
        {
            var pts = new PointCollection { new Point(0, height) };
            double step = width / 255;
            for (int i = 0; i < bins.Length; i++)
                pts.Add(new Point(i * step, height - Math.Min(1, bins[i] / peak) * height));
            if (filled) pts.Add(new Point(width, height));
            return pts;
        }
        canvas.Children.Add(new Polygon { Points = Points(luma, true), Fill = new SolidColorBrush(Windows.UI.Color.FromArgb(89, 255, 255, 255)) });
        canvas.Children.Add(new Polyline { Points = Points(Bins("red"), false), Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(204, 255, 59, 48)), StrokeThickness = 1 });
        canvas.Children.Add(new Polyline { Points = Points(Bins("green"), false), Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(204, 52, 199, 89)), StrokeThickness = 1 });
        canvas.Children.Add(new Polyline { Points = Points(Bins("blue"), false), Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(230, 10, 132, 255)), StrokeThickness = 1 });
        return canvas;
    }
}

/// A small line chart with points, axes labelled at the ends, for Star Focus,
/// AF Fine-Tune, Lens Test and Camera Health Log.
public sealed class LineChart : Canvas
{
    public sealed class Series
    {
        public string Name = "";
        public Brush Brush = U.Blue;
        public List<(double x, double y)> Points = new();
        public bool Dots = true;
        public bool Line = true;
    }

    public string? XLabel { get; set; }
    public string? YLabel { get; set; }
    public Func<double, string> XFormat { get; set; } = v => v.ToString("0.##");
    public Func<double, string> YFormat { get; set; } = v => v.ToString("0.##");
    public double? MarkX { get; set; }
    public bool YFromZero { get; set; }
    private List<Series> _series = new();

    public LineChart(double height = 180)
    {
        Height = height;
        SizeChanged += (_, _) => Redraw();
    }

    // A canvas asks for no width, so the chart takes the width it is given.
    protected override Size MeasureOverride(Size available)
    {
        base.MeasureOverride(available);
        return new Size(Sizing.Width(available.Width, MaxWidth, 500), Height);
    }

    public void Set(List<Series> series)
    {
        _series = series;
        Redraw();
    }

    private void Redraw()
    {
        Children.Clear();
        double w = ActualWidth, h = Height;
        if (w <= 0) return;
        var all = _series.SelectMany(s => s.Points).ToList();
        var axis = U.Secondary;
        double left = 44, bottom = 22, top = 8, right = 10;
        double pw = w - left - right, ph = h - top - bottom;
        Children.Add(new Line { X1 = left, Y1 = top, X2 = left, Y2 = top + ph, Stroke = axis, StrokeThickness = 0.6 });
        Children.Add(new Line { X1 = left, Y1 = top + ph, X2 = left + pw, Y2 = top + ph, Stroke = axis, StrokeThickness = 0.6 });
        if (all.Count == 0) return;
        double x0 = all.Min(p => p.x), x1 = all.Max(p => p.x);
        double y0 = YFromZero ? Math.Min(0, all.Min(p => p.y)) : all.Min(p => p.y), y1 = all.Max(p => p.y);
        if (x1 - x0 < 1e-9) { x0 -= 1; x1 += 1; }
        if (y1 - y0 < 1e-9) { y0 -= 1; y1 += 1; }
        double pad = (y1 - y0) * 0.08;
        if (!YFromZero) y0 -= pad;
        y1 += pad;
        double X(double v) => left + (v - x0) / (x1 - x0) * pw;
        double Y(double v) => top + ph - (v - y0) / (y1 - y0) * ph;
        void Label(string text, double x, double y, bool alignRight = false)
        {
            var t = U.Caption(text);
            t.TextWrapping = TextWrapping.NoWrap;
            t.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            SetLeft(t, alignRight ? x - t.DesiredSize.Width : x);
            SetTop(t, y);
            Children.Add(t);
        }
        Label(YFormat(y1), left - 4, top - 6, true);
        Label(YFormat(y0), left - 4, top + ph - 10, true);
        Label(XFormat(x0), left, top + ph + 3);
        Label(XFormat(x1), left + pw, top + ph + 3, true);
        if (XLabel != null) Label(XLabel, left + pw / 2 - 20, top + ph + 3);
        if (YLabel != null) Label(YLabel, left + 4, top);
        if (MarkX is double m && m >= x0 && m <= x1)
            Children.Add(new Line { X1 = X(m), Y1 = top, X2 = X(m), Y2 = top + ph, Stroke = U.Green, StrokeThickness = 1, StrokeDashArray = new DoubleCollection { 4, 3 } });
        foreach (var s in _series)
        {
            var pts = s.Points.OrderBy(p => p.x).ToList();
            if (s.Line && pts.Count > 1)
            {
                var poly = new Polyline { Stroke = s.Brush, StrokeThickness = 1.5 };
                foreach (var p in pts) poly.Points.Add(new Point(X(p.x), Y(p.y)));
                Children.Add(poly);
            }
            if (s.Dots)
                foreach (var p in pts)
                {
                    var dot = new Ellipse { Width = 6, Height = 6, Fill = s.Brush };
                    SetLeft(dot, X(p.x) - 3);
                    SetTop(dot, Y(p.y) - 3);
                    Children.Add(dot);
                }
        }
    }
}
