import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/mobile_presentation.dart';
import '../../core/theme/thmr_motion.dart';
import '../../core/theme/thmr_theme.dart';
import 'focus_outline.dart';

class ThmrMenuButton<T> extends ConsumerWidget {
  const ThmrMenuButton({
    super.key,
    required this.tooltip,
    required this.itemBuilder,
    required this.onSelected,
    this.initialValue,
    this.enabled = true,
    this.child,
    this.icon,
    this.position,
  }) : assert((child == null) != (icon == null));

  final String tooltip;
  final List<PopupMenuItem<T>> Function(BuildContext) itemBuilder;
  final ValueChanged<T> onSelected;
  final T? initialValue;
  final bool enabled;
  final Widget? child;
  final Widget? icon;
  final PopupMenuPosition? position;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ios = hasIosPresentation;
    final liquidGlass = usesIosLiquidGlass(ref);
    final phone = ios && usesPhoneLayout(context, ref);
    final theme = Theme.of(context);
    if (phone || liquidGlass) {
      return FocusOutline(
        radius: 10,
        child: Tooltip(
          message: tooltip,
          child: Builder(
            builder: (buttonContext) => CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size.square(44),
              foregroundColor: theme.thmr.ink,
              pressedOpacity: .65,
              onPressed: !enabled
                  ? null
                  : () async {
                      final items = itemBuilder(buttonContext);
                      if (items.isEmpty) return;
                      await _presentIosMenu(
                        context: buttonContext,
                        title: tooltip,
                        items: items,
                        initialValue: initialValue,
                        liquidGlass: liquidGlass,
                        usePopover: !phone,
                        onSelected: onSelected,
                      );
                    },
              child: child ?? icon!,
            ),
          ),
        ),
      );
    }

    return PopupMenuButton<T>(
      tooltip: tooltip,
      itemBuilder: (context) {
        final items = itemBuilder(context);
        return ios ? _iosItems(context, items, initialValue) : items;
      },
      initialValue: initialValue,
      enabled: enabled,
      onSelected: onSelected,
      popUpAnimationStyle: ThmrMotion.menuStyle(context),
      position: ios ? PopupMenuPosition.under : position,
      offset: ios ? const Offset(0, 4) : Offset.zero,
      constraints: ios ? _padMenuWidth : null,
      shape: ios ? _iosMenuShape(theme) : null,
      menuPadding: ios ? const EdgeInsets.symmetric(vertical: 6) : null,
      clipBehavior: ios ? Clip.antiAlias : Clip.none,
      requestFocus: ios ? true : null,
      icon: icon,
      child: child,
    );
  }
}

/// 从现有自定义控件打开同一套菜单。
Future<T?> showThmrMenu<T>({
  required BuildContext context,
  required WidgetRef ref,
  required String label,
  required List<PopupMenuItem<T>> items,
}) async {
  final ios = hasIosPresentation;
  final liquidGlass = usesIosLiquidGlass(ref, listen: false);
  final phone = ios && usesPhoneLayout(context, ref, listen: false);
  final theme = Theme.of(context);
  if (liquidGlass) {
    final nativeItems = _buildNativeMenuItems(items, null);
    if (nativeItems != null) {
      final pickedIndex = await MobilePresentation().showNativeMenu(
        title: label,
        items: nativeItems,
        isDark: theme.brightness == Brightness.dark,
        accentColor: theme.colorScheme.primary.toARGB32(),
        usePopover: !phone,
        anchor: !phone ? _anchorRectFor(context) : null,
      );
      if (pickedIndex == null ||
          pickedIndex < 0 ||
          pickedIndex >= items.length) {
        return null;
      }
      final picked = items[pickedIndex];
      picked.onTap?.call();
      return picked.value;
    }
  }
  final menuItems = ios ? _iosItems<T>(context, items, null) : items;
  if (phone) {
    return _showPhoneMenu(context, label, menuItems);
  }
  final overlay = Navigator.of(context).overlay!.context.findRenderObject();
  RelativeRect? position;
  return showMenu<T>(
    context: context,
    semanticLabel: label,
    popUpAnimationStyle: ThmrMotion.menuStyle(context),
    constraints: ios ? _padMenuWidth : null,
    shape: ios ? _iosMenuShape(theme) : null,
    menuPadding: ios ? const EdgeInsets.symmetric(vertical: 6) : null,
    clipBehavior: ios ? Clip.antiAlias : Clip.none,
    requestFocus: ios ? true : null,
    positionBuilder: (_, constraints) {
      final anchor = context.mounted ? context.findRenderObject() : null;
      if (anchor is RenderBox && anchor.attached && anchor.hasSize) {
        final bounds = anchor.localToGlobal(
              Offset(0, anchor.size.height + 4),
              ancestor: overlay,
            ) &
            Size(anchor.size.width, 0);
        position = RelativeRect.fromSize(bounds, constraints.biggest);
      }
      return position ?? RelativeRect.fill;
    },
    items: menuItems,
  );
}

/// iOS 端优先在 iOS 26+ 使用原生液态玻璃菜单，无法提取文案或旧系统时回退 Flutter 菜单。
Future<void> _presentIosMenu<T>({
  required BuildContext context,
  required String title,
  required List<PopupMenuItem<T>> items,
  required T? initialValue,
  required bool liquidGlass,
  required bool usePopover,
  required ValueChanged<T> onSelected,
}) async {
  final theme = Theme.of(context);
  if (liquidGlass) {
    final nativeItems = _buildNativeMenuItems(items, initialValue);
    if (nativeItems != null) {
      final pickedIndex = await MobilePresentation().showNativeMenu(
        title: title,
        items: nativeItems,
        isDark: theme.brightness == Brightness.dark,
        accentColor: theme.colorScheme.primary.toARGB32(),
        usePopover: usePopover,
        anchor: usePopover ? _anchorRectFor(context) : null,
      );
      if (pickedIndex == null ||
          pickedIndex < 0 ||
          pickedIndex >= items.length ||
          !context.mounted) {
        return;
      }
      final picked = items[pickedIndex];
      picked.onTap?.call();
      if (picked.value != null && context.mounted) {
        onSelected(picked.value as T);
      }
      return;
    }
  }
  final styledItems = _iosItems(context, items, initialValue);
  final value = await _showPhoneMenu(context, title, styledItems);
  if (value != null && context.mounted) {
    onSelected(value);
  }
}

Rect? _anchorRectFor(BuildContext context) {
  if (!context.mounted) return null;
  final renderObject = context.findRenderObject();
  if (renderObject is! RenderBox || !renderObject.attached || !renderObject.hasSize) {
    return null;
  }
  final topLeft = renderObject.localToGlobal(Offset.zero);
  return topLeft & renderObject.size;
}

List<NativeMenuItem>? _buildNativeMenuItems<T>(
  List<PopupMenuItem<T>> items,
  T? initialValue,
) {
  final result = <NativeMenuItem>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final label = _extractMenuItemLabel(item.child);
    if (label == null || label.isEmpty) return null;
    final selected =
        (initialValue != null && item.value == initialValue) ||
            _hasSelectedSemantics(item.child);
    result.add(NativeMenuItem(
      index: i,
      label: label,
      enabled: item.enabled,
      selected: selected,
    ));
  }
  return result;
}

String? _extractMenuItemLabel(Widget? widget) {
  if (widget == null) return null;
  if (widget is Text) {
    final text = widget.data ?? widget.textSpan?.toPlainText();
    final trimmed = text?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
  if (widget is RichText) {
    final trimmed = widget.text.toPlainText().trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (widget is AncestorFocusOutline) {
    return _extractMenuItemLabel(widget.child);
  }
  if (widget is FocusOutline) {
    return _extractMenuItemLabel(widget.child);
  }
  if (widget is Container) {
    return _extractMenuItemLabel(widget.child);
  }
  if (widget is SingleChildRenderObjectWidget) {
    return _extractMenuItemLabel(widget.child);
  }
  if (widget is ProxyWidget) {
    return _extractMenuItemLabel(widget.child);
  }
  if (widget is Flex) {
    final parts = <String>[];
    for (final child in widget.children) {
      final part = _extractMenuItemLabel(child);
      if (part != null && part.isNotEmpty) parts.add(part);
    }
    return parts.isEmpty ? null : parts.join(' ');
  }
  return null;
}

bool _hasSelectedSemantics(Widget? widget) {
  if (widget == null) return false;
  if (widget is Semantics) {
    if (widget.properties.selected == true) return true;
    return _hasSelectedSemantics(widget.child);
  }
  if (widget is AncestorFocusOutline) {
    return _hasSelectedSemantics(widget.child);
  }
  if (widget is FocusOutline) {
    return _hasSelectedSemantics(widget.child);
  }
  if (widget is Container) {
    return _hasSelectedSemantics(widget.child);
  }
  if (widget is SingleChildRenderObjectWidget) {
    return _hasSelectedSemantics(widget.child);
  }
  if (widget is ProxyWidget) {
    return _hasSelectedSemantics(widget.child);
  }
  if (widget is Flex) {
    return widget.children.any(_hasSelectedSemantics);
  }
  return false;
}

const _padMenuWidth = BoxConstraints(minWidth: 184, maxWidth: 312);

RoundedRectangleBorder _iosMenuShape(ThemeData theme) => RoundedRectangleBorder(
      side: BorderSide(color: theme.thmr.panelBorder),
      borderRadius: BorderRadius.circular(16),
    );

List<PopupMenuItem<T>> _iosItems<T>(
  BuildContext context,
  List<PopupMenuItem<T>> items,
  T? initialValue,
) {
  final theme = Theme.of(context);
  final tokens = theme.thmr;
  final accent = theme.colorScheme.primary;
  return [
    for (final item in items)
      PopupMenuItem<T>(
        key: item.key,
        value: item.value,
        enabled: item.enabled,
        onTap: item.onTap,
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        labelTextStyle: WidgetStatePropertyAll(TextStyle(
          fontSize: 16,
          height: 1.2,
          color: item.enabled ? tokens.ink : theme.disabledColor,
        )),
        child: Semantics(
          selected: initialValue == null ? null : initialValue == item.value,
          child: Row(
            spacing: 12,
            children: [
              Expanded(child: item.child ?? const SizedBox.shrink()),
              if (initialValue != null)
                SizedBox.square(
                  dimension: 18,
                  child: item.value == initialValue
                      ? Icon(Icons.check_rounded, size: 18, color: accent)
                      : null,
                ),
            ],
          ),
        ),
      ),
  ];
}

Future<T?> _showPhoneMenu<T>(
  BuildContext context,
  String label,
  List<PopupMenuItem<T>> items,
) {
  final theme = Theme.of(context);
  final tokens = theme.thmr;
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    requestFocus: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black38,
    showDragHandle: false,
    sheetAnimationStyle: ThmrMotion.style(context),
    constraints: const BoxConstraints(maxWidth: 460),
    builder: (context) => SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Theme(
        data: theme.copyWith(
          splashFactory: NoSplash.splashFactory,
          highlightColor: tokens.accentSoft,
        ),
        child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .86,
            ),
            child: Material(
              color: tokens.solidPanel,
              shape: _iosMenuShape(theme),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭菜单',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: tokens.panelBorder),
                  Flexible(
                    child: Semantics(
                      container: true,
                      explicitChildNodes: true,
                      role: SemanticsRole.menu,
                      child: ListView.separated(
                        primary: false,
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: items.length,
                        itemBuilder: (_, index) => items[index],
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                          color: tokens.panelBorder,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )),
      ),
    ),
  );
}
