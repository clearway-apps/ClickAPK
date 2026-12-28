"""Inspect the built NSIS installer and compare it with the portable ZIP without executing either."""
import argparse
import hashlib
import lzma
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import uuid
import zipfile

IDS = (
    "{C6CD92F4-AC12-4F3F-A760-F400DAC23ED6}",
    "{856B9881-F122-4B75-9FA2-BC0E272C0CB2}",
    "{44D590DA-8690-4662-90F1-7233B09A3B92}",
)
HANDLERS = (
    "IconHandler",
    "{E357FCCD-A995-4576-B01F-234630154E96}",
    "{8895B1C6-B41F-4C1C-A562-0D564250836F}",
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check_header(installer):
    # ClickAPK.nsi specifies NSIS 3 Unicode, solid LZMA, no BCJ filter.
    # Read the first block only. A different compressor requires updating this check.
    first = installer.find(b"\xef\xbe\xad\xdeNullsoftInst") - 4
    require(first > 0, "NSIS signature missing")
    length = struct.unpack_from("<I", installer, first + 20)[0]
    require(0 < length < 8 * 1024**2, "Unexpected NSIS header size")
    pos = first + 28
    properties, size = struct.unpack_from("<BI", installer, pos)
    require(size <= 64 * 1024**2, "Unexpected dictionary size")
    options = dict(id=lzma.FILTER_LZMA1, dict_size=size, lc=properties % 9,
                   lp=properties // 9 % 5, pb=properties // 45)
    block = lzma.LZMADecompressor(format=lzma.FORMAT_RAW, filters=[options]).decompress(
        installer[pos + 5:], max_length=length + 4)
    require(len(block) == length + 4 and struct.unpack_from("<I", block)[0] == length,
            "Invalid NSIS header")
    strings = block[4:].decode("utf-16le", errors="replace").split("\0")
    for item in IDS:
        require("Software\\Classes\\CLSID\\" + item + "\\InprocServer32" in strings,
                "Missing class " + item)
    for ext in ("apk", "apks", "xapk"):
        for handler in HANDLERS:
            key = f"Software\\Classes\\ClickAPK.{ext}\\shellex\\{handler}"
            require(key in strings, "Missing " + key)
        require(f"Software\\Classes\\.{ext}\\OpenWithProgids" in strings, "Missing Open With entry")
    for suffix in ('\\ClickAPK.exe" "%1"', '\\ClickAPK.installed',
                   '\\ClickAPK.Shell.dll', '\\PreviewHandlers', '\\Capabilities\\FileAssociations'):
        require(any(s.endswith(suffix) for s in strings), "Missing " + suffix)
    require(not any("userchoice" in s.lower() for s in strings), "Unexpected UserChoice reference")
    print("PASS NSIS registration strings, three COM classes and three file types")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, default=Path(__file__).resolve().parents[2] / "dist" / "windows",
                        help="Windows packages directory (default: <repository>/dist/windows)")
    parser.add_argument("--sevenzip", default=shutil.which("7zz") or shutil.which("7z"))
    opt = parser.parse_args()
    if not opt.sevenzip:
        parser.error("Specify --sevenzip /path/to/7zz or install 7-Zip")
    root = opt.dir.resolve()
    installer = root / "ClickAPK-Setup-x64.exe"
    portable = root / "ClickAPK-Portable-x64.zip"
    sums = (root / "SHA256SUMS.txt").read_text(encoding="ascii").splitlines()
    for file in (installer, portable):
        require(sha(file.read_bytes()) + "  " + file.name in sums, "Checksum mismatch for " + file.name)
        subprocess.run([opt.sevenzip, "t", str(file)], check=True, stdout=subprocess.DEVNULL)
    check_header(installer.read_bytes())
    with tempfile.TemporaryDirectory() as tmp, zipfile.ZipFile(portable) as z:
        subprocess.run([opt.sevenzip, "x", "-o" + tmp, str(installer)],
                       check=True, stdout=subprocess.DEVNULL)
        dlls = list(Path(tmp).rglob("ClickAPK.Shell.dll"))
        require(len(dlls) == 1, "Expected one shell handler DLL in setup")
        payload = dlls[0].parent
        dll = dlls[0].read_bytes()
        offset = struct.unpack_from("<I", dll, 60)[0]
        require(dll[offset:offset + 6] == b"PE\0\0\x64\x86", "Shell DLL must be x64")
        for clsid in IDS:
            require(uuid.UUID(clsid).bytes_le in dll, "Mismatched CLSID " + clsid)
        for name in (b"DllGetClassObject", b"DllCanUnloadNow"):
            require(name in dll, "Missing COM export")
        worker = (payload / "ClickAPK.Inspect.exe").read_bytes()
        require("--shell".encode("utf-16le") in worker and b"ClickAPK.Adb" not in worker,
                "Unexpected worker contract or dependency")
        require((Path(tmp) / "Uninstall.exe").exists(), "Missing uninstaller")
        common = {p.relative_to(payload).as_posix(): sha(p.read_bytes())
                  for p in payload.rglob("*") if p.is_file() and p != dlls[0]}
        portable_files = {p.split("/", 1)[1]: sha(z.read(p))
                          for p in z.namelist() if p.startswith("ClickAPK/") and not p.endswith("/")}
        require("ClickAPK.installed" not in common and common == portable_files, "Payload mismatch")
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            expected = sha((Path(__file__).resolve().parents[2] / name).read_bytes())
            require(common.get("licenses/" + name) == expected, "Missing or outdated " + name)
        require(len(portable_files) == len([p for p in z.namelist() if not p.endswith("/")]),
                "Unexpected portable file location")
        print(f"PASS checksums, installer-only x64 handler, identical {len(common)} common files")


if __name__ == "__main__":
    main()
