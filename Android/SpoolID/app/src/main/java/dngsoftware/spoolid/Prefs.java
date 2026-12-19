package dngsoftware.spoolid;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONException;

import java.util.ArrayList;
import java.util.List;

/** App settings. Keys match earlier releases so existing settings carry over. */
public final class Prefs {

    private final SharedPreferences prefs;

    public Prefs(Context context) {
        prefs = context.getApplicationContext().getSharedPreferences("Settings", Context.MODE_PRIVATE);
    }

    public String get(String key, String def) {
        return prefs.getString(key, def);
    }

    public boolean get(String key, boolean def) {
        return prefs.getBoolean(key, def);
    }

    public int get(String key, int def) {
        return prefs.getInt(key, def);
    }

    public long get(String key, long def) {
        return prefs.getLong(key, def);
    }

    public void put(String key, String value) {
        prefs.edit().putString(key, value).apply();
    }

    public void put(String key, boolean value) {
        prefs.edit().putBoolean(key, value).apply();
    }

    public void put(String key, int value) {
        prefs.edit().putInt(key, value).apply();
    }

    public void put(String key, long value) {
        prefs.edit().putLong(key, value).apply();
    }

    public List<String> printers() {
        List<String> list = new ArrayList<>();
        String json = get("printer_list", (String) null);
        if (json != null) {
            try {
                JSONArray array = new JSONArray(json);
                for (int i = 0; i < array.length(); i++) {
                    list.add(array.getString(i));
                }
            } catch (JSONException ignored) {
            }
        }
        return list;
    }

    public void savePrinters(List<String> printers) {
        put("printer_list", new JSONArray(printers).toString());
    }
}
