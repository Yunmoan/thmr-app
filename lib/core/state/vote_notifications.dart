import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config.dart';
import '../models/models.dart';
import '../player/playback_controller.dart';
import 'app_providers.dart';
import 'channel_provider.dart';
import 'settings_provider.dart';
import 'station_provider.dart';

class VoteStartTracker {
  (String, String)? _key;
  bool _seen = false;

  bool observe(VoteStatus status) {
    final round = status.round;
    final key = status.roundKey;
    if (!status.active || round == null || key == null) return false;
    final next = (status.stationId, key);
    // 刚开始收听或换台时忽略旧票，连续收听切到下一首时首个快照可能已有票。
    final started = _key?.$1 == status.stationId &&
        (next != _key || !_seen) &&
        round.votes > 0;
    if (_key != next) _seen = false;
    _key = next;
    if (round.votes > 0 || round.actionTaken) _seen = true;
    return started &&
        !status.myVote &&
        !round.actionTaken &&
        round.votes < round.threshold;
  }
}

final _plugin = FlutterLocalNotificationsPlugin();
const _apple = DarwinInitializationSettings(
  requestAlertPermission: false,
  requestBadgePermission: false,
  requestSoundPermission: false,
);

final _initialized = FutureProvider<bool>((ref) async {
  return await _plugin.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: _apple,
        macOS: _apple,
        linux: LinuxInitializationSettings(defaultActionName: '打开 THMR'),
        windows: WindowsInitializationSettings(
          appName: '东方音乐电台 THMR',
          appUserModelId: 'cn.yunmoan.thmr',
          guid: '78594210-915a-46a5-9b68-643e6658370a',
        ),
      )) ??
      false;
});

final votePermissionProvider = FutureProvider<bool>((ref) async {
  if (!appConfig.featuresVote ||
      !ref.watch(settingsProvider.select((s) => s.voteNotifications))) {
    return false;
  }
  try {
    final ready = ref.watch(_initialized.future);
    var cancelled = false;
    ref.onDispose(() => cancelled = true);
    if (!await ready || cancelled) return false;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return await android?.requestNotificationsPermission() ?? false;
      case TargetPlatform.iOS:
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        return await ios?.requestPermissions(alert: true, sound: true) ?? false;
      case TargetPlatform.macOS:
        final mac = _plugin.resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin>();
        return await mac?.requestPermissions(alert: true, sound: true) ?? false;
      default:
        return true;
    }
  } catch (error) {
    debugPrint('无法启用切歌投票通知：$error');
    return false;
  }
});

final voteNotificationSenderProvider = Provider((ref) => _sendNotification);

// 跟随应用而非投票面板的生命周期，切换页面时仍复用同一份票数。
final voteNotificationsProvider = Provider<void>((ref) {
  if (ref.watch(votePermissionProvider).asData?.value != true) return;
  final listening = ref.watch(playbackProvider.select((s) =>
      s.phase == PlaybackPhase.online || s.phase == PlaybackPhase.buffering));
  if (!listening) return;
  if (!ref.watch(voteEnabledProvider.select((v) => v.valueOrNull == true))) {
    return;
  }
  final stationId = ref.watch(activeStationIdProvider);
  final tracker = VoteStartTracker();
  final send = ref.watch(voteNotificationSenderProvider);
  if (kDebugMode) debugPrint('切歌投票通知：正在监听 $stationId');
  ref.listen(voteStatusProvider, (_, result) {
    if (result.isLoading) return;
    final vote = result.asData?.value;
    final station = ref.read(stationProvider).status;
    if (vote == null ||
        station == null ||
        station.station.id != stationId ||
        !vote.matchesTrack(stationId, station.current)) {
      return;
    }
    final started = tracker.observe(vote);
    if (kDebugMode) {
      debugPrint('切歌投票通知：${vote.round?.votes}/${vote.round?.threshold} 票，'
          '本人已投=${vote.myVote}，发起提醒=$started');
    }
    if (!started) return;
    final round = vote.round!;
    final title = vote.current!.title;
    unawaited(send(7102, '有人发起了切歌投票',
        '《${title.isEmpty ? "当前曲目" : title}》 · ${round.votes}/${round.threshold} 票，打开 THMR 参与投票'));
  }, fireImmediately: true);
});

Future<bool> _sendNotification(int id, String title, String body) async {
  try {
    await _plugin.show(
      id,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails('thmr_vote_start', '切歌投票发起提醒',
            importance: Importance.high,
            priority: Priority.high,
            timeoutAfter: 60000),
        iOS: DarwinNotificationDetails(),
        macOS: DarwinNotificationDetails(),
        linux: LinuxNotificationDetails(),
        windows: WindowsNotificationDetails(),
      ),
    );
    if (kDebugMode) debugPrint('切歌投票通知：已向系统提交通知 $id');
    return true;
  } catch (error) {
    debugPrint('切歌投票通知发送失败：$error');
    return false;
  }
}
