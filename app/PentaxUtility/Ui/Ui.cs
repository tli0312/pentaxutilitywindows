// Small helpers for building the interface in code: text, buttons, rows and
// sections in the app's usual look (the Mac app's SwiftUI layouts, drawn
// with WinUI's controls).

using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace PentaxUtility.Ui;

public static class U
{
    public static Brush Secondary => (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"];
    public static Brush Primary => (Brush)Application.Current.Resources["TextFillColorPrimaryBrush"];
    public static Brush Accent => (Brush)Application.Current.Resources["AccentFillColorDefaultBrush"];
    public static Brush CardBackground => (Brush)Application.Current.Resources["CardBackgroundFillColorDefaultBrush"];
    public static Brush CardStroke => (Brush)Application.Current.Resources["CardStrokeColorDefaultBrush"];
    public static Brush SubtleFill => (Brush)Application.Current.Resources["SubtleFillColorSecondaryBrush"];

    public static SolidColorBrush Rgb(byte r, byte g, byte b, byte a = 255) => new(Color.FromArgb(a, r, g, b));
    public static readonly SolidColorBrush Green = Rgb(52, 199, 89);
    public static readonly SolidColorBrush Yellow = Rgb(255, 204, 0);
    public static readonly SolidColorBrush Orange = Rgb(255, 149, 0);
    public static readonly SolidColorBrush Red = Rgb(255, 59, 48);
    public static readonly SolidColorBrush Gray = Rgb(142, 142, 147);
    public static readonly SolidColorBrush Blue = Rgb(10, 132, 255);
    public static readonly SolidColorBrush OrangeTint = Rgb(255, 149, 0, 31);

    public static TextBlock Text(string text = "", double size = 14, bool secondary = false, bool bold = false, bool wrap = true,
        bool mono = false, bool select = false)
    {
        var t = new TextBlock
        {
            Text = text,
            FontSize = size,
            TextWrapping = wrap ? TextWrapping.WrapWholeWords : TextWrapping.NoWrap,
            IsTextSelectionEnabled = select,
        };
        if (!wrap) t.TextTrimming = TextTrimming.CharacterEllipsis;
        if (secondary) t.Foreground = Secondary;
        if (bold) t.FontWeight = FontWeights.SemiBold;
        if (mono) t.FontFamily = new FontFamily("Cascadia Mono, Consolas");
        return t;
    }

    public static TextBlock Title(string text) => Text(text, 20, bold: true);
    public static TextBlock Heading(string text) => Text(text, 15, bold: true);
    public static TextBlock Callout(string text = "") => Text(text, 13, secondary: true);
    public static TextBlock Caption(string text = "") => Text(text, 12, secondary: true);

    public static Button Button(string label, Action click, bool accent = false, string? tip = null)
    {
        var b = new Button { Content = label };
        b.Click += (_, _) => click();
        if (accent) b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        if (tip != null) ToolTipService.SetToolTip(b, tip);
        return b;
    }

    public static Button IconButton(string glyph, Action click, string? tip = null, string? label = null)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        content.Children.Add(new FontIcon { Glyph = glyph, FontSize = 14 });
        if (label != null) content.Children.Add(new TextBlock { Text = label });
        var b = new Button { Content = content };
        b.Click += (_, _) => click();
        if (tip != null) ToolTipService.SetToolTip(b, tip);
        return b;
    }

    public static Button Borderless(string glyph, Action click, string? tip = null)
    {
        var b = IconButton(glyph, click, tip);
        b.Background = new SolidColorBrush(Colors.Transparent);
        b.BorderThickness = new Thickness(0);
        return b;
    }

    public static CheckBox Check(string label, bool value, Action<bool> changed, string? tip = null)
    {
        var c = new CheckBox { Content = label, IsChecked = value, MinWidth = 0 };
        c.Checked += (_, _) => { if (!c.Tag.IsUpdating()) changed(true); };
        c.Unchecked += (_, _) => { if (!c.Tag.IsUpdating()) changed(false); };
        if (tip != null) ToolTipService.SetToolTip(c, tip);
        return c;
    }

    /// Sets a box's state from the engine without sending it back.
    public static void SetQuietly(this CheckBox c, bool value)
    {
        if (c.IsChecked == value) return;
        c.Tag = Updating.Token;
        c.IsChecked = value;
        c.Tag = null;
    }

    public static StackPanel V(double spacing = 8, params UIElement[] children)
    {
        var s = new StackPanel { Orientation = Orientation.Vertical, Spacing = spacing };
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    public static StackPanel H(double spacing = 8, params UIElement[] children)
    {
        var s = new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing, VerticalAlignment = VerticalAlignment.Center };
        foreach (var c in children)
        {
            if (c is FrameworkElement f && f.VerticalAlignment == VerticalAlignment.Stretch) f.VerticalAlignment = VerticalAlignment.Center;
            s.Children.Add(c);
        }
        return s;
    }

    /// A row with `left` on the left and `right` pushed to the right edge.
    public static Grid Spread(UIElement left, UIElement? right = null)
    {
        var g = new Grid { ColumnSpacing = 10 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        if (left is FrameworkElement lf) lf.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(left);
        if (right != null)
        {
            Grid.SetColumn((FrameworkElement)right, 1);
            if (right is FrameworkElement rf) rf.VerticalAlignment = VerticalAlignment.Center;
            g.Children.Add(right);
        }
        return g;
    }

    public static Border Card(UIElement child, double padding = 12)
    {
        return new Border
        {
            Child = child,
            Padding = new Thickness(padding),
            CornerRadius = new CornerRadius(8),
            Background = CardBackground,
            BorderBrush = CardStroke,
            BorderThickness = new Thickness(1),
        };
    }

    public static Border Divider() => new() { Height = 1, Background = CardStroke, Margin = new Thickness(0, 4, 0, 4) };

    public static Ellipse Dot(Brush fill, double size = 11) => new() { Width = size, Height = size, Fill = fill };

    public static ProgressRing Spinner() => new() { IsActive = true, Width = 16, Height = 16 };

    public static ScrollViewer Scroll(UIElement content, double padding = 18)
    {
        if (content is FrameworkElement f) f.Margin = new Thickness(padding);
        return new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollMode = ScrollMode.Disabled };
    }

    /// A two-column grid of label and value rows, like SwiftUI's Grid.
    public static Grid Facts(IEnumerable<(string label, UIElement value)> rows, double labelWidth = 0)
    {
        var g = new Grid { ColumnSpacing = 16, RowSpacing = 6 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = labelWidth > 0 ? new GridLength(labelWidth) : GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        int r = 0;
        foreach (var (label, value) in rows)
        {
            g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var l = Text(label, secondary: true);
            Grid.SetRow(l, r);
            g.Children.Add(l);
            Grid.SetRow((FrameworkElement)value, r);
            Grid.SetColumn((FrameworkElement)value, 1);
            g.Children.Add(value);
            r++;
        }
        return g;
    }

    public static (string, UIElement) Row(string label, string? value, bool select = true) =>
        (label, Text(value ?? "–", select: select));

    public static BitmapImage? Bitmap(string? path)
    {
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return null;
        // The engine writes each tool's picture to the same file each time,
        // so the cache must not hand back the last one.
        try { return new BitmapImage { CreateOptions = BitmapCreateOptions.IgnoreImageCache, UriSource = new Uri(path) }; }
        catch { return null; }
    }

    public static async Task<BitmapImage?> BitmapFromBytes(byte[] bytes)
    {
        try
        {
            var image = new BitmapImage();
            using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            await stream.WriteAsync(System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(bytes));
            stream.Seek(0);
            await image.SetSourceAsync(stream);
            return image;
        }
        catch { return null; }
    }

    public static string Bytes(double bytes)
    {
        string[] units = { "bytes", "KB", "MB", "GB", "TB" };
        int i = 0;
        while (bytes >= 1000 && i < units.Length - 1) { bytes /= 1000; i++; }
        return i == 0 ? $"{bytes:0} {units[i]}" : $"{bytes:0.#} {units[i]}";
    }

    public static string Signed(int value) => value > 0 ? $"+{value}" : value < 0 ? $"−{-value}" : "0";

    public static void Collapse(this UIElement e, bool hidden) => e.Visibility = hidden ? Visibility.Collapsed : Visibility.Visible;
    public static void Show(this UIElement e, bool shown) => e.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
}

/// Marks a control that is being set from the engine, so its change event
/// doesn't send the value straight back.
public sealed class Updating
{
    public static readonly Updating Token = new();
}

public static class UpdatingExtensions
{
    public static bool IsUpdating(this object? tag) => ReferenceEquals(tag, Updating.Token);
}
