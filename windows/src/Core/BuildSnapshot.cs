using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using ClickAPK.Packages;
using static ClickAPK.Localization;

namespace ClickAPK.Core;

// Each input request owns a private set of immutable copies. Multiple targets
// retain it together, so canceling one phone never invalidates another phone.
public sealed class BuildSnapshot : IDisposable
{
    public string DirectoryPath { get; }
    public string[] Files { get; }
    public string[] Sources { get; }
    public string[] Hashes { get; }
    public PackageInfo Info { get; }
    public string Title => string.IsNullOrWhiteSpace(Info.Label) ? Path.GetFileName(Sources[0]) : Info.Label;
    int references = 1;

    private BuildSnapshot(string root, string[] sources, string[] files, string[] hashes)
    {
        DirectoryPath = root;
        Sources = sources; Files = files; Hashes = hashes;
        Info = PackageReader.Read(files[0]);
        if (string.IsNullOrWhiteSpace(Info.PackageName))
            throw new InvalidDataException(T("未能识别 Android 应用包名", "Could not identify the Android package name."));
    }

    public static string Fingerprint(string path)
    {
        using var hash = SHA256.Create();
        using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        return Convert.ToBase64String(hash.ComputeHash(input));
    }

    public static bool Matches(string[] paths, string[] hashes) =>
        hashes != null && paths.Length == hashes.Length &&
        paths.Select(Fingerprint).SequenceEqual(hashes);

    public void Validate()
    {
        if (!Matches(Files, Hashes)) throw new InvalidDataException(T("安装包已发生变化，已停止操作", "The package changed. Operation stopped."));
    }

    public static void RemoveDirectory(string path)
    {
        try { Directory.Delete(path, true); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public static BuildSnapshot[] Capture(string[] paths)
    {
        string temp = Path.Combine(Path.GetTempPath(), "ClickAPK", Guid.NewGuid().ToString("N"));
        var snapshots = new List<BuildSnapshot>();
        try
        {
            var staged = new Dictionary<string,string>();
            foreach (string path in paths)
            {
                var original = Path.GetFullPath(path);
                if (!new[]{".apk",".apks",".xapk"}.Contains(Path.GetExtension(original), StringComparer.OrdinalIgnoreCase))
                    throw new InvalidDataException(T("不支持的安装包格式：", "Unsupported package format — ") + Path.GetFileName(original));
                var folder = Directory.CreateDirectory(Path.Combine(temp, staged.Count.ToString()));
                var dest = Path.Combine(folder.FullName, Path.GetFileName(original));
                using (var input = File.Open(original, FileMode.Open, FileAccess.Read, FileShare.Read))
                using (var output = File.Create(dest)) input.CopyTo(output);
                staged.Add(dest, original);
            }
            var groups = PackageReader.Group(staged.Keys.ToArray()).ToArray();
            if (groups.Length == 0) throw new InvalidDataException(T("没有可安装的应用", "No installable apps found."));
            foreach (var group in groups)
            {
                var own = Directory.CreateDirectory(Path.Combine(temp, Guid.NewGuid().ToString("N"))).FullName;
                var files = group.Select((file,index) => {
                    var dest = Path.Combine(Directory.CreateDirectory(Path.Combine(own,index.ToString())).FullName,Path.GetFileName(file));
                    File.Move(file, dest);
                    return dest;
                }).ToArray();
                snapshots.Add(new BuildSnapshot(own,group.Select(x => staged[x]).ToArray(),files,files.Select(Fingerprint).ToArray()));
            }
            foreach (var file in staged.Keys) Directory.Delete(Path.GetDirectoryName(file));
            return snapshots.ToArray();
        }
        catch { RemoveDirectory(temp); throw; }
    }

    public BuildSnapshot Retain()
    {
        if (references < 1) throw new ObjectDisposedException(nameof(BuildSnapshot));
        ++references;
        return this;
    }

    public void Dispose()
    {
        if (--references != 0) return;
        RemoveDirectory(DirectoryPath);
        try { Directory.Delete(Path.GetDirectoryName(DirectoryPath)); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
