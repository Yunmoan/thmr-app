import 'package:flutter/material.dart';
import '../../../core/theme/thmr_motion.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/focus_outline.dart';
import '../../../core/models/models.dart';
import '../../../core/state/settings_provider.dart';
import '../../../core/state/station_provider.dart';
import '../../../core/theme/thmr_theme.dart';

/// 选择不同 profileId 时更新直播地址。若正在播放，使用新码率重连。
class BitrateRow extends ConsumerWidget {
  const BitrateRow({super.key, this.status, this.compact = false});
  final bool compact;

  final StationStatus? status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final station = status == null
        ? ref.watch(stationProvider)
        : StationUiState(status: status);
    final settings = ref.watch(settingsProvider);
    final displayed = station.status;
    final profiles = displayed?.station.enabledBitrates ?? const [];
    if (profiles.isEmpty) return const SizedBox.shrink();

    final stationId = displayed!.station.id;
    final selected = station.selectedProfile(settings.bitrateFor(stationId));

    void copyLink() {
      final url = ref.read(streamUrlProvider);
      if (url == null) return;
      Clipboard.setData(ClipboardData(text: url));
      ScaffoldMessenger.of(context)
          .showThmrSnackBar(context, const SnackBar(content: Text('收听链接已复制')));
    }

    if (compact) {
      return CompactBitrates(
        labels: [for (final p in profiles) p.label],
        selected: profiles.indexWhere((p) => p.id == selected.id),
        onSelect: (index) => ref
            .read(settingsProvider.notifier)
            .setBitrate(stationId, profiles[index].id),
        onCopy: copyLink,
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Text(
            '音质',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).thmr.mutedInk,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        for (final p in profiles)
          FocusOutline(
              radius: 999,
              focusBounds: true,
              child: ChoiceChip(
                label: Text(p.label),
                selected: p.id == selected.id,
                onSelected: (selected) {
                  if (selected) {
                    ref
                        .read(settingsProvider.notifier)
                        .setBitrate(stationId, p.id);
                  }
                },
              )),
        // 码率选项旁提供复制直播链接的入口。
        IconButton(
          tooltip: '复制收听链接(当前码率的流地址)',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.link_rounded,
              size: 18, color: Theme.of(context).thmr.mutedInk),
          onPressed: copyLink,
        ),
      ],
    );
  }
}

/// 手机端选中项用浅底标识，长码率列表和大字号可换行。
class CompactBitrates extends StatelessWidget {
  const CompactBitrates(
      {super.key,
      required this.labels,
      required this.selected,
      this.onSelect,
      this.onCopy});
  final List<String> labels;
  final int selected;
  final ValueChanged<int>? onSelect;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.thmr;
    return Row(children: [
      Text('音质',
          style: theme.textTheme.labelMedium?.copyWith(color: tokens.mutedInk)),
      const SizedBox(width: 10),
      Expanded(
          child: Wrap(spacing: 2, children: [
        for (var i = 0; i < labels.length; i++)
          Semantics(
              selected: i == selected,
              child: TextButton(
                onPressed: onSelect == null ? null : () => onSelect!(i),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: i == selected ? tokens.ink : tokens.mutedInk,
                  backgroundColor:
                      i == selected ? tokens.accentSoft : Colors.transparent,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9)),
                  textStyle: theme.textTheme.labelMedium?.copyWith(
                      fontWeight:
                          i == selected ? FontWeight.w700 : FontWeight.w500),
                ),
                child: Text(labels[i]),
              )),
      ])),
      IconButton(
          tooltip: '复制收听链接(当前码率的流地址)',
          onPressed: onCopy,
          icon: Icon(Icons.link_rounded, size: 20, color: tokens.mutedInk)),
    ]);
  }
}
