import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:eatova/src/auth/auth_repository.dart';
import 'package:eatova/src/screens/settings/settings_screen.dart';

import '../support/design_capture.dart';
import '../support/harness.dart';

void main() {
  setUpAll(() async {
    if (kDesignCapture) await loadDesignFonts();
  });
  testWidgets('settings peek', (tester) async {
    SharedPreferences.setMockInitialValues({});
    pinDesignViewport(tester);
    final repo = InMemoryAuthRepository(
      initialUser: const EatovaUser(id: 'u1', email: 'moritz@example.com'),
    );
    addTearDown(repo.dispose);
    await tester.pumpWidget(designCaptureBoundary(localizedApp(
      SettingsScreen(email: 'moritz@example.com', authRepository: repo),
      scaffold: false, safeArea: false,
      brightness: designCaptureBrightness ?? Brightness.dark)));
    await tester.pumpAndSettle();
    final s = designMainScrollable();
    for (var i = 0; i < 4; i++) {
      await captureDesignShot(tester, 'settings-peek-$i');
      await tester.drag(s, const Offset(0, -640));
      await tester.pumpAndSettle();
    }
  });
}
