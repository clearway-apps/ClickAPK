using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ClickAPK.Core;
using ClickAPK.Adb;

namespace ClickAPK.Desktop;

public partial class MainWindow
{
    static SolidColorBrush Paint(string s)
    {
        var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(s));
        brush.Freeze(); return brush;
    }
    static TextBlock Label(string text, double size=13, string hex="#2C4353", bool heading=false) =>
        new() { Text=text,FontSize=size,Foreground=Paint(hex),TextTrimming=TextTrimming.CharacterEllipsis,
            FontWeight=heading?FontWeights.SemiBold:FontWeights.Normal,VerticalAlignment=VerticalAlignment.Center };
    static TextBlock Glyph(string glyph,double size=20,string color="#087B64")
    {
        var t=Label(glyph,size,color);
        t.FontFamily=new FontFamily("Segoe MDL2 Assets");
        return t;
    }
    Button ActionButton(string title, Action click, bool accent=false)
    {
        var b=new Button { Content=title,Style=(Style)FindResource(accent?"Accent":(object)typeof(Button)),
            VerticalAlignment=VerticalAlignment.Center };
        b.Click+=(_,_)=>click();
        return b;
    }
    static Border Card(UIElement content,string color="#FFFFFF",string border="#DFE7EC") => new()
    {
        Background=Paint(color),BorderBrush=Paint(border),BorderThickness=new Thickness(1),
        CornerRadius=new CornerRadius(9),Margin=new Thickness(0,0,0,9),Padding=new Thickness(13),
        Child=content
    };
    static TextBlock InfoLine(string text)
    {
        var t=Label(text,12,"#5E7484");
        t.Margin=new Thickness(0,4,0,0);
        t.ToolTip=text;
        return t;
    }
    static void DockItem(DockPanel root,UIElement item,Dock side)
    {
        DockPanel.SetDock(item,side); root.Children.Add(item);
    }

    void Render()
    {
        RenderDevices();
        Indicator.Fill=Paint(fault!=""?"#C54536":queue.Ready.Any()?"#099978":"#B88B22");
        StatusLine.Text = loading>0 ? "正在暂存并解析安装包…" : fault!=""?fault :
            $"ADB  ·  {adbPath}     {queue.Ready.Length} 台设备就绪";
        StatusLine.ToolTip=StatusLine.Text;
        PendingBox.Visibility=pending.Count>0?Visibility.Visible:Visibility.Collapsed;
        if (pending.Count>0)
        {
            PendingName.Text=pending[0].Title+(pending.Count>1?$" 等 {pending.Count} 个应用":"");
            PendingName.ToolTip=string.Join("\n",pending.Select(s=>s.Title+"  ("+s.Info.VersionCode+")"));
            var targets=Targets();
            ConfirmPending.IsEnabled=targets.Length>0 && fault=="";
            PendingWhy.Text=targets.Length>0?"确认安装到 "+string.Join("、",targets.Select(d=>d.DisplayName)):
                queue.Pinned!=null?"固定设备未就绪，请连接原设备或取消固定":
                (queue.Ready.Length>1 || selected.Manual && queue.Ready.Length>0)?"在左侧勾选目标设备，再确认安装":"连接设备后，请在此处确认安装";
        }
        var pendingCount=queue.Rows.Count(j=>!j.Finished);
        QueueTitle.Text = "安装队列"+(pendingCount>0?$"  ·  {pendingCount} 项未完成":"");
        RenderJobs();
    }

    string lastDevices;
    void RenderDevices()
    {
        var devices=queue.Devices;
        string key=string.Join("\n",devices.Select(d=>$"{d.Serial}|{d.TransportId}|{d.Model}|{d.State}"))+
            $"/{queue.Pinned?.Serial}/{fault}/{readyScan}/{selected.Manual}/{string.Join("|",selected.Serials)}";
        if (key==lastDevices) return;
        lastDevices=key;
        DevicesTitle.Text="目标设备"+(devices.Length>0?"  ·  "+queue.Ready.Length:"");
        DeviceRows.Children.Clear();
        UnpinButton.Visibility=queue.Pinned==null?Visibility.Collapsed:Visibility.Visible;
        DeviceHint.Text=queue.Pinned!=null?"已固定 "+queue.Pinned.DisplayName+"，本次运行有效。":
            "设备已就绪时，单设备直装，多设备需勾选。点击图钉可固定目标。";
        if(devices.Length==0)
        {
            var panel=new StackPanel { Margin=new Thickness(5,36,5,8),HorizontalAlignment=HorizontalAlignment.Center };
            var image=Glyph("\uE8EA",35,"#709596"); image.HorizontalAlignment=HorizontalAlignment.Center;
            panel.Children.Add(image);
            var title=Label(!readyScan&&fault==""?"正在检测设备":fault==""?"等待设备连接":"ADB 暂不可用",15,"#284659",true);
            title.Margin=new Thickness(0,14,0,8);title.HorizontalAlignment=HorizontalAlignment.Center;panel.Children.Add(title);
            var help=Label(fault==""?"使用数据线连接手机并开启 USB 调试，或在下方进行无线配对。":fault,13,"#607887");
            help.TextWrapping=TextWrapping.Wrap; help.LineHeight=21;help.MaxWidth=204;help.TextAlignment=TextAlignment.Center;
            panel.Children.Add(help);DeviceRows.Children.Add(panel);
        }
        foreach(var d in devices)
        {
            var pinned=queue.Pinned?.Serial==d.Serial;
            var row=new DockPanel { ToolTip=d.ToString() };
            var pin=ActionButton("",()=>{ if (pinned) queue.Pin(null); else queue.Pin(d); selected.Clear();Render(); });
            pin.Content=Glyph(pinned?"\uE77A":"\uE718",14,pinned?"#087B64":"#617886");
            pin.Style=(Style)FindResource("Quiet"); pin.ToolTip=pinned?"取消固定":"固定此设备";
            pin.IsEnabled=d.Ready||pinned;
            DockItem(row,pin,Dock.Right);
            if (queue.Pinned==null && (queue.Ready.Length>1 || selected.Manual) && d.Ready)
            {
                var box=new CheckBox { IsChecked=selected.Contains(d.Serial),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,9,0), ToolTip="选择 "+d.DisplayName };
                box.Click+=(_,_)=>{ selected.Set(d,box.IsChecked==true);Render(); };
                DockItem(row,box,Dock.Left);
            }
            var lines=new StackPanel();
            lines.Children.Add(Label(d.DisplayName,14,"#183D43",true));
            if (d.DisplayName!=d.Serial) lines.Children.Add(InfoLine(d.Serial));
            var state=Label((pinned?"已固定 · ":"")+d.StateLabel,12,d.Ready?"#087B64":"#A66812");
            state.Margin=new Thickness(0,6,0,0);state.TextWrapping=TextWrapping.Wrap;
            lines.Children.Add(state);
            row.Children.Add(lines);
            bool active=pinned||selected.Contains(d.Serial);
            DeviceRows.Children.Add(Card(row,active?"#E7F6F0":"#F7FAFB",active?"#81C8B7":"#E8EEF1"));
        }
    }

    string lastJobs;
    readonly Dictionary<Job,BitmapSource> icons = new();
    void RenderJobs()
    {
        var key=string.Join("\n",queue.Rows.Select(j=>$"{j.GetHashCode()}|{j.State}|{j.Note}|{j.Comparison}|{queue.Online(j.Device.Serial)?.TransportId}|{j.Progress}"))+"|"+pending.Count;
        if(key==lastJobs) return;
        lastJobs=key;
        JobRows.Children.Clear();
        foreach(var build in pending)
        {
            var line=new DockPanel();
            var cancel=ActionButton("移除",()=>{
                if (pending.Remove(build)) build.Dispose();
                if (pending.Count==0) selected.Clear();
                lastJobs=null;
                Render();
            });
            DockItem(line,cancel,Dock.Right);
            var stack=new StackPanel();
            var caption=Label(build.Title+"  ·  "+build.Info.VersionCode,14,"#193844",true);
            caption.ToolTip=string.Join("\n",build.Sources);
            stack.Children.Add(caption);
            stack.Children.Add(InfoLine(build.Info.PackageName+"   ·   待确认目标"));
            line.Children.Add(stack);
            JobRows.Children.Add(Card(line));
        }
        if(!queue.Rows.Any() && pending.Count==0)
        {
            var empty=new StackPanel { Margin=new Thickness(10,52,10,18),HorizontalAlignment=HorizontalAlignment.Center };
            var icon=Glyph("\uE8B7",39,"#85A3AD");
            icon.HorizontalAlignment=HorizontalAlignment.Center; empty.Children.Add(icon);
            var msg=Label("还没有安装任务",16,"#395568",true);
            msg.Margin=new Thickness(0,17,0,3);msg.HorizontalAlignment=HorizontalAlignment.Center;empty.Children.Add(msg);
            empty.Children.Add(InfoLine("按 Ctrl + O 选择安装包，或者直接拖入文件"));
            JobRows.Children.Add(empty);
        }
        foreach(var removed in icons.Keys.Except(queue.Rows).ToArray()) icons.Remove(removed);
        foreach(var job in queue.Rows)
        {
            var row=new DockPanel();
            var info=job.Build.Info;
            FrameworkElement img=null;
            if (info.Icon!=null)
            {
                if(!icons.TryGetValue(job,out var bitmap))
                {
                    try
                    {
                        using var s=new MemoryStream(info.Icon,false);
                        bitmap=BitmapFrame.Create(s,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
                        bitmap.Freeze();
                    }
                    catch (Exception) { bitmap=null; }
                    icons[job]=bitmap;
                }
                if(bitmap!=null) img=new Image { Source=bitmap,Width=42,Height=42 };
            }
            img??=Glyph("\uE7B8",32);
            img.Margin=new Thickness(0,0,13,0);DockItem(row,img,Dock.Left);
            var actions=new StackPanel { Orientation=Orientation.Horizontal, VerticalAlignment=VerticalAlignment.Center, Margin=new Thickness(8,0,0,0) };
            if(job.State==Stage.Done)
                actions.Children.Add(ActionButton("启动",()=>Launch(job)));
            if(job.NeedsConfirmation && queue.Rows.First(j=>!j.Finished && j.Device.Serial==job.Device.Serial)==job)
            {
                var go=ActionButton(job.Installed?"重试资源":"确认继续",()=>Resume(job),true);
                go.IsEnabled=queue.Online(job.Device.Serial)!=null;go.Margin=new Thickness(0,0,5,0);
                actions.Children.Add(go);
            }
            if(job.CanCancel) actions.Children.Add(ActionButton("取消",()=>{
                queue.Finish(job,Stage.Cancelled,job.Installed?"应用已安装，已取消资源传输":"已移出队列");
                Record(job);flow.Pump(adb,lifetime.Token);
            }));
            if(job.State==Stage.Failed||job.State==Stage.ResourceFailed||job.State==Stage.Interrupted)
                actions.Children.Add(ActionButton("详情",()=>Error(job.Note)));
            DockItem(row,actions,Dock.Right);
            var details=new StackPanel();
            var head=new DockPanel();
            var tag=Label(job.Status,12,job.State==Stage.Done?"#087B64":job.State is Stage.Failed or Stage.ResourceFailed?"#B53726":"#547283",true);
            tag.Margin=new Thickness(8,1,0,0); DockItem(head,tag,Dock.Right);
            var name=Label(job.Build.Title+"   "+info.VersionName+" ("+info.VersionCode+")",15,"#163643",true);
            name.ToolTip=string.Join("\n",job.Build.Sources);head.Children.Add(name);details.Children.Add(head);
            details.Children.Add(InfoLine(info.PackageName+"   ·   "+job.Device+"   "+job.Comparison));
            if(!string.IsNullOrWhiteSpace(job.Note)) details.Children.Add(InfoLine(job.Note.Split('\n')[0]));
            if(job.Busy) details.Children.Add(new ProgressBar { Height=4, Margin=new Thickness(0,9,0,0),
                Foreground=Paint("#0B8E76"),Value=job.Progress,IsIndeterminate=job.State!=Stage.Obb });
            row.Children.Add(details);
            JobRows.Children.Add(Card(row));
        }
    }

    async void Resume(Job j)
    {
        if(adb==null) return;
        var device=queue.Online(j.Device.Serial);
        if(device==null) return;
        if(j.State==Stage.Interrupted)
        {
            string version;
            try {version=(await adb.VersionAsync(device,j.Build.Info.PackageName,lifetime.Token))?.ToString()??"未安装";}
            catch(Exception){version="未知";}
            if(!await AskAsync("重新检查安装结果",$"{device}\n{j.Build.Info.PackageName}\n设备当前版本号：{version}\n\n之前的安装结果不确定。是否重新执行此安装任务？")) return;
        }
        if (!DeviceQueue.SameSession(device,queue.Online(j.Device.Serial))) {Error("连接已变化，请重新确认。");return;}
        if(queue.Resume(j)) flow.Pump(adb,lifetime.Token);
    }

    async void Launch(Job j)
    {
        var d=queue.Online(j.Device.Serial);
        if(!DeviceQueue.SameSession(j.Device,d)||adb==null) {Error("原设备的连接已变化，请在手机上打开应用。");return;}
        try { StatusLine.Text=await adb.LaunchAsync(d,j.Build.Info.PackageName,lifetime.Token,j.AndroidUser); }
        catch(Exception e) {Error(e.Message);}
    }
}
