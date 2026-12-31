using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using ClickAPK.Adb;
using ClickAPK.Core;
using static ClickAPK.Localization;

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
            Resources=Resources
        };
        body.Margin=new Thickness(21);
        if (height==0)
        {
            window.Content=new ScrollViewer { MaxHeight=Math.Max(290,SystemParameters.WorkArea.Height-100),
                VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled, Content=body };
            window.SizeToContent=SizeToContent.Height;
        }
        else { window.Content=body; window.Height=height; }
        window.KeyDown+=(_,e)=>{ if(e.Key==Key.Escape) window.Close(); };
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

    static string HistoryResult(Entry entry)
    {
        // Preserve original diagnostics and only translate the status we generated.
        var result = entry.Result ?? "";
        int split = result.IndexOf(" · ", StringComparison.Ordinal);
        var label = split < 0 ? result : result.Substring(0, split);
        if (!Enum.TryParse(entry.ResultStage, out Stage stage))
        {
            // Older builds wrote only the localized text.
            switch (label)
            {
                case "安装成功": stage = Stage.Done; break;
                case "安装失败": stage = Stage.Failed; break;
                case "已取消": stage = Stage.Cancelled; break;
                case "资源未就绪": stage = Stage.ResourceFailed; break;
                default: return result;
            }
        }
        return Job.StatusFor(stage) + (split < 0 ? "" : result.Substring(split));
    }

    void ShowHistory(object sender,RoutedEventArgs e)
    {
        var root=new DockPanel();
        var history=Dialog(T("安装历史","Install history"),root,672,535);
        var items=new StackPanel();
        var clear=ActionButton(T("清空历史记录","Clear history"),()=>{
            if (MessageBox.Show(history,T("确定要清空本机的安装历史吗？原始安装包将保留。",
                "Clear the install history on this PC? The original files will be kept."),T("清空历史","Clear history"),
                MessageBoxButton.YesNo, MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes) return;
            settings.History.Clear();Save();items.Children.Clear();
        });
        clear.HorizontalAlignment=HorizontalAlignment.Right;clear.Margin=new Thickness(0,8,0,0);
        DockItem(root,clear,Dock.Bottom);
        root.Children.Add(new ScrollViewer { Content=items, VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled });
        if (settings.History.Count==0) items.Children.Add(Paragraph(T("还没有安装记录。最近 100 条记录会保存在本机。",
            "No history yet. The last 100 installs are saved on this PC.")));
        foreach (var entry in settings.History.ToArray())
        {
            if (entry?.Sources==null||entry.Sources.Length==0) continue;
            var row=new DockPanel();
            var again=ActionButton(T("重新安装","Reinstall"),()=> {
                try
                {
                    if (!entry.Sources.All(File.Exists)) {Error(T("原始安装包已移动或删除，请重新选择文件。",
                        "The original package was moved or deleted. Choose the files again."));return;}
                    if(!history.IsVisible) return;
                    history.Close();
                    Receive(entry.Sources,entry.Hashes ?? Array.Empty<string>());
                }
                catch (Exception ex) {Error(ex.Message);}
            });
            DockItem(row,again,Dock.Right);
            var text=new StackPanel { Margin=new Thickness(0,0,10,0) };
            text.Children.Add(Label(entry.Title+"   "+entry.Version,15,"#213D48",true));
            text.Children.Add(InfoLine(entry.Time+"   ·   "+entry.Target+"   ·   "+HistoryResult(entry)));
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
        var dialog=Dialog(T("无线连接与配对","Wireless debugging"),panel,520);
        panel.Children.Add(Label(T("无线连接","Connect over Wi-Fi"),17,"#163643",true));
        panel.Children.Add(Paragraph(T("手机和电脑需在同一网络。已配对的设备可直接输入无线调试页面上的 IP 地址和端口。",
            "Connect both devices to the same network. For a paired phone, enter the IP address and port shown in Wireless debugging.")));
        var address=Input(T("例如 192.168.1.88:37261","Example: 192.168.1.88:37261"));
        panel.Children.Add(Label(T("连接地址（IP:端口）","Connection address (IP:port)")));
        panel.Children.Add(address);
        var connect=ActionButton(T("连接设备","Connect"),()=>{},true);
        panel.Children.Add(connect);
        panel.Children.Add(new Separator{ Margin=new Thickness(0,20,0,16) });
        panel.Children.Add(Label(T("首次配对","Pair a new device"),16,"#163643",true));
        panel.Children.Add(Paragraph(T("在 Android 11 或更高版本上选择「使用配对码配对设备」。配对端口通常与连接端口不同。",
            "On Android 11 or later, tap “Pair device with pairing code”. The pairing port usually differs from the connection port.")));
        var fields=new Grid();
        fields.ColumnDefinitions.Add(new ColumnDefinition());
        fields.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(145)});
        var endpoint=Input(T("配对 IP:端口","Pairing IP:port"));endpoint.Margin=new Thickness(0,6,12,12);
        var pwd=new PasswordBox { MaxLength=6,Padding=new Thickness(10,7,10,7),Margin=new Thickness(0,6,0,12),
            ToolTip=T("手机上显示的六位数字","Six digits shown on your phone"),BorderBrush=Paint("#C7D6DD") };
        var left=new StackPanel();left.Children.Add(Label(T("配对地址（IP:端口）","Pairing address (IP:port)")));left.Children.Add(endpoint);
        var right=new StackPanel();right.Children.Add(Label(T("六位配对码","6-digit pairing code")));right.Children.Add(pwd);
        Grid.SetColumn(right,1);fields.Children.Add(left);fields.Children.Add(right);panel.Children.Add(fields);
        var pair=ActionButton(T("配对设备","Pair device"),()=>{});
        var status=Paragraph("");
        panel.Children.Add(pair); panel.Children.Add(status);
        async void Run(bool pairing)
        {
            pair.IsEnabled=connect.IsEnabled=false;
            status.Text=pairing?T("正在配对…","Pairing…"):T("正在连接…","Connecting…");
            ++deviceActions;
            try
            {
                status.Text=pairing?await adb.PairAsync(endpoint.Text,pwd.Password,lifetime.Token):
                    await adb.ConnectAsync(address.Text,lifetime.Token);
                status.Foreground=Paint("#087B64");
                await Scan();
                if(!pairing && dialog.IsVisible) dialog.Close();
            }
            catch(Exception ex) { status.Text=ex.Message;status.Foreground=Paint("#B13528"); }
            finally {pwd.Clear(); pair.IsEnabled=connect.IsEnabled=true; --deviceActions; QueueUpdatePrompt();}
        }
        pair.Click+=(_,_)=>Run(true);
        connect.Click+=(_,_)=>Run(false);
        dialog.ShowDialog();
    }

    void OpenSettings(object sender,RoutedEventArgs e)
    {
        var panel=new StackPanel();
        var dialog=Dialog("",panel,560);
        var languageRow = new DockPanel();
        var languageLabel = Label("", 16, "#183C48", true);
        var system = new ComboBoxItem { Tag="system" };
        var language = new ComboBox { MinWidth=210, Padding=new Thickness(9,6,9,6), SelectedValuePath="Tag" };
        language.Items.Add(system);
        language.Items.Add(new ComboBoxItem { Tag="zh-Hans", Content="简体中文" });
        language.Items.Add(new ComboBoxItem { Tag="en", Content="English" });
        language.SelectedValue = settings.Language;
        AutomationProperties.SetLabeledBy(language, languageLabel);
        DockItem(languageRow, language, Dock.Right);
        languageRow.Children.Add(languageLabel);
        panel.Children.Add(languageRow);
        panel.Children.Add(new Separator { Margin=new Thickness(0,16,0,16) });
        var adbTitle=Label("",17,"#183C48",true);
        var adbHint=Paragraph("");
        panel.Children.Add(adbTitle);
        panel.Children.Add(adbHint);
        var path=Input("",settings.AdbPath);
        var pick=ActionButton("",()=>{
            var browser=new Microsoft.Win32.OpenFileDialog { Title=T("选择 adb.exe","Choose adb.exe"),Filter="Android Debug Bridge|adb.exe" };
            if(browser.ShowDialog(dialog)==true) path.Text=browser.FileName;
        });
        var dock=new DockPanel();pick.Margin=new Thickness(10,0,0,6);DockItem(dock,pick,Dock.Right);
        dock.Children.Add(path);panel.Children.Add(dock);
        var location=Paragraph("");
        panel.Children.Add(location);
        var apply=ActionButton("",async ()=>{
            if (queue.Active || loading>0) {location.Text=T("请在当前队列完成后切换 ADB。","Wait for the current queue to finish before switching ADB.");return;}
            try
            {
                var input=path.Text.Trim().Trim('"');
                if (input.Length>0 && (!File.Exists(input) || !string.Equals(Path.GetFileName(input),"adb.exe",StringComparison.OrdinalIgnoreCase)
                    || !string.Equals(Path.GetFullPath(input),AdbClient.Resolve(input),StringComparison.OrdinalIgnoreCase)))
                {location.Text=T("请选择本机有效的 adb.exe 文件。","Choose a valid local adb.exe file.");return;}
                var original=settings.AdbPath;
                settings.AdbPath=input;
                if (!Save()) {settings.AdbPath=original;return;}
                queue.Pin(null);selected.Clear();
                TryConfigure(input);dialog.Close();
                if (scanning!=null) await scanning;
                await Scan();
            }
            catch(Exception ex) { location.Text=ex.Message; }
        },true);
        apply.HorizontalAlignment=HorizontalAlignment.Left;panel.Children.Add(apply);
        panel.Children.Add(new Separator { Margin=new Thickness(0,20,0,20) });
        var associationTitle=Label("",16,"#183C48",true);
        var associationHint=Paragraph("");
        panel.Children.Add(associationTitle);
        panel.Children.Add(associationHint);
        Button defaults=null;
        if(Program.Installed)
        {
            defaults=ActionButton("",()=>{
                try {Process.Start(new ProcessStartInfo("ms-settings:defaultapps"){UseShellExecute=true});}
                catch(Exception ex) {location.Text=ex.Message;}
            });
            defaults.HorizontalAlignment=HorizontalAlignment.Left; panel.Children.Add(defaults);
        }

        void UpdateLabels()
        {
            dialog.Title=T("设置","Settings");
            languageLabel.Text=T("界面语言","Language");
            system.Content=T("跟随系统","Follow system");
            adbTitle.Text=T("Android 调试桥","Android Debug Bridge");
            adbHint.Text=T("留空时自动查找 Android SDK 和 PATH，找不到时使用内置 ADB。",
                "Leave blank to search the Android SDK and PATH, then use the bundled ADB if neither has a match.");
            path.ToolTip=T("自定义 adb.exe 路径","Custom path to adb.exe");
            pick.Content=T("浏览…","Browse…");
            location.Text=T("当前路径   ","Current path   ") + (string.IsNullOrEmpty(adbPath) ? T("未找到","Not found") : adbPath);
            apply.Content=T("保存并重新检测","Save and rescan");
            associationTitle.Text=T("文件关联","File associations");
            associationHint.Text=Program.Installed
                ? T("在 Windows 默认应用中分别选择 .apk、.apks、.xapk，并指定 ClickAPK。更改后双击文件即可打开。",
                    "In Windows Default apps, choose ClickAPK for .apk, .apks and .xapk to open packages by double-clicking.")
                : T("便携版不会注册系统扩展。请拖入文件或按 Ctrl + O 选择安装包。",
                    "The portable version does not register system extensions. Drop files here or press Ctrl + O to choose packages.");
            if (defaults!=null) defaults.Content=T("打开默认应用设置","Open Default apps");
        }
        UpdateLabels();
        language.SelectionChanged += (_,_) =>
        {
            var choice=language.SelectedValue as string;
            if (choice==null || choice==settings.Language) return;
            var previous=settings.Language;
            settings.Language=choice;
            if (!Save())
            {
                settings.Language=previous;
                language.SelectedValue=previous;
                return;
            }
            settings.ApplyLanguage();
            ApplyInterfaceLanguage();
            UpdateLabels();
        };
        dialog.ShowDialog();
    }
}
