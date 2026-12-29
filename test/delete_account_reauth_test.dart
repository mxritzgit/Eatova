import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:eatova/src/auth/auth_repository.dart';
import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/screens/settings/account_change_messages.dart';
import 'package:eatova/src/screens/settings/settings_screen.dart';
import 'package:eatova/src/widgets/design/controls.dart' show PrimaryActionButton;

import 'support/harness.dart';

// Re-authentication before account deletion (security audit 2026-08-14).
// Server-side, `delete_account()` rejects any JWT without a fresh
// 'otp'/'recovery' `amr` entry; this file covers the UI half. The wire half is
// in `test/delete_account_wire_test.dart`.

/// Code request hangs until released — the only way to see the double tap.
class _LangsamerVersand extends InMemoryAuthRepository {
  _LangsamerVersand({super.initialUser});

  final Completer<void> _tor = Completer<void>();

  void freigeben() => _tor.complete();

  @override
  Future<void> sendAccountDeletionCode({required String userId, required String email}) async {
    await _tor.future;
    return super.sendAccountDeletionCode(userId: userId, email: email);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  InMemoryAuthRepository baueRepo() {
    final repo = InMemoryAuthRepository(
      initialUser: const EatovaUser(id: 'u1', email: 'jonas@eatova.de'),
    );
    addTearDown(repo.dispose);
    return repo;
  }

  /// Pumps the page as a ROUTE, so the test can see deletion close it.
  Future<void> pump(
    WidgetTester tester, {
    AuthRepository? repo,
    Future<void> Function()? onDeleteAccount,
    ScopedAccountDeleteAction? deleteAction,
    String? email = 'jonas@eatova.de',
  }) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpLocalized(
      tester,
      Builder(
        builder: (context) => Center(
          child: FilledButton(
            key: const ValueKey('open-settings'),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => SettingsScreen(
                  email: email,
                  authRepository: repo,
                  onDeleteAccount: deleteAction ??
                      (onDeleteAccount == null ? null : (deleteRemote, _) async { await deleteRemote(); await onDeleteAccount(); }),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
      brightness: Brightness.light,
    );
    await tester.tap(find.byKey(const ValueKey('open-settings')));
    await tester.pumpAndSettle();
  }

  Future<void> tippe(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> schreibe(
    WidgetTester tester,
    String schluessel,
    String text,
  ) async {
    await tester.enterText(find.byKey(ValueKey<String>(schluessel)), text);
    await tester.pumpAndSettle();
  }

  /// Up to the code step: sheet open, word typed, code requested.
  Future<void> oeffneCodeSchritt(
    WidgetTester tester,
    InMemoryAuthRepository repo,
    Future<void> Function() onDeleteAccount,
  ) async {
    await pump(tester, repo: repo, onDeleteAccount: onDeleteAccount);
    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    await schreibe(tester, 'settings-delete-confirm-field', 'LÖSCHEN');
    await tippe(tester, find.text('Code anfordern'));
  }

  // --- (a) The typed word alone no longer deletes ---------------------------

  testWidgets('das getippte Wort fordert nur den Code an und loescht nichts',
      (tester) async {
    final repo = baueRepo();
    var geloescht = 0;
    await pump(tester, repo: repo, onDeleteAccount: () async => geloescht++);

    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    expect(find.text('Konto endgültig löschen'), findsNothing);

    await schreibe(tester, 'settings-delete-confirm-field', 'LÖSCHEN');
    expect(find.text('Konto endgültig löschen'), findsNothing);

    await tippe(tester, find.text('Code anfordern'));

    expect(geloescht, 0, reason: 'das Wort allein loescht nichts');
    expect(repo.accountDeletionCodes, <String>['jonas@eatova.de']);
    expect(find.byKey(const ValueKey('screen-settings')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-delete-code-field')),
      findsOneWidget,
    );
    expect(find.text('Konto endgültig löschen'), findsOneWidget);
  });

  /// The sheet's single primary action. `onTap == null` is how
  /// [PrimaryActionButton] carries "disabled".
  PrimaryActionButton aktionsKnopf(WidgetTester tester) =>
      tester.widget<PrimaryActionButton>(find.byType(PrimaryActionButton));

  testWidgets('ohne das richtige Wort geht nicht einmal die Anforderung raus',
      (tester) async {
    // The word hurdle still catches the slip before any mail goes out.
    final repo = baueRepo();
    var geloescht = 0;
    await pump(tester, repo: repo, onDeleteAccount: () async => geloescht++);

    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    // The button is DISABLED, not merely ineffective: the two guards (armed
    // button and handler check) hold the same outcome, so checking only "no
    // mail" left either of them removable on its own.
    expect(aktionsKnopf(tester).onTap, isNull,
        reason: 'ohne getipptes Wort darf der Knopf gar nicht erst scharf '
            'aussehen');
    await tester.tap(find.text('Code anfordern'));
    await tester.pumpAndSettle();

    expect(repo.accountDeletionCodes, isEmpty);
    expect(geloescht, 0);
    expect(
      find.byKey(const ValueKey('settings-delete-code-field')),
      findsNothing,
    );

    await schreibe(tester, 'settings-delete-confirm-field', 'löschen bitte');
    await tester.tap(find.text('Code anfordern'));
    await tester.pumpAndSettle();

    expect(repo.accountDeletionCodes, isEmpty);
    expect(geloescht, 0);
    expect(
      find.byKey(const ValueKey('settings-delete-code-field')),
      findsNothing,
    );

    // Lower case is enough: the hurdle guards a slip, not the shift key.
    await schreibe(tester, 'settings-delete-confirm-field', 'löschen');
    expect(aktionsKnopf(tester).onTap, isNotNull,
        reason: 'mit dem Wort muss der Knopf auch wirklich scharf sein — '
            'sonst prüfte die Zusicherung oben nichts');
    await tippe(tester, find.text('Code anfordern'));

    expect(repo.accountDeletionCodes, <String>['jonas@eatova.de']);
    expect(geloescht, 0);
  });

  testWidgets('ein zurückgenommenes Wort hält den Versand auch ohne '
      'neuen Frame auf', (tester) async {
    // The gap the armed button leaves open, exactly as the double-tap latch
    // covers `_busy`: the word arms the button, is withdrawn, and the tap
    // lands BEFORE the rebuild — so the disabled state has not applied yet and
    // only the check inside the handler can stop the mail.
    final repo = baueRepo();
    await pump(tester, repo: repo, onDeleteAccount: () async {});

    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    await schreibe(tester, 'settings-delete-confirm-field', 'LÖSCHEN');
    expect(aktionsKnopf(tester).onTap, isNotNull);

    // No frame between withdrawing the word and the tap.
    await tester.enterText(
        find.byKey(const ValueKey('settings-delete-confirm-field')), 'LÖSCH');
    await tester.tap(find.text('Code anfordern'));
    await tester.pumpAndSettle();

    expect(repo.accountDeletionCodes, isEmpty,
        reason: 'der scharfe Knopf aus dem alten Frame darf keine Mail an eine '
            'fremde Adresse auslösen');
    expect(
      find.byKey(const ValueKey('settings-delete-code-field')),
      findsNothing,
      reason: 'und der Code-Schritt darf sich nicht öffnen',
    );
  });

  // --- (b) Only the confirmed code deletes ----------------------------------

  testWidgets('erst der bestaetigte Code loescht das Konto', (tester) async {
    final repo = baueRepo();
    var geloescht = 0;
    await oeffneCodeSchritt(tester, repo, () async => geloescht++);

    await schreibe(tester, 'settings-delete-code-field', '12345678');
    await tippe(tester, find.text('Konto endgültig löschen'));

    expect(repo.verifiedCodes, <String>['jonas@eatova.de:12345678']);
    expect(geloescht, 1);
    // Close first, then delete, or the AuthGate blames an expired session.
    expect(find.byKey(const ValueKey('screen-settings')), findsNothing);
  });

  testWidgets('ein zu kurzer Code blockt VOR dem Aufruf', (tester) async {
    // A hopeless call only burns the code — GoTrue accepts it once.
    final repo = baueRepo();
    var geloescht = 0;
    await oeffneCodeSchritt(tester, repo, () async => geloescht++);

    await schreibe(tester, 'settings-delete-code-field', '12345');
    await tippe(tester, find.text('Konto endgültig löschen'));

    expect(repo.verifiedCodes, isEmpty);
    expect(geloescht, 0);
    expect(find.text(kAccountCodeInvalid()), findsOneWidget);
  });

  // --- (c) A wrong code does not delete -------------------------------------

  testWidgets('ein falscher Code loescht nicht und meldet verstaendlich',
      (tester) async {
    final repo = baueRepo();
    var geloescht = 0;
    await oeffneCodeSchritt(tester, repo, () async => geloescht++);

    await schreibe(tester, 'settings-delete-code-field', '00000000');
    repo.verifyFails = true;
    await tippe(tester, find.text('Konto endgültig löschen'));

    expect(geloescht, 0);
    expect(find.byKey(const ValueKey('settings-delete-error')), findsOneWidget);
    expect(find.text(kAccountCodeRejected()), findsOneWidget);
    // No raw details on screen.
    expect(find.textContaining('AuthException'), findsNothing);
    expect(find.textContaining('Token has expired'), findsNothing);
    // Sheet stays open with the input intact, so a typo is correctable.
    expect(find.byKey(const ValueKey('delete-account-sheet')), findsOneWidget);
    expect(find.text('00000000'), findsOneWidget);
    expect(find.byKey(const ValueKey('screen-settings')), findsOneWidget);
  });

  // --- (d) A failure after verification spends the code (AUTH-2) ----------

  /// Up to a failed deletion whose code GoTrue already accepted.
  Future<void> scheitereNachPruefung(
    WidgetTester tester,
    InMemoryAuthRepository repo,
    ScopedAccountDeleteAction deleteAction,
  ) async {
    await pump(tester, repo: repo, deleteAction: deleteAction);
    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    await schreibe(tester, 'settings-delete-confirm-field', 'LÖSCHEN');
    await tippe(tester, find.text('Code anfordern'));
    await schreibe(tester, 'settings-delete-code-field', '12345678');
    await tippe(tester, find.text('Konto endgültig löschen'));
    expect(repo.verifiedCodes, ['jonas@eatova.de:12345678']);
  }

  testWidgets('a failed deletion after the code was verified asks for a new code',
      (tester) async {
    final repo = baueRepo();
    // The remote step fails (offline, 5xx) like `HomeStore.deleteAccount`.
    await scheitereNachPruefung(tester, repo, (_, _) async {
      throw StateError('Account deletion failed');
    });

    // Back on step 1: the spent code is gone and the word still stands, so one
    // tap requests a fresh code.
    expect(find.byKey(const ValueKey('delete-account-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-delete-code-field')), findsNothing);
    expect(find.text(deL10n.settingsDeleteAccountNotDeletedNewCode), findsOneWidget);

    await tippe(tester, find.text('Code anfordern'));
    expect(repo.accountDeletionCodes, hasLength(2));
    final codeField = find.descendant(
      of: find.byKey(const ValueKey('settings-delete-code-field')),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(codeField).controller!.text, isEmpty);
    expect(find.text(deL10n.settingsDeleteAccountNotDeletedNewCode), findsNothing);
  });

  testWidgets('a failure after the remote deletion never claims it was kept',
      (tester) async {
    final repo = baueRepo();
    await scheitereNachPruefung(tester, repo, (deleteRemote, _) async {
      await deleteRemote();
      throw StateError('Sign-out failed');
    });

    expect(find.text(deL10n.settingsDeleteAccountNotDeletedNewCode), findsNothing);
    expect(find.byKey(const ValueKey('settings-delete-error')), findsOneWidget);
  });

  // --- Latch and visibility -------------------------------------------------

  testWidgets('deletion cannot close or repeat while its result is pending', (tester) async {
    final repo = baueRepo();
    final release = Completer<void>();
    var calls = 0;
    await oeffneCodeSchritt(tester, repo, () async {
      calls++;
      await release.future;
    });
    await schreibe(tester, 'settings-delete-code-field', '12345678');
    await tester.tap(find.text('Konto endgültig löschen'));
    await tester.tap(find.text('Konto endgültig löschen'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-delete-code-field')), findsOneWidget);
    await tester.drag(find.byKey(const ValueKey('delete-account-sheet')), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-delete-code-field')), findsOneWidget);
    expect(calls, 1);
    release.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-delete-code-field')), findsNothing);
  });

  testWidgets('repository without isolated deletion capability fails closed', (tester) async {
    var deletions = 0;
    await pump(tester, repo: const PreviewAuthRepository(), email: 'moritz@example.com',
      onDeleteAccount: () async { deletions++; });
    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    await schreibe(tester, 'settings-delete-confirm-field', 'LÖSCHEN');
    await tippe(tester, find.text('Code anfordern'));
    expect(find.byKey(const ValueKey('settings-delete-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-delete-code-field')), findsNothing);
    expect(deletions, 0);
  });

  testWidgets('zwei Taps auf „Code anfordern" fordern nur EINEN Code an',
      (tester) async {
    final repo = _LangsamerVersand(
      initialUser: const EatovaUser(id: 'u1', email: 'jonas@eatova.de'),
    );
    addTearDown(repo.dispose);

    await pump(tester, repo: repo, onDeleteAccount: () async {});
    await tippe(tester, find.byKey(const ValueKey('settings-delete-account')));
    await schreibe(tester, 'settings-delete-confirm-field', 'LÖSCHEN');

    // Two taps with NO frame between: the tree still shows the button armed,
    // so only the handler latch stops the second send.
    await tester.tap(find.text('Code anfordern'));
    await tester.tap(find.text('Code anfordern'));
    await tester.pump();

    expect(find.text('Code wird angefordert…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    repo.freigeben();
    await tester.pumpAndSettle();

    expect(repo.accountDeletionCodes, hasLength(1));
    expect(
      find.byKey(const ValueKey('settings-delete-code-field')),
      findsOneWidget,
    );
  });

  testWidgets('ohne AuthRepository fehlt der Loesch-Block ganz',
      (tester) async {
    // Nothing to re-authenticate against, so the action is not offered.
    await pump(tester, onDeleteAccount: () async {});

    expect(find.byKey(const ValueKey('settings-delete-account')), findsNothing);
  });

  testWidgets('ohne bekannte Adresse fehlt der Loesch-Block ebenfalls',
      (tester) async {
    // The code is verified against EXACTLY this address, so without it step
    // two is a dead end. The session beats `_adresse`, hence the bare user.
    final repo = InMemoryAuthRepository(
      initialUser: const EatovaUser(id: 'u1'),
    );
    addTearDown(repo.dispose);

    await pump(tester, repo: repo, onDeleteAccount: () async {}, email: null);

    expect(find.byKey(const ValueKey('settings-delete-account')), findsNothing);
  });
}
