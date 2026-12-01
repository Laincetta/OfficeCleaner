using System;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

public static class OfficeCleanerFile
{
    [StructLayout(LayoutKind.Sequential)]
    private struct FileInfo
    {
        public uint Attributes;
        public long Creation { get { return Combine(CreationHigh, CreationLow); } }
        public uint CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfo info);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle handle, StringBuilder path, uint size, uint flags);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, ref byte info, uint size);

    private const uint ReadData = 0x80000000, ReadAttributes = 0x80, DeleteAccess = 0x10000, OpenExisting = 3, OpenReparsePoint = 0x00200000;
    private const int FileDispositionInfo = 4;
    private const uint ExcludedAttributes = 0x1 | 0x4 | 0x10 | 0x400 | 0x1000 | 0x4000 | 0x40000 | 0x400000;

    private static long Combine(uint high, uint low) { return ((long)high << 32) | low; }

    private static string Check(SafeFileHandle handle, string path, long cutoff)
    {
        if (handle.IsInvalid) throw new Win32Exception();
        FileInfo info;
        if (!GetFileInformationByHandle(handle, out info)) throw new Win32Exception();
        if ((info.Attributes & ExcludedAttributes) != 0 || info.Links != 1)
            throw new InvalidOperationException("Protected or linked file.");
        if (Combine(info.WriteHigh, info.WriteLow) >= cutoff)
            throw new InvalidOperationException("File changed since scanning.");
        CheckResolvedPath(handle, path);
        return String.Format(CultureInfo.InvariantCulture, "{0}:{1}:{2}:{3}:{4}:{5}", info.Volume,
            info.IndexHigh, info.IndexLow, info.Creation, Combine(info.WriteHigh, info.WriteLow), Combine(info.SizeHigh, info.SizeLow));
    }

    private static void CheckResolvedPath(SafeFileHandle handle, string path)
    {
        var actual = new StringBuilder(32768);
        uint count = GetFinalPathNameByHandle(handle, actual, (uint)actual.Capacity, 0);
        if (count == 0) throw new Win32Exception();
        if (count >= actual.Capacity || !String.Equals(actual.ToString(), @"\\?\" + path, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Resolved path differs from the selected path.");
    }

    public static string HashCopy(string path, long expectedLength, long expectedWrite)
    {
        using (var handle = CreateFile(path, ReadData, 1, IntPtr.Zero, OpenExisting, OpenReparsePoint, IntPtr.Zero))
        {
            if (handle.IsInvalid) throw new Win32Exception();
            FileInfo info;
            if (!GetFileInformationByHandle(handle, out info)) throw new Win32Exception();
            if ((info.Attributes & (ExcludedAttributes & ~0x1u)) != 0 || info.Links != 1)
                throw new InvalidOperationException("Protected or linked file.");
            if (Combine(info.WriteHigh, info.WriteLow) != expectedWrite || Combine(info.SizeHigh, info.SizeLow) != expectedLength)
                throw new InvalidOperationException("File changed since scanning.");
            CheckResolvedPath(handle, path);
            using (var stream = new FileStream(handle, FileAccess.Read))
            using (var hash = SHA256.Create())
                return Convert.ToBase64String(hash.ComputeHash(stream));
        }
    }

    public static string Snapshot(string path, long cutoff)
    {
        using (var handle = CreateFile(path, ReadAttributes, 7, IntPtr.Zero, OpenExisting, OpenReparsePoint, IntPtr.Zero))
            return Check(handle, path, cutoff);
    }

    public static void DeleteSelected(string path, string snapshot, long cutoff)
    {
        using (var handle = CreateFile(path, DeleteAccess | ReadAttributes, 0, IntPtr.Zero, OpenExisting, OpenReparsePoint, IntPtr.Zero))
        {
            if (Check(handle, path, cutoff) != snapshot) throw new InvalidOperationException("File changed since scanning.");
            byte remove = 1;
            if (!SetFileInformationByHandle(handle, FileDispositionInfo, ref remove, 1)) throw new Win32Exception();
        }
    }
}
