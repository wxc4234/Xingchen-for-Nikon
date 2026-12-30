package com.wxc.xingchen;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.text.InputType;
import android.view.Gravity;
import android.widget.EditText;
import java.text.Normalizer;
import java.util.*;
import java.util.function.Consumer;
import java.util.function.Supplier;

final class FriendPicks extends Ui {
    private static final int LIMIT = 65_536;
    private final Supplier<List<Shot>> current;
    private final Consumer<Set<String>> select;

    FriendPicks(MainActivity a, Supplier<List<Shot>> current, Consumer<Set<String>> select) {
        super(a);
        this.current = current;
        this.select = select;
    }

    private static String key(String name) {
        return Normalizer.normalize(name.trim(), Normalizer.Form.NFC).toLowerCase(Locale.ROOT);
    }

    private static boolean isFilename(String name) {
        if (name.trim().isEmpty() || name.equals(".") || name.equals("..")) return false;
        for (int i = 0; i < name.length(); i++) {
            char c = name.charAt(i);
            if (c == '/' || c == '\\' || c == '\uFEFF' || c == '\u2028' || c == '\u2029' ||
                Character.isISOControl(c)) return false;
        }
        return true;
    }

    static String textFor(List<Shot> shots) {
        StringBuilder text = new StringBuilder();
        Set<String> names = new HashSet<>();
        for (Shot shot : shots) {
            if (!isFilename(shot.name)) throw new IllegalArgumentException("文件名含有路径或换行，请取消勾选后重试。");
            if (!names.add(key(shot.name))) throw new IllegalArgumentException("所选照片有重名，请分开复制。");
            if (text.length() > 0) text.append('\n');
            text.append(shot.name);
            if (text.length() > LIMIT) throw new IllegalArgumentException("清单过长，请分批复制。");
        }
        if (text.length() == 0) throw new IllegalArgumentException("请先选择照片。");
        return text.toString();
    }

    static void copy(MainActivity a, List<Shot> shots) {
        try {
            String text = textFor(shots);
            ClipboardManager board = a.getSystemService(ClipboardManager.class);
            if (board == null) { a.toast("剪贴板不可用"); return; }
            board.setPrimaryClip(ClipData.newPlainText("选片清单", text));
            a.toast("已复制 " + shots.size() + " 个文件名");
        } catch (IllegalArgumentException | SecurityException error) { a.toast(MainActivity.explain(error)); }
    }

    // 只匹配当前筛选范围内唯一的完整文件名。即使主文件名相同，也不替换 RAW 和 JPEG。
    static final class Result {
        final Set<String> ids = new LinkedHashSet<>();
        final List<String> matches = new ArrayList<>(), missing = new ArrayList<>(), ambiguous = new ArrayList<>();

        Result(String text, List<Shot> shots) {
            if (text.length() > LIMIT) throw new IllegalArgumentException("清单过长，请分批匹配。");
            if (text.startsWith("\uFEFF")) text = text.substring(1);
            Map<String, Shot> index = new HashMap<>();
            Set<String> duplicates = new HashSet<>(), seen = new HashSet<>();
            for (Shot shot : shots) {
                if (!isFilename(shot.name)) continue;
                String key = key(shot.name);
                if (index.put(key, shot) != null) duplicates.add(key);
            }
            for (String raw : text.split("[\\r\\n\\u000B\\f\\u0085\\u2028\\u2029]")) {
                String line = raw.trim();
                String key = key(line);
                if (key.isEmpty() || !seen.add(key)) continue;
                Shot shot = index.get(key);
                if (shot == null) missing.add(line);
                else if (duplicates.contains(key)) ambiguous.add(line);
                else { ids.add(shot.id); matches.add(shot.name); }
            }
            if (seen.isEmpty()) throw new IllegalArgumentException("请先输入完整文件名，每行一个。");
        }
    }

    void input(String initial) {
        Sheet s = new Sheet("好友选片");
        s.info("每行一个完整文件名，含扩展名。仅匹配当前列表的 " + current.get().size() +
            " 张照片。好友可在「导出」中复制选片清单。");
        EditText field = fill(s.body, new EditText(a), 146);
        field.setHint("粘贴选片清单");
        field.setContentDescription("选片清单");
        field.setTextSize(15);
        field.setTextColor(FG);
        field.setHintTextColor(MUTED);
        field.setBackground(round(RAISED, 12));
        field.setGravity(Gravity.TOP | Gravity.START);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE |
            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        pad(field, 14, 12);
        field.setText(initial);
        gap(s.body, 14);
        fill(s.body, button("预览匹配结果", true, () -> {
            String text = field.getText().toString();
            try { preview(text, new Result(text, current.get())); }
            catch (IllegalArgumentException error) { field.setError(error.getMessage()); }
        }), 49);
        s.show();
    }

    private void preview(String text, Result result) {
        Sheet s = new Sheet("好友选片");
        s.info("只勾选唯一匹配的照片，不改评级和调色。重名时可先缩小图库范围。");
        if (!result.ids.isEmpty()) {
            s.main("确认选中 " + result.ids.size() + " 张", () -> {
                // 接收新照片时可能出现同名项，提交前再次核对。
                Result checked = new Result(text, current.get());
                if (result.ids.equals(checked.ids)) select.accept(checked.ids);
                else { a.toast("图库已变化，请重新核对"); preview(text, checked); }
            });
        }
        fill(s.body, link("修改清单", () -> input(text)), 44);
        if (!result.ambiguous.isEmpty()) s.info("重名 " + result.ambiguous.size() + " 项\n" + String.join("\n", result.ambiguous));
        if (!result.missing.isEmpty()) s.info("当前列表找不到 " + result.missing.size() + " 项\n" + String.join("\n", result.missing));
        if (!result.matches.isEmpty()) s.info("匹配 " + result.matches.size() + " 张\n" + String.join("\n", result.matches));
        s.show();
    }
}
