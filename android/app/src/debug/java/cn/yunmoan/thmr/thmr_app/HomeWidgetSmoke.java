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
import android.widget.TextView;
import android.widget.ViewFlipper;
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
            if (providers.stream().noneMatch(info ->
                    new ComponentName(context, PlayerWidget.class).equals(info.provider))) {
                throw new IllegalStateException("播放组件未注册");
            }
            Bitmap sheet = Bitmap.createBitmap(1080, 2382, Bitmap.Config.ARGB_8888);
            runOnMainSync(() -> {
                drawSheet(context, sheet);
                if (android.os.Build.VERSION.SDK_INT >= 26 && android.animation.ValueAnimator.areAnimatorsEnabled()) {
                    checkMotion(context);
                }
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

    private static void checkMotion(Context context) {
        for (int[] size : new int[][]{{100, 54}, {112, 62}, {128, 70}, {272, 70},
                {128, 120}, {128, 156}, {128, 242}, {272, 156}}) {
            int w = size[0], h = size[1];
            WidgetContent content = new WidgetContent();
            Map<String, Object> state = new HashMap<>();
            state.put("phase", "online");
            state.put("title", "第一首");
            state.put("artist", "歌手");
            state.put("key", "one");
            state.put("listeners", 123);
            state.put("hasCover", true);
            content.publish(state);
            Bitmap first = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888);
            content.setCover(first);
            content.finishUpdate();
            View card = PlayerWidget.createView(context, w, h, content).apply(context, new FrameLayout(context));
            float density = context.getResources().getDisplayMetrics().density;
            int width = Math.round(w * density), height = Math.round(h * density);
            int exactWidth = View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY);
            int exactHeight = View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY);
            card.measure(exactWidth, exactHeight);
            card.layout(0, 0, width, height);
            View info = card.findViewById(R.id.info);
            View heading = card.findViewById(R.id.title_switch);
            int before = info.getTop() + heading.getTop();
            ViewFlipper lines = card.findViewById(R.id.subtitle_switch);
            lines.showNext();
            card.measure(exactWidth, exactHeight);
            card.layout(0, 0, width, height);
            TextView count = (TextView) lines.getCurrentView();
            if (before != info.getTop() + heading.getTop() || count.getLayout().getEllipsisCount(0) > 0) {
                throw new IllegalStateException("轮播时标题跳动或人数截断 " + w + "×" + h);
            }
            if (!"123 人在听".contentEquals(count.getText()) || count.getAnimation() == null
                    || !lines.isAutoStart() || lines.getFlipInterval() != 4000) {
                throw new IllegalStateException("人数轮播异常");
            }
            Map<String, Object> update = new HashMap<>(state);
            update.put("listeners", 0);
            content.publish(update);
            PlayerWidget.createView(context, w, h, content).reapply(context, card);
            if (content.slide || content.fade || content.needsCover()) throw new IllegalStateException("人数触发切歌");
            if (android.os.Build.VERSION.SDK_INT >= 31 && (lines != card.findViewById(R.id.subtitle_switch)
                    || !"0 人在听".contentEquals(count.getText()) || lines.getCurrentView() != count)) {
                throw new IllegalStateException("人数更新打断轮播");
            }
            Map<String, Object> next = new HashMap<>(update);
            next.put("title", "第二首");
            next.put("key", "two");
            content.publish(next);
            PlayerWidget.createView(context, w, h, content).reapply(context, card);
            ViewFlipper title = card.findViewById(R.id.title_switch);
            if (!content.needsCover() || content.cover != first || !content.slide
                    || !"第二首".contentEquals(((TextView) title.getCurrentView()).getText())
                    || title.getCurrentView().getAnimation() == null) {
                throw new IllegalStateException("切歌文字或等待封面异常");
            }
            content.finishUpdate();
            content.setCover(Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888));
            PlayerWidget.createView(context, w, h, content).reapply(context, card);
            ViewFlipper art = card.findViewById(R.id.artwork);
            if (!content.fade || content.needsCover() || art.getChildAt(0).getAnimation() == null
                    || art.getChildAt(1).getAnimation() == null) {
                throw new IllegalStateException("封面未交叉渐变");
            }
            content.setCover(null);
            if (content.cover != null) throw new IllegalStateException("封面失败后仍然显示旧图");
        }
    }

    static void drawSheet(Context context, Bitmap sheet) {
        Canvas canvas = new Canvas(sheet);
        canvas.drawColor(0xffddd4d9);
        Map<String, Object> state = new HashMap<>();
        state.put("station", "东方综合频道");
        state.put("phase", "online");
        state.put("title", "枯山水");
        state.put("artist", "イワクラコマキ");
        state.put("listeners", 123);
        state.put("liked", true);
        Bitmap cover = android.graphics.BitmapFactory.decodeResource(
                context.getResources(), R.drawable.ic_launcher_foreground);
        draw(context, canvas, 36, 36, 336, 62, state, cover);
        draw(context, canvas, 36, 252, 150, 60, state, cover);
        draw(context, canvas, 36, 462, 150, 150, state, cover);
        // 模拟桌面上报的窄卡宽度小于实际可用宽度。
        draw(context, canvas, 594, 252, 150, 220, state, cover, 128, 242);
        draw(context, canvas, 36, 942, 336, 148, state, cover);
        state.put("title", "少女綺想曲 ～ Dream Battle");
        draw(context, canvas, 36, 1416, 150, 310, state, cover);
        draw(context, canvas, 519, 1416, 175, 150, state, cover);
        draw(context, canvas, 519, 1896, 100, 54, state, cover);
        draw(context, canvas, 519, 2088, 100, 62, new HashMap<>(), null);
    }

    private static void draw(Context context, Canvas canvas, int x, int y, int width, int height,
                      Map<String, Object> state, Bitmap cover) {
        draw(context, canvas, x, y, width, height, state, cover, width, height);
    }

    private static void draw(Context context, Canvas canvas, int x, int y, int width, int height,
                      Map<String, Object> state, Bitmap cover, int reportedWidth, int reportedHeight) {
        RemoteViews views = PlayerWidget.createView(context, reportedWidth, reportedHeight, state, cover);
        View card = views.apply(context, new FrameLayout(context));
        float density = context.getResources().getDisplayMetrics().density;
        int w = Math.round(width * density), h = Math.round(height * density);
        card.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY));
        card.layout(0, 0, w, h);
        View image = card.findViewById(R.id.artwork);
        View play = card.findViewById(R.id.toggle);
        if (image.getWidth() != image.getHeight() || image.getWidth() <= 0 ||
                play.getWidth() <= 0 || card.findViewById(R.id.title).getWidth() <= 0) {
            throw new IllegalStateException("组件布局异常 " + width + "×" + height);
        }
        android.widget.ImageView wallpaper = card.findViewById(R.id.wallpaper);
        float[] matrix = new float[9];
        wallpaper.getImageMatrix().getValues(matrix);
        if (Math.abs(matrix[0] - matrix[4]) > .001f || matrix[5] != 0) {
            throw new IllegalStateException("立绘未按原比例从顶部显示");
        }
        if (reportedWidth != width && android.os.Build.VERSION.SDK_INT >= 31) {
            android.graphics.Rect bounds = new android.graphics.Rect();
            image.getDrawingRect(bounds);
            ((android.view.ViewGroup) card).offsetDescendantRectToMyCoords(image, bounds);
            if (Math.abs(bounds.left + bounds.right - w) > 2) {
                throw new IllegalStateException("竖卡封面未居中 " + bounds + " / " + w);
            }
        }
        canvas.save();
        canvas.translate(x, y);
        canvas.scale(3f / density, 3f / density);
        // 软件画布不会应用启动器的外轮廓裁剪。
        android.graphics.Path outline = new android.graphics.Path();
        float radius = density * 22;
        outline.addRoundRect(0, 0, w, h, radius, radius, android.graphics.Path.Direction.CW);
        canvas.clipPath(outline);
        card.draw(canvas);
        canvas.restore();
    }
}
