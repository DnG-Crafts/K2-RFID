package dngsoftware.spoolid;

import android.app.Dialog;
import android.content.Intent;
import android.net.Uri;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.content.res.AppCompatResources;
import androidx.documentfile.provider.DocumentFile;
import androidx.recyclerview.widget.LinearLayoutManager;

import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

import dngsoftware.spoolid.databinding.TagDialogBinding;

/** Shows every block on the tag and saves the dump to a text file. */
final class TagMemoryScreen {

    private final MainActivity host;
    private final Ui ui;
    private final ActivityResultLauncher<Intent> folderChooser;
    private TagIo.Dump dump;

    TagMemoryScreen(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
        folderChooser = host.registerForActivityResult(new ActivityResultContracts.StartActivityForResult(), result -> {
            Intent data = result.getData();
            if (result.getResultCode() != MainActivity.RESULT_OK || data == null || data.getData() == null) {
                ui.toast(R.string.save_cancelled);
            } else {
                save(data.getData());
            }
        });
    }

    void open() {
        dump = null;
        TagDialogBinding view = TagDialogBinding.inflate(host.getLayoutInflater());
        Dialog dialog = ui.fullScreen(view.getRoot(), R.string.tag_memory);
        view.recyclerView.setLayoutManager(new LinearLayoutManager(host));
        view.btncls.setOnClickListener(v -> dialog.dismiss());
        view.btnread.setOnClickListener(v -> read(view));
        view.btnsave.setOnClickListener(v -> {
            if (dump == null) return;
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
            intent.putExtra(Intent.EXTRA_TITLE, host.getString(R.string.select_save_folder));
            folderChooser.launch(intent);
        });
        dialog.show();
        if (host.currentTag != null) read(view);
    }

    private void read(TagDialogBinding view) {
        host.runOnTag(io -> {
            TagIo.Dump result = io.dump();
            ui.post(() -> show(view, result));
        }, R.string.error_reading_tag);
    }

    private void show(TagDialogBinding view, TagIo.Dump result) {
        dump = result;
        view.lbldesc.setText(result.typeName);
        tagItem[] items = new tagItem[result.blocks.size()];
        for (int i = 0; i < items.length; i++) {
            TagIo.Block block = result.blocks.get(i);
            tagItem item = new tagItem();
            int icon;
            if (block.kind == TagIo.Block.Kind.FAILED) {
                item.tKey = "FAILED AUTHENTICATION";
                item.tValue = "Key Required";
                icon = R.drawable.failed;
            } else {
                item.tKey = String.format(Locale.getDefault(), "Block %d | %s", block.number, block.definition);
                item.tValue = Hex.spaced(block.data);
                icon = block.kind == TagIo.Block.Kind.LOCKED ? R.drawable.locked
                        : block.kind == TagIo.Block.Kind.DATA ? R.drawable.writable : R.drawable.internal;
            }
            item.tImage = AppCompatResources.getDrawable(host, icon);
            items[i] = item;
        }
        tagAdapter adapter = new tagAdapter(host, items);
        adapter.setHasStableIds(true);
        view.recyclerView.setAdapter(adapter);
    }

    private void save(Uri folder) {
        TagIo.Dump current = dump;
        if (current == null) return;
        ui.background(() -> {
            String name = "TAG_" + current.uidHex.replace(" ", "") + ".txt";
            try {
                DocumentFile directory = DocumentFile.fromTreeUri(host, folder);
                DocumentFile existing = directory.findFile(name);
                if (existing != null) existing.delete();
                DocumentFile file = directory.createFile("text/plain", name);
                try (OutputStream out = host.getContentResolver().openOutputStream(file.getUri())) {
                    out.write(current.asText().getBytes(StandardCharsets.UTF_8));
                }
                ui.toast("Tag data saved as \n" + name);
            } catch (Exception e) {
                ui.toast("Failed to save tag");
            }
        });
    }
}
