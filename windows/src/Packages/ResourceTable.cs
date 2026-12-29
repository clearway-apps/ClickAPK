using System;
using System.Collections.Generic;
using System.Linq;

namespace ClickAPK.Packages;

// Index resource type headers only. Resolve entries lazily to avoid expanding
// the entire resource table for one label and one image.
internal sealed class ResourceTable
{
    private Chunk strings;
    private readonly Dictionary<uint, List<Chunk>> types = new Dictionary<uint, List<Chunk>>();
    private int lookups = 16384;

    internal ResourceTable(byte[] bytes)
    {
        if (bytes == null) return;
        var table = Chunk.Root(bytes);
        if (table.Kind != 2) throw Chunk.Invalid();
        int count = 0;
        foreach (var package in table.Children())
        {
            if (package.Kind == 1) strings = package;
            if (package.Kind != 0x200) continue;
            int id = package.I32(8);
            int offset = package.Header >= 288 ? package.I32(284) : 0;
            if (id < 0 || id > 255 || offset < 0 || offset > 255) throw Chunk.Invalid();
            foreach (var type in package.Children())
            {
                if (type.Kind != 0x201) continue;
                if (type.Header < 24 || ++count > 65536) throw Chunk.Invalid();
                uint key = (uint)((id << 8) | (type.Byte(8) + offset));
                if (!types.TryGetValue(key, out var list)) types[key] = list = new List<Chunk>();
                list.Add(type);
            }
        }
    }

    private static int Score(Chunk c)
    {
        // Prefer a locale-neutral resource and the highest available image density.
        int size = Math.Min(c.I32(20), c.Header - 20);
        int score = size < 12 || c.I32(28) == 0 ? 100000 : 0;
        int density = size >= 16 ? c.U16(34) : 0;
        return score + (density == 65535 ? 0 : density == 0 ? 160 : density);
    }

    // ResTable_config starts at byte 20. The language and country in a
    // two-letter locale such as zh-CN occupy bytes 28..31 in a type header.
    private static int LabelRank(Chunk c, bool chinese)
    {
        if (Math.Min(c.I32(20), c.Header - 20) < 12 || c.I32(28) == 0) return 1;
        if (chinese && c.Byte(28) == 'z' && c.Byte(29) == 'h')
            return c.Byte(30) == 'C' && c.Byte(31) == 'N' ? 4 : c.U16(30) == 0 ? 3 : 2;
        if (!chinese && c.Byte(28) == 'e' && c.Byte(29) == 'n')
            return c.U16(30) == 0 ? 4 : c.Byte(30) == 'U' && c.Byte(31) == 'S' ? 3 : 2;
        return 0;
    }

    private AndroidValue Lookup(Chunk c, int entry)
    {
        int count = c.I32(12), first = c.I32(16);
        bool sparse = (c.Byte(9) & 1) != 0, shortOffset = (c.Byte(9) & 2) != 0;
        int width = shortOffset && !sparse ? 2 : 4;
        if (first < c.Header || first > c.Size || count < 0 || count > (first - c.Header) / width)
            throw Chunk.Invalid();
        int relative;
        if (sparse)
        {
            int lo = 0, hi = count;
            while (lo < hi)
            {
                int mid = (lo + hi) / 2;
                if (c.U16(c.Header + mid * 4) < entry) lo = mid + 1;
                else hi = mid;
            }
            if (lo == count || c.U16(c.Header + lo * 4) != entry) return default;
            relative = c.U16(c.Header + lo * 4 + 2) * 4;
        }
        else
        {
            if (entry >= count) return default;
            if (shortOffset)
            {
                relative = c.U16(c.Header + entry * 2);
                if (relative == 65535) return default;
                relative *= 4;
            }
            else
            {
                relative = c.I32(c.Header + entry * 4);
                if (relative == -1) return default;
            }
        }
        if (relative < 0 || relative > c.Size - first - 8) throw Chunk.Invalid();
        int p = first + relative, flags = c.U16(p + 2), type;
        if ((flags & 8) != 0) type = flags >> 8; // compact ResTable_entry (aapt2)
        else
        {
            if ((flags & 1) != 0) return default; // complex bag
            p += c.U16(p);
            type = c.Byte(p + 3);
        }
        uint value = c.U32(p + 4);
        return new AndroidValue(type, value, type == 3 ? strings.String((int)value) : null);
    }

    public IEnumerable<AndroidValue> Resolve(AndroidValue value, int depth = 0, bool? chineseLabel = null)
    {
        if (!value.IsRef)
        {
            if (value.Type != 0) yield return value;
            yield break;
        }
        if (depth >= 8 || !types.TryGetValue(value.Data >> 16, out var list)) yield break;
        // Only app labels follow the UI language. Keep the original resource
        // scoring for version names, icons and all their nested references.
        foreach (var c in list.OrderByDescending(c => chineseLabel.HasValue ? LabelRank(c, chineseLabel.Value) : Score(c)))
        {
            if (--lookups < 0) throw Chunk.Invalid();
            var found = Lookup(c, (int)(value.Data & 0xffff));
            if (found.IsRef && found.Data == value.Data) continue;
            foreach (var match in Resolve(found, depth + 1, chineseLabel)) yield return match;
        }
    }

    public string String(AndroidValue value, bool? chineseLabel = null) =>
        Resolve(value, chineseLabel: chineseLabel).Select(v => v.AsString()).FirstOrDefault(s => !string.IsNullOrWhiteSpace(s));
}
