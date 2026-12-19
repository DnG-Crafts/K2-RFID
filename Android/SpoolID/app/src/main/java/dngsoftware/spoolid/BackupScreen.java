package dngsoftware.spoolid;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.widget.Toast;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.core.content.ContextCompat;
import androidx.documentfile.provider.DocumentFile;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.Locale;

/** Export and import of the app database. */
final class BackupScreen {

    private final MainActivity host;
    private final Ui ui;
    private final ActivityResultLauncher<Intent> folderChooser;
    private final ActivityResultLauncher<Intent> fileChooser;
    private final ActivityResultLauncher<String> storagePermission;
    private Runnable afterPermission;

    BackupScreen(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
        folderChooser = host.registerForActivityResult(new ActivityResultContracts.StartActivityForResult(), result -> {
            Intent data = result.getData();
            if (result.getResultCode() != MainActivity.RESULT_OK || data == null || data.getData() == null) {
                ui.toast(R.string.export_cancelled);
            } else {
                exportTo(data.getData());
            }
        });
        fileChooser = host.registerForActivityResult(new ActivityResultContracts.StartActivityForResult(), result -> {
            Intent data = result.getData();
            if (result.getResultCode() != MainActivity.RESULT_OK || data == null || data.getData() == null) {
                ui.toast(R.string.import_cancelled);
            } else {
                importChosen(data.getData());
            }
        });
        storagePermission = host.registerForActivityResult(new ActivityResultContracts.RequestPermission(), granted -> {
            if (!granted) {
                ui.toast(host.getString(R.string.storage_permission_denied_cannot_perform_action), Toast.LENGTH_LONG);
            } else if (afterPermission != null) {
                afterPermission.run();
            }
            afterPermission = null;
        });
    }

    void confirmExport() {
        String type = host.type();
        ui.alert(host.getString(R.string.export_database),
                String.format(host.getString(R.string.backup_s_database_material_database_s_db),
                        type.toUpperCase(), type),
                host.getString(R.string.export), () -> {
                    if (Build.VERSION.SDK_INT < 29) {
                        withStoragePermission(this::legacyExport);
                    } else {
                        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
                        intent.putExtra(Intent.EXTRA_TITLE, host.getString(R.string.select_backup_folder));
                        folderChooser.launch(intent);
                    }
                });
    }

    void confirmImport() {
        ui.alert(host.getString(R.string.import_database),
                String.format(host.getString(R.string.restore_s_database), host.type().toUpperCase()),
                host.getString(R.string.simport), () -> {
                    if (Build.VERSION.SDK_INT < 29) {
                        withStoragePermission(this::legacyImport);
                    } else {
                        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                        intent.addCategory(Intent.CATEGORY_OPENABLE);
                        intent.setType("application/octet-stream");
                        intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{
                                "application/x-sqlite3", "application/vnd.sqlite3", "application/octet-stream"});
                        fileChooser.launch(intent);
                    }
                });
    }

    private void withStoragePermission(Runnable action) {
        if (ContextCompat.checkSelfPermission(host, Manifest.permission.WRITE_EXTERNAL_STORAGE)
                == PackageManager.PERMISSION_GRANTED) {
            action.run();
        } else {
            afterPermission = action;
            storagePermission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE);
        }
    }

    private void report(int message) {
        ui.toast(host.getText(message), Toast.LENGTH_LONG);
    }

    private void fail(int prefix, Exception e) {
        ui.toast(host.getString(prefix) + e.getMessage(), Toast.LENGTH_LONG);
    }

    private void exportTo(Uri folder) {
        String type = host.type();
        ui.background(() -> {
            try {
                DocumentFile directory = DocumentFile.fromTreeUri(host, folder);
                if (directory == null || !directory.canWrite()) {
                    report(R.string.cannot_write_to_selected_directory);
                    return;
                }
                DocumentFile file = directory.createFile("application/octet-stream", Catalog.fileName(type) + ".db");
                if (file == null) {
                    report(R.string.failed_to_create_db_backup_file);
                    return;
                }
                try (OutputStream out = host.getContentResolver().openOutputStream(file.getUri())) {
                    if (out == null) throw new IOException("Unable to open the backup file");
                    ui.catalog.exportTo(type, out);
                }
                report(R.string.database_exported_successfully);
                ui.post(host::reloadCatalog);
            } catch (Exception e) {
                fail(R.string.database_saf_export_failed, e);
            }
        });
    }

    private void legacyExport() {
        String type = host.type();
        ui.background(() -> {
            try {
                File directory = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS);
                directory.mkdirs();
                try (OutputStream out = new FileOutputStream(new File(directory, Catalog.fileName(type) + ".db"))) {
                    ui.catalog.exportTo(type, out);
                }
                report(R.string.database_exported_successfully_to_downloads_folder);
            } catch (Exception e) {
                fail(R.string.database_legacy_export_failed, e);
            }
        });
    }

    private void importChosen(Uri source) {
        String type = host.type();
        String picked = Uri.decode(source.toString()).toLowerCase(Locale.ROOT);
        DocumentFile document = DocumentFile.fromSingleUri(host, source);
        if (document != null && document.getName() != null) {
            picked += "\n" + document.getName().toLowerCase(Locale.ROOT);
        }
        if (!picked.contains(Catalog.fileName(type))) {
            ui.toast(String.format(host.getString(R.string.incorrect_database_file_selected_the_s_database_is_required),
                    type.toUpperCase()), Toast.LENGTH_LONG);
            return;
        }
        importFile(type, source, R.string.database_saf_import_failed);
    }

    private void legacyImport() {
        String type = host.type();
        String name = Catalog.fileName(type) + ".db";
        File file = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), name);
        if (!file.exists()) {
            // exports go to Documents
            file = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS), name);
        }
        if (!file.exists()) {
            ui.toast(host.getString(R.string.backup_file_not_found_in_downloads) + name, Toast.LENGTH_LONG);
            return;
        }
        importFile(type, Uri.fromFile(file), R.string.database_legacy_import_failed);
    }

    private void importFile(String type, Uri source, int failure) {
        ui.background(() -> {
            try {
                ui.catalog.importFrom(type, source);
                report(R.string.database_imported_successfully);
            } catch (Exception e) {
                fail(failure, e);
            }
            ui.post(host::reloadCatalog);
        });
    }
}
