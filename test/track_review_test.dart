import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/api/thmr_api.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/models/track_review.dart';
import 'package:thmr_app/core/state/auth_provider.dart';
import 'package:thmr_app/core/theme/thmr_theme.dart';
import 'package:thmr_app/features/track/track_details.dart';

const _track = (stationId: 'other', trackId: 'song');
const _tag = TrackTag(
    id: '2',
    name: '钢琴',
    category: TrackTagCategory.instrument,
    count: 1,
    mine: true);
const _suggestionTag =
    TrackTag(id: '3', name: '新标签', category: TrackTagCategory.evaluation);

class _ReviewApi extends ThmrApi {
  TrackRating? rating;
  bool tagged = false;
  bool approved = false;
  TrackTagDraft? suggestion;

  @override
  Future<ThmrUser?> me() async => ThmrUser.fromJson({'id': 'admin'});

  @override
  Future<TrackReview> trackReview(TrackIdentity track,
      {CancelToken? cancelToken}) async {
    expect(track, _track);
    return TrackReview(
      likes: rating == TrackRating.like ? 4 : 3,
      dislikes: 0,
      myRating: rating,
      tags: tagged ? [_tag] : [],
      canManageTags: true,
    );
  }

  @override
  Future<TrackReview> setTrackRating(TrackIdentity track, TrackRating? rating) {
    this.rating = rating;
    return trackReview(track);
  }

  @override
  Future<TrackReview> setTrackTag(TrackIdentity track, String tagId,
      {required bool enabled}) {
    expect(tagId, _tag.id);
    tagged = enabled;
    return trackReview(track);
  }

  @override
  Future<TrackTagPage<TrackTag>> trackTags(
          {String query = '',
          TrackTagCategory? category,
          int page = 1,
          bool admin = false,
          CancelToken? cancelToken}) async =>
      const TrackTagPage([_tag], 1, false);

  @override
  Future<TrackTagSuggestionStatus> suggestTrackTag(
      TrackIdentity track, TrackTagDraft draft) async {
    expect(track, _track);
    suggestion = draft;
    return TrackTagSuggestionStatus.pending;
  }

  @override
  Future<TrackTagPage<TrackTagSuggestion>> pendingTrackTags(int page,
          {CancelToken? cancelToken}) async =>
      TrackTagPage(
          approved ? [] : const [TrackTagSuggestion(_suggestionTag, _track)],
          page,
          false);

  @override
  Future<void> moderateTrackTagSuggestion(String id,
      {required bool approved}) async {
    expect(id, _suggestionTag.id);
    this.approved = approved;
  }
}

void main() {
  testWidgets('track details support ratings, tagging and suggestion approval',
      (tester) async {
    tester.view.physicalSize = const Size(390, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'thmr_session_token': 'test'});
    final api = _ReviewApi();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => AuthController(client: api)),
        publicThmrApiProvider.overrideWithValue(api),
      ],
      child: MaterialApp(
        theme: ThmrTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTrackDetails(
                context,
                track: const TrackRef(
                    trackId: 'song', title: '曲目', artist: '艺术家', coverUrl: ''),
                stationId: 'other',
                stationName: '测试频道',
              ),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    ));
    Future<void> tap(String text) async {
      final finder = find.text(text);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    await tap('打开详情');
    await tap('点赞 3');
    expect(api.rating, TrackRating.like);
    await tap('点赞 4');
    expect(api.rating, isNull);
    await tap('添加标签');
    await tap('钢琴');
    expect(api.tagged, isTrue);
    expect(find.text('钢琴 · 1'), findsOneWidget);
    await tester.tap(find.byTooltip('移除我添加的标签「钢琴」'));
    await tester.pumpAndSettle();
    expect(api.tagged, isFalse);
    await tap('推荐新标签');
    await tester.enterText(find.byType(TextFormField).first, '新的标签');
    await tap('提交');
    expect(api.suggestion?.name, '新的标签');
    expect(find.text('标签推荐已提交，等待审核'), findsOneWidget);
    await tap('管理标签');
    await tap('通过');
    expect(api.approved, isTrue);
    expect(find.text('暂无待审核推荐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
