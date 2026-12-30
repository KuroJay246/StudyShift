"""Run with python -B tool/test_android_artifact.py. No SDK or APK required."""
import runpy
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


if __name__ == "__main__":
    unittest.main()
