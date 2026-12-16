import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/opensubsonic_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:shared_preferences/shared_preferences.dart';

const host = 'http://polaris.test:5050';
const testToken = 'session-token';

const hunted = 'collection/Khemmis/Hunted';
const aboveTheWater = '$hunted/01 - Above The Water.mp3';
const candlelight = '$hunted/02 - Candlelight.mp3';

const albumId = 'al_aaaaaaaaaaaaaaaaaaaaa';
const songId = 'so_bbbbbbbbbbbbbbbbbbbbb';
const otherSongId = 'so_ccccccccccccccccccccc';
const coverId = 'al_aaaaaaaaaaaaaaaaaaaaa';

// What a server answers, for a request
typedef Answer = ({int status, String body});

Answer ok(Map<String, dynamic> content) => (
      status: 200,
      body: jsonEncode({
        'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...content}
      })
    );

Answer failed(int code) => (
      status: 200,
      body: jsonEncode({
        'subsonic-response': {
          'status': 'failed',
          'error': {'code': code, 'message': 'Nope'}
        }
      })
    );

Answer notFound() => (status: 404, body: '');

Answer plain(Object json) => (status: 200, body: jsonEncode(json));

Map<String, dynamic> albumEntry({String name = 'Hunted', String id = albumId}) => {
      'id': id,
      'name': name,
      'artist': 'Khemmis',
      'artists': [
        {'id': 'ar_dddddddddddddddddddd', 'name': 'Khemmis'}
      ],
      'coverArt': coverId,
      'year': 2016,
    };

Map<String, dynamic> songEntry({String id = songId, String path = aboveTheWater}) => {
      'id': id,
      'path': path,
      'title': 'Above The Water',
      'track': 1,
      'discNumber': 2,
      'artist': 'Khemmis',
      'artists': [
        {'id': 'ar_dddddddddddddddddddd', 'name': 'Khemmis'},
        {'id': 'ar_eeeeeeeeeeeeeeeeeeee', 'name': 'Guest'},
      ],
      'albumArtists': [
        {'id': 'ar_dddddddddddddddddddd', 'name': 'Khemmis'}
      ],
      'album': 'Hunted',
      'year': 2016,
      'coverArt': coverId,
      'duration': 321,
      'genres': [
        {'name': 'Doom'},
        {'name': 'Metal'}
      ],
      'recordLabels': [
        {'name': 'Nuclear Blast'}
      ],
      'contributors': [
        {
          'role': 'composer',
          'artist': {'name': 'Composer'}
        },
        {
          'role': 'lyricist',
          'artist': {'name': 'Lyricist'}
        },
        {
          'role': 'producer',
          'artist': {'name': 'Producer'}
        },
      ],
    };

/// A server that answers each request with what a test says
class FakeServer extends http.BaseClient {
  final List<http.BaseRequest> requests = [];
  Answer Function(Uri url) answer = (_) => notFound();

  List<String> get paths => requests.map((r) => r.url.path).toList();

  List<http.BaseRequest> to(String path) => requests.where((r) => r.url.path == path).toList();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final reply = answer(request.url);
    return http.StreamedResponse(Stream.value(utf8.encode(reply.body)), reply.status);
  }
}

class FakeConnection extends connection.Manager {
  int version;
  FakeConnection(http.Client client, {this.version = 8}) : super(httpClient: client);

  @override
  String? get url => host;

  @override
  int? get apiVersion => version;
}

class FakeAuthentication extends authentication.Manager {
  String? sessionToken = testToken;
  FakeAuthentication(http.Client client, connection.Manager connection)
      : super(httpClient: client, connectionManager: connection);

  @override
  String? get token => sessionToken;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeServer server;
  late FakeAuthentication auth;
  late FakeConnection connectionManager;
  late CollectionCache cache;
  late OpenSubsonicClient client;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = FakeServer();
    connectionManager = FakeConnection(server);
    auth = FakeAuthentication(server, connectionManager);
    cache = CollectionCache(Collection());
    client = OpenSubsonicClient(
      httpClient: server,
      connectionManager: connectionManager,
      authenticationManager: auth,
      collectionCache: cache,
    );
  });

  group('OpenSubsonicClient', () {
    test('signs in with the session token, in the URL only', () async {
      server.answer = (_) => ok({
            'albumList2': {'album': []}
          });
      await client.recent(offset: 0);

      final request = server.requests.single;
      expect(request.url.path, '/rest/getAlbumList2');
      expect(request.url.queryParameters['auth_token'], testToken);
      // The server refuses requests with several credentials
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.url.queryParameters['v'], '1.16.1');
      expect(request.url.queryParameters['c'], 'polaris-android');
      expect(request.url.queryParameters['f'], 'json');
    });

    test('lists the newest albums, from the offset', () async {
      server.answer = (_) => ok({
            'albumList2': {
              'album': [albumEntry(), albumEntry(name: 'Other', id: 'al_fffffffffffffffffffff')]
            }
          });
      final albums = (await client.recent(offset: 200))!;

      final query = server.requests.single.url.queryParameters;
      expect(query['type'], 'newest');
      expect(query['offset'], '200');
      expect(int.parse(query['size']!), greaterThan(0));

      expect(albums.map((a) => a.name), ['Hunted', 'Other']);
      expect(albums[0].mainArtists, ['Khemmis']);
      expect(albums[0].artwork, coverId);
      expect(albums[0].year, 2016);
    });

    test('lists no albums when there are none', () async {
      server.answer = (_) => ok({'albumList2': {}});
      expect(await client.recent(offset: 0), isEmpty);
    });

    test('opens an album it has seen listed, with its songs', () async {
      server.answer = (url) => url.path.endsWith('getAlbumList2')
          ? ok({
              'albumList2': {
                'album': [albumEntry()]
              }
            })
          : ok({
              'album': {
                ...albumEntry(),
                'song': [songEntry()]
              }
            });
      await client.recent(offset: 0);
      final album = (await client.getAlbum('Hunted', ['Khemmis']))!;

      expect(server.paths, ['/rest/getAlbumList2', '/rest/getAlbum']);
      expect(server.to('/rest/getAlbum').single.url.queryParameters['id'], albumId);
      expect(album.name, 'Hunted');
      expect(album.mainArtists, ['Khemmis']);
      expect(album.artwork, coverId);
      expect(album.songs, hasLength(1));
    });

    test('looks an album up when it has not been seen listed (lists are remembered between visits)', () async {
      server.answer = (url) => switch (url.path) {
            '/rest/search3' => ok({
                'searchResult3': {
                  'album': [albumEntry(name: 'Hunted Remixes', id: 'al_ggggggggggggggggggggg'), albumEntry()]
                }
              }),
            _ => ok({
                'album': {
                  ...albumEntry(),
                  'song': [songEntry()]
                }
              }),
          };
      final album = (await client.getAlbum('Hunted', ['Khemmis']))!;

      expect(server.paths, ['/rest/search3', '/rest/getAlbum']);
      final search = server.requests.first.url.queryParameters;
      expect(search['query'], 'Hunted');
      expect(search['songCount'], '0');
      expect(server.to('/rest/getAlbum').single.url.queryParameters['id'], albumId);
      expect(album.songs.single.path, aboveTheWater);

      // Now it knows
      await client.getAlbum('Hunted', ['Khemmis']);
      expect(server.to('/rest/search3'), hasLength(1));
    });

    test('knows albums by name and artists together', () async {
      server.answer = (_) => ok({
            'searchResult3': {
              'album': [albumEntry()]
            }
          });
      // Same name, other artist: not the album it found
      expect(await client.getAlbum('Hunted', ['Somebody Else']), isNull);
      expect(server.to('/rest/getAlbum'), isEmpty);
    });

    test('maps the songs of an album', () async {
      server.answer = (url) => url.path.endsWith('search3')
          ? ok({
              'searchResult3': {
                'album': [albumEntry()]
              }
            })
          : ok({
              'album': {
                ...albumEntry(),
                'song': [
                  songEntry(),
                  {'id': otherSongId, 'path': candlelight, 'title': 'Candlelight'},
                ]
              }
            });
      final album = (await client.getAlbum('Hunted', ['Khemmis']))!;

      final song = album.songs[0];
      expect(song.path, aboveTheWater);
      expect(song.title, 'Above The Water');
      expect(song.trackNumber, 1);
      expect(song.discNumber, 2);
      expect(song.artists, ['Khemmis', 'Guest']);
      expect(song.albumArtists, ['Khemmis']);
      expect(song.album, 'Hunted');
      expect(song.year, 2016);
      expect(song.artwork, coverId);
      expect(song.duration, 321);
      expect(song.genres, ['Doom', 'Metal']);
      expect(song.labels, ['Nuclear Blast']);
      expect(song.composers, ['Composer']);
      expect(song.lyricists, ['Lyricist']);

      // Songs with little information are fine
      final sparse = album.songs[1];
      expect(sparse.title, 'Candlelight');
      expect(sparse.artists, isEmpty);
      expect(sparse.genres, isEmpty);
      expect(sparse.trackNumber, isNull);
      expect(sparse.artwork, isNull);
    });

    test('remembers the songs it was given in the collection cache', () async {
      server.answer = (url) => url.path.endsWith('search3')
          ? ok({
              'searchResult3': {
                'album': [albumEntry()]
              }
            })
          : ok({
              'album': {
                ...albumEntry(),
                'song': [songEntry()]
              }
            });
      await client.getAlbum('Hunted', ['Khemmis']);
      expect(cache.getSong(host, aboveTheWater)?.title, 'Above The Water');
    });

    test('streams songs it has seen, by id', () async {
      expect(client.getAudioURI(aboveTheWater), isNull, reason: 'its id is not known yet');

      server.answer = (url) => url.path.endsWith('search3')
          ? ok({
              'searchResult3': {
                'album': [albumEntry()]
              }
            })
          : ok({
              'album': {
                ...albumEntry(),
                'song': [songEntry()]
              }
            });
      await client.getAlbum('Hunted', ['Khemmis']);

      final uri = client.getAudioURI(aboveTheWater)!;
      expect(uri.toString(), startsWith('$host/rest/stream?'));
      expect(uri.queryParameters['id'], songId);
      expect(uri.queryParameters['auth_token'], testToken);
      expect(client.getAudioURI(candlelight), isNull);
    });

    test('shows covers by id, at the size asked for', () {
      final tiny = client.getImageURI(coverId, ArtworkSize.tiny)!;
      expect(tiny.path, '/rest/getCoverArt');
      expect(tiny.queryParameters['id'], coverId);
      expect(tiny.queryParameters['size'], '64');
      expect(tiny.queryParameters['auth_token'], testToken);
      expect(client.getImageURI(coverId, ArtworkSize.small)!.queryParameters['size'], '400');
    });

    test('leaves images that are paths to the Polaris API', () {
      expect(client.getImageURI('collection/Khemmis/Hunted/Folder.jpg', ArtworkSize.small), isNull);
      expect(client.getImageURI('al_tooshort', ArtworkSize.small), isNull);
      expect(client.getImage('collection/Khemmis/Hunted/Folder.jpg', ArtworkSize.small), isNull);
      expect(isRestArtworkId(coverId), isTrue);
      expect(isRestArtworkId('so_bbbbbbbbbbbbbbbbbbbbb'), isTrue);
      expect(isRestArtworkId('al_aaaaaaaaaaaaaaaaaaaaa.jpg'), isFalse);
    });

    test('loads a cover with a request', () async {
      server.answer = (_) => (status: 200, body: 'image');
      final response = await client.getImage(coverId, ArtworkSize.small)!;
      expect(response.statusCode, 200);
      expect(server.requests.single.url.path, '/rest/getCoverArt');
      expect(server.requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('leaves everything to the Polaris API when the server has no OpenSubsonic API', () async {
      server.answer = (_) => notFound();
      expect(await client.recent(offset: 0), isNull);
      expect(await client.getAlbum('Hunted', ['Khemmis']), isNull);
      // It does not ask again
      expect(server.requests, hasLength(2 - 1));
      expect(client.getAudioURI(aboveTheWater), isNull);
      expect(client.getImageURI(coverId, ArtworkSize.small), isNull);
    });

    test('stops asking when the server says it does not support it', () async {
      for (final code in [0, 41, 42, 43, 44]) {
        server.requests.clear();
        auth.sessionToken = 'token-$code';
        server.answer = (_) => failed(code);
        expect(await client.recent(offset: 0), isNull, reason: 'error $code');
        expect(await client.recent(offset: 0), isNull);
        expect(server.requests, hasLength(1), reason: 'error $code');
      }
    });

    test('keeps asking when a single request cannot be answered', () async {
      server.answer = (_) => failed(70);
      expect(await client.recent(offset: 0), isNull);
      expect(await client.recent(offset: 0), isNull);
      expect(server.requests, hasLength(2));
    });

    test('finds the session invalid when the credentials are refused', () async {
      server.answer = (_) => failed(40);
      await expectLater(client.recent(offset: 0), throwsA(APIError.unauthorized));
    });

    test('finds the session invalid when the server answers 401', () async {
      server.answer = (_) => (status: 401, body: '');
      await expectLater(client.recent(offset: 0), throwsA(APIError.unauthorized));
    });

    test('does not mistake an answer that is not from an OpenSubsonic API for one', () async {
      server.answer = (_) => (status: 200, body: '<html>Welcome</html>');
      expect(await client.recent(offset: 0), isNull);
    });

    test('does nothing without a session', () async {
      auth.sessionToken = null;
      expect(await client.recent(offset: 0), isNull);
      expect(await client.getAlbum('Hunted', ['Khemmis']), isNull);
      expect(server.requests, isEmpty);
      auth.sessionToken = '';
      expect(await client.recent(offset: 0), isNull);
      expect(client.getImageURI(coverId, ArtworkSize.small), isNull);
      expect(server.requests, isEmpty);
    });

    test('tries again in a new session after finding the API missing', () async {
      server.answer = (_) => notFound();
      expect(await client.recent(offset: 0), isNull);

      server.answer = (_) => ok({'albumList2': {}});
      expect(await client.recent(offset: 0), isNull, reason: 'same session');

      auth.sessionToken = 'another-token';
      expect(await client.recent(offset: 0), isEmpty);
    });

    test('lets network errors through, since the Polaris API would fail too', () async {
      final failing = _FailingServer();
      final failingClient = OpenSubsonicClient(
        httpClient: failing,
        connectionManager: FakeConnection(failing),
        authenticationManager: FakeAuthentication(failing, FakeConnection(failing)),
        collectionCache: cache,
      );
      await expectLater(failingClient.recent(offset: 0), throwsA(APIError.networkError));
    });
  });

  group('APIClient', () {
    late APIClient api;

    APIClient make() => APIClient(
          httpClient: server,
          collectionCache: cache,
          connectionManager: connectionManager,
          authenticationManager: auth,
        );

    // A server with both APIs
    Answer both(Uri url) {
      switch (url.path) {
        case '/rest/getAlbumList2':
          return ok({
            'albumList2': {
              'album': [albumEntry()]
            }
          });
        case '/rest/search3':
          return ok({
            'searchResult3': {
              'album': [albumEntry()]
            }
          });
        case '/rest/getAlbum':
          return ok({
            'album': {
              ...albumEntry(),
              'song': [songEntry()]
            }
          });
        case '/rest/getCoverArt':
          return (status: 200, body: 'image');
        case '/api/albums/recent':
        case '/api/recent': // Version 7
          return plain([
            {
              'name': 'From Polaris',
              'main_artists': ['Khemmis']
            }
          ]);
      }
      if (url.path.startsWith('/api/album/')) {
        return plain({
          'name': 'Hunted',
          'main_artists': ['Khemmis'],
          'songs': [
            {'path': aboveTheWater, 'title': 'From Polaris'}
          ],
        });
      }
      if (url.path.startsWith('/api/thumbnail/')) {
        return (status: 200, body: 'image');
      }
      return notFound();
    }

    setUp(() {
      api = make();
    });

    test('lists recent albums with the OpenSubsonic API', () async {
      server.answer = both;
      final albums = await api.recent(offset: 0);
      expect(albums.single.name, 'Hunted');
      expect(server.paths, ['/rest/getAlbumList2']);
    });

    test('lists recent albums with the Polaris API when the server has no OpenSubsonic API', () async {
      server.answer = (url) => url.path.startsWith('/rest') ? notFound() : both(url);
      final albums = await api.recent(offset: 0);
      expect(albums.single.name, 'From Polaris');
      expect(server.paths, ['/rest/getAlbumList2', '/api/albums/recent']);

      // And it does not try the OpenSubsonic API again
      await api.recent(offset: 1);
      expect(server.to('/rest/getAlbumList2'), hasLength(1));
    });

    test('opens albums with the OpenSubsonic API, and then streams their songs from it', () async {
      server.answer = both;
      expect(api.getAudioURI(aboveTheWater).path, '/api/audio/${Uri.encodeComponent(aboveTheWater)}');

      final album = await api.getAlbum('Hunted', ['Khemmis']);
      expect(album.songs.single.title, 'Above The Water');
      expect(server.paths.where((p) => p.startsWith('/api/')), isEmpty);

      final uri = api.getAudioURI(aboveTheWater);
      expect(uri.path, '/rest/stream');
      expect(uri.queryParameters['id'], songId);
    });

    test('streams songs from the Polaris API until it has seen their ids', () {
      final uri = api.getAudioURI(aboveTheWater);
      expect(uri.path, '/api/audio/${Uri.encodeComponent(aboveTheWater)}');
      expect(uri.queryParameters['auth_token'], testToken);
    });

    test('opens albums with the Polaris API when the server has no OpenSubsonic API', () async {
      server.answer = (url) => url.path.startsWith('/rest') ? notFound() : both(url);
      final album = await api.getAlbum('Hunted', ['Khemmis']);
      expect(album.songs.single.title, 'From Polaris');
      expect(api.getAudioURI(aboveTheWater).path, startsWith('/api/audio/'));
    });

    test('loads covers by id with the OpenSubsonic API, and images by path with the Polaris API', () async {
      server.answer = both;
      await api.getImage(coverId, ArtworkSize.small);
      expect(server.paths.last, '/rest/getCoverArt');

      await api.getImage('collection/Khemmis/Hunted/Folder.jpg', ArtworkSize.small);
      expect(server.paths.last, startsWith('/api/thumbnail/'));

      expect(api.getImageURI(coverId, ArtworkSize.tiny).path, '/rest/getCoverArt');
      expect(api.getImageURI('collection/Khemmis/Hunted/Folder.jpg', ArtworkSize.tiny).path,
          startsWith('/api/thumbnail/'));
    });

    test('does not use the OpenSubsonic API with older servers', () async {
      connectionManager.version = 7;
      server.answer = both;
      // Version 7 has its own formats, which this server does not speak: only where it asks matters
      for (final request in [
        () => api.recent(offset: 0),
        () => api.getAlbum('Hunted', ['Khemmis'])
      ]) {
        try {
          await request();
        } catch (_) {}
      }
      expect(server.requests, isNotEmpty);
      expect(server.paths.where((p) => p.startsWith('/rest')), isEmpty);
      expect(api.getAudioURI(aboveTheWater).path, startsWith('/api/audio/'));
    });
  });
}

class _FailingServer extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    throw Exception('no network');
  }
}
