using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using ClickAPK.Packages;
using Microsoft.Win32;

// This worker intentionally has no reference to the installer, desktop or ADB.
namespace ClickAPK.Inspect;

static class Program
{
    static string Field(string s) => new string((s ?? "").Take(400).Select(c => char.IsControl(c) ? ' ' : c).ToArray());
    static void ApplyExplorerLanguage()
    {
#if !NETFRAMEWORK
        if (!OperatingSystem.IsWindows()) return;
#endif
        if (!File.Exists(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ClickAPK.installed"))) return;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\ClickAPK");
            Localization.Apply(key?.GetValue("Language") as string, CultureInfo.CurrentUICulture);
        }
        catch (Exception e) when (e is UnauthorizedAccessException || e is System.Security.SecurityException || e is IOException)
        {
            // Explorer falls back to the user's system language when this key is inaccessible.
        }
    }

    static int Main(string[] args)
    {
        if (args.Length != 2 || args[0] != "--shell" || !Path.IsPathRooted(args[1])) return 2;
        try
        {
            ApplyExplorerLanguage();
            var info = PackageReader.Read(args[1]);
            using var output = new StreamWriter(Console.OpenStandardOutput(),new UTF8Encoding(false)) { NewLine = "\n" };
            output.WriteLine(Field(info.Label));
            output.WriteLine(Field(info.PackageName));
            output.WriteLine(Field(info.VersionName));
            output.WriteLine(info.VersionCode);
            output.WriteLine(info.MinSdk > 0 ? info.MinSdk.ToString() : "");
            output.WriteLine(info.TargetSdk > 0 ? info.TargetSdk.ToString() : "");
            output.WriteLine(info.Icon != null && info.Icon.Length < 2500000 ? Convert.ToBase64String(info.Icon) : "");
            return 0;
        }
        catch (Exception) { return 1; }
    }
}
