package dngsoftware.spoolid;

import android.app.Dialog;
import android.widget.EditText;

import java.security.SecureRandom;
import java.util.Locale;

import dngsoftware.spoolid.databinding.ManualDialogBinding;

/** Edit every field of the tag by hand. */
final class ManualTagScreen {

    private static final String[] KEYS = {"mon", "day", "yr", "ven", "bat", "mat", "col", "len", "ser", "res"};
    private static final int[] LENGTHS = {1, 2, 2, 4, 2, 6, 7, 4, 6, 6};
    private static final int[] DEFAULTS = {
            R.string.def_mon, R.string.def_day, R.string.def_yr, R.string.def_ven, R.string.def_bat,
            R.string.def_mat, R.string.def_col, R.string.def_len, R.string.def_ser, R.string.def_res};

    private final MainActivity host;
    private final Ui ui;

    ManualTagScreen(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
    }

    void open() {
        ManualDialogBinding view = ManualDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.custom_tag_data);
        EditText[] fields = {
                view.txtmonth, view.txtday, view.txtyear, view.txtvendor, view.txtbatch,
                view.txtmaterial, view.txtcolor, view.txtlength, view.txtserial, view.txtreserve};
        for (int i = 0; i < fields.length; i++) {
            fields[i].setText(ui.prefs.get(KEYS[i], host.getString(DEFAULTS[i])));
        }

        view.btncls.setOnClickListener(v -> dialog.dismiss());
        view.layoutColor.setEndIconOnClickListener(v -> {
            String current = Ui.text(view.txtcolor);
            String start = current.length() == 7 ? current.substring(1) : host.color;
            host.colorPicker.open(start, hex -> view.txtcolor.setText("0" + hex));
        });
        view.layoutSerial.setEndIconOnClickListener(v -> view.txtserial.setText(
                String.format(Locale.US, "%06d", new SecureRandom().nextInt(900000))));

        view.btnread.setOnClickListener(v -> host.runOnTag(io -> {
            String data = io.read();
            ui.post(() -> {
                if (data.length() < 40) {
                    ui.toast(R.string.error_reading_tag);
                } else if (data.startsWith("\0")) {
                    ui.toast(R.string.unknown_or_empty_tag);
                } else {
                    int start = 0;
                    for (int i = 0; i < fields.length; i++) {
                        fields[i].setText(data.substring(start, start + LENGTHS[i]).toUpperCase());
                        start += LENGTHS[i];
                    }
                    ui.toast(R.string.data_read_from_tag);
                }
            });
        }, R.string.error_reading_tag));

        view.btnwrite.setOnClickListener(v -> {
            StringBuilder data = new StringBuilder();
            for (int i = 0; i < fields.length; i++) {
                String value = Ui.text(fields[i]);
                if (value.length() != LENGTHS[i]) {
                    ui.toast(R.string.incorrect_tag_data_length);
                    return;
                }
                data.append(value);
            }
            host.writeTag(data.toString());
            save(fields);
        });
        view.btnfmt.setOnClickListener(v -> host.confirmFormat());
        view.btnrst.setOnClickListener(v -> {
            for (int i = 0; i < fields.length; i++) {
                fields[i].setText(DEFAULTS[i]);
            }
            save(fields);
            ui.toast(R.string.values_reset);
        });
        dialog.show();
    }

    private void save(EditText[] fields) {
        for (int i = 0; i < fields.length; i++) {
            ui.prefs.put(KEYS[i], Ui.text(fields[i]).toUpperCase());
        }
    }
}
