import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/player/playback_controller.dart';
import 'package:thmr_app/core/state/app_providers.dart';
import 'package:thmr_app/core/state/channel_provider.dart';
import 'package:thmr_app/core/state/station_provider.dart';
import 'package:thmr_app/core/state/settings_provider.dart';
import 'package:thmr_app/core/state/vote_notifications.dart';

class _Playback extends StateNotifier<PlaybackState>
    implements PlaybackController {
  _Playback() : super(const PlaybackState(phase: PlaybackPhase.online));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Station extends StateNotifier<StationUiState> implements StationPoller {
  _Station()
      : super(StationUiState(
            status: StationStatus.fromJson({
          'station': {'id': 'main'},
          'current': {'trackId': 'song', 'startedAtMs': 1},
        })));
  @override
  Future<void> refresh() async {}
}

VoteStatus vote(int votes,
        {bool mine = false,
        bool done = false,
        String station = 'main',
        int start = 1}) =>
    VoteStatus.fromJson({
      'active': true,
      'stationId': station,
      'current': {'trackId': 'song', 'startedAtMs': start},
      'round': {'votes': votes, 'threshold': 3, 'actionTaken': done},
      'myVote': mine,
    });

void main() {
  test('播放中轮询由零变一时通过本地通知通道发送一次', () async {
    var votes = 0;
    final sent = <int>[];
    final container = ProviderContainer(overrides: [
      votePermissionProvider.overrideWith((ref) async => true),
      voteEnabledProvider.overrideWith((ref) async => true),
      activeStationIdProvider.overrideWithValue('main'),
      stationProvider.overrideWith((ref) => _Station()),
      playbackProvider.overrideWith((ref) => _Playback()),
      voteStatusProvider.overrideWith((ref) async => vote(votes)),
      voteNotificationSenderProvider.overrideWithValue((id, title, body) async {
        sent.add(id);
        return true;
      }),
    ]);
    addTearDown(container.dispose);
    container.listen(voteNotificationsProvider, (_, __) {},
        fireImmediately: true);
    await container.read(votePermissionProvider.future);
    await container.pump();
    await container.read(voteEnabledProvider.future);
    await container.pump();
    expect((await container.read(voteStatusProvider.future)).round?.votes, 0);
    expect(sent, isEmpty);
    for (final n in [1, 1, 2, 0, 1]) {
      votes = n;
      await container.refresh(voteStatusProvider.future);
      await container.pump();
    }
    expect(sent, [7102]);
  });

  test('连续收听时换曲后第一份快照已有票也会提醒', () {
    final tracker = VoteStartTracker();
    expect(tracker.observe(vote(1)), isFalse);
    expect(tracker.observe(vote(1, start: 2)), isTrue);
    expect(tracker.observe(vote(2, start: 2)), isFalse);
  });

  test('默认开启，关闭后重启保持关闭', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    await first.read(settingsProvider.notifier).ready;
    expect(first.read(settingsProvider).voteNotifications, isTrue);
    await first.read(settingsProvider.notifier).setVoteNotifications(false);
    first.dispose();
    final second = ProviderContainer();
    await second.read(settingsProvider.notifier).ready;
    expect(second.read(settingsProvider).voteNotifications, isFalse);
    second.dispose();
  });

  test('其他人发起时只提醒一次，撤票再投不重复', () {
    final tracker = VoteStartTracker();
    expect([0, 1, 2, 0, 1, 3].map((n) => tracker.observe(vote(n))),
        [false, true, false, false, false, false]);
  });

  test('已有票、自己发起、切台和已结束的投票不提醒', () {
    for (final first in [
      vote(1, mine: true),
      vote(1, done: true),
      vote(3),
      vote(1, station: 'other')
    ]) {
      final tracker = VoteStartTracker();
      expect(tracker.observe(vote(0)), isFalse);
      expect(tracker.observe(first), isFalse);
      expect(tracker.observe(vote(2)), isFalse);
    }
    expect(VoteStartTracker().observe(vote(1)), isFalse);
  });
}
