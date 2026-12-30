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
        check(p.handles().equals(Arrays.asList(4, 3, 2, 1)), "card order");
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
            camera.call(0x9201);
            Ptp.LiveFrame frame = camera.liveFrame();
            Ptp.LiveArea area = Ptp.LiveArea.read(frame.header,frame.header.length,960,640);
            check(area!=null && Arrays.equals(area.point(1,1),new int[]{5099,2999}),"zoomed focus bounds");
            check(Ptp.LiveArea.read(frame.header,15,960,640)==null,"short metadata");
            check(Ptp.LiveArea.read(frame.header,16,960,540)==null,"mismatched JPEG");
            check(area.point(-.3f,1)==null && area.point(Float.NaN,0)==null,"bad touch");
            camera.call(0x9205,area.point(.5f,.5f));
            camera.call(0x90c1);
            camera.call(0x9202);
            check(camera.latestPhoto(new HashSet<>(camera.handles()))==null,"no stale review");
            String now="20261230T090930";
            Ptp.Photo older=new Ptp.Photo(2,"A.JPG",now,897,"Nikon");
            Ptp.Photo newest=new Ptp.Photo(4,"B.NEF",now,1900,"Nikon");
            Ptp.Photo matching=new Ptp.Photo(3,"b.jpg",now,891,"Nikon");
            Ptp.Photo movieReview=new Ptp.Photo(9,"OTHER.MOV",now,8910,"Nikon");
            check(Ptp.reviewCandidates(Arrays.asList(older,newest,movieReview)).equals(Collections.singletonList(newest)),
                "older JPEG should not beat a newer RAW in the same second");
            check(Ptp.reviewCandidates(Arrays.asList(older,newest,matching)).equals(Arrays.asList(matching,newest)),
                "JPEG and RAW pair");
            for(long size:new long[]{0,0xffffffffL}) {
                Ptp.Photo pending=new Ptp.Photo(10,"C.NEF",now,size,"Nikon");
                check(Ptp.reviewCandidates(Arrays.asList(older,newest,matching,pending)).isEmpty(),"pending review");
            }
            System.out.println("Calibrated live focus, invalid headers, RAW pair, pending shot and no stale review passed");
            try {
                camera.shoot();
                throw new AssertionError("expected busy on shutter");
            } catch (Ptp.Reply response) {
                check(response.code == 0x2019, "shutter busy");
            }
            Ptp.Photo video = camera.photo(4);
            check(video.movie && !video.matches(1) && !video.matches(2) && video.matches(3), "video filter");
            File clip = new File(args[4]), dst = new File(root, "video.part");
            int split = (int)(clip.length() / 2);
            Files.write(dst.toPath(), Arrays.copyOf(Files.readAllBytes(clip.toPath()), split));
            List<Long> offsets = new ArrayList<>();
            check(camera.download(video, dst, offsets::add, () -> false), "movie");
            check(offsets.get(0) == (whole ? 0L : split), "video resume");
            identical(dst, clip);
            System.out.println("PASS " + args[3] + " movie from " + offsets.get(0) + " to " + dst.length());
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
