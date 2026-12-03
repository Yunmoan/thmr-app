import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/desktop_window_mode.dart';
import '../../shared/widgets/desktop_title_bar.dart';
import '../../shared/widgets/thmr_background.dart';
import 'mini_player.dart';
import '../large_screen/large_screen_controller.dart';

/// 桌面窗口共用自绘标题栏。支持迷你播放器时保留主界面的尺寸和滚动位置。
class DesktopPlayerSurface extends ConsumerStatefulWidget {
  const DesktopPlayerSurface({
    super.key,
    required this.child,
    this.enableMiniPlayer = true,
    this.miniPlayer = const MiniPlayerWindow(),
  });

  final Widget child;
  final bool enableMiniPlayer;
  final Widget miniPlayer;

  @override
  ConsumerState<DesktopPlayerSurface> createState() =>
      _DesktopPlayerSurfaceState();
}

class _DesktopPlayerSurfaceState extends ConsumerState<DesktopPlayerSurface> {
  Size? _mainContentSize;

  @override
  Widget build(BuildContext context) {
    final mini = widget.enableMiniPlayer && ref.watch(miniPlayerProvider);
    final transition = ref.watch(desktopWindowTransitionProvider);
    final miniBusy = transition == DesktopWindowTransition.miniPlayer;
    final (large, fullScreen, inPlace) = ref.watch(largeScreenProvider
        .select((s) => (s.active, s.fullScreen, s.switchingInPlace)));
    final showOrdinary = !mini && (!large || inPlace);
    final titleBar = showOrdinary && !fullScreen
        ? Align(
            key: const ValueKey('desktop-title-bar'),
            alignment: Alignment.topCenter,
            child: ExcludeFocus(
              excluding: transition != null,
              child: IgnorePointer(
                ignoring: transition != null,
                child: DesktopTitleBar(
                  onMini: widget.enableMiniPlayer
                      ? () =>
                          enterMiniMode(ref, MediaQuery.textScalerOf(context))
                      : null,
                ),
              ),
            ),
          )
        : null;
    return ExcludeFocus(
      excluding: miniBusy,
      child: IgnorePointer(
        ignoring: miniBusy,
        child: ThmrBackground(
          visible: showOrdinary,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (inPlace && titleBar != null) titleBar,
              Padding(
                key: const ValueKey('desktop-navigator'),
                // 窗口内切换时，大屏覆盖标题栏，普通页面仍保留自己的顶部间距。
                padding: titleBar != null && !inPlace
                    ? const EdgeInsets.only(top: DesktopTitleBar.height)
                    : EdgeInsets.zero,
                child: TickerMode(
                  enabled: !mini,
                  child: LayoutBuilder(builder: (context, constraints) {
                    // 原生窗口边界包含非客户区边框，需保留 Flutter 内容的实际尺寸，
                    // 避免隐藏页面重新布局或滚动。
                    if (!mini) _mainContentSize = constraints.biggest;
                    final size = _mainContentSize ?? kMainMinWindowSize;
                    return Offstage(
                      offstage: mini,
                      child: ExcludeFocus(
                        excluding: mini,
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: 0,
                          minHeight: 0,
                          maxWidth: double.infinity,
                          maxHeight: double.infinity,
                          child: SizedBox.fromSize(
                              size: size, child: widget.child),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              // 普通页面中，标题栏的无障碍节点应位于路由的语义遮罩之外。
              if (!inPlace && titleBar != null) titleBar,
              if (mini) MiniPlayerTransition(child: widget.miniPlayer),
            ],
          ),
        ),
      ),
    );
  }
}
