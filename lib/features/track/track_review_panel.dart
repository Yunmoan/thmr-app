import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/radio_api.dart';
import '../../core/models/track_review.dart';
import '../../core/state/auth_provider.dart';
import '../../core/state/track_review_provider.dart';
import '../../core/theme/thmr_motion.dart';
import '../account/login_flow.dart';
import 'tag_dialogs.dart';
import 'track_tag_admin.dart';

class TrackRatingButtons extends ConsumerWidget {
  const TrackRatingButtons({
    super.key,
    required this.track,
    this.compact = false,
  });

  final TrackIdentity track;
  final bool compact;

  static Widget placeholder() =>
      const _RatingButtonRow(compact: true, signedIn: false);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = trackReviewProvider(track);
    final result = ref.watch(provider);
    if (result.error case ApiException(statusCode: 404)) {
      return const SizedBox.shrink();
    }
    final review = result.valueOrNull;
    final auth = ref.watch(authProvider);
    return _RatingButtonRow(
      compact: compact,
      signedIn: auth.signedIn,
      review: review,
      onRate: !auth.initialized ||
              (auth.signedIn && (review == null || result.isLoading))
          ? null
          : (rating) async {
              if (!ref.read(authProvider).signedIn) {
                await showAccountLogin(context, ref);
                return;
              }
              try {
                await ref.read(provider.notifier).toggleRating(rating);
              } catch (error) {
                if (!context.mounted) return;
                if (error is ApiException && error.statusCode == 401) {
                  if (await showAccountLogin(context, ref, force: true) &&
                      context.mounted) {
                    ref.invalidate(provider);
                  }
                  return;
                }
                ScaffoldMessenger.of(context).showThmrSnackBar(
                  context,
                  SnackBar(
                      content: Text(trackReviewError(error, '评价提交失败，请重试'))),
                );
              }
            },
    );
  }
}

class _RatingButtonRow extends StatelessWidget {
  const _RatingButtonRow({
    required this.compact,
    required this.signedIn,
    this.review,
    this.onRate,
  });

  final bool compact;
  final bool signedIn;
  final TrackReview? review;
  final ValueChanged<TrackRating>? onRate;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: compact ? 0 : 8,
        children: [
          for (final (rating, name, count, icon, selectedIcon) in [
            (
              TrackRating.like,
              '点赞',
              review?.likes,
              Icons.thumb_up_alt_outlined,
              Icons.thumb_up_alt_rounded,
            ),
            (
              TrackRating.dislike,
              '点踩',
              review?.dislikes,
              Icons.thumb_down_alt_outlined,
              Icons.thumb_down_alt_rounded,
            ),
          ])
            Semantics(
              toggled: review?.myRating == rating,
              child: Tooltip(
                message: signedIn ? name : '登录后$name',
                child: TextButton.icon(
                  onPressed: onRate == null ? null : () => onRate!(rating),
                  style: compact
                      ? TextButton.styleFrom(
                          minimumSize: const Size(44, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        )
                      : null,
                  icon: Icon(
                    review?.myRating == rating ? selectedIcon : icon,
                    size: 16,
                  ),
                  label: Text(
                      compact ? '${count ?? '–'}' : '$name ${count ?? '–'}'),
                ),
              ),
            ),
        ],
      );
}

class TrackReviewPanel extends ConsumerStatefulWidget {
  const TrackReviewPanel({super.key, required this.track});

  final TrackIdentity track;

  @override
  ConsumerState<TrackReviewPanel> createState() => _TrackReviewPanelState();
}

class _TrackReviewPanelState extends ConsumerState<TrackReviewPanel> {
  String? _message;
  bool _failed = false;

  Future<void> _setTag(TrackTag tag, {required bool enabled}) async {
    final controller = ref.read(trackReviewProvider(widget.track).notifier);
    setState(() => _message = null);
    try {
      await controller.setTag(tag, enabled: enabled);
    } catch (error) {
      if (!mounted) return;
      if (error is ApiException && error.statusCode == 401) {
        if (await showAccountLogin(context, ref, force: true) && mounted) {
          ref.invalidate(trackReviewProvider(widget.track));
        }
        return;
      }
      setState(() {
        _failed = true;
        _message = trackReviewError(error, '标签更新失败，请重试');
      });
    }
  }

  Future<void> _pickTag(List<TrackTag> tags) async {
    final userId = ref.read(authProvider).user?.id;
    final tag = await pickTrackTag(context, selected: {
      for (final tag in tags)
        if (tag.mine) tag.id
    });
    if (!mounted || tag == null || ref.read(authProvider).user?.id != userId) {
      return;
    }
    await _setTag(tag, enabled: true);
  }

  Future<void> _suggest() async {
    final api = ref.read(authProvider.notifier).api;
    final result = await showTrackTagEditor<TrackTagSuggestionStatus>(
      context,
      title: '推荐标签',
      submit: (draft) => api.suggestTrackTag(widget.track, draft),
    );
    if (!mounted || result == null) return;
    setState(() {
      _failed = false;
      _message = result.label;
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = trackReviewProvider(widget.track);
    final result = ref.watch(provider);
    if (result.error case ApiException(statusCode: 404)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final auth = ref.watch(authProvider);
    final canEdit = auth.initialized && auth.signedIn && !result.isLoading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Divider(),
        Text('评价与标签', style: theme.textTheme.titleMedium),
        result.when(
          loading: () => const Text('正在读取曲目评价…'),
          error: (error, _) => TextButton.icon(
            onPressed: () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(trackReviewError(error, '评价读取失败，点击重试')),
          ),
          data: (review) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              TrackRatingButtons(track: widget.track),
              if (review.tags.isEmpty)
                const Text('暂无曲目标签')
              else
                Wrap(
                  spacing: 8,
                  children: [
                    for (final tag in review.tags)
                      if (tag.mine)
                        InputChip(
                          label: Text('${tag.name} · ${tag.count}'),
                          tooltip: tag.category?.label ?? tag.name,
                          selected: true,
                          onDeleted: canEdit
                              ? () => _setTag(tag, enabled: false)
                              : null,
                          deleteButtonTooltipMessage: '移除我添加的标签「${tag.name}」',
                        )
                      else
                        Tooltip(
                          message: tag.category?.label ?? tag.name,
                          child:
                              Chip(label: Text('${tag.name} · ${tag.count}')),
                        ),
                  ],
                ),
              if (auth.signedIn)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: canEdit ? () => _pickTag(review.tags) : null,
                      child: const Text('添加标签'),
                    ),
                    TextButton(
                      onPressed: canEdit ? _suggest : null,
                      child: const Text('推荐新标签'),
                    ),
                    if (review.canManageTags)
                      TextButton(
                        onPressed: canEdit
                            ? () => showTrackTagAdmin(context, widget.track)
                            : null,
                        child: const Text('管理标签'),
                      ),
                  ],
                )
              else if (auth.initialized)
                TextButton(
                  onPressed: () => showAccountLogin(context, ref),
                  child: const Text('登录后可添加标签'),
                ),
            ],
          ),
        ),
        if (_message case final message?)
          Semantics(
            liveRegion: true,
            child: Text(message,
                style:
                    _failed ? TextStyle(color: theme.colorScheme.error) : null),
          ),
      ],
    );
  }
}
