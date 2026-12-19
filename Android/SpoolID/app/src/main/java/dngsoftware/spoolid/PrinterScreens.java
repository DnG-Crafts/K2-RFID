package dngsoftware.spoolid;

import android.app.Dialog;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.view.View;
import android.widget.ArrayAdapter;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import dngsoftware.spoolid.databinding.ManageDialogBinding;
import dngsoftware.spoolid.databinding.SaveDialogBinding;
import dngsoftware.spoolid.databinding.UpdateDialogBinding;

/** Manage printers, download their databases and upload the app's database to them. */
final class PrinterScreens {

    private static final String LOCKED_VERSION = "9876543210";

    private final MainActivity host;
    private final Ui ui;
    private final CrealityCloud cloud;

    PrinterScreens(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
        this.cloud = new CrealityCloud(host);
    }

    private static PrinterOption option(JSONObject printer) {
        return new PrinterOption(printer.optString("name"), printer);
    }

    // ---- Manage ------------------------------------------------------------------------------

    void manage(boolean isEmpty) {
        ManageDialogBinding view = ManageDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.manage_printer);
        if (isEmpty) {
            view.txtmsg.setTextColor(Color.RED);
            view.txtmsg.setText(R.string.add_a_printer_to_get_started);
        }
        view.btncls.setOnClickListener(v -> dialog.dismiss());

        ui.background(() -> {
            List<PrinterOption> options = new ArrayList<>();
            try {
                for (JSONObject printer : cloud.printers(Constants.PRINTER_TYPES)) {
                    if (printer.getString("name").equalsIgnoreCase("creality hi") && host.printers.contains("HI")) {
                        printer.put("name", "HI");
                    }
                    options.add(option(printer));
                }
            } catch (IOException | JSONException e) {
                ui.toast(R.string.unable_to_download_printer_data);
                return;
            }
            Collections.sort(options, (a, b) -> a.displayName.trim().compareToIgnoreCase(b.displayName.trim()));
            ui.post(() -> showPrinters(view, dialog, options, isEmpty));
        });
        dialog.show();
    }

    private void showPrinters(ManageDialogBinding view, Dialog dialog, List<PrinterOption> options, boolean isEmpty) {
        spinnerAdapter adapter = new spinnerAdapter(host, options, host.printers);
        view.type.setAdapter(adapter);
        Ui.onSelected(view.type, position -> {
            PrinterOption selected = options.get(position);
            showAdded(view, selected, isEmpty);
            CrealityCloud.loadImage(ui, selected.data.optString("thumbnail"), view.imgprinter);
        });

        view.btnrem.setOnClickListener(v -> {
            PrinterOption selected = (PrinterOption) view.type.getSelectedItem();
            if (selected == null) return;
            String name = selected.displayName;
            ui.alert(host.getString(R.string.remove_printer),
                    String.format(host.getString(R.string.do_you_want_to_remove_s), name),
                    host.getString(R.string.remove), () -> {
                        host.printers.remove(name);
                        ui.prefs.savePrinters(host.printers);
                        ui.catalog.remove(name);
                        host.printersChanged();
                        adapter.notifyDataSetChanged();
                        showAdded(view, selected, isEmpty);
                        ui.toast(host.getString(R.string.removed) + name);
                    });
        });

        view.btnadd.setOnClickListener(v -> {
            PrinterOption selected = (PrinterOption) view.type.getSelectedItem();
            if (selected == null) return;
            String name = selected.displayName;
            if (host.printers.contains(name)) {
                ui.toast(R.string.printer_already_exists);
                return;
            }
            view.btnadd.setEnabled(false);
            ui.toast(String.format(host.getString(R.string.adding_s), name));
            ui.background(() -> {
                try {
                    String json = cloud.materialDatabaseFromZip(selected.data.getString("zipUrl"));
                    ui.catalog.load(name.toLowerCase(Locale.ROOT), json, false);
                    ui.post(() -> {
                        host.printers.add(name);
                        ui.prefs.savePrinters(host.printers);
                        host.printersChanged();
                        ui.toast(name + host.getString(R.string.added));
                        dialog.dismiss();
                    });
                } catch (IOException | JSONException | RuntimeException e) {
                    ui.toast(R.string.error_adding_printer);
                    ui.post(() -> view.btnadd.setEnabled(true));
                }
            });
        });
    }

    private void showAdded(ManageDialogBinding view, PrinterOption selected, boolean isEmpty) {
        boolean added = host.printers.contains(selected.displayName);
        view.btnrem.setVisibility(added ? View.VISIBLE : View.INVISIBLE);
        view.txtmsg.setTextColor(ui.color(added ? R.color.primary_error : R.color.text_main));
        if (added) view.txtmsg.setText(R.string.this_printer_is_already_added);
        else if (!isEmpty) view.txtmsg.setText("");
    }

    // ---- Download ----------------------------------------------------------------------------

    private static final class DownloadState {
        PrinterOption selected;
        long cloudVersion;
    }

    void download() {
        String type = host.type();
        UpdateDialogBinding view = UpdateDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.update);
        DownloadState state = new DownloadState();

        view.chkpres.setChecked(ui.prefs.get("preserve", false));
        view.chkpres.setOnClickListener(v -> ui.prefs.put("preserve", view.chkpres.isChecked()));
        view.txtpsw.setText(ui.prefs.get("psw_" + type, Constants.defaultSshPassword(type)));
        view.txtaddress.setText(ui.prefs.get("host_" + type, ""));
        view.txtcurver.setText(currentVersion(type));
        view.txtprinter.setText(String.format(host.getString(R.string.creality_type),
                type.toUpperCase().replace("CREALITY", "")));
        view.btncls.setOnClickListener(v -> dialog.dismiss());

        view.chkprnt.setChecked(ui.prefs.get("fromprinter_" + type, false));
        view.chkprnt.setOnCheckedChangeListener((button, checked) -> {
            ui.prefs.put("fromprinter_" + type, checked);
            showSource(view, state, checked);
        });
        showSource(view, state, view.chkprnt.isChecked());

        view.imgtext.setOnClickListener(v -> showInfo(state));

        ui.background(() -> {
            List<PrinterOption> options = new ArrayList<>();
            try {
                for (JSONObject printer : cloud.printers(type)) {
                    options.add(option(printer));
                }
            } catch (IOException | JSONException e) {
                ui.toast(R.string.unable_to_download_printer_data);
                return;
            }
            ui.post(() -> {
                view.type.setAdapter(new ArrayAdapter<>(host, R.layout.spinner_item, options));
                String saved = ui.prefs.get("update_select_" + type, type);
                for (int i = 0; i < options.size(); i++) {
                    if (options.get(i).displayName.equalsIgnoreCase(saved)) view.type.setSelection(i);
                }
                Ui.onSelected(view.type, position -> {
                    state.selected = options.get(position);
                    ui.prefs.put("update_select_" + type, state.selected.displayName);
                    state.cloudVersion = state.selected.data.optLong("version");
                    if (!view.chkprnt.isChecked()) view.txtnewver.setText(availableVersion(state.cloudVersion));
                    CrealityCloud.loadImage(ui, state.selected.data.optString("thumbnail"), view.imgprinter);
                });
            });
        });

        view.btnchk.setOnClickListener(v -> checkPrinter(view, type));
        view.btnupd.setOnClickListener(v -> update(view, state, type));
        dialog.show();
    }

    private String currentVersion(String type) {
        return String.format(Locale.getDefault(), host.getString(R.string.current_version),
                ui.prefs.get("version_" + type, -1L));
    }

    private String availableVersion(long version) {
        return String.format(Locale.getDefault(), host.getString(R.string.printer_version), version);
    }

    /** Switches the screen between "from Creality Cloud" and "from my printer". */
    private void showSource(UpdateDialogBinding view, DownloadState state, boolean fromPrinter) {
        int printerViews = fromPrinter ? View.VISIBLE : View.INVISIBLE;
        int cloudViews = fromPrinter ? View.INVISIBLE : View.VISIBLE;
        view.layoutAddress.setVisibility(printerViews);
        view.layoutPsw.setVisibility(printerViews);
        view.updatedesc.setVisibility(printerViews);
        view.btnchk.setVisibility(printerViews);
        view.imgframe.setVisibility(cloudViews);
        view.type.setVisibility(cloudViews);
        view.typeborder.setVisibility(cloudViews);
        view.lbltype.setVisibility(cloudViews);
        view.btnupd.setVisibility(cloudViews);
        view.txtnewver.setText(fromPrinter ? "" : availableVersion(state.cloudVersion));
        view.txtmsg.setText("");
    }

    private void showInfo(DownloadState state) {
        if (state.selected == null) return;
        JSONObject data = state.selected.data;
        String date = android.text.format.DateFormat.getMediumDateFormat(host)
                .format(new Date(state.cloudVersion * 1000L));
        ui.alert("Update Information",
                data.optString("name") + " (" + data.optString("printerIntName") + ")\n" + date + "\n"
                        + state.cloudVersion + " (" + data.optString("showVersion") + ")\n\n"
                        + data.optString("descriptionI18n") + "\n\n",
                null, null);
    }

    private void message(android.widget.TextView target, int text, boolean error) {
        target.setTextColor(error ? Color.RED : ui.color(R.color.text_main));
        target.setText(text);
    }

    /** True if the address and password are usable; otherwise says why. */
    private boolean checkCredentials(android.widget.TextView target, String address, String password) {
        if (address.trim().isEmpty()) {
            message(target, R.string.please_enter_printer_ip_address, true);
        } else if (password.isEmpty()) {
            message(target, R.string.please_enter_ssh_password, true);
        } else {
            return ui.localNetworkAllowed();
        }
        return false;
    }

    private static String downloadFromPrinter(String address, String password, String type) throws Exception {
        try (PrinterSsh ssh = new PrinterSsh(address, password, type)) {
            return ssh.downloadMaterials();
        }
    }

    private void checkPrinter(UpdateDialogBinding view, String type) {
        String address = Ui.text(view.txtaddress);
        String password = Ui.text(view.txtpsw);
        ui.prefs.put("host_" + type, address);
        ui.prefs.put("psw_" + type, password);
        view.btnupd.setVisibility(View.INVISIBLE);
        view.txtnewver.setText("");
        if (!checkCredentials(view.txtmsg, address, password)) return;
        message(view.txtmsg, R.string.checking_for_updates, false);
        view.txtcurver.setText(currentVersion(type));
        long installed = ui.prefs.get("version_" + type, -1L);
        ui.background(() -> {
            try {
                long version = new JSONObject(new JSONObject(downloadFromPrinter(address, password, type))
                        .getString("result")).getLong("version");
                ui.post(() -> {
                    view.txtnewver.setText(availableVersion(version));
                    boolean newer = version > installed;
                    view.btnupd.setVisibility(newer ? View.VISIBLE : View.INVISIBLE);
                    message(view.txtmsg, newer ? R.string.update_available : R.string.no_update_available, false);
                });
            } catch (Exception e) {
                ui.post(() -> message(view.txtmsg, R.string.unable_to_download_file_from_printer, true));
            }
        });
    }

    private void update(UpdateDialogBinding view, DownloadState state, String type) {
        boolean fromPrinter = view.chkprnt.isChecked();
        String address = Ui.text(view.txtaddress);
        String password = Ui.text(view.txtpsw);
        if (fromPrinter && !checkCredentials(view.txtmsg, address, password)) return;
        boolean preserve = view.chkpres.isChecked();
        PrinterOption selected = state.selected;
        message(view.txtmsg, R.string.downloading_update, false);
        view.btnupd.setEnabled(false);
        ui.background(() -> {
            try {
                String json;
                if (fromPrinter) {
                    json = downloadFromPrinter(address, password, type);
                } else if (selected != null) {
                    json = cloud.materialDatabaseFromZip(selected.data.getString("zipUrl"));
                } else {
                    json = cloud.materialDatabase(type);
                }
                ui.post(() -> message(view.txtmsg, R.string.processing_update, false));
                ui.catalog.load(type, json, preserve);
                ui.post(() -> {
                    view.txtcurver.setText(currentVersion(type));
                    message(view.txtmsg, R.string.update_successful, false);
                    ui.postDelayed(() -> restart(host), 2000);
                });
            } catch (Exception e) {
                ui.post(() -> {
                    message(view.txtmsg, R.string.unable_to_download_file_from_printer, true);
                    view.btnupd.setEnabled(true);
                });
            }
        });
    }

    private static void restart(Context context) {
        Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (launch != null) {
            ComponentName component = launch.getComponent();
            context.startActivity(Intent.makeRestartActivityTask(component));
        }
        Runtime.getRuntime().exit(0);
    }

    // ---- Upload ------------------------------------------------------------------------------

    void upload() {
        String type = host.type();
        SaveDialogBinding view = SaveDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.upload_database);
        String description = host.getString(R.string.upload_desc_printer);
        view.updatedesc.setText(description);

        view.chkprevent.setChecked(ui.prefs.get("prevent_" + type, true));
        view.chkprevent.setOnCheckedChangeListener((b, checked) -> ui.prefs.put("prevent_" + type, checked));
        view.chkreboot.setChecked(ui.prefs.get("reboot_" + type, true));
        view.chkreboot.setOnCheckedChangeListener((b, checked) -> ui.prefs.put("reboot_" + type, checked));
        view.chkreset.setOnCheckedChangeListener((b, reset) -> {
            view.btnupload.setText(reset ? R.string.reset : R.string.upload);
            view.chkreboot.setVisibility(reset ? View.INVISIBLE : View.VISIBLE);
            view.chkprevent.setVisibility(reset ? View.INVISIBLE : View.VISIBLE);
            view.updatedesc.setText(reset ? description.replace("update", "reset") : description);
        });

        view.txtpsw.setText(ui.prefs.get("psw_" + type, Constants.defaultSshPassword(type)));
        view.txtaddress.setText(ui.prefs.get("host_" + type, ""));
        view.btncls.setOnClickListener(v -> dialog.dismiss());

        view.btnupload.setOnClickListener(v -> {
            String address = Ui.text(view.txtaddress);
            String password = Ui.text(view.txtpsw);
            ui.prefs.put("host_" + type, address);
            ui.prefs.put("psw_" + type, password);
            if (!checkCredentials(view.txtmsg, address, password)) return;
            if (view.chkreset.isChecked()) {
                ui.alert("Warning!", "This will restore the default printer database",
                        host.getString(R.string.reset), () -> reset(view, type, address, password));
            } else {
                send(view, type, address, password);
            }
        });
        dialog.show();
    }

    private void reset(SaveDialogBinding view, String type, String address, String password) {
        message(view.txtmsg, R.string.resetting, false);
        ui.background(() -> {
            try {
                String json = cloud.materialDatabase(type);
                try (PrinterSsh ssh = new PrinterSsh(address, password, type)) {
                    ssh.replaceMaterials(json);
                    ssh.reboot();
                }
                ui.post(() -> message(view.txtmsg, R.string.printer_database_has_been_reset, false));
            } catch (Exception e) {
                ui.post(() -> message(view.txtmsg, R.string.error_resetting_database, true));
            }
        });
    }

    private void send(SaveDialogBinding view, String type, String address, String password) {
        boolean reboot = view.chkreboot.isChecked();
        long installed = ui.prefs.get("version_" + type, -1L);
        // A very high version number stops the printer replacing the list with its own updates.
        String version = view.chkprevent.isChecked() ? LOCKED_VERSION
                : installed > 0 ? String.valueOf(installed) : null;
        message(view.txtmsg, R.string.uploading, false);
        view.btnupload.setEnabled(false);
        ui.background(() -> {
            try {
                List<Filament> filaments = ui.catalog.dao(type).getAllItems();
                try (PrinterSsh ssh = new PrinterSsh(address, password, type)) {
                    ssh.saveFilaments(filaments, version);
                    if (reboot) ssh.reboot();
                }
                ui.post(() -> message(view.txtmsg, R.string.upload_successful, false));
            } catch (Exception e) {
                ui.post(() -> message(view.txtmsg, R.string.error_uploading_to_printer, true));
            }
            ui.post(() -> view.btnupload.setEnabled(true));
        });
    }
}
