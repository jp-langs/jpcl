// FileIdentity.cs
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Jpcl;

// Canonical paths cannot distinguish two names for the same hard-linked file.
// Compare the volume and file identifier before replacing an existing output.
internal readonly record struct FileIdentity(ulong Volume, ulong Index)
{
    public static FileIdentity Read(string path)
    {
        try
        {
            return ReadNative(path);
        }
        catch (Exception error) when (error is DllNotFoundException or EntryPointNotFoundException)
        {
            throw new IOException($"cannot verify file identity for {path}", error);
        }
    }

    private static FileIdentity ReadNative(string path)
    {
        if (OperatingSystem.IsWindows())
        {
            using var handle = File.OpenHandle(path, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            if (!GetFileInformationByHandle(handle, out var info))
                throw Failure(path);
            return new(info.Volume, ((ulong)info.IndexHigh << 32) | info.IndexLow);
        }

        if (OperatingSystem.IsLinux())
        {
            const int currentDirectory = -100;
            const uint basicStats = 0x7ff;
            if (statx(currentDirectory, path, 0, basicStats, out var info) != 0)
                throw Failure(path);
            return new(info.Device, info.Inode);
        }

        if (OperatingSystem.IsMacOS())
        {
            int status = RuntimeInformation.ProcessArchitecture == Architecture.X64
                ? DarwinStat64(path, out var info)
                : DarwinStat(path, out info);
            if (status != 0)
                throw Failure(path);
            return new(info.Device, info.Inode);
        }

        throw new IOException("cannot verify file identity on this platform");
    }

    private static IOException Failure(string path) =>
        new($"cannot identify {path}", new Win32Exception(Marshal.GetLastPInvokeError()));

    // Linux struct statx, stx_dev_major and stx_dev_minor as one opaque value.
    [StructLayout(LayoutKind.Explicit, Size = 256)]
    private struct LinuxStat
    {
        [FieldOffset(32)] public ulong Inode;
        [FieldOffset(136)] public ulong Device;
    }

    [DllImport("libc", SetLastError = true)]
    private static extern int statx(int directory, string path, int flags, uint mask, out LinuxStat info);

    // Darwin struct stat with 64-bit inodes.
    [StructLayout(LayoutKind.Explicit, Size = 144)]
    private struct MacStat
    {
        [FieldOffset(0)] public uint Device;
        [FieldOffset(8)] public ulong Inode;
    }

    [DllImport("libc", EntryPoint = "stat$INODE64", SetLastError = true)]
    private static extern int DarwinStat64(string path, out MacStat info);

    [DllImport("libc", EntryPoint = "stat", SetLastError = true)]
    private static extern int DarwinStat(string path, out MacStat info);

    // Windows BY_HANDLE_FILE_INFORMATION.
    [StructLayout(LayoutKind.Explicit, Size = 52)]
    private struct WindowsInfo
    {
        [FieldOffset(28)] public uint Volume;
        [FieldOffset(44)] public uint IndexHigh;
        [FieldOffset(48)] public uint IndexLow;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out WindowsInfo info);
}
