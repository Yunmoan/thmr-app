import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/api/thmr_api.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/state/auth_provider.dart';
import 'package:thmr_app/core/state/session_store.dart';

class _LostWrite extends FlutterSecureStorage {
  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}
}

class _AuthenticatedApi extends ThmrApi {
  @override
  Future<ThmrUser?> me() async => ThmrUser.fromJson({'id': 'account'});

  @override
  Future<void> logout() async {}
}

void main() {
  test(
      'Linux can sign in without a writable keyring and never stores the token in preferences',
      () async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);
    SharedPreferences.setMockInitialValues({});
    final api = _AuthenticatedApi();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith((ref) => AuthController(
          client: api, store: SessionStore(storage: _LostWrite()))),
    ]);
    final auth = container.read(authProvider.notifier);
    addTearDown(api.close);
    addTearDown(container.dispose);

    await auth.signInWithToken('memory-session');
    expect(container.read(authProvider).signedIn, isTrue);
    expect(container.read(authProvider).sessionPersistent, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    await auth.logout();
    expect(container.read(authProvider).signedIn, isFalse);
  });
  const store = SessionStore();
  final legacy = {
    'thmr_session_token': 'legacy-token',
    'thmr_cached_user_v1': jsonEncode({'id': 'old', 'token': 'legacy-token'}),
    'unrelated': 'keep',
  };
  test(
      'migration verifies both token and offline user before clearing legacy data',
      () async {
    SharedPreferences.setMockInitialValues(legacy);
    final prefs = await SharedPreferences.getInstance();
    await expectLater(
        SessionStore(storage: _LostWrite()).read(), throwsStateError);
    expect(prefs.getString('thmr_session_token'), 'legacy-token');
    expect(
        prefs.getString('thmr_cached_user_v1'), legacy['thmr_cached_user_v1']);
    expect((await store.read())?.user?.id, 'old');
    expect(prefs.getKeys(), {'unrelated'});
    expect((await store.read())?.token, 'legacy-token');
    await store.clear();
    expect(await store.read(), isNull);
  });

  test(
      'a secure session wins over stale preferences after an interrupted migration',
      () async {
    SharedPreferences.setMockInitialValues({});
    await store.save('new-token', null);
    SharedPreferences.setMockInitialValues(legacy);
    expect((await store.read())?.token, 'new-token');
    expect((await SharedPreferences.getInstance()).getKeys(), {'unrelated'});
  });

  test(
      'an old snapshot from a different session never becomes the offline user',
      () async {
    SharedPreferences.setMockInitialValues(
        {...legacy, 'thmr_session_token': 'another-token'});
    final saved = await store.read();
    expect(saved?.token, 'another-token');
    expect(saved?.user, isNull);
  });
}
