package cn.yunmoan.thmr.thmr_app;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Paint;
import android.os.Build;
import android.os.Bundle;
import android.util.SizeF;
import android.util.TypedValue;
import android.view.View;
import android.widget.RemoteViews;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class PlayerWidget extends AppWidgetProvider {
    private static final int FLAGS = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;

    static boolean requestPin(Context context) {
        if (Build.VERSION.SDK_INT < 26) return false;
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        try {
            // 返回值只表示桌面接收了请求，是否添加由用户在系统弹窗中决定。
            return manager != null && manager.isRequestPinAppWidgetSupported()
                    && manager.requestPinAppWidget(new ComponentName(context, PlayerWidget.class), null, null);
        } catch (IllegalStateException | SecurityException unavailable) {
            return false;
        }
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        for (int id : ids) render(context, manager, id, manager.getAppWidgetOptions(id));
        WidgetContent content = HomeBridge.content();
        if (content.needsCover() || content.state.isEmpty()) HomeBridge.send("refresh", null);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id, Bundle options) {
        render(context, manager, id, options);
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        String action = intent.getAction();
        if ("play".equals(action) || "pause".equals(action) || "favorite".equals(action)) {
            // 若桌面还留着已退出的播放器状态，先复位为可冷启动的收听按钮。
            if (!HomeBridge.send(action, intent.getStringExtra("key"))) refresh(context);
            return;
        }
        super.onReceive(context, intent);
    }

    static boolean refresh(Context context) {
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        int[] ids = manager.getAppWidgetIds(new ComponentName(context, PlayerWidget.class));
        for (int id : ids) render(context, manager, id, manager.getAppWidgetOptions(id));
        HomeBridge.content().finishUpdate();
        return ids.length > 0;
    }

    static PendingIntent open(Context context, String page) {
        return PendingIntent.getActivity(context, 0, HomeShortcutActivity.open(context, page), FLAGS);
    }

    private static PendingIntent command(Context context, String action, String key) {
        Intent intent = new Intent(context, PlayerWidget.class).setAction(action).putExtra("key", key);
        return PendingIntent.getBroadcast(context, key.hashCode(), intent, FLAGS);
    }

    private static String text(Map<String, Object> state, String field, String fallback) {
        Object value = state.get(field);
        return value instanceof String s && !s.isEmpty() ? s : fallback;
    }

    static void render(Context context, AppWidgetManager manager, int id, Bundle options) {
        WidgetContent content = HomeBridge.content();
        if (Build.VERSION.SDK_INT >= 31) {
            List<SizeF> sizes = options.getParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES);
            // 多个方向使用各自真实的宽高，不把不同方向的最小宽和最大高拼起来。
            if (sizes != null && !sizes.isEmpty() && sizes.size() <= 4) {
                Map<SizeF, RemoteViews> layouts = new LinkedHashMap<>();
                for (SizeF size : sizes) {
                    if (size.getWidth() <= 0 || size.getHeight() <= 0) continue;
                    layouts.put(size, createView(context, Math.round(size.getWidth()),
                            Math.round(size.getHeight()), content));
                }
                if (!layouts.isEmpty()) {
                    manager.updateAppWidget(id, new RemoteViews(layouts));
                    return;
                }
            }
        }
        boolean landscape = context.getResources().getConfiguration().orientation
                == android.content.res.Configuration.ORIENTATION_LANDSCAPE;
        int width = options.getInt(landscape ? AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH
                : AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 150);
        int height = options.getInt(landscape ? AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
                : AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 150);
        manager.updateAppWidget(id, createView(context, width, height, content));
    }

    private static void square(RemoteViews view, int id, int side) {
        // 老系统保留 XML 中的固定方形尺寸。
        if (Build.VERSION.SDK_INT >= 31) {
            view.setViewLayoutWidth(id, side, TypedValue.COMPLEX_UNIT_DIP);
            view.setViewLayoutHeight(id, side, TypedValue.COMPLEX_UNIT_DIP);
        }
    }

    private static int switchLayer(RemoteViews view, int flipper, int first, int second,
                                   boolean alternate, boolean animate) {
        int active = alternate ? second : first;
        if (animate) {
            view.setInt(flipper, "setDisplayedChild", alternate ? 1 : 0);
        } else {
            // 重复设置同一页也会重播入场动画。普通状态刷新只恢复可见层。
            view.setViewVisibility(active, View.VISIBLE);
            view.setViewVisibility(alternate ? first : second, View.GONE);
        }
        return active;
    }

    private static void subtitle(Context context, RemoteViews view, WidgetLayout layout, int width,
                                 WidgetContent content, String primary, boolean rotate, int color) {
        int slot = layout.showArtist ? R.id.artist_rotation : R.id.status_rotation;
        int original = layout.showArtist ? R.id.artist : R.id.status;
        view.setViewVisibility(original, rotate ? View.GONE : View.VISIBLE);
        view.removeAllViews(slot);
        if (!rotate) return;

        RemoteViews lines = new RemoteViews(context.getPackageName(), R.layout.player_subtitle);
        String listeners = content.state.get("listeners") + " 人在听";
        lines.setTextViewText(R.id.subtitle, primary);
        lines.setTextViewText(R.id.listeners, listeners);
        lines.setTextColor(R.id.subtitle, color);
        lines.setTextColor(R.id.listeners, color);
        int size = layout.showArtist ? (layout.wide ? 13 : 12) : 11;
        lines.setTextViewTextSize(R.id.subtitle, TypedValue.COMPLEX_UNIT_SP, size);
        // 两页预先定好字号，避免启动器第一次展示人数时重新测量，带动标题跳动。
        float listenerSize = size;
        if (!layout.showArtist) {
            int available = width - layout.side - layout.end;
            if (layout.strip) available -= layout.cover + layout.button + 2 * layout.gap;
            else {
                if (layout.wide) available -= layout.cover + layout.gap;
                available -= layout.button * (layout.showFavorite ? 2 : 1);
            }
            var metrics = context.getResources().getDisplayMetrics();
            Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
            paint.setTextSize(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, size, metrics));
            // 启动器会分别对边距、封面和按钮取整，留出少量余量避免末字被省略。
            listenerSize = Math.max(8, Math.min(size, size * (available - 2) * metrics.density / paint.measureText(listeners)));
        }
        lines.setTextViewTextSize(R.id.listeners, TypedValue.COMPLEX_UNIT_SP, listenerSize);
        if (content.slide) lines.setInt(R.id.subtitle_switch, "setDisplayedChild", 0);
        // 复用启动器中的计时器，人数更新和封面到达不打断当前轮播。
        if (Build.VERSION.SDK_INT >= 31) view.addStableView(slot, lines, 0);
        else view.addView(slot, lines);
    }

    static RemoteViews createView(Context context, int width, int height, Map<String, Object> state, Bitmap cover) {
        WidgetContent content = new WidgetContent();
        content.state = state;
        content.cover = cover;
        return createView(context, width, height, content);
    }

    static RemoteViews createView(Context context, int width, int height, WidgetContent content) {
        Map<String, Object> state = content.state;
        width = Math.max(100, width);
        height = Math.max(40, height);
        WidgetLayout layout = new WidgetLayout(width, height, context.getResources().getConfiguration().fontScale);
        WidgetTheme theme = WidgetTheme.get(context);
        RemoteViews view = new RemoteViews(context.getPackageName(),
                layout.strip ? R.layout.player_mini : layout.wide ? R.layout.player_wide : R.layout.player_square);
        float density = context.getResources().getDisplayMetrics().density;
        int vertical = Math.round(layout.vertical * density);
        view.setViewPadding(R.id.content, Math.round(layout.side * density), vertical,
                Math.round(layout.end * density), vertical);
        int gap = Math.round(layout.gap * density);
        view.setViewPadding(R.id.info, layout.strip || layout.wide ? gap : 0, 0, layout.strip ? gap : 0, 0);
        square(view, R.id.artwork, layout.cover);
        square(view, R.id.toggle, layout.button);
        // 桌面给出的宽高比可能和实际容器不一致。给立绘留出纵向空间，
        // 让 fitStart 按真实宽度等比显示，由外层卡片裁去底部。
        view.setInt(R.id.wallpaper, "setBackgroundColor", theme.paper);
        if (Build.VERSION.SDK_INT >= 31) {
            view.setViewLayoutHeight(R.id.wallpaper, height * (layout.strip ? 3 : 2), TypedValue.COMPLEX_UNIT_DIP);
            if (!layout.wide && !layout.strip) {
                // MATCH_PARENT 是布局常量，按 dp 转换会改变它的值。
                view.setViewLayoutWidth(R.id.cover_frame, layout.tall
                                ? android.view.ViewGroup.LayoutParams.MATCH_PARENT : layout.cover,
                        layout.tall ? TypedValue.COMPLEX_UNIT_PX : TypedValue.COMPLEX_UNIT_DIP);
            }
        }
        int inset = layout.tall ? Math.round((layout.vertical + layout.cover) * density) : 0;
        view.setViewPadding(R.id.wallpaper, 0, inset, 0, 0);
        view.setImageViewBitmap(R.id.wallpaper, theme.background(context, width, height, layout));
        boolean motion = Build.VERSION.SDK_INT < 26 || android.animation.ValueAnimator.areAnimatorsEnabled();
        int title = switchLayer(view, R.id.title_switch, R.id.title, R.id.title_alt,
                content.alternateTitle, motion && content.slide);
        view.setTextColor(title, theme.ink);
        view.setTextColor(R.id.status, theme.muted);
        view.setTextViewTextSize(title, TypedValue.COMPLEX_UNIT_SP, layout.titleSize);
        if (Build.VERSION.SDK_INT >= 31) view.setInt(title, "setMaxLines", layout.titleLines);
        String phase = text(state, "phase", "idle");
        boolean shortLabel = width < 130 || (layout.strip && width < 170)
                || (layout.wide && width - layout.side - layout.end - layout.cover - layout.gap - 2 * layout.button < 40);
        String label = switch (phase) {
            case "online" -> shortLabel ? "直播" : "● 直播";
            case "connecting" -> shortLabel ? "连接" : "连接中";
            case "buffering" -> shortLabel ? "缓冲" : "缓冲中";
            case "reconnecting" -> shortLabel ? "重连" : "重连中";
            default -> Boolean.TRUE.equals(state.get("paused"))
                    ? (shortLabel ? "暂停" : "已暂停") : (shortLabel ? "待机" : "待收听");
        };
        String artist = text(state, "artist", "");
        String status = layout.strip && width >= 212 && !artist.isEmpty() ? label + " · " + artist : label;
        view.setTextViewText(R.id.status, status);
        view.setTextViewText(title, text(state, "title", width < 145 ? "THMR" : "东方音乐电台"));
        boolean showStatus = true;
        if (layout.strip) {
            float fontScale = context.getResources().getConfiguration().fontScale;
            showStatus = height >= (layout.titleSize + 11) * 1.35f * fontScale + 4;
            view.setViewVisibility(R.id.status_row, showStatus ? View.VISIBLE : View.GONE);
        }

        String byline = artist.isEmpty() ? "点击收听直播" : artist;
        if (!layout.strip) {
            view.setTextViewText(R.id.artist, byline);
            view.setViewVisibility(R.id.artist_row, layout.showArtist ? View.VISIBLE : View.GONE);
            view.setTextColor(R.id.artist, theme.muted);
            boolean liked = Boolean.TRUE.equals(state.get("liked"));
            boolean signedIn = Boolean.TRUE.equals(state.get("signedIn"));
            view.setViewVisibility(R.id.favorite, layout.showFavorite ? View.VISIBLE : View.GONE);
            square(view, R.id.favorite, layout.button);
            view.setImageViewBitmap(R.id.favorite, theme.button(context,
                    liked ? R.drawable.home_like : R.drawable.home_unlike, false));
            view.setContentDescription(R.id.favorite, !signedIn ? "我的收藏" : liked ? "取消收藏" : "收藏");
            view.setOnClickPendingIntent(R.id.favorite, signedIn && !text(state, "title", "").isEmpty()
                    ? command(context, "favorite", text(state, "key", "")) : open(context, "collections"));
        }
        // 桌面调整高度时可能复用同一布局，清理已移到另一行的轮播。
        if (layout.showArtist) {
            view.removeAllViews(R.id.status_rotation);
            view.setViewVisibility(R.id.status, View.VISIBLE);
        } else if (!layout.strip) {
            view.removeAllViews(R.id.artist_rotation);
        }
        boolean rotate = motion && showStatus && state.get("listeners") instanceof Number count && count.intValue() >= 0;
        subtitle(context, view, layout, width, content, layout.showArtist ? byline : status, rotate, theme.muted);
        int image = switchLayer(view, R.id.artwork, R.id.cover_a, R.id.cover_b,
                content.alternateCover, motion && content.fade);
        if (content.cover != null) view.setImageViewBitmap(image, content.cover);
        else view.setImageViewResource(image, R.mipmap.ic_launcher);
        boolean pause = !"idle".equals(phase) && !"reconnecting".equals(phase);
        view.setImageViewBitmap(R.id.toggle, theme.button(context,
                pause ? R.drawable.home_pause : R.drawable.home_play, true));
        view.setContentDescription(R.id.toggle, pause ? "暂停" : "立即收听");
        view.setOnClickPendingIntent(R.id.card, open(context, "listen"));
        view.setOnClickPendingIntent(R.id.toggle, state.isEmpty() ? open(context, "play")
                : command(context, pause ? "pause" : "play", ""));
        return view;
    }
}
