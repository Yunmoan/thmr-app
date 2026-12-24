package cn.yunmoan.thmr.thmr_app;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.os.Bundle;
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
        int width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 150);
        int height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 150);
        if (context.getResources().getConfiguration().orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE) {
            width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, width);
            height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height);
        }
        manager.updateAppWidget(id, createView(context, width, height, HomeBridge.snapshot(), HomeBridge.artwork()));
    }

    static RemoteViews createView(Context context, int width, int height, Map<String, Object> state, Bitmap cover) {
        boolean mini = height < 128;
        boolean wide = !mini && width >= 250;
        RemoteViews view = new RemoteViews(context.getPackageName(),
                mini ? R.layout.player_mini : wide ? R.layout.player_wide : R.layout.player_square);
        String phase = text(state, "phase", "idle");
        String label = switch (phase) {
            case "online" -> "● 直播";
            case "connecting" -> "连接中";
            case "buffering" -> "缓冲中";
            case "reconnecting" -> "重连中";
            default -> Boolean.TRUE.equals(state.get("paused")) ? "已暂停" : "待收听";
        };
        String station = text(state, "station", "THMR");
        view.setTextViewText(R.id.status, label);
        view.setTextViewText(R.id.title, text(state, "title", "东方音乐电台"));
        if (!mini) view.setTextViewText(R.id.station, station);
        if (!mini) {
            view.setTextViewText(R.id.artist, text(state, "artist", "点击收听直播"));
            boolean liked = Boolean.TRUE.equals(state.get("liked"));
            boolean signedIn = Boolean.TRUE.equals(state.get("signedIn"));
            view.setImageViewResource(R.id.favorite, liked ? R.drawable.home_like : R.drawable.home_unlike);
            view.setContentDescription(R.id.favorite, !signedIn ? "我的收藏" : liked ? "取消收藏" : "收藏");
            view.setOnClickPendingIntent(R.id.favorite, signedIn && !text(state, "title", "").isEmpty()
                    ? command(context, "favorite", text(state, "key", "")) : open(context, "collections"));
        } else {
            view.setViewVisibility(R.id.artwork, width < 175 ? View.GONE : View.VISIBLE);
        }
        if (cover != null) view.setImageViewBitmap(R.id.artwork, cover);
        else view.setImageViewResource(R.id.artwork, R.mipmap.ic_launcher);
        boolean pause = !"idle".equals(phase) && !"reconnecting".equals(phase);
        view.setImageViewResource(R.id.toggle, pause ? R.drawable.home_pause : R.drawable.home_play);
        view.setContentDescription(R.id.toggle, pause ? "暂停" : "立即收听");
        view.setOnClickPendingIntent(R.id.card, open(context, "listen"));
        view.setOnClickPendingIntent(R.id.toggle, state.isEmpty() ? open(context, "play")
                : command(context, pause ? "pause" : "play", ""));
        return view;
    }
}
