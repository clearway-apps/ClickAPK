using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using ClickAPK.Updater;

var assembly = Assembly.GetExecutingAssembly();
string version = assembly.GetName().Version.ToString(3);
var folder = Directory.CreateTempSubdirectory("ClickAPK Test ").FullName;
string Target(string name) => Path.Combine(folder, name);
var oldFiles = new Dictionary<string,byte[]> {
    [Payload.Desktop] = "old exe"u8.ToArray(), [Payload.Helper] = "old helper"u8.ToArray(),
    ["ClickAPK.Core.dll"] = "old dll"u8.ToArray(), ["adb/adb.exe"] = "shared adb"u8.ToArray(),
    ["ClickAPK.Inspect.exe"] = "worker"u8.ToArray(), ["licenses/removed.txt"] = "old notice"u8.ToArray()
};
var newFiles = new Dictionary<string,byte[]>(oldFiles) {
    [Payload.Desktop] = File.ReadAllBytes(assembly.Location), [Payload.Helper] = "new helper"u8.ToArray(),
    ["ClickAPK.Core.dll"] = "new dll"u8.ToArray(), ["使用说明.txt"] = "user guide"u8.ToArray()
};
newFiles.Remove("licenses/removed.txt");
static byte[] Manifest(Dictionary<string,byte[]> files) => Encoding.UTF8.GetBytes(string.Concat(
    files.Select(item => $"{Payload.Digest(new MemoryStream(item.Value))}  {item.Key}\n")));
newFiles[Payload.Manifest] = Manifest(newFiles);
oldFiles[Payload.Manifest] = Manifest(oldFiles);

MemoryStream Zip(Action<ZipArchive> extra = null)
{
    var stream = new MemoryStream();
    using (var zip = new ZipArchive(stream, ZipArchiveMode.Create, true))
    {
        foreach (var item in newFiles)
        {
            using var entry = zip.CreateEntry("ClickAPK/" + item.Key).Open();
            entry.Write(item.Value);
        }
        extra?.Invoke(zip);
    }
    stream.Position = 0;
    return stream;
}

void Verify(Dictionary<string,byte[]> files)
{
    foreach (var item in files)
        if (!File.ReadAllBytes(Target(item.Key)).SequenceEqual(item.Value)) throw new Exception("Bad file " + item.Key);
    if (File.ReadAllText(Target("keep.user")) != "keep") throw new Exception("User file lost");
}

void Reject(Action attempt)
{
    try { attempt(); }
    catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException)
    {
        Verify(oldFiles);
        if (Directory.EnumerateDirectories(folder, ".clickapk-*").Any()) throw new Exception("Uncleaned staging area");
        return;
    }
    throw new Exception("Unexpected success");
}

try
{
    foreach (var item in oldFiles)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Target(item.Key)));
        File.WriteAllBytes(Target(item.Key), item.Value);
    }
    File.WriteAllText(Target("keep.user"), "keep");
    foreach (var name in new[]{"../escape.exe", "ClickAPK/../escape.exe", "ClickAPK/adb/../../escape",
                               @"ClickAPK/adb\escape.exe", "ClickAPK/CLICKAPK.exe", "ClickAPK/cOm1.txt",
                               "ClickAPK/extra.exe", "ClickAPK/ClickAPK.exe:extra", "ClickAPK/ClickAPK.installed"})
    {
        using var malformed = Zip(zip => zip.CreateEntry(name));
        Reject(() => new PortableUpdate(folder, malformed, version).Dispose());
    }
    using (var malformed = Zip(zip => zip.CreateEntry("ClickAPK/link.txt").ExternalAttributes = unchecked((int)0xa0000000)))
        Reject(() => new PortableUpdate(folder, malformed, version).Dispose());

    using (var zip = Zip())
        Reject(() => new PortableUpdate(folder, zip, version + ".1").Dispose());

    newFiles[Payload.Helper][0] ^= 42;
    using (var zip = Zip())
        Reject(() => new PortableUpdate(folder, zip, version).Dispose());
    newFiles[Payload.Helper][0] ^= 42;

    // A pending handoff cancelled before GO touches no application files.
    using (var zip = Zip()) new PortableUpdate(folder, zip, version).Dispose();
    Verify(oldFiles);

    void Install(Action<string> start)
    {
        using var zip = Zip();
        using var update = new PortableUpdate(folder, zip, version);
        update.Apply(start);
    }
    File.WriteAllText(Target("使用说明.txt"), "mine");
    Reject(() => Install(_ => throw new Exception("Unexpected launch")));
    if (File.ReadAllText(Target("使用说明.txt")) != "mine") throw new Exception("User file was overwritten");
    File.Delete(Target("使用说明.txt"));

    // Force a failure halfway through replacement, after old files were withdrawn.
    Directory.CreateDirectory(Target("使用说明.txt"));
    Reject(() => Install(_ => throw new Exception("Unexpected launch")));
    Directory.Delete(Target("使用说明.txt"));

    using (var locked = File.Open(Target(Payload.Helper), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
    {
        try { Install(_ => throw new Exception("Unexpected launch")); throw new Exception("Replaced locked file"); }
        catch (IOException) { }
    }
    Verify(oldFiles);
    Reject(() => Install(_ => { Verify(newFiles); throw new IOException("Simulated startup failure"); }));
    if (File.Exists(Target("使用说明.txt"))) throw new Exception("Rollback left new file");

    // A running but unchanged ADB must not get replaced or stopped.
    using (var adb = File.Open(Target("adb/adb.exe"), FileMode.Open, FileAccess.Read, FileShare.Read))
        Install(exe => { if (exe != Target(Payload.Desktop)) throw new Exception("Unexpected launch path"); });
    Verify(newFiles);
    if (File.Exists(Target("licenses/removed.txt"))) throw new Exception("Obsolete file retained");
    Console.WriteLine("PASS updater ZIP, hashes, version, paths, file locks, cancellation, rollback and startup");
    if (args.Length > 0)
    {
        using var actual = File.OpenRead(args[0]);
        using var update = new PortableUpdate(folder, actual, version);
        update.Apply(exe => Payload.Read(Path.GetDirectoryName(exe), version));
        Console.WriteLine("PASS staged real portable payload, manifest and desktop version");
    }
}
finally { Directory.Delete(folder, true); }
