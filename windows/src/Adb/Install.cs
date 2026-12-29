using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using static ClickAPK.Localization;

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
            throw new AdbException(T("安装包不存在、为空或扩展名不匹配：", "Missing, empty or invalid APK file — ") + file.Name);
        _size = file.Length;
        _modified = file.LastWriteTimeUtc;
    }

    public void Verify()
    {
        var file = new FileInfo(_path);
        if (!file.Exists || file.Length != _size || file.LastWriteTimeUtc != _modified)
            throw new AdbException(T("安装文件已经更改，已停止卸载", "The installation files changed. Uninstall stopped."));
    }
}

public sealed partial class AdbClient
{
    private static string? ConflictMessage(string code) => code switch
    {
        "INSTALL_FAILED_UPDATE_INCOMPATIBLE" => T("签名或更新信息不兼容", "The signature or update information is incompatible."),
        "INSTALL_FAILED_SHARED_USER_INCOMPATIBLE" => T("共享用户的签名不兼容", "The signature is incompatible with the shared user."),
        "INSTALL_FAILED_VERSION_DOWNGRADE" => T("设备不允许直接降级", "The device does not allow a direct downgrade."),
        "INSTALL_FAILED_REPLACE_COULDNT_DELETE" => T("无法直接替换旧应用", "The installed app cannot be replaced directly."),
        "INSTALL_FAILED_ALREADY_EXISTS" => T("设备上已存在此应用", "This app is already installed."),
        "INSTALL_FAILED_DUPLICATE_PACKAGE" => T("应用包名重复", "Duplicate package name."),
        "INSTALL_FAILED_PERMISSION_MODEL_DOWNGRADE" => T("新旧版本的权限模型不兼容", "The permission models of the two versions are incompatible."),
        "INSTALL_FAILED_SANDBOX_VERSION_DOWNGRADE" => T("应用沙箱版本不兼容", "The app sandbox versions are incompatible."),
        "INSTALL_FAILED_UID_CHANGED" => T("应用的用户标识已更改", "The app’s user ID has changed."),
        _ => null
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
            result.Message = result.Success ? T("安装成功", "Installed") : result.Disconnected ? T("设备断开或未授权", "Device disconnected or unauthorized") :
                output.Length == 0 ? T("未收到安装成功的确认", "Could not confirm installation.") : output.Split('\n').Last().Trim();
            return result;
        }

        var failure = failures[failures.Count - 1];
        result.Code = failure.Groups["code"].Value;
        string reason = failure.Groups["reason"].Value.Trim();
        if (ConflictMessage(result.Code) is string conflict)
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
            "INSTALL_FAILED_TEST_ONLY" => T("设备不接受此测试安装包", "The device rejected this test package."),
            "INSTALL_FAILED_INSUFFICIENT_STORAGE" => T("设备空间不足", "Not enough storage on the device."),
            "INSTALL_FAILED_NO_MATCHING_ABIS" => T("安装包与设备的处理器架构不兼容", "This package does not support the device’s CPU architecture."),
            "INSTALL_FAILED_OLDER_SDK" => T("设备的 Android 版本过低", "This package requires a newer version of Android."),
            "INSTALL_FAILED_MISSING_SPLIT" => T("缺少必要的 APK 分包", "A required split APK is missing."),
            "INSTALL_FAILED_INVALID_APK" => T("安装包格式无效", "Invalid package format."),
            "INSTALL_FAILED_USER_RESTRICTED" or "INSTALL_CANCELED_BY_USER" => T("设备拒绝安装，请检查手机上的确认弹窗与 USB 安装权限", "The device blocked installation. Check the phone for prompts and USB installation permissions."),
            _ => reason.Length == 0 ? result.Code : reason
        };
        return result;
    }

    public async Task<InstallResult> InstallAsync(Device device, string[] apks, CancellationToken ct)
    {
        var target = device.Copy();
        var files = apks.Select(Path.GetFullPath).ToArray();
        if (files.Length == 0) throw new AdbException(T("没有可安装的 APK", "No APKs to install."));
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
        if (!ValidTransport(target.TransportId)) throw new AdbException(T("无法识别连接会话，已停止卸载", "Could not verify the device session. Uninstall stopped."));
        await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
        if (await UserAsync(target, ct).ConfigureAwait(false) != user)
            throw new AdbException(T("当前 Android 用户已变更，已停止卸载", "The active Android user changed. Uninstall stopped."));
        var packages = Required(await Shell(target, ct, "pm", "list", "packages", "-3", "--user", user, package)
            .ConfigureAwait(false), T("核实第三方应用", "verify the third-party app"));
        if (!packages.Split('\n').Any(line => line.Trim() == "package:" + package))
            throw new AdbException(T("当前用户下未找到同包名第三方应用，已停止卸载", "No matching third-party app was found for this user. Uninstall stopped."));
    }

    public async Task<UninstallCheck> VerifyAsync(Device device, string package, InstallResult conflict, CancellationToken ct)
    {
        CheckPackage(package);
        if (conflict.Success || !conflict.Conflict || conflict.Device == null ||
            conflict.Device.Serial != device.Serial || conflict.Device.TransportId != device.TransportId ||
            conflict.HasMismatchedPackages || (conflict.ConflictPackage.Length > 0 && conflict.ConflictPackage != package))
            throw new AdbException(T("安装冲突与目标应用或设备不匹配，已停止卸载", "The conflict does not match the target app or device. Uninstall stopped."));
        await EnsureThirdPartyAsync(conflict.Device, package, conflict.User, conflict.Stamps, ct).ConfigureAwait(false);
        return new UninstallCheck(conflict, package);
    }

    // Called only after an explicit, per-device confirmation. Hold read leases
    // while checking/reinstalling so that Windows cannot replace a staged split.
    public async Task<InstallResult> ReinstallAsync(UninstallCheck check, string[] apks,
        Action validateSnapshot, CancellationToken ct)
    {
        if (Interlocked.Exchange(ref check.Consumed, 1) != 0) throw new AdbException(T("卸载确认已使用", "Uninstall confirmation already used."));
        if (!check.Apks.SequenceEqual(apks.Select(Path.GetFullPath), StringComparer.Ordinal))
            throw new AdbException(T("安装包清单已变更，已停止卸载", "The list of installation files changed. Uninstall stopped."));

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
                throw new AdbException(T("无法确认旧版是否已卸载，请核对设备。", "Could not confirm removal of the previous version. Check the device. ") + e.Message, e.Disconnected, e);
            }
            if (removed.ExitCode != 0 || removed.Output != "Success")
                throw new AdbException(T("卸载未确认成功，已停止重装：", "Reinstall stopped because uninstall was not confirmed. ") + removed.Combined, Lost(removed.Combined));
            try
            {
                await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
                if (await UserAsync(target, ct).ConfigureAwait(false) != check.User)
                    throw new AdbException(T("Android 用户已变更", "The Android user changed."));
                var result = await InstallForAsync(target, check.Apks, check.User, ct).ConfigureAwait(false);
                if (!result.Success) throw new AdbException(result.Message, result.Disconnected);
                return result;
            }
            catch (Exception ex)
            {
                string why = ex is OperationCanceledException ? T("操作取消", "Operation cancelled.") : ex.Message;
                throw new AdbException(T("旧版已卸载，新版安装失败：", "The previous version was removed, but the new installation failed. ") + why, (ex as AdbException)?.Disconnected == true, ex)
                    { Uninstalled = true };
            }
        }
        finally
        {
            foreach (var lease in leases) lease.Dispose();
        }
    }
}
