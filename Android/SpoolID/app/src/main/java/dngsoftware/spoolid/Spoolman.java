package dngsoftware.spoolid;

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

/** Minimal Spoolman REST client. */
public final class Spoolman {

    private final String baseUrl;

    public Spoolman(String host, int port) {
        baseUrl = "http://" + host.trim() + ":" + port + "/api/v1";
    }

    private String request(String path, JSONObject body) throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(baseUrl + path).openConnection();
        conn.setRequestProperty("Content-Type", "application/json");
        conn.setRequestProperty("Accept", "application/json");
        conn.setConnectTimeout(10000);
        conn.setReadTimeout(10000);
        if (body != null) {
            conn.setRequestMethod("POST");
            conn.setDoOutput(true);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(body.toString().getBytes(StandardCharsets.UTF_8));
            }
        }
        int code = conn.getResponseCode();
        if (code < 200 || code >= 300) {
            throw new IOException("Spoolman returned " + code);
        }
        try (InputStream in = conn.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            Catalog.copy(in, out);
            return out.toString("UTF-8");
        }
    }

    /** The id of the vendor with this name, creating it from {@code vendor} if needed. */
    public int findOrCreateVendor(JSONObject vendor) throws IOException, JSONException {
        String name = vendor.getString("name");
        JSONArray all = new JSONArray(request("/vendor", null));
        for (int i = 0; i < all.length(); i++) {
            if (all.getJSONObject(i).getString("name").equalsIgnoreCase(name)) {
                return all.getJSONObject(i).getInt("id");
            }
        }
        return new JSONObject(request("/vendor", vendor)).getInt("id");
    }

    /** The id of this vendor's filament with this name, creating it if needed. */
    public int findOrCreateFilament(JSONObject filament) throws IOException, JSONException {
        String name = filament.getString("name");
        int vendorId = filament.getInt("vendor_id");
        JSONArray all = new JSONArray(request("/filament", null));
        for (int i = 0; i < all.length(); i++) {
            JSONObject f = all.getJSONObject(i);
            JSONObject vendor = f.optJSONObject("vendor");
            if (vendor != null && vendor.getInt("id") == vendorId && f.optString("name").equalsIgnoreCase(name)) {
                return f.getInt("id");
            }
        }
        return new JSONObject(request("/filament", filament)).getInt("id");
    }

    public int createSpool(JSONObject spool) throws IOException, JSONException {
        return new JSONObject(request("/spool", spool)).getInt("id");
    }
}
