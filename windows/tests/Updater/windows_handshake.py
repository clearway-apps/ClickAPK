"""Run the net48 helper against disposable desktop stand-ins, without ADB or live installs."""

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "src/Updater/bin/Release/net48/ClickAPK.Updater.exe"
COMPILER = Path(os.environ["SystemRoot"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
PROBE = """
using System;
using System.IO;
using System.Threading;
[assembly:System.Reflection.AssemblyVersion("VERSION")]
class Desktop {
    static void Main() {
        var name = Environment.GetEnvironmentVariable("CLICKAPK_UPDATE_READY");
        if (name == null) { Console.WriteLine("LIVE"); Console.ReadLine(); return; }
        using (var ready = EventWaitHandle.OpenExisting(name)) {
            File.WriteAllText("started.txt", "VERSION");
            ready.Set();
            Thread.Sleep(1000);
        }
    }
}
"""


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fixture(directory, version):
    directory.mkdir()
    source = directory.parent / "probe.cs"
    source.write_text(PROBE.replace("VERSION", version), encoding="ascii")
    subprocess.run([COMPILER, "/nologo", "/platform:x64", "/out:" + str(directory / "ClickAPK.exe"),
                    str(source)], check=True)
    shutil.copyfile(HELPER, directory / HELPER.name)
    for name in ("ClickAPK.Inspect.exe", "ClickAPK.Core.dll", "adb/adb.exe"):
        path = directory / name
        path.parent.mkdir(exist_ok=True)
        path.write_bytes(b"fixture")
    manifest = "".join(f"{digest(p)}  {p.relative_to(directory).as_posix()}\n"
                       for p in directory.rglob("*") if p.is_file())
    (directory / "ClickAPK.files").write_bytes(manifest.encode("utf-8"))


def check(directory, work):
    old = directory / "old"
    new = directory / "new"
    fixture(old, "1.0.0")
    fixture(new, "1.1.0")
    asset = work / "ClickAPK-1.1.0-windows-x64-portable.zip"
    with zipfile.ZipFile(asset, "w") as z:
        for path in new.rglob("*"):
            if path.is_file():
                z.write(path, "ClickAPK/" + path.relative_to(new).as_posix())
    helper = work / HELPER.name
    shutil.copyfile(HELPER, helper)
    with subprocess.Popen([old / "ClickAPK.exe"], cwd=old, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as desktop:
        try:
            if desktop.stdout.readline().strip() != b"LIVE":
                raise RuntimeError("The old desktop probe did not start")
            command = [helper, str(desktop.pid), digest(asset), "1.1.0", "portable", "en", work.name]
            for proceed in (False, True):
                with subprocess.Popen(command, cwd=work, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      creationflags=subprocess.CREATE_NO_WINDOW) as updater:
                    watchdog = threading.Timer(45, updater.kill)
                    watchdog.start()
                    try:
                        line = updater.stdout.readline().strip()
                        if line != b"READY":
                            raise RuntimeError(f"Updater did not signal readiness: {line!r}")
                        if proceed:
                            updater.stdin.write(b"GO\n")
                            updater.stdin.flush()
                            desktop.stdin.close()
                        updater.stdin.close()
                        code = updater.wait(timeout=50)
                        if code != (0 if proceed else 1):
                            raise RuntimeError(f"Unexpected updater result: {code}, GO={proceed}")
                    finally:
                        watchdog.cancel()
        finally:
            desktop.stdin.close()
    if (old / "started.txt").read_text() != "1.1.0" or asset.exists():
        raise RuntimeError("New version did not start in place or the download was not cleaned up")
    # The probe stays alive briefly so the updater can observe the startup signal.
    time.sleep(1.5)


if __name__ == "__main__":
    cache = Path(os.environ["LOCALAPPDATA"]) / "ClickAPK/Updates/Portable" / uuid.uuid4().hex
    cache.mkdir(parents=True)
    try:
        with tempfile.TemporaryDirectory(prefix="ClickAPK handoff ") as temp:
            check(Path(temp), cache)
    finally:
        shutil.rmtree(cache)
    print("PASS Windows updater readiness, cancelled handoff, GO, process exit and restart handshake")
