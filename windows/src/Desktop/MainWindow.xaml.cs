using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using ClickAPK.Adb;
using ClickAPK.Core;
using Forms=System.Windows.Forms;

namespace ClickAPK.Desktop;

public partial class MainWindow : Window
{
    readonly CancellationTokenSource lifetime = new();
    readonly Settings settings = Settings.Load();
    readonly DeviceQueue queue = new();
    readonly TargetSelection selected = new();
    readonly List<BuildSnapshot> pending = new();
    readonly DispatcherTimer timer = new() { Interval=TimeSpan.FromSeconds(2) };
    readonly SemaphoreSlim prompts = new(1,1);
    readonly Forms.NotifyIcon tray;
    readonly InstallFlow flow;
    AdbClient adb;
    string adbPath = "", fault = "";
    Task scanning;
    int loading;
    bool explicitExit;
    readonly Queue<(Task<BuildSnapshot[]> Capture,Device Target,bool Wait,string[] ExpectedHashes)> requests = new();
    bool HasWork => loading>0 || pending.Count>0 || queue.Active;
    bool readyScan;
    public MainWindow(string[] files)
    {
        InitializeComponent();
        string ico = Path.Combine(Program.Folder,"ClickAPK.ico");
        Icon = AppMark.Source = new BitmapImage(new Uri(ico));
        VersionLabel.Text = (Program.Installed?"安装版":"便携版") + "   ·   v1.0.0";
        tray = new Forms.NotifyIcon { Icon=new System.Drawing.Icon(ico), Text="ClickAPK" };
        tray.DoubleClick += (_,_) => RestoreWindow();
        flow = new InstallFlow(queue,Render,AskAsync,Record);
        timer.Tick += async (_,_) => { if (IsVisible || HasWork) await Scan(); };
        Loaded += ConfigureOnce;
        async void ConfigureOnce(object sender,RoutedEventArgs e)
        {
            Loaded -= ConfigureOnce;
            TryConfigure(settings.AdbPath);
            timer.Start();
            Receive(files);
            await Scan();
        }
        Closing += ClosingWindow;
        Closed += (_,_) => {timer.Stop(); lifetime.Cancel(); tray.Visible=false; tray.Dispose();};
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
        menu.Items.Add("已固定  ·  "+queue.Pinned.DisplayName,null,(_,_)=>RestoreWindow());
        menu.Items.Add("取消固定",null,(_,_)=>{ RestoreWindow(); Unpin(null,null); });
        menu.Items.Add("退出",null,(_,_)=>{ explicitExit=true; Close(); });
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
            fault=adb==null ? "没有找到 ADB，请在设置中选择 adb.exe" : "";
        }
        catch(Exception e) { adb=null; fault=e.Message; }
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

            fault="";
        }
        catch (Exception e)
        {
            if (adb!=client || lifetime.IsCancellationRequested) return;
            queue.Refresh(Array.Empty<Device>());
            fault=e.Message;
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
                    !await AskAsync("重新安装","源文件已更改。是否安装本次读取的新版本？"))
                {
                    foreach(var build in builds) build.Dispose();
                    continue;
                }
                if (target!=null && !req.Wait && !selected.Manual && pending.Count==0 &&
                    DeviceQueue.SameSession(target,queue.AutoTarget) && fault=="")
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
            Target=j.Device.ToString(),Result=j.Status+(j.State==Stage.Done?"":" · "+j.Note.Split('\n')[0]),Version=info.VersionName+" ("+info.VersionCode+")",
            Sources=j.Build.Sources,Hashes=j.Build.Hashes });
        if(settings.History.Count>100) settings.History.RemoveRange(100,settings.History.Count-100);
        Save();
    }

    void Save()
    {
        try { settings.Save(); }
        catch (Exception e) { Error("未能保存设置或历史记录。"+e.Message); }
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
        var picker = new Microsoft.Win32.OpenFileDialog { Title="选择一个或多个安装包", Multiselect=true,
            Filter="Android 安装包|*.apk;*.apks;*.xapk" };
        if(picker.ShowDialog(this)==true) Receive(picker.FileNames);
    }
}
