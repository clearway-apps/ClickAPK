"""Build and verify the two Windows releases. Run from any directory with Python 3.9+."""
import argparse
import base64
import hashlib
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT.parent / "dist" / "windows"
VERSION = "1.0.0"
URL = "https://dl.google.com/android/repository/platform-tools_r37.0.3-win.zip"
CHECKSUM = "89d108360a3bf2924d3bea837239edaccc22fd6ff5befd3787c4348a9fe4f09d"
ADB_FILES = ("adb.exe", "AdbWinApi.dll", "AdbWinUsbApi.dll", "NOTICE.txt", "source.properties")
MANAGED = ("ClickAPK.exe", "ClickAPK.exe.config", "ClickAPK.ico",
           "ClickAPK.Core.dll", "ClickAPK.Adb.dll", "ClickAPK.Packages.dll",
           "SkiaSharp.dll", "System.Buffers.dll", "System.Memory.dll",
           "System.Numerics.Vectors.dll", "System.Runtime.CompilerServices.Unsafe.dll",
           "x64/libSkiaSharp.dll", "licenses/SkiaSharp.txt", "licenses/SkiaSharp-third-party.txt")

def run(*args):
    print("+", " ".join(str(s) for s in args), flush=True)
    subprocess.run(list(map(str,args)),cwd=ROOT,check=True)

def digest(path):
    h=hashlib.sha256()
    with path.open("rb") as fd:
        for chunk in iter(lambda:fd.read(1024*1024), b""):
            h.update(chunk)
    return h.hexdigest()

def platform_tools(file, stage):
    if not file.is_file():
        if file != ROOT / ".deps" / Path(URL).name:
            raise FileNotFoundError(file)
        file.parent.mkdir(exist_ok=True)
        with urllib.request.urlopen(URL, timeout=90) as remote, file.open("wb") as dest:
            shutil.copyfileobj(remote, dest)
    if digest(file) != CHECKSUM:
        raise RuntimeError("Wrong Platform-Tools ZIP or corrupt content: " + str(file))
    (stage/"adb").mkdir()
    with zipfile.ZipFile(file) as z:
        for name in ADB_FILES:
            (stage/"adb"/name).write_bytes(z.read("platform-tools/"+name))

def check_arch(file, arch):
    data=file.read_bytes()
    start=struct.unpack_from("<I",data,60)[0]
    if data[:2]!=b"MZ" or data[start:start+4]!=b"PE\0\0" or struct.unpack_from("<H",data,start+4)[0]!=arch:
        raise ValueError("Unexpected PE type: "+str(file))

def build_and_test():
    run("dotnet","build","ClickAPK.sln","-c","Release","-p:ShouldIncludeNativeSkiaSharp=false","-p:Version="+VERSION)
    for name in ("Core","Adb","Packages","Flow"):
        run("dotnet","run","--project",f"tests/{name}/{name}.Tests.csproj","-c","Release","--no-build")
    worker=ROOT/"src/Inspect/bin/Release/net8.0/ClickAPK.Inspect.dll"
    for name in ("fixture.apk","fixture.apks"):
        data=subprocess.check_output(["dotnet",str(worker),"--shell",str(ROOT/"tests/Packages/Fixtures"/name)])
        parts=data.decode("utf-8").splitlines()
        if len(parts)!=7 or parts[1]!="dev.clickapk.fixture" or parts[3]!="42" or not base64.b64decode(parts[6]).startswith(b"\x89PNG"):
            raise ValueError("Invalid shell preview payload for "+name)
    obb = subprocess.check_output(["dotnet",str(worker),"--shell",str(ROOT/"tests/Packages/Fixtures/fixture.xapk")])
    if obb.decode("utf-8").splitlines()[1:4] != ["dev.clickapk.obbfixture", "4.2", "42"]:
        raise ValueError("Invalid shell metadata for the XAPK fixture")
    print("OK: shell metadata protocol for APK, APKS and XAPK.")

def copy(path,stage,relative):
    dest = stage/relative
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path/relative,dest)

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--platform-tools",type=Path,default=ROOT/".deps"/Path(URL).name,
                        help="Unmodified Google Windows platform-tools_r37.0.3-win.zip")
    parser.add_argument("--test-only",action="store_true")
    options=parser.parse_args()
    build_and_test()
    if options.test_only:
        return
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as temp:
        temp=Path(temp)
        stage=temp/"ClickAPK"
        portable=temp/"ClickAPK-Portable-x64.zip"
        installer=temp/"ClickAPK-Setup-x64.exe"
        (stage/"licenses").mkdir(parents=True)
        for name in MANAGED:
            copy(ROOT/"src/Desktop/bin/Release/net48",stage,name)
        for name in ("ClickAPK.Inspect.exe","ClickAPK.Inspect.exe.config"):
            copy(ROOT/"src/Inspect/bin/Release/net48",stage,name)
        for notice in (ROOT/"build/notices").glob("*.txt"):
            shutil.copy2(notice,stage/"licenses")
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            copy(ROOT.parent,stage/"licenses",name)
        shutil.copy2(ROOT/"使用说明.txt",stage)
        platform_tools(options.platform_tools,stage)
        for f in ("ClickAPK.exe","ClickAPK.Inspect.exe","x64/libSkiaSharp.dll"):
            check_arch(stage/f,0x8664)
        for f in ADB_FILES[:3]:
            check_arch(stage/"adb"/f,0x14c)
        with zipfile.ZipFile(portable,"w",zipfile.ZIP_DEFLATED,compresslevel=8) as zipout:
            for item in sorted(stage.rglob("*")):
                if item.is_file():
                    zipout.write(item,item.relative_to(temp).as_posix())
        with zipfile.ZipFile(portable) as z:
            if z.testzip() or any(n.endswith((".installed",".Shell.dll",".pdb",".dylib")) for n in z.namelist()):
                raise ValueError("Unexpected or damaged portable payload")
        if os.name=="nt":
            run("powershell.exe","-NoProfile","-File","packaging/build-installer.ps1",stage,installer,VERSION)
        else:
            run("bash","packaging/build-installer.sh",stage,installer,VERSION)
        check_arch(installer,0x14c) # NSIS uses an x86 bootstrap with an x64 platform guard.
        report=""
        for item in (portable,installer):
            report+=digest(item)+"  "+item.name+"\n"
        kit = temp/"ClickAPK-Windows-Tests.zip"
        test_host = temp/"ShellSmoke.exe"
        if os.name == "nt":
            run("cl.exe","/nologo","/EHsc","/std:c++17","/utf-8","/O2","/MT","/DUNICODE","/D_UNICODE",
                "src/Shell/tests/Smoke.cpp","/Fo:"+str(temp/"Smoke.obj"),"/Fe:"+str(test_host),"/link","/MACHINE:X64",
                "Shlwapi.lib","Ole32.lib","Uuid.lib","Shell32.lib","Gdi32.lib","User32.lib")
        else:
            run(os.environ.get("CXX","x86_64-w64-mingw32-clang++"),"-std=c++17","-O2","-static","-s","-municode",
                "src/Shell/tests/Smoke.cpp","-lshlwapi","-lole32","-luuid","-lshell32","-lgdi32","-luser32","-o",test_host)
        check_arch(test_host,0x8664)
        with zipfile.ZipFile(kit,"w",zipfile.ZIP_DEFLATED) as z:
            z.write(test_host,"ClickAPK-Tests/ShellSmoke.exe")
            for name in ("packaging/test-shell.ps1","packaging/test-installer.ps1","packaging/test-portable.ps1",
                         "tests/Packages/Fixtures/fixture.apk","tests/Packages/Fixtures/fixture.apks",
                         "tests/Packages/Fixtures/fixture.xapk","tests/验收说明.txt","build/notices/llvm.txt"):
                z.write(ROOT/name,"ClickAPK-Tests/"+name)
        report+=digest(kit)+"  "+kit.name+"\n"
        for item in (portable,installer,kit):
            os.replace(item,OUT/item.name)
        (OUT/"SHA256SUMS.txt").write_text(report,encoding="ascii")
        print(report)
if __name__=="__main__":
    main()
