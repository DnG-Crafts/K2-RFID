package dngsoftware.spoolid;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.widget.ImageView;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.UUID;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/** Printer list and filament profiles from Creality Cloud. */
public final class CrealityCloud {

    private static final int TIMEOUT = 20000;

    private final Context context;

    public CrealityCloud(Context context) {
        this.context = context.getApplicationContext();
    }

    private static HttpURLConnection open(String url) throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
        conn.setConnectTimeout(TIMEOUT);
        conn.setReadTimeout(TIMEOUT);
        return conn;
    }

    private String post(String url, Integer pageSize) throws IOException, JSONException {
        HttpURLConnection conn = open(url);
        String agent = context.getString(R.string.api_useragent);
        conn.setRequestMethod("POST");
        conn.setDoOutput(true);
        conn.setRequestProperty("User-Agent", agent);
        conn.setRequestProperty("Content-Type", "application/json");
        conn.setRequestProperty("__CXY_BRAND_", "creality");
        conn.setRequestProperty("__CXY_UID_", "");
        conn.setRequestProperty("__CXY_OS_LANG_", "0");
        conn.setRequestProperty("__CXY_DUID_", UUID.randomUUID().toString());
        conn.setRequestProperty("__CXY_APP_VER_", "1.0");
        conn.setRequestProperty("__CXY_APP_CH_", "CP_Beta");
        conn.setRequestProperty("__CXY_OS_VER_", agent);
        conn.setRequestProperty("__CXY_TIMEZONE_", "28800");
        conn.setRequestProperty("__CXY_APP_ID_", "creality_model");
        conn.setRequestProperty("__CXY_REQUESTID_", UUID.randomUUID().toString());
        conn.setRequestProperty("__CXY_PLATFORM_", "11");
        JSONObject body = new JSONObject();
        body.put("engineVersion", "3.0.0");
        if (pageSize != null) body.put("pageSize", pageSize.intValue());
        try (OutputStream os = conn.getOutputStream()) {
            os.write(body.toString().getBytes(StandardCharsets.UTF_8));
        }
        try (InputStream in = conn.getInputStream()) {
            return readAll(in);
        }
    }

    private static String readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        Catalog.copy(in, out);
        return out.toString("UTF-8");
    }

    /** The "HI" entry from older releases is called "Creality Hi" in the cloud. */
    private static boolean sameName(String cloudName, String printer) {
        return cloudName.equalsIgnoreCase(printer)
                || (printer.equalsIgnoreCase("hi") && cloudName.equalsIgnoreCase("Creality Hi"));
    }

    /** Printers with a 0.4 nozzle whose name contains one of the targets. */
    public List<JSONObject> printers(String... targets) throws IOException, JSONException {
        JSONArray all = new JSONObject(post(context.getString(R.string.api_printerlist), null))
                .getJSONObject("result").getJSONArray("printerList");
        List<JSONObject> matches = new ArrayList<>();
        for (int i = 0; i < all.length(); i++) {
            JSONObject printer = all.getJSONObject(i);
            String name = printer.getString("name").toLowerCase();
            for (String target : targets) {
                if (name.contains(target.toLowerCase()) && hasNozzle(printer)) {
                    matches.add(printer);
                    break;
                }
            }
        }
        return matches;
    }

    private static boolean hasNozzle(JSONObject printer) throws JSONException {
        JSONArray nozzles = printer.getJSONArray("nozzleDiameter");
        for (int i = 0; i < nozzles.length(); i++) {
            if (nozzles.getString(i).equals(Constants.NOZZLE)) return true;
        }
        return false;
    }

    /** Builds a material_database.json for the named printer. */
    public String materialDatabase(String printer) throws IOException, JSONException {
        for (JSONObject candidate : printers(printer.equalsIgnoreCase("hi") ? "hi" : printer)) {
            if (sameName(candidate.getString("name"), printer)) {
                return materialDatabaseFromZip(candidate.getString("zipUrl"));
            }
        }
        throw new IOException("Unknown printer " + printer);
    }

    public String materialDatabaseFromZip(String zipUrl) throws IOException, JSONException {
        String materialList = post(context.getString(R.string.api_materiallist), 500);
        List<String> profiles = new ArrayList<>();
        String version = null;
        try (ZipInputStream zis = new ZipInputStream(open(zipUrl).getInputStream())) {
            ZipEntry entry;
            while ((entry = zis.getNextEntry()) != null) {
                String name = entry.getName().toLowerCase();
                if (entry.isDirectory() || !name.endsWith(".json")) continue;
                if (!name.contains("/")) {
                    version = new JSONObject(readAll(zis)).optString("version", "");
                } else if (name.startsWith("materials/")) {
                    profiles.add(readAll(zis));
                }
            }
        }
        if (profiles.isEmpty()) throw new IOException("No material profiles in download");
        return merge(materialList, profiles, version);
    }

    private static String merge(String materialList, List<String> profiles, String version) throws JSONException {
        JSONArray bases = new JSONObject(materialList).getJSONObject("result").getJSONArray("list");
        JSONArray list = new JSONArray();
        for (String profile : profiles) {
            JSONObject source = new JSONObject(profile);
            String name = source.getJSONObject("metadata").getString("name");
            String engineVersion = source.getString("engine_version");
            JSONObject engineData = source.optJSONObject("engine_data");
            if (engineData == null) continue;
            for (int i = 0; i < bases.length(); i++) {
                JSONObject raw = bases.getJSONObject(i);
                if (!raw.getString("name").equals(name)) continue;
                JSONObject base = new JSONObject();
                for (Iterator<String> keys = raw.keys(); keys.hasNext(); ) {
                    String key = keys.next();
                    if (key.equals("createTime") || key.equals("status") || key.equals("userInfo")) continue;
                    base.put(key, raw.get(key));
                }
                JSONObject item = new JSONObject();
                item.put("engineVersion", engineVersion);
                item.put("printerIntName", "F008");
                item.put("nozzleDiameter", new JSONArray().put(Constants.NOZZLE));
                item.put("kvParam", new JSONObject(engineData.toString()));
                item.put("base", base);
                list.put(item);
                break;
            }
        }
        JSONObject result = new JSONObject();
        result.put("list", list);
        result.put("count", list.length());
        result.put("version", version == null || version.isEmpty()
                ? String.valueOf(System.currentTimeMillis() / 1000) : version);
        JSONObject root = new JSONObject();
        root.put("code", 0);
        root.put("msg", "ok");
        root.put("reqId", "0");
        root.put("result", result);
        return root.toString(2);
    }

    static void loadImage(Ui ui, String url, ImageView view) {
        view.setTag(url);
        ui.background(() -> {
            try (InputStream in = open(url).getInputStream()) {
                Bitmap bitmap = BitmapFactory.decodeStream(in);
                ui.post(() -> {
                    // ignore a thumbnail that arrives after another printer was picked
                    if (url.equals(view.getTag())) view.setImageBitmap(bitmap);
                });
            } catch (IOException ignored) {
                // the thumbnail is decoration only
            }
        });
    }
}
