import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:polaris/ui/playback/seekbar.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: Center(child: SizedBox(width: 300, child: child))));

void main() {
  testWidgets('Seek bar only shows progress when the song cannot be seeked', (WidgetTester tester) async {
    await tester.pumpWidget(_wrap(const SeekBar(
      duration: Duration(minutes: 3),
      position: Duration(minutes: 1),
    )));

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNull);
    expect(slider.value, closeTo(60000, 1));
  });

  testWidgets('Seek bar seeks to where the drag ends', (WidgetTester tester) async {
    Duration? seekedTo;
    await tester.pumpWidget(_wrap(SeekBar(
      duration: const Duration(minutes: 3),
      position: Duration.zero,
      onChangeEnd: (position) async => seekedTo = position,
    )));

    await tester.tapAt(tester.getCenter(find.byType(Slider)));
    await tester.pumpAndSettle();
    expect(seekedTo, isNotNull);
    expect(seekedTo!.inSeconds, closeTo(90, 10));
  });

  testWidgets('Seek bar copes with an unknown length', (WidgetTester tester) async {
    await tester.pumpWidget(_wrap(SeekBar(
      duration: Duration.zero,
      position: const Duration(seconds: 5),
      onChangeEnd: (position) async {},
    )));
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNull);
    expect(slider.value, 0);
  });
}
