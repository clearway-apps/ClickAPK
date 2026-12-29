using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Xml;
using System.Xml.Linq;
using static ClickAPK.Localization;

namespace ClickAPK.Packages;

// All offsets are checked relative to the enclosing Android chunk, including in
// resources.arsc. A malformed child must never borrow bytes from its neighbour.
internal readonly struct Chunk
{
    private readonly byte[] data;
    private readonly int start;
    public readonly int Size;
    public int Kind => U16(0);
    public int Header => U16(2);

    private Chunk(byte[] source, int offset, int available)
    {
        data = source;
        start = offset;
        Size = available;
        int size = I32(4);
        if (Header < 8 || size < Header || size > available) throw Invalid();
        Size = size;
    }

    public static InvalidDataException Invalid() => new InvalidDataException(T("Android 资源或清单格式不正确。", "The Android resources or manifest are invalid."));
    public static Chunk Root(byte[] data) => new Chunk(data, 0, data.Length);
    public IEnumerable<Chunk> Children()
    {
        for (int p = Header; p < Size;)
        {
            var child = new Chunk(data, start + p, Size - p);
            yield return child;
            p += child.Size;
        }
    }

    private int At(int offset, int length)
    {
        if (offset < 0 || length < 0 || offset > Size - length) throw Invalid();
        return start + offset;
    }

    public byte Byte(int offset) => data[At(offset, 1)];
    public ushort U16(int offset) => BitConverter.ToUInt16(data, At(offset, 2));
    public int I32(int offset) => BitConverter.ToInt32(data, At(offset, 4));
    public uint U32(int offset) => unchecked((uint)I32(offset));

    private int ReadLength8(ref int offset)
    {
        int value = Byte(offset++);
        return value < 128 ? value : ((value & 127) << 8) | Byte(offset++);
    }

    // Resolve just the used strings. An APK can have hundreds of thousands of resources.
    public string String(int index)
    {
        if (index == -1) return null;
        int count = I32(8);
        if (Kind != 1 || Header < 28 || index < 0 || index >= count || count > (Size - Header) / 4)
            throw Invalid();
        int entries = I32(20);
        int offset = I32(Header + index * 4);
        if (entries < Header + count * 4 || offset < 0 || offset > Size - entries) throw Invalid();
        offset += entries;
        if ((I32(16) & 256) != 0)
        {
            ReadLength8(ref offset); // number of UTF-16 code units
            int bytes = ReadLength8(ref offset);
            return Encoding.UTF8.GetString(data, At(offset, bytes), bytes);
        }

        int chars = U16(offset);
        offset += 2;
        if ((chars & 0x8000) != 0)
        {
            chars = ((chars & 0x7fff) << 16) | U16(offset);
            offset += 2;
        }
        if (chars > 65536) throw Invalid();
        return Encoding.Unicode.GetString(data, At(offset, chars * 2), chars * 2);
    }
}

internal readonly struct AndroidValue
{
    public readonly int Type;
    public readonly uint Data;
    public readonly string Text;
    public bool IsRef => (Type == 1 || Type == 7) && Data != 0;

    public AndroidValue(int type, uint data, string text = null)
    {
        Type = type;
        Data = data;
        Text = text;
    }

    public string AsString() => Text ?? (Type == 16 || Type == 17 ? Data.ToString(CultureInfo.InvariantCulture) : null);
    public float Float(float fallback = 0)
    {
        if (Type == 4) return BitConverter.ToSingle(BitConverter.GetBytes(Data), 0);
        return float.TryParse(AsString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var f) ? f : fallback;
    }
}

internal sealed class AndroidXml
{
    public readonly string Name;
    private readonly Dictionary<string, AndroidValue> attributes = new Dictionary<string, AndroidValue>();
    public readonly List<AndroidXml> Children = new List<AndroidXml>();
    public AndroidValue this[string key] => attributes.TryGetValue(key, out var v) ? v : default;
    private AndroidXml(string name) { Name = name; }

    private void Add(string name, AndroidValue value)
    {
        if (string.IsNullOrEmpty(name) || attributes.ContainsKey(name)) throw Chunk.Invalid();
        attributes.Add(name, value);
    }

    public static AndroidXml Read(byte[] data, bool manifest = false)
    {
        if (data.Length < 8) throw Chunk.Invalid();
        if (data[0] != 3) return ReadText(data, manifest);
        Chunk xml = Chunk.Root(data);
        if (xml.Kind != 3) throw Chunk.Invalid();
        Chunk strings = default;
        var stack = new Stack<AndroidXml>();
        AndroidXml root = null;
        int nodes = 0, textBudget = 4000000;
        foreach (var child in xml.Children())
        {
            if (child.Kind == 1) strings = child;
            if (child.Kind == 0x0103)
            {
                if (stack.Count == 0) throw Chunk.Invalid();
                stack.Pop();
            }
            if (child.Kind != 0x0102) continue;
            if (++nodes > 65536 || stack.Count > 64) throw Chunk.Invalid();
            // Only the direct children of <manifest> contain relevant metadata.
            if (manifest && stack.Count >= 2) { stack.Push(null); continue; }
            int p = child.Header;
            string name = strings.String(child.I32(p + 4));
            if (name == null || name.Length > 256) throw Chunk.Invalid();
            var node = new AndroidXml(name);
            if (stack.Count == 0)
            {
                if (root != null) throw Chunk.Invalid();
                root = node;
            }
            else stack.Peek().Children.Add(node);
            stack.Push(node);
            if (manifest && name != "manifest" && name != "application" && name != "uses-sdk") continue;
            int step = child.U16(p + 10), count = child.U16(p + 12);
            p += child.U16(p + 8);
            if (step < 20 || count > 1024 || count > (child.Size - p) / step) throw Chunk.Invalid();
            for (int i = 0; i < count; i++, p += step)
            {
                string ns = strings.String(child.I32(p));
                if (ns != null && ns != "http://schemas.android.com/apk/res/android") continue;
                string key = strings.String(child.I32(p + 4));
                if (key == null || key.Length > 256) throw Chunk.Invalid();
                if (manifest && key == "package" && ns != null) continue;
                int type = child.Byte(p + 15);
                int value = child.I32(p + 16);
                string text = type == 3 ? strings.String(value) : type == 0 ? strings.String(child.I32(p + 8)) : null;
                if ((textBudget -= key.Length + (text?.Length ?? 0)) < 0) throw Chunk.Invalid();
                node.Add(key, new AndroidValue(type, unchecked((uint)value), text));
            }
        }
        if (stack.Count != 0 || root == null) throw Chunk.Invalid();
        return root;
    }

    private static AndroidXml ReadText(byte[] bytes, bool manifest)
    {
        try
        {
            using var reader = XmlReader.Create(new MemoryStream(bytes, false), new XmlReaderSettings {
                DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 4000000
            });
            AndroidXml Parse(XElement e, int depth)
            {
                if (depth > 64) throw Chunk.Invalid();
                var node = new AndroidXml(e.Name.LocalName);
                foreach (var a in e.Attributes())
                {
                    if (a.IsNamespaceDeclaration || (a.Name.NamespaceName != "" &&
                        a.Name.NamespaceName != "http://schemas.android.com/apk/res/android")) continue;
                    if (a.Name.LocalName == "package" && a.Name.NamespaceName != "") continue;
                    node.Add(a.Name.LocalName, new AndroidValue(3, 0, a.Value));
                }
                if (!manifest || depth == 0)
                    foreach (var child in e.Elements()) node.Children.Add(Parse(child, depth + 1));
                return node;
            }
            return Parse(XElement.Load(reader), 0);
        }
        catch (XmlException ex) { throw new InvalidDataException(T("无法读取安装包的 XML。", "Could not read the XML in this package."), ex); }
    }
}
