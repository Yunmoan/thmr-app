package cn.yunmoan.thmr.thmr_app;

/** 用启动器实际给出的 dp 尺寸排版，格数仅用于桌面添加时的建议大小。 */
final class WidgetLayout {
    final boolean strip, wide, tall, station, showArtist, showFavorite;
    final int side, vertical, end, gap, cover, button, titleSize, titleLines;

    WidgetLayout(int width, int height, float fontScale) {
        float typeScale = Math.max(1, Math.min(2, fontScale));
        strip = height < 120 || (width >= 260 && height < 134 && width > height * 3);
        wide = !strip && width >= 216 && width >= height * 1.28f;
        tall = !strip && height >= width * 1.72f;
        boolean compact = width < 145;
        side = strip ? clamp(Math.round(width * .057f), 5, 14)
                : clamp(Math.round(Math.min(width, height) * .078f), 8, 20);
        end = side + (strip ? (width >= 210 ? 5 : 2) : 0);
        vertical = strip ? 0 : side;
        gap = width < 120 ? 3 : compact ? 5 : width >= 260 ? 14 : 8;
        int innerWidth = width - side - end, innerHeight = height - 2 * vertical;
        if (strip) {
            button = clamp(Math.min(height - 10, width / 4), 26, 44);
            cover = clamp(Math.min(height - 14, width / 4), 24, 60);
            titleSize = width < 120 ? 10 : compact ? 11 : width < 210 ? 13 : 15;
            titleLines = 1;
            station = showArtist = showFavorite = false;
        } else {
            button = clamp(Math.min((innerWidth - 40) / 2, height / 4), 32, 44);
            showFavorite = width >= 128;
            titleSize = compact ? 13 : wide || height >= 200 ? 17 : 14;
            int lines = Math.round((titleSize + 13) * 1.28f * typeScale) + 5;
            showArtist = innerHeight >= lines + button + (wide ? 0 : 32);
            station = wide && innerHeight >= lines + button + Math.round(22 * typeScale);
            int room = innerHeight - button - (showArtist ? lines : Math.round(titleSize * typeScale * 1.3f) + 6);
            // 宽卡让方形封面尽可能占满高度。窄卡给标题和操作行保留各自的空间。
            cover = wide ? Math.min(innerHeight, innerWidth - gap - 122)
                    : Math.max(24, Math.min(room - 4, tall ? innerWidth : Math.round(innerWidth * .58f)));
            titleLines = height >= 205 && (wide ? room > 60 : room - cover > 29 * typeScale) ? 2 : 1;
        }
    }

    private static int clamp(int value, int min, int max) {
        return Math.max(min, Math.min(max, value));
    }
}
