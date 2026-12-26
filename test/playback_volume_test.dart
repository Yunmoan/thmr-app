import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/core/player/shared_radio_stream.dart';

class _RecordingPlayer extends PlatformPlayer {
  _RecordingPlayer({this.decodeErrorOnOpen = false})
      : super(configuration: const PlayerConfiguration());

  final opened = <String>[];
  final bool decodeErrorOnOpen;
  int stops = 0;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add((playable as Media).uri);
    state = state.copyWith(
        playing: play, position: Duration.zero, completed: false);
    playingController.add(play);
    if (decodeErrorOnOpen) decodeError();
  }

  void updatePosition(Duration position) {
    state = state.copyWith(position: position);
    positionController.add(position);
  }

  void disconnect() => errorController.add('直播断开');

  void decodeError() => errorController.add('Error decoding audio.');

  void startBuffering() {
    state = state.copyWith(buffering: true);
    bufferingController.add(true);
  }

  void reachEnd() {
    state = state.copyWith(playing: false, completed: true, buffering: false);
    playingController.add(false);
    completedController.add(true);
    bufferingController.add(false);
  }

  @override
  Future<void> setVolume(double volume) async {
    state = state.copyWith(volume: volume);
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> stop() async {
    stops++;
    await pause();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const stream = 'https://radio.test/live';

  testWidgets('渐弱只调输出，取消和到期后恢复用户音量，截止时间保持不变', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(stream);
      await controller.setVolume(80);
      controller.setSleepTimer(const Duration(minutes: 1));
      final deadline = controller.state.sleepUntilMs;
      expect(deadline, isNotNull);
      await tester.pump(const Duration(seconds: 45));
      expect(controller.state.sleepUntilMs, deadline);
      expect(engine.state.volume, 40);
      expect(controller.state.volume, 80);
      await controller.setVolume(50);
      expect(engine.state.volume, 25);
      expect((await SharedPreferences.getInstance()).getDouble('volume'), 50);
      controller.setSleepTimer(Duration.zero);
      expect(controller.state.sleepUntilMs, isNull);
      expect(engine.state.volume, 50);
      controller.setSleepTimer(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(controller.state.userPaused, isTrue);
      expect(controller.state.sleepUntilMs, isNull);
      expect(engine.state.volume, 50);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('播完本曲遇到提前切歌会停止，普通定时不受切歌影响', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(stream);
      final end = DateTime.now().millisecondsSinceEpoch + 90000;
      controller.stopAfterTrack(end);
      controller.setSleepTimer(const Duration(minutes: 1));
      controller.trackChanged();
      expect(engine.stops, 0);
      controller.stopAfterTrack(end);
      controller.trackChanged();
      await tester.pump();
      expect(engine.stops, 1);
      expect(controller.state.sleepRemainingSec, 0);
      expect(controller.state.userPaused, isTrue);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('定时到期会终止缓冲和待执行的重连，保留音量和收听时长', (tester) async {
    SharedPreferences.setMockInitialValues({'volume': 42.0});
    final engine = _RecordingPlayer();
    final controller = PlaybackController(
      player: Player(platformPlayer: engine),
      streamUrl: () => stream,
    );
    try {
      await controller.tune(stream);
      await tester.pump();
      controller.setSleepTimer(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 2));
      expect(controller.state.sleepRemainingSec, 1);
      engine.startBuffering();
      engine.reachEnd();
      await tester.pump();
      expect(controller.state.phase, PlaybackPhase.buffering);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.state.sleepRemainingSec, 0);
      expect(controller.state.phase, PlaybackPhase.idle);
      expect(controller.state.userPaused, isTrue);
      expect(controller.state.listenedSec, greaterThanOrEqualTo(2));
      expect(controller.state.volume, 42);
      await tester.pump(const Duration(seconds: 10));
      expect(engine.opened, [stream]);
      expect(engine.stops, 1);
      await controller.playFromSystem();
      expect(engine.opened, [stream, stream]);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('重设和取消定时不会误停，暂停和换台期间倒计时继续', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(stream);
      controller.setSleepTimer(const Duration(seconds: 1));
      controller.setSleepTimer(const Duration(seconds: 4));
      await controller.pause();
      await tester.pump(const Duration(seconds: 2));
      expect(controller.state.sleepRemainingSec, 2);
      expect(engine.stops, 0);
      controller.setSleepTimer(Duration.zero);
      await controller.resume();
      await tester.pump(const Duration(seconds: 5));
      expect(engine.stops, 0);
      controller.setSleepTimer(const Duration(seconds: 2));
      await controller.switchStation();
      await tester.pump(const Duration(seconds: 3));
      await controller.updateStreamUrl('https://radio.test/other');
      expect(engine.opened, [stream, stream]);
      expect(controller.state.userPaused, isTrue);
      controller.setSleepTimer(const Duration(seconds: 1));
      await controller.stop();
      final stops = engine.stops;
      await tester.pump(const Duration(seconds: 2));
      expect(engine.stops, stops);
      expect(controller.state.sleepRemainingSec, 0);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('定时结束时断开移动端直播中继，并允许手动重新收听', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = _RecordingPlayer();
    final controller = PlaybackController(
      player: Player(platformPlayer: engine),
      streamUrl: () => stream,
    );
    try {
      await tester.runAsync(() => controller.tune(stream));
      await tester.pump();
      expect(sharedRadioStream.spectrumUri, isNotNull);
      controller.setSleepTimer(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 59));
      expect(engine.stops, 0);
      expect(controller.state.sleepRemainingSec, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(sharedRadioStream.spectrumUri, isNull);
      expect(engine.stops, 1);
      expect(controller.state.phase, PlaybackPhase.idle);
      await tester.runAsync(controller.playFromSystem);
      await tester.pump();
      expect(engine.opened, hasLength(2));
      expect(controller.state.sleepRemainingSec, 0);
      expect(controller.state.userPaused, isFalse);
    } finally {
      controller.dispose();
      await engine.dispose();
      await tester.runAsync(sharedRadioStream.dispose);
    }
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('重连期间点击取消连接会停止重试', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(stream);
      await tester.pump();
      engine.disconnect();
      await tester.pump();
      expect(controller.state.phase, PlaybackPhase.reconnecting);
      await controller.toggle(stream);
      await tester.pump(const Duration(seconds: 4));
      expect(engine.opened, [stream]);
      expect(controller.state.userPaused, isTrue);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    test(
        '$platform playback supplies the shared radio stream to the spectrum decoder',
        () async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(sharedRadioStream.dispose);
      final engine = _RecordingPlayer();
      addTearDown(engine.dispose);
      final controller =
          PlaybackController(player: Player(platformPlayer: engine));
      addTearDown(controller.dispose);
      await controller.tune('https://radio.test/radio/touhou/320k');
      final playerUri = Uri.parse(engine.opened.single);
      final spectrumUri = sharedRadioStream.spectrumUri!;
      expect(playerUri.host, '127.0.0.1');
      expect(playerUri.pathSegments.first, 'play');
      expect(spectrumUri.pathSegments.first, 'spectrum');
      expect(playerUri.pathSegments.last, spectrumUri.pathSegments.last);
      await controller.pause();
      expect(sharedRadioStream.spectrumUri, isNull);
      await controller.playFromSystem();
      expect(sharedRadioStream.spectrumUri, isNotNull);
      expect(sharedRadioStream.spectrumUri, isNot(spectrumUri));
      expect(engine.opened, hasLength(2));
    });
  }

  test('muting restores the previous nonzero volume', () {
    var state = const PlaybackState().copyWith(volume: 70);
    state = state.copyWith(volume: state.volumeAfterMuteToggle);
    expect(state.volume, 0);
    expect(state.lastAudibleVolume, 70);

    state = state.copyWith(volume: state.volumeAfterMuteToggle);
    expect(state.volume, 70);

    state = state.copyWith(volume: 35);
    state = state.copyWith(volume: state.volumeAfterMuteToggle);
    expect(state.volumeAfterMuteToggle, 35);
  });

  test('track search text includes available fields only', () {
    expect(
      trackSearchText(title: '曲名', artist: '艺术家'),
      '曲名 - 艺术家',
    );
    expect(
      trackSearchText(title: ' 曲名 ', artist: '', album: ' 专辑 '),
      '曲名 · 专辑',
    );
  });

  test('channel changes continue active playback and preserve a manual pause',
      () async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const first = 'https://radio.test/radio/touhou/320k';
    const second = 'https://radio.test/radio/touhou-curated/128k';
    final engine = _RecordingPlayer();
    addTearDown(engine.dispose);
    var selectedUrl = first;
    final controller = PlaybackController(
      streamUrl: () => selectedUrl,
      player: Player(platformPlayer: engine),
    );
    addTearDown(controller.dispose);

    await controller.tune(first);
    await controller.switchStation();
    await controller.switchStation();
    expect(engine.stops, 1);
    expect(controller.state.phase, PlaybackPhase.connecting);
    selectedUrl = second;
    await controller.updateStreamUrl(second);
    expect(engine.opened, [first, second]);

    await controller.pause();
    await controller.switchStation();
    selectedUrl = first;
    await controller.updateStreamUrl(first);
    expect(controller.state.userPaused, isTrue);
    expect(engine.opened, [first, second]);
    await controller.playFromSystem();
    expect(engine.opened, [first, second, first]);
  });

  testWidgets(
      'a track-boundary decode log leaves a progressing stream connected',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const url = 'https://radio.test/radio/touhou/320k';
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(url);
      await tester.pump();
      engine.updatePosition(const Duration(seconds: 10));
      engine.decodeError();
      await tester.pump();
      expect(controller.state.phase, PlaybackPhase.online);
      expect(controller.state.error, isNull);

      await tester.pump(const Duration(seconds: 1));
      engine.updatePosition(const Duration(seconds: 11));
      await tester.pump(const Duration(seconds: 4));
      expect(controller.state.phase, PlaybackPhase.online);
      expect(controller.state.error, isNull);
      expect(engine.opened, [url]);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a live stream ending during buffering reconnects once',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const url = 'https://radio.test/radio/touhou/320k';
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(url);
      await tester.pump();
      engine.startBuffering();
      await tester.pump();
      expect(controller.state.phase, PlaybackPhase.buffering);
      engine.reachEnd();
      await tester.pump();
      await tester.pump(const Duration(seconds: 9));
      expect(engine.opened, [url, url]);
      expect(controller.state.phase, PlaybackPhase.online);

      engine.startBuffering();
      await tester.pump();
      engine.reachEnd();
      await tester.pump();
      await controller.pause();
      await tester.pump(const Duration(seconds: 9));
      expect(engine.opened, [url, url]);
      expect(controller.state.userPaused, isTrue);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a stalled decoder reconnects with a bounded number of attempts',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const url = 'https://radio.test/radio/touhou/320k';
    final engine = _RecordingPlayer(decodeErrorOnOpen: true);
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(url);
      await tester.pump();
      for (var attempt = 0; attempt < 4; attempt++) {
        for (var duplicate = 0; duplicate < 6; duplicate++) {
          engine.decodeError();
        }
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(controller.state.phase, PlaybackPhase.reconnecting);
        expect(controller.state.error, contains('正在重新连接'));
        await tester.pump(const Duration(seconds: 1));
        expect(engine.opened, hasLength(attempt + 2));
      }
      await tester.pump(const Duration(seconds: 2));
      expect(controller.state.phase, PlaybackPhase.idle);
      expect(controller.state.error, contains('请稍后手动重试'));
      await tester.pump(const Duration(seconds: 10));
      expect(engine.opened, List.filled(5, url));
      expect(engine.stops, 1);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('changing stream or pausing cancels a pending decode check',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const first = 'https://radio.test/radio/touhou/320k';
    const second = 'https://radio.test/radio/touhou-curated/128k';
    final engine = _RecordingPlayer();
    final controller =
        PlaybackController(player: Player(platformPlayer: engine));
    try {
      await controller.tune(first);
      engine.decodeError();
      await tester.pump();
      await controller.switchStation();
      await controller.updateStreamUrl(second);
      await tester.pump(const Duration(seconds: 4));
      expect(controller.state.phase, PlaybackPhase.online);
      expect(controller.state.error, isNull);

      engine.decodeError();
      await tester.pump();
      await controller.pause();
      await tester.pump(const Duration(seconds: 4));
      expect(controller.state.userPaused, isTrue);
      expect(controller.state.error, isNull);
      expect(engine.opened, [first, second]);
    } finally {
      controller.dispose();
      await engine.dispose();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
