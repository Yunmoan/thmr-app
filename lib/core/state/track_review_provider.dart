import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/thmr_api.dart';
import '../models/track_review.dart';
import 'auth_provider.dart';

final trackReviewProvider = AsyncNotifierProvider.autoDispose
    .family<TrackReviewController, TrackReview, TrackIdentity>(
        TrackReviewController.new);

class TrackReviewController
    extends AutoDisposeFamilyAsyncNotifier<TrackReview, TrackIdentity> {
  CancelToken? _request;

  @override
  Future<TrackReview> build(TrackIdentity track) {
    final userId = ref.watch(authProvider.select((state) => state.user?.id));
    final api = userId == null
        ? ref.watch(publicThmrApiProvider)
        : ref.watch(authProvider.notifier).api;
    final request = _request = CancelToken();
    ref.onDispose(() {
      request.cancel();
      if (_request == request) _request = null;
    });
    return api.trackReview(track, cancelToken: request);
  }

  Future<void> toggleRating(TrackRating rating) => _update((api, review) =>
      api.setTrackRating(arg, review.myRating == rating ? null : rating));

  Future<void> setTag(TrackTag tag, {required bool enabled}) =>
      _update((api, _) => api.setTrackTag(arg, tag.id, enabled: enabled));

  Future<void> _update(
      Future<TrackReview> Function(ThmrApi, TrackReview) write) async {
    final previous = state.asData?.value;
    final userId = ref.read(authProvider).user?.id;
    if (state.isLoading || previous == null || userId == null) return;
    final request = _request;
    if (request == null) return;
    final api = ref.read(authProvider.notifier).api;
    state = const AsyncLoading<TrackReview>().copyWithPrevious(state);
    bool isCurrent() =>
        _request == request && ref.read(authProvider).user?.id == userId;
    try {
      final review = await write(api, previous);
      if (isCurrent()) state = AsyncData(review);
    } catch (_) {
      // 响应丢失时写入可能已成功，重读后才允许再次评价。
      if (isCurrent()) {
        ref.invalidateSelf();
        rethrow;
      }
    }
  }
}
