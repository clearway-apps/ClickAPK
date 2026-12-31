using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using static ClickAPK.Localization;

namespace ClickAPK.Adb;

public sealed partial class AdbClient
{
    private readonly IAdbRunner _runner;

    public AdbClient(string exePath)
    {
        string path = NormalizeExe(exePath);
        if (path.Length == 0) throw new AdbException(T("找不到 adb.exe，请在设置中指定 Android SDK 的 platform-tools 目录", "Could not find adb.exe. Choose the Android SDK platform-tools folder in Settings."));
        _runner = new AdbRunner(path);
    }

    internal AdbClient(IAdbRunner runner) => _runner = runner;

    private static bool AbsoluteLocal(string path) => Path.DirectorySeparatorChar == '\\'
        ? Regex.IsMatch(path, @"^[A-Za-z]:[\\/](?![\\/])") && path.IndexOf(':', 2) < 0
        : path.StartsWith("/", StringComparison.Ordinal) && !path.StartsWith("//", StringComparison.Ordinal);

    private static string NormalizeExe(string? path, bool auto = false)
    {
        if (string.IsNullOrWhiteSpace(path)) return "";
        path = path!.Trim().Trim('"');
        if (!AbsoluteLocal(path)) return "";
        try
        {
            string exe = Path.GetFullPath(path);
            if (Directory.Exists(exe)) exe = Path.Combine(exe, "adb.exe");
            if (!"adb.exe".Equals(Path.GetFileName(exe), StringComparison.OrdinalIgnoreCase)) return "";
            if (auto)
            {
                string dir = Path.GetDirectoryName(exe)!;
                if (string.Equals(dir, Directory.GetCurrentDirectory(), StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(dir, Path.GetPathRoot(exe), StringComparison.OrdinalIgnoreCase)) return "";
                string tempRoot = Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar);
                if (dir.Equals(tempRoot, StringComparison.OrdinalIgnoreCase) ||
                    dir.StartsWith(tempRoot + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) return "";
            }
            return File.Exists(exe) ? exe : "";
        }
        catch (Exception e) when (e is ArgumentException || e is NotSupportedException || e is IOException || e is UnauthorizedAccessException)
        {
            return "";
        }
    }

    public static string Resolve(string? customPath = null)
    {
        string custom = NormalizeExe(customPath);
        if (custom.Length != 0) return custom;
        foreach (var root in new[]
        {
            Environment.GetEnvironmentVariable("ANDROID_HOME"),
            Environment.GetEnvironmentVariable("ANDROID_SDK_ROOT"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Android", "Sdk")
        })
        {
            if (string.IsNullOrWhiteSpace(root)) continue;
            string path = NormalizeExe(root!.Trim().Trim('"') + Path.DirectorySeparatorChar + "platform-tools" +
                                       Path.DirectorySeparatorChar + "adb.exe", auto: true);
            if (path.Length != 0) return path;
        }
        foreach (string dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
        {
            if (string.IsNullOrWhiteSpace(dir)) continue;
            string path = NormalizeExe(dir.Trim().Trim('"') + Path.DirectorySeparatorChar + "adb.exe", auto: true);
            if (path.Length != 0) return path;
        }
        foreach (string subdir in new[] { "adb", "platform-tools" })
        {
            string path = NormalizeExe(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, subdir, "adb.exe"));
            if (path.Length != 0) return path;
        }
        return "";
    }

    private static bool Lost(string output) => Regex.IsMatch(output,
        @"(?im)(?:device (?:'.{0,240}' )?(?:offline|unauthorized|not found|disconnected)|no devices/emulators found|transport (?:id [0-9]+ )?not found|connection (?:reset|closed)|error: closed|transport error|failed to read response from device|couldn't read status|protocol fault|offline \(no transport\))");

    private static string Required(CommandResult response, string action)
    {
        if (response.ExitCode == 0) return response.Output;
        string message = response.Combined;
        string error = T(action + "失败", "Could not " + action + ".");
        throw new AdbException(message.Length == 0 ? error : error + T("：", " ") + message, Lost(message));
    }

    private static bool ValidTransport(string? id) =>
        ulong.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out ulong n) && n > 0;

    private static string[] Target(Device device, params string[] args)
    {
        if (!device.Ready || string.IsNullOrWhiteSpace(device.Serial)) throw new AdbException(T("目标设备未就绪", "The target device is not ready."), true);
        // Transport IDs bind operations to this exact connection. An older adb
        // with no ID can do ordinary work but may not authorize an uninstall.
        string[] target = ValidTransport(device.TransportId)
            ? new[] { "-t", device.TransportId } : new[] { "-s", device.Serial };
        return target.Concat(args).ToArray();
    }

    private Task<CommandResult> Shell(Device target, CancellationToken ct, params string[] command) =>
        _runner.RunAsync(Target(target, new[] { "shell" }.Concat(command).ToArray()), 15, ct);

    private static void CheckPackage(string package)
    {
        // This value is untrusted manifest input and is sent to Android's shell.
        if (string.IsNullOrEmpty(package) || package.Length > 255 ||
            !Regex.IsMatch(package, @"\A[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+\z"))
            throw new AdbException(T("无法核实应用包名", "Could not verify the app’s package name."));
    }

    internal static Device[] ParseDevices(string output)
    {
        var items = new List<Device>();
        foreach (string raw in output.Split('\n'))
        {
            string line = raw.Trim();
            if (line.Length == 0 || line.StartsWith("*", StringComparison.Ordinal) ||
                line.StartsWith("List of devices", StringComparison.Ordinal) ||
                line.StartsWith("adb ", StringComparison.Ordinal)) continue;
            string[] parts = Regex.Split(line, @"\s+");
            if (parts.Length < 2 || !Regex.IsMatch(parts[1], @"^(device|offline|unauthorized|recovery|sideload|bootloader|authorizing|rescue|host|no|connecting)$")) continue;
            var device = new Device { Serial = parts[0], State = parts[1] == "no" ? "no permissions" : parts[1] };
            foreach (string token in parts.Skip(2))
            {
                if (token.StartsWith("model:", StringComparison.Ordinal)) device.Model = token.Substring(6);
                if (token.StartsWith("transport_id:", StringComparison.Ordinal) && ValidTransport(token.Substring(13)))
                    device.TransportId = token.Substring(13);
            }
            items.Add(device);
        }
        return items.ToArray();
    }

    public async Task<Device[]> ListAsync(CancellationToken ct)
    {
        string output = Required(await _runner.RunAsync(new[] { "devices", "-l" }, 15, ct).ConfigureAwait(false), T("读取设备列表", "list devices"));
        if (!output.Contains("List of devices attached")) throw new AdbException(T("ADB 返回的设备列表格式异常", "ADB returned an invalid device list."));
        return ParseDevices(output);
    }

    private async Task VerifyDeviceAsync(Device target, CancellationToken ct)
    {
        var list = await ListAsync(ct).ConfigureAwait(false);
        var matches = list.Where(x => x.Serial == target.Serial && x.Ready).ToArray();
        if (matches.Length != 1 || matches[0].TransportId != target.TransportId)
            throw new AdbException(T("设备离线、未授权或连接已变更，请重新确认目标", "The device went offline, lost authorization or changed connections. Confirm the target again."), true);
    }

    private async Task<string> UserAsync(Device device, CancellationToken ct)
    {
        string user = Required(await Shell(device, ct, "am", "get-current-user").ConfigureAwait(false), T("读取当前 Android 用户", "identify the current Android user"));
        if (!uint.TryParse(user, NumberStyles.None, CultureInfo.InvariantCulture, out _))
            throw new AdbException(T("无法核实当前 Android 用户", "Could not verify the current Android user."));
        return user;
    }

    public async Task<DeviceSpec> GetSpecAsync(Device device, CancellationToken ct)
    {
        string props = Required(await Shell(device, ct, "getprop").ConfigureAwait(false), T("读取设备规格", "get the device specifications"));
        var properties = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (string line in props.Split('\n'))
        {
            Match parsed = Regex.Match(line.Trim(), @"^\[([^\]]+)\]: \[(.*?)\]$");
            if (parsed.Success) properties[parsed.Groups[1].Value] = parsed.Groups[2].Value;
        }
        string Get(string key) => properties.TryGetValue(key, out var val) ? val.Trim() : "";
        string First(params string[] keys) => keys.Select(Get).FirstOrDefault(s => s.Length > 0) ?? "";
        int.TryParse(Get("ro.build.version.sdk"), out int sdk);
        string abiList = First("ro.product.cpu.abilist", "ro.product.cpu.abi");
        string locale = First("persist.sys.locale", "ro.product.locale");
        if (locale.Length == 0) locale = (Get("persist.sys.language") + "-" + Get("persist.sys.country")).Trim('-');
        int.TryParse(First("qemu.sf.lcd_density", "ro.sf.lcd_density"), out int density);
        var wm = await Shell(device, ct, "wm", "density").ConfigureAwait(false);
        if (wm.ExitCode == 0)
            foreach (Match item in Regex.Matches(wm.Output, @"(?i)(?:Override|Physical) density:\s*(\d+)"))
                if (int.TryParse(item.Groups[1].Value, out int value)) density = value;
        return new DeviceSpec
        {
            Sdk = sdk,
            Abis = abiList.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries).Select(s => s.Trim()).ToArray(),
            Density = density, Locale = locale.Replace('_', '-')
        };
    }

    public async Task<long?> VersionAsync(Device device, string package, CancellationToken ct)
    {
        CheckPackage(package);
        string user = await UserAsync(device, ct).ConfigureAwait(false);
        return await VersionForUserAsync(device, package, user, ct).ConfigureAwait(false);
    }

    private async Task<long?> VersionForUserAsync(Device device, string package, string user, CancellationToken ct)
    {
        var pm = await Shell(device, ct, "pm", "list", "packages", "--show-versioncode", "--user", user, package).ConfigureAwait(false);
        if (pm.ExitCode == 0 && !Regex.IsMatch(pm.Output, @"(?im)^(?:error|exception|unknown)"))
        {
            if (!HasPackage(pm.Output, package)) return null;
            var version = Regex.Match(pm.Output, @"(?m)^package:" + Regex.Escape(package) + @"\s+versionCode:(\d+)");
            if (version.Success && long.TryParse(version.Groups[1].Value, out long value)) return value;
        }
        else if (!await IsInstalledForUserAsync(device, package, user, ct).ConfigureAwait(false)) return null;
        string details = Required(await Shell(device, ct, "dumpsys", "package", package).ConfigureAwait(false), T("读取版本", "read the installed version"));
        Match code = Regex.Match(details, @"(?m)^\s*versionCode=(\d+)\b");
        if (!code.Success || !long.TryParse(code.Groups[1].Value, out long result))
            throw new AdbException(T("无法确定设备上的版本", "Could not determine the installed version."));
        return result;
    }

    private static bool HasPackage(string output, string package) =>
        output.Split('\n').Any(s => s.Trim() == "package:" + package || s.Trim().StartsWith("package:" + package + " ", StringComparison.Ordinal));

    private async Task<bool> IsInstalledForUserAsync(Device device, string package, string user, CancellationToken ct)
    {
        string list = Required(await Shell(device, ct, "pm", "list", "packages", "--user", user, package)
            .ConfigureAwait(false), T("查找已安装应用", "find the installed app"));
        return HasPackage(list, package);
    }

    // Only an explicit launch can follow a reconnected device. Keep the job's
    // original transport intact for the queue and all installation checks.
    private async Task<Device> ResolveLaunchTargetAsync(Device original, CancellationToken ct)
    {
        var devices = await ListAsync(ct).ConfigureAwait(false);
        var matches = devices.Where(d => d.Serial == original.Serial).ToArray();
        if (matches.Length == 0)
            throw new AdbException(T("未找到安装此应用的设备，请重新连接后再点「启动」。",
                "Reconnect the device where you installed this app, then click Launch again."), true);
        if (matches.Length > 1)
            throw new AdbException(T("多台设备的序列号相同，请只连接安装此应用的设备后重试。",
                "Multiple devices have the same serial number. Connect only the device where you installed this app and try again."), true);
        var target = matches[0];
        if (!target.Ready)
            throw new AdbException(T($"原设备未就绪（{target.StateLabel}）。请在连接恢复后再点「启动」。",
                $"The original device is not ready ({target.StateLabel}). Click Launch again once it is connected."), true);
        if (ValidTransport(original.TransportId) && !ValidTransport(target.TransportId))
            throw new AdbException(T("ADB 未返回设备连接编号，请检查 ADB 版本并重新连接设备。",
                "ADB did not report a transport ID. Check your ADB version and reconnect the device."), true);
        if (original.Model.Length > 0 && target.Model.Length > 0 && original.Model != target.Model)
            throw new AdbException(T("设备型号与安装时不符，请连接原设备后重试。",
                "The device model has changed. Reconnect the original device and try again."), true);
        return target;
    }

    public async Task<string> LaunchAsync(Device device, string package, CancellationToken ct, string? expectedUser = null)
    {
        CheckPackage(package);
        var target = expectedUser == null ? device : await ResolveLaunchTargetAsync(device, ct).ConfigureAwait(false);
        string user = await UserAsync(target, ct).ConfigureAwait(false);
        if (expectedUser != null)
        {
            if (user != expectedUser) throw new AdbException(T("Android 用户已变更，已停止启动", "The Android user changed. Launch cancelled."));
            if (target.TransportId != device.TransportId &&
                !await IsInstalledForUserAsync(target, package, user, ct).ConfigureAwait(false))
                throw new AdbException(T("在重新连接的设备上未找到此应用，请检查设备和 Android 用户。",
                    "This app was not found after reconnecting. Check the device and Android user."));
            await VerifyDeviceAsync(target, ct).ConfigureAwait(false);
        }
        string output = Required(await Shell(target, ct, "am", "start", "--user", user, "-a", "android.intent.action.MAIN",
            "-c", "android.intent.category.LAUNCHER", "-p", package).ConfigureAwait(false), T("启动应用", "launch the app"));
        if (Regex.IsMatch(output, @"(?im)^(Error|Exception|SecurityException)")) throw new AdbException(T("启动失败：", "Launch failed. ") + output);
        return T("已启动 ", "Launched ") + package;
    }

    internal static string Endpoint(string address, bool requirePort)
    {
        string raw = address?.Trim() ?? "";
        var match = Regex.Match(raw, @"\A(\[[0-9a-fA-F:.]+\]|[a-zA-Z0-9][a-zA-Z0-9.\-]*)(?::([0-9]{1,5}))?\z");
        if (!match.Success || (requirePort && !match.Groups[2].Success)) throw new AdbException(T("请输入设备地址和端口，例如 192.168.1.10:5555", "Enter the device address and port, e.g. 192.168.1.10:5555."));
        string host = match.Groups[1].Value;
        if (host.StartsWith("[", StringComparison.Ordinal) && !IPAddress.TryParse(host.Trim('[', ']'), out _))
            throw new AdbException(T("IPv6 地址无效", "Invalid IPv6 address."));
        string port = match.Groups[2].Success ? match.Groups[2].Value : "5555";
        if (!ushort.TryParse(port, out ushort n) || n == 0) throw new AdbException(T("端口须为 1 到 65535", "The port must be between 1 and 65535."));
        return host + ":" + n.ToString(CultureInfo.InvariantCulture);
    }

    public async Task<string> PairAsync(string address, string code, CancellationToken ct)
    {
        string endpoint = Endpoint(address, true);
        code = code?.Trim() ?? "";
        if (!Regex.IsMatch(code, @"\A[0-9]{6}\z")) throw new AdbException(T("请输入手机上的六位配对码", "Enter the six-digit pairing code from the phone."));
        var r = await _runner.RunAsync(new[] { "pair", endpoint }, 30, ct, input: code).ConfigureAwait(false);
        if (r.ExitCode != 0 || r.Combined.IndexOf("Successfully paired", StringComparison.OrdinalIgnoreCase) < 0)
            throw new AdbException(T("配对失败，请检查配对端口和配对码，或更新 ADB 后重试", "Pairing failed. Check the pairing port and code, or update ADB and try again."));
        return T($"已配对 {endpoint}，请使用无线调试页面上的连接端口",
            $"Paired with {endpoint}. Use the connection port shown on the Wireless debugging screen.");
    }

    public async Task<string> ConnectAsync(string address, CancellationToken ct)
    {
        string endpoint = Endpoint(address, false);
        var r = await _runner.RunAsync(new[] { "connect", endpoint }, 20, ct).ConfigureAwait(false);
        if (r.ExitCode != 0 || !Regex.IsMatch(r.Combined, @"(?im)^(already )?connected to\s+"))
            throw new AdbException(T("连接失败，请检查无线调试端口和网络。", "Connection failed. Check the wireless debugging port and network. ") + r.Combined);
        return T("已连接 ", "Connected to ") + endpoint;
    }
}
