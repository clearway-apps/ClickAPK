using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace ClickAPK.Desktop;

/// Both desktops use the same stable GitHub release. Release notes and
/// browser_download_url fields are untrusted and never used as executable paths.
internal sealed class AppUpdate
{
    const string Repository = "clearway-apps/ClickAPK";
    const string Checksums = "SHA256SUMS";
    const int MaxPackage = 256 * 1024 * 1024;
    static readonly Uri Latest = new($"https://api.github.com/repos/{Repository}/releases/latest");

    [DataContract]
    sealed class Asset
    {
        [DataMember(Name="name")] public string Name { get; set; }
        [DataMember(Name="state")] public string State { get; set; }
        [DataMember(Name="size")] public long Size { get; set; }
        [DataMember(Name="digest")] public string Digest { get; set; }
    }

    [DataContract]
    sealed class Release
    {
        [DataMember(Name="tag_name", IsRequired=true)] public string Tag { get; set; }
        [DataMember(Name="draft", IsRequired=true)] public bool Draft { get; set; }
        [DataMember(Name="prerelease", IsRequired=true)] public bool Prerelease { get; set; }
        [DataMember(Name="assets")] public Asset[] Assets { get; set; }
        [DataMember(Name="published_at")] public string Published { get; set; }
    }

    readonly Asset package, sums;
    readonly Uri download;
    public string Version { get; }
    public DateTimeOffset Published { get; }
    public string Filename => package.Name;
    public long Size => package.Size;

    AppUpdate(Release release, Version version, bool installed)
    {
        Version = version.ToString();
        download = new Uri($"https://github.com/{Repository}/releases/download/{release.Tag}/");
        var suffix = installed ? "setup.exe" : "portable.zip";
        package = Find($"ClickAPK-{Version}-windows-x64-{suffix}", MaxPackage);
        sums = Find(Checksums, 64 * 1024);
        if (!DateTimeOffset.TryParse(release.Published, CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal, out var date)) throw new InvalidDataException();
        Published = date;

        Asset Find(string name, int maximum)
        {
            var matches = release.Assets?.Where(a => a?.Name == name).ToArray();
            if (matches?.Length != 1 || matches[0].State != "uploaded" ||
                matches[0].Size <= 0 || matches[0].Size > maximum) throw new InvalidDataException();
            return matches[0];
        }
    }

    public static HttpClient CreateClient() => new(new HttpClientHandler
    {
        AllowAutoRedirect = false, UseCookies = false
    });

    // The helper can't delete its own executable on Windows. Reclaim it and
    // abandoned transfers only in old, app-owned directories. Never recurse.
    internal static void RemoveExpired(string cache)
    {
        try
        {
            var root = new DirectoryInfo(cache);
            // The system-supplied LocalAppData path itself may be redirected.
            foreach (var folder in new[]{root, root.Parent, root.Parent?.Parent})
                if (folder == null || !folder.Exists || (folder.Attributes & FileAttributes.ReparsePoint) != 0) return;
            foreach (var item in root.EnumerateDirectories())
            {
                if (!Guid.TryParseExact(item.Name, "N", out _) || (item.Attributes & FileAttributes.ReparsePoint) != 0 ||
                    item.LastWriteTimeUtc > DateTime.UtcNow.AddHours(-24)) continue;
                foreach (var f in item.EnumerateFiles())
                {
                    if ((f.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    if (f.Name == "ClickAPK.Updater.exe" || Regex.IsMatch(f.Name,
                        @"\AClickAPK-[0-9]+\.[0-9]+\.[0-9]+-windows-x64-(?:setup\.exe|portable\.zip)(?:\.part)?\z"))
                        f.Delete();
                }
                if (!item.EnumerateFileSystemInfos().Any()) item.Delete();
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    public static async Task<AppUpdate> CheckAsync(HttpClient client, Version current, bool installed, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(15));
        using var data = new MemoryStream();
        await Fetch(client, Latest, data, 2 * 1024 * 1024, null, timeout.Token).ConfigureAwait(false);
        data.Position = 0;
        var release = (Release)new DataContractJsonSerializer(typeof(Release)).ReadObject(data);
        ct.ThrowIfCancellationRequested();
        if (release == null || release.Draft || release.Prerelease || release.Tag == null ||
            !release.Tag.StartsWith("v", StringComparison.Ordinal) ||
            !System.Version.TryParse(release.Tag.Substring(1), out var version) ||
            version.Build < 0 || version.Revision >= 0 || $"v{version}" != release.Tag)
            throw new InvalidDataException();

        // Earlier stable releases only shipped a Mac image. Check the version
        // before requiring a Windows package from a newer release.
        if (version <= new Version(current.Major, current.Minor, current.Build)) return null;
        return new AppUpdate(release, version, installed);
    }

    public async Task<string> DownloadAsync(HttpClient client, string directory, IProgress<int> progress, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromMinutes(5));
        var token = timeout.Token;
        using var manifest = new MemoryStream();
        await Fetch(client, new Uri(download, Checksums), manifest, sums.Size, null, token).ConfigureAwait(false);
        if (manifest.Length != sums.Size) throw new InvalidDataException();
        manifest.Position = 0;
        if (sums.Digest != null && sums.Digest != "sha256:" + Hash(manifest)) throw new InvalidDataException();
        var expected = ParseManifest(Encoding.ASCII.GetString(manifest.ToArray()), Filename);
        if (package.Digest != null && package.Digest != "sha256:" + expected) throw new InvalidDataException();

        Directory.CreateDirectory(directory);
        var path = Path.Combine(directory, Filename);
        var temp = path + ".part";
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None, 65536, true))
            {
                // Retry one interrupted transfer in the same private, open file.
                // A 200 reply to Range starts over. Never append an unverified range.
                for (int attempt = 0; ; attempt++)
                {
                    try
                    {
                        await Fetch(client, new Uri(download, Filename), file, Size, progress, token).ConfigureAwait(false);
                        if (file.Length == Size) break;
                        throw new EndOfStreamException();
                    }
                    catch (Exception e) when (attempt == 0 && file.Length > 0 && file.Length < Size &&
                        (e is IOException || e is HttpRequestException) && !token.IsCancellationRequested) { }
                }
                file.Position = 0;
                if (Hash(file) != expected) throw new InvalidDataException();
            }
            token.ThrowIfCancellationRequested();
            File.Move(temp, path);
            return expected;
        }
        finally { File.Delete(temp); }
    }

    static string Hash(Stream input)
    {
        using var sha = SHA256.Create();
        return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "").ToLowerInvariant();
    }

    internal static string ParseManifest(string text, string filename)
    {
        string result = null;
        using var lines = new StringReader(text);
        while (lines.ReadLine() is string line)
        {
            var match = Regex.Match(line, @"\A([a-fA-F0-9]{64})  ([A-Za-z0-9_.-]+)\z");
            if (!match.Success) throw new InvalidDataException();
            if (match.Groups[2].Value != filename) continue;
            if (result != null) throw new InvalidDataException();
            result = match.Groups[1].Value.ToLowerInvariant();
        }
        return result ?? throw new InvalidDataException();
    }

    static async Task Fetch(HttpClient client, Uri url, Stream output, long limit, IProgress<int> progress, CancellationToken token)
    {
        for (int redirects = 0; ; redirects++)
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd("ClickAPK");
            if (url == Latest) request.Headers.Accept.ParseAdd("application/vnd.github+json");
            long offset = output.Length;
            if (offset > 0) request.Headers.Range = new RangeHeaderValue(offset, null);
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308)
            {
                var next = response.Headers.Location;
                if (url == Latest || redirects >= 3 || next == null || !next.IsAbsoluteUri ||
                    next.Scheme != Uri.UriSchemeHttps || !next.IsDefaultPort || next.UserInfo != "" ||
                    next.Host is not ("release-assets.githubusercontent.com" or "objects.githubusercontent.com" or
                                     "github-releases.githubusercontent.com")) throw new InvalidDataException();
                url = next;
                continue;
            }
            response.EnsureSuccessStatusCode();
            using var abort = token.Register(response.Dispose);
            if (response.StatusCode == HttpStatusCode.OK)
            {
                output.SetLength(0);
                offset = 0;
            }
            else
            {
                var range = response.Content.Headers.ContentRange;
                if (response.StatusCode != HttpStatusCode.PartialContent || offset == 0 ||
                    range?.Unit != "bytes" || range.From != offset || range.To != limit - 1 || range.Length != limit)
                    throw new InvalidDataException();
            }
            if (response.Content.Headers.ContentLength > limit - offset) throw new InvalidDataException();
            using var input = await response.Content.ReadAsStreamAsync().ConfigureAwait(false);
            byte[] buffer = new byte[65536];
            int count, last = -1;
            while ((count = await input.ReadAsync(buffer, 0, buffer.Length, token).ConfigureAwait(false)) > 0)
            {
                if (output.Position + count > limit) throw new InvalidDataException();
                await output.WriteAsync(buffer, 0, count, token).ConfigureAwait(false);
                var percentage = (int)(output.Position * 100 / limit);
                if (percentage != last) progress?.Report(last = percentage);
            }
            token.ThrowIfCancellationRequested();
            return;
        }
    }
}
