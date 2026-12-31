using System.Security.Cryptography;
using ClickAPK.Adb;

internal sealed class Fake : IAdbRunner
{
    private const string Error = "INSTALL_FAILED_UPDATE_INCOMPATIBLE";
    private readonly Action<bool,string> Check;
    internal readonly string App;
    internal string Version = "7000000000";
    internal Func<string>? DeviceList { get; set; }
    internal Action<string[]>? OnInstall { get; set; }
    internal Action? OnPush { get; set; }
    internal int FailPushNumber { get; set; }
    internal Fake(Action<bool,string> check, string package = "com.example.demo")
    {
        Check = check;
        App = package;
    }
    internal string Transport = "7", User = "10";
    internal bool ThirdParty = true, Installed = true, Conflict, Legacy = false, LowSpace, Corrupt = false;
    internal int Uninstalls, Pushes;
    internal readonly List<string> Commands = new();
    internal readonly Dictionary<string,string> Files = new();
    internal string? LastInput;

    public Task<CommandResult> RunAsync(string[] args, int seconds, CancellationToken ct, string? input = null)
    {
        ct.ThrowIfCancellationRequested();
        string command = string.Join(" ", args);
        Commands.Add(command);
        LastInput = input;
        return Task.FromResult(Respond(args, command));
    }

    CommandResult Respond(string[] args, string cmd)
    {
        if (cmd == "devices -l")
        {
            string rows = DeviceList?.Invoke() ??
                $"DEVICE1 device usb:1 model:Pixel_8 transport_id:{Transport}\r\nemulator-5554 device transport_id:2\n10.0.0.1:5555 unauthorized transport_id:3\nABCD offline transport_id:4\n";
            return new(0, "List of devices attached\r\n" + rows);
        }
        if (cmd == "connect 192.168.1.4:5555") return new(0, "connected to 192.168.1.4:5555");
        if (cmd == "pair [::1]:1234") return new(0, "Successfully paired to [::1]:1234");
        if (Transport.Length == 0) Check(args[0] == "-s" && args[1] == "DEVICE1", "legacy ADB targets the original serial");
        else Check(args[0] == "-t" && args[1] == Transport, "command bound to active transport");
        if (args[2] == "install" || args[2] == "install-multiple")
        {
            OnInstall?.Invoke(args);
            return Conflict ? new(1, $"Failure [{Error}: Existing package {App} signatures do not match]") : new(0, "Performing Streamed Install\r\nSuccess");
        }
        if (args[2] == "push")
        {
            Pushes++;
            OnPush?.Invoke();
            if (Pushes == FailPushNumber) return new(1, "", "adb: error: device offline");
            Files[args[4]] = Corrupt ? new string('0', 64) : Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(args[3]))).ToLowerInvariant();
            return new(0, "1 file pushed");
        }
        if (args[2] != "shell") throw new Exception("Unexpected command " + cmd);
        string script = string.Join(" ", args.Skip(3));
        if (script == "am get-current-user") return new(0, User);
        if (script == "getprop") return new(0, "[ro.build.version.sdk]: [34]\n[ro.product.cpu.abilist]: [arm64-v8a,armeabi-v7a]\n[ro.product.locale]: [zh_CN]");
        if (script == "wm density") return new(0, "Physical density: 400\nOverride density: 420");
        if (script == $"pm list packages -3 --user 10 {App}") return new(0, $"package:{App}.other\n" + (ThirdParty ? $"package:{App}" : ""));
        if (script == $"pm list packages --show-versioncode --user 10 {App}") return Legacy ? new(1, "Error: unknown option") : new(0, $"package:{App}.other versionCode:5\n" + (Installed ? $"package:{App} versionCode:{Version}" : ""));
        if (script == $"pm list packages --user 10 {App}") return new(0, $"package:{App}.other\n" + (Installed ? $"package:{App}" : ""));
        if (script == $"dumpsys package {App}") return new(0, "Package\n    versionCode=21 minSdk=21 targetSdk=29");
        if (script == $"pm uninstall --user 10 {App}") { Uninstalls++; return new(0, "Success"); }
        if (script.StartsWith("am start --user 10 ")) return new(0, "Starting");
        if (script.Contains("mkdir -p")) return new(0, "");
        if (script.Contains("sha256sum"))
        {
            string file = script.Split(' ')[3];
            return new(0, Files.TryGetValue(file, out string? digest) ? digest + "  " + file : "ABSENT");
        }
        if (script.StartsWith("df -k ")) return new(0, $"/storage 1000 100 {(LowSpace ? 0 : 900)} 10% /storage");
        if (script.Contains("mv -f"))
        {
            string[] parts = script.Split(' ');
            Files[parts[^1]] = Files[parts[^2]];
            Files.Remove(parts[^2]);
            return new(0, "");
        }
        if (script.StartsWith("rm -f ")) { Files.Remove(args[^1]); return new(0, ""); }
        throw new Exception("Unexpected command " + cmd);
    }
}
