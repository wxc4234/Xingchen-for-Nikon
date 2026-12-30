package com.wxc.xingchen;

import android.content.SharedPreferences;
import org.json.JSONArray;
import org.json.JSONException;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

// 独立于旧的 look- 预设。智能滤镜只替换智能效果，不重置用户调过的滑杆。
final class SmartShelf {
    static final String KEY = "smartLooks-v1";
    private final SharedPreferences preferences;

    SmartShelf(SharedPreferences preferences) { this.preferences = preferences; }

    List<SmartLook> all() {
        List<SmartLook> results = new ArrayList<>();
        try {
            JSONArray items = new JSONArray(preferences.getString(KEY, "[]"));
            for (int i = 0; i < items.length(); i++) {
                SmartLook look = SmartLook.read(items.optJSONObject(i));
                if (look != null) results.add(look);
            }
        } catch (JSONException ignored) { }
        return results;
    }

    SmartLook save(SmartLook source, String name, String replacing) throws IOException {
        SmartLook value = source.named(name);
        List<SmartLook> looks = all();
        looks.removeIf(item -> item.name.equals(replacing));
        for (SmartLook item : looks) {
            if (item.name.equals(value.name)) throw new IOException("已有同名个人滤镜，请换个名称");
        }
        looks.add(0, value);
        write(looks);
        return value;
    }

    void remove(String name) {
        List<SmartLook> looks = all();
        looks.removeIf(item -> item.name.equals(name));
        write(looks);
    }

    private void write(List<SmartLook> values) {
        JSONArray output = new JSONArray();
        for (SmartLook look : values) output.put(look.json());
        preferences.edit().putString(KEY, output.toString()).apply();
    }
}
