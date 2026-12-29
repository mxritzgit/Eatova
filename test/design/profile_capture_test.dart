// Visual evidence for the profile page (redesign 2026-11-01).
//
// Renders the real ProfileScreen in German at the design's 390 px reference
// with a filled account (weight loss plan, weigh-ins, Premium, Health) and
// writes the page top to bottom as `profile-<n>-<mode>`; `profile-small`
// shows 320 x 568 at 2.0x text.
//
//   flutter test test/design/profile_capture_test.dart \
//     --dart-define=DARK_REDESIGN_CAPTURE=true          (build/dark-redesign)
//   flutter test test/design/profile_capture_test.dart \
//     --dart-define=DESIGN_CAPTURE_BRIGHTNESS=light     (build/light-redesign)
//
// Without a define the suite still pins that the page opens without an
// exception.

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:eatova/src/models/lifetime_stats.dart';
import 'package:eatova/src/models/plan_status.dart';
import 'package:eatova/src/models/user_profile.dart';
import 'package:eatova/src/models/weight_log.dart';
import 'package:eatova/src/screens/profile_screen.dart';
import 'package:eatova/src/services/health_service.dart';

import '../support/design_capture.dart';
import '../support/harness.dart';
import '../support/subscription_fakes.dart' show planOf;

final DateTime _now = DateTime(2026, 11, 1, 18);

String get _mode =>
    designCaptureBrightness == Brightness.light ? 'light' : 'dark';

WeightLog _weighIns() {
  const kilos = <double>[
    118.4, 118.0, 117.6, 117.1, 116.9, 116.2, 115.8, 115.9, 115.1, 114.6,
    114.4, 113.8, 113.5, 112.9, 112.0,
  ];
  return WeightLog(
    entries: <WeightLogEntry>[
      for (var i = 0; i < kilos.length; i++)
        WeightLogEntry(
          timestamp: _now.subtract(Duration(days: (kilos.length - 1 - i) * 3, hours: 11)),
          weightKg: kilos[i],
        ),
    ],
  );
}

Widget _page() => ProfileScreen(
  name: 'Moritz',
  profile: const UserProfile(
    weightKg: 114,
    heightCm: 186,
    ageYears: 29,
    sex: BiologicalSex.male,
    targetWeightKg: 100,
    weightGoal: WeightGoal.lose1kg,
    dailyKcalGoal: 1800,
    proteinGoalG: 160,
    carbsGoalG: 170,
    fatGoalG: 60,
    dailyStepsGoal: 9000,
    diet: DietPreference.none,
    foodAvoidances: <FoodAvoidance>{FoodAvoidance.lactose},
    onboardingCompleted: true,
  ),
  weightLog: _weighIns(),
  stats: LifetimeStats(
    mealsLogged: 175,
    weightLogs: 15,
    currentStreak: 4,
    longestStreak: 7,
    lastTrackedDate: DateTime(2026, 11, 1),
  ),
  dailyConsumedKcal: 1240,
  dailySteps: 6120,
  healthAuthState: HealthAuthState.granted,
  healthLastFetch: _now.subtract(const Duration(minutes: 12)),
  healthConnect: true,
  healthWeightImport: true,
  onHealthWeightImportChanged: (_) {},
  onLogWeight: (_) async => true,
  onEditProfile: () {},
  onOpenSettings: () {},
  onConnectHealth: () {},
  onRefreshHealth: () {},
  onSaveFoodPreferences: (_) async => true,
  subscriptionPlan: planOf(PlanTier.premium, day: _now.toUtc()),
  onManageSubscription: () {},
);

void main() {
  setUpAll(() async {
    if (kDesignCapture) await loadDesignFonts();
  });

  testWidgets('profile, top to bottom', (tester) async {
    await withClock(Clock.fixed(_now), () async {
      pinDesignViewport(tester);
      await tester.pumpWidget(
        designCaptureBoundary(
          localizedApp(
            _page(),
            brightness: designCaptureBrightness ?? Brightness.dark,
            safeArea: false,
            scaffold: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scrollable = designMainScrollable();
      for (var shot = 0; shot < 12; shot++) {
        await captureDesignShot(tester, 'profile-$shot-$_mode');
        final before = tester.state<ScrollableState>(scrollable).position.pixels;
        await tester.drag(scrollable, const Offset(0, -640));
        await tester.pumpAndSettle();
        if (tester.state<ScrollableState>(scrollable).position.pixels == before) {
          break;
        }
      }
    });
  });

  testWidgets('profile at 320 x 568 and 2.0x text', (tester) async {
    await withClock(Clock.fixed(_now), () async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(640, 1136);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        designCaptureBoundary(
          localizedApp(
            _page(),
            brightness: designCaptureBrightness ?? Brightness.dark,
            textScale: 2.0,
            safeArea: false,
            scaffold: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scrollable = designMainScrollable();
      for (var shot = 0; shot < 24; shot++) {
        await captureDesignShot(tester, 'profile-small-$shot-$_mode');
        final before = tester.state<ScrollableState>(scrollable).position.pixels;
        await tester.drag(scrollable, const Offset(0, -440));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (tester.state<ScrollableState>(scrollable).position.pixels == before) {
          break;
        }
      }
    });
  });
}
