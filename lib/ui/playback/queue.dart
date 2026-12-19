import 'dart:math';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart' hide Placeholder;
import 'package:get_it/get_it.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/client/app_client.dart';
import 'package:polaris/core/playlist.dart';
import 'package:polaris/ui/utils/animated_equalizer.dart';
import 'package:polaris/ui/utils/context_menu.dart';
import 'package:polaris/ui/utils/error_message.dart';
import 'package:polaris/ui/utils/placeholder.dart';
import 'package:polaris/ui/utils/thumbnail.dart';
import 'package:polaris/ui/utils/format.dart';
import 'package:polaris/ui/strings.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/media_item.dart';
import 'package:provider/provider.dart';

final getIt = GetIt.instance;

const songHeight = 64.0;

class QueuePage extends StatefulWidget {
  const QueuePage({super.key});

  @override
  State<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends State<QueuePage> {
  ScrollController? _scrollController;

  // While a drag-to-reorder is being applied, show the order the user asked for. just_audio reports
  // the queue partway through a move, which used to make songs jump around for a moment.
  List<IndexedAudioSource>? _pendingOrder;

  @override
  void dispose() {
    _scrollController?.dispose();
    super.dispose();
  }

  // Created once, scrolled so the current song is in view. Recreating it on every queue update reset
  // the scroll position whenever a song changed.
  ScrollController _scrollControllerFor(int currentIndex, int numSongs, double viewportHeight) {
    return _scrollController ??= ScrollController(
      initialScrollOffset:
          clampDouble((currentIndex - 5) * songHeight, 0, max(0, numSongs * songHeight - viewportHeight)),
    );
  }

  Future<void> _reorder(List<IndexedAudioSource> sequence, int oldIndex, int newIndex) async {
    final reordered = List<IndexedAudioSource>.of(sequence);
    reordered.insert(newIndex, reordered.removeAt(oldIndex));
    setState(() => _pendingOrder = reordered);
    try {
      await getIt<Playlist>().moveSong(oldIndex, newIndex);
    } finally {
      if (mounted) {
        setState(() => _pendingOrder = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final connection.Manager connectionManager = getIt<connection.Manager>();
    final AudioPlayer audioPlayer = getIt<AudioPlayer>();
    final Playlist playlist = getIt<Playlist>();

    return StreamBuilder<SequenceState?>(
      stream: audioPlayer.sequenceStateStream,
      builder: (context, snapshot) {
        final sequenceState = snapshot.data;
        final sequence = _pendingOrder ?? sequenceState?.sequence ?? const <IndexedAudioSource>[];
        final currentId = (sequenceState?.currentSource?.tag as MediaItem?)?.id;
        final isEmpty = sequence.isEmpty;

        Widget body;
        if (isEmpty) {
          body = const ErrorMessage(queueEmpty);
        } else {
          body = LayoutBuilder(builder: (context, constraints) {
            final currentIndex = sequence.indexWhere((source) => (source.tag as MediaItem).id == currentId);
            return ReorderableListView.builder(
              itemBuilder: (context, index) {
                final MediaItem mediaItem = sequence[index].tag as MediaItem;
                final bool isCurrent = mediaItem.id == currentId;
                onTap() async {
                  await audioPlayer.seek(null, index: index);
                  await audioPlayer.play();
                }

                return _songWidget(context, index, mediaItem, isCurrent, onTap);
              },
              itemCount: sequence.length,
              itemExtent: songHeight,
              // onReorderItem reports where the song ends up (unlike the old onReorder).
              onReorderItem: (int oldIndex, int newIndex) => _reorder(sequence, oldIndex, newIndex),
              scrollController: _scrollControllerFor(max(currentIndex, 0), sequence.length, constraints.maxHeight),
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            );
          });
        }

        final clearAction = isEmpty ? null : _clearQueue;
        final saveAction = isEmpty ? null : () => _save(context, playlist.name);
        final bool canSavePlaylist = (connectionManager.apiVersion ?? 0) >= 8;
        final summary = isEmpty ? null : _summary(sequence);

        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(queueTitle),
                if (summary != null) Text(summary, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
            actions: [
              if (canSavePlaylist)
                IconButton(onPressed: saveAction, icon: const Icon(Icons.save), tooltip: queueSaveTooltip),
              IconButton(onPressed: clearAction, icon: const Icon(Icons.delete), tooltip: queueClearTooltip),
            ],
          ),
          body: body,
        );
      },
    );
  }

  // "12 songs · 48:10". The total only shows once every song's length is known.
  String _summary(List<IndexedAudioSource> sequence) {
    final host = getIt<connection.Manager>().url;
    final collectionCache = getIt<CollectionCache>();
    var totalSeconds = 0;
    var allKnown = host != null;
    for (final source in sequence) {
      final mediaItem = source.tag as MediaItem;
      final seconds = mediaItem.duration?.inSeconds ??
          (host == null ? null : collectionCache.getSong(host, mediaItem.getSongPath())?.duration);
      if (seconds == null) {
        allKnown = false;
        break;
      }
      totalSeconds += seconds;
    }
    if (!allKnown) {
      return nSongs(sequence.length);
    }
    return queueSummary(sequence.length, formatDuration(Duration(seconds: totalSeconds)));
  }

  void _save(BuildContext context, String? suggestedName) {
    showDialog(
        context: context,
        builder: (context) {
          return SavePlaylistDialog(suggestedName: suggestedName);
        });
  }

  void _clearQueue() {
    final playlist = getIt<Playlist>();
    playlist.clear();
  }
}

Widget _songWidget(BuildContext context, int index, MediaItem mediaItem, bool isCurrent, Function() onTap) {
  final collectionCache = getIt<CollectionCache>();
  final host = getIt<connection.Manager>().url!;
  final path = mediaItem.getSongPath();
  final (songStream, initialSong) = collectionCache.getSongStream(host, path);
  return StreamProvider<dto.Song?>.value(
      key: Key(mediaItem.id),
      value: songStream,
      initialData: initialSong,
      builder: (context, snapshot) {
        return StreamBuilder<PlayerState>(
            stream: getIt<AudioPlayer>().playerStateStream,
            builder: (context, snapshot) {
              final song = context.watch<dto.Song?>();
              final isPlaying = snapshot.data?.playing ?? false;
              final ProcessingState state = snapshot.data?.processingState ?? ProcessingState.idle;
              return Material(
                child: InkWell(
                  onTap: onTap,
                  child: ListTile(
                    leading: ListThumbnail(song?.artwork),
                    title: Row(
                      children: [
                        if (isCurrent && state != ProcessingState.completed)
                          Padding(
                              padding: const EdgeInsets.only(right: 8.0, bottom: 4.0),
                              child: _currentSongIcon(context, isPlaying, state)),
                        Expanded(
                            child: song == null
                                ? const Placeholder(width: 100, height: 8)
                                : Text(song.title ?? unknownSong, overflow: TextOverflow.ellipsis)),
                      ],
                    ),
                    subtitle: song == null
                        ? const Placeholder(width: 100, height: 8)
                        : Text(song.formatArtistsAndDuration(), overflow: TextOverflow.ellipsis),
                    trailing: SongContextMenuButton(
                      path: path,
                      actions: const [
                        SongAction.removeFromQueue,
                        SongAction.viewAlbum,
                        SongAction.viewFolder,
                        SongAction.togglePin,
                      ],
                      onRemoveFromQueue: () {
                        getIt<Playlist>().removeSong(index);
                      },
                    ),
                    dense: true,
                  ),
                ),
              );
            });
      });
}

Widget _currentSongIcon(BuildContext context, bool isPlaying, ProcessingState state) {
  final Color color = Theme.of(context).colorScheme.primary;
  final bool isBuffering = state == ProcessingState.loading || state == ProcessingState.buffering;

  if (isBuffering) {
    return Padding(
        padding: const EdgeInsets.only(top: 2.0),
        child: SizedBox(
            width: 16,
            height: 10,
            child: Center(
              child: AspectRatio(
                aspectRatio: 1.0,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            )));
  } else {
    return AnimatedEqualizer(color, const Size(16, 12), isPlaying);
  }
}

class SavePlaylistDialog extends StatefulWidget {
  final String? suggestedName;

  const SavePlaylistDialog({required this.suggestedName, super.key});

  @override
  State<SavePlaylistDialog> createState() => _SavePlaylistDialogState();
}

class _SavePlaylistDialogState extends State<SavePlaylistDialog> {
  late final TextEditingController _controller;
  bool isValidName = false;

  @override
  initState() {
    super.initState();
    _controller = TextEditingController()..text = widget.suggestedName ?? '';
    _controller.addListener(_validate);
  }

  @override
  void dispose() {
    super.dispose();
    _controller.removeListener(_validate);
  }

  void _validate() {
    setState(() {
      isValidName = _controller.text.trim().isNotEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(queueSavePopupTitle),
      content: TextField(
        controller: _controller,
        maxLines: 1,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(queueSaveCancel)),
        TextButton(
          onPressed: !isValidName
              ? null
              : () async {
                  final client = getIt<AppClient>();
                  final AudioPlayer audioPlayer = getIt<AudioPlayer>();
                  final Playlist playlist = getIt<Playlist>();
                  final tracks =
                      audioPlayer.sequenceState.sequence.map((e) => (e.tag as MediaItem).getSongPath()).toList();
                  client.apiClient?.savePlaylist(_controller.text, tracks);
                  playlist.setName(_controller.text);
                  Navigator.of(context).pop();
                },
          child: const Text(queueSave),
        ),
      ],
    );
  }
}
