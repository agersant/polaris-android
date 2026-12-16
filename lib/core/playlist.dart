import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/client/app_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/media_item.dart';
import 'package:uuid/uuid.dart';

// The queue lives in the audio player itself (just_audio 0.10 dropped ConcatenatingAudioSource).
class Playlist {
  String? _name;
  final Uuid uuid;
  final connection.Manager connectionManager;
  final AppClient appClient;
  final AudioPlayer audioPlayer;

  String? get name => _name;

  Playlist({
    required this.uuid,
    required this.connectionManager,
    required this.appClient,
    required this.audioPlayer,
  }) {
    connectionManager.addListener(() {
      if (connectionManager.state == connection.State.disconnected) {
        clear();
      }
    });
  }

  Future queueLast(List<String> songs, {bool autoPlay = true}) async {
    final bool wasEmpty = audioPlayer.audioSources.isEmpty;
    await audioPlayer.addAudioSources(await _makeAudioSources(songs));
    if (wasEmpty && autoPlay) {
      audioPlayer.play();
    }
  }

  Future queueNext(List<String> songs) async {
    final bool wasEmpty = audioPlayer.audioSources.isEmpty;
    final int insertIndex = wasEmpty ? 0 : 1 + (audioPlayer.currentIndex ?? -1);
    await audioPlayer.insertAudioSources(insertIndex, await _makeAudioSources(songs));
    if (wasEmpty) {
      audioPlayer.play();
    }
  }

  Future moveSong(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= audioPlayer.audioSources.length ||
        newIndex < 0 ||
        newIndex > audioPlayer.audioSources.length) {
      return;
    }
    final int insertIndex = oldIndex > newIndex ? newIndex : newIndex - 1;
    await audioPlayer.moveAudioSource(oldIndex, insertIndex);
  }

  Future removeSong(int index) async {
    await audioPlayer.removeAudioSourceAt(index);
  }

  setName(String? newName) {
    _name = newName;
  }

  Future clear() async {
    _name = null;
    await audioPlayer.clearAudioSources();
  }

  List<String> getSongs() {
    return audioPlayer.sequence.map((e) => (e.tag as MediaItem).getSongPath()).toList().cast<String>();
  }

  Future<List<AudioSource>> _makeAudioSources(List<String> songs) async {
    final futureAudioSources = songs.map((s) async => await appClient.getAudio(s, uuid.v4()));
    return (await Future.wait(futureAudioSources)).whereType<AudioSource>().toList();
  }
}
