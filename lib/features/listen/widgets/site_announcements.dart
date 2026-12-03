import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/models/site_announcements.dart';
import '../../../core/state/auth_provider.dart';
import '../../../core/theme/thmr_motion.dart';
import '../../../shared/markdown/markdown_document.dart';
import '../../../shared/markdown/markdown_view.dart';
import '../../../shared/widgets/thmr_panel.dart';

final siteAnnouncementsProvider =
    FutureProvider.autoDispose<SiteAnnouncements>((ref) {
  final api = ref.watch(publicThmrApiProvider);
  final request = CancelToken();
  ref.onDispose(request.cancel);
  return api.siteAnnouncements(cancelToken: request);
});

final _seenPopupIds = Provider((ref) => <String>{});
const _legacyDismissedPopupKey = 'thmr-dismissed-announcement';
const _dismissedPopupIdsKey = 'thmr-dismissed-announcement-ids';

class SiteAnnouncementBanners extends StatelessWidget {
  const SiteAnnouncementBanners({super.key, required this.notices});

  final SiteAnnouncements notices;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (notices.header case final header?) _HeaderNotice(header),
          if (notices.marquee case final marquee?)
            _MarqueeNotice(key: ValueKey(marquee.message), notice: marquee),
          const SizedBox(height: 4),
        ],
      );
}

class _HeaderNotice extends StatelessWidget {
  const _HeaderNotice(this.notice);

  final SiteAnnouncement notice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, color) = switch (notice.tone) {
      AnnouncementTone.standard => (
          Icons.campaign_outlined,
          theme.colorScheme.primary
        ),
      AnnouncementTone.info => (Icons.info_outline, theme.colorScheme.primary),
      AnnouncementTone.success => (
          Icons.check_circle_outline,
          theme.colorScheme.tertiary
        ),
      AnnouncementTone.warning => (
          Icons.warning_amber_rounded,
          theme.colorScheme.error
        ),
      AnnouncementTone.error => (Icons.error_outline, theme.colorScheme.error),
    };
    return ThmrPanel(
      padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8, right: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, color: color, size: 19),
          ),
          Expanded(
            child: Semantics(
              liveRegion: notice.tone == AnnouncementTone.warning ||
                  notice.tone == AnnouncementTone.error,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  if (notice.title.isNotEmpty)
                    Text(notice.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 66),
                    child: SingleChildScrollView(
                      primary: false,
                      child: MarkdownView(
                        data: notice.message,
                        style: theme.textTheme.bodySmall,
                        onLinkTap: (url) => _openLink(context, url),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _openNoticeButton(context, notice),
        ],
      ),
    );
  }
}

class _MarqueeNotice extends StatefulWidget {
  const _MarqueeNotice({super.key, required this.notice});

  final SiteAnnouncement notice;

  @override
  State<_MarqueeNotice> createState() => _MarqueeNoticeState();
}

class _MarqueeNoticeState extends State<_MarqueeNotice>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  late final _text = markdownPlainText(widget.notice.message);
  bool _paused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAnimation();
  }

  void _updateAnimation() {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final visible = TickerMode.valuesOf(context).enabled;
    if (reduced || _paused || !visible || _text.isEmpty) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(
        period:
            Duration(milliseconds: math.max(18000, 5000 + _text.length * 220)),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_text.isEmpty) return const SizedBox.shrink();
    final reduced = MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final Widget body;
    if (_paused || reduced) {
      body = Text(_text,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: style);
    } else {
      body = Semantics(
        label: _text,
        excludeSemantics: true,
        child: LayoutBuilder(builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(text: _text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final width =
              math.max(painter.width.ceilToDouble() + 32, constraints.maxWidth);
          painter.dispose();
          return ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              fit: OverflowBoxFit.deferToChild,
              maxWidth: double.infinity,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) => Transform.translate(
                  offset: Offset(-width * _controller.value, 0),
                  child: child,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var copy = 0; copy < 2; copy++)
                      SizedBox(
                        width: width,
                        child: Text(_text,
                            style: style, maxLines: 1, softWrap: false),
                      ),
                  ],
                ),
              ),
            ),
          );
        }),
      );
    }
    return ThmrPanel(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        spacing: 4,
        children: [
          Icon(Icons.campaign_outlined,
              size: 18, color: theme.colorScheme.primary),
          Expanded(child: body),
          if (!reduced)
            IconButton(
              tooltip: _paused ? '播放跑马灯' : '暂停跑马灯',
              onPressed: () {
                setState(() => _paused = !_paused);
                _updateAnimation();
              },
              icon: Icon(
                  _paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
            ),
          _openNoticeButton(context, widget.notice),
        ],
      ),
    );
  }
}

class SiteAnnouncementPopup extends ConsumerStatefulWidget {
  const SiteAnnouncementPopup({super.key, this.notice});

  final SiteAnnouncement? notice;

  @override
  ConsumerState<SiteAnnouncementPopup> createState() =>
      _SiteAnnouncementPopupState();
}

class _SiteAnnouncementPopupState extends ConsumerState<SiteAnnouncementPopup> {
  bool _handling = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) {
      if (mounted && widget.notice != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  bool get _canShow =>
      TickerMode.valuesOf(context).enabled &&
      ModalRoute.isCurrentOf(context) == true &&
      ThmrMotion.viewVisible;

  Future<void> _show(SiteAnnouncement notice) async {
    if (!mounted || _handling || !_canShow || widget.notice?.id != notice.id) {
      return;
    }
    final seen = ref.read(_seenPopupIds);
    if (seen.contains(notice.id)) return;

    _handling = true;
    try {
      SharedPreferences? preferences;
      final dismissed = <String>{};
      try {
        preferences = await SharedPreferences.getInstance();
        dismissed
            .addAll(preferences.getStringList(_dismissedPopupIdsKey) ?? []);
        final legacyId = preferences.getString(_legacyDismissedPopupKey);
        if (legacyId != null) dismissed.add(legacyId);
      } catch (_) {
        // 本地偏好不可访问时，仍可在本次会话中查看和关闭公告。
      }
      if (!mounted || !_canShow || widget.notice?.id != notice.id) return;
      seen.add(notice.id);
      if (dismissed.contains(notice.id)) return;
      final remember = await showThmrDialog<bool>(
        context: context,
        builder: (_) => _NoticeDialog(notice: notice, rememberChoice: true),
      );
      if (remember == true) {
        try {
          await preferences
              ?.setStringList(_dismissedPopupIdsKey, [...dismissed, notice.id]);
        } catch (_) {
          // 关闭记录已保留到本次会话结束。
        }
      }
    } finally {
      _handling = false;
      if (mounted && widget.notice?.id != notice.id) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final authReady =
        ref.watch(authProvider.select((state) => state.initialized));
    final notice = widget.notice;
    if (notice != null && authReady && _canShow && !_handling) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _show(notice));
    }
    return const SizedBox.shrink();
  }
}

class _NoticeDialog extends StatefulWidget {
  const _NoticeDialog({required this.notice, this.rememberChoice = false});

  final SiteAnnouncement notice;
  final bool rememberChoice;

  @override
  State<_NoticeDialog> createState() => _NoticeDialogState();
}

class _NoticeDialogState extends State<_NoticeDialog> {
  bool _remember = true;

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(widget.notice.title.isEmpty ? '电台公告' : widget.notice.title),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MarkdownView(
                data: widget.notice.message,
                onLinkTap: (url) => _openLink(context, url),
              ),
              if (widget.rememberChoice)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('不再显示此公告'),
                  value: _remember,
                  onChanged: (value) =>
                      setState(() => _remember = value ?? true),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_remember),
            child: Text(widget.rememberChoice ? '知道了' : '关闭'),
          ),
        ],
      );
}

Widget _openNoticeButton(BuildContext context, SiteAnnouncement notice) =>
    IconButton(
      tooltip: '查看完整公告',
      icon: const Icon(Icons.open_in_full_rounded, size: 18),
      onPressed: () => showThmrDialog<bool>(
        context: context,
        builder: (_) => _NoticeDialog(notice: notice),
      ),
    );

Future<void> _openLink(BuildContext context, Uri url) async {
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } catch (_) {
    // 浏览器不可用时保留公告。
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showThmrSnackBar(context, const SnackBar(content: Text('无法打开系统浏览器')));
  }
}
