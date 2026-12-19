import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

class ProgressState {
  final Duration position;
  final Duration? duration;
  // Whether the player itself knows the song's length. Until it does, ExoPlayer treats the stream as
  // unseekable and a seek plays the song from the start while the position jumps ahead.
  final bool seekable;

  ProgressState(this.position, this.duration, {this.seekable = true});

  static Stream<ProgressState> createStream(AudioPlayer player) {
    return Rx.combineLatest3<Duration, Duration?, SequenceState?, ProgressState>(
      player.positionStream,
      player.durationStream,
      player.sequenceStateStream,
      (position, playerDuration, sequenceState) {
        final MediaItem? mediaItem = sequenceState?.currentSource?.tag as MediaItem?;
        final duration = playerDuration ?? mediaItem?.duration;
        return ProgressState(position, duration, seekable: playerDuration != null);
      },
    );
  }
}
