using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using ClickAPK.Adb;
using ClickAPK.Core;
using static ClickAPK.Localization;
using Drawing=System.Drawing;
using Forms=System.Windows.Forms;

namespace ClickAPK.Desktop;

public partial class MainWindow : Window
{
    readonly CancellationTokenSource lifetime = new();
    readonly Settings settings;
    readonly DeviceQueue queue = new();
    readonly TargetSelection selected = new();
    readonly List<BuildSnapshot> pending = new();
    readonly DispatcherTimer timer = new() { Interval=TimeSpan.FromSeconds(2) };
    readonly SemaphoreSlim prompts = new(1,1);
    readonly Forms.NotifyIcon tray;
    readonly InstallFlow flow;
    AdbClient adb;
    string adbPath = "", scanError = "";
    string Fault => scanError != "" ? scanError : adb == null
        ? T("没有找到 ADB，请在设置中选择 adb.exe","ADB not found. Select adb.exe in Settings.")
        : "";
    Task scanning;
    int loading;
    bool explicitExit;
    readonly Queue<(Task<BuildSnapshot[]> Capture,Device Target,bool Wait,string[] ExpectedHashes)> requests = new();
    bool HasWork => loading>0 || pending.Count>0 || queue.Active;
    bool readyScan;
    public MainWindow(string[] files, Settings settings)
    {
        this.settings = settings;
        InitializeComponent();
        var appIcon = LoadAppIcon();
        ApplyInterfaceLanguage();
        tray = new Forms.NotifyIcon { Icon=appIcon ?? Drawing.SystemIcons.Application, Text="ClickAPK" };
        tray.DoubleClick += (_,_) => RestoreWindow();
        flow = new InstallFlow(queue,Render,AskAsync,Record);
        timer.Tick += async (_,_) => { if (IsVisible || HasWork) await Scan(); };
        Loaded += ConfigureOnce;
        ContentRendered += UpdateStartup;
        Activated += (_,_) => QueueUpdatePrompt();
        async void ConfigureOnce(object sender,RoutedEventArgs e)
        {
            Loaded -= ConfigureOnce;
            TryConfigure(settings.AdbPath);
            timer.Start();
            Receive(files);
            await Scan();
        }
        Closing += ClosingWindow;
        Closed += (_,_) =>
        {
            timer.Stop();
            lifetime.Cancel();
            if (updatePhase != UpdatePhase.Installing && updatePhase != UpdatePhase.Downloading)
                CleanUpdate();
            tray.Visible=false;
            tray.Dispose();
            appIcon?.Dispose();
        };
    }

    Drawing.Icon LoadAppIcon()
    {
        // Use the native icon embedded in the EXE. Explorer uses the separate ICO file.
        Drawing.Icon icon = null;
        try
        {
            icon = Drawing.Icon.ExtractAssociatedIcon(typeof(MainWindow).Assembly.Location);
            if (icon != null)
            {
                var source = Imaging.CreateBitmapSourceFromHIcon(icon.Handle, Int32Rect.Empty,
                    BitmapSizeOptions.FromEmptyOptions());
                source.Freeze();
                Icon = AppMark.Source = source;
            }
        }
        catch (Exception e)
        {
            // A missing icon or failed WPF conversion must not prevent startup.
            System.Diagnostics.Trace.TraceWarning("ClickAPK icon unavailable: {0}", e.Message);
        }
        if (AppMark.Source == null) AppMark.Visibility = Visibility.Collapsed;
        return icon;
    }

    void ApplyInterfaceLanguage()
    {
        settings.SyncExplorerLanguage();
        Resources["SettingsTitle"] = T("设置","Settings");
        Resources["SettingsTip"] = T("配置语言、ADB 和文件关联","Language, ADB and file associations");
        Resources["HistoryTitle"] = T("安装历史","Install history");
        Resources["RefreshDevices"] = T("刷新设备","Refresh devices");
        Resources["WirelessTitle"] = T("无线连接与配对","Wireless debugging");
        Resources["UnpinDevice"] = T("取消固定设备","Unpin device");
        Resources["ChooseFiles"] = T("选择安装包","Choose files");
        Resources["DropTitle"] = T("拖放安装包到此处","Drop packages here");
        Resources["DropHelp"] = T("APK  ·  APKS  ·  XAPK     支持多选","APK  ·  APKS  ·  XAPK     Select multiple files");
        Resources["Cancel"] = T("取消","Cancel");
        Resources["ConfirmInstall"] = T("确认安装","Confirm install");
        Resources["ClearFinished"] = T("清除已完成","Clear finished");
        RenderUpdate();
        var version = typeof(MainWindow).Assembly.GetName().Version.ToString(3);
        VersionLabel.Text = (Program.Installed ? T("安装版","Installed") : T("便携版","Portable")) + "   ·   v" + version;
        // Refresh the controls in place. A language switch must never replace the queue
        // or clear a pending selection, the active ADB session or the pinned device.
        lastDevices = lastJobs = null;
        if (IsLoaded) Render();
        else StatusLine.Text = T("正在查找 ADB…","Looking for ADB…");
    }

    void RestoreWindow()
    {
        tray.Visible=false;
        Show();
        if (WindowState == WindowState.Minimized) WindowState=WindowState.Normal;
        Activate();
    }

    void ClosingWindow(object sender, CancelEventArgs e)
    {
        if (HasWork)
        {
            e.Cancel=true;
            WindowState=WindowState.Minimized;
            return;
        }
        if (explicitExit || queue.OnClose==CloseAction.Exit) return;
        e.Cancel=true;
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add(T("已固定","Pinned")+"  ·  "+queue.Pinned.DisplayName,null,(_,_)=>RestoreWindow());
        menu.Items.Add(T("取消固定","Unpin"),null,(_,_)=>{ RestoreWindow(); Unpin(null,null); });
        menu.Items.Add(T("退出","Quit"),null,(_,_)=>{ explicitExit=true; Close(); });
        tray.ContextMenuStrip?.Dispose();
        tray.ContextMenuStrip=menu;
        tray.Visible=true;
        Hide();
    }

    void TryConfigure(string custom)
    {
        readyScan=false;
        queue.Refresh(Array.Empty<Device>());
        try
        {
            adbPath=AdbClient.Resolve(custom);
            adb=string.IsNullOrEmpty(adbPath) ? null : new AdbClient(adbPath);
            scanError="";
        }
        catch(Exception e) { adb=null; scanError=e.Message; }
        Render();
    }

    Task Scan()
    {
        if (scanning!=null && !scanning.IsCompleted) return scanning;
        return scanning=RefreshAsync();
    }

    async Task RefreshAsync()
    {
        var client=adb;
        if (client==null) return;
        try
        {
            var devices=await client.ListAsync(lifetime.Token);
            if (adb!=client) return;
            queue.Refresh(devices);

            scanError="";
        }
        catch (Exception e)
        {
            if (adb!=client || lifetime.IsCancellationRequested) return;
            queue.Refresh(Array.Empty<Device>());
            scanError=e.Message;
        }
        selected.Refresh(queue);
        readyScan=true;
        Render();
    }

    async void RefreshClicked(object sender, RoutedEventArgs e) => await Scan();

    public async void Receive(string[] files, string[] expectedHashes=null)
    {
        RestoreWindow();
        if (files.Length==0) return;
        if (updatePrompt != null)
        {
            // A file delivered by another instance takes priority over the update.
            // This is an interruption, not the user's "Later" choice.
            promptRequested = true;
            updatePrompt.Close();
        }
        // Remember the state at receipt, not when parsing happens to finish.
        var expected=queue.AutoTarget;
        requests.Enqueue((Task.Run(()=>BuildSnapshot.Capture(files)),expected,selected.Manual || readyScan && expected==null,expectedHashes));
        if (++loading>1) return;
        while (requests.Count>0)
        {
            var req=requests.Dequeue();
            Render();
            try
            {
                await Scan();
                var target = req.Target ?? queue.AutoTarget;
                var builds=await req.Capture;
                if (req.ExpectedHashes!=null &&
                    !req.ExpectedHashes.SequenceEqual(builds.SelectMany(x=>x.Hashes)) &&
                    !await AskAsync(T("重新安装","Reinstall"),T("源文件已更改。是否安装本次读取的新版本？",
                        "The source files have changed. Install the newly loaded version?")))
                {
                    foreach(var build in builds) build.Dispose();
                    continue;
                }
                if (target!=null && !req.Wait && !selected.Manual && pending.Count==0 &&
                    DeviceQueue.SameSession(target,queue.AutoTarget) && Fault=="")
                    Dispatch(builds,new[]{target});
                else pending.AddRange(builds);
            }
            catch(Exception e) { Error(e.Message); }
            finally { loading--; Render(); }
        }
    }

    void Dispatch(IEnumerable<BuildSnapshot> builds,Device[] targets)
    {
        foreach(var snapshot in builds)
        {
            foreach(var target in targets) queue.Add(snapshot,target);
            snapshot.Dispose();
        }
        flow.Pump(adb,lifetime.Token);
    }

    Device[] Targets() => selected.Targets(queue);

    void AcceptPending(object sender,RoutedEventArgs e)
    {
        var targets=Targets();
        if (targets.Length==0 || adb==null) return;
        if(queue.Pinned!=null) queue.Pin(targets[0]);
        var incoming=pending.ToArray();
        pending.Clear();selected.Clear();
        Dispatch(incoming,targets);
    }

    void DiscardPending(object sender,RoutedEventArgs e)
    {
        foreach(var s in pending) s.Dispose();
        pending.Clear(); selected.Clear(); Render();
    }

    void Unpin(object sender,RoutedEventArgs e)
    {
        queue.Pin(null);
        selected.Clear();
        Render();
    }

    void ClearFinished(object sender,RoutedEventArgs e) { queue.ClearFinished(); Render(); }

    void Record(Job j)
    {
        var info=j.Build.Info;
        settings.History.Insert(0,new Entry { Time=DateTime.Now.ToString("yyyy-MM-dd HH:mm"),Title=j.Build.Title,
            Target=j.Device.ToString(),ResultStage=j.State.ToString(),Result=j.Status+(j.State==Stage.Done?"":" · "+j.Note.Split('\n')[0]),Version=info.VersionName+" ("+info.VersionCode+")",
            Sources=j.Build.Sources,Hashes=j.Build.Hashes });
        if(settings.History.Count>100) settings.History.RemoveRange(100,settings.History.Count-100);
        Save();
    }

    bool Save()
    {
        try { settings.Save(); return true; }
        catch (Exception e)
        {
            Error(T("未能保存设置或历史记录。","Could not save settings or history. ") + e.Message);
            return false;
        }
    }

    async Task<bool> AskAsync(string title,string text)
    {
        await prompts.WaitAsync();
        try
        {
            return await Dispatcher.InvokeAsync(() => {
                RestoreWindow();
                return MessageBox.Show(this,text,title,MessageBoxButton.YesNo,MessageBoxImage.Warning,
                    MessageBoxResult.No)==MessageBoxResult.Yes;
            });
        }
        finally { prompts.Release(); }
    }

    void Error(string message) => MessageBox.Show(this,message,"ClickAPK",MessageBoxButton.OK,MessageBoxImage.Warning);
    void DragFiles(object sender,DragEventArgs e) { e.Effects=e.Data.GetDataPresent(DataFormats.FileDrop)?DragDropEffects.Copy:DragDropEffects.None; e.Handled=true; }
    void ReceiveFiles(object sender,DragEventArgs e) { if(e.Data.GetData(DataFormats.FileDrop) is string[] paths) Receive(paths); }
    void KeyPressed(object sender,KeyEventArgs e)
    {
        if (e.Key==Key.O && Keyboard.Modifiers==ModifierKeys.Control) { e.Handled=true; OpenFiles(sender,e); }
        if (e.Key==Key.F5) { e.Handled=true; RefreshClicked(sender,e); }
    }

    void OpenFiles(object sender,RoutedEventArgs e)
    {
        var picker = new Microsoft.Win32.OpenFileDialog { Title=T("选择一个或多个安装包","Choose one or more packages"), Multiselect=true,
            Filter=T("Android 安装包","Android packages")+"|*.apk;*.apks;*.xapk" };
        if(picker.ShowDialog(this)==true) Receive(picker.FileNames);
    }
}
