package cn.yunmoan.thmr.thmr_app;

import android.graphics.Bitmap;
import java.util.Collections;
import java.util.Map;
import java.util.Objects;

/** 桌面在两层之间切换，文字和异步返回的封面各自推进一次。 */
final class WidgetContent {
    Map<String, Object> state = Collections.emptyMap();
    Bitmap cover;
    boolean alternateTitle, alternateCover;
    boolean slide, fade;
    private String coverKey;

    void publish(Map<String, Object> next) {
        slide = !state.isEmpty() && (!Objects.equals(state.get("title"), next.get("title"))
                || !Objects.equals(state.get("artist"), next.get("artist"))
                || !Objects.equals(state.get("key"), next.get("key")));
        if (slide) alternateTitle = !alternateTitle;
        state = next;
        // 有封面时保留旧图直至解码完成，无封面时立即回到应用图标。
        if (!Boolean.TRUE.equals(next.get("hasCover"))) setCover(null);
    }

    boolean needsCover() {
        return Boolean.TRUE.equals(state.get("hasCover")) && !Objects.equals(coverKey, state.get("key"));
    }

    void setCover(Bitmap next) {
        coverKey = next == null ? null : (String) state.get("key");
        fade = cover != next;
        if (fade) alternateCover = !alternateCover;
        cover = next;
    }

    void finishUpdate() {
        slide = fade = false;
    }
}
