typedef TrackIdentity = ({String stationId, String trackId});

enum TrackRating { like, dislike }

enum TrackTagCategory {
  genre('风格'),
  mood('氛围'),
  instrument('乐器'),
  arrangement('编曲与版本'),
  evaluation('评价');

  const TrackTagCategory(this.label);

  final String label;

  static TrackTagCategory? parse(Object? value) =>
      values.where((category) => category.name == value).firstOrNull;
}

class TrackTag {
  const TrackTag({
    required this.id,
    required this.name,
    required this.category,
    this.aliases = '',
    this.active = true,
    this.count = 0,
    this.mine = false,
  });

  final String id;
  final String name;
  final TrackTagCategory? category;
  final String aliases;
  final bool active;
  final int count;
  final bool mine;

  factory TrackTag.fromJson(Map<String, dynamic> json) => TrackTag(
        id: (json['id'] ?? '').toString(),
        name: json['name'] as String? ?? '',
        category: TrackTagCategory.parse(json['category']),
        aliases: json['aliases'] as String? ?? '',
        active: json['active'] != false,
        count: (json['count'] as num?)?.toInt() ?? 0,
        mine: json['mine'] == true,
      );
}

class TrackReview {
  const TrackReview({
    required this.likes,
    required this.dislikes,
    required this.myRating,
    required this.tags,
    required this.canManageTags,
  });

  final int likes;
  final int dislikes;
  final TrackRating? myRating;
  final List<TrackTag> tags;
  final bool canManageTags;

  factory TrackReview.fromJson(Map<String, dynamic> json) => TrackReview(
        likes: (json['likes'] as num?)?.toInt() ?? 0,
        dislikes: (json['dislikes'] as num?)?.toInt() ?? 0,
        myRating: TrackRating.values
            .where((rating) => rating.name == json['myRating'])
            .firstOrNull,
        tags: [
          for (final tag in json['tags'] as List? ?? const [])
            TrackTag.fromJson(tag as Map<String, dynamic>),
        ],
        canManageTags: json['canManageTags'] == true,
      );
}

class TrackTagDraft {
  const TrackTagDraft(this.name, this.category, this.aliases,
      {this.active = true});

  final String name;
  final TrackTagCategory category;
  final String aliases;
  final bool active;

  Map<String, Object> toJson() => {
        'name': name,
        'category': category.name,
        'aliases': aliases,
      };
}

enum TrackTagSuggestionStatus {
  pending('标签推荐已提交，等待审核'),
  approved('该推荐已通过'),
  rejected('该推荐已驳回');

  const TrackTagSuggestionStatus(this.label);

  final String label;
}

class TrackTagSuggestion {
  const TrackTagSuggestion(this.tag, this.track);

  final TrackTag tag;
  final TrackIdentity track;

  factory TrackTagSuggestion.fromJson(Map<String, dynamic> json) =>
      TrackTagSuggestion(TrackTag.fromJson(json), (
        stationId: json['stationId'] as String? ?? '',
        trackId: json['trackId'] as String? ?? '',
      ));
}

class TrackTagPage<T> {
  const TrackTagPage(this.items, this.page, this.hasMore);

  final List<T> items;
  final int page;
  final bool hasMore;

  factory TrackTagPage.fromJson(
    Map<String, dynamic> json,
    String itemKey,
    T Function(Map<String, dynamic>) fromItem,
  ) =>
      TrackTagPage(
        (json[itemKey] as List)
            .cast<Map<String, dynamic>>()
            .map(fromItem)
            .toList(),
        (json['page'] as num?)?.toInt() ?? 1,
        json['hasMore'] == true,
      );
}
