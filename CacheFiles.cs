using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace WindowsCacheCleanup
{
    public sealed class CacheFile
    {
        public string Identity { get; private set; }
        public long AllocatedBytes { get; private set; }

        internal CacheFile(string identity, long allocatedBytes)
        {
            Identity = identity;
            AllocatedBytes = allocatedBytes;
        }
    }

    // Keep ancestor handles open without FILE_SHARE_DELETE so the validated
    // directories cannot be replaced by junctions while their files are opened.
    public sealed class CacheFolder : IDisposable
    {
        private const uint ReadAttributes = 0x80;
        private const uint DeleteAccess = 0x10000;
        private const uint OpenExisting = 3;
        private const uint OpenReparsePoint = 0x00200000;
        private const uint BackupSemantics = 0x02000000;
        private const uint DirectoryAttribute = 0x10;
        private const uint ReparsePoint = 0x400;
        private const uint Offline = 0x1000;
        private const uint RecallOnOpen = 0x40000;
        private const uint RecallOnDataAccess = 0x400000;
        private const uint Unavailable = ReparsePoint | Offline | RecallOnOpen | RecallOnDataAccess;
        private const int FileStandardInfo = 1;
        private const int FileDispositionInfo = 4;

        private readonly List<SafeFileHandle> ancestors = new List<SafeFileHandle>();
        private readonly string directory;

        private CacheFolder(string directory)
        {
            this.directory = directory;
        }

        public static CacheFolder Open(string path)
        {
            string fullPath = Path.GetFullPath(path);
            string root = Path.GetPathRoot(fullPath);
            if (!String.Equals(root, @"C:\", StringComparison.OrdinalIgnoreCase))
                return null;

            var folder = new CacheFolder(fullPath);
            bool opened = false;
            try
            {
                string current = root;
                if (!folder.Pin(current))
                    return null;

                foreach (string component in fullPath.Substring(root.Length).Split('\\'))
                {
                    if (component.Length == 0)
                        continue;
                    current = Path.Combine(current, component);
                    if (!folder.Pin(current))
                        return null;
                }

                opened = true;
                return folder;
            }
            finally
            {
                if (!opened)
                    folder.Dispose();
            }
        }

        private bool Pin(string path)
        {
            SafeFileHandle handle = CreateFile(path, ReadAttributes, 3, IntPtr.Zero,
                OpenExisting, BackupSemantics | OpenReparsePoint, IntPtr.Zero);
            HandleInfo info;
            if (handle.IsInvalid || !GetFileInformationByHandle(handle, out info) ||
                (info.Attributes & DirectoryAttribute) == 0 || (info.Attributes & Unavailable) != 0)
            {
                handle.Dispose();
                return false;
            }

            ancestors.Add(handle);
            return true;
        }

        // A scan opens each candidate with the same access and share mode
        // needed for cleanup. Cleanup rechecks the identity on the same handle
        // that receives the delete disposition.
        public CacheFile Inspect(string name, long olderThanUtcFileTime, string approvedIdentity)
        {
            if (String.IsNullOrEmpty(name) || name == "." || name == ".." ||
                name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 ||
                name.EndsWith(".", StringComparison.Ordinal) || name.EndsWith(" ", StringComparison.Ordinal))
                return null;

            using (SafeFileHandle handle = CreateFile(Path.Combine(directory, name),
                ReadAttributes | DeleteAccess, 0, IntPtr.Zero, OpenExisting, OpenReparsePoint, IntPtr.Zero))
            {
                HandleInfo info;
                StandardInfo standard;
                if (handle.IsInvalid || !GetFileInformationByHandle(handle, out info) ||
                    (info.Attributes & (Unavailable | DirectoryAttribute | 0x5)) != 0 || info.NumberOfLinks != 1 ||
                    info.WriteTime >= olderThanUtcFileTime ||
                    !GetFileInformationByHandleEx(handle, FileStandardInfo, out standard,
                        (uint)Marshal.SizeOf(typeof(StandardInfo))) ||
                    standard.NumberOfLinks != 1 || standard.DeletePending != 0 || standard.AllocationSize <= 0)
                    return null;

                string identity = String.Join(":", new string[] {
                    info.VolumeSerial.ToString("x"), info.FileIndexHigh.ToString("x"), info.FileIndexLow.ToString("x"),
                    info.CreationTime.ToString("x"), info.WriteTime.ToString("x"),
                    standard.EndOfFile.ToString("x"), standard.AllocationSize.ToString("x")
                });
                if (approvedIdentity != null)
                {
                    byte deleteFile = 1;
                    if (!String.Equals(identity, approvedIdentity, StringComparison.Ordinal) ||
                        !SetFileInformationByHandle(handle, FileDispositionInfo, ref deleteFile, 1))
                        return null;
                }

                return new CacheFile(identity, standard.AllocationSize);
            }
        }

        public void Dispose()
        {
            for (int i = ancestors.Count - 1; i >= 0; i--)
                ancestors[i].Dispose();
            ancestors.Clear();
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct HandleInfo
        {
            public uint Attributes;
            public uint CreationLow, CreationHigh;
            public uint AccessLow, AccessHigh;
            public uint WriteLow, WriteHigh;
            public uint VolumeSerial;
            public uint FileSizeHigh, FileSizeLow;
            public uint NumberOfLinks;
            public uint FileIndexHigh, FileIndexLow;

            public long CreationTime { get { return ((long)CreationHigh << 32) | CreationLow; } }
            public long WriteTime { get { return ((long)WriteHigh << 32) | WriteLow; } }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct StandardInfo
        {
            public long AllocationSize;
            public long EndOfFile;
            public uint NumberOfLinks;
            public byte DeletePending;
            public byte Directory;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "CreateFileW", ExactSpelling = true)]
        private static extern SafeFileHandle CreateFile(string path, uint access, uint share,
            IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll")]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out HandleInfo info);

        [DllImport("kernel32.dll")]
        private static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int infoClass,
            out StandardInfo info, uint size);

        [DllImport("kernel32.dll")]
        private static extern bool SetFileInformationByHandle(SafeFileHandle handle, int infoClass,
            ref byte info, uint size);
    }
}
