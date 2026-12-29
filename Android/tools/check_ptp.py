#!/usr/bin/env python3
"""Run the Android Java PTP layer against a loopback camera. Takes a directory of public NEF files."""
import argparse
from pathlib import Path
import subprocess
import tempfile
import threading
from camera_fixture import Fixture, NAMES

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("files", type=Path, nargs="?")
args = parser.parse_args()

with tempfile.TemporaryDirectory(prefix="xingchen-ptp-") as tmp:
    work = Path(tmp)
    if not args.files:
        args.files = work
        for i, name in enumerate(NAMES):
            (work / name).write_bytes(bytes([i + 1]) * (6_700_123 + i))
    for name in NAMES:
        if (args.files / name).stat().st_size <= 5 * 1024 * 1024:
            parser.error("Need three samples larger than 5 MiB")
    args.port, args.images, args.delay = 0, None, 0
    subprocess.run(["javac", "-encoding", "utf-8", "--release", "11", "-d", work,
                    root / "app/src/main/java/com/wxc/xingchen/Ptp.java", root / "tools/PtpCheck.java"], check=True)
    for mode in ("partial", "whole", "swap"):
        args.swap = mode == "swap"
        args.whole = mode == "whole"
        (work / mode).mkdir()
        with Fixture(args) as camera:
            th = threading.Thread(target=camera.serve_forever, daemon=True)
            th.start()
            try:
                subprocess.run(["java", "-cp", work, "com.wxc.xingchen.PtpCheck", str(camera.server_address[1]),
                                args.files, work / mode, mode], check=True, timeout=45)
                assert camera.shutters == 1, "must not replay shutter on DeviceBusy"
            finally:
                camera.shutdown()
                th.join()
