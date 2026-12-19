package dngsoftware.spoolid;

import android.app.Dialog;

import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;

import dngsoftware.spoolid.databinding.AddDialogBinding;
import dngsoftware.spoolid.databinding.EditDialogBinding;

/** Create, edit and delete filaments in the app database. */
final class FilamentEditor {

    private final MainActivity host;
    private final Ui ui;

    FilamentEditor(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
    }

    private Filament selected() {
        Filament filament = host.materialId == null ? null : ui.catalog.find(host.type(), host.materialId);
        if (filament == null) ui.toast("Select a filament first");
        return filament;
    }

    void confirmAdd() {
        Filament template = selected();
        if (template == null) return;
        ui.alert("Create Filament?", "Using " + template.filamentName + " as a template",
                "Create", () -> add(template));
    }

    void confirmDelete() {
        Filament filament = selected();
        if (filament == null) return;
        String type = host.type();
        ui.alert("Delete Filament?",
                "Brand:  " + filament.filamentVendor + "\nType:    " + filament.filamentName,
                "Delete", () -> {
                    ui.catalog.delete(type, filament.filamentID);
                    host.reloadCatalog();
                });
    }

    void edit() {
        Filament filament = selected();
        if (filament == null) return;
        String type = host.type();
        try {
            JSONObject info = new JSONObject(filament.filamentParam);
            JSONObject params = info.getJSONObject("kvParam");
            jsonItem[] items = items(params, false);

            EditDialogBinding view = EditDialogBinding.inflate(host.getLayoutInflater());
            Dialog dialog = ui.fullScreen(view.getRoot(), R.string.filament_info);
            view.lbldesc.setText(filament.filamentName);
            show(view.recyclerView, items);
            view.btncls.setOnClickListener(v -> dialog.dismiss());
            view.btnsave.setOnClickListener(v -> {
                try {
                    for (jsonItem item : items) {
                        params.put(item.jKey, item.jValue);
                    }
                    ui.catalog.update(type, filament.filamentID, info.toString());
                } catch (JSONException e) {
                    ui.toast("Unable to save filament");
                }
                dialog.dismiss();
            });
            dialog.show();
        } catch (JSONException e) {
            ui.toast("Unable to open filament");
        }
    }

    private void add(Filament template) {
        String type = host.type();
        try {
            JSONObject info = new JSONObject(template.filamentParam);
            JSONObject base = info.getJSONObject("base");
            jsonItem[] items = items(base, true);

            AddDialogBinding view = AddDialogBinding.inflate(host.getLayoutInflater());
            Dialog dialog = ui.fullScreen(view.getRoot(), R.string.filament_info);
            show(view.recyclerView, items);
            view.btncls.setOnClickListener(v -> dialog.dismiss());
            view.btnadd.setOnClickListener(v -> {
                try {
                    // Work on a copy so a rejected attempt leaves the template untouched.
                    JSONObject created = new JSONObject(template.filamentParam);
                    apply(created, items);
                    String problem = validate(type, created.getJSONObject("base"));
                    if (problem != null) {
                        ui.toast(problem);
                        return;
                    }
                    ui.catalog.add(type, created);
                    host.reloadCatalog();
                    dialog.dismiss();
                } catch (JSONException | NumberFormatException e) {
                    ui.toast("Check the values entered");
                }
            });
            dialog.show();
        } catch (JSONException e) {
            ui.toast("Unable to open filament");
        }
    }

    private static jsonItem[] items(JSONObject source, boolean withHints) throws JSONException {
        List<jsonItem> items = new ArrayList<>();
        for (Iterator<String> keys = source.keys(); keys.hasNext(); ) {
            jsonItem item = new jsonItem();
            item.jKey = keys.next();
            item.jValue = source.get(item.jKey);
            if (withHints) item.hintValue = item.jValue.toString();
            items.add(item);
        }
        return items.toArray(new jsonItem[0]);
    }

    private void show(RecyclerView list, jsonItem[] items) {
        list.setLayoutManager(new LinearLayoutManager(host));
        jsonAdapter adapter = new jsonAdapter(host.getBaseContext(), items);
        adapter.setHasStableIds(true);
        list.setAdapter(adapter);
        Ui.hideKeyboardOnScroll(list);
    }

    /** Copies the edited base fields into the filament and derives the slicer settings. */
    private static void apply(JSONObject info, jsonItem[] items) throws JSONException {
        JSONObject base = info.getJSONObject("base");
        JSONObject params = info.getJSONObject("kvParam");
        int min = 0;
        int max = 0;
        for (jsonItem item : items) {
            String key = item.jKey;
            Object value = item.jValue;
            if (key.equalsIgnoreCase("meterialtype")) {
                params.put("filament_type", value);
            } else if (key.equalsIgnoreCase("brand")) {
                params.put("filament_vendor", value);
            } else if (key.equalsIgnoreCase("maxTemp")) {
                max = Integer.parseInt(value.toString().trim());
                params.put("nozzle_temperature_range_high", String.valueOf(max));
            } else if (key.equalsIgnoreCase("minTemp")) {
                min = Integer.parseInt(value.toString().trim());
                params.put("nozzle_temperature_range_low", String.valueOf(min));
            } else if (key.equalsIgnoreCase("isSoluble")) {
                params.put("filament_soluble", value);
            } else if (key.equalsIgnoreCase("isSupport")) {
                params.put("filament_is_support", value);
            }

            boolean keepAsIs = key.equalsIgnoreCase("brand") || key.equalsIgnoreCase("name")
                    || key.equalsIgnoreCase("meterialtype") || key.equalsIgnoreCase("colors")
                    || key.equalsIgnoreCase("id");
            base.put(key, keepAsIs ? value : typed(value));
        }
        if (min > 0 && max > 0) {
            String middle = String.valueOf((min + max) / 2);
            params.put("nozzle_temperature", middle);
            params.put("nozzle_temperature_initial_layer", middle);
        }
    }

    /** Text fields return strings; turn booleans and whole numbers back into their JSON types. */
    private static Object typed(Object value) {
        if (!(value instanceof String)) return value;
        String text = (String) value;
        if (text.equalsIgnoreCase("true") || text.equalsIgnoreCase("false")) {
            return Boolean.parseBoolean(text);
        }
        if (text.matches("-?\\d{1,9}")) return Integer.parseInt(text);
        return text;
    }

    private String validate(String type, JSONObject base) {
        String id = base.optString("id").trim();
        if (id.isEmpty()) return "ID cannot be empty";
        if (id.length() != 5) return "ID must be 5 digits";
        if (ui.catalog.find(type, id) != null) return "ID: " + id + " already exists";
        if (base.optString("brand").trim().isEmpty()) return "Brand cannot be empty";
        if (base.optString("name").trim().isEmpty()) return "Name cannot be empty";
        if (base.optString("meterialType").trim().isEmpty()) return "MeterialType cannot be empty";
        return null;
    }
}
