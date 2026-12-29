import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/coach_training_proposal.dart';
import 'package:eatova/src/models/training_insights.dart';
import 'package:eatova/src/models/training_plan.dart';
import 'package:eatova/src/models/training_session.dart';
import 'package:eatova/src/screens/training/training_exercise_list.dart';
import 'package:eatova/src/screens/training/training_overview_widgets.dart';
import 'package:eatova/src/screens/training/training_player_screen.dart';
import 'package:eatova/src/screens/training/training_studio_widgets.dart';
import 'package:eatova/src/services/screen_awake.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import 'training_timer_fixtures.dart';

final _custom = TrainingExercise(
  name: 'Meine eigene Variante',
  sets: 1,
  reps: 8,
  restSeconds: 10,
);
final _plank = TrainingExercise(
  name: ExerciseMove.forearmPlank.name(deL10n),
  sets: 1,
  durationSeconds: 20,
  restSeconds: 0,
  notes: 'Persönliche Notiz',
);

Finder _key(String key) => find.byKey(ValueKey(key));
Finder get _sheet => _key('training-exercise-demo-sheet');

Future<void> _openDemo(WidgetTester tester, {Finder? within}) async {
  final buttons = find.byType(TrainingDemoButton);
  final demo = within == null
      ? buttons
      : find.descendant(of: within, matching: buttons);
  expect(demo, findsOneWidget, reason: 'Custom exercises get no demo');
  await tester.ensureVisible(demo);
  await tester.pump();
  expect(tester.getSize(demo).shortestSide, greaterThanOrEqualTo(44));
  expect(
    tester.getSemantics(demo).label,
    deL10n.trainingExerciseDemoFor(_plank.name),
  );
  await tester.tap(demo);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(
    find.descendant(of: _sheet, matching: find.text(_plank.name)),
    findsOneWidget,
  );
}

Future<void> _dismissDemo(WidgetTester tester) async {
  Navigator.of(tester.element(_sheet)).pop();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a demo preserves the draft and never starts the next timed set '
      'when its rest ends out of sight', (tester) async {
    final time = TimerTestClock();
    late TrainingSessionSnapshot saved;
    await pumpLocalized(
      tester,
      TrainingPlayerScreen(
        plan: TrainingPlan(
          id: 'demo_test',
          proposal: CoachTrainingProposal(
            title: 'Training',
            workouts: [
              TrainingWorkout(title: 'Mix', exercises: [_custom, _plank]),
            ],
          ),
        ),
        monotonicNow: time.now,
        screenAwake: const NoopScreenAwake(),
        onPersist: (snapshot) async {
          saved = snapshot!;
          return true;
        },
      ),
      scaffold: false,
      surfaceSize: const Size(320, 568),
      textScale: 2,
      settle: true,
    );
    final complete = _key('training-set-check-0-0');
    await tester.ensureVisible(complete);
    await tester.tap(complete);
    await tester.pumpAndSettle();
    expect(saved.phase, TrainingSessionPhase.rest);
    final deadline = saved.phaseEndsAt;
    expect(deadline, isNotNull);
    await tester.enterText(_key('training-set-weight-1-0'), '5');
    await tester.pump();
    await _openDemo(tester);
    expect(saved.phaseEndsAt, deadline);
    expect(saved.draftWeightKg, 5);
    await _dismissDemo(tester);
    final expand = _key('training-timer-rest-expand');
    await tester.ensureVisible(expand);
    await tester.pump();
    await tester.tap(expand);
    await tester.pumpAndSettle();
    await _openDemo(tester, within: _key('training-rest-view'));
    time.elapse(const Duration(seconds: 10, milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    await _dismissDemo(tester);
    expect(_key('training-rest-view'), findsNothing);
    expect(saved.completedSets, hasLength(1));
    expect(saved.exerciseIndex, 1);
    expect(saved.phase, TrainingSessionPhase.exercise);
    expect(saved.phaseEndsAt, isNull);
    expect(saved.remainingMilliseconds, 20000);
    expect(saved.draftWeightKg, 5);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('overview and Coach review open the demo separately from notes', (
    tester,
  ) async {
    final exercises = [_plank, _custom];
    for (final preview in [
      TrainingExerciseRows(
        exercises: [
          for (final exercise in exercises)
            TrainingExercisePreview(exercise: exercise),
        ],
      ),
      TrainingExerciseList(exercises: exercises),
    ]) {
      await pumpLocalized(
        tester,
        preview,
        scrollable: true,
        padding: const EdgeInsets.all(32),
        surfaceSize: const Size(320, 568),
        textScale: 2,
      );
      if (preview is TrainingExerciseRows) {
        expect(find.text(_plank.notes), findsNothing);
        await tester.tap(_key('training-exercise-0'));
        await tester.pumpAndSettle();
      }
      await _openDemo(tester);
      await _dismissDemo(tester);
      expect(find.text(_plank.notes), findsOneWidget);
    }
  });
}
