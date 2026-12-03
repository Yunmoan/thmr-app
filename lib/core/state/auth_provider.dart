import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/radio_api.dart';
import '../api/network_failure.dart';
import '../api/thmr_api.dart';
import '../models/models.dart';
import 'collection_cache.dart';
import 'session_store.dart';

/// 登录状态、当前用户和初始化进度。
class AuthState {
  final bool initialized;
  final ThmrUser? user;
  final bool loggingIn;
  final bool sessionPersistent;

  const AuthState({
    this.initialized = false,
    this.user,
    this.loggingIn = false,
    this.sessionPersistent = true,
  });

  bool get signedIn => user != null;

  AuthState copyWith(
          {bool? initialized,
          ThmrUser? user,
          bool clearUser = false,
          bool? loggingIn,
          bool? sessionPersistent}) =>
      AuthState(
        initialized: initialized ?? this.initialized,
        user: clearUser ? null : (user ?? this.user),
        loggingIn: loggingIn ?? this.loggingIn,
        sessionPersistent: sessionPersistent ?? this.sessionPersistent,
      );
}

class AuthController extends StateNotifier<AuthState> {
  AuthController({ThmrApi? client, SessionStore store = const SessionStore()})
      : api = client ?? ThmrApi(),
        _store = store,
        super(const AuthState()) {
    _pending = _bootstrap();
  }

  final ThmrApi api;
  final SessionStore _store;
  String? _token;
  late Future<void> _pending;

  Future<void> get ready => _pending;

  bool beginLogin() {
    if (state.loggingIn) return false;
    state = state.copyWith(loggingIn: true);
    return true;
  }

  void endLogin() {
    if (mounted) state = state.copyWith(loggingIn: false);
  }

  // 登录、修改资料和退出共用一条写入队列，旧请求不能覆盖新会话。
  Future<void> _enqueue(Future<void> Function() action) {
    final next = _pending.then((_) => action());
    _pending = next.catchError((Object _) {});
    return next;
  }

  Future<void> _bootstrap() async {
    try {
      final saved = await _store.read();
      if (saved == null || !mounted) return;
      api.token = _token = saved.token;
      ThmrUser? user;
      try {
        user = await api.me();
      } catch (error) {
        if (error is! ApiException || error.statusCode != 401) {
          if (mounted && (isNetworkFailure(error) || error is ApiException)) {
            state = state.copyWith(user: saved.user);
          }
          return;
        }
      }
      if (!mounted) return;
      if (user == null) {
        api.token = _token = null;
        await _store.clear();
      } else {
        state = state.copyWith(user: user);
        await _store.save(saved.token, user);
      }
    } catch (_) {
      // 钥匙串锁定或迁移失败时保留持久化记录，用户仍可使用公开功能。
    } finally {
      if (mounted) state = state.copyWith(initialized: true);
    }
  }

  Future<bool> _saveSession(String token, ThmrUser user) async {
    try {
      await _store.save(token, user);
      return true;
    } catch (_) {
      if (defaultTargetPlatform != TargetPlatform.linux) rethrow;
      // 部分 Linux 会话没有可用的 Secret Service，只在进程内保留登录状态。
      return false;
    }
  }

  /// 先验证会话，再保存并发布当前账号。
  Future<void> signInWithToken(String token) => _enqueue(() async {
        api.token = token;
        try {
          final user = await api.me();
          if (user == null) throw ApiException(401, 'authentication required');
          final persistent = await _saveSession(token, user);
          _token = token;
          if (mounted) {
            state = state.copyWith(user: user, sessionPersistent: persistent);
          }
        } finally {
          api.token = _token;
        }
      });

  Future<void> logout() => _enqueue(() async {
        final userId = state.user?.id;
        try {
          await api.logout();
        } catch (_) {
          // 网络失败也继续清理本地会话。
        }
        try {
          await _store.clear();
        } catch (_) {
          if (defaultTargetPlatform != TargetPlatform.linux) rethrow;
        } finally {
          api.token = _token = null;
          if (mounted) {
            state = state.copyWith(clearUser: true, sessionPersistent: true);
          }
        }
        if (userId != null) await const CollectionCache().clearUser(userId);
      });

  Future<void> setNickname(String nickname) => _enqueue(() async {
        final token = _token;
        if (token == null) throw ApiException(401, 'authentication required');
        final user = await api.updateNickname(nickname);
        final persistent = await _saveSession(token, user);
        if (mounted) {
          state = state.copyWith(user: user, sessionPersistent: persistent);
        }
      });
}

final authProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) => AuthController());

final publicThmrApiProvider = Provider<ThmrApi>((ref) => ThmrApi());
