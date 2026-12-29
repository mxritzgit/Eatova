import 'dart:async';

import 'package:clock/clock.dart';
import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/training_history.dart';
import 'package:eatova/src/models/training_log.dart';
import 'package:eatova/src/models/training_session.dart';
import 'package:eatova/src/screens/training/training_exercise_history_screen.dart';
import 'package:eatova/src/screens/training/training_history_screen.dart';
import 'package:eatova/src/screens/training/training_menu.dart';
import 'package:eatova/src/screens/training/training_player_screen.dart';
import 'package:eatova/src/services/sync_error_messages.dart';
import 'package:eatova/src/services/training_session_controller.dart';
import 'package:eatova/src/theme/app_theme.dart';
import 'package:eatova/src/widgets/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'training_timer_fixtures.dart';

// The player's finish step (actuals, notes, retry, remote deletion, retired
// source) and the history list and detail it feeds.

Future<void> _host(
  WidgetTester tester,
  Widget child, {
  String locale = 'en',
  double scale = 1,
  bool use24Hours = false,
}) async {
  tester.view.physicalSize = Size(scale == 1 ? 393 : 320, 852);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildEatovaTheme(Brightness.light),
      locale: Locale(locale),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          alwaysUse24HourFormat: use24Hours,
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            child: const Text('Open fixture'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => child),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open fixture'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Dismisses the finish sheet without a choice (state unchanged).
Future<void> _closeSheet(WidgetTester tester) async {
  Navigator.of(
    tester.element(find.byKey(const ValueKey('training-finish-sheet'))),
  ).pop();
  await tester.pumpAndSettle();
}

TrainingHistoryEntry _entry() =>
    withClock(Clock.fixed(DateTime.utc(2026, 9, 10, 12)), () {
      final controller = TrainingSessionController(
        plan: timerPlan(),
        autoTick: false,
      );
      controller.nextExercise();
      controller.start();
      controller.setCurrentActual(reps: 8, weightKg: 20);
      controller.completeCurrentSet();
      final result = controller.completion(note: 'Comfortable pace');
      controller.dispose();
      return result;
    });

void main() {
  // The real fonts, so the 320 px reflow checks measure the shipped text.
  setUpAll(() async {
    for (final family in {
      'Figtree': ['Figtree-Regular.ttf', 'Figtree-SemiBold.ttf'],
      'BricolageGrotesque': [
        'BricolageGrotesque-Bold.ttf',
        'BricolageGrotesque-ExtraBold.ttf',
      ],
    }.entries) {
      final loader = FontLoader(family.key);
      for (final file in family.value) {
        loader.addFont(rootBundle.load('assets/fonts/$file'));
      }
      await loader.load();
    }
    final symbols = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await symbols.load();
  });

  testWidgets(
    'actual input, last time, failed completion and retry preserve one immutable candidate',
    (tester) async {
      final previousController = TrainingSessionController(
        plan: timerPlan(),
        workoutIndex: 1,
        autoTick: false,
      );
      previousController.start();
      previousController.setCurrentActual(reps: 6, weightKg: 15);
      previousController.completeCurrentSet();
      final previous = previousController.completion();
      previousController.dispose();
      final attempts = <TrainingHistoryEntry>[];
      final checkpoints = <TrainingSessionSnapshot?>[];
      await _host(
        tester,
        TrainingPlayerScreen(
          plan: timerPlan(),
          workoutIndex: 1,
          history: [previous],
          onPersist: (value) async {
            checkpoints.add(value);
            return true;
          },
          onComplete: (value) async {
            attempts.add(value);
            if (attempts.length == 1) throw StateError('fixture disk failure');
          },
        ),
      );
      expect(find.text('6 × 15 kg'), findsOneWidget, reason: 'Last time');
      final reps = find.byKey(const ValueKey('training-set-reps-0-0'));
      await tester.ensureVisible(reps);
      await tester.enterText(reps, '5');
      final weight = find.byKey(const ValueKey('training-set-weight-0-0'));
      await tester.ensureVisible(weight);
      await tester.enterText(weight, '17,5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await _tap(tester, 'training-set-check-0-0');
      // 5 × 17.5 kg beats last time's 6 × 15 kg: the sheet names the record.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('training-finish-records')),
          matching: find.text('Reach · 5 × 17.5 kg'),
        ),
        findsOneWidget,
      );
      await _tap(tester, 'training-finish-save');
      expect(attempts.single.snapshot.actualSets.single.reps, 5);
      expect(attempts.single.snapshot.actualSets.single.weightKg, 17.5);
      expect(checkpoints.where((s) => s == null), isEmpty);
      expect(find.byType(TrainingPlayerScreen), findsOneWidget);
      await _tap(tester, 'training-timer-retry');
      expect(attempts, hasLength(2));
      expect(attempts.last.toRow(), attempts.first.toRow());
      expect(find.text('Open fixture'), findsOneWidget);
    },
  );

  testWidgets(
    'an invalid completed value retires when its set is undone then skipped',
    (tester) async {
      final controller = TrainingSessionController(
        plan: timerPlan(),
        workoutIndex: 1,
        autoTick: false,
      );
      controller.start();
      controller.completeCurrentSet();
      final snapshot = controller.snapshot();
      controller.dispose();
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: snapshot,
          onPersist: (_) async => true,
          onComplete: (_) async {},
        ),
      );
      await _closeSheet(tester);
      await _tap(tester, 'training-exercise-expand-0');
      final reps = find.byKey(const ValueKey('training-set-reps-0-0'));
      await tester.ensureVisible(reps);
      await tester.enterText(reps, '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text(enL10n.trainingActualMissing), findsOneWidget);
      await _tap(tester, 'training-set-check-0-0');
      await _tap(tester, 'training-exercise-menu-0');
      await tester.tap(find.byKey(const ValueKey('training-timer-skip-set')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('training-set-reps-0-0')), findsNothing);
      expect(find.text(enL10n.trainingActualMissing), findsNothing);
      expect(
        find.byKey(const ValueKey('training-finish-sheet')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('training-finish-discard')),
        findsOneWidget,
        reason: 'no completed set: nothing to save',
      );
    },
  );

  testWidgets(
    'remote deletion exits pending completion with truthful feedback',
    (tester) async {
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: _entry().recoverySnapshot(),
          onPersist: (_) async => true,
          onComplete: (_) async => throw const TrainingCompletionDeleted(),
        ),
      );
      await _tap(tester, 'training-timer-retry');
      expect(find.text('Open fixture'), findsOneWidget);
      expect(
        find.text('This workout was deleted on another device.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a finish note remains in a saved recovery checkpoint', (
    tester,
  ) async {
    TrainingSessionSnapshot? checkpoint;
    final entry = _entry();
    await _host(
      tester,
      TrainingPlayerScreen(
        initialSnapshot: entry.snapshot,
        onPersist: (value) async {
          checkpoint = value;
          return true;
        },
        onComplete: (_) async {},
      ),
    );
    final note = find.byKey(const ValueKey('training-history-note'));
    await tester.ensureVisible(note);
    await tester.enterText(note, 'Keep this note');
    await tester.pump(const Duration(milliseconds: 700));
    expect(checkpoint!.recoveryNote, 'Keep this note');
    final restored = TrainingSessionSnapshot.fromJson(checkpoint!.toJson());
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _host(
      tester,
      TrainingPlayerScreen(
        initialSnapshot: restored,
        onPersist: (_) async => true,
        onComplete: (_) async {},
      ),
    );
    expect(find.text('Keep this note'), findsOneWidget);
  });

  testWidgets(
    'emoji notes retain whole graphemes within the model limit and can finish',
    (tester) async {
      final checkpoints = <TrainingSessionSnapshot?>[];
      TrainingHistoryEntry? completed;
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: _entry().snapshot,
          onPersist: (value) async {
            checkpoints.add(value);
            return true;
          },
          onComplete: (value) async => completed = value,
        ),
      );
      final note = find.byKey(const ValueKey('training-history-note'));
      await tester.ensureVisible(note);
      await tester.enterText(note, '👍🏽' * 300);
      await tester.pump(const Duration(milliseconds: 700));
      final accepted = tester.widget<TextField>(note).controller!.text;
      expect(accepted, '👍🏽' * 250);
      expect(checkpoints.last!.recoveryNote, accepted);
      expect(tester.takeException(), isNull);
      await _closeSheet(tester);
      await _tap(tester, 'training-timer-back');
      expect(
        find.byKey(const ValueKey('training-timer-confirm-exit')),
        findsOneWidget,
      );
      await _tap(tester, 'training-timer-confirm-exit');
      final restored = checkpoints.last!;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: restored,
          onPersist: (_) async => true,
          onComplete: (value) async => completed = value,
        ),
      );
      await _tap(tester, 'training-finish-save');
      expect(completed!.note, accepted);
      expect(completed!.id, restored.sessionId);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'invalid external note cannot trap the discard dialog or replace recovery',
    (tester) async {
      final checkpoints = <TrainingSessionSnapshot?>[];
      final completed = <TrainingHistoryEntry>[];
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: _entry().snapshot,
          onPersist: (value) async {
            checkpoints.add(value);
            return true;
          },
          onComplete: (value) async => completed.add(value),
        ),
      );
      final note = find.byKey(const ValueKey('training-history-note'));
      await tester.ensureVisible(note);
      tester.widget<TextField>(note).controller!.text = '👍🏽' * 300;
      await _closeSheet(tester);
      await _tap(tester, 'training-timer-back');
      expect(
        find.byKey(const ValueKey('training-timer-confirm-exit')),
        findsOneWidget,
      );
      await _tap(tester, 'training-timer-confirm-exit');
      expect(find.byType(TrainingPlayerScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        checkpoints.every(
          (value) => (value?.recoveryNote ?? '').runes.length <= 500,
        ),
        isTrue,
      );
      await _tap(tester, 'training-timer-menu');
      await tester.tap(find.byKey(const ValueKey('training-timer-discard')));
      await tester.pumpAndSettle();
      await _tap(tester, 'training-timer-confirm-exit');
      expect(find.text('Open fixture'), findsOneWidget);
      expect(checkpoints.last, isNull);
      expect(completed, isEmpty);
    },
  );

  testWidgets(
    'invalid external note during route disposal retains the last valid checkpoint',
    (tester) async {
      final checkpoints = <TrainingSessionSnapshot?>[];
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: _entry().snapshot,
          onPersist: (value) async {
            checkpoints.add(value);
            return true;
          },
          onComplete: (_) async {},
        ),
      );
      final note = find.byKey(const ValueKey('training-history-note'));
      await tester.ensureVisible(note);
      tester.widget<TextField>(note).controller!.text = '👍🏽' * 300;
      final count = checkpoints.length;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(checkpoints.length, count);
    },
  );

  testWidgets(
    'restored pending completion retries identical note and timestamp without edits',
    (tester) async {
      final entry = _entry();
      TrainingHistoryEntry? saved;
      await _host(
        tester,
        TrainingPlayerScreen(
          initialSnapshot: entry.recoverySnapshot(),
          onPersist: (_) async => true,
          onComplete: (value) async => saved = value,
        ),
      );
      expect(find.byKey(const ValueKey('training-finish-sheet')), findsNothing);
      expect(
        tester
            .widget<TrainingMenuButton<String>>(
              find.byKey(const ValueKey('training-timer-menu')),
            )
            .enabled,
        isFalse,
        reason: 'Discard waits until Retry resolves',
      );
      await _tap(tester, 'training-timer-retry');
      expect(saved!.toRow(), entry.toRow());
      expect(find.text('Open fixture'), findsOneWidget);
    },
  );

  testWidgets(
    'retired source exits without completion or recovery-clear claim',
    (tester) async {
      final values = <TrainingSessionSnapshot?>[];
      await _host(
        tester,
        TrainingPlayerScreen(
          plan: timerPlan(),
          workoutIndex: 1,
          onPersist: (value) async {
            values.add(value);
            return true;
          },
          onComplete: (_) async =>
              throw const TrainingCompletionSourceRetired(),
        ),
      );
      await _tap(tester, 'training-set-check-0-0');
      await _tap(tester, 'training-finish-save');
      expect(find.text('Open fixture'), findsOneWidget);
      expect(values.where((s) => s == null), isEmpty);
      expect(
        find.text('Your plan changed. This workout was not saved.'),
        findsOneWidget,
      );
    },
  );

  for (final locale in ['de', 'en']) {
    testWidgets('history and detail reflow at 320 px and 2x text in $locale', (
      tester,
    ) async {
      final entry = _entry();
      await _host(
        tester,
        TrainingHistoryScreen(
          entries: [entry],
          onDelete: (_) async => SyncDelivery.delivered,
        ),
        locale: locale,
        scale: 2,
      );
      expect(tester.takeException(), isNull);
      await _tap(tester, 'training-history-${entry.id}');
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('training-history-delete')),
        250,
      );
      await tester.pump();
      final rect = tester.getRect(
        find.byKey(const ValueKey('training-history-delete')),
      );
      expect(rect.right, lessThanOrEqualTo(320));
      expect(rect.height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
      // The squats' progress page (exercise 1; the hold is timed).
      await _tap(tester, 'training-history-progress-1');
      expect(find.byType(TrainingExerciseHistoryScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'history back remains disabled until an in-flight deletion completes',
    (tester) async {
      final deletion = Completer<SyncDelivery>();
      await _host(
        tester,
        TrainingHistoryDetail(
          entry: _entry(),
          onDelete: (_) => deletion.future,
        ),
      );
      await _tap(tester, 'training-history-delete');
      await tester.tap(find.text('Delete workout').last);
      await tester.pumpAndSettle();
      // The busy pill names the deletion, not the player's checkpoint.
      expect(
        tester
            .widget<SoftPillButton>(
              find.byKey(const ValueKey('training-history-delete')),
            )
            .label,
        'Deleting workout…',
      );
      expect(find.text('Saving your place…'), findsNothing);
      final back = find.byKey(const ValueKey('training-history-detail-back'));
      await tester.scrollUntilVisible(back, -300);
      await tester.pumpAndSettle();
      expect(tester.widget<HeaderIconButton>(back).onTap, isNull);
      await tester.tap(back);
      await tester.pump();
      expect(find.byType(TrainingHistoryDetail), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TrainingHistoryDetail), findsOneWidget);
      final navigator = Navigator.of(tester.element(back));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Reminder')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      deletion.complete(SyncDelivery.delivered);
      await tester.pumpAndSettle();
      expect(find.text('Reminder'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Open fixture'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'history deletion failure remains retryable; dismissal changes nothing',
    (tester) async {
      var deletes = 0;
      await _host(
        tester,
        TrainingHistoryDetail(
          entry: _entry(),
          onDelete: (_) async {
            deletes++;
            if (deletes == 1) throw StateError('fixture failure');
            return SyncDelivery.delivered;
          },
        ),
      );
      await _tap(tester, 'training-history-delete');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(deletes, 0);
      await _tap(tester, 'training-history-delete');
      await tester.tap(find.text('Delete workout').last);
      await tester.pumpAndSettle();
      expect(
        find.text('The workout could not be deleted. Try again.'),
        findsOneWidget,
      );
      await _tap(tester, 'training-history-delete');
      await tester.tap(find.text('Delete workout').last);
      await tester.pumpAndSettle();
      expect(deletes, 2);
      expect(find.text('Open fixture'), findsOneWidget);
    },
  );

  group('logged workouts', () {
    final now = DateTime(2026, 10, 3, 18, 30);
    const id = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';
    TrainingHistoryEntry log({int? minutes}) => buildLoggedWorkout(
      historyId: id,
      draft: LoggedWorkoutDraft(
        title: 'Back day',
        performedOn: DateTime(2026, 10, 1),
        durationMinutes: minutes,
        exercises: const [
          LoggedExercise(
            name: 'Row',
            timed: false,
            sets: [LoggedSet(reps: 10, weightKg: 60)],
          ),
        ],
      ),
      now: now,
      fallbackTitle: 'Workout',
    );

    testWidgets('a log without duration says Logged, no "Recorded from"', (
      tester,
    ) async {
      await withClock(Clock.fixed(now), () async {
        final semantics = tester.ensureSemantics();
        final entry = log();
        expect(trainingEntryHasDuration(entry), isFalse);
        await _host(
          tester,
          TrainingHistoryScreen(
            entries: [entry],
            onDelete: (_) async => SyncDelivery.delivered,
          ),
        );
        // The Recent rows' meta; no set count when nothing was skipped.
        expect(find.text('Thu, Oct 1 · Logged'), findsOneWidget);
        expect(find.text('1 of 1 set completed'), findsNothing);
        await _tap(tester, 'training-history-$id');
        // No start and no span: a log without a duration has neither.
        expect(
          find.byKey(const ValueKey('training-history-detail-time')),
          findsNothing,
        );
        expect(find.bySemanticsLabel(RegExp('Recorded from')), findsNothing);
        expect(find.text('Thu, Oct 1'), findsOneWidget);
        expect(find.bySemanticsLabel('Finished: Oct 1, 2026'), findsOneWidget);
        expect(find.text('Logged'), findsOneWidget);
        await _tap(tester, 'training-history-delete');
        expect(
          find.text(
            'This logged workout and its set values will be removed from '
            'your history.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('training plan stays saved'), findsNothing);
        semantics.dispose();
      });
    });

    testWidgets('a log with a duration keeps "Recorded from"', (tester) async {
      await withClock(Clock.fixed(now), () async {
        final semantics = tester.ensureSemantics();
        final entry = log(minutes: 45);
        await _host(
          tester,
          TrainingHistoryDetail(
            entry: entry,
            onDelete: (_) async => SyncDelivery.delivered,
          ),
        );
        expect(find.text('Logged'), findsOneWidget);
        // English reads the locale's 12-hour clock (2026-10-19), not a
        // fixed 24-hour one.
        final start = DateTime(2026, 10, 1, 17, 45);
        final end = DateTime(2026, 10, 1, 18, 30);
        final time = DateFormat.jm('en');
        final stamp = DateFormat.yMMMd('en').add_jm();
        expect(
          find.text('${time.format(start)}–${time.format(end)} · 45 min'),
          findsOneWidget,
        );
        expect(find.textContaining('PM'), findsOneWidget);
        expect(find.textContaining('17:45'), findsNothing);
        expect(
          find.bySemanticsLabel(
            'Recorded from: ${stamp.format(start)}, 45 min',
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Finished: ${stamp.format(end)}'),
          findsOneWidget,
        );
        semantics.dispose();
      });
    });

    testWidgets('a device on a 24-hour clock keeps 24 hours in English', (
      tester,
    ) async {
      await withClock(Clock.fixed(now), () async {
        final semantics = tester.ensureSemantics();
        await _host(
          tester,
          TrainingHistoryDetail(
            entry: log(minutes: 45),
            onDelete: (_) async => SyncDelivery.delivered,
          ),
          use24Hours: true,
        );
        expect(find.text('17:45–18:30 · 45 min'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Recorded from: Oct 1, 2026 17:45, 45 min'),
          findsOneWidget,
        );
        semantics.dispose();
      });
    });

    testWidgets('German stays on its 24-hour clock', (tester) async {
      await withClock(Clock.fixed(now), () async {
        await _host(
          tester,
          TrainingHistoryDetail(
            entry: log(minutes: 45),
            onDelete: (_) async => SyncDelivery.delivered,
          ),
          locale: 'de',
        );
        expect(find.textContaining('17:45–18:30'), findsOneWidget);
      });
    });

    testWidgets('a plan workout with a duration keeps its plan line and copy', (
      tester,
    ) async {
      final plan = timerPlan();
      final entry = buildPlanAttachedLog(
        historyId: id,
        plan: plan,
        workoutIndex: 1,
        sets: [
          for (final exercise in plan.workouts[1].exercises)
            [
              for (var s = 0; s < exercise.sets; s++)
                PlanAttachedSet(
                  done: true,
                  reps: exercise.isTimed ? null : 8,
                  weightKg: 20,
                ),
            ],
        ],
        performedOn: DateTime(2026, 10, 1),
        durationMinutes: 40,
        now: now,
      );
      await _host(
        tester,
        TrainingHistoryDetail(
          entry: entry,
          onDelete: (_) async => SyncDelivery.delivered,
        ),
      );
      expect(find.text('Logged'), findsNothing);
      expect(find.text(plan.title), findsOneWidget);
      expect(
        find.byKey(const ValueKey('training-history-detail-time')),
        findsOneWidget,
      );
      await _tap(tester, 'training-history-delete');
      expect(find.textContaining('training plan stays saved'), findsOneWidget);
    });

    testWidgets('a timed set shows and speaks its interval and its weight', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      // Full body: Hold (2 × 30 s), then Squats (2 × 12).
      final entry = buildPlanAttachedLog(
        historyId: id,
        plan: timerPlan(),
        workoutIndex: 0,
        sets: const [
          [
            PlanAttachedSet(done: true, weightKg: 10),
            PlanAttachedSet(done: true),
          ],
          [
            PlanAttachedSet(done: true, reps: 12, weightKg: 40),
            PlanAttachedSet(done: false),
          ],
        ],
        performedOn: DateTime(2026, 10, 1),
        now: now,
      );
      await withClock(
        Clock.fixed(now),
        () => _host(
          tester,
          TrainingHistoryDetail(
            entry: entry,
            onDelete: (_) async => SyncDelivery.delivered,
          ),
        ),
      );
      final rows = {
        'training-history-set-0-0': ('30 s · 10 kg', 'Set 1: 30 seconds · 10 kg'),
        'training-history-set-0-1': (
          '30 s',
          'Set 2: 30 seconds · Weight not recorded',
        ),
        'training-history-set-1-0': ('12 × 40 kg', 'Set 1: 12 reps · 40 kg'),
        'training-history-set-1-1': ('–', 'Set 2: skipped'),
      };
      for (final MapEntry(key: key, value: (shown, spoken)) in rows.entries) {
        final row = find.byKey(ValueKey(key));
        expect(
          find.descendant(of: row, matching: find.text(shown)),
          findsOneWidget,
          reason: key,
        );
        expect(tester.getSemantics(row).label, spoken, reason: key);
      }
      semantics.dispose();
    });

    testWidgets('a short workout shows seconds in the history and its detail', (
      tester,
    ) async {
      final snapshot = _entry().snapshot;
      final entry = TrainingHistoryEntry(
        snapshot: snapshot,
        finishedAt: snapshot.startedAt.add(const Duration(seconds: 18)),
      );
      await withClock(Clock.fixed(now), () async {
        await _host(
          tester,
          TrainingHistoryScreen(
            entries: [entry],
            onDelete: (_) async => SyncDelivery.delivered,
          ),
        );
        expect(find.textContaining(' · 18 s'), findsOneWidget);
        await _tap(tester, 'training-history-${entry.id}');
        expect(find.textContaining(' · 18 s'), findsOneWidget);
      });
    });

    testWidgets('a played workout without a duration is not tagged Logged', (
      tester,
    ) async {
      // Review TUI-1: ✓ at 18:00, Finish at 18:10 finishes at that set
      // (spec A7), so start equals finish as in a log without a duration.
      final at = DateTime(2026, 10, 3, 18);
      final controller = withClock(
        Clock.fixed(at),
        () => TrainingSessionController(plan: timerPlan(), autoTick: false),
      );
      withClock(Clock.fixed(at), () {
        controller.nextExercise();
        controller.setCurrentActual(reps: 8, weightKg: 20);
        controller.completeCurrentSet();
      });
      final entry = withClock(
        Clock.fixed(at.add(const Duration(minutes: 10))),
        controller.completion,
      );
      controller.dispose();
      expect(isLoggedTrainingEntry(entry), isFalse);
      expect(trainingEntryHasDuration(entry), isFalse);
      await withClock(Clock.fixed(now), () async {
        final semantics = tester.ensureSemantics();
        await _host(
          tester,
          TrainingHistoryScreen(
            entries: [entry],
            onDelete: (_) async => SyncDelivery.delivered,
          ),
        );
        // Three sets were skipped, so the row also counts them.
        expect(
          find.text('Sat, Oct 3\n1 of 4 sets completed'),
          findsOneWidget,
        );
        await _tap(tester, 'training-history-${entry.id}');
        expect(find.text('Logged'), findsNothing);
        expect(find.text('Strength & focus'), findsOneWidget);
        expect(find.bySemanticsLabel('Finished: Oct 3, 2026'), findsOneWidget);
        semantics.dispose();
      });
    });

    testWidgets('the history and its detail name the records, a year '
        'outside the current one and the exercise progress', (tester) async {
      // The same plan workout twice: the heavier one sets one record.
      final plan = timerPlan();
      TrainingHistoryEntry played(String id, DateTime day, double kg) =>
          buildPlanAttachedLog(
            historyId: id,
            plan: plan,
            workoutIndex: 1,
            sets: [
              for (final exercise in plan.workouts[1].exercises)
                [
                  for (var s = 0; s < exercise.sets; s++)
                    PlanAttachedSet(
                      done: true,
                      reps: exercise.isTimed ? null : 8,
                      weightKg: kg,
                    ),
                ],
            ],
            performedOn: day,
            durationMinutes: 40,
            now: day.add(const Duration(days: 1)),
          );
      final first = played(
        '1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d',
        DateTime(2025, 12, 30),
        20,
      );
      final record = played(id, DateTime(2026, 1, 2), 25);
      await withClock(Clock.fixed(DateTime(2026, 1, 3, 9)), () async {
        await _host(
          tester,
          TrainingHistoryScreen(
            entries: [record, first],
            onDelete: (_) async => SyncDelivery.delivered,
          ),
        );
        expect(
          find.byKey(ValueKey('training-history-pr-${record.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('training-history-pr-${first.id}')),
          findsNothing,
        );
        expect(find.text('Fri, Jan 2 · 40 min'), findsOneWidget);
        expect(find.text('Tue, Dec 30, 2025 · 40 min'), findsOneWidget);
        await _tap(tester, 'training-history-${record.id}');
        expect(
          find.byKey(const ValueKey('training-history-detail-pr')),
          findsOneWidget,
        );
        expect(find.text('1 PR'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('training-history-detail-records')),
            matching: find.text('Reach · 8 × 25 kg'),
          ),
          findsOneWidget,
        );

        // The exercise's best set per workout, newest first, the record
        // marked.
        await _tap(tester, 'training-history-progress-0');
        expect(find.byType(TrainingExerciseHistoryScreen), findsOneWidget);
        final rows = [record, first]
            .map(
              (e) => find.byKey(ValueKey('training-exercise-history-${e.id}')),
            )
            .toList();
        expect(
          tester.getTopLeft(rows[0]).dy,
          lessThan(tester.getTopLeft(rows[1]).dy),
        );
        expect(
          find.byKey(ValueKey('training-exercise-history-record-${record.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('training-exercise-history-record-${first.id}')),
          findsNothing,
        );
        expect(find.text('8 × 20 kg'), findsOneWidget);
      });
    });

    testWidgets('the empty history explains both ways in', (tester) async {
      var logs = 0;
      await _host(
        tester,
        TrainingHistoryScreen(
          entries: const [],
          onDelete: (_) async => SyncDelivery.delivered,
          onLogWorkout: () => logs++,
        ),
      );
      expect(
        find.text(
          'Your workouts appear here. Start one from a plan or log a workout '
          'you already did.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('training-history-empty-log')));
      expect(logs, 1);
    });

    // A first load sketches the rows instead of claiming "empty"; a failed one
    // says so and offers the retry, never the empty state.
    testWidgets('a first load shows outlines, a failed one a retry', (
      tester,
    ) async {
      var retries = 0;
      Widget history({required bool loading, required bool failed}) =>
          TrainingHistoryScreen(
            entries: const [],
            onDelete: (_) async => SyncDelivery.delivered,
            loading: loading,
            loadFailed: failed,
            onRetry: () => retries++,
          );
      await _host(tester, history(loading: true, failed: false));
      expect(find.byKey(const ValueKey('training-history-loading')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('training-history-empty')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await _host(tester, history(loading: false, failed: true));
      expect(find.byKey(const ValueKey('training-history-loading')),
          findsNothing);
      expect(find.byKey(const ValueKey('training-history-empty')), findsNothing);
      await tester.tap(find.text('Try again'));
      expect(retries, 1);
    });
  });
}
