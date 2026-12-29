package com.wxc.xingchen;

import java.io.*;
import java.net.*;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.atomic.AtomicLong;
import javax.net.SocketFactory;

/** Exercises the exact transport compiled into the APK against tools/camera_fixture.py. */
final class PtpCheck {
    static void check(boolean condition, String label) {
        if (!condition) throw new AssertionError(label);
    }

    static Ptp connect(int port) throws Exception {
        Ptp p = new Ptp(SocketFactory.getDefault(), new InetSocketAddress("127.0.0.1", port), UUID.randomUUID());
        Ptp.Device device = p.open(() -> {}, id -> {});
        check(!device.identity().isEmpty(), "identity");
        check(p.handles().equals(Arrays.asList(3, 2, 1)), "card order");
        check(p.read(0x5001).current == 88, "property");
        return p;
    }

    static void identical(File dst, File original) throws IOException {
        check(dst.length() == original.length(), "size");
        check(Arrays.equals(Files.readAllBytes(dst.toPath()), Files.readAllBytes(original.toPath())), "original bytes");
        check(!Ptp.checkpoint(dst).exists(), "stale checkpoint");
    }

    public static void main(String[] args) throws Exception {
        int port = Integer.parseInt(args[0]);
        File origin = new File(args[1]), root = new File(args[2]);
        boolean whole = args[3].equals("whole");
        Ptp camera = connect(port);
        try {
            try {
                camera.shoot();
                throw new AssertionError("expected busy on shutter");
            } catch (Ptp.Reply response) {
                check(response.code == 0x2019, "shutter busy");
            }
            for (int id = 3; id >= 1; id--) {
                Ptp.Photo photo = camera.photo(id);
                check(photo.raw && photo.matches(1) && !photo.matches(2), "format filter");
                File partial = new File(root, photo.name + ".part");
                File source = new File(origin, photo.name);
                AtomicLong value = new AtomicLong();
                if (id == 3 && !whole) {
                    check(!camera.download(photo, partial, value::set, () -> value.get() > 0), "manual pause");
                    check(partial.length() == 2 * Ptp.MIB, "pause boundary");
                    try (RandomAccessFile f = new RandomAccessFile(partial, "rw")) {
                        f.seek(f.length() - 10);
                        int x = f.read();
                        f.seek(f.length() - 10);
                        f.write(x ^ 127);
                    }
                }
                if (id == 2 && !whole) {
                    try {
                        camera.download(photo, partial, value::set, () -> false);
                        throw new AssertionError("expected drop");
                    } catch (IOException drop) {
                        check(!camera.alive(), "broken channel not reused");
                        check(partial.length() == 2 * Ptp.MIB && Ptp.verified(partial) == partial.length(), "rollback to confirmed");
                    }
                    camera = connect(port);
                    if (args[3].equals("swap")) {
                        try {
                            camera.download(photo, partial, value::set, () -> false);
                            throw new AssertionError("other camera must not resume");
                        } catch (IOException expected) {
                            check(expected.getMessage().contains("已变更"), "wrong peer");
                            System.out.println("PASS changed camera rejected");
                            return;
                        }
                    }
                }
                List<Long> received = new ArrayList<>();
                check(camera.download(photo, partial, received::add, () -> false), "complete");
                check(received.get(0) == (id == 2 && !whole ? 2L * Ptp.MIB : 0L), "resume position");
                check(received.get(received.size() - 1) == photo.length, "final position");
                identical(partial, source);
                System.out.println("PASS " + args[3] + " " + id + " " + partial.length());
            }
        } finally {
            camera.end();
        }
    }
}
