using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using static ClickAPK.Localization;

namespace ClickAPK.Updater;

// The ZIP is checked against the release digest by the caller. Inside the package,
// ClickAPK.files describes just the files owned by this build, including bundled ADB.
internal static class Payload
{
    internal const string Manifest = "ClickAPK.files";
    internal const string Desktop = "ClickAPK.exe";
    internal const string Helper = "ClickAPK.Updater.exe";
    static readonly Regex FileName = new(@"\A(?:(?:adb|licenses|x64)/)?[\p{L}\p{N}_-][\p{L}\p{N}_. -]*[\p{L}\p{N}]\z");
    static readonly Regex DeviceName = new(@"\A(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(?: *\.|\z)",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    internal static void Require(bool condition)
    {
        if (!condition) throw new InvalidDataException(T("更新包或安装目录与当前版本不匹配。", "Invalid update package or installation directory."));
    }

    public static string Digest(Stream file)
    {
        using var sha = SHA256.Create();
        return BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "").ToLowerInvariant();
    }

    public static void CheckPath(string path)
    {
        try { Require((File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0); }
        catch (FileNotFoundException) { }
        catch (DirectoryNotFoundException) { }
    }

    static string CheckedFile(string directory, string relative)
    {
        Require(relative.Length <= 160 && FileName.IsMatch(relative) && !DeviceName.IsMatch(Path.GetFileName(relative)));
        string path = Path.Combine(directory, relative);
        CheckPath(Path.GetDirectoryName(path));
        CheckPath(path);
        return path;
    }

    public static Dictionary<string,string> Read(string folder, string version = null)
    {
        CheckPath(folder);
        string manifest = CheckedFile(folder, Manifest);
        Require(new FileInfo(manifest).Length <= 64 * 1024);
        var files = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        foreach (string line in File.ReadLines(manifest))
        {
            Require(Regex.IsMatch(line, @"\A[a-f0-9]{64}  .+\z"));
            string relative = line.Substring(66);
            Require(!files.ContainsKey(relative));
            var path = CheckedFile(folder, relative);
            var hash = line.Substring(0, 64);
            if (version != null)
            {
                using var stream = File.OpenRead(path);
                Require(Digest(stream) == hash);
            }
            files.Add(relative, hash);
        }
        Require(new[]{Desktop, Helper, "ClickAPK.Inspect.exe", "ClickAPK.Core.dll", "adb/adb.exe"}.All(files.ContainsKey)
            && !files.ContainsKey("ClickAPK.installed") && !files.ContainsKey("ClickAPK.Shell.dll") && !files.ContainsKey(Manifest));
        if (version != null)
        {
            var app = AssemblyName.GetAssemblyName(Path.Combine(folder, Desktop));
            Require(app.Name == "ClickAPK" && app.Version.ToString(3) == version);
        }
        files.Add(Manifest, null);
        return files;
    }

    public static Dictionary<string,string> Extract(Stream package, string destination, string version)
    {
        const string prefix = "ClickAPK/";
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        long remaining = 256 * 1024 * 1024;
        using var zip = new ZipArchive(package, ZipArchiveMode.Read, leaveOpen:true);
        Require(zip.Entries.Count <= 256);
        var buffer = new byte[81920];
        foreach (var entry in zip.Entries)
        {
            Require(entry.FullName.StartsWith(prefix, StringComparison.Ordinal) && entry.Length <= remaining);
            var relative = entry.FullName.Substring(prefix.Length);
            Require(seen.Add(relative) && ((entry.ExternalAttributes >> 16) & 0xf000) != 0xa000
                    && (entry.ExternalAttributes & (int)FileAttributes.ReparsePoint) == 0);
            string path = CheckedFile(destination, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            using var source = entry.Open();
            using var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None);
            int n;
            while ((n = source.Read(buffer, 0, buffer.Length)) > 0)
            {
                remaining -= n;
                Require(remaining >= 0 && output.Length + n <= entry.Length);
                output.Write(buffer, 0, n);
            }
            Require(output.Length == entry.Length);
        }
        var files = Read(destination, version);
        Require(seen.SetEquals(files.Keys));
        return files;
    }
}

internal sealed class PortableUpdate : IDisposable
{
    readonly string target, work, staged, backup, expectedVersion;
    readonly Dictionary<string,string> before, after;
    bool keepBackup;
    internal sealed class RestoreError : IOException
    {
        public RestoreError(string path) : base(T("无法完全恢复，备份保留在 ", "Could not finish restoring. Backup retained at ") + path) { }
    }

    internal PortableUpdate(string folder, Stream package, string version)
    {
        target = folder;
        expectedVersion = version;
        before = Payload.Read(folder);
        // Staging and backup stay on the destination volume, including on removable drives.
        work = Path.Combine(folder, ".clickapk-" + Guid.NewGuid().ToString("N"));
        staged = Path.Combine(work, "new");
        backup = Path.Combine(work, "old");
        try { after = Payload.Extract(package, staged, version); }
        catch { Dispose(); throw; }
    }

    IEnumerable<string> ChangedFiles()
    {
        foreach (string name in before.Keys.Union(after.Keys, StringComparer.OrdinalIgnoreCase))
        {
            string path = Path.Combine(target, name);
            Payload.CheckPath(Path.GetDirectoryName(path));
            Payload.CheckPath(path);
            if (File.Exists(path))
            {
                // Do not overwrite unrelated files in the user's portable directory.
                Payload.Require(before.TryGetValue(name, out string hash));
                if (hash != null)
                {
                    using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                    Payload.Require(hash == Payload.Digest(stream));
                    // A running ADB server commonly holds adb.exe open. Leave identical files alone.
                    if (after.TryGetValue(name, out string next) && next == hash) continue;
                }
            }
            yield return name;
        }
    }

    static void Move(string from, string to)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(to));
        File.Move(from, to);
    }

    public void Apply(Action<string> launch)
    {
        var changes = ChangedFiles().ToList();
        foreach (string name in changes)
        {
            string path = Path.Combine(target, name);
            if (File.Exists(path))
            {
                using var check = File.Open(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
            }
        }
        var undo = new Stack<Action>();
        try
        {
            // Withdraw the old executable first and publish the new one last.
            foreach (string name in changes.OrderByDescending(n => n == Payload.Desktop))
            {
                string current = Path.Combine(target, name), old = Path.Combine(backup, name);
                if (!File.Exists(current)) continue;
                Move(current, old);
                undo.Push(() => Move(old, current));
            }
            foreach (string name in changes.OrderBy(n => n == Payload.Desktop))
            {
                if (!after.ContainsKey(name)) continue;
                string current = Path.Combine(target, name);
                Move(Path.Combine(staged, name), current);
                undo.Push(() => File.Delete(current));
            }
            // Recheck the payload at its final path before running any new code.
            Payload.Read(target, expectedVersion);
            launch(Path.Combine(target, Payload.Desktop));
        }
        catch
        {
            while (undo.Count > 0)
            {
                try { undo.Pop()(); }
                catch { keepBackup = true; }
            }
            if (keepBackup) throw new RestoreError(backup);
            throw;
        }
    }

    public void Dispose()
    {
        if (!keepBackup && Directory.Exists(work))
        {
            try { Directory.Delete(work, true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
