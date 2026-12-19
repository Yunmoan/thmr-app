import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/auth_provider.dart';

/// 账号变化时立即隐藏私有内容，只移除展示该内容的路由，保留其他页面。
class AccountRouteGuard extends ConsumerWidget {
  const AccountRouteGuard({
    super.key,
    required this.ownerId,
    required this.child,
  });

  final String? ownerId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ownerId == null ||
        ref.watch(authProvider.select((auth) => auth.user?.id)) == ownerId) {
      return child;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && route.isActive && !route.isFirst) {
          route.navigator?.removeRoute(route);
        }
      });
    }
    return const SizedBox.shrink();
  }
}
