import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/theme/thmr_motion.dart';

import '../../shared/widgets/loading_skeleton.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/focus_outline.dart';
import '../../shared/widgets/thmr_menu.dart';
import '../../core/api/radio_api.dart';
import '../../core/input/app_commands.dart';
import '../../core/api/network_failure.dart';
import '../../core/models/models.dart';
import '../../core/platform/mobile_presentation.dart';
import '../../core/state/auth_provider.dart';
import '../../core/state/app_providers.dart';
import '../../core/state/channel_provider.dart';
import '../../core/theme/thmr_theme.dart';
import '../../shared/widgets/thmr_panel.dart';
import '../../shared/widgets/track_cover.dart';
import '../../shared/widgets/network_notice.dart';
import '../account/login_flow.dart';
import '../track/track_details.dart';

const _sortOptions = <(String, String)>[
  ('relevance', '按相关性'),
  ('title', '按曲名'),
  ('artist', '按艺术家'),
  ('path', '按路径'),
  ('duration-desc', '时长 · 长→短'),
  ('duration-asc', '时长 · 短→长'),
];

/// 曲库搜索(经账号后端代理 Radio 后端)。
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _controller = TextEditingController();
  final _tracks = <(String, String), LibraryTrack>{};
  String _sort = 'relevance';
  LibrarySearchField _field = LibrarySearchField.all;
  bool _includeBoundStations = true;
  String? _submittedQuery;
  LibrarySearchPage? _result;
  Object? _error;
  CancelToken? _request;

  @override
  void dispose() {
    _request?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _resetSearch() {
    _request?.cancel();
    setState(() {
      _request = null;
      _submittedQuery = null;
      _result = null;
      _tracks.clear();
      _error = null;
    });
  }

  Future<void> _submitSearch({bool forceLogin = false}) async {
    ref.read(librarySearchFocusProvider).unfocus();
    if (forceLogin || !ref.read(authProvider).signedIn) {
      if (!await showAccountLogin(context, ref, force: forceLogin) ||
          !mounted) {
        return;
      }
    }
    await _search(_controller.text.trim());
  }

  void _refreshSearch() {
    final query = _submittedQuery;
    if (query != null) _search(query);
  }

  void _searchFromDetail((LibrarySearchField, String) filter) {
    if (!mounted) return;
    final (field, query) = filter;
    _controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    setState(() => _field = field);
    _search(query);
  }

  Future<void> _search(String query, {int page = 1}) async {
    if (!ref.read(authProvider).signedIn) return;
    final stationId = ref.read(activeStationIdProvider);
    _request?.cancel();
    final request = CancelToken();
    setState(() {
      _request = request;
      _error = null;
      if (page == 1) {
        _submittedQuery = query;
        _result = null;
        _tracks.clear();
      }
    });
    try {
      final api = ref.read(authProvider.notifier).api;
      final result = await api.searchTracks(
        stationId: stationId,
        q: query,
        field: _field,
        sort: query.isEmpty && _sort == 'relevance' ? 'title' : _sort,
        includeBoundStations: _includeBoundStations,
        page: page,
        cancelToken: request,
      );
      if (!mounted || _request != request) return;
      setState(() {
        _result = result;
        for (final track in result.tracks) {
          final source = track.stationId.isEmpty ? stationId : track.stationId;
          _tracks[(source, track.trackId)] = track;
        }
      });
    } catch (e) {
      if (!mounted || _request != request) return;
      setState(() => _error = e);
    } finally {
      if (mounted && _request == request) {
        setState(() => _request = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activeStationIdProvider, (_, __) => _refreshSearch());
    ref.listen(
      authProvider.select((auth) => auth.user?.id),
      (_, __) => _resetSearch(),
    );
    final auth = ref.watch(authProvider);
    final theme = Theme.of(context);
    final tokens = theme.thmr;
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    // 与和风磨砂卡片保持同一材质层级，避免浅色纯白过硬或深色过淡。
    final controlBg = tokens.panelBg.withValues(alpha: isDark ? 0.78 : 0.86);
    final sortActive = _sort != 'relevance';
    const controlRadius = 12.0;

    final sortButton = ThmrMenuButton<String>(
      initialValue: _sort,
      tooltip: '排序',
      onSelected: (v) {
        setState(() => _sort = v);
        _refreshSearch();
      },
      itemBuilder: (_) => [
        for (final (v, label) in _sortOptions)
          PopupMenuItem(
            value: v,
            child: AncestorFocusOutline(
              child: Text(
                label,
                style: v == _sort
                    ? theme.textTheme.bodyMedium?.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w700,
                      )
                    : null,
              ),
            ),
          ),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: sortActive ? tokens.accentSoft : controlBg,
          borderRadius: BorderRadius.circular(controlRadius),
          border: Border.all(
            color: sortActive
                ? accent.withValues(alpha: 0.48)
                : tokens.panelBorder,
          ),
        ),
        child: Center(
          child: Icon(
            Icons.sort_rounded,
            size: 20,
            color: sortActive ? accent : tokens.mutedInk,
          ),
        ),
      ),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'THMR 音乐数据库',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FocusOutline(
                    radius: controlRadius,
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _controller,
                      builder: (context, value, _) {
                        final border = OutlineInputBorder(
                          borderRadius: BorderRadius.circular(controlRadius),
                          borderSide: BorderSide(color: tokens.panelBorder),
                        );
                        return TextField(
                          focusNode: ref.watch(librarySearchFocusProvider),
                          controller: _controller,
                          textInputAction: TextInputAction.search,
                          textAlignVertical: TextAlignVertical.center,
                          onSubmitted: (_) => _submitSearch(),
                          onTapOutside: (_) =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.25,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            fillColor: controlBg,
                            constraints: const BoxConstraints(minHeight: 44),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            prefixIcon: IconButton(
                              tooltip: '搜索曲库',
                              onPressed:
                                  auth.initialized ? _submitSearch : null,
                              icon: const Icon(Icons.search_rounded, size: 20),
                              color: tokens.mutedInk,
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 44,
                            ),
                            suffixIcon: value.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空',
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 36,
                                      minHeight: 36,
                                    ),
                                    icon: Icon(
                                      Icons.cancel_rounded,
                                      size: 18,
                                      color: tokens.mutedInk.withValues(
                                        alpha: 0.78,
                                      ),
                                    ),
                                    onPressed: () {
                                      _controller.clear();
                                      _resetSearch();
                                    },
                                  ),
                            suffixIconConstraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 44,
                            ),
                            hintText: switch (_field) {
                              LibrarySearchField.all => '搜索曲名 / 艺术家 / 专辑…',
                              LibrarySearchField.artist => '搜索艺术家…',
                              LibrarySearchField.album => '搜索专辑…',
                            },
                            border: border,
                            enabledBorder: border,
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                controlRadius,
                              ),
                              borderSide: BorderSide(
                                color: accent.withValues(alpha: 0.72),
                                width: 1.4,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (hasIosPresentation && usesPhoneLayout(context, ref))
                  sortButton
                else
                  FocusOutline(radius: controlRadius, child: sortButton),
              ],
            ),
            const SizedBox(height: 12),
            if (auth.signedIn) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ThmrMenuButton<LibrarySearchField>(
                    initialValue: _field,
                    tooltip: '搜索字段',
                    onSelected: (field) {
                      setState(() => _field = field);
                      _refreshSearch();
                    },
                    itemBuilder: (_) => [
                      for (final field in LibrarySearchField.values)
                        PopupMenuItem(
                          value: field,
                          child: AncestorFocusOutline(child: Text(field.label)),
                        ),
                    ],
                    child: _SearchFilterLabel(_field.label),
                  ),
                  ThmrMenuButton<bool>(
                    initialValue: _includeBoundStations,
                    tooltip: '搜索频道范围',
                    onSelected: (includeBoundStations) {
                      setState(
                        () => _includeBoundStations = includeBoundStations,
                      );
                      _refreshSearch();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: true,
                        child: AncestorFocusOutline(child: Text('全部可用频道')),
                      ),
                      PopupMenuItem(
                        value: false,
                        child: AncestorFocusOutline(child: Text('当前频道')),
                      ),
                    ],
                    child: _SearchFilterLabel(
                      _includeBoundStations ? '全部可用频道' : '当前频道',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(child: _buildBody(context)),
            ] else if (auth.initialized)
              Expanded(
                child: _NotSignedIn(
                  onSignIn: () => showAccountLogin(context, ref),
                ),
              )
            else
              const Expanded(child: TrackListSkeleton()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.thmr.mutedInk,
    );
    final result = _result;
    final error = _error;
    final loading = _request != null;
    if (result == null) {
      if (loading) return const TrackListSkeleton();
      if (error != null) {
        if (error is ApiException && error.statusCode == 401) {
          return _NotSignedIn(
            message: '登录已过期，请重新登录后搜索',
            onSignIn: () => _submitSearch(forceLogin: true),
          );
        }
        final offline = isNetworkFailure(error);
        return NetworkIssueView(
          onRetry: _refreshSearch,
          networkFailure: offline,
          message: offline ? '曲库搜索需要联网。请检查网络连接后重试。' : '暂时无法搜索曲库，请稍后重试。',
        );
      }
      return Center(
        child: TextButton.icon(
          onPressed: () => _search(''),
          icon: const Icon(Icons.library_music_outlined),
          label: const Text('浏览全部曲目'),
        ),
      );
    }
    if (_tracks.isEmpty) {
      return Center(child: Text('没有找到相关曲目', style: secondary));
    }
    final channels = ref.watch(channelCatalogProvider).valueOrNull ?? [];
    final names = {for (final channel in channels) channel.id: channel.name};
    final tracks = _tracks.entries.toList(growable: false);
    void loadMore() => _search(_submittedQuery!, page: result.page + 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            '已显示 ${tracks.length} / ${result.filteredCount} 首',
            style: secondary,
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView.separated(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: tracks.length + (result.hasMore ? 1 : 0),
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              if (i == tracks.length) {
                return Center(
                  child: TextButton(
                    onPressed: loading ? null : loadMore,
                    child: Text(
                      loading
                          ? '正在加载…'
                          : error != null
                              ? '加载失败，重试下一页'
                              : '加载更多',
                    ),
                  ),
                );
              }
              final MapEntry(key: key, value: track) = tracks[i];
              final stationId = key.$1;
              return _LibraryTile(
                key: ValueKey(key),
                track: track,
                stationId: stationId,
                stationName: names[stationId] ?? stationId,
                onSearch: _searchFromDetail,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SearchFilterLabel extends StatelessWidget {
  const _SearchFilterLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.thmr.panelSoft,
        border: Border.all(color: theme.thmr.panelBorder),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          const Icon(Icons.expand_more_rounded, size: 16),
        ],
      ),
    );
  }
}

class _LibraryTile extends ConsumerWidget {
  const _LibraryTile({
    super.key,
    required this.track,
    required this.stationId,
    required this.stationName,
    required this.onSearch,
  });

  final LibraryTrack track;
  final String stationId;
  final String stationName;
  final ValueChanged<(LibrarySearchField, String)> onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.thmr.mutedInk,
    );
    final credits = [track.artist, track.album]
        .where((part) => part.isNotEmpty)
        .join(' · ');
    return ThmrPanel(
      onTap: () => showTrackDetails(
        context,
        track: track,
        stationId: stationId,
        stationName: stationName,
        durationSec: track.durationSec,
        onSearch: onSearch,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          TrackCover(url: track.coverUrl, size: 46, radius: 8),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                if (credits.isNotEmpty)
                  Text(
                    credits,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: secondary,
                  ),
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Text(
                        stationName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: secondary,
                      ),
                    ),
                    if (track.durationSec != null)
                      Text(
                        formatDuration(track.durationSec),
                        style: secondary?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '添加到收藏夹',
            icon: const Icon(Icons.bookmark_add_outlined, size: 20),
            onPressed: () => _showAddDialog(context, ref),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddDialog(BuildContext context, WidgetRef ref) async {
    if (!await showAccountLogin(context, ref) || !context.mounted) return;
    showModalBottomSheet<void>(
      sheetAnimationStyle: ThmrMotion.style(context),
      context: context,
      builder: (_) => _AddToCollectionSheet(track: track, stationId: stationId),
    );
  }
}

/// 添加到收藏夹(选夹)。
class _AddToCollectionSheet extends ConsumerStatefulWidget {
  const _AddToCollectionSheet({required this.track, required this.stationId});

  final LibraryTrack track;
  final String stationId;

  @override
  ConsumerState<_AddToCollectionSheet> createState() =>
      _AddToCollectionSheetState();
}

class _AddToCollectionSheetState extends ConsumerState<_AddToCollectionSheet> {
  List<Collection>? _collections;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _collections = null;
    });
    try {
      final api = ref.read(authProvider.notifier).api;
      final collections = await api.collections();
      if (!mounted) return;
      setState(() => _collections = collections);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  Future<void> _add(Collection c) async {
    if (!ref.read(authProvider).signedIn) {
      await _retryAfterLogin();
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(writeCollectionProvider)((api) => api.addToCollection(c.id,
          stationId: widget.stationId, trackId: widget.track.trackId));
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context)
          .showThmrSnackBar(context, SnackBar(content: Text('已加入「${c.name}」')));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 401) {
        await _retryAfterLogin();
        return;
      }
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context,
          SnackBar(
              content:
                  Text(e.statusCode == 409 ? '已在该收藏夹中' : '添加失败:${e.message}')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showThmrSnackBar(
          context, const SnackBar(content: Text('网络异常,稍后再试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retryAfterLogin() async {
    if (await showAccountLogin(context, ref, force: true) && mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final collections = _collections;
    final error = _error;
    final expired = error is ApiException && error.statusCode == 401;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
            child: Text('添加到收藏夹',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(22),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Text(expired ? '登录已过期，请重新登录' : '收藏夹加载失败'),
                  if (expired)
                    TextButton(
                        onPressed: _retryAfterLogin, child: const Text('登录'))
                  else
                    TextButton(onPressed: _load, child: const Text('重试')),
                ],
              ),
            )
          else if (collections == null)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (collections.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: TextButton(
                onPressed: () {
                  ref.read(appTabProvider.notifier).state = 2;
                  Navigator.of(context).pop();
                },
                child: const Text('前往「收藏」新建收藏夹'),
              ),
            )
          else
            Flexible(
                child: ListView.builder(
              shrinkWrap: true,
              itemCount: collections.length,
              itemBuilder: (context, index) {
                final c = collections[index];
                return FocusOutline(
                    child: ListTile(
                  leading: Icon(
                    c.share.enabled
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: Text(c.name),
                  subtitle: Text('${c.itemCount} 首'),
                  onTap: _busy ? null : () => _add(c),
                ));
              },
            )),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}

class _NotSignedIn extends StatelessWidget {
  const _NotSignedIn({
    required this.onSignIn,
    this.message = '曲库搜索需要登录后使用',
  });

  final VoidCallback onSignIn;
  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).thmr;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_outline_rounded, size: 40, color: tokens.mutedInk),
          const SizedBox(height: 12),
          Text(
            message,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: tokens.mutedInk),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: onSignIn, child: const Text('登录')),
        ],
      ),
    );
  }
}
