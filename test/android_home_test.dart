import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thmr_app/core/input/app_commands.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/features/shell/android_home.dart';

class _Host extends ConsumerStatefulWidget {
  const _Host(this.play);
  final VoidCallback play;

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host> {
  late final home = AndroidHome(ref, widget.play);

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
    key: 'main/123/456',
    title: '测试曲目',
    artist: '测试作者',
    station: 'THMR',
    cover: 'https://example.invalid/cover?token=private',
    phase: PlaybackPhase.online,
    paused: false,
    liked: false,
    signedIn: false,
  );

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
      overrides: [homeSnapshotProvider.overrideWith((ref) => ref.watch(data))],
      child: MaterialApp(home: _Host(() => played++)),
    ));
    await tester.pumpAndSettle();
    expect(played, 1);
    expect(publications.single['title'], snapshot.title);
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
      'listen': 0
    }.entries) {
      await messenger.handlePlatformMessage(channel.name,
          codec.encodeMethodCall(MethodCall('open', entry.key)), (_) {});
      await tester.pumpAndSettle();
      expect(find.text('tab ${entry.value}'), findsOneWidget);
    }
    expect(played, 1);
    await tester.pumpWidget(const SizedBox());
  });

  test('不接受未声明的桌面操作', () {
    for (final value in [null, 1, 'favorite', 'pause', 'play/other']) {
      expect(HomeAction.parse(value), isNull);
    }
  });
}
