import 'dart:async';
import 'dart:io' show Directory, File;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color, ColorScheme;
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';

/// 管理进程共用的托盘图标，并处理启动与退出交叠的情况。
class DesktopTrayController with TrayListener {
  DesktopTrayController({
    required this.showWindow,
    required this.exitApplication,
    this.windowsMenuColors,
    TargetPlatform? platform,
  }) : platform = platform ?? defaultTargetPlatform;

  static DesktopTrayController? _active;
  static const _windowsMenu = MethodChannel('thmr/windows_tray_menu');
  static const _showLabel = '显示主窗口';
  static const _exitLabel = '退出';
  final TargetPlatform platform;
  final Future<void> Function() showWindow;
  final VoidCallback exitApplication;
  final ColorScheme Function()? windowsMenuColors;
  Directory? _directory;
  Future<bool>? _starting;
  Future<void>? _disposing;
  bool _disposed = false;
  bool _listening = false;
  bool _iconRequested = false;
  bool _ready = false;
  bool _menuOpen = false;

  bool get isDisposed => _disposed;
  bool get ready => _ready && !_disposed;

  static Future<void> disposeActive() async => _active?.dispose();

  Future<bool> start() =>
      _disposed ? Future.value(false) : _starting ??= _start();

  Future<bool> _start() async {
    if (_disposed) return false;
    _active = this;
    trayManager.addListener(this);
    _listening = true;
    try {
      const pngName = 'thmr_tray.png';
      const pngAsset = 'assets/icons/$pngName';
      if (platform == TargetPlatform.windows ||
          platform == TargetPlatform.macOS) {
        // Windows 插件将相对路径定位到安装包资源，macOS 插件直接读取资源内容。
        _iconRequested = true;
        await trayManager.setIcon(
            platform == TargetPlatform.windows
                ? 'assets/icons/thmr_tray.ico'
                : pngAsset,
            iconSize: 18);
      } else {
        final data = await rootBundle.load(pngAsset);
        if (_disposed) return false;
        _directory = await Directory.systemTemp.createTemp('thmr-tray-');
        if (_disposed) return false;
        final file = File('${_directory!.path}/$pngName');
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
        if (_disposed) return false;
        _iconRequested = true;
        await trayManager.setIcon(file.path);
      }
      if (_disposed) return false;
      if (platform == TargetPlatform.windows ||
          platform == TargetPlatform.macOS) {
        await trayManager.setToolTip('东方音乐电台 THMR');
      }
      if (_disposed) return false;
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(
          key: 'show-window',
          label: _showLabel,
          onClick: (_) => _showWindow(),
        ),
        MenuItem.separator(),
        MenuItem(
          key: 'exit',
          label: _exitLabel,
          onClick: (_) {
            if (!_disposed) exitApplication();
          },
        ),
      ]));
      if (_disposed) return false;
      _ready = true;
      return true;
    } catch (error) {
      debugPrint('Desktop tray initialization failed: $error');
      _removeListener();
      await _removeIconAndFiles();
      return false;
    }
  }

  void _showWindow() {
    if (!_disposed) unawaited(showWindow());
  }

  void _showMenu() {
    if (!ready) return;
    final colors = windowsMenuColors;
    if (platform == TargetPlatform.windows && colors != null) {
      if (!_menuOpen) unawaited(_showWindowsMenu(colors()));
    } else {
      unawaited(trayManager.popUpContextMenu());
    }
  }

  Future<void> _showWindowsMenu(ColorScheme colors) async {
    _menuOpen = true;
    final surface = colors.surface;
    int rgb(Color color) =>
        Color.alphaBlend(color, surface).toARGB32() & 0xFFFFFF;
    try {
      final action = await _windowsMenu.invokeMethod<String>('show', {
        'showLabel': _showLabel,
        'exitLabel': _exitLabel,
        'surface': rgb(surface),
        'text': rgb(colors.onSurface),
        'highlight': rgb(colors.secondaryContainer),
        'highlightText': rgb(colors.onSecondaryContainer),
        'separator': rgb(colors.outlineVariant),
      });
      if (!ready) return;
      if (action == 'show-window') _showWindow();
      if (action == 'exit') exitApplication();
    } on MissingPluginException {
      if (ready) await trayManager.popUpContextMenu();
    } on PlatformException catch (error) {
      debugPrint('Themed tray menu failed: $error');
      if (ready) await trayManager.popUpContextMenu();
    } finally {
      _menuOpen = false;
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (platform == TargetPlatform.macOS) {
      _showMenu();
    } else {
      _showWindow();
    }
  }

  @override
  void onTrayIconRightMouseDown() => _showMenu();

  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    _ready = false;
    _removeListener();
    // 如果 setIcon 在 destroy() 之后才完成，立即销毁迟到创建的图标。
    await _starting;
    await _removeIconAndFiles();
    if (identical(_active, this)) _active = null;
  }

  void _removeListener() {
    if (!_listening) return;
    _listening = false;
    trayManager.removeListener(this);
  }

  Future<void> _removeIconAndFiles() async {
    if (_iconRequested) {
      _iconRequested = false;
      try {
        await trayManager.destroy();
      } catch (error) {
        debugPrint('Desktop tray removal failed: $error');
      }
    }
    final directory = _directory;
    _directory = null;
    if (directory != null) {
      try {
        await directory.delete(recursive: true);
      } catch (error) {
        debugPrint('Desktop tray file cleanup failed: $error');
      }
    }
  }
}
