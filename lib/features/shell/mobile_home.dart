import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/input/app_commands.dart';
import '../../core/models/models.dart';
import '../../core/network/track_cover_provider.dart';
import '../../core/player/playback_controller.dart';
import '../../core/state/app_providers.dart';
import '../../core/state/auth_provider.dart';
import '../../core/state/radio_source_provider.dart';
import '../../core/state/settings_provider.dart';
import '../../core/state/station_provider.dart';
import '../../core/theme/thmr_theme.dart';
import '../listen/widgets/now_playing_panel.dart' show toggleCurrentFavorite;

enum HomeAction {
  listen(0),
  play(0),
  pause(0),
  library(1),
  collections(2),
  account(3);

  const HomeAction(this.tab);
  final int tab;

  static HomeAction? parse(Object? value) =>
      values.where((item) => item.name == value).firstOrNull;
}

typedef HomeSnapshot = ({
  String theme,
  String key,
  String station,
  String title,
  String artist,
  int? listeners,
  int? endMs,
  int? sleepUntilMs,
  String cover,
  PlaybackPhase phase,
  bool paused,
  bool liked,
  bool signedIn,
});

/// 只在偏好变化时生成一次。桌面可以在应用进程退出后按系统明暗选择调色板。
String homeTheme(AccentTheme accent, ThemeMode mode) {
  final light = ThmrTheme.tokens(accent, Brightness.light);
  return jsonEncode({
    'mode': mode.name,
    'art': light.illustration,
    for (final brightness in Brightness.values)
      brightness.name: _homePalette(accent, brightness),
  });
}

Map<String, Object> _homePalette(AccentTheme accent, Brightness brightness) {
  final t = ThmrTheme.tokens(accent, brightness);
  return {
    'paper': t.pageBg.toARGB32(),
    'wash': t.pageGradient.colors.map((color) => color.toARGB32()).toList(),
    'ink': t.ink.toARGB32(),
    'muted': t.mutedInk.toARGB32(),
    'accent': t.accent.toARGB32(),
    'onAccent': t.onAccent.toARGB32(),
  };
}

final _homeThemeProvider = Provider<String>((ref) {
  final (accent, mode) =
      ref.watch(settingsProvider.select((s) => (s.accentTheme, s.themeMode)));
  return homeTheme(accent, mode);
});

final homeSnapshotProvider = Provider<HomeSnapshot>((ref) {
  final status = ref.watch(stationProvider).status;
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final account =
      ios ? null : ref.watch(authProvider.select((s) => s.user?.id));

  final track = status?.current;
  final station = status?.station;
  final artwork = track == null
      ? ''
      : absolutizeCover(track.coverUrl, ref.watch(radioApiProvider).baseUrl);
  final (phase, paused, deadline) = ref.watch(
      playbackProvider.select((s) => (s.phase, s.userPaused, s.sleepUntilMs)));
  return (
    theme: ios ? '' : ref.watch(_homeThemeProvider),
    // 切换账号或封面时使旧按钮和缩略图失效，不向桌面发送原始地址和用户标识。
    key: Object.hash(
            station?.id, track?.trackId, track?.startedAtMs, artwork, account)
        .toString(),
    station: station?.name ?? '',
    title: track?.title ?? '',
    artist: track?.artist ?? '',
    listeners: ios ? null : status?.listeners,
    endMs: track?.expectedEndMs,
    sleepUntilMs: deadline,
    cover: artwork,
    phase: phase,
    paused: paused,
    liked: !ios &&
        (ref.watch(favoritesStatusProvider).asData?.value.favorited ?? false),
    signedIn: account != null,
  );
});

/// 桌面仅接收文字和缩略图，不把电台地址、访问密钥或账号传给启动器。
class MobileHome with WidgetsBindingObserver {
  MobileHome(this.ref, this.onPlay);
  final WidgetRef ref;
  final VoidCallback onPlay;
  static const _channel = OptionalMethodChannel('thmr/home');

  static Future<bool> requestPinWidget() async {
    try {
      return await _channel.invokeMethod<bool>('pinWidget') ?? false;
    } on PlatformException {
      return false;
    }
  }

  bool _disposed = false;
  bool _connected = false;
  bool _writing = false;
  int _revision = 0;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler(_handle);
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    if (ios) {
      // 兼容尚未启用扩展签名的安装包，不订阅桌面更新或加载缩略图。
      await _ready();
      if (_disposed || !_connected) return;
    }
    final snapshots = ref.listenManual(
        homeSnapshotProvider, (_, next) => unawaited(_publish(next)),
        fireImmediately: true);

    // 退到桌面后 Flutter 可能不再构建界面帧，派生的快照会一直等到应用回前台。
    // 在源状态通知完成后主动读取快照，仍由上面的订阅去重并统一推送。
    void flushSnapshot() {
      scheduleMicrotask(() {
        if (!_disposed) snapshots.read();
      });
    }

    ref.listenManual(
        playbackProvider.select((s) => (s.phase, s.userPaused, s.sleepUntilMs)),
        (_, __) => flushSnapshot());
    // 同一首歌也可能补齐标题、歌手或封面，此时曲目代数和人数都不会改变。
    ref.listenManual(
        stationProvider.select((s) => s.status), (_, __) => flushSnapshot());
    if (!ios) {
      ref.listenManual(favoritesStatusProvider, (_, __) => flushSnapshot());
      await _ready();
    }
  }

  Future<void> _ready() async {
    final initial = await _channel.invokeMethod<String>('ready');
    if (initial != null) _connected = true;
    if (!_disposed) _open(initial);
  }

  void _open(Object? value) {
    final action = HomeAction.parse(value);
    if (action == null) return;
    Navigator.of(ref.context).popUntil((route) => route.isFirst);
    ref.read(appTabProvider.notifier).state = action.tab;
    if (action == HomeAction.play) onPlay();
    if (action == HomeAction.pause) {
      unawaited(ref.read(playbackProvider.notifier).pause());
    }
  }

  Future<void> _handle(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'attached':
        if (_connected) return;
        await _ready();
        if (!_disposed) await _publish(ref.read(homeSnapshotProvider));
      case 'open':
        _open(call.arguments);
      case 'refresh':
        await _publish(ref.read(homeSnapshotProvider));
      case 'pause':
        await ref.read(playbackProvider.notifier).pause();
      case 'play':
        onPlay();
      case 'favorite':
        final current = ref.read(stationProvider).status;
        final snapshot = ref.read(homeSnapshotProvider);
        if (_writing ||
            current?.current == null ||
            !snapshot.signedIn ||
            call.arguments != snapshot.key) {
          return;
        }
        _writing = true;
        try {
          await toggleCurrentFavorite(
              ref.context, ref, current!.station.id, current.current!);
        } finally {
          _writing = false;
          // 写入会使收藏状态失效。后台没有界面帧，主动触发重查，结果由订阅推送。
          if (!_disposed) ref.read(favoritesStatusProvider);
        }
    }
  }

  Future<void> _publish(HomeSnapshot snapshot) async {
    final revision = ++_revision;
    final wantsCover = await _channel.invokeMethod<bool>('publish', {
      'theme': snapshot.theme,
      'key': snapshot.key,
      'station': snapshot.station,
      'title': snapshot.title,
      'artist': snapshot.artist,
      'listeners': snapshot.listeners,
      'endMs': snapshot.endMs,
      'sleepUntilMs': snapshot.sleepUntilMs,
      'hasCover': snapshot.cover.isNotEmpty,
      'phase': snapshot.phase.name,
      'paused': snapshot.paused,
      'liked': snapshot.liked,
      'signedIn': snapshot.signedIn,
    });
    if (_disposed ||
        revision != _revision ||
        wantsCover != true ||
        snapshot.cover.isEmpty) {
      return;
    }
    final stream = ResizeImage(TrackCoverProvider(snapshot.cover),
            width: 192, height: 192, policy: ResizeImagePolicy.fit)
        .resolve(ImageConfiguration.empty);
    final frame = Completer<ImageInfo?>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      stream.removeListener(listener);
      frame.complete(info);
    }, onError: (Object error, StackTrace? stack) {
      stream.removeListener(listener);
      frame.complete(null);
    });
    stream.addListener(listener);
    final image = await frame.future;
    try {
      if (_disposed || revision != _revision) return;
      final bytes =
          await image?.image.toByteData(format: ui.ImageByteFormat.png);
      if (_disposed || revision != _revision) return;
      // 下载失败也通知桌面结束等待，避免一直保留上一首的封面。
      await _channel.invokeMethod<void>('cover', {
        'key': snapshot.key,
        'bytes':
            bytes?.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      });
    } finally {
      image?.dispose();
    }
  }

  @override
  void didChangePlatformBrightness() {
    if (!_disposed &&
        ref.read(settingsProvider).themeMode == ThemeMode.system) {
      unawaited(_publish(ref.read(homeSnapshotProvider)));
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _channel.setMethodCallHandler(null);
  }
}
