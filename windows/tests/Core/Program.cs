using System.Globalization;
using System;
using System.Linq;
using ClickAPK.Core;
using ClickAPK.Adb;

var phone = new Device { Serial="real", Model="test", TransportId="4", State="device" };
var other = new Device { Serial="emulator-1", TransportId="22", State="device" };
var usb = new Device { Serial="real", TransportId="5", State="device" };
var offline = new Device { Serial="real", State="offline" };
int n=0;
void Check(bool value,string message)
{
    if (!value) throw new Exception(message);
    Console.WriteLine("PASS " + message); n++;
}
var q = new DeviceQueue();
q.Refresh(new[]{phone,other});
Check(q.AutoTarget==null,"multiple devices need selection");
q.Pin(phone);
Check(q.AutoTarget==phone && q.OnClose==CloseAction.Tray,"pin takes priority, close to tray");
var a=q.Add(null,phone); var b=q.Add(null,phone); var c=q.Add(null,phone); var e=q.Add(null,other);
Check(q.OnClose==CloseAction.Minimize && q.TakeReady().SequenceEqual(new[]{a,e}),"parallel targets, one active job per device");
Check(!a.CanCancel && b.CanCancel,"only queued job can be removed");
q.Finish(b,Stage.Cancelled,""); q.Finish(a,Stage.Done,"");
q.Refresh(new[]{offline,other});
Check(q.AutoTarget==null && c.State==Stage.Waiting && q.TakeReady().Length==0,"no silent switch to emulator");
q.Refresh(new[]{usb,other});
Check(c.State==Stage.Confirm && !q.TakeReady().Any(),"reconnect requires human confirmation");
Check(q.Resume(c) && q.TakeReady().Single()==c && c.Device==usb,"resume only remaining work on new transport");
q.Finish(c,Stage.Done,""); q.Finish(e,Stage.Done,"");
q.Pin(null); Check(q.OnClose==CloseAction.Exit,"idle unpinned close exits");
q.Refresh(new[]{usb});
Check(q.AutoTarget==usb,"sole ready device installs immediately");
var late = q.Add(null,usb,waited:true);
Check(!q.TakeReady().Any() && q.Resume(late) && q.TakeReady().Single()==late,"waiting even for sole device requires confirmation");
var next=q.Add(null,usb);
q.Pause(late,"disconnect");
Check(!q.Resume(next) && !q.TakeReady().Any(),"a paused job blocks its successors");
q.Finish(late,Stage.Cancelled,"");
Check(!q.TakeReady().Any() && q.Resume(next),"cancellation cannot bypass interruption");
q.Refresh(new[]{phone});
Check(!q.TakeReady().Any(),"transport change invalidates a queued confirmation");
var selection=new TargetSelection();
q.Refresh(new[]{phone,other});
selection.Set(phone,true);
Check(selection.Targets(q).Single()==phone,"explicit target selected");
q.Refresh(new[]{other});
selection.Refresh(q);
Check(selection.Manual && !selection.Targets(q).Any(),"unplug cannot switch pending target to emulator");
selection.Set(other,true);
Check(selection.Targets(q).Single()==other,"explicit re-selection after removal");
q.Refresh(new[]{phone,other});
selection.Set(phone,true);
q.Refresh(new[]{usb,other});
selection.Refresh(q);
Check(!selection.Targets(q).Any(),"new connection cancels stale manual selection");
q.Pin(phone);
q.Refresh(new[]{other});
Check(!selection.Targets(q).Any(),"pin never falls back to a different phone");
var originalLanguage = CultureInfo.CurrentUICulture;
try
{
    CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("zh-CN");
    Check(a.Status == "安装成功" && Job.StatusFor(Stage.Confirm) == "等待确认", "Chinese queue and history labels");
    CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("en-US");
    Check(a.Status == "Installed" && Job.StatusFor(Stage.Confirm) == "Awaiting confirmation", "English labels on existing jobs");
}
finally { CultureInfo.CurrentUICulture = originalLanguage; }
Console.WriteLine($"{n} queue checks passed.");
await AppUpdateTests.Run(Check, args.Contains("--probe-windows-update"));
