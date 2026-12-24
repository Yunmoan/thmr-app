package cn.yunmoan.thmr.thmr_app;

/** 检查不同桌面网格、字号与断点两侧的可用空间。 */
public final class WidgetLayoutTest {
    public static void main(String[] args) {
        int count = 0;
        for (float fontScale : new float[]{1, 1.3f, 1.6f, 2}) {
            for (int w = 100; w <= 480; w += 2) {
                for (int h = 40; h <= 380; h += 2) {
                    WidgetLayout layout = new WidgetLayout(w, h, fontScale);
                    int inside = w - layout.side - layout.end;
                    int available = h - 2 * layout.vertical;
                    int text = inside;
                    int controls = layout.button * (layout.showFavorite ? 2 : 1);
                    if (layout.strip) {
                        text -= layout.cover + layout.button + 2 * layout.gap;
                    } else if (layout.wide) {
                        text -= layout.cover + layout.gap;
                    } else {
                        available -= layout.cover;
                    }
                    if (layout.cover < 24 || layout.cover > Math.min(inside, h - 2 * layout.vertical)
                            || layout.button > available || text < 20
                            || (!layout.strip && (text < controls + 20 || available - layout.button < 22))
                            || (layout.strip && (text < 40 || layout.end <= layout.side))) {
                        throw new AssertionError("组件空间不足 " + w + "×" + h + " @" + fontScale
                                + " 封面" + layout.cover + " 文字" + text + " 控制" + controls);
                    }
                    count++;
                }
            }
        }
        WidgetLayout strip = new WidgetLayout(128, 70, 1);
        if (!strip.strip || strip.cover < 37 || strip.button < 37 || strip.titleSize < 13)
            throw new AssertionError("小横条控件过小");
        WidgetLayout originWide = new WidgetLayout(272, 156, 1);
        if (!originWide.wide || originWide.cover < 128) throw new AssertionError("宽卡封面边距过大");
        WidgetLayout wide = new WidgetLayout(336, 148, 1);
        if (!wide.wide || wide.cover < 118) throw new AssertionError("宽卡封面没有利用纵向空间");
        for (int height : new int[]{150, 220, 310}) {
            WidgetLayout narrow = new WidgetLayout(150, height, 1);
            if (narrow.strip || narrow.wide) throw new AssertionError("窄卡布局错误");
        }
        WidgetLayout tall = new WidgetLayout(150, 310, 1);
        if (!tall.tall || tall.cover != 150 - tall.side - tall.end) throw new AssertionError("高卡封面没有对齐");
        WidgetLayout medium = new WidgetLayout(150, 220, 1);
        if (medium.cover + medium.side > 90) throw new AssertionError("窄卡封面遮住右侧立绘");
        System.out.println("已验证 " + count + " 种布局");
    }
}
