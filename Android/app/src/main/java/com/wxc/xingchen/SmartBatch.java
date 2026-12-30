package com.wxc.xingchen;

import android.graphics.Bitmap;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

final class SmartBatch extends Ui {
    private final List<Shot> eligible = new ArrayList<>();
    private final List<String> skipped = new ArrayList<>();
    private final Set<String> excluded = new HashSet<>();
    private final List<SmartLook> looks;
    private final List<TextView> buttons = new ArrayList<>();
    private SmartLook selected;
    private LinearLayout photos;
    private TextView confirm, count, previous, next;
    private int page;

    SmartBatch(MainActivity a) {
        super(a);
        looks = a.smartShelf.all();
        if (!looks.isEmpty()) selected = looks.get(0);
    }

    void start(List<Shot> shots) {
        a.task("正在选取代表照片", () -> {
            for (Shot shot : shots) {
                if (a.cancel) return false;
                if (shot.archived) skipped.add(shot.name + " · 仅支持导出原件");
                else if (!shot.file.isFile() || !shot.file.canRead() || shot.file.length() == 0) skipped.add(shot.name + " · 原片不可用");
                else {
                    try {
                        if (shot.edit.mix > 0) a.engine.films.lut(shot.edit.film);
                        eligible.add(shot);
                    } catch (IOException missing) { skipped.add(shot.name + " · 原有滤镜不可用"); }
                }
            }
            if (eligible.size() > 3) representatives();
            return !a.cancel;
        }, ready -> { if (ready) show(); });
    }

    // 用小图挑出人像、亮片、暗片，只对有限样本分析。逐页预览时才处理对应照片。
    private void representatives() {
        List<Shot> samples = new ArrayList<>(eligible.subList(0, Math.min(eligible.size(), 9)));
        List<Shot> first = new ArrayList<>();
        java.util.Map<Shot, Double> levels = new java.util.HashMap<>();
        for (Shot shot : samples) {
            if (a.cancel) return;
            try {
                Bitmap image = Library.preview(shot,320);
                SmartAnalysis stats = SmartAnalysis.measure(image, true);
                if (first.isEmpty() && stats.scene == SmartAnalysis.Scene.PORTRAIT) first.add(shot);
                levels.put(shot, stats.mid());
                image.recycle();
            } catch (IOException ignored) { }
        }
        samples.removeAll(first);
        samples.removeIf(shot -> !levels.containsKey(shot));
        samples.sort(Comparator.comparingDouble(levels::get));
        if (!samples.isEmpty()) first.add(samples.remove(samples.size() - 1));
        if (!samples.isEmpty()) first.add(samples.get(0));
        eligible.removeAll(first);
        eligible.addAll(0, first);
    }

    private void show() {
        Sheet sheet = new Sheet("个人滤镜 · 批量预览");
        if (!skipped.isEmpty()) {
            sheet.info("将跳过 " + skipped.size() + " 张\n" + String.join("\n", skipped));
        }
        if (eligible.isEmpty()) { sheet.show(); return; }
        if (eligible.stream().anyMatch(p -> p.edit.smart != null)) looks.add(null);
        if (looks.isEmpty()) { a.toast("请先保存个人滤镜"); return; }
        if (eligible.size() > 3) {
            LinearLayout pages = fill(sheet.body, row(), 40);
            previous = put(pages, link("上一组", () -> { page--; preview(); }), W, M);
            count = flex(pages, centered("", 13, MUTED, false), M);
            next = put(pages, link("下一组", () -> { page++; preview(); }), W, M);
        }
        photos = fill(sheet.body, row(), 148);
        sheet.info("点照片排除或重新加入。仅替换智能效果，保留原有调节、滤镜、裁切和水印。");
        LinearLayout choices = scrollRow(sheet.body, 50, 0);
        for (SmartLook look : looks) {
            String name = look == null ? "移除智能效果" : look.name + " · " + look.strength + "%";
            buttons.add(put(choices, chip(name, false, () -> { selected = look; preview(); }), W, 41));
            gap(choices, 9);
        }
        confirm = sheet.main("应用", () -> {
            List<Shot> targets = new ArrayList<>(eligible);
            targets.removeIf(shot -> excluded.contains(shot.id));
            commit(targets, 0);
        });
        preview();
        sheet.show();
    }

    private void preview() {
        photos.removeAllViews();
        if (count != null) {
            count.setText((page + 1) + " / " + ((eligible.size() + 2) / 3));
            enabled(previous, page > 0);
            enabled(next, page * 3 + 3 < eligible.size());
        }
        for (int i = page * 3; i < Math.min(eligible.size(), page * 3 + 3); i++) {
            Shot shot = eligible.get(i);
            boolean include = !excluded.contains(shot.id);
            Edit spec = shot.edit.copy();
            if (include) spec.smart = selected;
            if (i % 3 > 0) gap(photos, 8);
            LinearLayout tile = flex(photos, col(), M);
            tile.setContentDescription(shot.name);
            tile.setSelected(include);
            ImageView thumb = fill(tile, new ImageView(a), 116);
            clip(thumb, 10);
            thumb.setScaleType(ImageView.ScaleType.FIT_CENTER);
            a.proof(thumb, shot, spec, 406);
            fill(tile, centered(include ? "✓  " + shot.name : "已排除", 12, include ? GOLD : MUTED, true), 30);
            touch(tile, () -> {
                if (include) excluded.add(shot.id);
                else excluded.remove(shot.id);
                preview();
            });
        }
        for (int i = 0; i < buttons.size(); i++) {
            boolean on = looks.get(i) == selected;
            TextView item = buttons.get(i);
            item.setSelected(on);
            item.setBackground(round(on ? GOLD : RAISED, 25));
            item.setTextColor(on ? DARK : FG);
        }
        int total = eligible.size() - excluded.size();
        confirm.setText((selected == null ? "移除效果 · " : "应用到 ") + total + " 张");
        enabled(confirm, total > 0 && (selected != null ||
            eligible.stream().anyMatch(p -> p.edit.smart != null && !excluded.contains(p.id))));
    }

    private void enabled(TextView control, boolean active) {
        control.setEnabled(active);
        control.setAlpha(active ? 1 : .4f);
    }

    private void commit(List<Shot> targets, int applied) {
        a.task("正在批量调整", () -> a.library.applySmart(targets, selected, applied > 0), failed -> {
            a.hub.cancelSelection();
            int total = applied + targets.size() - failed.size();
            String summary = "已调整 " + total + " 张" + (skipped.isEmpty() ? "" : "，跳过 " + skipped.size() + " 张");
            if (failed.isEmpty()) { a.toast(summary + "，可在图库撤销"); return; }
            Sheet sheet = new Sheet(summary);
            sheet.info(failed.size() + " 张保存失败，请检查原件和可用空间。");
            for (Shot shot : failed) sheet.info(shot.name);
            sheet.main("仅重试失败项", () -> commit(failed, total));
            sheet.show();
        });
    }
}
