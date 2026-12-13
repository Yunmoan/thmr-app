import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/platform/mobile_presentation.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/core/state/station_provider.dart';
import 'package:thmr_app/core/theme/thmr_theme.dart';
import 'package:thmr_app/shared/widgets/focus_outline.dart';
import 'package:thmr_app/shared/widgets/ios_liquid_glass_dock.dart';
import 'package:thmr_app/shared/widgets/thmr_menu.dart';

class _StationStub extends StateNotifier<StationUiState>
    implements StationPoller {
  _StationStub()
      : super(const StationUiState(
          initialLoading: false,
          status: StationStatus(
            station: StationInfo(
              id: 'touhou',
              name: '东方综合频道',
              enabled: true,
              public: null,
              streamAuthEnabled: false,
              bitrates: [],
            ),
            listeners: 12,
            uniqueIps: 10,
            current: CurrentTrack(
              trackId: 't1',
              title: '亡き王女の為のセプテット',
              artist: 'ZUN',
              coverUrl: '',
              startedAtMs: 0,
              expectedEndMs: 0,
              positionSec: 0,
              durationSec: 240,
            ),
            previous: null,
            queue: [],
          ),
        ));

  @override
  Future<void> refresh() async {}
}

class _PlaybackStub extends StateNotifier<PlaybackState>
    implements PlaybackController {
  _PlaybackStub([PlaybackPhase phase = PlaybackPhase.online])
      : super(PlaybackState(phase: phase));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const presentationChannel = MethodChannel('thmr/mobile_presentation');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(presentationChannel, null);
  });

  testWidgets('iOS 26 能力检测正确读取原生 supportsLiquidGlass 结果', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(presentationChannel, (call) async {
      if (call.method == 'supportsLiquidGlass') return true;
      return null;
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final supported =
        await container.read(iosLiquidGlassSupportedProvider.future);
    expect(supported, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('IosLiquidGlassDock 向原生 UiKitView 传递完整状态参数', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        stationProvider.overrideWith((ref) => _StationStub()),
        playbackProvider.overrideWith((ref) => _PlaybackStub()),
      ],
      child: MaterialApp(
        theme: ThmrTheme.light(),
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: IosLiquidGlassDock(
            labels: const ['收听', '曲库', '收藏', '我的'],
            selectedIndex: 1,
            showPlayer: true,
            onSelectTab: (_) {},
            onOpenPlayer: () {},
          ),
        ),
      ),
    ));
    await tester.pump();

    final view = tester.widget<UiKitView>(
      find.byKey(const ValueKey('ios-liquid-glass-dock')),
    );
    expect(view.viewType, IosLiquidGlassDock.viewType);
    final params = view.creationParams as Map<Object?, Object?>;
    expect(params['labels'], ['收听', '曲库', '收藏', '我的']);
    expect(params['selectedIndex'], 1);
    expect(params['showPlayer'], isTrue);
    expect(params['trackTitle'], '亡き王女の為のセプテット');
    expect(params['trackArtist'], 'ZUN');
    expect(params['playing'], isTrue);
    expect(params['busy'], isFalse);
    expect(params['isDark'], isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('ThmrMenuButton 在 iOS 26 启用时调用原生液态玻璃菜单并回传选择结果',
      (tester) async {
    Map<Object?, Object?>? sentArgs;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(presentationChannel, (call) async {
      if (call.method == 'showNativeMenu') {
        sentArgs = call.arguments as Map<Object?, Object?>?;
        return 1;
      }
      return null;
    });

    String? selected;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        iosLiquidGlassSupportedProvider.overrideWith((ref) async => true),
        iosIsPadProvider.overrideWith((ref) async => false),
      ],
      child: MaterialApp(
        theme: ThmrTheme.light(),
        home: Scaffold(
          body: Center(
            child: ThmrMenuButton<String>(
              tooltip: '播放码率',
              initialValue: '128k',
              onSelected: (value) => selected = value,
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: '128k',
                  child: AncestorFocusOutline(child: Text('128 kbps')),
                ),
                PopupMenuItem(
                  value: '320k',
                  child: AncestorFocusOutline(child: Text('320 kbps')),
                ),
              ],
              child: const Text('选择码率'),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择码率'));
    await tester.pumpAndSettle();

    expect(selected, '320k');
    expect(sentArgs, isNotNull);
    expect(sentArgs!['title'], '播放码率');
    expect(sentArgs!['usePopover'], isFalse);
    final items = sentArgs!['items'] as List<Object?>;
    expect(items.length, 2);
    final first = items[0] as Map<Object?, Object?>;
    final second = items[1] as Map<Object?, Object?>;
    expect(first['label'], '128 kbps');
    expect(first['selected'], isTrue);
    expect(second['label'], '320 kbps');
    expect(second['selected'], isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('ThmrMenuButton 在非 iOS 26 环境下回退到 Flutter 底部菜单', (tester) async {
    var nativeCalled = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(presentationChannel, (call) async {
      if (call.method == 'showNativeMenu') {
        nativeCalled = true;
      }
      return null;
    });

    String? selected;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        iosLiquidGlassSupportedProvider.overrideWith((ref) async => false),
        iosIsPadProvider.overrideWith((ref) async => false),
      ],
      child: MaterialApp(
        theme: ThmrTheme.light(),
        home: Scaffold(
          body: Center(
            child: ThmrMenuButton<String>(
              tooltip: '播放码率',
              initialValue: '128k',
              onSelected: (value) => selected = value,
              itemBuilder: (_) => const [
                PopupMenuItem(value: '128k', child: Text('128 kbps')),
                PopupMenuItem(value: '320k', child: Text('320 kbps')),
              ],
              child: const Text('选择码率'),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择码率'));
    await tester.pumpAndSettle();

    expect(nativeCalled, isFalse);
    expect(find.text('320 kbps'), findsOneWidget);
    await tester.tap(find.text('320 kbps'));
    await tester.pumpAndSettle();
    expect(selected, '320k');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
