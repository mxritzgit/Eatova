import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/training_plan.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saved names resolve in either language without guessing variants', () {
    for (final move in ExerciseMove.values) {
      for (final l10n in [deL10n, enL10n]) {
        final name = move.name(l10n);
        expect(exerciseForName(name), move, reason: name);
        expect(move.area(l10n), isNotEmpty, reason: name);
        expect(move.tip(l10n), isNotEmpty, reason: name);
        final steps = move.instructions(l10n).split('\n');
        expect(steps.length, inInclusiveRange(2, 3), reason: name);
        expect(steps, everyElement(isNotEmpty), reason: name);
      }
    }

    for (final entry in const <String, ExerciseMove?>{
      '  HAMPelMÄNNER  ': ExerciseMove.jumpingJacks,
      'jumping   jack': ExerciseMove.jumpingJacks,
      'LiEgEsTuEtZe': ExerciseMove.pushUp,
      'wall‑push-ups': ExerciseMove.wallPushUp,
      'Air squats': ExerciseMove.squat,
      'Plank': ExerciseMove.forearmPlank,
      'DB RDL': ExerciseMove.dumbbellDeadlift,
      'Kniebeuge mit Langhantel': null,
      'Weighted squat': null,
      'One-arm dumbbell row': null,
      'Deadlift': null,
      'Bankdrücken': null,
      '': null,
    }.entries) {
      expect(exerciseForName(entry.key), entry.value, reason: entry.key);
    }
  });

  test(
    'drafts survive adoption and match their level, gear and weekly target',
    () {
      expect(trainingTemplates.map((plan) => plan.id).toSet(), hasLength(5));
      expect(
        trainingTemplates.map((plan) => plan.level),
        containsAll(TrainingLevel.values),
      );
      for (final l10n in [deL10n, enL10n]) {
        final used = <ExerciseMove>{};
        for (final template in trainingTemplates) {
          final draft = template.build(l10n);
          final adopted = draft.toTrainingPlan(id: 'sample');
          final restored = TrainingPlan.fromJson(adopted.toJson());
          expect(
            restored.proposal.toJson(),
            draft.toJson(),
            reason: draft.title,
          );
          expect(
            draft.sessionsPerWeek,
            draft.workouts.length,
            reason: draft.title,
          );

          final moves = <ExerciseMove>{};
          for (final workout in draft.workouts) {
            for (final exercise in workout.exercises) {
              expect(exercise.id, isNull);
              final move = exerciseForName(exercise.name)!;
              expect(
                move.level.index,
                lessThanOrEqualTo(template.level.index),
                reason: exercise.name,
              );
              moves.add(move);
            }
          }
          expect(moves, contains(template.illustration), reason: draft.title);
          expect(
            moves.any((move) => move.gear == ExerciseGear.dumbbells),
            template.gear == ExerciseGear.dumbbells,
            reason: draft.title,
          );
          used.addAll(moves);
        }
        expect(used, unorderedEquals(ExerciseMove.values));
      }
    },
  );

  test(
    'alternating reps and one-sided sets split evenly, holds use the timer',
    () {
      for (final template in trainingTemplates) {
        for (final workout in template.build(enL10n).workouts) {
          for (final exercise in workout.exercises) {
            final move = exerciseForName(exercise.name)!;
            if (const {
              ExerciseMove.reverseLunge,
              ExerciseMove.dumbbellReverseLunge,
              ExerciseMove.lateralLunge,
              ExerciseMove.birdDog,
              ExerciseMove.deadBug,
              ExerciseMove.shoulderTaps,
            }.contains(move)) {
              expect(exercise.reps?.isEven, isTrue, reason: exercise.name);
            }
            if (move == ExerciseMove.sidePlank ||
                move == ExerciseMove.singleLegBridge) {
              expect(exercise.sets.isEven, isTrue, reason: exercise.name);
            }
            if (move == ExerciseMove.sidePlank ||
                move == ExerciseMove.forearmPlank) {
              expect(exercise.isTimed, isTrue, reason: exercise.name);
            }
          }
        }
      }
    },
  );
}
