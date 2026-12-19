package dngsoftware.spoolid;

import android.app.Dialog;
import android.content.ComponentName;
import android.content.pm.PackageManager;
import android.graphics.Color;

import androidx.appcompat.app.AppCompatDelegate;

import dngsoftware.spoolid.databinding.SettingsDialogBinding;

final class SettingsScreen {

    private final MainActivity host;
    private final Ui ui;

    SettingsScreen(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
    }

    void open() {
        SettingsDialogBinding view = SettingsDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.settings);

        view.readswitch.setChecked(ui.prefs.get("autoread", false));
        view.readswitch.setOnCheckedChangeListener((b, checked) -> ui.prefs.put("autoread", checked));

        view.launchswitch.setChecked(ui.prefs.get("autoLaunch", true));
        view.launchswitch.setOnCheckedChangeListener((b, checked) -> {
            setLaunchOnTag(checked);
            ui.prefs.put("autoLaunch", checked);
        });

        view.themeswitch.setChecked(ui.prefs.get("enabledm", false));
        view.themeswitch.setOnCheckedChangeListener((b, checked) -> {
            ui.prefs.put("enabledm", checked);
            AppCompatDelegate.setDefaultNightMode(checked
                    ? AppCompatDelegate.MODE_NIGHT_YES : AppCompatDelegate.MODE_NIGHT_NO);
        });

        view.spoolswitch.setChecked(ui.prefs.get("enablesm", false));
        view.smhost.setText(ui.prefs.get("smhost", ""));
        view.smport.setText(String.valueOf(ui.prefs.get("smport", 7912)));
        enableSpoolman(view, view.spoolswitch.isChecked());
        view.spoolswitch.setOnCheckedChangeListener((b, checked) -> {
            enableSpoolman(view, checked);
            host.showSpoolmanButton(checked);
            ui.prefs.put("enablesm", checked);
        });

        view.btncls.setOnClickListener(v -> dialog.dismiss());
        dialog.setOnDismissListener(d -> {
            ui.prefs.put("smhost", Ui.text(view.smhost).trim());
            try {
                int port = Integer.parseInt(Ui.text(view.smport).trim());
                if (port > 0 && port < 65536) ui.prefs.put("smport", port);
            } catch (NumberFormatException ignored) {
                // keep the previous port
            }
        });
        dialog.show();
    }

    private void enableSpoolman(SettingsDialogBinding view, boolean enabled) {
        int color = enabled ? ui.color(R.color.text_main) : Color.GRAY;
        view.smhost.setEnabled(enabled);
        view.smport.setEnabled(enabled);
        view.smhost.setTextColor(color);
        view.smport.setTextColor(color);
    }

    private void setLaunchOnTag(boolean enabled) {
        host.getPackageManager().setComponentEnabledSetting(
                new ComponentName(host, LaunchActivity.class),
                enabled ? PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        : PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP);
    }
}
