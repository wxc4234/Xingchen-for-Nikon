#!/usr/bin/env python3
"""PTP/IP fixture on loopback only. Three public NEFs and an explicitly supplied test clip."""
import argparse
import socket
import socketserver
import threading
import time
from pathlib import Path
from struct import pack, unpack, unpack_from

NAMES = ("DSC_0060_DX_Lossless.NEF", "DSC_0061_DX_HE_Star.NEF", "DSC_0062_DX_HE.NEF")


def string(value):
    return pack("<B", len(value) + 1) + (value + "\0").encode("utf-16le")


def array(values, fmt="I"):
    return pack("<I" + fmt * len(values), len(values), *values)


def packet(kind, data=b""):
    return pack("<II", len(data) + 8, kind) + data


def response(tx, status=0x2001):
    return packet(7, pack("<HI", status, tx))


class Peer(socketserver.StreamRequestHandler):
    def exact(self, count):
        data = self.rfile.read(count)
        if len(data) != count:
            raise EOFError()
        return data

    def send(self, tx, data, throttle=False, cut=False):
        emit = self.request.sendall
        message = packet(9, pack("<IQ", tx, len(data)))
        emit(message[:3])
        emit(message[3:])
        for i in range(0, len(data), 131072):
            end = min(len(data), i + 131072)
            emit(packet(12 if end == len(data) else 10, pack("<I", tx) + data[i:end]))
            if cut and end >= min(len(data), 524288):
                print("INTERRUPT after", end, flush=True)
                raise EOFError()
            if throttle:
                time.sleep(self.server.delay)
        emit(response(tx))

    def run_session(self):
        srv = self.server
        self.request.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.request.settimeout(140)
        serial = "STAR-FIXTURE"
        transaction = 0
        listings = 0
        pending = {3, 4} if srv.late_write else set()
        while True:
            length, kind = unpack("<II", self.exact(8))
            if not 8 <= length <= 4096:
                return
            body = self.exact(length - 8)
            emit = self.request.sendall
            if kind == 1:
                with srv.lock:
                    srv.session += 1
                    serial += "-B" if srv.swap and srv.session > 1 else "-A"
                    print("OPEN", srv.session, serial, flush=True)
                emit(packet(2, pack("<I", srv.session) + bytes(range(16)) + string("Nikon") + pack("<I", 65536)))
                continue
            if kind == 3:
                if srv.late_write:
                    srv.events = self.request
                emit(packet(4) + packet(13))
                continue
            if kind == 14:
                print("PONG", flush=True)
                continue
            if kind != 6 or len(body) < 10 or (len(body) - 10) % 4:
                return
            direction, op, tx = unpack_from("<IHI", body)
            args = unpack_from("<" + "I" * ((len(body) - 10) // 4), body, 10)
            if tx != transaction or direction != 1:
                print("INVALID TRANSACTION", tx, transaction, flush=True)
                return
            if op != 0x1001:
                transaction += 1
            if op == 0x1001:
                ops = [0x1001, 0x1002, 0x1003, 0x1004, 0x1007, 0x1008, 0x1009, 0x100A, 0x100E, 0x1014,
                       0x9201, 0x9202, 0x9203, 0x9205, 0x90C1]
                if not srv.whole:
                    ops.append(0x101B)
                info = bytes(8) + string("") + bytes(2) + array(ops, "H") + array([], "H")
                info += array([0x5001], "H") + array([]) * 2
                self.send(tx, info + string("Nikon") + string("NIKON Z50_2") + string("test") + string(serial))
            elif op == 0x1002:
                emit(response(tx))
            elif op == 0x1003:
                emit(response(tx))
                return
            elif op == 0x1004:
                self.send(tx, array([65537]))
            elif op == 0x1007:
                listings += 1
                if srv.late_write and listings == 1:
                    self.send(tx, array([1, 2]))
                    continue
                if srv.late_write and listings == 2:
                    # 事件先于本次自动接收的初始目录返回，模拟写卡较慢的机身。
                    for key in (3, 4):
                        srv.events.sendall(packet(8, pack("<HII", 0x4002, 0xffffffff, key)))
                    time.sleep(.2)
                self.send(tx, array([1, 2, 3, 4] if srv.video else [1, 2, 3]))
            elif op == 0x1014:
                self.send(tx, pack("<HHBBBB", 0x5001, 2, 0, 100, 88, 0))
            elif op in (0x9201, 0x9202, 0x90C1):
                emit(response(tx))
            elif op == 0x9203:
                header = pack(">8H", 960, 640, 6000, 4000, 3000, 2000, 3600, 2000)
                self.send(tx, header + b"\xff\xd8\xff\xe0\x00\x02\xff\xd9")
            elif op == 0x9205:
                emit(response(tx, 0x2001 if args == (3600, 2000) else 0x201D))
            elif op == 0x100E:
                srv.shutters += 1
                print("SHUTTER busy", flush=True)
                emit(response(tx, 0x2019))
            elif op in (0x1008, 0x1009, 0x100A, 0x101B) and args and (
                args[0] in (1, 2, 3) or (args[0] == 4 and srv.video)
            ):
                key = args[0]
                name = "CLIP.MP4" if key == 4 else NAMES[key - 1]
                path = srv.video if key == 4 else srv.files / name
                if op == 0x1008:
                    size = 0 if key in pending else path.stat().st_size
                    pending.discard(key)
                    if srv.late_write:
                        print("SIZE", key, size, flush=True)
                    info = pack("<IHHI", 65537, 0x300D if key == 4 else 0x3800, 0, size) + bytes(40)
                    self.send(tx, info + string(name) + string("20241208T165315"))
                    continue
                if op == 0x100A:
                    if srv.images and (srv.images / (name + "-embedded.jpg")).is_file():
                        self.send(tx, (srv.images / (name + "-embedded.jpg")).read_bytes())
                    else:
                        emit(response(tx, 0x200A))
                    continue
                offset, count = args[1:] if op == 0x101B else (0, path.stat().st_size)
                with srv.lock:
                    status = "OK"
                    if key == 3 and not srv.busy:
                        status, srv.busy = "BUSY", True
                    elif key == 1 and count > 2097152 and not srv.whole:
                        status = "SHRINK"
                    elif key == 2 and offset == 2097152 and not srv.cut:
                        status, srv.cut = "CUT", True
                    print("READ", key, offset, count, status, flush=True)
                if status in ("BUSY", "SHRINK"):
                    emit(response(tx, 0x2019 if status == "BUSY" else 0x201D))
                else:
                    if count > path.stat().st_size - offset:
                        return
                    with path.open("rb") as stream:
                        stream.seek(offset)
                        data = stream.read(count)
                    time.sleep(.035)
                    self.send(tx, data, True, status == "CUT")
            else:
                emit(response(tx, 0x2005))

    def handle(self):
        try:
            self.run_session()
        except (EOFError, OSError):
            pass


class Fixture(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, args):
        self.files = args.files
        self.video = getattr(args, "video", None)
        self.late_write = getattr(args, "late_write", False)
        self.images = args.images
        self.delay = args.delay
        self.lock = threading.Lock()
        self.session = 0
        self.shutters = 0
        self.busy = False
        self.cut = False
        self.swap = args.swap
        self.whole = args.whole
        super().__init__(("127.0.0.1", args.port), Peer)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("files", type=Path)
    parser.add_argument("--images", type=Path)
    parser.add_argument("--video", type=Path, help="optional short MP4 fixture")
    parser.add_argument("--delay", default=.015, type=float)
    parser.add_argument("--port", default=15740, type=int)
    parser.add_argument("--late-write", action="store_true", help="test delayed sizes in the Android camera queue")
    parser.add_argument("--swap", action="store_true")
    parser.add_argument("--whole", action="store_true")
    args = parser.parse_args()
    if args.late_write and (not args.video or not args.video.is_file()):
        parser.error("--late-write requires --video")
    for name in NAMES:
        if not (args.files / name).is_file():
            parser.error("Missing fixture " + name)
    with Fixture(args) as fixture:
        print("READY", fixture.server_address, flush=True)
        try:
            fixture.serve_forever()
        except KeyboardInterrupt:
            pass
