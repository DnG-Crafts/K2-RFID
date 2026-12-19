package dngsoftware.spoolid;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.net.Uri;

import androidx.room.Room;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeSet;

/** The filament databases, one per printer ("material_database_k2" and so on). */
public final class Catalog {

    private static final Map<String, FilamentDatabase> OPEN = new HashMap<>();

    private final Context context;
    private final Prefs prefs;

    public Catalog(Context context) {
        this.context = context.getApplicationContext();
        this.prefs = new Prefs(context);
    }

    public static String fileName(String printer) {
        return "material_database_" + printer.toLowerCase(Locale.ROOT);
    }

    private FilamentDatabase open(String printer) {
        String name = fileName(printer);
        synchronized (OPEN) {
            FilamentDatabase db = OPEN.get(name);
            if (db == null) {
                db = Room.databaseBuilder(context, FilamentDatabase.class, name)
                        .fallbackToDestructiveMigration()
                        .allowMainThreadQueries()
                        .build();
                OPEN.put(name, db);
            }
            return db;
        }
    }

    private void close(String printer) {
        synchronized (OPEN) {
            FilamentDatabase db = OPEN.remove(fileName(printer));
            if (db != null) db.close();
        }
    }

    public MatDB dao(String printer) {
        return open(printer).matDB();
    }

    public Filament find(String printer, String id) {
        return id == null ? null : dao(printer).getFilamentById(id);
    }

    public List<String> brands(String printer) {
        TreeSet<String> brands = new TreeSet<>(String.CASE_INSENSITIVE_ORDER);
        for (Filament f : dao(printer).getAllItems()) {
            if (f.filamentVendor != null) brands.add(f.filamentVendor);
        }
        return new ArrayList<>(brands);
    }

    public List<MaterialItem> materials(String printer, String brand) {
        List<MaterialItem> items = new ArrayList<>();
        for (Filament f : dao(printer).getFilamentsByVendor(brand)) {
            items.add(new MaterialItem(f.filamentName, f.filamentID));
        }
        return items;
    }

    public void add(String printer, JSONObject item) throws JSONException {
        MatDB dao = dao(printer);
        Filament f = fromJson(item, dao.getItemCount());
        dao.addItem(f);
    }

    public void update(String printer, String id, String param) {
        Filament f = find(printer, id);
        if (f == null) return;
        f.filamentParam = param;
        dao(printer).updateItem(f);
    }

    public void delete(String printer, String id) {
        Filament f = find(printer, id);
        if (f != null) dao(printer).deleteItem(f);
    }

    private static Filament fromJson(JSONObject item, int position) throws JSONException {
        JSONObject base = item.getJSONObject("base");
        Filament f = new Filament();
        f.position = position;
        f.filamentID = base.getString("id").trim();
        f.filamentName = base.getString("name").trim();
        f.filamentVendor = base.getString("brand").trim();
        f.filamentParam = item.toString();
        return f;
    }

    /**
     * Loads a material_database.json. Everything is parsed before the database is touched, so a
     * bad download can't leave it half empty.
     *
     * @param preserve keep filaments that are not in the download (custom ones)
     */
    public void load(String printer, String json, boolean preserve) throws JSONException {
        JSONObject result = new JSONObject(new JSONObject(json).getString("result"));
        JSONArray list = result.getJSONArray("list");
        List<Filament> parsed = new ArrayList<>();
        for (int i = 0; i < list.length(); i++) {
            parsed.add(fromJson(list.getJSONObject(i), i));
        }
        if (parsed.isEmpty()) throw new JSONException("Empty material list");
        long version = result.getLong("version");

        FilamentDatabase db = open(printer);
        MatDB dao = db.matDB();
        db.runInTransaction(() -> {
            if (!preserve) dao.deleteAll();
            for (Filament f : parsed) {
                Filament existing = dao.getFilamentById(f.filamentID);
                if (existing != null) {
                    f.dbKey = existing.dbKey;
                    dao.updateItem(f);
                } else {
                    dao.addItem(f);
                }
            }
        });
        prefs.put("version_" + printer.toLowerCase(Locale.ROOT), version);
    }

    public void remove(String printer) {
        close(printer);
        context.deleteDatabase(fileName(printer));
    }

    /** Closes the database (folding in its write-ahead log) and returns the file. */
    private File closedFile(String printer) {
        dao(printer).getItemCount(); // make sure the file exists
        close(printer);
        return context.getDatabasePath(fileName(printer));
    }

    public void exportTo(String printer, OutputStream out) throws IOException {
        try (InputStream in = new FileInputStream(closedFile(printer))) {
            copy(in, out);
        }
    }

    public void importFrom(String printer, Uri source) throws IOException {
        File temp = File.createTempFile("import", ".db", context.getCacheDir());
        try {
            try (InputStream in = context.getContentResolver().openInputStream(source);
                 OutputStream out = new FileOutputStream(temp)) {
                if (in == null) throw new IOException("Unable to open " + source);
                copy(in, out);
            }
            checkDatabase(temp);
            File target = closedFile(printer);
            try (InputStream in = new FileInputStream(temp);
                 OutputStream out = new FileOutputStream(target)) {
                copy(in, out);
            }
            new File(target.getPath() + "-wal").delete();
            new File(target.getPath() + "-shm").delete();
        } finally {
            temp.delete();
        }
    }

    private static void checkDatabase(File file) throws IOException {
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
             Cursor c = db.rawQuery("SELECT dbKey, filament_id, filament_param FROM filament_table LIMIT 1", null)) {
            c.moveToFirst();
        } catch (RuntimeException e) {
            throw new IOException("Not a filament database");
        }
    }

    public static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[8192];
        int length;
        while ((length = in.read(buffer)) != -1) {
            out.write(buffer, 0, length);
        }
    }
}
