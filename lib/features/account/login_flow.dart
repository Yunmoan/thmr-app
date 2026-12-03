import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/auth_provider.dart';
import '../../core/theme/thmr_motion.dart';
import '../../core/theme/thmr_theme.dart';
import '../../shared/widgets/focus_outline.dart';
import 'login_screen.dart';

/// 在当前页面上打开登录页，返回后保留用户的页面和输入。
Future<bool> showAccountLogin(BuildContext context, WidgetRef ref,
    {bool force = false}) async {
  final state = ref.read(authProvider);
  if (state.signedIn && !force) return true;
  final auth = ref.read(authProvider.notifier);
  if (!auth.beginLogin()) return false;
  try {
    if (!state.initialized) {
      await auth.ready;
      if (!context.mounted) return false;
      if (ref.read(authProvider).signedIn && !force) return true;
    }
    final token = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
    if (token == null || token.isEmpty || !auth.mounted) return false;
    try {
      await auth.signInWithToken(token);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showThmrSnackBar(
            context, const SnackBar(content: Text('登录状态校验失败，请重试')));
      }
      return false;
    }
    if (!context.mounted) return true;
    final signedIn = ref.read(authProvider);
    ScaffoldMessenger.of(context).showThmrSnackBar(
        context,
        SnackBar(
            content: Text(signedIn.sessionPersistent
                ? '登录成功，欢迎回到幻想乡'
                : '已登录，系统钥匙串不可用。本次会话将在退出客户端后清除。')));
    if (signedIn.user?.needsNickname == true) {
      await showThmrDialog<void>(
        animationStyle: ThmrMotion.style(context),
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('设置昵称'),
          content: const Text('首次登录需要设置一个昵称（2–64 字符）。'),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('去设置'),
            ),
          ],
        ),
      );
      if (context.mounted && ref.read(authProvider).signedIn) {
        await editAccountNickname(context, ref, '');
      }
    }
    return true;
  } finally {
    auth.endLogin();
  }
}

/// 账号设置与首次登录共用的昵称编辑弹窗。
Future<void> editAccountNickname(
    BuildContext context, WidgetRef ref, String current) async {
  var draft = current;
  while (true) {
    if (!context.mounted) return;
    final name = await showThmrDialog<String>(
      animationStyle: ThmrMotion.style(context),
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('设置昵称'),
        content: FocusOutline(
          child: TextFormField(
            initialValue: draft,
            autofocus: true,
            maxLength: 64,
            style: Theme.of(dialogContext)
                .textTheme
                .bodyLarge
                ?.copyWith(color: Theme.of(dialogContext).thmr.ink),
            decoration: const InputDecoration(
                labelText: '昵称（2–64 字符）', counterText: ''),
            onChanged: (value) => draft = value,
            onFieldSubmitted: (value) =>
                Navigator.pop(dialogContext, value.trim()),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, draft.trim()),
              child: const Text('保存')),
        ],
      ),
    );
    if (!context.mounted || name == null) return;
    if (name.length < 2) {
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context, const SnackBar(content: Text('昵称至少 2 个字符')));
      continue;
    }
    try {
      await ref.read(authProvider.notifier).setNickname(name);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context, const SnackBar(content: Text('保存失败，请检查网络后重试')));
      continue;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showThmrSnackBar(context, const SnackBar(content: Text('昵称已更新')));
    }
    return;
  }
}
