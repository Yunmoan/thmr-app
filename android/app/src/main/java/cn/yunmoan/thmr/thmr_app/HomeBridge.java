package cn.yunmoan.thmr.thmr_app;

import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import java.util.Collections;
import java.util.Map;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;

/** 跟随音频引擎而非页面存活，后台播放时也能更新桌面。 */
public final class HomeBridge implements FlutterPlugin {
    private static HomeBridge active;
    private MethodChannel channel;
    private boolean ready;
    private String pending;
    private Map<String, Object> state = Collections.emptyMap();
    private Bitmap cover;

    static void attach(FlutterEngine engine, Intent intent) {
        boolean first = !engine.getPlugins().has(HomeBridge.class);
        if (first) engine.getPlugins().add(new HomeBridge());
        accept(intent);
        // 音频服务可能在 Activity 之前就启动了 Dart。
        if (first && active != null) active.channel.invokeMethod("attached", null);
    }

    static void accept(Intent intent) {
        String command = HomeShortcutActivity.command(intent);
        if (command == null || active == null) return;
        // 恢复最近任务时不要重复播放。
        intent.setAction(Intent.ACTION_MAIN);
        if ((intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return;
        if (active.ready) active.channel.invokeMethod("open", command);
        else active.pending = command;
    }

    static boolean send(String method, Object data) {
        if (active == null || !active.ready) return false;
        active.channel.invokeMethod(method, data);
        return true;
    }

    static Map<String, Object> snapshot() {
        return active == null ? Collections.emptyMap() : active.state;
    }

    static Bitmap artwork() {
        return active == null ? null : active.cover;
    }

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        Context context = binding.getApplicationContext();
        active = this;
        channel = new MethodChannel(binding.getBinaryMessenger(), "thmr/home");
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "ready" -> {
                    ready = true;
                    result.success(pending == null ? "" : pending);
                    pending = null;
                }
                case "publish" -> {
                    Map<String, Object> next = call.arguments();
                    if (!java.util.Objects.equals(state.get("key"), next.get("key"))) cover = null;
                    WidgetTheme.save(context, call.argument("theme"));
                    state = next;
                    boolean visible = PlayerWidget.refresh(context);
                    result.success(visible && cover == null);
                }
                case "cover" -> {
                    byte[] bytes = call.argument("bytes");
                    if (bytes != null && bytes.length <= 256 * 1024
                            && state.get("key").equals(call.argument("key"))) {
                        cover = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
                        PlayerWidget.refresh(context);
                    }
                    result.success(null);
                }
                default -> result.notImplemented();
            }
        });
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        if (active == this) {
            active = null;
            PlayerWidget.refresh(binding.getApplicationContext());
        }
    }
}
