using System;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using SkiaSharp;

namespace ClickAPK.Packages;

internal sealed class IconRenderer
{
    private const int Pixels = 256;
    private readonly ZipArchive archive;
    private readonly ResourceTable table;
    private int layers = 32;
    private int nodes = 2048;
    private long imageBytes = 24 * 1024 * 1024;

    public IconRenderer(ZipArchive archive, ResourceTable table)
    {
        this.archive = archive;
        this.table = table;
    }

    public byte[] Render(AndroidValue icon, AndroidValue round)
    {
        using var image = new SKBitmap(Pixels, Pixels, SKColorType.Rgba8888, SKAlphaType.Premul);
        using var canvas = new SKCanvas(image);
        canvas.Clear(SKColors.Transparent);
        bool ok = Draw(canvas, icon, 0) || Draw(canvas, round, 0);
        if (!ok)
        {
            // Some split manifests do not contain a resolvable app icon in their own table.
            foreach (var e in archive.Entries.Where(e =>
                e.FullName.Equals("icon.png", StringComparison.OrdinalIgnoreCase) ||
                (e.FullName.StartsWith("res/", StringComparison.Ordinal) &&
                 (e.Name.StartsWith("ic_launcher.", StringComparison.Ordinal) ||
                  e.Name.StartsWith("ic_launcher_round.", StringComparison.Ordinal))))
                .OrderByDescending(e => e.Length).Take(5))
            {
                if (Draw(canvas, new AndroidValue(3, 0, e.FullName), 0)) { ok = true; break; }
            }
        }
        if (!ok) return null;
        using var encoded = image.Encode(SKEncodedImageFormat.Png, 100);
        return encoded?.ToArray();
    }

    private SKColor? Color(AndroidValue value)
    {
        if (value.Data == 0x0106000d && value.IsRef) return SKColors.Transparent;
        foreach (var c in table.Resolve(value))
        {
            if (c.Type >= 0x1c && c.Type <= 0x1f) return new SKColor(c.Data);
            if (c.Text != null && c.Text.StartsWith("#", StringComparison.Ordinal) &&
                SKColor.TryParse(c.Text, out var parsed)) return parsed;
        }
        return null;
    }

    private bool Draw(SKCanvas canvas, AndroidValue value, int depth)
    {
        if (depth > 8 || layers <= 0) return false;
        // Prefer Android's supplied legacy raster over approximating its adaptive mask.
        var candidates = table.Resolve(value).Take(64).OrderBy(v =>
            v.Text?.EndsWith(".xml", StringComparison.OrdinalIgnoreCase) == true ? 1 : 0);
        foreach (var candidate in candidates)
        {
            if (--layers < 0) return false;
            if (Color(candidate) is SKColor color)
            {
                using var paint = new SKPaint { Color = color };
                canvas.DrawRect(0, 0, Pixels, Pixels, paint);
                return true;
            }
            if (string.IsNullOrEmpty(candidate.Text)) continue;
            var entry = archive.GetEntry(candidate.Text);
            if (entry == null || entry.Length <= 0 || entry.Length > 8388608 || (imageBytes -= entry.Length) < 0) continue;
            var data = PackageReader.Bytes(entry, 8388608);
            if (candidate.Text.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
            {
                if (DrawNode(canvas, AndroidXml.Read(data), depth + 1)) return true;
                continue;
            }
            using var input = SKData.CreateCopy(data);
            using var codec = SKCodec.Create(input);
            if (codec == null || codec.Info.Width > 4096 || codec.Info.Height > 4096 ||
                codec.Info.Width <= 0 || codec.Info.Height <= 0) continue;
            using var raster = SKBitmap.Decode(codec);
            if (raster == null) continue;
            float ratio = (float)Pixels / Math.Max(raster.Width, raster.Height);
            float w = raster.Width * ratio, h = raster.Height * ratio;
            using var picture = SKImage.FromBitmap(raster);
            canvas.DrawImage(picture, SKRect.Create((Pixels - w) / 2, (Pixels - h) / 2, w, h),
                new SKSamplingOptions(SKFilterMode.Linear));
            return true;
        }
        return false;
    }

    private bool DrawNode(SKCanvas canvas, AndroidXml node, int depth)
    {
        if (--nodes < 0 || depth > 24) return false;
        using var restore = new SKAutoCanvasRestore(canvas, true);
        switch (node.Name)
        {
            case "adaptive-icon":
                // Adaptive icon layers use a 108 dp viewport with a 72 dp visible area.
                canvas.Translate(-Pixels / 4f, -Pixels / 4f);
                canvas.Scale(1.5f);
                var background = node.Children.FirstOrDefault(c => c.Name == "background");
                var foreground = node.Children.FirstOrDefault(c => c.Name == "foreground");
                if (background != null) DrawNode(canvas, background, depth + 1);
                return foreground != null && DrawNode(canvas, foreground, depth + 1);
            case "vector":
                float width = node["viewportWidth"].Float(), height = node["viewportHeight"].Float();
                if (!(width > 0 && height > 0)) return false;
                canvas.Scale(Pixels / width, Pixels / height);
                break;
            case "group":
                float x = node["pivotX"].Float(), y = node["pivotY"].Float();
                canvas.Translate(node["translateX"].Float() + x, node["translateY"].Float() + y);
                canvas.RotateDegrees(node["rotation"].Float());
                canvas.Scale(node["scaleX"].Float(1), node["scaleY"].Float(1));
                canvas.Translate(-x, -y);
                break;
            case "path":
            case "clip-path":
                string svg = table.String(node["pathData"]);
                if (string.IsNullOrEmpty(svg) || svg.Length > 65536) return false;
                using (var path = SKPath.ParseSvgPathData(svg))
                {
                    if (path == null) return false;
                    if (node["fillType"].Data == 1 || node["fillType"].Text == "evenOdd")
                        path.FillType = SKPathFillType.EvenOdd;
                    if (node.Name == "clip-path")
                    {
                        restore.Restore();
                        canvas.ClipPath(path);
                        return false;
                    }
                    bool painted = PaintPath(canvas, path, node, false);
                    return PaintPath(canvas, path, node, true) || painted;
                }
            case "solid":
                return Draw(canvas, node["color"], depth + 1);
            case "bitmap":
                return Draw(canvas, node["src"], depth + 1);
            case "foreground":
            case "background":
            case "item":
            case "inset":
                if (Draw(canvas, node["drawable"], depth + 1)) return true;
                break;
            case "shape":
            case "layer-list":
                break;
            default: return false;
        }
        bool result = false;
        foreach (var c in node.Children) result |= DrawNode(canvas, c, depth + 1);
        return result;
    }

    private bool PaintPath(SKCanvas canvas, SKPath path, AndroidXml node, bool stroke)
    {
        var color = Color(node[stroke ? "strokeColor" : "fillColor"]);
        float width = node["strokeWidth"].Float();
        if (!color.HasValue || (stroke && !(width > 0))) return false;
        float alpha = Math.Min(1, Math.Max(0, node[stroke ? "strokeAlpha" : "fillAlpha"].Float(1)));
        using var paint = new SKPaint {
            IsAntialias = true, Color = color.Value.WithAlpha((byte)(color.Value.Alpha * alpha)),
            Style = stroke ? SKPaintStyle.Stroke : SKPaintStyle.Fill, StrokeWidth = width
        };
        canvas.DrawPath(path, paint);
        return true;
    }
}
