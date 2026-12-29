using System;
using System.Linq;
using System.Collections.Generic;
using ClickAPK.Adb;
using static ClickAPK.Localization;

namespace ClickAPK.Core;

public enum Stage { Queued, Waiting, Confirm, Running, Conflict, Obb, ResourceFailed, Interrupted, Done, Failed, Cancelled }
public enum CloseAction { Minimize, Tray, Exit }

public sealed class Job
{
    public BuildSnapshot Build { get; internal set; }
    public Device Device { get; internal set; }
    public Stage State { get; internal set; }
    // Resolve queue text when it is displayed. Raw command output and diagnostics
    // are snapshots of the operation and remain unchanged on language switches.
    internal (string Zh, string En) NoteText { get; set; } = ("", "");
    internal (string Zh, string En) ComparisonText { get; set; } = ("", "");
    public string Note
    {
        get => T(NoteText.Zh, NoteText.En);
        internal set => NoteText = (value, value);
    }
    public string Comparison => T(ComparisonText.Zh, ComparisonText.En);
    public string AndroidUser { get; internal set; }
    public double Progress { get; internal set; }
    public bool Finished => State is Stage.Done or Stage.Cancelled or Stage.Failed;
    public bool CanCancel => State is Stage.Queued or Stage.Waiting or Stage.Confirm or Stage.ResourceFailed or Stage.Interrupted;
    public bool NeedsConfirmation => State is Stage.Confirm or Stage.Interrupted or Stage.ResourceFailed;
    public bool Busy => !Finished && !CanCancel;
    public bool Installed => AndroidUser != null;
    public string Status => StatusFor(State);

    public static string StatusFor(Stage state) => state switch
    {
        Stage.Queued => T("排队中", "Queued"),
        Stage.Waiting => T("等待设备", "Waiting for device"),
        Stage.Confirm => T("等待确认", "Awaiting confirmation"),
        Stage.Running => T("正在安装", "Installing"),
        Stage.Conflict => T("核对冲突", "Checking conflict"),
        Stage.Obb => T("传输资源", "Transferring files"),
        Stage.Interrupted => T("安装中断", "Installation interrupted"),
        Stage.ResourceFailed => T("资源未就绪", "Files not ready"),
        Stage.Done => T("安装成功", "Installed"),
        Stage.Cancelled => T("已取消", "Cancelled"),
        _ => T("安装失败", "Installation failed")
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

    public void Finish(Job job, Stage result, string reason) => Finish(job, result, (reason, reason));

    internal void Finish(Job job, Stage result, (string Zh, string En) reason)
    {
        if (job.Finished) return;
        if (result is not (Stage.Done or Stage.Failed or Stage.Cancelled)) throw new ArgumentOutOfRangeException(nameof(result));
        if (job.Busy && job.State != Stage.Conflict && result == Stage.Cancelled) throw new InvalidOperationException(T("安装中的任务无法从队列移除", "Cannot remove an installation in progress from the queue."));
        job.State = result;
        job.NoteText = reason;
        job.Build?.Dispose();
    }

    public void ClearFinished() => rows.RemoveAll(j => j.Finished);
}
