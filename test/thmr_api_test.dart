import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thmr_app/core/api/radio_api.dart' show ApiException;
import 'package:thmr_app/core/api/thmr_api.dart';
import 'package:thmr_app/core/models/models.dart';
import 'package:thmr_app/core/models/track_review.dart';
import 'package:thmr_app/core/state/auth_provider.dart';
import 'package:thmr_app/core/state/app_providers.dart';
import 'package:thmr_app/core/state/collection_cache.dart';

void main() {
  test('vote writes carry the round key and surface a stale round', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <(String, String?, String?)>[];
    server.listen((request) async {
      expect(request.uri.path, '/api/vote');
      final body = await utf8.decoder.bind(request).join();
      final target = body.isEmpty ? request.uri.queryParameters : jsonDecode(body);
      requests.add((request.method, target['stationId'], target['roundKey']));
      request.response
        ..statusCode = 409
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'error': 'vote round changed'}));
      await request.response.close();
    });
    final api = ThmrApi(baseUrl: 'http://127.0.0.1:${server.port}');
    final staleRound = throwsA(
      isA<ApiException>().having((error) => error.statusCode, 'statusCode', 409),
    );
    await expectLater(api.castVote('touhou', roundKey: 'same-song:100'), staleRound);
    await expectLater(api.cancelVote('touhou', roundKey: 'same-song:100'), staleRound);
    expect(requests, [
      ('POST', 'touhou', 'same-song:100'),
      ('DELETE', 'touhou', 'same-song:100'),
    ]);
  });

  test('review mutations use the track channel and support unsetting a rating',
      () async {
    const track = (stationId: 'other', trackId: 'song');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <List<Object?>>[];
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      requests.add([
        request.method, request.uri.path, body.isEmpty ? null : jsonDecode(body),
      ]);
      expect(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer test');
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'likes': 3,
        'dislikes': 1,
        'tags': [{'id': 2, 'name': '钢琴', 'category': 'instrument'}],
      }));
      await request.response.close();
    });
    final api = ThmrApi(baseUrl: 'http://127.0.0.1:${server.port}')
      ..token = 'test';
    final review = await api.trackReview(track);
    expect(review.tags.single.id, '2');
    await api.setTrackRating(track, TrackRating.dislike);
    await api.setTrackRating(track, null);
    await api.setTrackTag(track, '2', enabled: true);
    await api.setTrackTag(track, '2', enabled: false);
    const path = '/api/tracks/other/song/review';
    expect(requests, [
      ['GET', path, null],
      ['POST', '$path/rating', {'rating': 'dislike'}],
      ['POST', '$path/rating', {'rating': null}],
      ['POST', '$path/tags', {'tagId': '2'}],
      ['DELETE', '$path/tags/2', null],
    ]);
  });

  test(
    'library search preserves channel identity, filters and paging',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expect(request.uri.path, '/api/tracks/search');
        expect(request.uri.queryParameters, {
          'stationId': 'touhou',
          'q': '幻想郷',
          'field': 'album',
          'page': '2',
          'pageSize': '50',
          'sort': 'relevance',
          'includeBoundStations': 'true',
        });
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'stationId': 'touhou',
            'page': 2,
            'totalPages': 3,
            'filteredCount': 103,
            'tracks': [
              {'trackId': 'shared', 'stationId': 'other'},
              {'trackId': 'shared'},
            ],
          }),
        );
        await request.response.close();
      });
      final api = ThmrApi(baseUrl: 'http://127.0.0.1:${server.port}');
      final result = await api.searchTracks(
        stationId: 'touhou',
        q: '幻想郷',
        field: LibrarySearchField.album,
        sort: 'relevance',
        includeBoundStations: true,
        page: 2,
      );
      expect(result.tracks.map((track) => track.stationId), [
        'other',
        'touhou',
      ]);
      expect(result.page, 2);
      expect(result.filteredCount, 103);
      expect(result.hasMore, isTrue);
    },
  );

  test('only a valid empty catalog prunes the saved list and details',
      () async {
    final folder = {'id': 'one', 'name': '收藏'};
    Object catalog = [folder];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      final data = switch (request.uri.path) {
        '/api/auth/me' => {
            'user': {'id': 'account'}
          },
        '/api/me/collections' => catalog,
        _ => {'collection': folder, 'items': []},
      };
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(data));
      request.response.close();
    });
    SharedPreferences.setMockInitialValues({'thmr_session_token': 'token'});
    final api = ThmrApi(baseUrl: 'http://127.0.0.1:${server.port}');
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith((ref) => AuthController(client: api)),
    ]);
    addTearDown(container.dispose);
    final ready = container.read(authProvider.notifier);
    await ready.stream.firstWhere((s) => s.initialized);
    const cache = CollectionCache();
    await cache.saveDetail('account', Collection.fromJson(folder), []);
    for (final valid in [
      [folder],
      {
        'collections': [folder]
      },
      {
        'data': [folder]
      }
    ]) {
      catalog = valid;
      expect(
          (await container.refresh(collectionsProvider.future))
              .collections
              .single
              .id,
          'one');
    }
    for (final invalid in [
      {'message': '维护中'},
      '维护中',
      {'data': null},
      [folder, {}]
    ]) {
      catalog = invalid;
      await expectLater(
          container.refresh(collectionsProvider.future), throwsFormatException);
      expect((await cache.readList('account'))?.collections.single.id, 'one');
      expect(await cache.readDetail('account', 'one'), isNotNull);
    }
    catalog = {'collections': []};
    expect((await container.refresh(collectionsProvider.future)).collections,
        isEmpty);
    expect((await cache.readList('account'))?.collections, isEmpty);
    expect(await cache.readDetail('account', 'one'), isNull);
  });

  test('reads the live config switch without matching commented values',
      () async {
    var config = '''
window.RADIO_PUBLIC_CONFIG = {
  baseUrl: "https://radio.test",
  features: { /* vote: false */ vote: true }
};
''';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      expect(request.uri.path, '/config.js');
      expect(request.headers.value(HttpHeaders.cacheControlHeader), 'no-cache');
      request.response.headers.contentType =
          ContentType('application', 'javascript');
      request.response.write(config);
      await request.response.close();
    });
    final api = ThmrApi(baseUrl: 'http://127.0.0.1:${server.port}');
    expect(await api.voteEnabled(), isTrue);

    config = '''
window.RADIO_PUBLIC_CONFIG = {
  "features": {
    // vote: true
    "vote": false
  }
};
''';
    expect(await api.voteEnabled(), isFalse);
  });
}
