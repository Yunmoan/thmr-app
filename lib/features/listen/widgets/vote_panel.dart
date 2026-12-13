import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/theme/thmr_motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/radio_api.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/state/auth_provider.dart';
import '../../../core/state/channel_provider.dart';
import '../../../core/state/station_provider.dart';
import '../../../core/theme/thmr_theme.dart';
import '../../account/login_flow.dart';

class VotePanel extends ConsumerStatefulWidget {
  const VotePanel({super.key, required this.status, this.switching = false});

  final StationStatus status;
  final bool switching;

  @override
  ConsumerState<VotePanel> createState() => _VotePanelState();
}

class _VotePanelState extends ConsumerState<VotePanel> {
  String? _pendingLabel;
  AsyncValue<VoteStatus>? _lastResult;

  @override
  Widget build(BuildContext context) {
    final latestResult = ref.watch(voteStatusProvider);
    if (!widget.switching) _lastResult = latestResult;
    final result = _lastResult ?? latestResult;
    final vote = result.asData?.value;
    final (signedIn, initialized) = ref.watch(
        authProvider.select((auth) => (auth.signedIn, auth.initialized)));
    final round =
        vote?.matchesTrack(widget.status.station.id, widget.status.current) ==
                true
            ? vote?.round
            : null;
    final canVote = round != null &&
        vote?.roundKey != null &&
        round.threshold > 0 &&
        !round.actionTaken;
    final pendingLabel = _pendingLabel;
    final theme = Theme.of(context);
    final tokens = theme.thmr;
    final accent = theme.colorScheme.primary;
    final String detail;
    if (round?.actionTaken == true) {
      detail = '已请求切歌';
    } else if (canVote) {
      detail = '${round.votes} / ${round.threshold} 票';
    } else if (round != null && round.threshold <= 0) {
      detail = '本频道暂未开放投票';
    } else if (result.hasError) {
      final error = result.error;
      detail = error is ApiException && error.statusCode == 400
          ? '本频道暂未开放投票'
          : '投票状态读取失败';
    } else {
      detail = widget.status.current == null || vote?.active == false
          ? '等待当前曲目'
          : '正在同步投票';
    }

    final buttonLabel = pendingLabel ??
        (!signedIn
            ? '登录后投票'
            : canVote && vote!.myVote
                ? '撤回'
                : '投一票');
    final labels =
        signedIn ? const ['投一票', '撤回', '投票中…', '撤回中…'] : const ['登录后投票'];
    final labelStyle = theme.filledButtonTheme.style?.textStyle?.resolve({}) ??
        theme.textTheme.labelLarge;
    final buttonPadding =
        (theme.filledButtonTheme.style?.padding?.resolve({}) ??
                const EdgeInsets.symmetric(horizontal: 24))
            .resolve(Directionality.of(context));
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(
            text: text, style: DefaultTextStyle.of(context).style.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final labelWidth = labels
        .map((label) => measure(label, labelStyle))
        .reduce((a, b) => a > b ? a : b);
    final buttonWidth =
        (labelWidth + buttonPadding.horizontal).clamp(64.0, double.infinity);
    final hasProgress = round != null && round.threshold > 0;

    Widget content(double width) {
      final button = SizedBox(
          width: buttonWidth,
          child: FilledButton.tonal(
            onPressed: !widget.switching &&
                    pendingLabel == null &&
                    initialized &&
                    (!signedIn || canVote)
                ? signedIn
                    ? () => _submit(vote!)
                    : () => showAccountLogin(context, ref)
                : null,
            style: FilledButton.styleFrom(
              textStyle: labelStyle,
              backgroundColor:
                  vote?.myVote == true ? tokens.accentSoft : tokens.fieldBg,
              foregroundColor: tokens.ink,
              side: BorderSide(
                  color: vote?.myVote == true ? accent : tokens.panelBorder),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7)),
            ),
            child: Semantics(
                liveRegion: pendingLabel != null,
                child: Text(buttonLabel, maxLines: 1, softWrap: false)),
          ));
      final info = Row(children: [
        Icon(Icons.how_to_vote_outlined, size: 21, color: accent),
        const SizedBox(width: 9),
        Expanded(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text('投票切歌',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
              Tooltip(
                  message: detail,
                  child: Text(detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: tokens.mutedInk))),
              const SizedBox(height: 4),
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: ExcludeSemantics(
                      excluding: !hasProgress,
                      child: LinearProgressIndicator(
                        value: hasProgress
                            ? (round.votes / round.threshold).clamp(0.0, 1.0)
                            : 0,
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(2),
                        backgroundColor: tokens.panelBorder,
                      ))),
            ])),
      ]);
      // 加载、结果和错误状态共用排列方式。大字号时使用第二行，为状态文字留出空间。
      final minimumInfoWidth = 30 + measure('投票切歌', labelStyle);
      if (width < minimumInfoWidth + 8 + buttonWidth) {
        return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              info,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: button),
            ]);
      }
      return Row(
          children: [Expanded(child: info), const SizedBox(width: 8), button]);
    }

    return LayoutBuilder(
        builder: (_, constraints) => content(constraints.maxWidth));
  }

  Future<void> _submit(VoteStatus displayed) async {
    if (_pendingLabel != null) return;
    final userId = ref.read(authProvider).user?.id;
    if (userId == null) {
      await showAccountLogin(context, ref);
      return;
    }

    final stationId = displayed.stationId;
    final roundKey = displayed.roundKey;
    if (roundKey == null) return;
    final withdrawal = displayed.myVote;
    final failure = withdrawal ? '撤回失败，请稍后重试' : '投票失败，请稍后重试';
    setState(() => _pendingLabel = withdrawal ? '撤回中…' : '投票中…');
    try {
      final enabled = await ref.refresh(voteEnabledProvider.future);
      if (!mounted || !_sameSession(stationId, userId)) return;
      if (!enabled) {
        _notify('投票已暂停');
        return;
      }
      final latest = await ref.refresh(voteStatusProvider.future);
      if (!mounted || !_sameSession(stationId, userId)) return;
      if (ref.read(voteEnabledProvider).asData?.value != true) return;
      final current = ref.read(stationProvider).status?.current;
      if (!displayed.matchesTrack(stationId, current) ||
          !latest.matchesTrack(stationId, current) ||
          latest.roundKey != roundKey ||
          latest.round?.actionTaken != false ||
          (latest.round?.threshold ?? 0) <= 0) {
        _notify('投票轮次已更新，请确认后重试');
        return;
      }
      if (withdrawal != latest.myVote) {
        _notify('投票状态已更新');
        return;
      }

      final api = ref.read(authProvider.notifier).api;
      final bool skipTriggered;
      if (withdrawal) {
        await api.cancelVote(stationId, roundKey: roundKey);
        skipTriggered = false;
      } else {
        skipTriggered = await api.castVote(stationId, roundKey: roundKey);
      }
      if (!mounted || !_sameSession(stationId, userId)) return;
      if (skipTriggered) {
        _notify('票数已达阈值，已请求切换下一首');
        unawaited(ref.read(stationProvider.notifier).refresh());
      } else if (displayed.matchesTrack(
          stationId, ref.read(stationProvider).status?.current)) {
        _notify(withdrawal ? '已撤回投票' : '已投票');
      }
    } on ApiException catch (error) {
      if (!mounted || !_sameSession(stationId, userId)) return;
      if (error.statusCode == 409) {
        _notify('投票轮次已更新，请确认后重试');
        unawaited(ref.read(stationProvider.notifier).refresh());
      } else if (error.statusCode == 401) {
        await showAccountLogin(context, ref, force: true);
      } else {
        _notify(failure);
      }
    } catch (_) {
      if (mounted && _sameSession(stationId, userId)) {
        _notify(failure);
      }
    } finally {
      if (mounted) {
        setState(() => _pendingLabel = null);
        ref.invalidate(voteStatusProvider);
      }
    }
  }

  bool _sameSession(String stationId, String userId) =>
      ref.read(activeStationIdProvider) == stationId &&
      ref.read(authProvider).user?.id == userId;

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showThmrSnackBar(context, SnackBar(content: Text(message)));
  }
}
