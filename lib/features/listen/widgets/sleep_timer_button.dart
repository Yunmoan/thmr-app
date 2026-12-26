import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/models.dart';
import '../../../core/player/playback_controller.dart';
import '../../../core/theme/thmr_motion.dart';
import '../../../core/theme/thmr_theme.dart';
import '../../../shared/widgets/thmr_menu.dart';

/// 与播放键分开响应，操作倒计时不会同时切换播放状态。
class SleepTimerButton extends ConsumerWidget {
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seconds =
        ref.watch(playbackProvider.select((s) => s.sleepRemainingSec));
    final active = seconds > 0;
    final theme = Theme.of(context);
    final time = formatDuration(seconds);
    return ThmrMenuButton<int>(
      tooltip: active ? '定时关闭 · 剩余 $time' : '定时关闭',
      itemBuilder: (_) => [
        if (active) const PopupMenuItem(value: 0, child: Text('取消定时')),
        for (final minutes in const [15, 30, 45, 60, 90])
          PopupMenuItem(value: minutes, child: Text('$minutes 分钟后停止播放')),
        const PopupMenuItem(value: -1, child: Text('自定义时长…')),
      ],
      onSelected: (value) async {
        final minutes = value == -1
            ? await showThmrDialog<int>(
                context: context, builder: (_) => const _CustomTimerDialog())
            : value;
        if (!context.mounted || minutes == null) return;
        ref
            .read(playbackProvider.notifier)
            .setSleepTimer(Duration(minutes: minutes));
      },
      child: SizedBox.square(
        dimension: 44,
        child: active
            ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.bedtime_rounded,
                    size: 17, color: theme.colorScheme.primary),
                Flexible(
                    child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(time,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      )),
                )),
              ])
            : Icon(Icons.bedtime_outlined,
                size: 20, color: theme.thmr.mutedInk),
      ),
    );
  }
}

class _CustomTimerDialog extends StatefulWidget {
  const _CustomTimerDialog();

  @override
  State<_CustomTimerDialog> createState() => _CustomTimerDialogState();
}

class _CustomTimerDialogState extends State<_CustomTimerDialog> {
  int? _minutes;

  void _submit() {
    if (_minutes != null) Navigator.pop(context, _minutes);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('定时关闭'),
        content: TextField(
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: '多少分钟后停止播放',
            helperText: '请输入 1–180 分钟',
          ),
          onChanged: (text) {
            final value = int.tryParse(text) ?? 0;
            setState(
                () => _minutes = value >= 1 && value <= 180 ? value : null);
          },
          onSubmitted: (_) => _submit(),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: _minutes == null ? null : _submit,
              child: const Text('开始定时')),
        ],
      );
}
