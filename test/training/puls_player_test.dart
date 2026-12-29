import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/coach_training_proposal.dart';
import 'package:eatova/src/models/training_plan.dart';
import 'package:eatova/src/models/training_session.dart';
import 'package:eatova/src/screens/training/training_player_screen.dart';
import 'package:eatova/src/services/screen_awake.dart';
import 'package:eatova/src/services/training_session_controller.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:eatova/src/training/exercise_rig.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/design_capture.dart' show loadDesignFonts;
import '../support/harness.dart';
import 'training_timer_fixtures.dart';

Finder _key(String id) => find.byKey(ValueKey(id));

ExercisePainter _preview(WidgetTester tester) =>
    tester.widget<CustomPaint>(_key('training-inline-motion')).painter!
        as ExercisePainter;

Future<List<TrainingSessionSnapshot>> _open(
  WidgetTester tester,
  List<TrainingExercise> exercises, {
  TimerTestClock? clock,
}) async {
  final saved = <TrainingSessionSnapshot>[];
  await tester.runAsync(() => ExerciseRig.shared);
  await pumpLocalized(
    tester,
    TrainingPlayerScreen(
      plan: TrainingPlan(
        id: 'puls',
        proposal: CoachTrainingProposal(
          title: 'Training',
          workouts: [
            TrainingWorkout(title: 'Ganzkörper', exercises: exercises),
          ],
        ),
      ),
      monotonicNow: (clock ?? TimerTestClock()).now,
      screenAwake: const NoopScreenAwake(),
      onPersist: (snapshot) async {
        if (snapshot != null) saved.add(snapshot);
        return true;
      },
    ),
    surfaceSize: const Size(390, 844),
    scaffold: false,
    reducedMotion: true,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return saved;
}

Future<void> _tap(WidgetTester tester, String id) async {
  final target = _key(id);
  expect(target.hitTestable(), findsOneWidget, reason: id);
  await tester.tap(target);
  await tester.pump();
}

// Allow the engine to decode the real camera image without advancing either
// the simulated frame time or the workout clock.
Future<void> _waitForAngle(WidgetTester tester, bool alternate) async {
  for (var i = 0; i < 400; i++) {
    if (_preview(tester).atlas?.alternate == alternate) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Inline image did not load for alternate=$alternate');
}

void main() {
  setUpAll(loadDesignFonts);

  testWidgets('Puls steppers commit the edited weight and reps together', (
    tester,
  ) async {
    final saved = await _open(tester, [
      TrainingExercise(
        name: ExerciseMove.bicepsCurl.name(deL10n),
        sets: 2,
        reps: 12,
        restSeconds: 30,
      ),
    ]);
    await tester.enterText(_key('training-set-weight-0-0'), '8,5');
    await tester.pump();
    await _tap(tester, 'training-set-weight-plus-0-0');
    await _tap(tester, 'training-set-reps-minus-0-0');
    await _tap(tester, 'training-set-check-0-0');
    await tester.pump(const Duration(milliseconds: 300));

    final actual = saved.last.actualSets.single;
    expect(actual.weightKg, 9);
    expect(actual.reps, 11);
    expect(saved.last.phase, TrainingSessionPhase.rest);
    expect(saved.last.exercise.reps, 12, reason: 'The plan stays unchanged');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'camera and half speed preserve phase and the timed set deadline',
    (tester) async {
      final clock = TimerTestClock();
      final saved = await _open(tester, [
        TrainingExercise(
          name: ExerciseMove.marchInPlace.name(deL10n),
          sets: 2,
          durationSeconds: 20,
          restSeconds: 15,
        ),
      ], clock: clock);
      await _tap(tester, 'training-set-check-0-0');
      final deadline = saved.last.phaseEndsAt;
      expect(deadline, isNotNull);
      await _tap(tester, 'training-inline-toggle');
      await _waitForAngle(tester, false);
      await tester.pump();
      final fifth = _preview(tester).clip.duration * .2;
      final origin = _preview(tester).progress!.value;
      await tester.pump(fifth);
      final phase = _preview(tester).progress!.value;
      expect(phase, closeTo((origin + .2) % 1, 1e-5));
      await _tap(tester, 'training-inline-view');
      await _waitForAngle(tester, true);
      expect(_preview(tester).progress!.value, closeTo(phase, 1e-5));
      await _tap(tester, 'training-inline-speed');
      await tester.pump();
      await tester.pump(fifth);
      expect(_preview(tester).progress!.value, closeTo((phase + .1) % 1, 1e-5));
      expect(_preview(tester).alternate, isTrue);

      // One second before the deadline the demonstration can be paused while
      // the real set still completes at its original time.
      await _tap(tester, 'training-inline-toggle');
      clock.elapse(trainingGetReady + const Duration(seconds: 19));
      await tester.pump(const Duration(milliseconds: 200));
      expect(saved.last.completedSets, isEmpty);
      clock.elapse(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(saved.last.actualSets.single.completedAt, deadline);
      expect(saved.last.phase, TrainingSessionPhase.rest);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'offscreen previews release the view and restore a paused angle',
    (tester) async {
      await _open(tester, [
        for (final move in ExerciseMove.values.take(12))
          TrainingExercise(
            name: move.name(deL10n),
            sets: 1,
            reps: 10,
            restSeconds: 15,
          ),
      ]);
      await _tap(tester, 'training-inline-view');
      await _waitForAngle(tester, true);
      final still = _preview(tester).progress!.value;
      await tester.ensureVisible(_key('training-player-exercise-11'));
      await tester.pump();
      await tester.pump();
      expect(_key('training-inline-view').hitTestable(), findsNothing);
      expect(_preview(tester).atlas, isNull);

      await tester.ensureVisible(_key('training-player-exercise-0'));
      await tester.pump();
      await _waitForAngle(tester, true);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_preview(tester).progress!.value, still);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
