import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/models/site_announcements.dart';
import 'package:thmr_app/core/theme/thmr_theme.dart';
import 'package:thmr_app/shared/markdown/markdown_view.dart';
import 'package:thmr_app/shared/widgets/site_announcements.dart';

void main() {
  test('announcements normalize multiline content and require a popup ID', () {
    final notices = SiteAnnouncements.fromJson({
      'header': {
        'type': 'warning',
        'title': '维护',
        'message': [' **通告** ', '', 2]
      },
      'popup': {'message': '无标识的弹窗'},
      'marquee': {
        'message': ['频道一', '频道二']
      },
    });
    expect(notices.header?.tone, AnnouncementTone.warning);
    expect(notices.header?.message, '**通告**');
    expect(notices.popup, isNull);
    expect(notices.marquee?.message, '频道一\n频道二');
  });

  testWidgets('marquee displays readable Markdown text and can pause',
      (tester) async {
    const notices = SiteAnnouncements(
      header: SiteAnnouncement(title: '维护通知', message: '**直播状态**'),
      marquee: SiteAnnouncement(
        title: '',
        message: '- **频道更新**\n- [详情](https://example.com)',
      ),
    );
    await tester.pumpWidget(MaterialApp(
      theme: ThmrTheme.dark(),
      home: const Scaffold(
        body: Padding(
          padding: EdgeInsets.all(12),
          child: SiteAnnouncementBanners(notices: notices),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MarkdownView), findsOneWidget);
    expect(find.text('频道更新 · 详情'), findsNWidgets(2));
    await tester.tap(find.byTooltip('暂停跑马灯'));
    await tester.pumpAndSettle();
    expect(find.text('频道更新 · 详情'), findsOneWidget);
    expect(find.byTooltip('播放跑马灯'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('popup waits for the tab and remembers earlier dismissals',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'thmr-dismissed-announcement': 'old'});
    const notice =
        SiteAnnouncement(id: 'new', title: '电台更新', message: '**已上线**');
    const legacyNotice =
        SiteAnnouncement(id: 'old', title: '旧通知', message: '旧版本中已关闭');
    const laterNotice =
        SiteAnnouncement(id: 'later', title: '维护通知', message: '稍后维护');
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    Widget app(String name, SiteAnnouncement notice) => ProviderScope(
          key: ValueKey(name),
          child: MaterialApp(
            theme: ThmrTheme.light(),
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: active,
                builder: (context, visible, child) =>
                    TickerMode(enabled: visible, child: child!),
                child: SiteAnnouncementPopup(notice: notice),
              ),
            ),
          ),
        );
    await tester.pumpWidget(app('first', notice));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    active.value = true;
    await tester.pumpAndSettle();
    expect(find.text('电台更新'), findsOneWidget);
    expect(find.byType(MarkdownView), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getStringList('thmr-dismissed-announcement-ids'),
        containsAll(['old', 'new']));
    await tester.pumpWidget(app('later', laterNotice));
    await tester.pumpAndSettle();
    expect(find.text('维护通知'), findsOneWidget);
    await tester.tap(find.text('不再显示此公告'));
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(preferences.getStringList('thmr-dismissed-announcement-ids'),
        isNot(contains('later')));
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pumpWidget(app('restart-later', laterNotice));
    await tester.pumpAndSettle();
    expect(find.text('维护通知'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(app('restart', notice));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pumpWidget(app('legacy', legacyNotice));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
