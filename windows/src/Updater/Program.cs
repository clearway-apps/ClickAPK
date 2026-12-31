using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using static ClickAPK.Localization;
using static ClickAPK.Updater.Payload;

namespace ClickAPK.Updater;

static class Program
{
    static Process Start(string exe, string variable, string value)
    {
        var info = new ProcessStartInfo(exe) { UseShellExecute=false, WorkingDirectory=Path.GetDirectoryName(exe) };
        info.EnvironmentVariables[variable] = value;
        return Process.Start(info);
    }

    static void Launch(string exe, string nonce)
    {
        string signal = @"Local\ClickAPK.Update." + nonce + ".Started";
        using var ready = new EventWaitHandle(false, EventResetMode.ManualReset, signal, out bool first);
        Require(first);
        using var child = Start(exe, "CLICKAPK_UPDATE_READY", signal);
        var watch = Stopwatch.StartNew();
        while (!child.HasExited && watch.Elapsed < TimeSpan.FromSeconds(45))
            if (ready.WaitOne(200) && !child.HasExited) return;
        if (!child.HasExited)
        {
            child.CloseMainWindow();
            // Only the unresponsive new process launched above can hold the staged
            // EXE. Never kill an ADB server, Explorer or a pre-existing ClickAPK.
            if (!child.WaitForExit(5000)) { child.Kill(); child.WaitForExit(5000); }
        }
        throw new IOException(T("新版 ClickAPK 未能启动。", "The updated ClickAPK did not start."));
    }

    [STAThread]
    static int Main(string[] args)
    {
        bool handedOff = false;
        string original = null;
        string package = null;
        using var output = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush=true };
        try
        {
            Require(args.Length == 6);
            Localization.Apply(args[4], CultureInfo.CurrentUICulture);
            string version = args[2], nonce = Guid.ParseExact(args[5], "N").ToString("N");
            bool installed = args[3] == "installed";
            string mode = installed ? "Desktop" : "Portable";
            Require(installed || args[3] == "portable");
            string work = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ClickAPK", "Updates", mode, nonce);
            Require(string.Equals(Path.Combine(work, Helper), Assembly.GetExecutingAssembly().Location, StringComparison.OrdinalIgnoreCase));
            CheckPath(work);

            using var parent = Process.GetProcessById(int.Parse(args[0], CultureInfo.InvariantCulture));
            _ = parent.Handle;  // Keep the same process object through the READY / GO handoff.
            var exe = parent.MainModule.FileName;
            string folder = Path.GetDirectoryName(exe);
            CheckPath(folder);
            CheckPath(exe);
            Require(Path.GetFileName(exe) == Desktop && File.Exists(Path.Combine(folder, "ClickAPK.installed")) == installed);
            var current = AssemblyName.GetAssemblyName(exe);
            var target = Version.Parse(version);
            Require(current.Name == "ClickAPK" && target.ToString(3) == version &&
                target > Version.Parse(current.Version.ToString(3)));

            string suffix = installed ? "setup.exe" : "portable.zip";
            string file = Path.Combine(work, $"ClickAPK-{version}-windows-x64-{suffix}");
            CheckPath(file);
            // Keep the exact verified download locked until setup or extraction finishes.
            using var source = File.OpenRead(file);
            Require(string.Equals(Digest(source), args[1], StringComparison.OrdinalIgnoreCase));
            source.Position = 0;
            package = file;

            using var portable = installed ? null : new PortableUpdate(folder, source, version);
            if (installed) InstalledUpdate.Validate(folder);
            using var gate = new Mutex(false, @"Local\ClickAPK.Updating." + mode + ".v1", out bool first);
            Require(first);
            output.WriteLine("READY");
            using var input = new StreamReader(Console.OpenStandardInput(), Encoding.UTF8);
            if (input.ReadLine() != "GO") return 1;
            handedOff = true;
            if (!parent.WaitForExit(30000))
                throw new IOException(T("ClickAPK 仍在运行，请稍后重试。", "ClickAPK is still running. Try again later."));

            original = exe;
            if (installed) InstalledUpdate.Apply(folder, version, file, path => Launch(path, nonce));
            else portable.Apply(path => Launch(path, nonce));
            return 0;
        }
        catch (Exception error)
        {
            var message = T("更新失败，请检查文件占用、磁盘空间和目录权限。", "Update failed. Check for locked files, disk space and directory permissions.")
                + " " + error.Message;
            if (!handedOff)
            {
                try { output.WriteLine(message.Replace('\r',' ').Replace('\n',' ')); }
                catch (IOException) { }
            }
            else
            {
                // Never run a partially restored mixture of new and old DLLs.
                if (original != null && error is not PortableUpdate.RestoreError && File.Exists(original))
                {
                    try { Start(original, "CLICKAPK_UPDATE_FAILED", "1")?.Dispose(); }
                    catch (Exception restart) { message += "\n" + restart.Message; }
                }
                MessageBox.Show(message, "ClickAPK", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            return 1;
        }
        finally
        {
            // The running helper itself is reclaimed by the app's stale-directory cleanup.
            if (handedOff && package != null)
                try { File.Delete(package); } catch (Exception) { }
        }
    }
}
