using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using static ClickAPK.Localization;

namespace ClickAPK.Packages;

// Bundletool schema: https://github.com/google/bundletool/tree/master/src/main/proto
// Read just the BuildApksResult and targeting fields needed for a local install.
// No Java runtime, bundletool process or untrusted filenames used to extract files.
internal static class BundleTargeting
{
    private static readonly string[] Abi = { "", "armeabi", "armeabi-v7a", "arm64-v8a", "x86", "x86_64", "mips", "mips64", "riscv64" };
    private static readonly int[] Dpi = { 0, 1, 120, 160, 213, 240, 320, 480, 640 };
    private static readonly string[] DpiNames = { "", "nodpi", "ldpi", "mdpi", "tvdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi" };
    private static string NormalizeAbi(string v) => v.Trim().ToLowerInvariant().Replace('-', '_');
    private static string Language(string locale) => (locale ?? "").Split('-', '_')[0].ToLowerInvariant();

    private static int BestDensity(IEnumerable<int> densities, int target)
    {
        int best = 0;
        foreach (int d in densities.Where(x => x > 0 && x < 65536).Distinct().OrderBy(x => x))
        {
            if (best == 0 || target >= d) best = d;
            else if (target > best && ((long)2 * best - target) * d <= (long)target * target) best = d;
        }
        return best;
    }

    // XAPK and loose split sets often have no toc.pb. Only filter recognised
    // configuration splits, never a feature whose name happens to be an ABI.
    public static List<PackageInfo> SelectLoose(List<PackageInfo> files, DeviceSpec spec)
    {
        var selected = new List<PackageInfo>(files);
        var groups = files.Where(x => x.SplitName != null &&
             (x.SplitName.StartsWith("config.", StringComparison.Ordinal) || x.SplitName.Contains(".config.")))
             .GroupBy(x => x.SplitName.Substring(0, x.SplitName.LastIndexOf('.')));
        foreach (var group in groups)
        {
            var byAbi = new Dictionary<string, PackageInfo>();
            var byDpi = new Dictionary<int, PackageInfo>();
            foreach (var file in group)
            {
                string qualifier = file.SplitName.Substring(file.SplitName.LastIndexOf('.') + 1);
                var abi = Abi.FirstOrDefault(a => NormalizeAbi(a) == NormalizeAbi(qualifier));
                int density = Array.IndexOf(DpiNames, qualifier);
                if (!string.IsNullOrEmpty(abi)) byAbi[NormalizeAbi(abi)] = file;
                if (density > 1) byDpi[Dpi[density]] = file;
            }
            if (byAbi.Count > 0 && spec.Abis?.Length > 0)
            {
                string winner = spec.Abis.Select(NormalizeAbi).FirstOrDefault(byAbi.ContainsKey);
                if (winner == null) throw new InvalidDataException(T("分包中未包含适用此设备的 CPU 架构。", "None of the splits support this device’s CPU architecture."));
                foreach (var pair in byAbi) if (pair.Key != winner) selected.Remove(pair.Value);
            }
            if (byDpi.Count > 1 && spec.Density > 0)
            {
                int winner = BestDensity(byDpi.Keys, spec.Density);
                foreach (var pair in byDpi) if (pair.Key != winner) selected.Remove(pair.Value);
            }
        }
        return selected;
    }

    public static HashSet<string> Choose(byte[] toc, DeviceSpec spec)
    {
        var root = new Message(toc, 0, toc.Length);
        var result = new HashSet<string>(StringComparer.Ordinal);
        foreach (var variant in root.All(1).OrderByDescending(v => v.Number(3)))
        {
            if (!Matches(variant.Child(1), spec, true)) continue;
            foreach (var set in variant.All(2))
            {
                var module = set.Child(1);
                if (module.Number(3) != 0 || module.Number(2) != 0 || module.Number(6) >= 2) continue;
                var condition = module.Child(5);
                if (condition.All(2).Any() || condition.All(3).Any() || condition.All(5).Any())
                    throw new InvalidDataException(T("暂不支持按设备特性、国家或设备组分发的 APKS 模块。", "APKS modules targeting device features, countries or device groups are not supported yet."));
                if (!MatchesSdk(condition.Child(1), spec)) continue;
                SelectSet(result, set, spec);
            }
            if (result.Count != 0) break; // Never combine different variants.
        }
        if (result.Count == 0) throw new InvalidDataException(T("APKS 中没有匹配设备版本或架构的安装包。", "No APK in this archive matches the device’s Android version or CPU architecture."));
        foreach (var assets in root.All(3))
        {
            var metadata = assets.Child(1);
            if (metadata.Number(2) != 0 || metadata.Number(4) >= 2) continue;
            if (metadata.Child(6).Length > 0) throw new InvalidDataException(T("暂不支持有条件分发的资源包。", "Conditional asset delivery is not supported yet."));
            SelectSet(result, assets, spec);
        }
        return result;
    }

    private static void SelectSet(HashSet<string> result, Message set, DeviceSpec spec)
    {
        bool abiRequired = false, abiSelected = false;
        foreach (var apk in set.All(2))
        {
            // Split, standalone or asset slice. Skip instant, APEX, system and archived APKs.
            if (!apk.All(3).Any() && !apk.All(4).Any() && !apk.All(7).Any()) continue;
            var target = apk.Child(1);
            bool abi = target.Child(1).Length > 0;
            abiRequired |= abi;
            if (!Matches(target, spec, false)) continue;
            if (target.Child(6).Length > 0 || target.Child(7).Length > 0 || target.Child(8).Length > 0 ||
                target.Child(9).Length > 0 || target.Child(10).Length > 0 || target.Child(11).Length > 0)
                throw new InvalidDataException(T("此 APKS 含暂不支持的设备定向条件。", "This APKS uses unsupported device targeting criteria."));
            abiSelected |= abi;
            string name = apk.Child(2).Utf8;
            if (string.IsNullOrEmpty(name) || !result.Add(name)) throw InvalidToc();
        }
        if (abiRequired && !abiSelected) throw new InvalidDataException(T("APKS 分包与设备 CPU 架构不兼容。", "These splits do not support the device’s CPU architecture."));
    }

    private static bool MatchesSdk(Message sdk, DeviceSpec spec)
    {
        if (sdk.Length == 0) return true;
        if (spec.Sdk <= 0) throw new InvalidDataException(T("无法获取设备 SDK 版本，不能选择 APKS 分包。", "Cannot select splits without the device’s SDK version."));
        int Minimum(Message target) => target.Child(1).Number(1);
        int min = sdk.All(1).Select(Minimum).DefaultIfEmpty(0).Max();
        return spec.Sdk >= min && !sdk.All(2).Select(Minimum).Any(a => a > min && a <= spec.Sdk);
    }

    private static bool Matches(Message target, DeviceSpec spec, bool variant)
    {
        if (variant && (target.Child(4).Length > 0 || target.Child(5).Length > 0 || target.Child(6).Length > 0)) return false;
        if (!MatchesSdk(target.Child(variant ? 1 : 5), spec)) return false;
        var abi = target.Child(variant ? 2 : 1);
        if (abi.Length > 0)
        {
            if (spec.Abis == null || spec.Abis.Length == 0) throw new InvalidDataException(T("无法获取设备 CPU 架构。", "Could not determine the device’s CPU architecture."));
            var choices = abi.All(1).Select(v => v.Number(1)).ToArray();
            var all = new HashSet<int>(choices.Concat(abi.All(2).Select(v => v.Number(1))));
            int best = spec.Abis.Select(a => Array.FindIndex(Abi, x => NormalizeAbi(x) == NormalizeAbi(a)))
                .FirstOrDefault(x => x > 0 && all.Contains(x));
            if (choices.Length == 0 ? best != 0 : !choices.Contains(best)) return false;
        }
        var density = target.Child(variant ? 3 : 4);
        if (density.Length > 0)
        {
            if (spec.Density <= 0) throw new InvalidDataException(T("无法获取设备屏幕密度。", "Could not determine the device’s screen density."));
            int GetDpi(Message v) => v.Number(2) != 0 ? v.Number(2) : Dpi.ElementAtOrDefault(v.Number(1));
            var choices = density.All(1).Select(GetDpi).ToArray();
            if (!choices.Contains(BestDensity(choices.Concat(density.All(2).Select(GetDpi)), spec.Density))) return false;
        }
        if (!variant && !string.IsNullOrEmpty(spec.Locale))
        {
            var language = target.Child(3);
            var locale = Language(spec.Locale);
            if (language.All(1).Any()) return language.All(1).Any(v => Language(v.Utf8) == locale);
            if (language.All(2).Any(v => Language(v.Utf8) == locale)) return false;
        }
        return true;
    }

    private static InvalidDataException InvalidToc() => new InvalidDataException(T("无法读取 APKS 中的 toc.pb。", "Could not read toc.pb in the APKS."));

    // A bounded view over a protobuf message. Unknown fields are skipped by wire type.
    private readonly struct Message
    {
        private readonly byte[] data;
        private readonly int start;
        public readonly int Length;
        private readonly ulong value;
        public Message(byte[] source, int offset, int length, ulong scalar = 0)
        {
            data = source; start = offset; Length = length; value = scalar;
        }

        public string Utf8 => Length == 0 ? "" : Encoding.UTF8.GetString(data, start, Length);
        public int Number(int field) => (int)Child(field).value;
        public Message Child(int field) => All(field).FirstOrDefault();
        public IEnumerable<Message> All(int field)
        {
            int end = start + Length;
            int count = 0;
            for (int p = start; p < end;)
            {
                if (++count > 16384) throw InvalidToc();
                ulong tag = VarInt(ref p, end);
                if ((tag >> 3) == 0) throw InvalidToc();
                bool wanted = (tag >> 3) == (ulong)field;
                int kind = (int)(tag & 7);
                if (kind == 0)
                {
                    ulong scalar = VarInt(ref p, end);
                    if (wanted) yield return new Message(null, 0, 0, scalar);
                    continue;
                }
                ulong size = kind switch { 1 => 8, 2 => VarInt(ref p, end), 5 => 4, _ => throw InvalidToc() };
                if (size > (ulong)(end - p)) throw InvalidToc();
                if (wanted) yield return new Message(data, p, (int)size);
                p += (int)size;
            }
        }

        private ulong VarInt(ref int p, int end)
        {
            ulong n = 0;
            for (int shift = 0; shift <= 63 && p < end; shift += 7)
            {
                byte b = data[p++];
                n |= (ulong)(b & 127) << shift;
                if ((b & 128) == 0) return n;
            }
            throw InvalidToc();
        }
    }
}
