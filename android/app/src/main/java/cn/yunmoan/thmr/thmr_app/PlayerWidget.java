package cn.yunmoan.thmr.thmr_app;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.util.SizeF;
import android.util.TypedValue;
import java.util.LinkedHashMap;
import java.util.List;
import android.view.View;
import android.widget.RemoteViews;
import java.util.Map;

public final class PlayerWidget extends AppWidgetProvider {
    private static final int FLAGS = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        for (int id : ids) render(context, manager, id, manager.getAppWidgetOptions(id));
        if (HomeBridge.artwork() == null) HomeBridge.send("refresh", null);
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
        Map<String, Object> state = HomeBridge.snapshot();
        Bitmap cover = HomeBridge.artwork();
        if (Build.VERSION.SDK_INT >= 31) {
            List<SizeF> sizes = options.getParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES);
            // 多个方向使用各自真实的宽高，不把不同方向的最小宽和最大高拼起来。
            if (sizes != null && !sizes.isEmpty() && sizes.size() <= 4) {
                Map<SizeF, RemoteViews> layouts = new LinkedHashMap<>();
                for (SizeF size : sizes) {
                    if (size.getWidth() <= 0 || size.getHeight() <= 0) continue;
                    layouts.put(size, createView(context, Math.round(size.getWidth()),
                            Math.round(size.getHeight()), state, cover));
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
        manager.updateAppWidget(id, createView(context, width, height, state, cover));
    }

    private static void square(RemoteViews view, int id, int side) {
        // 老系统保留 XML 中的固定方形尺寸。
        if (Build.VERSION.SDK_INT >= 31) {
            view.setViewLayoutWidth(id, side, TypedValue.COMPLEX_UNIT_DIP);
            view.setViewLayoutHeight(id, side, TypedValue.COMPLEX_UNIT_DIP);
        }
    }

    static RemoteViews createView(Context context, int width, int height, Map<String, Object> state, Bitmap cover) {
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
        view.setTextColor(R.id.title, theme.ink);
        view.setTextColor(R.id.status, theme.muted);
        view.setTextViewTextSize(R.id.title, TypedValue.COMPLEX_UNIT_SP, layout.titleSize);
        if (Build.VERSION.SDK_INT >= 31) view.setInt(R.id.title, "setMaxLines", layout.titleLines);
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
        view.setTextViewText(R.id.status, layout.strip && width >= 212 && !artist.isEmpty()
                ? label + " · " + artist : label);
        view.setTextViewText(R.id.title, text(state, "title", width < 145 ? "THMR" : "东方音乐电台"));
        if (layout.strip) {
            float fontScale = context.getResources().getConfiguration().fontScale;
            boolean twoLines = height >= (layout.titleSize + 11) * 1.35f * fontScale + 4;
            view.setViewVisibility(R.id.status, twoLines ? View.VISIBLE : View.GONE);
        }

        if (!layout.strip) {
            view.setTextViewText(R.id.artist, artist.isEmpty() ? "点击收听直播" : artist);
            view.setViewVisibility(R.id.artist, layout.showArtist ? View.VISIBLE : View.GONE);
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
        if (cover != null) view.setImageViewBitmap(R.id.artwork, cover);
        else view.setImageViewResource(R.id.artwork, R.mipmap.ic_launcher);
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
