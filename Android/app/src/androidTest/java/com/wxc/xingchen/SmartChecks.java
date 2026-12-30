package com.wxc.xingchen;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.function.Consumer;

import static com.wxc.xingchen.QualityCheck.check;

final class SmartChecks {
    private static SmartAnalysis flat(int r, int g, int b) {
        return new SmartAnalysis(new int[]{Color.rgb(r, g, b)}, -1);
    }

    static void run(Context app, Consumer<String> log) throws Exception {
        File temp = Files.createTempDirectory(app.getCacheDir().toPath(), "smart-test").toFile();
        Context ctx = new ContextWrapper(app) {
            @Override public Context getApplicationContext() { return this; }
            @Override public File getFilesDir() { return temp; }
        };
        String key = "qa-smart-" + UUID.randomUUID();
        try {
            Engine engine = new Engine(new Films(ctx));
            Library library = new Library(ctx);
            library.load();
            SmartLook grade = algorithm();
            log.accept("Scenes, tone matching, skin range and RGB table passed");
            portable(grade, engine.films);
            log.accept("JSON, LUT and invalid file checks passed");
            SharedPreferences store = ctx.getSharedPreferences(key, Context.MODE_PRIVATE);
            batch(library, store, grade, ctx);
            log.accept("Legacy edits, shelf, reopen, batch, delete and undo passed");
            photos(library, engine, grade, log);
            File fixtures = ctx.getExternalFilesDir("fixtures");
            File raw = new File(fixtures, "DSC_0060_DX_Lossless.NEF");
            if (raw.isFile()) {
                try (FileInputStream input = new FileInputStream(raw)) {
                    Shot shot = library.receive(input, raw.getName(), -1, "");
                    Edit value = new Edit();
                    value.raw[0] = 26;
                    Bitmap before = engine.export(shot, value, 816);
                    value.smart = grade;
                    Bitmap after = engine.export(shot, value, 816);
                    check(!before.sameAs(after) && before.getWidth() == after.getWidth(), "NEF full development plus smart");
                    value.raw[1] = 38;
                    value.knobs[4] = 25;
                    value.turns = 1;
                    value.crop.set(.1f,.12f,.8f,.85f);
                    value.auto = true;
                    Bitmap proof = engine.proof(shot, value, 406);
                    check(proof.sameAs(engine.export(shot, value, 406)), "batch preview must include RAW and manual settings");
                    value.raw[0] = -90;
                    Bitmap darker = engine.proof(shot, value, 406);
                    check(!proof.sameAs(darker) && darker.sameAs(engine.export(shot, value, 406)), "RAW changes refresh preview");
                    value.camera = true;
                    Bitmap embedded = engine.proof(shot, value, 406);
                    check(!darker.sameAs(embedded) && embedded.sameAs(engine.export(shot, value, 406)), "camera source refreshes preview");
                    value = new Edit();
                    value.raw[0] = 26;
                    value.smart = grade;
                    value.camera = true;
                    check(!after.sameAs(engine.export(shot, value, 816)), "NEF camera preview plus smart");
                    combinedNef(shot, engine, grade, log);
                    java.security.MessageDigest digest = Library.digester();
                    try (FileInputStream source = new FileInputStream(shot.file)) {
                        byte[] block = new byte[65536];
                        for (int n; (n = source.read(block)) != -1;) digest.update(block, 0, n);
                    }
                    check(shot.file.length() == raw.length() && Library.hex(digest.digest()).equals(shot.id), "RAW file unchanged");
                }
                log.accept("NEF and camera preview passed");
            } else log.accept("NEF fixture unavailable");
            File json = new File(fixtures, "iOSLook.json"), cube = new File(fixtures, "iOSLook.cube");
            if (json.isFile() && cube.isFile()) {
                SmartLook ios;
                try (FileInputStream input = new FileInputStream(json)) { ios = SmartLook.importFile(input); }
                try (FileInputStream input = new FileInputStream(cube)) {
                    String name = engine.films.install("ios.cube", input);
                    float[] expected = ios.table(false), measured = engine.films.lut(name).rgb;
                    check(expected.length == measured.length, "iOS cube length");
                    double delta = 0;
                    for (int i = 0; i < expected.length; i++) delta = Math.max(delta, Math.abs(expected[i] - measured[i]));
                    check(delta < 0.000001, "iOS/Android cube agreement");
                    log.accept("iOS " + ios.name + " " + ios.strength + "% · " + measured.length + " entries, max delta " + delta);
                }
            } else log.accept("iOS fixtures unavailable");
        } finally {
            app.deleteSharedPreferences(key);
            remove(temp);
        }
    }

    private static void remove(File file) {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) remove(child);
        file.delete();
    }

    private static SmartLook algorithm() {
        SmartAnalysis[] scenes = {new SmartAnalysis(new int[]{Color.BLACK}, .24), flat(230, 138, 60),
            flat(210, 228, 240), flat(42, 14, 24), flat(80, 135, 160)};
        for (int i = 0; i < scenes.length; i++) {
            SmartAnalysis s = scenes[i];
            check(s.scene == SmartAnalysis.Scene.values()[i], "scene " + i);
            check(s.scene.choices.length == 3, "three choices");
            float[][] values = new float[3][];
            int j = 0;
            for (String name : s.scene.choices) {
                SmartLook look = s.recommendation(name, s.scene);
                values[j++] = look.table(look.protectSkin);
            }
            check(!Arrays.equals(values[0], values[1]) && !Arrays.equals(values[1], values[2]) &&
                !Arrays.equals(values[0], values[2]), "distinct looks");
        }
        SmartAnalysis neutral = flat(128, 128, 128);
        SmartLook match = neutral.matching(flat(225, 189, 154));
        check(match.strength == 65 && match.protectSkin && !match.syncLight, "defaults");
        SmartLook full = match.with(100, true, false);
        check(full.samePalette(match.with(42, false, true)), "same palette after intensity and toggle changes");
        check(!full.samePalette(neutral.matching(neutral)), "same name, different palette");
        float[] normal = full.table(false), skin = full.table(true);
        int gray = ((8 * 17 + 8) * 17 + 8) * 3, warm = ((7 * 17 + 9) * 17 + 12) * 3;
        check(normal[gray] > normal[gray + 2] && skin[gray] == normal[gray], "warm gray");
        double y = normal[gray] * .2126 + normal[gray + 1] * .7152 + normal[gray + 2] * .0722;
        check(Math.abs(y - .5) < .0001, "preserve luma");
        check(Math.abs(skin[warm] - .75) < .3 * Math.abs(normal[warm] - .75), "skin protection");
        check(full.with(100, true, true).table(true)[gray] > normal[gray], "match light");
        check(neutral.matching(neutral).table(true)[warm] == .75f, "self match");
        return match;
    }

    // 在真实 NEF 上叠加智能配方、专业调色和局部补光。顺时针旋转再镜像后，圆心从 (x,y) 变为 (y,x)。
    private static void combinedNef(Shot shot, Engine engine, SmartLook grade, Consumer<String> log) throws Exception {
        Edit base = new Edit();
        base.raw[0] = 26;
        base.smart = grade;
        base.pro = new ProColor();
        base.pro.values[4] = 20;
        base.pro.values[25] = 5;
        base.turns = 1;
        base.mirror = true;
        Edit local = base.copy();
        local.local = new LocalEdits();
        LocalEdits.Layer spot = new LocalEdits.Layer(LocalEdits.RADIAL);
        spot.x = .32f;
        spot.y = .64f;
        spot.ev = 80;
        spot.radius = 165;
        local.local.layers.add(spot);
        Edit reopened = Edit.read(local.json());
        for (int edge : new int[]{406, 0}) {
            Bitmap before = edge == 0 ? engine.export(shot, base, 0) : engine.proof(shot, base, edge);
            int w = before.getWidth(), h = before.getHeight();
            if (edge == 0) check(w == shot.height && h == shot.width, "full NEF after rotation");
            Bitmap small = Bitmap.createScaledBitmap(before, 288, 432, true);
            if (edge == 0) before.recycle();
            Bitmap after = edge == 0 ? engine.export(shot, reopened, 0) : engine.proof(shot, reopened, edge);
            check(w == after.getWidth() && h == after.getHeight(), "local effect keeps frame");
            Bitmap result = Bitmap.createScaledBitmap(after, 288, 432, true);
            if (edge == 0) after.recycle();
            int inside = 0, gain = 0, outside = 0;
            for (int y = 0; y < 432; ++y) for (int x = 0; x < 288; ++x) {
                double radius = Math.hypot(x - 288 * .64, y - 432 * .32) / 288;
                int delta = Color.green(result.getPixel(x, y)) - Color.green(small.getPixel(x, y));
                if (radius < .10) { inside++; gain += delta; }
                if (radius > .23) outside = Math.max(outside, Math.abs(delta));
            }
            small.recycle();
            result.recycle();
            log.accept("Rotated NEF " + w + "x" + h + " mean green lift " + gain / (double) inside +
                " outside max green delta " + outside);
            check(gain > inside * 2 && outside <= 1, "mask tracks rotated NEF in preview and original size");
        }
    }

    private static void portable(SmartLook look, Films films) throws Exception {
        byte[] data = look.fileData(false);
        SmartLook read = SmartLook.importFile(new ByteArrayInputStream(data));
        check(read.json().toString().equals(look.json().toString()), "portable JSON roundtrip");
        String name = films.install("smart.cube", new ByteArrayInputStream(look.fileData(true)));
        check(Arrays.equals(films.lut(name).rgb, look.table(false)), "cube roundtrip");
        check(SmartLook.read(look.json().put("strength", 101)) == null, "amount");
        check(SmartLook.read(look.json().put("version", 99)) == null, "version");
        check(SmartLook.read(look.json().put("warmth", new JSONArray("[1,2]"))) == null, "missing band");
        check(SmartLook.read(look.json().put("light", new JSONArray("[65,1,2]"))) == null, "bounds");
        check(SmartLook.read(look.json().put("protectSkin", "true")) == null, "boolean");
        check(SmartLook.read(look.json().put("name", " ")) == null, "name");
        String deep = "0";
        for (int i = 0; i < 45; i++) deep = "[" + deep + "]";
        String json = look.json().toString();
        for (String invalid : new String[]{json + "{}", "{\"extra\":" + deep + "," + json.substring(1)}) {
            try {
                SmartLook.importFile(new ByteArrayInputStream(invalid.getBytes(java.nio.charset.StandardCharsets.UTF_8)));
                throw new AssertionError("unexpected JSON nesting or trailing input");
            } catch (IOException expected) { }
        }
        try {
            SmartLook.importFile(new ByteArrayInputStream(new byte[SmartLook.MAX_BYTES + 1]));
            throw new AssertionError("oversized data");
        } catch (IOException expected) { }
    }

    private static void batch(Library library, SharedPreferences preferences, SmartLook grade, Context ctx) throws Exception {
        SmartShelf shelf = new SmartShelf(preferences);
        SmartLook look = shelf.save(grade, "  暖色  ", null);
        try {
            shelf.save(grade, look.name, null);
            throw new AssertionError("duplicate");
        } catch (IOException expected) { }
        SmartLook saved = shelf.save(look, "夏日", "暖色");
        check(new SmartShelf(preferences).all().get(0).name.equals("夏日"), "rename and reopen");
        Shot first = library.sample(1), second = library.sample(2);
        Edit value = new Edit();
        value.knobs[0] = 35;
        value.film = "海盐";
        value.auto = true;
        value.mix = 63;
        value.crop.set(.1f, .1f, .9f, .8f);
        value.mark = 2;
        value.body = "Z50II";
        value.raw[0] = -37;
        check(!value.json().has("smart") && Edit.read(value.json()).smart == null, "legacy recipe");
        library.edit(first, value);
        List<Shot> shots = Arrays.asList(first, second);
        second.archived = true;
        List<Shot> retry = library.applySmart(shots, saved, false);
        check(retry.size() == 1 && retry.contains(second) && second.edit.smart == null, "unavailable not changed");
        second.archived = false;
        check(library.applySmart(retry, saved, true).isEmpty(), "only retry failed photos");
        library.undo();
        check(first.edit.smart == null && second.edit.smart == null, "one undo after retry");
        check(library.applySmart(shots, saved, false).isEmpty(), "smart batch succeeded");
        shelf.remove(saved.name);
        check(shelf.all().isEmpty(), "removed from shelf");
        Library fresh = new Library(ctx);
        fresh.load();
        Edit expected = value.copy();
        expected.smart = saved;
        check(fresh.get(first.id).edit.json().toString().equals(expected.json().toString()), "only smart changed");
        check(fresh.get(second.id).edit.styled(), "smart-only counts as edited");
        Edit changed = second.edit.copy();
        changed.knobs[1] = 35;
        library.edit(second, changed);
        library.undo();
        check(value.json().toString().equals(first.edit.json().toString()), "undo all saved fields");
        check(second.edit.knobs[1] == 35 && second.edit.smart != null, "later edits retained");
        check(!library.hasUndo(), "undo consumed");
    }

    private static void photos(Library library, Engine engine, SmartLook grade, Consumer<String> log) throws Exception {
        for (int i = 0; i < Shot.SAMPLES.length; i++) {
            Shot shot = library.sample(i);
            Bitmap image = Engine.source(shot, new Edit(), 660);
            SmartAnalysis analysis = SmartAnalysis.measure(image, true);
            log.accept(Shot.LABELS[i] + " · " + analysis.scene.title + " · eye ratio " + Tone.measure(image).eyeFraction);
            if (i == 2) check(analysis.scene == SmartAnalysis.Scene.DAYLIGHT, "day");
            if (i == 3) check(analysis.scene == SmartAnalysis.Scene.NIGHT, "night");
            Edit e = new Edit();
            e.auto = true;
            e.film = "海盐";
            e.mix = 64;
            e.knobs[0] = 20;
            e.turns = 1;
            e.crop.set(.05f, .1f, .80f, .90f);
            e.border = 1;
            Bitmap before = engine.export(shot, e, 660);
            e.smart = grade.with(0, true, true);
            check(before.sameAs(engine.export(shot, e, 660)), "zero bypass");
            e.smart = grade;
            Bitmap after = engine.export(shot, e, 660);
            check(!before.sameAs(after), "changes result");
            check(before.getWidth() == after.getWidth() && before.getHeight() == after.getHeight(), "same dimensions");
            check(before.getPixel(1, 1) == after.getPixel(1, 1), "frame ungraded");
            e.smart = null;
            check(before.sameAs(engine.export(shot, e, 660)), "removal restores edited result");
            e.mix = 0;
            e.smart = grade;
            Bitmap disabled = engine.export(shot, e, 406);
            e.film = "missing-lut";
            check(disabled.sameAs(engine.export(shot, e, 406)), "no missing LUT error at zero strength");
            e.mix = 10;
            try {
                engine.export(shot, e, 406);
                throw new AssertionError("active missing LUT must be reported");
            } catch (IOException expected) { }
        }
    }
}
