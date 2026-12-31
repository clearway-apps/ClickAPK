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
TIP_ID = "{9E9B163B-93AC-4A81-8CF2-77ABA0BBA581}"
TIP_TYPE = "{00021500-0000-0000-C000-000000000046}"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check_unsigned(path):
    # IMAGE_DIRECTORY_ENTRY_SECURITY (index 4) describes the embedded certificate
    # table. Check only ClickAPK files, preserving upstream signatures as supplied.
    data = path.read_bytes()
    pe = struct.unpack_from("<I", data, 60)[0]
    require(data[:2] == b"MZ" and data[pe:pe + 4] == b"PE\0\0", f"Invalid PE file: {path.name}")
    optional = pe + 24
    magic = struct.unpack_from("<H", data, optional)[0]
    require(magic in (0x10B, 0x20B), f"Invalid PE optional header: {path.name}")
    directories = optional + (96 if magic == 0x10B else 112)
    count = struct.unpack_from("<I", data, directories - 4)[0]
    require(count >= 5 and struct.unpack_from("<II", data, directories + 4 * 8) == (0, 0),
            f"Expected an empty PE certificate table: {path.name}")


def check_install_actions(header):
    # NSIS 3 x86 (Source/exehead/fileform.h): block offsets follow the flags.
    pages, count, sections, _, entries, _, strings = struct.unpack_from("<7I", header, 4)
    require(pages + count * 64 == sections <= entries <= strings <= len(header),
            "Unexpected NSIS block layout")
    # The second field of each page selects its window procedure.
    directory, instfiles = 2, 3
    kinds = [page[1] for page in struct.iter_unpack("<16I", header[pages:sections])]
    require(directory in kinds and instfiles in kinds and kinds.index(directory) < kinds.index(instfiles),
            "Expected a directory selection page before file installation")
    # InstallDirRegKey alone also puts 'InstallRoot' in the string table.
    # Check for the actual WriteRegStr instruction that persists the selection.
    def string(index):
        return header[strings + 2*index:strings + 2*index + 2048].decode("utf-16le", "replace").split("\0", 1)[0]

    write_reg, hkcu = 51, 0x80000001
    writes = {(string(key), string(name)): string(value)
              for op, root, key, name, value, kind, _ in struct.iter_unpack("<7I", header[entries:strings])
              if op == write_reg and root == hkcu and kind == 1}
    arp = r"Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAPK"
    require((arp, "InstallRoot") in writes,
            "Missing HKCU uninstall entry for InstallRoot")
    for progid in ("ClickAPK.apk", "ClickAPK.apks", "ClickAPK.xapk"):
        key = "Software\\Classes\\" + progid
        require(writes.get((key + "\\DefaultIcon", "")) == "%1", "Missing per-file icon for " + progid)
        for handler, clsid in zip(HANDLERS, IDS):
            path = key + "\\shellex\\" + handler
            require(writes.get((path, "")) == clsid, "Missing or wrong handler for " + path)
    for base in ("ClickAPK.apk", ".apk", r"SystemFileAssociations\.apk"):
        path = f"Software\\Classes\\{base}\\shellex\\{TIP_TYPE}"
        require(writes.get((path, "")) == TIP_ID, "Missing APK tooltip handler for " + path)
    app = r"Software\Classes\Applications\ClickAPK.exe"
    require(not any(key == app + "\\DefaultIcon" or key.startswith(app + "\\shellex\\")
                    for key, _ in writes), "Unexpected application-wide icon or shell handler")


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
    check_install_actions(block[4:])
    strings = block[4:].decode("utf-16le", errors="replace").split("\0")
    for label in ("重启资源管理器", "Restart File Explorer"):
        require(any(label in s for s in strings), "Missing finish-page option: " + label)
    for item in (*IDS, TIP_ID):
        require("Software\\Classes\\CLSID\\" + item + "\\InprocServer32" in strings,
                "Missing class " + item)
    for ext in ("apk", "apks", "xapk"):
        require(f"Software\\Classes\\.{ext}\\OpenWithProgids" in strings, "Missing Open With entry")
    for suffix in ('\\ClickAPK.exe" "%1"', '\\ClickAPK.installed',
                   '\\ClickAPK.Shell.dll', '\\PreviewHandlers', '\\Capabilities\\FileAssociations'):
        require(any(s.endswith(suffix) for s in strings), "Missing " + suffix)
    require(not any("userchoice" in s.lower() for s in strings), "Unexpected UserChoice reference")
    require("/CLICKAPKUPDATE" in strings, "Missing the updater's delayed cleanup mode")
    print("PASS NSIS directory page, InstallRoot, Explorer restart, three file types, APK tooltip and updater")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, default=Path(__file__).resolve().parents[2] / "dist" / "windows",
                        help="Windows packages directory (default: <repository>/dist/windows)")
    parser.add_argument("--sevenzip", default=shutil.which("7zz") or shutil.which("7z"))
    parser.add_argument("--require-unsigned", action="store_true",
                        help="Require ClickAPK executables and libraries to have no embedded signatures")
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
        for clsid in (*IDS, TIP_ID):
            require(uuid.UUID(clsid).bytes_le in dll, "Mismatched CLSID " + clsid)
        for name in (b"DllGetClassObject", b"DllCanUnloadNow"):
            require(name in dll, "Missing COM export")
        worker = (payload / "ClickAPK.Inspect.exe").read_bytes()
        require(all(flag.encode("utf-16le") in worker and flag.encode("utf-16le") in dll
                    for flag in ("--shell", "--infotip")) and b"ClickAPK.Adb" not in worker,
                "Unexpected worker contract or dependency")
        uninstaller = Path(tmp) / "Uninstall.exe"
        require(uninstaller.is_file(), "Missing uninstaller")
        common = {p.relative_to(payload).as_posix(): sha(p.read_bytes())
                  for p in payload.rglob("*") if p.is_file() and p != dlls[0]}
        portable_files = {p.split("/", 1)[1]: sha(z.read(p))
                          for p in z.namelist() if p.startswith("ClickAPK/") and not p.endswith("/")}
        require("ClickAPK.installed" not in common and common == portable_files, "Payload mismatch")
        require("ClickAPK.Updater.exe" in common, "Missing the Windows updater")
        manifest = (payload / "ClickAPK.files").read_text(encoding="utf-8").splitlines()
        expected_manifest = [f"{value}  {name}" for name,value in common.items() if name != "ClickAPK.files"]
        require(sorted(manifest) == sorted(expected_manifest), "Updater file list mismatch")
        if opt.require_unsigned:
            # Common files were compared byte-for-byte (by SHA-256) above.
            for file in (installer, uninstaller, dlls[0], payload / "ClickAPK.exe",
                         payload / "ClickAPK.Updater.exe", payload / "ClickAPK.Inspect.exe", payload / "ClickAPK.Adb.dll",
                         payload / "ClickAPK.Core.dll", payload / "ClickAPK.Packages.dll"):
                check_unsigned(file)
            print("PASS no embedded signatures on ClickAPK executables and libraries")
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            expected = sha((Path(__file__).resolve().parents[2] / name).read_bytes())
            require(common.get("licenses/" + name) == expected, "Missing or outdated " + name)
        require(len(portable_files) == len([p for p in z.namelist() if not p.endswith("/")]),
                "Unexpected portable file location")
        print(f"PASS checksums, installer-only x64 handler, identical {len(common)} common files")


if __name__ == "__main__":
    main()
