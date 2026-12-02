import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/radio_api.dart';
import '../../core/models/track_review.dart';
import '../../core/state/auth_provider.dart';
import '../../core/theme/thmr_motion.dart';

typedef _TagFilter = ({
  bool admin,
  String query,
  TrackTagCategory? category,
  int page,
});

final _tagPageProvider =
    FutureProvider.autoDispose.family<TrackTagPage<TrackTag>, _TagFilter>(
  (ref, filter) {
    final api = filter.admin
        ? ref.watch(authProvider.notifier).api
        : ref.watch(publicThmrApiProvider);
    if (filter.admin) ref.watch(authProvider.select((state) => state.user?.id));
    final request = CancelToken();
    ref.onDispose(request.cancel);
    return api.trackTags(
      query: filter.query,
      category: filter.category,
      page: filter.page,
      admin: filter.admin,
      cancelToken: request,
    );
  },
);

Future<TrackTag?> pickTrackTag(
  BuildContext context, {
  bool admin = false,
  Set<String> selected = const {},
}) =>
    showThmrDialog<TrackTag>(
      context: context,
      builder: (_) => _TrackTagPicker(admin: admin, selected: selected),
    );

class _TrackTagPicker extends ConsumerStatefulWidget {
  const _TrackTagPicker({required this.admin, required this.selected});

  final bool admin;
  final Set<String> selected;

  @override
  ConsumerState<_TrackTagPicker> createState() => _TrackTagPickerState();
}

class _TrackTagPickerState extends ConsumerState<_TrackTagPicker> {
  final _input = TextEditingController();
  String _query = '';
  TrackTagCategory? _category;
  int _page = 1;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _search() => setState(() {
        _query = _input.text.trim();
        _page = 1;
      });

  @override
  Widget build(BuildContext context) {
    final provider = _tagPageProvider((
      admin: widget.admin,
      query: _query,
      category: _category,
      page: _page,
    ));
    final result = ref.watch(provider);
    return AlertDialog(
      title: Text(widget.admin ? '标签字典' : '选择标签'),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            TextField(
              controller: _input,
              maxLength: 128,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: '标签名称或别名',
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: '搜索标签',
                  onPressed: _search,
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            DropdownButtonFormField<String>(
              initialValue: _category?.name ?? '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: '标签类别'),
              items: [
                const DropdownMenuItem(value: '', child: Text('全部类别')),
                ..._categories,
              ],
              onChanged: (value) {
                setState(() => _category = TrackTagCategory.parse(value));
                _search();
              },
            ),
            result.when(
              loading: () => const LinearProgressIndicator(),
              error: (error, _) => TextButton(
                onPressed: () => ref.invalidate(provider),
                child: Text(trackReviewError(error, '标签读取失败，点击重试')),
              ),
              data: (page) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (page.items.isEmpty)
                    const Text('没有找到标签')
                  else
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final tag in page.items)
                          Tooltip(
                            message: tag.aliases.isEmpty
                                ? tag.category?.label ?? tag.name
                                : tag.aliases,
                            child: ActionChip(
                              label: Text(
                                  tag.active ? tag.name : '${tag.name}（停用）'),
                              onPressed: widget.selected.contains(tag.id)
                                  ? null
                                  : () => Navigator.of(context).pop(tag),
                            ),
                          ),
                      ],
                    ),
                  if (page.page > 1 || page.hasMore)
                    TagPageControls(
                      page: page.page,
                      hasMore: page.hasMore,
                      onPage: (value) => setState(() => _page = value),
                    ),
                ],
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

final _categories = [
  for (final category in TrackTagCategory.values)
    DropdownMenuItem(value: category.name, child: Text(category.label)),
];

class TagPageControls extends StatelessWidget {
  const TagPageControls({
    super.key,
    required this.page,
    required this.hasMore,
    required this.onPage,
  });

  final int page;
  final bool hasMore;
  final ValueChanged<int>? onPage;

  @override
  Widget build(BuildContext context) => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          IconButton(
            tooltip: '上一页',
            onPressed:
                onPage == null || page <= 1 ? null : () => onPage!(page - 1),
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          Text('第 $page 页'),
          IconButton(
            tooltip: '下一页',
            onPressed:
                onPage == null || !hasMore ? null : () => onPage!(page + 1),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      );
}

Future<T?> showTrackTagEditor<T>(
  BuildContext context, {
  required String title,
  required Future<T> Function(TrackTagDraft) submit,
  TrackTag? tag,
}) =>
    showThmrDialog<T>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _TrackTagEditor<T>(title: title, submit: submit, tag: tag),
    );

class _TrackTagEditor<T> extends StatefulWidget {
  const _TrackTagEditor({
    required this.title,
    required this.submit,
    required this.tag,
  });

  final String title;
  final Future<T> Function(TrackTagDraft) submit;
  final TrackTag? tag;

  @override
  State<_TrackTagEditor<T>> createState() => _TrackTagEditorState<T>();
}

class _TrackTagEditorState<T> extends State<_TrackTagEditor<T>> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.tag?.name);
  late final _aliases = TextEditingController(text: widget.tag?.aliases);
  late var _category = widget.tag?.category ?? TrackTagCategory.evaluation;
  late var _active = widget.tag?.active ?? true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _aliases.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.submit(TrackTagDraft(
          _name.text.trim(), _category, _aliases.text.trim(),
          active: _active));
      if (mounted) Navigator.of(context).pop(result);
    } catch (error) {
      if (mounted) {
        setState(() => _error = trackReviewError(error, '提交失败，请重试'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(widget.title),
        scrollable: true,
        content: SizedBox(
          width: 400,
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                TextFormField(
                  controller: _name,
                  enabled: !_busy,
                  maxLength: 64,
                  decoration:
                      const InputDecoration(labelText: '标签名称', counterText: ''),
                  validator: (text) =>
                      text == null || text.trim().isEmpty ? '请输入标签名称' : null,
                ),
                DropdownButtonFormField<String>(
                  initialValue: _category.name,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '标签类别'),
                  items: _categories,
                  onChanged: _busy
                      ? null
                      : (value) => setState(
                          () => _category = TrackTagCategory.parse(value)!),
                ),
                TextFormField(
                  controller: _aliases,
                  enabled: !_busy,
                  maxLength: 255,
                  decoration: const InputDecoration(
                      labelText: '别名（可选）', counterText: ''),
                ),
                if (widget.tag != null)
                  SwitchListTile.adaptive(
                    title: const Text('启用标签'),
                    value: _active,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _active = value),
                  ),
                if (_error case final message?)
                  Semantics(
                    liveRegion: true,
                    child: Text(message,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? '提交中…' : '提交'),
          ),
        ],
      ));
}

String trackReviewError(Object error, String fallback) => switch (error) {
      ApiException(statusCode: 401) => '登录已过期，请重新登录',
      ApiException(statusCode: 403) => '当前账号没有此操作权限',
      ApiException(:final message) when message.isNotEmpty => message,
      _ => fallback,
    };
