// Opening folders and files in File Explorer, and choosing files and
// folders, for an unpackaged WinUI app (pickers need the window handle).

using System.Diagnostics;
using Windows.Storage.Pickers;

namespace PentaxUtility.Core;

public static class Shell
{
    /// The engine's paths can use forward slashes; File Explorer wants backslashes.
    public static string Native(string path)
    {
        var p = path.Replace('/', '\\');
        if (p.Length > 2 && p[0] == '\\' && p[2] == ':') p = p[1..];
        return p;
    }

    public static void Reveal(string? path)
    {
        if (string.IsNullOrEmpty(path)) return;
        path = Native(path);
        try
        {
            if (File.Exists(path))
                Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
            else if (Directory.Exists(path))
                Process.Start(new ProcessStartInfo("explorer.exe", $"\"{path}\"") { UseShellExecute = true });
        }
        catch { }
    }

    public static void Open(string? path)
    {
        if (string.IsNullOrEmpty(path)) return;
        path = Native(path);
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); } catch { }
    }

    private static IntPtr Handle => App.Main == null ? IntPtr.Zero : WinRT.Interop.WindowNative.GetWindowHandle(App.Main);

    public static async Task<string?> PickFolder(string? start = null)
    {
        var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
        picker.FileTypeFilter.Add("*");
        WinRT.Interop.InitializeWithWindow.Initialize(picker, Handle);
        var folder = await picker.PickSingleFolderAsync();
        return folder?.Path;
    }

    public static readonly string[] PhotoTypes = { ".jpg", ".jpeg", ".pef", ".dng", ".png", ".tif", ".tiff" };
    public static readonly string[] RawTypes = { ".pef", ".dng" };

    public static async Task<List<string>> PickFiles(IEnumerable<string> types, bool multiple)
    {
        var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary, ViewMode = PickerViewMode.Thumbnail };
        foreach (var t in types) picker.FileTypeFilter.Add(t);
        WinRT.Interop.InitializeWithWindow.Initialize(picker, Handle);
        if (multiple)
        {
            var files = await picker.PickMultipleFilesAsync();
            return files.Select(f => f.Path).ToList();
        }
        var file = await picker.PickSingleFileAsync();
        return file == null ? new List<string>() : new List<string> { file.Path };
    }

    public static async Task<string?> PickApp()
    {
        var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add(".exe");
        WinRT.Interop.InitializeWithWindow.Initialize(picker, Handle);
        var file = await picker.PickSingleFileAsync();
        return file?.Path;
    }

    public static async Task<string?> SaveFile(string suggestedName, string typeName, string extension)
    {
        var picker = new FileSavePicker { SuggestedStartLocation = PickerLocationId.DocumentsLibrary, SuggestedFileName = suggestedName };
        picker.FileTypeChoices.Add(typeName, new List<string> { extension });
        WinRT.Interop.InitializeWithWindow.Initialize(picker, Handle);
        var file = await picker.PickSaveFileAsync();
        return file?.Path;
    }
}
