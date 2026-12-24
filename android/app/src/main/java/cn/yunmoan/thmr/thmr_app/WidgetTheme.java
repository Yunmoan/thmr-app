package cn.yunmoan.thmr.thmr_app;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.util.LruCache;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.io.InputStream;

/** 仅保存主题。播放器退出后，桌面仍能独立恢复纸面、立绘和按钮颜色。 */
final class WidgetTheme {
    final int paper, ink, muted, accent, onAccent;
    private final int[] wash;
    private final String art;
    private static String lastTheme;
    private static boolean lastDark;
    private static WidgetTheme current;
    private Bitmap character;
    // 同一套立绘在不同桌面尺寸下分别合成，切歌不重新解码。
    private final LruCache<Long, Bitmap> backgrounds = new LruCache<>(8);

    static void save(Context context, String theme) {
        if (theme == null || theme.equals(lastTheme)) return;
        context.getSharedPreferences("player_widget", Context.MODE_PRIVATE)
                .edit().putString("theme", theme).apply();
        lastTheme = theme;
        current = null;
    }

    static WidgetTheme get(Context context) {
        if (lastTheme == null) {
            lastTheme = context.getSharedPreferences("player_widget", Context.MODE_PRIVATE)
                    .getString("theme", "{}");
        }
        boolean night = (context.getResources().getConfiguration().uiMode
                & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        if (current == null || night != lastDark) {
            JSONObject theme;
            try {
                theme = new JSONObject(lastTheme);
            } catch (JSONException ignored) {
                theme = new JSONObject();
            }
            lastDark = night;
            current = new WidgetTheme(theme, night);
        }
        return current;
    }

    WidgetTheme(JSONObject theme, boolean night) {
        boolean dark = switch (theme.optString("mode")) {
            case "light" -> false;
            case "dark" -> true;
            default -> night;
        };
        JSONObject colors = theme.optJSONObject(dark ? "dark" : "light");
        if (colors == null) colors = new JSONObject();
        art = theme.optString("art", "assets/brand/background_alt.webp");
        paper = colors.optInt("paper", dark ? 0xff160d10 : 0xfffbf2f4);
        ink = colors.optInt("ink", dark ? 0xfff8edf0 : 0xff24161a);
        muted = colors.optInt("muted", dark ? 0xffd7c1c8 : 0xff6f5960);
        accent = colors.optInt("accent", 0xffc65a69);
        onAccent = colors.optInt("onAccent", 0xfffff8fa);
        JSONArray stops = colors.optJSONArray("wash");
        wash = dark ? new int[]{0xd8211317, 0xa8160d10, 0xb412090c}
                    : new int[]{0xd0fbf2f4, 0x92f2e2e7, 0x9cead8de};
        if (stops != null) {
            for (int i = 0; i < wash.length; i++) wash[i] = stops.optInt(i, wash[i]);
        }
    }

    private Bitmap character(Context context) {
        if (character != null) return character;
        try (InputStream stream = context.getAssets().open("flutter_assets/" + art)) {
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inSampleSize = 2;
            character = BitmapFactory.decodeStream(stream, null, options);
        } catch (IOException ignored) {
            // 旧版本主题资源已被替换时，保留可读的纸面背景。
        }
        return character;
    }

    Bitmap background(Context context, int width, int height, WidgetLayout layout) {
        long key = ((long) width << 40) | ((long) height << 16) | layout.cover;
        Bitmap cached = backgrounds.get(key);
        if (cached != null) return cached;
        // 背景色由视图铺满。立绘单独按比例绘制，给上报高度偏小的桌面保留下方画面。
        int artArea = layout.tall ? height - layout.side - layout.cover : height;
        float scale = Math.min(2f, 600f / Math.max(width, artArea * 1.4f));
        int w = Math.max(1, Math.round(width * scale));
        int h = Math.max(1, Math.round(artArea * 1.4f * scale));
        Bitmap bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        Bitmap image = character(context);
        if (image != null) {
            Paint paint = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
            float ratio = (float) image.getWidth() / image.getHeight();
            float artWidth = Math.min(w * (layout.strip ? .54f : .93f),
                    artArea * scale * (layout.strip ? 1.45f : 1.38f) * ratio);
            float right = w;
            if (layout.strip) right -= Math.min(w * .09f, height * scale * .55f);
            else if (layout.wide) right += artWidth * .17f;
            else right += artWidth * .24f;
            canvas.drawBitmap(image, null, new RectF(right - artWidth, 0, right, artWidth / ratio), paint);
            // 渐变只覆盖立绘，避免实际卡片较高时产生色块边界。
            paint.setXfermode(new android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.SRC_ATOP));
            paint.setShader(new LinearGradient(0, 0, 0, h, wash, new float[]{0, .54f, 1}, Shader.TileMode.CLAMP));
            paint.setAlpha(205);
            canvas.drawRect(0, 0, w, h, paint);
            paint.setShader(new LinearGradient(0, 0, w * .94f, 0, paper, paper & 0x00ffffff, Shader.TileMode.CLAMP));
            paint.setAlpha(255);
            canvas.drawRect(0, 0, w, h, paint);
        }
        backgrounds.put(key, bitmap);
        return bitmap;
    }

    Bitmap button(Context context, int resource, boolean disc) {
        int side = disc ? 128 : 80;
        Bitmap image = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(image);
        if (disc) {
            Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
            paint.setColor(accent);
            canvas.drawCircle(side / 2f, side / 2f, side / 2f, paint);
        }
        Drawable symbol = context.getDrawable(resource).mutate();
        symbol.setTint(disc ? onAccent : accent);
        int inset = disc ? 24 : 3;
        symbol.setBounds(inset, inset, side - inset, side - inset);
        symbol.draw(canvas);
        return image;
    }
}
