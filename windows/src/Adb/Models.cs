using System;
using System.Runtime.CompilerServices;
using static ClickAPK.Localization;

[assembly: InternalsVisibleTo("ClickAPK.Adb.Tests")]
[assembly: InternalsVisibleTo("ClickAPK.Flow.Tests")]

namespace ClickAPK.Adb;

public sealed class AdbException : Exception
{
    public bool Disconnected { get; }
    public bool Uninstalled { get; internal set; }
    public AdbException(string message, bool disconnected = false, Exception? cause = null)
        : base(message, cause) { Disconnected = disconnected; }
}

public sealed class Device
{
    public string Serial { get; set; } = "";
    public string Model { get; set; } = "";
    public string TransportId { get; set; } = "";
    public string State { get; set; } = "";
    public bool Ready => State == "device";
    public string DisplayName => string.IsNullOrEmpty(Model) ? Serial : Model.Replace('_', ' ');
    public string StateLabel => State switch
    {
        "device" => T("已连接", "Connected"),
        "offline" => T("离线", "Offline"),
        "unauthorized" => T("请在手机上允许 USB 调试", "Allow USB debugging on the phone"),
        "no permissions" => T("没有访问权限", "Access denied"),
        _ => State
    };
    public override string ToString() => DisplayName == Serial ? Serial : $"{DisplayName} ({Serial})";
    internal Device Copy() => (Device)MemberwiseClone();
}

public sealed class DeviceSpec
{
    public int Sdk { get; set; }
    public int Density { get; set; }
    public string[] Abis { get; set; } = Array.Empty<string>();
    public string Locale { get; set; } = "";
}

public sealed class InstallResult
{
    public bool Success { get; internal set; }
    public string Message { get; internal set; } = "";
    public string Code { get; internal set; } = "";
    public string User { get; internal set; } = "";
    public bool Disconnected { get; internal set; }
    public bool Conflict { get; internal set; }
    public string ConflictPackage { get; internal set; } = "";
    public string Output { get; internal set; } = "";
    internal Device? Device { get; set; }
    internal string[] Apks { get; set; } = Array.Empty<string>();
    internal FileStamp[] Stamps { get; set; } = Array.Empty<FileStamp>();
    internal bool HasMismatchedPackages { get; set; }
}

// Only a verified conflict can be passed to ReinstallAsync. Never take a
// package, Android user or device directly from the confirmation dialog.
public sealed class UninstallCheck
{
    public string Package { get; }
    public string User { get; }
    public string Serial => Target.Serial;
    internal readonly Device Target;
    internal readonly string[] Apks;
    internal readonly FileStamp[] Stamps;
    internal int Consumed;
    internal UninstallCheck(InstallResult result, string package)
    {
        Target = result.Device!.Copy();
        User = result.User;
        Package = package;
        Apks = result.Apks;
        Stamps = result.Stamps;
    }
}
