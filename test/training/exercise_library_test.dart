import 'dart:async';

import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/screens/training/exercise_demo.dart' show gearLabel;
import 'package:eatova/src/screens/training/exercise_library.dart';
import 'package:eatova/src/training/exercise_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  testWidgets(
    'A translated alias respects the gear filter and opens its demo',
    (tester) async {
      final context = await pumpLocalizedContext(
        tester,
        const SizedBox.shrink(),
        surfaceSize: const Size(320, 568),
        textScale: 2,
        brightness: Brightness.light,
      );
      final l10n = context.l10n;
      unawaited(showExerciseLibrary(context));
      await tester.pumpAndSettle();

      final search = find.byKey(const ValueKey('exercise-library-search'));
      await tester.enterText(search, 'Air squat');
      final view = tester.view;
      addTearDown(view.resetViewInsets);
      view.viewInsets = FakeViewPadding(bottom: 260 * view.devicePixelRatio);
      await tester.pumpAndSettle();
      final squat = find.text(ExerciseMove.squat.name(l10n));
      expect(squat, findsOneWidget);

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text(gearLabel(l10n, ExerciseGear.dumbbells)));
      expect(squat, findsNothing);
      expect(find.text(l10n.exerciseLibraryNoMatches), findsOneWidget);
      view.resetViewInsets();
      await tester.pumpAndSettle();
      await tap(find.text(gearLabel(l10n, ExerciseGear.bodyweight)));
      await tester.ensureVisible(squat);
      await tester.pumpAndSettle();
      await tester.tap(squat);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('training-exercise-demo-sheet')),
          matching: squat,
        ),
        findsOneWidget,
      );
    },
  );
}
