package cn.yunmoan.thmr.thmr_app;

import android.app.Activity;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ComponentName;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.view.View;
import android.widget.*;

public final class IconSettingsActivity extends Activity {
    private Spinner image, color;
    private SeekBar size, opacity;
    private ImageView preview;
    private Bitmap source;
    private int current = -1;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        setResult(RESULT_CANCELED);
        int id = getIntent().getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID);
        AppWidgetManager manager = AppWidgetManager.getInstance(this);
        AppWidgetProviderInfo info = manager.getAppWidgetInfo(id);
        if (info == null || !new ComponentName(this, IconWidget.class).equals(info.provider)) {
            finish();
            return;
        }
        SharedPreferences prefs = IconWidget.settings(this, id);
        setContentView(R.layout.icon_settings);
        preview = findViewById(R.id.preview);
        image = spinner(R.id.image, IconWidget.NAMES, prefs.getInt("image", 0));
        color = spinner(R.id.color, new String[]{"樱白", "纯白", "夜色"}, prefs.getInt("color", 0));
        size = slider(R.id.size, prefs.getInt("size", 78) - 40);
        opacity = slider(R.id.opacity, prefs.getInt("opacity", 100));
        findViewById(R.id.save).setOnClickListener(v -> {
            prefs.edit().putInt("image", image.getSelectedItemPosition())
                    .putInt("color", color.getSelectedItemPosition())
                    .putInt("size", size.getProgress() + 40).putInt("opacity", opacity.getProgress()).apply();
            IconWidget.render(this, manager, id, manager.getAppWidgetOptions(id));
            setResult(RESULT_OK, new Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id));
            finish();
        });
        redraw();
    }

    private Spinner spinner(int id, String[] items, int index) {
        Spinner view = findViewById(id);
        view.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, items));
        view.setSelection(index);
        view.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            public void onItemSelected(AdapterView<?> parent, View item, int position, long row) { redraw(); }
            public void onNothingSelected(AdapterView<?> parent) {}
        });
        return view;
    }

    private SeekBar slider(int id, int progress) {
        SeekBar view = findViewById(id);
        view.setProgress(progress);
        view.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar bar, int value, boolean user) { redraw(); }
            public void onStartTrackingTouch(SeekBar bar) {}
            public void onStopTrackingTouch(SeekBar bar) {}
        });
        return view;
    }

    private void redraw() {
        if (opacity == null) return;
        int index = image.getSelectedItemPosition();
        if (index != current) {
            source = IconWidget.load(this, index);
            current = index;
        }
        preview.setImageBitmap(IconWidget.draw(source, index == 0, 240, 240,
                size.getProgress() + 40, color.getSelectedItemPosition(), opacity.getProgress()));
        ((TextView)findViewById(R.id.size_label)).setText("图案大小  " + (size.getProgress() + 40) + "%");
        ((TextView)findViewById(R.id.opacity_label)).setText("底色不透明度  " + opacity.getProgress() + "%");
    }
}
