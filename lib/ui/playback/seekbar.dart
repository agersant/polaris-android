import 'dart:math';

import 'package:flutter/material.dart';
import 'package:polaris/ui/strings.dart';
import 'package:polaris/ui/utils/format.dart';

// Trimmed down version of https://github.com/ryanheise/just_audio/blob/master/just_audio/example/lib/common.dart

class SeekBar extends StatefulWidget {
  final Duration duration;
  final Duration position;
  // Null disables dragging: the bar only shows progress.
  final Future<void> Function(Duration)? onChangeEnd;

  const SeekBar({
    required this.duration,
    required this.position,
    this.onChangeEnd,
    super.key,
  });

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragValue;

  double get _max => max(widget.duration.inMilliseconds.toDouble(), 0);

  double _clamp(double value) => min(max(value, 0), _max);

  Future<void> _seek(double value) async {
    final onChangeEnd = widget.onChangeEnd;
    if (onChangeEnd == null) {
      return;
    }
    // Keep showing the drag target until the seek completes, instead of snapping back to the old
    // position for a moment.
    await onChangeEnd(Duration(milliseconds: value.round()));
    if (mounted) {
      setState(() => _dragValue = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChangeEnd != null && _max > 0;
    final position = _clamp(widget.position.inMilliseconds.toDouble());
    final shown = _clamp(_dragValue ?? position);
    return Semantics(
      label: seekBarLabel,
      value: formatDuration(Duration(milliseconds: shown.round())),
      child: Slider(
        min: 0.0,
        max: _max,
        value: shown,
        onChanged: enabled ? (value) => setState(() => _dragValue = value) : null,
        onChangeEnd: enabled ? _seek : null,
      ),
    );
  }
}
