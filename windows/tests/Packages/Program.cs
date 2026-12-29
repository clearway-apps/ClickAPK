using System.Globalization;
using ClickAPK.Packages;
using SkiaSharp;
using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

static class Program
{
    private static int passed;
    private static readonly string Temp = Path.Combine(Path.GetTempPath(), "ClickAPK 安装包 " + Guid.NewGuid().ToString("N"));
    private const string Package = "dev.clickapk.fixture";
    private static readonly DeviceSpec Arm = new DeviceSpec {
        Sdk = 35, Density = 480, Locale = "zh-CN", Abis = new[] { "arm64-v8a", "armeabi-v7a" }
    };
    private static readonly DeviceSpec X86 = new DeviceSpec {
        Sdk = 27, Density = 160, Locale = "en", Abis = new[] { "x86_64", "x86" }
    };

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception("Failed: " + message);
        Console.WriteLine("PASS: " + message);
        ++passed;
    }

    private static void Reject(Action action, string message)
    {
        try { action(); }
        catch (InvalidDataException) { Check(true, message); return; }
        throw new Exception("Accepted invalid input: " + message);
    }

    private static byte[] Text(string value) => Encoding.UTF8.GetBytes(value);

    private static string Zip(string name, params (string Name, byte[] Content)[] contents)
    {
        var path = Path.Combine(Temp, name);
        using var output = ZipFile.Open(path, ZipArchiveMode.Create);
        foreach (var (entry, bytes) in contents)
        {
            using var stream = output.CreateEntry(entry).Open();
            stream.Write(bytes, 0, bytes.Length);
        }
        return path;
    }

    private static string Manifest(string name, long version, string extra = "")
        => Zip(name, ("AndroidManifest.xml", Text($"<manifest package='{Package}' versionCode='{version}' {extra}><application label='示例'/></manifest>")));

    private static void Main()
    {
        Directory.CreateDirectory(Temp);
        try { Run(); Console.WriteLine($"Package tests: {passed} passed"); }
        finally { Directory.Delete(Temp, true); }
    }

    private static string EmptyPackageError()
    {
        try { PackageReader.Prepare(Array.Empty<string>(), Temp, Arm); }
        catch (InvalidDataException ex) { return ex.Message; }
        throw new Exception("Accepted empty package list");
    }

    private static void Run()
    {
        var originalLanguage = CultureInfo.CurrentUICulture;
        try
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("zh-CN");
            Check(EmptyPackageError() == "没有可安装的文件。", "Chinese package error");
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("en-US");
            Check(EmptyPackageError() == "No files to install.", "English package error independent of Android locale");
        }
        finally { CultureInfo.CurrentUICulture = originalLanguage; }
        string apk = Path.Combine(AppContext.BaseDirectory, "Fixtures", "fixture.apk");
        string apks = apk + "s";
        foreach (var path in new[] { apk, apks })
        {
            var tip = PackageReader.ReadInfoTip(path);
            Check(tip.PackageName == Package && tip.VersionName == "4.2.0" && tip.VersionCode == 42 &&
                  tip.Icon == null && tip.Label == null && tip.MinSdk == 0 && tip.TargetSdk == 0,
                  $"info tip resolves the version resource without preview data for {Path.GetExtension(path)}");
        }
        var literal = PackageReader.ReadInfoTip(Manifest("major.apk", 37, "versionCodeMajor='2' versionName='测试版'"));
        Check(literal.VersionName == "测试版" && literal.VersionCode == 8589934629L, "info tip with literal name and 64-bit version code");
        var unnamed = PackageReader.ReadInfoTip(Manifest("unnamed.apk", 1));
        Check(unnamed.PackageName == Package && unnamed.VersionCode == 1 && unnamed.VersionName == null,
              "info tip preserves identity without a version name");
        var info = PackageReader.Read(apk);
        Check(info.PackageName == Package && info.SplitName == null, "binary manifest package identity");
        try
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("zh-CN");
            Check(info.Label == "安装示例", "Chinese app name from compact resources");
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("en-US");
            Check(info.Label == "Click 测试", "same app falls back to the default name without an English resource");
        }
        finally { CultureInfo.CurrentUICulture = originalLanguage; }
        Check(info.VersionName == "4.2.0" && info.VersionCode == 42, "compact resource table and version");
        Check(info.MinSdk == 26 && info.TargetSdk == 35, "SDK levels");
        Check(info.Icon != null, "adaptive vector icon present");
        using (var image = SKBitmap.Decode(info.Icon))
        {
            Check(image.GetPixel(0, 0) == new SKColor(0xff005a9c) &&
                  image.Pixels.Any(x => x == SKColors.White), "adaptive icon background and vector foreground");
        }
        Check(PackageReader.Read(apks).PackageName == Package, "APKS base preview");
        var arm = PackageReader.Prepare(new[] { apks }, Temp, Arm);
        var x86 = PackageReader.Prepare(new[] { apks }, Temp, X86);
        string[] Names(PreparedPackage package) => package.Apks.Select(p => PackageReader.Read(p).SplitName ?? "base").OrderBy(x => x).ToArray();
        Check(Names(arm).SequenceEqual(new[] { "base", "config.arm64_v8a", "config.xxhdpi", "config.zh" }), "bundletool ARM64 / zh / xxhdpi");
        Check(Names(x86).SequenceEqual(new[] { "base", "config.mdpi", "config.x86_64" }), "bundletool x86_64 / en / mdpi");
        using var original = ZipFile.OpenRead(apks);
        byte[] Member(string name)
        {
            using var source = original.GetEntry(name).Open();
            using var output = new MemoryStream();
            source.CopyTo(output);
            return output.ToArray();
        }
        // Independently confirmed via bundletool extract-apks with the specs above.
        bool Exact(PreparedPackage package, params string[] names)
            => package.Apks.Length == names.Length && names.All(name =>
                package.Apks.Any(path => File.ReadAllBytes(path).SequenceEqual(Member("splits/base-" + name + ".apk"))));
        Check(Exact(arm, "master_2", "arm64_v8a_2", "xxhdpi_2", "zh_2"), "all ARM splits match bundletool byte for byte");
        Check(Exact(x86, "master", "mdpi", "x86_64"), "all x86 splits match bundletool byte for byte");
        Reject(() => PackageReader.Prepare(new[] { apks }, Temp, new DeviceSpec { Abis = new[] { "mips" }, Sdk = 34, Density = 240 }), "incompatible ABI");
        Reject(() => PackageReader.Prepare(new[] { apks }, Temp, new DeviceSpec { Sdk = 23 }), "incompatible SDK");
        var loose = Enumerable.Reverse(arm.Apks).ToArray();
        var grouped = PackageReader.Group(loose).Single();
        Check(grouped[0] == arm.Apks[0] && grouped.Length == loose.Length, "real splits group with base first");
        Check(PackageReader.Prepare(grouped, Temp, Arm).Apks.Length == grouped.Length, "prepare loose splits");
        Reject(() => PackageReader.Group(grouped.Skip(1).ToArray()).ToArray(), "orphan splits");
        var other = Manifest("other.apk", 43);
        var same = Manifest("same.apk", 42);
        var order = new[] { apk, apks, other, same };
        Check(PackageReader.Group(order).Select(g => g.Single()).SequenceEqual(order), "same package and same/different versions remain separate in input order");
        Reject(() => PackageReader.Group(new[] { apk, same, grouped[1] }), "ambiguous base for split");
        Reject(() => PackageReader.Prepare(new[] { other, grouped[1] }, Temp, Arm), "mixed versions");

        string main = $"main.37.{Package}.obb", patch = $"patch.42.{Package}.obb";
        string xapk = Zip("应用数据.xapk",
            ("manifest.json", Text($"{{\"package_name\":\"{Package}\",\"expansions\":[{{\"file\":\"{main}\"}},{{\"file\":\"{patch}\"}}]}}")),
            ("base.apk", File.ReadAllBytes(grouped[0])), ("config.arm64_v8a.apk", File.ReadAllBytes(grouped[1])),
            ($"Android/obb/{Package}/{main}", Text("main")), (patch, Text("patch")));
        var expanded = PackageReader.Prepare(new[] { xapk }, Temp, Arm);
        Check(expanded.Apks.Length == 2 && expanded.Obbs.Count == 2 && File.ReadAllText(expanded.Obbs[main]) == "main" &&
              Path.GetFileName(expanded.Obbs[patch]) == patch, "XAPK with old main and current patch OBB");
        var probe = Path.ChangeExtension(apk, "xapk");
        var xapkTip = PackageReader.ReadInfoTip(probe);
        Check(xapkTip.PackageName == "dev.clickapk.obbfixture" && xapkTip.VersionName == "4.2" &&
              xapkTip.VersionCode == 42 && xapkTip.Icon == null && xapkTip.Label == null, "XAPK base info tip");
        var resources = PackageReader.Prepare(new[] { probe }, Temp, Arm);
        Check(PackageReader.Read(probe).PackageName == "dev.clickapk.obbfixture" &&
              PackageReader.Read(resources.Apks.Single()).VersionCode == 42, "signed OBB probe APK and manifest");
        Check(new FileInfo(resources.Obbs["main.37.dev.clickapk.obbfixture.obb"]).Length == "ClickAPK main\n".Length * 131072 &&
              new FileInfo(resources.Obbs["patch.42.dev.clickapk.obbfixture.obb"]).Length == "ClickAPK patch\n".Length * 4096,
              "OBB probe main and patch payload sizes");
        string streamed = Path.Combine(Temp, "preview.apk");
        File.Copy(xapk, streamed);
        Check(PackageReader.Read(streamed).PackageName == Package, "preview without original file extension");
        int dirs = Directory.GetDirectories(Temp).Length;
        var bytes = File.ReadAllBytes(apk);
        foreach (var path in new[] { "../escape.apk", "/escape.apk", "C:/escape.apk", "..\\other.apk", "main.1.wrong.name.obb", $"main.37.{Package}.obb:extra.obb" })
        {
            var invalid = Zip(Guid.NewGuid() + ".xapk", ("base.apk", bytes), (path, bytes));
            Reject(() => PackageReader.Prepare(new[] { invalid }, Temp, Arm), "reject " + path);
        }
        var missing = Zip("missing.xapk", ("base.apk", bytes), ("manifest.json", Text($"{{\"expansions\":[{{\"file\":\"{main}\"}}]}}")));
        Reject(() => PackageReader.Prepare(new[] { missing }, Temp, Arm), "missing declared expansion");
        var missingSplit = Zip("missing-split.xapk", ("base.apk", bytes), ("manifest.json", Text("{\"split_apks\":[{\"file\":\"missing.apk\"}]}")));
        Reject(() => PackageReader.Prepare(new[] { missingSplit }, Temp, Arm), "missing declared split");
        string inconsistent = Zip("mismatch.apks",
            ("base.apk", File.ReadAllBytes(other)), ("toc.pb", Member("toc.pb")),
            ("splits/base-master.apk", Member("splits/base-master.apk")),
            ("splits/base-mdpi.apk", Member("splits/base-mdpi.apk")),
            ("splits/base-x86_64.apk", Member("splits/base-x86_64.apk")));
        Reject(() => PackageReader.Prepare(new[] { inconsistent }, Temp, X86), "selected APKS variant does not match preview");
        var mismatch = Zip("mismatch.xapk", ("base.apk", bytes), ("manifest.json", Text("{\"package_name\":\"stranger.package\"}")));
        Reject(() => PackageReader.Prepare(new[] { mismatch }, Temp, Arm), "XAPK metadata must match manifest");
        var badToc = Zip("invalid.apks", ("base.apk", bytes), ("toc.pb", new byte[] { 10, 127, 1 }));
        Reject(() => PackageReader.Prepare(new[] { badToc }, Temp, Arm), "truncated toc");
        var corrupt = Zip("damaged.xapk", ("base.apk", bytes), (main, Text("content")));
        byte[] archive = File.ReadAllBytes(corrupt);
        int lastHeader = archive.Length - 22 - 46 - main.Length;
        archive[lastHeader + 16] ^= 0x40; // wrong CRC in the second central-directory entry
        File.WriteAllBytes(corrupt, archive);
        Reject(() => PackageReader.Prepare(new[] { corrupt }, Temp, Arm), "reject corrupt OBB before device installation");
        Check(Directory.GetDirectories(Temp).Length == dirs, "cleanup only failed staging directories");
        var duplicate = Zip("duplicate.apk", ("AndroidManifest.xml", bytes), ("AndroidManifest.xml", bytes));
        Reject(() => PackageReader.Read(duplicate), "ambiguous manifest");
        Reject(() => PackageReader.ReadInfoTip(duplicate), "ambiguous manifest in info tip");
        Reject(() => PackageReader.Read(Manifest("bad.apk", 1, "package='other'")), "malformed XML");
        var weird = Zip("malformed.apk", ("AndroidManifest.xml", new byte[] { 3, 0, 1, 0, 255, 255, 255, 255 }));
        Reject(() => PackageReader.Read(weird), "invalid binary XML size");
    }
}
