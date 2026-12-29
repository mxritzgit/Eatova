import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/coach_training_proposal.dart';
import 'package:eatova/src/models/training_plan.dart';
import 'package:eatova/src/models/training_session.dart';
import 'package:eatova/src/screens/training/training_player_screen.dart';
import 'package:eatova/src/services/screen_awake.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:eatova/src/training/exercise_rig.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/design_capture.dart' show loadDesignFonts;
import '../support/harness.dart';
import 'training_timer_fixtures.dart';

Finder _key(String key) => find.byKey(ValueKey(key));
Finder get _motion => _key('training-inline-motion');
Finder get _toggle => _key('training-inline-toggle');

ExercisePainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_motion).painter! as ExercisePainter;

Future<List<TrainingSessionSnapshot>> _open(
  WidgetTester tester,
  List<TrainingExercise> exercises, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool reducedMotion = false,
}) async {
  final saved = <TrainingSessionSnapshot>[];
  await tester.runAsync(() => ExerciseRig.shared);
  await pumpLocalized(
    tester,
    TrainingPlayerScreen(
      plan: TrainingPlan(
        id: 'inline_motion',
        proposal: CoachTrainingProposal(
          title: 'Training',
          workouts: [
            TrainingWorkout(title: 'Kraft ohne Geräte', exercises: exercises),
          ],
        ),
      ),
      monotonicNow: TimerTestClock().now,
      screenAwake: const NoopScreenAwake(),
      onPersist: (snapshot) async {
        if (snapshot != null) saved.add(snapshot);
        return true;
      },
    ),
    scaffold: false,
    surfaceSize: size,
    textScale: textScale,
    reducedMotion: reducedMotion,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return saved;
}

// Atlas decoding runs on the engine thread. Wait for the real image, then
// advance the fake clock explicitly because a looping player never settles.
Future<void> _expectPlayback(WidgetTester tester, ExerciseMove move) async {
  expect(_motion, findsOneWidget);
  expect(_painter(tester).clip.move, move);
  for (var i = 0; i < 400 && _painter(tester).atlas == null; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(_painter(tester).atlas, isNotNull, reason: move.toString());
  await tester.pump();
  final progress = _painter(tester).progress!;
  final before = progress.value;
  await tester.pump(const Duration(milliseconds: 300));
  expect(progress.value, isNot(before), reason: move.toString());
}

void main() {
  // Measure the joint layout of the demonstration and timer using the
  // actual type metrics, including at the largest accessibility scale.
  setUpAll(loadDesignFonts);

  testWidgets('inline playback follows the active set through rest and undo', (
    tester,
  ) async {
    final saved = await _open(tester, [
      TrainingExercise(
        name: ExerciseMove.squat.name(deL10n),
        sets: 1,
        reps: 8,
        restSeconds: 45,
      ),
      TrainingExercise(
        name: ExerciseMove.jumpingJacks.name(deL10n),
        sets: 3,
        reps: 12,
        restSeconds: 30,
      ),
    ]);
    final first = _key('training-set-check-0-0');
    await _expectPlayback(tester, ExerciseMove.squat);
    expect(_toggle.hitTestable(), findsOneWidget);
    expect(first.hitTestable(), findsOneWidget);
    expect(saved.last.completedSets, isEmpty);

    await tester.tap(first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(saved.last.phase, TrainingSessionPhase.rest);
    final deadline = saved.last.phaseEndsAt;
    expect(deadline, isNotNull);
    await _expectPlayback(tester, ExerciseMove.jumpingJacks);
    expect(_toggle.hitTestable(), findsOneWidget);
    expect(_key('training-set-check-1-0').hitTestable(), findsOneWidget);

    final progress = _painter(tester).progress!;
    await tester.tap(_key('training-timer-rest-expand'));
    await tester.pump();
    expect(_key('training-rest-view'), findsOneWidget);
    final covered = progress.value;
    await tester.pump(const Duration(milliseconds: 500));
    expect(progress.value, covered);
    await tester.tap(_key('training-timer-rest-collapse'));
    await tester.pump();
    await _expectPlayback(tester, ExerciseMove.jumpingJacks);
    expect(saved.last.phaseEndsAt, deadline);

    await tester.ensureVisible(first);
    await tester.pump();
    await tester.tap(first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _expectPlayback(tester, ExerciseMove.squat);
    expect(saved.last.completedSets, isEmpty);
    expect(saved.last.phaseEndsAt, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reduced motion at 200% allows playback without starting a set', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      [
        TrainingExercise(
          name: ExerciseMove.forearmPlank.name(deL10n),
          notes: ExerciseMove.forearmPlank.tip(deL10n),
          sets: 1,
          durationSeconds: 20,
          restSeconds: 0,
        ),
      ],
      size: const Size(320, 568),
      textScale: 2,
      reducedMotion: true,
    );
    await tester.ensureVisible(_toggle);
    await tester.pump(const Duration(seconds: 1));
    expect(_painter(tester).atlas, isNull);
    expect(tester.getSize(_toggle).shortestSide, greaterThanOrEqualTo(44));
    expect(
      tester.getSemantics(_toggle),
      isSemantics(label: deL10n.demoPlay, hasTapAction: true),
    );
    await tester.tap(_toggle);
    await tester.pump();
    await _expectPlayback(tester, ExerciseMove.forearmPlank);
    expect(
      tester.getSemantics(_toggle),
      isSemantics(label: deL10n.demoPause, hasTapAction: true),
    );
    await tester.tap(_toggle);
    await tester.pump();
    final progress = _painter(tester).progress!;
    final still = progress.value;
    await tester.pump(const Duration(milliseconds: 300));
    expect(progress.value, still);
    expect(saved.last.phaseEndsAt, isNull);
    expect(saved.last.remainingMilliseconds, 20000);

    final start = _key('training-set-check-0-0');
    await tester.ensureVisible(start);
    await tester.pump();
    expect(
      tester.getSemantics(start),
      isSemantics(
        label: deL10n.trainingTimerStartSetLabel(1),
        hasTapAction: true,
      ),
    );
    await tester.tap(start);
    await tester.pump();
    expect(saved.last.phaseEndsAt, isNotNull);
    await tester.pump(const Duration(milliseconds: 400));
    final list = tester.getRect(_key('training-player-list'));
    for (final part in [_motion, _key('training-timer-readout')]) {
      final rect = tester.getRect(part);
      expect(rect.top, greaterThanOrEqualTo(list.top));
      expect(rect.bottom, lessThanOrEqualTo(list.bottom));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
