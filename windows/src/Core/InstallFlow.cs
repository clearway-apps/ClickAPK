using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using ClickAPK.Adb;
using ClickAPK.Packages;

namespace ClickAPK.Core;

public sealed class InstallFlow
{
    readonly DeviceQueue queue;
    readonly Action changed;
    readonly Func<string,string,Task<bool>> confirm;
    readonly Action<Job> record;

    public InstallFlow(DeviceQueue queue, Action refresh, Func<string,string,Task<bool>> ask, Action<Job> history)
    {
        this.queue = queue; changed = refresh; confirm = ask; record = history;
    }

    // All scheduling and state transitions return to the owner dispatcher.
    public void Pump(AdbClient client, CancellationToken ct)
    {
        if (client == null) return;
        foreach (var job in queue.TakeReady()) _ = Run(job,client,ct);
        changed();
    }

    async Task Run(Job job, AdbClient client, CancellationToken ct)
    {
        var build = job.Build;
        var info = build.Info;
        var d = job.Device;
        var package = info.PackageName;
        var scratch = Path.Combine(build.DirectoryPath,Guid.NewGuid().ToString("N"));
        try
        {
            job.Note = "正在读取设备和版本信息";
            changed();
            var spec = await client.GetSpecAsync(d,ct);
            var files = await Task.Run(() => {
                build.Validate();
                Directory.CreateDirectory(scratch);
                return PackageReader.Prepare(build.Files, scratch, new Packages.DeviceSpec
                {
                    Sdk=spec.Sdk, Density=spec.Density, Locale=spec.Locale, Abis=spec.Abis
                });
            },ct);
            if (!DeviceQueue.SameSession(d,queue.Online(d.Serial)))
                throw new AdbException("设备连接已变更，请确认后继续", true);

            if (!job.Installed)
            {
                try
                {
                    var old = await client.VersionAsync(d,package,ct);
                    job.Comparison = old == null ? "全新安装" :
                        (old < info.VersionCode ? "升级 " : old > info.VersionCode ? "降级 " : "覆盖 ") +
                            old + " → " + info.VersionCode;
                }
                catch (AdbException ex) when (!ex.Disconnected) { job.Comparison = "设备版本未知"; }
                job.Note = "正在安装" + (files.Apks.Length > 1 ? " · " + files.Apks.Length + " 个分包" : "");
                changed();
                var result = await client.InstallAsync(d,files.Apks,ct);
                if (result.Conflict)
                {
                    job.State = Stage.Conflict;
                    job.Note = result.Message;
                    changed();
                    var check = await client.VerifyAsync(d, package, result, ct);
                    var hashes = await Task.Run(() => files.Apks.Select(BuildSnapshot.Fingerprint).ToArray(),ct);
                    var question = $"{d}  ·  Android 用户 {check.User}\n{package}\n\n{result.Message}（{result.Code}）\n\n" +
                        "卸载会永久删除该用户的应用本地数据，且重装仍有可能失败。是否卸载旧版并重新安装？";
                    if (!await confirm("卸载旧版并重装",question))
                    {
                        queue.Finish(job, Stage.Cancelled,"已取消卸载，保留原应用和数据");
                        return;
                    }
                    job.State = Stage.Running;
                    job.Note = "重新核验并处理旧版";
                    changed();
                    result = await client.ReinstallAsync(check,files.Apks,() => {
                        build.Validate();
                        if (!BuildSnapshot.Matches(files.Apks,hashes))
                            throw new InvalidDataException("安装文件已更改，未执行卸载");
                    }, ct);
                }
                if (!result.Success)
                {
                    if (result.Disconnected) throw new AdbException(result.Message,true);
                    queue.Finish(job,Stage.Failed,result.Message + "\n" + result.Output);
                    return;
                }
                job.AndroidUser = result.User;
            }
            if (files.Obbs.Count > 0)
            {
                job.State = Stage.Obb;
                job.Note = "正在核验扩展资源";
                changed();
                if (await client.VersionAsync(d,package,ct) != info.VersionCode)
                    throw new InvalidDataException("设备当前版本与资源版本不匹配，请检查应用");
                var progress = new Progress<(string File, long Done, long Total)>(value =>
                {
                    if (job.State != Stage.Obb) return;
                    job.Progress = value.Total > 0 ? value.Done * 100.0 / value.Total : 0;
                    job.Note = $"{value.File}   {value.Done / 1048576d:0.0} / {value.Total / 1048576d:0.0} MB";
                    changed();
                });
                await client.TransferObbAsync(d,package,job.AndroidUser,files.Obbs.Values.ToArray(),
                    name => confirm("替换 OBB 文件",d + "\n" + package + "\n\n" + name +
                        "\n\n设备上的同名资源内容不同。替换后原文件将被覆盖。是否继续？"),
                    (file,n,size)=>((IProgress<(string,long,long)>)progress).Report((file,n,size)),ct);
            }
            queue.Finish(job,Stage.Done,files.Obbs.Count > 0 ? "应用和 OBB 资源已就绪" : "已安装到 " + d.DisplayName);
        }
        catch (Exception e)
        {
            if (job.Installed) queue.Pause(job,"应用已安装，资源未就绪。"+e.Message);
            else if (e is AdbException { Disconnected: true, Uninstalled: false }) queue.Pause(job,e.Message);
            else queue.Finish(job,Stage.Failed,e.Message);
        }
        finally
        {
            BuildSnapshot.RemoveDirectory(scratch);
            if (job.Finished || job.State == Stage.ResourceFailed) record(job);
            if (!ct.IsCancellationRequested) Pump(client,ct);
        }
    }
}
