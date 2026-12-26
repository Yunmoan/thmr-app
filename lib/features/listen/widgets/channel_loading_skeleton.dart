import 'package:flutter/material.dart';

import '../../../shared/widgets/loading_skeleton.dart';
import '../../../shared/widgets/player_panel_layout.dart';
import '../../../shared/widgets/thmr_panel.dart';
import '../../track/track_review_panel.dart';
import 'bitrate_row.dart';
import 'queue_strip.dart' show queueStripHeight;

/// 骨架屏沿用加载完成后的播放器尺寸和布局断点。
class ChannelLoadingSkeleton extends StatelessWidget {
  const ChannelLoadingSkeleton(
      {super.key, required this.switching, this.wide, this.showVote = false});
  final bool switching;
  final bool? wide;
  final bool showVote;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget masked(Widget child) => ColorFiltered(
        colorFilter:
            ColorFilter.mode(Theme.of(context).disabledColor, BlendMode.srcIn),
        child: child);
    Widget quality() => masked(
        const CompactBitrates(labels: ['320k', '128k', '96k'], selected: 0));
    Widget action(String label) => masked(Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white)),
        child: Text(label,
            style: text.labelSmall?.copyWith(
                fontWeight: FontWeight.w600, color: Colors.transparent))));
    Widget player(bool wide) => PlayerPanelLayout(
          key: const ValueKey('skeleton-player'),
          cover: const SkeletonBlock(height: 96),
          header:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SkeletonText(style: text.labelSmall, fraction: .35),
            const SizedBox(height: 4),
            SkeletonText(
                style: text.titleLarge?.copyWith(
                    fontSize: PlayerPanelLayout.titleSize(context),
                    fontWeight: FontWeight.w800,
                    height: 1.25)),
            const SizedBox(height: 6),
            SkeletonText(style: text.bodySmall, fraction: .55),
          ]),
          clock: const SkeletonBlock(height: 14, width: 44),
          sleepTimer: const SizedBox.square(
              dimension: 44,
              child: Center(child: SkeletonBlock(height: 18, width: 18))),
          actions: TrackActionRow(
              compact: !wide,
              ratings: masked(TrackRatingButtons.placeholder()),
              buttons: !wide
                  ? List.generate(
                      4,
                      (_) => const SizedBox.square(
                          dimension: 44,
                          child: Center(
                              child: SkeletonBlock(height: 18, width: 18))))
                  : [
                      action('收藏'),
                      action('反馈'),
                      action('详情'),
                      action('复制信息'),
                    ]),
          playback: !wide
              ? masked(const SizedBox.square(
                  dimension: 48,
                  child: Center(
                      child: CircleAvatar(
                    radius: PlayerPanelLayout.mobileControlHeight / 2,
                  )),
                ))
              : Container(
                  alignment: Alignment.centerLeft,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color:
                        Theme.of(context).disabledColor.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(children: [
                    masked(const CircleAvatar(radius: 16)),
                    const SizedBox(width: 7),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 36),
                      child: Center(
                          child: masked(Text('播放', style: text.labelLarge))),
                    ),
                  ]),
                ),
          volume: wide
              ? masked(Row(children: [
                  const IconButton(
                      onPressed: null,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.volume_up_rounded, size: 18)),
                  const Expanded(
                      child: SizedBox(
                          height: 34,
                          child: Center(child: SkeletonBlock(height: 5)))),
                  Text('70%', style: text.labelSmall),
                ]))
              : const Center(child: SkeletonBlock(width: 18, height: 18)),
          vote: showVote
              ? Row(
                  key: const ValueKey('skeleton-vote'),
                  spacing: 9,
                  children: [
                    const SkeletonBlock(width: 21, height: 21),
                    Expanded(
                      child: Column(
                        children: [
                          SkeletonText(style: text.labelLarge),
                          SkeletonText(style: text.labelSmall),
                        ],
                      ),
                    ),
                    const SkeletonBlock(width: 72, height: 40),
                  ],
                )
              : null,
          quality: wide ? null : quality(),
        );
    Widget queueRow({bool compact = false}) => Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 0 : 10),
        child: Row(children: [
          const SkeletonBlock(width: 40, height: 40),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                SkeletonText(style: text.titleSmall),
                SkeletonText(style: text.labelSmall, fraction: .55),
              ])),
        ]));
    Widget history() =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionHeader(title: '过去与未来'),
          ThmrPanel(
              key: const ValueKey('skeleton-history'),
              padding: const EdgeInsets.all(12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonText(style: text.labelSmall, fraction: .25),
                    const SizedBox(height: 8),
                    queueRow(compact: true),
                    const SizedBox(height: 12),
                    const Divider(),
                    const SizedBox(height: 10),
                    SkeletonText(style: text.titleSmall),
                    const SizedBox(height: 6),
                    SkeletonText(style: text.labelSmall, fraction: .4),
                  ])),
          const SizedBox(height: 16),
          const SectionHeader(title: '接下来'),
          Expanded(
              child: ThmrPanel(
                  key: const ValueKey('skeleton-queue'),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: ListView.builder(
                      itemCount: 6, itemBuilder: (_, __) => queueRow()))),
          const SizedBox(height: 8),
          const SkeletonBlock(height: 36),
        ]);
    return Semantics(
        label: switching ? '正在切换频道…' : '正在加载频道…',
        liveRegion: true,
        child: ExcludeSemantics(
            child: ExcludeFocus(child: IgnorePointer(child: LayoutBuilder(
          builder: (context, constraints) {
            final useWide = wide ??
                (constraints.maxWidth >= 900 && constraints.hasBoundedHeight);
            if (useWide) {
              return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                        child: SingleChildScrollView(
                            child: Column(children: [
                      player(true),
                      const SizedBox(height: 12),
                      ThmrPanel(
                          key: const ValueKey('skeleton-control-0'),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          child: quality()),
                    ]))),
                    const SizedBox(width: 16),
                    SizedBox(width: 330, child: history()),
                  ]);
            }
            final body =
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              player(false),
              const SizedBox(height: 18),
              const SectionHeader(title: '接下来'),
              SizedBox(
                  height: queueStripHeight(context),
                  child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: 3,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (_, __) => SizedBox(
                          width: 264,
                          child: ThmrPanel(
                              padding: const EdgeInsets.all(10),
                              child: Row(children: [
                                const SkeletonBlock(width: 72, height: 72),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: SkeletonText(
                                        style: text.titleSmall, lines: 2)),
                              ]))))),
              const SizedBox(height: 2),
              masked(TextButton.icon(
                  onPressed: null,
                  icon: const Icon(Icons.unfold_more_rounded, size: 16),
                  label: const Text('查看全部'))),
              const SizedBox(height: 24),
            ]);
            return constraints.hasBoundedHeight
                ? SingleChildScrollView(child: body)
                : body;
          },
        )))));
  }
}
