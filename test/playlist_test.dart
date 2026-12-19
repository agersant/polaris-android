import 'harness.dart';
import 'mock/http_client.dart' as client;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/playlist.dart';

const songA = '${client.aegeusDirectoryPath}/a.mp3';
const songB = '${client.aegeusDirectoryPath}/b.mp3';
const songC = '${client.aegeusDirectoryPath}/c.mp3';
const songD = '${client.aegeusDirectoryPath}/d.mp3';

Future<Playlist> queued(List<String> songs) async {
  await Harness.reconnect();
  final connectionManager = getIt<connection.Manager>();
  final authenticationManager = getIt<authentication.Manager>();
  for (var i = 0; i < 100 && !(connectionManager.isConnected() && authenticationManager.isAuthenticated()); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(authenticationManager.isAuthenticated(), isTrue);
  final playlist = getIt<Playlist>();
  await playlist.queueLast(songs, autoPlay: false);
  return playlist;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Queueing songs adds them in order', () async {
    final playlist = await queued([songA, songB]);
    await playlist.queueLast([songC], autoPlay: false);
    expect(playlist.getSongs(), [songA, songB, songC]);
  });

  test('Moving a song down puts it at the new index', () async {
    final playlist = await queued([songA, songB, songC, songD]);
    await playlist.moveSong(0, 2);
    expect(playlist.getSongs(), [songB, songC, songA, songD]);
  });

  test('Moving a song up puts it at the new index', () async {
    final playlist = await queued([songA, songB, songC, songD]);
    await playlist.moveSong(3, 1);
    expect(playlist.getSongs(), [songA, songD, songB, songC]);
  });

  test('Moving to an invalid index does nothing', () async {
    final playlist = await queued([songA, songB]);
    await playlist.moveSong(0, 2);
    await playlist.moveSong(-1, 0);
    expect(playlist.getSongs(), [songA, songB]);
  });

  test('Removing and clearing songs', () async {
    final playlist = await queued([songA, songB, songC]);
    await playlist.removeSong(1);
    expect(playlist.getSongs(), [songA, songC]);
    await playlist.clear();
    expect(playlist.getSongs(), isEmpty);
  });

  test('Queue next inserts after the current song', () async {
    final playlist = await queued([songA, songB, songD]);
    final current = getIt<AudioPlayer>().currentIndex ?? 0;
    await playlist.queueNext([songC]);
    final songs = playlist.getSongs();
    expect(songs.length, 4);
    expect(songs[current + 1], songC);
  });

  test('Play now plays the song and keeps the rest of the queue', () async {
    final playlist = await queued([songA, songB, songD]);
    final player = getIt<AudioPlayer>();
    final current = player.currentIndex ?? 0;
    await playlist.playNow([songC]);
    final songs = playlist.getSongs();
    expect(songs.length, 4);
    expect(songs[current + 1], songC);
    expect(player.currentIndex, current + 1);
    expect(player.playing, isTrue);
  });
}
