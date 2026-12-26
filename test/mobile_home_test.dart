import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/api/radio_api.dart';
import 'package:thmr_app/core/api/thmr_api.dart';
import 'package:thmr_app/core/input/app_commands.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/core/state/app_providers.dart';
import 'package:thmr_app/core/state/auth_provider.dart';
import 'package:thmr_app/core/state/radio_source_provider.dart';
import 'package:thmr_app/core/state/station_provider.dart';
import 'package:thmr_app/core/theme/thmr_theme.dart';
import 'package:thmr_app/features/account/account_screen.dart';
import 'package:thmr_app/features/shell/mobile_home.dart';

class _Playback extends StateNotifier<PlaybackState>
    implements PlaybackController {
  _Playback() : super(const PlaybackState());

  void change(PlaybackPhase phase) => state = PlaybackState(phase: phase);

  void sleep(int remaining) => state =
      state.copyWith(sleepRemainingSec: remaining, sleepUntilMs: 1800000000000);

  @override
  Future<void> pause() async {
    state = const PlaybackState(userPaused: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Station extends StateNotifier<StationUiState> implements StationPoller {
  _Station() : super(const StationUiState());

  @override
  Future<void> refresh() async {
    changeListeners(42);
  }

  void changeListeners(int count, {String title = '下一首'}) {
    state = StationUiState(
        trackGeneration: 1,
        status: StationStatus.fromJson({
          'station': {'id': 'test', 'name': '测试电台'},
          'totals': {'listeners': count},
          'current': {'trackId': 'two', 'title': title, 'artist': '歌手'},
        }));
  }
}

class _Auth extends StateNotifier<AuthState> implements AuthController {
  _Auth({ThmrUser? user}) : super(AuthState(initialized: true, user: user));

  @override
  final _FavoriteApi api = _FavoriteApi();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FavoriteApi implements ThmrApi {
  var liked = true;
  var writes = 0;

  @override
  Future<void> removeItem(String cid, String itemId) async {
    writes++;
    liked = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host extends ConsumerStatefulWidget {
  const _Host(this.play);
  final VoidCallback play;

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host> {
  late final home = MobileHome(ref, widget.play);

  @override
  void initState() {
    super.initState();
    home.start();
  }

  @override
  void dispose() {
    home.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text('tab ${ref.watch(appTabProvider)}');
}

void main() {
  const channel = MethodChannel('thmr/home');
  const codec = StandardMethodCodec();
  const HomeSnapshot snapshot = (
    theme: 'theme-data',
    key: 'main/123/456',
    title: '测试曲目',
    artist: '测试作者',
    listeners: 27,
    endMs: 12345,
    sleepUntilMs: 67890,
    station: 'THMR',
    cover: 'https://example.invalid/cover?token=private',
    phase: PlaybackPhase.online,
    paused: false,
    liked: false,
    signedIn: false,
  );

  test('桌面复用每个角色的立绘、纸面渐变和明暗配色', () {
    for (final accent in AccentTheme.values) {
      for (final mode in ThemeMode.values) {
        final theme = jsonDecode(homeTheme(accent, mode));
        expect(theme['mode'], mode.name);
        for (final brightness in Brightness.values) {
          final tokens = ThmrTheme.tokens(accent, brightness);
          final palette = theme[brightness.name];
          expect(theme['art'], tokens.illustration);
          expect(palette['paper'], tokens.pageBg.toARGB32());
          expect(palette['accent'], tokens.accent.toARGB32());
          expect(palette['wash'],
              tokens.pageGradient.colors.map((c) => c.toARGB32()));
          expect(palette['wash'], hasLength(3));
        }
      }
    }
  });

  testWidgets('冷启动只执行一次收听，热启动切页不触发播放，桌面不接收封面地址', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final publications = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') return 'play';
      if (call.method == 'publish') publications.add(call.arguments as Map);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var played = 0;
    final data = StateProvider<HomeSnapshot>((ref) => snapshot);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        homeSnapshotProvider.overrideWith((ref) => ref.watch(data)),
        playbackProvider.overrideWith((ref) => _Playback()),
        stationProvider.overrideWith((ref) => _Station()),
      ],
      child: MaterialApp(home: _Host(() => played++)),
    ));
    await tester.pumpAndSettle();
    expect(played, 1);
    expect(publications.single['title'], snapshot.title);
    expect(publications.single['theme'], snapshot.theme);
    expect(publications.single['listeners'], 27);
    expect(publications.single['sleepUntilMs'], 67890);
    expect(publications.single['endMs'], 12345);
    expect(publications.single['hasCover'], isTrue);
    expect(publications.single.toString(), isNot(contains('private')));
    final container =
        ProviderScope.containerOf(tester.element(find.byType(_Host)));
    container.read(data.notifier).state = snapshot;
    await tester.pump();
    expect(publications, hasLength(1));
    for (final entry in {
      'collections': 2,
      'account': 3,
      'library': 1,
      'invalid': 1,
      'listen': 0,
      'pause': 0
    }.entries) {
      await messenger.handlePlatformMessage(channel.name,
          codec.encodeMethodCall(MethodCall('open', entry.key)), (_) {});
      await tester.pumpAndSettle();
      expect(find.text('tab ${entry.value}'), findsOneWidget);
    }
    expect(played, 1);
    expect(container.read(playbackProvider).userPaused, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('iOS 冷启动暂停且只在定时截止时间变化时发布，不同步听众信息', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    final updates = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') return 'pause';
      if (call.method == 'publish') updates.add(call.arguments as Map);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final playback = _Playback();
    final station = _Station()..changeListeners(50);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playbackProvider.overrideWith((ref) => playback),
        stationProvider.overrideWith((ref) => station),
        radioApiProvider
            .overrideWithValue(RadioApi(baseUrl: 'https://radio.invalid')),
      ],
      child: MaterialApp(home: _Host(() => fail('不应播放'))),
    ));
    await tester.pumpAndSettle();
    expect(updates.single['paused'], isTrue);
    expect(updates.single['listeners'], isNull);
    playback.sleep(600);
    await tester.pump();
    expect(updates.last['sleepUntilMs'], 1800000000000);
    playback.sleep(599);
    station.changeListeners(51);
    await tester.pumpAndSettle();
    expect(updates, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('没有界面帧时，桌面播放和暂停也会推送真实播放状态', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    final updates = <(String, bool)>[];
    final titles = <String>[];
    final counts = <int?>[];
    final keys = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') return '';
      if (call.method == 'publish') {
        final values = call.arguments as Map;
        titles.add(values['title'] as String);
        counts.add(values['listeners'] as int?);
        keys.add(values['key'] as String);
        updates.add((values['phase'] as String, values['paused'] as bool));
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final playback = _Playback();
    final station = _Station();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playbackProvider.overrideWith((ref) => playback),
        stationProvider.overrideWith((ref) => station),
        radioApiProvider
            .overrideWithValue(RadioApi(baseUrl: 'https://radio.invalid')),
        authProvider.overrideWith((ref) => _Auth()),
        favoritesStatusProvider.overrideWith((ref) async =>
            const FavoritesStatus(
                favorited: false,
                itemId: null,
                collectionId: null,
                collections: [])),
      ],
      child: MaterialApp(
          home: _Host(() => playback.change(PlaybackPhase.connecting))),
    ));
    await tester.pumpAndSettle();
    expect(updates.last, ('idle', false));
    expect(counts.last, isNull);
    updates.clear();

    // 模拟应用退到桌面，只处理平台消息和微任务，不调用 pump。
    Future<void> tap(String method) async {
      await messenger.handlePlatformMessage(
          channel.name, codec.encodeMethodCall(MethodCall(method)), (_) {});
      await tester.idle();
    }

    await tap('play');
    expect(updates, [('connecting', false)]);
    playback.change(PlaybackPhase.buffering);
    await tester.idle();
    playback.change(PlaybackPhase.online);
    await tester.idle();
    expect(updates,
        [('connecting', false), ('buffering', false), ('online', false)]);
    await station.refresh();
    await tester.idle();
    expect(titles.last, '下一首');
    expect(counts.last, 42);
    final key = keys.last;
    station.changeListeners(0);
    await tester.idle();
    expect(counts.last, 0);
    expect(keys.last, key);
    station.changeListeners(0);
    await tester.idle();
    // 电台可能在曲目和人数不变时补齐元数据，重复轮询不应重复推送。
    station.changeListeners(0, title: '更正后的曲名');
    await tester.idle();
    expect(titles.last, '更正后的曲名');
    expect(keys.last, key);
    station.changeListeners(0, title: '更正后的曲名');
    await tester.idle();
    await tap('pause');
    expect(updates.last, ('idle', true));
    await tester.pumpAndSettle();
    expect(updates, hasLength(7));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('后台忽略过期收藏按钮，取消收藏后不等下一次轮询就更新桌面', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final auth = _Auth(user: ThmrUser.fromJson({'id': 'test-user'}));
    final station = _Station();
    await station.refresh();
    final messenger = tester.binding.defaultBinaryMessenger;
    final updates = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') return '';
      if (call.method == 'publish') updates.add(call.arguments as Map);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playbackProvider.overrideWith((ref) => _Playback()),
        stationProvider.overrideWith((ref) => station),
        radioApiProvider
            .overrideWithValue(RadioApi(baseUrl: 'https://radio.invalid')),
        authProvider.overrideWith((ref) => auth),
        favoritesStatusProvider.overrideWith((ref) async => FavoritesStatus(
              favorited: auth.api.liked,
              itemId: 'item',
              collectionId: 'folder',
              collections: const [],
            )),
      ],
      child: MaterialApp(home: _Host(() {})),
    ));
    await tester.pumpAndSettle();
    expect(updates.last['liked'], isTrue);

    Future<void> favorite(String key) async {
      await messenger.handlePlatformMessage(channel.name,
          codec.encodeMethodCall(MethodCall('favorite', key)), (_) {});
      await tester.idle();
    }

    await favorite('stale');
    expect(auth.api.writes, 0);
    await favorite(updates.last['key'] as String);
    expect(auth.api.writes, 1);
    expect(updates.last['liked'], isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> showSettings(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
            theme: ThmrTheme.light(),
            home: const Scaffold(body: AccountScreen()))));
    await tester.pumpAndSettle();
  }

  testWidgets('Android 设置直接请求添加，桌面拒绝或调用失败时显示手动步骤', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pinWidget');
      requests++;
      if (requests == 3) throw PlatformException(code: 'unavailable');
      return requests == 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await showSettings(tester);
    final entry = find.text('添加桌面小组件');
    await tester.scrollUntilVisible(entry, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('查看步骤'));
    await tester.pumpAndSettle();
    expect(find.textContaining('THMR · 正在放送'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.textContaining('THMR · 正在放送'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
    }
    expect(requests, 3);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS 设置不显示 Android 小组件入口', (tester) async {
    await showSettings(tester);
    await tester.scrollUntilVisible(find.text('播放与网络'), 150,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('添加桌面小组件'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  test('不接受未声明的桌面操作', () {
    for (final value in [null, 1, 'favorite', 'pause/other', 'play/other']) {
      expect(HomeAction.parse(value), isNull);
    }
  });
}
