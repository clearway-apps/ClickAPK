using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using static ClickAPK.Localization;

namespace ClickAPK.Adb;

public sealed partial class AdbClient
{
    private sealed class Expansion : IDisposable
    {
        internal readonly string Local, Name, Destination;
        internal readonly FileStream Lease;
        internal string Original = "", Digest = "";
        internal long Length => Lease.Length;
        internal Expansion(FileInfo info, string directory)
        {
            Local = info.FullName;
            Name = info.Name;
            Destination = directory + "/" + Name;
            Lease = info.Open(FileMode.Open, FileAccess.Read, FileShare.Read);
        }

        internal void ComputeDigest(CancellationToken ct)
        {
            using var hash = SHA256.Create();
            var block = new byte[128 * 1024];
            int count;
            while ((count = Lease.Read(block, 0, block.Length)) != 0)
            {
                ct.ThrowIfCancellationRequested();
                hash.TransformBlock(block, 0, count, block, 0);
            }
            hash.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
            Digest = BitConverter.ToString(hash.Hash!).Replace("-", "").ToLowerInvariant();
        }

        public void Dispose() => Lease.Dispose();
    }

    private async Task<long> VerifyObbTarget(Device target, string package, string user, CancellationToken ct,
        long? expectedVersion = null)
    {
        await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
        if (await UserAsync(target, ct).ConfigureAwait(false) != user)
            throw new AdbException(T("Android 用户已变更，已停止资源传输", "The Android user changed. Resource transfer stopped."));
        long? installed = await VersionForUserAsync(target, package, user, ct).ConfigureAwait(false);
        if (!installed.HasValue) throw new AdbException(T("当前用户下没有对应应用，已停止传输", "The app is not installed for this user. Transfer stopped."));
        if (expectedVersion.HasValue && installed != expectedVersion)
            throw new AdbException(T("传输期间目标应用的版本已更改，未替换原文件", "The app version changed during transfer. The original file was kept."));
        return installed.Value;
    }

    // The only remote components are an authenticated numeric user ID,
    // validated package/OBB names and a locally generated transfer identifier.
    // No directory name supplied by the archive is ever executed or trusted.
    private async Task<string> DigestOnDevice(Device target, string remote, CancellationToken ct)
    {
        string command = $"if [ -L {remote} ]; then exit 1; elif [ -f {remote} ]; then sha256sum {remote}; " +
                         $"elif [ -e {remote} ]; then exit 1; else echo ABSENT; fi";
        string output = Required(await _runner.RunAsync(Target(target, "shell", command), 240, ct)
            .ConfigureAwait(false), T("校验设备资源", "verify the file on the device"));
        if (output == "ABSENT") return "";
        Match match = Regex.Match(output, @"\A([a-fA-F0-9]{64})\s+");
        if (!match.Success) throw new AdbException(T("设备无法校验资源文件，请确认目录可读且支持 sha256sum", "Could not verify the file on the device. Make sure the directory is readable and sha256sum is available."));
        return match.Groups[1].Value.ToLowerInvariant();
    }

    private async Task CopyToTemporary(Device target, Expansion item, string remote, long done, long total,
        Action<string, long, long> progress, CancellationToken ct)
    {
        using var monitor = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var upload = _runner.RunAsync(Target(target, "push", item.Local, remote), 3600, monitor.Token);
        try
        {
            // Redirected adb does not reliably emit progress. Sample the actual
            // destination size while a separate client performs the copy.
            while (await Task.WhenAny(upload, Task.Delay(700, ct)).ConfigureAwait(false) != upload)
            {
                ct.ThrowIfCancellationRequested();
                var stat = await _runner.RunAsync(Target(target, "shell", "stat", "-c", "%s", remote), 8, ct)
                    .ConfigureAwait(false);
                if (stat.ExitCode == 0 && long.TryParse(stat.Output, out long size) && size >= 0)
                    progress(item.Name, done + Math.Min(item.Length, size), total);
            }
            Required(await upload.ConfigureAwait(false), T("传输 ", "transfer ") + item.Name);
        }
        finally
        {
            if (!upload.IsCompleted)
            {
                monitor.Cancel();
                try { await upload.ConfigureAwait(false); }
                catch (OperationCanceledException) { }
                catch (AdbException) { }
            }
        }
    }

    private async Task StageAndCommit(Device target, string package, string user, long version, string directory, Expansion item,
        long done, long total, Action<string, long, long> progress, CancellationToken ct)
    {
        string stage = directory + "/.clickapk-" + Guid.NewGuid().ToString("N") + ".partial";
        bool committed = false;
        try
        {
            await CopyToTemporary(target, item, stage, done, total, progress, ct).ConfigureAwait(false);
            if (await DigestOnDevice(target, stage, ct).ConfigureAwait(false) != item.Digest)
                throw new AdbException(item.Name + T(" 传输后内容不一致，未替换原文件", " failed verification after transfer. The original file was kept."));
            if (await DigestOnDevice(target, item.Destination, ct).ConfigureAwait(false) != item.Original)
                throw new AdbException(item.Name + T(" 在传输时已改变，请重新确认", " changed during transfer. Confirm again."));
            await VerifyObbTarget(target, package, user, ct, version).ConfigureAwait(false);
            string replace = $"[ ! -L {directory} ] && [ ! -L {item.Destination} ] && " +
                             $"[ ! -d {item.Destination} ] && mv -f {stage} {item.Destination}";
            Required(await Shell(target, ct, replace).ConfigureAwait(false), T("写入 ", "write ") + item.Name);
            committed = true;
        }
        finally
        {
            // Only clean our own random staging path, never another session's
            // OBB files. If the phone disconnected, do not follow it by serial.
            if (!committed)
            {
                try
                {
                    await _runner.RunAsync(Target(target, "shell", "rm", "-f", stage), 5, CancellationToken.None)
                        .ConfigureAwait(false);
                }
                catch (AdbException) { }
            }
        }
    }

    /// <summary>Called after successful installation. Safe to retry after reselecting
    /// the device and confirming the same Android user and installed build.</summary>
    public async Task TransferObbAsync(Device device, string package, string user, string[] files,
        Func<string, Task<bool>> confirmReplace, Action<string, long, long> progress, CancellationToken ct)
    {
        if (files.Length == 0) return;
        CheckPackage(package);
        if (!uint.TryParse(user, NumberStyles.None, CultureInfo.InvariantCulture, out _) ||
            !ValidTransport(device.TransportId)) throw new AdbException(T("无法核实 Android 用户或设备连接，资源未传输", "Could not verify the Android user or device connection. No files were transferred."));
        string directory = "/storage/emulated/" + user + "/Android/obb/" + package;
        var target = device.Copy();
        var items = new List<Expansion>();
        var types = new HashSet<string>(StringComparer.Ordinal);
        try
        {
            // Retain the original expansion version. An updated APK can use a
            // previously released main file and a new patch file.
            foreach (string path in files)
            {
                var file = new FileInfo(path);
                var parsed = Regex.Match(file.Name, @"\A(main|patch)\.[0-9]+\." + Regex.Escape(package) + @"\.obb\z");
                if (!parsed.Success || !types.Add(parsed.Groups[1].Value) || !file.Exists || file.Length == 0)
                    throw new AdbException(T("OBB 文件缺失、重复或与 APK 包名不符：", "Missing or duplicate OBB file, or the package name does not match the APK — ") + file.Name);
                items.Add(new Expansion(file, directory));
            }

            long version = await VerifyObbTarget(target, package, user, ct).ConfigureAwait(false);
            string prepare = $"[ ! -L {directory} ] && mkdir -p {directory} && [ -w {directory} ] && [ -r {directory} ]";
            Required(await Shell(target, ct, prepare).ConfigureAwait(false), T("打开 Android/obb 目录，可能没有读写权限", "access Android/obb. Check read and write permissions"));
            long total = items.Sum(f => f.Length), done = 0;
            foreach (var item in items)
            {
                progress(item.Name, 0, total);
                await Task.Run(() => item.ComputeDigest(ct), ct).ConfigureAwait(false);
                item.Original = await DigestOnDevice(target, item.Destination, ct).ConfigureAwait(false);
                if (item.Original != "" && item.Original != item.Digest &&
                    !await confirmReplace(item.Name).ConfigureAwait(false))
                    throw new AdbException(T("已保留原资源，未替换 ", "Kept the existing file ") + item.Name);
            }

            foreach (var item in items.OrderBy(i => i.Name, StringComparer.Ordinal))
            {
                ct.ThrowIfCancellationRequested();
                if (item.Original != item.Digest)
                {
                    await VerifyObbTarget(target, package, user, ct, version).ConfigureAwait(false);
                    var df = await Shell(target, ct, "df", "-k", directory).ConfigureAwait(false);
                    if (df.ExitCode != 0 && Lost(df.Combined)) throw new AdbException(T("检查空间时连接中断", "Disconnected while checking storage."), true);
                    // Formats vary. For an unrecognized df, allow adb push to
                    // report the device's actual write result.
                    var match = Regex.Match(df.Output, @"(?m)^\S+\s+\d+\s+\d+\s+(\d+)\s+\d+%");
                    if (match.Success && long.TryParse(match.Groups[1].Value, out long kb) && kb < (item.Length + 1023) / 1024)
                        throw new AdbException(T("设备空间不足，无法传输 ", "Not enough space on the device to transfer ") + item.Name);
                    progress(item.Name, done, total);
                    await StageAndCommit(target, package, user, version, directory, item, done, total, progress, ct)
                        .ConfigureAwait(false);
                }
                done += item.Length;
                progress(item.Name, done, total);
            }
            await VerifyObbTarget(target, package, user, ct, version).ConfigureAwait(false);
        }
        finally { foreach (var item in items) item.Dispose(); }
    }
}
