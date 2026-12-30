"""Run with python -B tool/test_android_artifact.py. No SDK or APK required."""
import io
import tempfile
from contextlib import redirect_stdout
from types import SimpleNamespace
from unittest.mock import patch
import runpy
import zipfile
import struct
import unittest
from pathlib import Path

audit = runpy.run_path(str(Path(__file__).with_name("check-android-artifact.py")))
check_channel = audit["check_channel"]
check_elf = audit["check_elf"]
CLEAN = "E: manifest\n E: application"
DIRECT = CLEAN + "\n".join(audit["MANIFEST"])


def arm64(align=16384, relro=16384, length=20000):
    raw = bytearray(176)
    raw[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<HH", raw, 16, 3, 183)
    struct.pack_into("<Q", raw, 32, 64)
    struct.pack_into("<HH", raw, 54, 56, 2)
    struct.pack_into("<II6Q", raw, 64, 1, 6, 0, 0, 0, len(raw), length, align)
    struct.pack_into("<II6Q", raw, 120, 0x6474E552, 4, 0, 0, 0, 0, relro, 1)
    return raw


class Preflight(unittest.TestCase):
    def test_channel_contract(self):
        check_channel("direct", DIRECT, set(audit["METHODS"]))
        check_channel("play", CLEAN, set())
        for args in [("direct", CLEAN, set()), ("play", DIRECT, set()),
                     ("play", CLEAN, {"installVerifiedApk"}), ("play", "", set())]:
            with self.assertRaises(ValueError):
                check_channel(*args)

    def test_play_rejects_an_orphaned_updater_dispatch(self):
        for marker in ("requestInstallPermission", "canInstallPackages",
                       "app.shiftstudy/update_worker", "downloadStudyShiftUpdate"):
            with self.subTest(marker=marker), io.BytesIO() as payload:
                with zipfile.ZipFile(payload, "w") as archive:
                    archive.writestr("classes.dex", marker.encode())
                markers = set()
                with zipfile.ZipFile(payload) as archive:
                    audit["scan_payload"](archive, "", {}, markers)
                with self.assertRaisesRegex(ValueError, "Play blocked"):
                    check_channel("play", CLEAN, markers)

    def test_load(self):
        self.assertEqual(check_elf(arm64(), "arm64-v8a"), 16384)
        for buf in [arm64(align=4096), arm64()[:65], bytes(176)]:
            with self.assertRaises(ValueError):
                check_elf(buf, "arm64-v8a")
        with self.assertRaises(ValueError):
            check_elf(arm64(), "x86_64")

    def test_relro(self):
        for length in [20000, 4096]:
            with self.assertRaisesRegex(ValueError, "RELRO"):
                check_elf(arm64(relro=8192, length=length), "arm64-v8a")
        check_elf(arm64(relro=8192, length=8192), "arm64-v8a")


class BundlePreflight(unittest.TestCase):
    config = '{"optimizations":{"uncompressNativeLibraries":{"enabled":true,"alignment":"PAGE_ALIGNMENT_16K"}}}'
    manifest = """<manifest xmlns:android="http://schemas.android.com/apk/res/android"
        android:versionCode="123" android:versionName="0.5" package="app.shiftstudy.mobile">
        <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="36"/>
        <application/></manifest>"""

    def test_bundle_contract(self):
        metadata = audit["bundle_metadata"]
        self.assertEqual(metadata(self.config, self.manifest), ("123", "0.5"))
        for config, manifest in [
            (self.config.replace("16K", "4K"), self.manifest),
            ("{}", self.manifest),
            (self.config, self.manifest.replace("26", "27")),
            (self.config, self.manifest.replace("mobile", "mobile.review")),
        ]:
            with self.assertRaises(ValueError):
                metadata(config, manifest)

    def test_split_inventory(self):
        verify = audit["verify_splits"]
        expected = {"arm64-v8a/libapp.so": b"one", "x86_64/libapp.so": b"two"}
        names = {"", "config.arm64_v8a", "config.x86_64"}
        verify(names, expected, expected)
        for ids, actual in [
            ({""}, expected), (names - {""}, expected),
            (names, {}), (names, {**expected, "x86_64/libapp.so": b"other"}),
        ]:
            with self.assertRaises(ValueError):
                verify(ids, actual, expected)

    def test_offline_bundle_and_splits(self):
        # Model the SDK's text responses, but run real ZIP, ELF, hash and channel checks.
        def command(argv, **kwargs):
            if "validate" in argv:
                text = ""
            elif "config" in argv:
                text = self.config
            elif "manifest" in argv:
                text = self.manifest
            elif "badging" in argv:
                text = ("package: name='app.shiftstudy.mobile' versionCode='123' versionName='0.5'"
                        + (" split='config.native'" if argv[-1].stem == "native" else "")
                        + "\nsdkVersion:'26'\ntargetSdkVersion:'36'")
            elif "xmltree" in argv:
                text = CLEAN
            else:
                self.assertIn("-P", argv)
                text = "Verification successful"
            return SimpleNamespace(stdout=text)

        arm32 = bytearray(84)
        arm32[:6] = b"\x7fELF\x01\x01"
        struct.pack_into("<HH", arm32, 16, 3, 40)
        struct.pack_into("<I", arm32, 28, 52)
        struct.pack_into("<HH", arm32, 42, 32, 1)
        struct.pack_into("<8I", arm32, 52, 1, 0, 0, 0, 84, 84, 6, 16384)
        x64 = arm64()
        struct.pack_into("<H", x64, 18, 62)
        with tempfile.TemporaryDirectory() as tmp, patch("subprocess.run", command), \
                redirect_stdout(io.StringIO()):
            files = Path(tmp)
            args = SimpleNamespace(apk=files / "app.aab", channel="play", previous_code=122,
                                   splits=files, build_tools=files, java="java", bundletool="jar")
            with zipfile.ZipFile(args.apk, "w") as bundle, \
                    zipfile.ZipFile(files / "native.apk", "w") as split:
                bundle.writestr("base/manifest/AndroidManifest.xml", b"")
                bundle.writestr("base/dex/classes.dex", b"synthetic")
                bundle.writestr("base/dex/classes2.dex", b"second")
                for abi, elf in zip(audit["ABIS"], [arm64(), x64, arm32]):
                    for lib in ("libapp.so", "libflutter.so"):
                        key = f"lib/{abi}/{lib}"
                        bundle.writestr("base/" + key, elf)
                        split.writestr(key, elf)
            def write_base(first=b"synthetic", second=b"second"):
                with zipfile.ZipFile(files / "base.apk", "w") as base:
                    base.writestr("classes.dex", first)
                    if second:
                        base.writestr("classes2.dex", second)

            write_base()
            audit["audit_bundle"](args)
            for mismatch in (dict(first=b"other"), dict(second=None), dict(second=b"changed")):
                with self.subTest(mismatch=mismatch), self.assertRaisesRegex(ValueError, "DEX"):
                    write_base(**mismatch)
                    audit["audit_bundle"](args)
            write_base()
            with zipfile.ZipFile(files / "native.apk", "a") as split:
                split.writestr("classes2.dex", b"second")
            with self.assertRaisesRegex(ValueError, "DEX"):
                audit["audit_bundle"](args)
            with zipfile.ZipFile(files / "native.apk", "a") as split:
                split.writestr("classes.dex", b"installVerifiedApk")
            with self.assertRaisesRegex(ValueError, "Play blocked"):
                audit["audit_bundle"](args)


    def test_split_metadata(self):
        parse = audit["split_metadata"]
        raw = "package: name='app.shiftstudy.mobile' versionCode='123' versionName='0.5' split='config.arm64_v8a'"
        self.assertEqual(parse(raw, ("123", "0.5")), "config.arm64_v8a")
        for text in [raw.replace("123", "124"), raw.replace("mobile", "test"), ""]:
            with self.assertRaises(ValueError):
                parse(text, ("123", "0.5"))

    def test_library_payload_parity_and_forbidden_markers(self):
        payload = io.BytesIO()
        with zipfile.ZipFile(payload, "w") as z:
            z.writestr("base/lib/arm64-v8a/libapp.so", arm64())
            z.writestr("base/dex/classes.dex", b"installVerifiedApk")
        bundle, markers = {}, set()
        with zipfile.ZipFile(payload) as z:
            audit["scan_payload"](z, "base/", bundle, markers)
        self.assertEqual(markers, {"installVerifiedApk"})
        payload = io.BytesIO()
        with zipfile.ZipFile(payload, "w") as z:
            z.writestr("lib/arm64-v8a/libapp.so", arm64())
        actual = {}
        with zipfile.ZipFile(payload) as z:
            audit["scan_payload"](z, "", actual, set())
            self.assertEqual(actual, bundle)
            with self.assertRaisesRegex(ValueError, "duplicate"):
                audit["scan_payload"](z, "", actual, set())
        with self.assertRaisesRegex(ValueError, "Missing Flutter"):
            audit["check_abis"](actual)


if __name__ == "__main__":
    unittest.main()
