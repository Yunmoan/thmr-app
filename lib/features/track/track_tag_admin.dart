import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track_review.dart';
import '../../core/state/auth_provider.dart';
import '../../core/state/track_review_provider.dart';
import '../../core/theme/thmr_motion.dart';
import 'tag_dialogs.dart';

final _pendingTagsProvider = FutureProvider.autoDispose
    .family<TrackTagPage<TrackTagSuggestion>, int>((ref, page) {
  final api = ref.watch(authProvider.notifier).api;
  final request = CancelToken();
  ref.onDispose(request.cancel);
  return api.pendingTrackTags(page, cancelToken: request);
});

Future<void> showTrackTagAdmin(BuildContext context, TrackIdentity track) =>
    showThmrDialog<void>(
      context: context,
      builder: (_) => _TrackTagAdmin(track: track),
    );

class _TrackTagAdmin extends ConsumerStatefulWidget {
  const _TrackTagAdmin({required this.track});

  final TrackIdentity track;

  @override
  ConsumerState<_TrackTagAdmin> createState() => _TrackTagAdminState();
}

class _TrackTagAdminState extends ConsumerState<_TrackTagAdmin> {
  late final _userId = ref.read(authProvider).user?.id;
  int _page = 1;
  bool _busy = false;
  String? _message;
  String? _error;

  bool get _sameUser =>
      mounted && _userId != null && ref.read(authProvider).user?.id == _userId;

  Future<void> _editTag({required bool create}) async {
    final tag = create ? null : await pickTrackTag(context, admin: true);
    if (!mounted || !_sameUser || (!create && tag == null)) return;
    final api = ref.read(authProvider.notifier).api;
    final saved = await showTrackTagEditor<TrackTag>(
      context,
      title: create ? '新增标签' : '编辑标签',
      tag: tag,
      submit: (draft) => api.saveTrackTag(draft, tagId: tag?.id),
    );
    if (!_sameUser || saved == null) return;
    ref.invalidate(trackReviewProvider(widget.track));
    setState(() {
      _error = null;
      _message = '已保存「${saved.name}」';
    });
  }

  Future<void> _moderate(TrackTagSuggestion suggestion, bool approved) async {
    if (_busy || !_sameUser) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = null;
    });
    final provider = _pendingTagsProvider(_page);
    try {
      await ref
          .read(authProvider.notifier)
          .api
          .moderateTrackTagSuggestion(suggestion.tag.id, approved: approved);
      if (!_sameUser) return;
      ref.invalidate(provider);
      if (approved) ref.invalidate(trackReviewProvider(widget.track));
      setState(() => _message = approved ? '推荐已通过' : '推荐已驳回');
    } catch (error) {
      if (_sameUser) {
        setState(() => _error = trackReviewError(error, '审核失败，请重试'));
        ref.invalidate(provider);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final userId = ref.watch(authProvider.select((state) => state.user?.id));
    final canManage = userId != null && userId == _userId;
    final provider = _pendingTagsProvider(_page);
    final suggestions = canManage ? ref.watch(provider) : null;
    return AlertDialog(
      title: const Text('管理曲目标签'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (suggestions == null)
              const Text('会话已变更，请重新打开标签管理')
            else ...[
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => _editTag(create: true),
                    child: const Text('新增标签'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _editTag(create: false),
                    child: const Text('查找并编辑标签'),
                  ),
                ],
              ),
              Text('待审核推荐', style: Theme.of(context).textTheme.titleSmall),
              suggestions.when(
                skipLoadingOnRefresh: false,
                loading: () => const LinearProgressIndicator(),
                error: (error, _) => TextButton(
                  onPressed: () => ref.invalidate(provider),
                  child: Text(trackReviewError(error, '读取推荐失败，点击重试')),
                ),
                data: (page) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    if (page.items.isEmpty) const Text('暂无待审核推荐'),
                    for (final suggestion in page.items)
                      _SuggestionRow(
                        suggestion: suggestion,
                        onDecision: _busy
                            ? null
                            : (approved) => _moderate(suggestion, approved),
                      ),
                    if (page.page > 1 || page.hasMore)
                      TagPageControls(
                        page: page.page,
                        hasMore: page.hasMore,
                        onPage: _busy
                            ? null
                            : (value) => setState(() => _page = value),
                      ),
                  ],
                ),
              ),
            ],
            if ((_error ?? _message) case final text?)
              Semantics(
                liveRegion: true,
                child: Text(
                  text,
                  style: _error == null
                      ? null
                      : TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.suggestion, required this.onDecision});

  final TrackTagSuggestion suggestion;
  final ValueChanged<bool>? onDecision;

  @override
  Widget build(BuildContext context) {
    final tag = suggestion.tag;
    final detail = [
      if (tag.category case final category?) category.label,
      if (tag.aliases.isNotEmpty) tag.aliases,
      if (suggestion.track.stationId.isNotEmpty) suggestion.track.stationId,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tag.name, style: Theme.of(context).textTheme.titleSmall),
        if (detail.isNotEmpty) Text(detail),
        Wrap(
          children: [
            TextButton(
              onPressed: onDecision == null ? null : () => onDecision!(true),
              child: const Text('通过'),
            ),
            TextButton(
              onPressed: onDecision == null ? null : () => onDecision!(false),
              child: const Text('驳回'),
            ),
          ],
        ),
        const Divider(),
      ],
    );
  }
}
