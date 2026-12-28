using System;
using System.Collections.Generic;
using System.Linq;
using ClickAPK.Adb;

namespace ClickAPK.Core;

// Manual choice is scoped to a request. A disappearing checkbox must never
// turn "install on the phone" into "install on the sole remaining emulator".
public sealed class TargetSelection
{
    readonly Dictionary<string,Device> selected = new();
    public bool Manual { get; private set; }
    public bool Contains(string serial) => selected.ContainsKey(serial);
    public IEnumerable<string> Serials => selected.Keys;
    public void Clear() { selected.Clear(); Manual = false; }
    public void Set(Device device,bool value)
    {
        Manual = true;
        if (value) selected[device.Serial] = device;
        else selected.Remove(device.Serial);
    }
    public void Refresh(DeviceQueue queue)
    {
        if (selected.Values.Any(d => !DeviceQueue.SameSession(d,queue.Online(d.Serial))))
            selected.Clear();
    }
    public Device[] Targets(DeviceQueue queue)
    {
        if (queue.Pinned != null)
        {
            var pinned = queue.Online(queue.Pinned.Serial);
            return pinned == null ? Array.Empty<Device>() : new[]{pinned};
        }
        var ready = queue.Ready;
        return !Manual && ready.Length == 1 ? ready :
            ready.Where(d=>selected.TryGetValue(d.Serial,out var choice) && DeviceQueue.SameSession(choice,d)).ToArray();
    }
}
