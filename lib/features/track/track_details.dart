import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/models.dart';
import '../../core/state/channel_provider.dart';
import '../../core/theme/thmr_motion.dart';
import '../../core/theme/thmr_theme.dart';
import '../../shared/widgets/track_cover.dart';
import '../account/account_route_guard.dart';
import 'track_review_panel.dart';

Future<void> showTrackDetails(
  BuildContext context, {
  required TrackRef track,
  String? ownerId,
  required String stationId,
  String? stationName,
  String heading = '曲目信息',
  int? durationSec,
  (String, String)? playback,
  bool offline = false,
  ValueChanged<(LibrarySearchField, String)>? onSearch,
}) =>
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: ThmrMotion.style(context),
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => AccountRouteGuard(
        ownerId: ownerId,
        child: _TrackDetails(
          track: track,
          stationId: stationId,
          stationName: stationName,
          heading: heading,
          durationSec: durationSec,
          playback: playback,
          offline: offline,
          onSearch: onSearch,
        ),
      ),
    );

class _TrackDetails extends ConsumerStatefulWidget {
  const _TrackDetails({
    required this.track,
    required this.stationId,
    required this.stationName,
    required this.heading,
    required this.durationSec,
    required this.playback,
    required this.offline,
    required this.onSearch,
  });

  final TrackRef track;
  final String stationId;
  final String? stationName;
  final String heading;
  final int? durationSec;
  final (String, String)? playback;
  final bool offline;
  final ValueChanged<(LibrarySearchField, String)>? onSearch;

  @override
  ConsumerState<_TrackDetails> createState() => _TrackDetailsState();
}

class _TrackDetailsState extends ConsumerState<_TrackDetails> {
  final _scroll = ScrollController();
  String? _copyStatus;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _copy(String title, List<(String, String)> fields) async {
    try {
      await Clipboard.setData(ClipboardData(
        text: [title, for (final (label, value) in fields) '$label $value']
            .join('\n'),
      ));
      if (mounted) setState(() => _copyStatus = '已复制');
    } catch (_) {
      if (mounted) setState(() => _copyStatus = '复制失败');
    }
  }

  void _search(LibrarySearchField field, String value) {
    final onSearch = widget.onSearch;
    if (onSearch == null) return;
    Navigator.of(context).pop();
    onSearch((field, value));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final track = widget.track;
    final title = track.title.trim().isEmpty
        ? (track.trackId.isEmpty ? '未命名曲目' : track.trackId)
        : track.title.trim();
    final artist = track.artist.trim();
    final album = track.album.trim();
    final stationName = widget.stationName ??
        ref.watch(channelCatalogProvider.select((state) => state.valueOrNull
            ?.where((channel) => channel.id == widget.stationId)
            .firstOrNull
            ?.name)) ??
        widget.stationId;
    final duration = widget.durationSec;
    final fields = <(String, String)>[
      if (artist.isNotEmpty) ('艺术家', artist),
      if (album.isNotEmpty) ('专辑', album),
      if (stationName.isNotEmpty) ('频道', stationName),
      if (duration != null && duration > 0) ('时长', formatDuration(duration)),
      if (widget.playback case final timing?) timing,
    ];
    final cover = TrackCover(
      url: widget.offline ? '' : track.coverUrl,
      size: 104,
      radius: 12,
    );
    final information = SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Semantics(
            header: true,
            child: Text(title,
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          if (fields.isNotEmpty)
            Table(
              columnWidths: const {0: IntrinsicColumnWidth()},
              children: [
                for (final (label, value) in fields)
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                            end: 12, top: 3, bottom: 6),
                        child: Text(
                          label,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.thmr.mutedInk),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(value),
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.heading,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: '关闭曲目信息',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: Scrollbar(
              controller: _scroll,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    LayoutBuilder(builder: (_, constraints) {
                      if (constraints.maxWidth >= 420) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 16,
                          children: [cover, Expanded(child: information)],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [Center(child: cover), information],
                      );
                    }),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: () => _copy(title, fields),
                          icon: Icon(_copyStatus == '已复制'
                              ? Icons.check_rounded
                              : Icons.copy_rounded),
                          label: Semantics(
                              liveRegion: _copyStatus != null,
                              child: Text(_copyStatus ?? '复制信息')),
                        ),
                        if (widget.onSearch != null && artist.isNotEmpty)
                          TextButton(
                            onPressed: () =>
                                _search(LibrarySearchField.artist, artist),
                            child: const Text('搜索艺术家'),
                          ),
                        if (widget.onSearch != null && album.isNotEmpty)
                          TextButton(
                            onPressed: () =>
                                _search(LibrarySearchField.album, album),
                            child: const Text('搜索专辑'),
                          ),
                      ],
                    ),
                    if (!widget.offline &&
                        widget.stationId.isNotEmpty &&
                        track.trackId.isNotEmpty)
                      TrackReviewPanel(
                        track: (
                          stationId: widget.stationId,
                          trackId: track.trackId
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
