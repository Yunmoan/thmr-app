import 'package:flutter/material.dart';

import '../../core/theme/thmr_theme.dart';
import 'thmr_panel.dart';

/// 评分和曲目操作分别成组，窄屏按可用空间自然换行。
class TrackActionRow extends StatelessWidget {
  const TrackActionRow(
      {super.key, required this.buttons, this.ratings, this.compact = false});
  final List<Widget> buttons;
  final Widget? ratings;
  final bool compact;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (ratings != null) ratings!,
          Wrap(spacing: compact ? 0 : 6, runSpacing: 6, children: buttons),
        ],
      );
}

/// 播放器与骨架屏共用封面、曲目信息和控制行的布局。
class PlayerPanelLayout extends StatelessWidget {
  static const mobileControlHeight = 36.0;

  const PlayerPanelLayout({
    super.key,
    required this.cover,
    required this.header,
    required this.actions,
    required this.playback,
    required this.clock,
    required this.volume,
    this.sleepTimer,
    this.onCompactToggle,
    this.spectrum,
    this.error,
    this.vote,
    this.quality,
  });

  final Widget cover, header, actions, playback, clock, volume;
  final Widget? spectrum, error, vote, quality, sleepTimer;
  final VoidCallback? onCompactToggle;

  static double coverSize(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 980 ? 124 : 72;
  static double titleSize(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 980 ? 27 : 21;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).thmr;
    final coverWidth = coverSize(context);
    final compact = quality != null;
    final actionRow = Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(8, 0, 6, 6)
          : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: actions,
    );
    const divider = Divider(height: 1);
    return ThmrPanel(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(alignment: Alignment.centerLeft, children: [
            if (!compact && spectrum != null)
              Positioned.fill(
                  left: coverWidth + 16,
                  top: 12,
                  bottom: 12,
                  right: 10,
                  child: spectrum!),
            Padding(
              padding: compact
                  ? const EdgeInsets.fromLTRB(16, 18, 10, 8)
                  : const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Row(children: [
                SizedBox.square(dimension: coverWidth, child: cover),
                SizedBox(width: coverWidth > 100 ? 22 : 14),
                Expanded(child: header),
              ]),
            ),
          ]),
          if (compact) actionRow,
          divider,
          ColoredBox(
            color: tokens.accent.withValues(alpha: .045),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: LayoutBuilder(builder: (context, box) {
                if (compact) {
                  return Row(children: [
                    Expanded(
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: const ValueKey('mobile-play-control'),
                          borderRadius: BorderRadius.circular(24),
                          onTap: onCompactToggle,
                          child: Row(children: [
                            playback,
                            const SizedBox(width: 6),
                            Expanded(
                                child: SizedBox(
                                    height: mobileControlHeight,
                                    child: spectrum)),
                            const SizedBox(width: 12),
                            clock,
                          ]),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    if (sleepTimer != null) sleepTimer!,
                    SizedBox(width: 44, child: volume),
                  ]);
                }
                final transport = Row(children: [
                  Expanded(child: playback),
                  const SizedBox(width: 12),
                  clock,
                  if (sleepTimer != null) sleepTimer!,
                ]);
                if (box.maxWidth < 500) {
                  return Column(mainAxisSize: MainAxisSize.min, children: [
                    transport,
                    const SizedBox(height: 4),
                    volume,
                  ]);
                }
                return Row(children: [
                  SizedBox(
                      width: (box.maxWidth * .47).clamp(230, 360),
                      child: transport),
                  const Spacer(),
                  SizedBox(
                      width: (box.maxWidth * .39).clamp(188, 248),
                      child: volume),
                ]);
              }),
            ),
          ),
          if (error != null)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: error!),
          if (!compact) ...[divider, actionRow],
          if (vote != null) ...[
            divider,
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: vote!),
          ],
          if (quality != null) ...[
            divider,
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
                child: quality!),
          ],
        ],
      ),
    );
  }
}
