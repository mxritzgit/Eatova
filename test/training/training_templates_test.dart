import 'package:clock/clock.dart';
import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/models/training_plan.dart';
import 'package:eatova/src/screens/training/training_exercise_list.dart';
import 'package:eatova/src/screens/training/training_player_screen.dart';
import 'package:eatova/src/screens/training/training_screen.dart';
import 'package:eatova/src/screens/training/training_templates.dart';
import 'package:eatova/src/services/sync_error_messages.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../flows/flow_test_helpers.dart' show settleFrames;
import '../support/harness.dart';
import 'training_overview_fixture.dart';

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await settleFrames(tester);
  await tester.tap(target);
  await settleFrames(tester);
}

void main() {
  testWidgets('a template becomes the active plan only after confirmation', (
    tester,
  ) async {
    await withClock(Clock.fixed(kTrainingDesignNow), () async {
      final (:store, server: _, storage: _) = await pumpTrainingDesignHome(
        tester,
        history: const [],
      );
      await _tap(tester, 'nav-Training');
      await _tap(tester, 'training-open-templates');
      final l10n = tester.element(find.byType(TrainingTemplates)).l10n;
      for (final template in trainingTemplates) {
        expect(find.text(template.build(l10n).title), findsOneWidget);
      }
      final template = trainingTemplates.first;
      final draft = template.build(l10n);
      await _tap(tester, 'training-template-${template.id}');
      expect(
        find.byType(TrainingExerciseList),
        findsNWidgets(draft.workouts.length),
      );
      expect(store.trainingPlans.single.id, kTrainingDesignPlanId);
      await _tap(tester, 'training-editor-save');
      await pumpRealUntil(
        tester,
        () =>
            store.trainingPlans.length == 2 &&
            find.byType(TrainingTemplates).evaluate().isEmpty,
        'the new plan joins the existing collection',
      );
      final saved = store.selectedTrainingPlan!;
      expect(saved.coachSourceId, isNull);
      expect(saved.proposal.toJson(), draft.toJson());
      expect(find.byType(TrainingTemplates), findsNothing);
      expect(find.byType(TrainingPlayerScreen), findsNothing);
      await _tap(tester, 'training-start');
      final player = tester.widget<TrainingPlayerScreen>(
        find.byType(TrainingPlayerScreen),
      );
      expect(player.plan?.id, saved.id);
      expect(player.workoutIndex, 0);
      final viewport = tester.getRect(
        find.byKey(const ValueKey('training-player-list')),
      );
      final first = tester.getRect(
        find.byKey(const ValueKey('training-player-exercise-0')),
      );
      expect(first.top, greaterThanOrEqualTo(viewport.top));
      expect(first.bottom, lessThanOrEqualTo(viewport.bottom));
      await tester.pumpWidget(const SizedBox.shrink());
      await settleFrames(tester);
    });
  });

  testWidgets('empty tab at 2x offers demos and a retryable plan preview', (
    tester,
  ) async {
    final attempts = <TrainingPlan>[];
    final context = await pumpLocalizedContext(
      tester,
      TrainingScreen(
        plans: const [],
        onCreatePlan: (plan) async {
          attempts.add(plan);
          if (attempts.length == 1) throw StateError('retry');
          return SyncDelivery.queuedOffline;
        },
        onUpdatePlan: (_, _) async => fail('Unexpected update'),
        onDeletePlan: (_) async => fail('Unexpected deletion'),
        onSelectPlan: (_) => fail('Creation already selects the plan'),
        onStartWorkout: (_, _) => fail('Starting needs a separate tap'),
        onOpenCoach: () => fail('No Coach request needed'),
      ),
      surfaceSize: const Size(320, 568),
      textScale: 2,
    );
    final l10n = context.l10n;
    await _tap(tester, 'training-open-exercises');
    expect(find.text(l10n.exerciseLibraryTitle), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settleFrames(tester);
    await _tap(tester, 'training-open-templates');
    await _tap(tester, 'training-template-${trainingTemplates.first.id}');
    await _tap(tester, 'training-editor-close');
    expect(find.byType(TrainingTemplates), findsOneWidget);
    await _tap(tester, 'training-template-${trainingTemplates.last.id}');
    expect(attempts, isEmpty);
    await _tap(tester, 'training-editor-save');
    expect(find.text(l10n.trainingPageSaveError), findsOneWidget);
    await _tap(tester, 'training-editor-save');
    expect(attempts, hasLength(2));
    expect(attempts.last.toRow(), attempts.first.toRow());
    expect(find.byType(TrainingTemplates), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
