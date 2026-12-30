"""Offline preflight for StudyShift universal APKs or Play AAB with extracted splits.

Complement app/tool/verify_merged_release_manifest.ps1. Read only local build
artifacts. Never install, sign, extract or upload. See docs/DECISIONS.md.
"""
import argparse
import hashlib
import json
import xml.etree.ElementTree as ET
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
# Diagnostics shares the app_updates channel for its device profile. Check
# installer dispatch and the dedicated download worker independently.
FORBIDDEN = MANIFEST + METHODS + (
    "StudyShiftUpdateInstaller", "requestInstallPermission", "canInstallPackages",
    "app.shiftstudy/update_worker", "downloadStudyShiftUpdate",
)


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


def bundle_metadata(config, manifest):
    options = json.loads(config).get("optimizations", {}).get("uncompressNativeLibraries", {})
    require(options.get("enabled") is True and options.get("alignment") == "PAGE_ALIGNMENT_16K",
            "Bundle must explicitly request 16 KiB native library alignment")
    root = ET.fromstring(manifest)
    ns = "{http://schemas.android.com/apk/res/android}"
    require(root.tag == "manifest" and root.get("package") == PACKAGE
            and root.find("application") is not None, "Unexpected bundle manifest")
    sdk = root.find("uses-sdk")
    require(sdk is not None and sdk.get(ns + "minSdkVersion") == "26"
            and sdk.get(ns + "targetSdkVersion") == "36", "Unexpected bundle SDK")
    code, version = root.get(ns + "versionCode", ""), root.get(ns + "versionName")
    require(code.isdecimal() and version, "Missing bundle version")
    return code, version


def split_metadata(badging, version):
    line = next((s for s in badging.splitlines() if s.startswith("package: ")), "")
    fields = dict(re.findall(r"(\w+)='([^']*)'", line))
    require(fields.get("name") == PACKAGE and fields.get("versionCode") == version[0]
            and fields.get("versionName", version[1]) == version[1], "Split identity mismatch")
    return fields.get("split", "")


def verify_splits(ids, actual, expected):
    require("" in ids and len(ids) > 1, "Need base plus configuration splits")
    require(actual == expected, "Split libraries missing, unexpected or changed from bundle")


def scan_payload(z, prefix, libraries, markers, *, compare_dex=False):
    names = z.namelist()
    require(len(names) == len(set(names)), "Duplicate archive entries")
    dex = {}
    dex_dir = prefix + "dex/" if prefix else ""
    for name in names:
        if not name.endswith((".so", ".dex")):
            continue
        raw = z.read(name)
        markers.update(key for key in FORBIDDEN if key.encode() in raw)
        if compare_dex and name.endswith(".dex"):
            key = name.removeprefix(dex_dir)
            require(name.startswith(dex_dir) and re.fullmatch(r"classes[0-9]*\.dex", key),
                    "Unexpected DEX location in single-module artifact")
            dex[key] = hashlib.sha256(raw).digest()
        if name.endswith(".so"):
            require(name.startswith(prefix + "lib/"), "Unexpected native library location")
            key = name[len(prefix + "lib/"):]
            abi, _ = key.split("/")
            require(abi in ABIS and key not in libraries, "Unknown ABI or duplicate native library")
            if check_elf(raw, abi) < PAGE:
                print("32-bit alignment advisory", key)
            libraries[key] = hashlib.sha256(raw).digest()
    return dex


def check_abis(libraries):
    for abi in ABIS:
        require(all(f"{abi}/{lib}" in libraries for lib in ("libapp.so", "libflutter.so")),
                f"Missing Flutter release ABI: {abi}")
        print(abi, sum(key.startswith(f"{abi}/") for key in libraries), "ELF libraries")


def audit_bundle(args):
    path = args.apk
    require(args.channel == "play" and args.java and args.bundletool and args.previous_code,
            "AAB requires --channel play --java --bundletool --previous-code")
    require(args.previous_code > 0, "Expected a positive previous version code")

    def bundle(*command):
        return subprocess.run([args.java, "-jar", args.bundletool, *command, f"--bundle={path}"],
                              check=True, capture_output=True, encoding="utf-8").stdout

    with path.open("rb") as fp:
        print("AAB SHA256", hashlib.file_digest(fp, "sha256").hexdigest())
    bundle("validate")
    manifest = bundle("dump", "manifest", "--module=base")
    version = bundle_metadata(bundle("dump", "config"), manifest)
    print(f"{PACKAGE} {version[1]}+{version[0]} SDK 26/36 PAGE_ALIGNMENT_16K")
    expected, markers = {}, {key for key in FORBIDDEN if key in manifest}
    with zipfile.ZipFile(path) as z:
        require([n for n in z.namelist() if n.endswith("/manifest/AndroidManifest.xml")]
                == ["base/manifest/AndroidManifest.xml"] and "base/dex/classes.dex" in z.namelist(),
                "Only single base-module Flutter bundles are supported")
        expected_dex = scan_payload(z, "base/", expected, markers, compare_dex=True)
    check_abis(expected)
    if int(version[0]) <= args.previous_code:
        print("Version must advance past", args.previous_code)
    require(not markers, f"Bundle contains direct updater markers: {sorted(markers)}")
    require(int(version[0]) > args.previous_code, "Version code did not advance")
    require(args.splits and args.splits.is_dir(), "Missing directory of extracted split APKs")
    ids, actual = set(), {}
    run = sdk_command(args.build_tools)
    for apk in sorted(args.splits.glob("*.apk")):
        badge = run("aapt", "dump", "badging", apk)
        split_id = split_metadata(badge, version)
        if not split_id:
            require("sdkVersion:'26'" in badge and "targetSdkVersion:'36'" in badge,
                    "Unexpected base APK SDK")
        require(split_id not in ids, "Duplicate split ID")
        ids.add(split_id)
        manifest = run("aapt", "dump", "xmltree", apk, "AndroidManifest.xml")
        require("Verification successful" in run("zipalign", "-c", "-P", "16", "-v", "4", apk),
                "Split ZIP alignment not confirmed")
        with zipfile.ZipFile(apk) as z:
            if not split_id:
                require("classes.dex" in z.namelist(), "Missing base DEX")
            split_dex = scan_payload(z, "", actual, markers, compare_dex=True)
        check_channel("play", manifest, markers)
        if split_id:
            require(not split_dex, "Unexpected DEX in configuration split")
        else:
            require(split_dex == expected_dex, "Base DEX missing, unexpected or changed from bundle")
    verify_splits(ids, actual, expected)
    print(len(ids), "APK manifests, DEX and native contents passed. Signer and runtime unverified.")


def sdk_command(tools):
    def run(name, *args):
        program = tools / (name + (".exe" if os.name == "nt" else ""))
        return subprocess.run([program, *args], check=True, capture_output=True,
                              encoding="utf-8", errors="replace").stdout
    return run


def audit(apk, channel, tools):
    run = sdk_command(tools)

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
    libraries = {}
    with zipfile.ZipFile(apk) as z:
        require("classes.dex" in z.namelist(), "Missing base DEX")
        scan_payload(z, "", libraries, markers)
        compressed = sum(entry.compress_type != zipfile.ZIP_STORED for entry in z.infolist()
                         if entry.filename.endswith(".so"))
    check_abis(libraries)
    print(compressed, "compressed native libraries. ZIP alignment verified.")
    check_channel(channel, manifest, markers)
    print("Static checks passed. Signer, code paths, splits and runtime require separate evidence.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path, metavar="APK_OR_AAB")
    parser.add_argument("--channel", choices=("direct", "play"), required=True)
    parser.add_argument("--build-tools", type=Path, required=True)
    parser.add_argument("--java", type=Path)
    parser.add_argument("--bundletool", type=Path)
    parser.add_argument("--previous-code", type=int)
    parser.add_argument("--splits", type=Path)
    args = parser.parse_args()
    try:
        if args.apk.suffix.lower() == ".aab":
            audit_bundle(args)
        else:
            require(args.apk.suffix.lower() == ".apk" and not any(
                x is not None for x in (args.java, args.bundletool, args.previous_code, args.splits)),
                "Expected a universal APK or Play AAB with bundle options")
            audit(args.apk, args.channel, args.build_tools)
    except (OSError, subprocess.CalledProcessError, zipfile.BadZipFile,
            struct.error, ET.ParseError, ValueError) as error:
        sys.exit(f"FAIL: {error}")
