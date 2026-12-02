enum AnnouncementTone { standard, info, success, warning, error }

class SiteAnnouncement {
  const SiteAnnouncement({
    required this.title,
    required this.message,
    this.id = '',
    this.tone = AnnouncementTone.standard,
  });

  final String title;
  final String message;
  final String id;
  final AnnouncementTone tone;

  static SiteAnnouncement? fromJson(Object? value) {
    if (value is! Map || value['enabled'] == false) return null;
    final raw = value['message'];
    final message = raw is List
        ? raw.map(_text).where((line) => line.isNotEmpty).join('\n')
        : _text(raw);
    if (message.isEmpty) return null;
    return SiteAnnouncement(
      title: _text(value['title']),
      message: message,
      id: _text(value['id']),
      tone: AnnouncementTone.values
              .where((tone) => tone.name == value['type'])
              .firstOrNull ??
          AnnouncementTone.standard,
    );
  }

  static String _text(Object? value) => value is String ? value.trim() : '';
}

class SiteAnnouncements {
  const SiteAnnouncements({this.header, this.popup, this.marquee});

  final SiteAnnouncement? header;
  final SiteAnnouncement? popup;
  final SiteAnnouncement? marquee;

  bool get hasBanners => header != null || marquee != null;

  factory SiteAnnouncements.fromJson(Map<String, dynamic> json) {
    final popup = SiteAnnouncement.fromJson(json['popup']);
    return SiteAnnouncements(
      header: SiteAnnouncement.fromJson(json['header']),
      popup: popup != null && popup.id.isNotEmpty ? popup : null,
      marquee: SiteAnnouncement.fromJson(json['marquee']),
    );
  }
}
