package com.wxc.xingchen;

import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.SystemClock;
import android.widget.TextView;
import java.io.File;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

// 专用 Android 模拟器通过 10.0.2.2 连接宿主机回环相机。使用临时索引和临时偏好。
final class ReceiverChecks {
    private static void waitFor(Instrumentation runner, BooleanSupplier ready, String label) {
        long end = SystemClock.elapsedRealtime() + 25000;
        boolean[] passed = new boolean[1];
        while (SystemClock.elapsedRealtime() < end) {
            runner.runOnMainSync(() -> passed[0] = ready.getAsBoolean());
            if (passed[0]) return;
            SystemClock.sleep(100);
        }
        throw new AssertionError(label);
    }

    static void run(Instrumentation runner, Consumer<String> log) throws Exception {
        Context ctx = runner.getTargetContext();
        check(Build.HARDWARE.equals("ranchu") || Build.HARDWARE.equals("goldfish"), "dedicated emulator required");
        check(!ctx.getSharedPreferences("star", Context.MODE_PRIVATE).getBoolean("connect-on-open",false),
                "dedicated emulator without a saved automatic connection required");
        try (TemporaryLibrary temp = new TemporaryLibrary(ctx)) {
            MainActivity a = (MainActivity)runner.startActivitySync(new Intent(ctx, MainActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK));
            try {
                waitFor(runner, () -> a.ready, "startup");
                check(a.camera.jobs.isEmpty(), "dedicated emulator with empty queue required");
                int before = a.camera.format;
                runner.runOnMainSync(() -> {
                    a.preferences = temp.getSharedPreferences("star", Context.MODE_PRIVATE);
                    a.library = temp.library;
                    a.camera.demo(1);
                    a.camera.automatic(true,3);
                });
                check(a.camera.format == before && a.camera.receiverFormat() == 3 &&
                        !a.preferences.contains("transfer-format"), "preserve camera preference");
                runner.runOnMainSync(a.camera::disconnect);
                for (int format : new int[]{0, 3}) {
                    runner.runOnMainSync(() -> a.camera.connect("10.0.2.2",1));
                    waitFor(runner, () -> !a.camera.connecting, "handshake");
                    check(a.camera.online, "connection failed " + a.camera.error);
                    waitFor(runner, () -> !a.camera.loading && a.camera.photos.size() == 2, "two initial handles");
                    runner.runOnMainSync(() -> a.camera.automatic(true,format));
                    waitFor(runner, () -> a.camera.photos.size() == 4 && !a.camera.jobs.isEmpty() &&
                            a.camera.waiting() == 0 && !a.camera.working, "read size after write");
                    check(a.camera.jobs.size() == 1 && a.camera.jobs.get(0).finished, "exactly one new file");
                    Ptp.Photo chosen = a.camera.jobs.get(0).photo;
                    check(chosen.id == (format == 0 ? 3 : 4), "filter new items");
                    waitFor(runner, () -> {
                        TextView badge = a.root.findViewWithTag("imported:" + chosen.key);
                        return badge != null && "✓ 已导入".contentEquals(badge.getText());
                    }, "refresh saved badge after download");
                    File actual = format == 0 ? a.library.remote(chosen.key).file : a.library.movies.all().get(0).file;
                    File expected = new File(ctx.getExternalFilesDir("fixtures"),
                            format == 0 ? "DSC_0062_DX_HE.NEF" : "Clip.mp4");
                    check(Arrays.equals(Files.readAllBytes(actual.toPath()),Files.readAllBytes(expected.toPath())),
                            "original bytes");
                    runner.runOnMainSync(() -> a.camera.add(java.util.Collections.singletonList(chosen)));
                    check(a.camera.jobs.size() == 1 && a.camera.jobs.get(0).finished &&
                            !a.camera.working, "already downloaded");
                    log.accept("Late write " + chosen.name + " saved once, " + actual.length() + " bytes, badge verified");
                    runner.runOnMainSync(() -> {
                        a.camera.clearFinished();
                        a.camera.disconnect();
                    });
                }
            } finally {
                runner.runOnMainSync(a::finish);
                runner.waitForIdleSync();
            }
        }
    }
}
