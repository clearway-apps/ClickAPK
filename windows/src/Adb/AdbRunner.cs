using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using static ClickAPK.Localization;

namespace ClickAPK.Adb;

internal sealed class CommandResult
{
    internal CommandResult(int exitCode, string output, string error = "")
    {
        ExitCode = exitCode;
        Output = output.Trim();
        Error = error.Trim();
    }

    public int ExitCode { get; }
    public string Output { get; }
    public string Error { get; }
    public string Combined => Output.Length == 0 ? Error : Error.Length == 0 ? Output : Output + "\n" + Error;
}

internal interface IAdbRunner
{
    Task<CommandResult> RunAsync(string[] args, int seconds, CancellationToken ct, string? input = null);
}

// Only start the resolved client by absolute path. Never invoke a local command
// interpreter or terminate a shared ADB server on timeout or cancellation.
internal sealed class AdbRunner : IAdbRunner
{
    private readonly string _path;
    public AdbRunner(string path) => _path = path;

    // net48 has no ProcessStartInfo.ArgumentList. Escape using the MS C-runtime
    // rules, including a backslash before a closing quote.
    internal static string Quote(string value)
    {
        if (value.IndexOf('\0') >= 0) throw new ArgumentException(T("参数中不能包含空字符", "Arguments cannot contain null characters."));
        var result = new StringBuilder("\"");
        int slashes = 0;
        foreach (char ch in value)
        {
            if (ch == '\\') { slashes++; continue; }
            if (ch == '"') result.Append('\\', slashes * 2 + 1);
            else result.Append('\\', slashes);
            result.Append(ch);
            slashes = 0;
        }
        return result.Append('\\', slashes * 2).Append('"').ToString();
    }

    // Drain both pipes concurrently, even if adb produces excessive output.
    // Keep the start (version information) and the final error.
    private static async Task<string> ReadAsync(StreamReader input)
    {
        const int limit = 262144;
        var buffer = new char[4096];
        var text = new StringBuilder();
        int count;
        while ((count = await input.ReadAsync(buffer, 0, buffer.Length).ConfigureAwait(false)) > 0)
        {
            text.Append(buffer, 0, count);
            if (text.Length > limit) text.Remove(limit / 2, limit / 4);
        }
        return text.ToString();
    }

    public Task<CommandResult> RunAsync(string[] args, int seconds, CancellationToken ct, string? input = null)
    {
        return Task.Run(async () =>
        {
            ct.ThrowIfCancellationRequested();
            using var process = new Process();
            process.StartInfo = new ProcessStartInfo
            {
                FileName = _path,
                WorkingDirectory = Path.GetDirectoryName(_path)!,
                Arguments = string.Join(" ", args.Select(Quote)),
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };

            try
            {
                process.Start();
                using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token, ct);
                using var stop = linked.Token.Register(() =>
                {
                    try { if (!process.HasExited) process.Kill(); }
                    catch (InvalidOperationException) { }
                    catch (Win32Exception) { }
                });
                using var stdout = process.StandardOutput;
                using var stderr = process.StandardError;
                var output = ReadAsync(stdout);
                var error = ReadAsync(stderr);
                try
                {
                    // Pairing codes travel over stdin, not in the process list.
                    if (input != null)
                    {
                        byte[] data = Encoding.UTF8.GetBytes(input + "\n");
                        await process.StandardInput.BaseStream.WriteAsync(data, 0, data.Length).ConfigureAwait(false);
                    }
                    process.StandardInput.Close();
                }
                catch (IOException) { /* child already reported the error */ }

                bool exited = process.WaitForExit(checked((seconds + 1) * 1000));
                ct.ThrowIfCancellationRequested();
                if (!exited || deadline.IsCancellationRequested)
                    throw new AdbException(T("ADB 操作超时，结果未知。请检查设备连接与手机上的确认弹窗", "ADB timed out. The result is unknown. Check the connection and any prompts on your phone."), true);
                var drain = Task.WhenAll(output, error);
                if (await Task.WhenAny(drain, Task.Delay(3000, ct)).ConfigureAwait(false) != drain)
                {
                    ct.ThrowIfCancellationRequested();
                    throw new AdbException(T("读取 ADB 输出超时，结果未知，请重新确认设备", "Timed out reading ADB output. The result is unknown. Check the device again."), true);
                }
                string[] text = await drain.ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();
                return new CommandResult(process.ExitCode, text[0], text[1]);
            }
            catch (Exception ex) when (ex is Win32Exception || ex is IOException || ex is InvalidOperationException)
            {
                ct.ThrowIfCancellationRequested();
                throw new AdbException(T("无法运行 ADB，请检查路径与配套 DLL：", "Could not run ADB. Check the path and required DLLs. ") + ex.Message, false, ex);
            }
        }, ct);
    }
}
