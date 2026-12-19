package dngsoftware.spoolid;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Dialog;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.GradientDrawable;
import android.text.InputFilter;
import android.text.InputType;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewTreeObserver;
import android.widget.Button;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.SeekBar;
import android.widget.Toast;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.app.AlertDialog;
import androidx.core.content.ContextCompat;
import androidx.core.content.res.ResourcesCompat;
import androidx.core.util.Consumer;

import com.google.android.flexbox.FlexboxLayout;

import dngsoftware.spoolid.databinding.PickerDialogBinding;

/** RGB sliders, gradient, presets, hex entry and picking a colour from a photo. */
final class ColorPickerScreen {

    private final MainActivity host;
    private final Ui ui;
    private final ActivityResultLauncher<Void> camera;
    private final ActivityResultLauncher<String> cameraPermission;
    private Dialog dialog;
    private AlertDialog hexDialog;
    private PickerDialogBinding view;
    private Consumer<String> onPick;
    private Bitmap photo;

    ColorPickerScreen(MainActivity host) {
        this.host = host;
        this.ui = host.ui;
        camera = host.registerForActivityResult(new ActivityResultContracts.TakePicturePreview(), bitmap -> {
            if (bitmap != null && dialog != null && dialog.isShowing()) {
                showPhoto(bitmap);
            } else {
                ui.toast(R.string.photo_capture_cancelled_or_failed);
            }
        });
        cameraPermission = host.registerForActivityResult(new ActivityResultContracts.RequestPermission(), granted -> {
            if (granted) camera.launch(null);
            else ui.toast(R.string.camera_permission_is_required_to_take_photos);
        });
    }

    void open(String initial, Consumer<String> callback) {
        onPick = callback;
        view = PickerDialogBinding.inflate(host.getLayoutInflater());
        dialog = ui.fullScreen(view.getRoot(), R.string.pick_color);

        view.btncls.setOnClickListener(v -> {
            onPick.accept(view.txtcolor.getText().toString());
            dialog.dismiss();
        });

        section(view.rgbSlidersHeader, view.rgbSlidersContent, view.rgbSlidersToggleIcon, "RGB_VIEW", false);
        section(view.gradientPickerHeader, view.gradientPickerContent, view.gradientPickerToggleIcon, "PICKER_VIEW", true);
        section(view.presetColorsHeader, view.presetColorsContent, view.presetColorsToggleIcon, "PRESET_VIEW", true);
        section(view.photoColorHeader, view.photoColorContent, view.photoColorToggleIcon, "PHOTO_VIEW", false);

        SeekBar.OnSeekBarChangeListener onSlide = new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                showSliderColor();
            }

            @Override
            public void onStartTrackingTouch(SeekBar seekBar) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar seekBar) {
            }
        };
        view.redSlider.setOnSeekBarChangeListener(onSlide);
        view.greenSlider.setOnSeekBarChangeListener(onSlide);
        view.blueSlider.setOnSeekBarChangeListener(onSlide);
        setColor(Hex.isColor(initial) ? Color.parseColor("#" + initial) : Color.BLUE);

        addPresets();
        setupGradient();
        view.txtcolor.setOnClickListener(v -> enterHex());

        view.photoImage.setOnClickListener(v -> takePhoto());
        view.clearImage.setOnClickListener(v -> {
            photo = null;
            view.photoImage.setOnTouchListener(null);
            view.photoImage.setImageResource(R.drawable.camera);
            view.photoImage.setOnClickListener(x -> takePhoto());
            view.clearImage.setVisibility(View.GONE);
        });
        dialog.show();
    }

    void onConfigurationChanged() {
        if (hexDialog != null) hexDialog.dismiss();
        if (dialog != null && dialog.isShowing()) {
            String current = view.txtcolor.getText().toString();
            dialog.dismiss();
            open(current, onPick);
        }
    }

    private void setColor(int color) {
        view.redSlider.setProgress(Color.red(color));
        view.greenSlider.setProgress(Color.green(color));
        view.blueSlider.setProgress(Color.blue(color));
        showSliderColor();
    }

    private void showSliderColor() {
        int r = view.redSlider.getProgress();
        int g = view.greenSlider.getProgress();
        int b = view.blueSlider.getProgress();
        int color = Color.rgb(r, g, b);
        view.colorDisplay.setBackgroundColor(color);
        view.txtcolor.setText(Hex.rgb(r, g, b));
        view.txtcolor.setTextColor(Ui.contrastColor(color));
    }

    private void section(View header, View content, ImageView icon, String key, boolean expanded) {
        boolean open = ui.prefs.get(key, expanded);
        content.setVisibility(open ? View.VISIBLE : View.GONE);
        icon.setImageResource(open ? R.drawable.ic_arrow_up : R.drawable.ic_arrow_down);
        header.setOnClickListener(v -> {
            boolean show = content.getVisibility() != View.VISIBLE;
            content.setVisibility(show ? View.VISIBLE : View.GONE);
            icon.setImageResource(show ? R.drawable.ic_arrow_up : R.drawable.ic_arrow_down);
            ui.prefs.put(key, show);
        });
    }

    private void addPresets() {
        int size = (int) host.getResources().getDimension(R.dimen.preset_circle_size);
        int margin = (int) host.getResources().getDimension(R.dimen.preset_circle_margin);
        view.presetColorGrid.removeAllViews();
        for (int color : Constants.PRESET_COLORS) {
            Button button = new Button(host);
            FlexboxLayout.LayoutParams params = new FlexboxLayout.LayoutParams(size, size);
            params.setMargins(margin, margin, margin, margin);
            button.setLayoutParams(params);
            GradientDrawable circle = (GradientDrawable) ResourcesCompat
                    .getDrawable(host.getResources(), R.drawable.circle_shape, null).mutate();
            circle.setColor(color);
            button.setBackground(circle);
            button.setOnClickListener(v -> setColor(color));
            view.presetColorGrid.addView(button);
        }
    }

    /** Hue across, brightness down. Drawn once the view has a size (also when first expanded). */
    @SuppressLint("ClickableViewAccessibility")
    private void setupGradient() {
        View gradient = view.gradientPickerView;
        Bitmap[] bitmap = new Bitmap[1];
        gradient.getViewTreeObserver().addOnGlobalLayoutListener(new ViewTreeObserver.OnGlobalLayoutListener() {
            @Override
            public void onGlobalLayout() {
                int width = gradient.getWidth();
                int height = gradient.getHeight();
                if (width <= 0 || height <= 0) return;
                gradient.getViewTreeObserver().removeOnGlobalLayoutListener(this);
                int[] pixels = new int[width * height];
                float[] hsv = {0, 1, 0};
                for (int y = 0; y < height; y++) {
                    hsv[2] = 1f - (float) y / height;
                    for (int x = 0; x < width; x++) {
                        hsv[0] = (float) x / width * 360f;
                        pixels[y * width + x] = Color.HSVToColor(hsv);
                    }
                }
                bitmap[0] = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888);
                gradient.setBackground(new BitmapDrawable(host.getResources(), bitmap[0]));
            }
        });
        gradient.setOnTouchListener((v, event) -> {
            if (bitmap[0] == null) return false;
            if (event.getAction() == MotionEvent.ACTION_DOWN || event.getAction() == MotionEvent.ACTION_MOVE) {
                v.getParent().requestDisallowInterceptTouchEvent(true);
                pickFrom(bitmap[0], event);
                return true;
            }
            return false;
        });
    }

    private void pickFrom(Bitmap bitmap, MotionEvent event) {
        int x = Math.max(0, Math.min(bitmap.getWidth() - 1, (int) event.getX()));
        int y = Math.max(0, Math.min(bitmap.getHeight() - 1, (int) event.getY()));
        setColor(bitmap.getPixel(x, y));
    }

    private void takePhoto() {
        if (ContextCompat.checkSelfPermission(host, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            camera.launch(null);
        } else {
            cameraPermission.launch(Manifest.permission.CAMERA);
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private void showPhoto(Bitmap bitmap) {
        ImageView image = view.photoImage;
        image.setImageBitmap(bitmap);
        image.setOnClickListener(null);
        view.clearImage.setVisibility(View.VISIBLE);
        photo = null;
        image.setOnTouchListener((v, event) -> {
            if (event.getAction() == MotionEvent.ACTION_DOWN || event.getAction() == MotionEvent.ACTION_MOVE) {
                v.getParent().requestDisallowInterceptTouchEvent(true);
                if (photo == null) {
                    // What is on screen, so touch positions map straight to pixels.
                    photo = Bitmap.createBitmap(v.getWidth(), v.getHeight(), Bitmap.Config.ARGB_8888);
                    v.draw(new Canvas(photo));
                }
                pickFrom(photo, event);
            }
            return true;
        });
    }

    private void enterHex() {
        EditText input = new EditText(host);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS);
        input.setHint(R.string.rrggbb);
        input.setTextAlignment(View.TEXT_ALIGNMENT_CENTER);
        input.setText(view.txtcolor.getText());
        InputFilter hexOnly = (source, start, end, dest, dstart, dend) ->
                source.subSequence(start, end).toString().replaceAll("[^0-9a-fA-F]", "");
        input.setFilters(new InputFilter[]{hexOnly, new InputFilter.LengthFilter(6), new InputFilter.AllCaps()});

        hexDialog = new AlertDialog.Builder(host, R.style.AlertDialogTheme)
                .setTitle(R.string.enter_hex_color_rrggbb)
                .setView(input)
                .setPositiveButton(R.string.submit, (d, which) -> {
                    String hex = input.getText().toString().trim();
                    if (Hex.isColor(hex)) setColor(Color.parseColor("#" + hex));
                    else ui.toast(host.getString(R.string.invalid_hex_code_please_use_rrggbb_format), Toast.LENGTH_LONG);
                })
                .setNegativeButton(R.string.cancel, (d, which) -> d.cancel())
                .create();
        ui.track(hexDialog);
        hexDialog.show();
        int brand = Color.parseColor("#82B1FF");
        hexDialog.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(brand);
        hexDialog.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(brand);
    }
}
