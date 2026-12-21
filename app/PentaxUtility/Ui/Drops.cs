// Dropping files from File Explorer onto a tool, as the Mac's drop areas take them.

using Microsoft.UI.Xaml;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace PentaxUtility.Ui;

public static class Drops
{
    /// Takes files (and, with `folders`, folders) whose type is in `types`.
    public static void Accept(UIElement target, IEnumerable<string>? types, Action<List<string>> dropped, bool folders = false)
    {
        var wanted = types?.Select(t => t.ToLowerInvariant()).ToHashSet();
        target.AllowDrop = true;
        target.DragOver += (_, e) =>
        {
            if (e.DataView.Contains(StandardDataFormats.StorageItems)) e.AcceptedOperation = DataPackageOperation.Copy;
        };
        target.Drop += async (_, e) =>
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            var items = await e.DataView.GetStorageItemsAsync();
            var paths = new List<string>();
            foreach (var item in items)
            {
                if (item is StorageFolder && folders) paths.Add(item.Path);
                else if (item is StorageFile file &&
                         (wanted == null || wanted.Contains(Path.GetExtension(file.Path).ToLowerInvariant())))
                    paths.Add(file.Path);
            }
            if (paths.Count > 0) dropped(paths);
        };
    }
}
