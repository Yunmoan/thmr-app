package cn.yunmoan.thmr.thmr_app;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

/** 只转交已知桌面操作，不把外部提供的参数带入播放器。 */
public final class HomeShortcutActivity extends Activity {
    static Intent open(Context context, String action) {
        return new Intent(context, MainActivity.class)
                .setAction("thmr.home." + action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP
                        | Intent.FLAG_ACTIVITY_CLEAR_TOP);
    }

    static String command(Intent intent) {
        String action = intent == null ? null : intent.getAction();
        if (action == null || !action.startsWith("thmr.home.")) return null;
        String name = action.substring("thmr.home.".length());
        return switch (name) {
            case "play", "listen", "library", "collections", "account" -> name;
            default -> null;
        };
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        String action = command(getIntent());
        if (action != null) startActivity(open(this, action));
        finish();
    }
}
