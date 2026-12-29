import 'package:clock/clock.dart';
import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/training_session.dart';
import 'package:eatova/src/screens/training/training_player_screen.dart';
import 'package:eatova/src/services/rest_alert_plan.dart';
import 'package:eatova/src/services/rest_alerts.dart';
import 'package:eatova/src/services/screen_awake.dart';
import 'package:eatova/src/services/training_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import 'training_timer_fixtures.dart';

final class _Alerts implements RestAlertScheduler {
  final bodies = <int, String>{};
  @override
  Future<void> scheduleRestAlert({
    required int id,
    required DateTime at,
    required String title,
    required String body,
  }) async {
    bodies[id] = body;
  }

  @override
  Future<void> cancelRestAlert(int id) async {
    bodies.remove(id);
  }
}

void main() {
  test(
    'a custom rest survives recovery without modifying the source or history',
    () {
      withClock(Clock.fixed(DateTime.utc(2026, 12, 29)), () {
        final timer = TimerTestClock();
        final session = TrainingSessionController(
          plan: timerPlan(),
          monotonicNow: timer.now,
          autoTick: false,
        );
        addTearDown(session.dispose);
        final ref = session.activeSet!;
        session.setExerciseRest(ref, 90);
        session.setExerciseTimer(ref, 40);
        session.startActiveSet();
        session.setExerciseTimer(ref, 5);
        expect(session.phaseDuration, const Duration(seconds: 40));
        final before = session.snapshot();
        expect(before.exercise.durationSeconds, 30);
        expect(before.exercise.restSeconds, 15);
        final alerts = plannedRestAlertsFor(before, deL10n);
        expect(
          alerts.last.at.difference(alerts.first.at),
          const Duration(seconds: 90),
        );
        timer.elapse(trainingGetReady + const Duration(seconds: 40));
        session.tick();
        final snapshot = TrainingSessionSnapshot.fromJson(
          session.snapshot().toJson(),
        );
        expect(snapshot.remainingMilliseconds, 90000);
        final recovered = TrainingSessionController.fromSnapshot(
          snapshot,
          monotonicNow: timer.now,
          autoTick: false,
        );
        addTearDown(recovered.dispose);
        expect(recovered.phaseDuration, const Duration(seconds: 90));
        recovered.continueAfterRest();
        expect(recovered.phaseDuration, const Duration(seconds: 40));
        expect(recovered.canSetTimer, isFalse);
        final recorded = recovered.completion().snapshot;
        expect(recorded.exercise.durationSeconds, isNull);
        expect(recorded.workout.exercises.first.durationSeconds, 40);
        expect(recorded.hasLocalTiming, isFalse);
        expect(
          recovered.plan.workouts.first.exercises.first.durationSeconds,
          30,
        );
        recovered.setExerciseRest(ref, 0);
        expect(
          recovered.restSecondsFor(0),
          90,
          reason: 'stale confirmations cannot retarget another set',
        );
        recovered.setExerciseRest(recovered.activeSet!, 0);
        expect(recovered.restSecondsFor(0), 0);
        expect(snapshot.restSeconds, 90);
        expect(
          recovered.completion().snapshot.toJson(),
          isNot(contains('rest_durations')),
        );
        expect(recovered.plan.workouts.first.exercises.first.restSeconds, 15);
        for (final bad in <Object?>[
          null,
          [90],
          [90, 0, 0],
          [601, 0],
          [-1, 0],
          [15.2, 0],
          [0, 0],
        ]) {
          expect(
            () => TrainingSessionSnapshot.fromJson({
              ...snapshot.toJson(),
              'rest_durations': bad,
            }),
            throwsFormatException,
          );
        }
      });
    },
  );
  testWidgets(
    'Puls holds only the running interval and applies the edited rest',
    (t) async {
      final timer = TimerTestClock();
      final alerts = _Alerts();
      final saved = <TrainingSessionSnapshot>[];
      await pumpLocalized(
        t,
        TrainingPlayerScreen(
          plan: timerPlan(),
          restAlerts: alerts,
          screenAwake: const NoopScreenAwake(),
          monotonicNow: timer.now,
          onPersist: (snapshot) async {
            if (snapshot != null) saved.add(snapshot);
            return true;
          },
        ),
        scaffold: false,
        surfaceSize: const Size(390, 844),
      );
      await t.pumpAndSettle();
      Future<void> tap(String id) async {
        final f = find.byKey(ValueKey(id));
        if (!t.any(f.hitTestable())) {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
        }
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('training-inline-rest');
      await tap('training-puls-rest-plus');
      await tap('training-puls-rest-save');
      expect(saved.last.restSeconds, 30);
      await tap('training-timer-workout-toggle');
      await tap('training-puls-continue');
      expect(saved.last.phaseEndsAt, isNull);
      await tap('training-set-time-plus-0-0');
      expect(saved.last.remainingMilliseconds, 35000);
      await tap('training-set-time-minus-0-0');
      final weight = find.byKey(const ValueKey('training-set-weight-0-0'));
      await t.enterText(weight, '42');
      await t.enterText(weight, '2500');
      await t.pumpAndSettle();
      await tap('training-set-check-0-0');
      expect(saved.last.phaseEndsAt, isNull);
      await t.enterText(weight, '42');
      await t.pumpAndSettle();
      await tap('training-set-check-0-0');
      timer.elapse(trainingGetReady + const Duration(seconds: 8));
      await t.pump(const Duration(milliseconds: 110));
      await tap('training-timer-workout-toggle');
      expect(saved.last.phaseEndsAt, isNull);
      expect(saved.last.remainingMilliseconds, 22000);
      timer.elapse(const Duration(minutes: 1));
      await tap('training-puls-continue');
      await t.pump(const Duration(seconds: 1));
      expect(
        t
            .widget<Text>(find.byKey(const ValueKey('training-timer-elapsed')))
            .data,
        '00:11',
      );
      expect(saved.last.heldMilliseconds, 60000);
      expect(saved.last.remainingMilliseconds, 22000);
      expect(saved.last.phaseEndsAt, isNotNull);
      await tap('training-inline-rest');
      await tap('training-puls-rest-minus');
      await tap('training-puls-rest-minus');
      await tap('training-puls-rest-save');
      expect(alerts.bodies.values.single, deL10n.trainingTimerAlertSetDoneBody);
      await tap('training-inline-rest');
      await tap('training-puls-rest-plus');
      await tap('training-puls-rest-plus');
      await tap('training-puls-rest-save');
      expect(alerts.bodies.length, 2);
      await t.enterText(weight, '2500');
      await t.pump();
      timer.elapse(const Duration(seconds: 22));
      await t.pump(const Duration(milliseconds: 110));
      await t.pumpAndSettle();
      expect(saved.last.completedSets, isEmpty);
      expect(saved.last.draftWeightKg, isNull);
      expect(saved.last.remainingMilliseconds, 0);
      await t.enterText(weight, '30');
      await t.pumpAndSettle();
      await tap('training-set-check-0-0');
      expect(saved.last.actualSets.single.weightKg, 30);
      expect(saved.last.phase, TrainingSessionPhase.rest);
      expect(saved.last.remainingMilliseconds, 30000);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
