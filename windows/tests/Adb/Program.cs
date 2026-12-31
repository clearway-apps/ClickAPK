using System.Globalization;
using System.Reflection;
using System.Text;
using ClickAPK.Adb;

static class Program
{
    const string App = "com.example.demo";
    const string Error = "INSTALL_FAILED_UPDATE_INCOMPATIBLE";
    static int assertions;
    static readonly Device Phone = new() { Serial = "DEVICE1", TransportId = "7", State = "device" };
    static readonly CancellationToken Ct = CancellationToken.None;

    static void Check(bool pass, string label)
    {
        if (!pass) throw new Exception("Failed: " + label);
        assertions++;
    }

    static async Task<T> Fails<T>(Func<Task> call, string label) where T : Exception
    {
        try { await call(); }
        catch (T e) { assertions++; return e; }
        throw new Exception("Not rejected: " + label);
    }

    static void TestLanguage()
    {
        var original = CultureInfo.CurrentUICulture;
        var originalDefault = CultureInfo.DefaultThreadCurrentUICulture;
        var format = CultureInfo.CurrentCulture;
        var system = CultureInfo.GetCultureInfo("zh-TW");
        try
        {
            Check(ClickAPK.Localization.Normalize("invalid") == "system", "invalid preference follows system");
            Check(ClickAPK.Localization.Resolve("system", CultureInfo.GetCultureInfo("ja-JP")).Name == "en-US",
                "unsupported system language falls back to English");
            Check(ClickAPK.Localization.Resolve("zh-Hans", CultureInfo.GetCultureInfo("en-US")).Name == "zh-CN",
                "explicit Chinese overrides system");
            var failure = new CommandResult(1, $"Failure [{Error}]");
            ClickAPK.Localization.Apply("system", system);
            var zh = AdbClient.ParseInstall(failure);
            Check(Phone.StateLabel == "已连接" && zh.Message == "签名或更新信息不兼容",
                "Chinese system language uses simplified Chinese");
            ClickAPK.Localization.Apply("en", system);
            var en = AdbClient.ParseInstall(failure);
            Check(Phone.StateLabel == "Connected" && en.Message == "The signature or update information is incompatible.",
                "state and conflict labels follow language changes");
            Check(zh.Conflict && en.Conflict && zh.Code == Error && en.Code == Error && en.Output == zh.Output,
                "language switch preserves the raw ADB failure and conflict code");
            Check(CultureInfo.CurrentCulture == format && CultureInfo.CurrentUICulture.Name == "en-US"
                && CultureInfo.DefaultThreadCurrentUICulture?.Name == "en-US", "only UI culture changes");
        }
        finally
        {
            CultureInfo.DefaultThreadCurrentUICulture = originalDefault;
            CultureInfo.CurrentUICulture = original;
        }
    }

    // The process under test is this executable, with no dependency on a real
    // adb client, daemon, connected phone or an Android SDK.
    static async Task Main(string[] args)
    {
        if (args.Length > 0)
        {
            if (args[0] == "wait") { await Task.Delay(30000); return; }
            if (args[0] != "echo") throw new InvalidOperationException();
            // Mirror adb's UTF-8 pipes independently of the Windows console code page.
            var encoding = new UTF8Encoding(false);
            using var input = new StreamReader(Console.OpenStandardInput(), encoding);
            using var output = new StreamWriter(Console.OpenStandardOutput(), encoding);
            using var error = new StreamWriter(Console.OpenStandardError(), encoding);
            output.WriteLine(string.Join("|", args.Skip(1)));
            output.WriteLine(await input.ReadLineAsync());
            error.WriteLine("模拟输出");
            return;
        }
        TestLanguage();
        var root = Directory.CreateTempSubdirectory("clickapk-adb-");
        try
        {
            await TestRunner(root.FullName);
            await TestDevices();
            await TestLaunchAfterReconnect();
            await TestInstall(root.FullName);
            await TestObb(root.FullName);
        }
        finally { root.Delete(true); }
        Console.WriteLine($"ADB: {assertions} checks passed. No hardware was accessed.");
    }

    static async Task TestRunner(string root)
    {
        string exe = Environment.ProcessPath!;
        string[] prefix = Path.GetFileNameWithoutExtension(exe) == "dotnet"
            ? new[] { Assembly.GetExecutingAssembly().Location } : Array.Empty<string>();
        var runner = new AdbRunner(exe);
        string[] sent = { "中文 路径", "foo&bar", "C:\\some path\\", "a\"b", "", "a\\\"b" };
        var r = await runner.RunAsync(prefix.Concat(new[] { "echo" }).Concat(sent).ToArray(), 10, Ct, "012345");
        Check(r.ExitCode == 0 && r.Output.Replace("\r", "") == string.Join("|", sent) + "\n012345",
              $"argument round-trip (exit {r.ExitCode}, output: {r.Output}, stderr: {r.Error})");
        Check(r.Error == "模拟输出", "UTF-8 stderr");
        using var cts = new CancellationTokenSource(100);
        string[] sleep = prefix.Concat(new[] { "wait" }).ToArray();
        await Fails<OperationCanceledException>(() => runner.RunAsync(sleep, 5, cts.Token), "client cancellation");
        await Fails<AdbException>(() => runner.RunAsync(sleep, 1, Ct), "client timeout");

        string fake = Path.Combine(root, "adb.exe");
        File.WriteAllText(fake, "not executed");
        Check(AdbClient.Resolve(fake) == fake, "explicit adb path");
        string priorPath = Environment.GetEnvironmentVariable("PATH") ?? "";
        string cwd = Directory.GetCurrentDirectory();
        try
        {
            Directory.SetCurrentDirectory(root);
            Environment.SetEnvironmentVariable("PATH", "." + Path.PathSeparator + root);
            Check(AdbClient.Resolve() != fake && AdbClient.Resolve() != Path.GetFullPath("adb.exe"), "ignore cwd in PATH");
        }
        finally
        {
            Directory.SetCurrentDirectory(cwd);
            Environment.SetEnvironmentVariable("PATH", priorPath);
        }
    }

    static async Task TestDevices()
    {
        var fake = new Fake(Check);
        var client = new AdbClient(fake);
        Device[] devices = await client.ListAsync(Ct);
        Check(devices.Length == 4 && devices[0].DisplayName == "Pixel 8", "device parsing");
        Check(devices[0].TransportId == "7" && devices[1].Serial == "emulator-5554", "session identity");
        Check(!devices[2].Ready && !devices[3].Ready, "offline and unauthorized");
        var spec = await client.GetSpecAsync(Phone, Ct);
        Check(spec.Sdk == 34 && spec.Density == 420 && spec.Abis[0] == "arm64-v8a" && spec.Locale == "zh-CN", "device profile");
        Check(await client.VersionAsync(Phone, App, Ct) == 7000000000, "64-bit installed version");
        fake.Installed = false;
        Check(await client.VersionAsync(Phone, App, Ct) == null, "missing vs similarly named package");
        fake.Installed = true;
        fake.Legacy = true;
        Check(await client.VersionAsync(Phone, App, Ct) == 21, "legacy dumpsys fallback");
        await client.LaunchAsync(Phone, App, Ct, "10");
        fake.User = "11";
        await Fails<AdbException>(() => client.LaunchAsync(Phone, App, Ct, "10"), "no launch after changing Android user");
        fake.User = "10";
        Check(fake.Commands.Count(c => c.Contains("am start --user")) == 1, "only one explicit launch");
        await Fails<AdbException>(() => client.LaunchAsync(Phone, "com.example;bad", Ct), "reject shell metacharacters");
        await client.ConnectAsync("192.168.1.4", Ct);
        await client.PairAsync("[::1]:1234", "001234", Ct);
        Check(fake.LastInput == "001234" && !fake.Commands.Any(c => c.Contains("001234")), "pair code not in command line");
        await Fails<AdbException>(() => client.PairAsync("example.com", "001234", Ct), "explicit pairing port");
        await Fails<AdbException>(() => client.ConnectAsync("device:0", Ct), "invalid port");
        await Fails<AdbException>(() => client.ConnectAsync("a b", Ct), "invalid address");
    }

    static async Task TestLaunchAfterReconnect()
    {
        var fake = new Fake(Check);
        var client = new AdbClient(fake);
        var original = (await client.ListAsync(Ct))[0];
        Task Launch() => client.LaunchAsync(original, App, Ct, "10");

        fake.Transport = "9";
        await Launch();
        Check(fake.Commands.Last() == $"-t 9 shell am start --user 10 -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p {App}",
            "launch on the original phone's new connection even with an emulator online");
        Check(original.TransportId == "7", "launch leaves the installation session unchanged");
        fake.Commands.Clear();
        foreach (var devices in new[] {
            "", "emulator-5554 device transport_id:2", "DEVICE1 offline transport_id:9",
            "DEVICE1 unauthorized transport_id:9", "DEVICE1 device model:Other transport_id:9",
            "DEVICE1 device model:Pixel_8", "DEVICE1 device transport_id:0",
            "DEVICE1 device transport_id:9\nDEVICE1 device transport_id:10"
        })
        {
            fake.DeviceList = () => devices;
            await Fails<AdbException>(Launch, "no unique original device: " + devices);
        }
        Check(fake.Commands.All(c => c == "devices -l"), "no shell commands on an unverified device");

        fake.DeviceList = null;
        fake.User = "11";
        await Fails<AdbException>(Launch, "different Android user on reconnect");
        fake.User = "10";
        fake.Installed = false;
        await Fails<AdbException>(Launch, "missing package on reconnect");
        fake.Installed = true;
        int scans = 0;
        fake.DeviceList = () => $"DEVICE1 device model:Pixel_8 transport_id:{9 + scans++}";
        await Fails<AdbException>(Launch, "connection changed again before launch");
        Check(!fake.Commands.Any(c => c.Contains("am start")), "failed launch checks never start an app");

        fake.Transport = "";
        fake.DeviceList = () => "DEVICE1 device model:Pixel_8";
        var legacy = (await client.ListAsync(Ct)).Single();
        await client.LaunchAsync(legacy, App, Ct, "10");
        Check(fake.Commands.Last().StartsWith("-s DEVICE1 shell am start --user 10 "),
            "legacy ADB without transport IDs still launches by serial");
    }

    static async Task TestInstall(string root)
    {
        foreach (string code in new[] { "UPDATE_INCOMPATIBLE", "SHARED_USER_INCOMPATIBLE", "VERSION_DOWNGRADE",
            "REPLACE_COULDNT_DELETE", "ALREADY_EXISTS", "DUPLICATE_PACKAGE", "PERMISSION_MODEL_DOWNGRADE",
            "SANDBOX_VERSION_DOWNGRADE", "UID_CHANGED" })
        {
            var parsed = AdbClient.ParseInstall(new CommandResult(1, "", $"adb: failed to install demo.apk: Failure [INSTALL_FAILED_{code}: Existing package {App} signatures do not match]"));
            Check(parsed.Conflict && parsed.ConflictPackage == App && !parsed.Success, "conflict " + code);
        }
        foreach (string noise in new[] { $"adb: failed to install {Error}.apk: error: offline", $"Failure [{Error}].apk",
                 "Success\nFailure [INSTALL_FAILED_TEST_ONLY]", "Success? no", "errors" })
        {
            var parsed = AdbClient.ParseInstall(new CommandResult(0, noise));
            Check(!parsed.Success && !parsed.Conflict, "no unsafe conflict from " + noise);
        }
        Check(AdbClient.ParseInstall(new CommandResult(1, "adb: error: device offline")).Disconnected, "device interrupted");
        string source = Path.Combine(root, "测试 空格.apk");
        string split = Path.Combine(root, "split.apk");
        string[] files = { source, split };
        File.WriteAllText(source, "base");
        File.WriteAllText(split, "split");
        var fake = new Fake(Check);
        var client = new AdbClient(fake);
        var ok = await client.InstallAsync(Phone, new[] { source }, Ct);
        Check(ok.Success && ok.User == "10", "successful install");
        await Fails<AdbException>(() => client.VerifyAsync(Phone, App, ok, Ct), "success cannot authorize deletion");
        fake.Conflict = true;
        var failure = await client.InstallAsync(Phone, files, Ct);
        Check(failure.Conflict && failure.ConflictPackage == App, "split conflict");
        Check(fake.Commands.Last().Contains("install-multiple --user 10 -r -d -t"), "version flags");
        await Fails<AdbException>(() => client.VerifyAsync(Phone, "com.example.other", failure, Ct), "mismatched conflict package");
        fake.ThirdParty = false;
        await Fails<AdbException>(() => client.VerifyAsync(Phone, App, failure, Ct), "system or work-profile app");
        fake.ThirdParty = true;
        var check = await client.VerifyAsync(Phone, App, failure, Ct);
        fake.Transport = "8";
        await Fails<AdbException>(() => client.ReinstallAsync(check, files, () => {}, Ct), "replacement transport");
        fake.Transport = "7";
        check = await client.VerifyAsync(Phone, App, failure, Ct);
        fake.User = "11";
        await Fails<AdbException>(() => client.ReinstallAsync(check, files, () => {}, Ct), "user switched during dialog");
        fake.User = "10";
        check = await client.VerifyAsync(Phone, App, failure, Ct);
        await Fails<InvalidDataException>(() => client.ReinstallAsync(check, files, () => throw new InvalidDataException(), Ct), "snapshot rejected");
        check = await client.VerifyAsync(Phone, App, failure, Ct);
        File.AppendAllText(split, "tampered");
        await Fails<AdbException>(() => client.ReinstallAsync(check, files, () => {}, Ct), "split changed");
        Check(fake.Uninstalls == 0, "no uninstall on rejected cases");
        failure = await client.InstallAsync(Phone, files, Ct);
        check = await client.VerifyAsync(Phone, App, failure, Ct);
        var afterRemoval = await Fails<AdbException>(() => client.ReinstallAsync(check, files, () => {}, Ct), "reinstall failure");
        Check(afterRemoval.Uninstalled && fake.Uninstalls == 1, "partial result, no recursive retry");
        await Fails<AdbException>(() => client.ReinstallAsync(check, files, () => {}, Ct), "one-shot approval");
        check = await client.VerifyAsync(Phone, App, failure, Ct);
        fake.Conflict = false;
        Check((await client.ReinstallAsync(check, files, () => {}, Ct)).Success && fake.Uninstalls == 2, "confirmed reinstall");
    }

    static async Task TestObb(string root)
    {
        var fake = new Fake(Check);
        var client = new AdbClient(fake);
        string[] files = new[] { $"main.42.{App}.obb", $"patch.43.{App}.obb" }.Select(n => Path.Combine(root, n)).ToArray();
        File.WriteAllText(files[0], "primary data");
        File.WriteAllText(files[1], "updates");
        var samples = new List<long>();
        Task Copy(bool allow = false) => client.TransferObbAsync(Phone, App, "10", files, _ => Task.FromResult(allow),
            (_, done, total) => { Check(done <= total, "progress range"); samples.Add(done); }, Ct);
        await Fails<AdbException>(() => client.TransferObbAsync(Phone, "com.example.other", "10", files,
            _ => Task.FromResult(true), (_,_,_) => {}, Ct), "OBB package mismatch");
        fake.LowSpace = true;
        await Fails<AdbException>(() => Copy(), "insufficient space");
        Check(fake.Pushes == 0, "no partial transfer on insufficient space");
        fake.LowSpace = false;
        await Copy();
        string main = $"/storage/emulated/10/Android/obb/{App}/main.42.{App}.obb";
        Check(fake.Files.Count == 2 && fake.Files.ContainsKey(main) && fake.Pushes == 2, "main and patch preserved by name");
        Check(samples.Last() == 19 && samples.SequenceEqual(samples.Order()), "aggregate progress");
        await Copy();
        Check(fake.Pushes == 2, "retry skips verified files");
        File.AppendAllText(files[0], "changed");
        string saved = fake.Files[main];
        await Fails<AdbException>(() => Copy(), "existing different resource needs approval");
        Check(fake.Pushes == 2 && fake.Files[main] == saved, "original preserved");
        fake.Corrupt = true;
        await Fails<AdbException>(() => Copy(true), "uploaded checksum mismatch");
        Check(fake.Files.Count == 2 && fake.Files[main] == saved, "staging file removed");
        fake.Corrupt = false;
        fake.OnPush = () => fake.Version = "21";
        await Fails<AdbException>(() => Copy(true), "installed version changed before OBB replacement");
        Check(fake.Files.Count == 2 && fake.Files[main] == saved, "stale OBB was not committed");
        fake.OnPush = null;
        fake.Version = "7000000000";
        await Copy(true);
        Check(fake.Files[main] != saved, "approved replacement after verification");
    }
}
