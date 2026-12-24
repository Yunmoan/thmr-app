import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show debugPrint, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player/playback_controller.dart';
import '../../core/state/station_provider.dart';
import '../../core/theme/thmr_theme.dart';

/// iOS 26 原生液态玻璃悬浮底栏（系统 UITabBar）与悬浮迷你播放条。
///
/// 通过 `UiKitView` 承载系统原生 `UITabBar`（自带放大镜液态透镜与拖拽交互）及
/// 独立的 `UIGlassEffect` 迷你播放条，仅在 `usesIosLiquidGlass(ref)` 为真时启用。
class IosLiquidGlassDock extends ConsumerStatefulWidget {
  const IosLiquidGlassDock({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.showPlayer,
    required this.onSelectTab,
    required this.onOpenPlayer,
  });

  static const viewType = 'thmr/ios_liquid_dock';
  static const double navOnlyHeight = 76;
  static const double withPlayerHeight = 142;

  final List<String> labels;
  final int selectedIndex;
  final bool showPlayer;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onOpenPlayer;

  @override
  ConsumerState<IosLiquidGlassDock> createState() => _IosLiquidGlassDockState();
}

class _IosLiquidGlassDockState extends ConsumerState<IosLiquidGlassDock> {
  MethodChannel? _channel;
  _DockSnapshot? _lastSynced;
  _DockSnapshot? _latestSnapshot;

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  void _onPlatformViewCreated(int id) {
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('${IosLiquidGlassDock.viewType}_$id');
    _channel = channel;
    channel.setMethodCallHandler(_handleNativeCall);
    final snapshot = _latestSnapshot;
    if (snapshot != null) {
      _lastSynced = snapshot;
      unawaited(_pushState(channel, snapshot));
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'onSelectTab':
        final index = call.arguments;
        if (index is int && index >= 0 && index < widget.labels.length) {
          widget.onSelectTab(index);
        }
      case 'onTogglePlayback':
        final url = ref.read(streamUrlProvider);
        unawaited(ref.read(playbackProvider.notifier).toggle(url));
      case 'onOpenPlayer':
        widget.onOpenPlayer();
    }
    return null;
  }

  Future<void> _pushState(MethodChannel channel, _DockSnapshot snapshot) async {
    try {
      await channel.invokeMethod<void>('updateState', snapshot.toMap());
    } on MissingPluginException {
      // 测试环境或平台视图销毁期间忽略。
    } on PlatformException catch (error) {
      debugPrint('iOS Liquid Glass dock update failed: $error');
    }
  }

  void _scheduleSync(_DockSnapshot snapshot) {
    _latestSnapshot = snapshot;
    final channel = _channel;
    if (channel == null || _lastSynced == snapshot) return;
    _lastSynced = snapshot;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _channel != channel || snapshot != _latestSnapshot) {
        return;
      }
      unawaited(_pushState(channel, snapshot));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.thmr;
    final current = ref.watch(stationProvider.select((s) => s.status?.current));
    final phase = ref.watch(playbackProvider.select((s) => s.phase));
    final busy = phase == PlaybackPhase.connecting ||
        phase == PlaybackPhase.reconnecting;
    final playing =
        phase == PlaybackPhase.online || phase == PlaybackPhase.buffering;

    final snapshot = _DockSnapshot(
      labels: List<String>.unmodifiable(widget.labels),
      selectedIndex: widget.selectedIndex,
      showPlayer: widget.showPlayer,
      trackTitle: current?.title ?? '暂无播放',
      trackArtist: current?.artist ?? '等待下一首',
      coverUrl: widget.showPlayer ? current?.coverUrl ?? '' : '',
      playing: playing,
      busy: busy,
      isDark: theme.brightness == Brightness.dark,
      accentColor: theme.colorScheme.primary.toARGB32(),
      onAccentColor: tokens.onAccent.toARGB32(),
    );
    _scheduleSync(snapshot);

    final targetHeight = widget.showPlayer
        ? IosLiquidGlassDock.withPlayerHeight
        : IosLiquidGlassDock.navOnlyHeight;

    // 原生视图始终贴底且尺寸固定。收起时只缩小 Flutter 占位和命中区域，
    // 避免打断 UIKit 的退场动画或让标签栏随平台视图重新布局。
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tokens.pageBg.withValues(alpha: 0),
            tokens.pageBg.withValues(alpha: .32),
            tokens.pageBg.withValues(alpha: .78),
          ],
          stops: const [0, .55, 1],
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: targetHeight,
          child: OverflowBox(
            alignment: Alignment.bottomCenter,
            minHeight: IosLiquidGlassDock.withPlayerHeight,
            maxHeight: IosLiquidGlassDock.withPlayerHeight,
            child: UiKitView(
              key: const ValueKey('ios-liquid-glass-dock'),
              viewType: IosLiquidGlassDock.viewType,
              creationParams: snapshot.toMap(),
              creationParamsCodec: const StandardMessageCodec(),
              onPlatformViewCreated: _onPlatformViewCreated,
            ),
          ),
        ),
      ),
    );
  }
}

class _DockSnapshot {
  const _DockSnapshot({
    required this.labels,
    required this.selectedIndex,
    required this.showPlayer,
    required this.trackTitle,
    required this.trackArtist,
    required this.coverUrl,
    required this.playing,
    required this.busy,
    required this.isDark,
    required this.accentColor,
    required this.onAccentColor,
  });

  final List<String> labels;
  final int selectedIndex;
  final bool showPlayer;
  final String trackTitle;
  final String trackArtist;
  final String coverUrl;
  final bool playing;
  final bool busy;
  final bool isDark;
  final int accentColor;
  final int onAccentColor;

  Map<String, Object> toMap() => {
        'labels': labels,
        'selectedIndex': selectedIndex,
        'showPlayer': showPlayer,
        'trackTitle': trackTitle,
        'trackArtist': trackArtist,
        'coverUrl': coverUrl,
        'playing': playing,
        'busy': busy,
        'isDark': isDark,
        'accentColor': accentColor,
        'onAccentColor': onAccentColor,
      };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _DockSnapshot &&
        listEquals(other.labels, labels) &&
        other.selectedIndex == selectedIndex &&
        other.showPlayer == showPlayer &&
        other.trackTitle == trackTitle &&
        other.trackArtist == trackArtist &&
        other.coverUrl == coverUrl &&
        other.playing == playing &&
        other.busy == busy &&
        other.isDark == isDark &&
        other.accentColor == accentColor &&
        other.onAccentColor == onAccentColor;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(labels),
        selectedIndex,
        showPlayer,
        trackTitle,
        trackArtist,
        coverUrl,
        playing,
        busy,
        isDark,
        accentColor,
        onAccentColor,
      );
}
