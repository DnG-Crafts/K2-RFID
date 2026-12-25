package dngsoftware.spoolid;

import android.Manifest;
import android.app.Dialog;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.media.AudioManager;
import android.media.ToneGenerator;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.ForegroundColorSpan;
import android.util.Log;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.inputmethod.InputMethodManager;
import android.widget.AdapterView;
import android.widget.EditText;
import android.widget.Spinner;
import android.widget.Toast;

import androidx.annotation.ColorRes;
import androidx.annotation.NonNull;
import androidx.appcompat.app.AlertDialog;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.content.ContextCompat;
import androidx.recyclerview.widget.RecyclerView;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** What every screen needs: threads, toasts and consistently styled dialogs. */
public final class Ui {

    public final AppCompatActivity activity;
    public final Prefs prefs;
    public final Catalog catalog;
    private final Handler main = new Handler(Looper.getMainLooper());
    /** Network and database work. */
    private final ExecutorService io = Executors.newCachedThreadPool();
    private final List<Dialog> dialogs = new ArrayList<>();
    private Toast toast;

    public Ui(AppCompatActivity activity) {
        this.activity = activity;
        prefs = new Prefs(activity);
        catalog = new Catalog(activity);
    }

    public void background(Runnable task) {
        io.execute(task);
    }

    public void post(Runnable task) {
        main.post(() -> {
            if (!activity.isDestroyed()) task.run();
        });
    }

    public void postDelayed(Runnable task, long millis) {
        main.postDelayed(() -> {
            if (!activity.isDestroyed()) task.run();
        }, millis);
    }

    public void toast(CharSequence text) {
        toast(text, Toast.LENGTH_SHORT);
    }

    public void toast(int resId) {
        toast(activity.getText(resId), Toast.LENGTH_SHORT);
    }

    public void toast(CharSequence text, int duration) {
        main.post(() -> {
            if (toast != null) toast.cancel();
            toast = Toast.makeText(activity.getApplicationContext(), text, duration);
            toast.show();
        });
    }

    public int color(@ColorRes int id) {
        return ContextCompat.getColor(activity, id);
    }

    public Dialog fullScreen(View content, int title) {
        Dialog dialog = new Dialog(activity, R.style.Theme_SpoolID) {
            @Override
            public boolean dispatchTouchEvent(@NonNull MotionEvent event) {
                try {
                    return super.dispatchTouchEvent(event);
                } catch (IndexOutOfBoundsException e) {
                    // Android bug: word selection can use a position outside the text
                    // (WordIterator, via Editor.onTouchEvent). Drop the touch instead of crashing.
                    Log.w("Ui", "Ignored a text selection error", e);
                    return true;
                }
            }
        };
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(false);
        dialog.setTitle(title);
        dialog.setContentView(content);
        track(dialog);
        return dialog;
    }

    /** Dialogs registered here are dismissed when the activity goes away. */
    public void track(Dialog dialog) {
        for (Iterator<Dialog> it = dialogs.iterator(); it.hasNext(); ) {
            if (!it.next().isShowing()) it.remove();
        }
        dialogs.add(dialog);
    }

    private CharSequence tinted(CharSequence text, int colorRes) {
        SpannableString span = new SpannableString(text);
        span.setSpan(new ForegroundColorSpan(color(colorRes)), 0, span.length(), Spanned.SPAN_INCLUSIVE_INCLUSIVE);
        return span;
    }

    /** A themed alert. Pass null as the action for an information-only dialog. */
    public void alert(CharSequence title, CharSequence message, CharSequence action, Runnable onAction) {
        AlertDialog.Builder builder = new AlertDialog.Builder(activity)
                .setTitle(tinted(title, R.color.primary_brand))
                .setMessage(tinted(message, R.color.text_main))
                .setNegativeButton(R.string.cancel, (d, which) -> d.dismiss());
        if (action != null) {
            builder.setPositiveButton(action, (d, which) -> onAction.run());
        }
        AlertDialog alert = builder.create();
        track(alert);
        alert.show();
        if (alert.getWindow() != null) {
            alert.getWindow().setBackgroundDrawableResource(R.color.background_alt);
        }
        int brand = color(R.color.primary_brand);
        if (action != null) alert.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(brand);
        alert.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(brand);
    }

    /** Android 17 blocks LAN connections until the user allows them. */
    public boolean localNetworkAllowed() {
        if (Build.VERSION.SDK_INT < 37 || ContextCompat.checkSelfPermission(activity,
                Manifest.permission.ACCESS_LOCAL_NETWORK) == PackageManager.PERMISSION_GRANTED) {
            return true;
        }
        activity.requestPermissions(new String[]{Manifest.permission.ACCESS_LOCAL_NETWORK}, 201);
        return false;
    }

    public void beep() {
        try {
            ToneGenerator tone = new ToneGenerator(AudioManager.STREAM_NOTIFICATION, 50);
            tone.startTone(ToneGenerator.TONE_CDMA_HIGH_L, 300);
            main.postDelayed(tone::release, 400);
        } catch (RuntimeException ignored) {
            // no tone generator available
        }
    }

    public static int contrastColor(int background) {
        double luminance = (0.299 * Color.red(background) + 0.587 * Color.green(background)
                + 0.114 * Color.blue(background)) / 255.0;
        return luminance > 0.5 ? Color.BLACK : Color.WHITE;
    }

    public static String text(EditText field) {
        return field.getText() == null ? "" : field.getText().toString();
    }

    public static void hideKeyboard(View view) {
        InputMethodManager imm = (InputMethodManager) view.getContext().getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) imm.hideSoftInputFromWindow(view.getWindowToken(), 0);
    }

    public static void hideKeyboardOnScroll(RecyclerView list) {
        list.addOnScrollListener(new RecyclerView.OnScrollListener() {
            @Override
            public void onScrolled(RecyclerView recyclerView, int dx, int dy) {
                if (Math.abs(dy) > 10) {
                    hideKeyboard(recyclerView);
                    View focused = recyclerView.getFocusedChild();
                    if (focused != null) focused.clearFocus();
                }
            }
        });
    }

    public interface OnPosition {
        void selected(int position);
    }

    public static void onSelected(Spinner spinner, OnPosition action) {
        spinner.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            @Override
            public void onItemSelected(AdapterView<?> parent, View view, int position, long id) {
                action.selected(position);
            }

            @Override
            public void onNothingSelected(AdapterView<?> parent) {
            }
        });
    }

    public void destroy() {
        for (Dialog dialog : dialogs) {
            if (dialog.isShowing()) dialog.dismiss();
        }
        dialogs.clear();
        io.shutdown();
    }
}
