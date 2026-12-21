// The base of each tool's screen. A page builds its controls once and is told
// when the engine publishes new state for the parts it watches.

using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using PentaxUtility.Core;

namespace PentaxUtility.Pages;

public abstract class ToolPage
{
    /// The parts of the engine whose state this page shows ("session" is
    /// always included).
    public virtual string[] Parts => Array.Empty<string>();
    public abstract UIElement View { get; }

    public virtual void Shown() { }
    public virtual void Hidden() { }
    public abstract void Update(string part, JsonElement state);

    public void Refresh()
    {
        if (CoreHub.Shared.State("session") is JsonElement s) Update("session", s);
        foreach (var part in Parts)
            if (CoreHub.Shared.State(part) is JsonElement p) Update(part, p);
    }

    protected static void Send(string part, string action, object? args = null) => CoreHub.Shared.Send(part, action, args);
}

public enum Tool
{
    Tether, LiveView, CameraInfo, HotPixels, DustCheck, HealthLog, StarFocus, FilmScan, AFFineTune, LensTest, FocusStack, PixelShift,
}

public static class ToolInfo
{
    public static readonly (string Group, Tool[] Tools)[] Groups =
    {
        ("Shooting", new[] { Tool.Tether, Tool.LiveView, Tool.FocusStack, Tool.PixelShift, Tool.FilmScan }),
        ("Camera", new[] { Tool.CameraInfo, Tool.HotPixels, Tool.DustCheck, Tool.HealthLog }),
        ("Focus and lens", new[] { Tool.StarFocus, Tool.AFFineTune, Tool.LensTest }),
    };

    public static string Title(Tool t) => t switch
    {
        Tool.Tether => "Tether",
        Tool.LiveView => "Live View",
        Tool.CameraInfo => "Camera Info",
        Tool.HotPixels => "Hot Pixel Check",
        Tool.DustCheck => "Sensor Dust Check",
        Tool.HealthLog => "Camera Health Log",
        Tool.StarFocus => "Star Focus Meter",
        Tool.FilmScan => "Film Scanning",
        Tool.AFFineTune => "AF Fine-Tune Helper",
        Tool.LensTest => "Lens Test",
        Tool.FocusStack => "Focus Stacking",
        Tool.PixelShift => "Pixel Shift",
        _ => t.ToString(),
    };

    /// Segoe Fluent Icons, chosen to match the Mac's SF Symbols.
    public static string Glyph(Tool t) => t switch
    {
        Tool.Tether => "\uE839",      // plug
        Tool.LiveView => "\uE714",    // video
        Tool.CameraInfo => "\uE946",  // info
        Tool.HotPixels => "\uE91F",   // dotted circle
        Tool.DustCheck => "\uE9CA",   // dust (cloud)
        Tool.HealthLog => "\uE95E",   // health
        Tool.StarFocus => "\uE734",   // star
        Tool.FilmScan => "\uE8B2",    // film
        Tool.AFFineTune => "\uE7B7",  // target
        Tool.LensTest => "\uE722",    // camera
        Tool.FocusStack => "\uE81E",  // stack
        Tool.PixelShift => "\uF0E2",  // grid
        _ => "\uE7C3",
    };
}
