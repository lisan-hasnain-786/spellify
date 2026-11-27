using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace Spellify.App;

/// <summary>
/// Direct clipboard access, so that everything on it can be saved and put back
/// after Spellify borrows it.
/// </summary>
internal sealed class NativeClipboard : IDisposable
{
    // The clipboard needs a window to own the data placed on it.
    private readonly NativeWindow _owner = new();

    public NativeClipboard() => _owner.CreateHandle(new CreateParams());

    public void Dispose() => _owner.DestroyHandle();

    private bool Open()
    {
        // Another program may hold the clipboard for a moment.
        for (var attempt = 0; attempt < 20; attempt++)
        {
            if (Native.OpenClipboard(_owner.Handle)) return true;
            Thread.Sleep(15);
        }
        return false;
    }

    /// <summary>Null if the clipboard could not be opened.</summary>
    public List<(uint Format, byte[] Data)>? Save()
    {
        if (!Open()) return null;
        try
        {
            var saved = new List<(uint, byte[])>();
            for (var format = Native.EnumClipboardFormats(0); format != 0; format = Native.EnumClipboardFormats(format))
            {
                // These are drawing handles rather than memory. Windows recreates bitmaps from the DIB format.
                if (format is Native.CF_BITMAP or Native.CF_METAFILEPICT or Native.CF_PALETTE or Native.CF_ENHMETAFILE
                    or (>= 0x0080 and <= 0x008F) or (>= 0x0300 and <= 0x03FF)) continue;
                var bytes = Read(format);
                if (bytes != null) saved.Add((format, bytes));
            }
            return saved;
        }
        finally { Native.CloseClipboard(); }
    }

    public bool Restore(List<(uint Format, byte[] Data)> saved)
    {
        if (!Open()) return false;
        try
        {
            Native.EmptyClipboard();
            foreach (var (format, data) in saved) Write(format, data);
            return true;
        }
        finally { Native.CloseClipboard(); }
    }

    public bool Clear() => Restore(new List<(uint, byte[])>());

    public string? GetText()
    {
        // Copied files are not text.
        if (Native.IsClipboardFormatAvailable(Native.CF_HDROP) || !Open()) return null;
        try
        {
            var bytes = Read(Native.CF_UNICODETEXT);
            if (bytes == null) return null;
            var text = System.Text.Encoding.Unicode.GetString(bytes);
            var end = text.IndexOf('\0');
            return end >= 0 ? text[..end] : text;
        }
        finally { Native.CloseClipboard(); }
    }

    /// <summary>Places text on the clipboard, asking clipboard history and cloud sync to leave it out.</summary>
    public bool SetTemporaryText(string text) => Restore(new List<(uint, byte[])>
    {
        (Native.CF_UNICODETEXT, System.Text.Encoding.Unicode.GetBytes(text + "\0")),
        (Native.RegisterClipboardFormat("ExcludeClipboardContentFromMonitorProcessing"), new byte[4]),
        (Native.RegisterClipboardFormat("CanIncludeInClipboardHistory"), new byte[4]),
        (Native.RegisterClipboardFormat("CanUploadToCloudClipboard"), new byte[4]),
    });

    private static byte[]? Read(uint format)
    {
        var handle = Native.GetClipboardData(format);
        if (handle == IntPtr.Zero) return null;
        var size = (long)Native.GlobalSize(handle);
        if (size <= 0 || size > int.MaxValue) return null;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) return null;
        try
        {
            var bytes = new byte[size];
            Marshal.Copy(pointer, bytes, 0, bytes.Length);
            return bytes;
        }
        finally { Native.GlobalUnlock(handle); }
    }

    private static void Write(uint format, byte[] data)
    {
        var handle = Native.GlobalAlloc(Native.GMEM_MOVEABLE, (nuint)Math.Max(1, data.Length));
        if (handle == IntPtr.Zero) return;
        var pointer = Native.GlobalLock(handle);
        if (pointer == IntPtr.Zero) { Native.GlobalFree(handle); return; }
        Marshal.Copy(data, 0, pointer, data.Length);
        Native.GlobalUnlock(handle);
        // On success the system owns the memory.
        if (Native.SetClipboardData(format, handle) == IntPtr.Zero) Native.GlobalFree(handle);
    }
}
