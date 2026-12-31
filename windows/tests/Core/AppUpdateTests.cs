using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using ClickAPK.Desktop;

static class AppUpdateTests
{
    sealed class Fake(Func<HttpRequestMessage, HttpResponseMessage> reply) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            return Task.FromResult(reply(request));
        }
    }

    public static async Task Run(Action<bool,string> check, bool probe)
    {
        const string version = "1.10.0";
        const string prefix = "ClickAPK-" + version + "-windows-x64-";
        const string setup = prefix + "setup.exe", zip = prefix + "portable.zip", sum = "SHA256SUMS";
        const string arm = "ClickAPK-" + version + "-macos-arm64.dmg", intel = "ClickAPK-" + version + "-macos-x86_64.dmg";
        var content = Encoding.UTF8.GetBytes("ClickAPK package");
        var hash = Convert.ToHexString(SHA256.HashData(content)).ToLowerInvariant();
        var otherHash = new string('a',64);
        var manifest = $"{otherHash}  {arm}\n{otherHash}  {intel}\n{hash}  {zip}\n{otherHash}  {setup}\n";
        object Release(string tag, bool draft=false, bool prerelease=false, int size=16, string[] files=null) => new
        {
            tag_name=tag, draft, prerelease,
            published_at="2026-12-29T16:36:29Z",
            assets = (files ?? new[]{arm, intel, setup, zip, sum}).Select(name => new
            {
                name, size = name == sum ? manifest.Length : size, state="uploaded",
                browser_download_url="http://untrusted.invalid/file"
            })
        };
        HttpResponseMessage Ok(string text) => new(HttpStatusCode.OK) { Content = new StringContent(text) };
        HttpResponseMessage Redirect(string destination) => new(HttpStatusCode.Redirect)
        {
            Headers = { Location = new Uri(destination) }
        };
        HttpClient Latest(object metadata) => new(new Fake(r =>
        {
            if (r.RequestUri.AbsoluteUri != "https://api.github.com/repos/clearway-apps/ClickAPK/releases/latest")
                throw new Exception("Unexpected release endpoint");
            return Ok(JsonSerializer.Serialize(metadata));
        }));
        using var releases = Latest(Release("v" + version));
        Task<AppUpdate> Select(bool installed, string local="1.2.0") =>
            AppUpdate.CheckAsync(releases, new Version(local), installed, default);
        var portable = await Select(false);
        check(portable.Version == version && portable.Filename == zip && portable.Size == content.Length &&
              (await Select(true)).Filename == setup, "select Windows assets from the shared stable release by install mode");
        check(await Select(true, "1.10.0.0") == null && await Select(false, "1.11.0") == null,
            "no identical or older update");
        async Task Reject(Func<Task> action, string label)
        {
            try { await action(); }
            catch (InvalidDataException) { check(true,label); return; }
            throw new Exception("Expected invalid data: " + label);
        }
        using var macOnly = Latest(Release("v1.2.0", files:new[]{"ClickAPK-1.2.0-macos-arm64.dmg",sum}));
        check(await AppUpdate.CheckAsync(macOnly, new Version(1,3,0), true, default) == null &&
              await AppUpdate.CheckAsync(macOnly, new Version(1,2,0), false, default) == null,
              "previous Mac-only release does not trigger Windows downloads");
        foreach (var invalid in new[] {
            Release("v1.10.0",draft:true), Release("v1.10.0",prerelease:true), Release("v1.10.0-windows"),
            Release("v01.10.0"), Release("v1.10"), Release("v1.10.0.1"), Release("v1.10.0/../setup"),
            Release("1.10.0"), Release("v1.10.0",files:new[]{arm, intel, setup, sum}),
            Release("v1.10.0",files:new[]{zip, zip, sum}), Release("v1.10.0",files:new[]{zip,"SHA256SUMS.txt"})
        })
        {
            using var client = Latest(invalid);
            await Reject(() => AppUpdate.CheckAsync(client,new Version(1,3,0),false,default),
                "reject unexpected stable release tag, channel or asset set");
        }
        using var huge = Latest(Release("v1.10.0", size:256 * 1024 * 1024 + 1));
        await Reject(() => AppUpdate.CheckAsync(huge, new Version(1,2,0), false, default),
            "refuse oversized update before download");
        using var moved = new HttpClient(new Fake(r => Redirect("https://release-assets.githubusercontent.com/image")));
        await Reject(() => AppUpdate.CheckAsync(moved, new Version(1,2,0), false, default),
            "reject redirects for release metadata");

        check(AppUpdate.ParseManifest(manifest.Replace("\n","\r\n"), zip) == hash &&
              AppUpdate.ParseManifest(manifest, setup) == otherHash, "exact Windows entries in shared four-package manifest");
        foreach (var bad in new[]{manifest + manifest, manifest.Replace(zip,"another.zip"),manifest.ToUpperInvariant(),
                                manifest.Replace(hash,hash.Substring(1)),manifest.Replace(zip,"../" + zip)})
            await Reject(() => Task.FromResult(AppUpdate.ParseManifest(bad, zip)), "reject ambiguous or invalid checksum entry");

        var directory = Directory.CreateTempSubdirectory("clickapk-update-tests-").FullName;
        try
        {
            var old = Directory.CreateDirectory(Path.Combine(directory,Guid.NewGuid().ToString("N")));
            var helper = Path.Combine(old.FullName, "ClickAPK.Updater.exe");
            var userFile = Path.Combine(old.FullName, "user.txt");
            File.WriteAllText(helper, "old");
            File.WriteAllText(userFile, "keep");
            old.LastWriteTimeUtc = DateTime.UtcNow.AddDays(-2);
            AppUpdate.RemoveExpired(directory);
            check(!File.Exists(helper) && File.Exists(userFile), "clean only old private updater files");
            var start = "https://github.com/clearway-apps/ClickAPK/releases/download/v1.10.0/";
            var path = Path.Combine(directory, zip);
            int calls=0;
            using var resume = new HttpClient(new Fake(r =>
            {
                var url = r.RequestUri.AbsoluteUri;
                if (url == start + sum) return Ok(manifest);
                if (url == start + zip) return Redirect("https://release-assets.githubusercontent.com/ClickAPK");
                if (url != "https://release-assets.githubusercontent.com/ClickAPK") throw new Exception("Unexpected URL");
                if (++calls == 1) return new(HttpStatusCode.OK) { Content = new ByteArrayContent(content[..4]) };
                check(r.Headers.Range?.Ranges.Single().From == 4, "resume partial download at verified byte offset");
                var tail = new ByteArrayContent(content[4..]);
                tail.Headers.ContentRange = new ContentRangeHeaderValue(4,content.Length-1,content.Length);
                return new(HttpStatusCode.PartialContent) { Content = tail };
            }));
            check(await portable.DownloadAsync(resume,directory,null, default) == hash &&
                File.ReadAllBytes(path).SequenceEqual(content) && calls == 2, "verify full resumed package before staging");
            File.Delete(path);
            using var wrongRange = new HttpClient(new Fake(r =>
            {
                if (r.RequestUri.AbsoluteUri == start + sum) return Ok(manifest);
                if (r.Headers.Range == null) return Ok("Clic");
                var tail = new ByteArrayContent(content[4..]);
                tail.Headers.ContentRange = new ContentRangeHeaderValue(5, content.Length-1, content.Length);
                return new(HttpStatusCode.PartialContent) { Content = tail };
            }));
            await Reject(() => portable.DownloadAsync(wrongRange,directory,null,default),
                "resume refuses an incorrect Content-Range");
            using var restarted = new HttpClient(new Fake(r =>
            {
                if (r.RequestUri.AbsoluteUri == start + sum) return Ok(manifest);
                return r.Headers.Range == null ? Ok("Clic") : Ok("ClickAPK package");
            }));
            check(await portable.DownloadAsync(restarted,directory,null,default) == hash,
                "HTTP 200 on retry replaces the partial payload");
            File.Delete(path);
            foreach (var target in new[]{"http://release-assets.githubusercontent.com/foo",
                "https://release-assets.githubusercontent.com.invalid/foo","https://evil@objects.githubusercontent.com/foo"})
            {
                using var invalid = new HttpClient(new Fake(r => Redirect(target)));
                await Reject(() => portable.DownloadAsync(invalid,directory,null,default), "reject unsafe asset redirect");
            }
            foreach (var broken in new[]{content.Reverse().ToArray(),content.Append((byte)0).ToArray()})
            {
                using var corrupt = new HttpClient(new Fake(r => r.RequestUri.AbsoluteUri == start+sum ? Ok(manifest) :
                    new(HttpStatusCode.OK) { Content = new ByteArrayContent(broken) }));
                await Reject(() => portable.DownloadAsync(corrupt,directory,null,default), "reject corrupted or oversized payload");
                check(!Directory.EnumerateFiles(directory).Any(), "remove unverified download");
            }
            using var cancelled = new CancellationTokenSource();
            using var cancel = new HttpClient(new Fake(r =>
            {
                if (r.RequestUri.AbsoluteUri == start+sum) return Ok(manifest);
                cancelled.Cancel();
                return Ok("interrupted");
            }));
            try
            {
                await portable.DownloadAsync(cancel,directory,null,cancelled.Token);
                throw new Exception("Expected cancellation");
            }
            catch (OperationCanceledException)
            {
                check(!Directory.EnumerateFiles(directory).Any(), "cancel leaves no package");
            }
            // Opt-in only. Fetch both real distribution types as an older version.
            // Never open or execute the downloaded files.
            if (probe)
            {
                using var live = AppUpdate.CreateClient();
                foreach (bool installed in new[]{ false,true })
                {
                    var release = await AppUpdate.CheckAsync(live,new Version(0,0,0),installed,default);
                    var actual = await release.DownloadAsync(live,directory,null,default);
                    check(actual.Length == 64, $"GitHub Release verified {release.Filename} SHA256 {actual}");
                }
            }
        }
        finally { Directory.Delete(directory, true); }
    }
}
