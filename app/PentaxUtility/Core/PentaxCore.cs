// The C functions of PentaxCore.dll, the Swift engine. Everything goes as
// JSON: commands in through pu_command, events out through one callback.
// See docs/BRIDGE.md.

using System.Runtime.InteropServices;

namespace PentaxUtility.Core;

internal static partial class Native
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    public delegate void EventCallback(IntPtr json);

    [DllImport("PentaxCore.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern void pu_set_callback(EventCallback? callback);

    [DllImport("PentaxCore.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern void pu_command(byte[] json);

    [DllImport("PentaxCore.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern void pu_set_app_version(byte[] version);

    [DllImport("PentaxCore.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern void pu_shutdown();

    [DllImport("PentaxCore.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern IntPtr pu_version();

    public static byte[] Utf8Z(string text)
    {
        var bytes = System.Text.Encoding.UTF8.GetBytes(text);
        Array.Resize(ref bytes, bytes.Length + 1);
        return bytes;
    }
}
