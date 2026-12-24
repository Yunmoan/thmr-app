package cn.yunmoan.thmr.thmr_app;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.*;
import android.os.Bundle;
import android.widget.RemoteViews;
import java.io.IOException;
import java.io.InputStream;

/** 每个桌面实例可以单独设置图案、大小和背景。 */
public final class IconWidget extends AppWidgetProvider {
    static final String[] NAMES = {"THMR", "灵梦", "魔理沙", "琪露诺", "天子", "早苗",
            "恋", "蕾米莉亚", "觉", "梅莉", "莲子", "幽香"};
    private static final String[] FILES = {"", "", "marisa_", "baka_", "tenshi_", "sanae_",
            "koishi_", "remilia_", "satori_", "hearn_", "renko_", "yuka_"};
    static final int[] COLORS = {0xfffbf2f4, 0xffffffff, 0xff29212b};

    static SharedPreferences settings(Context context, int id) {
        return context.getSharedPreferences("home_icon_" + id, Context.MODE_PRIVATE);
    }

    static Bitmap load(Context context, int index) {
        String path = index == 0 ? "icons/icon-512.png" : "brand/" + FILES[index] + "background_alt.webp";
        try (InputStream stream = context.getAssets().open("flutter_assets/assets/" + path)) {
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inSampleSize = index == 0 ? 1 : 2;
            return BitmapFactory.decodeStream(stream, null, options);
        } catch (IOException e) {
            return BitmapFactory.decodeResource(context.getResources(), R.drawable.ic_launcher_foreground);
        }
    }

    static Bitmap draw(Bitmap source, boolean logo, int width, int height, int size, int color, int opacity) {
        Bitmap image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(image);
        float radius = Math.min(Math.min(width, height) * .28f, Math.max(width, height) * .16f);
        Path clip = new Path();
        clip.addRoundRect(0, 0, width, height, radius, radius, Path.Direction.CW);
        canvas.clipPath(clip);
        canvas.drawColor((COLORS[color] & 0xFFFFFF) | ((255 * opacity / 100) << 24));
        if (source == null) return image;
        float scale = size / 100f * Math.min((float) width / source.getWidth(),
                (float) height / source.getHeight());
        if (!logo) scale *= 1.45f;
        float w = source.getWidth() * scale, h = source.getHeight() * scale;
        float x = (width - w) / 2, y = (height - h) * (logo ? .5f : .15f);
        Paint paint = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
        if (logo && color == 2) paint.setColorFilter(new PorterDuffColorFilter(0xffffd8df, PorterDuff.Mode.SRC_IN));
        canvas.drawBitmap(source, null, new RectF(x, y, x + w, y + h), paint);
        return image;
    }

    static void render(Context context, AppWidgetManager manager, int id, Bundle options) {
        SharedPreferences prefs = settings(context, id);
        int index = prefs.getInt("image", 0);
        int width = Math.max(20, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 60));
        int height = Math.max(20, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 60));
        float scale = Math.min(context.getResources().getDisplayMetrics().density, 480f / Math.max(width, height));
        Bitmap icon = draw(load(context, index), index == 0, Math.max(1, Math.round(width * scale)),
                Math.max(1, Math.round(height * scale)), prefs.getInt("size", 78),
                prefs.getInt("color", 0), prefs.getInt("opacity", 100));
        RemoteViews view = new RemoteViews(context.getPackageName(), R.layout.icon_widget);
        view.setImageViewBitmap(R.id.icon, icon);
        view.setOnClickPendingIntent(R.id.icon, PlayerWidget.open(context, "listen"));
        manager.updateAppWidget(id, view);
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        for (int id : ids) render(context, manager, id, manager.getAppWidgetOptions(id));
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id, Bundle options) {
        render(context, manager, id, options);
    }

    @Override
    public void onDeleted(Context context, int[] ids) {
        for (int id : ids) settings(context, id).edit().clear().apply();
    }
}
