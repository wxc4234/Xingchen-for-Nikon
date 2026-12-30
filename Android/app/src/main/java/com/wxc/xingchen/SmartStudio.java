package com.wxc.xingchen;

import android.app.Activity;
import android.app.Dialog;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Insets;
import android.media.ExifInterface;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.function.Consumer;
import static android.view.Gravity.*;

// 独立草稿，只有「应用」回调能修改编辑器。不将临时参考图加入图库。
final class SmartStudio extends Ui {
    private static final int REFERENCE = 41, IMPORT = 42, JSON = 43, CUBE = 44;
    private final Shot shot;
    private final Edit original;
    private final Consumer<SmartLook> apply;
    private final Runnable refresh;
    private final Dialog dialog;
    private ImageView photo;
    private ProgressBar spinner;
    private TextView status, accept;
    private View save, export;
    private LinearLayout pane;
    private Bitmap source, quick, before, current, reference, small;
    private Tone tone;
    private SmartAnalysis analysis;
    private SmartAnalysis.Scene scene;
    private SmartLook draft, matched, outgoing;
    private int panel;
    private boolean extra, comparing, reading, failed, shelfChanged;
    private String suggestion;
    private volatile boolean closed;
    private volatile int frameID;
    private boolean rendering, sliding;

    SmartStudio(MainActivity activity, Shot shot, Edit edit, Consumer<SmartLook> apply, Runnable refresh) {
        super(activity);
        this.shot = shot;
        this.original = edit.copy();
        this.apply = apply;
        this.refresh = refresh;
        dialog = new Dialog(a, android.R.style.Theme_Material_NoActionBar);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setOnDismissListener(d -> {
            closed = true;
            if (a.smartStudio == this) a.smartStudio = null;
            if (shelfChanged && !a.isDestroyed() && a.editor != null) refresh.run();
        });
    }

    void close() {
        closed = true;
        dialog.dismiss();
    }

    void show() {
        mount();
        dialog.show();
        dialog.getWindow().setLayout(M, M);
        a.develop.execute(() -> {
            try {
                source = Engine.source(shot, original, 1440);
                if (closed) return;
                quick = Engine.fit(source, 760);
                if (original.auto) tone = Tone.measure(source);
                Bitmap entry = a.engine.compose(source, shot, original, tone, original, false, false);
                Edit clean = original.copy();
                clean.smart = null;
                clean.border = clean.mark = 0;
                Bitmap image = a.engine.compose(quick, shot, clean, tone, original, false, false);
                SmartAnalysis result = SmartAnalysis.measure(image, true);
                Bitmap thumb = Engine.fit(quick, 216);
                a.main.post(() -> {
                    if (closed) return;
                    before = current = entry;
                    small = thumb;
                    analysis = result;
                    scene = result.scene;
                    draft = original.smart == null ? analysis.recommendation(scene.choices[0], scene) : original.smart;
                    if (draft.reference) panel = 1;
                    else if (original.smart != null && a.smartShelf.all().stream()
                        .anyMatch(v -> v.name.equals(draft.name) && v.samePalette(draft))) panel = 2;
                    else if (!Arrays.asList(scene.choices).contains(draft.name)) {
                        extra = Arrays.asList(SmartAnalysis.MORE).contains(draft.name);
                        if (!extra) for (SmartAnalysis.Scene choice : SmartAnalysis.Scene.values()) {
                            if (Arrays.asList(choice.choices).contains(draft.name)) scene = choice;
                        }
                    }
                    photo.setImageBitmap(entry);
                    update();
                });
            } catch (Exception | OutOfMemoryError error) {
                a.main.post(() -> {
                    if (!closed) { close(); a.toast(MainActivity.explain(error)); }
                });
            }
        });
    }

    void mount() {
        if (closed) return;
        LinearLayout page = col();
        page.setBackgroundColor(BG);
        page.setOnApplyWindowInsetsListener((v, bars) -> {
            Insets in = MainActivity.bars(bars);
            v.setPadding(in.left, in.top, in.right, in.bottom);
            return bars;
        });
        LinearLayout top = fill(page, row(), 50);
        TextView cancel = put(top, link("取消", this::close), 68, M);
        cancel.setTextColor(FG);
        flex(top, centered("智能出片", 17, FG, true), M);
        accept = put(top, link("应用", () -> {
            SmartLook selected = draft == null || draft.strength == 0 ? null : draft;
            apply.accept(selected);
            close();
        }), 68, M);
        boolean wide = a.getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
        LinearLayout layout = put(page, wide ? row() : col(), M, 0, 1);
        FrameLayout stage = new FrameLayout(a);
        stage.setBackgroundColor(Color.BLACK);
        if (wide) flex(layout, stage, M);
        else put(layout, stage, M, 0, 1);
        photo = layer(stage, new ImageView(a), M, M, CENTER);
        photo.setImageBitmap(current);
        photo.setContentDescription("智能出片预览");
        photo.setScaleType(ImageView.ScaleType.FIT_CENTER);
        photo.setOnTouchListener((v, ev) -> {
            switch (ev.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    comparing = true;
                    photo.setImageBitmap(before);
                    break;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    comparing = false;
                    photo.setImageBitmap(current);
                    break;
            }
            state();
            return true;
        });
        spinner = layer(stage, new ProgressBar(a), 25, 25, TOP | END);
        spinner.setTranslationX(-dp(12));
        spinner.setTranslationY(dp(12));
        pane = col();
        if (wide) put(layout, scroll(pane), Math.min(380, a.getResources().getConfiguration().screenWidthDp / 2), M);
        else if (a.getResources().getConfiguration().screenHeightDp < 620) fill(layout, scroll(pane), 256);
        else fill(layout, pane, W);
        pad(pane, 15, 4, 15, 9);
        dialog.setContentView(page);
        page.requestApplyInsets();
        comparing = false;
        controls();
        if (sliding) { sliding = false; render(false); }
    }

    private void state() {
        if (closed) return;
        boolean ready = analysis != null && !reading;
        spinner.setVisibility(ready ? View.GONE : View.VISIBLE);
        boolean active = draft != null && draft.strength > 0;
        accept.setEnabled(ready && !sliding && !rendering && !failed && (original.smart != null || active));
        if (save != null && export != null) {
            boolean canSave=ready && !sliding && !rendering && !failed &&
                (active || SmartLook.combining(null,original.pro)!=null);
            save.setEnabled(canSave);
            export.setEnabled(canSave);
            save.setAlpha(save.isEnabled() ? 1 : .4f);
            export.setAlpha(export.isEnabled() ? 1 : .4f);
        }
        accept.setAlpha(accept.isEnabled() ? 1 : .4f);
        String reason = panel == 0 && !extra && draft != null && !draft.reference && scene != null ? " · " + scene.reason() : "";
        status.setText(comparing ? "进入前" : reading ? "正在读取…" : analysis == null ? "分析照片…" :
            draft == null ? "未应用效果" : draft.name + reason);
    }

    private void update() {
        controls();
        render(false);
    }

    // 复用同一份 RAW 解码，拖动中使用小图。最后一次请求优先，旧结果不回写新选择。
    private void render(boolean live) {
        if (closed || analysis == null) return;
        if (matched != null && matched.samePalette(draft)) matched = draft;
        int id = ++frameID;
        rendering = true;
        state();
        Edit value = original.copy();
        value.smart = draft;
        a.develop.execute(() -> {
            if (closed || id != frameID) return;
            try {
                Bitmap frame = a.engine.compose(live ? quick : source, shot, value, tone, original, false, false);
                a.main.post(() -> {
                    if (closed || id != frameID) return;
                    failed = false;
                    rendering = false;
                    current = frame;
                    if (!comparing) photo.setImageBitmap(current);
                    state();
                });
            } catch (Exception | OutOfMemoryError error) {
                a.main.post(() -> {
                    if (closed || id != frameID) return;
                    failed = true;
                    rendering = false;
                    state();
                    a.toast(MainActivity.explain(error));
                });
            }
        });
    }

    private void controls() {
        pane.removeAllViews();
        save = export = null;
        LinearLayout row = fill(pane, row(), 29);
        status = flex(row, label("", 12, FG, true), M);
        put(row, label("按住照片对比", 12, MUTED, false), W, M);
        state();
        LinearLayout tabs = fill(pane, row(), 39);
        tabs.setBackground(round(TILE, 12));
        pad(tabs, 3, 3);
        String[] titles = {"推荐", "参考图", "我的滤镜"};
        for (int i = 0; i < titles.length; i++) {
            int index = i;
            TextView item = flex(tabs, centered(titles[i], 14, panel == i ? FG : MUTED, true), M);
            if (i == panel) item.setBackground(round(0xff38393d, 10));
            item.setSelected(i == panel);
            touch(item, () -> { if (!reading) { panel = index; controls(); } });
        }
        if (analysis == null || reading) {
            fill(pane, hint(reading ? "在本机分析参考图…" : "正在分析画面…"), 222);
            return;
        }
        LinearLayout content = fill(pane, col(), 137);
        if (panel == 0) recommendations(content);
        else if (panel == 1) references(content);
        else personal(content);
        boolean match = draft != null && draft.reference;
        if (draft != null) {
            slider(pane, match ? "匹配强度" : "优化强度", 0, 100, draft.strength, draft.hasPro()?100:match ? 65 : 85, new SliderAction() {
                public void start() { sliding = true; state(); }
                public void update(int value) {
                    if (draft == null) return;
                    draft = draft.with(value, draft.protectSkin, draft.syncLight);
                    state();
                    render(true);
                }
                public void finish() { sliding = false; render(false); }
                public String format(int value) { return value + "%"; }
            });
        } else fill(pane, hint("选择一种效果后可调整强度"), 43);
        LinearLayout bottom = fill(pane, row(), 47);
        TextView clear = put(bottom, link("移除效果", () -> { draft = null; update(); }), W, M);
        clear.setTextColor(draft == null ? MUTED : FG);
        clear.setEnabled(draft != null);
        stretch(bottom);
        save = put(bottom, link("存为个人滤镜", this::saveMenu), W, M);
        export = put(bottom, icon("upload", "导出配方", GOLD, false, this::exportMenu), 43, M);
        state();
    }

    private void recommendations(LinearLayout parent) {
        LinearLayout head = fill(parent, row(), 44);
        TextView title = put(head, link((scene == analysis.scene ? "识别为" : "场景") + " · " + scene.title + " ﹀", this::scenes), W, M);
        title.setTextColor(FG);
        title.setContentDescription("切换场景");
        stretch(head);
        put(head, link(extra ? "场景推荐" : "更多风格", () -> { extra = !extra; controls(); }), W, M);
        List<SmartLook> values = new ArrayList<>();
        for (String name : extra ? SmartAnalysis.MORE : scene.choices) values.add(analysis.recommendation(name, scene));
        strip(parent, values, false);
    }

    private void scenes() {
        Sheet s = new Sheet("切换场景");
        for (SmartAnalysis.Scene choice : SmartAnalysis.Scene.values()) {
            s.option(null, choice.title + (choice == analysis.scene ? " · 自动识别" : ""), String.join("  /  ", choice.choices), () -> {
                scene = choice;
                extra = false;
                draft = analysis.recommendation(choice.choices[0], scene);
                update();
            });
        }
        s.show();
    }

    private void strip(LinearLayout parent, List<SmartLook> choices, boolean personal) {
        LinearLayout row = scrollRow(parent, 93, 2);
        for (SmartLook look : choices) {
            boolean selected = look.samePalette(draft) && draft.name.equals(look.name);
            LinearLayout tile = put(row, col(), 73, 87);
            tile.setContentDescription(look.name);
            tile.setSelected(selected);
            ImageView image = fill(tile, new ImageView(a), 60);
            image.setScaleType(ImageView.ScaleType.CENTER_CROP);
            clip(image, 11);
            if (selected) image.setForeground(outlined(0, 11, GOLD, 2.4f));
            fill(tile, centered(look.name, 12, selected ? GOLD : FG, true), 27);
            touch(tile, () -> {
                if (selected && !personal) { draft = null; update(); return; }
                draft = !personal && draft != null && !draft.reference ?
                    look.with(draft.strength, look.protectSkin, look.syncLight) : look;
                update();
            });
            if (personal) tile.setOnLongClickListener(v -> { manage(look); return true; });
            // 和大图的叠加顺序相同，局部、裁切和专业参数变化后不能复用旧缩略图。
            Edit effect = original.copy();
            effect.smart = look;
            effect.border = effect.mark = 0;
            a.art(image, "smart:" + shot.id + effect.previewKey(),
                () -> a.engine.compose(small, shot, effect, tone, original, false, false));
            if (selected) reveal(tile);
            gap(row, 11);
        }
    }

    private void references(LinearLayout parent) {
        parent.setGravity(CENTER_VERTICAL);
        LinearLayout row = fill(parent, row(), 68);
        boolean usingReference = draft != null && draft.reference;
        boolean fromPhoto = matched != null && matched.samePalette(draft);
        if (reference != null && (!usingReference || fromPhoto)) {
            ImageView thumb = put(row, new ImageView(a), 58, 62);
            thumb.setScaleType(ImageView.ScaleType.CENTER_CROP);
            thumb.setImageBitmap(reference);
            thumb.setContentDescription(draft != null && draft.reference ? "更换参考图" : "使用上次参考图");
            clip(thumb, 9);
            touch(thumb, () -> {
                if (draft != null && draft.reference) pick(REFERENCE);
                else { draft = matched; update(); }
            });
            gap(row, 12);
        }
        TextView pick = flex(row, button(reference == null && !usingReference ? "从相册选择" : "更换参考图",
            false, () -> pick(REFERENCE)), 45);
        pad(pick, 2, 0);
        gap(row, 8);
        put(row, link("图库与样片", this::samples), W, 44);
        if (draft != null && draft.reference) {
            LinearLayout toggles = fill(parent, row(), 45);
            toggle(toggles, "肤色保护", draft.protectSkin, value -> {
                draft = draft.with(draft.strength, value, draft.syncLight);
                render(false);
            });
            toggle(toggles, "同步明暗", draft.syncLight, value -> {
                draft = draft.with(draft.strength, draft.protectSkin, value);
                render(false);
            });
            if (suggestion != null && fromPhoto) fill(parent, hint(suggestion), 22);
        } else fill(parent, hint("从参考图提取色温和影调，仅在本机处理。"), 40);
    }

    private void toggle(LinearLayout row, String title, boolean active, Consumer<Boolean> change) {
        CheckBox box = flex(row, new CheckBox(a), M);
        box.setText(title);
        box.setTextColor(FG);
        box.setTextSize(14);
        box.setChecked(active);
        box.setOnCheckedChangeListener((v, enabled) -> change.accept(enabled));
    }

    private void personal(LinearLayout parent) {
        LinearLayout head = fill(parent, row(), 44);
        List<SmartLook> looks = a.smartShelf.all();
        flex(head, label(looks.isEmpty() ? "个人滤镜" : "长按滤镜可管理", 13, MUTED, false), M);
        put(head, link("导入配方", () -> pick(IMPORT)), W, M);
        if (looks.isEmpty()) fill(parent, hint("选好效果后，点「存为个人滤镜」\n即可用于其他照片或在图库批量调色。"), 90);
        else strip(parent, looks, true);
    }

    private void saveMenu() {
        SmartLook professional=SmartLook.combining(null,original.pro);
        if(professional==null) {if(draft!=null) name(draft,false);return;}
        Sheet sheet=new Sheet("存为个人滤镜");
        if(draft!=null && draft.strength>0) {
            SmartLook combined=SmartLook.combining(draft,original.pro);
            if(combined!=null) sheet.option("filters","智能与专业调色",null,()->name(combined,false,true));
            sheet.option("auto","当前智能效果",null,()->name(draft,false));
        }
        sheet.option("tune","仅专业调色","HSL、RGB 曲线、分级和去朦胧",()->name(professional,false,true));
        sheet.show();
    }

    private void name(SmartLook value, boolean rename) {name(value,rename,false);}
    private void name(SmartLook value, boolean rename,boolean keepDraft) {
        Sheet sheet = new Sheet(rename ? "重命名滤镜" : "存为个人滤镜");
        String title = value.name;
        if (!rename) {
            List<String> names = new ArrayList<>();
            for (SmartLook look : a.smartShelf.all()) names.add(look.name);
            String prefix = title.substring(0, title.offsetByCodePoints(0, Math.min(16, title.codePointCount(0, title.length()))));
            int suffix = 2;
            while (names.contains(title)) title = prefix + " " + suffix++;
        }
        EditText field = sheet.input("滤镜名称", title);
        field.selectAll();
        sheet.info(value.hasPro()?"包含 HSL、RGB 曲线、分级和去朦胧。保留当前手动修改，不复制黑白场、纹理、局部选区和照片。":
            "只保存智能调色参数和强度，不保存照片、定位或人脸信息。");
        fill(sheet.body, button("保存", true, () -> {
            try {
                SmartLook saved = a.smartShelf.save(value, field.getText().toString(), rename ? value.name : null);
                shelfChanged = true;
                if (!rename && !keepDraft) draft = saved;
                else if (rename && value.samePalette(draft) && draft.name.equals(value.name)) draft = draft.named(saved.name);
                sheet.close();
                panel = 2;
                update();
                a.toast("已保存，可在图库批量调色");
            } catch (IOException invalid) { field.setError(invalid.getMessage()); }
        }), 49);
        sheet.show();
    }

    private void manage(SmartLook value) {
        Sheet s = new Sheet(value.name);
        s.option("bookmark", "另存副本", null, () -> name(value, false));
        s.option("tune", "重命名", null, () -> name(value, true));
        s.option("close", "删除", "已调色的照片不受影响", () ->
            confirm("删除「" + value.name + "」？", "已调色的照片不受影响。", "删除", () -> {
                a.smartShelf.remove(value.name);
                shelfChanged = true;
                controls();
            }));
        s.show();
    }

    private void exportMenu() {
        Sheet s = new Sheet("导出配方");
        boolean active=draft!=null && draft.strength>0;
        if(active) {
            s.option("bookmark", "星辰配方 · JSON", "保留强度、色彩和肤色保护设置", () -> pick(JSON));
            s.option("filters", "固定颜色 · .cube", "固化当前强度，不包含肤色保护", () -> pick(CUBE));
        }
        SmartLook combined=active?SmartLook.combining(draft,original.pro):null;
        SmartLook recipe=combined!=null?combined:SmartLook.combining(null,original.pro);
        if(recipe!=null) {
            String note=combined!=null?"智能与专业调色":"仅专业调色";
            s.option("tune","专业配方 · JSON",note,()->pick(JSON,recipe));
            s.option("filters","专业颜色 · .cube",note+"，不含肤色保护",()->pick(CUBE,recipe));
        }
        s.show();
    }

    // 横向滚动只为视口附近的照片创建缩略图，打开大图库时不排队解码全部原片。
    private void referenceRow(Sheet sheet, List<Shot> shots) {
        LinearLayout gallery = scrollRow(sheet.body, 124, 0);
        HorizontalScrollView scroll = (HorizontalScrollView) gallery.getParent();
        int stride = dp(98) + dp(10);
        class WindowedRow {
            int start = -1, end = -1;

            void show(int x) {
                int visible = Math.max(6, scroll.getWidth() / stride + 2);
                int left = Math.max(0, x / stride);
                if (start >= 0 && start <= left && (end == shots.size() || left + visible < end)) return;
                start = Math.max(0, left - 3);
                end = Math.min(shots.size(), left + visible + 4);
                gallery.removeAllViews();
                gallery.setPadding(start * stride, 0, (shots.size() - end) * stride, 0);
                for (int i = start; i < end; i++) {
                    Shot candidate = shots.get(i);
                    LinearLayout tile = put(gallery, col(), 98, M);
                    ImageView thumb = fill(tile, new ImageView(a), 94);
                    thumb.setScaleType(ImageView.ScaleType.CENTER_CROP);
                    clip(thumb, 10);
                    a.thumbnail(thumb, candidate);
                    fill(tile, centered(candidate.name, 12, FG, true), 27);
                    touch(tile, () -> {
                        sheet.close();
                        Edit settings = candidate.edit.copy();
                        settings.mark = settings.border = 0;
                        runFile(() -> analyzeReference(a.engine.export(candidate, settings, 512)), SmartStudio.this::useReference);
                    });
                    gap(gallery, 10);
                }
            }
        }
        WindowedRow row = new WindowedRow();
        row.show(0);
        scroll.setOnScrollChangeListener((v, x, y, oldX, oldY) -> row.show(x));
    }

    private void samples() {
        Sheet s = new Sheet("选择参考图");
        List<Shot> local = a.library.all();
        local.removeIf(p -> p.id.equals(shot.id) || p.archived);
        if (!local.isEmpty()) {
            s.head("星辰图库");
            referenceRow(s, local);
        }
        s.head("内置样片");
        LinearLayout line = null;
        for (int i = 0; i < Shot.SAMPLES.length; i++) {
            int index = i;
            if (i % 2 == 0) line = fill(s.body, row(), 204);
            else gap(line, 13);
            LinearLayout tile = flex(line, col(), M);
            ImageView image = fill(tile, new ImageView(a), 161);
            clip(image, 12);
            image.setScaleType(ImageView.ScaleType.CENTER_CROP);
            a.asset(image, Shot.SAMPLES[i], 4);
            fill(tile, centered(Shot.LABELS[i], 13, FG, true), 34);
            touch(tile, () -> {
                s.close();
                loadReference(() -> a.getAssets().open(Shot.SAMPLES[index]));
            });
        }
        s.show();
    }

    private void pick(int request) {pick(request,draft);}
    private void pick(int request,SmartLook color) {
        boolean output = request == JSON || request == CUBE;
        Intent intent = new Intent(output ? Intent.ACTION_CREATE_DOCUMENT : Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType(request == REFERENCE ? "image/*" : request == IMPORT ? "*/*" :
            request == JSON ? "application/json" : "application/octet-stream");
        if (output) {
            outgoing = color;
            intent.putExtra(Intent.EXTRA_TITLE, request == JSON ? "Xingchen.json" : "Xingchen.cube");
        }
        try {
            if (request == REFERENCE && Build.VERSION.SDK_INT >= 33) {
                try {
                    a.startActivityForResult(new Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*"), request);
                    return;
                } catch (ActivityNotFoundException unavailable) {
                    // 未安装照片选择器的系统仍可从文档提供程序读取图片。
                }
            }
            a.startActivityForResult(intent, request);
        } catch (ActivityNotFoundException | SecurityException ex) {
            a.toast("系统选择器不可用");
        }
    }

    boolean result(int request, int result, Intent data) {
        if (request < REFERENCE || request > CUBE) return false;
        SmartLook value = outgoing;
        outgoing = null;
        if (closed || result != Activity.RESULT_OK || data == null) return true;
        Uri uri = data.getData();
        if (uri == null || !"content".equals(uri.getScheme())) { a.toast("文件地址无效"); return true; }
        if (request == REFERENCE) loadReference(() -> a.getContentResolver().openInputStream(uri));
        else if (request == IMPORT) {
            runFile(() -> {
                try (InputStream input = a.getContentResolver().openInputStream(uri)) {
                    return SmartLook.importFile(input);
                }
            }, look -> {
                draft = look;
                update();
                a.toast("正在预览配方，可直接应用或存为个人滤镜");
            });
        } else if (value != null) {
            runFile(() -> {
                try (OutputStream output = a.getContentResolver().openOutputStream(uri, "wt")) {
                    if (output == null) throw new IOException("无法写入所选位置");
                    output.write(value.fileData(request == CUBE));
                }
                return "配方已导出";
            }, a::toast);
        }
        return true;
    }

    private <T> void runFile(MainActivity.Job<T> job, Consumer<T> done) {
        reading = true;
        controls();
        a.files.execute(() -> {
            try {
                T result = job.run();
                a.main.post(() -> {
                    if (closed) return;
                    reading = false;
                    controls();
                    done.accept(result);
                });
            } catch (Exception | OutOfMemoryError error) {
                a.main.post(() -> {
                    if (closed) return;
                    reading = false;
                    controls();
                    a.toast(MainActivity.explain(error));
                });
            }
        });
    }

    private void loadReference(MainActivity.Job<InputStream> open) {
        runFile(() -> {
            File temp = File.createTempFile("smart-", ".tmp", a.getCacheDir());
            try {
                try (InputStream input = open.run(); OutputStream output = new FileOutputStream(temp)) {
                    if (input == null) throw new IOException("无法打开参考图");
                    Library.copy(input, output, Library.MAX_BYTES);
                }
                int direction = 1;
                try {
                    direction = new ExifInterface(temp).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1);
                } catch (IOException ignored) { }
                Bitmap image = Engine.orient(Engine.bitmap(temp, null, 512), direction);
                return analyzeReference(image);
            } finally { temp.delete(); }
        }, this::useReference);
    }

    private Reference analyzeReference(Bitmap image) {
        SmartAnalysis target = SmartAnalysis.measure(image, false);
        return new Reference(image, analysis.matching(target), analysis.advice(target));
    }

    private void useReference(Reference result) {
        SmartLook next = result.look;
        if (draft != null && draft.reference) next = next.with(draft.strength, draft.protectSkin, draft.syncLight);
        reference = result.image;
        suggestion = result.suggestion;
        matched = draft = next;
        update();
    }

    private static final class Reference {
        final Bitmap image;
        final SmartLook look;
        final String suggestion;
        Reference(Bitmap image, SmartLook look, String suggestion) {
            this.image = image;
            this.look = look;
            this.suggestion = suggestion;
        }
    }
}
