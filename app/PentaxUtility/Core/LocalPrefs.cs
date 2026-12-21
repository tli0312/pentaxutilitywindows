// The window's own choices (which tool shows, the viewer's display), kept in
// %LOCALAPPDATA%\PentaxUtility\window.json. The engine keeps everything else.

using System.Text.Json;

namespace PentaxUtility.Core;

public static class LocalPrefs
{
    private static readonly string Folder =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PentaxUtility");
    private static readonly string FilePath = Path.Combine(Folder, "window.json");
    private static Dictionary<string, string>? _values;

    private static Dictionary<string, string> Values
    {
        get
        {
            if (_values != null) return _values;
            try { if (File.Exists(FilePath)) _values = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(FilePath)); }
            catch { }
            return _values ??= new Dictionary<string, string>();
        }
    }

    public static string? Get(string key) => Values.TryGetValue(key, out var v) ? v : null;

    public static void Set(string key, string? value)
    {
        if (value == null) Values.Remove(key); else Values[key] = value;
        try
        {
            Directory.CreateDirectory(Folder);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(Values));
        }
        catch { }
    }
}
