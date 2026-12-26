import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/core/state/settings_provider.dart';
import 'package:thmr_app/core/state/station_provider.dart';
import 'package:thmr_app/core/theme/thmr_theme.dart';
import 'package:thmr_app/features/listen/widgets/bitrate_row.dart';
import 'package:thmr_app/features/listen/widgets/now_playing_panel.dart';
import 'package:thmr_app/features/listen/widgets/queue_strip.dart';
import 'package:thmr_app/features/listen/widgets/channel_loading_skeleton.dart';
import 'package:thmr_app/features/listen/widgets/sleep_timer_button.dart';
import 'package:thmr_app/shared/widgets/player_panel_layout.dart';

final status = StationStatus.fromJson({
  'station': {
    'id': 'test',
    'name': '电台',
    'bitrates': [
      for (final rate in [320, 128, 96])
        {'id': '${rate}k', 'bitrateKbps': rate, 'enabled': true},
    ]
  },
  'current': {'trackId': 'one', 'title': '曲目', 'artist': '歌手'},
  'queue': [
    for (var i = 0; i < 6; i++) {'trackId': '$i', 'title': '曲目 $i'}
  ],
});

class _Station extends StateNotifier<StationUiState> implements StationPoller {
  _Station() : super(StationUiState(status: status, initialLoading: false));
  @override
  Future<void> refresh() async {}
}

class _Playback extends StateNotifier<PlaybackState>
    implements PlaybackController {
  _Playback() : super(const PlaybackState());
  int toggles = 0;

  @override
  void setSleepTimer(Duration duration) {
    state = state.copyWith(sleepRemainingSec: duration.inSeconds);
  }

  @override
  Future<void> toggle(String? streamUrl) async {
    toggles++;
  }

  void setPhase(PlaybackPhase phase) {
    state = state.copyWith(phase: phase, listenedSec: 36001);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('小屏播放条在大字和长时间收听时保留图标、频谱和计时', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final playback = _Playback();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        stationProvider.overrideWith((ref) => _Station()),
        playbackProvider.overrideWith((ref) => playback),
        streamUrlProvider.overrideWithValue('https://radio.test/live'),
      ],
      child: MaterialApp(
        theme: ThmrTheme.light(),
        home: Scaffold(
            body: MediaQuery(
          data: const MediaQueryData(
              textScaler: TextScaler.linear(2), disableAnimations: true),
          child: SingleChildScrollView(
            child: SizedBox(width: 320, child: NowPlayingPanel(status: status)),
          ),
        )),
      ),
    ));
    await tester.pumpAndSettle();
    for (final (phase, icon) in [
      (PlaybackPhase.idle, Icons.play_arrow_rounded),
      (PlaybackPhase.connecting, Icons.close_rounded),
      (PlaybackPhase.online, Icons.pause_rounded),
    ]) {
      playback.setPhase(phase);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final bar = find
          .ancestor(of: find.byIcon(icon), matching: find.byType(InkWell))
          .first;
      final waveform = tester.getRect(find.byType(AudioStrip));
      final disc =
          tester.getRect(find.byKey(const ValueKey('mobile-play-disc')));
      expect(disc.size, Size.square(waveform.height));
      expect(disc.center.dy, waveform.center.dy);
      expect(waveform.left, greaterThan(disc.right));
      expect(waveform.center.dy, closeTo(tester.getCenter(bar).dy, 1));
      final time = tester.getRect(find.text('600:01'));
      expect(tester.getRect(bar).contains(time.center), isTrue);
      for (final point in [
        disc.center,
        waveform.center,
        Offset((waveform.right + time.left) / 2, time.center.dy),
        time.center,
      ]) {
        final before = playback.toggles;
        await tester.tapAt(point);
        await tester.pump();
        expect(playback.toggles, before + 1);
      }
      expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byType(AudioStrip)).width, greaterThan(0));
      expect(tester.takeException(), isNull);
    }
    final beforeVolume = playback.toggles;
    await tester.tap(find.byTooltip('音量 100%'));
    await tester.pumpAndSettle();
    expect(playback.toggles, beforeVolume);
    expect(find.text('播放音量'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(375, 800), const Size(667, 375)]) {
    testWidgets('queue fits portrait and landscape with large text at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
          theme: ThmrTheme.dark(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!),
          home: Scaffold(
              body: SingleChildScrollView(child: QueueStrip(status: status)))));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ListView)).height, greaterThan(92));
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 375.0, 950.0, 1100.0]) {
    testWidgets('loading player keeps its loaded height at $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final wide = width >= 980;
      Widget app(Widget body) => ProviderScope(
              overrides: [
                stationProvider.overrideWith((ref) => _Station()),
                playbackProvider.overrideWith((ref) => _Playback()),
              ],
              child: MaterialApp(
                  theme: ThmrTheme.dark(), home: Scaffold(body: body)));
      await tester.pumpWidget(
          app(ChannelLoadingSkeleton(switching: false, wide: wide)));
      await tester.pumpAndSettle();
      final placeholder =
          tester.getSize(find.byKey(const ValueKey('skeleton-player')));
      await tester.pumpWidget(app(Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: wide ? width - 346 : width,
            child: NowPlayingPanel(status: status, inlineBitrate: !wide),
          ))));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(PlayerPanelLayout)).height,
          closeTo(placeholder.height, 1));
      final actions = tester.getRect(find.byType(TrackActionRow));
      final play = tester.getRect(find.byIcon(Icons.play_arrow_rounded));
      if (wide) {
        expect(play.bottom, lessThan(actions.top));
      } else {
        expect(actions.bottom, lessThan(play.top));
        expect(find.byTooltip('复制信息'), findsOneWidget);
        expect(find.byTooltip('收藏'), findsOneWidget);
        if (width >= 375) expect(actions.height, lessThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('指定关闭时间按本地日期跨天和跨年', () {
    final now = DateTime(2026, 12, 31, 21, 40, 12);
    expect(nextSleepTime(now, const TimeOfDay(hour: 22, minute: 0)),
        DateTime(2026, 12, 31, 22));
    expect(nextSleepTime(now, const TimeOfDay(hour: 1, minute: 30)),
        DateTime(2027, 1, 1, 1, 30));
  });

  testWidgets('小屏上可以预设、自定义、取消定时，且不会触发播放', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final playback = _Playback();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        stationProvider.overrideWith((ref) => _Station()),
        playbackProvider.overrideWith((ref) => playback),
      ],
      child: MaterialApp(
        theme: ThmrTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(width: 320, child: NowPlayingPanel(status: status)),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('定时关闭'));
    await tap(find.text('30 分钟后停止播放'));
    await tap(find.text('30:00'));
    await tap(find.text('自定义时长…'));
    await tester.enterText(find.byType(TextField), '181');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.enterText(find.byType(TextField), '7');
    await tester.pump();
    await tap(find.text('开始定时'));
    await tap(find.text('07:00'));
    await tap(find.text('取消定时'));
    expect(find.byTooltip('定时关闭'), findsOneWidget);
    expect(playback.toggles, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机端操作可点击，音量弹层和码率选择保持可用', (tester) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
        overrides: [
          stationProvider.overrideWith((ref) => _Station()),
          playbackProvider.overrideWith((ref) => _Playback()),
        ],
        child: MaterialApp(
            theme: ThmrTheme.dark(),
            home: Scaffold(body: NowPlayingPanel(status: status)))));
    await tester.pumpAndSettle();
    final divider = tester.getRect(find.byType(Divider).last);
    final quality = tester.getRect(find.byType(BitrateRow));
    expect(quality.top - divider.bottom, greaterThanOrEqualTo(12));
    expect(
        tester.getRect(find.text('歌手')).top -
            tester.getRect(find.text('曲目')).bottom,
        closeTo(6, 1));
    for (final label in ['收藏', '反馈', '详情', '复制信息']) {
      expect(find.byTooltip(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byTooltip('音量 100%'));
    await tester.pumpAndSettle();
    expect(find.text('播放音量'), findsOneWidget);
    Navigator.pop(tester.element(find.text('播放音量')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('96k'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
        tester.element(find.byType(BitrateRow)),
        listen: false);
    expect(container.read(settingsProvider).bitrateFor('test'), '96k');
    expect(tester.takeException(), isNull);
  });

  testWidgets('queue accepts vertical and horizontal wheels and releases edges',
      (tester) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final page = ScrollController();
    addTearDown(page.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThmrTheme.dark(),
        home: Scaffold(
            body: ListView(controller: page, children: [
          QueueStrip(status: status),
          const SizedBox(height: 1600),
        ]))));
    await tester.pumpAndSettle();
    final strip = find.descendant(
        of: find.byType(QueueStrip), matching: find.byType(ListView));
    final cards = tester.widget<ListView>(strip);
    final scrollable = tester.state<ScrollableState>(
        find.descendant(of: strip, matching: find.byType(Scrollable)));
    final position = tester.getCenter(strip);
    Future<void> wheel(Offset delta) async {
      await tester.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: delta));
      await tester.pumpAndSettle();
    }

    await wheel(const Offset(0, 100));
    expect(scrollable.position.pixels, 100);
    expect(page.offset, 0);
    await wheel(const Offset(80, 0));
    expect(scrollable.position.pixels, 180);
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await wheel(const Offset(0, 100));
    expect(page.offset, 100);
    expect(cards.scrollDirection, Axis.horizontal);
    expect(tester.takeException(), isNull);
  });
}
