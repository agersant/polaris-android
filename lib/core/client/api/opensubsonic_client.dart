import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/client/base_http.dart';
import 'package:polaris/core/connection.dart' as connection;

const _restVersion = '1.16.1';
const _clientName = 'polaris-android';
const _albumListPageSize = 100;
const _albumSearchSize = 50;

// What the OpenSubsonic API calls things: opaque ids, such as `so_...` for songs and `al_...` for
// albums, which are also what it uses to name cover art.
final _restId = RegExp(r'^(so|al|ar|pl|di)_[A-Za-z0-9_-]{21}$');

const _pixelsByArtworkSize = {
  ArtworkSize.tiny: 64,
  ArtworkSize.small: 400,
};

/// Whether `artwork` (as found in a song or album) is an OpenSubsonic cover art id, as opposed to
/// the path of an image in the collection, which is what the Polaris API uses.
bool isRestArtworkId(String artwork) => _restId.hasMatch(artwork);

/// Browses albums, plays songs and shows cover art with the OpenSubsonic API (`/rest`) of the
/// Polaris server.
///
/// The rest of this app knows songs by path and albums by name and artists, and the OpenSubsonic API
/// knows them by opaque ids. This client remembers which id goes with which, from every response
/// that carried both. What it does not know (yet) is left to the Polaris API: methods that fetch
/// data return null for that, and the callers use the Polaris API instead. The same goes when the
/// server has no OpenSubsonic API to offer.
///
/// It signs in with the session token that the app already has, which the server accepts on `/rest`
/// whether or not the API is turned on for other apps. The token is sent in the URL only: the
/// server refuses requests that carry more than one credential.
class OpenSubsonicClient extends BaseHttpClient {
  final authentication.Manager authenticationManager;
  final CollectionCache collectionCache;

  final Map<String, String> _songIds = {};
  final Map<String, String> _albumIds = {};

  // The server and session for which the API was found to be missing, so that it is not asked again
  String? _unavailableFor;

  OpenSubsonicClient({
    required http.Client httpClient,
    required connection.Manager connectionManager,
    required this.collectionCache,
    required this.authenticationManager,
  }) : super(httpClient: httpClient, connectionManager: connectionManager);

  String get _sessionKey => '${connectionManager.url}|${authenticationManager.token}';

  bool get _canTry {
    final token = authenticationManager.token;
    return connectionManager.url != null && token != null && token.isNotEmpty && _unavailableFor != _sessionKey;
  }

  Uri _uri(String method, [Map<String, String?> params = const {}]) {
    final base = Uri.parse('${connectionManager.url}/rest/$method');
    return base.replace(queryParameters: {
      'v': _restVersion,
      'c': _clientName,
      'f': 'json',
      for (final entry in params.entries)
        if (entry.value != null) entry.key: entry.value!,
      'auth_token': authenticationManager.token ?? '',
    });
  }

  /// Calls a method of the API. Null means that the API cannot answer, and that the Polaris API
  /// should be asked instead.
  Future<Map<String, dynamic>?> _call(String method, [Map<String, String?> params = const {}]) async {
    if (!_canTry) {
      return null;
    }

    final List<int> bytes;
    try {
      bytes = await completeRequest(Method.get, _uri(method, params).toString());
    } on APIError catch (e) {
      if (e == APIError.requestFailed) {
        // Not there (404), or broken: this server cannot do it
        _unavailableFor = _sessionKey;
        return null;
      }
      rethrow;
    }

    final Map<String, dynamic> body;
    try {
      body = (json.decode(utf8.decode(bytes)) as Map<String, dynamic>)['subsonic-response'] as Map<String, dynamic>;
    } catch (e) {
      _unavailableFor = _sessionKey;
      return null;
    }

    if (body['status'] != 'ok') {
      final code = (body['error'] as Map<String, dynamic>?)?['code'];
      switch (code) {
        case 40: // Credentials not accepted: the session is no longer valid
          throw APIError.unauthorized;
        case 0: // Not supported
        case 41:
        case 42:
        case 43:
        case 44:
          _unavailableFor = _sessionKey;
          return null;
        default:
          // For this request only (an album that is gone, for example)
          return null;
      }
    }
    return body;
  }

  List<String> _artistNames(Map<String, dynamic> item) {
    final names = (item['artists'] as List<dynamic>?)?.map((a) => a['name'] as String).toList() ?? [];
    if (names.isNotEmpty) {
      return names;
    }
    final artist = item['artist'];
    return artist is String ? [artist] : [];
  }

  List<String> _contributors(Map<String, dynamic> song, String role) {
    return (song['contributors'] as List<dynamic>? ?? [])
        .where((c) => c['role'] == role)
        .map((c) => c['artist']['name'] as String)
        .toList();
  }

  dto.Song _song(Map<String, dynamic> child) {
    final path = child['path'] as String;
    _songIds[path] = child['id'] as String;
    return dto.Song(path: path)
      ..trackNumber = child['track']
      ..discNumber = child['discNumber']
      ..title = child['title']
      ..artists = _artistNames(child)
      ..albumArtists = (child['albumArtists'] as List<dynamic>? ?? []).map((a) => a['name'] as String).toList()
      ..lyricists = _contributors(child, 'lyricist')
      ..composers = _contributors(child, 'composer')
      ..genres = (child['genres'] as List<dynamic>? ?? []).map((g) => g['name'] as String).toList()
      ..labels = (child['recordLabels'] as List<dynamic>? ?? []).map((l) => l['name'] as String).toList()
      ..year = child['year']
      ..album = child['album']
      ..artwork = child['coverArt']
      ..duration = child['duration'];
  }

  String _albumKey(String name, List<String> mainArtists) => '$name\u000c${mainArtists.join('\u000c')}';

  dto.AlbumHeader _albumHeader(Map<String, dynamic> album) {
    final name = album['name'] as String;
    final mainArtists = _artistNames(album);
    _albumIds[_albumKey(name, mainArtists)] = album['id'] as String;
    return dto.AlbumHeader(name: name, mainArtists: mainArtists)
      ..artwork = album['coverArt']
      ..year = album['year'];
  }

  // The id of an album. The app remembers album lists between visits, so the id may have to be looked up.
  Future<String?> _albumId(String name, List<String> mainArtists) async {
    final known = _albumIds[_albumKey(name, mainArtists)];
    if (known != null || name.isEmpty) {
      return known;
    }
    final body = await _call('search3', {
      'query': name,
      'albumCount': '$_albumSearchSize',
      'artistCount': '0',
      'songCount': '0',
    });
    for (final album in (body?['searchResult3']?['album'] as List<dynamic>? ?? [])) {
      _albumHeader(album);
    }
    return _albumIds[_albumKey(name, mainArtists)];
  }

  /// The newest albums, or null when the Polaris API has to be used.
  Future<List<dto.AlbumHeader>?> recent({required int offset}) async {
    final body = await _call('getAlbumList2', {
      'type': 'newest',
      'offset': '$offset',
      'size': '$_albumListPageSize',
    });
    if (body == null) {
      return null;
    }
    return (body['albumList2']?['album'] as List<dynamic>? ?? []).map((a) => _albumHeader(a)).toList();
  }

  /// An album with its songs, or null when the Polaris API has to be used.
  Future<dto.Album?> getAlbum(String name, List<String> mainArtists) async {
    final id = await _albumId(name, mainArtists);
    if (id == null) {
      return null;
    }
    final body = await _call('getAlbum', {'id': id});
    final album = body?['album'] as Map<String, dynamic>?;
    if (album == null) {
      return null;
    }

    final header = _albumHeader(album);
    final songs = (album['song'] as List<dynamic>? ?? []).map((s) => _song(s)).toList();
    final host = connectionManager.url;
    if (host != null) {
      collectionCache.putSongs(host, songs);
    }
    return dto.Album(name: header.name, mainArtists: header.mainArtists)
      ..artwork = header.artwork
      ..year = header.year
      ..songs = songs;
  }

  /// Where a song can be streamed from, or null when the Polaris API has to be used (the id of the
  /// song has not been seen).
  Uri? getAudioURI(String path) {
    final id = _songIds[path];
    if (id == null || !_canTry) {
      return null;
    }
    return _uri('stream', {'id': id});
  }

  /// Where a cover can be loaded from, or null when the Polaris API has to be used (the artwork is
  /// the path of an image, not the id of a cover).
  Uri? getImageURI(String artwork, ArtworkSize size) {
    if (!isRestArtworkId(artwork) || !_canTry) {
      return null;
    }
    return _uri('getCoverArt', {'id': artwork, 'size': '${_pixelsByArtworkSize[size]}'});
  }

  Future<http.StreamedResponse>? getImage(String artwork, ArtworkSize size) {
    final uri = getImageURI(artwork, size);
    return uri == null ? null : makeRequest(Method.get, uri.toString());
  }
}
