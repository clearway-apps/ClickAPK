using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using static ClickAPK.Localization;

namespace ClickAPK.Packages;

// .NET Framework's ZipArchive does not validate entry CRCs on extraction.
// Check the output before a corrupt OBB can replace a working file on a device.
// This is a transfer-integrity check, not an authentication mechanism.
internal static class ZipIntegrity
{
    private static readonly uint[] Table = CreateTable();
    private static uint[] CreateTable()
    {
        var table = new uint[256];
        for (uint index = 0; index < table.Length; ++index)
        {
            uint crc = index;
            for (int i = 0; i < 8; i++) crc = (crc >> 1) ^ ((crc & 1) == 0 ? 0 : 0xedb88320U);
            table[index] = crc;
        }
        return table;
    }

    public static uint Update(uint crc, byte[] block, int count)
    {
        for (int i = 0; i < count; ++i) crc = Table[(crc ^ block[i]) & 255] ^ (crc >> 8);
        return crc;
    }

    private static InvalidDataException Invalid() => new InvalidDataException(T("压缩包目录损坏或不完整。", "The archive directory is damaged or incomplete."));

    private static byte[] ReadAt(Stream stream, long position, int count)
    {
        if (position < 0 || position > stream.Length - count) throw Invalid();
        stream.Position = position;
        var buffer = new byte[count];
        for (int offset = 0; offset < count;)
        {
            int n = stream.Read(buffer, offset, count - offset);
            if (n <= 0) throw Invalid();
            offset += n;
        }
        return buffer;
    }

    private static (long Offset, int Count) Directory(Stream stream)
    {
        int size = (int)Math.Min(stream.Length, 22 + ushort.MaxValue);
        var tail = ReadAt(stream, stream.Length - size, size);
        for (int p = tail.Length - 22; p >= 0; p--)
        {
            if (tail[p] != 0x50 || BitConverter.ToUInt32(tail, p) != 0x06054b50 ||
                p + 22 + BitConverter.ToUInt16(tail, p + 20) != tail.Length) continue;
            long eocd = stream.Length - size + p;
            long entries = BitConverter.ToUInt16(tail, p + 10);
            long bytes = BitConverter.ToUInt32(tail, p + 12);
            long offset = BitConverter.ToUInt32(tail, p + 16);
            if (entries == ushort.MaxValue || bytes == uint.MaxValue || offset == uint.MaxValue)
            {
                // ZIP64 is common when bundling two large expansion files.
                var locator = ReadAt(stream, eocd - 20, 20);
                if (BitConverter.ToUInt32(locator, 0) != 0x07064b50) throw Invalid();
                var record = ReadAt(stream, BitConverter.ToInt64(locator, 8), 56);
                if (BitConverter.ToUInt32(record, 0) != 0x06064b50) throw Invalid();
                entries = BitConverter.ToInt64(record, 32);
                bytes = BitConverter.ToInt64(record, 40);
                offset = BitConverter.ToInt64(record, 48);
            }
            if (entries < 0 || entries > 8192 || bytes < 0 || bytes > 32 * 1024 * 1024 ||
                offset < 0 || offset > eocd - bytes) throw Invalid();
            return (offset, (int)entries);
        }
        throw Invalid();
    }

    public static Dictionary<ZipArchiveEntry, uint> Checksums(Stream stream, ZipArchive zip)
    {
        var entries = zip.Entries;
        var (position, count) = Directory(stream);
        if (entries.Count != count) throw Invalid();
        var result = new Dictionary<ZipArchiveEntry, uint>(count);
        foreach (var entry in entries)
        {
            var header = ReadAt(stream, position, 46);
            if (BitConverter.ToUInt32(header, 0) != 0x02014b50) throw Invalid();
            result.Add(entry, BitConverter.ToUInt32(header, 16));
            position += 46 + BitConverter.ToUInt16(header, 28) + BitConverter.ToUInt16(header, 30)
                        + BitConverter.ToUInt16(header, 32);
        }
        return result;
    }
}
