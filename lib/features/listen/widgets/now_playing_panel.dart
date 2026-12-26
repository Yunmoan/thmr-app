import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../core/theme/thmr_motion.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/radio_api.dart';
import '../../../core/models/models.dart';
import '../../../core/player/playback_controller.dart';
import '../../../core/player/spectrum.dart'
    show SpectrumSource, RetryableSpectrumSource, getPlatformSpectrum;
import '../../../core/state/app_providers.dart';
import '../../../core/state/auth_provider.dart';
import '../../../core/state/channel_provider.dart';
import '../../../core/state/station_provider.dart';
import '../../../core/theme/thmr_theme.dart';
import '../../../shared/widgets/player_panel_layout.dart';
import '../../../shared/widgets/thmr_menu.dart';
import '../../../shared/widgets/track_cover.dart';
import '../../../shared/widgets/volume_slider.dart';
import '../../../shared/widgets/focus_outline.dart';
import '../../../shared/widgets/volume_wheel_control.dart';
import '../../large_screen/large_screen_button.dart';
import '../../account/login_flow.dart';
import '../../track/track_details.dart';
import '../../track/track_review_panel.dart';
import 'bitrate_row.dart';
import 'feedback_sheet.dart';
import 'sleep_timer_button.dart';
import 'vote_panel.dart';

/// 收听页与桌面组件共用收藏操作和账号检查。
Future<void> toggleCurrentFavorite(BuildContext context, WidgetRef ref,
    String stationId, CurrentTrack cur) async {
  final auth = ref.read(authProvider);
  if (!auth.signedIn) {
    await showAccountLogin(context, ref);
    return;
  }
  final api = ref.read(authProvider.notifier).api;
  final write = ref.read(writeCollectionProvider);
  final fs = ref.read(favoritesStatusProvider).asData?.value;
  try {
    if (fs != null &&
        fs.favorited &&
        fs.itemId != null &&
        fs.collectionId != null) {
      await write((api) => api.removeItem(fs.collectionId!, fs.itemId!));
    } else {
      // 默认收藏夹 = collections 首个(position 最小)
      final String defaultCid;
      if (fs != null && fs.collections.isNotEmpty) {
        defaultCid = fs.collections.first.collectionId;
      } else {
        final cols = await api.collections();
        if (!context.mounted ||
            ref.read(authProvider).user?.id != auth.user?.id) {
          return;
        }
        if (cols.isEmpty) {
          ScaffoldMessenger.of(context).showThmrSnackBar(
            context,
            const SnackBar(content: Text('还没有收藏夹,请先在「收藏夹」页新建')),
          );
          return;
        }
        defaultCid = cols.first.id;
      }
      await write((api) => api.addToCollection(defaultCid,
          stationId: stationId, trackId: cur.trackId));
    }
  } on ApiException catch (e) {
    if (!context.mounted) return;
    if (e.statusCode == 409) {
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context, const SnackBar(content: Text('这首已经在收藏夹里了')));
    } else if (e.statusCode == 401) {
      await showAccountLogin(context, ref, force: true);
    } else {
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context, SnackBar(content: Text('操作失败:${e.message}')));
    }
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showThmrSnackBar(context, const SnackBar(content: Text('网络异常,稍后再试')));
  }
}

/// 正在放送面板:封面 + 曲名 + 直播进度 + 控制排(收藏 / 播放 / 反馈)。
///
/// 播放面板主要订阅电台及收藏状态。播放器按钮、收听计时和音量各自订阅所需字段，
/// 计时变化不会重建整块面板。
class NowPlayingPanel extends ConsumerStatefulWidget {
  const NowPlayingPanel(
      {super.key,
      required this.status,
      this.inlineBitrate = true,
      this.switching = false});

  final StationStatus status;
  final bool switching;

  /// 移动布局可在播放器面板内显示码率选项，桌面布局将其放在独立一行。
  final bool inlineBitrate;

  @override
  ConsumerState<NowPlayingPanel> createState() => _NowPlayingPanelState();
}

class _NowPlayingPanelState extends ConsumerState<NowPlayingPanel> {
  bool _lastFavorited = false;
  Future<void> _onMainButton() {
    return ref
        .read(playbackProvider.notifier)
        .toggle(ref.read(streamUrlProvider));
  }

  @override
  Widget build(BuildContext context) {
    final cur = widget.status.current;
    final showVote = ref.watch(
        voteEnabledProvider.select((value) => value.asData?.value == true));
    final latestFavorited = ref.watch(favoritesStatusProvider
        .select((v) => v.asData?.value.favorited ?? false));
    if (!widget.switching) _lastFavorited = latestFavorited;
    final favorited = _lastFavorited;

    return NowPlayingTrackInfo(
      compact: widget.inlineBitrate,
      panelBuilder: (heading, actions) => PlayerPanelLayout(
        cover: _TrackArtwork(cur: cur),
        spectrum: _TrackSpectrum(backdrop: !widget.inlineBitrate),
        header: heading,
        actions: actions,
        onCompactToggle: _onMainButton,
        playback:
            _PlayBar(onToggle: _onMainButton, compact: widget.inlineBitrate),
        clock: const _ListeningClock(),
        sleepTimer: const SleepTimerButton(),
        error: const _PlaybackError(),
        volume: _VolumeControl(desktopInline: !widget.inlineBitrate),
        vote: showVote
            ? VotePanel(
                key: ValueKey(widget.status.station.id),
                status: widget.status,
                switching: widget.switching,
              )
            : null,
        quality: widget.inlineBitrate
            ? BitrateRow(status: widget.status, compact: true)
            : null,
      ),
      cur: cur,
      favorited: favorited,
      onFavorite: cur == null || widget.switching
          ? null
          : () => toggleCurrentFavorite(
              context, ref, widget.status.station.id, cur),
      onDetails: cur == null
          ? null
          : () => showTrackDetails(
                context,
                track: cur,
                stationId: widget.status.station.id,
                stationName: widget.status.station.name,
                durationSec: cur.durationSec,
              ),
      onFeedback: cur == null
          ? null
          : () => showFeedbackSheet(context,
              track: cur, stationId: widget.status.station.id),
      ratings: cur == null || cur.trackId.isEmpty
          ? null
          : TrackRatingButtons(
              track: (
                stationId: widget.status.station.id,
                trackId: cur.trackId,
              ),
              compact: true,
            ),
    );
  }
}

class _TrackSpectrum extends ConsumerWidget {
  const _TrackSpectrum({required this.backdrop});
  final bool backdrop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phase = ref.watch(playbackProvider.select((s) => s.phase));
    return AudioStrip(
      playing:
          phase == PlaybackPhase.online || phase == PlaybackPhase.buffering,
      backdrop: backdrop,
    );
  }
}

class _TrackArtwork extends StatelessWidget {
  const _TrackArtwork({required this.cur});

  final CurrentTrack? cur;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).thmr;
    final cacheWidth = (PlayerPanelLayout.coverSize(context) *
            MediaQuery.devicePixelRatioOf(context))
        .round();
    return Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.panelBorder),
      ),
      decoration: BoxDecoration(
        color: tokens.panelSoft,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: tokens.shadow,
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child:
              TrackCoverImage(url: cur?.coverUrl ?? '', cacheWidth: cacheWidth),
        ),
      ),
    );
  }
}

/// 曲目信息区包含曲名、艺术家和收藏、反馈、复制等操作。
class NowPlayingTrackInfo extends ConsumerWidget {
  const NowPlayingTrackInfo({
    super.key,
    required this.cur,
    required this.favorited,
    this.onFavorite,
    this.onFeedback,
    this.onDetails,
    this.ratings,
    this.panelBuilder,
    this.compact = false,
  });

  final CurrentTrack? cur;
  final bool favorited;
  final VoidCallback? onFavorite;
  final VoidCallback? onFeedback;
  final VoidCallback? onDetails;
  final Widget? ratings;
  final bool compact;
  final Widget Function(Widget heading, Widget actions)? panelBuilder;

  Future<void> _copyTrackInfo(BuildContext context) async {
    final track = cur;
    if (track == null) return;
    await Clipboard.setData(ClipboardData(
      text: trackSearchText(
          title: track.title, artist: track.artist, album: track.album),
    ));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showThmrSnackBar(context, const SnackBar(content: Text('歌曲信息已复制')));
  }

  Future<void> _handleFavoriteTap(BuildContext context, WidgetRef ref) async {
    if (cur == null || onFavorite == null) return;
    final stationId = ref.read(activeStationIdProvider);
    final fs = ref.read(favoritesStatusProvider).asData?.value;
    final cols = fs?.collections ?? const <FavCollectionRef>[];
    // 只有一个收藏夹或尚未查到收藏夹信息时，直接切换默认收藏夹的收藏状态。
    if (cols.length <= 1) {
      onFavorite!();
      return;
    }
    final picked = await showThmrMenu<FavCollectionRef>(
      context: context,
      ref: ref,
      label: '选择收藏夹',
      items: [
        for (final c in cols)
          PopupMenuItem(
            value: c,
            child: AncestorFocusOutline(
                child: Row(
              children: [
                Icon(
                  c.favorited
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 15,
                  color: c.favorited
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).thmr.mutedInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: Text(c.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).thmr.ink)),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    c.favorited ? '已收藏' : '收藏',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: c.favorited
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).thmr.mutedInk),
                  ),
                ),
              ],
            )),
          ),
      ],
    );
    if (picked == null || !context.mounted) return;
    try {
      final write = ref.read(writeCollectionProvider);
      if (picked.favorited && picked.itemId != null) {
        await write(
            (api) => api.removeItem(picked.collectionId, picked.itemId!));
      } else {
        await write((api) => api.addToCollection(picked.collectionId,
            stationId: stationId, trackId: cur!.trackId));
      }
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context,
          SnackBar(
              content:
                  Text(e.statusCode == 409 ? '已在该收藏夹中' : '操作失败:${e.message}')));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context, const SnackBar(content: Text('网络异常,稍后再试')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = Theme.of(context).thmr;
    final title = ThmrAnimatedContent(
      child: Text(
        cur?.title ?? '暂无播放',
        key: ValueKey((cur?.trackId, cur?.title)),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontSize: PlayerPanelLayout.titleSize(context),
            fontWeight: FontWeight.w800,
            height: 1.25),
      ),
    );
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前曲目',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: tokens.mutedInk,
                      letterSpacing: 3,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 4),
              ThmrAnimatedSize(
                alignment: Alignment.topLeft,
                child: title,
              ),
              const SizedBox(height: 6),
              ThmrAnimatedContent(
                child: Text(
                  cur?.artist ?? '等待下一首',
                  key: ValueKey((cur?.trackId, cur?.artist)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: tokens.mutedInk),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        const LargeScreenButton(),
      ],
    );
    Widget action(String label, IconData icon, VoidCallback? onTap,
        {bool active = false}) {
      if (!compact) {
        return _TextAction(label: label, onTap: onTap, active: active);
      }
      return SizedBox.square(
        dimension: 44,
        child: IconButton(
          tooltip: label,
          onPressed: onTap,
          color: active ? tokens.accent : tokens.mutedInk,
          icon: Icon(icon, size: 20),
        ),
      );
    }

    final actions = TrackActionRow(
      compact: compact,
      ratings: ratings,
      buttons: [
        Builder(
          builder: (buttonContext) => action(
            favorited ? '已收藏' : '收藏',
            favorited ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            onFavorite == null
                ? null
                : () => _handleFavoriteTap(buttonContext, ref),
            active: favorited,
          ),
        ),
        action('反馈', Icons.chat_bubble_outline_rounded, onFeedback),
        if (onDetails != null)
          action('详情', Icons.info_outline_rounded, onDetails),
        action('复制信息', Icons.copy_rounded,
            cur == null ? null : () => _copyTrackInfo(context)),
      ],
    );
    return panelBuilder?.call(heading, actions) ??
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 8), actions],
        );
  }
}

/// 带细边框的文字按钮，样式参考 Web 端 .track-feedback-button。
class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    this.active = false,
    this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).thmr;
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: active ? tokens.accentSoft : tokens.fieldBg,
      borderRadius: BorderRadius.circular(6),
      child: FocusOutline(
          radius: 6,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: active
                      ? accent.withValues(alpha: 0.5)
                      : tokens.panelBorder,
                ),
              ),
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: active ? accent : tokens.ink,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          )),
    );
  }
}

class _PlayBar extends ConsumerWidget {
  const _PlayBar({required this.onToggle, required this.compact});
  final bool compact;

  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = Theme.of(context).thmr;
    final scheme = Theme.of(context).colorScheme;
    // 播放相位变化时重建控制区，收听计时由独立组件订阅。
    final phase = ref.watch(playbackProvider.select((s) => s.phase));
    final busy = phase == PlaybackPhase.connecting ||
        phase == PlaybackPhase.reconnecting;
    final playing =
        phase == PlaybackPhase.online || phase == PlaybackPhase.buffering;
    final label = switch (phase) {
      PlaybackPhase.idle => '播放',
      PlaybackPhase.connecting => '连接中',
      PlaybackPhase.online || PlaybackPhase.buffering => '暂停',
      PlaybackPhase.reconnecting => '重连中',
    };

    final icon = busy
        ? Icons.close_rounded
        : playing
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded;
    if (compact) {
      return Tooltip(
        message: busy ? '取消连接' : label,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Ink(
              key: const ValueKey('mobile-play-disc'),
              width: PlayerPanelLayout.mobileControlHeight,
              height: PlayerPanelLayout.mobileControlHeight,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.primary,
              ),
              child: AnimatedSwitcher(
                duration: ThmrMotion.quickOf(context),
                child: Icon(icon,
                    key: ValueKey(icon), size: 22, color: scheme.onPrimary),
              ),
            ),
          ),
        ),
      );
    }
    final radius = BorderRadius.circular(24);
    final tint = scheme.primary.withValues(alpha: playing ? .20 : .06);
    return FocusOutline(
      radius: 24,
      child: Semantics(
        label: busy
            ? '取消连接'
            : playing
                ? '暂停播放'
                : '播放',
        button: true,
        child: AnimatedContainer(
          duration: ThmrMotion.of(context),
          curve: ThmrMotion.enterCurve,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: scheme.primary.withValues(alpha: .30)),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tokens.accentSoft, tint, tokens.fieldBg],
              stops: [0, playing ? .62 : .30, 1],
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onToggle,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 5, 14, 5),
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: Row(children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        child: AnimatedSwitcher(
                          duration: ThmrMotion.quickOf(context),
                          child: Icon(icon, key: ValueKey(icon), size: 22),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                          child: ExcludeSemantics(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 84),
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(label,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(
                                          color: tokens.ink,
                                          fontWeight: FontWeight.w700))),
                        ),
                      )),
                    ])),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ListeningClock extends ConsumerWidget {
  const _ListeningClock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elapsed = ref.watch(playbackProvider.select((s) => s.listenedSec));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 88),
      child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            formatDuration(elapsed),
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).thmr.mutedInk,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontWeight: FontWeight.w500,
                ),
          )),
    );
  }
}

/// 音频频谱反映实际采样。无法取得频谱时，条形衰减至静止。
///
/// 频谱按 20 Hz 采样，通过 CustomPaint 批量绘制频谱条，隐藏时暂停采样。
class AudioStrip extends StatefulWidget {
  const AudioStrip({
    super.key,
    required this.playing,
    this.busy = false,
    this.backdrop = false,
    this.source,
  });

  final bool playing;
  final bool busy;
  final bool backdrop;
  final SpectrumSource? source;

  @override
  State<AudioStrip> createState() => _AudioStripState();
}

class _AudioStripState extends State<AudioStrip> with WidgetsBindingObserver {
  Timer? _updates;
  late final SpectrumSource? _cap = widget.source ?? getPlatformSpectrum();
  final _frames = ValueNotifier(0);
  List<double> _values = [];
  bool _capturing = false;
  bool _unavailable = false;

  bool get _canAnimate =>
      !(MediaQuery.maybeOf(context)?.disableAnimations ?? false) &&
      ThmrMotion.viewVisible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.playing && _canAnimate && TickerMode.valuesOf(context).enabled) {
      _begin();
    } else {
      _stopCapture();
      _stopUpdates();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_canAnimate && widget.playing) {
      _begin();
    } else {
      _stopCapture();
      _stopUpdates();
    }
  }

  @override
  void didUpdateWidget(AudioStrip old) {
    super.didUpdateWidget(old);
    if (widget.playing && !old.playing) _begin();
    if (!widget.playing && old.playing) {
      _stopCapture();
      // 从暂停时刻重新计时，保留振幅衰减的过渡。
      if (_updates != null) {
        _stopUpdates();
        _startUpdates();
      }
    }
  }

  void _begin() {
    if (_cap == null || !_canAnimate || !TickerMode.valuesOf(context).enabled) {
      return;
    }
    if (!_capturing) {
      _cap.start();
      _capturing = true;
    }
    _startUpdates();
  }

  void _startUpdates() => _updates ??= Timer.periodic(
      const Duration(milliseconds: 50), (_) => _updateSpectrum());

  void _stopUpdates() {
    _updates?.cancel();
    _updates = null;
  }

  void _stopCapture() {
    if (!_capturing) return;
    _cap?.stop();
    _capturing = false;
  }

  Future<void> _retrySpectrum() async {
    final source = _cap;
    if (source is! RetryableSpectrumSource) return;
    final ready = await source.retry();
    if (!mounted) return;
    setState(() {});
    if (!ready) {
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context,
          SnackBar(
            content: Text(source.unavailableReason ?? '实时频谱暂不可用，请重试。'),
          ));
    }
  }

  void _updateSpectrum() {
    var changed = true;
    if (widget.playing) {
      changed = _step();
    } else {
      for (var i = 0; i < _values.length; i++) {
        _values[i] += (0.05 - _values[i]) * 0.32;
      }
      if (_values.every((v) => v <= 0.065)) _stopUpdates();
    }
    final source = _cap;
    final unavailable =
        source is RetryableSpectrumSource && source.isUnavailable;
    if (unavailable != _unavailable) {
      setState(() => _unavailable = unavailable);
    }
    // 振幅包络只触发重绘，布局、按钮和无障碍语义无需按频谱频率更新。
    if (changed) _frames.value++;
  }

  bool _step() {
    final n = _values.length;
    if (n == 0) return false;
    final real = _cap?.poll(n);
    var changed = false;
    for (var i = 0; i < n; i++) {
      final target = real == null ? .02 : real[i];
      final delta = target - _values[i];
      if (delta.abs() < .0005) continue;
      // 振幅上升和衰减使用不同的平滑系数。
      final factor = real == null ? .22 : (delta > 0 ? .49 : .22);
      _values[i] += delta * factor;
      changed = true;
    }
    return changed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopUpdates();
    _stopCapture();
    _frames.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return LayoutBuilder(builder: (context, box) {
      final count = (box.maxWidth / 6).round().clamp(12, 160);
      if (_values.length != count) {
        final old = _values;
        _values = List.generate(count, (i) => i < old.length ? old[i] : 0.08);
      }
      final retryable = _cap is RetryableSpectrumSource ? _cap : null;
      _unavailable = retryable?.isUnavailable ?? false;
      final needsAction =
          widget.playing && retryable != null && retryable.isUnavailable;
      return RepaintBoundary(
        child: Stack(
          alignment: Alignment.center,
          children: [
            ExcludeSemantics(
              child: CustomPaint(
                painter: _SpectrumPainter(
                  values: _values,
                  color: accent,
                  playing: widget.playing,
                  backdrop: widget.backdrop,
                  repaint: _frames,
                ),
                child: SizedBox(
                    width: double.infinity,
                    height: widget.backdrop ? box.maxHeight : 36),
              ),
            ),
            if (needsAction && widget.backdrop)
              Positioned(
                right: 0,
                bottom: 0,
                child: IconButton(
                  tooltip: '重试实时频谱',
                  icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                  onPressed: _retrySpectrum,
                ),
              )
            else if (needsAction)
              box.maxWidth < 180
                  ? Tooltip(
                      message: '重试实时频谱',
                      child: TextButton(
                        onPressed: _retrySpectrum,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('频谱'),
                      ),
                    )
                  : TextButton.icon(
                      onPressed: _retrySpectrum,
                      icon: const Icon(Icons.graphic_eq_rounded, size: 16),
                      label: const Text('重试实时频谱'),
                    ),
          ],
        ),
      );
    });
  }
}

/// 每个频带绘制一条圆角竖线，从横向中轴向上下两侧对称增长。
class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter({
    required this.values,
    required this.color,
    required this.playing,
    required this.backdrop,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<double> values;
  final Color color;
  final bool playing;
  final bool backdrop;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0 || size.width <= 0) return;
    final slot = size.width / n;
    if (backdrop && !playing && values.every((v) => v < .09)) return;
    final paint = Paint()
      ..strokeWidth = math.min(1.45, slot * .44)
      ..strokeCap = StrokeCap.round;
    final center = size.height / 2;
    // 曲名下的细线浅一些，右侧逐渐显色，末端收淡。
    for (var i = 0; i < n; i++) {
      final x = (i + .5) * slot;
      final t = x / size.width;
      final v = values[i].clamp(0.0, 1.0);
      final envelope = .42 + .58 * math.sin(math.pi * t);
      final amplitude = math.min(1.0, v * 1.12);
      final h = .55 + (center - 1.5) * envelope * amplitude;
      final fade = math.min(1.0, (1 - t) * 7);
      final contrast = backdrop ? (.18 + .48 * t) * fade : .76;
      paint.color =
          color.withValues(alpha: contrast * (playing ? .52 + .48 * v : .22));
      canvas.drawLine(Offset(x, center - h), Offset(x, center + h), paint);
    }
  }

  // 包络数组就地更新，通过 repaint Listenable 通知画笔重绘。
  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) =>
      backdrop != oldDelegate.backdrop ||
      values != oldDelegate.values ||
      color != oldDelegate.color ||
      playing != oldDelegate.playing;
}

/// 仅订阅错误字段，在错误文本变化、出现或清除时更新。
class _PlaybackError extends ConsumerWidget {
  const _PlaybackError();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failure =
        ref.watch(playbackProvider.select((s) => (s.error, s.phase)));
    final error = failure.$2 == PlaybackPhase.idle ? failure.$1 : null;
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        error,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.error),
      ),
    );
  }
}

/// 音量控制:桌面 = 常驻内联滑杆;手机 = 图标 + 弹层。
class _VolumeControl extends ConsumerStatefulWidget {
  const _VolumeControl({required this.desktopInline});

  final bool desktopInline;

  @override
  ConsumerState<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends ConsumerState<_VolumeControl> {
  @override
  Widget build(BuildContext context) {
    final volume = ref.watch(playbackProvider.select((s) => s.volume));
    if (!widget.desktopInline) {
      // 移动端用紧凑的音量图标打开滑杆弹层。
      final muted = volume <= 0;
      return VolumeWheelControl(
        value: volume,
        onChanged: (v) => ref.read(playbackProvider.notifier).setVolume(v),
        child: IconButton(
          tooltip: '音量 ${volume.round()}%',
          onPressed: () => showModalBottomSheet<void>(
            sheetAnimationStyle: ThmrMotion.style(context),
            context: context,
            builder: (sheetContext) => const _VolumeSheet(),
          ),
          icon: Icon(
              muted
                  ? Icons.volume_off_rounded
                  : volume < 50
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
              size: 22,
              color: Theme.of(context).thmr.mutedInk),
        ),
      );
    }

    // 桌面端始终显示内联音量滑杆。
    final tokens = Theme.of(context).thmr;
    final shown = volume;
    final muted = shown <= 0;
    return Row(
      children: [
        VolumeWheelControl(
          value: shown,
          onChanged: (v) => ref.read(playbackProvider.notifier).setVolume(v),
          child: IconButton(
            tooltip: muted ? '取消静音' : '静音',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              muted
                  ? Icons.volume_off_rounded
                  : shown < 50
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
              size: 18,
              color: tokens.mutedInk,
            ),
            onPressed: () => ref
                .read(playbackProvider.notifier)
                .setVolume(ref.read(playbackProvider).volumeAfterMuteToggle),
          ),
        ),
        Expanded(
          child: VolumeSlider(
            value: shown,
            onChanged: (v) => ref.read(playbackProvider.notifier).setVolume(v),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            '${shown.round()}%',
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: tokens.mutedInk,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _VolumeSheet extends ConsumerWidget {
  const _VolumeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = Theme.of(context).thmr;
    final value = ref.watch(playbackProvider.select((s) => s.volume));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('播放音量',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Row(children: [
              VolumeWheelControl(
                value: value,
                onChanged: (v) =>
                    ref.read(playbackProvider.notifier).setVolume(v),
                child: IconButton(
                  tooltip: value <= 0 ? '取消静音' : '静音',
                  icon: Icon(
                      value <= 0
                          ? Icons.volume_off_rounded
                          : value < 50
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded,
                      color: tokens.mutedInk),
                  onPressed: () => ref
                      .read(playbackProvider.notifier)
                      .setVolume(
                          ref.read(playbackProvider).volumeAfterMuteToggle),
                ),
              ),
              Expanded(
                  child: VolumeSlider(
                      value: value,
                      onChanged: (v) =>
                          ref.read(playbackProvider.notifier).setVolume(v))),
              SizedBox(
                  width: 48,
                  child: Text('${value.round()}%',
                      textAlign: TextAlign.right,
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: tokens.mutedInk))),
            ]),
          ],
        ),
      ),
    );
  }
}
