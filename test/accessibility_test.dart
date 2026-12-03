import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/core/state/station_provider.dart';
import 'package:thmr_app/features/large_screen/large_screen_controller.dart';
import 'package:thmr_app/features/mini/desktop_player_surface.dart';
import 'package:thmr_app/features/mini/mini_player.dart';
import 'package:thmr_app/shared/widgets/desktop_title_bar.dart';
import 'package:thmr_app/shared/widgets/persistent_tab_page.dart';
import 'package:thmr_app/shared/widgets/volume_slider.dart';
import 'package:thmr_app/core/theme/thmr_colors.dart';
import 'package:thmr_app/core/theme/thmr_focus_ring.dart';

void main() {
  testWidgets('hidden tab releases focus and cannot receive it again',
      (tester) async {
    final active = ValueNotifier(true);
    final focus = FocusNode();
    addTearDown(active.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (_, value, __) => PersistentTabPage(
              active: value, child: TextField(focusNode: focus))),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    active.value = false;
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    active.value = true;
    await tester.pumpAndSettle();
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mini mode excludes the retained main window from focus',
      (tester) async {
    final focus = FocusNode();
    final container = ProviderContainer();
    addTearDown(focus.dispose);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
            home: DesktopPlayerSurface(
                miniPlayer: const Text('mini'),
                child: Material(child: TextField(focusNode: focus))))));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    container.read(miniPlayerProvider.notifier).state = true;
    await tester.pumpAndSettle();
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('all caption buttons expose meaningful names', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: DesktopTitleBar(onMini: () {}))));
    for (final label in ['切换到迷你播放器', '最小化窗口', '最大化或还原窗口', '关闭窗口']) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    semantics.dispose();
  });

  testWidgets(
      'Linux and macOS title bar fits scaled content and hides in fullscreen',
      (tester) async {
    const content = ValueKey('desktop-window-content');
    tester.view.physicalSize = const Size(430, 660);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(miniPlayerProvider.notifier).state = true;
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: DesktopPlayerSurface(enableMiniPlayer: false, child: child!),
        ),
        home: const SizedBox.expand(key: content),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.byKey(content)).dy, DesktopTitleBar.height);
    for (final label in ['最小化窗口', '最大化或还原窗口', '关闭窗口']) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
    expect(find.bySemanticsLabel('切换到迷你播放器'), findsNothing);
    expect(tester.takeException(), isNull);

    final mode = container.read(largeScreenProvider.notifier);
    mode.nativeFullScreenChanged(true);
    await tester.pumpAndSettle();
    expect(find.byType(DesktopTitleBar), findsNothing);
    expect(tester.getTopLeft(find.byKey(content)).dy, 0);

    mode.nativeFullScreenChanged(false);
    await tester.pumpAndSettle();
    expect(find.byType(DesktopTitleBar), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(content)).dy, DesktopTitleBar.height);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.linux, TargetPlatform.macOS}));

  testWidgets('desktop caption dispatches its gestures and button actions',
      (tester) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    var maximized = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'isFullScreen' => false,
        'isMaximized' => maximized,
        'maximize' => maximized = true,
        'unmaximize' => maximized = false,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final semantics = tester.ensureSemantics();
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: DesktopTitleBar())));

    final title = tester.getCenter(find.text('东方音乐电台 THMR'));
    await tester.dragFrom(title, const Offset(60, 0),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(calls.last, 'startDragging');
    await tester.tapAt(title, kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(title, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(calls.sublist(calls.length - 2), ['isMaximized', 'maximize']);

    await tester.tap(find.bySemanticsLabel('最大化或还原窗口'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('最小化窗口'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('关闭窗口'));
    await tester.pumpAndSettle();
    expect(calls.sublist(calls.length - 4),
        ['isMaximized', 'unmaximize', 'minimize', 'close']);
    semantics.dispose();
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('volume has a visible focus state and handles keyboard repeat',
      (tester) async {
    var value = 50.0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (_, setState) => Center(
                    child: SizedBox(
                        width: 200,
                        child: VolumeSlider(
                            value: value,
                            onChanged: (v) => setState(() => value = v))))))));
    final ring = find.descendant(
        of: find.byType(VolumeSlider), matching: find.byType(ThmrFocusRing));
    expect(tester.widget<ThmrFocusRing>(ring).focused, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(tester.widget<ThmrFocusRing>(ring).focused, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(value, 60);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(value, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(value, 100);
  });

  testWidgets('mini playback and mute controls expose action names',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = kMiniWindowSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
            builder: (_, __) => const MiniPlayerWindow(
                stationState: StationUiState(), playbackState: PlaybackState()),
            home: const SizedBox.shrink())));
    expect(find.bySemanticsLabel('播放'), findsOneWidget);
    expect(find.bySemanticsLabel('静音'), findsOneWidget);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final preset
      in AccentTheme.values.where((theme) => theme != AccentTheme.reimu)) {
    for (final brightness in Brightness.values) {
      test('small accent and button text meet contrast in $preset $brightness',
          () {
        final tokens = ThmrTokens.resolve(preset, brightness).accessible();
        expect(ThmrColors.contrast(tokens.accent, tokens.solidPanel),
            greaterThanOrEqualTo(4.5));
        expect(ThmrColors.contrast(tokens.accent, tokens.onAccent),
            greaterThanOrEqualTo(4.5));
      });
    }
  }
}
