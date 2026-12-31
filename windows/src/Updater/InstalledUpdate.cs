using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using static ClickAPK.Localization;
using static ClickAPK.Updater.Payload;

namespace ClickAPK.Updater;

internal static class InstalledUpdate
{
    const string Arp = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAPK";
    const string Marker = "ClickAPK.installed";
    const string Shell = "ClickAPK.Shell.dll";

    [DllImport("shell32.dll")]
    static extern void SHChangeNotify(int change, int flags, IntPtr item1, IntPtr item2);

    static bool Same(string left, string right) => string.Equals(left, right, StringComparison.OrdinalIgnoreCase);

    static string Registered(string name)
    {
        using var key = Registry.CurrentUser.OpenSubKey(Arp);
        return key?.GetValue(name) as string;
    }

    public static string Validate(string folder)
    {
        Require(folder != null && Regex.IsMatch(Path.GetFileName(folder), @"\Aapp-[0-9]+\z"));
        string root = Path.GetDirectoryName(folder), uninstaller = Path.Combine(root, "Uninstall.exe");
        Require(Same(root, Registered("InstallRoot")) && Same(folder, Registered("InstallLocation"))
            && Same("\"" + uninstaller + "\"", Registered("UninstallString")));
        CheckPath(root);
        CheckPath(folder);
        CheckPath(uninstaller);
        CheckPath(Path.Combine(folder, Marker));
        Require(File.ReadAllText(Path.Combine(folder, Marker)) == "ClickAPK.Installer.v1" && File.Exists(uninstaller));
        return root;
    }

    public static void Apply(string folder, string version, string installer, Action<string> launch)
    {
        var root = Validate(folder);
        var undo = new Stack<Action>();
        SnapshotRegistration(undo);
        SnapshotFile(undo, Path.Combine(root, "Uninstall.exe"));
        SnapshotFile(undo, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "ClickAPK.lnk"));

        // Setup stages into a fresh app-* directory. It must not retire the previous build.
        using var setup = Process.Start(new ProcessStartInfo(installer, "/S /CLICKAPKUPDATE")
            { UseShellExecute=false, WorkingDirectory=Path.GetDirectoryName(installer) });
        setup.WaitForExit();
        if (setup.ExitCode is 2 or 3 or 4 or 6 or 7)
            throw new IOException(T("安装器未能开始升级。", "Setup could not start the upgrade.") + $" ({setup.ExitCode})");
        string updated = null;
        try
        {
            if (setup.ExitCode != 0)
                throw new IOException(T("安装器返回错误。", "Setup failed.") + $" ({setup.ExitCode})");
            string candidate = Registered("InstallLocation");
            Require(Same(Validate(candidate), root) && !Same(candidate, folder) && Registered("DisplayVersion") == version);
            updated = candidate;
            Require(File.Exists(Path.Combine(candidate, Shell)));
            Read(candidate, version);
            launch(Path.Combine(candidate, Desktop));
        }
        catch
        {
            var failures = new List<Exception>();
            foreach (var restore in undo)
            {
                try { restore(); }
                catch (Exception e) { failures.Add(e); }
            }
            SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
            if (failures.Count > 0)
                throw new AggregateException(T("未能完全恢复原安装。原版本保留在 ", "Could not restore the entire installation. Old version at ") + folder, failures);
            if (updated != null) Retire(updated);
            throw;
        }
        Retire(folder);
    }

    static void Retire(string folder)
    {
        try
        {
            // Explorer may still hold the extension. Keep the marker for NSIS
            // cleanup on a future installation instead of restarting Explorer.
            var files = Read(folder);
            string shell = Path.Combine(folder, Shell);
            CheckPath(shell);
            File.Delete(shell);
            var directories = new HashSet<string>();
            foreach (string name in files.Keys)
            {
                string path = Path.Combine(folder, name);
                File.Delete(path);
                string dir = Path.GetDirectoryName(path);
                if (dir != folder) directories.Add(dir);
            }
            foreach (string dir in directories)
                if (Directory.Exists(dir)) Directory.Delete(dir);
            File.Delete(Path.Combine(folder, Marker));
            Directory.Delete(folder);
        }
        catch (Exception) { /* Best-effort cleanup never undoes a successful launch. */ }
    }

    static void SnapshotFile(Stack<Action> undo, string path)
    {
        CheckPath(path);
        byte[] original = File.Exists(path) ? File.ReadAllBytes(path) : null;
        undo.Push(() =>
        {
            CheckPath(path);
            if (original == null) File.Delete(path);
            else File.WriteAllBytes(path, original);
        });
    }

    // Snapshot only the values written by ClickAPK.nsi, never whole shared
    // registry trees, extension defaults, or another provider's settings.
    static void SnapshotRegistration(Stack<Action> undo)
    {
        void Save(string path, params string[] names)
        {
            using var key = Registry.CurrentUser.OpenSubKey(path);
            foreach (string name in names)
            {
                object data = key?.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
                if (data == null)
                {
                    undo.Push(() =>
                    {
                        using var target = Registry.CurrentUser.OpenSubKey(path, true);
                        target?.DeleteValue(name, false);
                    });
                }
                else
                {
                    var kind = key.GetValueKind(name);
                    undo.Push(() =>
                    {
                        using var target = Registry.CurrentUser.CreateSubKey(path);
                        target.SetValue(name, data, kind);
                    });
                }
            }
        }
        const string cls = @"Software\Classes\", caps = @"Software\ClickAPK\Capabilities";
        const string thumb = "{E357FCCD-A995-4576-B01F-234630154E96}", preview = "{8895B1C6-B41F-4C1C-A562-0D564250836F}";
        const string previewId = "{44D590DA-8690-4662-90F1-7233B09A3B92}";
        Save(Arp, "DisplayName","DisplayVersion","InstallRoot","InstallLocation","DisplayIcon",
            "UninstallString","QuietUninstallString","NoModify","NoRepair");
        foreach (string id in new[]{"{C6CD92F4-AC12-4F3F-A760-F400DAC23ED6}","{856B9881-F122-4B75-9FA2-BC0E272C0CB2}",
                     previewId,"{9E9B163B-93AC-4A81-8CF2-77ABA0BBA581}"})
        {
            Save(cls + @"CLSID\" + id, "");
            Save(cls + @"CLSID\" + id + @"\InprocServer32", "", "ThreadingModel");
        }
        Save(cls + @"CLSID\" + previewId, "AppID");
        Save(@"Software\Microsoft\Windows\CurrentVersion\PreviewHandlers", previewId);
        Save(@"Software\RegisteredApplications", "ClickAPK");
        Save(caps, "ApplicationName","ApplicationDescription","ApplicationIcon");
        const string app = cls + @"Applications\ClickAPK.exe";
        Save(app, "FriendlyAppName");
        Save(app + @"\shell\open\command", "");
        Save(app + @"\DefaultIcon", "");
        foreach (string handler in new[]{"IconHandler",thumb,preview}) Save(app + @"\shellex\" + handler, "");
        foreach (string ext in new[]{".apk",".apks",".xapk"})
        {
            var prog = cls + "ClickAPK" + ext;
            Save(caps + @"\FileAssociations", ext);
            Save(cls + ext + @"\OpenWithProgids", "ClickAPK" + ext);
            Save(app + @"\SupportedTypes", ext);
            Save(prog, "");
            Save(prog + @"\shell\open\command", "");
            Save(prog + @"\DefaultIcon", "");
            Save(prog + @"\shellex\IconHandler", "");
            foreach (string handler in new[]{thumb,preview})
            {
                Save(prog + @"\shellex\" + handler, "");
                Save(cls + @"SystemFileAssociations\" + ext + @"\shellex\" + handler, "");
            }
        }
        foreach (string prefix in new[]{"ClickAPK.apk",".apk",@"SystemFileAssociations\.apk"})
            Save(cls + prefix + @"\shellex\{00021500-0000-0000-C000-000000000046}", "");
    }
}
