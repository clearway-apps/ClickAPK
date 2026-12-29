using System.Globalization;
using System.Collections.Concurrent;
using System.IO.Compression;
using ClickAPK.Adb;
using ClickAPK.Core;
using ClickAPK.Packages;

// The dispatcher and the device are simulated; parsing, snapshotting, per-device
// scheduling, install control flow, and ADB command generation are production code.
internal sealed class Dispatcher : SynchronizationContext
{
    private readonly BlockingCollection<Action> work = new();
    public override void Post(SendOrPostCallback cb, object? state) => work.Add(() => cb(state));

    public void Until(Func<bool> complete)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        while (!complete()) work.Take(timeout.Token).Invoke();
    }
}

internal static class Program
{
    const string Package = "dev.clickapk.fixture";
    static readonly string Apk = Path.Combine(AppContext.BaseDirectory, "fixture.apk");
    static readonly string Apks = Path.Combine(AppContext.BaseDirectory, "fixture.apks");
    static readonly Dispatcher Ui = new();
    static int passes;
    static void Check(bool valid, string label)
    {
        if (!valid) throw new InvalidOperationException(label);
        Interlocked.Increment(ref passes);
    }

    static void Main()
    {
        SynchronizationContext.SetSynchronizationContext(Ui);
        var temp = Directory.CreateTempSubdirectory("click-flow-");
        try
        {
            TestSnapshots(temp.FullName);
            TestSplits();
            TestObbRetry(temp.FullName);
            TestConflicts();
        }
        finally { temp.Delete(true); }
        Console.WriteLine($"Flow: {passes} checks passed with simulated ADB.");
    }

    sealed class Scenario
    {
        internal readonly Fake Adb = new(Check, Package) { Version = "42" };
        internal readonly DeviceQueue Queue = new();
        internal readonly List<Stage> History = new();
        internal readonly Device Phone = new() { Serial = "DEVICE1", State = "device", TransportId = "7" };
        internal readonly AdbClient Client;
        private readonly InstallFlow flow;
        internal Func<string, string, bool>? Confirm;

        public Scenario()
        {
            Queue.Refresh(new[] { Phone });
            Client = new AdbClient(Adb);
            flow = new InstallFlow(Queue, () => {}, (title, text) =>
                Task.FromResult(Confirm?.Invoke(title, text) ?? throw new InvalidOperationException("Unexpected prompt: " + title)),
                job => History.Add(job.State));
        }

        internal Job Enqueue(string path, bool waited = false)
        {
            using var snapshot = BuildSnapshot.Capture(new[] { path }).Single();
            return Queue.Add(snapshot, Phone, waited);
        }

        internal void Pump() => flow.Pump(Client, CancellationToken.None);
        internal void Complete()
        {
            Pump();
            Ui.Until(() => !Queue.Active);
            foreach (var job in Queue.Rows)
                Check(!Directory.Exists(job.Build.DirectoryPath), "terminal task leaked its snapshot");
        }
    }

    static void TestSnapshots(string root)
    {
        string path = Path.Combine(root, "相同 文件.apk");
        var s = new Scenario();
        var sent = new List<long>();
        s.Adb.OnInstall = args => sent.Add(PackageReader.Read(args[^1]).VersionCode);
        Job Recompile(int version)
        {
            using (var f = File.Create(path))
            using (var zip = new ZipArchive(f, ZipArchiveMode.Create))
            using (var writer = new StreamWriter(zip.CreateEntry("AndroidManifest.xml").Open()))
                writer.Write($"<manifest xmlns:android='http://schemas.android.com/apk/res/android' package='{Package}' android:versionCode='{version}'><application android:label='test'/></manifest>");
            return s.Enqueue(path);
        }

        var completed = Recompile(101);
        Recompile(102);
        Recompile(103);
        File.Delete(path);
        s.Complete();
        Check(sent.SequenceEqual(new long[] { 101, 102, 103 }), "overwriting an input must not overwrite queued builds");
        Check(s.History.SequenceEqual(new[] { Stage.Done, Stage.Done, Stage.Done }), "three recorded successes");
        var original = CultureInfo.CurrentUICulture;
        try
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("zh-CN");
            Check(completed.Note == "已安装到 DEVICE1" && completed.Comparison == "升级 42 → 101",
                "completed task details in Chinese");
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("en-US");
            Check(completed.Note == "Installed on DEVICE1" && completed.Comparison == "Upgrade 42 → 101",
                "existing task details update in English");
        }
        finally { CultureInfo.CurrentUICulture = original; }
        sent.Clear();
        var second = new Scenario();
        second.Adb.OnInstall = s.Adb.OnInstall;
        s = second;
        var first = Recompile(101);
        var cancelled = Recompile(102);
        Recompile(103);
        s.Queue.Finish(cancelled, Stage.Cancelled, "移除");
        s.Queue.Refresh(Array.Empty<Device>());
        s.Adb.Transport = "9";
        s.Queue.Refresh(new[] { new Device { Serial = "DEVICE1", State = "device", TransportId = "9" } });
        s.Pump();
        Check(sent.Count == 0 && first.NeedsConfirmation && s.Queue.OnClose == CloseAction.Minimize, "no automatic reconnect");
        Check(s.Queue.Resume(first), "resume after confirmation");
        s.Complete();
        Check(sent.SequenceEqual(new long[] { 101, 103 }), "cancelled pending item not installed");
    }

    static void TestSplits()
    {
        var s = new Scenario();
        string[] parts = Array.Empty<string>();
        s.Adb.OnInstall = args => parts = args.Where(p => p.EndsWith(".apk"))
            .Select(p => PackageReader.Read(p).SplitName ?? "base").ToArray();
        var job = s.Enqueue(Apks);
        s.Complete();
        Check(job.State == Stage.Done, "APKS failure: " + job.Note);
        Check(parts.Contains("base") && parts.Any(name => name.Contains("arm64")) &&
              !parts.Any(name => name.Contains("x86")), "only matching ABI sent");
        Check(s.Adb.Commands.Count(c => c.Contains("install-multiple")) == 1, "exactly one split installation");
    }

    static void TestObbRetry(string root)
    {
        string path = Path.Combine(root, "resources.xapk");
        using (var zip = ZipFile.Open(path, ZipArchiveMode.Create))
        {
            zip.CreateEntryFromFile(Apk, "base.apk");
            foreach (var name in new[] { "main.37", "patch.42" })
            {
                using var writer = new StreamWriter(zip.CreateEntry($"Android/obb/{Package}/{name}.{Package}.obb").Open());
                writer.Write("contents " + name);
            }
        }

        var s = new Scenario();
        s.Adb.LowSpace = true;
        var job = s.Enqueue(path);
        var next = s.Enqueue(Apk);
        s.Pump();
        Ui.Until(() => s.History.Count > 0);
        Check(job.State == Stage.ResourceFailed && job.Installed && next.NeedsConfirmation, "partial install recorded: " + job.Note);
        Check(s.Adb.Pushes == 0 && s.Adb.Commands.Count(c => c.Contains("install ")) == 1, "paused after OBB preflight");
        s.Adb.LowSpace = false;
        Check(s.Queue.Resume(job), "retry failed resource");
        s.Complete();
        Check(s.Adb.Pushes == 2 && s.Adb.Files.Count == 2, "main and patch reached the phone");
        Check(s.Adb.Commands.Count(c => c.Contains("install ")) == 2, "resource retry skipped APK reinstall");
        Check(s.History.SequenceEqual(new[] { Stage.ResourceFailed, Stage.Done, Stage.Done }), "partial history to success");

        // A transfer can fail between the main and patch files. Reconnecting
        // should revalidate the installed APK and reuse the verified main OBB.
        var interrupted = new Scenario();
        interrupted.Adb.FailPushNumber = 2;
        var partial = interrupted.Enqueue(path);
        interrupted.Pump();
        Ui.Until(() => interrupted.History.Count > 0);
        Check(partial.State == Stage.ResourceFailed && interrupted.Adb.Files.Count == 1, "main survives patch disconnect");
        interrupted.Queue.Refresh(Array.Empty<Device>());
        interrupted.Adb.Transport = "8";
        interrupted.Queue.Refresh(new[] { new Device { Serial = "DEVICE1", State = "device", TransportId = "8" } });
        interrupted.Pump();
        Check(interrupted.Adb.Pushes == 2 && partial.NeedsConfirmation, "reconnection alone must not resume OBB");
        Check(interrupted.Queue.Resume(partial), "explicit OBB retry");
        interrupted.Complete();
        Check(interrupted.Adb.Pushes == 3 && interrupted.Adb.Files.Count == 2, "only patch retried");
        Check(partial.State == Stage.Done && interrupted.Adb.Commands.Count(c => c.Contains("install ")) == 1,
            "APK never reinstalled during patch retry");
    }

    static void TestConflictPrompt(string language, string expectedTitle, string warning, string user)
    {
        var original = CultureInfo.CurrentUICulture;
        try
        {
            CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(language);
            var s = new Scenario();
            s.Adb.Conflict = true;
            bool asked = false;
            s.Confirm = (title, text) =>
            {
                asked = title == expectedTitle && text.Contains(warning) && text.Contains(Package) &&
                    text.Contains(user) && text.Contains("DEVICE1") && text.Contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE");
                return false;
            };
            var job = s.Enqueue(Apk);
            s.Complete();
            Check(asked && job.State == Stage.Cancelled && s.Adb.Uninstalls == 0,
                language + " warning and cancellation must preserve app: " + job.Note);
        }
        finally { CultureInfo.CurrentUICulture = original; }
    }

    static void TestConflicts()
    {
        TestConflictPrompt("zh-CN", "卸载旧版并重装", "永久删除", "Android 用户 10");
        TestConflictPrompt("en-US", "Uninstall and reinstall", "permanently delete", "Android user 10");

        var s = new Scenario();
        s.Adb.Conflict = true;
        s.Confirm = (_, _) => { s.Adb.User = "11"; return true; };
        var job = s.Enqueue(Apk);
        s.Complete();
        Check(job.State == Stage.Failed && s.Adb.Uninstalls == 0, "Android user changed while awaiting confirmation");

        s = new Scenario();
        s.Adb.Conflict = true;
        s.Confirm = (_, _) => { s.Adb.Conflict = false; return true; };
        job = s.Enqueue(Apk);
        s.Complete();
        Check(job.State == Stage.Done && s.Adb.Uninstalls == 1 && s.Adb.Commands.Count(c => c.Contains("install --user")) == 3,
            "one conflict, one scoped removal and one successful retry: " + job.Note);
    }
}
