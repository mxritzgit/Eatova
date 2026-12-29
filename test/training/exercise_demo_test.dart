import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/screens/training/exercise_demo.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:eatova/src/training/exercise_rig.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/design_capture.dart' show loadDesignFonts;
import '../support/harness.dart';

Finder _key(String name) => find.byKey(ValueKey('exercise-demo-$name'));

ExercisePainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_key('motion')).painter! as ExercisePainter;

Future<Uint8List> _raster(
  ExerciseClip clip,
  ExerciseAtlas atlas,
  double phase,
) async {
  final recorder = ui.PictureRecorder();
  ExercisePainter(
    clip: clip,
    alternate: atlas.alternate,
    atlas: atlas,
    progress: AlwaysStoppedAnimation(phase),
  ).paint(Canvas(recorder), const Size.square(112));
  final picture = recorder.endRecording();
  final image = await picture.toImage(112, 112);
  try {
    return Uint8List.sublistView((await image.toByteData())!);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

// Image decoding finishes on the engine's thread, outside the fake clock.
// Pump without advancing playback so we can assert the exact paused pose.
Future<void> _waitForAtlas(
  WidgetTester tester, {
  bool alternate = false,
}) async {
  for (var i = 0; i < 400; i++) {
    await tester.pump();
    if (_painter(tester).atlas?.alternate == alternate) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail(
    'No decoded view for ${_painter(tester).clip.move}, alternate=$alternate',
  );
}

class _ControlledBundle extends CachingAssetBundle {
  final gate = Completer<void>();
  bool failLoad = false;

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);

  @override
  Future<ui.ImmutableBuffer> loadBuffer(String key) async {
    if (key.startsWith('assets/training/motion/')) {
      await gate.future;
      if (failLoad) throw const FormatException('Damaged exercise atlas');
    }
    return rootBundle.loadBuffer(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'both offline views contain moving frames and loop to the start',
    () async {
      final rig = await ExerciseRig.shared;
      expect(rig.clips.keys, unorderedEquals(ExerciseMove.values));
      final files = Directory(
        'assets/training/motion',
      ).listSync(recursive: true).whereType<File>();
      final bytes = files.fold<int>(0, (n, file) => n + file.lengthSync());
      expect(bytes, lessThan(32 * 1024 * 1024));
      for (final clip in rig.clips.values) {
        expect(clip.duration, greaterThan(Duration.zero));
        Uint8List? primary;
        for (final alternate in [false, true]) {
          final reason = '${clip.move}, alternate=$alternate';
          final atlas = await clip.loadAtlas(alternate);
          try {
            final first = await _raster(clip, atlas, 0);
            final pose = await _raster(clip, atlas, clip.poster);
            final last = await _raster(clip, atlas, 1);
            expect(first.any((v) => v > 0), isTrue, reason: reason);
            expect(pose.any((v) => v > 0), isTrue, reason: reason);
            expect(listEquals(first, pose), isFalse, reason: reason);
            expect(listEquals(first, last), isTrue, reason: reason);
            if (primary != null) {
              expect(listEquals(primary, pose), isFalse, reason: reason);
            }
            primary = pose;
          } finally {
            atlas.dispose();
          }
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets('a demo loops, pauses, scrubs and switches views independently', (
    tester,
  ) async {
    await tester.runAsync(() => ExerciseRig.shared);
    final context = await pumpLocalizedContext(
      tester,
      const SizedBox.shrink(),
      reducedMotion: false,
      surfaceSize: const Size(390, 844),
    );
    unawaited(showExerciseDemo(context, ExerciseMove.jumpingJacks));
    await tester.pump();
    await _waitForAtlas(tester);
    final painter = _painter(tester);
    expect(painter.clip.move, ExerciseMove.jumpingJacks);
    final progress = painter.progress!;
    final start = progress.value;
    await tester.pump(const Duration(milliseconds: 90));
    expect(progress.value, start, reason: 'Wait for sheet entrance');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));
    expect(progress.value, isNot(start));
    await tester.tap(_key('pause'));
    await tester.pump();
    final still = progress.value;
    final controls = tester.getRect(_key('view'));
    await tester.tap(_key('view'));
    await _waitForAtlas(tester, alternate: true);
    await tester.pumpAndSettle();
    expect(_painter(tester).alternate, isTrue);
    expect(
      tester.getSemantics(_key('view')),
      isSemantics(value: deL10n.demoAngleOf(2), hasTapAction: true),
    );
    expect(progress.value, still);
    expect(tester.getRect(_key('view')), controls);
    await tester.tapAt(tester.getCenter(_key('slider')));
    await tester.pumpAndSettle();
    expect(progress.value, closeTo(.5, .02));
    expect(
      tester.getSemantics(_key('slider')),
      isSemantics(
        label: deL10n.demoScrub,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    await tester.tap(_key('speed'));
    await tester.tap(_key('pause'));
    await tester.pump();
    final before = progress.value;
    await tester.pump(painter.clip.duration * .1);
    expect(progress.value - before, closeTo(.05, .005));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final hidden = progress.value;
    await tester.pump(const Duration(seconds: 2));
    expect(_painter(tester).atlas, isNull);
    expect(progress.value, hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _waitForAtlas(tester, alternate: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(progress.value, isNot(hidden));
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    final frozen = progress.value;
    await tester.pump(const Duration(milliseconds: 300));
    expect(progress.value, frozen);
    await tester.tap(_key('close'));
    await tester.pumpAndSettle();
    expect(_key('motion'), findsNothing);
  });

  testWidgets('scrolling to instructions releases the offscreen view', (
    tester,
  ) async {
    await tester.runAsync(loadDesignFonts);
    await tester.runAsync(() => ExerciseRig.shared);
    final context = await pumpLocalizedContext(
      tester,
      const SizedBox.shrink(),
      reducedMotion: false,
      surfaceSize: const Size(320, 568),
      textScale: 2,
    );
    unawaited(showExerciseDemo(context, ExerciseMove.dumbbellReverseLunge));
    await tester.pump();
    await _waitForAtlas(tester);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 100));
    final progress = _painter(tester).progress!;
    final position = Scrollable.of(tester.element(_key('motion'))).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final offscreen = find.byKey(
      const ValueKey('exercise-demo-motion'),
      skipOffstage: false,
    );
    expect(offscreen.hitTestable(), findsNothing);
    final hidden = progress.value;
    await tester.pump(const Duration(milliseconds: 350));
    expect(progress.value, hidden);
    final painter =
        tester.widget<CustomPaint>(offscreen).painter! as ExercisePainter;
    expect(painter.atlas, isNull);
    position.jumpTo(0);
    await _waitForAtlas(tester);
    expect(progress.value, hidden);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(progress.value, isNot(hidden));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('iOS Reduce Motion shows a still with manual playback at 200%', (
    tester,
  ) async {
    await tester.runAsync(() => ExerciseRig.shared);
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    final context = await pumpLocalizedContext(
      tester,
      const SizedBox.shrink(),
      reducedMotion: false,
      textScale: 2,
      surfaceSize: const Size(320, 568),
      locale: const Locale('en'),
      brightness: Brightness.light,
    );
    unawaited(showExerciseDemo(context, ExerciseMove.forearmPlank));
    await tester.pumpAndSettle();
    await _waitForAtlas(tester);
    final painter = _painter(tester);
    final progress = painter.progress!;
    await tester.pump(const Duration(seconds: 1));
    expect(progress.value, painter.clip.poster);
    expect(find.text(enL10n.demoHold), findsOneWidget);
    for (final name in ['pause', 'slider', 'speed', 'view']) {
      expect(_key(name).hitTestable(), findsOneWidget);
      expect(tester.getSize(_key(name)).height, greaterThanOrEqualTo(48));
    }
    await tester.tap(_key('pause'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(progress.value, isNot(painter.clip.poster));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a delayed or broken view leaves the poster or previous view usable',
    (tester) async {
      await tester.runAsync(() => ExerciseRig.shared);
      tester.view.physicalSize =
          const Size(568, 320) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      final bundle = _ControlledBundle();
      late BuildContext context;
      await tester.pumpWidget(
        DefaultAssetBundle(
          bundle: bundle,
          child: localizedApp(
            const SizedBox.shrink(),
            onContext: (c) => context = c,
            reducedMotion: false,
          ),
        ),
      );
      unawaited(showExerciseDemo(context, ExerciseMove.squat));
      await tester.pumpAndSettle();
      final poster = _painter(tester);
      expect(poster.atlas, isNull);
      expect(poster.progress!.value, poster.clip.poster);
      expect(_key('view').hitTestable(), findsOneWidget);
      expect(_key('pause').hitTestable(), findsOneWidget);
      bundle.failLoad = true;
      bundle.gate.complete();
      await tester.pumpAndSettle();
      expect(find.text(deL10n.demoUnavailable), findsOneWidget);
      bundle.failLoad = false;
      await tester.tap(_key('pause'));
      await _waitForAtlas(tester);
      final primary = _painter(tester).atlas;
      await tester.tap(_key('pause'));
      await tester.pump();
      final frozen = poster.progress!.value;
      bundle.failLoad = true;
      await tester.tap(_key('view'));
      await tester.pumpAndSettle();
      expect(_painter(tester).atlas, same(primary));
      expect(find.text(deL10n.demoAngleUnavailable), findsOneWidget);
      expect(poster.progress!.value, frozen);
      bundle.failLoad = false;
      await tester.tap(_key('view'));
      await _waitForAtlas(tester, alternate: true);
      expect(find.text(deL10n.demoAngleUnavailable), findsNothing);
      expect(poster.progress!.value, frozen);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
