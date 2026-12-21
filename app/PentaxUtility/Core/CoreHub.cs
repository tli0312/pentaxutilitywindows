// The app's side of the bridge: sends commands to the engine and hands its
// events to the screens on the UI thread. Each part of the engine (the
// session and each tool) publishes its whole state as one JSON object; the
// newest one is kept here for any screen that opens later.

using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI.Dispatching;

namespace PentaxUtility.Core;

public sealed class CoreHub
{
    public static CoreHub Shared { get; } = new();

    private DispatcherQueue? _queue;
    private Native.EventCallback? _callback; // kept so the delegate isn't collected
    private readonly Dictionary<string, JsonElement> _states = new();
    private readonly List<string> _log = new();
    public bool Started { get; private set; }
    public string? LoadError { get; private set; }

    /// A part published new state.
    public event Action<string, JsonElement>? StateChanged;
    /// A line of the session's log.
    public event Action<string>? LogLine;
    /// A live view frame, as JPEG bytes, with the frame rate.
    public event Action<byte[], double>? LiveViewFrame;
    /// A live view frame shown as a positive, for Film Scanning.
    public event Action<byte[]>? FilmScanLive;

    public IReadOnlyList<string> Log => _log;

    public JsonElement? State(string part) => _states.TryGetValue(part, out var s) ? s : null;

    public void Start(DispatcherQueue queue, string appVersion)
    {
        _queue = queue;
        try
        {
            _callback = OnEvent;
            Native.pu_set_callback(_callback);
            Native.pu_set_app_version(Native.Utf8Z(appVersion));
            Started = true;
            Send("core", "start");
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException)
        {
            LoadError = "PentaxCore.dll couldn't be loaded: " + e.Message;
        }
    }

    public string EngineVersion
    {
        get
        {
            try { return Marshal.PtrToStringUTF8(Native.pu_version()) ?? ""; }
            catch { return ""; }
        }
    }

    public void Shutdown()
    {
        if (!Started) return;
        try { Native.pu_shutdown(); } catch { }
        try { Native.pu_set_callback(null); } catch { }
    }

    /// {"part": part, "action": action, "args": args}
    public void Send(string part, string action, object? args = null)
    {
        if (!Started) return;
        var json = JsonSerializer.Serialize(new Dictionary<string, object?>
        {
            ["part"] = part,
            ["action"] = action,
            ["args"] = args ?? new Dictionary<string, object?>(),
        });
        Native.pu_command(Native.Utf8Z(json));
    }

    private void OnEvent(IntPtr pointer)
    {
        var text = Marshal.PtrToStringUTF8(pointer);
        if (string.IsNullOrEmpty(text)) return;
        _queue?.TryEnqueue(() =>
        {
            // An error in a screen's update must not close the app: WinUI
            // ends the process on an exception left in a queued callback.
            try { Dispatch(text); }
            catch (Exception e) { Program.WriteCrash("While showing an update: " + e); }
        });
    }

    private void Dispatch(string text)
    {
        JsonDocument document;
        try { document = JsonDocument.Parse(text); }
        catch { return; }
        var root = document.RootElement;
        var name = root.Str("event");
        var value = root.TryGetProperty("value", out var v) ? v.Clone() : default;
        switch (name)
        {
            case "state":
                var part = root.Str("part");
                if (part == null) return;
                _states[part] = value;
                StateChanged?.Invoke(part, value);
                break;
            case "log":
                var line = value.ValueKind == JsonValueKind.String ? value.GetString() ?? "" : value.ToString();
                _log.Add(line);
                if (_log.Count > 1000) _log.RemoveRange(0, _log.Count - 1000);
                LogLine?.Invoke(line);
                break;
            case "liveViewFrame":
                var jpeg = value.Str("jpeg");
                if (jpeg != null) LiveViewFrame?.Invoke(Convert.FromBase64String(jpeg), value.Num("framesPerSecond") ?? 0);
                break;
            case "filmScanLive":
                if (value.ValueKind == JsonValueKind.String) FilmScanLive?.Invoke(Convert.FromBase64String(value.GetString()!));
                break;
        }
    }
}

/// Reading the engine's JSON without fuss: a missing or null field gives null.
public static class Json
{
    public static JsonElement? Get(this JsonElement e, string name)
    {
        if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(name, out var v) || v.ValueKind == JsonValueKind.Null)
            return null;
        return v;
    }

    public static JsonElement? Get(this JsonElement? e, string name) => e?.Get(name);

    public static string? Str(this JsonElement e, string name)
    {
        var v = e.Get(name);
        if (v == null) return null;
        return v.Value.ValueKind == JsonValueKind.String ? v.Value.GetString() : v.Value.ToString();
    }

    public static string? Str(this JsonElement? e, string name) => e?.Str(name);

    public static double? Num(this JsonElement e, string name)
    {
        var v = e.Get(name);
        if (v == null) return null;
        if (v.Value.ValueKind == JsonValueKind.Number) return v.Value.GetDouble();
        if (v.Value.ValueKind == JsonValueKind.String && double.TryParse(v.Value.GetString(), System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out var d)) return d;
        return null;
    }

    public static double? Num(this JsonElement? e, string name) => e?.Num(name);

    public static int? Int(this JsonElement e, string name) => e.Num(name) is double d ? (int)Math.Round(d) : null;
    public static int? Int(this JsonElement? e, string name) => e?.Int(name);

    public static long? Long(this JsonElement e, string name)
    {
        var v = e.Get(name);
        if (v == null || v.Value.ValueKind != JsonValueKind.Number) return null;
        return v.Value.TryGetInt64(out var l) ? l : (long)v.Value.GetDouble();
    }

    public static bool Bool(this JsonElement e, string name) => e.Get(name) is JsonElement v && v.ValueKind == JsonValueKind.True;
    public static bool Bool(this JsonElement? e, string name) => e?.Bool(name) ?? false;

    public static IEnumerable<JsonElement> Arr(this JsonElement e, string name)
    {
        var v = e.Get(name);
        if (v == null || v.Value.ValueKind != JsonValueKind.Array) return Array.Empty<JsonElement>();
        return v.Value.EnumerateArray().ToArray();
    }

    public static IEnumerable<JsonElement> Arr(this JsonElement? e, string name) => e?.Arr(name) ?? Array.Empty<JsonElement>();

    public static DateTime? Date(this JsonElement e, string name)
    {
        var s = e.Str(name);
        return s != null && DateTime.TryParse(s, null, System.Globalization.DateTimeStyles.RoundtripKind, out var d) ? d.ToLocalTime() : null;
    }

    public static DateTime? Date(this JsonElement? e, string name) => e?.Date(name);
}
