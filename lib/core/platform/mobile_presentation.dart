import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'desktop_window.dart';

bool get hasIosPresentation =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

bool get hasMobilePresentation =>
    hasIosPresentation ||
    (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

bool get supportsLargeScreenMode =>
    hasDesktopWindowControls || hasMobilePresentation;

/// 传给 iOS 原生液态玻璃菜单的单个菜单项。
class NativeMenuItem {
  const NativeMenuItem({
    required this.index,
    required this.label,
    this.enabled = true,
    this.selected = false,
  });

  final int index;
  final String label;
  final bool enabled;
  final bool selected;

  Map<String, Object> toMap() => {
        'index': index,
        'label': label,
        'enabled': enabled,
        'selected': selected,
      };
}

class MobilePresentation {
  static const _channel = MethodChannel('thmr/mobile_presentation');

  Future<void> setKeepScreenOn(bool enabled) =>
      _channel.invokeMethod<void>('setKeepScreenOn', enabled);

  /// 弹出 iOS 26 原生液态玻璃菜单，取消时返回 null，否则返回选中项的索引。
  Future<int?> showNativeMenu({
    required String title,
    required List<NativeMenuItem> items,
    required bool isDark,
    required int accentColor,
    bool usePopover = false,
    Rect? anchor,
  }) async {
    try {
      return await _channel.invokeMethod<int>('showNativeMenu', {
        'title': title,
        'items': [for (final item in items) item.toMap()],
        'isDark': isDark,
        'accentColor': accentColor,
        'usePopover': usePopover,
        if (anchor != null)
          'anchor': {
            'x': anchor.left,
            'y': anchor.top,
            'width': anchor.width,
            'height': anchor.height,
          },
      });
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('iOS native menu unavailable: $error');
      return null;
    }
  }
}

final iosIsPadProvider = FutureProvider<bool?>((ref) async {
  if (!hasIosPresentation) return null;
  try {
    return await MobilePresentation._channel.invokeMethod<bool>('isIPad');
  } on MissingPluginException {
    return null;
  } on PlatformException catch (error) {
    debugPrint('iOS device type unavailable: $error');
    return null;
  }
});

/// 检测当前 iOS 运行环境是否支持 iOS 26 原生液态玻璃。
final iosLiquidGlassSupportedProvider = FutureProvider<bool>((ref) async {
  if (!hasIosPresentation) return false;
  try {
    return await MobilePresentation._channel
            .invokeMethod<bool>('supportsLiquidGlass') ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException catch (error) {
    debugPrint('iOS Liquid Glass availability check failed: $error');
    return false;
  }
});

/// 当前是否启用 iOS 原生液态玻璃外观。
bool usesIosLiquidGlass(WidgetRef ref, {bool listen = true}) {
  if (!hasIosPresentation) return false;
  final state = listen
      ? ref.watch(iosLiquidGlassSupportedProvider)
      : ref.read(iosLiquidGlassSupportedProvider);
  return state.valueOrNull ?? false;
}

bool usesPhoneLayout(BuildContext context, WidgetRef ref,
    {bool listen = true}) {
  if (!hasMobilePresentation) return false;
  if (hasIosPresentation) {
    final isPad =
        (listen ? ref.watch(iosIsPadProvider) : ref.read(iosIsPadProvider))
            .valueOrNull;
    if (isPad != null) return !isPad;
  }
  // 分屏只缩小应用视图，平板判断仍以整块屏幕的尺寸为准。
  final display = View.maybeOf(context)?.display;
  if (display != null && !display.size.isEmpty) {
    return display.size.shortestSide / display.devicePixelRatio < 600;
  }
  return MediaQuery.sizeOf(context).shortestSide < 600;
}
