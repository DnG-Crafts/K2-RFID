package dngsoftware.spoolid;

import com.jcraft.jsch.ChannelExec;
import com.jcraft.jsch.JSch;
import com.jcraft.jsch.JSchException;
import com.jcraft.jsch.Session;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** SSH/SCP access to a rooted printer. */
public final class PrinterSsh implements AutoCloseable {

    private static final int TIMEOUT = 15000;
    private static final String MATERIAL_DB = "material_database.json";

    private final Session session;
    private final String directory;
    private final boolean isK1;

    public PrinterSsh(String host, String password, String printerType) throws JSchException {
        isK1 = printerType.toLowerCase(Locale.ROOT).contains("k1");
        directory = (isK1 ? "/usr/data" : "/mnt/UDISK") + "/creality/userdata/box/";
        session = new JSch().getSession("root", host.trim(), 22);
        session.setPassword(password);
        session.setConfig("StrictHostKeyChecking", "no");
        session.setTimeout(TIMEOUT);
        session.connect(TIMEOUT);
    }

    @Override
    public void close() {
        session.disconnect();
    }

    public void reboot() throws JSchException, IOException {
        ChannelExec channel = (ChannelExec) session.openChannel("exec");
        channel.setCommand("reboot");
        InputStream in = channel.getInputStream();
        channel.connect(TIMEOUT);
        try {
            while (in.read() != -1) {
                // wait for the command to finish
            }
        } catch (IOException ignored) {
            // the printer may drop the connection as it goes down
        } finally {
            channel.disconnect();
        }
    }

    public String download(String fileName) throws JSchException, IOException {
        ChannelExec channel = (ChannelExec) session.openChannel("exec");
        channel.setCommand("scp -f " + directory + fileName);
        InputStream in = channel.getInputStream();
        OutputStream out = channel.getOutputStream();
        channel.connect(TIMEOUT);
        try {
            return new String(Scp.receive(in, out), StandardCharsets.UTF_8);
        } finally {
            channel.disconnect();
        }
    }

    public void upload(String fileName, String content) throws JSchException, IOException {
        byte[] data = content.getBytes(StandardCharsets.UTF_8);
        ChannelExec channel = (ChannelExec) session.openChannel("exec");
        channel.setCommand("scp -t " + directory + fileName);
        InputStream in = channel.getInputStream();
        OutputStream out = channel.getOutputStream();
        channel.connect(TIMEOUT);
        try {
            Scp.send(in, out, fileName, data);
        } finally {
            channel.disconnect();
        }
    }

    public String downloadMaterials() throws JSchException, IOException {
        return download(MATERIAL_DB);
    }

    /** Replaces the whole printer database (used to restore the factory list). */
    public void replaceMaterials(String json) throws JSchException, IOException, JSONException {
        upload(MATERIAL_DB, new JSONObject(json).toString(2));
    }

    /**
     * Puts the app's filaments into the printer's database.
     *
     * @param version version number to store, or null to keep the printer's
     */
    public void saveFilaments(List<Filament> filaments, String version) throws JSchException, IOException, JSONException {
        JSONObject materials = new JSONObject(downloadMaterials());
        JSONObject result = new JSONObject(materials.getString("result"));
        String newVersion = version != null ? version : result.getString("version");
        JSONArray list = new JSONArray();
        for (Filament f : filaments) {
            list.put(new JSONObject(f.filamentParam));
        }
        result.put("list", list);
        result.put("count", list.length());
        result.put("version", newVersion);
        materials.put("result", result);
        upload(MATERIAL_DB, materials.toString(2));
        if (isK1) {
            upload("material_option.json", materialOptions(list).toString(2));
        }
    }

    /** K1 extra index: brand -> material type -> newline separated names. */
    private static JSONObject materialOptions(JSONArray list) throws JSONException {
        Map<String, JSONObject> brands = new LinkedHashMap<>();
        for (int i = 0; i < list.length(); i++) {
            JSONObject base = list.getJSONObject(i).getJSONObject("base");
            String brand = base.getString("brand");
            JSONObject types = brands.get(brand);
            if (types == null) {
                types = new JSONObject();
                brands.put(brand, types);
            }
            String type = base.getString("meterialType");
            String name = base.getString("name");
            types.put(type, types.has(type) ? types.getString(type) + "\n" + name : name);
        }
        JSONObject options = new JSONObject();
        for (Map.Entry<String, JSONObject> e : brands.entrySet()) {
            options.put(e.getKey(), e.getValue());
        }
        return options;
    }
}
