using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using static ClickAPK.Localization;

namespace ClickAPK.Desktop;

static class Program
{
    public static string Folder => AppDomain.CurrentDomain.BaseDirectory;
    public static bool Installed => File.Exists(Path.Combine(Folder,"ClickAPK.installed"));
    private static readonly string Mode = Installed ? "Desktop" : "Portable";
    private static readonly SecurityIdentifier User = WindowsIdentity.GetCurrent().User;
    private static readonly string Channel = $"ClickAPK.{Mode}.v1.{Process.GetCurrentProcess().SessionId}.{User.Value}";
    internal static bool Restored { get; private set; }
    static string readyEvent;

    internal static void SignalReady()
    {
        if (readyEvent == null) return;
        using var started = EventWaitHandle.OpenExisting(readyEvent);
        started.Set();
        readyEvent = null;
    }

    [STAThread]
    public static int Main(string[] args)
    {
        try
        {
            var settings = Settings.Load();
            settings.ApplyLanguage();
            var signal = Environment.GetEnvironmentVariable("CLICKAPK_UPDATE_READY");
            Restored = Environment.GetEnvironmentVariable("CLICKAPK_UPDATE_FAILED") == "1";
            Environment.SetEnvironmentVariable("CLICKAPK_UPDATE_READY", null);
            Environment.SetEnvironmentVariable("CLICKAPK_UPDATE_FAILED", null);
            if (signal != null && System.Text.RegularExpressions.Regex.IsMatch(signal,
                    @"\ALocal\\ClickAPK\.Update\.[0-9a-f]{32}\.Started\z")) readyEvent = signal;
            if (!Restored && readyEvent == null &&
                Mutex.TryOpenExisting(@"Local\ClickAPK.Updating." + Mode + ".v1", out var updating))
            {
                updating.Dispose();
                MessageBox.Show(T("正在更新 ClickAPK，请稍后重新打开安装包。",
                    "ClickAPK is updating. Please reopen the package after the update."), "ClickAPK");
                return 1;
            }
            string[] files = args.Select(Path.GetFullPath).ToArray();
            using var instance = new Mutex(true,@"Local\ClickAPK."+Mode+".v1",out bool first);
            if (!first)
            {
                using var pipe = new NamedPipeClientStream(".", Channel, PipeDirection.Out,
                    PipeOptions.None,TokenImpersonationLevel.Identification);
                pipe.Connect(5000);
                using var writer = new BinaryWriter(pipe,Encoding.UTF8);
                var data = Encoding.UTF8.GetBytes(string.Join("\0",files));
                writer.Write(data.Length);
                writer.Write(data);
                return 0;
            }
            var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
            var window = new MainWindow(files, settings);
            // The first launch enqueues its own arguments before consuming IPC.
            void StartListener(object sender, RoutedEventArgs e)
            {
                window.Loaded -= StartListener;
                _ = Task.Run(() => Listen(window));
            }
            window.Loaded += StartListener;
            return app.Run(window);
        }
        catch (Exception e)
        {
            MessageBox.Show(T("无法启动或转交文件，请重新打开 ClickAPK。",
                "Could not start ClickAPK or pass files to it. Please reopen the app.") + "\n" + e.Message,
                "ClickAPK",MessageBoxButton.OK,MessageBoxImage.Error);
            return 1;
        }
    }

    static async Task Listen(MainWindow window)
    {
        var security = new PipeSecurity();
        security.SetAccessRuleProtection(true,false);
        security.AddAccessRule(new PipeAccessRule(User,PipeAccessRights.FullControl,AccessControlType.Allow));
        while (!window.Dispatcher.HasShutdownStarted)
        {
            try
            {
                using var pipe = new NamedPipeServerStream(Channel, PipeDirection.In, 1, PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous, 65536, 4096, security);
                await pipe.WaitForConnectionAsync().ConfigureAwait(false);
                using var timeout = new CancellationTokenSource(5000);
                using var reg = timeout.Token.Register(pipe.Dispose);
                using var reader = new BinaryReader(pipe,Encoding.UTF8);
                var size = reader.ReadInt32();
                if (size < 0 || size > 512*1024) continue;
                var payload = reader.ReadBytes(size);
                if (payload.Length != size) continue;
                string[] files = Encoding.UTF8.GetString(payload).Split(new[]{'\0'},StringSplitOptions.RemoveEmptyEntries);
                if (!files.All(Path.IsPathRooted)) continue;
                _ = window.Dispatcher.BeginInvoke(new Action(() => window.Receive(files)));
            }
            catch (Exception e) when (e is IOException || e is ObjectDisposedException || e is UnauthorizedAccessException)
            {
                await Task.Delay(100).ConfigureAwait(false);
            }
        }
    }
}
