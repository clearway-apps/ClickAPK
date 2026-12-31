using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.Serialization;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using static ClickAPK.Localization;

namespace ClickAPK.Desktop;

public partial class MainWindow
{
    enum UpdatePhase { Idle, Checking, Current, Downloading, Ready, Preparing, Installing, Failed, Restored }
    const string Helper = "ClickAPK.Updater.exe";
    static readonly Version Current = typeof(MainWindow).Assembly.GetName().Version;
    static readonly string Cache = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "ClickAPK", "Updates", Program.Installed ? "Desktop" : "Portable");

    AppUpdate update;
    UpdatePhase updatePhase;
    CancellationTokenSource updateRequest;
    string workspace, digest, updateFailure;
    FileStream readyPackage;
    Window updatePrompt;
    int deviceActions;
    bool promptRequested, promptQueued;

    void UpdateStartup(object sender, EventArgs e)
    {
        ContentRendered -= UpdateStartup;
        Program.SignalReady(); // A process that fails before rendering must not retire the old build.
        _ = Task.Run(() => AppUpdate.RemoveExpired(Cache));
        if (Program.Restored) SetPhase(UpdatePhase.Restored);
        else _ = CheckForUpdatesAsync(false);
    }

    async Task CheckForUpdatesAsync(bool manual)
    {
        if (updateRequest != null || lifetime.IsCancellationRequested) return;
        using var request = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        using var client = AppUpdate.CreateClient();
        var ct = request.Token;
        updateRequest = request;
        try
        {
            SetPhase(UpdatePhase.Checking);
            if (!manual) UpdateBar.Visibility = Visibility.Collapsed;
            update = await AppUpdate.CheckAsync(client, Current, Program.Installed, ct);
            ct.ThrowIfCancellationRequested();
            if (update == null)
            {
                SetPhase(manual ? UpdatePhase.Current : UpdatePhase.Idle);
                return;
            }
            workspace = Path.Combine(Cache, Guid.NewGuid().ToString("N"));
            UpdateProgress.Value = 0;
            SetPhase(UpdatePhase.Downloading);
            var progress = new Progress<int>(value => { if (updateRequest == request) UpdateProgress.Value = value; });
            digest = await Task.Run(() => update.DownloadAsync(client, workspace, progress, ct), ct);
            ct.ThrowIfCancellationRequested();
            // Other sessions can clean old caches. Keep the pending package locked
            // for reading until the helper takes its own lock or we discard it.
            readyPackage = File.OpenRead(Path.Combine(workspace, update.Filename));
            SetPhase(UpdatePhase.Ready);
            promptRequested = true;
            QueueUpdatePrompt();
        }
        catch (Exception e)
        {
            if (ct.IsCancellationRequested) SetPhase(UpdatePhase.Idle);
            else
            {
                bool silent = !manual && updatePhase == UpdatePhase.Checking;
                updateFailure = e switch
                {
                    InvalidDataException or SerializationException => T("发布信息或 SHA-256 校验失败，已停止更新。",
                        "Release metadata or SHA-256 verification failed. Update stopped."),
                    OperationCanceledException => T("请求超时，请稍后重试。", "The request timed out. Please try again."),
                    _ => e.Message
                };
                SetPhase(UpdatePhase.Failed);
                if (silent) UpdateBar.Visibility = Visibility.Collapsed;
            }
            CleanUpdate();
        }
        finally { updateRequest = null; }
    }

    void CheckUpdates(object sender, RoutedEventArgs e)
    {
        if (updatePhase == UpdatePhase.Ready)
        {
            promptRequested = true;
            SetPhase(UpdatePhase.Ready);
            QueueUpdatePrompt();
        }
        else _ = CheckForUpdatesAsync(true);
    }

    void UpdateClicked(object sender, RoutedEventArgs e)
    {
        if (updatePhase == UpdatePhase.Downloading) updateRequest?.Cancel();
        else CheckUpdates(sender, e);
    }

    void DismissUpdate(object sender, RoutedEventArgs e)
    {
        promptRequested = false;
        UpdateBar.Visibility = Visibility.Collapsed;
    }

    void SetPhase(UpdatePhase phase)
    {
        updatePhase = phase;
        RenderUpdate();
        UpdateBar.Visibility = phase == UpdatePhase.Idle ? Visibility.Collapsed : Visibility.Visible;
    }

    void RenderUpdate()
    {
        var ready = updatePhase == UpdatePhase.Ready;
        var downloading = updatePhase == UpdatePhase.Downloading;
        var installing = updatePhase is UpdatePhase.Preparing or UpdatePhase.Installing;
        var retry = updatePhase is UpdatePhase.Failed or UpdatePhase.Restored;
        CheckButton.IsEnabled = !installing && !downloading && updatePhase != UpdatePhase.Checking;
        Resources["CheckUpdatesTitle"] = ready ? T("更新已就绪","Update ready") : T("检查更新","Check for updates");
        Resources["CheckUpdatesTip"] = updatePhase == UpdatePhase.Failed ? T("上次检查或下载失败。点击重试。","The last check or download failed. Click to retry. ") + updateFailure :
            ready ? T("查看已下载的更新","Review the downloaded update") :
            T("检查 ClickAPK 是否有新版本","Check for a newer ClickAPK version");
        UpdateAction.Visibility = ready || retry || downloading ? Visibility.Visible : Visibility.Collapsed;
        UpdateAction.Content = downloading ? T("取消下载","Cancel download") :
            retry ? T("重试","Retry") : T("查看更新","Review update");
        UpdateDismiss.Visibility = ready || retry || updatePhase == UpdatePhase.Current ? Visibility.Visible : Visibility.Collapsed;
        UpdateDismiss.Content = ready ? T("稍后","Later") : T("关闭","Close");
        UpdateProgress.Visibility = downloading ? Visibility.Visible : Visibility.Collapsed;
        UpdateMessage.Text = updatePhase switch
        {
            UpdatePhase.Checking => T("正在检查 ClickAPK 更新…","Checking for ClickAPK updates…"),
            UpdatePhase.Current => T("ClickAPK 已是最新版本。","ClickAPK is up to date."),
            UpdatePhase.Downloading => T($"正在下载并校验 ClickAPK v{update.Version}…",$"Downloading and verifying ClickAPK v{update.Version}…"),
            UpdatePhase.Ready => T($"ClickAPK v{update.Version} 已通过校验。任务完成后即可更新。",
                $"ClickAPK v{update.Version} is verified. Update when all tasks are finished."),
            UpdatePhase.Preparing or UpdatePhase.Installing => T("正在准备更新…","Preparing the update…"),
            UpdatePhase.Restored => T("上次更新未完成，已恢复旧版。","The previous update failed. The old version has been restored."),
            UpdatePhase.Failed => T("更新失败。","Update failed. ") + updateFailure,
            _ => ""
        };
        UpdateMessage.ToolTip = UpdateMessage.Text;
    }

    // Check focus when *offering* the update. WPF can restore focus to the owner
    // asynchronously after ShowDialog returns, even when Run was explicitly clicked.
    bool CanUpdate => IsVisible && WindowState != WindowState.Minimized &&
        !ComponentDispatcher.IsThreadModal && !HasWork && deviceActions == 0 && prompts.CurrentCount == 1 &&
        !lifetime.IsCancellationRequested;

    void QueueUpdatePrompt()
    {
        if (!promptRequested || promptQueued || updatePhase != UpdatePhase.Ready) return;
        promptQueued = true;
        Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() =>
        {
            promptQueued = false;
            if (!promptRequested || !IsActive || !CanUpdate || updatePhase != UpdatePhase.Ready) return;
            promptRequested = false;
            var body = new StackPanel();
            var dialog = Dialog(T("ClickAPK 更新","ClickAPK update"), body, 430);
            body.Children.Add(Label(T("ClickAPK 更新已就绪","ClickAPK update ready"),18,"#183C48",true));
            body.Children.Add(Paragraph($"v{Current.ToString(3)}   →   v{update.Version}     ·     {update.Size/1048576d:0.0} MB     ·     {update.Published.LocalDateTime:yyyy-MM-dd}"));
            body.Children.Add(Paragraph(T("更新包已通过 SHA-256 校验。运行更新后，ClickAPK 将退出并自动重启。",
                "The download passed SHA-256 verification. ClickAPK will close and restart after updating.")));
            var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            var later = ActionButton(T("稍后","Later"), dialog.Close);
            later.Margin = new Thickness(0,0,10,0);
            actions.Children.Add(later);
            actions.Children.Add(ActionButton(T("运行更新","Run update"), () => dialog.DialogResult = true, true));
            body.Children.Add(actions);
            updatePrompt = dialog;
            var confirmed = dialog.ShowDialog() == true;
            updatePrompt = null;
            if (confirmed && !lifetime.IsCancellationRequested) _ = RunUpdateAsync();
            else if (!promptRequested && !confirmed) UpdateBar.Visibility = Visibility.Collapsed;
        }));
    }

    async Task RunUpdateAsync()
    {
        SetPhase(UpdatePhase.Preparing);
        timer.Stop();
        try
        {
            if (scanning != null) await scanning;
            lifetime.Token.ThrowIfCancellationRequested();
            var path = Path.Combine(workspace, Helper);
            File.Copy(Path.Combine(Program.Folder, Helper), path);
            var mode = Program.Installed ? "installed" : "portable";
            var nonce = Path.GetFileName(workspace);
            using var self = Process.GetCurrentProcess();
            using var helper = Process.Start(new ProcessStartInfo(path)
            {
                WorkingDirectory = workspace, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardInput = true, RedirectStandardOutput = true, StandardOutputEncoding = Encoding.UTF8,
                Arguments = $"{self.Id} {digest} {update.Version} {mode} {T("zh-Hans","en")} {nonce}"
            });
            using var output = helper.StandardOutput;
            using var input = helper.StandardInput;
            var ready = output.ReadLineAsync();
            if (await Task.WhenAny(ready, Task.Delay(TimeSpan.FromSeconds(60), lifetime.Token)) != ready)
                throw new TimeoutException(T("更新器启动超时。","The updater timed out."));
            var reply = await ready;
            if (reply != "READY") throw new IOException(reply ?? T("更新器未能启动。","The updater could not start."));

            // IPC, a new drop or a dialog could have arrived after the user clicked.
            // Closing stdin without GO tells the helper to leave the app untouched.
            if (!CanUpdate)
            {
                // The helper owns a private copy of its executable. It will exit
                // on EOF without modifying the program or the downloaded asset.
                input.Close();
                await Task.Run(() => helper.WaitForExit(3000));
                lifetime.Token.ThrowIfCancellationRequested();
                File.Delete(path);
                timer.Start();
                SetPhase(UpdatePhase.Ready);
                promptRequested = true;
                QueueUpdatePrompt();
                return;
            }
            input.WriteLine("GO");
            input.Flush();
            SetPhase(UpdatePhase.Installing);
            readyPackage.Dispose();
            explicitExit = true;
            Close();
        }
        catch (Exception e)
        {
            CleanUpdate();
            if (lifetime.IsCancellationRequested) return;
            timer.Start();
            updateFailure = e.Message;
            SetPhase(UpdatePhase.Failed);
        }
    }

    void CleanUpdate()
    {
        if (workspace == null) return;
        readyPackage?.Dispose();
        readyPackage = null;
        try
        {
            File.Delete(Path.Combine(workspace, update.Filename));
            File.Delete(Path.Combine(workspace, Helper));
            Directory.Delete(workspace);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        workspace = null;
    }
}
