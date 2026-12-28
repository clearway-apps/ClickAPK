using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using ClickAPK.Adb;
using ClickAPK.Core;

namespace ClickAPK.Desktop;

public partial class MainWindow
{
    Window Dialog(string title, FrameworkElement body, int width=490, int height=0)
    {
        var window = new Window
        {
            Owner=this, Title=title, ShowInTaskbar=false, Icon=Icon, Width=width,
            WindowStartupLocation=WindowStartupLocation.CenterOwner, Background=Paint("#F5F8FA"),
            ResizeMode=ResizeMode.NoResize, FontFamily=FontFamily, FontSize=14,
            Content=body, Resources=Resources
        };
        body.Margin=new Thickness(21);
        if (height==0) window.SizeToContent=SizeToContent.Height;
        else window.Height=height;
        window.PreviewKeyDown+=(_,e)=>{ if(e.Key==Key.Escape) window.Close(); };
        return window;
    }
    static TextBox Input(string hint,string value="")
    {
        return new TextBox { Padding=new Thickness(10,7,10,7),Text=value??"",ToolTip=hint,BorderBrush=Paint("#C7D6DD"),
            Margin=new Thickness(0,6,0,12), VerticalContentAlignment=VerticalAlignment.Center };
    }
    static TextBlock Paragraph(string text)
    {
        var p=Label(text,13,"#566E7D");
        p.LineHeight=21; p.TextWrapping=TextWrapping.Wrap;
        p.Margin=new Thickness(0,5,0,12);
        return p;
    }

    void ShowHistory(object sender,RoutedEventArgs e)
    {
        var root=new DockPanel();
        var history=Dialog("安装历史",root,672,535);
        var items=new StackPanel();
        var clear=ActionButton("清空历史记录",()=>{
            if (MessageBox.Show(history,"确定要清空本机的安装历史吗？原始安装包将保留。","清空历史",
                MessageBoxButton.YesNo, MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes) return;
            settings.History.Clear();Save();items.Children.Clear();
        });
        clear.HorizontalAlignment=HorizontalAlignment.Right;clear.Margin=new Thickness(0,8,0,0);
        DockItem(root,clear,Dock.Bottom);
        root.Children.Add(new ScrollViewer { Content=items, VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled });
        if (settings.History.Count==0) items.Children.Add(Paragraph("还没有安装记录。最近 100 条记录会保存在本机。"));
        foreach (var entry in settings.History.ToArray())
        {
            if (entry?.Sources==null||entry.Sources.Length==0) continue;
            var row=new DockPanel();
            var again=ActionButton("重新安装",()=> {
                try
                {
                    if (!entry.Sources.All(File.Exists)) {Error("原始安装包已移动或删除，请重新选择文件。");return;}
                    if(!history.IsVisible) return;
                    history.Close();
                    Receive(entry.Sources,entry.Hashes ?? Array.Empty<string>());
                }
                catch (Exception ex) {Error(ex.Message);}
            });
            DockItem(row,again,Dock.Right);
            var text=new StackPanel { Margin=new Thickness(0,0,10,0) };
            text.Children.Add(Label(entry.Title+"   "+entry.Version,15,"#213D48",true));
            text.Children.Add(InfoLine(entry.Time+"   ·   "+entry.Target+"   ·   "+entry.Result));
            text.Children.Add(InfoLine(entry.Sources[0]));
            row.Children.Add(text);
            items.Children.Add(Card(row));
        }
        history.ShowDialog();
    }

    void Wireless(object sender, RoutedEventArgs e)
    {
        if(adb==null) {OpenSettings(sender,e);return;}
        var panel=new StackPanel();
        var dialog=Dialog("无线连接与配对",panel);
        panel.Children.Add(Label("无线连接",17,"#163643",true));
        panel.Children.Add(Paragraph("手机和电脑需在同一网络。已配对的设备可直接输入无线调试页面上的 IP 地址和端口。"));
        var address=Input("例如 192.168.1.88:37261");
        panel.Children.Add(Label("连接地址（IP:端口）"));
        panel.Children.Add(address);
        var connect=ActionButton("连接设备",()=>{},true);
        panel.Children.Add(connect);
        panel.Children.Add(new Separator{ Margin=new Thickness(0,20,0,16) });
        panel.Children.Add(Label("首次配对",16,"#163643",true));
        panel.Children.Add(Paragraph("在 Android 11 或更高版本上选择「使用配对码配对设备」。配对端口通常与连接端口不同。"));
        var fields=new Grid();
        fields.ColumnDefinitions.Add(new ColumnDefinition());
        fields.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(145)});
        var endpoint=Input("配对 IP:端口");endpoint.Margin=new Thickness(0,6,12,12);
        var pwd=new PasswordBox { MaxLength=6,Padding=new Thickness(10,7,10,7),Margin=new Thickness(0,6,0,12),
            ToolTip="手机上显示的六位数字",BorderBrush=Paint("#C7D6DD") };
        var left=new StackPanel();left.Children.Add(Label("配对地址（IP:端口）"));left.Children.Add(endpoint);
        var right=new StackPanel();right.Children.Add(Label("六位配对码"));right.Children.Add(pwd);
        Grid.SetColumn(right,1);fields.Children.Add(left);fields.Children.Add(right);panel.Children.Add(fields);
        var pair=ActionButton("配对设备",()=>{});
        var status=Paragraph("");
        panel.Children.Add(pair); panel.Children.Add(status);
        async void Run(bool pairing)
        {
            pair.IsEnabled=connect.IsEnabled=false;
            status.Text=pairing?"正在配对…":"正在连接…";
            try
            {
                status.Text=pairing?await adb.PairAsync(endpoint.Text,pwd.Password,lifetime.Token):
                    await adb.ConnectAsync(address.Text,lifetime.Token);
                status.Foreground=Paint("#087B64");
                await Scan();
                if(!pairing && dialog.IsVisible) dialog.Close();
            }
            catch(Exception ex) { status.Text=ex.Message;status.Foreground=Paint("#B13528"); }
            finally {pwd.Clear(); pair.IsEnabled=connect.IsEnabled=true;}
        }
        pair.Click+=(_,_)=>Run(true);
        connect.Click+=(_,_)=>Run(false);
        dialog.ShowDialog();
    }

    void OpenSettings(object sender,RoutedEventArgs e)
    {
        var panel=new StackPanel();
        var dialog=Dialog("设置",panel,560);
        panel.Children.Add(Label("Android 调试桥",17,"#183C48",true));
        panel.Children.Add(Paragraph("留空时自动查找 Android SDK 和 PATH，找不到时使用内置 ADB。"));
        var path=Input("自定义 adb.exe 路径",settings.AdbPath);
        var pick=ActionButton("浏览…",()=>{
            var browser=new Microsoft.Win32.OpenFileDialog { Title="选择 adb.exe",Filter="Android Debug Bridge|adb.exe" };
            if(browser.ShowDialog(dialog)==true) path.Text=browser.FileName;
        });
        var dock=new DockPanel();pick.Margin=new Thickness(10,0,0,6);DockItem(dock,pick,Dock.Right);
        dock.Children.Add(path);panel.Children.Add(dock);
        var location=Paragraph("当前路径   "+(string.IsNullOrEmpty(adbPath)?"未找到":adbPath));
        panel.Children.Add(location);
        var apply=ActionButton("保存并重新检测",async ()=>{
            if (queue.Active || loading>0) {location.Text="请在当前队列完成后切换 ADB。";return;}
            try
            {
                var input=path.Text.Trim().Trim('"');
                if (input.Length>0 && (!File.Exists(input) || !string.Equals(Path.GetFileName(input),"adb.exe",StringComparison.OrdinalIgnoreCase)
                    || !string.Equals(Path.GetFullPath(input),AdbClient.Resolve(input),StringComparison.OrdinalIgnoreCase)))
                {location.Text="请选择本机有效的 adb.exe 文件。";return;}
                settings.AdbPath=input;Save();queue.Pin(null);selected.Clear();
                TryConfigure(input);dialog.Close();
                if (scanning!=null) await scanning;
                await Scan();
            }
            catch(Exception ex) { location.Text=ex.Message; }
        },true);
        apply.HorizontalAlignment=HorizontalAlignment.Left;panel.Children.Add(apply);
        panel.Children.Add(new Separator { Margin=new Thickness(0,20,0,20) });
        panel.Children.Add(Label("文件关联",16,"#183C48",true));
        panel.Children.Add(Paragraph(Program.Installed ?
            "在 Windows 默认应用中分别选择 .apk、.apks、.xapk，并指定 ClickAPK。更改后双击文件即可打开。" :
            "便携版不会注册系统扩展。请拖入文件或按 Ctrl + O 选择安装包。"));
        if(Program.Installed)
        {
            var defaults=ActionButton("打开默认应用设置",()=>{
                try {Process.Start(new ProcessStartInfo("ms-settings:defaultapps"){UseShellExecute=true});}
                catch(Exception ex) {location.Text=ex.Message;}
            });
            defaults.HorizontalAlignment=HorizontalAlignment.Left; panel.Children.Add(defaults);
        }
        dialog.ShowDialog();
    }
}
