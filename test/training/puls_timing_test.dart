import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/screens/training/player/player_interval.dart';
import 'package:eatova/src/services/training_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import 'training_timer_fixtures.dart';

void main() {
  testWidgets(
    'a pause in the first second keeps the full display but is resumable',
    (tester) async {
      final clock = TimerTestClock();
      final session = TrainingSessionController(
        plan: timerPlan(),
        monotonicNow: clock.now,
        autoTick: false,
      );
      addTearDown(session.dispose);
      await pumpLocalized(
        tester,
        ListenableBuilder(
          listenable: session,
          builder: (_, _) => PlayerInterval(
            session: session,
            exercise: session.exercise,
            onFinish: session.completeActiveSet,
          ),
        ),
        surfaceSize: const Size(320, 568),
        textScale: 2,
      );
      expect(find.text(deL10n.trainingPlayerReady), findsOneWidget);
      session.startActiveSet();
      clock.elapse(trainingGetReady + const Duration(milliseconds: 200));
      session.pause();
      await tester.pump();
      expect(find.text('00:30'), findsOneWidget);
      expect(find.text(deL10n.trainingTimerPaused), findsOneWidget);

      session.startActiveSet();
      await tester.pump();
      expect(find.text(deL10n.trainingTimerRunning), findsOneWidget);
      expect(session.getReadyRemaining, Duration.zero);
    },
  );
}
