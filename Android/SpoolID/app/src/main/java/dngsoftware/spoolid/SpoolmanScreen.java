package dngsoftware.spoolid;

import android.app.Dialog;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.EditText;

import com.google.android.material.datepicker.MaterialDatePicker;
import com.google.android.material.tabs.TabLayout;
import com.google.android.material.textfield.TextInputEditText;

import org.json.JSONException;
import org.json.JSONObject;

import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;

import dngsoftware.spoolid.databinding.SpoolDialogBinding;

/** Creates the vendor, filament and spool in Spoolman. */
final class SpoolmanScreen {

    private final MainActivity host;
    private final Ui ui;
    private volatile ColorMatcher colors;

    SpoolmanScreen(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
    }

    void loadColorNames() {
        if (colors == null) {
            ui.background(() -> colors = new ColorMatcher(host.getApplicationContext()));
        }
    }

    void open() {
        if (!ui.prefs.get("enablesm", false)) return;
        Filament filament = host.materialId == null ? null : ui.catalog.find(host.type(), host.materialId);
        if (filament == null) {
            ui.toast("Select a filament first");
            return;
        }
        SpoolDialogBinding view = SpoolDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.add_spool_to_spoolman);
        view.btncls.setOnClickListener(v -> {
            Ui.hideKeyboard(v);
            dialog.dismiss();
        });
        setupTabs(view);

        View.OnClickListener pickDate = v -> pickDate((TextInputEditText) v);
        view.sFirstUsed.setOnClickListener(pickDate);
        view.sLastUsed.setOnClickListener(pickDate);
        view.containerMain.setOnClickListener(Ui::hideKeyboard);
        view.containerButton.setOnClickListener(Ui::hideKeyboard);

        prefill(view, filament);

        view.btnadd.setOnClickListener(v -> {
            Ui.hideKeyboard(v);
            create(view, dialog);
        });
        dialog.show();
    }

    private void setupTabs(SpoolDialogBinding view) {
        View[] pages = {view.containerVendor, view.containerFilament, view.containerSpool};
        for (int i = 0; i < pages.length; i++) {
            pages[i].setVisibility(i == 0 ? View.VISIBLE : View.GONE);
        }
        view.tabLayout.addOnTabSelectedListener(new TabLayout.OnTabSelectedListener() {
            @Override
            public void onTabSelected(TabLayout.Tab tab) {
                Ui.hideKeyboard(view.tabLayout);
                for (int i = 0; i < pages.length; i++) {
                    pages[i].setVisibility(i == tab.getPosition() ? View.VISIBLE : View.GONE);
                }
            }

            @Override
            public void onTabUnselected(TabLayout.Tab tab) {
            }

            @Override
            public void onTabReselected(TabLayout.Tab tab) {
            }
        });
    }

    private void pickDate(TextInputEditText target) {
        MaterialDatePicker<Long> picker = MaterialDatePicker.Builder.datePicker()
                .setTitleText("Select Date")
                .build();
        picker.addOnPositiveButtonClickListener(selection -> {
            SimpleDateFormat format = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US);
            format.setTimeZone(TimeZone.getTimeZone("UTC"));
            target.setText(format.format(new Date(selection)));
        });
        picker.show(host.getSupportFragmentManager(), "DATE_PICKER");
    }

    private void prefill(SpoolDialogBinding view, Filament filament) {
        String appName = host.getString(R.string.app_name);
        view.vComment.setText("Created by " + appName);
        view.fComment.setText("Created by " + appName);
        view.sComment.setText("RFID tagged for " + host.printer);
        try {
            JSONObject root = new JSONObject(filament.filamentParam);
            JSONObject base = root.optJSONObject("base");
            JSONObject params = root.optJSONObject("kvParam");
            if (base != null) {
                view.fDiameter.setText(String.valueOf(base.optDouble("diameter")));
            }
            if (params != null) {
                view.fTempExtruder.setText(params.optString("nozzle_temperature"));
                view.fTempBed.setText(params.optString("hot_plate_temp"));
                view.fDensity.setText(params.optString("filament_density"));
            }
        } catch (JSONException ignored) {
            // leave those fields blank
        }
        view.vName.setText(host.brand);
        view.fMaterial.setText(host.materialName);
        String grams = String.valueOf(Constants.gramsForWeight(host.weight));
        view.sRemainingWeight.setText(grams);
        view.sInitialWeight.setText(grams);
        view.fColorHex.setText(host.color);
        view.fExternalId.setText(host.materialId);
        ColorMatcher matcher = colors;
        String colorName = matcher == null ? null : matcher.findNearestColor(host.color);
        if (colorName == null || colorName.isEmpty()) colorName = host.color;
        view.fName.setText(String.format("%s (%s)", host.materialName, colorName));
        view.fMultiColorDirection.setAdapter(new ArrayAdapter<>(host,
                android.R.layout.simple_dropdown_item_1line, new String[]{"coaxial", "longitudinal"}));
    }

    private static Object number(EditText field) {
        try {
            return Double.parseDouble(Ui.text(field).trim());
        } catch (NumberFormatException e) {
            return JSONObject.NULL;
        }
    }

    private static Object integer(EditText field) {
        try {
            return Integer.parseInt(Ui.text(field).trim());
        } catch (NumberFormatException e) {
            return JSONObject.NULL;
        }
    }

    private void create(SpoolDialogBinding view, Dialog dialog) {
        String address = ui.prefs.get("smhost", "");
        if (address.isEmpty()) {
            ui.toast(R.string.spoolman_host_is_not_set);
            return;
        }
        if (!ui.localNetworkAllowed()) return;
        Spoolman spoolman = new Spoolman(address, ui.prefs.get("smport", 7912));
        JSONObject vendor = new JSONObject();
        JSONObject filament = new JSONObject();
        JSONObject spool = new JSONObject();
        try {
            // Read the form on the main thread; only the requests run in the background.
            vendor.put("name", Ui.text(view.vName).trim());
            vendor.put("comment", Ui.text(view.vComment));
            vendor.put("empty_spool_weight", number(view.vEmptySpoolWeight));
            vendor.put("external_id", Ui.text(view.vExternalId));

            filament.put("name", Ui.text(view.fName).trim());
            filament.put("material", Ui.text(view.fMaterial));
            filament.put("price", number(view.fPrice));
            filament.put("density", number(view.fDensity));
            filament.put("diameter", number(view.fDiameter));
            filament.put("weight", number(view.fWeight));
            filament.put("spool_weight", number(view.fSpoolWeight));
            filament.put("article_number", Ui.text(view.fArticleNumber));
            filament.put("comment", Ui.text(view.fComment));
            filament.put("settings_extruder_temp", integer(view.fTempExtruder));
            filament.put("settings_bed_temp", integer(view.fTempBed));
            String multi = Ui.text(view.fMultiColorHexes);
            if (!multi.isEmpty()) {
                filament.put("multi_color_hexes", multi);
                filament.put("multi_color_direction", view.fMultiColorDirection.getText().toString());
            } else {
                filament.put("color_hex", Ui.text(view.fColorHex).replace("#", ""));
            }
            filament.put("external_id", Ui.text(view.fExternalId));

            spool.put("price", number(view.sPrice));
            if (!Ui.text(view.sFirstUsed).isEmpty()) spool.put("first_used", Ui.text(view.sFirstUsed));
            if (!Ui.text(view.sLastUsed).isEmpty()) spool.put("last_used", Ui.text(view.sLastUsed));
            spool.put("initial_weight", number(view.sInitialWeight));
            if (number(view.sRemainingWeight) != JSONObject.NULL) {
                spool.put("remaining_weight", number(view.sRemainingWeight));
            } else if (number(view.sUsedWeight) != JSONObject.NULL) {
                spool.put("used_weight", number(view.sUsedWeight));
            }
            spool.put("location", Ui.text(view.sLocation));
            spool.put("lot_nr", Ui.text(view.sLotNr));
            spool.put("comment", Ui.text(view.sComment));
            spool.put("archived", view.sArchived.isChecked());
        } catch (JSONException e) {
            ui.toast("Check the values entered");
            return;
        }
        view.btnadd.setEnabled(false);
        ui.background(() -> {
            try {
                filament.put("vendor_id", spoolman.findOrCreateVendor(vendor));
                spool.put("filament_id", spoolman.findOrCreateFilament(filament));
                int id = spoolman.createSpool(spool);
                ui.post(() -> {
                    host.spoolmanSpoolId = id;
                    ui.toast("Spool created successfully!");
                    dialog.dismiss();
                });
            } catch (Exception e) {
                ui.toast("Error creating spool");
                ui.post(() -> view.btnadd.setEnabled(true));
            }
        });
    }
}
