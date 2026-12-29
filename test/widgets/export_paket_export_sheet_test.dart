// Three claims about the data-export sheet:
//
// 1. The full export must NOT go into the card as one paragraph: a year of use
//    is megabytes of JSON and `TextPainter.layout` on the UI isolate froze the
//    sheet. Only a preview is shown; the full data leaves via clipboard/file.
// 2. Completeness is not claimed when nothing (or only part) loaded.
//    `buildExportJson` catches each section error separately and never throws
//    offline, so the absence of an error says nothing about the scope.
// 3. `Clipboard.setData` is a platform channel and can fail — then there is no
//    success message and no unhandled zone error.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:eatova/src/l10n/l10n.dart';
import 'package:eatova/src/services/data_export.dart';
import 'package:eatova/src/widgets/shared/data_export_sheet.dart';

import '../support/harness.dart';

/// An export in the real format: all sections present and [mahlzeiten] diary
/// rows with JSONB payload, so the text really grows.
String _export({
  int mahlzeiten = 0,
  Iterable<String>? sektionen,
  List<String> unvollstaendig = const <String>[],
}) {
  final map = <String, dynamic>{
    'format': DataExportService.formatKennung,
    'exportedAt': '2026-08-19T10:00:00.000Z',
    'userId': 'user-export',
    for (final tabelle in sektionen ?? DataExportService.alleExportTabellen)
      tabelle: <dynamic>[],
    if (unvollstaendig.isNotEmpty) 'unvollstaendig': unvollstaendig,
  };
  if (map.containsKey('logged_meals')) {
    map['logged_meals'] = List.generate(
      mahlzeiten,
      (i) => <String, dynamic>{
        'id': 'meal-$i',
        'logged_at': '2026-08-19T10:00:00.000Z',
        'payload': <String, dynamic>{
          'mealName': 'Mahlzeit $i',
          'kcal': 500 + i,
          'protein_g': 30,
        },
      },
    );
  }
  return const JsonEncoder.withIndent('  ').convert(map);
}

void main() {
  Future<void> zeigeSheet(
    WidgetTester tester, {
    required String auskunft,
    ExportDateiTeiler? dateiTeilen,
  }) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      await pumpLocalized(
        tester,
        DataExportSheet(
          snapshot: Future<String>.value(auskunft),
          dateiTeilen: dateiTeilen,
        ),
      );
      // Isolate work needs real event-loop time, not fake animation time.
      for (var attempt = 0; attempt < 200; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
    });
    await tester.pumpAndSettle();
  }

  group('der volle Export gehoert nicht in eine Textflaeche', () {
    testWidgets('die Karte zeigt hoechstens eine Vorschau — samt Hinweis', (
      tester,
    ) async {
      final voll = _export(mahlzeiten: 300);
      expect(
        voll.length,
        greaterThan(DataExportSheet.vorschauMaxZeichen),
        reason:
            'die Vorlage muss ueberhaupt ueber der Grenze liegen, sonst '
            'prueft der Test nichts',
      );

      await zeigeSheet(tester, auskunft: voll);

      // A large export opens as section summaries, never one JSON paragraph.
      expect(find.byType(SelectableText), findsNothing);
      final section = find.byKey(const ValueKey('export-expand-logged_meals'));
      await tester.scrollUntilVisible(section, 250);
      await tester.pumpAndSettle();
      await tester.ensureVisible(section);
      await tester.pumpAndSettle();
      await tester.tap(section);
      await tester.pumpAndSettle();
      final texts = tester.widgetList<SelectableText>(
        find.byType(SelectableText),
      );
      expect(texts, isNotEmpty);
      expect(texts.every((text) => text.data!.length <= 800), isTrue);
      expect(find.text('300 Datensätze'), findsOneWidget);

      // ...and the sheet says that the preview is not everything.
      final hinweis = find.byKey(const ValueKey('profile-export-shortened'));
      await tester.scrollUntilVisible(
        hinweis,
        250,
        scrollable: find
            .descendant(
              of: find.byType(DataExportSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(hinweis, findsOneWidget);
    });

    testWidgets('eine kurze Auskunft wird nicht gekuerzt und sagt es auch '
        'nicht', (tester) async {
      await zeigeSheet(tester, auskunft: _export());

      expect(
        find.byKey(const ValueKey('profile-export-shortened')),
        findsNothing,
      );
    });

    testWidgets('die Datei bekommt die VOLLEN Daten, nicht die Vorschau', (
      tester,
    ) async {
      final voll = _export(mahlzeiten: 300);
      String? geteilt;
      String? dateiname;

      await zeigeSheet(
        tester,
        auskunft: voll,
        dateiTeilen: (inhalt, name) async {
          geteilt = inhalt;
          dateiname = name;
        },
      );

      await tester.tap(find.byKey(const ValueKey('export-format-json')));
      await tester.pumpAndSettle();
      final knopf = find.byKey(const ValueKey('profile-export-share'));
      await tester.ensureVisible(knopf);
      await tester.pumpAndSettle();
      await tester.tap(knopf);
      await tester.pumpAndSettle();

      expect(
        (jsonDecode(geteilt!) as Map)['logged_meals'],
        unorderedEquals((jsonDecode(voll) as Map)['logged_meals'] as List),
        reason:
            'die Datei ist der Weg fuer die vollstaendigen Daten — sie '
            'darf nicht die Anzeige-Kuerzung erben',
      );
      expect(dateiname, endsWith('.json'));
    });

    testWidgets('der lesbare Bericht heisst wie das Sheet: Datenauskunft', (
      tester,
    ) async {
      String? geteilt;
      await zeigeSheet(
        tester,
        auskunft: _export(mahlzeiten: 1),
        dateiTeilen: (inhalt, name) async => geteilt = inhalt,
      );
      final knopf = find.byKey(const ValueKey('profile-export-share'));
      await tester.ensureVisible(knopf);
      await tester.pumpAndSettle();
      await tester.tap(knopf);
      await tester.pumpAndSettle();

      expect(geteilt, startsWith('Datenauskunft\n'));
    });

    testWidgets('ohne Teilen-Weg gibt es den Knopf nicht', (tester) async {
      await zeigeSheet(tester, auskunft: _export());

      expect(
        find.byKey(const ValueKey('profile-export-share')),
        findsNothing,
        reason: 'ein Ausgabeweg, den es nicht gibt, ist schlimmer als keiner',
      );
    });
  });

  group('was das Sheet ueber die Vollstaendigkeit behauptet', () {
    testWidgets('alle Sektionen da: vollstaendige Kopie', (tester) async {
      await zeigeSheet(tester, auskunft: _export());

      expect(find.text(deL10n.exportSheetFullSubtitle), findsOneWidget);
    });

    testWidgets('kam KEINE Sektion an, sagt das Sheet genau das', (
      tester,
    ) async {
      // Offline every section fails individually and `buildExportJson` still
      // does not throw — which used to claim a full copy over an empty export.
      await zeigeSheet(
        tester,
        auskunft: _export(
          sektionen: const <String>[],
          unvollstaendig: DataExportService.alleExportTabellen,
        ),
      );

      expect(find.text(deL10n.exportNothingLoaded), findsOneWidget);
      expect(find.text(deL10n.exportSummary(0, 0)), findsOneWidget);
      expect(find.text(deL10n.exportSheetFullSubtitle), findsNothing);
    });

    testWidgets(
      'fehlt eine einzelne Sektion, ist es keine vollstaendige Kopie',
      (tester) async {
        await zeigeSheet(
          tester,
          auskunft: _export(
            sektionen: DataExportService.alleExportTabellen.where(
              (t) => t != 'chat_messages',
            ),
            unvollstaendig: const <String>['chat_messages'],
          ),
        );

        expect(find.text(deL10n.exportSheetFullSubtitle), findsNothing);
        expect(find.text(deL10n.exportNothingLoaded), findsNothing);
        expect(find.text(deL10n.exportSheetErrorSubtitle), findsOneWidget);
        final loaded = DataExportService.alleExportTabellen.length - 1;
        expect(find.text(deL10n.exportSummary(loaded, 0)), findsOneWidget);
      },
    );
  });

  group('die Zwischenablage ist ein Plattformkanal', () {
    testWidgets('gelingt die Kopie, bestaetigt das Sheet sie', (tester) async {
      // Without a mock handler the test messenger never answers the channel and
      // `invokeMethod` raises MissingPluginException, so the success case would
      // be unreachable and this test would silently check the failure path.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await zeigeSheet(tester, auskunft: _export());

      await tester.tap(find.byKey(const ValueKey('profile-export-copy')));
      // NOT pumpAndSettle: the toast dismisses itself after kSnackShort and
      // pumpAndSettle runs right past it, leaving the test blind.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text(deL10n.exportSheetCopiedSnack), findsOneWidget);
    });

    testWidgets('scheitert sie, gibt es weder eine Bestaetigung noch einen '
        'unbehandelten Fehler', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'zwischenablage-kaputt');
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await zeigeSheet(tester, auskunft: _export());

      await tester.tap(find.byKey(const ValueKey('profile-export-copy')));
      // NOT pumpAndSettle, see above: the toast would be gone again.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        tester.takeException(),
        isNull,
        reason: 'ohne try/catch wird daraus ein unbehandelter Zonen-Fehler',
      );
      expect(
        find.text(deL10n.exportSheetCopiedSnack),
        findsNothing,
        reason:
            'eine Bestaetigung fuer etwas, das nicht passiert ist, ist '
            'dieselbe Sorte Luege wie die Vollstaendigkeits-Behauptung',
      );
      // Copying is the only way out of the export (a multi-megabyte export
      // can exceed the Android clipboard), so a silent failure looked like a
      // dead button.
      expect(find.text(deL10n.exportSheetCopyFailedSnack), findsOneWidget);
    });
  });
}
