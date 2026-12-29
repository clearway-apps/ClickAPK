using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text.RegularExpressions;
using static ClickAPK.Localization;

namespace ClickAPK.Packages;

public sealed class PackageInfo
{
    public string FilePath { get; internal set; }
    public string PackageName { get; internal set; }
    // Keep both names for running and queued jobs without retaining the APK.
    internal (string Zh, string En) Labels { get; set; }
    public string Label => T(Labels.Zh, Labels.En);
    public string VersionName { get; internal set; }
    public string SplitName { get; internal set; }
    public long VersionCode { get; internal set; }
    public int MinSdk { get; internal set; }
    public int TargetSdk { get; internal set; }
    public byte[] Icon { get; internal set; }
    internal bool Container { get; set; }
}

public sealed class DeviceSpec
{
    public int Sdk { get; set; }
    public int Density { get; set; }
    public string[] Abis { get; set; } = Array.Empty<string>();
    public string Locale { get; set; }
}

public sealed class PreparedPackage
{
    public string[] Apks { get; internal set; }
    public Dictionary<string, string> Obbs { get; } = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
}

public static class PackageReader
{
    private const int MiB = 1024 * 1024;
    private const long MaxFile = 2L * 1024 * MiB;
    private static readonly Regex PackageId = new Regex(@"\A[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)*\z", RegexOptions.CultureInvariant);

    // Clip actual output as well as advertised length. Entry sizes are supplied by the input.
    private static void Copy(ZipArchiveEntry entry, Stream target, long limit, uint? checksum = null)
    {
        if (entry.Length > limit) throw new InvalidDataException(T("安装包中的文件过大。", "A file in this package is too large."));
        using var input = entry.Open();
        byte[] buffer = new byte[81920];
        long total = 0;
        uint crc = uint.MaxValue;
        int n;
        while ((n = input.Read(buffer, 0, buffer.Length)) > 0)
        {
            total += n;
            if (total > entry.Length) throw new InvalidDataException(T("压缩包中的文件大小不匹配。", "A file in this archive has an unexpected size."));
            if (checksum.HasValue) crc = ZipIntegrity.Update(crc, buffer, n);
            target.Write(buffer, 0, n);
        }
        if (total != entry.Length) throw new InvalidDataException(T("压缩包中的文件不完整。", "A file in this archive is incomplete."));
        if (checksum.HasValue && ~crc != checksum.Value) throw new InvalidDataException(T("安装包文件校验失败，请重新获取文件。", "Package verification failed. Download the file again."));
    }

    internal static byte[] Bytes(ZipArchiveEntry entry, int limit)
    {
        if (entry == null) return null;
        if (entry.Length > limit) throw new InvalidDataException(T("安装包中的资源过大。", "A resource in this package is too large."));
        var bytes = new byte[(int)entry.Length];
        using var stream = new MemoryStream(bytes, true);
        Copy(entry, stream, limit);
        return bytes;
    }

    private static FileStream Open(string path)
        => new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);

    private enum ReadMode { Manifest, InfoTip, Preview }

    public static PackageInfo Read(string path) => ReadFile(path, ReadMode.Preview);
    public static PackageInfo ReadInfoTip(string path) => ReadFile(path, ReadMode.InfoTip);

    private static PackageInfo ReadFile(string path, ReadMode mode)
    {
        path = Path.GetFullPath(path);
        using var input = Open(path);
        using var zip = new ZipArchive(input, ZipArchiveMode.Read);
        if (zip.GetEntry("AndroidManifest.xml") != null) return ReadApk(zip, path, mode);

        // Explorer can supply an IStream whose backing file has no original extension.
        var entries = Entries(zip);
        var meta = ReadXapkManifest(zip);
        var apk = BaseEntry(entries, meta);
        var result = ReadNested(apk, path, mode);
        if (result.SplitName != null || (!string.IsNullOrEmpty(meta?.Package) && result.PackageName != meta.Package))
            throw new InvalidDataException(T("未找到匹配的主 APK，请检查安装包。", "No matching base APK was found. Check the package."));
        result.Container = true;
        if (mode == ReadMode.Preview)
        {
            result.Labels = (result.Labels.Zh ?? meta?.Name, result.Labels.En ?? meta?.Name);
            if (result.Icon == null && zip.GetEntry("icon.png") != null)
                result.Icon = TryRender(zip, new ResourceTable(null), new AndroidValue(3, 0, "icon.png"), default);
        }
        return result;
    }

    private static ZipArchiveEntry BaseEntry(List<ZipArchiveEntry> entries, Xapk meta)
    {
        string declared = meta?.Splits?.FirstOrDefault(s => s?.Id == "base")?.File;
        return entries.Where(IsApk)
            .OrderBy(e => e.FullName == declared ? -1 : Priority(e.Name, meta?.Package))
            .FirstOrDefault() ?? throw new InvalidDataException(T("压缩包中未找到 APK。", "This archive contains no APKs."));
    }

    private static PackageInfo ReadNested(ZipArchiveEntry apk, string path, ReadMode mode)
    {
        using var nested = Nested(apk);
        using var inner = new ZipArchive(nested, ZipArchiveMode.Read);
        return ReadApk(inner, path, mode);
    }

    private static Stream Nested(ZipArchiveEntry entry)
    {
        if (entry.Length > MaxFile) throw new InvalidDataException(T("主 APK 过大。", "The base APK is too large."));
        Stream output = entry.Length <= 24 * MiB
            ? new MemoryStream((int)entry.Length)
            : new FileStream(Path.Combine(Path.GetTempPath(), Path.GetRandomFileName()), FileMode.CreateNew,
                             FileAccess.ReadWrite, FileShare.None, 81920, FileOptions.DeleteOnClose);
        try { Copy(entry, output, MaxFile); output.Position = 0; return output; }
        catch { output.Dispose(); throw; }
    }

    private static int Priority(string name, string package)
    {
        name = name.ToLowerInvariant();
        if (name == "base-master.apk" || name == "base.apk" || name == package?.ToLowerInvariant() + ".apk") return 0;
        if (name == "universal.apk" || name.StartsWith("base-master_", StringComparison.Ordinal)) return 1;
        if (name.StartsWith("config.") || name.StartsWith("split_") || name.StartsWith("base-")) return 3;
        return 2;
    }

    private static int Number(AndroidValue value)
    {
        return int.TryParse(value.AsString(), NumberStyles.None, CultureInfo.InvariantCulture, out int n) ? n : 0;
    }

    private static PackageInfo ReadApk(ZipArchive zip, string path, ReadMode mode)
    {
        var manifest = zip.GetEntry("AndroidManifest.xml");
        if (manifest == null || zip.Entries.Count(e => e.FullName == "AndroidManifest.xml") != 1)
            throw new InvalidDataException(T("APK 缺少唯一的 AndroidManifest.xml。", "The APK must contain exactly one AndroidManifest.xml."));
        var root = AndroidXml.Read(Bytes(manifest, 8 * MiB), true);
        string package = root["package"].Text;
        if (root.Name != "manifest" || package == null || package.Length > 223 || !PackageId.IsMatch(package))
            throw new InvalidDataException(T("APK 清单中的包名缺失或无效。", "The package name in the APK manifest is missing or invalid."));
        var sdk = mode == ReadMode.InfoTip ? null : root.Children.FirstOrDefault(e => e.Name == "uses-sdk");
        var versionName = root["versionName"];
        string split = root["split"].Text;
        var info = new PackageInfo {
            FilePath = path, PackageName = package, SplitName = string.IsNullOrEmpty(split) ? null : split,
            VersionCode = ((long)Number(root["versionCodeMajor"]) << 32) | (uint)Number(root["versionCode"]),
            VersionName = versionName.AsString(),
            MinSdk = sdk == null ? 0 : Number(sdk["minSdkVersion"]),
            TargetSdk = sdk == null ? 0 : Number(sdk["targetSdkVersion"])
        };
        // Hover only needs resources.arsc when the version name is a resource reference.
        if (mode == ReadMode.Manifest || (mode == ReadMode.InfoTip && !versionName.IsRef)) return info;
        var app = mode == ReadMode.Preview ? root.Children.FirstOrDefault(e => e.Name == "application") : null;
        var table = new ResourceTable(null);
        try
        {
            table = new ResourceTable(Bytes(zip.GetEntry("resources.arsc"), 64 * MiB));
            info.VersionName = table.String(versionName);
            if (app != null)
                info.Labels = (table.String(app["label"], chineseLabel: true), table.String(app["label"], chineseLabel: false));
        }
        catch (InvalidDataException) { /* Package identity comes from the manifest. Resource metadata is optional. */ }
        if (app != null) info.Icon = TryRender(zip, table, app["icon"], app["roundIcon"]);
        return info;
    }

    private static byte[] TryRender(ZipArchive zip, ResourceTable table, AndroidValue icon, AndroidValue round)
    {
        try { return new IconRenderer(zip, table).Render(icon, round); }
        catch (Exception e) when (e is InvalidDataException || e is IOException || e is ArgumentException ||
            e is DllNotFoundException || e is TypeInitializationException || e is NotSupportedException)
        {
            return null; // An unsupported icon must not make an otherwise valid APK uninstallable.
        }
    }

    public static IEnumerable<string[]> Group(string[] paths)
    {
        if (paths == null) throw new ArgumentNullException(nameof(paths));
        // A single item is always its own task, including a container. Avoid
        // decompressing the complete base APK twice during a normal double-click.
        if (paths.Length == 1) return new[] { new[] { paths[0] } };
        var groups = new List<(int Index, string[] Files)>();
        var inputs = paths.Select((p, i) => (Index: i, File: p, Info: ReadFile(p, ReadMode.Manifest))).ToArray();
        foreach (var item in inputs.Where(it => it.Info.Container))
            groups.Add((item.Index, new[] { item.File }));
        foreach (var set in inputs.Where(it => !it.Info.Container)
                     .GroupBy(it => (it.Info.PackageName, it.Info.VersionCode)))
        {
            if (set.All(it => it.Info.SplitName == null))
            {
                foreach (var item in set) groups.Add((item.Index, new[] { item.File }));
                continue;
            }
            Validate(set.Select(it => it.Info));
            groups.Add((set.First().Index, set.OrderBy(it => it.Info.SplitName != null).Select(it => it.File).ToArray()));
        }
        return groups.OrderBy(g => g.Index).Select(g => g.Files);
    }

    private static void Validate(IEnumerable<PackageInfo> files)
    {
        var list = files.ToArray();
        if (list.Count(x => x.SplitName == null) != 1 ||
            list.Any(x => x.PackageName != list[0].PackageName || x.VersionCode != list[0].VersionCode) ||
            list.Select(x => x.SplitName).Distinct(StringComparer.Ordinal).Count() != list.Length)
            throw new InvalidDataException(T("分包组合不明确。请选择一个主 APK 和同包名、同版本、不重复的分包。", "Select one base APK and unique splits with the same package name and version."));
    }

    private static List<ZipArchiveEntry> Entries(ZipArchive zip)
    {
        var files = new List<ZipArchiveEntry>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (zip.Entries.Count > 8192) throw new InvalidDataException(T("压缩包中的条目过多。", "This archive contains too many entries."));
        foreach (var entry in zip.Entries)
        {
            string name = entry.FullName;
            if (name.StartsWith("__MACOSX/", StringComparison.OrdinalIgnoreCase) || name.EndsWith("/", StringComparison.Ordinal)) continue;
            if (name.Length > 1024 || name.IndexOfAny(new[] { '\\', ':', '\0' }) >= 0 ||
                name.Split('/').Any(x => x.Length == 0 || x == "." || x == "..") || !seen.Add(name))
                throw new InvalidDataException(T("压缩包包含不安全或重复的路径。", "This archive contains unsafe or duplicate paths."));
            files.Add(entry);
        }
        return files;
    }

    private static bool IsApk(ZipArchiveEntry entry) => entry.FullName.EndsWith(".apk", StringComparison.OrdinalIgnoreCase);
    private static bool IsObb(ZipArchiveEntry entry) => entry.FullName.EndsWith(".obb", StringComparison.OrdinalIgnoreCase);

    [DataContract]
    private sealed class Xapk
    {
        [DataMember(Name = "package_name")] public string Package { get; set; }
        [DataMember(Name = "name")] public string Name { get; set; }
        [DataMember(Name = "expansions")] public XapkItem[] Expansions { get; set; }
        [DataMember(Name = "split_apks")] public XapkItem[] Splits { get; set; }
    }
    [DataContract]
    private sealed class XapkItem
    {
        [DataMember(Name = "file")] public string File { get; set; }
        [DataMember(Name = "id")] public string Id { get; set; }
    }

    private static Xapk ReadXapkManifest(ZipArchive zip)
    {
        var manifest = zip.GetEntry("manifest.json");
        if (manifest == null) return null;
        try
        {
            using var input = new MemoryStream(Bytes(manifest, MiB), false);
            return (Xapk)new DataContractJsonSerializer(typeof(Xapk)).ReadObject(input);
        }
        catch (SerializationException ex) { throw new InvalidDataException(T("无法读取 XAPK 的 manifest.json。", "Could not read manifest.json in the XAPK."), ex); }
    }

    /// <summary>Prepare device-specific files under a caller-owned task directory. Inputs are snapshots.</summary>
    public static PreparedPackage Prepare(string[] paths, string directory, DeviceSpec spec)
    {
        if (paths == null || paths.Length == 0) throw new InvalidDataException(T("没有可安装的文件。", "No files to install."));
        spec ??= new DeviceSpec();
        using var input = Open(paths[0]);
        using var zip = new ZipArchive(input, ZipArchiveMode.Read);
        if (zip.GetEntry("AndroidManifest.xml") != null)
        {
            var standalone = paths.Select(p => ReadFile(p, ReadMode.Manifest)).ToList();
            if (standalone.Any(a => a.Container)) throw new InvalidDataException(T("不能将压缩包当作单独的 APK 分包。", "An archive cannot be used as an individual split APK."));
            return Select(standalone, spec, false);
        }
        if (paths.Length != 1) throw new InvalidDataException(T("每次只能解压一个安装包。", "Extract one package at a time."));
        string staging = Path.Combine(Path.GetFullPath(directory), "split-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(staging);
        try
        {
            var entries = Entries(zip);
            var checksums = ZipIntegrity.Checksums(input, zip);
            var meta = ReadXapkManifest(zip);
            var toc = zip.GetEntry("toc.pb");
            var selected = toc == null ? null : BundleTargeting.Choose(Bytes(toc, 16 * MiB), spec);
            var files = entries.Where(e => IsApk(e) && (selected == null || selected.Contains(e.FullName))).ToArray();
            if (files.Length == 0 || files.Length > 1024 || (selected != null && selected.Count != files.Length))
                throw new InvalidDataException(T("缺少设备需要的 APK，或分包数量异常。", "A required APK is missing or the split count is invalid."));
            foreach (var split in meta?.Splits ?? Array.Empty<XapkItem>())
                if (split?.File == null || !files.Any(f => f.FullName == split.File))
                    throw new InvalidDataException(T("XAPK 清单中声明的分包不完整。", "Some splits listed in the XAPK manifest are missing."));
            long remaining = 8L * 1024 * MiB;
            string Extract(ZipArchiveEntry entry, string localName)
            {
                if (entry.Length == 0 || (remaining -= entry.Length) < 0)
                    throw new InvalidDataException(T("安装包包含空文件或解压后过大。", "The package contains empty files or exceeds the extraction size limit."));
                string path = Path.Combine(staging, localName);
                using var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                Copy(entry, output, MaxFile, checksums[entry]);
                return path;
            }
            var apks = new List<PackageInfo>();
            foreach (var entry in files)
            {
                string path = Extract(entry, apks.Count.ToString(CultureInfo.InvariantCulture) + ".apk");
                using var apk = Open(path);
                using var inner = new ZipArchive(apk, ZipArchiveMode.Read);
                apks.Add(ReadApk(inner, path, ReadMode.Manifest));
            }

            var result = Select(apks, spec, toc != null);
            string package = apks[0].PackageName;
            // Never let the package used by the preview, version check or
            // uninstall prompt differ from the one sent to this device.
            var previewEntry = BaseEntry(entries, meta);
            int previewIndex = Array.IndexOf(files, previewEntry);
            var preview = previewIndex < 0 ? ReadNested(previewEntry, paths[0], ReadMode.Manifest) : apks[previewIndex];
            if (preview.SplitName != null || preview.PackageName != package || preview.VersionCode != apks[0].VersionCode)
                throw new InvalidDataException(T("预览与设备安装包的包名或版本不一致，已停止安装。", "Installation stopped. The package name or version differs from the preview."));
            if (!string.IsNullOrEmpty(meta?.Package) && meta.Package != package)
                throw new InvalidDataException(T("XAPK 与主 APK 的包名不一致。", "The XAPK and base APK have different package names."));
            var kinds = new HashSet<string>();
            foreach (var entry in entries.Where(IsObb))
            {
                // The expansion version belongs to its first APK and can differ from today's version.
                var match = Regex.Match(entry.Name, @"\A(main|patch)\.[0-9]{1,10}\." + Regex.Escape(package) + @"\.obb\z");
                if (!match.Success || !kinds.Add(match.Groups[1].Value))
                    throw new InvalidDataException(T("OBB 文件名、包名或数量异常。", "The OBB file names, package name or file count are invalid."));
                result.Obbs.Add(entry.Name, Extract(entry, entry.Name));
            }
            foreach (var expansion in meta?.Expansions ?? Array.Empty<XapkItem>())
                if (expansion?.File == null || !result.Obbs.ContainsKey(expansion.File.Split('/').Last()))
                    throw new InvalidDataException(T("XAPK 清单中声明的 OBB 文件不完整。", "Some OBB files listed in the XAPK manifest are missing."));
            return result;
        }
        catch
        {
            try { Directory.Delete(staging, true); } catch (IOException) { }
            throw;
        }
    }

    private static PreparedPackage Select(List<PackageInfo> apks, DeviceSpec spec, bool hasTable)
    {
        Validate(apks);
        if (spec.Sdk > 0 && apks.Any(x => x.MinSdk > spec.Sdk))
            throw new InvalidDataException(T("设备 Android 版本低于安装包要求。", "This package requires a newer version of Android."));
        var matches = hasTable ? apks : BundleTargeting.SelectLoose(apks, spec);
        var files = matches.OrderBy(x => x.SplitName != null).Select(x => x.FilePath).ToArray();
        if (files.Sum(f => (long)f.Length + 3) > 32000)
            throw new InvalidDataException(T("所选分包路径总长超出 Windows 命令行限制，请减少分包数量。", "The combined file paths exceed the Windows command line limit. Select fewer splits."));
        return new PreparedPackage { Apks = files };
    }
}
