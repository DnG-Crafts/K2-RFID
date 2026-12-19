package dngsoftware.spoolid;

import android.Manifest;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.nfc.NfcAdapter;
import android.nfc.Tag;
import android.nfc.TagLostException;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.provider.Settings;
import android.view.MenuItem;
import android.view.MotionEvent;
import android.view.View;
import android.widget.ArrayAdapter;

import androidx.annotation.NonNull;
import androidx.appcompat.app.AppCompatActivity;
import androidx.appcompat.app.AppCompatDelegate;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import androidx.core.view.GravityCompat;

import com.google.android.material.navigation.NavigationView;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import dngsoftware.spoolid.databinding.ActivityMainBinding;

public class MainActivity extends AppCompatActivity
        implements NfcAdapter.ReaderCallback, NavigationView.OnNavigationItemSelectedListener {

    /** Work to run against the tapped tag, on the NFC thread. */
    interface TagAction {
        void run(TagIo tag) throws IOException;
    }

    Ui ui;
    ActivityMainBinding main;
    /** Printer names as shown in the spinner; shared with the manage screen. */
    final List<String> printers = new ArrayList<>();
    String printer = "";
    String brand;
    String materialId;
    String materialName = "";
    String weight = Constants.MATERIAL_WEIGHTS[0];
    String color = "0000FF";
    int spoolmanSpoolId;
    /** The newest handle for the tag on the phone. */
    volatile Tag currentTag;
    private final RepeatFilter repeats = new RepeatFilter();

    private final ExecutorService nfcThread = Executors.newSingleThreadExecutor();
    private NfcAdapter nfcAdapter;
    private ArrayAdapter<String> printerAdapter;
    private ArrayAdapter<MaterialItem> materialAdapter;

    ColorPickerScreen colorPicker;
    private ManualTagScreen manualTag;
    private PrinterScreens printerScreens;
    private FilamentEditor filamentEditor;
    private SpoolmanScreen spoolman;
    private SettingsScreen settings;
    private TagMemoryScreen tagMemory;
    private BackupScreen backup;

    private final BroadcastReceiver nfcStateReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            startNfc();
        }
    };

    /** Lower case printer name, as used in setting keys, file names and on the tag. */
    String type() {
        return printer.toLowerCase();
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        Prefs prefs = new Prefs(this);
        AppCompatDelegate.setDefaultNightMode(prefs.get("enabledm", false)
                ? AppCompatDelegate.MODE_NIGHT_YES : AppCompatDelegate.MODE_NIGHT_NO);
        super.onCreate(savedInstanceState);
        ui = new Ui(this);
        main = ActivityMainBinding.inflate(getLayoutInflater());
        setContentView(main.getRoot());

        colorPicker = new ColorPickerScreen(this);
        manualTag = new ManualTagScreen(this);
        printerScreens = new PrinterScreens(this);
        filamentEditor = new FilamentEditor(this);
        spoolman = new SpoolmanScreen(this);
        settings = new SettingsScreen(this);
        tagMemory = new TagMemoryScreen(this);
        backup = new BackupScreen(this);

        requestNeededPermissions();
        loadPrinterList();
        setupMainScreen();

        nfcAdapter = NfcAdapter.getDefaultAdapter(this);
        ContextCompat.registerReceiver(this, nfcStateReceiver,
                new IntentFilter(NfcAdapter.ACTION_ADAPTER_STATE_CHANGED), ContextCompat.RECEIVER_EXPORTED);

        if (printers.isEmpty()) {
            printerScreens.manage(true);
        }
    }

    private void requestNeededPermissions() {
        List<String> wanted = new ArrayList<>();
        if (Build.VERSION.SDK_INT >= 37) {
            wanted.add(Manifest.permission.ACCESS_LOCAL_NETWORK);
        }
        if (Build.VERSION.SDK_INT >= 23 && Build.VERSION.SDK_INT < 29) {
            wanted.add(Manifest.permission.WRITE_EXTERNAL_STORAGE);
        }
        for (int i = wanted.size() - 1; i >= 0; i--) {
            if (ContextCompat.checkSelfPermission(this, wanted.get(i)) == PackageManager.PERMISSION_GRANTED) {
                wanted.remove(i);
            }
        }
        if (!wanted.isEmpty()) {
            ActivityCompat.requestPermissions(this, wanted.toArray(new String[0]), 200);
        }
    }

    private void loadPrinterList() {
        printers.addAll(ui.prefs.printers());
        if (ui.prefs.get("printer", "").isEmpty()) {
            ui.prefs.put("newformat", true);
        } else if (printers.isEmpty() && !ui.prefs.get("newformat", false)) {
            // Upgrade from a release that had a fixed set of printers.
            printers.add("K2");
            printers.add("K1");
            printers.add("HI");
            ui.prefs.savePrinters(printers);
            ui.prefs.put("newformat", true);
        }
    }

    private void setupMainScreen() {
        printerAdapter = new ArrayAdapter<>(this, R.layout.spinner_item, printers);
        main.type.setAdapter(printerAdapter);
        selectPrinter(ui.prefs.get("printer", ""));
        Ui.onSelected(main.type, position -> {
            String selected = printers.get(position);
            if (!selected.equals(printer)) {
                selectPrinter(selected);
            }
        });

        Ui.onSelected(main.brand, position -> {
            String selected = (String) main.brand.getItemAtPosition(position);
            if (!selected.equals(brand)) {
                brand = selected;
                showMaterials();
            }
        });
        Ui.onSelected(main.material, position -> setMaterial(materialAdapter.getItem(position)));

        main.spoolsize.setAdapter(new ArrayAdapter<>(this, R.layout.spinner_item, Constants.MATERIAL_WEIGHTS));
        Ui.onSelected(main.spoolsize, position -> weight = Constants.MATERIAL_WEIGHTS[position]);

        showColor(color);
        main.colorview.setOnClickListener(v -> pickColor());
        main.colorspin.setOnTouchListener((v, event) -> {
            if (event.getAction() == MotionEvent.ACTION_UP) {
                v.performClick();
                pickColor();
            }
            return true;
        });

        main.readbutton.setOnClickListener(v -> readSpool());
        main.writebutton.setOnClickListener(v -> writeSpool());
        main.addbutton.setOnClickListener(v -> filamentEditor.confirmAdd());
        main.editbutton.setOnClickListener(v -> filamentEditor.edit());
        main.deletebutton.setOnClickListener(v -> filamentEditor.confirmDelete());
        main.menubutton.setOnClickListener(v -> main.drawerLayout.openDrawer(GravityCompat.START));
        main.navView.setNavigationItemSelectedListener(this);

        showSpoolmanButton(ui.prefs.get("enablesm", false));
        main.smbutton.setOnClickListener(v -> spoolman.open());
    }

    private void pickColor() {
        colorPicker.open(color, this::showColor);
    }

    void showColor(String hex) {
        if (!Hex.isColor(hex)) return;
        color = hex.toUpperCase();
        int value = Color.parseColor("#" + color);
        main.colorview.setBackgroundColor(value);
        main.txtcolor.setText(color);
        main.txtcolor.setTextColor(Ui.contrastColor(value));
    }

    void showSpoolmanButton(boolean visible) {
        main.smbutton.setVisibility(visible ? View.VISIBLE : View.INVISIBLE);
        if (visible) spoolman.loadColorNames();
    }

    /** Switches printer (by name, ignoring case) and reloads brands and materials. */
    private void selectPrinter(String name) {
        int index = -1;
        for (int i = 0; i < printers.size(); i++) {
            if (printers.get(i).equalsIgnoreCase(name)) index = i;
        }
        if (index < 0 && !printers.isEmpty()) index = 0;
        printer = index < 0 ? "" : printers.get(index);
        if (index >= 0) {
            main.type.setSelection(index);
            ui.prefs.put("printer", type());
        }
        reloadCatalog();
    }

    /** Call after printers were added or removed. */
    void printersChanged() {
        printerAdapter.notifyDataSetChanged();
        selectPrinter(printer);
    }

    /** Re-reads the current printer's database, keeping the selection where possible. */
    void reloadCatalog() {
        List<String> brands = printer.isEmpty() ? new ArrayList<>() : ui.catalog.brands(type());
        if (!brands.contains(brand)) {
            brand = brands.isEmpty() ? null : brands.get(0);
        }
        main.brand.setAdapter(new ArrayAdapter<>(this, R.layout.spinner_item, brands));
        if (brand != null) main.brand.setSelection(brands.indexOf(brand));
        showMaterials();
    }

    private void showMaterials() {
        List<MaterialItem> items = brand == null ? new ArrayList<>() : ui.catalog.materials(type(), brand);
        materialAdapter = new ArrayAdapter<>(this, R.layout.spinner_item, items);
        main.material.setAdapter(materialAdapter);
        int index = 0;
        for (int i = 0; i < items.size(); i++) {
            if (items.get(i).getMaterialID().equals(materialId)) index = i;
        }
        if (items.isEmpty()) {
            setMaterial(null);
        } else {
            main.material.setSelection(index);
            setMaterial(items.get(index));
        }
    }

    private void setMaterial(MaterialItem item) {
        materialId = item == null ? null : item.getMaterialID();
        materialName = item == null ? "" : item.getMaterialName();
    }

    // ---- NFC -------------------------------------------------------------------------------

    private void startNfc() {
        if (nfcAdapter == null) return;
        boolean enabled = nfcAdapter.isEnabled();
        showNfcDisabled(!enabled);
        if (enabled) {
            Bundle options = new Bundle();
            options.putInt(NfcAdapter.EXTRA_READER_PRESENCE_CHECK_DELAY, 250);
            nfcAdapter.enableReaderMode(this, this,
                    NfcAdapter.FLAG_READER_NFC_A | NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK, options);
        }
    }

    private void showNfcDisabled(boolean disabled) {
        main.txtmsg.setText(R.string.rfid_disabled_tap_here_to_enable_nfc);
        main.txtmsg.setVisibility(disabled ? View.VISIBLE : View.INVISIBLE);
        main.tagid.setVisibility(disabled ? View.INVISIBLE : View.VISIBLE);
        main.lbltagid.setVisibility(disabled ? View.INVISIBLE : View.VISIBLE);
        main.txtmsg.setOnClickListener(v -> startActivity(new Intent(Settings.ACTION_NFC_SETTINGS)));
    }

    @Override
    protected void onResume() {
        super.onResume();
        startNfc();
    }

    @Override
    protected void onPause() {
        super.onPause();
        if (nfcAdapter != null) nfcAdapter.disableReaderMode(this);
    }

    @Override
    public void onTagDiscovered(Tag tag) {
        ui.post(() -> {
            boolean repeat = repeats.isRepeat(tag.getId(), SystemClock.elapsedRealtime());
            if (tag.getId().length != 4) {
                currentTag = null;
                if (repeat) return;
                ui.toast(R.string.tag_not_compatible);
                main.tagid.setTextColor(ui.color(R.color.primary_error));
                main.tagid.setText(R.string.error);
                return;
            }
            currentTag = tag; // older handles stop working, so always keep the latest
            if (repeat) return;
            ui.toast(getString(R.string.tag_found) + Hex.spaced(tag.getId()));
            showTagId(false);
            runOnTag(io -> {
                boolean encrypted = io.isEncrypted();
                ui.post(() -> showTagId(encrypted));
            }, R.string.error_reading_tag);
            if (ui.prefs.get("autoread", false)) {
                readSpool();
            }
        });
    }

    private void showTagId(boolean locked) {
        if (currentTag == null) return;
        String id = Hex.spaced(currentTag.getId());
        main.tagid.setTextColor(ui.color(R.color.text_main));
        main.tagid.setText(locked ? "\uD83D\uDD10 " + id : id);
    }

    /** Queues tag work; failures are reported with a toast. */
    void runOnTag(TagAction action, int errorMessage) {
        Tag requested = currentTag;
        if (requested == null) {
            ui.toast(R.string.no_tag_found);
            return;
        }
        byte[] uid = requested.getId();
        nfcThread.execute(() -> {
            // The tag may have been reported again while this was waiting its turn.
            Tag tag = currentTag;
            if (tag == null || !Arrays.equals(uid, tag.getId())) {
                ui.toast(getString(errorMessage) + " - the tag changed, tap it again");
                return;
            }
            try (TagIo io = new TagIo(tag)) {
                action.run(io);
            } catch (TagIo.UnsupportedTagException e) {
                ui.toast(R.string.invalid_tag_type);
            } catch (TagIo.AuthException e) {
                ui.toast(R.string.authentication_failed);
            } catch (TagLostException | SecurityException e) {
                // moved away, or the handle is from an earlier tap
                ui.toast(getString(errorMessage) + " - hold the tag still and tap again");
            } catch (IOException | RuntimeException e) {
                ui.toast(errorMessage);
            } finally {
                repeats.touch(uid, SystemClock.elapsedRealtime());
            }
        });
    }

    private void readSpool() {
        runOnTag(io -> {
            String data = io.read();
            ui.post(() -> showSpool(data));
        }, R.string.error_reading_tag);
    }

    private void showSpool(String data) {
        if (data.length() < 40) {
            ui.toast(R.string.error_reading_tag);
            return;
        }
        String onTag = TagCodec.printerType(data);
        for (String name : printers) {
            if (name.equalsIgnoreCase(onTag)) selectPrinter(name);
        }
        String id = TagCodec.materialId(data);
        Filament filament = printer.isEmpty() ? null : ui.catalog.find(type(), id);
        String tagColor = TagCodec.color(data);
        if (filament == null || !Hex.isColor(tagColor)) {
            ui.toast(R.string.unknown_or_empty_tag);
            return;
        }
        materialId = id;
        brand = filament.filamentVendor;
        reloadCatalog();
        showColor(tagColor);
        main.spoolsize.setSelection(Constants.weightIndexForLength(TagCodec.length(data)));
        ui.toast(R.string.data_read_from_tag);
    }

    private void writeSpool() {
        if (materialId == null) {
            ui.toast("Select a filament first");
            return;
        }
        int serial = 1;
        if (ui.prefs.get("enablesm", false) && spoolmanSpoolId > 0) {
            serial = spoolmanSpoolId;
        }
        writeTag(TagCodec.build(materialId, color, Constants.lengthForWeight(weight), serial, type()));
    }

    void writeTag(String data) {
        runOnTag(io -> {
            io.write(data);
            ui.post(() -> showTagId(true));
            ui.beep();
            ui.toast(R.string.data_written_to_tag);
        }, R.string.error_writing_to_tag);
    }

    void confirmFormat() {
        if (currentTag == null) {
            ui.toast(R.string.no_tag_found);
            return;
        }
        ui.alert(getString(R.string.format_tag_q), getString(R.string.erase_message), getString(R.string.format),
                () -> runOnTag(io -> {
                    io.format();
                    ui.post(() -> showTagId(false));
                    ui.beep();
                    ui.toast(R.string.tag_formatted);
                }, R.string.error_formatting_tag));
    }

    // ---- Menu and lifecycle -----------------------------------------------------------------

    @Override
    public boolean onNavigationItemSelected(@NonNull MenuItem item) {
        int id = item.getItemId();
        main.drawerLayout.closeDrawer(GravityCompat.START);
        if (printers.isEmpty()) {
            printerScreens.manage(true);
            return true;
        }
        if (id == R.id.nav_upload) printerScreens.upload();
        else if (id == R.id.nav_download) printerScreens.download();
        else if (id == R.id.nav_export) backup.confirmExport();
        else if (id == R.id.nav_import) backup.confirmImport();
        else if (id == R.id.nav_manual) manualTag.open();
        else if (id == R.id.nav_format) confirmFormat();
        else if (id == R.id.nav_memory) tagMemory.open();
        else if (id == R.id.nav_manage) printerScreens.manage(false);
        else if (id == R.id.nav_settings) settings.open();
        return true;
    }

    @Override
    public void onConfigurationChanged(@NonNull Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        colorPicker.onConfigurationChanged();
    }

    @Override
    protected void onDestroy() {
        unregisterReceiver(nfcStateReceiver);
        ui.destroy();
        nfcThread.shutdown();
        super.onDestroy();
    }
}
