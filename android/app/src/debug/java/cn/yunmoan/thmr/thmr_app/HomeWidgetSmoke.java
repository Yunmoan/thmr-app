package cn.yunmoan.thmr.thmr_app;

import android.app.Activity;
import android.app.Instrumentation;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ShortcutManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.os.Bundle;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.RemoteViews;
import java.io.File;
import java.io.FileOutputStream;
import java.util.HashMap;
import java.util.Map;

/** 在设备上加载真实 RemoteViews，使用样例状态验收，不启动播放器也不修改桌面。 */
public final class HomeWidgetSmoke extends Instrumentation {
    @Override
    public void onCreate(Bundle args) {
        super.onCreate(args);
        start();
    }

    @Override
    public void onStart() {
        Bundle result = new Bundle();
        try {
            Context context = getTargetContext();
            if (android.os.Build.VERSION.SDK_INT >= 25) {
                var shortcuts = context.getSystemService(ShortcutManager.class).getManifestShortcuts();
                if (shortcuts.size() != 4) throw new IllegalStateException("桌面快捷方式数量异常");
                for (var item : shortcuts) {
                    ComponentName target = item.getIntent().getComponent();
                    if (!new ComponentName(context, HomeShortcutActivity.class).equals(target)) {
                        throw new IllegalStateException("快捷方式目标错误 " + target);
                    }
                }
            }
            var providers = AppWidgetManager.getInstance(context).getInstalledProviders();
            for (Class<?> type : new Class<?>[]{PlayerWidget.class, IconWidget.class}) {
                if (providers.stream().noneMatch(info -> new ComponentName(context, type).equals(info.provider))) {
                    throw new IllegalStateException("组件未注册 " + type.getName());
                }
            }
            Bitmap sheet = Bitmap.createBitmap(1080, 1230, Bitmap.Config.ARGB_8888);
            Canvas canvas = new Canvas(sheet);
            canvas.drawColor(0xffddd4d9);
            runOnMainSync(() -> {
                Map<String, Object> state = new HashMap<>();
                state.put("station", "东方音乐电台");
                state.put("phase", "online");
                state.put("title", "少女綺想曲 ～ Dream Battle");
                state.put("artist", "上海アリス幻樂団");
                state.put("liked", true);
                Bitmap cover = IconWidget.draw(IconWidget.load(context, 1), false, 224, 224, 100, 0, 100);
                draw(context, canvas, 40, 40, 156, 64, state, cover);
                draw(context, canvas, 560, 40, 150, 150, state, cover);
                draw(context, canvas, 40, 275, 156, 150, new HashMap<>(), null);
                draw(context, canvas, 40, 775, 330, 134, state, cover);
                canvas.drawBitmap(IconWidget.draw(IconWidget.load(context, 0), true, 258, 150, 78, 1, 100), 564, 552, null);
                canvas.drawBitmap(IconWidget.draw(IconWidget.load(context, 2), false, 150, 150, 100, 0, 100), 855, 552, null);
            });
            try (FileOutputStream file = new FileOutputStream(new File(context.getCacheDir(), "home-preview.png"))) {
                sheet.compress(Bitmap.CompressFormat.PNG, 100, file);
            }
            result.putString("status", "home-preview.png");
            finish(Activity.RESULT_OK, result);
        } catch (Exception error) {
            result.putString("error", error.toString());
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    private void draw(Context context, Canvas canvas, int x, int y, int width, int height,
                      Map<String, Object> state, Bitmap cover) {
        RemoteViews views = PlayerWidget.createView(context, width, height, state, cover);
        View card = views.apply(context, new FrameLayout(context));
        float density = context.getResources().getDisplayMetrics().density;
        int w = Math.round(width * density), h = Math.round(height * density);
        card.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY));
        card.layout(0, 0, w, h);
        canvas.save();
        canvas.translate(x, y);
        canvas.scale(3f / density, 3f / density);
        card.draw(canvas);
        canvas.restore();
    }
}
