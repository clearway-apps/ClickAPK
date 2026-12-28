using System;
using System.Linq;
using System.Collections.Generic;
using ClickAPK.Adb;

namespace ClickAPK.Core;

public enum Stage { Queued, Waiting, Confirm, Running, Conflict, Obb, ResourceFailed, Interrupted, Done, Failed, Cancelled }
public enum CloseAction { Minimize, Tray, Exit }

public sealed class Job
{
    public BuildSnapshot Build { get; internal set; }
    public Device Device { get; internal set; }
    public Stage State { get; internal set; }
    public string Note { get; internal set; } = "";
    public string Comparison { get; internal set; } = "";
    public string AndroidUser { get; internal set; }
    public double Progress { get; internal set; }
    public bool Finished => State is Stage.Done or Stage.Cancelled or Stage.Failed;
    public bool CanCancel => State is Stage.Queued or Stage.Waiting or Stage.Confirm or Stage.ResourceFailed or Stage.Interrupted;
    public bool NeedsConfirmation => State is Stage.Confirm or Stage.Interrupted or Stage.ResourceFailed;
    public bool Busy => !Finished && !CanCancel;
    public bool Installed => AndroidUser != null;
    public string Status => State switch {
        Stage.Queued => "排队中", Stage.Waiting => "等待设备", Stage.Confirm => "等待确认",
        Stage.Running => "正在安装", Stage.Conflict => "核对冲突", Stage.Obb => "传输资源",
        Stage.Interrupted => "安装中断", Stage.ResourceFailed => "资源未就绪",
        Stage.Done => "安装成功", Stage.Cancelled => "已取消", _ => "安装失败"
    };
}

// Serialized by the desktop dispatcher. Device refreshes can pause a queue,
// but only an explicit UI action can resume it after an interruption.
public sealed class DeviceQueue
{
    readonly List<Job> rows = new();
    public IReadOnlyList<Job> Rows => rows;
    public Device[] Devices { get; private set; } = Array.Empty<Device>();
    public Device[] Ready => Devices.Where(d => d.Ready).ToArray();
    public Device Pinned { get; private set; }
    public bool Active => rows.Any(j => !j.Finished);
    public CloseAction OnClose => Active ? CloseAction.Minimize : Pinned != null ? CloseAction.Tray : CloseAction.Exit;
    public Device Online(string serial) => Devices.FirstOrDefault(d => d.Ready && d.Serial == serial);
    public void Pin(Device d) { Pinned = d; }
    public static bool SameSession(Device a, Device b) =>
        a != null && b != null && a.Serial == b.Serial && a.TransportId == b.TransportId && b.Ready;
    public Device AutoTarget => Pinned != null ? SameSession(Pinned,Online(Pinned.Serial)) ? Pinned : null :
        Ready.Length == 1 ? Ready[0] : null;

    public void Refresh(Device[] devices)
    {
        Devices = devices;
        foreach (var j in rows.Where(j => j.State is Stage.Queued or Stage.Waiting or Stage.Confirm))
        {
            var live = Online(j.Device.Serial);
            if (live == null) j.State = Stage.Waiting;
            else if (j.State == Stage.Waiting || !SameSession(j.Device, live)) j.State = Stage.Confirm;
        }
    }

    public Job Add(BuildSnapshot build, Device target, bool waited = false)
    {
        if (target == null) throw new ArgumentNullException(nameof(target));
        var prior = rows.LastOrDefault(j => j.Device.Serial == target.Serial && !j.Finished);
        var j = new Job { Build = build?.Retain(), Device = target, State = Stage.Queued };
        if (Online(target.Serial) == null) j.State = Stage.Waiting;
        else if (waited || !SameSession(target, Online(target.Serial)) ||
            prior?.State is Stage.Waiting or Stage.Confirm or Stage.Interrupted or Stage.ResourceFailed) j.State = Stage.Confirm;
        rows.Add(j);
        return j;
    }

    public Job[] TakeReady()
    {
        var next = rows.Where(j => !j.Finished).GroupBy(j => j.Device.Serial)
            .Select(g => g.First()).Where(j => j.State == Stage.Queued &&
                SameSession(j.Device, Online(j.Device.Serial))).ToArray();
        foreach (var j in next) j.State = Stage.Running;
        return next;
    }

    public bool Resume(Job job)
    {
        var target = Online(job.Device.Serial);
        if (target == null || !job.NeedsConfirmation || rows.First(x => !x.Finished && x.Device.Serial == job.Device.Serial) != job)
            return false;
        if (Pinned?.Serial == target.Serial) Pinned = target;
        foreach (var j in rows.Where(x => x.Device.Serial == target.Serial && !x.Finished &&
            (x == job || x.State == Stage.Confirm)))
        {
            j.Device = target;
            j.State = Stage.Queued;
            j.Note = "";
        }
        return true;
    }

    public void Pause(Job job, string reason)
    {
        job.State = job.Installed ? Stage.ResourceFailed : Stage.Interrupted;
        job.Note = reason;
        foreach (var j in rows.Where(x => x.Device.Serial == job.Device.Serial && x.State == Stage.Queued))
            j.State = Stage.Confirm;
    }

    public void Finish(Job job, Stage result, string reason)
    {
        if (job.Finished) return;
        if (result is not (Stage.Done or Stage.Failed or Stage.Cancelled)) throw new ArgumentOutOfRangeException(nameof(result));
        if (job.Busy && job.State != Stage.Conflict && result == Stage.Cancelled) throw new InvalidOperationException("安装中的任务无法从队列移除");
        job.State = result;
        job.Note = reason;
        job.Build?.Dispose();
    }

    public void ClearFinished() => rows.RemoveAll(j => j.Finished);
}
