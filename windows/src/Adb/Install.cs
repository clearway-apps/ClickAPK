using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace ClickAPK.Adb;

internal sealed class FileStamp
{
    private readonly string _path;
    private readonly long _size;
    private readonly DateTime _modified;

    internal FileStamp(string path)
    {
        _path = path;
        var file = new FileInfo(path);
        if (!file.Exists || file.Length <= 0 || !".apk".Equals(file.Extension, StringComparison.OrdinalIgnoreCase))
            throw new AdbException("安装包不存在、为空或扩展名不匹配：" + file.Name);
        _size = file.Length;
        _modified = file.LastWriteTimeUtc;
    }

    public void Verify()
    {
        var file = new FileInfo(_path);
        if (!file.Exists || file.Length != _size || file.LastWriteTimeUtc != _modified)
            throw new AdbException("安装文件已经更改，已停止卸载");
    }
}

public sealed partial class AdbClient
{
    private static readonly Dictionary<string, string> Conflicts = new(StringComparer.Ordinal)
    {
        ["INSTALL_FAILED_UPDATE_INCOMPATIBLE"] = "签名或更新信息不兼容",
        ["INSTALL_FAILED_SHARED_USER_INCOMPATIBLE"] = "共享用户的签名不兼容",
        ["INSTALL_FAILED_VERSION_DOWNGRADE"] = "设备不允许直接降级",
        ["INSTALL_FAILED_REPLACE_COULDNT_DELETE"] = "无法直接替换旧应用",
        ["INSTALL_FAILED_ALREADY_EXISTS"] = "设备上已存在此应用",
        ["INSTALL_FAILED_DUPLICATE_PACKAGE"] = "应用包名重复",
        ["INSTALL_FAILED_PERMISSION_MODEL_DOWNGRADE"] = "新旧版本的权限模型不兼容",
        ["INSTALL_FAILED_SANDBOX_VERSION_DOWNGRADE"] = "应用沙箱版本不兼容",
        ["INSTALL_FAILED_UID_CHANGED"] = "应用的用户标识已更改"
    };

    // A name such as "INSTALL_FAILED_VERSION_DOWNGRADE.apk" cannot authorize
    // a destructive action. Require a complete PackageManager Failure record.
    internal static InstallResult ParseInstall(CommandResult response)
    {
        string output = response.Combined;
        var result = new InstallResult { Output = output };
        var failures = Regex.Matches(output,
            @"(?m)(?:^|: )Failure \[(?<code>[A-Z0-9_]+)(?:[: ](?<reason>[^\r\n]*))?\][ \t]*\r?$");
        if (failures.Count == 0)
        {
            result.Success = response.ExitCode == 0 && !output.Contains("Failure [") &&
                             Regex.IsMatch(output, @"(?m)^Success[ \t]*\r?$");
            result.Disconnected = !result.Success && Lost(output);
            result.Message = result.Success ? "安装成功" : result.Disconnected ? "设备断开或未授权" :
                output.Length == 0 ? "未收到安装成功的确认" : output.Split('\n').Last().Trim();
            return result;
        }

        var failure = failures[failures.Count - 1];
        result.Code = failure.Groups["code"].Value;
        string reason = failure.Groups["reason"].Value.Trim();
        if (Conflicts.TryGetValue(result.Code, out string? conflict))
        {
            result.Conflict = failures.Count == 1;
            result.Message = conflict;
            var names = Regex.Matches(reason, @"(?i)\bpackage\s+([a-z][a-z0-9_]*(?:\.[a-z0-9_]+)+)\b")
                .Cast<Match>().Select(m => m.Groups[1].Value).Distinct(StringComparer.Ordinal).ToArray();
            result.ConflictPackage = names.FirstOrDefault() ?? "";
            result.HasMismatchedPackages = names.Length > 1;
        }
        else result.Message = result.Code switch
        {
            "INSTALL_FAILED_TEST_ONLY" => "设备不接受此测试安装包",
            "INSTALL_FAILED_INSUFFICIENT_STORAGE" => "设备空间不足",
            "INSTALL_FAILED_NO_MATCHING_ABIS" => "安装包与设备的处理器架构不兼容",
            "INSTALL_FAILED_OLDER_SDK" => "设备的 Android 版本过低",
            "INSTALL_FAILED_MISSING_SPLIT" => "缺少必要的 APK 分包",
            "INSTALL_FAILED_INVALID_APK" => "安装包格式无效",
            "INSTALL_FAILED_USER_RESTRICTED" or "INSTALL_CANCELED_BY_USER" => "设备拒绝安装，请检查手机上的确认弹窗与 USB 安装权限",
            _ => reason.Length == 0 ? result.Code : reason
        };
        return result;
    }

    public async Task<InstallResult> InstallAsync(Device device, string[] apks, CancellationToken ct)
    {
        var target = device.Copy();
        var files = apks.Select(Path.GetFullPath).ToArray();
        if (files.Length == 0) throw new AdbException("没有可安装的 APK");
        var stamps = files.Select(f => new FileStamp(f)).ToArray();
        await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
        string user = await UserAsync(target, ct).ConfigureAwait(false);
        var result = await InstallForAsync(target, files, user, ct).ConfigureAwait(false);
        result.Device = target;
        result.Apks = files;
        result.Stamps = stamps;
        return result;
    }

    private async Task<InstallResult> InstallForAsync(Device target, string[] files, string user, CancellationToken ct)
    {
        var args = new[] { files.Length == 1 ? "install" : "install-multiple", "--user", user, "-r", "-d", "-t" }
            .Concat(files).ToArray();
        var response = await _runner.RunAsync(Target(target, args), 300, ct).ConfigureAwait(false);
        var result = ParseInstall(response);
        result.User = user;
        return result;
    }

    private async Task EnsureThirdPartyAsync(Device target, string package, string user, FileStamp[] stamps,
        CancellationToken ct)
    {
        foreach (var file in stamps) file.Verify();
        if (!ValidTransport(target.TransportId)) throw new AdbException("无法识别连接会话，已停止卸载");
        await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
        if (await UserAsync(target, ct).ConfigureAwait(false) != user)
            throw new AdbException("当前 Android 用户已变更，已停止卸载");
        var packages = Required(await Shell(target, ct, "pm", "list", "packages", "-3", "--user", user, package)
            .ConfigureAwait(false), "核实第三方应用");
        if (!packages.Split('\n').Any(line => line.Trim() == "package:" + package))
            throw new AdbException("当前用户下未找到同包名第三方应用，已停止卸载");
    }

    public async Task<UninstallCheck> VerifyAsync(Device device, string package, InstallResult conflict, CancellationToken ct)
    {
        CheckPackage(package);
        if (conflict.Success || !conflict.Conflict || conflict.Device == null ||
            conflict.Device.Serial != device.Serial || conflict.Device.TransportId != device.TransportId ||
            conflict.HasMismatchedPackages || (conflict.ConflictPackage.Length > 0 && conflict.ConflictPackage != package))
            throw new AdbException("安装冲突与目标应用或设备不匹配，已停止卸载");
        await EnsureThirdPartyAsync(conflict.Device, package, conflict.User, conflict.Stamps, ct).ConfigureAwait(false);
        return new UninstallCheck(conflict, package);
    }

    // Called only after an explicit, per-device confirmation. Hold read leases
    // while checking/reinstalling so that Windows cannot replace a staged split.
    public async Task<InstallResult> ReinstallAsync(UninstallCheck check, string[] apks,
        Action validateSnapshot, CancellationToken ct)
    {
        if (Interlocked.Exchange(ref check.Consumed, 1) != 0) throw new AdbException("卸载确认已使用");
        if (!check.Apks.SequenceEqual(apks.Select(Path.GetFullPath), StringComparer.Ordinal))
            throw new AdbException("安装包清单已变更，已停止卸载");

        var target = check.Target;
        var leases = new List<FileStream>();
        try
        {
            foreach (string file in check.Apks)
                leases.Add(File.Open(file, FileMode.Open, FileAccess.Read, FileShare.Read));
            // A large XAPK can take seconds to fingerprint. Validate local bytes
            // before checking the current device and user, never between that
            // check and the scoped removal.
            await Task.Run(validateSnapshot, ct).ConfigureAwait(false);
            await EnsureThirdPartyAsync(target, check.Package, check.User, check.Stamps, ct).ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();

            // Once removal has started, wait for its outcome even if a queue
            // cancellation arrives. Never misreport the old app as still present.
            CommandResult removed;
            try
            {
                removed = await _runner.RunAsync(Target(target, "shell", "pm", "uninstall", "--user", check.User,
                    check.Package), 90, CancellationToken.None).ConfigureAwait(false);
            }
            catch (AdbException e)
            {
                throw new AdbException("无法确认旧版是否已卸载，请核对设备。" + e.Message, e.Disconnected, e);
            }
            if (removed.ExitCode != 0 || removed.Output != "Success")
                throw new AdbException("卸载未确认成功，已停止重装：" + removed.Combined, Lost(removed.Combined));
            try
            {
                await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
                if (await UserAsync(target, ct).ConfigureAwait(false) != check.User)
                    throw new AdbException("Android 用户已变更");
                var result = await InstallForAsync(target, check.Apks, check.User, ct).ConfigureAwait(false);
                if (!result.Success) throw new AdbException(result.Message, result.Disconnected);
                return result;
            }
            catch (Exception ex)
            {
                string why = ex is OperationCanceledException ? "操作取消" : ex.Message;
                throw new AdbException("旧版已卸载，新版安装失败：" + why, (ex as AdbException)?.Disconnected == true, ex)
                    { Uninstalled = true };
            }
        }
        finally
        {
            foreach (var lease in leases) lease.Dispose();
        }
    }
}
