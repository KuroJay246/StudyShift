"""Offline preflight for StudyShift universal release APKs, not AAB or runtime QA.

Complement app/tool/verify_merged_release_manifest.ps1. Read only local build
artifacts. Never install, sign, extract or upload. See docs/DECISIONS.md.
"""
import argparse
import hashlib
import os
import re
import struct
import subprocess
import sys
import zipfile
from pathlib import Path

PACKAGE = "app.shiftstudy.mobile"
# ELF class and machine per Android ABI.
ABIS = {"arm64-v8a": (2, 183), "x86_64": (2, 62), "armeabi-v7a": (1, 40)}
PAGE = 16384
MANIFEST = ("android.permission.REQUEST_INSTALL_PACKAGES",
            "UpdateDownloadService", "UpdateInstallStatusReceiver")
METHODS = ("installVerifiedApk", "downloadUpdate")
FORBIDDEN = MANIFEST + METHODS + ("StudyShiftUpdateInstaller",)


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def check_channel(channel, manifest, markers):
    require("E: manifest" in manifest and "E: application" in manifest,
            "Could not read compiled manifest")
    if channel == "direct":
        require(all(key in manifest for key in MANIFEST) and set(METHODS) <= markers,
                "Direct updater contract incomplete")
    else:
        require(channel == "play", "Unknown channel")
        found = markers | {key for key in FORBIDDEN if key in manifest}
        require(not found, f"Play blocked by direct updater markers: {sorted(found)}")


def check_elf(raw, abi):
    """Check PT_LOAD and trailing writable PT_GNU_RELRO per Android page-size guide."""
    elf_class, machine = ABIS[abi]
    require(raw[:6] == b"\x7fELF" + bytes([elf_class, 1]) and
            struct.unpack_from("<HH", raw, 16) == (3, machine),
            "Wrong ELF type, byte order or ABI")
    wide = elf_class == 2
    phoff = struct.unpack_from("<Q" if wide else "<I", raw, 32 if wide else 28)[0]
    size, count = struct.unpack_from("<HH", raw, 54 if wide else 42)
    require(size == (56 if wide else 32) and phoff + size * count <= len(raw),
            "Malformed ELF program header table")
    loads, relro = [], []
    for i in range(count):
        pos = phoff + i * size
        if wide:
            kind, flags, off, va, _, filesz, memsz, align = struct.unpack_from("<II6Q", raw, pos)
        else:
            kind, off, va, _, filesz, memsz, flags, align = struct.unpack_from("<8I", raw, pos)
        if kind == 1:
            require(filesz <= memsz and off + filesz <= len(raw)
                    and align >= 4096 and align & (align - 1) == 0
                    and (va - off) % align == 0, "Invalid LOAD")
            loads.append((flags, va, va + memsz, align))
        elif kind == 0x6474E552:
            relro.append((va, va + memsz))
    require(loads, "No LOAD segment")
    minimum = min(row[3] for row in loads)
    if wide:
        require(minimum >= PAGE, "64-bit LOAD alignment below 16 KiB")
        for start, end in relro:
            if end % PAGE:
                require(any(base <= start < end == limit for _, base, limit, _ in loads),
                        "Unaligned RELRO does not end at LOAD boundary")
    return minimum


def audit(apk, channel, tools):
    def run(name, *args):
        program = tools / (name + (".exe" if os.name == "nt" else ""))
        return subprocess.run([program, *args], check=True, capture_output=True,
                              encoding="utf-8", errors="replace").stdout

    with apk.open("rb") as fp:
        print("SHA256", hashlib.file_digest(fp, "sha256").hexdigest())
    badging = run("aapt", "dump", "badging", apk)
    package = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'",
                        badging, re.M)
    require(package and package[1] == PACKAGE, "Missing or changed package")
    require("sdkVersion:'26'" in badging and "targetSdkVersion:'36'" in badging,
            "Unexpected SDK baseline")
    print(f"{channel} {package[1]} {package[3]}+{package[2]} SDK 26/36")
    manifest = run("aapt", "dump", "xmltree", apk, "AndroidManifest.xml")
    require("Verification successful" in run("zipalign", "-c", "-P", "16", "-v", "4", apk),
            "ZIP alignment not confirmed")
    markers = set()
    libraries = {abi: set() for abi in ABIS}
    compressed = 0
    with zipfile.ZipFile(apk) as z:
        names = z.namelist()
        require(len(names) == len(set(names)) and "classes.dex" in names, "Invalid APK contents")
        for entry in z.infolist():
            name = entry.filename
            if not name.endswith((".dex", ".so")):
                continue
            raw = z.read(entry)
            markers.update(key for key in FORBIDDEN if key.encode() in raw)
            if name.endswith(".so"):
                root, abi, lib = name.split("/")
                require(root == "lib" and abi in ABIS, "Unexpected native library path")
                minimum = check_elf(raw, abi)
                if minimum < PAGE:
                    print("32-bit alignment advisory", name, minimum)
                compressed += int(entry.compress_type != zipfile.ZIP_STORED)
                libraries[abi].add(lib)
    for abi, libs in libraries.items():
        require({"libapp.so", "libflutter.so"} <= libs, f"Missing Flutter release ABI: {abi}")
        print(abi, len(libs), "ELF libraries")
    print(compressed, "compressed native libraries. ZIP alignment verified.")
    check_channel(channel, manifest, markers)
    print("Static checks passed. Signer, code paths, splits and runtime require separate evidence.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--channel", choices=("direct", "play"), required=True)
    parser.add_argument("--build-tools", type=Path, required=True)
    args = parser.parse_args()
    try:
        audit(args.apk, args.channel, args.build_tools)
    except (OSError, subprocess.CalledProcessError, zipfile.BadZipFile,
            struct.error, ValueError) as error:
        sys.exit(f"FAIL: {error}")
